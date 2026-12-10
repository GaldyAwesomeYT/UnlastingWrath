-- Each player's saved progress: coins, skill points, kills, owned and equipped shop items, unlocked skills.
-- One DataStore record per player ("PlayerData_v1"). The record carries a session lock (this server's JobId and a
-- time), so a player who is in two servers at once (a cross-server duel hop) can't have coins duplicated or lost:
-- a server loads the record only when it is unlocked, stale, or its own; a player whose record stays locked by
-- another server is kicked after a short wait. Saves happen every Config.ProfileAutosave seconds, when the player
-- leaves, and when the server shuts down; the lock is released on leave and shutdown.
-- If DataStores aren't available (Studio without API access, unpublished place), the profile lives in memory only:
-- progress works during the session but is not saved (a warning is printed once).
local DataStoreService = game:GetService("DataStoreService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Config = require(ReplicatedStorage.Shared.Config)
local Shop = require(ReplicatedStorage.Shared.Shop)
local SkillTree = require(ReplicatedStorage.Shared.SkillTree)

local ProfileService = {}

local STORE_NAME = "PlayerData_v1"
local LOAD_RETRIES = 6
local LOAD_RETRY_WAIT = 3

local jobId = game.JobId ~= "" and game.JobId or "studio"
local store = nil
pcall(function()
	store = DataStoreService:GetDataStore(STORE_NAME)
end)

local profiles = {} -- [Player] = profile (a plain table, see newProfile)
local volatile = {} -- [Player] = true when their data can't be saved (no DataStore access)
local dirty = {} -- [Player] = true when there are unsaved changes
local loadedEvent = Instance.new("BindableEvent")
ProfileService.loaded = loadedEvent.Event -- fires (player, profile)

local warned = false
local function warnOnce(message)
	if not warned then
		warned = true
		warn("ProfileService: " .. message)
	end
end

local function keyFor(player)
	return "Player_" .. player.UserId
end

local function newProfile()
	return { coins = 0, kills = 0, points = 0, owned = {}, equipped = {}, skills = {} }
end

-- Fills in anything missing and drops anything that isn't valid, so a damaged or older record can't break the game.
local function reconcile(data)
	local p = newProfile()
	if type(data) ~= "table" then return p end
	for _, key in ipairs({ "coins", "kills", "points" }) do
		local value = data[key]
		if type(value) == "number" and value == value and value >= 0 and value < 1e9 then
			p[key] = math.floor(value)
		end
	end
	if type(data.owned) == "table" then
		for id, v in pairs(data.owned) do
			if v == true and Shop.byId[id] then p.owned[id] = true end
		end
	end
	if type(data.equipped) == "table" then
		for _, slot in ipairs(Shop.slots) do
			local id = data.equipped[slot.id]
			if type(id) == "string" and p.owned[id] and Shop.byId[id].slot == slot.id then
				p.equipped[slot.id] = id
			end
		end
	end
	if type(data.skills) == "table" then
		for id, v in pairs(data.skills) do
			if v == true and SkillTree.byId[id] then p.skills[id] = true end
		end
	end
	return p
end

local function lockedByOther(record)
	local lock = record and record.lock
	return type(lock) == "table" and lock.job ~= jobId and type(lock.t) == "number"
		and os.time() - lock.t < Config.ProfileLockTimeout
end

-- A plain copy of a profile for storing (no lock).
local function serialize(p)
	local out = { coins = p.coins, kills = p.kills, points = p.points, owned = {}, equipped = {}, skills = {} }
	for id in pairs(p.owned) do out.owned[id] = true end
	for slot, id in pairs(p.equipped) do out.equipped[slot] = id end
	for id in pairs(p.skills) do out.skills[id] = true end
	return out
end

-- Takes the session lock and reads the record. Returns profile, or nil plus a reason: "locked" (another server holds
-- it) or "unavailable" (the DataStore couldn't be reached).
local function load(player)
	if not store then return nil, "unavailable" end
	local blocked = false
	local ok, result = pcall(function()
		return store:UpdateAsync(keyFor(player), function(old)
			blocked = false
			if lockedByOther(old) then
				blocked = true
				return nil
			end
			local record = type(old) == "table" and old or {}
			record.lock = { job = jobId, t = os.time() }
			return record
		end)
	end)
	if not ok then
		warnOnce("couldn't load saved data (" .. tostring(result) .. "); progress won't be saved this session")
		return nil, "unavailable"
	end
	if blocked then return nil, "locked" end
	return reconcile(result)
end

-- Writes the profile (and refreshes or releases the lock). Returns true if it was saved.
local function save(player, release)
	local p = profiles[player]
	if not p or volatile[player] or not store then return false end
	local data = serialize(p)
	local ok, err = pcall(function()
		store:UpdateAsync(keyFor(player), function(old)
			if lockedByOther(old) then return nil end -- another server owns it now: don't overwrite
			data.lock = (not release) and { job = jobId, t = os.time() } or nil
			return data
		end)
	end)
	if not ok then
		warnOnce("couldn't save data (" .. tostring(err) .. ")")
		return false
	end
	dirty[player] = nil
	return true
end

-- The player's profile, or nil while it is still loading (or after they left).
function ProfileService.get(player)
	return profiles[player]
end

-- Waits for the profile to load; returns it, or nil if the player left or it took too long.
function ProfileService.waitFor(player, timeout)
	local deadline = os.clock() + (timeout or 40)
	while not profiles[player] and player.Parent == Players and os.clock() < deadline do
		task.wait(0.1)
	end
	return profiles[player]
end

function ProfileService.markDirty(player)
	dirty[player] = true
end

-- True when this player's progress can't be saved (no DataStore access).
function ProfileService.isVolatile(player)
	return volatile[player] == true
end

local function onPlayerAdded(player)
	local profile, reason
	for attempt = 1, LOAD_RETRIES do
		profile, reason = load(player)
		if profile or reason ~= "locked" or player.Parent ~= Players then break end
		task.wait(LOAD_RETRY_WAIT)
	end
	if player.Parent ~= Players then
		if profile then
			profiles[player] = profile
			save(player, true)
			profiles[player] = nil
		end
		return
	end
	if not profile and reason == "locked" then
		player:Kick("Your progress is still being saved by another server. Please rejoin in a moment.")
		return
	end
	if not profile then
		profile = newProfile()
		volatile[player] = true
	end
	profiles[player] = profile
	loadedEvent:Fire(player, profile)
end

local function onPlayerRemoving(player)
	if profiles[player] then
		save(player, true)
	end
	profiles[player] = nil
	volatile[player] = nil
	dirty[player] = nil
end

function ProfileService.start()
	Players.PlayerAdded:Connect(function(player)
		task.spawn(onPlayerAdded, player)
	end)
	for _, player in ipairs(Players:GetPlayers()) do
		task.spawn(onPlayerAdded, player)
	end
	Players.PlayerRemoving:Connect(onPlayerRemoving)

	task.spawn(function()
		while true do
			task.wait(Config.ProfileAutosave)
			for _, player in ipairs(Players:GetPlayers()) do
				if profiles[player] then
					task.spawn(save, player, false) -- also refreshes the lock, even with nothing new to write
				end
			end
		end
	end)

	game:BindToClose(function()
		local pending = 0
		for _, player in ipairs(Players:GetPlayers()) do
			if profiles[player] then
				pending += 1
				task.spawn(function()
					save(player, true)
					pending -= 1
				end)
			end
		end
		local deadline = os.clock() + 25
		while pending > 0 and os.clock() < deadline do
			task.wait(0.1)
		end
	end)
end

return ProfileService
