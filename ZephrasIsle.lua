-- Wayfinder: ZephrasIsle.lua
-- A small button in the world map's bottom-left corner that shows Zephras
-- Isle on the map (uiMapID 2521, "Zephras Isle" under Azeroth in Forever's
-- UiMap table), only while the map shows all of Azeroth (947). Placed and
-- layered like the click-gesture legend in the bottom-right corner
-- (MapPins.lua). Every map change, zooming out included, goes through
-- SetMapID (Blizzard_MapCanvas.lua), so that hook keeps it in step.

local PC = Wayfinder
local ZEPHRAS_ISLE, AZEROTH = 2521, 947

local function update()
	PC.zephrasIsleButton:SetShown(WorldMapFrame:GetMapID() == AZEROTH)
end

local function create()
	if not WorldMapFrame or PC.zephrasIsleButton then return end
	local button = CreateFrame("Button", "WayfinderZephrasIsleButton", WorldMapFrame, "UIPanelButtonTemplate")
	button:SetFrameStrata(WorldMapFrame:GetFrameStrata())
	button:SetFrameLevel(WorldMapFrame:GetFrameLevel() + 50)
	button:SetSize(100, 22)
	button:SetPoint("BOTTOMLEFT", WorldMapFrame, "BOTTOMLEFT", 24, 24)
	button:SetText("Zephras Isle")
	button:SetScript("OnClick", function() WorldMapFrame:SetMapID(ZEPHRAS_ISLE) end)
	button:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:AddLine("Zephras Isle", 1, 1, 1)
		GameTooltip:AddLine("Show Zephras Isle on the map.", nil, nil, nil, true)
		GameTooltip:Show()
	end)
	button:SetScript("OnLeave", function() GameTooltip:Hide() end)
	PC.zephrasIsleButton = button
	hooksecurefunc(WorldMapFrame, "SetMapID", update)
	WorldMapFrame:HookScript("OnShow", update)
	update()
end

local frame = CreateFrame("Frame")
frame:RegisterEvent("PLAYER_LOGIN")
frame:SetScript("OnEvent", create)
