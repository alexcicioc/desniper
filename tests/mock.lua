-- A small stand-in for the parts of the WoW client the addon touches:
-- frames, events, timers, item info and an auction house with a throttle.

local Mock = {}

local clock = 1000
local timers = {}
local frames = {}
Mock.printed = {}

function GetTime() return clock end
function time() return 1700000000 + math.floor(clock) end
date = os.date
function print(...)
	local parts = {}
	for i = 1, select("#", ...) do parts[#parts + 1] = tostring(select(i, ...)) end
	Mock.printed[#Mock.printed + 1] = table.concat(parts, " ")
end

local function after(delay, fn)
	timers[#timers + 1] = { at = clock + delay, fn = fn, seq = #timers }
end
C_Timer = { After = function(d, fn) after(d, fn) end }

----------------------------------------------------------------------
-- Widgets
----------------------------------------------------------------------

local KNOWN_EVENTS = {
	ADDON_LOADED = true, AUCTION_HOUSE_SHOW = true, AUCTION_HOUSE_CLOSED = true,
	AUCTION_HOUSE_BROWSE_RESULTS_UPDATED = true, AUCTION_HOUSE_BROWSE_RESULTS_ADDED = true,
	AUCTION_HOUSE_BROWSE_FAILURE = true, ITEM_SEARCH_RESULTS_UPDATED = true,
	COMMODITY_SEARCH_RESULTS_UPDATED = true, AUCTION_HOUSE_THROTTLED_SYSTEM_READY = true,
	AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED = true, AUCTION_HOUSE_PURCHASE_COMPLETED = true,
	AUCTION_HOUSE_SHOW_ERROR = true, GET_ITEM_INFO_RECEIVED = true, ITEM_DATA_LOAD_RESULT = true, ITEM_KEY_ITEM_INFO_RECEIVED = true,
	UNIT_SPELLCAST_SENT = true, UNIT_SPELLCAST_START = true, UNIT_SPELLCAST_SUCCEEDED = true,
	UNIT_SPELLCAST_FAILED = true, UNIT_SPELLCAST_INTERRUPTED = true, ITEM_LOCK_CHANGED = true,
	LOOT_READY = true, LOOT_OPENED = true, CHAT_MSG_LOOT = true, BAG_UPDATE_DELAYED = true,
	PLAYER_REGEN_ENABLED = true, SKILL_LINES_CHANGED = true, UNIT_AURA = true,
	AUCTION_HOUSE_THROTTLED_MESSAGE_QUEUED = true, AUCTION_HOUSE_THROTTLED_MESSAGE_SENT = true,
	AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED = true,
	ADDON_ACTION_BLOCKED = true, ADDON_ACTION_FORBIDDEN = true,
}

-- hooksecurefunc: the hook runs after the original. Mock.reset undoes them.
local hooked = {}
function hooksecurefunc(t, name, fn)
	if type(t) ~= "table" then t, name, fn = _G, t, name end
	local orig = t[name]
	hooked[#hooked + 1] = { t = t, name = name, orig = orig }
	t[name] = function(...)
		local r = { orig(...) }
		fn(...)
		return unpack(r)
	end
end
function Mock.unhook()
	for i = #hooked, 1, -1 do
		hooked[i].t[hooked[i].name] = hooked[i].orig
	end
	hooked = {}
end

local Methods = {}
local WidgetMT = {}
WidgetMT.__index = function(_, k)
	local m = Methods[k]
	if m then return m end
	if type(k) == "string" and k:match("^%u") then return function() end end
	return nil
end

local function NewWidget(kind, name)
	local w = setmetatable({ _kind = kind, _scripts = {}, _events = {}, _shown = true, _enabled = true, _name = name }, WidgetMT)
	frames[#frames + 1] = w
	return w
end
Mock.NewWidget = NewWidget

function Methods.SetScript(self, name, fn) self._scripts[name] = fn end
function Methods.GetScript(self, name) return self._scripts[name] end
function Methods.RegisterEvent(self, event)
	if not KNOWN_EVENTS[event] then error("unknown event " .. tostring(event)) end
	self._events[event] = true
end
function Methods.Show(self)
	if not self._shown then
		self._shown = true
		if self._scripts.OnShow then self._scripts.OnShow(self) end
	end
end
function Methods.Hide(self)
	if self._shown then
		self._shown = false
		if self._scripts.OnHide then self._scripts.OnHide(self) end
	end
end
function Methods.IsShown(self) return self._shown end
-- shown, and its parents too (the mock knows a parent only when told one)
function Methods.IsVisible(self)
	if not self._shown then return false end
	return self._parent == nil or self._parent:IsVisible()
end
function Methods.Enable(self) self._enabled = true end
function Methods.Disable(self) self._enabled = false end
function Methods.IsEnabled(self) return self._enabled end
function Methods.SetText(self, t) self._text = t end
function Methods.SetTextColor(self, r, g, b) self._color = { r, g, b } end
function Methods.GetTextColor(self) local c = self._color or { 1, 1, 1 } return c[1], c[2], c[3] end
function Methods.GetText(self) return self._text end
function Methods.CreateFontString(self) return NewWidget("FontString") end
function Methods.CreateTexture(self) return NewWidget("Texture") end
function Methods.GetPoint(self) return "CENTER", nil, "CENTER", 0, 0 end
-- where a widget was put: its anchors, as given ({ point, relativeTo, relativePoint, x, y })
function Methods.SetPoint(self, ...)
	self._points = self._points or {}
	self._points[#self._points + 1] = { ... }
end
function Methods.ClearAllPoints(self) self._points = {} end
function Methods.SetFrameLevel(self, level) self._level = level end
function Methods.GetFrameLevel(self) return self._level or 1 end
function Methods.SetChecked(self, v) self._checked = v and true or false end
function Methods.GetChecked(self) return self._checked end
function Methods.HasFocus(self) return false end
function Methods.HookScript(self, name, fn)
	local old = self._scripts[name]
	self._scripts[name] = function(...)
		if old then old(...) end
		fn(...)
	end
end
function Methods.SetAttribute(self, k, v)
	self._attr = self._attr or {}
	self._attr[k] = v
end
function Methods.GetAttribute(self, k) return self._attr and self._attr[k] end
function Methods.Click(self, button, down)
	if not self._enabled then return end
	if self._secure then
		-- what SecureActionButtonTemplate does: the action, then the item target
		if self._scripts.PreClick then self._scripts.PreClick(self, button or "LeftButton", down) end
		Mock.secureAction(self)
		if self._scripts.PostClick then self._scripts.PostClick(self, button or "LeftButton", down) end
		return
	end
	if self._scripts.OnClick then
		self._scripts.OnClick(self, button or "LeftButton", down)
	end
end

function CreateFrame(kind, name, parent, template)
	local w = NewWidget(kind, name)
	w._parent = parent
	if type(template) == "string" and template:find("SecureActionButtonTemplate", 1, true) then w._secure = true end
	if name then _G[name] = w end
	return w
end

UIParent = NewWidget("Frame", "UIParent")
Minimap = NewWidget("Frame", "Minimap")
function Minimap.GetCenter() return 500, 400 end
Mock.cursor = { 500, 400 }
function GetCursorPosition() return Mock.cursor[1], Mock.cursor[2] end
GameTooltip = NewWidget("GameTooltip", "GameTooltip")
SlashCmdList = {}
Mock.bindings = {}
local bindingOwner = {}
function SetOverrideBindingClick(owner, priority, key, button)
	Mock.bindings[key] = button
	bindingOwner[key] = owner
end
function ClearOverrideBindings(owner)
	for key, o in pairs(bindingOwner) do
		if o == owner then
			Mock.bindings[key] = nil
			bindingOwner[key] = nil
		end
	end
end
Mock.combat = false
function InCombatLockdown() return Mock.combat end
LOOT_ITEM_SELF = "You receive loot: %s."
LOOT_ITEM_SELF_MULTIPLE = "You receive loot: %sx%d."
Mock.sounds = 0
function PlaySound(id) Mock.sounds = Mock.sounds + 1 end
SOUNDKIT = { READY_CHECK = 8960, RAID_WARNING = 8959 }
Mock.warnings = {} -- what went to the middle of the screen
RaidWarningUtil = { AddMessage = function(text) Mock.warnings[#Mock.warnings + 1] = text end }
function IsShiftKeyDown() return false end
function GetRealmName() return "TestRealm" end
function GetBuildInfo() return "1.60.1", "71346", "Nov 20 2026", 16001 end
function UnitFactionGroup() return "Alliance" end

local function fire(event, ...)
	for i = 1, #frames do
		local f = frames[i]
		if f._events[event] and f._scripts.OnEvent then f._scripts.OnEvent(f, event, ...) end
	end
end
Mock.fire = fire

function Mock.widgets() return frames end

-- Moves the clock on without running anything in between (hours or days,
-- for prices by the hour); timers that fall due run on the next advance.
function Mock.jump(seconds)
	clock = clock + seconds
end

function Mock.advance(seconds)
	local steps = math.floor(seconds / 0.05 + 0.5)
	for _ = 1, steps do
		clock = clock + 0.05
		-- run due timers in scheduling order
		local due = {}
		local rest = {}
		for i = 1, #timers do
			if timers[i].at <= clock + 1e-9 then due[#due + 1] = timers[i] else rest[#rest + 1] = timers[i] end
		end
		timers = rest
		for i = 1, #due do due[i].fn() end
		for i = 1, #frames do
			local f = frames[i]
			if f._scripts.OnUpdate then f._scripts.OnUpdate(f, 0.05) end
		end
	end
end

----------------------------------------------------------------------
-- Enums
----------------------------------------------------------------------

Enum = {
	AuctionHouseSortOrder = { Price = 0, Name = 1, Level = 2, Bid = 3, Buyout = 4, TimeRemaining = 5 },
	AuctionHouseFilter = { UncommonQuality = 8, RareQuality = 9, EpicQuality = 10 },
	AuctionHouseError = { NotEnoughMoney = 0, ItemNotFound = 4, IsBusy = 7, Unavailable = 8, DatabaseError = 10 },
	TooltipDataType = { Item = 0, Spell = 1, Unit = 2 },
}
local FILTER_QUALITY = { [8] = 2, [9] = 3, [10] = 4 }

----------------------------------------------------------------------
-- Items
----------------------------------------------------------------------

local Items = {}
Mock.Items = Items

function Mock.item(id, def)
	def.cached = (def.cached ~= false)
	Items[id] = def
end

C_Item = {}
function C_Item.GetItemInfoInstant(id)
	local it = Items[id]
	if not it then return end
	return id, "type", "subtype", it.equipLoc or "INVTYPE_CHEST", 134400, it.classID, 0
end
local function LinkOf(id)
	local it = Items[id]
	local color = ({ [2] = "ff1eff00", [3] = "ff0070dd", [4] = "ffa335ee" })[it and it.quality or 2] or "ffffffff"
	return "|c" .. color .. "|Hitem:" .. id .. "::::::::|h[" .. ((it and it.name) or ("item " .. id)) .. "]|h|r"
end
Mock.LinkOf = LinkOf
function C_Item.GetItemInfo(id)
	if type(id) == "string" then id = tonumber(id:match("item:(%d+)")) end
	local it = Items[id]
	if not it or not it.cached then return end
	return it.name, "|cff1eff00|Hitem:" .. id .. "|h[" .. it.name .. "]|h|r", it.quality, it.ilvl, 1, "type", "subtype", 1, it.equipLoc or "INVTYPE_CHEST", 134400, 10, it.classID, 0
end
function C_Item.GetItemQualityByID(id)
	local it = Items[id]
	if it and it.cached then return it.quality end
end
function C_Item.GetItemNameByID(id)
	local it = Items[id]
	if it and it.cached then return it.name end
end
function C_Item.RequestLoadItemDataByID(id)
	local it = Items[id]
	if not it then return end
	after(0.15, function()
		it.cached = true
		fire("GET_ITEM_INFO_RECEIVED", id, true)
	end)
end

----------------------------------------------------------------------
-- Auction house
----------------------------------------------------------------------

local AH = {}
Mock.AH = AH

----------------------------------------------------------------------
-- Bags, spells, loot: enough for disenchanting
----------------------------------------------------------------------

Mock.bags = {}     -- [bag][slot] = { itemID, isBound, isLocked }
Mock.bagSize = { [0] = 16, [1] = 0, [2] = 0, [3] = 0, [4] = 0, [5] = 0 }
Mock.loot = {}     -- { { id, qty } } in the open loot window
Mock.deResults = {} -- [itemID] = { [matID] = qty } a disenchant of it gives
Mock.buffs = {}
Mock.skill = 300
Mock.castTime = 1.5
Mock.lootFirst = false -- true: the loot window opens before the cast reports success
Mock.noLootWindow = false -- true: only the chat line tells what was looted
Mock.casts = 0
local castGUID = 0
local targeting = nil

function Mock.give(itemID, opts)
	opts = opts or {}
	for bag = 0, 5 do
		Mock.bags[bag] = Mock.bags[bag] or {}
		for slot = 1, Mock.bagSize[bag] or 0 do
			if not Mock.bags[bag][slot] then
				Mock.bags[bag][slot] = { itemID = itemID, isBound = opts.bound or false, isLocked = false }
				return bag, slot
			end
		end
	end
	error("bags full")
end

function Mock.countItem(itemID)
	local n = 0
	for bag = 0, 5 do
		for slot, it in pairs(Mock.bags[bag] or {}) do
			if it.itemID == itemID then n = n + 1 end
		end
	end
	return n
end

C_Container = {}
function C_Container.GetContainerNumSlots(bag) return Mock.bagSize[bag] or 0 end
function C_Container.GetContainerItemInfo(bag, slot)
	local it = Mock.bags[bag] and Mock.bags[bag][slot]
	if not it then return nil end
	local def = Items[it.itemID] or {}
	return {
		iconFileID = 134400, stackCount = 1, isLocked = it.isLocked, quality = def.quality, isReadable = false,
		hasLoot = false, hyperlink = LinkOf(it.itemID), isFiltered = false, hasNoValue = false,
		itemID = it.itemID, isBound = it.isBound, itemName = def.name,
	}
end
function C_Container.GetContainerItemLink(bag, slot)
	local it = Mock.bags[bag] and Mock.bags[bag][slot]
	return it and LinkOf(it.itemID)
end

C_Spell = {}
function C_Spell.GetSpellName(id) if id == 13262 then return "Disenchant" end end
C_SkillInfo = {}
function C_SkillInfo.GetSkillLineInfoByID(id)
	if id == 333 and Mock.skill then return { rank = Mock.skill, modifier = 0, maxRank = 300, name = "Enchanting" } end
end
C_UnitAuras = {}
function C_UnitAuras.GetBuffDataByIndex(unit, i)
	if unit == "player" then return Mock.buffs[i] end
end

function CastSpellByName(name)
	if name == "Disenchant" then targeting = "Disenchant" end
end
function CastSpellByID(id)
	if id == 13262 then targeting = "Disenchant" end
end
function SpellCanTargetItem() return targeting ~= nil end
function SpellCanTargetItemID() return false end

-- Disenchanting the item in bag/slot, the way the client reports it.
local function StartDisenchant(bag, slot)
	targeting = nil
	local it = Mock.bags[bag] and Mock.bags[bag][slot]
	if not it then return end
	castGUID = castGUID + 1
	local guid = "Cast-" .. castGUID
	Mock.casts = Mock.casts + 1
	local def = Items[it.itemID] or {}
	fire("UNIT_SPELLCAST_SENT", "player", def.name or "", guid, 13262)
	it.isLocked = true
	fire("ITEM_LOCK_CHANGED", bag, slot)
	fire("UNIT_SPELLCAST_START", "player", guid, 13262, 0)
	after(Mock.castTime, function()
		Mock.bags[bag][slot] = nil
		local res = Mock.deResults[it.itemID] or {}
		Mock.loot = {}
		for id, qty in pairs(res) do Mock.loot[#Mock.loot + 1] = { id = id, qty = qty } end
		table.sort(Mock.loot, function(a, b) return a.id < b.id end)
		local function lootWindow()
			if Mock.noLootWindow then return end
			fire("LOOT_READY", true)
			fire("LOOT_OPENED", true, false)
		end
		if Mock.lootFirst then lootWindow() end
		fire("UNIT_SPELLCAST_SUCCEEDED", "player", guid, 13262, 0)
		if not Mock.lootFirst then lootWindow() end
		-- autoloot
		for _, l in ipairs(Mock.loot) do
			local name = Items[l.id] and Items[l.id].name or ("item " .. l.id)
			local link = "|cffffffff|Hitem:" .. l.id .. "::::::::|h[" .. name .. "]|h|r"
			if l.qty > 1 then
				fire("CHAT_MSG_LOOT", string.format(LOOT_ITEM_SELF_MULTIPLE, link, l.qty))
			else
				fire("CHAT_MSG_LOOT", string.format(LOOT_ITEM_SELF, link))
			end
		end
		Mock.loot = {}
		fire("BAG_UPDATE_DELAYED")
	end)
end

function C_Container.UseContainerItem(bag, slot)
	if targeting == "Disenchant" then return StartDisenchant(bag, slot) end
end

function GetNumLootItems() return #Mock.loot end
function GetLootSlotLink(i)
	local l = Mock.loot[i]
	return l and ("|cffffffff|Hitem:" .. l.id .. "::::::::|h[x]|h|r")
end
function GetLootSlotInfo(i)
	local l = Mock.loot[i]
	if l then return 134400, "x", l.qty, nil, 1, false, false, nil, true end
end

-- SecureActionButtonTemplate, the "spell" type with an item target.
function Mock.secureAction(btn)
	local a = btn._attr or {}
	if a.type == "spell" and a.spell then
		local id = tonumber(a.spell)
		if id then CastSpellByID(id) else CastSpellByName(a.spell) end
		if SpellCanTargetItem() and a["target-slot"] then
			C_Container.UseContainerItem(a["target-bag"], a["target-slot"])
		end
	end
end

----------------------------------------------------------------------
-- Tooltips: Set... shows an item, then runs the addons' post-calls, the
-- way the client's tooltip data does (or the old OnTooltipSetItem script)
----------------------------------------------------------------------

local postCalls = {}
local Processor = { AllTypes = "ALL" }
function Processor.AddTooltipPostCall(kind, fn)
	postCalls[#postCalls + 1] = { kind = kind, fn = fn }
end
TooltipDataProcessor = Processor

-- Coin icons stand in as letters: "4s", "10s 45c", "1g 2s".
function GetMoneyString(money)
	money = math.floor(money)
	local g, s, c = math.floor(money / 10000), math.floor(money / 100) % 100, money % 100
	local parts = {}
	if g > 0 then parts[#parts + 1] = g .. "g" end
	if s > 0 then parts[#parts + 1] = s .. "s" end
	if c > 0 or #parts == 0 then parts[#parts + 1] = c .. "c" end
	return table.concat(parts, " ")
end

function C_Item.GetItemIconByID(id) return 132000 end

local Tip = {}
function Tip.SetOwner(self, owner)
	self._owner, self._lines, self._item = owner, {}, nil
end
function Tip.GetOwner(self) return self._owner end
function Tip.IsOwned(self, f) return f ~= nil and self._owner == f and self._shown end
function Tip.GetName(self) return self._name end
function Tip.ClearLines(self) self._lines = {} end
function Tip.NumLines(self) return #self._lines end
function Tip.AddLine(self, text, r, g, b)
	self._lines[#self._lines + 1] = { left = text, lc = { r, g, b } }
end
function Tip.AddDoubleLine(self, left, right, lr, lg, lb, rr, rg, rb)
	self._lines[#self._lines + 1] = { left = left, right = right, lc = { lr, lg, lb }, rc = { rr, rg, rb } }
end
function Tip.HasScript(self, name) return name == "OnTooltipSetItem" end
function Tip.GetItem(self)
	local it = self._item
	if it then return it.name, it.link, it.id end
end

local function ShowItem(self, id, link)
	self._lines, self._item = {}, nil
	local def = id and Items[id]
	if not def then
		self:Hide()
		return
	end
	self._item = { id = id, link = link or LinkOf(id), name = def.name }
	self:AddLine(def.name or ("item " .. id))
	local data = { type = Enum.TooltipDataType.Item, id = id }
	for _, pc in ipairs(postCalls) do
		if pc.kind == Enum.TooltipDataType.Item or pc.kind == Processor.AllTypes then pc.fn(self, data) end
	end
	if self._scripts.OnTooltipSetItem then self._scripts.OnTooltipSetItem(self) end
	self:Show()
end
function Tip.SetHyperlink(self, link)
	ShowItem(self, type(link) == "string" and tonumber(link:match("item:(%d+)")) or nil, link)
end
function Tip.SetItemByID(self, id) ShowItem(self, id) end
function Tip.SetItemKey(self, id) ShowItem(self, id) end
function Tip.SetBagItem(self, bag, slot)
	local it = Mock.bags[bag] and Mock.bags[bag][slot]
	ShowItem(self, it and it.itemID)
end

local function MakeTooltip(t)
	for k, fn in pairs(Tip) do t[k] = fn end
	t._lines = {}
	return t
end
MakeTooltip(GameTooltip)
ItemRefTooltip = MakeTooltip(NewWidget("GameTooltip", "ItemRefTooltip"))     -- chat links
ShoppingTooltip1 = MakeTooltip(NewWidget("GameTooltip", "ShoppingTooltip1")) -- the equipped item beside it
Mock.tooltips = { GameTooltip, ItemRefTooltip, ShoppingTooltip1 }

local function ResetTooltips()
	postCalls = {}
	TooltipDataProcessor = Processor
	for _, t in ipairs(Mock.tooltips) do
		t._lines, t._item, t._owner = {}, nil, nil
		t._scripts.OnTooltipSetItem = nil
	end
end

function Mock.reset()
	Mock.unhook()
	ResetTooltips()
	Mock.bags = {}
	Mock.loot = {}
	Mock.deResults = {}
	Mock.buffs = {}
	Mock.skill = 300
	Mock.combat = false
	Mock.lootFirst = false
	Mock.noLootWindow = false
	Mock.casts = 0
	targeting = nil
	bindingOwner = {}
	_G.DESniperDEFrame, _G.DESniperDisenchantButton, _G.DESniperStatsFrame = nil, nil, nil
	_G.DESniperSellFrame = nil
	timers = {}
	Mock.printed = {}
	Mock.bindings = {}
	Mock.sounds = 0
	Mock.warnings = {}
	for k in pairs(Items) do Items[k] = nil end
	-- keep UIParent / GameTooltip, forget the addon's own frames
	frames = { UIParent, GameTooltip, Minimap, ItemRefTooltip, ShoppingTooltip1 }
	_G.DESniperMinimapButton = nil
	AH.auctions = {}      -- { id, itemID, level, suffix, buyout, qty, mine }
	AH.commodities = {}   -- [itemID] = { { unitPrice, quantity }, ... }
	AH.browseOverride = {} -- [keystring] = stale min price the browse reports
	AH.noAnswer = {}      -- [itemID] = true: searches for it never answer
	AH.ignore = {}        -- [itemID] = n: the client ignores the next n searches for it (no event at all)
	AH.slow = {}          -- [itemID] = seconds: its searches are answered that late
	AH.bidSilent = false  -- true: purchases get no answer at all
	AH.bidLatency = nil   -- seconds until a purchase is answered (default: latency)
	AH.keysSilent = false -- true: SearchForItemKeys never answers
	AH.keysNoCommodities = false -- true: its answers leave commodities (materials) out
	C_AuctionHouse.SearchForItemKeys = AH.SearchForItemKeys
	AH.nextId = 5000
	AH.ready = true
	AH.money = 100 * 10000
	AH.pageSize = 3
	AH.moreAsUpdated = false
	AH.failBrowse = false
	AH.latency = 0.2      -- seconds until a query is answered
	AH.cooldown = 0.3     -- seconds until the next query may be sent
	AH.log = {}           -- every server call, in order
	AH.violations = 0     -- queries sent while throttled
	AH.busyOnce = false
	AH.copper = true      -- false: prices only in whole silver
	AH.browseAll, AH.browseLoaded = {}, 0
	AH.itemResult, AH.commResult = {}, {}
	DESniperDB = nil
	_G.DESniperFrame, _G.DESniperBuyButton, _G.AuctionHouseFrame = nil, nil, nil
	_G.DESniperAcceptButton, _G.DESniperSkipButton, _G.DESniperSellTab = nil, nil, nil
	_G.DESniperIgnoredFrame = nil
	_G.AuctionatorSellingFrame, _G.DESniperSellStrip = nil, nil
	Mock.menu = nil
end

local function keystr(k)
	return string.format("%d:%d:%d", k.itemID, k.itemLevel or 0, k.itemSuffix or 0)
end

function Mock.auction(itemID, buyout, opts)
	opts = opts or {}
	AH.nextId = AH.nextId + 1
	local a = { id = AH.nextId, itemID = itemID, level = opts.level or 0, suffix = opts.suffix or 0, buyout = buyout, qty = opts.qty or 1, mine = opts.mine, bidOnly = opts.bidOnly }
	AH.auctions[#AH.auctions + 1] = a
	return a.id
end

function Mock.removeAuction(id)
	for i = #AH.auctions, 1, -1 do
		if AH.auctions[i].id == id then table.remove(AH.auctions, i) end
	end
end

function Mock.calls(kind)
	local n = 0
	for i = 1, #AH.log do if AH.log[i].kind == kind then n = n + 1 end end
	return n
end

-- Like the client's throttled message system: each message is sent (or
-- queued, when sent while not ready), its answer is received, then the
-- system is ready for the next.
local function throttle(kind, detail)
	AH.log[#AH.log + 1] = { kind = kind, detail = detail, at = clock }
	local word = AH.ready and "AUCTION_HOUSE_THROTTLED_MESSAGE_SENT" or "AUCTION_HOUSE_THROTTLED_MESSAGE_QUEUED"
	if not AH.ready then AH.violations = AH.violations + 1 end
	AH.ready = false
	fire(word)
	after(AH.cooldown or 0.3, function()
		AH.ready = true
		fire("AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
	end)
end

-- An answer from the server: the client says it received it, then the
-- results event follows.
local function respond(delay, fn)
	after(delay, function()
		fire("AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED")
		fn()
	end)
end

C_AuctionHouse = {}

function C_AuctionHouse.IsThrottledMessageSystemReady() return AH.ready end

function C_AuctionHouse.MakeItemKey(itemID, itemLevel, itemSuffix)
	return { itemID = itemID, itemLevel = itemLevel or 0, itemSuffix = itemSuffix or 0, battlePetSpeciesID = 0 }
end

function C_AuctionHouse.GetItemKeyInfo(key)
	local it = Items[key.itemID]
	if it and it.cached then return { itemID = key.itemID, itemName = it.name, quality = it.quality } end
end

function C_AuctionHouse.SendBrowseQuery(query)
	throttle("browse", query)
	local wantQuality = {}
	for _, f in ipairs(query.filters or {}) do
		if FILTER_QUALITY[f] then wantQuality[FILTER_QUALITY[f]] = true end
	end
	local wantClass = {}
	for _, c in ipairs(query.itemClassFilters or {}) do wantClass[c.classID] = true end
	local groups, order = {}, {}
	for _, a in ipairs(AH.auctions) do
		local it = Items[a.itemID]
		if it and wantClass[it.classID] and wantQuality[it.quality] then
			local key = C_AuctionHouse.MakeItemKey(a.itemID, a.level, a.suffix)
			local ks = keystr(key)
			local g = groups[ks]
			if not g then
				g = { itemKey = key, minPrice = math.huge, totalQuantity = 0, containsOwnerItem = false }
				groups[ks] = g
				order[#order + 1] = g
			end
			g.minPrice = math.min(g.minPrice, a.buyout)
			g.totalQuantity = g.totalQuantity + a.qty
		end
	end
	for ks, price in pairs(AH.browseOverride) do
		if groups[ks] then groups[ks].minPrice = price end
	end
	table.sort(order, function(x, y) return x.minPrice < y.minPrice end)
	AH.browseAll, AH.browseLoaded = order, 0
	if AH.failBrowse then
		respond(AH.latency or 0.2, function() fire("AUCTION_HOUSE_BROWSE_FAILURE") end)
		return
	end
	respond(AH.latency or 0.2, function()
		AH.browseLoaded = math.min(AH.pageSize, #AH.browseAll)
		fire("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
	end)
end

-- One query for a given list of item keys; answers like a browse, with a
-- commodity's lowest unit price and the units listed. Logged as "matkeys"
-- when it asks for no gear at all (the addon's materials), else "keys".
function AH.SearchForItemKeys(keys, sorts)
	assert(type(keys) == "table" and type(sorts) == "table", "SearchForItemKeys needs keys and sorts")
	local gear = false
	for _, k in ipairs(keys) do
		local it = type(k) == "table" and Items[k.itemID]
		if it and (it.classID == 2 or it.classID == 4) then gear = true end
	end
	throttle(gear and "keys" or "matkeys", #keys)
	local ids = {}
	for i, k in ipairs(keys) do ids[i] = type(k) == "table" and k.itemID end
	AH.log[#AH.log].ids = ids -- which items it asked for
	if AH.keysSilent then return end
	local want = {}
	for _, k in ipairs(keys) do
		assert(type(k) == "table" and k.itemID, "item key expected")
		want[keystr(k)] = true
	end
	local groups, order = {}, {}
	if not AH.keysNoCommodities then
		for id, list in pairs(AH.commodities) do
			local key = C_AuctionHouse.MakeItemKey(id)
			-- AH.noAnswer: nothing for that item in the answer either
			if want[keystr(key)] and not AH.noAnswer[id] then
				local g = { itemKey = key, minPrice = math.huge, totalQuantity = 0, containsOwnerItem = false }
				for _, c in ipairs(list) do
					if c[2] > 0 then
						g.minPrice = math.min(g.minPrice, c[1])
						g.totalQuantity = g.totalQuantity + c[2]
					end
				end
				if g.totalQuantity > 0 then order[#order + 1] = g end
			end
		end
	end
	for _, a in ipairs(AH.auctions) do
		local key = C_AuctionHouse.MakeItemKey(a.itemID, a.level, a.suffix)
		local ks = keystr(key)
		if want[ks] and not a.bidOnly then
			local g = groups[ks]
			if not g then
				g = { itemKey = key, minPrice = math.huge, totalQuantity = 0, containsOwnerItem = false }
				groups[ks] = g
				order[#order + 1] = g
			end
			g.minPrice = math.min(g.minPrice, a.buyout)
			g.totalQuantity = g.totalQuantity + a.qty
		end
	end
	for ks, price in pairs(AH.browseOverride) do
		if groups[ks] then groups[ks].minPrice = price end
	end
	table.sort(order, function(x, y) return x.minPrice < y.minPrice end)
	AH.browseAll, AH.browseLoaded = order, 0
	respond(AH.latency or 0.2, function()
		AH.browseLoaded = #AH.browseAll
		fire("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
	end)
end
C_AuctionHouse.SearchForItemKeys = AH.SearchForItemKeys

function C_AuctionHouse.GetBrowseResults()
	local out = {}
	for i = 1, AH.browseLoaded do out[i] = AH.browseAll[i] end
	return out
end

function C_AuctionHouse.HasFullBrowseResults()
	return AH.browseLoaded >= #AH.browseAll
end

function C_AuctionHouse.RequestMoreBrowseResults()
	throttle("more")
	respond(AH.latency or 0.2, function()
		local added = {}
		local to = math.min(AH.browseLoaded + AH.pageSize, #AH.browseAll)
		for i = AH.browseLoaded + 1, to do added[#added + 1] = AH.browseAll[i] end
		AH.browseLoaded = to
		if AH.moreAsUpdated then
			fire("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED") -- a client that reports the whole list again
		else
			fire("AUCTION_HOUSE_BROWSE_RESULTS_ADDED", added)
		end
	end)
end

function C_AuctionHouse.SendSearchQuery(key, sorts, separateOwnerItems)
	assert(type(key) == "table" and key.itemID, "SendSearchQuery needs an item key")
	assert(type(sorts) == "table", "SendSearchQuery needs a sorts table")
	local id = key.itemID
	if (AH.ignore[id] or 0) > 0 then
		-- as the real client does now and then: not queued, not sent, no answer
		AH.ignore[id] = AH.ignore[id] - 1
		AH.log[#AH.log + 1] = { kind = "search", detail = id, at = clock, ignored = true }
		return
	end
	throttle("search", key.itemID)
	if AH.noAnswer[id] then return end
	local delay = AH.slow[id] or AH.latency or 0.2
	if AH.commodities[id] then
		respond(delay, function()
			local list = {}
			for _, c in ipairs(AH.commodities[id]) do
				list[#list + 1] = { itemID = id, unitPrice = c[1], quantity = c[2], numOwnerItems = c.own and c[2] or 0, auctionID = 0 }
			end
			table.sort(list, function(x, y) return x.unitPrice < y.unitPrice end)
			AH.commResult[id] = list
			fire("COMMODITY_SEARCH_RESULTS_UPDATED", id)
		end)
		return
	end
	local ks = keystr(key)
	respond(delay, function()
		local list = {}
		for _, a in ipairs(AH.auctions) do
			if a.itemID == id and a.level == (key.itemLevel or 0) and a.suffix == (key.itemSuffix or 0) then
				local it = Items[id]
				list[#list + 1] = {
					itemKey = key, auctionID = a.id, quantity = a.qty,
					buyoutAmount = (not a.bidOnly) and a.buyout or nil,
					minBid = a.buyout, containsOwnerItem = a.mine and true or false, containsAccountItem = false,
					itemLink = "|cff1eff00|Hitem:" .. id .. "|h[" .. (it and it.name or "?") .. "]|h|r",
				}
			end
		end
		table.sort(list, function(x, y) return (x.buyoutAmount or x.minBid) < (y.buyoutAmount or y.minBid) end)
		AH.itemResult[ks] = list
		-- the event carries its own copy of the key
		fire("ITEM_SEARCH_RESULTS_UPDATED", C_AuctionHouse.MakeItemKey(id, key.itemLevel, key.itemSuffix), nil)
	end)
end

function C_AuctionHouse.GetNumItemSearchResults(key)
	local list = AH.itemResult[keystr(key)]
	return list and #list or 0
end
function C_AuctionHouse.GetItemSearchResultInfo(key, i)
	local list = AH.itemResult[keystr(key)]
	return list and list[i]
end
function C_AuctionHouse.HasFullItemSearchResults() return true end
function C_AuctionHouse.GetNumCommoditySearchResults(id)
	return AH.commResult[id] and #AH.commResult[id] or 0
end
function C_AuctionHouse.GetCommoditySearchResultInfo(id, i)
	return AH.commResult[id] and AH.commResult[id][i]
end

function GetMoney() return AH.money end

function C_AuctionHouse.SupportsCopperValues() return AH.copper ~= false end

-- Blizzard's context menu (Blizzard_Menu's MenuUtil): what was built, for
-- the tests to read (Mock.menu.entries) and click (Mock.menuClick(text)).
MenuUtil = {}
function MenuUtil.CreateContextMenu(owner, generator)
	local root = { entries = {} }
	local function add(kind, text, callback, data)
		local e = { kind = kind, text = text, callback = callback, data = data, enabled = true }
		function e:SetTooltip(fn) self.tooltip = fn end
		function e:SetEnabled(v) self.enabled = v end
		root.entries[#root.entries + 1] = e
		return e
	end
	function root:CreateTitle(text) return add("title", text) end
	function root:CreateButton(text, callback, data) return add("button", text, callback, data) end
	function root:CreateDivider() return add("divider") end
	generator(owner, root)
	Mock.menu = { owner = owner, entries = root.entries }
	return Mock.menu
end

-- Clicks a menu entry by its text; false when it is disabled.
function Mock.menuClick(text)
	local m = assert(Mock.menu, "no menu is open")
	for _, e in ipairs(m.entries) do
		if e.text == text then
			assert(e.kind == "button", text .. " is not a button")
			if e.enabled == false then return false end
			Mock.menu = nil
			e.callback(e.data)
			return true
		end
	end
	error("the menu has no entry " .. text)
end

-- Blizzard's Auctions tab reloads your auctions and bids with these.
function C_AuctionHouse.QueryOwnedAuctions(sorts)
	throttle("owned")
	respond(AH.latency or 0.2, function() end)
end
function C_AuctionHouse.QueryBids(sorts, auctionIDs)
	throttle("bids")
	respond(AH.latency or 0.2, function() end)
end

function C_AuctionHouse.PostCommodity(item, duration, quantity, unitPrice)
	AH.log[#AH.log + 1] = { kind = "post", detail = item and item.itemID, quantity = quantity, price = unitPrice, at = clock }
	return true
end

-- An item in the bags as an item location (ItemLocation:CreateFromBagAndSlot).
function Mock.itemLocation(itemID, count)
	return { itemID = itemID, count = count or 1, IsValid = function() return true end }
end
function C_Item.GetItemID(loc) return loc and loc.itemID end

-- Blizzard's auction house window, as far as the sell panel uses it: the
-- commodities sell window, hidden until the Sell tab shows it, with its item,
-- price box and Post. Made by the tests that need it; Mock.reset drops it.
function Mock.auctionHouseUI()
	local ah = NewWidget("Frame", "AuctionHouseFrame")
	local sf = NewWidget("Frame")
	sf._shown = false
	ah.CommoditiesSellFrame = sf
	sf._level = 3
	sf.Overlay = NewWidget("Button") -- takes the mouse over the whole Sell tab, for dropping items
	sf.Overlay._level = 4
	sf.PostButton = NewWidget("Button") -- Create Auction, lifted above the overlay
	sf.PostButton._level = 350
	sf.PriceInput = NewWidget("Frame")
	function sf.PriceInput:SetAmount(v) self._amount = v end
	function sf.PriceInput:GetAmount() return self._amount or 0 end
	sf.quantity = 1
	function sf:SetItem(loc)
		self.itemLocation = loc
		if loc then
			self.quantity = loc.count or 1
			self.PriceInput:SetAmount(100) -- Blizzard's default before the results
			C_AuctionHouse.SendSearchQuery(C_AuctionHouse.MakeItemKey(loc.itemID), {}, false)
		end
	end
	function sf:GetItem() return self.itemLocation end
	function sf:GetQuantity() return self.quantity end
	function sf:UpdatePostState() self.updates = (self.updates or 0) + 1 end
	function sf:PostItem()
		C_AuctionHouse.PostCommodity(self.itemLocation, 1, self.quantity, self.PriceInput:GetAmount())
		self:SetItem(nil)
	end
	_G.AuctionHouseFrame = ah
	return ah, sf
end

-- Auctionator's Selling tab, as far as the sell panel uses it: its item
-- frame (itemInfo, the title row, the price box, Update, UpdateSalesPrice)
-- inside the tab frame, hidden until its tab is picked. Made by the tests
-- that need it; Mock.reset drops it.
function Mock.auctionatorUI()
	local t = NewWidget("Frame", "AuctionatorSellingFrame")
	t._shown = false
	local sale = NewWidget("Frame")
	sale._parent = t
	t.SaleItemFrame = sale
	sale.TitleArea = NewWidget("Frame")
	sale.TitleArea.Text = NewWidget("FontString")
	sale.Price = NewWidget("Frame")
	function sale.Price:SetAmount(v) self._amount = v end
	function sale.Price:GetAmount() return self._amount or 0 end
	-- what Auctionator does with a new item: name it, price it from its own
	-- data, and search for it
	function sale:Update()
		local info = self.itemInfo
		self.TitleArea.Text:SetText(info and info.itemName or "")
		if info then
			self.Price:SetAmount(100)
			C_AuctionHouse.SendSearchQuery(C_AuctionHouse.MakeItemKey(info.itemID), {}, true)
		end
	end
	function sale:UpdateSalesPrice(price)
		self.salesPriceCalls = (self.salesPriceCalls or 0) + 1
		self.Price:SetAmount(price)
	end
	-- a click on an item in its bag list (nil: none)
	function sale:Pick(id, count)
		self.itemInfo = id and { itemID = id, count = count or 1, location = Mock.itemLocation(id, count or 1),
			itemName = Items[id] and Items[id].name or ("item " .. id) } or nil
		self:Update()
	end
	function sale:PostItem()
		local info = self.itemInfo
		C_AuctionHouse.PostCommodity(info.location, 2, info.count, self.Price:GetAmount())
		self:Pick(nil)
	end
	-- picking the tab shows the item frame with it, leaving it hides it
	function t:Show()
		if self._shown then return end
		self._shown = true
		if sale._scripts.OnShow then sale._scripts.OnShow(sale) end
	end
	function t:Hide()
		if not self._shown then return end
		self._shown = false
		if sale._scripts.OnHide then sale._scripts.OnHide(sale) end
	end
	_G.AuctionatorSellingFrame = t
	return t, sale
end

function C_AuctionHouse.PlaceBid(auctionID, amount)
	assert(type(auctionID) == "number" and type(amount) == "number", "PlaceBid needs numbers")
	AH.log[#AH.log + 1] = { kind = "bid", detail = auctionID, amount = amount, at = clock }
	fire("AUCTION_HOUSE_THROTTLED_MESSAGE_SENT")
	if AH.bidSilent then return end
	respond(AH.bidLatency or AH.latency or 0.2, function()
		if AH.busyOnce then
			AH.busyOnce = false
			fire("AUCTION_HOUSE_SHOW_ERROR", 7)
			return
		end
		for i, a in ipairs(AH.auctions) do
			if a.id == auctionID then
				if amount ~= a.buyout then fire("AUCTION_HOUSE_SHOW_ERROR", 2) return end
				if AH.money < amount then fire("AUCTION_HOUSE_SHOW_ERROR", 0) return end
				AH.money = AH.money - amount
				a.qty = a.qty - 1
				if a.qty <= 0 then table.remove(AH.auctions, i) end
				fire("AUCTION_HOUSE_PURCHASE_COMPLETED", auctionID)
				return
			end
		end
		fire("AUCTION_HOUSE_SHOW_ERROR", 4)
	end)
end

----------------------------------------------------------------------
-- Loading the addon
----------------------------------------------------------------------

function Mock.load(dir)
	local ns = {}
	local files = {}
	for line in io.lines(dir .. "/DESniper.toc") do
		if line:match("%.lua%s*$") then files[#files + 1] = line:match("^%s*(.-)%s*$") end
	end
	for _, file in ipairs(files) do
		local chunk, err = loadfile(dir .. "/" .. file)
		if not chunk then error(err) end
		chunk("DESniper", ns)
	end
	fire("ADDON_LOADED", "desniper") -- folder name, lower case on purpose
	return ns
end

return Mock
