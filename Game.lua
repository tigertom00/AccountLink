-------------------------------------------------------------------------------
--  The game's own settings for /alink copy: key bindings, macros, options,
--  chat windows and the Edit Mode layout. Read from the game's files by the helper, changed here through the game's own
--  functions, as it also keeps them on its servers.
--
--  AccountLinkSettings.game = { [account] = { shared = pieces, own = { ["First-Last"] = pieces } } }
--  pieces = {
--    bindings = { digest, { { "bind", key, command } or { "modifiedclick", key, action } } }
--    macros   = { digest, { { name, icon, text } } }
--    options  = { digest, { { name, value } } }
--    chat     = { digest, { { number, name, font size, red, green, blue, alpha (0-255), shown, locked,
--                 docked, uninteractable, point, x, y, width, height, "KIND KIND ..." } } }
--    layouts  = { digest, { { name, text } } }, the account's Edit Mode layouts
--    layout   = { digest, { { place } } }, the one a character uses, counted from the built-in ones
--  }
-------------------------------------------------------------------------------
local _, ns = ...

local PIECES = {
    { id = "bindings", title = "Game: key bindings" },
    { id = "macros", title = "Game: general macros" },
    { id = "ownMacros", title = "Game: character macros" },
    { id = "options", title = "Game: interface options" },
    { id = "chat", title = "Game: chat windows" },
    { id = "layout", title = "Game: Edit Mode layout" },
}

function ns.GamePiece(title)
    for _, piece in ipairs(PIECES) do
        if piece.title == title then return piece.id end
    end
end

-- The game's own layouts come first in its list, and aren't in the files
local function BuiltIn()
    local presets = EditModePresetLayoutManager and EditModePresetLayoutManager:GetCopyOfPresetLayouts()
    return type(presets) == "table" and #presets > 0 and presets or nil
end

-- { what tells it apart, name, text }, or { ..., place } for one of the game's own
local function Layout(data, own)
    local place, presets = own.layout and tonumber(own.layout[2][1][1]), BuiltIn()
    if not place or not presets then return end
    if place <= #presets then return { "built in " .. place, place } end
    local layout = data.shared.layouts and data.shared.layouts[2][place - #presets]
    return layout and { layout[1] .. "\0" .. layout[2], layout[1], layout[2] }
end

-- The lists that make up a piece for one character
local function Find(game, account, character, id)
    local data = game and game[account]
    if not data then return {} end
    local own = data.own[character] or {}
    if id == "bindings" then return { own.bindings or data.shared.bindings } end -- a character can have its own
    if id == "macros" then return { data.shared.macros } end
    if id == "ownMacros" then return { own.macros } end
    if id == "chat" then return { own.chat } end
    if id == "layout" then return { Layout(data, own) } end
    local out = {}
    if data.shared.options then out[#out + 1] = data.shared.options end
    if own.options then out[#out + 1] = own.options end
    return out
end

function ns.CompareGame(game, account, me, from, them)
    local items = {}
    for _, piece in ipairs(PIECES) do
        local theirs, ours = Find(game, from, them, piece.id), Find(game, account, me, piece.id)
        -- Characters on one account share its general macros and bindings already
        local shared = from == account and (piece.id == "macros" or piece.id == "bindings")
        if #theirs > 0 and not shared then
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
-- Chat windows. Only what the game has stored about them is changed, not the
-- windows themselves: those follow when the interface reloads.
---------------------------------------------------------------------------
local function Flag(value) return value and value ~= 0 and "1" or "0" end

local function ChatHere()
    local out = {}
    for i = 1, NUM_CHAT_WINDOWS or 10 do
        local name, size, r, g, b, a, shown, locked, docked, uninteractable = GetChatWindowInfo(i)
        local point, x, y = GetChatWindowSavedPosition(i)
        local width, height = GetChatWindowSavedDimensions(i)
        out[i] = { i, name or "", size, r * 255, g * 255, b * 255, a * 255, Flag(shown), Flag(locked),
            tonumber(docked) or Flag(docked), Flag(uninteractable), point or "", x or "", y or "", width or "", height or "",
            table.concat({ GetChatWindowMessages(i) }, " ") }
    end
    return out
end

local function SetChat(windows)
    for _, w in ipairs(windows) do
        local i = tonumber(w[1])
        if i and i <= (NUM_CHAT_WINDOWS or 10) then
            local function Number(n) return tonumber(w[n]) end
            SetChatWindowName(i, w[2])
            if (Number(3) or 0) > 0 then SetChatWindowSize(i, Number(3)) end
            SetChatWindowColor(i, Number(4) / 255, Number(5) / 255, Number(6) / 255)
            SetChatWindowAlpha(i, Number(7) / 255)
            SetChatWindowShown(i, Number(8) == 1)
            SetChatWindowLocked(i, Number(9) == 1)
            SetChatWindowDocked(i, Number(10) ~= 0 and Number(10))
            SetChatWindowUninteractable(i, Number(11) == 1)
            -- The first window's place belongs to Edit Mode
            if i > 1 and w[12] ~= "" and Number(13) and Number(14) then SetChatWindowSavedPosition(i, w[12], Number(13), Number(14)) end
            if i > 1 and (Number(15) or 0) > 0 and (Number(16) or 0) > 0 then SetChatWindowSavedDimensions(i, Number(15), Number(16)) end
            for _, kind in ipairs({ GetChatWindowMessages(i) }) do RemoveChatWindowMessages(i, kind) end
            for kind in w[17]:gmatch("%S+") do AddChatWindowMessages(i, kind) end
        end
    end
end

---------------------------------------------------------------------------
-- Edit Mode layout: the one the other character uses is added to this account's,
-- or replaces the one with the same name, and is chosen here. Straight into what
-- the game has stored, as Edit Mode's own import needs its window opened first.
-- The reload right after also clears the way for Edit Mode to work as usual.
---------------------------------------------------------------------------
-- What the game has now, with its own layouts first as it wants them back, and how many those are
local function LayoutsHere()
    local presets = BuiltIn()
    if not presets or not (EditModeManagerFrame and EditModeManagerFrame.accountSettings) then return end
    local info = C_EditMode.GetLayouts()
    if not info or not info.layouts then return end
    local count = #presets
    for _, layout in ipairs(info.layouts) do presets[#presets + 1] = layout end
    info.layouts = presets
    return info, count
end

local function FindLayout(info, count, name, kind)
    for i = count + 1, #info.layouts do
        if info.layouts[i].layoutName == name and info.layouts[i].layoutType == kind then return i end
    end
end

local function ReadLayout(name, text)
    local ok, layout = pcall(C_EditMode.ConvertStringToLayoutInfo, text)
    if not ok or not layout then return end
    layout.layoutName, layout.layoutType = name, Enum.EditModeLayoutType.Account
    -- Fills in what a layout from an older version of the game doesn't have yet
    local gamepad = Enum.InputDeviceInterfaceType and Enum.InputDeviceInterfaceType.Gamepad
    if gamepad and layout.interfaceStyle == gamepad then
        if EditModeManagerFrame.ReconcileWithGamepad then EditModeManagerFrame:ReconcileWithGamepad(layout) end
    elseif EditModeManagerFrame.ReconcileWithModern then
        EditModeManagerFrame:ReconcileWithModern(layout)
    end
    return layout
end

local function SaveLayouts(info, active)
    info.activeLayout = active
    C_EditMode.SaveLayouts(info)
    C_EditMode.SetActiveLayout(active)
end

-- Returns what's needed to undo it, or nil and the reason
local function CopyLayout(theirs, sameAccount)
    local info, count = LayoutsHere()
    if not info then return nil, "Edit Mode isn't ready, so its layout wasn't copied." end
    local account = Enum.EditModeLayoutType.Account
    local active = info.layouts[info.activeLayout]
    local undo = info.activeLayout <= count and { place = info.activeLayout }
        or { active = active and active.layoutName, kind = active and active.layoutType }
    local name, text = theirs[2], theirs[3]
    if not text then
        C_EditMode.SetActiveLayout(name) -- one of the game's own, by its place
        return undo
    end
    local at = FindLayout(info, count, name, account)
    if at and sameAccount then
        C_EditMode.SetActiveLayout(at)
        return undo
    end
    local layout = ReadLayout(name, text)
    if not layout then return nil, "The game didn't accept the Edit Mode layout." end
    undo.name = name
    if at then
        undo.old = C_EditMode.ConvertLayoutInfoToString(info.layouts[at])
        info.layouts[at] = layout
    else
        local own = 0
        at = #info.layouts + 1
        for i = #info.layouts, count + 1, -1 do -- those of the account come before a character's own
            if info.layouts[i].layoutType == account then own = own + 1 else at = i end
        end
        if own >= (Constants and Constants.EditModeConsts and Constants.EditModeConsts.EditModeMaxLayoutsPerType or 5) then
            return nil, "No room for another Edit Mode layout: delete one first."
        end
        table.insert(info.layouts, at, layout)
    end
    SaveLayouts(info, at)
    return undo
end

local function UndoLayout(undo)
    local info, count = LayoutsHere()
    if not info then return end
    local at = undo.name and FindLayout(info, count, undo.name, Enum.EditModeLayoutType.Account)
    if at and undo.old then
        info.layouts[at] = ReadLayout(undo.name, undo.old) or info.layouts[at]
    elseif at and at == #info.layouts then
        table.remove(info.layouts) -- elsewhere it stays, as other characters' choices go by place
    end
    SaveLayouts(info, undo.place or undo.active and FindLayout(info, count, undo.active, undo.kind) or 1)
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
            elseif id == "chat" then
                undo.chat = ChatHere()
                SetChat(theirs[1][2])
            elseif id == "layout" then
                local problem
                undo.layout, problem = CopyLayout(theirs[1], from == account)
                if problem then notes = notes .. " |cffff5555" .. problem .. "|r" end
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
    if undo.chat then SetChat(undo.chat) end
    if undo.layout then UndoLayout(undo.layout) end
    for _, option in ipairs(undo.options or {}) do SetOption(nil, option[1], option[2]) end
end
