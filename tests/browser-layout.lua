local objects = {}
local methods = {}
local function newObject(name)
	local object = { name = name, points = {}, scripts = {}, shown = false }
	setmetatable(object, { __index = function(_, key) return methods[key] or function() end end })
	objects[#objects + 1] = object
	if name then _G[name] = object end
	return object
end
function methods:SetSize(w, h) self.width, self.height = w, h end
function methods:SetHeight(h) self.height = h end
function methods:SetWidth(w) self.width = w end
function methods:SetMaxLines(n) self.maxLines = n end
function methods:SetPoint(point, ...) self.points[point] = { ... } end
function methods:SetScript(name, fn) self.scripts[name] = fn end
function methods:SetText(text) self.text = text end
function methods:CreateTexture() return newObject() end
function methods:CreateFontString() return newObject() end
function methods:IsShown() return self.shown end
function methods:Show() self.shown = true end
function CreateFrame(_, name) return newObject(name) end
function IsInGuild() return false end
function UnitExists() return false end
function time() return 1000 end
function wipe(t) for k in pairs(t) do t[k] = nil end end
tinsert = table.insert
UISpecialFrames = {}
UIParent = newObject()
GameTooltip = newObject()
SlashCmdList = {}

dofile("GuildNotes.lua")
GuildNotes.Toggle()

local browser = GuildNotesBrowser
local add, settings
for _, object in ipairs(objects) do
	if object.text == "+ New Note" then add = object end
	if object.text == "Settings" then settings = object end
end
assert(browser and add and settings)
local searchLeft = browser.search.points.TOPLEFT[1]
local addRight = browser.width + add.points.TOPRIGHT[1]
local settingsLeft = addRight - add.width + settings.points.RIGHT[3] - settings.width
assert(searchLeft + browser.search.width < settingsLeft, "search overlaps settings")
assert(browser.search.hint.width <= browser.search.width - 20, "search hint overflows")

for _, row in ipairs(browser.rows) do
	assert(row.points.TOPRIGHT, "row is not anchored across the top")
	assert(row.title.maxLines == 1 and row.body.maxLines == 1 and row.meta.maxLines == 1)
	assert(row.title.points.TOPRIGHT and row.body.points.TOPRIGHT and row.meta.points.TOPRIGHT)
end
local row = browser.rows[1]
row.note = { type = "general", text = "Long note", author = "Author", time = 1000 }
row.scripts.OnEnter(row)
return "Browser layout tests passed"
