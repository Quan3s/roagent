--!strict
-- ModuleScript: RoAgent > tools > init
-- Tool registry: hợp nhất 8 nhóm tool (fs, luau, game, ui, http,
-- memory, debug, input) thành một bảng { name -> fn(args) -> ToolResult }.
-- Các module tool được inject qua deps.modules (DI) để entry point
-- (Studio hay executor) tự nạp module theo cách của nó.

local Registry = {}

export type ToolFn = (any) -> any
export type Deps = {
	cap: any,
	hud: any,
	memory: any,
	safety: any,
	modules: {
		Fs: any,
		Luau: any,
		Game: any,
		Ui: any,
		Http: any,
		MemoryTools: any,
		Debug: any,
		Input: any,
	},
}

--- Dựng registry hoàn chỉnh. Thiếu module/tool nào thì error ngay lúc
--- khởi động (lỗi lập trình) thay vì lỗi âm thầm giữa phiên chạy.
function Registry.build(deps: Deps): { [string]: ToolFn }
	if typeof(deps) ~= "table" then
		error("[RoAgent] Registry.build: deps is required")
	end
	if typeof(deps.modules) ~= "table" then
		error("[RoAgent] Registry.build: deps.modules is required")
	end
	local m = deps.modules
	for _, key in ipairs({ "Fs", "Luau", "Game", "Ui", "Http", "MemoryTools", "Debug", "Input" }) do
		local mod = (m :: any)[key]
		if typeof(mod) ~= "table" or typeof(mod["register"]) ~= "function" then
			error("[RoAgent] Registry.build: deps.modules." .. key .. " with register() is required")
		end
	end
	if deps.cap == nil then
		error("[RoAgent] Registry.build: deps.cap is required")
	end
	if deps.memory == nil then
		error("[RoAgent] Registry.build: deps.memory is required")
	end

	local registry: { [string]: ToolFn } = {}
	local function register(tbl: { [string]: ToolFn })
		for name, fn in tbl do
			if registry[name] ~= nil then
				error("[RoAgent] duplicate tool registration: " .. name)
			end
			registry[name] = fn
		end
	end

	m.Fs.register(deps.cap, register)
	m.Luau.register(deps.cap, register)
	m.Game.register(deps.safety, register)
	m.Ui.register(deps.hud, register)
	m.Http.register(deps.cap, register)
	m.MemoryTools.register(deps.memory, register)
	m.Debug.register(deps.hud, register)
	m.Input.register(register)

	return registry
end

--- Danh sách tên tool đã đăng ký, sắp xếp alphabet.
function Registry.names(registry: { [string]: ToolFn }): { string }
	local out: { string } = {}
	for name in registry do
		table.insert(out, name)
	end
	table.sort(out)
	return out
end

return Registry
