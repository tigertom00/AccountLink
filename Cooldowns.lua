-------------------------------------------------------------------------------
--  Titan Panel / LibDataBroker plugin with the profession cooldowns of every
--  character on every account.
--
--  Each character notes its own, here in AccountLinkDB, and the helper passes them
--  on to the other accounts:
--  cooldowns = { ["First-Last"] = { class, transmute = spell, ready = { [cooldown] = time } } }
--  A cooldown is a spell, or "transmute" for the transmutes that share one. A time
--  in the past, or 0, means it's ready.
-------------------------------------------------------------------------------
local _, ns = ...

local SHARED = { 17187, 17559, 17560, 17561, 17562, 17563, 17564, 17565, 17566, 22430, 1317279 }
-- Iron to Gold and Mithril to Truesilver (an hour each), Mooncloth, Dedicated Study
local SPELLS = { 11479, 11480, 18560, 1225469 }
local SALT_SHAKER, SALT_SPELL = 15846, 19566 -- the item has the cooldown
local WRAP = 2 ^ 32 / 1000 -- the game's clock starts again after 49.7 days

local cooldownOf = { [SALT_SPELL] = SALT_SPELL }
for _, spell in ipairs(SHARED) do cooldownOf[spell] = "transmute" end
for _, spell in ipairs(SPELLS) do cooldownOf[spell] = spell end

local broker, lastTransmute, waiting

local function Secret(...)
    for i = 1, issecretvalue and select("#", ...) or 0 do
        if issecretvalue((select(i, ...))) then return true end
    end
    return false
end

---------------------------------------------------------------------------
-- This character's own
---------------------------------------------------------------------------
-- When it's ready, 0 if it is now, or nil if the game won't say
local function ReadyAt(start, duration)
    if Secret(start, duration) then return end
    if not start or not duration or start == 0 or duration <= 2 then return 0 end -- 2: the global cooldown
    local now = GetTime()
    if start > now then start = start - WRAP end
    return math.floor(GetServerTime() + start + duration - now)
end

local function SpellReadyAt(spell)
    local info = C_Spell.GetSpellCooldown(spell)
    if Secret(info) then return end
    return ReadyAt(info and info.startTime, info and info.duration)
end

-- The Salt Shaker's, and whether the character has one. In a closed bank it can't be read.
local function ShakerReadyAt()
    if (C_Item.GetItemCount(SALT_SHAKER, true) or 0) == 0 then return nil, false end
    for bag = -1, 12 do
        for slot = 1, C_Container.GetContainerNumSlots(bag) or 0 do
            if C_Container.GetContainerItemID(bag, slot) == SALT_SHAKER then
                return ReadyAt(C_Container.GetContainerItemCooldown(bag, slot)), true
            end
        end
    end
    return nil, true
end

local function Record()
    local all, me = ns.db.cooldowns, ns.character
    local old = all[me] or { ready = {} }
    local ready, transmute, transmutes = {}, nil, 0
    local function Note(cooldown, at)
        at = at or old.ready[cooldown] -- can't be read now: keep what's there
        if at then ready[cooldown] = math.max(at, ready[cooldown] or 0) end
    end
    for spell, cooldown in pairs(cooldownOf) do
        if spell ~= SALT_SPELL and IsPlayerSpell(spell) then
            Note(cooldown, SpellReadyAt(spell))
            if cooldown == "transmute" then transmute, transmutes = spell, transmutes + 1 end
        end
    end
    local at, owned = ShakerReadyAt()
    if owned then Note(SALT_SPELL, at) end

    if not next(ready) then
        all[me] = nil
        return
    end
    -- Named after the last one made, or the only one known
    if transmutes ~= 1 then transmute = transmutes > 1 and (lastTransmute or old.transmute) or nil end
    all[me] = { class = select(2, UnitClass("player")), ready = ready, transmute = transmute }
end

-- What OneForAll noted for characters that haven't been here since this plugin came
local function TakeOver()
    local theirs = type(OneForAllDB) == "table" and OneForAllDB.profCD
    for _, c in pairs(type(theirs) == "table" and theirs or {}) do
        local name = type(c) == "table" and type(c.full) == "string" and c.full:gsub(" ", "-")
        if name and type(c.cds) == "table" and not ns.db.cooldowns[name] then
            local ready = {}
            for cooldown, at in pairs(c.cds) do
                if (cooldown == "transmute" or cooldownOf[cooldown] == cooldown) and type(at) == "number" then
                    ready[cooldown] = at
                end
            end
            if next(ready) then
                ns.db.cooldowns[name] = { class = c.class, ready = ready,
                    transmute = type(c.names) == "table" and c.names.transmute or nil }
            end
        end
    end
end

---------------------------------------------------------------------------
-- Everyone's
---------------------------------------------------------------------------
local function Name(cooldown, transmute)
    if cooldown == "transmute" then
        if not transmute then return "Transmute" end
        cooldown = transmute
    end
    return C_Spell.GetSpellName(cooldown) or "Spell " .. cooldown
end

local function Hidden(cooldown) return ns.db.hiddenCooldowns and ns.db.hiddenCooldowns[cooldown] end

-- { { key, name, class, account, mine, me, cooldown, title, left } }: this account's first, then by time left
function ns.CollectCooldowns()
    local list, owners, now = {}, ns.owners or {}, GetServerTime()
    local function Add(key, c, account, mine)
        for cooldown, at in pairs(c.ready or {}) do
            list[#list + 1] = { key = key, name = key:gsub("-", " "), class = c.class, account = account, mine = mine,
                me = key == ns.character, cooldown = cooldown, title = Name(cooldown, c.transmute), left = math.max(at - now, 0) }
        end
    end
    for key, c in pairs(ns.db and ns.db.cooldowns or {}) do
        -- One that isn't in there was deleted
        if owners[key] or key == ns.character or not next(owners) then
            Add(key, c, owners[key] or ns.db.account or "This account", true)
        end
    end
    for account, characters in pairs(ns.others and ns.others.cooldowns or {}) do
        for key, c in pairs(characters) do Add(key, c, account, false) end
    end
    table.sort(list, function(a, b)
        if a.mine ~= b.mine then return a.mine end
        if a.account ~= b.account then return a.account < b.account end
        if a.left ~= b.left then return a.left < b.left end
        if a.name ~= b.name then return a.name < b.name end
        return a.title < b.title
    end)
    return list
end

local function Left(seconds)
    local minutes = math.ceil(seconds / 60)
    if minutes >= 1440 then return ("%dd %dh"):format(math.floor(minutes / 1440), math.floor(minutes % 1440 / 60)) end
    if minutes >= 60 then return ("%dh %02dm"):format(math.floor(minutes / 60), minutes % 60) end
    return ("%dm"):format(minutes)
end
ns.TimeLeft = Left

local function FillTooltip(tt)
    tt:AddLine("Profession cooldowns")
    local account, shown, hidden
    for _, c in ipairs(ns.CollectCooldowns()) do
        if Hidden(c.cooldown) then
            hidden = true
        else
            if c.account ~= account then
                account = c.account
                tt:AddLine(" ")
                tt:AddLine(account, 1, 0.82, 0)
            end
            shown = true
            local color = RAID_CLASS_COLORS and RAID_CLASS_COLORS[c.class or ""]
            tt:AddDoubleLine("  " .. c.name .. (c.me and " |cffaaaaaa(you)|r" or "") .. "  |cffffffff" .. c.title .. "|r",
                c.left == 0 and "|cff33ff33Ready|r"
                    or Left(c.left) .. " |cffaaaaaa(" .. date("%a %H:%M", GetServerTime() + c.left) .. ")|r",
                color and color.r or 0.8, color and color.g or 0.8, color and color.b or 0.8, 1, 1, 1)
        end
    end
    tt:AddLine(" ")
    if not shown then
        tt:AddLine(hidden and "All of them are hidden." or "None yet. A character with a transmute, Mooncloth or another long "
            .. "cooldown appears after logging in on it once.", 0.8, 0.8, 0.8, true)
    end
    local s = ns.Status()
    if type(s) == "table" then
        tt:AddLine("Other accounts as of " .. date("%d.%m %H:%M", s.saved), 0.6, 0.6, 0.6)
    else
        tt:AddLine(s, 0.6, 0.6, 0.6, true)
    end
    tt:AddLine("|cffaaaaaaLeft-click: all characters|r")
    tt:AddLine("|cffaaaaaaRight-click: choose which to show|r")
end

local function ShowMenu(owner)
    if not (MenuUtil and MenuUtil.CreateContextMenu) then return end
    MenuUtil.CreateContextMenu(owner, function(_, root)
        root:CreateTitle("Show these cooldowns")
        local seen = {}
        for _, c in ipairs(ns.CollectCooldowns()) do
            local cooldown = c.cooldown
            if not seen[cooldown] then
                seen[cooldown] = true
                root:CreateCheckbox(cooldown == "transmute" and "Transmutes that share a cooldown" or c.title,
                    function() return not Hidden(cooldown) end,
                    function()
                        ns.db.hiddenCooldowns = ns.db.hiddenCooldowns or {}
                        ns.db.hiddenCooldowns[cooldown] = not Hidden(cooldown) or nil
                        ns.UpdateCooldowns()
                    end)
            end
        end
        root:CreateDivider()
        root:CreateButton("AccountLink options...", function() C_Timer.After(0, function() ns.ShowMenu(owner) end) end)
    end)
end

broker = LibStub and LibStub("LibDataBroker-1.1", true) and LibStub("LibDataBroker-1.1"):NewDataObject("AccountLink Cooldowns", {
    type = "data source",
    label = "Cooldowns",
    text = "--",
    icon = "Interface\\Icons\\Trade_Alchemy",
    OnTooltipShow = FillTooltip,
    OnClick = function(self, button)
        if not ns.db then return end
        GameTooltip:Hide()
        if button == "RightButton" then ShowMenu(self) else ns.ToggleCharacters() end
    end,
})

-- How long until the next one is ready, or "Ready" when none is left to wait for
function ns.UpdateCooldowns()
    if not broker then return end
    local ready, soonest
    for _, c in ipairs(ns.CollectCooldowns()) do
        if not Hidden(c.cooldown) then
            if c.left == 0 then ready = true else soonest = math.min(c.left, soonest or c.left) end
        end
    end
    broker.text = soonest and Left(soonest) or ready and "|cff33ff33Ready|r" or "--"
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
local LOGIN_DELAY = 5 -- the character's spells and cooldowns aren't all there at once

local function RecordSoon(delay)
    if waiting then return end
    waiting = true
    C_Timer.After(delay, function()
        waiting = nil
        if not ns.character then return end
        -- The game keeps cooldowns to itself in a fight; PLAYER_REGEN_ENABLED looks again
        if not InCombatLockdown() then Record() end
        if delay == LOGIN_DELAY and broker then broker.text = "" end -- so the text counts as new, see below
        ns.UpdateCooldowns()
    end)
end

local ev = CreateFrame("Frame")
-- Titan takes the text at PLAYER_LOGIN and then misses changes until it's done with
-- PLAYER_ENTERING_WORLD. So set it now, after AccountLink.lua's own PLAYER_LOGIN.
ev:RegisterEvent("PLAYER_LOGIN")
ev:SetScript("OnEvent", function(self, event, _, _, spell)
    if event == "PLAYER_LOGIN" then
        ns.db.cooldowns = ns.db.cooldowns or {}
        TakeOver()
        ns.UpdateCooldowns()
        RecordSoon(LOGIN_DELAY)
        C_Timer.NewTicker(30, ns.UpdateCooldowns)
        self:RegisterEvent("SPELLS_CHANGED")
        self:RegisterEvent("BANKFRAME_OPENED")
        self:RegisterEvent("PLAYER_REGEN_ENABLED")
        self:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "player")
    elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
        if Secret(spell) or not cooldownOf[spell] then return end
        if cooldownOf[spell] == "transmute" then lastTransmute = spell end
        RecordSoon(1)
    else
        RecordSoon(1)
    end
end)
