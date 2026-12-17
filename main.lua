--!strict
-- Entry executor qua GitHub raw — chỉ cần chạy đúng 1 dòng trong executor:
--   loadstring(game:HttpGet("https://raw.githubusercontent.com/Quan3s/roagent/main/main.lua"))()
-- Script này tự tải toàn bộ module trong src/ + AGENTS.md từ GitHub raw
-- rồi gọi App.start. Muốn đổi owner/repo/branch: sửa BASE_URL ở dưới
-- hoặc đặt getgenv().RoAgentBaseUrl trước khi chạy.
-- (OWNER mặc định "Quan3s" suy từ git identity của máy phát triển;
-- nếu repo nằm dưới tài khoản khác hãy sửa dòng BASE_URL bên dưới.)

local BASE_URL = "https://raw.githubusercontent.com/Quan3s/roagent/main/"

local function rawGlobal(name: string): any
	local fromEnv = rawget(_G :: any, name)
	if fromEnv ~= nil then
		return fromEnv
	end
	local getgenvFn = rawget(_G :: any, "getgenv")
	if typeof(getgenvFn) == "function" then
		local ok, env = pcall(getgenvFn)
		if ok and typeof(env) == "table" then
			return rawget(env :: any, name)
		end
	end
	return nil
end

local baseOverride = rawGlobal("RoAgentBaseUrl")
if typeof(baseOverride) == "string" and baseOverride ~= "" then
	BASE_URL = baseOverride :: string
end
if BASE_URL:sub(-1) ~= "/" then
	BASE_URL ..= "/"
end
if BASE_URL:find("<") then
	error(
		"[RoAgent] BASE_URL chưa được điền: hãy sửa BASE_URL trong main.lua "
			.. "(thay <OWNER>) hoặc đặt getgenv().RoAgentBaseUrl = "
			.. "'https://raw.githubusercontent.com/<owner>/<repo>/<branch>/' trước khi load."
	)
end

local loadstringFn = rawGlobal("loadstring")
if typeof(loadstringFn) ~= "function" then
	error("[RoAgent] loadstring() unavailable — main.lua cần executor có loadstring.")
end

--- Tải text của một URL: ưu tiên request() của executor, fallback game:HttpGet.
local function fetchText(url: string): (string?, string?)
	local reqFn = rawGlobal("request") or rawGlobal("http_request")
	if typeof(reqFn) == "function" then
		local okReq, res = pcall(reqFn, { Url = url, Method = "GET" })
		if okReq and typeof(res) == "table" then
			local resTable = res :: { [string]: any }
			local body = resTable["Body"] or resTable["body"]
			if typeof(body) == "string" and body ~= "" then
				return body :: string, nil
			end
		end
	end
	local okHttp, text = pcall(function(): string
		return game:HttpGet(url, true)
	end)
	if not okHttp then
		return nil, tostring(text)
	end
	if typeof(text) ~= "string" then
		return nil, "HttpGet returned non-string"
	end
	return text :: string, nil
end

local cache: { [string]: any } = {}

local function loadModule(relPath: string): any
	local cached = cache[relPath]
	if cached ~= nil then
		return cached
	end
	local url = BASE_URL .. "src/" .. relPath
	local text, fetchErr = fetchText(url)
	if not text then
		error("[RoAgent] fetch failed: " .. url .. " (" .. tostring(fetchErr) .. ")")
	end
	local okLoad, chunkOrErr = pcall(loadstringFn, text :: string)
	if not okLoad or typeof(chunkOrErr) ~= "function" then
		error("[RoAgent] parse failed for " .. relPath .. " from " .. url .. ": " .. tostring(chunkOrErr))
	end
	local okRun, moduleResult = pcall(chunkOrErr :: () -> any)
	if not okRun then
		error("[RoAgent] load failed for " .. relPath .. ": " .. tostring(moduleResult))
	end
	cache[relPath] = moduleResult
	return moduleResult
end

local agentsMdText = fetchText(BASE_URL .. "AGENTS.md")
if not agentsMdText then
	agentsMdText = loadModule("prompts/agents_md.lua")
end

local modules = {
	Config = loadModule("config.lua"),
	Json = loadModule("utils/json.lua"),
	Capabilities = loadModule("utils/capabilities.lua"),
	Theme = loadModule("ui/theme.lua"),
	Components = loadModule("ui/components.lua"),
	Hud = loadModule("ui/hud.lua"),
	Memory = loadModule("core/memory.lua"),
	Settings = loadModule("core/settings.lua"),
	AgentsMd = agentsMdText,
	OpenAI = loadModule("llm/openai.lua"),
	Agent = loadModule("core/agent.lua"),
	SystemPrompt = loadModule("prompts/system.lua"),
	Registry = loadModule("tools/init.lua"),
	Fs = loadModule("tools/fs.lua"),
	LuauTools = loadModule("tools/luau.lua"),
	GameTools = loadModule("tools/game.lua"),
	UiTools = loadModule("tools/ui.lua"),
	HttpTools = loadModule("tools/http.lua"),
	MemoryTools = loadModule("tools/memory.lua"),
	DebugTools = loadModule("tools/debug.lua"),
	InputTools = loadModule("tools/input.lua"),
	App = loadModule("app.lua"),
}

print("[RoAgent] modules loaded from " .. BASE_URL)
return modules.App.start(modules)
