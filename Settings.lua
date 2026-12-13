-- Wayfinder: Settings.lua
-- Real settings panel under Options > AddOns > Wayfinder, built with
-- Blizzard's own checkbox template (UICheckButtonTemplate) and registered
-- through the modern Settings API -- Settings.RegisterCanvasLayoutCategory
-- / Settings.RegisterAddOnCategory / Settings.OpenToCategory are confirmed
-- real and in active use on this client (Auctionator, Baganator,
-- ProfitCraft, Syndicator). The older InterfaceOptions_AddCategory is
-- deprecated and intentionally not used here.
--
-- Laid out as two fully independent sections, Compass and Map -- anything
-- that applies to both surfaces (showing party members, portraits vs.
-- class-color dots, icon sizes) has its own separate setting per surface,
-- not one shared toggle. See Core.lua's migrateSharedPartySettings for how
-- the old shared settings carry forward for anyone upgrading.

local PC = Wayfinder
PC.Settings = PC.Settings or {}
local ModuleSettings = PC.Settings

local COMPASS_OPTIONS = {
	{ key = "compassEnabled", label = "Show the compass HUD",
		help = "Shows or hides the compass strip at the top of the screen." },
	{ key = "showPartyCompass", label = "Show party members",
		help = "Shows party members as bearing icons on the compass." },
	{ key = "compassPartyIconDots", label = "Use class-color dots instead of portraits",
		help = "Shows party members as a flat class-color dot instead of their real portrait, on the compass." },
	{ key = "showFavoritesCompass", label = "Show your connections outside your party (same zone only)",
		help = "Shows your Wayfinder connections (see Connections at the bottom) on the compass, when they're in your zone and not in your party." },
	{ key = "compassFavIconDots", label = "Connections: class-color dots instead of class icons",
		help = "Shows connections as a flat class-color dot instead of their class icon, on the compass." },
	{ key = "showQuests", label = "Show quest objectives",
		help = "Shows a bearing icon for quests in your quest log whose objective is in your current zone. "
			.. "Only quests Blizzard attached waypoint data to can show up -- some quests never will." },
	{ key = "showFlightPathsCompass", label = "Show flight points",
		help = "Shows flight points in your current zone on the compass -- grey boot = already discovered, "
			.. "green boot = not yet discovered." },
	{ key = "showAuctioneerCompass", label = "Show auction houses",
		help = "Shows the auction house on the compass, but only once you're within the location proximity "
			.. "radius (see the slider below) -- unlike other markers, these are permanent fixtures in nearly "
			.. "every zone, so showing them zone-wide would clutter the compass far more than quests/waypoints do." },
	{ key = "showBankCompass", label = "Show banks",
		help = "Shows the bank on the compass, same proximity-radius rule as the auction house." },
	{ key = "showMailboxCompass", label = "Show mailboxes",
		help = "Shows ONLY THE NEAREST mailbox on the compass once you're within the proximity radius -- some "
			.. "cities have several mailboxes, so showing all of them would be worse clutter than any other marker." },
	{ key = "showInnkeeperCompass", label = "Show innkeepers",
		help = "Shows the innkeeper on the compass, same proximity-radius rule as the auction house." },
	{ key = "showCorpseCompass", label = "Show your corpse",
		help = "Shows a bearing icon pointing to your own corpse on the compass while you're a ghost." },
	{ key = "dynamicIconsEnabled", label = "Dynamic icons",
		help = "Icons shrink and fade the further they are from dead-center on the compass, down to the scale/fade "
			.. "floors set by the two sliders below once an icon reaches the exact edge of the field of view." },
}

local MAP_OPTIONS = {
	{ key = "showWaypointsMinimap", label = "Show waypoints on the minimap",
		help = "Shows waypoints in the zone you're in on the minimap too. One that's off the edge sits on the rim, dimmed, "
			.. "pointing the way." },
	{ key = "showPartyMap", label = "Show party members",
		help = "Shows party members as pins on the world map." },
	{ key = "mapPartyIconDots", label = "Use class-color dots instead of portraits",
		help = "Shows party members as a flat class-color dot instead of their real portrait, on the map." },
	{ key = "showFavoritesMap", label = "Show your connections outside your party",
		help = "Shows your Wayfinder connections (see Connections at the bottom) on the world map, on any map they're on." },
	{ key = "mapFavIconDots", label = "Connections: class-color dots instead of class icons",
		help = "Shows connections as a flat class-color dot instead of their class icon, on the map." },
	{ key = "showFlightPathsMap", label = "Show flight points",
		help = "Shows flight points in your current zone on the world map -- grey boot = already discovered, "
			.. "green boot = not yet discovered." },
	{ key = "showAuctioneerMap", label = "Show auction houses",
		help = "Shows the auction house in your current zone on the world map." },
	{ key = "showBankMap", label = "Show banks",
		help = "Shows the bank in your current zone on the world map." },
	{ key = "showMailboxMap", label = "Show mailboxes",
		help = "Shows every mailbox in your current zone on the world map -- unlike the compass, the map has "
			.. "room to show all of them, not just the nearest." },
	{ key = "showInnkeeperMap", label = "Show innkeepers",
		help = "Shows the innkeeper in your current zone on the world map." },
	{ key = "showCorpseMap", label = "Show your corpse",
		help = "Shows a pin for your own corpse on the world map while you're a ghost." },
}

local TRACKER_OPTIONS = {
	{ key = "sortQuestsByDistance", label = "Sort tracked quests by distance when entering a zone",
		help = "When you arrive in a new zone, the quest tracker on the right re-sorts itself nearest first. "
			.. "On a flight path it waits until you land, and in combat until the fight is over. Quests the game "
			.. "gives no location for go to the bottom. The circle-arrow button on the tracker sorts it any time, "
			.. "whether this is on or off." },
}

local COMPASS_COLORS = {
	{ key = "centerLineColor", label = "Center line color" },
	{ key = "tickColor", label = "Tick color" },
	{ key = "letterColor", label = "Letter color" },
	{ key = "hudColor", label = "HUD background color" },
}

local COMPASS_SLIDERS = {
	{ key = "hudOpacity", label = "Background opacity", min = 0, max = 1, steps = 20 },
	{ key = "compassWidth", label = "Width", min = 250, max = 700, steps = 45, round = true },
	{ key = "compassHeight", label = "Height", min = 48, max = 120, steps = 18, round = true },
	{ key = "compassPartyIconSize", label = "Player icon size", min = 10, max = 48, steps = 38, round = true },
	{ key = "compassFavIconSize", label = "Connection icon size (outside your party)", min = 10, max = 48, steps = 38, round = true },
	{ key = "compassQuestIconSize", label = "Quest icon size", min = 10, max = 48, steps = 38, round = true },
	{ key = "compassFlightIconSize", label = "Flight point icon size", min = 10, max = 40, steps = 30, round = true },
	{ key = "compassLocationIconSize", label = "Auction house/bank/mailbox/innkeeper icon size", min = 10, max = 40, steps = 30, round = true },
	{ key = "compassLocationRadius", label = "Auction house/bank/mailbox/innkeeper show distance", min = 50, max = 1000, steps = 38, round = true, format = YardText },
	{ key = "compassIconSize", label = "Waypoint icon size", min = 10, max = 40, steps = 30, round = true },
	{ key = "compassCorpseIconSize", label = "Corpse icon size", min = 10, max = 40, steps = 30, round = true },
}

-- Built inline right under the "Dynamic icons" checkbox (see BuildPage),
-- not in the generic COMPASS_SLIDERS list below -- these two only make
-- sense right next to the toggle that controls them, not buried at the
-- bottom of an unrelated slider block.
local DYNAMIC_ICON_SLIDERS = {
	{ key = "dynamicIconsScale", label = "Scale at edge of HUD", min = 0, max = 1, steps = 20 },
	{ key = "dynamicIconsFade", label = "Fade at edge of HUD", min = 0, max = 1, steps = 20 },
}

local MAP_SLIDERS = {
	{ key = "mapPartyIconSize", label = "Player icon size", min = 10, max = 48, steps = 38, round = true },
	{ key = "mapFavIconSize", label = "Connection icon size (outside your party)", min = 10, max = 48, steps = 38, round = true },
	{ key = "mapFlightIconSize", label = "Flight point icon size", min = 10, max = 40, steps = 30, round = true },
	{ key = "mapLocationIconSize", label = "Auction house/bank/mailbox/innkeeper icon size", min = 10, max = 40, steps = 30, round = true },
	{ key = "mapIconSize", label = "Waypoint icon size", min = 10, max = 40, steps = 30, round = true },
	{ key = "mapCorpseIconSize", label = "Corpse icon size", min = 10, max = 40, steps = 30, round = true },
}

local ROW_SPACING = 30
local WINDOW_WIDTH, WINDOW_HEIGHT = 520, 640
-- The page is built twice (standalone window and AddOns canvas), so these
-- are plain lists covering the controls of both copies.
local checkboxes = {}      -- { option = ..., box = ... }
local colorSwatches = {}   -- functions that re-read a swatch's color
local sliderSyncs = {}     -- functions that re-read a slider's value
local dynamicIconSliders = {} -- the MinimalSliderWithSteppersTemplate frames under "Dynamic icons"
local window

local function GetValue(option)
	return PC.db.options[option.key] and true or false
end

local function SetValue(option, value)
	PC.db.options[option.key] = value
	if PC.Compass and PC.Compass.Refresh then PC.Compass.Refresh() end
	if PC.MapPins and PC.MapPins.Refresh then PC.MapPins.Refresh() end
end

local function ShowHelp(owner, option)
	GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
	GameTooltip:AddLine(option.label, 1, 1, 1)
	GameTooltip:AddLine(option.help, nil, nil, nil, true)
	GameTooltip:Show()
end

-- Blizzard's own color-swatch-plus-picker pattern (ColorSwatchTemplate +
-- ColorPickerFrame:SetupColorPickerAndShow) -- confirmed real and used this
-- exact way, including the closure-captured cancelFunc, by Baganator on
-- this client, so this isn't guessed from memory.
local function BuildColorSwatch(canvas, option, x, y)
	local label = canvas:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	label:SetPoint("TOPLEFT", x, y)
	label:SetText(option.label)

	local swatch = CreateFrame("Button", nil, canvas, "ColorSwatchTemplate")
	swatch:SetPoint("LEFT", label, "RIGHT", 10, 0)

	local function applyCurrent()
		local c = PC.db.options[option.key]
		swatch:SetColorRGB(c[1], c[2], c[3])
	end
	applyCurrent()

	swatch:SetScript("OnClick", function()
		local before = PC.db.options[option.key]
		local beforeR, beforeG, beforeB = before[1], before[2], before[3]
		local info = {}
		info.r, info.g, info.b = beforeR, beforeG, beforeB
		info.swatchFunc = function()
			local r, g, b = ColorPickerFrame:GetColorRGB()
			PC.db.options[option.key] = { r, g, b }
			swatch:SetColorRGB(r, g, b)
			if PC.Compass and PC.Compass.Refresh then PC.Compass.Refresh() end
		end
		info.cancelFunc = function()
			PC.db.options[option.key] = { beforeR, beforeG, beforeB }
			swatch:SetColorRGB(beforeR, beforeG, beforeB)
			if PC.Compass and PC.Compass.Refresh then PC.Compass.Refresh() end
		end
		ColorPickerFrame:SetupColorPickerAndShow(info)
	end)

	colorSwatches[#colorSwatches + 1] = applyCurrent
	return swatch
end

local function PercentText(value)
	return string.format("%d%%", math.floor(value * 100 + 0.5))
end

local function PixelText(value)
	return string.format("%dpx", math.floor(value + 0.5))
end

local function YardText(value)
	return string.format("%dy", math.floor(value + 0.5))
end

-- Blizzard's own slider-with-arrow-buttons template (MinimalSliderWithSteppersTemplate),
-- confirmed real and used this exact way (Init/RegisterCallback signature,
-- re-syncing with SetValue) by ProfitCraft's own working settings page on
-- this client.
local function BuildSlider(canvas, option, x, y)
	local label = canvas:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	label:SetPoint("TOPLEFT", x + 4, y - 6)
	label:SetText(option.label)

	local slider = CreateFrame("Frame", nil, canvas, "MinimalSliderWithSteppersTemplate")
	slider:SetWidth(220)
	slider:SetPoint("TOPLEFT", x + 8, y - ROW_SPACING + 4)
	local formatter = option.format or (option.round and PixelText or PercentText)
	slider:Init(PC.db.options[option.key], option.min, option.max, option.steps,
		{ [MinimalSliderWithSteppersMixin.Label.Right] = formatter })
	slider:RegisterCallback(MinimalSliderWithSteppersMixin.Event.OnValueChanged, function(_, value)
		PC.db.options[option.key] = option.round and math.floor(value + 0.5) or value
		if PC.Compass and PC.Compass.Refresh then PC.Compass.Refresh() end
	end, canvas)

	sliderSyncs[#sliderSyncs + 1] = function() slider:SetValue(PC.db.options[option.key]) end
	return slider
end

-- Greys out (rather than hides) the two Dynamic Icon sliders when the
-- toggle above them is off -- this canvas lays out every row at a fixed y
-- computed once in BuildPage, so hiding them would leave either a gap or
-- need a full reflow of everything below; disabling in place is the
-- simpler, consistent-with-the-rest-of-this-file option. .Slider/.Back/
-- .Forward + :SetAlpha() is MinimalSliderWithSteppersTemplate's own real,
-- confirmed disable pattern (QuestTogether's SetAudioSliderEnabled does
-- this exact thing on this client), not guessed.
local function updateDynamicIconSlidersEnabled()
	local enabled = PC.db.options.dynamicIconsEnabled and true or false
	for _, slider in ipairs(dynamicIconSliders) do
		slider.Slider:SetEnabled(enabled)
		slider.Back:SetEnabled(enabled)
		slider.Forward:SetEnabled(enabled)
		slider:SetAlpha(enabled and 1 or 0.5)
	end
end

local function BuildSectionHeader(parent, text, x, y)
	local header = parent:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
	header:SetPoint("TOPLEFT", x, y)
	header:SetText(text)
	return header
end

local function BuildCheckbox(canvas, option, x, y)
	local box = CreateFrame("CheckButton", nil, canvas, "UICheckButtonTemplate")
	box:SetPoint("TOPLEFT", x, y)
	box.Text:SetText(option.label)
	box.Text:SetFontObject("GameFontHighlight")
	box:SetScript("OnClick", function(self)
		SetValue(option, self:GetChecked() and true or false)
	end)
	box:SetScript("OnEnter", function(self) ShowHelp(self, option) end)
	box:SetScript("OnLeave", function() GameTooltip:Hide() end)
	return box
end

-- The page had grown past the fixed height Blizzard gives a canvas
-- category (no scrollbar, content just ran off the bottom) -- so the
-- title stays fixed on the canvas, and everything else lives in a
-- UIPanelScrollFrameTemplate's scroll child instead. Confirmed real and
-- used this exact way on this client (ForeverDungeonJournal); that same
-- addon's own comment flags that the scrollbar CHILD FIELD NAME
-- (scroll.ScrollBar vs scroll.scrollBar) differs on Forever builds, but
-- that's only needed for restyling the scrollbar, not for scrolling
-- itself to work, so it's not needed here.
--
-- Built twice, like Shady Business's settings: into the standalone window
-- (/wf settings) and into Options > AddOns > Wayfinder. Both copies re-read
-- every setting when shown, so they never disagree.
-- ---------------------------------------------------------------------------
-- Favorites: people outside your party you share locations with (see
-- PartyTracker.lua). The list grows and shrinks, so it's the last section
-- and sets the page height itself. One copy per built page.
-- ---------------------------------------------------------------------------
local favSections = {}
local FAV_ROW = 26

local function favStatusText(e)
	if e.status == "out" then return "|cffaaaaaawaiting for their answer|r" end
	if e.status == "in" then return "|cffffd100wants to add you to Wayfinder|r" end
	if not e.online then return "|cff888888offline|r" end
	if e.inGroup then return "|cff88ccffin your party|r" end
	return "|cff66ff66online|r" .. (e.where and ("|cffaaaaaa - " .. e.where .. "|r") or "")
end

local function refreshFavSection(sec)
	local entries = PC.Favorites and PC.Favorites.List() or {}
	for i, e in ipairs(entries) do
		local row = sec.rows[i]
		if not row then
			row = CreateFrame("Frame", nil, sec.content)
			row:SetSize(440, FAV_ROW - 2)
			row.text = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
			row.text:SetPoint("LEFT", 4, 0)
			row.text:SetPoint("RIGHT", -160, 0)
			row.text:SetJustifyH("LEFT")
			row.remove = CreateFrame("Button", nil, row, "UIPanelButtonTemplate")
			row.remove:SetSize(74, 22)
			row.remove:SetPoint("RIGHT", 0, 0)
			row.remove:SetScript("OnClick", function(self) PC.Favorites.Remove(self.key) end)
			row.accept = CreateFrame("Button", nil, row, "UIPanelButtonTemplate")
			row.accept:SetSize(74, 22)
			row.accept:SetPoint("RIGHT", row.remove, "LEFT", -4, 0)
			row.accept:SetText("Accept")
			row.accept:SetScript("OnClick", function(self) PC.Favorites.Accept(self.key) end)
			sec.rows[i] = row
		end
		row:ClearAllPoints()
		row:SetPoint("TOPLEFT", sec.content, "TOPLEFT", 16, sec.top - (i - 1) * FAV_ROW)
		local c = PC.Favorites.ClassColor(e.class)
		row.text:SetText(string.format("|cff%02x%02x%02x%s|r  %s", math.floor(c[1] * 255), math.floor(c[2] * 255), math.floor(c[3] * 255), e.display, favStatusText(e)))
		row.remove:SetText(e.status == "in" and "Decline" or (e.status == "out" and "Cancel" or "Remove"))
		row.remove.key = e.key
		row.accept.key = e.key
		row.accept:SetShown(e.status == "in")
		row:Show()
	end
	for i = #entries + 1, #sec.rows do sec.rows[i]:Hide() end
	sec.empty:SetShown(#entries == 0)
	sec.content:SetHeight(-sec.top + math.max(1, #entries) * FAV_ROW + 16)
end

function ModuleSettings.RefreshFavorites()
	for _, sec in ipairs(favSections) do refreshFavSection(sec) end
end

local function BuildFavoritesSection(content, y)
	BuildSectionHeader(content, "Connections", 16, y)
	y = y - 26
	local help = content:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	help:SetPoint("TOPLEFT", 16, y)
	help:SetWidth(440)
	help:SetJustifyH("LEFT")
	help:SetText("Connect with people outside your party. Right-click a player and pick Add to Wayfinder, "
		.. "or type a name below. It works both ways: once they accept, you see each other on the map anywhere, "
		.. "and on the compass when you're in the same zone. They need Wayfinder, and to be your faction "
		.. "on your ruleset (Normal, PvP, RP...). Different layers are fine. A connection covers your whole "
		.. "account: all your characters and all of theirs, whichever is online.")
	y = y - 72

	local box = CreateFrame("EditBox", nil, content, "InputBoxTemplate")
	box:SetSize(200, 22)
	box:SetPoint("TOPLEFT", 24, y)
	box:SetAutoFocus(false)
	local ask = CreateFrame("Button", nil, content, "UIPanelButtonTemplate")
	ask:SetSize(80, 22)
	ask:SetPoint("LEFT", box, "RIGHT", 8, 0)
	ask:SetText("Add")
	local function doAsk()
		local name = box:GetText():trim()
		if name ~= "" then PC.Favorites.Request(name) end
		box:SetText("")
		box:ClearFocus()
	end
	ask:SetScript("OnClick", doAsk)
	box:SetScript("OnEnterPressed", doAsk)
	box:SetScript("OnEscapePressed", box.ClearFocus)
	local hint = content:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	hint:SetPoint("LEFT", ask, "RIGHT", 8, 0)
	hint:SetText("First name and surname")
	y = y - 34

	local sec = { content = content, top = y, rows = {} }
	sec.empty = content:CreateFontString(nil, "OVERLAY", "GameFontDisable")
	sec.empty:SetPoint("TOPLEFT", 20, y - 4)
	sec.empty:SetText("Nobody yet.")
	favSections[#favSections + 1] = sec
	refreshFavSection(sec)

	-- Online/offline and zones change on their own: refresh while visible.
	local elapsed = 0
	content:HookScript("OnUpdate", function(_, dt)
		elapsed = elapsed + dt
		if elapsed >= 2 then
			elapsed = 0
			refreshFavSection(sec)
		end
	end)
end

local function syncAll()
	for _, entry in ipairs(checkboxes) do entry.box:SetChecked(GetValue(entry.option)) end
	for _, applyCurrent in ipairs(colorSwatches) do applyCurrent() end
	for _, applyCurrentSlider in ipairs(sliderSyncs) do applyCurrentSlider() end
	updateDynamicIconSlidersEnabled()
	ModuleSettings.RefreshFavorites()
end

local function BuildPage(container, scrollTop)
	local scroll = CreateFrame("ScrollFrame", nil, container, "UIPanelScrollFrameTemplate")
	scroll:SetPoint("TOPLEFT", container, "TOPLEFT", 0, scrollTop)
	scroll:SetPoint("BOTTOMRIGHT", container, "BOTTOMRIGHT", -27, 4)

	local content = CreateFrame("Frame", nil, scroll)
	content:SetPoint("TOPLEFT")
	content:SetWidth(scroll:GetWidth())
	scroll:SetScrollChild(content)
	scroll:SetScript("OnSizeChanged", function(self) content:SetWidth(self:GetWidth()) end)

	local y = -8

	BuildSectionHeader(content, "Compass", 16, y)
	y = y - 26
	for _, option in ipairs(COMPASS_OPTIONS) do
		local box = BuildCheckbox(content, option, 16, y)
		checkboxes[#checkboxes + 1] = { option = option, box = box }
		y = y - ROW_SPACING
		if option.key == "dynamicIconsEnabled" then
			-- Indented under the toggle that controls them, not buried at
			-- the bottom of the unrelated COMPASS_SLIDERS block.
			box:HookScript("OnClick", updateDynamicIconSlidersEnabled)
			for _, sliderOption in ipairs(DYNAMIC_ICON_SLIDERS) do
				local slider = BuildSlider(content, sliderOption, 32, y)
				dynamicIconSliders[#dynamicIconSliders + 1] = slider
				y = y - ROW_SPACING * 2
			end
		end
	end
	y = y - 10
	for _, option in ipairs(COMPASS_COLORS) do
		BuildColorSwatch(content, option, 16, y)
		y = y - ROW_SPACING
	end
	y = y - 10
	for _, option in ipairs(COMPASS_SLIDERS) do
		BuildSlider(content, option, 16, y)
		y = y - ROW_SPACING * 2
	end

	y = y - 18
	BuildSectionHeader(content, "Map", 16, y)
	y = y - 26
	for _, option in ipairs(MAP_OPTIONS) do
		checkboxes[#checkboxes + 1] = { option = option, box = BuildCheckbox(content, option, 16, y) }
		y = y - ROW_SPACING
	end
	y = y - 10
	for _, option in ipairs(MAP_SLIDERS) do
		BuildSlider(content, option, 16, y)
		y = y - ROW_SPACING * 2
	end

	y = y - 18
	BuildSectionHeader(content, "Quest Tracker", 16, y)
	y = y - 26
	for _, option in ipairs(TRACKER_OPTIONS) do
		checkboxes[#checkboxes + 1] = { option = option, box = BuildCheckbox(content, option, 16, y) }
		y = y - ROW_SPACING
	end

	y = y - 18
	BuildFavoritesSection(content, y)
	container:HookScript("OnShow", syncAll)
end

-- Blizzard's standard window style (ButtonFrameTemplate: portrait, title
-- bar, inset), the same one Shady Business uses on this client. Closing it
-- just closes it -- unlike Blizzard's settings panel, whose close reopens
-- the game menu.
local function BuildWindow()
	window = CreateFrame("Frame", "WayfinderSettings", UIParent, "ButtonFrameTemplate")
	window:SetSize(WINDOW_WIDTH, WINDOW_HEIGHT)
	window:SetTitle("Wayfinder")
	window:SetPortraitToAsset("Interface\\Icons\\INV_Misc_Map_01")
	window:SetPoint("CENTER")
	window:SetFrameStrata("HIGH")
	window:SetClampedToScreen(true)
	window:SetMovable(true)
	window:EnableMouse(true)
	window:RegisterForDrag("LeftButton")
	window:SetScript("OnDragStart", window.StartMoving)
	window:SetScript("OnDragStop", window.StopMovingOrSizing)
	table.insert(UISpecialFrames, "WayfinderSettings") -- Escape closes it
	window:Hide()

	local page = CreateFrame("Frame", nil, window.Inset)
	page:SetAllPoints()
	BuildPage(page, -4)
end

function ModuleSettings.Init()
	if not (Settings and Settings.RegisterCanvasLayoutCategory and Settings.RegisterAddOnCategory) then
		return
	end
	local canvas = CreateFrame("Frame", nil, UIParent)
	canvas:Hide()
	local title = canvas:CreateFontString(nil, "OVERLAY", "GameFontHighlightHuge")
	title:SetPoint("TOPLEFT", 16, -16)
	title:SetText("Wayfinder")
	BuildPage(canvas, -48)
	Settings.RegisterAddOnCategory(Settings.RegisterCanvasLayoutCategory(canvas, "Wayfinder"))
end

-- Toggles the standalone window.
function ModuleSettings.Open()
	if not PC.db then return end
	if not window then BuildWindow() end
	window:SetShown(not window:IsShown())
end
