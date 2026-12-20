-- The small tracker (UI/Tracker.lua, design.md 5.11): the behaviours of the 2.0.2 small frame that stay (its close
-- button and the hint, the minimap menu entry, the options box, /honorlog mini), its settings round trip, the compact
-- and the expanded view, each number against the model, and a scan of the shipped code for the names of the files it
-- replaced. Called from run.lua as spec(ctx) with { check, HL, mock, ROOT, printed, slash } once the window works.
local function readFile(path)
    local f = assert(io.open(path, "r"))
    local text = f:read("*a")
    f:close()
    return text
end

return function(c)
    local check, HL, mock, ROOT, printed = c.check, c.HL, c.mock, c.ROOT, c.printed
    local T = HL.Tracker
    local S = HL.db.settings
    local commas = HL.Rank.FormatNumber
    local function text(fs) return tostring(fs:GetText() or "") end
    local function said(since) return table.concat(printed, "\n", since + 1) end
    local saved = {
        visible = S.frameVisible, expanded = S.frameExpanded, locked = S.frameLocked, point = S.framePoint, scale = S.frameScale,
        size = S.frameSize, resizable = S.frameResizable, cards = S.visibleCards, view = S.viewMode, rankBar = S.showRankBar,
    }
    local errorsBefore = #mock.handledErrors

    -- ── the card ──
    local frame = T.frame
    check(frame and frame:GetName() == "HonorLogTracker" and frame:GetFrameStrata() == "MEDIUM", "tracker: a Kit card in the medium layer")
    check(text(frame.honorLogTitleText) == "HonorLog" and frame.honorLogClose and frame.honorLogToggle, "tracker: a title, a close button and the rows button")
    local function walk(f, fn)
        fn(f)
        for _, child in ipairs(f.__children or {}) do walk(child, fn) end
    end
    local onUpdate = 0
    walk(frame, function(f) if f.__scripts and f.__scripts.OnUpdate then onUpdate = onUpdate + 1 end end)
    check(onUpdate == 0, "tracker: no OnUpdate anywhere in it")

    -- ── numbers against the model, compact first ──
    S.frameVisible, S.frameExpanded, S.showRankBar, S.viewMode = true, false, true, "character"
    local log = HL.db.char.honorLog
    log.day, log.weekEnd = tonumber(date("%Y%m%d", time())), time() + 86400
    log.today, log.week, log.session = 1234, 56789, 910
    HL.db.char.sessionTotalDuration = 7200
    HL.db.char.session.AV.honor, HL.db.char.session.AV.played, HL.db.char.session.AV.wins = 3000, 3, 2
    mock.rank = { level = 4, earned = 300, threshold = 1350 }
    mock.rankWindow.cap, mock.rankWindow.week, mock.rankWindow.prevCap, mock.rankWindow.noData = 6, 3, 5, false
    HL.Rank:Refresh()
    T:Update()
    local h = HL:GetHonorSummary()
    check(text(T.cells.today.value) == commas(h.today) and h.today == 1234, "tracker: honor today is the model's: " .. text(T.cells.today.value))
    check(text(T.cells.week.value) == commas(h.week) and h.week == 56789, "tracker: honor this week is the model's: " .. text(T.cells.week.value))
    check(text(T.cells.session.value) == commas(h.session) and h.session == 910, "tracker: honor this session is the model's: " .. text(T.cells.session.value))
    check(h.perHour > 0 and text(T.rateRow.value) == "about " .. commas(h.perHour), "tracker: honor an hour in battlegrounds is the model's: " .. text(T.rateRow.value))
    check(text(T.cells.today.label) == "Honor today" and text(T.cells.week.label) == "Honor this week" and text(T.cells.session.label) == "Honor this session",
        "tracker: each number says what it is")
    HL.db.char.sessionTotalDuration = 0
    HL.db.char.session.AV.honor, HL.db.char.session.AV.played, HL.db.char.session.AV.wins = 0, 0, 0
    T:Update()
    check(HL:GetHonorSummary().perHour == 0 and text(T.rateRow.value) == "Not measured yet", "tracker: no rate yet is said in words, not shown as 0")
    check(not T.rowsSection:IsShown() and (T.rowsHeight or 0) == 0, "tracker: compact by default, no battleground rows")
    local compactHeight = frame:GetHeight()

    -- the rank bar against the weekly cap
    local info = HL.Rank:GetInfo()
    check(T.rankShown and T.rankRow:IsShown(), "tracker: the Rank Points bar shows with data")
    check(text(T.rankRow.title) == "Rank 4: Master Sergeant" and text(T.rankRow.barText) == commas(info.points) .. " / " .. commas(info.threshold) .. " Rank Points"
        and text(T.rankRow.note) == "Weekly cap: rank 6", "tracker: the bar says the points and the weekly cap: " .. text(T.rankRow.barText) .. " / " .. text(T.rankRow.note))
    check(math.abs(T.rankRow.bar.honorLogFraction - info.percent / 100) < 1e-9, "tracker: the bar's fill is the rank's percent")
    mock.rankWindow.cap = 4
    HL.Rank:Refresh()
    info = HL.Rank:GetInfo()
    check(info.capped and text(T.rankRow.note) == "Capped at rank 4", "tracker: at the cap the bar says so in words: " .. text(T.rankRow.note))
    mock.rankWindow.cap = 6
    HL.Rank:Refresh()
    S.showRankBar = false
    T:Update()
    check(not T.rankShown and not T.rankRow:IsShown() and frame:GetHeight() < compactHeight, "tracker: the options can hide the rank bar")
    S.showRankBar = true
    mock.rankWindow.noData = true
    HL.Rank:Refresh()
    check(not T.rankShown and not T.rankRow:IsShown(), "tracker: no rank data, no bar")
    mock.rankWindow.noData = false
    HL.Rank:Refresh()
    check(T.rankShown, "tracker: the bar returns with the data")

    -- ── expanded: one row per battleground ──
    S.visibleCards = { AV = true, WSG = true, AB = true, DI = false, World = true }
    T.frame.honorLogToggle:GetScript("OnClick")(T.frame.honorLogToggle)
    check(S.frameExpanded == true and T.rowsSection:IsShown() and (T.rowsHeight or 0) > 0, "tracker: the rows button expands it")
    check(frame:GetHeight() > compactHeight, "tracker: expanded is taller than compact")
    for _, bgType in ipairs({ "AV", "WSG", "AB" }) do
        local row, stats = T.bgRows[bgType], HL:GetBGStats(bgType, "character")
        check(row:IsShown() and text(row.name) == HL:GetBGShortName(bgType), "tracker: a row for " .. bgType)
        if stats.played > 0 then
            check(text(row.games) == commas(stats.played) and text(row.record) == commas(stats.wins) .. " - " .. commas(stats.losses)
                and text(row.honor) == commas(stats.honorLifetime), "tracker: " .. bgType .. " games, won - lost and honor are the model's: " .. text(row.games) .. " " .. text(row.record) .. " " .. text(row.honor))
        else
            check(text(row.record) == "0 - 0", "tracker: a battleground never played reads 0 - 0")
        end
    end
    check(not T.bgRows.DI:IsShown(), "tracker: a battleground switched off in the options has no row")
    check(text(T.headerRow.games) == "Games" and text(T.headerRow.record) == "Won - lost" and text(T.headerRow.honor) == "Honor", "tracker: the columns are named")
    check(T.worldRow:IsShown() and text(T.worldRow.text):find("World PvP: ", 1, true), "tracker: the world PvP line shows")
    S.visibleCards.World = false
    T:Update()
    check(not T.worldRow:IsShown(), "tracker: the world PvP line follows its option")
    S.visibleCards = { AV = true, WSG = true, AB = true, DI = true, World = true }
    S.viewMode = "account"
    T:Update()
    local acct = HL:GetBGStats("AV", "account")
    check(text(T.headerRow.name) == "Account-wide" and (acct.played == 0 or text(T.bgRows.AV.games) == commas(acct.played)), "tracker: the account view reads the account's totals")
    S.viewMode = "character"
    T:Update()
    check(T.bgRows.DI:IsShown(), "tracker: every battleground has its row")
    T.frame.honorLogToggle:GetScript("OnClick")(T.frame.honorLogToggle)
    check(S.frameExpanded == false and not T.rowsSection:IsShown() and frame:GetHeight() == compactHeight, "tracker: pressed again it is compact again")

    -- ── no OnUpdate: a ticker, and only in a battleground while it is shown ──
    local realIn = HL.IsInBG
    local tickers = #mock.tickers
    HL.IsInBG = function() return true end
    T:Update()
    check(T.ticker ~= nil and #mock.tickers == tickers + 1, "tracker: inside a battleground a ticker keeps the clock")
    T:SetShown(false)
    check(T.ticker == nil and mock.tickers[#mock.tickers].cancelled, "tracker: hidden, the ticker is cancelled")
    T:SetShown(true)
    HL.IsInBG = function() return false end
    T:Update()
    check(T.ticker == nil, "tracker: outside a battleground there is no ticker")
    HL.IsInBG = realIn

    -- ── the close button: hides it, remembers, says the way back once ──
    T:SetShown(true)
    local before = #printed
    frame.honorLogClose:GetScript("OnClick")(frame.honorLogClose)
    local line = said(before)
    check(not frame:IsShown() and S.frameVisible == false, "tracker: its close button hides it and the setting remembers")
    check(line:find("/honorlog mini", 1, true) and line:find("right-click menu", 1, true) and line:find("options", 1, true), "tracker: closing it says every way back")
    local _, hints = line:gsub("Small tracker hidden", "")
    check(hints == 1, "tracker: the hint is printed once: " .. hints)

    -- ── the minimap menu entry: its label follows the state ──
    local function menuTexts()
        T:ShowMenu()
        local out = {}
        for _, info in ipairs(mock.openDropdown(_G.HonorLogTrackerMenu)) do out[#out + 1] = info.text end
        return table.concat(out, "|")
    end
    check(menuTexts():find("Show small tracker", 1, true) and not menuTexts():find("Hide small tracker", 1, true), "tracker: closed, the menu offers Show small tracker")
    T:ShowMenu()
    check(mock.pickDropdown(_G.HonorLogTrackerMenu, "Show small tracker") and frame:IsShown() and S.frameVisible == true, "tracker: the menu entry brings it back")
    check(menuTexts():find("Hide small tracker", 1, true) and not menuTexts():find("Show small tracker", 1, true), "tracker: open, the menu offers Hide small tracker")
    before = #printed
    mock.pickDropdown(_G.HonorLogTrackerMenu, "Hide small tracker")
    check(not frame:IsShown() and S.frameVisible == false and #printed == before, "tracker: the same entry hides it, and says nothing")
    -- the broker's right click opens the same menu
    local opened = false
    local realShow = T.ShowMenu
    T.ShowMenu = function() opened = true end
    HL.ldb.OnClick(nil, "RightButton")
    T.ShowMenu = realShow
    check(opened, "tracker: the minimap button's right click opens the menu")
    local entries = menuTexts()
    for _, wanted in ipairs({ "Open HonorLog", "Lock frame", "Turn resizing off", "Reset frame size", "Print stats", "Reset today", "Reset stats", "Export data", "Options", "Close" }) do
        check(entries:find(wanted, 1, true), "tracker: the menu keeps its entry " .. wanted)
    end

    -- ── the options box ──
    local box = HL.optionsPanel.trackerCheck
    local boxState
    box.SetChecked = function(_, v) boxState = v end
    HL.optionsPanel:GetScript("OnShow")(HL.optionsPanel)
    check(boxState == false, "tracker: the options box shows the setting each time the panel opens")
    box.GetChecked = function() return true end
    box:GetScript("OnClick")(box)
    check(frame:IsShown() and S.frameVisible == true, "tracker: ticking the options box shows it")
    box.GetChecked = function() return false end
    box:GetScript("OnClick")(box)
    check(not frame:IsShown() and S.frameVisible == false, "tracker: clearing the options box hides it")
    local lock = _G.HonorLogLockCheck
    lock.GetChecked = function() return true end
    lock:GetScript("OnClick")(lock)
    check(S.frameLocked == true, "tracker: the lock box sets frameLocked")
    lock.GetChecked = function() return false end
    lock:GetScript("OnClick")(lock)
    check(S.frameLocked == false, "tracker: and clears it")

    -- ── /honorlog mini ──
    SlashCmdList.HONORLOG("mini")
    check(frame:IsShown() and S.frameVisible == true, "tracker: /honorlog mini brings it back")
    SlashCmdList.HONORLOG("mini")
    check(not frame:IsShown() and S.frameVisible == false, "tracker: and takes it away")

    -- ── moving: a locked tracker stays, an unlocked one saves where it was left ──
    T:SetShown(true)
    local moves = 0
    frame.StartMoving = function() moves = moves + 1 end
    T:SetLocked(true)
    frame:GetScript("OnDragStart")(frame)
    check(moves == 0, "tracker: a locked tracker does not move")
    S.framePoint = nil
    frame:GetScript("OnDragStop")(frame)
    check(S.framePoint == nil, "tracker: a stop without a start saves nothing")
    T:SetLocked(false)
    frame:GetScript("OnDragStart")(frame)
    check(moves == 1, "tracker: an unlocked tracker moves")
    frame:ClearAllPoints()
    frame:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 120, -80)
    frame:GetScript("OnDragStop")(frame)
    check(S.framePoint and S.framePoint[1] == "TOPLEFT" and S.framePoint[3] == "TOPLEFT" and S.framePoint[4] == 120 and S.framePoint[5] == -80, "tracker: it saves its position")
    frame.StartMoving = nil
    -- a part that drags too
    local cell = T.cells.today
    T:SetLocked(true)
    check(cell:GetScript("OnDragStart") ~= nil, "tracker: the numbers drag the card as well")
    T:SetLocked(false)

    -- ── settings round trip: framePoint, frameScale, frameLocked, frameExpanded, frameSize ──
    S.framePoint, S.frameScale, S.frameLocked, S.frameExpanded, S.frameVisible, S.frameSize = { "TOPLEFT", nil, "TOPLEFT", 120, -80 }, 1.4, true, true, true, { 360, 200 }
    local realDB, realChar = HonorLogDB, HonorLogCharDB
    local fixture = dofile(ROOT .. "/Tests/fixtures/v2_savedvars.lua")
    for _, key in ipairs({ "framePoint", "frameScale", "frameLocked", "frameExpanded", "frameVisible", "frameSize", "viewMode" }) do
        fixture.global.settings[key] = HL.Util.DeepCopy(S[key])
    end
    HonorLogDB, HonorLogCharDB = fixture.global, fixture.char
    HL:InitializeDB()
    local S2 = HL.db.settings
    check(S2.framePoint[1] == "TOPLEFT" and S2.framePoint[4] == 120 and S2.frameScale == 1.4 and S2.frameLocked == true, "tracker: the settings come back with the fixture")
    T.frame = nil
    T:Init()
    local f2 = T.frame
    check(f2 and f2 ~= frame and f2:IsShown(), "tracker: a reload builds the card and shows it when frameVisible")
    local point, _, relPoint, x, y = f2:GetPoint()
    check(point == "TOPLEFT" and relPoint == "TOPLEFT" and x == 120 and y == -80, "tracker: framePoint is restored")
    check(f2:GetScale() == 1.4, "tracker: frameScale is restored")
    check(f2:GetWidth() == 360, "tracker: the saved width is restored")
    check(S2.frameLocked == true and f2.honorLogGrip:IsShown() == false, "tracker: frameLocked holds, and the size grip is hidden while it does")
    local moved = 0
    f2.StartMoving = function() moved = moved + 1 end
    f2:GetScript("OnDragStart")(f2)
    check(moved == 0, "tracker: frameLocked is honoured after a reload")
    check(S2.frameExpanded == true and T.rowsSection:IsShown(), "tracker: frameExpanded is restored")
    S2.frameVisible = false
    T.frame = nil
    T:Init()
    check(T.frame == nil, "tracker: frameVisible false builds nothing at login")
    HonorLogDB, HonorLogCharDB = realDB, realChar
    HL:InitializeDB()
    S = HL.db.settings
    T.frame = f2
    frame = f2
    -- the scale slider and the reset button
    HL.Tracker:SetScale(0.8)
    check(frame:GetScale() == 0.8, "tracker: the scale slider's call sets the scale")
    T:ResetPosition()
    check(frame:GetScale() == 1 and S.frameScale == 1 and S.framePoint[1] == "CENTER", "tracker: Reset frame puts it back")
    T:SetResizable(false)
    check(S.frameResizable == false and not frame.honorLogGrip:IsShown(), "tracker: resizing off hides the grip")
    T:SetResizable(true)
    S.frameSize = { 400, 100 }
    T:ResetSize()
    check(S.frameSize == nil and frame:GetWidth() == 290, "tracker: Reset frame size restores the default width")

    -- ── a part that fails does not stop the others ──
    S.frameVisible = true
    T:SetShown(true)
    local realSummary = HL.GetHonorSummary
    HL.GetHonorSummary = function() error("boom") end
    local handled = #mock.handledErrors
    T:Update()
    check(#mock.handledErrors == handled + 1 and T.rankShown, "tracker: a failing part is reported and the rank bar still draws")
    HL.GetHonorSummary = realSummary
    mock.handledErrors[#mock.handledErrors] = nil

    -- ── the source: none of the names of the removed files is left in the shipped code ──
    local OLD = { "InitializeMainFrame", "UpdateMainFrame", "UpdateGoalsPanel", "InitializeGoalsUI", "InitializeRankUI", "UpdateRankUI",
        "ShowContextMenu", "SetMainFrameShown", "ToggleMainFrame", "ToggleExpanded", "SetExpanded", "UpdateCompactView", "UpdateGoalsCompact",
        "ShowBGTooltip", "ShowWorldTooltip", "ResetFrameSize", "SwitchTab", "ShowGoalPicker", "TotalsText", "mainFrame", "rankUI",
        "HonorLogMainFrame", "HonorLogContextMenu", "HonorLogGoalPicker", "HonorLog%.Theme[^%w_]", "GetBGColor", "GetBGGlow", "CURRENCY_ICONS",
        "BG_GLOW_COLORS", "HonorLog%.Layout" }
    local shipped = {}
    for line in io.lines(ROOT .. "/HonorLog.toc") do
        if not line:find("^%s*#") and not line:find("^%s*$") then
            local file = line:gsub("\\", "/"):gsub("%s+$", "")
            if file:find("%.lua$") and not file:find("^Libs/") then shipped[#shipped + 1] = file end
        end
    end
    local found = {}
    for _, file in ipairs(shipped) do
        local code = readFile(ROOT .. "/" .. file):gsub("%-%-[^\n]*", "")
        for _, name in ipairs(OLD) do
            if code:find(name) then found[#found + 1] = file .. ": " .. name end
        end
    end
    check(#shipped > 30 and #found == 0, "tracker: no name from the removed files is referenced: " .. table.concat(found, ", "))
    check(not io.open(ROOT .. "/UI/MainFrame.lua") and not io.open(ROOT .. "/UI/GoalsPanel.lua"), "tracker: the two 1.x files are gone")
    local toc = readFile(ROOT .. "/HonorLog.toc")
    check(not toc:find("MainFrame", 1, true) and not toc:find("GoalsPanel", 1, true), "tracker: the toc no longer lists them")

    check(#mock.handledErrors == errorsBefore, "tracker: nothing reached the error handler: " .. tostring(mock.handledErrors[errorsBefore + 1]))
    S.frameVisible, S.frameExpanded, S.frameLocked, S.framePoint, S.frameScale = saved.visible, saved.expanded, saved.locked, saved.point, saved.scale
    S.frameSize, S.frameResizable, S.visibleCards, S.viewMode, S.showRankBar = saved.size, saved.resizable, saved.cards, saved.view, saved.rankBar
    if S.frameVisible then T:SetShown(true) else T:SetShown(false) end
end
