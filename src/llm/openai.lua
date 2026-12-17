--!strict
-- ModuleScript: RoAgent > llm > openai
-- Adapter cho mọi backend tương thích OpenAI Chat Completions
-- (OpenAI, gateway tự dựng, OpenRouter, LM Studio...): chỉ cần
-- baseUrl + model + apiKey trong config. Gửi qua request() của
-- executor vì HttpService:RequestAsync là server-only.
-- Retry với backoff lũy thừa (tối đa maxRetries lần thử) theo spec §6.

local OpenAI = {}

export type LlmDeps = {
	json: any,
	cap: any,
	llm: any,
}

export type ChatFn = (systemPrompt: string, messages: { any }) -> (boolean, string?, string?)

local function trimTrailingSlashes(s: string): string
	return (s:gsub("/+$", ""))
end

local function buildUrl(baseUrl: string): string
	local base = trimTrailingSlashes(baseUrl)
	if base:sub(-#"chat/completions") == "chat/completions" then
		return base
	end
	return base .. "/chat/completions"
end

local function truncate(s: string, maxLen: number): string
	if #s <= maxLen then
		return s
	end
	return s:sub(1, maxLen) .. "…(truncated)"
end

--- Tạo adapter chat. Trả bảng { chat = fn }.
--- chat(systemPrompt, messages) -> (true, assistantText, nil)
---                                | (false, nil, errorMessage)
--- errorMessage không bao giờ chứa apiKey.
function OpenAI.new(deps: LlmDeps): { chat: ChatFn }
	local json = deps.json
	local cap = deps.cap
	-- cfg là bảng config sống (config.llm): GUI sửa baseUrl/model/apiKey
	-- tại chỗ là adapter đọc giá trị mới ngay trong lần gọi chat tiếp theo,
	-- không cần khởi tạo lại agent.
	local cfg = deps.llm

	local function chat(systemPrompt: string, messages: { any }): (boolean, string?, string?)
		local baseUrl = if typeof(cfg) == "table" then tostring(cfg.baseUrl or "") else ""
		local model = if typeof(cfg) == "table" then tostring(cfg.model or "") else ""
		local apiKey = if typeof(cfg) == "table" then tostring(cfg.apiKey or "") else ""
		local timeoutSec = if typeof(cfg) == "table" then tonumber(cfg.timeoutSec) or 30 else 30
		local maxRetries = if typeof(cfg) == "table" then math.max(tonumber(cfg.maxRetries) or 3, 1) else 3
		local temperature = if typeof(cfg) == "table" then tonumber(cfg.temperature) or 0.2 else 0.2
		if baseUrl == "" then
			return false, nil, "llm.baseUrl is empty — set it in config.lua"
		end
		if model == "" then
			return false, nil, "llm.model is empty — set it in config.lua"
		end
		if apiKey == "" then
			return false, nil, "llm.apiKey is empty — set it in config.lua (or getgenv().RoAgentConfig)"
		end
		if baseUrl:sub(1, 7) ~= "http://" and baseUrl:sub(1, 8) ~= "https://" then
			return false, nil, "llm.baseUrl must start with http:// or https://"
		end

		local wireMessages: { any } = {
			{ role = "system", content = systemPrompt },
		}
		for _, m in ipairs(messages) do
			if typeof(m) == "table" then
				local t = m :: { [string]: any }
				table.insert(wireMessages, {
					role = tostring(t["role"] or "user"),
					content = tostring(t["content"] or ""),
				})
			end
		end

		local body, encErr = json.encode({
			model = model,
			messages = wireMessages,
			temperature = temperature,
		})
		if not body then
			return false, nil, "failed to encode request: " .. tostring(encErr)
		end

		local url = buildUrl(baseUrl)
		local lastErr = "LLM request failed"
		local attempts = math.floor(maxRetries)

		for attempt = 1, attempts do
			if attempt > 1 then
				task.wait(0.5 * (2 ^ (attempt - 2)))
			end
			local ok, result, reqErr = cap.request({
				Url = url,
				Method = "POST",
				Headers = {
					["Authorization"] = "Bearer " .. apiKey,
					["Content-Type"] = "application/json",
				},
				Body = body :: string,
				Timeout = timeoutSec,
			})
			if not ok or not result then
				lastErr = "HTTP request failed: " .. tostring(reqErr)
				continue
			end

			local status = result.StatusCode
			local respBody = result.Body

			if status < 200 or status >= 300 then
				lastErr = string.format("provider HTTP %d: %s", status, truncate(respBody, 300))
				if status == 429 or status >= 500 then
					continue
				end
				break
			end

			local decoded, decErr = json.decode(respBody)
			if decErr or typeof(decoded) ~= "table" then
				lastErr = "invalid JSON from provider: " .. tostring(decErr)
				continue
			end

			local root = decoded :: { [string]: any }
			local choices = root["choices"]
			if typeof(choices) ~= "table" or #choices == 0 then
				lastErr = "provider response missing choices[1]"
				continue
			end
			local first = (choices :: { any })[1]
			if typeof(first) ~= "table" then
				lastErr = "provider response choices[1] is not an object"
				continue
			end
			local message = (first :: { [string]: any })["message"]
			if typeof(message) ~= "table" then
				lastErr = "provider response missing message"
				continue
			end
			local content = (message :: { [string]: any })["content"]
			if typeof(content) ~= "string" then
				lastErr = "provider response missing message.content"
				continue
			end
			return true, content :: string, nil
		end

		return false, nil, lastErr
	end

	return { chat = chat }
end

return OpenAI
