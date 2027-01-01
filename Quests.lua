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
-- alongside it. C_SuperTrack.GetSuperTrackedQuestID/SetSuperTrackedQuestID
-- are confirmed real and used this exact way by QuestTogether on this client
-- (including passing questID 0 to clear it).

local PC = Wayfinder
PC.Quests = PC.Quests or {}
local Quests = PC.Quests

-- Returns the one focused (super-tracked) quest ID, or nil if none.
-- Asks only for the quest, as Blizzard's own quest tracker does: the game
-- can super-track other kinds of things on top (a map waypoint, a map pin,
-- ...) while the quest stays focused. IsSuperTrackingQuest() isn't asked:
-- its meaning then is undocumented, and Blizzard's own UI never calls it.
local function getFocusedQuestID()
	if not (C_SuperTrack and C_SuperTrack.GetSuperTrackedQuestID) then return nil end
	local ok, focusedID = pcall(C_SuperTrack.GetSuperTrackedQuestID)
	if ok and focusedID and focusedID ~= 0 then return focusedID end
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
-- A spot on map `from` as a spot on map `to` (a cave, a subzone or the zone
-- around it), or nil if it isn't on `to`. Same conversion as
-- PartyTracker's Fav.PositionOn.
local function convertSpot(from, x, y, to)
	if from == to then return x, y end
	if not (from and C_Map.GetWorldPosFromMapPos and C_Map.GetMapPosFromWorldPos and CreateVector2D) then return nil end
	local ok, cont, world = pcall(C_Map.GetWorldPosFromMapPos, from, CreateVector2D(x, y))
	if not (ok and cont and world) then return nil end
	local ok2, _, pos = pcall(C_Map.GetMapPosFromWorldPos, cont, world, to)
	if not (ok2 and pos) then return nil end
	local cx, cy = pos:GetXY()
	if cx and cy and cx >= 0 and cx <= 1 and cy >= 0 and cy <= 1 then return cx, cy end
	return nil
end

local function findPosition(questID, uiMapID, poiCache)
	if C_QuestLog.GetNextWaypoint then
		-- The next objective can be given on another map than yours (the
		-- zone while you're in a subzone, or the other way round): convert it
		-- rather than drop it and fall back to the quest's older map marker.
		local ok, wpMapID, x, y = pcall(C_QuestLog.GetNextWaypoint, questID)
		if ok and wpMapID and x and y then
			local cx, cy = convertSpot(wpMapID, x, y, uiMapID)
			if cx then return cx, cy end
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

-- The quest log header a quest sits under. In this era that's the quest's
-- zone or dungeon name ("Krol'dok Stronghold"), even when the game gives the
-- quest no map at all (/wf questzone, 2026-12-12: GetQuestUiMapID 0 for a
-- dungeon quest).
local function questHeader(questID)
	local header
	for i = 1, C_QuestLog.GetNumQuestLogEntries() do
		local e = C_QuestLog.GetInfo(i)
		if e and e.isHeader then header = e.title
		elseif e and e.questID == questID then return header end
	end
	return nil
end

-- ---------------------------------------------------------------------------
-- Dungeon entrances (WoW Forever)
-- ---------------------------------------------------------------------------
-- Wayfinder's own list: the zone each dungeon's entrance is in, with x, y
-- (0-1) only where a source gives them for Forever. Researched 2026-12-12
-- from warcraft.wiki.gg (community wiki, Forever zone maps): coordinates for
-- the Forever dungeons, Gnomeregan and the Deadmines; zone only for the rest.
-- Wailing Caverns: the in-game-confirmed spot Bookworm uses. Zone names are
-- looked up as maps at runtime, so no map IDs are hard-coded.
-- Gaps are filled by LEARNED entrances (below): where you stood just before
-- walking into a dungeon. Learned beats this list; this list beats the
-- Dungeon Journal addon, which is only asked last, if installed.
local DUNGEONS = {
	-- Forever's own
	["City of Dalaran"] = { zone = "Alterac Mountains", x = 0.08, y = 0.61 },
	["The Drowned City"] = { zone = "Stranglethorn Vale", x = 0.21, y = 0.28 },
	["Krol'dok Stronghold"] = { zone = "Riverglades", x = 0.39, y = 0.39 },
	["Alcaz Prison"] = { zone = "Dustwallow Marsh", x = 0.75, y = 0.15 },
	["Blackmaw Hold"] = { zone = "Azshara" },
	["Shaper's Terrace"] = { zone = "Un'Goro Crater", x = 0.56, y = 0.12 },
	["Hall of Thanes"] = { zone = "Ironforge" },
	["Excavation Site: Wetlands"] = { zone = "Wetlands", x = 0.534, y = 0.653 },
	["Ruins of Lordaeron"] = { zone = "Tirisfal Glades" },
	-- Classic
	["Ragefire Chasm"] = { zone = "Orgrimmar" },
	["Wailing Caverns"] = { zone = "The Barrens", x = 0.46, y = 0.365 },
	["The Deadmines"] = { zone = "Westfall", x = 0.424, y = 0.726 },
	["Shadowfang Keep"] = { zone = "Silverpine Forest" },
	["The Stockade"] = { zone = "Stormwind City" },
	["Blackfathom Deeps"] = { zone = "Ashenvale" },
	["Gnomeregan"] = { zone = "Dun Morogh", x = 0.24, y = 0.40 },
	["Razorfen Kraul"] = { zone = "The Barrens" },
	["Razorfen Downs"] = { zone = "The Barrens" },
	["Scarlet Monastery"] = { zone = "Tirisfal Glades" },
	["Uldaman"] = { zone = "Badlands" },
	["Zul'Farrak"] = { zone = "Tanaris" },
	["Maraudon"] = { zone = "Desolace" },
	["Sunken Temple"] = { zone = "Swamp of Sorrows" },
	["Dire Maul"] = { zone = "Feralas" },
	["Scholomance"] = { zone = "Western Plaguelands" },
	["Stratholme"] = { zone = "Eastern Plaguelands" },
	-- Blackrock Depths / Spire: no source said which side of the mountain;
	-- learned when you walk in, or taken from another quest of the same
	-- dungeon that has a map marker in your zone (see entranceHere).
	["Blackrock Depths"] = {}, ["Blackrock Spire"] = {},
	["Lower Blackrock Spire"] = {}, ["Upper Blackrock Spire"] = {},
}
-- Other names the same dungeon goes by (quest log headers, wings).
local ALIASES = {
	["Deadmines"] = "The Deadmines", ["Stormwind Stockade"] = "The Stockade",
	["The Temple of Atal'Hakkar"] = "Sunken Temple", ["Temple of Atal'Hakkar"] = "Sunken Temple",
	["Excavation Site"] = "Excavation Site: Wetlands", ["Drowned City"] = "The Drowned City",
}

-- What you'd learned: name -> { mapID, x, y }, saved for the account.
local function learned()
	PC.db.dungeonEntrances = PC.db.dungeonEntrances or {}
	return PC.db.dungeonEntrances
end

local mapNamed -- below

-- Wings ("Scarlet Monastery: Library", "Dire Maul - East") fall back to their
-- dungeon's own name.
local function baseName(name)
	return name:match("^(.-):%s") or name:match("^(.-)%s+%-%s") or name
end

-- A dungeon's entrance { mapID, x?, y? }, or nil if the name isn't a known dungeon.
local function dungeonEntrance(name)
	if not name then return nil end
	local names = { name }
	if ALIASES[name] then names[#names + 1] = ALIASES[name] end
	if baseName(name) ~= name then names[#names + 1] = baseName(name) end
	for _, n in ipairs(names) do
		local l = learned()[n]
		if l and l.mapID then return l end
	end
	for _, n in ipairs(names) do
		local d = DUNGEONS[n]
		local id = d and d.zone and mapNamed(d.zone)
		if id then return { mapID = id, x = d.x, y = d.y } end
	end
	-- Last resort: the Dungeon Journal addon (ForeverDungeonJournal, by Exehn),
	-- read at runtime when installed, never copied.
	local ns = _G.ForeverDungeonJournal_NS
	local d = ns and type(ns.DB) == "table" and ns.DB[name]
	local e = type(d) == "table" and d.entrance
	if type(e) == "table" and type(e.mapID) == "number" then
		return { mapID = e.mapID, x = tonumber(e.x), y = tonumber(e.y) }
	end
	return nil
end

-- Learning: Wayfinder keeps note of where you are outside (every half second)
-- and whether you were moving. Arriving in a dungeon within a few seconds of
-- being on the move outside = you walked in, so that spot is its entrance.
-- Standing still (a summon, a group-finder teleport) or a long gap (a loading
-- screen after a flight or hearth) records nothing.
local lastOutside -- { mapID, x, y, at, movedAt }
local function noteOutside()
	if IsInInstance() then return end
	local map = C_Map.GetBestMapForUnit("player")
	local pos = map and C_Map.GetPlayerMapPosition(map, "player")
	if not pos then return end
	local now = GetTime()
	lastOutside = lastOutside or {}
	lastOutside.mapID, lastOutside.at = map, now
	lastOutside.x, lastOutside.y = pos:GetXY()
	if (GetUnitSpeed("player") or 0) > 0 then lastOutside.movedAt = now end
end

local function learnOnArrival()
	local inside, kind = IsInInstance()
	if not inside or (kind ~= "party" and kind ~= "raid") then return end
	local name = GetInstanceInfo()
	local o = lastOutside
	lastOutside = nil
	if not name or not o or not o.movedAt then return end
	local now = GetTime()
	if now - o.at > 15 or o.at - o.movedAt > 2 then return end
	learned()[name] = { mapID = o.mapID, x = o.x, y = o.y, at = time() }
end

-- Maps by name, built once (zone headers for quests the game gives no map).
local mapsByName
function mapNamed(name)
	if not name then return nil end
	if not mapsByName then
		mapsByName = {}
		for _, root in ipairs({ 946, 947 }) do
			local ok, kids = pcall(C_Map.GetMapChildrenInfo, root, nil, true)
			if ok and kids and #kids > 0 then
				for _, k in ipairs(kids) do
					if k.name and not mapsByName[k.name] then mapsByName[k.name] = k.mapID end
				end
				break
			end
		end
	end
	return mapsByName[name]
end

-- Where a quest is when the game won't say: (uiMapID, dungeonName, entrance).
-- A dungeon quest gives its dungeon's entrance zone; a plain zone header gives
-- the map of that name.
local function questPlaceFromHeader(questID)
	local header = questHeader(questID)
	if not header then return nil end
	local entrance = dungeonEntrance(header)
	if entrance then return entrance.mapID, header, entrance end
	local id = mapNamed(header)
	if id then return id end
	return nil
end

-- ---------------------------------------------------------------------------
-- Places named in the quest's own text
-- ---------------------------------------------------------------------------
-- The player's report, 2026-12-24: "The True Masters" sits under the Burning
-- Steppes header (where it was given) and the game gives it no map, so the
-- compass said Burning Steppes, but the objective is "Advice from Lady
-- Prestor", in Stormwind. So before falling back to the header, read the
-- quest's objectives (and its "Speak with..." summary when the game gives it)
-- for a place Wayfinder recognises:
--   * an NPC you've talked to (learned below: where you stood, so a spot)
--   * a well-known NPC from the list below (zone only)
--   * a town (zone only) or a zone named outright
-- The earliest name in the text wins; at the same spot, the longer name.

-- Famous quest NPCs whose home zone is beyond doubt. Zone names, looked up as
-- maps at runtime. Anyone else is learned when you talk to them.
local NPC_ZONES = {
	["Haleh"] = "Winterspring",
	["Highlord Bolvar Fordragon"] = "Stormwind City", ["Bolvar Fordragon"] = "Stormwind City",
	["Lady Katrana Prestor"] = "Stormwind City", ["Lady Prestor"] = "Stormwind City",
	["Count Remington Ridgewell"] = "Stormwind City", ["Milton Sheaf"] = "Stormwind City",
	["Baros Alexston"] = "Stormwind City", ["Major Samuelson"] = "Stormwind City",
	["King Magni Bronzebeard"] = "Ironforge", ["Magni Bronzebeard"] = "Ironforge",
	["High Tinker Mekkatorque"] = "Ironforge", ["Royal Historian Archesonus"] = "Ironforge",
	["Prospector Stormpike"] = "Ironforge", ["Historian Karnik"] = "Ironforge",
	["Tyrande Whisperwind"] = "Darnassus", ["Arch Druid Fandral Staghelm"] = "Darnassus",
	["Fandral Staghelm"] = "Darnassus",
	["Warchief Thrall"] = "Orgrimmar", ["Thrall"] = "Orgrimmar",
	["Lady Sylvanas Windrunner"] = "Undercity", ["Sylvanas Windrunner"] = "Undercity",
	["Varimathras"] = "Undercity", ["Bethor Iceshard"] = "Undercity",
	["Cairne Bloodhoof"] = "Thunder Bluff", ["Magatha Grimtotem"] = "Thunder Bluff",
}

-- Towns and short names quest text uses for a zone.
local TOWNS = {
	["Stormwind"] = "Stormwind City", ["Goldshire"] = "Elwynn Forest",
	["Sentinel Hill"] = "Westfall", ["Lakeshire"] = "Redridge Mountains",
	["Darkshire"] = "Duskwood", ["Booty Bay"] = "Stranglethorn Vale",
	["Thelsamar"] = "Loch Modan", ["Menethil Harbor"] = "Wetlands",
	["Southshore"] = "Hillsbrad Foothills", ["Tarren Mill"] = "Hillsbrad Foothills",
	["Aerie Peak"] = "The Hinterlands", ["Refuge Pointe"] = "Arathi Highlands",
	["Hammerfall"] = "Arathi Highlands", ["Kargath"] = "Badlands",
	["Thorium Point"] = "Searing Gorge", ["Morgan's Vigil"] = "Burning Steppes",
	["Flame Crest"] = "Burning Steppes", ["Nethergarde Keep"] = "Blasted Lands",
	["Stonard"] = "Swamp of Sorrows", ["Grom'gol"] = "Stranglethorn Vale",
	["Chillwind Camp"] = "Western Plaguelands", ["Light's Hope Chapel"] = "Eastern Plaguelands",
	["The Sepulcher"] = "Silverpine Forest", ["Brill"] = "Tirisfal Glades",
	["Kharanos"] = "Dun Morogh", ["Auberdine"] = "Darkshore",
	["Astranaar"] = "Ashenvale", ["Splintertree Post"] = "Ashenvale",
	["Stonetalon Peak"] = "Stonetalon Mountains", ["Sun Rock Retreat"] = "Stonetalon Mountains",
	["Nijel's Point"] = "Desolace", ["Shadowprey Village"] = "Desolace",
	["Feathermoon Stronghold"] = "Feralas", ["Camp Mojache"] = "Feralas",
	["Theramore"] = "Dustwallow Marsh", ["Brackenwall Village"] = "Dustwallow Marsh",
	["Ratchet"] = "The Barrens", ["The Crossroads"] = "The Barrens", ["Camp Taurajo"] = "The Barrens",
	["Freewind Post"] = "Thousand Needles", ["Gadgetzan"] = "Tanaris",
	["Marshal's Refuge"] = "Un'Goro Crater", ["Talonbranch Glade"] = "Felwood",
	["Bloodvenom Post"] = "Felwood", ["Everlook"] = "Winterspring",
	["Cenarion Hold"] = "Silithus", ["Talrendis Point"] = "Azshara",
	["Razor Hill"] = "Durotar", ["Bloodhoof Village"] = "Mulgore",
	["Dolanaar"] = "Teldrassil", ["Rut'theran Village"] = "Teldrassil",
}

-- NPCs you've talked to: name -> { mapID, x, y, at }, saved for the account.
local function learnedNPCs()
	PC.db.questNPCs = PC.db.questNPCs or {}
	return PC.db.questNPCs
end

-- Talking to an NPC (quest, gossip, vendor...): you stand next to them, so
-- your spot is theirs. Not inside instances (their maps don't line up).
local function noteNPC()
	if IsInInstance() or not UnitExists("npc") or UnitIsPlayer("npc") then return end
	local name = UnitName("npc")
	if type(name) ~= "string" or (issecretvalue and issecretvalue(name)) or name == "" then return end
	local map = C_Map.GetBestMapForUnit("player")
	local pos = map and C_Map.GetPlayerMapPosition(map, "player")
	if not pos then return end
	local x, y = pos:GetXY()
	if not (x and y) or (x == 0 and y == 0) then return end
	learnedNPCs()[name] = { mapID = map, x = x, y = y, at = time() }
end

-- Zone maps by name (no continents, caves or dungeon maps), built once.
local zoneNames
local function zonesByName()
	if zoneNames then return zoneNames end
	mapNamed("") -- builds mapsByName
	zoneNames = {}
	for name, id in pairs(mapsByName or {}) do
		local ok, info = pcall(C_Map.GetMapInfo, id)
		if ok and info and Enum and Enum.UIMapType and info.mapType == Enum.UIMapType.Zone then
			zoneNames[name] = id
		end
	end
	return zoneNames
end

-- Subzones (Andorhal, Chillwind Camp...) of a zone and where they are, read
-- from the game's own map: the areas you've explored at each point of a grid
-- over it, each area's spot the middle of its points. Built once per zone,
-- when a quest there has no marker (Araj's Scarab, 2026-12-30: "Focus Quest -
-- Western Plaguelands" while standing in it). Unexplored areas don't show.
local SUBZONE_GRID = 50
local subzoneCache = {}
local function subzoneSpots(mapID)
	if subzoneCache[mapID] then return subzoneCache[mapID] end
	local spots = {}
	subzoneCache[mapID] = spots
	local getIDs = C_MapExplorationInfo and C_MapExplorationInfo.GetExploredAreaIDsAtPosition
	if not (getIDs and C_Map.GetAreaInfo and CreateVector2D) then return spots end
	local sums = {}
	for i = 0, SUBZONE_GRID - 1 do
		for j = 0, SUBZONE_GRID - 1 do
			local x, y = (i + 0.5) / SUBZONE_GRID, (j + 0.5) / SUBZONE_GRID
			local ok, ids = pcall(getIDs, mapID, CreateVector2D(x, y))
			if ok and type(ids) == "table" then
				for _, id in ipairs(ids) do
					local t = sums[id] or { x = 0, y = 0, n = 0 }
					t.x, t.y, t.n = t.x + x, t.y + y, t.n + 1
					sums[id] = t
				end
			end
		end
	end
	for id, t in pairs(sums) do
		local ok, name = pcall(C_Map.GetAreaInfo, id)
		if ok and type(name) == "string" and name ~= "" then
			local old = spots[name]
			if not old or t.n > old.n then spots[name] = { x = t.x / t.n, y = t.y / t.n, n = t.n } end
		end
	end
	return spots
end

-- The place named first in `text`: { mapID, x?, y?, name } or nil.
-- subzoneMap: also look for that zone's subzones (with their spots).
local function placeIn(text, subzoneMap)
	if type(text) ~= "string" or text == "" then return nil end
	local best, bestAt, bestLen
	-- Whole words only: "Brill" isn't in "Brilliant".
	local function findWord(name)
		local from = 1
		while true do
			local s, e = string.find(text, name, from, true)
			if not s then return nil end
			local before, after = text:sub(s - 1, s - 1), text:sub(e + 1, e + 1)
			if not before:match("%w") and not after:match("%w") then return s end
			from = s + 1
		end
	end
	local function try(name, mapID, x, y)
		if not mapID or name == "" then return end
		local at = findWord(name)
		if not at then return end
		if not best or at < bestAt or (at == bestAt and (#name > bestLen or (#name == bestLen and x and not best.x))) then
			best, bestAt, bestLen = { mapID = mapID, x = x, y = y, name = name }, at, #name
		end
	end
	for name, l in pairs(learnedNPCs()) do try(name, l.mapID, l.x, l.y) end
	for name, zone in pairs(NPC_ZONES) do try(name, mapNamed(zone)) end
	for name, zone in pairs(TOWNS) do try(name, mapNamed(zone)) end
	for name, id in pairs(zonesByName()) do try(name, id) end
	if subzoneMap then
		for name, spot in pairs(subzoneSpots(subzoneMap)) do try(name, subzoneMap, spot.x, spot.y) end
	end
	return best
end

-- The quest's "Speak with..." summary. GetQuestLogQuestText takes a log index
-- on newer clients but only reads the SELECTED quest on older ones, which
-- would hand back another quest's text: so it's only trusted when the quest
-- is the selected one, or once two different quests gave two different texts.
local summaryCache, indexArgWorks = {}, nil
local function readSummary(index)
	local ok, _, objectives = pcall(GetQuestLogQuestText, index)
	if ok and type(objectives) == "string" and objectives ~= "" then return objectives end
	return nil
end
local function questSummary(questID)
	if summaryCache[questID] then return summaryCache[questID] end
	if not (GetQuestLogQuestText and C_QuestLog.GetLogIndexForQuestID) then return nil end
	local ok, index = pcall(C_QuestLog.GetLogIndexForQuestID, questID)
	if not (ok and index) then return nil end
	local selected
	if C_QuestLog.GetSelectedQuest then
		local okS, s = pcall(C_QuestLog.GetSelectedQuest)
		selected = okS and s
	end
	local text
	if selected == questID then
		text = readSummary()
	else
		if indexArgWorks == nil then
			-- Probe once: another quest's text must differ from this one's.
			for i = 1, C_QuestLog.GetNumQuestLogEntries() do
				local e = C_QuestLog.GetInfo(i)
				if e and not e.isHeader and e.questID ~= questID then
					local a, b = readSummary(index), readSummary(i)
					if a and b then indexArgWorks = (a ~= b) end
					break
				end
			end
		end
		if indexArgWorks then text = readSummary(index) end
	end
	summaryCache[questID] = text
	return text
end

-- Where the quest's text says to go: { mapID, x?, y?, name } or nil.
-- Unfinished objectives first, then the summary. The summary often names the
-- turn-in town too ("...and return to Lakeshire"), so it's only read when the
-- game gives the quest no map of its own (withSummary).
local function questPlaceFromText(questID, withSummary)
	if C_QuestLog.GetQuestObjectives then
		local ok, objs = pcall(C_QuestLog.GetQuestObjectives, questID)
		if ok and objs then
			for pass = 1, 2 do
				for _, o in ipairs(objs) do
					if (pass == 1) == (not o.finished) then
						local p = placeIn(o.text)
						if p then return p end
					end
				end
			end
		end
	end
	return withSummary and placeIn(questSummary(questID)) or nil
end

-- Quests whose text never says where to go, where the game's own map for
-- them is only where you picked them up (The Dragon's Eye: "search the
-- world for a being...", game map Stormwind, turned in to Haleh in
-- Mazthoril, Winterspring). Title -> place text, read like quest text: an
-- NPC you've talked to gives a spot, else a subzone you've explored, else
-- the zone. Add more here as they turn up.
local QUEST_HINTS = {
	["The Dragon's Eye"] = "Haleh, Mazthoril, Winterspring",
}

local function hintPlace(questID)
	local okT, title = pcall(C_QuestLog.GetTitleForQuestID, questID)
	local hint = okT and title and QUEST_HINTS[title]
	if not hint then return nil end
	local p = placeIn(hint)
	if not p or p.x then return p end
	-- No spot yet (Haleh not met): an explored subzone it names gives one.
	-- Names with no spot are dropped first, or they'd win for coming first.
	local text = hint
	for _ = 1, 5 do
		local sub = placeIn(text, p.mapID)
		if not sub then break end
		if sub.x and sub.mapID == p.mapID then return sub end
		local a, b = string.find(text, sub.name, 1, true)
		if not a then break end
		text = text:sub(1, a - 1) .. text:sub(b + 1)
	end
	return p
end

-- A subzone of `mapID` named in the quest's objectives or summary, with its
-- spot, or nil. Only for a zone map (not a city or a dungeon).
local function subzonePlace(questID, mapID)
	if not mapID then return nil end
	local okI, info = pcall(C_Map.GetMapInfo, mapID)
	if not (okI and info and Enum and Enum.UIMapType and info.mapType == Enum.UIMapType.Zone) then return nil end
	local function found(text)
		local p = placeIn(text, mapID)
		if p and p.x and p.mapID == mapID then return p end
	end
	if C_QuestLog.GetQuestObjectives then
		local ok, objs = pcall(C_QuestLog.GetQuestObjectives, questID)
		if ok and objs then
			for _, o in ipairs(objs) do
				local p = not o.finished and found(o.text)
				if p then return p end
			end
		end
	end
	return found(questSummary(questID))
end

-- The quest's place when it has no marker on your map, best source first:
-- its objectives' text, the game's map for it, its summary's text, its log
-- header. Returns (uiMapID, dungeonName, spot) where spot has x/y if known.
-- Known only as a zone: a subzone the quest names gives it a spot.
local function questPlace(questID)
	local hint = hintPlace(questID)
	if hint then return hint.mapID, nil, hint end
	local gameMap = getQuestUiMapID(questID)
	local p = questPlaceFromText(questID, not gameMap)
	if p then
		if not p.x then p = subzonePlace(questID, p.mapID) or p end
		return p.mapID, nil, p
	end
	if gameMap then return gameMap, nil, subzonePlace(questID, gameMap) end
	return questPlaceFromHeader(questID)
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
	local questUiMapID, dungeon = questPlace(focusedQuestID)
	if not questUiMapID then return nil end

	local label = mapName(questUiMapID)
	if not label then return nil end
	if dungeon then label = dungeon .. " - " .. label end -- "Krol'dok Stronghold - Riverglades"

	local playerUiMapID = C_Map.GetBestMapForUnit("player")
	-- You're in that zone and still nothing to point at: say so, rather than
	-- only naming the zone you're standing in.
	if playerUiMapID == questUiMapID and not dungeon then label = label .. " - no map marker" end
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
				if not (x and y) then
					-- An NPC you've met named in the quest text, or a dungeon
					-- quest's entrance, in the zone you're in: point there.
					local _, _, spot = questPlace(info.questID)
					if spot and spot.x and spot.y then
						x, y = convertSpot(spot.mapID, spot.x, spot.y, uiMapID)
					end
				end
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
-- /wf questzone: test window, everything the game says about WHERE the
-- focused quest is (built 2026-12-12 because a focused dungeon quest showed
-- no zone/continent on the compass).
-- ---------------------------------------------------------------------------
local function chainText(id)
	local parts, seen = {}, {}
	while id and id ~= 0 and not seen[id] do
		seen[id] = true
		local ok, info = pcall(C_Map.GetMapInfo, id)
		if not ok or not info then parts[#parts + 1] = tostring(id) .. "(?)"; break end
		parts[#parts + 1] = string.format("%s [%d, type %s]", tostring(info.name), id, tostring(info.mapType))
		id = info.parentMapID
	end
	return table.concat(parts, " > ")
end

local function questZoneTest()
	local lines = { "Wayfinder quest zone test " .. date("%Y-%m-%d %H:%M"), "" }
	local function add(s) lines[#lines + 1] = s end
	local function try(label, f, ...)
		local r = { pcall(f, ...) }
		if not r[1] then add(label .. ": ERROR " .. tostring(r[2])); return end
		local out = {}
		for i = 2, math.max(2, select("#", unpack(r))) do out[#out + 1] = tostring(r[i]) end
		add(label .. ": " .. table.concat(out, ", "))
		return unpack(r, 2)
	end

	local id = getFocusedQuestID()
	add("focused questID: " .. tostring(id))
	if not id or id == 0 then
		PC.ShowCopyableText("Wayfinder quest zone test", table.concat(lines, "\n") .. "\n\nNo quest is focused.")
		return
	end
	add("title: " .. tostring(C_QuestLog.GetTitleForQuestID and C_QuestLog.GetTitleForQuestID(id)))
	local me = C_Map.GetBestMapForUnit("player")
	add("you are on: " .. (me and chainText(me) or "nil"))
	add("")

	if _G.GetQuestUiMapID then
		local m = try("GetQuestUiMapID", _G.GetQuestUiMapID, id)
		if m and m ~= 0 then add("  = " .. chainText(m)) end
	else add("GetQuestUiMapID: missing") end
	if C_QuestLog.GetNextWaypoint then
		local m = try("C_QuestLog.GetNextWaypoint (map, x, y)", C_QuestLog.GetNextWaypoint, id)
		if m and m ~= 0 then add("  = " .. chainText(m)) end
	end
	if C_QuestLog.GetNextWaypointText then try("C_QuestLog.GetNextWaypointText", C_QuestLog.GetNextWaypointText, id) end
	if C_QuestLog.GetDistanceSqToQuest then try("C_QuestLog.GetDistanceSqToQuest", C_QuestLog.GetDistanceSqToQuest, id) end
	if C_QuestLog.GetQuestTagInfo then
		local ok, tag = pcall(C_QuestLog.GetQuestTagInfo, id)
		if ok and type(tag) == "table" then
			local t = {}
			for k, v in pairs(tag) do t[#t + 1] = k .. "=" .. tostring(v) end
			add("C_QuestLog.GetQuestTagInfo: " .. table.concat(t, ", "))
		else add("C_QuestLog.GetQuestTagInfo: " .. tostring(tag)) end
	end
	if _G.GetQuestTagInfo then try("GetQuestTagInfo (old)", _G.GetQuestTagInfo, id) end

	-- The quest log header it sits under (in this era, the zone or dungeon name).
	local header, info
	for i = 1, C_QuestLog.GetNumQuestLogEntries() do
		local e = C_QuestLog.GetInfo(i)
		if e and e.isHeader then header = e.title
		elseif e and e.questID == id then info = e; break end
	end
	add("")
	add("quest log header: " .. tostring(header))
	if info then
		local t = {}
		for k, v in pairs(info) do if type(v) ~= "table" then t[#t + 1] = k .. "=" .. tostring(v) end end
		table.sort(t)
		add("quest log info: " .. table.concat(t, ", "))
	end

	add("")
	add("quest summary (when readable): " .. tostring(questSummary(id)))
	local tp = questPlaceFromText(id, true)
	add("place named in the quest text: " .. (tp and (tp.name .. " -> " .. chainText(tp.mapID)
		.. (tp.x and string.format(" at %.1f, %.1f", tp.x * 100, tp.y * 100) or " (zone only)")) or "none"))
	local qm, qd, qs = questPlace(id)
	add("place Wayfinder uses: " .. (qm and chainText(qm) or "none") .. (qd and (" (dungeon " .. qd .. ")") or "")
		.. ((qs and qs.x) and string.format(" at %.1f, %.1f (%s)", qs.x * 100, qs.y * 100, tostring(qs.name)) or ""))
	local zm = qm or me
	if zm then
		local names = {}
		for name in pairs(subzoneSpots(zm)) do names[#names + 1] = name end
		table.sort(names)
		add("explored subzones of " .. tostring(mapName(zm)) .. ": " .. (#names > 0 and table.concat(names, ", ") or "none found"))
	end
	local nNPC = 0
	for _ in pairs(learnedNPCs()) do nNPC = nNPC + 1 end
	add("NPCs learned so far: " .. nNPC)

	local e = dungeonEntrance(header)
	add("dungeon entrance Wayfinder uses: " .. (e and (chainText(e.mapID)
		.. (e.x and string.format(" at %.1f, %.1f", e.x * 100, e.y * 100) or " (zone only)")) or "none"))
	local n = 0
	for name, l in pairs(learned()) do
		n = n + 1
		add(string.format("  learned: %s -> %s at %.1f, %.1f", name, tostring(l.mapID), (l.x or 0) * 100, (l.y or 0) * 100))
	end
	if n == 0 then add("  learned: none yet") end

	-- Maps with the header's name, anywhere under the world map.
	add("")
	if header then
		local found = 0
		for _, root in ipairs({ 946, 947 }) do
			local ok, kids = pcall(C_Map.GetMapChildrenInfo, root, nil, true)
			if ok and kids then
				for _, k in ipairs(kids) do
					if k.name == header then
						found = found + 1
						add("map named like the header: " .. chainText(k.mapID))
					end
				end
				if found > 0 then break end
			end
		end
		if found == 0 then add("no map named '" .. header .. "' under the world map") end
	end

	PC.ShowCopyableText("Wayfinder quest zone test", table.concat(lines, "\n"))
end

function Quests.ZoneTest()
	local ok, err = pcall(questZoneTest)
	if not ok then
		PC.ShowCopyableText("Wayfinder quest zone test - ERROR",
			"The test hit an error:\n\n" .. tostring(err) .. "\n\n" .. (debugstack and debugstack() or ""))
	end
end

-- ---------------------------------------------------------------------------
-- /wf focuswatch: records where the game says the focused quest is
-- ---------------------------------------------------------------------------
-- Run it, do the quest, run it again: a window lists every change, every
-- half second, in what the game reports for the focused quest (its next
-- waypoint, every map marker it has on your map, its objectives) and the spot
-- the compass picked. For quests whose compass marker doesn't move on to the
-- next objective.
local watchFrame, watchLines, watchLast, watchStart

local function fmtXY(x, y)
	if not (x and y) then return "none" end
	return string.format("%.1f, %.1f", x * 100, y * 100)
end

local function focusSnapshot()
	local id = getFocusedQuestID()
	if not id then return "no quest focused" end
	local map = C_Map.GetBestMapForUnit("player")
	local t = { "quest " .. id .. " (" .. tostring(C_QuestLog.GetTitleForQuestID and C_QuestLog.GetTitleForQuestID(id)) .. "), you on map " .. tostring(map) }

	if C_QuestLog.GetNextWaypoint then
		local ok, wm, wx, wy = pcall(C_QuestLog.GetNextWaypoint, id)
		t[#t + 1] = "  next waypoint: " .. (ok and wm and ("map " .. tostring(wm) .. " at " .. fmtXY(wx, wy)) or "none")
	end
	if C_QuestLog.GetNextWaypointForMap and map then
		local ok, wx, wy = pcall(C_QuestLog.GetNextWaypointForMap, id, map)
		t[#t + 1] = "  next waypoint on your map: " .. (ok and fmtXY(wx, wy) or "none")
	end
	local n = 0
	if C_QuestLog.GetQuestsOnMap and map then
		local ok, pois = pcall(C_QuestLog.GetQuestsOnMap, map)
		for _, p in ipairs(ok and pois or {}) do
			if p.questID == id then
				n = n + 1
				local extra = {}
				for k, v in pairs(p) do
					if k ~= "questID" and k ~= "x" and k ~= "y" and type(v) ~= "table" then extra[#extra + 1] = k .. "=" .. tostring(v) end
				end
				table.sort(extra)
				t[#t + 1] = "  map marker " .. n .. ": " .. fmtXY(p.x, p.y) .. (#extra > 0 and ("  " .. table.concat(extra, ", ")) or "")
			end
		end
	end
	if n == 0 then t[#t + 1] = "  map markers on your map: none" end
	if C_QuestLog.GetQuestObjectives then
		local ok, objs = pcall(C_QuestLog.GetQuestObjectives, id)
		for i, o in ipairs(ok and objs or {}) do
			t[#t + 1] = string.format("  objective %d: %s%s", i, tostring(o.text), o.finished and " (done)" or "")
		end
	end
	local x, y = map and findPosition(id, map, buildPOICache(map))
	t[#t + 1] = "  compass points at: " .. fmtXY(x, y)
	return table.concat(t, "\n")
end

local function focusWatchStop()
	watchFrame:SetScript("OnUpdate", nil)
	watchLines[#watchLines + 1] = string.format("\n[%.1fs] stopped", GetTime() - watchStart)
	PC.ShowCopyableText("Wayfinder focus watch", table.concat(watchLines, "\n"))
	watchLines = nil
end

function Quests.FocusWatch()
	watchFrame = watchFrame or CreateFrame("Frame")
	if watchLines then return focusWatchStop() end
	watchLines, watchLast, watchStart = {}, nil, GetTime()
	print("|cff33ff99Wayfinder|r focus watch started. Do the quest, then type /wf focuswatch again to see the log.")
	local acc = 0
	watchFrame:SetScript("OnUpdate", function(_, elapsed)
		acc = acc + elapsed
		if acc < 0.5 then return end
		acc = 0
		local ok, snap = pcall(focusSnapshot)
		if not ok then snap = "error: " .. tostring(snap) end
		if snap ~= watchLast then
			watchLast = snap
			watchLines[#watchLines + 1] = string.format("[%.1fs]\n%s", GetTime() - watchStart, snap)
			if #watchLines >= 200 then focusWatchStop() end
		end
	end)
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

-- Inside a dungeon the game gives no quest distances (positions are hidden
-- there), so the sort can't go by distance. Instead that dungeon's quests
-- go to the top: a quest belongs to it when its quest log header is the
-- dungeon's name (aliases and wings count: "Scarlet Monastery: Library").
local function currentDungeon()
	local inside, kind = IsInInstance()
	if not inside or (kind ~= "party" and kind ~= "raid") then return nil end
	return (GetInstanceInfo())
end

local function dungeonKey(name)
	if type(name) ~= "string" then return nil end
	name = ALIASES[name] or name
	name = baseName(name)
	return (ALIASES[name] or name):lower()
end

-- The zone a map belongs to (caves, buildings and city districts walk up to it).
local function zoneOf(map)
	local guard = 0
	while map and guard < 10 do
		local info = C_Map.GetMapInfo(map)
		if not info or info.mapType <= 3 or not info.parentMapID or info.parentMapID == 0 then break end
		map = info.parentMapID
		guard = guard + 1
	end
	return map
end

-- The zone you're in.
local function zoneMap()
	return zoneOf(C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player"))
end

-- Outside dungeons, the quests of the zone you're in go to the top (then
-- nearest first): a quest belongs to the zone when its quest log header is
-- the zone's name, or a dungeon whose entrance is in the zone. Returns what
-- counts as "here" ({ keys, zone, dungeon }) and its name.
local function hereKeys()
	local dungeon = currentDungeon()
	if dungeon then return { keys = { [dungeonKey(dungeon)] = true }, dungeon = dungeon }, dungeon end
	local keys, name = {}, nil
	local map = zoneMap()
	local info = map and C_Map.GetMapInfo(map)
	if info and info.name then keys[dungeonKey(info.name)] = true; name = info.name end
	for _, f in ipairs({ _G.GetRealZoneText, _G.GetZoneText }) do
		local ok, z = pcall(f)
		if ok and type(z) == "string" and z ~= "" then keys[dungeonKey(z)] = true; name = name or z end
	end
	return { keys = keys, zone = map, entranceOf = {} }, name
end

-- A name Wayfinder knows as a dungeon (its list, aliases, wings, learned).
local function isDungeonName(name)
	if not name then return false end
	for _, n in ipairs({ name, ALIASES[name], baseName(name) }) do
		if n and (DUNGEONS[n] or learned()[n]) then return true end
	end
	return false
end

-- The player's report, 2026-12-24: of three Blackrock Depths quests, the two
-- with a map marker in Burning Steppes went to the top and the one without
-- ("Travel to Blackrock Mountain...") sank to 8th. The game's marker for one
-- quest of a dungeon sits at its entrance, so it stands in for the entrance
-- for every quest under that dungeon's header, when nothing better is known.
local function markerEntrance(header, here)
	if not here.zone then return nil end
	if here.pois == nil then here.pois = buildPOICache(here.zone) or false end
	if not here.pois then return nil end
	local current
	for i = 1, C_QuestLog.GetNumQuestLogEntries() do
		local e = C_QuestLog.GetInfo(i)
		if e and e.isHeader then current = e.title
		elseif e and current == header and e.questID then
			local poi = here.pois[e.questID]
			if poi and poi.x and poi.y then return { mapID = here.zone, x = poi.x, y = poi.y } end
		end
	end
	return nil
end

-- The entrance of a dungeon header whose entrance is in the zone you're in, or nil.
local function entranceHere(header, here)
	if not (header and here.zone) then return nil end
	local cached = here.entranceOf[header]
	if cached ~= nil then return cached or nil end
	local e = dungeonEntrance(header)
	if not (e and e.mapID and zoneOf(e.mapID) == here.zone) then e = nil end
	if not e and isDungeonName(header) then e = markerEntrance(header, here) end
	here.entranceOf[header] = e or false
	return e
end

-- "zone" for a quest under the zone's header, "dungeon" for one of a dungeon
-- in this zone (or the dungeon you're in), nil for anything else.
local function headerHere(header, here)
	if not header then return nil end
	if here.keys[dungeonKey(header)] then return here.dungeon and "dungeon" or "zone" end
	if entranceHere(header, here) then return "dungeon" end
	return nil
end

-- A header that isn't a place: a class ("Hunter"), a profession, "Seasonal"...
local function notAPlace(header)
	return header ~= nil and not mapNamed(header) and not dungeonEntrance(header)
end

-- For quests under such a header: is it in the zone you're in, going by the
-- game's map for the quest or its marker on this zone's map?
local function questInZone(questID, here)
	if not here.zone then return false end
	local m = getQuestUiMapID(questID)
	if m and zoneOf(m) == here.zone then return true end
	if here.pois == nil then here.pois = buildPOICache(here.zone) or false end
	return here.pois and here.pois[questID] ~= nil or false
end

-- headerHere plus quests under a non-place header that are in this zone.
local function questHere(questID, header, here)
	local kind = headerHere(header, here)
	if kind then return kind end
	if notAPlace(header) and questInZone(questID, here) then return "zone" end
	return nil
end

local function isHere(questID, here)
	return questHere(questID, questHeader(questID), here) ~= nil
end

-- Squared yards from you to a spot on a map, or nil.
local function distSqTo(mapID, x, y)
	local pos = C_Map.GetPlayerMapPosition and C_Map.GetPlayerMapPosition(mapID, "player")
	local px, py
	if pos then px, py = pos:GetXY() end
	if not (px and py) or (px == 0 and py == 0) then return nil end
	if C_Map.GetMapWorldSize then
		local ok, w, h = pcall(C_Map.GetMapWorldSize, mapID)
		if ok and w and w > 0 and h and h > 0 then
			local dx, dy = (px - x) * w, (py - y) * h
			return dx * dx + dy * dy
		end
	end
	if C_Map.GetWorldPosFromMapPos and CreateVector2D then
		local ok1, c1, a = pcall(C_Map.GetWorldPosFromMapPos, mapID, CreateVector2D(px, py))
		local ok2, c2, b = pcall(C_Map.GetWorldPosFromMapPos, mapID, CreateVector2D(x, y))
		if ok1 and ok2 and a and b and c1 == c2 then
			local ax, ay = a:GetXY()
			local bx, by = b:GetXY()
			return (ax - bx) ^ 2 + (ay - by) ^ 2
		end
	end
	return nil
end

-- Squared yards to the quest. A quest of a dungeon in the zone you're in
-- measures to the dungeon's entrance (when Wayfinder knows where it is).
local function questDistSq(id, here)
	if here and here.zone then
		local e = entranceHere(questHeader(id), here)
		if e and e.x and e.y then
			local d = distSqTo(e.mapID, e.x, e.y)
			if d then return d, "entrance" end
		end
	end
	local ok, d = pcall(C_QuestLog.GetDistanceSqToQuest, id)
	if not ok or type(d) ~= "number" or (_G.issecretvalue and _G.issecretvalue(d)) then return nil end
	return d
end

-- Makes sure every quest of the zone (or dungeon) you're in is on the
-- tracker. The game tracks at most 25: when it's full, a quest from
-- somewhere else makes room, the one with no distance or the farthest first.
-- Untracked ones come back the same way when you reach their zone.
-- wanted(questID, header) picks the quests to track (default: this zone's).
local function trackHere(here, wanted)
	wanted = wanted or function(id, h) return questHere(id, h, here) end
	if not (C_QuestLog.GetNumQuestLogEntries and C_QuestLog.GetInfo) then return end
	local max = (C_QuestLog.GetMaxNumQuestsCanWatch and C_QuestLog.GetMaxNumQuestsCanWatch())
		or _G.MAX_WATCHABLE_QUESTS or 25
	local watched, count = {}, 0
	for i = 1, C_QuestLog.GetNumQuestWatches() do
		local id = C_QuestLog.GetQuestIDForQuestWatchIndex(i)
		if id then watched[id] = true; count = count + 1 end
	end
	-- this zone's quests from the quest log, and every quest's header
	local want, headerOf, header = {}, {}, nil
	for i = 1, C_QuestLog.GetNumQuestLogEntries() do
		local e = C_QuestLog.GetInfo(i)
		if e and e.isHeader then header = e.title
		elseif e and e.questID and e.questID ~= 0 and not e.isHidden then
			headerOf[e.questID] = header
			if wanted(e.questID, header) and not watched[e.questID] then want[#want + 1] = e.questID end
		end
	end
	if #want == 0 then return end
	-- quests from elsewhere that can make room, worst first
	local spare = {}
	for id in pairs(watched) do
		local h = headerOf[id]
		if not wanted(id, h) then spare[#spare + 1] = { id = id, d = questDistSq(id) or math.huge } end
	end
	table.sort(spare, function(a, b) return a.d > b.d end)
	for _, id in ipairs(want) do
		if count >= max then
			local out = table.remove(spare, 1)
			if not out then break end
			pcall(C_QuestLog.RemoveQuestWatch, out.id)
			count = count - 1
		end
		if pcall(C_QuestLog.AddQuestWatch, id) then count = count + 1 end
	end
end

-- Ready to hand in: objectives done (or a quest with none to do).
local function readyToTurnIn(id)
	for _, f in ipairs({ C_QuestLog.ReadyForTurnIn, C_QuestLog.IsComplete }) do
		if f then
			local ok, v = pcall(f, id)
			if ok and v == true then return true end
		end
	end
	return false
end

-- mode "turnin" (the check-mark button): every quest ready to hand in gets
-- tracked and goes to the top, nearest first; everything else follows by
-- distance alone. Otherwise (zone changes, the circle-arrow): this zone's
-- quests first.
local pendingMode
function Quests.SortTracker(mode)
	if not (C_QuestLog.GetNumQuestWatches and C_QuestLog.AddQuestWatch and C_QuestLog.RemoveQuestWatch
		and C_QuestLog.GetDistanceSqToQuest) then return false end
	if InCombatLockdown() or UnitOnTaxi("player") then
		sortPending = true
		pendingMode = mode
		return false
	end
	sortPending = false
	pendingMode = nil
	local here = hereKeys()
	if mode == "turnin" then
		pcall(trackHere, here, function(id) return readyToTurnIn(id) end)
	else
		pcall(trackHere, here)
	end
	local list = {}
	for i = 1, C_QuestLog.GetNumQuestWatches() do
		local id = C_QuestLog.GetQuestIDForQuestWatchIndex(i)
		if id then
			local wt = C_QuestLog.GetQuestWatchType and C_QuestLog.GetQuestWatchType(id)
			local top, d
			if mode == "turnin" then
				-- 0 = ready to hand in (top), 1 = the rest; plain distance (a
				-- finished dungeon quest is handed in outside, not at the entrance)
				top, d = readyToTurnIn(id) and 0 or 1, questDistSq(id)
			else
				-- 0 for this zone's (or dungeon's) quests (top), 1 for everything else
				top, d = isHere(id, here) and 0 or 1, questDistSq(id, here)
			end
			list[#list + 1] = { id = id, d = d or math.huge, i = i, wt = wt, here = top }
		end
	end
	if #list < 2 then return true, false end
	table.sort(list, function(a, b)
		if a.here ~= b.here then return a.here < b.here end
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
	-- A dungeon counts as its own "zone": walking in sorts its quests to the
	-- top, walking out sorts by distance again.
	local dungeon = currentDungeon()
	if dungeon then return "dungeon:" .. dungeon end
	return zoneMap()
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

	-- The check mark, left of the circle-arrow: hand-ins first.
	local c = CreateFrame("Button", "WayfinderTrackerTurnInButton", header)
	c:SetSize(16, 16)
	c:SetPoint("RIGHT", b, "LEFT", -4, 0)
	c:SetNormalTexture("Interface\\RaidFrame\\ReadyCheck-Ready")
	c:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
	local pop = c:CreateAnimationGroup()
	local grow = pop:CreateAnimation("Scale")
	grow:SetTarget(c:GetNormalTexture())
	grow:SetScale(1.4, 1.4); grow:SetDuration(0.15); grow:SetOrder(1)
	local shrink = pop:CreateAnimation("Scale")
	shrink:SetTarget(c:GetNormalTexture())
	shrink:SetScale(1 / 1.4, 1 / 1.4); shrink:SetDuration(0.15); shrink:SetOrder(2)

	local note = b:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	note:SetPoint("RIGHT", c, "LEFT", -4, 0)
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
		GameTooltip:AddLine("Tracks the quests of the zone you're in (and of dungeons whose entrance is in it, "
			.. "measured to the entrance) and puts them at the top, nearest first, "
			.. "then the rest by distance. If the tracker is full, the farthest quests from elsewhere make room. "
			.. "Inside a dungeon, that dungeon's quests go to the top.", 1, 1, 1, true)
		GameTooltip:Show()
	end)
	b:SetScript("OnLeave", function() GameTooltip:Hide() end)

	c:SetScript("OnClick", function()
		pop:Stop()
		pop:Play()
		local ok, changed = Quests.SortTracker("turnin")
		if ok then
			showResult(changed)
		elseif InCombatLockdown() then
			Quests.flashAfterCombat = true
			flash("In combat", 1, 0.5, 0.25)
		else
			flash("On a flight", 1, 0.5, 0.25)
		end
	end)
	c:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_LEFT")
		GameTooltip:SetText("Hand-ins first")
		GameTooltip:AddLine("Tracks every quest in your quest log that's ready to hand in and puts them at the top, "
			.. "nearest first, then all the other quests by distance. If the tracker is full, the farthest "
			.. "unfinished quests make room. Entering a new zone sorts by zone again.", 1, 1, 1, true)
		GameTooltip:Show()
	end)
	c:SetScript("OnLeave", function() GameTooltip:Hide() end)
	Quests.sortButton = b
	Quests.turnInButton = c
end

function Quests.Init()
	addTrackerButton()
	C_Timer.NewTicker(0.5, function() pcall(noteOutside) end)
	local learnEv = CreateFrame("Frame")
	learnEv:RegisterEvent("PLAYER_ENTERING_WORLD")
	learnEv:SetScript("OnEvent", function() pcall(learnOnArrival) end)
	local npcEv = CreateFrame("Frame")
	for _, e in ipairs({ "GOSSIP_SHOW", "QUEST_GREETING", "QUEST_DETAIL", "QUEST_PROGRESS",
		"QUEST_COMPLETE", "MERCHANT_SHOW", "TRAINER_SHOW" }) do
		pcall(npcEv.RegisterEvent, npcEv, e)
	end
	npcEv:SetScript("OnEvent", function() pcall(noteNPC) end)
	local ev = CreateFrame("Frame")
	for _, e in ipairs({ "PLAYER_ENTERING_WORLD", "ZONE_CHANGED_NEW_AREA", "PLAYER_CONTROL_GAINED",
		"PLAYER_REGEN_ENABLED", "QUEST_ACCEPTED" }) do
		pcall(ev.RegisterEvent, ev, e)
	end
	ev:SetScript("OnEvent", function(_, event)
		if event == "QUEST_ACCEPTED" then
			-- a new quest lands wherever the game puts it: sort it into place
			if PC.db.options.sortQuestsByDistance then
				C_Timer.After(1, function() Quests.SortTracker() end)
			end
		elseif event == "PLAYER_REGEN_ENABLED" then
			if sortPending then
				C_Timer.After(0.5, function()
					local ok, changed = Quests.SortTracker(pendingMode)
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
	local dungeon = currentDungeon()
	local here, hereName = hereKeys()
	if dungeon then lines[#lines + 1] = "  inside dungeon: " .. dungeon .. " (its quests sort to the top)"
	else
		local k = {}
		for name in pairs(here.keys) do k[#k + 1] = name end
		lines[#lines + 1] = "  zone: " .. tostring(hereName) .. " (quests under the headers " .. table.concat(k, " / ")
			.. ", and dungeons whose entrance is in this zone, sort to the top)"
	end
	for i, id in ipairs(ids) do
		local d, extra = distSq(id)
		local ed, via = questDistSq(id, here)
		if via == "entrance" then d, extra = ed, "dungeon entrance" end
		local kind = questHere(id, questHeader(id), here)
		lines[#lines + 1] = string.format("  %d. [%d] %s  -  %s%s  header: %s%s", i, id, title(id),
			d and string.format("%d yd", math.floor(math.sqrt(d) + 0.5)) or "no distance",
			" (" .. (via == "entrance" and "to the dungeon entrance" or "onContinent=" .. tostring(extra)) .. ")",
			tostring(questHeader(id)),
			kind == "dungeon" and "  << this dungeon" or kind == "zone" and "  << this zone" or "")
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
