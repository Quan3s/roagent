--!strict
-- ModuleScript: RoAgent > app
-- Điểm đấu nối duy nhất: nhận bảng module + config đã merge, dựng
-- Theme/Memory/HUD/Tools/LLM/Agent và trả handle điều khiển.
-- Cả hai entry (src/init.lua cho Studio/Rojo và bootstrap.lua cho
-- executor) đều gọi App.start(modules, overrides?) giống nhau.

local App = {}

export type Modules = {
	Config: any,
	Json: any,
	Capabilities: any,
	Theme: any,
	Components: any,
	Hud: any,
	Memory: any,
	Settings: any,
	AgentsMd: string?,
	OpenAI: any,
	Agent: any,
	SystemPrompt: string,
	Registry: any,
	Fs: any,
	LuauTools: any,
	GameTools: any,
	UiTools: any,
	HttpTools: any,
	MemoryTools: any,
	DebugTools: any,
	InputTools: any,
}

local function cloneTable(t: { [string]: any }): { [string]: any }
	local out: { [string]: any } = {}
	for k, v in t do
		out[k] = v
	end
	return out
end

--- Merge overrides (getgenv().RoAgentConfig) lên config mặc định.
--- Merge nông theo từng nhóm (llm/agent/ui/memory/safety) và theo rootDir.
local function mergeConfig(base: any, overrides: any): any
	if typeof(base) ~= "table" then
		error("[RoAgent] App.start: modules.Config table is required")
	end
	local result: { [string]: any } = cloneTable(base :: { [string]: any })
	for _, group in ipairs({ "llm", "agent", "ui", "memory", "safety" }) do
		local g = result[group]
		if typeof(g) == "table" then
			result[group] = cloneTable(g :: { [string]: any })
		end
	end
	if typeof(overrides) ~= "table" then
		return result
	end
	local ov = overrides :: { [string]: any }
	if typeof(ov["rootDir"]) == "string" then
		result["rootDir"] = ov["rootDir"]
	end
	for _, group in ipairs({ "llm", "agent", "ui", "memory", "safety" }) do
		local og = ov[group]
		local rg = result[group]
		if typeof(og) == "table" and typeof(rg) == "table" then
			local merged = cloneTable(rg :: { [string]: any })
			for k, v in og :: { [string]: any } do
				merged[k] = v
			end
			result[group] = merged
		end
	end
	return result
end

local function runtimeOverride(): any
	local getgenvFn = rawget(_G :: any, "getgenv")
	if typeof(getgenvFn) ~= "function" then
		return nil
	end
	local ok, env = pcall(getgenvFn)
	if not ok or typeof(env) ~= "table" then
		return nil
	end
	local e = env :: { [string]: any }
	return e["RoAgentConfig"] or e["__ROAGENT_CONFIG"]
end

--- Khởi động RoAgent. Trả handle { hud, agent, tools, memory, config, destroy }.
function App.start(modules: Modules, overrides: any?): any
	if typeof(modules) ~= "table" then
		error("[RoAgent] App.start: modules table is required")
	end
	local required = {
		"Config",
		"Json",
		"Capabilities",
		"Theme",
		"Components",
		"Hud",
		"Memory",
		"Settings",
		"OpenAI",
		"Agent",
		"Registry",
		"Fs",
		"LuauTools",
		"GameTools",
		"UiTools",
		"HttpTools",
		"MemoryTools",
		"DebugTools",
		"InputTools",
	}
	for _, key in ipairs(required) do
		if (modules :: any)[key] == nil then
			error("[RoAgent] App.start: modules." .. key .. " is required")
		end
	end
	if typeof(modules.SystemPrompt) ~= "string" then
		error("[RoAgent] App.start: modules.SystemPrompt (string) is required")
	end

	local config = mergeConfig(modules.Config, overrides or runtimeOverride())

	modules.Theme.set(tostring(config.ui.theme or "dark"))

	-- Settings người dùng đã lưu trong GUI (baseUrl/model/apiKey/prompt).
	-- Nạp trước khi dựng LLM/HUD để adapter và ô nhập dùng ngay giá trị cũ.
	local memDir = ".roagent"
	if typeof(config.memory) == "table" and typeof(config.memory.dir) == "string" then
		memDir = config.memory.dir :: string
	end
	local settingsPath = tostring(config.rootDir or "roagent") .. "/" .. memDir .. "/settings.json"
	local savedSettings: { [string]: any } = {}
	local loadedSettings = modules.Settings.load(modules.Capabilities, modules.Json, settingsPath)
	if typeof(loadedSettings) == "table" then
		savedSettings = loadedSettings :: { [string]: any }
	end
	if typeof(savedSettings["llm"]) == "table" then
		local savedLlm = savedSettings["llm"] :: { [string]: any }
		for _, key in ipairs({ "baseUrl", "model", "apiKey" }) do
			if typeof(savedLlm[key]) == "string" then
				config.llm[key] = savedLlm[key]
			end
		end
		for _, key in ipairs({ "timeoutSec", "maxRetries", "temperature" }) do
			if typeof(savedLlm[key]) == "number" then
				config.llm[key] = savedLlm[key]
			end
		end
	end
	local promptState = {
		system = if typeof(savedSettings["systemPrompt"]) == "string" and savedSettings["systemPrompt"] ~= ""
			then savedSettings["systemPrompt"]
			else modules.SystemPrompt,
		agents = if typeof(savedSettings["agentsMd"]) == "string"
			then savedSettings["agentsMd"]
			else if typeof(modules.AgentsMd) == "string" then modules.AgentsMd else "",
	}
	local function buildEffectivePrompt(): string
		local text: string = promptState.system
		if promptState.agents ~= "" then
			text ..= "\n\n# AGENTS.md — project instructions\n" .. promptState.agents
		end
		return text
	end

	local memory = modules.Memory.new({
		json = modules.Json,
		cap = modules.Capabilities,
		config = config,
	})
	memory:load()

	local agent: any = nil
	local hud: any = nil
	hud = modules.Hud.new({
		theme = modules.Theme,
		components = modules.Components,
		config = config,
		onGoal = function(goal: string)
			if agent == nil then
				warn("[RoAgent] agent not ready yet")
				return
			end
			task.spawn(function()
				agent:run(goal)
			end)
		end,
		onSaveSettings = function(values: any): (boolean, string?)
			if typeof(values) ~= "table" then
				return false, "settings must be a table"
			end
			local v = values :: { [string]: any }
			-- Cập nhật bảng config sống: adapter LLM đọc giá trị mới ngay.
			if typeof(v["baseUrl"]) == "string" then
				config.llm.baseUrl = v["baseUrl"]
			end
			if typeof(v["model"]) == "string" then
				config.llm.model = v["model"]
			end
			if typeof(v["apiKey"]) == "string" then
				config.llm.apiKey = v["apiKey"]
			end
			if typeof(v["systemPrompt"]) == "string" then
				promptState.system = v["systemPrompt"] :: string
			end
			if typeof(v["agentsMd"]) == "string" then
				promptState.agents = v["agentsMd"] :: string
			end
			if agent ~= nil then
				agent:setSystemPrompt(buildEffectivePrompt())
			end
			local toSave = {
				llm = {
					baseUrl = config.llm.baseUrl,
					model = config.llm.model,
					apiKey = config.llm.apiKey,
					timeoutSec = config.llm.timeoutSec,
					maxRetries = config.llm.maxRetries,
					temperature = config.llm.temperature,
				},
				systemPrompt = promptState.system,
				agentsMd = promptState.agents,
			}
			return modules.Settings.save(modules.Capabilities, modules.Json, settingsPath, toSave)
		end,
		onResetSettings = function(): any
			return {
				baseUrl = modules.Config.llm.baseUrl,
				model = modules.Config.llm.model,
				apiKey = modules.Config.llm.apiKey,
				systemPrompt = modules.SystemPrompt,
				agentsMd = if typeof(modules.AgentsMd) == "string" then modules.AgentsMd else "",
			}
		end,
		initialLayout = savedSettings["layout"],
		onPersistLayout = function(layout: any)
			local current = modules.Settings.load(modules.Capabilities, modules.Json, settingsPath)
			local toSave: { [string]: any } = if typeof(current) == "table"
				then current :: { [string]: any }
				else {}
			toSave["layout"] = layout
			modules.Settings.save(modules.Capabilities, modules.Json, settingsPath, toSave)
		end,
	})

	local tools = modules.Registry.build({
		cap = modules.Capabilities,
		hud = hud,
		memory = memory,
		safety = config.safety,
		modules = {
			Fs = modules.Fs,
			Luau = modules.LuauTools,
			Game = modules.GameTools,
			Ui = modules.UiTools,
			Http = modules.HttpTools,
			MemoryTools = modules.MemoryTools,
			Debug = modules.DebugTools,
			Input = modules.InputTools,
		},
	})

	local llm = modules.OpenAI.new({
		json = modules.Json,
		cap = modules.Capabilities,
		llm = config.llm,
	})

	agent = modules.Agent.new({
		llm = llm,
		tools = tools,
		memory = memory,
		hud = hud,
		config = config,
		systemPrompt = buildEffectivePrompt(),
		json = modules.Json,
	})

	hud:setTools(agent:toolNames())
	hud:setSettingsValues({
		baseUrl = config.llm.baseUrl,
		model = config.llm.model,
		apiKey = config.llm.apiKey,
		systemPrompt = promptState.system,
		agentsMd = promptState.agents,
		statusText = if next(savedSettings) ~= nil
			then "Đã nạp từ settings.json đã lưu."
			else "Đang dùng mặc định — điền rồi bấm Lưu.",
	})
	local facts = memory:facts()
	local summary = "Facts đã nhớ: " .. (#facts)
	if #facts > 0 then
		local last: { string } = {}
		local startIdx = math.max(#facts - 9, 1)
		for i = startIdx, #facts do
			table.insert(last, "- " .. facts[i])
		end
		summary ..= "\n\n" .. table.concat(last, "\n")
	end
	hud:setMemorySummary(summary .. "\n\n(Recall tại mục Memory tab hoặc dùng memory_recall)")

	local hasExecutor = modules.Capabilities.hasExecutorApis()
	if hasExecutor then
		hud:log("ok", tostring(config.agent.name or "RoAgent") .. " sẵn sàng (executor APIs khả dụng).")
	else
		hud:log(
			"info",
			tostring(config.agent.name or "RoAgent")
				.. " sẵn sàng — chế độ Studio/client thường: fs/luau_eval/http cần executor, game_* và ui_* dùng được."
		)
	end
	hud:toast("🤖 " .. tostring(config.agent.name or "RoAgent") .. " đã sẵn sàng", "success")

	print("[RoAgent] App.start OK")

	return {
		hud = hud,
		agent = agent,
		tools = tools,
		memory = memory,
		config = config,
		destroy = function()
			hud:destroy()
		end,
	}
end

return App
