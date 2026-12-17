--!strict
-- LocalScript: StarterPlayerScripts > RoAgent > init
-- Entry cho Roblox Studio / Rojo (xem ../../default.project.json):
-- cây Instance phải có đúng cấu trúc thư mục của src/, trong đó mỗi
-- file .lua là một ModuleScript con. Entry này chỉ nạp module rồi
-- gọi App.start — toàn bộ logic nằm trong app.lua.

local root = script.Parent :: Instance

local function child(parent: Instance, name: string): Instance
	local found = parent:WaitForChild(name, 10)
	if not found then
		error(
			"[RoAgent] missing '"
				.. name
				.. "' under "
				.. parent:GetFullName()
				.. " — hãy sync bằng Rojo (default.project.json) hoặc import đúng cấu trúc thư mục của src/"
		)
	end
	return found :: Instance
end

local function req(parent: Instance, name: string): any
	return require(child(parent, name))
end

local core = child(root, "core")
local llmFolder = child(root, "llm")
local prompts = child(root, "prompts")
local toolsFolder = child(root, "tools")
local uiFolder = child(root, "ui")
local utils = child(root, "utils")

local modules: { [string]: any } = {
	Config = req(root, "config"),
	Json = req(utils, "json"),
	Capabilities = req(utils, "capabilities"),
	Theme = req(uiFolder, "theme"),
	Components = req(uiFolder, "components"),
	Hud = req(uiFolder, "hud"),
	Memory = req(core, "memory"),
	Settings = req(core, "settings"),
	OpenAI = req(llmFolder, "openai"),
	Agent = req(core, "agent"),
	SystemPrompt = req(prompts, "system"),
	AgentsMd = req(prompts, "agents_md"),
	Registry = req(toolsFolder, "init"),
	Fs = req(toolsFolder, "fs"),
	LuauTools = req(toolsFolder, "luau"),
	GameTools = req(toolsFolder, "game"),
	UiTools = req(toolsFolder, "ui"),
	HttpTools = req(toolsFolder, "http"),
	MemoryTools = req(toolsFolder, "memory"),
	DebugTools = req(toolsFolder, "debug"),
	InputTools = req(toolsFolder, "input"),
}

local App = req(root, "app")
App.start(modules)
