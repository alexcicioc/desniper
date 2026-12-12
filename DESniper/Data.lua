-- DE Sniper: disenchant tables and enchanting materials.
--
-- Brackets and chances are the Classic tables (warcraft.wiki.gg "Disenchanting
-- tables"), which WoW Forever's own bracket table follows. Where sources
-- disagree the lower figure is used, so values err on the cautious side.

local ADDON, ns = ...

local M = {
	STRANGE_DUST = 10940, SOUL_DUST = 11083, VISION_DUST = 11137, DREAM_DUST = 11176, ILLUSION_DUST = 16204,
	L_MAGIC = 10938, G_MAGIC = 10939, L_ASTRAL = 10998, G_ASTRAL = 11082,
	L_MYSTIC = 11134, G_MYSTIC = 11135, L_NETHER = 11174, G_NETHER = 11175,
	L_ETERNAL = 16202, G_ETERNAL = 16203,
	S_GLIMMERING = 10978, L_GLIMMERING = 11084, S_GLOWING = 11138, L_GLOWING = 11139,
	S_RADIANT = 11177, L_RADIANT = 11178, S_BRILLIANT = 14343, L_BRILLIANT = 14344,
	NEXUS = 20725,
}
ns.M = M

-- Display / scan order.
ns.MAT_ORDER = {
	M.STRANGE_DUST, M.SOUL_DUST, M.VISION_DUST, M.DREAM_DUST, M.ILLUSION_DUST,
	M.L_MAGIC, M.G_MAGIC, M.L_ASTRAL, M.G_ASTRAL, M.L_MYSTIC, M.G_MYSTIC,
	M.L_NETHER, M.G_NETHER, M.L_ETERNAL, M.G_ETERNAL,
	M.S_GLIMMERING, M.L_GLIMMERING, M.S_GLOWING, M.L_GLOWING,
	M.S_RADIANT, M.L_RADIANT, M.S_BRILLIANT, M.L_BRILLIANT,
	M.NEXUS,
}

-- Used until the client has the real (localised) name cached.
ns.MAT_NAME = {
	[M.STRANGE_DUST] = "Strange Dust", [M.SOUL_DUST] = "Soul Dust", [M.VISION_DUST] = "Vision Dust",
	[M.DREAM_DUST] = "Dream Dust", [M.ILLUSION_DUST] = "Illusion Dust",
	[M.L_MAGIC] = "Lesser Magic Essence", [M.G_MAGIC] = "Greater Magic Essence",
	[M.L_ASTRAL] = "Lesser Astral Essence", [M.G_ASTRAL] = "Greater Astral Essence",
	[M.L_MYSTIC] = "Lesser Mystic Essence", [M.G_MYSTIC] = "Greater Mystic Essence",
	[M.L_NETHER] = "Lesser Nether Essence", [M.G_NETHER] = "Greater Nether Essence",
	[M.L_ETERNAL] = "Lesser Eternal Essence", [M.G_ETERNAL] = "Greater Eternal Essence",
	[M.S_GLIMMERING] = "Small Glimmering Shard", [M.L_GLIMMERING] = "Large Glimmering Shard",
	[M.S_GLOWING] = "Small Glowing Shard", [M.L_GLOWING] = "Large Glowing Shard",
	[M.S_RADIANT] = "Small Radiant Shard", [M.L_RADIANT] = "Large Radiant Shard",
	[M.S_BRILLIANT] = "Small Brilliant Shard", [M.L_BRILLIANT] = "Large Brilliant Shard",
	[M.NEXUS] = "Nexus Crystal",
}

-- Three lesser essences combine into one greater and back, so each is worth
-- at least its converted form.
ns.LESSER_TO_GREATER = {
	[M.L_MAGIC] = M.G_MAGIC, [M.L_ASTRAL] = M.G_ASTRAL, [M.L_MYSTIC] = M.G_MYSTIC,
	[M.L_NETHER] = M.G_NETHER, [M.L_ETERNAL] = M.G_ETERNAL,
}
ns.GREATER_TO_LESSER = {}
for lesser, greater in pairs(ns.LESSER_TO_GREATER) do
	ns.GREATER_TO_LESSER[greater] = lesser
end

local function D(mat, chance, qmin, qmax)
	return { mat = mat, chance = chance, min = qmin, max = qmax, avg = (qmin + qmax) / 2 }
end

local function B(lo, hi, ...)
	return { lo = lo, hi = hi, drops = { ... } }
end

-- Uncommon gear: armor leans to dust, weapons to essence. `weaponEssence`
-- is for a bracket whose weapons give another essence than its armor.
local function Green(lo, hi, dust, dmin, dmax, essence, emin, emax, shard, armorChances, weaponChances, weaponEssence)
	local function build(c, ess)
		local drops = { D(dust, c[1], dmin, dmax), D(ess, c[2], emin, emax) }
		if shard and c[3] and c[3] > 0 then
			drops[#drops + 1] = D(shard, c[3], 1, 1)
		end
		return { lo = lo, hi = hi, drops = drops }
	end
	return build(armorChances, essence), build(weaponChances, weaponEssence or essence)
end

local armor, weapon = {}, {}
local function AddGreen(...)
	local a, w = Green(...)
	armor[#armor + 1] = a
	weapon[#weapon + 1] = w
end

--        ilvl      dust             qty   essence      qty   shard            armor d/e/s        weapon d/e/s
AddGreen(1, 15,    M.STRANGE_DUST,  1, 2, M.L_MAGIC,   1, 2, nil,             { .80, .20 },      { .20, .80 })
AddGreen(16, 20,   M.STRANGE_DUST,  2, 3, M.G_MAGIC,   1, 2, M.S_GLIMMERING,  { .75, .20, .05 }, { .20, .75, .05 })
-- Weapons of item level 21-30 give Greater Magic Essence, not the Astral
-- essence armor of their level gives: Classic's own quirk (reported on its
-- forums in 2019 for required level 16-25, armor unaffected), kept on
-- Forever. Here 16 wands and bows of item level 26-27 gave it 14 times and
-- Greater Astral Essence never (their dust and shards were of their
-- bracket), December 2026. 21-25 rests on those reports alone, and no melee
-- weapon of either bracket was disenchanted yet.
AddGreen(21, 25,   M.STRANGE_DUST,  4, 6, M.L_ASTRAL,  1, 2, M.S_GLIMMERING,  { .75, .15, .10 }, { .15, .75, .10 }, M.G_MAGIC)
AddGreen(26, 30,   M.SOUL_DUST,     1, 2, M.G_ASTRAL,  1, 2, M.L_GLIMMERING,  { .75, .20, .05 }, { .20, .75, .05 }, M.G_MAGIC)
AddGreen(31, 35,   M.SOUL_DUST,     2, 5, M.L_MYSTIC,  1, 2, M.S_GLOWING,     { .75, .20, .05 }, { .20, .75, .05 })
AddGreen(36, 40,   M.VISION_DUST,   1, 2, M.G_MYSTIC,  1, 2, M.L_GLOWING,     { .75, .20, .05 }, { .20, .75, .05 })
AddGreen(41, 45,   M.VISION_DUST,   2, 5, M.L_NETHER,  1, 2, M.S_RADIANT,     { .75, .20, .05 }, { .20, .75, .05 })
AddGreen(46, 50,   M.DREAM_DUST,    1, 2, M.G_NETHER,  1, 2, M.L_RADIANT,     { .75, .20, .05 }, { .20, .75, .05 })
AddGreen(51, 55,   M.DREAM_DUST,    2, 5, M.L_ETERNAL, 1, 2, M.S_BRILLIANT,   { .75, .20, .05 }, { .22, .75, .03 })
AddGreen(56, 60,   M.ILLUSION_DUST, 1, 2, M.G_ETERNAL, 1, 2, M.L_BRILLIANT,   { .75, .20, .05 }, { .22, .75, .03 })
AddGreen(61, 999,  M.ILLUSION_DUST, 2, 5, M.G_ETERNAL, 2, 2, M.L_BRILLIANT,   { .75, .20, .05 }, { .22, .75, .03 })

-- [item quality] -> armor / weapon tables, or one table for both ("any").
ns.DE = {
	[2] = { armor = armor, weapon = weapon },
	[3] = {
		any = {
			B(1, 25, D(M.S_GLIMMERING, 1, 1, 1)),
			B(26, 30, D(M.L_GLIMMERING, 1, 1, 1)),
			B(31, 35, D(M.S_GLOWING, 1, 1, 1)),
			B(36, 40, D(M.L_GLOWING, 1, 1, 1)),
			B(41, 45, D(M.S_RADIANT, 1, 1, 1)),
			B(46, 50, D(M.L_RADIANT, 1, 1, 1)),
			B(51, 55, D(M.S_BRILLIANT, 1, 1, 1)),
			B(56, 999, D(M.L_BRILLIANT, .995, 1, 1), D(M.NEXUS, .005, 1, 1)),
		},
	},
	[4] = {
		any = {
			B(40, 45, D(M.S_RADIANT, 1, 2, 4)),
			B(46, 50, D(M.L_RADIANT, 1, 2, 4)),
			B(51, 55, D(M.S_BRILLIANT, 1, 2, 4)),
			B(56, 60, D(M.NEXUS, 1, 1, 1)),
			B(61, 999, D(M.NEXUS, 1, 1, 2)),
		},
	},
}

-- Equipment slots that never disenchant.
ns.SKIP_EQUIPLOC = {
	[""] = true,
	INVTYPE_NON_EQUIP = true, INVTYPE_NON_EQUIP_IGNORE = true,
	INVTYPE_BODY = true, INVTYPE_TABARD = true, INVTYPE_BAG = true,
	INVTYPE_QUIVER = true, INVTYPE_AMMO = true, INVTYPE_THROWN = true,
}

-- Items that look disenchantable but are not: the wands enchanters craft.
-- If they disenchanted by the normal tables an enchanter could turn two
-- essences into three, so the game flags them. Forever added several; the
-- ids are the eleven "Wands" recipes of Forever's Enchanting.
ns.NO_DISENCHANT = {
	[11287] = true,  -- Lesser Magic Wand
	[11288] = true,  -- Greater Magic Wand
	[11289] = true,  -- Lesser Mystic Wand
	[11290] = true,  -- Greater Mystic Wand (Classic id)
	[217287] = true, -- Greater Mystic Wand (Forever id)
	[247789] = true, -- Novice's Practice Wand
	[249144] = true, -- Twisted Nether Wand
	[249234] = true, -- Dreambough Wand
	[249232] = true, -- Lesser Eternal Wand
	[249237] = true, -- Greater Eternal Wand
	[249385] = true, -- Brilliant Wand
	[279246] = true, -- Torch of Light
}

----------------------------------------------------------------------
-- Disenchanting
----------------------------------------------------------------------

ns.DISENCHANT_SPELL = 13262
ns.ENCHANTING_SKILL_LINE = 333

-- Enchanting skill needed to disenchant an item, by its item level
-- (Classic rules: { highest item level, skill }).
ns.DE_SKILL = {
	{ 20, 1 }, { 25, 25 }, { 30, 50 }, { 35, 75 }, { 40, 100 },
	{ 45, 125 }, { 50, 150 }, { 55, 175 }, { 60, 200 }, { 9999, 225 },
}

function ns.SkillFor(ilvl)
	if not ilvl then return nil end
	for i = 1, #ns.DE_SKILL do
		if ilvl <= ns.DE_SKILL[i][1] then return ns.DE_SKILL[i][2] end
	end
	return 225
end
