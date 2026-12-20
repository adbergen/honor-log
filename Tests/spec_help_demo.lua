-- The How it works card and the demo: the ? button opens the card, which has one paragraph for each number; the
-- demo fills every screen with sample data and changes not one byte of the saved variables, and it ends on a
-- second run, on closing the window, on entering an instance, on a real PvP event and on logout.
-- Called from run.lua as spec(check, HL, mock) once the addon is loaded and the window works.
return function(check, HL, mock)
    local Window, Demo, Help = HL.Window, HL.Demo, HL.Help
    local slash = SlashCmdList.HONORLOG
    local savedRun = mock.runShowScripts
    mock.runShowScripts = true -- Hide runs OnHide, as in the client
    check(Demo and Help, "help: the modules exist")

    local function deepEqual(a, b, seen)
        if type(a) ~= type(b) then return false end
        if type(a) ~= "table" then return a == b end
        seen = seen or {}
        if seen[a] == b then return true end
        seen[a] = b
        for k, v in pairs(a) do if not deepEqual(v, b[k], seen) then return false end end
        for k in pairs(b) do if a[k] == nil then return false end end
        return true
    end

    -- ── the card ──
    Window:Show()
    check(Window.helpButton ~= nil, "help: the title bar has a ? button")
    Window.helpButton.__scripts.OnClick(Window.helpButton)
    check(Help:IsShown(), "help: the ? opens the card")
    local parts = Help.card.honorLogParts
    check(#parts == 7, "help: one paragraph for each of seven numbers: " .. #parts)
    local heads = {}
    for i, p in ipairs(parts) do
        heads[i] = p.head:GetText()
        local t = p.text:GetText()
        check(t ~= "" and not t:find("!", 1, true) and not t:find("\226\128\148", 1, true) and not t:find("~", 1, true),
            "help: paragraph " .. i .. " follows the copy rules")
    end
    check(table.concat(heads, "|") == "Honor|Marks|Rank Points|Reputation|Estimates|What is saved|What is shared", "help: the headings " .. table.concat(heads, "|"))
    check(parts[7].text:GetText():find("Nothing leaves your computer", 1, true), "help: it says nothing is shared")
    check(Help.card:GetHeight() > 200 and Help.card:GetHeight() < 540, "help: the card fits in the window: " .. tostring(Help.card:GetHeight()))
    Window.helpButton.__scripts.OnClick(Window.helpButton)
    check(not Help:IsShown(), "help: the ? closes it again")
    Help:Show()
    Window:Hide()
    check(not Help:IsShown(), "help: closing the window closes the card")

    -- ── the demo ──
    local realDb, realGlobal, realChar = HL.db, HonorLogDB, HonorLogCharDB
    local copyGlobal, copyChar = HL.Util.DeepCopy(HonorLogDB), HL.Util.DeepCopy(HonorLogCharDB)
    local realFns = {
        info = HL.Rank.GetInfo, honor = HL.GetCurrentHonor, summary = HL.GetHonorSummary, marks = HL.GetCurrentMarks,
        rep = HL.GetReputationProgress, key = HL.GetCharacterKey, say = HL.Say, shows = HL.Moments.Shows,
    }
    local errorsBefore = #mock.handledErrors
    local function unchanged(label)
        check(HonorLogDB == realGlobal and HonorLogCharDB == realChar, "demo: " .. label .. ": the saved variables are the same tables")
        check(deepEqual(HonorLogDB, copyGlobal), "demo: " .. label .. ": HonorLogDB is deep-equal to its copy")
        check(deepEqual(HonorLogCharDB, copyChar), "demo: " .. label .. ": HonorLogCharDB is deep-equal to its copy")
    end
    local function restored(label, handled)
        check(not Demo.active and HL.db == realDb, "demo: " .. label .. ": the real db is back")
        check(HL.Rank.GetInfo == realFns.info and HL.GetCurrentHonor == realFns.honor and HL.GetHonorSummary == realFns.summary
            and HL.GetCurrentMarks == realFns.marks and HL.GetReputationProgress == realFns.rep and HL.GetCharacterKey == realFns.key
            and HL.Say == realFns.say and HL.Moments.Shows == realFns.shows, "demo: " .. label .. ": every replaced function is back")
        check(not Window.demoStrip or not Window.demoStrip:IsShown(), "demo: " .. label .. ": the strip is gone")
        -- an event that ended the demo is then handled for real, which may write to the player's own data
        if handled then
            check(HonorLogDB == realGlobal and HonorLogCharDB == realChar, "demo: " .. label .. ": the saved variables are the same tables")
            copyGlobal, copyChar = HL.Util.DeepCopy(HonorLogDB), HL.Util.DeepCopy(HonorLogCharDB)
        else
            unchanged(label)
        end
    end
    local function signature()
        local out = {}
        for _, g in ipairs(HL.db.char.history) do out[#out + 1] = g.bgType .. g.result .. g.honor .. g.duration end
        return table.concat(out, ",")
    end

    slash("demo")
    check(Demo.active and HL.db ~= realDb, "demo: /honorlog demo starts it")
    check(Window:IsShown() and Window.demoStrip:IsShown(), "demo: the window is open with the strip")
    check(Window.demoStrip.honorLogText:GetText() == "Sample data. Nothing is saved." and Window.demoStrip.honorLogExit:GetText() == "Exit",
        "demo: the strip says so and has an Exit button")
    unchanged("running")
    check(#HL.db.char.history == 26 and #HL.db.global.history == 26, "demo: 26 sample games: " .. #HL.db.char.history)
    local first = signature()
    local info = HL.Rank:GetInfo()
    check(info.rank == 6 and info.weekCapRank == 7 and HL:GetCurrentHonor() == 18400 and HL:GetCurrentMarks("AB") == 31
        and HL:GetHonorSummary().current == 18400, "demo: honor, marks and rank read as sample values")
    check(HL:GetReputationProgress(509).standing == 5, "demo: the reputation reads as a sample")
    check(HL.db.char.worldPvP.kills > 0 and HL.db.char.worldPvP.deaths > 0 and next(HL.db.char.opponents) and #HL.db.char.worldLog > 0, "demo: world PvP has data")
    check(HL:GetCharacterKey() == "Aldric" and #HL.Characters:GetList() == 4, "demo: four characters, the first one Aldric")
    check(HL.Met:GetCount() > 0, "demo: players met")
    check(#HL.db.char.goals.items == 3, "demo: three gear goals: " .. #HL.db.char.goals.items)
    check(HL.Characters.Snapshot ~= nil and select(2, HL.Characters:Snapshot()) == nil, "demo: the snapshot leaves the sample as it is")
    for _, def in ipairs(Window.screens) do
        Window:ShowScreen(def.key)
        Window:RefreshCurrent()
    end
    check(#mock.handledErrors == errorsBefore, "demo: every screen refreshes on sample data without an error: " .. tostring(mock.handledErrors[errorsBefore + 1]))
    -- a game recorded during the demo lands in the sample only
    HL:RecordGame("AB", true, 600, 400, 3, { result = "win" })
    check(#HL.db.char.history == 27, "demo: a game recorded in the demo is in the sample")
    unchanged("after a recorded game")
    HL:RecordWorldKill("Nobody", "MAGE", false)
    unchanged("after a recorded kill")

    slash("demo")
    restored("second run")
    check(#realChar.history == #copyChar.history, "demo: the real history is as long as before")

    -- the same sample every time
    slash("demo")
    check(signature() == first, "demo: the sample is the same each time")
    Window:Hide()
    restored("closing the window")

    -- the Exit button
    slash("demo")
    Window.demoStrip.honorLogExit.__scripts.OnClick(Window.demoStrip.honorLogExit)
    restored("Exit")

    -- an instance ends it, and it will not start inside one
    slash("demo")
    mock.setInstance("Some Dungeon", "party", 100)
    mock.fireEvent("PLAYER_ENTERING_WORLD")
    restored("entering an instance", true)
    slash("demo")
    check(not Demo.active, "demo: it does not start in an instance")
    mock.setInstance("Stormwind City", "none", 0)

    -- a real PvP event ends it before the event is handled
    slash("demo")
    mock.fireEvent("PLAYER_PVP_KILLS_CHANGED")
    restored("a kill", true)

    -- logout ends it ahead of the logout handler, which then stamps the real character
    local wasLogout, lastGameTime = realChar.wasLogout, realChar.lastGameTime
    slash("demo")
    mock.fireEvent("PLAYER_LOGOUT")
    check(not Demo.active and HL.db == realDb and realChar.wasLogout == true, "demo: logout ends it and the real character is stamped")
    realChar.wasLogout, realChar.lastGameTime = wasLogout, lastGameTime
    copyChar.wasLogout, copyChar.lastGameTime = wasLogout, lastGameTime
    unchanged("logout")

    -- nothing of the sample is reachable now
    for _, def in ipairs(Window.screens) do
        Window:ShowScreen(def.key)
        Window:RefreshCurrent()
    end
    local names = {}
    for _, c in ipairs(HL.Characters:GetList()) do names[c.name or c.key] = true end
    check(not names.Aldric and not names.Brannic, "demo: no sample character is left")
    check(#HL:GetHistory("character", 100) == math.min(100, #realChar.history) and HL.Met:GetCount() == (type(realChar.met) == "table" and (function() local n = 0 for _ in pairs(realChar.met) do n = n + 1 end return n end)() or 0),
        "demo: the screens read the player's own history and players again")
    check(#mock.handledErrors == errorsBefore, "demo: no error reached the handler: " .. tostring(mock.handledErrors[errorsBefore + 1]))
    -- ── the sample fits the player's own side, the live honor cap and a level 60 character ──
    local realFaction = mock.faction
    for _, faction in ipairs({ "Horde", "Alliance" }) do
        mock.faction = faction
        slash("demo")
        local label = "demo as " .. faction
        check(Demo.active, label .. ": starts")
        check(HL:GetHonorCap() == 25000 and HL:GetCurrentHonor() < 25000 and HL:GetHonorSummary().week < 25000, label .. ": honor stays under the live cap of 25,000")
        local goals = HL.db.char.goals.items
        check(#goals >= 1, label .. ": has goals")
        for _, goal in ipairs(goals) do
            local data = HL.GearDB[goal.itemID]
            check(not data.faction or data.faction == faction, label .. ": goal " .. goal.itemID .. " is " .. tostring(data.faction))
        end
        for _, g in ipairs(HL.db.char.history) do
            if g.rep then check(g.rep.faction == HL.BG_REP_FACTIONS[g.bgType][faction], label .. ": the reputation is the player's side") end
        end
        local week = HL:GetRankWeek()
        local inWeek = 0
        local weekStart = time() + HL.Rank:GetInfo().secondsToWeeklyReset - 7 * 86400
        for _, g in ipairs(HL.db.char.history) do if g.timestamp >= weekStart then inWeek = inWeek + (g.rankPoints or 0) end end
        check(week.points == inWeek and inWeek > 0, label .. ": this rank week counts the week's games: " .. week.points .. " of " .. inWeek)
        check(Window.leftText:GetText():find("Aldric", 1, true) and Window.leftText:GetText():find("Level 60", 1, true), label .. ": the title bar shows the sample: " .. tostring(Window.leftText:GetText()))
        local levelRow
        for _, gp in ipairs(HL:GetAllGoalsProgress()) do
            for _, row in ipairs(gp.rows or {}) do if row.kind == "level" then levelRow = row end end
        end
        check(not levelRow or levelRow.current == 60, label .. ": a goal reads level 60")
        local lossPoints = {}
        for _, g in ipairs(HL.db.char.history) do if g.result == "loss" then lossPoints[g.rankPoints] = true end end
        local kinds = 0
        for _ in pairs(lossPoints) do kinds = kinds + 1 end
        check(kinds > 3, label .. ": losses give different Rank Points: " .. kinds)
        slash("demo")
        check(not Window.leftText:GetText():find("Aldric", 1, true), label .. ": the real name is back")
    end
    mock.faction = realFaction

    -- the goal label is cut and has a tooltip, so it never runs into its value
    slash("demo")
    Window:ShowScreen("overview")
    Window:RefreshCurrent()
    local goalRows = Window.frames.overview.honorLogParts.goal.rows
    check(goalRows.frames and goalRows.frames[1].label.GetWidth and goalRows.frames[1].label:GetWidth() < 196, "demo: the goal label has a fixed width")
    slash("demo")
    mock.runShowScripts = savedRun
end
