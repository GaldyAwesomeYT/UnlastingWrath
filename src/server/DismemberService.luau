-- Cartoony dismemberment: a killing blow cuts the body part at the exact spot the blade touched.
--   * Arms and legs are cut at the hit point along their length: a shorter stump stays on the body and the
--     rest (plus anything attached beyond the cut, e.g. an R15 forearm and hand) flies off as loose debris.
--   * The head only comes off when the hit lands in the neck band (the lower Config.DismemberNeckFraction of
--     the head). A hit higher on the head is a plain kill.
--   * Torso hits cut nothing.
-- The blood is client-side (Blood.luau); the server only tells clients where to bleed through the Blood remote.
local Debris = game:GetService("Debris")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Config = require(ReplicatedStorage.Shared.Config)
local Remotes = require(ReplicatedStorage.Shared.Remotes)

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

-- Cuts the struck part of `character` at `point` (where the blade touched). `fromPosition` is where the blow
-- came from. Does nothing for torso hits, or a head hit above the neck.
function DismemberService.sever(character, struck, point, fromPosition)
	if not Config.DismemberEnabled or not struck or struck.Transparency >= 1 then return end
	local cutAt
	if struck.Name == "Head" then
		cutAt = cutHead(character, struck, point, fromPosition)
	elseif isLimb(struck) then
		cutAt = cutLimb(character, struck, point, fromPosition)
	end
	if cutAt then
		-- Bleed on every client (the effect is client-side, so lots of drips don't load the server).
		Remotes.Blood:FireAllClients(character, cutAt, struck.Name)
	end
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
end

return DismemberService
