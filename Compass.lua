-- Wayfinder: Compass.lua
-- A top-of-screen heading strip, like an FPS compass: cardinal letters scroll
-- past as you turn, and anything relevant on your CURRENT map shows up as an
-- icon at its relative bearing -- your party's shared waypoints, live party
-- member positions, quest objectives, flight masters, and your saved custom
-- POIs (bank/AH/etc). Anything on a different map than the one you're
-- standing on is hidden here (waypoints still show on the world map) --
-- cross-zone "far away" arrows are a good follow-up feature once this works.

local PC = Wayfinder
PC.Compass = PC.Compass or {}
local Compass = PC.Compass

local frame, strip, centerTick, bgTop, bgBottom, questDistanceText
local markers = {} -- cardinal letter labels, reused
local ticks = {}   -- minor/major tick marks between the labels, reused

-- Custom waypoint icons (user-provided art), saved as white alpha-masks --
-- SetVertexColor tints them, same as any other icon here -- confirmed this
-- client loads addon-bundled .png textures the same way Questie/Baganator
-- do (Interface/AddOns/<name>/<path>).
local WAYPOINT_TEXTURE_TEMP = "Interface/AddOns/Wayfinder/Textures/WaypointTemp.png"
local WAYPOINT_TEXTURE_PERMANENT = "Interface/AddOns/Wayfinder/Textures/WaypointPermanent.png"
-- Already has its own color (gold/black), unlike the waypoint icons -- no
-- white-mask conversion needed since it's never tinted per-item.
local QUEST_TEXTURE = "Interface/AddOns/Wayfinder/Textures/QuestIcon.png"

-- Cropped from the user's own in-game flight-map screenshot (the taxi
-- "boot" icon), alpha-masked but deliberately NOT flattened to pure white
-- like the waypoint icons above -- this one keeps its original shading
-- (near-black outline, light silver fill). SetVertexColor multiplies
-- against that: the near-black outline stays dark under any tint (black *
-- anything is still black), while the light fill brightens into whatever
-- color is applied -- so one texture gives a properly outlined icon in
-- both states below instead of losing the outline the way a flat white
-- mask would.
local FLIGHT_TEXTURE = "Interface/AddOns/Wayfinder/Textures/FlightPoint.png"
-- Per the user's explicit mapping: grey = already discovered, green = not
-- yet discovered (see FlightPoints.lua for how that's determined).
local FLIGHT_DISCOVERED_COLOR = { 0.78, 0.78, 0.82 }
local FLIGHT_UNDISCOVERED_COLOR = { 0.35, 1.0, 0.35 }

-- Auctioneer/Banker/Mailbox icons -- see Locations.lua for how this static
-- data was built. White alpha masks (same convention as the waypoint
-- icons), tinted plain white (no per-item color) for now.
local AUCTIONEER_TEXTURE = "Interface/AddOns/Wayfinder/Textures/AuctionHouse.png"
local AUCTIONEER_COLOR = { 0.64, 0.21, 0.93 }
local MAILBOX_TEXTURE = "Interface/AddOns/Wayfinder/Textures/Mailbox.png"
local BANK_TEXTURE = "Interface/AddOns/Wayfinder/Textures/Bank.png"
local INNKEEPER_TEXTURE = "Interface/AddOns/Wayfinder/Textures/Innkeeper.png"
local INNKEEPER_COLOR = { 0.25, 0.65, 1.0 } -- "hearthstone blue"

-- Your own corpse, while you're a ghost -- see Corpse.lua for how its
-- position is found. White alpha mask (same convention as every other
-- location icon), tinted brown to match the classic WoW map graveyard icon.
local CORPSE_TEXTURE = "Interface/AddOns/Wayfinder/Textures/Corpse.png"
local CORPSE_COLOR = { 0.55, 0.38, 0.22 }

local CARDINALS = {
	{ 0, "N" }, { 45, "NE" }, { 90, "E" }, { 135, "SE" },
	{ 180, "S" }, { 225, "SW" }, { 270, "W" }, { 315, "NW" },
}

local TICK_INTERVAL = 15 -- degrees between tick marks along the strip

local function shortestAngleDiff(a, b)
	local d = (a - b) % 360
	if d > 180 then d = d - 360 end
	return d
end

local function acquireLabel(i)
	local l = markers[i]
	if not l then
		l = strip:CreateFontString(nil, "OVERLAY", "GameFontNormal")
		markers[i] = l
	end
	return l
end

local function acquireTick(i)
	local t = ticks[i]
	if not t then
		t = strip:CreateTexture(nil, "ARTWORK")
		t:SetColorTexture(1, 1, 1, 0.8)
		ticks[i] = t
	end
	return t
end

local function headingToPixel(headingDiff, width, fov)
	-- headingDiff in [-180,180], maps to an x offset across the visible field of view.
	return (headingDiff / fov) * width
end

-- The compass strip has very little room, so for things that often come in
-- scattered multiples at the same location type (several mailboxes in one
-- city, say) we only ever show the NEAREST one of each distinct name here.
-- The full world map isn't short on room, so MapPins.lua intentionally does
-- NOT apply this -- it shows every recorded spot.
local function nearestPerName(items, px, py)
	local bestItem, bestDist = {}, {}
	for _, item in ipairs(items) do
		local key = (item.name or ""):lower()
		local dx, dy = item.position.x - px, item.position.y - py
		local d = dx * dx + dy * dy
		if not bestDist[key] or d < bestDist[key] then
			bestDist[key] = d
			bestItem[key] = item
		end
	end
	local out = {}
	for _, item in pairs(bestItem) do out[#out + 1] = item end
	return out
end

-- ---------------------------------------------------------------------------
-- Generic "icon pool that shows markers at a bearing" helper, used for every
-- category below (waypoints/party/quests/POI) so we only write the bearing
-- math and pool-recycling logic once.
-- ---------------------------------------------------------------------------

local function makePool(makeIcon)
	local pool = {}
	local function acquire(i)
		local icon = pool[i]
		if not icon then
			icon = makeIcon()
			pool[i] = icon
		end
		return icon
	end
	return pool, acquire
end

-- Real yard width/height for a map (C_Map.GetMapWorldSize, confirmed real
-- and used this exact way by QuestTogether on this client), cached per
-- uiMapID since it's static data -- no need to re-ask every frame.
local mapSizeCache = {}
local function getMapWorldSize(uiMapID)
	local cached = mapSizeCache[uiMapID]
	if cached then return cached[1], cached[2] end
	if not (C_Map and C_Map.GetMapWorldSize) then return nil, nil end
	local ok, w, h = pcall(C_Map.GetMapWorldSize, uiMapID)
	if ok and w and h and w > 0 and h > 0 then
		mapSizeCache[uiMapID] = { w, h }
		return w, h
	end
	return nil, nil
end

-- Dynamic Icons (Settings panel): dead-center is always full size/opacity
-- (whatever that category's own icon-size slider says); by the exact edge
-- of the field of view (|diff| == fov/2) an icon has eased down to
-- dynamicIconsScale/dynamicIconsFade, with a straight linear slide between
-- those two points. Must run AFTER style(icon, item) has already called
-- icon:SetSize() with that category's configured size -- icon:GetWidth()
-- at that point IS the "dead center" base size to shrink from, so this
-- works uniformly on top of every category without each one needing its
-- own falloff logic. Deliberately resizes via SetSize, NOT SetScale --
-- SetScale interprets this icon's own SetPoint offset in ITS OWN scaled
-- units, so shrinking it that way silently drags the icon off its intended
-- bearing position (worse the further from center it is); resizing leaves
-- the anchor point itself untouched.
local PORTRAIT_BORDER_PADDING = 4 -- how much wider the class-color outline is than the portrait

local function applyDynamicIcon(icon, diff, fov)
	if PC.db.options.dynamicIconsEnabled then
		local edgeFrac = math.min(1, math.abs(diff) / (fov / 2))
		local minScale = PC.db.options.dynamicIconsScale
		local minFade = PC.db.options.dynamicIconsFade
		local baseSize = icon:GetWidth()
		if baseSize and baseSize > 0 then
			local scale = 1 - edgeFrac * (1 - minScale)
			local size = baseSize * scale
			icon:SetSize(size, size)
			-- The outline has its own explicit size, so it must shrink too.
			if icon.border then
				local borderSize = (baseSize + PORTRAIT_BORDER_PADDING) * scale
				icon.border:SetSize(borderSize, borderSize)
			end
		end
		icon:SetAlpha(1 - edgeFrac * (1 - minFade))
	else
		icon:SetAlpha(1)
	end
end

-- Renders `items` (each needing a .position = {x,y}) at their bearing from
-- (px,py), hiding any pool entries left over from the last call. mapWidth/
-- mapHeight (real yards, from C_Map.GetMapWorldSize) scale the normalized
-- dx/dy before the bearing math -- without this, a non-square zone (most
-- of them) skews every bearing except the 4 cardinals, which happen to
-- cancel the distortion out (exactly why calibration via /wf facingcheck
-- at due-north alone didn't catch this). Pass 1, 1 if the size API ever
-- comes back unavailable, which just falls back to the old behavior.
local function renderBearingIcons(pool, acquire, items, px, py, heading, width, fov, yOffset, style, mapWidth, mapHeight)
	mapWidth = mapWidth or 1
	mapHeight = mapHeight or 1
	local shown = 0
	for _, item in ipairs(items) do
		local dx = (item.position.x - px) * mapWidth
		local dy = (item.position.y - py) * mapHeight
		if dx ~= 0 or dy ~= 0 then
			-- Map coordinates: +y is south. Convert to a compass bearing
			-- (0 = north, clockwise) and compare against facing.
			local bearing = math.atan2(dx, -dy) * 180 / math.pi
			if bearing < 0 then bearing = bearing + 360 end
			local diff = shortestAngleDiff(bearing, heading)
			if math.abs(diff) <= fov / 2 then
				shown = shown + 1
				local icon = acquire(shown)
				icon:ClearAllPoints()
				icon.wfDist = dx * dx + dy * dy -- for layerIcons (nearer on top)
				icon:SetPoint("CENTER", strip, "CENTER", headingToPixel(diff, width, fov), yOffset)
				if style then style(icon, item) end
				applyDynamicIcon(icon, diff, fov)
				icon:Show()
			end
		end
	end
	for i = shown + 1, #pool do pool[i]:Hide() end
end

-- A small colored swatch, no letter needed for waypoints/party (color alone
-- tells them apart -- sequential per-waypoint color, or class color for
-- party members). Quest/POI still use a one-letter label for now.
local function makeSwatchPool()
	return makePool(function()
		local icon = CreateFrame("Frame", nil, strip)
		icon:SetSize(16, 16)
		icon.bg = icon:CreateTexture(nil, "OVERLAY")
		icon.bg:SetAllPoints()
		icon.label = icon:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
		icon.label:SetAllPoints()
		return icon
	end)
end

local function showIconTooltip(self)
	if not self.tooltipText then return end
	GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
	GameTooltip:SetText(self.tooltipText)
	GameTooltip:Show()
end

local function hideIconTooltip()
	GameTooltip:Hide()
end

-- Waypoints get their own pool (not the shared swatch pool) since they're
-- the only compass icons that need mouse interaction -- shift-click to
-- remove, same as the map, plus a hover tooltip. icon.waypointId/Kind/Name
-- are set fresh each render (see updateCompass); the scripts themselves are
-- only ever set once here, at creation, and just read those fields live.
local function makeWaypointPool()
	return makePool(function()
		local icon = CreateFrame("Frame", nil, strip)
		icon:SetSize(16, 16)
		icon.bg = icon:CreateTexture(nil, "OVERLAY")
		icon.bg:SetAllPoints()
		icon.label = icon:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
		icon.label:SetAllPoints()
		icon:EnableMouse(true)
		icon:SetScript("OnEnter", showIconTooltip)
		icon:SetScript("OnLeave", hideIconTooltip)
		icon:SetScript("OnMouseUp", function(self, button)
			if button ~= "LeftButton" or not IsShiftKeyDown() then return end
			if self.waypointKind == "P" then
				StaticPopup_Show("WAYFINDER_DELETE_PERMANENT", self.waypointName, nil, self.waypointId)
			else
				PC.Waypoints.RemoveByID(self.waypointId)
			end
		end)
		return icon
	end)
end

-- Party icons get their own pool (not the shared swatch pool) since they
-- need an extra texture for the class-color outline that waypoints/quests
-- don't use, plus a hover tooltip showing the real unit tooltip (name,
-- class, level, guild, ...) via GameTooltip:SetUnit -- confirmed real and
-- used this exact way by other installed addons on this client.
local function makePartyPool()
	return makePool(function()
		local icon = CreateFrame("Frame", nil, strip)
		icon:SetSize(16, 16)
		icon.border = icon:CreateTexture(nil, "OVERLAY", nil, -1)
		icon.border:SetTexture("Interface\\CHARACTERFRAME\\TempPortraitAlphaMask")
		icon.bg = icon:CreateTexture(nil, "OVERLAY")
		icon.bg:SetAllPoints()
		icon.label = icon:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
		icon.label:SetAllPoints()
		icon:EnableMouse(true)
		icon:SetScript("OnEnter", function(self)
			if not (self.unit and UnitExists(self.unit)) then return end
			GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
			GameTooltip:SetUnit(self.unit)
			GameTooltip:Show()
		end)
		icon:SetScript("OnLeave", hideIconTooltip)
		return icon
	end)
end

-- Favorites (people outside your party sharing locations -- see
-- PartyTracker.lua): class icon or dot with a class-color ring, and a
-- name tooltip. No unit to hand GameTooltip, unlike party members.
local function makeFavPool()
	return makePool(function()
		local icon = CreateFrame("Frame", nil, strip)
		icon:SetSize(16, 16)
		icon.border = icon:CreateTexture(nil, "OVERLAY", nil, -1)
		icon.border:SetTexture("Interface\\CHARACTERFRAME\\TempPortraitAlphaMask")
		icon.bg = icon:CreateTexture(nil, "OVERLAY")
		icon.bg:SetAllPoints()
		icon:EnableMouse(true)
		icon:SetScript("OnEnter", showIconTooltip)
		icon:SetScript("OnLeave", hideIconTooltip)
		return icon
	end)
end

-- Quests get their own pool too -- a tracked quest needs a highlight square
-- behind the icon (same bigger-square-behind-a-smaller-square trick as the
-- party class-color ring, just square instead of circular since quest
-- swatches aren't masked round) -- plus a hover tooltip with the quest name.
local function makeQuestPool()
	return makePool(function()
		local icon = CreateFrame("Frame", nil, strip)
		icon:SetSize(16, 16)
		icon.highlight = icon:CreateTexture(nil, "OVERLAY", nil, -1)
		icon.highlight:SetColorTexture(1.0, 0.85, 0.1, 0.9) -- gold, same family as the real "!"/"?" icons
		icon.highlight:Hide()
		icon.bg = icon:CreateTexture(nil, "OVERLAY")
		icon.bg:SetAllPoints()
		icon.label = icon:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
		icon.label:SetAllPoints()
		icon:EnableMouse(true)
		icon:SetScript("OnEnter", showIconTooltip)
		icon:SetScript("OnLeave", hideIconTooltip)
		icon:SetScript("OnMouseUp", function(self, button)
			if not self.questID then return end
			if button == "LeftButton" then
				-- Same modern API the quest tracker itself uses to open to a
				-- quest's details (confirmed via Questie's own tracker-click
				-- code on this client) -- guarded against combat lockdown the
				-- same way Questie does it, not guessed.
				if QuestMapFrame_OpenToQuestDetails and not InCombatLockdown() then
					QuestMapFrame_OpenToQuestDetails(self.questID)
				end
			elseif button == "RightButton" then
				-- Sets (or clears, if already focused) this quest as the
				-- one super-tracked/highlighted quest -- see Quests.lua.
				PC.Quests.ToggleFocus(self.questID)
			end
		end)
		return icon
	end)
end

-- Flight points get their own (small) pool rather than the shared swatch
-- pool -- they need a hover tooltip (the full node name plus discovered
-- status), which the plain swatch pool doesn't wire up at all.
local function makeFlightPool()
	return makePool(function()
		local icon = CreateFrame("Frame", nil, strip)
		icon:SetSize(16, 16)
		icon.bg = icon:CreateTexture(nil, "OVERLAY")
		icon.bg:SetAllPoints()
		icon:EnableMouse(true)
		icon:SetScript("OnEnter", showIconTooltip)
		icon:SetScript("OnLeave", hideIconTooltip)
		return icon
	end)
end

-- Same shape as makeFlightPool -- a plain icon with a hover tooltip, no
-- special per-item state. Shared by Auctioneer/Banker/Mailbox since all
-- three are the same kind of thing (a static point of interest), unlike
-- flight points which need the extra discovered/undiscovered tint logic.
-- Auctioneer/Banker/Mailbox all share this shape -- a plain icon with a
-- hover tooltip, no special per-item state (unlike flight points, which
-- need the extra discovered/undiscovered tint logic).
local function makeLocationPool()
	return makePool(function()
		local icon = CreateFrame("Frame", nil, strip)
		icon:SetSize(16, 16)
		icon.bg = icon:CreateTexture(nil, "OVERLAY")
		icon.bg:SetAllPoints()
		icon:EnableMouse(true)
		icon:SetScript("OnEnter", showIconTooltip)
		icon:SetScript("OnLeave", hideIconTooltip)
		return icon
	end)
end

local wpPool, acquireWp = makeWaypointPool()
local partyPool, acquireParty = makePartyPool()
local favPool, acquireFav = makeFavPool()
local questPool, acquireQuest = makeQuestPool()
local flightPool, acquireFlight = makeFlightPool()
local auctioneerPool, acquireAuctioneer = makeLocationPool()
local bankPool, acquireBank = makeLocationPool()
local mailboxPool, acquireMailbox = makeLocationPool()
local innkeeperPool, acquireInnkeeper = makeLocationPool()
local corpsePool, acquireCorpse = makeLocationPool()

-- Markers from other addons (e.g. Bookworm's library books). An addon calls
-- Wayfinder.RegisterCompassProvider(name, fn); every compass update calls
-- fn(uiMapID) for the map you're standing on, which returns a list of
-- { x = 0-1, y = 0-1, texture = path, color = {r,g,b} (optional),
--   size = pixels (optional), tooltip = text (optional),
--   showDistance = true to show yards under the icon (optional),
--   creature = NPC ID to show that NPC's face instead (optional; the texture
--   shows until the face has loaded, or if it never does) }, or nil.
-- It's called every frame, so the provider should cache its answer.
local externalPool, acquireExternal = makeLocationPool()
local providers = {}
function PC.RegisterCompassProvider(name, fn)
	if type(name) == "string" and type(fn) == "function" then providers[name] = fn end
end

local poiPool, acquirePoi = makeSwatchPool()
local pingPool, acquirePing = makeSwatchPool()

-- Shared styling for the swatch-pool categories: uses a real Blizzard icon
-- when IconStyle finds one and the player has "icon" mode on, otherwise a
-- colored letter swatch in the category's configured color.
local function applyMarker(icon, kind, label, colorKey)
	local color = PC.db.options.colors[colorKey]
	local tex = PC.IconStyle.GetTexture(kind, label)
	if tex then
		icon.bg:SetTexture(tex)
		icon.bg:SetVertexColor(1, 1, 1, 1)
		icon.label:SetText("")
	else
		icon.bg:SetTexture(nil)
		icon.bg:SetColorTexture(color[1], color[2], color[3], 0.9)
		icon.label:SetText(label and label:sub(1, 1) or "")
	end
end

-- Real unit portrait (the same circular "face" render used by party/raid
-- frames, via the long-standing global SetPortraitTexture API -- confirmed
-- real and used this exact way by addons on this client) instead of a flat
-- color/letter. Falls back to the class color as a plain tint only if the
-- portrait genuinely isn't available yet (can briefly happen right as
-- someone comes into range).
local function applyPortrait(icon, unit, alpha)
	local c = PC.PartyTracker.ClassColor(unit)

	-- Class-color outline: same disc texture, a few px bigger, drawn one
	-- sublevel behind the portrait/dot so only its rim shows -- a ring,
	-- without a dedicated ring-shaped texture asset.
	if icon.border then
		icon.border:ClearAllPoints()
		icon.border:SetPoint("CENTER", icon, "CENTER")
		icon.border:SetSize(icon:GetWidth() + PORTRAIT_BORDER_PADDING, icon:GetHeight() + PORTRAIT_BORDER_PADDING)
		icon.border:SetVertexColor(c[1], c[2], c[3], alpha)
	end

	local ok = not PC.db.options.compassPartyIconDots and pcall(SetPortraitTexture, icon.bg, unit)
	if ok then
		icon.bg:SetVertexColor(1, 1, 1, alpha)
	else
		-- Real Blizzard circular disc texture (confirmed used this exact
		-- way by other installed addons), tinted via vertex color -- a
		-- round dot instead of a flat SetColorTexture square.
		icon.bg:SetTexture("Interface\\CHARACTERFRAME\\TempPortraitAlphaMask")
		icon.bg:SetVertexColor(c[1], c[2], c[3], alpha)
	end
	icon.label:SetText("")
end

-- Gap between the two background panels (ticks+letters on top, icons on
-- bottom) -- see Compass.Init's original comment for how this was tuned.
-- Kept as a fixed constant (not a setting) since it's about the split
-- between the two panels, not the compass's overall size.
local PANEL_GAP = 3

-- Both the icon row's distance below center and the letters' distance
-- below the top edge come out to exactly compassHeight * 0.25 at the
-- original hand-tuned default (64 tall, -16 offset) -- using that same
-- fraction here means a custom height keeps the same proportions/look
-- instead of icons drifting outside their panel.
function Compass.IconYOffset()
	return -(PC.db.options.compassHeight * 0.25)
end

function Compass.Refresh()
	if not frame then return end
	frame:SetShown(PC.db.options.compassEnabled)
	frame:SetSize(PC.db.options.compassWidth, PC.db.options.compassHeight)
	if centerTick then
		local c = PC.db.options.centerLineColor
		centerTick:SetColorTexture(c[1], c[2], c[3], 0.8)
		centerTick:SetSize(2, PC.db.options.compassHeight)
	end
	if bgTop and bgBottom then
		local c, a = PC.db.options.hudColor, PC.db.options.hudOpacity
		local panelHeight = (PC.db.options.compassHeight - PANEL_GAP) / 2
		bgTop:SetColorTexture(c[1], c[2], c[3], a)
		bgTop:SetHeight(panelHeight)
		bgBottom:SetColorTexture(c[1], c[2], c[3], a)
		bgBottom:SetHeight(panelHeight)
	end
end

-- CALIBRATED from /wf facingcheck: facing true north reads ~359.8/360
-- degrees (i.e. ~0, no offset at the zero-point), which combined with the
-- earlier SW-reported-as-NW result only fits a MIRROR (direction-reversed)
-- relationship, not an offset -- GetPlayerFacing() increases
-- counter-clockwise, our bearing convention increases clockwise, and they
-- happen to agree at exactly 0/north, which is why a single due-north
-- reading alone wouldn't have caught this.
-- Returns nil (instead of erroring) when the facing isn't a usable number --
-- either genuinely unavailable, or a "secret value" (the modern sandboxing
-- mechanism confirmed in heavy use across almost every addon on this
-- client). Doing arithmetic on a secret value throws every single frame --
-- previously caught by Compass.Init's pcall wrapper, but that just means a
-- silently frozen compass (one warning printed, then nothing) instead of
-- this clean "skip this frame" path.
local function facingDegrees()
	local facing = GetPlayerFacing()
	-- Secret check must come first: even an == nil test may throw on a secret.
	if issecretvalue and issecretvalue(facing) then return nil end
	if facing == nil then return nil end
	return (360 - (facing * 180 / math.pi)) % 360
end

-- Throttles the data-fetching calls (waypoint list, quest list, party
-- roster) to a few times a second instead of every single frame -- those
-- lists barely change frame to frame (a waypoint expiring, a quest turned
-- in), unlike the heading, which genuinely needs every frame for smooth
-- rotation. Mirrors what a real compass addon (CompassHUD) does -- it
-- throttles each data source the same way.
local DATA_REFRESH_INTERVAL = 0.2 -- seconds
local dataCache = {}
local function throttled(key, fetch)
	local now = GetTime()
	local entry = dataCache[key]
	if not entry or (now - entry.time) >= DATA_REFRESH_INTERVAL then
		entry = { time = now, value = fetch() }
		dataCache[key] = entry
	end
	return entry.value
end

-- Clears every bearing icon and the quest distance text. Used whenever the
-- game withholds heading or position (e.g. inside dungeons), so icons from
-- the outside world can't stay frozen on the HUD at meaningless bearings.
local ALL_ICON_POOLS = {
	wpPool, partyPool, favPool, questPool, flightPool, auctioneerPool,
	bankPool, mailboxPool, innkeeperPool, corpsePool, externalPool, poiPool, pingPool,
}
local function hideAllIcons()
	for _, pool in ipairs(ALL_ICON_POOLS) do
		for i = 1, #pool do pool[i]:Hide() end
	end
	if questDistanceText then questDistanceText:Hide() end
end

-- SAME-DIRECTION ICONS (2026-12-03): icons in the same direction still
-- overlap in the one row (the player didn't want extra rows); this only
-- decides which is drawn on top. By type first, top to bottom as listed in
-- LAYER_ORDER; within one type the nearer icon is on top. Frame levels are
-- set fresh every update, so the order follows you as you move.
local LAYER_ORDER = { -- top first
	wpPool, corpsePool, questPool, partyPool, favPool, flightPool,
	auctioneerPool, bankPool, mailboxPool, innkeeperPool, externalPool, poiPool, pingPool,
}
local LEVELS_PER_TYPE = 50 -- room for that many icons of one type

local function layerIcons()
	local base = strip:GetFrameLevel() + 1
	for rank, pool in ipairs(LAYER_ORDER) do
		local shown = {}
		for i = 1, #pool do
			if pool[i]:IsShown() then shown[#shown + 1] = pool[i] end
		end
		table.sort(shown, function(a, b) return (a.wfDist or math.huge) > (b.wfDist or math.huge) end) -- far first
		local typeBase = base + (#LAYER_ORDER - rank) * LEVELS_PER_TYPE
		for i, icon in ipairs(shown) do
			icon:SetFrameLevel(typeBase + math.min(i, LEVELS_PER_TYPE - 1))
		end
	end
end

-- Confirmed live in a party dungeon: GetPlayerFacing, map/world position (for
-- you and party) and all 53 minimap textures with Rotate Minimap on give
-- nothing usable. So show that plainly instead of a stale or empty strip.
local noHeadingText
local function showNoHeading()
	hideAllIcons()
	for i = 1, #markers do markers[i]:Hide() end
	for i = 1, #ticks do ticks[i]:Hide() end
	if centerTick then centerTick:Hide() end
	if noHeadingText then noHeadingText:Show() end
end

-- Connections outside your party: compass only when they're in your zone
-- (the map shows them anywhere). Their own size and icon style.
-- UPVALUE LIMIT: Lua lets one function use at most 60 outside locals, and
-- updateCompass is right at it (1.11.0's first build went over and the
-- whole file failed to load: no compass at all). So new parts go in their
-- own function like this one, reached through the Compass table, which
-- updateCompass already uses.
function Compass.RenderConnections(uiMapID, px, py, heading, width, fov, iconY, mapWidth, mapHeight)
	if not (PC.db.options.showFavoritesCompass and PC.Favorites) then
		for i = 1, #favPool do favPool[i]:Hide() end
		return
	end
	local items = {}
	for _, f in ipairs(throttled("favorites", PC.Favorites.GetLive)) do
		if f.uiMapID and PC.Favorites.SameZone(f.uiMapID, uiMapID) then
			local fx, fy = PC.Favorites.PositionOn(f, uiMapID)
			if fx then items[#items + 1] = { position = { x = fx, y = fy }, fav = f } end
		end
	end
	renderBearingIcons(favPool, acquireFav, items, px, py, heading, width, fov, iconY, function(icon, item)
		local sz = PC.db.options.compassFavIconSize
		icon:SetSize(sz, sz)
		PC.Favorites.StyleIcon(icon.bg, icon.border, item.fav.class, PC.db.options.compassFavIconDots, 1, sz)
		icon.tooltipText = item.fav.display .. string.format("\n|cffaaaaaa%d yd|r", math.floor(math.sqrt(icon.wfDist) + 0.5))
	end, mapWidth, mapHeight)
end

local function updateCompass()
	if not frame or not frame:IsShown() then return end
	local width = PC.db.options.compassWidth
	local fov = PC.db.options.fieldOfView
	local heading = facingDegrees()
	if not heading then -- can't compute right now -- retried next frame automatically
		showNoHeading()
		return
	end
	if noHeadingText then noHeadingText:Hide() end
	if centerTick then centerTick:Show() end
	local iconY = Compass.IconYOffset()

	-- Cardinal letters
	local lc = PC.db.options.letterColor
	local shown = 0
	for _, c in ipairs(CARDINALS) do
		local diff = shortestAngleDiff(c[1], heading)
		if math.abs(diff) <= fov / 2 then
			shown = shown + 1
			local l = acquireLabel(shown)
			l:SetText(c[2])
			l:SetTextColor(lc[1], lc[2], lc[3])
			l:ClearAllPoints()
			-- Anchored from the TOP, right below the major ticks, not
			-- dead-center -- center-anchoring left an 11px gap between the
			-- ticks and the letters, which read as "letters too low". -16
			-- (was -18) leaves a clean 4px gap to the icon row below for
			-- the two-section background split (see Compass.Init).
			l:SetPoint("TOP", strip, "TOP", headingToPixel(diff, width, fov), iconY)
			l:Show()
		end
	end
	for i = shown + 1, #markers do markers[i]:Hide() end

	-- Minor/major tick marks every TICK_INTERVAL degrees (major = taller, at
	-- the same headings as the cardinal/intercardinal labels above).
	local tc = PC.db.options.tickColor
	local ticksShown = 0
	for deg = 0, 345, TICK_INTERVAL do
		local diff = shortestAngleDiff(deg, heading)
		if math.abs(diff) <= fov / 2 then
			ticksShown = ticksShown + 1
			local t = acquireTick(ticksShown)
			local isMajor = (deg % 45 == 0)
			t:SetSize(isMajor and 2 or 1, isMajor and 14 or 7)
			t:SetColorTexture(tc[1], tc[2], tc[3], 0.8)
			t:SetAlpha(isMajor and 0.9 or 0.5)
			t:ClearAllPoints()
			t:SetPoint("TOP", strip, "TOP", headingToPixel(diff, width, fov), 0)
			t:Show()
		end
	end
	for i = ticksShown + 1, #ticks do ticks[i]:Hide() end

	-- Everything below needs the player's own position on the current map.
	local uiMapID = C_Map.GetBestMapForUnit("player")
	local myPos = uiMapID and C_Map.GetPlayerMapPosition(uiMapID, "player")
	if not (uiMapID and myPos) then
		hideAllIcons()
		return
	end
	local px, py = myPos:GetXY()
	local mapWidth, mapHeight = getMapWorldSize(uiMapID)

	-- POI/pings are still shelved (see Core.lua); quests and party are live.
	local activeWaypoints = {}
	for _, wp in ipairs(throttled("waypoints", PC.Waypoints.GetAll)) do
		if wp.uiMapID == uiMapID then
			activeWaypoints[#activeWaypoints + 1] = wp
		end
	end
	-- -16 (was -14): with letters now anchored right below the ticks
	-- instead of dead-center, the icon row needs to sit a bit lower to
	-- clear them without overlapping -- see the letter anchor's comment.
	renderBearingIcons(wpPool, acquireWp, activeWaypoints, px, py, heading, width, fov, iconY, function(icon, item)
		-- Permanent waypoints are always white; temp ones are their owner's
		-- class color (see Waypoints.ColorFor). Both kinds render at the
		-- same size now (adjustable via the small/medium/large setting --
		-- see Waypoints.CompassIconSize). Icons are reused across both kinds over
		-- time, so size/texture/color have to be set fresh each render.
		local c = PC.Waypoints.ColorFor(item)
		local sz = PC.Waypoints.CompassIconSize()
		icon:SetSize(sz, sz)
		icon.bg:SetTexture(item.kind == "P" and WAYPOINT_TEXTURE_PERMANENT or WAYPOINT_TEXTURE_TEMP)
		icon.bg:SetVertexColor(c[1], c[2], c[3], 1)
		icon.label:SetText("")

		-- For the shift-click-to-remove handler and hover tooltip (see
		-- makeWaypointPool) -- same tooltip text as the map pins.
		icon.waypointId = item.id
		icon.waypointKind = item.kind
		icon.waypointName = item.name
		icon.tooltipText = PC.Waypoints.TooltipLabel(item)
	end, mapWidth, mapHeight)

	-- Quest objectives in your CURRENT zone only -- PC.Quests.GetAll() asks
	-- Blizzard for each tracked quest's next waypoint on your current map,
	-- so a quest whose objective is elsewhere simply never appears here.
	-- Only quests Blizzard actually attached waypoint data to can show up
	-- at all (see Quests.lua) -- that's a real coverage gap, not a bug.
	if PC.db.options.showQuests then
		local activeQuests = throttled("quests", PC.Quests.GetAll)

		local focusedItem
		for _, item in ipairs(activeQuests) do
			if item.focused then
				focusedItem = item
				break
			end
		end

		-- Only relevant when the focused quest ISN'T in activeQuests at all
		-- (GetAll() filters out anything it can't resolve a position for on
		-- the CURRENT map, true both when nothing's focused and when
		-- something's focused but elsewhere -- GetFocusedOutOfZoneInfo's
		-- label disambiguates, since it's only ever non-nil when something
		-- IS actually focused). Packed into a table since throttled() only
		-- caches a single return value, not all five.
		local outOfZone
		if not focusedItem then
			outOfZone = throttled("focusedOutOfZone", function()
				local label, direction, questID, title, completed = PC.Quests.GetFocusedOutOfZoneInfo()
				return { label = label, direction = direction, questID = questID, title = title, completed = completed }
			end)
		end

		-- Which list actually gets rendered: the normal in-zone set, unless
		-- the focused quest is out-of-zone but on a known continent -- then
		-- swap in a single synthetic entry positioned to produce an exact
		-- due-west/due-east bearing (not a real coordinate -- there isn't
		-- one that means anything across separate continents -- just
		-- engineered so the existing bearing math in renderBearingIcons
		-- outputs exactly 270/90 degrees). Safe to just replace
		-- activeQuests outright here: if something's focused, GetAll()
		-- already returned ONLY that one quest (empty, since it didn't
		-- resolve), so there's nothing else in it to lose.
		local renderList = activeQuests
		if outOfZone and outOfZone.direction and mapWidth then
			local offsetX = (outOfZone.direction == "east") and 1 or -1
			renderList = { {
				questID = outOfZone.questID,
				title = outOfZone.title,
				completed = outOfZone.completed,
				focused = true,
				position = { x = px + offsetX, y = py },
			} }
		end

		renderBearingIcons(questPool, acquireQuest, renderList, px, py, heading, width, fov, iconY,
			function(icon, item)
				-- Plain size/color regardless of focused state now -- the
				-- FILTERING already does the work (see Quests.GetAll):
				-- only tracked quests show at all, or just the one focused
				-- quest if something's focused. No separate visual
				-- treatment needed on top of that. icon.highlight stays in
				-- the pool unused rather than removed, in case a visual
				-- distinction is wanted again later -- see makeQuestPool.
				local size = PC.db.options.compassQuestIconSize
				icon:SetSize(size, size)
				icon.highlight:Hide()

				if item.completed then
					-- Real Blizzard atlas for the yellow "?" turn-in marker
					-- (confirmed real via Baganator's own working code on
					-- this client, not guessed).
					icon.bg:SetAtlas("QuestTurnin")
					icon.bg:SetVertexColor(1, 1, 1, 1)
					icon.label:SetText("")
				else
					icon.bg:SetAtlas(nil)
					icon.bg:SetTexture(QUEST_TEXTURE)
					icon.bg:SetVertexColor(1, 1, 1, 1)
					icon.label:SetText("")
				end

				-- Hover tooltip and click-to-open (see makeQuestPool).
				icon.tooltipText = item.title .. (item.focused and " (focused -- right-click to unfocus)" or "\n(right-click to focus)")
				icon.questID = item.questID
			end, mapWidth, mapHeight)

		-- Distance readout for the focused quest -- same position data
		-- (px/py, mapWidth/mapHeight) already fetched above for the bearing
		-- icons, just converted to real yards via Pythagoras instead of an
		-- angle. GetAll() only ever returns the single focused quest when
		-- one is focused (see Quests.lua), so at most one entry here has
		-- focused == true. Out of zone: shows the zone/continent label
		-- text instead (computed above either way).
		if questDistanceText then
			if focusedItem and mapWidth and mapHeight then
				local dx = (focusedItem.position.x - px) * mapWidth
				local dy = (focusedItem.position.y - py) * mapHeight
				local distance = math.sqrt(dx * dx + dy * dy)
				questDistanceText:SetText(string.format("Focus Quest - %d yd", distance))
				questDistanceText:Show()
			elseif outOfZone and outOfZone.label then
				questDistanceText:SetText("Focus Quest - " .. outOfZone.label)
				questDistanceText:Show()
			else
				questDistanceText:Hide()
			end
		end
	else
		for i = 1, #questPool do questPool[i]:Hide() end
		if questDistanceText then questDistanceText:Hide() end
	end

	-- Flight points in your CURRENT zone only -- PC.FlightPoints.GetAll()
	-- already asks for your current map's nodes, so a point on a different
	-- zone simply never appears here (see FlightPoints.lua -- this is
	-- deliberate, not every known flight point on the continent).
	if PC.db.options.showFlightPathsCompass then
		local activeFlights = {}
		for _, fp in ipairs(throttled("flightpoints", PC.FlightPoints.GetAll)) do
			if fp.uiMapID == uiMapID then
				activeFlights[#activeFlights + 1] = fp
			end
		end
		renderBearingIcons(flightPool, acquireFlight, activeFlights, px, py, heading, width, fov, iconY,
			function(icon, item)
				local size = PC.db.options.compassFlightIconSize
				icon:SetSize(size, size)
				icon.bg:SetTexture(FLIGHT_TEXTURE)
				local c = item.discovered and FLIGHT_DISCOVERED_COLOR or FLIGHT_UNDISCOVERED_COLOR
				icon.bg:SetVertexColor(c[1], c[2], c[3], 1)
				icon.tooltipText = item.name .. (item.discovered and "" or " (undiscovered)")
			end, mapWidth, mapHeight)
	else
		for i = 1, #flightPool do flightPool[i]:Hide() end
	end

	-- Auction house -- zone-scoped like flight points/quests, PLUS a
	-- proximity radius (compassLocationRadius, real yards via mapWidth/
	-- mapHeight) ON TOP of that, unlike anything else on the compass. These
	-- are permanent fixtures in nearly every zone (unlike quests/waypoints,
	-- which come and go), so showing one the moment you enter a zone --
	-- same rule flight points use -- would mean it's on screen almost all
	-- the time in town zones. The world map has no such limit (see
	-- MapPins.lua) -- showing everything there is fine, there's room.
	-- Locations.lua entries are flat {x, y, uiMapID, zoneName} -- unlike
	-- waypoints/flight points, which already carry {position = {x, y}}.
	-- renderBearingIcons needs that wrapper shape, so this wraps one entry
	-- at the point it's selected rather than reshaping the static data.
	local function withPosition(loc)
		return { position = { x = loc.x, y = loc.y } }
	end

	if PC.db.options.showAuctioneerCompass then
		local radius = PC.db.options.compassLocationRadius
		local activeAH = {}
		for _, loc in ipairs(PC.Locations.GetAll("Auctioneer")) do
			if loc.uiMapID == uiMapID then
				local dx = (loc.x - px) * (mapWidth or 1)
				local dy = (loc.y - py) * (mapHeight or 1)
				if (dx * dx + dy * dy) <= (radius * radius) then
					activeAH[#activeAH + 1] = withPosition(loc)
				end
			end
		end
		renderBearingIcons(auctioneerPool, acquireAuctioneer, activeAH, px, py, heading, width, fov, iconY,
			function(icon, item)
				local size = PC.db.options.compassLocationIconSize
				icon:SetSize(size, size)
				icon.bg:SetTexture(AUCTIONEER_TEXTURE)
				icon.bg:SetVertexColor(AUCTIONEER_COLOR[1], AUCTIONEER_COLOR[2], AUCTIONEER_COLOR[3], 1)
				icon.tooltipText = "Auction House"
			end, mapWidth, mapHeight)
	else
		for i = 1, #auctioneerPool do auctioneerPool[i]:Hide() end
	end

	-- Bank -- same zone + proximity-radius rule as the auction house above.
	if PC.db.options.showBankCompass then
		local radius = PC.db.options.compassLocationRadius
		local activeBanks = {}
		for _, loc in ipairs(PC.Locations.GetAll("Banker")) do
			if loc.uiMapID == uiMapID then
				local dx = (loc.x - px) * (mapWidth or 1)
				local dy = (loc.y - py) * (mapHeight or 1)
				if (dx * dx + dy * dy) <= (radius * radius) then
					activeBanks[#activeBanks + 1] = withPosition(loc)
				end
			end
		end
		renderBearingIcons(bankPool, acquireBank, activeBanks, px, py, heading, width, fov, iconY,
			function(icon, item)
				local size = PC.db.options.compassLocationIconSize
				icon:SetSize(size, size)
				icon.bg:SetTexture(BANK_TEXTURE)
				icon.bg:SetVertexColor(1, 1, 1, 1)
				icon.tooltipText = "Bank"
			end, mapWidth, mapHeight)
	else
		for i = 1, #bankPool do bankPool[i]:Hide() end
	end

	-- Mailbox -- same zone + radius rule, but ONLY THE NEAREST one within
	-- range is shown, never all of them -- unlike the AH/bank (one per
	-- zone, so the radius filter alone is enough), a single city can have
	-- several mailboxes (Stormwind/Ironforge each have 4, see
	-- Locations.lua), and showing every one within 300y would be far
	-- worse clutter than a single stray icon.
	if PC.db.options.showMailboxCompass then
		local radius = PC.db.options.compassLocationRadius
		local nearest, nearestDistSq
		for _, loc in ipairs(PC.Locations.GetAll("Mailbox")) do
			if loc.uiMapID == uiMapID then
				local dx = (loc.x - px) * (mapWidth or 1)
				local dy = (loc.y - py) * (mapHeight or 1)
				local distSq = dx * dx + dy * dy
				if distSq <= (radius * radius) and (not nearestDistSq or distSq < nearestDistSq) then
					nearest, nearestDistSq = loc, distSq
				end
			end
		end
		renderBearingIcons(mailboxPool, acquireMailbox, nearest and { withPosition(nearest) } or {}, px, py, heading, width, fov, iconY,
			function(icon, item)
				local size = PC.db.options.compassLocationIconSize
				icon:SetSize(size, size)
				icon.bg:SetTexture(MAILBOX_TEXTURE)
				icon.bg:SetVertexColor(1, 1, 1, 1)
				icon.tooltipText = "Mailbox"
			end, mapWidth, mapHeight)
	else
		for i = 1, #mailboxPool do mailboxPool[i]:Hide() end
	end

	-- Innkeeper -- same zone + proximity-radius rule as the auction house/bank.
	if PC.db.options.showInnkeeperCompass then
		local radius = PC.db.options.compassLocationRadius
		local activeInns = {}
		for _, loc in ipairs(PC.Locations.GetAll("Innkeeper")) do
			if loc.uiMapID == uiMapID then
				local dx = (loc.x - px) * (mapWidth or 1)
				local dy = (loc.y - py) * (mapHeight or 1)
				if (dx * dx + dy * dy) <= (radius * radius) then
					activeInns[#activeInns + 1] = withPosition(loc)
				end
			end
		end
		renderBearingIcons(innkeeperPool, acquireInnkeeper, activeInns, px, py, heading, width, fov, iconY,
			function(icon, item)
				local size = PC.db.options.compassLocationIconSize
				icon:SetSize(size, size)
				icon.bg:SetTexture(INNKEEPER_TEXTURE)
				icon.bg:SetVertexColor(INNKEEPER_COLOR[1], INNKEEPER_COLOR[2], INNKEEPER_COLOR[3], 1)
				icon.tooltipText = "Innkeeper"
			end, mapWidth, mapHeight)
	else
		for i = 1, #innkeeperPool do innkeeperPool[i]:Hide() end
	end

	-- Your own corpse -- only ever relevant while you're a ghost, and only
	-- shown here when it resolves on this SAME map (see Corpse.lua -- it can
	-- resolve on a parent/continent map instead, which the world map handles
	-- fine via its own zone-scoped pin, but a precise bearing on this compass
	-- strip needs the corpse and the player on the same map).
	if PC.db.options.showCorpseCompass then
		local corpseMapID, cx, cy = PC.Corpse.GetPosition()
		local corpseList = (corpseMapID == uiMapID) and { { position = { x = cx, y = cy } } } or {}
		renderBearingIcons(corpsePool, acquireCorpse, corpseList, px, py, heading, width, fov, iconY,
			function(icon, item)
				local size = PC.db.options.compassCorpseIconSize
				icon:SetSize(size, size)
				icon.bg:SetTexture(CORPSE_TEXTURE)
				icon.bg:SetVertexColor(CORPSE_COLOR[1], CORPSE_COLOR[2], CORPSE_COLOR[3], 1)
				icon.tooltipText = "Your corpse"
			end, mapWidth, mapHeight)
	else
		for i = 1, #corpsePool do corpsePool[i]:Hide() end
	end

	-- Markers from other addons (see PC.RegisterCompassProvider).
	local externals = {}
	for _, fn in pairs(providers) do
		local ok, list = pcall(fn, uiMapID)
		if ok and type(list) == "table" then
			for _, m in ipairs(list) do
				if type(m) == "table" and m.x and m.y then
					externals[#externals + 1] = { position = { x = m.x, y = m.y }, marker = m }
				end
			end
		end
	end
	renderBearingIcons(externalPool, acquireExternal, externals, px, py, heading, width, fov, iconY,
		function(icon, item)
			local m = item.marker
			local size = m.size or PC.db.options.compassLocationIconSize
			icon:SetSize(size, size)
			icon.bg:SetTexture(m.texture or "Interface\\Icons\\INV_Misc_QuestionMark")
			local c = m.color
			icon.bg:SetVertexColor(c and c[1] or 1, c and c[2] or 1, c and c[3] or 1, 1)
			icon.tooltipText = m.tooltip
			-- creature: the NPC's face, a 3D portrait over the texture. The
			-- texture hides once the model has loaded. Pool icons are reused,
			-- so a marker without one puts the plain texture back.
			if m.creature then
				if not icon.face then
					icon.face = CreateFrame("PlayerModel", nil, icon)
					icon.face:SetAllPoints()
					icon.face:SetScript("OnModelLoaded", function(f)
						f:SetPortraitZoom(1)
						icon.bg:SetAlpha(0)
					end)
				end
				if icon.face.npc ~= m.creature or not icon.face:IsShown() then
					icon.face.npc = m.creature
					icon.bg:SetAlpha(1)
					icon.face:Show()
					icon.face:SetCreature(m.creature)
					icon.face:SetPortraitZoom(1)
				end
			elseif icon.face and icon.face:IsShown() then
				icon.face:Hide()
				icon.bg:SetAlpha(1)
			end
			-- showDistance: yards under the icon, like the focused quest's
			-- distance. renderBearingIcons has already set icon.wfDist
			-- (squared yards) before calling this.
			if m.showDistance and icon.wfDist then
				if not icon.distText then
					icon.distText = icon:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
					icon.distText:SetPoint("TOP", icon, "BOTTOM", 0, -1)
					icon.distText:SetTextColor(1, 1, 1)
				end
				icon.distText:SetText(string.format("%d yd", math.floor(math.sqrt(icon.wfDist) + 0.5)))
				icon.distText:Show()
			elseif icon.distText then
				icon.distText:Hide()
			end
		end, mapWidth, mapHeight)

	-- Live party member positions -- shown at ALL times regardless of zone or
	-- distance. Same-zone members get a precise bearing; a member in a
	-- different zone gets a bearing computed on the nearest map you both
	-- resolve a position on (usually the continent) -- coarser, but real
	-- geography, not a guess (see PartyTracker.GetCommonMapPosition). The
	-- one real ceiling: if there's truly no shared map at all (different
	-- continent, a dungeon/instance, etc.), no bearing is possible -- those
	-- members are pinned to the compass's right edge instead of hidden, so
	-- they're still always visibly present even without a direction.
	if PC.db.options.showPartyCompass then
		local partyShown, edgeShown = 0, 0
		for _, member in ipairs(throttled("party", PC.PartyTracker.GetAll)) do
			local mapID, mpx, mpy, mmx, mmy = PC.PartyTracker.GetCommonMapPosition(member.unit, member.uiMapID)
			local placed = false
			if mapID then
				-- Same aspect-ratio correction as renderBearingIcons -- this
				-- common map (often the continent when cross-zone) is just
				-- as likely to be non-square as any zone map.
				local cw, ch = getMapWorldSize(mapID)
				local dx, dy = (mmx - mpx) * (cw or 1), (mmy - mpy) * (ch or 1)
				if dx ~= 0 or dy ~= 0 then
					local bearing = math.atan2(dx, -dy) * 180 / math.pi
					if bearing < 0 then bearing = bearing + 360 end
					local diff = shortestAngleDiff(bearing, heading)
					if math.abs(diff) <= fov / 2 then
						partyShown = partyShown + 1
						local icon = acquireParty(partyShown)
						icon.unit = member.unit -- for the hover tooltip (see makePartyPool)
						icon:SetSize(PC.db.options.compassPartyIconSize, PC.db.options.compassPartyIconSize)
						icon:ClearAllPoints()
						icon.wfDist = dx * dx + dy * dy -- for layerIcons (nearer on top)
						icon:SetPoint("CENTER", strip, "CENTER", headingToPixel(diff, width, fov), iconY) -- bottom row, same as waypoints
						applyPortrait(icon, member.unit, 1)
						applyDynamicIcon(icon, diff, fov)
						icon:Show()
						placed = true
					end
				end
			end
			if not placed and mapID == nil then
				-- No bearing possible at all -- pin to the edge, dimmed, so
				-- they're still visible rather than silently missing.
				edgeShown = edgeShown + 1
				partyShown = partyShown + 1
				local icon = acquireParty(partyShown)
				icon.unit = member.unit -- for the hover tooltip (see makePartyPool)
				icon:SetSize(PC.db.options.compassPartyIconSize, PC.db.options.compassPartyIconSize)
				icon:ClearAllPoints()
				icon.wfDist = math.huge -- no bearing: under the others
				icon:SetPoint("RIGHT", strip, "RIGHT", -4, iconY - (edgeShown - 1) * 18)
				applyPortrait(icon, member.unit, 0.45)
				icon:Show()
			end
		end
		for i = partyShown + 1, #partyPool do partyPool[i]:Hide() end
	else
		for i = 1, #partyPool do partyPool[i]:Hide() end
	end

	-- Connections outside your party (see Compass.RenderConnections).
	Compass.RenderConnections(uiMapID, px, py, heading, width, fov, iconY, mapWidth, mapHeight)

	layerIcons()
end

-- /wf facingcheck -- a live test for instances, where the compass freezes
-- because facingDegrees() gets no usable number. Never compares, formats or
-- does math on a possibly-secret value: it only counts plain readable changes
-- and hands the raw value to a widget setter, which can accept secrets. The
-- on-screen arrow answers "can a widget still render the real heading here?"
local probeFrame, probeArrow

local function isSecret(v)
	return issecretvalue and issecretvalue(v) or false
end

local function describeValue(v)
	if isSecret(v) then return "SECRET" end
	if v == nil then return "nil" end
	return tostring(v)
end

-- Tracks one source across the test: last kind seen + how many plain changes.
local function sampleSource(state, v)
	if isSecret(v) then
		state.sawSecret = true
	elseif v == nil then
		state.sawNil = true
	else
		if state.last ~= nil and state.last ~= v then state.changes = state.changes + 1 end
		state.last = v
	end
end

local function sourceSummary(state)
	return string.format("plain changes=%d, nil=%s, secret=%s",
		state.changes, tostring(state.sawNil or false), tostring(state.sawSecret or false))
end

function Compass.FacingProbe()
	if probeFrame and probeFrame:IsShown() then
		print("|cff33ff99Wayfinder|r facing test is already running.")
		return
	end
	if not probeFrame then
		probeFrame = CreateFrame("Frame", nil, UIParent)
		probeFrame:SetSize(64, 64)
		probeFrame:SetPoint("CENTER", UIParent, "CENTER", 0, 160)
		probeFrame:SetFrameStrata("HIGH")
		probeArrow = probeFrame:CreateTexture(nil, "OVERLAY")
		probeArrow:SetAllPoints()
		probeArrow:SetTexture("Interface\\Minimap\\MinimapArrow")
	end

	local inInstance, instanceType = IsInInstance()
	local okFirst, first = pcall(GetPlayerFacing)
	print("|cff33ff99Wayfinder|r facing test: TURN YOUR CHARACTER for 10 seconds. Your minimap will rotate, then go back to normal.")
	print(string.format("  instance=%s (%s)  GetPlayerFacing now=%s",
		tostring(inInstance), tostring(instanceType), okFirst and describeValue(first) or "ERROR"))

	local facingState, readbackState = { changes = 0 }, { changes = 0 }
	local setterAccepted, setterRejected = 0, 0
	local remaining = 10

	-- Rotate Minimap is switched on only for the test. Restored on finish and
	-- on logout/reload, so an interrupted test can't leave it changed.
	local originalRotate = GetCVar("rotateMinimap")
	local function restoreRotate()
		if originalRotate ~= nil then
			pcall(SetCVar, "rotateMinimap", originalRotate)
			originalRotate = nil
		end
		probeFrame:UnregisterEvent("PLAYER_LOGOUT")
	end
	probeFrame:RegisterEvent("PLAYER_LOGOUT")
	probeFrame:SetScript("OnEvent", restoreRotate)
	pcall(SetCVar, "rotateMinimap", "1")

	-- Every texture on the minimap is a candidate: whichever one follows your
	-- turning (by rotation or by texture coordinates) is a usable heading.
	local candidates, seen = {}, {}
	local function addTexture(region, label)
		if region and not seen[region] and region.GetObjectType and region:GetObjectType() == "Texture" then
			seen[region] = true
			local name = region.GetDebugName and region:GetDebugName() or label
			candidates[#candidates + 1] = { region = region, name = name, rot = { changes = 0 }, coord = { changes = 0 } }
		end
	end
	local function scanFrame(parent, label, depth)
		if not parent then return end
		for i, region in ipairs({ parent:GetRegions() }) do addTexture(region, label .. "#" .. i) end
		if depth > 0 then
			for i, child in ipairs({ parent:GetChildren() }) do scanFrame(child, label .. "." .. i, depth - 1) end
		end
	end
	addTexture(_G.MinimapCompassTexture, "MinimapCompassTexture")
	pcall(scanFrame, _G.Minimap, "Minimap", 1)
	pcall(scanFrame, _G.MinimapBackdrop, "MinimapBackdrop", 1)
	pcall(scanFrame, _G.MinimapCluster, "MinimapCluster", 1)

	local function positionState(unit)
		local okMap, mapID = pcall(C_Map.GetBestMapForUnit, unit)
		local mapResult = "nil"
		if okMap and isSecret(mapID) then
			mapResult = "SECRET"
		elseif okMap and mapID then
			local okPos, pos = pcall(C_Map.GetPlayerMapPosition, mapID, unit)
			if okPos and isSecret(pos) then mapResult = "SECRET"
			elseif okPos and pos then mapResult = "yes" end
		end
		local okWorld, worldY = pcall(UnitPosition, unit)
		local worldResult = "nil"
		if okWorld and isSecret(worldY) then worldResult = "SECRET"
		elseif okWorld and worldY then worldResult = "yes" end
		return mapResult .. "/" .. worldResult
	end

	probeFrame:SetScript("OnUpdate", function(self, elapsed)
		local ok, facing = pcall(GetPlayerFacing)
		if ok then sampleSource(facingState, facing) end
		if ok and (isSecret(facing) or facing ~= nil) then
			if pcall(probeArrow.SetRotation, probeArrow, facing) then
				setterAccepted = setterAccepted + 1
				local okRead, readback = pcall(probeArrow.GetRotation, probeArrow)
				if okRead then sampleSource(readbackState, readback) end
			else
				setterRejected = setterRejected + 1
			end
		end
		for _, c in ipairs(candidates) do
			if c.region.GetRotation then
				local okRot, rotation = pcall(c.region.GetRotation, c.region)
				if okRot then sampleSource(c.rot, rotation) end
			end
			if c.region.GetTexCoord then
				local okCoord, coord = pcall(c.region.GetTexCoord, c.region)
				if okCoord then sampleSource(c.coord, coord) end
			end
		end

		remaining = remaining - elapsed
		if remaining <= 0 then
			self:SetScript("OnUpdate", nil)
			self:Hide()
			restoreRotate()
			print("|cff33ff99Wayfinder|r facing test results:")
			print("  GetPlayerFacing: " .. sourceSummary(facingState))
			print(string.format("  arrow SetRotation: accepted=%d rejected=%d", setterAccepted, setterRejected))

			local moving, secretCount = 0, 0
			for _, c in ipairs(candidates) do
				if c.rot.sawSecret or c.coord.sawSecret then secretCount = secretCount + 1 end
				if c.rot.changes > 0 or c.coord.changes > 0 then
					moving = moving + 1
					if moving <= 4 then
						print(string.format("  MOVING: %s rot=%d coord=%d", tostring(c.name), c.rot.changes, c.coord.changes))
					end
				end
			end
			print(string.format("  minimap textures: checked=%d moving=%d secret=%d", #candidates, moving, secretCount))

			local parts = { "you=" .. positionState("player") }
			for i = 1, 4 do
				local unit = "party" .. i
				if UnitExists(unit) then parts[#parts + 1] = "p" .. i .. "=" .. positionState(unit) end
			end
			print("  positions (map/world): " .. table.concat(parts, " "))
		end
	end)
	probeFrame:Show()
end

function Compass.Init()
	-- Size/height is applied below via Compass.Refresh() (from
	-- compassWidth/compassHeight, both real settings now) -- default 64
	-- tall: the bottom-row icons are 28px, centered 14px below the strip's
	-- middle -- their bottom edge sits 28px below center, which didn't fit
	-- inside the old 44px-tall (+-22) frame and overhung the background by
	-- ~6px. 64px (+-32) gives them room with a small margin.
	frame = CreateFrame("Frame", "WayfinderHUD", UIParent)
	frame:SetPoint("TOP", UIParent, "TOP", 0, -4)
	frame:SetFrameStrata("LOW")

	-- Two separate background panels instead of one continuous strip: the
	-- ticks+letters (directional heading) and the icon row (waypoints/
	-- party) are different kinds of information, so they get their own
	-- opacity panel each, with a gap of nothing between them rather than
	-- one unbroken bar. 3px gap (was 2px, +50% as asked) -- letters bottom
	-- out around y=+2 and icons start around y=-2, so a split at +-1.5
	-- sits cleanly between both without clipping either. Heights applied
	-- below via Compass.Refresh().
	bgTop = frame:CreateTexture(nil, "BACKGROUND")
	bgTop:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0)
	bgTop:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, 0)

	bgBottom = frame:CreateTexture(nil, "BACKGROUND")
	bgBottom:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 0, 0)
	bgBottom:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 0, 0)
	-- Color/opacity/height applied below via Compass.Refresh(), from saved settings.

	strip = CreateFrame("Frame", nil, frame)
	strip:SetAllPoints()

	centerTick = frame:CreateTexture(nil, "OVERLAY")
	centerTick:SetPoint("CENTER")
	centerTick:SetColorTexture(1, 1, 1, 0.8)
	-- Size applied below via Compass.Refresh().

	-- Distance to the focused quest's objective, dead center, right below
	-- the icon row (bgBottom -- "the second bar"). Only shown while a
	-- quest is actually focused (super-tracked) -- see updateCompass.
	questDistanceText = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	questDistanceText:SetPoint("TOP", bgBottom, "BOTTOM", 0, -2)
	questDistanceText:Hide()

	noHeadingText = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	noHeadingText:SetPoint("CENTER", frame, "CENTER", 0, 0)
	noHeadingText:SetText("Compass unavailable in this instance")
	noHeadingText:SetTextColor(0.8, 0.8, 0.8)
	noHeadingText:Hide()

	-- Runs every frame, not throttled: the math here (a handful of trig calls
	-- over a dozen-ish markers) is cheap, and anything coarser than ~60fps
	-- reads as visibly choppy for something tracking continuous rotation,
	-- same as why the native minimap re-rotates every frame too.
	-- Wrapped in pcall so one bad frame (e.g. a zone/instance where some
	-- map/position API behaves differently) can't silently wedge the whole
	-- compass with no visible sign of why -- by default WoW shows nothing
	-- at all for an OnUpdate error unless /console scriptErrors is on, which
	-- is exactly how this could look "frozen" with zero clues. Reports the
	-- real error once instead of guessing.
	local warnedUpdateError = false
	frame:SetScript("OnUpdate", function(self, elapsed)
		local ok, err = pcall(updateCompass)
		if not ok and not warnedUpdateError then
			warnedUpdateError = true
			print("|cffff4444Wayfinder|r compass update error (won't spam further): " .. tostring(err))
		end
	end)

	Compass.Refresh()
end
