--!strict
-- ModuleScript: RoAgent > tools > ui
-- Cầu nối tool -> HUD: ui_create_window/ui_update/ui_log/ui_toast/ui_close.
-- HUD được inject qua deps, nhóm tool này không tự tạo GUI.

local UiTools = {}

export type ToolResult = {
	success: boolean,
	data: any?,
	error: string?,
}

export type RegisterFn = ({ [string]: (any) -> ToolResult }) -> ()

local VALID_STATES: { [string]: boolean } = {
	idle = true,
	thinking = true,
	acting = true,
	success = true,
	error = true,
	waiting = true,
}

local VALID_LOG_KINDS: { [string]: boolean } = {
	info = true,
	ok = true,
	err = true,
	tool = true,
	thought = true,
	debug = true,
}

--- Đăng ký nhóm ui_* vào registry. hud = đối tượng Hud (hoặc nil).
function UiTools.register(hud: any, register: RegisterFn)
	local function ready(): (boolean, string?)
		if hud == nil then
			return false, "HUD is not mounted"
		end
		return true, nil
	end

	register({
		ui_create_window = function(_args: any): ToolResult
			local okReady, err = ready()
			if not okReady then
				return { success = false, error = err }
			end
			hud:setExpanded(true)
			hud:setState("idle")
			return { success = true, data = { mounted = true } }
		end,

		ui_update = function(args: any): ToolResult
			local okReady, err = ready()
			if not okReady then
				return { success = false, error = err }
			end
			if typeof(args) ~= "table" then
				return { success = false, error = "args must be a table" }
			end
			local a = args :: { [string]: any }
			local applied: { string } = {}

			if a["thought"] ~= nil then
				if typeof(a["thought"]) ~= "string" then
					return { success = false, error = "arg 'thought' must be a string" }
				end
				hud:setThought(a["thought"] :: string)
				table.insert(applied, "thought")
			end
			if a["plan"] ~= nil then
				if typeof(a["plan"]) ~= "table" then
					return { success = false, error = "arg 'plan' must be an array" }
				end
				hud:setPlan(a["plan"])
				table.insert(applied, "plan")
			end
			if a["goal"] ~= nil then
				if typeof(a["goal"]) ~= "string" then
					return { success = false, error = "arg 'goal' must be a string" }
				end
				hud:setGoal(a["goal"] :: string)
				table.insert(applied, "goal")
			end
			if a["state"] ~= nil then
				if typeof(a["state"]) ~= "string" or not VALID_STATES[a["state"] :: string] then
					return { success = false, error = "arg 'state' must be one of idle|thinking|acting|success|error|waiting" }
				end
				hud:setState(a["state"] :: string)
				table.insert(applied, "state")
			end

			return { success = true, data = { applied = applied } }
		end,

		ui_log = function(args: any): ToolResult
			local okReady, err = ready()
			if not okReady then
				return { success = false, error = err }
			end
			if typeof(args) ~= "table" then
				return { success = false, error = "args must be a table" }
			end
			local a = args :: { [string]: any }
			local message = a["message"]
			if typeof(message) ~= "string" then
				return { success = false, error = "arg 'message' must be a string" }
			end
			local level = a["level"] or a["kind"] or "info"
			if typeof(level) ~= "string" or not VALID_LOG_KINDS[level :: string] then
				return { success = false, error = "arg 'level' must be one of info|ok|err|tool|thought|debug" }
			end
			local detail: string? = nil
			if a["detail"] ~= nil then
				if typeof(a["detail"]) ~= "string" then
					return { success = false, error = "arg 'detail' must be a string" }
				end
				detail = a["detail"] :: string
			end
			hud:log(level :: string, message :: string, detail)
			return { success = true, data = { logged = true } }
		end,

		ui_toast = function(args: any): ToolResult
			local okReady, err = ready()
			if not okReady then
				return { success = false, error = err }
			end
			if typeof(args) ~= "table" then
				return { success = false, error = "args must be a table" }
			end
			local a = args :: { [string]: any }
			local message = a["message"]
			if typeof(message) ~= "string" or message == "" then
				return { success = false, error = "arg 'message' must be a non-empty string" }
			end
			local kind = a["kind"] or a["type"]
			if kind ~= nil and typeof(kind) ~= "string" then
				return { success = false, error = "arg 'kind' must be a string" }
			end
			hud:toast(message :: string, kind :: string?)
			return { success = true, data = { shown = true } }
		end,

		ui_close = function(_args: any): ToolResult
			local okReady, err = ready()
			if not okReady then
				return { success = false, error = err }
			end
			hud:setExpanded(false)
			return { success = true, data = { closed = true } }
		end,
	})
end

return UiTools
