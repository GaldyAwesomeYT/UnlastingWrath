-- Lock-on: keeps the body facing the opponent, so the player never loses track of them. Because the
-- camera follows the body's facing and movement is relative to the camera, A and D then strafe around
-- the opponent instead of turning the player.
--   * In a match, the target is the other fighter. Outside a match, it is the nearest other player in range
--     while both of you are in the open arena (their "InArena" attribute), otherwise the nearest training dummy
--     in range (Config.LockOnRange).
--   * On by default. The player's "LockOn" binding (Controls) toggles it. With no target, or switched off, the player turns the
--     old way (the body turns toward where it moves).
--   * The current target is kept until it dies, leaves, or goes out of range, so the lock doesn't flick
--     between targets.
-- Main.client.luau turns the body toward `LockOn.update`'s result each frame. A small marker shows who
-- is locked.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Config = require(ReplicatedStorage.Shared.Config)
local Remotes = require(ReplicatedStorage.Shared.Remotes)

local LockOn = {}

local player = Players.LocalPlayer

local enabled = true
local fighters = {} -- Players in the current match, or empty when there is none
local target = nil -- the locked character Model

-- Marker over the locked target: a red arrow that stays visible through walls.
local marker = Instance.new("BillboardGui")
marker.Name = "LockOnMarker"
marker.Size = UDim2.fromOffset(34, 34)
marker.StudsOffset = Vector3.new(0, 4, 0)
marker.AlwaysOnTop = true
marker.ResetOnSpawn = false
local arrow = Instance.new("TextLabel")
arrow.Size = UDim2.fromScale(1, 1)
arrow.BackgroundTransparency = 1
arrow.Text = "▼"
arrow.TextScaled = true
arrow.TextColor3 = Color3.fromRGB(255, 70, 70)
arrow.TextStrokeTransparency = 0.4
arrow.Font = Enum.Font.GothamBold
arrow.Parent = marker

-- Tells the server whenever the Player we are locked on to changes (nil = none, or a dummy), so it can warn that player.
local reported = nil
local function report(targetCharacter)
	local other = targetCharacter and Players:GetPlayerFromCharacter(targetCharacter) or nil
	if other ~= reported then
		reported = other
		Remotes.LockTarget:FireServer(other)
	end
end

local function isAlive(character)
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	return humanoid ~= nil and humanoid.Health > 0 and character:FindFirstChild("HumanoidRootPart") ~= nil
end

local function inMatch()
	for _, fighter in ipairs(fighters) do
		if fighter == player then
			return true
		end
	end
	return false
end

-- Whether `character` may be locked onto right now, from `myRoot`.
local function validTarget(character, myRoot)
	if not (character and character.Parent and isAlive(character)) then
		return false
	end
	if inMatch() then
		for _, fighter in ipairs(fighters) do
			if fighter ~= player and fighter.Character == character then
				return true
			end
		end
		return false
	end
	-- No match. A player's character is a target only while both players are in the open arena, within range.
	local other = Players:GetPlayerFromCharacter(character)
	if other then
		return other ~= player and player:GetAttribute("InArena") == true and other:GetAttribute("InArena") == true
			and (character.HumanoidRootPart.Position - myRoot.Position).Magnitude <= Config.LockOnRange
	end
	-- Otherwise only training dummies (models that aren't a player's character), within range.
	-- Someone else's dummy is never a target.
	local owner = character:GetAttribute("OwnerUserId")
	if owner ~= nil and owner ~= player.UserId then
		return false
	end
	return (character.HumanoidRootPart.Position - myRoot.Position).Magnitude <= Config.LockOnRange
end

-- The nearest valid target, or nil.
local function findTarget(myRoot)
	local best, bestDist = nil, math.huge
	for _, child in ipairs(workspace:GetChildren()) do
		if child:IsA("Model") and child ~= player.Character and validTarget(child, myRoot) then
			local dist = (child.HumanoidRootPart.Position - myRoot.Position).Magnitude
			if dist < bestDist then
				best, bestDist = child, dist
			end
		end
	end
	return best
end

-- Called with the fighter list when a match starts, and {} when it ends.
function LockOn.setFighters(list)
	fighters = list or {}
	target = nil
end

-- The Player the lock is on right now (or nil: no lock, or the target is a dummy). The bow uses this.
function LockOn.getTargetPlayer()
	return target and Players:GetPlayerFromCharacter(target) or nil
end

-- Switches the lock on or off. Returns the new state.
function LockOn.toggle()
	enabled = not enabled
	target = nil
	return enabled
end

-- Call every frame with the local HumanoidRootPart. `active` is false when lock-on shouldn't act right
-- now (for example in default mode). Returns the locked target's HumanoidRootPart, or nil.
function LockOn.update(myRoot, active)
	if not (enabled and active and myRoot) then
		target = nil
		marker.Adornee = nil
		marker.Parent = nil
		report(nil)
		return nil
	end

	if not validTarget(target, myRoot) then
		target = findTarget(myRoot)
	end
	if not target then
		marker.Adornee = nil
		marker.Parent = nil
		report(nil)
		return nil
	end
	report(target)

	local targetRoot = target.HumanoidRootPart
	if marker.Adornee ~= targetRoot then
		marker.Adornee = targetRoot
	end
	if marker.Parent ~= player.PlayerGui then
		marker.Parent = player.PlayerGui
	end
	return targetRoot
end

return LockOn
