-- Server-side blade, saya and arm animation for R6 characters (this used to run on each player's client).
-- The client only sends its cursor aim (Aim remote) and intent (guard, sheathe, quick draw, through CombatService).
-- Every heartbeat the server poses each character from that state:
--   * Blade and saya: each hangs on a Weld to the HumanoidRootPart (made in BladeService). The server sets the weld's
--     C0 in the root's own space, so the weapon moves with the body exactly and never trails a walking player.
--     The blade is smoothed toward its target (Config.WeaponResponsiveness, lowered while weakened).
--   * Arms: each arm hangs on its own Weld (the shoulder Motor6D is disabled) so the hand reaches the blade; the
--     arm stretches or shortens to fit. While fully sheathed ("default mode") the arms go back on their Motor6Ds
--     and the default Animate script drives the whole body.
--   * Draw / sheathe: both hands lift the sheathed sword from the hip over the head, the right hand pulls the
--     katana out sideways and brings it to the ready pose while the left lowers the saya (see sayaFrameAt / bladeFrameAt).
--   * Quick draw: a scripted slash arc (Config.QuickDrawTime) started by CombatService.
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Config = require(ReplicatedStorage.Shared.Config)
local Remotes = require(ReplicatedStorage.Shared.Remotes)

local WeaponService = {}

local HALF = Config.WeaponLength / 2
local GUARD_UP = 0.4 -- how far the guard blade tilts up from straight ahead
local MIN_ARM_SCALE = 0.4 -- arms can shorten to this fraction of their length
local ARM_STEP = 0.25 -- arm length changes in steps of this many studs
local JOINT_DROP = 0.5 -- the shoulder joint sits this far below the top of the arm (R6: arm is 2 tall, joint at y = 0.5)
local P_REACH, P_LIFT, P_PULL, P_SAYA = 0.1, 0.4, 0.65, 0.85 -- draw phases (see sayaFrameAt)
local ID = CFrame.identity

-- Per-character weapon state, keyed by the character Model.
local states = setmetatable({}, { __mode = "k" })

local function getState(character)
	local s = states[character]
	if not s then
		s = {
			aim = Vector2.zero,       -- cursor position inside its circle, -1..1 on each axis (right/down positive)
			guarding = false,
			guardBlend = 0,           -- 0 = cursor aim, 1 = guard pose
			sheathed = false,
			sheatheBlend = 0,         -- 0 = blade ready, 1 = on the hip
			slash = nil,              -- { direction, t } while a quick-draw slash plays
			responsiveness = Config.WeaponResponsiveness,
			armsMissing = 0,          -- arms cut off: restricts how far and how fast the blade moves
			frame = nil,             -- the blade's smoothed frame, in the root's space
			animateInit = false,
			animationActive = false,  -- true while the default animation runs (blade fully sheathed)
			walkPhase = 0,
		}
		states[character] = s
	end
	return s
end

local warned = {}
local function warnOnce(message)
	if not warned[message] then
		warned[message] = true
		warn("WeaponService: " .. message)
	end
end

----------------------------------------------------------------------------------------------------
-- Joint helpers
----------------------------------------------------------------------------------------------------

local restC0 = setmetatable({}, { __mode = "k" })
local function originalC0(motor)
	if not restC0[motor] then restC0[motor] = motor.C0 end
	return restC0[motor]
end

local restC1 = setmetatable({}, { __mode = "k" })
local function originalC1(motor)
	if not restC1[motor] then restC1[motor] = motor.C1 end
	return restC1[motor]
end

local restArm = setmetatable({}, { __mode = "k" })
local function restArmLength(arm)
	if not restArm[arm] then restArm[arm] = arm.Size.Y end
	return restArm[arm]
end

-- Shoulder joint position, motor and arm part for one side ("Right" or "Left").
local function shoulderOf(character, side)
	local torso = character:FindFirstChild("Torso")
	local motor = torso and torso:FindFirstChild(side .. " Shoulder")
	local arm = character:FindFirstChild(side .. " Arm")
	if not (torso and motor and arm) then return nil end
	return (torso.CFrame * originalC0(motor)).Position, motor, arm, torso
end

-- Keeps a direction in the half-space in front of the character.
local function clampToFront(d, forward)
	local along = d:Dot(forward)
	if along >= 0 then return d end
	local flat = d - forward * along
	if flat.Magnitude < 1e-3 then return Vector3.yAxis end
	return flat.Unit
end

-- A limb segment's CFrame. R6 limbs run along Y from the joint at their top to their bottom.
local function segmentCFrame(center, travel, hint)
	local y = -travel
	local x = hint:Cross(y)
	if x.Magnitude < 1e-3 then x = Vector3.xAxis:Cross(y) end
	x = x.Unit
	local z = x:Cross(y)
	return CFrame.fromMatrix(center, x, y, z)
end

-- Poses a limb joint so the segment sits where `center` and `travel` say. Part1.CFrame = Part0.CFrame * C0 * C1:Inverse(),
-- so C0 = Part0.CFrame:Inverse() * desired * C1. Only written when the pose moved.
local function placeMotor(motor, center, travel, hint)
	local desired = segmentCFrame(center, travel, hint)
	if motor:IsA("Motor6D") and motor.Transform ~= CFrame.new() then
		motor.Transform = CFrame.new()
	end
	local newC0 = motor.Part0.CFrame:Inverse() * desired * motor.C1
	local old = motor.C0
	if (newC0.Position - old.Position).Magnitude > 1e-3
		or (newC0.LookVector - old.LookVector).Magnitude > 1e-4
		or (newC0.UpVector - old.UpVector).Magnitude > 1e-4 then
		motor.C0 = newC0
	end
end

-- While the blade is drawn, each arm hangs on its own Weld; the shoulder Motor6D is switched off (the default
-- animation only drives Motor6Ds, so it can't move an arm on a Weld).
local armWelds = setmetatable({}, { __mode = "k" }) -- [shoulder Motor6D] = its Weld
local function weldFor(motor)
	local weld = armWelds[motor]
	if not (weld and weld.Parent) then
		weld = Instance.new("Weld")
		weld.Name = "Blade" .. string.gsub(motor.Name, " ", "")
		weld.Part0 = motor.Part0
		weld.Part1 = motor.Part1
		weld.C0 = motor.C0
		weld.C1 = motor.C1
		weld.Enabled = false
		weld.Parent = motor.Parent
		armWelds[motor] = weld
	end
	return weld
end

-- The arms go back on their shoulder Motor6Ds, for the default animation.
local function releaseArms(character)
	local torso = character:FindFirstChild("Torso")
	if not torso then return end
	for _, name in ipairs({ "Right Shoulder", "Left Shoulder" }) do
		local motor = torso:FindFirstChild(name)
		local weld = motor and armWelds[motor]
		if weld then weld.Enabled = false end
		if motor then motor.Enabled = true end
	end
end

-- Poses one arm so its hand reaches `target`, with the joint kept exactly on the shoulder. The arm stretches
-- (up to `maxStretch` x its rest length) or shortens to fit, in steps. Returns the hand position.
local function poseArm(character, side, target, look, maxStretch)
	local shoulder, motor, arm = shoulderOf(character, side)
	if not shoulder then return nil end

	local joint = weldFor(motor)
	if motor.Enabled or not joint.Enabled then
		joint.Enabled = true
		motor.Enabled = false
	end

	local rest = restArmLength(arm)
	local restOne = originalC1(motor)
	local toTarget = target - shoulder
	local dist = toTarget.Magnitude
	local travel = dist > 1e-3 and toTarget.Unit or -Vector3.yAxis
	local wanted = math.clamp(dist + JOINT_DROP, rest * MIN_ARM_SCALE, rest * (maxStretch or Config.ArmMaxStretch))
	local len = math.floor(wanted / ARM_STEP + 0.5) * ARM_STEP

	if math.abs(arm.Size.Y - len) > 0.001 then
		arm.Size = Vector3.new(arm.Size.X, len, arm.Size.Z)
	end

	local jointY = len / 2 - JOINT_DROP
	local c1 = restOne - Vector3.new(0, restOne.Position.Y, 0) + Vector3.new(0, jointY, 0)
	if (joint.C1.Position - c1.Position).Magnitude > 1e-3 then
		joint.C1 = c1
	end

	-- Roll the arm so its width axis stays horizontal, like the original R6 arm.
	local right = look:Cross(Vector3.yAxis)
	local hint = (-travel):Cross(right)
	if hint.Magnitude < 1e-3 then hint = look end
	local rotation = segmentCFrame(Vector3.zero, travel, hint)
	local center = shoulder - rotation:VectorToWorldSpace(c1.Position)
	placeMotor(joint, center, travel, hint)
	return shoulder + travel * (len - JOINT_DROP)
end

----------------------------------------------------------------------------------------------------
-- Blade and saya frames. All of these are in the root's space (the root is the identity), so they don't
-- depend on where the server thinks the body is.
----------------------------------------------------------------------------------------------------

local function smoothstep01(x)
	x = math.clamp(x, 0, 1)
	return x * x * (3 - 2 * x)
end

-- Where the blade should be and which way it points, from the cursor and the guard.
local function bladeTarget(character, s)
	if not shoulderOf(character, "Right") then return nil end
	local look = -Vector3.zAxis
	local pivot = Config.WeaponGripTarget
	-- A missing arm shrinks the cursor's reach (one arm: Config.OneArmAimScale of it; none: Config.NoArmsAimScale),
	-- so the blade can't be swung as wide.
	local n = s.aim * (s.armsMissing == 0 and 1 or (s.armsMissing == 1 and Config.OneArmAimScale or Config.NoArmsAimScale))
	local cursorGrip = pivot + Vector3.xAxis * (n.X * Config.GripMotion) - Vector3.yAxis * (n.Y * Config.GripMotion)
	local grip = cursorGrip:Lerp(pivot, s.guardBlend)

	local maxAngle = math.rad(Config.AimMaxAngle)
	local cursorDir = CFrame.Angles(-n.Y * maxAngle, -n.X * maxAngle, 0).LookVector
	local guardDir = (look + Vector3.yAxis * GUARD_UP).Unit
	local dir = cursorDir:Lerp(guardDir, s.guardBlend)
	dir = dir.Magnitude > 1e-3 and clampToFront(dir.Unit, look) or look
	return grip + dir * HALF, dir
end

local function hipFrame()
	local center = Config.SheathePosition
	return CFrame.lookAt(center, center + Config.SheatheDirection.Unit)
end

local function overheadFrame()
	local center = Config.DrawOverheadPoint
	return CFrame.lookAt(center, center + Config.DrawOverheadDirection.Unit)
end

-- The saya (with the blade inside it) at draw progress p (0 = sheathed, 1 = ready).
local function sayaFrameAt(p)
	local lift = smoothstep01((p - P_REACH) / (P_LIFT - P_REACH))
	local lower = smoothstep01((p - P_PULL) / (P_SAYA - P_PULL))
	return hipFrame():Lerp(overheadFrame(), lift * (1 - lower))
end

-- The blade at draw progress p. `readyFrame` is the ready pose.
local function bladeFrameAt(p, readyFrame)
	if p <= P_PULL then
		local pull = smoothstep01((p - P_LIFT) / (P_PULL - P_LIFT))
		return sayaFrameAt(p) * CFrame.new(0, 0, Config.DrawPullDistance * pull)
	end
	local pulled = overheadFrame() * CFrame.new(0, 0, Config.DrawPullDistance)
	return pulled:Lerp(readyFrame, smoothstep01((p - P_PULL) / (1 - P_PULL)))
end

-- The point of the saya the left hand holds, given the saya's frame.
local function sayaHold(frame)
	return (frame * CFrame.new(0, 0, HALF - Config.DrawSayaGrip)).Position
end

-- The blade's target frame (root space): cursor aim, then the draw / sheathe path, then a quick-draw slash.
local function computeBladeFrame(character, s)
	local center, dir = bladeTarget(character, s)
	if not center then return nil end

	local up = nil
	if s.sheatheBlend > 0 then
		local readyUp = if math.abs(dir.Y) > 0.99 then Vector3.zAxis else Vector3.yAxis
		local frame = bladeFrameAt(1 - s.sheatheBlend, CFrame.lookAt(center, center + dir, readyUp))
		center, dir, up = frame.Position, frame.LookVector, frame.UpVector
	end

	local slash = s.slash
	if slash and slash.t < Config.QuickDrawTime then
		local e = math.clamp(slash.t / Config.QuickDrawTime, 0, 1)
		e = 1 - (1 - e) * (1 - e)
		local turn
		if slash.direction == "Right" then
			turn = CFrame.Angles(0, math.rad(70 - 140 * e), 0)
		elseif slash.direction == "Up" then
			turn = CFrame.Angles(math.rad(-40 + 110 * e), 0, 0)
		else
			turn = CFrame.Angles(math.rad(70 - 110 * e), 0, 0)
		end
		dir = turn.LookVector
		center = Config.WeaponGripTarget + dir * HALF
		up = nil
	end

	if not up or math.abs(dir:Dot(up)) > 0.99 then
		up = if math.abs(dir.Y) > 0.99 then Vector3.zAxis else Vector3.yAxis
	end
	return CFrame.lookAt(center, center + dir, up)
end

-- Writes a weld's C0 only when it changed, so a still weapon isn't re-replicated every frame.
local function setWeld(weld, cframe)
	if not weld.C0:FuzzyEq(cframe, 0.001) then
		weld.C0 = cframe
	end
end

----------------------------------------------------------------------------------------------------
-- Default animation (blade fully sheathed) and legs
----------------------------------------------------------------------------------------------------

-- The standard R6 joints, from a blank R6 rig. The default animation is built for exactly these.
local R6_REST = {
	["Right Shoulder"] = {
		C0 = CFrame.new(1, 0.5, 0, 0, 0, 1, 0, 1, 0, -1, 0, 0),
		C1 = CFrame.new(-0.5, 0.5, 0, 0, 0, 1, 0, 1, 0, -1, 0, 0),
	},
	["Left Shoulder"] = {
		C0 = CFrame.new(-1, 0.5, 0, 0, 0, -1, 0, 1, 0, 1, 0, 0),
		C1 = CFrame.new(0.5, 0.5, 0, 0, 0, -1, 0, 1, 0, 1, 0, 0),
	},
	["Right Hip"] = {
		C0 = CFrame.new(1, -1, 0, 0, 0, 1, 0, 1, 0, -1, 0, 0),
		C1 = CFrame.new(0.5, 1, 0, 0, 0, 1, 0, 1, 0, -1, 0, 0),
	},
	["Left Hip"] = {
		C0 = CFrame.new(-1, -1, 0, 0, 0, -1, 0, 1, 0, 1, 0, 0),
		C1 = CFrame.new(-0.5, 1, 0, 0, 0, -1, 0, 1, 0, 1, 0, 0),
	},
}
local R6_ARM_SIZE = Vector3.new(1, 2, 1)

-- Puts the limbs on the standard R6 joints and arm size, so the default animation moves a normal body.
local function restoreRestPose(character)
	local torso = character:FindFirstChild("Torso")
	if not torso then return end
	for name, rest in pairs(R6_REST) do
		local motor = torso:FindFirstChild(name)
		if motor then
			if motor.C0 ~= rest.C0 then motor.C0 = rest.C0 end
			if motor.C1 ~= rest.C1 then motor.C1 = rest.C1 end
		end
	end
	for _, side in ipairs({ "Right", "Left" }) do
		local arm = character:FindFirstChild(side .. " Arm")
		if arm and arm.Size ~= R6_ARM_SIZE then
			arm.Size = R6_ARM_SIZE
		end
	end
end

-- The default R6 Animate script drives every limb, which would overwrite the leg rest pose. Its `Disabled`
-- property is set here and replicates to the player's client, where the script runs.
local function setAnimate(character, enabled)
	local animate = character:FindFirstChild("Animate")
	if animate and animate:IsA("LocalScript") and animate.Disabled == enabled then
		animate.Disabled = not enabled
	end
end

local function restLegs(character)
	local torso = character:FindFirstChild("Torso")
	if not torso then return end
	for _, side in ipairs({ "Right", "Left" }) do
		local motor = torso:FindFirstChild(side .. " Hip")
		if motor then
			local rest = originalC0(motor)
			if motor.Transform ~= CFrame.new() then motor.Transform = CFrame.new() end
			if motor.C0 ~= rest then motor.C0 = rest end
		end
	end
end

-- Walk swing for the legs (only with Config.AnimateLegs). Phase advances with ground speed.
local function poseLegs(character, root, s, dt)
	local velocity = root.AssemblyLinearVelocity
	local speed = Vector3.new(velocity.X, 0, velocity.Z).Magnitude
	s.walkPhase += dt * speed * 0.5
	local swing = math.sin(s.walkPhase) * 0.5 * math.clamp(speed / 16, 0, 1)

	local torso = character:FindFirstChild("Torso")
	if not torso then return end
	local look = root.CFrame.LookVector
	for _, side in ipairs({ "Right", "Left" }) do
		local motor = torso:FindFirstChild(side .. " Hip")
		local leg = character:FindFirstChild(side .. " Leg")
		if motor and leg then
			local hip = (torso.CFrame * originalC0(motor)).Position
			local phase = side == "Right" and swing or -swing
			local travel = (-Vector3.yAxis * math.cos(phase) + look * math.sin(phase)).Unit
			placeMotor(motor, hip + travel * (leg.Size.Y / 2), travel, look)
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Bow: the upper body leans forward from the hips and comes back up
----------------------------------------------------------------------------------------------------

-- Leaning the torso by Q (in the torso's space, about the hips) carries the head, neck and arms with it. The root joint's
-- C0 tilts the torso, and each hip's C0 is changed by Q's inverse so the legs stay exactly where they were.
-- This runs last in each heartbeat (after the pose and rest-pose code, which also write the hips), so it wins.
local function bowTilt(angle)
	return CFrame.new(0, -1, 0) * CFrame.Angles(-angle, 0, 0) * CFrame.new(0, 1, 0)
end

-- 0..1 across the bow: down for the first 30% of Config.BowTime, held, then back up for the last 30%.
local function bowAmount(t)
	local u = t / Config.BowTime
	if u <= 0 or u >= 1 then return 0 end
	if u < 0.3 then return smoothstep01(u / 0.3) end
	if u > 0.7 then return smoothstep01((1 - u) / 0.3) end
	return 1
end

local function applyBow(character, s, dt)
	local torso = character:FindFirstChild("Torso")
	local root = character:FindFirstChild("HumanoidRootPart")
	local rootJoint = root and root:FindFirstChild("RootJoint")
	if not (torso and rootJoint and rootJoint:IsA("Motor6D")) then
		s.bow = nil
		return
	end

	local amount = 0
	if s.bow then
		s.bow.t += dt
		amount = bowAmount(s.bow.t)
		if s.bow.t >= Config.BowTime then s.bow = nil end
	end
	if amount <= 0 and not s.bowBase then return end -- not bowing and nothing to put back

	local hips = { torso:FindFirstChild("Right Hip"), torso:FindFirstChild("Left Hip") }
	if not s.bowBase then
		for _, hip in ipairs(hips) do originalC0(hip) end -- remember the true rest pose before touching the hips
		s.bowBase = { root = { rootJoint.C0, rootJoint.C1 }, hips = {} }
		s.bowWritten = {}
	end
	local base, written = s.bowBase, s.bowWritten

	if amount > 0 then
		local q = bowTilt(math.rad(Config.BowAngle) * amount)
		rootJoint.C0 = base.root[1] * base.root[2]:Inverse() * q * base.root[2]
		for _, hip in ipairs(hips) do
			-- If something else wrote the hip this frame, take that as the new unbent value.
			if written[hip] == nil or hip.C0 ~= written[hip] then base.hips[hip] = hip.C0 end
			local value = q:Inverse() * base.hips[hip]
			hip.C0 = value
			written[hip] = value
		end
	else
		-- The bow is over: put everything back.
		rootJoint.C0 = base.root[1]
		for _, hip in ipairs(hips) do
			if written[hip] ~= nil and hip.C0 == written[hip] and base.hips[hip] then
				hip.C0 = base.hips[hip]
			end
		end
		s.bowBase = nil
		s.bowWritten = nil
	end
end

----------------------------------------------------------------------------------------------------
-- Per-frame update
----------------------------------------------------------------------------------------------------

local function updatePose(character, s, dt)
	local root = character:FindFirstChild("HumanoidRootPart")
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	local blade = character:FindFirstChild("Blade")
	local bladeWeld = blade and blade:FindFirstChild("BladeWeld")
	if not (root and humanoid and humanoid.Health > 0 and bladeWeld and character:FindFirstChild("Right Arm")) then return end

	-- A new character starts with the default animation on or off as Config.LegAnimation says.
	if not s.animateInit and character:FindFirstChild("Animate") then
		s.animateInit = true
		setAnimate(character, Config.LegAnimation == true)
	end

	-- Ease the guard and the sheathe, advance a quick-draw slash.
	s.guardBlend += math.clamp((s.guarding and 1 or 0) - s.guardBlend, -dt / Config.GuardBlendTime, dt / Config.GuardBlendTime)
	local sheatheStep = dt / Config.SheatheTime
	s.sheatheBlend += math.clamp((s.sheathed and 1 or 0) - s.sheatheBlend, -sheatheStep, sheatheStep)
	if s.slash then
		s.slash.t += dt
		if s.slash.t >= Config.QuickDrawTime then s.slash = nil end
	end

	local defaultMode = s.sheathed and s.sheatheBlend >= 1

	-- The saya follows the draw path (on the hip at both ends).
	local sayaBody = character:FindFirstChild("Saya") and character.Saya:FindFirstChild("SayaBody")
	local sayaWeld = sayaBody and sayaBody:FindFirstChild("SayaWeld")
	if sayaWeld then
		setWeld(sayaWeld, sayaFrameAt(1 - s.sheatheBlend))
	end

	-- The blade: pinned to the hip when fully sheathed, otherwise smoothed toward its target.
	local target = computeBladeFrame(character, s)
	if not target then return end
	if defaultMode or not s.frame then
		s.frame = target
	else
		-- A missing arm also makes the blade slower to move.
		local armFactor = s.armsMissing == 0 and 1 or (s.armsMissing == 1 and Config.OneArmResponsiveness or Config.NoArmsResponsiveness)
		s.frame = s.frame:Lerp(target, 1 - math.exp(-s.responsiveness * armFactor * dt))
	end
	setWeld(bladeWeld, s.frame)

	-- Blade fully sheathed: the default animation takes over the whole body.
	if defaultMode then
		restoreRestPose(character)
		if not s.animationActive then
			s.animationActive = true
			releaseArms(character) -- the arms go back on their shoulder motors, for the animation
			setAnimate(character, true)
		end
		-- Self-heal: a fully sheathed character always has its shoulder motors on and the animation running.
		local torso = character:FindFirstChild("Torso")
		local right = torso and torso:FindFirstChild("Right Shoulder")
		local left = torso and torso:FindFirstChild("Left Shoulder")
		if (right and not right.Enabled) or (left and not left.Enabled) then
			releaseArms(character)
		end
		setAnimate(character, true)
		return
	end
	if s.animationActive then
		s.animationActive = false
		if not Config.LegAnimation then setAnimate(character, false) end
	end

	-- Both hands on the blade. The grip is the blade's base; its LookVector points to the tip.
	local rootCF = root.CFrame
	local bladeWorld = rootCF * s.frame
	local dir = bladeWorld.LookVector
	local grip = (bladeWorld * CFrame.new(0, 0, HALF)).Position
	local look = rootCF.LookVector

	-- Drawing / sheathing: the hands come up from hanging at the sides to the hilt and the saya, and back.
	local p = 1 - s.sheatheBlend
	local reach = smoothstep01(p / P_REACH)
	local function blended(handTarget, side)
		if reach >= 1 then return handTarget end
		local shoulder, _, arm = shoulderOf(character, side)
		if not shoulder then return handTarget end
		local rest = shoulder - Vector3.yAxis * (restArmLength(arm) - JOINT_DROP)
		return rest:Lerp(handTarget, reach)
	end
	local stretch = s.sheatheBlend > 0 and Config.DrawArmStretch or nil

	local rightHand = poseArm(character, "Right", blended(grip, "Right"), look, stretch)
	if rightHand then
		-- The left hand holds the saya until it is back on the hip, then joins the grip.
		local leftTarget = rightHand + dir * Config.WeaponHandSpacing
		if s.sheatheBlend > 0 and sayaBody then
			local sayaWorld = rootCF * sayaFrameAt(p)
			leftTarget = sayaHold(sayaWorld):Lerp(leftTarget, smoothstep01((p - P_SAYA) / (1 - P_SAYA)))
		end
		poseArm(character, "Left", blended(leftTarget, "Left"), look, stretch)
	else
		warnOnce("Right arm pose failed: no Torso 'Right Shoulder' motor or 'Right Arm' part found.")
	end

	-- Legs: with Config.LegAnimation the default animation drives them, so they are left alone here.
	if Config.LegAnimation then
		return
	elseif Config.AnimateLegs then
		poseLegs(character, root, s, dt)
	else
		restLegs(character)
	end
end

local function update(character, s, dt)
	updatePose(character, s, dt)
	applyBow(character, s, dt)
end

----------------------------------------------------------------------------------------------------
-- Public API (called by CombatService and the Aim remote)
----------------------------------------------------------------------------------------------------

-- Guard button held or released. Not while sheathed.
function WeaponService.setGuard(character, held)
	local s = getState(character)
	s.guarding = held == true and not s.sheathed
end

-- The blade goes to the hip or comes out again.
function WeaponService.setSheathed(character, sheathed)
	local s = getState(character)
	s.sheathed = sheathed == true
	if s.sheathed then s.guarding = false end
end

-- A quick-draw slash: the blade is out at once and sweeps in `direction` ("Right", "Up" or "Down").
function WeaponService.startSlash(character, direction)
	local s = getState(character)
	s.sheathed = false
	s.sheatheBlend = 0
	s.guarding = false
	s.aim = Vector2.zero
	s.slash = { direction = direction, t = 0 }
end

-- Starts the bow pose (Config.BowTime). Returns false if the character is already bowing.
function WeaponService.bow(character)
	local s = getState(character)
	if s.bow then return false end
	s.bow = { t = 0 }
	return true
end

-- How fast the blade follows its target (lowered while weakened).
function WeaponService.setResponsiveness(character, value)
	getState(character).responsiveness = value
end

-- How many arms are cut off (0, 1 or 2); set by CombatService after it checks the character for missing pieces.
function WeaponService.setArmsMissing(character, count)
	getState(character).armsMissing = count
end

function WeaponService.start()
	-- The client's cursor, as a position inside its circle (-1..1 on each axis).
	Remotes.Aim.OnServerEvent:Connect(function(player, x, y)
		local character = player.Character
		if not character or typeof(x) ~= "number" or typeof(y) ~= "number" then return end
		if x ~= x or y ~= y or math.abs(x) == math.huge or math.abs(y) == math.huge then return end
		local aim = Vector2.new(x, y)
		if aim.Magnitude > 1 then aim = aim.Unit end
		getState(character).aim = aim
	end)

	RunService.Heartbeat:Connect(function(dt)
		for _, player in ipairs(Players:GetPlayers()) do
			local character = player.Character
			if character then
				update(character, getState(character), dt)
			end
		end
	end)
end

return WeaponService
