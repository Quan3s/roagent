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

--- Đăng ký luau_eval/run_luau/luau_validate/luau_format/luau_parse_ast.
function LuauTools.register(cap: any, register: RegisterFn)
	--- Chạy Luau như terminal: hứng print/warn thành output, chạy trong
	--- thread riêng có timeout (args.timeoutSec, mặc định 15s), trả về
	--- data = { result, resultType, output }. Đây là "bash" của agent:
	--- dùng để dò API, dựng UI từng bước và đọc kết quả ngay.
	local function evalTool(args: any): ToolResult
		local code, err = codeArg(args)
		if not code then
			return { success = false, error = err }
		end
		local ok, chunk, perr = cap.loadString(code)
		if not ok or not chunk then
			return { success = false, error = "parse: " .. tostring(perr) }
		end

		local a = args :: { [string]: any }
		local timeoutSec = 15
		if a["timeoutSec"] ~= nil then
			if typeof(a["timeoutSec"]) ~= "number" then
				return { success = false, error = "arg 'timeoutSec' must be a number" }
			end
			timeoutSec = math.clamp(a["timeoutSec"] :: number, 1, 60)
		end

		local outputLines: { string } = {}
		local function capture(prefix: string, packed: any)
			local count: number = packed.n or 0
			local parts: { string } = {}
			for i = 1, count do
				parts[i] = tostring(packed[i])
			end
			table.insert(outputLines, prefix .. table.concat(parts, "\t"))
		end

		local env: { [any]: any } = {}
		local envArg = a["env"]
		if typeof(envArg) == "table" then
			for k, v in envArg :: { [any]: any } do
				env[k] = v
			end
		end
		env["print"] = function(...)
			capture("", table.pack(...))
		end
		env["warn"] = function(...)
			capture("warn:\t", table.pack(...))
		end
		local baseEnv: any = nil
		if typeof(cap.globalEnv) == "function" then
			baseEnv = cap.globalEnv()
		end
		setmetatable(env, { __index = baseEnv or (_G :: any) })
		cap.setFenv(chunk, env)

		local done = false
		local runOk = false
		local res: any = nil
		local function runner()
			runOk, res = pcall(chunk)
			done = true
		end

		if typeof(task) == "table" and typeof(task.spawn) == "function" then
			local spawnFn = (task :: any)["spawn"]
			spawnFn(runner)
			local startedAt = os.clock()
			while not done and os.clock() - startedAt < timeoutSec do
				local waitFn = (task :: any)["wait"]
				if typeof(waitFn) ~= "function" then
					break
				end
				waitFn(0.02)
			end
		else
			runner()
		end

		local output = table.concat(outputLines, "\n")
		if not done then
			return {
				success = false,
				error = "luau_eval timed out after "
					.. tostring(timeoutSec)
					.. "s (thread bị bỏ rơi; output tới thời điểm đó đính kèm trong data.output)",
				data = { output = output, timedOut = true },
			}
		end
		if not runOk then
			return { success = false, error = tostring(res), data = { output = output } }
		end

		local tv = typeof(res)
		local resultValue: any = res
		if tv ~= "string" and tv ~= "number" and tv ~= "boolean" and tv ~= "nil" then
			resultValue = tostring(res)
		end
		return {
			success = true,
			data = { result = resultValue, resultType = tv, output = output },
		}
	end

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

		luau_eval = evalTool,
		run_luau = evalTool,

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
