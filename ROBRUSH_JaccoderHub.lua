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
	-- Anti-cheat bypass: keeps movement numbers human-ish and throttles teleports.
	MaxSafeWalkSpeed = 120,
	MaxSafeJumpPower = 150,
	TeleportCooldown = 0.4,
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
	EspBoxes = true,
	EspSkeleton = false,
	EspTracers = false,
	Fly = false,
	FlySpeed = 60,
	SpeedDirty = false,
	JumpDirty = false,
	-- aimbot
	Aimbot = false,
	AimbotHold = false,      -- aim only while LeftAlt is held
	AimbotKey = false,       -- true while LeftAlt is down
	AimbotShowFov = true,
	AimbotFov = 60,
	AimbotSmooth = 0.25,
	AimbotTeamCheck = true,
	AimbotWallCheck = false,
	LastTeleport = 0,
}

local Connections = {}
local PlayerEsp = {}      -- [Player] = Highlight
local EspDraw = {}        -- [Player] = { box = Frame, name = TextLabel, tracer = Frame, skel = { Frame } }
local LootEsp = {}        -- [Instance] = Highlight
local NoclipSaved = {}    -- [BasePart] = true
local FlyConn = nil
local AimConn = nil
local Registry = {}       -- { {inst, pos, kind, name}, ... }
local TargetGroups = {}   -- [name] = { pos, ... } sorted near -> far

------------------------------------------------------------------------------
-- HELPERS
------------------------------------------------------------------------------
local function new(cls: string, props: {[string]: any}?, parent: Instance?): any
	local obj: any = Instance.new(cls)
	for k, v in pairs(props or {}) do
		local ok, err = pcall(function()
			obj[k] = v
		end)
		if not ok then
			warn("[Jaccoder] " .. cls .. "." .. tostring(k) .. " rejected: " .. tostring(err))
		end
	end
	if parent then
		local ok, err = pcall(function()
			obj.Parent = parent
		end)
		if not ok then
			warn("[Jaccoder] " .. cls .. ".Parent rejected: " .. tostring(err))
		end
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
		-- clamped so the value stays inside what the game's anti-cheat tolerates
		hum.WalkSpeed = math.min(State.WalkSpeed, CONFIG.MaxSafeWalkSpeed)
	end
	if State.JumpDirty then
		pcall(function()
			hum.UseJumpPower = true
			hum.JumpPower = math.min(State.JumpPower, CONFIG.MaxSafeJumpPower)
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

local ensureEspDraw, clearEspDraws   -- defined below, used by refreshPlayerEsp

local function refreshPlayerEsp()
	for plr, hl in pairs(PlayerEsp) do
		local char = plr.Character
		if plr.Parent == nil or not State.EspPlayers or not char or hl.Parent == nil then
			if hl and hl.Parent then
				hl:Destroy()
			end
			PlayerEsp[plr] = nil
		elseif hl.Adornee ~= char then
			hl.Adornee = char
		end
	end

	local drawing = State.EspPlayers and (State.EspBoxes or State.EspSkeleton or State.EspTracers)
	if not drawing then
		clearEspDraws()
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
					FillColor = ESP_COLORS.player,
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
		if drawing and plr ~= LocalPlayer and plr.Character then
			ensureEspDraw(plr)
		end
	end
end

local ESP_COLORS = {
	loot = Color3.fromRGB(255, 200, 60),
	poi = Color3.fromRGB(80, 200, 255),
	player = Color3.fromRGB(255, 70, 70),
	name = Color3.fromRGB(255, 235, 235),
	tracer = Color3.fromRGB(255, 120, 120),
	skeleton = Color3.fromRGB(120, 255, 160),
}

local R15_BONES = {
	{"Head", "UpperTorso"}, {"UpperTorso", "LowerTorso"},
	{"UpperTorso", "LeftUpperArm"}, {"LeftUpperArm", "LeftLowerArm"}, {"LeftLowerArm", "LeftHand"},
	{"UpperTorso", "RightUpperArm"}, {"RightUpperArm", "RightLowerArm"}, {"RightLowerArm", "RightHand"},
	{"LowerTorso", "LeftUpperLeg"}, {"LeftUpperLeg", "LeftLowerLeg"}, {"LeftLowerLeg", "LeftFoot"},
	{"LowerTorso", "RightUpperLeg"}, {"RightUpperLeg", "RightLowerLeg"}, {"RightLowerLeg", "RightFoot"},
}
local R6_BONES = {
	{"Head", "Torso"}, {"Torso", "Left Arm"}, {"Torso", "Right Arm"},
	{"Torso", "Left Leg"}, {"Torso", "Right Leg"},
}
local SKELETON_BONES = R15_BONES   -- active list, switched to R6_BONES when the rig has no UpperTorso

--------------------------------------
-- 2D player ESP drawings (boxes / skeleton / tracers)
--------------------------------------
local function espPart(char, name)
	local p = char:FindFirstChild(name)
	if p and p:IsA("BasePart") then
		return p
	end
	return nil
end

local function charRig(char)
	if espPart(char, "UpperTorso") then
		return R15_BONES
	end
	if espPart(char, "Torso") then
		return R6_BONES
	end
	return nil
end

local function charBounds(char)
	local minX, minY, minZ = math.huge, math.huge, math.huge
	local maxX, maxY, maxZ = -math.huge, -math.huge, -math.huge
	local count = 0
	for _, d in ipairs(char:GetDescendants()) do
		if d:IsA("BasePart") and typeof(d.Size) == "Vector3" then
			local p, s = d.Position, d.Size
			local hx, hy, hz = s.X * 0.5, s.Y * 0.5, s.Z * 0.5
			minX = math.min(minX, p.X - hx)
			maxX = math.max(maxX, p.X + hx)
			minY = math.min(minY, p.Y - hy)
			maxY = math.max(maxY, p.Y + hy)
			minZ = math.min(minZ, p.Z - hz)
			maxZ = math.max(maxZ, p.Z + hz)
			count = count + 1
		end
	end
	if count == 0 then
		local head = espPart(char, "Head")
		local root = espPart(char, "HumanoidRootPart")
		if not root then
			return nil
		end
		local top = head and (head.Position.Y + 1) or (root.Position.Y + 3)
		minX, maxX = root.Position.X - 2, root.Position.X + 2
		maxY, minY = top, root.Position.Y - 3
		minZ, maxZ = root.Position.Z - 2, root.Position.Z + 2
	end
	return Vector3.new(minX, minY, minZ), Vector3.new(maxX, maxY, maxZ)
end

local function project(cam, pos)
	local ok, screen, onScreen = pcall(function()
		return cam:WorldToViewportPoint(pos)
	end)
	if ok and screen and screen.Z and screen.Z > 0 then
		return screen, onScreen ~= false
	end
	return nil, false
end

local function drawLine(frame, x1, y1, x2, y2)
	local dx, dy = x2 - x1, y2 - y1
	local len = math.sqrt(dx * dx + dy * dy)
	if len < 1 then
		frame.Visible = false
		return
	end
	frame.Visible = true
	frame.Position = UDim2.fromOffset(x1, y1)
	frame.Size = UDim2.fromOffset(len, 1)
	frame.Rotation = math.deg(math.atan2(dy, dx))
end

local EspLayer = nil      -- Frame the 2D ESP drawings live in (created with the GUI)
local FovCircle = nil     -- aimbot FOV ring (created with the GUI)

function ensureEspDraw(plr)
	local d = EspDraw[plr]
	if d then
		return d
	end
	if not EspLayer then
		return nil
	end
	d = {
		box = new("Frame", {
			Name = "EspBox_" .. plr.Name,
			AnchorPoint = Vector2.new(0, 0),
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			Visible = false,
		}, EspLayer),
		name = new("TextLabel", {
			Name = "EspName_" .. plr.Name,
			AnchorPoint = Vector2.new(0.5, 1),
			BackgroundTransparency = 1,
			Font = Enum.Font.GothamBold,
			TextSize = 12,
			TextColor3 = ESP_COLORS.name,
			TextStrokeTransparency = 0.4,
			Text = plr.Name,
			Visible = false,
		}, EspLayer),
		tracer = new("Frame", {
			Name = "EspTracer_" .. plr.Name,
			AnchorPoint = Vector2.new(0, 0.5),
			BackgroundColor3 = ESP_COLORS.tracer,
			BorderSizePixel = 0,
			Visible = false,
		}, EspLayer),
		skel = {},
		rig = nil,
	}
	new("UIStroke", {Color = ESP_COLORS.player, Thickness = 1.5, Transparency = 0.1}, d.box)
	for i = 1, #R15_BONES do
		d.skel[i] = new("Frame", {
			Name = "EspBone_" .. plr.Name .. "_" .. i,
			AnchorPoint = Vector2.new(0, 0.5),
			BackgroundColor3 = ESP_COLORS.skeleton,
			BorderSizePixel = 0,
			Visible = false,
		}, EspLayer)
	end
	EspDraw[plr] = d
	return d
end

local function destroyEspDraw(plr)
	local d = EspDraw[plr]
	if not d then
		return
	end
	pcall(function()
		d.box:Destroy()
		d.name:Destroy()
		d.tracer:Destroy()
		for _, f in ipairs(d.skel) do
			f:Destroy()
		end
	end)
	EspDraw[plr] = nil
end

function clearEspDraws()
	for plr in pairs(EspDraw) do
		destroyEspDraw(plr)
	end
	table.clear(EspDraw)
end

local function updateEspDraws()
	local cam = Workspace.CurrentCamera
	local showBox = State.EspPlayers and State.EspBoxes
	local showSkel = State.EspPlayers and State.EspSkeleton
	local showTracer = State.EspPlayers and State.EspTracers
	if not cam or not EspLayer then
		return
	end
	local vp = cam.ViewportSize
	local sw, sh = (vp and vp.X or 0), (vp and vp.Y or 0)

	for plr, d in pairs(EspDraw) do
		local char = plr.Character
		local hrp = char and char:FindFirstChild("HumanoidRootPart")
		local visible = (showBox or showSkel or showTracer) and char ~= nil and hrp ~= nil
		local screenMinX, screenMaxX, screenMinY, screenMaxY = 0, 0, 0, 0
		if visible then
			local minV, maxV = charBounds(char)
			if minV then
				local corners = {
					Vector3.new(minV.X, minV.Y, minV.Z), Vector3.new(minV.X, minV.Y, maxV.Z),
					Vector3.new(minV.X, maxV.Y, minV.Z), Vector3.new(minV.X, maxV.Y, maxV.Z),
					Vector3.new(maxV.X, minV.Y, minV.Z), Vector3.new(maxV.X, minV.Y, maxV.Z),
					Vector3.new(maxV.X, maxV.Y, minV.Z), Vector3.new(maxV.X, maxV.Y, maxV.Z),
				}
				screenMinX, screenMinY = math.huge, math.huge
				screenMaxX, screenMaxY = -math.huge, -math.huge
				local any = false
				for _, c in ipairs(corners) do
					local s, on = project(cam, c)
					if s then
						any = true
						screenMinX = math.min(screenMinX, s.X)
						screenMaxX = math.max(screenMaxX, s.X)
						screenMinY = math.min(screenMinY, s.Y)
						screenMaxY = math.max(screenMaxY, s.Y)
					end
				end
				if not any then
					visible = false
				elseif sw > 0 and sh > 0 then
					-- keep the box on screen while any part of the character is in view
					if screenMaxX < 0 or screenMinX > sw or screenMaxY < 0 or screenMinY > sh then
						visible = false
					end
				end
			else
				visible = false
			end
		end

		if not visible then
			d.box.Visible = false
			d.name.Visible = false
			d.tracer.Visible = false
			for _, f in ipairs(d.skel) do
				f.Visible = false
			end
			continue
		end

		local boxW = math.max(screenMaxX - screenMinX, 1)
		local boxH = math.max(screenMaxY - screenMinY, 1)

		if showBox then
			d.box.Visible = true
			d.box.Position = UDim2.fromOffset(screenMinX, screenMinY)
			d.box.Size = UDim2.fromOffset(boxW, boxH)
			-- Health bar / name tag above the box
			d.name.Visible = true
			d.name.Position = UDim2.fromOffset(screenMinX + boxW * 0.5, screenMinY - 2)
			local dist = (hrp.Position - (getHRP() and getHRP().Position or hrp.Position)).Magnitude
			d.name.Text = string.format("%s  [%d]", plr.Name, math.floor(dist + 0.5))
		else
			d.box.Visible = false
			d.name.Visible = false
		end

		if showTracer then
			d.tracer.Visible = true
			drawLine(d.tracer, sw * 0.5, sh, screenMinX + boxW * 0.5, screenMaxY)
		else
			d.tracer.Visible = false
		end

		if showSkel then
			local rig = charRig(char)
			local skel = d.skel
			if rig then
				for i, f in ipairs(skel) do
					local bone = rig[i]
					if bone then
						local a = espPart(char, bone[1])
						local b = espPart(char, bone[2])
						local pa = a and project(cam, a.Position)
						local pb = b and project(cam, b.Position)
						if pa and pb then
							drawLine(f, pa.X, pa.Y, pb.X, pb.Y)
						else
							f.Visible = false
						end
					else
						f.Visible = false
					end
				end
			else
				for _, f in ipairs(skel) do
					f.Visible = false
				end
			end
		else
			for _, f in ipairs(d.skel) do
				f.Visible = false
			end
		end
	end
end

table.insert(Connections, RunService.RenderStepped:Connect(function()
	pcall(updateEspDraws)
end))

table.insert(Connections, RunService.Heartbeat:Connect(function()
	refreshPlayerEsp()
end))

------------------------------------------------------------------------------
-- AIMBOT (camera, hold LeftAlt or the Aimbot toggle to stay on)
------------------------------------------------------------------------------
local function aimTarget()
	local cam = Workspace.CurrentCamera
	local myChar = getChar()
	if not cam then
		return nil
	end
	local camPos = cam.CFrame.Position
	local look = cam.CFrame.LookVector
	local halfFov = math.rad(State.AimbotFov * 0.5)

	local best, bestDot = nil, nil
	for _, plr in ipairs(Players:GetPlayers()) do
		if plr ~= LocalPlayer and plr.Character and plr.Character ~= myChar then
			local head = espPart(plr.Character, "Head") or plr.Character:FindFirstChildWhichIsA("BasePart")
			local hum = plr.Character:FindFirstChildOfClass("Humanoid")
			if head and (not hum or hum.Health > 0) then
				local allowed = true
				if State.AimbotTeamCheck then
					pcall(function()
						if LocalPlayer.Team ~= nil and plr.Team == LocalPlayer.Team then
							allowed = false
						end
					end)
				end
				if allowed then
					local to = head.Position - camPos
					local dist = to.Magnitude
					if dist > 0.1 then
						local dir = to / dist
						local dot = dir:Dot(look)
						if dot > 0 and math.acos(math.clamp(dot, -1, 1)) <= halfFov then
							local clear = true
							if State.AimbotWallCheck then
								pcall(function()
									local params = RaycastParams.new()
									params.FilterType = Enum.RaycastFilterType.Exclude
									params.FilterDescendantsInstances = {myChar, plr.Character}
									local hit = Workspace:Raycast(camPos, to, params)
									if hit then
										clear = false
									end
								end)
							end
							if clear and (not bestDot or dot > bestDot) then
								best, bestDot = head, dot
							end
						end
					end
				end
			end
		end
	end
	return best
end

local function aimEnabled()
	if not State.Aimbot then
		return false
	end
	if State.AimbotHold then
		return State.AimbotKey == true
	end
	return true
end

local function aimStep()
	local cam = Workspace.CurrentCamera
	if not cam then
		return
	end
	if FovCircle then
		local show = State.Aimbot and State.AimbotShowFov
		FovCircle.Visible = show
		if show then
			local vp = cam.ViewportSize
			local w, h = (vp and vp.X or 0), (vp and vp.Y or 0)
			local r = math.max(8, (w * 0.5) * math.tan(math.rad(State.AimbotFov * 0.5)) / math.max(math.tan(math.rad((cam.FieldOfView or 70) * 0.5)), 0.01))
			FovCircle.Position = UDim2.fromOffset(w * 0.5 - r, h * 0.5 - r)
			FovCircle.Size = UDim2.fromOffset(r * 2, r * 2)
		end
	end
	if not aimEnabled() then
		return
	end
	local target = aimTarget()
	if not target then
		return
	end
	local goal = CFrame.new(cam.CFrame.Position, target.Position)
	local alpha = math.clamp(State.AimbotSmooth, 0.02, 1)
	cam.CFrame = cam.CFrame:Lerp(goal, alpha)
end

if not AimConn then
	AimConn = RunService.RenderStepped:Connect(function()
		pcall(aimStep)
	end)
end

------------------------------------------------------------------------------
-- TELEPORT
------------------------------------------------------------------------------
local function teleportTo(pos)
	local char = getChar()
	local hum = getHum()
	if not char or not hum or not pos then
		return false
	end
	-- throttle so the server doesn't see a burst of impossible position jumps
	local now = os.clock()
	if now - State.LastTeleport < CONFIG.TeleportCooldown then
		return false
	end
	State.LastTeleport = now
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
local ScreenGui = nil
local guiParentName = "?"

-- Remove copies left over from a previous run (CoreGui is locked on some executors).
pcall(function()
	local old = CoreGui:FindFirstChild("JaccoderRobRushHub")
	if old then
		old:Destroy()
	end
end)
pcall(function()
	local pg = LocalPlayer:FindFirstChild("PlayerGui")
	local old = pg and pg:FindFirstChild("JaccoderRobRushHub")
	if old then
		old:Destroy()
	end
end)

local function makeGuiProps()
	return {
		Name = "JaccoderRobRushHub",
		ResetOnSpawn = false,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		IgnoreGuiInset = true,
	}
end

local function tryBuildGui(parent, label)
	if not parent then
		return false
	end
	local ok, gui = pcall(function()
		return new("ScreenGui", makeGuiProps(), parent)
	end)
	if ok and gui and gui.Parent == parent then
		ScreenGui = gui
		guiParentName = label
		return true
	end
	if gui then
		pcall(function()
			gui:Destroy()
		end)
	end
	return false
end

-- 1) executor-protected container, 2) CoreGui, 3) PlayerGui (always reachable)
pcall(function()
	local h = gethui and gethui()
	if h then
		tryBuildGui(h, "gethui")
	end
end)
if not ScreenGui then
	pcall(function()
		tryBuildGui(CoreGui, "CoreGui")
	end)
end
if not ScreenGui then
	pcall(function()
		tryBuildGui(LocalPlayer:WaitForChild("PlayerGui", 5), "PlayerGui")
	end)
end
do
	if not ScreenGui then
		warn("[Jaccoder] Could not create the GUI (no usable parent).")
		return
	end
end

if syn and syn.protect_gui then
	pcall(syn.protect_gui, ScreenGui)
end

print("[Jaccoder] GUI created in " .. guiParentName)

-- Build the whole UI in a protected block so a runtime error is reported instead
-- of leaving a half-built (empty) window with no explanation.
local __buildOk, __buildErr = pcall(function()

local ACCENT = Color3.fromRGB(0, 210, 255)
local BG_COLOR = Color3.fromRGB(16, 18, 26)
local ROW_COLOR = Color3.fromRGB(32, 38, 54)
local TEXT_MAIN = Color3.fromRGB(230, 236, 250)
local TEXT_DIM = Color3.fromRGB(150, 162, 188)

-- Window: header on top, horizontal tab strip under it, content area below.
local Main = new("Frame", {
	Name = "Main",
	Size = UDim2.fromOffset(420, 470),
	Position = UDim2.new(0, 40, 0, 60),
	BackgroundColor3 = BG_COLOR,
	BorderSizePixel = 0,
	Visible = true,
	ClipsDescendants = true,
	Active = true,
	ZIndex = 5,   -- keep the menu above the ESP layer (1) and FOV ring (2)
}, ScreenGui)
new("UICorner", {CornerRadius = UDim.new(0, 10)}, Main)
new("UIStroke", {Color = ACCENT, Thickness = 1.5, Transparency = 0.4}, Main)

local Header = new("Frame", {
	Name = "Header",
	Size = UDim2.new(1, 0, 0, 42),
	Position = UDim2.fromOffset(0, 0),
	BackgroundColor3 = Color3.fromRGB(24, 28, 40),
	BorderSizePixel = 0,
}, Main)

new("TextLabel", {
	Name = "Title",
	Size = UDim2.new(0, 220, 0, 20),
	Position = UDim2.fromOffset(14, 4),
	BackgroundTransparency = 1,
	Font = Enum.Font.GothamBold,
	TextSize = 15,
	TextColor3 = ACCENT,
	TextXAlignment = Enum.TextXAlignment.Left,
	Text = "JACCODER 5.6",
}, Header)

new("TextLabel", {
	Name = "SubTitle",
	Size = UDim2.new(0, 260, 0, 14),
	Position = UDim2.fromOffset(14, 23),
	BackgroundTransparency = 1,
	Font = Enum.Font.Gotham,
	TextSize = 10,
	TextColor3 = TEXT_DIM,
	TextXAlignment = Enum.TextXAlignment.Left,
	Text = "ROB RUSH  |  Press RightShift for menu",
}, Header)

new("Frame", {
	Name = "HeaderLine",
	Size = UDim2.new(1, -20, 0, 2),
	Position = UDim2.new(0, 10, 0, 40),
	BackgroundColor3 = ACCENT,
	BorderSizePixel = 0,
}, Header)

-- Close button is a sibling of the header, not a child, so dragging still works.
local CloseBtn = new("TextButton", {
	Name = "CloseBtn",
	Size = UDim2.fromOffset(28, 22),
	Position = UDim2.new(1, -36, 0, 7),
	BackgroundColor3 = Color3.fromRGB(70, 34, 40),
	BorderSizePixel = 0,
	Font = Enum.Font.GothamBold,
	TextSize = 13,
	TextColor3 = Color3.fromRGB(255, 150, 150),
	Text = "X",
	ZIndex = 6,
}, Main)
new("UICorner", {CornerRadius = UDim.new(0, 6)}, CloseBtn)

local TabStrip = new("Frame", {
	Name = "TabStrip",
	Size = UDim2.new(1, -24, 0, 30),
	Position = UDim2.new(0, 12, 0, 48),
	BackgroundTransparency = 1,
	BorderSizePixel = 0,
}, Main)

local Body = new("Frame", {
	Name = "Body",
	Size = UDim2.new(1, -24, 1, -92),
	Position = UDim2.new(0, 12, 0, 84),
	BackgroundTransparency = 1,
	BorderSizePixel = 0,
}, Main)

-- 2D ESP drawings live in their own full-screen layer under the GUI.
EspLayer = new("Frame", {
	Name = "JaccoderEspLayer",
	Size = UDim2.fromScale(1, 1),
	BackgroundTransparency = 1,
	BorderSizePixel = 0,
	Active = false,
	ClipsDescendants = false,
	ZIndex = 1,
}, ScreenGui)

FovCircle = new("Frame", {
	Name = "JaccoderFovCircle",
	AnchorPoint = Vector2.new(0, 0),
	BackgroundTransparency = 1,
	BorderSizePixel = 0,
	Visible = false,
	ZIndex = 2,
}, ScreenGui)
new("UICorner", {CornerRadius = UDim.new(1, 0)}, FovCircle)
new("UIStroke", {Color = Color3.fromRGB(90, 255, 140), Thickness = 1.5, Transparency = 0.25}, FovCircle)

-- Tab system: every tab owns a ScrollingFrame inside `Body`. `cursor` is the
-- next free Y inside the current tab and is saved per tab, so switching tabs
-- never overlaps widgets. Canvas sizes are set by hand (no AutomaticSize).
local tabs = {}
local CurrentTab = nil
local cursor = 0
local TabsContainer = Body   -- holds every tab's scrolling frame
local TAB_COUNT = 3          -- Main / ESP / Aimbot

local function setTab(tab)
	if not tab then
		return
	end
	for _, t in ipairs(tabs) do
		local on = (t == tab)
		t.frame.Visible = on
		t.button.BackgroundColor3 = on and Color3.fromRGB(0, 96, 132) or ROW_COLOR
		t.button.TextColor3 = on and Color3.fromRGB(255, 255, 255) or TEXT_DIM
	end
	Body = tab.frame
	CurrentTab = tab
	cursor = tab.cursor or 0
end

local function addTab(name)
	local order = #tabs + 1
	local btn = new("TextButton", {
		Name = "Tab_" .. name,
		Size = UDim2.new(1 / TAB_COUNT, -8, 1, 0),
		Position = UDim2.new((order - 1) / TAB_COUNT, 4, 0, 0),
		BackgroundColor3 = ROW_COLOR,
		BorderSizePixel = 0,
		Font = Enum.Font.GothamBold,
		TextSize = 12,
		TextColor3 = TEXT_DIM,
		Text = name,
	}, TabStrip)
	new("UICorner", {CornerRadius = UDim.new(0, 6)}, btn)

	local frame = new("ScrollingFrame", {
		Name = "Body_" .. name,
		Size = UDim2.new(1, 0, 1, 0),
		Position = UDim2.fromOffset(0, 0),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 4,
		ScrollBarImageColor3 = ACCENT,
		CanvasSize = UDim2.new(0, 0, 0, 0),
		Visible = false,
	}, TabsContainer)

	local tab = {name = name, button = btn, frame = frame, cursor = 0}
	table.insert(tabs, tab)
	btn.MouseButton1Click:Connect(function()
		setTab(tab)
	end)
	return tab
end

local function place(h, gap)
	local y = cursor
	cursor = cursor + h + (gap or 6)
	if CurrentTab then
		CurrentTab.cursor = cursor
		CurrentTab.frame.CanvasSize = UDim2.new(0, 0, 0, cursor + 10)
	end
	return y
end

------ widget builders --------------------------------------------------------
local function addSection(text)
	local y = place(22, 6)
	local holder = new("Frame", {
		Size = UDim2.new(1, 0, 0, 22),
		Position = UDim2.new(0, 0, 0, y),
		BackgroundTransparency = 1,
	}, Body)
	new("Frame", {
		Size = UDim2.fromOffset(3, 14),
		Position = UDim2.fromOffset(0, 4),
		BackgroundColor3 = ACCENT,
		BorderSizePixel = 0,
	}, holder)
	new("TextLabel", {
		Size = UDim2.new(1, -10, 1, 0),
		Position = UDim2.fromOffset(10, 0),
		BackgroundTransparency = 1,
		Font = Enum.Font.GothamBold,
		TextSize = 12,
		TextColor3 = ACCENT,
		TextXAlignment = Enum.TextXAlignment.Left,
		Text = text,
	}, holder)
end

local function addButton(text, height, callback)
	local y = place(height)
	local btn = new("TextButton", {
		Size = UDim2.new(1, 0, 0, height),
		Position = UDim2.new(0, 0, 0, y),
		BackgroundColor3 = ROW_COLOR,
		BorderSizePixel = 0,
		Font = Enum.Font.GothamMedium,
		TextSize = 13,
		TextColor3 = TEXT_MAIN,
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
	local function mk(text, cb, xPos)
		local b = new("TextButton", {
			Size = UDim2.new(0.5, -3, 1, 0),
			Position = UDim2.new(xPos, 3, 0, 0),
			BackgroundColor3 = ROW_COLOR,
			BorderSizePixel = 0,
			Font = Enum.Font.GothamMedium,
			TextSize = 13,
			TextColor3 = TEXT_MAIN,
			Text = text,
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
	mk(textA, cbA, 0)
	mk(textB, cbB, 0.5)
	return row
end

-- Toggle = full row button with a sliding switch on the right.
local function addToggle(stateKey, label, initial, callback)
	local y = place(32)
	local btn = new("TextButton", {
		Size = UDim2.new(1, 0, 0, 32),
		Position = UDim2.new(0, 0, 0, y),
		BackgroundColor3 = ROW_COLOR,
		BorderSizePixel = 0,
		Font = Enum.Font.GothamMedium,
		TextSize = 13,
		TextColor3 = TEXT_MAIN,
		TextXAlignment = Enum.TextXAlignment.Left,
		Text = label,
	}, Body)
	new("UICorner", {CornerRadius = UDim.new(0, 6)}, btn)
	new("UIPadding", {PaddingLeft = UDim.new(0, 10), PaddingRight = UDim.new(0, 52)}, btn)

	local sw = new("Frame", {
		Name = "Switch",
		Size = UDim2.fromOffset(36, 18),
		Position = UDim2.new(1, -46, 0.5, -9),
		BackgroundColor3 = Color3.fromRGB(50, 58, 80),
		BorderSizePixel = 0,
		Active = false,
	}, btn)
	new("UICorner", {CornerRadius = UDim.new(1, 0)}, sw)
	local knob = new("Frame", {
		Name = "Knob",
		Size = UDim2.fromOffset(14, 14),
		Position = UDim2.fromOffset(2, 2),
		BackgroundColor3 = Color3.fromRGB(220, 228, 245),
		BorderSizePixel = 0,
		Active = false,
	}, sw)
	new("UICorner", {CornerRadius = UDim.new(1, 0)}, knob)

	local function paint()
		local on = State[stateKey] and true or false
		sw.BackgroundColor3 = on and Color3.fromRGB(0, 170, 210) or Color3.fromRGB(50, 58, 80)
		knob.Position = on and UDim2.new(1, -16, 0, 2) or UDim2.fromOffset(2, 2)
		btn.TextColor3 = on and Color3.fromRGB(255, 255, 255) or TEXT_MAIN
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
	local y = place(48)
	local holder = new("Frame", {
		Size = UDim2.new(1, 0, 0, 48),
		Position = UDim2.new(0, 0, 0, y),
		BackgroundColor3 = ROW_COLOR,
		BorderSizePixel = 0,
	}, Body)
	new("UICorner", {CornerRadius = UDim.new(0, 6)}, holder)

	local title = new("TextLabel", {
		Size = UDim2.new(1, -70, 0, 20),
		Position = UDim2.fromOffset(10, 2),
		BackgroundTransparency = 1,
		Font = Enum.Font.GothamMedium,
		TextSize = 12,
		TextColor3 = TEXT_MAIN,
		TextXAlignment = Enum.TextXAlignment.Left,
		Text = label,
	}, holder)

	local valueLabel = new("TextLabel", {
		Size = UDim2.fromOffset(56, 20),
		Position = UDim2.new(1, -62, 0, 2),
		BackgroundTransparency = 1,
		Font = Enum.Font.GothamBold,
		TextSize = 12,
		TextColor3 = ACCENT,
		TextXAlignment = Enum.TextXAlignment.Right,
		Text = tostring(value),
	}, holder)

	local track = new("Frame", {
		Name = "Track",
		Size = UDim2.new(1, -20, 0, 6),
		Position = UDim2.new(0, 10, 0, 32),
		BackgroundColor3 = Color3.fromRGB(60, 68, 88),
		BorderSizePixel = 0,
	}, holder)
	new("UICorner", {CornerRadius = UDim.new(1, 0)}, track)

	local fill = new("Frame", {
		Name = "Fill",
		Size = UDim2.new(0, 0, 1, 0),
		Position = UDim2.fromOffset(0, 0),
		BackgroundColor3 = ACCENT,
		BorderSizePixel = 0,
		Active = false,
	}, track)
	new("UICorner", {CornerRadius = UDim.new(1, 0)}, fill)

	local knob = new("Frame", {
		Name = "Knob",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Size = UDim2.fromOffset(12, 12),
		Position = UDim2.new(0, 0, 0.5, 0),
		BackgroundColor3 = Color3.fromRGB(235, 242, 255),
		BorderSizePixel = 0,
		Active = false,
		ZIndex = 2,
	}, track)
	new("UICorner", {CornerRadius = UDim.new(1, 0)}, knob)

	local function setValue(v, fire)
		v = math.clamp(math.floor(v + 0.5), min, max)
		valueLabel.Text = tostring(v)
		local alpha = (v - min) / math.max(max - min, 1)
		fill.Size = UDim2.new(alpha, 0, 1, 0)
		knob.Position = UDim2.new(alpha, 0, 0.5, 0)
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
	table.insert(Connections, Header.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			dragging = true
			dragStart = input.Position
			startPos = Main.Position
		end
	end))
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
		elseif input.KeyCode == Enum.KeyCode.LeftAlt then
			State.AimbotKey = true
		end
	end))
	table.insert(Connections, UserInputService.InputEnded:Connect(function(input)
		if input.KeyCode == Enum.KeyCode.LeftAlt then
			State.AimbotKey = false
		end
	end))
end


------------------------------------------------------------------------------
-- BUILD MENU
------------------------------------------------------------------------------
local TabMain = addTab("Main")
local TabEsp = addTab("ESP")
local TabAim = addTab("Aimbot")

setTab(TabMain)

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

------------------------------------------------------------------------------
-- ESP TAB
------------------------------------------------------------------------------
setTab(TabEsp)
addSection("PLAYER ESP")
addToggle("EspPlayers", "Player ESP  (on / off)", false, function()
	refreshPlayerEsp()
end)
addToggle("EspBoxes", "  2D Boxes", true, function()
	updateEspDraws()
end)
addToggle("EspSkeleton", "  Skeleton Bones", false, function()
	updateEspDraws()
end)
addToggle("EspTracers", "  Tracers", false, function()
	updateEspDraws()
end)
addSection("WORLD ESP")
addToggle("EspLoot", "Loot / POI ESP", false, function()
	refreshLootEsp()
end)

------------------------------------------------------------------------------
-- AIMBOT TAB
------------------------------------------------------------------------------
setTab(TabAim)
addSection("AIMBOT")
addToggle("Aimbot", "Aimbot", false, function() end)
addToggle("AimbotHold", "Hold LeftAlt to aim", false, function() end)
addSlider("FOV", 10, 180, State.AimbotFov, function(v)
	State.AimbotFov = v
end)
addSlider("Smooth", 1, 100, math.floor(State.AimbotSmooth * 100 + 0.5), function(v)
	State.AimbotSmooth = v / 100
end)
addToggle("AimbotShowFov", "Show FOV circle", true, function() end)
addToggle("AimbotTeamCheck", "Ignore teammates", true, function() end)
addToggle("AimbotWallCheck", "Wall check", false, function() end)

setTab(TabMain)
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
	if not char then
		return
	end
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
end)

if not __buildOk then
	warn("[Jaccoder] UI build error: " .. tostring(__buildErr))
	print("[Jaccoder] UI build error: " .. tostring(__buildErr))
	local okLabel = pcall(function()
		local lbl = new("TextLabel", {
			Size = UDim2.new(1, -20, 0, 120),
			Position = UDim2.new(0, 10, 0, 40),
			BackgroundTransparency = 1,
			TextWrapped = true,
			Font = Enum.Font.Code,
			TextSize = 12,
			TextColor3 = Color3.fromRGB(255, 150, 150),
			TextXAlignment = Enum.TextXAlignment.Left,
			TextYAlignment = Enum.TextYAlignment.Top,
			Text = "UI error: " .. tostring(__buildErr),
		}, ScreenGui)
		-- keep the message above everything else in the window
		lbl.ZIndex = 50
	end)
	if not okLabel then end
end
