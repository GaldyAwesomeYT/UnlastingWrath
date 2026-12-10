-- Creates the RemoteEvents on the server and waits for them on the client.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local NAMES = { "Feedback", "Round", "Scores", "Dash", "Ready", "ReadyState", "MatchStart", "Block", "Sheathe", "ScoresRequest", "QuickDraw", "Keybinds", "Leaderboard", "PracticeExit", "Kick", "Knockback", "Aim", "Bow", "Notice", "Rematch", "LockTarget", "Profile", "ShopAction" }
local folder

if RunService:IsServer() then
	folder = Instance.new("Folder")
	folder.Name = "Remotes"
	folder.Parent = ReplicatedStorage
	for _, name in ipairs(NAMES) do
		local event = Instance.new("RemoteEvent")
		event.Name = name
		event.Parent = folder
	end
else
	folder = ReplicatedStorage:WaitForChild("Remotes")
end

return {
	Feedback = folder:WaitForChild("Feedback"), -- server -> client: kind string
	Round = folder:WaitForChild("Round"),     -- server -> client: status message
	Scores = folder:WaitForChild("Scores"),   -- server -> client: list of { name, kills }, highest first
	Dash = folder:WaitForChild("Dash"),       -- client -> server: dash request (no args); server grants the dodge window
	Block = folder:WaitForChild("Block"),     -- client -> server: boolean, true while the guard button is held
	Ready = folder:WaitForChild("Ready"),     -- client -> server: true to queue, false to leave the queue
	ReadyState = folder:WaitForChild("ReadyState"), -- server -> client: boolean, syncs the Ready button
	MatchStart = folder:WaitForChild("MatchStart"), -- server -> client: list of fighter Players when placed; {} when the match ends
	ScoresRequest = folder:WaitForChild("ScoresRequest"), -- client -> server: no args; the server answers that client with the Scores list
	Leaderboard = folder:WaitForChild("Leaderboard"), -- client -> server: "Global" or "Regional"; server -> client: (kind, rows or nil, region code), rows = { { name, kills } }
	Keybinds = folder:WaitForChild("Keybinds"), -- client -> server: no args to load, or a { [moveId] = binding } table to save; server -> client: the saved table
	QuickDraw = folder:WaitForChild("QuickDraw"), -- client -> server: "Right", "Up" or "Down"; a slash straight out of the sheath (only valid while sheathed)
	Sheathe = folder:WaitForChild("Sheathe"), -- client -> server: boolean, true while the blade is sheathed (no hits, clashes or guard)
	PracticeExit = folder:WaitForChild("PracticeExit"), -- client -> server: no args; leaves practice mode (the server sets/clears the player's "Practicing" attribute)
	Kick = folder:WaitForChild("Kick"), -- client -> server: no args; a kick (server checks cooldown, range and facing)
	Knockback = folder:WaitForChild("Knockback"), -- server -> client: Vector3 velocity to add to your own character (the client owns its physics)
	Aim = folder:WaitForChild("Aim"), -- client -> server: (x, y), the cursor inside its circle, -1..1 on each axis; the server poses the blade and arms from it
	Bow = folder:WaitForChild("Bow"), -- client -> server: the Player you are locked on to and bowing to (the server checks everything else)
	LockTarget = folder:WaitForChild("LockTarget"), -- client -> server: the Player you are locked on to, or nil (the server warns that player while you are both in the open arena)
	Profile = folder:WaitForChild("Profile"), -- server -> client: (snapshot of coins, skill points, owned items, equipped items, skills, coins just gained or nil)
	ShopAction = folder:WaitForChild("ShopAction"), -- client -> server: (action "Sync" / "Buy" / "Equip" / "Unequip" / "Unlock" / "Respec", argument)
	Rematch = folder:WaitForChild("Rematch"), -- client -> server: boolean, true to ask your last opponent for a rematch (false takes it back); server -> client: (opponent name or nil, requested)
	Notice = folder:WaitForChild("Notice"), -- server -> client: a short message to show the player (bow offers, matchmaking status)
}
