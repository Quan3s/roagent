--!strict
-- Script (chunk) chạy trong executor — KHÔNG phải LocalScript trong game.
-- Cách dùng trong executor (file nằm ở thư mục làm việc của executor):
--   loadstring(readfile("roagent/bootstrap.lua"))()
-- Nó nạp mọi module trong roagent/src/ bằng readfile+loadstring rồi
-- gọi App.start. Chỉnh thư mục gốc bằng getgenv().RoAgentRoot,
-- ghi đè config bằng getgenv().RoAgentConfig = { llm = {...}, ... }.

-- Nhiều executor đặt loadstring/readfile/request trong chuỗi env
-- (metatable __index) chứ không phải key thô trong _G, nên phải tra
-- cứu tôn trọng metatable: env của chunk -> _G -> getgenv().
local function rawGlobal(name: string): any
	local candidates: { any } = {}
	local okEnv, env = pcall(function(): any
		return getfenv(1)
	end)
	if okEnv and typeof(env) == "table" then
		table.insert(candidates, env)
	end
	table.insert(candidates, _G :: any)
	local okGg, getgenvFn = pcall(function(): any
		return getgenv
	end)
	if okGg and typeof(getgenvFn) == "function" then
		local okE, genv = pcall(getgenvFn :: () -> any)
		if okE and typeof(genv) == "table" then
			table.insert(candidates, genv)
		end
	end
	for _, candidate in ipairs(candidates) do
		local ok, value = pcall(function(): any
			return (candidate :: any)[name]
		end)
		if ok and value ~= nil then
			return value
		end
		local raw = rawget(candidate :: any, name)
		if raw ~= nil then
			return raw
		end
	end
	return nil
end

local ROOT = "roagent"
local rootOverride = rawGlobal("RoAgentRoot")
if typeof(rootOverride) == "string" and rootOverride ~= "" then
	ROOT = rootOverride :: string
end

local readfileFn = rawGlobal("readfile")
local loadstringFn = rawGlobal("loadstring")
if typeof(readfileFn) ~= "function" then
	error("[RoAgent] readfile() unavailable — bootstrap cần executor có readfile (vd Synapse-class/Solara/Delta...). Trong Studio hãy dùng src/init.lua.")
end
if typeof(loadstringFn) ~= "function" then
	error("[RoAgent] loadstring() unavailable — bootstrap cần executor có loadstring.")
end

local cache: { [string]: any } = {}

local function loadModule(relPath: string): any
	local cached = cache[relPath]
	if cached ~= nil then
		return cached
	end
	print("[RoAgent] loading module: " .. relPath)
	local fullPath = ROOT .. "/src/" .. relPath
	local okRead, code = pcall(readfileFn, fullPath)
	if not okRead or typeof(code) ~= "string" then
		error(
			"[RoAgent] cannot read "
				.. fullPath
				.. " ("
				.. tostring(code)
				.. ") — kiểm tra RoAgentRoot và cấu trúc thư mục roagent/src"
		)
	end
	local okLoad, chunkOrErr = pcall(loadstringFn, code :: string)
	if not okLoad or typeof(chunkOrErr) ~= "function" then
		error("[RoAgent] parse failed for " .. relPath .. ": " .. tostring(chunkOrErr))
	end
	local okRun, moduleResult = pcall(chunkOrErr :: () -> any)
	if not okRun then
		error("[RoAgent] load failed for " .. relPath .. ": " .. tostring(moduleResult))
	end
	cache[relPath] = moduleResult
	return moduleResult
end

-- AGENTS.md ở thư mục gốc (nếu có) làm mặc định; thiếu thì dùng bản nhúng.
local agentsMdText: string? = nil
do
	local okAgents, agentsCode = pcall(readfileFn, ROOT .. "/AGENTS.md")
	if okAgents and typeof(agentsCode) == "string" then
		agentsMdText = agentsCode :: string
	end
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
	AgentsMd = agentsMdText or loadModule("prompts/agents_md.lua"),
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

print("[RoAgent] modules loaded from disk (" .. ROOT .. ") — starting App...")
local startFn = function(): any
	return modules.App.start(modules)
end
local okStart: boolean
local startResult: any
if typeof(debug) == "table" and typeof((debug :: any)["traceback"]) == "function" then
	okStart, startResult = xpcall(startFn, (debug :: any)["traceback"])
else
	okStart, startResult = pcall(startFn)
end
if not okStart then
	warn("[RoAgent] App.start FAILED: " .. tostring(startResult))
	print("[RoAgent] App.start FAILED: " .. tostring(startResult))
	return nil
end
print("[RoAgent] started OK — pill 🤖 ở góc dưới-phải, phím RightControl đóng/mở HUD")
return startResult
