-- Cartoony blood: flat red squares on the floor that fade out. Local only, so lots of drips never load the server.
-- The server fires the Blood remote when a limb is cut off; the character then bleeds for Config.BloodDuration.
local TweenService = game:GetService("TweenService")
local Debris = game:GetService("Debris")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Config = require(ReplicatedStorage.Shared.Config)
local Remotes = require(ReplicatedStorage.Shared.Remotes)

local Blood = {}

local live = 0 -- squares alive right now, capped at Config.BloodMaxSquares

local function effectsFolder()
	return workspace:FindFirstChild("Effects") or workspace:WaitForChild("Effects", 5)
end

local function spawnDrip(origin, spread)
	if live >= Config.BloodMaxSquares then return end

	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	local effects = effectsFolder()
	params.FilterDescendantsInstances = effects and { effects } or {}

	local offset = Vector3.new((math.random() - 0.5) * spread, 0, (math.random() - 0.5) * spread)
	local hit = workspace:Raycast(origin + offset, Vector3.new(0, -20, 0), params)
	if not hit then return end

	local size = math.random(5, 12) / 10 -- 0.5 to 1.2 studs
	local square = Instance.new("Part")
	square.Anchored = true
	square.CanCollide = false
	square.CanQuery = false
	square.CanTouch = false
	square.Material = Enum.Material.SmoothPlastic
	square.Color = Color3.fromRGB(200, 20, 20)
	square.Size = Vector3.new(size, 0.05, size)
	square.CFrame = CFrame.new(hit.Position + Vector3.new(0, 0.03, 0)) * CFrame.Angles(0, math.rad(math.random(0, 90)), 0)
	square.Parent = effects or workspace

	live += 1
	TweenService:Create(square, TweenInfo.new(Config.BloodFadeTime), { Transparency = 1 }):Play()
	Debris:AddItem(square, Config.BloodFadeTime)
	task.delay(Config.BloodFadeTime, function()
		live -= 1
	end)
end

-- Bleeds from `character`'s body for Config.BloodDuration seconds: a splash first, then a drip every
-- Config.BloodDripInterval seconds that follows the body.
local function bleed(character, cutPosition)
	for _ = 1, Config.BloodSplashCount do
		spawnDrip(cutPosition, 4)
	end
	local endsAt = os.clock() + Config.BloodDuration
	while os.clock() < endsAt do
		task.wait(Config.BloodDripInterval)
		local root = character.Parent and character:FindFirstChild("HumanoidRootPart")
		if not root then return end
		spawnDrip(root.Position, 2)
	end
end

function Blood.start()
	Remotes.Blood.OnClientEvent:Connect(function(character, position)
		if typeof(character) ~= "Instance" or typeof(position) ~= "Vector3" then return end
		task.spawn(bleed, character, position)
	end)
end

return Blood
