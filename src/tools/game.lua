--!strict
-- ModuleScript: RoAgent > tools > game
-- Nhóm tool thao tác DataModel (game_*). Path là dot-path từ `game`,
-- ví dụ "Workspace.MyPart" hay "Players.LocalPlayer.PlayerGui".
-- Giá trị kiểu Roblox được truyền bằng bảng mã hoá, vd:
--   { __type = "Vector3", x = 1, y = 2, z = 3 }
--   { __type = "Color3", r = 0.5, g = 0.2, b = 0.1 }   (0..1; >1 thì coi là 0..255)
--   { __type = "UDim2", sx = 0, ox = 100, sy = 0, oy = 44 }
--   { __type = "Enum", enum = "Font", name = "GothamBold" }
--   { __type = "Instance", path = "Workspace.MyPart" }
-- destructiveGuard (config.safety) chặn hủy service gốc, Player và HUD.

local GameTools = {}

export type ToolResult = {
	success: boolean,
	data: any?,
	error: string?,
}

export type RegisterFn = ({ [string]: (any) -> ToolResult }) -> ()

local MAX_DESCENDANTS = 500
local BLOCKED_METHODS: { [string]: boolean } = {
	Destroy = true,
	Remove = true,
}

local function splitPath(path: string): ({ string }?, string?)
	if path == "" then
		return nil, "path must be a non-empty string"
	end
	local segs: { string } = {}
	for seg in path:gmatch("[^%.]+") do
		if not seg:match("^[%w_]+$") then
			return nil, "invalid path segment '" .. seg .. "'"
		end
		table.insert(segs, seg)
	end
	if #segs == 0 then
		return nil, "path must have at least one segment"
	end
	-- Bắt path kiểu "a..b" hoặc ".a" bị gmatch nuốt mất segment rỗng.
	local rejoined = table.concat(segs, ".")
	if rejoined ~= path then
		return nil, "invalid path '" .. path .. "'"
	end
	return segs, nil
end

local function resolvePath(path: string): (Instance?, string?)
	local segs, err = splitPath(path)
	if not segs then
		return nil, err
	end
	local cur: Instance = game
	local walked: { string } = {}
	for i, seg in ipairs(segs) do
		table.insert(walked, seg)
		local child = cur:FindFirstChild(seg)
		if not child and i <= 2 then
			child = cur:WaitForChild(seg, 3)
		end
		if not child then
			return nil, "not found: " .. table.concat(walked, ".")
		end
		cur = child :: Instance
	end
	return cur, nil
end

local function numField(t: { [string]: any }, key: string): (number?, string?)
	local v = t[key]
	if typeof(v) ~= "number" then
		return nil, "field '" .. key .. "' must be a number"
	end
	return v :: number, nil
end

--- Chuyển bảng mã hoá/primitive thành giá trị Roblox thật.
--- Trả (true, value) hoặc (false, nil, err).
local function valueFromEncoded(v: any): (boolean, any, string?)
	local tv = typeof(v)
	if tv == "nil" or tv == "boolean" or tv == "number" or tv == "string" then
		return true, v, nil
	end
	if tv ~= "table" then
		return false, nil, "unsupported value type " .. tv
	end
	local t = v :: { [string]: any }
	local kind = t["__type"]
	if kind == "Vector3" then
		local x, e1 = numField(t, "x")
		local y, e2 = numField(t, "y")
		local z, e3 = numField(t, "z")
		if not x or not y or not z then
			return false, nil, e1 or e2 or e3 or "Vector3 needs x,y,z numbers"
		end
		return true, Vector3.new(x, y, z), nil
	elseif kind == "Vector2" then
		local x, e1 = numField(t, "x")
		local y, e2 = numField(t, "y")
		if not x or not y then
			return false, nil, e1 or e2 or "Vector2 needs x,y numbers"
		end
		return true, Vector2.new(x, y), nil
	elseif kind == "Color3" then
		local r, e1 = numField(t, "r")
		local g, e2 = numField(t, "g")
		local b, e3 = numField(t, "b")
		if not r or not g or not b then
			return false, nil, e1 or e2 or e3 or "Color3 needs r,g,b numbers"
		end
		if math.max(r, g, b) > 1 then
			-- Người gọi truyền thang 0..255.
			return true, Color3.fromRGB(math.floor(r), math.floor(g), math.floor(b)), nil
		end
		return true, Color3.new(r, g, b), nil
	elseif kind == "UDim2" then
		local sx, e1 = numField(t, "sx")
		local ox, e2 = numField(t, "ox")
		local sy, e3 = numField(t, "sy")
		local oy, e4 = numField(t, "oy")
		if not sx or not ox or not sy or not oy then
			return false, nil, e1 or e2 or e3 or e4 or "UDim2 needs sx,ox,sy,oy numbers"
		end
		return true, UDim2.new(sx, ox, sy, oy), nil
	elseif kind == "UDim" then
		local s, e1 = numField(t, "s")
		local o, e2 = numField(t, "o")
		if not s or not o then
			return false, nil, e1 or e2 or "UDim needs s,o numbers"
		end
		return true, UDim.new(s, o), nil
	elseif kind == "CFrame" then
		local x, e1 = numField(t, "x")
		local y, e2 = numField(t, "y")
		local z, e3 = numField(t, "z")
		if not x or not y or not z then
			return false, nil, e1 or e2 or e3 or "CFrame needs x,y,z numbers (position only in slice)"
		end
		return true, CFrame.new(x, y, z), nil
	elseif kind == "Enum" then
		local enumName = t["enum"]
		local itemName = t["name"]
		if typeof(enumName) ~= "string" or typeof(itemName) ~= "string" then
			return false, nil, "Enum value needs string fields 'enum' and 'name'"
		end
		local ok, item = pcall(function(): any
			return (Enum :: any)[enumName :: string][itemName :: string]
		end)
		if not ok then
			return false, nil, "invalid enum " .. tostring(enumName) .. "." .. tostring(itemName)
		end
		return true, item, nil
	elseif kind == "Instance" then
		local p = t["path"]
		if typeof(p) ~= "string" then
			return false, nil, "Instance value needs string field 'path'"
		end
		local inst, rerr = resolvePath(p :: string)
		if not inst then
			return false, nil, rerr
		end
		return true, inst, nil
	end
	return false, nil, "unknown __type '" .. tostring(kind) .. "'"
end

--- Mã hoá giá trị Roblox thành dữ liệu JSON-an-toàn cho LLM đọc.
local function encodeValue(v: any): any
	local tv = typeof(v)
	if tv == "nil" or tv == "boolean" or tv == "number" or tv == "string" then
		return v
	elseif tv == "Vector3" then
		local vec = v :: Vector3
		return { __type = "Vector3", x = vec.X, y = vec.Y, z = vec.Z }
	elseif tv == "Vector2" then
		local vec = v :: Vector2
		return { __type = "Vector2", x = vec.X, y = vec.Y }
	elseif tv == "Color3" then
		local c = v :: Color3
		return { __type = "Color3", r = c.R, g = c.G, b = c.B }
	elseif tv == "UDim2" then
		local u = v :: UDim2
		return { __type = "UDim2", sx = u.X.Scale, ox = u.X.Offset, sy = u.Y.Scale, oy = u.Y.Offset }
	elseif tv == "UDim" then
		local u = v :: UDim
		return { __type = "UDim", s = u.Scale, o = u.Offset }
	elseif tv == "CFrame" then
		local cf = v :: CFrame
		local p = cf.Position
		return { __type = "CFrame", x = p.X, y = p.Y, z = p.Z }
	elseif tv == "EnumItem" then
		-- tostring cho "Enum.Font.GothamBold"; parse ngược lại.
		local full = tostring(v)
		local enumName = full:match("^Enum%.([^%.]+)%.")
		local itemName = full:match("^Enum%.[^%.]+%.(.+)$")
		if enumName and itemName then
			return { __type = "Enum", enum = enumName, name = itemName }
		end
		return { __type = "EnumItem", value = full }
	elseif tv == "Instance" then
		local inst = v :: Instance
		return { __type = "Instance", className = inst.ClassName, name = inst.Name }
	end
	return { __type = tv, value = tostring(v) }
end

local function describeInstance(inst: Instance, path: string): any
	return {
		path = path,
		name = inst.Name,
		className = inst.ClassName,
	}
end

local function stringArg(args: any, key: string): (string?, string?)
	if typeof(args) ~= "table" then
		return nil, "args must be a table"
	end
	local v = (args :: { [string]: any })[key]
	if typeof(v) ~= "string" or v == "" then
		return nil, "arg '" .. key .. "' must be a non-empty string"
	end
	return v :: string, nil
end

local function memberArg(args: any, key: string): (string?, string?)
	local v, err = stringArg(args, key)
	if not v then
		return nil, err
	end
	if not v:match("^[%w_]+$") then
		return nil, "arg '" .. key .. "' contains invalid characters"
	end
	return v, nil
end

--- Đăng ký nhóm game_* vào registry. safety = config.safety (tuỳ chọn).
function GameTools.register(safety: any, register: RegisterFn)
	local guardEnabled = true
	if typeof(safety) == "table" then
		local flag = (safety :: { [string]: any })["destructiveGuard"]
		if flag ~= nil then
			guardEnabled = flag == true
		end
	end

	local function resolveArg(args: any): (Instance?, string?, string?)
		local path, perr = stringArg(args, "path")
		if not path then
			return nil, nil, perr
		end
		local inst, rerr = resolvePath(path)
		if not inst then
			return nil, path, rerr
		end
		return inst, path, nil
	end

	register({
		game_get_service = function(args: any): ToolResult
			local name, err = memberArg(args, "name")
			if not name then
				return { success = false, error = err }
			end
			local ok, svc = pcall(function(): Instance
				return game:GetService(name :: string)
			end)
			if not ok then
				return { success = false, error = tostring(svc) }
			end
			local inst = svc :: Instance
			return { success = true, data = { name = inst.Name, className = inst.ClassName } }
		end,

		game_find_instance = function(args: any): ToolResult
			local inst, path, err = resolveArg(args)
			if not inst then
				return { success = false, error = err }
			end
			return { success = true, data = describeInstance(inst, path :: string) }
		end,

		game_get_property = function(args: any): ToolResult
			local prop, perr = memberArg(args, "prop")
			if not prop then
				return { success = false, error = perr }
			end
			local inst, _path, rerr = resolveArg(args)
			if not inst then
				return { success = false, error = rerr }
			end
			local ok, value = pcall(function(): any
				return (inst :: any)[prop :: string]
			end)
			if not ok then
				return { success = false, error = tostring(value) }
			end
			return { success = true, data = encodeValue(value) }
		end,

		game_set_property = function(args: any): ToolResult
			local prop, perr = memberArg(args, "prop")
			if not prop then
				return { success = false, error = perr }
			end
			local inst, _path, rerr = resolveArg(args)
			if not inst then
				return { success = false, error = rerr }
			end
			local raw = (args :: { [string]: any })["value"]
			local converted: any = raw
			if prop == "Parent" and typeof(raw) == "string" then
				local parentInst, parentErr = resolvePath(raw :: string)
				if not parentInst then
					return { success = false, error = parentErr }
				end
				converted = parentInst
			else
				local okConv, conv, convErr = valueFromEncoded(raw)
				if not okConv then
					return { success = false, error = convErr }
				end
				converted = conv
			end
			local ok, werr = pcall(function()
				(inst :: any)[prop :: string] = converted
			end)
			if not ok then
				return { success = false, error = tostring(werr) }
			end
			return { success = true, data = { set = prop } }
		end,

		game_create_instance = function(args: any): ToolResult
			local className, cerr = memberArg(args, "class")
			if not className then
				return { success = false, error = cerr }
			end
			local parentInst: Instance = game
			local parentPath = "game"
			local rawParent = (args :: { [string]: any })["parent"]
			if rawParent ~= nil then
				if typeof(rawParent) ~= "string" then
					return { success = false, error = "arg 'parent' must be a path string" }
				end
				local resolved, rerr = resolvePath(rawParent :: string)
				if not resolved then
					return { success = false, error = rerr }
				end
				parentInst = resolved
				parentPath = rawParent :: string
			end

			local okNew, instOrErr = pcall(function(): Instance
				return Instance.new(className :: string)
			end)
			if not okNew then
				return { success = false, error = tostring(instOrErr) }
			end
			local inst = instOrErr :: Instance

			local props = (args :: { [string]: any })["props"]
			if props ~= nil then
				if typeof(props) ~= "table" then
					inst:Destroy()
					return { success = false, error = "arg 'props' must be a table" }
				end
				for key, rawValue in props :: { [string]: any } do
					local propName = tostring(key)
					if not propName:match("^[%w_]+$") then
						inst:Destroy()
						return { success = false, error = "invalid property name '" .. propName .. "'" }
					end
					local okConv, conv, convErr = valueFromEncoded(rawValue)
					if not okConv then
						inst:Destroy()
						return { success = false, error = "prop '" .. propName .. "': " .. tostring(convErr) }
					end
					local okSet, setErr = pcall(function()
						(inst :: any)[propName] = conv
					end)
					if not okSet then
						inst:Destroy()
						return { success = false, error = "prop '" .. propName .. "': " .. tostring(setErr) }
					end
				end
			end

			inst.Parent = parentInst
			return {
				success = true,
				data = {
					className = inst.ClassName,
					name = inst.Name,
					fullName = inst:GetFullName(),
					parent = parentPath,
				},
			}
		end,

		game_destroy_instance = function(args: any): ToolResult
			local inst, path, err = resolveArg(args)
			if not inst then
				return { success = false, error = err }
			end
			if guardEnabled then
				local segs = splitPath(path :: string)
				if segs and #segs == 1 then
					return { success = false, error = "refused: destroying a service root ('" .. (path :: string) .. "') is blocked by destructiveGuard" }
				end
				if inst.Name == "RoAgentGui" then
					return { success = false, error = "refused: RoAgent HUD is protected by destructiveGuard" }
				end
				if inst:IsA("Player") then
					return { success = false, error = "refused: destroying a Player is blocked by destructiveGuard" }
				end
			end
			local ok, derr = pcall(function()
				(inst :: Instance):Destroy()
			end)
			if not ok then
				return { success = false, error = tostring(derr) }
			end
			return { success = true, data = { destroyed = path } }
		end,

		game_get_children = function(args: any): ToolResult
			local inst, _path, err = resolveArg(args)
			if not inst then
				return { success = false, error = err }
			end
			local out: { any } = {}
			for _, child in ipairs(inst:GetChildren()) do
				table.insert(out, { name = child.Name, className = child.ClassName })
			end
			return { success = true, data = out }
		end,

		game_get_descendants = function(args: any): ToolResult
			local inst, _path, err = resolveArg(args)
			if not inst then
				return { success = false, error = err }
			end
			local classFilter: string? = nil
			local rawFilter = (args :: { [string]: any })["class_filter"]
			if rawFilter ~= nil then
				if typeof(rawFilter) ~= "string" or not (rawFilter :: string):match("^[%w_]+$") then
					return { success = false, error = "arg 'class_filter' must be a class name string" }
				end
				classFilter = rawFilter :: string
			end
			local out: { any } = {}
			local truncated = false
			for _, d in ipairs(inst:GetDescendants()) do
				if not classFilter or d:IsA(classFilter) then
					if #out >= MAX_DESCENDANTS then
						truncated = true
						break
					end
					table.insert(out, { name = d.Name, className = d.ClassName })
				end
			end
			return { success = true, data = { count = #out, truncated = truncated, items = out } }
		end,

		game_call_method = function(args: any): ToolResult
			local method, merr = memberArg(args, "method")
			if not method then
				return { success = false, error = merr }
			end
			if guardEnabled and BLOCKED_METHODS[method :: string] then
				return { success = false, error = "refused: method '" .. (method :: string) .. "' is blocked by destructiveGuard; use game_destroy_instance" }
			end
			local inst, _path, rerr = resolveArg(args)
			if not inst then
				return { success = false, error = rerr }
			end
			local okRead, fnOrErr = pcall(function(): any
				return (inst :: any)[method :: string]
			end)
			if not okRead then
				return { success = false, error = tostring(fnOrErr) }
			end
			if typeof(fnOrErr) ~= "function" then
				return { success = false, error = "'" .. (method :: string) .. "' is not a function on " .. inst.ClassName }
			end
			local convArgs: { any } = {}
			local rawArgs = (args :: { [string]: any })["args"]
			if rawArgs ~= nil then
				if typeof(rawArgs) ~= "table" then
					return { success = false, error = "arg 'args' must be an array" }
				end
				for i, rawValue in ipairs(rawArgs :: { any }) do
					local okConv, conv, convErr = valueFromEncoded(rawValue)
					if not okConv then
						return { success = false, error = "args[" .. i .. "]: " .. tostring(convErr) }
					end
					table.insert(convArgs, conv)
				end
			end
			local fn = fnOrErr :: (...any) -> ...any
			local target = inst :: any
			local pack = table.pack(pcall(function(): ...any
				return fn(target, table.unpack(convArgs))
			end))
			if not pack[1] then
				return { success = false, error = tostring(pack[2]) }
			end
			return {
				success = true,
				data = {
					returns = pack.n - 1,
					result = if pack.n >= 2 then encodeValue(pack[2]) else nil,
				},
			}
		end,

		game_clone = function(args: any): ToolResult
			local inst, _path, err = resolveArg(args)
			if not inst then
				return { success = false, error = err }
			end
			local clone = inst:Clone()
			if not clone then
				return { success = false, error = "clone returned nil (class may not be clonable here)" }
			end
			local rawParent = (args :: { [string]: any })["parent"]
			if rawParent ~= nil then
				if typeof(rawParent) ~= "string" then
					clone:Destroy()
					return { success = false, error = "arg 'parent' must be a path string" }
				end
				local parentInst, perr = resolvePath(rawParent :: string)
				if not parentInst then
					clone:Destroy()
					return { success = false, error = perr }
				end
				clone.Parent = parentInst
			else
				clone.Parent = inst.Parent
			end
			return {
				success = true,
				data = {
					className = clone.ClassName,
					name = clone.Name,
					fullName = clone:GetFullName(),
				},
			}
		end,
	})
end

return GameTools
