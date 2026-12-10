-- Coins, skill points, the shop and the skill tree, on top of ProfileService (the saved data).
--   * Earning: GameService / ArenaService call onKill and onMatchEnd. A kill earns coins and counts toward a skill
--     point (every Config.KillsPerSkillPoint kills); finishing or winning a duel earns coins.
--   * The client's Shop screen sends ShopAction requests (Buy / Equip / Unequip / Unlock / Respec); everything is
--     checked here, and the client only ever receives a snapshot (the Profile remote) to display.
--   * Cosmetics: equipped items become player attributes "Equip_<Slot>" (see Shop.luau); this module also tints the
--     blade and adds the trail.
--   * Skills: CombatService asks mod() (multipliers) and add() (flat bonuses) for the keys in SkillTree.lua. They are
--     off for the two fighters of a duel unless Config.SkillsInDuels is true. Max health is applied here (polled), and
--     the dash cooldown is published as the player attribute "DashCooldownMult" for the client's dash bar.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Config = require(ReplicatedStorage.Shared.Config)
local Remotes = require(ReplicatedStorage.Shared.Remotes)
local Shop = require(ReplicatedStorage.Shared.Shop)
local SkillTree = require(ReplicatedStorage.Shared.SkillTree)
local RoundState = require(script.Parent.RoundState)
local ProfileService = require(script.Parent.ProfileService)

local ProgressionService = {}

local effects = {} -- [Player] = aggregated skill effects (SkillTree.aggregate)
local lastAction = {} -- [Player] = os.clock() of their last shop / skill request
local ACTION_GAP = 0.2

local function notify(player, text)
	Remotes.Notice:FireClient(player, text)
end

----------------------------------------------------------------------------------------------------
-- Skill modifiers
----------------------------------------------------------------------------------------------------

local function skillsActive(player)
	if Config.SkillsInDuels then return true end
	return not (RoundState.active and RoundState.fighters[player])
end

-- Multiplier from the player's skills for `key` (1 = no change). Players without skills, dummies (nil) and duel
-- fighters get 1.
function ProgressionService.mod(player, key)
	local e = player and effects[player]
	if not e or not skillsActive(player) then return 1 end
	return e[key] or 1
end

-- Flat bonus from the player's skills for `key` (0 = none).
function ProgressionService.add(player, key)
	local e = player and effects[player]
	if not e or not skillsActive(player) then return 0 end
	return e[key] or 0
end

----------------------------------------------------------------------------------------------------
-- Snapshot to the client, attributes, cosmetics
----------------------------------------------------------------------------------------------------

local function snapshot(player, gained)
	local p = ProfileService.get(player)
	if not p then return end
	Remotes.Profile:FireClient(player, {
		coins = p.coins, points = p.points, kills = p.kills, owned = p.owned, equipped = p.equipped,
		skills = p.skills, unsaved = ProfileService.isVolatile(player),
	}, gained)
end

-- Tints the blade and adds or removes the trail for the player's current character.
local function dressCharacter(player, character)
	task.spawn(function()
		local katana = character:WaitForChild("Katana", 8)
		local blade = character:WaitForChild("Blade", 8)
		if not (katana and blade) or character.Parent == nil then return end

		local tint = Shop.equipped(player, "BladeTint")
		for _, part in ipairs(katana:GetChildren()) do
			if part:IsA("BasePart") and string.sub(part.Name, 1, 6) == "Blade_" then
				part.Color = tint and tint.color or Color3.new(1, 1, 1)
			end
		end

		for _, name in ipairs({ "CosmeticTrail", "CosmeticTrailTip", "CosmeticTrailBase" }) do
			local old = blade:FindFirstChild(name)
			if old then old:Destroy() end
		end
		local item = Shop.equipped(player, "Trail")
		if not item then return end
		local half = Config.WeaponLength / 2
		local tip = Instance.new("Attachment")
		tip.Name = "CosmeticTrailTip"
		tip.Position = Vector3.new(0, 0, -half) -- the blade's tip is -Z
		tip.Parent = blade
		local base = Instance.new("Attachment")
		base.Name = "CosmeticTrailBase"
		base.Position = Vector3.new(0, 0, -half + 1.6)
		base.Parent = blade
		local trail = Instance.new("Trail")
		trail.Name = "CosmeticTrail"
		trail.Attachment0 = tip
		trail.Attachment1 = base
		trail.Lifetime = 0.3
		trail.MinLength = 0.05
		trail.LightEmission = 0.6
		trail.FaceCamera = true
		trail.Color = ColorSequence.new(item.color, item.color2 or item.color)
		trail.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.15), NumberSequenceKeypoint.new(1, 1) })
		trail.Parent = blade
		-- Only while the blade is drawn: the katana's blade parts fade out when it is sheathed.
		local gauge = katana:FindFirstChild("Blade_Lower") or katana:FindFirstChild("Blade_Upper")
		if gauge then
			local function sync()
				trail.Enabled = gauge.Transparency < 0.5
			end
			sync()
			gauge:GetPropertyChangedSignal("Transparency"):Connect(sync)
		end
	end)
end

-- Publishes everything the rest of the game reads from attributes, and refreshes the cosmetics.
local function refreshPlayer(player)
	local p = ProfileService.get(player)
	if not p then return end
	effects[player] = SkillTree.aggregate(p.skills)
	for _, slot in ipairs(Shop.slots) do
		player:SetAttribute("Equip_" .. slot.id, p.equipped[slot.id])
	end
	if player.Character then
		dressCharacter(player, player.Character)
	end
end

----------------------------------------------------------------------------------------------------
-- Earning
----------------------------------------------------------------------------------------------------

function ProgressionService.addCoins(player, amount)
	local p = ProfileService.get(player)
	if not p or amount <= 0 then return end
	p.coins += amount
	ProfileService.markDirty(player)
	snapshot(player, amount)
end

-- A kill was credited to `player` ("duel" or "arena"): coins, and every Config.KillsPerSkillPoint kills a skill point.
function ProgressionService.onKill(player, kind)
	local p = ProfileService.get(player)
	if not p then return end
	p.kills += 1
	local earnedPoint = p.kills % Config.KillsPerSkillPoint == 0
	if earnedPoint then
		p.points += 1
		notify(player, "Skill point earned! Open the shop screen to spend it")
	end
	ProgressionService.addCoins(player, kind == "arena" and Config.CoinsPerArenaKill or Config.CoinsPerKill)
end

-- A duel finished: everyone who fought gets a little, the winner more.
function ProgressionService.onMatchEnd(winner, fighters)
	for _, player in ipairs(fighters) do
		if player.Parent == Players then
			local amount = Config.CoinsPerMatchPlayed + (player == winner and Config.CoinsPerMatchWin or 0)
			ProgressionService.addCoins(player, amount)
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Requests from the shop screen
----------------------------------------------------------------------------------------------------

local function buy(player, p, id)
	local item = type(id) == "string" and Shop.byId[id] or nil
	if not item or p.owned[id] then return end
	if p.coins < item.price then
		notify(player, "Not enough coins")
		return
	end
	p.coins -= item.price
	p.owned[id] = true
	if not p.equipped[item.slot] then
		p.equipped[item.slot] = id
	end
	notify(player, "Bought " .. item.name)
end

local function equip(player, p, id)
	local item = type(id) == "string" and Shop.byId[id] or nil
	if not item or not p.owned[id] then return end
	p.equipped[item.slot] = id
end

local function unequip(player, p, slot)
	if type(slot) ~= "string" then return end
	for _, s in ipairs(Shop.slots) do
		if s.id == slot then
			p.equipped[slot] = nil
		end
	end
end

local function unlock(player, p, id)
	if type(id) ~= "string" or not SkillTree.canUnlock(id, p.skills) then return end
	local node = SkillTree.byId[id]
	if p.points < node.cost then
		notify(player, "Not enough skill points")
		return
	end
	p.points -= node.cost
	p.skills[id] = true
	notify(player, "Unlocked " .. node.name)
end

local function respec(player, p)
	if next(p.skills) == nil then return end
	if p.coins < Config.RespecCost then
		notify(player, "Respec costs " .. Config.RespecCost .. " coins")
		return
	end
	p.coins -= Config.RespecCost
	p.points += SkillTree.spent(p.skills)
	p.skills = {}
	notify(player, "Skills reset - points refunded")
end

local function onAction(player, action, arg)
	local p = ProfileService.get(player)
	if not p or type(action) ~= "string" then return end
	if action == "Sync" then -- the client just started and wants the current numbers
		snapshot(player)
		return
	end
	local now = os.clock()
	if lastAction[player] and now - lastAction[player] < ACTION_GAP then return end
	lastAction[player] = now

	if action == "Buy" then buy(player, p, arg)
	elseif action == "Equip" then equip(player, p, arg)
	elseif action == "Unequip" then unequip(player, p, arg)
	elseif action == "Unlock" then unlock(player, p, arg)
	elseif action == "Respec" then respec(player, p)
	else return end

	ProfileService.markDirty(player)
	refreshPlayer(player)
	snapshot(player)
end

----------------------------------------------------------------------------------------------------
-- Max health and the dash cooldown follow the skills (and switch off while fighting a duel)
----------------------------------------------------------------------------------------------------

local function pollSkills()
	for _, player in ipairs(Players:GetPlayers()) do
		if effects[player] then
			local dash = ProgressionService.mod(player, "DashCooldown")
			if player:GetAttribute("DashCooldownMult") ~= dash then
				player:SetAttribute("DashCooldownMult", dash)
			end
			local character = player.Character
			local humanoid = character and character:FindFirstChildOfClass("Humanoid")
			if humanoid and humanoid.Health > 0 then
				local base = character:GetAttribute("BaseMaxHealth")
				if not base then
					base = humanoid.MaxHealth
					character:SetAttribute("BaseMaxHealth", base)
				end
				local wanted = math.max(1, math.floor(base * ProgressionService.mod(player, "Health") + 0.5))
				if math.abs(humanoid.MaxHealth - wanted) > 0.01 then
					local ratio = humanoid.Health / math.max(humanoid.MaxHealth, 1)
					humanoid.MaxHealth = wanted
					humanoid.Health = math.min(wanted, math.max(1, ratio * wanted))
				end
			end
		end
	end
end

function ProgressionService.start()
	ProfileService.loaded:Connect(function(player)
		refreshPlayer(player)
		snapshot(player)
		if ProfileService.isVolatile(player) then
			notify(player, "Progress can't be saved right now - coins and skills last this session only")
		end
	end)
	-- A profile may have loaded before this module started listening.
	for _, player in ipairs(Players:GetPlayers()) do
		if ProfileService.get(player) then
			refreshPlayer(player)
			snapshot(player)
		end
	end

	local function onPlayer(player)
		player.CharacterAdded:Connect(function(character)
			if ProfileService.get(player) then
				dressCharacter(player, character)
			end
		end)
	end
	Players.PlayerAdded:Connect(onPlayer)
	for _, player in ipairs(Players:GetPlayers()) do
		onPlayer(player)
	end

	Players.PlayerRemoving:Connect(function(player)
		effects[player] = nil
		lastAction[player] = nil
	end)

	Remotes.ShopAction.OnServerEvent:Connect(onAction)

	task.spawn(function()
		while true do
			task.wait(0.5)
			pollSkills()
		end
	end)
end

return ProgressionService
