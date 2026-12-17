--!strict
-- ModuleScript: RoAgent > tools > http
-- Tool http_request dùng request() của executor (POST/PUT/header được).
-- GET có thể fallback sang game:HttpGet khi không có executor.
-- Header (đặc biệt Authorization) không bao giờ được ghi vào kết quả/lỗi.

local HttpTools = {}

export type ToolResult = {
	success: boolean,
	data: any?,
	error: string?,
}

export type RegisterFn = ({ [string]: (any) -> ToolResult }) -> ()

local MAX_BODY_CHARS = 50000
local ALLOWED_METHODS: { [string]: boolean } = {
	GET = true,
	POST = true,
	PUT = true,
	PATCH = true,
	DELETE = true,
	HEAD = true,
}

local function truncate(s: string, maxLen: number): string
	if #s <= maxLen then
		return s
	end
	return s:sub(1, maxLen) .. "…(truncated)"
end

--- Đăng ký http_request vào registry. cap = capability layer.
function HttpTools.register(cap: any, register: RegisterFn)
	register({
		http_request = function(args: any): ToolResult
			if typeof(args) ~= "table" then
				return { success = false, error = "args must be a table" }
			end
			local a = args :: { [string]: any }

			local url = a["url"]
			if typeof(url) ~= "string" or url == "" then
				return { success = false, error = "arg 'url' must be a non-empty string" }
			end
			local urlStr = url :: string
			if urlStr:sub(1, 7) ~= "http://" and urlStr:sub(1, 8) ~= "https://" then
				return { success = false, error = "arg 'url' must start with http:// or https://" }
			end
			if #urlStr > 2048 then
				return { success = false, error = "arg 'url' is too long" }
			end

			local method = "GET"
			if a["method"] ~= nil then
				if typeof(a["method"]) ~= "string" then
					return { success = false, error = "arg 'method' must be a string" }
				end
				method = (a["method"] :: string):upper()
				if not ALLOWED_METHODS[method] then
					return { success = false, error = "unsupported method '" .. method .. "'" }
				end
			end

			local headers: { [string]: string }? = nil
			if a["headers"] ~= nil then
				if typeof(a["headers"]) ~= "table" then
					return { success = false, error = "arg 'headers' must be a table of string:string" }
				end
				headers = {}
				for k, v in a["headers"] :: { [any]: any } do
					if typeof(k) ~= "string" or typeof(v) ~= "string" then
						return { success = false, error = "headers keys and values must be strings" }
					end
					headers[k :: string] = v :: string
				end
			end

			local body: string? = nil
			if a["body"] ~= nil then
				if typeof(a["body"]) ~= "string" then
					return { success = false, error = "arg 'body' must be a string" }
				end
				if #(a["body"] :: string) > MAX_BODY_CHARS then
					return { success = false, error = "arg 'body' is too long" }
				end
				body = a["body"] :: string
			end

			local ok, result, reqErr = cap.request({
				Url = urlStr,
				Method = method,
				Headers = headers,
				Body = body,
			})
			if ok and result then
				return {
					success = true,
					data = {
						status = result.StatusCode,
						body = truncate(result.Body, MAX_BODY_CHARS),
					},
				}
			end

			-- Fallback GET qua HttpGet (không header/body/status).
			if method == "GET" and body == nil and (headers == nil or next(headers) == nil) then
				local gok, gbody, gerr = cap.httpGet(urlStr)
				if gok and gbody then
					return {
						success = true,
						data = { status = 0, body = truncate(gbody, MAX_BODY_CHARS), via = "HttpGet" },
					}
				end
				return { success = false, error = "request failed: " .. tostring(reqErr) .. "; HttpGet fallback: " .. tostring(gerr) }
			end

			return { success = false, error = "request failed: " .. tostring(reqErr) }
		end,
	})
end

return HttpTools
