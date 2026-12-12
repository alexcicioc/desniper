-- DE Sniper: the list window, its settings strip and the buy button.

local ADDON, ns = ...

local UI = {}
ns.UI = UI

local ROWS, ROW_H = 14, 18
local WIDTH = 746
local TOP = 146 -- where the first row starts
local LOG_LINES, LOG_LINE_H = 5, 14
local LOG_TOP = TOP + ROWS * ROW_H + 20 -- where the purchases panel starts
local LOG_H = 20 + LOG_LINES * LOG_LINE_H + 8
local STRIP_H = 20 -- Accept and Skip, opened under the item being bought

local COLS = {
	{ id = "name",   x = 10,  w = 186, justify = "LEFT",  title = "Item" },
	{ id = "ilvl",   x = 198, w = 30,  justify = "RIGHT", title = "iLvl" },
	{ id = "price",  x = 232, w = 72,  justify = "RIGHT", title = "Price" },
	{ id = "value",  x = 308, w = 72,  justify = "RIGHT", title = "DE value" },
	{ id = "profit", x = 384, w = 66,  justify = "RIGHT", title = "Profit" },
	{ id = "salv",   x = 454, w = 66,  justify = "RIGHT", title = "Salvager",
		tip = "The profit when you disenchant it at an Arcane Salvager. It adds to the dust and essence of green items - each stack can come one larger, counted as disenchants there gave: armor and weapons apart, your own once you have " .. ns.SALVAGER_ENOUGH .. " of a kind, the author's before that - and nothing to shards, so blue and epic items make the same as without it (grey). Light blue: more than without it. With Arcane Salvager ticked, buying goes by this and Profit shows the same." },
	{ id = "pct",    x = 524, w = 40,  justify = "RIGHT", title = "%" },
	{ id = "change", x = 568, w = 60,  justify = "RIGHT", title = "Change",
		tip = "Price against the last one you paid for an item of the same kind (same disenchant results) within the hour. Pale yellow: up under 1%, orange: up 1-5%, red: up 5% or more, green: cheaper." },
	{ id = "status", x = 636, w = 104, justify = "LEFT",  title = "Status" },
}

-- The purchases panel lines up with the list.
local LOG_COLS = {
	{ id = "time",   x = 10,  w = 34,  justify = "LEFT",  title = "" },
	{ id = "item",   x = 48,  w = 180, justify = "LEFT",  title = "" },
	{ id = "paid",   x = 232, w = 72,  justify = "RIGHT", title = "Paid" },
	{ id = "value",  x = 308, w = 72,  justify = "RIGHT", title = "Expected" },
	{ id = "profit", x = 384, w = 66,  justify = "RIGHT", title = "Profit" },
	{ id = "pct",    x = 524, w = 40,  justify = "RIGHT", title = "%" },
	{ id = "change", x = 568, w = 60,  justify = "RIGHT", title = "vs last" },
	{ id = "note",   x = 636, w = 104, justify = "LEFT",  title = "" },
}

local QUALITY_COLOR = { [2] = "ff1eff00", [3] = "ff0070dd", [4] = "ffa335ee" }
local SALV_COLOR = "ff40d0ff"

local frame, rowFrames, headers, offset = nil, {}, {}, 0
local visibleRows, lastAsk = ROWS, nil -- rows shown (one fewer with the strip open); the question last shown
local logLines, logOffset = {}, 0
UI.rowFrames, UI.logLines = rowFrames, logLines -- for the tests

-- "ffRRGGBB" -> r, g, b for SetTextColor.
local function RGB(hex)
	local r, g, b = string.match(hex or "", "^%x%x(%x%x)(%x%x)(%x%x)$")
	if not r then return 1, 1, 1 end
	return tonumber(r, 16) / 255, tonumber(g, 16) / 255, tonumber(b, 16) / 255
end

-- Money with its coin colours, the digits in `hex` (white when nil).
local function SetMoney(fs, copper, hex, suffix)
	fs:SetTextColor(RGB(hex or "ffffffff"))
	fs:SetText(ns.Money(copper) .. (suffix or ""))
end

local function Text(parent, font, justify)
	local fs = parent:CreateFontString(nil, "OVERLAY", font or "GameFontHighlightSmall")
	fs:SetJustifyH(justify or "LEFT")
	if fs.SetWordWrap then fs:SetWordWrap(false) end
	return fs
end

-- What the Status column says, in plain words.
local function StatusLabel(row)
	local st = row.status
	local salv = row.alive and ns.NeedsSalvager(row)
	if st == "ready" then
		local n = ns.Buyable(row)
		local text = (n > 1) and ("ready x" .. n) or "ready"
		if salv then return text .. " Salv.", SALV_COLOR end
		return text, "ff40ff40"
	elseif st == "new" then
		if salv then return "with Salvager", SALV_COLOR end
		return "candidate", "ffd0d0d0"
	elseif st == "jump" then
		return "price jump", "ffff9020"
	elseif st == "check" then
		return "check item", "ffff9020"
	elseif st == "over" then
		local code = ns.WhyNot(row)
		if code == "loss" then return "no profit", "ffff6060" end
		if code == "profit" then return "profit too small", "ff9d9d9d" end
		if code == "cap" then return "over price cap", "ff9d9d9d" end
		return "below margin", "ff9d9d9d"
	end
	return st or "", "ff9d9d9d"
end

local function SimpleTooltip(owner, title, ...)
	if not GameTooltip then return end
	GameTooltip:SetOwner(owner, "ANCHOR_TOP")
	GameTooltip:AddLine(title)
	for i = 1, select("#", ...) do
		GameTooltip:AddLine((select(i, ...)), 0.75, 0.75, 0.75, true)
	end
	GameTooltip:Show()
end

local function HideTooltip()
	if GameTooltip then GameTooltip:Hide() end
end

-- The line at the top: every material price behind the values, and how it
-- was taken.
local function ShowMatsTooltip(self)
	if not GameTooltip then return end
	local rule, rows = ns.MatLines()
	GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
	GameTooltip:AddLine("Material prices")
	GameTooltip:AddLine(rule, 0.75, 0.75, 0.75, true)
	if #rows == 0 then
		GameTooltip:AddLine("None yet: open the auction house.", 1, 0.6, 0.1)
	end
	for i = 1, #rows do
		local r = rows[i]
		local cr, cg, cb = 1, 1, 1
		if r[3] ~= "ffffffff" then cr, cg, cb = 1, 0.56, 0.13 end
		GameTooltip:AddDoubleLine(r[1], r[2], 1, 1, 1, cr, cg, cb)
	end
	GameTooltip:AddLine("/des mats prints them in chat; /des price sets one by hand.", 0.6, 0.6, 0.6, true)
	GameTooltip:Show()
end

local function ShowRowTooltip(self)
	local row = self.row
	if not row or not GameTooltip then return end
	GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
	local shown = false
	if row.link then
		shown = pcall(GameTooltip.SetHyperlink, GameTooltip, row.link)
	end
	if not shown and GameTooltip.SetItemKey then
		shown = pcall(GameTooltip.SetItemKey, GameTooltip, row.key.itemID, row.key.itemLevel or 0, row.key.itemSuffix or 0)
	end
	if not shown then
		pcall(GameTooltip.SetHyperlink, GameTooltip, "item:" .. row.id)
	end
	GameTooltip:AddLine(" ")
	GameTooltip:AddLine("Disenchant, on average:", 0.2, 0.8, 1)
	local lines = ns.Breakdown(row)
	for i = 1, #lines do
		GameTooltip:AddDoubleLine(lines[i][1], lines[i][2], 1, 1, 1, 1, 1, 1)
	end
	local margin = ((row.value or 0) - (row.shownPrice or 0)) / math.max(row.shownPrice or 1, 1) * 100
	local last = ns.LastPaid(row.bkey)
	if last then
		local delta, pct, grade = ns.PriceChange(row)
		local text = (delta and delta ~= 0) and ns.ChangeText(delta, pct, grade) or "the same"
		GameTooltip:AddDoubleLine("Last paid for this kind", ns.Money(last) .. "  (" .. text .. "|cffffffff)|r", 1, 1, 1, 1, 1, 1)
	end
	if ns.NeedsSalvager(row) then
		GameTooltip:AddLine("Passes your limits only because the Arcane Salvager is counted.", 0.25, 0.82, 1, true)
	end
	local _, why = ns.WhyNot(row)
	if why then
		GameTooltip:AddLine("Not bought: " .. why .. ". Change the setting, or click the row and press Accept to buy this one.", 1, 0.6, 0.3, true)
	else
		GameTooltip:AddLine(string.format("Margin %.1f%% at the price shown.", margin), 0.4, 1, 0.4, true)
	end
	if row.missing then
		GameTooltip:AddLine("A material has no price yet and counts as zero.", 1, 0.5, 0.3, true)
	end
	if row.missed and row.missed > 0 then
		GameTooltip:AddLine(row.missed .. " listing(s) were already sold when tried.", 0.7, 0.7, 0.7, true)
	end
	GameTooltip:AddLine(" ")
	GameTooltip:AddLine("Left-click: check this item now and make it the next purchase", 0.6, 0.6, 0.6)
	GameTooltip:AddLine("Right-click: always ignore this item", 0.6, 0.6, 0.6)
	GameTooltip:Show()
end

-- Leave whatever settings box is being typed in (which also applies it).
function UI.ClearFocus()
	if not frame then return end
	for _, box in ipairs({ frame.margin, frame.minProfit, frame.autoSecs }) do
		if box and box:HasFocus() then box:ClearFocus() end
	end
end

-- A line of a menu entry's tooltip.
local function MenuTip(title, text)
	return function(tip)
		tip:SetText(title, 1, 1, 1)
		tip:AddLine(text, 0.75, 0.75, 0.75, true)
	end
end

-- Right-click on a row: skip it for now or ignore it permanently, and the
-- window where either is undone.
function UI.RowMenu(owner, row)
	if not row then return end
	local name = ns.RowName(row)
	if not (MenuUtil and MenuUtil.CreateContextMenu) then
		ns.Print("To skip " .. name .. ": click it, then Skip. To ignore it permanently: /des ignore " .. row.id
			.. ". /des ignored lists both, to undo them.")
		return
	end
	MenuUtil.CreateContextMenu(owner, function(_, root)
		root:CreateTitle(name)
		local skip = root:CreateButton("Skip for now", function()
			ns.SkipRow(row)
			UI.Update()
			UI.UpdateIgnored()
		end)
		if row == ns.B.row and ns.B.state == "BUYING" and skip.SetEnabled then skip:SetEnabled(false) end
		if skip.SetTooltip then
			skip:SetTooltip(MenuTip("Skip for now", "Off the list for an hour, unless a listing cheaper than now turns up. The Ignored button undoes it."))
		end
		local ignore = root:CreateButton("Ignore permanently", function()
			ns.Print(name .. " will be ignored from now on. The Ignored button (or /des ignored) undoes it.")
			ns.IgnoreItem(row.id, name)
			UI.Update()
			UI.UpdateIgnored()
		end)
		if ignore.SetTooltip then
			ignore:SetTooltip(MenuTip("Ignore permanently", "Never listed or bought again, on any visit, until you undo it with the Ignored button."))
		end
		if root.CreateDivider then root:CreateDivider() end
		root:CreateButton("Ignored and skipped items...", function() UI.ShowIgnored() end)
	end)
end

local function OnRowClick(self, button)
	UI.ClearFocus()
	local row = self.row
	if not row then return end
	if button == "RightButton" then
		UI.RowMenu(self, row)
		return
	end
	ns.B.Select(row)
	UI.Update()
end

-- One line of the purchases panel: the item's tooltip and what was paid.
local function ShowLogTooltip(self)
	local e = self.entry
	if not e or not GameTooltip then return end
	GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
	local shown = false
	if type(e.item) == "string" and e.item:find("|H", 1, true) then
		shown = pcall(GameTooltip.SetHyperlink, GameTooltip, e.item)
	end
	if not shown then GameTooltip:AddLine(tostring(e.item)) end
	GameTooltip:AddLine(" ")
	local when = (date and e.t) and date("%d %b %H:%M", e.t) or ""
	GameTooltip:AddDoubleLine("Bought " .. when, ns.Money(e.price), 0.2, 0.8, 1, 1, 1, 1)
	GameTooltip:AddDoubleLine("Expected disenchant value", ns.Money(e.value), 1, 1, 1, 1, 1, 1)
	GameTooltip:AddDoubleLine("Expected profit", ns.Money((e.value or 0) - e.price), 1, 1, 1, 1, 1, 1)
	if e.prev then
		local delta, pct, grade = ns.ChangeGrade(e.price, e.prev)
		local text = (delta and delta ~= 0) and ns.ChangeText(delta, pct, grade, true) or "the same price"
		GameTooltip:AddLine("The purchase of this kind before it cost " .. ns.Money(e.prev) .. ": " .. text .. ".", 0.75, 0.75, 0.75, true)
	end
	-- the material prices of the moment, and today's
	if e.mp and e.q then
		local b = ns.Bracket(e.q, e.kind, e.ilvl)
		if b then
			GameTooltip:AddLine("Material prices then (now):", 0.2, 0.8, 1)
			for i = 1, #b.drops do
				local d = b.drops[i]
				local thenP = e.mp[d.mat]
				if d.chance >= 0.01 and thenP then
					local nowP = ns.MatPrice(d.mat)
					local delta, pct, grade = ns.ChangeGrade(nowP and math.floor(nowP + 0.5), thenP)
					local right = ns.Money(thenP) .. "  (" .. (nowP and ns.Money(nowP) or "?")
					if delta and delta ~= 0 then right = right .. " " .. string.format("%+.0f%%", pct) end
					GameTooltip:AddDoubleLine(ns.MatName(d.mat), right .. ")", 1, 1, 1, 1, 1, 1)
				end
			end
		end
	end
	if e.out then
		local worth = ns.OutValue(e.out)
		GameTooltip:AddLine("Disenchanted into " .. ns.OutText(e.out) .. ".", 0.2, 0.8, 1, true)
		GameTooltip:AddDoubleLine("Worth now / real profit", ns.Money(worth) .. " / " .. ns.Money(worth - e.price), 1, 1, 1, 1, 1, 1)
	end
	if e.salv then
		GameTooltip:AddLine((type(e.salv) == "number") and string.format("Valued with the Arcane Salvager (+%d%%) counted.", e.salv)
			or "Valued as if disenchanted at an Arcane Salvager.", 0.25, 0.82, 1, true)
	end
	if e.accepted then
		GameTooltip:AddLine("Bought by hand over your limits (Accept).", 1, 0.6, 0.3, true)
	end
	GameTooltip:Show()
end

local function OnHeaderClick(self)
	UI.ClearFocus()
	local id = self.col
	if ns.db.sort == id then
		ns.db.sortAsc = not ns.db.sortAsc
	else
		ns.db.sort, ns.db.sortAsc = id, ns.SORT_DEFAULT_ASC[id] or false
	end
	offset = 0
	ns.SortRows()
	UI.Update()
end

local function Build()
	frame = CreateFrame("Frame", "DESniperFrame", UIParent, "BackdropTemplate")
	frame:SetSize(WIDTH, TOP + ROWS * ROW_H + 62 + LOG_H)
	frame:SetFrameStrata("HIGH")
	frame:SetToplevel(true) -- clicking it brings it in front of the other windows
	frame:SetClampedToScreen(true)
	frame:EnableMouse(true)
	frame:SetMovable(true)
	frame:RegisterForDrag("LeftButton")
	frame:SetScript("OnMouseDown", function() UI.ClearFocus() end)
	frame:SetScript("OnDragStart", function(self) self:StartMoving() end)
	frame:SetScript("OnDragStop", function(self)
		self:StopMovingOrSizing()
		local point, _, relPoint, x, y = self:GetPoint(1)
		if point then ns.db.pos = { point, relPoint, x, y } end
	end)
	if frame.SetBackdrop then
		frame:SetBackdrop({
			bgFile = "Interface\\ChatFrame\\ChatFrameBackground",
			edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
			edgeSize = 14,
			insets = { left = 3, right = 3, top = 3, bottom = 3 },
		})
		frame:SetBackdropColor(0.04, 0.04, 0.06, 0.96)
		frame:SetBackdropBorderColor(0.4, 0.4, 0.45, 1)
	end
	frame:Hide()

	local title = Text(frame, "GameFontNormal")
	title:SetPoint("TOPLEFT", 12, -10)
	title:SetText("DE Sniper")

	local close = CreateFrame("Button", nil, frame, "UIPanelCloseButton")
	close:SetPoint("TOPRIGHT", 2, 2)

	frame.limits = Text(frame, "GameFontDisableSmall")
	frame.limits:SetPoint("TOPLEFT", 96, -12)
	frame.limits:SetPoint("RIGHT", frame, "RIGHT", -34, 0)
	-- hovering it lists every material price behind the values
	local lh = CreateFrame("Frame", nil, frame)
	lh:SetPoint("TOPLEFT", 96, -8)
	lh:SetPoint("BOTTOMRIGHT", frame, "TOPRIGHT", -34, -24)
	if lh.SetMouseClickEnabled and lh.SetMouseMotionEnabled then
		lh:SetMouseMotionEnabled(true)
		lh:SetMouseClickEnabled(false) -- the window still drags from here
	else
		lh:EnableMouse(true)
	end
	lh:SetScript("OnEnter", ShowMatsTooltip)
	lh:SetScript("OnLeave", HideTooltip)
	frame.limitsHover = lh

	------------------------------------------------------------------
	-- Buttons
	------------------------------------------------------------------
	local function MakeButton(label, width, x, name)
		local b = CreateFrame("Button", name, frame, "UIPanelButtonTemplate")
		b:SetSize(width, 22)
		b:SetPoint("TOPLEFT", x, -30)
		b:SetText(label)
		return b
	end

	frame.scan = MakeButton("Scan", 70, 10)
	frame.scan:SetScript("OnClick", function()
		UI.ClearFocus()
		ns.StartScan(IsShiftKeyDown and IsShiftKeyDown())
		UI.Update()
	end)
	frame.scan:SetScript("OnEnter", function(self)
		SimpleTooltip(self, "Read the whole auction house now", "Shift-click also re-prices the materials.")
	end)
	frame.scan:SetScript("OnLeave", HideTooltip)

	-- The buy button has a global name so it can be bound to a key or
	-- clicked from a macro:  /click DESniperBuyButton
	local buy = CreateFrame("Button", "DESniperBuyButton", frame, "UIPanelButtonTemplate")
	buy:SetSize(120, 22)
	buy:SetPoint("TOPLEFT", 86, -30)
	buy:SetText("Buy")
	buy:RegisterForClicks("AnyDown", "AnyUp")
	local sawDown = false
	buy:SetScript("OnClick", function(_, _, down)
		UI.ClearFocus()
		-- One purchase per press: act on the way down, or on the way up when
		-- the client only reports the release.
		if down then
			sawDown = true
			ns.B.Press()
		elseif sawDown then
			sawDown = false
		else
			ns.B.Press()
		end
		UI.Update()
	end)
	buy:SetScript("OnEnter", function(self)
		SimpleTooltip(self, "Buy the item shown as READY", "One press buys one item. When nothing is ready it rescans, or tells you why it did nothing.")
	end)
	buy:SetScript("OnLeave", HideTooltip)
	frame.buy = buy

	frame.logToggle = MakeButton("Purchases", 92, 212)
	frame.logToggle:SetScript("OnClick", function()
		UI.ClearFocus()
		ns.db.showLog = not ns.db.showLog
		UI.Layout()
	end)
	frame.logToggle:SetScript("OnEnter", function(self)
		SimpleTooltip(self, "Latest purchases", "Show or hide what you bought, at what price, under the list.", "/des log prints more of it in chat.")
	end)
	frame.logToggle:SetScript("OnLeave", HideTooltip)

	frame.deButton = MakeButton("Disenchant", 84, 310)
	frame.deButton:SetScript("OnClick", function() UI.ClearFocus() if ns.D then ns.D.Toggle() end end)
	frame.deButton:SetScript("OnEnter", function(self)
		SimpleTooltip(self, "Disenchant window", "Disenchant what is in your bags one key press at a time, and record what each disenchant gives.", "/des de")
	end)
	frame.deButton:SetScript("OnLeave", HideTooltip)
	frame.statsButton = MakeButton("Statistics", 80, 400)
	frame.statsButton:SetScript("OnClick", function() UI.ClearFocus() if ns.Stats then ns.Stats.Toggle() end end)
	frame.statsButton:SetScript("OnEnter", function(self)
		SimpleTooltip(self, "Profit statistics", "What you paid against what your disenchants really gave.", "/des stats")
	end)
	frame.statsButton:SetScript("OnLeave", HideTooltip)
	frame.ignoredButton = MakeButton("Ignored", 70, 486)
	frame.ignoredButton:SetScript("OnClick", function() UI.ClearFocus() UI.ToggleIgnored() end)
	frame.ignoredButton:SetScript("OnEnter", function(self)
		SimpleTooltip(self, "Ignored and skipped items", "What you skipped or ignored, each with Undo to bring it back. Right-click a row to skip it or ignore it.", "/des ignored")
	end)
	frame.ignoredButton:SetScript("OnLeave", HideTooltip)

	------------------------------------------------------------------
	-- Settings strip
	------------------------------------------------------------------
	local function MakeEdit(width, numeric, letters, apply, restore)
		local e = CreateFrame("EditBox", nil, frame, "InputBoxTemplate")
		e:SetSize(width, 20)
		e:SetAutoFocus(false)
		if numeric then e:SetNumeric(true) end
		e:SetMaxLetters(letters)
		e:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
		e:SetScript("OnEscapePressed", function(self)
			self.cancelled = true
			self:ClearFocus()
		end)
		e:SetScript("OnEditFocusLost", function(self)
			if self.cancelled then
				self.cancelled = nil
			else
				apply(self:GetText())
			end
			UI.Sync()
			UI.Update()
		end)
		return e
	end

	local l1 = Text(frame, "GameFontNormalSmall")
	l1:SetPoint("TOPLEFT", 12, -63)
	l1:SetText("Min margin")
	frame.margin = MakeEdit(34, true, 4, function(text)
		local n = tonumber(text)
		if n and n >= 0 and n <= 1000 then
			ns.db.minMargin = n
			ns.ApplyLimits()
		end
	end)
	frame.margin:SetPoint("LEFT", l1, "RIGHT", 10, 0)
	frame.margin:SetScript("OnEnter", function(self)
		SimpleTooltip(self, "Minimum profit margin",
			"Expected profit as a percentage of the price, after the AH cut.",
			"10 means an item costing 10s must be worth at least 11s.",
			"Items below it are listed greyed and never bought.",
			"Type a number and press Enter.")
	end)
	frame.margin:SetScript("OnLeave", HideTooltip)
	local p1 = Text(frame, "GameFontNormalSmall")
	p1:SetPoint("LEFT", frame.margin, "RIGHT", 3, 0)
	p1:SetText("%")

	local l2 = Text(frame, "GameFontNormalSmall")
	l2:SetPoint("LEFT", p1, "RIGHT", 16, 0)
	l2:SetText("Min profit")
	frame.minProfit = MakeEdit(62, false, 12, function(text)
		local c = ns.ParseMoney(text)
		if c then
			ns.db.minProfit = c
			ns.ApplyLimits()
		end
	end)
	frame.minProfit:SetPoint("LEFT", l2, "RIGHT", 10, 0)
	frame.minProfit:SetScript("OnEnter", function(self)
		SimpleTooltip(self, "Minimum profit per item", "Write it like 1s, 50c or 1g 20s.")
	end)
	frame.minProfit:SetScript("OnLeave", HideTooltip)

	frame.auto = CreateFrame("CheckButton", nil, frame, "UICheckButtonTemplate")
	frame.auto:SetSize(22, 22)
	frame.auto:SetPoint("LEFT", frame.minProfit, "RIGHT", 14, 0)
	frame.auto:SetScript("OnClick", function(self)
		ns.db.auto = self:GetChecked() and true or false
		ns.Refresh()
		UI.Update()
	end)
	frame.auto:SetScript("OnEnter", function(self)
		SimpleTooltip(self, "Auto refresh",
			"Keeps looking while this window is open.",
			"A quick check (one query) covers what is profitable now, the nearest misses and the items that keep turning up. A full scan runs only when the quick check finds nothing, at most every " .. ns.db.fullSecs .. " s.",
			"It never buys by itself: a sound plays and the item waits as READY.")
	end)
	frame.auto:SetScript("OnLeave", HideTooltip)
	local l3 = Text(frame, "GameFontNormalSmall")
	l3:SetPoint("LEFT", frame.auto, "RIGHT", 2, 0)
	l3:SetText("Auto refresh every")
	frame.autoSecs = MakeEdit(30, true, 4, function(text)
		local n = tonumber(text)
		if n then ns.db.autoSecs = math.max(math.floor(n), 10) end
	end)
	frame.autoSecs:SetPoint("LEFT", l3, "RIGHT", 10, 0)
	local l4 = Text(frame, "GameFontNormalSmall")
	l4:SetPoint("LEFT", frame.autoSecs, "RIGHT", 3, 0)
	l4:SetText("s")

	frame.salv = CreateFrame("CheckButton", nil, frame, "UICheckButtonTemplate")
	frame.salv:SetSize(22, 22)
	frame.salv:SetPoint("LEFT", l4, "RIGHT", 14, 0)
	frame.salv:SetScript("OnClick", function(self)
		UI.ClearFocus()
		ns.db.salvager = self:GetChecked() and true or false
		ns.ApplyLimits()
		UI.Update()
	end)
	local function SalvTip(self)
		SimpleTooltip(self, "Arcane Salvager",
			"Tick it to buy as if you disenchant at an Arcane Salvager: each stack of dust or essence from a green item counts a little larger, by what disenchants there gave: armor and weapons apart, your own once you have " .. ns.SALVAGER_ENOUGH .. " of a kind, the author's before that. Blue and epic items gain nothing: their shards come one at a time.",
			ns.SalvagerNow(),
			"The Salvager column shows that profit either way. While ticked, buying goes by it, and items that pass only because of it say Salv. in blue.")
	end
	frame.salv:SetScript("OnEnter", SalvTip)
	frame.salv:SetScript("OnLeave", HideTooltip)
	local l5 = Text(frame, "GameFontNormalSmall")
	l5:SetPoint("LEFT", frame.salv, "RIGHT", 2, 0)
	l5:SetText("Arcane Salvager")

	------------------------------------------------------------------
	-- Status, notice, list
	------------------------------------------------------------------
	frame.status = Text(frame, "GameFontHighlightSmall")
	frame.status:SetPoint("TOPLEFT", 12, -86)
	frame.status:SetPoint("RIGHT", frame, "RIGHT", -12, 0)
	frame.status:SetHeight(26)
	if frame.status.SetWordWrap then frame.status:SetWordWrap(true) end
	frame.status:SetJustifyV("TOP")

	frame.notice = Text(frame, "GameFontNormalSmall")
	frame.notice:SetPoint("TOPLEFT", 12, -114)
	frame.notice:SetPoint("RIGHT", frame, "RIGHT", -12, 0)

	for i = 1, #COLS do
		local c = COLS[i]
		local h = CreateFrame("Button", nil, frame)
		h:SetSize(c.w, 14)
		h:SetPoint("TOPLEFT", c.x, -(TOP - 16))
		h.col = c.id
		h.title = c.title
		h.text = Text(h, "GameFontNormalSmall", c.justify)
		h.text:SetAllPoints()
		h.text:SetText(c.title)
		h:SetScript("OnClick", OnHeaderClick)
		h:SetScript("OnEnter", function(self)
			SimpleTooltip(self, "Sort by " .. string.lower(c.title == "%" and "margin %" or c.title),
				"Click again to reverse. Buyable items always stay on top, and buying always takes the first one.", c.tip)
		end)
		h:SetScript("OnLeave", HideTooltip)
		headers[i] = h
	end

	for i = 1, ROWS do
		local r = CreateFrame("Button", nil, frame)
		r:SetSize(WIDTH - 12, ROW_H)
		r:SetPoint("TOPLEFT", 6, -TOP - (i - 1) * ROW_H)
		r:RegisterForClicks("LeftButtonUp", "RightButtonUp")

		r.mark = r:CreateTexture(nil, "BACKGROUND")
		r.mark:SetAllPoints()
		r.mark:SetColorTexture(0.2, 0.6, 1, 0.18)
		r.mark:Hide()

		local hl = r:CreateTexture(nil, "HIGHLIGHT")
		hl:SetAllPoints()
		hl:SetColorTexture(1, 1, 1, 0.08)

		r.cells = {}
		for j = 1, #COLS do
			local c = COLS[j]
			local fs = Text(r, "GameFontHighlightSmall", c.justify)
			fs:SetPoint("LEFT", c.x - 6, 0)
			fs:SetWidth(c.w)
			r.cells[c.id] = fs
		end

		r.desOwnTip = true -- shows its own breakdown, not the item tooltip block
		r:SetScript("OnEnter", ShowRowTooltip)
		r:SetScript("OnLeave", HideTooltip)
		r:SetScript("OnClick", OnRowClick)
		rowFrames[i] = r
	end

	-- Accept and Skip open under the item being bought (UI.Update): Skip
	-- while there is one, Accept only when buying stops to ask about it.
	-- Their global names keep macros working: /click DESniperSkipButton
	local strip = CreateFrame("Frame", nil, frame)
	strip:SetSize(WIDTH - 12, STRIP_H)
	strip.bg = strip:CreateTexture(nil, "BACKGROUND")
	strip.bg:SetAllPoints()
	strip.bg:SetColorTexture(0.2, 0.6, 1, 0.08)
	strip:Hide()
	frame.strip = strip

	local function StripButton(label, width, name)
		local b = CreateFrame("Button", name, strip, "UIPanelButtonTemplate")
		b:SetSize(width, STRIP_H - 2)
		b:SetText(label)
		return b
	end
	frame.accept = StripButton("Accept", 70, "DESniperAcceptButton")
	frame.accept:SetPoint("LEFT", strip, "LEFT", 22, 0)
	frame.accept:SetScript("OnClick", function() UI.ClearFocus() ns.Resume() ns.B.Accept() UI.Update() end)
	frame.accept:SetScript("OnEnter", function(self)
		SimpleTooltip(self, "Accept", "Buys it after all: a price jump, an unusually plentiful item, or a row you picked that is below your limits (that one listing only).")
	end)
	frame.accept:SetScript("OnLeave", HideTooltip)

	frame.skip = StripButton("Skip", 56, "DESniperSkipButton")
	frame.skip:SetScript("OnClick", function() UI.ClearFocus() ns.Resume() ns.B.Skip() UI.Update() end)
	frame.skip:SetScript("OnEnter", function(self)
		SimpleTooltip(self, "Skip", "Passes on this item and goes on to the next. It is not offered again at this price.", "Right-click its row to ignore the item for good.")
	end)
	frame.skip:SetScript("OnLeave", HideTooltip)

	frame.stripText = Text(strip, "GameFontDisableSmall")
	frame.stripText:SetPoint("LEFT", frame.skip, "RIGHT", 10, 0)
	frame.stripText:SetPoint("RIGHT", strip, "RIGHT", -8, 0)

	frame.count = Text(frame, "GameFontDisableSmall", "RIGHT")
	frame.count:SetPoint("TOPRIGHT", -12, -TOP - ROWS * ROW_H - 4)

	------------------------------------------------------------------
	-- Latest purchases
	------------------------------------------------------------------
	local panel = CreateFrame("Frame", nil, frame)
	panel:SetPoint("TOPLEFT", 6, -LOG_TOP)
	panel:SetSize(WIDTH - 12, LOG_H - 6)
	panel:EnableMouseWheel(true)
	panel:SetScript("OnMouseWheel", function(_, delta)
		local maxOffset = math.max(#ns.db.log - LOG_LINES, 0)
		logOffset = math.min(math.max(logOffset - delta, 0), maxOffset)
		UI.Update()
	end)
	frame.panel = panel
	local rule = panel:CreateTexture(nil, "BACKGROUND")
	rule:SetPoint("TOPLEFT", 0, 2)
	rule:SetPoint("TOPRIGHT", 0, 2)
	rule:SetHeight(1)
	rule:SetColorTexture(0.4, 0.4, 0.45, 0.8)
	local ptitle = Text(panel, "GameFontNormalSmall")
	ptitle:SetPoint("TOPLEFT", 4, -3)
	ptitle:SetText("Latest purchases")
	for j = 1, #LOG_COLS do
		local c = LOG_COLS[j]
		if c.title ~= "" then
			local fs = Text(panel, "GameFontNormalSmall", c.justify)
			fs:SetPoint("TOPLEFT", c.x - 6, -3)
			fs:SetWidth(c.w)
			fs:SetText(c.title)
		end
	end
	frame.logCount = Text(panel, "GameFontDisableSmall", "RIGHT")
	frame.logCount:SetPoint("TOPRIGHT", -6, -3)
	for i = 1, LOG_LINES do
		local l = CreateFrame("Button", nil, panel)
		l:SetSize(WIDTH - 12, LOG_LINE_H)
		l:SetPoint("TOPLEFT", 0, -18 - (i - 1) * LOG_LINE_H)
		local hl = l:CreateTexture(nil, "HIGHLIGHT")
		hl:SetAllPoints()
		hl:SetColorTexture(1, 1, 1, 0.06)
		l.cells = {}
		for j = 1, #LOG_COLS do
			local c = LOG_COLS[j]
			local fs = Text(l, "GameFontHighlightSmall", c.justify)
			fs:SetPoint("LEFT", c.x - 6, 0)
			fs:SetWidth(c.w)
			l.cells[c.id] = fs
		end
		l.desOwnTip = true
		l:SetScript("OnEnter", ShowLogTooltip)
		l:SetScript("OnLeave", HideTooltip)
		logLines[i] = l
	end
	frame.logEmpty = Text(panel, "GameFontDisableSmall")
	frame.logEmpty:SetPoint("TOPLEFT", 4, -20)
	frame.logEmpty:SetText("Nothing bought yet. Each purchase shows here with its price and how it compares with the one before.")

	frame.session = Text(frame, "GameFontHighlightSmall")
	frame.session:SetPoint("BOTTOMLEFT", 12, 26)

	frame.hint = Text(frame, "GameFontDisableSmall")
	frame.hint:SetPoint("BOTTOMLEFT", 12, 10)
	frame.hint:SetPoint("RIGHT", frame, "RIGHT", -12, 0)

	frame:EnableMouseWheel(true)
	frame:SetScript("OnMouseWheel", function(_, delta)
		local maxOffset = math.max(#ns.RowsShown() - visibleRows, 0)
		offset = math.min(math.max(offset - delta * 3, 0), maxOffset)
		UI.Update()
	end)
	frame:SetScript("OnShow", function()
		sawDown = false
		UI.ApplyBinding()
		UI.Sync()
		ns.OnWindowShown()
		UI.Update()
	end)
	frame:SetScript("OnHide", function()
		sawDown = false
		UI.ApplyBinding()
		ns.OnWindowHidden() -- closing the window stops all queries at once
	end)
end

-- The window is taller while the purchases panel is shown.
function UI.Layout()
	if not frame then return end
	local show = ns.db.showLog ~= false
	frame:SetHeight(TOP + ROWS * ROW_H + 62 + (show and LOG_H or 0))
	if show then frame.panel:Show() else frame.panel:Hide() end
	UI.Update()
end

local function Place()
	frame:ClearAllPoints()
	local pos = ns.db.pos
	if pos then
		frame:SetPoint(pos[1], UIParent, pos[2], pos[3], pos[4])
	elseif AuctionHouseFrame then
		frame:SetPoint("TOPLEFT", AuctionHouseFrame, "TOPRIGHT", 6, 0)
	else
		frame:SetPoint("CENTER", UIParent, "CENTER", 300, 0)
	end
end

function UI.Show()
	if not frame then Build() end
	Place()
	frame:Show()
	frame:Raise()
	UI.Sync()
	UI.Layout()
end

function UI.Hide()
	if frame then frame:Hide() end
end

function UI.Toggle()
	if frame and frame:IsShown() then UI.Hide() else UI.Show() end
end

function UI.IsShown()
	return frame ~= nil and frame:IsShown() and true or false
end

-- Put the saved settings into the boxes (not into one being typed in).
function UI.Sync()
	if not frame then return end
	local db = ns.db
	if not frame.margin:HasFocus() then frame.margin:SetText(tostring(db.minMargin)) end
	if not frame.minProfit:HasFocus() then frame.minProfit:SetText(ns.PlainMoney(db.minProfit)) end
	if not frame.autoSecs:HasFocus() then frame.autoSecs:SetText(tostring(db.autoSecs)) end
	frame.auto:SetChecked(db.auto and true or false)
	frame.salv:SetChecked(db.salvager and true or false)
end

-- The buy key only exists while the window is open at the auction house.
function UI.ApplyBinding()
	if not frame then return end
	if InCombatLockdown and InCombatLockdown() then return end
	if ClearOverrideBindings then ClearOverrideBindings(frame) end
	local key = ns.db and ns.db.key
	if key and ns.ahOpen and frame:IsShown() and SetOverrideBindingClick then
		SetOverrideBindingClick(frame, true, key, "DESniperBuyButton", "LeftButton")
	end
end

function UI.OnAuctionHouse(open)
	if open then
		if ns.db.autoOpen then
			-- The auction frame may not exist until Blizzard's own handler has run.
			if C_Timer and C_Timer.After then
				C_Timer.After(0, UI.Show)
			else
				UI.Show()
			end
		end
	else
		UI.Hide()
	end
end

local function SetEnabled(button, enabled)
	if enabled then button:Enable() else button:Disable() end
end

function UI.Update()
	if not frame or not frame:IsShown() then return end
	local S, B, db = ns.S, ns.B, ns.db
	local rows = ns.RowsShown()
	if S.needSort then ns.SortRows(rows) end

	-- Accept and Skip open under the item being bought: Skip while there is
	-- one, Accept only when buying stops to ask about it.
	local askText, asking = ns.AskText()
	local current = B.row ~= nil and (asking or B.state == "ARMED" or B.state == "BUYING" or B.state == "SEARCHING")
	local at -- where that item is in the list
	if current then
		for i = 1, #rows do
			if rows[i] == B.row then
				at = i
				break
			end
		end
	end
	visibleRows = at and (ROWS - 1) or ROWS
	local maxOffset = math.max(#rows - visibleRows, 0)
	if offset > maxOffset then offset = maxOffset end
	-- a question is brought into view once, when it is asked
	local askSig = asking and (tostring(B.row) .. B.state .. tostring(B.listing and B.listing.id)) or nil
	if at and asking and askSig ~= lastAsk and (at <= offset or at > offset + visibleRows) then
		offset = math.min(at - 1, maxOffset)
	end
	lastAsk = askSig
	local stripAt = at and (at - offset)
	if stripAt and (stripAt < 1 or stripAt > visibleRows) then
		-- scrolled out of sight: no strip, a full list
		stripAt = nil
		visibleRows = ROWS
		maxOffset = math.max(#rows - visibleRows, 0)
		if offset > maxOffset then offset = maxOffset end
	end
	UI.stripAt, UI.visibleRows = stripAt, visibleRows -- for the tests

	for i = 1, ROWS do
		local rf = rowFrames[i]
		local row = (i <= visibleRows) and rows[i + offset] or nil
		rf:ClearAllPoints()
		rf:SetPoint("TOPLEFT", 6, -TOP - (i - 1) * ROW_H - ((stripAt and i > stripAt) and STRIP_H or 0))
		rf.row = row
		if row then
			local color = QUALITY_COLOR[row.quality] or "ffffffff"
			rf.cells.name:SetText("|c" .. color .. ns.RowName(row) .. "|r")
			rf.cells.ilvl:SetText(tostring(row.ilvl or ""))
			-- the price turns yellow, orange or red as it climbs over the last one paid
			local delta, pct, grade = ns.PriceChange(row)
			SetMoney(rf.cells.price, row.shownPrice, grade and ns.GRADE_COLOR[grade])
			local boosted = row.plainValue and row.plainValue < (row.value or 0)
			SetMoney(rf.cells.value, row.value, boosted and SALV_COLOR, row.missing and "?" or "")
			local profit = (row.value or 0) - (row.shownPrice or 0)
			local margin = profit / math.max(row.shownPrice or 1, 1) * 100
			local tint = (profit < 0) and "ffff6060" or (row.alive and "ff40ff40" or "ffb0b0b0")
			SetMoney(rf.cells.profit, profit, tint)
			-- light blue where the Salvager adds, grey where it adds nothing
			local salvProfit = (row.salvValue or row.value or 0) - (row.shownPrice or 0)
			local gains = (row.salvValue or 0) > (row.plainValue or row.value or 0)
			SetMoney(rf.cells.salv, salvProfit, (not gains) and "ff909090" or (salvProfit < 0 and "ffff6060") or SALV_COLOR)
			rf.cells.pct:SetText("|c" .. tint .. string.format("%.0f%%", margin) .. "|r")
			rf.cells.change:SetText(ns.ChangeText(delta, pct, grade))
			local label, statusColor = StatusLabel(row)
			rf.cells.status:SetText("|c" .. statusColor .. label .. "|r")
			rf:SetAlpha(row.alive and 1 or 0.6)
			if B.row == row then
				-- the item up for purchase: blue, or warm when its price went up
				if grade == "up3" then
					rf.mark:SetColorTexture(1, 0.25, 0.25, 0.22)
				elseif grade == "up2" then
					rf.mark:SetColorTexture(1, 0.56, 0.12, 0.2)
				else
					rf.mark:SetColorTexture(0.2, 0.6, 1, 0.18)
				end
				rf.mark:Show()
			else
				rf.mark:Hide()
			end
			rf:Show()
		else
			rf:Hide()
		end
	end

	-- header arrows
	local sortKey = (db.sort == "roi") and "pct" or db.sort
	for i = 1, #headers do
		local h = headers[i]
		if h.col == sortKey then
			h.text:SetText(h.title .. (db.sortAsc and " ^" or " v"))
		else
			h.text:SetText(h.title)
		end
	end

	-- latest purchases, newest first
	if frame.panel:IsShown() then
		local log = db.log
		local maxOffset = math.max(#log - LOG_LINES, 0)
		if logOffset > maxOffset then logOffset = maxOffset end
		for i = 1, LOG_LINES do
			local l = logLines[i]
			local e = log[#log - logOffset - i + 1]
			l.entry = e
			if e then
				local c = l.cells
				c.time:SetText((date and e.t) and date("%H:%M", e.t) or "")
				c.item:SetText(tostring(e.item))
				local delta, pct, grade = ns.ChangeGrade(e.price, e.prev)
				SetMoney(c.paid, e.price, grade and ns.GRADE_COLOR[grade])
				SetMoney(c.value, e.value, e.salv and SALV_COLOR)
				local profit = (e.value or 0) - e.price
				local tint = (profit < 0) and "ffff6060" or "ff40ff40"
				SetMoney(c.profit, profit, tint)
				c.pct:SetText("|c" .. tint .. string.format("%.0f%%", profit / math.max(e.price, 1) * 100) .. "|r")
				c.change:SetText(ns.ChangeText(delta, pct, grade))
				local notes = {}
				if e.accepted then notes[#notes + 1] = "|cffff9020by hand|r" end
				if e.salv then
					notes[#notes + 1] = "|c" .. SALV_COLOR .. "Salv." .. ((type(e.salv) == "number") and (" +" .. e.salv .. "%") or "") .. "|r"
				end
				if e.out then
					local real = ns.OutValue(e.out) - e.price
					notes[#notes + 1] = "|c" .. ((real < 0) and "ffff6060" or "ff40ff40") .. "DE'd " .. ((real < 0) and "-" or "+") .. ns.PlainMoney(real) .. "|r"
				end
				c.note:SetText(table.concat(notes, " "))
				l:Show()
			else
				l:Hide()
			end
		end
		if #log == 0 then frame.logEmpty:Show() else frame.logEmpty:Hide() end
		frame.logCount:SetText(#log > LOG_LINES and string.format("%d-%d of %d", logOffset + 1, math.min(logOffset + LOG_LINES, #log), #log) or "")
	end

	frame.status:SetText(ns.StatusText())
	local notice = ns.NoticeText()
	frame.notice:SetText(notice and ("|cffffd200" .. notice .. "|r") or "")
	frame.limits:SetText(ns.LimitsText())
	frame.session:SetText(ns.SessionText())
	frame.count:SetText(#rows > 0 and (math.min(offset + 1, #rows) .. "-" .. math.min(offset + visibleRows, #rows) .. " of " .. #rows) or "")

	local key = db.key
	frame.buy:SetText(key and ("Buy  [" .. key .. "]") or "Buy")
	-- at the auction house: how current the list can be here (/des timing)
	local timing = ns.ahOpen and ns.TimingText()
	if timing then
		frame.hint:SetText(timing)
	else
		frame.hint:SetText(key and "One press buys one item. Click a column to sort. /des help for more settings."
			or "Tip: /des key F binds the Buy button to a key. Click a column to sort. /des help for more.")
	end
	frame.auto:SetChecked(db.auto and true or false)
	frame.salv:SetChecked(db.salvager and true or false)

	-- The buy button stays enabled so every key-down gets its key-up; a press
	-- that cannot buy right now says why.
	SetEnabled(frame.accept, asking)
	SetEnabled(frame.skip, B.row ~= nil and B.state ~= "BUYING")
	SetEnabled(frame.scan, ns.ahOpen and B.state ~= "BUYING")
	local strip = frame.strip
	if stripAt then
		strip:ClearAllPoints()
		strip:SetPoint("TOPLEFT", frame, "TOPLEFT", 6, -TOP - stripAt * ROW_H)
		frame.skip:ClearAllPoints()
		if asking then
			frame.accept:Show()
			frame.skip:SetPoint("LEFT", frame.accept, "RIGHT", 6, 0)
			frame.stripText:SetText("|cffff9020" .. askText .. "|r")
			strip.bg:SetColorTexture(1, 0.56, 0.12, 0.12)
		else
			frame.accept:Hide()
			frame.skip:SetPoint("LEFT", strip, "LEFT", 22, 0)
			frame.stripText:SetText(askText)
			strip.bg:SetColorTexture(0.2, 0.6, 1, 0.08)
		end
		strip:Show()
	else
		strip:Hide()
	end
end

----------------------------------------------------------------------
-- Ignored and skipped items, each with Undo
----------------------------------------------------------------------

local Kit = ns.Kit
local IG_W, IG_ROWS, IG_ROW_H, IG_TOP = 520, 12, 20, 50
local ig, igLines, igOffset = nil, {}, 0

local function IgnoredRows()
	local out = {}
	for _, e in ipairs(ns.SkippedList()) do
		out[#out + 1] = { kind = "skip", ks = e.ks, id = e.id, name = e.name, price = e.price,
			what = string.format("Skipped at %s, %d min left", ns.Money(e.price), math.max(1, math.ceil(e.left / 60))) }
	end
	for _, e in ipairs(ns.IgnoredList()) do
		out[#out + 1] = { kind = "ignore", id = e.id, name = e.name,
			what = e.at and ("Ignored permanently, since " .. date("%d %b", e.at)) or "Ignored permanently" }
	end
	return out
end

local function ShowIgnoredTip(self)
	local e = self.entry
	if not e then return end
	GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
	if not (e.id and pcall(GameTooltip.SetHyperlink, GameTooltip, "item:" .. e.id)) then
		GameTooltip:SetText(e.name, 1, 1, 1)
	end
	GameTooltip:AddLine(" ")
	if e.kind == "skip" then
		GameTooltip:AddLine("Skipped: back on the list after an hour, or sooner if a listing cheaper than "
			.. ns.Money(e.price) .. " turns up. Undo brings it back now.", 1, 0.82, 0, true)
	else
		GameTooltip:AddLine("Ignored permanently: never listed or bought until you press Undo.", 1, 0.82, 0, true)
	end
	GameTooltip:Show()
end

-- Undo a skip or an ignore, and say what happens to the item now.
function UI.Undo(e)
	if not e then return end
	if e.kind == "skip" then
		local row = ns.Unskip(e.ks)
		if row and row.alive then
			ns.Print(e.name .. " is no longer skipped: it is back on the list.")
		elseif row then
			ns.Print(e.name .. " is no longer skipped, but at its last price it does not pass your limits"
				.. (row.near and " (it is listed greyed)." or "."))
		else
			ns.Print(e.name .. " is no longer skipped: it comes back with the next scan.")
		end
	elseif ns.Unignore(e.id) then
		ns.Print(e.name .. " is no longer ignored: it comes back with the next scan.")
	end
	UI.Update()
	UI.UpdateIgnored()
end

local function BuildIgnored()
	local f = Kit.Window("DESniperIgnoredFrame", IG_W, IG_TOP + 14 + IG_ROWS * IG_ROW_H + 34,
		"Ignored and skipped items", "ignoredPos")
	f.intro = Kit.Text(f, "GameFontDisableSmall")
	f.intro:SetPoint("TOPLEFT", 12, -30)
	f.intro:SetWidth(IG_W - 24)
	f.intro:SetText("Right-click an item in the sniper list to skip or ignore it. Undo brings it back.")
	local _, lines = Kit.Table(f, {
		{ id = "name", x = 12, w = 200, title = "Item" },
		{ id = "what", x = 216, w = 230, title = "" },
	}, IG_TOP, IG_ROWS, IG_ROW_H, IG_W - 12)
	for _, l in ipairs(lines) do
		local b = Kit.Button(l, "Undo", 56, IG_W - 74, -1)
		b:SetHeight(18)
		b:SetScript("OnClick", function() UI.Undo(l.entry) end)
		l.undo = b
		l:SetScript("OnEnter", ShowIgnoredTip)
		l:SetScript("OnLeave", HideTooltip)
	end
	igLines = lines
	UI.ignoredLines = lines -- for the tests
	f.empty = Kit.Text(f, "GameFontDisableSmall")
	f.empty:SetPoint("TOPLEFT", 12, -(IG_TOP + 20))
	f.empty:SetText("Nothing is skipped or ignored.")
	f.foot = Kit.Text(f, "GameFontDisableSmall")
	f.foot:SetPoint("BOTTOMLEFT", 12, 12)
	f:EnableMouseWheel(true)
	f:SetScript("OnMouseWheel", function(_, delta)
		igOffset = igOffset - delta
		UI.UpdateIgnored()
	end)
	local since = 0
	f:SetScript("OnUpdate", function(_, elapsed)
		since = since + (elapsed or 0)
		if since < 2 then return end
		since = 0
		UI.UpdateIgnored()
	end)
	return f
end

function UI.UpdateIgnored()
	if not (ig and ig:IsShown()) then return end
	local list = IgnoredRows()
	igOffset = math.max(0, math.min(igOffset, #list - IG_ROWS))
	local skips = 0
	for _, e in ipairs(list) do
		if e.kind == "skip" then skips = skips + 1 end
	end
	for i, l in ipairs(igLines) do
		local e = list[igOffset + i]
		l.entry = e
		if e then
			l.cells.name:SetText(e.name)
			l.cells.what:SetText(e.what)
			if e.kind == "skip" then
				l.cells.what:SetTextColor(0.6, 0.8, 1)
			else
				l.cells.what:SetTextColor(1, 0.6, 0.3)
			end
			l:Show()
		else
			l:Hide()
		end
	end
	if #list == 0 then ig.empty:Show() else ig.empty:Hide() end
	ig.foot:SetText(string.format("%d skipped, %d ignored%s", skips, #list - skips,
		(#list > IG_ROWS) and " - scroll for more" or ""))
end

function UI.ShowIgnored()
	if not ig then ig = BuildIgnored() end
	igOffset = 0
	ig:Place(0, 60)
	ig:Show()
	UI.UpdateIgnored()
end

function UI.HideIgnored()
	if ig then ig:Hide() end
end

function UI.ToggleIgnored()
	if ig and ig:IsShown() then UI.HideIgnored() else UI.ShowIgnored() end
end

function UI.IgnoredShown()
	return ig ~= nil and ig:IsShown() and true or false
end
