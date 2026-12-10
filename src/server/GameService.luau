-- Match flow: ready-up queue, lobby countdown once enough players are ready, first-to-X-kills
-- match between the ready players (fighters), intermission, kill tracking, and the reset
-- countdown after each kill (heals fighters back to full).
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Config = require(ReplicatedStorage.Shared.Config)
local Remotes = require(ReplicatedStorage.Shared.Remotes)
local RoundState = require(script.Parent.RoundState)
local CombatService = require(script.Parent.CombatService)
local LeaderboardService = require(script.Parent.LeaderboardService)
local DismemberService = require(script.Parent.DismemberService)
local ProgressionService = require(script.Parent.ProgressionService)

local GameService = {}

local kills = {} -- [Player] = kills this match
local ready = {} -- [Player] = their place number in the Matchmake queue (lower = pressed earlier); nil when not queued
local queueSeq = 0
local forced = nil -- { playerA, playerB }: a duel agreed outside the queue (a mutual bow); it is picked before anyone queued
local MATCH_PAIR = 2 -- a rematch is offered between the two fighters
local lastPair = nil -- the two players of the match that just ended (a rematch can be offered between them)
local rematchWanted = {} -- [Player] = true once they pressed REMATCH
local matchEndHandler = nil -- optional function(finishedPlayers) that replaces the return to the lobby (see MatchmakingService)
local matchBusy = false -- from the moment a match is about to start until it has ended (a new duel request has to wait)

Players.RespawnTime = Config.RespawnTime

local function broadcast(message)
	Remotes.Round:FireAllClients(message)
end

-- Every player's kill count this match, highest first (ties by name, so the order doesn't jump around).
local function scoreList()
	local list = {}
	for _, player in ipairs(Players:GetPlayers()) do
		table.insert(list, { name = player.Name, kills = kills[player] or 0 })
	end
	table.sort(list, function(a, b)
		if a.kills ~= b.kills then
			return a.kills > b.kills
		end
		return a.name < b.name
	end)
	return list
end

local function broadcastScores()
	Remotes.Scores:FireAllClients(scoreList())
end

-- The players queued with the Matchmake button, in the order they pressed it. Someone practicing never counts.
local function queuedPlayers()
	local list = {}
	for _, player in ipairs(Players:GetPlayers()) do
		if ready[player] and not player:GetAttribute("Practicing") then
			table.insert(list, player)
		end
	end
	table.sort(list, function(a, b) return ready[a] < ready[b] end)
	return list
end

-- Who the next match is made from: the agreed pair if there is one (see `forced`), else the queue, first come first served.
local function readyPlayers()
	if forced then
		local list = {}
		for _, player in ipairs(forced) do
			if player.Parent == Players and not player:GetAttribute("Practicing") then
				table.insert(list, player)
			end
		end
		return list
	end
	return queuedPlayers()
end

local function readyCount()
	return #readyPlayers()
end

-- Lobby text: who is queued, e.g. "Ready: Alice - need 1 more".
local function queueText()
	local names = {}
	for _, player in ipairs(readyPlayers()) do
		table.insert(names, player.Name)
	end
	local needed = Config.MatchSize - #names
	if #names == 0 then
		return "Lobby: press Matchmake to find a duel (" .. Config.MatchSize .. " players per match)"
	end
	return "Matchmaking: " .. table.concat(names, ", ") .. " - searching for " .. needed .. " more"
end

-- The first MatchSize ready players, in join order (or the agreed pair, see `forced`).
local function pickFighters()
	local picked = {}
	for _, player in ipairs(readyPlayers()) do
		if #picked < Config.MatchSize then
			table.insert(picked, player)
		end
	end
	return picked
end

-- Fighter start positions: opposite sides of the sumo arena's dohyo, each facing the other.
local SPAWN_SPOTS = {
	Config.DuelArenaCenter + Vector3.new(-Config.DuelSpawnOffset, 0, 0),
	Config.DuelArenaCenter + Vector3.new(Config.DuelSpawnOffset, 0, 0),
}
local matchFighters = {} -- the current match's fighters, in SPAWN_SPOTS order

-- Moves each fighter to their spot, facing the other fighter.
local function placeFighters()
	for i, player in ipairs(matchFighters) do
		local spot = SPAWN_SPOTS[i]
		local other = SPAWN_SPOTS[3 - i]
		local character = player.Character
		local root = character and character:WaitForChild("HumanoidRootPart", 2)
		if root then
			root.CFrame = CFrame.lookAt(spot, Vector3.new(other.X, spot.Y, other.Z))
		end
	end
end

-- Waits (up to `timeout` seconds) until every fighter has a living character, e.g. after a respawn.
local function waitForFighters(timeout)
	local deadline = os.clock() + timeout
	while os.clock() < deadline do
		local allAlive = true
		for _, player in ipairs(matchFighters) do
			local humanoid = player.Character and player.Character:FindFirstChildOfClass("Humanoid")
			if not (humanoid and humanoid.Health > 0) then
				allAlive = false
			end
		end
		if allAlive then return end
		task.wait(0.1)
	end
end

-- After a kill: pause combat, count down, wait for any respawns, put the fighters back on their
-- spots (not the spawn location), then heal them to full.
local function resetAfterKill(message)
	RoundState.paused = true
	for seconds = Config.KillResetCountdown, 1, -1 do
		broadcast(message .. " - resetting in " .. seconds)
		task.wait(1)
	end
	waitForFighters(5)
	placeFighters()
	for player in pairs(RoundState.fighters) do
		local humanoid = player.Character and player.Character:FindFirstChildOfClass("Humanoid")
		if humanoid and humanoid.Health > 0 then
			humanoid.Health = humanoid.MaxHealth
		end
		if player.Character then
			CombatService.clearClash(player.Character) -- empty the Max-Clash bar and end any weakened state
			DismemberService.restore(player.Character) -- cut-off limbs grow back, so a round winner isn't crippled for the next round
		end
	end
	RoundState.paused = false
	broadcast("FIGHT!")
end

-- Credits `killer` with a point and either ends the match or starts the reset countdown.
-- `reason` is the text after the name, e.g. "scored a kill" or "won a ring-out".
local function awardPoint(killer, reason)
	RoundState.paused = true -- stops a second point (e.g. both fighters out at once) before the reset starts
	kills[killer] = (kills[killer] or 0) + 1
	broadcastScores()
	LeaderboardService.recordKill(killer) -- all-time global and regional totals
	ProgressionService.onKill(killer, "duel") -- coins and skill points

	if kills[killer] >= Config.KillsToWin then
		RoundState.active = false
		ProgressionService.onMatchEnd(killer, matchFighters)
		broadcast(killer.Name .. " wins the match!")
		return
	end

	task.spawn(resetAfterKill, killer.Name .. " " .. reason .. " (" .. kills[killer] .. "/" .. Config.KillsToWin .. ")")
end

local function onDeath(player, character)
	if not RoundState.active or RoundState.paused then return end

	local last = CombatService.getLastAttacker(character)
	if not last or last.player == player then return end
	if os.clock() - last.time > Config.KillCredit then return end

	-- Tells the victim's client who killed them, for the kill-cam. The value is new every kill so the change always fires.
	player:SetAttribute("KilledBy", string.format("%d|%f", last.player.UserId, os.clock()))
	awardPoint(last.player, "scored a kill")
end

-- Sumo rule: a fighter who leaves the dohyo (too far from its center, or well below its floor) loses the
-- point to the other fighter. No health is lost. Checked a few times a second while combat is live.
local function checkRingOut()
	if not (Config.RingOutEnabled and RoundState.active and not RoundState.paused) then return end
	for _, player in ipairs(matchFighters) do
		local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart")
		local humanoid = player.Character and player.Character:FindFirstChildOfClass("Humanoid")
		if root and humanoid and humanoid.Health > 0 then
			local offset = root.Position - Config.DuelArenaCenter
			local flatDistance = Vector3.new(offset.X, 0, offset.Z).Magnitude
			if flatDistance > Config.DohyoRadius or offset.Y < -Config.RingOutDrop then
				for _, other in ipairs(matchFighters) do
					if other ~= player then
						awardPoint(other, "won a ring-out on " .. player.Name)
						return
					end
				end
			end
		end
	end
end

local function watchCharacter(player, character)
	local humanoid = character:WaitForChild("Humanoid")
	humanoid.Died:Connect(function()
		onDeath(player, character)
	end)
end

local function bindPlayer(player)
	-- Starting practice mode takes the player out of the Ready queue.
	player:GetAttributeChangedSignal("Practicing"):Connect(function()
		if player:GetAttribute("Practicing") then
			ready[player] = nil
			Remotes.ReadyState:FireClient(player, false)
		end
	end)
	player.CharacterAdded:Connect(function(character)
		watchCharacter(player, character)
	end)
	if player.Character then
		watchCharacter(player, player.Character)
	end
end

-- Matchmake button: joins or leaves the queue (your place is kept while you stay queued). Players who are not in the
-- running match can queue at any time, so the next match is waiting for them; the fighters and practicing players can't.
local function setReady(player, wantReady)
	if player:GetAttribute("Practicing") or (RoundState.active and RoundState.fighters[player]) then
		Remotes.ReadyState:FireClient(player, false)
		return
	end
	if not wantReady then
		ready[player] = nil
		return
	end
	if not ready[player] then
		queueSeq += 1
		ready[player] = queueSeq
		if matchBusy then
			for i, queued in ipairs(queuedPlayers()) do
				if queued == player then
					-- During the countdown the two about to fight are still in the queue (the running match removes them).
					if not RoundState.active and not forced then i -= Config.MatchSize end
					if i >= 1 then
						Remotes.Notice:FireClient(player, "A duel is running - you are #" .. i .. " in line for the next one")
					end
				end
			end
		end
	end
end

local function onPlayerRemoving(player)
	ready[player] = nil
	if lastPair and (lastPair[1] == player or lastPair[2] == player) then
		for _, member in ipairs(lastPair) do
			if member ~= player and member.Parent == Players then
				Remotes.Rematch:FireClient(member, nil, false) -- their opponent left: no rematch
			end
		end
		lastPair = nil
		rematchWanted = {}
	end
	if RoundState.active and RoundState.fighters[player] then
		RoundState.active = false
		broadcast(player.Name .. " left - match over")
	end
end

-- Waits until MatchSize players are ready. Only posts a status line when it changes.
local function waitForQueue()
	local last = nil
	while readyCount() < Config.MatchSize do
		local message = queueText()
		if message ~= last then
			broadcast(message)
			last = message
		end
		task.wait(0.25)
	end
end

-- Returns true if the countdown finished with enough players still ready.
-- Shows who is in the match, e.g. "Alice vs Bob - starts in 3".
local function lobbyCountdown()
	for seconds = Config.LobbyCountdown, 1, -1 do
		local players = readyPlayers()
		if #players < Config.MatchSize then
			return false
		end
		local names = {}
		for i = 1, Config.MatchSize do
			table.insert(names, players[i].Name)
		end
		broadcast(table.concat(names, " vs ") .. " - starts in " .. seconds)
		task.wait(1)
	end
	return readyCount() >= Config.MatchSize
end

-- Forgets the last match's pair and hides both players' REMATCH buttons.
local function clearRematch()
	if lastPair then
		for _, player in ipairs(lastPair) do
			if player.Parent == Players then
				Remotes.Rematch:FireClient(player, nil, false)
			end
		end
	end
	lastPair = nil
	rematchWanted = {}
end

-- The REMATCH button: both players of the last match press it and they duel again (the normal flow: countdown,
-- intro, first to KillsToWin).
local function onRematch(player, wanted)
	if not lastPair then return end
	local other, mine = nil, false
	for _, member in ipairs(lastPair) do
		if member == player then mine = true else other = member end
	end
	if not (mine and other and other.Parent == Players) then return end

	if wanted ~= true then
		rematchWanted[player] = nil
		Remotes.Rematch:FireClient(player, other.DisplayName, false)
		return
	end
	rematchWanted[player] = true
	if not rematchWanted[other] then
		Remotes.Rematch:FireClient(player, other.DisplayName, true)
		Remotes.Notice:FireClient(other, player.DisplayName .. " wants a rematch")
		return
	end
	local ok, reason = GameService.requestDuel(player, other)
	if ok then
		Remotes.Rematch:FireClient(player, other.DisplayName, true)
		Remotes.Rematch:FireClient(other, player.DisplayName, true)
	else
		rematchWanted = {}
		Remotes.Rematch:FireClient(player, other.DisplayName, false)
		Remotes.Rematch:FireClient(other, player.DisplayName, false)
		Remotes.Notice:FireClient(player, reason)
		Remotes.Notice:FireClient(other, reason)
	end
end

local function startMatch()
	local fighters = pickFighters()
	forced = nil
	clearRematch()
	RoundState.fighters = {}
	for _, player in ipairs(fighters) do
		RoundState.fighters[player] = true
	end

	-- The fighters leave the queue. Anyone else who was queued stays in it (in the same order) for the next match.
	for _, player in ipairs(fighters) do
		ready[player] = nil
		Remotes.ReadyState:FireClient(player, false)
	end
	for place, player in ipairs(queuedPlayers()) do
		Remotes.Notice:FireClient(player, "A duel is starting - you are #" .. place .. " in line for the next one")
	end

	kills = {}
	RoundState.active = true
	RoundState.paused = false
	-- Spawn the two fighters on opposite sides of the arena, each facing the other.
	matchFighters = fighters
	local spots = SPAWN_SPOTS
	local placed = 0
	for i, player in ipairs(fighters) do
		local spot = spots[i]
		local other = spots[3 - i]
		task.spawn(function()
			player:LoadCharacter()
			local character = player.Character or player.CharacterAdded:Wait()
			local root = character:WaitForChild("HumanoidRootPart")
			root.CFrame = CFrame.lookAt(spot, Vector3.new(other.X, spot.Y, other.Z))
			placed = placed + 1
		end)
	end

	-- Wait for both fighters to be placed (give up after 10s if one left while loading).
	local deadline = os.clock() + 10
	while placed < #fighters and os.clock() < deadline do
		task.wait(0.1)
	end

	-- Duel intro: freeze both fighters (anchored) and pause combat while the client plays a side shot.
	RoundState.paused = true
	local frozenRoots = {}
	for _, fighter in ipairs(fighters) do
		local root = fighter.Character and fighter.Character:FindFirstChild("HumanoidRootPart")
		if root then
			root.Anchored = true
			table.insert(frozenRoots, root)
		end
	end
	Remotes.MatchStart:FireAllClients(fighters)
	broadcastScores()
	local introTime = Config.DuelWideTime + 2 * Config.DuelCloseTime + Config.DuelReturnTime + Config.DuelPanTime
	task.wait(introTime)

	-- Unfreeze and return to play. A root that was destroyed (the character died) is skipped.
	for _, root in ipairs(frozenRoots) do
		if root.Parent then
			root.Anchored = false
		end
	end
	RoundState.paused = false
	broadcast("FIGHT! First to " .. Config.KillsToWin .. " kills")
end

local function runLoop()
	while true do
		waitForQueue()
		matchBusy = true
		if not lobbyCountdown() then
			forced = nil
			matchBusy = false
			broadcast("Countdown cancelled - waiting for players to matchmake")
			continue
		end

		startMatch()
		while RoundState.active do
			task.wait(0.25)
		end
		matchBusy = false -- from here a new duel (a rematch, a bow) can be agreed; it starts after the intermission
		Remotes.MatchStart:FireAllClients({}) -- empty list: the match is over, clients clear fighter UI
		-- Offer the two fighters a rematch (both must press REMATCH). Nothing if one of them left.
		lastPair = {}
		for _, player in ipairs(matchFighters) do
			if player.Parent == Players then table.insert(lastPair, player) end
		end
		if #lastPair == MATCH_PAIR then
			rematchWanted = {}
			Remotes.Rematch:FireClient(lastPair[1], lastPair[2].DisplayName, false)
			Remotes.Rematch:FireClient(lastPair[2], lastPair[1].DisplayName, false)
		else
			lastPair = nil
		end
		-- Send the fighters back to the lobby (a respawn lands on the lobby's SpawnLocation).
		local finished = matchFighters
		task.wait(Config.DuelEndReturnDelay)
		if matchEndHandler then
			matchEndHandler(finished) -- a duel server sends the fighters back to the normal place instead
		else
			for _, player in ipairs(finished) do
				if player.Parent then
					task.spawn(function() player:LoadCharacter() end)
				end
			end
		end
		task.wait(Config.IntermissionTime)
	end
end

-- The players currently queued with the Matchmake button, in the order they queued (MatchmakingService looks for
-- opponents for them).
function GameService.getQueued()
	return queuedPlayers()
end

-- Whether a match is about to start or running here (so queued players have to wait for it).
function GameService.matchRunning()
	return RoundState.active or matchBusy
end

-- Takes a player out of the queue and resets their button.
function GameService.unqueue(player)
	ready[player] = nil
	Remotes.ReadyState:FireClient(player, false)
end

-- Replaces what happens to the fighters after a match ends (default: respawn in the lobby).
function GameService.setMatchEndHandler(handler)
	matchEndHandler = handler
end

-- Asks for a 1v1 between two players outside the Matchmake queue (a mutual bow in the open arena, or two players
-- sent to a duel server). It goes through the normal flow: lobby countdown, duel intro, first to KillsToWin, return
-- to the lobby. Returns true, or false and the reason (only one match runs per server at a time).
function GameService.requestDuel(a, b)
	if RoundState.active or matchBusy or forced then
		return false, "A duel is already starting or running in this server"
	end
	if a == b or a.Parent ~= Players or b.Parent ~= Players then
		return false, "Both players must be in the server"
	end
	forced = { a, b }
	return true
end

function GameService.start()
	for _, player in ipairs(Players:GetPlayers()) do
		bindPlayer(player)
	end
	Players.PlayerAdded:Connect(function(player)
		bindPlayer(player)
		broadcastScores() -- the new player appears on everyone's board
	end)
	Players.PlayerRemoving:Connect(function(player)
		onPlayerRemoving(player)
		task.delay(0.2, broadcastScores) -- after the player has left the list
	end)
	-- A client asks for the scores when it loads and when it opens the board: it can't have received
	-- earlier broadcasts (a late joiner, or scores sent before its scripts ran).
	Remotes.ScoresRequest.OnServerEvent:Connect(function(player)
		Remotes.Scores:FireClient(player, scoreList())
	end)
	Remotes.Ready.OnServerEvent:Connect(setReady)
	Remotes.Rematch.OnServerEvent:Connect(onRematch)
	task.spawn(function()
		while true do
			task.wait(0.1)
			checkRingOut()
		end
	end)
	task.spawn(runLoop)
end

return GameService
