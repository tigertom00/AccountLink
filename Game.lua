-------------------------------------------------------------------------------
--  The game's own settings for /alink copy: key bindings, macros and options.
--  Read from the game's files by the helper, changed here through the game's own
--  functions, as it also keeps them on its servers.
--
--  AccountLinkSettings.game = { [account] = { shared = pieces, own = { ["First-Last"] = pieces } } }
--  pieces = {
--    bindings = { digest, { { "bind", key, command } or { "modifiedclick", key, action } } }
--    macros   = { digest, { { name, icon, text } } }
--    options  = { digest, { { name, value } } }
--  }
-------------------------------------------------------------------------------
local _, ns = ...

local PIECES = {
    { id = "bindings", title = "Game: key bindings" },
    { id = "macros", title = "Game: general macros" },
    { id = "ownMacros", title = "Game: character macros" },
    { id = "options", title = "Game: interface options" },
}

function ns.GamePiece(title)
    for _, piece in ipairs(PIECES) do
        if piece.title == title then return piece.id end
    end
end

-- The lists that make up a piece for one character
local function Find(game, account, character, id)
    local data = game and game[account]
    if not data then return {} end
    local own = data.own[character] or {}
    if id == "bindings" then return { own.bindings or data.shared.bindings } end -- a character can have its own
    if id == "macros" then return { data.shared.macros } end
    if id == "ownMacros" then return { own.macros } end
    local out = {}
    if data.shared.options then out[#out + 1] = data.shared.options end
    if own.options then out[#out + 1] = own.options end
    return out
end

function ns.CompareGame(game, account, me, from, them)
    local items = {}
    for _, piece in ipairs(PIECES) do
        local theirs, ours = Find(game, from, them, piece.id), Find(game, account, me, piece.id)
        if #theirs > 0 then
            local same = #theirs == #ours
            for i, list in ipairs(theirs) do same = same and ours[i] ~= nil and ours[i][1] == list[1] end
            items[#items + 1] = { title = piece.title, status = same and "same" or "different" }
        end
    end
    return items
end

---------------------------------------------------------------------------
-- Key bindings. The files hold what differs from the game's defaults.
---------------------------------------------------------------------------
local function SetBindings(list)
    LoadBindings(DEFAULT_BINDINGS or 0)
    for _, b in ipairs(list) do
        if b[1] == "bind" then
            SetBinding(b[2], b[3] ~= "NONE" and b[3] or nil)
        elseif SetModifiedClick then
            SetModifiedClick(b[3], b[2])
        end
    end
    SaveBindings(GetCurrentBindingSet())
end

-- What every key involved does now
local function CurrentBindings(...)
    local out, seen = {}, {}
    local function Add(key)
        if key and not seen[key] then
            seen[key] = true
            local command = GetBindingAction(key)
            out[#out + 1] = { "bind", key, command and command ~= "" and command or "NONE" }
        end
    end
    for i = 1, GetNumBindings() do
        for n = 3, select("#", GetBinding(i)) do Add((select(n, GetBinding(i)))) end
    end
    for _, lists in ipairs({ ... }) do
        for _, list in ipairs(lists) do
            for _, b in ipairs(list[2]) do
                if b[1] == "bind" then
                    Add(b[2])
                elseif GetModifiedClick and not seen["click " .. b[3]] then
                    seen["click " .. b[3]] = true
                    out[#out + 1] = { b[1], GetModifiedClick(b[3]) or "NONE", b[3] }
                end
            end
        end
    end
    return out
end

---------------------------------------------------------------------------
-- Macros: added to the ones here. One with the same name is replaced; if there
-- are more with that name, the first goes with the first, and so on.
---------------------------------------------------------------------------
local function Trimmed(text) return (text or ""):gsub("\r", ""):gsub("^\n+", ""):gsub("%s+$", "") end
local function Icon(icon) return tonumber(icon) or icon end

local function MacrosHere(perCharacter)
    local general, own = GetNumMacros()
    local first = perCharacter and (MAX_ACCOUNT_MACROS or 120) or 0
    local out = {}
    for i = first + 1, first + (perCharacter and own or general) do
        local name, icon, text = GetMacroInfo(i)
        if name then out[#out + 1] = { index = i, name = name, icon = icon, text = text } end
    end
    return out
end

local function ByName(list, Name)
    local out, count = {}, {}
    for _, macro in ipairs(list) do
        local name = Name(macro)
        count[name] = (count[name] or 0) + 1
        out[name .. "\0" .. count[name]] = macro
    end
    return out
end

local function CopyMacros(theirs, saved, perCharacter)
    local here = ByName(MacrosHere(perCharacter), function(m) return m.name end)
    -- The game reports the icon a macro shows right now; the file has the chosen one
    local files = ByName(saved and saved[2] or {}, function(m) return m[1] end)
    local undo, new, left = { perCharacter = perCharacter, changed = {}, added = {} }, {}, 0
    local count = {}
    for _, macro in ipairs(theirs[2]) do
        local name, icon, text = macro[1], Icon(macro[2]), macro[3]
        count[name] = (count[name] or 0) + 1
        local id = name .. "\0" .. count[name]
        local old, file = here[id], files[id]
        if not old then
            new[#new + 1] = macro
        else
            local oldIcon = file and Icon(file[2]) or old.icon
            if Trimmed(old.text) ~= Trimmed(text) or oldIcon ~= icon then
                if pcall(EditMacro, old.index, name, icon, text) then
                    undo.changed[#undo.changed + 1] = { name = name, nth = count[name], icon = oldIcon, text = old.text, now = text }
                end
            end
        end
    end
    for _, macro in ipairs(new) do -- after the changes, as adding one moves the others
        local ok, index = pcall(CreateMacro, macro[1], Icon(macro[2]), macro[3], perCharacter)
        if ok and index then
            undo.added[#undo.added + 1] = { name = macro[1], text = macro[3] }
        else
            left = left + 1
        end
    end
    return undo, left
end

local function UndoMacros(undo)
    for _, added in ipairs(undo.added) do
        for _, macro in ipairs(MacrosHere(undo.perCharacter)) do
            if macro.name == added.name and Trimmed(macro.text) == Trimmed(added.text) then
                DeleteMacro(macro.index)
                break
            end
        end
    end
    local here = ByName(MacrosHere(undo.perCharacter), function(m) return m.name end)
    for _, changed in ipairs(undo.changed) do
        local macro = here[changed.name .. "\0" .. changed.nth]
        if macro then pcall(EditMacro, macro.index, changed.name, changed.icon, changed.text) end
    end
end

---------------------------------------------------------------------------
-- Options. The files hold what differs from the game's defaults.
---------------------------------------------------------------------------
local function SetOption(undo, name, value)
    local now, _, _, _, locked, _, readOnly = C_CVar.GetCVarInfo(name)
    if now == nil or value == nil or locked or readOnly or now == value then return end
    if pcall(C_CVar.SetCVar, name, value) and undo then undo[#undo + 1] = { name, now } end
end

local function CopyOptions(theirs, ours)
    local undo, seen = {}, {}
    for _, list in ipairs(theirs) do
        for _, option in ipairs(list[2]) do
            seen[option[1]] = true
            SetOption(undo, option[1], option[2])
        end
    end
    for _, list in ipairs(ours) do
        for _, option in ipairs(list[2]) do
            if not seen[option[1]] then SetOption(undo, option[1], C_CVar.GetCVarDefault(option[1])) end
        end
    end
    return undo
end

---------------------------------------------------------------------------
-- Returns what's needed to undo it, and a remark for the message afterwards
function ns.CopyGame(pieces, game, account, me, from, them)
    local undo, notes = {}, ""
    for _, id in ipairs(pieces) do
        local theirs, ours = Find(game, from, them, id), Find(game, account, me, id)
        if #theirs > 0 then
            if id == "bindings" then
                undo.bindings = CurrentBindings(theirs, ours)
                SetBindings(theirs[1][2])
            elseif id == "options" then
                undo.options = CopyOptions(theirs, ours)
            else
                local left
                undo[id], left = CopyMacros(theirs[1], ours[1], id == "ownMacros")
                if left > 0 then notes = notes .. (" |cffff5555No room for %d macros.|r"):format(left) end
            end
        end
    end
    return undo, notes
end

function ns.UndoGame(undo)
    if not undo then return end
    if undo.bindings then SetBindings(undo.bindings) end
    if undo.macros then UndoMacros(undo.macros) end
    if undo.ownMacros then UndoMacros(undo.ownMacros) end
    for _, option in ipairs(undo.options or {}) do SetOption(nil, option[1], option[2]) end
end
