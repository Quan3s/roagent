--!strict
-- ModuleScript: RoAgent > tools > memory
-- Cầu nối tool -> Memory (memory_store/memory_recall/memory_list).

local MemoryTools = {}

export type ToolResult = {
	success: boolean,
	data: any?,
	error: string?,
}

export type RegisterFn = ({ [string]: (any) -> ToolResult }) -> ()

--- Đăng ký nhóm memory_* vào registry. memory = đối tượng Memory.
function MemoryTools.register(memory: any, register: RegisterFn)
	register({
		memory_store = function(args: any): ToolResult
			if typeof(args) ~= "table" then
				return { success = false, error = "args must be a table" }
			end
			local a = args :: { [string]: any }
			local text: string? = nil
			if typeof(a["text"]) == "string" then
				text = a["text"] :: string
			elseif typeof(a["fact"]) == "string" then
				text = a["fact"] :: string
			end
			if not text or text == "" then
				return { success = false, error = "arg 'text' (or 'fact') must be a non-empty string" }
			end
			local key = a["key"]
			local fact = text :: string
			if typeof(key) == "string" and key ~= "" then
				fact = (key :: string) .. ": " .. fact
			end
			memory:remember(fact)
			return { success = true, data = { stored = true, total = memory:countFacts() } }
		end,

		memory_recall = function(args: any): ToolResult
			if typeof(args) ~= "table" then
				return { success = false, error = "args must be a table" }
			end
			local a = args :: { [string]: any }
			local query = a["query"]
			if typeof(query) ~= "string" then
				return { success = false, error = "arg 'query' must be a string" }
			end
			local limit: number? = nil
			if a["limit"] ~= nil then
				if typeof(a["limit"]) ~= "number" then
					return { success = false, error = "arg 'limit' must be a number" }
				end
				limit = math.clamp(math.floor(a["limit"] :: number), 1, 20)
			end
			return { success = true, data = memory:recall(query :: string, limit) }
		end,

		memory_list = function(_args: any): ToolResult
			return { success = true, data = memory:facts() }
		end,
	})
end

return MemoryTools
