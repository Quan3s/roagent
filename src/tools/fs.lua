--!strict
-- ModuleScript: RoAgent > tools > fs
-- Nhóm tool filesystem (fs_*) qua capability layer. Mọi đối số đều
-- được validate type/length trước khi chạm vào API executor.

local Fs = {}

export type ToolResult = {
	success: boolean,
	data: any?,
	error: string?,
}

export type RegisterFn = ({ [string]: (any) -> ToolResult }) -> ()

local MAX_PATH_LEN = 512
local MAX_WRITE_LEN = 200000

local function pathArg(args: any): (string?, string?)
	if typeof(args) ~= "table" then
		return nil, "args must be a table"
	end
	local path = (args :: { [string]: any })["path"]
	if typeof(path) ~= "string" or path == "" then
		return nil, "arg 'path' must be a non-empty string"
	end
	if #path > MAX_PATH_LEN then
		return nil, "arg 'path' is too long"
	end
	return path :: string, nil
end

--- Đăng ký fs_read/fs_write/fs_list/fs_delete/fs_exists vào registry.
function Fs.register(cap: any, register: RegisterFn)
	register({
		fs_read = function(args: any): ToolResult
			local path, err = pathArg(args)
			if not path then
				return { success = false, error = err }
			end
			local ok, res = cap.readFile(path)
			if not ok then
				return { success = false, error = res }
			end
			return { success = true, data = res }
		end,

		fs_write = function(args: any): ToolResult
			local path, perr = pathArg(args)
			if not path then
				return { success = false, error = perr }
			end
			local content = (args :: { [string]: any })["content"]
			if typeof(content) ~= "string" then
				return { success = false, error = "arg 'content' must be a string" }
			end
			if #content > MAX_WRITE_LEN then
				return { success = false, error = "arg 'content' exceeds 200000 chars" }
			end
			local ok, werr = cap.writeFile(path, content)
			if not ok then
				return { success = false, error = werr }
			end
			return { success = true, data = { written = #content } }
		end,

		fs_list = function(args: any): ToolResult
			local dir = ""
			if typeof(args) == "table" then
				local d = (args :: { [string]: any })["dir"] or (args :: { [string]: any })["path"]
				if d ~= nil then
					if typeof(d) ~= "string" then
						return { success = false, error = "arg 'dir' must be a string" }
					end
					dir = d :: string
				end
			end
			if #dir > MAX_PATH_LEN then
				return { success = false, error = "arg 'dir' is too long" }
			end
			local ok, res = cap.listFiles(dir)
			if not ok then
				return { success = false, error = res }
			end
			return { success = true, data = res }
		end,

		fs_delete = function(args: any): ToolResult
			local path, err = pathArg(args)
			if not path then
				return { success = false, error = err }
			end
			local ok, derr = cap.deleteFile(path)
			if not ok then
				return { success = false, error = derr }
			end
			return { success = true, data = { deleted = path } }
		end,

		fs_exists = function(args: any): ToolResult
			local path, err = pathArg(args)
			if not path then
				return { success = false, error = err }
			end
			local exists, kind = cap.fileExists(path)
			return { success = true, data = { exists = exists, kind = kind } }
		end,
	})
end

return Fs
