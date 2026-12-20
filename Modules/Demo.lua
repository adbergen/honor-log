-- HonorLog Demo
-- /honorlog demo opens the window with sample data on every screen, so a new player can see what HonorLog will
-- show once they have played. It saves nothing and is never used for marketing pictures.
--
-- How it keeps the player's data safe:
--   * HonorLog.db is a table of three references: global = HonorLogDB, char = HonorLogCharDB and settings. Every
--     module reads its data through it, and the saved variables are written by the client from the two globals
--     at logout. The demo never touches those globals' contents: it swaps HonorLog.db for a second table that
--     points at stores of its own, and puts the real table back when it ends.
--   * The stores come from the addon's own InitializeDB, run with the two globals set aside for the moment,
--     so they have exactly the shape the screens expect. The globals are put back before anything else runs.
--   * The sample is built through the recording functions (RecordGame, RecordWorldKill, RecordWorldDeath,
--     AddHonorGain, AddGoal) with invented names and a fixed seed, so it is the same every time. While it is
--     built the chat lines, the sounds and the pop-up cards are held back.
--   * The few client reads the screens depend on go through one HonorLog function each (Rank:GetInfo and
--     Rank:PlayerLevel, GetHonorSummary, GetCurrentHonor, GetHonorCap, GetCurrentMarks, GetAllCurrentMarks,
--     GetReputationProgress). For the length of the demo those answer with sample values. The functions are put
--     back one by one when it ends.
--   * A real PvP event (a kill, a death, honor gained, a game starting) or entering any instance ends the demo
--     before the event is handled, so the event is recorded for real, in the player's own data. Logging out
--     does the same, ahead of the logout handler that stamps the real character.
--
-- Left real: the vendor prices a scan learned and the quest rewards HonorLog saw (read straight from
-- HonorLogDB, read only), gear ownership (bags), the player's name and level in the title bar, and the Quests
-- screen's quest list.
--
-- Loaded last, so everything it holds back or replaces exists.

local _, HonorLog = ...
HonorLog = HonorLog or {}

local Util = HonorLog.Util
local num = Util.num
local L = HonorLog.L

local Demo = {}
HonorLog.Demo = Demo
Demo.active = false

local SEED = 20261220
local HERO = "Aldric"
Demo.heroName = HERO
local GAMES = 26
local GAME_GAP = 11 * 3600 -- seconds between two sample games: about twelve days of play
local DAY = 86400

-- Players that exist only here.
local FOES = {
    { "Kelvarn", "MAGE" }, { "Thessaly", "ROGUE" }, { "Brogdan", "WARRIOR" }, { "Ysmera", "PRIEST" },
    { "Dunmore", "HUNTER" }, { "Orsik", "WARLOCK" }, { "Valenne", "DRUID" }, { "Tarquin", "PALADIN" },
    { "Mirelle", "SHAMAN" }, { "Hask", "WARRIOR" }, { "Ulvane", "ROGUE" }, { "Peregrin", "MAGE" },
}
local FRIENDS = {
    { "Odalys", "PRIEST" }, { "Fenwick", "WARRIOR" }, { "Sorrel", "DRUID" }, { "Garrick", "PALADIN" },
    { "Lunette", "MAGE" }, { "Bram", "HUNTER" }, { "Isolde", "SHAMAN" }, { "Corvin", "ROGUE" },
}
local PLACES = {
    { map = 25, zone = "Hillsbrad Foothills", subzone = "Tarren Mill", x = 61.2, y = 20.1 },
    { map = 14, zone = "Arathi Highlands", subzone = "Refuge Pointe", x = 45.3, y = 47.1 },
    { map = 224, zone = "Stranglethorn Vale", subzone = "Booty Bay", x = 27.4, y = 77.2 },
    { map = 10, zone = "The Barrens", subzone = "Crossroads", x = 52.0, y = 30.6 },
}
-- Honor, marks and the like, as the client would report them.
local HONOR_NOW, HONOR_CAP = 18400, 25000 -- the live cap of currency 1792
local MARKS = { AV = 14, WSG = 9, AB = 31, DI = 6 }
local SAMPLE_RANK, SAMPLE_EARNED, SAMPLE_CAP_RANK, SAMPLE_WEEK, SAMPLE_LEVEL = 6, 700, 7, 4, 60
local REP = { standing = 5, current = 5400, floor = 3000, ceiling = 9000 } -- Friendly, 2,400 in

-- ── a seeded generator: Park-Miller, small enough for exact doubles ──
local function newRng(seed)
    local state = seed % 2147483647
    if state <= 0 then state = 1 end
    return function(n)
        state = (state * 16807) % 2147483647
        return state % n + 1
    end
end

local function report(err)
    local handler = geterrorhandler and geterrorhandler()
    if handler then handler(err) end
end

local function inInstance()
    local ok, _, kind = pcall(GetInstanceInfo)
    return ok and kind ~= nil and kind ~= "none"
end

-- ── temporary replacements of functions, undone in reverse order ──
local patches = {}

local function patch(tbl, key, fn)
    if type(tbl) ~= "table" or type(tbl[key]) ~= "function" then return nil end
    local orig = tbl[key]
    patches[#patches + 1] = { tbl, key, orig }
    tbl[key] = fn
    return orig
end

local function unwind(depth)
    while #patches > depth do
        local p = table.remove(patches)
        p[1][p[2]] = p[3]
    end
end

local function noop() end

--------------------------------------------------------------------------------
-- The sample stores
--------------------------------------------------------------------------------

-- Fresh stores in the shape InitializeDB makes, with the saved variables put back at once.
local function freshStores()
    local realGlobal, realChar, realDb, realReload = HonorLogDB, HonorLogCharDB, HonorLog.db, HonorLog.isReload
    HonorLogDB, HonorLogCharDB = nil, nil
    local ok, err = pcall(HonorLog.InitializeDB, HonorLog)
    local global, char = HonorLogDB, HonorLogCharDB
    HonorLogDB, HonorLogCharDB, HonorLog.db, HonorLog.isReload = realGlobal, realChar, realDb, realReload
    if not ok then report(err) return nil end
    if type(global) ~= "table" or type(char) ~= "table" or global == realGlobal or char == realChar then return nil end
    global.characters = {} -- InitializeDB filed the real character here
    return { global = global, char = char, settings = global.settings }
end

--------------------------------------------------------------------------------
-- Sample client reads
--------------------------------------------------------------------------------

local function sampleInfo()
    local Rank = HonorLog.Rank
    local total = Rank:TotalForRank(SAMPLE_RANK) + SAMPLE_EARNED
    local capTotal = Rank:TotalForRank(SAMPLE_CAP_RANK)
    local threshold = Rank:PointsForRank(SAMPLE_RANK + 1) or 1650
    return {
        level = SAMPLE_LEVEL,
        gate = nil,
        rank = SAMPLE_RANK,
        title = Rank:TitleForRank(SAMPLE_RANK),
        points = SAMPLE_EARNED,
        threshold = threshold,
        percent = math.min(100, SAMPLE_EARNED / threshold * 100),
        totalPoints = total,
        weekCapRank = SAMPLE_CAP_RANK,
        weekCapTotal = capTotal,
        prevWeekCapRank = SAMPLE_CAP_RANK - 1,
        seasonMaxRank = 14,
        weekNumber = SAMPLE_WEEK,
        season = 1,
        secondsToSeasonEnd = 46 * DAY,
        secondsToWeeklyReset = 3 * DAY + 4 * 3600,
        capped = total >= capTotal,
        pointsLeftThisWeek = math.max(0, capTotal - total),
    }
end

local function installReads()
    local Rank = HonorLog.Rank
    patch(Rank, "GetInfo", function() return sampleInfo() end)
    patch(Rank, "PlayerLevel", function() return SAMPLE_LEVEL end)
    local summary = HonorLog.GetHonorSummary
    patch(HonorLog, "GetHonorSummary", function(self, ...)
        local s = summary(self, ...)
        if type(s) == "table" then
            s.current, s.cap, s.percent = HONOR_NOW, HONOR_CAP, HONOR_NOW / HONOR_CAP * 100
        end
        return s
    end)
    patch(HonorLog, "GetCurrentHonor", function() return HONOR_NOW end)
    patch(HonorLog, "GetHonorCap", function() return HONOR_CAP end)
    patch(HonorLog, "GetCurrentMarks", function(_, bgType) return MARKS[bgType] or 0 end)
    patch(HonorLog, "GetAllCurrentMarks", function()
        return { AV = MARKS.AV, AB = MARKS.AB, WSG = MARKS.WSG, DI = MARKS.DI }
    end)
    local progress = HonorLog.GetReputationProgress
    patch(HonorLog, "GetReputationProgress", function(self, factionID)
        local real = progress(self, factionID)
        return { standing = REP.standing, current = REP.current, floor = REP.floor, ceiling = REP.ceiling,
            name = type(real) == "table" and real.name or nil }
    end)
    -- the sample character has its own key, and its record is the one built below
    patch(HonorLog, "GetCharacterKey", function() return HERO end)
    patch(HonorLog.Characters, "Snapshot", function()
        local g = HonorLog.db and HonorLog.db.global
        return g and g.characters and g.characters[HERO] or nil
    end)
end

--------------------------------------------------------------------------------
-- Building the sample
--------------------------------------------------------------------------------

local BG_ORDER = { "AB", "WSG", "AV", "AB", "WSG", "DI" }
local DURATION = { AV = { 1500, 900 }, WSG = { 480, 600 }, AB = { 600, 600 }, DI = { 600, 500 } }

local function pick(list, rng) return list[rng(#list)] end

local function myFaction()
    return Util.str(Util.call(UnitFactionGroup, "player")) == "Horde" and 0 or 1
end

local function recordGames(rng, now)
    local char = HonorLog.db.char
    local mine = myFaction()
    local todayHonor, weekHonor = 0, 0
    local bgs = {}
    for _, bg in ipairs(BG_ORDER) do if HonorLog.Battlegrounds[bg] then bgs[#bgs + 1] = bg end end
    local sinceMidnight = (function()
        local t = date("*t", now)
        return t.hour * 3600 + t.min * 60 + t.sec
    end)()

    for i = 1, GAMES do
        if i == GAMES - 2 then HonorLog:ResetSession() end -- today's counters are today's games
        local bg = pick(bgs, rng)
        local ago = (GAMES - i) * GAME_GAP + 1200
        local roll = rng(100)
        local result = roll <= 58 and "win" or "loss"
        if i == 9 then result = "draw" elseif i == 17 then result = "left" end
        local won = result == "win"
        local spec = DURATION[bg] or DURATION.WSG
        local duration = spec[1] + rng(spec[2])
        local honor = won and (260 + rng(260)) or (80 + rng(70))
        local marks = won and 3 or 1
        if result == "left" then honor, marks = 0, 0 end
        if result == "draw" then honor, marks = 120 + rng(60), 2 end
        local points = won and (90 + rng(60)) or (10 + rng(35))
        if result == "draw" then points = 40 + rng(20) end
        if result == "left" then points = 0 end
        local repFaction = HonorLog:GetBGRepFaction(bg)

        local rows = {}
        for j = 1, 4 do
            local f = pick(FRIENDS, rng)
            rows[#rows + 1] = { name = f[1], class = f[2], faction = mine, kb = rng(5) - 1 }
        end
        for j = 1, 4 do
            local f = pick(FOES, rng)
            rows[#rows + 1] = { name = f[1], class = f[2], faction = 1 - mine, kb = rng(7) - 1 }
        end
        local me = { name = HERO, faction = mine, kb = rng(4) - 1, hk = 4 + rng(20), deaths = rng(7) - 1,
            damage = 40000 + rng(90000), healing = rng(6) == 1 and rng(30000) or 0, objectives = rng(5) - 1 }
        local teams = { [mine] = { players = 10, kb = 22 + rng(10), hk = 90 + rng(40), deaths = 40 + rng(20) },
            [1 - mine] = { players = 10, kb = 22 + rng(10), hk = 90 + rng(40), deaths = 40 + rng(20) } }

        HonorLog:RecordGame(bg, won, duration, honor, marks, {
            result = result, kb = me.kb, hk = me.hk, deaths = me.deaths, damage = me.damage, healing = me.healing,
            objectives = me.objectives, scoreboard = true, teams = teams,
            rankPoints = points, rankState = result == "left" and "zero" or "earned",
            rep = repFaction and { faction = repFaction, gained = won and (35 + rng(30)) or 10 } or nil,
        })
        -- the record is the first of both histories (one table); date it
        local entry = char.history[1]
        entry.timestamp = now - ago
        entry.character = HERO
        if result == "win" or result == "loss" or result == "draw" then
            HonorLog:Fire("HonorLog_GameScoreboard", { rows = rows, me = me, result = result, bgType = bg, timestamp = now - ago })
        end
        if ago < sinceMidnight then todayHonor = todayHonor + honor end
        if ago < 4 * DAY then weekHonor = weekHonor + honor end
    end
    return todayHonor, weekHonor
end

local function recordWorld(rng, now)
    local char = HonorLog.db.char
    local place = 0
    patch(HonorLog, "ReadVendorLocation", function()
        local p = PLACES[place % #PLACES + 1]
        return { map = p.map, x = p.x, y = p.y, zone = p.zone, subzone = p.subzone }
    end)
    local kills, honorTotal = 14, 0
    local sinceMidnight = (function()
        local t = date("*t", now)
        return t.hour * 3600 + t.min * 60 + t.sec
    end)()
    local todayHonor = 0
    for i = 1, kills + 5 do
        local isKill = i % 4 ~= 0
        local foe = FOES[(i * 5) % #FOES + 1]
        local ago = (kills + 5 - i) * 6 * 3600 + 900
        place = math.floor(i / 3) -- one place for a few events in a row
        local entry
        if isKill then
            local honor = 8 + rng(14)
            HonorLog:RecordWorldKill(foe[1], foe[2], rng(3) == 1, { rank = nil, honor = honor })
            HonorLog:RecordWorldHonor(honor)
            HonorLog:RecordWorldHonorKind("kill", honor)
            honorTotal = honorTotal + honor
            if ago < sinceMidnight then todayHonor = todayHonor + honor end
        else
            HonorLog:RecordWorldDeath(foe[1], foe[2])
        end
        entry = char.worldLog and char.worldLog[1]
        if entry then entry.t = now - ago end
        local opponent = char.opponents[foe[1]]
        if opponent then opponent.lastSeen = now - ago end
    end
    return todayHonor
end

local function addGoals()
    local ids = {}
    for id in pairs(HonorLog.GearDB or {}) do
        if type(id) == "number" then ids[#ids + 1] = id end
    end
    table.sort(ids)
    if #ids == 0 then return {} end
    local step = math.max(1, math.floor(#ids / 40))
    local faction = Util.str(Util.call(UnitFactionGroup, "player"))
    local _, class = pcall(UnitClass, "player")
    class = Util.str(class)
    local added = {}
    local i = step
    while #added < 3 and i <= #ids do
        local id = ids[i]
        local data = HonorLog.GearDB[id]
        local mine = (not data.faction or data.faction == faction) and (not data.class or data.class == class)
        if mine and HonorLog:IsGearAvailable(id) and HonorLog:GetGearItem(id) and HonorLog:AddGoal(id) then
            added[#added + 1] = id
        end
        i = i + step
    end
    return added
end

local function addCharacters(now, goals)
    local g = HonorLog.db.global
    local char = HonorLog.db.char
    local games, wins = 0, 0
    for _, bg in pairs(char.battlegrounds) do
        games, wins = games + (bg.played or 0), wins + (bg.wins or 0)
    end
    local faction = myFaction() == 0 and "Horde" or "Alliance"
    local Rank = HonorLog.Rank
    local _, token = pcall(UnitClass, "player")
    token = Util.str(token) or "WARRIOR"
    g.characters[HERO] = { name = HERO, class = token, faction = faction, level = SAMPLE_LEVEL, rank = SAMPLE_RANK,
        rankPoints = Rank:TotalForRank(SAMPLE_RANK) + SAMPLE_EARNED, capped = false, honor = HONOR_NOW,
        marks = { AV = MARKS.AV, WSG = MARKS.WSG, AB = MARKS.AB, DI = MARKS.DI }, nextGoal = goals[1], goalPercent = 64,
        games = games, wins = wins, lastSeen = now }
    g.characters["Brannic"] = { name = "Brannic", class = "PALADIN", faction = faction, level = 58, rank = 9,
        rankPoints = Rank:TotalForRank(9) + 300, capped = true, capUntil = now + 2 * DAY, honor = 61200,
        marks = { AV = 22, WSG = 3, AB = 8 }, nextGoal = goals[2], goalPercent = 88, games = 140, wins = 83, lastSeen = now - 2 * DAY }
    g.characters["Ilsabet"] = { name = "Ilsabet", class = "PRIEST", faction = faction, level = 52, rank = 3,
        rankPoints = Rank:TotalForRank(3) + 120, capped = false, honor = 9300, marks = { WSG = 12, AB = 5 },
        games = 36, wins = 17, lastSeen = now - 6 * DAY }
    g.characters["Quill"] = { name = "Quill", class = "ROGUE", faction = faction, level = 34, honor = 1200,
        marks = {}, games = 4, wins = 1, lastSeen = now - 15 * DAY }
end

local Rank_CAP = { 3, 5, 6, 7 } -- the weekly cap rank of weeks 1 to 4

local function build()
    local rng = newRng(SEED)
    local now = time()
    local char = HonorLog.db.char

    local goals = addGoals()
    local gameToday, gameWeek = recordGames(rng, now)
    local worldToday = recordWorld(rng, now)

    -- Honor: the week up to today first, then today (the log counts both from one call).
    local log = char.honorLog
    HonorLog:AddHonorGain(math.max(1, gameWeek + worldToday))
    log.today = 0
    HonorLog:AddHonorGain(math.max(1, gameToday + worldToday))
    log.session = gameToday + worldToday
    char.honorDays = nil
    HonorLog:EnsureHonorDays()

    -- the rank week log, from the sample games: this week starts where the total was before its games
    local info = sampleInfo()
    local weekStart = now + info.secondsToWeeklyReset - 7 * DAY
    char.rankWeeks = {}
    local endTotal = info.totalPoints
    for w = SAMPLE_WEEK, math.max(1, SAMPLE_WEEK - 3), -1 do
        local from, to = weekStart - (SAMPLE_WEEK - w) * 7 * DAY, weekStart - (SAMPLE_WEEK - w - 1) * 7 * DAY
        local points, games = 0, 0
        for _, g in ipairs(char.history) do
            if g.timestamp >= from and g.timestamp < to then
                points, games = points + (g.rankPoints or 0), games + 1
            end
        end
        char.rankWeeks[w] = { startTotal = math.max(0, endTotal - points), endTotal = endTotal, games = games,
            capRank = Rank_CAP[w] or SAMPLE_CAP_RANK }
        endTotal = char.rankWeeks[w].startTotal
    end

    addCharacters(now, goals)
    HonorLog.db.settings.windowTab = "overview"
end

--------------------------------------------------------------------------------
-- Start and end
--------------------------------------------------------------------------------

function Demo:Start()
    if self.active then return self:End("again") end
    if inInstance() or (HonorLog.IsInBG and HonorLog:IsInBG()) then
        HonorLog:Say(L["Leave the instance first. The demo runs in the open world."])
        return
    end
    local Window = HonorLog.Window
    if not (Window and Window:Create()) then return end
    local sample = freshStores()
    if not sample then
        HonorLog:Say(L["The demo could not be set up."])
        return
    end

    self.real = HonorLog.db
    self.sample = sample
    HonorLog.db = sample
    self.active = true
    installReads()
    local floor = #patches
    patch(HonorLog, "Say", noop)
    patch(HonorLog, "Announce", noop)
    patch(HonorLog, "OnDataUpdated", noop)
    patch(Window, "OnDataChanged", noop)
    if HonorLog.Moments then patch(HonorLog.Moments, "Shows", function() return false end) end
    local ok, err = pcall(build)
    unwind(floor)
    if not ok then
        self:End("error")
        report(err)
        return
    end

    Window:SetDemo(true)
    Window:Show("overview")
    Window:UpdateTitleBar()
    Window:RefreshCurrent()
    if HonorLog.OnDataUpdated then HonorLog:OnDataUpdated() end
end

-- Puts everything back. The reason is only for the tests and the debugger.
function Demo:End(reason)
    if not self.active then return end
    self.active = false
    self.endedBy = reason
    unwind(0)
    if self.real then HonorLog.db = self.real end
    self.real, self.sample = nil, nil
    local Window = HonorLog.Window
    if Window then
        Window:SetDemo(false)
        Window:UpdateTitleBar()
        Window:OnDataChanged()
    end
    if HonorLog.OnDataUpdated then HonorLog:OnDataUpdated() end
end

function Demo:Toggle(arg)
    if arg == "off" or arg == "exit" then
        self:End("command")
    elseif self.active then
        self:End("command")
    else
        self:Start()
    end
end

--------------------------------------------------------------------------------
-- Ending it when the player moves on
--------------------------------------------------------------------------------

-- These run first and end the demo, so the event is then handled against the player's own data.
local function endsDemo(event, onlyInInstance)
    local orig = HonorLog[event]
    if type(orig) ~= "function" then return end
    HonorLog[event] = function(self, ...)
        if Demo.active and (not onlyInInstance or inInstance()) then Demo:End(event) end
        return orig(self, ...)
    end
end

for _, event in ipairs({ "PLAYER_LOGOUT", "PLAYER_DEAD", "PARTY_KILL", "PLAYER_PVP_KILLS_CHANGED",
    "CHAT_MSG_COMBAT_HONOR_GAIN", "CURRENCY_DISPLAY_UPDATE", "PVP_MATCH_ACTIVE", "PVP_MATCH_COMPLETE" }) do
    endsDemo(event, false)
end
for _, event in ipairs({ "PLAYER_ENTERING_WORLD", "ZONE_CHANGED_NEW_AREA", "UPDATE_BATTLEFIELD_STATUS" }) do
    endsDemo(event, true)
end
