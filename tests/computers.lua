-- Copies settings of the same account from another computer, with the real Copy.lua, on the
-- made-up game folders of test_helper.py:  luajit computers.lua Copy.lua Settings.lua
local file, data = unpack(arg)
wipe = function(t) for k in pairs(t) do t[k] = nil end return t end
local swap, popup
StaticPopupDialogs, SlashCmdList, date = {}, {}, os.date
StaticPopup_Show = function(which, text, _, action) popup = function() StaticPopupDialogs[which].OnAccept({}, action) end end
InCombatLockdown = function() return false end
UnitGUID = function() return "Player-1-ME" end
CreateFrame = function() return { RegisterEvent = function() end, SetScript = function(_, _, f) swap = f end } end
ReloadUI = function() swap() end
C_AddOns = { IsAddOnLoaded = function() return true end, LoadAddOn = function() dofile(data) return true end }

local HERE, THERE = "ONE", "ONE (desktop)"
local ns = { db = { account = HERE }, character = "Ann-Archer", Print = print }
assert(loadfile((file:gsub("Copy%.lua$", "Game.lua"))))("AccountLink", ns)
assert(loadfile(file))("AccountLink", ns)
assert(ns.LoadSettings())

local function Load()
    for _, part in ipairs(AccountLinkSettings.addons.Bars) do
        for _, f in pairs({ part.shared[HERE] or false, part.own[HERE] and part.own[HERE]["Ann-Archer"] or false }) do
            if f then for k, v in pairs(f[2]()) do _G[k] = v end end
        end
    end
end

-- The other computer's version of the character that's on now is what gets chosen
AccountLinkSettings.accounts[THERE].saved = 2 ^ 40
assert(ns.ChooseSource())
assert(ns.Compare(AccountLinkSettings.addons.Same) == "same", "a comment isn't a difference")
assert(ns.Compare(AccountLinkSettings.addons.Bars) == "different")
Load()
ns.CopyNow({ "Bars" })
assert(ns.db.done:find("Ann Archer (desktop)", 1, true), ns.db.done)
assert(BarsDB.profileKeys["Ann Archer - PvE"] == "Desk" and BarsDB.profileKeys["Bo Bank - PvE"] == "Bank", "profiles from there")
assert(BarsDB.gold["Ann Archer"] == 77 and BarsDB.gold["Bo Bank"] == 78, "characters from there")
assert(BarsDB.list[1] == "a -- b" and BarsDB.list[2] == "D\195\164n \1\255", "every byte")
assert(BarsChar.pos == 99 and BarsOld == nil)
ns.AskUndo()
popup()
assert(BarsDB.profileKeys["Ann Archer - PvE"] == "Mine" and BarsDB.gold["Ann Archer"] == 10 and BarsChar.pos == 1, "undone")

-- Another character's settings: what's stored under this one's name stays
Load()
assert(ns.ChooseSource(THERE, "Bo-Bank"))
ns.CopyNow({ "Bars" })
assert(BarsDB.gold["Ann Archer"] == 10 and BarsDB.gold["Bo Bank"] == 78, "only this character kept")
assert(BarsDB.profileKeys["Ann Archer - PvE"] == "Bank", "the profile that was chosen")
