-- Blade input for R6 characters. The client only collects input and sends it; the SERVER poses the blade,
-- saya and arms (WeaponService.luau), so nothing visible about the weapon is client-side any more.
--   * Cursor: the real mouse is locked to the screen center. A virtual cursor moves with mouse movement,
--     kept inside a circle. The cursor's position inside the circle is sent to the server (Aim remote, ~30 times
--     a second); the server turns it into the blade's direction and grip. Holding Config.FreeCursorKey (or the
--     title menu being open) frees the real mouse, and the blade holds its last position until it's released.
--   * Guard, sheathe and quick draw are sent as intent (Block / Sheathe / QuickDraw remotes); the server plays
--     the animations. This script keeps a local timer for the sheathe only to know when "default mode" starts
--     (normal camera, free cursor), which is UI state, not animation.
--   * Look around, edge turning and the free-cursor lock are camera / input features and stay here.
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Config = require(ReplicatedStorage.Shared.Config)
local Remotes = require(ReplicatedStorage.Shared.Remotes)
local Controls = require(script.Parent.Controls)

local Weapon = {}

local player = Players.LocalPlayer
local camera = workspace.CurrentCamera

-- Guard state: `guarding` is the button (the server eases the blade into the guard pose).
local guarding = false

-- Sheathe state: `sheathed` is the toggle; `sheatheBlend` runs 0 (blade ready) to 1 (on the hip) over
-- Config.SheatheTime, the same time the server's animation takes. Only used to know when default mode starts.
local sheathed = false
local sheatheBlend = 0

-- Quick draw: with the blade sheathed, hold Config.QuickDrawButton and swing the mouse right, up or down
-- to draw and slash. The server plays the slash. `slash` only blocks a second quick draw while it plays,
-- `swing` is the mouse movement collected while the button is held, and `swingArmed` says whether a swing is
-- being collected right now.
local slash = nil
local swing = Vector2.zero
local swingArmed = false
local swingStart = nil -- cursor position when the swing began (see updateQuickDraw)

-- Virtual cursor: an offset in pixels from the screen center, kept inside a circle.
local aimOffset = Vector2.zero
local aimRadius = 1
local freeKeyHeld = false -- set by Main.client from the Config.FreeCursorKey input

-- Look around: while the look button is held, the mouse turns the camera (yaw/pitch offsets from the
-- body's facing, in radians) instead of moving the cursor. Both reset when the button is released.
local looking = false
local lookYaw = 0
local lookPitch = 0
local pendingTurn = 0 -- yaw the body hasn't turned to yet: from a finished look-around, or from pushing the cursor past the circle's edge
local lockedOn = false -- set by Main.client each frame (setLockedOn): the body is held on a lock-on target
local edgePitch = 0 -- camera tilt (radians, up is positive) from pushing the cursor up or down past the circle's edge
local isMenuOpen = function()
	return false
end

-- Aim sending: the cursor inside its circle (-1..1), at most 30 times a second and only when it moved.
local AIM_SEND_INTERVAL = 1 / 30
local lastAim = nil
local lastAimAt = 0

-- Screen HUD for the cursor area: a circle showing where the cursor can go, and a dot for the cursor.
local hud = Instance.new("ScreenGui")
hud.Name = "AimArea"
hud.ResetOnSpawn = false
hud.IgnoreGuiInset = true
hud.DisplayOrder = 5
hud.Enabled = false

local boundary = Instance.new("Frame")
boundary.Name = "Boundary"
boundary.AnchorPoint = Vector2.new(0.5, 0.5)
boundary.BackgroundTransparency = 1
boundary.Visible = Config.ShowAimCircle -- the circle's edge is invisible by default; the cursor still stops there
boundary.Parent = hud
local boundaryCorner = Instance.new("UICorner")
boundaryCorner.CornerRadius = UDim.new(1, 0) -- full circle
boundaryCorner.Parent = boundary
local boundaryStroke = Instance.new("UIStroke")
boundaryStroke.Color = Color3.fromRGB(255, 255, 255)
boundaryStroke.Transparency = 0.5
boundaryStroke.Thickness = 2
boundaryStroke.Parent = boundary

local reticle = Instance.new("Frame")
reticle.Name = "Reticle"
reticle.AnchorPoint = Vector2.new(0.5, 0.5)
reticle.Size = UDim2.fromOffset(8, 8)
reticle.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
reticle.BorderSizePixel = 0
reticle.Parent = hud
local reticleCorner = Instance.new("UICorner")
reticleCorner.CornerRadius = UDim.new(1, 0)
reticleCorner.Parent = reticle

-- Moves the virtual cursor by the mouse delta and keeps it inside the circle. Also sets the mouse lock
-- and shows the cursor area only while the mouse is locked.
local mouseHeldByUs = false -- true while this script has locked the mouse, so it is released once when the blade is sheathed

local function updateCursor(dt)
	-- Default mode (blade fully sheathed): no cursor circle, no mouse lock, no look-around. The normal
	-- Roblox camera and mouse controls take over, so we leave them alone.
	if Weapon.isDefaultMode() then
		edgePitch = 0
		if mouseHeldByUs then
			mouseHeldByUs = false
			UserInputService.MouseBehavior = Enum.MouseBehavior.Default
		end
		hud.Enabled = false
		if looking then
			Weapon.setLooking(false)
		end
		return
	end
	mouseHeldByUs = true

	local free = Weapon.isFree()

	-- Look button: polled every frame instead of using input events. Roblox's default camera script also
	-- binds right mouse and can mark the press as handled, so an InputBegan listener may never see it.
	local lookHeld = Controls.isDown("Look")
	if lookHeld ~= looking then
		Weapon.setLooking(lookHeld)
	end

	UserInputService.MouseBehavior = free and Enum.MouseBehavior.Default or Enum.MouseBehavior.LockCenter
	hud.Enabled = not free

	local view = camera.ViewportSize
	aimRadius = math.min(view.X, view.Y) * Config.AimRange
	if free then return end

	local delta = UserInputService:GetMouseDelta()
	if looking then
		-- Looking around: the mouse turns the camera, and the cursor (and so the blade) holds still.
		lookYaw += delta.X * Config.LookSensitivity
		local limit = math.rad(Config.LookPitchLimit)
		lookPitch = math.clamp(lookPitch - delta.Y * Config.LookSensitivity, -limit, limit)
	else
		aimOffset += Vector2.new(delta.X, delta.Y) * Config.AimSensitivity

		-- Pushing the cursor past the circle turns the body sideways (and so the camera). The vertical axis is
		-- locked: pushing up or down past the edge tilts nothing, and the camera only tilts with the look button
		-- (right mouse, above). Locked on, the body and camera stay on the target, so the push turns nothing.
		if aimOffset.Magnitude > aimRadius then
			local clamped = aimOffset.Unit * aimRadius
			local excess = aimOffset - clamped
			aimOffset = clamped
			if lockedOn then
				excess = Vector2.zero
			end
			local limit = Config.EdgeTurnMaxPixels
			pendingTurn += math.clamp(excess.X, -limit, limit) * Config.EdgeTurnSensitivity
		end
	end

	-- Draw the circle and the cursor dot.
	local center = view / 2
	boundary.Position = UDim2.fromOffset(center.X, center.Y)
	boundary.Size = UDim2.fromOffset(aimRadius * 2, aimRadius * 2)
	local dot = center + aimOffset
	reticle.Position = UDim2.fromOffset(dot.X, dot.Y)
end

-- Sends the cursor to the server (the server aims the blade and arms from it).
local function sendAim()
	local n = aimRadius > 0 and aimOffset / aimRadius or Vector2.zero
	local now = os.clock()
	if now - lastAimAt < AIM_SEND_INTERVAL then return end
	if lastAim and (n - lastAim).Magnitude < 0.003 then return end
	lastAim, lastAimAt = n, now
	Remotes.Aim:FireServer(n.X, n.Y)
end

-- While the cursor is free, the character can't walk or jump, so the body can't move away from the
-- frozen blade. The original values are saved and restored when the cursor locks again. The restored walk
-- speed is the server's "WalkSpeedTarget" attribute when it has one (it changes while the player is weakened),
-- and a server change to WalkSpeed during the lock is put back to 0.
local movementLocked = nil -- { humanoid = Humanoid, walkSpeed = number, jumpPower = number, connection = RBXScriptConnection }

local function setMovementLocked(locked)
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")

	if locked then
		if humanoid and not (movementLocked and movementLocked.humanoid == humanoid) then
			movementLocked = { humanoid = humanoid, walkSpeed = humanoid.WalkSpeed, jumpPower = humanoid.JumpPower }
			movementLocked.connection = humanoid:GetPropertyChangedSignal("WalkSpeed"):Connect(function()
				if movementLocked and movementLocked.humanoid == humanoid and humanoid.WalkSpeed ~= 0 then
					humanoid.WalkSpeed = 0
				end
			end)
		end
		if movementLocked then
			movementLocked.humanoid.WalkSpeed = 0
			movementLocked.humanoid.JumpPower = 0
		end
	elseif movementLocked then
		local saved = movementLocked
		movementLocked = nil
		if saved.connection then
			saved.connection:Disconnect()
		end
		if saved.humanoid.Parent then
			local target = saved.humanoid.Parent:GetAttribute("WalkSpeedTarget")
			saved.humanoid.WalkSpeed = target or saved.walkSpeed
			saved.humanoid.JumpPower = saved.jumpPower
		end
	end
end

-- Starts a quick-draw slash: the server is told, draws the blade at once and plays the slash (and gives it
-- its damage bonus). The cursor is re-centered so the blade settles in front when the slash ends.
local function startQuickDraw(direction)
	sheathed = false
	sheatheBlend = 0 -- no easing back from the hip; the slash takes over the blade right away
	guarding = false
	aimOffset = Vector2.zero
	lastAim = nil -- send the centered cursor straight away
	slash = { direction = direction, t = 0 }
	Remotes.QuickDraw:FireServer(direction)
	Remotes.Sheathe:FireServer(false) -- keeps the server in step even if it refused the bonus
end

-- Each frame: collects the mouse swing while the blade is sheathed and the button is held, and starts the
-- slash once it is big enough. Right, up and down count; a swing to the left does nothing.
local function updateQuickDraw(dt)
	if slash then
		slash.t += dt
		if slash.t >= Config.QuickDrawTime then
			slash = nil
		end
	end

	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	swingArmed = sheathed and slash == nil and not Weapon.isFree()
		and humanoid ~= nil and humanoid.Health > 0
		and Controls.isDown("QuickDraw")
	if not swingArmed then
		swing = Vector2.zero
		swingStart = nil
		return
	end

	-- The swing is the larger of two measures: the summed movement deltas, and how far the cursor has moved
	-- since the button went down (works even if move events carry no delta).
	local mouse = UserInputService:GetMouseLocation()
	swingStart = swingStart or mouse
	local moved = mouse - swingStart
	local total = swing
	if moved.Magnitude > swing.Magnitude then
		total = moved
	end

	if total.Magnitude < Config.QuickDrawThreshold then return end
	local direction = nil
	if math.abs(total.X) >= math.abs(total.Y) then
		if total.X > 0 then
			direction = "Right"
		end
	else
		direction = total.Y < 0 and "Up" or "Down" -- screen Y grows downward
	end
	swing = Vector2.zero
	swingStart = mouse
	if direction then
		startQuickDraw(direction)
	end
end

local function update(dt)
	updateQuickDraw(dt)
	updateCursor(dt)
	setMovementLocked(Weapon.isFree())

	-- The local sheathe timer (default mode starts when it reaches 1).
	local sheatheStep = dt / Config.SheatheTime
	sheatheBlend += math.clamp((sheathed and 1 or 0) - sheatheBlend, -sheatheStep, sheatheStep)

	-- While the cursor is free or the blade is fully sheathed, the blade holds its last aim: nothing to send.
	if Weapon.isFree() or Weapon.isDefaultMode() then return end
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if humanoid and humanoid.Health > 0 then
		sendAim()
	end
end

-- True while the cursor is free: Left Alt held, or the title menu open. Gameplay input is locked then.
function Weapon.isFree()
	return (freeKeyHeld and not Weapon.isDefaultMode()) or isMenuOpen()
end

-- True once the blade is fully sheathed: the player moves, looks and uses the mouse like in a default
-- Roblox baseplate (normal camera, free cursor, body turns toward movement). Drawing the blade ends it at once.
function Weapon.isDefaultMode()
	return sheathed and sheatheBlend >= 1
end

-- Left Alt pressed or released (called from Main.client).
function Weapon.setFreeKey(held)
	freeKeyHeld = held == true
	if freeKeyHeld then
		Weapon.setLooking(false) -- the free cursor ends any look-around
	end
end

-- Look button pressed or released (called from Main.client). Can't start while the cursor is free.
-- Releasing puts the camera back behind the body.
function Weapon.setLooking(held)
	local wasLooking = looking
	looking = held == true and not Weapon.isFree()
	if not looking then
		-- Releasing: the body will turn to where the camera was looking (see takeLookTurn), so the view
		-- stays put when the camera goes back to following the body.
		if wasLooking then
			pendingTurn += lookYaw
		end
		lookYaw, lookPitch = 0, 0
	end
end

-- The yaw (radians, right is positive) the body should turn by to face where the player was looking.
-- Returns it once and clears it. Main.client.luau applies it to the body.
function Weapon.takeLookTurn()
	local turn = pendingTurn
	pendingTurn = 0
	return turn
end

function Weapon.isLooking()
	return looking
end

-- Called every frame by Main.client: true while the player is locked onto a target. Pushing the cursor
-- past the circle's edge then does not turn the body or tilt the camera, and any tilt is dropped.
function Weapon.setLockedOn(value)
	lockedOn = value == true
	if lockedOn then
		edgePitch = 0
		pendingTurn = 0
	end
end

-- The camera's look-around offsets from the body's facing: yaw (right is positive), pitch (up is
-- positive), including any tilt from pushing the cursor past the circle's edge.
function Weapon.getLook()
	return lookYaw, lookPitch + edgePitch
end

-- Guard button held or released. Guard can't be raised while the cursor is free. (Main.client also tells the
-- server through the Block remote; the server poses the guard.)
function Weapon.setGuard(held)
	guarding = held == true and not Weapon.isFree() and not sheathed
end

-- Sheathes the blade on the left hip, or draws it again. Returns true when the blade is now sheathed.
-- The server is told: it plays the animation, and a sheathed blade can't hit, clash or guard. Not allowed while
-- the cursor is free.
function Weapon.toggleSheathe()
	if Weapon.isFree() then return sheathed end
	sheathed = not sheathed
	if sheathed then
		guarding = false
	end
	Remotes.Sheathe:FireServer(sheathed)
	return sheathed
end

function Weapon.isSheathed()
	return sheathed
end

-- menuOpenCheck: function returning true while the title menu is open (its buttons need the real mouse).
function Weapon.start(menuOpenCheck)
	isMenuOpen = menuOpenCheck or isMenuOpen
	hud.Parent = player:WaitForChild("PlayerGui")

	local function onCharacter()
		-- A new character starts with the blade drawn (the server's state for it starts that way too).
		sheathed = false
		sheatheBlend = 0
		slash = nil
		swing = Vector2.zero
		edgePitch = 0
		lastAim = nil
	end
	if player.Character then
		onCharacter()
	end
	player.CharacterAdded:Connect(onCharacter)

	-- Mouse movement for the quick-draw swing. Movement events carry the delta even while the cursor is free
	-- (default mode), unlike GetMouseDelta.
	UserInputService.InputChanged:Connect(function(input)
		if swingArmed and input.UserInputType == Enum.UserInputType.MouseMovement then
			swing += Vector2.new(input.Delta.X, input.Delta.Y)
		end
	end)

	RunService.RenderStepped:Connect(update)
end

return Weapon
