-- Cartoony dismemberment: a killing blow cuts the body part at the exact spot the blade touched.
--   * Arms and legs are cut at the hit point along their length: a shorter stump stays on the body and the
--     rest (plus anything attached beyond the cut, e.g. an R15 forearm and hand) flies off as loose debris.
--   * The head only comes off when the hit lands in the neck band (the lower Config.DismemberNeckFraction of
--     the head). A hit higher on the head is a plain kill.
--   * Torso hits cut nothing.
-- The blood (flat red squares) is made here on the server too, so everyone sees the same thing.
local Debris = game:GetService("Debris")
local TweenService = game:GetService("TweenService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Config = require(ReplicatedStorage.Shared.Config)
local Shop = require(ReplicatedStorage.Shared.Shop)

local DismemberService = {}

local function isLimb(part)
	local n = part.Name
	return string.find(n, "Arm") ~= nil or string.find(n, "Leg") ~= nil
		or string.find(n, "Hand") ~= nil or string.find(n, "Foot") ~= nil
end

-- Per character: things hidden (to undo) and stump parts added (to destroy) so a revived dummy is whole again.
local hiddenByCharacter = setmetatable({}, { __mode = "k" })
local stumpsByCharacter = setmetatable({}, { __mode = "k" })

local function effectsFolder()
	local folder = workspace:FindFirstChild("Effects")
	if not folder then
		folder = Instance.new("Folder")
		folder.Name = "Effects"
		folder.Parent = workspace
	end
	return folder
end

local function hideOne(character, inst)
	local list = hiddenByCharacter[character]
	if not list then
		list = {}
		hiddenByCharacter[character] = list
	end
	table.insert(list, { inst = inst, value = inst.Transparency })
	inst.Transparency = 1
end

-- Makes `part` invisible (with its decals and any accessory welded to it).
local function hide(character, part)
	hideOne(character, part)
	for _, d in ipairs(part:GetDescendants()) do
		if d:IsA("Decal") then hideOne(character, d) end
	end
	for _, accessory in ipairs(character:GetChildren()) do
		if accessory:IsA("Accessory") then
			local handle = accessory:FindFirstChild("Handle")
			local weld = handle and handle:FindFirstChildWhichIsA("Weld")
			if weld and (weld.Part0 == part or weld.Part1 == part) then
				hideOne(character, handle)
			end
		end
	end
end

-- Parts hanging off `part` through Motor6Ds (an R15 upper arm carries the lower arm and hand), recursively.
local function attachedBeyond(character, part, found)
	found = found or {}
	for _, joint in ipairs(character:GetDescendants()) do
		if joint:IsA("Motor6D") and joint.Part0 == part and joint.Part1 and not found[joint.Part1] then
			found[joint.Part1] = true
			attachedBeyond(character, joint.Part1, found)
		end
	end
	return found
end

-- A loose, collidable copy of `source` (no joints, scripts or attachments).
local function looseCopy(source)
	local copy = source:Clone()
	for _, child in ipairs(copy:GetDescendants()) do
		if child:IsA("JointInstance") or child:IsA("Constraint") or child:IsA("Attachment")
			or child:IsA("Script") or child:IsA("LocalScript") then
			child:Destroy()
		end
	end
	copy.Anchored = false
	copy.CanCollide = true
	copy.CanQuery = false
	copy.CanTouch = false
	copy.CFrame = source.CFrame
	return copy
end

local function weld(a, b)
	local w = Instance.new("WeldConstraint")
	w.Part0, w.Part1 = a, b
	w.Parent = a
end

-- Sends `piece` flying away from `fromPosition`, then removes it after Config.DismemberDebrisTime.
local function fling(piece, fromPosition)
	piece.Parent = effectsFolder()
	piece:SetNetworkOwner(nil)
	local away = piece.Position - fromPosition
	away = Vector3.new(away.X, 0, away.Z)
	if away.Magnitude < 0.01 then away = Vector3.new(0, 0, 1) end
	local mass = piece.AssemblyMass
	piece:ApplyImpulse((away.Unit * Config.DismemberImpulse + Vector3.new(0, Config.DismemberLift, 0)) * mass)
	piece:ApplyAngularImpulse(Vector3.new(math.random() - 0.5, math.random() - 0.5, math.random() - 0.5) * mass * 20)
	Debris:AddItem(piece, Config.DismemberDebrisTime)
end

-- Cuts `part` across its longest axis at `point`. Returns the world position of the cut, or nil if nothing is cut.
local function cutLimb(character, part, point, fromPosition)
	local root = character:FindFirstChild("HumanoidRootPart")
	if not root then return nil end

	-- The longest axis of the part, and which end is the joint end (closer to the body).
	local size = part.Size
	local axis, length = Enum.Axis.Y, size.Y
	if size.X > length then axis, length = Enum.Axis.X, size.X end
	if size.Z > length then axis, length = Enum.Axis.Z, size.Z end
	local axisVector = Vector3.FromAxis(axis)
	local worldAxis = part.CFrame:VectorToWorldSpace(axisVector)
	-- The joint end is the one nearest the limb's own joint (shoulder, hip, elbow...); fall back to the root.
	local jointPosition = root.Position
	for _, joint in ipairs(character:GetDescendants()) do
		if joint:IsA("Motor6D") and joint.Part1 == part and joint.Part0 then
			jointPosition = (joint.Part0.CFrame * joint.C0).Position
			break
		end
	end
	local jointSign = (jointPosition - part.Position):Dot(worldAxis) >= 0 and 1 or -1

	-- Where along the limb the blade hit: 0 at the joint end, 1 at the free end. Kept off the very ends so
	-- both the stump and the cut-off piece stay visible.
	local localPoint = part.CFrame:PointToObjectSpace(point)
	local along = (localPoint:Dot(axisVector) * jointSign) -- studs from the middle toward the joint end
	local fraction = math.clamp(0.5 - along / length, Config.DismemberMinPiece, 1 - Config.DismemberMinPiece)
	local keepLength = length * fraction
	local cutLength = length - keepLength

	-- Stump: a shorter copy anchored at the joint end, welded to the (now hidden) original so it follows animation.
	local stump = part:Clone()
	for _, child in ipairs(stump:GetDescendants()) do
		if child:IsA("JointInstance") or child:IsA("Constraint") or child:IsA("Attachment")
			or child:IsA("Script") or child:IsA("LocalScript") then
			child:Destroy()
		end
	end
	stump.Name = "Stump"
	stump.Massless = true
	stump.CanCollide = false
	stump.CanQuery = false
	stump.CanTouch = false
	stump.Anchored = false
	stump.Size = size - axisVector * cutLength
	local jointEnd = axisVector * (jointSign * length / 2)
	stump.CFrame = part.CFrame * CFrame.new(jointEnd - axisVector * (jointSign * keepLength / 2))
	stump.Parent = character
	weld(stump, part)
	local stumps = stumpsByCharacter[character]
	if not stumps then stumps = {} stumpsByCharacter[character] = stumps end
	table.insert(stumps, stump)

	-- Cut-off piece: the rest of the limb, welded to loose copies of everything attached beyond it.
	local piece = looseCopy(part)
	piece.Size = size - axisVector * keepLength
	piece.CFrame = part.CFrame * CFrame.new(-jointEnd + axisVector * (jointSign * cutLength / 2))
	local beyond = attachedBeyond(character, part)
	for child in pairs(beyond) do
		local copy = looseCopy(child)
		copy.Parent = piece
		weld(piece, copy)
		hide(character, child)
	end
	hide(character, part)
	fling(piece, fromPosition)

	return part.CFrame:PointToWorldSpace(localPoint)
end

-- A head only comes off when hit in the neck band.
local function cutHead(character, head, point, fromPosition)
	local localPoint = head.CFrame:PointToObjectSpace(point)
	local heightFraction = (localPoint.Y + head.Size.Y / 2) / head.Size.Y -- 0 at the chin, 1 at the crown
	if heightFraction > Config.DismemberNeckFraction then return nil end
	local copy = looseCopy(head)
	hide(character, head)
	fling(copy, fromPosition)
	return point
end

-- Blood: flat red squares on the floor that fade out. Made on the server, so every player sees the same blood;
-- the live count is capped at Config.BloodMaxSquares to keep a big fight cheap.
local live = 0

local function spawnDrip(origin, spread, color)
	if live >= Config.BloodMaxSquares then return end
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { effectsFolder() }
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
	square.Color = color or Shop.DEFAULT_BLOOD
	square.Size = Vector3.new(size, 0.05, size)
	square.CFrame = CFrame.new(hit.Position + Vector3.new(0, 0.03, 0)) * CFrame.Angles(0, math.rad(math.random(0, 90)), 0)
	square.Parent = effectsFolder()

	live += 1
	TweenService:Create(square, TweenInfo.new(Config.BloodFadeTime), { Transparency = 1 }):Play()
	Debris:AddItem(square, Config.BloodFadeTime)
	task.delay(Config.BloodFadeTime, function()
		live -= 1
	end)
end

-- A splash at the cut, then a drip every Config.BloodDripInterval seconds for Config.BloodDuration that follows the body.
local function bleed(character, cutPosition)
	local color = Shop.bloodColor(character) -- the victim's equipped blood color, else red
	for _ = 1, Config.BloodSplashCount do
		spawnDrip(cutPosition, 4, color)
	end
	local endsAt = os.clock() + Config.BloodDuration
	while os.clock() < endsAt do
		task.wait(Config.BloodDripInterval)
		local root = character.Parent and character:FindFirstChild("HumanoidRootPart")
		if not root then return end
		spawnDrip(root.Position, 2, color)
	end
end

-- Cuts the struck part of `character` at `point` (where the blade touched). `fromPosition` is where the blow
-- came from. Does nothing for torso hits, or a head hit above the neck. Returns the name of the part cut off, or nil.
function DismemberService.sever(character, struck, point, fromPosition)
	if not Config.DismemberEnabled or not struck or struck.Transparency >= 1 then return end
	local cutAt
	if struck.Name == "Head" then
		cutAt = cutHead(character, struck, point, fromPosition)
	elseif isLimb(struck) then
		cutAt = cutLimb(character, struck, point, fromPosition)
	end
	if cutAt then
		-- Remember what is gone, so the missing-parts check (getMissing) sees it: "SeveredRightArm" etc.
		character:SetAttribute("Severed" .. string.gsub(struck.Name, " ", ""), true)
		task.spawn(bleed, character, cutAt)
		return struck.Name
	end
	return nil
end

-- The five parts that matter, by name (R6). A part is missing when a cut took it, or (checkAbsent) when the model
-- simply has no part with that name, e.g. a rig built without a leg. Returns { Head, LeftArm, RightArm, LeftLeg, RightLeg } booleans.
local LIMB_NAMES = { "Head", "Left Arm", "Right Arm", "Left Leg", "Right Leg" }
function DismemberService.getMissing(character, checkAbsent)
	local missing = {}
	for _, name in ipairs(LIMB_NAMES) do
		local key = string.gsub(name, " ", "")
		missing[key] = character:GetAttribute("Severed" .. key) == true
			or (checkAbsent == true and character:FindFirstChild(name) == nil)
	end
	return missing
end

-- Puts every cut-off part back (a dummy that revives keeps its character; respawned players get a new one).
function DismemberService.restore(character)
	local list = hiddenByCharacter[character]
	if list then
		for _, entry in ipairs(list) do
			if entry.inst.Parent then
				entry.inst.Transparency = entry.value
			end
		end
		hiddenByCharacter[character] = nil
	end
	local stumps = stumpsByCharacter[character]
	if stumps then
		for _, stump in ipairs(stumps) do stump:Destroy() end
		stumpsByCharacter[character] = nil
	end
	for _, name in ipairs({ "Head", "LeftArm", "RightArm", "LeftLeg", "RightLeg" }) do
		character:SetAttribute("Severed" .. name, nil)
	end
end

return DismemberService
