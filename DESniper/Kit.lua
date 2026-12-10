-- DE Sniper: small building blocks shared by the disenchant and statistics
-- windows.

local ADDON, ns = ...

local Kit = {}
ns.Kit = Kit

Kit.QUALITY_COLOR = { [2] = "ff1eff00", [3] = "ff0070dd", [4] = "ffa335ee" }
Kit.SALV_COLOR = "ff40d0ff"

-- "ffRRGGBB" -> r, g, b
function Kit.RGB(hex)
	local r, g, b = string.match(hex or "", "^%x%x(%x%x)(%x%x)(%x%x)$")
	if not r then return 1, 1, 1 end
	return tonumber(r, 16) / 255, tonumber(g, 16) / 255, tonumber(b, 16) / 255
end

-- Money with its coin colours, the digits in `hex` (white when nil).
function Kit.SetMoney(fs, copper, hex, suffix)
	fs:SetTextColor(Kit.RGB(hex or "ffffffff"))
	fs:SetText(copper and (ns.Money(copper) .. (suffix or "")) or "")
end

-- Green for a gain, red for a loss.
function Kit.ProfitColor(v)
	if not v then return "ffb0b0b0" end
	return (v < 0) and "ffff6060" or "ff40ff40"
end

function Kit.Text(parent, font, justify)
	local fs = parent:CreateFontString(nil, "OVERLAY", font or "GameFontHighlightSmall")
	fs:SetJustifyH(justify or "LEFT")
	if fs.SetWordWrap then fs:SetWordWrap(false) end
	return fs
end

function Kit.Tooltip(owner, title, ...)
	if not GameTooltip then return end
	GameTooltip:SetOwner(owner, "ANCHOR_TOP")
	GameTooltip:AddLine(title)
	for i = 1, select("#", ...) do
		local line = select(i, ...)
		if line then GameTooltip:AddLine(line, 0.75, 0.75, 0.75, true) end
	end
	GameTooltip:Show()
end

function Kit.HideTooltip()
	if GameTooltip then GameTooltip:Hide() end
end

function Kit.Button(parent, label, width, x, y, name, template)
	local b = CreateFrame("Button", name, parent, template or "UIPanelButtonTemplate")
	b:SetSize(width, 22)
	b:SetPoint("TOPLEFT", x, y)
	b:SetText(label)
	return b
end

function Kit.Check(parent, label, x, y, onClick, tip)
	local c = CreateFrame("CheckButton", nil, parent, "UICheckButtonTemplate")
	c:SetSize(22, 22)
	c:SetPoint("TOPLEFT", x, y)
	c:SetScript("OnClick", onClick)
	local t = Kit.Text(parent, "GameFontNormalSmall")
	t:SetPoint("LEFT", c, "RIGHT", 2, 0)
	t:SetText(label)
	c.label = t
	if tip then
		c:SetScript("OnEnter", function(self) Kit.Tooltip(self, label, tip) end)
		c:SetScript("OnLeave", Kit.HideTooltip)
	end
	return c
end

-- A movable window in the addon's style; its position is kept in db[posKey].
function Kit.Window(name, width, height, title, posKey)
	local f = CreateFrame("Frame", name, UIParent, "BackdropTemplate")
	f:SetSize(width, height)
	f:SetFrameStrata("HIGH")
	f:SetToplevel(true) -- clicking it brings it in front of the other windows
	f:SetClampedToScreen(true)
	f:EnableMouse(true)
	f:SetMovable(true)
	f:RegisterForDrag("LeftButton")
	f:SetScript("OnDragStart", function(self) self:StartMoving() end)
	f:SetScript("OnDragStop", function(self)
		self:StopMovingOrSizing()
		local point, _, relPoint, x, y = self:GetPoint(1)
		if point then ns.db[posKey] = { point, relPoint, x, y } end
	end)
	if f.SetBackdrop then
		f:SetBackdrop({
			bgFile = "Interface\\ChatFrame\\ChatFrameBackground",
			edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
			edgeSize = 14,
			insets = { left = 3, right = 3, top = 3, bottom = 3 },
		})
		f:SetBackdropColor(0.04, 0.04, 0.06, 0.96)
		f:SetBackdropBorderColor(0.4, 0.4, 0.45, 1)
	end
	f:Hide()
	local t = Kit.Text(f, "GameFontNormal")
	t:SetPoint("TOPLEFT", 12, -10)
	t:SetText(title)
	f.title = t
	f.close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
	f.close:SetPoint("TOPRIGHT", 2, 2)
	f.Place = function(self, fallbackX, fallbackY)
		self:ClearAllPoints()
		local pos = ns.db[posKey]
		if pos then
			self:SetPoint(pos[1], UIParent, pos[2], pos[3], pos[4])
		else
			self:SetPoint("CENTER", UIParent, "CENTER", fallbackX or 0, fallbackY or 0)
		end
	end
	f:HookScript("OnShow", function(self) self:Raise() end)
	return f
end

-- A table of rows with fixed columns: cols = { { id, x, w, justify, title, tip } }.
-- Returns the header strings and the row buttons (each with .cells[id]).
function Kit.Table(parent, cols, top, rows, rowH, width)
	local headers, lines = {}, {}
	for j = 1, #cols do
		local c = cols[j]
		local h = Kit.Text(parent, "GameFontNormalSmall", c.justify)
		h:SetPoint("TOPLEFT", c.x, -top)
		h:SetWidth(c.w)
		h:SetText(c.title or "")
		headers[c.id] = h
	end
	for i = 1, rows do
		local l = CreateFrame("Button", nil, parent)
		l:SetSize(width, rowH)
		l:SetPoint("TOPLEFT", 6, -(top + 14 + (i - 1) * rowH))
		l:RegisterForClicks("LeftButtonUp", "RightButtonUp")
		local hl = l:CreateTexture(nil, "HIGHLIGHT")
		hl:SetAllPoints()
		hl:SetColorTexture(1, 1, 1, 0.06)
		l.cells = {}
		for j = 1, #cols do
			local c = cols[j]
			local fs = Kit.Text(l, "GameFontHighlightSmall", c.justify)
			fs:SetPoint("LEFT", c.x - 6, 0)
			fs:SetWidth(c.w)
			l.cells[c.id] = fs
		end
		lines[i] = l
	end
	return headers, lines
end

-- A thin line across a window, `y` from its top.
function Kit.Rule(parent, y)
	local r = parent:CreateTexture(nil, "BACKGROUND")
	r:SetPoint("TOPLEFT", 6, -y)
	r:SetPoint("TOPRIGHT", -6, -y)
	r:SetHeight(1)
	r:SetColorTexture(0.4, 0.4, 0.45, 0.8)
	return r
end
