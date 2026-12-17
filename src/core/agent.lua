--!strict
-- ModuleScript: RoAgent > core > agent
-- Vòng lặp ReAct (spec §4): THINK -> PLAN -> ACT (đúng 1 tool) ->
-- OBSERVE -> REFLECT, lặp tới khi LLM gọi finish hoặc chạm maxSteps.
-- finish/ask_user được chặn ở đây thay vì nằm trong registry.
-- Mọi lỗi (JSON hỏng, tool lỗi, LLM lỗi) đều được ghi vào memory/HUD
-- và xử lý theo failure policy: retry -> ask_user sau 3 lỗi liên tiếp.

local Agent = {}
Agent.__index = Agent

export type AgentDeps = {
	llm: any,
	tools: any,
	memory: any,
	hud: any,
	config: any,
	systemPrompt: string,
	json: any,
}

local MAX_CONSECUTIVE_FAILURES = 3

local function noop() end

local function hudShim(): any
	return {
		setExpanded = noop,
		setState = noop,
		setGoal = noop,
		setThought = noop,
		setPlan = noop,
		log = noop,
		toast = noop,
		setTools = noop,
		setMemorySummary = noop,
		promptUser = function(): string
			return ""
		end,
	}
end

--- Ép giá trị về dạng JSON-an-toàn (Instance/userdata -> mô tả chuỗi).
local function sanitize(value: any, depth: number): any
	if depth > 8 then
		return tostring(value)
	end
	local tv = typeof(value)
	if tv == "nil" or tv == "boolean" or tv == "number" or tv == "string" then
		return value
	end
	if tv == "table" then
		local out: { [any]: any } = {}
		for k, v in value :: { [any]: any } do
			local key: any = k
			local ktv = typeof(k)
			if ktv ~= "string" and ktv ~= "number" then
				key = tostring(k)
			end
			out[key] = sanitize(v, depth + 1)
		end
		return out
	end
	return { __type = tv, value = tostring(value) }
end

local function stripFences(text: string): string
	local s = text:gsub("^%s+", ""):gsub("%s+$", "")
	s = s:gsub("^```[^\n]*\n", "")
	s = s:gsub("^```[^\n]*$", "")
	s = s:gsub("```%s*$", "")
	return s
end

function Agent.new(deps: AgentDeps): any
	if typeof(deps.llm) ~= "table" or typeof(deps.llm.chat) ~= "function" then
		error("[RoAgent] Agent.new: deps.llm.chat is required")
	end
	if typeof(deps.tools) ~= "table" then
		error("[RoAgent] Agent.new: deps.tools registry is required")
	end
	if typeof(deps.memory) ~= "table" then
		error("[RoAgent] Agent.new: deps.memory is required")
	end
	if typeof(deps.json) ~= "table" then
		error("[RoAgent] Agent.new: deps.json is required")
	end

	local self = setmetatable({}, Agent) :: any
	self._llm = deps.llm
	self._tools = deps.tools
	self._memory = deps.memory
	self._hud = deps.hud or hudShim()
	self._json = deps.json
	self._systemPrompt = deps.systemPrompt or ""
	self._running = false

	local name = "RoAgent"
	local maxSteps = 30
	if typeof(deps.config) == "table" and typeof(deps.config.agent) == "table" then
		name = tostring(deps.config.agent.name or name)
		local ms = tonumber(deps.config.agent.maxSteps)
		if ms and ms > 0 then
			maxSteps = math.floor(ms)
		end
	end
	self._name = name
	self._maxSteps = maxSteps
	self._toolNames = {}
	for toolName in deps.tools do
		table.insert(self._toolNames, toolName)
	end
	table.insert(self._toolNames, "ask_user")
	table.insert(self._toolNames, "finish")
	table.sort(self._toolNames)
	return self
end

function Agent:_encode(value: any): string
	local encoded = self._json.encode(sanitize(value, 0))
	if encoded then
		return encoded :: string
	end
	return tostring(value)
end

function Agent:_pushToolResult(result: any)
	self._memory:pushMessage("tool", self:_encode(result))
end

function Agent:_askUserOrStop(prompt: string): (boolean, string)
	self._hud:setState("waiting")
	local answer = self._hud:promptUser(prompt)
	if answer == "" or answer:lower() == "stop" then
		return false, ""
	end
	self._memory:pushMessage("user", answer)
	return true, answer
end

function Agent:_loop(goal: string): (boolean, string)
	local hud: any = self._hud
	local memory: any = self._memory

	hud:setGoal(goal)
	hud:setThought("Bắt đầu nhiệm vụ…")
	hud:setPlan({})
	hud:setState("thinking")
	hud:log("info", "🎯 " .. goal)
	memory:pushMessage("user", goal)

	local recalled = memory:recall(goal, 5)
	if #recalled > 0 then
		memory:pushMessage("user", "[Long-term memory liên quan]\n- " .. table.concat(recalled, "\n- "))
	end

	local consecutiveFailures = 0

	for step = 1, self._maxSteps do
		memory:setWorking("step", step)
		memory:setWorking("goal", goal)
		hud:setState("thinking")
		hud:log("debug", string.format("step %d/%d", step, self._maxSteps))

		local okCall, content, callErr = self._llm.chat(self._systemPrompt, memory:messages())
		if not okCall or not content then
			local errText = "LLM call failed: " .. tostring(callErr)
			hud:log("err", errText)
			self:_pushToolResult({ success = false, error = errText })
			consecutiveFailures += 1
			if consecutiveFailures >= MAX_CONSECUTIVE_FAILURES then
				local keepGoing = self:_askUserOrStop("LLM lỗi liên tiếp. Nhập hướng dẫn tiếp (hoặc 'stop'):")
				if not keepGoing then
					hud:setState("error")
					hud:toast("✗ " .. errText, "error")
					return false, errText
				end
				consecutiveFailures = 0
			end
			continue
		end

		memory:pushMessage("assistant", content :: string)

		local decoded, decErr = self._json.decode(stripFences(content :: string))
		if decErr or typeof(decoded) ~= "table" then
			local errText = "malformed JSON from LLM: " .. tostring(decErr)
			hud:log("err", errText, stripFences(content :: string):sub(1, 500))
			self:_pushToolResult({
				success = false,
				error = errText .. ". Reply with valid JSON only, exactly one tool call.",
			})
			consecutiveFailures += 1
			if consecutiveFailures >= MAX_CONSECUTIVE_FAILURES then
				local keepGoing = self:_askUserOrStop("LLM trả JSON hỏng liên tiếp. Nhập hướng dẫn tiếp (hoặc 'stop'):")
				if not keepGoing then
					hud:setState("error")
					return false, errText
				end
				consecutiveFailures = 0
			end
			continue
		end

		local response = decoded :: { [string]: any }
		local thought = response["thought"]
		if typeof(thought) == "string" and thought ~= "" then
			hud:setThought(thought :: string)
		end
		local plan = response["plan"]
		if typeof(plan) == "table" then
			hud:setPlan(plan)
		end

		local action = response["action"]
		if typeof(action) ~= "table" then
			local errText = "response missing action {tool, args}"
			hud:log("err", errText)
			self:_pushToolResult({ success = false, error = errText })
			consecutiveFailures += 1
			continue
		end
		local actionTable = action :: { [string]: any }
		local toolName = actionTable["tool"]
		if typeof(toolName) ~= "string" or toolName == "" then
			local errText = "action.tool must be a non-empty string"
			hud:log("err", errText)
			self:_pushToolResult({ success = false, error = errText })
			consecutiveFailures += 1
			continue
		end
		local toolArgs: any = actionTable["args"]
		if toolArgs == nil then
			toolArgs = {}
		end
		if typeof(toolArgs) ~= "table" then
			local errText = "action.args must be a table"
			hud:log("err", errText)
			self:_pushToolResult({ success = false, error = errText })
			consecutiveFailures += 1
			continue
		end
		toolName = toolName :: string

		-- finish ----------------------------------------------------
		if toolName == "finish" then
			local argsTable = toolArgs :: { [string]: any }
			local resultText = argsTable["result"]
			if typeof(resultText) ~= "string" or resultText == "" then
				resultText = "Hoàn thành (không có summary)."
			end
			local memoryNote = argsTable["memory"]
			if typeof(memoryNote) == "string" and memoryNote ~= "" then
				memory:remember(memoryNote :: string)
			end
			hud:setState("success")
			hud:setThought("Hoàn thành.")
			hud:log("ok", "✓ " .. (resultText :: string))
			hud:toast("✓ " .. (resultText :: string), "success")
			memory:setWorking("done", true)
			return true, resultText :: string
		end

		-- ask_user ---------------------------------------------------
		if toolName == "ask_user" then
			local argsTable = toolArgs :: { [string]: any }
			local question = argsTable["question"] or argsTable["prompt"] or "Cần bạn xác nhận:"
			hud:setState("waiting")
			hud:log("thought", "? " .. tostring(question))
			local answer = hud:promptUser(tostring(question))
			hud:setState("thinking")
			self:_pushToolResult({ success = true, data = { answer = answer } })
			if answer ~= "" and typeof(argsTable["remember"]) == "boolean" and argsTable["remember"] then
				memory:remember(tostring(question) .. " -> " .. answer)
			end
			consecutiveFailures = 0
			continue
		end

		-- tool thường -------------------------------------------------
		local toolFn = self._tools[toolName]
		if typeof(toolFn) ~= "function" then
			local errText = "unknown tool '" .. toolName .. "'"
			hud:log("err", errText)
			self:_pushToolResult({ success = false, error = errText })
			consecutiveFailures += 1
			if consecutiveFailures >= MAX_CONSECUTIVE_FAILURES then
				local keepGoing = self:_askUserOrStop("Tool lỗi liên tiếp. Nhập hướng dẫn tiếp (hoặc 'stop'):")
				if not keepGoing then
					hud:setState("error")
					return false, errText
				end
				consecutiveFailures = 0
			end
			continue
		end

		hud:setState("acting")
		hud:log("tool", "→ " .. toolName)
		local startedAt = os.clock()
		local okRun, runResult = pcall(toolFn, toolArgs)
		local elapsedMs = math.floor((os.clock() - startedAt) * 1000)

		local result: any
		if not okRun then
			result = { success = false, error = tostring(runResult) }
		elseif typeof(runResult) == "table" then
			result = runResult
			local rt = result :: { [string]: any }
			if typeof(rt["success"]) ~= "boolean" then
				rt["success"] = false
				rt["error"] = rt["error"] or "tool returned malformed result"
			end
		else
			result = { success = false, error = "tool returned non-table result" }
		end

		local resultTable = result :: { [string]: any }
		local detail = self:_encode({ args = toolArgs, result = result }):sub(1, 800)
		if resultTable["success"] then
			hud:log("ok", string.format("← %s (%dms)", toolName, elapsedMs), detail)
			consecutiveFailures = 0
		else
			hud:log(
				"err",
				string.format("← %s lỗi (%dms): %s", toolName, elapsedMs, tostring(resultTable["error"] or "unknown")),
				detail
			)
			consecutiveFailures += 1
		end
		self:_pushToolResult(result)

		if consecutiveFailures >= MAX_CONSECUTIVE_FAILURES then
			local keepGoing, answer = self:_askUserOrStop("Gặp 3 lỗi liên tiếp. Nhập hướng dẫn tiếp (hoặc 'stop'):")
			if not keepGoing then
				hud:setState("error")
				hud:toast("✗ Dừng sau lỗi liên tiếp.", "error")
				return false, "stopped after repeated failures"
			end
			hud:log("info", "↪ Tiếp tục theo hướng dẫn: " .. answer)
			consecutiveFailures = 0
		end
	end

	hud:setState("error")
	hud:log("err", "Vượt quá maxSteps (" .. self._maxSteps .. ")")
	hud:toast("✗ Vượt quá số bước tối đa.", "error")
	return false, "exceeded maxSteps"
end

--- Chạy một goal tới khi finish/maxSteps. Thread-safe theo nghĩa:
--- chạy lại khi đang bận sẽ bị từ chối bằng (false, "busy").
function Agent:run(goal: string): (boolean, string)
	if self._running then
		self._hud:log("err", "Agent đang bận nhiệm vụ khác.")
		self._hud:toast("Agent đang chạy — đợi xong rồi gửi tiếp.", "warning")
		return false, "busy"
	end
	self._running = true
	local ok, success, message = pcall(function(): (boolean, string)
		return self:_loop(goal)
	end)
	self._running = false
	if not ok then
		local errText = tostring(success)
		self._hud:log("err", "Agent crash: " .. errText)
		self._hud:setState("error")
		self._hud:toast("✗ Agent lỗi: " .. errText:sub(1, 120), "error")
		return false, errText
	end
	return success :: boolean, message :: string
end

--- Đổi system prompt tại chỗ (GUI Settings gọi khi người dùng lưu).
--- Prompt rỗng bị bỏ qua để tránh agent mất định danh.
function Agent:setSystemPrompt(text: string)
	if typeof(text) == "string" and text ~= "" then
		self._systemPrompt = text
	end
end

--- Tên các tool agent có thể gọi (kèm ask_user/finish) để hiển thị.
function Agent:toolNames(): { string }
	local out: { string } = {}
	for _, n in ipairs(self._toolNames) do
		table.insert(out, n)
	end
	return out
end

return Agent
