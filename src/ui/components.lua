--!strict
-- ModuleScript: RoAgent > ui > components
-- Builder dùng cho mọi GUI trong RoAgent. Quy tắc bắt buộc (skill Luau):
--   * Parent được đặt CUỐI CÙNG sau khi set hết property/children,
--     tránh render khung trống và layout pass thừa.
--   * Font luôn là Enum.Font, button dùng Activated, touch target >= 44px.

local UserInputService = game:GetService("UserInputService")

local Components = {}

--- Tạo Instance hàng loạt: set property -> set children -> Parent cuối.
function Components.create(className: string, props: { [string]: any }?, children: { Instance }?): any
	local inst = Instance.new(className)
	local parent: Instance? = nil
	if props then
		for key, value in props do
			if key == "Parent" then
				parent = value :: Instance
			else
				(inst :: any)[key] = value
			end
		end
	end
	if children then
		for _, child in children do
			child.Parent = inst
		end
	end
	if parent then
		inst.Parent = parent
	end
	return inst
end

--- Xoá toàn bộ children của một Instance (dùng khi rebuild plan/log).
function Components.clearChildren(inst: Instance)
	for _, child in ipairs(inst:GetChildren()) do
		child:Destroy()
	end
end

function Components.corner(radiusPx: number): UICorner
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, radiusPx)
	return c
end

--- UIStroke; nếu truyền attr (vd "border_subtle") thì gắn attribute để
--- Theme.apply đổi màu theo theme.
function Components.stroke(color: Color3, thickness: number, attr: string?): UIStroke
	local s = Instance.new("UIStroke")
	s.Color = color
	s.Thickness = thickness
	s.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	if attr then
		s:SetAttribute("stroke", attr)
	end
	return s
end

function Components.padding(px: number): UIPadding
	local p = Instance.new("UIPadding")
	p.PaddingTop = UDim.new(0, px)
	p.PaddingBottom = UDim.new(0, px)
	p.PaddingLeft = UDim.new(0, px)
	p.PaddingRight = UDim.new(0, px)
	return p
end

function Components.listLayout(
	direction: Enum.FillDirection,
	paddingPx: number,
	horizontalAlignment: Enum.HorizontalAlignment?
): UIListLayout
	local l = Instance.new("UIListLayout")
	l.FillDirection = direction
	l.SortOrder = Enum.SortOrder.LayoutOrder
	l.Padding = UDim.new(0, paddingPx)
	if horizontalAlignment then
		l.HorizontalAlignment = horizontalAlignment
	end
	return l
end

function Components.sizeConstraint(minSize: Vector2, maxSize: Vector2): UISizeConstraint
	local c = Instance.new("UISizeConstraint")
	c.MinSize = minSize
	c.MaxSize = maxSize
	return c
end

export type ButtonOpts = {
	name: string?,
	text: string,
	height: number?,
	parent: Instance?,
	order: number?,
	bgKey: string?,
	fgKey: string?,
	bgColor: Color3?,
	textColor: Color3?,
	font: Enum.Font?,
	textSize: number?,
	onClick: (() -> ())?,
	iconAssetId: string?,
	iconFallback: string?,
}

--- TextButton đạt chuẩn touch (mặc định cao 44px, dùng Activated).
function Components.button(palette: { [string]: Color3 }, opts: ButtonOpts): TextButton
	local bg = opts.bgColor or (opts.bgKey and palette[opts.bgKey]) or palette["accent"]
	local fg = opts.textColor or (opts.fgKey and palette[opts.fgKey]) or palette["text_primary"]
	local btn = Components.create("TextButton", {
		Name = opts.name or "Button",
		Size = UDim2.new(1, 0, 0, opts.height or 44),
		BackgroundColor3 = bg,
		TextColor3 = fg,
		Font = opts.font or Enum.Font.GothamMedium,
		TextSize = opts.textSize or 14,
		Text = opts.text,
		AutoButtonColor = true,
		LayoutOrder = opts.order or 0,
		BorderSizePixel = 0,
	})
	if opts.bgKey then
		btn:SetAttribute("bg", opts.bgKey)
	end
	if opts.fgKey then
		btn:SetAttribute("fg", opts.fgKey)
	end
	local corner = Components.corner(12)
	corner.Parent = btn
	local btnStroke = Components.stroke(palette["border_subtle"], 1, "border_subtle")
	btnStroke.Parent = btn
	if opts.iconFallback ~= nil then
		local icon = Components.icon({
			assetId = opts.iconAssetId,
			fallback = opts.iconFallback :: string,
			sizePx = 20,
			textColor = fg,
		})
		icon.AnchorPoint = Vector2.new(0, 0.5)
		icon.Position = UDim2.new(0, 12, 0.5, 0)
		icon.Parent = btn
	end
	if opts.onClick then
		btn.Activated:Connect(opts.onClick)
	end
	if opts.parent then
		btn.Parent = opts.parent
	end
	return btn :: TextButton
end

export type LabelOpts = {
	name: string?,
	text: string,
	parent: Instance?,
	order: number?,
	height: number?,
	autoHeight: boolean?,
	font: Enum.Font?,
	textSize: number?,
	colorKey: string?,
	textColor: Color3?,
	xAlignment: Enum.TextXAlignment?,
	yAlignment: Enum.TextYAlignment?,
	wrapped: boolean?,
}

function Components.label(palette: { [string]: Color3 }, opts: LabelOpts): TextLabel
	local fg = opts.textColor or (opts.colorKey and palette[opts.colorKey]) or palette["text_primary"]
	local props: { [string]: any } = {
		Name = opts.name or "Label",
		Size = UDim2.new(1, 0, 0, opts.height or 20),
		BackgroundTransparency = 1,
		Text = opts.text,
		TextColor3 = fg,
		Font = opts.font or Enum.Font.Gotham,
		TextSize = opts.textSize or 13,
		TextXAlignment = opts.xAlignment or Enum.TextXAlignment.Left,
		TextYAlignment = opts.yAlignment or Enum.TextYAlignment.Center,
		TextWrapped = opts.wrapped or false,
		LayoutOrder = opts.order or 0,
		Active = false,
	}
	if opts.autoHeight then
		props["AutomaticSize"] = Enum.AutomaticSize.Y
		props["Size"] = UDim2.new(1, 0, 0, 0)
	end
	local lbl = Components.create("TextLabel", props)
	if opts.colorKey then
		lbl:SetAttribute("fg", opts.colorKey)
	end
	if opts.parent then
		lbl.Parent = opts.parent
	end
	return lbl :: TextLabel
end

export type TextBoxOpts = {
	name: string?,
	placeholder: string,
	parent: Instance?,
	order: number?,
	height: number?,
	onSubmit: ((text: string) -> ())?,
}

function Components.textBox(palette: { [string]: Color3 }, opts: TextBoxOpts): TextBox
	local box = Components.create("TextBox", {
		Name = opts.name or "Input",
		Size = UDim2.new(1, 0, 0, opts.height or 44),
		BackgroundColor3 = palette["bg_elevated"],
		TextColor3 = palette["text_primary"],
		PlaceholderColor3 = palette["text_muted"],
		Font = Enum.Font.Gotham,
		TextSize = 13,
		Text = "",
		PlaceholderText = opts.placeholder,
		ClearTextOnFocus = false,
		TextXAlignment = Enum.TextXAlignment.Left,
		LayoutOrder = opts.order or 0,
		BorderSizePixel = 0,
	})
	box:SetAttribute("bg", "bg_elevated")
	box:SetAttribute("fg", "text_primary")
	box:SetAttribute("placeholder", "text_muted")
	local corner = Components.corner(12)
	corner.Parent = box
	local stroke = Components.stroke(palette["border_subtle"], 1, "border_subtle")
	stroke.Parent = box
	if opts.onSubmit then
		local cb = opts.onSubmit :: (string) -> ()
		box.FocusLost:Connect(function(enterPressed: boolean)
			if enterPressed then
				cb(box.Text)
			end
		end)
	end
	if opts.parent then
		box.Parent = opts.parent
	end
	return box :: TextBox
end

export type IconOpts = {
	assetId: string?,
	fallback: string,
	sizePx: number,
	textColor: Color3?,
}

--- Ô icon: có assetId (PNG từ assets/icons đã upload lên Roblox) thì
--- hiện ImageLabel, trống thì hiện glyph dự phòng (emoji/ký tự).
--- Roblox không render SVG trực tiếp nên SVG chỉ là source art để
--- convert sang PNG — xem tools/make_icons.py và README.
function Components.icon(opts: IconOpts): Frame
	local container = Components.create("Frame", {
		Name = "Icon",
		Size = UDim2.fromOffset(opts.sizePx, opts.sizePx),
		BackgroundTransparency = 1,
		Active = false,
	}) :: Frame
	local assetId = opts.assetId or ""
	if assetId ~= "" then
		local img = Components.create("ImageLabel", {
			Name = "IconImg",
			Size = UDim2.fromScale(1, 1),
			BackgroundTransparency = 1,
			Image = assetId,
			Active = false,
		}) :: ImageLabel
		img.Parent = container
	else
		local glyph = Components.create("TextLabel", {
			Name = "IconGlyph",
			Size = UDim2.fromScale(1, 1),
			BackgroundTransparency = 1,
			Text = opts.fallback,
			TextColor3 = opts.textColor or Color3.fromRGB(255, 255, 255),
			Font = Enum.Font.Gotham,
			TextSize = math.max(opts.sizePx - 2, 8),
			Active = false,
		}) :: TextLabel
		glyph.Parent = container
	end
	return container
end

local function isInside(obj: GuiObject, screenPos: Vector3): boolean
	local p = obj.AbsolutePosition
	local s = obj.AbsoluteSize
	return screenPos.X >= p.X
		and screenPos.X <= p.X + s.X
		and screenPos.Y >= p.Y
		and screenPos.Y <= p.Y + s.Y
end

export type PillOpts = {
	onTap: () -> (),
	onContextMenu: (() -> ())?,
	dotColor: Color3,
	iconAssetId: string?,
}

--- Pill thu gọn 44x44 (spec §7.3): tap mở HUD, long-press/chuột phải mở menu.
--- Trả (pill, dotFrame, ringStroke) để HUD cập nhật màu trạng thái.
function Components.pill(palette: { [string]: Color3 }, opts: PillOpts): (TextButton, Frame, UIStroke)
	local pill = Components.create("TextButton", {
		Name = "RoAgentPill",
		Size = UDim2.fromOffset(44, 44),
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, -16, 1, -16),
		BackgroundColor3 = palette["bg_elevated"],
		Text = "",
		AutoButtonColor = false,
		BorderSizePixel = 0,
		ZIndex = 10,
	})
	pill:SetAttribute("bg", "bg_elevated")
	local radius = Instance.new("UICorner")
	radius.CornerRadius = UDim.new(1, 0)
	radius.Parent = pill
	local ring = Components.stroke(opts.dotColor, 2)
	ring.Parent = pill
	local pillGradient = Instance.new("UIGradient")
	pillGradient.Name = "PillGradient"
	pillGradient.Rotation = 90
	pillGradient.Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0, palette["bg_elevated"]),
		ColorSequenceKeypoint.new(1, palette["bg_base"]),
	})
	pillGradient.Parent = pill

	local dot = Components.create("Frame", {
		Name = "StateDot",
		Size = UDim2.fromOffset(11, 11),
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -4, 0, 4),
		BackgroundColor3 = opts.dotColor,
		BorderSizePixel = 0,
		Active = false,
		ZIndex = 11,
	})
	local dotCorner = Instance.new("UICorner")
	dotCorner.CornerRadius = UDim.new(1, 0)
	dotCorner.Parent = dot
	dot.Parent = pill

	local pillIcon = Components.icon({
		assetId = opts.iconAssetId,
		fallback = "🤖",
		sizePx = 26,
		textColor = palette["text_primary"],
	})
	pillIcon.AnchorPoint = Vector2.new(0.5, 0.5)
	pillIcon.Position = UDim2.fromScale(0.5, 0.5)
	pillIcon.Parent = pill

	-- Long-press (touch) / chuột phải (desktop) -> context menu.
	-- Theo dõi kéo để Activated sau khi drag không bị hiểu nhầm là tap.
	local conns: { RBXScriptConnection } = {}
	local downAt = 0
	local downPos = Vector2.zero
	local moved = false

	pill.Activated:Connect(function()
		if moved then
			moved = false
			return
		end
		opts.onTap()
	end)
	table.insert(
		conns,
		UserInputService.InputBegan:Connect(function(input: InputObject, gameProcessed: boolean)
			if gameProcessed then
				return
			end
			if input.UserInputType == Enum.UserInputType.MouseButton2 then
				if opts.onContextMenu and isInside(pill, input.Position) then
					opts.onContextMenu()
				end
			elseif input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
				downAt = os.clock()
				downPos = Vector2.new(input.Position.X, input.Position.Y)
				moved = false
			end
		end)
	)
	table.insert(
		conns,
		UserInputService.InputChanged:Connect(function(input: InputObject)
			if
				downAt > 0
				and (
					input.UserInputType == Enum.UserInputType.Touch
					or input.UserInputType == Enum.UserInputType.MouseMovement
					or input.UserInputType == Enum.UserInputType.MouseButton1
				)
			then
				local pos = Vector2.new(input.Position.X, input.Position.Y)
				if (pos - downPos).Magnitude > 14 then
					moved = true
				end
			end
		end)
	)
	table.insert(
		conns,
		UserInputService.InputEnded:Connect(function(input: InputObject)
			if input.UserInputType == Enum.UserInputType.MouseButton1 then
				downAt = 0
			end
			if input.UserInputType == Enum.UserInputType.Touch and downAt > 0 then
				local held = os.clock() - downAt
				downAt = 0
				if held >= 0.5 and not moved and opts.onContextMenu and isInside(pill, input.Position) then
					opts.onContextMenu()
				end
			end
		end)
	)
	pill.Destroying:Connect(function()
		for _, c in conns do
			c:Disconnect()
		end
		table.clear(conns)
	end)

	return pill :: TextButton, dot :: Frame, ring
end

--- Kéo-thả bằng chuột/chạm (tự bù AnchorPoint của target).
--- handle nhận một GuiObject hoặc danh sách GuiObject (vd titlebar +
--- các label nằm trên nó) để bắt được cả khi bấm vào label con.
--- Lưu ý: InputChanged của chuột gửi type MouseMovement (không phải
--- MouseButton1) khi đang giữ nút và di chuyển — phải chấp nhận cả hai,
--- nếu không kéo bằng chuột sẽ đứng im (đã dính lỗi thật trên PC).
--- Trả hàm disconnect để HUD cleanup khi destroy.
function Components.makeDraggable(
	handle: GuiObject | { GuiObject },
	target: GuiObject,
	onMove: (() -> ())?
): () -> ()
	local dragging = false
	local startInput = Vector2.zero
	local startPos = Vector2.zero
	local conns: { RBXScriptConnection } = {}

	local handles: { GuiObject } = if typeof(handle) == "table" then handle else { handle }
	for _, h in ipairs(handles) do
		table.insert(
			conns,
			h.InputBegan:Connect(function(input: InputObject, gameProcessed: boolean)
				if gameProcessed then
					return
				end
				if
					input.UserInputType == Enum.UserInputType.MouseButton1
					or input.UserInputType == Enum.UserInputType.Touch
				then
					dragging = true
					startInput = Vector2.new(input.Position.X, input.Position.Y)
					startPos = target.AbsolutePosition
					h.Active = true
				end
			end)
		)
	end

	local function isDragInput(input: InputObject): boolean
		local t = input.UserInputType
		return t == Enum.UserInputType.MouseButton1
			or t == Enum.UserInputType.MouseMovement
			or t == Enum.UserInputType.Touch
	end

	table.insert(
		conns,
		UserInputService.InputChanged:Connect(function(input: InputObject)
			if not dragging then
				return
			end
			if isDragInput(input) then
				local delta = Vector2.new(input.Position.X, input.Position.Y) - startInput
				local newAbsPos = startPos + delta
				-- Bù AnchorPoint: Position(offset) = AbsolutePosition + Anchor*Size
				local anchor = target.AnchorPoint
				local size = target.AbsoluteSize
				target.Position = UDim2.fromOffset(
					newAbsPos.X + anchor.X * size.X,
					newAbsPos.Y + anchor.Y * size.Y
				)
				if onMove then
					onMove()
				end
			end
		end)
	)
	table.insert(
		conns,
		UserInputService.InputEnded:Connect(function(input: InputObject)
			if
				input.UserInputType == Enum.UserInputType.MouseButton1
				or input.UserInputType == Enum.UserInputType.Touch
			then
				dragging = false
			end
		end)
	)

	return function()
		for _, c in conns do
			c:Disconnect()
		end
		table.clear(conns)
	end
end

return Components
