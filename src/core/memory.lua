--!strict
-- ModuleScript: RoAgent > core > memory
-- Ba tầng memory theo spec §5:
--   * Short-term: mảng message cho LLM (role/content), ước lượng token.
--   * Working:    dict trạng thái phiên làm việc hiện tại.
--   * Long-term:  facts lưu bền ở <rootDir>/<memory.dir>/memory.json
--                 qua capability filesystem (không có executor thì tắt êm).

local Memory = {}
Memory.__index = Memory

export type Message = {
	role: string,
	content: string,
}

export type MemoryDeps = {
	json: any,
	cap: any,
	config: any,
}

local function tokenize(text: string): { [string]: boolean }
	local words: { [string]: boolean } = {}
	for w in text:lower():gmatch("[%w_]+") do
		if #w >= 2 then
			words[w] = true
		end
	end
	return words
end

function Memory.new(deps: MemoryDeps): any
	local self = setmetatable({}, Memory) :: any
	self._json = deps.json
	self._cap = deps.cap
	self._config = deps.config
	self._messages = {} :: { Message }
	self._facts = {} :: { string }
	self._working = {} :: { [string]: any }
	self._warnedSave = false

	local cfg = deps.config
	local rootDir = "roagent"
	local dir = ".roagent"
	local enabled = true
	if typeof(cfg) == "table" then
		rootDir = cfg.rootDir or rootDir
		if typeof(cfg.memory) == "table" then
			dir = cfg.memory.dir or dir
			enabled = cfg.memory.enabled ~= false
		end
	end
	self._enabled = enabled
	self._dirPath = rootDir .. "/" .. dir
	self._filePath = self._dirPath .. "/memory.json"
	return self
end

--=====================================================================
-- Short-term (LLM messages)
--=====================================================================

function Memory:pushMessage(role: string, content: string)
	table.insert(self._messages, { role = role, content = content })
end

--- Bản sao mảng message theo định dạng chat của OpenAI.
function Memory:messages(): { Message }
	local out: { Message } = {}
	for _, m in ipairs(self._messages) do
		table.insert(out, { role = m.role, content = m.content })
	end
	return out
end

--- Ước lượng độ dài ngữ cảnh (ký tự; token xấp xỉ = chars / 4).
function Memory:totalChars(): number
	local n = 0
	for _, m in ipairs(self._messages) do
		n += #m.content
	end
	return n
end

--=====================================================================
-- Working
--=====================================================================

function Memory:setWorking(key: string, value: any)
	self._working[key] = value
end

function Memory:getWorking(key: string): any
	return self._working[key]
end

--=====================================================================
-- Long-term facts
--=====================================================================

function Memory:facts(): { string }
	local out: { string } = {}
	for _, f in ipairs(self._facts) do
		table.insert(out, f)
	end
	return out
end

function Memory:countFacts(): number
	return #self._facts
end

--- Lưu một fact dài hạn (khử trùng lặp nguyên văn) và ghi xuống đĩa.
function Memory:remember(fact: string)
	local trimmed = fact:gsub("^%s+", ""):gsub("%s+$", "")
	if trimmed == "" then
		return
	end
	for _, existing in ipairs(self._facts) do
		if existing == trimmed then
			return
		end
	end
	table.insert(self._facts, trimmed)
	self:save()
end

--- Recall bằng keyword/Jaccard đơn giản (spec §5), trả tối đa `limit` fact.
function Memory:recall(query: string, limit: number?): { string }
	local maxResults = limit or 5
	if query == "" then
		return {}
	end
	local queryWords = tokenize(query)
	local scored: { { fact: string, score: number } } = {}
	for _, fact in ipairs(self._facts) do
		local factWords = tokenize(fact)
		local intersection = 0
		local union = 0
		for w in queryWords do
			union += 1
			if factWords[w] then
				intersection += 1
			end
		end
		for w in factWords do
			if not queryWords[w] then
				union += 1
			end
		end
		if intersection > 0 and union > 0 then
			table.insert(scored, { fact = fact, score = intersection / union })
		end
	end
	table.sort(scored, function(a, b)
		return a.score > b.score
	end)
	local out: { string } = {}
	for i = 1, math.min(#scored, maxResults) do
		table.insert(out, scored[i].fact)
	end
	return out
end

--- Nạp facts từ memory.json nếu đọc được. Thiếu file/API thì bỏ qua êm.
function Memory:load()
	if not self._enabled then
		return
	end
	local ok, text = self._cap.readFile(self._filePath)
	if not ok or not text then
		return
	end
	local data, err = self._json.decode(text)
	if err or typeof(data) ~= "table" then
		return
	end
	local facts = (data :: { [string]: any })["facts"]
	if typeof(facts) ~= "table" then
		return
	end
	local loaded: { string } = {}
	for _, f in ipairs(facts :: { any }) do
		if typeof(f) == "string" then
			table.insert(loaded, f :: string)
		end
	end
	self._facts = loaded
end

--- Ghi facts xuống memory.json (best-effort, warn tối đa 1 lần).
function Memory:save()
	if not self._enabled then
		return
	end
	local encoded, encErr = self._json.encode({
		version = 1,
		updatedAt = os.time(),
		facts = self._facts,
	})
	if not encoded then
		if not self._warnedSave then
			self._warnedSave = true
			warn("[RoAgent] memory encode failed:", encErr)
		end
		return
	end
	local folderOk, folderErr = self._cap.ensureFolder(self._dirPath)
	if not folderOk and not self._warnedSave then
		-- Một số executor tự tạo thư mục khi writefile; thử ghi luôn.
		self._warnedSave = true
		warn("[RoAgent] memory folder:", folderErr, "(will try write anyway)")
	end
	local ok, err = self._cap.writeFile(self._filePath, encoded :: string)
	if not ok and not self._warnedSave then
		self._warnedSave = true
		warn("[RoAgent] memory save failed:", err)
	end
end

return Memory
