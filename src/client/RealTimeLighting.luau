-- Real-time lighting: the world's time of day follows this player's own device clock, so someone playing
-- at 9pm sees dusk or night and someone at noon sees daylight. Purely visual and client-only (Lighting is
-- not shared between clients when a client changes it), so it never affects combat.
-- Use: require(...).start() once from Main.client.luau.
local Lighting = game:GetService("Lighting")
local TweenService = game:GetService("TweenService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Config = require(ReplicatedStorage.Shared.Config)

local RealTimeLighting = {}

-- Look at a few hours of the day: { hour, brightness, ambient, outdoorAmbient, fogColor }.
-- ClockTime already moves the sun and moon; these only tint things so night isn't pitch black.
local KEYS = {
	{ 0, 1.0, Color3.fromRGB(25, 30, 55), Color3.fromRGB(45, 55, 95), Color3.fromRGB(15, 20, 40) },
	{ 5.5, 1.2, Color3.fromRGB(60, 55, 80), Color3.fromRGB(90, 80, 110), Color3.fromRGB(70, 60, 90) },
	{ 7, 1.8, Color3.fromRGB(120, 105, 95), Color3.fromRGB(150, 125, 110), Color3.fromRGB(230, 170, 130) },
	{ 12, 2.4, Color3.fromRGB(130, 130, 130), Color3.fromRGB(150, 150, 150), Color3.fromRGB(200, 215, 235) },
	{ 17.5, 2.0, Color3.fromRGB(130, 105, 90), Color3.fromRGB(160, 120, 100), Color3.fromRGB(240, 150, 100) },
	{ 19.5, 1.3, Color3.fromRGB(65, 55, 85), Color3.fromRGB(95, 80, 115), Color3.fromRGB(90, 65, 100) },
	{ 24, 1.0, Color3.fromRGB(25, 30, 55), Color3.fromRGB(45, 55, 95), Color3.fromRGB(15, 20, 40) },
}

-- The tint for an hour (0-24), blended between the two nearest looks.
local function lookAt(hour)
	for i = 1, #KEYS - 1 do
		local a, b = KEYS[i], KEYS[i + 1]
		if hour >= a[1] and hour <= b[1] then
			local t = (hour - a[1]) / (b[1] - a[1])
			return {
				Brightness = a[2] + (b[2] - a[2]) * t,
				Ambient = a[3]:Lerp(b[3], t),
				OutdoorAmbient = a[4]:Lerp(b[4], t),
				FogColor = a[5]:Lerp(b[5], t),
			}
		end
	end
	return nil
end

-- The device's local time as hours, e.g. 18.5 for 6:30pm.
local function deviceHour()
	local now = os.date("*t") -- os.date reads the player's own clock on the client
	return now.hour + now.min / 60 + now.sec / 3600
end

local function apply(hour)
	local look = lookAt(hour)
	if not look then return end
	look.ClockTime = hour
	-- A day wraps around at midnight; tweening ClockTime across it would spin the sun backwards, so set it
	-- directly when the jump is large and tween the tint otherwise.
	local jump = math.abs(Lighting.ClockTime - hour)
	if jump > 3 then
		Lighting.ClockTime = hour
		look.ClockTime = nil
	end
	TweenService:Create(Lighting, TweenInfo.new(Config.LightingUpdateTime, Enum.EasingStyle.Linear), look):Play()
end

function RealTimeLighting.start()
	if not Config.RealTimeLighting then return end
	apply(deviceHour())
	task.spawn(function()
		while true do
			task.wait(Config.LightingUpdateTime)
			apply(deviceHour())
		end
	end)
end

return RealTimeLighting
