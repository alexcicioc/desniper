-- DE Sniper: a button on the minimap that opens the windows from anywhere.

local ADDON, ns = ...
local Kit = ns.Kit

local L = {}
ns.Launcher = L

local ICON = "Interface\\Icons\\INV_Enchant_Disenchant"

-- Left-click: the sniper at the auction house, the disenchant window
-- elsewhere. Shift- or middle-click: the disenchant window. Right-click:
-- the statistics.
function L.Click(button)
	if button == "RightButton" then
		if ns.Stats then ns.Stats.Toggle() end
	elseif button == "MiddleButton" or (IsShiftKeyDown and IsShiftKeyDown()) then
		if ns.D then ns.D.Toggle() end
	elseif ns.ahOpen then
		ns.UI.Toggle()
	elseif ns.D then
		ns.D.Toggle()
	end
end

local function Place(b)
	local angle = math.rad(ns.db.minimapAngle or 215)
	local radius = ((Minimap and Minimap:GetWidth()) or 140) / 2 + 10
	b:ClearAllPoints()
	b:SetPoint("CENTER", Minimap, "CENTER", math.cos(angle) * radius, math.sin(angle) * radius)
end

local function OnDragUpdate(self)
	local mx, my = Minimap:GetCenter()
	local px, py = GetCursorPosition()
	if not (mx and px) then return end
	local scale = Minimap:GetEffectiveScale() or 1
	px, py = px / scale, py / scale
	ns.db.minimapAngle = math.deg(math.atan2(py - my, px - mx)) % 360
	Place(self)
end

function L.Build()
	if L.button or not Minimap then return end
	local b = CreateFrame("Button", "DESniperMinimapButton", Minimap)
	b:SetSize(31, 31)
	b:SetFrameStrata("MEDIUM")
	b:SetFrameLevel(8)
	b:RegisterForClicks("LeftButtonUp", "RightButtonUp", "MiddleButtonUp")
	b:RegisterForDrag("LeftButton")
	b:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
	local bg = b:CreateTexture(nil, "BACKGROUND")
	bg:SetSize(20, 20)
	bg:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
	bg:SetPoint("TOPLEFT", 7, -5)
	local icon = b:CreateTexture(nil, "ARTWORK")
	icon:SetSize(17, 17)
	icon:SetTexture(ICON)
	icon:SetTexCoord(0.05, 0.95, 0.05, 0.95)
	icon:SetPoint("TOPLEFT", 7, -6)
	local border = b:CreateTexture(nil, "OVERLAY")
	border:SetSize(53, 53)
	border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
	border:SetPoint("TOPLEFT")
	b:SetScript("OnClick", function(_, button) L.Click(button) end)
	b:SetScript("OnDragStart", function(self) self:SetScript("OnUpdate", OnDragUpdate) end)
	b:SetScript("OnDragStop", function(self) self:SetScript("OnUpdate", nil) end)
	b:SetScript("OnEnter", function(self)
		Kit.Tooltip(self, "DE Sniper",
			"Left-click: the sniper window at the auction house, the disenchant window anywhere else.",
			"Shift-click: the disenchant window.",
			"Right-click: profit statistics.",
			"Drag it around the minimap. /des minimap hides it.",
			ns.Sell and ns.Sell.ShortText() or nil)
	end)
	b:SetScript("OnLeave", Kit.HideTooltip)
	L.button = b
	Place(b)
	L.Apply()
end

function L.Apply()
	if not L.button then return end
	if ns.db.minimap == false then L.button:Hide() else L.button:Show() end
end
