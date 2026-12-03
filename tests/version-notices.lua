local frames, messages = {}, {}
function CreateFrame()
	local frame = { scripts = {} }
	function frame:SetScript(name, fn) self.scripts[name] = fn end
	function frame:RegisterEvent() end
	frames[#frames + 1] = frame
	return frame
end
function wipe(t) for k in pairs(t) do t[k] = nil end end
function IsInGuild() return true end
C_Club = { GetGuildClubId = function() return 100 end }
function UnitName() return "Tester" end
function Ambiguate(name) return name end
function GetTime() return 100 end
function print(message) messages[#messages + 1] = message end
function strsplit(sep, text)
	local result = {}
	while true do
		local start, finish = text:find(sep, 1, true)
		if not start then result[#result + 1] = text; break end
		result[#result + 1] = text:sub(1, start - 1)
		text = text:sub(finish + 1)
	end
	return unpack(result)
end
SlashCmdList = {}

dofile("GuildNotes.lua")
local ev = frames[2]
local function announce(version)
	ev.scripts.OnEvent(ev, "CHAT_MSG_ADDON", "GNOTES2", "100\tV\t" .. version, "GUILD", "Other")
end
announce("1.2.2")
announce("1.3.0-alpha")
announce("1.3.0-beta")
announce("not-a-version")
assert(#messages == 0, "an older, equal or invalid version triggered an update notice")
announce(TEST_NEW_VERSION or "1.3.0-beta.2")
assert(#messages == 1 and messages[1]:find("newer version", 1, true), "newer version did not trigger a notice")
return "Version notice tests passed"
