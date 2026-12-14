-- Wayfinder: PartyTracker.lua
-- Live positions of your current party/raid members, read straight from the
-- client -- no addon-message networking needed for this part. C_Map will
-- report a position for any group member it can resolve, the same technique
-- other group-aware addons use (confirmed against QuestTogether's own code,
-- which is already installed and working on this Forever client).
--
-- Party members are tracked regardless of what zone they're in. A bearing
-- is still only meaningful between two positions expressed in the SAME
-- coordinate space, so when a member is in a different zone than you, this
-- walks both of your maps up through their parent maps (zone -> continent
-- -> ...) to find the closest ancestor map where you BOTH resolve a
-- position (usually the continent), and computes the bearing from there.
-- That's real geography, just coarser -- not a guess. The one genuine
-- ceiling: if there's truly no shared map (different continent, a
-- dungeon/instance, etc.), no bearing exists at all; Compass.lua pins those
-- members to the compass's edge instead of hiding them, so they're still
-- visibly present as you asked, just without a direction.

local PC = Wayfinder
PC.PartyTracker = PC.PartyTracker or {}
local PartyTracker = PC.PartyTracker

function PartyTracker.Init() end

-- No showParty gate here on purpose -- the compass and the map each have
-- their own independent show/hide setting now (showPartyCompass/
-- showPartyMap), so that decision belongs to each caller, not here.
function PartyTracker.GetAll()
	local list = {}
	if not IsInGroup() then return list end

	local units = {}
	if IsInRaid() then
		for i = 1, GetNumGroupMembers() do units[#units + 1] = "raid" .. i end
	else
		for i = 1, GetNumGroupMembers() - 1 do units[#units + 1] = "party" .. i end
	end

	for _, unit in ipairs(units) do
		if UnitExists(unit) and not UnitIsUnit(unit, "player") then
			local ok, mapID = pcall(C_Map.GetBestMapForUnit, unit)
			if ok and mapID then
				list[#list + 1] = { unit = unit, name = UnitName(unit), uiMapID = mapID }
			end
		end
	end
	return list
end

-- The same class color the game itself uses on unit frames/nameplates/the
-- minimap (RAID_CLASS_COLORS keyed by English class token, a long-standing
-- stable Blizzard global). Falls back to a neutral gray if class info
-- hasn't loaded yet for this unit (can briefly happen right as someone
-- comes into range).
function PartyTracker.ClassColor(unit)
	local _, classToken = UnitClass(unit)
	local c = classToken and RAID_CLASS_COLORS and RAID_CLASS_COLORS[classToken]
	if c then
		return { c.r, c.g, c.b }
	end
	return { 0.7, 0.7, 0.7 }
end

-- uiMapID -> {uiMapID, parentMapID, parentMapID's parent, ...} up to the root.
local function mapChain(uiMapID)
	local chain = {}
	local seen = {}
	while uiMapID and uiMapID ~= 0 and not seen[uiMapID] do
		chain[#chain + 1] = uiMapID
		seen[uiMapID] = true
		local ok, info = pcall(C_Map.GetMapInfo, uiMapID)
		uiMapID = ok and info and info.parentMapID
	end
	return chain
end

-- Finds the closest map both you and `unit` can be positioned on, and
-- returns (commonMapID, yourX, yourY, theirX, theirY) -- or nil if no
-- shared map resolves a position for both of you.
function PartyTracker.GetCommonMapPosition(unit, unitMapID)
	local playerMapID = C_Map.GetBestMapForUnit("player")
	if not playerMapID or not unitMapID then return nil end

	local unitAncestors = {}
	for _, id in ipairs(mapChain(unitMapID)) do unitAncestors[id] = true end

	for _, candidate in ipairs(mapChain(playerMapID)) do
		if unitAncestors[candidate] then
			local okP, posP = pcall(C_Map.GetPlayerMapPosition, candidate, "player")
			local okU, posU = pcall(C_Map.GetPlayerMapPosition, candidate, unit)
			if okP and posP and okU and posU then
				local px, py = posP:GetXY()
				local ux, uy = posU:GetXY()
				return candidate, px, py, ux, uy
			end
		end
	end
	return nil
end

-- ---------------------------------------------------------------------------
-- Connections: people OUTSIDE your party you see on the map and compass.
-- (The code says "Favorites"/Fav; players see "connections".)
--
-- Always both ways: asking someone offers your own position too, so once
-- they accept, you see each other. Nothing is ever sent to anyone who
-- hasn't accepted, and each client only sends its OWN position.
--
-- Connections are per ACCOUNT, not per character. Every Wayfinder install
-- has a random account ID (WayfinderDB is account-wide) that goes in every
-- message, so whichever alt someone logs in on, it's recognised as them.
-- Each side learns the other's characters as they show up, and also sends
-- its own list of characters, so a brand-new alt finds you too. Only the
-- character actually logged in sends a position.
--
-- Removing someone leaves a "removed" note behind. That's how the two
-- reasons for "you're not on my list" are told apart:
--   removed on purpose -> they get DEL and drop you, quietly
--   lost their saved settings (reinstall with a wiped WTF, new PC) -> they
--   get WHO, and their side sends one fresh request automatically
--
-- Hidden addon whispers on their own prefix. Forever has no realms, but it
-- has rulesets and chat stays within one; factions can't group either, so
-- both are the game's limits. Layers don't matter for positions: map
-- coordinates are the same world on every layer. Messages (id = sender's
-- account ID, the same on every PC they play on -- see myID):
--   REQ|id|class        please connect           GOT|id    request arrived
--   ACC|id|class        accepted                 DEC|id    declined
--   DEL|id              removed you on purpose   WHO|id    I don't know you
--   HI|id|class         online check             ALTS|id|Name,Name...
--   POS|id|class|uiMapID|x|y|instance   my position (uiMapID 0 = in an instance)
-- ---------------------------------------------------------------------------
PC.Favorites = PC.Favorites or {}
local Fav = PC.Favorites
Fav.PREFIX = "WAYFINDERF" -- <= 16 chars, same on every client

local SEND_INTERVAL = 3    -- seconds between position updates to one online connection
local PROBE_INTERVAL = 60  -- seconds between online checks of one offline character
local PROBE_GAP = 1.5      -- seconds between any two online checks (stay inside the send allowance)
local STALE_AFTER = 20     -- seconds without any message before a connection counts as offline
local ANSWER_WAIT = 10     -- seconds to wait for a request to be received

local live = {}        -- [id] = { char = "First Surname", uiMapID, x, y, class, instance, seen = GetTime() }
local lastSent = {}    -- [id] = GetTime() of our last POS to them
local lastProbe = {}   -- [charKey] = GetTime() of our last HI to that character
local lastProbeAny = 0
local asked = {}       -- [charKey] = GetTime() we sent REQ and haven't had GOT back
local whispered = {}   -- [charKey] = GetTime() we last whispered them (for the "not online" filter)
local toldOff = {}     -- [charKey] = GetTime() we last answered DEL/WHO unasked
local altsSent = {}    -- [id] = true once our character list went out this session
local log = {}         -- last messages, for /wf favtest

local function say(msg) print("|cff33ff99Wayfinder|r " .. msg) end

local function addLog(line)
	log[#log + 1] = date("%H:%M:%S") .. "  " .. line
	if #log > 50 then table.remove(log, 1) end
end

-- WoW Forever has no realms. A character's name is two parts, "First
-- Surname", unique across the whole region, and whispers only reach that
-- exact "First Surname". The game stores the SURNAME where the realm
-- used to be: UnitFullName gives ("First", "Surname"), names come as
-- "First-Surname", and like a realm the surname is left out when it's the
-- same as yours (UnitName("player") is just "First"). Found 2026-12-13;
-- dropping the "-Surname" part sent whispers to the first name alone,
-- and they failed.
-- So: "First-Surname" becomes "First Surname", a bare first name gets the
-- surname passed in (default: none), and anything after an already-spaced
-- name ("First Surname-Something") is dropped.
local function fullNameOf(name, surname)
	if type(name) ~= "string" or (issecretvalue and issecretvalue(name)) then return nil end
	name = name:gsub("%s+", " "):match("^%s*(.-)%s*$")
	local first, rest = name:match("^([^%-]+)%-(.*)$")
	if first then
		first = first:match("^%s*(.-)%s*$")
		rest = rest:match("^([^%-]*)"):match("^%s*(.-)%s*$")
		if first:find(" ") or rest == "" then
			name = first
		else
			name = first .. " " .. rest
		end
	end
	if name == "" then return nil end
	if not name:find(" ") and type(surname) == "string" and surname ~= "" then
		name = name .. " " .. surname
	end
	return name
end
Fav.FullNameOf = fullNameOf

-- Your own surname: the "realm" the game leaves off same-surname names.
local function mySurname()
	local ok, s = pcall(GetRealmName)
	if ok and type(s) == "string" and s ~= "" and not s:find(" ") then return s end
	return nil
end

-- A name the GAME handed us (chat sender, menu, unit): a missing surname
-- means "same as yours", like a missing realm used to.
local function gameName(name, surname)
	if type(surname) ~= "string" or surname == "" then surname = mySurname() end
	return fullNameOf(name, surname)
end

function Fav.UnitFullName(unit)
	local ok, name, surname = pcall(UnitFullName, unit)
	if not (ok and name) then
		ok, name, surname = pcall(UnitName, unit)
		if not ok then return nil end
	end
	return gameName(name, surname)
end

local function keyOf(name)
	local full = fullNameOf(name)
	return full and full:lower()
end

local function displayName(full)
	return fullNameOf(full) or "?"
end
Fav.DisplayName = displayName

local function myFullName()
	return Fav.UnitFullName("player") or "?"
end

local function myClass()
	local _, token = UnitClass("player")
	return token or ""
end

-- Two 31-bit string hashes -> 16 hex digits. Not secure, just stable.
local function hashOf(s)
	local a, b = 7, 13
	for i = 1, #s do
		local c = s:byte(i)
		a = (a * 31 + c) % 2147483647
		b = (b * 131 + c * 7 + i) % 2147483629
	end
	return string.format("%08x%08x", a, b)
end

-- Your account ID. Made from your Battle.net account, so every computer
-- you play on gets the SAME one (a random one per install meant a second
-- PC counted as a stranger). Only the hash is sent, never the BattleTag.
-- Random if the game won't say who you are (older IDs stay known to your
-- connections anyway: a message from a connected character re-keys them).
local bnetChecked = false
local function myID()
	if not bnetChecked then
		bnetChecked = true
		local ok, _, tag = pcall(BNGetInfo)
		if ok and type(tag) == "string" and tag ~= "" and not (issecretvalue and issecretvalue(tag)) then
			PC.db.accountID = "b" .. hashOf("Wayfinder:" .. tag:lower())
		end
	end
	if not PC.db.accountID then
		PC.db.accountID = string.format("%06x%06x%06x", math.random(0, 0xFFFFFF), math.random(0, 0xFFFFFF), time() % 0xFFFFFF)
	end
	return PC.db.accountID
end

-- Account-wide: [their account ID] = { status = "on"|"out"|"in"|"removed",
-- name = last seen character, class, chars = { [charKey] = "First Surname" },
-- reqChar = who asked us, autoAsked = true after a WHO re-request }.
-- An outgoing request before we know their ID is keyed "?" .. charKey.
local function conns()
	PC.db.connections = PC.db.connections or {}
	return PC.db.connections
end

local function rememberChar(e, name, class)
	e.chars = e.chars or {}
	local full = fullNameOf(name)
	if full then
		e.chars[full:lower()] = full
		e.name = full
	end
	if class and class ~= "" then e.class = class end
end

-- The connection a character belongs to (not counting removed ones).
local function findByChar(charKey)
	if not charKey then return nil end
	for id, e in pairs(conns()) do
		if e.status ~= "removed" and e.chars and e.chars[charKey] then return id, e end
	end
	return nil
end

local function changed()
	if PC.Settings and PC.Settings.RefreshFavorites then PC.Settings.RefreshFavorites() end
end

local function send(target, msg)
	local charKey = keyOf(target)
	if not charKey then return end
	whispered[charKey] = GetTime()
	addLog("-> " .. target .. "  " .. msg)
	local ok, err = pcall(C_ChatInfo.SendAddonMessage, Fav.PREFIX, msg, "WHISPER", fullNameOf(target))
	if not ok then addLog("   send failed: " .. tostring(err)) end
end

-- Answers to strangers (DEL/WHO) at most once a minute per character, so
-- nobody can make us whisper on repeat.
local function sendOnce(target, msg)
	local charKey = keyOf(target)
	if charKey and GetTime() - (toldOff[charKey] or -60) >= 60 then
		toldOff[charKey] = GetTime()
		send(target, msg)
	end
end

function Fav.ClassColor(class)
	local c = class and RAID_CLASS_COLORS and RAID_CLASS_COLORS[class]
	if c then return { c.r, c.g, c.b } end
	return { 0.7, 0.7, 0.7 }
end

-- Class icon (or a class-color dot) with a class-color ring behind it --
-- connections have no unit to draw a portrait from, unlike party members.
function Fav.StyleIcon(bg, border, class, dots, alpha, size)
	local c = Fav.ClassColor(class)
	local coords = not dots and class and CLASS_ICON_TCOORDS and CLASS_ICON_TCOORDS[class]
	if coords then
		bg:SetTexture("Interface\\TargetingFrame\\UI-Classes-Circles")
		bg:SetTexCoord(coords[1], coords[2], coords[3], coords[4])
		bg:SetVertexColor(1, 1, 1, alpha)
	else
		bg:SetTexture("Interface\\CHARACTERFRAME\\TempPortraitAlphaMask")
		bg:SetTexCoord(0, 1, 0, 1)
		bg:SetVertexColor(c[1], c[2], c[3], alpha)
	end
	if border then
		border:ClearAllPoints()
		border:SetPoint("CENTER", bg, "CENTER")
		border:SetSize(size + 4, size + 4)
		border:SetVertexColor(c[1], c[2], c[3], alpha)
	end
end

-- The zone a map belongs to: walks up past sub-zone/micro maps.
local function zoneOf(uiMapID)
	local seen = {}
	while uiMapID and uiMapID ~= 0 and not seen[uiMapID] do
		seen[uiMapID] = true
		local ok, info = pcall(C_Map.GetMapInfo, uiMapID)
		if not (ok and info) then return uiMapID end
		if not info.mapType or info.mapType <= 3 then return uiMapID end -- 3 = Zone
		uiMapID = info.parentMapID
	end
	return uiMapID
end
Fav.ZoneOf = zoneOf

function Fav.SameZone(a, b)
	return a and b and zoneOf(a) == zoneOf(b)
end

-- Their position on any map that contains them (their own map, its zone,
-- the continent...), or nil.
function Fav.PositionOn(f, uiMapID)
	if not (f.x and f.uiMapID) then return nil end
	if f.uiMapID == uiMapID then return f.x, f.y end
	if not (C_Map.GetWorldPosFromMapPos and C_Map.GetMapPosFromWorldPos and CreateVector2D) then return nil end
	local ok, cont, world = pcall(C_Map.GetWorldPosFromMapPos, f.uiMapID, CreateVector2D(f.x, f.y))
	if not (ok and cont and world) then return nil end
	local ok2, _, pos = pcall(C_Map.GetMapPosFromWorldPos, cont, world, uiMapID)
	if not (ok2 and pos) then return nil end
	local x, y = pos:GetXY()
	if x and y and x >= 0 and x <= 1 and y >= 0 and y <= 1 then return x, y end
	return nil
end

-- Is this character in your party/raid right now? (Then the party icons show them.)
local function inMyGroup(charKey)
	if not (charKey and IsInGroup()) then return false end
	local raid = IsInRaid()
	for i = 1, GetNumGroupMembers() do
		local unit = raid and ("raid" .. i) or ("party" .. i)
		if UnitExists(unit) then
			if keyOf(Fav.UnitFullName(unit)) == charKey then return true end
		end
	end
	return false
end

local function isOnline(id)
	local l = live[id]
	return l and l.seen and (GetTime() - l.seen) < STALE_AFTER
end

-- Every connection that's online and not in your group:
-- { key, display, class, uiMapID, x, y, instance }
function Fav.GetLive()
	local out = {}
	if not PC.db then return out end
	for id, e in pairs(conns()) do
		local l = live[id]
		if e.status == "on" and isOnline(id) and not inMyGroup(keyOf(l.char)) then
			out[#out + 1] = {
				key = id, display = displayName(l.char), class = l.class or e.class,
				uiMapID = l.uiMapID, x = l.x, y = l.y, instance = l.instance,
			}
		end
	end
	return out
end

-- Sorted list for the settings page: { key, display, class, status, online, where, inGroup }
function Fav.List()
	local out = {}
	if not PC.db then return out end
	for id, e in pairs(conns()) do
		if e.status ~= "removed" then
			local l = live[id]
			local online = e.status == "on" and isOnline(id)
			local where
			if online then
				if l.instance and l.instance ~= "" then
					where = "in " .. l.instance
				elseif l.uiMapID then
					local ok, info = pcall(C_Map.GetMapInfo, zoneOf(l.uiMapID))
					where = ok and info and info.name
				end
			end
			local count = 0
			for _ in pairs(e.chars or {}) do count = count + 1 end
			local display = displayName(online and l.char or e.name)
			if count > 1 then display = display .. string.format(" |cff888888(+%d)|r", count - 1) end
			out[#out + 1] = { key = id, display = display, sortName = (e.name or ""):lower(),
				class = (online and l.class) or e.class, status = e.status, online = online, where = where,
				inGroup = online and inMyGroup(keyOf(l.char)) }
		end
	end
	table.sort(out, function(a, b) return a.sortName < b.sortName end)
	return out
end

local function myPosition()
	local mapID = C_Map.GetBestMapForUnit("player")
	local pos = mapID and C_Map.GetPlayerMapPosition(mapID, "player")
	if pos then
		local x, y = pos:GetXY()
		if type(x) == "number" and not (issecretvalue and issecretvalue(x)) then return mapID, x, y end
	end
	local inside = IsInInstance()
	if inside then return 0, 0, 0, (GetInstanceInfo()) end
	return nil
end

local function sendPosition(id)
	local l = live[id]
	if not (l and l.char) then return end
	local mapID, x, y, instance = myPosition()
	if not mapID then return end
	lastSent[id] = GetTime()
	local inst = (instance or ""):gsub("|", "/")
	send(l.char, string.format("POS|%s|%s|%d|%.4f|%.4f|%s", myID(), myClass(), mapID, x, y, inst))
end

-- Our own characters (seen on this account since 1.11.0), so theirs can
-- find a brand-new alt of ours. Kept under the 255-character message limit.
local function sendAlts(id)
	local l = live[id]
	if not (l and l.char) or altsSent[id] then return end
	altsSent[id] = true
	local msg = "ALTS|" .. myID() .. "|"
	local first = true
	local faction = UnitFactionGroup("player")
	for _, c in pairs(PC.db.myChars or {}) do
		-- Only this faction's: they couldn't whisper the others anyway.
		if c.faction == faction then
			local piece = (first and "" or ",") .. c.name
			if #msg + #piece > 250 then break end
			msg = msg .. piece
			first = false
		end
	end
	if first then return end
	send(l.char, msg)
end

local function goOnline(id, sender, class)
	local l = live[id] or {}
	live[id] = l
	local wasOffline = not (l.seen and (GetTime() - l.seen) < STALE_AFTER)
	l.char = displayName(sender)
	l.seen = GetTime()
	if class and class ~= "" then l.class = class end
	return wasOffline
end

function Fav.Request(name)
	if not PC.db then return end
	local full = fullNameOf(name)
	if not full then return say("usage: /wf fav <first name> <surname>, or target someone and type /wf fav") end
	local charKey = full:lower()
	if charKey == myFullName():lower() or (PC.db.myChars and PC.db.myChars[charKey]) then return say("that's one of your own characters.") end
	local id, e = findByChar(charKey)
	if e and e.status == "on" then return say("you're already connected with " .. displayName(full) .. " in Wayfinder.") end
	if e and e.status == "in" then return Fav.Accept(id) end
	if e and e.status == "out" then return say("still waiting for " .. displayName(full) .. " to answer.") end
	conns()["?" .. charKey] = { status = "out", name = full, chars = { [charKey] = full } }
	asked[charKey] = GetTime()
	send(full, "REQ|" .. myID() .. "|" .. myClass())
	say("asked " .. displayName(full) .. " to connect in Wayfinder. If they accept, you'll both see each other.")
	changed()
end

function Fav.Accept(id)
	local e = conns()[id]
	if not (e and e.status == "in") then return end
	e.status = "on"
	e.autoAsked = nil
	local who = e.reqChar or e.name
	goOnline(id, who, e.class)
	send(who, "ACC|" .. myID() .. "|" .. myClass())
	sendPosition(id)
	sendAlts(id)
	say("you and " .. displayName(who) .. " are now connected in Wayfinder.")
	changed()
end

function Fav.Decline(id)
	local e = conns()[id]
	if not (e and e.status == "in") then return end
	send(e.reqChar or e.name, "DEC|" .. myID())
	conns()[id] = nil
	changed()
end

-- Removes a connection (or cancels/declines a request).
function Fav.Remove(id)
	local e = conns()[id]
	if not e then return end
	local name = displayName(e.name)
	if e.status == "in" then
		return Fav.Decline(id)
	elseif e.status == "on" then
		-- Leave a note: if they check in later, they're told it was on purpose.
		if isOnline(id) then send(live[id].char, "DEL|" .. myID()) end
		e.status = "removed"
		e.autoAsked = nil
		live[id] = nil
		say("removed your Wayfinder connection with " .. name .. ".")
	else -- "out"
		send(e.name, "DEL|" .. myID())
		if id:sub(1, 1) == "?" then conns()[id] = nil else e.status = "removed" end
		say("Wayfinder connection with " .. name .. " cancelled.")
	end
	changed()
end

-- Connection id for a name typed by the player: full "First Surname", or
-- just the first name if only one connection has a character with it.
function Fav.FindKey(name)
	local charKey = keyOf(name)
	if not charKey then return nil end
	local id = findByChar(charKey)
	if id then return id end
	local found
	for cid, e in pairs(conns()) do
		if e.status ~= "removed" then
			for k in pairs(e.chars or {}) do
				if k:match("^(%S+)") == charKey then
					if found and found ~= cid then return nil end -- two people share that first name
					found = cid
				end
			end
		end
	end
	return found
end

function Fav.StatusOf(name)
	local _, e = findByChar(keyOf(name))
	return e and e.status
end

StaticPopupDialogs["WAYFINDER_FAV_REQUEST"] = {
	text = "%s wants to add you to Wayfinder.\n\nIf you accept, you're connected: you'll both see each other on the map, and on the compass when you're in the same zone. "
		.. "It's for your whole account, so your other characters show to them too, and theirs to you.",
	button1 = "Accept",
	button2 = "Decline",
	OnAccept = function(_, id) Fav.Accept(id) end,
	OnCancel = function(_, id, reason)
		if reason == "clicked" then Fav.Decline(id) end -- Escape just leaves it for later (settings page)
	end,
	timeout = 0,
	whileDead = true,
	hideOnEscape = true,
}

local function onMessage(text, rawSender)
	local sender = gameName(rawSender)
	local charKey = keyOf(sender)
	if not charKey or charKey == myFullName():lower() then return end
	addLog("<- " .. sender .. " (" .. tostring(rawSender) .. ")  " .. text)
	local parts = { strsplit("|", text) }
	local kind, id = parts[1], parts[2]
	if not id or id == "" or id:sub(1, 1) == "?" or id == myID() then return end
	local list = conns()
	-- A connected character writing under a new account ID (their ID now
	-- comes from Battle.net, or another PC of theirs): the game vouches for
	-- who sent it, so it's the same person. Move the connection over.
	-- If both IDs already have an entry, they're merged into this one.
	if not (list[id] and list[id].status == "removed") then
		for oldId, old in pairs(list) do
			if oldId ~= id and oldId:sub(1, 1) ~= "?" and old.status ~= "removed" and old.chars and old.chars[charKey] then
				list[oldId], live[oldId], lastSent[oldId], altsSent[oldId] = nil, nil, nil, nil
				local cur = list[id]
				if not cur then
					list[id] = old
				else
					cur.chars = cur.chars or {}
					for k, v in pairs(old.chars) do cur.chars[k] = cur.chars[k] or v end
					if old.status == "on" then cur.status = "on" end
					cur.class = cur.class or old.class
					cur.name = cur.name or old.name
				end
				addLog("   " .. oldId .. " is now " .. id)
				break
			end
		end
	end
	local e = list[id]
	local pendingKey = "?" .. charKey
	local pending = list[pendingKey]
	if e and e.status == "removed" then e = nil end -- a removed note only answers HI/POS (below)

	-- An answer to our request before we knew their account ID: move it over.
	local function claimPending()
		if not pending then return nil end
		list[pendingKey] = nil
		local entry = list[id]
		if not entry or entry.status == "removed" then
			entry = { chars = {} }
			list[id] = entry
		end
		entry.status = "out"
		for k, v in pairs(pending.chars or {}) do entry.chars[k] = v end
		pending = nil
		return entry
	end

	-- We asked a character of someone we already know (another PC of
	-- theirs, or an alt): no separate request entry, it's the same person.
	if pending and e then
		list[pendingKey] = nil
		e.chars = e.chars or {}
		for k, v in pairs(pending.chars or {}) do e.chars[k] = e.chars[k] or v end
		pending = nil
	end

	if kind == "REQ" then
		local mine = e or claimPending()
		if mine and (mine.status == "on" or mine.status == "out") then
			-- Already connected, or we asked them too: connect straight away.
			mine.status, mine.autoAsked = "on", nil
			rememberChar(mine, sender, parts[3])
			asked[charKey] = nil
			goOnline(id, sender, parts[3])
			send(sender, "ACC|" .. myID() .. "|" .. myClass())
			sendPosition(id)
			sendAlts(id)
			say("you and " .. displayName(sender) .. " are now connected in Wayfinder.")
		else
			local again = mine and mine.status == "in"
			local entry = { status = "in", chars = (list[id] and list[id].chars) or {} }
			list[id] = entry
			rememberChar(entry, sender, parts[3])
			entry.reqChar = displayName(sender)
			send(sender, "GOT|" .. myID())
			if not (again and StaticPopup_Visible and StaticPopup_Visible("WAYFINDER_FAV_REQUEST")) then
				StaticPopup_Show("WAYFINDER_FAV_REQUEST", displayName(sender), nil, id)
			end
		end
		changed()
	elseif kind == "GOT" then
		asked[charKey] = nil
	elseif kind == "ACC" then
		local mine = e or claimPending()
		if mine and (mine.status == "out" or mine.status == "on") then
			local wasOn = mine.status == "on"
			mine.status, mine.autoAsked = "on", nil
			rememberChar(mine, sender, parts[3])
			asked[charKey] = nil
			goOnline(id, sender, parts[3])
			sendPosition(id)
			sendAlts(id)
			if not wasOn then say(displayName(sender) .. " accepted. You're now connected in Wayfinder.") end
			changed()
		end
	elseif kind == "DEC" then
		if pending then
			list[pendingKey] = nil
		elseif e and e.status == "out" then
			list[id] = nil
		else
			return
		end
		asked[charKey] = nil
		say(displayName(sender) .. " declined your Wayfinder request.")
		changed()
	elseif kind == "DEL" then
		if pending then list[pendingKey] = nil end
		if e or pending then
			list[id] = (list[id] and list[id].status == "removed") and list[id] or nil
			live[id] = nil
			asked[charKey] = nil
			say(displayName(sender) .. " removed their Wayfinder connection with you.")
			changed()
		end
	elseif kind == "WHO" then
		-- Their Wayfinder lost its saved connections: ask again, once. Their
		-- account ID was lost with them, so this comes from a NEW ID: find
		-- the connection by the character and move it over.
		if not e then
			local oldId, old = findByChar(charKey)
			if old and old.status == "on" then
				list[oldId], live[oldId] = nil, nil
				list[id] = old
				e = old
			end
		end
		if e and e.status == "on" and not e.autoAsked then
			e.status, e.autoAsked = "out", true
			rememberChar(e, sender)
			live[id] = nil
			asked[charKey] = GetTime()
			send(sender, "REQ|" .. myID() .. "|" .. myClass())
			say(displayName(sender) .. "'s Wayfinder lost its connections (reinstalled?), so it was sent a new request.")
			changed()
		end
	elseif kind == "ALTS" then
		if e and e.status == "on" then
			for name in (parts[3] or ""):gmatch("[^,]+") do
				-- Versions before 1.12.1 sent first names only; those can't be whispered.
				local full = fullNameOf(name)
				if full and full:find(" ") then e.chars[full:lower()] = e.chars[full:lower()] or full end
			end
		end
	elseif kind == "HI" or kind == "POS" then
		local class = parts[3]
		if not e then
			-- Only a connected side sends these. They accepted while we were
			-- away? Then it's ours. Otherwise tell them why we won't answer.
			e = claimPending()
			if e then
				say(displayName(sender) .. " accepted. You're now connected in Wayfinder.")
			elseif list[id] and list[id].status == "removed" then
				return sendOnce(sender, "DEL|" .. myID())
			else
				return sendOnce(sender, "WHO|" .. myID())
			end
		end
		if e.status == "out" then e.status = "on" end
		if e.status ~= "on" then return end
		e.autoAsked = nil
		rememberChar(e, sender, class)
		local wasOffline = goOnline(id, sender, class)
		if kind == "POS" then
			local l = live[id]
			local mapID, x, y = tonumber(parts[4]), tonumber(parts[5]), tonumber(parts[6])
			if mapID and mapID ~= 0 and x and y then
				l.uiMapID, l.x, l.y, l.instance = mapID, x, y, nil
			else
				l.uiMapID, l.x, l.y, l.instance = nil, nil, nil, parts[7]
			end
		end
		if kind == "HI" or wasOffline then
			sendPosition(id)
			sendAlts(id)
		end
		if wasOffline then changed() end
	end
end

-- Whispering someone offline makes the game print "No player named X is
-- currently playing." Hide that line for people Wayfinder just whispered
-- (and note they're offline) -- other whispers are left alone.
local notFoundPattern
local function chatFilter(_, _, msg)
	if type(msg) ~= "string" or (issecretvalue and issecretvalue(msg)) then return false end
	if not notFoundPattern then
		local fmt = ERR_CHAT_PLAYER_NOT_FOUND_S or "No player named '%s' is currently playing."
		notFoundPattern = "^" .. fmt:gsub("([%(%)%.%%%+%-%*%?%[%]%^%$])", "%%%1"):gsub("%%%%s", "(.+)") .. "$"
	end
	local who = msg:match(notFoundPattern)
	local charKey = who and keyOf(who)
	local t = charKey and whispered[charKey]
	if not (t and GetTime() - t < 10) then return false end
	if asked[charKey] then
		asked[charKey] = nil
		if conns()["?" .. charKey] then
			conns()["?" .. charKey] = nil
			say(displayName(who) .. " isn't online (or plays a different ruleset), so the request wasn't sent. Check the spelling of both names.")
			changed()
		end
	end
	for id, l in pairs(live) do
		if keyOf(l.char) == charKey then live[id] = nil end
	end
	return true
end

-- Adds "Add to Wayfinder" (or "Remove Wayfinder connection") to the
-- right-click menu on players (target frame, chat names, guild/community
-- lists...). Menu.ModifyMenu lets addons add to Blizzard menus without
-- touching Blizzard code; if this client doesn't have it, /wf fav does the
-- same job.
local MENU_TAGS = {
	"MENU_UNIT_PLAYER", "MENU_UNIT_FRIEND", "MENU_UNIT_PARTY", "MENU_UNIT_RAID_PLAYER",
	"MENU_UNIT_RAID", "MENU_UNIT_TARGET", "MENU_UNIT_FOCUS", "MENU_UNIT_GUILD",
	"MENU_UNIT_COMMUNITIES_GUILD_MEMBER", "MENU_UNIT_COMMUNITIES_WOW_MEMBER",
}
Fav.menuTagsHooked = 0

-- Every call is logged for /wf favtest, with the reason when nothing is added.
local function addMenuEntry(tag, root, context)
	local function skip(why) addLog("menu " .. tag .. ": skipped, " .. why) end
	if not (context and PC.db) then return skip("no context") end
	local name, unit = context.name, context.unit
	if issecretvalue and issecretvalue(name) then return skip("name is secret") end
	addLog("menu " .. tag .. ": name=" .. tostring(name) .. " server=" .. tostring(context.server) .. " unit=" .. tostring(unit))
	if type(name) ~= "string" then return skip("no name") end
	if unit then
		local okP, isPlayer = pcall(UnitIsPlayer, unit)
		if not (okP and isPlayer) then return skip("not a player") end
		if UnitIsUnit(unit, "player") then return skip("yourself") end
		local mine, theirs = UnitFactionGroup("player"), UnitFactionGroup(unit)
		if theirs and mine and theirs ~= mine then return skip("other faction") end
	end
	local full = (unit and Fav.UnitFullName(unit)) or gameName(name, context.server)
	if not full or full:lower() == myFullName():lower() then return skip("yourself") end
	local id, e = findByChar(full:lower())
	local status = e and e.status
	root:CreateDivider()
	if status == "on" then
		root:CreateButton("Remove Wayfinder connection", function() Fav.Remove(id) end)
	elseif status == "out" then
		root:CreateButton("Wayfinder connection cancelled", function() Fav.Remove(id) end)
	elseif status == "in" then
		root:CreateButton("Accept Wayfinder connection", function() Fav.Accept(id) end)
	else
		root:CreateButton("Add to Wayfinder", function() Fav.Request(full) end)
	end
end

local favFrame = CreateFrame("Frame")
favFrame:SetScript("OnEvent", function(_, event, prefix, text, channel, sender)
	if event == "CHAT_MSG_ADDON" and prefix == Fav.PREFIX and channel == "WHISPER" and type(sender) == "string" then
		local ok, err = pcall(onMessage, text, sender)
		if not ok then addLog("error: " .. tostring(err)) end
	end
end)

local function tick()
	if not PC.db then return end
	local now = GetTime()
	local list = conns()
	local online = 0
	for id in pairs(list) do if isOnline(id) then online = online + 1 end end
	-- Stay inside the game's addon-message allowance (about one per second).
	local interval = math.max(SEND_INTERVAL, online * 1.25)
	local probeTarget
	for id, e in pairs(list) do
		if e.status == "on" then
			if isOnline(id) then
				if not inMyGroup(keyOf(live[id].char)) and now - (lastSent[id] or 0) >= interval then sendPosition(id) end
			elseif not probeTarget then
				-- Offline: check one of their characters at a time, each once a minute.
				for charKey, name in pairs(e.chars or {}) do
					if now - (lastProbe[charKey] or -PROBE_INTERVAL) >= PROBE_INTERVAL then
						probeTarget = { charKey, name }
						break
					end
				end
			end
		end
	end
	if probeTarget and now - lastProbeAny >= PROBE_GAP then
		lastProbeAny = now
		lastProbe[probeTarget[1]] = now
		send(probeTarget[2], "HI|" .. myID() .. "|" .. myClass())
	end
	for charKey, t in pairs(asked) do
		if now - t > ANSWER_WAIT then
			asked[charKey] = nil
			local e = list["?" .. charKey]
			if e and e.status == "out" then
				list["?" .. charKey] = nil
				say(displayName(e.name) .. " didn't answer. They may not have Wayfinder (or an older version without connections).")
				changed()
			end
		end
	end
end

function Fav.Init()
	myID()
	PC.db.myChars = PC.db.myChars or {}
	-- Before 1.12.1 names lost their surname ("First" for "First Surname"),
	-- and nobody can be whispered by first name alone: drop those.
	for k in pairs(PC.db.myChars) do
		if not k:find(" ") then PC.db.myChars[k] = nil end
	end
	for _, e in pairs(conns()) do
		for k in pairs(e.chars or {}) do
			if not k:find(" ") then e.chars[k] = nil end
		end
		if e.name and not e.name:find(" ") then
			for _, n in pairs(e.chars or {}) do e.name = n break end
		end
	end
	local me = myFullName()
	PC.db.myChars[me:lower()] = { name = me, faction = UnitFactionGroup("player") }
	PC.db.favorites = nil -- the per-character list from before 1.11.0's release; never shipped
	pcall(C_ChatInfo.RegisterAddonMessagePrefix, Fav.PREFIX)
	favFrame:RegisterEvent("CHAT_MSG_ADDON")
	local addFilter = (ChatFrameUtil and ChatFrameUtil.AddMessageEventFilter) or ChatFrame_AddMessageEventFilter
	if addFilter then pcall(addFilter, "CHAT_MSG_SYSTEM", chatFilter) end
	if Menu and Menu.ModifyMenu then
		for _, tag in ipairs(MENU_TAGS) do
			local function onMenu(_, root, context)
				local ok, err = pcall(addMenuEntry, tag, root, context)
				if not ok then addLog("menu " .. tag .. " error: " .. tostring(err)) end
			end
			if pcall(Menu.ModifyMenu, tag, onMenu) then Fav.menuTagsHooked = Fav.menuTagsHooked + 1 end
		end
	end
	-- Which menu the game really opens on a right-click (for /wf favtest).
	-- hooksecurefunc only listens; it doesn't replace Blizzard's function.
	if UnitPopup_OpenMenu then
		hooksecurefunc("UnitPopup_OpenMenu", function(which, context)
			addLog("game opened menu " .. tostring(which) .. " for " .. tostring(context and context.name))
		end)
	end
	if UnitPopup_ShowMenu then
		hooksecurefunc("UnitPopup_ShowMenu", function(_, which, unit, name)
			addLog("game opened OLD-style menu " .. tostring(which) .. " for " .. tostring(name or unit))
		end)
	end
	C_Timer.NewTicker(1, function()
		local ok, err = pcall(tick)
		if not ok then addLog("tick error: " .. tostring(err)) end
	end)
end

-- /wf favtest: everything Wayfinder knows about connections, copyable.
function Fav.Test()
	local lines = {
		"Wayfinder connections test",
		"You: " .. myFullName() .. " (" .. myClass() .. "), account ID " .. myID(),
		"Your characters seen: " .. (function()
			local t = {}
			for _, c in pairs(PC.db.myChars or {}) do t[#t + 1] = c.name .. " (" .. tostring(c.faction) .. ")" end
			return table.concat(t, ", ")
		end)(),
		"Right-click menu API: " .. ((Menu and Menu.ModifyMenu) and ("yes, " .. Fav.menuTagsHooked .. " menus hooked") or "NOT on this client - use /wf fav <name>"),
		"Menu functions: UnitPopup_OpenMenu=" .. tostring(UnitPopup_OpenMenu ~= nil) .. " UnitPopup_ShowMenu=" .. tostring(UnitPopup_ShowMenu ~= nil) .. " Menu=" .. tostring(Menu ~= nil),
		"Class icons: " .. (CLASS_ICON_TCOORDS and "yes" or "no (dots only)"),
		"Map conversion API: " .. ((C_Map.GetWorldPosFromMapPos and C_Map.GetMapPosFromWorldPos) and "yes" or "no"),
		"",
		"Connections:",
	}
	local any = false
	for id, e in pairs(conns()) do
		any = true
		local chars = {}
		for _, n in pairs(e.chars or {}) do chars[#chars + 1] = n end
		lines[#lines + 1] = string.format("  %s  status=%s  class=%s  online=%s  auto-asked=%s", id, e.status, tostring(e.class),
			tostring(isOnline(id) and true or false), tostring(e.autoAsked and true or false))
		lines[#lines + 1] = "      characters: " .. table.concat(chars, ", ")
		local l = live[id]
		if l then
			lines[#lines + 1] = string.format("      on %s: map=%s x=%s y=%s instance=%s  %.0fs ago", tostring(l.char), tostring(l.uiMapID),
				tostring(l.x), tostring(l.y), tostring(l.instance), GetTime() - (l.seen or 0))
		end
	end
	if not any then lines[#lines + 1] = "  (none)" end
	lines[#lines + 1] = ""
	lines[#lines + 1] = "Recent messages:"
	for _, line in ipairs(log) do lines[#lines + 1] = "  " .. line end
	if #log == 0 then lines[#lines + 1] = "  (none yet)" end
	PC.ShowCopyableText("Wayfinder connections test", table.concat(lines, "\n"))
end
