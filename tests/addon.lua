-- Loads AccountLink as Ann Archer, with stand-ins for the game and the other addons
wipe = function(t) for k in pairs(t) do t[k] = nil end return t end
strlower, date, strtrim = string.lower, os.date, function(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end
local queue, start = {}, nil
C_Timer = {
    After = function(_, f) queue[#queue + 1] = f end,
    NewTicker = function(_, f)
        local t = { Cancel = function(self) self.done = true end }
        queue[#queue + 1] = function() while not t.done do f() end end
        return t
    end,
}
CreateFrame = function() return { RegisterEvent = function() end, SetScript = function(_, _, f) start = f end } end
UnitName = function() return "Ann", "Archer" end
GetServerTime, SlashCmdList = os.time, {}
Enum = { GameRule = { PvPRuleset = 1, RPRuleset = 2, HardcoreRuleset = 3 } }
C_GameRules = { IsGameRuleActive = function() return false end }

local function cbor(d, p)
    local b = d:byte(p) local major, n = math.floor(b / 32), b % 32
    p = p + 1
    if major == 7 then return n == 21, p end
    if n >= 24 then
        local width, value = 2 ^ (n - 24), 0
        for i = 1, width do value = value * 256 + d:byte(p + i - 1) end
        n, p = value, p + width
    end
    if major == 0 then return n, p elseif major == 2 then return d:sub(p, p + n - 1), p + n end
    local t, k, v = {}, nil, nil
    for i = 1, n do
        if major == 5 then k, p = cbor(d, p) else k = i end
        v, p = cbor(d, p)
        t[k] = v
    end
    return t, p
end
C_EncodingUtil = { DeserializeCBOR = function(s) return (cbor(s, 1)) end }

local function item(price, day) return { m = price, h = { [day] = price }, l = {}, a = { [day] = 1 } } end
local db = { ["1"] = item(100, "10"), ["2"] = item(50, "12") }
Auctionator = { State = { CurrentRealm = "PvE Alliance" }, Database = { db = db },
    API = { v1 = { RegisterForDBUpdate = function() end } } }
BagSyncDB = { ["Forever PvE"] = { ["Ann Archer"] = { money = 1 }, ["Cat Caster"] = { money = 999 }, ["Gone Girl"] = {} } }
SYNDICATOR_DATA = { Characters = { ["Cat Caster-PvE"] = { details = { show = { gold = false } } } } }
SYNDICATOR_SUMMARIES = { Characters = { ByRealm = {}, Pending = {} } }
ForeverMailDB = { profile = { knownCharacters = { ["Bo Bank"] = true } } }
ForeverMail = { modules = { Send = {
    GetRecipientList = function() return { "Bo Bank" } end,
    GetKnownCharacterInfo = function() end,
    GetAutocompleteRecipients = function() return { { name = "Cat Caster", source = "recent", priority = 3, prefix = 0 } } end,
} } }
AccountLinkDB = { units = { ["Forever PvE"] = { ["Gone Girl"] = true } } }

local function load()
    local ns = {}
    ns.UpdateButton = function() end
    ns.UpdateGold = function() end
    for i = 1, 2 do assert(loadfile(arg[i]))("AccountLink", ns) end
    assert(type(ns.Status()) == "string")
    start()
    while #queue > 0 do table.remove(queue, 1)() end
    local s = ns.Status()
    assert(s.accounts == 1 and s.characters > 0 and s.prices, "status")
end
load()

assert(db["1"].m == 90 and db["1"].h["10"] == 100 and db["1"].h["11"] == 90, "newer price")
assert(db["2"].m == 50 and db["3"].m == 7, "own and new price")
local units = BagSyncDB["Forever PvE"]
assert(units["Ann Archer"].money == 1 and units["Cat Caster"].money == 3 and not units["Gone Girl"], "BagSync")
local cat = SYNDICATOR_DATA.Characters["Cat Caster-PvE"]
assert(cat.money == 3 and cat.details.show.gold == false and SYNDICATOR_SUMMARIES.Characters.Pending["Cat Caster-PvE"], "Syndicator")
local send = ForeverMail.modules.Send
assert(table.concat(send:GetRecipientList("own"), ",") == "Bo Bank,Cat Caster,D\195\164n Druid", "My Characters")
assert(#send:GetRecipientList("recent") == 1, "other lists")
local found = send:GetAutocompleteRecipients("ca")
assert(#found == 1 and found[1].source == "own", "suggestions")
assert(not ForeverMailDB.profile.knownCharacters["Cat Caster"], "nothing saved in ForeverMail")

SlashCmdList.ACCOUNTLINK("bagsync")
load()
assert(not units["Cat Caster"] and units["Ann Archer"], "BagSync turned off")
