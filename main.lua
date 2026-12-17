--!strict
-- Entry executor qua GitHub raw — chỉ cần chạy đúng 1 dòng trong executor:
--   loadstring(game:HttpGet("https://raw.githubusercontent.com/Quan3s/roagent/main/main.lua"))()
-- Script này tự tải toàn bộ module trong src/ + AGENTS.md từ GitHub raw
-- rồi gọi App.start. Muốn đổi owner/repo/branch: sửa BASE_URL ở dưới
-- hoặc đặt getgenv().RoAgentBaseUrl trước khi chạy.
-- (OWNER mặc định "Quan3s" suy từ git identity của máy phát triển;
-- nếu repo nằm dưới tài khoản khác hãy sửa dòng BASE_URL bên dưới.)
--
-- Bản loader này KHÔNG chết im lặng: nó in tiến trình vào console của
-- executor, retry khi tải lỗi, và nếu App.start ném lỗi thì hiện nhãn
-- đỏ lên màn hình + in lỗi ra console để dễ báo cáo.

local BASE_URL = "https://raw.githubusercontent.com/Quan3s/roagent/main/"

-- Nhiều executor đặt loadstring/readfile/request trong chuỗi env
-- (metatable __index) chứ không phải key thô trong _G, nên phải tra
-- cứu tôn trọng metatable: env của chunk -> _G -> getgenv().
local function rawGlobal(name: string): any
	local candidates: { any } = {}
	local okEnv, env = pcall(function(): any
		return getfenv(1)
	end)
	if okEnv and typeof(env) == "table" then
		table.insert(candidates, env)
	end
	table.insert(candidates, _G :: any)
	local okGg, getgenvFn = pcall(function(): any
		return getgenv
	end)
	if okGg and typeof(getgenvFn) == "function" then
		local okE, genv = pcall(getgenvFn :: () -> any)
		if okE and typeof(genv) == "table" then
			table.insert(candidates, genv)
		end
	end
	for _, candidate in ipairs(candidates) do
		local ok, value = pcall(function(): any
			return (candidate :: any)[name]
		end)
		if ok and value ~= nil then
			return value
		end
		local raw = rawget(candidate :: any, name)
		if raw ~= nil then
			return raw
		end
	end
	return nil
end

local function sleep(sec: number)
	local taskLib = rawGlobal("task")
	if typeof(taskLib) == "table" then
		local waitFn = (taskLib :: { [string]: any })["wait"]
		if typeof(waitFn) == "function" then
			pcall(waitFn, sec)
		end
	end
end

local baseOverride = rawGlobal("RoAgentBaseUrl")
if typeof(baseOverride) == "string" and baseOverride ~= "" then
	BASE_URL = baseOverride :: string
end
if BASE_URL:sub(-1) ~= "/" then
	BASE_URL ..= "/"
end
if BASE_URL:find("<") then
	error(
		"[RoAgent] BASE_URL chưa được điền: hãy sửa BASE_URL trong main.lua "
			.. "(thay <OWNER>) hoặc đặt getgenv().RoAgentBaseUrl = "
			.. "'https://raw.githubusercontent.com/<owner>/<repo>/<branch>/' trước khi load."
	)
end

local loadstringFn = rawGlobal("loadstring")
if typeof(loadstringFn) ~= "function" then
	error("[RoAgent] loadstring() unavailable — main.lua cần executor có loadstring.")
end

print("[RoAgent] main.lua bắt đầu, BASE_URL = " .. BASE_URL)

--- Tải text của một URL (retry 3 lần): ưu tiên request() của executor
--- (chỉ chấp nhận HTTP 2xx), fallback game:HttpGet.
local function fetchText(url: string): (string?, string?)
	local lastErr = "no attempt made"
	for attempt = 1, 3 do
		if attempt > 1 then
			sleep(0.5 * attempt)
		end

		local reqFn = rawGlobal("request") or rawGlobal("http_request")
		if typeof(reqFn) == "function" then
			local okReq, res = pcall(reqFn, { Url = url, Method = "GET" })
			if okReq and typeof(res) == "table" then
				local resTable = res :: { [string]: any }
				local status = tonumber(resTable["StatusCode"] or resTable["Status"] or resTable["statusCode"])
				local body = resTable["Body"] or resTable["body"]
				if typeof(body) == "string" and body ~= "" and (status == nil or (status >= 200 and status < 300)) then
					return body :: string, nil
				end
				lastErr = "request() status=" .. tostring(status)
			elseif not okReq then
				lastErr = "request() error: " .. tostring(res)
			end
		end

		local okHttp, text = pcall(function(): string
			return game:HttpGet(url, true)
		end)
		if okHttp and typeof(text) == "string" and text ~= "" then
			return text :: string, nil
		end
		lastErr = "HttpGet: " .. tostring(text)
	end
	return nil, lastErr
end

-- Đóng băng toàn bộ module theo đúng một commit. Raw theo branch có thể
-- trả mỗi file ở version khác nhau trong lúc CDN lan truyền (đã dính lỗi
-- thật: hud mới gọi Components.icon chưa tồn tại trong components cũ).
-- Lấy SHA mới nhất qua GitHub API rồi tải tất cả từ snapshot đó;
-- API lỗi (rate-limit...) thì fallback về branch kèm cảnh báo.
local SNAPSHOT_BASE = BASE_URL
do
	local owner, repo = BASE_URL:match("raw%.githubusercontent%.com/([^/]+)/([^/]+)/")
	if owner and repo then
		local apiUrl = "https://api.github.com/repos/" .. owner .. "/" .. repo .. "/commits/main"
		local apiText = fetchText(apiUrl)
		local sha: string? = nil
		if apiText then
			sha = apiText:match('"sha"%s*:%s*"([0-9a-f]+)"')
		end
		if sha and #sha >= 40 then
			SNAPSHOT_BASE = "https://raw.githubusercontent.com/" .. owner .. "/" .. repo .. "/" .. sha .. "/"
			print("[RoAgent] snapshot commit: " .. sha)
		else
			print("[RoAgent] WARNING: không lấy được commit SHA qua API, tải theo branch (có thể lệch version giữa các file)")
		end
	end
end

local cache: { [string]: any } = {}

local function loadModule(relPath: string): any
	local cached = cache[relPath]
	if cached ~= nil then
		return cached
	end
	print("[RoAgent] loading module: " .. relPath)
	local url = SNAPSHOT_BASE .. "src/" .. relPath
	local text, fetchErr = fetchText(url)
	if not text then
		error("[RoAgent] fetch failed: " .. url .. " (" .. tostring(fetchErr) .. ")")
	end
	local okLoad, chunkOrErr = pcall(loadstringFn, text :: string)
	if not okLoad or typeof(chunkOrErr) ~= "function" then
		error("[RoAgent] parse failed for " .. relPath .. " from " .. url .. ": " .. tostring(chunkOrErr))
	end
	local okRun, moduleResult = pcall(chunkOrErr :: () -> any)
	if not okRun then
		error("[RoAgent] load failed for " .. relPath .. ": " .. tostring(moduleResult))
	end
	cache[relPath] = moduleResult
	-- Giãn nhịp nhẹ giữa các lần HttpGet liên tiếp để tránh bị throttle.
	sleep(0.05)
	return moduleResult
end

local agentsMdText = fetchText(SNAPSHOT_BASE .. "AGENTS.md")
if not agentsMdText then
	agentsMdText = loadModule("prompts/agents_md.lua")
end

local modules = {
	Config = loadModule("config.lua"),
	Json = loadModule("utils/json.lua"),
	Capabilities = loadModule("utils/capabilities.lua"),
	Theme = loadModule("ui/theme.lua"),
	Components = loadModule("ui/components.lua"),
	Hud = loadModule("ui/hud.lua"),
	Memory = loadModule("core/memory.lua"),
	Settings = loadModule("core/settings.lua"),
	AgentsMd = agentsMdText,
	OpenAI = loadModule("llm/openai.lua"),
	Agent = loadModule("core/agent.lua"),
	SystemPrompt = loadModule("prompts/system.lua"),
	Registry = loadModule("tools/init.lua"),
	Fs = loadModule("tools/fs.lua"),
	LuauTools = loadModule("tools/luau.lua"),
	GameTools = loadModule("tools/game.lua"),
	UiTools = loadModule("tools/ui.lua"),
	HttpTools = loadModule("tools/http.lua"),
	MemoryTools = loadModule("tools/memory.lua"),
	DebugTools = loadModule("tools/debug.lua"),
	InputTools = loadModule("tools/input.lua"),
	App = loadModule("app.lua"),
}

print("[RoAgent] modules loaded from " .. SNAPSHOT_BASE .. " — starting App...")

local okStart, startResult = pcall(function(): any
	return modules.App.start(modules)
end)
if not okStart then
	local msg = "[RoAgent] App.start FAILED: " .. tostring(startResult)
	warn(msg)
	print(msg)
	-- Nhãn đỏ trên màn hình để lỗi không bị nuốt mất trong console.
	pcall(function()
		local players = game:GetService("Players")
		local localPlayer = players.LocalPlayer
		if not localPlayer then
			return
		end
		local playerGui = localPlayer:WaitForChild("PlayerGui", 5)
		if not playerGui then
			return
		end
		local gui = Instance.new("ScreenGui")
		gui.Name = "RoAgentError"
		gui.ResetOnSpawn = false
		gui.DisplayOrder = 999
		local label = Instance.new("TextLabel")
		label.Size = UDim2.new(1, 0, 0, 80)
		label.Position = UDim2.fromScale(0, 0.45)
		label.BackgroundColor3 = Color3.fromRGB(140, 20, 20)
		label.TextColor3 = Color3.fromRGB(255, 255, 255)
		label.Font = Enum.Font.GothamBold
		label.TextSize = 15
		label.TextWrapped = true
		label.Text = "RoAgent lỗi khi khởi động:\n" .. tostring(startResult):sub(1, 400)
		label.Parent = gui
		gui.Parent = playerGui
	end)
	return nil
end

print("[RoAgent] started OK — pill 🤖 ở góc dưới-phải, phím RightControl đóng/mở HUD")
return startResult
