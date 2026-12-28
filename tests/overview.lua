-- Loads Rested.lua and Overview.lua, with the real list and window from Copy.lua, as Ann Archer
local NOW, UP, HOUR = 1800000000, 1000, 3600
local dir = arg[1] .. "/"
local handlers, timers, hooks = {}, {}, {}
date = function(_, t) return tostring(t) end
GetServerTime, GetTime = function() return NOW end, function() return UP end
C_Timer = { After = function(_, f) timers[#timers + 1] = f end, NewTicker = function() end }
UnitGUID, UnitClass = function() return "P-1" end, function() return "Hunter", "HUNTER" end
GetMoney = function() return 12345 end
local shown = {}
local frame
frame = function()
    local f = { shown = true, scripts = {} }
    return setmetatable(f, { __index = function(_, k)
        if k == "SetScript" then return function(self, event, fn) self.scripts[event] = fn if event == "OnEvent" then handlers[#handlers + 1] = fn end end end
        if k == "IsShown" then return function(self) return self.shown end end
        if k == "SetShown" then return function(self, on) self.shown = on end end
        if k == "Show" then return function(self) self.shown = true end end
        if k == "Hide" then return function(self) self.shown = false end end
        if k == "SetText" then return function(self, text) self.text = text shown[self] = text end end
        if k:find("^Create") then return frame end
        if k == "GetThumbTexture" then return frame end
        if k:find("^%u") then return function() end end
    end })
end
CreateFrame, UIParent, UISpecialFrames, StaticPopupDialogs = frame, frame(), {}, {}
GameTooltip = frame()
Logout, CancelLogout = function() end, function() end
hooksecurefunc = function(name, f) hooks[name] = f end
RAID_CLASS_COLORS = { MAGE = { r = 0.25, g = 0.78, b = 0.92 } }

local level, xp, xpMax, rested, resting, rank = 35, 100, 1000, 500, true, nil
UnitLevel, UnitXP, UnitXPMax = function() return level end, function() return xp end, function() return xpMax end
GetXPExhaustion, IsResting = function() return rested end, function() return resting end
GetMaxPlayerLevel = function() return 60 end
C_Traits = { GetConfigIDByTreeID = function(tree) assert(tree == 1188) return rank and 7 end,
    GetNodeInfo = function(_, node) return { ID = node, activeRank = rank } end }
local WEEK = NOW - 100
C_DateAndTime = { GetWeeklyResetStartTime = function() return WEEK end }

OneForAllDB = { chars = {
    a = { full = "Bo Bank", class = "MAGE", lv = 1, maxLv = 60, xp = 0, xpMax = 400, rested = 100, resting = true, seen = NOW - 8 * HOUR },
    b = { full = "Cat Caster", lv = 9, xpMax = 100, seen = NOW }, c = 5, d = { full = "Gone Girl", lv = 1, xpMax = 4, seen = 1 } } }
InstanceTimerDB = { chars = { ["P-1"] = { name = "Ann", level = 35, raids = {
    { name = "Onyxia's Lair", killed = 1, total = 1, reset = NOW + HOUR }, { name = "Old", reset = NOW - 1 } },
    weekly = { week = WEEK, accepted = true, items = { true, false, true } } } } }

local db = { account = "ONE" }
local ns = { character = "Ann-Archer", db = db,
    owners = { ["Ann-Archer"] = "ONE", ["Bo-Bank"] = "ONE", ["Cat-Caster"] = "2#1", ["Cat-Other"] = "2#1", ["Old-Folder"] = "ONE" },
    Status = function() return { saved = NOW } end, Print = print,
    others = {
        rested = { ["2#1"] = {
            ["Cat-Caster"] = { class = "MAGE", level = 10, xp = 0, xpMax = 1000, rested = 0, resting = false, rank = 5, seen = NOW - 32 * HOUR },
            ["Cat-Other"] = { class = "HUNTER", level = 60, maxed = true, xp = 0, xpMax = 1000, rested = 0, resting = false, rank = 0, seen = NOW } } },
        instances = { ["2#1"] = { chars = { ["P-9"] = { name = "Cat", class = "MAGE", weekly = { week = 1, done = true } } } } },
        syndicator = { x = { money = 500, details = { character = "Cat Caster", className = "MAGE" } } } } }
for _, file in ipairs({ "Copy", "Gold", "Cooldowns" }) do assert(loadfile(dir .. file .. ".lua"))("AccountLink", ns) end
db.cooldowns = { ["Ann-Archer"] = { class = "HUNTER", ready = { [18560] = NOW + 7200, [11479] = 0 } } }
C_Spell = { GetSpellName = function(id) return "Spell" .. id end }
handlers = {}
for _, file in ipairs({ "Rested", "Overview" }) do assert(loadfile(dir .. file .. ".lua"))("AccountLink", ns) end
local event = handlers[1]
local function near(a, b, what) assert(math.abs(a - b) < 0.01, what .. ": " .. tostring(a) .. ", not " .. b) end

event(frame(), "PLAYER_LOGIN")
assert(db.rested["Bo-Bank"] and not db.rested["Cat-Caster"] and not db.rested["Gone-Girl"], "from OneForAll: this account's only")
assert(db.rested["Bo-Bank"].rank == nil, "OneForAll doesn't say 0")
timers[#timers]()
local mine = db.rested["Ann-Archer"]
assert(mine.rested == 500 and mine.resting and mine.rank == nil and not mine.maxed, "own")
rank = 5
event(nil, "TRAIT_CONFIG_UPDATED")
assert(db.rested["Ann-Archer"].rank == 5, "rank")
rank = nil
event(nil, "PLAYER_XP_UPDATE")
assert(db.rested["Ann-Archer"].rank == 5, "can't be read: kept")

-- Rested XP now
near(ns.RestedNow(db.rested["Bo-Bank"]), 120, "8 hours in an inn: 5% of a level")
local now, most, left = ns.RestedNow(ns.others.rested["2#1"]["Cat-Caster"])
near(now, 60, "32 hours outside with the perk") near(most, 1800, "180%") near(left, 1740 / 60 * 32 * HOUR, "time left")
near(ns.RestedNow(db.rested["Ann-Archer"], true), 500, "online: as the game says")
assert(ns.RestedNow(ns.others.rested["2#1"]["Cat-Other"]) == nil, "highest level")
near(ns.RestedNow({ xpMax = 100, rested = 175, resting = true, seen = 0 }), 175, "never less than the game said")

-- Logging out: the game takes it all away first
hooks.Logout()
rested, resting = nil, false
event(nil, "PLAYER_UPDATE_RESTING")
NOW = NOW + 20
event(nil, "PLAYER_LOGOUT")
mine = db.rested["Ann-Archer"]
assert(mine.rested == 500 and mine.resting and mine.seen == NOW, "logged out in an inn")
hooks.CancelLogout()
event(nil, "PLAYER_UPDATE_RESTING")
assert(db.rested["Ann-Archer"].resting == false, "stayed after all")

-- The window
local chars = ns.CollectCharacters()
assert(not chars["Old-Folder"], "nothing known about it")
assert(chars["Cat-Caster"].weekly and not chars["Cat-Other"].weekly, "two with the same first name")
assert(#chars["Ann-Archer"].raids == 1, "old lockouts are left out")
local items, total = ns.OverviewItems()
assert(total == 12845, total)
local text = {}
for _, item in ipairs(items) do
    local line = { item.title }
    for i = 2, 9 do line[i] = tostring(item.cells[i] or "") end
    text[#text + 1] = (table.concat(line, " | "):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
end
print(table.concat(text, "\n"))
assert(#items == 6 and text[1]:find("ONE") and text[4]:find("2#1", 1, true), "accounts")
assert(text[2]:find("Ann Archer | 35 | 0%% outside | 5/5 | .* | 1 ready | 1 saved | 2 of 3 | now"), text[2])
assert(text[3]:find("Bo Bank | 1 | 30%% | ? ", 1) , text[3])
assert(text[5]:find("max level | 0/5", 1, true) and text[6]:find("6% outside | 5/5", 1, true) and text[6]:find("not started"), "others")
ns.ToggleCharacters()
local found
for _, t in pairs(shown) do if tostring(t):find("Cat Caster") then found = true end end
assert(found, "shown in the window")
for _, c in pairs(chars) do ns.CharacterTooltip(frame(), c) end
ns.ToggleCharacters()
