--!strict
-- ModuleScript: RoAgent > tools > input
-- Nhóm tool input ảo (input_*) qua VirtualInputManager của Roblox.
-- VirtualInputManager chỉ kích hoạt được bởi input thật của người dùng
-- trong một số bản build; mọi lời gọi đều pcall và báo lỗi rõ ràng khi
-- runtime từ chối. Touch không có API gửi chuẩn trên client nên
-- input_touch thử SendTouchEvent và báo unsupported nếu không có.

local InputTools = {}

export type ToolResult = {
	success: boolean,
	data: any?,
	error: string?,
}

export type RegisterFn = ({ [string]: (any) -> ToolResult }) -> ()

local function virtualInput(): (any?, string?)
	local ok, vim = pcall(function(): any
		return game:GetService("VirtualInputManager")
	end)
	if not ok or vim == nil then
		return nil, "VirtualInputManager unavailable: " .. tostring(vim)
	end
	return vim, nil
end

local function numArg(args: any, key: string): (number?, string?)
	if typeof(args) ~= "table" then
		return nil, "args must be a table"
	end
	local v = (args :: { [string]: any })[key]
	if typeof(v) ~= "number" then
		return nil, "arg '" .. key .. "' must be a number"
	end
	return v :: number, nil
end

local MOUSE_BUTTONS: { [string]: Enum.UserInputType } = {
	Left = Enum.UserInputType.MouseButton1,
	Right = Enum.UserInputType.MouseButton2,
	Middle = Enum.UserInputType.MouseButton3,
}

--- Đăng ký input_mouse_move/input_click/input_key_press/input_touch.
function InputTools.register(register: RegisterFn)
	register({
		input_mouse_move = function(args: any): ToolResult
			local x, xerr = numArg(args, "x")
			if not x then
				return { success = false, error = xerr }
			end
			local y, yerr = numArg(args, "y")
			if not y then
				return { success = false, error = yerr }
			end
			local vim, verr = virtualInput()
			if not vim then
				return { success = false, error = verr }
			end
			local ok, err = pcall(function()
				vim:SendMouseMoveEvent(x, y, game)
			end)
			if not ok then
				return { success = false, error = tostring(err) }
			end
			return { success = true, data = { moved = { x = x, y = y } } }
		end,

		input_click = function(args: any): ToolResult
			local x, xerr = numArg(args, "x")
			if not x then
				return { success = false, error = xerr }
			end
			local y, yerr = numArg(args, "y")
			if not y then
				return { success = false, error = yerr }
			end
			local buttonName = "Left"
			local rawButton = (args :: { [string]: any })["button"]
			if rawButton ~= nil then
				if typeof(rawButton) ~= "string" then
					return { success = false, error = "arg 'button' must be a string" }
				end
				buttonName = rawButton :: string
			end
			local button = MOUSE_BUTTONS[buttonName]
			if not button then
				return { success = false, error = "arg 'button' must be Left|Right|Middle" }
			end
			local vim, verr = virtualInput()
			if not vim then
				return { success = false, error = verr }
			end
			local ok, err = pcall(function()
				vim:SendMouseButtonEvent(x, y, button, true, game)
				vim:SendMouseButtonEvent(x, y, button, false, game)
			end)
			if not ok then
				return { success = false, error = tostring(err) }
			end
			return { success = true, data = { clicked = { x = x, y = y, button = buttonName } } }
		end,

		input_key_press = function(args: any): ToolResult
			if typeof(args) ~= "table" then
				return { success = false, error = "args must be a table" }
			end
			local a = args :: { [string]: any }
			local keyName = a["key"]
			if typeof(keyName) ~= "string" or keyName == "" then
				return { success = false, error = "arg 'key' must be a KeyCode name string, e.g. 'E'" }
			end
			local okKey, keyCode = pcall(function(): any
				return (Enum.KeyCode :: any)[keyName :: string]
			end)
			if not okKey or keyCode == nil then
				return { success = false, error = "unknown KeyCode '" .. tostring(keyName) .. "'" }
			end
			local duration = 0.05
			if a["duration"] ~= nil then
				if typeof(a["duration"]) ~= "number" then
					return { success = false, error = "arg 'duration' must be a number" }
				end
				duration = math.clamp(a["duration"] :: number, 0, 2)
			end
			local vim, verr = virtualInput()
			if not vim then
				return { success = false, error = verr }
			end
			local ok, err = pcall(function()
				vim:SendKeyEvent(keyCode, true, game)
			end)
			if not ok then
				return { success = false, error = tostring(err) }
			end
			task.wait(duration)
			local okUp, errUp = pcall(function()
				vim:SendKeyEvent(keyCode, false, game)
			end)
			if not okUp then
				return { success = false, error = "key up failed: " .. tostring(errUp) }
			end
			return { success = true, data = { pressed = keyName } }
		end,

		input_touch = function(args: any): ToolResult
			local x, xerr = numArg(args, "x")
			if not x then
				return { success = false, error = xerr }
			end
			local y, yerr = numArg(args, "y")
			if not y then
				return { success = false, error = yerr }
			end
			local phase = (args :: { [string]: any })["phase"]
			if phase ~= "began" and phase ~= "moved" and phase ~= "ended" then
				return { success = false, error = "arg 'phase' must be began|moved|ended" }
			end
			local vim, verr = virtualInput()
			if not vim then
				return { success = false, error = verr }
			end
			local ok, err = pcall(function()
				-- Nhiều executor cung cấp SendTouchEvent trên VirtualInputManager;
				-- bản client chuẩn thì không có và sẽ lỗi tại đây.
				local fn = (vim :: any)["SendTouchEvent"]
				if typeof(fn) ~= "function" then
					error("SendTouchEvent unavailable on this runtime")
				end
				fn(vim, x, y, phase)
			end)
			if not ok then
				return { success = false, error = "touch unavailable on this runtime: " .. tostring(err) }
			end
			return { success = true, data = { touched = { x = x, y = y, phase = phase } } }
		end,
	})
end

return InputTools
