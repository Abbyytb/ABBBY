--[[
	ROB RUSH  |  Jaccoder 5.6 Hub
	Game   : https://www.roblox.com/games/114707381191026/ROB-RUSH
	PlaceId: 114707381191026   (UniverseId 10792841833)

	Paste this whole file into your executor and execute it while in-game.
	Press RightShift to show/hide the menu. Drag the title bar to move it.

	Note: the game's own systems (cash, bag, safes) are server-side, so this hub
	uses movement (speed / jump / fly / noclip / teleport) plus auto-detected
	world objects. Names are matched loosely so it works even after updates.
]]

local Players = game:GetService("Players")
local Workspace = game:GetService("Workspace")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local CoreGui = game:GetService("CoreGui")

local LocalPlayer = Players.LocalPlayer

local CONFIG = {
	ToggleKey = Enum.KeyCode.RightShift,
	LootRange = 1500,      -- studs, how far away to look for objects
	LootLimit = 60,        -- how many nearest objects to highlight
	ScanInterval = 8,      -- seconds between automatic rescans
	MaxTeleportButtons = 12,
}

-- Names that usually mean "worth robbing" in a heist game.
-- Kept as whole-ish words: short keywords like "art" or "ring" would also match
-- generic part names such as "Part" and "Spring".
local LOOT_KEYWORDS = {
	"safe", "jewel", "case", "register", "cashier", "drawer", "loot", "gold",
	"diamond", "painting", "vault", "crate", "display", "stash", "money",
	"cash", "gem", "necklace", "laptop", "lootbag", "till",
}

-- Names that usually mean "place you want to stand at".
local POI_KEYWORDS = {
	"fence", "exchange", "cargo", "clean", "desk", "bank", "store", "shop",
	"police", "station", "garage", "trailer", "mansion", "dock", "boat",
	"bridge", "pawn", "auction", "sell", "buy", "hideout", "spawn", "trader",
}

------------------------------------------------------------------------------
-- STATE
------------------------------------------------------------------------------
local State = {
	WalkSpeed = 16,
	JumpPower = 50,
	InfJump = false,
	Noclip = false,
	AntiAfk = false,
	EspPlayers = false,
	EspLoot = false,
	Fly = false,
	FlySpeed = 60,
	SpeedDirty = false,
	JumpDirty = false,
}

local Connections = {}
local PlayerEsp = {}      -- [Player] = Highlight
local LootEsp = {}        -- [Instance] = Highlight
local NoclipSaved = {}    -- [BasePart] = true
local FlyConn = nil
local Registry = {}       -- { {inst, pos, kind, name}, ... }
local TargetGroups = {}   -- [name] = { pos, ... } sorted near -> far

------------------------------------------------------------------------------
-- HELPERS
------------------------------------------------------------------------------
local function new(cls: string, props: {[string]: any}?, parent: Instance?): any
	local obj: any = Instance.new(cls)
	for k, v in pairs(props or {}) do
		obj[k] = v
	end
	if parent then
		obj.Parent = parent
	end
	return obj
end

local function getChar()
	return LocalPlayer.Character
end

local function getHRP(): BasePart?
	local char = LocalPlayer.Character
	if not char then
		return nil
	end
	return char:FindFirstChild("HumanoidRootPart") :: BasePart?
end

local function getHum(): Humanoid?
	local char = LocalPlayer.Character
	if not char then
		return nil
	end
	return char:FindFirstChildOfClass("Humanoid") :: Humanoid?
end

local function lower(s)
	return string.lower(tostring(s))
end

local function containsAny(name, keywords)
	for _, kw in ipairs(keywords) do
		if string.find(name, kw, 1, true) then
			return true
		end
	end
	return false
end

local function instancePos(inst)
	if inst:IsA("BasePart") then
		return inst.Position
	end
	if inst:IsA("Model") then
		local ok, cf = pcall(function()
			return inst:GetPivot()
		end)
		if ok and cf then
			return cf.Position
		end
		local pp = inst.PrimaryPart or inst:FindFirstChildWhichIsA("BasePart")
		if pp then
			return pp.Position
		end
	end
	return nil
end

------------------------------------------------------------------------------
-- STATS (speed / jump)
------------------------------------------------------------------------------
local function applyStats()
	local hum = getHum()
	if not hum then
		return
	end
	if State.SpeedDirty then
		hum.WalkSpeed = State.WalkSpeed
	end
	if State.JumpDirty then
		pcall(function()
			hum.UseJumpPower = true
			hum.JumpPower = State.JumpPower
		end)
	end
end

table.insert(Connections, RunService.Heartbeat:Connect(function()
	if State.SpeedDirty or State.JumpDirty then
		applyStats()
	end
end))

------------------------------------------------------------------------------
-- INFINITE JUMP
------------------------------------------------------------------------------
table.insert(Connections, UserInputService.JumpRequest:Connect(function()
	if not State.InfJump then
		return
	end
	local hum = getHum()
	if hum then
		hum:ChangeState(Enum.HumanoidStateType.Jumping)
	end
end))

------------------------------------------------------------------------------
-- NOCLIP
------------------------------------------------------------------------------
local function noclipStep()
	local char = getChar()
	if not char then
		return
	end
	for _, d in ipairs(char:GetDescendants()) do
		if d:IsA("BasePart") then
			if d.CanCollide then
				NoclipSaved[d] = true
				d.CanCollide = false
			end
		end
	end
end

local function noclipRestore()
	for part in pairs(NoclipSaved) do
		if part and part.Parent then
			pcall(function()
				part.CanCollide = true
			end)
		end
	end
	table.clear(NoclipSaved)
end

table.insert(Connections, RunService.Stepped:Connect(function()
	if State.Noclip then
		noclipStep()
	end
end))

------------------------------------------------------------------------------
-- ANTI-AFK
------------------------------------------------------------------------------
if LocalPlayer.Idled then
	table.insert(Connections, LocalPlayer.Idled:Connect(function()
		if not State.AntiAfk then
			return
		end
		local vu = game:GetService("VirtualUser")
		pcall(function()
			vu:CaptureController()
			vu:ClickButton2(Vector2.new())
		end)
	end))
end

------------------------------------------------------------------------------
-- FLY
------------------------------------------------------------------------------
local function stopFly()
	if FlyConn then
		FlyConn:Disconnect()
		FlyConn = nil
	end
	local hrp = getHRP()
	if hrp then
		for _, n in ipairs({"JaccoderFlyVel", "JaccoderFlyGyro"}) do
			local o = hrp:FindFirstChild(n)
			if o then
				o:Destroy()
			end
		end
	end
end

local function startFly()
	local hrp = getHRP()
	local hum = getHum()
	if not hrp or not hum then
		return false
	end

	local vel = new("BodyVelocity", {
		Name = "JaccoderFlyVel",
		MaxForce = Vector3.new(1e5, 1e5, 1e5),
		Velocity = Vector3.zero,
		P = 1e4,
	}, hrp)

	local gyro = new("BodyGyro", {
		Name = "JaccoderFlyGyro",
		MaxTorque = Vector3.new(1e5, 1e5, 1e5),
		P = 5000,
		D = 200,
		CFrame = hrp.CFrame,
	}, hrp)

	FlyConn = RunService.RenderStepped:Connect(function()
		local c = getChar()
		local root = c and c:FindFirstChild("HumanoidRootPart")
		local h = c and c:FindFirstChildOfClass("Humanoid")
		if not root or not h then
			return
		end
		if vel.Parent ~= root then
			vel.Parent = root
		end
		if gyro.Parent ~= root then
			gyro.Parent = root
		end

		local cam = Workspace.CurrentCamera
		local dir = h.MoveDirection
		if dir.Magnitude > 0 then
			dir = dir.Unit
		end

		local up = 0
		if UserInputService:IsKeyDown(Enum.KeyCode.Space) then
			up = up + 1
		end
		if UserInputService:IsKeyDown(Enum.KeyCode.LeftControl) or UserInputService:IsKeyDown(Enum.KeyCode.C) then
			up = up - 1
		end

		local move = dir * State.FlySpeed + Vector3.new(0, up * State.FlySpeed, 0)
		vel.Velocity = move
		if cam then
			gyro.CFrame = CFrame.new(root.Position, root.Position + cam.CFrame.LookVector)
		end
	end)

	return true
end

local function setFly(on)
	if on then
		if startFly() then
			State.Fly = true
		else
			State.Fly = false
		end
	else
		stopFly()
		State.Fly = false
	end
end

------------------------------------------------------------------------------
-- SCAN WORLD (find safes / stores / points of interest)
------------------------------------------------------------------------------
local function scanWorld()
	local hrp = getHRP()
	local origin = hrp and hrp.Position or Vector3.zero
	local char = getChar()

	local found = {}
	local seen = {}

	for _, d in ipairs(Workspace:GetDescendants()) do
		if (d:IsA("BasePart") or d:IsA("Model")) and not seen[d] then
			local ok, skip = pcall(function()
				return char ~= nil and d:IsDescendantOf(char)
			end)
			if not ok or not skip then
				local n = lower(d.Name)
				local kind = nil
				if containsAny(n, LOOT_KEYWORDS) then
					kind = "loot"
				elseif containsAny(n, POI_KEYWORDS) then
					kind = "poi"
				end
				if kind then
					local pos = instancePos(d)
					if pos then
						local dist = (pos - origin).Magnitude
						if dist <= CONFIG.LootRange then
							seen[d] = true
							table.insert(found, {
								inst = d,
								pos = pos,
								kind = kind,
								name = d.Name,
								dist = dist,
							})
						end
					end
				end
			end
		end
	end

	table.sort(found, function(a, b)
		return a.dist < b.dist
	end)

	Registry = {}
	TargetGroups = {}

	for i, entry in ipairs(found) do
		if i > CONFIG.LootLimit then
			break
		end
		table.insert(Registry, entry)
	end

	for _, entry in ipairs(found) do
		local g = TargetGroups[entry.name]
		if not g then
			g = {}
			TargetGroups[entry.name] = g
		end
		if #g < 6 then
			table.insert(g, entry.pos)
		end
	end
end

------------------------------------------------------------------------------
-- ESP
------------------------------------------------------------------------------
local function clearLootEsp()
	for inst, hl in pairs(LootEsp) do
		if hl then
			hl:Destroy()
		end
		LootEsp[inst] = nil
	end
	table.clear(LootEsp)
end

local function refreshLootEsp()
	clearLootEsp()
	if not State.EspLoot then
		return
	end
	for _, entry in ipairs(Registry) do
		local inst = entry.inst
		if inst and inst.Parent then
			local color = entry.kind == "loot" and Color3.fromRGB(255, 200, 60) or Color3.fromRGB(80, 200, 255)
			local ok, hl = pcall(function()
				return new("Highlight", {
					Name = "JaccoderLootESP",
					Adornee = inst,
					FillColor = color,
					OutlineColor = Color3.fromRGB(255, 255, 255),
					FillTransparency = 0.65,
					OutlineTransparency = 0.1,
					DepthMode = Enum.HighlightDepthMode.AlwaysOnTop,
				}, inst)
			end)
			if ok and hl then
				LootEsp[inst] = hl
			end
		end
	end
end

local function refreshPlayerEsp()
	for plr, hl in pairs(PlayerEsp) do
		local char = plr.Character
		if plr.Parent == nil or not State.EspPlayers or not char then
			if hl then
				hl:Destroy()
			end
			PlayerEsp[plr] = nil
		elseif hl.Parent ~= char then
			hl:Destroy()
			PlayerEsp[plr] = nil
		end
	end

	if not State.EspPlayers then
		return
	end

	for _, plr in ipairs(Players:GetPlayers()) do
		if plr ~= LocalPlayer and plr.Character and not PlayerEsp[plr] then
			local ok, hl = pcall(function()
				return new("Highlight", {
					Name = "JaccoderPlayerESP",
					Adornee = plr.Character,
					FillColor = Color3.fromRGB(255, 70, 70),
					OutlineColor = Color3.fromRGB(255, 255, 255),
					FillTransparency = 0.55,
					OutlineTransparency = 0,
					DepthMode = Enum.HighlightDepthMode.AlwaysOnTop,
				}, plr.Character)
			end)
			if ok and hl then
				PlayerEsp[plr] = hl
			end
		end
	end
end

table.insert(Connections, RunService.Heartbeat:Connect(function()
	refreshPlayerEsp()
end))

------------------------------------------------------------------------------
-- TELEPORT
------------------------------------------------------------------------------
local function teleportTo(pos)
	local char = getChar()
	local hum = getHum()
	if not char or not hum or not pos then
		return false
	end
	pcall(function()
		hum.Sit = false
	end)
	local target = CFrame.new(pos + Vector3.new(0, 4, 0))
	local ok = pcall(function()
		char:PivotTo(target)
	end)
	if not ok then
		local hrp = getHRP()
		if hrp then
			hrp.CFrame = target
		end
	end
	return true
end

local function nearestOfKind(kind, maxDist)
	local hrp = getHRP()
	if not hrp then
		return nil
	end
	local origin = hrp.Position
	local best, bestDist = nil, math.huge
	for _, entry in ipairs(Registry) do
		if entry.kind == kind then
			local d = (entry.pos - origin).Magnitude
			if d < bestDist then
				best, bestDist = entry, d
			end
		end
	end
	if best and (not maxDist or bestDist <= maxDist) then
		return best
	end
	return nil
end

------------------------------------------------------------------------------
-- DRAGGABLE UI
------------------------------------------------------------------------------
local ScreenGui = CoreGui:FindFirstChild("JaccoderRobRushHub")
if ScreenGui then
	ScreenGui:Destroy()
end

local guiParent = CoreGui
if not pcall(function()
	return CoreGui.Parent
end) then
	guiParent = LocalPlayer:WaitForChild("PlayerGui")
end

ScreenGui = new("ScreenGui", {
	Name = "JaccoderRobRushHub",
	ResetOnSpawn = false,
	ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
	IgnoreGuiInset = true,
}, guiParent)

local Main = new("Frame", {
	Name = "Main",
	Size = UDim2.fromOffset(280, 470),
	Position = UDim2.new(1, -300, 0, 90),
	BackgroundColor3 = Color3.fromRGB(20, 22, 28),
	BorderSizePixel = 0,
	Visible = true,
}, ScreenGui)

new("UICorner", {CornerRadius = UDim.new(0, 8)}, Main)
new("UIStroke", {Color = Color3.fromRGB(70, 130, 255), Thickness = 1.5}, Main)

local TitleBar = new("Frame", {
	Name = "TitleBar",
	Size = UDim2.new(1, 0, 0, 34),
	BackgroundColor3 = Color3.fromRGB(30, 34, 44),
	BorderSizePixel = 0,
}, Main)
new("UICorner", {CornerRadius = UDim.new(0, 8)}, TitleBar)

new("TextLabel", {
	Size = UDim2.new(1, -40, 1, 0),
	Position = UDim2.fromOffset(10, 0),
	BackgroundTransparency = 1,
	Font = Enum.Font.GothamBold,
	TextSize = 14,
	TextColor3 = Color3.fromRGB(120, 170, 255),
	TextXAlignment = Enum.TextXAlignment.Left,
	Text = "ROB RUSH  |  Jaccoder 5.6",
}, TitleBar)

local CloseBtn = new("TextButton", {
	Size = UDim2.fromOffset(26, 26),
	Position = UDim2.new(1, -30, 0, 4),
	BackgroundColor3 = Color3.fromRGB(60, 30, 30),
	BorderSizePixel = 0,
	Font = Enum.Font.GothamBold,
	TextSize = 14,
	TextColor3 = Color3.fromRGB(255, 140, 140),
	Text = "X",
}, TitleBar)
new("UICorner", {CornerRadius = UDim.new(0, 6)}, CloseBtn)

local Body = new("ScrollingFrame", {
	Name = "Body",
	Size = UDim2.new(1, -12, 1, -42),
	Position = UDim2.fromOffset(6, 38),
	BackgroundTransparency = 1,
	BorderSizePixel = 0,
	ScrollBarThickness = 4,
	ScrollBarImageColor3 = Color3.fromRGB(90, 120, 200),
	CanvasSize = UDim2.new(0, 0, 0, 0),
	AutomaticCanvasSize = Enum.AutomaticSize.Y,
}, Main)
new("UIPadding", {PaddingRight = UDim.new(0, 4)}, Body)

local cursor = 0
local function place(h, gap)
	local y = cursor
	cursor = cursor + h + (gap or 6)
	return y
end

------ widget builders --------------------------------------------------------
local function addSection(text)
	local y = place(22, 4)
	new("TextLabel", {
		Size = UDim2.new(1, 0, 0, 22),
		Position = UDim2.new(0, 0, 0, y),
		BackgroundTransparency = 1,
		Font = Enum.Font.GothamBold,
		TextSize = 12,
		TextColor3 = Color3.fromRGB(255, 190, 60),
		TextXAlignment = Enum.TextXAlignment.Left,
		Text = text,
	}, Body)
end

local function addButton(text, height, callback)
	local y = place(height)
	local btn = new("TextButton", {
		Size = UDim2.new(1, 0, 0, height),
		Position = UDim2.new(0, 0, 0, y),
		BackgroundColor3 = Color3.fromRGB(38, 44, 60),
		BorderSizePixel = 0,
		Font = Enum.Font.GothamMedium,
		TextSize = 13,
		TextColor3 = Color3.fromRGB(235, 240, 255),
		Text = text,
	}, Body)
	new("UICorner", {CornerRadius = UDim.new(0, 6)}, btn)
	btn.MouseButton1Click:Connect(function()
		local ok, err = pcall(callback, btn)
		if not ok then
			warn("[Jaccoder] " .. tostring(err))
		end
	end)
	return btn
end

local function addButtonRow(textA, cbA, textB, cbB, height)
	local y = place(height)
	local row = new("Frame", {
		Size = UDim2.new(1, 0, 0, height),
		Position = UDim2.new(0, 0, 0, y),
		BackgroundTransparency = 1,
	}, Body)
	local layout = new("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		Padding = UDim.new(0, 6),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}, row)
	local function mk(text, cb, order)
		local b = new("TextButton", {
			Size = UDim2.new(0.5, -3, 1, 0),
			BackgroundColor3 = Color3.fromRGB(38, 44, 60),
			BorderSizePixel = 0,
			Font = Enum.Font.GothamMedium,
			TextSize = 13,
			TextColor3 = Color3.fromRGB(235, 240, 255),
			Text = text,
			LayoutOrder = order,
		}, row)
		new("UICorner", {CornerRadius = UDim.new(0, 6)}, b)
		b.MouseButton1Click:Connect(function()
			local ok, err = pcall(cb)
			if not ok then
				warn("[Jaccoder] " .. tostring(err))
			end
		end)
		return b
	end
	mk(textA, cbA, 1)
	mk(textB, cbB, 2)
	return layout
end

local function addToggle(stateKey, label, initial, callback)
	local btn = addButton("", 30, function() end)
	local function paint()
		btn.Text = (State[stateKey] and "[ ON ]  " or "[ OFF ]  ") .. label
		if State[stateKey] then
			btn.BackgroundColor3 = Color3.fromRGB(40, 110, 70)
		else
			btn.BackgroundColor3 = Color3.fromRGB(38, 44, 60)
		end
	end
	btn.MouseButton1Click:Connect(function()
		State[stateKey] = not State[stateKey]
		local ok, err = pcall(callback, State[stateKey])
		if not ok then
			warn("[Jaccoder] " .. tostring(err))
		end
		paint()
	end)
	paint()
	return btn
end

local function addSlider(label, min, max, value, callback)
	local y = place(46)
	local holder = new("Frame", {
		Size = UDim2.new(1, 0, 0, 46),
		Position = UDim2.new(0, 0, 0, y),
		BackgroundColor3 = Color3.fromRGB(28, 32, 42),
		BorderSizePixel = 0,
	}, Body)
	new("UICorner", {CornerRadius = UDim.new(0, 6)}, holder)

	local title = new("TextLabel", {
		Size = UDim2.new(1, -12, 0, 20),
		Position = UDim2.fromOffset(8, 2),
		BackgroundTransparency = 1,
		Font = Enum.Font.GothamMedium,
		TextSize = 12,
		TextColor3 = Color3.fromRGB(220, 228, 245),
		TextXAlignment = Enum.TextXAlignment.Left,
		Text = label .. ": " .. tostring(value),
	}, holder)

	local track = new("Frame", {
		Size = UDim2.new(1, -16, 0, 6),
		Position = UDim2.new(0, 8, 0, 30),
		BackgroundColor3 = Color3.fromRGB(60, 68, 88),
		BorderSizePixel = 0,
	}, holder)
	new("UICorner", {CornerRadius = UDim.new(1, 0)}, track)

	local fill = new("Frame", {
		Size = UDim2.new(0, 0, 1, 0),
		BackgroundColor3 = Color3.fromRGB(80, 140, 255),
		BorderSizePixel = 0,
	}, track)
	new("UICorner", {CornerRadius = UDim.new(1, 0)}, fill)

	local function setValue(v, fire)
		v = math.clamp(math.floor(v + 0.5), min, max)
		title.Text = label .. ": " .. tostring(v)
		local alpha = (v - min) / math.max(max - min, 1)
		fill.Size = UDim2.new(alpha, 0, 1, 0)
		if fire then
			local ok, err = pcall(callback, v)
			if not ok then
				warn("[Jaccoder] " .. tostring(err))
			end
		end
	end

	setValue(value, false)

	local dragging = false
	local function fromX(x)
		local abs = track.AbsolutePosition.X
		local size = track.AbsoluteSize.X
		if size <= 0 then
			return
		end
		setValue(min + ((x - abs) / size) * (max - min), true)
	end

	track.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			dragging = true
			fromX(input.Position.X)
		end
	end)
	track.InputEnded:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			dragging = false
		end
	end)
	table.insert(Connections, UserInputService.InputChanged:Connect(function(input)
		if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
			fromX(input.Position.X)
		end
	end))

	return holder
end

------ drag + close -----------------------------------------------------------
do
	local dragging = false
	local dragStart, startPos
	TitleBar.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			dragging = true
			dragStart = input.Position
			startPos = Main.Position
		end
	end)
	table.insert(Connections, UserInputService.InputChanged:Connect(function(input)
		if dragging and input.UserInputType == Enum.UserInputType.MouseMovement then
			local delta = input.Position - dragStart
			Main.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + delta.X, startPos.Y.Scale, startPos.Y.Offset + delta.Y)
		end
	end))
	table.insert(Connections, UserInputService.InputEnded:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			dragging = false
		end
	end))
	CloseBtn.MouseButton1Click:Connect(function()
		Main.Visible = false
	end)
	table.insert(Connections, UserInputService.InputBegan:Connect(function(input, processed)
		if processed then
			return
		end
		if input.KeyCode == CONFIG.ToggleKey then
			Main.Visible = not Main.Visible
		end
	end))
end

------------------------------------------------------------------------------
-- BUILD MENU
------------------------------------------------------------------------------
addSection("MOVEMENT")
addSlider("Walk Speed", 16, 300, State.WalkSpeed, function(v)
	State.WalkSpeed = v
	State.SpeedDirty = true
	applyStats()
end)
addSlider("Jump Power", 50, 400, State.JumpPower, function(v)
	State.JumpPower = v
	State.JumpDirty = true
	applyStats()
end)
addToggle("InfJump", "Infinite Jump", false, function() end)
addToggle("Noclip", "Noclip", false, function(on)
	if not on then
		noclipRestore()
	end
end)
addToggle("AntiAfk", "Anti-AFK", false, function() end)

addSection("FLY  (WASD + Space / Ctrl)")
addToggle("Fly", "Fly", false, function(on)
	setFly(on)
end)
addSlider("Fly Speed", 20, 400, State.FlySpeed, function(v)
	State.FlySpeed = v
end)

addSection("ESP")
addToggle("EspPlayers", "Player ESP", false, function()
	refreshPlayerEsp()
end)
addToggle("EspLoot", "Loot / POI ESP", false, function()
	refreshLootEsp()
end)

addSection("TELEPORT")
addButtonRow("Nearest Loot", function()
	local e = nearestOfKind("loot")
	if e and teleportTo(e.pos) then
		warn("[Jaccoder] Teleported to " .. e.name)
	end
end, "Nearest POI", function()
	local e = nearestOfKind("poi")
	if e and teleportTo(e.pos) then
		warn("[Jaccoder] Teleported to " .. e.name)
	end
end, 30)

local TargetHolder = new("ScrollingFrame", {
	Size = UDim2.new(1, 0, 0, 170),
	Position = UDim2.new(0, 0, 0, place(170, 4)),
	BackgroundColor3 = Color3.fromRGB(24, 28, 36),
	BorderSizePixel = 0,
	ScrollBarThickness = 3,
	CanvasSize = UDim2.new(0, 0, 0, 0),
	AutomaticCanvasSize = Enum.AutomaticSize.Y,
}, Body)
new("UICorner", {CornerRadius = UDim.new(0, 6)}, TargetHolder)
new("UIListLayout", {
	Padding = UDim.new(0, 4),
	SortOrder = Enum.SortOrder.LayoutOrder,
}, TargetHolder)

local TargetInfo = new("TextLabel", {
	Size = UDim2.new(1, 0, 0, 18),
	Position = UDim2.new(0, 0, 0, 0),
	BackgroundTransparency = 1,
	Font = Enum.Font.Gotham,
	TextSize = 11,
	TextColor3 = Color3.fromRGB(160, 170, 190),
	TextXAlignment = Enum.TextXAlignment.Left,
	Text = "Scanning world...",
	LayoutOrder = -1,
}, TargetHolder)

local function rebuildTargetButtons()
	for _, c in ipairs(TargetHolder:GetChildren()) do
		if c:IsA("TextButton") then
			c:Destroy()
		end
	end

	local names = {}
	for name in pairs(TargetGroups) do
		table.insert(names, name)
	end
	table.sort(names)

	TargetInfo.Text = "Found " .. tostring(#Registry) .. " nearby objects, " .. tostring(#names) .. " name types"
	TargetInfo.LayoutOrder = -1

	local shown = 0
	for _, name in ipairs(names) do
		if shown >= CONFIG.MaxTeleportButtons then
			break
		end
		local list = TargetGroups[name]
		shown = shown + 1
		local btn = new("TextButton", {
			Size = UDim2.new(1, 0, 0, 26),
			BackgroundColor3 = Color3.fromRGB(34, 40, 54),
			BorderSizePixel = 0,
			Font = Enum.Font.Gotham,
			TextSize = 12,
			TextColor3 = Color3.fromRGB(210, 220, 240),
			Text = "TP  " .. name .. "  (x" .. tostring(#list) .. ")",
			LayoutOrder = shown,
		}, TargetHolder)
		new("UICorner", {CornerRadius = UDim.new(0, 5)}, btn)
		local index = 1
		btn.MouseButton1Click:Connect(function()
			local pos = list[index]
			if pos then
				teleportTo(pos)
			end
			index = index + 1
			if index > #list then
				index = 1
			end
		end)
	end
end

addButton("Rescan World  (Teleport list + Loot ESP)", 28, function()
	scanWorld()
	refreshLootEsp()
	rebuildTargetButtons()
end)

addSection("YOUR VALUES  (read-only)")
local ValuesLabel = new("TextLabel", {
	Size = UDim2.new(1, 0, 0, 60),
	Position = UDim2.new(0, 0, 0, place(60)),
	BackgroundColor3 = Color3.fromRGB(28, 32, 42),
	BorderSizePixel = 0,
	Font = Enum.Font.Code,
	TextSize = 12,
	TextColor3 = Color3.fromRGB(200, 230, 200),
	TextXAlignment = Enum.TextXAlignment.Left,
	TextYAlignment = Enum.TextYAlignment.Top,
	TextWrapped = true,
	Text = "reading...",
	AutomaticSize = Enum.AutomaticSize.Y,
}, Body)
new("UIPadding", {PaddingLeft = UDim.new(0, 6), PaddingTop = UDim.new(0, 4), PaddingRight = UDim.new(0, 6), PaddingBottom = UDim.new(0, 4)}, ValuesLabel)
new("UICorner", {CornerRadius = UDim.new(0, 6)}, ValuesLabel)

local function readValues()
	local out = {}
	local function walk(inst, prefix, depth)
		if depth > 2 then
			return
		end
		for _, c in ipairs(inst:GetChildren()) do
			if #out >= 12 then
				return
			end
			if c:IsA("ValueBase") then
				local t = typeof(c.Value)
				if t == "number" or t == "string" then
					table.insert(out, prefix .. c.Name .. " = " .. tostring(c.Value))
				end
			elseif c:IsA("Folder") or c:IsA("Configuration") then
				walk(c, prefix .. c.Name .. ".", depth + 1)
			end
		end
	end
	walk(LocalPlayer, "", 0)
	if #out == 0 then
		return "No values exposed on the player."
	end
	return table.concat(out, "\n")
end

addSection("EXTRAS")
addButton("Copy Remote List to Console", 28, function()
	local remotes = {}
	for _, d in ipairs(game:GetDescendants()) do
		if d:IsA("RemoteEvent") or d:IsA("RemoteFunction") or d:IsA("UnreliableRemoteEvent") then
			local path = d:GetFullName()
			if not string.find(path, "PlayerGui", 1, true) and not string.find(path, "Jaccoder", 1, true) then
				table.insert(remotes, path)
			end
		end
	end
	print("[Jaccoder] " .. tostring(#remotes) .. " remotes:")
	for _, line in ipairs(remotes) do
		print("  " .. line)
	end
end)

addButton("Unload Hub", 28, function()
	for _, c in ipairs(Connections) do
		pcall(function()
			c:Disconnect()
		end)
	end
	table.clear(Connections)
	stopFly()
	noclipRestore()
	clearLootEsp()
	for _, hl in pairs(PlayerEsp) do
		pcall(function()
			hl:Destroy()
		end)
	end
	table.clear(PlayerEsp)
	ScreenGui:Destroy()
end)

------------------------------------------------------------------------------
-- LOOPS
------------------------------------------------------------------------------
-- re-attach to the character after respawn
local function onCharacter(char)
	char:WaitForChild("Humanoid")
	if State.Fly then
		task.wait(0.2)
		stopFly()
		startFly()
	end
	applyStats()
end

LocalPlayer.CharacterAdded:Connect(onCharacter)
if LocalPlayer.Character then
	task.spawn(onCharacter, LocalPlayer.Character)
end

task.spawn(function()
	while ScreenGui.Parent do
		pcall(function()
			ValuesLabel.Text = readValues()
		end)
		pcall(function()
			applyStats()
		end)
		task.wait(1)
	end
end)

task.spawn(function()
	while ScreenGui.Parent do
		pcall(function()
			scanWorld()
			refreshLootEsp()
			rebuildTargetButtons()
		end)
		task.wait(CONFIG.ScanInterval)
	end
end)

print("[Jaccoder] ROB RUSH hub loaded. Press RightShift to toggle the menu.")
