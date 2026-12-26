-- Loads Cooldowns.lua as Ann Archer, with stand-ins for the game
local NOW, UP = 1800000000, 1000
local timers, handler, broker, menu = {}, nil, nil, {}
date, UnitClass = os.date, function() return "Hunter", "HUNTER" end
GetServerTime, GetTime = function() return NOW end, function() return UP end
C_Timer = { After = function(_, f) timers[#timers + 1] = f end, NewTicker = function() end }
local function run() while #timers > 0 do table.remove(timers, 1)() end end
local nothing = function() end
CreateFrame = function() return { RegisterEvent = nothing, RegisterUnitEvent = nothing, SetScript = function(_, _, f) handler = f end } end
local heard -- as LibDataBroker does it: only told of a text that's different
LibStub = function() return { NewDataObject = function(_, _, o)
    broker = setmetatable({}, { __index = o, __newindex = function(_, k, v)
        if o[k] ~= v then o[k] = v heard = v end
    end })
    return broker
end } end
local fighting = false
InCombatLockdown = function() return fighting end
local SECRET = {}
issecretvalue = function(v) return v == SECRET end
GameTooltip = { Hide = nothing }
MenuUtil = { CreateContextMenu = function(_, f)
    f(nil, { CreateTitle = nothing, CreateDivider = nothing, CreateButton = nothing,
        CreateCheckbox = function(_, title, _, toggle) menu[title] = toggle end })
end }

local known, cooldown = { [17187] = true, [17559] = true, [11479] = true }, {}
IsPlayerSpell = function(spell) return known[spell] or false end
C_Spell = { GetSpellName = function(spell) return "Spell" .. spell end,
    GetSpellCooldown = function(spell) return cooldown[spell] or { startTime = 0, duration = 0 } end }
local shaker, bag = 0, nil
C_Item = { GetItemCount = function() return shaker end }
C_Container = { GetContainerNumSlots = function(b) return b == 0 and 2 or 0 end,
    GetContainerItemID = function(_, slot) return slot == 2 and bag and 15846 or nil end,
    GetContainerItemCooldown = function() return bag[1], bag[2] end }

OneForAllDB = { profCD = {
    a = { full = "Bo Bank", class = "MAGE", cds = { transmute = NOW + 7200, [11480] = NOW - 5, [99] = 1 }, names = { transmute = 17187 } },
    b = { full = "Gone Girl", cds = { [18560] = NOW } }, c = { cds = {} }, d = 5 } }
local ns = { character = "Ann-Archer", db = { account = "ONE" }, owners = { ["Ann-Archer"] = "ONE", ["Bo-Bank"] = "ONE", ["Cat-Caster"] = "2#1" },
    others = { cooldowns = { ["2#1"] = { ["Cat-Caster"] = { class = "MAGE", ready = { [18560] = NOW + 90000 } } } } },
    Status = function() return { saved = NOW } end }
assert(loadfile(arg[1]))("AccountLink", ns)

handler({ RegisterEvent = nothing, RegisterUnitEvent = nothing }, "PLAYER_LOGIN")
assert(broker.text == "2h 00m", broker.text)
heard = nil -- Titan can miss that one, so it has to be sent again
run()
assert(heard == "2h 00m", "sent again")
local mine = ns.db.cooldowns["Ann-Archer"]
assert(mine.ready.transmute == 0 and mine.ready[11479] == 0 and not mine.transmute and mine.class == "HUNTER", "all ready")
assert(ns.db.cooldowns["Bo-Bank"].ready[99] == nil, "only what it knows")

-- Making one: the others share it
cooldown[17187], cooldown[17559] = { startTime = UP - 10, duration = 172800 }, { startTime = UP - 10, duration = 172800 }
handler(nil, "UNIT_SPELLCAST_SUCCEEDED", "player", "", 17187)
handler(nil, "UNIT_SPELLCAST_SUCCEEDED", "player", "", SECRET)
run()
mine = ns.db.cooldowns["Ann-Archer"]
assert(mine.ready.transmute == NOW + 172790 and mine.transmute == 17187, "made one")

-- Secret, in a fight, and after the game's clock started again
cooldown[17187], cooldown[17559] = { startTime = SECRET, duration = SECRET }, SECRET
handler(nil, "SPELLS_CHANGED") run()
assert(ns.db.cooldowns["Ann-Archer"].ready.transmute == NOW + 172790, "secret: kept")
fighting, known = true, {}
handler(nil, "SPELLS_CHANGED") run()
assert(ns.db.cooldowns["Ann-Archer"], "in a fight: kept")
fighting, known = false, { [17187] = true }
cooldown[17187] = { startTime = UP - 100 + 2 ^ 32 / 1000, duration = 172800 }
handler(nil, "SPELLS_CHANGED") run()
assert(math.abs(ns.db.cooldowns["Ann-Archer"].ready.transmute - (NOW + 172700)) <= 1, "clock")

-- The Salt Shaker in the bags, then in the closed bank
shaker, bag = 1, { UP, 255600 }
handler(nil, "BANKFRAME_OPENED") run()
bag = nil
handler(nil, "SPELLS_CHANGED") run()
assert(ns.db.cooldowns["Ann-Archer"].ready[19566] == NOW + 255600, "Salt Shaker")

local lines = {}
local tt = { AddLine = function(_, l) lines[#lines + 1] = l end, AddDoubleLine = function(_, l, r) lines[#lines + 1] = l .. " = " .. r end }
broker.OnTooltipShow(tt)
local text = table.concat(lines, "\n")
print(text)
assert(text:find("Bo Bank  |cffffffffSpell17187|r = 2h 00m", 1, true) and text:find("Cat Caster  |cffffffffSpell18560|r = 1d 1h", 1, true), text)
assert(text:find("ONE") < text:find("2#1", 1, true) and not text:find("Gone Girl"), "this account first, nobody deleted")

broker.OnClick(nil, "RightButton")
menu["Transmutes that share a cooldown"]()
assert(broker.text == "1d 1h", "hidden: " .. broker.text)
menu["Spell18560"]() menu["Spell19566"]()
assert(broker.text:find("Ready"), "nothing to wait for: " .. broker.text)

-- Forgot the profession
known, shaker = {}, 0
handler(nil, "SPELLS_CHANGED") run()
assert(not ns.db.cooldowns["Ann-Archer"], "gone")
