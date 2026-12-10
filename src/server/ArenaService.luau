-- The open arena: a big shared arena (Workspace.OpenArena, a scaled copy of the sumo dojo) where any two players
-- inside it can fight without a 1v1.
--   * Players enter through a ProximityPrompt on a glowing pad in the lobby ("ArenaPortal", built next to the spawn
--     if the place doesn't have one) and leave through a prompt pad on each side of the arena. Dying sends you to
--     the lobby spawn like everywhere else.
--   * Every Config.ArenaScanInterval the server works out who is inside the arena and sets the player attribute
--     "InArena". CombatService lets two players fight when both have it (and clients lock on to each other with it).
--     Match fighters, practicing players and dead players are never inside.
--   * A kill in the arena counts toward the all-time leaderboards, earns coins, builds a streak, and sets the victim's "KilledBy" attribute, which
--     the client's kill-cam reads.
--   * Bowing (see onBow): two players in the arena who bow to each other start a 1v1.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")
local Config = require(ReplicatedStorage.Shared.Config)
local Remotes = require(ReplicatedStorage.Shared.Remotes)
local RoundState = require(script.Parent.RoundState)
local CombatService = require(script.Parent.CombatService)
local DismemberService = require(script.Parent.DismemberService)
local WeaponService = require(script.Parent.WeaponService)
local GameService = require(script.Parent.GameService)
local LeaderboardService = require(script.Parent.LeaderboardService)
local ProgressionService = require(script.Parent.ProgressionService)

local ArenaService = {}

local arena = nil -- the OpenArena model
local bounds = nil -- { center, halfX, halfZ, minY, maxY } of the zone that counts as inside

local function isAlive(character)
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	return humanoid ~= nil and humanoid.Health > 0 and character:FindFirstChild("HumanoidRootPart") ~= nil
end

local function isFighter(player)
	return RoundState.active and RoundState.fighters[player] == true
end

local function findBounds()
	arena = Workspace:FindFirstChild(Config.OpenArenaName)
	if not arena then
		warn("ArenaService: no '" .. Config.OpenArenaName .. "' model in Workspace; the open arena is off")
		return false
	end
	-- The stone foundation is the arena's footprint (the roof overhangs it).
	local base = arena:FindFirstChild("Arena_Foundation_Node") or arena
	local cf, size = base:GetBoundingBox()
	local margin = Config.ArenaZoneMargin
	bounds = {
		center = cf.Position,
		halfX = size.X / 2 + margin,
		halfZ = size.Z / 2 + margin,
		minY = cf.Position.Y - size.Y / 2 - 10,
		maxY = cf.Position.Y + size.Y / 2 + 400,
	}
	return true
end

-- Whether a world position is inside the arena's zone.
function ArenaService.contains(position)
	if not bounds then return false end
	return math.abs(position.X - bounds.center.X) <= bounds.halfX
		and math.abs(position.Z - bounds.center.Z) <= bounds.halfZ
		and position.Y >= bounds.minY and position.Y <= bounds.maxY
end

function ArenaService.isInArena(player)
	return player:GetAttribute("InArena") == true
end

-- The floor height of the arena at (x, z): a ray from just above the floor (under the roof) straight down.
local function floorAt(x, z)
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	params.FilterDescendantsInstances = { arena }
	local result = Workspace:Raycast(Vector3.new(x, bounds.minY + 40, z), Vector3.new(0, -200, 0), params)
	return result and result.Position.Y or (bounds.minY + 14)
end

-- Where a player who enters lands: a random spot on a ring around the arena center (outside the dohyo platform).
local function entryPoint()
	local angle = math.random() * math.pi * 2
	local x = bounds.center.X + math.cos(angle) * bounds.halfX * Config.ArenaSpawnRadius
	local z = bounds.center.Z + math.sin(angle) * bounds.halfZ * Config.ArenaSpawnRadius
	return Vector3.new(x, floorAt(x, z) + 3.5, z)
end

local function canMove(player)
	if not isAlive(player.Character) then return false end
	if isFighter(player) or player:GetAttribute("Practicing") then return false end
	return true
end

function ArenaService.enter(player)
	if not (bounds and canMove(player)) then return end
	local root = player.Character.HumanoidRootPart
	local point = entryPoint()
	root.CFrame = CFrame.lookAt(point, Vector3.new(bounds.center.X, point.Y, bounds.center.Z))
end

function ArenaService.leave(player)
	if not canMove(player) then return end
	local spawn = Workspace:FindFirstChildWhichIsA("SpawnLocation")
	local root = player.Character.HumanoidRootPart
	if spawn then
		root.CFrame = spawn.CFrame + Vector3.new(0, 4, 0)
	end
end

-- A glowing pad with a floating label and a ProximityPrompt.
local function makePad(name, position, color, label, actionText, objectText, onTriggered)
	local pad = Instance.new("Part")
	pad.Name = name
	pad.Shape = Enum.PartType.Cylinder
	pad.Size = Vector3.new(0.4, 7, 7) -- a cylinder's axis is X, so this lies flat
	pad.CFrame = CFrame.new(position) * CFrame.Angles(0, 0, math.rad(90))
	pad.Anchored = true
	pad.CanCollide = false
	pad.Material = Enum.Material.Neon
	pad.Color = color
	pad.Parent = Workspace

	local gui = Instance.new("BillboardGui")
	gui.Size = UDim2.fromOffset(200, 40)
	gui.StudsOffset = Vector3.new(0, 5, 0)
	gui.AlwaysOnTop = false
	gui.MaxDistance = 80
	gui.Parent = pad
	local text = Instance.new("TextLabel")
	text.Size = UDim2.fromScale(1, 1)
	text.BackgroundTransparency = 1
	text.Font = Enum.Font.GothamBold
	text.TextSize = 20
	text.TextColor3 = Color3.new(1, 1, 1)
	text.TextStrokeTransparency = 0.3
	text.Text = label
	text.Parent = gui

	ArenaService.attachPrompt(pad, actionText, objectText, onTriggered)
	return pad
end

function ArenaService.attachPrompt(part, actionText, objectText, onTriggered)
	local prompt = Instance.new("ProximityPrompt")
	prompt.ActionText = actionText
	prompt.ObjectText = objectText
	prompt.HoldDuration = 0.4
	prompt.MaxActivationDistance = 12
	prompt.RequiresLineOfSight = false
	prompt.Parent = part
	prompt.Triggered:Connect(onTriggered)
end

local function buildPortal()
	local existing = Workspace:FindFirstChild(Config.ArenaPortalName)
	if existing and existing:IsA("BasePart") then
		ArenaService.attachPrompt(existing, "Enter", "Open Arena", ArenaService.enter)
		return
	end
	-- No portal in the place: put one beside the lobby spawn, on the floor.
	local spawn = Workspace:FindFirstChildWhichIsA("SpawnLocation")
	if not spawn then return end
	local spot = spawn.Position + spawn.CFrame.RightVector * 14
	local result = Workspace:Raycast(spot + Vector3.new(0, 20, 0), Vector3.new(0, -60, 0))
	local floorY = result and result.Position.Y or spawn.Position.Y - spawn.Size.Y / 2
	makePad(Config.ArenaPortalName, Vector3.new(spot.X, floorY + 0.25, spot.Z), Color3.fromRGB(255, 120, 40),
		"OPEN ARENA", "Enter", "Open Arena", ArenaService.enter)
end

local function buildExits()
	local offset = 14 -- studs in from the edge of the foundation
	local spots = {
		Vector3.new(bounds.center.X, 0, bounds.center.Z + bounds.halfZ - offset),
		Vector3.new(bounds.center.X, 0, bounds.center.Z - bounds.halfZ + offset),
		Vector3.new(bounds.center.X + bounds.halfX - offset, 0, bounds.center.Z),
		Vector3.new(bounds.center.X - bounds.halfX + offset, 0, bounds.center.Z),
	}
	for i, spot in ipairs(spots) do
		makePad("ArenaExit" .. i, Vector3.new(spot.X, floorAt(spot.X, spot.Z) + 0.25, spot.Z), Color3.fromRGB(80, 170, 255),
			"LEAVE ARENA", "Leave", "Back to the lobby", ArenaService.leave)
	end
end

-- Lock-on warnings. A client reports who it is locked on to (LockTarget); while both players are alive and in the
-- arena, the target gets the player attribute "LockedOnBy" ("<userId>,<userId>,...") that the client's red arrow
-- reads, and a toast the first time someone locks on.
local lockedOn = {} -- [Player] = the Player they are locked on to
local knownLockers = setmetatable({}, { __mode = "k" }) -- [target] = { [locker] = true }, to toast only new lockers

local function updateWarnings()
	local by = {} -- [target] = list of lockers
	for locker, target in pairs(lockedOn) do
		if locker.Parent == Players and target.Parent == Players and isAlive(locker.Character) and isAlive(target.Character)
			and ArenaService.isInArena(locker) and ArenaService.isInArena(target) then
			by[target] = by[target] or {}
			table.insert(by[target], locker)
		end
	end
	for _, player in ipairs(Players:GetPlayers()) do
		local lockers = by[player] or {}
		table.sort(lockers, function(a, b) return a.UserId < b.UserId end)
		local ids, now, before = {}, {}, knownLockers[player] or {}
		for _, locker in ipairs(lockers) do
			table.insert(ids, tostring(locker.UserId))
			now[locker] = true
			if not before[locker] then
				Remotes.Notice:FireClient(player, locker.DisplayName .. " locked on to you")
			end
		end
		knownLockers[player] = now
		local value = #ids > 0 and table.concat(ids, ",") or nil
		if player:GetAttribute("LockedOnBy") ~= value then
			player:SetAttribute("LockedOnBy", value)
		end
	end
end

-- Who is inside the arena right now (the "InArena" attribute).
local function scan()
	for _, player in ipairs(Players:GetPlayers()) do
		local character = player.Character
		local root = character and character:FindFirstChild("HumanoidRootPart")
		local inside = false
		if root and isAlive(character) and not isFighter(player) and not player:GetAttribute("Practicing") then
			inside = ArenaService.contains(root.Position)
		end
		if inside ~= ArenaService.isInArena(player) then
			player:SetAttribute("InArena", inside or nil)
			if not inside and isAlive(character) then
				DismemberService.restore(character) -- leaving the arena heals cut-off limbs (they stay cut while you fight)
			end
		end
	end
	updateWarnings()
end

-- Arena kills count toward the all-time leaderboards, earn coins and skill points, and build a streak (player
-- attribute "ArenaStreak", reset by dying). Killing the same player again within Config.ArenaKillRepeatTime counts for
-- nothing, so friends can't farm each other.
local lastKillOf = {} -- [killer] = { [victim] = os.clock() }

local function onDeath(player, character)
	player:SetAttribute("ArenaStreak", nil)
	if not ArenaService.isInArena(player) then return end
	local last = CombatService.getLastAttacker(character)
	if not last or last.player == player or not ArenaService.isInArena(last.player) then return end
	if os.clock() - last.time > Config.KillCredit then return end
	local killer = last.player
	player:SetAttribute("KilledBy", string.format("%d|%f", killer.UserId, os.clock()))
	Remotes.Notice:FireClient(player, "Defeated by " .. killer.DisplayName)

	local history = lastKillOf[killer] or {}
	lastKillOf[killer] = history
	local before = history[player]
	history[player] = os.clock()
	if before and os.clock() - before < Config.ArenaKillRepeatTime then
		Remotes.Notice:FireClient(killer, "You defeated " .. player.DisplayName .. " (again - no credit)")
		return
	end
	local streak = (killer:GetAttribute("ArenaStreak") or 0) + 1
	killer:SetAttribute("ArenaStreak", streak)
	LeaderboardService.recordKill(killer)
	ProgressionService.onKill(killer, "arena")
	local text = "You defeated " .. player.DisplayName
	if streak >= 2 then
		text ..= " - streak of " .. streak
	end
	Remotes.Notice:FireClient(killer, text)
end

local function watch(player)
	local function onCharacter(character)
		local humanoid = character:WaitForChild("Humanoid", 5)
		if humanoid then
			humanoid.Died:Connect(function()
				onDeath(player, character)
			end)
		end
	end
	player.CharacterAdded:Connect(onCharacter)
	if player.Character then
		task.spawn(onCharacter, player.Character)
	end
end

-- Bowing: a player locked on to another player in the arena presses the Bow key and the client sends that player.
-- The server checks both are alive, inside the arena and close enough, plays the bow pose, and remembers the offer for
-- Config.BowWindow seconds. If the other player has already bowed to this one within that time, the two are sent to a
-- 1v1 (GameService.requestDuel: lobby countdown, duel intro, first to KillsToWin, then back to the lobby).
local offers = {} -- [Player] = { target = Player, at = os.clock() }
local lastBowAt = setmetatable({}, { __mode = "k" })

local function notice(player, text)
	Remotes.Notice:FireClient(player, text)
end

local function onBow(player, target)
	if typeof(target) ~= "Instance" or not target:IsA("Player") or target == player or target.Parent ~= Players then return end
	local now = os.clock()
	if now - (lastBowAt[player] or -math.huge) < Config.BowCooldown then return end
	if not (isAlive(player.Character) and isAlive(target.Character)) then return end
	if not (ArenaService.isInArena(player) and ArenaService.isInArena(target)) then
		notice(player, "You can only bow to a player in the arena")
		return
	end
	local distance = (player.Character.HumanoidRootPart.Position - target.Character.HumanoidRootPart.Position).Magnitude
	if distance > Config.BowRange then
		notice(player, target.DisplayName .. " is too far away to bow to")
		return
	end

	lastBowAt[player] = now
	WeaponService.bow(player.Character)

	local theirs = offers[target]
	if theirs and theirs.target == player and now - theirs.at <= Config.BowWindow then
		-- Both have bowed: start the duel.
		offers[target] = nil
		offers[player] = nil
		local ok, reason = GameService.requestDuel(player, target)
		if ok then
			notice(player, "You and " .. target.DisplayName .. " bowed - the duel is starting")
			notice(target, "You and " .. player.DisplayName .. " bowed - the duel is starting")
		else
			notice(player, reason)
			notice(target, reason)
		end
		return
	end

	offers[player] = { target = target, at = now }
	notice(player, "You bow to " .. target.DisplayName .. " - waiting for them to bow back")
	notice(target, player.DisplayName .. " bows to you - lock on to them and bow back (Bow key) to start a 1v1")
end

function ArenaService.start()
	if not findBounds() then return end
	buildPortal()
	buildExits()
	Remotes.Bow.OnServerEvent:Connect(onBow)
	Remotes.LockTarget.OnServerEvent:Connect(function(player, target)
		if target == nil then
			lockedOn[player] = nil
		elseif typeof(target) == "Instance" and target:IsA("Player") and target ~= player then
			lockedOn[player] = target
		end
		updateWarnings()
	end)
	Players.PlayerRemoving:Connect(function(player)
		offers[player] = nil
		lockedOn[player] = nil
		lastKillOf[player] = nil
	end)
	for _, player in ipairs(Players:GetPlayers()) do
		watch(player)
	end
	Players.PlayerAdded:Connect(watch)
	task.spawn(function()
		while true do
			task.wait(Config.ArenaScanInterval)
			scan()
		end
	end)
end

return ArenaService
