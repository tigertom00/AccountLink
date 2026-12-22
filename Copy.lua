-------------------------------------------------------------------------------
--  /alink copy: take over another character's settings for the addons you tick.
--  From one on this account it's only the game's own: addons share theirs already.
--
--  The helper puts every addon's saved data in AccountLink_Settings, which is only
--  loaded when the window opens. The swap happens while the interface reloads: this
--  file listens for PLAYER_LOGOUT last of all, after every addon has finished its
--  own saving, and puts the copied tables in place. The game then saves those, and
--  the addons start up with them as if they were their own.
--
--  AccountLinkSettings = {
--    accounts = { [account] = { saved, characters = { "First-Last", ... } } }
--      From another computer it's ["account (computer)"], with account and pc as well.
--    addons = { [title] = { {
--      folder, names, ownNames            saved variables, shared and per character
--      shared = { [account] = file }, own = { [account] = { ["First-Last"] = file } }
--    }, ... } }
--  }, where file = { digest, function that returns the variables }
--  and game, see Game.lua; computers and used, see Addons.lua; computer, see Computers.lua
-------------------------------------------------------------------------------
local _, ns = ...

local ROW, ROWS = 20, 16
local ACCENT = { 0.05, 0.82, 0.62 }
local WHITE = "Interface\\Buttons\\WHITE8X8"

local settings, win, list
local ticked = {}
local from -- { account, character }

local IsLoaded = C_AddOns and C_AddOns.IsAddOnLoaded or IsAddOnLoaded
local LoadAddOn = C_AddOns and C_AddOns.LoadAddOn or LoadAddOn

local function Spaced(name) return (name:gsub("%-", " ", 1)) end

local function Source()
    local pc = settings.accounts[from.account].pc
    return Spaced(from.character) .. (pc and " (" .. pc .. ")" or "")
end

---------------------------------------------------------------------------
-- What gets copied
---------------------------------------------------------------------------
-- AceDB and others name characters in their keys: "First Last - Realm"
local function Mentions(key, names)
    if type(key) ~= "string" then return false end
    for name in pairs(names) do
        local at, last = key:find(name, 1, true)
        -- A whole name, not a part of a longer one
        if at and not key:sub(at - 1, at - 1):find("%w") and not key:sub(last + 1, last + 1):find("%w") then return true end
    end
    return false
end

local function Names(character)
    return { [Spaced(character)] = true, [character] = true }
end

-- Profile lists: this character gets the profile the other one uses
local function FixProfiles(new, old, me, them, mine)
    local theirs
    for key, profile in pairs(new.profileKeys) do
        if Mentions(key, Names(them)) then theirs = { key, profile } break end
    end
    if not theirs then
        local first = them:match("^[^%-]+") -- addons that only see the first name
        for key, profile in pairs(new.profileKeys) do
            if type(key) == "string" and key:find(first .. " - ", 1, true) == 1 then theirs = { key, profile } break end
        end
    end
    if not theirs then return end
    local known, found = type(new.profiles) == "table" and new.profiles or {}, false
    local myFirst = me:match("^[^%-]+") .. " - "
    for key, profile in pairs(type(old) == "table" and type(old.profileKeys) == "table" and old.profileKeys or {}) do
        if Mentions(key, Names(me)) or (type(key) == "string" and key:find(myFirst, 1, true) == 1) then
            new.profileKeys[key], found = theirs[2], true
        elseif Mentions(key, mine) then
            new.profileKeys[key] = known[profile] and profile or theirs[2]
        end
    end
    if not found then
        local key = theirs[1]
        for spelled, replacement in pairs({ [Spaced(them)] = Spaced(me), [them] = me }) do
            local at, last = key:find(spelled, 1, true)
            if at then
                new.profileKeys[key:sub(1, at - 1) .. replacement .. key:sub(last + 1)] = theirs[2]
                break
            end
        end
    end
end

-- Keep what's stored under the names of this account's own characters
local function KeepOwn(new, old, mine, depth)
    for key, value in pairs(old) do
        if key ~= "profileKeys" then
            if Mentions(key, mine) then
                new[key] = value
            elseif depth > 1 and type(value) == "table" and type(new[key]) == "table" then
                KeepOwn(new[key], value, mine, depth - 1)
            end
        end
    end
end

local function Adjusted(new, old, me, them, mine)
    if type(new) ~= "table" then return new end
    if type(old) == "table" then KeepOwn(new, old, mine, 4) end
    if type(new.profileKeys) == "table" then FixProfiles(new, old, me, them, mine) end
    return new
end

-- Everything to swap in: { { name, value }, ... }
function ns.Collect(titles)
    local me, mine, swaps = ns.character, {}, {}
    local own = settings.accounts[ns.db.account]
    for _, character in ipairs(own and own.characters or {}) do
        mine[Spaced(character)], mine[character] = true, true
    end
    mine[Spaced(me)], mine[me] = true, true
    mine[UnitGUID("player") or me] = true
    -- The same account on another computer: its characters are saved there too, and that's
    -- what was asked for. Except for this one, if the settings of another were chosen.
    local source = settings.accounts[from.account]
    if source and source.pc and source.account == ns.db.account then
        for _, character in ipairs(source.characters) do
            if character ~= me or from.character == me then
                mine[Spaced(character)], mine[character] = nil, nil
            end
        end
        if from.character == me then mine[UnitGUID("player") or me] = nil end
    end

    local function Add(file, names)
        if not file then return end
        local values, seen = file[2](), {}
        for name, value in pairs(values) do
            seen[name] = true
            swaps[#swaps + 1] = { name, Adjusted(value, _G[name], me, from.character, mine) }
        end
        for _, name in ipairs(names) do
            if not seen[name] then swaps[#swaps + 1] = { name } end -- not used over there
        end
    end
    for _, title in ipairs(titles) do
        for _, part in ipairs(settings.addons[title]) do
            if IsLoaded(part.folder) then
                Add(part.shared[from.account], part.names)
                local characters = part.own[from.account]
                Add(characters and characters[from.character], part.ownNames)
            end
        end
    end
    return swaps
end

---------------------------------------------------------------------------
-- The swap
---------------------------------------------------------------------------
local function ReloadWith(swap)
    local last = CreateFrame("Frame")
    last:RegisterEvent("PLAYER_LOGOUT") -- registered last, so it runs last
    last:SetScript("OnEvent", swap)
    ReloadUI()
end

local function Copy(titles)
    local addons, pieces = {}, {}
    for _, title in ipairs(titles) do
        local piece = ns.GamePiece(title)
        if piece then pieces[#pieces + 1] = piece else addons[#addons + 1] = title end
    end
    local undo = { character = ns.character, titles = table.concat(titles, ", "), values = {} }
    -- The game's own settings can be changed right away
    local notes
    undo.game, notes = ns.CopyGame(pieces, settings.game, ns.db.account, ns.character, from.account, from.character)
    ns.db.undo = undo
    ReloadWith(function()
        local ok, swaps = pcall(ns.Collect, addons)
        if not ok then
            ns.db.done = "|cffff5555the addons weren't copied:|r " .. tostring(swaps)
            return
        end
        for _, swap in ipairs(swaps) do
            undo.values[#undo.values + 1] = { name = swap[1], value = _G[swap[1]] }
        end
        for _, swap in ipairs(swaps) do _G[swap[1]] = swap[2] end
        ns.db.done = ("copied from %s: %s.%s Not right? /alink undo"):format(Source(), undo.titles, notes)
    end)
end

ns.CopyNow = Copy

local function Undo()
    ns.UndoGame(ns.db.undo.game)
    ReloadWith(function()
        for _, old in ipairs(ns.db.undo.values) do _G[old.name] = old.value end
        ns.db.done = "back as it was: " .. ns.db.undo.titles
        ns.db.undo = nil
    end)
end

StaticPopupDialogs["ACCOUNTLINK_CONFIRM"] = {
    text = "%s",
    button1 = OKAY or "Okay",
    button2 = CANCEL or "Cancel",
    OnAccept = function(self, data)
        if InCombatLockdown() then
            ns.Print("not in combat")
            return
        end
        (data or self.data)()
    end,
    timeout = 0,
    whileDead = true,
    hideOnEscape = true,
    preferredIndex = 3,
}

local function Ask(text, action) StaticPopup_Show("ACCOUNTLINK_CONFIRM", text, nil, action) end
ns.Ask = Ask

function ns.AskUndo()
    local undo = ns.db.undo
    if not undo then
        ns.Print("there's nothing to undo")
    elseif undo.character ~= ns.character then
        ns.Print(("that copy was made on %s, so undo it there"):format(Spaced(undo.character)))
    else
        Ask(("Put back what you had before the last copy?\n\n%s\n\nChanges made since then are lost, and the interface reloads.")
            :format(undo.titles), Undo)
    end
end

local function AskCopy()
    local titles = {}
    for title in pairs(ticked) do titles[#titles + 1] = title end
    table.sort(titles)
    if #titles == 0 then
        ns.Print("tick what to copy first")
        return
    end
    local shown = #titles <= 8 and table.concat(titles, ", ") or ("%d addons"):format(#titles)
    Ask(("Copy from %s?\n\n%s\n\nAddons lose everything they saved on this account, including any progress they keep. "
        .. "Macros are added to yours, and replace those with the same name. Chat windows are replaced, and so is an Edit Mode layout with the same name. You can undo it once. The interface reloads.")
        :format(Source(), shown), function() Copy(titles) end)
end

---------------------------------------------------------------------------
-- The list
---------------------------------------------------------------------------
-- "different", "same", "off" (not loaded here), or nil if there's nothing over there
function ns.Compare(parts)
    local there, loaded, different = false, false, false
    for _, part in ipairs(parts) do
        local theirs, ours = part.shared[from.account], part.shared[ns.db.account]
        local characters, own = part.own[from.account], part.own[ns.db.account]
        local theirOwn, ourOwn = characters and characters[from.character], own and own[ns.character]
        if theirs or theirOwn then
            there = true
            if IsLoaded(part.folder) then
                loaded = true
                if (theirs and theirs[1] ~= (ours and ours[1])) or (theirOwn and theirOwn[1] ~= (ourOwn and ourOwn[1])) then
                    different = true
                end
            end
        end
    end
    if not there then return end
    return not loaded and "off" or different and "different" or "same"
end

local STATUS = {
    different = "|cffffd100different|r",
    same = "|cff888888same|r",
    off = "|cff555555not loaded on this character|r",
}

local function Refresh()
    local items = {}
    for title, parts in pairs(settings.addons) do
        local status = from.account ~= ns.db.account and ns.Compare(parts) or nil
        if status then items[#items + 1] = { title = title, status = status } end
        if status == nil or status == "off" then ticked[title] = nil end
    end
    table.sort(items, function(a, b) return a.title:lower() < b.title:lower() end)
    local game = ns.CompareGame(settings.game, ns.db.account, ns.character, from.account, from.character)
    for i = #game, 1, -1 do table.insert(items, 1, game[i]) end
    for title in pairs(ticked) do
        if not settings.addons[title] then
            local there = false
            for _, item in ipairs(game) do there = there or item.title == title end
            if not there then ticked[title] = nil end
        end
    end
    for _, item in ipairs(items) do
        item.dim, item.right, item.ticked = item.status == "off", STATUS[item.status], ticked[item.title] or false
    end
    list:SetItems(items)
    local _, count = ns.CompareAddons()
    win.addons:SetText(count and count > 0 and ("Addons (%d)..."):format(count) or "Addons...")
    if ns.RefreshAddons then ns.RefreshAddons() end
    win.source:SetText(("%s, saved %s"):format(Source(), date("%d.%m %H:%M", settings.accounts[from.account].saved)))
    win.undo:SetEnabled(ns.db.undo ~= nil)
end

function ns.CreateText(parent, font, justify)
    local fs = parent:CreateFontString(nil, "OVERLAY", font or "GameFontHighlightSmall")
    fs:SetJustifyH(justify or "LEFT")
    fs:SetWordWrap(false)
    return fs
end
local Text = ns.CreateText

-- A list with a scroll bar. Items are { title, right = text, dim, ticked }; ticked is nil without a box.
function ns.CreateList(parent, count, OnClick)
    local l = CreateFrame("Frame", nil, parent)
    l.items, l.offset, l.rows = {}, 0, {}
    l:SetHeight(count * ROW)
    l:EnableMouseWheel(true)
    local bar = CreateFrame("Slider", nil, l)
    bar:SetPoint("TOPRIGHT")
    bar:SetPoint("BOTTOMRIGHT")
    bar:SetWidth(8)
    bar:SetOrientation("VERTICAL")
    bar:SetThumbTexture(WHITE)
    bar:GetThumbTexture():SetSize(8, 36)
    bar:GetThumbTexture():SetVertexColor(ACCENT[1], ACCENT[2], ACCENT[3], 0.8)
    bar:SetMinMaxValues(0, 0)
    bar:SetValueStep(1)
    bar:SetObeyStepOnDrag(true)
    bar:SetValue(0)

    for i = 1, count do
        local row = CreateFrame("Button", nil, l)
        row:SetHeight(ROW)
        row:SetPoint("TOPLEFT", 0, -(i - 1) * ROW)
        row:SetPoint("RIGHT", bar, "LEFT", -4, 0)
        local hl = row:CreateTexture(nil, "HIGHLIGHT")
        hl:SetAllPoints()
        hl:SetColorTexture(1, 1, 1, 0.08)
        row.box = row:CreateTexture(nil, "ARTWORK")
        row.box:SetSize(16, 16)
        row.box:SetPoint("LEFT", 4, 0)
        row.name = Text(row)
        row.name:SetPoint("LEFT", 26, 0)
        row.name:SetWidth(200)
        row.right = Text(row, nil, "RIGHT")
        row.right:SetPoint("RIGHT", -4, 0)
        row:SetScript("OnClick", function(self)
            OnClick(self.item)
            l:Paint()
        end)
        l.rows[i] = row
    end

    function l:Paint()
        for i, row in ipairs(self.rows) do
            local item = self.items[i + self.offset]
            row.item = item
            row:SetShown(item ~= nil)
            if item then
                row.box:SetShown(item.ticked ~= nil)
                row.box:SetTexture(item.ticked and "Interface\\Buttons\\UI-CheckBox-Check" or "Interface\\Buttons\\UI-CheckBox-Up")
                row.box:SetAlpha(item.dim and 0.3 or 1)
                row.name:SetText(item.title)
                row.name:SetAlpha(item.dim and 0.4 or 1)
                row.right:SetText(item.right)
            end
        end
    end
    function l:SetItems(items)
        self.items = items
        local max = math.max(0, #items - count)
        self.offset = math.min(self.offset, max)
        bar:SetMinMaxValues(0, max)
        bar:SetValue(self.offset)
        bar:SetShown(max > 0)
        self:Paint()
    end
    bar:SetScript("OnValueChanged", function(_, value)
        value = math.floor(value + 0.5)
        if value == l.offset then return end
        l.offset = value
        l:Paint()
    end)
    l:SetScript("OnMouseWheel", function(_, delta) bar:SetValue(l.offset - delta * 3) end)
    return l
end

---------------------------------------------------------------------------
-- Window
---------------------------------------------------------------------------
local function PickSource(owner)
    MenuUtil.CreateContextMenu(owner, function(_, root)
        for account, info in pairs(settings.accounts) do
            local mine = account == ns.db.account
            if not mine or #info.characters > 1 then root:CreateTitle(mine and "This account (game settings only)" or account) end
            for _, character in ipairs(info.characters) do
                if not (mine and character == ns.character) then
                    root:CreateRadio(Spaced(character), function() return from.character == character and from.account == account end, function()
                        from = { account = account, character = character }
                        Refresh()
                    end)
                end
            end
        end
    end)
end

function ns.CreateButton(parent, text, width, onClick)
    local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
    b:SetSize(width, 24)
    b:SetText(text)
    b:SetScript("OnClick", onClick)
    return b
end

function ns.CreateWindow(name, title, width, height)
    local w = CreateFrame("Frame", name, UIParent, "BackdropTemplate")
    w:SetSize(width, height)
    w:SetPoint("CENTER")
    w:SetFrameStrata("HIGH")
    w:SetToplevel(true)
    w:SetClampedToScreen(true)
    w:SetMovable(true)
    w:EnableMouse(true)
    w:RegisterForDrag("LeftButton")
    w:SetScript("OnDragStart", w.StartMoving)
    w:SetScript("OnDragStop", w.StopMovingOrSizing)
    w:SetBackdrop({ bgFile = WHITE, edgeFile = WHITE, edgeSize = 1 })
    w:SetBackdropColor(0.04, 0.05, 0.06, 0.95)
    w:SetBackdropBorderColor(0, 0, 0, 1)
    w:Hide()
    table.insert(UISpecialFrames, name) -- Escape closes it

    local heading = Text(w, "GameFontNormalLarge")
    heading:SetPoint("TOPLEFT", 14, -12)
    heading:SetText(title)
    heading:SetTextColor(ACCENT[1], ACCENT[2], ACCENT[3])
    CreateFrame("Button", nil, w, "UIPanelCloseButton"):SetPoint("TOPRIGHT", -2, -2)
    return w
end

local function Build()
    win = ns.CreateWindow("AccountLinkCopy", "Copy settings", 460, 92 + ROWS * ROW + 76)
    local label = Text(win)
    label:SetPoint("TOPLEFT", 14, -48)
    label:SetText("From:")
    win.source = Text(win, "GameFontNormal")
    win.source:SetPoint("LEFT", label, "RIGHT", 6, 0)
    ns.CreateButton(win, "Change", 80, PickSource):SetPoint("TOPRIGHT", -14, -42)

    list = ns.CreateList(win, ROWS, function(item)
        if item.dim then return end
        item.ticked = not item.ticked
        ticked[item.title] = item.ticked or nil
    end)
    list:SetPoint("TOPLEFT", 14, -80)
    list:SetWidth(432)

    win.addons = ns.CreateButton(win, "Addons...", 150, function() ns.ToggleAddons() end)
    win.addons:SetPoint("BOTTOMLEFT", 14, 44)
    ns.CreateButton(win, "Computers...", 150, function() ns.ToggleComputers() end):SetPoint("BOTTOMRIGHT", -14, 44)
    ns.CreateButton(win, "Copy and reload", 150, AskCopy):SetPoint("BOTTOMLEFT", 14, 14)
    win.undo = ns.CreateButton(win, "Undo last copy", 150, ns.AskUndo)
    win.undo:SetPoint("BOTTOMRIGHT", -14, 14)
    win:SetScript("OnShow", Refresh)
end

-- What the helper wrote, and the character that's chosen
function ns.Chosen() return settings, from end

function ns.LoadSettings()
    if settings then return true end
    local loaded = LoadAddOn("AccountLink_Settings")
    settings = loaded and AccountLinkSettings or nil
    if not settings then
        ns.Print("the settings aren't there yet. Make sure the helper is running and up to date, then restart the game.")
        return false
    end
    return true
end

-- The character given, or else one on the other account that was saved last: this same
-- character if it's from another computer. With only one account, another character on it.
function ns.ChooseSource(account, character)
    if account then
        from = { account = account, character = character }
        return true
    end
    local newest
    for name, info in pairs(settings.accounts) do
        if name ~= ns.db.account and info.characters[1] and not (newest and newest >= info.saved) then
            newest = info.saved
            from = { account = name, character = info.characters[1] }
            for _, character in ipairs(info.characters) do
                if character == ns.character then from.character = character end
            end
        end
    end
    local own = settings.accounts[ns.db.account]
    for _, name in ipairs(not from and own and own.characters or {}) do
        if name ~= ns.character then
            from = { account = ns.db.account, character = name }
            break
        end
    end
    return from ~= nil
end

function ns.ToggleCopy()
    if win and win:IsShown() then
        win:Hide()
        return
    end
    if not ns.LoadSettings() then return end
    if not ns.db.account then
        ns.Print("this is a new character. Log out or /reload once so it's recognised.")
        return
    end
    if not from and not ns.ChooseSource() then
        ns.Print("no other character found so far.")
        return
    end
    if not win then Build() end
    win:Show()
end

-- After a reload from one of the other windows: carry on where you were
function ns.Reopen()
    local reopen = ns.db.reopen
    ns.db.reopen = nil
    if not reopen or not ns.LoadSettings() then return end
    local account = settings.accounts[reopen.account]
    for _, character in ipairs(account and account.characters or {}) do
        if character == reopen.character then ns.ChooseSource(reopen.account, character) end
    end
    if not (win and win:IsShown()) then ns.ToggleCopy() end
end
