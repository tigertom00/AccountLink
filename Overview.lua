-------------------------------------------------------------------------------
--  /alink chars: every character on every account in one window, with what's known
--  about them: level, rested XP, gold, profession cooldowns, raids and the weekly
--  quest. Hover one for the details.
-------------------------------------------------------------------------------
local _, ns = ...

local GREEN, YELLOW, RED, GREY = "|cff33ff33", "|cffffd100", "|cffff5555", "|cff888888"
local NONE = GREY .. "--|r"
local ROWS = 18
local win, list

---------------------------------------------------------------------------
-- What's known
---------------------------------------------------------------------------
-- InstanceTimer only has first names. Which character of the account is it?
local function Find(chars, account, theirs)
    local found
    for _, class in ipairs({ false, true }) do -- by class too, if there's more than one
        local n = 0
        for key, c in pairs(chars) do
            if c.account == account and key:match("^[^-]+") == theirs.name and (not class or c.class == theirs.class) then
                found, n = c, n + 1
            end
        end
        if n == 1 then return found end
    end
end

local function AddInstances(chars, account, theirs)
    for guid, char in pairs(type(theirs) == "table" and type(theirs.chars) == "table" and theirs.chars or {}) do
        local c = guid == UnitGUID("player") and chars[ns.character] or Find(chars, account, char)
        if c then
            c.level = c.level or char.level
            c.raids = {}
            for _, raid in ipairs(char.raids or {}) do
                if (raid.reset or 0) > GetServerTime() then c.raids[#c.raids + 1] = raid end
            end
            c.weekly = char.weekly
        end
    end
end

-- { ["First-Last"] = { key, name, class, account, me, level, money, rested, cooldowns, raids, weekly } }
function ns.CollectCharacters()
    local chars, owners = {}, ns.owners or {}
    local function Get(key, class, account)
        local c = chars[key]
        if not c then
            c = { key = key, name = key:gsub("-", " "), account = owners[key] or account or "This account",
                me = key == ns.character, cooldowns = {} }
            chars[key] = c
        end
        c.class = c.class or class
        return c
    end
    for key, gold in pairs(ns.CollectGold()) do Get(key, gold.class, gold.account).money = gold.money end
    for key, rested in pairs(ns.CollectRested()) do
        local c = Get(key, rested.class, ns.db.account)
        c.rested, c.level = rested, rested.level
    end
    for _, cooldown in ipairs(ns.CollectCooldowns()) do
        if not (ns.db.hiddenCooldowns and ns.db.hiddenCooldowns[cooldown.cooldown]) then
            table.insert(Get(cooldown.key, cooldown.class, cooldown.account).cooldowns, cooldown)
        end
    end
    AddInstances(chars, ns.db.account, InstanceTimerDB)
    for account, theirs in pairs(ns.others and ns.others.instances or {}) do AddInstances(chars, account, theirs) end
    return chars
end

---------------------------------------------------------------------------
-- As text
---------------------------------------------------------------------------
local function Number(n)
    n = math.floor(n + 0.5)
    return BreakUpLargeNumbers and BreakUpLargeNumbers(n) or tostring(n)
end

local function RestedText(c)
    local r = c.rested
    if not r then return NONE end
    local now, most = ns.RestedNow(r, c.me)
    if not now then return GREY .. "max level|r" end
    local text = ("%d%%"):format(now / r.xpMax * 100 + 0.5)
    if now >= most then return GREEN .. text .. "|r" end
    return r.resting and text or text .. " " .. GREY .. "outside|r"
end

local function RankText(c)
    local rank = c.rested and c.rested.rank
    if not rank then return GREY .. "?|r" end
    local color = rank >= ns.WELL_RESTED_RANKS and GREEN or rank > 0 and YELLOW or RED
    if c.rested.maxed then color = GREY end -- no use to them any more
    return ("%s%d/%d|r"):format(color, rank, ns.WELL_RESTED_RANKS)
end

local function CooldownText(c)
    local ready, soonest = 0, nil
    for _, cooldown in ipairs(c.cooldowns) do
        if cooldown.left == 0 then ready = ready + 1 else soonest = math.min(cooldown.left, soonest or cooldown.left) end
    end
    if ready > 0 then return ("%s%d ready|r"):format(GREEN, ready) end
    return soonest and ns.TimeLeft(soonest) or NONE
end

local function RaidText(c)
    return c.raids and #c.raids > 0 and YELLOW .. #c.raids .. " saved|r" or NONE
end

local function WeeklyText(c)
    local week = C_DateAndTime and C_DateAndTime.GetWeeklyResetStartTime and C_DateAndTime.GetWeeklyResetStartTime()
    local w = c.weekly
    if not (w and week) then return NONE end
    if w.week == week and w.done then return GREEN .. "done|r" end
    if w.week ~= week or not w.accepted then return GREY .. "not started|r" end
    local n = 0
    for _, has in ipairs(w.items or {}) do if has then n = n + 1 end end
    return n == 3 and GREEN .. "hand in|r" or ("%s%d of 3|r"):format(YELLOW, n)
end

local function SeenText(c)
    if c.me then return GREEN .. "now|r" end
    return c.rested and date("%d.%m %H:%M", c.rested.seen) or NONE
end

local COLUMNS = {
    { "Character", 170 },
    { "Level", 46, function(c) return c.level or NONE end },
    { "Rested XP", 92, RestedText },
    { "Well Rested", 82, RankText },
    { "Gold", 130, function(c) return c.money and ns.Money(c.money) or NONE end },
    { "Cooldowns", 82, CooldownText },
    { "Raids", 66, RaidText },
    { "Weekly", 80, WeeklyText },
    { "Last seen", 84, SeenText },
}

-- The rows of the window, this account first and the highest level on top; and all the gold
function ns.OverviewItems()
    local accounts, byName, total = {}, {}, 0
    for _, c in pairs(ns.CollectCharacters()) do
        local account = byName[c.account]
        if not account then
            account = { name = c.account, money = 0 }
            byName[c.account] = account
            accounts[#accounts + 1] = account
        end
        account[#account + 1] = c
        account.mine = account.mine or c.me or false
        account.money = account.money + (c.money or 0)
        total = total + (c.money or 0)
    end
    table.sort(accounts, function(a, b)
        if a.mine ~= b.mine then return a.mine end
        return a.name < b.name
    end)
    local items = {}
    for _, account in ipairs(accounts) do
        table.sort(account, function(a, b)
            if (a.level or 0) ~= (b.level or 0) then return (a.level or 0) > (b.level or 0) end
            return a.name < b.name
        end)
        items[#items + 1] = { title = YELLOW .. account.name .. "|r", cells = { [5] = ns.Money(account.money) } }
        for _, c in ipairs(account) do
            local color = RAID_CLASS_COLORS and RAID_CLASS_COLORS[c.class or ""]
            local item = { character = c, cells = {},
                title = ("   |cff%02x%02x%02x%s|r"):format((color and color.r or 0.8) * 255, (color and color.g or 0.8) * 255,
                    (color and color.b or 0.8) * 255, c.name) }
            for i = 2, #COLUMNS do item.cells[i] = COLUMNS[i][3](c) end
            items[#items + 1] = item
        end
    end
    return items, total
end

function ns.CharacterTooltip(tt, c)
    local function Line(left, right) tt:AddDoubleLine(left, right, 0.8, 0.8, 0.8, 1, 1, 1) end
    local color = RAID_CLASS_COLORS and RAID_CLASS_COLORS[c.class or ""]
    tt:AddLine(c.name, color and color.r or 1, color and color.g or 1, color and color.b or 1)
    if c.level then Line("Level", c.level) end
    if c.money then Line("Gold", ns.Money(c.money)) end

    local r = c.rested
    if not r then
        tt:AddLine("Log in on this character once to see its rested XP.", 0.6, 0.6, 0.6, true)
    else
        local now, most, left = ns.RestedNow(r, c.me)
        if now then
            Line("XP this level", ("%s of %s"):format(Number(r.xp), Number(r.xpMax)))
            tt:AddLine(" ")
            Line(c.me and "Rested XP" or "Rested XP (estimate)", ("%s of %s"):format(Number(now), Number(most)))
            Line("The most it can be", ("%d%% of a level"):format(most / r.xpMax * 100 + 0.5))
            if now >= most then Line("Full", GREEN .. "yes|r")
            else Line(r.resting and "Full, resting here" or "Full, out here", "in " .. ns.TimeLeft(left)) end
            Line(c.me and "Now in" or "Left in", r.resting and "an inn or city" or RED .. "the open, four times slower|r")
            Line("Well Rested (Legacy)", RankText(c))
            if not r.rank then
                tt:AddLine("Not known yet: log in on this character once.", 0.6, 0.6, 0.6, true)
            elseif r.rank < ns.WELL_RESTED_RANKS then
                tt:AddLine("Each rank gives 4% more rested XP, faster and at most.", 0.6, 0.6, 0.6, true)
            end
        end
    end
    if #c.cooldowns > 0 then
        tt:AddLine(" ")
        tt:AddLine("Cooldowns", 1, 0.82, 0)
        for _, cooldown in ipairs(c.cooldowns) do
            Line("  " .. cooldown.title, cooldown.left == 0 and GREEN .. "Ready|r" or ns.TimeLeft(cooldown.left))
        end
    end
    if c.raids and #c.raids > 0 then
        tt:AddLine(" ")
        tt:AddLine("Raids", 1, 0.82, 0)
        for _, raid in ipairs(c.raids) do
            Line(("  %s (%d of %d)"):format(raid.name or "?", raid.killed or 0, raid.total or 0),
                "resets in " .. ns.TimeLeft(raid.reset - GetServerTime()))
        end
    end
end

---------------------------------------------------------------------------
-- Window
---------------------------------------------------------------------------
local function Refresh()
    if not (win and win:IsShown()) then return end
    local items, total = ns.OverviewItems()
    list:SetItems(items)
    win.total:SetText("Total  " .. ns.Money(total))
    local s = ns.Status()
    win.status:SetText(type(s) == "table" and "Other accounts as of " .. date("%d.%m %H:%M", s.saved) or s)
end

local function Build()
    local width = 0
    for _, column in ipairs(COLUMNS) do width = width + column[2] end
    win = ns.CreateWindow("AccountLinkCharacters", "Characters", width + 44, 66 + ROWS * 20 + 74)
    list = ns.CreateList(win, ROWS, function() end)
    list:SetPoint("TOPLEFT", 14, -66)
    list:SetWidth(width + 16)

    local x = 4
    for i, column in ipairs(COLUMNS) do
        local heading = ns.CreateText(win, "GameFontNormalSmall")
        heading:SetPoint("TOPLEFT", 14 + x, -46)
        heading:SetText(column[1])
        for _, row in ipairs(list.rows) do
            row.cells = row.cells or {}
            local cell = i == 1 and row.name or ns.CreateText(row)
            cell:ClearAllPoints()
            cell:SetPoint("LEFT", x, 0)
            cell:SetWidth(column[2] - 6)
            row.cells[i] = cell
        end
        x = x + column[2]
    end
    for _, row in ipairs(list.rows) do
        row:SetScript("OnEnter", function(self)
            if not (self.item and self.item.character) then return end
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            ns.CharacterTooltip(GameTooltip, self.item.character)
            GameTooltip:Show()
        end)
        row:SetScript("OnLeave", function() GameTooltip:Hide() end)
    end
    local Paint = list.Paint
    function list:Paint()
        Paint(self)
        for _, row in ipairs(self.rows) do
            for i = 2, #COLUMNS do row.cells[i]:SetText(row.item and row.item.cells[i] or "") end
        end
    end

    win.status = ns.CreateText(win)
    win.status:SetPoint("BOTTOMLEFT", 18, 48)
    win.total = ns.CreateText(win, nil, "RIGHT")
    win.total:SetPoint("BOTTOMRIGHT", -18, 48)
    ns.CreateButton(win, "Copy settings...", 150, function() ns.ToggleCopy() end):SetPoint("BOTTOMLEFT", 14, 14)
    ns.CreateButton(win, "Reload for the latest", 170, function() ReloadUI() end):SetPoint("BOTTOMRIGHT", -14, 14)
    C_Timer.NewTicker(30, Refresh)
end

function ns.ToggleCharacters()
    if not ns.db then return end
    if win and win:IsShown() then
        win:Hide()
        return
    end
    if not win then Build() end
    win:Show()
    Refresh()
end
