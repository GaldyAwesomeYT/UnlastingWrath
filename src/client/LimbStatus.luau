-- Missing-parts readout: a tiny body figure (head, two arms, two legs) for you on the left edge and for your
-- opponent on the right edge. A part turns red when it has been cut off (the server's "Severed<Part>" character
-- attributes, see DismemberService) or, for a player, is missing from the model. In a match both figures show;
-- outside one, yours only shows while something is missing.
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

local LimbStatus = {}

local player = Players.LocalPlayer

local OK_COLOR = Color3.fromRGB(215, 215, 215)
local MISSING_COLOR = Color3.fromRGB(215, 40, 40)

-- Part name -> { key, x, y, width, height } inside the 40 x 64 figure.
local LAYOUT = {
	{ name = "Head", key = "Head", x = 13, y = 0, w = 14, h = 14, round = true },
	{ name = "Torso", key = nil, x = 10, y = 16, w = 20, h = 24 },
	{ name = "Left Arm", key = "LeftArm", x = 0, y = 16, w = 8, h = 24 },
	{ name = "Right Arm", key = "RightArm", x = 32, y = 16, w = 8, h = 24 },
	{ name = "Left Leg", key = "LeftLeg", x = 10, y = 42, w = 9, h = 22 },
	{ name = "Right Leg", key = "RightLeg", x = 21, y = 42, w = 9, h = 22 },
}
local PART_NAME = { Head = "Head", LeftArm = "Left Arm", RightArm = "Right Arm", LeftLeg = "Left Leg", RightLeg = "Right Leg" }

local gui = Instance.new("ScreenGui")
gui.Name = "LimbStatus"
gui.ResetOnSpawn = false
gui.DisplayOrder = 4

local function makeFigure(anchorX, positionX, caption)
	local root = Instance.new("Frame")
	root.Name = caption
	root.AnchorPoint = Vector2.new(anchorX, 0.5)
	root.Position = UDim2.new(positionX, positionX == 0 and 20 or -20, 0.45, 0)
	root.Size = UDim2.fromOffset(40, 84)
	root.BackgroundTransparency = 1
	root.Visible = false
	root.Parent = gui

	local label = Instance.new("TextLabel")
	label.Size = UDim2.new(0, 90, 0, 16)
	label.AnchorPoint = Vector2.new(0.5, 0)
	label.Position = UDim2.new(0.5, 0, 0, 0)
	label.BackgroundTransparency = 1
	label.Font = Enum.Font.GothamBold
	label.TextSize = 12
	label.TextColor3 = Color3.new(1, 1, 1)
	label.TextStrokeTransparency = 0.5
	label.Text = caption
	label.Parent = root

	local parts = {}
	for _, spec in ipairs(LAYOUT) do
		local box = Instance.new("Frame")
		box.Position = UDim2.fromOffset(spec.x, 18 + spec.y)
		box.Size = UDim2.fromOffset(spec.w, spec.h)
		box.BackgroundColor3 = OK_COLOR
		box.BorderSizePixel = 0
		box.Parent = root
		if spec.round then
			local corner = Instance.new("UICorner")
			corner.CornerRadius = UDim.new(1, 0)
			corner.Parent = box
		end
		if spec.key then
			parts[spec.key] = box
		end
	end
	return { root = root, label = label, parts = parts }
end

local selfFigure = makeFigure(0, 0, "YOU")
local opponentFigure = makeFigure(1, 1, "OPPONENT")

local opponent = nil -- the other fighter (a Player) while in a match

-- Colors a figure from a character's state. Returns true if any part is missing.
local function paint(figure, character)
	local anyMissing = false
	local isPlayer = character ~= nil and Players:GetPlayerFromCharacter(character) ~= nil
	for key, box in pairs(figure.parts) do
		local missing = false
		if character then
			missing = character:GetAttribute("Severed" .. key) == true
				or (isPlayer and character:FindFirstChild(PART_NAME[key]) == nil)
		end
		box.BackgroundColor3 = missing and MISSING_COLOR or OK_COLOR
		anyMissing = anyMissing or missing
	end
	return anyMissing
end

local elapsed = 0
local function update(dt)
	elapsed += dt
	if elapsed < 0.1 then return end
	elapsed = 0

	local myCharacter = player.Character
	local myHumanoid = myCharacter and myCharacter:FindFirstChildOfClass("Humanoid")
	local alive = myHumanoid ~= nil and myHumanoid.Health > 0
	local missing = alive and paint(selfFigure, myCharacter) or false
	selfFigure.root.Visible = alive and (opponent ~= nil or missing)

	local theirCharacter = opponent and opponent.Character
	opponentFigure.root.Visible = alive and theirCharacter ~= nil
	if theirCharacter then
		paint(opponentFigure, theirCharacter)
		opponentFigure.label.Text = string.upper(opponent.DisplayName)
	end
end

-- The other fighter in the match, or nil when there is no match (Main.client calls this on MatchStart).
function LimbStatus.setOpponent(other)
	opponent = other
end

function LimbStatus.start()
	gui.Parent = player:WaitForChild("PlayerGui")
	RunService.RenderStepped:Connect(update)
end

return LimbStatus
