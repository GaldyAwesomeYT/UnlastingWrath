-- A short message toast near the top of the screen (bow offers, matchmaking status, arena kills). The server sends
-- the text over the Notice remote; the client can also show one itself with Notice.show.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local Remotes = require(ReplicatedStorage.Shared.Remotes)

local Notice = {}

local gui = Instance.new("ScreenGui")
gui.Name = "Notice"
gui.ResetOnSpawn = false
gui.DisplayOrder = 6

local label = Instance.new("TextLabel")
label.AnchorPoint = Vector2.new(0.5, 0)
label.Position = UDim2.new(0.5, 0, 0.16, 0)
label.Size = UDim2.fromOffset(560, 34)
label.BackgroundColor3 = Color3.fromRGB(20, 20, 26)
label.BackgroundTransparency = 1
label.BorderSizePixel = 0
label.Font = Enum.Font.GothamBold
label.TextSize = 18
label.TextColor3 = Color3.new(1, 1, 1)
label.TextTransparency = 1
label.Text = ""
label.Parent = gui
local corner = Instance.new("UICorner")
corner.CornerRadius = UDim.new(0, 8)
corner.Parent = label

local token = 0

-- Shows `text` for `duration` seconds (default 4), then fades it out. A newer message replaces it.
function Notice.show(text, duration)
	token += 1
	local mine = token
	label.Text = text
	label.BackgroundTransparency = 0.25
	label.TextTransparency = 0
	task.delay(duration or 4, function()
		if mine ~= token then return end
		local info = TweenInfo.new(0.5)
		TweenService:Create(label, info, { BackgroundTransparency = 1, TextTransparency = 1 }):Play()
	end)
end

function Notice.start()
	gui.Parent = Players.LocalPlayer:WaitForChild("PlayerGui")
	Remotes.Notice.OnClientEvent:Connect(function(text)
		if type(text) == "string" then
			Notice.show(text)
		end
	end)
end

return Notice
