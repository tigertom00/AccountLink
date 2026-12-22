-------------------------------------------------------------------------------
--  Which addons the character chosen in /alink copy uses, next to this one's.
--  Settings can only be copied for an addon that's loaded, so turning it on comes
--  first. Missing ones get a link, as an addon can't download anything.
--
--  AccountLinkSettings.computers = { [computer, "" is this one] = { [folder] = { title, version, url } } }
--  AccountLinkSettings.used = { [account] = { ["First-Last"] = { [folder] = true if it's on, false if it's off, nil if that isn't known } } }
-------------------------------------------------------------------------------
local _, ns = ...

local ORDER = { on = 1, missing = 2, restart = 3, off = 4, version = 5 }
local RIGHT = {
    on = "|cffffd100on there, off here|r",
    off = "|cffffd100off there, on here|r",
    missing = "|cffff5555not installed here|r - click for a link",
    restart = "installed, but restart the game first",
}
local ROWS = 14
local win, list, shownFor
local ticks = {}

local function Me() return UnitGUID("player") end
local function IsOn(folder) return (C_AddOns.GetAddOnEnableState(folder, Me()) or 0) > 0 end

function ns.AddonLink(info)
    if info.url ~= "" then return info.url end
    return "https://www.curseforge.com/wow/search?search=" .. info.title:gsub("[^%w]", function(c) return ("%%%02X"):format(c:byte()) end)
end

-- The differences, and how many there are not counting versions. Nil if it isn't known.
function ns.CompareAddons()
    local settings, from = ns.Chosen()
    local used = settings and from and settings.used and settings.used[from.account]
    local theirs = used and used[from.character]
    if not theirs then return end
    local here = settings.computers[""] or {}
    local there = settings.computers[settings.accounts[from.account].pc or ""] or {}
    local items, count = {}, 0
    local function Add(kind, folder, info, right)
        items[#items + 1] = { kind = kind, folder = folder, info = info, title = info.title, right = right or RIGHT[kind] }
        if kind ~= "version" then count = count + 1 end
    end
    for folder, info in pairs(there) do
        if not C_AddOns.DoesAddOnExist(folder) then
            if theirs[folder] then Add(here[folder] and "restart" or "missing", folder, info) end
        elseif theirs[folder] and not IsOn(folder) then
            Add("on", folder, info)
        elseif theirs[folder] == false and IsOn(folder) then
            Add("off", folder, info)
        elseif theirs[folder] and here[folder] and here[folder].version ~= info.version then
            Add("version", folder, info, ("|cff888888%s there, %s here|r"):format(info.version, here[folder].version))
        end
    end
    for folder, info in pairs(here) do
        if not there[folder] and C_AddOns.DoesAddOnExist(folder) and IsOn(folder) then Add("off", folder, info) end
    end
    table.sort(items, function(a, b)
        if a.kind ~= b.kind then return ORDER[a.kind] < ORDER[b.kind] end
        if a.title ~= b.title then return a.title:lower() < b.title:lower() end
        return a.folder < b.folder
    end)
    return items, count
end

---------------------------------------------------------------------------
-- Turning them on and off, for this character only
---------------------------------------------------------------------------
local function Set(folder, on)
    if folder == "AccountLink" or not C_AddOns.DoesAddOnExist(folder) then return end
    if on then C_AddOns.EnableAddOn(folder, Me()) else C_AddOns.DisableAddOn(folder, Me()) end
end

local function Reload()
    if C_AddOns.SaveAddOns then C_AddOns.SaveAddOns() end
    local _, from = ns.Chosen()
    if from then ns.db.reopen = { account = from.account, character = from.character } end
    ReloadUI()
end

function ns.ApplyAddons(changes)
    ns.db.addonsBefore = ns.db.addonsBefore or {}
    local before = ns.db.addonsBefore[ns.character] or {}
    ns.db.addonsBefore[ns.character] = before
    for folder, on in pairs(changes) do
        if before[folder] == nil then before[folder] = IsOn(folder) end -- as it was the first time
        Set(folder, on)
    end
    Reload()
end

function ns.PutBackAddons()
    local all = ns.db.addonsBefore
    local before = all and all[ns.character]
    if not before then return end
    for folder, on in pairs(before) do Set(folder, on) end
    all[ns.character] = nil
    Reload()
end

local function AskApply()
    local changes, on, off = {}, 0, 0
    for _, item in ipairs(list.items) do
        if item.ticked then
            changes[item.folder] = item.kind == "on"
            if item.kind == "on" then on = on + 1 else off = off + 1 end
        end
    end
    if on + off == 0 then
        ns.Print("tick what to turn on or off first")
        return
    end
    ns.Ask(("Turn on %d and turn off %d addons, for this character only?\n\nThe interface reloads."):format(on, off),
        function() ns.ApplyAddons(changes) end)
end

---------------------------------------------------------------------------
-- Window
---------------------------------------------------------------------------
local function EditBox(popup) return popup.GetEditBox and popup:GetEditBox() or popup.EditBox or popup.editBox end

StaticPopupDialogs["ACCOUNTLINK_LINK"] = {
    text = "Where to get %s. Copy the address with Ctrl+C, and restart the game once it's installed.",
    button1 = CLOSE or "Close",
    hasEditBox = true,
    editBoxWidth = 320,
    OnShow = function(self, data)
        local box = EditBox(self)
        box:SetText(data or self.data or "")
        box:HighlightText()
        box:SetFocus()
    end,
    EditBoxOnEscapePressed = function(self) self:GetParent():Hide() end,
    EditBoxOnEnterPressed = function(self) self:GetParent():Hide() end,
    timeout = 0,
    whileDead = true,
    hideOnEscape = true,
    preferredIndex = 3,
}

local function OnClick(item)
    if item.kind == "missing" then
        StaticPopup_Show("ACCOUNTLINK_LINK", item.title, nil, ns.AddonLink(item.info))
    elseif item.ticked ~= nil then
        item.ticked = not item.ticked
        ticks[item.folder] = item.ticked
    end
end

-- Also called when another character is chosen
function ns.RefreshAddons()
    if not (win and win:IsShown()) then return end
    local settings, from = ns.Chosen()
    local key = from.account .. "\0" .. from.character
    if key ~= shownFor then shownFor, ticks = key, {} end
    local items = ns.CompareAddons()
    for _, item in ipairs(items or {}) do
        if item.kind == "on" or item.kind == "off" then
            item.ticked = ticks[item.folder]
            if item.ticked == nil then item.ticked = item.kind == "on" end
        end
    end
    list:SetItems(items or {})
    local pc = settings.accounts[from.account].pc
    local name = from.character:gsub("%-", " ", 1) .. (pc and " (" .. pc .. ")" or "")
    win.source:SetText(not items and "It isn't known which addons " .. name .. " uses"
        or #items == 0 and "The same addons as " .. name or "Compared with " .. name)
    win.back:SetEnabled(ns.db.addonsBefore ~= nil and ns.db.addonsBefore[ns.character] ~= nil)
end

function ns.ToggleAddons()
    if win and win:IsShown() then
        win:Hide()
        return
    end
    if not ns.LoadSettings() then return end
    local _, from = ns.Chosen()
    if not from and not ns.ChooseSource() then
        ns.Print("no other character found so far.")
        return
    end
    if not win then
        win = ns.CreateWindow("AccountLinkAddons", "Addons", 500, 76 + ROWS * 20 + 46)
        win.source = ns.CreateText(win, "GameFontNormal")
        win.source:SetPoint("TOPLEFT", 14, -42)
        list = ns.CreateList(win, ROWS, OnClick)
        list:SetPoint("TOPLEFT", 14, -66)
        list:SetWidth(472)
        ns.CreateButton(win, "Apply and reload", 150, AskApply):SetPoint("BOTTOMLEFT", 14, 14)
        win.back = ns.CreateButton(win, "Put back", 150, function()
            ns.Ask("Turn the addons on and off as they were before?\n\nThe interface reloads.", ns.PutBackAddons)
        end)
        win.back:SetPoint("BOTTOMRIGHT", -14, 14)
    end
    win:Show()
    ns.RefreshAddons()
end
