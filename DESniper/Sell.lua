-- DE Sniper: when to sell. What you bought and have not disenchanted yet,
-- against the lowest asks of the day you bought it (with an alert at the
-- auction house when its materials are up), and material prices by hour of
-- day, to see when they sell for most.

local ADDON, ns = ...
local Kit = ns.Kit

local Sell = {}
ns.Sell = Sell

local floor, max, min, abs = math.floor, math.max, math.min, math.abs

local HOUR = 3600
local KEEP_DAYS = 28   -- prices by the hour are kept this many days
local MIN_DAYS = 3     -- an hour of the day counts once it has prices from this many days
Sell.REFRESH = 600     -- at the auction house, the held items' materials are re-priced this often (MatsTick)
local FRESH = 900      -- the alert uses only prices this recent, taken during this visit
local ALERT_GAP = 3600 -- at most one alert an hour, unless the rise grows by another step
Sell.KEEP_DAYS, Sell.MIN_DAYS = KEEP_DAYS, MIN_DAYS

local function Now() return GetTime() end

-- "+12%", "-4.5%", "0%"
local function Signed(pct)
	if not pct then return "" end
	if abs(pct) < 0.05 then return "0%" end
	return string.format((abs(pct) < 9.95) and "%+.1f%%" or "%+.0f%%", pct)
end
Sell.Signed = Signed

local function Colored(v, text)
	if not v or v == 0 then return text end
	return "|c" .. ((v > 0) and "ff40ff40" or "ffff6060") .. text .. "|r"
end

local function HourLabel(h)
	return string.format("%02d:00", h)
end

----------------------------------------------------------------------
-- Prices by the hour
--
-- Every material price the auction house gives goes into the hour it was
-- seen in: sdb.hours[material][hour] = that hour's average lowest ask, the
-- hour counted as time() / 3600. Only hours you are at the auction house
-- get one. The last KEEP_DAYS days are kept.
----------------------------------------------------------------------

local acc = {} -- [material] = { slot, sum, n }: the running average of this hour
local ver = {} -- [material] = a count of its changes, for the cache below

function Sell.RecordPrice(id, price)
	local sdb = ns.sdb
	if not (sdb and id and price and price > 0) then return end
	local hours = sdb.hours
	if type(hours) ~= "table" then
		hours = {}
		sdb.hours = hours
	end
	local h = hours[id]
	if not h then
		h = {}
		hours[id] = h
	end
	local slot = floor(time() / HOUR)
	local a = acc[id]
	if not a or a.slot ~= slot then
		if h[slot] then
			-- after a reload: the hour's average so far counts as one price
			a = { slot = slot, sum = h[slot], n = 1 }
		else
			a = { slot = slot, sum = 0, n = 0 }
			local oldest = slot - KEEP_DAYS * 24
			for s in pairs(h) do
				if s < oldest then h[s] = nil end
			end
		end
		acc[id] = a
	end
	a.sum, a.n = a.sum + price, a.n + 1
	h[slot] = floor(a.sum / a.n + 0.5)
	ver[id] = (ver[id] or 0) + 1
end

-- The hour of day of an hour slot, your time, and its day: a day runs from
-- 06:00 to 06:00, so an evening that goes past midnight stays one day.
local slotHour, slotDay = {}, {}
local function SlotInfo(slot)
	local hr = slotHour[slot]
	if not hr then
		local t = slot * HOUR
		hr = tonumber(date("%H", t))
		slotHour[slot], slotDay[slot] = hr, date("%Y-%m-%d", t - 6 * HOUR)
	end
	return hr, slotDay[slot]
end

-- One material's hours against the usual price of their day: { [hour slot]
-- = relative difference }. The usual price is the median of that day's
-- hours, so a price that drifts over days or weeks does not make one time
-- of day look better than another. A day with a single hour says nothing.
-- Worked out again only when the material has a new price.
local devCache = {} -- [material] = { h, ver, devs }
local function Deviations(id, h)
	local c = devCache[id]
	if c and c.h == h and c.ver == (ver[id] or 0) then return c.devs end
	local byDay = {}
	for s in pairs(h) do
		local _, day = SlotInfo(s)
		local d = byDay[day]
		if not d then
			d = {}
			byDay[day] = d
		end
		d[#d + 1] = s
	end
	local out = {}
	for _, slots in pairs(byDay) do
		if #slots >= 2 then
			local prices = {}
			for i = 1, #slots do prices[i] = h[slots[i]] end
			local ref = ns.Median(prices)
			if ref and ref > 0 then
				for i = 1, #slots do out[slots[i]] = h[slots[i]] / ref - 1 end
			end
		end
	end
	devCache[id] = { h = h, ver = ver[id] or 0, devs = out }
	return out
end

-- Prices by hour of day for these materials together, each counted by its
-- weight (`weights[id]`; all equal when nil): { [0-23] = { pct, days } },
-- and how many different days that rests on.
function Sell.Hours(ids, weights)
	local hours = ns.sdb and ns.sdb.hours
	local sum, wsum = {}, {}
	for i = 1, #ids do
		local id = ids[i]
		local h = hours and hours[id]
		local w = weights and (weights[id] or 0) or 1
		if h and w > 0 then
			for slot, dev in pairs(Deviations(id, h)) do
				sum[slot] = (sum[slot] or 0) + w * dev
				wsum[slot] = (wsum[slot] or 0) + w
			end
		end
	end
	local byHour, days, ndays = {}, {}, 0
	for slot, s in pairs(sum) do
		local hr, d = SlotInfo(slot)
		local b = byHour[hr]
		if not b then
			b = { sum = 0, days = 0 }
			byHour[hr] = b
		end
		b.sum = b.sum + s / wsum[slot]
		b.days = b.days + 1
		if not days[d] then
			days[d] = true
			ndays = ndays + 1
		end
	end
	local out = {}
	for hr, b in pairs(byHour) do out[hr] = { pct = b.sum / b.days * 100, days = b.days } end
	return out, ndays
end

-- The hours with prices from at least MIN_DAYS days, the best first.
function Sell.Ranked(hours)
	local list = {}
	for hr, x in pairs(hours or {}) do
		if x.days >= MIN_DAYS then list[#list + 1] = { hour = hr, pct = x.pct, days = x.days } end
	end
	table.sort(list, function(a, b)
		if a.pct ~= b.pct then return a.pct > b.pct end
		return a.hour < b.hour
	end)
	return list
end

-- What each material is to you: what the items you hold and your
-- disenchants of the last 30 days give, at today's prices.
function Sell.Weights()
	local w = {}
	local function add(id, units)
		w[id] = (w[id] or 0) + units * max(ns.SellPrice(id) or 0, 1)
	end
	local held = Sell.Held()
	for i = 1, #held do
		local e = held[i]
		for id, u in pairs((ns.ExpectedOut(e.q, e.kind, e.ilvl))) do add(id, u) end
	end
	local since = time() - 30 * 86400
	local des = ns.db.des or {}
	for i = #des, 1, -1 do
		local r = des[i]
		if (r.t or 0) < since then break end
		if r.sc == nil or r.sc == ns.scope then
			for id, n in pairs(r.out or {}) do add(id, n) end
		end
	end
	return w
end

-- The materials with prices by the hour: yours first (what they are worth
-- to you), then the rest, the most hours first. Also: the weights, and the
-- materials the "your materials" line is made of (all of them, equally,
-- while nothing is yours).
function Sell.HourMats()
	local hours = ns.sdb.hours or {}
	local w = Sell.Weights()
	local list = {}
	for id, h in pairs(hours) do
		local n = 0
		for _ in pairs(h) do n = n + 1 end
		if n > 0 then list[#list + 1] = { id = id, w = w[id] or 0, n = n } end
	end
	table.sort(list, function(a, b)
		if a.w ~= b.w then return a.w > b.w end
		if a.n ~= b.n then return a.n > b.n end
		return a.id < b.id
	end)
	local mine = {}
	for i = 1, #list do
		if list[i].w > 0 then mine[#mine + 1] = list[i].id end
	end
	if #mine == 0 then
		for i = 1, #list do mine[#mine + 1] = list[i].id end
		return list, nil, mine, false
	end
	return list, w, mine, true
end

-- The best and weakest hours for your materials, in a sentence.
function Sell.HoursText()
	local list, w, ids, yours = Sell.HourMats()
	if #list == 0 then
		return "Prices by the hour: none yet. Each hour you spend at the auction house adds one; after a few days at different times this shows when your materials sell for most."
	end
	local hours, ndays = Sell.Hours(ids, w)
	local ranked = Sell.Ranked(hours)
	if #ranked < 2 then
		return string.format("Prices by the hour: from %d day%s so far. An hour of the day counts once it has prices from %d days, and two such hours are needed to compare.",
			ndays, (ndays == 1) and "" or "s", MIN_DAYS)
	end
	local best, worst = {}, {}
	for i = 1, min(3, #ranked) do
		if ranked[i].pct > 0 then best[#best + 1] = HourLabel(ranked[i].hour) .. " " .. Signed(ranked[i].pct) end
	end
	for i = #ranked, max(#ranked - 2, 1), -1 do
		if ranked[i].pct < 0 then worst[#worst + 1] = HourLabel(ranked[i].hour) .. " " .. Signed(ranked[i].pct) end
	end
	return string.format("Best hours to sell %s (your time; prices from %d days): %s. Weakest: %s.",
		yours and "your materials" or "materials", ndays,
		(#best > 0) and table.concat(best, ", ") or "none above the usual price",
		(#worst > 0) and table.concat(worst, ", ") or "none below it")
end

-- How this hour of the day usually goes for your materials, in words; nil
-- while it has prices from fewer than MIN_DAYS days.
function Sell.HourNote()
	local _, w, ids, yours = Sell.HourMats()
	if #ids == 0 then return nil end
	local hours = Sell.Hours(ids, w)
	local hr = tonumber(date("%H", time()))
	local x = hours[hr]
	if not x or x.days < MIN_DAYS then return nil end
	local ranked = Sell.Ranked(hours)
	local rank = 1
	for i = 1, #ranked do
		if ranked[i].hour == hr then rank = i end
	end
	local what = yours and "your materials" or "materials"
	local diff = string.format("%s %s than the day's usual price", Signed(abs(x.pct)):sub(2), (x.pct >= 0) and "more" or "less")
	if rank <= 3 and x.pct > 0 then
		return string.format("%s is one of the best hours for %s: usually %s (from %d days).", HourLabel(hr), what, diff, x.days)
	end
	return string.format("At %s %s usually fetch %s (from %d days).", HourLabel(hr), what, diff, x.days)
end

----------------------------------------------------------------------
-- What you bought and have not disenchanted
----------------------------------------------------------------------

local heldCache, heldAt = nil, -1e9

-- Purchases of this realm not disenchanted yet whose item is in your bags,
-- oldest first (a disenchant is tied to the oldest purchase of its item).
-- Items you keep (/des keep) are left out.
function Sell.Held()
	if heldCache and not Sell.heldDirty and Now() - heldAt < 5 then return heldCache end
	local count = {}
	if C_Container and C_Container.GetContainerNumSlots then
		for _, bag in ipairs((ns.D and ns.D.BAGS) or { 0, 1, 2, 3, 4 }) do
			for slot = 1, (C_Container.GetContainerNumSlots(bag) or 0) do
				local info = C_Container.GetContainerItemInfo(bag, slot)
				local id = info and info.itemID
				if id then count[id] = (count[id] or 0) + (info.stackCount or 1) end
			end
		end
	end
	local held, db = {}, ns.db
	local log = db.log or {}
	for i = 1, #log do
		local e = log[i]
		local id = e.id
		if id and not e.de and (e.sc == nil or e.sc == ns.scope) and (count[id] or 0) > 0
			and not db.keep[id] and e.q and e.ilvl and ns.Bracket(e.q, e.kind, e.ilvl) then
			count[id] = count[id] - 1
			held[#held + 1] = e
		end
	end
	heldCache, heldAt, Sell.heldDirty = held, Now(), false
	return held
end

-- At the auction house the held items' materials are looked up again when
-- REFRESH seconds old, and when not priced during this visit yet: the age
-- that makes one due (for ns.StaleMats).
function Sell.DueAge()
	return max(min(Sell.REFRESH, time() - (ns.visitAt or 0) + 1), 1)
end

-- The materials the held items give, with the other form of each essence
-- when they convert: the ones kept fresh at the auction house for the alert.
function Sell.Mats(held)
	held = held or Sell.Held()
	local ids, seen = {}, {}
	local function add(id)
		if id and not seen[id] then
			seen[id] = true
			ids[#ids + 1] = id
		end
	end
	for i = 1, #held do
		local e = held[i]
		local b = ns.Bracket(e.q, e.kind, e.ilvl)
		for j = 1, #b.drops do
			local d = b.drops[j]
			if ns.Counts(d) then
				add(d.mat)
				if ns.db.convert then
					add(ns.LESSER_TO_GREATER[d.mat])
					add(ns.GREATER_TO_LESSER[d.mat])
				end
			end
		end
	end
	return ids
end

-- The held items' materials, then and now: for each material the units
-- they give on average (as in their value: long shots by your setting, the
-- Salvager bonus), its lowest ask when they were bought (averaged over the
-- items; purchases from before 0.11.0 kept only the price they were valued
-- at) and today's; and the totals after the AH cut. A material with no
-- price then or now, or not listed now, is left out of both totals.
function Sell.Compare(held)
	held = held or Sell.Held()
	local byId, list = {}, {}
	for i = 1, #held do
		local e = held[i]
		local b = ns.Bracket(e.q, e.kind, e.ilvl)
		local snap = e.ask or e.mp or {}
		for j = 1, #b.drops do
			local d = b.drops[j]
			if ns.Counts(d) then
				local m = byId[d.mat]
				if not m then
					m = { id = d.mat, units = 0, cmpUnits = 0, thenV = 0, nowV = 0 }
					byId[d.mat] = m
					list[#list + 1] = m
				end
				local units = d.chance * d.avg * ns.SalvagerFactor(e.q, d)
				m.units = m.units + units
				local p = snap[d.mat]
				if p then
					m.cmpUnits = m.cmpUnits + units
					m.thenV = m.thenV + units * p
				end
			end
		end
	end
	local cut = 1 - (ns.db.cut or 0) / 100
	local c = { n = #held, mats = list, thenV = 0, nowV = 0 }
	for i = 1, #list do
		local m = list[i]
		local mat = ns.sdb.mats[m.id]
		m.now = ns.SellPrice(m.id)
		m.unlisted = (mat and mat.unlisted and not mat.manual) and true or false
		if m.cmpUnits > 0 then m.thenP = m.thenV / m.cmpUnits end
		if m.now and m.thenP and not m.unlisted then
			m.nowV = m.cmpUnits * m.now
			m.pct = (m.now / m.thenP - 1) * 100
			if abs(m.pct) < 0.05 then m.pct = 0 end -- the same price, averaged
			c.thenV = c.thenV + m.thenV * cut
			c.nowV = c.nowV + m.nowV * cut
		else
			m.left = true
		end
		m.worth = m.now and floor(m.units * m.now * cut) or nil
	end
	table.sort(list, function(a, b)
		if (a.worth or 0) ~= (b.worth or 0) then return (a.worth or 0) > (b.worth or 0) end
		return a.id < b.id
	end)
	c.thenV, c.nowV = floor(c.thenV), floor(c.nowV)
	c.gain = c.nowV - c.thenV
	c.pct = (c.thenV > 0) and (c.gain / c.thenV * 100) or nil
	return c
end

-- Whether these prices were all taken during this visit to the auction
-- house, in the last FRESH seconds, with no lookup missed since.
function Sell.Fresh(ids)
	if not (ns.ahOpen and ns.visitAt) then return false end
	local now = time()
	for i = 1, #ids do
		local m = ns.sdb.mats[ids[i]]
		if not (m and m.manual) then
			local at = m and m.checked
			if not at or at < ns.visitAt or now - at > FRESH or m.misses then return false end
		end
	end
	return true
end

-- "Soul Dust +25%, Greater Astral Essence +10%": the materials that added
-- most to the rise.
local function Risers(c, n)
	local list = {}
	for i = 1, #c.mats do
		local m = c.mats[i]
		if m.pct and m.pct >= 1 then list[#list + 1] = m end
	end
	table.sort(list, function(a, b) return (a.nowV - a.thenV) > (b.nowV - b.thenV) end)
	local parts = {}
	for i = 1, min(n or 3, #list) do
		parts[#parts + 1] = ns.MatName(list[i].id) .. " " .. Signed(list[i].pct)
	end
	return table.concat(parts, ", ")
end

local function Items(n)
	return n .. ((n == 1) and " item" or " items")
end

-- The held items then and now, in a sentence (nil when there are none).
function Sell.HeldText(c)
	c = c or Sell.Compare()
	if c.n == 0 then return nil end
	if not c.pct then
		return string.format("In your bags, bought and not disenchanted yet: %s. No prices to compare yet: open the auction house.", Items(c.n))
	end
	local age = ns.MatsAge(Sell.Mats())
	return string.format("In your bags, bought and not disenchanted yet: %s, worth %s at today's lowest asks against %s when bought: %s (%s) after the %d%% cut. Prices from %s ago.",
		Items(c.n), ns.Money(c.nowV), ns.Money(c.thenV), Colored(c.gain, ((c.gain >= 0) and "+" or "-") .. ns.PlainMoney(c.gain)),
		Signed(c.pct), ns.db.cut or 0, ns.Ago(age))
end

function Sell.AlertText()
	local db = ns.db
	if (db.sellAlert or 0) <= 0 then
		return "Selling alert: off (/des alert 10 50s turns it on)."
	end
	return string.format("Selling alert: at the auction house, when what you bought and have not disenchanted is worth %s%% and %s more than when bought (/des alert).",
		tostring(db.sellAlert), ns.PlainMoney(db.sellMin or 0))
end

-- Called every couple of seconds at the auction house: once the held
-- items' materials have this visit's prices, an alert when they are worth
-- sellAlert % and sellMin more than when bought. At most one an hour,
-- unless the rise grows by another sellAlert %.
function Sell.Check()
	local db = ns.db
	local step = db.sellAlert or 0
	if step <= 0 or not ns.ahOpen then return end
	local held = Sell.Held()
	if #held == 0 then return end
	if not Sell.Fresh(Sell.Mats(held)) then return end
	local c = Sell.Compare(held)
	if not c.pct or c.pct < step or c.gain < (db.sellMin or 0) then return end
	local last = Sell.last
	if last and time() - last.t < ALERT_GAP and c.pct < last.pct + step then return end
	Sell.last = { t = time(), pct = c.pct }
	Sell.Alert(c)
end

function Sell.Tick()
	if Now() - (Sell.tickAt or -1e9) < 2 then return end
	Sell.tickAt = Now()
	Sell.Check()
end

local ALERT_COLOR = { r = 0.3, g = 1, b = 0.45 }

function Sell.Alert(c)
	local risers = Risers(c, 3)
	ns.Print(string.format("Materials are up since you bought them: the %s in your bags not disenchanted yet are worth %s now against %s then, +%s (%s) after the cut%s. A good time to disenchant them and sell - /des sell shows the details.",
		Items(c.n), ns.Money(c.nowV), ns.Money(c.thenV), ns.PlainMoney(c.gain), Signed(c.pct),
		(risers ~= "") and (" (" .. risers .. ")") or ""))
	local note = Sell.HourNote()
	if note then print("  " .. note) end
	local text = string.format("DE Sniper: materials up %s since you bought them - %s to disenchant and sell", Signed(c.pct):sub(2), Items(c.n))
	if RaidWarningUtil and RaidWarningUtil.AddMessage then
		pcall(RaidWarningUtil.AddMessage, text, ALERT_COLOR, 8)
	elseif RaidNotice_AddMessage and RaidWarningFrame then
		pcall(RaidNotice_AddMessage, RaidWarningFrame, text, ALERT_COLOR, 8)
	end
	if ns.db.sound and PlaySound then
		pcall(PlaySound, (SOUNDKIT and SOUNDKIT.RAID_WARNING) or 8959)
	end
	ns.Debug("sell alert: %d items, worth %d now against %d when bought (%+.1f%%)%s", c.n, c.nowV, c.thenV, c.pct,
		(risers ~= "") and (": " .. risers) or "")
	if Sell.IsShown() then Sell.Update() end
end

-- /des alert [percent [amount]] | off
function Sell.SlashAlert(rest)
	local db = ns.db
	rest = string.lower(rest or "")
	if rest == "" then
		ns.Print(Sell.AlertText())
		local text = Sell.HeldText()
		if text then print("  " .. text) end
		return
	end
	if rest == "off" or rest == "0" then
		db.sellAlert = 0
		ns.Print("Selling alert off.")
		return
	end
	if rest == "on" then
		if (db.sellAlert or 0) <= 0 then db.sellAlert = 10 end
		Sell.last = nil
		ns.Print(Sell.AlertText())
		return
	end
	local pct, money = rest:match("^(%d+%.?%d*)%%?%s*(.-)$")
	pct = tonumber(pct)
	if not pct or pct <= 0 or pct > 1000 then
		ns.Print("Give a percentage, and an amount if you like: /des alert 10 50s, or /des alert off. " .. Sell.AlertText())
		return
	end
	local amount
	if money and money ~= "" then
		amount = ns.ParseMoney(money)
		if not amount then
			ns.Print("Give the amount like 50s, 1g or 1g 20s: /des alert " .. pct .. " 50s.")
			return
		end
	end
	db.sellAlert = pct
	if amount then db.sellMin = amount end
	Sell.last = nil
	ns.Print(Sell.AlertText())
end

-- For /des sell chat: the held items then and now, material by material,
-- the best hours and the alert setting.
function Sell.Lines()
	local lines = {}
	local c = Sell.Compare()
	local text = Sell.HeldText(c)
	if not text then
		lines[1] = "Nothing you bought with DE Sniper is waiting in your bags to be disenchanted."
	else
		lines[1] = text
		for i = 1, #c.mats do
			local m = c.mats[i]
			if m.pct then
				lines[#lines + 1] = string.format("  %s: %s when bought, %s now (%s)", ns.MatName(m.id), ns.Money(m.thenP), ns.Money(m.now), Signed(m.pct))
			elseif m.unlisted then
				lines[#lines + 1] = string.format("  %s: not listed now, left out", ns.MatName(m.id))
			end
		end
	end
	lines[#lines + 1] = Sell.HoursText()
	local note = Sell.HourNote()
	if note then lines[#lines + 1] = note end
	lines[#lines + 1] = Sell.AlertText()
	return lines
end

function Sell.PrintLines()
	local lines = Sell.Lines()
	ns.Print(lines[1])
	for i = 2, #lines do print("  " .. lines[i]) end
end

-- For the minimap button's tooltip: one line, or nil with nothing held.
function Sell.ShortText()
	local held = Sell.Held()
	if #held == 0 then return nil end
	local c = Sell.Compare(held)
	if not c.pct then return string.format("Bought and not disenchanted: %s.", Items(c.n)) end
	return string.format("Bought and not disenchanted: %s, materials %s since bought (prices from %s ago). /des sell: when to sell.",
		Items(c.n), Signed(c.pct), ns.Ago(ns.MatsAge(Sell.Mats(held))))
end

----------------------------------------------------------------------
-- Window
----------------------------------------------------------------------

local WIDTH, HEIGHT = 640, 440
local HELD_TOP, HELD_ROWS = 52, 6
local HOURS_TOP, HOURS_ROWS, HOUR_ROW_H = 214, 8, 15
local HOUR_X, HOUR_W, HOUR_STEP = 146, 19, 20
local f, heldLines, hourLines = nil, {}, {}
local hourOffset = 0

local HELD_COLS = {
	{ id = "name",  x = 10,  w = 196, justify = "LEFT",  title = "Material" },
	{ id = "units", x = 210, w = 60,  justify = "RIGHT", title = "Expected" },
	{ id = "was",   x = 274, w = 84,  justify = "RIGHT", title = "When bought" },
	{ id = "now",   x = 362, w = 84,  justify = "RIGHT", title = "Now" },
	{ id = "pct",   x = 450, w = 56,  justify = "RIGHT", title = "Change" },
	{ id = "worth", x = 510, w = 116, justify = "RIGHT", title = "Worth now" },
}
local HOUR_COLS = { { id = "name", x = 10, w = 132, justify = "LEFT", title = "" } }
for h = 0, 23 do
	HOUR_COLS[#HOUR_COLS + 1] = { id = h, x = HOUR_X + h * HOUR_STEP, w = HOUR_W, justify = "CENTER", title = string.format("%02d", h) }
end

local HELD_TIP = "Each material the items give, on average per disenchant: its lowest ask on the day you bought them, today's, and the change. Worth now: all of it at today's price, after the AH cut. A material not listed now is left out of the totals."
local HOURS_TIP = "Each cell: how that hour's lowest asks compared with the median of the same day's hours (a day runs from 06:00 to 06:00), averaged over the days you were at the auction house then: the last " .. KEEP_DAYS .. " days, your time. Green sells for more, red for less. Grey: fewer than " .. MIN_DAYS .. " days so far. Empty: no prices from that hour, or it was your only hour that day."

-- Green above the usual price, red below, stronger the further off (full at 10%).
local function CellColor(tex, pct, few)
	if not pct or few then
		tex:SetColorTexture(1, 1, 1, few and 0.04 or 0)
		return
	end
	local a = 0.12 + min(abs(pct) / 10, 1) * 0.5
	if pct >= 0 then tex:SetColorTexture(0.15, 0.85, 0.3, a) else tex:SetColorTexture(0.9, 0.2, 0.2, a) end
end

local function ShowHourRowTip(self)
	local r = self.hrow
	if not r then return end
	local ranked = Sell.Ranked(r.hours)
	local best, worst = {}, {}
	for i = 1, min(3, #ranked) do
		if ranked[i].pct > 0 then best[#best + 1] = string.format("%s %s (%d days)", HourLabel(ranked[i].hour), Signed(ranked[i].pct), ranked[i].days) end
	end
	for i = #ranked, max(#ranked - 2, 1), -1 do
		if ranked[i].pct < 0 then worst[#worst + 1] = string.format("%s %s (%d days)", HourLabel(ranked[i].hour), Signed(ranked[i].pct), ranked[i].days) end
	end
	Kit.Tooltip(self, r.label,
		(#best > 0) and ("Best: " .. table.concat(best, ", ")) or ("No hour above the usual price on " .. MIN_DAYS .. " days or more yet."),
		(#worst > 0) and ("Weakest: " .. table.concat(worst, ", ")) or nil,
		string.format("Prices from %d day%s.", r.days or 0, (r.days == 1) and "" or "s"),
		r.combined and "Your materials: each counted by what your held items and the last 30 days of disenchants give, at today's prices." or nil)
end

local function Build()
	f = Kit.Window("DESniperSellFrame", WIDTH, HEIGHT, "DE Sniper - When to sell", "sellPos")
	f.deButton = Kit.Button(f, "Disenchant", 90, WIDTH - 124, -6)
	f.deButton:SetScript("OnClick", function() if ns.D then ns.D.Show() end end)

	f.heldTitle = Kit.Text(f, "GameFontNormalSmall")
	f.heldTitle:SetPoint("TOPLEFT", 10, -34)
	f.heldTitle:SetPoint("RIGHT", f, "RIGHT", -12, 0)
	local _
	_, heldLines = Kit.Table(f, HELD_COLS, HELD_TOP, HELD_ROWS, 14, WIDTH - 12)
	for i = 1, HELD_ROWS do
		heldLines[i]:SetScript("OnEnter", function(self) Kit.Tooltip(self, "Bought, not disenchanted yet", HELD_TIP) end)
		heldLines[i]:SetScript("OnLeave", Kit.HideTooltip)
	end
	local heldBottom = HELD_TOP + 14 + HELD_ROWS * 14
	f.heldTotal = Kit.Text(f, "GameFontHighlightSmall")
	f.heldTotal:SetPoint("TOPLEFT", 10, -(heldBottom + 4))
	f.heldTotal:SetPoint("RIGHT", f, "RIGHT", -12, 0)
	if f.heldTotal.SetWordWrap then f.heldTotal:SetWordWrap(true) end
	f.alertLine = Kit.Text(f, "GameFontDisableSmall")
	f.alertLine:SetPoint("TOPLEFT", 10, -(heldBottom + 32))
	f.alertLine:SetPoint("RIGHT", f, "RIGHT", -12, 0)

	Kit.Rule(f, HOURS_TOP - 20)
	f.hoursTitle = Kit.Text(f, "GameFontNormalSmall")
	f.hoursTitle:SetPoint("TOPLEFT", 10, -(HOURS_TOP - 15))
	f.hoursTitle:SetText("Prices by hour of day, against the usual price that day")
	local headers
	headers, hourLines = Kit.Table(f, HOUR_COLS, HOURS_TOP, HOURS_ROWS, HOUR_ROW_H, WIDTH - 12)
	f.hourHeaders = headers
	for i = 1, HOURS_ROWS do
		local l = hourLines[i]
		l.bg = {}
		for h = 0, 23 do
			local t = l:CreateTexture(nil, "BACKGROUND")
			t:SetPoint("LEFT", l, "LEFT", HOUR_X + h * HOUR_STEP - 6, 0)
			t:SetSize(HOUR_W, HOUR_ROW_H - 2)
			t:SetColorTexture(1, 1, 1, 0)
			l.bg[h] = t
		end
		l:SetScript("OnEnter", ShowHourRowTip)
		l:SetScript("OnLeave", Kit.HideTooltip)
	end
	-- the hour it is now
	f.nowCol = f:CreateTexture(nil, "BORDER")
	f.nowCol:SetColorTexture(1, 0.85, 0.2, 0.12)
	f.nowCol:SetSize(HOUR_W + 2, 14 + HOURS_ROWS * HOUR_ROW_H)
	local area = CreateFrame("Frame", nil, f)
	area:SetPoint("TOPLEFT", 0, -HOURS_TOP)
	area:SetSize(WIDTH, 14 + HOURS_ROWS * HOUR_ROW_H)
	area:EnableMouseWheel(true)
	area:SetScript("OnMouseWheel", function(_, delta)
		hourOffset = max(hourOffset - delta, 0)
		Sell.Update()
	end)
	local tip = CreateFrame("Frame", nil, f)
	tip:SetPoint("TOPLEFT", 6, -HOURS_TOP)
	tip:SetSize(WIDTH - 12, 14)
	tip:EnableMouse(true)
	tip:SetScript("OnEnter", function(self) Kit.Tooltip(self, "Prices by hour of day", HOURS_TIP) end)
	tip:SetScript("OnLeave", Kit.HideTooltip)

	f.hoursText = Kit.Text(f, "GameFontHighlightSmall")
	f.hoursText:SetPoint("TOPLEFT", 10, -(HOURS_TOP + 14 + HOURS_ROWS * HOUR_ROW_H + 6))
	f.hoursText:SetPoint("RIGHT", f, "RIGHT", -12, 0)
	if f.hoursText.SetWordWrap then f.hoursText:SetWordWrap(true) end
	f.foot = Kit.Text(f, "GameFontDisableSmall")
	f.foot:SetPoint("BOTTOMLEFT", 12, 8)
	f.foot:SetPoint("RIGHT", f, "RIGHT", -12, 0)
	if f.foot.SetWordWrap then f.foot:SetWordWrap(true) end
	f.foot:SetText("Your time. Only hours you spend at the auction house get prices, so the table fills in as you play at different times. Hover a row for its best hours.")

	local since = 0
	f:SetScript("OnUpdate", function(_, elapsed)
		since = since + (elapsed or 0)
		if since < 2 then return end
		since = 0
		Sell.Update()
	end)
	f:HookScript("OnShow", function() Sell.Update(true) end)
end

local function UpdateHeld()
	local held = Sell.Held()
	local c = Sell.Compare(held)
	if c.n == 0 then
		f.heldTitle:SetText("Nothing you bought with DE Sniper is waiting in your bags to be disenchanted.")
	else
		f.heldTitle:SetText(string.format("Bought and not disenchanted yet, in your bags: %s", Items(c.n)))
	end
	local mats = c.mats
	for i = 1, HELD_ROWS do
		local l = heldLines[i]
		local m = mats[i]
		if m then
			local cells = l.cells
			cells.name:SetText(ns.MatName(m.id))
			cells.units:SetText(string.format("%.1f", m.units))
			Kit.SetMoney(cells.was, m.thenP and floor(m.thenP + 0.5))
			Kit.SetMoney(cells.now, m.now and floor(m.now + 0.5))
			if m.pct then
				cells.pct:SetText(Colored(m.pct, Signed(m.pct)))
			else
				cells.pct:SetText(m.unlisted and "|cff9d9d9dnot listed|r" or "")
			end
			Kit.SetMoney(cells.worth, m.worth)
			l:Show()
		else
			l:Hide()
		end
	end
	if c.n == 0 then
		f.heldTotal:SetText("Items you buy and keep in your bags show here until disenchanted, with their materials' prices then and now.")
	elseif not c.pct then
		f.heldTotal:SetText("No prices to compare yet: open the auction house.")
	else
		local age = ns.MatsAge(Sell.Mats(held))
		f.heldTotal:SetText(string.format("Worth %s now, %s when bought: %s (%s) after the %d%% cut. Prices from %s ago%s.",
			ns.Money(c.nowV), ns.Money(c.thenV), Colored(c.gain, ((c.gain >= 0) and "+" or "-") .. ns.PlainMoney(c.gain)),
			Colored(c.gain, Signed(c.pct)), ns.db.cut or 0, ns.Ago(age),
			(ns.ahOpen and age <= FRESH) and "" or " - open the auction house for today's"))
	end
	local last = Sell.last
	f.alertLine:SetText(Sell.AlertText() .. (last and ("  Last alert: " .. date("%H:%M", last.t) .. ".") or ""))
end

-- The rows of the hours table and the sentence under it, worked out again
-- at most every 30 seconds (prices by the hour change once an hour at most).
-- A material none of whose hours has another near it has nothing to show.
local hourRows, hourText, hourRowsAt = nil, nil, -1e9
local function HourRows(force)
	if hourRows and not force and Now() - hourRowsAt < 30 then return hourRows, hourText end
	local list, w, ids, yours = Sell.HourMats()
	local rows = {}
	local hours, ndays = Sell.Hours(ids, w)
	if next(hours) then
		rows[1] = { label = yours and "Your materials" or "All materials", hours = hours, days = ndays, combined = true }
		for i = 1, #list do
			local hrs, nd = Sell.Hours({ list[i].id })
			if next(hrs) then rows[#rows + 1] = { label = ns.MatName(list[i].id), hours = hrs, days = nd, id = list[i].id } end
		end
	end
	local note = Sell.HourNote()
	hourRows, hourText, hourRowsAt = rows, Sell.HoursText() .. (note and ("  " .. note) or ""), Now()
	return rows, hourText
end

local function UpdateHours(force)
	local rows, text = HourRows(force)
	-- the combined row stays on top; the materials scroll under it
	hourOffset = min(hourOffset, max(#rows - HOURS_ROWS, 0))
	local nowHour = tonumber(date("%H", time()))
	for h = 0, 23 do
		local hd = f.hourHeaders[h]
		if hd then hd:SetTextColor(Kit.RGB((h == nowHour) and "ffffd200" or "ffb0b0b0")) end
	end
	f.nowCol:ClearAllPoints()
	f.nowCol:SetPoint("TOPLEFT", f, "TOPLEFT", HOUR_X + nowHour * HOUR_STEP - 1, -HOURS_TOP + 1)
	for i = 1, HOURS_ROWS do
		local l = hourLines[i]
		local r = (i == 1) and rows[1] or rows[i + hourOffset]
		l.hrow = r
		if r then
			l.cells.name:SetText(r.combined and ("|cffffffff" .. r.label .. "|r") or ("|cffd0d0d0" .. r.label .. "|r"))
			for h = 0, 23 do
				local x = r.hours[h]
				local cell = l.cells[h]
				if x then
					local few = x.days < MIN_DAYS
					local v = (x.pct >= 0) and floor(x.pct + 0.5) or -floor(-x.pct + 0.5)
					cell:SetText(string.format((v > 0) and "+%d" or "%d", v))
					cell:SetTextColor(Kit.RGB(few and "ff707070" or "ffffffff"))
					CellColor(l.bg[h], x.pct, few)
				else
					cell:SetText("")
					CellColor(l.bg[h], nil, false)
				end
			end
			l:Show()
		else
			l:Hide()
		end
	end
	f.hoursText:SetText(text)
end

function Sell.Update(force)
	if not f or not f:IsShown() then return end
	UpdateHeld()
	UpdateHours(force)
end

function Sell.Show()
	if not f then Build() end
	f:Place(0, 20)
	f:Show()
	Sell.Update()
end

function Sell.Hide()
	if f then f:Hide() end
end

function Sell.Toggle()
	if f and f:IsShown() then Sell.Hide() else Sell.Show() end
end

function Sell.IsShown()
	return f ~= nil and f:IsShown() and true or false
end
