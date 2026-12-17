--!strict
-- ModuleScript: RoAgent > ui > theme
-- Design tokens (dark/light) theo spec §7.2 + hệ thống đổi theme trực tiếp
-- qua Attribute "bg"/"fg"/"stroke" trên từng element (spec §7.8).
-- Mọi GuiObject/UIStroke muốn đổi màu theo theme phải gắn attribute:
--   element:SetAttribute("bg", "bg_surface")
--   element:SetAttribute("fg", "text_primary")
--   stroke:SetAttribute("stroke", "border_subtle")

local Theme = {}

export type Palette = { [string]: Color3 }

local dark: Palette = {
	bg_base = Color3.fromRGB(18, 18, 22),
	bg_surface = Color3.fromRGB(28, 28, 34),
	bg_elevated = Color3.fromRGB(38, 38, 46),
	bg_overlay = Color3.fromRGB(8, 8, 12),
	border_subtle = Color3.fromRGB(48, 48, 58),
	border_focus = Color3.fromRGB(99, 102, 241),
	text_primary = Color3.fromRGB(237, 237, 245),
	text_secondary = Color3.fromRGB(160, 160, 178),
	text_muted = Color3.fromRGB(100, 100, 118),
	text_inverse = Color3.fromRGB(18, 18, 22),
	accent = Color3.fromRGB(99, 102, 241),
	accent_hover = Color3.fromRGB(129, 132, 245),
	accent_press = Color3.fromRGB(79, 82, 221),
	accent_subtle = Color3.fromRGB(99, 102, 241),
	success = Color3.fromRGB(34, 197, 94),
	warning = Color3.fromRGB(245, 158, 11),
	error = Color3.fromRGB(239, 68, 68),
	info = Color3.fromRGB(59, 130, 246),
	state_idle = Color3.fromRGB(100, 100, 118),
	state_thinking = Color3.fromRGB(168, 85, 247),
	state_acting = Color3.fromRGB(59, 130, 246),
	state_success = Color3.fromRGB(34, 197, 94),
	state_error = Color3.fromRGB(239, 68, 68),
	state_waiting = Color3.fromRGB(245, 158, 11),
}

local light: Palette = {
	bg_base = Color3.fromRGB(250, 250, 252),
	bg_surface = Color3.fromRGB(255, 255, 255),
	bg_elevated = Color3.fromRGB(244, 244, 248),
	bg_overlay = Color3.fromRGB(0, 0, 0),
	border_subtle = Color3.fromRGB(226, 226, 234),
	border_focus = Color3.fromRGB(99, 102, 241),
	text_primary = Color3.fromRGB(24, 24, 32),
	text_secondary = Color3.fromRGB(90, 90, 108),
	text_muted = Color3.fromRGB(140, 140, 158),
	text_inverse = Color3.fromRGB(250, 250, 252),
	accent = Color3.fromRGB(99, 102, 241),
	accent_hover = Color3.fromRGB(129, 132, 245),
	accent_press = Color3.fromRGB(79, 82, 221),
	accent_subtle = Color3.fromRGB(99, 102, 241),
	success = Color3.fromRGB(22, 163, 74),
	warning = Color3.fromRGB(217, 119, 6),
	error = Color3.fromRGB(220, 38, 38),
	info = Color3.fromRGB(37, 99, 235),
	state_idle = Color3.fromRGB(140, 140, 158),
	state_thinking = Color3.fromRGB(147, 51, 234),
	state_acting = Color3.fromRGB(37, 99, 235),
	state_success = Color3.fromRGB(22, 163, 74),
	state_error = Color3.fromRGB(220, 38, 38),
	state_waiting = Color3.fromRGB(217, 119, 6),
}

Theme.dark = dark
Theme.light = light
Theme.currentName = "dark"

Theme.text = {
	xs = { size = 11, font = Enum.Font.Gotham },
	sm = { size = 12, font = Enum.Font.Gotham },
	base = { size = 13, font = Enum.Font.Gotham },
	md = { size = 13, font = Enum.Font.GothamMedium },
	lg = { size = 15, font = Enum.Font.GothamMedium },
	xl = { size = 18, font = Enum.Font.GothamBold },
	mono = { size = 12, font = Enum.Font.Code },
}

Theme.space = { xs = 4, sm = 6, md = 10, lg = 14, xl = 20 }
Theme.radius = { sm = 4, md = 8, lg = 12, xl = 16, full = 9999 }
Theme.motion = {
	fast = TweenInfo.new(0.10, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
	normal = TweenInfo.new(0.18, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
	spring = TweenInfo.new(0.32, Enum.EasingStyle.Back, Enum.EasingDirection.Out),
	dismiss = TweenInfo.new(0.14, Enum.EasingStyle.Quad, Enum.EasingDirection.In),
}
Theme.zIndex = { base = 1, panel = 10, modal = 100, toast = 200, tooltip = 300 }

Theme.Changed = Instance.new("BindableEvent")

--- Palette đang active ("dark" | "light").
function Theme.current(): Palette
	local p = (Theme :: any)[Theme.currentName]
	if typeof(p) == "table" then
		return p :: Palette
	end
	return dark
end

--- Đổi theme. Caller chịu trách nhiệm gọi Theme.apply(root) sau khi set
--- (hoặc lắng nghe Theme.Changed).
function Theme.set(name: string)
	if typeof((Theme :: any)[name]) == "table" then
		Theme.currentName = name
		Theme.Changed:Fire(Theme.current())
	end
end

--- Đổi qua lại dark <-> light, trả tên theme mới.
function Theme.toggle(): string
	Theme.set(if Theme.currentName == "dark" then "light" else "dark")
	return Theme.currentName
end

local function applyToInstance(inst: Instance, palette: Palette)
	local bgKey = inst:GetAttribute("bg")
	if typeof(bgKey) == "string" and inst:IsA("GuiObject") then
		local c = palette[bgKey :: string]
		if c then
			(inst :: GuiObject).BackgroundColor3 = c
		end
	end
	local fgKey = inst:GetAttribute("fg")
	if typeof(fgKey) == "string" then
		local c = palette[fgKey :: string]
		if c then
			if inst:IsA("TextLabel") then
				(inst :: TextLabel).TextColor3 = c
			elseif inst:IsA("TextButton") then
				(inst :: TextButton).TextColor3 = c
			elseif inst:IsA("TextBox") then
				(inst :: TextBox).TextColor3 = c
			end
		end
	end
	if inst:IsA("TextBox") then
		local phKey = inst:GetAttribute("placeholder")
		if typeof(phKey) == "string" then
			local c = palette[phKey :: string]
			if c then
				(inst :: TextBox).PlaceholderColor3 = c
			end
		end
	end
	if inst:IsA("UIStroke") then
		local strokeKey = inst:GetAttribute("stroke")
		if typeof(strokeKey) == "string" then
			local c = palette[strokeKey :: string]
			if c then
				(inst :: UIStroke).Color = c
			end
		end
	end
end

--- Áp palette hiện tại lên root và toàn bộ descendants dựa trên attribute.
function Theme.apply(root: Instance)
	local palette = Theme.current()
	applyToInstance(root, palette)
	for _, d in ipairs(root:GetDescendants()) do
		applyToInstance(d, palette)
	end
end

return Theme
