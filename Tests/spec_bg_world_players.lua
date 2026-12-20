-- Battlegrounds, World PvP and Players polish (design.md 2, 3.2, 5.4, 5.5, 5.7): the filter chips are grouped and
-- labelled, KB and HK explain themselves, the audit's long names and places fit their columns, the kill log is
-- newest first whatever order the store holds, and no Players sentence repeats its label.
-- Called from run.lua as spec(ROOT, check, Window, Kit, env) with env = { HL, mock, db } once the addon is loaded.
-- It seeds its own data and puts the stores and settings back.
return function(ROOT, check, Window, Kit, env)
    local HL, mock, db = env.HL, env.mock, env.db
    local S = HonorLogDB.settings
    local char = db.char
    local save = { history = char.history, log = char.worldLog, opp = char.opponents, met = char.met, tab = S.windowTab,
        kind = S.windowWorldKind, bg = S.windowBattleground, result = S.windowResult, player = S.windowPlayer, view = S.viewMode }
    local now = time()
    local W12, W10 = Kit.CHAR_W[12], Kit.CHAR_W[10]
    local function fits(text, width, w) return Kit:Chars(text) * (w or W12) <= width end
    local function tipLines()
        local t = {}
        for _, l in ipairs(mock.tip.lines or {}) do t[#t + 1] = l.text end
        return t
    end

    local LONG_NAME, SECOND_NAME = "Silvermoon Sentinel Aurelia", "Thrall'gar the Unyielding"
    local ZONE, SUB = "Orgrimmar", "Hall of Legends"

    -- ── Battlegrounds ──
    S.windowBattleground, S.windowResult, S.viewMode = "all", "all", "character"
    char.history = {
        { bgType = "AV", timestamp = now - 100, result = "win", duration = 600, honor = 450, honorCapped = true },
        { bgType = "WSG", timestamp = now - 200, result = "loss", duration = 300, honor = 100 },
    }
    Window:Show("battlegrounds")
    local G = Window.frames.battlegrounds.honorLogParts.games
    check(G.mapLabel:GetText() == "Map" and G.resultLabel:GetText() == "Result" and G.scopeLabel:GetText() == "Whose",
        "bg: the filter chip groups have labels")
    check(G.bgChips.__points[1][2] == G.mapLabel and G.resultChips.__points[1][2] == G.resultLabel and G.scopeChips.__points[1][2] == G.scopeLabel,
        "bg: each chip group sits right after its label")
    check(G.export and G.export:IsShown(), "bg: the Export button stays")
    local BG = HL.BattlegroundsScreen
    local byKey = {}
    for _, c in ipairs(BG.COLUMNS) do byKey[c.key] = c end
    check(byKey.rank.title == "Rank Points" and fits(byKey.rank.title, byKey.rank.w, W10), "bg: the column is Rank Points and fits")
    for key, words in pairs({ kb = "Killing blows", hk = "Honorable kills" }) do
        local hit = G.titleHits and G.titleHits[key]
        check(hit ~= nil, "bg: the " .. key .. " header has a tooltip frame")
        if hit then
            hit.__scripts.OnEnter(hit)
            check(tipLines()[1] == words, "bg: the " .. key .. " header says " .. words)
            hit.__scripts.OnLeave(hit)
        end
    end
    local pool = G.stack.pools.game
    check(pool[1].cells.honor:GetText() == "450*" and G.key:IsShown() and G.key:GetText():find("^%* "), "bg: a starred honor value shows its key under the table")
    pool[1].__scripts.OnEnter(pool[1])
    local starTip = table.concat(tipLines(), "\n")
    check(starTip:find("honor cap", 1, true), "bg: the starred row's tooltip says what the star means: " .. starTip)
    char.history = { { bgType = "WSG", timestamp = now - 200, result = "loss", duration = 300, honor = 100 } }
    Window:RefreshCurrent()
    check(not G.key:IsShown(), "bg: no star in view, no key")

    -- ── World PvP ──
    S.windowWorldKind = "all"
    -- stored out of time order on purpose
    char.worldLog = {
        { t = now - 100, kind = "kill", name = LONG_NAME, class = "MAGE", honor = 30, map = 1454, x = 50, y = 25, zone = ZONE, subzone = SUB },
        { t = now - 10, kind = "death", name = SECOND_NAME, class = "WARRIOR", zone = "Hillsbrad Foothills", subzone = "Southshore", map = 1424 },
        { t = now - 500, kind = "kill", name = "Plain", class = "ROGUE", zone = "Tanaris" },
        { t = now - 50, kind = "kill", name = "Mid", class = "PRIEST", zone = ZONE },
    }
    char.opponents = {
        [LONG_NAME] = { class = "MAGE", kills = 9, deaths = 1, lastSeen = now },
        [SECOND_NAME] = { class = "WARRIOR", kills = 8, deaths = 2, lastSeen = now - 5 },
    }
    S.windowTab = "world"
    Window:Show("world")
    local P = Window.frames.world.honorLogParts
    local fights = P.log.stack.pools.fight
    local WS = HL.WorldScreen
    local order = {}
    for i = 1, 4 do order[i] = fights[i].cells.player:GetText() end
    check(table.concat(order, "|") == SECOND_NAME .. "|Mid|" .. LONG_NAME .. "|Plain", "world: the log is newest first whatever the store's order: " .. table.concat(order, "|"))
    local last = math.huge
    local sorted = true
    for i = 1, 4 do
        local t = fights[i].honorLogFight.t
        if t > last then sorted = false end
        last = t
    end
    check(sorted, "world: the rows' times only go down")
    local cols = {}
    for _, c in ipairs(WS.COLUMNS) do cols[c.key] = c end
    check(fits(LONG_NAME, cols.player.w) and fits(SECOND_NAME, cols.player.w), "world: the audit's long names fit the Player column at the 12 point width")
    for i = 1, 2 do
        check(fights[i].cells.player.__wrapWidth == cols.player.w, "world: the Player cell is as wide as its column")
    end
    local hall = fights[3].place -- LONG_NAME's row: Orgrimmar, Hall of Legends
    check(hall.honorLogFull == SUB and not hall.honorLogCut and fits(SUB, cols.where.w - 16), "world: Where shows the subzone and it fits")
    check(hall.honorLogFullWhere == ZONE .. " \194\183 " .. SUB, "world: the full Zone and Subzone is kept for the tooltip")
    hall.__scripts.OnEnter(hall)
    check(table.concat(tipLines(), "\n"):find(ZONE .. " \194\183 " .. SUB, 1, true), "world: the place's tooltip has the whole place")
    hall.__scripts.OnLeave(hall)
    check(fights[2].place.honorLogFull == ZONE and not fights[2].place.honorLogFullWhere, "world: a place with no subzone shows the zone")
    local H = P.head
    check(H.rows[1].name:GetText() == LONG_NAME and H.rows[2].name:GetText() == SECOND_NAME, "world: head to head holds the long names")
    check(fits(LONG_NAME, H.rows[1].name.__wrapWidth) and fits(SECOND_NAME, H.rows[2].name.__wrapWidth), "world: head to head names fit their width")

    -- ── Players ──
    S.windowTab = "players"
    char.met = {
        [LONG_NAME] = { class = "MAGE", with = 0, withWins = 0, against = 4, againstWins = 1, kbBest = 3, last = now - 100 },
        [SECOND_NAME] = { class = "WARRIOR", with = 3, withWins = 2, against = 0, againstWins = 0, kbBest = 0, last = now - 200 },
    }
    S.windowPlayer = LONG_NAME
    Window:Show("players")
    local D = Window.frames.players.honorLogParts.detail
    local function shares(label, value)
        label, value = label:lower(), value:lower()
        if value:find(label, 1, true) then return true end
        for word in label:gmatch("%a+") do
            if #word >= 4 and value:find(word, 1, true) then return true end
        end
        return false
    end
    check(D.withLabel:GetText() == "On your team" and D.withValue:GetText() == "none yet" and not shares(D.withLabel:GetText(), D.withValue:GetText()),
        "players: no games on your team reads 'none yet', not the label again: " .. tostring(D.withValue:GetText()))
    check(shares("On your team", "No games on your team") and not shares("Against them", D.againstValue:GetText()), "players: the repeat check does catch a repeat")
    S.windowPlayer = SECOND_NAME
    Window:RefreshCurrent()
    check(D.againstLabel:GetText() == "Against them" and D.againstValue:GetText() == "none yet" and not shares(D.againstLabel:GetText(), D.againstValue:GetText()),
        "players: no games against them reads 'none yet': " .. tostring(D.againstValue:GetText()))
    check(not shares(D.withLabel:GetText(), D.withValue:GetText()), "players: a won-of line does not repeat its label")

    -- the detail spaces its sections the same whatever is shown: the next header is one gap below the last line
    S.windowPlayer = LONG_NAME
    Window:RefreshCurrent()
    local function y(el) return -el.__points[1][5] end
    check(D.kbValue:IsShown() and y(D.worldHeader) - y(D.kbValue) == 28, "players: with killing blows, the world header follows the last line by one gap")
    check(y(D.fightHeader) > y(D.worldHeader) and y(D.fightHeader) - y(D.lastSeen) == 28, "players: and the fights header follows the world part")
    check(y(D.fights[1].when) - y(D.fightHeader) == 24, "players: the fights start right under their header")
    -- a player seen only in the world: no battleground part, so the world part moves up and leaves no gap
    char.met = {}
    S.windowPlayer = LONG_NAME
    Window:RefreshCurrent()
    check(D.bgNone:IsShown() and y(D.worldHeader) - y(D.bgNone) == 28, "players: with no battleground games the world part moves up to follow it")
    check(y(D.worldHeader) < 150, "players: no large dead gap above the world header")
    local f1 = D.fights[1]
    check(f1.place:IsShown(), "players: the first fight has a place")
    local shown
    for _, f in ipairs(D.fights) do
        if f.place:IsShown() and f.place.honorLogFullWhere == ZONE .. " \194\183 " .. SUB then shown = f end
    end
    check(shown and shown.place.honorLogFull == SUB and not shown.place.honorLogCut and fits(SUB, 160 - 16),
        "players: the latest fights' place is the subzone, fits, and keeps the whole place for the tooltip")

    -- put it all back
    char.history, char.worldLog, char.opponents, char.met = save.history, save.log, save.opp, save.met
    S.windowTab, S.windowWorldKind, S.windowBattleground, S.windowResult, S.windowPlayer, S.viewMode =
        save.tab, save.kind, save.bg, save.result, save.player, save.view
end
