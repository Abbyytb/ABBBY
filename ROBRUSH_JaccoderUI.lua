--[[
	====================================================================
	ROB RUSH  |  Jaccoder UI Library        (single file, executor safe)
	Game   : ROB RUSH  -  PlaceId 114707381191026, UniverseId 10792841833

	Clean, small UI library for the Volt executor. No game features here -
	just the library plus a demo window that uses every element.

	APIs used    : Players, PlayerGui, Instance.new, UserInputService,
	               TweenService, getgenv()
	Window hotkey: RightShift (toggle)   -  buttons: minimize + close
	Persistence  : getgenv().JaccoderUIState = { Open = bool, Minimized = bool }
	Unload       : getgenv().JaccoderUIDestroy()

	Library usage:
		local ui   = UI.new({ Title = "...", Size = Vector2.new(460, 340), ToggleKey = Enum.KeyCode.RightShift })
		local tab  = ui:Tab("Main")
		tab:Section("Header")
		tab:Toggle({ Name = "...", Default = false, Callback = function(value) end })
		tab:Slider({ Name = "...", Min = 0, Max = 100, Default = 50, Step = 1, Callback = function(value) end })
		tab:Keybind({ Name = "...", Default = "RightShift", Callback = function(keyName, keyCode) end })
		tab:Dropdown({ Name = "...", Options = {"A", "B"}, Default = "A", Callback = function(option) end })
		tab:Label("some text")
		tab:Button({ Name = "...", Callback = function() end })
		ui:Status("status text")
	========================================================================
]]

-- ====================================================================
-- 1. SERVICES
-- ====================================================================
local Players = game:GetService("Players")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local LocalPlayer = Players.LocalPlayer
local PlayerGui = LocalPlayer:WaitForChild("PlayerGui")

-- ====================================================================
-- 2. THEME + CONFIG
-- ====================================================================
local Theme = {
	Background  = Color3.fromRGB(20, 22, 26),   -- window body
	Surface     = Color3.fromRGB(28, 31, 36),   -- title bar / status bar / lists
	Surface2    = Color3.fromRGB(38, 42, 49),   -- buttons, active tab
	Hover       = Color3.fromRGB(50, 55, 64),   -- hovered buttons
	Stroke      = Color3.fromRGB(58, 63, 73),   -- subtle outlines
	Accent      = Color3.fromRGB(92, 140, 255), -- understated blue
	Text        = Color3.fromRGB(235, 238, 244),
	SubText     = Color3.fromRGB(148, 155, 168),
	SwitchOff   = Color3.fromRGB(52, 57, 66),
	Transparency = 0.06,                        -- window translucency
}

local CONFIG = {
	GuiName    = "JaccoderUiLib",
	TitleBar   = 40,                            -- height of the top bar
	ContentTop = 80,                            -- y offset where tab pages start
	StatusBar  = 26,                            -- height of the bottom status line
	Padding    = 10,                            -- inner padding left/right
	RowGap     = 6,                             -- space between rows
	Font       = Enum.Font.Gotham,
	FontBold   = Enum.Font.GothamBold,
}

-- ====================================================================
-- 3. UTILITY FUNCTIONS
-- ====================================================================

-- Create an instance and apply a table of properties.
local function make(class, props)
	local inst = Instance.new(class)
	for k, v in pairs(props) do
		inst[k] = v
	end
	return inst
end

-- Rounded corners.
local function addCorner(inst, radius)
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, radius)
	c.Parent = inst
	return c
end

-- Subtle outline.
local function addStroke(inst, color, thickness, transparency)
	local s = Instance.new("UIStroke")
	s.Color = color or Theme.Stroke
	s.Thickness = thickness or 1
	s.Transparency = transparency or 0.5
	s.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	s.Parent = inst
	return s
end

-- Run a user callback safely - a broken callback never breaks the UI.
local function safeCall(fn, ...)
	if type(fn) ~= "function" then return end
	local ok, err = pcall(fn, ...)
	if not ok then
		warn("[JaccoderUI] callback error: " .. tostring(err))
	end
end

-- Tween helper with an instant fallback (works even if tweens fail).
local function tween(inst, time, props)
	local ok, t = pcall(function()
		return TweenService:Create(inst, TweenInfo.new(time, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), props)
	end)
	if ok and t then
		t:Play()
		return
	end
	for k, v in pairs(props) do
		inst[k] = v
	end
end

-- Key helpers: keybinds accept an Enum.KeyCode, a key name string, or nil.
local function keyName(key)
	if type(key) == "string" then
		if key == "" then return "None" end
		return key
	end
	if type(key) == "table" and key.Name then return key.Name end
	return "None"
end

local function keyCodeOf(key)
	if type(key) == "string" then
		if key == "" or key == "None" then return nil end
		return Enum.KeyCode[key]
	end
	if type(key) == "table" and key.Name then return key end
	return nil
end

-- ====================================================================
-- 4. SHARED STATE (getgenv) - survives a re-execute
-- ====================================================================
local ENV = getgenv()
local State = ENV.JaccoderUIState
if type(State) ~= "table" then
	State = {}
	ENV.JaccoderUIState = State
end
if State.Open == nil then State.Open = true end
if State.Minimized == nil then State.Minimized = false end

-- ====================================================================
-- 5. UI LIBRARY - tabs and widgets
-- ====================================================================
local UI = {}      -- window object metatable
UI.__index = UI
local Tab = {}     -- tab object metatable
Tab.__index = Tab

-- Reserve a horizontal row inside a tab page. Returns the 1x? row frame.
local function placeRow(tab, height)
	local row = make("Frame", {
		Parent = tab.Page,
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Position = UDim2.fromOffset(0, tab.Cursor),
		Size = UDim2.new(1, 0, 0, height),
	})
	tab.Cursor = tab.Cursor + height + CONFIG.RowGap
	tab.UI:ApplyLayout()
	return row
end

-- ---- Tab methods ---------------------------------------------------

-- Section header inside a tab.
function Tab:Section(name)
	local row = placeRow(self, 18)
	make("TextLabel", {
		Parent = row,
		BackgroundTransparency = 1,
		Text = string.upper(tostring(name or "Section")),
		Font = CONFIG.FontBold,
		TextSize = 11,
		TextColor3 = Theme.Accent,
		TextXAlignment = Enum.TextXAlignment.Left,
		Position = UDim2.fromOffset(2, 0),
		Size = UDim2.new(1, -4, 1, 0),
	})
	return self
end

-- Custom switch (pill track + round knob), whole row is clickable.
function Tab:Toggle(opts)
	opts = opts or {}
	local row = placeRow(self, 28)

	local btn = make("TextButton", {
		Name = "ToggleRow", Parent = row,
		BackgroundTransparency = 1, Text = "", AutoButtonColor = false,
		Size = UDim2.fromScale(1, 1),
	})
	make("TextLabel", {
		Parent = btn, BackgroundTransparency = 1,
		Text = tostring(opts.Name or "Toggle"),
		Font = CONFIG.Font, TextSize = 13, TextColor3 = Theme.Text,
		TextXAlignment = Enum.TextXAlignment.Left,
		Position = UDim2.fromOffset(2, 0), Size = UDim2.new(1, -52, 1, 0),
	})
	local track = make("Frame", {
		Parent = btn, BackgroundColor3 = Theme.SwitchOff, BorderSizePixel = 0,
		Position = UDim2.new(1, -42, 0.5, -10), Size = UDim2.fromOffset(40, 20),
	})
	addCorner(track, 10)
	local knob = make("Frame", {
		Parent = track, BackgroundColor3 = Theme.Text, BorderSizePixel = 0,
		Position = UDim2.fromOffset(2, 2), Size = UDim2.fromOffset(16, 16),
	})
	addCorner(knob, 8)

	local obj = { Value = false }
	local function apply(on, fire)
		obj.Value = on and true or false
		tween(track, 0.12, { BackgroundColor3 = obj.Value and Theme.Accent or Theme.SwitchOff })
		knob.Position = UDim2.fromOffset(obj.Value and 22 or 2, 2)
		if fire then safeCall(opts.Callback, obj.Value) end
	end
	function obj:Set(value) apply(value, false) end
	self.UI:Bind(btn.MouseButton1Click, function() apply(not obj.Value, true) end)

	apply(opts.Default and true or false, false)
	return obj
end

-- Slider with live value readout; drag the bar or click anywhere on it.
function Tab:Slider(opts)
	opts = opts or {}
	local min = tonumber(opts.Min) or 0
	local max = tonumber(opts.Max) or 100
	if max <= min then max = min + 1 end
	local step = tonumber(opts.Step) or 1
	if step <= 0 then step = 1 end

	-- How many decimals the step needs (for the readout).
	local decimals = 0
	local probe = step
	while probe < 0.999 and decimals < 4 do
		probe = probe * 10
		decimals = decimals + 1
	end
	local function fmt(v)
		if decimals == 0 then return tostring(math.floor(v + 0.5)) end
		return string.format("%." .. decimals .. "f", v)
	end

	local row = placeRow(self, 46)
	make("TextLabel", {
		Parent = row, BackgroundTransparency = 1,
		Text = tostring(opts.Name or "Slider"),
		Font = CONFIG.Font, TextSize = 13, TextColor3 = Theme.Text,
		TextXAlignment = Enum.TextXAlignment.Left,
		Position = UDim2.fromOffset(2, 0), Size = UDim2.new(1, -72, 0, 18),
	})
	local readout = make("TextLabel", {
		Parent = row, BackgroundTransparency = 1, Text = "",
		Font = CONFIG.FontBold, TextSize = 13, TextColor3 = Theme.Accent,
		TextXAlignment = Enum.TextXAlignment.Right,
		Position = UDim2.new(1, -72, 0, 0), Size = UDim2.fromOffset(70, 18),
	})
	local hit = make("TextButton", {
		Name = "SliderHit", Parent = row,
		BackgroundTransparency = 1, Text = "", AutoButtonColor = false,
		Position = UDim2.fromOffset(0, 24), Size = UDim2.new(1, 0, 0, 18),
	})
	local track = make("Frame", {
		Parent = hit, BackgroundColor3 = Theme.SwitchOff, BorderSizePixel = 0,
		Position = UDim2.new(0, 0, 0.5, -3), Size = UDim2.new(1, 0, 0, 6),
	})
	addCorner(track, 3)
	local fill = make("Frame", {
		Parent = track, BackgroundColor3 = Theme.Accent, BorderSizePixel = 0,
		Size = UDim2.new(0, 0, 1, 0),
	})
	addCorner(fill, 3)

	local obj = { Value = min }
	local function apply(v, fire)
		v = math.clamp(tonumber(v) or min, min, max)
		-- snap to the step and remove floating point noise
		v = min + math.floor((v - min) / step + 0.5) * step
		v = math.clamp(v, min, max)
		v = tonumber(string.format("%.4f", v)) or v
		obj.Value = v
		local frac = (v - min) / (max - min)
		fill.Size = UDim2.new(math.clamp(frac, 0, 1), 0, 1, 0)
		readout.Text = fmt(v)
		if fire then safeCall(opts.Callback, v) end
	end
	function obj:Set(v) apply(v, false) end

	-- Convert a screen X coordinate into a slider value.
	local function fromX(x)
		local ax = hit.AbsolutePosition.X
		local w = hit.AbsoluteSize.X
		if w <= 0 then return end
		apply(min + math.clamp((x - ax) / w, 0, 1) * (max - min), true)
	end
	self.UI:Bind(hit.InputBegan, function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			self.UI.DragSlider = fromX
			fromX(input.Position.X)
		end
	end)

	apply(opts.Default ~= nil and opts.Default or min, false)
	return obj
end

-- Click-to-set key field. Callback gets (keyName, keyCode).
function Tab:Keybind(opts)
	opts = opts or {}
	local row = placeRow(self, 28)

	make("TextLabel", {
		Parent = row, BackgroundTransparency = 1,
		Text = tostring(opts.Name or "Keybind"),
		Font = CONFIG.Font, TextSize = 13, TextColor3 = Theme.Text,
		TextXAlignment = Enum.TextXAlignment.Left,
		Position = UDim2.fromOffset(2, 0), Size = UDim2.new(1, -110, 1, 0),
	})
	local btn = make("TextButton", {
		Name = "KeyButton", Parent = row, Text = "",
		Font = CONFIG.FontBold, TextSize = 12, TextColor3 = Theme.Text,
		BackgroundColor3 = Theme.Surface2, AutoButtonColor = false, BorderSizePixel = 0,
		Position = UDim2.new(1, -100, 0.5, -12), Size = UDim2.fromOffset(100, 24),
	})
	addCorner(btn, 6)
	addStroke(btn, Theme.Stroke, 1, 0.5)

	local obj = { Value = "None", KeyCode = nil, UI = self.UI }
	local function apply(key, fire)
		local code = keyCodeOf(key)
		local name = code and keyName(code) or "None"
		obj.Value = name
		obj.KeyCode = code
		btn.Text = name
		btn.TextColor3 = code and Theme.Text or Theme.SubText
		if fire then safeCall(opts.Callback, name, code) end
	end
	function obj:Set(key) apply(key, false) end

	-- Called by the window when the next keyboard key is pressed.
	function obj:_Capture(code)
		self.UI.PendingKeybind = nil
		if code == Enum.KeyCode.Backspace or code == Enum.KeyCode.Delete then
			apply(nil, true)
		else
			apply(code, true)
		end
	end

	self.UI:Bind(btn.MouseButton1Click, function()
		if self.UI.PendingKeybind == obj then
			-- cancel listening
			self.UI.PendingKeybind = nil
			btn.Text = obj.Value
			btn.TextColor3 = obj.KeyCode and Theme.Text or Theme.SubText
		else
			self.UI.PendingKeybind = obj
			btn.Text = "Press a key"
			btn.TextColor3 = Theme.Accent
		end
	end)
	self.UI:Bind(btn.MouseEnter, function()
		if self.UI.PendingKeybind ~= obj then btn.BackgroundColor3 = Theme.Hover end
	end)
	self.UI:Bind(btn.MouseLeave, function() btn.BackgroundColor3 = Theme.Surface2 end)

	apply(opts.Default, false)
	return obj
end

-- Dropdown: header row + scrollable option list that pops over the page.
function Tab:Dropdown(opts)
	opts = opts or {}
	local options = opts.Options or {}

	local row = placeRow(self, 28)
	local headerY = row.Position.Y.Offset

	local header = make("TextButton", {
		Name = "DropdownHeader", Parent = row,
		BackgroundTransparency = 1, Text = "", AutoButtonColor = false,
		Size = UDim2.fromScale(1, 1),
	})
	make("TextLabel", {
		Parent = header, BackgroundTransparency = 1,
		Text = tostring(opts.Name or "Dropdown"),
		Font = CONFIG.Font, TextSize = 13, TextColor3 = Theme.Text,
		TextXAlignment = Enum.TextXAlignment.Left,
		Position = UDim2.fromOffset(2, 0), Size = UDim2.new(1, -150, 1, 0),
	})
	local valueLabel = make("TextLabel", {
		Parent = header, BackgroundTransparency = 1, Text = "",
		Font = CONFIG.Font, TextSize = 12, TextColor3 = Theme.Accent,
		TextXAlignment = Enum.TextXAlignment.Right,
		Position = UDim2.new(1, -134, 0, 0), Size = UDim2.fromOffset(114, 28),
	})
	make("TextLabel", {
		Parent = header, BackgroundTransparency = 1, Text = "v",
		Font = CONFIG.FontBold, TextSize = 11, TextColor3 = Theme.SubText,
		Position = UDim2.new(1, -18, 0, 0), Size = UDim2.fromOffset(16, 28),
	})

	local listHeight = math.min(#options, 6) * 26 + 8
	local list = make("ScrollingFrame", {
		Name = "DropdownList", Parent = self.Page,
		Visible = false, ZIndex = 10, ClipsDescendants = true,
		BackgroundColor3 = Theme.Surface, BorderSizePixel = 0,
		Position = UDim2.fromOffset(0, headerY + 30),
		Size = UDim2.new(1, 0, 0, listHeight),
		CanvasSize = UDim2.new(0, 0, 0, #options * 26 + 8),
		AutomaticCanvasSize = Enum.AutomaticSize.None,
		ScrollingDirection = Enum.ScrollingDirection.Y,
		ScrollingEnabled = true,
		ScrollBarThickness = 4,
		ScrollBarImageColor3 = Theme.Stroke,
		ScrollBarImageTransparency = 0.3,
	})
	addCorner(list, 8)
	addStroke(list, Theme.Stroke, 1, 0.3)

	local obj = { Value = nil }
	local optionButtons = {}

	local function closeList()
		list.Visible = false
		if self.UI.OpenDropdown == obj then self.UI.OpenDropdown = nil end
	end
	obj.Close = closeList

	local function openList()
		if self.UI.OpenDropdown and self.UI.OpenDropdown ~= obj then
			self.UI.OpenDropdown:Close()
		end
		self.UI.OpenDropdown = obj
		-- keep the list inside the window: open upward if there is no room below
		local limit = self.UI.Window.Size.Y.Offset - CONFIG.ContentTop - CONFIG.StatusBar - 6
		local top = headerY + 30
		if top + listHeight > limit then
			top = math.max(0, headerY - listHeight - 2)
		end
		list.Position = UDim2.fromOffset(0, top)
		list.Visible = true
	end

	local function apply(v, fire)
		obj.Value = v
		valueLabel.Text = tostring(v)
		for i, b in ipairs(optionButtons) do
			b.TextColor3 = (options[i] == v) and Theme.Accent or Theme.SubText
		end
		if fire then safeCall(opts.Callback, v) end
	end
	function obj:Set(v) apply(v, false) end

	for i, option in ipairs(options) do
		local b = make("TextButton", {
			Name = "Option", Parent = list, Text = tostring(option),
			Font = CONFIG.Font, TextSize = 12, TextColor3 = Theme.SubText,
			BackgroundTransparency = 1, AutoButtonColor = false,
			Position = UDim2.fromOffset(4, 4 + (i - 1) * 26),
			Size = UDim2.new(1, -8, 0, 24),
		})
		addCorner(b, 5)
		table.insert(optionButtons, b)
		self.UI:Bind(b.MouseEnter, function()
			b.BackgroundTransparency = 0
			b.BackgroundColor3 = Theme.Hover
		end)
		self.UI:Bind(b.MouseLeave, function() b.BackgroundTransparency = 1 end)
		self.UI:Bind(b.MouseButton1Click, function()
			apply(option, true)
			closeList()
		end)
	end

	self.UI:Bind(header.MouseButton1Click, function()
		if list.Visible then closeList() else openList() end
	end)

	apply(opts.Default, false)
	return obj
end

-- Small grey text line.
function Tab:Label(text)
	local row = placeRow(self, 20)
	local label = make("TextLabel", {
		Parent = row, BackgroundTransparency = 1,
		Text = tostring(text or ""),
		Font = CONFIG.Font, TextSize = 12, TextColor3 = Theme.SubText,
		TextXAlignment = Enum.TextXAlignment.Left, TextWrapped = true,
		Position = UDim2.fromOffset(2, 0), Size = UDim2.new(1, -4, 1, 0),
	})
	return label
end

-- Full width clickable button.
function Tab:Button(opts)
	opts = opts or {}
	local row = placeRow(self, 32)
	local btn = make("TextButton", {
		Name = "Button", Parent = row, Text = tostring(opts.Name or "Button"),
		Font = CONFIG.FontBold, TextSize = 13, TextColor3 = Theme.Text,
		BackgroundColor3 = Theme.Surface2, AutoButtonColor = false, BorderSizePixel = 0,
		Size = UDim2.fromScale(1, 1),
	})
	addCorner(btn, 7)
	addStroke(btn, Theme.Stroke, 1, 0.4)
	self.UI:Bind(btn.MouseEnter, function() btn.BackgroundColor3 = Theme.Hover end)
	self.UI:Bind(btn.MouseLeave, function() btn.BackgroundColor3 = Theme.Surface2 end)
	self.UI:Bind(btn.MouseButton1Click, function() safeCall(opts.Callback) end)
	return btn
end

-- ====================================================================
-- 6. UI LIBRARY - window object
-- ====================================================================

-- Create the window. opts = { Title, Size (Vector2), ToggleKey (Enum.KeyCode) }
function UI.new(opts)
	opts = opts or {}
	local self = setmetatable({}, UI)
	self.Destroyed = false
	self.Connections = {}
	self.Tabs = {}
	self.CurrentTab = nil
	self.OpenDropdown = nil
	self.PendingKeybind = nil
	self.DragSlider = nil

	local size = opts.Size or Vector2.new(460, 340)
	self.Width = size.X
	self.MinHeight = size.Y
	self.Title = tostring(opts.Title or "Jaccoder UI")
	self.ToggleKey = keyCodeOf(opts.ToggleKey or Enum.KeyCode.RightShift)
	self.State = State

	-- Remove a leftover GUI from a previous execute.
	local old = PlayerGui:FindFirstChild(CONFIG.GuiName)
	if old then old:Destroy() end

	-- ---- ScreenGui ----
	local gui = make("ScreenGui", {
		Name = CONFIG.GuiName,
		ResetOnSpawn = false,
		IgnoreGuiInset = true,
		DisplayOrder = 9999,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		Parent = PlayerGui,
	})
	self.Gui = gui

	-- ---- Main window ----
	local window = make("Frame", {
		Name = "Window", Parent = gui,
		BackgroundColor3 = Theme.Background,
		BackgroundTransparency = Theme.Transparency,
		BorderSizePixel = 0,
		ClipsDescendants = true,
		Active = true,
		Size = UDim2.fromOffset(size.X, size.Y),
		Position = UDim2.new(0.5, -size.X / 2, 0.5, -size.Y / 2),
	})
	addCorner(window, 10)
	addStroke(window, Theme.Stroke, 1, 0.35)
	self.Window = window

	-- ---- Top bar: title + minimize + close ----
	local bar = make("Frame", {
		Name = "TopBar", Parent = window,
		BackgroundColor3 = Theme.Surface, BackgroundTransparency = 0.1,
		BorderSizePixel = 0, Active = true,
		Size = UDim2.new(1, 0, 0, CONFIG.TitleBar),
	})
	make("Frame", {
		Name = "Divider", Parent = bar,
		BackgroundColor3 = Theme.Stroke, BackgroundTransparency = 0.4, BorderSizePixel = 0,
		Position = UDim2.new(0, 0, 1, -1), Size = UDim2.new(1, 0, 0, 1),
	})
	make("TextLabel", {
		Name = "Title", Parent = bar, BackgroundTransparency = 1,
		Text = self.Title, Font = CONFIG.FontBold, TextSize = 14, TextColor3 = Theme.Text,
		TextXAlignment = Enum.TextXAlignment.Left,
		Position = UDim2.fromOffset(14, 0), Size = UDim2.new(1, -96, 1, 0),
	})

	local function topButton(name, text, xOffset, onClick)
		local b = make("TextButton", {
			Name = name, Parent = bar, Text = text,
			Font = CONFIG.FontBold, TextSize = 15, TextColor3 = Theme.SubText,
			BackgroundTransparency = 1, AutoButtonColor = false,
			Position = UDim2.new(1, xOffset, 0.5, -13), Size = UDim2.fromOffset(26, 26),
		})
		addCorner(b, 6)
		self:Bind(b.MouseEnter, function()
			b.BackgroundTransparency = 0
			b.BackgroundColor3 = Theme.Hover
			b.TextColor3 = Theme.Text
		end)
		self:Bind(b.MouseLeave, function()
			b.BackgroundTransparency = 1
			b.TextColor3 = Theme.SubText
		end)
		self:Bind(b.MouseButton1Click, function() safeCall(onClick) end)
		return b
	end
	topButton("Minimize", "-", -66, function() self:SetMinimized(not self.State.Minimized) end)
	topButton("Close", "x", -36, function() self:SetOpen(false) end)

	-- ---- Tab bar ----
	self.TabBar = make("Frame", {
		Name = "TabBar", Parent = window,
		BackgroundTransparency = 1, BorderSizePixel = 0,
		Position = UDim2.fromOffset(CONFIG.Padding, 48),
		Size = UDim2.new(1, -CONFIG.Padding * 2, 0, 24),
	})

	-- ---- Status bar (bottom line) ----
	local statusBar = make("Frame", {
		Name = "StatusBar", Parent = window,
		BackgroundColor3 = Theme.Surface, BackgroundTransparency = 0.2, BorderSizePixel = 0,
		Position = UDim2.new(0, 0, 1, -CONFIG.StatusBar),
		Size = UDim2.new(1, 0, 0, CONFIG.StatusBar),
	})
	make("Frame", {
		Name = "Divider", Parent = statusBar,
		BackgroundColor3 = Theme.Stroke, BackgroundTransparency = 0.4, BorderSizePixel = 0,
		Position = UDim2.new(0, 0, 0, 0), Size = UDim2.new(1, 0, 0, 1),
	})
	self.StatusLabel = make("TextLabel", {
		Name = "Status", Parent = statusBar, BackgroundTransparency = 1, Text = "",
		Font = CONFIG.Font, TextSize = 12, TextColor3 = Theme.SubText,
		TextXAlignment = Enum.TextXAlignment.Left,
		Position = UDim2.fromOffset(14, 0), Size = UDim2.new(1, -28, 1, 0),
	})
	self.StatusBar = statusBar

	-- ---- Dragging the window by its top bar ----
	local dragging, dragStart, startPos = false, nil, nil
	self:Bind(bar.InputBegan, function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			dragging = true
			dragStart = input.Position
			startPos = window.Position
		end
	end)
	self:Bind(UserInputService.InputChanged, function(input)
		if not dragging then return end
		if input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch then
			local delta = input.Position - dragStart
			window.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + delta.X, startPos.Y.Scale, startPos.Y.Offset + delta.Y)
		end
	end)
	self:Bind(UserInputService.InputEnded, function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			dragging = false
		end
	end)

	-- ---- Global input: hotkey toggle, keybind capture, slider drag ----
	self:Bind(UserInputService.InputBegan, function(input, gameProcessed)
		if self.PendingKeybind then
			if input.UserInputType == Enum.UserInputType.Keyboard then
				self.PendingKeybind:_Capture(input.KeyCode)
			end
			return
		end
		if self.ToggleKey and input.KeyCode == self.ToggleKey and not gameProcessed then
			self:SetOpen(not self.State.Open)
		end
	end)
	self:Bind(UserInputService.InputChanged, function(input)
		if self.DragSlider and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
			self.DragSlider(input.Position.X)
		end
	end)
	self:Bind(UserInputService.InputEnded, function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			self.DragSlider = nil
		end
	end)

	-- Apply the remembered state from the previous execute.
	self:SetMinimized(self.State.Minimized)
	self:SetOpen(self.State.Open)
	return self
end

-- Store a connection so destroy() can clean it up.
function UI:Bind(signal, fn)
	local conn = signal:Connect(fn)
	table.insert(self.Connections, conn)
	return conn
end

-- Keep the window tall enough for the active tab (or collapsed when minimized).
function UI:ApplyLayout()
	if self.Destroyed then return end
	local cursor = self.CurrentTab and self.CurrentTab.Cursor or 0
	local needed = CONFIG.ContentTop + cursor + 4 + CONFIG.StatusBar + 10
	local height = math.max(self.MinHeight, needed)
	if self.State.Minimized then height = CONFIG.TitleBar end
	self.Window.Size = UDim2.fromOffset(self.Width, height)
end

-- Show or hide the whole window (hotkey / close button).
function UI:SetOpen(open)
	if self.Destroyed then return end
	self.State.Open = open and true or false
	self.Window.Visible = self.State.Open
end

-- Collapse the window to just its title bar.
function UI:SetMinimized(min)
	if self.Destroyed then return end
	self.State.Minimized = min and true or false
	self.TabBar.Visible = not self.State.Minimized
	self.StatusBar.Visible = not self.State.Minimized
	for _, t in ipairs(self.Tabs) do
		t.Page.Visible = (not self.State.Minimized) and (t == self.CurrentTab)
	end
	self:ApplyLayout()
end

-- Add a tab. Returns the tab object, which owns all the widget methods.
function UI:Tab(name)
	name = tostring(name or "Tab")
	local page = make("Frame", {
		Name = "Page_" .. name, Parent = self.Window,
		BackgroundTransparency = 1, BorderSizePixel = 0, Visible = false,
		Position = UDim2.fromOffset(CONFIG.Padding, CONFIG.ContentTop),
		Size = UDim2.new(1, -CONFIG.Padding * 2, 1, -(CONFIG.ContentTop + CONFIG.StatusBar + 8)),
	})
	local tab = setmetatable({
		UI = self, Name = name, Page = page, Cursor = 0,
	}, Tab)

	local index = #self.Tabs + 1
	local button = make("TextButton", {
		Name = "Tab_" .. name, Parent = self.TabBar, Text = name,
		Font = CONFIG.FontBold, TextSize = 13, TextColor3 = Theme.SubText,
		BackgroundColor3 = Theme.Surface2, BackgroundTransparency = 1,
		AutoButtonColor = false, BorderSizePixel = 0,
		Position = UDim2.fromOffset((index - 1) * 92, 0),
		Size = UDim2.fromOffset(88, 24),
	})
	addCorner(button, 6)
	tab.TabButton = button

	self:Bind(button.MouseButton1Click, function() self:SelectTab(tab) end)
	self:Bind(button.MouseEnter, function()
		if self.CurrentTab ~= tab then button.TextColor3 = Theme.Text end
	end)
	self:Bind(button.MouseLeave, function()
		if self.CurrentTab ~= tab then button.TextColor3 = Theme.SubText end
	end)

	table.insert(self.Tabs, tab)
	if not self.CurrentTab then
		self:SelectTab(tab)
	end
	return tab
end

-- Switch the visible tab page.
function UI:SelectTab(tab)
	if self.Destroyed then return end
	if self.OpenDropdown then self.OpenDropdown:Close() end
	self.CurrentTab = tab
	for _, t in ipairs(self.Tabs) do
		local active = (t == tab)
		t.Page.Visible = active and (not self.State.Minimized)
		t.TabButton.BackgroundTransparency = active and 0 or 1
		t.TabButton.TextColor3 = active and Theme.Text or Theme.SubText
	end
	self:ApplyLayout()
end

-- ---- Window level shortcuts (act on the current tab) ----------------

function UI:Section(name)
	if not self.CurrentTab then self:Tab("Main") end
	return self.CurrentTab:Section(name)
end

function UI:Toggle(opts)
	if not self.CurrentTab then self:Tab("Main") end
	return self.CurrentTab:Toggle(opts)
end

function UI:Slider(opts)
	if not self.CurrentTab then self:Tab("Main") end
	return self.CurrentTab:Slider(opts)
end

function UI:Keybind(opts)
	if not self.CurrentTab then self:Tab("Main") end
	return self.CurrentTab:Keybind(opts)
end

function UI:Dropdown(opts)
	if not self.CurrentTab then self:Tab("Main") end
	return self.CurrentTab:Dropdown(opts)
end

function UI:Label(text)
	if not self.CurrentTab then self:Tab("Main") end
	return self.CurrentTab:Label(text)
end

function UI:Button(opts)
	if not self.CurrentTab then self:Tab("Main") end
	return self.CurrentTab:Button(opts)
end

-- Status line at the bottom of the window.
function UI:Status(text)
	if self.Destroyed or not self.StatusLabel then return end
	self.StatusLabel.Text = tostring(text or "")
end

-- Remove the GUI, disconnect everything and reset the saved state.
function UI:Destroy()
	if self.Destroyed then return end
	self.Destroyed = true
	for _, conn in ipairs(self.Connections) do
		pcall(function()
			if conn.Disconnect then conn.Disconnect() end
		end)
	end
	self.Connections = {}
	self.OpenDropdown = nil
	self.PendingKeybind = nil
	self.DragSlider = nil
	if self.Gui then
		self.Gui:Destroy()
		self.Gui = nil
	end
	local env = getgenv()
	env.JaccoderUIState = nil
	env.JaccoderUIDestroy = nil
end

-- ====================================================================
-- 7. DEMO WINDOW - shows every element working
-- ====================================================================
local ui = UI.new({
	Title = "ROB RUSH | Jaccoder UI",
	Size = Vector2.new(460, 340),
	ToggleKey = Enum.KeyCode.RightShift,
})
ui:Status("Ready. Press RightShift to show / hide the window.")

-- ---- Tab 1: one of everything ----
local main = ui:Tab("Main")
main:Section("Demo Controls")

local demoToggle = main:Toggle({
	Name = "Example Toggle",
	Default = false,
	Callback = function(value)
		ui:Status("Example Toggle = " .. tostring(value))
	end,
})

local demoSlider = main:Slider({
	Name = "Example Slider",
	Min = 0, Max = 100, Default = 25, Step = 1,
	Callback = function(value)
		ui:Status("Example Slider = " .. tostring(value))
	end,
})

local demoKeybind = main:Keybind({
	Name = "Example Keybind",
	Default = "RightShift",
	Callback = function(keyName, keyCode)
		ui:Status("Example Keybind = " .. tostring(keyName) .. (keyCode and "" or " (cleared)"))
	end,
})

local demoDropdown = main:Dropdown({
	Name = "Example Dropdown",
	Options = { "Alpha", "Bravo", "Charlie", "Delta", "Echo", "Foxtrot", "Golf" },
	Default = "Alpha",
	Callback = function(option)
		ui:Status("Example Dropdown = " .. tostring(option))
	end,
})

main:Label("Values above are only echoed to the status line - no game features yet.")

-- ---- Tab 2: info + a button ----
local about = ui:Tab("About")
about:Section("About")
about:Label("ROB RUSH - PlaceId 114707381191026, UniverseId 10792841833")
about:Label("Library: Window, Tab, Section, Toggle, Slider, Keybind, Dropdown, Label, Button, Status.")
about:Button({
	Name = "Reset Demo",
	Callback = function()
		demoToggle:Set(false)
		demoSlider:Set(25)
		demoKeybind:Set("RightShift")
		demoDropdown:Set("Alpha")
		ui:Status("Demo reset.")
	end,
})

-- ---- Unload handle ----
local function destroy()
	ui:Destroy()
end
getgenv().JaccoderUIDestroy = destroy

print("[JaccoderUI] loaded - RightShift toggles the window, getgenv().JaccoderUIDestroy() unloads it.")
