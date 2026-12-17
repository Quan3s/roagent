--!strict
-- ModuleScript: RoAgent > tools > debug
-- debug_log ghi vào HUD/in-memory ring; debug_snapshot/debug_restore
-- chụp & khôi phục property của một Instance theo whitelist an toàn
-- (chỉ property nào tồn tại mới chụp, khôi phục lỗi từng cái không dừng).

local DebugTools = {}

export type ToolResult = {
	success: boolean,
	data: any?,
	error: string?,
}

export type RegisterFn = ({ [string]: (any) -> ToolResult }) -> ()

local SNAPSHOT_PROPS: { string } = {
	"Position",
	"Rotation",
	"CFrame",
	"Size",
	"Transparency",
	"CanCollide",
	"CanQuery",
	"Anchored",
	"Visible",
	"Text",
	"BackgroundColor3",
	"BackgroundTransparency",
	"TextColor3",
	"Color",
	"BrickColor",
	"Material",
	"Reflectance",
	"Health",
	"MaxHealth",
	"WalkSpeed",
	"JumpPower",
	"DisplayOrder",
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
	if #segs == 0 or table.concat(segs, ".") ~= path then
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

--- Đăng ký debug_log/debug_snapshot/debug_restore. hud có thể là nil.
function DebugTools.register(hud: any, register: RegisterFn)
	local snapshots: { [string]: { path: string, props: { [string]: any } } } = {}
	local ring: { string } = {}
	local RING_MAX = 200

	register({
		debug_log = function(args: any): ToolResult
			if typeof(args) ~= "table" then
				return { success = false, error = "args must be a table" }
			end
			local a = args :: { [string]: any }
			local message = a["message"]
			if typeof(message) ~= "string" then
				return { success = false, error = "arg 'message' must be a string" }
			end
			local level = "debug"
			if typeof(a["level"]) == "string" then
				local lv = a["level"] :: string
				if lv == "info" or lv == "ok" or lv == "err" or lv == "tool" or lv == "thought" then
					level = lv
				end
			end
			local line = string.format("[%s] %s", level, message :: string)
			table.insert(ring, line)
			while #ring > RING_MAX do
				table.remove(ring, 1)
			end
			if hud ~= nil then
				hud:log("debug", message :: string)
			end
			return { success = true, data = { logged = line } }
		end,

		debug_snapshot = function(args: any): ToolResult
			if typeof(args) ~= "table" then
				return { success = false, error = "args must be a table" }
			end
			local a = args :: { [string]: any }
			local path = a["path"]
			if typeof(path) ~= "string" or path == "" then
				return { success = false, error = "arg 'path' must be a non-empty string" }
			end
			local inst, rerr = resolvePath(path :: string)
			if not inst then
				return { success = false, error = rerr }
			end
			local id = path :: string
			if a["id"] ~= nil then
				if typeof(a["id"]) ~= "string" or a["id"] == "" then
					return { success = false, error = "arg 'id' must be a non-empty string" }
				end
				id = a["id"] :: string
			end
			local props: { [string]: any } = {}
			for _, propName in ipairs(SNAPSHOT_PROPS) do
				local ok, value = pcall(function(): any
					return (inst :: any)[propName]
				end)
				if ok then
					props[propName] = value
				end
			end
			snapshots[id] = { path = path :: string, props = props }
			local count = 0
			for _ in props do
				count += 1
			end
			return { success = true, data = { id = id, path = path, propCount = count } }
		end,

		debug_restore = function(args: any): ToolResult
			if typeof(args) ~= "table" then
				return { success = false, error = "args must be a table" }
			end
			local a = args :: { [string]: any }
			local id = a["id"] or a["path"]
			if typeof(id) ~= "string" or id == "" then
				return { success = false, error = "arg 'id' must be a non-empty string" }
			end
			local snap = snapshots[id :: string]
			if not snap then
				return { success = false, error = "no snapshot with id '" .. tostring(id) .. "'" }
			end
			local inst, rerr = resolvePath(snap.path)
			if not inst then
				return { success = false, error = rerr }
			end
			local applied = 0
			local failed: { string } = {}
			for propName, value in snap.props do
				local ok = pcall(function()
					(inst :: any)[propName] = value
				end)
				if ok then
					applied += 1
				else
					table.insert(failed, propName)
				end
			end
			return {
				success = #failed == 0,
				data = { id = id, applied = applied, failed = failed },
				error = if #failed > 0 then "failed to restore: " .. table.concat(failed, ",") else nil,
			}
		end,
	})
end

return DebugTools
