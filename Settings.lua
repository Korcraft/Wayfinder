-- Wayfinder: Settings.lua
-- Real settings panel under Options > AddOns > Wayfinder, built with
-- Blizzard's own checkbox template (UICheckButtonTemplate) and registered
-- through the modern Settings API -- Settings.RegisterCanvasLayoutCategory
-- / Settings.RegisterAddOnCategory / Settings.OpenToCategory are confirmed
-- real and in active use on this client (Auctionator, Baganator,
-- ProfitCraft, Syndicator). The older InterfaceOptions_AddCategory is
-- deprecated and intentionally not used here.
--
-- Laid out as tabs. Every marker tab has the same shape: a Compass column
-- on the left and a Map column on the right, then one block per kind of
-- marker, each block's rows in the same order (Show, style, Icon size).
-- When one side has no such setting, a grey note fills its place so the
-- two columns stay lined up. Anything that applies to both surfaces has its
-- own separate setting per surface, not one shared toggle (see Core.lua's
-- migrateSharedPartySettings for how old shared settings carried forward).

local PC = Wayfinder
PC.Settings = PC.Settings or {}
local ModuleSettings = PC.Settings

local function PercentText(value)
	return string.format("%d%%", math.floor(value * 100 + 0.5))
end

local function PixelText(value)
	return string.format("%dpx", math.floor(value + 0.5))
end

local function YardText(value)
	return string.format("%dy", math.floor(value + 0.5))
end

-- options.charExpiry 1-4 (Privacy.lua).
local EXPIRY_TEXT = { "7 days", "15 days", "30 days", "Never" }
local function ExpiryText(value)
	return EXPIRY_TEXT[math.floor(value + 0.5)] or ""
end

-- Row helpers for the tab data below.
local function check(key, label, help) return { kind = "check", key = key, label = label, help = help } end
local function size(key, max) return { kind = "slider", key = key, label = "Icon size", min = 10, max = max, steps = max - 10, round = true } end
local function note(text) return { kind = "note", text = text } end

local TABS = {
	{
		name = "Compass",
		blocks = {
			{ title = "Compass HUD", full = {
				check("compassEnabled", "Show the compass HUD", "Shows or hides the compass strip at the top of the screen."),
				{ kind = "slider", key = "compassWidth", label = "Width", min = 250, max = 700, steps = 45, round = true },
				{ kind = "slider", key = "compassHeight", label = "Height", min = 48, max = 120, steps = 18, round = true },
				{ kind = "slider", key = "hudOpacity", label = "Background opacity", min = 0, max = 1, steps = 20 },
			} },
			{ title = "Colors", full = {
				{ kind = "color", key = "centerLineColor", label = "Center line" },
				{ kind = "color", key = "tickColor", label = "Ticks" },
				{ kind = "color", key = "letterColor", label = "Letters" },
				{ kind = "color", key = "hudColor", label = "Background" },
			} },
			{ title = "Dynamic icons", full = {
				check("dynamicIconsEnabled", "Dynamic icons",
					"Icons shrink and fade the further they are from dead-center on the compass, down to the scale/fade "
					.. "floors set by the two sliders below once an icon reaches the exact edge of the field of view."),
				{ kind = "slider", key = "dynamicIconsScale", label = "Scale at edge of HUD", min = 0, max = 1, steps = 20, dynamic = true },
				{ kind = "slider", key = "dynamicIconsFade", label = "Fade at edge of HUD", min = 0, max = 1, steps = 20, dynamic = true },
			} },
		},
	},
	{
		name = "People",
		columns = true,
		blocks = {
			{ title = "Party members",
				compass = {
					check("showPartyCompass", "Show", "Shows party members on the compass, in any zone."),
					check("compassPartyIconDots", "Class-color dots instead of portraits",
						"Shows party members as a flat class-color dot instead of their real portrait, on the compass."),
					size("compassPartyIconSize", 48),
				},
				map = {
					check("showPartyMap", "Show", "Shows party members as pins on the world map."),
					check("mapPartyIconDots", "Class-color dots instead of portraits",
						"Shows party members as a flat class-color dot instead of their real portrait, on the map."),
					size("mapPartyIconSize", 48),
				},
			},
			{ title = "Connections (outside your party)",
				compass = {
					check("showFavoritesCompass", "Show (same zone only)",
						"Shows your Wayfinder connections on the compass when they're in your zone and not in your party. "
						.. "Manage them on the Connections tab."),
					check("compassFavIconDots", "Class-color dots instead of class icons",
						"Shows connections as a flat class-color dot instead of their class icon, on the compass."),
					size("compassFavIconSize", 48),
				},
				map = {
					check("showFavoritesMap", "Show",
						"Shows your Wayfinder connections on the world map, on any map they're on. Manage them on the Connections tab."),
					check("mapFavIconDots", "Class-color dots instead of class icons",
						"Shows connections as a flat class-color dot instead of their class icon, on the map."),
					size("mapFavIconSize", 48),
				},
			},
			{ title = "Privacy (type /wf private to make the character you're on private)", full = {
				check("shareWithConnections", "Share my location with my connections",
					"When off, your connections can't see where you are: they see you online with your location "
						.. "hidden. You still see theirs. Your party always sees you. The minimap button's right-click "
					.. "switches this too."),
				check("showMinimapButton", "Minimap button",
					"A Wayfinder button on the edge of the minimap. Left-click opens these settings; right-click turns "
						.. "Share my location on or off. Its ring is green while you share, red while you're hidden. "
						.. "Drag it to move it. /wf minimap shows or hides it."),
				check("newCharsPrivate", "New characters start private",
					"A character you log into for the first time starts private: your connections can't see it until "
					.. "you share it (/wf private off on it). Characters you already have are unchanged."),
				{ kind = "slider", key = "charExpiry", label = "Forget characters not seen for", min = 1, max = 4, steps = 3,
					round = true, format = ExpiryText },
			} },
		},
	},
	{
		name = "Places",
		columns = true,
		blocks = {
			{ title = "Flight points",
				compass = {
					check("showFlightPathsCompass", "Show", "Shows flight points in your current zone on the compass -- grey boot = "
						.. "already discovered, green boot = not yet discovered."),
					size("compassFlightIconSize", 40),
				},
				map = {
					check("showFlightPathsMap", "Show", "Shows the flight points of whichever zone map you open (not continent maps) -- grey boot = "
						.. "already discovered, green boot = not yet discovered."),
					size("mapFlightIconSize", 40),
				},
			},
			{ title = "Auction houses",
				compass = { check("showAuctioneerCompass", "Show nearby", "Shows the auction house on the compass once you're "
					.. "within the show distance below -- they're in nearly every zone, so showing them zone-wide would clutter the compass.") },
				map = { check("showAuctioneerMap", "Show", "Shows the auction house on whichever zone map you open (not continent maps).") },
			},
			{ title = "Banks",
				compass = { check("showBankCompass", "Show nearby", "Shows the bank on the compass once you're within the show distance below.") },
				map = { check("showBankMap", "Show", "Shows the bank on whichever zone map you open (not continent maps).") },
			},
			{ title = "Mailboxes",
				compass = { check("showMailboxCompass", "Show the nearest", "Shows only the nearest mailbox on the compass, once you're "
					.. "within the show distance below -- some cities have several.") },
				map = { check("showMailboxMap", "Show", "Shows mailboxes on whichever zone map you open (not continent maps): the nearest one in your own zone, all of them in other zones.") },
			},
			{ title = "Innkeepers",
				compass = { check("showInnkeeperCompass", "Show nearby", "Shows the innkeeper on the compass once you're within the show distance below.") },
				map = { check("showInnkeeperMap", "Show", "Shows the innkeeper on whichever zone map you open (not continent maps).") },
			},
			{ title = "Auction house, bank, mailbox and innkeeper icons",
				compass = {
					size("compassLocationIconSize", 40),
					{ kind = "slider", key = "compassLocationRadius", label = "Show distance", min = 50, max = 1000, steps = 38, round = true, format = YardText },
				},
				map = {
					size("mapLocationIconSize", 40),
					note("The map shows them across the whole zone."),
				},
			},
		},
	},
	{
		name = "Waypoints",
		columns = true,
		blocks = {
			{ title = "Waypoints",
				compass = {
					note("Always shown in your zone."),
					size("compassIconSize", 40),
				},
				map = {
					check("showWaypointsMinimap", "Also show on the minimap", "Shows waypoints in the zone you're in on the minimap "
						.. "too. One that's off the edge sits on the rim, dimmed, pointing the way."),
					size("mapIconSize", 40),
				},
			},
			{ title = "Your corpse",
				compass = {
					check("showCorpseCompass", "Show while you're a ghost", "Points to your own corpse on the compass while you're a ghost."),
					size("compassCorpseIconSize", 40),
				},
				map = {
					check("showCorpseMap", "Show while you're a ghost", "Shows a pin for your own corpse on the world map while you're a ghost."),
					size("mapCorpseIconSize", 40),
				},
			},
		},
	},
	{
		name = "Quests",
		columns = true,
		blocks = {
			{ title = "Quest objectives",
				compass = {
					check("showQuests", "Show", "Shows a bearing icon for quests in your quest log whose objective is in your "
						.. "current zone. Only quests Blizzard attached waypoint data to can show up -- some quests never will."),
					size("compassQuestIconSize", 48),
				},
				map = {
					note("The game's own map already shows them."),
				},
			},
			{ title = "Quest tracker", full = {
				check("sortQuestsByDistance", "Sort tracked quests by distance when entering a zone",
					"When you arrive in a new zone, the quest tracker on the right re-sorts itself: that zone's quests "
					.. "first (the ones under its name in your quest log, class and other non-zone quests that are in it, plus quests for dungeons whose entrance is in "
					.. "that zone, measured to the entrance), nearest first, then the rest by distance. "
					.. "Any of that zone's quests not on the tracker get tracked; if it's full (the game allows 25), "
					.. "quests from elsewhere make room, the farthest first, and come back when you reach their zone. "
					.. "It also re-sorts when you accept a quest. "
					.. "On a flight path it waits until you land, and in combat until the fight is over. Quests the game "
					.. "gives no location for go to the bottom of their group. Inside a dungeon, that dungeon's quests go to the top "
					.. "instead (the game gives no distances there), and leaving it sorts by distance again. The "
					.. "circle-arrow button on the tracker sorts it any time, whether this is on or off. The "
					.. "check-mark button beside it puts quests ready to hand in at the top instead (tracking them all), "
					.. "nearest first, then the rest by distance."),
			} },
		},
	},
	{ name = "Connections", connections = true },
}
ModuleSettings.TABS = TABS -- PsiSettings.lua reads help texts and slider ranges from here

local ROW_SPACING = 30
local WINDOW_WIDTH, WINDOW_HEIGHT = 640, 640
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
	if ModuleSettings.UpdateMinimapButton then ModuleSettings.UpdateMinimapButton() end
end

local function ShowHelp(owner, option)
	GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
	GameTooltip:AddLine(option.tipTitle or option.label, 1, 1, 1)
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


-- ---------------------------------------------------------------------------
-- Tabs (see TABS at the top). Built twice, like Shady Business's settings:
-- into the standalone window (/wf settings) and into Options > AddOns >
-- Wayfinder. Both copies re-read every setting when shown, so they never
-- disagree. Each tab is its own scroll frame, in case a tab outgrows the
-- window. Tab buttons are PanelTopTabButtonTemplate, the one Baganator
-- uses on Forever.
-- ---------------------------------------------------------------------------
local COLUMN_X = { compass = 16, map = 300 }
local ROW_HEIGHT = { check = ROW_SPACING, slider = ROW_SPACING * 2, color = ROW_SPACING, note = ROW_SPACING }

local function buildRow(content, row, x, y)
	if row.kind == "check" then
		local box = BuildCheckbox(content, row, x, y)
		checkboxes[#checkboxes + 1] = { option = row, box = box }
		if row.key == "dynamicIconsEnabled" then box:HookScript("OnClick", updateDynamicIconSlidersEnabled) end
	elseif row.kind == "slider" then
		local slider = BuildSlider(content, row, x, y)
		if row.dynamic then dynamicIconSliders[#dynamicIconSliders + 1] = slider end
	elseif row.kind == "color" then
		BuildColorSwatch(content, row, x + 4, y - 6)
	else
		local text = content:CreateFontString(nil, "OVERLAY", "GameFontDisable")
		text:SetPoint("TOPLEFT", x + 4, y - 8)
		text:SetWidth(250)
		text:SetJustifyH("LEFT")
		text:SetText(row.text)
	end
	return ROW_HEIGHT[row.kind] or ROW_SPACING
end

local function buildTabPage(container, tab, top)
	local scroll = CreateFrame("ScrollFrame", nil, container, "UIPanelScrollFrameTemplate")
	scroll:SetPoint("TOPLEFT", container, "TOPLEFT", 0, top)
	scroll:SetPoint("BOTTOMRIGHT", container, "BOTTOMRIGHT", -27, 4)
	local content = CreateFrame("Frame", nil, scroll)
	content:SetPoint("TOPLEFT")
	content:SetWidth(scroll:GetWidth())
	scroll:SetScrollChild(content)
	scroll:SetScript("OnSizeChanged", function(self) content:SetWidth(self:GetWidth()) end)

	local y = -8
	if tab.connections then
		BuildFavoritesSection(content, y)
		return scroll
	end
	if tab.columns then
		BuildSectionHeader(content, "Compass", COLUMN_X.compass, y)
		BuildSectionHeader(content, "Map", COLUMN_X.map, y)
		y = y - 30
	end
	for _, block in ipairs(tab.blocks) do
		local title = content:CreateFontString(nil, "OVERLAY", "GameFontNormal")
		title:SetPoint("TOPLEFT", 16, y)
		title:SetText(block.title)
		local line = content:CreateTexture(nil, "ARTWORK")
		line:SetColorTexture(1, 1, 1, 0.12)
		line:SetHeight(1)
		line:SetPoint("TOPLEFT", 16, y - 16)
		line:SetPoint("RIGHT", content, "RIGHT", -16, 0)
		y = y - 22
		if block.full then
			for _, row in ipairs(block.full) do y = y - buildRow(content, row, COLUMN_X.compass, y) end
		else
			-- Compass and map rows side by side, each pair as tall as the taller one.
			for i = 1, math.max(#block.compass, #block.map) do
				local height = 0
				if block.compass[i] then
					block.compass[i].tipTitle = block.title .. " (compass)"
					height = math.max(height, buildRow(content, block.compass[i], COLUMN_X.compass, y))
				end
				if block.map[i] then
					block.map[i].tipTitle = block.title .. " (map)"
					height = math.max(height, buildRow(content, block.map[i], COLUMN_X.map, y))
				end
				y = y - height
			end
		end
		y = y - 14
	end
	content:SetHeight(-y + 16)
	return scroll
end

local function BuildPage(container, top)
	local tabs, pages = {}, {}
	local function selectTab(index)
		container.wfTab = index
		for i, button in ipairs(tabs) do
			if i == index then PanelTemplates_SelectTab(button) else PanelTemplates_DeselectTab(button) end
			pages[i]:SetShown(i == index)
		end
	end
	for i, tab in ipairs(TABS) do
		local button = CreateFrame("Button", nil, container, "PanelTopTabButtonTemplate")
		button:SetText(tab.name)
		PanelTemplates_TabResize(button, 15, nil, 70)
		if i == 1 then
			button:SetPoint("TOPLEFT", container, "TOPLEFT", 10, top)
		else
			button:SetPoint("TOPLEFT", tabs[i - 1], "TOPRIGHT", 4, 0)
		end
		button:SetScript("OnClick", function() selectTab(i) end)
		tabs[i] = button
		pages[i] = buildTabPage(container, tab, top - 36)
	end
	selectTab(1)
	container:HookScript("OnShow", function()
		syncAll()
		-- After the tab buttons' own OnShow, which may reset their look.
		C_Timer.After(0, function() selectTab(container.wfTab or 1) end)
	end)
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
	if PC.PsiSettings and PC.PsiSettings.Active() then return PC.PsiSettings.Init() end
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
	if PC.PsiSettings and PC.PsiSettings.inUse then return PC.PsiSettings.Toggle() end
	if not window then BuildWindow() end
	window:SetShown(not window:IsShown())
end

-- ---------------------------------------------------------------------------
-- Minimap button. Left-click opens the settings (whichever layout is in
-- use), right-click turns "Share my location" on/off for your connections.
-- Its ring shows that: green = shared, red = hidden. Drag it along the
-- minimap's edge; the spot is remembered. The ring is the standard minimap
-- button border, greyed out and then tinted, so it keeps the usual shape.
-- ---------------------------------------------------------------------------
local minimapButton

local function SharingOn()
	return PC.db.options.shareWithConnections ~= false
end

function ModuleSettings.UpdateMinimapButton()
	if not minimapButton then return end
	minimapButton:SetShown(PC.db.options.showMinimapButton ~= false)
	if SharingOn() then
		minimapButton.ring:SetVertexColor(0.3, 1, 0.3)
	else
		minimapButton.ring:SetVertexColor(1, 0.2, 0.2)
	end
end

local function PlaceMinimapButton()
	local angle = math.rad(PC.db.minimapAngle or 200)
	local radius = Minimap:GetWidth() / 2 + 5
	minimapButton:ClearAllPoints()
	minimapButton:SetPoint("CENTER", Minimap, "CENTER", math.cos(angle) * radius, math.sin(angle) * radius)
end

local function MinimapTooltip(self)
	GameTooltip:SetOwner(self, "ANCHOR_LEFT")
	GameTooltip:AddLine("Wayfinder", 1, 1, 1)
	if SharingOn() then
		GameTooltip:AddLine("Your connections can see your location.", 0.3, 1, 0.3, true)
	else
		GameTooltip:AddLine("Your location is hidden from your connections.", 1, 0.3, 0.3, true)
	end
	GameTooltip:AddLine("Left-click: settings", 0.8, 0.8, 0.8)
	GameTooltip:AddLine("Right-click: share location on/off", 0.8, 0.8, 0.8)
	GameTooltip:AddLine("Drag: move this button", 0.8, 0.8, 0.8)
	GameTooltip:Show()
end

function ModuleSettings.ToggleSharing()
	if not PC.db then return end
	PC.db.options.shareWithConnections = not SharingOn()
	ModuleSettings.UpdateMinimapButton()
	syncAll()
	if PC.PsiSettings and PC.PsiSettings.Sync then PC.PsiSettings.Sync() end
	print("|cff33ff99Wayfinder|r " .. (SharingOn() and "your connections can see your location again."
		or "your location is now hidden from your connections. They still see you online."))
end

function ModuleSettings.InitMinimapButton()
	if minimapButton or not Minimap then return end
	local b = CreateFrame("Button", "WayfinderMinimapButton", Minimap)
	minimapButton = b
	b:SetSize(31, 31)
	b:SetFrameStrata("MEDIUM")
	b:SetFrameLevel(Minimap:GetFrameLevel() + 8)
	b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	b:RegisterForDrag("LeftButton")
	b:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")

	local bg = b:CreateTexture(nil, "BACKGROUND")
	b.bg = bg
	bg:SetTexture(136467) -- the standard minimap button background, by file ID as LibDBIcon does
	bg:SetSize(20, 20)
	bg:SetPoint("TOPLEFT", 7, -5)

	local icon = b:CreateTexture(nil, "ARTWORK")
	b.icon = icon
	-- Wayfinder's own black-and-gold waypoint icon (round, transparent
	-- corners), filling the ring's hole. Falls back to a game icon if the
	-- file isn't found (a new file needs a full game restart to be seen).
	icon:SetTexture("Interface/AddOns/Wayfinder/Textures/MinimapIcon.png")
	if not icon:GetTexture() then icon:SetTexture("Interface\\Icons\\INV_Misc_Map_01") end
	icon:SetSize(20, 20)
	icon:SetPoint("TOPLEFT", 7, -5)

	local ring = b:CreateTexture(nil, "OVERLAY")
	ring:SetTexture(136430) -- the standard minimap button border, by file ID
	ring:SetSize(53, 53)
	ring:SetPoint("TOPLEFT")
	ring:SetDesaturated(true) -- grey first, so the tint comes out pure green/red
	b.ring = ring

	b:SetScript("OnClick", function(self, button)
		if button == "RightButton" then
			ModuleSettings.ToggleSharing()
			if GameTooltip:IsOwned(self) then MinimapTooltip(self) end
		else
			ModuleSettings.Open()
		end
	end)
	b:SetScript("OnEnter", MinimapTooltip)
	b:SetScript("OnLeave", function() GameTooltip:Hide() end)
	b:SetScript("OnDragStart", function(self)
		GameTooltip:Hide()
		self:SetScript("OnUpdate", function()
			local mx, my = Minimap:GetCenter()
			local cx, cy = GetCursorPosition()
			local scale = Minimap:GetEffectiveScale()
			PC.db.minimapAngle = math.deg(math.atan2(cy / scale - my, cx / scale - mx))
			PlaceMinimapButton()
		end)
	end)
	b:SetScript("OnDragStop", function(self) self:SetScript("OnUpdate", nil) end)

	PlaceMinimapButton()
	ModuleSettings.UpdateMinimapButton()
end

-- /wf minimaptest: what the game says about the minimap button, copyable.
function ModuleSettings.MinimapTest()
	local b = minimapButton
	local lines = { "Wayfinder minimap button test", "" }
	local function add(s) lines[#lines + 1] = s end
	if not b then
		add("No button was created (Minimap exists: " .. tostring(Minimap ~= nil) .. ")")
	else
		local function tex(t)
			local ok, v = pcall(t.GetTexture, t)
			local okF, f = pcall(t.GetTextureFileID, t)
			return string.format("texture=%s fileID=%s shown=%s visible=%s alpha=%.2f size=%.0fx%.0f layer=%s",
				tostring(ok and v), tostring(okF and f), tostring(t:IsShown()), tostring(t:IsVisible()), t:GetAlpha(),
				t:GetWidth(), t:GetHeight(), tostring((t:GetDrawLayer())))
		end
		add(string.format("button: shown=%s visible=%s alpha=%.2f effectiveAlpha=%.2f strata=%s level=%d size=%.0fx%.0f",
			tostring(b:IsShown()), tostring(b:IsVisible()), b:GetAlpha(), b:GetEffectiveAlpha(), b:GetFrameStrata(),
			b:GetFrameLevel(), b:GetWidth(), b:GetHeight()))
		local x, y = b:GetCenter()
		local mx, my = Minimap:GetCenter()
		add(string.format("position: button center %s,%s  minimap center %s,%s  minimap size %.0f  angle %s",
			tostring(x and math.floor(x)), tostring(y and math.floor(y)), tostring(mx and math.floor(mx)),
			tostring(my and math.floor(my)), Minimap:GetWidth(), tostring(PC.db.minimapAngle)))
		add("minimap: strata=" .. Minimap:GetFrameStrata() .. " level=" .. Minimap:GetFrameLevel()
			.. " parent=" .. tostring(Minimap:GetParent() and Minimap:GetParent():GetName()))
		add("background: " .. tex(b.bg))
		add("icon: " .. tex(b.icon))
		add("ring: " .. tex(b.ring))
		add("option showMinimapButton=" .. tostring(PC.db.options.showMinimapButton)
			.. " shareWithConnections=" .. tostring(PC.db.options.shareWithConnections))
	end
	-- Other addons' minimap buttons, for comparison.
	add("")
	add("Other buttons on the minimap:")
	for _, child in ipairs({ Minimap:GetChildren() }) do
		local name = child.GetName and child:GetName()
		if name and child ~= b and child:IsShown() then
			add(string.format("  %s strata=%s level=%d alpha=%.2f", name, child:GetFrameStrata(), child:GetFrameLevel(), child:GetAlpha()))
		end
	end
	PC.ShowCopyableText("Wayfinder minimap button test", table.concat(lines, "\n"))
end
