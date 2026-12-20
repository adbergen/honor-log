-- HonorLog Probe
-- A kept debug aid. It records which PvP data WoW Forever actually gives
-- addons, so the tracking, rank and gear rounds can be designed on facts.
--
--   /honorlog probe          one-off snapshot into HonorLogDB.probe.snapshot
--   /honorlog probe on|off   arm / disarm passive event logging (persisted in
--                            HonorLogDB.probe.armed, ring buffer in .log)
--   /honorlog probe status   show what is armed and how much is stored
--   /honorlog probe clear    wipe the log and the scoreboard attempts
--   /honorlog probe guild    send ONE hidden test message to the guild's addon channel and record
--   /honorlog probe group    whether the client allows it and whether it comes back (group: the
--                            battleground, raid or party the player is in). Nothing is ever sent
--                            without one of these two commands.
--   /honorlog probe ui       record which of Blizzard's templates, atlases, fonts and helper functions
--                            this client has, and how it names the player (HonorLogDB.probe.ui). The
--                            readable UI source is incomplete, so the game itself is asked.
--
-- While armed it also records what the client lets an addon read for the 3.0 features, bounded:
--   * HonorLogDB.probe.widgets[mapID]  inside a battleground, on entering and on UPDATE_UI_WIDGET /
--     UPDATE_ALL_UI_WIDGETS: the widget sets (top centre, below minimap, power bar, objective tracker),
--     each widget's type and visualization-info getter, its first and last info, and a ring of 60 samples
--     (one per widget per 10 s, only when the info changed). Fields are { v, t } (value, type name).
--   * HonorLogDB.probe.nearby  ring of 150: for a player seen by NAME_PLATE_UNIT_ADDED, PLAYER_TARGET_CHANGED
--     or UPDATE_MOUSEOVER_UNIT, what UnitName, UnitLevel, UnitClass, UnitRace, UnitGUID, UnitIsEnemy,
--     UnitCanAttack, UnitFactionGroup, UnitIsPVP, GetGuildInfo and UnitIsDeadOrGhost return and whether each is
--     secret, whether a name plate frame exists, and (once a minute) the addon restriction states. One
--     sample per unit per 60 s (GUID, else name, else source). HonorLogDB.probe.nearbyStats counts the rest.
--   * HonorLogDB.probe.duels  ring of 50: DUEL_* events and the CHAT_MSG_SYSTEM lines that match the
--     client's own DUEL_* global strings (patterns built at run time); duelStats counts system messages,
--     duelStrings keeps the strings found.
--
-- While armed it also learns what quests pay (HonorLogDB.probe.quests): no data an
-- addon can read ahead of time says what a PvP quest rewards, so the offer is read
-- when a quest window opens and the real change in honor, rank points, marks and
-- money is measured when the quest is handed in.
--
-- Rules this file follows (Forever API docs, build 70888):
--   * A value that may be secret is checked with issecretvalue() before it is
--     compared, concatenated, indexed or stored; a secret is stored as the
--     string "<secret>". Every read runs under pcall and keeps the error text.
--   * A function or event the docs flag HasRestrictions is never called or
--     registered (calling one raises the "blocked from an action" popup). It is
--     recorded as "skipped: restricted" instead. That covers the combat log:
--     COMBAT_LOG_EVENT_UNFILTERED, COMBAT_LOG_EVENT, C_CombatLogSecure.*.
--   * Nothing here ever writes a secret into saved variables.

local ADDON_NAME, HonorLog = ...

local Probe = {}
HonorLog.Probe = Probe

local PREFIX = "|cff00ff00[HonorLog]|r "
local LOG_CAP = 400
local SECRET = "<secret>"
local SKIPPED = "skipped: restricted"

local HONOR_CURRENCY, RANK_POINTS_CURRENCY, RANK_CURRENCY = 1792, 3468, 3473
local RANK_FACTION = 2800
local CURRENCY_IDS = { HONOR_CURRENCY, RANK_POINTS_CURRENCY, RANK_CURRENCY }
local MARK_ITEMS = { WSG = 20558, AB = 20559, AV = 20560, DI = 274895 }

-- Events the docs list as unrestricted; the log is only as good as this list.
local EVENTS = {
    "CHAT_MSG_COMBAT_HONOR_GAIN",
    "CURRENCY_DISPLAY_UPDATE",
    "PVP_MATCH_ACTIVE",
    "PVP_MATCH_COMPLETE",
    "UPDATE_BATTLEFIELD_SCORE",
    "ADDON_RESTRICTION_STATE_CHANGED",
    "PLAYER_PVP_KILLS_CHANGED",
    "PLAYER_PVP_RANK_CHANGED",
    "MAJOR_FACTION_RENOWN_LEVEL_CHANGED",
    "CHAT_MSG_BG_SYSTEM_ALLIANCE",
    "CHAT_MSG_BG_SYSTEM_HORDE",
    "CHAT_MSG_BG_SYSTEM_NEUTRAL",
    "PLAYER_DEAD",
    "PARTY_KILL",
    "ZONE_CHANGED_NEW_AREA",
    "UPDATE_BATTLEFIELD_STATUS",
    "BAG_UPDATE_DELAYED",
    -- The client's own end-of-match reward report; may give each game's honor
    -- and rank points directly, without currency deltas.
    "POST_MATCH_CURRENCY_REWARD_UPDATE",
    "POST_MATCH_ITEM_REWARD_UPDATE",
    -- Quest windows and hand-ins, for the quest reward store.
    "QUEST_DETAIL",
    "QUEST_COMPLETE",
    "QUEST_TURNED_IN",
    -- Battleground widgets (UIWidgetManager), nearby players (NamePlate, Unit), duels (DuelInfo, ChatInfo).
    "PLAYER_ENTERING_WORLD",
    "UPDATE_UI_WIDGET",
    "UPDATE_ALL_UI_WIDGETS",
    "NAME_PLATE_UNIT_ADDED",
    "PLAYER_TARGET_CHANGED",
    "UPDATE_MOUSEOVER_UNIT",
    "DUEL_REQUESTED",
    "DUEL_TO_THE_DEATH_REQUESTED",
    "DUEL_INBOUNDS",
    "DUEL_OUTOFBOUNDS",
    "DUEL_FINISHED",
    "CHAT_MSG_SYSTEM",
}

-- Flagged HasRestrictions in the Forever docs. Never called, never registered.
local RESTRICTED_EVENTS = {
    COMBAT_LOG_EVENT_UNFILTERED = "C_CombatLog.CombatLogEventUnfiltered: HasRestrictions",
    COMBAT_LOG_EVENT = "C_CombatLog.CombatLogEvent: HasRestrictions",
}
local RESTRICTED_FUNCTIONS = {
    ["C_CombatLogSecure.GetCurrentEventInfo"] = "HasRestrictions",
    ["C_CombatLogSecure.GetCurrentEntryInfo"] = "HasRestrictions",
    ["CombatLogGetCurrentEventInfo"] = "deprecation alias of the restricted combat-log getter; not in the docs, not called",
}

-- The tables above, for a test to add an entry to.
Probe.restrictedEvents, Probe.restrictedFunctions = RESTRICTED_EVENTS, RESTRICTED_FUNCTIONS

local DEATH_RECAP_EVENTS = 3

local UPDATE_SCORE_THROTTLE = 2 -- seconds between logged UPDATE_BATTLEFIELD_SCORE entries
local SCOREBOARD_DELAYS = { 1, 3, 10 }
local SCOREBOARD_MAX_EVENT_ATTEMPTS = 20

local QUEST_CAP = 300    -- quest records kept
local QUEST_SETTLE = 1.5 -- seconds after a hand-in before the rewards are measured
local QUEST_WINDOW = 120 -- seconds a hand-in window's reading stays usable

local MESSAGE_PREFIX = "HonorLogProbe" -- addon-message prefix of the test (16 characters at most)
local MESSAGE_WAIT = 5                 -- seconds to wait for the message to come back
local MESSAGE_KEPT = 20                -- test records kept

local frame
local lastScoreLog = 0
local messageFrame, messageTest -- the listener, and the test waiting for its echo
local questBefore -- { id, gt, state }: the reading taken when a hand-in window opened
local watch -- the scoreboard watch in progress, nil when none

--------------------------------------------------------------------------------
-- Secret-safe helpers
--------------------------------------------------------------------------------

local function isSecret(v)
    if not issecretvalue then return false end
    local ok, secret = pcall(issecretvalue, v)
    return (not ok) or secret == true
end

-- A copy of v that is safe to store: scalars as they are, secrets as "<secret>",
-- tables copied to a limited depth and size, everything else as its type name.
local function safe(v, depth)
    depth = depth or 0
    if isSecret(v) then return SECRET end
    local t = type(v)
    if t == "string" or t == "number" or t == "boolean" then return v end
    if t == "nil" then return "<nil>" end
    if t == "table" then
        if depth >= 3 then return "<table>" end
        local out, n = {}, 0
        local ok, err = pcall(function()
            for k, val in pairs(v) do
                n = n + 1
                if n > 60 then out["<truncated>"] = true break end
                local key = (type(k) == "number" or type(k) == "string") and k or tostring(type(k))
                out[key] = safe(val, depth + 1)
            end
        end)
        if not ok then out["<error>"] = tostring(err) end
        return out
    end
    return "<" .. t .. ">"
end

-- Call fn(...) under pcall. Returns the sanitized result (one value as itself,
-- several as a list, none as "<nothing>") or "error: <text>".
local function read(fn, ...)
    if type(fn) ~= "function" then return "unavailable" end
    local res = { pcall(fn, ...) }
    if not res[1] then return "error: " .. tostring(res[2]) end
    local n = #res
    if n == 1 then return "<nothing>" end
    if n == 2 then return safe(res[2]) end
    local out = {}
    for i = 2, n do out[i - 1] = safe(res[i]) end
    return out
end

local function nsFunc(ns, name)
    local t = _G[ns]
    if type(t) == "table" and type(t[name]) == "function" then return t[name] end
end

local function readNs(ns, name, ...)
    local fn = nsFunc(ns, name)
    if not fn then return "unavailable" end
    return read(fn, ...)
end

local function readGlobal(name, ...)
    return read(_G[name], ...)
end

local function db()
    HonorLogDB = HonorLogDB or {}
    HonorLogDB.probe = HonorLogDB.probe or {}
    local p = HonorLogDB.probe
    p.log = p.log or {}
    return p
end

local function say(msg)
    print(PREFIX .. msg)
end

--------------------------------------------------------------------------------
-- Snapshot
--------------------------------------------------------------------------------

local function markCounts()
    local counts = {}
    for bg, itemID in pairs(MARK_ITEMS) do
        counts[bg .. "_" .. itemID] = readNs("C_Item", "GetItemCount", itemID, true)
    end
    return counts
end

local function restrictionStates()
    local out = {}
    if not (C_RestrictedActions and C_RestrictedActions.GetAddOnRestrictionState) then
        return "unavailable"
    end
    local types = {}
    local enum = Enum and Enum.AddOnRestrictionType
    if type(enum) == "table" then
        for name, value in pairs(enum) do types[name] = value end
    else
        for i = 0, 5 do types["type" .. i] = i end
    end
    for name, value in pairs(types) do
        out[name] = {
            state = readNs("C_RestrictedActions", "GetAddOnRestrictionState", value),
            active = readNs("C_RestrictedActions", "IsAddOnRestrictionActive", value),
        }
    end
    return out
end

local function battlegroundList()
    local list = {}
    local count = readGlobal("GetNumBattlegroundTypes")
    local n = type(count) == "number" and count or 12
    for i = 1, n do
        local info = readNs("C_PvP", "GetBattlegroundInfo", i)
        if type(info) ~= "table" then
            if i == 1 then list[1] = info end
            break
        end
        list[i] = info
    end
    return { count = count, battlegrounds = list }
end

local function formatStrings()
    local out = {}
    local ok, err = pcall(function()
        for key, value in pairs(_G) do
            if type(key) == "string" and key:find("^COMBATLOG_HONOR") then
                out[key] = safe(value)
            end
        end
    end)
    if not ok then out["<error>"] = tostring(err) end
    return out
end

local function renownRewards()
    local rewards = {}
    for level = 1, 14 do
        rewards[level] = readNs("C_MajorFactions", "GetRenownRewardsForLevel", RANK_FACTION, level)
    end
    return rewards
end

local function currencies()
    local out = {}
    for _, id in ipairs(CURRENCY_IDS) do
        out[tostring(id)] = readNs("C_CurrencyInfo", "GetCurrencyInfo", id)
    end
    return out
end

local function playerInfo()
    return {
        faction = readGlobal("UnitFactionGroup", "player"),
        level = readGlobal("UnitLevel", "player"),
        instance = readGlobal("GetInstanceInfo"),
        build = readGlobal("GetBuildInfo"),
        matchActive = readNs("C_PvP", "IsMatchActive"),
        matchComplete = readNs("C_PvP", "IsMatchComplete"),
        matchState = readNs("C_PvP", "GetActiveMatchState"),
        isBattleground = readNs("C_PvP", "IsBattleground"),
        isPVPMap = readNs("C_PvP", "IsPVPMap"),
    }
end

function Probe:TakeSnapshot()
    local snap = {
        t = time(),
        gt = GetTime(),
        player = playerInfo(),
        battlegrounds = battlegroundList(),
        faction2800 = {
            progression = readNs("C_MajorFactions", "GetMajorFactionProgressionInfo", RANK_FACTION),
            data = readNs("C_MajorFactions", "GetMajorFactionData", RANK_FACTION),
            rewards = renownRewards(),
        },
        currencies = currencies(),
        season = {
            displaySeasonID = readNs("C_SeasonInfo", "GetCurrentDisplaySeasonID"),
            displaySeasonExpansion = readNs("C_SeasonInfo", "GetCurrentDisplaySeasonExpansion"),
            secondsUntilPVPSeasonEnd = readNs("C_SeasonInfo", "GetTimeUntilCurrentPVPSeasonEnd"),
        },
        pvpStats = {
            session = readGlobal("GetPVPSessionStats"),
            lifetime = readGlobal("GetPVPLifetimeStats"),
            yesterday = readGlobal("GetPVPYesterdayStats"),
        },
        marks = markCounts(),
        honorFormatStrings = formatStrings(),
        addonRestrictions = restrictionStates(),
        -- Static, from the Forever docs: nothing below was called or registered.
        restrictedEvents = RESTRICTED_EVENTS,
        restrictedFunctions = RESTRICTED_FUNCTIONS,
        combatLog = {
            COMBAT_LOG_EVENT_UNFILTERED = SKIPPED,
            CombatLogGetCurrentEventInfo = SKIPPED,
        },
    }
    db().snapshot = snap
    return snap
end

--------------------------------------------------------------------------------
-- Scoreboard timing: when does the end-of-match scoreboard become readable?
--------------------------------------------------------------------------------

local function ownRow()
    if not (C_PvP and C_PvP.GetScoreInfoByPlayerGuid) then return nil, "unavailable" end
    local guid = UnitGUID and UnitGUID("player")
    if guid == nil or isSecret(guid) then return nil, "no readable player guid" end
    local ok, info = pcall(C_PvP.GetScoreInfoByPlayerGuid, guid)
    if not ok then return nil, "error: " .. tostring(info) end
    return info
end

-- One scoreboard read. Returns the record to store and whether it counts as
-- fully readable: a score count, the player's own row with a plain-number
-- honorGained, and the stat columns.
local function readScoreboard(label)
    local rec = { attempt = label, t = time(), gt = GetTime() }
    -- Ask the server for fresh score data first, as Blizzard's scoreboard does.
    -- Not in the docs (so not flagged restricted); pcall keeps it harmless.
    rec.requestScoreData = read(_G.RequestBattlefieldScoreData)
    local numScores = readGlobal("GetNumBattlefieldScores")
    rec.numScores = numScores

    local raw, why = ownRow()
    local ownReadable = false
    if raw ~= nil then
        rec.own = safe(raw)
        -- NeverSecret fields (name, faction, className) and numeric fields are
        -- reported separately: the docs promise the first group, not the second.
        local function fieldsReadable(fields)
            local ok, res = pcall(function()
                local all, any = true, false
                for _, f in ipairs(fields) do
                    local v = raw[f]
                    if isSecret(v) or v == nil then all = false else any = true end
                end
                return { all = all, any = any }
            end)
            return ok and res or ("error: " .. tostring(res))
        end
        rec.neverSecretFieldsReadable = fieldsReadable({ "name", "faction", "className" })
        rec.numericFieldsReadable = fieldsReadable({ "killingBlows", "honorableKills", "deaths", "honorGained" })
        local ok, honor = pcall(function() return raw.honorGained end)
        ownReadable = ok and not isSecret(honor) and type(honor) == "number"
    else
        rec.own = why or "<nil>"
    end

    rec.row1 = readNs("C_PvP", "GetScoreInfo", 1)
    rec.row2 = readNs("C_PvP", "GetScoreInfo", 2)
    local columns = readNs("C_PvP", "GetMatchPVPStatColumns")
    rec.columns = columns
    rec.winner = readNs("C_PvP", "GetActiveMatchWinner")
    rec.team = readGlobal("GetBattlefieldArenaFaction")
    rec.duration = readNs("C_PvP", "GetActiveMatchDuration")
    rec.matchComplete = readNs("C_PvP", "IsMatchComplete")
    rec.postMatchCurrency = readNs("C_PvP", "GetPostMatchCurrencyRewards")
    rec.postMatchItems = readNs("C_PvP", "GetPostMatchItemRewards")

    local scoresOK = type(numScores) == "number" and numScores > 0
    local columnsOK = type(columns) == "table"
    rec.readable = scoresOK and ownReadable and columnsOK or false
    return rec, rec.readable
end

local function recordAttempt(label)
    if not watch then return end
    local rec, readable = readScoreboard(label)
    local attempts = watch.record.attempts
    attempts[#attempts + 1] = rec
    if readable and not watch.record.firstReadable then
        watch.record.firstReadable = label
        watch.record.firstReadableGt = rec.gt
        watch.record.secondsAfterComplete = rec.gt - watch.record.gt
    end
end

function Probe:BeginScoreboardWatch(winner, duration)
    local p = db()
    p.scoreboard = p.scoreboard or {}
    local list = p.scoreboard
    local record = {
        t = time(),
        gt = GetTime(),
        winner = safe(winner),
        duration = safe(duration),
        attempts = {},
    }
    list[#list + 1] = record
    while #list > 10 do table.remove(list, 1) end
    watch = { record = record, eventAttempts = 0 }

    recordAttempt("immediate")
    for _, delay in ipairs(SCOREBOARD_DELAYS) do
        C_Timer.After(delay, function()
            if watch and watch.record == record then
                recordAttempt("after " .. delay .. "s")
            end
        end)
    end
end

--------------------------------------------------------------------------------
-- Passive logging
--------------------------------------------------------------------------------

local function push(event, ...)
    local log = db().log
    local entry = { t = time(), gt = GetTime(), event = event }
    local n = select("#", ...)
    if n > 0 then
        local args = {}
        for i = 1, n do args[i] = safe((select(i, ...))) end
        entry.args = args
    end
    log[#log + 1] = entry
    while #log > LOG_CAP do table.remove(log, 1) end
    return entry
end

-- The rank module saw a character hold a rank at or above a level gate while under its level, so the
-- gate does not hold for it. One log entry, only while the probe is armed.
function Probe:LogGateObservation(gateRank, gateLevel, level, rank)
    if not db().armed then return end
    push("RANK_GATE_DISPROVED", gateRank, gateLevel, level, rank)
end

-- A vendor window opened: could the addon read the NPC's GUID, and was a map position available?
-- One log entry, only while the probe is armed. loc is HonorLog:ReadVendorLocation().
function Probe:LogMerchantRead(loc)
    if not db().armed or type(loc) ~= "table" then return end
    local entry = push("MERCHANT_READ", loc.guidReadable == true, loc.positionAvailable == true)
    entry.npc, entry.map, entry.x, entry.y = loc.npc, loc.map, loc.x, loc.y
end

-- A game was recorded: the reputation read at its start and end, and the delta kept. One log entry,
-- only while the probe is armed.
function Probe:LogRepRead(bgType, startRep, endRep, rep)
    if not db().armed then return end
    local entry = push("REP_DELTA", bgType)
    entry.faction = (rep and rep.faction) or (startRep and startRep.faction)
    entry.startAmount = startRep and startRep.amount
    entry.endAmount = endRep and endRep.amount
    entry.gained = rep and rep.gained
    entry.readable = rep ~= nil
end

--------------------------------------------------------------------------------
-- Quest rewards
--------------------------------------------------------------------------------
-- Kept per quest id, outside the ring log, so a levelling session does not push the
-- battleground entries out. The old quest-window globals (GetQuestID, GetRewardMoney, ...)
-- are not in the docs, so not flagged restricted; every read runs under pcall.

local function plain(v)
    if type(v) == "number" then return v end
end

-- Honor, rank points (faction 2800's standing as one running total), money and marks, as plain
-- numbers where the client gives them.
-- The read itself is shared with the always-on quest store (Modules/Quests.lua); the marks keep the probe's
-- own keys ("WSG_20558").
local function questState()
    local s = HonorLog.Quests.ReadState()
    local marks = {}
    for bg, count in pairs(s.marks) do
        if MARK_ITEMS[bg] then marks[bg .. "_" .. MARK_ITEMS[bg]] = count end
    end
    return { honor = s.honor, rank = s.rank, money = s.money, marks = marks }
end

local function questItems(kind, countFn)
    local list = {}
    for i = 1, math.min(plain(readGlobal(countFn)) or 0, 10) do
        list[i] = readGlobal("GetQuestItemInfo", kind, i)
    end
    return list
end

-- What the open quest window offers.
local function questOffer(id)
    return {
        money = readGlobal("GetRewardMoney"),
        xp = readGlobal("GetRewardXP"),
        honor = readGlobal("GetRewardHonor"),
        items = questItems("reward", "GetNumQuestRewards"),
        choices = questItems("choice", "GetNumQuestChoices"),
        currencies = readNs("C_QuestInfoSystem", "GetQuestRewardCurrencies", id),
        factions = readNs("C_QuestOffer", "GetQuestOfferMajorFactionReputationRewards"),
    }
end

local function questRecord(id)
    local p = db()
    p.quests = p.quests or {}
    local rec = p.quests[id]
    if not rec then
        rec = { id = id, turnIns = 0 }
        p.quests[id] = rec
    end
    rec.t = time()
    return rec
end

-- Over the cap, the oldest records that never touched honor, rank points or marks go first.
local function trimQuests()
    local quests = db().quests
    local list = {}
    for _, rec in pairs(quests or {}) do list[#list + 1] = rec end
    if #list <= QUEST_CAP then return end
    table.sort(list, function(a, b)
        if (a.pvp == true) ~= (b.pvp == true) then return a.pvp ~= true end
        if (a.t or 0) ~= (b.t or 0) then return (a.t or 0) < (b.t or 0) end
        return a.id < b.id
    end)
    for i = 1, #list - QUEST_CAP do quests[list[i].id] = nil end
end

-- QUEST_DETAIL (a quest is offered) or QUEST_COMPLETE (its hand-in window is open).
local function onQuestWindow(event)
    local id = plain(readGlobal("GetQuestID"))
    if not id or id == 0 then return end
    local rec = questRecord(id)
    rec.title = readGlobal("GetTitleText")
    rec.offer = questOffer(id)
    rec.offerFrom = event
    local offer = rec.offer
    if (plain(offer.honor) or 0) > 0 or (type(offer.factions) == "table" and next(offer.factions) ~= nil) then
        rec.pvp = true
    end
    if event == "QUEST_COMPLETE" then
        questBefore = { id = id, gt = GetTime(), state = questState() }
    end
    trimQuests()
end

-- QUEST_TURNED_IN: compare the reading from the hand-in window with one taken a moment later.
-- A quest handed in without its window has nothing to compare against and is only counted.
local function onQuestTurnedIn(id, xp, money)
    if isSecret(id) or type(id) ~= "number" then return end
    local rec = questRecord(id)
    rec.turnIns = (rec.turnIns or 0) + 1
    local last = { t = time(), xp = safe(xp), money = safe(money), measured = false }
    rec.last = last
    local before
    if questBefore and questBefore.id == id and GetTime() - questBefore.gt <= QUEST_WINDOW then
        before = questBefore.state
    end
    questBefore = nil
    trimQuests()
    if not before then return end
    C_Timer.After(QUEST_SETTLE, function()
        local after = questState()
        local function change(key)
            if before[key] and after[key] then return after[key] - before[key] end
        end
        local marks = {}
        for key, count in pairs(after.marks) do
            local was = before.marks[key]
            if type(count) == "number" and type(was) == "number" and count ~= was then
                marks[key] = count - was
            end
        end
        last.honor, last.rank, last.moneyChange, last.marks = change("honor"), change("rank"), change("money"), marks
        last.measured = true
        if (last.honor or 0) ~= 0 or (last.rank or 0) ~= 0 or next(marks) ~= nil then rec.pvp = true end
    end)
end

--------------------------------------------------------------------------------
-- Addon messages: can copies of HonorLog talk to each other here?
--------------------------------------------------------------------------------
-- The guild ladder depends on it, and only the game can answer. One hidden message per command, to the
-- guild or to the player's group; the client plays a sender's own message back, so an echo within a few
-- seconds means it went out and can be read. The payload is the word "ping" and a clock value, nothing
-- about the player. C_ChatInfo.SendAddonMessage is not flagged HasRestrictions (SendChatMessage is).

local function messageChannel(which)
    if which == "guild" then
        if readGlobal("IsInGuild") ~= true then return nil, "You are not in a guild, so there is no guild channel to test." end
        return "GUILD"
    end
    if readGlobal("IsInGroup", 2) == true then return "INSTANCE_CHAT" end -- 2 = the instance group (battlegrounds)
    if readGlobal("IsInRaid") == true then return "RAID" end
    if readGlobal("IsInGroup") == true then return "PARTY" end
    return nil, "You are not in a group, so there is no group channel to test."
end

local function finishMessageTest()
    local test = messageTest
    if not test then return end
    messageTest = nil
    if messageFrame then messageFrame:UnregisterAllEvents() end
    local p = db()
    p.messaging = p.messaging or {}
    p.messaging[#p.messaging + 1] = test.record
    while #p.messaging > MESSAGE_KEPT do table.remove(p.messaging, 1) end
    local r = test.record
    local sentOK = r.sent == 0 or r.sent == true
    if r.echoed then
        say(string.format("Message test on %s: sent and received back after %.1f s. HonorLog can share on this channel here.", r.channel, r.echoDelay or 0))
    elseif sentOK then
        say(string.format("Message test on %s: the game accepted it, but nothing came back in %d seconds.", r.channel, MESSAGE_WAIT))
    else
        say(string.format("Message test on %s: the game refused it (result: %s).", r.channel, tostring(r.sent)))
    end
end

-- which: "guild" or "group". Sends one message and records what happened in HonorLogDB.probe.messaging.
function Probe:TestMessaging(which)
    if messageTest then
        say("A message test is still waiting for its echo.")
        return false
    end
    local chatType, why = messageChannel(which)
    if not chatType then
        say(why)
        return false
    end
    local record = { t = time(), channel = chatType, instance = readGlobal("GetInstanceInfo"), echoed = false }
    record.registered = readNs("C_ChatInfo", "RegisterAddonMessagePrefix", MESSAGE_PREFIX)
    messageFrame = messageFrame or CreateFrame("Frame")
    record.listening = pcall(messageFrame.RegisterEvent, messageFrame, "CHAT_MSG_ADDON") and true or false
    local payload = "ping " .. tostring(time())
    messageFrame:SetScript("OnEvent", function(_, _, prefix, text, channel, sender)
        local test = messageTest
        if not test then return end
        if isSecret(prefix) then
            test.record.prefixSecret = true
            return
        end
        if prefix ~= MESSAGE_PREFIX then return end
        test.record.echoed = true
        test.record.echoDelay = GetTime() - test.sentAt
        test.record.echoChannel = safe(channel)
        test.record.senderReadable = not isSecret(sender)
        test.record.textReadable = (not isSecret(text)) and text == test.payload
    end)
    messageTest = { record = record, payload = payload, sentAt = GetTime() }
    record.sent = readNs("C_ChatInfo", "SendAddonMessage", MESSAGE_PREFIX, payload, chatType)
    say("Sent one hidden test message on " .. chatType .. ". The result follows in " .. MESSAGE_WAIT .. " seconds.")
    C_Timer.After(MESSAGE_WAIT, finishMessageTest)
    return true
end

--------------------------------------------------------------------------------
-- UI audit: what does this client have to build a window from?
--------------------------------------------------------------------------------
-- Frames made here live under a hidden parent and stay hidden; nothing is shown or changed.

local UI_ATLASES = {
    "UI-Character-Info-Honor-Bar", "UI-Character-Info-Honor-Bar-BG-Glow", "UI-Character-Info-Honor-Bar-BG-Horde",
    "UI-Character-Info-Honor-Bar-BG-Alliance", "UI-Character-Info-Honor-RewardRing", "UI-Character-Info-Honor-LevelBG",
    "UI-Character-Info-Honor-Icon-Horde", "UI-Character-Info-Honor-Icon-Alliance", "UI-Character-Info-Honor-Icon-1",
    "UI-Character-Info-Honor-Icon-14", "UI-Character-Info-General-BG", "UI-Character-Info-Stat-BG",
    "UI-Character-Info-Stat-StoneBG3", "UI-Character-Info-GearSlot", "UI-Character-Info-Title",
    "common-framedivider", "common-insideframe", "pvpqueue-sidebar-honorbar-background",
    "pvpqueue-rewardring-black", "Waypoint-MapPin-Untracked", "UI-WorldMapArrow", "_honorsystem-bar-fill",
    "common-button-tertiary-normal", "ui-hud-minimap-addon-indicator",
}
local UI_TEMPLATES = {
    { "Frame", "PortraitFrameTemplate" }, { "Frame", "PortraitFrameBaseTemplate" }, { "Frame", "InsetFrameTemplate" },
    { "Frame", "NineSlicePanelTemplate" }, { "Frame", "TooltipBackdropTemplate" }, { "Frame", "WowScrollBoxList" },
    { "EventFrame", "MinimalScrollBar" }, { "Button", "UIPanelButtonTemplate" }, { "Button", "SharedButtonTemplate" },
    { "Button", "SharedButtonSmallTemplate" }, { "Button", "PanelTabButtonTemplate" },
    { "Button", "PanelTopTabButtonTemplate" }, { "Button", "UIPanelCloseButton" },
    { "Button", "UIPanelCloseButtonDefaultAnchors" }, { "Cooldown", "CooldownFrameTemplate" }, { "Cooldown" },
    { "StatusBar" }, { "ItemButton" },
    -- the Gear goals screen's scroll areas (UI/Kit.lua, Kit:ScrollArea): the new scroll frame, then the classic one
    { "ScrollFrame", "ScrollFrameTemplate" }, { "ScrollFrame", "UIPanelScrollFrameTemplate" },
}
local UI_FONTS = {
    "GameFontNormal", "GameFontNormalSmall", "GameFontNormalLarge", "GameFontNormalHuge", "GameFontNormalMed2",
    "GameFontNormalMed3", "GameFontHighlight", "GameFontHighlightSmall", "GameFontHighlightLarge",
    "GameFontHighlightHuge", "GameFontDisable", "GameFontDisableSmall", "Game15Font_o1",
}
local UI_GLOBALS = {
    "PanelTemplates_SelectTab", "PanelTemplates_DeselectTab", "PanelTemplates_TabResize", "PanelTemplates_SetNumTabs",
    "PanelTemplates_SetTab", "CooldownFrame_SetDisplayAsPercentage", "SetItemButtonQuality", "ScrollUtil",
    "CreateScrollBoxListLinearView", "NineSliceUtil", "ITEM_QUALITY_COLORS", "DressUpItemLink", "ChatEdit_InsertLink",
    "SetPortraitToTexture", "ShowUIPanel", "HideUIPanel", "Item", "MenuUtil", "Settings", "UIDropDownMenu_Initialize",
    "AddonCompartmentFrame", "WorldMapFrame", "GameTooltip", "UISpecialFrames",
}
local UI_MAP_METHODS = { "GetCanvas", "GetCanvasScale", "GetMapID", "SetMapID", "OnMapChanged", "OnCanvasScaleChanged", "OnCanvasSizeChanged" }
local UI_KEYS_KEPT = 40

-- The string keys a frame carries right after it is made: its template's children and mixin methods.
local function frameKeys(f)
    local parts, methods = {}, {}
    local ok = pcall(function()
        for k, v in pairs(f) do
            if type(k) == "string" then
                if type(v) == "function" then methods[#methods + 1] = k else parts[#parts + 1] = k end
            end
        end
    end)
    if not ok then return "unreadable", "unreadable" end
    table.sort(parts)
    table.sort(methods)
    while #parts > UI_KEYS_KEPT do parts[#parts] = nil end
    while #methods > UI_KEYS_KEPT do methods[#methods] = nil end
    return parts, methods
end

function Probe:AuditUI()
    local audit = { t = time(), build = readGlobal("GetBuildInfo") }
    local holder = CreateFrame("Frame")
    holder:Hide()

    -- Atlases, asked both ways.
    local scratch = holder:CreateTexture()
    audit.atlases = {}
    local found = 0
    for _, name in ipairs(UI_ATLASES) do
        local info = readNs("C_Texture", "GetAtlasInfo", name)
        local readBack = "unavailable"
        if type(scratch.GetAtlas) == "function" then
            local ok, got = pcall(function()
                scratch:SetAtlas(name)
                return scratch:GetAtlas()
            end)
            if ok then readBack = (got == name) else readBack = "error" end
        end
        local rec = { info = type(info) == "table", readBack = readBack }
        if type(info) == "table" then rec.width, rec.height, rec.file = info.width, info.height, info.file or info.filename end
        if rec.info or rec.readBack == true then found = found + 1 end
        audit.atlases[name] = rec
    end

    -- Templates: does CreateFrame take them, and what does the frame come with?
    audit.templates = {}
    local made = 0
    for _, pair in ipairs(UI_TEMPLATES) do
        local frameType, template = pair[1], pair[2]
        local ok, f = pcall(CreateFrame, frameType, nil, holder, template)
        local rec = { type = frameType, ok = ok and type(f) == "table" }
        if rec.ok then
            made = made + 1
            pcall(f.Hide, f)
            rec.regions, rec.children = safe(read(f.GetNumRegions, f)), safe(read(f.GetNumChildren, f))
            rec.width, rec.height = safe(read(f.GetWidth, f)), safe(read(f.GetHeight, f))
            rec.parts, rec.methods = frameKeys(f)
        else
            rec.error = tostring(f):sub(1, 160)
        end
        audit.templates[template or (frameType .. " (no template)")] = rec
    end

    audit.fonts = {}
    for _, name in ipairs(UI_FONTS) do
        local font = _G[name]
        audit.fonts[name] = type(font) == "table" and read(font.GetFont, font) or false
    end
    audit.globals = {}
    for _, name in ipairs(UI_GLOBALS) do audit.globals[name] = type(_G[name]) end
    audit.tooltipSetItemByID = type(GameTooltip) == "table" and type(GameTooltip.SetItemByID) or "no tooltip"

    audit.worldMap = {}
    local map = _G.WorldMapFrame
    if type(map) == "table" then
        for _, name in ipairs(UI_MAP_METHODS) do audit.worldMap[name] = type(map[name]) end
        audit.worldMap.ScrollContainerChild = type(map.ScrollContainer) == "table" and type(map.ScrollContainer.Child) or "none"
    end

    -- How the client names the player (Forever names have two words).
    audit.names = {
        UnitName = readGlobal("UnitName", "player"),
        UnitFullName = readGlobal("UnitFullName", "player"),
        UnitNameUnmodified = readGlobal("UnitNameUnmodified", "player"),
        GetUnitName = readGlobal("GetUnitName", "player", true),
        UnitPVPName = readGlobal("UnitPVPName", "player"),
        GetRealmName = readGlobal("GetRealmName"),
        GetNormalizedRealmName = readGlobal("GetNormalizedRealmName"),
    }
    audit.screen = {
        width = readGlobal("GetScreenWidth"), height = readGlobal("GetScreenHeight"),
        uiParentScale = read(UIParent.GetScale, UIParent), uiParentEffectiveScale = read(UIParent.GetEffectiveScale, UIParent),
        uiScale = readGlobal("GetCVar", "uiScale"), useUiScale = readGlobal("GetCVar", "useUiScale"),
    }
    local window = _G.HonorLogWindow
    if type(window) == "table" then
        audit.window = { chrome = window.honorLogChrome, width = read(window.GetWidth, window), height = read(window.GetHeight, window),
            scale = read(window.GetEffectiveScale, window) }
    end
    local kit = HonorLog.Kit
    if kit then
        audit.kit = { ringBar = kit:HasAtlas("UI-Character-Info-Honor-Bar"), ringBarOld = kit:HasAtlas("pvpqueue-sidebar-honorbar-background") }
    end

    db().ui = audit
    say(string.format("UI audit saved: %d of %d atlases found, %d of %d frame kinds made. /reload so it is written to disk.",
        found, #UI_ATLASES, made, #UI_TEMPLATES))
    return audit
end

--------------------------------------------------------------------------------
-- Battleground widgets, nearby players, duels
--------------------------------------------------------------------------------
-- What does the client let an addon read for a battleground box, a nearby-enemies list and duel tracking?
-- Everything below runs only while armed, reads under pcall, never stores a secret and never sends anything.
-- Every API call goes through call(), which refuses a function listed in RESTRICTED_FUNCTIONS and returns
-- "skipped: restricted" instead. None of the functions used here is flagged HasRestrictions in the docs
-- (UIWidgetManager, NamePlate, Unit, DuelInfo, ChatInfo); the list is the guard if a later build flags one.

local WIDGET_CAP = 60       -- samples kept per battleground map
local WIDGET_GAP = 10       -- seconds between two samples of one widget
local WIDGET_LIST_MAX = 40  -- widgets read per set
local NEARBY_CAP = 150      -- nearby-player samples kept
local NEARBY_GAP = 60       -- seconds between two samples of one unit (or of one source when the name is secret)
local NEARBY_SEEN_MAX = 500 -- remembered units before the table is reset
local RESTRICTION_GAP = 60  -- seconds between two reads of the addon restriction states
local DUEL_CAP = 50         -- duel records kept

-- Widget set getters (UIWidgetManagerDocumentation.lua); the first three are the sets the task names.
local WIDGET_SETS = {
    { "topCenter", "GetTopCenterWidgetSetID" },
    { "belowMinimap", "GetBelowMinimapWidgetSetID" },
    { "powerBar", "GetPowerBarWidgetSetID" },
    { "objectiveTracker", "GetObjectiveTrackerWidgetSetID" },
}

-- UIWidgetVisualizationType value -> { name, visualization-info getter } (UIWidgetManagerSharedDocumentation.lua
-- for the enum, UIWidgetManagerDocumentation.lua for the getter names, which are not uniform).
local WIDGET_TYPES = {
    [0] = { "IconAndText", "GetIconAndTextWidgetVisualizationInfo" },
    [1] = { "CaptureBar", "GetCaptureBarWidgetVisualizationInfo" },
    [2] = { "StatusBar", "GetStatusBarWidgetVisualizationInfo" },
    [3] = { "DoubleStatusBar", "GetDoubleStatusBarWidgetVisualizationInfo" },
    [4] = { "IconTextAndBackground", "GetIconTextAndBackgroundWidgetVisualizationInfo" },
    [5] = { "DoubleIconAndText", "GetDoubleIconAndTextWidgetVisualizationInfo" },
    [6] = { "StackedResourceTracker", "GetStackedResourceTrackerWidgetVisualizationInfo" },
    [7] = { "IconTextAndCurrencies", "GetIconTextAndCurrenciesWidgetVisualizationInfo" },
    [8] = { "TextWithState", "GetTextWithStateWidgetVisualizationInfo" },
    [9] = { "HorizontalCurrencies", "GetHorizontalCurrenciesWidgetVisualizationInfo" },
    [10] = { "BulletTextList", "GetBulletTextListWidgetVisualizationInfo" },
    [11] = { "ScenarioHeaderCurrenciesAndBackground", "GetScenarioHeaderCurrenciesAndBackgroundWidgetVisualizationInfo" },
    [12] = { "TextureAndText", "GetTextureAndTextVisualizationInfo" },
    [13] = { "SpellDisplay", "GetSpellDisplayVisualizationInfo" },
    [14] = { "DoubleStateIconRow", "GetDoubleStateIconRowVisualizationInfo" },
    [15] = { "TextureAndTextRow", "GetTextureAndTextRowVisualizationInfo" },
    [16] = { "ZoneControl", "GetZoneControlVisualizationInfo" },
    [17] = { "CaptureZone", "GetCaptureZoneVisualizationInfo" },
    [18] = { "TextureWithAnimation", "GetTextureWithAnimationVisualizationInfo" },
    [19] = { "DiscreteProgressSteps", "GetDiscreteProgressStepsVisualizationInfo" },
    [20] = { "ScenarioHeaderTimer", "GetScenarioHeaderTimerWidgetVisualizationInfo" },
    [21] = { "TextColumnRow", "GetTextColumnRowVisualizationInfo" },
    [22] = { "Spacer", "GetSpacerVisualizationInfo" },
    [23] = { "UnitPowerBar", "GetUnitPowerBarWidgetVisualizationInfo" },
    [24] = { "FillUpFrames", "GetFillUpFramesWidgetVisualizationInfo" },
    [25] = { "TextWithSubtext", "GetTextWithSubtextWidgetVisualizationInfo" },
    [26] = { "MapPinAnimation", "GetMapPinAnimationWidgetVisualizationInfo" },
    [27] = { "ItemDisplay", "GetItemDisplayVisualizationInfo" },
    [28] = { "TugOfWar", "GetTugOfWarWidgetVisualizationInfo" },
    [29] = { "ScenarioHeaderDelves", "GetScenarioHeaderDelvesWidgetVisualizationInfo" },
    [30] = { "ButtonHeader", "GetButtonHeaderWidgetVisualizationInfo" },
    [31] = { "PreyHuntProgress", "GetPreyHuntProgressWidgetVisualizationInfo" },
}

-- What is read of a nearby unit: { key, function, arguments for a unit token }.
local function unitArg(unit) return unit end
local function playerAndUnit(unit) return "player", unit end
local NEARBY_READS = {
    { "level", "UnitLevel", unitArg },
    { "class", "UnitClass", unitArg },
    { "race", "UnitRace", unitArg },
    { "isEnemy", "UnitIsEnemy", playerAndUnit },
    { "canAttack", "UnitCanAttack", playerAndUnit },
    { "faction", "UnitFactionGroup", unitArg },
    { "isPVP", "UnitIsPVP", unitArg },
    { "guild", "GetGuildInfo", unitArg },
    { "deadOrGhost", "UnitIsDeadOrGhost", unitArg },
}

-- Runtime only (not saved): when each widget was last sampled and what it looked like, when each unit was
-- last sampled, and when the restriction states were last read.
local widgetSampled = {}
local nearbySeen, nearbySeenCount = {}, 0
local lastRestrictionRead
local duelPatterns -- built from the client's DUEL_* global strings the first time they are needed

local function pack(...) return { n = select("#", ...), ... } end

-- "Namespace.Function" or "Function" -> the function, or nil.
local function resolve(q)
    local ns, name = q:match("^(.-)%.(.+)$")
    if ns then
        local t = _G[ns]
        if type(t) == "table" then return t[name] end
        return nil
    end
    return _G[q]
end

-- Call q(...) under pcall unless q is restricted. Returns nil and the packed results (res[1] is pcall's
-- flag, the values start at res[2]), or a string saying why there are none.
local function call(q, ...)
    if RESTRICTED_FUNCTIONS[q] then return SKIPPED end
    local fn = resolve(q)
    if type(fn) ~= "function" then return "unavailable" end
    local res = pack(pcall(fn, ...))
    if not res[1] then return "error: " .. tostring(res[2]) end
    return nil, res
end

local function plainNumber(v)
    if isSecret(v) then return nil end
    if type(v) == "number" then return v end
    return nil
end

local function plainString(v)
    if isSecret(v) then return nil end
    if type(v) == "string" then return v end
    return nil
end

-- One API result as a record: { v = the value (secret as "<secret>"), t = its type, secret = true if secret,
-- more = the further return values }. A string when the call was skipped, unavailable or raised.
local function readField(q, ...)
    local why, res = call(q, ...)
    if why then return why end
    if res.n == 1 then return "<nothing>" end
    local v = res[2]
    local rec = { v = safe(v), t = type(v) }
    if isSecret(v) then rec.secret = true end
    if res.n > 2 then
        rec.more = {}
        for i = 3, res.n do
            local extra = res[i]
            rec.more[i - 2] = { v = safe(extra), t = type(extra), secret = isSecret(extra) or nil }
        end
    end
    return rec
end

-- The value of a field record when it is plain, else nil.
local function plainOf(field)
    if type(field) == "table" and not field.secret then return field.v end
    return nil
end

-- Insert into a ring buffer.
local function ringAdd(list, entry, cap)
    list[#list + 1] = entry
    while #list > cap do table.remove(list, 1) end
end

-- true when now is far enough after last (a clock that went backwards, as after a restart, counts as far enough).
local function gapElapsed(last, now, gap)
    return last == nil or now < last or now - last >= gap
end

local function instanceNow()
    local out = {}
    local why, res = call("IsInInstance")
    if not why then
        out.inInstance = (not isSecret(res[2])) and res[2] == true or nil
        out.instanceType = plainString(res[3])
    end
    why, res = call("GetInstanceInfo")
    if not why then
        out.infoType = plainString(res[3])
        out.mapID = plainNumber(res[9])
        out.name = plainString(res[2])
    end
    return out
end

--- Battleground widgets -------------------------------------------------------

-- A visualization-info table as { field = { v, t } }; secrets as "<secret>" (the type name is kept).
local function describe(info)
    if isSecret(info) then return SECRET end
    if type(info) ~= "table" then return { value = { v = safe(info), t = type(info) } } end
    local out, n = {}, 0
    local ok, err = pcall(function()
        for k, v in pairs(info) do
            n = n + 1
            if n > 60 then out["<truncated>"] = true break end
            local key = (type(k) == "number" or type(k) == "string") and k or tostring(type(k))
            out[key] = { v = safe(v), t = type(v), secret = isSecret(v) or nil }
        end
    end)
    if not ok then out["<error>"] = tostring(err) end
    return out
end

local function sameInfo(a, b)
    if a == b then return true end
    if type(a) ~= "table" or type(b) ~= "table" then return false end
    for k, v in pairs(a) do
        if not sameInfo(v, b[k]) then return false end
    end
    for k in pairs(b) do
        if a[k] == nil then return false end
    end
    return true
end

local function widgetRecord(mapID, name)
    local p = db()
    p.widgets = p.widgets or {}
    local rec = p.widgets[mapID]
    if not rec then
        rec = { mapID = mapID, name = name, widgets = {}, samples = {}, sets = {}, getters = {}, scans = 0 }
        p.widgets[mapID] = rec
        -- Which visualization getters this client has, once per map.
        for _, entry in pairs(WIDGET_TYPES) do
            local q = "C_UIWidgetManager." .. entry[2]
            rec.getters[entry[2]] = RESTRICTED_FUNCTIONS[q] and SKIPPED or (type(resolve(q)) == "function")
        end
    end
    rec.t = time()
    return rec
end

local function readWidget(rec, setKey, widgetID, widgetType)
    local w = rec.widgets[widgetID]
    if not w then
        local entry = WIDGET_TYPES[widgetType]
        w = { set = setKey, type = widgetType, typeName = entry and entry[1] or "unknown", getter = entry and entry[2] or "unknown type", updates = 0 }
        rec.widgets[widgetID] = w
    end
    local info
    if WIDGET_TYPES[widgetType] then
        local why, res = call("C_UIWidgetManager." .. WIDGET_TYPES[widgetType][2], widgetID)
        if why then
            info = why
        elseif res.n == 1 then
            info = "<nothing>"
        else
            info = describe(res[2])
        end
    else
        info = "unknown widget type"
    end
    w.updates = w.updates + 1
    if w.firstInfo == nil then w.firstInfo = info end
    w.lastInfo = info
    -- One sample per widget per WIDGET_GAP seconds, and only when it changed since the last sample.
    local key = rec.mapID .. ":" .. widgetID
    local now = GetTime()
    local seen = widgetSampled[key]
    if (not seen or (gapElapsed(seen.gt, now, WIDGET_GAP) and not sameInfo(seen.info, info))) then
        widgetSampled[key] = { gt = now, info = info }
        ringAdd(rec.samples, { t = time(), widgetID = widgetID, info = info }, WIDGET_CAP)
    end
end

-- Every widget of every set the docs expose a getter for.
local function scanWidgets(rec)
    rec.scans = rec.scans + 1
    rec.scanned = true
    for _, set in ipairs(WIDGET_SETS) do
        local key = set[1]
        local why, res = call("C_UIWidgetManager." .. set[2])
        local setID = (not why) and plainNumber(res[2]) or nil
        rec.sets[key] = setID or why or safe(res[2])
        if setID then
            local lwhy, lres = call("C_UIWidgetManager.GetAllWidgetsBySetID", setID)
            if lwhy then
                rec.sets[key .. "Widgets"] = lwhy
            else
                local list = lres[2]
                if isSecret(list) or type(list) ~= "table" then
                    rec.sets[key .. "Widgets"] = SECRET
                else
                    local count = 0
                    for i = 1, math.min(#list, WIDGET_LIST_MAX) do
                        local ok, id, wtype = pcall(function() return list[i].widgetID, list[i].widgetType end)
                        id, wtype = ok and plainNumber(id), ok and plainNumber(wtype)
                        if id and wtype then
                            count = count + 1
                            readWidget(rec, key, id, wtype)
                        end
                    end
                    rec.sets[key .. "Widgets"] = count
                end
            end
        end
    end
    rec.setID = type(rec.sets.topCenter) == "number" and rec.sets.topCenter or nil
end

-- source: "enter" (zone change or entering the world), "all" (UPDATE_ALL_UI_WIDGETS) or the UPDATE_UI_WIDGET
-- payload. Does nothing outside a battleground.
local function onWidgets(source, payload)
    if not db().armed then return end
    local now = instanceNow()
    if now.infoType ~= "pvp" or not now.mapID then return end
    local rec = widgetRecord(now.mapID, now.name)
    if type(source) == "table" and rec.scanned then
        local ok, id, wtype, setID = pcall(function() return source.widgetID, source.widgetType, source.widgetSetID end)
        id, wtype = ok and plainNumber(id), ok and plainNumber(wtype)
        if id and wtype then
            local key = "other"
            for _, set in ipairs(WIDGET_SETS) do
                if setID ~= nil and rec.sets[set[1]] == plainNumber(setID) then key = set[1] break end
            end
            readWidget(rec, key, id, wtype)
            return
        end
    end
    scanWidgets(rec)
end

--- Nearby players ----------------------------------------------------------------

local function nearbyStat(name)
    local p = db()
    p.nearbyStats = p.nearbyStats or {}
    p.nearbyStats[name] = (p.nearbyStats[name] or 0) + 1
end

-- NAME_PLATE_UNIT_ADDED, PLAYER_TARGET_CHANGED, UPDATE_MOUSEOVER_UNIT: unit is the token to read.
local function onNearby(source, unit)
    if not db().armed then return end
    if isSecret(unit) or type(unit) ~= "string" then nearbyStat("secretToken") return end
    nearbyStat(source)
    local exists = readField("UnitExists", unit)
    if type(exists) == "table" and not exists.secret and exists.v == false then return end
    -- Players only; a secret answer is itself a finding, so the unit is kept.
    local isPlayer = readField("UnitIsPlayer", unit)
    if type(isPlayer) == "table" and not isPlayer.secret and isPlayer.v == false then
        nearbyStat("notPlayer")
        return
    end

    local fields = { isPlayer = isPlayer, guid = readField("UnitGUID", unit), name = readField("UnitName", unit) }
    -- One sample per unit per NEARBY_GAP seconds: by GUID, else by name, else (both secret) by source.
    local id = plainOf(fields.guid)
    local key
    if type(id) == "string" then
        key = "g:" .. id
    elseif type(plainOf(fields.name)) == "string" then
        key = "n:" .. plainOf(fields.name)
    else
        key = "s:" .. source
    end
    local now = GetTime()
    if not gapElapsed(nearbySeen[key], now, NEARBY_GAP) then
        nearbyStat("deduped")
        return
    end
    if nearbySeen[key] == nil then
        nearbySeenCount = nearbySeenCount + 1
        if nearbySeenCount > NEARBY_SEEN_MAX then
            nearbySeen, nearbySeenCount = {}, 1
        end
    end
    nearbySeen[key] = now

    for _, read in ipairs(NEARBY_READS) do
        fields[read[1]] = readField(read[2], read[3](unit))
    end
    local sample = { t = time(), gt = now, source = source, unit = unit, fields = fields }
    local where = instanceNow()
    sample.inInstance = where.inInstance == true
    sample.instanceType = where.instanceType
    -- The name plate: is there a frame for the unit, and how many plates exist.
    local plate = {}
    local why, res = call("C_NamePlate.GetNamePlateForUnit", unit)
    if why then
        plate.frame = why
    elseif isSecret(res[2]) then
        plate.frame = SECRET
    else
        plate.frame = res[2] ~= nil
    end
    why, res = call("C_NamePlate.GetNamePlates")
    if why then
        plate.count = why
    elseif isSecret(res[2]) then
        plate.count = SECRET
    elseif type(res[2]) == "table" then
        plate.count = #res[2]
    else
        plate.count = type(res[2])
    end
    sample.plate = plate
    if gapElapsed(lastRestrictionRead, now, RESTRICTION_GAP) then
        lastRestrictionRead = now
        sample.restrictions = restrictionStates()
    end
    local p = db()
    p.nearby = p.nearby or {}
    ringAdd(p.nearby, sample, NEARBY_CAP)
end

--- Duels ----------------------------------------------------------------------------

-- A Lua pattern for one client format string ("%1$s has defeated %2$s"), and the argument number of each
-- capture. Placeholders become captures, everything else is matched literally.
local function patternFromFormat(fmt)
    local out, order, i, n = { "^" }, {}, 1, #fmt
    while i <= n do
        local c = fmt:sub(i, i)
        if c == "%" then
            local s, e, pos, kind = fmt:find("^%%(%d*)%$?([sd])", i)
            if s then
                out[#out + 1] = kind == "d" and "(%d+)" or "(.-)"
                order[#order + 1] = tonumber(pos) or (#order + 1)
                i = e + 1
            else
                out[#out + 1] = "%%"
                i = i + (fmt:sub(i + 1, i + 1) == "%" and 2 or 1)
            end
        else
            out[#out + 1] = c:find("[%^%$%(%)%.%[%]%*%+%-%?]") and ("%" .. c) or c
            i = i + 1
        end
    end
    out[#out + 1] = "$"
    return table.concat(out), order
end

-- The client's DUEL_* global strings as patterns, keyed by global name. The names found are saved once.
local function buildDuelPatterns()
    local list, found = {}, {}
    local ok, err = pcall(function()
        for key, value in pairs(_G) do
            if type(key) == "string" and key:find("^DUEL_") and type(value) == "string" and not isSecret(value) then
                found[key] = value
                local pattern, order = patternFromFormat(value)
                list[#list + 1] = { name = key, pattern = pattern, order = order }
            end
        end
    end)
    table.sort(list, function(a, b) return a.name < b.name end)
    local p = db()
    p.duelStrings = found
    if not ok then p.duelStrings["<error>"] = tostring(err) end
    return list
end

local function duelStat(name)
    local p = db()
    p.duelStats = p.duelStats or {}
    p.duelStats[name] = (p.duelStats[name] or 0) + 1
end

local function duelRecord(event, ...)
    local p = db()
    p.duels = p.duels or {}
    local rec = { t = time(), gt = GetTime(), event = event }
    local n = select("#", ...)
    if n > 0 then
        rec.args = {}
        for i = 1, n do rec.args[i] = safe((select(i, ...))) end
    end
    local where = instanceNow()
    rec.inInstance = where.inInstance == true
    ringAdd(p.duels, rec, DUEL_CAP)
    return rec
end

local function onDuelEvent(event, ...)
    if not db().armed then return end
    duelStat(event)
    duelRecord(event, ...)
end

-- CHAT_MSG_SYSTEM: a message that matches a DUEL_* global string is kept; everything else is only counted.
local function onSystemMessage(text, ...)
    if not db().armed then return end
    duelStat("CHAT_MSG_SYSTEM")
    if isSecret(text) then
        duelStat("systemTextSecret")
        return
    end
    if type(text) ~= "string" then return end
    duelPatterns = duelPatterns or buildDuelPatterns()
    for _, entry in ipairs(duelPatterns) do
        local caps = pack(text:match(entry.pattern))
        if caps[1] ~= nil then
            local rec = duelRecord("CHAT_MSG_SYSTEM")
            rec.matched, rec.text = entry.name, text
            rec.captures = {}
            for k, argNo in ipairs(entry.order) do rec.captures[argNo] = caps[k] end
            rec.sender = safe((...))
            duelStat("systemMatched")
            return
        end
    end
end

-- PARTY_KILL: are the GUIDs secret, in or out of a battleground?
local function onPartyKill(attacker, target)
    local entry = { t = time(), gt = GetTime(), event = "PARTY_KILL" }
    entry.attackerSecret = isSecret(attacker)
    entry.targetSecret = isSecret(target)
    entry.inBattleground = readNs("C_PvP", "IsBattleground")
    entry.matchActive = readNs("C_PvP", "IsMatchActive")
    if not entry.targetSecret and type(target) == "string" then
        entry.targetInfo = readGlobal("GetPlayerInfoByGUID", target)
    else
        entry.targetInfo = "<guid not readable>"
    end
    local log = db().log
    log[#log + 1] = entry
    while #log > LOG_CAP do table.remove(log, 1) end
end

-- PLAYER_DEAD: the last few death recap events, source and spell names only.
local function recordDeathRecap(entry)
    if not (C_DeathRecap and C_DeathRecap.HasRecapEvents and C_DeathRecap.GetRecapEvents) then
        entry.recap = "unavailable"
        return
    end
    local has = readNs("C_DeathRecap", "HasRecapEvents")
    entry.hasRecap = has
    if has ~= true then return end
    local ok, events = pcall(C_DeathRecap.GetRecapEvents)
    if not ok then entry.recap = "error: " .. tostring(events) return end
    if isSecret(events) or type(events) ~= "table" then entry.recap = SECRET return end
    local out = {}
    local total = #events
    for i = math.max(1, total - DEATH_RECAP_EVENTS + 1), total do
        local ev = events[i]
        local row = {}
        for _, field in ipairs({ "sourceName", "spellName" }) do
            local fok, v = pcall(function() return ev[field] end)
            row[field] = fok and safe(v) or ("error: " .. tostring(v))
        end
        out[#out + 1] = row
    end
    entry.recap = { total = total, last = out }
end

-- Once per match, while it is active: hand the player's killingBlows straight
-- to SetText on a hidden FontString without reading it. The docs say SetText
-- takes secret Text arguments; this finds out whether that holds in practice.
local displayTestDone = false
local displayFontString
local function secretDisplayTest()
    if displayTestDone then return end
    if readNs("C_PvP", "IsMatchActive") ~= true then return end
    displayTestDone = true
    local rec = { t = time(), gt = GetTime() }
    local ok, err = pcall(function()
        if not (C_PvP and C_PvP.GetScoreInfoByPlayerGuid) then error("C_PvP.GetScoreInfoByPlayerGuid unavailable") end
        local guid = UnitGUID("player")
        if isSecret(guid) then error("player guid is secret") end
        local info = C_PvP.GetScoreInfoByPlayerGuid(guid)
        if type(info) ~= "table" then error("no score row") end
        if not displayFontString then
            local holder = CreateFrame("Frame", "HonorLogProbeDisplayTest", UIParent)
            holder:Hide()
            displayFontString = holder:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        end
        rec.valueWasSecret = isSecret(info.killingBlows)
        displayFontString:SetText(info.killingBlows)
    end)
    rec.setTextOK = ok
    if not ok then rec.error = tostring(err) end
    local p = db()
    p.secretDisplay = p.secretDisplay or {}
    p.secretDisplay[#p.secretDisplay + 1] = rec
    while #p.secretDisplay > 10 do table.remove(p.secretDisplay, 1) end
end

local function isTrackedCurrency(id)
    if isSecret(id) then return true end -- log it: the secrecy is itself a finding
    for _, tracked in ipairs(CURRENCY_IDS) do
        if tracked == id then return true end
    end
    return false
end

local function onEvent(_, event, ...)
    if event == "CURRENCY_DISPLAY_UPDATE" then
        local currencyType = ...
        if currencyType ~= nil and not isTrackedCurrency(currencyType) then return end
        push(event, ...)
    elseif event == "PARTY_KILL" then
        onPartyKill(...)
    elseif event == "PLAYER_DEAD" then
        local entry = push(event)
        recordDeathRecap(entry)
    elseif event == "PVP_MATCH_ACTIVE" then
        displayTestDone = false
        push(event, ...)
        secretDisplayTest()
    elseif event == "UPDATE_BATTLEFIELD_SCORE" then
        secretDisplayTest()
        if watch and not watch.record.firstReadable
            and watch.eventAttempts < SCOREBOARD_MAX_EVENT_ATTEMPTS then
            watch.eventAttempts = watch.eventAttempts + 1
            recordAttempt("UPDATE_BATTLEFIELD_SCORE #" .. watch.eventAttempts)
        end
        local now = GetTime()
        if now - lastScoreLog >= UPDATE_SCORE_THROTTLE then
            lastScoreLog = now
            push(event, ...)
        end
    elseif event == "PVP_MATCH_COMPLETE" then
        push(event, ...)
        local winner, duration = ...
        Probe:BeginScoreboardWatch(winner, duration)
    elseif event == "BAG_UPDATE_DELAYED" then
        local entry = push(event)
        entry.marks = markCounts()
    elseif event == "QUEST_DETAIL" or event == "QUEST_COMPLETE" then
        onQuestWindow(event)
    elseif event == "QUEST_TURNED_IN" then
        onQuestTurnedIn(...)
    elseif event == "ZONE_CHANGED_NEW_AREA" or event == "PLAYER_ENTERING_WORLD" then
        push(event, ...)
        onWidgets("enter")
    elseif event == "UPDATE_ALL_UI_WIDGETS" then
        onWidgets("all")
    elseif event == "UPDATE_UI_WIDGET" then
        onWidgets((...))
    elseif event == "NAME_PLATE_UNIT_ADDED" then
        onNearby("nameplate", (...))
    elseif event == "PLAYER_TARGET_CHANGED" then
        onNearby("target", "target")
    elseif event == "UPDATE_MOUSEOVER_UNIT" then
        onNearby("mouseover", "mouseover")
    elseif event == "DUEL_REQUESTED" or event == "DUEL_TO_THE_DEATH_REQUESTED" or event == "DUEL_INBOUNDS"
        or event == "DUEL_OUTOFBOUNDS" or event == "DUEL_FINISHED" then
        onDuelEvent(event, ...)
    elseif event == "CHAT_MSG_SYSTEM" then
        onSystemMessage(...)
    else
        push(event, ...)
    end
end

function Probe:RegisterEvents()
    frame = frame or CreateFrame("Frame", "HonorLogProbeFrame")
    frame:SetScript("OnEvent", onEvent)
    local registered, failed = 0, {}
    for _, event in ipairs(EVENTS) do
        if RESTRICTED_EVENTS[event] then
            failed[#failed + 1] = event .. " (" .. SKIPPED .. ")"
        elseif pcall(frame.RegisterEvent, frame, event) then
            registered = registered + 1
        else
            failed[#failed + 1] = event
        end
    end
    db().registered = registered
    db().registerFailed = failed
    return registered, failed
end

function Probe:UnregisterEvents()
    if frame then frame:UnregisterAllEvents() end
end

function Probe:SetArmed(armed)
    local p = db()
    p.armed = armed and true or false
    if armed then
        local registered, failed = self:RegisterEvents()
        say("Probe armed: " .. registered .. " events registered"
            .. (#failed > 0 and (", not registered: " .. table.concat(failed, ", ")) or "") .. ".")
    else
        self:UnregisterEvents()
        say("Probe disarmed.")
    end
end

-- Called from ADDON_LOADED, after the saved variables exist.
function Probe:Init()
    local p = db()
    if p.armed then self:RegisterEvents() end
end

--------------------------------------------------------------------------------
-- Slash command
--------------------------------------------------------------------------------

function Probe:HandleCommand(arg)
    arg = (arg or ""):lower()
    local p = db()
    if arg == "on" then
        self:SetArmed(true)
    elseif arg == "off" then
        self:SetArmed(false)
    elseif arg == "clear" then
        p.log = {}
        p.scoreboard = {}
        p.widgets, p.nearby, p.nearbyStats = {}, {}, nil
        p.duels, p.duelStats, p.duelStrings = {}, nil, nil
        widgetSampled, nearbySeen, nearbySeenCount, lastRestrictionRead, duelPatterns = {}, {}, 0, nil, nil
        watch = nil
        say("Probe log, scoreboard attempts, widgets, nearby players and duels cleared.")
    elseif arg == "guild" or arg == "group" then
        self:TestMessaging(arg)
    elseif arg == "ui" then
        self:AuditUI()
    elseif arg == "status" then
        local quests, pvpQuests, maps = 0, 0, 0
        for _ in pairs(p.widgets or {}) do maps = maps + 1 end
        for _, rec in pairs(p.quests or {}) do
            quests = quests + 1
            if rec.pvp then pvpQuests = pvpQuests + 1 end
        end
        say("Probe armed: " .. tostring(p.armed == true) .. ", log entries: " .. #p.log
            .. "/" .. LOG_CAP .. ", scoreboard watches: " .. #(p.scoreboard or {})
            .. ", snapshot: " .. (p.snapshot and "yes" or "no")
            .. ", quests seen: " .. quests .. " (" .. pvpQuests .. " paid honor, rank points or marks)"
            .. ", message tests: " .. #(p.messaging or {})
            .. ", widget maps seen: " .. maps
            .. ", nearby samples: " .. #(p.nearby or {}) .. "/" .. NEARBY_CAP
            .. ", duel records: " .. #(p.duels or {}) .. "/" .. DUEL_CAP)
    else
        self:TakeSnapshot()
        say("Probe snapshot saved to HonorLogDB.probe.snapshot (written to disk on /reload or logout).")
        say("Use /honorlog probe on to log events passively, off to stop.")
    end
end
