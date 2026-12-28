-------------------------------------------------------------------------------
--  Rested XP of every character on every account, and whether they have the
--  Legacy perk Well Rested, which makes it grow faster and further.
--
--  Each character notes its own, here in AccountLinkDB, and the helper passes them
--  on to the other accounts:
--  rested = { ["First-Last"] = { class, level, maxed, xp, xpMax, rested, resting, rank, seen } }
--  rank is that of Well Rested, nil while it isn't known. seen is when it was noted.
-------------------------------------------------------------------------------
local _, ns = ...

local TREE, NODE = 1188, 110301 -- Well Rested in the Legacy tree
local RANKS, PER_RANK = 5, 0.04
local RATE = 0.05 / (8 * 3600) -- of a level per second, in an inn or city
local OUTSIDE = 0.25
local MOST = 1.5 -- levels
ns.WELL_RESTED_RANKS = RANKS

local leaving -- when logging out began

local function Secret(...)
    for i = 1, issecretvalue and select("#", ...) or 0 do
        if issecretvalue((select(i, ...))) then return true end
    end
    return false
end

-- Nil when the game doesn't say, which happens just after logging in
local function Rank()
    if not (C_Traits and C_Traits.GetConfigIDByTreeID and C_Traits.GetNodeInfo) then return end
    local ok, config = pcall(C_Traits.GetConfigIDByTreeID, TREE)
    if not ok or not config then return end
    local found, node = pcall(C_Traits.GetNodeInfo, config, NODE)
    if not found or type(node) ~= "table" or Secret(node.ID, node.activeRank) or node.ID ~= NODE then return end
    return tonumber(node.activeRank)
end

local function Record()
    local me = ns.character
    if not (me and ns.db and ns.db.rested) then return end
    -- While logging out the game says there's no rested XP, and no inn
    if leaving and GetTime() - leaving < 30 then return end
    local level, xp, xpMax, rested = UnitLevel("player"), UnitXP("player"), UnitXPMax("player"), GetXPExhaustion()
    local resting = IsResting()
    if Secret(level, xp, xpMax, rested, resting) or (xpMax or 0) <= 0 then return end
    local old = ns.db.rested[me]
    ns.db.rested[me] = { class = select(2, UnitClass("player")), level = level, xp = xp, xpMax = xpMax,
        maxed = level >= (GetMaxPlayerLevel and GetMaxPlayerLevel() or 60) or nil,
        rested = rested or 0, resting = resting and true or false,
        rank = Rank() or old and old.rank, seen = GetServerTime() }
end

-- What OneForAll noted for characters of this account that haven't been here since this came.
-- It leaves the rank out when it's 0, but also when it's unknown.
local function TakeOver()
    local theirs = type(OneForAllDB) == "table" and OneForAllDB.chars
    for _, c in pairs(type(theirs) == "table" and theirs or {}) do
        local name = type(c) == "table" and type(c.full) == "string" and c.full:gsub(" ", "-")
        if name and ns.owners[name] and ns.owners[name] == ns.db.account and not ns.db.rested[name]
            and type(c.lv) == "number" and type(c.seen) == "number" and type(c.xpMax) == "number" and c.xpMax > 0 then
            ns.db.rested[name] = { class = c.class, level = c.lv, xp = c.xp or 0, xpMax = c.xpMax,
                maxed = c.lv >= (c.maxLv or 60) or nil, rested = c.rested or 0, resting = c.resting and true or false,
                rank = c.restRank, seen = c.seen }
        end
    end
end

-- The rested XP now, the most there can be, and the seconds until then. It goes on growing
-- while a character is away, so that's an estimate. Nil at the highest level.
function ns.RestedNow(c, me)
    if c.maxed or (c.xpMax or 0) <= 0 then return end
    local perk = 1 + PER_RANK * (c.rank or 0)
    local most = math.max(c.xpMax * MOST * perk, c.rested)
    local rate = c.xpMax * RATE * perk * (c.resting and 1 or OUTSIDE)
    local now = c.rested
    if not me then now = now + rate * math.max(GetServerTime() - c.seen, 0) end
    now = math.min(now, most)
    return now, most, (most - now) / rate
end

-- { ["First-Last"] = what's noted }, for all accounts
function ns.CollectRested()
    Record()
    local found, owners = {}, ns.owners or {}
    for _, characters in pairs(ns.others and ns.others.rested or {}) do
        for key, c in pairs(characters) do found[key] = c end
    end
    for key, c in pairs(ns.db and ns.db.rested or {}) do
        -- One that isn't in there was deleted
        if owners[key] or key == ns.character then found[key] = c end
    end
    return found
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
local function Leave()
    leaving = nil
    Record()
    leaving = GetTime()
end
local function Stay() leaving = nil end
for _, name in ipairs({ "Logout", "Quit", "ForceQuit" }) do
    if type(_G[name]) == "function" then hooksecurefunc(name, Leave) end
end
if type(CancelLogout) == "function" then hooksecurefunc("CancelLogout", Stay) end

local ev = CreateFrame("Frame")
ev:RegisterEvent("PLAYER_LOGIN")
ev:SetScript("OnEvent", function(self, event)
    if event == "PLAYER_LOGIN" then
        ns.db.rested = ns.db.rested or {}
        TakeOver()
        C_Timer.After(5, Record) -- the Legacy tree isn't there at once
        for _, name in ipairs({ "PLAYER_XP_UPDATE", "PLAYER_LEVEL_UP", "UPDATE_EXHAUSTION", "PLAYER_UPDATE_RESTING",
            "TRAIT_CONFIG_UPDATED", "PLAYER_LOGOUT" }) do
            pcall(self.RegisterEvent, self, name) -- not every client has all of them
        end
    elseif event == "PLAYER_LOGOUT" then
        -- Too late for the rest, see Record
        local mine = ns.db.rested[ns.character]
        if mine then mine.seen = GetServerTime() end
    else
        Record()
    end
end)
