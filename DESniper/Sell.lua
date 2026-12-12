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
				local units = d.chance * d.avg * ns.SalvagerFactor(e.q, d, nil, e.kind)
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
	ns.Warn(string.format("DE Sniper: materials up %s since you bought them - %s to disenchant and sell", Signed(c.pct):sub(2), Items(c.n)), ALERT_COLOR)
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
-- Selling a material at the auction house
--
-- With an enchanting material in the Sell tab of Blizzard's auction house
-- window, a block in that tab, under Create Auction, says whether now is a
-- good time to sell it and suggests a price ("Use this price" puts it in
-- Blizzard's price box). Auctionator's Selling tab gets the same in a strip
-- right of the item's name. Hovering either shows the rest: who sells it
-- for how much right now, its usual price (the median of its hourly prices
-- of the last days), the hours it usually sells for most, and whether three
-- lesser essences fetch more as one greater (or the other way round). The
-- listings are the ones Blizzard's window asks for when the item goes in:
-- it sends no query. (Under the window, where it was before, the tabs
-- covered it and the bottom of the screen cut it off.)
----------------------------------------------------------------------

local USUAL_DAYS, USUAL_MIN = 7, 4    -- usual price: the median of 7 days' hourly prices (at least 4 of them)
local DEPTH_MIN, DEPTH_SHARE = 20, 0.02 -- the market's price: where 20 units, or 2% of all listed, are on sale
local CHEAP = 0.95                    -- listings under 95% of that are a few cheap ones that sell first anyway
local GOOD, LOW, WAIT = 3, -5, 3      -- the advice, in %: above usual, below usual, a better hour
-- The block: its width, where it starts against Create Auction (which
-- Blizzard places 74 px in from the tab's left side), and the button's width.
local TAB_W, TAB_X, TAB_GAP, USE_W = 326, -67, 10, 100
-- Auctionator's strip: its gap after the item's name, and how far past
-- Auctionator's 600 px item frame it may go: its refresh button ends 110
-- past it and is at most 32 wide.
local STRIP_GAP, STRIP_RIGHT = 16, 72

local isMat = {}
for i = 1, #ns.MAT_ORDER do isMat[ns.MAT_ORDER[i]] = true end
Sell.IsMat = isMat

local tab = { resultsAt = {}, frames = {} } -- the panel; tab.id: the material for sale, tab.host: the tab it is in
Sell.tab = tab

-- A material's listings as the auction house last gave them: other
-- sellers' units by price, cheapest first, and your own.
function Sell.Offers(id)
	local others, own = {}, { units = 0 }
	local AH = C_AuctionHouse
	local n = (AH and AH.GetNumCommoditySearchResults) and AH.GetNumCommoditySearchResults(id) or 0
	for i = 1, n do
		local r = AH.GetCommoditySearchResultInfo(id, i)
		local qty = r and r.quantity or 0
		if r and r.unitPrice and r.unitPrice > 0 and qty > 0 then
			local mine = min(r.numOwnerItems or 0, qty)
			if qty > mine then others[#others + 1] = { price = r.unitPrice, qty = qty - mine } end
			if mine > 0 then
				own.units = own.units + mine
				own.price = min(own.price or r.unitPrice, r.unitPrice)
			end
		end
	end
	table.sort(others, function(a, b) return a.price < b.price end)
	return others, own
end

-- Its usual price: the median of its hourly prices (Sell.RecordPrice) of
-- the last USUAL_DAYS days, or of all kept days when those are too few.
function Sell.Usual(id)
	local h = ns.sdb and ns.sdb.hours and ns.sdb.hours[id]
	if not h then return nil, 0 end
	local now, n = floor(time() / HOUR), 0
	for _ in pairs(h) do n = n + 1 end
	for _, days in ipairs({ USUAL_DAYS, KEEP_DAYS }) do
		local list = {}
		for slot, price in pairs(h) do
			if slot > now - days * 24 then list[#list + 1] = price end
		end
		if #list >= USUAL_MIN then
			return { price = floor(ns.Median(list) + 0.5), hours = #list, days = days }, n
		end
	end
	return nil, n
end

-- Prices go up in steps of 1c, or of 1s where the auction house takes no copper.
local function Step()
	local AH = C_AuctionHouse
	if AH and AH.SupportsCopperValues and not AH.SupportsCopperValues() then return 100 end
	return 1
end

local function Under(price, step)
	local p = price - step
	if step > 1 then p = floor(p / step) * step end
	return (p >= step) and p or price
end

-- The price to list at, and why:
--   under   1c under the cheapest listing
--   cheap   1c under the cheapest of the rest: the very cheapest are a few
--           units far under it, which sell first whatever you do
--   own     the same as your own listing, already in front of the rest
--   usual / last   nobody else sells it: its usual price, or the last seen
function Sell.Suggest(id, others, own)
	local step = Step()
	if #others == 0 then
		if own.price then return { price = own.price, why = "own", alone = true, step = step } end
		local usual = Sell.Usual(id)
		local m = ns.sdb.mats[id]
		local price, why = usual and usual.price, "usual"
		if not price then price, why = m and m.price, "last" end
		if not price then return nil end
		if step > 1 then price = max(floor(price / step) * step, step) end
		return { price = price, why = why, step = step }
	end
	local total = 0
	for i = 1, #others do total = total + others[i].qty end
	local need = max(DEPTH_MIN, math.ceil(total * DEPTH_SHARE))
	local market, units = others[#others].price, 0
	for i = 1, #others do
		units = units + others[i].qty
		if units >= need then
			market = others[i].price
			break
		end
	end
	local target, cheap = others[#others], { units = 0 }
	for i = 1, #others do
		local o = others[i]
		if o.price >= market * CHEAP then
			target = o
			break
		end
		cheap.units = cheap.units + o.qty
		cheap.lo, cheap.hi = cheap.lo or o.price, o.price
	end
	local s = { target = target, cheap = cheap, total = total, step = step }
	if own.price and own.price >= market * CHEAP and own.price <= target.price then
		s.price, s.why = own.price, "own"
	else
		s.price, s.why = Under(target.price, step), (cheap.units > 0) and "cheap" or "under"
	end
	return s
end

-- Whether now is a good time to sell it, in a sentence, and its colour.
-- `now`: what it sells for now.
function Sell.Advice(id, now)
	local usual = Sell.Usual(id)
	local level = (usual and now and usual.price > 0) and (now / usual.price - 1) * 100 or nil
	local hours = Sell.Hours({ id })
	local ranked = Sell.Ranked(hours)
	local hr = tonumber(date("%H", time()))
	local cur = hours[hr]
	local curPct = (cur and cur.days >= MIN_DAYS) and cur.pct or 0
	local best = ranked[1]
	if level and level >= GOOD then
		return string.format("A good time to sell: %s above its usual price.", Signed(level):sub(2)), "ff40ff40"
	end
	if level and level <= LOW then
		local tail = (best and best.pct > 0) and (" It usually sells best around " .. HourLabel(best.hour) .. ".") or ""
		return string.format("Below its usual price (%s): hold it if you can.%s", Signed(level), tail), "ffff6060"
	end
	if best and best.hour ~= hr and best.pct - curPct >= WAIT then
		return string.format("It usually sells for about %s more around %s: worth waiting if you can.",
			Signed(best.pct - curPct):sub(2), HourLabel(best.hour)), "ffffd200"
	end
	if level then return "About its usual price: fine to sell now.", "ffffffff" end
	return "No price history for it yet to tell: each hour at the auction house adds some.", "ffb0b0b0"
end

local function Ask(id)
	local m = ns.sdb.mats[id]
	return m and (m.manual or m.price)
end

-- Three lesser essences make one greater and one greater splits into three
-- lesser: a line when the other form fetches 3% more, and a short one for
-- the block; or nil.
function Sell.ConvertNote(id, now)
	if not now or now <= 0 then return nil end
	local greater, lesser = ns.LESSER_TO_GREATER[id], ns.GREATER_TO_LESSER[id]
	if greater then
		local pg = Ask(greater)
		if pg and pg / 3 >= now * 1.03 then
			local more = Signed((pg / 3 / now - 1) * 100):sub(2)
			return string.format("Three of these make one %s, which sells for %s: %s each, %s more. Combine them before you sell.",
				ns.MatName(greater), ns.Money(pg), ns.Money(floor(pg / 3)), more),
				string.format("Combine three into one %s: %s more.", ns.MatName(greater), more)
		end
	elseif lesser then
		local pl = Ask(lesser)
		if pl and pl * 3 >= now * 1.03 then
			local more = Signed((pl * 3 / now - 1) * 100):sub(2)
			return string.format("It splits into three %s at %s each, %s in all: %s more. Split it before you sell.",
				ns.MatName(lesser), ns.Money(pl), ns.Money(pl * 3), more),
				string.format("Split it into three %s: %s more.", ns.MatName(lesser), more)
		end
	end
	return nil
end

-- The panel's text for a material, and the suggestion (nil when there is
-- no price to suggest).
function Sell.TabLines(id)
	local others, own = Sell.Offers(id)
	-- nothing to go on until the auction house answers Blizzard's search
	local waiting = tab.resultsAt[id] == nil and #others == 0 and own.units == 0
	local s = (not waiting) and Sell.Suggest(id, others, own) or nil
	local cut = ns.db.cut or 0
	local now = (s and s.target and s.target.price) or (others[1] and others[1].price) or Ask(id)
	local lines = {}
	local advice, color = Sell.Advice(id, now)
	lines[1] = "|c" .. color .. advice .. "|r"

	if waiting then
		lines[#lines + 1] = "Reading its listings..."
	elseif s then
		local each = ns.Money(floor(s.price * (1 - cut / 100)))
		local step = (s.step > 1) and "1s" or "1c"
		local how
		if s.why == "under" then
			how = step .. " under the cheapest"
		elseif s.why == "cheap" then
			how = string.format("%s under %s: the %d at %s%s are far under the rest and sell first anyway", step,
				ns.Money(s.target.price), s.cheap.units, ns.Money(s.cheap.lo),
				(s.cheap.hi ~= s.cheap.lo) and ("-" .. ns.Money(s.cheap.hi)) or "")
		elseif s.why == "own" then
			how = s.alone and "the same as yours: only yours are listed" or "the same as yours, already in front of the rest"
		elseif s.why == "usual" then
			how = "its usual price: nobody else is selling it now"
		else
			how = "the last price seen: nobody else is selling it now"
		end
		lines[#lines + 1] = string.format("Suggested: |cffffffff%s|r each, %s. You get %s each after the %d%% cut.",
			ns.Money(s.price), how, each, cut)
	else
		lines[#lines + 1] = "No price to suggest: nobody is selling it, and it has no price history."
	end

	local yours = (own.units > 0) and string.format(" Yours: %d at %s.", own.units, ns.Money(own.price)) or ""
	if #others > 0 then
		local parts, total = {}, 0
		for i = 1, #others do
			total = total + others[i].qty
			if i <= 3 then parts[#parts + 1] = others[i].qty .. " at " .. ns.Money(others[i].price) end
		end
		lines[#lines + 1] = string.format("Cheapest now: %s - %d listed in all.%s", table.concat(parts, ", "), total, yours)
	elseif not waiting then
		lines[#lines + 1] = "Nobody else is selling it right now." .. yours
	end

	local usual, n = Sell.Usual(id)
	if usual then
		local vs = now and string.format(", now %s", Signed((now / usual.price - 1) * 100)) or ""
		lines[#lines + 1] = string.format("Usual price: %s, the median of %d hourly prices of the last %d days%s.",
			ns.Money(usual.price), usual.hours, usual.days, vs)
	else
		lines[#lines + 1] = string.format("Usual price: not known yet. It needs prices from %d hours at the auction house; %d so far.", USUAL_MIN, n)
	end

	local hours, ndays = Sell.Hours({ id })
	local ranked = Sell.Ranked(hours)
	local best = {}
	for i = 1, min(3, #ranked) do
		if ranked[i].pct > 0 then best[#best + 1] = HourLabel(ranked[i].hour) .. " " .. Signed(ranked[i].pct) end
	end
	local hr = tonumber(date("%H", time()))
	local cur = hours[hr]
	if #best > 0 then
		local nowText = (cur and cur.days >= MIN_DAYS) and string.format("; now, %s: %s", HourLabel(hr), Signed(cur.pct)) or ""
		lines[#lines + 1] = string.format("Sells best at %s against its day's usual price%s (from %d days).",
			table.concat(best, ", "), nowText, ndays)
	else
		lines[#lines + 1] = string.format("Best hours: not known yet. An hour of the day counts once it has prices from %d days; %d so far.",
			MIN_DAYS, ndays)
	end

	local convert, short = Sell.ConvertNote(id, now)
	if convert then lines[#lines + 1] = convert end
	return lines, s, others, own, waiting, short
end

-- The suggestion in a few words, for the block (the tooltip has it whole).
function Sell.ShortWhy(s)
	local step = (s.step > 1) and "1s" or "1c"
	if s.why == "under" then return step .. " under the cheapest" end
	if s.why == "cheap" then
		return string.format("%s under %s, past %s", step, ns.Money(s.target.price),
			(s.cheap.units == 1) and "1 cheap one" or (s.cheap.units .. " cheap ones"))
	end
	if s.why == "own" then return s.alone and "only yours are listed" or "the same as yours" end
	if s.why == "usual" then return "its usual price: nobody else sells it" end
	return "the last price seen: nobody else sells it"
end

local function SellFrame()
	local ah = AuctionHouseFrame
	return ah and ah.CommoditiesSellFrame
end

-- Auctionator's Selling tab, when Auctionator is there (it makes the tab
-- when the auction house first opens): the frame with the item for sale.
local function AtorFrame()
	local t = rawget(_G, "AuctionatorSellingFrame")
	return type(t) == "table" and t.SaleItemFrame or nil
end

local function SellItemID(sf)
	if not (sf and sf.GetItem) then return nil end
	local loc = sf:GetItem()
	if not loc or (loc.IsValid and not loc:IsValid()) then return nil end
	local ok, id = pcall(C_Item.GetItemID, loc)
	return ok and id or nil
end

-- Where an item is up for sale, and which: Blizzard's Sell tab or
-- Auctionator's Selling tab (only one shows at a time). Auctionator keeps
-- its item in itemInfo.
local function Selling()
	local sf = SellFrame()
	if sf and sf:IsVisible() then
		local id = SellItemID(sf)
		if id then return id, sf end
	end
	local sale = AtorFrame()
	if sale and sale:IsVisible() and type(sale.itemInfo) == "table" then
		local id = tonumber(sale.itemInfo.itemID)
		if id then return id, sale end
	end
	return nil
end

-- Text of the block: at most that many lines, cut short past them (the
-- tooltip has it whole).
local function BlockText(f, font, width, lines)
	local fs = Kit.Text(f, font)
	if fs.SetWordWrap then fs:SetWordWrap(true) end
	if fs.SetMaxLines then fs:SetMaxLines(lines) end
	fs:SetWidth(width)
	return fs
end

local function TextHeight(fs)
	local h = fs.GetStringHeight and tonumber((fs:GetStringHeight())) or nil
	return max(h or 0, 12)
end

local function UseButton(f)
	local b = Kit.Button(f, "Use this price", USE_W, 0, 0)
	b:SetScript("OnClick", function() Sell.UsePrice() end)
	b:SetScript("OnEnter", function(self)
		Kit.Tooltip(self, "Use this price", "Puts DE Sniper's suggested price in the price box. You still choose how many and press "
			.. ((tab.host == SellFrame()) and "Create Auction" or "Post") .. " yourself.")
	end)
	b:SetScript("OnLeave", Kit.HideTooltip)
	return b
end

-- Blizzard's Sell tab: a block under Create Auction.
local function BuildTab(sf)
	local f = CreateFrame("Frame", "DESniperSellTab", sf)
	f:SetSize(TAB_W, 60)
	-- Blizzard covers the Sell tab with an overlay for dropping items on it
	-- and lifts Create Auction above it: the block goes as high, or its
	-- button would not click
	local level = (tonumber((sf:GetFrameLevel())) or 0) + 20
	if sf.PostButton then level = max(level, tonumber((sf.PostButton:GetFrameLevel())) or 0) end
	f:SetFrameLevel(level)
	f:EnableMouse(true)
	f:SetScript("OnEnter", function(self) Sell.ShowTabTip(self) end)
	f:SetScript("OnLeave", Kit.HideTooltip)
	f.advice = BlockText(f, "GameFontHighlightSmall", TAB_W, 2)
	f.use = UseButton(f)
	f.price = BlockText(f, "GameFontHighlightSmall", TAB_W - USE_W - 6, 2)
	f.price:SetPoint("LEFT", f.use, "RIGHT", 6, 0)
	f.more = BlockText(f, "GameFontDisableSmall", TAB_W, 1)
	f:Hide()
	return f
end

-- Auctionator's Selling tab is full but for its title row, right of the
-- item's name: a strip there, two lines and the button.
local function BuildStrip(sale)
	local f = CreateFrame("Frame", "DESniperSellStrip", sale)
	f.strip = true
	f:SetFrameLevel((tonumber(((sale.TitleArea or sale):GetFrameLevel())) or 0) + 10)
	f:EnableMouse(true)
	f:SetScript("OnEnter", function(self) Sell.ShowTabTip(self) end)
	f:SetScript("OnLeave", Kit.HideTooltip)
	f.use = UseButton(f)
	f.use:ClearAllPoints()
	f.use:SetPoint("RIGHT", f, "RIGHT", 0, 0)
	-- one line each, cut short with "..." (the tooltip has them whole)
	f.advice = Kit.Text(f, "GameFontHighlightSmall")
	f.advice:SetPoint("TOPLEFT", f, "TOPLEFT", 0, -1)
	f.advice:SetPoint("TOPRIGHT", f.use, "TOPLEFT", -8, 0)
	f.price = Kit.Text(f, "GameFontHighlightSmall")
	f.price:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 0, 1)
	f.price:SetPoint("BOTTOMRIGHT", f.use, "BOTTOMLEFT", -8, 0)
	f:Hide()
	return f
end

-- Under Create Auction, inside the Sell tab: Blizzard leaves that space
-- empty, nothing else covers it, and it moves with the window.
function Sell.PlaceTab(f, sf)
	f:ClearAllPoints()
	if sf.PostButton then
		f:SetPoint("TOPLEFT", sf.PostButton, "BOTTOMLEFT", TAB_X, -TAB_GAP)
	else
		f:SetPoint("BOTTOMLEFT", sf, "BOTTOMLEFT", 18, 12)
	end
end

-- In Auctionator's title row, from the item's name (it moves with it) to
-- just short of Auctionator's refresh button.
function Sell.PlaceStrip(f, sale)
	f:ClearAllPoints()
	local title = sale.TitleArea
	if title and title.Text then
		f:SetPoint("TOPLEFT", title.Text, "TOPRIGHT", STRIP_GAP, 5)
		f:SetPoint("BOTTOMRIGHT", title, "BOTTOMRIGHT", STRIP_RIGHT, 0)
	else
		f:SetSize(TAB_W, 24)
		f:SetPoint("BOTTOMRIGHT", sale, "TOPRIGHT", STRIP_RIGHT, 2)
	end
end

-- Hovering the block or the strip: everything the panel knows.
function Sell.ShowTabTip(owner)
	if not (tab.id and tab.lines) then return end
	Kit.Tooltip(owner, "DE Sniper: selling " .. ns.MatName(tab.id), unpack(tab.lines))
end

-- Puts the suggestion in the price box of the tab it is shown in.
function Sell.UsePrice()
	local host, price = tab.host, tab.price
	if not (host and price and tab.id) then return end
	local where = ""
	if host == SellFrame() then
		if not host.PriceInput then return end
		host.PriceInput:SetAmount(price)
		if host.UpdatePostState then pcall(host.UpdatePostState, host) end
	else
		-- Auctionator's own way of setting it, so its bid price follows
		local ok = type(host.UpdateSalesPrice) == "function" and pcall(host.UpdateSalesPrice, host, price)
		if not ok then
			if not (host.Price and host.Price.SetAmount) then return end
			host.Price:SetAmount(price)
		end
		where = " in Auctionator"
	end
	ns.Debug("sell: %s price set to %d (%s)%s", ns.MatName(tab.id), price, tostring(tab.why), where)
end

function Sell.UpdateTab()
	local id, host = tab.id, tab.host
	if not (id and host) then return end
	local f = tab.frames[host]
	if not f then
		f = (host == SellFrame()) and BuildTab(host) or BuildStrip(host)
		tab.frames[host] = f
	end
	tab.frame = f
	local lines, s, others, _, waiting, convert = Sell.TabLines(id)
	tab.lines = lines
	tab.price, tab.why = s and s.price, s and s.why
	local price = s and string.format("|cffffffff%s|r each: %s", ns.Money(s.price), Sell.ShortWhy(s))
		or (waiting and "Reading its listings..." or "No price to suggest: nobody sells it and it has no history.")
	if s then f.use:Enable() else f.use:Disable() end
	if f.strip then
		Sell.PlaceStrip(f, host)
		-- what to do (for an essence worth combining or splitting, that
		-- first), and the price
		f.advice:SetText(convert and ("|cffffd200" .. convert .. "|r") or lines[1])
		f.price:SetText(s and ("Suggested " .. price) or price)
	else
		Sell.PlaceTab(f, host)
		f.advice:SetText(lines[1])
		f.price:SetText(price)
		f.more:SetText(convert and ("|cffffd200" .. convert .. "|r") or "DE Sniper - hover for listings, usual price, best hours")
		-- top to bottom: what to do, the price with its button, one more line
		f.advice:ClearAllPoints()
		f.advice:SetPoint("TOPLEFT", 0, 0)
		local y = -(TextHeight(f.advice) + 5)
		f.use:ClearAllPoints()
		f.use:SetPoint("TOPLEFT", 0, y)
		y = y - 22 - 4
		f.more:ClearAllPoints()
		f.more:SetPoint("TOPLEFT", 0, y)
		f:SetHeight(-y + TextHeight(f.more))
	end
	f:Show()
	if GameTooltip and GameTooltip:IsOwned(f) then Sell.ShowTabTip(f) end
	-- in the log once per item, with what the auction house said
	if not tab.logged and tab.resultsAt[id] and tab.resultsAt[id] >= (tab.since or 0) then
		tab.logged = true
		local usual = Sell.Usual(id)
		ns.Debug("sell: %s in %s, suggested %s (%s), cheapest %s of %d listed, usual %s",
			ns.MatName(id), f.strip and "Auctionator's Selling tab" or "the sell slot", tostring(tab.price), tostring(tab.why),
			tostring(others[1] and others[1].price), s and s.total or 0, tostring(usual and usual.price))
	end
end

-- An item went in or out of a sell tab, or one was shown or hidden.
function Sell.TabChanged()
	local id, host = Selling()
	if not (id and isMat[id]) then
		tab.id, tab.lines, tab.host = nil, nil, nil
		for _, fr in pairs(tab.frames) do
			if GameTooltip and GameTooltip:IsOwned(fr) then GameTooltip:Hide() end
			fr:Hide()
		end
		return
	end
	if tab.id ~= id or tab.host ~= host then
		tab.id, tab.logged, tab.since = id, nil, GetTime()
	end
	for h, fr in pairs(tab.frames) do
		if h ~= host then fr:Hide() end
	end
	tab.host = host
	Sell.UpdateTab()
end

-- Search results for a material came in (Blizzard's, Auctionator's or our
-- own).
function Sell.OnResults(id)
	if not id then return end
	tab.resultsAt[id] = GetTime()
	if tab.id == id and tab.frame and tab.frame:IsShown() then Sell.UpdateTab() end
end

-- What you list goes in the log, with the suggestion of the moment: from
-- either tab, since Auctionator posts through the same call.
function Sell.OnPosted(item, duration, quantity, unitPrice)
	local ok, id = pcall(C_Item.GetItemID, item)
	if not (ok and id and isMat[id]) then return end
	ns.Debug("posted: %s x%s at %s each (suggested %s)", ns.MatName(id), tostring(quantity), tostring(unitPrice),
		tostring(tab.id == id and tab.price or "-"))
end

-- Blizzard's auction house window exists once it has been opened: hook
-- its sell window then.
function Sell.HookTab()
	if not tab.postHooked and C_AuctionHouse and C_AuctionHouse.PostCommodity and hooksecurefunc then
		tab.postHooked = true
		hooksecurefunc(C_AuctionHouse, "PostCommodity", Sell.OnPosted)
	end
	if tab.hooked then return end
	local sf = SellFrame()
	if not (sf and sf.SetItem and hooksecurefunc) then return end
	tab.hooked = true
	hooksecurefunc(sf, "SetItem", function() Sell.TabChanged() end)
	if sf.HookScript then
		sf:HookScript("OnShow", function() Sell.TabChanged() end)
		sf:HookScript("OnHide", function() Sell.TabChanged() end)
	end
	Sell.TabChanged()
end

-- Auctionator's item frame runs Update whenever its item changes.
function Sell.HookAuctionator()
	if tab.atorHooked then return end
	local sale = AtorFrame()
	if not (sale and type(sale.Update) == "function" and hooksecurefunc) then return end
	tab.atorHooked = true
	hooksecurefunc(sale, "Update", function() Sell.TabChanged() end)
	if sale.HookScript then
		sale:HookScript("OnShow", function() Sell.TabChanged() end)
		sale:HookScript("OnHide", function() Sell.TabChanged() end)
	end
	ns.Debug("sell: Auctionator's Selling tab found")
	Sell.TabChanged()
end

local function HookAll()
	Sell.HookTab()
	Sell.HookAuctionator()
end

function Sell.OnAuctionHouse(open)
	if not open then return end
	HookAll()
	-- Blizzard's window and Auctionator's tabs may come a moment later
	if C_Timer and C_Timer.After then
		C_Timer.After(0, HookAll)
		C_Timer.After(1, HookAll)
	end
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
