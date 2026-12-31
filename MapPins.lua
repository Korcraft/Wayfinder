-- Wayfinder: MapPins.lua
-- Our own waypoint pin on the real Blizzard world map.
--
-- ROOT CAUSE FOUND via a real test, not another guess: a frame parented to
-- WorldMapFrame:GetCanvas() never renders on this client, even trivially
-- simple (fixed position, no coordinate math, correct strata). A frame
-- parented to WorldMapFrame ITSELF renders fine -- confirmed with two
-- identical test squares, same code, only the parent different, one
-- visible and one not. That's not a Lua error (the visible one proves this
-- file runs fine) and not a strata/positioning bug -- it's specific to the
-- canvas object on this client.
--
-- Fix: parent pins to WorldMapFrame (proven to render), but POSITION them
-- anchored relative to the canvas's edges via SetPoint's `relativeTo`
-- parameter -- which is independent of actual parent/child rendering in
-- WoW's UI system. So the pin renders (parent = WorldMapFrame) AND tracks
-- the right map location (anchored relative to the canvas).
--
-- Also DROPPED Blizzard's native C_Map.SetUserWaypoint entirely. That
-- system has its own built-in gestures (double-click sets it, shift-click
-- shares it, ctrl-click clears it) which is exactly why our own shift-click
-- never appeared to do anything -- we were fighting Blizzard's own
-- click handling for the same map, not a bug we could patch around. Now
-- that we draw our own pin, we don't touch that system at all, so there's
-- nothing left to conflict with.

local PC = Wayfinder
PC.MapPins = PC.MapPins or {}
local MapPins = PC.MapPins

-- Same icon constants as Compass.lua -- see the note there.
local WAYPOINT_TEXTURE_TEMP = "Interface/AddOns/Wayfinder/Textures/WaypointTemp.png"
local WAYPOINT_TEXTURE_PERMANENT = "Interface/AddOns/Wayfinder/Textures/WaypointPermanent.png"
local FLIGHT_TEXTURE = "Interface/AddOns/Wayfinder/Textures/FlightPoint.png"
local FLIGHT_DISCOVERED_COLOR = { 0.78, 0.78, 0.82 }
local FLIGHT_UNDISCOVERED_COLOR = { 0.35, 1.0, 0.35 }
local AUCTIONEER_TEXTURE = "Interface/AddOns/Wayfinder/Textures/AuctionHouse.png"
local AUCTIONEER_COLOR = { 0.64, 0.21, 0.93 }
local MAILBOX_TEXTURE = "Interface/AddOns/Wayfinder/Textures/Mailbox.png"
local BANK_TEXTURE = "Interface/AddOns/Wayfinder/Textures/Bank.png"
local INNKEEPER_TEXTURE = "Interface/AddOns/Wayfinder/Textures/Innkeeper.png"
local INNKEEPER_COLOR = { 0.25, 0.65, 1.0 } -- "hearthstone blue"
local CORPSE_TEXTURE = "Interface/AddOns/Wayfinder/Textures/Corpse.png"
local CORPSE_COLOR = { 0.55, 0.38, 0.22 }

-- ---------------------------------------------------------------------------
-- Rename dialog for permanent waypoints' name tags (double-click to open).
-- Built from plain Frame/EditBox/Button primitives rather than Blizzard's
-- StaticPopupDialogs -- checked this client for a genuine native
-- StaticPopupDialogs+hasEditBox usage to confirm the exact field names
-- (self.editBox vs self.EditBox etc.) and found none; every hasEditBox
-- example here turned out to be Questie's own custom dialog system, not
-- the real native one. Rather than guess at an unverified API, this uses
-- only bedrock-stable widget methods (EditBox/Button are fundamental,
-- unchanged across WoW's entire history).
-- ---------------------------------------------------------------------------

local renameDialog

local function getRenameDialog()
	if renameDialog then return renameDialog end
	local f = CreateFrame("Frame", "WayfinderRenameDialog", UIParent)
	f:SetSize(260, 100)
	f:SetPoint("CENTER")
	f:SetFrameStrata("DIALOG")
	f:SetToplevel(true)
	f:EnableMouse(true)

	local bg = f:CreateTexture(nil, "BACKGROUND")
	bg:SetAllPoints()
	bg:SetColorTexture(0.05, 0.05, 0.05, 0.95)

	local label = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	label:SetPoint("TOP", 0, -12)
	label:SetText("Rename permanent waypoint")

	local edit = CreateFrame("EditBox", nil, f)
	edit:SetSize(220, 24)
	edit:SetPoint("TOP", label, "BOTTOM", 0, -10)
	edit:SetAutoFocus(true)
	edit:SetFontObject("ChatFontNormal")
	edit:SetTextInsets(6, 6, 0, 0)
	edit:SetMaxLetters(32)
	local editBg = edit:CreateTexture(nil, "BACKGROUND")
	editBg:SetAllPoints()
	editBg:SetColorTexture(0, 0, 0, 0.6)
	f.editBox = edit

	local renameBtn = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
	renameBtn:SetSize(80, 22)
	renameBtn:SetPoint("BOTTOMLEFT", 20, 14)
	renameBtn:SetText("Rename")

	local cancelBtn = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
	cancelBtn:SetSize(80, 22)
	cancelBtn:SetPoint("BOTTOMRIGHT", -20, 14)
	cancelBtn:SetText("Cancel")

	local function doRename()
		local newName = edit:GetText()
		if f.waypointId then
			PC.Waypoints.Rename(f.waypointId, newName)
		end
		f:Hide()
	end

	renameBtn:SetScript("OnClick", doRename)
	cancelBtn:SetScript("OnClick", function() f:Hide() end)
	edit:SetScript("OnEnterPressed", doRename)
	edit:SetScript("OnEscapePressed", function() f:Hide() end)

	f:Hide()
	renameDialog = f
	return f
end

local function showRenameDialog(waypointId, currentName)
	local f = getRenameDialog()
	f.waypointId = waypointId
	f.editBox:SetText(currentName or "")
	f.editBox:HighlightText()
	f:Show()
	f.editBox:SetFocus()
end

-- ---------------------------------------------------------------------------
-- Map-click gestures -- defined first so the pin pool below can attach the
-- exact same handling to each pin frame (see the note on handleMapClick).
--   Alt + left-click    -> PERMANENT waypoint there (local to you only)
--   Shift + left-click  -> on/near one of YOUR OWN waypoints: remove it
--                          (confirms first for permanent ones -- see the
--                          StaticPopup below); anywhere else: TEMP waypoint
-- Right-click is never hooked -- that's the map's native zoom-out.
--
-- Ctrl+click was the first choice for "permanent waypoint" but Blizzard's
-- own map already does something with it natively (its own built-in
-- waypoint scheme, same reason double-click/shift-click used to conflict
-- before we dropped reliance on the native system) -- Alt+click avoids that
-- since nothing here is bound to it.
--
-- Cursor position via WorldMapFrame.ScrollContainer:GetNormalizedCursorPosition()
-- (confirmed real, used this exact way by Questie's own click code).
-- ---------------------------------------------------------------------------

StaticPopupDialogs["WAYFINDER_DELETE_PERMANENT"] = {
	text = "Delete permanent waypoint \"%s\"?",
	button1 = "Yes",
	button2 = "Cancel",
	OnAccept = function(_, id) PC.Waypoints.RemoveByID(id) end,
	timeout = 0,
	whileDead = true,
	hideOnEscape = true,
}

local function cursorToMapPosition()
	local canvas = WorldMapFrame:GetCanvas()
	if not canvas:IsMouseOver() then return nil end
	local x, y = WorldMapFrame.ScrollContainer:GetNormalizedCursorPosition()
	if type(x) ~= "number" or type(y) ~= "number" then return nil end
	return x, y
end

-- MAP CLICKS THAT ALSO NAVIGATE (2026-12-03): near a zone edge (or on a
-- continent map) the map's own left-click switches to another map on mouse
-- UP, before our OnMouseUp hook runs, so the old code read the NEW map and
-- the two clicks of a double-click landed on different maps. Fix: the map
-- and spot are recorded on mouse DOWN, before the map acts. A waypoint
-- gesture uses that record (for a double-click, the first click's), and if
-- the map moved, it's put back. Plain single clicks still navigate normally.
local pressed -- { mapID, x, y } from the last left mouse-down on the map

local function recordPress(button)
	if button ~= "LeftButton" then return end
	local mapID = WorldMapFrame:GetMapID()
	local x, y = cursorToMapPosition()
	pressed = (mapID and x) and { mapID = mapID, x = x, y = y } or nil
end

-- Back to the map the gesture was made on, if the map's own click moved it.
local function returnTo(mapID)
	if WorldMapFrame:GetMapID() ~= mapID then
		WorldMapFrame:SetMapID(mapID)
		-- The map may finish its own navigation a frame later; check again.
		C_Timer.After(0, function()
			if WorldMapFrame:IsShown() and WorldMapFrame:GetMapID() ~= mapID then WorldMapFrame:SetMapID(mapID) end
		end)
	end
end

-- The one real gesture handler, shared by BOTH the map's own OnMouseUp AND
-- each waypoint pin's OnMouseUp (see acquirePin below). Without this, a
-- click landing exactly ON a pin -- the natural way to click "this
-- waypoint" to remove it -- gets swallowed by the pin's own mouse-enabled
-- frame (needed for its tooltip) before it ever reaches the map's handler
-- underneath, since the pin renders on top of it. That's exactly why
-- shift-click silently did nothing when clicking directly on an icon.
local function handleMapClick(button)
	if button ~= "LeftButton" then return end -- right-click: untouched, native zoom-out
	local click = pressed
	pressed = nil
	if not click then return end
	local mapID, nx, ny = click.mapID, click.x, click.y

	-- No chat prints for any of these map-click actions on purpose -- the
	-- icon appearing/disappearing on the map is already the feedback; a
	-- print on every single click gets old fast. Slash commands still
	-- print confirmations (those are deliberate, typed, and infrequent).
	-- Shift+click toggles: on (or near) one of your waypoints it removes it,
	-- anywhere else it drops a temp waypoint. One click, so it works even
	-- where the map's own click navigates (zone edges), unlike double-click.
	if IsShiftKeyDown() then
		returnTo(mapID)
		local id, entry = PC.Waypoints.FindNearest(mapID, nx, ny)
		if not id then
			PC.Waypoints.AddAt(mapID, { x = nx, y = ny }, nil, nil, true)
			return
		end
		if entry.kind == "P" then
			StaticPopup_Show("WAYFINDER_DELETE_PERMANENT", entry.name, nil, id)
		else
			PC.Waypoints.RemoveByID(id)
		end
		return
	end

	if IsAltKeyDown() then
		returnTo(mapID)
		PC.Waypoints.AddAt(mapID, { x = nx, y = ny }, nil, nil, false)
		return
	end
	-- Plain clicks are left to the map (double-click no longer places a
	-- waypoint as of 2026-12-03 -- shift+click replaced it).
end

-- ---------------------------------------------------------------------------
-- Pin pool: simple frames parented to WorldMapFrame (renders), positioned
-- relative to the canvas (tracks the right map location).
-- ---------------------------------------------------------------------------

local pool = {}
local used = 0

local function acquirePin()
	used = used + 1
	local pin = pool[used]
	if not pin then
		pin = CreateFrame("Frame", nil, WorldMapFrame)
		pin:SetFrameStrata(WorldMapFrame:GetFrameStrata())
		pin:SetFrameLevel(WorldMapFrame:GetFrameLevel() + 50)
		pin:SetSize(20, 20)
		pin.bg = pin:CreateTexture(nil, "OVERLAY")
		pin.bg:SetAllPoints()
		pin:EnableMouse(true)
		pin:SetScript("OnEnter", function(self)
			GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
			GameTooltip:SetText(self.tooltipTitle or "")
			GameTooltip:Show()
		end)
		pin:SetScript("OnLeave", function() GameTooltip:Hide() end)
		-- Same click handling the map itself has -- see handleMapClick above.
		pin:SetScript("OnMouseDown", function(_, button) recordPress(button) end)
		pin:SetScript("OnMouseUp", function(_, button) handleMapClick(button) end)

		-- Name tag for permanent waypoints: a small label above the pin,
		-- double-click to rename. Parented directly to WorldMapFrame (NOT
		-- to `pin`) -- same proven-safe pattern as the pin itself, rather
		-- than assuming a grandchild of WorldMapFrame (nameTag -> pin ->
		-- WorldMapFrame) would render the same way we haven't tested that.
		-- Only shown for permanent waypoints; Refresh() below toggles it.
		local nameTag = CreateFrame("Frame", nil, WorldMapFrame)
		nameTag:SetFrameStrata(WorldMapFrame:GetFrameStrata())
		nameTag:SetFrameLevel(WorldMapFrame:GetFrameLevel() + 51)
		nameTag:SetSize(120, 16)
		nameTag.bg = nameTag:CreateTexture(nil, "BACKGROUND")
		nameTag.bg:SetAllPoints()
		nameTag.bg:SetColorTexture(0, 0, 0, 0.6)
		nameTag.text = nameTag:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
		nameTag.text:SetAllPoints()
		nameTag:EnableMouse(true)
		nameTag.lastClick = -1
		nameTag:SetScript("OnMouseUp", function(self, button)
			if button ~= "LeftButton" then return end
			local now = GetTime()
			if self.lastClick > 0 and (now - self.lastClick) < 0.4 then
				self.lastClick = -1
				showRenameDialog(self.waypointId, self.text:GetText())
			else
				self.lastClick = now
			end
		end)
		pin.nameTag = nameTag
		pool[used] = pin
	end
	pin:Show()
	return pin
end

local function releaseUnused()
	for i = used + 1, #pool do
		pool[i]:Hide()
		pool[i].nameTag:Hide()
	end
end

-- ---------------------------------------------------------------------------
-- Party member portraits on the map -- same proven pattern as the waypoint
-- pins above (parented to WorldMapFrame, positioned relative to the canvas),
-- same real-portrait technique as the compass (SetPortraitTexture).
-- ---------------------------------------------------------------------------

local partyPinPool = {}
local partyPinUsed = 0

local function acquirePartyPin()
	partyPinUsed = partyPinUsed + 1
	local pin = partyPinPool[partyPinUsed]
	if not pin then
		pin = CreateFrame("Frame", nil, WorldMapFrame)
		pin:SetFrameStrata(WorldMapFrame:GetFrameStrata())
		pin:SetFrameLevel(WorldMapFrame:GetFrameLevel() + 50)
		pin:SetSize(28, 28) -- placeholder -- real size set every refresh from mapPartyIconSize
		-- Class-color outline: the same circular disc texture, a few px
		-- bigger, drawn one sublevel behind the portrait/dot so only its
		-- rim peeks out around the edge -- a ring, without needing a
		-- dedicated ring-shaped texture asset.
		pin.border = pin:CreateTexture(nil, "OVERLAY", nil, -1)
		pin.border:SetTexture("Interface\\CHARACTERFRAME\\TempPortraitAlphaMask")
		pin.bg = pin:CreateTexture(nil, "OVERLAY")
		pin.bg:SetAllPoints()
		pin:EnableMouse(true)
		pin:SetScript("OnEnter", function(self)
			GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
			GameTooltip:SetText(self.tooltipTitle or "")
			GameTooltip:Show()
		end)
		pin:SetScript("OnLeave", function() GameTooltip:Hide() end)
		partyPinPool[partyPinUsed] = pin
	end
	pin:Show()
	return pin
end

local function releasePartyPinsUnused()
	for i = partyPinUsed + 1, #partyPinPool do partyPinPool[i]:Hide() end
end

-- ---------------------------------------------------------------------------
-- Flight point pins -- same proven WorldMapFrame-parented pattern, no click
-- gesture (just a hover tooltip with the node name + discovered status).
-- ---------------------------------------------------------------------------

-- Where a service icon is drawn. /wf maplayers (2026-12-31) showed why
-- frame levels alone couldn't put them under quest icons: the map draws
-- everything in its scroll area (tiles at 2002, quest icons 2741+) as one
-- layer at level 2 next to WorldMapFrame's own children, so a pin on
-- WorldMapFrame at 51 is always on top. (That's also why the canvas pins
-- once looked invisible: a canvas child at level ~51 sits under the map
-- tiles at 2002.) So:
-- level given: the pin goes INSIDE the scroll area (parent = canvas) at
-- that level, scaled so it keeps its size in WorldMapFrame units.
-- level nil: the old way, on WorldMapFrame above the whole map.
local function setPinLayer(pin, level)
	if level then
		local canvas = WorldMapFrame:GetCanvas()
		if pin:GetParent() ~= canvas then pin:SetParent(canvas) end
		local s = WorldMapFrame:GetEffectiveScale() / canvas:GetEffectiveScale()
		if math.abs(pin:GetScale() - s) > 0.0001 then pin:SetScale(s) end
	else
		if pin:GetParent() ~= WorldMapFrame then pin:SetParent(WorldMapFrame) end
		if pin:GetScale() ~= 1 then pin:SetScale(1) end
		level = WorldMapFrame:GetFrameLevel() + 50
	end
	if pin:GetFrameLevel() ~= level then pin:SetFrameLevel(level) end
end

local flightPinPool = {}
local flightPinUsed = 0

local function acquireFlightPin(level)
	flightPinUsed = flightPinUsed + 1
	local pin = flightPinPool[flightPinUsed]
	if not pin then
		pin = CreateFrame("Frame", nil, WorldMapFrame)
		pin:SetFrameStrata(WorldMapFrame:GetFrameStrata())
		pin:SetFrameLevel(WorldMapFrame:GetFrameLevel() + 50)
		pin:SetSize(20, 20)
		pin.bg = pin:CreateTexture(nil, "OVERLAY")
		pin.bg:SetAllPoints()
		pin:EnableMouse(true)
		pin:SetScript("OnEnter", function(self)
			GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
			GameTooltip:SetText(self.tooltipTitle or "")
			GameTooltip:Show()
		end)
		pin:SetScript("OnLeave", function() GameTooltip:Hide() end)
		flightPinPool[flightPinUsed] = pin
	end
	setPinLayer(pin, level)
	pin:Show()
	return pin
end

local function releaseFlightPinsUnused()
	for i = flightPinUsed + 1, #flightPinPool do flightPinPool[i]:Hide() end
end

-- ---------------------------------------------------------------------------
-- Auction house / bank / mailbox pins -- same shape as the flight pin pool
-- above (no click gesture, just a hover tooltip), shared since all three
-- are the same kind of thing (a static point of interest). One shared pool
-- function, separate pool INSTANCES per category below so each can be
-- shown/hidden independently.
-- ---------------------------------------------------------------------------

-- Returns (beginPass, acquire, endPass) -- beginPass zeroes the used-count
-- for a fresh render pass, acquire grabs the next pin (creating one if the
-- pool's run dry), endPass hides whatever's left over from last time. Same
-- explicit begin/acquire/end shape as the flight pin pool above, just
-- closure-based instead of module-level locals so this can be instantiated
-- once per category (Auctioneer/Banker/Mailbox) without copy-pasting the
-- whole pool.
local function makeLocationPinPool()
	local pool, used = {}, 0
	local function beginPass() used = 0 end
	local function acquire(level)
		used = used + 1
		local pin = pool[used]
		if not pin then
			pin = CreateFrame("Frame", nil, WorldMapFrame)
			pin:SetFrameStrata(WorldMapFrame:GetFrameStrata())
			pin:SetFrameLevel(WorldMapFrame:GetFrameLevel() + 50)
			pin:SetSize(18, 18)
			pin.bg = pin:CreateTexture(nil, "OVERLAY")
			pin.bg:SetAllPoints()
			pin:EnableMouse(true)
			pin:SetScript("OnEnter", function(self)
				GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
				GameTooltip:SetText(self.tooltipTitle or "")
				GameTooltip:Show()
			end)
			pin:SetScript("OnLeave", function() GameTooltip:Hide() end)
			pool[used] = pin
		end
		setPinLayer(pin, level)
		pin:Show()
		return pin
	end
	local function endPass()
		for i = used + 1, #pool do pool[i]:Hide() end
	end
	return beginPass, acquire, endPass
end

local beginAuctioneerPins, acquireAuctioneerPin, endAuctioneerPins = makeLocationPinPool()
local beginBankPins, acquireBankPin, endBankPins = makeLocationPinPool()
local beginMailboxPins, acquireMailboxPin, endMailboxPins = makeLocationPinPool()
local beginInnkeeperPins, acquireInnkeeperPin, endInnkeeperPins = makeLocationPinPool()
local beginCorpsePins, acquireCorpsePin, endCorpsePins = makeLocationPinPool()

local function placePin(pin, canvas, width, height, x, y)
	pin:ClearAllPoints()
	-- relativeTo = canvas (tracks the right map location); parent is
	-- WorldMapFrame, or the canvas for service icons (see setPinLayer) --
	-- either way the offset is converted into the pin's own scale below.
	--
	-- CALIBRATED from a real screenshot: the pin was consistently landing
	-- at ~62% of the distance from the canvas's corner to the actual click,
	-- the same ratio on both axes -- a uniform shrink-toward-the-corner,
	-- not a fixed offset. That's the signature of a SetPoint offset given
	-- in the wrong frame's scale: our offset (x*width) is measured in the
	-- canvas's own pixel units, but since the pin is parented to
	-- WorldMapFrame (not the canvas), WoW interprets that offset using
	-- WorldMapFrame's effective scale instead. If the canvas has a
	-- different effective scale than WorldMapFrame (plausible if it scales
	-- itself for zooming), that mismatch shrinks/grows the offset by
	-- exactly their scale ratio -- so convert through it explicitly.
	local scale = canvas:GetEffectiveScale() / pin:GetEffectiveScale()
	pin:SetPoint("CENTER", canvas, "TOPLEFT", x * width * scale, -y * height * scale)
end

-- Service icons (flight points, auction house, bank, mailbox, inn) sit
-- just UNDER the game's own quest icons (objectives, turn-ins), inside the
-- map's scroll area (see setPinLayer). Level: one below the lowest shown
-- quest pin, but above the map tiles, fog and quest areas. No quest pins
-- shown: just above those. Nothing readable: nil, the old way.
-- Waypoints, party members and your corpse stay on top of everything.
-- Read from the map's pin pools (EnumerateAllPins doesn't exist here).
local function scanMapLayers()
	local questLow, baseHigh
	if type(WorldMapFrame.pinPools) ~= "table" then return end
	for template, pool in pairs(WorldMapFrame.pinPools) do
		local t = string.lower(tostring(template))
		local isQuest = t:find("quest", 1, true) and not t:find("blob", 1, true)
		local isBase = t:find("exploration", 1, true) or t:find("fog", 1, true)
			or t:find("blob", 1, true) or t:find("highlight", 1, true)
		if (isQuest or isBase) and type(pool) == "table" and pool.EnumerateActive then
			for pin in pool:EnumerateActive() do
				if pin:IsShown() then
					local lvl = pin:GetFrameLevel()
					if isQuest then
						if not questLow or lvl < questLow then questLow = lvl end
					elseif not baseHigh or lvl > baseHigh then
						baseHigh = lvl
					end
				end
			end
		end
	end
	return questLow, baseHigh
end

local function serviceLevel()
	local ok, questLow, baseHigh = pcall(scanMapLayers)
	if not ok then return nil end
	if not questLow then return baseHigh and (baseHigh + 1) or nil end
	local level = questLow - 1
	if baseHigh and level <= baseHigh then return nil end
	return level
end

-- /wf maplayers: test window listing what's drawn on the open map, by pin
-- template, with frame levels and strata, plus the level we'd use.
function MapPins.LayerTest()
	local lines = {}
	if not (WorldMapFrame and WorldMapFrame:IsShown()) then
		PC.ShowCopyableText("Wayfinder map layers test", "Open the world map first, then run /wf maplayers again.")
		return
	end
	table.insert(lines, "map " .. tostring(WorldMapFrame:GetMapID()) .. "  WorldMapFrame strata=" .. WorldMapFrame:GetFrameStrata()
		.. " level=" .. WorldMapFrame:GetFrameLevel())
	local canvas = WorldMapFrame:GetCanvas()
	table.insert(lines, "canvas strata=" .. canvas:GetFrameStrata() .. " level=" .. canvas:GetFrameLevel())
	-- Pin-related fields the map object carries on this client.
	local fields = {}
	for k, v in pairs(WorldMapFrame) do
		if type(k) == "string" and (k:lower():find("pin", 1, true) or k:lower():find("provider", 1, true)) then
			table.insert(fields, k .. "=" .. type(v))
		end
	end
	table.sort(fields)
	table.insert(lines, "map fields: " .. (#fields > 0 and table.concat(fields, ", ") or "none"))
	if type(WorldMapFrame.pinPools) == "table" then
		for t, pool in pairs(WorldMapFrame.pinPools) do
			local n = 0
			if type(pool) == "table" and pool.EnumerateActive then
				for _ in pool:EnumerateActive() do n = n + 1 end
			end
			table.insert(lines, "  pool " .. tostring(t) .. " active=" .. n)
		end
	end

	-- Every shown frame under the map, grouped by where it sits and what
	-- texture it shows, with its frame level range. Our own pins included
	-- (the service icons show up with their Wayfinder texture paths).
	local groups, order = {}, {}
	local function texOf(f)
		for _, r in ipairs({ f:GetRegions() }) do
			if r.GetTexture and r:IsShown() then
				local ok, t = pcall(r.GetTexture, r)
				if ok and t then return tostring(t) end
			end
		end
		return "-"
	end
	local function walk(f, path, depth)
		if depth > 7 then return end
		for _, c in ipairs({ f:GetChildren() }) do
			if c:IsShown() then
				local name = c:GetName() or c:GetObjectType()
				local key = path .. ">" .. name .. "  tex=" .. texOf(c) .. "  strata=" .. c:GetFrameStrata()
				local g = groups[key]
				if not g then g = { n = 0 }; groups[key] = g; table.insert(order, key) end
				g.n = g.n + 1
				local l = c:GetFrameLevel()
				g.lo = math.min(g.lo or l, l); g.hi = math.max(g.hi or l, l)
				if not (c:GetName() and c:GetName():find("^DropDownList")) then
					walk(c, path .. ">" .. name, depth + 1)
				end
			end
		end
	end
	walk(WorldMapFrame, "W", 1)
	table.insert(lines, "")
	table.insert(lines, "shown frames (count, levels):")
	for i, key in ipairs(order) do
		if i > 250 then table.insert(lines, "... " .. (#order - 250) .. " more"); break end
		local g = groups[key]
		table.insert(lines, string.format("  x%d  L%d-%d  %s", g.n, g.lo, g.hi, key))
	end
	table.insert(lines, "")
	local ok, q, b = pcall(scanMapLayers)
	table.insert(lines, "lowest quest level=" .. tostring(q) .. "  highest exploration level=" .. tostring(b)
		.. (ok and "" or ("  ERROR " .. tostring(q))))
	local lvl = serviceLevel()
	table.insert(lines, "service icons: " .. (lvl and ("inside the map at level " .. lvl) or ("above the map at level " .. (WorldMapFrame:GetFrameLevel() + 50))))
	PC.ShowCopyableText("Wayfinder map layers test", table.concat(lines, "\n"))
end

function MapPins.Refresh()
	if not (WorldMapFrame and WorldMapFrame:IsShown()) then return end
	local shownMapID = WorldMapFrame:GetMapID()
	if not shownMapID then return end

	local canvas = WorldMapFrame:GetCanvas()
	local width, height = canvas:GetWidth(), canvas:GetHeight()
	local svc = serviceLevel()

	-- Player's own position on the CURRENTLY SHOWN map, if they're actually
	-- standing on it -- used by the mailbox nearest-only filter below. Only
	-- meaningful when shownMapID is the zone you're in; if you're browsing
	-- a different zone's map, myX stays nil and that filter falls back to
	-- showing every mailbox in it instead (there's no "nearest" to compute
	-- without a real player position on that same map).
	local myX, myY, myMapWidth, myMapHeight
	local okMyPos, myPos = pcall(C_Map.GetPlayerMapPosition, shownMapID, "player")
	if okMyPos and myPos then myX, myY = myPos:GetXY() end
	local okMySize, mySizeW, mySizeH = pcall(C_Map.GetMapWorldSize, shownMapID)
	if okMySize then myMapWidth, myMapHeight = mySizeW, mySizeH end

	used = 0
	for _, wp in ipairs(PC.Waypoints.GetAll()) do
		if wp.uiMapID == shownMapID then
			local pin = acquirePin()
			-- Pins are reused across both kinds over time (the pool doesn't
			-- dedicate a frame to one kind forever), so size has to be set
			-- fresh each refresh, not just once at creation. Both kinds
			-- render at the same size now, adjustable via the
			-- small/medium/large setting (see Waypoints.MapIconSize).
			local sz = PC.Waypoints.MapIconSize()
			pin:SetSize(sz, sz)
			placePin(pin, canvas, width, height, wp.position.x, wp.position.y)
			pin.tooltipTitle = PC.Waypoints.TooltipLabel(wp)
			local c = PC.Waypoints.ColorFor(wp)
			pin.bg:SetTexture(wp.kind == "P" and WAYPOINT_TEXTURE_PERMANENT or WAYPOINT_TEXTURE_TEMP)
			pin.bg:SetVertexColor(c[1], c[2], c[3], 1)

			if wp.kind == "P" then
				pin.nameTag:ClearAllPoints()
				pin.nameTag:SetPoint("BOTTOM", pin, "TOP", 0, 2)
				pin.nameTag.text:SetText(wp.name)
				pin.nameTag.waypointId = wp.id
				pin.nameTag:Show()
			else
				pin.nameTag:Hide()
			end
		end
	end
	releaseUnused()

	-- Party member portraits -- same-map only (unlike the compass, a map
	-- view can only ever show what's on the map currently open; there's no
	-- sensible "edge pin" equivalent for a different zone here). Gated by
	-- its own setting, independent of the compass's.
	partyPinUsed = 0
	if PC.db.options.showPartyMap then
		for _, member in ipairs(PC.PartyTracker.GetAll()) do
			if member.uiMapID == shownMapID then
				local ok, pos = pcall(C_Map.GetPlayerMapPosition, shownMapID, member.unit)
				if ok and pos then
					local x, y = pos:GetXY()
					local pin = acquirePartyPin()
					local sz = PC.db.options.mapPartyIconSize
					pin:SetSize(sz, sz)
					placePin(pin, canvas, width, height, x, y)
					pin.tooltipTitle = member.name
					local c = PC.PartyTracker.ClassColor(member.unit)
					pin.border:ClearAllPoints()
					pin.border:SetPoint("CENTER", pin, "CENTER")
					pin.border:SetSize(pin:GetWidth() + 4, pin:GetHeight() + 4)
					pin.border:SetVertexColor(c[1], c[2], c[3], 1)
					pin.bg:SetTexCoord(0, 1, 0, 1) -- the pin may last have shown a favorite's class icon
					local portraitOk = not PC.db.options.mapPartyIconDots and pcall(SetPortraitTexture, pin.bg, member.unit)
					if portraitOk then
						pin.bg:SetVertexColor(1, 1, 1, 1)
					else
						-- Same round-disc trick as the compass -- a real
						-- circular Blizzard texture tinted via vertex color,
						-- not a flat SetColorTexture square.
						pin.bg:SetTexture("Interface\\CHARACTERFRAME\\TempPortraitAlphaMask")
						pin.bg:SetVertexColor(c[1], c[2], c[3], 1)
					end
				end
			end
		end
	end
	-- Favorites outside your party (see PartyTracker.lua): on whatever map
	-- is open, as long as they're on it -- their zone, its continent... --
	-- with their own size and icon style. Same pins as party members.
	if PC.db.options.showFavoritesMap and PC.Favorites then
		for _, f in ipairs(PC.Favorites.GetLive()) do
			local x, y = PC.Favorites.PositionOn(f, shownMapID)
			if x then
				local pin = acquirePartyPin()
				local sz = PC.db.options.mapFavIconSize
				pin:SetSize(sz, sz)
				placePin(pin, canvas, width, height, x, y)
				pin.tooltipTitle = f.display
				PC.Favorites.StyleIcon(pin.bg, pin.border, f.class, PC.db.options.mapFavIconDots, 1, sz)
			end
		end
	end
	releasePartyPinsUnused()

	-- Flight points of whichever zone map is open, yours or not (the compass
	-- only ever shows your own zone's). Continent maps get none.
	flightPinUsed = 0
	if PC.db.options.showFlightPathsMap then
		for _, fp in ipairs(PC.FlightPoints.ForMap(shownMapID)) do
			if fp.uiMapID == shownMapID then
				local pin = acquireFlightPin(svc)
				local sz = PC.db.options.mapFlightIconSize
				pin:SetSize(sz, sz)
				placePin(pin, canvas, width, height, fp.position.x, fp.position.y)
				pin.tooltipTitle = fp.name .. (fp.discovered and "" or " (undiscovered)")
				pin.bg:SetTexture(FLIGHT_TEXTURE)
				local c = fp.discovered and FLIGHT_DISCOVERED_COLOR or FLIGHT_UNDISCOVERED_COLOR
				pin.bg:SetVertexColor(c[1], c[2], c[3], 1)
			end
		end
	end
	releaseFlightPinsUnused()

	-- Auction house -- same zone-scoped rule, no distance limit (unlike the
	-- compass -- see Compass.lua for why that one needs a proximity radius
	-- and this doesn't: the map has room to show a whole zone's markers).
	beginAuctioneerPins()
	if PC.db.options.showAuctioneerMap then
		for _, loc in ipairs(PC.Locations.GetAll("Auctioneer")) do
			if loc.uiMapID == shownMapID then
				local pin = acquireAuctioneerPin(svc)
				local sz = PC.db.options.mapLocationIconSize
				pin:SetSize(sz, sz)
				placePin(pin, canvas, width, height, loc.x, loc.y)
				pin.tooltipTitle = "Auction House"
				pin.bg:SetTexture(AUCTIONEER_TEXTURE)
				pin.bg:SetVertexColor(AUCTIONEER_COLOR[1], AUCTIONEER_COLOR[2], AUCTIONEER_COLOR[3], 1)
			end
		end
	end
	endAuctioneerPins()

	-- Bank -- same zone-scoped, no-distance-limit rule.
	beginBankPins()
	if PC.db.options.showBankMap then
		for _, loc in ipairs(PC.Locations.GetAll("Banker")) do
			if loc.uiMapID == shownMapID then
				local pin = acquireBankPin(svc)
				local sz = PC.db.options.mapLocationIconSize
				pin:SetSize(sz, sz)
				placePin(pin, canvas, width, height, loc.x, loc.y)
				pin.tooltipTitle = "Bank"
				pin.bg:SetTexture(BANK_TEXTURE)
				pin.bg:SetVertexColor(1, 1, 1, 1)
			end
		end
	end
	endBankPins()

	-- Mailbox -- same nearest-only rule as the compass now (see
	-- Compass.lua's own note on why: several cities have multiple
	-- mailboxes, and showing all of them is worse clutter than any other
	-- marker). Needs a real player position on the SHOWN map to know what
	-- "nearest" means -- falls back to showing every mailbox in the zone
	-- if you're browsing a map you're not actually standing on.
	beginMailboxPins()
	if PC.db.options.showMailboxMap then
		local nearest, nearestDistSq
		for _, loc in ipairs(PC.Locations.GetAll("Mailbox")) do
			if loc.uiMapID == shownMapID then
				if myX then
					local dx = (loc.x - myX) * (myMapWidth or 1)
					local dy = (loc.y - myY) * (myMapHeight or 1)
					local distSq = dx * dx + dy * dy
					if not nearestDistSq or distSq < nearestDistSq then
						nearest, nearestDistSq = loc, distSq
					end
				else
					local pin = acquireMailboxPin(svc)
					local sz = PC.db.options.mapLocationIconSize
					pin:SetSize(sz, sz)
					placePin(pin, canvas, width, height, loc.x, loc.y)
					pin.tooltipTitle = "Mailbox"
					pin.bg:SetTexture(MAILBOX_TEXTURE)
					pin.bg:SetVertexColor(1, 1, 1, 1)
				end
			end
		end
		if myX and nearest then
			local pin = acquireMailboxPin(svc)
			local sz = PC.db.options.mapLocationIconSize
			pin:SetSize(sz, sz)
			placePin(pin, canvas, width, height, nearest.x, nearest.y)
			pin.tooltipTitle = "Mailbox"
			pin.bg:SetTexture(MAILBOX_TEXTURE)
			pin.bg:SetVertexColor(1, 1, 1, 1)
		end
	end
	endMailboxPins()

	-- Innkeeper -- same zone-scoped, no-distance-limit rule.
	beginInnkeeperPins()
	if PC.db.options.showInnkeeperMap then
		for _, loc in ipairs(PC.Locations.GetAll("Innkeeper")) do
			if loc.uiMapID == shownMapID then
				local pin = acquireInnkeeperPin(svc)
				local sz = PC.db.options.mapLocationIconSize
				pin:SetSize(sz, sz)
				placePin(pin, canvas, width, height, loc.x, loc.y)
				pin.tooltipTitle = "Innkeeper"
				pin.bg:SetTexture(INNKEEPER_TEXTURE)
				pin.bg:SetVertexColor(INNKEEPER_COLOR[1], INNKEEPER_COLOR[2], INNKEEPER_COLOR[3], 1)
			end
		end
	end
	endInnkeeperPins()

	-- Your own corpse -- only ever relevant while you're a ghost. Same
	-- zone-scoped rule as everything else here (see Corpse.lua for how its
	-- position, possibly on a parent/continent map, is resolved).
	beginCorpsePins()
	if PC.db.options.showCorpseMap then
		local corpseMapID, cx, cy = PC.Corpse.GetPosition()
		if corpseMapID == shownMapID then
			local pin = acquireCorpsePin()
			local sz = PC.db.options.mapCorpseIconSize
			pin:SetSize(sz, sz)
			placePin(pin, canvas, width, height, cx, cy)
			pin.tooltipTitle = "Your corpse"
			pin.bg:SetTexture(CORPSE_TEXTURE)
			pin.bg:SetVertexColor(CORPSE_COLOR[1], CORPSE_COLOR[2], CORPSE_COLOR[3], 1)
		end
	end
	endCorpsePins()
end

-- /wf minimaplayers: test window listing every shown frame on and around
-- the minimap (Minimap's children, and MinimapCluster's), with texture,
-- strata and level -- to find out whether the game's quest icons there are
-- frames (which can be layered over our pins) or drawn into the minimap
-- itself (which nothing can go under).
function MapPins.MinimapLayerTest()
	local lines = {}
	table.insert(lines, "Minimap strata=" .. Minimap:GetFrameStrata() .. " level=" .. Minimap:GetFrameLevel()
		.. "  zoom=" .. tostring(Minimap:GetZoom()))
	local function texOf(f)
		for _, r in ipairs({ f:GetRegions() }) do
			if r.GetTexture and r:IsShown() then
				local ok, t = pcall(r.GetTexture, r)
				if ok and t then return tostring(t) end
			end
		end
		return "-"
	end
	local function walk(f, path, depth)
		if depth > 5 then return end
		for _, c in ipairs({ f:GetChildren() }) do
			if c:IsShown() then
				local name = c:GetName() or c:GetObjectType()
				table.insert(lines, string.format("  L%d %s  %s>%s  tex=%s  %.0fx%.0f", c:GetFrameLevel(), c:GetFrameStrata(),
					path, name, texOf(c), c:GetWidth(), c:GetHeight()))
				if #lines > 300 then return end
				walk(c, path .. ">" .. name, depth + 1)
			end
		end
	end
	table.insert(lines, "")
	table.insert(lines, "Minimap children:")
	walk(Minimap, "M", 1)
	if MinimapCluster then
		table.insert(lines, "")
		table.insert(lines, "MinimapCluster children (not under Minimap):")
		for _, c in ipairs({ MinimapCluster:GetChildren() }) do
			if c ~= Minimap and c:IsShown() then
				table.insert(lines, string.format("  L%d %s  C>%s  tex=%s", c:GetFrameLevel(), c:GetFrameStrata(),
					c:GetName() or c:GetObjectType(), texOf(c)))
			end
		end
	end
	table.insert(lines, "")
	table.insert(lines, "Blip texture: " .. tostring(Minimap.GetBlipTexture and select(2, pcall(Minimap.GetBlipTexture, Minimap)) or "n/a"))
	PC.ShowCopyableText("Wayfinder minimap layers test", table.concat(lines, "\n"))
end

local function setupMapClickGestures()
	WorldMapFrame.ScrollContainer:HookScript("OnMouseDown", function(_, button)
		recordPress(button)
	end)
	WorldMapFrame.ScrollContainer:HookScript("OnMouseUp", function(_, button)
		handleMapClick(button)
	end)
end

-- Small legend, bottom-right corner of the map, explaining the click
-- gestures above. (Confirmed rendering correctly -- same WorldMapFrame
-- parenting as the pins.)
local function setupLegend()
	local legend = CreateFrame("Frame", nil, WorldMapFrame)
	legend:SetFrameStrata(WorldMapFrame:GetFrameStrata())
	legend:SetFrameLevel(WorldMapFrame:GetFrameLevel() + 50)
	legend:SetSize(260, 64)
	legend:SetPoint("BOTTOMRIGHT", WorldMapFrame, "BOTTOMRIGHT", -24, 24)

	local bg = legend:CreateTexture(nil, "BACKGROUND")
	bg:SetAllPoints()
	bg:SetColorTexture(0, 0, 0, 0.6)

	local text = legend:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	text:SetPoint("TOPLEFT", 6, -6)
	text:SetPoint("BOTTOMRIGHT", -6, 6)
	text:SetJustifyH("LEFT")
	text:SetJustifyV("TOP")
	text:SetText(
		"Shift+click: Temp waypoint (15m, shared)\n" ..
		"Alt+click: Permanent waypoint (local only)\n" ..
		"Shift+click a waypoint: Remove it"
	)

	legend:Show()
end

function MapPins.Init()
	setupMapClickGestures()
	setupLegend()
	MapPins.SetupMinimapClicks()

	-- Wrapped in pcall so one bad map (e.g. a brand-new dungeon whose
	-- canvas/floor data behaves differently) can't silently wedge pin
	-- updates with no visible sign of why -- same reasoning as Compass.lua.
	local warnedRefreshError = false
	local function safeRefresh()
		local ok, err = pcall(MapPins.Refresh)
		if not ok and not warnedRefreshError then
			warnedRefreshError = true
			print("|cffff4444Wayfinder|r map pin update error (won't spam further): " .. tostring(err))
		end
	end

	WorldMapFrame:HookScript("OnShow", safeRefresh)
	hooksecurefunc(WorldMapFrame, "SetMapID", safeRefresh)

	-- Our own data can change (waypoint added/removed, a temp one expires)
	-- independently of the map being opened/navigated, so still poll.
	local ticker = CreateFrame("Frame")
	ticker:SetScript("OnUpdate", function(self, elapsed)
		self.t = (self.t or 0) + elapsed
		if self.t > 1 then
			self.t = 0
			safeRefresh()
		end
	end)
end

-- ---------------------------------------------------------------------------
-- Waypoints on the minimap: same icons and colors as the world map, for the
-- map you're standing on. One past the edge sits on the rim, dimmed, in its
-- direction. Follows Rotate Minimap and the zoom level (minimap diameter in
-- yards per zoom, indoors and outdoors: the standard figures map addons use;
-- the same code draws Bookworm's minimap pins).
-- ---------------------------------------------------------------------------
local MINIMAP_YARDS = {
	indoor = { [0] = 300, 240, 180, 120, 80, 50 },
	outdoor = { [0] = 466 + 2 / 3, 400, 333 + 1 / 3, 266 + 2 / 3, 200, 133 + 1 / 3 },
}
local miniPins = {}
local miniCatcher -- the Shift/Alt+click frame over the minimap (setupMinimapClicks)

-- Shift+click on one of your own waypoints removes it (a permanent one asks
-- first). True if it did.
local function removeMiniPin(pin)
	local wp = pin.wp
	if not (wp and wp.mine) then return false end
	GameTooltip:Hide()
	if wp.kind == "P" then
		StaticPopup_Show("WAYFINDER_DELETE_PERMANENT", wp.name, nil, wp.id)
	else
		PC.Waypoints.RemoveByID(wp.id)
	end
	return true
end

-- Keeps the pins above the click catcher: if the minimap's frame level
-- changes after they're made (another minimap addon), the catcher could end
-- up on top and Shift+click on a pin added a waypoint instead of removing it
-- (2026-12-28).
local function pinLevel()
	local level = Minimap:GetFrameLevel() + 5
	if miniCatcher then level = math.max(level, miniCatcher:GetFrameLevel() + 1) end
	return level
end

local function makeMiniPin()
	local pin = CreateFrame("Frame", nil, Minimap)
	pin:SetFrameLevel(Minimap:GetFrameLevel() + 5)
	pin.bg = pin:CreateTexture(nil, "OVERLAY")
	pin.bg:SetAllPoints()
	pin:EnableMouse(true)
	pin:SetScript("OnEnter", function(self)
		if not self.tooltipTitle then return end
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:SetText(self.tooltipTitle, 1, 1, 1)
		if self.wp and self.wp.mine then GameTooltip:AddLine("Shift+click to remove", 0.6, 0.6, 0.6) end
		GameTooltip:Show()
	end)
	pin:SetScript("OnLeave", function() GameTooltip:Hide() end)
	-- Shift+click one of your own waypoints to remove it, same as on the world
	-- map (a permanent one asks first). Party members' can't be removed.
	pin:SetScript("OnMouseUp", function(self, button)
		if button ~= "LeftButton" or not IsShiftKeyDown() then return end
		removeMiniPin(self)
	end)
	return pin
end

local function hideMiniFrom(i)
	for j = i, #miniPins do miniPins[j]:Hide() end
end

-- What the minimap shows right now: your map, your spot on it (0-1), its size
-- in yards, the scale (minimap pixels per yard, radius) and the rotation.
-- nil where the game gives no position.
local function minimapView()
	local uiMapID = C_Map.GetBestMapForUnit("player")
	local pos = uiMapID and C_Map.GetPlayerMapPosition(uiMapID, "player")
	if not pos then return nil end
	local px, py = pos:GetXY()
	if not (px and py) or (px == 0 and py == 0) then return nil end
	local ok, w, h = pcall(C_Map.GetMapWorldSize, uiMapID)
	if not (ok and w and h and w > 0 and h > 0) then return nil end
	local zoom = Minimap:GetZoom() or 0
	local indoors = _G.IsIndoors and _G.IsIndoors()
	local yardsAcross = (indoors and MINIMAP_YARDS.indoor or MINIMAP_YARDS.outdoor)[zoom] or 400
	local radius = Minimap:GetWidth() / 2
	local facing = 0
	if GetCVar("rotateMinimap") == "1" and GetPlayerFacing then
		local f = GetPlayerFacing()
		if type(f) == "number" and not (_G.issecretvalue and _G.issecretvalue(f)) then facing = f end
	end
	return { uiMapID = uiMapID, px = px, py = py, w = w, h = h, radius = radius,
		pixPerYard = radius / (yardsAcross / 2), cosF = math.cos(facing), sinF = math.sin(facing) }
end

-- Adding waypoints on the minimap: Shift+click drops a temp waypoint, Alt+click
-- a permanent one, same as the world map. A clear frame over the minimap
-- takes the click, but only while Shift or Alt is held, so plain clicks still
-- ping and the tracking blips keep their tooltips. It sits under the
-- waypoint pins, so Shift+click on a pin still removes it.
local function setupMinimapClicks()
	if not Minimap then return end
	local catcher = CreateFrame("Frame", nil, Minimap)
	catcher:SetAllPoints(Minimap)
	catcher:SetFrameLevel(Minimap:GetFrameLevel() + 4)
	catcher:EnableMouse(false)
	miniCatcher = catcher
	catcher:SetScript("OnMouseUp", function(_, button)
		if button ~= "LeftButton" then return end
		local permanent = IsAltKeyDown() and not IsShiftKeyDown()
		if not (permanent or IsShiftKeyDown()) then return end
		-- Shift+click on one of your waypoints removes it, even if this frame
		-- got the click instead of the pin.
		if IsShiftKeyDown() then
			for _, pin in ipairs(miniPins) do
				if pin:IsShown() and pin:IsMouseOver() and removeMiniPin(pin) then return end
			end
		end
		local v = minimapView()
		if not v then return end
		local scale = Minimap:GetEffectiveScale()
		local cx, cy = GetCursorPosition()
		local mx, my = Minimap:GetCenter()
		local ox, oy = cx / scale - mx, cy / scale - my
		if ox * ox + oy * oy > v.radius * v.radius then return end -- outside the round map
		-- back from minimap pixels to yards (+x east, +y south), undoing the rotation
		local sx, sy = ox / v.pixPerYard, -oy / v.pixPerYard
		local dx = sx * v.cosF + sy * v.sinF
		local dy = -sx * v.sinF + sy * v.cosF
		local x, y = v.px + dx / v.w, v.py + dy / v.h
		if x < 0 or x > 1 or y < 0 or y > 1 then return end
		PC.Waypoints.AddAt(v.uiMapID, { x = x, y = y }, nil, nil, not permanent)
	end)
	local watcher = CreateFrame("Frame")
	watcher:RegisterEvent("MODIFIER_STATE_CHANGED")
	watcher:SetScript("OnEvent", function()
		local on = PC.db and PC.db.options.showWaypointsMinimap and (IsShiftKeyDown() or IsAltKeyDown())
		catcher:EnableMouse(on and true or false)
	end)
end
MapPins.SetupMinimapClicks = setupMinimapClicks

function MapPins.UpdateMinimap()
	if not (PC.db.options.showWaypointsMinimap and Minimap and Minimap:IsShown()) then return hideMiniFrom(1) end
	local v = minimapView()
	if not v then return hideMiniFrom(1) end
	local uiMapID, px, py, w, h = v.uiMapID, v.px, v.py, v.w, v.h
	local radius, pixPerYard, cosF, sinF = v.radius, v.pixPerYard, v.cosF, v.sinF

	local used = 0
	for _, wp in ipairs(PC.Waypoints.GetAll()) do
		if wp.uiMapID == uiMapID and wp.position then
			used = used + 1
			local pin = miniPins[used] or makeMiniPin()
			miniPins[used] = pin
			local level = pinLevel()
			if pin:GetFrameLevel() ~= level then pin:SetFrameLevel(level) end
			local sz = math.max(12, math.floor(PC.Waypoints.MapIconSize() * 0.8 + 0.5))
			pin:SetSize(sz, sz)
			local c = PC.Waypoints.ColorFor(wp)
			pin.bg:SetTexture(wp.kind == "P" and WAYPOINT_TEXTURE_PERMANENT or WAYPOINT_TEXTURE_TEMP)
			pin.bg:SetVertexColor(c[1], c[2], c[3], 1)
			pin.tooltipTitle = PC.Waypoints.TooltipLabel(wp)
			pin.wp = wp
			-- yards from you: +x east, +y south; turned with a rotating minimap
			local dx = (wp.position.x - px) * w
			local dy = (wp.position.y - py) * h
			local sx = dx * cosF - dy * sinF
			local sy = dx * sinF + dy * cosF
			local ox, oy = sx * pixPerYard, -sy * pixPerYard
			local dist = math.sqrt(ox * ox + oy * oy)
			local edge = radius - sz / 2
			if dist > edge then
				ox, oy = ox / dist * edge, oy / dist * edge
				pin:SetAlpha(0.6)
			else
				pin:SetAlpha(1)
			end
			pin:ClearAllPoints()
			pin:SetPoint("CENTER", Minimap, "CENTER", ox, oy)
			pin:Show()
		end
	end
	hideMiniFrom(used + 1)
end

do
	local warned = false
	local ticker = CreateFrame("Frame")
	ticker:SetScript("OnUpdate", function(self, elapsed)
		self.t = (self.t or 0) + elapsed
		if self.t < 0.05 then return end
		self.t = 0
		if not PC.db then return end
		local ok, err = pcall(MapPins.UpdateMinimap)
		if not ok and not warned then
			warned = true
			print("|cffff4444Wayfinder|r minimap waypoint error (won't repeat): " .. tostring(err))
		end
	end)
end
