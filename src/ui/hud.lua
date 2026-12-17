--!strict
-- ModuleScript: RoAgent > ui > hud
-- HUD của RoAgent: pill 44x44 khi thu gọn, panel 460x400 trên desktop,
-- bottom sheet trên điện thoại dọc, dock bên phải khi ngang (spec §7-8).
-- Trạng thái mở/đóng nằm duy nhất tại Hud:setExpanded.

local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local Players = game:GetService("Players")

local Hud = {}
Hud.__index = Hud

export type HudDeps = {
	theme: any,
	components: any,
	config: any,
	onGoal: (string) -> (),
	onSaveSettings: ((values: any) -> (boolean, string?))?,
	onResetSettings: (() -> any)?,
	initialLayout: any?,
	onPersistLayout: ((layout: any) -> ())?,
}

local STATE_NAMES: { [string]: boolean } = {
	idle = true,
	thinking = true,
	acting = true,
	success = true,
	error = true,
	waiting = true,
}

local LOG_ICONS: { [string]: string } = {
	info = "ℹ",
	ok = "✓",
	err = "✗",
	tool = "🔧",
	thought = "💭",
	debug = "🐞",
}

local LOG_COLORS: { [string]: string } = {
	info = "info",
	ok = "success",
	err = "error",
	tool = "accent",
	thought = "text_secondary",
	debug = "text_muted",
}

local LOG_ICON_KEY: { [string]: string } = {
	info = "info",
	ok = "check",
	err = "close",
	tool = "tools",
	thought = "thought",
	debug = "bug",
}

local MAX_LOG_ROWS = 40
local MAX_TOASTS = 2

local function modeFor(w: number, h: number): string
	if w < 600 then
		return if h > w then "sheet" else "dock"
	end
	return "floating"
end

function Hud.new(deps: HudDeps): any
	local self = setmetatable({}, Hud) :: any
	self._theme = deps.theme
	self._components = deps.components
	self._config = deps.config
	self._onGoal = deps.onGoal
	self._onSaveSettings = deps.onSaveSettings
	self._onResetSettings = deps.onResetSettings
	self._onPersistLayout = deps.onPersistLayout
	self._initialLayout = deps.initialLayout
	self._customW = nil
	self._customH = nil
	self._preKbY = nil
	self._lastPersistAt = 0
	if typeof(deps.initialLayout) == "table" then
		local l = deps.initialLayout :: { [string]: any }
		if typeof(l["panelW"]) == "number" then
			self._customW = l["panelW"]
		end
		if typeof(l["panelH"]) == "number" then
			self._customH = l["panelH"]
		end
	end
	self._alive = true
	self._expanded = false
	self._animToken = 0
	self._state = "idle"
	self._page = "log"
	self._mode = "floating"
	self._firstLayout = true
	self._kbShift = 0
	self._sheetFullscreen = false
	self._prompting = false
	self._conns = {}
	self._dragCleanups = {}
	self._logRows = {}
	self._logSeq = 0
	self._toasts = {}
	self._promptEvent = Instance.new("BindableEvent")
	self._ctxMenu = nil
	self._ctxBackdrop = nil

	local C = self._components
	local theme = self._theme
	local palette = theme.current()
	local displayOrder = 50
	if typeof(self._config) == "table" and typeof(self._config.ui) == "table" then
		displayOrder = self._config.ui.displayOrder or 50
	end

	local function iconAsset(key: string): string
		if typeof(self._config) == "table" and typeof(self._config.ui) == "table" then
			local assets = self._config.ui.iconAssets
			if typeof(assets) == "table" then
				local v = assets[key]
				if typeof(v) == "string" and v ~= "" then
					return v :: string
				end
			end
		end
		return ""
	end

	-- Phòng thủ: nếu components.lua bị tải lệch version thiếu icon(),
	-- tự dựng ô glyph thay vì chết "attempt to call a nil value".
	local function makeIcon(opts: any): Frame
		if C.icon then
			return C.icon(opts)
		end
		local container = C.create("Frame", {
			Name = "Icon",
			Size = UDim2.fromOffset(opts.sizePx or 18, opts.sizePx or 18),
			BackgroundTransparency = 1,
			Active = false,
		}) :: Frame
		local glyph = C.create("TextLabel", {
			Name = "IconGlyph",
			Size = UDim2.fromScale(1, 1),
			BackgroundTransparency = 1,
			Text = opts.fallback or "",
			TextColor3 = opts.textColor or Color3.fromRGB(255, 255, 255),
			Font = Enum.Font.Gotham,
			TextSize = math.max((opts.sizePx or 18) - 2, 8),
			Active = false,
		}) :: TextLabel
		glyph.Parent = container
		return container
	end

	local player = Players.LocalPlayer
	local playerGui = player:WaitForChild("PlayerGui", 10)
	if not playerGui then
		error("[RoAgent] PlayerGui not found; HUD requires a LocalPlayer")
	end

	local gui = C.create("ScreenGui", {
		Name = "RoAgentGui",
		ResetOnSpawn = false,
		IgnoreGuiInset = false,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		DisplayOrder = displayOrder,
		Parent = playerGui,
	}) :: ScreenGui
	self._gui = gui

	-- Pill thu gọn -----------------------------------------------------
	local pill, pillDot, pillRing = C.pill(palette, {
		dotColor = palette["state_idle"],
		iconAssetId = iconAsset("robot"),
		onTap = function()
			self:setExpanded(true)
		end,
		onContextMenu = function()
			self:_toggleContextMenu()
		end,
	})
	pill.Parent = gui
	print("[RoAgent] pill mounted in PlayerGui")
	if typeof(self._initialLayout) == "table" then
		local l = self._initialLayout :: { [string]: any }
		if typeof(l["pillX"]) == "number" and typeof(l["pillY"]) == "number" then
			pill.Position = UDim2.fromOffset(l["pillX"] :: number, l["pillY"] :: number)
		end
	end
	self._pill = pill
	self._pillDot = pillDot
	self._pillRing = pillRing
	table.insert(
		self._dragCleanups,
		C.makeDraggable(pill, pill, function()
			self:_hideContextMenu()
			self:_persistLayout()
		end)
	)

	-- Panel chính ------------------------------------------------------
	-- Lớp bóng đổ 2.5D nằm dưới panel, bám theo Position/Size mỗi khi
	-- relayout hoặc kéo-thả (xem Hud:_syncShadow).
	local panelShadow = C.create("Frame", {
		Name = "PanelShadow",
		AnchorPoint = Vector2.new(0, 0),
		Position = UDim2.fromOffset(24, 36),
		Size = UDim2.fromOffset(460, 400),
		BackgroundColor3 = Color3.fromRGB(0, 0, 0),
		BackgroundTransparency = 0.55,
		BorderSizePixel = 0,
		Active = false,
		Visible = false,
		ZIndex = 9,
	}) :: Frame
	local shadowCorner = C.corner(20)
	shadowCorner.Parent = panelShadow
	panelShadow.Parent = gui
	self._panelShadow = panelShadow

	local panel = C.create("Frame", {
		Name = "Panel",
		AnchorPoint = Vector2.new(0, 0),
		Position = UDim2.fromOffset(24, 24),
		Size = UDim2.fromOffset(460, 400),
		BackgroundColor3 = palette["bg_surface"],
		BorderSizePixel = 0,
		Visible = false,
		Active = false,
		ClipsDescendants = true,
		ZIndex = 10,
	}) :: Frame
	panel:SetAttribute("bg", "bg_surface")
	self._panel = panel
	local panelScale = Instance.new("UIScale")
	panelScale.Name = "PanelScale"
	panelScale.Scale = 1
	panelScale.Parent = panel
	self._panelScale = panelScale

	local corner = C.corner(20)
	corner.Parent = panel
	local stroke = C.stroke(palette["border_subtle"], 1, "border_subtle")
	stroke.Parent = panel
	local panelGradient = Instance.new("UIGradient")
	panelGradient.Name = "PanelGradient"
	panelGradient.Rotation = 90
	panelGradient.Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0, palette["bg_elevated"]),
		ColorSequenceKeypoint.new(1, palette["bg_base"]),
	})
	panelGradient.Parent = panel
	self._panelGradient = panelGradient

	-- Titlebar (kéo được) ---------------------------------------------
	local titlebar = C.create("Frame", {
		Name = "Titlebar",
		Size = UDim2.new(1, 0, 0, 44),
		BackgroundColor3 = palette["bg_elevated"],
		BorderSizePixel = 0,
		Active = true,
		ZIndex = 11,
	}) :: Frame
	titlebar:SetAttribute("bg", "bg_elevated")
	titlebar.Parent = panel
	self._titlebar = titlebar
	local titleGradient = Instance.new("UIGradient")
	titleGradient.Name = "TitleGradient"
	titleGradient.Rotation = 90
	titleGradient.Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0, palette["bg_elevated"]),
		ColorSequenceKeypoint.new(1, palette["bg_surface"]),
	})
	titleGradient.Parent = titlebar
	self._titleGradient = titleGradient

	local titleLabel = C.create("TextLabel", {
		Name = "Title",
		Position = UDim2.fromOffset(12, 0),
		Size = UDim2.new(0, 170, 1, 0),
		BackgroundTransparency = 1,
		Text = "RoAgent",
		TextColor3 = palette["text_primary"],
		Font = Enum.Font.GothamBold,
		TextSize = 15,
		TextXAlignment = Enum.TextXAlignment.Left,
		Active = false,
		ZIndex = 12,
	}) :: TextLabel
	titleLabel:SetAttribute("fg", "text_primary")
	titleLabel.Parent = titlebar
	local titleIcon = makeIcon({
		assetId = iconAsset("robot"),
		fallback = "🤖",
		sizePx = 18,
		textColor = palette["text_primary"],
	})
	titleIcon.AnchorPoint = Vector2.new(0, 0.5)
	titleIcon.Position = UDim2.new(0, 0, 0.5, 0)
	titleIcon.Parent = titleLabel
	local titlePad = Instance.new("UIPadding")
	titlePad.PaddingLeft = UDim.new(0, 24)
	titlePad.Parent = titleLabel

	local stateLabel = C.create("TextLabel", {
		Name = "State",
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -148, 0.5, 0),
		Size = UDim2.fromOffset(104, 22),
		BackgroundTransparency = 1,
		Text = "● Idle",
		TextColor3 = palette["state_idle"],
		Font = Enum.Font.GothamMedium,
		TextSize = 12,
		TextXAlignment = Enum.TextXAlignment.Right,
		Active = false,
		ZIndex = 12,
	}) :: TextLabel
	stateLabel.Parent = titlebar
	self._stateLabel = stateLabel

	local function titleButton(glyph: string, iconKey: string, indexFromRight: number, onClick: () -> ()): TextButton
		local b = C.create("TextButton", {
			Name = "TitleBtn_" .. iconKey,
			AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.new(1, -(indexFromRight * 44) - 4, 0, 0),
			Size = UDim2.fromOffset(44, 44),
			BackgroundTransparency = 1,
			Text = "",
			AutoButtonColor = false,
			BorderSizePixel = 0,
			ZIndex = 12,
		}) :: TextButton
		b:SetAttribute("fg", "text_secondary")
		local icon = makeIcon({
			assetId = iconAsset(iconKey),
			fallback = glyph,
			sizePx = 20,
			textColor = palette["text_secondary"],
		})
		icon.AnchorPoint = Vector2.new(0.5, 0.5)
		icon.Position = UDim2.fromScale(0.5, 0.5)
		icon.Parent = b
		b.Activated:Connect(onClick)
		b.Parent = titlebar
		return b
	end

	titleButton("−", "minus", 2, function()
		self:setExpanded(false)
	end)
	titleButton("⚙", "gear", 1, function()
		local name = theme.toggle()
		theme.apply(gui)
		self:_refreshDynamicColors()
		self:toast("Theme: " .. name, "info")
	end)
	titleButton("×", "close", 0, function()
		self:setExpanded(false)
	end)

	table.insert(
		self._dragCleanups,
		C.makeDraggable({ titlebar, titleLabel, stateLabel }, panel, function()
			if self._mode == "floating" then
				if self._camera then
					self:_clampPanelToScreen()
				end
				self:_syncShadow()
			else
				-- Sheet/dock neo theo mép màn hình: kéo tự do sẽ phá neo
				-- nên trả panel về vị trí chuẩn (vuốt ở titlebar xử lý riêng).
				self:_relayout()
			end
		end)
	)
	self:_installSwipeToCollapse(titlebar)
	self:_installPinchResize()

	-- Goal / Thought ----------------------------------------------------
	local goalLabel = C.create("TextLabel", {
		Name = "Goal",
		BackgroundColor3 = palette["bg_base"],
		Text = "Chưa có mục tiêu",
		TextColor3 = palette["text_secondary"],
		Font = Enum.Font.GothamMedium,
		TextSize = 12,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Center,
		ClipsDescendants = true,
		Active = false,
		ZIndex = 11,
	}) :: TextLabel
	goalLabel:SetAttribute("bg", "bg_base")
	goalLabel:SetAttribute("fg", "text_secondary")
	goalLabel.Parent = panel
	local goalIcon = makeIcon({
		assetId = iconAsset("target"),
		fallback = "🎯",
		sizePx = 18,
		textColor = palette["text_secondary"],
	})
	goalIcon.AnchorPoint = Vector2.new(0, 0.5)
	goalIcon.Position = UDim2.new(0, 8, 0.5, 0)
	goalIcon.Parent = goalLabel
	local goalPad = Instance.new("UIPadding")
	goalPad.PaddingLeft = UDim.new(0, 30)
	goalPad.Parent = goalLabel
	self._goalLabel = goalLabel

	local thoughtLabel = C.create("TextLabel", {
		Name = "Thought",
		BackgroundColor3 = palette["bg_elevated"],
		Text = "Chờ nhiệm vụ…",
		TextColor3 = palette["text_primary"],
		Font = Enum.Font.Gotham,
		TextSize = 13,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Top,
		TextWrapped = true,
		ClipsDescendants = true,
		Active = false,
		ZIndex = 11,
	}) :: TextLabel
	thoughtLabel:SetAttribute("bg", "bg_elevated")
	thoughtLabel:SetAttribute("fg", "text_primary")
	thoughtLabel.Parent = panel
	local thoughtCorner = C.corner(8)
	thoughtCorner.Parent = thoughtLabel
	local thoughtPad = Instance.new("UIPadding")
	thoughtPad.PaddingTop = UDim.new(0, 8)
	thoughtPad.PaddingBottom = UDim.new(0, 8)
	thoughtPad.PaddingRight = UDim.new(0, 8)
	thoughtPad.PaddingLeft = UDim.new(0, 32)
	thoughtPad.Parent = thoughtLabel
	local thoughtIcon = makeIcon({
		assetId = iconAsset("thought"),
		fallback = "💭",
		sizePx = 18,
		textColor = palette["text_primary"],
	})
	thoughtIcon.Position = UDim2.fromOffset(8, 8)
	thoughtIcon.Parent = thoughtLabel
	self._thoughtLabel = thoughtLabel

	-- Plan (chips cuộn ngang) -------------------------------------------
	local planScroll = C.create("ScrollingFrame", {
		Name = "Plan",
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		CanvasSize = UDim2.fromScale(0, 0),
		AutomaticCanvasSize = Enum.AutomaticSize.X,
		ScrollingDirection = Enum.ScrollingDirection.X,
		ScrollBarThickness = 3,
		Active = true,
		ZIndex = 11,
	}) :: ScrollingFrame
	planScroll.Parent = panel
	self._planScroll = planScroll

	local planInner = C.create("Frame", {
		Name = "PlanInner",
		Size = UDim2.new(0, 0, 1, 0),
		AutomaticSize = Enum.AutomaticSize.X,
		BackgroundTransparency = 1,
		Active = false,
	}) :: Frame
	local planLayout = C.listLayout(Enum.FillDirection.Horizontal, 6)
	planLayout.Parent = planInner
	planInner.Parent = planScroll
	self._planInner = planInner

	-- Tabs ---------------------------------------------------------------
	local tabBar = C.create("Frame", {
		Name = "TabBar",
		BackgroundTransparency = 1,
		Active = false,
		ZIndex = 11,
	}) :: Frame
	tabBar.Parent = panel
	self._tabBar = tabBar

	self._tabButtons = {}
	for i, def in ipairs({
		{ name = "log", text = "Log", icon = "log", glyph = "📜" },
		{ name = "tools", text = "Tools", icon = "tools", glyph = "🧾" },
		{ name = "memory", text = "Memory", icon = "memory", glyph = "🧠" },
		{ name = "settings", text = "Cài đặt", icon = "gear", glyph = "⚙" },
	}) do
		local tab = C.create("TextButton", {
			Name = "Tab_" .. def.name,
			Position = UDim2.fromScale((i - 1) / 4, 0),
			Size = UDim2.fromScale(1 / 4, 1),
			BackgroundColor3 = palette["accent"],
			BackgroundTransparency = 1,
			Text = def.text,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextColor3 = palette["text_secondary"],
			Font = Enum.Font.GothamMedium,
			TextSize = 12,
			AutoButtonColor = false,
			BorderSizePixel = 0,
			ZIndex = 12,
		}) :: TextButton
		tab:SetAttribute("fg", "text_secondary")
		local pageName = def.name
		tab.Activated:Connect(function()
			self:_showPage(pageName)
		end)
		local tabIcon = makeIcon({
			assetId = iconAsset(def.icon),
			fallback = def.glyph,
			sizePx = 18,
			textColor = palette["text_secondary"],
		})
		tabIcon.AnchorPoint = Vector2.new(0, 0.5)
		tabIcon.Position = UDim2.new(0, 8, 0.5, 0)
		tabIcon.Parent = tab
		local tabPad = Instance.new("UIPadding")
		tabPad.PaddingLeft = UDim.new(0, 30)
		tabPad.Parent = tab
		tab.Parent = tabBar
		self._tabButtons[def.name] = tab
	end

	-- Pages --------------------------------------------------------------
	local logScroll = C.create("ScrollingFrame", {
		Name = "LogPage",
		BackgroundColor3 = palette["bg_base"],
		BorderSizePixel = 0,
		CanvasSize = UDim2.fromScale(0, 0),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		ScrollingDirection = Enum.ScrollingDirection.Y,
		ScrollBarThickness = 4,
		Active = true,
		ZIndex = 11,
	}) :: ScrollingFrame
	logScroll:SetAttribute("bg", "bg_base")
	logScroll.Parent = panel
	local logCorner = C.corner(8)
	logCorner.Parent = logScroll
	self._logScroll = logScroll

	local logList = C.create("Frame", {
		Name = "LogList",
		Size = UDim2.new(1, 0, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundTransparency = 1,
		Active = false,
	}) :: Frame
	local logLayout = C.listLayout(Enum.FillDirection.Vertical, 4)
	logLayout.Parent = logList
	local logPad = C.padding(6)
	logPad.Parent = logList
	logList.Parent = logScroll
	self._logList = logList

	local function makeTextPage(name: string): (Frame, TextLabel)
		local page = C.create("Frame", {
			Name = name .. "Page",
			BackgroundColor3 = palette["bg_base"],
			BorderSizePixel = 0,
			Visible = false,
			ZIndex = 11,
		}) :: Frame
		page:SetAttribute("bg", "bg_base")
		page.Parent = panel
		local c = C.corner(8)
		c.Parent = page
		local lbl = C.create("TextLabel", {
			Name = "Body",
			Size = UDim2.fromScale(1, 1),
			BackgroundTransparency = 1,
			Text = "",
			TextColor3 = palette["text_secondary"],
			Font = Enum.Font.Code,
			TextSize = 11,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextYAlignment = Enum.TextYAlignment.Top,
			TextWrapped = true,
			Active = false,
			ZIndex = 12,
		}) :: TextLabel
		lbl:SetAttribute("fg", "text_secondary")
		local p = C.padding(8)
		p.Parent = lbl
		lbl.Parent = page
		return page, lbl
	end

	local toolsPage, toolsLabel = makeTextPage("tools")
	local memoryPage, memoryLabel = makeTextPage("memory")
	self._toolsPage = toolsPage
	self._memoryPage = memoryPage
	self._toolsLabel = toolsLabel
	self._memoryLabel = memoryLabel

	-- Settings page: LLM + prompts (người dùng nhập ngay trong GUI) ----------
	local settingsScroll = C.create("ScrollingFrame", {
		Name = "SettingsPage",
		BackgroundColor3 = palette["bg_base"],
		BorderSizePixel = 0,
		CanvasSize = UDim2.fromScale(0, 0),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		ScrollingDirection = Enum.ScrollingDirection.Y,
		ScrollBarThickness = 4,
		Active = true,
		Visible = false,
		ZIndex = 11,
	}) :: ScrollingFrame
	settingsScroll:SetAttribute("bg", "bg_base")
	settingsScroll.Parent = panel
	local settingsCorner = C.corner(8)
	settingsCorner.Parent = settingsScroll
	self._settingsPage = settingsScroll

	local settingsInner = C.create("Frame", {
		Name = "SettingsInner",
		Size = UDim2.new(1, 0, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundTransparency = 1,
		Active = false,
	}) :: Frame
	local settingsLayout = C.listLayout(Enum.FillDirection.Vertical, 8)
	settingsLayout.Parent = settingsInner
	local settingsPad = C.padding(10)
	settingsPad.Parent = settingsInner
	settingsInner.Parent = settingsScroll

	local function settingsLabel(text: string, iconKey: string, glyph: string, order: number)
		local row = C.create("Frame", {
			Name = "SettingsLabel",
			Size = UDim2.new(1, 0, 0, 20),
			BackgroundTransparency = 1,
			Active = false,
			LayoutOrder = order,
		}) :: Frame
		local icon = makeIcon({
			assetId = iconAsset(iconKey),
			fallback = glyph,
			sizePx = 16,
			textColor = palette["text_primary"],
		})
		icon.AnchorPoint = Vector2.new(0, 0.5)
		icon.Position = UDim2.new(0, 0, 0.5, 0)
		icon.Parent = row
		local lbl = C.label(palette, {
			text = text,
			height = 20,
			font = Enum.Font.GothamBold,
			textSize = 12,
			colorKey = "text_primary",
			parent = row,
		})
		lbl.Position = UDim2.fromOffset(22, 0)
		lbl.Size = UDim2.new(1, -22, 0, 20)
		row.Parent = settingsInner
	end
	local function settingsBox(placeholder: string, order: number, height: number, multiline: boolean): TextBox
		local box = C.textBox(palette, {
			placeholder = placeholder,
			height = height,
			order = order,
			parent = settingsInner,
		})
		if multiline then
			-- Thuộc tính này có ở TextBox chuẩn; pcall để an toàn đa bản build.
			pcall(function()
				box.TextWrapped = true
			end)
			pcall(function()
				box.TextYAlignment = Enum.TextYAlignment.Top
			end)
		end
		return box
	end

	settingsLabel("Base URL (OpenAI-compatible)", "link", "🔗", 1)
	self._setBaseUrl = settingsBox("https://api.openai.com/v1", 2, 44, false)
	settingsLabel("Model", "model", "🧩", 3)
	self._setModel = settingsBox("gpt-4o-mini", 4, 44, false)
	settingsLabel("API Key (lưu local, không log)", "key", "🔑", 5)
	self._setApiKey = settingsBox("sk-...", 6, 44, false)
	settingsLabel("System Prompt", "prompt", "🧾", 7)
	self._setSystemPrompt = settingsBox("System prompt của agent...", 8, 130, true)
	settingsLabel("AGENTS.md (project instructions)", "agents", "📋", 9)
	self._setAgentsMd = settingsBox("# AGENTS.md...", 10, 130, true)
	self._setStatus = C.label(palette, {
		name = "SettingsStatus",
		text = "Đang dùng mặc định — điền rồi bấm Lưu.",
		height = 0,
		autoHeight = true,
		wrapped = true,
		textSize = 11,
		colorKey = "text_muted",
		order = 11,
		parent = settingsInner,
	})
	C.button(palette, {
		name = "SaveSettings",
		text = "Lưu & áp dụng ngay",
		iconAssetId = iconAsset("save"),
		iconFallback = "💾",
		bgKey = "accent",
		fgKey = "text_primary",
		height = 44,
		order = 12,
		parent = settingsInner,
		onClick = function()
			self:_saveSettingsFromGui()
		end,
	})
	C.button(palette, {
		name = "ResetSettings",
		text = "Đặt lại mặc định",
		iconAssetId = iconAsset("reset"),
		iconFallback = "↺",
		bgKey = "bg_elevated",
		fgKey = "text_secondary",
		height = 44,
		order = 13,
		parent = settingsInner,
		onClick = function()
			self:_resetSettingsFromGui()
		end,
	})

	panel.Parent = gui
	self:_showPage("log")

	-- Input row ----------------------------------------------------------
	local inputRow = C.create("Frame", {
		Name = "InputRow",
		BackgroundTransparency = 1,
		Active = false,
		ZIndex = 11,
	}) :: Frame
	inputRow.Parent = panel
	self._inputRow = inputRow

	local inputBox = C.textBox(palette, {
		name = "GoalInput",
		placeholder = "Nhập nhiệm vụ...",
		height = 44,
		onSubmit = function(text: string)
			self:_submit(text)
		end,
	})
	inputBox.Position = UDim2.fromOffset(10, 5)
	inputBox.Size = UDim2.new(1, -104, 0, 44)
	inputBox.Parent = inputRow
	self._inputBox = inputBox

	local sendBtn = C.button(palette, {
		name = "SendButton",
		text = "Send",
		iconAssetId = iconAsset("send"),
		iconFallback = "➤",
		bgKey = "accent",
		fgKey = "text_primary",
		height = 44,
		onClick = function()
			self:_submit(inputBox.Text)
		end,
	})
	sendBtn.Size = UDim2.fromOffset(84, 44)
	sendBtn.AnchorPoint = Vector2.new(1, 0)
	sendBtn.Position = UDim2.new(1, -10, 0, 5)
	sendBtn.Parent = inputRow
	self._sendBtn = sendBtn

	-- Theo dõi camera để relayout + né bàn phím ảo ----------------------
	self:_bindCamera()

	-- Phím tắt mở HUD: RightControl (kiểm tra gameProcessed) ------------
	table.insert(
		self._conns,
		UserInputService.InputBegan:Connect(function(input: InputObject, gameProcessed: boolean)
			if gameProcessed then
				return
			end
			if input.KeyCode == Enum.KeyCode.RightControl then
				self:setExpanded(not self._expanded)
			end
		end)
	)

	-- Nhịp pulse cho pill khi thinking/acting ---------------------------
	task.spawn(function()
		while self._alive do
			if self._state == "thinking" or self._state == "acting" then
				TweenService:Create(self._pillRing, self._theme.motion.normal, { Transparency = 0.85 }):Play()
				task.wait(0.5)
				if not self._alive then
					break
				end
				TweenService:Create(self._pillRing, self._theme.motion.normal, { Transparency = 0.1 }):Play()
				task.wait(0.5)
			else
				task.wait(0.25)
			end
		end
	end)

	task.defer(function()
		if self._alive then
			self:_relayout()
		end
	end)

	return self
end

function Hud:_bindCamera()
	task.spawn(function()
		local camera = workspace.CurrentCamera
		while self._alive and not camera do
			task.wait(0.25)
			camera = workspace.CurrentCamera
		end
		if not self._alive or not camera then
			return
		end
		self._camera = camera
		table.insert(
			self._conns,
			camera:GetPropertyChangedSignal("ViewportSize"):Connect(function()
				self._kbShift = 0
				self:_relayout()
			end)
		)
		table.insert(
			self._conns,
			UserInputService.TextBoxFocused:Connect(function(box: TextBox)
				if not box:IsDescendantOf(self._gui) then
					return
				end
				task.defer(function()
					if not self._alive then
						return
					end
					local bottom = box.AbsolutePosition.Y + box.AbsoluteSize.Y
					local vh = camera.ViewportSize.Y
					if bottom <= vh - 8 then
						return
					end
					local shift = math.min(math.floor(bottom - (vh - 8)), math.floor(vh * 0.4))
					if self._mode == "floating" then
						local pos = self._panel.Position
						if not self._preKbY then
							self._preKbY = pos.Y.Offset
						end
						self._panel.Position =
							UDim2.fromOffset(pos.X.Offset, math.max((self._preKbY :: number) - shift, 0))
						self:_syncShadow()
					else
						self._kbShift = shift
						self:_relayout()
					end
				end)
			end)
		)
		table.insert(
			self._conns,
			UserInputService.TextBoxFocusReleased:Connect(function(box: TextBox)
				if not box:IsDescendantOf(self._gui) then
					return
				end
				if self._kbShift ~= 0 then
					self._kbShift = 0
					self:_relayout()
				end
				if self._preKbY ~= nil then
					local pos = self._panel.Position
					self._panel.Position = UDim2.fromOffset(pos.X.Offset, self._preKbY :: number)
					self._preKbY = nil
					self:_syncShadow()
				end
			end)
		)
		self:_relayout()
	end)
end

function Hud:_installSwipeToCollapse(handle: GuiObject)
	local downAt = 0
	local downY = 0
	local lastTapAt = 0
	table.insert(
		self._conns,
		handle.InputBegan:Connect(function(input: InputObject, gameProcessed: boolean)
			if gameProcessed then
				return
			end
			if input.UserInputType == Enum.UserInputType.Touch then
				downAt = os.clock()
				downY = input.Position.Y
				local now = os.clock()
				if now - lastTapAt < 0.35 and self._mode == "sheet" then
					self._sheetFullscreen = not self._sheetFullscreen
					self:_relayout()
				end
				lastTapAt = now
			end
		end)
	)
	table.insert(
		self._conns,
		UserInputService.InputEnded:Connect(function(input: InputObject)
			if input.UserInputType == Enum.UserInputType.Touch and downAt > 0 then
				local dy = input.Position.Y - downY
				local dt = os.clock() - downAt
				downAt = 0
				if self._mode == "sheet" and dt < 0.6 then
					if dy > 80 then
						self:setExpanded(false)
					elseif dy < -80 then
						self._sheetFullscreen = not self._sheetFullscreen
						self:_relayout()
						self:toast(
							if self._sheetFullscreen then "⛶ Sheet toàn màn hình" else "⛶ Sheet thu nhỏ",
							"info"
						)
					end
				end
			end
		end)
	)
end

--- Lưu layout (kích thước panel do pinch + vị trí pill) qua callback của app.
--- Có throttle 0.4s vì được gọi liên tục trong lúc kéo pill.
function Hud:_persistLayout(force: boolean?)
	if not self._onPersistLayout then
		return
	end
	local now = os.clock()
	if not force and now - self._lastPersistAt < 0.4 then
		return
	end
	self._lastPersistAt = now
	local layout: { [string]: any } = {
		panelW = self._customW,
		panelH = self._customH,
	}
	if self._pill then
		local pp = self._pill.Position
		if pp.X.Scale == 0 and pp.Y.Scale == 0 then
			layout["pillX"] = pp.X.Offset
			layout["pillY"] = pp.Y.Offset
		end
	end
	pcall(self._onPersistLayout, layout)
end

--- Pinch-to-resize bằng hai ngón trên panel (spec §8.2):
--- floating đổi kích thước panel theo tỉ lệ pinch (có lưu lại),
--- sheet pinch ra/vào để bật/tắt fullscreen.
function Hud:_installPinchResize()
	local touches: { [InputObject]: Vector2 } = {}
	local pinchActive = false
	local startDist = 0
	local startW = 0
	local startH = 0

	local function firstTwo(): (Vector2?, Vector2?)
		local a: Vector2? = nil
		for _, pos in pairs(touches) do
			if a == nil then
				a = pos
			else
				return a, pos
			end
		end
		return a, nil
	end

	local function activeCount(): number
		local n = 0
		for _ in touches do
			n += 1
		end
		return n
	end

	table.insert(
		self._conns,
		self._panel.InputBegan:Connect(function(input: InputObject, _gameProcessed: boolean)
			if input.UserInputType ~= Enum.UserInputType.Touch then
				return
			end
			touches[input] = Vector2.new(input.Position.X, input.Position.Y)
			if activeCount() == 2 then
				local a, b = firstTwo()
				if a and b then
					startDist = (a - b).Magnitude
					startW = self._customW or self._panelW or 460
					startH = self._customH or self._panelH or 400
					pinchActive = startDist > 0
				end
			end
		end)
	)
	table.insert(
		self._conns,
		UserInputService.InputChanged:Connect(function(input: InputObject)
			if touches[input] == nil then
				return
			end
			touches[input] = Vector2.new(input.Position.X, input.Position.Y)
			if not pinchActive or activeCount() < 2 then
				return
			end
			local a, b = firstTwo()
			if not a or not b then
				return
			end
			local ratio = (a - b).Magnitude / startDist
			if self._mode == "floating" then
				self._customW = math.clamp(startW * ratio, 320, 900)
				self._customH = math.clamp(startH * ratio, 280, 760)
				self:_relayout()
			elseif self._mode == "sheet" then
				local wantFullscreen = ratio > 1.15
				if wantFullscreen ~= self._sheetFullscreen then
					self._sheetFullscreen = wantFullscreen
					self:_relayout()
				end
			end
		end)
	)
	table.insert(
		self._conns,
		UserInputService.InputEnded:Connect(function(input: InputObject)
			if touches[input] ~= nil then
				touches[input] = nil
			end
			if pinchActive and activeCount() < 2 then
				pinchActive = false
				self:_persistLayout(true)
			end
		end)
	)
end

function Hud:_clampPanelToScreen()
	local camera = self._camera
	if not camera then
		return
	end
	local vp = camera.ViewportSize
	local pw = math.max(self._panelW or 460, 80)
	local pos = self._panel.Position
	-- Ngang: chừa lại dải 90px để còn thấy/grap được panel ở hai mép.
	-- Dọc: titlebar (44px) luôn ở trong màn hình để kéo lại được.
	local x = math.clamp(pos.X.Offset, -pw + 90, vp.X - 90)
	local y = math.clamp(pos.Y.Offset, 0, math.max(vp.Y - 44, 0))
	self._panel.Position = UDim2.fromOffset(x, y)
end

--- Đồng bộ lớp bóng đổ theo panel (chỉ desktop dạng floating).
function Hud:_syncShadow()
	if not self._panelShadow then
		return
	end
	local floating = self._mode == "floating"
	self._panelShadow.Visible = self._panel.Visible and floating
	if not floating then
		return
	end
	local p = self._panel.Position
	self._panelShadow.AnchorPoint = self._panel.AnchorPoint
	self._panelShadow.Size = self._panel.Size
	self._panelShadow.Position = UDim2.new(p.X.Scale, p.X.Offset, p.Y.Scale, p.Y.Offset + 12)
end

--- Giảm chuyển động trên mobile (sheet/dock): dùng tween nhanh thay vì thường.
function Hud:_motionFor(normalInfo: TweenInfo): TweenInfo
	if self._mode == "floating" then
		return normalInfo
	end
	return self._theme.motion.fast
end

function Hud:_relayout()
	if not self._alive or not self._camera then
		return
	end
	local vp = self._camera.ViewportSize
	local w = vp.X
	local h = vp.Y
	if w <= 0 or h <= 0 then
		return
	end
	self._mode = modeFor(w, h)
	local margin = 12
	local pw: number
	local ph: number

	if self._mode == "sheet" then
		pw = w
		ph = math.floor(h * (if self._sheetFullscreen then 0.96 else 0.82))
		self._panel.AnchorPoint = Vector2.new(0, 1)
		self._panel.Size = UDim2.new(0, pw, 0, ph)
		self._panel.Position = UDim2.new(0, 0, 1, -self._kbShift)
	elseif self._mode == "dock" then
		pw = math.floor(w * 0.5)
		ph = h
		self._panel.AnchorPoint = Vector2.new(1, 0)
		self._panel.Size = UDim2.new(0, pw, 1, 0)
		self._panel.Position = UDim2.new(1, 0, 0, -self._kbShift)
	else
		pw = self._customW or math.min(math.max(w * 0.55, 420), 640)
		pw = math.min(pw, math.max(w - margin * 2, 280))
		ph = self._customH or math.min(math.max(h * 0.7, 440), 600)
		ph = math.min(ph, math.max(h - margin * 2, 240))
		self._panel.AnchorPoint = Vector2.new(0, 0)
		self._panel.Size = UDim2.fromOffset(pw, ph)
		if self._firstLayout then
			self._panel.Position = UDim2.fromOffset(math.floor((w - pw) / 2), math.floor((h - ph) / 2))
			self._firstLayout = false
		else
			self:_clampPanelToScreen()
		end
	end

	-- Pill chưa từng bị kéo (Position theo scale): ở chế độ cảm ứng
	-- chừa thêm đệm đáy để pill không đè home-indicator.
	if self._pill and self._pill.Position.X.Scale == 1 then
		local bottomMargin = if self._mode == "floating" then -16 else -30
		self._pill.Position = UDim2.new(1, -16, 1, bottomMargin)
	end
	-- Pill đã kéo hoặc được khôi phục (Position theo offset): kẹp lại
	-- trong màn hình mỗi khi đổi kích thước/xoay máy.
	if self._pill and self._pill.Position.X.Scale == 0 then
		local pp = self._pill.Position
		local cx = math.clamp(pp.X.Offset, 44, w + 44)
		local cy = math.clamp(pp.Y.Offset, 44, h + 44)
		if cx ~= pp.X.Offset or cy ~= pp.Y.Offset then
			self._pill.Position = UDim2.fromOffset(cx, cy)
		end
	end

	self._panelW = pw
	self._panelH = ph
	self:_layoutSections(pw, ph)
	self:_syncShadow()
end

function Hud:_layoutSections(pw: number, ph: number)
	local pad = 10
	local contentW = math.max(pw - pad * 2, 120)
	local titleH = 44

	self._titlebar.Position = UDim2.fromOffset(0, 0)
	self._titlebar.Size = UDim2.new(1, 0, 0, titleH)

	self._goalLabel.Position = UDim2.fromOffset(pad, titleH)
	self._goalLabel.Size = UDim2.new(0, contentW, 0, 26)

	self._thoughtLabel.Position = UDim2.fromOffset(pad, titleH + 28)
	self._thoughtLabel.Size = UDim2.new(0, contentW, 0, 52)

	self._planScroll.Position = UDim2.fromOffset(pad, titleH + 82)
	self._planScroll.Size = UDim2.new(0, contentW, 0, 30)

	self._tabBar.Position = UDim2.fromOffset(pad, titleH + 114)
	self._tabBar.Size = UDim2.new(0, contentW, 0, 44)

	local pagesY = titleH + 160
	-- Sheet ở đáy màn hình chừa thêm đệm cho home-indicator/viền máy.
	local inputH = if self._mode == "sheet" then 68 else 54
	local pagesH = math.max(ph - pagesY - inputH, 80)

	self._logScroll.Position = UDim2.fromOffset(pad, pagesY)
	self._logScroll.Size = UDim2.new(0, contentW, 0, pagesH)
	self._toolsPage.Position = UDim2.fromOffset(pad, pagesY)
	self._toolsPage.Size = UDim2.new(0, contentW, 0, pagesH)
	self._memoryPage.Position = UDim2.fromOffset(pad, pagesY)
	self._memoryPage.Size = UDim2.new(0, contentW, 0, pagesH)
	self._settingsPage.Position = UDim2.fromOffset(pad, pagesY)
	self._settingsPage.Size = UDim2.new(0, contentW, 0, pagesH)

	-- Thanh cuộn dày hơn khi cảm ứng để vuốt dễ trúng.
	local isTouchMode = self._mode ~= "floating"
	self._logScroll.ScrollBarThickness = if isTouchMode then 8 else 4
	self._planScroll.ScrollBarThickness = if isTouchMode then 6 else 3

	self._inputRow.AnchorPoint = Vector2.new(0, 1)
	self._inputRow.Position = UDim2.new(0, 0, 1, 0)
	self._inputRow.Size = UDim2.new(1, 0, 0, inputH)
end

function Hud:_showPage(name: string)
	self._page = name
	self._logScroll.Visible = name == "log"
	self._toolsPage.Visible = name == "tools"
	self._memoryPage.Visible = name == "memory"
	self._settingsPage.Visible = name == "settings"
	local palette = self._theme.current()
	for key, btn in pairs(self._tabButtons) do
		if key == name then
			btn.BackgroundColor3 = palette["accent"]
			btn.BackgroundTransparency = 0.25
			btn.TextColor3 = palette["text_inverse"]
		else
			btn.BackgroundColor3 = palette["accent"]
			btn.BackgroundTransparency = 1
			btn.TextColor3 = palette["text_secondary"]
		end
	end
	if name == "log" then
		task.defer(function()
			if self._alive then
				self._logScroll.CanvasPosition = Vector2.new(0, 1e9)
			end
		end)
	end
end

function Hud:_submit(rawText: string)
	local text = rawText:gsub("^%s+", ""):gsub("%s+$", "")
	if text == "" then
		return
	end
	self._inputBox.Text = ""
	if self._prompting then
		self._prompting = false
		self._promptEvent:Fire(text)
		return
	end
	if self._onGoal then
		self._onGoal(text)
	end
end

function Hud:_refreshDynamicColors()
	self:setState(self._state)
	self:_showPage(self._page)
	local palette = self._theme.current()
	if self._panelGradient then
		self._panelGradient.Color = ColorSequence.new({
			ColorSequenceKeypoint.new(0, palette["bg_elevated"]),
			ColorSequenceKeypoint.new(1, palette["bg_base"]),
		})
	end
	if self._titleGradient then
		self._titleGradient.Color = ColorSequence.new({
			ColorSequenceKeypoint.new(0, palette["bg_elevated"]),
			ColorSequenceKeypoint.new(1, palette["bg_surface"]),
		})
	end
	if self._pill then
		local pillGradient = self._pill:FindFirstChild("PillGradient")
		if pillGradient and pillGradient:IsA("UIGradient") then
			(pillGradient :: UIGradient).Color = ColorSequence.new({
				ColorSequenceKeypoint.new(0, palette["bg_elevated"]),
				ColorSequenceKeypoint.new(1, palette["bg_base"]),
			})
		end
	end
end

function Hud:_toggleContextMenu()
	if self._ctxMenu and self._ctxMenu.Visible then
		self:_hideContextMenu()
		return
	end
	local C = self._components
	local palette = self._theme.current()
	local gui = self._gui

	if not self._ctxBackdrop then
		local backdrop = C.create("TextButton", {
			Name = "ContextBackdrop",
			Size = UDim2.fromScale(1, 1),
			BackgroundTransparency = 1,
			Text = "",
			AutoButtonColor = false,
			ZIndex = 90,
		}) :: TextButton
		backdrop.Activated:Connect(function()
			self:_hideContextMenu()
		end)
		backdrop.Parent = gui
		self._ctxBackdrop = backdrop
	end

	if not self._ctxMenu then
		local menu = C.create("Frame", {
			Name = "ContextMenu",
			Size = UDim2.fromOffset(200, 104),
			BackgroundColor3 = palette["bg_elevated"],
			BorderSizePixel = 0,
			ZIndex = 91,
		}) :: Frame
		menu:SetAttribute("bg", "bg_elevated")
		local mc = C.corner(16)
		mc.Parent = menu
		local ms = C.stroke(palette["border_subtle"], 1, "border_subtle")
		ms.Parent = menu
		local layout = C.listLayout(Enum.FillDirection.Vertical, 6)
		layout.Parent = menu
		local mp = C.padding(6)
		mp.Parent = menu
		local mGuard = C.sizeConstraint(Vector2.new(180, 96), Vector2.new(220, 140))
		mGuard.Parent = menu

		C.button(palette, {
			name = "CtxTheme",
			text = "Đổi theme",
			iconAssetId = iconAsset("theme"),
			iconFallback = "🔀",
			bgKey = "bg_surface",
			fgKey = "text_primary",
			height = 44,
			order = 1,
			onClick = function()
				local name = self._theme.toggle()
				self._theme.apply(gui)
				self:_refreshDynamicColors()
				self:toast("Theme: " .. name, "info")
				self:_hideContextMenu()
			end,
		}).Parent = menu
		C.button(palette, {
			name = "CtxOpen",
			text = "Mở RoAgent",
			iconAssetId = iconAsset("robot"),
			iconFallback = "🤖",
			bgKey = "accent",
			fgKey = "text_primary",
			height = 44,
			order = 2,
			onClick = function()
				self:_hideContextMenu()
				self:setExpanded(true)
			end,
		}).Parent = menu
		menu.Parent = gui
		self._ctxMenu = menu
	end

	local pillPos = Vector2.new(self._pill.AbsolutePosition.X, self._pill.AbsolutePosition.Y)
	local menuW = 200
	local menuH = 104
	local x = math.max(pillPos.X + 44 - menuW, 8)
	local y = math.max(pillPos.Y - menuH - 8, 8)
	self._ctxMenu.Position = UDim2.fromOffset(x, y)
	self._ctxMenu.Visible = true
	self._ctxBackdrop.Visible = true
end

function Hud:_hideContextMenu()
	if self._ctxMenu then
		self._ctxMenu.Visible = false
	end
	if self._ctxBackdrop then
		self._ctxBackdrop.Visible = false
	end
end

--=====================================================================
-- Public API
--=====================================================================

--- Mở/đóng panel. Đây là nơi duy nhất đổi trạng thái hiển thị.
function Hud:setExpanded(value: boolean)
	if self._expanded == value then
		return
	end
	self._expanded = value
	self._animToken += 1
	local token = self._animToken

	if value then
		self:_hideContextMenu()
		self._panel.Visible = true
		self:_syncShadow()
		self._pill.Visible = false
		self._panelScale.Scale = 0.94
		TweenService:Create(self._panelScale, self:_motionFor(self._theme.motion.normal), { Scale = 1 }):Play()
	else
		if self._prompting then
			self._prompting = false
			self._promptEvent:Fire("")
		end
		TweenService:Create(self._panelScale, self._theme.motion.dismiss, { Scale = 0.94 }):Play()
		local dismissTime = self._theme.motion.dismiss.Time
		task.delay(dismissTime, function()
			if self._alive and self._animToken == token and not self._expanded then
				self._panel.Visible = false
				if self._panelShadow then
					self._panelShadow.Visible = false
				end
				self._pill.Visible = true
			end
		end)
	end
end

function Hud:expand()
	self:setExpanded(true)
end

function Hud:collapse()
	self:setExpanded(false)
end

function Hud:isExpanded(): boolean
	return self._expanded
end

--- Đổi trạng thái agent: idle | thinking | acting | success | error | waiting.
function Hud:setState(name: string)
	local state = if STATE_NAMES[name] then name else "idle"
	self._state = state
	if not self._alive or not self._pillDot then
		return
	end
	local palette = self._theme.current()
	local color = palette["state_" .. state] or palette["state_idle"]
	self._pillDot.BackgroundColor3 = color
	self._pillRing.Color = color
	local label = state:sub(1, 1):upper() .. state:sub(2)
	self._stateLabel.Text = "● " .. label
	self._stateLabel.TextColor3 = color
end

function Hud:setGoal(text: string)
	local display = if text == "" then "Chưa có mục tiêu" else text
	self._goalLabel.Text = display
end

function Hud:setThought(text: string)
	self._thoughtLabel.Text = text
end

--- steps: mảng string hoặc { {text=..., state=...} } (state: done|active|failed|todo).
function Hud:setPlan(steps: any)
	local C = self._components
	local palette = self._theme.current()
	C.clearChildren(self._planInner)
	if typeof(steps) ~= "table" then
		return
	end
	for i, step in ipairs(steps :: { any }) do
		local text = ""
		local state = "todo"
		if typeof(step) == "string" then
			text = step :: string
		elseif typeof(step) == "table" then
			local t = step :: { [string]: any }
			text = tostring(t["text"] or t["label"] or "")
			state = tostring(t["state"] or "todo")
		end
		local prefix = "○ "
		local colorKey = "text_muted"
		local textColor = palette["text_secondary"]
		if state == "done" then
			prefix = "✓ "
			colorKey = "success"
			textColor = palette["text_primary"]
		elseif state == "active" or state == "current" then
			prefix = "▸ "
			colorKey = "accent"
			textColor = palette["text_primary"]
		elseif state == "failed" or state == "error" then
			prefix = "✗ "
			colorKey = "error"
			textColor = palette["error"]
		end
		local chip = C.create("TextLabel", {
			Name = "PlanChip",
			Size = UDim2.new(0, 0, 0, 26),
			AutomaticSize = Enum.AutomaticSize.X,
			BackgroundColor3 = palette[colorKey],
			BackgroundTransparency = 0.82,
			Text = prefix .. text,
			TextColor3 = textColor,
			Font = Enum.Font.GothamMedium,
			TextSize = 11,
			TextXAlignment = Enum.TextXAlignment.Left,
			LayoutOrder = i,
			ClipsDescendants = true,
			Active = false,
		}) :: TextLabel
		local chCorner = C.corner(13)
		chCorner.Parent = chip
		local chPad = Instance.new("UIPadding")
		chPad.PaddingLeft = UDim.new(0, 8)
		chPad.PaddingRight = UDim.new(0, 8)
		chPad.Parent = chip
		chip.Parent = self._planInner
	end
end

function Hud:_isAtBottom(): boolean
	local scroll = self._logScroll
	if not scroll then
		return true
	end
	local windowY = scroll.AbsoluteWindowSize.Y
	local maxY = scroll.CanvasSize.Y.Offset
	return scroll.CanvasPosition.Y + windowY >= maxY - 12
end

--- Thêm dòng log. kind: info|ok|err|tool|thought|debug. detail (tuỳ chọn)
--- hiện khi bấm vào dòng; kind="err" thì mở sẵn detail.
function Hud:log(kind: string, message: string, detail: string?)
	if not self._alive then
		return
	end
	local C = self._components
	local palette = self._theme.current()
	local colorKey = LOG_COLORS[kind] or "text_secondary"
	local icon = LOG_ICONS[kind] or "•"
	local time = os.date("%H:%M:%S") or ""
	local atBottom = self:_isAtBottom()

	self._logSeq += 1
	local row = C.create("Frame", {
		Name = "LogRow",
		Size = UDim2.new(1, 0, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundTransparency = 1,
		Active = false,
		LayoutOrder = self._logSeq,
	}) :: Frame
	local rowLayout = C.listLayout(Enum.FillDirection.Vertical, 2)
	rowLayout.Parent = row

	local header = C.create("TextButton", {
		Name = "Header",
		Size = UDim2.new(1, 0, 0, 44),
		BackgroundTransparency = 1,
		Text = string.format("[%s] %s", time, message),
		TextColor3 = palette[colorKey] or palette["text_secondary"],
		Font = Enum.Font.GothamMedium,
		TextSize = 11,
		TextXAlignment = Enum.TextXAlignment.Left,
		AutoButtonColor = false,
		ClipsDescendants = true,
		LayoutOrder = 1,
		BorderSizePixel = 0,
	}) :: TextButton
	header.Parent = row

	local headerIcon = makeIcon({
		assetId = iconAsset(LOG_ICON_KEY[kind] or "info"),
		fallback = icon,
		sizePx = 18,
		textColor = palette[colorKey] or palette["text_secondary"],
	})
	headerIcon.AnchorPoint = Vector2.new(0, 0.5)
	headerIcon.Position = UDim2.new(0, 8, 0.5, 0)
	headerIcon.Parent = header
	local headerPad = Instance.new("UIPadding")
	headerPad.PaddingLeft = UDim.new(0, 30)
	headerPad.Parent = header

	local hasDetail = detail ~= nil and detail ~= ""
	local detailLabel = C.create("TextLabel", {
		Name = "Detail",
		Size = UDim2.new(1, 0, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundTransparency = 1,
		Text = detail or "",
		TextColor3 = palette["text_secondary"],
		Font = Enum.Font.Code,
		TextSize = 11,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Top,
		TextWrapped = true,
		Visible = hasDetail and kind == "err",
		LayoutOrder = 2,
		Active = false,
	}) :: TextLabel
	detailLabel.Parent = row

	if hasDetail then
		header.Activated:Connect(function()
			detailLabel.Visible = not detailLabel.Visible
		end)
	end

	row.Parent = self._logList
	table.insert(self._logRows, row)
	if #self._logRows > MAX_LOG_ROWS then
		local oldest = table.remove(self._logRows, 1)
		if oldest then
			oldest:Destroy()
		end
	end

	if atBottom then
		task.defer(function()
			if self._alive then
				self._logScroll.CanvasPosition = Vector2.new(0, 1e9)
			end
		end)
	end
end

function Hud:_dismissToast(frame: Frame)
	if frame.Parent == nil then
		return
	end
	local idx = table.find(self._toasts, frame)
	if idx then
		table.remove(self._toasts, idx)
	end
	self:_relayoutToasts()
	local pos = frame.Position
	TweenService:Create(frame, self._theme.motion.dismiss, {
		Position = UDim2.new(pos.X.Scale, pos.X.Offset + 320, pos.Y.Scale, pos.Y.Offset),
	}):Play()
	task.delay(0.16, function()
		frame:Destroy()
	end)
end

function Hud:_relayoutToasts()
	for i, frame in ipairs(self._toasts) do
		frame.Position = UDim2.new(1, -12, 0, 12 + (i - 1) * 52)
	end
end

--- Toast tạm thời (tối đa 2, tự biến mất sau 3s, bấm vào để tắt).
function Hud:toast(message: string, kind: string?)
	if not self._alive then
		return
	end
	local C = self._components
	local palette = self._theme.current()
	local colorKey = "info"
	if kind == "success" or kind == "ok" then
		colorKey = "success"
	elseif kind == "error" or kind == "err" then
		colorKey = "error"
	elseif kind == "warning" then
		colorKey = "warning"
	end

	local frame = C.create("TextButton", {
		Name = "Toast",
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, 308, 0, 12),
		Size = UDim2.fromOffset(280, 44),
		BackgroundColor3 = palette[colorKey],
		Text = message,
		TextColor3 = palette["text_inverse"],
		Font = Enum.Font.GothamMedium,
		TextSize = 12,
		TextWrapped = true,
		AutoButtonColor = false,
		BorderSizePixel = 0,
		ZIndex = 200,
	}) :: TextButton
	local fc = C.corner(14)
	fc.Parent = frame
	local toastStroke = C.stroke(palette["border_subtle"], 1, "border_subtle")
	toastStroke.Parent = frame
	frame.Parent = self._gui
	table.insert(self._toasts, frame)
	self:_relayoutToasts()

	local targetX = -12
	local current = frame.Position
	TweenService:Create(frame, self:_motionFor(self._theme.motion.normal), {
		Position = UDim2.new(1, targetX, current.Y.Scale, current.Y.Offset),
	}):Play()

	frame.Activated:Connect(function()
		self:_dismissToast(frame)
	end)
	task.delay(3, function()
		if self._alive then
			self:_dismissToast(frame)
		end
	end)

	while #self._toasts > MAX_TOASTS do
		local oldest = self._toasts[1]
		self:_dismissToast(oldest)
	end
end

--- Hỏi người dùng qua ô input của HUD, chặn tới khi gửi (hoặc đóng HUD -> "").
function Hud:promptUser(question: string): string
	self:setExpanded(true)
	self._prompting = true
	self._inputBox.PlaceholderText = question
	task.defer(function()
		if self._alive then
			self._inputBox:CaptureFocus()
		end
	end)
	local answer = self._promptEvent.Event:Wait()
	self._prompting = false
	self._inputBox.PlaceholderText = "Nhập nhiệm vụ..."
	if typeof(answer) == "string" then
		return answer :: string
	end
	return ""
end

--- Điền giá trị vào các ô Settings (app gọi sau khi nạp settings đã lưu).
--- values: { baseUrl?, model?, apiKey?, systemPrompt?, agentsMd?, statusText? }
function Hud:setSettingsValues(values: any)
	if typeof(values) ~= "table" or not self._setBaseUrl then
		return
	end
	local t = values :: { [string]: any }
	local function put(box: TextBox, v: any)
		if typeof(v) == "string" then
			box.Text = v :: string
		end
	end
	put(self._setBaseUrl, t["baseUrl"])
	put(self._setModel, t["model"])
	put(self._setApiKey, t["apiKey"])
	put(self._setSystemPrompt, t["systemPrompt"])
	put(self._setAgentsMd, t["agentsMd"])
	if typeof(t["statusText"]) == "string" then
		self._setStatus.Text = t["statusText"] :: string
	end
end

function Hud:_collectSettings(): { [string]: any }
	return {
		baseUrl = self._setBaseUrl.Text,
		model = self._setModel.Text,
		apiKey = self._setApiKey.Text,
		systemPrompt = self._setSystemPrompt.Text,
		agentsMd = self._setAgentsMd.Text,
	}
end

function Hud:_saveSettingsFromGui()
	if not self._onSaveSettings then
		self._setStatus.Text = "Chưa cấu hình lưu trữ settings."
		self:toast("Settings chưa được nối backend lưu", "warning")
		return
	end
	local ok, saved, err = pcall(self._onSaveSettings, self:_collectSettings())
	if not ok then
		self._setStatus.Text = "Lỗi khi lưu: " .. tostring(saved)
		self:toast("Lưu settings thất bại", "error")
		return
	end
	if saved == false then
		self._setStatus.Text = "Lưu thất bại: " .. tostring(err)
		self:toast("Lưu settings thất bại: " .. tostring(err), "error")
		return
	end
	self._setStatus.Text = "Đã lưu lúc " .. (os.date("%H:%M:%S") or "") .. " — áp dụng ngay cho phiên này."
	self:toast("💾 Đã lưu settings", "success")
end

function Hud:_resetSettingsFromGui()
	if not self._onResetSettings then
		return
	end
	local ok, defaults = pcall(self._onResetSettings)
	if ok and typeof(defaults) == "table" then
		self:setSettingsValues(defaults)
		self._setStatus.Text = "Đã điền giá trị mặc định — bấm Lưu để áp dụng."
	end
end

function Hud:setTools(names: { string })
	if #names == 0 then
		self._toolsLabel.Text = "Chưa có tool nào."
		return
	end
	local lines: { string } = {}
	for _, n in ipairs(names) do
		table.insert(lines, "🔧 " .. n)
	end
	self._toolsLabel.Text = table.concat(lines, "\n")
end

function Hud:setMemorySummary(text: string)
	self._memoryLabel.Text = text
end

--- Dọn dẹp toàn bộ connection + GUI. Gọi khi unload script.
function Hud:destroy()
	self._alive = false
	self._animToken += 1
	for _, conn in ipairs(self._conns) do
		conn:Disconnect()
	end
	table.clear(self._conns)
	for _, cleanup in ipairs(self._dragCleanups) do
		cleanup()
	end
	table.clear(self._dragCleanups)
	if self._gui then
		self._gui:Destroy()
		self._gui = nil
	end
end

return Hud
