-------------------------------------------------------------------------------
--  /alink computers: the folder that settings are shared through, and the other
--  computers found in it. An addon can't touch files, so what's filled in here is
--  saved with the addon, and the helper picks it up after the reload.
--
--  AccountLinkSettings.computer = { name, own = the folder that's always there, folder = the linked
--    one, asked = the last request it handled, problem = what's wrong }
--  AccountLinkDB.link = { folder, name, at }
-------------------------------------------------------------------------------
local _, ns = ...

local ROWS = 5
local win, list

local function Plain(text) return (text:gsub("|", "||")) end

function ns.OtherComputers()
    local settings, saved, items = ns.Chosen(), {}, {}
    for _, info in pairs(settings.accounts) do
        if info.pc then saved[info.pc] = math.max(saved[info.pc] or 0, info.saved) end
    end
    for pc, at in pairs(saved) do items[#items + 1] = { title = pc, right = "saved " .. date("%d.%m %H:%M", at) } end
    table.sort(items, function(a, b) return a.title < b.title end)
    return items
end

-- What the helper made of the last request
function ns.ComputerStatus()
    local settings = ns.Chosen()
    local computer = settings.computer
    if not computer then return "|cffff5555The helper is an older version. Restart it.|r" end
    if ns.db.link and ns.db.link.at > computer.asked then
        return "|cffffd100The helper hasn't picked this up yet. Wait 15 seconds and /reload.|r"
    end
    if computer.problem then return "|cffff5555" .. Plain(computer.problem) .. ".|r" end
    if computer.folder then return "Sharing through " .. Plain(computer.folder) end
    return "No synced folder yet. You can also copy the zip files by hand, in " .. Plain(computer.own)
end

function ns.AskHelper(folder, name)
    local settings = ns.Chosen()
    local last = settings and settings.computer and settings.computer.asked or 0
    ns.db.link = { folder = strtrim(folder), name = strtrim(name), at = math.max(GetServerTime(), last + 1) }
    ReloadUI()
end

-- After the reload: tell how it went, once the helper has had time for it
function ns.ReportLink()
    if not ns.db.link or ns.db.link.told then return end
    C_Timer.After(15, function()
        if not ns.LoadSettings() then return end
        ns.db.link.told = true
        ns.Print(ns.ComputerStatus())
    end)
end

local function Input(label, y, width)
    local text = ns.CreateText(win)
    text:SetPoint("TOPLEFT", 14, y - 5)
    text:SetText(label)
    local box = CreateFrame("EditBox", nil, win, "InputBoxTemplate")
    box:SetSize(width, 22)
    box:SetPoint("TOPLEFT", 130, y)
    box:SetAutoFocus(false)
    box:SetMaxLetters(400)
    box:SetScript("OnEscapePressed", box.ClearFocus)
    return box
end

local function Refresh()
    local computer = ns.Chosen().computer or { name = "", asked = 0 }
    local waiting = ns.db.link and ns.db.link.at > computer.asked and ns.db.link
    win.name:SetText(waiting and waiting.name or computer.name)
    win.folder:SetText(waiting and waiting.folder or computer.folder or "")
    win.folder:SetCursorPosition(0)
    win.status:SetText(ns.ComputerStatus())
    win.stop:SetEnabled(computer.folder ~= nil)
    local items = ns.OtherComputers()
    win.others:SetText(#items > 0 and "Other computers:" or "No other computers found yet. Link the same folder there too.")
    list:SetItems(items)
end

function ns.ToggleComputers()
    if win and win:IsShown() then
        win:Hide()
        return
    end
    if not ns.LoadSettings() then return end
    if not win then
        win = ns.CreateWindow("AccountLinkComputers", "Between computers", 500, 316)
        win.name = Input("This computer", -42, 160)
        win.folder = Input("Synced folder", -70, 350)
        local help = ns.CreateText(win)
        help:SetPoint("TOPLEFT", 130, -96)
        help:SetText("|cff888888The whole path of a folder that Nextcloud or the like syncs|r")
        win.status = ns.CreateText(win)
        win.status:SetPoint("TOPLEFT", 14, -118)
        win.status:SetSize(472, 38)
        win.status:SetWordWrap(true)
        win.others = ns.CreateText(win, "GameFontNormalSmall")
        win.others:SetPoint("TOPLEFT", 14, -160)
        list = ns.CreateList(win, ROWS, function() end)
        list:SetPoint("TOPLEFT", 14, -176)
        list:SetWidth(472)
        ns.CreateButton(win, "Save and reload", 150, function()
            ns.AskHelper(win.folder:GetText(), win.name:GetText())
        end):SetPoint("BOTTOMLEFT", 14, 10)
        win.stop = ns.CreateButton(win, "Stop syncing", 150, function() ns.AskHelper("", win.name:GetText()) end)
        win.stop:SetPoint("BOTTOMRIGHT", -14, 10)
    end
    win:Show()
    Refresh()
end
