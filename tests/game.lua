-- Copies key bindings, macros, options, chat windows and the Edit Mode layout with the real Game.lua into a stand-in for the game,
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

-- Chat windows: the game takes numbers and booleans, and refuses windows it doesn't have
NUM_CHAT_WINDOWS = 4
local chat = {}
for i = 1, NUM_CHAT_WINDOWS do
    chat[i] = { name = "", size = 12, color = { 0, 0, 0 }, alpha = 40 / 255, shown = i == 1, locked = true, docked = i < 3 and i or nil,
        uninteractable = false, channels = "Trade", kinds = i == 1 and { SAY = true, LOOT = true, OLD = true } or {} }
end
local function setter(name, field, kind)
    _G["SetChatWindow" .. name] = function(i, v) assert(chat[i] and type(v) == kind, name) chat[i][field] = v end
end
setter("Name", "name", "string") setter("Size", "size", "number") setter("Alpha", "alpha", "number")
setter("Shown", "shown", "boolean") setter("Locked", "locked", "boolean") setter("Uninteractable", "uninteractable", "boolean")
SetChatWindowDocked = function(i, v) assert(v == false or type(v) == "number") chat[i].docked = v or nil end
SetChatWindowColor = function(i, r, g, b) assert(r <= 1 and g <= 1 and b <= 1) chat[i].color = { r, g, b } end
SetChatWindowSavedPosition = function(i, p, x, y) assert(i > 1 and type(x) == "number") chat[i].at = { p, x, y } end
SetChatWindowSavedDimensions = function(i, w, h) assert(i > 1 and type(w) == "number") chat[i].dim = { w, h } end
GetChatWindowInfo = function(i)
    local c = assert(chat[i])
    return c.name, c.size, c.color[1], c.color[2], c.color[3], c.alpha, c.shown, c.locked, c.docked, c.uninteractable
end
GetChatWindowSavedPosition = function(i) return unpack(chat[i].at or {}) end
GetChatWindowSavedDimensions = function(i) return unpack(chat[i].dim or {}) end
GetChatWindowMessages = function(i) local o = {} for k in pairs(chat[i].kinds) do o[#o + 1] = k end return unpack(o) end
AddChatWindowMessages = function(i, k) chat[i].kinds[k] = true end
RemoveChatWindowMessages = function(i, k) chat[i].kinds[k] = nil end

-- Edit Mode: the game keeps the saved layouts, and wants its own in front when they're saved
Enum = { EditModeLayoutType = { Preset = 0, Account = 1, Character = 2 } }
local layouts, active, refuse = {}, 1, false
EditModeManagerFrame = { accountSettings = {}, ReconcileWithModern = function(_, l) assert(l.text) end }
EditModePresetLayoutManager = { GetCopyOfPresetLayouts = function() return { { layoutName = "Modern", layoutType = 0 }, { layoutName = "Classic", layoutType = 0 } } end }
C_EditMode = {
    GetLayouts = function()
        local o = {}
        for i, l in ipairs(layouts) do o[i] = { layoutName = l.layoutName, layoutType = l.layoutType, text = l.text } end
        return { layouts = o, activeLayout = active }
    end,
    SaveLayouts = function(info)
        assert(info.layouts[1].layoutName == "Modern" and info.layouts[2].layoutName == "Classic", "the game's own first")
        layouts = {}
        for i = 3, #info.layouts do
            assert(info.layouts[i].layoutType > 0 and (i == 3 or info.layouts[i].layoutType >= info.layouts[i - 1].layoutType), "in order")
            layouts[i - 2] = info.layouts[i]
        end
    end,
    SetActiveLayout = function(i) assert(i >= 1 and i <= #layouts + 2) active = i end,
    ConvertStringToLayoutInfo = function(text) return not refuse and { text = text } or nil end,
    ConvertLayoutInfoToString = function(l) return l.text end,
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
for i, l in ipairs((mine.shared.layouts or { 0, {} })[2]) do layouts[i] = { layoutName = l[1], layoutType = 1, text = l[2] } end
if own.layout then active = tonumber(own.layout[2][1][1]) end
local function state()
    local out = { "layout " .. active }
    for i, l in ipairs(layouts) do out[#out + 1] = table.concat({ "layout", i, l.layoutName, l.layoutType, l.text }, " ") end
    for k, v in pairs(keys) do out[#out + 1] = "key " .. k .. " " .. v end
    for k, v in pairs(clicks) do out[#out + 1] = "click " .. k .. " " .. v end
    for kind, list in pairs(macros) do for _, m in ipairs(list) do out[#out + 1] = tostring(kind) .. m.name .. tostring(m.icon) .. m.text:gsub("%s+$", "") end end
    for k, v in pairs(cvars) do if v ~= "default" then out[#out + 1] = k .. "=" .. v end end
    for i, c in ipairs(chat) do
        local kinds = { GetChatWindowMessages(i) }
        table.sort(kinds)
        out[#out + 1] = table.concat({ "chat", i, c.name, c.size, ("%.4f"):format(c.alpha), tostring(c.shown), tostring(c.docked), c.channels, unpack(kinds) }, " ")
    end
    table.sort(out)
    return table.concat(out, "\n")
end
local before = state()
local kept = #macros[false]

local pieces = {}
for _, item in ipairs(ns.CompareGame(game, account, me, from, them)) do pieces[#pieces + 1] = assert(ns.GamePiece(item.title)) end
assert(#pieces == 6, "all six are offered")
for _, item in ipairs(ns.CompareGame(game, from, them, from, them)) do
    assert(item.status == "same")
    assert(item.title ~= "Game: general macros" and item.title ~= "Game: key bindings", "shared within an account")
end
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
-- Chat windows
for _, w in ipairs(theirOwn.chat[2]) do
    local c = chat[tonumber(w[1])]
    if c then
        assert(c.name == w[2] and c.size == tonumber(w[3]) and c.shown == (w[8] == "1") and (c.docked or 0) == tonumber(w[10]), "window " .. w[1])
        assert(math.abs(c.alpha * 255 - w[7]) < 0.001 and c.channels == "Trade")
        assert(w[12] == "" or c.at[1] == w[12] and c.at[2] == tonumber(w[13]) and c.dim[2] == tonumber(w[16]))
        local n = 0
        for kind in w[17]:gmatch("%S+") do n = n + 1 assert(c.kinds[kind], kind) end
        assert(#{ GetChatWindowMessages(tonumber(w[1])) } == n, "nothing left over")
    end
end
-- Edit Mode layout
local used = tonumber(theirOwn.layout[2][1][1])
if used <= 2 then
    assert(active == used)
else
    local want = source.shared.layouts[2][used - 2]
    assert(layouts[active - 2].layoutName == want[1] and layouts[active - 2].text == want[2], "their layout is used")
end
assert(notes == "")
print(("copied: %d keys, general macros %d -> %d, character macros %d"):format(#undo.bindings, kept, #macros[false], #macros[true]))

ns.UndoGame(undo)
assert(state() == before, "undone")

if used > 2 then
    local function try(want, setup, check)
        local kept, was = layouts, active
        layouts, active = setup, #setup + 2
        local start = state()
        undo, notes = ns.CopyGame({ "layout" }, game, account, me, from, them)
        assert((notes == "") == want, notes)
        if check then check() end
        ns.UndoGame(undo)
        assert(state() == start, "layouts undone")
        layouts, active = kept, was
    end
    local name = source.shared.layouts[2][used - 2][1]
    local function L(n, kind) return { layoutName = n, layoutType = kind or 1, text = "old " .. n } end
    try(true, { L("a"), L(name), L("b") }, function() assert(#layouts == 3 and active == 4, "replaced") end)
    try(false, { L("a"), L("b"), L("c"), L("d"), L("e") })
    refuse = true
    try(false, { L("a") })
    refuse = false
    layouts, active = { L("a"), L("mine", 2) }, 4
    undo = ns.CopyGame({ "layout" }, game, account, me, from, them)
    assert(#layouts == 3 and active == 4 and layouts[3].layoutName == "mine", "before a character's own")
    ns.UndoGame(undo)
    assert(layouts[active - 2].layoutName == "mine", "own layout back")
    -- On the same account it's there already
    layouts, active = { L(name) }, 1
    undo = ns.CopyGame({ "layout" }, game, from, "Somebody-Else", from, them)
    assert(#layouts == 1 and active == 3 and layouts[1].text == "old " .. name, "only chosen")
    ns.UndoGame(undo)
    assert(active == 1)
    layouts, active = {}, 1
    for i, l in ipairs((mine.shared.layouts or { 0, {} })[2]) do layouts[i] = { layoutName = l[1], layoutType = 1, text = l[2] } end
    if own.layout then active = tonumber(own.layout[2][1][1]) end
end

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
