-- Wayfinder: Privacy.lua
-- Private characters, and forgetting characters not seen for a while.
--
-- A private character is invisible to your connections: while you're on it,
-- Wayfinder sends nothing at all (no hello, no position, no character list,
-- no answers) and ignores what comes in, so to them it looks offline. Your
-- other characters never share it in their character list. This works on
-- our side alone, whatever Wayfinder version the other player runs: a
-- connection only ever learns a character, or marks it online, from a
-- message sent by or about it.
--
-- Connections on a version with this file also hide it on their side: the
-- private characters go out as one-way hashes (never names, so nobody learns
-- a character they didn't know), on every hello (HI) and in a PRIV message.
-- Their Wayfinder drops a hidden character from your character list, never
-- whispers it, never learns it again (not even from Battle.net), and ignores
-- messages from it. The list is sent whole each time, so marking a character
-- shared again (it leaves the list) undoes that.
--
-- Private flags live in this PC's saved settings, like the connection list:
-- mark a character on every PC you play it on.
--
-- Forgetting (option charExpiry: 7, 15 or 30 days, or never): your own
-- characters not logged into for that long stop being shared, and your
-- connections' characters not heard from or listed for that long are
-- dropped (their most recent one always stays). A forgotten character is
-- found again when it next logs in.

local PC = Wayfinder
PC.Privacy = PC.Privacy or {}
local Privacy = PC.Privacy

local DAY = 86400
local EXPIRY_DAYS = { 7, 15, 30, false } -- options.charExpiry 1..4; false = never
local MAX_HIDDEN = 12 -- hashes per message (17 characters each, under the 255-character limit)

local bypass = false -- true while a character that just went private says goodbye

local function say(msg) print("|cff33ff99Wayfinder|r " .. msg) end

local function store()
	PC.db.privacy = PC.db.privacy or {}
	local p = PC.db.privacy
	p.private = p.private or {}     -- [charKey] = true
	p.lastLogin = p.lastLogin or {} -- [charKey] = time() of the last login on it (this PC)
	return p
end

local function keyOf(name) return type(name) == "string" and name:lower() or nil end
local function me() return PC.Favorites.UnitFullName("player") end

function Privacy.IsPrivate(name)
	local k = keyOf(name)
	return k ~= nil and store().private[k] == true
end

-- True while you're on a private character: nothing goes out.
function Privacy.Silent()
	return not bypass and PC.db ~= nil and Privacy.IsPrivate(me())
end

local function expiryLimit()
	local days = EXPIRY_DAYS[PC.db.options.charExpiry or 4]
	return days and days * DAY or nil
end

-- One of your characters that goes out in your character list.
function Privacy.Shared(name)
	local k = keyOf(name)
	if not k or store().private[k] then return false end
	local limit, last = expiryLimit(), store().lastLogin[k]
	return not (limit and last and time() - last > limit)
end

function Privacy.Hash(name)
	return PC.Favorites.Hash("WayfinderChar:" .. name:lower())
end

-- Your private characters as hashes, for HI and PRIV.
function Privacy.HiddenList()
	local t = {}
	for k in pairs(store().private) do t[#t + 1] = Privacy.Hash(k) end
	table.sort(t)
	while #t > MAX_HIDDEN do table.remove(t) end
	return table.concat(t, ",")
end

-- ---------------------------------------------------------------------------
-- Their side: a connection's private characters
-- ---------------------------------------------------------------------------

function Privacy.HiddenFor(e, name)
	return e ~= nil and e.hidden ~= nil and type(name) == "string" and e.hidden[Privacy.Hash(name)] == true
end

-- `list`: the hashes they sent ("" = none private). nil (an older version's
-- hello) changes nothing. Drops hidden characters from their list.
function Privacy.ApplyHidden(e, list)
	if type(list) ~= "string" then return false end
	local hidden = {}
	for h in list:gmatch("[^,]+") do hidden[h] = true end
	e.hidden = next(hidden) and hidden or nil
	local dropped = false
	for k in pairs(e.chars or {}) do
		if hidden[Privacy.Hash(k)] then
			e.chars[k] = nil
			if e.seenAt then e.seenAt[k] = nil end
			if e.listedAt then e.listedAt[k] = nil end
			dropped = true
		end
	end
	if e.name and hidden[Privacy.Hash(e.name)] then
		local _, other = next(e.chars or {})
		e.name = other or e.name
	end
	return dropped
end

-- ---------------------------------------------------------------------------
-- Forgetting characters
-- ---------------------------------------------------------------------------

local function pruneConnections(limit)
	local now = time()
	for _, e in pairs(PC.db.connections or {}) do
		local function at(k)
			return math.max(e.seenAt and e.seenAt[k] or 0, e.listedAt and e.listedAt[k] or 0)
		end
		local newest, newestAt = nil, -1
		for k in pairs(e.chars or {}) do
			-- Known from before this existed: their clock starts now.
			if at(k) == 0 then
				e.listedAt = e.listedAt or {}
				e.listedAt[k] = now
			end
			if at(k) > newestAt then newest, newestAt = k, at(k) end
		end
		for k in pairs(e.chars or {}) do
			if k ~= newest and now - at(k) > limit then
				e.chars[k] = nil
				if e.seenAt then e.seenAt[k] = nil end
				if e.listedAt then e.listedAt[k] = nil end
			end
		end
	end
end

-- ---------------------------------------------------------------------------
-- Login, and changing a character's privacy
-- ---------------------------------------------------------------------------

-- Called by Fav.Init at login, before this character is added to myChars.
function Privacy.Init()
	local p = store()
	local k = keyOf(me())
	if not k then return end
	local isNew = not (PC.db.myChars and PC.db.myChars[k]) and not p.lastLogin[k]
	if isNew and PC.db.options.newCharsPrivate then p.private[k] = true end
	local now = time()
	for key in pairs(PC.db.myChars or {}) do
		if not p.lastLogin[key] then p.lastLogin[key] = now end -- their clock starts now
	end
	p.lastLogin[k] = now
	local limit = expiryLimit()
	if limit then pruneConnections(limit) end
	if p.private[k] then
		say("this character is private: your connections can't see it, and you won't see them on it. "
			.. "/wf private off to share it.")
	end
end

local function refreshPanels()
	if PC.PsiSettings and PC.PsiSettings.Sync then PC.PsiSettings.Sync() end
end

function Privacy.SetPrivate(name, on)
	local k = keyOf(name)
	if not k then return end
	local p = store()
	local isMe = k == keyOf(me())
	if on then
		p.private[k] = true
		if isMe then
			-- Goodbye: connections on a version with this file hide us now;
			-- older ones see us go offline when our messages stop.
			bypass = true
			PC.Favorites.SendPrivacy()
			bypass = false
		elseif not Privacy.Silent() then
			PC.Favorites.ShareAgain()
		end
	else
		p.private[k] = nil
		if isMe then
			PC.Favorites.Announce() -- hellos carry the new list, so they unhide us first
		elseif not Privacy.Silent() then
			PC.Favorites.ShareAgain()
		end
	end
	refreshPanels()
end

-- Your characters this PC knows, sorted, the one you're on first.
function Privacy.MyCharacters()
	local mine, others = me(), {}
	for key, c in pairs(PC.db.myChars or {}) do
		if key ~= keyOf(mine) and c.name then others[#others + 1] = c.name end
	end
	table.sort(others)
	return mine, others
end

-- /wf private [on|off]: the character you're on.
function Privacy.Command(rest)
	local arg = (rest or ""):lower():trim()
	local name = me()
	local current = Privacy.IsPrivate(name)
	local want
	if arg == "" then
		want = not current
	elseif arg == "on" then
		want = true
	elseif arg == "off" then
		want = false
	else
		return print("|cffff4444Wayfinder|r usage: /wf private [on|off]")
	end
	if want == current then
		return say(want and "this character is already private." or "this character is already shared with your connections.")
	end
	Privacy.SetPrivate(name, want)
	if want then
		say("this character is now private: your connections can't see it. /wf private off to share it again.")
	else
		say("this character is shared with your connections again.")
	end
end
