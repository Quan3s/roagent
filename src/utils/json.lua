--!strict
-- ModuleScript: RoAgent > utils > json
-- JSON encode/decode thuần Luau, không phụ thuộc HttpService (chạy được
-- cả client lẫn môi trường test ngoài Roblox). Lỗi được gói dạng (nil, err)
-- thay vì throw ra ngoài.

local Json = {}

--=====================================================================
-- Encode
--=====================================================================

local function isArrayTable(t: { [any]: any }): boolean
	local n = 0
	for k in t do
		if typeof(k) ~= "number" or k < 1 or k ~= math.floor(k) then
			return false
		end
		n += 1
	end
	if n == 0 then
		return false
	end
	return n == #t
end

local ESCAPES: { [string]: string } = {
	['"'] = '\\"',
	["\\"] = "\\\\",
	["\n"] = "\\n",
	["\r"] = "\\r",
	["\t"] = "\\t",
	["\b"] = "\\b",
	["\f"] = "\\f",
}

local function escapeString(s: string): string
	local out = s:gsub('[%z\1-\31\\"]', function(c: string): string
		local rep = ESCAPES[c]
		if rep then
			return rep
		end
		return string.format("\\u%04x", string.byte(c) or 0)
	end)
	return '"' .. out .. '"'
end

local function encodeNumber(n: number): string
	if n ~= n or n == math.huge or n == -math.huge then
		return "null"
	end
	if n == math.floor(n) and math.abs(n) < 1e15 then
		return string.format("%.0f", n)
	end
	return tostring(n)
end

local encodeValue: (value: any, depth: number) -> string
encodeValue = function(value: any, depth: number): string
	if depth > 64 then
		error("json.encode: nesting too deep")
	end
	local tv = typeof(value)
	if tv == "nil" then
		return "null"
	elseif tv == "boolean" then
		return if value then "true" else "false"
	elseif tv == "number" then
		return encodeNumber(value)
	elseif tv == "string" then
		return escapeString(value)
	elseif tv == "table" then
		local t = value :: { [any]: any }
		if isArrayTable(t) then
			local parts: { string } = {}
			for i = 1, #t do
				table.insert(parts, encodeValue(t[i], depth + 1))
			end
			return "[" .. table.concat(parts, ",") .. "]"
		end
		local parts: { string } = {}
		for k, v in t do
			table.insert(parts, escapeString(tostring(k)) .. ":" .. encodeValue(v, depth + 1))
		end
		return "{" .. table.concat(parts, ",") .. "}"
	end
	error("json.encode: unsupported type " .. tv)
end

--- Mã hoá giá trị thành chuỗi JSON. Trả (nil, err) nếu không mã hoá được.
function Json.encode(value: any): (string?, string?)
	local ok, res = pcall(encodeValue, value, 0)
	if not ok then
		return nil, tostring(res)
	end
	return res :: string, nil
end

--=====================================================================
-- Decode (recursive descent)
--=====================================================================

type Parser = {
	s: string,
	pos: number,
	len: number,
}

local function fail(p: Parser, msg: string): never
	error(string.format("json.decode: %s (at byte %d)", msg, p.pos))
end

local function skipWs(p: Parser)
	while p.pos <= p.len do
		local c = p.s:sub(p.pos, p.pos)
		if c == " " or c == "\t" or c == "\n" or c == "\r" then
			p.pos += 1
		else
			break
		end
	end
end

local parseValue: (p: Parser) -> any

local function parseString(p: Parser): string
	-- p.pos đang ở dấu '"'
	p.pos += 1
	local parts: { string } = {}
	while true do
		if p.pos > p.len then
			fail(p, "unterminated string")
		end
		local c = p.s:sub(p.pos, p.pos)
		if c == '"' then
			p.pos += 1
			return table.concat(parts)
		elseif c == "\\" then
			local e = p.s:sub(p.pos + 1, p.pos + 1)
			if e == '"' then
				table.insert(parts, '"')
				p.pos += 2
			elseif e == "\\" then
				table.insert(parts, "\\")
				p.pos += 2
			elseif e == "/" then
				table.insert(parts, "/")
				p.pos += 2
			elseif e == "b" then
				table.insert(parts, "\b")
				p.pos += 2
			elseif e == "f" then
				table.insert(parts, "\f")
				p.pos += 2
			elseif e == "n" then
				table.insert(parts, "\n")
				p.pos += 2
			elseif e == "r" then
				table.insert(parts, "\r")
				p.pos += 2
			elseif e == "t" then
				table.insert(parts, "\t")
				p.pos += 2
			elseif e == "u" then
				local hex = p.s:sub(p.pos + 2, p.pos + 5)
				if #hex < 4 or hex:find("[^0-9a-fA-F]") then
					fail(p, "invalid \\u escape")
				end
				local code = tonumber(hex, 16) :: number
				p.pos += 6
				-- Ghép surrogate pair nếu có.
				if code >= 0xD800 and code <= 0xDBFF and p.s:sub(p.pos, p.pos + 1) == "\\u" then
					local hex2 = p.s:sub(p.pos + 2, p.pos + 5)
					local low = tonumber(hex2, 16)
					if low and low >= 0xDC00 and low <= 0xDFFF then
						code = 0x10000 + (code - 0xD800) * 0x400 + (low - 0xDC00)
						p.pos += 6
					end
				end
				local okChar, ch = pcall(utf8.char, code)
				if not okChar then
					fail(p, "invalid unicode codepoint")
				end
				table.insert(parts, ch :: string)
			else
				fail(p, "invalid escape '\\" .. e .. "'")
			end
		elseif string.byte(c) < 0x20 then
			fail(p, "unescaped control character in string")
		else
			table.insert(parts, c)
			p.pos += 1
		end
	end
end

local function parseNumber(p: Parser): number
	local start = p.pos
	if p.s:sub(p.pos, p.pos) == "-" then
		p.pos += 1
	end
	while p.pos <= p.len do
		local c = p.s:sub(p.pos, p.pos)
		if c:match("[0-9.eE%+%-]") then
			p.pos += 1
		else
			break
		end
	end
	local text = p.s:sub(start, p.pos - 1)
	local n = tonumber(text)
	if n == nil then
		fail(p, "invalid number '" .. text .. "'")
	end
	return n :: number
end

local function parseLiteral(p: Parser, literal: string, value: any): any
	if p.s:sub(p.pos, p.pos + #literal - 1) ~= literal then
		fail(p, "expected '" .. literal .. "'")
	end
	p.pos += #literal
	return value
end

parseValue = function(p: Parser): any
	skipWs(p)
	if p.pos > p.len then
		fail(p, "unexpected end of input")
	end
	local c = p.s:sub(p.pos, p.pos)
	if c == "{" then
		p.pos += 1
		local obj: { [any]: any } = {}
		skipWs(p)
		if p.s:sub(p.pos, p.pos) == "}" then
			p.pos += 1
			return obj
		end
		while true do
			skipWs(p)
			if p.s:sub(p.pos, p.pos) ~= '"' then
				fail(p, "expected object key string")
			end
			local key = parseString(p)
			skipWs(p)
			if p.s:sub(p.pos, p.pos) ~= ":" then
				fail(p, "expected ':' after object key")
			end
			p.pos += 1
			obj[key] = parseValue(p)
			skipWs(p)
			local sep = p.s:sub(p.pos, p.pos)
			if sep == "}" then
				p.pos += 1
				return obj
			elseif sep == "," then
				p.pos += 1
			else
				fail(p, "expected ',' or '}' in object")
			end
		end
	elseif c == "[" then
		p.pos += 1
		local arr: { any } = {}
		skipWs(p)
		if p.s:sub(p.pos, p.pos) == "]" then
			p.pos += 1
			return arr
		end
		while true do
			table.insert(arr, parseValue(p))
			skipWs(p)
			local sep = p.s:sub(p.pos, p.pos)
			if sep == "]" then
				p.pos += 1
				return arr
			elseif sep == "," then
				p.pos += 1
			else
				fail(p, "expected ',' or ']' in array")
			end
		end
	elseif c == '"' then
		return parseString(p)
	elseif c == "t" then
		return parseLiteral(p, "true", true)
	elseif c == "f" then
		return parseLiteral(p, "false", false)
	elseif c == "n" then
		return parseLiteral(p, "null", nil)
	else
		return parseNumber(p)
	end
end

--- Giải mã chuỗi JSON. Trả (nil, err) nếu dữ liệu không hợp lệ.
function Json.decode(text: string): (any, string?)
	if typeof(text) ~= "string" then
		return nil, "json.decode: input must be a string"
	end
	local parser: Parser = { s = text, pos = 1, len = #text }
	local ok, res = pcall(function(): any
		local v = parseValue(parser)
		skipWs(parser)
		if parser.pos <= parser.len then
			fail(parser, "trailing characters after JSON value")
		end
		return v
	end)
	if not ok then
		return nil, tostring(res)
	end
	return res, nil
end

return Json
