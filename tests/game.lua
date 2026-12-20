-- Copies key bindings, macros and options with the real Game.lua into a stand-in for the game,
-- checks the result and that undo puts everything back:
--   luajit game.lua Game.lua Settings.lua account First-Last source-account First-Last
local file, data, account, me, from, them = unpack(arg)
dofile(data)
local game = AccountLinkSettings.game

-- The game: bindings have defaults, macros are sorted by name and have a limit per kind
local DEFAULTS = { W = "FORWARD", S = "BACK", F1 = "TARGETSELF" }
local keys, clicks, saved = {}, {}, 0
local function set(t, from_) for k in pairs(t) do t[k] = nil end for k, v in pairs(from_) do t[k] = v end end
LoadBindings = function(which) assert(which == 0) set(keys, DEFAULTS) end
SetBinding = function(key, command) keys[key] = command return true end
GetBindingAction = function(key) return keys[key] or "" end
GetNumBindings = function() local n = 0 for _ in pairs(keys) do n = n + 1 end return n end
GetBinding = function(i) local n = 0 for k, c in pairs(keys) do n = n + 1 if n == i then return c, "CATEGORY", k end end end
SetModifiedClick = function(action, key) clicks[action] = key end
GetModifiedClick = function(action) return clicks[action] end
GetCurrentBindingSet = function() return 1 end
SaveBindings = function() saved = saved + 1 end

MAX_ACCOUNT_MACROS = 120
local ROOM = { [false] = 120, [true] = 30 }
local macros = { [false] = {}, [true] = {} }
local function sort(list)
    for i, m in ipairs(list) do m.at = i end
    table.sort(list, function(a, b) if a.name ~= b.name then return a.name < b.name end return a.at < b.at end)
end
local function at(i) local own = i > 120 return macros[own], own and i - 120 or i end
GetNumMacros = function() return #macros[false], #macros[true] end
GetMacroInfo = function(i) local l, n = at(i) if l[n] then return l[n].name, 999, l[n].text .. "\n" end end
EditMacro = function(i, name, icon, text) local l, n = at(i) l[n].name, l[n].icon, l[n].text = name, icon, text sort(l) return i end
CreateMacro = function(name, icon, text, own)
    own = own and true or false
    if #macros[own] >= ROOM[own] then error("full") end
    table.insert(macros[own], { name = name, icon = icon, text = text }) sort(macros[own])
    return 1
end
DeleteMacro = function(i) local l, n = at(i) table.remove(l, n) end

local cvars = {}
C_CVar = {
    GetCVarInfo = function(n) if n ~= "gone" then return cvars[n] or "default", "default", true, true, n == "locked", false, false end end,
    GetCVarDefault = function() return "default" end,
    SetCVar = function(n, v) assert(n ~= "locked") cvars[n] = v return true end,
}

-- Start with what this character has
local ns = {}
assert(loadfile(file))("AccountLink", ns)
local mine = game[account]
local own = mine.own[me] or {}
LoadBindings(0)
for _, b in ipairs((own.bindings or mine.shared.bindings or { 0, {} })[2]) do
    if b[1] == "bind" then keys[b[2]] = b[3] ~= "NONE" and b[3] or nil else clicks[b[3]] = b[2] end
end
for perCharacter, list in pairs({ [false] = mine.shared.macros or { 0, {} }, [true] = own.macros or { 0, {} } }) do
    for _, m in ipairs(list[2]) do CreateMacro(m[1], tonumber(m[2]) or m[2], m[3], perCharacter) end
end
for _, list in pairs({ mine.shared.options or { 0, {} }, own.options or { 0, {} } }) do
    for _, o in ipairs(list[2]) do cvars[o[1]] = o[2] end
end
local function state()
    local out = {}
    for k, v in pairs(keys) do out[#out + 1] = "key " .. k .. " " .. v end
    for k, v in pairs(clicks) do out[#out + 1] = "click " .. k .. " " .. v end
    for kind, list in pairs(macros) do for _, m in ipairs(list) do out[#out + 1] = tostring(kind) .. m.name .. tostring(m.icon) .. m.text:gsub("%s+$", "") end end
    for k, v in pairs(cvars) do if v ~= "default" then out[#out + 1] = k .. "=" .. v end end
    table.sort(out)
    return table.concat(out, "\n")
end
local before = state()
local kept = #macros[false]

local pieces = {}
for _, item in ipairs(ns.CompareGame(game, account, me, from, them)) do pieces[#pieces + 1] = assert(ns.GamePiece(item.title)) end
assert(#pieces == 4, "all four are offered")
for _, item in ipairs(ns.CompareGame(game, from, them, from, them)) do assert(item.status == "same") end
local undo, notes = ns.CopyGame(pieces, game, account, me, from, them)

-- Bindings: exactly theirs on top of the defaults
local source, theirOwn = game[from], game[from].own[them]
local want = {} set(want, DEFAULTS)
for _, b in ipairs((theirOwn.bindings or source.shared.bindings)[2]) do
    if b[1] == "bind" then want[b[2]] = b[3] ~= "NONE" and b[3] or nil else assert(clicks[b[3]] == b[2]) end
end
for k, v in pairs(want) do assert(keys[k] == v, k) end
for k in pairs(keys) do assert(want[k], k) end
assert(saved == 1)
-- Macros: all of theirs, as often as they have them
for perCharacter, list in pairs({ [false] = source.shared.macros, [true] = theirOwn.macros }) do
    local n = {}
    for _, m in ipairs(macros[perCharacter]) do local id = m.name .. "\0" .. tostring(m.icon) .. "\0" .. m.text n[id] = (n[id] or 0) + 1 end
    for _, m in ipairs(list[2]) do
        local id = m[1] .. "\0" .. m[2] .. "\0" .. m[3]
        assert(n[id] and n[id] > 0, "macro " .. m[1])
        n[id] = n[id] - 1
    end
end
-- Options
local theirs = {}
for _, list in pairs({ source.shared.options or { 0, {} }, theirOwn.options or { 0, {} } }) do for _, o in ipairs(list[2]) do theirs[o[1]] = o[2] end end
for k, v in pairs(theirs) do if k ~= "locked" and k ~= "gone" then assert(cvars[k] == v, k) end end
for k, v in pairs(cvars) do if k ~= "locked" then assert(theirs[k] == v or v == "default", k) end end
assert(notes == "")
print(("copied: %d keys, general macros %d -> %d, character macros %d"):format(#undo.bindings, kept, #macros[false], #macros[true]))

ns.UndoGame(undo)
assert(state() == before, "undone")

-- Too many macros: take what fits and say so
ROOM[true] = #macros[true]
undo, notes = ns.CopyGame({ "ownMacros" }, game, account, me, from, them)
local missing = 0
for _, m in ipairs(theirOwn.macros[2]) do
    local there = false
    for _, h in ipairs(macros[true]) do there = there or h.name == m[1] end
    if not there then missing = missing + 1 end
end
assert(#undo.ownMacros.added == 0 and (missing == 0) == (notes == ""), "no room")
ns.UndoGame(undo)
assert(state() == before, "undone again")
