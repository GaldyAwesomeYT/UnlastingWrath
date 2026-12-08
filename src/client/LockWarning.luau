-- Lock-on warning: when another player in the open arena locks on to you, a red arrow on a ring around the middle of
-- the screen points toward them (up = straight ahead, right = to your right, down = behind you). One arrow per player.
-- The server (ArenaService) tells this client who is locked on to it through the player attribute "LockedOnBy"
-- ("<userId>,<userId>,..."); lock-ons only count while both players are in the arena.
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

local LockWarning = {}

local player = Players.LocalPlayer

local gui = Instance.new("ScreenGui")
gui.Name = "LockWarning"
gui.ResetOnSpawn = false
gui.IgnoreGuiInset = true
gui.DisplayOrder = 5

local arrows = {} -- [userId] = TextLabel

local function arrowFor(userId)
	local arrow = arrows[userId]
	if not arrow then
		arrow = Instance.new("TextLabel")
		arrow.Name = "Arrow" .. userId
		arrow.AnchorPoint = Vector2.new(0.5, 0.5)
		arrow.Size = UDim2.fromOffset(48, 48)
		arrow.BackgroundTransparency = 1
		arrow.Text = "▲"
		arrow.Font = Enum.Font.GothamBold
		arrow.TextSize = 44
		arrow.TextColor3 = Color3.fromRGB(255, 50, 50)
		arrow.TextStrokeColor3 = Color3.new(0, 0, 0)
		arrow.TextStrokeTransparency = 0.3
		arrow.Parent = gui
		arrows[userId] = arrow
	end
	return arrow
end

local function update()
	local camera = workspace.CurrentCamera
	local seen = {}
	local value = player:GetAttribute("LockedOnBy")
	if camera and type(value) == "string" and value ~= "" then
		local viewport = camera.ViewportSize
		local radius = math.min(viewport.X, viewport.Y) * 0.32
		local pulse = 0.15 + 0.25 * (0.5 + 0.5 * math.sin(os.clock() * 8))
		for idText in string.gmatch(value, "[^,]+") do
			local id = tonumber(idText)
			local other = id and Players:GetPlayerByUserId(id)
			local root = other and other.Character and other.Character:FindFirstChild("HumanoidRootPart")
			if root then
				local rel = camera.CFrame:PointToObjectSpace(root.Position) -- x right, z toward the camera
				local angle = math.atan2(rel.X, -rel.Z) -- 0 = straight ahead, positive = clockwise
				local arrow = arrowFor(id)
				arrow.Position = UDim2.fromOffset(viewport.X / 2 + math.sin(angle) * radius, viewport.Y / 2 - math.cos(angle) * radius)
				arrow.Rotation = math.deg(angle)
				arrow.TextTransparency = pulse
				arrow.Visible = true
				seen[id] = true
			end
		end
	end
	for id, arrow in pairs(arrows) do
		if not seen[id] then
			arrow.Visible = false
		end
	end
end

function LockWarning.start()
	gui.Parent = player:WaitForChild("PlayerGui")
	RunService.RenderStepped:Connect(update)
end

return LockWarning
