local frames, sent, timers, messages = {}, {}, {}, {}
local club, inGuild = 100, true
GuildNotesDB = { guilds = { SameName = { notes = { legacy = { id = "legacy" } } } } }
function wipe(t) for k in pairs(t) do t[k] = nil end end
function IsInGuild() return inGuild end
C_Club = { GetGuildClubId = function() return club end }
function UnitName() return "Tester" end
function GetGuildInfo() return "SameName", "Officer", 1 end
function GetTime() return 100 end
function time() return 1000 end
function Ambiguate(name) return name end
function print(message) messages[#messages + 1] = message end
function strsplit(sep, text)
	local result = {}
	while true do
		local start, finish = string.find(text, sep, 1, true)
		if not start then result[#result + 1] = text; break end
		result[#result + 1] = string.sub(text, 1, start - 1)
		text = string.sub(text, finish + 1)
	end
	return unpack(result)
end
function CreateFrame()
	local frame = { scripts = {} }
	function frame:SetScript(name, fn) self.scripts[name] = fn end
	function frame:RegisterEvent() end
	frames[#frames + 1] = frame
	return frame
end
C_ChatInfo = {
	SendAddonMessage = function(prefix, message, channel)
		sent[#sent + 1] = { prefix = prefix, message = message, channel = channel }
	end,
}
C_Timer = { After = function(_, fn) timers[#timers + 1] = fn end }
SlashCmdList = {}

dofile("GuildNotes.lua")

local sender, events = frames[1], frames[2]
local function event(name, ...) events.scripts.OnEvent(events, name, ...) end
local function flush() sender.scripts.OnUpdate(sender, 1) end
local function runTimers()
	local pending = timers
	timers = {}
	for _, fn in ipairs(pending) do fn() end
end
local function hasNote(store, text)
	for _, n in pairs(store.notes) do if n.text == text then return true end end
	return false
end

assert(GuildNotes.AddNote({ type = "general", key = "g", text = "guild A" }))
assert(hasNote(GuildNotesDB.guildsByClubID["100"], "guild A"))
assert(not GuildNotesDB.guildsByClubID["100"].notes.legacy)
flush()
assert(sent[1].prefix == "GNOTES2" and sent[1].message:match("^100\t"))

local aMessage = sent[1].message
assert(GuildNotes.AddNote({ type = "general", key = "g", text = "queued A" }))
club = 200
event("PLAYER_GUILD_UPDATE", "player")
flush()
assert(#sent == 1, "old queued message crossed guilds")
event("CHAT_MSG_ADDON", "GNOTES2", aMessage, "GUILD", "Other")
assert(not hasNote(GuildNotesDB.guildsByClubID["200"], "guild A"))
event("CHAT_MSG_ADDON", "GNOTES", aMessage, "GUILD", "Other")
assert(not hasNote(GuildNotesDB.guildsByClubID["200"], "guild A"))
event("CHAT_MSG_ADDON", "GNOTES2", "200\tN\tpeer\tgeneral\tg\t0\t0\t0\t1000\tOther\tGeneral\tfrom B", "GUILD", "Other")
assert(hasNote(GuildNotesDB.guildsByClubID["200"], "from B"))
assert(not hasNote(GuildNotesDB.guildsByClubID["100"], "from B"))
assert(GuildNotes.AddNote({ type = "general", key = "g", text = "guild B" }))
flush()
assert(sent[2].message:match("^200\t"))
assert(not hasNote(GuildNotesDB.guildsByClubID["100"], "guild B"))

event("CHAT_MSG_ADDON", "GNOTES2", "200\tR\t0", "GUILD", "Other")
club = 100
event("PLAYER_GUILD_UPDATE", "player")
club = 200
event("PLAYER_GUILD_UPDATE", "player")
runTimers()
for i = 1, 10 do flush() end
for i = 3, #sent do
	assert(not sent[i].message:find("guild B", 1, true), "stale delayed sync sent")
end

club = nil
event("PLAYER_GUILD_UPDATE", "player")
assert(not GuildNotes.AddNote({ type = "general", key = "g", text = "no identity" }))
event("CHAT_MSG_ADDON", "GNOTES2", aMessage, "GUILD", "Other")
for i = 1, 10 do flush() end
for _, item in ipairs(sent) do assert(not item.message:find("no identity", 1, true)) end
assert(messages[#messages]:find("identity is unavailable", 1, true))
return "Guild isolation tests passed"
