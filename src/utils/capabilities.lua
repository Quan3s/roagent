--!strict
-- ModuleScript: RoAgent > utils > capabilities
-- Lớp truy cập API của executor (readfile, loadstring, request...) và
-- game:HttpGet. Mọi hàm đều pcall và trả lỗi dạng (false, err) thay vì
-- bao giờ throw: chạy trong Roblox chuẩn (không executor) thì các tool
-- dùng capability này sẽ báo "unavailable" rõ ràng thay vì crash.
-- Lưu ý: HttpService:RequestAsync là server-only nên client bắt buộc
-- phải dùng request() của executor cho POST (LLM, HTTP tool).

local Capabilities = {}

export type RequestSpec = {
	Url: string,
	Method: string?,
	Headers: { [string]: string }?,
	Body: string?,
	Timeout: number?,
}

export type RequestResult = {
	StatusCode: number,
	Body: string,
}

local function rawGlobal(name: string): any
	local fromEnv = rawget(_G :: any, name)
	if fromEnv ~= nil then
		return fromEnv
	end
	local getgenvFn = rawget(_G :: any, "getgenv")
	if typeof(getgenvFn) == "function" then
		local ok, env = pcall(getgenvFn)
		if ok and typeof(env) == "table" then
			return rawget(env :: any, name)
		end
	end
	return nil
end

local function globalFn(name: string): (() -> ...any)?
	local v = rawGlobal(name)
	if typeof(v) == "function" then
		return v :: () -> ...any
	end
	return nil
end

--- Đọc file bằng readfile() của executor. Trả (false, err) nếu không có API.
function Capabilities.readFile(path: string): (boolean, string?)
	local fn = globalFn("readfile")
	if not fn then
		return false, "readfile unavailable (needs executor)"
	end
	local ok, res = pcall(fn, path)
	if not ok then
		return false, tostring(res)
	end
	if typeof(res) ~= "string" then
		return false, "readfile returned non-string for '" .. path .. "'"
	end
	return true, res :: string
end

--- Ghi file bằng writefile() của executor.
function Capabilities.writeFile(path: string, content: string): (boolean, string?)
	local fn = globalFn("writefile")
	if not fn then
		return false, "writefile unavailable (needs executor)"
	end
	local ok, err = pcall(fn, path, content)
	if not ok then
		return false, tostring(err)
	end
	return true, nil
end

--- Liệt kê thư mục bằng listfiles() của executor.
function Capabilities.listFiles(dir: string): (boolean, { string }?)
	local fn = globalFn("listfiles")
	if not fn then
		return false, "listfiles unavailable (needs executor)"
	end
	local ok, res = pcall(fn, dir)
	if not ok then
		return false, tostring(res)
	end
	if typeof(res) ~= "table" then
		return false, "listfiles returned non-table"
	end
	local out: { string } = {}
	for _, v in res :: { any } do
		table.insert(out, tostring(v))
	end
	return true, out
end

--- Kiểm tra tồn tại bằng isfile/isdir nếu có, fallback đọc thử file.
function Capabilities.fileExists(path: string): (boolean, string?)
	local isfileFn = globalFn("isfile")
	local isdirFn = globalFn("isdir") or globalFn("isfolder")
	if isfileFn then
		local ok, res = pcall(isfileFn, path)
		if ok and res == true then
			return true, "file"
		end
	end
	if isdirFn then
		local ok, res = pcall(isdirFn, path)
		if ok and res == true then
			return true, "folder"
		end
	end
	if isfileFn or isdirFn then
		return false, nil
	end
	local ok = Capabilities.readFile(path)
	if ok then
		return true, "file"
	end
	return false, nil
end

--- Xoá file bằng delfile()/deletefile() của executor (tuỳ executor hỗ trợ).
function Capabilities.deleteFile(path: string): (boolean, string?)
	local fn = globalFn("delfile") or globalFn("deletefile")
	if not fn then
		return false, "delfile/deletefile unavailable in this executor"
	end
	local ok, err = pcall(fn, path)
	if not ok then
		return false, tostring(err)
	end
	return true, nil
end

--- Tạo thư mục (đệ quy từng cấp) bằng makefolder() nếu executor hỗ trợ.
function Capabilities.ensureFolder(dir: string): (boolean, string?)
	local fn = globalFn("makefolder")
	if not fn then
		return false, "makefolder unavailable in this executor"
	end
	local current = ""
	for seg in dir:gmatch("[^/]+") do
		current = if current == "" then seg else current .. "/" .. seg
		local ok, err = pcall(fn, current)
		if not ok then
			return false, tostring(err)
		end
	end
	return true, nil
end

--- Biến code Luau thành hàm bằng loadstring() của executor. Không thực thi.
function Capabilities.loadString(code: string): (boolean, (() -> ...any)?, string?)
	local fn = globalFn("loadstring")
	if not fn then
		return false, nil, "loadstring unavailable (needs executor)"
	end
	local ok, res = pcall(fn, code)
	if not ok then
		return false, nil, tostring(res)
	end
	if typeof(res) ~= "function" then
		-- loadstring của vài executor trả (nil, err) thay vì throw.
		local fn2 = globalFn("loadstring")
		local ok2, res2, err2 = pcall(fn2 :: any, code)
		if ok2 and typeof(res2) == "function" then
			return true, res2 :: () -> ...any, nil
		end
		return false, nil, "parse error: " .. tostring(err2)
	end
	return true, res :: () -> ...any, nil
end

--- Đặt environment cho chunk (setfenv) nếu executor hỗ trợ.
function Capabilities.setFenv(fn: () -> ...any, env: { [any]: any }): boolean
	local setfenvFn = globalFn("setfenv")
	if not setfenvFn then
		return false
	end
	local ok = pcall(setfenvFn, fn, env)
	return ok
end

--- Trả về bảng chứa hàm request của executor (request/http_request/syn.request...).
local function requestFn(): (() -> ...any)?
	local direct = globalFn("request") or globalFn("http_request")
	if direct then
		return direct
	end
	local syn = rawGlobal("syn")
	if typeof(syn) == "table" then
		local r = (syn :: { [string]: any })["request"]
		if typeof(r) == "function" then
			return r :: () -> ...any
		end
	end
	local http = rawGlobal("http")
	if typeof(http) == "table" then
		local r = (http :: { [string]: any })["request"]
		if typeof(r) == "function" then
			return r :: () -> ...any
		end
	end
	return nil
end

--- Gửi HTTP request qua request() của executor (POST được, có header/body).
function Capabilities.request(spec: RequestSpec): (boolean, RequestResult?, string?)
	local fn = requestFn()
	if not fn then
		return false, nil, "request() unavailable (needs executor request/http_request)"
	end
	local payload: { [string]: any } = {
		Url = spec.Url,
		Method = spec.Method or "GET",
	}
	if spec.Headers then
		payload["Headers"] = spec.Headers
	end
	if spec.Body ~= nil then
		payload["Body"] = spec.Body
	end
	if spec.Timeout then
		payload["Timeout"] = spec.Timeout
	end
	local ok, res = pcall(fn, payload)
	if not ok then
		return false, nil, tostring(res)
	end
	if typeof(res) ~= "table" then
		return false, nil, "request() returned non-table"
	end
	local t = res :: { [string]: any }
	local status = t["StatusCode"] or t["Status"] or t["statusCode"] or 0
	local body = t["Body"] or t["body"] or ""
	if typeof(body) ~= "string" then
		body = tostring(body)
	end
	return true, { StatusCode = tonumber(status) or 0, Body = body :: string }, nil
end

--- GET thuần bằng game:HttpGet (chạy được cả executor lẫn client thường,
--- nhưng không gửi được header/body nên không dùng cho LLM được).
function Capabilities.httpGet(url: string): (boolean, string?, string?)
	local ok, res = pcall(function(): string
		return game:HttpGet(url, true)
	end)
	if not ok then
		return false, nil, tostring(res)
	end
	if typeof(res) ~= "string" then
		return false, nil, "HttpGet returned non-string"
	end
	return true, res :: string, nil
end

--- Có executor API nào khả dụng không (fs hoặc loadstring hoặc request).
function Capabilities.hasExecutorApis(): boolean
	return globalFn("readfile") ~= nil
		or globalFn("loadstring") ~= nil
		or requestFn() ~= nil
end

return Capabilities
