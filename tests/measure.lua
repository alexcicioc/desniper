-- Freshness, query and CPU measurements for DE Sniper in the simulated
-- auction house (tests/mock.lua). Not a pass/fail test: it prints numbers.
-- Usage, from the repository root: python3 tests/measure.py
--
-- The simulated server answers a query in 0.5 s and accepts the next one
-- 1 s after the last (about one query a second). Real servers differ; the
-- window's timing line (/des timing) shows the real figures.

local function P(s) io.write(tostring(s), "\n") io.flush() end
local Mock = dofile("tests/mock.lua")
local ADDON = "DESniper"

local MAT_BASE = { 300, 400, 900, 1500, 2500, 450, 1500, 450, 1500, 700, 2100, 900, 2700, 1500, 4500, 1000, 4000, 1500, 6000, 3000, 9000, 25999, 60000, 50000 }

-- A market of `nGreen` green and `nBlue` blue items, priced from half to
-- four times their disenchant value; material prices known from before.
local function world(nGreen, nBlue, seed)
	Mock.reset()
	math.randomseed(seed or 42)
	local ns = Mock.load(ADDON)
	for i, id in ipairs(ns.MAT_ORDER) do
		local p = MAT_BASE[i] or 1000
		Mock.AH.commodities[id] = { { p, 50 }, { p + 50, 100 } }
		ns.StoreMatPrice(id, p)
	end
	local id = 20000
	local function addItems(n, quality)
		for _ = 1, n do
			id = id + 1
			local weapon = math.random() < 0.3
			local ilvl = math.random(quality == 3 and 25 or 15, quality == 3 and 63 or 60)
			Mock.item(id, { name = "Item " .. id, classID = weapon and 2 or 4, quality = quality, ilvl = ilvl,
				equipLoc = weapon and "INVTYPE_WEAPON" or "INVTYPE_LEGS" })
			local value = ns.Value(quality, weapon and "weapon" or "armor", ilvl) or 1000
			for _ = 1, math.random(1, 3) do
				Mock.auction(id, math.max(1, math.floor(value * (0.55 + math.random() * 3.5))))
			end
		end
	end
	addItems(nGreen, 2)
	addItems(nBlue or 0, 3)
	Mock.AH.pageSize = 50
	Mock.AH.latency, Mock.AH.cooldown = 0.5, 1.0
	return ns
end

local function counts(from)
	local c = {}
	for i = from or 1, #Mock.AH.log do
		local k = Mock.AH.log[i].kind
		c[k] = (c[k] or 0) + 1
	end
	local parts = {}
	for k, v in pairs(c) do parts[#parts + 1] = k .. "=" .. v end
	table.sort(parts)
	return table.concat(parts, " ")
end

local function bigStack(ns, n)
	Mock.item(30001, { name = "Big Stack", classID = 4, quality = 2, ilvl = 40, equipLoc = "INVTYPE_LEGS" })
	local v = ns.Value(2, "armor", 40)
	for i = 1, n do Mock.auction(30001, math.floor(v * 0.5) + i) end
end

local function fmt(t) return t and string.format("%.0f s", t) or "never" end

P("== A. Opening the auction house: time to the first READY item ==")
do
	local ns = world(600, 120)
	ns.db.auto = true
	local t0 = GetTime()
	Mock.fire("AUCTION_HOUSE_SHOW")
	local firstReady, firstBrowse
	for _ = 1, 2400 do
		Mock.advance(0.1)
		if not firstBrowse then
			for _, e in ipairs(Mock.AH.log) do if e.kind == "browse" then firstBrowse = e.at - t0 break end end
		end
		if not firstReady and ns.B.state == "ARMED" then firstReady = GetTime() - t0 end
		if firstReady and not ns.S.scanning then break end
	end
	P(string.format("  first listing query after %.1f s; first READY after %.1f s; queries: %s",
		firstBrowse or -1, firstReady or -1, counts()))
end

P("== B. A new, unwatched item listed while you keep pressing Buy (every 2 s) ==")
do
	local ns = world(600, 120)
	ns.db.auto, ns.db.autoSecs, ns.db.fullSecs = true, 30, 120
	bigStack(ns, 150)
	Mock.fire("AUCTION_HOUSE_SHOW")
	Mock.advance(120)
	Mock.item(30002, { name = "New Bargain", classID = 4, quality = 2, ilvl = 58, equipLoc = "INVTYPE_LEGS" })
	Mock.auction(30002, math.floor(ns.Value(2, "armor", 58) * 0.3))
	local t0, seen, presses, bids0 = GetTime(), nil, 0, Mock.calls("bid")
	for step = 1, 3000 do
		Mock.advance(0.1)
		if step % 20 == 0 then
			ns.B.Press()
			presses = presses + 1
		end
		if not seen and ns.S.byKey["30002:0:0"] then seen = GetTime() - t0 end
	end
	P(string.format("  new item listed after %s; %d presses bought %d", fmt(seen), presses, Mock.calls("bid") - bids0))
end

P("== B2. The same, with an item left READY and no presses ==")
do
	local ns = world(600, 0, 7)
	ns.db.auto, ns.db.autoSecs, ns.db.fullSecs = true, 30, 120
	bigStack(ns, 5)
	Mock.fire("AUCTION_HOUSE_SHOW")
	Mock.advance(120)
	Mock.item(30002, { name = "New Bargain", classID = 4, quality = 2, ilvl = 58, equipLoc = "INVTYPE_LEGS" })
	Mock.auction(30002, 100)
	local t0, seen, b0 = GetTime(), nil, Mock.calls("browse")
	for _ = 1, 6000 do
		Mock.advance(0.1)
		if not seen and ns.S.byKey["30002:0:0"] then seen = GetTime() - t0 end
	end
	P(string.format("  new item listed after %s; full scans in 10 min: %d", fmt(seen), Mock.calls("browse") - b0))
end

P("== C. A full scan: when a find on its first page becomes buyable ==")
do
	local ns = world(1500, 200)
	ns.db.auto = false
	Mock.fire("AUCTION_HOUSE_SHOW")
	Mock.advance(0.2)
	ns.StartScan()
	Mock.advance(400)
	Mock.item(30003, { name = "Cheap Find", classID = 4, quality = 2, ilvl = 50, equipLoc = "INVTYPE_LEGS" })
	Mock.auction(30003, 1)
	local t0 = GetTime()
	ns.StartScan(false, true)
	local visible, done
	for _ = 1, 4000 do
		Mock.advance(0.1)
		if not visible and ns.S.byKey["30003:0:0"] then visible = GetTime() - t0 end
		if not done and not ns.S.scanning then done = GetTime() - t0 end
		if visible and done then break end
	end
	P(string.format("  scan took %.0f s; the find became buyable after %.0f s", done or -1, visible or -1))
end

P("== D. Presses lost to material re-pricing (10 minutes, a press every 2 s) ==")
do
	local ns = world(300, 60)
	ns.db.auto, ns.db.autoSecs = true, 30
	bigStack(ns, 400)
	Mock.fire("AUCTION_HOUSE_SHOW")
	Mock.advance(90)
	local lost, presses = 0, 0
	local orig = ns.Notice
	ns.Notice = function(text, s)
		if text and text:find("Re%-pricing") then lost = lost + 1 end
		return orig(text, s)
	end
	local bids0, q0 = Mock.calls("bid"), #Mock.AH.log
	for step = 1, 6000 do
		Mock.advance(0.1)
		if step % 20 == 0 then
			presses = presses + 1
			ns.B.Press()
		end
	end
	P(string.format("  %d presses: %d bought, %d lost to re-pricing; queries: %s",
		presses, Mock.calls("bid") - bids0, lost, counts(q0 + 1)))
end

P("== F. Someone else buys the READY listing ==")
do
	Mock.reset()
	local ns = Mock.load(ADDON)
	for _, id in ipairs(ns.MAT_ORDER) do
		Mock.AH.commodities[id] = { { 1000, 50 } }
		ns.StoreMatPrice(id, 1000)
	end
	Mock.AH.latency, Mock.AH.cooldown = 0.5, 1.0
	ns.db.auto, ns.db.autoSecs, ns.db.matSecs = true, 30, 9999
	Mock.item(30001, { name = "Stack", classID = 4, quality = 2, ilvl = 40, equipLoc = "INVTYPE_LEGS" })
	local v = ns.Value(2, "armor", 40)
	local first = Mock.auction(30001, math.floor(v * 0.4))
	Mock.auction(30001, math.floor(v * 0.45))
	Mock.fire("AUCTION_HOUSE_SHOW")
	Mock.advance(60)
	local was = ns.B.listing and ns.B.listing.price
	Mock.removeAuction(first)
	Mock.advance(65)
	P(string.format("  READY at %s, then sold; a minute later the READY line says %s (live cheapest %d)",
		tostring(was), tostring(ns.B.listing and ns.B.listing.price), math.floor(v * 0.45)))
	ns.B.Press()
	Mock.advance(2)
	local afterOne = ns.S.session.count
	ns.B.Press()
	Mock.advance(2)
	P(string.format("  bought after the first press: %d; after the second: %d", afterOne, ns.S.session.count))
end

P("== E. CPU per call (this machine's Lua 5.1; WoW's is in the same range) ==")
do
	local ns = world(1500, 200)
	Mock.fire("AUCTION_HOUSE_SHOW")
	Mock.advance(0.2)
	ns.StartScan()
	Mock.advance(500)
	P("  rows listed: " .. #ns.S.rows)
	local function bench(label, n, fn)
		collectgarbage("collect")
		local m0 = collectgarbage("count")
		local t = os.clock()
		for _ = 1, n do fn() end
		local dt = (os.clock() - t) / n * 1000
		local kb = (collectgarbage("count") - m0) / n
		P(string.format("  %-36s %8.3f ms  %7.1f KB garbage", label, dt, kb))
	end
	bench("MatsNeeded", 500, function() ns.MatsNeeded() end)
	bench("ApplyLimits (re-value every row)", 50, function() ns.ApplyLimits() end)
	bench("SortRows", 200, function() ns.SortRows() end)
	bench("window update", 200, function() ns.S.needSort = true ns.UI.Update() end)
	bench("Tick (idle, window open)", 2000, function() ns.Tick() end)
	Mock.bagSize = { [0] = 16, [1] = 20, [2] = 20, [3] = 20, [4] = 20, [5] = 0 }
	for i = 1, 80 do Mock.give(20000 + i) end
	ns.D.Show()
	bench("disenchant window refresh", 200, function() ns.D.Refresh() end)
	for i = 1, 3000 do
		ns.db.log[#ns.db.log + 1] = { t = time() - i * 60, id = 20000 + (i % 500), price = 1000, value = 1100, sc = ns.scope, q = 2, kind = "armor", ilvl = 30 }
	end
	for i = 1, 5000 do
		ns.db.des[#ns.db.des + 1] = { t = time() - i * 30, id = 20000 + (i % 500), q = 2, kind = "armor", ilvl = 30, bk = "2:armor:26",
			out = { [ns.MAT_ORDER[2]] = 2 }, mp = { [ns.MAT_ORDER[2]] = 400 }, sc = ns.scope, paid = 1000 }
	end
	bench("statistics (3000 buys, 5000 DEs)", 5, function() ns.Stats.Compute("all") end)
end
