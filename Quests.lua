-- Wayfinder: Quests.lua
-- Surfaces objective-waypoint locations for quests in your log, for the
-- quests Blizzard actually attached position data to.
--
-- Three independent data sources are tried in order (see findPosition) --
-- GetNextWaypoint/GetNextWaypointForMap came back empty for every quest
-- tested on this client (confirmed via /wf questcheck), so the fallback to
-- GetQuestsOnMap (the same POI list behind the native map's own quest
-- markers) is what actually makes this work here.
--
-- REAL LIMITATION, not a bug: plenty of quests -- especially older/simpler
-- ones -- genuinely have no position data anywhere Blizzard exposes, even
-- with all three sources tried. This will only ever show SOME of your
-- quests.
--
-- Zone-scoped by construction: every source is asked about (or checked
-- against) the player's current specific zone map, so a quest whose
-- objective is in a different zone simply returns nil here -- no extra
-- filtering needed.
--
-- Visibility rule (see GetAll): a quest only shows up here AT ALL if
-- it's tracked/watched -- same set Blizzard's own tracker panel shows
-- (GetNumQuestWatches/GetQuestIDForQuestWatchIndex). If something is
-- FOCUSED (super-tracked -- Blizzard's own single-quest concept, the one
-- that gets the on-screen directional arrow), that one quest is shown
-- INSTEAD of the tracked set, ignoring tracked status entirely -- not
-- alongside it. C_SuperTrack.GetSuperTrackedQuestID/IsSuperTrackingQuest/
-- SetSuperTrackedQuestID are confirmed real and used this exact way by
-- QuestTogether on this client (including passing questID 0 to clear it).

local PC = Wayfinder
PC.Quests = PC.Quests or {}
local Quests = PC.Quests

-- Returns the one focused (super-tracked) quest ID, or nil if none.
local function getFocusedQuestID()
	if not (C_SuperTrack and C_SuperTrack.IsSuperTrackingQuest and C_SuperTrack.GetSuperTrackedQuestID) then
		return nil
	end
	local ok, tracking = pcall(C_SuperTrack.IsSuperTrackingQuest)
	if not ok or not tracking then return nil end
	local ok2, focusedID = pcall(C_SuperTrack.GetSuperTrackedQuestID)
	if ok2 then return focusedID end
	return nil
end

local function isFocused(questID)
	return getFocusedQuestID() == questID
end

-- Every currently tracked/watched quest ID (the same set Blizzard's own
-- tracker panel shows) -- confirmed real via GetNumQuestWatches/
-- GetQuestIDForQuestWatchIndex, already used this way elsewhere in this
-- file. Used when nothing is focused, so quests only show up at all if
-- they're being tracked.
local function getWatchedQuestIDs()
	local watched = {}
	if not (C_QuestLog and C_QuestLog.GetNumQuestWatches and C_QuestLog.GetQuestIDForQuestWatchIndex) then
		return watched
	end
	local ok, count = pcall(C_QuestLog.GetNumQuestWatches)
	if not ok or not count then return watched end
	for i = 1, count do
		local ok2, questID = pcall(C_QuestLog.GetQuestIDForQuestWatchIndex, i)
		if ok2 and questID then watched[questID] = true end
	end
	return watched
end

-- Sets (or clears, if it's already the focused one) this quest as the
-- single highlighted/super-tracked quest. Used by right-clicking a quest
-- icon on the compass -- see Compass.lua's makeQuestPool.
function Quests.ToggleFocus(questID)
	if not (C_SuperTrack and C_SuperTrack.SetSuperTrackedQuestID) then return end
	if isFocused(questID) then
		pcall(C_SuperTrack.SetSuperTrackedQuestID, 0)
	else
		pcall(C_SuperTrack.SetSuperTrackedQuestID, questID)
	end
end

-- Three independent ways to find a quest's position on the CURRENT map, in
-- order -- mirrors the fallback chain a real, working compass addon
-- (CompassHUD) uses, since C_QuestLog.GetNextWaypoint/GetNextWaypointForMap
-- alone came back empty for every quest tested on this client (confirmed
-- via /wf questcheck, not guessed). NOTE: GetNextWaypoint returns
-- (uiMapID, x, y) -- map ID FIRST -- unlike GetNextWaypointForMap's (x, y).
-- Getting that order backwards was the bug in the first version of this.
local function findPosition(questID, uiMapID, poiCache)
	if C_QuestLog.GetNextWaypoint then
		local ok, wpMapID, x, y = pcall(C_QuestLog.GetNextWaypoint, questID)
		if ok and wpMapID == uiMapID and x and y then
			return x, y
		end
	end

	if C_QuestLog.GetNextWaypointForMap then
		local ok, x, y = pcall(C_QuestLog.GetNextWaypointForMap, questID, uiMapID)
		if ok and x and y then
			return x, y
		end
	end

	-- Same POI list that drives the native in-game map's own quest markers
	-- (confirmed real and in use by other installed addons -- QuestieTrace,
	-- QuestTogether) -- built once per GetAll() call, not per-quest.
	if poiCache then
		local poi = poiCache[questID]
		if poi and poi.x and poi.y then
			return poi.x, poi.y
		end
	end
	return nil
end

local function buildPOICache(uiMapID)
	if not (C_QuestLog and C_QuestLog.GetQuestsOnMap) then return nil end
	local ok, pois = pcall(C_QuestLog.GetQuestsOnMap, uiMapID)
	if not ok or not pois then return nil end
	local cache = {}
	for _, poi in ipairs(pois) do
		if poi.questID then
			cache[poi.questID] = poi
		end
	end
	return cache
end

-- Which zone a quest belongs to -- a DIFFERENT, more basic question than
-- "where exactly is its waypoint" (findPosition above), so it's worth
-- trying even though GetNextWaypoint's own coordinate resolution came back
-- empty for every quest tested on this client (see file header).
-- GetQuestUiMapID (confirmed real via Questie's own QuestieCompat.lua,
-- which documents and uses it this exact way, linking to the real Blizzard
-- API wiki page) only needs to know which map a quest is associated with,
-- not resolve a precise coordinate on it -- falls back to
-- GetNextWaypoint's own map-ID return (ignoring its x/y) only if the
-- direct API is missing entirely.
local function getQuestUiMapID(questID)
	if _G.GetQuestUiMapID then
		local ok, uiMapID = pcall(_G.GetQuestUiMapID, questID)
		if ok and uiMapID and uiMapID ~= 0 then return uiMapID end
	end
	if C_QuestLog and C_QuestLog.GetNextWaypoint then
		local ok, uiMapID = pcall(C_QuestLog.GetNextWaypoint, questID)
		if ok and uiMapID and uiMapID ~= 0 then return uiMapID end
	end
	return nil
end

-- uiMapID -> its own name, or nil if unresolvable.
local function mapName(uiMapID)
	local ok, info = pcall(C_Map.GetMapInfo, uiMapID)
	if not ok or not info then return nil end
	return info.name
end

-- uiMapID -> its continent-level ancestor's name, walking up the parent
-- chain (same technique as PartyTracker.lua's mapChain) until a map whose
-- mapType is genuinely Continent (confirmed real via Enum.UIMapType --
-- used this exact way by Questie/TellMeWhen/Spoken_Places on this client)
-- turns up, or nil if none does.
local function continentName(uiMapID)
	local id = uiMapID
	local seen = {}
	while id and id ~= 0 and not seen[id] do
		seen[id] = true
		local ok, info = pcall(C_Map.GetMapInfo, id)
		if not ok or not info then return nil end
		if info.mapType == Enum.UIMapType.Continent then
			return info.name
		end
		id = info.parentMapID
	end
	return nil
end

-- The two continents this server's leveling content spans -- used only to
-- pick a fixed compass direction for a focused quest on the OTHER
-- continent (see Compass.lua), nothing more geography-accurate than that.
local WEST_CONTINENT = "Kalimdor"
local EAST_CONTINENT = "Eastern Kingdoms"

-- Info for the focused quest, meant for when it ISN'T on your current map
-- (Compass.lua only calls this once the normal same-zone position lookup
-- already came up empty). Returns (label, direction, questID, title,
-- completed):
--   label     -> "Zone" normally, or "Zone - Continent" specifically when
--                the quest's continent differs from YOUR OWN current one
--                (not just "whenever a continent happens to resolve" --
--                that would append it even for a same-continent, different-
--                zone quest, which isn't useful context since you're
--                already on that continent)
--   direction -> "west" or "east" if the quest's continent is one of the
--                two known ones and differs from yours, else nil -- lets
--                Compass.lua show a fixed-direction icon for it, same idea
--                as Blizzard's own cross-continent supertrack arrow
--   questID/title/completed -> everything else a quest icon's style
--                function needs, so Compass.lua doesn't need a second
--                round-trip through the quest log for this one entry
-- All nil if nothing's focused or its zone can't be resolved at all.
function Quests.GetFocusedOutOfZoneInfo()
	local focusedQuestID = getFocusedQuestID()
	if not focusedQuestID then return nil end
	local questUiMapID = getQuestUiMapID(focusedQuestID)
	if not questUiMapID then return nil end

	local label = mapName(questUiMapID)
	if not label then return nil end

	local playerUiMapID = C_Map.GetBestMapForUnit("player")
	local questContinent = continentName(questUiMapID)
	local playerContinent = playerUiMapID and continentName(playerUiMapID)

	local direction = nil
	if questContinent and playerContinent and questContinent ~= playerContinent then
		label = label .. " - " .. questContinent
		if questContinent == WEST_CONTINENT then
			direction = "west"
		elseif questContinent == EAST_CONTINENT then
			direction = "east"
		end
	end

	local titleOk, title = pcall(C_QuestLog.GetTitleForQuestID, focusedQuestID)
	local completedOk, completed = pcall(C_QuestLog.IsComplete, focusedQuestID)

	return label, direction, focusedQuestID, titleOk and title or "", completedOk and completed or false
end

-- What should show: if a quest is focused, ONLY that one, ignoring
-- tracked/watched status entirely. Otherwise, every tracked quest.
function Quests.GetAll()
	local list = {}
	if not PC.db.options.showQuests then return list end
	if not (C_QuestLog and C_QuestLog.GetNumQuestLogEntries and C_QuestLog.GetInfo) then return list end

	local uiMapID = C_Map.GetBestMapForUnit("player")
	if not uiMapID then return list end

	local focusedQuestID = getFocusedQuestID()
	local watchedIDs = not focusedQuestID and getWatchedQuestIDs() or nil

	local poiCache = buildPOICache(uiMapID)
	local numEntries = C_QuestLog.GetNumQuestLogEntries()
	for i = 1, numEntries do
		local info = C_QuestLog.GetInfo(i)
		if info and not info.isHeader then
			local shouldShow = focusedQuestID and info.questID == focusedQuestID
				or (watchedIDs and watchedIDs[info.questID])
			if shouldShow then
				local x, y = findPosition(info.questID, uiMapID, poiCache)
				if x and y then
					local completeOk, completed = pcall(C_QuestLog.IsComplete, info.questID)
					list[#list + 1] = {
						questID = info.questID,
						title = info.title,
						focused = focusedQuestID ~= nil and info.questID == focusedQuestID,
						completed = completeOk and completed or false,
						uiMapID = uiMapID,
						position = { x = x, y = y },
					}
				end
			end
		end
	end
	return list
end

-- /wf questcheck -- prints exactly what's happening for every quest in your
-- log right now, instead of guessing why nothing's showing on the compass.
function Quests.Debug()
	print("|cff33ff99Wayfinder|r quest debug:")
	print("  showQuests option: " .. tostring(PC.db.options.showQuests))
	print("  GetNextWaypoint exists: " .. tostring(C_QuestLog and C_QuestLog.GetNextWaypoint ~= nil))
	print("  GetNextWaypointForMap exists: " .. tostring(C_QuestLog and C_QuestLog.GetNextWaypointForMap ~= nil))
	print("  GetQuestsOnMap exists: " .. tostring(C_QuestLog and C_QuestLog.GetQuestsOnMap ~= nil))
	print("  GetQuestIDForQuestWatchIndex exists: " .. tostring(C_QuestLog and C_QuestLog.GetQuestIDForQuestWatchIndex ~= nil))
	print("  GetQuestUiMapID (raw global) exists: " .. tostring(_G.GetQuestUiMapID ~= nil))
	local outOfZoneLabel, outOfZoneDirection = Quests.GetFocusedOutOfZoneInfo()
	print("  focused quest out-of-zone label: " .. tostring(outOfZoneLabel) .. "  direction: " .. tostring(outOfZoneDirection))

	if C_QuestLog and C_QuestLog.GetNumQuestWatches then
		local ok, count = pcall(C_QuestLog.GetNumQuestWatches)
		print("  GetNumQuestWatches(): ok=" .. tostring(ok) .. " count=" .. tostring(count))
		if ok and count and C_QuestLog.GetQuestIDForQuestWatchIndex then
			for i = 1, count do
				local ok2, watchedID = pcall(C_QuestLog.GetQuestIDForQuestWatchIndex, i)
				print(string.format("    watch slot %d -> ok=%s questID=%s", i, tostring(ok2), tostring(watchedID)))
			end
		end
	else
		print("  GetNumQuestWatches: missing")
	end

	local uiMapID = C_Map.GetBestMapForUnit("player")
	print("  current uiMapID: " .. tostring(uiMapID))
	if not uiMapID then return end

	local poiCache = buildPOICache(uiMapID)
	local poiCount = 0
	if poiCache then
		for _ in pairs(poiCache) do poiCount = poiCount + 1 end
	end
	print("  quests on map (POI list): " .. tostring(poiCache and poiCount or "unavailable"))

	local focusedQuestID = getFocusedQuestID()
	print("  focused questID: " .. tostring(focusedQuestID))
	local watchedIDs = not focusedQuestID and getWatchedQuestIDs() or nil

	local numEntries = C_QuestLog.GetNumQuestLogEntries()
	print("  quest log entries: " .. tostring(numEntries))

	for i = 1, numEntries do
		local info = C_QuestLog.GetInfo(i)
		if info and not info.isHeader then
			local shouldShow = focusedQuestID and info.questID == focusedQuestID
				or (watchedIDs and watchedIDs[info.questID])
			local x, y = findPosition(info.questID, uiMapID, poiCache)
			print(string.format("  [%d] %s -- shown=%s x=%s y=%s",
				info.questID, info.title, tostring(shouldShow and true or false), tostring(x), tostring(y)))
		end
	end
end

-- ---------------------------------------------------------------------------
-- Sort the quest tracker nearest first
-- ---------------------------------------------------------------------------
-- Proven live with /wf sorttest do (2026-12-08): untracking every quest and
-- re-tracking them works cleanly, and the most recently tracked quest goes to
-- the TOP of the tracker, so they're re-added farthest first. Distances come
-- from C_QuestLog.GetDistanceSqToQuest; quests it gives none for go to the
-- bottom in their current order. Never in combat (waits for it to end) and
-- never on a flight path (waits until you land).
local sortPending = false

local function questDistSq(id)
	local ok, d = pcall(C_QuestLog.GetDistanceSqToQuest, id)
	if not ok or type(d) ~= "number" or (_G.issecretvalue and _G.issecretvalue(d)) then return nil end
	return d
end

function Quests.SortTracker()
	if not (C_QuestLog.GetNumQuestWatches and C_QuestLog.AddQuestWatch and C_QuestLog.RemoveQuestWatch
		and C_QuestLog.GetDistanceSqToQuest) then return false end
	if InCombatLockdown() or UnitOnTaxi("player") then
		sortPending = true
		return false
	end
	sortPending = false
	local list = {}
	for i = 1, C_QuestLog.GetNumQuestWatches() do
		local id = C_QuestLog.GetQuestIDForQuestWatchIndex(i)
		if id then
			local wt = C_QuestLog.GetQuestWatchType and C_QuestLog.GetQuestWatchType(id)
			list[#list + 1] = { id = id, d = questDistSq(id) or math.huge, i = i, wt = wt }
		end
	end
	if #list < 2 then return true, false end
	table.sort(list, function(a, b)
		if a.d ~= b.d then return a.d < b.d end
		return a.i < b.i
	end)
	-- Already in order? Leave the tracker alone.
	local inOrder = true
	for i, e in ipairs(list) do
		if e.i ~= i then inOrder = false; break end
	end
	if inOrder then return true, false end
	-- Untracking might drop the focused quest's focus: put it back after.
	local focused = getFocusedQuestID()
	for _, e in ipairs(list) do pcall(C_QuestLog.RemoveQuestWatch, e.id) end
	for i = #list, 1, -1 do
		local e = list[i]
		if e.wt ~= nil then
			pcall(C_QuestLog.AddQuestWatch, e.id, e.wt)
		else
			pcall(C_QuestLog.AddQuestWatch, e.id)
		end
	end
	if focused and focused ~= 0 and getFocusedQuestID() ~= focused and C_SuperTrack.SetSuperTrackedQuestID then
		pcall(C_SuperTrack.SetSuperTrackedQuestID, focused)
	end
	return true, true
end

-- Zone changes: sort once you're standing in the new zone. Flying over zones
-- on a flight path doesn't count; landing in a different zone from the one
-- you last sorted in does.
local lastSortZone

local function zoneNow()
	local map = C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player")
	-- walk up to the zone (caves, buildings and city districts belong to it)
	local guard = 0
	while map and guard < 10 do
		local info = C_Map.GetMapInfo(map)
		if not info or info.mapType <= 3 or not info.parentMapID or info.parentMapID == 0 then break end
		map = info.parentMapID
		guard = guard + 1
	end
	return map
end

local function autoSort()
	if not PC.db.options.sortQuestsByDistance then return end
	if UnitOnTaxi("player") then return end -- PLAYER_CONTROL_GAINED brings us back on landing
	local z = zoneNow()
	if not z or z == lastSortZone then return end
	if Quests.SortTracker() then lastSortZone = z end
end

-- The circle-arrow button on the tracker's header, left of its collapse button.
local function addTrackerButton()
	local otf = _G.ObjectiveTrackerFrame
	local header = otf and otf.Header
	local minimize = header and header.MinimizeButton
	if not minimize or Quests.sortButton then return end
	local b = CreateFrame("Button", "WayfinderTrackerSortButton", header)
	b:SetSize(16, 16)
	b:SetPoint("RIGHT", minimize, "LEFT", -4, 0)
	b:SetNormalTexture("Interface\\Buttons\\UI-RefreshButton")
	b:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
	-- Feedback on every press, so a list that's already in order doesn't look
	-- like a dead button: the arrow spins once and a short note fades out
	-- beside it.
	local spin = b:CreateAnimationGroup()
	local rot = spin:CreateAnimation("Rotation")
	rot:SetTarget(b:GetNormalTexture())
	rot:SetDegrees(-360)
	rot:SetDuration(0.5)
	rot:SetSmoothing("IN_OUT")

	local note = b:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	note:SetPoint("RIGHT", b, "LEFT", -4, 0)
	note:SetAlpha(0)
	local fade = note:CreateAnimationGroup()
	local hold = fade:CreateAnimation("Alpha")
	hold:SetFromAlpha(1); hold:SetToAlpha(1); hold:SetDuration(1.5); hold:SetOrder(1)
	local out = fade:CreateAnimation("Alpha")
	out:SetFromAlpha(1); out:SetToAlpha(0); out:SetDuration(0.6); out:SetOrder(2)
	fade:SetScript("OnFinished", function() note:SetAlpha(0) end)

	local function flash(text, r, g, bl)
		note:SetText(text)
		note:SetTextColor(r, g, bl)
		fade:Stop()
		note:SetAlpha(1)
		fade:Play()
	end

	-- Sorted = green if the order changed, grey if it was already right.
	local function showResult(changed)
		if changed then flash("Sorted", 0.2, 1, 0.6) else flash("Sorted", 0.6, 0.6, 0.6) end
	end
	Quests.showSortResult = showResult

	b:SetScript("OnClick", function()
		spin:Stop()
		spin:Play()
		local ok, changed = Quests.SortTracker()
		lastSortZone = zoneNow()
		if ok then
			showResult(changed)
		elseif InCombatLockdown() then
			-- sorts when the fight ends, then shows Sorted
			Quests.flashAfterCombat = true
			flash("In combat", 1, 0.5, 0.25)
		else
			flash("On a flight", 1, 0.5, 0.25)
		end
	end)
	b:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_LEFT")
		GameTooltip:SetText("Sort quests by distance")
		GameTooltip:AddLine("Puts the nearest tracked quest at the top.", 1, 1, 1, true)
		GameTooltip:Show()
	end)
	b:SetScript("OnLeave", function() GameTooltip:Hide() end)
	Quests.sortButton = b
end

function Quests.Init()
	addTrackerButton()
	local ev = CreateFrame("Frame")
	for _, e in ipairs({ "PLAYER_ENTERING_WORLD", "ZONE_CHANGED_NEW_AREA", "PLAYER_CONTROL_GAINED",
		"PLAYER_REGEN_ENABLED" }) do
		pcall(ev.RegisterEvent, ev, e)
	end
	ev:SetScript("OnEvent", function(_, event)
		if event == "PLAYER_REGEN_ENABLED" then
			if sortPending then
				C_Timer.After(0.5, function()
					local ok, changed = Quests.SortTracker()
					-- pressed the button mid-fight: show the result now
					if ok and Quests.flashAfterCombat and Quests.showSortResult then
						Quests.showSortResult(changed)
					end
					if ok then Quests.flashAfterCombat = nil end
				end)
			end
		else
			-- Give the map and quest positions a moment to settle on arrival.
			addTrackerButton()
			C_Timer.After(2, autoSort)
		end
	end)
end

-- ---------------------------------------------------------------------------
-- /wf sorttest (and /wf sorttest do): live test before building "sort tracked
-- quests by distance". Shows the tracked quests in order with distances, the
-- watch APIs and tracker frames this client has; "do" re-sorts once
-- (untrack all, re-track nearest first) and shows the order after.
-- ---------------------------------------------------------------------------
PC.SortTest = PC.SortTest or {}
local ST = PC.SortTest

local function title(id)
	local t = C_QuestLog.GetTitleForQuestID and C_QuestLog.GetTitleForQuestID(id)
	return t or ("quest " .. id)
end

local function watchedInOrder()
	local out = {}
	local n = C_QuestLog.GetNumQuestWatches and C_QuestLog.GetNumQuestWatches() or 0
	for i = 1, n do
		local id = C_QuestLog.GetQuestIDForQuestWatchIndex(i)
		if id then out[#out + 1] = id end
	end
	return out
end

-- Squared yards to the quest's nearest objective area, or nil.
local function distSq(id)
	if not C_QuestLog.GetDistanceSqToQuest then return nil, "no API" end
	local ok, d, onContinent = pcall(C_QuestLog.GetDistanceSqToQuest, id)
	if not ok then return nil, "error: " .. tostring(d) end
	if _G.issecretvalue and _G.issecretvalue(d) then return nil, "secret" end
	return d, onContinent
end

local function orderLines(ids, lines)
	for i, id in ipairs(ids) do
		local d, extra = distSq(id)
		lines[#lines + 1] = string.format("  %d. [%d] %s  -  %s%s", i, id, title(id),
			d and string.format("%d yd", math.floor(math.sqrt(d) + 0.5)) or "no distance",
			" (onContinent=" .. tostring(extra) .. ")")
	end
end

local function have(name, t)
	return name .. ": " .. tostring((t or _G)[name] ~= nil)
end

local function runTest(doSort)
	local lines = { "Wayfinder sort test " .. date("%Y-%m-%d %H:%M"),
		"in combat: " .. tostring(InCombatLockdown()) .. ", on taxi: " .. tostring(UnitOnTaxi("player")),
		"" }

	lines[#lines + 1] = "APIs:"
	for _, n in ipairs({ "GetNumQuestWatches", "GetQuestIDForQuestWatchIndex", "AddQuestWatch",
		"RemoveQuestWatch", "SortQuestWatches", "GetDistanceSqToQuest", "GetQuestWatchType",
		"IsQuestWatched" }) do
		lines[#lines + 1] = "  C_QuestLog." .. have(n, C_QuestLog)
	end
	for _, n in ipairs({ "AddQuestWatch", "RemoveQuestWatch", "SortQuestWatchesByDistance", "QuestWatch_Update" }) do
		lines[#lines + 1] = "  " .. have(n)
	end
	lines[#lines + 1] = ""
	lines[#lines + 1] = "Tracker frames:"
	for _, n in ipairs({ "ObjectiveTrackerFrame", "QuestObjectiveTracker", "WatchFrame", "QuestWatchFrame" }) do
		local f = _G[n]
		lines[#lines + 1] = "  " .. n .. ": " .. (f and ("yes, shown=" .. tostring(f:IsShown())) or "no")
	end
	local otf = _G.ObjectiveTrackerFrame
	if otf then
		for _, k in ipairs({ "Header", "HeaderMenu", "BlocksFrame" }) do
			lines[#lines + 1] = "  ObjectiveTrackerFrame." .. k .. ": " .. tostring(otf[k] ~= nil)
		end
		local h = otf.Header or otf.HeaderMenu
		if h then
			for _, k in ipairs({ "MinimizeButton", "Text", "Title" }) do
				lines[#lines + 1] = "  header." .. k .. ": " .. tostring(h[k] ~= nil)
			end
		end
	end

	lines[#lines + 1] = ""
	local before = watchedInOrder()
	lines[#lines + 1] = "Tracked now (" .. #before .. "):"
	orderLines(before, lines)

	if doSort == "native" then
		-- Blizzard's own sort (in the modern game it sorts by distance).
		lines[#lines + 1] = ""
		if InCombatLockdown() then
			lines[#lines + 1] = "In combat - not sorting."
		else
			local ok, err = pcall(C_QuestLog.SortQuestWatches)
			lines[#lines + 1] = "C_QuestLog.SortQuestWatches(): " .. (ok and "no error" or ("ERROR " .. tostring(err)))
			local after = watchedInOrder()
			lines[#lines + 1] = "Tracked after (" .. #after .. "):"
			orderLines(after, lines)
			lines[#lines + 1] = ""
			lines[#lines + 1] = "Look at the tracker on screen: did it reorder to match?"
		end
	elseif doSort then
		lines[#lines + 1] = ""
		if InCombatLockdown() then
			lines[#lines + 1] = "In combat - not sorting."
		else
			local keyed = {}
			for i, id in ipairs(before) do
				local d = distSq(id)
				keyed[#keyed + 1] = { id = id, d = d or math.huge, i = i }
			end
			table.sort(keyed, function(a, b)
				if a.d ~= b.d then return a.d < b.d end
				return a.i < b.i
			end)
			local ok, err = pcall(function()
				for _, e in ipairs(keyed) do C_QuestLog.RemoveQuestWatch(e.id) end
				-- The newest-tracked quest goes to the TOP of the list (proven by
				-- the first run of this test), so add farthest first.
				for i = #keyed, 1, -1 do C_QuestLog.AddQuestWatch(keyed[i].id) end
			end)
			lines[#lines + 1] = "Sorted: " .. (ok and "no error" or ("ERROR " .. tostring(err)))
			local after = watchedInOrder()
			lines[#lines + 1] = "Tracked after (" .. #after .. "):"
			orderLines(after, lines)
			lines[#lines + 1] = ""
			lines[#lines + 1] = "Look at the tracker on screen: is it in this order, and did anything break?"
		end
	end

	PC.ShowCopyableText("Wayfinder sort test", table.concat(lines, "\n"))
end

-- Any error inside the test shows in the window too, never just in chat (or
-- nowhere, with Lua errors switched off).
function ST.Run(doSort)
	local ok, err = pcall(runTest, doSort)
	if not ok then
		PC.ShowCopyableText("Wayfinder sort test - ERROR",
			"The test hit an error:\n\n" .. tostring(err) .. "\n\n" .. (debugstack and debugstack() or ""))
	end
end
