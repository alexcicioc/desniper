-- Scenario tests for DE Sniper, run under Lua 5.1 against tests/mock.lua.
-- Usage, from the repository root: python3 tests/run.py

local ROOT = TEST_ROOT or "."
local Mock = dofile(ROOT .. "/tests/mock.lua")
local ADDON_DIR = ROOT .. "/DESniper"

local passed, failed = 0, 0
local current = "?"

local function check(cond, what)
	if cond then
		passed = passed + 1
	else
		failed = failed + 1
		io.write(string.format("  FAIL [%s] %s\n", current, what))
	end
end

local function eq(got, want, what)
	check(got == want, string.format("%s: got %s, want %s", what, tostring(got), tostring(want)))
end

local function scenario(name, fn)
	current = name
	local ok, err = xpcall(fn, debug.traceback)
	if not ok then
		failed = failed + 1
		io.write(string.format("  ERROR [%s] %s\n", name, tostring(err)))
	end
end

-- Material ids used below.
local SOUL, G_ASTRAL, L_ASTRAL, L_GLIM, STRANGE, S_GLIM, S_GLOW = 11083, 11082, 10998, 11084, 10940, 10978, 11138
local G_MAGIC = 10939

local function world()
	Mock.reset()
	Mock.item(1001, { name = "Bandit Cloak", classID = 4, quality = 2, ilvl = 28, equipLoc = "INVTYPE_CLOAK" })
	Mock.item(1002, { name = "Rusty Sword", classID = 2, quality = 2, ilvl = 22, equipLoc = "INVTYPE_WEAPON" })
	Mock.item(1003, { name = "Knight's Breastplate", classID = 4, quality = 3, ilvl = 33, equipLoc = "INVTYPE_CHEST" })
	Mock.item(1004, { name = "Green Shirt", classID = 4, quality = 2, ilvl = 28, equipLoc = "INVTYPE_BODY" })
	Mock.item(1006, { name = "Pricey Bracers", classID = 4, quality = 2, ilvl = 28, equipLoc = "INVTYPE_WRIST" })
	local c = Mock.AH.commodities
	c[SOUL] = { { 400, 50 } }
	c[G_ASTRAL] = { { 1500, 20 } }
	c[L_ASTRAL] = { { 450, 30 } }
	c[G_MAGIC] = { { 500, 30 } } -- what the sword's essence is worth: what Lesser Astral Essence was
	c[L_GLIM] = { { 4000, 12 } }
	c[STRANGE] = { { 300, 100 } }
	c[S_GLIM] = { { 2500, 15 } }
	c[S_GLOW] = { { 6000, 11 } }
end

local function open(ns)
	Mock.fire("AUCTION_HOUSE_SHOW")
	Mock.advance(0.2)
end

local function start()
	local ns = Mock.load(ADDON_DIR)
	open(ns)
	return ns
end

-- Materials asked one by one, as for a client that does not answer them all
-- in one query: for the scenarios about a single lookup's tries and waits.
local function oneByOne(ns)
	ns.S.noMatKeys = true
	return ns
end

local function scan(ns, seconds)
	check(ns.StartScan(), "scan starts")
	Mock.advance(seconds or 40)
	check(not ns.S.scanning, "scan finished")
end

local function press(ns)
	ns.B.Press()
	Mock.advance(1.5)
end

-- The first line of the log containing `text` (plain), or nil.
local function logHas(ns, text)
	local log = ns.db.debugLog or {}
	for i = 1, #log do
		if log[i]:find(text, 1, true) then return log[i] end
	end
	return nil
end

-- How many times the auction house was asked for this item.
-- How often a material was asked since log entry `from`: on its own, or in
-- a query for all of them at once.
local function asked(id, from)
	local n = 0
	for i = from or 1, #Mock.AH.log do
		local e = Mock.AH.log[i]
		if e.kind == "search" and e.detail == id then n = n + 1 end
		if e.kind == "matkeys" then
			for _, x in ipairs(e.ids or {}) do
				if x == id then n = n + 1 end
			end
		end
	end
	return n
end

local function alive(ns)
	local n = 0
	for _, r in ipairs(ns.S.rows) do if r.alive then n = n + 1 end end
	return n
end

----------------------------------------------------------------------

scenario("money", function()
	world()
	local ns = Mock.load(ADDON_DIR)
	eq(ns.ParseMoney("1g 20s"), 12000, "1g 20s")
	eq(ns.ParseMoney("45s"), 4500, "45s")
	eq(ns.ParseMoney("150"), 150, "bare number is copper")
	eq(ns.ParseMoney("1g2s3c"), 10203, "1g2s3c")
	eq(ns.ParseMoney("abc"), nil, "garbage")
	eq(ns.ParseMoney("5x"), nil, "bad unit")
	check(ns.Money(12345):find("1"), "money formats")
	check(ns.Money(-50):sub(1, 1) == "-", "negative money")
end)

scenario("valuation", function()
	world()
	local ns = start()
	Mock.auction(1001, 500)
	scan(ns)
	eq(ns.RawMatPrice(STRANGE), 300, "strange dust")
	eq(ns.RawMatPrice(SOUL), 400, "soul dust")
	eq(ns.MatPrice(L_ASTRAL), 500, "lesser astral worth a third of a greater")
	eq(ns.MatPrice(G_ASTRAL), 1500, "greater astral")
	local net, gross = ns.Value(2, "armor", 28)
	eq(gross, 1100, "green armor ilvl 28 gross")
	eq(net, 1045, "green armor ilvl 28 net of 5% cut")
	eq(ns.MaxPrice(net), 836, "max price is 80% of net")
	local wnet, wgross = ns.Value(2, "weapon", 22)
	eq(wgross, 1037, "green weapon ilvl 22 gross")
	eq(wnet, 985, "green weapon ilvl 22 net")
	eq((ns.Value(3, "armor", 33)), 5700, "blue ilvl 33 net")
	eq(ns.Value(4, "armor", 20), nil, "no table for low epics")
	eq(ns.Bracket(2, "armor", 61).lo, 61, "top bracket")
end)

scenario("full flow", function()
	world()
	local ns = start()
	Mock.AH.noAnswer[16204] = true -- one material search that never answers
	Mock.auction(1001, 500)
	Mock.auction(1001, 520)
	Mock.auction(1001, 900)   -- above the 836 limit
	Mock.auction(1002, 700)
	Mock.auction(1003, 3000)
	Mock.auction(1004, 10)    -- a shirt: cannot be disenchanted
	Mock.auction(1006, 2000)  -- above its limit: never listed
	scan(ns)
	eq(#ns.S.rows, 3, "three candidates")
	eq(ns.B.state, "ARMED", "armed after scan")
	eq(ns.B.row.id, 1003, "best profit first")
	eq(Mock.calls("bid"), 0, "nothing bought without a press")

	press(ns)
	eq(Mock.calls("bid"), 1, "one press, one purchase")
	eq(ns.B.state, "ARMED", "armed on the next item")
	eq(ns.B.row.id, 1001, "then the cloak")
	eq(ns.B.listing.price, 500, "cheapest cloak first")
	press(ns)
	eq(ns.B.listing.price, 520, "second cloak")
	press(ns)
	eq(ns.B.row.id, 1002, "the 900 cloak is skipped as over the limit")
	press(ns)
	eq(ns.B.state, "DONE", "queue finished")
	eq(Mock.calls("bid"), 4, "four purchases")
	eq(ns.S.session.spent, 4720, "spent")
	eq(Mock.AH.money, 100 * 10000 - 4720, "gold really left the purse")
	eq(#ns.db.log, 4, "log")
	eq(Mock.AH.violations, 0, "never queried while throttled")
	-- pressing during a pending purchase must not double-buy
	for _, a in ipairs(Mock.AH.auctions) do check(a.buyout >= 900 or a.itemID == 1004, "only over-limit and non-DE auctions remain") end
end)

scenario("one press never buys twice", function()
	world()
	local ns = start()
	Mock.auction(1001, 500)
	Mock.auction(1001, 505)
	scan(ns)
	ns.B.Press() ns.B.Press() ns.B.Press() -- hammering the key before the server answers
	Mock.advance(1.5)
	eq(Mock.calls("bid"), 1, "extra presses while buying are ignored")
end)

scenario("price ceiling", function()
	world()
	local ns = start()
	Mock.auction(1001, 837) -- one copper over the limit
	scan(ns)
	eq(alive(ns), 0, "not a candidate")
	eq(#ns.S.rows, 1, "listed greyed as a near miss")
	eq(ns.S.rows[1].status, "over", "marked over the limit")
	eq(ns.B.state, "DONE", "nothing armed")
	check(ns.StatusText():find("below your margin", 1, true), "status explains the greyed rows")
	press(ns) press(ns)
	eq(Mock.calls("bid"), 0, "never bought")
	-- clicking a near miss checks it live; the buy key alone still cannot buy it
	ns.B.Select(ns.S.rows[1])
	Mock.advance(2)
	eq(ns.B.state, "OVER", "stops and explains instead of doing nothing")
	check(ns.StatusText():find("Not bought", 1, true) and ns.StatusText():find("margin", 1, true), "status says why")
	local code, why = ns.WhyNot(ns.B.row, ns.B.listing.price)
	eq(code, "margin", "reason: margin")
	ns.db.minMargin, ns.db.minProfit = 0, 5000
	ns.Reprice(ns.B.row)
	eq((ns.WhyNot(ns.B.row, 837)), "profit", "reason: profit too small")
	ns.db.minProfit, ns.db.maxItemPrice = 100, 300
	ns.Reprice(ns.B.row)
	eq((ns.WhyNot(ns.B.row, 837)), "cap", "reason: price cap")
	eq((ns.WhyNot(ns.B.row, 5000)), "loss", "reason: no profit")
	eq(ns.WhyNot(ns.B.row, 200), nil, "a passing price has no reason")
	ns.db.minMargin, ns.db.maxItemPrice = 25, 0
	ns.Reprice(ns.B.row)
	press(ns)
	eq(Mock.calls("bid"), 0, "not bought by the buy key")
	check(ns.NoticeText() ~= nil, "and the press says why nothing happened")
	-- near misses can be switched off
	ns.B.Skip()
	ns.Slash("near off")
	Mock.advance(11)
	scan(ns)
	eq(#ns.S.rows, 0, "with near off it is not listed at all")
end)

scenario("enchanter-made wands are never candidates", function()
	world()
	local ns = start()
	Mock.item(249234, { name = "Dreambough Wand", classID = 2, quality = 2, ilvl = 48, equipLoc = "INVTYPE_RANGEDRIGHT" })
	Mock.item(11288, { name = "Greater Magic Wand", classID = 2, quality = 2, ilvl = 23, equipLoc = "INVTYPE_RANGEDRIGHT" })
	Mock.AH.commodities[11175] = { { 19200, 40 } } -- greater nether essence, as in the report
	Mock.AH.commodities[11176] = { { 1735, 40 } }
	Mock.AH.commodities[11178] = { { 17900, 40 } }
	for _ = 1, 25 do Mock.auction(249234, 17000) end
	Mock.auction(11288, 5)
	scan(ns)
	check((ns.Value(2, "weapon", 48)) > 17000, "the wand would look profitable by the tables")
	eq(#ns.S.rows, 0, "but it is not listed")
	press(ns)
	eq(Mock.calls("bid"), 0, "and not bought")
end)

scenario("many copies under the limit asks first", function()
	world()
	local ns = start()
	ns.db.confirm = "always"
	for _ = 1, 6 do Mock.auction(1001, 500) end
	scan(ns)
	eq(ns.B.state, "CHECK", "stopped to ask")
	check(ns.StatusText():find("check this item"), "status explains")
	press(ns) press(ns)
	eq(Mock.calls("bid"), 0, "the buy key does nothing")
	ns.B.Accept()
	eq(ns.B.state, "ARMED", "accept arms it")
	eq(ns.db.trusted[1001], true, "item trusted from now on")
	press(ns) press(ns)
	eq(Mock.calls("bid"), 2, "buys normally afterwards")
	Mock.advance(11)
	scan(ns)
	eq(ns.B.state, "ARMED", "not asked again after a rescan")
	ns.Slash("untrust 1001")
	Mock.auction(1001, 500) Mock.auction(1001, 500) -- back to six copies
	Mock.fire("AUCTION_HOUSE_CLOSED") -- come back later
	open(ns)
	scan(ns)
	eq(ns.B.state, "CHECK", "asked again once untrusted")
	ns.B.Skip()
	eq(ns.B.state, "DONE", "skip moves on")
	ns.Slash("bulk 0")
	ns.Slash("forget")
	scan(ns)
	eq(ns.B.state, "ARMED", "bulk check off")
end)

scenario("jump stop", function()
	world()
	local ns = start()
	ns.db.confirm = "always"
	Mock.auction(1001, 500)
	Mock.auction(1001, 510)
	Mock.auction(1001, 700) -- still under the 836 limit, but +37% on the last price paid
	scan(ns)
	press(ns) press(ns)
	eq(Mock.calls("bid"), 2, "two cheap ones bought")
	eq(ns.B.state, "JUMP", "stopped on the jump")
	press(ns) press(ns) press(ns)
	eq(Mock.calls("bid"), 2, "the buy key does nothing while stopped")
	check(ns.StatusText():find("STOPPED"), "status explains the stop")
	ns.B.Accept()
	eq(ns.B.state, "ARMED", "accept arms it")
	press(ns)
	eq(Mock.calls("bid"), 3, "bought after accepting")
end)

scenario("jump skip mode", function()
	world()
	local ns = start()
	ns.db.confirm = "always"
	ns.db.jumpAction = "skip"
	Mock.auction(1001, 500)
	Mock.auction(1001, 700)
	Mock.auction(1002, 600)
	scan(ns)
	press(ns) press(ns)
	eq(Mock.calls("bid"), 2, "cloak at 500 and sword at 600, not the 700 cloak")
	eq(ns.S.byKey["1001:0:0"].status, "jump", "row marked as jump")
	eq(ns.B.state, "DONE", "moved on by itself")
	-- the buy key rescans when the queue is empty; the 700 cloak must stay skipped
	Mock.advance(12)
	ns.B.Press()
	Mock.advance(40)
	check(not ns.S.scanning, "rescan finished")
	eq(#ns.S.rows, 0, "the 700 cloak stays off the list: a jump over the price paid")
	eq(ns.B.state, "DONE", "nothing armed")
	press(ns)
	eq(Mock.calls("bid"), 2, "and not bought on later presses")
end)

scenario("a rescan cannot undo a jump stop", function()
	world()
	local ns = start()
	ns.db.confirm = "always"
	Mock.auction(1001, 500)
	Mock.auction(1001, 700)
	scan(ns)
	press(ns)
	eq(ns.B.state, "JUMP", "stopped at 700 after paying 500")
	scan(ns) -- the user rescans instead of deciding
	eq(ns.B.state, "JUMP", "still stopped: 700 is measured against the 500 that was paid")
	press(ns)
	eq(Mock.calls("bid"), 1, "nothing more bought")
	ns.B.Skip()
	eq(#ns.S.rows, 0, "a skipped row leaves the list")
	scan(ns)
	eq(#ns.S.rows, 0, "and the skip is remembered across a rescan")
	eq(ns.B.state, "DONE", "nothing armed")
	ns.Slash("forget")
	eq(next(ns.S.memory), nil, "memory cleared")
	scan(ns)
	eq(ns.B.state, "ARMED", "after forgetting, 700 is simply the listed price")
	press(ns)
	eq(Mock.calls("bid"), 2, "and can be bought")
end)

scenario("jump off", function()
	world()
	local ns = start()
	ns.db.jumpPct = 0
	Mock.auction(1001, 500)
	Mock.auction(1001, 800)
	scan(ns)
	press(ns) press(ns)
	eq(Mock.calls("bid"), 2, "with jump off only the ceiling applies")
end)

scenario("sold before the press", function()
	world()
	local ns = start()
	local first = Mock.auction(1001, 500)
	Mock.auction(1001, 520)
	scan(ns)
	eq(ns.B.listing.id, first, "armed on the 500 listing")
	Mock.removeAuction(first) -- someone else buys it
	press(ns)
	eq(ns.S.session.count, 0, "nothing counted as bought")
	eq(ns.B.state, "ARMED", "re-read and armed again")
	eq(ns.B.listing.price, 520, "now on the live cheapest")
	eq(ns.B.row.missed, 1, "miss recorded")
	press(ns)
	eq(ns.S.session.count, 1, "second press buys the real listing")
	eq(ns.S.session.spent, 520, "paid the price that was shown")
end)

scenario("stale browse price", function()
	world()
	local ns = start()
	ns.db.confirm = "always"
	Mock.auction(1001, 800)
	Mock.AH.browseOverride["1001:0:0"] = 300 -- the browse list still shows a listing that is gone
	Mock.auction(1002, 900)
	Mock.AH.browseOverride["1002:0:0"] = 200
	scan(ns)
	eq(#ns.S.rows, 2, "both listed from the stale prices")
	-- the sword's live price (900) is over its 788 limit; the cloak's (800) is
	-- under its limit but far above the 300 that was shown
	Mock.advance(3)
	eq(ns.S.byKey["1002:0:0"].status, "over", "sword dropped: live price over the limit")
	eq(ns.B.state, "JUMP", "cloak stops for confirmation")
	eq(ns.B.row.shownPrice, 800, "list now shows the live price")
	press(ns)
	eq(Mock.calls("bid"), 0, "nothing bought at a price that was never shown")
end)

scenario("material spike", function()
	world()
	local ns = start()
	ns.sdb.mats[SOUL] = { price = 400, hist = { 400, 410, 390 }, histAt = time() }
	Mock.AH.commodities[SOUL] = { { 2000, 50 } } -- someone resets the market
	Mock.auction(1001, 900)
	scan(ns)
	local used, cur, med = ns.RawMatPrice(SOUL)
	eq(cur, 2000, "today's price read")
	eq(med, 400, "median of history")
	eq(used, 400, "the lower one is used")
	eq(alive(ns), 0, "the 900 cloak is not a deal on real prices")
	ns.db.conservative = false
	eq(ns.RawMatPrice(SOUL), 2000, "switch off and today's price is used")
end)

scenario("reserve and money", function()
	world()
	local ns = start()
	Mock.AH.money = 1000
	ns.db.reserve = 600
	Mock.auction(1001, 500)
	scan(ns)
	press(ns)
	eq(ns.B.state, "NOMONEY", "stops at the reserve")
	eq(Mock.calls("bid"), 0, "no purchase")
	ns.db.reserve = 0
	press(ns) -- re-arms
	press(ns)
	eq(Mock.calls("bid"), 1, "buys once the reserve allows")
end)

scenario("busy error", function()
	world()
	local ns = start()
	Mock.auction(1001, 500)
	scan(ns)
	Mock.AH.busyOnce = true
	press(ns)
	eq(ns.B.state, "ARMED", "busy: same listing stays armed")
	eq(ns.S.session.count, 0, "not counted")
	press(ns)
	eq(ns.S.session.count, 1, "second try buys")
end)

scenario("bid-only and own auctions", function()
	world()
	local ns = start()
	Mock.auction(1001, 300, { bidOnly = true })
	Mock.auction(1001, 400, { mine = true })
	Mock.auction(1001, 500)
	ns.db.jumpPct = 0
	scan(ns)
	eq(ns.B.state, "ARMED", "armed")
	eq(ns.B.listing.price, 500, "skips the bid-only and own listings")
end)

scenario("uncached item", function()
	world()
	local ns = start()
	Mock.item(1005, { name = "Mystery Helm", classID = 4, quality = 2, ilvl = 28, equipLoc = "INVTYPE_HEAD", cached = false })
	Mock.auction(1005, 450)
	scan(ns)
	eq(#ns.S.rows, 1, "added once item data arrived")
	eq(ns.S.rows[1].ilvl, 28, "item level from item data")
	eq(ns.B.state, "ARMED", "and armed")
end)

scenario("item level from the item key", function()
	world()
	local ns = start()
	Mock.auction(1001, 450, { level = 28, suffix = 77 })
	Mock.auction(1001, 460, { level = 28, suffix = 78 })
	scan(ns)
	eq(#ns.S.rows, 2, "each suffix is its own row")
	press(ns) press(ns)
	eq(Mock.calls("bid"), 2, "both bought")
end)

scenario("search that never answers", function()
	world()
	local ns = start()
	Mock.auction(1001, 500)
	Mock.auction(1002, 700)
	scan(ns)
	-- now make the cloak's search silent and force a re-read
	Mock.AH.noAnswer[1001] = true
	ns.B.Select(ns.S.byKey["1001:0:0"])
	ns.S.byKey["1001:0:0"].listings = nil
	ns.B.Target(ns.S.byKey["1001:0:0"])
	Mock.advance(20)
	eq(ns.S.byKey["1001:0:0"], nil, "gives up on the silent item and drops it")
	eq(ns.B.row.id, 1002, "and moves to the next")
	eq(ns.B.state, "ARMED", "armed on the sword")
end)

scenario("paging stops early", function()
	world()
	local ns = start()
	Mock.auction(1001, 500)
	for i = 1, 9 do
		Mock.item(2000 + i, { name = "Expensive " .. i, classID = 4, quality = 2, ilvl = 28 })
		Mock.auction(2000 + i, 50000 + i)
	end
	scan(ns)
	eq(#ns.S.rows, 1, "one candidate")
	eq(Mock.calls("more"), 0, "stopped on the first page: it already reached past the limit")
end)

scenario("auction house closes mid-scan", function()
	world()
	local ns = start()
	Mock.auction(1001, 500)
	ns.StartScan()
	Mock.advance(1)
	Mock.fire("AUCTION_HOUSE_CLOSED")
	Mock.advance(5)
	check(not ns.S.scanning, "scan abandoned")
	ns.B.Press()
	eq(Mock.calls("bid"), 0, "no purchase while closed")
	local before = #Mock.AH.log
	Mock.advance(5)
	eq(#Mock.AH.log, before, "no queries while closed")
	open(ns)
	ns.B.Press() -- the buy key starts a scan when idle
	Mock.advance(40)
	eq(ns.B.state, "ARMED", "scans and arms after reopening")
	eq(Mock.AH.violations, 0, "throttle respected")
end)

scenario("slash commands", function()
	world()
	local ns = start()
	ns.Slash("margin 10")         eq(ns.db.minMargin, 10, "margin")
	ns.Slash("margin 5000")       eq(ns.db.minMargin, 10, "margin out of range ignored")
	ns.Slash("max 80")            eq(ns.db.minMargin, 25, "old 'max 80' means a 25% margin")
	ns.Slash("auto 20")           eq(ns.db.auto, true, "auto on") eq(ns.db.autoSecs, 20, "auto seconds")
	ns.Slash("auto 3")            eq(ns.db.autoSecs, 10, "auto seconds floor")
	ns.Slash("auto off")          eq(ns.db.auto, false, "auto off")
	ns.Slash("full 300")          eq(ns.db.fullSecs, 300, "full scan interval")
	ns.Slash("sound off")         eq(ns.db.sound, false, "sound")
	ns.Slash("hot") ns.Slash("hot clear")
	ns.Slash("minprofit 2s")      eq(ns.db.minProfit, 200, "minprofit")
	ns.Slash("cap 1g")            eq(ns.db.maxItemPrice, 10000, "cap")
	ns.Slash("jump 0")            eq(ns.db.jumpPct, 0, "jump")
	ns.Slash("jumpmode skip")     eq(ns.db.jumpAction, "skip", "jumpmode")
	ns.Slash("reserve 5g")        eq(ns.db.reserve, 50000, "reserve")
	ns.Slash("quality blue off")  eq(ns.db.qualities[3], false, "quality")
	ns.Slash("conservative off")  eq(ns.db.conservative, false, "conservative")
	ns.Slash("sort roi")          eq(ns.db.sort, "pct", "sort by margin")
	ns.Slash("sort profit")       eq(ns.db.sort, "profit", "sort by profit")
	ns.Slash("price 11083 5s")    eq(ns.sdb.mats[11083].manual, 500, "manual price")
	eq(ns.RawMatPrice(11083), 500, "manual price wins")
	ns.Slash("price 11083 clear") eq(ns.sdb.mats[11083].manual, nil, "manual price cleared")
	ns.Slash("ignore |cff1eff00|Hitem:1001::::|h[Bandit Cloak]|h|r")
	eq(ns.db.ignore[1001] and ns.db.ignore[1001].name, "Bandit Cloak", "ignore by link, kept with its name")
	ns.Slash("unignore 1001")     eq(ns.db.ignore[1001], nil, "unignore")
	ns.Slash("key f")             eq(ns.db.key, "F", "key")
	ns.Slash("mats") ns.Slash("stats") ns.Slash("settings") ns.Slash("help") ns.Slash("nonsense")
	ns.Slash("key none")          eq(ns.db.key, nil, "key removed")
	eq(ns.db.debug, true, "the log is on from the start")
	ns.Slash("debug off")         eq(ns.db.debug, false, "log off")
	ns.Slash("debug")             eq(ns.db.debug, true, "a bare /des debug turns it back on")
	Mock.auction(1001, 500)
	ns.db.qualities[3] = true
	scan(ns) press(ns)
	check(#ns.db.debugLog > 10, "log recorded")
	ns.Slash("debug dump")
	ns.Slash("trace off")         eq(ns.db.debug, false, "/des trace is the same command")
end)

scenario("changing a limit re-checks the armed listing", function()
	world()
	local ns = start()
	Mock.auction(1001, 800)
	scan(ns)
	eq(ns.B.state, "ARMED", "armed at 800 under the default 836 limit")
	ns.Slash("max 70") -- limit drops to 731
	eq(ns.B.state, "DONE", "disarmed at once")
	press(ns)
	eq(Mock.calls("bid"), 0, "not bought")
end)

scenario("window and buy button", function()
	world()
	local ns = start()
	Mock.auction(1001, 500)
	Mock.auction(1001, 505)
	Mock.auction(1003, 3000)
	Mock.advance(0.3)
	check(DESniperFrame and DESniperFrame:IsShown(), "window opens with the auction house")
	ns.Slash("key f")
	eq(Mock.bindings["F"], "DESniperBuyButton", "buy key bound while open")
	scan(ns)
	ns.UI.Update()
	-- a key press reaches the button as a down click and an up click
	DESniperBuyButton:Click("LeftButton", true)
	DESniperBuyButton:Click("LeftButton", false)
	Mock.advance(1.5)
	eq(Mock.calls("bid"), 1, "down + up is one purchase")
	-- a client that only reports the release
	DESniperBuyButton:Click("LeftButton", false)
	Mock.advance(1.5)
	eq(Mock.calls("bid"), 2, "release-only click also buys once")
	ns.UI.Update()
	-- hammering the button while a purchase is pending
	for _ = 1, 5 do
		DESniperBuyButton:Click("LeftButton", true)
		DESniperBuyButton:Click("LeftButton", false)
	end
	Mock.advance(1.5)
	eq(Mock.calls("bid"), 3, "five rapid presses, one purchase")
	Mock.fire("AUCTION_HOUSE_CLOSED")
	check(not DESniperFrame:IsShown(), "window closes with the auction house")
	eq(Mock.bindings["F"], nil, "buy key released")
end)

scenario("status text in every state", function()
	world()
	local ns = start()
	check(type(ns.StatusText()) == "string", "idle")
	Mock.auction(1001, 500)
	ns.StartScan()
	Mock.advance(0.5)
	check(ns.StatusText():find("materials"), "pricing materials")
	Mock.advance(40)
	check(ns.StatusText():find("READY"), "ready")
	check(#ns.Breakdown(ns.B.row) >= 4, "breakdown lines")
	local sawConversion = false
	local gauntlets = { quality = 2, kind = "armor", ilvl = 22 } -- Lesser Astral Essence, a third of a greater
	ns.Reprice(gauntlets)
	for _, line in ipairs(ns.Breakdown(gauntlets)) do
		if line[2]:find("1/3 greater", 1, true) then sawConversion = true end
	end
	check(sawConversion, "breakdown says when an essence is valued through its other form")
	check(type(ns.LimitsText()) == "string" and type(ns.SessionText()) == "string", "footer texts")
	press(ns)
	check(ns.StatusText():find("finished") or ns.StatusText():find("Nothing"), "done")
end)

scenario("every widget script runs", function()
	world()
	local ns = start()
	Mock.auction(1001, 500)
	Mock.auction(1001, 700)
	Mock.auction(1002, 600)
	Mock.auction(1003, 3000)
	Mock.advance(0.3)
	scan(ns)
	ns.UI.Update()
	local rowsSeen = 0
	local snapshot = {}
	for i, w in ipairs(Mock.widgets()) do snapshot[i] = w end
	for _, w in ipairs(snapshot) do
		local sc = w._scripts
		if w.row and sc.OnEnter then
			rowsSeen = rowsSeen + 1
			sc.OnEnter(w)
			sc.OnLeave(w)
		end
	end
	check(rowsSeen == 3, "three rows drawn, got " .. rowsSeen)
	-- header buttons and window scripts
	for _, w in ipairs(snapshot) do
		local sc = w._scripts
		if not w.row and w ~= DESniperBuyButton then
			if sc.OnEnter then sc.OnEnter(w) end
			if sc.OnLeave then sc.OnLeave(w) end
		end
		if sc.OnMouseWheel then sc.OnMouseWheel(w, 1) sc.OnMouseWheel(w, -1) end
		if sc.OnDragStart then sc.OnDragStart(w) sc.OnDragStop(w) end
	end
	check(ns.db.pos ~= nil, "window position saved after a drag")
	-- left-click a row to target it, right-click to ignore it
	local sword
	for _, w in ipairs(snapshot) do
		if w.row and w.row.id == 1002 then sword = w end
	end
	sword._scripts.OnClick(sword, "LeftButton")
	Mock.advance(2)
	eq(ns.B.row.id, 1002, "left-click targets the row")
	sword._scripts.OnClick(sword, "RightButton")
	check(Mock.menu ~= nil, "right-click opens a menu")
	check(Mock.menuClick("Ignore permanently"), "ignore the item from it")
	check(ns.db.ignore[1002] ~= nil, "the item is ignored")
	check(ns.B.row == nil or ns.B.row.id ~= 1002, "and moves off it")
	Mock.advance(2)
	ns.UI.Update()
	ns.UI.Toggle() ns.UI.Toggle()
	scan(ns)
	eq(ns.S.byKey["1002:0:0"], nil, "ignored item is not listed again")
end)

scenario("settings from 0.1 are carried over", function()
	world()
	DESniperDB = { maxPricePct = 90, minProfit = 50 }
	local ns = Mock.load(ADDON_DIR)
	eq(ns.db.minMargin, 11, "90% of value becomes an 11% margin")
	eq(ns.db.maxPricePct, nil, "old setting removed")
	eq(ns.db.minProfit, 50, "other settings kept")
	eq(ns.db.auto, false, "auto refresh is off until asked for")
end)

scenario("lowering the margin takes effect at once", function()
	world()
	local ns = start()
	Mock.auction(1001, 900) -- value 1045: 16% margin, below the default 25%
	scan(ns)
	eq(ns.B.state, "DONE", "nothing to buy at 25%")
	eq(ns.S.rows[1].near, true, "listed greyed")
	-- type 10 into the Min margin box
	DESniperFrame.margin:SetText("10")
	DESniperFrame.margin:GetScript("OnEditFocusLost")(DESniperFrame.margin)
	eq(ns.db.minMargin, 10, "box sets the margin")
	Mock.advance(2)
	eq(ns.B.state, "ARMED", "the greyed row became buyable without a rescan")
	eq(ns.S.rows[1].alive, true, "row is a candidate now")
	press(ns)
	eq(Mock.calls("bid"), 1, "and is bought")
	eq(#ns.S.rows, 0, "a bought row leaves the list")
	-- min profit box
	DESniperFrame.minProfit:SetText("2s 50c")
	DESniperFrame.minProfit:GetScript("OnEditFocusLost")(DESniperFrame.minProfit)
	eq(ns.db.minProfit, 250, "min profit box")
	DESniperFrame.minProfit:SetText("rubbish")
	DESniperFrame.minProfit:GetScript("OnEditFocusLost")(DESniperFrame.minProfit)
	eq(ns.db.minProfit, 250, "nonsense is ignored")
	eq(DESniperFrame.minProfit:GetText(), "2s 50c", "and the box shows the real value again")
	-- escape leaves the setting alone
	DESniperFrame.margin:SetText("77")
	DESniperFrame.margin:GetScript("OnEscapePressed")(DESniperFrame.margin)
	DESniperFrame.margin:GetScript("OnEditFocusLost")(DESniperFrame.margin)
	eq(ns.db.minMargin, 10, "escape cancels the edit")
	-- raising it again greys rows out
	ns.db.minProfit = 100
	Mock.auction(1001, 900)
	Mock.advance(6)
	scan(ns)
	eq(ns.B.state, "ARMED", "armed at 10%")
	ns.Slash("margin 25")
	eq(ns.B.state, "DONE", "disarmed at 25%")
	eq(ns.S.rows[1].near, true, "and greyed again")
end)

scenario("a picked row below the margin can be bought with Accept", function()
	world()
	local ns = start()
	Mock.auction(1001, 900)
	Mock.auction(1001, 950)
	scan(ns)
	ns.B.Select(ns.S.rows[1])
	Mock.advance(2)
	eq(ns.B.state, "OVER", "stops on the picked row")
	press(ns) press(ns)
	eq(Mock.calls("bid"), 0, "the key alone does not buy it")
	ns.B.Accept()
	eq(ns.B.state, "ARMED", "accept arms this one listing")
	press(ns)
	eq(Mock.calls("bid"), 1, "bought")
	eq(ns.S.session.spent, 900, "at the price shown")
	eq(ns.B.state, "DONE", "after the purchase the list decides again: nothing passes")
	press(ns)
	eq(Mock.calls("bid"), 1, "no second purchase without another accept")
	eq(ns.S.rows[1] and ns.S.rows[1].shownPrice, 950, "the row shows its next listing")
	ns.B.Select(ns.S.rows[1])
	Mock.advance(2)
	eq(ns.B.state, "OVER", "picking it again asks again")
	ns.B.Skip()
	eq(ns.B.state, "DONE", "skip moves on")
	eq(#ns.S.rows, 1, "the row stays listed as a near miss")
	eq(next(ns.S.memory) ~= nil and ns.S.memory["1001:0:0"].skipAt or nil, nil, "skipping an exception is not remembered as a skip")
end)

scenario("a press always says something", function()
	world()
	local ns = start()
	Mock.auction(1001, 900)
	ns.StartScan()
	for _ = 1, 200 do
		if not ns.S.scanning then break end
		Mock.advance(0.25)
	end
	eq(ns.B.state, "DONE", "nothing armed")
	ns.B.Press()
	check(ns.NoticeText() and ns.NoticeText():find("Nothing to buy", 1, true), "right after a scan: says nothing to buy")
	Mock.advance(6)
	check(ns.NoticeText() == nil, "notice fades")
	ns.B.Press()
	check(ns.S.scanning, "later: the key rescans")
	ns.B.Press()
	check(ns.NoticeText() and ns.NoticeText():find("scan is still running", 1, true), "during a scan: says so")
	Mock.advance(40)
	Mock.auction(1002, 600)
	Mock.advance(6)
	ns.StartScan()
	Mock.advance(40)
	-- searching
	for _, r in ipairs(ns.S.rows) do r.listings = nil end
	ns.B.Reset() ns.B.Advance()
	eq(ns.B.state, "SEARCHING", "checking live listings")
	ns.B.Press()
	check(ns.NoticeText() and ns.NoticeText():find("live listings", 1, true), "while checking: says so")
	Mock.advance(2)
	ns.UI.Update()
end)

scenario("sorting by column", function()
	world()
	local ns = start()
	Mock.item(1007, { name = "Aardvark Boots", classID = 4, quality = 2, ilvl = 28, equipLoc = "INVTYPE_FEET" })
	Mock.auction(1001, 900)  -- Bandit Cloak, profit 145
	Mock.auction(1007, 950)  -- Aardvark Boots, profit 95
	Mock.auction(1002, 800)  -- Rusty Sword, value 985, profit 185
	scan(ns)
	eq(ns.S.rows[1].id, 1002, "default: highest profit first")
	local headers = {}
	for _, w in ipairs(Mock.widgets()) do
		if w.col then headers[w.col] = w end
	end
	check(headers.profit and headers.price and headers.name, "headers exist")
	headers.price:GetScript("OnClick")(headers.price)
	eq(ns.S.rows[1].id, 1002, "by price, cheapest first")
	eq(ns.S.rows[3].id, 1007, "dearest last")
	headers.price:GetScript("OnClick")(headers.price)
	eq(ns.S.rows[1].id, 1007, "click again reverses")
	headers.name:GetScript("OnClick")(headers.name)
	eq(ns.S.rows[1].id, 1007, "by name")
	headers.pct:GetScript("OnClick")(headers.pct)
	eq(ns.S.rows[1].id, 1002, "by margin")
	headers.profit:GetScript("OnClick")(headers.profit)
	eq(ns.db.sort, "profit", "profit header")
	eq(ns.S.rows[1].id, 1002, "by profit, highest first")
	-- buyable rows stay on top whatever the sort
	ns.Slash("margin 15") -- only the sword (23%) qualifies; cloak is 16%... and passes too
	Mock.advance(3)
	headers.price:GetScript("OnClick")(headers.price)
	headers.price:GetScript("OnClick")(headers.price) -- dearest first
	check(ns.S.rows[1].alive, "buyable first")
	check(not ns.S.rows[#ns.S.rows].alive, "greyed last")
end)

scenario("closing the auction house clears the list", function()
	world()
	local ns = start()
	Mock.auction(1001, 900)
	scan(ns)
	eq(#ns.S.rows, 1, "one near miss listed")
	Mock.fire("AUCTION_HOUSE_CLOSED")
	eq(#ns.S.rows, 0, "list emptied")
	open(ns)
	eq(#ns.RowsShown(), 0, "nothing stale shown after reopening")
end)

scenario("missing material prices are reported once", function()
	world()
	local ns = start()
	Mock.auction(1001, 500)
	scan(ns)
	local n = 0
	for _, line in ipairs(Mock.printed) do
		if line:find("No auction price for", 1, true) then n = n + 1 end
	end
	eq(n, 1, "reported")
	Mock.advance(6)
	ns.StartScan(true)
	Mock.advance(40)
	n = 0
	for _, line in ipairs(Mock.printed) do
		if line:find("No auction price for", 1, true) then n = n + 1 end
	end
	eq(n, 1, "not repeated when nothing changed")
end)

scenario("auto refresh", function()
	world()
	local ns = Mock.load(ADDON_DIR)
	ns.db.auto, ns.db.autoSecs, ns.db.fullSecs = true, 30, 120
	Mock.auction(1001, 900) -- a near miss to watch
	open(ns)
	Mock.advance(2)
	check(not ns.S.scanning, "gives the auction house a moment to load first")
	Mock.advance(3)
	check(ns.S.scanning, "starts by itself after opening")
	Mock.advance(40)
	eq(ns.B.state, "DONE", "nothing profitable")
	eq(Mock.calls("browse"), 2, "one full scan (green and blue)")
	check(ns.StatusText():find("Next check in", 1, true), "status counts down")

	-- quick checks instead of full scans
	Mock.advance(45)
	check(Mock.calls("keys") >= 1, "a quick check ran")
	eq(Mock.calls("browse"), 2, "without reading everything again")

	-- a cheap copy of the watched item appears: found by the quick check
	local sounds = Mock.sounds
	Mock.auction(1001, 500)
	Mock.advance(35)
	eq(ns.B.state, "ARMED", "found and armed")
	eq(ns.B.listing.price, 500, "at the new price")
	eq(Mock.sounds, sounds + 1, "one sound for the new deal")
	eq(Mock.calls("bid"), 0, "auto refresh never buys")
	eq(Mock.calls("browse"), 2, "still no second full scan")

	-- left alone while armed: prices are re-checked, no new sound
	local keys = Mock.calls("keys")
	Mock.advance(40)
	check(Mock.calls("keys") > keys, "re-checked while you were away")
	eq(ns.B.state, "ARMED", "still armed")
	eq(Mock.sounds, sounds + 1, "no repeat sound for the same deal")

	-- buying it puts the item in the index
	press(ns)
	eq(Mock.calls("bid"), 1, "bought on a press")
	check(ns.sdb.hot["1001:0:0"] and ns.sdb.hot["1001:0:0"].hits >= 3, "indexed as a recurring item")

	-- nothing left: quick checks first, then a full scan once it is due
	local browse = Mock.calls("browse")
	Mock.advance(200)
	check(Mock.calls("browse") >= browse + 2, "full scan when quick checks keep coming up empty")
	check(Mock.calls("browse") <= browse + 4, "but not on every cycle")
	eq(Mock.AH.violations, 0, "throttle respected throughout")
	eq(Mock.calls("bid"), 1, "and nothing was bought unattended")
end)

scenario("the index finds a recurring item with nothing on the list", function()
	world()
	local ns = Mock.load(ADDON_DIR)
	ns.sdb = nil
	ns.InitDB()
	ns.sdb.hot["1001:0:0"] = { id = 1001, lvl = 0, suf = 0, q = 2, k = "armor", il = 28, hits = 5, last = time(), n = "Bandit Cloak" }
	ns.db.auto, ns.db.autoSecs, ns.db.fullSecs = true, 20, 600
	open(ns)
	Mock.advance(45)
	eq(ns.B.state, "DONE", "first full scan: nothing")
	eq(#ns.S.rows, 0, "empty list")
	local browse = Mock.calls("browse")
	Mock.auction(1001, 400)
	Mock.advance(30)
	eq(ns.B.state, "ARMED", "the indexed item was found by a quick check")
	eq(Mock.calls("browse"), browse, "no full scan was needed")
	eq(ns.B.row.id, 1001, "the cloak")
	-- an ignored item leaves the list and is never watched
	ns.Slash("ignore 1001")
	eq(#ns.S.rows, 0, "ignoring removes the row at once")
	check(ns.B.state ~= "ARMED", "and disarms it")
	eq(#ns.WatchList(), 0, "ignored items are left out of the watch list")
end)

scenario("auto refresh without the quick query", function()
	world()
	local ns = Mock.load(ADDON_DIR)
	ns.db.auto, ns.db.autoSecs, ns.db.fullSecs = true, 20, 60
	C_AuctionHouse.SearchForItemKeys = nil -- a client without it
	Mock.auction(1001, 900)
	open(ns)
	Mock.advance(200)
	check(ns.S.noKeySearch, "noticed that the quick query is unavailable")
	check(Mock.calls("browse") >= 4, "falls back to full scans")
	check(Mock.calls("browse") <= 22, "at the quick-check pace, not faster: " .. Mock.calls("browse"))
	-- and one that never answers
	world()
	ns = Mock.load(ADDON_DIR)
	ns.db.auto, ns.db.autoSecs, ns.db.fullSecs = true, 20, 60
	Mock.AH.keysSilent = true
	Mock.auction(1001, 900)
	open(ns)
	Mock.advance(400)
	check(ns.S.noKeySearch, "gives up on a quick query that never answers")
	check(Mock.calls("keys") <= 3, "after three tries")
	Mock.auction(1001, 400)
	Mock.advance(90)
	eq(ns.B.state, "ARMED", "full scans still find the deal")
end)

scenario("auto refresh stays quiet when the window is closed", function()
	world()
	local ns = Mock.load(ADDON_DIR)
	ns.db.auto = true
	Mock.auction(1001, 500)
	open(ns)
	Mock.advance(0.5)
	ns.UI.Hide()
	local before = #Mock.AH.log
	Mock.advance(120)
	eq(#Mock.AH.log, before, "no queries while the window is hidden")
	-- and with no item quality enabled it does not spam
	ns.UI.Show()
	ns.db.qualities = { [2] = false, [3] = false, [4] = false }
	Mock.printed = {}
	Mock.advance(60)
	eq(#Mock.printed, 0, "no chat spam when it cannot scan")
end)

local function scanCalls()
	return Mock.calls("browse") + Mock.calls("more") + Mock.calls("keys")
end

local function manyCandidates(n)
	for i = 1, n do
		Mock.item(3000 + i, { name = "Candidate " .. i, classID = 4, quality = 2, ilvl = 28, equipLoc = "INVTYPE_LEGS" })
		Mock.auction(3000 + i, 400 + i)
	end
end

scenario("buying while a scan runs in the background", function()
	world()
	local ns = start()
	manyCandidates(12)
	scan(ns)
	eq(ns.B.state, "ARMED", "armed after the first scan")
	eq(#ns.S.rows, 12, "twelve candidates")
	local armed = ns.B.row

	ns.StartScan()
	check(ns.S.scanning, "second scan running")
	eq(ns.B.state, "ARMED", "the armed item is not taken away")
	check(ns.B.row == armed, "same row")
	eq(#ns.RowsShown(), 12, "the list stays up during the scan")
	check(ns.StatusText():find("READY", 1, true) and ns.StatusText():find("background", 1, true), "status: ready, scan in the background")

	ns.B.Press()
	local before = scanCalls()
	Mock.advance(1.5)
	eq(Mock.calls("bid"), 1, "bought while the scan runs")
	eq(ns.B.state, "ARMED", "next item armed while the scan runs")
	press(ns) press(ns)
	eq(Mock.calls("bid"), 3, "three bought during the scan")
	check(scanCalls() > before, "the scan moved on in the gaps between purchases")
	-- no scan query was ever sent while a purchase was under way
	local clash = 0
	for _, e in ipairs(Mock.AH.log) do
		if e.kind == "browse" or e.kind == "more" or e.kind == "keys" then
			for _, b in ipairs(Mock.AH.log) do
				if b.kind == "bid" and e.at > b.at and e.at < b.at + 0.2 then clash = clash + 1 end
			end
		end
	end
	eq(clash, 0, "nothing sent in the middle of a purchase")

	Mock.advance(40) -- stop pressing: the scan carries on and completes
	check(not ns.S.scanning, "scan completes once you pause")
	eq(ns.B.state, "ARMED", "still armed after the list was replaced")
	local seen, dupes = {}, 0
	for _, r in ipairs(ns.S.rows) do
		if seen[r.ks] then dupes = dupes + 1 end
		seen[r.ks] = true
	end
	eq(dupes, 0, "no duplicate rows after the merge")
	eq(#ns.S.rows, 9, "twelve minus the three bought: the scan's older picture does not bring them back")
	check(ns.S.byKey[ns.B.row.ks] == ns.B.row, "the armed row is the one in the list")
	press(ns)
	eq(Mock.calls("bid"), 4, "and buying continues")
	eq(Mock.AH.violations, 0, "throttle respected")
end)

scenario("picking a row while a scan runs", function()
	world()
	local ns = start()
	manyCandidates(6)
	scan(ns)
	Mock.advance(10) -- armed item left alone, so the scan may run
	ns.StartScan()
	Mock.advance(0.3)
	check(ns.S.scanning, "scan running")
	local other = ns.S.rows[4]
	ns.B.Select(other)
	Mock.advance(2)
	eq(ns.B.state, "ARMED", "picked row checked and armed during the scan")
	check(ns.B.row == other, "it is the row that was clicked")
	press(ns)
	eq(Mock.calls("bid"), 1, "and bought")
	Mock.advance(40)
	check(not ns.S.scanning, "scan completes")
end)

scenario("a scan that sees a cheaper copy of the armed item re-reads it", function()
	world()
	local ns = start()
	Mock.auction(1001, 500)
	scan(ns)
	eq(ns.B.listing.price, 500, "armed at 500")
	Mock.auction(1001, 450)
	Mock.advance(10)
	scan(ns)
	eq(ns.B.state, "ARMED", "armed again")
	eq(ns.B.listing.price, 450, "on the cheaper listing")
	-- and one that no longer sees it at all
	Mock.AH.auctions = {}
	Mock.advance(10)
	scan(ns)
	eq(ns.B.state, "DONE", "disarmed when the item is gone")
	eq(Mock.calls("bid"), 0, "nothing bought along the way")
end)

scenario("quick check while armed", function()
	world()
	local ns = Mock.load(ADDON_DIR)
	ns.db.auto, ns.db.autoSecs, ns.db.fullSecs = true, 20, 600
	ns.db.jumpPct = 0 -- this scenario is about scans, not price jumps
	Mock.auction(1001, 500)
	Mock.auction(1002, 600)
	open(ns)
	Mock.advance(45)
	eq(ns.B.state, "ARMED", "armed after the first automatic scan")
	local row, listing = ns.B.row, ns.B.listing
	local keys = Mock.calls("keys")
	Mock.advance(30)
	check(Mock.calls("keys") > keys, "quick check ran while armed")
	check(ns.B.row == row and ns.B.listing.id == listing.id and ns.B.listing.price == listing.price,
		"armed listing unchanged when nothing changed")
	eq(ns.B.state, "ARMED", "still armed")
	-- a cheaper copy appears: the quick check notices and re-arms on it
	Mock.auction(row.id, 300)
	Mock.advance(30)
	eq(ns.B.state, "ARMED", "armed")
	eq(ns.B.listing.price, 300, "on the cheaper listing")
	-- keep pressing: quick checks stay out of the way
	keys = Mock.calls("keys")
	for _ = 1, 6 do
		ns.B.Press()
		Mock.advance(5)
	end
	check(Mock.calls("bid") >= 2, "bought what was there")
	eq(Mock.AH.violations, 0, "throttle respected")
end)

scenario("the buyer's check is never stuck behind scan work", function()
	world()
	local ns = start()
	local sent = {}
	local function fake(kind)
		return { kind = kind, timeout = 1, send = function() sent[#sent + 1] = kind end,
			match = function() return false end, onDone = function() end }
	end
	ns.B.state = "SEARCHING"
	ns.Q.Push(fake("browse"), true) -- e.g. a scan page being retried
	ns.Q.Push(fake("search"))
	ns.Q.Pump()
	eq(sent[1], "search", "the buyer's check goes first")
	Mock.advance(3)
	eq(#sent, 1, "scan work waits while the buyer is busy")
	ns.B.state = "DONE"
	Mock.advance(1)
	eq(sent[2], "browse", "and goes out once the buyer is done")
	-- while something is READY, scans go on; while you press Buy they go out
	-- in the gap right after each purchase
	ns.B.state, ns.B.armedAt, ns.B.lastTouch, ns.B.gapUntil = "ARMED", GetTime(), nil, nil
	check(not ns.B.Holds(), "being armed does not hold scans")
	ns.B.lastTouch = GetTime()
	check(ns.B.Holds(), "pressing holds them")
	ns.B.gapUntil = GetTime() + 0.8
	check(not ns.B.Holds(), "except right after a purchase")
	Mock.advance(1)
	check(ns.B.Holds(), "the gap is short")
	Mock.advance(3)
	check(not ns.B.Holds(), "and once you stop pressing, they go on")
	ns.B.state = "DONE"
end)

scenario("purchase log", function()
	world()
	local ns = start()
	ns.Slash("log")
	check(Mock.printed[#Mock.printed]:find("No purchases", 1, true), "empty log says so")
	Mock.auction(1001, 500)
	Mock.auction(1001, 900)
	scan(ns)
	press(ns)
	-- one bought by hand over the limit
	ns.B.Select(ns.S.rows[1])
	Mock.advance(2)
	ns.B.Accept()
	press(ns)
	eq(#ns.db.log, 2, "two purchases recorded")
	eq(ns.db.log[1].price, 500, "first price")
	eq(ns.db.log[2].price, 900, "second price")
	eq(ns.db.log[2].accepted, true, "the hand-accepted one is marked")
	eq(ns.db.log[1].accepted, nil, "the normal one is not")
	Mock.printed = {}
	ns.Slash("log")
	local text = table.concat(Mock.printed, "\n")
	check(text:find("paid", 1, true) and text:find("accepted by hand", 1, true), "log lists what was paid")
	check(text:find("Most ever paid", 1, true), "and the highest price")
	check(text:find("No purchase cost more than its expected value", 1, true), "and whether anything was bought at a loss")
	ns.Slash("log 1")
end)

scenario("with a minimum set, whatever meets it is simply buyable", function()
	world()
	local ns = start()
	eq(ns.db.confirm, "auto", "default mode")
	check(not ns.Confirming(), "a minimum is set, so nothing asks")
	-- a price jump inside the limit, and more copies than the bulk check allows
	Mock.auction(1001, 300)
	Mock.auction(1001, 500)
	Mock.auction(1001, 510)
	Mock.auction(1001, 700)
	Mock.auction(1001, 800)
	Mock.auction(1001, 830)
	Mock.auction(1001, 900) -- over the 836 limit
	scan(ns)
	eq(ns.B.state, "ARMED", "armed, no question asked about six copies")
	for _ = 1, 6 do press(ns) end
	eq(Mock.calls("bid"), 6, "every listing that meets the minimum is bought, jumps or not")
	eq(ns.S.session.spent, 300 + 500 + 510 + 700 + 800 + 830, "each at its own price")
	press(ns) press(ns)
	eq(Mock.calls("bid"), 6, "the one over the limit is still not bought")
	check(not ns.LimitsText():find("jump", 1, true), "header no longer talks about jump stops")
end)

scenario("with no minimum set, it asks again", function()
	world()
	local ns = start()
	ns.db.minMargin, ns.db.minProfit = 0, 0
	check(ns.Confirming(), "nothing set: confirmations are on")
	Mock.auction(1001, 500)
	Mock.auction(1001, 900)
	scan(ns)
	press(ns)
	eq(Mock.calls("bid"), 1, "first one bought")
	eq(ns.B.state, "JUMP", "then it stops on the jump")
	-- setting a minimum releases it at once
	ns.Slash("minprofit 1s")
	check(not ns.Confirming(), "a minimum profit switches confirmations off")
	eq(ns.B.state, "ARMED", "the stopped item becomes buyable")
	press(ns)
	eq(Mock.calls("bid"), 2, "and is bought")
	-- explicit modes
	ns.Slash("confirm always") check(ns.Confirming(), "always")
	ns.Slash("confirm never")  check(not ns.Confirming(), "never")
	ns.db.minMargin, ns.db.minProfit = 0, 0
	check(not ns.Confirming(), "never means never, even with nothing set")
	ns.Slash("confirm auto")   check(ns.Confirming(), "auto with nothing set asks")
	ns.Slash("confirm") ns.Slash("confirm nonsense") ns.Slash("settings")
	eq(ns.db.confirm, "auto", "bad input leaves the mode alone")
end)

local L_BRILLIANT, NEXUS = 14344, 20725

scenario("materials are valued at the lowest asking price", function()
	world()
	local ns = start()
	eq(ns.db.depth, 1, "default depth")
	Mock.AH.commodities[STRANGE] = { { 100, 3 }, { 300, 100 } } -- three cheap units, then the rest
	Mock.auction(1001, 500)
	scan(ns)
	eq(ns.RawMatPrice(STRANGE), 100, "the cheapest listing is what you would have to undercut")
	-- your own cheapest listing counts too
	Mock.AH.commodities[SOUL] = { { 350, 5, own = true }, { 400, 50 } }
	ns.StartScan(true)
	Mock.advance(40)
	eq(ns.RawMatPrice(SOUL), 350, "your own listing sets the price as well")
	-- the old behaviour is still available
	ns.Slash("depth 10")
	ns.StartScan(true)
	Mock.advance(40)
	eq(ns.RawMatPrice(STRANGE), 300, "depth 10 looks past the first three units")
end)

scenario("settings from before 0.5 switch to lowest-ask pricing", function()
	world()
	DESniperDB = { depth = 10, minMargin = 5 }
	local ns = Mock.load(ADDON_DIR)
	eq(ns.db.depth, 1, "depth reset once")
	ns.db.depth = 10
	ns.InitDB()
	eq(ns.db.depth, 10, "a later choice of your own is kept")
end)

scenario("long shots are not counted", function()
	world()
	Mock.AH.commodities[L_BRILLIANT] = { { 25000, 40 } }
	Mock.AH.commodities[NEXUS] = { { 570000, 3 } }
	Mock.item(1010, { name = "Bindings of Elements", classID = 4, quality = 3, ilvl = 57, equipLoc = "INVTYPE_WRIST" })
	local ns = start()
	Mock.auction(1010, 26500) -- 2g 65s, as in the report
	scan(ns)
	local net, gross = ns.Value(3, "armor", 57)
	eq(gross, 24875, "99.5% of one shard at 2g 50s, the crystal left out")
	eq(net, 23631, "after the 5% cut")
	eq(alive(ns), 0, "a 2g 65s blue is not a deal when the shard sells for 2g 50s")
	press(ns)
	eq(Mock.calls("bid"), 0, "not bought")
	local row = { quality = 3, kind = "armor", ilvl = 57 }
	ns.Reprice(row)
	local said = false
	for _, line in ipairs(ns.Breakdown(row)) do
		if line[2]:find("not counted", 1, true) then said = true end
	end
	check(said, "the tooltip says the crystal is not counted")
	-- counting it is a choice
	ns.Slash("longshots on")
	eq((ns.Value(3, "armor", 57)), math.floor((0.995 * 25000 + 0.005 * 570000) * 0.95), "with long shots on the crystal is included")
end)

scenario("material prices are refreshed while you buy", function()
	world()
	local ns = start()
	ns.db.matSecs = 60
	for i = 1, 40 do
		Mock.item(4000 + i, { name = "Cloak " .. i, classID = 4, quality = 2, ilvl = 28, equipLoc = "INVTYPE_CLOAK" })
		Mock.auction(4000 + i, 500)
	end
	scan(ns)
	eq(ns.B.state, "ARMED", "armed")
	eq(ns.B.row.value, 1045, "valued on the first prices")
	local firstCheck = ns.sdb.mats[SOUL].checked
	-- the market drops while you keep pressing every two seconds
	Mock.AH.commodities[SOUL] = { { 100, 50 } }
	Mock.AH.commodities[G_ASTRAL] = { { 300, 20 } }
	Mock.AH.commodities[L_ASTRAL] = { { 90, 30 } }
	Mock.AH.commodities[L_GLIM] = { { 500, 12 } }
	local boughtBefore = Mock.calls("bid")
	for _ = 1, 60 do
		ns.B.Press()
		Mock.advance(2)
	end
	check(ns.sdb.mats[SOUL].checked > firstCheck, "materials were looked up again during the streak")
	eq(ns.RawMatPrice(SOUL), 100, "the new price is in use")
	local value = ns.Value(2, "armor", 28)
	check(value < 500, "a cloak is now worth less than it costs (" .. tostring(value) .. ")")
	eq(ns.B.state, "DONE", "buying stopped by itself")
	eq(alive(ns), 0, "nothing left that passes")
	local bought = Mock.calls("bid") - boughtBefore
	check(bought > 0 and bought <= 35, "bought only until the next re-price (" .. bought .. " of 40)")
	local after = Mock.calls("bid")
	press(ns) press(ns)
	eq(Mock.calls("bid"), after, "and nothing more on later presses")
	eq(Mock.AH.violations, 0, "throttle respected")
end)

scenario("no purchase on material prices that are overdue", function()
	world()
	local ns = start()
	Mock.auction(1001, 500)
	scan(ns)
	eq(ns.B.state, "ARMED", "armed")
	-- pretend the prices were last looked at long ago
	for _, m in pairs(ns.sdb.mats) do m.checked = time() - 1000 end
	ns.B.Press()
	eq(Mock.calls("bid"), 0, "the press does not buy")
	check(ns.NoticeText() and ns.NoticeText():find("Re-pricing", 1, true), "and says it is re-pricing")
	Mock.advance(6)
	check(ns.MatsAge(ns.MatsNeeded()) < 60, "prices are current again")
	eq(ns.B.state, "ARMED", "still armed: it still passes")
	check(ns.LimitsText():find("materials: lowest ask, ", 1, true), "the header shows how and how long ago the prices were taken")
	press(ns)
	eq(Mock.calls("bid"), 1, "and now it buys")
	ns.Slash("mats") ns.Slash("matrefresh 90") ns.Slash("settings")
	eq(ns.db.matSecs, 90, "refresh interval command")
end)

scenario("a material refresh survives a scan starting and the auction house closing", function()
	world()
	local ns = oneByOne(start())
	Mock.auction(1001, 900)
	scan(ns)
	for _, m in pairs(ns.sdb.mats) do m.checked = time() - 1000 end
	Mock.advance(1.2)
	check(ns.MatPass.left > 0, "refresh started by itself")
	ns.StartScan() -- a scan starting must not strand it
	Mock.advance(40)
	eq(ns.MatPass.left, 0, "refresh completed")
	check(not ns.S.scanning, "and so did the scan")
	for _, m in pairs(ns.sdb.mats) do m.checked = time() - 1000 end
	Mock.advance(0.2)
	Mock.fire("AUCTION_HOUSE_CLOSED")
	eq(ns.MatPass.left, 0, "closing the auction house clears it")
	open(ns)
	scan(ns)
	Mock.advance(130)
	check(ns.MatsAge(ns.MatsNeeded()) < 125, "and refreshes resume afterwards")
end)

scenario("after a purchase the most profitable item is next", function()
	world()
	local ns = start()
	Mock.auction(1001, 400)
	Mock.auction(1001, 700)
	Mock.auction(1006, 500) -- same kind of item as 1001: same value
	scan(ns)
	eq(ns.B.state, "ARMED", "armed")
	eq(ns.B.row.id, 1001, "the cheapest first")
	press(ns)
	eq(Mock.calls("bid"), 1, "bought")
	Mock.advance(2)
	eq(ns.B.state, "ARMED", "armed again")
	eq(ns.B.row and ns.B.row.id, 1006, "the other item, now the more profitable one")
	eq(ns.B.listing and ns.B.listing.price, 500, "at its price")
	ns.UI.Update()
	eq(ns.S.rows[1].id, 1006, "and it is on top of the list")
	eq(ns.S.rows[2].shownPrice, 700, "the bought item shows its next listing")
	-- the price went up 1s on the 4s paid: +25%, red
	local delta, pct, grade = ns.PriceChange(ns.B.row)
	eq(delta, 100, "change against the last price paid")
	eq(grade, "up3", "graded as a big rise")
	check(ns.StatusText():find("up 1s (+25.0%)", 1, true), "the status line says it went up")
	check(ns.UI.rowFrames[1].cells.change:GetText():find("+1s", 1, true), "the Change column shows it")
	press(ns)
	Mock.advance(2)
	eq(Mock.calls("bid"), 2, "second purchase")
	eq(ns.B.row and ns.B.row.id, 1001, "then the remaining listing")
	eq(ns.B.listing and ns.B.listing.price, 700, "at 7s")
	local log = ns.db.log
	eq(#log, 2, "two purchases logged")
	eq(log[2].prev, 400, "the second remembers the price paid before it")
	eq(log[2].id, 1006, "and which item")
	check(log[2].bk ~= nil and log[2].bk == log[1].bk, "both are the same kind")
end)

scenario("a live price that drops an item down the list moves on to the best", function()
	world()
	local ns = start()
	local a = Mock.auction(1001, 400)
	Mock.auction(1001, 760)
	Mock.auction(1006, 500)
	Mock.auction(1002, 400) -- a weapon: 9s 85c value, 5s 85c profit
	scan(ns)
	-- the first item's cheap listing sells to someone else before it is bought
	eq(ns.B.row.id, 1001, "armed on the cheapest")
	Mock.removeAuction(a)
	ns.B.Research(ns.B.row)
	Mock.advance(3)
	eq(ns.B.state, "ARMED", "armed")
	eq(ns.B.row and ns.B.row.id, 1002, "the next best, not the one that got dearer")
	ns.UI.Update()
	eq(ns.S.rows[1].id, 1002, "on top")
	eq(ns.S.rows[#ns.S.rows].id, 1001, "the dearer one sank")
end)

scenario("a clicked row is one purchase, then the list decides again", function()
	world()
	local ns = start()
	Mock.auction(1001, 400)
	Mock.auction(1006, 600)
	Mock.auction(1006, 610)
	scan(ns)
	local pick
	for _, r in ipairs(ns.S.rows) do if r.id == 1006 then pick = r end end
	ns.B.Select(pick)
	Mock.advance(2)
	eq(ns.B.row and ns.B.row.id, 1006, "the clicked item is armed")
	press(ns)
	Mock.advance(2)
	eq(Mock.calls("bid"), 1, "bought it")
	eq(ns.B.row and ns.B.row.id, 1001, "then back to the most profitable")
end)

scenario("prices paid survive a reload for an hour", function()
	world()
	local ns = start()
	Mock.auction(1001, 400)
	Mock.auction(1006, 600)
	scan(ns)
	press(ns)
	eq(Mock.calls("bid"), 1, "bought")
	local saved = DESniperDB
	ns = Mock.load(ADDON_DIR)
	check(DESniperDB == saved, "same saved data")
	local bk = saved.log[1].bk
	eq(ns.LastPaid(bk), 400, "last price paid is known again")
	saved.log[1].t = time() - 4000
	ns = Mock.load(ADDON_DIR)
	eq(ns.LastPaid(bk), nil, "but not after an hour")
	saved.log[1].t = time()
	saved.log[1].sc = "OtherRealm-Horde"
	ns = Mock.load(ADDON_DIR)
	eq(ns.LastPaid(bk), nil, "nor from another realm")
end)

scenario("purchases panel", function()
	world()
	local ns = start()
	check(DESniperFrame.panel:IsShown(), "shown by default")
	check(DESniperFrame.logEmpty:IsShown(), "says nothing was bought yet")
	Mock.auction(1001, 400)
	Mock.auction(1006, 500)
	scan(ns)
	press(ns)
	Mock.advance(2)
	press(ns)
	Mock.advance(2)
	ns.UI.Update()
	check(not DESniperFrame.logEmpty:IsShown(), "empty note hidden")
	local l1, l2, l3 = ns.UI.logLines[1], ns.UI.logLines[2], ns.UI.logLines[3]
	check(l1:IsShown() and l2:IsShown() and not l3:IsShown(), "one line per purchase")
	eq(l1.entry.price, 500, "newest first")
	check(l1.cells.change:GetText():find("+1s", 1, true), "change against the one before")
	eq(l2.cells.change:GetText(), "", "nothing to compare the first with")
	check(l1.cells.paid:GetText():find("5", 1, true), "price paid shown")
	l1:GetScript("OnEnter")(l1)
	l1:GetScript("OnLeave")(l1)
	local h = DESniperFrame:GetHeight()
	DESniperFrame.logToggle:Click()
	check(not ns.db.showLog and not DESniperFrame.panel:IsShown(), "the button hides it")
	DESniperFrame.logToggle:Click()
	check(ns.db.showLog and DESniperFrame.panel:IsShown(), "and shows it again")
	ns.Slash("panel off")
	check(not DESniperFrame.panel:IsShown(), "/des panel off")
	ns.Slash("panel on")
	ns.Slash("log 5")
	local found = false
	for _, line in ipairs(Mock.printed) do
		if line:find("on the one before", 1, true) then found = true end
	end
	check(found, "/des log shows the change too")
end)

scenario("arcane salvager", function()
	world()
	local ns = start()
	Mock.auction(1001, 870) -- over the 8s 36c limit without it, under 9s 04c with it
	Mock.auction(1003, 3000)
	scan(ns)
	eq(ns.B.row and ns.B.row.id, 1003, "only the blue passes without it")
	eq((ns.Value(2, "armor", 28)), 1045, "green value without it")
	-- what the Salvager adds: each dust and essence stack one larger at most,
	-- by the default's units a stack for armor (after the 5% cut)
	local A = ns.SALVAGER_DEFAULT.armor
	local extra = 0.95 * (0.75 * A * ns.MatPrice(11083) + 0.20 * A * ns.MatPrice(11082))
	local salvValue = (ns.Value(2, "armor", 28, "salvager"))
	check(math.abs(salvValue - 1045 - extra) <= 1, "with it, whatever the setting: " .. salvValue .. " = 1045 + " .. extra)
	DESniperFrame.salv:Click()
	-- the mock checkbox does not flip itself
	DESniperFrame.salv:SetChecked(true)
	DESniperFrame.salv:GetScript("OnClick")(DESniperFrame.salv)
	check(ns.db.salvager, "ticked")
	eq((ns.Value(2, "armor", 28)), salvValue, "ticked: values count it")
	eq((ns.Value(2, "armor", 28, true)), 1045, "plain value still available")
	eq((ns.Value(3, "armor", 33)), 5700, "a blue's single shard is unchanged")
	eq((ns.Value(3, "armor", 33, "salvager")), 5700, "the Salvager adds nothing to it")
	local green
	for _, r in ipairs(ns.S.rows) do if r.id == 1001 then green = r end end
	check(green and green.alive, "the green is now buyable")
	eq(green.maxPrice, ns.MaxPrice(salvValue), "with the higher limit")
	check(green.maxPrice > green.plainMax and 870 > green.plainMax, "which 870 passes only with it")
	check(ns.NeedsSalvager(green), "marked as passing only with the Salvager")
	ns.UI.Update()
	check(ns.LimitsText():find("as if at an Arcane Salvager", 1, true), "the header says it is counted")
	local lines = ns.Breakdown(green)
	local saw = false
	for _, l in ipairs(lines) do if l[1]:find("Without the Arcane Salvager", 1, true) then saw = true end end
	check(saw, "the tooltip shows the value without it")
	press(ns) -- the blue first: more profit
	Mock.advance(2)
	eq(ns.B.row and ns.B.row.id, 1001, "then the green")
	check(ns.StatusText():find("only with the Salvager", 1, true), "the status line says why")
	press(ns)
	Mock.advance(2)
	eq(Mock.calls("bid"), 2, "both bought")
	eq(ns.db.log[2].salv, true, "the log notes the Salvager was counted")
	eq(DESniperFrame.salvPct, nil, "no % box any more")
	ns.Slash("salvager off")
	check(not ns.db.salvager, "/des salvager off")
	eq((ns.Value(2, "armor", 28)), 1045, "back to plain values")
	Mock.printed = {}
	ns.Slash("salvager 20")
	check(ns.db.salvager, "/des salvager 20 turns it on")
	local gone = false
	for _, line in ipairs(Mock.printed) do
		if line:find("There is no % to set any more", 1, true) then gone = true end
	end
	check(gone, "and says the % is gone")
	-- purchases valued with an old % keep it in the panel
	ns.db.log[1].salv = 18
	ns.UI.Update()
	local notes = {}
	for _, l in ipairs(ns.UI.logLines) do
		if l:IsShown() and l.cells.note:GetText() then notes[#notes + 1] = l.cells.note:GetText() end
	end
	local joined = table.concat(notes, " | ")
	check(joined:find("Salv. +18%", 1, true) and joined:find("Salv.|r", 1, true), "old and new marks: " .. joined)
end)

scenario("best first stays quiet while nothing changes", function()
	world()
	local ns = Mock.load(ADDON_DIR)
	ns.db.auto, ns.db.autoSecs = true, 20
	Mock.auction(1001, 400)
	Mock.auction(1006, 500)
	Mock.auction(1002, 450)
	Mock.auction(1003, 3000, { mine = true }) -- your own listing: never bought
	open(ns)
	Mock.advance(60)
	eq(ns.B.state, "ARMED", "armed")
	-- live checks of other items (not the material re-pricing, and not the
	-- READY item, which is read again every 20 s on purpose)
	local armedId = ns.B.row.id
	local function itemSearches(id, other)
		local n = 0
		for _, e in ipairs(Mock.AH.log) do
			local d = tonumber(e.detail)
			if e.kind == "search" and d and d < 2000 and ((other and d ~= id) or (not other and d == id)) then n = n + 1 end
		end
		return n
	end
	local before, beforeArmed = itemSearches(armedId, true), itemSearches(armedId)
	Mock.advance(300)
	check(itemSearches(armedId, true) - before <= 3, "no stream of live checks: " .. (itemSearches(armedId, true) - before))
	local rereads = itemSearches(armedId) - beforeArmed
	check(rereads >= 10 and rereads <= 16, "the READY item re-read about every 20 s: " .. rereads)
	eq(ns.B.row and ns.B.row.id, 1001, "still on the best")
	eq(Mock.AH.violations, 0, "no throttle violations")
	-- a better one appears: the next quick check moves to it
	Mock.auction(1006, 200)
	Mock.advance(30)
	eq(ns.B.row and ns.B.row.id, 1006, "moved to the new best")
	eq(ns.B.listing and ns.B.listing.price, 200, "at its price")
end)

scenario("closing the window stops all queries", function()
	world()
	local ns = start()
	Mock.auction(1001, 400)
	Mock.auction(1006, 500)
	scan(ns)
	eq(ns.B.state, "ARMED", "armed")
	ns.db.auto, ns.db.autoSecs = true, 20
	ns.StartScan()
	check(ns.S.scanning, "a scan is running")
	DESniperFrame:Hide() -- the X
	check(not ns.S.scanning, "the scan stops at once")
	eq(#ns.Q.list, 0, "nothing left queued")
	eq(ns.B.state, "IDLE", "nothing armed")
	local n = #Mock.AH.log
	Mock.advance(300)
	eq(#Mock.AH.log, n, "not a single query while the window is closed")
	check(#ns.S.rows > 0, "the list is kept")
	ns.B.Press() -- a /click macro while it is closed
	Mock.advance(1)
	check(DESniperFrame:IsShown(), "the buy key opens it again")
	DESniperFrame:Hide()
	ns.UI.Show()
	Mock.advance(3)
	eq(ns.B.state, "ARMED", "opening it again picks up where the list is")
	eq(ns.B.row and ns.B.row.id, 1001, "with the best item")
	press(ns)
	eq(Mock.calls("bid"), 1, "and buys")
end)

-- A search of yours in Blizzard's window. If it goes out while the query
-- limit is busy, that is counted against you, not the addon.
local function userQuery(fn)
	local v = Mock.AH.violations
	fn()
	Mock.AH.violations = v
end

scenario("your own searches pause the addon", function()
	world()
	local ns = Mock.load(ADDON_DIR)
	ns.db.auto, ns.db.autoSecs = true, 20
	Mock.auction(1001, 900)
	Mock.auction(1006, 950)
	open(ns)
	Mock.advance(1)
	-- Blizzard's window loads your favorites when it opens
	userQuery(function() C_AuctionHouse.SendSearchQuery(C_AuctionHouse.MakeItemKey(1003), {}, false) end)
	check(ns.Paused(), "a search that is not ours pauses")
	Mock.advance(8)
	check(not ns.S.scanning, "no scan while paused")
	check(ns.StatusText():find("Paused", 1, true), "the status says so")
	Mock.advance(10)
	check(not ns.Paused(), "the pause ends by itself")
	Mock.advance(40)
	eq(ns.B.state, "DONE", "and the first scan has run")

	-- a browse of your own in the middle of a scan
	manyCandidates(30)
	ns.StartScan(false, true)
	Mock.advance(0.3)
	check(ns.S.scanning, "scanning")
	local before = #Mock.AH.log
	userQuery(function() C_AuctionHouse.SendBrowseQuery({ searchString = "large brilliant shard", sorts = {}, filters = {} }) end)
	check(not ns.S.scanning, "the scan stops: its results were replaced by yours")
	local mine = #Mock.AH.log - before
	Mock.advance(8)
	eq(#Mock.AH.log - before, mine, "nothing sent over your search")
	-- Blizzard's own list asking for more of what it shows is not a search of yours
	ns.Resume()
	userQuery(function() C_AuctionHouse.RequestMoreBrowseResults() end)
	check(not ns.Paused(), "paging does not pause")
	-- pressing Buy goes on at once
	userQuery(function() C_AuctionHouse.SendBrowseQuery({ searchString = "x", sorts = {}, filters = {} }) end)
	check(ns.Paused(), "paused again")
	local bids = Mock.calls("bid")
	ns.B.Press()
	check(not ns.Paused(), "the buy key ends the pause")
	check(ns.S.scanning or Mock.calls("bid") > bids, "and acts at once")
	Mock.advance(40)
	eq(Mock.AH.violations, 0, "no throttle violations")
end)

----------------------------------------------------------------------
-- 0.7: material prices with each purchase, the disenchant window, statistics
----------------------------------------------------------------------

-- Bought two cloaks (4s, 5s) and a pair of bracers (6s); the AH is then closed.
local function boughtSome()
	world()
	local ns = start()
	Mock.auction(1001, 400)
	Mock.auction(1001, 500)
	Mock.auction(1006, 600)
	scan(ns)
	for _ = 1, 3 do
		press(ns)
		Mock.advance(2)
	end
	eq(Mock.calls("bid"), 3, "three bought")
	Mock.fire("AUCTION_HOUSE_CLOSED")
	Mock.advance(0.5)
	return ns
end

local SOUL_ID, G_ASTRAL_ID, L_GLIM_ID = 11083, 11082, 11084

scenario("each purchase keeps the material prices of the moment", function()
	local ns = boughtSome()
	local e = ns.db.log[1]
	eq(e.q, 2, "quality kept")
	eq(e.kind, "armor", "kind kept")
	eq(e.ilvl, 28, "item level kept")
	eq(e.mp and e.mp[SOUL_ID], 400, "Soul Dust price then")
	eq(e.mp and e.mp[G_ASTRAL_ID], 1500, "Greater Astral Essence price then")
	eq(e.mp and e.mp[L_GLIM_ID], 4000, "Large Glimmering Shard price then")
	check(ns.SnapshotText(e):find("Soul Dust 4s", 1, true), "readable: " .. ns.SnapshotText(e))
	ns.Slash("log 3")
	local saw = false
	for _, line in ipairs(Mock.printed) do if line:find("Soul Dust 4s", 1, true) then saw = true end end
	check(saw, "/des log shows them")
	-- the purchases panel tooltip with prices then and now
	ns.UI.Show()
	ns.UI.Update()
	local l1 = ns.UI.logLines[1]
	l1:GetScript("OnEnter")(l1)
end)

scenario("disenchant window: one key, bought items first, output recorded", function()
	local ns = boughtSome()
	Mock.give(1002) -- a sword from elsewhere
	Mock.give(1001)
	Mock.give(1006)
	Mock.give(1001)
	Mock.deResults[1001] = { [SOUL_ID] = 2 }
	Mock.deResults[1006] = { [SOUL_ID] = 1, [G_ASTRAL_ID] = 1 }
	Mock.deResults[1002] = { [L_GLIM_ID] = 1 }
	ns.Slash("de")
	check(DESniperDEFrame:IsShown(), "/des de opens it")
	eq(Mock.bindings.N, "DESniperDisenchantButton", "N disenchants while it is open")
	eq(#ns.D.items, 4, "four items to disenchant")
	check(ns.D.items[4].id == 1002 and not ns.D.items[4].paid, "the one not bought here last")
	check(ns.D.next and ns.D.next.paid ~= nil, "a bought one is next")
	local first = ns.D.next
	eq(first.id, 1001, "the most profitable bought one first")
	eq(first.paid, 400, "with the oldest price paid for it")
	DESniperDisenchantButton:Click()
	eq(Mock.casts, 1, "the button casts Disenchant on it")
	Mock.advance(2)
	eq(#ns.db.des, 1, "the disenchant is recorded")
	local rec = ns.db.des[1]
	eq(rec.id, 1001, "which item")
	eq(rec.out[SOUL_ID], 2, "what it gave")
	eq(rec.paid, 400, "tied to the 4s purchase")
	eq(rec.mp[SOUL_ID], 400, "material prices of the day kept")
	check(ns.db.log[1].de ~= nil, "the purchase is marked disenchanted")
	check(ns.db.log[2].de == nil, "the other cloak is not")
	eq(ns.D.next and ns.D.next.id, 1001, "next: the other cloak (5s profit beats the bracers)")
	eq(ns.D.next and ns.D.next.paid, 500, "now with the 5s purchase")
	DESniperDisenchantButton:Click()
	Mock.advance(2)
	DESniperDisenchantButton:Click()
	Mock.advance(2)
	DESniperDisenchantButton:Click()
	Mock.advance(2)
	eq(#ns.db.des, 4, "all four done")
	eq(Mock.countItem(1001) + Mock.countItem(1006) + Mock.countItem(1002), 0, "bags empty of them")
	eq(ns.db.des[4].id, 1002, "the sword last")
	eq(ns.db.des[4].paid, nil, "not bought here")
	check(ns.D.next == nil, "nothing left")
	check(not DESniperDisenchantButton:IsEnabled(), "button off")
	-- the last disenchants panel: hovering a line
	for _, w in ipairs(Mock.widgets()) do
		if w.rec and w._scripts.OnEnter then w._scripts.OnEnter(w) end
	end
	-- the purchases panel shows the real result
	ns.UI.Show()
	ns.UI.Update()
	local found = false
	for i = 1, 5 do
		local l = ns.UI.logLines[i]
		if l:IsShown() and (l.cells.note:GetText() or ""):find("DE'd", 1, true) then found = true end
	end
	check(found, "purchases panel marks it disenchanted, with the real profit")
	ns.D.Hide()
	eq(Mock.bindings.N, nil, "the key goes with the window")
end)

scenario("disenchants from anywhere are recorded", function()
	local ns = boughtSome()
	local bag, slot = Mock.give(1006)
	Mock.deResults[1006] = { [G_ASTRAL_ID] = 2 }
	-- from the spellbook: cast, then click the item - the window is not even open
	CastSpellByName("Disenchant")
	C_Container.UseContainerItem(bag, slot)
	Mock.advance(2)
	eq(#ns.db.des, 1, "recorded")
	eq(ns.db.des[1].id, 1006, "the item found by its lock")
	eq(ns.db.des[1].paid, 600, "and its purchase")
	eq(ns.db.des[1].out[G_ASTRAL_ID], 2, "what it gave")
	-- the button pointed at one item, but the cast went on another: the lock decides
	local bx, sx = Mock.give(1001)
	local by, sy = Mock.give(1006)
	Mock.deResults[1001] = { [SOUL_ID] = 2 }
	ns.D.clicked = { item = { bag = bx, slot = sx, id = 1001 }, t = GetTime() }
	CastSpellByName("Disenchant")
	C_Container.UseContainerItem(by, sy)
	Mock.advance(2)
	eq(ns.db.des[2].id, 1006, "the locked item is the one recorded")
	table.remove(ns.db.des, 2)
	Mock.bags[bx][sx] = nil
	-- the loot window before the success message
	Mock.lootFirst = true
	local b2, s2 = Mock.give(1001)
	Mock.deResults[1001] = { [SOUL_ID] = 1 }
	CastSpellByName("Disenchant")
	C_Container.UseContainerItem(b2, s2)
	Mock.advance(2)
	eq(#ns.db.des, 2, "loot first: recorded")
	eq(ns.db.des[2].out[SOUL_ID], 1, "with its loot")
	-- no loot window at all: the chat line is enough
	Mock.lootFirst = false
	Mock.noLootWindow = true
	local b3, s3 = Mock.give(1001)
	CastSpellByName("Disenchant")
	C_Container.UseContainerItem(b3, s3)
	Mock.advance(8)
	eq(#ns.db.des, 3, "chat only: recorded")
	eq(ns.db.des[3].out[SOUL_ID], 1, "from the chat line")
	-- other loot right after is not taken for a disenchant
	Mock.noLootWindow = false
	Mock.loot = { { id = 2589, qty = 3 } } -- linen cloth from a corpse
	Mock.fire("LOOT_READY", true)
	eq(#ns.db.des, 3, "corpse loot ignored")
	Mock.loot = {}
end)

scenario("disenchant window: keep, soulbound, skill, salvager, combat", function()
	local ns = boughtSome()
	Mock.give(1001)
	Mock.give(1006, { bound = true })
	Mock.give(1003) -- a blue, ilvl 33: needs Enchanting 75
	ns.D.Show()
	eq(#ns.D.items, 2, "the soulbound one is left out")
	DESniperDEFrame.bound:SetChecked(true)
	DESniperDEFrame.bound:GetScript("OnClick")(DESniperDEFrame.bound)
	eq(#ns.D.items, 3, "unless you ask for it")
	-- keep: right-click on its row
	local it
	for _, x in ipairs(ns.D.items) do if x.id == 1003 then it = x end end
	local rowScript
	-- find a list row showing the blue
	for _, w in ipairs(Mock.widgets()) do
		if w.item == it and w._scripts.OnClick then rowScript = w end
	end
	check(rowScript ~= nil, "the blue has a row")
	rowScript._scripts.OnClick(rowScript, "RightButton")
	check(ns.db.keep[1003], "right-click keeps it")
	eq(#ns.D.items, 2, "and it is gone from the list")
	ns.Slash("unkeep 1003")
	eq(#ns.D.items, 3, "/des unkeep brings it back")
	-- skill too low for the blue
	Mock.skill = 60
	ns.D.Refresh()
	local blue
	for _, x in ipairs(ns.D.items) do if x.id == 1003 then blue = x end end
	check(blue.tooLow, "needs 75, has 60")
	eq(ns.D.items[#ns.D.items].id, 1003, "listed last")
	check(ns.D.next.id ~= 1003, "never next by itself")
	-- left-click picks
	for _, w in ipairs(Mock.widgets()) do
		if w.item == ns.D.items[2] and w._scripts.OnClick then rowScript = w end
	end
	local picked = ns.D.items[2]
	rowScript._scripts.OnClick(rowScript, "LeftButton")
	check(ns.D.next and ns.D.next.bag == picked.bag and ns.D.next.slot == picked.slot, "left-click: this one next")
	-- the Salvager: a buff with its name
	Mock.buffs = { { name = "Arcane Salvager" } }
	Mock.deResults[picked.id] = { [SOUL_ID] = 3 }
	DESniperDisenchantButton:Click()
	Mock.advance(2)
	eq(ns.db.des[#ns.db.des].salv, true, "disenchanted at the Salvager")
	Mock.buffs = {}
	-- combat: the button waits
	Mock.combat = true
	ns.D.Refresh()
	check(ns.D.buttonStale, "attributes wait for the end of combat")
	ns.D.Hide()
	check(DESniperDEFrame:IsShown(), "and the window stays")
	Mock.combat = false
	Mock.fire("PLAYER_REGEN_ENABLED")
	check(not ns.D.buttonStale, "applied after combat")
	check(not DESniperDEFrame:IsShown(), "closed after combat")
end)

scenario("statistics from real disenchants", function()
	local ns = boughtSome()
	Mock.give(1001)
	Mock.give(1001)
	Mock.give(1006)
	Mock.deResults[1001] = { [SOUL_ID] = 2 }               -- 8s each, after the cut 7s 60c
	Mock.deResults[1006] = { [SOUL_ID] = 1, [L_GLIM_ID] = 1 } -- 4s + 40s, after the cut 41s 80c
	ns.D.Show()
	for _ = 1, 3 do
		DESniperDisenchantButton:Click()
		Mock.advance(2)
	end
	eq(#ns.db.des, 3, "three disenchants")
	local r = ns.Stats.Compute("all")
	eq(r.bought.n, 3, "three bought")
	eq(r.bought.paid, 1500, "for 15s")
	eq(r.done.n, 3, "all three disenchanted")
	eq(r.done.paid, 1500, "paid 15s")
	eq(r.done.now, 760 + 760 + 4180, "worth after the cut")
	eq(r.stock.n, 0, "nothing waiting")
	local k = r.kinds["2:armor:26"]
	check(k ~= nil, "one kind: green armor 26-30")
	eq(k and k.n, 3, "three of that kind")
	eq(k and k.label, "Green armor 26-30", "labelled")
	local soul = r.mats[SOUL_ID]
	eq(soul and soul.got, 5, "five Soul Dust")
	check(soul and math.abs(soul.exp - 3 * 0.75 * 1.5) < 0.001, "against 3.375 expected")
	local lines = ns.Stats.Lines(r)
	check(lines[3]:find("Real profit", 1, true), "real profit line")
	-- the summary at the top of the window: a table
	local rows = ns.Stats.Rows(r)
	eq(rows[1].label, "Bought", "first line: bought")
	eq(rows[1].n, 3, "three items")
	eq(rows[1].paid, 1500, "paid 15s")
	eq(rows[2].label, "Bought and disenchanted", "then the ones disenchanted")
	eq(rows[2].paid, 1500, "paid for them")
	eq(rows[2].got, 760 + 760 + 4180, "got: their materials at today's prices")
	eq(rows[2].profit, 760 + 760 + 4180 - 1500, "profit: got minus paid")
	check(math.abs(rows[2].pct - 280) < 1e-6, "+280% on what was paid")
	check(rows[2].luck ~= nil, "against an average disenchant")
	eq(rows[3].label, "at the day's prices", "the same at the prices of the day")
	eq(rows[3].got, 760 + 760 + 4180, "unchanged prices, same worth")
	eq(rows[4].label, "Waiting to disenchant", "then what is waiting")
	eq(rows[4].n, 0, "nothing")
	eq(rows[4].paid, nil, "no money for nothing")
	eq(#rows, 4, "no other disenchants, no Salvager")
	-- the window
	ns.Slash("stats")
	check(DESniperStatsFrame:IsShown(), "/des stats opens it")
	local sl = ns.Stats.sumLines
	eq(sl[1].cells.label:GetText(), "Bought", "the window shows the table")
	eq(sl[1].cells.n:GetText(), "3", "items")
	eq(sl[2].cells.label:GetText(), "Bought and disenchanted", "second line")
	check((sl[2].cells.profit:GetText() or ""):find("+280%", 1, true), "profit and its percentage: " .. tostring(sl[2].cells.profit:GetText()))
	eq(sl[3].cells.label:GetText(), "    at the day's prices", "indented under it")
	eq(sl[4].cells.paid:GetText(), "", "blank, not 0c")
	check(sl[4]:IsShown() and not sl[5]:IsShown(), "four lines, the rest hidden")
	sl[2]:GetScript("OnEnter")(sl[2])
	eq(GameTooltip._lines[1] and GameTooltip._lines[1].left, "Bought and disenchanted", "hovering a line explains it")
	check(GameTooltip._lines[2] and GameTooltip._lines[2].left:find("got minus paid", 1, true), "in plain words")
	for _, b in ipairs(DESniperStatsFrame.periodButtons) do b:Click() end
	ns.Stats.Update()
	ns.Slash("stats chat")
	local saw = false
	for _, line in ipairs(Mock.printed) do if line:find("Bought and disenchanted", 1, true) then saw = true end end
	check(saw, "/des stats chat prints the summary")
	-- periods: a disenchant from 10 days ago is out of "7 days"
	ns.db.des[1].t = time() - 10 * 86400
	eq(ns.Stats.Compute("7d").done.n, 2, "7 days leaves it out")
	eq(ns.Stats.Compute("all").done.n, 3, "all keeps it")
	-- the Salvager is measured once there are disenchants with it
	for i = 1, 40 do
		ns.db.des[#ns.db.des + 1] = { t = time(), id = 1001, q = 2, kind = "armor", ilvl = 28, bk = "2:armor:26",
			out = { [SOUL_ID] = 2 }, mp = { [SOUL_ID] = 400 }, sc = ns.scope, salv = (i <= 30) or nil }
	end
	local r2 = ns.Stats.Compute("all")
	eq(r2.salv.yes.n, 30, "thirty with the Salvager")
	local salvLine
	for _, l in ipairs(ns.Stats.Lines(r2)) do if l:find("Arcane Salvager", 1, true) then salvLine = l end end
	-- counted: 1.425 units a disenchant plus 0.95 stacks at the default 0.43 for armor
	check(salvLine and salvLine:find("came +40% over the table's average in 30 disenchants, against +29% counted", 1, true),
		"what came against what is counted: " .. tostring(salvLine))
	check(salvLine:find("(armor +40% against +29% in 30: the author's figure until you have 100)", 1, true), "whose figure armor is counted by")
	check(salvLine:find("; without it +35% in 13", 1, true), "and without it")
	local rows2 = ns.Stats.Rows(r2)
	eq(#rows2, 6, "every line at once: bought, disenchanted, day's prices, waiting, other, Salvager")
	eq(rows2[5].label, "Other disenchants", "the records without a purchase")
	eq(rows2[6].label, "Arcane Salvager", "the Salvager last")
	eq(rows2[6].n, 30, "thirty at it")
	eq(rows2[6].note, "+29% counted", "what the addon counts, next to what came")
	check(rows2[6].tip and rows2[6].tip:find("^Dust and essence from greens at it came %+40%%"), "the tooltip: " .. tostring(rows2[6].tip))
	ns.db.statsPeriod = "all"
	ns.Stats.Invalidate()
	check(sl[6]:IsShown(), "all six lines fit in the window")
	eq(sl[6].cells.label:GetText(), "Arcane Salvager", "the Salvager in the window")
	eq(sl[6].cells.profit:GetText(), rows2[6].note, "its bonus where the profit goes")
end)

scenario("statistics: nothing disenchanted yet, then other disenchants", function()
	local ns = boughtSome()
	local rows = ns.Stats.Rows(ns.Stats.Compute("all"))
	eq(#rows, 3, "bought, disenchanted, waiting")
	eq(rows[2].note, "none yet", "nothing disenchanted yet")
	eq(rows[3].n, 3, "three waiting")
	eq(rows[3].paid, 1500, "paid 15s for them")
	ns.Slash("stats")
	local sl = ns.Stats.sumLines
	eq(sl[2].cells.profit:GetText(), "none yet", "the window says so")
	eq(sl[2].cells.paid:GetText(), "", "and shows no money for it")
	check(sl[3]:IsShown() and not sl[4]:IsShown(), "three lines")
	sl[2]:GetScript("OnEnter")(sl[2])
	check(GameTooltip._lines[2] and GameTooltip._lines[2].left:find("Disenchant what you bought", 1, true), "and what to do")
	-- a sword that was not bought here: an other disenchant, the window follows
	Mock.give(1002)
	Mock.deResults[1002] = { [L_GLIM_ID] = 1 }
	ns.D.Show()
	DESniperDisenchantButton:Click()
	Mock.advance(2)
	eq(#ns.db.des, 1, "disenchanted")
	eq(sl[4].cells.label:GetText(), "Other disenchants", "a line for it")
	eq(sl[4].cells.n:GetText(), "1", "one")
	rows = ns.Stats.Rows(ns.Stats.Compute(ns.db.statsPeriod))
	eq(rows[4].got, 3800, "a 40s shard, less the 5% cut")
	check(rows[4].luck and rows[4].luck > 0, "well above an average disenchant: " .. tostring(rows[4].luck))
	-- a few at the Salvager: too few to tell
	for _ = 1, 5 do
		ns.db.des[#ns.db.des + 1] = { t = time(), id = 1001, q = 2, kind = "armor", ilvl = 28, bk = "2:armor:26",
			out = { [SOUL_ID] = 2 }, mp = { [SOUL_ID] = 400 }, sc = ns.scope, salv = true }
	end
	ns.Stats.Invalidate()
	eq(sl[5].cells.label:GetText(), "Arcane Salvager", "the Salvager line")
	eq(sl[5].cells.n:GetText(), "5", "five at it")
	eq(sl[5].cells.profit:GetText(), "too few to tell", "no bonus from five")
	sl[5]:GetScript("OnEnter")(sl[5])
	check(GameTooltip._lines[2] and GameTooltip._lines[2].left:find("too few to tell yet: from 30 on", 1, true), "its tooltip says from when")
end)

scenario("minimap button", function()
	world()
	local ns = Mock.load(ADDON_DIR)
	local b = DESniperMinimapButton
	check(b ~= nil and b:IsShown(), "a button on the minimap")
	b:GetScript("OnEnter")(b)
	-- away from the auction house: the disenchant window
	b:Click("LeftButton")
	check(DESniperDEFrame and DESniperDEFrame:IsShown(), "left-click opens the disenchant window")
	b:Click("LeftButton")
	check(not DESniperDEFrame:IsShown(), "and closes it")
	b:Click("RightButton")
	check(DESniperStatsFrame and DESniperStatsFrame:IsShown(), "right-click: statistics")
	b:Click("RightButton")
	check(not DESniperStatsFrame:IsShown(), "closed again")
	-- at the auction house: the sniper window
	open(ns)
	check(DESniperFrame:IsShown(), "opens by itself at the auction house")
	b:Click("LeftButton")
	check(not DESniperFrame:IsShown(), "left-click closes it")
	b:Click("LeftButton")
	check(DESniperFrame:IsShown(), "and opens it again")
	b:Click("MiddleButton")
	check(DESniperDEFrame:IsShown(), "middle-click: the disenchant window")
	-- dragging moves it round the minimap
	b:GetScript("OnDragStart")(b)
	Mock.cursor = { 500, 500 } -- straight above the centre
	Mock.advance(0.1)
	b:GetScript("OnDragStop")(b)
	check(math.abs(ns.db.minimapAngle - 90) < 0.01, "dragged to the top: " .. tostring(ns.db.minimapAngle))
	Mock.cursor = { 500, 400 }
	ns.Slash("minimap off")
	check(not b:IsShown(), "/des minimap off hides it")
	ns.Slash("minimap on")
	check(b:IsShown(), "and on shows it")
end)

----------------------------------------------------------------------
-- 0.8: fresher lists
----------------------------------------------------------------------

-- A realistic market: many items, pages of 50, a query a second.
local function market(ns, n)
	math.randomseed(7)
	for i = 1, n do
		local id = 20000 + i
		Mock.item(id, { name = "Item " .. id, classID = 4, quality = 2, ilvl = 28, equipLoc = "INVTYPE_LEGS" })
		Mock.auction(id, 700 + math.random(1, 900)) -- around the value: every page is read
	end
	Mock.AH.pageSize = 50
	Mock.AH.latency, Mock.AH.cooldown = 0.5, 1.0
end

scenario("a scan's finds can be bought before it ends", function()
	world()
	local ns = start()
	scan(ns) -- materials known from now on
	market(ns, 400)
	Mock.auction(1001, 300) -- a bargain: first on the first page
	ns.StartScan()
	Mock.advance(2)
	check(ns.S.scanning, "the scan is still running")
	check(ns.S.byKey["1001:0:0"] ~= nil, "the bargain is listed already")
	local readyAt, endAt
	for step = 1, 600 do
		Mock.advance(0.1)
		if not readyAt and ns.B.state == "ARMED" and ns.B.row and ns.B.row.id == 1001 then readyAt = step end
		if not endAt and not ns.S.scanning then endAt = step end
		if readyAt and endAt then break end
	end
	check(readyAt and endAt and readyAt < endAt, "READY before the scan ended: " .. tostring(readyAt) .. " < " .. tostring(endAt))
	press(ns)
	eq(Mock.calls("bid"), 1, "and bought")
end)

scenario("a full scan drops what it no longer sees", function()
	world()
	local ns = start()
	local a = Mock.auction(1001, 400)
	Mock.auction(1006, 500)
	scan(ns)
	eq(#ns.S.rows, 2, "two listed")
	ns.B.Skip() -- nothing busy with 1001
	Mock.advance(1)
	Mock.removeAuction(a) -- sold to someone else
	ns.StartScan()
	Mock.advance(20)
	check(ns.S.byKey["1001:0:0"] == nil, "the sold item is gone from the list")
	-- a scan that could not read everything drops nothing
	local b = Mock.auction(1002, 450)
	ns.StartScan()
	Mock.advance(20)
	check(ns.S.byKey["1002:0:0"] ~= nil, "listed")
	Mock.removeAuction(b)
	Mock.AH.failBrowse = true
	ns.StartScan()
	Mock.advance(30)
	Mock.AH.failBrowse = false
	check(ns.S.byKey["1002:0:0"] ~= nil, "kept: that scan did not get to read it")
end)

scenario("paging stops early when pages come back as the whole list", function()
	world()
	local ns = start()
	Mock.AH.moreAsUpdated = true
	Mock.auction(1001, 300)
	Mock.auction(1006, 310)
	Mock.auction(1002, 320)
	Mock.auction(1003, 330) -- a page of 3, then a fourth cheap one
	for i = 1, 12 do
		Mock.item(2000 + i, { name = "Expensive " .. i, classID = 4, quality = 2, ilvl = 28 })
		Mock.auction(2000 + i, 50000 + i)
	end
	scan(ns)
	eq(Mock.calls("more"), 1, "one more page, then it stopped")
	check(ns.S.byKey["1003:0:0"] ~= nil, "the item on the second page was read")
end)

scenario("new items are found while you keep buying", function()
	world()
	local ns = Mock.load(ADDON_DIR)
	ns.db.auto, ns.db.autoSecs, ns.db.fullSecs = true, 20, 60
	for i = 1, 60 do Mock.auction(1001, 300 + i) end -- plenty to buy
	open(ns)
	Mock.advance(30)
	eq(ns.B.state, "ARMED", "buying")
	Mock.auction(1006, 200) -- new, and better
	local found
	for step = 1, 600 do
		Mock.advance(0.1)
		if step % 20 == 0 then ns.B.Press() end
		if not found and ns.S.byKey["1006:0:0"] then found = step / 10 end
	end
	check(found ~= nil and found <= 90, "found within the full-scan interval: " .. tostring(found))
	check(Mock.calls("bid") >= 25, "while buying at the same pace: " .. Mock.calls("bid"))
	eq(Mock.AH.violations, 0, "throttle respected")
end)

scenario("quick checks cover the whole list", function()
	world()
	local ns = Mock.load(ADDON_DIR)
	ns.db.auto, ns.db.autoSecs, ns.db.fullSecs = true, 15, 600
	ns.db.minMargin = 400 -- almost everything is a near miss: a long greyed list
	open(ns)
	Mock.advance(0.2)
	market(ns, 0)
	for i = 1, 120 do
		local id = 4000 + i
		Mock.item(id, { name = "Near " .. i, classID = 4, quality = 2, ilvl = 28, equipLoc = "INVTYPE_LEGS" })
		Mock.auction(id, 500 + i)
	end
	Mock.advance(60)
	check(#ns.S.rows >= 100, "a long list: " .. #ns.S.rows)
	local keys = Mock.calls("keys")
	Mock.advance(20)
	check(Mock.calls("keys") - keys >= 3, "one quick check, in batches of 50: " .. (Mock.calls("keys") - keys))
	-- a greyed row far down the list drops under the limit: it is noticed
	ns.db.minMargin = 25
	ns.ApplyLimits()
	Mock.auction(4120, 100)
	Mock.advance(20)
	local r = ns.S.byKey["4120:0:0"]
	check(r and r.alive and r.shownPrice == 100, "row 120 refreshed by the quick check")
end)

scenario("opening the auction house: every material first, then listings", function()
	world()
	local ns = start()
	scan(ns) -- the materials were priced on an earlier visit
	Mock.fire("AUCTION_HOUSE_CLOSED")
	Mock.advance(1)
	for _, m in pairs(ns.sdb.mats) do m.checked, m.t = time() - 7200, time() - 7200 end
	Mock.AH.commodities[SOUL] = { { 300, 50 } } -- cheaper since
	Mock.auction(1001, 400)
	ns.db.auto = true
	local first = #Mock.AH.log + 1
	open(ns)
	Mock.advance(20)
	local firstBrowse
	for i = first, #Mock.AH.log do
		if Mock.AH.log[i].kind == "browse" then
			firstBrowse = i
			break
		end
	end
	check(firstBrowse, "the listings were read")
	local missing = {}
	for _, id in ipairs(ns.MAT_ORDER) do
		if asked(id, first) == 0 or asked(id, firstBrowse or first) == asked(id, first) then missing[#missing + 1] = id end
	end
	eq(table.concat(missing, " "), "", "every material is priced before any listing is read")
	eq(ns.RawMatPrice(SOUL), 300, "at today's price")
	eq(ns.B.state, "ARMED", "READY once the listings are read")
	eq(ns.B.row and ns.B.row.value, ns.Value(2, "armor", 28), "valued on today's prices")
	check(logHas(ns, "scan (auto): all " .. #ns.MAT_ORDER .. " materials first"), "the log says so")
	press(ns)
	eq(Mock.calls("bid"), 1, "the first press buys")
	-- later scans in the same visit read the listings first
	ns.db.auto = false
	Mock.advance(30)
	check(not ns.S.scanning, "nothing running")
	first = #Mock.AH.log + 1
	check(ns.StartScan(), "scan starts")
	Mock.advance(0.1)
	eq(Mock.AH.log[first] and Mock.AH.log[first].kind, "browse", "a second scan reads listings first")
	-- the next visit prices them all first again
	Mock.advance(40)
	Mock.fire("AUCTION_HOUSE_CLOSED")
	Mock.advance(1)
	open(ns)
	first = #Mock.AH.log + 1
	check(ns.StartScan(), "scan starts")
	Mock.advance(0.1)
	eq(Mock.AH.log[first] and Mock.AH.log[first].kind, "matkeys", "a new visit prices materials first, all in one query")
	-- first use ever: the same
	world()
	ns = Mock.load(ADDON_DIR)
	open(ns)
	first = #Mock.AH.log + 1
	ns.StartScan()
	Mock.advance(0.1)
	eq(Mock.AH.log[first] and Mock.AH.log[first].kind, "matkeys", "with nothing known, materials come first")
end)

scenario("a material lookup without an answer is not a fresh price", function()
	world()
	local ns = start()
	Mock.auction(1001, 500)
	scan(ns)
	eq(ns.B.state, "ARMED", "armed")
	-- the auction house stops answering for Soul Dust, and every price is due
	Mock.AH.noAnswer[SOUL] = true
	for _, m in pairs(ns.sdb.mats) do m.checked = time() - 1000 end
	Mock.advance(15)
	local m = ns.sdb.mats[SOUL]
	check(time() - m.checked >= 1000, "no answer does not count as looked up")
	eq(m.missWhy, "timeout", "the miss is noted")
	eq(m.price, 400, "its last price stays")
	check(time() - ns.sdb.mats[L_GLIM].checked < 20, "the others were priced")
	check(ns.MatsAge(ns.MatsNeeded({ ns.B.row })) >= 1000, "the item's prices count as old")
	check(ns.LimitsText():find("ff6060", 1, true), "the top line shows them as old")
	local saw
	for _, l in ipairs(ns.Breakdown(ns.B.row)) do
		if l[1]:find(ns.MatName(SOUL), 1, true) and l[2]:find("(no answer)", 1, true) then saw = true end
	end
	check(saw, "the item's breakdown says the price got no answer")
	local _, long = ns.MatBasis(SOUL)
	check(long:find("no answer to the last lookup, asking again", 1, true), "and how it is priced says so: " .. long)
	check(logHas(ns, ns.MatName(SOUL) .. ": timeout, its price of 400 stays due"), "the log has the timeout")
	-- a press does not buy on the old price, and says why
	ns.B.Press()
	Mock.advance(0.5)
	eq(Mock.calls("bid"), 0, "not bought on the old price")
	check(ns.NoticeText() and ns.NoticeText():find("No fresh price for " .. ns.MatName(SOUL), 1, true), "and says why")
	-- asked again after a pause, not on every tick
	local before = asked(SOUL)
	Mock.advance(8)
	check(asked(SOUL) - before <= 1, "not asked again on every tick")
	-- once it answers again, the price is fresh and the press buys
	Mock.AH.noAnswer[SOUL] = nil
	Mock.advance(30)
	check(time() - ns.sdb.mats[SOUL].checked < 30, "priced again")
	eq(ns.sdb.mats[SOUL].misses, nil, "the misses are forgotten")
	press(ns)
	eq(Mock.calls("bid"), 1, "and now it buys")
end)

scenario("a material with nothing listed keeps its last price after a few answers", function()
	world()
	local ns = start()
	Mock.auction(1001, 500)
	Mock.auction(1001, 510) -- still listed after one is bought: its materials stay wanted
	scan(ns)
	Mock.AH.commodities[SOUL] = {} -- an answer with no listings
	ns.sdb.mats[SOUL].checked = time() - 1000
	Mock.advance(3)
	local m = ns.sdb.mats[SOUL]
	eq(m.missWhy, "empty", "an empty answer is noted")
	check(time() - m.checked >= 1000, "but does not count as looked up yet")
	eq(m.price, 400, "the last price stays")
	Mock.advance(50)
	check(m.unlisted, "after a few, it is taken as not listed")
	check(time() - m.checked < 30, "and counts as looked up")
	local _, long = ns.MatBasis(SOUL)
	check(long:find("not listed now", 1, true), "how it is priced says so")
	press(ns)
	eq(Mock.calls("bid"), 1, "the item is bought on its last price")
	-- listed again: priced as usual
	Mock.AH.commodities[SOUL] = { { 380, 20 } }
	m.checked = time() - 1000
	Mock.advance(3)
	eq(ns.sdb.mats[SOUL].price, 380, "priced again")
	eq(ns.sdb.mats[SOUL].unlisted, nil, "and listed")
end)

scenario("the top line says how materials are priced; hovering it lists them", function()
	world()
	local ns = start()
	Mock.auction(1001, 500)
	scan(ns)
	check(ns.LimitsText():find("materials: lowest ask, ", 1, true), "the top line says how")
	local hover = DESniperFrame.limitsHover
	local function hoverLines()
		hover:GetScript("OnEnter")(hover)
		local out = {}
		for _, l in ipairs(GameTooltip._lines) do out[l.left] = l.right or true end
		hover:GetScript("OnLeave")(hover)
		return out, GameTooltip._lines
	end
	local byName, lines = hoverLines()
	eq(lines[1] and lines[1].left, "Material prices", "hovering it lists the prices")
	check(lines[2] and lines[2].left:find("lowest asking price", 1, true), "and how they are taken")
	check(lines[2] and lines[2].left:find("median", 1, true), "including the median")
	local soul = byName[ns.MatName(SOUL)]
	check(type(soul) == "string" and soul:find("lowest ask, ", 1, true), "each with how and when: " .. tostring(soul))
	check(byName[ns.MatName(L_ASTRAL)] and byName[ns.MatName(L_ASTRAL)]:find("a third of a greater essence", 1, true),
		"a lesser essence valued through the greater says so")
	-- set by hand, and a recent median under today's price
	ns.Slash("price " .. L_GLIM .. " 50s")
	ns.sdb.mats[SOUL].hist = { 300, 310, 320 }
	byName = hoverLines()
	check(byName[ns.MatName(L_GLIM)] and byName[ns.MatName(L_GLIM)]:find("set by hand", 1, true), "a price set by hand says so")
	soul = byName[ns.MatName(SOUL)]
	check(type(soul) == "string" and soul:find("median of recent prices (lowest ask now " .. ns.Money(400) .. "), ", 1, true), "a median says so: " .. tostring(soul))
	local notes = {}
	for _, l in ipairs(ns.Breakdown(ns.B.row)) do notes[#notes + 1] = l[2] end
	notes = table.concat(notes, "|")
	check(notes:find("(median)", 1, true) and notes:find("(set by hand)", 1, true), "and so does the item's breakdown")
	-- further into the market
	ns.Slash("depth 10")
	check(ns.LimitsText():find("materials: 10 units deep, ", 1, true), "depth shows on the top line")
	local _, long = ns.MatBasis(STRANGE)
	check(long:find("10 units deep", 1, true), "and with each price")
	Mock.printed = {}
	ns.Slash("mats")
	local all = table.concat(Mock.printed, "\n")
	check(all:find("set by hand", 1, true) and all:find("10 units deep", 1, true), "/des mats prints the same")
end)

scenario("the log: on by default, what the auction house answered, the newest kept", function()
	world()
	local ns = start()
	eq(ns.db.debug, true, "on from the start")
	check(logHas(ns, "== auction house opened"), "a visit starts a section")
	check(logHas(ns, "DE Sniper " .. ns.version), "with the version")
	check(logHas(ns, "client 1.60.1 build"), "and the client")
	check(logHas(ns, "settings: depth 1, conservative on"), "and the settings")
	Mock.auction(1001, 500)
	scan(ns)
	check(logHas(ns, "scan: all " .. #ns.MAT_ORDER .. " materials first"), "the order of the scan")
	local n = #ns.MAT_ORDER
	local line = logHas(ns, "materials in one query: ")
	local listed = 0 -- the test world lists only some of them
	for _, id in ipairs(ns.MAT_ORDER) do if Mock.AH.commodities[id] then listed = listed + 1 end end
	check(listed > 0 and listed < n, "some listed, some not")
	check(line and line:find(listed .. " of " .. n .. " priced after 0.20 s; changed: ", 1, true), "all materials in one query: " .. tostring(line))
	check(line and line:find("; asked one by one: ", 1, true), "the ones not in its answer asked one by one")
	check(line and line:find(ns.MatName(SOUL) .. " 400 (was -)", 1, true), "each one's price, and what it was")
	-- one asked on its own: its cheapest listings and the price taken
	oneByOne(ns)
	check(ns.StartMats({ SOUL }), "re-pricing Soul Dust")
	Mock.advance(1)
	check(logHas(ns, ns.MatName(SOUL) .. ": commodity answer after 0.20 s, 1 listings, 50 units, cheapest 400x50 -> 400"),
		"a material asked on its own: its cheapest listings and the price taken")
	check(logHas(ns, "materials priced, reading listings"), "then the listings")
	check(logHas(ns, "browse q2: "), "browse pages")
	check(logHas(ns, "scan done in"), "the end of the scan")
	check(logHas(ns, "live check Bandit Cloak: 1 of 1 results to buy, cheapest 500x1"), "the buyer's live check")
	check(logHas(ns, "ready: Bandit Cloak at 500"), "what the buyer got ready")
	press(ns)
	check(logHas(ns, "buy: Bandit Cloak"), "the press")
	check(logHas(ns, "bought: Bandit Cloak for 500"), "and the purchase")
	Mock.fire("AUCTION_HOUSE_CLOSED")
	check(logHas(ns, "== auction house closed"), "closing")
	-- the newest lines are kept
	local log = {}
	for i = 1, 8000 do log[i] = "old " .. i end
	ns.db.debugLog = log
	ns.Debug("newest")
	eq(#ns.db.debugLog, 6000, "trimmed to the newest 6000 lines")
	eq(ns.db.debugLog[1], "old 2002", "the oldest went")
	check(ns.db.debugLog[6000]:find("newest", 1, true), "the newest is last")
	-- off: nothing is added
	ns.Slash("debug off")
	local n = #ns.db.debugLog
	open(ns)
	scan(ns)
	eq(#ns.db.debugLog, n, "nothing added while off")
	ns.Slash("debug on")
	ns.Slash("debug clear")
	eq(#ns.db.debugLog, 0, "emptied")
	-- an install from before turns it on once; turning it off later is kept
	world()
	DESniperDB = { schema = 2, depth = 1 }
	ns = Mock.load(ADDON_DIR)
	eq(ns.db.debug, true, "turned on for an earlier install")
	ns.db.debug = false
	ns.InitDB()
	eq(ns.db.debug, false, "your own choice is kept")
end)

scenario("presses are not lost to material re-pricing", function()
	world()
	local ns = Mock.load(ADDON_DIR)
	ns.db.auto, ns.db.autoSecs = true, 30
	for i = 1, 400 do Mock.auction(1001, 300 + i) end
	open(ns)
	Mock.advance(30)
	local lost = 0
	local orig = ns.Notice
	ns.Notice = function(text, sec)
		if text and text:find("Re%-pricing") then lost = lost + 1 end
		return orig(text, sec)
	end
	local bids = Mock.calls("bid")
	for step = 1, 3000 do
		Mock.advance(0.1)
		if step % 20 == 0 then ns.B.Press() end
	end
	eq(lost, 0, "no press spent on re-pricing in 5 minutes")
	eq(Mock.calls("bid") - bids, 150, "every press bought")
	check(ns.MatsAge(ns.MatsNeeded({ ns.B.row })) < ns.db.matSecs, "and the prices stayed fresh")
end)

scenario("a READY listing sold to someone else is noticed", function()
	world()
	local ns = Mock.load(ADDON_DIR)
	ns.db.auto, ns.db.autoSecs, ns.db.matSecs = true, 20, 9999
	local first = Mock.auction(1001, 400)
	Mock.auction(1001, 450)
	open(ns)
	Mock.advance(30)
	eq(ns.B.listing and ns.B.listing.price, 400, "READY at 4s")
	Mock.removeAuction(first)
	Mock.advance(25) -- a quick check (and the 20 s re-read) in between
	eq(ns.B.state, "ARMED", "still READY")
	eq(ns.B.listing and ns.B.listing.price, 450, "on the listing that is really there")
	press(ns)
	eq(ns.S.session.count, 1, "the first press buys")
end)

scenario("a READY item is re-read in the background without leaving READY", function()
	world()
	local ns = start()
	Mock.auction(1001, 400)
	scan(ns)
	eq(ns.B.state, "ARMED", "armed")
	local searches = Mock.calls("search")
	Mock.advance(21)
	check(Mock.calls("search") > searches, "re-read after 20 s")
	eq(ns.B.state, "ARMED", "and stayed READY throughout")
	-- a press while that re-read is out still buys
	ns.B.row.verifiedAt = GetTime() - 30
	Mock.advance(0.1)
	ns.B.Press()
	Mock.advance(1)
	eq(Mock.calls("bid"), 1, "bought")
	-- old listings are not reused: moving back to an item reads it again
	Mock.auction(1006, 500)
	Mock.auction(1006, 520)
	ns.StartScan()
	Mock.advance(20)
	local r = ns.S.byKey["1006:0:0"]
	r.listings = { { id = 1, price = 1, qty = 1 } }
	r.verifiedAt = GetTime() - 60
	local s0 = Mock.calls("search")
	ns.B.Target(r)
	eq(ns.B.state, "SEARCHING", "listings a minute old are read again")
	Mock.advance(2)
	eq(ns.B.listing and ns.B.listing.price, 500, "and the live price is used")
end)

scenario("timing line", function()
	world()
	local ns = Mock.load(ADDON_DIR)
	ns.db.auto, ns.db.autoSecs = true, 15
	Mock.auction(1001, 900)
	open(ns)
	Mock.advance(60)
	local text = ns.TimingText() or ""
	check(text:find("queries", 1, true), "query speed: " .. text)
	check(text:find("quick check", 1, true), "quick checks: " .. text)
	check(text:find("full scan", 1, true), "full scans: " .. text)
	ns.UI.Update()
	check((DESniperFrame.hint:GetText() or ""):find("queries", 1, true), "shown at the bottom of the window")
	ns.Slash("timing")
	local saw = false
	for _, line in ipairs(Mock.printed) do if line:find("quick checks: working", 1, true) then saw = true end end
	check(saw, "/des timing says quick checks work")
	-- a client without them
	world()
	ns = Mock.load(ADDON_DIR)
	ns.db.auto = true
	C_AuctionHouse.SearchForItemKeys = nil
	Mock.auction(1001, 900)
	open(ns)
	Mock.advance(120)
	check((ns.TimingText() or ""):find("not supported", 1, true), "says so when quick checks do not work")
end)

scenario("a press puts its own materials first", function()
	world()
	local ns = start()
	Mock.auction(1001, 400)
	scan(ns)
	eq(ns.B.state, "ARMED", "armed")
	-- a pass for other materials is running; this item's are out of date
	ns.StartMats({ 10940, 10978, 11138 })
	for _, id in ipairs(ns.MatsNeeded({ ns.B.row })) do
		local m = ns.sdb.mats[id]
		if m then m.checked, m.t = time() - 999, time() - 999 end
	end
	local left = ns.MatPass.left
	ns.B.Press()
	check(ns.NoticeText():find("this item's materials", 1, true), "says why this press waits")
	check(ns.MatPass.left > left, "its materials joined the running pass")
	local firstQueued = ns.Q.list[1]
	check(firstQueued and firstQueued.kind == "mat", "at the front")
	Mock.advance(6)
	press(ns)
	eq(Mock.calls("bid"), 1, "and the next press buys")
end)

----------------------------------------------------------------------
-- What an item disenchants into, on its tooltip
----------------------------------------------------------------------

local TIP_HEADER = "Possible materials (approximate chances)"
local L_BRILLIANT, NEXUS = 14344, 20725

-- Text as read: no icons, no colour codes.
local function plain(s)
	s = tostring(s or "")
	s = s:gsub("|T.-|t ?", ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
	return s
end

-- A tooltip's lines from the disenchant header on, as { left, right, line }.
local function tipBlock(tip)
	local lines = tip._lines or {}
	for i = 1, #lines do
		if lines[i].left == TIP_HEADER then
			local out = { at = i }
			for j = i + 1, #lines do
				out[#out + 1] = { plain(lines[j].left), plain(lines[j].right), line = lines[j] }
			end
			return out
		end
	end
	return nil
end

local function hover(id, tip)
	tip = tip or GameTooltip
	tip:SetOwner(UIParent, "ANCHOR_NONE")
	tip:SetHyperlink(Mock.LinkOf(id))
	return tipBlock(tip)
end

local function hasHeader(tip)
	for _, l in ipairs(tip._lines or {}) do
		if l.left == TIP_HEADER then return true end
	end
	return false
end

local function hasLine(tip, text)
	for _, l in ipairs(tip._lines or {}) do
		if l.left == text then return true end
	end
	return false
end

-- The world's material prices, without a scan (`skip`: ids left unpriced).
local function priced(ns, skip)
	local p = { [SOUL] = 400, [G_ASTRAL] = 1500, [L_ASTRAL] = 450, [G_MAGIC] = 500, [L_GLIM] = 4000, [STRANGE] = 300, [S_GLIM] = 2500, [S_GLOW] = 6000 }
	for id, price in pairs(p) do
		if not (skip and skip[id]) then ns.StoreMatPrice(id, price) end
	end
end

local function grey(c) return c and c[1] == 0.5 and c[2] == 0.5 and c[3] == 0.5 end

scenario("item tooltips: what an item disenchants into, at the sniper's prices", function()
	world()
	local ns = Mock.load(ADDON_DIR)
	eq(ns.TT.via, "processor", "hooked through the client's tooltip data")
	eq(ns.db.tooltip, true, "on by default")
	priced(ns)

	local b = hover(1001) -- Bandit Cloak: green armor, item level 28
	check(b ~= nil, "a green cloak gets the block")
	if not b then return end
	local lines = GameTooltip._lines
	eq(lines[b.at - 1].left, " ", "a blank line before the header")
	local hc = lines[b.at].lc
	check(hc[1] == 0.6 and hc[2] == 0.78 and hc[3] == 1, "header in pale blue")
	eq(b[1][1], "Soul Dust", "dust")
	eq(b[1][2], "1-2x 75% 4s", "how many, how likely, and the price of one")
	check(b[1].line.left:find("|T132000:0|t ", 1, true) == 1, "the material's icon before its name")
	check(b[1].line.right:find("|cffffd100", 1, true) ~= nil, "the price in gold")
	eq(b[2][1], "Greater Astral Essence", "essence")
	eq(b[2][2], "1-2x 20% 15s", "essence line")
	eq(b[3][1], "Large Glimmering Shard", "shard")
	eq(b[3][2], "1x 5% 40s", "shard line")
	eq(b[4][1], " ", "a blank line before the value")
	eq(b[5][1], "Expected disenchant value", "value label")
	eq(b[5][2], "10s 45c", "1100 a disenchant, less the 5% cut")
	eq(b[5][2], ns.PlainMoney(ns.Value(2, "armor", 28)), "the same value the sniper uses")
	eq(#b, 5, "nothing more")

	-- a weapon: leans to essence, Greater Magic Essence at item level 21-30
	b = hover(1002) -- Rusty Sword: green weapon, item level 22
	eq(b and b[1][2], "4-6x 15% 3s", "dust on a weapon")
	eq(b and b[2][1], "Greater Magic Essence", "essence on a weapon")
	eq(b and b[2][2], "1-2x 75% 5s", "three times in four")
	eq(b and b[3][2], "1x 10% 25s", "shard on a weapon")
	eq(b and b[5][2], "9s 85c", "weapon value")
	-- armor of that level: Lesser Astral Essence, worth a third of a greater
	Mock.item(1015, { name = "Rusty Gauntlets", classID = 4, quality = 2, ilvl = 22, equipLoc = "INVTYPE_HAND" })
	b = hover(1015)
	eq(b and b[2][1], "Lesser Astral Essence", "essence on armor")
	eq(b and b[2][2], "1-2x 15% 5s", "valued as a third of a greater")

	-- a blue: one shard
	b = hover(1003) -- Knight's Breastplate: blue, item level 33
	eq(b and b[1][1], "Small Glowing Shard", "blue gives a shard")
	eq(b and b[1][2], "1x 100% 60s", "always one")
	eq(b and b[3][2], "57s", "blue value")

	-- an epic whose material was never priced
	Mock.item(1010, { name = "Hero's Blade", classID = 2, quality = 4, ilvl = 58, equipLoc = "INVTYPE_WEAPON" })
	b = hover(1010)
	eq(b and b[1][1], "Nexus Crystal", "epic gives a Nexus Crystal")
	eq(b and b[1][2], "1x 100% no price", "says when a material has no price")
	eq(b and b[3][2], "no prices yet", "and gives no value")

	-- nothing for what cannot be disenchanted
	Mock.item(11287, { name = "Lesser Magic Wand", classID = 2, quality = 2, ilvl = 23, equipLoc = "INVTYPE_RANGEDRIGHT" })
	Mock.item(1012, { name = "Linen Cloth", classID = 7, quality = 1, ilvl = 5, equipLoc = "" })
	Mock.item(1013, { name = "Worn Tunic", classID = 4, quality = 1, ilvl = 10, equipLoc = "INVTYPE_CHEST" })
	check(hover(1004) == nil, "not on a shirt")
	check(hover(11287) == nil, "not on an enchanter's wand")
	check(hover(1012) == nil, "not on trade goods")
	check(hover(1013) == nil, "not on a white item")
	eq(#GameTooltip._lines, 1, "the white item's tooltip is left as it was")

	-- an item the client has not loaded yet: nothing, then the block
	Mock.item(1014, { name = "Unseen Gloves", classID = 4, quality = 2, ilvl = 28, equipLoc = "INVTYPE_HAND", cached = false })
	check(hover(1014) == nil, "nothing while the item is loading")
	Mock.advance(0.3)
	check(hover(1014) ~= nil, "the block once it has loaded")

	-- every item tooltip but the comparison one
	check(hover(1001, ItemRefTooltip) ~= nil, "chat links")
	check(hover(1001, ShoppingTooltip1) == nil, "not the equipped item shown beside it")
	local bag, slot = Mock.give(1001)
	GameTooltip:SetOwner(UIParent, "ANCHOR_NONE")
	GameTooltip:SetBagItem(bag, slot)
	check(tipBlock(GameTooltip) ~= nil, "items in your bags")
	GameTooltip:SetOwner(UIParent, "ANCHOR_NONE")
	GameTooltip:SetItemKey(1001, 0, 0)
	check(tipBlock(GameTooltip) ~= nil, "auction house rows")

	-- /des tooltip off and on
	ns.Slash("tooltip off")
	eq(ns.db.tooltip, false, "/des tooltip off")
	check(hover(1001) == nil, "off: no block")
	ns.Slash("tooltip")
	eq(ns.db.tooltip, true, "/des tooltip toggles it back on")
	check(hover(1001) ~= nil, "on again")
	local said = false
	for _, line in ipairs(Mock.printed) do
		if line:find("Disenchant results on item tooltips on", 1, true) then said = true end
	end
	check(said, "says it is on")
end)

scenario("item tooltips: missing prices, long shots, the Arcane Salvager", function()
	world()
	local ns = Mock.load(ADDON_DIR)
	priced(ns, { [L_GLIM] = true })
	local b = hover(1001)
	eq(b and b[3][2], "1x 5% no price", "the unpriced shard")
	eq(b and b[5][2], "8s 55c?", "valued without it, marked with a ?")
	check(b and b[3].line.right:find("|cff808080no price|r", 1, true) ~= nil, "no price, in grey")

	-- the Nexus Crystal on a level 56+ blue: shown, greyed, left out of the value
	Mock.item(1011, { name = "Ornate Shield", classID = 4, quality = 3, ilvl = 58, equipLoc = "INVTYPE_SHIELD" })
	ns.StoreMatPrice(L_BRILLIANT, 30000)
	ns.StoreMatPrice(NEXUS, 200000)
	b = hover(1011)
	eq(b and b[1][2], "1x 99.5% 3g", "the shard")
	eq(b and b[2][1], "Nexus Crystal", "the long shot is listed")
	eq(b and b[2][2], "1x 0.5% 20g", "with its chance")
	check(b and grey(b[2].line.lc) and grey(b[2].line.rc), "greyed: not in the value")
	check(b and b[2].line.right:find("|cff808080", 1, true) ~= nil, "its price greyed too")
	eq(b and b[4][2], "2g 83s 57c", "value from the shard alone")
	ns.Slash("longshots on")
	b = hover(1011)
	check(b and not grey(b[2].line.lc), "counted: no longer greyed")
	eq(b and b[4][2], "2g 93s 7c", "value with the Nexus Crystal")

	-- the Arcane Salvager, when you count it
	priced(ns)
	ns.db.salvager = true
	b = hover(1001)
	eq(b and b[5][2], ns.PlainMoney(ns.Value(2, "armor", 28, "salvager")), "dust and essence counted one larger at most")
	eq(b and b[6][1], "Counts the Arcane Salvager: one more dust or essence at most", "and says so")
	eq(b and b[5][2], ns.PlainMoney(ns.Value(2, "armor", 28)), "still the sniper's value")
	b = hover(1003)
	eq(b and #b, 3, "no Salvager line where it adds nothing (a blue)")

	-- the formatting itself
	eq(ns.TT.Chance(0.995), "99.5%", "99.5%")
	eq(ns.TT.Chance(0.005), "0.5%", "0.5%")
	eq(ns.TT.Chance(0.22), "22%", "22%")
	eq(ns.TT.Chance(1), "100%", "100%")
	eq(ns.TT.Qty({ min = 2, max = 4 }), "2-4x", "a range")
	eq(ns.TT.Qty({ min = 1, max = 1 }), "1x", "one")
end)

scenario("item tooltips: the addon's own windows keep their own breakdown", function()
	world()
	local ns = start()
	Mock.auction(1001, 500)
	scan(ns)
	ns.UI.Update()
	local rows = 0
	for _, w in ipairs(Mock.widgets()) do
		if w.row and w._scripts.OnEnter then
			rows = rows + 1
			w._scripts.OnEnter(w)
			check(not hasHeader(GameTooltip), "a sniper row has no second block")
			check(hasLine(GameTooltip, "Disenchant, on average:"), "only its own breakdown")
		end
	end
	check(rows > 0, "a sniper row was hovered")
	Mock.give(1001)
	ns.Slash("de")
	local items = 0
	for _, w in ipairs(Mock.widgets()) do
		if w.item and w.desOwnTip and w._scripts.OnEnter then
			items = items + 1
			w._scripts.OnEnter(w)
			check(not hasHeader(GameTooltip), "a disenchant window row has no second block")
			check(hasLine(GameTooltip, "Disenchants, on average:"), "only its own breakdown")
		end
	end
	check(items > 0, "a disenchant window row was hovered")
	check(hover(1001) ~= nil, "the same item elsewhere gets the block")
end)

scenario("item tooltips on a client without tooltip data", function()
	world()
	TooltipDataProcessor = {}
	local ns = Mock.load(ADDON_DIR)
	eq(ns.TT.via, "script", "falls back to the tooltips' item script")
	priced(ns)
	local b = hover(1001)
	eq(b and b[1][2], "1-2x 75% 4s", "the same block")
	check(hover(1001, ItemRefTooltip) ~= nil, "chat links too")
	check(hover(1001, ShoppingTooltip1) == nil, "not the comparison tooltip")
	Mock.reset()
	check(TooltipDataProcessor.AddTooltipPostCall ~= nil, "the mock puts tooltip data back")
end)

----------------------------------------------------------------------
-- When to sell
----------------------------------------------------------------------

-- The first chat line containing `text` (plain), or nil.
local function said(text)
	for _, line in ipairs(Mock.printed) do
		if line:find(text, 1, true) then return line end
	end
	return nil
end

-- The three purchases of boughtSome, in your bags.
local function heldThree()
	local ns = boughtSome()
	Mock.give(1001)
	Mock.give(1001)
	Mock.give(1006)
	ns.Sell.heldDirty = true
	return ns
end

scenario("an alert when what you bought and have not disenchanted is worth more", function()
	local ns = heldThree()
	local e = ns.db.log[1]
	eq(e.ask and e.ask[SOUL], 400, "a purchase keeps the lowest asks of the moment")
	eq(e.ask and e.ask[G_ASTRAL], 1500, "the essence too")
	eq(#ns.Sell.Held(), 3, "three bought, not disenchanted, in your bags")
	-- Soul Dust goes up by half: about 6s more, under the default 50s minimum
	Mock.AH.commodities[SOUL] = { { 600, 50 } }
	open(ns)
	scan(ns)
	Mock.advance(3)
	local c = ns.Sell.Compare()
	eq(c.thenV, 3135, "worth when bought, after the cut")
	eq(c.nowV, 3776, "worth at today's lowest asks")
	eq(string.format("%.1f", c.pct), "20.4", "up 20.4%")
	eq(#Mock.warnings, 0, "6s more is under the 50s minimum: no alert")
	ns.Slash("alert 10 5s")
	eq(ns.db.sellAlert, 10, "/des alert sets the percentage")
	eq(ns.db.sellMin, 500, "and the amount")
	local sounds = Mock.sounds
	Mock.advance(3)
	eq(#Mock.warnings, 1, "an alert in the middle of the screen")
	check((Mock.warnings[1] or ""):find("materials up 20% since you bought them - 3 items", 1, true), "it says by how much: " .. tostring(Mock.warnings[1]))
	local line = said("Materials are up since you bought them")
	check(line ~= nil, "and in chat")
	check(line and line:find("Soul Dust +50%", 1, true), "naming what rose: " .. tostring(line))
	check(line and line:find("3 items in your bags", 1, true), "and how many items")
	check(Mock.sounds > sounds, "with a sound")
	check(logHas(ns, "sell alert: 3 items, worth 3776 now against 3135 when bought (+20.4%): Soul Dust +50%"), "in the log")
	-- not again for the same rise
	Mock.advance(10)
	eq(#Mock.warnings, 1, "once, not every few seconds")
	-- another 10% up: again
	Mock.AH.commodities[SOUL] = { { 800, 50 } }
	check(ns.StartScan(true), "a scan that prices every material")
	Mock.advance(40)
	eq(#Mock.warnings, 2, "a second alert once it rose by another 10%")
	-- the window
	ns.Slash("sell")
	check(DESniperSellFrame and DESniperSellFrame:IsShown(), "/des sell opens the window")
	local soul
	for _, w in ipairs(Mock.widgets()) do
		if w.cells and w.cells.was and w:IsShown() and w.cells.name:GetText() == "Soul Dust" then soul = w end
	end
	check(soul ~= nil, "a line per material")
	eq(soul and soul.cells.pct:GetText():match("%+%d+%%"), "+100%", "Soul Dust doubled since bought")
	check(soul and soul.cells.units:GetText() == "3.4", "3.4 Soul Dust expected from the three")
	ns.Slash("sell")
	check(not DESniperSellFrame:IsShown(), "and closes it")
	Mock.printed = {}
	ns.Slash("sell chat")
	check(said("In your bags, bought and not disenchanted yet: 3 items") ~= nil, "/des sell chat says it in sentences")
	check(said("Soul Dust: ") ~= nil, "material by material")
	check(said("Selling alert: at the auction house, when what you bought and have not disenchanted is worth 10% and 5s more") ~= nil, "with the alert setting")
	-- the minimap button's tooltip
	DESniperMinimapButton._scripts.OnEnter(DESniperMinimapButton)
	local tip = false
	for _, l in ipairs(GameTooltip._lines or {}) do
		if tostring(l.left):find("Bought and not disenchanted: 3 items", 1, true) then tip = true end
	end
	check(tip, "the minimap button's tooltip mentions them")
	-- the disenchant window and the statistics open it too
	ns.Slash("de")
	ns.D.frame.sell:Click()
	check(DESniperSellFrame:IsShown(), "When to sell, from the disenchant window")
	ns.Sell.Hide()
	ns.Stats.Show()
	DESniperStatsFrame.sellButton:Click()
	check(DESniperSellFrame:IsShown(), "and from the statistics")
end)

scenario("the selling alert waits for this visit's prices, and keeps them fresh", function()
	local ns = heldThree()
	ns.Slash("alert 10 5s")
	Mock.AH.commodities[G_ASTRAL] = { { 2250, 20 } } -- up by half
	Mock.AH.noAnswer[L_GLIM] = true
	open(ns)
	scan(ns)
	Mock.advance(3)
	check(not ns.Sell.Fresh(ns.Sell.Mats()), "the shard has no price from this visit")
	eq(#Mock.warnings, 0, "no alert on an old price")
	Mock.AH.noAnswer[L_GLIM] = nil
	local from = #Mock.AH.log + 1
	Mock.advance(40)
	check(asked(L_GLIM, from) >= 1, "asked again after the pause")
	eq(#Mock.warnings, 1, "then the alert")
	check(said("Greater Astral Essence +50%") ~= nil, "naming the essence")
	-- ten minutes on, the held items' materials are looked up again
	from = #Mock.AH.log + 1
	Mock.jump(ns.Sell.REFRESH)
	Mock.advance(10)
	check(asked(SOUL, from) >= 1 and asked(G_ASTRAL, from) >= 1 and asked(L_GLIM, from) >= 1,
		"every ten minutes at the auction house")
	check(ns.Sell.Fresh(ns.Sell.Mats()), "fresh again")
	-- without a scan, a visit prices them by itself
	Mock.fire("AUCTION_HOUSE_CLOSED")
	Mock.advance(1)
	open(ns)
	from = #Mock.AH.log + 1
	Mock.advance(5)
	eq(asked(SOUL, from), 0, "not at once: the first scan may do it")
	Mock.advance(15)
	check(asked(SOUL, from) == 1 and asked(L_GLIM, from) == 1, "15 s on, nothing scanned: looked up")
	eq(asked(STRANGE, from), 0, "only what the held items give")
end)

scenario("no selling alert for what is not in your bags, kept, disenchanted, cheaper, or with it off", function()
	local ns = boughtSome()
	ns.Slash("alert 10 2s") -- two items are about 4s up
	Mock.AH.commodities[SOUL] = { { 600, 50 } }
	eq(#ns.Sell.Held(), 0, "nothing held while the items are in the mailbox")
	open(ns)
	scan(ns)
	Mock.advance(3)
	eq(#Mock.warnings, 0, "no alert for items not in your bags")
	Mock.give(1001)
	Mock.give(1006)
	ns.Sell.heldDirty = true
	ns.Slash("alert off")
	eq(ns.db.sellAlert, 0, "/des alert off")
	Mock.advance(3)
	eq(#Mock.warnings, 0, "off is off")
	ns.Slash("alert on")
	eq(ns.db.sellAlert, 10, "/des alert on: back to 10%")
	eq(ns.db.sellMin, 200, "the amount kept")
	ns.db.keep[1001], ns.db.keep[1006] = true, true
	ns.Sell.heldDirty = true
	Mock.advance(3)
	eq(#Mock.warnings, 0, "items you keep are not for disenchanting")
	ns.db.keep = {}
	ns.Sell.heldDirty = true
	local held = ns.Sell.Held()
	eq(#held, 2, "a cloak and the bracers")
	eq(held[1].price, 400, "the cloak is the oldest purchase of it")
	Mock.advance(3)
	eq(#Mock.warnings, 1, "now the alert comes")
	-- cheaper than when bought: nothing to say
	ns.Sell.last = nil
	Mock.AH.commodities[SOUL] = { { 300, 50 } }
	ns.StartScan(true)
	Mock.advance(40)
	check(ns.Sell.Compare().pct < 0, "worth less now")
	eq(#Mock.warnings, 1, "no alert when they are worth less")
	-- disenchanted: no longer held
	for _, e in ipairs(ns.db.log) do e.de = time() end
	ns.Sell.heldDirty = true
	eq(#ns.Sell.Held(), 0, "disenchanted ones are not held")
	ns.Slash("alert 10 nonsense")
	eq(ns.db.sellMin, 200, "a bad amount changes nothing")
	ns.Slash("alert many")
	eq(ns.db.sellAlert, 10, "nor a bad percentage")
	ns.Slash("alert 15%")
	eq(ns.db.sellAlert, 15, "15% is fine")
	check(logHas(ns, "Salvager off, sell alert 10% and 5000"), "the visit's settings line has it")
end)

scenario("material prices are kept by the hour", function()
	world()
	local ns = Mock.load(ADDON_DIR)
	Mock.jump(3600 - time() % 3600 + 60) -- a minute into an hour
	local slot = math.floor(time() / 3600)
	ns.StoreMatPrice(SOUL, 400)
	ns.StoreMatPrice(SOUL, 500)
	eq(ns.sdb.hours[SOUL][slot], 450, "an hour keeps its average")
	Mock.jump(3600)
	ns.StoreMatPrice(SOUL, 300)
	eq(ns.sdb.hours[SOUL][slot + 1], 300, "the next hour its own")
	eq(ns.sdb.hours[SOUL][slot], 450, "the hour before stays")
	-- a reload in the middle of the hour: the average so far counts once
	ns = Mock.load(ADDON_DIR)
	ns.StoreMatPrice(SOUL, 400)
	eq(ns.sdb.hours[SOUL][slot + 1], 350, "after a reload")
	-- four weeks on, the old hours go
	Mock.jump(29 * 86400)
	ns.StoreMatPrice(SOUL, 500)
	eq(ns.sdb.hours[SOUL][slot], nil, "older than 28 days: gone")
	eq(ns.sdb.hours[SOUL][math.floor(time() / 3600)], 500, "the new one kept")
	-- the auction house's answers go in
	world()
	ns = start()
	scan(ns)
	eq(ns.sdb.hours[STRANGE] and ns.sdb.hours[STRANGE][math.floor(time() / 3600)], 300, "each material answer goes in its hour")
end)

scenario("which hours of the day materials sell for most", function()
	world()
	local ns = Mock.load(ADDON_DIR)
	-- five whole days of prices from 17:00 to 22:00 your time: 21:00 a
	-- tenth over the rest, 17:00 a twentieth under
	local last = math.floor(time() / 3600) - 1
	local byDay, order = {}, {}
	for slot = last - 24 * 8, last do
		local hr = tonumber(date("%H", slot * 3600))
		if hr >= 17 and hr <= 22 then
			local day = date("%Y-%m-%d", slot * 3600)
			if not byDay[day] then
				byDay[day] = {}
				order[#order + 1] = day
			end
			byDay[day][hr] = slot
		end
	end
	local h, used, extra = {}, 0, 0
	ns.sdb.hours = { [SOUL] = h }
	for _, day in ipairs(order) do
		local d = byDay[day]
		local whole = true
		for hr = 17, 22 do
			if not d[hr] then whole = false end
		end
		if whole and used < 5 then
			used = used + 1
			for hr = 17, 22 do h[d[hr]] = (hr == 21) and 1100 or (hr == 17) and 950 or 1000 end
			if extra < 2 then
				extra = extra + 1
				h[d[17] - 5] = 1500 -- noon, on two days only
			end
		end
	end
	eq(used, 5, "five whole days")
	local hours, days = ns.Sell.Hours({ SOUL })
	eq(days, 5, "from five days")
	eq(string.format("%.1f", hours[21].pct), "10.0", "21:00 a tenth over the usual price")
	eq(hours[21].days, 5, "on five days")
	eq(string.format("%.1f", hours[17].pct), "-5.0", "17:00 a twentieth under")
	eq(string.format("%.1f", hours[19].pct), "0.0", "19:00 as usual")
	eq(hours[12].days, 2, "noon on two days")
	local ranked = ns.Sell.Ranked(hours)
	eq(ranked[1].hour, 21, "the best hour: two days of noon do not count yet")
	eq(ranked[#ranked].hour, 17, "the weakest")
	local text = ns.Sell.HoursText()
	check(text:find("21:00 +10%", 1, true) and text:find("Weakest: 17:00 -5.0%", 1, true), "in a sentence: " .. text)
	check(text:find("from 5 days", 1, true), "saying what it rests on")
	-- at 21:00 the alert can say so
	while tonumber(date("%H", time())) ~= 21 do Mock.jump(3600) end
	local note = ns.Sell.HourNote()
	check(note and note:find("21:00 is one of the best hours for materials: usually 10% more than the day's usual price (from 5 days)", 1, true), "this hour: " .. tostring(note))
	-- the window: one row for them all, one per material
	ns.Sell.Show()
	local all, cells
	for _, w in ipairs(Mock.widgets()) do
		if w.hrow and w:IsShown() and w.hrow.combined then all = w end
	end
	check(all ~= nil, "a row for all materials")
	eq(all and all.cells.name:GetText():match("All materials"), "All materials", "all, while none are yours yet")
	eq(all and all.cells[21]:GetText(), "+10", "21:00: +10")
	eq(all and all.cells[17]:GetText(), "-5", "17:00: -5")
	eq(all and all.cells[12]:GetText(), "+50", "noon shown")
	eq(all and all.cells[3]:GetText(), "", "no prices at 3:00")
	all._scripts.OnEnter(all)
	-- nothing yet
	world()
	ns = Mock.load(ADDON_DIR)
	check(ns.Sell.HoursText():find("none yet", 1, true), "with no prices by the hour: says how it fills in")
	ns.sdb.hours = { [SOUL] = { [last] = 400, [last - 1] = 410 } }
	check(ns.Sell.HoursText():find("from 1 day so far", 1, true) or ns.Sell.HoursText():find("from 2 days so far", 1, true), "a day of prices: not enough yet")
	ns.Sell.Show()
end)

scenario("green weapons of item level 21-30 give Greater Magic Essence, armor the Astral ones", function()
	world()
	Mock.AH.commodities[G_MAGIC] = { { 600, 40 } }
	local ns = start()
	scan(ns)
	local w, a = ns.Bracket(2, "weapon", 27), ns.Bracket(2, "armor", 27)
	eq(w.drops[2].mat, G_MAGIC, "a weapon's essence is Greater Magic Essence")
	eq(w.drops[2].chance, 0.75, "three times in four")
	eq(w.drops[1].mat, SOUL, "its dust is still Soul Dust")
	eq(w.drops[3].mat, L_GLIM, "and its shard a Large Glimmering Shard")
	eq(a.drops[2].mat, G_ASTRAL, "armor of the same level still gives Greater Astral Essence")
	local e = ns.ExpectedOut(2, "weapon", 30)
	check(e[G_MAGIC] and math.abs(e[G_MAGIC] - 1.125) < 1e-9, "1.125 Greater Magic Essence on average")
	eq(e[G_ASTRAL], nil, "and no Greater Astral Essence")
	-- 20% x 1.5 Soul Dust at 400, 75% x 1.5 at 600, 5% of a shard at 4000, less the 5% cut
	eq((ns.Value(2, "weapon", 27)), 945, "valued on Greater Magic Essence")
	-- 21-25 the same way, in place of Lesser Astral Essence
	local w2, a2 = ns.Bracket(2, "weapon", 23), ns.Bracket(2, "armor", 23)
	eq(w2.drops[2].mat, G_MAGIC, "weapons of 21-25 give Greater Magic Essence too")
	eq(w2.drops[2].chance, 0.75, "three times in four")
	eq(w2.drops[1].mat, STRANGE, "their dust is still Strange Dust")
	eq(w2.drops[3].mat, S_GLIM, "and their shard a Small Glimmering Shard")
	eq(a2.drops[2].mat, L_ASTRAL, "armor of 21-25 still gives Lesser Astral Essence")
	for _, lvl in ipairs({ 21, 25 }) do
		eq(ns.Bracket(2, "weapon", lvl).drops[2].mat, G_MAGIC, "weapons of item level " .. lvl)
	end
	-- 15% x 5 Strange Dust at 300, 75% x 1.5 at 600, 10% of a shard at 2500, less the 5% cut
	eq((ns.Value(2, "weapon", 23)), 1092, "valued on Greater Magic Essence")
	eq(ns.Bracket(2, "weapon", 20).drops[2].mat, G_MAGIC, "weapons of 16-20 as before")
	eq(ns.Bracket(2, "weapon", 31).drops[2].mat, 11134, "and those of 31-35: Lesser Mystic Essence")
end)

scenario("a material lookup with no answer is asked again at once, and given up on after 2 s", function()
	world()
	local ns = oneByOne(start())
	scan(ns)
	Mock.AH.noAnswer[SOUL] = true
	local before = Mock.calls("search")
	ns.StartMats({ SOUL })
	Mock.advance(2.1)
	local line = logHas(ns, "timeout: mat " .. SOUL .. ", no answer in 2.")
	check(line and line:find("(try 1 of 2); the client: sent 0.00", 1, true),
		"the first try is given up on after 2 s, with what the client did: " .. tostring(line))
	eq(ns.sdb.mats[SOUL].misses, nil, "not a miss yet")
	Mock.advance(2.1)
	eq(Mock.calls("search") - before, 2, "asked twice, the second time straight away")
	check(logHas(ns, "(try 2 of 2)"), "the second try is given up on too")
	check(logHas(ns, ns.MatName(SOUL) .. ": timeout, its price of 400 stays due (miss 1)"), "and only then is it a miss")
	eq(ns.sdb.mats[SOUL].misses, 1, "one miss")
end)

scenario("an answer that comes after the addon stopped waiting still prices the material", function()
	world()
	local ns = oneByOne(start())
	scan(ns)
	Mock.AH.slow[SOUL] = 5
	Mock.AH.commodities[SOUL] = { { 450, 50 } }
	ns.StartMats({ SOUL })
	Mock.advance(4.5)
	eq(ns.sdb.mats[SOUL].misses, 1, "both tries given up on")
	eq(ns.sdb.mats[SOUL].price, 400, "the old price meanwhile")
	Mock.advance(1)
	local line = logHas(ns, "late answer: mat " .. SOUL)
	check(line and line:find("5.0 s after it was first asked (given up after 2.0 s)", 1, true), "the log says it came late: " .. tostring(line))
	eq(ns.sdb.mats[SOUL].price, 450, "its price is taken")
	eq(ns.sdb.mats[SOUL].misses, nil, "and the miss forgotten")
	Mock.advance(3)
	local n = 0
	for _, l in ipairs(ns.db.debugLog) do
		if l:find("late answer: mat " .. SOUL, 1, true) then n = n + 1 end
	end
	eq(n, 1, "the second try's answer is not taken again")
	-- given up on, then asked again and answered: a results event after that
	-- is not the old request's late answer
	Mock.AH.slow[SOUL] = nil
	Mock.AH.noAnswer[SOUL] = true
	ns.StartMats({ SOUL })
	Mock.advance(4.5)
	Mock.AH.noAnswer[SOUL] = nil
	ns.StartMats({ SOUL })
	Mock.advance(1)
	Mock.fire("COMMODITY_SEARCH_RESULTS_UPDATED", SOUL)
	n = 0
	for _, l in ipairs(ns.db.debugLog) do
		if l:find("late answer: mat " .. SOUL, 1, true) then n = n + 1 end
	end
	eq(n, 1, "an answer taken settles the requests before it")
end)

scenario("a purchase with no answer is given up on after 3 s, and the next press buys", function()
	world()
	local ns = start()
	Mock.auction(1001, 500)
	scan(ns)
	eq(ns.B.state, "ARMED", "READY")
	Mock.AH.bidSilent = true
	ns.B.Press()
	Mock.advance(2.5)
	eq(ns.B.state, "BUYING", "still waiting after 2.5 s")
	Mock.advance(1)
	local line = logHas(ns, "buy: no answer for auction")
	check(line and line:find("the client: sent 0.00", 1, true), "the log says so, with what the client did: " .. tostring(line))
	check((ns.NoticeText() or ""):find("did not answer that purchase", 1, true), "the window says so: " .. tostring(ns.NoticeText()))
	Mock.advance(1)
	eq(ns.B.state, "ARMED", "the item was read again and is READY")
	Mock.AH.bidSilent = false
	press(ns)
	eq(ns.S.session.count, 1, "the next press buys it")
	eq(#ns.db.log, 1, "one purchase recorded")
	local bought = logHas(ns, "bought: Bandit Cloak for 500")
	check(bought and bought:find("after 0.2", 1, true) and bought:find("the client: sent 0.00", 1, true)
		and bought:find("answered 0.2", 1, true), "the purchase's line says how it went: " .. tostring(bought))
end)

scenario("a purchase answered after the addon stopped waiting is still recorded, once", function()
	world()
	local ns = start()
	Mock.auction(1001, 500)
	Mock.auction(1001, 520)
	scan(ns)
	Mock.AH.bidLatency = 5
	ns.B.Press()
	Mock.advance(3.6)
	check(logHas(ns, "buy: no answer for auction"), "given up on after 3 s")
	eq(ns.B.state, "ARMED", "the item was read again: the listing is still there")
	eq(ns.B.listing and ns.B.listing.price, 500, "READY on the same listing")
	Mock.advance(2)
	local line = logHas(ns, "bought late: Bandit Cloak for 500")
	check(line and line:find("5.0 s after the press", 1, true), "the late purchase is logged: " .. tostring(line))
	eq(ns.S.session.count, 1, "and counted")
	eq(#ns.db.log, 1, "and recorded for the statistics")
	eq(ns.db.log[1].price, 500, "at what it cost")
	eq(ns.B.listing and ns.B.listing.price, 520, "the next listing is READY")
	eq(ns.S.byKey["1001:0:0"].fail, 0, "the late answer is not counted as a failure")
	Mock.AH.bidLatency = nil
	press(ns)
	eq(ns.S.session.count, 2, "the next press buys the next one")
	eq(Mock.calls("bid"), 2, "two purchases sent in all")
	eq(Mock.AH.money, 100 * 10000 - 1020, "each paid for once")
end)

scenario("a purchase that completes after an error it was not the cause of is still recorded", function()
	world()
	local ns = start()
	Mock.auction(1001, 500)
	Mock.auction(1001, 520)
	scan(ns)
	ns.B.Press()
	-- the error of an earlier purchase, arriving while this one is out
	Mock.fire("AUCTION_HOUSE_SHOW_ERROR", 4)
	local row = ns.S.byKey["1001:0:0"]
	eq(row.fail, 1, "taken for this purchase's error")
	Mock.advance(1.5)
	check(logHas(ns, "bought late: Bandit Cloak for 500"), "its completion is recorded all the same")
	eq(ns.S.session.count, 1, "counted once")
	eq(#ns.db.log, 1, "and in the purchase log")
	eq(row.fail, 0, "the failure is undone")
	eq(row.missed, 0, "and so is the 'already sold' count")
	Mock.advance(3)
	eq(ns.B.state, "ARMED", "READY again")
	eq(ns.B.listing and ns.B.listing.price, 520, "on the next listing")
	press(ns)
	eq(ns.S.session.count, 2, "the next press buys it")
	eq(#ns.db.log, 2, "two purchases recorded")
end)

scenario("a purchase the game blocks stays READY and says so", function()
	world()
	local ns = start()
	Mock.auction(1001, 500)
	scan(ns)
	Mock.AH.bidSilent = true -- a blocked call never reaches the server
	ns.B.Press()
	Mock.fire("ADDON_ACTION_BLOCKED", "DESniper", "C_AuctionHouse.PlaceBid()")
	eq(ns.B.state, "ARMED", "nothing went out: still READY")
	check(logHas(ns, "the game blocked C_AuctionHouse.PlaceBid() from DE Sniper"), "the log says so")
	check((ns.NoticeText() or ""):find("Press Buy again", 1, true), "the window says what to do: " .. tostring(ns.NoticeText()))
	Mock.fire("ADDON_ACTION_BLOCKED", "SomeOtherAddon", "C_AuctionHouse.PlaceBid()")
	Mock.AH.bidSilent = false
	press(ns)
	eq(ns.S.session.count, 1, "the next press buys")
end)

scenario("a message the client drops during a purchase shows on the purchase's line", function()
	world()
	local ns = start()
	Mock.auction(1001, 500)
	scan(ns)
	ns.B.Press()
	Mock.fire("AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED")
	Mock.advance(1)
	eq(ns.S.session.count, 1, "bought")
	local line = logHas(ns, "bought: Bandit Cloak")
	check(line and line:find("dropped 0.00", 1, true), "the drop is on the purchase's line: " .. tostring(line))
	eq(logHas(ns, "throttle: the client dropped"), nil, "not a line of its own")
	for _ = 1, 200 do
		if not ns.Q.active then break end
		Mock.advance(0.05)
	end
	Mock.fire("AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED")
	check(logHas(ns, "throttle: the client dropped a message that was not one of ours"), "with nothing of ours waiting, it says so")
	eq(logHas(ns, "dropped nil"), nil, "never 'dropped nil'")
end)

scenario("Skip opens under the READY item, Accept only when buying stops to ask", function()
	world()
	local ns = start()
	Mock.auction(1001, 500)
	scan(ns)
	local f = DESniperFrame
	eq(ns.B.state, "ARMED", "an item is READY")
	check(f.strip:IsShown(), "the strip is open")
	eq(ns.UI.stripAt, 1, "under the first row")
	eq(ns.UI.rowFrames[1].row, ns.B.row, "the item being bought")
	eq(ns.UI.visibleRows, 13, "the list gives it one row's room")
	check(f.skip:IsShown() and f.skip:IsEnabled(), "Skip is there")
	check(not f.accept:IsShown() and not f.accept:IsEnabled(), "Accept is not: nothing to accept")
	check((f.stripText:GetText() or ""):find("Skip passes on it", 1, true), "it says what Skip does")
	DESniperSkipButton:Click()
	Mock.advance(1)
	eq(ns.B.state, "DONE", "Skip passed on it: nothing else to buy")
	check(logHas(ns, "skip: Bandit Cloak at 500 (armed)"), "the log says so")
	check(not f.strip:IsShown(), "the strip closes with nothing to act on")
	eq(ns.UI.visibleRows, 14, "and the list has its row back")
	check(not f.skip:IsEnabled(), "Skip does nothing now, even from a macro")
end)

scenario("Accept opens next to Skip when buying stops on a price jump", function()
	world()
	local ns = start()
	ns.db.confirm = "always"
	Mock.auction(1001, 500)
	Mock.auction(1001, 510)
	Mock.auction(1001, 700) -- +37% on the last price paid
	scan(ns)
	press(ns) press(ns)
	eq(ns.B.state, "JUMP", "stopped on the jump")
	local f = DESniperFrame
	check(f.strip:IsShown(), "the strip is open")
	check(f.accept:IsShown() and f.accept:IsEnabled(), "with Accept")
	check(f.skip:IsShown() and f.skip:IsEnabled(), "and Skip")
	local text = f.stripText:GetText() or ""
	check(text:find("Up 37% on the last one you paid: Accept buys it anyway, Skip moves on.", 1, true), "saying what they do: " .. text)
	DESniperAcceptButton:Click()
	eq(ns.B.state, "ARMED", "Accept arms it")
	check(logHas(ns, "accept: Bandit Cloak at 700 (jump)"), "the log says so")
	check(not f.accept:IsShown(), "and Accept goes away")
	press(ns)
	eq(Mock.calls("bid"), 3, "bought")
end)

scenario("a picked row over your limits gets Accept under it, brought into view", function()
	world()
	for i = 1, 16 do
		Mock.item(3000 + i, { name = "Plain Cloak " .. i, classID = 4, quality = 2, ilvl = 28, equipLoc = "INVTYPE_CLOAK" })
		Mock.auction(3000 + i, 880 + i) -- worth more than they cost, but over the 836 limit
	end
	local ns = start()
	scan(ns)
	local rows = ns.RowsShown()
	eq(#rows, 16, "sixteen near misses listed")
	local f = DESniperFrame
	check(not f.strip:IsShown(), "nothing to act on yet")
	local pick = rows[16]
	ns.B.Select(pick)
	Mock.advance(2)
	eq(ns.B.state, "OVER", "it stops on the picked row")
	check(f.strip:IsShown() and f.accept:IsShown(), "Accept opens")
	eq(ns.UI.rowFrames[ns.UI.stripAt].row, pick, "under the picked row")
	check((f.stripText:GetText() or ""):find("Not bought: ", 1, true), "saying why it was not bought")
	f:GetScript("OnMouseWheel")(f, 1) -- you scroll back up
	check(not f.strip:IsShown(), "out of sight, the strip is not shown")
	eq(ns.UI.visibleRows, 14, "and the list is whole")
	DESniperAcceptButton:Click()
	eq(ns.B.state, "ARMED", "Accept still works from a macro")
end)

-- What hovering the Sell tab's block shows, under its title.
local function sellLines()
	local f = DESniperSellTab
	f._scripts.OnEnter(f)
	local out = {}
	for i = 2, #GameTooltip._lines do out[#out + 1] = GameTooltip._lines[i].left end
	f._scripts.OnLeave(f)
	return out
end

scenario("an enchanting material in the Sell tab gets a suggested price", function()
	world()
	local _, sf = Mock.auctionHouseUI()
	Mock.AH.commodities[SOUL] = { { 410, 237 }, { 416, 217 }, { 417, 36 }, { 418, 469 } }
	local ns = start()
	sf:Show()
	sf:SetItem(Mock.itemLocation(SOUL, 20))
	local f = DESniperSellTab
	check(f and f:IsShown(), "a panel for the material")
	-- in the Sell tab itself, under Create Auction, where nothing covers it
	local at = f._points and f._points[1] or {}
	check(at[1] == "TOPLEFT" and at[2] == sf.PostButton and at[3] == "BOTTOMLEFT", "under Create Auction")
	check(f:GetFrameLevel() >= sf.PostButton:GetFrameLevel() and f:GetFrameLevel() > sf.Overlay:GetFrameLevel(),
		"above the overlay for dropping items, so its button clicks")
	eq(f.price:GetText(), "Reading its listings...", "until the auction house answers")
	eq(sellLines()[2], "Reading its listings...", "the tooltip says so too")
	check(not f.use:IsEnabled(), "no price to use yet")
	Mock.advance(0.5)
	eq(f.price:GetText(), "|cffffffff" .. ns.Money(409) .. "|r each: 1c under the cheapest", "the suggested price in short")
	check((f.advice:GetText() or ""):find("No price history for it yet", 1, true), "what to do")
	check((f.more:GetText() or ""):find("hover for listings, usual price, best hours", 1, true), "and where the rest is")
	f._scripts.OnEnter(f)
	eq(GameTooltip._lines[1] and GameTooltip._lines[1].left, "DE Sniper: selling Soul Dust", "hovering it: the whole story")
	f._scripts.OnLeave(f)
	local lines = sellLines()
	check(lines[2]:find("Suggested: |cffffffff" .. ns.Money(409) .. "|r each, 1c under the cheapest. You get " .. ns.Money(388) .. " each after the 5% cut.", 1, true),
		"1c under the cheapest, and what you get: " .. lines[2])
	eq(lines[3], "Cheapest now: 237 at " .. ns.Money(410) .. ", 217 at " .. ns.Money(416) .. ", 36 at " .. ns.Money(417) .. " - 959 listed in all.", "who sells for how much")
	check(lines[1]:find("No price history for it yet", 1, true), "no advice without history: " .. lines[1])
	check(lines[4]:find("Usual price: not known yet", 1, true), "no usual price yet")
	check(lines[5]:find("Best hours: not known yet", 1, true), "no best hours yet")
	check(logHas(ns, "sell: Soul Dust in the sell slot, suggested 409 (under), cheapest 410 of 959 listed"), "the log has it")
	check(f.use:IsEnabled(), "Use this price")
	f.use:Click()
	eq(sf.PriceInput:GetAmount(), 409, "puts it in the price box")
	check((sf.updates or 0) > 0, "and lets Blizzard's window update its totals")
	check(logHas(ns, "sell: Soul Dust price set to 409 (under)"), "logged")
	f._scripts.OnEnter(f)
	sf:PostItem()
	check(logHas(ns, "posted: Soul Dust x20 at 409 each (suggested 409)"), "what you list is logged")
	check(not f:IsShown(), "the slot is empty after posting: no panel")
	check(not GameTooltip:IsOwned(f), "nor its tooltip")
	sf:SetItem(Mock.itemLocation(1001, 1))
	Mock.advance(0.5)
	check(not f:IsShown(), "nor for an item that is not a material")
	sf:SetItem(Mock.itemLocation(SOUL, 5))
	Mock.advance(0.5)
	check(f:IsShown(), "a material again")
	sf:Hide()
	check(not f:IsShown(), "gone with the Sell tab")
	sf:Show()
	check(f:IsShown(), "and back with it")
end)

scenario("the suggestion skips a few cheap units, matches your own, and works without copper", function()
	world()
	local _, sf = Mock.auctionHouseUI()
	local ns = start()
	sf:Show()
	local function sell(list)
		Mock.AH.commodities[SOUL] = list
		sf:SetItem(Mock.itemLocation(SOUL, 20))
		Mock.advance(0.5)
		return sellLines()
	end
	local lines = sell({ { 300, 3 }, { 410, 237 }, { 416, 217 } })
	eq(ns.Sell.tab.price, 409, "1c under the rest")
	eq(DESniperSellTab.price:GetText(), "|cffffffff" .. ns.Money(409) .. "|r each: 1c under " .. ns.Money(410) .. ", past 3 cheap ones", "in short")
	check(lines[2]:find("1c under " .. ns.Money(410) .. ": the 3 at " .. ns.Money(300) .. " are far under the rest and sell first anyway", 1, true),
		"says why: " .. lines[2])
	lines = sell({ { 405, 20, own = true }, { 410, 237 } })
	eq(ns.Sell.tab.price, 405, "your own listing is already in front: the same price")
	check(lines[2]:find("the same as yours, already in front of the rest", 1, true), "says so: " .. lines[2])
	eq(DESniperSellTab.price:GetText(), "|cffffffff" .. ns.Money(405) .. "|r each: the same as yours", "in short")
	check(lines[3]:find("Yours: 20 at " .. ns.Money(405), 1, true), "and lists yours: " .. lines[3])
	lines = sell({ { 300, 5, own = true }, { 410, 237 } })
	eq(ns.Sell.tab.price, 409, "your own far under the rest are not matched")
	lines = sell({})
	check(lines[3]:find("Nobody else is selling it right now.", 1, true), "nobody selling: " .. tostring(lines[3]))
	eq(ns.Sell.tab.price, nil, "and no history: no price")
	check(lines[2]:find("No price to suggest", 1, true), "says so: " .. lines[2])
	check((DESniperSellTab.price:GetText() or ""):find("No price to suggest", 1, true), "in the block too")
	check(not DESniperSellTab.use:IsEnabled(), "nothing to use")
	ns.sdb.mats[SOUL] = { price = 420, checked = time() }
	lines = sell({})
	eq(ns.Sell.tab.price, 420, "the last price seen then")
	check(lines[2]:find("the last price seen: nobody else is selling it now", 1, true), "says so: " .. lines[2])
	Mock.AH.copper = false
	lines = sell({ { 400, 50 } })
	eq(ns.Sell.tab.price, 300, "1s under where the auction house takes no copper")
	check(lines[2]:find("1s under the cheapest", 1, true), "says so: " .. lines[2])
end)

scenario("the Sell tab says when to sell, from the material's prices by the hour", function()
	world()
	local _, sf = Mock.auctionHouseUI()
	local ns = start()
	local hr = tonumber(date("%H", time()))
	local best = (hr + 3) % 24
	local label = string.format("%02d:00", best)
	local now = math.floor(time() / 3600)
	local h = {}
	for slot = now - 6 * 24, now - 1 do
		h[slot] = (tonumber(date("%H", slot * 3600)) == best) and 430 or 400
	end
	ns.sdb.hours = ns.sdb.hours or {}
	ns.sdb.hours[SOUL] = h
	sf:Show()
	local function sell(price)
		Mock.AH.commodities[SOUL] = { { price, 237 } }
		sf:SetItem(Mock.itemLocation(SOUL, 20))
		Mock.advance(0.5)
		return sellLines()
	end
	local lines = sell(410)
	check(lines[1]:find("It usually sells for about 7.5% more around " .. label .. ": worth waiting if you can.", 1, true), "a better hour: " .. lines[1])
	eq(lines[4], "Usual price: " .. ns.Money(400) .. ", the median of 144 hourly prices of the last 7 days, now +2.5%.", "its usual price")
	check(lines[5]:find("Sells best at " .. label .. " +7.5% against its day's usual price; now, ", 1, true), "the best hours: " .. lines[5])
	lines = sell(430)
	eq(lines[1], "|cff40ff40A good time to sell: 7.5% above its usual price.|r", "above the usual price")
	lines = sell(370)
	eq(lines[1], "|cffff6060Below its usual price (-7.5%): hold it if you can. It usually sells best around " .. label .. ".|r", "below it")
end)

scenario("the Sell tab says when three lesser essences fetch more as a greater", function()
	world()
	local _, sf = Mock.auctionHouseUI()
	local ns = start()
	scan(ns)
	sf:Show()
	sf:SetItem(Mock.itemLocation(L_ASTRAL, 9))
	Mock.advance(0.5)
	local lines = sellLines()
	check(lines[#lines]:find("Three of these make one Greater Astral Essence, which sells for " .. ns.Money(1500) .. ": " .. ns.Money(500) .. " each, 11% more. Combine them before you sell.", 1, true),
		"combine them: " .. lines[#lines])
	eq(DESniperSellTab.more:GetText(), "|cffffd200Combine three into one Greater Astral Essence: 11% more.|r", "in the block, in short")
	sf:SetItem(Mock.itemLocation(G_ASTRAL, 2))
	Mock.advance(0.5)
	lines = sellLines()
	check(not lines[#lines]:find("splits into", 1, true), "a greater one is worth more whole here")
end)

scenario("Auctionator's Selling tab gets the panel too, right of the item's name", function()
	world()
	local _, sf = Mock.auctionHouseUI()
	local atorTab, sale = Mock.auctionatorUI()
	Mock.AH.commodities[SOUL] = { { 410, 237 }, { 416, 217 } }
	local ns = start()
	check(logHas(ns, "sell: Auctionator's Selling tab found"), "found when the auction house opens")
	atorTab:Show()
	check(rawget(_G, "DESniperSellStrip") == nil, "nothing before an item is picked")
	sale:Pick(SOUL, 20)
	local f = DESniperSellStrip
	check(f and f:IsShown(), "a strip for the material")
	local at = f._points and f._points[1] or {}
	check(at[1] == "TOPLEFT" and at[2] == sale.TitleArea.Text and at[3] == "TOPRIGHT", "right of the item's name")
	at = f._points and f._points[2] or {}
	check(at[1] == "BOTTOMRIGHT" and at[2] == sale.TitleArea, "to the end of Auctionator's title row")
	eq(f.price:GetText(), "Reading its listings...", "until the auction house answers")
	check(not f.use:IsEnabled(), "nothing to use yet")
	Mock.advance(0.5)
	eq(f.price:GetText(), "Suggested |cffffffff" .. ns.Money(409) .. "|r each: 1c under the cheapest", "the suggested price")
	check((f.advice:GetText() or ""):find("No price history for it yet", 1, true), "what to do")
	check(logHas(ns, "sell: Soul Dust in Auctionator's Selling tab, suggested 409 (under), cheapest 410 of 454 listed"), "logged")
	f._scripts.OnEnter(f)
	eq(GameTooltip._lines[1] and GameTooltip._lines[1].left, "DE Sniper: selling Soul Dust", "hovering it: the whole story")
	check((GameTooltip._lines[3] and GameTooltip._lines[3].left or ""):find("You get " .. ns.Money(388) .. " each after the 5% cut", 1, true),
		"what you get after the cut")
	f._scripts.OnLeave(f)
	f.use._scripts.OnEnter(f.use)
	check((GameTooltip._lines[2] and GameTooltip._lines[2].left or ""):find("press Post yourself", 1, true), "Auctionator's button is Post")
	f.use._scripts.OnLeave(f.use)
	f.use:Click()
	eq(sale.Price:GetAmount(), 409, "Use this price: in Auctionator's price box")
	eq(sale.salesPriceCalls, 1, "set the way Auctionator sets it")
	check(logHas(ns, "sell: Soul Dust price set to 409 (under) in Auctionator"), "logged")
	sale:PostItem()
	check(logHas(ns, "posted: Soul Dust x20 at 409 each (suggested 409)"), "the post is logged with the suggestion")
	check(not f:IsShown(), "nothing picked after posting: no strip")
	sale:Pick(1001, 1)
	check(not f:IsShown(), "nor for an item that is not a material")
	-- from one tab to the other
	sale:Pick(SOUL, 5)
	Mock.advance(0.5)
	check(f:IsShown(), "a material again")
	atorTab:Hide()
	check(not f:IsShown(), "gone with Auctionator's tab")
	sf:Show()
	sf:SetItem(Mock.itemLocation(SOUL, 3))
	Mock.advance(0.5)
	check(DESniperSellTab:IsShown() and not f:IsShown(), "Blizzard's Sell tab has its own block")
	DESniperSellTab.use:Click()
	eq(sf.PriceInput:GetAmount(), 409, "whose button fills Blizzard's price box")
	eq(sale.salesPriceCalls, 1, "not Auctionator's")
	sf:Hide()
	atorTab:Show()
	check(f:IsShown() and not DESniperSellTab:IsShown(), "and back in Auctionator's")
end)

scenario("Auctionator's strip says to combine essences first", function()
	world()
	Mock.auctionHouseUI()
	local ns = start()
	local atorTab, sale = Mock.auctionatorUI() -- Auctionator makes its tabs a moment after the window opens
	scan(ns)
	check(logHas(ns, "sell: Auctionator's Selling tab found"), "found all the same")
	atorTab:Show()
	sale:Pick(L_ASTRAL, 9)
	Mock.advance(0.5)
	eq(DESniperSellStrip.advice:GetText(), "|cffffd200Combine three into one Greater Astral Essence: 11% more.|r", "what to do first")
end)

scenario("no Auctionator: nothing looks for it", function()
	world()
	local _, sf = Mock.auctionHouseUI()
	local ns = start()
	Mock.advance(2)
	check(not logHas(ns, "Auctionator's Selling tab found"), "not found")
	sf:Show()
	sf:SetItem(Mock.itemLocation(SOUL, 3))
	Mock.advance(0.5)
	check(DESniperSellTab:IsShown(), "Blizzard's Sell tab works as before")
	check(rawget(_G, "DESniperSellStrip") == nil, "and no strip is made")
end)

-- Searches the client was asked for an item since a point in the mock's
-- log, and when each went out (ignored ones included).
local function searchesFor(id, from)
	local at = {}
	for i = (from or 0) + 1, #Mock.AH.log do
		local e = Mock.AH.log[i]
		if e.kind == "search" and e.detail == id then at[#at + 1] = e.at end
	end
	return #at, at
end

scenario("materials are priced all in one query; what it leaves out is asked one by one", function()
	world()
	Mock.AH.commodities[SOUL] = { { 420, 10 }, { 400, 40 } } -- the lowest of several listings
	Mock.auction(1001, 500)
	local ns = start()
	ns.db.auto = false
	local function alone(id, from) -- searches for it on its own
		local n = 0
		for i = from or 1, #Mock.AH.log do
			local x = Mock.AH.log[i]
			if x.kind == "search" and x.detail == id then n = n + 1 end
		end
		return n
	end
	local first = #Mock.AH.log + 1
	check(ns.StartScan(), "scan starts")
	Mock.advance(0.1)
	local e = Mock.AH.log[first]
	eq(e and e.kind, "matkeys", "the visit's first query asks for the materials")
	eq(e and e.ids and #e.ids, #ns.MAT_ORDER, "all of them at once")
	Mock.advance(40)
	check(not ns.S.scanning, "scan finished")
	eq(Mock.calls("matkeys"), 1, "one query for them")
	eq(ns.sdb.mats[SOUL].price, 400, "each at its lowest price per unit")
	eq(ns.sdb.mats[G_ASTRAL].price, 1500, "the essence too")
	local listed, others = 0, 0
	for _, id in ipairs(ns.MAT_ORDER) do
		if Mock.AH.commodities[id] then
			listed = listed + 1
			eq(alone(id, first), 0, "a material in its answer is not asked again: " .. id)
		elseif alone(id, first) == 1 then
			others = others + 1
		end
	end
	eq(others, #ns.MAT_ORDER - listed, "each one not in its answer is asked on its own, once")
	eq(ns.S.keySearchWorked, true, "the client answers that kind of query")
	eq(ns.B.state, "ARMED", "then the listings: READY")

	-- re-pricing what is due: one query too
	for _, m in pairs(ns.sdb.mats) do m.checked, m.t = time() - 1000, time() - 1000 end
	Mock.AH.commodities[SOUL] = { { 380, 50 } }
	local mark = #Mock.AH.log + 1
	Mock.advance(1.5)
	eq(asked(SOUL, mark), 1, "Soul Dust re-priced")
	eq(alone(SOUL, mark), 0, "in one query")
	eq(ns.sdb.mats[SOUL].price, 380, "at its new price")
	eq(ns.MatPass.left, 0, "the pass is done")
	local line = logHas(ns, "materials in one query: ")
	check(line and line:find("priced after 0.20 s", 1, true), "the log has the answer: " .. tostring(line))

	-- a query on its way when a scan starts is kept, and a material moved to
	-- the front that it does not cover is added to its pass
	Mock.advance(5)
	Mock.AH.latency = 1.5
	mark = #Mock.AH.log + 1
	check(ns.StartMats({ SOUL, G_ASTRAL }), "re-pricing two")
	eq(ns.Q.active and ns.Q.active.kind, "matkeys", "in one query, on its way")
	ns.PrioritizeMats({ SOUL, S_GLOW })
	eq(ns.MatPass.left, 3, "Small Glowing Shard added to the pass")
	ns.StartScan()
	Mock.advance(4)
	eq(ns.MatPass.left, 0, "the pass finished, scan or not")
	eq(alone(SOUL, mark), 0, "Soul Dust was in the query")
	eq(alone(S_GLOW, mark), 1, "the shard asked on its own")
	Mock.AH.latency = 0.2
	Mock.advance(40)
	check(not ns.S.scanning, "the scan finished too")

	-- /des timing says how materials are priced
	Mock.printed = {}
	ns.Slash("timing")
	check(said("materials in one query: 1.") or said("materials in one query: 0."), "its answers timed")
	check(said("materials: all in one query"), "and that they go in one query")
end)

scenario("a client that leaves materials out of one query, or never answers it, prices them one by one", function()
	world()
	Mock.AH.keysNoCommodities = true
	local ns = start()
	ns.db.auto = false
	scan(ns)
	eq(Mock.calls("matkeys"), 1, "tried once")
	check(logHas(ns, "materials in one query: none came back - asking each on its own from now on"), "the log says why")
	eq(ns.sdb.mats[SOUL].price, 400, "priced one by one")
	eq(ns.UseMatKeys(), false, "not tried again this session")
	Mock.printed = {}
	ns.Slash("timing")
	check(said("materials: one by one (this client did not answer them in one query)"), "/des timing says so")

	-- never answered: given up on after 4 s; twice in a row, one by one from then on
	world()
	Mock.AH.keysSilent = true
	ns = start()
	ns.db.auto = false
	check(ns.StartScan(), "scan starts")
	Mock.advance(4.3)
	check(logHas(ns, "timeout: matkeys " .. #ns.MAT_ORDER .. ", no answer in 4."), "no answer: given up on after 4 s")
	check(logHas(ns, "materials in one query: timeout - asking each on its own"), "then asked one by one")
	eq(ns.UseMatKeys(), true, "once is not enough to stop")
	Mock.advance(40)
	eq(ns.sdb.mats[SOUL].price, 400, "priced one by one")
	check(not ns.S.scanning, "scan finished")
	check(ns.StartScan(true), "a scan pricing every material again")
	Mock.advance(4.3)
	eq(ns.UseMatKeys(), false, "twice in a row: one by one from now on")
	check(logHas(ns, "asking each on its own from now on"), "the log says so")
	Mock.advance(40)

	-- depth over 1 needs each material's listings: one by one
	world()
	ns = start()
	ns.db.auto = false
	ns.db.depth = 10
	scan(ns)
	eq(Mock.calls("matkeys"), 0, "depth 10: not in one query")
	check(asked(SOUL) >= 1, "asked on its own")
	Mock.printed = {}
	ns.Slash("timing")
	check(said("materials: one by one (depth over 1 needs their listings)"), "/des timing says why")
end)

scenario("after a material's second try, the next material lookup waits 2 s", function()
	world()
	local ns = oneByOne(start())
	scan(ns)
	Mock.advance(5)
	local mark = #Mock.AH.log
	check(ns.StartMats({ SOUL, G_ASTRAL }), "re-pricing starts")
	Mock.advance(1)
	local _, soul = searchesFor(SOUL, mark)
	local _, astral = searchesFor(G_ASTRAL, mark)
	check(soul[1] and astral[1] and astral[1] - soul[1] < 0.6, "with no miss, one goes out after the other at once")
	check(not logHas(ns, "spacing:"), "nothing held")

	mark = #Mock.AH.log
	Mock.AH.ignore[SOUL] = 1 -- the client ignores Soul Dust once
	check(ns.StartMats({ SOUL, G_ASTRAL, L_GLIM }), "re-pricing starts again")
	Mock.advance(3)
	eq(searchesFor(SOUL, mark), 2, "Soul Dust asked twice: ignored, then answered")
	check(logHas(ns, "timeout: mat 11083, no answer in 2."), "the first try timed out after 2 s")
	eq(searchesFor(G_ASTRAL, mark), 0, "the next material waits")
	Mock.advance(3)
	_, soul = searchesFor(SOUL, mark)
	_, astral = searchesFor(G_ASTRAL, mark)
	check(astral[1] and astral[1] - soul[2] >= 2, "until 2 s after Soul Dust's second try")
	eq(searchesFor(L_GLIM, mark), 1, "and the one after it goes out at once")
	check(logHas(ns, "spacing: mat 11082 sent 2."), "the log says so")
	eq(ns.sdb.mats[G_ASTRAL].misses or 0, 0, "nothing counted as a miss")

	-- only material lookups wait: a scan's first page goes out during the gap
	mark = #Mock.AH.log
	Mock.AH.ignore[SOUL] = 1
	check(ns.StartMats({ SOUL }), "one material")
	Mock.advance(2.6)
	eq(searchesFor(SOUL, mark), 2, "answered on its second try")
	local browse = Mock.calls("browse")
	check(ns.StartScan(), "a scan starts during the gap")
	Mock.advance(0.5)
	check(Mock.calls("browse") > browse, "its first page is not held")
end)

scenario("Blizzard's Auctions tab reloading your auctions does not pause the addon", function()
	world()
	local ns = start()
	Mock.advance(1)
	userQuery(function() C_AuctionHouse.QueryOwnedAuctions({}) end)
	check(not ns.Paused(), "your auctions reloaded: no pause")
	check(logHas(ns, "someone else's query: QueryOwnedAuctions (your auctions or bids: no pause)"), "the log has it")
	userQuery(function() C_AuctionHouse.QueryBids({}, {}) end)
	check(not ns.Paused(), "nor for your bids")
	Mock.advance(1)
	userQuery(function() C_AuctionHouse.SendSearchQuery(C_AuctionHouse.MakeItemKey(1003), {}, false) end)
	check(ns.Paused(), "a search of yours still pauses")
end)

local function rowFrame(ns, row)
	for _, rf in ipairs(ns.UI.rowFrames) do
		if rf.row == row and rf:IsShown() then return rf end
	end
end

local function rightClick(ns, row)
	local rf = assert(rowFrame(ns, row), "the row is shown")
	Mock.menu = nil
	rf:GetScript("OnClick")(rf, "RightButton")
	return Mock.menu, rf
end

scenario("right-click a row: skip it or ignore it, and undo either in the Ignored window", function()
	world()
	local ns = start()
	Mock.auction(1001, 500)
	Mock.auction(1002, 600)
	scan(ns)
	eq(ns.B.state, "ARMED", "an item is READY")
	local ready, other = ns.B.row, nil
	for _, r in ipairs(ns.S.rows) do
		if r ~= ready and r.alive then other = r end
	end
	check(other ~= nil, "a second item is listed")
	local name = ns.RowName(other)

	local m, rf = rightClick(ns, other)
	check(m and m.owner == rf, "right-click opens a menu on the row")
	local texts = {}
	for _, e in ipairs(m.entries) do texts[#texts + 1] = e.text or "-" end
	eq(table.concat(texts, " | "), name .. " | Skip for now | Ignore permanently | - | Ignored and skipped items...", "its entries")
	eq(m.entries[1].kind, "title", "the item's name is its title")
	check(m.entries[2].tooltip and m.entries[3].tooltip, "Skip and Ignore explain themselves")
	check(Mock.menuClick("Skip for now"), "Skip for now")
	eq(other.alive, false, "the row is off the list")
	eq(ns.S.byKey[other.ks], nil, "gone from it")
	eq(ns.B.row, ready, "the READY item is untouched")
	eq(ns.B.state, "ARMED", "and still READY")
	check(logHas(ns, "skip: " .. name .. " at 600 (from the list)"), "logged")

	-- the Ignored window lists it, with Undo
	DESniperFrame.ignoredButton:Click()
	local w = DESniperIgnoredFrame
	check(w and w:IsShown(), "the Ignored button opens the window")
	local lines = ns.UI.ignoredLines
	eq(lines[1].entry and lines[1].entry.kind, "skip", "the skipped item is listed")
	eq(lines[1].cells.name:GetText(), name, "by name")
	eq(lines[1].cells.what:GetText(), "Skipped at " .. ns.Money(600) .. ", 60 min left", "at what price, for how long")
	check(not lines[2]:IsShown(), "and nothing else")
	eq(w.foot:GetText(), "1 skipped, 0 ignored", "counted")
	lines[1]:GetScript("OnEnter")(lines[1])
	lines[1].undo:Click()
	eq(ns.S.byKey[other.ks], other, "Undo: the row is back on the list")
	eq(other.alive, true, "buyable again")
	check(said(name .. " is no longer skipped: it is back on the list."), "chat says so")
	check(logHas(ns, "unskip: " .. name), "logged")
	check(w.empty:IsShown(), "the window is empty now")
	eq(w.foot:GetText(), "0 skipped, 0 ignored", "and counts nothing")

	-- ignore it permanently, then undo that
	check(rightClick(ns, other), "the menu again")
	check(Mock.menuClick("Ignore permanently"), "Ignore permanently")
	local e = ns.db.ignore[other.id]
	check(type(e) == "table" and e.name == name and e.at, "kept with its name and the date")
	eq(ns.S.byKey[other.ks], nil, "off the list")
	check(said(name .. " will be ignored from now on. The Ignored button (or /des ignored) undoes it."), "chat says how to undo it")
	eq(lines[1].entry and lines[1].entry.kind, "ignore", "the window shows it at once")
	eq(lines[1].cells.what:GetText(), "Ignored permanently, since " .. date("%d %b", time()), "since today")
	Mock.advance(130)
	scan(ns)
	eq(ns.S.byKey[other.ks], nil, "a scan does not bring it back")
	lines[1].undo:Click()
	eq(ns.db.ignore[other.id], nil, "Undo: no longer ignored")
	check(said(name .. " is no longer ignored: it comes back with the next scan."), "chat says when it comes back")
	check(logHas(ns, "unignore: " .. name), "logged")
	scan(ns)
	check(ns.S.byKey[other.ks] and ns.S.byKey[other.ks].alive, "the next scan lists it again")

	-- the window from the menu, and from /des ignored
	w:Hide()
	check(rightClick(ns, ns.B.row), "the READY item's menu")
	check(Mock.menuClick("Ignored and skipped items..."), "its last entry")
	check(w:IsShown(), "opens the window")
	ns.Slash("ignored")
	check(not w:IsShown(), "/des ignored closes it")
	ns.Slash("ignored")
	check(w:IsShown(), "and opens it")
end)

scenario("Skip from the menu of the item being bought moves on, and waits while it is being bought", function()
	world()
	local ns = start()
	Mock.auction(1001, 500)
	Mock.auction(1001, 510)
	scan(ns)
	local row = ns.B.row
	eq(ns.B.state, "ARMED", "READY")
	Mock.AH.bidLatency = 5
	press(ns)
	eq(ns.B.state, "BUYING", "being bought")
	check(rightClick(ns, row), "its menu while it is being bought")
	eq(Mock.menuClick("Skip for now"), false, "Skip cannot interrupt a purchase")
	Mock.advance(6)
	Mock.AH.bidLatency = nil
	eq(ns.B.state, "ARMED", "the next copy is READY")
	check(rightClick(ns, row), "the menu again")
	check(Mock.menuClick("Skip for now"), "Skip for now")
	eq(ns.B.state, "DONE", "it moves on, as the Skip button does")
	check(logHas(ns, "skip: Bandit Cloak at 510 (armed)"), "logged as a skip of the READY item")
	DESniperFrame.ignoredButton:Click()
	eq(ns.UI.ignoredLines[1].entry and ns.UI.ignoredLines[1].entry.name, "Bandit Cloak", "listed as skipped")
end)

scenario("a skip from an earlier visit comes back with the next scan; old ignores keep their names", function()
	world()
	DESniperDB = { ignore = { [1003] = true } } -- as saved before 0.13.0
	local ns = start()
	Mock.auction(1001, 500)
	Mock.auction(1002, 600)
	scan(ns)
	local other
	for _, r in ipairs(ns.S.rows) do
		if r ~= ns.B.row and r.alive then other = r end
	end
	check(rightClick(ns, other), "the second item's menu")
	Mock.menuClick("Skip for now")
	Mock.fire("AUCTION_HOUSE_CLOSED")
	Mock.advance(5)
	open(ns)
	ns.UI.ShowIgnored()
	local lines = ns.UI.ignoredLines
	eq(lines[1].entry and lines[1].entry.kind, "skip", "still skipped after leaving the auction house")
	eq(lines[2].entry.id, 1003, "the old ignore is listed")
	check(lines[2].entry.name ~= "item 1003", "with the item's name: " .. tostring(lines[2].entry.name))
	eq(lines[2].cells.what:GetText(), "Ignored permanently", "no date for it")
	lines[1].undo:Click()
	check(said("is no longer skipped: it comes back with the next scan."), "the list was cleared since: the next scan")
	scan(ns)
	check(ns.S.byKey[other.ks] and ns.S.byKey[other.ks].alive, "and the scan lists it")
end)

scenario("undoing a skip uses what the last scan found", function()
	world()
	local ns = start()
	Mock.auction(1001, 500)
	local a = Mock.auction(1002, 600)
	scan(ns)
	local other
	for _, r in ipairs(ns.S.rows) do
		if r ~= ns.B.row and r.alive then other = r end
	end
	local ks = other.ks
	check(rightClick(ns, other), "the second item's menu")
	Mock.menuClick("Skip for now")
	-- the next scan finds it a little dearer: still skipped, kept at that price
	Mock.removeAuction(a)
	local b = Mock.auction(1002, 610)
	Mock.advance(130)
	scan(ns)
	eq(ns.S.byKey[ks], nil, "still skipped after the scan")
	ns.UI.ShowIgnored()
	eq(ns.UI.ignoredLines[1].cells.what:GetText():match("^Skipped at (.-),"), ns.Money(600), "at the price it was skipped at")
	ns.UI.ignoredLines[1].undo:Click()
	local back = ns.S.byKey[ks]
	eq(back and back.shownPrice, 610, "Undo brings it back at the price the scan found")
	check(back and back.alive, "buyable")
	-- skipped again, then sold to someone else: the next complete scan
	-- does not find it, so Undo has nothing to bring back
	check(rightClick(ns, back), "the menu again")
	Mock.menuClick("Skip for now")
	Mock.removeAuction(b)
	Mock.advance(130)
	scan(ns)
	Mock.printed = {}
	ns.UI.ignoredLines[1].undo:Click()
	eq(ns.S.byKey[ks], nil, "its listing is gone: not brought back")
	check(said("is no longer skipped: it comes back with the next scan."), "the chat says the next scan")
	eq(ns.UI.ignoredLines[1]:IsShown(), false, "the window is empty")
end)

scenario("undoing a skip that no longer passes your limits", function()
	world()
	local ns = start()
	Mock.auction(1001, 500)
	Mock.auction(1002, 600)
	scan(ns)
	local other
	for _, r in ipairs(ns.S.rows) do
		if r ~= ns.B.row and r.alive then other = r end
	end
	local ks = other.ks
	check(rightClick(ns, other), "the menu")
	Mock.menuClick("Skip for now")
	ns.Slash("near on")
	ns.Slash("cap 5s") -- the READY item (5s) passes, the skipped one (6s) no longer
	eq(ns.B.state, "ARMED", "the buyer stays on the READY item")
	ns.UI.ShowIgnored()
	Mock.printed = {}
	ns.UI.ignoredLines[1].undo:Click()
	local back = ns.S.byKey[ks]
	check(back and not back.alive and back.near, "back greyed: worth more than it costs, under your minimum")
	check(said("is no longer skipped, but at its last price it does not pass your limits (it is listed greyed)."), "the chat says so")
	-- skipped again, greyed rows hidden: Undo does not list it
	check(rightClick(ns, back), "the greyed row's menu")
	Mock.menuClick("Skip for now")
	eq(ns.S.byKey[ks], nil, "skipped")
	ns.Slash("near off")
	eq(ns.B.state, "ARMED", "still on the READY item")
	Mock.printed = {}
	ns.UI.ignoredLines[1].undo:Click()
	eq(ns.S.byKey[ks], nil, "over your limits: not listed")
	check(said("is no longer skipped, but at its last price it does not pass your limits."), "the chat says why")
	eq(ns.UI.ignoredLines[1]:IsShown(), false, "nothing left in the window")
end)

scenario("an item ignored before the client knew its name is listed by name", function()
	world()
	Mock.item(1014, { name = "Unseen Gloves", classID = 4, quality = 2, ilvl = 28, equipLoc = "INVTYPE_HAND", cached = false })
	local ns = start()
	ns.Slash("ignore 1014")
	check(said("item 1014 will be ignored from now on."), "chat: the client does not know the name yet")
	eq(ns.db.ignore[1014].name, nil, "no name kept yet")
	check(ns.db.ignore[1014].at, "but the date")
	Mock.advance(1) -- the client loads the item
	ns.UI.ShowIgnored()
	eq(ns.UI.ignoredLines[1].cells.name:GetText(), "Unseen Gloves", "the window shows its name")
	eq(ns.db.ignore[1014].name, "Unseen Gloves", "and keeps it")
	ns.Slash("unignore 1014")
	check(said("Unseen Gloves is no longer ignored: it comes back with the next scan."), "/des unignore by name")
	eq(ns.db.ignore[1014], nil, "not ignored")
	ns.Slash("unignore 1014")
	check(said("Unseen Gloves was not ignored."), "twice: it says so")
end)

scenario("the Salvager column: the profit at an Arcane Salvager next to Profit", function()
	world()
	local ns = start()
	ns.Slash("margin 5")
	Mock.auction(1001, 600)  -- a green: its dust and essence gain at a Salvager
	Mock.auction(1003, 5100) -- a blue: one shard, nothing to gain
	scan(ns)
	check(not ns.db.salvager, "Arcane Salvager not ticked")
	local green, blue
	for _, r in ipairs(ns.S.rows) do
		if r.id == 1001 then green = r elseif r.id == 1003 then blue = r end
	end
	check(green and green.alive and blue and blue.alive, "both buyable")
	eq(green.value, green.plainValue, "buying goes by the plain value")
	check(green.salvValue > green.plainValue, "the green is worth more at a Salvager")
	eq(blue.salvValue, blue.plainValue, "the blue is not")
	check(green.plainValue - 600 < 5700 - 5100 and green.salvValue - 600 > 5700 - 5100,
		"the blue makes more without a Salvager, the green more with one")
	ns.UI.Update()
	local function cells(row)
		for _, rf in ipairs(ns.UI.rowFrames) do
			if rf.row == row and rf:IsShown() then return rf.cells end
		end
	end
	local gc, bc = cells(green), cells(blue)
	eq(gc.salv:GetText(), ns.Money(green.salvValue - 600), "the green's profit at a Salvager")
	eq(gc.profit:GetText(), ns.Money(green.plainValue - 600), "next to its plain profit")
	local r, g, b = gc.salv:GetTextColor()
	check(r < 0.3 and g > 0.8 and b > 0.95, "light blue: the Salvager adds")
	eq(bc.salv:GetText(), bc.profit:GetText(), "the blue makes the same at a Salvager")
	r, g, b = bc.salv:GetTextColor()
	check(math.abs(r - g) < 0.01 and math.abs(g - b) < 0.01 and r < 0.7, "grey: it adds nothing")

	-- the header explains it and sorts by it
	local headers = {}
	for _, w in ipairs(Mock.widgets()) do
		if w.col then headers[w.col] = w end
	end
	check(headers.salv, "a Salvager header")
	headers.salv:GetScript("OnEnter")(headers.salv)
	local tip = {}
	for _, l in ipairs(GameTooltip._lines or {}) do tip[#tip + 1] = l.left or "" end
	check(table.concat(tip, " "):find("nothing to shards", 1, true), "its tooltip says what gains: " .. table.concat(tip, " / "))
	eq(ns.S.rows[1], blue, "by profit: the blue first")
	headers.salv:GetScript("OnClick")(headers.salv)
	eq(ns.db.sort, "salv", "click: by profit at a Salvager")
	eq(ns.S.rows[1], green, "the green first")
	headers.salv:GetScript("OnClick")(headers.salv)
	eq(ns.S.rows[1], blue, "click again: reversed")

	-- hovering a row: the Salvager's sizes and value
	local function has(lines, left, right)
		for _, l in ipairs(lines) do
			if l[1]:find(left, 1, true) and (not right or l[2] == right) then return true end
		end
		return false
	end
	local gl = ns.Breakdown(green)
	check(has(gl, "Soul Dust x1-2 (1-3 at a Salvager)"), "the dust's sizes at a Salvager")
	check(has(gl, "Large Glimmering Shard x1") and not has(gl, "Shard x1 ("), "the shard's unchanged")
	check(has(gl, "At an Arcane Salvager", ns.Money(green.salvValue)), "and the value there")
	check(has(ns.Breakdown(blue), "Arcane Salvager", "no gain: shards come one at a time"), "the blue gains nothing")

	-- ticked, buying goes by it: Profit and Salvager agree
	ns.Slash("salvager on")
	eq(green.value, green.salvValue, "/des salvager on: values at once")
	ns.UI.Update()
	gc = cells(green)
	eq(gc.profit:GetText(), gc.salv:GetText(), "Profit shows the same")
	check(has(ns.Breakdown(green), "Without the Arcane Salvager", ns.Money(green.plainValue)), "the row then shows the value without it")
	ns.Slash("salvager off")
	eq(green.value, green.plainValue, "/des salvager off: plain again at once")
end)

scenario("the Salvager adds the same units to each dust and essence stack of a green, armor and weapons apart", function()
	world()
	local ns = start()
	-- every material at 100, no essence conversion: the value is the expected number of units
	ns.db.convert = false
	for _, id in ipairs(ns.MAT_ORDER) do ns.sdb.mats[id] = { price = 100, t = time(), med = 100 } end
	local function units(q, kind, ilvl, how)
		local _, gross = ns.Value(q, kind, ilvl, how)
		return gross / 100
	end
	local function near(a, b) return math.abs(a - b) < 0.011 end
	local A, W = ns.SALVAGER_DEFAULT.armor, ns.SALVAGER_DEFAULT.weapon
	-- armor 16-20: Strange Dust 2-3 (75%), Greater Magic Essence 1-2 (20%), shard (5%)
	check(near(units(2, "armor", 18, true), 0.75 * 2.5 + 0.20 * 1.5 + 0.05), "plain: " .. units(2, "armor", 18, true))
	check(near(units(2, "armor", 18, "salvager"), 0.75 * (2.5 + A) + 0.20 * (1.5 + A) + 0.05), "each stack the default's units larger")
	-- armor 21-25: Strange Dust 4-6, the same units: a smaller share of a bigger stack
	check(near(units(2, "armor", 23, "salvager") - units(2, "armor", 23, true), 0.75 * A + 0.15 * A), "the same units on 4-6")
	-- weapons by their own figure: Strange Dust 2-3 (20%), Greater Magic Essence 1-2 (75%)
	check(near(units(2, "weapon", 18, "salvager") - units(2, "weapon", 18, true), 0.20 * W + 0.75 * W), "weapons by theirs")
	check(W < A, "which is less than armor's")
	-- the When to sell window counts a held weapon's materials the same way
	ns.db.salvager = true
	local c = ns.Sell.Compare({ { q = 2, kind = "weapon", ilvl = 18, ask = {} } })
	local ess
	for _, m in ipairs(c.mats) do if m.id == G_MAGIC then ess = m end end
	check(ess and math.abs(ess.units - 0.75 * (1.5 + W)) < 1e-9, "a held weapon's essence by weapons' figure: " .. tostring(ess and ess.units))
	ns.db.salvager = false
	-- blues and epics: shards only, unchanged
	eq(units(3, "armor", 33, "salvager"), units(3, "armor", 33, true), "a blue: the same")
	eq(units(4, "armor", 50, "salvager"), units(4, "armor", 50, true), "an epic: the same")
	-- the setting decides what nil means
	check(near(units(2, "armor", 18), units(2, "armor", 18, true)), "unticked: plain")
	ns.db.salvager = true
	check(near(units(2, "armor", 18), units(2, "armor", 18, "salvager")), "ticked: with it")
end)

scenario("the Salvager's bonus: the default until you have 100 greens of a kind there, then your own", function()
	world()
	local ns = start()
	ns.db.convert = false
	for _, id in ipairs(ns.MAT_ORDER) do ns.sdb.mats[id] = { price = 100, t = time(), med = 100 } end
	local function gain(kind) -- units more at a Salvager for item level 28
		local _, plain = ns.Value(2, kind, 28, true)
		local _, salv = ns.Value(2, kind, 28, "salvager")
		return (salv - plain) / 100
	end
	local function near(a, b) return math.abs(a - b) < 1e-6 end
	local function about(a, b) return math.abs(a - b) < 0.011 end -- values are whole copper
	local A, W = ns.SALVAGER_DEFAULT.armor, ns.SALVAGER_DEFAULT.weapon
	-- what is counted, in the checkbox's tooltip and in chat
	DESniperFrame.salv:GetScript("OnEnter")(DESniperFrame.salv)
	local said = false
	for _, l in ipairs(GameTooltip._lines) do
		if l.left == string.format("Counted now: armor +%.2f a stack (the author's: 0 of yours so far, yours from 100), weapons +%.2f a stack (the author's: 0 of yours so far, yours from 100).", A, W) then said = true end
	end
	check(said, "the checkbox says what is counted now and whose it is")
	local x, whose, n = ns.SalvagerExtra("armor")
	eq(x, A, "nothing disenchanted yet: the default for armor")
	eq(whose, "default", "said to be the default")
	eq(n, 0, "none of yours")
	eq((ns.SalvagerExtra("weapon")), W, "and for weapons")
	check(about(gain("armor"), 0.95 * A), "values count the default: " .. gain("armor"))
	local function add(count, kind, out, salv, q)
		for _ = 1, count do
			ns.db.des[#ns.db.des + 1] = { t = time(), id = 1001, q = q or 2, kind = kind, ilvl = 28, out = out, sc = ns.scope, salv = salv }
		end
	end
	-- green armor of item level 28: Soul Dust 1-2 (75%), Greater Astral Essence 1-2 (20%),
	-- 1.425 units a disenchant by the table over 0.95 stacks; 2 Soul Dust every time
	add(99, "armor", { [SOUL] = 2 }, true)
	eq(select(2, ns.SalvagerExtra("armor")), "default", "99 of yours: still the default")
	add(1, "armor", { [SOUL] = 2 }, true)
	x, whose, n = ns.SalvagerExtra("armor")
	eq(whose, "yours", "the hundredth: your own")
	eq(n, 100, "from a hundred")
	check(near(x, (2 - 1.425) / 0.95), "what yours gave: " .. x)
	check(about(gain("armor"), 0.95 * x), "values count yours: " .. gain("armor"))
	eq((ns.SalvagerExtra("weapon")), W, "weapons keep the default until they have their own hundred")
	-- what is not counted: away from a Salvager, blue items
	add(150, "armor", { [SOUL] = 1 }, nil)
	add(150, "armor", { [L_GLIM] = 1 }, true, 3)
	x, _, n = ns.SalvagerExtra("armor")
	eq(n, 100, "only greens at a Salvager count")
	check(near(x, (2 - 1.425) / 0.95), "unchanged")
	-- a kind that came under the table counts nothing more, never less
	add(100, "weapon", { [L_GLIM] = 1 }, true)
	x, whose = ns.SalvagerExtra("weapon")
	eq(whose, "yours", "a hundred weapons: their own")
	eq(x, 0, "shards only: nothing more")
	check(about(gain("weapon"), 0), "so a weapon is worth the same at a Salvager")
	Mock.printed = {}
	ns.Slash("salvager on")
	said = false
	for _, l in ipairs(Mock.printed) do
		if l:find(string.format("Counted now: armor +%.2f a stack (yours, from 100 disenchants), weapons +0.00 a stack (yours, from 100 disenchants).", (2 - 1.425) / 0.95), 1, true) then said = true end
	end
	check(said, "/des salvager on says yours are counted now")
	ns.Slash("salvager off")
	-- the statistics say whose figure each kind goes by
	ns.Stats.Invalidate()
	local text = ns.Stats.SalvagerText(ns.Stats.Compute("all"))
	check(text:find("armor +40% against +40% in 100: your own figure", 1, true), "armor by yours: " .. text)
	check(text:find("weapons -100% against +0% in 100: your own figure", 1, true), "weapons by theirs")
end)

scenario("the Arcane Salvager's buff, Boosted Disenchanting, ticks the box by itself", function()
	local ns = boughtSome()
	for _ = 1, 3 do Mock.give(1001) end
	ns.db.atSalvager = true -- ticked by hand, as before this version
	ns.D.Show()
	check(DESniperDEFrame.salv:GetChecked(), "ticked by hand")
	-- near the Salvager, the buff shows up
	Mock.buffs = { { name = "Boosted Disenchanting", spellId = 1234567, applications = 0, duration = 0, expirationTime = 0, points = { 25 } } }
	Mock.printed = {}
	Mock.fire("UNIT_AURA", "player", { addedAuras = { Mock.buffs[1] } })
	eq(ns.db.atSalvager, false, "the tick by hand is taken back")
	check(said("Found the Arcane Salvager's buff (Boosted Disenchanting)"), "and the chat says why")
	eq(ns.db.salvagerSpell, 1234567, "its spell is kept")
	check(logHas(ns, "salvager buff: Boosted Disenchanting (spell 1234567), 0 stacks, no end, values 25"), "logged with what it holds")
	ns.D.Update()
	check(DESniperDEFrame.salv:GetChecked(), "the box ticks itself")
	check((DESniperDEFrame.salvNote:GetText() or ""):find("Boosted Disenchanting", 1, true), "naming the buff")
	-- a disenchant there is marked
	local it = ns.D.next
	Mock.deResults[it.id] = { [SOUL_ID] = 3 }
	DESniperDisenchantButton:Click()
	Mock.advance(2)
	eq(ns.db.des[#ns.db.des].salv, true, "disenchanted at the Salvager")
	-- an aura that only changes is no reason to look again
	Mock.fire("UNIT_AURA", "player", { updatedAuraInstanceIDs = { 7 } })
	-- walking away: the buff ends
	Mock.buffs = {}
	Mock.fire("UNIT_AURA", "player", { removedAuraInstanceIDs = { 7 } })
	check(logHas(ns, "salvager buff gone"), "logged")
	ns.D.Update()
	check(not DESniperDEFrame.salv:GetChecked(), "the box unticks itself")
	it = ns.D.next
	Mock.deResults[it.id] = { [SOUL_ID] = 2 }
	DESniperDisenchantButton:Click()
	Mock.advance(2)
	eq(ns.db.des[#ns.db.des].salv, nil, "a disenchant away from it is not marked")
	-- in another language: known by its spell
	Mock.buffs = { { name = "Desencantamiento potenciado", spellId = 1234567 } }
	Mock.fire("UNIT_AURA", "player")
	ns.D.Update()
	check(DESniperDEFrame.salv:GetChecked(), "found by its spell id")
	-- a buff whose details the client keeps to itself: passed over, no error
	Mock.buffs = { setmetatable({}, { __index = function() error("secret") end }) }
	Mock.fire("UNIT_AURA", "player")
	ns.D.Update()
	check(not DESniperDEFrame.salv:GetChecked(), "not taken for the Salvager's")
	Mock.buffs = {}
end)

scenario("a warning when Boosted Disenchanting ends, not for a moment's gap or in combat", function()
	local ns = boughtSome()
	for _ = 1, 3 do Mock.give(1001) end
	local function left()
		local n = 0
		for _, it in ipairs(ns.D.Collect()) do if not it.tooLow then n = n + 1 end end
		return n
	end
	local n = left()
	check(n >= 3, "items to disenchant")
	local BD = { name = "Boosted Disenchanting", spellId = 1234567 }
	local function arrive() Mock.buffs = { BD }; Mock.fire("UNIT_AURA", "player", { addedAuras = { BD } }) end
	local function leave() Mock.buffs = {}; Mock.fire("UNIT_AURA", "player", { removedAuraInstanceIDs = { 7 } }) end
	local w = #Mock.warnings
	arrive()
	check(ns.D.AtSalvager(), "at the Salvager")
	-- gone for a moment, as when it is put on again: no warning
	leave()
	check(logHas(ns, "salvager buff gone"), "logged at once")
	Mock.advance(1)
	arrive()
	check(logHas(ns, "(back after "), "back again, logged")
	Mock.advance(5)
	eq(#Mock.warnings, w, "no warning for a moment's gap")
	-- gone for good, with items still to disenchant
	Mock.printed = {}
	local sounds = Mock.sounds
	leave()
	Mock.advance(2)
	eq(#Mock.warnings, w, "it waits a moment")
	Mock.advance(2)
	eq(#Mock.warnings, w + 1, "then warns in the middle of the screen")
	check((Mock.warnings[w + 1] or ""):find("Boosted Disenchanting has ended - " .. n .. " items still to disenchant", 1, true), "with how many are left")
	check(said("Go back to the Salvager before you disenchant the " .. n .. " items left"), "and says what to do in chat")
	eq(Mock.sounds, sounds + 1, "with a sound")
	check(logHas(ns, "salvager warning: " .. n .. " items to disenchant"), "logged")
	check(not ns.D.AtSalvager(), "no longer at the Salvager")
	Mock.advance(10)
	eq(#Mock.warnings, w + 1, "once")
	w = #Mock.warnings
	-- nothing left to disenchant: a line in chat is enough
	for _, it in ipairs(ns.D.Collect()) do ns.db.keep[it.id] = true end
	arrive()
	Mock.printed = {}
	leave()
	Mock.advance(4)
	eq(#Mock.warnings, w, "nothing to disenchant: nothing on the screen")
	check(said("Boosted Disenchanting has ended: disenchants no longer get"), "a line in chat")
	ns.db.keep = {}
	-- /des salvager warn off: nothing at all, and buying is left alone
	local buying = ns.db.salvager
	ns.Slash("salvager warn off")
	eq(ns.db.salvagerWarn, false, "turned off")
	eq(ns.db.salvager, buying, "buying by the Salvager unchanged")
	arrive()
	Mock.printed = {}
	leave()
	Mock.advance(4)
	eq(#Mock.warnings, w, "off: no warning")
	check(not said("Boosted Disenchanting has ended"), "not even in chat")
	ns.Slash("salvager warn")
	eq(ns.db.salvagerWarn, true, "a toggle turns it back on")
	eq(ns.db.salvager, buying, "buying still unchanged")
	-- in combat the client may keep buffs secret: that is not the end
	arrive()
	Mock.combat = true
	Mock.buffs = { setmetatable({}, { __index = function() error("secret") end }) }
	Mock.fire("UNIT_AURA", "player", { isFullUpdate = true })
	Mock.advance(5)
	eq(#Mock.warnings, w, "no warning while it cannot be read")
	check(ns.D.AtSalvager(), "still counted as at the Salvager")
	-- combat ends, and the buff really has gone
	Mock.buffs = {}
	Mock.combat = false
	Mock.fire("PLAYER_REGEN_ENABLED")
	Mock.advance(4)
	eq(#Mock.warnings, w + 1, "the warning comes once combat is over")
	Mock.buffs = {}
end)

io.write(string.format("%d checks passed, %d failed\n", passed, failed))
TEST_FAILED = failed
