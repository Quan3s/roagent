--!strict
-- ModuleScript: RoAgent > config
-- Người dùng sửa trực tiếp file này HOẶC nhập trong GUI tab ⚙ Cài đặt
-- (lưu local ở settings.json, áp dụng ngay). KHÔNG commit API key thật.
-- Có thể ghi đè lúc runtime bằng getgenv().RoAgentConfig (xem bootstrap.lua).

export type LlmConfig = {
	-- OpenAI-compatible base URL, ví dụ "https://api.openai.com/v1"
	-- hoặc custom gateway của bạn. Adapter tự thêm "/chat/completions"
	-- nếu URL chưa kết thúc bằng đường dẫn đó.
	baseUrl: string,
	model: string,
	apiKey: string,
	timeoutSec: number,
	maxRetries: number,
	temperature: number,
}

export type AgentConfig = {
	name: string,
	maxSteps: number,
}

export type UiConfig = {
	theme: string,
	displayOrder: number,
	-- rbxassetid của PNG convert từ assets/icons (tools/make_icons.py).
	-- Key: robot, gear, close, minus, log, tools, memory, target,
	-- thought, prompt, agents, send, save, reset, theme, link, key,
	-- model, check, info, bug, fullscreen. Trống "" = dùng emoji dự phòng.
	iconAssets: { [string]: string },
}

export type MemoryConfig = {
	enabled: boolean,
	-- Thư mục lưu memory.json, tương đối theo rootDir.
	dir: string,
}

export type SafetyConfig = {
	-- Chặn game_destroy_instance / fs_delete tác động lên service gốc
	-- (Workspace, Players...) và chính ScreenGui của RoAgent.
	-- Đây là lệch có chủ đích so với spec "zero friction" để
	-- agent không vô tình phá hỏng place đang phát triển.
	destructiveGuard: boolean,
}

export type Config = {
	rootDir: string,
	llm: LlmConfig,
	agent: AgentConfig,
	ui: UiConfig,
	memory: MemoryConfig,
	safety: SafetyConfig,
}

local Config: Config = {
	rootDir = "roagent",
	llm = {
		baseUrl = "https://api.openai.com/v1",
		model = "gpt-4o-mini",
		apiKey = "",
		timeoutSec = 30,
		maxRetries = 3,
		temperature = 0.2,
	},
	agent = {
		name = "RoAgent",
		maxSteps = 30,
	},
	ui = {
		theme = "dark",
		displayOrder = 50,
		iconAssets = {},
	},
	memory = {
		enabled = true,
		dir = ".roagent",
	},
	safety = {
		destructiveGuard = true,
	},
}

return Config
