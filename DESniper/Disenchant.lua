-- DE Sniper: the disenchant window, and a record of what every disenchant
-- really gives - whichever way it was cast.

local ADDON, ns = ...
local Kit = ns.Kit

local D = {}
ns.D = D

local floor, max, min = math.floor, math.max, math.min
local BAGS = { 0, 1, 2, 3, 4, 5 }
D.BAGS = BAGS
local DES_CAP = 5000
local LOOT_WAIT = 6 -- seconds a finished disenchant waits for its loot

D.items = {}  -- what is in your bags to disenchant, in order
D.next = nil  -- the item the button disenchants
D.cast = nil  -- a disenchant being cast: { guid, t, item }
D.await = nil -- a finished disenchant waiting for its loot

local function Now() return GetTime() end

----------------------------------------------------------------------
-- Items
----------------------------------------------------------------------

local function ItemInfo(item)
	if C_Item and C_Item.GetItemInfo then return C_Item.GetItemInfo(item) end
	if GetItemInfo then return GetItemInfo(item) end
end

-- Name, quality, item level, kind and icon of an item; nil while the client
-- is still loading it.
function D.Facts(id, link)
	local name, _, quality, ilvl, _, _, _, _, equipLoc, icon, _, classID = ItemInfo(link or id)
	if not name then
		if C_Item and C_Item.RequestLoadItemDataByID and id then C_Item.RequestLoadItemDataByID(id) end
		return nil
	end
	return {
		name = name, quality = quality, ilvl = ilvl, equipLoc = equipLoc, icon = icon, classID = classID,
		kind = (classID == 2) and "weapon" or "armor",
	}
end

function D.CanDisenchant(id, f)
	if not f then return false end
	if f.quality ~= 2 and f.quality ~= 3 and f.quality ~= 4 then return false end
	if f.classID ~= 2 and f.classID ~= 4 then return false end
	if ns.SKIP_EQUIPLOC[f.equipLoc or ""] then return false end
	if ns.NO_DISENCHANT[id] then return false end
	return ns.Bracket(f.quality, f.kind, f.ilvl) ~= nil
end

-- Your Enchanting skill, or nil when the client does not say.
function D.Skill()
	if not (C_SkillInfo and C_SkillInfo.GetSkillLineInfoByID) then return nil end
	local ok, info = pcall(C_SkillInfo.GetSkillLineInfoByID, ns.ENCHANTING_SKILL_LINE)
	if not ok or type(info) ~= "table" or not info.rank or info.rank <= 0 then return nil end
	return info.rank + (info.modifier or 0)
end

-- The Arcane Salvager's buff. On Forever it is "Boosted Disenchanting":
-- "Disenchanting boosted from time spent near Arcane Salvager. While near
-- Arcane Salvager, chance of bonus disenchanting output is increased."
-- Found by that name (or "Salvager" in a name), then by the spell id it had
-- (saved: db.salvagerSpell), which works in any language.
local SALVAGER_NAMES = { "boosted disenchant", "salvag" }

local function IsSalvagerAura(a)
	local id = a.spellId
	if id and ns.db.salvagerSpell and id == ns.db.salvagerSpell then return true end
	if type(a.name) ~= "string" then return false end
	local name = string.lower(a.name)
	for i = 1, #SALVAGER_NAMES do
		if string.find(name, SALVAGER_NAMES[i], 1, true) then return true end
	end
	return false
end

-- The Arcane Salvager's buff if you have it: its name, then its aura data.
-- A buff the client will not let an addon read (a secret value) is passed
-- over; the third result says one was.
function D.SalvagerBuff()
	if not (C_UnitAuras and C_UnitAuras.GetBuffDataByIndex) then return nil end
	local unread = false
	for i = 1, 40 do
		local ok, a = pcall(C_UnitAuras.GetBuffDataByIndex, "player", i)
		if not ok then return nil, nil, true end
		if not a then break end
		local okm, match = pcall(IsSalvagerAura, a)
		if not okm then
			unread = true
		elseif match then
			return a.name, a
		end
	end
	return nil, nil, unread
end

-- What the log says about the buff: its spell, stacks, how long it lasts and
-- its values (how much it adds is not published).
local function BuffText(name, a)
	local points = {}
	if type(a.points) == "table" then
		for i = 1, #a.points do points[#points + 1] = tostring(a.points[i]) end
	end
	local ends = (a.expirationTime or 0) > 0 and string.format("%.0f s left of %.0f", a.expirationTime - Now(), a.duration or 0) or "no end"
	return string.format("%s (spell %s), %d stacks, %s, values %s", tostring(name), tostring(a.spellId),
		a.applications or 0, ends, (#points > 0) and table.concat(points, " ") or "none")
end

-- Keep the buff's spell id, to know it in any language. A value the client
-- keeps secret is not kept.
local function KeepSpell(a)
	local id = a.spellId
	local secret = rawget(_G, "issecretvalue")
	if type(id) == "number" and not (secret and secret(id)) and ns.db.salvagerSpell ~= id then
		ns.db.salvagerSpell = id
	end
end

-- Watch the buff come and go: log it, keep its spell id, take back a tick
-- of "At an Arcane Salvager" by hand once the buff says so (it would stay
-- on after you leave), and warn when the buff ends. Returns the buff's name
-- while you have it.
function D.CheckSalvager()
	local db = ns.db
	if not db then return nil end -- before the saved settings are loaded
	local name, a, unread = D.SalvagerBuff()
	if not name and unread and D.salvHere and InCombatLockdown and InCombatLockdown() then
		-- in combat the client may keep buffs secret: not reading it is not its end
		return D.salvName
	end
	local here = name ~= nil
	if here ~= D.salvHere then
		D.salvHere = here
		D.dirty = true
		if here then
			local ok, text = pcall(BuffText, name, a)
			ns.Debug("salvager buff: %s%s", ok and text or "details not readable",
				D.salvGoneAt and string.format(" (back after %.1f s)", Now() - D.salvGoneAt) or "")
			pcall(KeepSpell, a)
			D.salvGoneAt = nil
		elseif D.salvSeen then
			ns.Debug("salvager buff gone")
			D.salvGoneAt = Now() -- the warning waits GONE_WAIT for it to come back
		end
		D.salvSeen = D.salvSeen or here
	end
	if here and db.atSalvager then
		db.atSalvager = false
		ns.Print("Found the Arcane Salvager's buff (" .. tostring(name) .. "): \"At an Arcane Salvager\" in the disenchant window "
			.. "now ticks itself while you have it and unticks when it ends, so you need not tick it by hand.")
	end
	D.salvName = name
	return name
end

function D.AtSalvager()
	return D.CheckSalvager() ~= nil or (ns.db and ns.db.atSalvager) or false
end

local GONE_WAIT = 3 -- seconds the buff stays gone before the warning: a refresh may drop it for a moment
local WARN_COLOR = { r = 1, g = 0.55, b = 0.2 }

local function Items(n) return (n == 1) and "1 item" or (n .. " items") end

-- Boosted Disenchanting has ended: say so in chat, and in the middle of the
-- screen while there is still something to disenchant (/des salvager warn
-- off: not at all).
function D.SalvagerEnded()
	if ns.db.salvagerWarn == false then return end
	local n = 0
	local items = D.Collect()
	for i = 1, #items do
		if not items[i].tooLow then n = n + 1 end
	end
	if n > 0 then
		ns.Print(string.format("Boosted Disenchanting has ended, so disenchants no longer get the Arcane Salvager's extra dust and essence. "
			.. "Go back to the Salvager before you disenchant the %s left (/des salvager warn off: no warning).", Items(n)))
		ns.Warn(string.format("DE Sniper: Boosted Disenchanting has ended - %s still to disenchant", Items(n)), WARN_COLOR)
	else
		ns.Print("Boosted Disenchanting has ended: disenchants no longer get the Arcane Salvager's extra dust and essence. Nothing is left to disenchant.")
	end
	ns.Debug("salvager warning: %d items to disenchant", n)
end

function D.SpellName()
	local n = C_Spell and C_Spell.GetSpellName and C_Spell.GetSpellName(ns.DISENCHANT_SPELL)
	if not n and GetSpellInfo then n = GetSpellInfo(ns.DISENCHANT_SPELL) end
	return n or "Disenchant"
end

-- Purchases of this realm not matched to a disenchant yet, oldest first, by item.
function D.OpenPurchases()
	local byId = {}
	local log = ns.db.log
	for i = 1, #log do
		local e = log[i]
		if e.id and not e.de and (e.sc == nil or e.sc == ns.scope) then
			local list = byId[e.id]
			if not list then
				list = {}
				byId[e.id] = list
			end
			list[#list + 1] = e
		end
	end
	return byId
end

-- Everything in your bags that can be disenchanted: bought ones first, the
-- most profitable first; ones your skill is too low for last. Changes nothing.
function D.Collect()
	local items, loading = {}, false
	local db = ns.db
	local open = D.OpenPurchases()
	local used = {}
	local skill = D.Skill()
	if C_Container and C_Container.GetContainerNumSlots then
		for _, bag in ipairs(BAGS) do
			for slot = 1, (C_Container.GetContainerNumSlots(bag) or 0) do
				local info = C_Container.GetContainerItemInfo(bag, slot)
				local id = info and info.itemID
				if id and not db.keep[id] then
					local f = D.Facts(id, info.hyperlink)
					if not f then
						loading = true
					elseif D.CanDisenchant(id, f) and (db.deBound or not info.isBound) then
						local it = {
							bag = bag, slot = slot, id = id, link = info.hyperlink, icon = info.iconFileID or f.icon,
							quality = f.quality, ilvl = f.ilvl, kind = f.kind, name = f.name,
							bound = info.isBound, locked = info.isLocked,
						}
						it.value = ns.Value(f.quality, f.kind, f.ilvl)
						it.need = ns.SkillFor(f.ilvl)
						it.tooLow = (skill ~= nil and it.need ~= nil and skill < it.need) or false
						used[id] = (used[id] or 0) + 1
						local e = open[id] and open[id][used[id]]
						if e then it.paid, it.buy = e.price, e end
						items[#items + 1] = it
					end
				end
			end
		end
	end
	table.sort(items, function(a, b)
		if a.tooLow ~= b.tooLow then return not a.tooLow end
		local ab, bb = a.paid ~= nil, b.paid ~= nil
		if ab ~= bb then return ab end
		local pa = (a.value or 0) - (a.paid or 0)
		local pb = (b.value or 0) - (b.paid or 0)
		if pa ~= pb then return pa > pb end
		if a.bag ~= b.bag then return a.bag < b.bag end
		return a.slot < b.slot
	end)
	return items, loading, skill
end

-- The window's list, and the item the button disenchants next.
function D.Scan()
	local items, loading, skill = D.Collect()
	D.items, D.loading, D.skill = items, loading, skill
	-- next: the one you picked while it is still there, else the first one you can do
	local nextItem
	if D.picked then
		for i = 1, #items do
			local it = items[i]
			if it.bag == D.picked.bag and it.slot == D.picked.slot and it.id == D.picked.id then
				nextItem = it
				break
			end
		end
		if not nextItem then D.picked = nil end
	end
	if not nextItem then
		for i = 1, #items do
			if not items[i].tooLow and not items[i].locked then
				nextItem = items[i]
				break
			end
		end
	end
	D.next = nextItem
end

----------------------------------------------------------------------
-- The button (a secure one: casting needs your key press)
----------------------------------------------------------------------

function D.SetButton()
	local b = D.button
	if not b then return end
	if InCombatLockdown and InCombatLockdown() then
		D.buttonStale = true
		return
	end
	D.buttonStale = false
	local it = D.next
	if it then
		b:SetAttribute("type", "spell")
		b:SetAttribute("spell", D.SpellName())
		b:SetAttribute("target-bag", it.bag)
		b:SetAttribute("target-slot", it.slot)
	else
		b:SetAttribute("type", nil)
		b:SetAttribute("spell", nil)
		b:SetAttribute("target-bag", nil)
		b:SetAttribute("target-slot", nil)
	end
	b.target = it
end

function D.ApplyBinding()
	local f = D.frame
	if not f then return end
	if InCombatLockdown and InCombatLockdown() then
		D.bindingStale = true
		return
	end
	D.bindingStale = false
	if ClearOverrideBindings then ClearOverrideBindings(f) end
	local key = ns.db and ns.db.dekey
	if key and f:IsShown() and SetOverrideBindingClick then
		SetOverrideBindingClick(f, true, key, "DESniperDisenchantButton", "LeftButton")
	end
end

----------------------------------------------------------------------
-- Tracking what a disenchant gives
----------------------------------------------------------------------

local function IsDisenchant(spellID)
	if not spellID then return false end
	if spellID == ns.DISENCHANT_SPELL then return true end
	local n = C_Spell and C_Spell.GetSpellName and C_Spell.GetSpellName(spellID)
	return n ~= nil and n == D.SpellName()
end

local function Describe(bag, slot)
	local info = C_Container.GetContainerItemInfo(bag, slot)
	if not info or not info.itemID then return nil end
	local f = D.Facts(info.itemID, info.hyperlink)
	return {
		bag = bag, slot = slot, id = info.itemID, link = info.hyperlink,
		quality = f and f.quality, ilvl = f and f.ilvl, kind = f and f.kind, name = f and f.name,
	}
end

-- The item the game locked for the cast.
local function FindLocked()
	if not (C_Container and C_Container.GetContainerNumSlots) then return nil end
	for _, bag in ipairs(BAGS) do
		for slot = 1, (C_Container.GetContainerNumSlots(bag) or 0) do
			local info = C_Container.GetContainerItemInfo(bag, slot)
			if info and info.isLocked and info.itemID then
				local f = D.Facts(info.itemID, info.hyperlink)
				if D.CanDisenchant(info.itemID, f) then return Describe(bag, slot) end
			end
		end
	end
	return nil
end

-- "You receive loot: %sx%d." -> a pattern for the chat line (a fallback for
-- when the loot window could not be read).
local function ChatPattern(fmt)
	if type(fmt) ~= "string" then return nil end
	local p = fmt:gsub("([%(%)%.%+%-%*%?%[%]%^%$])", "%%%1")
	p = p:gsub("%%s", "(.+)"):gsub("%%d", "(%%d+)")
	return "^" .. p .. "$"
end

function D.ReadLoot()
	local c = D.await
	if not c and D.cast and Now() - D.cast.t < 10 then c = D.cast end -- loot before the cast finished
	if not c or not GetNumLootItems then return end
	local out, any = {}, false
	for i = 1, (GetNumLootItems() or 0) do
		local link = GetLootSlotLink and GetLootSlotLink(i)
		local id = link and tonumber(string.match(link, "item:(%d+)"))
		if id then
			if not ns.MAT_NAME[id] then return end -- not the loot of a disenchant
			local _, _, qty = GetLootSlotInfo(i)
			out[id] = (out[id] or 0) + (qty or 1)
			any = true
		end
	end
	if not any then return end
	if c == D.await then
		D.Finish(c, out)
	else
		c.loot = out
	end
end

function D.OnChatLoot(msg)
	local c = D.await
	if not c or type(msg) ~= "string" then return end
	local link, qty
	local pm = ChatPattern(LOOT_ITEM_SELF_MULTIPLE)
	if pm then link, qty = msg:match(pm) end
	if not link then
		local ps = ChatPattern(LOOT_ITEM_SELF)
		if ps then link = msg:match(ps) end
		qty = 1
	end
	local id = link and tonumber(string.match(link, "item:(%d+)"))
	if id and ns.MAT_NAME[id] then
		c.chatOut = c.chatOut or {}
		c.chatOut[id] = (c.chatOut[id] or 0) + (tonumber(qty) or 1)
	end
end

-- A disenchant is done: keep what it gave, and tie it to its purchase.
function D.Finish(c, out)
	D.await = nil
	local it = c.item or {}
	local db = ns.db
	local rec = {
		t = time(), id = it.id, item = it.link or it.name, q = it.quality, kind = it.kind, ilvl = it.ilvl,
		out = out, sc = ns.scope,
	}
	if it.quality and it.ilvl then
		rec.bk = ns.BKey(it.quality, it.kind, it.ilvl)
		rec.mp = ns.MatSnapshot(it.quality, it.kind, it.ilvl, out)
	else
		rec.mp = ns.MatSnapshot(nil, nil, nil, out)
	end
	if D.AtSalvager() then rec.salv = true end
	-- the purchase it came from: the oldest one of that item not disenchanted yet
	if it.id then
		local log = db.log
		for i = 1, #log do
			local e = log[i]
			if e.id == it.id and not e.de and (e.sc == nil or e.sc == ns.scope) then
				e.de, e.out = rec.t, out
				rec.paid, rec.bt, rec.ev, rec.bsalv = e.price, e.t, e.value, e.salv
				break
			end
		end
	end
	local des = db.des
	des[#des + 1] = rec
	while #des > DES_CAP do table.remove(des, 1) end
	if ns.Debug then
		local parts = {}
		for mat, n in pairs(out or {}) do parts[#parts + 1] = (ns.MatName and ns.MatName(mat) or mat) .. " x" .. n end
		table.sort(parts)
		ns.Debug("disenchanted %s (%s): %s%s%s", tostring(it.name or it.id), tostring(it.ilvl or "?"),
			(#parts > 0) and table.concat(parts, " ") or "nothing read", rec.salv and ", at the Salvager" or "",
			rec.paid and (", bought for " .. rec.paid) or "")
	end
	D.lastRec = rec
	if ns.Sell then ns.Sell.heldDirty = true end
	if ns.Stats and ns.Stats.Invalidate then ns.Stats.Invalidate() end
	if ns.SalvagerInvalidate then ns.SalvagerInvalidate() end
	D.Refresh()
	return rec
end

----------------------------------------------------------------------
-- Window
----------------------------------------------------------------------

local WIDTH, LIST_ROWS, ROW_H, LAST_LINES = 600, 10, 16, 5
local LIST_TOP, LAST_TOP = 92, 292
local f, listLines, lastLines, offset = nil, {}, {}, 0

local LIST_COLS = {
	{ id = "item",   x = 10,  w = 230, justify = "LEFT",  title = "Item" },
	{ id = "ilvl",   x = 244, w = 30,  justify = "RIGHT", title = "iLvl" },
	{ id = "paid",   x = 278, w = 72,  justify = "RIGHT", title = "Paid" },
	{ id = "value",  x = 354, w = 72,  justify = "RIGHT", title = "Expected" },
	{ id = "profit", x = 430, w = 66,  justify = "RIGHT", title = "Profit" },
	{ id = "note",   x = 504, w = 90,  justify = "LEFT",  title = "" },
}
local LAST_COLS = {
	{ id = "time",   x = 10,  w = 34,  justify = "LEFT",  title = "" },
	{ id = "item",   x = 48,  w = 166, justify = "LEFT",  title = "" },
	{ id = "out",    x = 218, w = 172, justify = "LEFT",  title = "Got" },
	{ id = "worth",  x = 394, w = 66,  justify = "RIGHT", title = "Worth" },
	{ id = "paid",   x = 464, w = 62,  justify = "RIGHT", title = "Paid" },
	{ id = "profit", x = 530, w = 62,  justify = "RIGHT", title = "Profit" },
}

local function ItemText(it)
	local color = Kit.QUALITY_COLOR[it.quality] or "ffffffff"
	return "|c" .. color .. (it.name or ("item " .. tostring(it.id))) .. "|r"
end

local function ShowItemTooltip(self)
	local it = self.item
	if not it or not GameTooltip then return end
	GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
	local ok = GameTooltip.SetBagItem and pcall(GameTooltip.SetBagItem, GameTooltip, it.bag, it.slot)
	if not ok and it.link then pcall(GameTooltip.SetHyperlink, GameTooltip, it.link) end
	GameTooltip:AddLine(" ")
	GameTooltip:AddLine("Disenchants, on average:", 0.2, 0.8, 1)
	local b = ns.Bracket(it.quality, it.kind, it.ilvl)
	if b then
		for i = 1, #b.drops do
			local d = b.drops[i]
			local qty = (d.min == d.max) and tostring(d.min) or (d.min .. "-" .. d.max)
			GameTooltip:AddDoubleLine(string.format("%s%% %s x%s", tostring(floor(d.chance * 1000 + 0.5) / 10), ns.MatName(d.mat), qty),
				ns.MatPrice(d.mat) and (ns.Money(ns.MatPrice(d.mat)) .. " each") or "no price", 1, 1, 1, 1, 1, 1)
		end
	end
	GameTooltip:AddDoubleLine("Expected value after " .. ns.db.cut .. "% cut", ns.Money(it.value), 1, 1, 1, 1, 1, 1)
	if it.buy then
		local e = it.buy
		GameTooltip:AddDoubleLine("Bought " .. ((date and e.t) and date("%d %b %H:%M", e.t) or ""), ns.Money(e.price), 0.2, 0.8, 1, 1, 1, 1)
		if e.value then GameTooltip:AddDoubleLine("Expected when bought", ns.Money(e.value), 1, 1, 1, 1, 1, 1) end
	end
	if it.tooLow then
		GameTooltip:AddLine(string.format("Needs Enchanting %d (you have %d) - left out of the queue.", it.need, D.skill or 0), 1, 0.4, 0.4, true)
	end
	GameTooltip:AddLine("Left-click: disenchant this one next. Right-click: keep it (never offered again).", 0.6, 0.6, 0.6, true)
	GameTooltip:Show()
end

local function ShowRecTooltip(self)
	local r = self.rec
	if not r or not GameTooltip then return end
	GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
	local ok = type(r.item) == "string" and r.item:find("|H", 1, true) and pcall(GameTooltip.SetHyperlink, GameTooltip, r.item)
	if not ok then GameTooltip:AddLine(tostring(r.item or "Unknown item")) end
	GameTooltip:AddLine(" ")
	GameTooltip:AddDoubleLine("Disenchanted " .. ((date and r.t) and date("%d %b %H:%M", r.t) or ""), "", 0.2, 0.8, 1)
	GameTooltip:AddLine("Got: " .. ns.OutText(r.out), 1, 1, 1, true)
	local now = ns.OutValue(r.out)
	local thenv = ns.OutValue(r.out, r.mp)
	GameTooltip:AddDoubleLine("Worth now, after the cut", ns.Money(now), 1, 1, 1, 1, 1, 1)
	GameTooltip:AddDoubleLine("Worth when disenchanted", ns.Money(thenv), 1, 1, 1, 1, 1, 1)
	if r.q then
		local exp = ns.ExpectedOut(r.q, r.kind, r.ilvl)
		GameTooltip:AddDoubleLine("Average for this kind", ns.Money(ns.OutValue(exp, r.mp)), 1, 1, 1, 1, 1, 1)
	end
	if r.paid then
		GameTooltip:AddDoubleLine("Paid " .. ((date and r.bt) and date("%d %b %H:%M", r.bt) or ""), ns.Money(r.paid), 1, 1, 1, 1, 1, 1)
		local p = now - r.paid
		GameTooltip:AddDoubleLine("Profit at today's prices", ns.Money(p), 1, 1, 1, Kit.RGB(Kit.ProfitColor(p)))
	else
		GameTooltip:AddLine("Not bought with DE Sniper.", 0.6, 0.6, 0.6)
	end
	if r.salv then GameTooltip:AddLine("Disenchanted at an Arcane Salvager.", 0.25, 0.82, 1) end
	GameTooltip:Show()
end

local function OnItemClick(self, button)
	local it = self.item
	if not it then return end
	if button == "RightButton" then
		ns.db.keep[it.id] = true
		D.notice = "Kept " .. (it.name or "it") .. ": never offered for disenchanting. /des unkeep " .. it.id .. " undoes it."
	else
		D.picked = { bag = it.bag, slot = it.slot, id = it.id }
		D.notice = nil
	end
	D.Refresh()
end

local function Build()
	f = Kit.Window("DESniperDEFrame", WIDTH, 424, "DE Sniper - Disenchant", "dePos")
	D.frame = f
	f.close:SetScript("OnClick", function() D.Hide() end)

	f.skill = Kit.Text(f, "GameFontDisableSmall")
	f.skill:SetPoint("TOPLEFT", 190, -12)
	f.skill:SetPoint("RIGHT", f, "RIGHT", -34, 0)

	-- the button: a secure action button, so a key press can cast
	local b = CreateFrame("Button", "DESniperDisenchantButton", f, "SecureActionButtonTemplate, UIPanelButtonTemplate")
	b:SetSize(160, 26)
	b:SetPoint("TOPLEFT", 10, -32)
	b:RegisterForClicks("AnyUp", "AnyDown")
	b:SetScript("PreClick", function(self)
		D.clicked = { item = self.target, t = Now() }
	end)
	b:HookScript("OnEnter", function(self)
		Kit.Tooltip(self, "Disenchant the next item",
			"The one shown on the right. Your key: " .. (ns.db.dekey or "none") .. " (/des dekey to change it).",
			"Whatever you disenchant - here, from the spellbook or another addon - is recorded with what it gave.")
	end)
	b:HookScript("OnLeave", Kit.HideTooltip)
	D.button = b

	f.icon = f:CreateTexture(nil, "ARTWORK")
	f.icon:SetSize(22, 22)
	f.icon:SetPoint("TOPLEFT", 180, -34)
	f.nextName = Kit.Text(f, "GameFontHighlight")
	f.nextName:SetPoint("TOPLEFT", 208, -32)
	f.nextName:SetWidth(380)
	f.nextInfo = Kit.Text(f, "GameFontHighlightSmall")
	f.nextInfo:SetPoint("TOPLEFT", 208, -48)
	f.nextInfo:SetWidth(380)

	f.bound = Kit.Check(f, "Soulbound items too", 8, -64, function(self)
		ns.db.deBound = self:GetChecked() and true or false
		D.Refresh()
	end, "Off: only items that are not soulbound are offered, so your own gear stays safe.")
	f.salv = Kit.Check(f, "At an Arcane Salvager", 170, -64, function(self)
		ns.db.atSalvager = self:GetChecked() and true or false
		D.Refresh()
	end, "Ticks itself while you have Boosted Disenchanting, the buff you get near an Arcane Salvager, so the statistics can tell those disenchants apart and measure what it really adds. Tick it by hand only for a Salvager whose buff is not recognised; it unticks itself once the buff shows.")
	f.salvNote = Kit.Text(f, "GameFontDisableSmall")
	f.salvNote:SetPoint("LEFT", f.salv.label, "RIGHT", 6, 0)
	f.sell = Kit.Button(f, "When to sell", 100, WIDTH - 110, -64)
	f.sell:SetScript("OnClick", function() if ns.Sell then ns.Sell.Show() end end)
	f.sell:SetScript("OnEnter", function(self)
		Kit.Tooltip(self, "When to sell", "What you bought and have not disenchanted, its materials' prices then and now, and which hours of the day they sell for most.")
	end)
	f.sell:SetScript("OnLeave", Kit.HideTooltip)

	Kit.Rule(f, LIST_TOP - 4)
	local _, lines = Kit.Table(f, LIST_COLS, LIST_TOP, LIST_ROWS, ROW_H, WIDTH - 12)
	for i = 1, #lines do
		lines[i].desOwnTip = true -- shows its own breakdown, not the item tooltip block
		lines[i]:SetScript("OnEnter", ShowItemTooltip)
		lines[i]:SetScript("OnLeave", Kit.HideTooltip)
		lines[i]:SetScript("OnClick", OnItemClick)
		lines[i].mark = lines[i]:CreateTexture(nil, "BACKGROUND")
		lines[i].mark:SetAllPoints()
		lines[i].mark:SetColorTexture(0.2, 0.6, 1, 0.18)
		lines[i].mark:Hide()
	end
	listLines = lines
	f:EnableMouseWheel(true)
	f:SetScript("OnMouseWheel", function(_, delta)
		local maxOffset = max(#D.items - LIST_ROWS, 0)
		offset = min(max(offset - delta, 0), maxOffset)
		D.Update()
	end)
	f.count = Kit.Text(f, "GameFontDisableSmall", "RIGHT")
	f.count:SetPoint("TOPRIGHT", -12, -(LIST_TOP + 14 + LIST_ROWS * ROW_H + 2))
	f.empty = Kit.Text(f, "GameFontDisableSmall")
	f.empty:SetPoint("TOPLEFT", 12, -(LIST_TOP + 18))
	f.empty:SetText("Nothing to disenchant in your bags. Items you buy arrive in your mailbox first.")

	Kit.Rule(f, LAST_TOP - 4)
	local lastTitle = Kit.Text(f, "GameFontNormalSmall")
	lastTitle:SetPoint("TOPLEFT", 10, -LAST_TOP)
	lastTitle:SetText("Last disenchants")
	local _, ll = Kit.Table(f, LAST_COLS, LAST_TOP, LAST_LINES, 14, WIDTH - 12)
	for i = 1, #ll do
		ll[i]:SetScript("OnEnter", ShowRecTooltip)
		ll[i]:SetScript("OnLeave", Kit.HideTooltip)
	end
	lastLines = ll

	f.summary = Kit.Text(f, "GameFontHighlightSmall")
	f.summary:SetPoint("BOTTOMLEFT", 12, 26)
	f.summary:SetPoint("RIGHT", f, "RIGHT", -100, 0)
	f.notice = Kit.Text(f, "GameFontDisableSmall")
	f.notice:SetPoint("BOTTOMLEFT", 12, 10)
	f.notice:SetPoint("RIGHT", f, "RIGHT", -100, 0)
	f.stats = Kit.Button(f, "Statistics", 84, WIDTH - 94, -(424 - 34))
	f.stats:SetScript("OnClick", function() if ns.Stats then ns.Stats.Show() end end)

	f:HookScript("OnShow", function()
		D.ApplyBinding()
		D.Refresh()
	end)
	f:HookScript("OnHide", function() D.ApplyBinding() end)
end

function D.Update()
	if not f or not f:IsShown() then return end
	local db = ns.db
	local skill = D.skill
	local buff = D.salvName
	if D.salvHere == nil then buff = D.CheckSalvager() end
	f.skill:SetText((skill and ("Enchanting " .. skill) or "") .. (db.dekey and ("   key: " .. db.dekey) or ""))
	f.bound:SetChecked(db.deBound and true or false)
	f.salv:SetChecked((db.atSalvager or buff) and true or false)
	f.salvNote:SetText(buff and ("|c" .. Kit.SALV_COLOR .. "(" .. buff .. ")|r") or "")

	local it = D.next
	if it then
		f.icon:SetTexture(it.icon)
		f.icon:Show()
		f.nextName:SetText(ItemText(it))
		local parts = { "expected " .. ns.Money(it.value) }
		if it.paid then
			parts[#parts + 1] = "paid " .. ns.Money(it.paid)
			local p = (it.value or 0) - it.paid
			parts[#parts + 1] = "|c" .. Kit.ProfitColor(p) .. ((p >= 0) and "+" or "-") .. ns.PlainMoney(p) .. "|r"
		end
		f.nextInfo:SetText(table.concat(parts, "  -  "))
		D.button:SetText("Disenchant" .. (db.dekey and (" [" .. db.dekey .. "]") or ""))
		if not (InCombatLockdown and InCombatLockdown()) then D.button:Enable() end
	else
		f.icon:Hide()
		f.nextName:SetText(D.loading and "|cff9d9d9dLoading your bags...|r" or "|cff9d9d9dNothing to disenchant|r")
		f.nextInfo:SetText("")
		D.button:SetText("Disenchant")
		if not (InCombatLockdown and InCombatLockdown()) then D.button:Disable() end
	end

	local items = D.items
	local maxOffset = max(#items - LIST_ROWS, 0)
	if offset > maxOffset then offset = maxOffset end
	for i = 1, LIST_ROWS do
		local l = listLines[i]
		local x = items[i + offset]
		l.item = x
		if x then
			local c = l.cells
			c.item:SetText(ItemText(x))
			c.ilvl:SetText(tostring(x.ilvl or ""))
			Kit.SetMoney(c.paid, x.paid)
			Kit.SetMoney(c.value, x.value)
			if x.paid then
				local p = (x.value or 0) - x.paid
				Kit.SetMoney(c.profit, p, Kit.ProfitColor(p))
			else
				c.profit:SetText("")
			end
			local note = ""
			if x == D.next then
				note = "|cff40a0ffnext|r"
			elseif x.tooLow then
				note = "|cffff6060needs " .. x.need .. "|r"
			elseif x.locked then
				note = "|cff9d9d9dbusy|r"
			elseif x.bound then
				note = "|cff9d9d9dsoulbound|r"
			end
			c.note:SetText(note)
			if x == D.next then l.mark:Show() else l.mark:Hide() end
			l:Show()
		else
			l:Hide()
		end
	end
	if #items == 0 then f.empty:Show() else f.empty:Hide() end
	f.count:SetText(#items > LIST_ROWS and string.format("%d-%d of %d", offset + 1, min(offset + LIST_ROWS, #items), #items) or "")

	-- last disenchants, newest first
	local des = db.des
	local shown = 0
	for i = #des, 1, -1 do
		local r = des[i]
		if r.sc == nil or r.sc == ns.scope then
			shown = shown + 1
			if shown > LAST_LINES then break end
			local l = lastLines[shown]
			local c = l.cells
			l.rec = r
			c.time:SetText((date and r.t) and date("%H:%M", r.t) or "")
			local name = type(r.item) == "string" and (r.item:match("%[(.-)%]") or r.item) or "?"
			c.item:SetText("|c" .. (Kit.QUALITY_COLOR[r.q] or "ffffffff") .. name .. "|r")
			c.out:SetText(ns.OutText(r.out, true))
			local worth = ns.OutValue(r.out)
			Kit.SetMoney(c.worth, worth, r.salv and Kit.SALV_COLOR)
			Kit.SetMoney(c.paid, r.paid)
			if r.paid then
				Kit.SetMoney(c.profit, worth - r.paid, Kit.ProfitColor(worth - r.paid))
			else
				c.profit:SetText("")
			end
			l:Show()
		end
	end
	for i = shown + 1, LAST_LINES do lastLines[i]:Hide() end

	-- summary
	local n, value, nb, paid, valueB = #items, 0, 0, 0, 0
	for i = 1, #items do
		value = value + (items[i].value or 0)
		if items[i].paid then
			nb = nb + 1
			paid = paid + items[i].paid
			valueB = valueB + (items[i].value or 0)
		end
	end
	if n == 0 then
		f.summary:SetText("")
	elseif nb > 0 then
		f.summary:SetText(string.format("%d to disenchant, expected %s.  Bought with DE Sniper: %d, paid %s, expected %s.",
			n, ns.Money(value), nb, ns.Money(paid), ns.Money(valueB)))
	else
		f.summary:SetText(string.format("%d to disenchant, expected %s.", n, ns.Money(value)))
	end
	f.notice:SetText(D.notice or "Left-click a row to do it next, right-click to keep it. Autoloot makes it quickest.")
end

-- Bags changed, a setting changed, an item loaded: look again.
function D.Refresh()
	if not ns.db then return end
	D.Scan()
	D.SetButton()
	D.Update()
end

function D.Show()
	if InCombatLockdown and InCombatLockdown() then
		ns.Print("The disenchant window opens after combat.")
		D.showAfterCombat = true
		return
	end
	if not f then Build() end
	f:Place(-320)
	f:Show()
end

function D.Hide()
	if not f then return end
	if InCombatLockdown and InCombatLockdown() then
		ns.Print("The disenchant window closes after combat.")
		D.hideAfterCombat = true
		return
	end
	f:Hide()
end

function D.Toggle()
	if f and f:IsShown() then D.Hide() else D.Show() end
end

function D.IsShown()
	return f ~= nil and f:IsShown() and true or false
end

----------------------------------------------------------------------
-- Events
----------------------------------------------------------------------

local EVENTS = {
	"UNIT_SPELLCAST_SENT", "UNIT_SPELLCAST_START", "UNIT_SPELLCAST_SUCCEEDED",
	"UNIT_SPELLCAST_FAILED", "UNIT_SPELLCAST_INTERRUPTED", "ITEM_LOCK_CHANGED",
	"LOOT_READY", "LOOT_OPENED", "CHAT_MSG_LOOT", "BAG_UPDATE_DELAYED", "GET_ITEM_INFO_RECEIVED",
	"PLAYER_REGEN_ENABLED", "SKILL_LINES_CHANGED", "UNIT_AURA",
}

function D.OnEvent(event, ...)
	if event == "UNIT_SPELLCAST_SENT" then
		local unit, _, guid, spellID = ...
		if unit ~= "player" or not IsDisenchant(spellID) then return end
		local c = { guid = guid, t = Now() }
		if D.clicked and D.clicked.item and Now() - D.clicked.t < 3 then c.item = D.clicked.item end
		D.clicked = nil
		D.cast = c
	elseif event == "ITEM_LOCK_CHANGED" then
		local bag, slot = ...
		local c = D.cast
		-- the item the game locks for the cast is the one being disenchanted
		-- (it wins over what the button pointed at, should they differ)
		if c and slot and C_Container and Now() - c.t < 2 and not c.lockSeen then
			local info = C_Container.GetContainerItemInfo(bag, slot)
			if info and info.isLocked then
				c.lockSeen = true
				if not c.item or c.item.bag ~= bag or c.item.slot ~= slot then c.item = Describe(bag, slot) end
			end
		end
		D.dirty = true
	elseif event == "UNIT_SPELLCAST_START" then
		local unit, guid, spellID = ...
		if unit ~= "player" or not IsDisenchant(spellID) then return end
		if not D.cast then D.cast = { guid = guid, t = Now() } end
		if not D.cast.item then D.cast.item = FindLocked() end
	elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
		local unit, guid, spellID = ...
		if unit ~= "player" or not IsDisenchant(spellID) then return end
		local c = D.cast or { guid = guid, t = Now() }
		if not c.item then c.item = FindLocked() end
		D.cast = nil
		c.doneAt = Now()
		D.await = c
		if c.loot then D.Finish(c, c.loot) end -- the loot came first
	elseif event == "UNIT_SPELLCAST_FAILED" or event == "UNIT_SPELLCAST_INTERRUPTED" then
		local unit, guid = ...
		if unit == "player" and D.cast and D.cast.guid == guid then D.cast = nil end
	elseif event == "LOOT_READY" or event == "LOOT_OPENED" then
		D.ReadLoot()
	elseif event == "CHAT_MSG_LOOT" then
		D.OnChatLoot(...)
	elseif event == "BAG_UPDATE_DELAYED" then
		D.dirty = true
		if ns.Sell then ns.Sell.heldDirty = true end
	elseif event == "GET_ITEM_INFO_RECEIVED" then
		if D.loading then D.dirty = true end
	elseif event == "PLAYER_REGEN_ENABLED" then
		D.CheckSalvager() -- buffs kept secret in combat can be read again
		if D.showAfterCombat then
			D.showAfterCombat = nil
			D.Show()
		end
		if D.hideAfterCombat then
			D.hideAfterCombat = nil
			D.Hide()
		end
		if D.buttonStale then D.SetButton() end
		if D.bindingStale then D.ApplyBinding() end
	elseif event == "SKILL_LINES_CHANGED" then
		D.dirty = true
	elseif event == "UNIT_AURA" then
		local unit, info = ...
		if unit == "player" then
			D.dirty = true
			-- the Salvager's buff only comes or goes with an aura added or removed
			if type(info) ~= "table" or info.isFullUpdate or info.addedAuras or info.removedAuraInstanceIDs then
				D.CheckSalvager()
			end
		end
	end
end

function D.Tick()
	local c = D.await
	if c and Now() - (c.doneAt or 0) > LOOT_WAIT then
		if c.chatOut then
			D.Finish(c, c.chatOut)
		else
			D.await = nil -- no loot seen: not recorded
		end
	end
	if D.salvGoneAt and Now() - D.salvGoneAt >= GONE_WAIT then
		D.salvGoneAt = nil
		if not D.CheckSalvager() then D.SalvagerEnded() end
	end
	if D.dirty and f and f:IsShown() then
		D.dirty = false
		D.Refresh()
	end
end

local ev = CreateFrame("Frame")
for i = 1, #EVENTS do pcall(ev.RegisterEvent, ev, EVENTS[i]) end
ev:SetScript("OnEvent", function(_, event, ...)
	if ns.loaded then D.OnEvent(event, ...) end
end)
local since = 0
ev:SetScript("OnUpdate", function(_, elapsed)
	since = since + (elapsed or 0)
	if since < 0.2 then return end
	since = 0
	if ns.loaded then D.Tick() end
end)
