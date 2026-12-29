-------------------------------------------------------------------------------
--  Minimap button and Titan Panel / LibDataBroker plugin.
--  Left-click: copy settings. Right-click: everything else.
-------------------------------------------------------------------------------
local _, ns = ...

local ICON = "Interface\\AddOns\\AccountLink\\media\\icon"

local function ShowMenu(owner)
    if not (MenuUtil and MenuUtil.CreateContextMenu) then
        ns.Print("menu not available on this client, see /alink help")
        return
    end
    local db = ns.db
    MenuUtil.CreateContextMenu(owner, function(_, root)
        root:CreateTitle("AccountLink")
        root:CreateButton("Characters...", ns.ToggleCharacters)
        root:CreateButton("Copy settings...", ns.ToggleCopy)
        root:CreateButton("Compare addons...", ns.ToggleAddons)
        root:CreateButton("Computers...", ns.ToggleComputers)
        if db.undo then root:CreateButton("Undo last copy...", ns.AskUndo) end
        root:CreateButton("Reload the interface", function() ReloadUI() end)
        root:CreateDivider()
        root:CreateTitle("Bring in from other accounts")
        for _, section in ipairs(ns.SECTION_ORDER) do
            root:CreateCheckbox(ns.SECTIONS[section], function() return not db.off[section] end, function() ns.Toggle(section) end)
        end
        root:CreateDivider()
        root:CreateCheckbox("Message at login", function() return not db.quiet end, function() db.quiet = not db.quiet or nil end)
        root:CreateCheckbox("Minimap button", function() return not db.hideButton end, ns.ToggleButton)
    end)
end

ns.ShowMenu = ShowMenu

local function FillTooltip(tt)
    tt:AddLine("AccountLink")
    local s = ns.Status()
    if type(s) == "string" then
        tt:AddLine(s, 0.8, 0.8, 0.8, true)
    else
        tt:AddDoubleLine("Other accounts saved", date("%d.%m %H:%M", s.saved), 0.8, 0.8, 0.8, 1, 1, 1)
        tt:AddDoubleLine("Characters", s.characters, 0.8, 0.8, 0.8, 1, 1, 1)
        if s.prices then tt:AddDoubleLine("New or changed prices", s.prices, 0.8, 0.8, 0.8, 1, 1, 1) end
    end
    if ns.db and ns.db.undo then
        tt:AddLine("Last copy: " .. ns.db.undo.titles, 0.6, 0.6, 0.6, true)
    end
    tt:AddLine(" ")
    tt:AddLine("|cffaaaaaaLeft-click: copy settings|r")
    tt:AddLine("|cffaaaaaaRight-click: options|r")
end

local function OnClick(self, button)
    if not ns.db then return end
    GameTooltip:Hide()
    if button == "RightButton" then ShowMenu(self) else ns.ToggleCopy() end
end

local LDB = LibStub and LibStub("LibDataBroker-1.1", true)
local broker = LDB and LDB:NewDataObject("AccountLink", {
    type = "data source",
    label = "AccountLink",
    text = "--",
    icon = ICON,
    OnTooltipShow = FillTooltip,
    OnClick = OnClick,
})

---------------------------------------------------------------------------
-- Minimap button
---------------------------------------------------------------------------
local button = CreateFrame("Button", "AccountLinkMinimapButton", Minimap)
button:SetSize(31, 31)
button:SetFrameStrata("MEDIUM")
button:SetFrameLevel(8)
button:RegisterForClicks("LeftButtonUp", "RightButtonUp")
button:RegisterForDrag("LeftButton")
button:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
local icon = button:CreateTexture(nil, "ARTWORK")
icon:SetSize(18, 18)
icon:SetPoint("CENTER", 0, 1)
icon:SetTexture(ICON)
icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
local ring = button:CreateTexture(nil, "OVERLAY")
ring:SetSize(53, 53)
ring:SetPoint("TOPLEFT")
ring:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")

local function Place()
    local angle = math.rad(ns.db and ns.db.buttonAngle or 200)
    local radius = (Minimap:GetWidth() or 140) / 2 + 5
    button:ClearAllPoints()
    button:SetPoint("CENTER", Minimap, "CENTER", math.cos(angle) * radius, math.sin(angle) * radius)
end

local function Follow()
    local x, y = Minimap:GetCenter()
    local scale = Minimap:GetEffectiveScale()
    local cx, cy = GetCursorPosition()
    ns.db.buttonAngle = math.deg(math.atan2(cy / scale - y, cx / scale - x))
    Place()
end
button:SetScript("OnDragStart", function(self) self:SetScript("OnUpdate", Follow) end)
button:SetScript("OnDragStop", function(self) self:SetScript("OnUpdate", nil) end)
button:SetScript("OnClick", OnClick)
button:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_LEFT")
    FillTooltip(GameTooltip)
    GameTooltip:Show()
end)
button:SetScript("OnLeave", function() GameTooltip:Hide() end)

function ns.ToggleButton()
    ns.db.hideButton = not ns.db.hideButton or nil
    button:SetShown(not ns.db.hideButton)
    if ns.db.hideButton then ns.Print("minimap button hidden. /alink button brings it back.") end
end

-- Called at login, and again when the data is in
function ns.UpdateButton()
    button:SetShown(not ns.db.hideButton)
    Place()
    local s = ns.Status()
    if broker then broker.text = type(s) == "table" and date("%H:%M", s.saved) or "--" end
end
