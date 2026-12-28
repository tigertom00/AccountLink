-------------------------------------------------------------------------------
--  AccountLink (WoW Forever)
--  Addons can't read another account's saved files. helper/account_link.py runs
--  outside the game, reads them whenever the game saves, and writes what each
--  account is missing to Data.lua. The game loads that on every login and /reload,
--  and this file hands it to the addons concerned.
--
--  ns.data[account] = {
--    accounts, saved, scanned   how many others, their last save and full scan
--    mine = { ["First-Last"] }  the characters of the account this block is for
--    prices = { [auction house] = { packed, ... } }
--    bagsync = { [realm] = { [name] = unit } }, syndicator = { [key] = character }
--    mail = { [name] = { ruleset, info } }
--    instances = { [account] = { runs, chars, weekly } }
--    cooldowns = { [account] = { ["First-Last"] = { class, transmute, ready } } }, see Cooldowns.lua
--    rested = { [account] = { ["First-Last"] = { level, rested, rank, ... } } }, see Rested.lua
--  }
--  A missing section means "couldn't be read": leave what's there alone.
-------------------------------------------------------------------------------
local ADDON, ns = ...
ns.data = {}

local PER_FRAME = 1000

local db, data
local report = {}

local SECTIONS = { prices = "Auctionator prices", bagsync = "BagSync", baganator = "Baganator", mail = "ForeverMail",
    instances = "InstanceTimer", cooldowns = "Profession cooldowns", rested = "Rested XP" }
local SECTION_ORDER = { "prices", "bagsync", "baganator", "mail", "instances", "cooldowns", "rested" }
ns.SECTIONS, ns.SECTION_ORDER = SECTIONS, SECTION_ORDER
local function Off(section) return db.off[section] end

local function Print(msg) print("|cff0cd29fAccountLink:|r " .. msg) end
ns.Print = Print

---------------------------------------------------------------------------
-- Auctionator
---------------------------------------------------------------------------
local function LastDay(item)
    local last = -1
    for day in pairs(item.h or {}) do last = math.max(last, tonumber(day) or -1) end
    return last
end

-- Both accounts' view of one item, following Auctionator's own SetPrice:
-- h = highest low price per day, l = lowest (only when below h), a = amount seen,
-- m = the current price. theirsNewer decides m when both last saw it the same day.
function ns.MergeItem(ours, theirs, theirsNewer)
    local ourDay, theirDay = LastDay(ours), LastDay(theirs)
    ours.h, ours.l = ours.h or {}, ours.l or {}
    local low = {}
    for day, price in pairs(ours.h) do low[day] = ours.l[day] or price end
    for day, price in pairs(theirs.h or {}) do
        local theirLow = theirs.l and theirs.l[day] or price
        low[day] = math.min(low[day] or theirLow, theirLow)
        ours.h[day] = math.max(ours.h[day] or price, price)
    end
    for day, price in pairs(low) do
        ours.l[day] = price < ours.h[day] and price or nil
    end
    if theirs.a then
        ours.a = ours.a or {}
        for day, n in pairs(theirs.a) do ours.a[day] = math.max(ours.a[day] or n, n) end
    end
    if theirDay > ourDay or (theirDay == ourDay and theirsNewer) then
        local changed = ours.m ~= theirs.m
        ours.m = theirs.m
        return changed
    end
    return false
end

local function LinkPrices()
    local prices = Auctionator and Auctionator.Database and Auctionator.Database.db
    local parts = data.prices and Auctionator and Auctionator.State and data.prices[Auctionator.State.CurrentRealm or ""]
    data.prices = nil
    if not parts or Off("prices") then return end
    if not (prices and C_EncodingUtil and C_EncodingUtil.DeserializeCBOR) then return end
    local theirsNewer = (data.scanned or 0) > (db.scanned or 0)
    local part, items, key = 1, nil, nil
    report.prices = 0

    local ticker
    ticker = C_Timer.NewTicker(0, function()
        for _ = 1, PER_FRAME do
            if not items then
                local packed = parts[part]
                if not packed then
                    ticker:Cancel()
                    ns.Finished()
                    return
                end
                local ok, result = pcall(C_EncodingUtil.DeserializeCBOR, packed)
                items, key = ok and type(result) == "table" and result or {}, nil
                part = part + 1
                if not ok then report.priceError = true end
                return -- unpacking is enough work for one frame
            end
            local item
            key, item = next(items, key)
            if key == nil then
                items = nil
            elseif type(item) == "table" then
                local ours = prices[key]
                if type(ours) ~= "table" then
                    prices[key] = item
                    report.prices = report.prices + 1
                elseif ns.MergeItem(ours, item, theirsNewer) then
                    report.prices = report.prices + 1
                end
            end
        end
    end)
    return true
end

---------------------------------------------------------------------------
-- BagSync and Syndicator (Baganator). The other accounts' characters are replaced
-- on every load. db.units and db.characters remember which ones were brought in,
-- so that one that's gone over there disappears here too.
---------------------------------------------------------------------------
local function LinkBagSync()
    if not (data.bagsync and type(BagSyncDB) == "table") then return end
    local new = Off("bagsync") and {} or data.bagsync
    for realm, names in pairs(db.units) do
        for name in pairs(names) do
            if BagSyncDB[realm] and not (new[realm] and new[realm][name]) then BagSyncDB[realm][name] = nil end
        end
    end
    wipe(db.units)
    for realm, units in pairs(new) do
        BagSyncDB[realm] = BagSyncDB[realm] or {}
        db.units[realm] = {}
        for name, unit in pairs(units) do
            BagSyncDB[realm][name] = unit
            db.units[realm][name] = true
        end
    end
end

local function LinkSyndicator()
    if not (data.syndicator and type(SYNDICATOR_DATA) == "table" and SYNDICATOR_DATA.Characters) then return end
    local new = Off("baganator") and {} or data.syndicator
    local characters, summaries = SYNDICATOR_DATA.Characters, SYNDICATOR_SUMMARIES and SYNDICATOR_SUMMARIES.Characters
    for name in pairs(db.characters) do
        if not new[name] and characters[name] then
            local details = characters[name].details
            local realm = summaries and summaries.ByRealm[details.realmNormalized]
            if realm then realm[details.character] = nil end
            characters[name] = nil
        end
    end
    wipe(db.characters)
    for name, character in pairs(new) do
        local old = characters[name]
        if old and old.details and old.details.show then
            character.details.show = old.details.show -- hidden here by you
        end
        characters[name] = character
        if summaries then summaries.Pending[name] = 1 end -- count all its items again
        db.characters[name] = true
    end
end

---------------------------------------------------------------------------
-- ForeverMail: My Characters and the names it suggests while you type. Added on
-- top instead of saved in its own list, as that one also marks mail as instant,
-- and items sent between accounts take an hour.
---------------------------------------------------------------------------
local function Ruleset()
    local Active, Rule = C_GameRules and C_GameRules.IsGameRuleActive, Enum.GameRule
    if not (Active and Rule and Rule.PvPRuleset) then return end
    local pvp, rp = Active(Rule.PvPRuleset), Active(Rule.RPRuleset)
    if pvp and rp then return "rppvp" elseif pvp then return "pvp" elseif rp then return "rp" end
    return Active(Rule.HardcoreRuleset) and "hc" or "pve"
end

local function LinkMail()
    local send = ForeverMail and ForeverMail.modules and ForeverMail.modules.Send
    if not (data.mail and send and send.GetRecipientList) or Off("mail") then return end
    local here, names = Ruleset(), {}
    for name, c in pairs(data.mail) do
        if not (here and c.ruleset) or here == c.ruleset then names[name] = c.info end
    end

    local GetRecipientList = send.GetRecipientList
    function send:GetRecipientList(kind, ...)
        local list = GetRecipientList(self, kind, ...)
        if kind ~= "own" or type(list) ~= "table" then return list end
        local seen = {}
        for _, name in ipairs(list) do seen[name] = true end
        for name in pairs(names) do
            if not seen[name] then list[#list + 1] = name end
        end
        table.sort(list, function(a, b) return a:lower() < b:lower() end)
        return list
    end

    local GetKnownCharacterInfo = send.GetKnownCharacterInfo
    if GetKnownCharacterInfo then
        function send:GetKnownCharacterInfo(name, ...)
            return GetKnownCharacterInfo(self, name, ...) or names[name]
        end
    end

    local GetAutocompleteRecipients = send.GetAutocompleteRecipients
    if GetAutocompleteRecipients then
        function send:GetAutocompleteRecipients(query, ...)
            local list = GetAutocompleteRecipients(self, query, ...)
            local profile = ForeverMailDB and ForeverMailDB.profile
            local sources = profile and profile.autocompleteSources
            query = strlower(strtrim(query or ""))
            if query == "" or (type(sources) == "table" and sources.own == false) then return list end
            local entries = {}
            for _, entry in ipairs(list) do entries[entry.name:lower()] = entry end
            for name in pairs(names) do
                local at = name:lower():find(query, 1, true)
                local entry = entries[name:lower()]
                if entry then
                    entry.source, entry.priority = "own", 1
                elseif at then
                    list[#list + 1] = { name = name, source = "own", priority = 1, prefix = at == 1 and 0 or 1 }
                end
            end
            table.sort(list, function(a, b)
                if a.prefix ~= b.prefix then return a.prefix < b.prefix end
                if a.priority ~= b.priority then return a.priority < b.priority end
                return a.name:lower() < b.name:lower()
            end)
            return list
        end
    end
end

---------------------------------------------------------------------------
-- InstanceTimer: runs, raid lockouts and the weekly quest. It keeps them apart
-- from its own and doesn't save them.
---------------------------------------------------------------------------
local function LinkInstances()
    if not (data.instances and InstanceTimer_SetOtherAccounts) or Off("instances") then return end
    InstanceTimer_SetOtherAccounts(data.instances)
end

---------------------------------------------------------------------------
-- Start
---------------------------------------------------------------------------
-- { accounts, characters, saved, prices }, or a text that says why there's nothing
function ns.Status()
    if not data then
        return next(ns.data) and "This is a new character. Log out or /reload once so it's recognised."
            or "No data yet. Run the helper (see the README in the AccountLink folder), then restart the game."
    end
    if data.accounts == 0 then return "Only one account found on this computer so far." end
    return { accounts = data.accounts, characters = report.characters, saved = data.saved, prices = report.prices }
end

function ns.Report()
    local s = ns.Status()
    if type(s) == "string" then
        Print(s)
        return
    end
    local text = ("%d characters from %d other account%s, saved %s"):format(
        s.characters, s.accounts, s.accounts == 1 and "" or "s", date("%d.%m %H:%M", s.saved))
    if s.prices then text = text .. (", %d new or changed prices"):format(s.prices) end
    if report.priceError then text = text .. " |cffff5555(some prices couldn't be read)|r" end
    Print(text)
end

-- Which account is this? By character, or by what was found last time for a new one.
local function FindData()
    local name, surname = UnitName("player")
    if type(surname) == "string" and surname ~= "" then name = name .. "-" .. surname end
    ns.character = name
    for account, block in pairs(ns.data) do
        if block.mine[name] then
            db.account = account
            return block
        end
    end
    return db.account and ns.data[db.account]
end

local function CountCharacters()
    local seen, n = {}, 0
    local function Add(name)
        if name and not seen[name] then seen[name], n = true, n + 1 end
    end
    for _, units in pairs(data.bagsync or {}) do for name in pairs(units) do Add(name) end end
    if n == 0 then for _, c in pairs(data.syndicator or {}) do Add(c.details.character) end end
    if n == 0 then for name in pairs(data.mail or {}) do Add(name) end end
    return n
end

function ns.Finished()
    ns.UpdateButton()
    if not db.quiet then ns.Report() end
end

local function Start()
    data = FindData()
    ns.owners = {} -- character -> account, for the gold plugin
    for account, block in pairs(ns.data) do
        for name in pairs(block.mine) do ns.owners[name] = account end
    end
    if not data then
        ns.Report()
        return
    end
    ns.data = {} -- the rest is for the other accounts
    report.characters = CountCharacters()
    ns.others = { bagsync = data.bagsync, syndicator = data.syndicator,
        cooldowns = not Off("cooldowns") and data.cooldowns or nil,
        rested = not Off("rested") and data.rested or nil,
        instances = not Off("instances") and data.instances or nil }
    for _, link in ipairs({ LinkBagSync, LinkSyndicator, LinkMail, LinkInstances }) do
        xpcall(link, CallErrorHandler or print)
    end
    if Auctionator and Auctionator.API and Auctionator.API.v1.RegisterForDBUpdate then
        pcall(Auctionator.API.v1.RegisterForDBUpdate, ADDON, function() db.scanned = GetServerTime() end)
    end
    -- Auctionator unpacks its own prices at login; give it a moment
    C_Timer.After(2, function()
        if not LinkPrices() then ns.Finished() end
    end)
end

local ev = CreateFrame("Frame")
ev:RegisterEvent("PLAYER_LOGIN")
ev:SetScript("OnEvent", function()
    AccountLinkDB = AccountLinkDB or {}
    db = AccountLinkDB
    ns.db = db
    if db.done then -- what a copy or undo did just before this reload
        Print(db.done)
        db.done = nil
    end
    for _, name in ipairs({ "units", "characters", "off" }) do db[name] = db[name] or {} end
    Start()
    ns.UpdateButton()
    ns.UpdateGold()
    if db.reopen then C_Timer.After(1, ns.Reopen) end
    if db.link then ns.ReportLink() end
end)

function ns.Toggle(section)
    db.off[section] = not db.off[section] or nil
    Print(("%s: %s after the next /reload"):format(SECTIONS[section], db.off[section] and "off" or "on"))
end

SLASH_ACCOUNTLINK1 = "/alink"
SLASH_ACCOUNTLINK2 = "/accountlink"
SlashCmdList.ACCOUNTLINK = function(msg)
    msg = strlower(strtrim(msg or ""))
    if msg == "" then
        ns.Report()
    elseif msg == "chars" or msg == "characters" then
        ns.ToggleCharacters()
    elseif msg == "copy" then
        ns.ToggleCopy()
    elseif msg == "addons" then
        ns.ToggleAddons()
    elseif msg == "computers" then
        ns.ToggleComputers()
    elseif msg == "undo" then
        ns.AskUndo()
    elseif msg == "quiet" then
        db.quiet = not db.quiet or nil
        Print(db.quiet and "no message at login any more" or "message at login is back")
    elseif SECTIONS[msg] then
        ns.Toggle(msg)
    elseif msg == "button" then
        ns.ToggleButton()
    else
        Print("/alink (status) | chars (everyone in one window) | copy (another character's settings) | addons (compare them) | computers (share between them) | undo | button (minimap) | quiet | prices | bagsync | baganator | mail | instances | cooldowns | rested (turn each on or off)")
    end
end
