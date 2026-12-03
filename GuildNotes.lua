-- GuildNotes: shared guild notes for map locations, NPCs, players, items and general topics.
local ADDON = "GuildNotes"
local PREFIX = "GNOTES2"
local SEP = "\t"
local MAX_TEXT, MAX_SUBJECT = 90, 30
local TYPE_LABEL = { unit = "Unit", item = "Item", pin = "Map Pin", general = "General" }
local ICON = "Interface\\Icons\\INV_Misc_Note_01"

local GN = {}
_G.GuildNotes = GN

local db, pins, sendQueue = nil, {}, {}
local guildKey, guildGeneration, OnGuildChanged = nil, 0, nil
local browser, config -- main windows, built lazily
local placing -- pending text while waiting for a map click

local function Print(msg) print("|cff33ff99GuildNotes:|r " .. tostring(msg)) end

---------------------------------------------------------------------------
-- Guild-styled UI helpers
---------------------------------------------------------------------------
local BACKDROP = {
	bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
	edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Gold-Border",
	tile = true, tileSize = 32, edgeSize = 32,
	insets = { left = 11, right = 12, top = 12, bottom = 11 },
}
local PANEL = {
	bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
	edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
	tile = true, tileSize = 16, edgeSize = 14,
	insets = { left = 3, right = 3, top = 3, bottom = 3 },
}

-- A draggable gold-bordered window with a banner title and close button
local function CreateWindow(name, w, h, title)
	local f = CreateFrame("Frame", name, UIParent, "BackdropTemplate")
	f:SetSize(w, h)
	f:SetPoint("CENTER")
	f:SetFrameStrata("DIALOG")
	f:SetBackdrop(BACKDROP)
	f:SetMovable(true); f:EnableMouse(true); f:SetClampedToScreen(true)
	f:SetToplevel(true)
	f:RegisterForDrag("LeftButton")
	f:SetScript("OnDragStart", f.StartMoving)
	f:SetScript("OnDragStop", f.StopMovingOrSizing)
	tinsert(UISpecialFrames, name)
	local banner = f:CreateTexture(nil, "ARTWORK")
	banner:SetTexture("Interface\\DialogFrame\\UI-DialogBox-Header")
	banner:SetSize(300, 64)
	banner:SetPoint("TOP", 0, 12)
	f.title = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	f.title:SetPoint("TOP", banner, "TOP", 0, -14)
	f.title:SetText(title)
	local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
	close:SetPoint("TOPRIGHT", -4, -4)
	return f
end

-- Anchor `frame` beside `other`. `other` is first pinned to the screen so the
-- two never end up anchored to each other (which WoW rejects as a loop).
local function PlaceBeside(frame, other, side)
	local l, t = other:GetLeft(), other:GetTop()
	if l and t then
		other:ClearAllPoints()
		other:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", l, t)
	end
	frame:ClearAllPoints()
	if side == "right" then
		frame:SetPoint("TOPLEFT", other, "TOPRIGHT", 8, 0)
	else
		frame:SetPoint("TOPRIGHT", other, "TOPLEFT", -8, 0)
	end
end

local function CreatePanel(parent)
	local p = CreateFrame("Frame", nil, parent, "BackdropTemplate")
	p:SetBackdrop(PANEL)
	p:SetBackdropColor(0.05, 0.03, 0.01, 0.85)
	p:SetBackdropBorderColor(0.8, 0.65, 0.2, 1)
	return p
end

-- Large, high-contrast text input
local function CreateEdit(parent, w, h)
	local e = CreateFrame("EditBox", nil, parent, "BackdropTemplate")
	e:SetSize(w, h)
	e:SetBackdrop(PANEL)
	e:SetBackdropColor(0, 0, 0, 0.7)
	e:SetBackdropBorderColor(0.6, 0.5, 0.2, 1)
	e:SetFontObject("ChatFontNormal")
	e:SetTextInsets(8, 8, 0, 0)
	e:SetAutoFocus(false)
	e:SetScript("OnEscapePressed", e.ClearFocus)
	e:SetScript("OnEditFocusGained", function(s) s:SetBackdropBorderColor(1, 0.82, 0, 1) end)
	e:SetScript("OnEditFocusLost", function(s) s:SetBackdropBorderColor(0.6, 0.5, 0.2, 1) end)
	return e
end

local function Label(parent, text, point, rel, x, y)
	local fs = parent:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	fs:SetPoint(point, rel, point, x, y)
	fs:SetText(text)
	return fs
end

local VERSION = "1.3.0-beta"

local function ParseVersion(v)
	if type(v) ~= "string" or #v > 64 then return nil end
	local major, minor, patch, suffix = v:match("^(%d+)%.(%d+)%.(%d+)(.*)$")
	if not major then return nil end
	local pre
	if suffix ~= "" then
		local value = suffix:match("^%-([%w%.%-]+)$")
		if not value or value:sub(1, 1) == "." or value:sub(-1) == "." or value:find("..", 1, true) then return nil end
		pre = {}
		for part in value:gmatch("[^.]+") do pre[#pre + 1] = part end
	end
	return { tonumber(major), tonumber(minor), tonumber(patch), pre }
end

local function VersionIsNewer(candidate, current)
	local a, b = ParseVersion(candidate), ParseVersion(current)
	if not a or not b then return false end
	for i = 1, 3 do
		if a[i] ~= b[i] then return a[i] > b[i] end
	end
	if not a[4] then return b[4] ~= nil end
	if not b[4] then return false end
	for i = 1, math.max(#a[4], #b[4]) do
		local x, y = a[4][i], b[4][i]
		if not x then return false end
		if not y then return true end
		if x ~= y then
			local xn, yn = x:match("^%d+$"), y:match("^%d+$")
			if xn and yn then
				x, y = x:gsub("^0+", ""), y:gsub("^0+", "")
				if #x ~= #y then return #x > #y end
				return x > y
			end
			if xn then return false end
			if yn then return true end
			return x > y
		end
	end
	return false
end
local updateWarned
local DEFAULTS = {
	loginMessage = true, minimapButton = true, minimapAngle = 215,
	tooltips = true, tooltipLines = 5, mapPins = true, pinSize = 34, notify = true, sound = true, badges = true,
	mapMod = "CTRL", minimapMod = "CTRL", itemMod = "ALT",
	toasts = true, toastPins = true, toastNPCs = true, toastItems = true, toastRadius = 40, toastSeconds = 6,
}
local function Opt(k)
	local s = GuildNotesDB and GuildNotesDB.settings
	if s and s[k] ~= nil then return s[k] end
	return DEFAULTS[k]
end
local function SetOpt(k, v)
	GuildNotesDB = GuildNotesDB or {}
	GuildNotesDB.settings = GuildNotesDB.settings or {}
	GuildNotesDB.settings[k] = v
end

local function Clean(s, max)
	s = tostring(s or ""):gsub("[%c|]", " "):gsub("^%s+", ""):gsub("%s+$", "")
	if #s > max then
		s = s:sub(1, max)
		-- drop a partial trailing UTF-8 sequence
		while #s > 0 and s:byte(#s) >= 0x80 and s:byte(#s) < 0xC0 do s = s:sub(1, -2) end
		if #s > 0 and s:byte(#s) >= 0xC0 then s = s:sub(1, -2) end
	end
	return s
end

local function MyName() return (UnitName("player")) end

local function CurrentGuildKey()
	if not IsInGuild() or not (C_Club and C_Club.GetGuildClubId) then return nil end
	local id = C_Club.GetGuildClubId()
	if not id or id == 0 then return nil end
	return tostring(id)
end

local function Store()
	local key = CurrentGuildKey()
	if key ~= guildKey then
		local previous = guildKey
		guildKey, db = key, nil
		guildGeneration = guildGeneration + 1
		wipe(sendQueue)
		if OnGuildChanged then OnGuildChanged(previous) end
	end
	if not key then return nil end
	if db then return db end
	GuildNotesDB = GuildNotesDB or {}
	GuildNotesDB.guildsByClubID = GuildNotesDB.guildsByClubID or {}
	db = GuildNotesDB.guildsByClubID[key]
	if not db then
		db = { notes = {}, lastSeen = 0 }
		GuildNotesDB.guildsByClubID[key] = db
	end
	return db
end

local function CountNotes()
	local s, count = Store(), 0
	if s then for _, n in pairs(s.notes) do if not n.deleted then count = count + 1 end end end
	return count
end

-- Guild officers (rank index 0 = guild master, up to OFFICER_RANK) may delete any note
local OFFICER_RANK = 1
local function IsOfficer()
	local _, _, rank = GetGuildInfo("player")
	return rank ~= nil and rank <= OFFICER_RANK
end

local function SenderIsOfficer(who)
	for i = 1, GetNumGuildMembers() do
		local name, _, rank = GetGuildRosterInfo(i)
		if name and Ambiguate(name, "none") == who then return rank <= OFFICER_RANK end
	end
	return false
end

local function CanDelete(n) return n.author == MyName() or IsOfficer() end

-- Hard cap on stored entries per guild, so nobody can bloat everyone's saved data
local MAX_NOTES = 2000
local TOMBSTONE_KEEP = 30 * 86400

local function HasRoom(s)
	local total, oldTombstones = 0, {}
	for id, n in pairs(s.notes) do
		total = total + 1
		if n.deleted and time() - (n.time or 0) > TOMBSTONE_KEEP then oldTombstones[#oldTombstones + 1] = id end
	end
	if total < MAX_NOTES then return true end
	for _, id in ipairs(oldTombstones) do s.notes[id] = nil end
	return #oldTombstones > 0
end

---------------------------------------------------------------------------
-- Networking
---------------------------------------------------------------------------
local registerPrefix = (C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix) or RegisterAddonMessagePrefix
local sendAddon = (C_ChatInfo and C_ChatInfo.SendAddonMessage) or SendAddonMessage

local sender = CreateFrame("Frame")
local acc = 0
sender:SetScript("OnUpdate", function(_, dt)
	acc = acc + dt
	if acc < 0.15 then return end
	acc = 0
	if #sendQueue == 0 then return end
	local s = Store()
	local entry = table.remove(sendQueue, 1)
	if s and entry and entry.guild == guildKey then sendAddon(PREFIX, entry.message, "GUILD") end
end)

local MAX_QUEUE = 400
local function Queue(msg)
	if not Store() then return false end
	local wire = guildKey .. SEP .. msg
	if #wire > 255 then Print("Note is too long to send; shorten it and try again."); return false end
	if #sendQueue >= MAX_QUEUE then Print("Send queue is full; try again shortly."); return false end
	sendQueue[#sendQueue + 1] = { guild = guildKey, message = wire }
	return true
end

-- Drop a queued note another member has already broadcast, so sync replies aren't duplicated
local function Unqueue(id)
	local prefix = "N" .. SEP .. id .. SEP
	for i = #sendQueue, 1, -1 do
		local message = sendQueue[i].message
		local body = message:match("^[^\t]+\t(.*)$")
		if body and body:sub(1, #prefix) == prefix then table.remove(sendQueue, i) end
	end
end

local function Encode(n)
	return table.concat({ "N", n.id, n.type, n.key or "", n.mapID or 0, n.x and string.format("%.4f", n.x) or 0,
		n.y and string.format("%.4f", n.y) or 0, n.time, n.author, n.subject or "", n.text }, SEP)
end

-- Deletions are tombstones whose time is the deletion time, so members who were offline still receive them
local function EncodeDelete(n, relayed)
	return table.concat({ "D", n.id, n.author or "", n.time, relayed and "R" or "" }, SEP)
end

local function Tombstone(id, author, when)
	return { id = id, deleted = true, time = when, author = author, type = "general", text = "" }
end

local MAX_CLOCK_SKEW = 86400

local function Decode(parts)
	local n = {
		id = Clean(parts[2], 40), type = parts[3], key = Clean(parts[4], 40), mapID = tonumber(parts[5]) or 0,
		x = tonumber(parts[6]), y = tonumber(parts[7]), time = tonumber(parts[8]),
		author = Clean(parts[9], 24), subject = Clean(parts[10], MAX_SUBJECT), text = Clean(parts[11], MAX_TEXT),
	}
	if n.id == "" or n.author == "" or n.text == "" or not TYPE_LABEL[n.type] or not n.time then return nil end
	-- a bogus future timestamp would otherwise poison sync for the whole guild
	if n.time <= 0 or n.time > time() + MAX_CLOCK_SKEW then return nil end
	if n.type == "pin" and not (n.x and n.y and n.x >= 0 and n.x <= 1 and n.y >= 0 and n.y <= 1) then return nil end
	if n.type ~= "pin" then n.x, n.y, n.mapID = nil, nil, 0 end
	return n
end

local function Refresh() if GN.RefreshAll then GN.RefreshAll() end end

local function Accept(n)
	local s = Store()
	if not s or s.notes[n.id] or not HasRoom(s) then return end
	s.notes[n.id] = n
	if n.time > (s.lastSeen or 0) then s.lastSeen = n.time end
	if Opt("notify") and n.author ~= MyName() and time() - n.time < 120 then
		Print(string.format("|cffffd100%s|r added a note: %s", n.author, n.text))
		if Opt("sound") and PlaySound and SOUNDKIT then PlaySound(SOUNDKIT.IG_QUEST_LIST_OPEN) end
	end
	return true
end

local rateWindow, lastRequest = {}, {}

-- Per-sender flood guard: at most 300 messages a minute
local function Throttled(who)
	local now = GetTime()
	local r = rateWindow[who]
	if not r or now - r.start > 60 then r = { start = now, count = 0 }; rateWindow[who] = r end
	r.count = r.count + 1
	return r.count > 300
end

local function OnMessage(msg, sender_)
	local s = Store()
	if not (s and msg and sender_) then return end
	local messageGuild, body = msg:match("^([^\t]+)\t(.*)$")
	if messageGuild ~= guildKey or not body then return end
	local who = Ambiguate(sender_, "none")
	if Throttled(who) then return end
	local parts = { strsplit(SEP, body) }
	local kind = parts[1]
	if kind == "N" then
		local n = Decode(parts)
		if n then
			if Accept(n) then Refresh() else Unqueue(n.id) end
		end
	elseif kind == "D" then
		local id = Clean(parts[2], 40)
		if id == "" then return end
		local by = Clean(parts[3], 24)
		if by == "" then by = who end
		local when = math.min(tonumber(parts[4]) or time(), time())
		local n = s.notes[id]
		if n and n.deleted then return end
		local owner = n and n.author or by
		-- Live deletions must come from the author or an officer. Relayed ones (sync replies)
		-- can't be verified, so they only need to name the note's author.
		local relayed = parts[5] == "R"
		local allowed = by == owner and relayed or who == owner or SenderIsOfficer(who)
		if not allowed or (not n and not HasRoom(s)) then return end
		s.notes[id] = Tombstone(id, owner, when)
		if when > (s.lastSeen or 0) then s.lastSeen = when end
		Refresh()
	elseif kind == "V" then
		if VersionIsNewer(parts[2], VERSION) and not updateWarned then
			updateWarned = true
			Print(string.format("|cffff8040A newer version (%s) is in use by %s. You have %s - check your add-on manager for updates.|r",
				Clean(parts[2], 12), who, VERSION))
		end
	elseif kind == "R" and who ~= MyName() then
		local now = GetTime()
		if lastRequest[who] and now - lastRequest[who] < 30 then return end
		lastRequest[who] = now
		Queue("V" .. SEP .. VERSION)
		local since = tonumber(parts[2]) or 0
		local generation = guildGeneration
		C_Timer.After(1 + math.random() * 5, function()
			if not Store() or generation ~= guildGeneration then return end
			local newer = {}
			for _, n in pairs(s.notes) do
				if (n.time or 0) > since then newer[#newer + 1] = n end
			end
			-- oldest first, so a requester that gets only a partial batch still advances in order
			table.sort(newer, function(a, b) return a.time < b.time end)
			for i = 1, math.min(#newer, 60) do
				local n = newer[i]
				Queue(n.deleted and EncodeDelete(n, true) or Encode(n))
			end
		end)
	end
end

---------------------------------------------------------------------------
-- Note API
---------------------------------------------------------------------------
local function NewId() return string.format("%x%04x%04x", time(), math.random(0, 0xFFFF), math.random(0, 0xFFFF)) end

function GN.AddNote(t)
	local s = Store()
	if not s then Print("Guild identity is unavailable. Join a guild or try again when guild information loads."); return end
	local n = {
		id = NewId(), type = t.type, key = Clean(t.key, 40), subject = Clean(t.subject, MAX_SUBJECT),
		text = Clean(t.text, MAX_TEXT), mapID = t.mapID or 0, x = t.x, y = t.y,
		time = time(), author = Clean(MyName(), 24),
	}
	if n.text == "" then Print("Note text is empty."); return end
	if not HasRoom(s) then Print("Your guild has reached the note limit. Delete some notes first."); return end
	if not Queue(Encode(n)) then return end
	s.notes[n.id] = n
	s.lastSeen = math.max(s.lastSeen or 0, n.time)
	Refresh()
	return n
end

function GN.DeleteNote(id)
	local s = Store()
	local n = s and s.notes[id]
	if not n or n.deleted then return end
	if not CanDelete(n) then Print("You can only delete your own notes (officers can delete any)."); return end
	local deleted = Tombstone(id, n.author, time())
	if not Queue(EncodeDelete(deleted)) then return end
	s.notes[id] = deleted
	s.lastSeen = math.max(s.lastSeen or 0, s.notes[id].time)
	Refresh()
end

local function NotesFor(ntype, key)
	local out, s = {}, Store()
	if not s then return out end
	for _, n in pairs(s.notes) do
		if not n.deleted and n.type == ntype and n.key == key then out[#out + 1] = n end
	end
	table.sort(out, function(a, b) return a.time > b.time end)
	return out
end

-- Cheap "does this unit/item have notes?" lookup for badges; rebuilt after any change
local noteIndex, indexDirty = {}, true
local function NoteCount(ntype, key)
	if indexDirty then
		local s = Store()
		wipe(noteIndex)
		if s then
			for _, n in pairs(s.notes) do
				if not n.deleted and n.key and n.key ~= "" and (n.type == "unit" or n.type == "item") then
					local k = n.type .. "/" .. n.key
					noteIndex[k] = (noteIndex[k] or 0) + 1
				end
			end
			indexDirty = false
		end
	end
	return noteIndex[ntype .. "/" .. key] or 0
end
---------------------------------------------------------------------------
---------------------------------------------------------------------------
-- Unit / item helpers
---------------------------------------------------------------------------
local function UnitKey(unit)
	if not unit or not UnitExists(unit) then return end
	local guid = UnitGUID(unit)
	local name = UnitName(unit)
	if not guid or not name then return end
	if UnitIsPlayer(unit) then return "p:" .. name:lower(), name end
	local id = select(6, strsplit("-", guid))
	if id then return "n:" .. id, name end
end

local function ItemKey(link)
	local id = link and tostring(link):match("item:(%d+)")
	local getInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
	if id then return "i:" .. id, (getInfo and getInfo(link)) or link:match("%[(.-)%]") or id end
end

---------------------------------------------------------------------------
-- Tooltips
---------------------------------------------------------------------------
local function AddToTooltip(tt, ntype, key)
	if not Opt("tooltips") or not key or not tt or not tt.AddLine then return end
	local list = NotesFor(ntype, key)
	if #list == 0 then return end
	local max = Opt("tooltipLines")
	tt:AddLine(" ")
	tt:AddLine(string.format("|T%s:18|t Guild Notes (%d)", ICON, #list), 1, 0.82, 0)
	for i = 1, math.min(max, #list) do
		tt:AddLine(string.format("%s |cff888888- %s|r", list[i].text, list[i].author), 1, 1, 1, true)
	end
	if #list > max then tt:AddLine(string.format("+%d more (/gn)", #list - max), 0.6, 0.6, 0.6) end
	tt:Show()
end

local function HookTooltips()
	if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum and Enum.TooltipDataType then
		TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Unit, function(tt)
			if tt ~= GameTooltip then return end
			local _, unit = tt:GetUnit()
			AddToTooltip(tt, "unit", (UnitKey(unit)))
		end)
		TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, function(tt)
			if tt ~= GameTooltip and tt ~= ItemRefTooltip then return end
			local _, link = tt:GetItem()
			AddToTooltip(tt, "item", (ItemKey(link)))
		end)
	else
		GameTooltip:HookScript("OnTooltipSetUnit", function(tt)
			local _, unit = tt:GetUnit()
			AddToTooltip(tt, "unit", (UnitKey(unit)))
		end)
		for _, tt in ipairs({ GameTooltip, ItemRefTooltip }) do
			tt:HookScript("OnTooltipSetItem", function(self)
				local _, link = self:GetItem()
				AddToTooltip(self, "item", (ItemKey(link)))
			end)
		end
	end
end

---------------------------------------------------------------------------
-- Map pins
---------------------------------------------------------------------------
local PIN_FADE_AGE = 600 -- notes newer than this pulse

local function ApplyPinSize(p, size)
	p:SetSize(size, size)
	p.glow:SetSize(size * 1.9, size * 1.9)
	p.bg:SetSize(size * 0.72, size * 0.72)
	p.icon:SetSize(size * 0.6, size * 0.6)
	p.ring:SetSize(size * 1.7, size * 1.7)
end

local function GetPin(i)
	local canvas = WorldMapFrame:GetCanvas()
	local p = pins[i]
	if not p then
		p = CreateFrame("Button", nil, canvas)
		p:SetFrameStrata("HIGH")
		p:SetFrameLevel(canvas:GetFrameLevel() + 200)

		p.glow = p:CreateTexture(nil, "BACKGROUND")
		p.glow:SetTexture("Interface\\Buttons\\UI-ActionButton-Border")
		p.glow:SetBlendMode("ADD")
		p.glow:SetPoint("CENTER")
		p.glow:SetAlpha(0)
		p.pulse = p.glow:CreateAnimationGroup()
		p.pulse:SetLooping("BOUNCE")
		local a = p.pulse:CreateAnimation("Alpha")
		a:SetFromAlpha(0.15); a:SetToAlpha(0.9); a:SetDuration(0.8)

		p.bg = p:CreateTexture(nil, "BACKGROUND", nil, 1)
		p.bg:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
		p.bg:SetPoint("CENTER", 0, 1)
		p.icon = p:CreateTexture(nil, "ARTWORK")
		p.icon:SetTexture(ICON)
		p.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
		p.icon:SetPoint("CENTER", 0, 1)
		p.ring = p:CreateTexture(nil, "OVERLAY")
		p.ring:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
		p.ring:SetPoint("TOPLEFT")

		p.label = p:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		p.label:SetPoint("TOP", p, "BOTTOM", 0, 2)
		p.label:SetShadowOffset(1, -1)

		p:SetScript("OnEnter", function(self)
			local n = self.note
			GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
			GameTooltip:AddLine("Guild Note", 1, 0.82, 0)
			GameTooltip:AddLine(n.text, 1, 1, 1, true)
			GameTooltip:AddLine(" ")
			GameTooltip:AddLine(string.format("%s  -  %s", n.author, date("%b %d, %Y", n.time)), 0.7, 0.7, 0.7)
			if CanDelete(n) then GameTooltip:AddLine("Shift + right-click to delete", 1, 0.4, 0.4) end
			GameTooltip:Show()
			self.glow:SetAlpha(0.9); self.pulse:Stop()
		end)
		p:SetScript("OnLeave", function(self) GameTooltip:Hide(); self.glow:SetAlpha(0) end)
		p:RegisterForClicks("RightButtonUp")
		p:SetScript("OnClick", function(self)
			if IsShiftKeyDown() then GN.DeleteNote(self.note.id) end
		end)
		pins[i] = p
	end
	return p
end

local pinState = {}

local function RefreshPins()
	if not (WorldMapFrame and WorldMapFrame.GetCanvas) then return end
	for _, p in ipairs(pins) do p:Hide(); p.pulse:Stop() end
	if not WorldMapFrame:IsShown() or not Opt("mapPins") then return end
	local mapID = WorldMapFrame:GetMapID()
	local s = Store()
	if not (mapID and s) then return end
	local canvas = WorldMapFrame:GetCanvas()
	local w, h = canvas:GetWidth(), canvas:GetHeight()
	local scale = WorldMapFrame.GetCanvasScale and WorldMapFrame:GetCanvasScale() or canvas:GetScale() or 1
	scale = math.max(scale, 0.1)
	pinState.mapID, pinState.scale, pinState.w = mapID, scale, w
	local i, mine = 0, MyName()
	for _, n in pairs(s.notes) do
		if not n.deleted and n.type == "pin" and n.mapID == mapID and n.x and n.y then
			i = i + 1
			local p = GetPin(i)
			p.note = n
			ApplyPinSize(p, Opt("pinSize"))
			p:SetScale(1 / scale)
			p:ClearAllPoints()
			p:SetPoint("CENTER", canvas, "TOPLEFT", n.x * w * scale, -n.y * h * scale)
			p.ring:SetVertexColor(n.author == mine and 1 or 0.55, n.author == mine and 0.85 or 0.8, n.author == mine and 0.2 or 1)
			p.label:SetText(Clean(n.text, 18) .. (#n.text > 18 and "..." or ""))
			p:Show()
			if time() - n.time < PIN_FADE_AGE then p.pulse:Play() end
		end
	end
end

local overlay
local function StopPlacing()
	placing = nil
	if overlay then overlay:Hide() end
end

local function StartPlacing(text)
	if not (WorldMapFrame and WorldMapFrame.ScrollContainer) then Print("World map unavailable."); return end
	placing = text
	if not overlay then
		overlay = CreateFrame("Frame", nil, WorldMapFrame.ScrollContainer)
		overlay:SetAllPoints()
		overlay:SetFrameStrata("DIALOG")
		overlay:EnableMouse(true)
		local fs = overlay:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
		fs:SetPoint("TOP", 0, -10)
		fs:SetText("GuildNotes: left-click to place note, right-click to cancel")
		overlay:SetScript("OnMouseUp", function(self, button)
			if button == "LeftButton" and placing then
				local x, y = WorldMapFrame.ScrollContainer:GetNormalizedCursorPosition()
				local mapID = WorldMapFrame:GetMapID()
				if x and y and x >= 0 and x <= 1 and y >= 0 and y <= 1 then
					GN.AddNote({ type = "pin", text = placing, mapID = mapID, x = x, y = y })
				end
			end
			StopPlacing()
		end)
	end
	ShowUIPanel(WorldMapFrame)
	overlay:Show()
end

local function PlayerPosition()
	local mapID = C_Map.GetBestMapForUnit("player")
	if not mapID then return end
	local pos = C_Map.GetPlayerMapPosition(mapID, "player")
	if not pos then return end
	local x, y = pos:GetXY()
	if not x or (x == 0 and y == 0) then return end
	return mapID, x, y
end

---------------------------------------------------------------------------
-- Compose dialog
---------------------------------------------------------------------------
local COMPOSE_TYPES = { "Target", "Item", "Pin (my location)", "Pin (click map)", "General", "Selected" }
local SELECTED = 6
local compose

-- compose.pending = { type = "unit"|"item"|"pin", key, subject, mapID, x, y } is set by click shortcuts
local function UpdateComposeSubject()
	local t = compose.typeIndex
	local p = compose.pending
	if t == SELECTED then
		if not p then compose.typeIndex = 1; return UpdateComposeSubject() end
		local what = p.type == "pin" and "the clicked map spot" or (p.subject or "")
		compose.hint:SetText("Note will attach to: " .. what)
		compose.subject:SetText(p.type == "pin" and "" or (p.subject or ""))
		compose.subject:SetEnabled(false)
		UIDropDownMenu_SetText(compose.dropdown, p.type == "unit" and "Selected unit" or p.type == "item" and "Selected item" or "Selected spot")
		return
	end
	if t == 1 then
		local key, name = UnitKey("target")
		compose.subject:SetText(name or "")
		compose.hint:SetText(key and "Note will attach to your current target." or "Select a target first.")
	elseif t == 2 then
		compose.hint:SetText("Shift-click an item link into the subject box.")
	elseif t == 3 then
		compose.hint:SetText("Pins your current location on the map.")
	elseif t == 4 then
		compose.hint:SetText("After Save, click the world map to place the pin.")
	else
		compose.hint:SetText("A general note visible to the whole guild.")
	end
	compose.subject:SetEnabled(t == 2 or t == 5)
	if t ~= 1 and t ~= 2 and t ~= 5 then compose.subject:SetText("") end
	UIDropDownMenu_SetText(compose.dropdown, COMPOSE_TYPES[t])
end

local function SaveCompose()
	local t, text = compose.typeIndex, compose.text:GetText()
	local added
	if Clean(text, MAX_TEXT) == "" then Print("Enter some note text."); return end
	if t == SELECTED and compose.pending then
		local p = compose.pending
		added = GN.AddNote({ type = p.type, key = p.key, subject = p.subject, mapID = p.mapID, x = p.x, y = p.y, text = text })
	elseif t == 1 then
		local key, name = UnitKey("target")
		if not key then Print("Select a target first."); return end
		added = GN.AddNote({ type = "unit", key = key, subject = name, text = text })
	elseif t == 2 then
		local key, name = ItemKey(compose.subject:GetText())
		if not key then Print("Shift-click an item link into the subject box."); return end
		added = GN.AddNote({ type = "item", key = key, subject = name, text = text })
	elseif t == 3 then
		local mapID, x, y = PlayerPosition()
		if not mapID then Print("Could not determine your location."); return end
		added = GN.AddNote({ type = "pin", mapID = mapID, x = x, y = y, text = text })
	elseif t == 4 then
		compose:Hide()
		StartPlacing(text)
		compose.text:SetText("")
		return
	else
		local subj = Clean(compose.subject:GetText(), MAX_SUBJECT)
		added = GN.AddNote({ type = "general", key = "g", subject = subj ~= "" and subj or "General", text = text })
	end
	if not added then return end
	compose.text:SetText("")
	compose:Hide()
end

local function BuildCompose()
	local f = CreateWindow("GuildNotesCompose", 440, 340, "New Guild Note")
	f.typeIndex = 1

	Label(f, "Note type", "TOPLEFT", f, 28, -40)
	local dd = CreateFrame("Frame", "GuildNotesTypeDropdown", f, "UIDropDownMenuTemplate")
	dd:SetPoint("TOPLEFT", 12, -58)
	UIDropDownMenu_SetWidth(dd, 230)
	UIDropDownMenu_Initialize(dd, function()
		for idx, label in ipairs(COMPOSE_TYPES) do
			if idx ~= SELECTED or f.pending then
				local info = UIDropDownMenu_CreateInfo()
				info.text = idx == SELECTED and "Selected (from your click)" or label
				info.checked = f.typeIndex == idx
				info.func = function()
					f.typeIndex = idx
					CloseDropDownMenus()
					UpdateComposeSubject()
				end
				UIDropDownMenu_AddButton(info)
			end
		end
	end)
	f.dropdown = dd

	f.hint = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	f.hint:SetPoint("TOPLEFT", f, "TOPLEFT", 28, -98)
	f.hint:SetWidth(384); f.hint:SetJustifyH("LEFT")
	f.hint:SetMaxLines(2)
	f.hint:SetTextColor(0.85, 0.85, 0.7)

	Label(f, "Subject (item link or title)", "TOPLEFT", f, 28, -130)
	f.subject = CreateEdit(f, 384, 30)
	f.subject:SetPoint("TOPLEFT", 28, -152)
	f.subject:SetMaxLetters(200)

	Label(f, "Your note", "TOPLEFT", f, 28, -194)
	f.counter = f:CreateFontString(nil, "OVERLAY", "GameFontDisable")
	f.counter:SetPoint("TOPRIGHT", f, "TOPLEFT", 412, -196)
	f.text = CreateEdit(f, 384, 30)
	f.text:SetPoint("TOPLEFT", 28, -216)
	f.text:SetMaxLetters(MAX_TEXT)
	f.text:SetScript("OnEnterPressed", SaveCompose)
	f.text:SetScript("OnTextChanged", function(self)
		local n = #self:GetText()
		f.counter:SetText(n .. " / " .. MAX_TEXT)
		if n >= MAX_TEXT - 10 then f.counter:SetTextColor(1, 0.4, 0.3) else f.counter:SetTextColor(0.5, 0.5, 0.5) end
	end)

	local save = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
	save:SetSize(150, 32); save:SetPoint("BOTTOMRIGHT", -28, 24); save:SetText("Share with Guild")
	save:SetNormalFontObject("GameFontNormal")
	save:SetScript("OnClick", SaveCompose)
	local cancel = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
	cancel:SetSize(100, 32); cancel:SetPoint("RIGHT", save, "LEFT", -8, 0); cancel:SetText("Cancel")
	cancel:SetScript("OnClick", function() f:Hide() end)

	hooksecurefunc("ChatEdit_InsertLink", function(link)
		if f:IsShown() and f.subject:HasFocus() and link then f.subject:Insert(link) end
	end)
	f:SetScript("OnShow", UpdateComposeSubject)
	f:SetScript("OnHide", function(self) self.pending = nil end)
	compose = f
end

function GN.OpenCompose(typeIndex, pending)
	if not compose then BuildCompose() end
	compose:SetFrameStrata("FULLSCREEN_DIALOG")
	if browser and browser:IsShown() then
		PlaceBeside(compose, browser, "right")
	else
		compose:ClearAllPoints()
		compose:SetPoint("CENTER")
	end
	compose.pending = pending
	compose.typeIndex = pending and SELECTED or typeIndex or 1
	compose:Show()
	UpdateComposeSubject()
	compose.text:SetFocus()
end

---------------------------------------------------------------------------
-- Quick-add shortcuts: map / minimap click, unit menu, items
---------------------------------------------------------------------------
-- Map size in yards; some clients lack C_Map.GetMapWorldSize, so fall back to a typical zone size
local function WorldSize(mapID)
	if C_Map.GetMapWorldSize then
		local ok, w, h = pcall(C_Map.GetMapWorldSize, mapID)
		if ok and w and h and w > 0 and h > 0 then return w, h end
	end
	return 4000, 2667
end

-- Minimap diameters in yards per zoom level (outdoor / indoor)
local MM_OUTDOOR = { 450, 395, 326, 264, 198, 128 }
local MM_INDOOR = { 300, 240, 180, 120, 80, 50 }

local function MinimapClickToMap()
	local mapID = C_Map.GetBestMapForUnit("player")
	local pos = mapID and C_Map.GetPlayerMapPosition(mapID, "player")
	if not pos then return end
	local px, py = pos:GetXY()
	local ww, wh = WorldSize(mapID)
	if not px then return end
	local cx, cy = Minimap:GetCenter()
	local scale = Minimap:GetEffectiveScale()
	local mx, my = GetCursorPosition()
	local dx, dy = mx / scale - cx, my / scale - cy
	local radius = Minimap:GetWidth() / 2
	if dx * dx + dy * dy > radius * radius then return end
	local indoors = IsIndoors and IsIndoors()
	local diameter = (indoors and MM_INDOOR or MM_OUTDOOR)[Minimap:GetZoom() + 1]
	if not diameter then return end
	local yards = diameter / (radius * 2)
	if GetCVar("rotateMinimap") == "1" and GetPlayerFacing then
		local f = GetPlayerFacing() or 0
		local c, s = math.cos(f), math.sin(f)
		dx, dy = dx * c + dy * s, -dx * s + dy * c
	end
	local x = px + dx * yards / ww
	local y = py - dy * yards / wh
	if x < 0 or x > 1 or y < 0 or y > 1 then return end
	return mapID, x, y
end

function GN.NoteAtMinimapClick()
	local mapID, x, y = MinimapClickToMap()
	if not mapID then Print("Couldn't work out that minimap spot."); return end
	GN.OpenCompose(nil, { type = "pin", mapID = mapID, x = x, y = y })
end

function GN.NoteAtMapClick()
	local sc = WorldMapFrame.ScrollContainer
	local x, y = sc:GetNormalizedCursorPosition()
	local mapID = WorldMapFrame:GetMapID()
	if mapID and x and y and x >= 0 and x <= 1 and y >= 0 and y <= 1 then
		GN.OpenCompose(nil, { type = "pin", mapID = mapID, x = x, y = y })
	end
end

function GN.NoteForUnit(unit, name)
	local key, uname = UnitKey(unit)
	if not key and name then key, uname = "p:" .. name:lower(), name end
	if not key then Print("Can't note that unit."); return end
	GN.OpenCompose(nil, { type = "unit", key = key, subject = uname })
end

function GN.NoteForItem(link)
	local key, name = ItemKey(link)
	if not key then Print("No item to note."); return end
	GN.OpenCompose(nil, { type = "item", key = key, subject = name })
end

-- Key binding: note the item currently shown in the game tooltip
function GN.NoteHoveredItem()
	local link
	if GameTooltip:IsShown() and GameTooltip.GetItem then _, link = GameTooltip:GetItem() end
	if not link and ItemRefTooltip:IsShown() and ItemRefTooltip.GetItem then _, link = ItemRefTooltip:GetItem() end
	if not link then Print("Hover over an item and press the key again."); return end
	GN.NoteForItem(link)
end

function GN.NoteMouseoverUnit()
	if UnitExists("mouseover") then GN.NoteForUnit("mouseover")
	elseif UnitExists("target") then GN.NoteForUnit("target")
	else Print("No unit under the mouse or targeted.") end
end

BINDING_HEADER_GUILDNOTES = "Guild Notes"
BINDING_NAME_GUILDNOTES_ITEM = "Add note to hovered item"
BINDING_NAME_GUILDNOTES_UNIT = "Add note to mouseover / target"
BINDING_NAME_GUILDNOTES_HERE = "Add note at my location"
BINDING_NAME_GUILDNOTES_TOGGLE = "Toggle Guild Notes window"

-- Modifier-key choices for the click shortcuts (shared with the settings menu)
local MOD_CHOICES = { "CTRL", "ALT", "SHIFT", "CTRL-SHIFT", "CTRL-ALT", "ALT-SHIFT", "OFF" }
local MOD_LABEL = {
	CTRL = "Ctrl + click", ALT = "Alt + click", SHIFT = "Shift + click", ["CTRL-SHIFT"] = "Ctrl + Shift + click",
	["CTRL-ALT"] = "Ctrl + Alt + click", ["ALT-SHIFT"] = "Alt + Shift + click", OFF = "Disabled",
}

local function ModDown(setting)
	local m = Opt(setting)
	if not m or m == "OFF" then return false end
	local wantC, wantA, wantS = m:find("CTRL") ~= nil, m:find("ALT") ~= nil, m:find("SHIFT") ~= nil
	return (IsControlKeyDown() and true or false) == wantC
		and (IsAltKeyDown() and true or false) == wantA
		and (IsShiftKeyDown() and true or false) == wantS
end

local function HookShortcuts()
	-- Modified click on an item in bags, vendors, or the character pane
	if HandleModifiedItemClick then
		hooksecurefunc("HandleModifiedItemClick", function(link)
			if link and ModDown("itemMod") and tostring(link):find("item:") then
				GN.NoteForItem(link)
			end
		end)
	end
	-- Modified click on an item link in chat
	hooksecurefunc("SetItemRef", function(link)
		if link and ModDown("itemMod") and link:match("^item:") then
			local _, itemLink = ItemRefTooltip:GetItem()
			if itemLink then GN.NoteForItem(itemLink) end
		end
	end)
	-- Modified click on the minimap
	Minimap:HookScript("OnMouseUp", function(_, button)
		if button == "LeftButton" and ModDown("minimapMod") then GN.NoteAtMinimapClick() end
	end)
end

local mapClickHooked
local function HookMapClick()
	if mapClickHooked or not (WorldMapFrame and WorldMapFrame.ScrollContainer) then return end
	mapClickHooked = true
	-- Modified click on the world map
	WorldMapFrame.ScrollContainer:HookScript("OnMouseUp", function(_, button)
		if button == "LeftButton" and ModDown("mapMod") and not placing then GN.NoteAtMapClick() end
	end)
end

-- Right-click menu on unit frames / players
local UNIT_MENU_TAGS = {
	"MENU_UNIT_SELF", "MENU_UNIT_PLAYER", "MENU_UNIT_TARGET", "MENU_UNIT_PARTY", "MENU_UNIT_RAID_PLAYER",
	"MENU_UNIT_FRIEND", "MENU_UNIT_ENEMY_PLAYER", "MENU_UNIT_FOCUS", "MENU_UNIT_GUILD", "MENU_UNIT_RAID",
	"MENU_UNIT_BN_FRIEND", "MENU_UNIT_CHAT_ROSTER", "MENU_UNIT_COMMUNITIES_GUILD_MEMBER",
}

local function OnUnitMenu(owner, root, ctx)
	ctx = ctx or {}
	local unit, name = ctx.unit, ctx.name
	if not (unit or name) then return end
	root:CreateDivider()
	local btn = root:CreateButton("|T" .. ICON .. ":14|t Add Guild Note", function()
		if unit and UnitExists(unit) then GN.NoteForUnit(unit, name) else GN.NoteForUnit(nil, name) end
	end)
	return btn
end

local function HookUnitMenu()
	if not (Menu and Menu.ModifyMenu) then
		Print("Unit-frame menu API unavailable; use /gn target <text> or the key binding instead.")
		return
	end
	for _, tag in ipairs(UNIT_MENU_TAGS) do pcall(Menu.ModifyMenu, tag, OnUnitMenu) end
end

---------------------------------------------------------------------------
-- Browser window
---------------------------------------------------------------------------
local FILTERS = { "all", "unit", "item", "pin", "general" }
local FILTER_LABEL = { all = "All", unit = "NPCs & Players", item = "Items", pin = "Map Pins", general = "General" }
local ROW_H, ROWS = 58, 7

local TYPE_ICON = {
	unit = "Interface\\Icons\\INV_Misc_Head_Dragon_01",
	item = "Interface\\Icons\\INV_Misc_Bag_10",
	pin = "Interface\\Icons\\INV_Misc_Map_01",
	general = "Interface\\Icons\\INV_Misc_Book_09",
}
local TYPE_COLOR = {
	unit = "ffff8040", item = "ff40c0ff", pin = "ff40ff80", general = "ffffd100",
}

local function NoteIcon(n)
	if n.type == "item" and n.key then
		local id = tonumber(n.key:match("i:(%d+)"))
		local getIcon = (C_Item and C_Item.GetItemIconByID) or GetItemIcon
		local tex = id and getIcon and getIcon(id)
		if tex then return tex end
	end
	return TYPE_ICON[n.type] or ICON
end

local function RelativeDate(t)
	local d = time() - t
	if d < 60 then return "just now" end
	if d < 3600 then return math.floor(d / 60) .. "m ago" end
	if d < 86400 then return math.floor(d / 3600) .. "h ago" end
	if d < 86400 * 30 then return math.floor(d / 86400) .. "d ago" end
	return date("%b %d, %Y", t)
end

local function BrowserList()
	local out, s = {}, Store()
	if not s then return out end
	local q = browser.search:GetText():lower()
	local flt = FILTERS[browser.filter]
	for _, n in pairs(s.notes) do
		if not n.deleted and (flt == "all" or n.type == flt) then
			local hay = ((n.subject or "") .. " " .. n.text .. " " .. n.author):lower()
			if q == "" or hay:find(q, 1, true) then out[#out + 1] = n end
		end
	end
	table.sort(out, function(a, b) return a.time > b.time end)
	return out
end

local function UpdateBrowser()
	if not (browser and browser:IsShown()) then return end
	local list = BrowserList()
	FauxScrollFrame_Update(browser.scroll, #list, ROWS, ROW_H)
	local offset = FauxScrollFrame_GetOffset(browser.scroll)
	local mine = MyName()
	for i = 1, ROWS do
		local row, n = browser.rows[i], list[i + offset]
		if n then
			local where = n.type == "pin" and ((C_Map.GetMapInfo(n.mapID) or {}).name or "Unknown location") or n.subject
			row.icon:SetTexture(NoteIcon(n))
			row.title:SetText(string.format("|c%s%s|r  %s", TYPE_COLOR[n.type] or "ffffffff", TYPE_LABEL[n.type], where or ""))
			row.body:SetText(n.text)
			row.meta:SetText(string.format("%s%s|r  -  %s", n.author == mine and "|cff40ff80" or "|cffffd100", n.author, RelativeDate(n.time)))
			row.note = n
			row.del:SetShown(CanDelete(n))
			row.bg:SetShown((i + offset) % 2 == 0)
			row:Show()
		else
			row:Hide()
		end
	end
	local filtered = browser.search:GetText() ~= "" or FILTERS[browser.filter] ~= "all"
	browser.empty:SetShown(#list == 0)
	browser.empty:SetText(filtered and "No notes match your search."
		or "No notes yet.\n\nClick the map or an item with your shortcut keys, or use the New Note button.")
	browser.count:SetText(string.format("%d note%s", #list, #list == 1 and "" or "s"))
	for idx, b in ipairs(browser.tabs) do
		if idx == browser.filter then b:LockHighlight() else b:UnlockHighlight() end
	end
end

local function BuildBrowser()
	local f = CreateWindow("GuildNotesBrowser", 600, 600, "Guild Notes")
	f.filter = 1

	f.search = CreateEdit(f, 308, 30)
	f.search:SetPoint("TOPLEFT", 28, -40)
	f.search.hint = f.search:CreateFontString(nil, "OVERLAY", "GameFontDisable")
	f.search.hint:SetPoint("LEFT", 10, 0)
	f.search.hint:SetWidth(288)
	f.search.hint:SetJustifyH("LEFT")
	f.search.hint:SetMaxLines(1)
	f.search.hint:SetText("Search notes, names, authors...")
	f.search:SetScript("OnEnterPressed", f.search.ClearFocus)
	f.search:SetScript("OnTextChanged", function(self)
		self.hint:SetShown(self:GetText() == "")
		UpdateBrowser()
	end)

	local add = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
	add:SetSize(130, 30); add:SetPoint("TOPRIGHT", -28, -40); add:SetText("+ New Note")
	add:SetNormalFontObject("GameFontNormal")
	add:SetScript("OnClick", function() GN.OpenCompose(UnitExists("target") and 1 or 5) end)
	local cfg = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
	cfg:SetSize(90, 30); cfg:SetPoint("RIGHT", add, "LEFT", -6, 0); cfg:SetText("Settings")
	cfg:SetScript("OnClick", function() GN.OpenConfig() end)

	f.tabs = {}
	local prev
	for idx, key in ipairs(FILTERS) do
		local b = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
		b:SetSize(key == "unit" and 130 or 92, 26)
		if prev then b:SetPoint("LEFT", prev, "RIGHT", 4, 0) else b:SetPoint("TOPLEFT", 28, -78) end
		b:SetText(FILTER_LABEL[key])
		b:SetScript("OnClick", function() f.filter = idx; FauxScrollFrame_SetOffset(f.scroll, 0); UpdateBrowser() end)
		f.tabs[idx] = b
		prev = b
	end

	local panel = CreatePanel(f)
	panel:SetPoint("TOPLEFT", 24, -112)
	panel:SetPoint("BOTTOMRIGHT", -24, 52)

	f.scroll = CreateFrame("ScrollFrame", "GuildNotesScroll", panel, "FauxScrollFrameTemplate")
	f.scroll:SetPoint("TOPLEFT", 4, -4)
	f.scroll:SetPoint("BOTTOMRIGHT", -26, 4)
	f.scroll:SetScript("OnVerticalScroll", function(self, offset)
		FauxScrollFrame_OnVerticalScroll(self, offset, ROW_H, UpdateBrowser)
	end)

	f.empty = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightLarge")
	f.empty:SetPoint("CENTER", 0, 0)
	f.empty:SetWidth(380)
	f.empty:SetTextColor(0.7, 0.7, 0.6)

	f.rows = {}
	for i = 1, ROWS do
		local row = CreateFrame("Button", nil, panel)
		row:SetHeight(ROW_H)
		row:SetPoint("TOPLEFT", 6, -6 - (i - 1) * ROW_H)
		row:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -28, -6 - (i - 1) * ROW_H)
		row.bg = row:CreateTexture(nil, "BACKGROUND")
		row.bg:SetAllPoints()
		row.bg:SetColorTexture(1, 1, 1, 0.05)
		row:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
		row.icon = row:CreateTexture(nil, "ARTWORK")
		row.icon:SetSize(40, 40)
		row.icon:SetPoint("LEFT", 8, 0)
		row.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
		local frame = row:CreateTexture(nil, "OVERLAY")
		frame:SetTexture("Interface\\Buttons\\UI-Quickslot2")
		frame:SetSize(64, 64)
		frame:SetPoint("CENTER", row.icon, "CENTER", 0, -1)
		row.title = row:CreateFontString(nil, "OVERLAY", "GameFontNormal")
		row.title:SetPoint("TOPLEFT", row.icon, "TOPRIGHT", 10, 1)
		row.title:SetPoint("TOPRIGHT", row, "TOPRIGHT", -36, -8)
		row.title:SetJustifyH("LEFT"); row.title:SetMaxLines(1)
		row.body = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
		row.body:SetPoint("TOPLEFT", row.title, "BOTTOMLEFT", 0, -3)
		row.body:SetPoint("TOPRIGHT", row.title, "BOTTOMRIGHT", 0, -3)
		row.body:SetJustifyH("LEFT"); row.body:SetMaxLines(1)
		row.meta = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
		row.meta:SetPoint("TOPLEFT", row.body, "BOTTOMLEFT", 0, -3)
		row.meta:SetPoint("TOPRIGHT", row.body, "BOTTOMRIGHT", 0, -3)
		row.meta:SetJustifyH("LEFT"); row.meta:SetMaxLines(1)
		row.meta:SetTextColor(0.6, 0.6, 0.6)

		row.del = CreateFrame("Button", nil, row, "UIPanelCloseButton")
		row.del:SetSize(28, 28); row.del:SetPoint("RIGHT", -4, 0)
		row.del:SetScript("OnClick", function() GN.DeleteNote(row.note.id) end)
		row.del:SetScript("OnEnter", function(self)
			GameTooltip:SetOwner(self, "ANCHOR_LEFT"); GameTooltip:SetText("Delete this note", 1, 0.4, 0.4); GameTooltip:Show()
		end)
		row.del:SetScript("OnLeave", function() GameTooltip:Hide() end)

		row:SetScript("OnEnter", function(self)
			local n = self.note
			if not n then return end
			GameTooltip:SetOwner(self, "ANCHOR_CURSOR_RIGHT")
			GameTooltip:AddLine(TYPE_LABEL[n.type] .. (n.subject and n.subject ~= "" and (": " .. n.subject) or ""), 1, 0.82, 0, true)
			GameTooltip:AddLine(n.text, 1, 1, 1, true)
			GameTooltip:AddLine(n.author .. " - " .. RelativeDate(n.time), 0.7, 0.7, 0.7, true)
			if n.type == "pin" then GameTooltip:AddLine("Click to open this map", 0.4, 1, 0.5) end
			GameTooltip:Show()
		end)
		row:SetScript("OnLeave", function() GameTooltip:Hide() end)
		row:SetScript("OnClick", function(self)
			local n = self.note
			if n and n.type == "pin" and WorldMapFrame then
				ShowUIPanel(WorldMapFrame)
				WorldMapFrame:SetMapID(n.mapID)
			end
		end)
		f.rows[i] = row
	end

	f.count = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	f.count:SetPoint("BOTTOMLEFT", 30, 24)
	local tip = f:CreateFontString(nil, "OVERLAY", "GameFontDisable")
	tip:SetPoint("BOTTOMRIGHT", -30, 24)
	tip:SetText("Right-click a player  |  shortcuts: Settings > Controls")
	f:SetScript("OnShow", UpdateBrowser)
	browser = f
end

function GN.Toggle()
	if not browser then BuildBrowser() end
	if browser:IsShown() then browser:Hide(); return end
	-- keep clear of an already-open settings window
	if config and config:IsShown() then PlaceBeside(browser, config, "left") end
	browser:Show()
end

function GN.RefreshAll()
	indexDirty = true
	RefreshPins()
	UpdateBrowser()
	if GN.UpdateBadges then GN.UpdateBadges() end
end

---------------------------------------------------------------------------
-- Map button
---------------------------------------------------------------------------
local mapHooked
local function HookMap()
	if mapHooked or not (WorldMapFrame and WorldMapFrame.GetCanvas) then return end
	mapHooked = true
	HookMapClick()
	WorldMapFrame:HookScript("OnShow", RefreshPins)
	WorldMapFrame:HookScript("OnHide", StopPlacing)
	-- Re-place pins whenever the shown map or zoom changes
	local driver, elapsed = CreateFrame("Frame", nil, WorldMapFrame), 0
	driver:SetScript("OnUpdate", function(_, dt)
		elapsed = elapsed + dt
		if elapsed < 0.2 then return end
		elapsed = 0
		local canvas = WorldMapFrame:GetCanvas()
		local scale = WorldMapFrame.GetCanvasScale and WorldMapFrame:GetCanvasScale() or canvas:GetScale() or 1
		if WorldMapFrame:GetMapID() ~= pinState.mapID or math.abs(scale - (pinState.scale or 0)) > 0.001
			or canvas:GetWidth() ~= pinState.w then
			RefreshPins()
		end
	end)
	if WorldMapFrame:IsShown() then RefreshPins() end
	if WorldMapFrame.OnMapChanged then hooksecurefunc(WorldMapFrame, "OnMapChanged", RefreshPins) end
	if EventRegistry and EventRegistry.RegisterCallback then
		EventRegistry:RegisterCallback("MapCanvas.MapSet", RefreshPins, GN)
	end
	local b = CreateFrame("Button", nil, WorldMapFrame, "UIPanelButtonTemplate")
	b:SetSize(100, 22)
	b:SetPoint("TOPRIGHT", WorldMapFrame.BorderFrame or WorldMapFrame, "TOPRIGHT", -80, -4)
	b:SetFrameStrata("HIGH")
	b:SetText("Guild Notes")
	b:SetScript("OnClick", function() GN.OpenCompose(4) end)
	b:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
		GameTooltip:SetText("Add a guild note pin to the map")
		GameTooltip:Show()
	end)
	b:SetScript("OnLeave", function() GameTooltip:Hide() end)
end

---------------------------------------------------------------------------
-- Badges: pulsing note icon on nameplates, the target frame and bag items
---------------------------------------------------------------------------
local function MakeBadge(parent, size)
	local b = CreateFrame("Frame", nil, parent)
	b:SetSize(size, size)
	b:SetFrameLevel(parent:GetFrameLevel() + 10)
	b.glow = b:CreateTexture(nil, "BACKGROUND")
	b.glow:SetTexture("Interface\\Buttons\\UI-ActionButton-Border")
	b.glow:SetBlendMode("ADD")
	b.glow:SetVertexColor(1, 0.82, 0.2)
	b.glow:SetSize(size * 1.9, size * 1.9)
	b.glow:SetPoint("CENTER")
	local bg = b:CreateTexture(nil, "BACKGROUND", nil, 1)
	bg:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
	bg:SetSize(size * 0.72, size * 0.72)
	bg:SetPoint("CENTER", 0, 1)
	local icon = b:CreateTexture(nil, "ARTWORK")
	icon:SetTexture(ICON)
	icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
	icon:SetSize(size * 0.6, size * 0.6)
	icon:SetPoint("CENTER", 0, 1)
	local ring = b:CreateTexture(nil, "OVERLAY")
	ring:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
	ring:SetSize(size * 1.7, size * 1.7)
	ring:SetPoint("TOPLEFT")
	local pulse = b.glow:CreateAnimationGroup()
	pulse:SetLooping("BOUNCE")
	local a = pulse:CreateAnimation("Alpha")
	a:SetFromAlpha(0.25); a:SetToAlpha(1); a:SetDuration(0.9)
	b:SetScript("OnShow", function() pulse:Play() end)
	b:SetScript("OnHide", function() pulse:Stop() end)
	pulse:Play()
	return b
end

local function PlateUnit(plate)
	return plate.namePlateUnitToken or (plate.UnitFrame and plate.UnitFrame.unit)
end

local function UpdatePlate(unit)
	local plate = C_NamePlate and C_NamePlate.GetNamePlateForUnit(unit)
	if not plate then return end
	local key = Opt("badges") and not UnitIsUnit(unit, "player") and UnitKey(unit)
	if key and NoteCount("unit", key) > 0 then
		if not plate.gnBadge then plate.gnBadge = MakeBadge(plate, 30) end
		plate.gnBadge:ClearAllPoints()
		plate.gnBadge:SetPoint("BOTTOM", plate, "TOP", 0, 6)
		plate.gnBadge:Show()
	elseif plate.gnBadge then
		plate.gnBadge:Hide()
	end
end

local targetBadge
local function UpdateTargetBadge()
	local key = Opt("badges") and TargetFrame and UnitKey("target")
	if key and NoteCount("unit", key) > 0 then
		if not targetBadge then
			targetBadge = MakeBadge(TargetFrame, 34)
			targetBadge:SetPoint("LEFT", TargetFrame, "RIGHT", -2, 12)
		end
		targetBadge:Show()
	elseif targetBadge then
		targetBadge:Hide()
	end
end

local function SetItemBadge(button, link)
	local id = Opt("badges") and link and tostring(link):match("item:(%d+)")
	if id and NoteCount("item", "i:" .. id) > 0 then
		if not button.gnBadge then
			button.gnBadge = MakeBadge(button, 22)
			button.gnBadge:SetPoint("TOPRIGHT", button, "TOPRIGHT", 6, 6)
		end
		button.gnBadge:Show()
	elseif button.gnBadge then
		button.gnBadge:Hide()
	end
end

local function UpdateBagFrame(frame)
	if not frame:IsShown() then return end
	local buttons = {}
	if frame.EnumerateValidItems then
		for _, b in frame:EnumerateValidItems() do buttons[#buttons + 1] = b end
	else
		local name = frame:GetName()
		for i = 1, frame.size or 0 do
			local b = _G[name .. "Item" .. i]
			if b then buttons[#buttons + 1] = b end
		end
	end
	local getLink = (C_Container and C_Container.GetContainerItemLink) or GetContainerItemLink
	if not getLink then return end
	for _, b in ipairs(buttons) do
		local slot, bag = b:GetID(), frame:GetID()
		if b.GetSlotAndBagID then slot, bag = b:GetSlotAndBagID() end
		SetItemBadge(b, getLink(bag, slot))
	end
end

local bagFrames = {}
local function UpdateAllBags()
	for _, f in ipairs(bagFrames) do pcall(UpdateBagFrame, f) end
end

local function HookBags()
	local list = {}
	for i = 1, 13 do list[#list + 1] = _G["ContainerFrame" .. i] end
	list[#list + 1] = _G.ContainerFrameCombinedBags
	for _, f in ipairs(list) do
		bagFrames[#bagFrames + 1] = f
		-- items fill in just after the frame is shown, so check again a moment later
		f:HookScript("OnShow", function() C_Timer.After(0.1, UpdateAllBags) end)
	end
	if ContainerFrame_Update then
		hooksecurefunc("ContainerFrame_Update", function(f) pcall(UpdateBagFrame, f) end)
	end
end

function GN.UpdateBadges()
	if C_NamePlate and C_NamePlate.GetNamePlates then
		for _, plate in ipairs(C_NamePlate.GetNamePlates()) do
			local unit = PlateUnit(plate)
			if unit then UpdatePlate(unit) end
		end
	end
	UpdateTargetBadge()
	UpdateAllBags()
end

function GN.BadgeEvent(event, arg1)
	if event == "NAME_PLATE_UNIT_ADDED" then UpdatePlate(arg1)
	elseif event == "PLAYER_TARGET_CHANGED" then UpdateTargetBadge()
	elseif event == "BAG_UPDATE_DELAYED" then UpdateAllBags() end
end

---------------------------------------------------------------------------
-- Toast alerts: nearby pins, noted NPCs/players, noted items
---------------------------------------------------------------------------
local toast
local toastQueue, toastCooldown, pinInside = {}, {}, {}

local function Cooldown(key, secs)
	local now = GetTime()
	if toastCooldown[key] and now - toastCooldown[key] < secs then return false end
	toastCooldown[key] = now
	return true
end

local ToastShowNext

local function BuildToast()
	local t = CreateFrame("Button", "GuildNotesToast", UIParent, "BackdropTemplate")
	t:SetSize(360, 90)
	t:SetPoint("TOP", UIParent, "TOP", 0, -160)
	t:SetFrameStrata("FULLSCREEN_DIALOG")
	t:SetBackdrop(PANEL)
	t:SetBackdropColor(0.06, 0.04, 0.01, 0.95)
	t:SetBackdropBorderColor(1, 0.82, 0.2, 1)
	t:RegisterForClicks("LeftButtonUp", "RightButtonUp")

	t.icon = t:CreateTexture(nil, "ARTWORK")
	t.icon:SetSize(44, 44)
	t.icon:SetPoint("LEFT", 14, 0)
	t.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
	local frame = t:CreateTexture(nil, "OVERLAY")
	frame:SetTexture("Interface\\Buttons\\UI-Quickslot2")
	frame:SetSize(70, 70)
	frame:SetPoint("CENTER", t.icon, "CENTER", 0, -1)

	t.title = t:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	t.title:SetPoint("TOPLEFT", t, "TOPLEFT", 70, -10)
	t.title:SetPoint("TOPRIGHT", t, "TOPRIGHT", -12, -10)
	t.title:SetJustifyH("LEFT"); t.title:SetMaxLines(1)
	t.body = t:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	t.body:SetPoint("TOPLEFT", t.title, "BOTTOMLEFT", 0, -3)
	t.body:SetPoint("TOPRIGHT", t.title, "BOTTOMRIGHT", 0, -3)
	t.body:SetJustifyH("LEFT"); t.body:SetMaxLines(2)
	t.meta = t:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	t.meta:SetPoint("BOTTOMLEFT", t, "BOTTOMLEFT", 70, 10)
	t.meta:SetPoint("BOTTOMRIGHT", t, "BOTTOMRIGHT", -12, 10)
	t.meta:SetJustifyH("LEFT"); t.meta:SetMaxLines(1)
	t.meta:SetTextColor(0.6, 0.6, 0.6)

	t:SetScript("OnUpdate", function(self, dt)
		if self:IsMouseOver() and not self.closing then return end -- hovering pauses the timer
		self.elapsed = self.elapsed + dt
		local dur = Opt("toastSeconds")
		local e = self.elapsed
		if e < 0.25 then
			self:SetAlpha(e / 0.25)
		elseif e < dur then
			self:SetAlpha(1)
		elseif e < dur + 0.5 then
			self:SetAlpha(1 - (e - dur) / 0.5)
		else
			self:Hide()
			ToastShowNext()
		end
	end)
	t:SetScript("OnClick", function(self, button)
		if button == "RightButton" then wipe(toastQueue) end
		self.closing = true
		self.elapsed = math.max(self.elapsed, Opt("toastSeconds"))
	end)
	t:Hide()
	toast = t
end

ToastShowNext = function()
	local item = table.remove(toastQueue, 1)
	if not item then return end
	if not toast then BuildToast() end
	local n = item.note
	toast.icon:SetTexture(NoteIcon(n))
	toast.title:SetText(item.heading)
	toast.body:SetText(n.text)
	local extra = item.more > 0 and string.format("  |cffffd100(+%d more)|r", item.more) or ""
	toast.meta:SetText(string.format("Guild note by %s%s", n.author, extra))
	toast.elapsed = 0
	toast.closing = false
	toast:SetAlpha(0)
	toast:Show()
	if Opt("sound") and PlaySound and SOUNDKIT then PlaySound(SOUNDKIT.IG_QUEST_LIST_OPEN) end
end

function GN.Toast(heading, notes, force)
	if (not force and not Opt("toasts")) or #notes == 0 or #toastQueue >= 5 then return end
	toastQueue[#toastQueue + 1] = { heading = heading, note = notes[1], more = #notes - 1 }
	if not (toast and toast:IsShown()) then ToastShowNext() end
end

function GN.TestToast()
	GN.Toast("|cff40ff80Test alert|r", {
		{ type = "general", text = "This is how a guild note alert looks.", author = MyName() or "You", time = time() },
	}, true)
end

local function ScanPins()
	if not (Opt("toasts") and Opt("toastPins")) then return end
	local mapID = C_Map.GetBestMapForUnit("player")
	local pos = mapID and C_Map.GetPlayerMapPosition(mapID, "player")
	local s = Store()
	if not (pos and s) then return end
	local px, py = pos:GetXY()
	if not px or (px == 0 and py == 0) then return end
	local ww, wh = WorldSize(mapID)
	local radius, mine, now = Opt("toastRadius"), MyName(), time()
	local found = {}
	for id, n in pairs(s.notes) do
		if not n.deleted and n.type == "pin" and n.mapID == mapID and n.x and n.y then
			local d = math.sqrt(((n.x - px) * ww) ^ 2 + ((n.y - py) * wh) ^ 2)
			if d <= radius then
				if not pinInside[id] then
					pinInside[id] = true
					-- don't alert for a pin you just dropped yourself
					if not (n.author == mine and now - n.time < 120) then found[#found + 1] = n end
				end
			elseif d > radius * 1.5 then
				pinInside[id] = nil
			end
		end
	end
	if #found > 0 then
		table.sort(found, function(a, b) return a.time > b.time end)
		GN.Toast("|cff40ff80Guild note nearby|r", found)
	end
end

local function CheckUnit(unit)
	if not (Opt("toasts") and Opt("toastNPCs")) or not UnitExists(unit) or UnitIsUnit(unit, "player") then return end
	local key, name = UnitKey(unit)
	-- cooldown first: mouseover/nameplate events fire constantly and NotesFor scans every note
	if not key or not Cooldown("u:" .. key, 900) then return end
	local list = NotesFor("unit", key)
	if #list > 0 then
		GN.Toast(string.format("|cffff8040%s|r has a guild note", name), list)
	end
end

local function CheckItemLink(link)
	if not (Opt("toasts") and Opt("toastItems")) then return end
	local key, name = ItemKey(link)
	if not key or not Cooldown("i:" .. key, 30) then return end
	local list = NotesFor("item", key)
	if #list > 0 then
		GN.Toast(string.format("|cff40c0ff%s|r has a guild note", name), list)
	end
end

function GN.ToastEvent(event, arg1)
	if event == "NAME_PLATE_UNIT_ADDED" then CheckUnit(arg1)
	elseif event == "PLAYER_TARGET_CHANGED" then CheckUnit("target")
	elseif event == "UPDATE_MOUSEOVER_UNIT" then CheckUnit("mouseover")
	elseif event == "LOOT_OPENED" then
		for i = 1, GetNumLootItems() do
			local link = GetLootSlotLink(i)
			if link then CheckItemLink(link) end
		end
	elseif event == "CHAT_MSG_LOOT" and arg1 then
		for link in tostring(arg1):gmatch("|Hitem:.-|h%[.-%]|h") do CheckItemLink(link) end
	end
end

local toastTicker
function GN.StartToasts()
	if not toastTicker then toastTicker = C_Timer.NewTicker(2, ScanPins) end
end

---------------------------------------------------------------------------
-- Configuration menu
---------------------------------------------------------------------------

local function Checkbox(parent, label, tip, key, y, onChange)
	local cb = CreateFrame("CheckButton", nil, parent, "UICheckButtonTemplate")
	cb:SetPoint("TOPLEFT", 18, y)
	cb:SetSize(26, 26)
	local fs = cb:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	fs:SetPoint("LEFT", cb, "RIGHT", 4, 6)
	fs:SetWidth(330); fs:SetJustifyH("LEFT"); fs:SetMaxLines(1)
	fs:SetText(label)
	local sub = cb:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	sub:SetPoint("TOPLEFT", fs, "BOTTOMLEFT", 0, -2)
	sub:SetWidth(330); sub:SetJustifyH("LEFT"); sub:SetMaxLines(1)
	sub:SetTextColor(0.75, 0.75, 0.65)
	sub:SetText(tip)
	cb:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:SetText(label, 1, 0.82, 0)
		GameTooltip:AddLine(tip, 1, 1, 1, true)
		GameTooltip:Show()
	end)
	cb:SetScript("OnLeave", function() GameTooltip:Hide() end)
	cb:SetScript("OnClick", function(self)
		local on = self:GetChecked() and true or false
		SetOpt(key, on)
		if PlaySound and SOUNDKIT then PlaySound(on and SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON or SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_OFF) end
		if onChange then onChange(on) end
	end)
	cb.key = key
	return cb
end

local function Header(parent, text, y)
	local fs = parent:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	fs:SetPoint("TOPLEFT", 20, y)
	fs:SetText(text)
	local line = parent:CreateTexture(nil, "ARTWORK")
	line:SetColorTexture(1, 0.82, 0, 0.35)
	line:SetHeight(1)
	line:SetPoint("TOPLEFT", parent, "TOPLEFT", 20, y - 18)
	line:SetPoint("TOPRIGHT", parent, "TOPRIGHT", -20, y - 18)
end

local BIND_ACTIONS = {
	{ "GUILDNOTES_ITEM", "Note hovered item" },
	{ "GUILDNOTES_UNIT", "Note mouseover / target" },
	{ "GUILDNOTES_HERE", "Note at my location" },
	{ "GUILDNOTES_TOGGLE", "Open notes window" },
}
local MODIFIER_KEYS = {
	LSHIFT = true, RSHIFT = true, LCTRL = true, RCTRL = true, LALT = true, RALT = true, LMETA = true, RMETA = true,
}
local MOUSE_KEYS = { MiddleButton = "BUTTON3", Button4 = "BUTTON4", Button5 = "BUTTON5" }

local function BindingText(action)
	local k = GetBindingKey(action)
	if not k then return "|cff888888Not bound|r" end
	local ok, text = pcall(GetBindingText, k)
	return ok and text or k
end

local function SaveBinds()
	SaveBindings(GetCurrentBindingSet and GetCurrentBindingSet() or 1)
end

local function ApplyBinding(action, key)
	local old = GetBindingAction(key)
	if old and old ~= "" and old ~= action then
		Print(string.format("%s was unbound from %s.", key, _G["BINDING_NAME_" .. old] or old))
	end
	for _, k in ipairs({ GetBindingKey(action) }) do SetBinding(k) end
	SetBinding(key, action)
	SaveBinds()
end

local function ClearBinding(action)
	for _, k in ipairs({ GetBindingKey(action) }) do SetBinding(k) end
	SaveBinds()
end

-- A button that records the next key press (or middle/extra mouse button) as a binding
local function BindButton(parent, action, y)
	local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
	b:SetSize(170, 26)
	b:SetPoint("TOPLEFT", 200, y)
	b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	b.action = action
	b.listening = false

	local function Stop()
		b.listening = false
		b:EnableKeyboard(false)
		b:SetText(BindingText(action))
	end
	b.Refresh = Stop

	local function Capture(key)
		if InCombatLockdown() then Print("Can't change key bindings in combat."); Stop(); return end
		local prefix = (IsAltKeyDown() and "ALT-" or "") .. (IsControlKeyDown() and "CTRL-" or "") .. (IsShiftKeyDown() and "SHIFT-" or "")
		ApplyBinding(action, prefix .. key)
		Stop()
	end

	b:SetScript("OnClick", function(self, button)
		if self.listening then
			Stop()
		elseif button == "RightButton" then
			if InCombatLockdown() then Print("Can't change key bindings in combat."); return end
			ClearBinding(action); Stop()
		else
			self.listening = true
			self:SetText("|cffffd100Press a key...|r")
			self:EnableKeyboard(true)
			if self.SetPropagateKeyboardInput then self:SetPropagateKeyboardInput(false) end
		end
	end)
	b:SetScript("OnKeyDown", function(self, key)
		if not self.listening or MODIFIER_KEYS[key] then return end
		if key == "ESCAPE" then Stop() else Capture(key) end
	end)
	b:SetScript("OnMouseDown", function(self, button)
		if self.listening and MOUSE_KEYS[button] then Capture(MOUSE_KEYS[button]) end
	end)
	b:SetScript("OnHide", Stop)
	b:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:SetText("Click, then press a key", 1, 0.82, 0)
		GameTooltip:AddLine("Right-click to clear. Esc cancels.", 0.8, 0.8, 0.8)
		GameTooltip:Show()
	end)
	b:SetScript("OnLeave", function() GameTooltip:Hide() end)
	return b
end

local function ModDropdown(parent, label, setting, y)
	local l = parent:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	l:SetPoint("TOPLEFT", 20, y - 6)
	l:SetText(label)
	local dd = CreateFrame("Frame", "GuildNotesMod" .. setting, parent, "UIDropDownMenuTemplate")
	dd:SetPoint("TOPLEFT", 184, y + 2)
	UIDropDownMenu_SetWidth(dd, 150)
	UIDropDownMenu_Initialize(dd, function()
		for _, m in ipairs(MOD_CHOICES) do
			local info = UIDropDownMenu_CreateInfo()
			info.text = MOD_LABEL[m]
			info.checked = Opt(setting) == m
			info.func = function()
				SetOpt(setting, m)
				UIDropDownMenu_SetText(dd, MOD_LABEL[m])
				CloseDropDownMenus()
			end
			UIDropDownMenu_AddButton(info)
		end
	end)
	dd.Refresh = function() UIDropDownMenu_SetText(dd, MOD_LABEL[Opt(setting)] or MOD_LABEL.OFF) end
	return dd
end

local function Slider(parent, name, y, minV, maxV, step, width, text, key, onChange)
	local sl = CreateFrame("Slider", name, parent, "OptionsSliderTemplate")
	sl:SetPoint("TOPLEFT", 28, y)
	sl:SetWidth(width)
	sl:SetMinMaxValues(minV, maxV); sl:SetValueStep(step)
	if sl.SetObeyStepOnDrag then sl:SetObeyStepOnDrag(true) end
	_G[name .. "Low"]:SetText(minV)
	_G[name .. "High"]:SetText(maxV)
	sl:SetScript("OnValueChanged", function(self, v)
		v = math.floor(v / step + 0.5) * step
		_G[name .. "Text"]:SetText(text .. v)
		if self.ready then SetOpt(key, v); if onChange then onChange(v) end end
	end)
	sl.Refresh = function(self)
		self.ready = false
		self:SetValue(Opt(key))
		self.ready = true
	end
	return sl
end

local function BuildConfig()
	local f = CreateWindow("GuildNotesConfig", 440, 600, "Guild Notes Settings")
	f:SetClampedToScreen(true)

	local crest = f:CreateTexture(nil, "ARTWORK")
	crest:SetTexture(ICON)
	crest:SetSize(40, 40)
	crest:SetPoint("TOPLEFT", 24, -26)
	local crestBorder = f:CreateTexture(nil, "OVERLAY")
	crestBorder:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
	crestBorder:SetSize(76, 76)
	crestBorder:SetPoint("TOPLEFT", crest, "TOPLEFT", -8, 8)

	local guildName = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
	guildName:SetPoint("LEFT", crest, "RIGHT", 14, 6)
	guildName:SetWidth(320); guildName:SetJustifyH("LEFT"); guildName:SetMaxLines(1)
	local sub = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	sub:SetPoint("TOPLEFT", guildName, "BOTTOMLEFT", 0, -3)
	sub:SetWidth(320); sub:SetJustifyH("LEFT"); sub:SetMaxLines(1)
	f.guildName, f.sub = guildName, sub

	local panel = CreatePanel(f)
	panel:SetPoint("TOPLEFT", 18, -112)
	panel:SetPoint("BOTTOMRIGHT", -18, 56)

	-- two pages: General and Controls
	local pages, tabs = {}, {}
	local function ShowPage(i)
		for idx, pg in ipairs(pages) do pg:SetShown(idx == i) end
		for idx, t in ipairs(tabs) do if idx == i then t:LockHighlight() else t:UnlockHighlight() end end
	end
	for idx, label in ipairs({ "General", "Controls", "Alerts" }) do
		local t = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
		t:SetSize(120, 26)
		t:SetPoint("TOPLEFT", 22 + (idx - 1) * 124, -82)
		t:SetText(label)
		t:SetScript("OnClick", function() ShowPage(idx) end)
		tabs[idx] = t
		local pg = CreateFrame("Frame", nil, panel)
		pg:SetAllPoints()
		pages[idx] = pg
	end
	local general, controls, alerts = pages[1], pages[2], pages[3]

	f.boxes = {}
	local function add(cb) f.boxes[#f.boxes + 1] = cb; return cb end

	Header(alerts, "Pop-up toasts", -10)
	add(Checkbox(alerts, "Enable toasts", "Show a small pop-up when a guild note is relevant.", "toasts", -30))
	add(Checkbox(alerts, "Nearby map notes", "When you walk close to a pinned note.", "toastPins", -68))
	add(Checkbox(alerts, "Noted NPCs and players", "When one comes into nameplate range, or you target / mouse over it.", "toastNPCs", -106))
	add(Checkbox(alerts, "Noted items", "When one drops in a loot window or is looted by your group.", "toastItems", -144))
	add(Checkbox(alerts, "Note badges", "Glowing icon on nameplates, your target frame and bag items that have notes.", "badges", -182,
		function() GN.UpdateBadges() end))
	local radiusSlider = Slider(alerts, "GuildNotesRadiusSlider", -250, 10, 100, 5, 280, "Trigger distance (yards): ", "toastRadius")
	local secsSlider = Slider(alerts, "GuildNotesSecondsSlider", -298, 3, 15, 1, 280, "Show for (seconds): ", "toastSeconds")
	local testBtn = CreateFrame("Button", nil, alerts, "UIPanelButtonTemplate")
	testBtn:SetSize(140, 26); testBtn:SetPoint("TOPLEFT", 20, -340); testBtn:SetText("Preview toast")
	testBtn:SetScript("OnClick", function() GN.TestToast() end)

	Header(general, "Display", -10)
	add(Checkbox(general, "Login message", "Greet me with a summary when I log in.", "loginMessage", -30))
	add(Checkbox(general, "Minimap button", "Show the Guild Notes icon on the minimap.", "minimapButton", -68,
		function() GN.UpdateMinimapButton() end))
	add(Checkbox(general, "Map pins", "Show guild note pins on the world map.", "mapPins", -106, Refresh))
	add(Checkbox(general, "Tooltip notes", "Append notes to NPC, player and item tooltips.", "tooltips", -144))

	Header(general, "Notifications", -186)
	add(Checkbox(general, "Announce new notes", "Print a chat line when a guildmate adds a note.", "notify", -206))
	add(Checkbox(general, "Play sound", "Chime when a new note arrives.", "sound", -244))

	Header(general, "Sizes", -286)
	local tipSlider = Slider(general, "GuildNotesTooltipSlider", -326, 1, 10, 1, 260, "Notes shown per tooltip: ", "tooltipLines")

	-- live preview of the map marker next to its size slider
	local pinSlider = Slider(general, "GuildNotesPinSlider", -372, 20, 64, 2, 260, "Map marker size: ", "pinSize",
		function(v) f.SetPreview(v); Refresh() end)
	local pv = CreateFrame("Frame", nil, general)
	pv:SetSize(70, 70)
	pv:SetPoint("TOPRIGHT", -22, -312)
	local pvBg = pv:CreateTexture(nil, "BACKGROUND")
	pvBg:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
	local pvIcon = pv:CreateTexture(nil, "ARTWORK")
	pvIcon:SetTexture(ICON)
	pvIcon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
	local pvRing = pv:CreateTexture(nil, "OVERLAY")
	pvRing:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
	pvBg:SetPoint("CENTER", 0, 1); pvIcon:SetPoint("CENTER", 0, 1)
	function f.SetPreview(v)
		local s = v * 0.7
		pvBg:SetSize(s * 0.72, s * 0.72)
		pvIcon:SetSize(s * 0.6, s * 0.6)
		pvRing:SetSize(s * 1.7, s * 1.7)
		pvRing:ClearAllPoints()
		pvRing:SetPoint("TOPLEFT", pv, "CENTER", -s * 0.5, s * 0.5)
	end

	-- Controls page
	Header(controls, "Click shortcuts", -10)
	local mods = {
		ModDropdown(controls, "Map: add pin", "mapMod", -34),
		ModDropdown(controls, "Minimap: add pin", "minimapMod", -74),
		ModDropdown(controls, "Item: add note", "itemMod", -114),
	}
	local hintA = controls:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	hintA:SetPoint("TOPLEFT", 20, -152)
	hintA:SetTextColor(0.75, 0.75, 0.65)
	hintA:SetText("Left-click while holding the chosen modifier keys.")

	Header(controls, "Key bindings", -184)
	local binds = {}
	for i, a in ipairs(BIND_ACTIONS) do
		local y = -210 - (i - 1) * 38
		local l = controls:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
		l:SetPoint("TOPLEFT", 20, y - 6)
		l:SetText(a[2])
		binds[i] = BindButton(controls, a[1], y)
	end
	local hintB = controls:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	hintB:SetPoint("TOPLEFT", 20, -366)
	hintB:SetWidth(360); hintB:SetJustifyH("LEFT")
	hintB:SetTextColor(0.75, 0.75, 0.65)
	hintB:SetText("Click a button, then press a key (or middle / side mouse button). Right-click a button to clear it. Esc cancels.")

	local function Button(text, w, point, x, fn)
		local b = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
		b:SetSize(w, 24); b:SetPoint(point, x, 20); b:SetText(text)
		b:SetScript("OnClick", fn)
		return b
	end
	Button("Open Notes", 110, "BOTTOMLEFT", 24, function() if not (browser and browser:IsShown()) then GN.Toggle() end end)
	Button("Reset", 80, "BOTTOM", 0, function()
		if GuildNotesDB then GuildNotesDB.settings = nil end
		GN.UpdateMinimapButton(); Refresh(); f:Hide(); GN.OpenConfig()
	end)
	Button("Close", 90, "BOTTOMRIGHT", -24, function() f:Hide() end)

	f:SetScript("OnShow", function(self)
		for _, cb in ipairs(self.boxes) do cb:SetChecked(Opt(cb.key)) end
		tipSlider:Refresh()
		pinSlider:Refresh()
		radiusSlider:Refresh()
		secsSlider:Refresh()
		self.SetPreview(Opt("pinSize"))
		for _, dd in ipairs(mods) do dd.Refresh() end
		for _, b in ipairs(binds) do b.Refresh() end
		self.guildName:SetText((GetGuildInfo and GetGuildInfo("player")) or "No guild")
		self.sub:SetText(string.format("v%s  -  %d shared notes", VERSION, CountNotes()))
	end)
	ShowPage(1)
	f:Hide()
	config = f
end

function GN.OpenConfig()
	if not config then BuildConfig() end
	if config:IsShown() then config:Hide(); return end
	-- sit beside the notes window instead of on top of it
	if browser and browser:IsShown() then
		PlaceBeside(config, browser, "right")
	else
		config:ClearAllPoints()
		config:SetPoint("CENTER")
	end
	config:Show()
end

---------------------------------------------------------------------------
-- Minimap button
---------------------------------------------------------------------------
local mmb

local function PositionMinimapButton()
	local a = math.rad(Opt("minimapAngle"))
	local shape = GetMinimapShape and GetMinimapShape() or "ROUND"
	local r = (Minimap:GetWidth() / 2) + 5
	local x, y = math.cos(a), math.sin(a)
	if shape == "SQUARE" then
		x = math.max(-1, math.min(1, x * 1.414)) * (r - 3)
		y = math.max(-1, math.min(1, y * 1.414)) * (r - 3)
	else
		x, y = x * r, y * r
	end
	mmb:ClearAllPoints()
	mmb:SetPoint("CENTER", Minimap, "CENTER", x, y)
end

local function BuildMinimapButton()
	local b = CreateFrame("Button", "GuildNotesMinimapButton", Minimap)
	b:SetSize(32, 32)
	b:SetFrameStrata("MEDIUM")
	b:SetFrameLevel(8)
	b:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
	local bg = b:CreateTexture(nil, "BACKGROUND")
	bg:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
	bg:SetSize(22, 22); bg:SetPoint("CENTER", 0, 1)
	b.icon = b:CreateTexture(nil, "ARTWORK")
	b.icon:SetTexture(ICON)
	b.icon:SetSize(18, 18); b.icon:SetPoint("CENTER", 0, 1)
	b.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
	local border = b:CreateTexture(nil, "OVERLAY")
	border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
	border:SetSize(54, 54); border:SetPoint("TOPLEFT")

	b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	b:RegisterForDrag("LeftButton")
	b:SetScript("OnClick", function(_, button)
		if button == "RightButton" then GN.OpenConfig()
		elseif IsShiftKeyDown() then GN.OpenCompose(UnitExists("target") and 1 or 5)
		else GN.Toggle() end
	end)
	b:SetScript("OnDragStart", function(self)
		self.icon:SetVertexColor(0.7, 0.7, 0.7)
		self:SetScript("OnUpdate", function()
			local mx, my = Minimap:GetCenter()
			local scale = Minimap:GetEffectiveScale()
			local cx, cy = GetCursorPosition()
			SetOpt("minimapAngle", math.deg(math.atan2(cy / scale - my, cx / scale - mx)) % 360)
			PositionMinimapButton()
		end)
	end)
	b:SetScript("OnDragStop", function(self)
		self:SetScript("OnUpdate", nil)
		self.icon:SetVertexColor(1, 1, 1)
	end)
	b:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_LEFT")
		GameTooltip:AddLine("Guild Notes", 1, 0.82, 0)
		local count = CountNotes()
		GameTooltip:AddLine(count .. " shared notes", 0.8, 0.8, 0.8)
		GameTooltip:AddLine(" ")
		GameTooltip:AddLine("|cffffffffLeft-click|r browse notes", 0.6, 0.6, 0.6)
		GameTooltip:AddLine("|cffffffffShift-click|r new note", 0.6, 0.6, 0.6)
		GameTooltip:AddLine("|cffffffffRight-click|r settings", 0.6, 0.6, 0.6)
		GameTooltip:AddLine("|cffffffffDrag|r move icon", 0.6, 0.6, 0.6)
		GameTooltip:Show()
	end)
	b:SetScript("OnLeave", function() GameTooltip:Hide() end)
	mmb = b
end

function GN.UpdateMinimapButton()
	if not mmb then BuildMinimapButton() end
	PositionMinimapButton()
	mmb:SetShown(Opt("minimapButton"))
end

local function LoginMessage()
	if not Opt("loginMessage") then return end
	local s = Store()
	if not s then
		if IsInGuild() then
			Print("Guild identity is unavailable. Notes and sharing are disabled until it loads.")
		else
			Print(string.format("v%s loaded. Join a guild to share notes. Type |cffffd100/gn|r to open.", VERSION))
		end
		return
	end
	local count = CountNotes()
	Print(string.format("v%s loaded for |cffffd100<%s>|r - %d shared notes. |cffffd100/gn|r to browse, |cffffd100/gn config|r for settings.",
		VERSION, GetGuildInfo("player") or "", count))
end

---------------------------------------------------------------------------
-- Events & slash commands
---------------------------------------------------------------------------
local ev = CreateFrame("Frame")
ev:RegisterEvent("ADDON_LOADED")
ev:RegisterEvent("PLAYER_ENTERING_WORLD")
ev:RegisterEvent("PLAYER_GUILD_UPDATE")
ev:RegisterEvent("GUILD_ROSTER_UPDATE")
ev:RegisterEvent("CHAT_MSG_ADDON")
for _, e in ipairs({ "NAME_PLATE_UNIT_ADDED", "PLAYER_TARGET_CHANGED", "UPDATE_MOUSEOVER_UNIT", "LOOT_OPENED", "CHAT_MSG_LOOT", "BAG_UPDATE_DELAYED" }) do
	ev:RegisterEvent(e)
end
local synced, greeted = false, false

OnGuildChanged = function(previous)
	synced = false
	indexDirty = true
	wipe(rateWindow); wipe(lastRequest)
	wipe(toastQueue); wipe(toastCooldown); wipe(pinInside)
	if toast then toast:Hide() end
	if previous then
		StopPlacing()
		if compose then
			compose:Hide()
			compose.text:SetText("")
		end
	end
end

local function RequestSync()
	local s = Store()
	if synced or not s or not IsInGuild() then return end
	synced = true
	-- officer checks on incoming deletions read the guild roster
	local requestRoster = (C_GuildInfo and C_GuildInfo.GuildRoster) or GuildRoster
	if requestRoster then requestRoster() end
	Queue("V" .. SEP .. VERSION)
	Queue("R" .. SEP .. (s.lastSeen or 0))
end

ev:SetScript("OnEvent", function(_, event, a1, a2, a3, a4)
	if event == "ADDON_LOADED" and a1 == ADDON then
		GuildNotesDB = GuildNotesDB or {}
		if registerPrefix then registerPrefix(PREFIX) end
		HookTooltips()
		HookShortcuts()
		HookUnitMenu()
		HookBags()
		if WorldMapFrame then HookMap() end
	elseif event == "ADDON_LOADED" and a1 == "Blizzard_WorldMap" then
		HookMap()
	elseif event == "CHAT_MSG_ADDON" then
		if a1 == PREFIX and a3 == "GUILD" then OnMessage(a2, a4) end
	elseif event == "BAG_UPDATE_DELAYED" then
		GN.BadgeEvent(event)
	elseif event == "NAME_PLATE_UNIT_ADDED" or event == "PLAYER_TARGET_CHANGED" or event == "UPDATE_MOUSEOVER_UNIT"
		or event == "LOOT_OPENED" or event == "CHAT_MSG_LOOT" then
		GN.BadgeEvent(event, a1)
		GN.ToastEvent(event, a1)
	elseif event == "PLAYER_GUILD_UPDATE" then
		Store()
		Refresh()
		C_Timer.After(3, RequestSync)
	elseif event == "GUILD_ROSTER_UPDATE" then
		if not synced then RequestSync() end
	elseif event == "PLAYER_ENTERING_WORLD" then
		GN.StartToasts()
		GN.UpdateMinimapButton()
		if not greeted then
			greeted = true
			C_Timer.After(5, function() LoginMessage(); GN.UpdateBadges() end)
		end
		C_Timer.After(8, RequestSync)
	end
end)

SLASH_GUILDNOTES1 = "/gn"
SLASH_GUILDNOTES2 = "/guildnotes"
SlashCmdList.GUILDNOTES = function(msg)
	msg = msg or ""
	local cmd, rest = msg:match("^(%S*)%s*(.-)$")
	cmd = cmd:lower()
	if cmd == "" or cmd == "list" then
		GN.Toggle()
	elseif cmd == "config" or cmd == "options" or cmd == "settings" then
		GN.OpenConfig()
	elseif cmd == "minimap" then
		SetOpt("minimapButton", not Opt("minimapButton"))
		GN.UpdateMinimapButton()
	elseif cmd == "new" then
		GN.OpenCompose(1)
	elseif cmd == "target" then
		local key, name = UnitKey("target")
		if not key then Print("Select a target first.") else GN.AddNote({ type = "unit", key = key, subject = name, text = rest }) end
	elseif cmd == "here" then
		local mapID, x, y = PlayerPosition()
		if not mapID then Print("Could not determine your location.") else GN.AddNote({ type = "pin", mapID = mapID, x = x, y = y, text = rest }) end
	elseif cmd == "item" then
		local link, text = rest:match("^(|c.-|r)%s*(.*)$")
		local key, name = ItemKey(link)
		if not key then Print("Usage: /gn item [item link] note text") else GN.AddNote({ type = "item", key = key, subject = name, text = text }) end
	elseif cmd == "toast" then
		GN.TestToast()
	elseif cmd == "say" then
		GN.AddNote({ type = "general", key = "g", subject = "General", text = rest })
	else
		Print("/gn - open notes | /gn config - settings | /gn minimap - toggle icon | /gn new - compose | /gn toast - preview alert | /gn target <text> | /gn here <text> | /gn item [link] <text> | /gn say <text>")
	end
end
