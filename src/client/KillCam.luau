-- Kill-cam: after the local player is killed in a duel, the camera slowly circles the killer for Config.KillCamTime
-- seconds instead of staring at the ragdoll. The server tags the death with the player attribute "KilledBy"
-- ("<killer UserId>|<time>", a new value every kill so the change always fires). The cam ends early if the player
-- respawns. While it runs, LockedCamera is paused (Main.client asks KillCam.isActive()).
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Config = require(ReplicatedStorage.Shared.Config)

local KillCam = {}

local player = Players.LocalPlayer
local camera = workspace.CurrentCamera
local active = false

function KillCam.isActive()
	return active
end

local function finish()
	active = false
	camera.CameraType = Enum.CameraType.Custom
	local humanoid = player.Character and player.Character:FindFirstChildOfClass("Humanoid")
	if humanoid and humanoid.Health > 0 then
		camera.CameraSubject = humanoid
	end
end

local function run(killer)
	if active then return end
	active = true
	camera.CameraType = Enum.CameraType.Scriptable
	local startedAt = os.clock()
	local connection
	connection = RunService.RenderStepped:Connect(function()
		local elapsed = os.clock() - startedAt
		local character = killer.Character
		local root = character and character:FindFirstChild("HumanoidRootPart")
		local myHumanoid = player.Character and player.Character:FindFirstChildOfClass("Humanoid")
		-- Ends when the time is up, the killer is gone, or the player is alive again (respawned).
		if elapsed >= Config.KillCamTime or not root or (myHumanoid and myHumanoid.Health > 0) then
			connection:Disconnect()
			finish()
			return
		end
		-- A slow orbit around the killer, from a little above, looking at their chest.
		local angle = math.rad(25) + elapsed * 0.5
		local focus = root.Position + Vector3.new(0, 1.5, 0)
		local offset = Vector3.new(math.sin(angle) * 9, 3.5, math.cos(angle) * 9)
		camera.CFrame = CFrame.lookAt(focus + offset, focus)
	end)
end

function KillCam.start()
	player:GetAttributeChangedSignal("KilledBy"):Connect(function()
		local value = player:GetAttribute("KilledBy")
		if type(value) ~= "string" then return end
		local id = tonumber(string.match(value, "^(-?%d+)|"))
		local killer = id and Players:GetPlayerByUserId(id)
		if killer and killer ~= player then
			run(killer)
		end
	end)
end

return KillCam
