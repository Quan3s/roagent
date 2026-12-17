--!nonstrict
-- Test logic thuần cho RoAgent bằng Luau CLI (không cần Roblox):
--   cd /app/roagent && luau tests/logic-test.luau
-- Các đường Roblox/executor thật (HUD vẽ màn hình, request API thật,
-- VirtualInputManager...) KHÔNG được test ở đây — xem README mục NOT ASSESSED.

-- _G readonly trong Luau standalone nên gán global trực tiếp.
warn = function(...)
	print("[warn]", ...)
end
if typeof(task) == "nil" then
	task = {
		wait = function() end,
		delay = function() end,
		spawn = function(f)
			f()
		end,
	}
end

local Json = require("../src/utils/json")
local Config = require("../src/config")
local Memory = require("../src/core/memory")
local Agent = require("../src/core/agent")
local FsTools = require("../src/tools/fs")
local LuauTools = require("../src/tools/luau")
local Settings = require("../src/core/settings")
local OpenAI = require("../src/llm/openai")
local Capabilities = require("../src/utils/capabilities")

local failures = 0
local function check(cond, name)
	if cond then
		print("PASS:", name)
	else
		failures += 1
		print("FAIL:", name)
	end
end

local function deepEq(a, b)
	if typeof(a) ~= typeof(b) then
		return false
	end
	if typeof(a) == "table" then
		for k, v in a do
			if not deepEq(v, b[k]) then
				return false
			end
		end
		for k in b do
			if a[k] == nil then
				return false
			end
		end
		return true
	end
	return a == b
end

--=====================================================================
-- JSON
--=====================================================================

do
	local value = {
		name = "RoAgent \"x\"\nline2 \\ tab\t",
		nums = { 1, 2.5, -3 },
		flag = true,
		nested = { ok = false },
		empty = {},
		nothing = Json.decode("null"),
	}
	local encoded, encErr = Json.encode(value)
	check(encErr == nil and typeof(encoded) == "string", "json encode ok")
	local decoded, decErr = Json.decode(encoded)
	check(decErr == nil and deepEq(decoded, value), "json roundtrip nested")

	local badDecoded, badErr = Json.decode("{not json")
	check(badDecoded == nil and badErr ~= nil, "json decode error on invalid input")

	local uni = Json.decode('"\\u00e9\\u0041"')
	check(uni == "éA", "json decode unicode escape")

	local badEnc, badEncErr = Json.encode(print)
	check(badEnc == nil and badEncErr ~= nil, "json encode rejects functions")

	local trailing, trailingErr = Json.decode("{} extra")
	check(trailing == nil and trailingErr ~= nil, "json decode rejects trailing garbage")
end

--=====================================================================
-- Config
--=====================================================================

check(typeof(Config.llm) == "table", "config has llm group")
check(typeof(Config.llm.baseUrl) == "string" and Config.llm.baseUrl ~= "", "config llm.baseUrl set")
check(typeof(Config.llm.model) == "string" and Config.llm.model ~= "", "config llm.model set")
check(Config.safety.destructiveGuard == true, "config destructiveGuard defaults true")

--=====================================================================
-- Fake capability + HUD + LLM
--=====================================================================

local files: { [string]: string } = {}
local folders: { [string]: boolean } = {}

local fakeCap = {
	readFile = function(path)
		local c = files[path]
		if c == nil then
			return false, "not found: " .. path
		end
		return true, c
	end,
	writeFile = function(path, content)
		files[path] = content
		return true, nil
	end,
	listFiles = function(_dir)
		local out = {}
		for p in files do
			table.insert(out, p)
		end
		return true, out
	end,
	fileExists = function(path)
		if files[path] ~= nil then
			return true, "file"
		end
		if folders[path] then
			return true, "folder"
		end
		return false, nil
	end,
	deleteFile = function(path)
		if files[path] ~= nil then
			files[path] = nil
			return true, nil
		end
		return false, "not found"
	end,
	ensureFolder = function(dir)
		folders[dir] = true
		return true, nil
	end,
	loadString = function(code)
		local fn, err = loadstring(code)
		if fn == nil then
			return false, nil, tostring(err)
		end
		return true, fn, nil
	end,
	setFenv = function(fn, env)
		if typeof(setfenv) ~= "function" then
			return false
		end
		local okSet = pcall(setfenv, fn, env)
		return okSet
	end,
	request = function()
		return false, nil, "no network in tests"
	end,
	httpGet = function()
		return false, nil, "no network in tests"
	end,
	hasExecutorApis = function()
		return true
	end,
}

local function fakeHud(promptAnswers)
	local answers = promptAnswers or {}
	local hud = {
		logs = {},
		goal = "",
		thought = "",
		plan = nil,
		state = "",
		expanded = false,
		toasts = {},
		toolsList = nil,
		memorySummary = "",
	}
	function hud.setExpanded(self, v)
		self.expanded = v
	end
	function hud.setState(self, s)
		self.state = s
	end
	function hud.setGoal(self, g)
		self.goal = g
	end
	function hud.setThought(self, t)
		self.thought = t
	end
	function hud.setPlan(self, p)
		self.plan = p
	end
	function hud.log(self, kind, msg, detail)
		table.insert(self.logs, { kind = kind, msg = msg, detail = detail })
	end
	function hud.toast(self, msg, kind)
		table.insert(self.toasts, { msg = msg, kind = kind })
	end
	function hud.setTools(self, names)
		self.toolsList = names
	end
	function hud.setMemorySummary(self, text)
		self.memorySummary = text
	end
	function hud.promptUser(self, _question)
		local a = table.remove(answers, 1)
		return a or ""
	end
	return hud
end

local function fakeLlm(responses)
	local calls = 0
	local prompts = {}
	return {
		chat = function(systemPrompt, _messages)
			calls += 1
			table.insert(prompts, systemPrompt)
			local r = responses[calls]
			if r == nil then
				return false, nil, "no more fake responses"
			end
			if typeof(r) == "function" then
				return r()
			end
			return true, r, nil
		end,
		calls = function()
			return calls
		end,
		prompts = function()
			return prompts
		end,
	}
end

local function resp(tool, args, thought, plan)
	local encoded = Json.encode({
		thought = thought or "test step",
		plan = plan or { "step one" },
		action = { tool = tool, args = args },
		confidence = 0.9,
	})
	assert(typeof(encoded) == "string")
	return encoded
end

local function buildRegistry(cap)
	local registry = {}
	local function reg(tbl)
		for k, v in tbl do
			registry[k] = v
		end
	end
	FsTools.register(cap, reg)
	LuauTools.register(cap, reg)
	return registry
end

local function testConfig(maxSteps)
	return {
		rootDir = "roagent",
		agent = { name = "RoAgent", maxSteps = maxSteps or 10 },
		memory = { enabled = true, dir = ".roagent" },
		llm = {},
		safety = { destructiveGuard = true },
	}
end

--=====================================================================
-- Memory: remember/reccall/persist
--=====================================================================

do
	files = {}
	folders = {}
	local memory = Memory.new({ json = Json, cap = fakeCap, config = testConfig() })
	memory:load()
	memory:remember("Người dùng thích theme tối để code ban đêm")
	memory:remember("Người dùng thích theme tối để code ban đêm") -- trùng: dedupe
	memory:remember("Project RoAgent chạy 100% client side bằng Luau")
	check(memory:countFacts() == 2, "memory dedupes facts")

	local hit = memory:recall("theme tối code ban đêm", 5)
	check(#hit == 1 and hit[1]:find("theme tối") ~= nil, "memory recall by keywords")

	check(files["roagent/.roagent/memory.json"] ~= nil, "memory persisted to file")

	local reloaded = Memory.new({ json = Json, cap = fakeCap, config = testConfig() })
	reloaded:load()
	check(reloaded:countFacts() == 2, "memory reload from disk")

	memory:pushMessage("user", "hello")
	memory:pushMessage("assistant", "world")
	local msgs = memory:messages()
	check(#msgs == 2 and msgs[1].role == "user" and msgs[2].content == "world", "memory short-term messages")
end

--=====================================================================
-- fs + luau tools (qua registry mà agent dùng)
--=====================================================================

do
	local registry = buildRegistry(fakeCap)
	files["roagent/src/config.lua"] = "-- fake"

	local r1 = registry.fs_exists({ path = "roagent/src/config.lua" })
	check(r1.success == true and r1.data.exists == true, "fs_exists true for seeded file")

	local r2 = registry.fs_exists({ path = "nope/missing.lua" })
	check(r2.success == true and r2.data.exists == false, "fs_exists false for missing file")

	local r3 = registry.fs_read({ path = 42 })
	check(r3.success == false, "fs_read validates arg types")

	local v1 = registry.luau_validate({ code = "local x = 1\nreturn x" })
	check(v1.success == true, "luau_validate accepts valid code")

	local v2 = registry.luau_validate({ code = "local = =" })
	check(v2.success == false, "luau_validate rejects invalid code")

	local e1 = registry.luau_eval({ code = "return 40 + 2" })
	check(e1.success == true and e1.data.result == 42, "luau_eval returns result field")

	local e2 = registry.luau_eval({ code = "print('hello', 6 * 7)\nreturn 1" })
	check(e2.success == true and e2.data.result == 1, "luau_eval returns result with prints")
	local e2b = registry.run_luau({ code = "return 'alias-ok'" })
	check(e2b.success == true and e2b.data.result == "alias-ok", "run_luau alias works")
	if typeof(setfenv) == "function" then
		check(
			typeof(e2.data.output) == "string" and e2.data.output:find("hello\t42", 1, true) ~= nil,
			"luau_eval captures print output (terminal-like)"
		)
	else
		print("SKIP: luau_eval print capture (no setfenv in this environment)")
	end

	local f1 = registry.luau_format({ code = "if true then\nprint(1)\nelse\nprint(2)\nend" })
	check(f1.success == true and f1.data:find("\tprint%(1%)") ~= nil, "luau_format indents block body")
	check(f1.success == true and f1.data:find("\nelse\n") ~= nil, "luau_format puts else at column 0")
	check(f1.success == true and f1.data:find("\n\tprint%(2%)") ~= nil, "luau_format indents else body like if body")
end

--=====================================================================
-- Agent loop end-to-end với LLM giả
--=====================================================================

do
	files = {}
	folders = {}
	files["roagent/src/config.lua"] = "-- fake"
	local registry = buildRegistry(fakeCap)
	local memory = Memory.new({ json = Json, cap = fakeCap, config = testConfig() })
	local hud = fakeHud()
	local llm = fakeLlm({
		resp("fs_exists", { path = "roagent/src/config.lua" }, "kiểm tra file config", { "check file", "validate", "finish" }),
		resp("luau_validate", { code = "local x = 1\nreturn x" }, "validate đoạn code mẫu"),
		resp("finish", { result = "all done", memory = "user thích theme tối" }, "xong"),
	})
	local agent = Agent.new({
		llm = llm,
		tools = registry,
		memory = memory,
		hud = hud,
		config = testConfig(),
		systemPrompt = "test prompt",
		json = Json,
	})

	local ok, message = agent:run("kiểm tra config và validate code")
	check(ok == true and message == "all done", "agent runs to finish")
	check(llm.calls() == 3, "agent made exactly 3 LLM calls")
	check(memory:countFacts() == 1, "agent stored finish memory note")
	check(hud.goal == "kiểm tra config và validate code", "agent set HUD goal")
	check(hud.state == "success", "agent set HUD success state")
	local sawToolLog = false
	for _, entry in ipairs(hud.logs) do
		if entry.kind == "tool" then
			sawToolLog = true
		end
	end
	check(sawToolLog, "agent logged tool calls to HUD")
end

--=====================================================================
-- Agent: phục hồi sau JSON hỏng + tool lạ
--=====================================================================

do
	files = {}
	local registry = buildRegistry(fakeCap)
	local memory = Memory.new({ json = Json, cap = fakeCap, config = testConfig() })
	local hud = fakeHud()
	local llm = fakeLlm({
		"Đây không phải JSON",
		resp("tool_khong_ton_tai", {}, "thử tool lạ"),
		resp("finish", { result = "recovered" }, "phục hồi xong"),
	})
	local agent = Agent.new({
		llm = llm,
		tools = registry,
		memory = memory,
		hud = hud,
		config = testConfig(),
		systemPrompt = "test",
		json = Json,
	})
	local ok, message = agent:run("test recovery")
	check(ok == true and message == "recovered", "agent recovers from malformed JSON and unknown tool")
end

--=====================================================================
-- Agent: chạm maxSteps -> dừng có lỗi rõ ràng
--=====================================================================

do
	files = {}
	files["x.lua"] = "x"
	local registry = buildRegistry(fakeCap)
	local memory = Memory.new({ json = Json, cap = fakeCap, config = testConfig() })
	local hud = fakeHud()
	local llm = fakeLlm({
		function()
			return true, resp("fs_exists", { path = "x.lua" }, "lặp mãi"), nil
		end,
		function()
			return true, resp("fs_exists", { path = "x.lua" }, "lặp mãi"), nil
		end,
		function()
			return true, resp("fs_exists", { path = "x.lua" }, "lặp mãi"), nil
		end,
		function()
			return true, resp("fs_exists", { path = "x.lua" }, "lặp mãi"), nil
		end,
	})
	local agent = Agent.new({
		llm = llm,
		tools = registry,
		memory = memory,
		hud = hud,
		config = testConfig(3),
		systemPrompt = "test",
		json = Json,
	})
	local ok, message = agent:run("loop forever")
	check(ok == false and message == "exceeded maxSteps", "agent stops at maxSteps")
	check(llm.calls() == 3, "agent respects maxSteps count")
end

--=====================================================================
-- Settings persist + OpenAI đọc config sống + setSystemPrompt
--=====================================================================

do
	files = {}
	folders = {}
	local okSave, errSave = Settings.save(fakeCap, Json, "roagent/.roagent/settings.json", {
		llm = {
			baseUrl = "https://example.test/v1",
			model = "m1",
			apiKey = "secret-test-key",
			timeoutSec = 30,
			maxRetries = 2,
			temperature = 0.5,
		},
		systemPrompt = "SYS PROMPT",
		agentsMd = "# AGENTS tuỳ chỉnh",
	})
	check(okSave == true and errSave == nil, "settings save roundtrip write")
	local loaded = Settings.load(fakeCap, Json, "roagent/.roagent/settings.json")
	check(loaded ~= nil and loaded.llm.apiKey == "secret-test-key", "settings load returns saved apiKey")
	check(loaded ~= nil and loaded.systemPrompt == "SYS PROMPT", "settings load returns systemPrompt")
	check(loaded ~= nil and loaded.agentsMd == "# AGENTS tuỳ chỉnh", "settings load returns agentsMd")

	local missing = Settings.load(fakeCap, Json, "roagent/.roagent/nope.json")
	check(missing == nil, "settings load missing file returns nil")
end

do
	local seen = {}
	local liveCap = {
		request = function(spec)
			table.insert(seen, spec)
			local body = Json.encode({ choices = { { message = { content = "ok-choice" } } } })
			return true, { StatusCode = 200, Body = body }, nil
		end,
	}
	local llmCfg = {
		baseUrl = "https://example.test/v1",
		model = "model-a",
		apiKey = "key-a",
		timeoutSec = 5,
		maxRetries = 1,
		temperature = 0.1,
	}
	local adapter = OpenAI.new({ json = Json, cap = liveCap, llm = llmCfg })
	local ok1, content1 = adapter.chat("sys", { { role = "user", content = "hi" } })
	check(ok1 == true and content1 == "ok-choice", "openai adapter parses choices content")
	check(seen[1].Headers.Authorization == "Bearer key-a", "openai uses initial apiKey")
	check(seen[1].Body:find('"model":"model-a"', 1, true) ~= nil, "openai uses initial model")

	-- GUI sửa config tại chỗ: adapter phải ăn ngay không cần tạo lại.
	llmCfg.model = "model-b"
	llmCfg.apiKey = "key-b"
	llmCfg.baseUrl = "https://example.test/v2/"
	local ok2 = adapter.chat("sys", {})
	check(ok2 == true, "openai second call succeeds")
	check(seen[2].Url == "https://example.test/v2/chat/completions", "openai uses updated baseUrl")
	check(seen[2].Headers.Authorization == "Bearer key-b", "openai uses updated apiKey")
	check(seen[2].Body:find('"model":"model-b"', 1, true) ~= nil, "openai uses updated model")
end

do
	files = {}
	local registry = buildRegistry(fakeCap)
	local memory = Memory.new({ json = Json, cap = fakeCap, config = testConfig() })
	local hud = fakeHud()
	local llm = fakeLlm({
		resp("finish", { result = "first" }, "run 1"),
		resp("finish", { result = "second" }, "run 2"),
	})
	local agent = Agent.new({
		llm = llm,
		tools = registry,
		memory = memory,
		hud = hud,
		config = testConfig(),
		systemPrompt = "prompt-one",
		json = Json,
	})
	local okA = agent:run("goal 1")
	agent:setSystemPrompt("prompt-two")
	local okB = agent:run("goal 2")
	local prompts = llm.prompts()
	check(okA == true and okB == true, "agent runs before and after setSystemPrompt")
	check(prompts[1] == "prompt-one", "agent used initial system prompt first run")
	check(prompts[2] == "prompt-two", "agent used updated system prompt second run")
end

--=====================================================================
-- Capabilities: thiếu API executor phải báo (false, err), không throw
--=====================================================================

do
	local okRead, errRead = Capabilities.readFile("definitely/missing-roagent-test.txt")
	check(okRead == false and typeof(errRead) == "string", "capabilities readFile reports unavailable gracefully")
	check(typeof(Capabilities.hasExecutorApis()) == "boolean", "capabilities hasExecutorApis returns boolean")
	check(typeof(Capabilities.globalEnv()) == "table", "capabilities globalEnv returns a table")
end

print("")
if failures > 0 then
	error("LOGIC TESTS FAILED: " .. failures .. " failure(s)")
end
print("ALL LOGIC TESTS PASSED")
