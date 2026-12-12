-- DE Sniper: profit statistics from what was paid and what the disenchants
-- really gave.

local ADDON, ns = ...
local Kit = ns.Kit

local St = {}
ns.Stats = St

local floor, max, min, abs = math.floor, math.max, math.min, math.abs

----------------------------------------------------------------------
-- Numbers
----------------------------------------------------------------------

St.PERIODS = { { "today", "Today" }, { "7d", "7 days" }, { "30d", "30 days" }, { "all", "All" } }

function St.Since(period)
	local now = time()
	if period == "today" then
		local t = date and date("*t", now)
		if t then return now - (t.hour * 3600 + t.min * 60 + t.sec) end
		return now - 86400
	elseif period == "7d" then
		return now - 7 * 86400
	elseif period == "30d" then
		return now - 30 * 86400
	end
	return 0
end

local function Mine(e)
	return e.sc == nil or e.sc == ns.scope
end

-- Everything the window shows, for one period. Purchases count by when they
-- were bought, disenchants by when they were disenchanted; what is still
-- waiting to be disenchanted counts whenever it was bought.
function St.Compute(period)
	local since = St.Since(period)
	local db = ns.db
	local r = {
		period = period,
		bought = { n = 0, paid = 0, ev = 0 },
		done = { n = 0, paid = 0, ev = 0, now = 0, at = 0, avg = 0 }, -- bought here, then disenchanted
		other = { n = 0, now = 0, at = 0, avg = 0 },                   -- disenchants of items bought elsewhere
		stock = { n = 0, paid = 0, ev = 0 },                           -- bought, not disenchanted yet
		all = { n = 0, at = 0, avg = 0 },                              -- every disenchant of a known item
		kinds = {}, mats = {},
		-- green dust and essence: got, the table's average (exp) and what the
		-- addon counts at a Salvager (counted); at it by armor and weapons too
		salv = {
			yes = { n = 0, got = 0, exp = 0, counted = 0 }, no = { n = 0, got = 0, exp = 0, counted = 0 },
			armor = { n = 0, got = 0, exp = 0, counted = 0 }, weapon = { n = 0, got = 0, exp = 0, counted = 0 },
		},
	}
	local log = db.log
	for i = 1, #log do
		local e = log[i]
		if Mine(e) then
			if (e.t or 0) >= since then
				r.bought.n = r.bought.n + 1
				r.bought.paid = r.bought.paid + e.price
				r.bought.ev = r.bought.ev + (e.value or 0)
			end
			-- bought in the last 30 days and not disenchanted yet (older ones were
			-- most likely sold or kept)
			if e.id and not e.de and (e.t or 0) >= time() - 30 * 86400 then
				r.stock.n = r.stock.n + 1
				r.stock.paid = r.stock.paid + e.price
				r.stock.ev = r.stock.ev + (e.value or 0)
			end
		end
	end
	local des = db.des
	for i = 1, #des do
		local d = des[i]
		if Mine(d) and (d.t or 0) >= since then
			local now = ns.OutValue(d.out)
			local at = ns.OutValue(d.out, d.mp)
			local expOut, bracket
			if d.q then expOut, bracket = ns.ExpectedOut(d.q, d.kind, d.ilvl) end
			-- what an average disenchant of this kind was worth that day
			local avg = expOut and bracket and ns.OutValue(expOut, d.mp) or nil
			if d.paid then
				local x = r.done
				x.n, x.paid, x.ev = x.n + 1, x.paid + d.paid, x.ev + (d.ev or 0)
				x.now, x.at, x.avg = x.now + now, x.at + at, x.avg + (avg or at)
			else
				local x = r.other
				x.n, x.now, x.at, x.avg = x.n + 1, x.now + now, x.at + at, x.avg + (avg or at)
			end
			if avg then
				r.all.n, r.all.at, r.all.avg = r.all.n + 1, r.all.at + at, r.all.avg + avg
				local key = d.bk or ns.BKey(d.q, d.kind, d.ilvl) or "?"
				local k = r.kinds[key]
				if not k then
					k = { key = key, label = ns.BKeyLabel(key), n = 0, at = 0, avg = 0, nb = 0, paid = 0, nowB = 0 }
					r.kinds[key] = k
				end
				k.n, k.at, k.avg = k.n + 1, k.at + at, k.avg + avg
				if d.paid then k.nb, k.paid, k.nowB = k.nb + 1, k.paid + d.paid, k.nowB + now end
				for id, e in pairs(expOut) do
					local m = r.mats[id]
					if not m then
						m = { id = id, got = 0, exp = 0 }
						r.mats[id] = m
					end
					m.exp = m.exp + e
				end
				for id, q in pairs(d.out or {}) do
					local m = r.mats[id]
					if not m then
						m = { id = id, got = 0, exp = 0 }
						r.mats[id] = m
					end
					m.got = m.got + q
				end
				-- the Arcane Salvager: dust and essence from greens, with and without it
				if d.q == 2 then
					local got, exp, counted = 0, 0, 0
					for j = 1, #bracket.drops do
						local dr = bracket.drops[j]
						if dr.max > dr.min then
							got = got + ((d.out or {})[dr.mat] or 0)
							exp = exp + dr.chance * dr.avg
							counted = counted + dr.chance * dr.avg * ns.SalvagerFactor(2, dr, true, d.kind)
						end
					end
					if exp > 0 then
						local groups = { d.salv and r.salv.yes or r.salv.no, d.salv and r.salv[d.kind] or nil }
						for g = 1, #groups do
							local s = groups[g]
							s.n, s.got, s.exp, s.counted = s.n + 1, s.got + got, s.exp + exp, s.counted + counted
						end
					end
				end
			end
		end
	end
	-- lists for the tables
	r.kindList = {}
	for _, k in pairs(r.kinds) do r.kindList[#r.kindList + 1] = k end
	table.sort(r.kindList, function(a, b) return a.n > b.n or (a.n == b.n and a.label < b.label) end)
	r.matList = {}
	for _, m in pairs(r.mats) do
		if m.got > 0 or m.exp >= 0.05 then r.matList[#r.matList + 1] = m end
	end
	table.sort(r.matList, function(a, b)
		local va, vb = a.got * (ns.MatPrice(a.id) or 0), b.got * (ns.MatPrice(b.id) or 0)
		if va ~= vb then return va > vb end
		return a.exp > b.exp
	end)
	return r
end

local function Pct(a, b)
	if not b or b == 0 then return nil end
	return a / b * 100
end

-- "+12%", "-3%"
local function Signed(pct)
	if not pct then return "-" end
	return string.format("%s%.0f%%", pct >= 0 and "+" or "", pct)
end

local function Colored(v, text)
	return "|c" .. Kit.ProfitColor(v) .. text .. "|r"
end

local function SignedMoney(v)
	return Colored(v, (v >= 0 and "+" or "-") .. ns.PlainMoney(v))
end

-- The summary as lines of text.
function St.Lines(r)
	local lines = {}
	local b, d, o, s = r.bought, r.done, r.other, r.stock
	lines[#lines + 1] = string.format("Bought: |cffffffff%d|r for %s, worth %s by the addon's estimate when bought.",
		b.n, ns.Money(b.paid), ns.Money(b.ev))
	if d.n > 0 then
		lines[#lines + 1] = string.format("Bought and disenchanted: |cffffffff%d|r - paid %s, got materials worth %s today (%s at the prices of the day).",
			d.n, ns.Money(d.paid), ns.Money(d.now), ns.Money(d.at))
		local real = d.now - d.paid
		lines[#lines + 1] = string.format("Real profit: %s (%s on what was paid) at today's prices, %s at the prices of the day. The addon expected %s.",
			SignedMoney(real), Signed(Pct(real, d.paid)), SignedMoney(d.at - d.paid), SignedMoney(d.ev - d.paid))
	else
		lines[#lines + 1] = "Bought and disenchanted: none yet in this period. Disenchant what you bought to see the real profit."
		lines[#lines + 1] = ""
	end
	if r.all.n > 0 then
		local luck = Pct(r.all.at - r.all.avg, r.all.avg)
		lines[#lines + 1] = string.format("Materials against the averages the addon uses: %s over %d disenchants%s.",
			Colored((r.all.at - r.all.avg), Signed(luck)), r.all.n,
			(r.all.n < 50) and " (still mostly luck at this count)" or "")
	else
		lines[#lines + 1] = "No disenchants recorded in this period."
	end
	lines[#lines + 1] = string.format("Waiting to be disenchanted (bought in the last 30 days): |cffffffff%d|r, paid %s, expected %s.", s.n, ns.Money(s.paid), ns.Money(s.ev))
	if o.n > 0 then
		lines[#lines + 1] = string.format("Other disenchants (not bought with DE Sniper): %d, materials worth %s today.", o.n, ns.Money(o.now))
	end
	local y = r.salv.yes
	if y.n > 0 then
		lines[#lines + 1] = string.format("|c%sArcane Salvager|r: %s.", Kit.SALV_COLOR, St.SalvagerText(r))
	end
	return lines
end

-- What the Salvager gave, against the table and against what the addon
-- counts for it: the line for chat and the table's tooltip.
local SALV_ENOUGH = 30
function St.SalvagerText(r)
	local y, n = r.salv.yes, r.salv.no
	local function vs(a)
		return string.format("%s against %s", Signed(Pct(a.got - a.exp, a.exp)), Signed(Pct(a.counted - a.exp, a.exp)))
	end
	local t = string.format("dust and essence from greens at it came %s over the table's average in %d disenchants, against %s counted",
		Signed(Pct(y.got - y.exp, y.exp)), y.n, Signed(Pct(y.counted - y.exp, y.exp)))
	if y.n < SALV_ENOUGH then
		t = t .. string.format(" (too few to tell yet: from %d on)", SALV_ENOUGH)
	end
	-- armor and weapons apart, and whose figure each is counted by
	local kinds = {}
	for _, k in ipairs({ "armor", "weapon" }) do
		local a = r.salv[k]
		if a.n > 0 then
			local _, whose = ns.SalvagerExtra(k)
			kinds[#kinds + 1] = string.format("%s %s in %d%s: %s", (k == "armor") and "armor" or "weapons", vs(a), a.n,
				(a.n < SALV_ENOUGH) and ", too few to tell" or "",
				(whose == "yours") and "your own figure" or string.format("the author's figure until you have %d", ns.SALVAGER_ENOUGH))
		end
	end
	if #kinds > 0 then t = t .. " (" .. table.concat(kinds, "; ") .. ")" end
	if n.n > 0 then
		t = t .. string.format("; without it %s in %d", Signed(Pct(n.got - n.exp, n.exp)), n.n)
	end
	return t
end

local GREY = "ff808080"

local TIP = {
	bought = "Everything bought with DE Sniper in this period: how many, what you paid, and what the addon expected it to be worth when you bought it.",
	done = "Items bought with DE Sniper and disenchanted in this period. Expected: what the addon expected them to be worth when bought. Got: what their materials are worth at today's prices, after the AH cut. Profit: got minus paid. vs avg: their materials against an average disenchant of the same items (a few dozen disenchants are mostly luck).",
	day = "The same disenchants with every material at its price on the day it was disenchanted, instead of today's.",
	none = "Nothing bought with DE Sniper was disenchanted in this period. Disenchant what you bought to see the real profit.",
	stock = "Bought with DE Sniper in the last 30 days, whatever the period, and not disenchanted yet: what you paid and what the addon expects them to be worth. Older purchases were most likely sold or kept.",
	other = "Disenchants of items not bought with DE Sniper: what their materials are worth at today's prices, after the AH cut, and against an average disenchant of the same items.",
}

-- The summary as rows of the table at the top of the window. A row has a
-- label and any of: n (items), paid, exp (expected), got, profit (copper,
-- with pct), luck (percent against an average disenchant, coloured by the
-- sign of luckV), note (text in the profit column, in noteColor); tip says
-- what it counts.
function St.Rows(r)
	local rows = {}
	local b, d, o, s = r.bought, r.done, r.other, r.stock
	rows[#rows + 1] = { label = "Bought", n = b.n, paid = b.n > 0 and b.paid or nil, exp = b.n > 0 and b.ev or nil, tip = TIP.bought }
	if d.n > 0 then
		rows[#rows + 1] = {
			label = "Bought and disenchanted", n = d.n, paid = d.paid, exp = d.ev, got = d.now,
			profit = d.now - d.paid, pct = Pct(d.now - d.paid, d.paid),
			luck = Pct(d.at - d.avg, d.avg), luckV = d.at - d.avg, tip = TIP.done,
		}
		rows[#rows + 1] = {
			label = "at the day's prices", title = "At the day's prices", sub = true, got = d.at,
			profit = d.at - d.paid, pct = Pct(d.at - d.paid, d.paid), tip = TIP.day,
		}
	else
		rows[#rows + 1] = { label = "Bought and disenchanted", n = 0, note = "none yet", noteColor = GREY, tip = TIP.none }
	end
	rows[#rows + 1] = { label = "Waiting to disenchant", n = s.n, paid = s.n > 0 and s.paid or nil, exp = s.n > 0 and s.ev or nil, tip = TIP.stock }
	if o.n > 0 then
		rows[#rows + 1] = {
			label = "Other disenchants", n = o.n, got = o.now,
			luck = Pct(o.at - o.avg, o.avg), luckV = o.at - o.avg, tip = TIP.other,
		}
	end
	local y = r.salv.yes
	if y.n > 0 then
		local gy = Pct(y.got - y.exp, y.exp)
		local row = { label = "Arcane Salvager", labelColor = Kit.SALV_COLOR, n = y.n, luck = gy, luckV = y.got - y.exp }
		if y.n >= SALV_ENOUGH then
			row.note, row.noteColor = string.format("%s counted", Signed(Pct(y.counted - y.exp, y.exp))), Kit.SALV_COLOR
		else
			row.note, row.noteColor = "too few to tell", GREY
		end
		local text = St.SalvagerText(r)
		row.tip = text:sub(1, 1):upper() .. text:sub(2) .. ". "
			.. string.format("The Salvager column counts each stack of dust and essence a little larger, armor and weapons apart: "
			.. "by what your own disenchants there gave once you have %d of a kind, before that by the author's. Shards gain nothing.", ns.SALVAGER_ENOUGH)
		rows[#rows + 1] = row
	end
	return rows
end

-- A short version for /des stats chat.
function St.ChatSummary(period)
	local r = St.Compute(period or ns.db.statsPeriod or "7d")
	local lines = St.Lines(r)
	for i = 1, #lines do
		if lines[i] ~= "" then print("  " .. lines[i]) end
	end
end

----------------------------------------------------------------------
-- Window
----------------------------------------------------------------------

local WIDTH, HEIGHT = 640, 480
local SUM_TOP, SUM_ROWS = 58, 6
local KIND_TOP, KIND_ROWS = 170, 8
local MAT_TOP, MAT_ROWS = 318, 7
local f, kindLines, matLines, sumLines = nil, {}, {}, {}
local kindOffset, matOffset = 0, 0
local cache

local SUM_COLS = {
	{ id = "label",  x = 10,  w = 156, justify = "LEFT",  title = "" },
	{ id = "n",      x = 170, w = 44,  justify = "RIGHT", title = "Items" },
	{ id = "paid",   x = 218, w = 76,  justify = "RIGHT", title = "Paid" },
	{ id = "exp",    x = 298, w = 76,  justify = "RIGHT", title = "Expected" },
	{ id = "got",    x = 378, w = 76,  justify = "RIGHT", title = "Got" },
	{ id = "luck",   x = 458, w = 46,  justify = "RIGHT", title = "vs avg" },
	{ id = "profit", x = 508, w = 122, justify = "RIGHT", title = "Profit" },
}
local KIND_COLS = {
	{ id = "label", x = 10,  w = 150, justify = "LEFT",  title = "Kind of item" },
	{ id = "n",     x = 164, w = 60,  justify = "RIGHT", title = "DE'd" },
	{ id = "avg",   x = 228, w = 72,  justify = "RIGHT", title = "Average" },
	{ id = "got",   x = 304, w = 72,  justify = "RIGHT", title = "Got" },
	{ id = "luck",  x = 380, w = 50,  justify = "RIGHT", title = "vs avg" },
	{ id = "paid",  x = 434, w = 72,  justify = "RIGHT", title = "Paid avg" },
	{ id = "profit", x = 510, w = 120, justify = "RIGHT", title = "Real profit" },
}
local MAT_COLS = {
	{ id = "name",  x = 10,  w = 200, justify = "LEFT",  title = "Material" },
	{ id = "got",   x = 214, w = 60,  justify = "RIGHT", title = "Got" },
	{ id = "exp",   x = 278, w = 70,  justify = "RIGHT", title = "Expected" },
	{ id = "luck",  x = 352, w = 60,  justify = "RIGHT", title = "vs avg" },
	{ id = "price", x = 416, w = 80,  justify = "RIGHT", title = "Price now" },
	{ id = "worth", x = 500, w = 130, justify = "RIGHT", title = "Worth now" },
}

local KIND_TIP = "Per kind of item (same disenchant results): how many were disenchanted, what the average disenchant of that kind was worth at the prices of the day, what they really gave, and the difference. Paid and profit count the ones bought with DE Sniper, at today's prices, after the AH cut."
local MAT_TIP = "Every material that came out, against the number the disenchant tables expect for the same items. A material far from its expectation over many disenchants means the table is off for WoW Forever."

function St.Invalidate()
	cache = nil
	if f and f:IsShown() then St.Update() end
end

local function Wheel(frame, which)
	frame:EnableMouseWheel(true)
	frame:SetScript("OnMouseWheel", function(_, delta)
		if which == "kind" then
			kindOffset = max(kindOffset - delta, 0)
		else
			matOffset = max(matOffset - delta, 0)
		end
		St.Update()
	end)
end

local function Build()
	f = Kit.Window("DESniperStatsFrame", WIDTH, HEIGHT, "DE Sniper - Profit statistics", "statsPos")
	f.periodButtons = {}
	for i, p in ipairs(St.PERIODS) do
		local b = Kit.Button(f, p[2], 70, 10 + (i - 1) * 74, -30)
		b:SetScript("OnClick", function()
			ns.db.statsPeriod = p[1]
			cache = nil
			kindOffset, matOffset = 0, 0
			St.Update()
		end)
		b.period = p[1]
		f.periodButtons[i] = b
	end
	f.deButton = Kit.Button(f, "Disenchant", 90, WIDTH - 100, -30)
	f.deButton:SetScript("OnClick", function() if ns.D then ns.D.Show() end end)
	f.sellButton = Kit.Button(f, "When to sell", 100, WIDTH - 204, -30)
	f.sellButton:SetScript("OnClick", function() if ns.Sell then ns.Sell.Show() end end)

	local _
	_, sumLines = Kit.Table(f, SUM_COLS, SUM_TOP, SUM_ROWS, 14, WIDTH - 12)
	for i = 1, SUM_ROWS do
		sumLines[i]:SetScript("OnEnter", function(self)
			local row = self.sum
			if row and row.tip then Kit.Tooltip(self, row.title or row.label, row.tip) end
		end)
		sumLines[i]:SetScript("OnLeave", Kit.HideTooltip)
	end
	St.sumLines = sumLines

	Kit.Rule(f, KIND_TOP - 4)
	local kh
	kh, kindLines = Kit.Table(f, KIND_COLS, KIND_TOP, KIND_ROWS, 14, WIDTH - 12)
	local kArea = CreateFrame("Frame", nil, f)
	kArea:SetPoint("TOPLEFT", 0, -KIND_TOP)
	kArea:SetSize(WIDTH, 14 + KIND_ROWS * 14)
	Wheel(kArea, "kind")
	local kTip = CreateFrame("Frame", nil, f)
	kTip:SetPoint("TOPLEFT", 6, -KIND_TOP)
	kTip:SetSize(WIDTH - 12, 14)
	kTip:EnableMouse(true)
	kTip:SetScript("OnEnter", function(self) Kit.Tooltip(self, "By kind of item", KIND_TIP) end)
	kTip:SetScript("OnLeave", Kit.HideTooltip)

	Kit.Rule(f, MAT_TOP - 4)
	local mh
	mh, matLines = Kit.Table(f, MAT_COLS, MAT_TOP, MAT_ROWS, 14, WIDTH - 12)
	local mArea = CreateFrame("Frame", nil, f)
	mArea:SetPoint("TOPLEFT", 0, -MAT_TOP)
	mArea:SetSize(WIDTH, 14 + MAT_ROWS * 14)
	Wheel(mArea, "mat")
	local mTip = CreateFrame("Frame", nil, f)
	mTip:SetPoint("TOPLEFT", 6, -MAT_TOP)
	mTip:SetSize(WIDTH - 12, 14)
	mTip:EnableMouse(true)
	mTip:SetScript("OnEnter", function(self) Kit.Tooltip(self, "Materials", MAT_TIP) end)
	mTip:SetScript("OnLeave", Kit.HideTooltip)

	f.foot = Kit.Text(f, "GameFontDisableSmall")
	f.foot:SetPoint("BOTTOMLEFT", 12, 8)
	f.foot:SetPoint("RIGHT", f, "RIGHT", -12, 0)
	if f.foot.SetWordWrap then f.foot:SetWordWrap(true) end -- two lines rather than cut short
	f:HookScript("OnShow", function() St.Update() end)
end

function St.Update()
	if not f or not f:IsShown() then return end
	local period = ns.db.statsPeriod or "7d"
	if not cache or cache.period ~= period then cache = St.Compute(period) end
	local r = cache
	for _, b in ipairs(f.periodButtons) do
		if b.period == period then b:Disable() else b:Enable() end
	end

	local rows = St.Rows(r)
	for i = 1, SUM_ROWS do
		local l = sumLines[i]
		local row = rows[i]
		l.sum = row
		if row then
			local c = l.cells
			c.label:SetText(row.sub and ("    " .. row.label) or row.label)
			c.label:SetTextColor(Kit.RGB(row.labelColor or (row.sub and "ffb0b0b0") or "ffffffff"))
			c.n:SetText(row.n and tostring(row.n) or "")
			Kit.SetMoney(c.paid, row.paid)
			Kit.SetMoney(c.exp, row.exp)
			Kit.SetMoney(c.got, row.got)
			c.luck:SetText(row.luck and Colored(row.luckV, Signed(row.luck)) or "")
			if row.profit then
				Kit.SetMoney(c.profit, row.profit, Kit.ProfitColor(row.profit), row.pct and ("  " .. Signed(row.pct)) or nil)
			else
				c.profit:SetTextColor(Kit.RGB(row.noteColor or "ffffffff"))
				c.profit:SetText(row.note or "")
			end
			l:Show()
		else
			l:Hide()
		end
	end

	local kl = r.kindList
	kindOffset = min(kindOffset, max(#kl - KIND_ROWS, 0))
	for i = 1, KIND_ROWS do
		local l = kindLines[i]
		local k = kl[i + kindOffset]
		if k then
			local c = l.cells
			c.label:SetText(k.label)
			c.n:SetText(k.nb > 0 and string.format("%d (%d)", k.n, k.nb) or tostring(k.n))
			Kit.SetMoney(c.avg, floor(k.avg / k.n))
			Kit.SetMoney(c.got, floor(k.at / k.n))
			local luck = Pct(k.at - k.avg, k.avg)
			c.luck:SetText(Colored(k.at - k.avg, Signed(luck)))
			if k.nb > 0 then
				Kit.SetMoney(c.paid, floor(k.paid / k.nb))
				local p = k.nowB - k.paid
				Kit.SetMoney(c.profit, p, Kit.ProfitColor(p), string.format("  %s", Signed(Pct(p, k.paid))))
			else
				c.paid:SetText("")
				c.profit:SetText("")
			end
			l:Show()
		else
			l:Hide()
		end
	end

	local ml = r.matList
	matOffset = min(matOffset, max(#ml - MAT_ROWS, 0))
	for i = 1, MAT_ROWS do
		local l = matLines[i]
		local m = ml[i + matOffset]
		if m then
			local c = l.cells
			c.name:SetText(ns.MatName(m.id))
			c.got:SetText(tostring(m.got))
			c.exp:SetText(string.format("%.1f", m.exp))
			local luck = Pct(m.got - m.exp, m.exp)
			c.luck:SetText(m.exp > 0 and Colored(m.got - m.exp, Signed(luck)) or "")
			local p = ns.MatPrice(m.id)
			Kit.SetMoney(c.price, p and floor(p + 0.5))
			Kit.SetMoney(c.worth, p and floor(m.got * p * (1 - ns.db.cut / 100)))
			l:Show()
		else
			l:Hide()
		end
	end

	local ids = {}
	for i = 1, #ml do if ml[i].got > 0 then ids[#ids + 1] = ml[i].id end end
	local age = (#ids > 0) and ns.MatsAge(ids) or nil
	local ageText = age and (", last priced " .. ((age > 3600) and "|cffff9020" or "") .. ns.Ago(age) .. " ago|r") or ""
	f.foot:SetText(string.format("Worth = lowest AH price%s, less the %d%% cut; deposits and undercuts not counted. DE'd (n): n bought with DE Sniper. Hover a line of the summary for what it counts.",
		ageText, ns.db.cut))
end

function St.Show()
	if not f then Build() end
	f:Place(0, 40)
	cache = nil
	f:Show()
	St.Update()
end

function St.Hide()
	if f then f:Hide() end
end

function St.Toggle()
	if f and f:IsShown() then St.Hide() else St.Show() end
end

function St.IsShown()
	return f ~= nil and f:IsShown() and true or false
end
