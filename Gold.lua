-------------------------------------------------------------------------------
--  Titan Panel / LibDataBroker plugin with this character's gold. Its tooltip
--  lists every character on every account.
--
--  The gold is what Syndicator (Baganator) and BagSync recorded: in their own
--  data for this account, and in what the helper passed on for the others.
-------------------------------------------------------------------------------
local _, ns = ...

local LDB = LibStub and LibStub("LibDataBroker-1.1", true)
local broker

local function Money(copper)
    local g, s, c = math.floor(copper / 10000), math.floor(copper % 10000 / 100), copper % 100
    local gold = BreakUpLargeNumbers and BreakUpLargeNumbers(g) or tostring(g)
    if g > 0 then return ("|cffffd700%sg|r |cffc7c7cf%02ds|r |cffeda55f%02dc|r"):format(gold, s, c) end
    if s > 0 then return ("|cffc7c7cf%ds|r |cffeda55f%02dc|r"):format(s, c) end
    return ("|cffeda55f%dc|r"):format(c)
end

ns.Money = Money

-- { [character] = { name, class, money, account } }, with "First-Last" as in ns.owners.
-- Characters that aren't in there are deleted, or from the beta.
function ns.CollectGold()
    local owners, found, first = ns.owners or {}, {}, {}
    for key in pairs(owners) do
        local name = key:match("^[^-]+")
        first[name] = first[name] == nil and key or false -- false: more than one has this first name
    end
    local function Add(name, class, money)
        if type(name) ~= "string" or type(money) ~= "number" then return end
        local key = name:gsub(" ", "-")
        if not owners[key] then key = first[key] end -- BagSync sometimes has only the first name
        if key then
            found[key] = { name = key:gsub("-", " "), class = class, money = money, account = owners[key] }
        end
    end
    local function BagSync(realms)
        for realm, units in pairs(type(realms) == "table" and realms or {}) do
            if type(realm) == "string" and realm:find("^Forever ") and type(units) == "table" then
                for name, unit in pairs(units) do
                    if type(unit) == "table" then Add(name, unit.class, unit.money) end
                end
            end
        end
    end
    local function Syndicator(characters)
        for _, c in pairs(type(characters) == "table" and characters or {}) do
            local d = type(c) == "table" and c.details
            if type(d) == "table" then Add(d.character, d.className, c.money) end
        end
    end
    -- Later ones win: Syndicator has full names, and the helper's data is the latest
    local others = ns.others or {}
    BagSync(BagSyncDB)
    Syndicator(SYNDICATOR_DATA and SYNDICATOR_DATA.Characters)
    BagSync(others.bagsync)
    Syndicator(others.syndicator)

    local me = ns.character
    if me then
        found[me] = { name = me:gsub("-", " "), class = select(2, UnitClass("player")), money = GetMoney(),
            account = owners[me] or ns.db and ns.db.account or "This account", me = true }
    end
    return found
end

-- The accounts, this one first: { { name, total, characters, mine } }, and the total
local function Accounts()
    local list, byName, total = {}, {}, 0
    for _, c in pairs(ns.CollectGold()) do
        local account = byName[c.account]
        if not account then
            account = { name = c.account, total = 0 }
            byName[c.account] = account
            list[#list + 1] = account
        end
        account[#account + 1] = c
        account.total = account.total + c.money
        account.mine = account.mine or c.me
        total = total + c.money
    end
    table.sort(list, function(a, b)
        if a.mine ~= b.mine then return a.mine == true end
        return a.name < b.name
    end)
    for _, account in ipairs(list) do
        table.sort(account, function(a, b)
            if a.money ~= b.money then return a.money > b.money end
            return a.name < b.name
        end)
    end
    return list, total
end

-- Since logging in on this character; a /reload goes on with the same session.
-- AccountLinkDB.goldSession = { character, gold, start }
local function StartSession(reloading)
    local s = ns.db and ns.db.goldSession
    if not ns.db or (reloading and s and s.character == ns.character) then return end
    ns.db.goldSession = { character = ns.character, gold = GetMoney(), start = GetServerTime() }
end

local function AddSession(tt)
    local s = ns.db and ns.db.goldSession
    if not s then return end
    local change = GetMoney() - s.gold
    local hours = math.max(GetServerTime() - s.start, 60) / 3600
    local word, r, g, b = "Earned", 0.2, 1, 0.2
    if change < 0 then word, r, g, b = "Lost", 1, 0.33, 0.33 end
    change = math.abs(change)
    tt:AddLine(" ")
    tt:AddLine("This session", 1, 0.82, 0)
    tt:AddDoubleLine("  Starting gold", Money(s.gold), 0.8, 0.8, 0.8, 1, 1, 1)
    tt:AddDoubleLine("  " .. word, Money(change), r, g, b, 1, 1, 1)
    tt:AddDoubleLine("  " .. word .. " per hour", Money(math.floor(change / hours)), r, g, b, 1, 1, 1)
end

local function FillTooltip(tt)
    tt:AddLine("Gold")
    local list, total = Accounts()
    for _, account in ipairs(list) do
        tt:AddLine(" ")
        tt:AddDoubleLine(account.name, Money(account.total), 1, 0.82, 0, 1, 1, 1)
        for _, c in ipairs(account) do
            local color = RAID_CLASS_COLORS and RAID_CLASS_COLORS[c.class or ""]
            tt:AddDoubleLine("  " .. c.name .. (c.me and " |cffaaaaaa(you)|r" or ""), Money(c.money),
                color and color.r or 0.8, color and color.g or 0.8, color and color.b or 0.8, 1, 1, 1)
        end
    end
    tt:AddLine(" ")
    tt:AddDoubleLine("Total", Money(total), 0.2, 1, 0.2, 1, 1, 1)
    AddSession(tt)
    tt:AddLine(" ")
    local s = ns.Status()
    if type(s) == "table" then
        tt:AddLine("Other accounts as of " .. date("%d.%m %H:%M", s.saved), 0.6, 0.6, 0.6)
    else
        tt:AddLine(s, 0.6, 0.6, 0.6, true)
    end
    if not (BagSyncDB or SYNDICATOR_DATA) then
        tt:AddLine("Other characters need Baganator or BagSync, which record their gold.", 0.6, 0.6, 0.6, true)
    end
    tt:AddLine("|cffaaaaaaLeft-click: all characters|r")
    tt:AddLine("|cffaaaaaaRight-click: AccountLink options|r")
end

broker = LDB and LDB:NewDataObject("AccountLink Gold", {
    type = "data source",
    label = "Gold",
    text = "--",
    icon = "Interface\\Icons\\INV_Misc_Coin_01",
    OnTooltipShow = FillTooltip,
    OnClick = function(self, button)
        if not ns.db then return end
        GameTooltip:Hide()
        if button == "RightButton" then ns.ShowMenu(self) else ns.ToggleCharacters() end
    end,
})

function ns.UpdateGold()
    if broker then broker.text = Money(GetMoney()) end
end

local ev = CreateFrame("Frame")
ev:RegisterEvent("PLAYER_MONEY")
ev:RegisterEvent("PLAYER_ENTERING_WORLD")
ev:SetScript("OnEvent", function(_, event, login, reloading)
    -- Both are false when only changing zones
    if event == "PLAYER_ENTERING_WORLD" and (login or reloading) then StartSession(reloading) end
    ns.UpdateGold()
end)
