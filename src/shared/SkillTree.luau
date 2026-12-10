-- The skill tree: three branches of three nodes. Every node trades something for something else, so no build is
-- strictly stronger. Skill points come from kills (Config.KillsPerSkillPoint).
-- `effects` are keys the server reads through ProgressionService.mod / .add:
--   multiplied (default 1): Damage (your damage), Speed (walk speed), Health (max health), DashCooldown, ClashGain
--     (how fast your Max-Clash bar fills)
--   added (default 0): Block (extra damage cut while guarding, 0.1 = 10 points), QuickDraw (extra quick-draw damage
--     multiplier), KillHeal (health restored on a kill)
local SkillTree = {}

SkillTree.additive = { Block = true, QuickDraw = true, KillHeal = true }

SkillTree.branches = {
	{ id = "Iron", name = "IRON", color = Color3.fromRGB(120, 160, 230) },
	{ id = "Wind", name = "WIND", color = Color3.fromRGB(110, 220, 160) },
	{ id = "Blade", name = "BLADE", color = Color3.fromRGB(235, 100, 90) },
}

SkillTree.nodes = {
	{ id = "iron1", branch = "Iron", row = 1, name = "Thick Skin", cost = 1, requires = {},
		desc = "+10% max health, -4% walk speed.", effects = { Health = 1.10, Speed = 0.96 } },
	{ id = "iron2", branch = "Iron", row = 2, name = "Stone Guard", cost = 2, requires = { "iron1" },
		desc = "Guarding blocks 10 points more damage, dash cooldown +15%.", effects = { Block = 0.10, DashCooldown = 1.15 } },
	{ id = "iron3", branch = "Iron", row = 3, name = "Last Stand", cost = 3, requires = { "iron2" },
		desc = "Heal 20 health on every kill, -5% damage.", effects = { KillHeal = 20, Damage = 0.95 } },

	{ id = "wind1", branch = "Wind", row = 1, name = "Light Step", cost = 1, requires = {},
		desc = "+6% walk speed, -5% max health.", effects = { Speed = 1.06, Health = 0.95 } },
	{ id = "wind2", branch = "Wind", row = 2, name = "Quick Dash", cost = 2, requires = { "wind1" },
		desc = "Dash cooldown -20%, guarding blocks 5 points less damage.", effects = { DashCooldown = 0.80, Block = -0.05 } },
	{ id = "wind3", branch = "Wind", row = 3, name = "Phantom", cost = 3, requires = { "wind2" },
		desc = "Dash cooldown -35%, -8% damage.", effects = { DashCooldown = 0.65, Damage = 0.92 } },

	{ id = "blade1", branch = "Blade", row = 1, name = "Sharp Edge", cost = 1, requires = {},
		desc = "+6% damage, -5% max health.", effects = { Damage = 1.06, Health = 0.95 } },
	{ id = "blade2", branch = "Blade", row = 2, name = "Iaido", cost = 2, requires = { "blade1" },
		desc = "Quick-draw hits do +0.4x more damage, -4% walk speed.", effects = { QuickDraw = 0.4, Speed = 0.96 } },
	{ id = "blade3", branch = "Blade", row = 3, name = "Bloodlust", cost = 3, requires = { "blade2" },
		desc = "+12% damage, but your Max-Clash bar fills 25% faster.", effects = { Damage = 1.12, ClashGain = 1.25 } },
}

SkillTree.byId = {}
for _, node in ipairs(SkillTree.nodes) do
	SkillTree.byId[node.id] = node
end

-- Combines the effects of every unlocked node (a set of node ids) into one table.
function SkillTree.aggregate(unlocked)
	local total = {}
	for id in pairs(unlocked) do
		local node = SkillTree.byId[id]
		if node then
			for key, value in pairs(node.effects) do
				if SkillTree.additive[key] then
					total[key] = (total[key] or 0) + value
				else
					total[key] = (total[key] or 1) * value
				end
			end
		end
	end
	return total
end

-- Points spent on a set of unlocked nodes.
function SkillTree.spent(unlocked)
	local sum = 0
	for id in pairs(unlocked) do
		local node = SkillTree.byId[id]
		if node then sum += node.cost end
	end
	return sum
end

-- Whether `id` can be unlocked given the unlocked set (not already unlocked, every prerequisite unlocked).
function SkillTree.canUnlock(id, unlocked)
	local node = SkillTree.byId[id]
	if not node or unlocked[id] then return false end
	for _, req in ipairs(node.requires) do
		if not unlocked[req] then return false end
	end
	return true
end

return SkillTree
