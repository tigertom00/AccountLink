-- Copies settings with the real Copy.lua and stand-ins for the game:
--   luajit copy.lua Copy.lua Settings.lua account First-Last source-account First-Last title,title [folder of saved files]
-- Without the last argument it runs the checks for the made-up game folder of test_helper.py.
local file, data, account, me, from, them, titles, real = unpack(arg)
wipe = function(t) for k in pairs(t) do t[k] = nil end return t end
local printed, swap, popup = {}, nil, nil
StaticPopupDialogs, SlashCmdList, date = {}, {}, os.date
StaticPopup_Show = function(which, text, _, action) popup = function() StaticPopupDialogs[which].OnAccept({}, action) end end
InCombatLockdown = function() return false end
UnitGUID = function() return "Player-1-ME" end
CreateFrame = function() return { RegisterEvent = function() end, SetScript = function(_, _, f) swap = f end } end
ReloadUI = function() swap() end
local off = {}
C_AddOns = { IsAddOnLoaded = function(name) return not off[name] end, LoadAddOn = function() dofile(data) return true end }

local function copy(t) if type(t) ~= "table" then return t end local o = {} for k, v in pairs(t) do o[k] = copy(v) end return o end
local function eq(a, b)
    if type(a) ~= "table" or type(b) ~= "table" then return a == b end
    for k, v in pairs(a) do if not eq(v, b[k]) then return false end end
    for k in pairs(b) do if a[k] == nil then return false end end
    return true
end

local ns = { db = { account = account }, character = me, Print = function(m) printed[#printed + 1] = m end }
assert(loadfile((file:gsub("Copy%.lua$", "Game.lua"))))("AccountLink", ns)
assert(loadfile(file))("AccountLink", ns)
assert(ns.LoadSettings())
assert(ns.ChooseSource() and ns.ChooseSource(from, them))
-- With one account, another character on it
local accounts = AccountLinkSettings.accounts
AccountLinkSettings.accounts = { [account] = { saved = 1, characters = { me, "Some-Alt" } } }
local alone = { db = ns.db, character = me, Print = ns.Print }
assert(loadfile(file))("AccountLink", alone)
local load = dofile
dofile = function() end
assert(alone.LoadSettings() and alone.ChooseSource(), "another character")
AccountLinkSettings.accounts[account].characters = { me }
alone = { db = ns.db, character = me, Print = ns.Print }
assert(loadfile(file))("AccountLink", alone)
assert(alone.LoadSettings() and not alone.ChooseSource(), "nobody else")
dofile, AccountLinkSettings.accounts = load, accounts
local list = {}
for title in titles:gmatch("[^,]+") do list[#list + 1] = title end

-- Start with what this account has saved now
local before, theirs = {}, {}
for _, title in ipairs(list) do
    for _, part in ipairs(AccountLinkSettings.addons[title]) do
        for target, where in pairs({ [before] = { account, me }, [theirs] = { from, them } }) do
            local own = part.own[where[1]]
            for _, f in pairs({ a = part.shared[where[1]] or false, b = own and own[where[2]] or false }) do
                if f then for k, v in pairs(f[2]()) do target[k] = v end end
            end
        end
    end
end
for k, v in pairs(before) do _G[k] = copy(v) end

if real then
    local swaps = ns.Collect(list)
    local same, adjusted = 0, {}
    for _, s in ipairs(swaps) do
        if eq(s[2], theirs[s[1]]) then same = same + 1 else adjusted[#adjusted + 1] = s[1] end
    end
    print(titles .. ":", #swaps .. " variables", same .. " exactly as over there", "adjusted: " .. table.concat(adjusted, ", "))
    local function diff(a, b, path, depth)
        for k, v in pairs(a) do
            if not eq(v, b[k]) then
                if type(v) == "table" and type(b[k]) == "table" and depth < 5 then diff(v, b[k], path .. "." .. tostring(k), depth + 1)
                else print("    kept/changed", path .. "." .. tostring(k)) end
            end
        end
        for k in pairs(b) do if a[k] == nil then print("    LOST", path .. "." .. tostring(k)) end end
    end
    for _, s in ipairs(swaps) do if type(s[2]) == "table" and theirs[s[1]] then diff(s[2], theirs[s[1]], s[1], 1) end end
    return
end

local status = {}
for title, parts in pairs(AccountLinkSettings.addons) do status[title] = ns.Compare(parts) or "none" end
assert(status.Bars == "different" and status.Same == "same" and status.OnlyMine == "none", "compare")
off.Bars, off.BarsOptions = true, true
assert(ns.Compare(AccountLinkSettings.addons.Bars) == "off", "not loaded")
assert(#ns.Collect({ "Bars" }) == 0, "not loaded isn't touched")
off = {}

-- through the window's own path: the popup's button, the reload, the swap
local swaps = ns.Collect(list)
for _, s in ipairs(swaps) do assert(s[1] ~= "AccountLinkDB") end
local values = {}
for _, s in ipairs(swaps) do values[s[1]] = { s[2] } end
local db = values.BarsDB[1]
assert(db.profiles.Cool.x == 5 and db.profiles.Mine == nil, "their profiles")
assert(db.profileKeys["Ann Archer - PvE"] == "Cool", "their profile for me")
assert(db.profileKeys["Bo Bank - PvE"] == "Cool", "no such profile any more")
assert(db.profileKeys["Cat Caster - PvE"] == "Cool", "theirs is still there")
assert(db.gold["Ann Archer"] == 10 and db.gold["Cat Caster"] == 20, "own characters kept")
assert(db.gold["Joann Archery"] == 3, "part of a name isn't a name")
assert(db.text == "D\195\164n \1\255", "every byte")
assert(values.BarsChar[1].pos == 7, "per character")
assert(values.BarsOld and values.BarsOld[1] == nil, "cleared")
assert(values.BarsOptDB[1].on == true, "whole group")

ns.ToggleCopy = nil
ns.db.undo = { character = "Bo-Bank", titles = "x", values = {} }
ns.AskUndo()
assert(popup == nil and printed[#printed]:find("Bo Bank"), "undo belongs to a character")
ns.CopyNow(list)
assert(BarsDB.profiles.Cool and BarsOld == nil and BarsChar.pos == 7 and ns.db.done:find("Cat Caster"), "swapped")
ns.AskUndo()
popup()
for k, v in pairs(before) do assert(eq(_G[k], v), "undone " .. k) end
assert(ns.db.undo == nil, "once")
