-- Wayfinder: PsiSettings.lua
-- "Psi Edition": a second layout of the same settings, chosen with
-- /wf psi [on|off] and used from the next /reload. Settings.lua's tabbed
-- layout stays the default; this file only adds an alternative.
--
-- Three pages (Compass, Map, People) in two columns, in a flat dark window
-- with the pages listed on the left, a footer with the version and Reload,
-- and a resize grip. In Options > AddOns, Compass is the Wayfinder page and
-- Map and People are its subcategories. Compact rows: checkboxes 20 px
-- apart, sliders on one line (label, slider, number box). Options with help
-- text show a grey (?) and their help on hover.
--
-- Help texts and slider ranges come from Settings.lua's TABS, so they stay
-- in one place; this file only decides where each setting goes and its
-- (shorter) label. A setting in TABS that isn't placed here is still shown,
-- under "New settings" on the Compass page, and reported once at login.

local PC = Wayfinder
PC.PsiSettings = PC.PsiSettings or {}
local Psi = PC.PsiSettings

local WIDTH, HEIGHT = 830, 640 -- the window's default (and smallest) width, default height
local MIN_HEIGHT, MAX_WIDTH, MAX_HEIGHT = 300, 1400, 1100
local NAV_WIDTH = 150
local HEADER, FOOTER, PAD = 46, 38, 16
local COLUMN_WIDTH, COLUMN_GAP = 300, 20
local CONTENT_WIDTH = 2 * COLUMN_WIDTH + COLUMN_GAP
local COLOR_BG = { 0.05, 0.05, 0.05, 0.92 }
local COLOR_NAV = { 0.09, 0.09, 0.09, 0.95 }
local COLOR_LINE = { 1, 1, 1, 0.08 }
local COLOR_ACCENT = { 1, 0.72, 0.2 }
local CHECK_SIZE, CHECK_STEP = 24, 20
local CHECK_LABEL_X = 28 -- the label's start from the box's left edge: a 4 px gap after the 24 px box
local LABEL_WIDTH, SLIDER_WIDTH, SLIDER_STEP = 116, 108, 30 -- slider lines: label | slider | number box | unit
local BOX_WIDTH, UNIT_WIDTH = 40, 20
local NUDGE = 100 -- the most a nudge slider moves in one push, either way
local HELP_MARK = " |cff888888(?)|r"
local CONNECTION_ROW = 36

local instances = {}
local window

local function Print(text) print("|cff33ff99Wayfinder|r " .. text) end

-- ---------------------------------------------------------------------------
-- The flag
-- ---------------------------------------------------------------------------

function Psi.Active()
	return PC.db and PC.db.psiLayout and true or false
end

function Psi.Command(rest)
	local arg = (rest or ""):lower():trim()
	local want
	if arg == "" then
		want = not Psi.Active()
	elseif arg == "on" then
		want = true
	elseif arg == "off" then
		want = false
	else
		return print("|cffff4444Wayfinder|r usage: /wf psi [on|off]")
	end
	local name = want and "the Psi Edition layout" or "the standard layout"
	if want == Psi.Active() then
		return Print("you're already using " .. name .. ".")
	end
	PC.db.psiLayout = want or nil
	if want == (Psi.inUse or false) then
		Print("settings layout is back to " .. name .. ", the one in use now. No reload needed.")
	else
		Print("settings layout is now " .. (want and "Psi Edition" or "Wayfinder's standard layout") .. ". Type /reload to apply.")
	end
end

-- ---------------------------------------------------------------------------
-- Settings: values, and Settings.lua's definitions (help, ranges) by key
-- ---------------------------------------------------------------------------

local defs -- [key] = the row from Settings.lua's TABS

local function Defs()
	if defs then return defs end
	defs = {}
	for _, tab in ipairs(PC.Settings.TABS or {}) do
		for _, block in ipairs(tab.blocks or {}) do
			for _, list in ipairs({ block.full or {}, block.compass or {}, block.map or {} }) do
				for _, row in ipairs(list) do
					if row.key then defs[row.key] = row end
				end
			end
		end
	end
	return defs
end

local placed = {} -- [key] = true once a page places it

local function Get(key) return PC.db.options[key] end

-- Checkboxes refresh both the compass and the map, sliders and colors the
-- compass (as in Settings.lua).
local function Set(key, value, compassOnly)
	PC.db.options[key] = value
	if PC.Compass and PC.Compass.Refresh then PC.Compass.Refresh() end
	if not compassOnly and PC.MapPins and PC.MapPins.Refresh then PC.MapPins.Refresh() end
	if PC.Settings.UpdateMinimapButton then PC.Settings.UpdateMinimapButton() end
end

local function RefreshInstance(instance)
	for _, fn in ipairs(instance.refresh) do fn() end
end

function Psi.Sync()
	for _, instance in ipairs(instances) do
		if instance.frame:IsVisible() then RefreshInstance(instance) end
	end
end

-- ---------------------------------------------------------------------------
-- Controls
-- ---------------------------------------------------------------------------

local function Tooltip(frame, title, text)
	if not text then return end
	frame:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:AddLine(title, 1, 1, 1)
		GameTooltip:AddLine(text, nil, nil, nil, true)
		GameTooltip:Show()
	end)
	frame:SetScript("OnLeave", function() GameTooltip:Hide() end)
end

local function Round(value, step)
	return math.floor(value / step + 0.5) * step
end

-- One column of controls, top to bottom.
local function NewLayout(frame, refresh, x, y, width)
	local L = { frame = frame, x = x, y = y, width = width }

	function L:Heading(text)
		self.y = self.y - 6
		local fs = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
		fs:SetPoint("TOPLEFT", self.x, self.y)
		fs:SetText(text)
		local line = frame:CreateTexture(nil, "ARTWORK")
		line:SetColorTexture(unpack(COLOR_LINE))
		line:SetPoint("TOPLEFT", fs, "BOTTOMLEFT", 0, -4)
		line:SetSize(self.width, 1)
		self.y = self.y - 24
	end

	-- A line of small text; with `help`, a (?) and the help on hover.
	function L:Text(text, help, title)
		local fs = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		fs:SetPoint("TOPLEFT", self.x, self.y)
		fs:SetWidth(self.width)
		fs:SetJustifyH("LEFT")
		fs:SetText(text .. (help and HELP_MARK or ""))
		if help then
			local hover = CreateFrame("Frame", nil, frame)
			hover:SetAllPoints(fs)
			hover:EnableMouse(true)
			Tooltip(hover, title or text, help)
		end
		self.y = self.y - fs:GetStringHeight() - 8
		return fs
	end

	-- A checkbox for a setting in PC.db.options. `disabled`: greyed out,
	-- takes no clicks, still shows its help.
	function L:Check(key, label, help, disabled)
		placed[key] = true
		help = help or (Defs()[key] and Defs()[key].help)
		return self:Toggle(label, help, function() return Get(key) end,
			function(on) Set(key, on) end, disabled)
	end

	-- A checkbox with its own get() / set(on).
	function L:Toggle(label, help, get, set, disabled)
		local box = CreateFrame("CheckButton", nil, frame, "UICheckButtonTemplate")
		box:SetSize(CHECK_SIZE, CHECK_SIZE)
		box:SetPoint("TOPLEFT", self.x - 2, self.y + 2)
		self.y = self.y - CHECK_STEP
		box.Text:ClearAllPoints()
		box.Text:SetPoint("LEFT", box, "LEFT", CHECK_LABEL_X, 0)
		box.Text:SetFontObject(disabled and "GameFontDisable" or "GameFontHighlight")
		box.Text:SetText(label .. (help and HELP_MARK or ""))
		local width = box.Text:GetStringWidth()
		-- The label is part of the clickable area: it ends CHECK_LABEL_X + width from the box's left edge.
		if type(width) == "number" then box:SetHitRectInsets(0, -(CHECK_LABEL_X - CHECK_SIZE + width), 0, 0) end
		box:SetScript("OnClick", function(b) set(b:GetChecked() and true or false); Psi.Sync() end)
		Tooltip(box, label, help)
		if disabled then
			if box.SetMotionScriptsWhileDisabled then box:SetMotionScriptsWhileDisabled(true) end
			box:Disable()
		end
		refresh[#refresh + 1] = function() box:SetChecked(get() and true or false) end
		return box
	end

	-- `noBox`: a plain text instead of the number box (for named steps).
	local function SliderLine(self, label, help, unit, noBox)
		local title = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
		title:SetPoint("TOPLEFT", self.x, self.y - 4)
		title:SetWidth(LABEL_WIDTH - 6)
		title:SetJustifyH("LEFT")
		title:SetText(label .. (help and HELP_MARK or ""))
		if help then
			local hover = CreateFrame("Frame", nil, frame)
			hover:SetAllPoints(title)
			hover:EnableMouse(true)
			Tooltip(hover, label, help)
		end
		local height = title:GetStringHeight()
		local extra = type(height) == "number" and math.max(0, height + 10 - SLIDER_STEP) or 0
		local holder = CreateFrame("Frame", nil, frame, "MinimalSliderWithSteppersTemplate")
		holder:SetSize(SLIDER_WIDTH, 20)
		holder:SetPoint("TOPLEFT", self.x + LABEL_WIDTH, self.y)
		if noBox then
			local text = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
			text:SetPoint("LEFT", holder, "RIGHT", 10, 0)
			text:SetWidth(BOX_WIDTH + 4 + UNIT_WIDTH + 10)
			text:SetJustifyH("LEFT")
			self.y = self.y - SLIDER_STEP - extra
			return holder, text
		end
		local box = CreateFrame("EditBox", nil, frame, "InputBoxTemplate")
		box:SetSize(BOX_WIDTH, 20)
		box:SetPoint("LEFT", holder, "RIGHT", 10, 0)
		box:SetAutoFocus(false)
		box:SetJustifyH("CENTER")
		if unit then
			local fs = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
			fs:SetPoint("LEFT", box, "RIGHT", 4, 0)
			fs:SetWidth(UNIT_WIDTH)
			fs:SetJustifyH("LEFT")
			fs:SetText(unit)
			fs:SetTextColor(0.7, 0.7, 0.7)
		end
		self.y = self.y - SLIDER_STEP - extra
		return holder, box
	end

	-- Holding − / + repeats it: after half a second, 8 steps a second.
	-- Blizzard's steppers only react to clicks (MinimalSlider.lua).
	local REPEAT_DELAY, REPEAT_EVERY = 0.5, 0.125
	local function RepeatSteppers(holder, afterStep)
		for _, button in ipairs({ holder.Back, holder.Forward }) do
			local delay, ticker, repeated
			local function Stop()
				if delay then delay:Cancel(); delay = nil end
				if ticker then ticker:Cancel(); ticker = nil end
			end
			button:HookScript("OnMouseDown", function(b, mouseButton)
				if mouseButton ~= "LeftButton" then return end
				Stop()
				repeated = false
				delay = C_Timer.NewTimer(REPEAT_DELAY, function()
					delay = nil
					ticker = C_Timer.NewTicker(REPEAT_EVERY, function()
						if not b:IsEnabled() then Stop(); return end -- the end of the range
						repeated = true
						b:Click()
						if afterStep then afterStep() end
					end)
				end)
			end)
			button:HookScript("OnMouseUp", function(b)
				Stop()
				if repeated then
					-- Swallow the click that follows the release.
					b:Disable()
					C_Timer.After(0, function() holder:UpdateStepperStates() end)
				end
			end)
			button:HookScript("OnHide", Stop)
		end
	end

	-- A slider over the setting's whole range, from Settings.lua's
	-- min/max/steps. `percent`: a 0-1 setting shown as 0-100 (unit "%").
	-- `unit`: shown after the number box.
	function L:Slider(key, label, help, percent, unit)
		placed[key] = true
		local def = Defs()[key] or {}
		help = help or def.help
		local scale = percent and 100 or 1
		local minValue, maxValue = def.min * scale, def.max * scale
		local step = (maxValue - minValue) / def.steps
		local holder, box = SliderLine(self, label, help, unit or (percent and "%"))
		RepeatSteppers(holder)
		local updating = false
		local function Show(value)
			box:SetText(string.format("%d", Round(value, step)))
		end
		local function Apply(value)
			value = math.max(minValue, math.min(maxValue, Round(value, step)))
			Set(key, value / scale, true)
			Show(value)
			Psi.Sync()
		end
		holder:Init(Get(key) * scale, minValue, maxValue, def.steps, {})
		holder:RegisterCallback(MinimalSliderWithSteppersMixin.Event.OnValueChanged, function(_, value)
			if not updating then Apply(value) end
		end, holder)
		box:SetScript("OnEnterPressed", function(b)
			local value = tonumber(b:GetText())
			if value then
				updating = true
				holder:SetValue(math.max(minValue, math.min(maxValue, value)))
				updating = false
				Apply(value)
			else
				Show(Get(key) * scale)
			end
			b:ClearFocus()
		end)
		box:SetScript("OnEscapePressed", function(b) Show(Get(key) * scale); b:ClearFocus() end)
		refresh[#refresh + 1] = function()
			updating = true
			holder:SetValue(Get(key) * scale)
			updating = false
			Show(Get(key) * scale)
		end
		return holder, box
	end

	-- A slider that moves the setting by up to NUDGE in one push: it rests in
	-- the middle; dragging moves the setting from where it was, live; on
	-- release the setting stays and the slider springs back to the middle.
	-- − / + move it by `step`. The number box shows and takes the real value;
	-- minValue/maxValue clamp every route in.
	function L:Nudge(key, label, help, minValue, maxValue, step, unit)
		placed[key] = true
		local holder, box = SliderLine(self, label, help, unit)
		local base, updating, pressed = Get(key), false, false
		local function Show(value) box:SetText(string.format("%d", Round(value, step))) end
		local function Clamp(value) return math.max(minValue, math.min(maxValue, Round(value, step))) end
		local function Held() -- a drag in progress (the track may move before our OnMouseDown runs)
			return pressed or (IsMouseButtonDown and IsMouseButtonDown("LeftButton") and true or false)
		end
		local function Recentre()
			updating = true
			holder:SetValue(0)
			updating = false
		end
		RepeatSteppers(holder, function()
			base = Get(key)
			Recentre()
		end)
		local function Apply(value)
			Set(key, value, true)
			Show(value)
			Psi.Sync()
		end
		holder:Init(0, -NUDGE, NUDGE, math.floor(2 * NUDGE / step + 0.5), {})
		holder:RegisterCallback(MinimalSliderWithSteppersMixin.Event.OnValueChanged, function(_, offset)
			if updating then return end
			Apply(Clamp(base + offset))
			if not Held() then -- − / +: keep the new value, back to the middle
				base = Get(key)
				Recentre()
			end
		end, holder)
		holder.Slider:HookScript("OnMouseDown", function() pressed = true end)
		holder.Slider:HookScript("OnMouseUp", function()
			pressed = false
			base = Get(key)
			Recentre()
		end)
		box:SetScript("OnEnterPressed", function(b)
			local value = tonumber(b:GetText())
			if value then
				Apply(Clamp(value))
				base = Get(key)
			else
				Show(Get(key))
			end
			b:ClearFocus()
		end)
		box:SetScript("OnEscapePressed", function(b) Show(Get(key)); b:ClearFocus() end)
		refresh[#refresh + 1] = function()
			if not Held() then base = Get(key) end
			Show(Get(key))
		end
		return holder, box
	end

	-- A color: its label, and a swatch that opens Blizzard's color picker
	-- (live while picking; Cancel puts the old color back).
	function L:Color(key, label)
		placed[key] = true
		local title = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
		title:SetPoint("TOPLEFT", self.x, self.y - 4)
		title:SetText(label)
		local swatch = CreateFrame("Button", nil, frame)
		swatch:SetSize(36, 18)
		swatch:SetPoint("TOPLEFT", self.x + LABEL_WIDTH, self.y - 1)
		local border = swatch:CreateTexture(nil, "BACKGROUND")
		border:SetAllPoints()
		border:SetColorTexture(1, 1, 1, 0.5)
		local fill = swatch:CreateTexture(nil, "ARTWORK")
		fill:SetPoint("TOPLEFT", 1, -1)
		fill:SetPoint("BOTTOMRIGHT", -1, 1)
		local function Apply(r, g, b)
			Set(key, { r, g, b }, true)
			Psi.Sync()
		end
		swatch:SetScript("OnClick", function()
			local c = Get(key)
			ColorPickerFrame:SetupColorPickerAndShow({
				r = c[1], g = c[2], b = c[3], hasOpacity = false,
				swatchFunc = function() Apply(ColorPickerFrame:GetColorRGB()) end,
				cancelFunc = function() local r, g, b = ColorPickerFrame:GetPreviousValues(); Apply(r, g, b) end,
			})
		end)
		Tooltip(swatch, label, "Click to pick a color.")
		refresh[#refresh + 1] = function() local c = Get(key); fill:SetColorTexture(c[1], c[2], c[3], 1) end
		self.y = self.y - 24
		return swatch
	end

	-- A slider over a few named steps (setting values 1 to #names), the
	-- step's name beside it.
	function L:Steps(key, label, help, names)
		placed[key] = true
		local holder, text = SliderLine(self, label, help or (Defs()[key] and Defs()[key].help), nil, true)
		RepeatSteppers(holder)
		local updating = false
		local function Show(value) text:SetText(names[value] or "") end
		holder:Init(Get(key), 1, #names, #names - 1, {})
		holder:RegisterCallback(MinimalSliderWithSteppersMixin.Event.OnValueChanged, function(_, value)
			if updating then return end
			value = math.max(1, math.min(#names, Round(value, 1)))
			Set(key, value, true)
			Show(value)
			Psi.Sync()
		end, holder)
		refresh[#refresh + 1] = function()
			updating = true
			holder:SetValue(Get(key))
			updating = false
			Show(Get(key))
		end
		return holder
	end

	function L:OnRefresh(fn) refresh[#refresh + 1] = fn end

	-- An icon-size slider (Settings.lua's 10 to 40/48 pixels).
	function L:Size(key, label) return self:Slider(key, label or "Icon size", nil, false, "px") end

	return L
end

local function SetSliderEnabled(holder, box, enabled)
	holder.Slider:SetEnabled(enabled)
	holder.Back:SetEnabled(enabled)
	holder.Forward:SetEnabled(enabled)
	holder:SetAlpha(enabled and 1 or 0.5)
	box:SetEnabled(enabled)
	box:SetAlpha(enabled and 1 or 0.5)
end

-- ---------------------------------------------------------------------------
-- Connections (PartyTracker.lua's PC.Favorites): add, the list, answers
-- ---------------------------------------------------------------------------

local connectionLists = {}

local function StatusText(e)
	if e.status == "out" then return "|cffaaaaaawaiting for their answer|r" end
	if e.status == "in" then return "|cffffd100wants to add you to Wayfinder|r" end
	if not e.online then return "|cff888888offline|r" end
	if e.inGroup then return "|cff88ccffin your party|r" end
	return "|cff66ff66online|r" .. (e.where and ("|cffaaaaaa - " .. e.where .. "|r") or "")
end

-- Hovering a connection lists every character Wayfinder knows for that
-- person (PartyTracker.lua keeps them in the connection's `chars`), the one
-- they're on marked.
local function ShowCharacters(row)
	local e = PC.db.connections and PC.db.connections[row.key]
	local names = {}
	for _, name in pairs(e and e.chars or {}) do names[#names + 1] = name end
	if #names == 0 then return end
	table.sort(names)
	GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
	GameTooltip:AddLine(#names == 1 and "Character" or ("Characters (" .. #names .. ")"), 1, 1, 1)
	for _, name in ipairs(names) do
		if row.onlineName and name:lower() == row.onlineName:lower() then
			GameTooltip:AddLine(name .. "  |cff66ff66online|r")
		else
			GameTooltip:AddLine(name, 0.8, 0.8, 0.8)
		end
	end
	GameTooltip:Show()
end

local function RefreshConnections(list)
	local entries = PC.Favorites and PC.Favorites.List() or {}
	for i, e in ipairs(entries) do
		local row = list.rows[i]
		if not row then
			row = CreateFrame("Frame", nil, list.frame)
			row:SetSize(COLUMN_WIDTH, CONNECTION_ROW - 2)
			row:EnableMouse(true)
			row:SetScript("OnEnter", ShowCharacters)
			row:SetScript("OnLeave", function() GameTooltip:Hide() end)
			row.name = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
			row.name:SetPoint("TOPLEFT", 0, -2)
			row.name:SetPoint("RIGHT", -136, 0)
			row.name:SetJustifyH("LEFT")
			row.status = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
			row.status:SetPoint("TOPLEFT", row.name, "BOTTOMLEFT", 0, -3)
			row.status:SetPoint("RIGHT", -136, 0)
			row.status:SetJustifyH("LEFT")
			row.remove = CreateFrame("Button", nil, row, "UIPanelButtonTemplate")
			row.remove:SetSize(64, 22)
			row.remove:SetPoint("RIGHT", 0, 0)
			row.remove:SetScript("OnClick", function(self) PC.Favorites.Remove(self.key) end)
			row.accept = CreateFrame("Button", nil, row, "UIPanelButtonTemplate")
			row.accept:SetSize(64, 22)
			row.accept:SetPoint("RIGHT", row.remove, "LEFT", -4, 0)
			row.accept:SetText("Accept")
			row.accept:SetScript("OnClick", function(self) PC.Favorites.Accept(self.key) end)
			list.rows[i] = row
		end
		row:ClearAllPoints()
		row:SetPoint("TOPLEFT", list.frame, "TOPLEFT", list.x, list.top - (i - 1) * CONNECTION_ROW)
		local c = PC.Favorites.ClassColor(e.class)
		row.name:SetText(string.format("|cff%02x%02x%02x%s|r", math.floor(c[1] * 255), math.floor(c[2] * 255), math.floor(c[3] * 255), e.display))
		row.status:SetText(StatusText(e))
		row.key = e.key
		-- List() shows the character they're on when online, with "(+N)" for the others.
		row.onlineName = e.online and e.display:gsub(" |c%x+%(%+%d+%)|r$", "") or false
		row.remove:SetText(e.status == "in" and "Decline" or (e.status == "out" and "Cancel" or "Remove"))
		row.remove.key = e.key
		row.accept.key = e.key
		row.accept:SetShown(e.status == "in")
		row:Show()
	end
	for i = #entries + 1, #list.rows do list.rows[i]:Hide() end
	list.empty:SetShown(#entries == 0)
	local bottom = -list.top + math.max(1, #entries) * CONNECTION_ROW + 16
	list.frame:SetHeight(math.max(list.minHeight(), bottom))
end

function Psi.RefreshConnections()
	for _, list in ipairs(connectionLists) do RefreshConnections(list) end
end

local CONNECTIONS_HELP = "Connect with people outside your party. Right-click a player and pick Add to Wayfinder, "
	.. "or type a name here. It works both ways: once they accept, you see each other on the map anywhere, "
	.. "and on the compass when you're in the same zone. They need Wayfinder, and to be your faction "
	.. "on your ruleset (Normal, PvP, RP...). Different layers are fine. A connection covers your whole "
	.. "account: all your characters and all of theirs, whichever is online."

local function ConnectionList(L, minHeight)
	L:Heading("Your connections")
	L:Text("Right-click a player > Add to Wayfinder, or type their name.", CONNECTIONS_HELP, "Connections")
	local frame = L.frame
	local box = CreateFrame("EditBox", nil, frame, "InputBoxTemplate")
	box:SetSize(190, 22)
	box:SetPoint("TOPLEFT", L.x + 6, L.y)
	box:SetAutoFocus(false)
	local ask = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
	ask:SetSize(70, 22)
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
	L.y = L.y - 24
	local hint = frame:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	hint:SetPoint("TOPLEFT", L.x, L.y)
	hint:SetText("First name and surname")
	L.y = L.y - 22

	local list = { frame = frame, x = L.x, top = L.y, rows = {}, minHeight = minHeight }
	list.empty = frame:CreateFontString(nil, "OVERLAY", "GameFontDisable")
	list.empty:SetPoint("TOPLEFT", L.x, L.y - 4)
	list.empty:SetText("Nobody yet.")
	connectionLists[#connectionLists + 1] = list
	L.y = L.y - CONNECTION_ROW
	L:OnRefresh(function() RefreshConnections(list) end)

	-- Online/offline and zones change on their own: refresh while visible.
	local elapsed = 0
	frame:HookScript("OnUpdate", function(_, dt)
		elapsed = elapsed + dt
		if elapsed >= 2 then
			elapsed = 0
			RefreshConnections(list)
		end
	end)
end

-- ---------------------------------------------------------------------------
-- Pages
-- ---------------------------------------------------------------------------

local pages = {}

pages[1] = { title = "Compass", build = function(left, right)
	left:Heading("Quest objectives")
	left:Check("showQuests", "Show", Defs().showQuests.help .. " The game's own map already shows them, so this is compass only.")
	left:Size("compassQuestIconSize")
	left:Heading("Flight points")
	left:Check("showFlightPathsCompass", "Show")
	left:Size("compassFlightIconSize")
	left:Heading("Town services (nearby)")
	left:Check("showAuctioneerCompass", "Auction houses")
	left:Check("showBankCompass", "Banks")
	left:Check("showMailboxCompass", "Mailbox (the nearest)")
	left:Check("showInnkeeperCompass", "Innkeepers")
	left:Size("compassLocationIconSize")
	left:Slider("compassLocationRadius", "Show distance", "How close you need to be (in yards) for auction houses, "
		.. "banks, the nearest mailbox and innkeepers to show on the compass.", false, "yd")
	left:Heading("Waypoints")
	left:Size("compassIconSize", "Icon size")
	left:Heading("Your corpse")
	left:Check("showCorpseCompass", "Show while you're a ghost")
	left:Size("compassCorpseIconSize")
	left:Heading("Custom points of interest")
	left:Check("showPOI", "Show", "Custom points of interest aren't enabled in Wayfinder yet.", true)

	right:Heading("Compass HUD")
	right:Check("compassEnabled", "Show the compass HUD")
	right:Slider("compassWidth", "Width", nil, false, "px")
	right:Slider("compassHeight", "Height", nil, false, "px")
	right:Slider("hudOpacity", "Opacity", "How solid the compass strip's background is, in percent.", true)
	right:Nudge("fieldOfView", "Field of view", "How many degrees of your surroundings the compass strip spans "
		.. "(180 by default, 10 to 360). Drag to move it by up to 100 degrees; the slider then springs back to the "
		.. "middle for the next push. - and + move it by 1. Or type a number and press Enter.", 10, 360, 1, "°")
	right:Heading("Colors")
	right:Color("centerLineColor", "Center line")
	right:Color("tickColor", "Ticks")
	right:Color("letterColor", "Letters")
	right:Color("hudColor", "Background")
	right:Heading("Dynamic icons")
	right:Check("dynamicIconsEnabled", "Dynamic icons")
	local scale, scaleBox = right:Slider("dynamicIconsScale", "Scale at edge", "How big an icon is at the edge of "
		.. "the field of view, in percent of its size.", true)
	local fade, fadeBox = right:Slider("dynamicIconsFade", "Fade at edge", "How visible an icon is at the edge of "
		.. "the field of view, in percent.", true)
	right:OnRefresh(function()
		local on = Get("dynamicIconsEnabled") and true or false
		SetSliderEnabled(scale, scaleBox, on)
		SetSliderEnabled(fade, fadeBox, on)
	end)
end }

pages[2] = { title = "Map", build = function(left, right)
	left:Heading("Flight points")
	left:Check("showFlightPathsMap", "Show")
	left:Size("mapFlightIconSize")
	left:Heading("Town services (whole zone)")
	left:Check("showAuctioneerMap", "Auction houses")
	left:Check("showBankMap", "Banks")
	left:Check("showMailboxMap", "Mailboxes")
	left:Check("showInnkeeperMap", "Innkeepers")
	left:Size("mapLocationIconSize")

	right:Heading("Waypoints")
	right:Check("showWaypointsMinimap", "Also on the minimap")
	right:Size("mapIconSize")
	right:Heading("Your corpse")
	right:Check("showCorpseMap", "Show while you're a ghost")
	right:Size("mapCorpseIconSize")
	right:Heading("Quest tracker")
	right:Check("sortQuestsByDistance", "Sort by distance")
end }

pages[3] = { title = "People", build = function(left, right, minHeight)
	-- Settings.lua's help for these points to its Connections tab.
	local favHelp = {
		showFavoritesCompass = "Shows your Wayfinder connections on the compass when they're in your zone and not in "
			.. "your party. Manage them under Your connections.",
		showFavoritesMap = "Shows your Wayfinder connections on the world map, on any map they're on. Manage them "
			.. "under Your connections.",
	}
	-- Each label says what it does on its own: the compass group, then the map group.
	local function People(title, sameZone, keys)
		left:Heading(title)
		left:Check(keys[1], "Show on the compass" .. (sameZone and " (same zone)" or ""), favHelp[keys[1]])
		left:Check(keys[2], "Class-color dots on the compass")
		left:Size(keys[3], "Compass icons")
		left:Check(keys[4], "Show on the map", favHelp[keys[4]])
		left:Check(keys[5], "Class-color dots on the map")
		left:Size(keys[6], "Map icons")
	end
	People("Your party", false, { "showPartyCompass", "compassPartyIconDots", "compassPartyIconSize",
		"showPartyMap", "mapPartyIconDots", "mapPartyIconSize" })
	People("Connections (outside your party)", true, { "showFavoritesCompass", "compassFavIconDots", "compassFavIconSize",
		"showFavoritesMap", "mapFavIconDots", "mapFavIconSize" })

	-- Privacy: sharing your location (Settings.lua's minimap button switches
	-- it too), private characters (Privacy.lua; the characters are the ones
	-- this PC knows when the page is built, at login), and the minimap button.
	local Privacy = PC.Privacy
	right:Heading("Privacy")
	right:Check("shareWithConnections", "Share my location (all characters)")
	local mine, others = Privacy.MyCharacters()
	right:Toggle("This character is private", "While you're on " .. (mine or "this character") .. ", Wayfinder tells "
		.. "your connections nothing: they can't see it, and you won't see them on it. Same as /wf private.",
		function() return Privacy.IsPrivate(mine) end, function(on) Privacy.SetPrivate(mine, on) end)
	if #others > 0 then
		right:Text("Your other characters (ticked = private):", "A private character is never shared with your "
			.. "connections, and they can't see you while you're on it.", "Your other characters")
		for _, name in ipairs(others) do
			right:Toggle(name, nil, function() return Privacy.IsPrivate(name) end,
				function(on) Privacy.SetPrivate(name, on) end)
		end
	end
	right:Check("newCharsPrivate", "New characters start private")
	right:Steps("charExpiry", "Forget after", "Characters not seen for this long are forgotten: your own stop being "
		.. "shared with your connections, and your connections' ones are dropped (their most recent one always "
		.. "stays). A forgotten character is found again the next time it logs in.",
		{ "7 days", "15 days", "30 days", "Never" })
	right:Check("showMinimapButton", "Minimap button")
	right.y = right.y - 6
	ConnectionList(right, minHeight)
end }

-- Settings in Settings.lua's TABS that no page places (added there later):
-- shown here so they're never out of reach.
local function Unplaced()
	local keys = {}
	for key in pairs(Defs()) do
		if not placed[key] then keys[#keys + 1] = key end
	end
	table.sort(keys)
	return keys
end

-- Which settings the pages place is only known once all of them are built,
-- so the Compass page gets this section afterwards (FinishPlacement). The
-- list is kept: building the section places them.
local unplacedKeys

local function AppendUnplaced(instance)
	if instance.appended then return end
	instance.appended = true
	local keys = unplacedKeys
	if #keys == 0 then return end
	local L = instance.left
	L:Heading("New settings")
	for _, key in ipairs(keys) do
		local def = Defs()[key]
		if def.kind == "check" then
			L:Check(key, def.label)
		elseif def.kind == "slider" then
			L:Slider(key, def.label)
		elseif def.kind == "color" then
			L:Color(key, def.label)
		end
	end
	instance.content:SetHeight(instance.height())
end

local function FinishPlacement()
	if unplacedKeys then return end
	unplacedKeys = Unplaced()
	for _, instance in ipairs(instances) do
		if instance.left then AppendUnplaced(instance) end
	end
end

-- ---------------------------------------------------------------------------
-- Building a page (in the window and in Options > AddOns)
-- ---------------------------------------------------------------------------

local function BuildInstance(page, parent, x, y)
	local scroll = CreateFrame("ScrollFrame", nil, parent, "ScrollFrameTemplate")
	scroll:SetPoint("TOPLEFT", x, y)
	scroll:SetPoint("BOTTOMRIGHT", -24, 4)
	local content = CreateFrame("Frame", nil, scroll)
	content:SetSize(CONTENT_WIDTH, 10)
	scroll:SetScrollChild(content)
	local instance = { frame = parent, refresh = {} }
	local left = NewLayout(content, instance.refresh, 0, -4, COLUMN_WIDTH)
	local right = NewLayout(content, instance.refresh, COLUMN_WIDTH + COLUMN_GAP, -4, COLUMN_WIDTH)
	local function height() return math.max(-left.y, -right.y) + 20 end
	page.build(left, right, height)
	content:SetHeight(height())
	parent:HookScript("OnShow", function() RefreshInstance(instance) end)
	instances[#instances + 1] = instance
	if page == pages[1] then
		instance.left, instance.content, instance.height = left, content, height
		if unplacedKeys then AppendUnplaced(instance) end
	end
	return instance
end

-- ---------------------------------------------------------------------------
-- The floating window
-- ---------------------------------------------------------------------------

local function Solid(parent, layer, color)
	local t = parent:CreateTexture(nil, layer)
	t:SetColorTexture(unpack(color))
	return t
end

local function Border(frame)
	for _, side in ipairs({ { "TOPLEFT", "TOPRIGHT", nil, 1 }, { "BOTTOMLEFT", "BOTTOMRIGHT", nil, 1 },
			{ "TOPLEFT", "BOTTOMLEFT", 1, nil }, { "TOPRIGHT", "BOTTOMRIGHT", 1, nil } }) do
		local t = Solid(frame, "BORDER", COLOR_LINE)
		t:SetPoint(side[1])
		t:SetPoint(side[2])
		if side[3] then t:SetWidth(side[3]) else t:SetHeight(side[4]) end
	end
end

local function SelectPage(index)
	for i, entry in ipairs(window.entries) do
		local selected = i == index
		entry.page:SetShown(selected)
		entry.marker:SetShown(selected)
		if selected then entry.label:SetTextColor(1, 1, 1) else entry.label:SetTextColor(0.7, 0.7, 0.7) end
	end
end

local function Version()
	local get = (C_AddOns and C_AddOns.GetAddOnMetadata) or GetAddOnMetadata
	return get and get("Wayfinder", "Version") or ""
end

local function CreateWindow()
	local saved = PC.db.psiWindow or {}
	window = CreateFrame("Frame", "WayfinderPsiSettings", UIParent)
	window:SetSize(math.max(WIDTH, saved.width or WIDTH), saved.height or HEIGHT)
	window:SetPoint("CENTER")
	window:SetFrameStrata("HIGH")
	window:SetToplevel(true)
	window:SetClampedToScreen(true)
	window:SetMovable(true)
	window:EnableMouse(true)
	window:RegisterForDrag("LeftButton")
	window:SetScript("OnDragStart", window.StartMoving)
	window:SetScript("OnDragStop", window.StopMovingOrSizing)
	table.insert(UISpecialFrames, "WayfinderPsiSettings") -- Escape closes it
	window:Hide()
	Solid(window, "BACKGROUND", COLOR_BG):SetAllPoints()
	Border(window)

	local title = window:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
	title:SetPoint("TOPLEFT", PAD, -12)
	title:SetText("Wayfinder")
	title:SetTextColor(unpack(COLOR_ACCENT))
	local subtitle = window:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	subtitle:SetPoint("LEFT", title, "RIGHT", 10, -1)
	subtitle:SetText("Psi Edition")
	local close = CreateFrame("Button", nil, window, "UIPanelCloseButton")
	close:SetPoint("TOPRIGHT", -4, -4)

	local nav = CreateFrame("Frame", nil, window)
	nav:SetPoint("TOPLEFT", 1, -HEADER)
	nav:SetPoint("BOTTOMLEFT", 1, FOOTER)
	nav:SetWidth(NAV_WIDTH)
	Solid(nav, "BACKGROUND", COLOR_NAV):SetAllPoints()
	for _, y in ipairs({ -HEADER, FOOTER }) do
		local line = Solid(window, "BORDER", COLOR_LINE)
		line:SetHeight(1)
		if y < 0 then
			line:SetPoint("TOPLEFT", 1, y)
			line:SetPoint("TOPRIGHT", -1, y)
		else
			line:SetPoint("BOTTOMLEFT", 1, y)
			line:SetPoint("BOTTOMRIGHT", -1, y)
		end
	end

	window.entries = {}
	local navY = -8
	for i, page in ipairs(pages) do
		local button = CreateFrame("Button", nil, nav)
		button:SetSize(NAV_WIDTH, 28)
		button:SetPoint("TOPLEFT", 0, navY)
		navY = navY - 30
		local highlight = button:CreateTexture(nil, "HIGHLIGHT")
		highlight:SetAllPoints()
		highlight:SetColorTexture(1, 1, 1, 0.06)
		local marker = Solid(button, "ARTWORK", { COLOR_ACCENT[1], COLOR_ACCENT[2], COLOR_ACCENT[3], 1 })
		marker:SetPoint("TOPLEFT")
		marker:SetPoint("BOTTOMLEFT")
		marker:SetWidth(3)
		local label = button:CreateFontString(nil, "OVERLAY", "GameFontNormal")
		label:SetPoint("LEFT", 14, 0)
		label:SetText(page.title)
		button:SetScript("OnClick", function() SelectPage(i) end)
		local frame = CreateFrame("Frame", nil, window)
		frame:SetPoint("TOPLEFT", nav, "TOPRIGHT", PAD, -8)
		frame:SetPoint("BOTTOMRIGHT", -PAD, FOOTER + 4)
		frame:Hide()
		BuildInstance(page, frame, 0, 0)
		window.entries[i] = { page = frame, marker = marker, label = label }
	end
	FinishPlacement()

	local version = window:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	version:SetPoint("BOTTOMLEFT", PAD, 13)
	version:SetText("Wayfinder " .. Version() .. " - Psi Edition (/wf psi off for the standard layout)")
	local reload = CreateFrame("Button", nil, window, "UIPanelButtonTemplate")
	reload:SetSize(110, 22)
	reload:SetPoint("BOTTOMRIGHT", -PAD - 12, 8) -- clear of the grip
	reload:SetText("Reload UI")
	reload:SetScript("OnClick", ReloadUI)

	-- Resizable from the bottom right corner; the size is remembered. Never
	-- narrower than the two columns, so nothing gets cut off; taller shows
	-- more of a page (they scroll).
	window:SetResizable(true)
	if window.SetResizeBounds then window:SetResizeBounds(WIDTH, MIN_HEIGHT, MAX_WIDTH, MAX_HEIGHT) end
	local grip = CreateFrame("Button", nil, window)
	grip:SetSize(16, 16)
	grip:SetPoint("BOTTOMRIGHT", -2, 2)
	grip:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
	grip:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
	grip:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
	grip:SetScript("OnMouseDown", function() window:StartSizing("BOTTOMRIGHT") end)
	grip:SetScript("OnMouseUp", function()
		window:StopMovingOrSizing()
		local width, height = window:GetSize()
		PC.db.psiWindow = { width = math.floor(width + 0.5), height = math.floor(height + 0.5) }
	end)
	SelectPage(1)
end

function Psi.Toggle()
	if not PC.db then return end
	if not window then CreateWindow() end
	window:SetShown(not window:IsShown())
end

-- ---------------------------------------------------------------------------
-- Options > AddOns: Compass as the Wayfinder page, Map and People under it
-- ---------------------------------------------------------------------------

local function Canvas(page)
	local canvas = CreateFrame("Frame", nil, UIParent)
	canvas:Hide()
	local title = canvas:CreateFontString(nil, "OVERLAY", "GameFontHighlightHuge")
	title:SetPoint("TOPLEFT", 16, -16)
	title:SetText("Wayfinder: " .. page.title)
	BuildInstance(page, canvas, 16, -52)
	return canvas
end

-- Called by Settings.lua's Init (PLAYER_LOGIN) instead of its own build when
-- the flag is on.
function Psi.Init()
	Psi.inUse = true
	hooksecurefunc(PC.Settings, "RefreshFavorites", Psi.RefreshConnections)
	if Settings and Settings.RegisterCanvasLayoutCategory and Settings.RegisterAddOnCategory then
		local main = Settings.RegisterCanvasLayoutCategory(Canvas(pages[1]), "Wayfinder")
		Settings.RegisterAddOnCategory(main)
		if Settings.RegisterCanvasLayoutSubcategory then
			for i = 2, #pages do Settings.RegisterCanvasLayoutSubcategory(main, Canvas(pages[i]), pages[i].title) end
		end
		FinishPlacement()
	end
	if unplacedKeys and #unplacedKeys > 0 then
		Print("Psi Edition: " .. #unplacedKeys .. " setting(s) not placed on a page yet, shown under New settings "
			.. "on the Compass page: " .. table.concat(unplacedKeys, ", "))
	end
end
