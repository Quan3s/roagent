--!strict
-- ModuleScript: RoAgent > tools > luau
-- Nhóm tool thực thi/định dạng Luau (luau_*) qua loadstring của executor.
-- luau_parse_ast chưa có trong vertical slice (cần thư viện AST ngoài)
-- và trả lỗi rõ ràng thay vì giả vờ thành công.

local LuauTools = {}

export type ToolResult = {
	success: boolean,
	data: any?,
	error: string?,
}

export type RegisterFn = ({ [string]: (any) -> ToolResult }) -> ()

local MAX_CODE_LEN = 100000

local function codeArg(args: any): (string?, string?)
	if typeof(args) ~= "table" then
		return nil, "args must be a table"
	end
	local code = (args :: { [string]: any })["code"]
	if typeof(code) ~= "string" then
		return nil, "arg 'code' must be a string"
	end
	if #code > MAX_CODE_LEN then
		return nil, "arg 'code' is too long"
	end
	return code :: string, nil
end

--- Formatter heuristic theo thụt lề khối (best-effort, không phải parser).
--- Xử lý các mẫu phổ biến: function/if/for/while/do/then mở khối,
--- end/until/else/elseif đóng khối. Código một dòng tự cân bằng được
--- tính theo số opener/closer xuất hiện trong dòng.
local function formatCode(code: string): string
	local out: { string } = {}
	local depth = 0
	for rawLine in (code .. "\n"):gmatch("(.-)\n") do
		local line = rawLine:gsub("%s+$", "")
		local trimmed = line:match("^%s*(.-)%s*$") or ""
		if trimmed ~= "" then
			local opens = 0
			local closes = 0
			-- Chặn đóng khối ở đầu dòng: end / until / else / elseif
			local dedentFirst = false
			if trimmed:match("^end%f[%W]") or trimmed == "end" then
				closes += 1
				dedentFirst = true
			elseif trimmed:match("^until%f[%W]") then
				closes += 1
				dedentFirst = true
			elseif trimmed:match("^elseif%f[%W]") then
				-- Đóng khối trước rồi mở khối mới bằng `then` ở cuối dòng.
				closes += 1
				dedentFirst = true
			elseif trimmed:match("^else%f[%W]") then
				closes += 1
				opens += 1
				dedentFirst = true
			end
			if trimmed:match("^repeat%f[%W]") then
				opens += 1
			end
			-- Đếm opener trong phần còn lại của dòng (bỏ qua vòng dedent).
			local rest = trimmed
			if rest:match("%f[%w]function%f[%W]") then
				local _, c = rest:gsub("%f[%w]function%f[%W]", "")
				opens += c
			end
			if rest:match("%f[%w]then%s*$") then
				opens += 1
			end
			if rest:match("%f[%w]do%s*$") then
				opens += 1
			end
			-- Closers trong dòng (end không ở đầu) cân bằng với opener.
			if not dedentFirst then
				local _, c = rest:gsub("%f[%w]end%f[%W]", "")
				closes += c
			end

			local here = depth
			if dedentFirst then
				here = math.max(depth - 1, 0)
			end
			table.insert(out, string.rep("\t", here) .. trimmed)
			depth = math.max(depth + opens - closes, 0)
		else
			table.insert(out, "")
		end
	end
	-- Bỏ dòng trống cuối do vòng lặp thêm.
	while #out > 0 and out[#out] == "" do
		table.remove(out)
	end
	return table.concat(out, "\n")
end

--- Đăng ký luau_eval/luau_validate/luau_format/luau_parse_ast.
function LuauTools.register(cap: any, register: RegisterFn)
	register({
		luau_validate = function(args: any): ToolResult
			local code, err = codeArg(args)
			if not code then
				return { success = false, error = err }
			end
			local ok, _chunk, perr = cap.loadString(code)
			if not ok then
				return { success = false, error = "parse: " .. tostring(perr) }
			end
			return { success = true, data = { valid = true } }
		end,

		luau_eval = function(args: any): ToolResult
			local code, err = codeArg(args)
			if not code then
				return { success = false, error = err }
			end
			local ok, chunk, perr = cap.loadString(code)
			if not ok or not chunk then
				return { success = false, error = "parse: " .. tostring(perr) }
			end
			local envArg = (args :: { [string]: any })["env"]
			if typeof(envArg) == "table" then
				local env: { [any]: any } = {}
				for k, v in envArg :: { [any]: any } do
					env[k] = v
				end
				local baseEnv: any = nil
				if typeof(cap.globalEnv) == "function" then
					baseEnv = cap.globalEnv()
				end
				setmetatable(env, { __index = baseEnv or (_G :: any) })
				cap.setFenv(chunk, env)
			end
			local runOk, res = pcall(chunk)
			if not runOk then
				return { success = false, error = tostring(res) }
			end
			local tv = typeof(res)
			if tv == "string" or tv == "number" or tv == "boolean" or tv == "nil" then
				return { success = true, data = res }
			end
			return { success = true, data = { resultType = tv, value = tostring(res) } }
		end,

		luau_format = function(args: any): ToolResult
			local code, err = codeArg(args)
			if not code then
				return { success = false, error = err }
			end
			return { success = true, data = formatCode(code) }
		end,

		luau_parse_ast = function(_args: any): ToolResult
			return {
				success = false,
				error = "luau_parse_ast is not available in the vertical slice (requires an external AST library)",
			}
		end,
	})
end

return LuauTools
