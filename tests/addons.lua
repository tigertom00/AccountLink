-- Opens the three windows with stand-ins for the game, and turns addons on and off, on the
-- made-up game folders of test_helper.py:  luajit addons.lua repository Settings.lua
local repo, data = unpack(arg)
wipe = function(t) for k in pairs(t) do t[k] = nil end return t end
strtrim = function(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end
StaticPopupDialogs, UISpecialFrames, date, GetServerTime = {}, {}, os.date, function() return 5 end
InCombatLockdown = function() return false end
UnitGUID = function() return "Player-1-ME" end
local popup, link, reloads, timers, printed = nil, nil, 0, {}, {}
ReloadUI = function() reloads = reloads + 1 end
C_Timer = { After = function(_, f) timers[#timers + 1] = f end }
StaticPopup_Show = function(which, text, _, d)
    if which == "ACCOUNTLINK_LINK" then
        local box = { SetText = function(_, t) link = t end, HighlightText = function() end, SetFocus = function() end }
        StaticPopupDialogs[which].OnShow({ GetEditBox = function() return box end }, d)
    else
        popup = function() StaticPopupDialogs[which].OnAccept({}, d) end
    end
end
-- Frames that remember their text, scripts and whether they're shown, and take anything else
local buttons, frames = {}, {}
local function Frame()
    local f = { shown = true, scripts = {} }
    frames[#frames + 1] = f
    local known = {
        SetText = function(self, t) self.text = t if t then buttons[t] = self end end,
        GetText = function(self) return self.text or "" end,
        SetScript = function(self, e, h) self.scripts[e] = h end,
        IsShown = function(self) return self.shown end,
        SetShown = function(self, s) self.shown = s end,
        Show = function(self) self.shown = true if self.scripts.OnShow then self.scripts.OnShow(self) end end,
        Hide = function(self) self.shown = false end,
        SetEnabled = function(self, e) self.enabled = e end,
        CreateTexture = Frame, CreateFontString = Frame, GetThumbTexture = Frame,
    }
    return setmetatable(f, { __index = function(_, k)
        return known[k] or (type(k) == "string" and k:find("^[A-Z]") and function() end) or nil
    end })
end
CreateFrame = Frame
local function Click(f) f.scripts.OnClick(f) end

local exists = { Bars = true, Same = true, BarsOptions = true, OnlyMine = true, BagSync = true, Mine = true, AccountLink = true }
local on = { Same = true, Mine = true, BarsOptions = true, OnlyMine = true, BagSync = true, AccountLink = true }
local saved = 0
local function Mine(who) assert(who == "Player-1-ME", "only for this character") end
C_AddOns = {
    IsAddOnLoaded = function(n) return on[n] end, LoadAddOn = function() dofile(data) return true end,
    DoesAddOnExist = function(n) return exists[n] or false end,
    GetAddOnEnableState = function(n, who) Mine(who) return on[n] and 2 or 0 end,
    EnableAddOn = function(n, who) Mine(who) on[n] = true end,
    DisableAddOn = function(n, who) Mine(who) on[n] = nil end,
    SaveAddOns = function() saved = saved + 1 end,
}

local db = { account = "ONE" }
local function Load() -- as after a reload
    local ns = { db = db, character = "Ann-Archer", Print = function(m) printed[#printed + 1] = m end }
    for _, file in ipairs({ "Game", "Copy", "Addons", "Computers" }) do assert(loadfile(repo .. "/" .. file .. ".lua"))("AccountLink", ns) end
    return ns
end
local ns = Load()
assert(ns.LoadSettings() and ns.ChooseSource("ONE (desktop)", "Ann-Archer"))
local function Kinds()
    local items, count = ns.CompareAddons()
    local out = {}
    for _, item in ipairs(items) do out[item.folder] = item.kind end
    return out, count, items
end
local kinds, count, items = Kinds()
assert(kinds.Bars == "on" and kinds.Same == "off" and kinds.Extra == "missing" and kinds.Mine == "off")
assert(kinds.Unlisted == nil and kinds.OnlyMine == nil and kinds.AccountLink == nil and kinds.BarsOptions == nil and count == 4, count)
for _, item in ipairs(items) do
    if item.folder == "Extra" then
        assert(ns.AddonLink(item.info) == "https://www.curseforge.com/wow/search?search=Extra%20%26%20more", ns.AddonLink(item.info))
    end
    if item.folder == "Bars" then assert(ns.AddonLink(item.info) == "https://www.curseforge.com/projects/77") end
end
on.Bars = true
assert(Kinds().Bars == "version")
on.Bars = nil

-- The windows, by their buttons
ns.ToggleCopy()
assert(buttons["Addons (4)..."], "the number on the button")
Click(buttons["Addons (4)..."])
assert(buttons["Compared with Ann Archer (desktop)"])
for _, f in ipairs(frames) do
    local item = rawget(f, "item")
    if item and item.folder == "Extra" then Click(f) end
end
assert(link:find("search=Extra", 1, true))
assert(buttons["Put back"].enabled == false)
Click(buttons["Apply and reload"])
popup()
assert(on.Bars and on.Same and on.Mine, "only what's ticked by itself")
assert(reloads == 1 and saved == 1)

-- It comes back with the same character
ns = Load()
ns.Reopen()
local _, from = ns.Chosen()
assert(from.account == "ONE (desktop)" and from.character == "Ann-Archer" and db.reopen == nil)
ns.ApplyAddons({ Same = false, Bars = false, AccountLink = false })
assert(not on.Same and not on.Bars and on.AccountLink, "never itself")
ns.PutBackAddons()
assert(on.Same and not on.Bars and on.Mine, "as it was before the first time")
assert(db.addonsBefore["Ann-Archer"] == nil)

-- Computers
assert(#ns.OtherComputers() == 1 and ns.OtherComputers()[1].title == "desktop")
assert(ns.ComputerStatus():find("Sharing through"))
ns.ToggleComputers()
assert(buttons["Save and reload"] and buttons["Stop syncing"].enabled)
Click(buttons["Stop syncing"])
assert(db.link.folder == "" and db.link.name == "laptop" and db.link.at == 5)
assert(ns.ComputerStatus():find("hasn't picked this up"))
AccountLinkSettings.computer.asked, AccountLinkSettings.computer.problem = 5, "There's no folder a|b"
assert(ns.ComputerStatus():find("a||b", 1, true))
ns.ReportLink()
timers[#timers]()
assert(printed[#printed]:find("no folder") and db.link.told)
