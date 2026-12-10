-- DE Sniper: what an item disenchants into, on its tooltip.
--
-- Every item tooltip of something that can be disenchanted (bags, the
-- auction house, chat links) gets the block Disenchantry shows: each
-- possible material with its icon, how many, how likely, and its price,
-- then the expected value. The prices are the sniper's own, so the expected
-- value is the same "DE value" the sniper window shows for that item: after
-- the AH cut, with long shots and the Arcane Salvager counted as you set.

local ADDON, ns = ...

local TT = {}
ns.TT = TT

local floor, abs = math.floor, math.abs

TT.HEADER = "Possible materials (approximate chances)"
TT.VALUE = "Expected disenchant value"

local BLUE = { 0.6, 0.78, 1 }   -- the header and the value label
local WHITE = { 1, 1, 1 }
local GREY = { 0.5, 0.5, 0.5 }  -- a long shot the value leaves out
local SALVAGER = { 0.25, 0.82, 1 }
local GOLD = "ffffd100"         -- money digits
local GREY_HEX = "ff808080"

-- "1x", "1-2x"
function TT.Qty(drop)
	if drop.min == drop.max then return drop.min .. "x" end
	return drop.min .. "-" .. drop.max .. "x"
end

-- "75%", "5%", "0.5%", "99.5%"
function TT.Chance(chance)
	local pct = chance * 100
	local whole = floor(pct + 0.5)
	if abs(pct - whole) < 0.05 then return whole .. "%" end
	return string.format("%.1f%%", pct)
end

-- Money with coin icons where the client has them, the digits in gold
-- (or in `hex`).
function TT.Money(copper, hex)
	copper = floor(copper + 0.5)
	if GetMoneyString then
		return "|c" .. (hex or GOLD) .. GetMoneyString(copper, true) .. "|r"
	end
	return ns.Money(copper)
end

local function Icon(id)
	local icon
	if C_Item and C_Item.GetItemIconByID then icon = C_Item.GetItemIconByID(id) end
	if not icon and C_Item and C_Item.GetItemInfoInstant then icon = select(5, C_Item.GetItemInfoInstant(id)) end
	return icon and ("|T" .. icon .. ":0|t ") or ""
end

-- The lines for an item, or nil when it cannot be disenchanted (or the
-- client has not loaded it yet). Each line is { left, right, leftColour,
-- rightColour }; right is nil for a line of one text.
function TT.Lines(id, link)
	local D = ns.D
	if not (id and ns.db and D) then return nil end
	local f = D.Facts(id, link)
	if not (f and D.CanDisenchant(id, f)) then return nil end
	local b = ns.Bracket(f.quality, f.kind, f.ilvl)
	if not b then return nil end

	local lines = { { " " }, { TT.HEADER, nil, BLUE } }
	for i = 1, #b.drops do
		local d = b.drops[i]
		local counted = ns.Counts(d)
		local p = ns.MatPrice(d.mat)
		local price = p and TT.Money(p, (not counted) and GREY_HEX or nil) or ("|c" .. GREY_HEX .. "no price|r")
		local colour = counted and WHITE or GREY
		lines[#lines + 1] = {
			Icon(d.mat) .. ns.MatName(d.mat),
			TT.Qty(d) .. " " .. TT.Chance(d.chance) .. " " .. price,
			colour, colour,
		}
	end

	local net, gross, _, missing = ns.Value(f.quality, f.kind, f.ilvl)
	local value
	if missing and (gross or 0) <= 0 then
		value = "|c" .. GREY_HEX .. "no prices yet|r"
	else
		-- a material with no price counts as zero, as in the sniper window
		value = TT.Money(net or 0) .. (missing and "?" or "")
	end
	lines[#lines + 1] = { " " }
	lines[#lines + 1] = { TT.VALUE, value, BLUE, WHITE }
	if ns.db.salvager and net then
		local plain = ns.Value(f.quality, f.kind, f.ilvl, true)
		if plain and plain ~= net then
			lines[#lines + 1] = { string.format("Includes the Arcane Salvager bonus (+%d%%)", ns.db.salvagerPct or 0), nil, SALVAGER }
		end
	end
	return lines
end

function TT.Add(tooltip, id, link)
	local lines = TT.Lines(id, link)
	if not lines then return false end
	for i = 1, #lines do
		local l = lines[i]
		local c = l[3] or WHITE
		if l[2] then
			local rc = l[4] or WHITE
			tooltip:AddDoubleLine(l[1], l[2], c[1], c[2], c[3], rc[1], rc[2], rc[3])
		else
			tooltip:AddLine(l[1], c[1], c[2], c[3])
		end
	end
	return true
end

-- The comparison tooltips beside the hovered one, and rows of this addon's
-- own windows (they show their own breakdown), are left alone.
function TT.Skip(tooltip)
	local name = tooltip.GetName and tooltip:GetName()
	if type(name) == "string" and name:find("ShoppingTooltip", 1, true) then return true end
	local owner = tooltip.GetOwner and tooltip:GetOwner()
	return type(owner) == "table" and owner.desOwnTip == true
end

-- The item a tooltip is showing: id, link.
local function ShownItem(tooltip, data)
	local link, id
	if tooltip.GetItem then
		local ok, _, l, i = pcall(tooltip.GetItem, tooltip)
		if ok then link, id = l, i end
	end
	if type(link) ~= "string" then link = nil end
	if type(id) ~= "number" then id = link and tonumber(link:match("item:(%d+)")) or nil end
	if not id and type(data) == "table" and type(data.id) == "number" then id = data.id end
	return id, link
end

function TT.OnItem(tooltip, data)
	if not (ns.db and ns.db.tooltip) then return end
	if type(tooltip) ~= "table" or not tooltip.AddDoubleLine then return end
	if tooltip.IsForbidden and tooltip:IsForbidden() then return end -- Blizzard's protected tooltips
	if TT.Skip(tooltip) then return end
	local id, link = ShownItem(tooltip, data)
	if id then TT.Add(tooltip, id, link) end
end

function TT.Hook()
	if TT.via then return end
	local types = Enum and Enum.TooltipDataType
	if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and types and types.Item then
		-- every tooltip that shows an item, Forever's way
		TooltipDataProcessor.AddTooltipPostCall(types.Item, TT.OnItem)
		TT.via = "processor"
		return
	end
	-- clients without tooltip data: the item tooltips' own script
	local tips = { GameTooltip, ItemRefTooltip }
	for i = 1, 2 do
		local tip = tips[i]
		if tip and tip.HasScript and tip:HasScript("OnTooltipSetItem") then
			tip:HookScript("OnTooltipSetItem", TT.OnItem)
			TT.via = "script"
		end
	end
end

TT.Hook()
