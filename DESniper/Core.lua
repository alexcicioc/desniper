-- DE Sniper: scanning, valuation, price limits and the buy queue.
--
-- Written against the WoW Forever client (1.60.1), which uses the modern
-- C_AuctionHouse API. Three facts about that API shape everything here:
--   * a browse query only returns the cheapest price per item, and that
--     figure can be stale, so nothing is bought from it;
--   * a search for one item returns its individual auctions, each with an
--     auction ID and a fixed buyout, and that is what gets bought;
--   * PlaceBid needs a key press or click of its own, every time.

local ADDON, ns = ...

ns.version = "0.16.1"

local floor, min, max, abs = math.floor, math.min, math.max, math.abs

local function Print(msg)
	print("|cff33ccffDE Sniper|r: " .. tostring(msg))
end
ns.Print = Print

-- A message in the middle of the screen, with the raid warning sound while
-- sounds are on (/des sound).
function ns.Warn(text, color)
	if RaidWarningUtil and RaidWarningUtil.AddMessage then
		pcall(RaidWarningUtil.AddMessage, text, color, 8)
	elseif RaidNotice_AddMessage and RaidWarningFrame then
		pcall(RaidNotice_AddMessage, RaidWarningFrame, text, color, 8)
	end
	if ns.db and ns.db.sound and PlaySound then
		pcall(PlaySound, (SOUNDKIT and SOUNDKIT.RAID_WARNING) or 8959)
	end
end

-- The log: what the addon asks the auction house, what comes back (how many
-- listings, the cheapest few, how long it took, timeouts), and what it
-- decides. Kept in the saved variables file (WTF/Account/<account>/
-- SavedVariables/DESniper.lua, written on logout or /reload) so a session
-- can be looked at afterwards. Prices in it are in copper. On unless
-- /des debug off; the newest LOG_KEEP to LOG_MAX lines are kept.
local LOG_MAX, LOG_KEEP = 8000, 6000
local function Debug(fmt, ...)
	local db = ns.db
	if not db or not db.debug then return end
	local ok, line = pcall(string.format, fmt, ...)
	if not ok then line = tostring(fmt) end
	local log = db.debugLog
	if type(log) ~= "table" then
		log = {}
		db.debugLog = log
	end
	log[#log + 1] = (date and date("%H:%M:%S ") or string.format("%.1f ", GetTime())) .. line
	if #log > LOG_MAX then
		local keep = {}
		for i = #log - LOG_KEEP + 1, #log do keep[#keep + 1] = log[i] end
		db.debugLog = keep
	end
end
ns.Debug = Debug

----------------------------------------------------------------------
-- Settings
----------------------------------------------------------------------

local defaults = {
	minMargin = 25,        -- expected profit must be at least this % of the price paid (after the AH cut)
	minProfit = 100,       -- and at least this much in copper
	maxItemPrice = 0,      -- absolute cap per item in copper, 0 = none
	jumpPct = 25,          -- stop when the price is this much above the last one shown or paid, 0 = off
	jumpAction = "stop",   -- "stop" waits for Accept / Skip, "skip" moves on by itself
	reserve = 0,           -- never spend below this much gold (copper)
	cut = 5,               -- auction house cut on the materials you sell, in percent
	depth = 1,             -- 1 = value a material at its lowest asking price; N = the price N units into its market
	matSecs = 120,         -- re-price the materials behind the listed items at least this often
	longshots = false,     -- count drops with under 1% chance (the Nexus Crystal on level 56+ blues)
	salvager = false,      -- value items as if disenchanted at an Arcane Salvager (ns.SalvagerFactor)
	conservative = true,   -- value materials at the lower of today's price and their recent median
	convert = true,        -- count 3 lesser essences = 1 greater
	matsMaxAge = 600,      -- seconds before material prices are scanned again
	sort = "profit",       -- "profit" or "roi"
	confirm = "auto",      -- when buying stops to ask: "auto" = only while no minimum is set, "always", "never"
	bulk = 5,              -- stop and ask when this many of one item are under the limit, 0 = off
	near = true,           -- also list (greyed, never bought) items priced under their value but over the limit
	auto = false,          -- auto refresh while the window is open
	autoSecs = 15,         -- seconds between quick checks of the watched items
	fullSecs = 120,        -- a full scan at most this often while nothing is profitable
	sound = true,          -- play a sound when auto refresh finds something
	autoOpen = true,
	showLog = true,        -- show the latest purchases under the list
	dekey = "N",           -- the disenchant key while the disenchant window is open
	deBound = false,       -- offer soulbound items for disenchanting too
	atSalvager = false,    -- you said you are disenchanting at an Arcane Salvager
	salvagerWarn = true,   -- warn when the Salvager's buff, Boosted Disenchanting, ends
	statsPeriod = "7d",
	minimap = true,        -- the button on the minimap
	minimapAngle = 215,
	tooltip = true,        -- what an item disenchants into, and for how much, on its tooltip
	sellAlert = 10,        -- alert when what you bought and have not disenchanted is worth this % more than when bought, 0 = off
	sellMin = 5000,        -- and at least this much more, in copper
	debug = true,          -- keep the log (/des debug)
	qualities = { [2] = true, [3] = true, [4] = false },
}

local function CopyTable1(t)
	local c = {}
	for k, v in pairs(t) do c[k] = v end
	return c
end

function ns.InitDB()
	DESniperDB = DESniperDB or {}
	local db = DESniperDB
	-- 0.1 stored "pay up to N% of value"; the same rule as a margin on the price.
	if db.minMargin == nil and type(db.maxPricePct) == "number" and db.maxPricePct > 0 then
		db.minMargin = max(floor((100 / db.maxPricePct - 1) * 100 + 0.5), 0)
	end
	db.maxPricePct = nil
	-- 0.5: materials are valued at the lowest asking price, not ten units deep.
	if (db.schema or 0) < 2 then
		db.depth = 1
		db.schema = 2
	end
	-- 0.10.0: the log is on by default (it was an off-by-default trace).
	if db.schema < 3 then
		db.debug = true
		db.schema = 3
	end
	for k, v in pairs(defaults) do
		if db[k] == nil then
			db[k] = (type(v) == "table") and CopyTable1(v) or v
		end
	end
	db.ignore = db.ignore or {}
	db.trusted = db.trusted or {} -- items you confirmed can be disenchanted
	db.log = db.log or {}
	db.des = db.des or {}   -- every disenchant seen, with what it gave
	db.keep = db.keep or {} -- items never offered for disenchanting
	db.scopes = db.scopes or {}
	ns.db = db

	-- Material prices are kept per realm and faction.
	local realm = (GetRealmName and GetRealmName()) or "?"
	local faction = (UnitFactionGroup and UnitFactionGroup("player")) or "?"
	local scope = tostring(realm) .. "-" .. tostring(faction)
	ns.scope = scope
	db.scopes[scope] = db.scopes[scope] or {}
	db.scopes[scope].mats = db.scopes[scope].mats or {}
	db.scopes[scope].hot = db.scopes[scope].hot or {} -- items that keep turning up profitable
	ns.sdb = db.scopes[scope]
end

----------------------------------------------------------------------
-- Money
----------------------------------------------------------------------

function ns.Money(copper)
	if not copper then return "?" end
	local neg = copper < 0
	local c = floor(abs(copper) + 0.5)
	local g, s, k = floor(c / 10000), floor(c / 100) % 100, c % 100
	local out
	if g > 0 then
		out = string.format("%d|cffffd700g|r %02d|cffc7c7cfs|r", g, s)
	elseif s > 0 then
		out = string.format("%d|cffc7c7cfs|r %02d|cffeda55fc|r", s, k)
	else
		out = string.format("%d|cffeda55fc|r", k)
	end
	return (neg and "-" or "") .. out
end

-- "1g 20s", "45s", "5c" without colour codes.
function ns.PlainMoney(copper)
	copper = floor(abs(copper or 0) + 0.5)
	local g, s, c = floor(copper / 10000), floor(copper / 100) % 100, copper % 100
	local parts = {}
	if g > 0 then parts[#parts + 1] = g .. "g" end
	if s > 0 then parts[#parts + 1] = s .. "s" end
	if c > 0 or #parts == 0 then parts[#parts + 1] = c .. "c" end
	return table.concat(parts, " ")
end

-- "1g 20s", "45s", "150" (bare numbers are copper).
function ns.ParseMoney(str)
	if not str then return nil end
	str = (string.lower(str):gsub("%s+", ""))
	if str == "" then return nil end
	if str:match("^%d+%.?%d*$") then
		return floor(tonumber(str) + 0.5)
	end
	if (str:gsub("%d+%.?%d*[gsc]", "")) ~= "" then return nil end
	local total = 0
	for num, unit in str:gmatch("(%d+%.?%d*)([gsc])") do
		local n = tonumber(num)
		if unit == "g" then total = total + n * 10000
		elseif unit == "s" then total = total + n * 100
		else total = total + n end
	end
	return floor(total + 0.5)
end

----------------------------------------------------------------------
-- Material prices
----------------------------------------------------------------------

local function Median(list)
	local n = #list
	if n == 0 then return nil end
	local c = {}
	for i = 1, n do c[i] = list[i] end
	table.sort(c)
	if n % 2 == 1 then return c[(n + 1) / 2] end
	return (c[n / 2] + c[n / 2 + 1]) / 2
end
ns.Median = Median

-- Returns: price used, today's price, recent median, manual override.
function ns.RawMatPrice(id)
	local m = ns.sdb.mats[id]
	if not m then return nil end
	if m.manual then return m.manual, m.price, nil, m.manual end
	local cur = m.price
	local med
	if m.hist and #m.hist >= 3 then
		-- the median only changes when a sample is added: keep it
		if m.medN ~= #m.hist or m.medAt ~= m.histAt then
			m.med, m.medN, m.medAt = Median(m.hist), #m.hist, m.histAt
		end
		med = m.med
	end
	local used = cur
	if ns.db.conservative and cur and med then used = min(cur, med) end
	return used, cur, med
end

-- Price used for valuation, including essence conversion.
function ns.MatPrice(id)
	local p = ns.RawMatPrice(id)
	if ns.db.convert then
		local greater = ns.LESSER_TO_GREATER[id]
		if greater then
			local pg = ns.RawMatPrice(greater)
			if pg then p = max(p or 0, pg / 3) end
		end
		local lesser = ns.GREATER_TO_LESSER[id]
		if lesser then
			local pl = ns.RawMatPrice(lesser)
			if pl then p = max(p or 0, pl * 3) end
		end
	end
	return p
end

-- A material as you could sell it now: its lowest ask (or the price you set
-- by hand), essences converted when the other form fetches more. No median:
-- a rise shows at once. What the selling alert and the When to sell window
-- compare with the lowest asks of the day you bought (ns.Sell).
function ns.SellPrice(id)
	local function ask(i)
		local m = ns.sdb.mats[i]
		return m and (m.manual or m.price)
	end
	local p = ask(id)
	if ns.db.convert then
		local greater = ns.LESSER_TO_GREATER[id]
		local pg = greater and ask(greater)
		if pg then p = max(p or 0, pg / 3) end
		local lesser = ns.GREATER_TO_LESSER[id]
		local pl = lesser and ask(lesser)
		if pl then p = max(p or 0, pl * 3) end
	end
	return p
end

function ns.MatName(id)
	local name = C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(id)
	return name or ns.MAT_NAME[id] or ("item:" .. tostring(id))
end

-- Unit price `depth` units into a list of { price, qty } offers.
local function DepthPrice(offers, depth)
	table.sort(offers, function(a, b) return a.price < b.price end)
	local units, price = 0, nil
	for i = 1, #offers do
		local o = offers[i]
		if o.qty > 0 then
			units = units + o.qty
			price = o.price
			if units >= depth then break end
		end
	end
	return price
end
ns.DepthPrice = DepthPrice

local function StoreMatPrice(id, price)
	if not price or price <= 0 then return end
	local mats = ns.sdb.mats
	local m = mats[id] or {}
	mats[id] = m
	m.price = price
	m.t = time()
	m.checked = time()
	m.misses, m.missAt, m.missWhy, m.unlisted = nil, nil, nil, nil
	m.hist = m.hist or {}
	-- One history sample per half hour, twelve kept.
	if not m.histAt or (time() - m.histAt) >= 1800 then
		m.hist[#m.hist + 1] = price
		m.histAt = time()
		while #m.hist > 12 do table.remove(m.hist, 1) end
	end
	if ns.Sell then ns.Sell.RecordPrice(id, price) end -- prices by the hour
end
ns.StoreMatPrice = StoreMatPrice

-- A lookup that brought no price: no answer in time ("timeout"), or an
-- answer with nothing listed ("empty"). A material never priced gets one
-- short try, and that counts as looked up. One that had a price is surely
-- still listed, so a miss is more likely a lost or partial answer than an
-- empty market: it does not count as looked up (its old price stays due, so
-- nothing is bought on it) and it is asked again after MISS_PAUSE seconds.
-- Only MISS_LIMIT empty answers in a row make it "not listed now": then the
-- last price stays and counts as checked. Timeouts never do.
local MISS_PAUSE, MISS_LIMIT = 20, 3
local function MatMissed(id, why)
	local mats = ns.sdb.mats
	local m = mats[id] or {}
	mats[id] = m
	if not m.price then
		m.checked = time()
		return
	end
	m.misses = (m.misses or 0) + 1
	if why == "empty" and (m.unlisted or m.misses >= MISS_LIMIT) then
		-- not listed now (once it is, each empty answer confirms it)
		m.checked, m.unlisted = time(), true
		m.misses, m.missAt, m.missWhy = nil, nil, nil
	else
		m.missAt, m.missWhy = time(), why
	end
end

-- How a material's price was taken, in words: a short form for the value
-- breakdown (nil when it is simply the fresh lowest ask), and a long one
-- with its age for the material prices tooltip.
function ns.MatBasis(id)
	local m = ns.sdb.mats[id]
	if not (m and (m.price or m.manual)) then
		return "no price", (m and m.checked) and "not listed, no price yet" or "no price yet: open the auction house"
	end
	if m.manual then return "set by hand", "set by hand (/des price)" end
	local used, cur, med = ns.RawMatPrice(id)
	local depth = ns.db.depth or 1
	local ask = (depth <= 1) and "lowest ask" or (depth .. " units deep")
	local now = time()
	local seen = ns.Ago(now - (m.t or now)) .. " ago"
	local short, long
	if m.unlisted then
		short, long = "not listed now", "not listed now; price from " .. seen
	elseif med and cur and used < cur then
		short, long = "median", "median of recent prices (" .. ask .. " now " .. ns.Money(cur) .. "), " .. seen
	else
		short, long = nil, ask .. ", " .. seen
	end
	if m.misses and m.missAt then
		local n = m.misses
		if m.missWhy == "empty" then
			short = short or "none listed"
			long = long .. " - none listed in the last " .. ((n == 1) and "answer" or (n .. " answers")) .. ", asking again"
		else
			short = short or "no answer"
			long = long .. " - no answer to the last " .. ((n == 1) and "lookup" or (n .. " lookups")) .. ", asking again"
		end
	end
	return short, long
end

-- Drops under 1% are long shots (one Nexus Crystal in 200 blues). They are
-- left out of the value unless asked for, so the profit shown does not rest
-- on a jackpot.
function ns.Counts(drop)
	return drop.chance >= 0.01 or ns.db.longshots
end

-- "45 s", "12 min", "3 h", "2 days"
function ns.Ago(sec)
	sec = max(floor(sec or 0), 0)
	if sec < 60 then return sec .. " s" end
	if sec < 3600 then return floor(sec / 60) .. " min" end
	if sec < 86400 * 2 then return floor(sec / 3600) .. " h" end
	return floor(sec / 86400) .. " days"
end

-- Seconds since the least recently checked of these materials was looked at.
function ns.MatsAge(ids)
	local oldest, now = 0, time()
	for i = 1, #ids do
		local m = ns.sdb.mats[ids[i]]
		if not (m and m.manual) then
			local age = now - ((m and (m.checked or m.t)) or 0)
			if age > oldest then oldest = age end
		end
	end
	return oldest
end

----------------------------------------------------------------------
-- Valuation and limits
----------------------------------------------------------------------

function ns.Bracket(quality, kind, ilvl)
	local q = ns.DE[quality]
	if not q or not ilvl then return nil end
	local list = q[kind] or q.any
	if not list then return nil end
	for i = 1, #list do
		local b = list[i]
		if ilvl >= b.lo and ilvl <= b.hi then return b end
	end
	return nil
end

local QUALITY_WORD = { [2] = "Green", [3] = "Blue", [4] = "Epic" }

-- "Green armor 26-30", "Blue 56-65": a kind of item, by what it disenchants into.
function ns.KindLabel(quality, kind, ilvl)
	local b = ns.Bracket(quality, kind, ilvl)
	local q = ns.DE[quality]
	local word = QUALITY_WORD[quality] or "?"
	if not b then return word .. " " .. tostring(kind or "") .. " " .. tostring(ilvl or "") end
	local k = (q and q[kind]) and (" " .. kind) or ""
	return string.format("%s%s %d-%d", word, k, b.lo, b.hi)
end

-- The same from a kind key ("2:armor:26").
function ns.BKeyLabel(bk)
	local q, kind, lo = string.match(tostring(bk or ""), "^(%d+):(%a+):(%d+)$")
	if not q then return tostring(bk) end
	return ns.KindLabel(tonumber(q), kind, tonumber(lo))
end

-- The kind key of an item (what the purchase log and the statistics group by).
function ns.BKey(quality, kind, ilvl)
	local b = ns.Bracket(quality, kind, ilvl)
	if not b then return nil end
	local q = ns.DE[quality]
	return quality .. ":" .. ((q and q[kind]) and kind or "any") .. ":" .. b.lo
end

-- Prices of every material this kind of item can give, as used right now
-- (or as `priceFn` has them): kept with each purchase and each disenchant,
-- so profit can be worked out against the prices of the day.
function ns.MatSnapshot(quality, kind, ilvl, extra, priceFn)
	priceFn = priceFn or ns.MatPrice
	local mp = {}
	local b = ns.Bracket(quality, kind, ilvl)
	if b then
		for i = 1, #b.drops do
			local p = priceFn(b.drops[i].mat)
			if p then mp[b.drops[i].mat] = floor(p + 0.5) end
		end
	end
	if extra then
		for id in pairs(extra) do
			if mp[id] == nil then
				local p = priceFn(id)
				if p then mp[id] = floor(p + 0.5) end
			end
		end
	end
	return mp
end

-- Average number of each material one disenchant gives, long shots included
-- (what the results are compared with). `bonus` is a Salvager percentage.
function ns.ExpectedOut(quality, kind, ilvl, bonus)
	local out = {}
	local b = ns.Bracket(quality, kind, ilvl)
	if not b then return out, nil end
	for i = 1, #b.drops do
		local d = b.drops[i]
		local f = 1
		if bonus and bonus > 0 and quality == 2 and d.max > d.min then f = 1 + bonus / 100 end
		out[d.mat] = (out[d.mat] or 0) + d.chance * d.avg * f
	end
	return out, b
end

-- What a set of materials fetches at the prices in `prices` (a snapshot, or
-- today's when nil), after the AH cut.
function ns.OutValue(out, prices)
	local gross, missing = 0, false
	for id, qty in pairs(out or {}) do
		local p = prices and prices[id]
		if p == nil then p = ns.MatPrice(id) end
		if p then gross = gross + qty * p else missing = true end
	end
	return floor(gross * (1 - ns.db.cut / 100)), missing
end

-- "2 Illusion Dust, 1 Greater Eternal Essence"
function ns.OutText(out, short)
	local ids = {}
	for id in pairs(out or {}) do ids[#ids + 1] = id end
	table.sort(ids, function(a, b) return (out[a] or 0) > (out[b] or 0) or ((out[a] or 0) == (out[b] or 0) and a < b) end)
	local parts = {}
	for i = 1, #ids do
		local name = ns.MatName(ids[i])
		if short then name = name:gsub("Essence", "Ess."):gsub("Greater ", "Gr. "):gsub("Lesser ", "L. ") end
		parts[#parts + 1] = out[ids[i]] .. " " .. name
	end
	return (#parts > 0) and table.concat(parts, ", ") or "nothing"
end

-- What an Arcane Salvager adds to a green item's dust and essence: a stack
-- can come one larger than the table's largest (Soul Dust 1-2 becomes 1-3),
-- never two larger, which counts as `extra` units more on average for each
-- stack (0.5 would be every size as often: a third more on a 1-2 stack, a
-- tenth on 4-6). Every shard comes alone, from greens and blues alike: blue
-- and epic items gain nothing. How much more is measured, armor and weapons
-- apart: from the player's own disenchants at one once there are
-- SALVAGER_ENOUGH green items of that kind, before that from the author's.
ns.SALVAGER_DEFAULT = {
	-- the author's disenchants at one, December 2026: 626 green armor came
	-- 21% over the table (0.43 a stack, give or take 0.05); 49 green weapons
	-- only 9% (0.14, give or take 0.15: 32 of them one kind of wand), their
	-- essence mostly single
	armor = 0.43,
	weapon = 0.14,
}
ns.SALVAGER_ENOUGH = 100

-- The player's disenchants of green items at a Salvager, by kind: how many,
-- the dust and essence that came (got), what the table expects (exp), and
-- how many stacks of it the table expects (stacks: what `extra` adds to).
-- Kept until a disenchant is recorded.
local salvCache
function ns.SalvagerMeasured()
	local des = (ns.db and ns.db.des) or {}
	local last = des[#des]
	local len, lastT = #des, last and last.t
	if salvCache and salvCache.len == len and salvCache.lastT == lastT then return salvCache end
	local m = { len = len, lastT = lastT }
	for kind in pairs(ns.SALVAGER_DEFAULT) do m[kind] = { n = 0, got = 0, exp = 0, stacks = 0 } end
	for i = 1, #des do
		local d = des[i]
		local k = d.salv and d.q == 2 and m[d.kind]
		local b = k and ns.Bracket(2, d.kind, d.ilvl)
		if b then
			local got, exp, stacks = 0, 0, 0
			for j = 1, #b.drops do
				local dr = b.drops[j]
				if dr.max > dr.min then
					got = got + ((d.out or {})[dr.mat] or 0)
					exp = exp + dr.chance * dr.avg
					stacks = stacks + dr.chance
				end
			end
			if exp > 0 then
				k.n, k.got, k.exp, k.stacks = k.n + 1, k.got + got, k.exp + exp, k.stacks + stacks
			end
		end
	end
	salvCache = m
	return m
end

function ns.SalvagerInvalidate() salvCache = nil end

-- Units more per stack for a kind of green item at a Salvager, and whose
-- figure it is: "yours" (with how many disenchants) or "default".
function ns.SalvagerExtra(kind)
	if not ns.SALVAGER_DEFAULT[kind] then kind = "armor" end
	local k = ns.SalvagerMeasured()[kind]
	if k.n >= ns.SALVAGER_ENOUGH and k.stacks > 0 then
		-- never less than nothing, never more than one larger every time
		return max(0, min(1, (k.got - k.exp) / k.stacks)), "yours", k.n
	end
	return ns.SALVAGER_DEFAULT[kind], "default", k.n
end

-- The figures counted now, as a sentence for chat and tooltips.
function ns.SalvagerNow()
	local parts = {}
	for _, kind in ipairs({ "armor", "weapon" }) do
		local x, whose, n = ns.SalvagerExtra(kind)
		parts[#parts + 1] = string.format("%s +%.2f a stack (%s)", (kind == "armor") and "armor" or "weapons", x,
			(whose == "yours") and string.format("yours, from %d disenchants", n)
			or string.format("the author's: %d of yours so far, yours from %d", n, ns.SALVAGER_ENOUGH))
	end
	return "Counted now: " .. table.concat(parts, ", ") .. "."
end

-- What an Arcane Salvager adds to a drop, as a factor on its average. `at`:
-- count it whatever the setting says.
function ns.SalvagerFactor(quality, drop, at, kind)
	if not (at or ns.db.salvager) or quality ~= 2 or drop.max <= drop.min then return 1 end
	return (drop.avg + (ns.SalvagerExtra(kind))) / drop.avg
end

-- Returns: net value (after the AH cut), gross value, bracket, missing-price flag.
-- `how`: true leaves the Arcane Salvager out, "salvager" counts it, nil
-- follows the setting.
function ns.Value(quality, kind, ilvl, how)
	local b = ns.Bracket(quality, kind, ilvl)
	if not b then return nil end
	local gross, missing = 0, false
	for i = 1, #b.drops do
		local d = b.drops[i]
		if ns.Counts(d) then
			local p = ns.MatPrice(d.mat)
			if p then
				local f = (how == true) and 1 or ns.SalvagerFactor(quality, d, how == "salvager", kind)
				gross = gross + d.chance * d.avg * p * f
			else
				missing = true -- unknown price counts as zero
			end
		end
	end
	local net = gross * (1 - ns.db.cut / 100)
	return floor(net), floor(gross), b, missing
end

-- The one number every purchase is checked against.
function ns.MaxPrice(value)
	if not value or value <= 0 then return 0 end
	local db = ns.db
	local m = floor(value / (1 + (db.minMargin or 0) / 100))
	m = min(m, value - db.minProfit)
	if db.maxItemPrice and db.maxItemPrice > 0 then m = min(m, db.maxItemPrice) end
	return max(m, 0)
end

-- Why `price` is not bought for this row: a short code for the Status
-- column and a sentence for the status line and tooltip. nil when it passes.
function ns.WhyNot(row, price)
	local db, value = ns.db, row.value or 0
	price = price or row.shownPrice or 0
	if price <= (row.maxPrice or 0) then return nil end
	local profit = value - price
	if profit < 0 then
		return "loss", string.format("it costs %s and is worth only %s", ns.Money(price), ns.Money(value))
	end
	local margin = profit / max(price, 1) * 100
	if price > floor(value / (1 + (db.minMargin or 0) / 100)) then
		return "margin", string.format("it costs %s for an expected %s: a %.1f%% margin, and you ask for %d%%",
			ns.Money(price), ns.Money(value), margin, db.minMargin or 0)
	end
	if profit < (db.minProfit or 0) then
		return "profit", string.format("the expected profit of %s is under your minimum of %s", ns.Money(profit), ns.Money(db.minProfit))
	end
	return "cap", string.format("it costs %s, over your price cap of %s", ns.Money(price), ns.Money(db.maxItemPrice or 0))
end

function ns.Reprice(row)
	local value, gross, bracket, missing = ns.Value(row.quality, row.kind, row.ilvl)
	row.value, row.gross, row.bracket, row.missing = value, gross, bracket, missing
	row.maxPrice = ns.MaxPrice(value)
	-- without and with the Arcane Salvager, whatever the setting: the list
	-- shows both (Profit, Salvager)
	row.plainValue = ns.Value(row.quality, row.kind, row.ilvl, true)
	row.salvValue = ns.Value(row.quality, row.kind, row.ilvl, "salvager")
	row.plainMax = ns.db.salvager and ns.MaxPrice(row.plainValue) or nil
	-- Items that disenchant into the same things are the same "kind": their
	-- prices can be compared with each other.
	if bracket then
		local q = ns.DE[row.quality]
		row.bkey = row.quality .. ":" .. ((q and q[row.kind]) and row.kind or "any") .. ":" .. bracket.lo
	end
end

-- True when `price` passes your limits only because the Arcane Salvager is
-- counted: without it this purchase would not be made.
function ns.NeedsSalvager(row, price)
	price = price or row.shownPrice or 0
	return ns.db.salvager and row.plainMax ~= nil and price <= (row.maxPrice or 0) and price > row.plainMax
end

-- Whether buying may stop to ask (price jump, unusually plentiful item).
-- By default it only does so while no minimum margin or profit is set: once
-- you have set one, anything that meets it is simply buyable.
function ns.Confirming()
	local mode = ns.db.confirm or "auto"
	if mode == "always" then return true end
	if mode == "never" then return false end
	return (ns.db.minMargin or 0) <= 0 and (ns.db.minProfit or 0) <= 0
end

function ns.IsJump(price, ref)
	if not ns.Confirming() then return false end
	local pct = ns.db.jumpPct or 0
	if pct <= 0 or not ref or ref <= 0 then return false end
	return price > ref * (1 + pct / 100)
end

-- Highest price any item of this quality could pass at, used to stop
-- paging through browse results early.
local function QualityCeiling(quality)
	local q = ns.DE[quality]
	if not q then return 0 end
	local best = 0
	for kind, list in pairs(q) do
		for i = 1, #list do
			local v = ns.Value(quality, kind, list[i].lo)
			-- With near misses listed, read up to the full value, not just the limit.
			best = max(best, ns.db.near and (v or 0) or ns.MaxPrice(v))
		end
	end
	return best
end
ns.QualityCeiling = QualityCeiling

----------------------------------------------------------------------
-- Request pump: one auction house query in flight at a time
----------------------------------------------------------------------

local Q = { list = {}, active = nil }
ns.Q = Q

local function Now() return GetTime() end

-- How long to wait for an answer. Real answers come in 0.07-0.85 s (median
-- 0.13 s over 644 in one session); one not there after a couple of seconds
-- did not come at all, and waiting longer only held up the buyer. An answer
-- that does come late is still taken (Q.late).
local MAT_WAIT, SEARCH_WAIT, BID_WAIT = 2, 3, 3

-- The client now and then ignores a query outright: no event, no answer.
-- Asked again 2 s later, a material is always answered - but a material
-- asked straight after that second try's answer was ignored 81% of the time
-- (6% otherwise), so one miss became a chain of them. After a second try's
-- answer the next material lookup waits RETRY_GAP; other queries do not
-- (they went through after a second try every time).
local RETRY_GAP = 2

-- What the client did after one of our messages went out: its throttle
-- events (queued, sent, answered, dropped, ready) and answers that were not
-- the one awaited, each with the seconds since. Logged with an answer that
-- never came, so the log can tell why.
local TRACE_MAX = 12
local function TraceStart(owner)
	owner.trace, owner.t0 = {}, Now()
end
local function TraceAdd(owner, what)
	local tr = owner and owner.trace
	if not tr or #tr >= TRACE_MAX then return end
	tr[#tr + 1] = string.format("%s %.2f", what, Now() - (owner.t0 or Now()))
end
local function TraceText(owner)
	local tr = owner and owner.trace
	if not tr or #tr == 0 then return "no event" end
	return table.concat(tr, ", ")
end
ns.TraceText = TraceText

-- How fast the auction house answers here: a running average per kind of
-- query, timeouts, and how long the last full scan and quick check took.
ns.timing = { kinds = {}, timeouts = 0, answered = 0 }

local function NoteAnswer(kind, secs)
	local t = ns.timing
	t.answered = t.answered + 1
	local k = t.kinds[kind]
	if not k then
		k = { n = 0, avg = secs }
		t.kinds[kind] = k
	end
	k.n = k.n + 1
	k.avg = k.avg + (secs - k.avg) * ((k.n < 10) and (1 / k.n) or 0.1)
	t.avg = t.avg and (t.avg + (secs - t.avg) * 0.1) or secs
end

function Q.Push(req, front)
	if front then
		table.insert(Q.list, 1, req)
	else
		Q.list[#Q.list + 1] = req
	end
end

function Q.Clear(kind)
	if not kind then
		Q.list = {}
		return
	end
	local keep = {}
	for i = 1, #Q.list do
		if Q.list[i].kind ~= kind then keep[#keep + 1] = Q.list[i] end
	end
	Q.list = keep
end

-- Drop queued scan work, keep the buyer's own checks.
function Q.ClearScan()
	local keep = {}
	for i = 1, #Q.list do
		if Q.list[i].kind == "search" or Q.list[i].urgent then keep[#keep + 1] = Q.list[i] end
	end
	Q.list = keep
end

function Q.Pump()
	if not ns.ahOpen then return end
	-- Nothing goes out while the window is closed.
	if ns.UI and ns.UI.IsShown and not ns.UI.IsShown() then return end
	local r = Q.active
	if r then
		if Now() - r.sentAt <= (r.timeout or 8) then return end
		Q.active = nil
		ns.timing.timeouts = ns.timing.timeouts + 1
		Debug("timeout: %s %s, no answer in %.1f s (try %d of %d); the client: %s", tostring(r.kind), tostring(r.label or ""),
			Now() - r.sentAt, r.tries or 0, r.maxTries or 1, TraceText(r))
		Q.NoteLate(r)
		if (r.tries or 0) < (r.maxTries or 1) then
			Q.Push(r, true)
		elseif r.onFail then
			r.onFail("timeout")
		end
		if Q.active then return end
	end
	-- The buyer's own live check always goes first. Scan work goes out only
	-- while the buyer is not about to buy, so a purchase follows the check of
	-- its own item with nothing in between.
	local index
	for i = 1, #Q.list do
		if Q.list[i].kind == "search" then
			index = i
			break
		end
	end
	-- While you (or another addon) use the auction house, only that check
	-- may go out: anything else would overwrite what you are looking at.
	if not index and ns.Paused() then return end
	-- Re-pricing materials comes next: it may go out while an item is armed
	-- (the values depend on it), but not in the middle of a purchase.
	if not index then
		local st = ns.B and ns.B.state
		if st ~= "BUYING" and st ~= "SEARCHING" then
			for i = 1, #Q.list do
				if Q.list[i].urgent then
					index = i
					break
				end
			end
		end
	end
	if not index and Q.list[1] and not (ns.B and ns.B.Holds and ns.B.Holds()) then index = 1 end
	if not index then return end
	-- a material lookup right after a second try's answer waits (RETRY_GAP)
	if Q.list[index].kind == "mat" and Q.gapUntil then
		if Now() < Q.gapUntil then
			Q.gapHeld = true
			return
		end
	end
	if not C_AuctionHouse.IsThrottledMessageSystemReady() then return end
	r = table.remove(Q.list, index)
	r.tries = (r.tries or 0) + 1
	r.sentAt = Now()
	TraceStart(r)
	Q.active = r
	-- answers are logged with what they brought; only retries are worth a line here
	if r.tries > 1 then Debug("again: %s %s (try %d)", tostring(r.kind), tostring(r.label or ""), r.tries) end
	if r.kind == "mat" and Q.gapUntil then
		if Q.gapHeld then
			Debug("spacing: mat %s sent %.1f s after the answer to a second try", tostring(r.label or ""), Now() - Q.gapFrom)
		end
		Q.gapUntil, Q.gapHeld = nil, false
	end
	Q.sending = true -- so the query hooks know this one is ours
	local ok, err = pcall(r.send)
	Q.sending = false
	if not ok then
		Debug("send failed: %s", tostring(err))
		if Q.active == r then Q.active = nil end
		if r.onFail then r.onFail(err) end
	end
end

-- Material lookups and item checks given up on, for a while: an answer that
-- comes late is still an answer (a material's price is taken from it), and
-- the log says so. Browse pages and quick checks carry nothing to tell their
-- answers apart, so they are not kept.
Q.late = {}
local LATE_KEEP = 30

function Q.NoteLate(r)
	if r.kind ~= "mat" and r.kind ~= "search" then return end
	local first = r.sentAt
	for i = #Q.late, 1, -1 do
		local l = Q.late[i]
		if l.r == r then first = min(first, l.sentAt) end -- an earlier try of the same
		if l.r == r or Now() - l.at > LATE_KEEP then table.remove(Q.late, i) end
	end
	Q.late[#Q.late + 1] = { r = r, at = Now(), sentAt = first, wait = r.timeout or 8 }
	while #Q.late > 8 do table.remove(Q.late, 1) end
end

-- An answer taken settles the request and any earlier one it would also
-- have answered: a later results event for that item is not theirs.
local function ForgetLate(r, event, ...)
	for i = #Q.late, 1, -1 do
		local l = Q.late[i]
		if l.r == r or l.r.match(event, ...) then table.remove(Q.late, i) end
	end
end

-- An answer event in words, for the trace of what else came meanwhile.
local function AnswerWord(event, a1)
	if event == "COMMODITY_SEARCH_RESULTS_UPDATED" then return "answer for item " .. tostring(a1) end
	if event == "ITEM_SEARCH_RESULTS_UPDATED" then
		return "answer for item " .. tostring(type(a1) == "table" and a1.itemID or a1)
	end
	if event == "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED" or event == "AUCTION_HOUSE_BROWSE_RESULTS_ADDED" then
		return "browse answer"
	end
	if event == "AUCTION_HOUSE_BROWSE_FAILURE" then return "browse failure" end
	return nil
end

function Q.OnEvent(event, ...)
	local r = Q.active
	if r and r.match(event, ...) then
		Q.active = nil
		ForgetLate(r, event, ...)
		if r.kind == "mat" and (r.tries or 1) > 1 then
			Q.gapFrom, Q.gapUntil, Q.gapHeld = Now(), Now() + RETRY_GAP, false
		end
		local secs = Now() - (r.sentAt or Now())
		NoteAnswer(r.kind, secs)
		Q.lastSecs = secs
		r.onDone(event, ...)
		Q.Pump()
		return true
	end
	for i = #Q.late, 1, -1 do
		local l = Q.late[i]
		if Now() - l.at > LATE_KEEP then
			table.remove(Q.late, i)
		elseif l.r.match(event, ...) then
			table.remove(Q.late, i)
			Q.lastSecs = Now() - l.sentAt
			Debug("late answer: %s %s, %.1f s after it was first asked (given up after %.1f s)",
				tostring(l.r.kind), tostring(l.r.label or ""), Q.lastSecs, l.wait)
			if l.r.onLate then l.r.onLate(event, ...) end
			return true
		end
	end
	local word = AnswerWord(event, ...)
	if word and ns.ClientNote then ns.ClientNote(word) end
	return false
end

-- Another query replaced ours before the server saw it: send it again.
function Q.OnDropped()
	local r = Q.active
	if r then
		Q.active = nil
		r.tries = max((r.tries or 1) - 1, 0)
		Q.Push(r, true)
	end
end

----------------------------------------------------------------------
-- Scanning
----------------------------------------------------------------------

local S = {
	rows = {}, byKey = {}, pending = {}, pendingTries = {}, ceiling = {},
	scanning = false, scanId = 0, lastScan = -100,
	session = { count = 0, spent = 0, value = 0 },
	-- What you paid, accepted or skipped per item, kept across rescans for
	-- an hour so that a rescan cannot quietly undo a price-jump stop.
	memory = {},
	-- The last price paid for each kind of item (same disenchant results),
	-- for an hour: what a price is compared with to show that it went up.
	paid = {},
	-- Where a live check found the browse price was not buyable (your own
	-- listing, say): what it found instead, for as long as the browse still
	-- shows that same price.
	live = {},
}
ns.S = S

local PAID_SECONDS = 3600

function ns.LastPaid(bkey)
	local p = bkey and S.paid[bkey]
	if p and (time() - p.t) <= PAID_SECONDS then return p.price end
	return nil
end

-- Purchases from the last hour are remembered across a reload.
function ns.SeedPaid()
	local log = ns.db.log
	for i = 1, #log do
		local e = log[i]
		if e.bk and e.t and (time() - e.t) <= PAID_SECONDS and (e.sc == nil or e.sc == ns.scope) then
			S.paid[e.bk] = { price = e.price, t = e.t }
		end
	end
end

ns.GRADE_COLOR = { up1 = "fffff080", up2 = "ffff9020", up3 = "ffff4040", down = "ff40ff40" }

-- How a price compares with the last one paid for the same kind of item:
-- the difference in copper, in percent, and a grade for colouring
-- (under 1% pale, 1-5% orange, 5% and more red; cheaper is green).
function ns.ChangeGrade(price, last)
	if not last or last <= 0 or not price then return nil end
	local delta = price - last
	if delta == 0 then return 0, 0, nil end
	local pct = delta / last * 100
	local grade = (delta < 0) and "down" or (pct >= 5 and "up3") or (pct >= 1 and "up2") or "up1"
	return delta, pct, grade
end

function ns.PriceChange(row, price)
	return ns.ChangeGrade(price or row.shownPrice, ns.LastPaid(row.bkey))
end

function ns.ChangeText(delta, pct, grade, long)
	if not delta or delta == 0 or not grade then return "" end
	local sign = (delta > 0) and "+" or "-"
	local text
	if long then
		text = string.format("%s %s (%s%.1f%%) on your last buy of this kind", (delta > 0) and "up" or "down", ns.PlainMoney(abs(delta)), sign, abs(pct or 0))
	else
		text = sign .. ns.PlainMoney(abs(delta))
	end
	return "|c" .. ns.GRADE_COLOR[grade] .. text .. "|r"
end

local MEMORY_SECONDS = 3600

local B = { state = "IDLE", bids = {} }
ns.B = B

function ns.Refresh()
	ns.dirty = true
end

-- A short line under the status text, for "why did nothing happen".
function ns.Notice(text, seconds)
	ns.notice = text
	ns.noticeUntil = text and (GetTime() + (seconds or 4)) or nil
	ns.Refresh()
end

function ns.NoticeText()
	if ns.notice and ns.noticeUntil and GetTime() < ns.noticeUntil then return ns.notice end
	return nil
end

-- Rows the window should draw. Scans write into the list as they go.
function ns.RowsShown()
	return S.rows
end

local LIVE_SECONDS = 600

-- The price to go by for an item the browse shows at `price`: that price,
-- or what a live check found buyable when it last looked at this same
-- browse price (false: nothing buyable at all).
local function Effective(ks, price)
	local l = S.live[ks]
	if not l then return price end
	if l.browse ~= price or (GetTime() - l.t) > LIVE_SECONDS then
		S.live[ks] = nil
		return price
	end
	return l.cheap
end
ns.Effective = Effective

local function KeyString(key)
	return string.format("%d:%d:%d", key.itemID, key.itemLevel or 0, key.itemSuffix or 0)
end
ns.KeyString = KeyString

local function Memory(ks, create)
	local m = S.memory[ks]
	if m and (GetTime() - m.t) > MEMORY_SECONDS then
		m = nil
		S.memory[ks] = nil
	end
	if not m and create then
		m = { t = GetTime() }
		S.memory[ks] = m
	end
	return m
end

local function SameKey(a, b)
	return type(a) == "table" and type(b) == "table"
		and a.itemID == b.itemID
		and (a.itemLevel or 0) == (b.itemLevel or 0)
		and (a.itemSuffix or 0) == (b.itemSuffix or 0)
end

local function EnumValue(group, name, fallback)
	local e = Enum and Enum[group]
	local v = e and e[name]
	if v == nil then return fallback end
	return v
end

local function BrowseSorts()
	return {
		{ sortOrder = EnumValue("AuctionHouseSortOrder", "Price", 0), reverseSort = false },
		{ sortOrder = EnumValue("AuctionHouseSortOrder", "Name", 1), reverseSort = false },
	}
end

local function ItemSorts()
	return {
		{ sortOrder = EnumValue("AuctionHouseSortOrder", "Buyout", 4), reverseSort = false },
		{ sortOrder = EnumValue("AuctionHouseSortOrder", "Bid", 3), reverseSort = false },
	}
end

local QUALITY_FILTER = { [2] = "UncommonQuality", [3] = "RareQuality", [4] = "EpicQuality" }
local QUALITY_FILTER_FALLBACK = { [2] = 8, [3] = 9, [4] = 10 }

local function InstantInfo(id)
	if C_Item and C_Item.GetItemInfoInstant then return C_Item.GetItemInfoInstant(id) end
	if GetItemInfoInstant then return GetItemInfoInstant(id) end
end

local function BaseItemLevel(id)
	local level
	if C_Item and C_Item.GetItemInfo then
		level = select(4, C_Item.GetItemInfo(id))
	elseif GetItemInfo then
		level = select(4, GetItemInfo(id))
	end
	return level
end

function ns.RowName(row)
	if not row then return "?" end
	if row.link then
		local n = row.link:match("%[(.-)%]")
		if n and n ~= "" then return n end
	end
	if row.name then return row.name end
	local info = C_AuctionHouse.GetItemKeyInfo and C_AuctionHouse.GetItemKeyInfo(row.key)
	local n = info and info.itemName
	if not n or n == "" then
		n = C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(row.id)
	end
	if n and n ~= "" then
		row.name = n
		return n
	end
	return "item:" .. tostring(row.id)
end

-- Columns the list can be sorted by (click a header), and the row field behind each.
local SORT_FIELD = {
	name = "sortName", ilvl = "ilvl", price = "shownPrice", value = "value",
	profit = "profit", salv = "salvProfit", pct = "margin", change = "change", status = "status",
}
ns.SORT_DEFAULT_ASC = { name = true, ilvl = true, price = true, status = true }

function ns.SortRows(list)
	list = list or S.rows
	local key = ns.db.sort
	if key == "roi" then key = "pct" end
	if not SORT_FIELD[key] then key = "profit" end
	local field, asc = SORT_FIELD[key], ns.db.sortAsc and true or false
	local blank = (field == "sortName" or field == "status") and "" or 0
	S.sortField, S.sortBlank = field, blank
	for i = 1, #list do
		local r = list[i]
		local profit = (r.value or 0) - (r.shownPrice or 0)
		r.profit = profit
		r.salvProfit = (r.salvValue or r.value or 0) - (r.shownPrice or 0)
		r.margin = profit / max(r.shownPrice or 1, 1) * 100
		r.change = (ns.PriceChange(r)) or 0
		if field == "sortName" then r.sortName = string.lower(ns.RowName(r)) end
	end
	table.sort(list, function(a, b)
		if a.alive ~= b.alive then return a.alive end -- what can be bought stays on top
		local x, y = a[field] or blank, b[field] or blank
		if x ~= y then
			if asc then return x < y end
			return x > y
		end
		return a.ks < b.ks
	end)
	S.needSort = false
end

-- An item's name by id, for items that may not be on the list.
function ns.ItemName(id)
	local n = C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(id)
	if n and n ~= "" then return n end
	if C_Item and C_Item.RequestLoadItemDataByID then pcall(C_Item.RequestLoadItemDataByID, id) end
	return "item " .. tostring(id)
end

-- Never offer this item again, and take it off the list now. Kept with its
-- name and the date, for the window that undoes it (UI.ShowIgnored).
function ns.IgnoreItem(id, name)
	name = name or ns.ItemName(id)
	-- A name the client did not know yet is looked up again when listed.
	local known = name ~= ("item " .. tostring(id))
	ns.db.ignore[id] = { name = known and name or nil, at = time() }
	Debug("ignore: %s (%d), permanently", name, id)
	local current = false
	for i = 1, #S.rows do
		local r = S.rows[i]
		if r.id == id then
			r.alive, r.near, r.status = false, false, "over"
			if r == B.row then current = true end
		end
	end
	if current and B.state ~= "BUYING" then
		Q.Clear("search")
		B.Advance()
	else
		ns.Prune()
	end
	ns.Refresh()
end

-- The list holds only what can be bought and, greyed, what is close to it.
-- Bought, sold and skipped rows simply go away.
function ns.Prune()
	local keep = {}
	for i = 1, #S.rows do
		local r = S.rows[i]
		if r.alive or (r.near and ns.db.near) or r == B.row or r.status == "jump" then
			keep[#keep + 1] = r
		else
			S.byKey[r.ks] = nil
			-- Bought from or checked live after the running scan began: what
			-- the scan read about this item is older, so it must not bring
			-- the row back.
			if S.scanning and S.used and max(r.verifiedAt or 0, r.boughtAt or 0) >= (S.lastScan or 0) then
				S.used[r.ks] = true
			end
		end
	end
	if #keep ~= #S.rows then
		S.rows = keep
		ns.Refresh()
	end
end

-- Whether the buyer is in the middle of something with a row.
local function BuyerBusy()
	local st = B.state
	return st ~= "DONE" and st ~= "IDLE"
end

-- A new cheapest price for a listed row, from a quick check or a scan page.
-- `price` is what can really be bought (nil or 0: nothing listed any more).
local function ApplyPrice(row, listPrice, price, total)
	ns.Reprice(row)
	row.listings = nil -- whatever is bought next is checked live first
	row.fail = 0
	if not price or price <= 0 then
		row.alive, row.near = false, false
		row.status = (row.bought > 0) and "done" or "gone"
		return
	end
	local mem = Memory(row.ks)
	row.available = total or row.available or 0
	row.listPrice, row.shownPrice = listPrice, price
	row.refPrice = (mem and mem.ref) and min(price, mem.ref) or price
	row.skipAt = mem and mem.skipAt or nil
	if row.skipAt and price >= row.skipAt then
		row.alive, row.near, row.status = false, false, "skipped"
	elseif price <= row.maxPrice then
		row.alive, row.near, row.status = true, false, "new"
	else
		row.alive = false
		row.near = (ns.db.near and row.value ~= nil and price <= row.value) and true or false
		row.status = "over"
	end
end
ns.ApplyPrice = ApplyPrice

----------------------------------------------------------------------
-- Skipping and ignoring from a row's menu, and undoing either
----------------------------------------------------------------------

-- Skip any row: the one being bought as its Skip button does; another one
-- stays off the list for an hour, unless it gets cheaper than now.
function ns.SkipRow(row)
	if not row then return end
	if row == B.row then return B.Skip() end
	local price = row.shownPrice
	Debug("skip: %s at %s (from the list)", ns.RowName(row), tostring(price))
	row.alive, row.near, row.status = false, false, "skipped"
	if price then
		local mem = Memory(row.ks, true)
		mem.skipAt, mem.t, mem.row, mem.visit = price, Now(), row, ns.visitAt
		row.skipAt = price
	end
	if B.picked == row then B.picked = nil end
	ns.Prune()
	S.needSort = true
	ns.Refresh()
end

-- Something came back: the buyer may take it up if it had nothing to do.
local function Reconsider()
	S.needSort = true
	local shown = not (ns.UI and ns.UI.IsShown) or ns.UI.IsShown()
	if ns.ahOpen and shown and B.state == "DONE" and not S.scanning then B.Advance() end
	ns.Refresh()
end

-- Undo a skip. Skipped during this visit, the row comes back at once at its
-- last price (checked live before any purchase, as always); otherwise it
-- comes back with the next scan. Returns the row when it is back.
function ns.Unskip(ks)
	local mem = S.memory[ks]
	local row = S.byKey[ks]
	if not row and mem and mem.row and mem.visit == ns.visitAt then row = mem.row end
	if mem then mem.skipAt, mem.row, mem.visit = nil, nil, nil end
	Debug("unskip: %s", row and ns.RowName(row) or ks)
	if not (row and ns.ahOpen) then return nil end
	row.skipAt = nil
	if not S.byKey[ks] then
		S.byKey[ks] = row
		S.rows[#S.rows + 1] = row
	end
	if row.shownPrice then ApplyPrice(row, row.listPrice or row.shownPrice, row.shownPrice, row.available) end
	ns.Prune() -- over your limits and not shown greyed: off the list again
	Reconsider()
	return row
end

-- An ignored item's name: kept with it, looked up (and then kept) for older
-- entries and ones ignored before the client knew the name.
local function IgnoredName(id, e)
	if type(e) == "table" and e.name then return e.name end
	local n = ns.ItemName(id)
	if type(e) == "table" and n ~= ("item " .. tostring(id)) then e.name = n end
	return n
end

-- Undo an ignore. Rows of it still listed are valued again at once; the
-- rest come back with the next scan. Returns its name, or nil if it was
-- not ignored.
function ns.Unignore(id)
	local e = ns.db.ignore[id]
	if not e then return nil end
	local name = IgnoredName(id, e)
	ns.db.ignore[id] = nil
	Debug("unignore: %s (%d)", name, id)
	for i = 1, #S.rows do
		local r = S.rows[i]
		if r.id == id and not r.alive and r.shownPrice then
			ApplyPrice(r, r.listPrice or r.shownPrice, r.shownPrice, r.available)
		end
	end
	Reconsider()
	return name
end

-- What is skipped right now, newest first: { ks, id, name, price, left (s) }.
-- A skipped item that got cheaper since is back on the list: not in here.
function ns.SkippedList()
	local list, now = {}, Now()
	for ks, m in pairs(S.memory) do
		local left = MEMORY_SECONDS - (now - (m.t or 0))
		local row = S.byKey[ks] or m.row
		if m.skipAt and left > 0 and not (row and row.alive) then
			local id = tonumber(ks:match("^(%d+)"))
			list[#list + 1] = { ks = ks, id = id, name = row and ns.RowName(row) or ns.ItemName(id),
				price = m.skipAt, left = left, t = m.t or 0 }
		end
	end
	table.sort(list, function(a, b)
		if a.t ~= b.t then return a.t > b.t end
		return a.ks < b.ks
	end)
	return list
end

-- What is ignored for good, newest first: { id, name, at (or nil) }.
function ns.IgnoredList()
	local list = {}
	for id, e in pairs(ns.db.ignore) do
		if e then
			list[#list + 1] = { id = id, name = IgnoredName(id, e), at = type(e) == "table" and e.at or nil }
		end
	end
	table.sort(list, function(a, b)
		if (a.at or 0) ~= (b.at or 0) then return (a.at or 0) > (b.at or 0) end
		return a.name < b.name
	end)
	return list
end

-- The row being bought is never changed under the buyer: if the price seen
-- differs from the listing it is about to buy (cheaper, or that listing was
-- sold), it is read again live.
local function NoteBusyPrice(row, price)
	if B.state == "ARMED" and B.listing and not B.listing.override and price ~= B.listing.price then
		S.recheck = row
	end
end

-- One result of a scan page. `since` is when that browse was sent: the
-- buyer's own live facts newer than that win over the page.
local function AddCandidate(result, quality, since)
	local key = result and result.itemKey
	if not key or not key.itemID then return end
	local id = key.itemID
	local ks = KeyString(key)
	if S.seen then S.seen[ks] = true end
	if ns.db.ignore[id] or ns.NO_DISENCHANT[id] then return end
	local listPrice = result.minPrice
	if not listPrice or listPrice <= 0 then return end

	-- Already listed: it takes the new price straight away.
	local old = S.byKey[ks]
	if old then
		if since and max(old.verifiedAt or 0, old.boughtAt or 0) >= since then return end
		local price = Effective(ks, listPrice)
		if BuyerBusy() and B.row == old then
			NoteBusyPrice(old, price)
			return
		end
		ApplyPrice(old, listPrice, price, result.totalQuantity)
		S.needSort = true
		ns.Refresh()
		return
	end
	-- Bought out or dropped by the buyer after this browse was sent: the
	-- page is older than what the buyer knows.
	if S.used and S.used[ks] then return end

	local _, _, _, equipLoc, icon, classID = InstantInfo(id)
	if classID ~= 2 and classID ~= 4 then return end
	if ns.SKIP_EQUIPLOC[equipLoc or ""] then return end

	-- Trust the item's real quality over the filter the query was sent with.
	local real = C_Item and C_Item.GetItemQualityByID and C_Item.GetItemQualityByID(id)
	quality = real or quality
	if not ns.db.qualities[quality] or not ns.DE[quality] then return end

	local price = Effective(ks, listPrice)
	if not price then return end -- a live check found nothing you can buy
	-- Dearer than anything of any enabled quality could be worth: skip before
	-- asking the client to load data for it.
	if not S.maxCeiling then
		local cap = 0
		for q = 2, 4 do
			if ns.db.qualities[q] then cap = max(cap, QualityCeiling(q)) end
		end
		S.maxCeiling = cap
	end
	if price > S.maxCeiling then return end

	local ilvl = (key.itemLevel and key.itemLevel > 0) and key.itemLevel or BaseItemLevel(id)
	if not ilvl or ilvl <= 0 then
		-- Item data not cached yet: ask for it and come back on the event.
		local tries = (S.pendingTries[id] or 0) + 1
		S.pendingTries[id] = tries
		if tries <= 3 then
			S.pending[id] = S.pending[id] or {}
			table.insert(S.pending[id], { result = result, quality = quality, since = since })
			if C_Item and C_Item.RequestLoadItemDataByID then C_Item.RequestLoadItemDataByID(id) end
		end
		return
	end

	local row = {
		key = key, ks = ks, id = id, icon = icon,
		quality = quality, kind = (classID == 2) and "weapon" or "armor", ilvl = ilvl,
		listPrice = listPrice, -- cheapest price the browse result claimed
		shownPrice = price,  -- price currently shown in the list
		refPrice = price,    -- what a jump is measured against
		available = result.totalQuantity or 0,
		status = "new", alive = true, bought = 0, fail = 0,
	}
	ns.Reprice(row)
	local mem = Memory(ks)
	if mem and mem.skipAt and price >= mem.skipAt then
		-- Still skipped: off the list, kept aside at this price for an undo
		-- (ns.Unskip).
		row.skipAt, row.alive, row.near, row.status = mem.skipAt, false, false, "skipped"
		mem.row, mem.visit = row, ns.visitAt
		return
	end
	if price > row.maxPrice then
		-- Worth more than it costs, but not by enough for your limits: shown
		-- greyed so the list can be compared with other addons, never bought.
		if not (ns.db.near and row.value and price <= row.value) then return end
		row.alive, row.status, row.near = false, "over", true
	end
	if mem then
		if mem.ref then row.refPrice = min(price, mem.ref) end
		row.skipAt = mem.skipAt
	end
	S.byKey[ks] = row
	S.rows[#S.rows + 1] = row
	S.needSort = true
	ns.Refresh()
end

local AfterPage

local function OnItemInfo(id, success)
	local list = S.pending[id]
	if not list then return end
	S.pending[id] = nil
	if success == false then return end
	for i = 1, #list do AddCandidate(list[i].result, list[i].quality, list[i].since) end
	AfterPage()
end

-- Which rows can be bought and which are only near misses, by today's limits.
local function Classify(list)
	for i = 1, #list do
		local r = list[i]
		ns.Reprice(r)
		if r.status == "new" or r.status == "ready" or r.status == "over" then
			local p = r.shownPrice or 0
			if p > 0 and p <= r.maxPrice then
				r.alive, r.near = true, false
				if r.status == "over" then r.status = "new" end
			else
				r.alive = false
				r.near = (r.value ~= nil and p > 0 and p <= r.value) and true or false
				r.status = "over"
			end
		end
	end
end

-- After each page of results: what is best to buy may have changed.
AfterPage = function()
	ns.Prune()
	local st = B.state
	if st == "DONE" or st == "IDLE" then
		S.recheck = nil
		local any = false
		for i = 1, #S.rows do
			if S.rows[i].alive then
				any = true
				break
			end
		end
		if any and S.auto then S.announce = true end
		if any or not S.scanning then B.Advance() end
	elseif st == "ARMED" and B.row then
		if S.recheck == B.row then
			S.recheck = nil
			B.Verify(B.row) -- its price moved: read it again, without leaving READY
		elseif B.picked ~= B.row and not (B.listing and B.listing.override) then
			B.Arm(B.row) -- best first: something better may have turned up
		end
	end
end
ns.AfterPage = AfterPage

-- At the end of a full scan, rows of a quality it read completely but did
-- not see are sold (or now dearer than anything worth reading).
local function DropUnseen()
	if not S.seen or not S.done then return end
	local busyRow = BuyerBusy() and B.row or nil
	local since = S.lastScan or 0
	for i = 1, #S.rows do
		local r = S.rows[i]
		if not S.seen[r.ks] and S.done[r.quality] and max(r.verifiedAt or 0, r.boughtAt or 0) < since then
			if r == busyRow then
				NoteBusyPrice(r, nil)
			else
				r.alive, r.near, r.listings = false, false, nil
				r.status = (r.bought > 0) and "done" or "gone"
			end
		end
	end
	-- Skipped items are kept aside for an undo: one this scan did not find
	-- is gone, and comes back only with a scan that finds it.
	for ks, m in pairs(S.memory) do
		local r = m.row
		if r and S.byKey[ks] ~= r and not S.seen[ks] and S.done[r.quality]
			and max(r.verifiedAt or 0, r.boughtAt or 0) < since then
			m.row = nil
		end
	end
end

local function FinishScan()
	local kind = S.kind or "full"
	S.scanning, S.phase = false, nil
	local now = Now()
	S.lastScanEnd, S.lastPassEnd = now, now
	if kind == "full" then
		S.lastFullEnd = now
		ns.timing.full = { took = now - (S.lastScan or now), pages = S.pagesTotal or 0, items = S.browsed or 0, at = now }
		DropUnseen()
		S.seen, S.done, S.used = nil, nil, nil
		local known, missing = 0, {}
		for i = 1, #ns.MAT_ORDER do
			if ns.MatPrice(ns.MAT_ORDER[i]) then
				known = known + 1
			else
				missing[#missing + 1] = ns.MatName(ns.MAT_ORDER[i])
			end
		end
		if known == 0 then
			Print("No enchanting material prices could be read here, so nothing can be valued. Check /des mats, or set prices with /des price.")
		elseif #missing > 0 then
			-- Say it once per change, not on every scan.
			local text = table.concat(missing, ", ")
			if text ~= S.lastMissing then
				S.lastMissing = text
				Print("No auction price for: " .. text .. ". They count as zero (rows marked ?). /des price <link> <amount> sets one by hand.")
			end
		end
	else
		ns.timing.watch = { took = now - (S.watchStart or now), items = S.watchCount or 0, at = now }
	end
	ns.Prune()
	ns.SortRows()
	local buyable = 0
	for i = 1, #S.rows do
		local r = S.rows[i]
		if r.alive then buyable = buyable + 1 end
		if r.alive and kind == "full" and not r.counted then
			r.counted = true
			ns.HotTouch(r, 1)
		end
	end
	if kind == "full" then
		Debug("scan done in %.1f s: %d pages, %d rows, %d under the limits", now - (S.lastScan or now),
			S.pagesTotal or 0, #S.rows, buyable)
	end
	ns.Refresh()
	AfterPage()
end

-- `mats`: how many materials the step priced (a material lookup: one).
local function StepDone(scanId, mats)
	if scanId ~= S.scanId then return end
	S.steps = (S.steps or 1) - 1
	if S.phase == "mats" then
		S.matsLeft = max((S.matsLeft or 1) - (mats or 1), 0)
		if S.matsLeft == 0 then
			ns.sdb.matsAt = time()
			S.matsFresh = true
			S.visitMats = true -- this visit's materials are priced: later scans read listings first
			S.phase = "browse"
			Debug("materials priced, reading listings")
			S.ceiling, S.maxCeiling = {}, nil -- computed from the fresh prices
		end
	end
	if S.steps <= 0 then FinishScan() end
	ns.Refresh()
end

local function ReadCommodity(id)
	local offers = {}
	local n = C_AuctionHouse.GetNumCommoditySearchResults(id) or 0
	for i = 1, n do
		local r = C_AuctionHouse.GetCommoditySearchResultInfo(id, i)
		if r and r.unitPrice and r.unitPrice > 0 then
			-- your own listings count: you cannot sell above your own cheapest
			offers[#offers + 1] = { price = r.unitPrice, qty = r.quantity or 0 }
		end
	end
	return offers
end

local function ReadItemOffers(key)
	local offers = {}
	local n = C_AuctionHouse.GetNumItemSearchResults(key) or 0
	for i = 1, n do
		local r = C_AuctionHouse.GetItemSearchResultInfo(key, i)
		if r and r.buyoutAmount and r.buyoutAmount > 0 then
			offers[#offers + 1] = { price = r.buyoutAmount, qty = r.quantity or 1 }
		end
	end
	return offers
end

-- What a material lookup brought: the price is stored (or the miss noted),
-- and the answer goes in the log as it came: commodity or item results, how
-- many listings and units, the cheapest few as price x quantity.
local function OnMatAnswer(id, event, a1)
	local commodity = (event == "COMMODITY_SEARCH_RESULTS_UPDATED")
	local offers = commodity and ReadCommodity(id) or ReadItemOffers(a1)
	local price = DepthPrice(offers, ns.db.depth) -- sorts them, cheapest first
	local m = ns.sdb.mats[id]
	local was = m and m.price
	if price then StoreMatPrice(id, price) else MatMissed(id, "empty") end
	if ns.db.debug then
		local units, shown = 0, {}
		for i = 1, #offers do units = units + (offers[i].qty or 0) end
		for i = 1, min(#offers, 4) do shown[#shown + 1] = offers[i].price .. "x" .. offers[i].qty end
		Debug("mat %d %s: %s answer after %.2f s, %d listings, %d units, cheapest %s -> %s (was %s)",
			id, ns.MatName(id), commodity and "commodity" or "item", Q.lastSecs or 0, #offers, units,
			(#shown > 0) and table.concat(shown, " ") or "-", tostring(price or "no price"), tostring(was or "-"))
	end
end

local function OnMatFail(id, err)
	MatMissed(id, (err == "timeout") and "timeout" or "error")
	local m = ns.sdb.mats[id]
	Debug("mat %d %s: %s, %s", id, ns.MatName(id), tostring(err), (m and m.price)
		and string.format("its price of %d stays due (miss %d)", m.price, m.misses or 0)
		or "never priced: taken as not listed")
end

local function MatRequest(id, scanId)
	-- A material that had a price before is surely listed: a second try
	-- straight away. One never seen gets a single try.
	local known = ns.sdb.mats[id] and ns.sdb.mats[id].price
	return {
		kind = "mat", label = id, timeout = MAT_WAIT, maxTries = known and 2 or 1,
		send = function()
			C_AuctionHouse.SendSearchQuery(C_AuctionHouse.MakeItemKey(id), {}, false)
		end,
		match = function(event, a1)
			if event == "COMMODITY_SEARCH_RESULTS_UPDATED" then return a1 == id end
			if event == "ITEM_SEARCH_RESULTS_UPDATED" then return type(a1) == "table" and a1.itemID == id end
			return false
		end,
		onDone = function(event, a1)
			if scanId ~= S.scanId then return end
			OnMatAnswer(id, event, a1)
			StepDone(scanId)
		end,
		onFail = function(err)
			OnMatFail(id, err)
			StepDone(scanId)
		end,
		onLate = function(event, a1) OnMatAnswer(id, event, a1) end,
	}
end

-- Every material in one query instead: the quick check's kind
-- (SearchForItemKeys), whose result for each item is its lowest price per
-- unit - what depth 1 values a material at, and what Auctionator prices
-- commodities by. On Forever about a fifth of the commodity searches, one per
-- material, went unanswered, and the one after a retry mostly did too: the
-- 24 at the start of a visit took 18-135 s. Browse pages and quick checks
-- were never left unanswered (logs of December 2026). Whatever the query
-- does not price - not in its answer, or no answer - is asked one by one as
-- before; so is everything with depth over 1, which needs the listings.
local MATS_WAIT = 4
local function UseMatKeys()
	return (ns.db.depth or 1) <= 1 and not S.noKeySearch and not S.noMatKeys
end
ns.UseMatKeys = UseMatKeys

-- No usable answer to a batch: twice in a row and materials are asked one
-- by one for the rest of the session.
local function MatKeysMissed(why)
	S.matKeyMisses = (S.matKeyMisses or 0) + 1
	if S.matKeyMisses >= 2 then S.noMatKeys = true end
	Debug("materials in one query: %s - asking each on its own%s", why, S.noMatKeys and " from now on" or "")
end

-- A batch's answer: prices what it found; returns the materials it did not
-- price (in the order asked) and how many it did.
local function OnMatKeys(ids, results)
	local found = {}
	for i = 1, #(results or {}) do
		local r = results[i]
		local id = r and r.itemKey and r.itemKey.itemID
		if id and (r.minPrice or 0) > 0 and (r.totalQuantity or 1) > 0 then found[id] = r end
	end
	local rest, changed = {}, {}
	for i = 1, #ids do
		local id = ids[i]
		local r = found[id]
		if r then
			local m = ns.sdb.mats[id]
			local was = m and m.price
			StoreMatPrice(id, r.minPrice)
			if was ~= r.minPrice then
				changed[#changed + 1] = string.format("%s %d (was %s)", ns.MatName(id), r.minPrice, tostring(was or "-"))
			end
		else
			rest[#rest + 1] = id
		end
	end
	local priced = #ids - #rest
	local names = {}
	for i = 1, #rest do names[i] = rest[i] .. " " .. ns.MatName(rest[i]) end
	Debug("materials in one query: %d of %d priced after %.2f s; %s%s", priced, #ids, Q.lastSecs or 0,
		(#changed > 0) and ("changed: " .. table.concat(changed, ", ")) or "no price changed",
		(#rest > 0) and ("; asked one by one: " .. table.concat(names, ", ")) or "")
	if priced > 0 then
		S.keySearchWorked = true -- the client answers this kind of query
		S.matKeyMisses = 0
	elseif #ids >= 3 then
		-- a client whose item key searches leave commodities out
		S.noMatKeys = true
		Debug("materials in one query: none came back - asking each on its own from now on")
	end
	return rest, priced
end

-- `onPriced(rest, priced)` once answered, `onFailed(ids)` with no usable
-- answer: either way the materials left are the caller's to ask one by one.
local function MatKeysRequest(ids, urgent, onPriced, onFailed)
	local set = {}
	for i = 1, #ids do set[ids[i]] = true end
	return {
		kind = "matkeys", urgent = urgent, label = #ids, set = set, timeout = MATS_WAIT, maxTries = 1,
		send = function()
			local keys = {}
			for i = 1, #ids do keys[i] = C_AuctionHouse.MakeItemKey(ids[i]) end
			C_AuctionHouse.SearchForItemKeys(keys, BrowseSorts())
		end,
		match = function(event)
			return event == "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED" or event == "AUCTION_HOUSE_BROWSE_FAILURE"
		end,
		onDone = function(event)
			if event == "AUCTION_HOUSE_BROWSE_FAILURE" then
				MatKeysMissed("browse failure")
				onFailed(ids)
			else
				onPriced(OnMatKeys(ids, C_AuctionHouse.GetBrowseResults()))
			end
		end,
		onFail = function(err)
			if err ~= "timeout" then S.noMatKeys = true end -- the client could not send it
			MatKeysMissed(tostring(err))
			onFailed(ids)
		end,
	}
end

-- The visit's first scan: what its batch priced is done, the rest are asked
-- one by one, ahead of the listings.
local function ScanMatsRest(scanId, rest, priced)
	if scanId ~= S.scanId then return end
	for i = #rest, 1, -1 do Q.Push(MatRequest(rest[i], scanId), true) end
	S.steps = S.steps + #rest
	StepDone(scanId, priced)
end

----------------------------------------------------------------------
-- Keeping material prices current
--
-- Every value on the list rests on material prices, so the materials behind
-- the listed items are looked up again every couple of minutes, whether or
-- not auto refresh is on and whether or not something is armed.
----------------------------------------------------------------------

local MatPass = { left = 0, id = 0 }
ns.MatPass = MatPass

-- Materials the given rows (default: everything listed, and the armed item)
-- depend on, including the other form of each essence.
function ns.MatsNeeded(rows)
	local ids, seen = {}, {}
	local function add(id)
		if id and not seen[id] then
			seen[id] = true
			ids[#ids + 1] = id
		end
	end
	local function addRow(r)
		if not r then return end
		if not r.bracket then ns.Reprice(r) end
		if not r.bracket then return end
		for i = 1, #r.bracket.drops do
			local d = r.bracket.drops[i]
			if ns.Counts(d) then
				add(d.mat)
				if ns.db.convert then
					add(ns.LESSER_TO_GREATER[d.mat])
					add(ns.GREATER_TO_LESSER[d.mat])
				end
			end
		end
	end
	if rows then
		for i = 1, #rows do addRow(rows[i]) end
	else
		for i = 1, #S.rows do
			local r = S.rows[i]
			if r.alive or r.near then addRow(r) end
		end
		addRow(B.row)
	end
	return ids
end

-- The same for everything listed, remembered for a second: the ticker and
-- every window update ask for it.
local neededCache, neededAt = nil, -1e9
function ns.MatsNeededCached()
	if not neededCache or Now() - neededAt >= 1 then
		neededCache, neededAt = ns.MatsNeeded(), Now()
	end
	return neededCache
end

-- Of these materials, the ones last looked up `maxAge` seconds ago or more.
-- `forRefresh`: without the ones that missed under MISS_PAUSE ago (asked
-- again after a pause, so one that never answers cannot hog the queue).
function ns.StaleMats(ids, maxAge, forRefresh)
	local out, now = {}, time()
	for i = 1, #ids do
		local m = ns.sdb.mats[ids[i]]
		if not (m and m.manual) then
			local at = (m and (m.checked or m.t)) or 0
			local paused = forRefresh and m and m.missAt and (now - m.missAt) < MISS_PAUSE
			if now - at >= maxAge and not paused then out[#out + 1] = ids[i] end
		end
	end
	return out
end

local MatRefreshRequest -- below

-- Look these materials up first: start a pass for them, or move them to the
-- front of the pass already running.
function ns.PrioritizeMats(ids)
	if #ids == 0 then return end
	if MatPass.left == 0 then
		ns.StartMats(ids)
		return
	end
	local want = {}
	for i = 1, #ids do want[ids[i]] = true end
	-- whether a request asks for any of them (crossed off): a lookup for its
	-- one, a batch for any of its own
	local function takes(r)
		local hit = false
		if r.kind == "mat" then
			hit = want[r.label] and true or false
			want[r.label] = nil
		elseif r.kind == "matkeys" then
			for id in pairs(r.set) do
				if want[id] then hit, want[id] = true, nil end
			end
		end
		return hit
	end
	if Q.active then takes(Q.active) end -- on its way already
	local front, rest = {}, {}
	for i = 1, #Q.list do
		local r = Q.list[i]
		if r.urgent and takes(r) then
			front[#front + 1] = r
		else
			rest[#rest + 1] = r
		end
	end
	-- not part of the running pass: added to it, at the front
	for i = 1, #ids do
		if want[ids[i]] then
			want[ids[i]] = nil
			table.insert(front, 1, MatRefreshRequest(ids[i], MatPass.id))
			MatPass.left = MatPass.left + 1
		end
	end
	for i = 1, #rest do front[#front + 1] = rest[i] end
	Q.list = front
end

-- When the materials behind an item are due soon: re-price them now, so
-- they are fresh by the time you press Buy.
local function MatsLead()
	local secs = ns.db.matSecs or 120
	return max(secs - 30, floor(secs / 2))
end
ns.MatsLead = MatsLead

function ns.EnsureMats(row)
	if not row or not ns.ahOpen then return end
	local stale = ns.StaleMats(ns.MatsNeeded({ row }), MatsLead(), true)
	if #stale > 0 then ns.PrioritizeMats(stale) end
end

-- New material prices change what everything is worth: re-sort the list
-- into buyable and not, and look again at the armed item.
local function MatsFinished()
	S.lastMatsEnd = Now()
	S.ceiling, S.maxCeiling = {}, nil
	Classify(S.rows)
	local st = B.state
	if st == "ARMED" and B.row and B.listing and not B.listing.override then
		-- worked out again on the new prices: dropped if no longer worth it,
		-- otherwise it stays READY (its listings are kept fresh separately)
		B.Arm(B.row)
	elseif st == "ARMED" or st == "JUMP" or st == "CHECK" or st == "OVER" then
		if B.row then B.Arm(B.row) end
	elseif st == "DONE" and not S.scanning then
		B.Advance()
	end
	ns.Prune()
	S.needSort = true
	ns.Refresh()
end

-- `n`: how many materials the step priced (a lookup: one).
local function MatPassStep(pass, n)
	if pass ~= MatPass.id or MatPass.left <= 0 then return end
	MatPass.left = MatPass.left - (n or 1)
	if MatPass.left <= 0 then
		MatPass.left = 0
		MatsFinished()
	end
end

MatRefreshRequest = function(id, pass)
	-- A known material gets a second try straight away; after that, a miss
	-- is asked again after MISS_PAUSE (MatsTick). A late answer still counts.
	local known = ns.sdb.mats[id] and ns.sdb.mats[id].price
	return {
		kind = "mat", urgent = true, label = id, timeout = MAT_WAIT, maxTries = known and 2 or 1,
		send = function()
			C_AuctionHouse.SendSearchQuery(C_AuctionHouse.MakeItemKey(id), {}, false)
		end,
		match = function(event, a1)
			if event == "COMMODITY_SEARCH_RESULTS_UPDATED" then return a1 == id end
			if event == "ITEM_SEARCH_RESULTS_UPDATED" then return type(a1) == "table" and a1.itemID == id end
			return false
		end,
		onDone = function(event, a1)
			OnMatAnswer(id, event, a1)
			MatPassStep(pass)
		end,
		onFail = function(err)
			OnMatFail(id, err)
			MatPassStep(pass)
		end,
		onLate = function(event, a1)
			OnMatAnswer(id, event, a1)
			ns.Refresh()
		end,
	}
end

-- A pass's batch answered (or not): what it priced is done, the rest are
-- asked one by one, first.
local function PassRest(pass, rest, priced)
	if pass ~= MatPass.id then return end
	for i = #rest, 1, -1 do Q.Push(MatRefreshRequest(rest[i], pass), true) end
	MatPassStep(pass, priced)
end

function ns.StartMats(ids)
	if not ns.ahOpen or MatPass.left > 0 then return false end
	ids = ids or ns.MatsNeeded()
	if #ids == 0 then return false end
	MatPass.id = MatPass.id + 1
	MatPass.left = #ids
	local pass = MatPass.id
	Debug("re-pricing %d materials: %s", #ids, table.concat(ids, " "))
	if UseMatKeys() then
		Q.Push(MatKeysRequest(ids, true,
			function(rest, priced) PassRest(pass, rest, priced) end,
			function(left) PassRest(pass, left, 0) end), true)
	else
		for i = #ids, 1, -1 do
			Q.Push(MatRefreshRequest(ids[i], pass), true)
		end
	end
	ns.Refresh()
	Q.Pump()
	return true
end

-- Called from the ticker whenever the window is open at the auction house.
local function MatsTick()
	if not ns.ahOpen or MatPass.left > 0 or ns.Paused() then return end
	if ns.UI and ns.UI.IsShown and not ns.UI.IsShown() then return end
	if Now() - (S.matsTickAt or -1e9) < 1 then return end
	S.matsTickAt = Now()
	-- a full scan that prices all materials does it itself, at its start
	if S.scanning and S.kind == "full" and S.phase == "mats" then return end
	-- Before they are due (with 2 minutes: after 90 s), and only what is
	-- due, the READY item's materials first: a press never has to wait.
	-- Then the materials of what you bought and have not disenchanted, for
	-- the selling alert: any not priced during this visit (once the visit's
	-- first scan has had its chance to), and every ns.Sell.REFRESH seconds.
	local lead = MatsLead()
	local first = B.row and ns.StaleMats(ns.MatsNeeded({ B.row }), lead, true) or {}
	local rest = (#S.rows > 0) and ns.StaleMats(ns.MatsNeededCached(), lead, true) or {}
	local held = {}
	if ns.Sell and (S.visitMats or Now() - (ns.openedAt or 0) >= 15) then
		held = ns.StaleMats(ns.Sell.Mats(), ns.Sell.DueAge(), true)
	end
	if #first == 0 and #rest == 0 and #held == 0 then return end
	local ids, seen = {}, {}
	for _, list in ipairs({ first, rest, held }) do
		for i = 1, #list do
			if not seen[list[i]] then
				seen[list[i]] = true
				ids[#ids + 1] = list[i]
			end
		end
	end
	ns.StartMats(ids)
end
ns.MatsTick = MatsTick

local BrowseMore

-- One page of a full scan. `fromFull`: `batch` is every result loaded so
-- far, of which only the ones after those already read are new.
local function AfterBrowse(quality, scanId, batch, failed, fromFull)
	if scanId ~= S.scanId then return end
	if failed or not batch then
		Debug("browse q%d: %s", quality, failed and "browse failure" or "no results")
		StepDone(scanId) -- not read to the end: its rows are not dropped
		return
	end
	local before = S.browseCount[quality] or 0
	local first = fromFull and (before + 1) or 1
	local since = S.browseAt[quality]
	local highest, n = nil, 0
	for i = first, #batch do
		local r = batch[i]
		n = n + 1
		if r and r.minPrice and (not highest or r.minPrice > highest) then highest = r.minPrice end
		AddCandidate(r, quality, since)
	end
	S.browseCount[quality] = fromFull and #batch or (before + n)
	S.browsed = (S.browsed or 0) + n
	S.pages = (S.pages or 0) + 1
	S.pagesTotal = (S.pagesTotal or 0) + 1

	if not S.ceiling[quality] then S.ceiling[quality] = QualityCeiling(quality) end
	-- Results come cheapest first, so once a page reaches past anything we
	-- would pay, there is nothing further down worth reading.
	local complete = C_AuctionHouse.HasFullBrowseResults() or n == 0
		or (highest ~= nil and highest > S.ceiling[quality])
	Debug("browse q%d: %d results (%d so far) after %.2f s, highest %s, ceiling %.0f%s", quality, n,
		S.browseCount[quality], Q.lastSecs or 0, tostring(highest or "-"), S.ceiling[quality] or 0, complete and ", done" or "")
	AfterPage()
	if complete or S.pages > 200 then
		if complete then S.done[quality] = true end
		StepDone(scanId)
	else
		Q.Push(BrowseMore(quality, scanId), true)
	end
end

BrowseMore = function(quality, scanId)
	return {
		kind = "browse", timeout = 10, maxTries = 2,
		send = function() C_AuctionHouse.RequestMoreBrowseResults() end,
		match = function(event)
			return event == "AUCTION_HOUSE_BROWSE_RESULTS_ADDED"
				or event == "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED"
				or event == "AUCTION_HOUSE_BROWSE_FAILURE"
		end,
		onDone = function(event, added)
			if event == "AUCTION_HOUSE_BROWSE_FAILURE" then
				AfterBrowse(quality, scanId, nil, true)
			elseif event == "AUCTION_HOUSE_BROWSE_RESULTS_ADDED" and type(added) == "table" then
				AfterBrowse(quality, scanId, added, false, false)
			else
				AfterBrowse(quality, scanId, C_AuctionHouse.GetBrowseResults(), false, true)
			end
		end,
		onFail = function() StepDone(scanId) end,
	}
end

local function BrowseRequest(quality, scanId)
	return {
		kind = "browse", timeout = 12, maxTries = 2,
		send = function()
			S.pages = 0
			S.browseAt[quality] = Now()
			S.browseCount[quality] = 0
			C_AuctionHouse.SendBrowseQuery({
				searchString = "",
				sorts = BrowseSorts(),
				filters = { EnumValue("AuctionHouseFilter", QUALITY_FILTER[quality], QUALITY_FILTER_FALLBACK[quality]) },
				itemClassFilters = { { classID = 2 }, { classID = 4 } },
			})
		end,
		match = function(event)
			return event == "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED" or event == "AUCTION_HOUSE_BROWSE_FAILURE"
		end,
		onDone = function(event)
			if event == "AUCTION_HOUSE_BROWSE_FAILURE" then
				AfterBrowse(quality, scanId, nil, true)
			else
				AfterBrowse(quality, scanId, C_AuctionHouse.GetBrowseResults(), false, true)
			end
		end,
		onFail = function() StepDone(scanId) end,
	}
end

----------------------------------------------------------------------
-- Stopping, and giving way to your own use of the auction house
----------------------------------------------------------------------

-- End a running scan or quick check. The list stays as it is.
function ns.StopScan()
	if not S.scanning then return end
	Q.ClearScan()
	local r = Q.active
	if r and (r.kind == "browse" or r.kind == "keys" or ((r.kind == "mat" or r.kind == "matkeys") and not r.urgent)) then Q.active = nil end
	S.scanId = S.scanId + 1 -- answers still on their way are ignored
	S.scanning, S.seen, S.done, S.used, S.recheck, S.phase = false, nil, nil, nil, nil, nil
	S.pending = {}
	S.lastPassEnd = Now() -- auto refresh waits its usual interval
	ns.Refresh()
end

-- Closing the window stops everything at once; nothing is sent until it is
-- opened again. The list is kept.
function ns.StopWork()
	ns.StopScan()
	Q.Clear()
	Q.active = nil
	Q.gapUntil, Q.gapHeld = nil, false
	MatPass.left = 0
	MatPass.id = MatPass.id + 1
	if B.state ~= "BUYING" then
		local row = B.row
		B.Reset()
		if row and row.status == "ready" then row.status = "new" end
	end
	ns.Refresh()
end

function ns.OnWindowHidden()
	if ns.ahOpen then ns.StopWork() end
end

function ns.OnWindowShown()
	ns.Resume()
	if ns.ahOpen and B.state == "IDLE" and not S.scanning and #S.rows > 0 then B.Advance() end
end

-- Another search on the auction house - yours in Blizzard's window or in
-- another addon - pauses this one, so it does not overwrite the results you
-- are looking at or compete with it for the query limit. Pressing Buy,
-- clicking a row or Scan goes on at once.
local PAUSE_SECONDS = 10
ns.PAUSE_SECONDS = PAUSE_SECONDS
local FOREIGN = {
	SendBrowseQuery = "browse", SearchForFavorites = "browse", SearchForItemKeys = "browse",
	SendSearchQuery = "item", SendSellSearchQuery = "item",
	ReplicateItems = "other",
	-- Blizzard's Auctions tab reloads your auctions and bids by itself while
	-- it is open, after every purchase: no search results change, so no pause.
	QueryOwnedAuctions = "own", QueryBids = "own",
	-- RequestMoreBrowseResults is left out on purpose: Blizzard's window
	-- sends it by itself while it shows this addon's own browse results.
}

function ns.Paused()
	return ns.userAt ~= nil and (Now() - ns.userAt) < PAUSE_SECONDS
end

function ns.Resume()
	if ns.userAt then
		ns.userAt = nil
		ns.Refresh()
	end
end

local function OnForeignQuery(name)
	if not ns.ahOpen then return end
	if FOREIGN[name] == "own" then
		Debug("someone else's query: %s (your auctions or bids: no pause)", name)
		return
	end
	ns.userAt = Now()
	Debug("someone else's query: %s", name)
	if FOREIGN[name] == "browse" then
		-- The browse results now belong to that search: a scan or quick
		-- check paging through them cannot go on.
		local r = Q.active
		if r and (r.kind == "browse" or r.kind == "keys") then Q.active = nil end
		if S.scanning and (S.kind == "watch" or S.phase == "browse") then ns.StopScan() end
	end
	ns.Refresh()
end

function ns.HookQueries()
	if ns.hooked or not hooksecurefunc or type(C_AuctionHouse) ~= "table" then return end
	ns.hooked = true
	for name in pairs(FOREIGN) do
		if type(C_AuctionHouse[name]) == "function" then
			pcall(hooksecurefunc, C_AuctionHouse, name, function()
				if not Q.sending then OnForeignQuery(name) end
			end)
		end
	end
end

----------------------------------------------------------------------
-- The index of items that keep turning up profitable, and the quick check
----------------------------------------------------------------------

-- A quick check covers up to WATCH_MAX items, WATCH_CHUNK per query.
local HOT_DAYS, HOT_MAX, WATCH_MAX, WATCH_CHUNK = 14, 200, 150, 50

local function HotTouch(row, weight)
	local hot = ns.sdb.hot
	local e = hot[row.ks]
	if not e then
		e = {
			id = row.id, lvl = row.key.itemLevel or 0, suf = row.key.itemSuffix or 0,
			q = row.quality, k = row.kind, il = row.ilvl, hits = 0,
		}
		hot[row.ks] = e
	end
	weight = weight or 1
	if weight <= 1 then
		-- being seen counts once per half hour, so repeated scans of the
		-- same unsold listing do not inflate it
		if e.seenAt and (time() - e.seenAt) < 1800 then weight = 0 end
		if weight > 0 then e.seenAt = time() end
	end
	e.hits = (e.hits or 0) + weight
	e.last = time()
	local name = ns.RowName(row)
	if name and not name:find("^item:") then e.n = name end
end
ns.HotTouch = HotTouch

-- Entries by score (hits, fading with the days since last seen), best first.
local function HotSorted()
	local now, list, stale = time(), {}, {}
	for ks, e in pairs(ns.sdb.hot) do
		local age = (now - (e.last or 0)) / 86400
		if age > HOT_DAYS then
			stale[#stale + 1] = ks
		else
			list[#list + 1] = { ks = ks, e = e, score = (e.hits or 0) / (1 + age) }
		end
	end
	for i = 1, #stale do ns.sdb.hot[stale[i]] = nil end
	table.sort(list, function(a, b)
		if a.score ~= b.score then return a.score > b.score end
		return a.ks < b.ks
	end)
	while #list > HOT_MAX do
		ns.sdb.hot[list[#list].ks] = nil
		list[#list] = nil
	end
	return list
end
ns.HotSorted = HotSorted

local function RowFromIndex(ks, e)
	if ns.db.ignore[e.id] or ns.NO_DISENCHANT[e.id] then return nil end
	if not ns.db.qualities[e.q] or not ns.DE[e.q] then return nil end
	local row = {
		key = C_AuctionHouse.MakeItemKey(e.id, e.lvl or 0, e.suf or 0), ks = ks, id = e.id,
		quality = e.q, kind = e.k, ilvl = e.il, name = e.n,
		status = "new", alive = false, bought = 0, fail = 0, fromIndex = true,
	}
	ns.Reprice(row)
	return row
end

-- What a quick check looks at: everything listed - what is profitable now
-- first, then the near misses closest to your limit - and the items from
-- the index.
local function WatchList()
	local list, seen = {}, {}
	local function add(row)
		if row and not seen[row.ks] and #list < WATCH_MAX and not ns.db.ignore[row.id] then
			seen[row.ks] = true
			list[#list + 1] = row
		end
	end
	for i = 1, #S.rows do
		if S.rows[i].alive then add(S.rows[i]) end
	end
	local near = {}
	for i = 1, #S.rows do
		if S.rows[i].near then near[#near + 1] = S.rows[i] end
	end
	table.sort(near, function(a, b)
		local ma, mb = a.margin or -1e9, b.margin or -1e9
		if ma ~= mb then return ma > mb end
		return a.ks < b.ks
	end)
	for i = 1, #near do add(near[i]) end
	local hot = HotSorted()
	for i = 1, #hot do
		if #list >= WATCH_MAX then break end
		local ks = hot[i].ks
		if not seen[ks] then add(S.byKey[ks] or RowFromIndex(ks, hot[i].e)) end
	end
	return list
end
ns.WatchList = WatchList

-- One query answered for a batch of watched items: take the new cheapest prices.
local function ApplyKeyResults(list, results)
	local found = {}
	for i = 1, #results do
		local r = results[i]
		if r and r.itemKey and r.itemKey.itemID then found[KeyString(r.itemKey)] = r end
	end
	local busyRow = BuyerBusy() and B.row or nil
	for i = 1, #list do
		local row = list[i]
		local res = found[row.ks]
		local listPrice = res and res.minPrice
		local price = listPrice
		if price and price > 0 then price = Effective(row.ks, price) end
		if row == busyRow then
			NoteBusyPrice(row, price)
		else
			ApplyPrice(row, listPrice, price, res and res.totalQuantity)
		end
		if (row.alive or row.near) and not S.byKey[row.ks] then
			S.byKey[row.ks] = row
			S.rows[#S.rows + 1] = row
		end
	end
	ns.Prune()
	S.needSort = true
end

local function KeysRequest(list, scanId)
	return {
		kind = "keys", label = #list, timeout = 8, maxTries = 1,
		send = function()
			if S.noKeySearch then error("quick checks are off") end
			local keys = {}
			for i = 1, #list do keys[i] = list[i].key end
			C_AuctionHouse.SearchForItemKeys(keys, BrowseSorts())
		end,
		match = function(event)
			return event == "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED" or event == "AUCTION_HOUSE_BROWSE_FAILURE"
		end,
		onDone = function(event)
			if scanId ~= S.scanId then return end
			if event ~= "AUCTION_HOUSE_BROWSE_FAILURE" then
				S.keySearchWorked = true
				local results = C_AuctionHouse.GetBrowseResults() or {}
				Debug("quick check: %d items asked, %d results after %.2f s", #list, #results, Q.lastSecs or 0)
				ApplyKeyResults(list, results)
				AfterPage()
			else
				Debug("quick check: browse failure")
			end
			StepDone(scanId)
		end,
		onFail = function(err)
			if scanId ~= S.scanId then return end
			-- If the client cannot do this kind of query, stop trying and
			-- let full scans do the work.
			if err ~= "timeout" then
				S.noKeySearch = true
			elseif not S.keySearchWorked then
				S.keyTimeouts = (S.keyTimeouts or 0) + 1
				if S.keyTimeouts >= 3 then S.noKeySearch = true end
			end
			Debug("quick check failed: %s", tostring(err))
			StepDone(scanId)
		end,
	}
end

-- Quick check: a query per 50 watched items instead of reading everything.
function ns.StartWatch(list)
	if not ns.ahOpen or S.scanning then return false end
	list = list or WatchList()
	if #list == 0 or S.noKeySearch then return false end
	Q.ClearScan()
	S.scanId = S.scanId + 1
	S.kind, S.auto = "watch", true
	S.scanning, S.phase = true, "watch"
	S.watchCount = #list
	S.watchStart = Now()
	S.recheck = nil
	S.steps = 0
	for i = 1, #list, WATCH_CHUNK do
		local chunk = {}
		for j = i, min(i + WATCH_CHUNK - 1, #list) do chunk[#chunk + 1] = list[j] end
		Q.Push(KeysRequest(chunk, S.scanId))
		S.steps = S.steps + 1
	end
	ns.Refresh()
	Q.Pump()
	return true
end

-- Called from the ticker while auto refresh is on. Scans run behind the
-- buyer: they never take the armed item away, and the list they update can
-- be bought from as they go.
local function AutoTick()
	local db = ns.db
	if not db.auto or not ns.ahOpen or S.scanning or ns.Paused() then return end
	if ns.UI and ns.UI.IsShown and not ns.UI.IsShown() then return end
	local now, state = Now(), B.state
	if now < (S.autoHold or 0) then return end
	if state == "IDLE" then
		-- First look after the auction house opens: give its own loading
		-- (and other addons) a few seconds first.
		if now - (ns.openedAt or now) >= 4 and not ns.StartScan(false, true) then
			S.autoHold = now + 15
		end
		return
	end
	if state == "BUYING" or state == "SEARCHING" then return end
	-- A full scan every so often, whatever is on the list: items not seen
	-- before only turn up this way. Without quick checks it is the only way
	-- to look, so it runs at the quick check interval.
	local fullEvery = S.noKeySearch and db.autoSecs or db.fullSecs
	if now - (S.lastFullEnd or -1e9) >= fullEvery then
		if not ns.StartScan(false, true) then S.autoHold = now + 15 end
		return
	end
	if now - (S.lastPassEnd or -1e9) < db.autoSecs then return end
	if not ns.StartWatch() then S.lastPassEnd = now end
end
ns.AutoTick = AutoTick

function ns.StartScan(forceMats, auto)
	if not ns.ahOpen then
		Print("Open the auction house first.")
		return false
	end
	if not auto then
		ns.Resume() -- you asked for it: go on now
		if ns.UI and ns.UI.Show and not ns.UI.IsShown() then ns.UI.Show() end
	end
	if not (ns.db.qualities[2] or ns.db.qualities[3] or ns.db.qualities[4]) then
		if not auto then Print("No item quality is enabled. Try /des quality green on") end
		return false
	end

	Q.ClearScan()
	S.scanId = S.scanId + 1
	local scanId = S.scanId
	S.kind, S.auto = "full", auto and true or false
	S.used = {} -- items bought out or dropped by the buyer while this scan runs
	S.seen, S.done = {}, {} -- what this scan saw, and which qualities it read to the end
	S.browseAt, S.browseCount = {}, {}
	S.pending, S.pendingTries, S.ceiling = {}, {}, {}
	S.maxCeiling = nil
	S.browsed, S.pages, S.pagesTotal = 0, 0, 0
	S.scanning = true
	S.lastScan = Now()
	S.steps = 0

	-- Every value rests on material prices, so the first scan of each visit
	-- to the auction house prices all of them before reading any listing:
	-- nothing is listed, let alone bought, on prices from an earlier visit.
	-- Later scans read listings first, and the materials behind the list are
	-- kept fresh in between (MatsTick). Shift-click Scan prices them all again.
	-- All in one query where the client allows (UseMatKeys), else one by one.
	if forceMats or not S.visitMats then
		S.phase = "mats"
		S.matsLeft = #ns.MAT_ORDER
		if UseMatKeys() then
			Q.Push(MatKeysRequest(ns.MAT_ORDER, false,
				function(rest, priced) ScanMatsRest(scanId, rest, priced) end,
				function(left) ScanMatsRest(scanId, left, 0) end))
			S.steps = S.steps + 1
		else
			for i = 1, #ns.MAT_ORDER do
				Q.Push(MatRequest(ns.MAT_ORDER[i], scanId))
				S.steps = S.steps + 1
			end
		end
	else
		S.phase = "browse"
	end
	Debug("scan%s: %s first", auto and " (auto)" or "",
		(S.phase == "mats") and ("all " .. #ns.MAT_ORDER .. " materials") or "listings")

	for quality = 2, 4 do
		if ns.db.qualities[quality] then
			Q.Push(BrowseRequest(quality, scanId))
			S.steps = S.steps + 1
		end
	end

	ns.Refresh()
	Q.Pump()
	return true
end

----------------------------------------------------------------------
-- Buying
----------------------------------------------------------------------

function B.Reset()
	B.state = "IDLE"
	B.row, B.listing, B.picked, B.armedAt = nil, nil, nil, nil
	B.hops = 0
	B.bid = nil -- one still unanswered stays in B.bids, for a late answer
end

-- Scan work waits while this is true: during a purchase or a live check.
-- While you are pressing Buy (a press in the last 3 s) it goes out in the
-- gap right after each purchase, so it is done before your next press and
-- the purchase never queues behind it. Either way the rest of the list
-- keeps being refreshed while you buy.
local PRESSING, GAP = 3, 0.8
function B.Holds()
	local st = B.state
	if st == "BUYING" or st == "SEARCHING" then return true end
	if st == "ARMED" and Now() - (B.lastTouch or -1e9) < PRESSING then
		return Now() > (B.gapUntil or -1e9)
	end
	return false
end

-- Live listings older than this are read again before they are used.
local LISTINGS_FRESH = 20

local function Announce()
	if not S.announce then return end
	S.announce = false
	if ns.db.sound and PlaySound then
		pcall(PlaySound, (SOUNDKIT and SOUNDKIT.READY_CHECK) or 8960)
	end
end

local function CountHit(row)
	if row.counted then return end
	row.counted = true
	ns.HotTouch(row, 1)
end

-- Individual auctions for one item, cheapest first.
local function ReadListings(row)
	local list = {}
	local key = row.key
	local n = C_AuctionHouse.GetNumItemSearchResults(key) or 0
	for i = 1, n do
		local r = C_AuctionHouse.GetItemSearchResultInfo(key, i)
		if r and r.auctionID and r.buyoutAmount and r.buyoutAmount > 0
			and not r.containsOwnerItem and not r.containsAccountItem then
			list[#list + 1] = { id = r.auctionID, price = r.buyoutAmount, qty = r.quantity or 1, link = r.itemLink }
		end
	end
	table.sort(list, function(a, b)
		if a.price ~= b.price then return a.price < b.price end
		return a.id < b.id
	end)
	row.listings = list
	row.verifiedAt = Now()
	if ns.db.debug then
		-- logged when what it found changed since the last look at this item
		local shown = {}
		for i = 1, min(#list, 3) do shown[#shown + 1] = list[i].price .. "x" .. list[i].qty end
		local sig = #list .. "/" .. n .. "/" .. table.concat(shown, " ")
		if sig ~= row.liveSig then
			row.liveSig = sig
			Debug("live check %s: %d of %d results to buy, cheapest %s, list said %s, after %.2f s", ns.RowName(row), #list, n,
				(#shown > 0) and table.concat(shown, " ") or "-", tostring(row.listPrice or "-"), Q.lastSecs or 0)
		end
	end
	local browse = row.listPrice
	if browse and browse > 0 and (not list[1] or list[1].price > browse) then
		S.live[row.ks] = { browse = browse, cheap = list[1] and list[1].price or false, t = Now() }
	else
		S.live[row.ks] = nil
	end
end

local function SearchRequest(row)
	return {
		kind = "search", label = row.ks, timeout = SEARCH_WAIT, maxTries = 2,
		send = function() C_AuctionHouse.SendSearchQuery(row.key, ItemSorts(), false) end,
		match = function(event, key)
			return event == "ITEM_SEARCH_RESULTS_UPDATED" and SameKey(key, row.key)
		end,
		onDone = function()
			if B.row ~= row or B.state ~= "SEARCHING" then return end
			ReadListings(row)
			B.Arm(row)
		end,
		onFail = function()
			if B.row ~= row or B.state ~= "SEARCHING" then return end
			row.alive, row.status = false, "error"
			B.Advance()
		end,
	}
end

function B.Target(row)
	B.row, B.listing = row, nil
	if row.listings and Now() - (row.verifiedAt or -1e9) < LISTINGS_FRESH then return B.Arm(row) end
	B.state = "SEARCHING"
	Q.Clear("search")
	Q.Push(SearchRequest(row), true)
	ns.Refresh()
	Q.Pump()
end

function B.Advance()
	B.row, B.listing, B.picked = nil, nil, nil
	ns.Prune()
	ns.SortRows()
	local nextRow
	for i = 1, #S.rows do
		if S.rows[i].alive then
			nextRow = S.rows[i]
			break
		end
	end
	if not nextRow then
		B.row, B.hops = nil, 0
		B.state = S.scanning and "IDLE" or "DONE"
		S.announce = false
		ns.Refresh()
		return
	end
	return B.Target(nextRow)
end

-- Count of listings at or under the row's limit.
function ns.Buyable(row)
	local n = 0
	if row.listings then
		for i = 1, #row.listings do
			if row.listings[i].price <= (row.maxPrice or 0) then n = n + row.listings[i].qty end
		end
	end
	return n
end

-- Put the cheapest live listing of this row up for purchase, or explain why not.
function B.Arm(row)
	B.row = row
	ns.Reprice(row)
	local L = row.listings and row.listings[1]
	if not L then
		row.alive, row.near = false, false
		row.status = (row.bought > 0) and "done" or "gone"
		return B.Advance()
	end
	if row.shownPrice ~= L.price then S.needSort = true end
	row.shownPrice = L.price
	row.link = L.link or row.link
	if L.override then
		-- You accepted this exact listing by hand.
		B.state, B.listing, B.armedAt = "ARMED", L, Now()
		ns.Refresh()
		return
	end
	if L.price > row.maxPrice then
		row.alive = false
		row.near = (row.value ~= nil and L.price <= row.value) and true or false
		if B.picked == row then
			-- You clicked this row yourself: say why it is not bought, and
			-- let Accept make an exception for this one listing.
			row.status = "over"
			B.state, B.listing = "OVER", L
			ns.Refresh()
			return
		end
		row.status = "over"
		return B.Advance()
	end
	row.near = false
	if row.skipAt and L.price >= row.skipAt then
		row.alive, row.status = false, "skipped" -- you passed on this price already
		return B.Advance()
	end
	-- Best first: if the live price put another item ahead of this one in
	-- the list, go to that one instead (unless you picked this row yourself).
	if B.picked ~= row and (B.hops or 0) < 6 then
		ns.SortRows()
		local top
		for i = 1, #S.rows do
			if S.rows[i].alive then
				top = S.rows[i]
				break
			end
		end
		local field, blank = S.sortField, S.sortBlank
		if top and top ~= row and field and (top[field] or blank) ~= (row[field] or blank) then
			B.hops = (B.hops or 0) + 1
			row.status = "ready" -- checked live, waiting its turn
			return B.Target(top)
		end
	end
	B.hops = 0
	-- Many copies of one item sitting under the limit is how an item that
	-- cannot be disenchanted (or a wrong material price) shows up. Ask once
	-- per item; the answer is kept for good.
	local bulk = ns.db.bulk or 0
	if bulk > 0 and ns.Confirming() and not ns.db.trusted[row.id] and ns.Buyable(row) >= bulk then
		B.state, B.listing, row.status = "CHECK", L, "check"
		CountHit(row)
		Announce()
		ns.Refresh()
		return
	end
	if ns.IsJump(L.price, row.refPrice) then
		row.jumpFrom = row.refPrice
		if ns.db.jumpAction == "skip" then
			row.alive, row.status = false, "jump"
			-- A jump over a price you actually paid stays skipped on rescans;
			-- a jump over a stale list price is simply re-listed next scan.
			local mem = Memory(row.ks)
			if mem and mem.ref then mem.skipAt = L.price end
			return B.Advance()
		end
		B.state, B.listing, row.status = "JUMP", L, "jump"
		CountHit(row)
		Announce()
		ns.Refresh()
		return
	end
	B.state, B.listing, row.status = "ARMED", L, "ready"
	B.armedAt = Now()
	-- logged when the item, listing or value changes, not on every re-check
	local sig = string.format("%s/%s/%d/%.0f", tostring(row.ks), tostring(L.id), L.price, row.value or 0)
	if sig ~= B.readySig then
		B.readySig = sig
		Debug("ready: %s at %d, value %.0f, most %.0f, materials %d s old", ns.RowName(row), L.price, row.value or 0,
			row.maxPrice or 0, ns.MatsAge(ns.MatsNeeded({ row })))
	end
	CountHit(row)
	Announce()
	ns.EnsureMats(row) -- due soon: looked up now, not when you press
	ns.Refresh()
end

local function Research(row)
	row.listings = nil
	B.listing = nil
	B.state = "SEARCHING"
	Q.Clear("search")
	Q.Push(SearchRequest(row), true)
	ns.Refresh()
	Q.Pump()
end
B.Research = Research

-- Read the READY item's listings again in the background. It stays READY
-- meanwhile, so the buy key keeps working; if what it would buy changed,
-- the answer arms the new cheapest listing (or moves on).
function B.Verify(row)
	if not row or Now() - (row.verifyAt or -1e9) < 8 then return end
	row.verifyAt = Now()
	for i = 1, #Q.list do
		if Q.list[i].kind == "search" then return end -- a live check is already queued
	end
	Q.Push({
		kind = "search", label = "verify " .. row.ks, timeout = SEARCH_WAIT, maxTries = 2,
		send = function() C_AuctionHouse.SendSearchQuery(row.key, ItemSorts(), false) end,
		match = function(event, key)
			return event == "ITEM_SEARCH_RESULTS_UPDATED" and SameKey(key, row.key)
		end,
		onDone = function()
			-- only while it is still the READY item: in the middle of a
			-- purchase the answer may or may not include what is being bought
			if B.row ~= row or B.state ~= "ARMED" or (B.listing and B.listing.override) then return end
			ReadListings(row)
			B.Arm(row)
		end,
	}, true)
	Q.Pump()
end

-- The only place a purchase is made. Must run from a key press or click.
-- Every press either buys, starts a scan, or says why it did neither.
function B.Press()
	if not ns.ahOpen then return end
	B.lastTouch = Now()
	ns.Resume()
	local state = B.state
	if state == "ARMED" then
		local row, L = B.row, B.listing
		if not row or not L then return B.Advance() end
		-- Never buy on material prices older than the re-pricing interval.
		-- They are normally refreshed well before that, so this only stops a
		-- press when the refresh could not run; a pass for other items does
		-- not get in the way.
		local stale = ns.StaleMats(ns.MatsNeeded({ row }), ns.db.matSecs or 120)
		if #stale > 0 then
			ns.PrioritizeMats(stale)
			local names, missed = {}, false
			for i = 1, #stale do
				local m = ns.sdb.mats[stale[i]]
				if m and m.misses then missed = true end
				names[#names + 1] = ns.MatName(stale[i])
			end
			local list = table.concat(names, ", ")
			Debug("press: %s not fresh, asking again%s", list, missed and " (no price in the last answers)" or "")
			if missed then
				ns.Notice("No fresh price for " .. list .. ": the auction house gave none in its last answers. "
					.. "Not buying on the old price - asking again.", 5)
			else
				ns.Notice("Re-pricing this item's materials first - one moment.", 3)
			end
			return
		end
		ns.Reprice(row) -- limits or material prices may have changed since arming
		if not L.override and (L.price > row.maxPrice or ns.IsJump(L.price, row.refPrice)) then
			return B.Arm(row)
		end
		local money = (GetMoney and GetMoney()) or 0
		if money - L.price < (ns.db.reserve or 0) then
			B.state = "NOMONEY"
			ns.Refresh()
			return
		end
		B.state = "BUYING"
		B.sentAt = Now()
		-- kept for its answer, even one that comes after we stop waiting
		for id, b in pairs(B.bids) do
			if Now() - b.at > 120 then B.bids[id] = nil end
		end
		local bid = { id = L.id, row = row, L = L, at = Now() }
		TraceStart(bid)
		B.bid, B.bids[L.id] = bid, bid
		Debug("buy: %s auction %s for %d (value %.0f, most %.0f)", ns.RowName(row), tostring(L.id), L.price,
			row.value or 0, row.maxPrice or 0)
		local ok, err = pcall(C_AuctionHouse.PlaceBid, L.id, L.price)
		if not ok then
			B.state = "ARMED"
			B.bid, B.bids[L.id] = nil, nil
			Print("The purchase call failed: " .. tostring(err))
		end
		ns.Refresh()
	elseif state == "NOMONEY" then
		if B.row then B.Arm(B.row) end
	elseif state == "IDLE" then
		if S.scanning then
			ns.Notice("Nothing to buy yet - the scan is still running.", 3)
		else
			ns.StartScan()
		end
	elseif state == "DONE" then
		-- Nothing is armed, so the key means "look again".
		local ago = Now() - (S.lastScanEnd or -100)
		if S.scanning then
			ns.Notice("Nothing to buy yet - the scan is still running.", 3)
		elseif ago < 5 then
			ns.Notice(string.format("Nothing to buy right now. Scanned %d s ago - press again in a moment to rescan.", floor(ago)), 4)
		else
			ns.StartScan()
		end
	elseif state == "SEARCHING" then
		ns.Notice("Checking the live listings first - one moment.", 3)
	elseif state == "BUYING" then
		ns.Notice("Waiting for the auction house to confirm the purchase.", 3)
	else
		-- JUMP, CHECK and OVER: stopped on purpose, the key alone never continues.
		ns.Notice("Buying is stopped here on purpose: click Accept or Skip.", 4)
	end
end

-- What a purchase leaves behind: the session totals, the purchase log (for
-- the statistics, the disenchant window and when to sell), and the price
-- paid for this kind of item.
local function RecordPurchase(row, L)
	S.session.count = S.session.count + 1
	S.session.spent = S.session.spent + L.price
	S.session.value = S.session.value + (row.value or 0)
	local log = ns.db.log
	log[#log + 1] = {
		t = time(), item = L.link or ns.RowName(row), price = L.price, value = row.value or 0,
		accepted = L.override and true or nil, -- bought by hand over the limit
		id = row.id, bk = row.bkey, sc = ns.scope, salv = ns.db.salvager and true or nil,
		q = row.quality, kind = row.kind, ilvl = row.ilvl,
		mp = ns.MatSnapshot(row.quality, row.kind, row.ilvl), -- material prices at the time
		ask = ns.MatSnapshot(row.quality, row.kind, row.ilvl, nil, ns.SellPrice), -- their lowest asks (ns.Sell)
		prev = ns.LastPaid(row.bkey),          -- the last price paid for this kind before this one
	}
	while #log > 3000 do table.remove(log, 1) end
	if row.bkey then S.paid[row.bkey] = { price = L.price, t = time() } end
	row.bought = row.bought + 1
	row.boughtAt = Now()
	row.refPrice = L.price
	ns.HotTouch(row, 2) -- bought counts for more than seen
	local mem = Memory(row.ks, true)
	mem.ref, mem.t = L.price, Now()
end

local function DropListing(row, auctionID)
	local list = row and row.listings
	if not list then return end
	for i = #list, 1, -1 do
		if list[i].id == auctionID then table.remove(list, i) end
	end
end

function B.OnPurchased(auctionID)
	local bid = auctionID and B.bids[auctionID]
	local row, L = B.row, B.listing
	if B.state ~= "BUYING" or not row or not L or (auctionID and L.id ~= auctionID) then
		-- The answer to a purchase we had stopped waiting for (or that an
		-- error meant for an earlier one was taken for): still a purchase,
		-- recorded as one, and not a failure. Were it the READY listing, the
		-- next one is armed instead.
		if bid and not bid.bought then
			bid.done, bid.bought = true, true
			local r = bid.row
			if bid.failed and (r.fail or 0) > 0 then r.fail = r.fail - 1 end
			if bid.missed and (r.missed or 0) > 0 then r.missed = r.missed - 1 end
			Debug("bought late: %s for %d (auction %s), %.1f s after the press; the client: %s",
				ns.RowName(bid.row), bid.L.price, tostring(auctionID), Now() - bid.at, TraceText(bid))
			RecordPurchase(bid.row, bid.L)
			DropListing(bid.row, auctionID)
			if B.state == "ARMED" and B.row == bid.row and B.listing and B.listing.id == auctionID then
				B.Arm(B.row)
			end
			S.needSort = true
			ns.Refresh()
		end
		return
	end
	if bid then bid.done, bid.bought = true, true end
	Debug("bought: %s for %d (auction %s) after %.2f s; the client: %s", ns.RowName(row), L.price,
		tostring(auctionID), Now() - (B.sentAt or Now()), TraceText(bid))
	RecordPurchase(row, L)
	row.fail = 0
	B.lastTouch = Now()
	B.gapUntil = Now() + GAP -- the moment for scan work: well before your next press
	L.qty = (L.qty or 1) - 1
	if L.qty <= 0 and row.listings then
		for i = 1, #row.listings do
			if row.listings[i] == L then
				table.remove(row.listings, i)
				break
			end
		end
	end
	-- The row now costs what its next listing costs. Re-sort on that, and go
	-- on with whatever is best now, which may be a different item.
	local nextL = row.listings and row.listings[1]
	if nextL then row.shownPrice = nextL.price end
	-- A row you clicked was your pick for one purchase; after it, the order
	-- of the list decides again.
	S.needSort = true
	B.hops = 0
	B.Advance()
end

function B.OnError(err)
	if B.state ~= "BUYING" then return end
	local row, L = B.row, B.listing
	local bid = B.bid
	if bid then bid.done = true end
	Debug("purchase error %s on auction %s after %.2f s; the client: %s", tostring(err), tostring(L and L.id),
		Now() - (B.sentAt or Now()), TraceText(bid))
	if err == EnumValue("AuctionHouseError", "NotEnoughMoney", 0) then
		B.state = "NOMONEY"
		ns.Refresh()
		return
	end
	if err == EnumValue("AuctionHouseError", "IsBusy", 7) or err == EnumValue("AuctionHouseError", "Unavailable", 8) then
		B.state = "ARMED" -- nothing was bought; the same listing can be tried again
		ns.Refresh()
		return
	end
	-- Anything else means this listing is no longer what we saw (usually
	-- already sold). Read the item again and carry on from live data.
	if not row then return B.Advance() end
	row.fail = row.fail + 1
	row.missed = (row.missed or 0) + 1
	if bid then bid.failed, bid.missed = true, true end -- undone should it complete after all
	if row.fail >= 3 then
		row.alive, row.status = false, "error"
		return B.Advance()
	end
	Research(row)
end

-- The game refused a call of ours: it lets only a key press or click buy.
-- Nothing went out, so the same listing stays READY.
function B.OnBlocked(fn)
	if B.state ~= "BUYING" or not tostring(fn):find("PlaceBid", 1, true) then return end
	local bid = B.bid
	if bid then
		bid.done = true
		B.bids[bid.id] = nil
	end
	B.state = "ARMED"
	ns.Notice("The game did not let that purchase through: it lets only a key press or a click buy. Press Buy again.", 4)
	ns.Refresh()
end

function B.Skip()
	if B.state == "BUYING" or not B.row then return end
	local row = B.row
	local wasOver = (B.state == "OVER")
	local price = (B.listing and B.listing.price) or row.shownPrice
	Debug("skip: %s at %s (%s)", ns.RowName(row), tostring(price), string.lower(B.state))
	row.alive, row.status = false, wasOver and "over" or "skipped"
	if price and not wasOver then
		local mem = Memory(row.ks, true)
		mem.skipAt, mem.t, mem.row, mem.visit = price, Now(), row, ns.visitAt
		row.skipAt = price
	end
	Q.Clear("search")
	B.Advance()
end

function B.Accept()
	if B.row and (B.state == "OVER" or B.state == "CHECK" or B.state == "JUMP") then
		Debug("accept: %s at %s (%s)", ns.RowName(B.row), tostring(B.listing and B.listing.price), string.lower(B.state))
	end
	if B.state == "OVER" and B.row and B.listing then
		-- An exception for this one listing only; the next one asks again.
		B.listing.override = true
		B.state, B.armedAt = "ARMED", Now()
		ns.Refresh()
		return
	end
	if B.state == "CHECK" and B.row then
		ns.db.trusted[B.row.id] = true
		return B.Arm(B.row) -- a price jump, if any, is still asked about
	end
	if B.state ~= "JUMP" or not B.row or not B.listing then return end
	B.row.refPrice = B.listing.price
	local mem = Memory(B.row.ks, true)
	mem.ref, mem.t = B.listing.price, Now()
	B.row.status = "ready"
	B.state, B.armedAt = "ARMED", Now()
	ns.Refresh()
end

-- Clicking a row is an explicit choice, so it overrides an earlier skip.
function B.Select(row)
	if not row then return end
	ns.Resume()
	if B.state == "BUYING" then
		ns.Notice("One moment - a purchase is being confirmed.", 3)
		return
	end
	B.picked = row
	row.alive, row.fail = true, 0
	row.skipAt = nil
	local mem = Memory(row.ks)
	if mem then mem.skipAt = nil end
	if row.status ~= "ready" then row.status = "new" end
	B.Target(row)
end

----------------------------------------------------------------------
-- Status line and tooltip text
----------------------------------------------------------------------

-- The line next to Accept and Skip, under the item being bought: what they
-- do now. Also whether the buyer is asking (Accept is shown only then).
function ns.AskText()
	local row, L, state = B.row, B.listing, B.state
	if not row then return "", false end
	if state == "JUMP" and L then
		local from = row.jumpFrom or row.refPrice or 0
		local pct = (from > 0) and floor((L.price / from - 1) * 100 + 0.5) or 0
		return string.format("Up %d%% on the last one you paid: Accept buys it anyway, Skip moves on.", pct), true
	elseif state == "OVER" and L then
		local _, why = ns.WhyNot(row, L.price)
		return string.format("Not bought: %s. Accept buys this one anyway, Skip moves on.", why or "it does not pass your limits"), true
	elseif state == "CHECK" then
		return string.format("%d under your limit is unusual - sure it can be disenchanted? Accept buys, Skip moves on.", ns.Buyable(row)), true
	end
	return "Skip passes on it for now. Right-click any row to skip or ignore it.", false
end

function ns.StatusText()
	if not ns.ahOpen then return "Open the auction house." end
	local row, L = B.row, B.listing
	local state = B.state
	-- A scan runs behind whatever you are doing; you can keep buying.
	local behind = S.scanning and "  |cff808080(scan running in the background)|r" or ""
	if ns.MatPass.left > 0 then behind = "  |cff808080(re-pricing materials)|r" end
	if ns.Paused() then
		local left = floor(max(0, PAUSE_SECONDS - (Now() - ns.userAt)) + 0.999)
		if state == "IDLE" or state == "DONE" then
			return string.format("|cffffd200Paused|r while the auction house is being searched (by you or another addon), so its results are not overwritten. Carries on %d s after the last search - or press Buy or Scan.", left)
		end
		behind = string.format("  |cff808080(paused while you search: %d s)|r", left)
	end
	if (state == "IDLE" or state == "DONE") and S.scanning then
		if S.kind == "watch" then
			return string.format("Auto refresh: quick check of %d watched items...", S.watchCount or 0)
		end
		local lead = S.auto and "Auto refresh: " or ""
		if S.phase == "mats" then
			return string.format("%spricing materials... %d to go", lead, S.matsLeft or 0)
		end
		local n, list = 0, S.rows
		for i = 1, #list do
			if list[i].alive then n = n + 1 end
		end
		return string.format("%sreading all listings... %d candidates so far", lead, n)
	end
	if state == "SEARCHING" then
		return "Checking live listings: " .. ns.RowName(row) .. behind
	elseif state == "ARMED" and row and L then
		local delta, pct, grade = ns.PriceChange(row, L.price)
		local change = ns.ChangeText(delta, pct, grade, true)
		if change ~= "" then change = ", " .. change end
		local salv = ""
		if ns.NeedsSalvager(row, L.price) then
			salv = "  |cff40d0ffbuyable only with the Salvager|r"
		elseif row.plainValue and row.plainValue < (row.value or 0) then
			salv = "  |cff40d0ff+" .. ns.PlainMoney(row.value - row.plainValue) .. " of it from the Salvager|r"
		end
		return string.format("|cff40ff40READY|r  %s for %s%s  (worth %s, profit %s)%s%s",
			ns.RowName(row), ns.Money(L.price), change, ns.Money(row.value), ns.Money((row.value or 0) - L.price), salv, behind)
	elseif state == "BUYING" then
		return "Buying..." .. behind
	elseif state == "JUMP" and row and L then
		local from = row.jumpFrom or row.refPrice or 0
		local pct = (from > 0) and floor((L.price / from - 1) * 100 + 0.5) or 0
		return string.format("|cffff9020STOPPED - price jump|r  %s: %s -> %s (+%d%%). Still %s profit. Accept or Skip.",
			ns.RowName(row), ns.Money(from), ns.Money(L.price), pct, ns.Money((row.value or 0) - L.price))
	elseif state == "OVER" and row and L then
		local _, why = ns.WhyNot(row, L.price)
		return string.format("|cffff9020Not bought|r  %s: %s. Accept buys this one anyway, Skip moves on.",
			ns.RowName(row), why or "it does not pass your limits")
	elseif state == "CHECK" and row and L then
		return string.format("|cffff9020STOPPED - check this item|r  %d x %s under your limit is unusual. Sure it can be disenchanted? Accept, or right-click the row to ignore it.",
			ns.Buyable(row), ns.RowName(row))
	elseif state == "NOMONEY" then
		return "|cffff4040Not enough gold|r for the next purchase (reserve " .. ns.Money(ns.db.reserve or 0) .. ")."
	elseif state == "DONE" then
		local near = 0
		for i = 1, #S.rows do
			if S.rows[i].near then near = near + 1 end
		end
		local tail = (near > 0) and string.format(" %d more are worth more than they cost but below your margin (greyed): lower Min margin, or click one.", near) or ""
		local again
		if ns.db.auto then
			local wait = max(0, ns.db.autoSecs - (Now() - (S.lastPassEnd or Now())))
			again = string.format(" Next check in %d s.", floor(wait + 0.5))
		else
			again = " Press Buy or Scan to look again."
		end
		return "Nothing under your limits right now." .. tail .. again
	end
	return "Press Scan, or your buy key, to start."
end

function ns.LimitsText()
	local db = ns.db
	local t = string.format("Values are after the %d%% AH cut", db.cut)
	if ns.Confirming() and db.jumpPct > 0 then
		t = t .. string.format(", %s on +%d%% jump", db.jumpAction, db.jumpPct)
	end
	if db.salvager then t = t .. ", as if at an Arcane Salvager" end
	-- how old the material prices behind the list are
	local ids = ns.MatsNeededCached()
	if ns.MatPass.left > 0 then
		t = t .. ", re-pricing materials..."
	elseif #ids > 0 then
		local age = ns.MatsAge(ids)
		local text = (age < 60) and (age .. " s") or (floor(age / 60) .. " min")
		local late = age > 3 * (db.matSecs or 120)
		-- short: the line is cut off, not wrapped; hovering it explains
		local depth = db.depth or 1
		t = t .. ((depth <= 1) and ", materials: lowest ask, " or (", materials: " .. depth .. " units deep, "))
			.. (late and "|cffff6060" or "") .. text .. " ago" .. (late and "|r" or "")
	end
	if db.maxItemPrice > 0 then t = t .. ", cap " .. ns.Money(db.maxItemPrice) end
	return t
end

-- For the tooltip of that line: how material prices are taken, then each
-- material behind the list (every priced one when nothing is listed) as
-- { name, price and how it was taken, colour of the right side }.
function ns.MatLines()
	local db = ns.db
	local depth = db.depth or 1
	local rule = (depth <= 1) and "Each material is worth its lowest asking price on the auction house"
		or ("Each material is worth the price " .. depth .. " units into its market")
	if db.conservative then rule = rule .. ", or its median over the last hours when that is lower (/des conservative)" end
	rule = rule .. ". The values in the list take the " .. (db.cut or 5) .. "% cut off these. Every visit to the auction house prices them all first, "
		.. "then the ones behind the list again every " .. (db.matSecs or 120) .. " s; nothing is bought on older ones."
	local ids = ns.MatsNeededCached()
	if #ids == 0 then
		ids = {}
		for i = 1, #ns.MAT_ORDER do
			local m = ns.sdb.mats[ns.MAT_ORDER[i]]
			if m and (m.price or m.manual) then ids[#ids + 1] = ns.MAT_ORDER[i] end
		end
	end
	local rows, now = {}, time()
	for i = 1, #ids do
		local id = ids[i]
		local p, own = ns.MatPrice(id), ns.RawMatPrice(id)
		local _, long = ns.MatBasis(id)
		if p and (not own or p > own + 0.5) then
			long = ns.LESSER_TO_GREATER[id] and "a third of a greater essence" or "three lesser essences"
		end
		local m = ns.sdb.mats[id]
		local due = not (m and m.manual) and (now - ((m and (m.checked or m.t)) or 0)) >= (db.matSecs or 120)
		rows[#rows + 1] = { ns.MatName(id), (p and ns.Money(p) or "no price") .. "  " .. long,
			(due or (m and m.misses)) and "ffff9020" or "ffffffff" }
	end
	return rule, rows
end

-- The material prices kept with a purchase: "  [Large Brilliant Shard 2g 59s]".
-- Only the likely results (1% chance or more).
function ns.SnapshotText(e, brackets)
	if not e.mp or not e.q then return "" end
	local b = ns.Bracket(e.q, e.kind, e.ilvl)
	local parts = {}
	if b then
		for i = 1, #b.drops do
			local d = b.drops[i]
			if d.chance >= 0.01 and e.mp[d.mat] then
				parts[#parts + 1] = ns.MatName(d.mat) .. " " .. ns.PlainMoney(e.mp[d.mat])
			end
		end
	end
	if #parts == 0 then return "" end
	local text = table.concat(parts, ", ")
	return brackets and ("  |cff9d9d9d[" .. text .. "]|r") or text
end

-- One line on how current the list can be here: query speed, quick checks,
-- full scans.
function ns.TimingText()
	local t, db = ns.timing, ns.db
	local parts = {}
	if t.avg then parts[#parts + 1] = string.format("queries %.1f s", t.avg) end
	if S.noKeySearch then
		parts[#parts + 1] = "|cffff9020quick checks not supported here: full scans only|r"
	elseif t.watch then
		parts[#parts + 1] = string.format("quick check %d items in %.0f s%s", t.watch.items, t.watch.took,
			db.auto and (", every " .. db.autoSecs .. " s") or "")
	elseif S.keySearchWorked == nil and db.auto then
		parts[#parts + 1] = "quick checks not tried yet"
	end
	if t.full then
		parts[#parts + 1] = string.format("full scan %.0f s (%d pages)%s", t.full.took, t.full.pages,
			db.auto and (", every " .. ((db.fullSecs >= 120) and (floor(db.fullSecs / 60) .. " min") or (db.fullSecs .. " s"))) or "")
	end
	if t.timeouts > 0 then parts[#parts + 1] = t.timeouts .. " timeouts" end
	if #parts == 0 then return nil end
	return table.concat(parts, "  -  ")
end

function ns.SessionText()
	local s = S.session
	if s.count == 0 then return "Session: nothing bought yet" end
	return string.format("Session: %d bought for %s, expected value %s, expected profit %s",
		s.count, ns.Money(s.spent), ns.Money(s.value), ns.Money(s.value - s.spent))
end

-- Lines of { left, right } describing how a row's value is made up.
function ns.Breakdown(row)
	local lines = {}
	if not row.bracket then return lines end
	for i = 1, #row.bracket.drops do
		local d = row.bracket.drops[i]
		local p = ns.MatPrice(d.mat)
		local own = ns.RawMatPrice(d.mat)
		local qty = (d.min == d.max) and tostring(d.min) or (d.min .. "-" .. d.max)
		local right = p and (ns.Money(p) .. " each") or "no price"
		if p and (not own or p > own + 0.5) then
			-- valued through the other form of the essence, not its own listings
			right = right .. (ns.LESSER_TO_GREATER[d.mat] and " (1/3 greater)" or " (3x lesser)")
		elseif p then
			-- anything but a fresh lowest ask says so: median, by hand, no answer
			local basis = ns.MatBasis(d.mat)
			if basis then right = right .. " (" .. basis .. ")" end
		end
		if not ns.Counts(d) then right = "long shot, not counted" end
		if ns.SalvagerFactor(row.quality, d, true, row.kind) > 1 then
			qty = qty .. string.format(" (%d-%d at a Salvager)", d.min, d.max + 1)
		end
		lines[#lines + 1] = {
			string.format("%s%% %s x%s", tostring(floor(d.chance * 1000 + 0.5) / 10), ns.MatName(d.mat), qty),
			right,
		}
	end
	lines[#lines + 1] = { "Expected value after " .. ns.db.cut .. "% cut", ns.Money(row.value) }
	local plain, salv = row.plainValue or row.value, row.salvValue or row.value
	if plain and salv and salv > plain then
		if ns.db.salvager then
			lines[#lines + 1] = { "Without the Arcane Salvager", ns.Money(plain) }
		else
			lines[#lines + 1] = { "At an Arcane Salvager", ns.Money(salv) }
		end
	else
		lines[#lines + 1] = { "Arcane Salvager", "no gain: shards come one at a time" }
	end
	lines[#lines + 1] = { "Most this addon will pay", ns.Money(row.maxPrice) }
	return lines
end

----------------------------------------------------------------------
-- Slash commands
----------------------------------------------------------------------

local function OnOff(v)
	return v and "on" or "off"
end

local function ItemIDFromText(text)
	if not text then return nil end
	local id = text:match("item:(%d+)") or text:match("^%s*(%d+)%s*$")
	return id and tonumber(id) or nil
end

local function PrintMats()
	Print(string.format("Material prices (used / today / median), taken %s:",
		(ns.db.depth or 1) <= 1 and "at the lowest asking price" or (ns.db.depth .. " units into the market")))
	for i = 1, #ns.MAT_ORDER do
		local id = ns.MAT_ORDER[i]
		local used, cur, med = ns.RawMatPrice(id)
		local _, how = ns.MatBasis(id)
		if used or cur then
			local eff = ns.MatPrice(id)
			local line = string.format("  %s: %s / %s / %s - %s", ns.MatName(id), ns.Money(used), ns.Money(cur), med and ns.Money(med) or "-", how)
			if eff and used and eff > used + 0.5 then line = line .. " -> " .. ns.Money(eff) .. " via essence conversion" end
			print(line)
		else
			print("  " .. ns.MatName(id) .. ": " .. how)
		end
	end
end

local function PrintHelp()
	Print("v" .. ns.version .. " commands:")
	print("  /des - show or hide the window      /des scan - scan now (/des scan mats re-prices materials)")
	print("  /des margin 10 - smallest expected profit as a % of the price (also in the window)")
	print("  /des minprofit 1s - smallest expected profit per item")
	print("  /des auto on||off||30 - auto refresh, and seconds between quick checks; /des full 120 - full scans")
	print("  /des hot - the index of recurring profitable items (/des hot clear); /des sound on||off")
	print("  /des cap 50s - never pay more than this per item (0 = off)")
	print("  /des confirm auto||always||never - when buying stops to ask (auto: only while no minimum is set)")
	print("  /des jump 25 - with confirmations on: stop when a price is this % above the last one (0 = off)")
	print("  /des jumpmode stop||skip - wait for you, or skip the item by itself")
	print("  /des reserve 5g - gold the addon will not spend")
	print("  /des cut 5, /des depth 1, /des conservative on||off, /des convert on||off")
	print("  /des matrefresh 120 - re-price the materials in use at least this often (seconds)")
	print("  /des longshots on||off - count drops under 1% chance, such as the Nexus Crystal from blues")
	print("  /des salvager on||off - buy as if you disenchant at an Arcane Salvager (the Salvager column shows that profit either way)")
	print("  /des salvager warn on||off - a warning when Boosted Disenchanting, the Salvager's buff, ends")
	print("  /des panel - show or hide the latest purchases under the list")
	print("  /des de - the disenchant window; /des dekey N sets its key")
	print("  /des minimap - show or hide the minimap button")
	print("  /des tooltip on||off - what an item disenchants into, and for how much, on its tooltip")
	print("  /des timing - how fast the auction house answers, quick checks and full scans")
	print("  /des keep||unkeep <item> - never offer an item for disenchanting, or offer it again")
	print("  /des stats - profit statistics from what your disenchants really gave (/des stats chat for a summary)")
	print("  /des sell - when to sell: what you bought and have not disenchanted, then and now, and prices by hour (/des sell chat)")
	print("  /des alert 10 50s - alert when those are worth 10% and 50s more than when bought (/des alert off)")
	print("  /des quality green||blue||epic on||off      /des sort profit||roi")
	print("  /des key F - bind the buy key while the window is open (/des key none)")
	print("  /des mats - material prices and how each was taken      /des price <item link or id> 12s||clear")
	print("  /des ignored - what you skipped or ignored, to undo it; /des ignore||unignore <item link or id>")
	print("  /des log - what was paid for the last 15 purchases (/des log 50 for more)")
	print("  /des bulk 5 - ask before buying an item with this many copies under the limit (0 = off)")
	print("  /des near on||off - also list, greyed, items under their value but over your limit")
	print("  /des forget - forget the prices you paid, accepted or skipped this hour")
	print("  /des debug on||off - the log of what the auction house answers, kept in SavedVariables/DESniper.lua (/des debug dump, clear)")
end

local function PrintSettings()
	local db = ns.db
	Print(string.format("Min margin %d%%, min profit %s. %s.", db.minMargin, ns.Money(db.minProfit), ns.LimitsText()))
	print(string.format("  cut %d%%, depth %d, conservative %s, convert %s, reserve %s, key %s",
		db.cut, db.depth, OnOff(db.conservative), OnOff(db.convert), ns.Money(db.reserve), db.key or "none"))
	print(string.format("  materials re-priced every %d s, long shots %s, Arcane Salvager %s (warning when its buff ends %s)",
		db.matSecs, OnOff(db.longshots), OnOff(db.salvager), OnOff(db.salvagerWarn)))
	print(string.format("  auto refresh %s (quick check every %d s, full scan at most every %d s), sound %s",
		OnOff(db.auto), db.autoSecs, db.fullSecs, OnOff(db.sound)))
	print(string.format("  confirmations %s (%s now), disenchant results on item tooltips %s",
		db.confirm or "auto", ns.Confirming() and "asking" or "not asking", OnOff(db.tooltip)))
	print("  " .. (ns.Sell and ns.Sell.AlertText() or ""))
end

local QUALITY_WORD = { green = 2, uncommon = 2, blue = 3, rare = 3, epic = 4, purple = 4 }

function ns.Slash(msg)
	msg = msg or ""
	local cmd, rest = msg:match("^%s*(%S*)%s*(.-)%s*$")
	cmd = string.lower(cmd or "")
	local db = ns.db

	local function setNumber(field, label, lo, hi)
		local n = tonumber(rest)
		if not n or n < lo or n > hi then
			Print(string.format("%s must be a number from %d to %d (now %s).", label, lo, hi, tostring(db[field])))
			return
		end
		db[field] = n
		Print(label .. " set to " .. n .. ".")
	end

	local function setMoney(field, label)
		local c = ns.ParseMoney(rest)
		if not c then
			Print(label .. ": give an amount like 1g 20s, 45s or 150c (now " .. ns.Money(db[field]) .. ").")
			return
		end
		db[field] = c
		Print(label .. " set to " .. ns.Money(c) .. ".")
	end

	local function setFlag(field, label)
		local v = string.lower(rest)
		if v == "on" then db[field] = true elseif v == "off" then db[field] = false else db[field] = not db[field] end
		Print(label .. " " .. OnOff(db[field]) .. ".")
	end

	if cmd == "" then
		if ns.UI and ns.UI.Toggle then ns.UI.Toggle() end
		return
	elseif cmd == "help" or cmd == "?" then
		PrintHelp()
		return
	elseif cmd == "scan" then
		ns.StartScan(string.lower(rest) == "mats")
	elseif cmd == "margin" then
		setNumber("minMargin", "Min margin %", 0, 1000)
	elseif cmd == "max" then
		-- the 0.1 way of saying the same thing
		local n = tonumber(rest)
		if n and n >= 1 and n <= 100 then
			db.minMargin = max(floor((100 / n - 1) * 100 + 0.5), 0)
			Print(string.format("Paying up to %d%% of value is a minimum margin of %d%%. Use /des margin from now on.", n, db.minMargin))
		else
			Print("Use /des margin 10 (expected profit as a percentage of the price).")
		end
	elseif cmd == "auto" then
		local v = string.lower(rest)
		local n = tonumber(v)
		if n then
			db.autoSecs = max(floor(n), 10)
			db.auto = true
		elseif v == "on" then
			db.auto = true
		elseif v == "off" then
			db.auto = false
		else
			db.auto = not db.auto
		end
		if db.auto then
			Print(string.format("Auto refresh on: quick check every %d s, full scan at most every %d s (/des full).", db.autoSecs, db.fullSecs))
		else
			Print("Auto refresh off.")
		end
	elseif cmd == "full" then
		setNumber("fullSecs", "Full scan interval (seconds)", 30, 3600)
	elseif cmd == "sound" then
		setFlag("sound", "Sound on a new deal")
	elseif cmd == "hot" then
		if string.lower(rest) == "clear" then
			ns.sdb.hot = {}
			Print("Index of recurring items cleared.")
		else
			local list = ns.HotSorted()
			Print(#list .. " recurring items in the index" .. ((#list > 0) and ", most frequent first:" or "."))
			for i = 1, min(#list, 15) do
				local e = list[i].e
				print(string.format("  %s (ilvl %s) - seen profitable %d times", e.n or ("item:" .. e.id), tostring(e.il), e.hits or 0))
			end
		end
		return
	elseif cmd == "minprofit" then
		setMoney("minProfit", "Min profit")
	elseif cmd == "cap" then
		setMoney("maxItemPrice", "Price cap")
	elseif cmd == "jump" then
		setNumber("jumpPct", "Jump %", 0, 1000)
	elseif cmd == "jumpmode" then
		local v = string.lower(rest)
		if v == "stop" or v == "skip" then
			db.jumpAction = v
			Print("On a price jump the addon will " .. v .. ".")
		else
			Print("Use /des jumpmode stop or /des jumpmode skip (now " .. db.jumpAction .. ").")
		end
	elseif cmd == "reserve" then
		setMoney("reserve", "Reserve")
	elseif cmd == "cut" then
		setNumber("cut", "AH cut %", 0, 50)
	elseif cmd == "depth" then
		setNumber("depth", "Material depth", 1, 1000)
		Print("1 values a material at its lowest asking price. Shift-click Scan to re-price now.")
	elseif cmd == "matrefresh" then
		setNumber("matSecs", "Material re-pricing (seconds)", 30, 3600)
	elseif cmd == "longshots" then
		setFlag("longshots", "Counting drops under 1% chance")
	elseif cmd == "panel" then
		setFlag("showLog", "Latest purchases panel")
		if ns.UI and ns.UI.Layout then ns.UI.Layout() end
		return
	elseif cmd == "salvager" then
		local v = string.lower(rest)
		local word, arg = string.match(v, "^(%a+)%s*(%a*)$")
		if word == "warn" or word == "warning" then
			if arg == "on" then db.salvagerWarn = true elseif arg == "off" then db.salvagerWarn = false else db.salvagerWarn = not db.salvagerWarn end
			if db.salvagerWarn then
				Print("When Boosted Disenchanting, the Arcane Salvager's buff, ends while you still have items to disenchant, a warning in the middle of the screen says so; with nothing left, a line in chat.")
			else
				Print("No warning when Boosted Disenchanting ends. /des salvager warn on brings it back.")
			end
			return
		end
		local n = tonumber(v)
		if n or v == "on" then
			db.salvager = true
		elseif v == "off" then
			db.salvager = false
		else
			db.salvager = not db.salvager
		end
		ns.ApplyLimits()
		if db.salvager then
			Print(string.format("Buying as if you disenchant at an Arcane Salvager: each stack of dust or essence from a green item counts a little larger, by what disenchants there gave: armor and weapons apart, your own once you have %d of a kind, the author's before that (/des stats says which). Blue and epic items gain nothing.", ns.SALVAGER_ENOUGH))
			Print(ns.SalvagerNow())
			if n then Print("There is no % to set any more: the bonus comes from what disenchants there gave (/des stats).") end
		else
			Print("Buying as if you disenchant anywhere. The Salvager column still shows what each item makes at one.")
		end
	elseif cmd == "confirm" then
		local v = string.lower(rest)
		if v == "auto" or v == "always" or v == "never" then
			db.confirm = v
		elseif v ~= "" then
			Print("Use /des confirm auto, always or never.")
			return
		end
		if db.confirm == "auto" then
			Print("Confirmations: auto - buying only stops to ask while no minimum margin or profit is set. Right now it " .. (ns.Confirming() and "asks." or "does not ask."))
		elseif db.confirm == "always" then
			Print("Confirmations: always - buying stops to ask on a price jump or an unusually plentiful item.")
		else
			Print("Confirmations: never.")
		end
	elseif cmd == "bulk" then
		setNumber("bulk", "Bulk check", 0, 1000)
	elseif cmd == "near" then
		setFlag("near", "Listing near misses")
		Print("Scan again to apply.")
	elseif cmd == "untrust" then
		local id = ItemIDFromText(rest)
		if id then
			db.trusted[id] = nil
			Print("Item " .. id .. " will be asked about again.")
		else
			Print("Use /des untrust <item link or id>.")
		end
	elseif cmd == "conservative" then
		setFlag("conservative", "Conservative material prices")
	elseif cmd == "convert" then
		setFlag("convert", "Essence conversion")
	elseif cmd == "sort" then
		local v = string.lower(rest)
		if v == "roi" or v == "margin" or v == "%" then v = "pct" end
		if SORT_FIELD[v] then
			db.sort, db.sortAsc = v, ns.SORT_DEFAULT_ASC[v] or false
			Print("Sorting by " .. v .. ". Clicking a column header does the same.")
		else
			Print("Use /des sort name, ilvl, price, value, profit or pct - or click a column header.")
		end
	elseif cmd == "quality" then
		local word, flag = rest:match("^(%S+)%s*(%S*)$")
		local q = word and QUALITY_WORD[string.lower(word)]
		if not q then
			Print("Use /des quality green||blue||epic on||off.")
		else
			flag = string.lower(flag or "")
			if flag == "on" then db.qualities[q] = true elseif flag == "off" then db.qualities[q] = false else db.qualities[q] = not db.qualities[q] end
			Print(word .. " items " .. OnOff(db.qualities[q]) .. ". Scan again to apply.")
		end
	elseif cmd == "key" then
		local k = rest ~= "" and string.upper(rest) or nil
		if k == "NONE" or k == "OFF" then k = nil end
		if k == nil and rest == "" then
			Print("Buy key: " .. (db.key or "none") .. ". Set one with /des key F")
		else
			db.key = k
			Print(k and ("Buy key set to " .. k .. " while the window is open.") or "Buy key removed.")
			if ns.UI and ns.UI.ApplyBinding then ns.UI.ApplyBinding() end
		end
	elseif cmd == "mats" then
		PrintMats()
		return
	elseif cmd == "price" then
		local idText, amount = rest:match("^(.-)%s+(%S+)$")
		local id = ItemIDFromText(idText or rest)
		if not id or not ns.MAT_NAME[id] then
			Print("Use /des price <material link or id> 12s, or ... clear.")
		elseif not amount or string.lower(amount) == "clear" then
			if ns.sdb.mats[id] then ns.sdb.mats[id].manual = nil end
			Print(ns.MatName(id) .. ": manual price cleared.")
		else
			local c = ns.ParseMoney(amount)
			if not c then
				Print("That amount was not understood. Try 12s or 1g 5s.")
			else
				ns.sdb.mats[id] = ns.sdb.mats[id] or {}
				ns.sdb.mats[id].manual = c
				Print(ns.MatName(id) .. " fixed at " .. ns.Money(c) .. ".")
			end
		end
	elseif cmd == "ignored" or cmd == "skipped" then
		if ns.UI and ns.UI.ToggleIgnored then ns.UI.ToggleIgnored() end
	elseif cmd == "ignore" or cmd == "unignore" then
		local id = ItemIDFromText(rest)
		if not id then
			Print("Use /des " .. cmd .. " <item link or id>, or /des ignored for the list.")
		elseif cmd == "ignore" then
			ns.IgnoreItem(id)
			Print(ns.ItemName(id) .. " will be ignored from now on. /des ignored lists what is ignored, to undo it.")
		else
			local name = ns.Unignore(id)
			Print(name and (name .. " is no longer ignored: it comes back with the next scan.")
				or (ns.ItemName(id) .. " was not ignored."))
		end
	elseif cmd == "debug" or cmd == "trace" then
		local arg = string.lower(rest or "")
		local log = db.debugLog or {}
		if arg == "dump" then
			Print("the last lines of the log:")
			for i = max(#log - 29, 1), #log do print("  " .. log[i]) end
		elseif arg == "clear" then
			db.debugLog = {}
			Print("Log emptied.")
		else
			if arg == "on" then
				db.debug = true
			elseif arg == "off" then
				db.debug = false
			else
				db.debug = not db.debug
			end
			Print("Log " .. OnOff(db.debug) .. " (" .. #log .. " lines). " .. (db.debug
				and "What DE Sniper asks the auction house and what comes back is kept in WTF/Account/<account>/SavedVariables/DESniper.lua, written when you log out or /reload. /des debug dump shows the last lines, /des debug clear empties it."
				or "/des debug on starts it again."))
		end
		return
	elseif cmd == "forget" then
		S.memory = {}
		for i = 1, #S.rows do S.rows[i].skipAt = nil end
		Print("Forgot this session's paid, accepted and skipped prices.")
	elseif cmd == "log" then
		-- What was actually paid, purchase by purchase.
		local log = db.log
		if #log == 0 then
			Print("No purchases recorded yet.")
			return
		end
		local n = min(max(floor(tonumber(rest) or 15), 1), #log)
		Print(string.format("Last %d of %d purchases - what was paid, and the expected disenchant value:", n, #log))
		for i = #log - n + 1, #log do
			local e = log[i]
			local when = (date and e.t) and date("%d %b %H:%M", e.t) or ""
			local delta, pct, grade = ns.ChangeGrade(e.price, e.prev)
			local change = ns.ChangeText(delta, pct, grade)
			print(string.format("  %s  %s  paid %s  (expected %s, profit %s)%s%s%s", when, tostring(e.item), ns.Money(e.price), ns.Money(e.value),
				ns.Money((e.value or 0) - e.price), (change ~= "") and ("  " .. change .. " on the one before") or "",
				e.accepted and "  - accepted by hand" or "", ns.SnapshotText(e, true)))
		end
		local top, over = log[1], 0
		for i = 1, #log do
			if log[i].price > top.price then top = log[i] end
			if log[i].price > log[i].value then over = over + 1 end
		end
		print(string.format("  Most ever paid for one item: %s for %s.", ns.Money(top.price), tostring(top.item)))
		if over == 0 then
			print("  No purchase cost more than its expected value.")
		else
			print(string.format("  %d purchase(s) cost more than their expected value.", over))
		end
		return
	elseif cmd == "timing" or cmd == "timings" then
		local t = ns.timing
		Print("How fast the auction house answers here (this session):")
		local kinds = { browse = "browse page", keys = "quick check batch", search = "item live check", mat = "material lookup",
			matkeys = "materials in one query" }
		for kind, label in pairs(kinds) do
			local k = t.kinds[kind]
			if k then print(string.format("  %s: %.2f s on average (%d answered)", label, k.avg, k.n)) end
		end
		print(string.format("  timeouts: %d of %d", t.timeouts, t.timeouts + t.answered))
		if t.full then
			print(string.format("  last full scan: %.1f s, %d pages, %d results, %s ago", t.full.took, t.full.pages, t.full.items, ns.Ago(Now() - t.full.at)))
		end
		if t.watch then
			print(string.format("  last quick check: %d items in %.1f s, %s ago", t.watch.items, t.watch.took, ns.Ago(Now() - t.watch.at)))
		end
		print("  quick checks: " .. (S.noKeySearch and "not supported by this client - full scans only"
			or (S.keySearchWorked and "working") or "not tried yet"))
		print("  materials: " .. (UseMatKeys() and "all in one query"
			or (((ns.db.depth or 1) > 1) and "one by one (depth over 1 needs their listings)")
			or "one by one (this client did not answer them in one query)"))
		return
	elseif cmd == "minimap" then
		setFlag("minimap", "Minimap button")
		if ns.Launcher then ns.Launcher.Apply() end
		return
	elseif cmd == "tooltip" or cmd == "tooltips" then
		setFlag("tooltip", "Disenchant results on item tooltips")
		return
	elseif cmd == "de" or cmd == "disenchant" then
		if ns.D then ns.D.Toggle() end
		return
	elseif cmd == "dekey" then
		local key = string.upper(rest)
		if key == "" or key == "OFF" or key == "NONE" then
			db.dekey = nil
			Print("Disenchant key removed; click the Disenchant button instead.")
		else
			db.dekey = key
			Print("Disenchant key: " .. key .. " (only while the disenchant window is open).")
		end
		if ns.D then ns.D.ApplyBinding() end
		return
	elseif cmd == "keep" or cmd == "unkeep" then
		local id = tonumber(rest:match("item:(%d+)") or rest:match("^(%d+)$") or "")
		if not id then
			local n = 0
			for k in pairs(db.keep) do
				n = n + 1
				print("  kept: " .. ns.MatName(k) .. " (" .. k .. ")")
			end
			Print(n == 0 and "No kept items. Right-click an item in the disenchant window to keep it." or "/des unkeep <item link or id> offers one again.")
			return
		end
		db.keep[id] = (cmd == "keep") and true or nil
		Print((cmd == "keep") and ("Kept " .. ns.MatName(id) .. ": never offered for disenchanting.") or ("Offering " .. ns.MatName(id) .. " for disenchanting again."))
		if ns.D then ns.D.Refresh() end
		return
	elseif cmd == "stats" and rest ~= "chat" then
		if ns.Stats then ns.Stats.Toggle() end
		return
	elseif cmd == "sell" or cmd == "selling" then
		if not ns.Sell then return end
		if string.lower(rest) == "chat" then
			ns.Sell.PrintLines()
		else
			ns.Sell.Toggle()
		end
		return
	elseif cmd == "alert" or cmd == "alerts" then
		if ns.Sell then ns.Sell.SlashAlert(rest) end
		return
	elseif cmd == "stats" or cmd == "session" then
		Print(ns.SessionText() .. ".")
		if cmd == "stats" and ns.Stats then ns.Stats.ChatSummary() end
		local spent, value = 0, 0
		for i = 1, #db.log do
			spent = spent + db.log[i].price
			value = value + db.log[i].value
		end
		print(string.format("  Logged: %d purchases, spent %s, expected value %s.", #db.log, ns.Money(spent), ns.Money(value)))
		return
	elseif cmd == "settings" or cmd == "config" then
		PrintSettings()
		return
	else
		PrintHelp()
		return
	end

	ns.ApplyLimits()
end

-- A changed limit applies at once to what is listed and to what is armed:
-- greyed rows that now pass become candidates, and the other way round.
function ns.ApplyLimits()
	S.ceiling, S.maxCeiling = {}, nil
	Classify(S.rows)
	local state = B.state
	if state == "ARMED" or state == "JUMP" or state == "CHECK" or state == "OVER" then
		if B.row then B.Arm(B.row) end
	elseif state == "DONE" and not S.scanning then
		B.Advance()
	end
	ns.Prune()
	S.needSort = true
	ns.Refresh()
end

----------------------------------------------------------------------
-- Events
----------------------------------------------------------------------

-- The log's first lines for a visit: the client, this version, and the
-- settings everything after depends on.
local function LogSession()
	local db = ns.db
	if not db.debug then return end
	local client = "?"
	if GetBuildInfo then
		local v, b, d, toc = GetBuildInfo()
		client = string.format("%s build %s (%s, interface %s)", tostring(v), tostring(b), tostring(d), tostring(toc))
	end
	Debug("== auction house opened %s - DE Sniper %s, client %s", date and date("%Y-%m-%d") or "?", ns.version, client)
	local q = {}
	for quality = 2, 4 do
		if db.qualities[quality] then q[#q + 1] = tostring(quality) end
	end
	Debug("settings: depth %d, conservative %s, convert %s, cut %d%%, materials every %d s, auto %s (quick %d s, full %d s), "
		.. "margin %d%%, min profit %d, cap %d, reserve %d, jump %d%% (%s), bulk %d, confirm %s, qualities %s, long shots %s, Salvager %s, "
		.. "sell alert %s",
		db.depth or 1, OnOff(db.conservative), OnOff(db.convert), db.cut or 5, db.matSecs or 120,
		OnOff(db.auto), db.autoSecs or 0, db.fullSecs or 0, db.minMargin or 0, db.minProfit or 0,
		db.maxItemPrice or 0, db.reserve or 0, db.jumpPct or 0, tostring(db.jumpAction), db.bulk or 0,
		tostring(db.confirm), table.concat(q, " "), OnOff(db.longshots),
		OnOff(db.salvager),
		((db.sellAlert or 0) > 0) and string.format("%s%% and %d", tostring(db.sellAlert), db.sellMin or 0) or "off")
end

-- Client events and stray answers go into the trace of whatever of ours is
-- waiting: the request in flight and the purchase not answered yet.
local function ClientNote(what)
	if Q.active then TraceAdd(Q.active, what) end
	local bid = B.bid
	if bid and not bid.done then TraceAdd(bid, what) end
end
ns.ClientNote = ClientNote

function ns.OnEvent(event, a1, a2)
	if event == "AUCTION_HOUSE_SHOW" then
		ns.ahOpen = true
		ns.openedAt = Now()
		ns.visitAt = time() -- prices taken since are this visit's (the selling alert waits for them)
		ns.MatPass.left = 0
		S.visitMats = nil -- the first scan prices every material first
		B.Reset()
		B.readySig = nil
		LogSession()
		if ns.UI and ns.UI.OnAuctionHouse then ns.UI.OnAuctionHouse(true) end
		if ns.Sell and ns.Sell.OnAuctionHouse then ns.Sell.OnAuctionHouse(true) end
		ns.Refresh()
		return
	elseif event == "AUCTION_HOUSE_CLOSED" then
		Debug("== auction house closed")
		ns.ahOpen = false
		S.visitMats = nil
		Q.Clear()
		Q.active = nil
		S.scanning, S.seen, S.done, S.used, S.recheck, S.announce = false, nil, nil, nil, nil, false
		ns.MatPass.left = 0
		S.pending = {}
		B.Reset()
		S.rows, S.byKey = {}, {} -- stale by the time the auction house is opened again
		if ns.UI and ns.UI.OnAuctionHouse then ns.UI.OnAuctionHouse(false) end
		ns.Refresh()
		return
	end

	if not ns.ahOpen then return end

	if event == "AUCTION_HOUSE_PURCHASE_COMPLETED" then
		B.OnPurchased(a1)
	elseif event == "AUCTION_HOUSE_SHOW_ERROR" then
		Debug("auction house error %s (buyer %s)", tostring(a1), tostring(B.state))
		B.OnError(a1)
	elseif event == "GET_ITEM_INFO_RECEIVED" or event == "ITEM_DATA_LOAD_RESULT" then
		OnItemInfo(a1, a2)
		if #S.rows > 0 then ns.Refresh() end -- names may have arrived
	elseif event == "ITEM_KEY_ITEM_INFO_RECEIVED" then
		if #S.rows > 0 then ns.Refresh() end
	elseif event == "AUCTION_HOUSE_THROTTLED_SYSTEM_READY" then
		ClientNote("ready")
		Q.Pump()
	elseif event == "AUCTION_HOUSE_THROTTLED_MESSAGE_QUEUED" then
		ClientNote("queued")
	elseif event == "AUCTION_HOUSE_THROTTLED_MESSAGE_SENT" then
		ClientNote("sent")
	elseif event == "AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED" then
		ClientNote("answered")
	elseif event == "AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED" then
		ClientNote("dropped")
		local r = Q.active
		if r then
			Debug("throttle: the client dropped %s %s, sending it again", tostring(r.kind), tostring(r.label or ""))
			Q.OnDropped()
		elseif not (B.bid and not B.bid.done) then
			-- during a purchase it shows on the purchase's line instead
			local since = B.sentAt and Now() - B.sentAt
			Debug("throttle: the client dropped a message that was not one of ours%s",
				(since and since < 60) and string.format(" (%.1f s after the last purchase)", since) or "")
		end
	elseif event == "ADDON_ACTION_BLOCKED" or event == "ADDON_ACTION_FORBIDDEN" then
		if type(a1) == "string" and string.lower(a1) == string.lower(ADDON) then
			Debug("the game blocked %s from DE Sniper (%s)", tostring(a2), event)
			B.OnBlocked(a2)
		end
	else
		Q.OnEvent(event, a1, a2)
		-- the sell window's panel reads the same results (ns.Sell)
		if event == "COMMODITY_SEARCH_RESULTS_UPDATED" and ns.Sell and ns.Sell.OnResults then ns.Sell.OnResults(a1) end
	end
end

-- Called a few times a second.
function ns.Tick()
	if ns.ahOpen then
		-- A READY item left waiting is read again every 20 s, so the line
		-- does not show a listing someone else has bought meanwhile.
		local row = B.row
		if B.state == "ARMED" and row and B.listing and not B.listing.override and not ns.Paused()
			and Now() - (row.verifiedAt or 0) >= LISTINGS_FRESH and ns.UI and ns.UI.IsShown and ns.UI.IsShown() then
			B.Verify(row)
		end
		Q.Pump()
		if B.state == "BUYING" and Now() - (B.sentAt or 0) > BID_WAIT then
			-- No answer either way: read the item again rather than guess. If
			-- the purchase went through after all, its late answer records it.
			local bid = B.bid
			Debug("buy: no answer for auction %s in %.1f s; the client: %s", tostring(bid and bid.id),
				Now() - (B.sentAt or 0), TraceText(bid))
			ns.Notice("The auction house did not answer that purchase. Checking the item again - press Buy once it is READY.", 4)
			if B.row then
				B.row.fail = B.row.fail + 1
				if bid then bid.failed = true end
				if B.row.fail >= 3 then
					B.row.alive, B.row.status = false, "error"
					B.Advance()
				else
					Research(B.row)
				end
			else
				B.Advance()
			end
		end
	end
	if ns.ahOpen then
		ns.MatsTick()
		if ns.Sell then ns.Sell.Tick() end
		-- keeps "materials priced N ago" current, and the pause countdown
		if ns.userAt and not ns.Paused() then
			ns.userAt = nil
			ns.dirty = true
		end
		if Now() - (ns.lastBeat or 0) >= (ns.userAt and 1 or 5) then
			ns.lastBeat = Now()
			ns.dirty = true
		end
	end
	if ns.ahOpen and ns.db.auto then
		ns.AutoTick()
		-- keep the "next check in" countdown moving
		if B.state == "DONE" and Now() - (ns.lastCountdown or 0) >= 1 then
			ns.lastCountdown = Now()
			ns.dirty = true
		end
	end
	if ns.notice and ns.noticeUntil and GetTime() >= ns.noticeUntil then
		ns.notice, ns.noticeUntil = nil, nil
		ns.dirty = true
	end
	if ns.dirty then
		ns.dirty = false
		if ns.UI and ns.UI.Update then ns.UI.Update() end
	end
end

local EVENTS = {
	"AUCTION_HOUSE_SHOW", "AUCTION_HOUSE_CLOSED",
	"AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", "AUCTION_HOUSE_BROWSE_RESULTS_ADDED", "AUCTION_HOUSE_BROWSE_FAILURE",
	"ITEM_SEARCH_RESULTS_UPDATED", "COMMODITY_SEARCH_RESULTS_UPDATED",
	"AUCTION_HOUSE_THROTTLED_SYSTEM_READY", "AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED",
	"AUCTION_HOUSE_THROTTLED_MESSAGE_QUEUED", "AUCTION_HOUSE_THROTTLED_MESSAGE_SENT",
	"AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED", "ADDON_ACTION_BLOCKED", "ADDON_ACTION_FORBIDDEN",
	"AUCTION_HOUSE_PURCHASE_COMPLETED", "AUCTION_HOUSE_SHOW_ERROR",
	"GET_ITEM_INFO_RECEIVED", "ITEM_DATA_LOAD_RESULT", "ITEM_KEY_ITEM_INFO_RECEIVED",
}

local frame = CreateFrame("Frame")
ns.eventFrame = frame
frame:RegisterEvent("ADDON_LOADED")
frame:SetScript("OnEvent", function(_, event, a1, a2)
	if event == "ADDON_LOADED" then
		-- The argument is the folder name and its case can differ.
		if type(a1) == "string" and string.lower(a1) == string.lower(ADDON) then
			ns.InitDB()
			ns.SeedPaid()
			ns.HookQueries()
			if ns.Launcher then ns.Launcher.Build() end
			for i = 1, #EVENTS do pcall(frame.RegisterEvent, frame, EVENTS[i]) end
			ns.loaded = true
		end
		return
	end
	if ns.loaded then ns.OnEvent(event, a1, a2) end
end)

local elapsedSince = 0
frame:SetScript("OnUpdate", function(_, elapsed)
	elapsedSince = elapsedSince + (elapsed or 0)
	if elapsedSince < 0.1 then return end
	elapsedSince = 0
	if ns.loaded then ns.Tick() end
end)

SLASH_DESNIPER1 = "/des"
SLASH_DESNIPER2 = "/desniper"
SlashCmdList["DESNIPER"] = function(msg)
	if not ns.loaded then return end
	ns.Slash(msg)
end
