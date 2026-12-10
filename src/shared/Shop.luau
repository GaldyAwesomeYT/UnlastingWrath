-- The shop catalog: cosmetic items in four slots. The server (ProgressionService) checks purchases against this list
-- and sets the player attribute "Equip_<Slot>" to the equipped item's id; other systems read the look from there
-- (Shop.bloodColor, Shop.title) and ProgressionService dresses the blade (tint, trail).
local Players = game:GetService("Players")

local Shop = {}

-- The order slots are listed in the shop.
Shop.slots = {
	{ id = "BladeTint", name = "Blade color" },
	{ id = "Trail", name = "Blade trail" },
	{ id = "BloodColor", name = "Blood" },
	{ id = "Title", name = "Title" },
}

local function c(r, g, b)
	return Color3.fromRGB(r, g, b)
end

Shop.items = {
	{ id = "tint_crimson", slot = "BladeTint", name = "Crimson steel", price = 150, color = c(230, 60, 60) },
	{ id = "tint_azure", slot = "BladeTint", name = "Azure steel", price = 150, color = c(80, 150, 255) },
	{ id = "tint_jade", slot = "BladeTint", name = "Jade steel", price = 150, color = c(70, 210, 130) },
	{ id = "tint_gold", slot = "BladeTint", name = "Gilded steel", price = 400, color = c(255, 205, 80) },
	{ id = "tint_obsidian", slot = "BladeTint", name = "Obsidian", price = 400, color = c(40, 40, 55) },

	{ id = "trail_ember", slot = "Trail", name = "Ember trail", price = 300, color = c(255, 150, 40), color2 = c(255, 50, 20) },
	{ id = "trail_frost", slot = "Trail", name = "Frost trail", price = 300, color = c(190, 240, 255), color2 = c(80, 150, 255) },
	{ id = "trail_sakura", slot = "Trail", name = "Sakura trail", price = 500, color = c(255, 200, 220), color2 = c(255, 120, 170) },
	{ id = "trail_shadow", slot = "Trail", name = "Shadow trail", price = 500, color = c(110, 60, 160), color2 = c(20, 10, 40) },

	{ id = "blood_blue", slot = "BloodColor", name = "Blue blood", price = 200, color = c(50, 110, 230) },
	{ id = "blood_green", slot = "BloodColor", name = "Green blood", price = 200, color = c(70, 200, 70) },
	{ id = "blood_purple", slot = "BloodColor", name = "Purple blood", price = 300, color = c(150, 60, 200) },
	{ id = "blood_gold", slot = "BloodColor", name = "Golden blood", price = 600, color = c(255, 200, 40) },

	{ id = "title_ronin", slot = "Title", name = "Ronin", price = 100, text = "Ronin", color = c(200, 200, 200) },
	{ id = "title_duelist", slot = "Title", name = "Duelist", price = 250, text = "Duelist", color = c(120, 200, 255) },
	{ id = "title_executioner", slot = "Title", name = "Executioner", price = 500, text = "Executioner", color = c(255, 90, 90) },
	{ id = "title_shogun", slot = "Title", name = "Shogun", price = 1000, text = "Shogun", color = c(255, 215, 90) },
}

Shop.byId = {}
for _, item in ipairs(Shop.items) do
	Shop.byId[item.id] = item
end

Shop.DEFAULT_BLOOD = c(200, 20, 20)

-- The item a player has equipped in a slot (read from their attribute, so it works on both server and client).
function Shop.equipped(player, slot)
	local id = player and player:GetAttribute("Equip_" .. slot)
	local item = type(id) == "string" and Shop.byId[id] or nil
	if item and item.slot == slot then
		return item
	end
	return nil
end

-- The blood color for a character (its player's equipped blood, else the normal red).
function Shop.bloodColor(character)
	local item = Shop.equipped(Players:GetPlayerFromCharacter(character), "BloodColor")
	return item and item.color or Shop.DEFAULT_BLOOD
end

-- A player's title, or nil. Returns (text, color).
function Shop.title(player)
	local item = Shop.equipped(player, "Title")
	if item then
		return item.text, item.color
	end
	return nil
end

return Shop
