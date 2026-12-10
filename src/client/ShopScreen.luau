-- The fullscreen shop and skill tree, opened and closed with the player's Shop key (Main.client.luau calls toggle; Esc
-- closes). While it is open the mouse is free (Main.client passes isOpen to Weapon), like the leaderboard.
--   SHOP    cosmetic items in four slots (blade color, trail, blood, title): buy, equip, unequip
--   SKILLS  the skill tree: spend skill points on nodes, or respec for coins
-- It also draws a small coin counter in the bottom-right corner of the HUD. Everything shown comes from the server's
-- snapshot (the Profile remote); every click is only a request (ShopAction) that the server checks.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local Config = require(ReplicatedStorage.Shared.Config)
local Remotes = require(ReplicatedStorage.Shared.Remotes)
local Shop = require(ReplicatedStorage.Shared.Shop)
local SkillTree = require(ReplicatedStorage.Shared.SkillTree)
local Controls = require(script.Parent.Controls)

local ShopScreen = {}

local ACCENT = Color3.fromRGB(255, 220, 60)
local PANEL_COLOR = Color3.fromRGB(22, 22, 30)
local ROW_COLOR = Color3.fromRGB(40, 40, 52)
local BUTTON_COLOR = Color3.fromRGB(58, 58, 70)
local MUTED = Color3.fromRGB(190, 190, 200)
local GREEN = Color3.fromRGB(60, 160, 80)

local TABS = { "Shop", "Skills" }

local function corner(parent, radius)
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, radius or 8)
	c.Parent = parent
	return c
end

local function label(parent, props)
	local l = Instance.new("TextLabel")
	l.BackgroundTransparency = 1
	l.Font = props.font or Enum.Font.GothamBold
	l.TextSize = props.size or 16
	l.TextColor3 = props.color or Color3.new(1, 1, 1)
	l.TextXAlignment = props.align or Enum.TextXAlignment.Left
	l.TextWrapped = props.wrap or false
	l.Text = props.text or ""
	l.Size = props.sizeUdim or UDim2.new(1, 0, 0, 20)
	l.Position = props.position or UDim2.new()
	l.LayoutOrder = props.order or 0
	l.Parent = parent
	return l
end

local function button(parent, text, color)
	local b = Instance.new("TextButton")
	b.BorderSizePixel = 0
	b.Font = Enum.Font.GothamBold
	b.TextSize = 15
	b.TextColor3 = Color3.new(1, 1, 1)
	b.BackgroundColor3 = color or BUTTON_COLOR
	b.AutoButtonColor = true
	b.Text = text
	b.Parent = parent
	corner(b, 8)
	return b
end

function ShopScreen.start()
	local player = Players.LocalPlayer
	local playerGui = player:WaitForChild("PlayerGui")

	local profile = { coins = 0, points = 0, kills = 0, owned = {}, equipped = {}, skills = {}, unsaved = false }
	local tab = "Shop"
	local selectedSkill = nil

	----------------------------------------------------------------------------------------------------
	-- HUD coin counter
	----------------------------------------------------------------------------------------------------
	local hud = Instance.new("ScreenGui")
	hud.Name = "CoinCounter"
	hud.ResetOnSpawn = false
	hud.DisplayOrder = 4
	hud.Parent = playerGui

	local coinLabel = Instance.new("TextLabel")
	coinLabel.AnchorPoint = Vector2.new(1, 1)
	coinLabel.Position = UDim2.new(1, -12, 1, -12)
	coinLabel.Size = UDim2.fromOffset(190, 44)
	coinLabel.BackgroundColor3 = Color3.fromRGB(20, 20, 26)
	coinLabel.BackgroundTransparency = 0.35
	coinLabel.BorderSizePixel = 0
	coinLabel.Font = Enum.Font.GothamBold
	coinLabel.TextSize = 15
	coinLabel.TextColor3 = ACCENT
	coinLabel.Parent = hud
	corner(coinLabel, 8)

	local gainLabel = Instance.new("TextLabel")
	gainLabel.AnchorPoint = Vector2.new(1, 1)
	gainLabel.Position = UDim2.new(1, -14, 1, -58)
	gainLabel.Size = UDim2.fromOffset(120, 24)
	gainLabel.BackgroundTransparency = 1
	gainLabel.Font = Enum.Font.GothamBlack
	gainLabel.TextSize = 20
	gainLabel.TextColor3 = ACCENT
	gainLabel.TextTransparency = 1
	gainLabel.TextXAlignment = Enum.TextXAlignment.Right
	gainLabel.Parent = hud
	local gainToken = 0

	local function refreshCoinLabel()
		coinLabel.Text = profile.coins .. " coins  |  " .. profile.points .. " skill pts\n" .. Controls.label("Shop") .. ": shop and skills"
	end

	local function showGain(amount)
		gainToken += 1
		local mine = gainToken
		gainLabel.Text = "+" .. amount
		gainLabel.TextTransparency = 0
		gainLabel.Position = UDim2.new(1, -14, 1, -58)
		TweenService:Create(gainLabel, TweenInfo.new(1.2), { TextTransparency = 1, Position = UDim2.new(1, -14, 1, -88) }):Play()
		task.delay(1.3, function()
			if gainToken == mine then
				gainLabel.TextTransparency = 1
			end
		end)
	end

	----------------------------------------------------------------------------------------------------
	-- Fullscreen screen
	----------------------------------------------------------------------------------------------------
	local screen = Instance.new("ScreenGui")
	screen.Name = "ShopScreen"
	screen.ResetOnSpawn = false
	screen.IgnoreGuiInset = true
	screen.DisplayOrder = 40
	screen.Enabled = false
	screen.Parent = playerGui

	local backdrop = Instance.new("Frame")
	backdrop.Size = UDim2.fromScale(1, 1)
	backdrop.BackgroundColor3 = Color3.new(0, 0, 0)
	backdrop.BackgroundTransparency = 0.25
	backdrop.BorderSizePixel = 0
	backdrop.Active = true
	backdrop.Parent = screen

	local column = Instance.new("Frame")
	column.AnchorPoint = Vector2.new(0.5, 0.5)
	column.Position = UDim2.fromScale(0.5, 0.5)
	column.Size = UDim2.new(0.94, 0, 0.92, 0)
	column.BackgroundTransparency = 1
	column.Parent = backdrop
	local widthLimit = Instance.new("UISizeConstraint")
	widthLimit.MaxSize = Vector2.new(680, 10000)
	widthLimit.Parent = column
	local layout = Instance.new("UIListLayout")
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Padding = UDim.new(0, 8)
	layout.HorizontalAlignment = Enum.HorizontalAlignment.Center
	layout.Parent = column

	label(column, { text = "SHOP & SKILLS", size = 32, color = ACCENT, font = Enum.Font.GothamBlack, sizeUdim = UDim2.new(1, 0, 0, 40), order = 1 })
	local header = label(column, { size = 16, color = Color3.new(1, 1, 1), sizeUdim = UDim2.new(1, 0, 0, 22), order = 2 })

	local tabRow = Instance.new("Frame")
	tabRow.Size = UDim2.new(1, 0, 0, 38)
	tabRow.BackgroundTransparency = 1
	tabRow.LayoutOrder = 3
	tabRow.Parent = column
	local tabLayout = Instance.new("UIListLayout")
	tabLayout.FillDirection = Enum.FillDirection.Horizontal
	tabLayout.Padding = UDim.new(0, 8)
	tabLayout.SortOrder = Enum.SortOrder.LayoutOrder
	tabLayout.Parent = tabRow

	local content = Instance.new("Frame")
	content.Size = UDim2.new(1, 0, 1, -150)
	content.BackgroundColor3 = PANEL_COLOR
	content.BackgroundTransparency = 0.1
	content.BorderSizePixel = 0
	content.LayoutOrder = 4
	content.Parent = column
	corner(content, 10)

	label(column, { text = "Press the shop key or Esc to close", size = 14, color = MUTED, font = Enum.Font.Gotham, sizeUdim = UDim2.new(1, 0, 0, 20), order = 5 })

	-- Shop tab: a scrolling list.
	local shopList = Instance.new("ScrollingFrame")
	shopList.Size = UDim2.new(1, -16, 1, -16)
	shopList.Position = UDim2.fromOffset(8, 8)
	shopList.BackgroundTransparency = 1
	shopList.BorderSizePixel = 0
	shopList.ScrollBarThickness = 6
	shopList.AutomaticCanvasSize = Enum.AutomaticSize.Y
	shopList.CanvasSize = UDim2.new()
	shopList.Parent = content
	local shopLayout = Instance.new("UIListLayout")
	shopLayout.SortOrder = Enum.SortOrder.LayoutOrder
	shopLayout.Padding = UDim.new(0, 4)
	shopLayout.Parent = shopList

	-- Skills tab: the tree on top, details and buttons below.
	local skillFrame = Instance.new("Frame")
	skillFrame.Size = UDim2.new(1, -16, 1, -16)
	skillFrame.Position = UDim2.fromOffset(8, 8)
	skillFrame.BackgroundTransparency = 1
	skillFrame.Visible = false
	skillFrame.Parent = content

	local tree = Instance.new("Frame")
	tree.Size = UDim2.new(1, 0, 0.6, 0)
	tree.BackgroundTransparency = 1
	tree.Parent = skillFrame

	local detail = Instance.new("Frame")
	detail.Position = UDim2.new(0, 0, 0.62, 0)
	detail.Size = UDim2.new(1, 0, 0.38, 0)
	detail.BackgroundColor3 = ROW_COLOR
	detail.BorderSizePixel = 0
	detail.Parent = skillFrame
	corner(detail, 8)
	local detailTitle = label(detail, { size = 18, color = ACCENT, position = UDim2.fromOffset(12, 6), sizeUdim = UDim2.new(1, -24, 0, 24) })
	local detailText = label(detail, { size = 15, font = Enum.Font.Gotham, color = Color3.new(1, 1, 1), wrap = true, position = UDim2.fromOffset(12, 32), sizeUdim = UDim2.new(1, -24, 1, -78) })
	detailText.TextYAlignment = Enum.TextYAlignment.Top
	local unlockButton = button(detail, "UNLOCK", GREEN)
	unlockButton.AnchorPoint = Vector2.new(1, 1)
	unlockButton.Position = UDim2.new(1, -10, 1, -8)
	unlockButton.Size = UDim2.fromOffset(130, 34)
	local respecButton = button(detail, "RESPEC (" .. Config.RespecCost .. ")", BUTTON_COLOR)
	respecButton.AnchorPoint = Vector2.new(1, 1)
	respecButton.Position = UDim2.new(1, -150, 1, -8)
	respecButton.Size = UDim2.fromOffset(150, 34)

	local nodeButtons = {} -- [node id] = TextButton

	local function skillStatus(node)
		if profile.skills[node.id] then return "owned" end
		if SkillTree.canUnlock(node.id, profile.skills) then
			return profile.points >= node.cost and "available" or "short"
		end
		return "locked"
	end

	local function refreshSkills()
		for _, node in ipairs(SkillTree.nodes) do
			local b = nodeButtons[node.id]
			local branch
			for _, br in ipairs(SkillTree.branches) do
				if br.id == node.branch then branch = br end
			end
			local status = skillStatus(node)
			b.Text = node.name .. "\n" .. (status == "owned" and "UNLOCKED" or (node.cost .. (node.cost == 1 and " point" or " points")))
			b.BackgroundColor3 = status == "owned" and branch.color or ROW_COLOR
			b.TextColor3 = status == "owned" and Color3.new(0, 0, 0) or (status == "locked" and MUTED or Color3.new(1, 1, 1))
			local stroke = b:FindFirstChildOfClass("UIStroke")
			stroke.Color = branch.color
			stroke.Thickness = (selectedSkill == node.id) and 4 or (status == "available" and 2 or 1)
			stroke.Transparency = status == "locked" and 0.6 or 0
		end
		local node = selectedSkill and SkillTree.byId[selectedSkill]
		if not node then
			detailTitle.Text = "Select a skill"
			detailText.Text = "Skill points come from kills (every " .. Config.KillsPerSkillPoint .. "). Each skill is a trade-off. Skills are off for the two fighters of a duel."
			unlockButton.Visible = false
		else
			local status = skillStatus(node)
			detailTitle.Text = node.name .. "  -  " .. node.cost .. (node.cost == 1 and " point" or " points")
			local extra = ""
			if status == "locked" then
				extra = "\nNeeds " .. SkillTree.byId[node.requires[1]].name .. " first."
			end
			detailText.Text = node.desc .. extra
			unlockButton.Visible = status ~= "owned"
			local enabled = status == "available"
			unlockButton.BackgroundColor3 = enabled and GREEN or BUTTON_COLOR
			unlockButton.TextTransparency = enabled and 0 or 0.5
		end
	end

	for i, branch in ipairs(SkillTree.branches) do
		local col = Instance.new("Frame")
		col.Position = UDim2.new((i - 1) / #SkillTree.branches, 0, 0, 0)
		col.Size = UDim2.new(1 / #SkillTree.branches, 0, 1, 0)
		col.BackgroundTransparency = 1
		col.Parent = tree
		label(col, { text = branch.name, size = 14, color = branch.color, align = Enum.TextXAlignment.Center, sizeUdim = UDim2.new(1, 0, 0, 18) })
		for _, node in ipairs(SkillTree.nodes) do
			if node.branch == branch.id then
				local top = 0.1 + (node.row - 1) * 0.31
				if node.row > 1 then
					local line = Instance.new("Frame")
					line.AnchorPoint = Vector2.new(0.5, 0)
					line.Position = UDim2.new(0.5, 0, top - 0.07, 0)
					line.Size = UDim2.new(0, 4, 0.07, 0)
					line.BackgroundColor3 = branch.color
					line.BorderSizePixel = 0
					line.Parent = col
				end
				local b = button(col, "", ROW_COLOR)
				b.AnchorPoint = Vector2.new(0.5, 0)
				b.Position = UDim2.new(0.5, 0, top, 0)
				b.Size = UDim2.new(0.84, 0, 0.24, 0)
				b.TextSize = 15
				local stroke = Instance.new("UIStroke")
				stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
				stroke.Parent = b
				nodeButtons[node.id] = b
				b.Activated:Connect(function()
					selectedSkill = node.id
					refreshSkills()
				end)
			end
		end
	end

	unlockButton.Activated:Connect(function()
		if selectedSkill then
			Remotes.ShopAction:FireServer("Unlock", selectedSkill)
		end
	end)
	respecButton.Activated:Connect(function()
		Remotes.ShopAction:FireServer("Respec")
	end)

	-- Shop rows.
	local function refreshShop()
		for _, child in ipairs(shopList:GetChildren()) do
			if child:IsA("GuiObject") then child:Destroy() end
		end
		local order = 0
		for _, slot in ipairs(Shop.slots) do
			order += 1
			label(shopList, { text = string.upper(slot.name), size = 14, color = ACCENT, sizeUdim = UDim2.new(1, -8, 0, 24), order = order })
			for _, item in ipairs(Shop.items) do
				if item.slot == slot.id then
					order += 1
					local row = Instance.new("Frame")
					row.Size = UDim2.new(1, -8, 0, 38)
					row.BackgroundColor3 = ROW_COLOR
					row.BorderSizePixel = 0
					row.LayoutOrder = order
					row.Parent = shopList
					corner(row, 8)

					local swatch = Instance.new("Frame")
					swatch.Position = UDim2.fromOffset(10, 8)
					swatch.Size = UDim2.fromOffset(22, 22)
					swatch.BackgroundColor3 = item.color
					swatch.BorderSizePixel = 0
					swatch.Parent = row
					corner(swatch, 5)
					if item.color2 then
						local grad = Instance.new("UIGradient")
						grad.Color = ColorSequence.new(item.color, item.color2)
						grad.Parent = swatch
					end

					label(row, { text = item.name, size = 16, position = UDim2.fromOffset(44, 9), sizeUdim = UDim2.new(1, -200, 0, 20) })
					local owned = profile.owned[item.id]
					local equipped = profile.equipped[slot.id] == item.id
					local b
					if not owned then
						local affordable = profile.coins >= item.price
						b = button(row, "BUY  " .. item.price, affordable and GREEN or BUTTON_COLOR)
						b.TextTransparency = affordable and 0 or 0.5
						b.Activated:Connect(function()
							Remotes.ShopAction:FireServer("Buy", item.id)
						end)
					elseif equipped then
						b = button(row, "EQUIPPED", ACCENT)
						b.TextColor3 = Color3.new(0, 0, 0)
						b.Activated:Connect(function()
							Remotes.ShopAction:FireServer("Unequip", slot.id)
						end)
					else
						b = button(row, "EQUIP", BUTTON_COLOR)
						b.Activated:Connect(function()
							Remotes.ShopAction:FireServer("Equip", item.id)
						end)
					end
					b.AnchorPoint = Vector2.new(1, 0.5)
					b.Position = UDim2.new(1, -8, 0.5, 0)
					b.Size = UDim2.fromOffset(118, 28)
				end
			end
		end
	end

	local tabButtons = {}
	local function refreshAll()
		header.Text = profile.coins .. " coins   |   " .. profile.points .. " skill points   |   " .. profile.kills .. " kills" .. (profile.unsaved and "   (progress not being saved)" or "")
		for _, name in ipairs(TABS) do
			local b = tabButtons[name]
			b.BackgroundColor3 = name == tab and ACCENT or BUTTON_COLOR
			b.TextColor3 = name == tab and Color3.new(0, 0, 0) or Color3.new(1, 1, 1)
		end
		shopList.Visible = tab == "Shop"
		skillFrame.Visible = tab == "Skills"
		refreshShop()
		refreshSkills()
		refreshCoinLabel()
	end

	for i, name in ipairs(TABS) do
		local b = button(tabRow, string.upper(name), BUTTON_COLOR)
		b.Size = UDim2.new(1 / #TABS, -6, 1, 0)
		b.LayoutOrder = i
		b.TextSize = 17
		tabButtons[name] = b
		b.Activated:Connect(function()
			tab = name
			refreshAll()
		end)
	end

	Remotes.Profile.OnClientEvent:Connect(function(snapshot, gained)
		if type(snapshot) ~= "table" then return end
		profile = snapshot
		if type(gained) == "number" and gained > 0 then
			showGain(gained)
		end
		refreshAll()
	end)
	Controls.onChanged(refreshCoinLabel)

	refreshAll()
	Remotes.ShopAction:FireServer("Sync")

	local api = {}
	function api.isOpen()
		return screen.Enabled
	end
	function api.close()
		screen.Enabled = false
	end
	function api.toggle()
		screen.Enabled = not screen.Enabled
		if screen.Enabled then
			refreshAll()
		end
	end
	return api
end

return ShopScreen
