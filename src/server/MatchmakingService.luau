-- Cross-server matchmaking for the MATCHMAKE button. Two players queued in the same server are matched by GameService as
-- before; this service lets a queued player with no partner in their server be matched with one in another server.
--
--   * Each server writes its queued players into a MemoryStore sorted map ("DuelQueue", key = UserId, value =
--     { job = this server's JobId }) and refreshes them every Config.MatchmakePollInterval seconds. The entry expires on
--     its own (Config.MatchmakeEntryLifetime), so a crashed server leaves nothing behind.
--   * To stop two servers claiming each other's players at once, only the server with the LOWER JobId claims: a lone
--     queued player looks for an entry from a server with a higher JobId and claims it atomically (UpdateAsync).
--   * The claimer reserves a private "duel server" (TeleportService:ReserveServer), tells the other player's server over
--     MessagingService ("DuelMatch"), and both servers teleport their player there with TeleportData { duel, ids }.
--   * In a duel server (a reserved server with no owner) this service waits for both players, asks GameService for the
--     duel (the usual countdown, intro and first-to-KillsToWin), then teleports everyone back to the normal place.
--     If one player never arrives within Config.DuelServerWaitTime the other is sent home.
-- Everything here needs a published game with API services; in Studio the calls fail and are reported once (warn),
-- and matchmaking stays local to the server.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TeleportService = game:GetService("TeleportService")
local MemoryStoreService = game:GetService("MemoryStoreService")
local MessagingService = game:GetService("MessagingService")
local Config = require(ReplicatedStorage.Shared.Config)
local Remotes = require(ReplicatedStorage.Shared.Remotes)
local GameService = require(script.Parent.GameService)

local MatchmakingService = {}

local MAP_NAME = "DuelQueue"
local TOPIC = "DuelMatch"
local jobId = game.JobId
local isDuelServer = game.PrivateServerId ~= "" and game.PrivateServerOwnerId == 0

local queueMap = nil
local published = {} -- [UserId] = true: queue entries this server has written

local warned = {}
local function warnOnce(key, message)
	if not warned[key] then
		warned[key] = true
		warn("MatchmakingService: " .. message)
	end
end

local function notice(player, text)
	Remotes.Notice:FireClient(player, text)
end

-- Takes a player out of the local queue and teleports them to a reserved server with the duel's TeleportData.
local function sendToDuelServer(player, accessCode, data)
	GameService.unqueue(player)
	published[player.UserId] = nil
	notice(player, "Opponent found - joining the duel server...")
	local ok, err = pcall(function()
		local options = Instance.new("TeleportOptions")
		options.ReservedServerAccessCode = accessCode
		options:SetTeleportData(data)
		TeleportService:TeleportAsync(game.PlaceId, { player }, options)
	end)
	if not ok then
		warnOnce("teleport", "teleport failed: " .. tostring(err))
		notice(player, "Couldn't join the duel server")
	end
end

-- Marks another server's entry as ours, atomically. Only one server can win; true if it was this one.
local function claim(item)
	local ok, result = pcall(function()
		return queueMap:UpdateAsync(item.key, function(old)
			if type(old) == "table" and old.job == item.value.job and not old.claimedBy then
				old.claimedBy = jobId
				return old
			end
			return nil
		end, Config.MatchmakeEntryLifetime)
	end)
	return ok and type(result) == "table" and result.claimedBy == jobId
end

local function release(item)
	pcall(function()
		queueMap:UpdateAsync(item.key, function(old)
			if type(old) == "table" and old.claimedBy == jobId then
				old.claimedBy = nil
				return old
			end
			return nil
		end, Config.MatchmakeEntryLifetime)
	end)
end

-- `player` (queued here) is matched with the claimed entry's player in another server: reserve a duel server, tell the
-- other server to send their player, and go there ourselves.
local function startRemoteDuel(player, item)
	local otherUserId = tonumber(item.key)
	local okReserve, code = pcall(function()
		return TeleportService:ReserveServer(game.PlaceId)
	end)
	if not okReserve then
		warnOnce("reserve", "ReserveServer failed: " .. tostring(code))
		release(item)
		return
	end
	local data = { duel = true, ids = { player.UserId, otherUserId } }
	local okSend, err = pcall(function()
		MessagingService:PublishAsync(TOPIC, { job = item.value.job, userId = otherUserId, code = code, data = data })
	end)
	if not okSend then
		warnOnce("publish", "PublishAsync failed: " .. tostring(err))
		release(item)
		return
	end
	pcall(function()
		queueMap:RemoveAsync(item.key)
		queueMap:RemoveAsync(tostring(player.UserId))
	end)
	sendToDuelServer(player, code, data)
end

-- The queued players who should look for an opponent in other servers. If two or more are queued here and no match is
-- running, the first two are about to be matched locally and must not be offered to other servers (they could be
-- teleported away from their own match); everyone behind them, or everyone while a match is running, can search.
local function searchers()
	local queued = GameService.getQueued()
	if GameService.matchRunning() or #queued < Config.MatchSize then
		return queued
	end
	local rest = {}
	for i = Config.MatchSize + 1, #queued do
		table.insert(rest, queued[i])
	end
	return rest
end

-- One pass: write the searching players into the map, drop the ones who left, and look for someone in a server with a
-- higher JobId for the first of them.
local function poll()
	local queued = searchers()
	local queuedIds = {}
	for _, player in ipairs(queued) do
		queuedIds[player.UserId] = true
	end

	for userId in pairs(published) do
		if not queuedIds[userId] then
			published[userId] = nil
			pcall(function() queueMap:RemoveAsync(tostring(userId)) end)
		end
	end
	for userId in pairs(queuedIds) do
		local ok, err = pcall(function()
			queueMap:UpdateAsync(tostring(userId), function(old)
				if type(old) == "table" and old.claimedBy then return nil end -- already taken by another server
				return { job = jobId }
			end, Config.MatchmakeEntryLifetime)
		end)
		if ok then
			published[userId] = true
		else
			warnOnce("write", "couldn't write the queue (MemoryStore): " .. tostring(err))
		end
	end

	if #queued == 0 then return end
	local ok, items = pcall(function()
		return queueMap:GetRangeAsync(Enum.SortDirection.Ascending, 20)
	end)
	if not (ok and type(items) == "table") then
		warnOnce("read", "couldn't read the queue (MemoryStore): " .. tostring(items))
		return
	end
	for _, item in ipairs(items) do
		local value = item.value
		if type(value) == "table" and type(value.job) == "string" and value.job > jobId and not value.claimedBy
			and tonumber(item.key) ~= queued[1].UserId and claim(item) then
			startRemoteDuel(queued[1], item)
			return
		end
	end
end

local function onDuelMatch(message)
	local m = message.Data
	if type(m) ~= "table" or m.job ~= jobId then return end
	if type(m.userId) ~= "number" or type(m.code) ~= "string" or type(m.data) ~= "table" then return end
	local player = Players:GetPlayerByUserId(m.userId)
	if not player then return end
	-- Only if they are still looking for a match elsewhere: not if they have since been paired here or started a match.
	for _, searching in ipairs(searchers()) do
		if searching == player then
			sendToDuelServer(player, m.code, m.data)
			return
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Duel server (a reserved server that exists for one duel)
----------------------------------------------------------------------------------------------------

local function sendHome(players)
	local list = {}
	for _, player in ipairs(players) do
		if player.Parent == Players then table.insert(list, player) end
	end
	if #list == 0 then return end
	local ok, err = pcall(function()
		TeleportService:TeleportAsync(game.PlaceId, list)
	end)
	if not ok then
		warnOnce("home", "teleporting home failed: " .. tostring(err))
	end
end

local function runDuelServer()
	local ids = nil
	local started = false

	local function check()
		if started or not ids then return end
		local a, b = Players:GetPlayerByUserId(ids[1]), Players:GetPlayerByUserId(ids[2])
		if a and b then
			local ok = GameService.requestDuel(a, b)
			started = ok
		end
	end

	local function onPlayer(player)
		if not ids then
			local joinData = player:GetJoinData()
			local td = joinData and joinData.TeleportData
			if type(td) == "table" and td.duel == true and type(td.ids) == "table"
				and type(td.ids[1]) == "number" and type(td.ids[2]) == "number" then
				ids = { td.ids[1], td.ids[2] }
				-- Waiting for the second player: give up after a while and send whoever is here home.
				task.delay(Config.DuelServerWaitTime, function()
					if not started then
						sendHome(Players:GetPlayers())
					end
				end)
			end
		end
		check()
	end
	for _, player in ipairs(Players:GetPlayers()) do
		task.spawn(onPlayer, player)
	end
	Players.PlayerAdded:Connect(onPlayer)

	-- When the duel ends, everyone goes back to the normal place instead of the lobby of this one-off server.
	GameService.setMatchEndHandler(function(finished)
		sendHome(finished)
	end)
end

----------------------------------------------------------------------------------------------------

function MatchmakingService.start()
	TeleportService.TeleportInitFailed:Connect(function(player)
		notice(player, "Couldn't join the duel server - try Matchmake again")
	end)

	if isDuelServer then
		runDuelServer()
		return
	end
	if not Config.CrossServerMatchmaking then return end

	local ok, map = pcall(function()
		return MemoryStoreService:GetSortedMap(MAP_NAME)
	end)
	if not ok then
		warnOnce("map", "MemoryStore isn't available: " .. tostring(map))
		return
	end
	queueMap = map

	local subscribed, err = pcall(function()
		MessagingService:SubscribeAsync(TOPIC, onDuelMatch)
	end)
	if not subscribed then
		warnOnce("subscribe", "MessagingService isn't available: " .. tostring(err))
	end

	Players.PlayerRemoving:Connect(function(player)
		if published[player.UserId] then
			published[player.UserId] = nil
			pcall(function() queueMap:RemoveAsync(tostring(player.UserId)) end)
		end
	end)

	task.spawn(function()
		while true do
			task.wait(Config.MatchmakePollInterval)
			local okPoll, pollErr = pcall(poll)
			if not okPoll then
				warnOnce("poll", "poll failed: " .. tostring(pollErr))
			end
		end
	end)
end

return MatchmakingService
