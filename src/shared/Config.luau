-- Tuning values shared by server and client. Change numbers here, not in logic.
local Config = {
	GameName = "Parry Arena",

	-- Blade (mouse-controlled weapon). The client aims it; the server checks swings and hits.
	AttackDamage = 10,            -- base damage per hit
	WeaponLength = 3.2,           -- studs, blade length
	AimMaxAngle = 88,             -- degrees from straight ahead at the edge of the cursor circle (left, right, up or down)
	AimRange = 0.3,               -- radius of the cursor circle, as a fraction of the screen's shorter side (the circle is drawn on screen)
	ShowAimCircle = false,        -- true: draw the edge of the cursor circle on screen. false: the space is still there but invisible (only the cursor dot shows)
	EdgeTurnSensitivity = 0.004,  -- radians of turn per pixel of mouse movement pushed past the edge of the cursor circle (sideways turns the body and camera)
	EdgeTurnMaxPixels = 60,       -- most pixels of push counted in one frame, so a sudden mouse jump can't spin the player
	GripMotion = 1.0,            -- studs the grip shifts with the cursor, from the chest. Keeps the arms close to the body
	GuardBlendTime = 0.15,        -- seconds the blade takes to ease into or out of the guard pose (no snapping)
	AimSensitivity = 1.0,         -- how far the blade moves per pixel of mouse movement (lower = calmer)
	FreeCursorKey = "LeftAlt",    -- hold to unlock the mouse for GUI buttons. The blade holds still while it's held
	WeaponGripTarget = Vector3.new(0.3, 0.1, -1.4), -- resting grip point, in the HumanoidRootPart's space (+X right, +Y up, -Z forward); about the middle of the chest
	ArmMaxStretch = 1.5,          -- arms can stretch to this multiple of their normal length to reach the blade
	WeaponHandSpacing = 0.3,      -- studs along the handle from the right hand to the left hand (the left hand is further toward the tip)
	LegAnimation = true,          -- true: the default R6 animation keeps running while the blade is drawn, so the legs walk, jump and fall normally (the arms stay on the blade). false: the animation is off until the blade is sheathed
	AnimateLegs = false,         -- true: procedural walk swing for the legs. Off for now: the swing made the legs spread apart
	WeaponResponsiveness = 60,    -- how quickly the blade turns toward the mouse (0-200)
	BladeThickness = 0.3,         -- studs around the blade's edge that count as touching a body part (the blade must actually reach the body)
	HitMinSpeed = 6,              -- studs/second at the tip (relative to the body). A blade resting against someone deals no damage
	HitCooldown = 0.5,            -- seconds before the same blade can hit the same target again
	HitMultipliers = {            -- damage multiplier by the body part the blade touches
		Head = 2.0,
		Torso = 1.0,
		Limb = 0.5,
	},
	SheatheKey = "X",             -- press to sheathe the blade on the left hip; press again to draw it (Enum.KeyCode name)
	SheatheTime = 1.3,            -- seconds the draw / sheathe animation takes (hip <-> ready pose)
	DrawPullDistance = 2.8,       -- studs the right hand pulls the katana out of the saya, overhead (about the blade's length, so it comes out fully)
	DrawSayaGrip = 1.2,           -- studs from the hilt along the saya where the left hand holds it while drawing
	DrawOverheadPoint = Vector3.new(-1.2, 3.2, -0.3), -- where the center of the sheathed sword is held above the head, in the HumanoidRootPart's space
	DrawOverheadDirection = Vector3.new(-1, 0.1, 0),  -- which way the sheathed sword's tip points overhead (to the player's left; the hilt is on the right)
	DrawArmStretch = 2.2,         -- arms may stretch this far (instead of ArmMaxStretch) during the draw / sheathe, to reach the hip and the overhead point
	SheathePosition = Vector3.new(-1.3, -0.8, 0.6), -- where the sheathed blade's center sits, in the HumanoidRootPart's space (left hip, mostly behind the hanging arm, which reaches x = -2 and z = +-0.5)
	SheatheDirection = Vector3.new(0, -0.45, 1),    -- which way the sheathed blade points, in the same space (tip down and back)
	LockOnKey = "Q",              -- toggles lock-on (Enum.KeyCode name). Locked on, the body always faces the opponent and A/D strafe
	LockOnRange = 80,             -- studs; outside a match, the nearest training dummy within this range is locked
	LockOnTurnSpeed = 14,         -- how quickly the body turns to face the target (higher = snappier)
	QuickDrawButton = "MouseButton1", -- hold while sheathed and swing the mouse right, up or down to draw and slash (Enum.UserInputType name)
	QuickDrawThreshold = 80,      -- pixels of mouse movement (while the button is held) that count as a swing
	QuickDrawTime = 0.25,         -- seconds the slash takes
	QuickDrawBonus = 1.5,         -- damage multiplier for a quick-draw slash
	QuickDrawBonusTime = 0.5,     -- seconds after the draw that hits still get the bonus (checked by the server)
	GuardKey = "F",            -- hold to guard (Enum.KeyCode name)
	LookButton = "MouseButton2",  -- hold and move the mouse to look around (Enum.UserInputType name); the blade holds still
	LookSensitivity = 0.003,      -- radians of camera turn per pixel of mouse movement while looking around
	LookPitchLimit = 70,          -- degrees the camera can look up or down while looking around

	-- Clash (parry) and guard
	ClashRadius = 0.5,            -- studs between two blades that counts as a clash
	ClashMinSpeed = 15,           -- studs/second: both player blades must be moving at least this fast to clash (against a dummy, one moving blade is enough)
	ClashCooldown = 0.4,          -- seconds before the same two blades can clash again
	ParryStunDuration = 1.2,      -- a dummy is stunned this long when a player's blade clashes with its sword (player-vs-player clashes stun nobody)
	-- Max-Clash bar: every player-vs-player clash fills it for both players. Full = weakened.
	ClashBarGain = 0.2,           -- fraction of the bar added to both players per clash (0.2 = five clashes fill it)
	ClashBarIdleTime = 3,         -- seconds without a clash before the bar starts to drain
	ClashBarDrainPerSecond = 0.25, -- fraction of the bar lost per second once it is draining
	WeakenedDuration = 5,         -- seconds a player stays weakened after the bar fills (the bar empties over this time, then resets)
	WeakenedSpeedMultiplier = 0.5, -- walk speed multiplier while weakened
	WeakenedBladeResponsiveness = 0.25, -- multiplier on WeaponResponsiveness while weakened (lower = the blade takes longer to move)
	WeakenedDamageMultiplier = 0.5, -- damage multiplier for the weakened player's hits
	ParrySoundId = "",            -- e.g. "rbxassetid://123456789"; leave empty for silent parries
	-- Sound per feedback event, played on the client of the player it happens to. Empty = silent. Fill in an
	-- "rbxassetid://..." you have checked is usable (Parried falls back to ParrySoundId).
	FeedbackSounds = { Parried = "", Clash = "", Hit = "", Blocked = "", Stunned = "", Weakened = "", Cut = "", Kicked = "", Dodged = "", Telegraph = "" },
	BlockReduction = 0.3,         -- fraction of attack damage removed while guarding (30%)

	-- Rounds
	KillsToWin = 5,               -- first to this many kills wins the round
	MatchSize = 2,                -- players who must press Ready before the lobby countdown starts (1v1)
	FighterSpawnX = 12,           -- fighters stand at x = -FighterSpawnX and +FighterSpawnX, facing each other
	FighterSpawnY = 3,            -- height of the fighter spawn points (studs above y = 0)
	DuelArenaCenter = Vector3.new(-127.5, 6.5, -88.5), -- center of the sumo arena's dohyo (SumoArena model); 1v1 duels happen here (y is just above its floor)
	DuelSpawnOffset = 6,          -- duel fighters stand this far either side of the dohyo center along x, facing each other
	DuelEndReturnDelay = 3,       -- seconds after a match ends before the fighters are sent back to the lobby
	LobbyCountdown = 5,           -- seconds before each match starts (ready players must stay ready)
	IntermissionTime = 5,         -- seconds after a round ends
	-- Round start duel intro: wide shot, close on fighter A, close on fighter B, wide shot, pan to follow view.
	-- The server freezes both fighters for the sum of these.
	DuelWideTime = 1.2,           -- first wide shot (level, side-on)
	DuelCloseTime = 1.0,          -- each close-up of a fighter's midsection and hands
	DuelReturnTime = 0.8,         -- wide shot again before the pan
	DuelPanTime = 1.0,            -- pan from the wide shot to the fighter's normal view
	RespawnTime = 3,              -- seconds until a dead player respawn
	KillCredit = 6,               -- a kill counts if the victim was hit by the killer this recently
	KillResetCountdown = 3,       -- after each kill: combat pauses this many seconds, then everyone is healed to full

	-- Head health bars (over other players and dummies, hidden while you are in a duel)
	HealthBarMaxVisible = 10,     -- at most this many bars at once; with more on screen, only the closest are shown (culling)
	HealthBarMaxDistance = 80,    -- studs; farther characters get no bar
	HealthBarRefreshTime = 0.1,   -- seconds between bar updates

	-- PvE training dummy
	DummyHealth = 100,
	DummyAggroRange = 6,          -- studs; a dummy swings its sword when a player is this close (the sword reaches about 4 studs)
	DummyAttackInterval = 2.5,    -- seconds between dummy swings
	DummyWindup = 0.7,            -- telegraph time: the sword is raised this long before the swing
	DummySwingTime = 0.25,        -- seconds the dummy's slash takes
	DummyRecoverTime = 0.4,       -- seconds the dummy takes to lower its sword after a swing
	DummyReviveTime = 3,          -- seconds a killed dummy waits before it is healed back to full

	-- Practice mode (the buttons in front of the lobby's bamboo stands)
	PracticeButtonDistance = 4,   -- studs in front of a stand's log (toward the lobby entrance) where its prompt sits
	PracticeStandDistance = 3.2,  -- studs in front of the log where a practicing player stands (the stand's base is 1.8 studs wide each side)
	PracticeCutCooldown = 0.35,   -- seconds before the same log can be cut again
	PracticeSwayDegrees = 9,      -- how far a cut log leans before settling back

	-- Camera (locked, shift-lock style): fixed to the head, no lag
	CameraRightOffset = 1.75,     -- studs to the right of the head
	CameraBackDistance = 7,       -- studs behind the head
	CameraHeight = 0.5,           -- studs above the head
	CameraPanTime = 0.8,          -- seconds for the smooth pan when the blade is sheathed or drawn (locked camera <-> normal camera)

	-- Kick: no damage. Shoves the opponent back (toward the ring edge) and credits a ring-out.
	KickKey = "H",                -- Enum.KeyCode name; rebindable on the Controls page (G is the bow)
	KickRange = 4.5,              -- studs in front of the kicker that a kick reaches
	KickAngle = 60,               -- degrees either side of straight ahead that count as "in front"
	KickCooldown = 1.5,           -- seconds between kicks
	KickKnockback = 55,           -- studs/second of push on the victim, horizontal
	KickPushTime = 0.25,          -- seconds the push is held (it travels about KickKnockback x this, ~14 studs); a plain velocity is eaten by ground friction

	-- Ring-out (sumo rules): leaving the dohyo scores a point for the opponent. No health is lost.
	RingOutEnabled = true,
	DohyoRadius = 18,             -- studs from DuelArenaCenter; the rope ring's outer radius is ~19.4, so 18 is just inside the bales
	RingOutDrop = 3,              -- studs below the dohyo floor that also counts as out (falling off an edge)

	-- Real-time lighting: the world's time of day follows each player's own device clock.
	RealTimeLighting = true,
	LightingUpdateTime = 30,      -- seconds between clock checks (the sky eases between them)

	-- Dash / dodge
	DashKey = "LeftShift",        -- Enum.KeyCode name; SHIFT on the keyboard
	DashSpeed = 60,               -- studs/second while dashing (walk speed is 16)
	DashDuration = 0.2,           -- seconds of dash; the character is untouchable by attacks for this long
	DashCooldown = 1.5,           -- seconds between dashes (0.2s of dodge per 1.5s, about 13% uptime, down from 20%)
}

-- Dismemberment (a killing blow cuts off the limb it hit; blood is flat red squares made on the server, see DismemberService.luau)
Config.KillCamTime = 3                -- seconds the camera circles your killer after you are killed in a duel

-- Open arena: a big shared arena (the OpenArena model in Workspace, a scaled copy of the sumo dojo) where any two
-- players inside it can fight each other without a 1v1. Players enter and leave through ProximityPrompts.
Config.OpenArenaName = "OpenArena"    -- the model in Workspace
Config.ArenaPortalName = "ArenaPortal" -- optional part in Workspace (in the lobby) that carries the "Enter the arena" prompt; built next to the spawn if missing
Config.ArenaZoneMargin = 6            -- studs around the arena's floor that still count as inside
Config.ArenaKillRepeatTime = 30       -- seconds before killing the same player again in the open arena counts for the leaderboard / streak
Config.CoinsPerKill = 10              -- coins for a duel kill
Config.CoinsPerArenaKill = 10         -- coins for an open-arena kill (the repeat-kill rule above applies)
Config.CoinsPerMatchWin = 40          -- extra coins for winning a duel
Config.CoinsPerMatchPlayed = 10       -- coins both fighters get for finishing a duel
Config.KillsPerSkillPoint = 3         -- every this many kills (duel or arena) earn one skill point
Config.RespecCost = 100               -- coins to refund every skill point and clear the skill tree
Config.SkillsInDuels = false          -- false: skills are switched off for the two fighters of a duel (arena and dummies still use them)
Config.ShopKey = "B"                  -- default key that opens the shop and skill tree
Config.ProfileAutosave = 60           -- seconds between saves of a player's progress
Config.ProfileLockTimeout = 120       -- seconds before another server may take over a player's saved data
Config.ArenaScanInterval = 0.25       -- seconds between checks of who is inside the arena (sets the player attribute "InArena")
Config.ArenaSpawnRadius = 0.8         -- entering players land at a random spot this fraction of the way out from the arena center (0 = center, 1 = edge)

-- Bow (default G): lock on to another player in the open arena and bow. If they bow back at you within BowWindow
-- seconds, you are both taken to the duel arena and a 1v1 starts like it does from the Matchmake button.
Config.BowKey = "G"                   -- Enum.KeyCode name; rebindable on the Controls page
Config.BowTime = 1.6                  -- seconds the bow pose lasts (down, hold, up)
Config.BowAngle = 32                  -- degrees the upper body leans forward at the bottom of the bow
Config.BowWindow = 10                 -- seconds a bow stays on offer, waiting for the other player to bow back
Config.BowRange = 60                  -- studs; the two players must be this close to bow to each other
Config.BowCooldown = 2                -- seconds between bows

-- Matchmake: the Ready button. A queued player is matched with another queued player in this server, or with one in
-- another server (MemoryStoreService + TeleportService; needs a published game with API services enabled).
Config.CrossServerMatchmaking = true
Config.MatchmakePollInterval = 3      -- seconds between looking for a waiting player in other servers
Config.MatchmakeEntryLifetime = 40    -- seconds a queue entry lives without being refreshed (a server that crashed leaves nothing behind)
Config.DuelServerWaitTime = 45        -- seconds a duel server waits for both players to arrive before sending the early one home
Config.DismemberEnabled = true
Config.DismemberHitChance = 0.13   -- chance a non-killing hit that lands on a limb (or the neck) cuts it off; a killing blow always does
Config.LimbScanInterval = 0.25      -- seconds between checks of a character for missing pieces
Config.OneLegSpeedMultiplier = 0.5  -- walk speed with one leg gone
Config.NoLegsSpeedMultiplier = 0.25 -- walk speed with both legs gone
Config.OneArmAimScale = 0.5         -- fraction of the cursor's reach the blade gets with one arm gone
Config.NoArmsAimScale = 0           -- ...with both arms gone (the blade stays put, and can't hit or clash)
Config.OneArmResponsiveness = 0.5   -- multiplier on how fast the blade moves with one arm gone
Config.NoArmsResponsiveness = 0.25  -- ...with both arms gone
Config.DismemberNeckFraction = 0.4  -- the head only comes off when hit in the lower 40% of it (chin to neck); higher is a plain kill
Config.DismemberMinPiece = 0.15     -- a limb cut never leaves less than this fraction of its length on either side of the cut
Config.DismemberImpulse = 40       -- studs/second the cut limb flies away from the blow
Config.DismemberLift = 25           -- studs/second upward kick on the cut limb
Config.DismemberDebrisTime = 8      -- seconds before the loose limb is removed
Config.BloodDuration = 2            -- seconds a victim keeps dripping after a cut
Config.BloodDripInterval = 0.3      -- seconds between drips (guide suggests 0.2 to 0.4)
Config.BloodSplashCount = 6         -- squares dropped at once when the limb comes off
Config.BloodFadeTime = 2            -- seconds a square takes to fade away
Config.BloodMaxSquares = 40         -- most squares alive at once on the server (guide suggests 30 to 50 per player)

return Config
