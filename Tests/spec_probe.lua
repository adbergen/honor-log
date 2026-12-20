--[[ HonorLog - Tests/spec_probe.lua

    The probe's recording of battleground widgets, nearby players and duels (Modules/Probe.lua), run under the
    Forever-shaped mock. Loaded from Tests/run.lua with the addon namespace, the mock and the shared check().

    Covers: nothing is recorded while disarmed; widget info is stored with secrets as "<secret>"; the per-widget
    sample gap and the sample cap; a function or event listed as restricted is never called or registered;
    nearby samples dedupe, cap and never hold a secret as a plain string; duel system messages built from the
    client's global strings are recognised.
]]

return function(ctx)
    local HonorLog, mock, check, printed = ctx.HonorLog, ctx.mock, ctx.check, ctx.printed
    local Probe = HonorLog.Probe
    local SECRET, SKIPPED = "<secret>", "skipped: restricted"

    local function containsSecret(t, seen)
        seen = seen or {}
        if seen[t] then return false end
        seen[t] = true
        for k, v in pairs(t) do
            if issecretvalue(k) or issecretvalue(v) then return true end
            if type(v) == "table" and containsSecret(v, seen) then return true end
        end
        return false
    end

    -- Start clean: only this module's own frame may hear events, and its saved table is its own.
    local saved = {
        probe = HonorLogDB.probe, now = mock.now, units = mock.units, instance = mock.instance,
        inInstance = mock.inInstance, widgets = mock.widgets,
    }
    for _, f in ipairs(mock.frames) do
        if f.__name == "HonorLogProbeFrame" then f:UnregisterAllEvents() end
    end
    HonorLogDB.probe = {}
    mock.now = 1000
    mock.units = {}
    mock.widgets = { sets = { topCenter = 100, belowMinimap = 101, powerBar = 102, objectiveTracker = 103 }, bySet = {}, info = {}, calls = {} }
    mock.setInstance("Stormwind City", "none", 0)
    mock.inInstance = false

    Probe:SetArmed(true)
    local pf
    for _, f in ipairs(mock.frames) do
        if f.__name == "HonorLogProbeFrame" and f.__events.UPDATE_UI_WIDGET then pf = f end
    end
    check(pf, "probe spec: the armed probe frame exists ")
    local function fire(event, ...) pf.__scripts.OnEvent(pf, event, ...) end
    local function p() return HonorLogDB.probe end

    for _, event in ipairs({ "UPDATE_UI_WIDGET", "UPDATE_ALL_UI_WIDGETS", "NAME_PLATE_UNIT_ADDED", "PLAYER_TARGET_CHANGED",
        "UPDATE_MOUSEOVER_UNIT", "DUEL_REQUESTED", "DUEL_INBOUNDS", "DUEL_OUTOFBOUNDS", "DUEL_FINISHED", "CHAT_MSG_SYSTEM" }) do
        check(pf.__events[event], "probe spec: " .. event .. " is registered while armed")
    end

    -- A battleground with widgets in the top-centre set and one in the objective set.
    local function setUpBattleground()
        mock.setInstance("Warsong Gulch", "pvp", 489)
        mock.inInstance = true
        mock.widgets.bySet[100] = {
            { widgetID = 11, widgetSetID = 100, widgetType = 2 },  -- StatusBar: the mock has its getter
            { widgetID = 12, widgetSetID = 100, widgetType = 3 },  -- DoubleStatusBar
            { widgetID = 13, widgetSetID = 100, widgetType = 8 },  -- TextWithState: the mock has no getter
        }
        mock.widgets.bySet[103] = { { widgetID = 14, widgetSetID = 103, widgetType = 16 } }
        mock.widgets.info[11] = { barValue = 5, barMax = 100, text = "Alliance 0/3" }
        mock.widgets.info[12] = { leftBarValue = mock.newSecret(), rightBarValue = 7 }
        mock.widgets.info[13] = { text = "never read" }
    end
    local function samplesOf(rec, id)
        local n = 0
        for _, s in ipairs(rec.samples) do if s.widgetID == id then n = n + 1 end end
        return n
    end

    -- Disarmed: events that still reach the handler record nothing and call nothing.
    do
        setUpBattleground()
        mock.units.nameplate1 = { name = "Foe", guid = "Player-9-1", enemy = true }
        Probe:SetArmed(false)
        check(not pf.__events.UPDATE_UI_WIDGET, "probe spec: disarming unregisters the new events")
        mock.fireEvent("UPDATE_ALL_UI_WIDGETS")
        fire("UPDATE_ALL_UI_WIDGETS")
        fire("PLAYER_ENTERING_WORLD", false, false)
        fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
        fire("PLAYER_TARGET_CHANGED")
        fire("DUEL_REQUESTED", "Foe")
        fire("CHAT_MSG_SYSTEM", "text")
        check(p().widgets == nil and p().nearby == nil and p().duels == nil and p().nearbyStats == nil and p().duelStats == nil,
            "probe spec: nothing is recorded while disarmed")
        check(next(mock.widgets.calls) == nil, "probe spec: no widget function is called while disarmed")
        Probe:SetArmed(true)
        mock.units = {}
    end

    -- Widgets.
    do
        setUpBattleground()
        fire("PLAYER_ENTERING_WORLD", false, false)
        local rec = p().widgets and p().widgets[489]
        check(rec and rec.setID == 100 and rec.name == "Warsong Gulch", "probe spec: the battleground's widget record is stored under its map id")
        check(rec.sets.belowMinimap == 101 and rec.sets.powerBar == 102 and rec.sets.topCenter == 100, "probe spec: the other widget sets are read")
        local w = rec.widgets[11]
        check(w and w.typeName == "StatusBar" and w.getter == "GetStatusBarWidgetVisualizationInfo" and w.set == "topCenter" and w.updates == 1,
            "probe spec: a widget records its type, getter and set")
        check(w.firstInfo.barValue.v == 5 and w.firstInfo.barValue.t == "number" and w.lastInfo.text.v == "Alliance 0/3",
            "probe spec: plain info fields keep value and type")
        local lb = rec.widgets[12].firstInfo.leftBarValue
        check(lb.v == SECRET and lb.secret == true and lb.t == "table" and rec.widgets[12].firstInfo.rightBarValue.v == 7,
            "probe spec: a secret field is stored as <secret> next to its type name")
        check(rec.widgets[13].lastInfo == "unavailable" and rec.widgets[14].set == "objectiveTracker" and rec.widgets[14].lastInfo == "unavailable",
            "probe spec: a getter the client lacks is recorded as unavailable")
        check(rec.getters.GetStatusBarWidgetVisualizationInfo == true and rec.getters.GetTextWithStateWidgetVisualizationInfo == false,
            "probe spec: the record says which visualization getters exist")
        check(#rec.samples == 4 and not containsSecret(p()), "probe spec: one first sample per widget, and no secret in the saved data")

        -- One sample per widget per 10 seconds, and only for a change.
        mock.widgets.info[11].barValue = 6
        mock.now = 1005
        fire("UPDATE_ALL_UI_WIDGETS")
        check(rec.widgets[11].updates == 2 and rec.widgets[11].lastInfo.barValue.v == 6 and samplesOf(rec, 11) == 1,
            "probe spec: a change inside the 10 s gap updates lastInfo but adds no sample")
        mock.now = 1011
        fire("UPDATE_ALL_UI_WIDGETS")
        check(samplesOf(rec, 11) == 2 and samplesOf(rec, 12) == 1, "probe spec: after the gap the changed widget is sampled, an unchanged one is not")
        for i = 1, 10 do
            mock.widgets.info[11].barValue = 100 + i
            fire("UPDATE_ALL_UI_WIDGETS")
        end
        check(samplesOf(rec, 11) == 2, "probe spec: a burst of updates in one instant adds no sample")

        -- The UPDATE_UI_WIDGET payload reads just that widget.
        mock.widgets.calls = {}
        fire("UPDATE_UI_WIDGET", { widgetID = 11, widgetSetID = 100, widgetType = 2 })
        check(mock.widgets.calls.GetStatusBarWidgetVisualizationInfo == 1 and mock.widgets.calls.GetAllWidgetsBySetID == nil,
            "probe spec: UPDATE_UI_WIDGET reads only its own widget")
        fire("UPDATE_UI_WIDGET", mock.newSecret())
        check(mock.widgets.calls.GetAllWidgetsBySetID == 4, "probe spec: a secret payload falls back to a full scan")

        -- The sample ring holds 60.
        for i = 1, 100 do
            mock.now = mock.now + 11
            mock.widgets.info[11].barValue = 1000 + i
            fire("UPDATE_ALL_UI_WIDGETS")
        end
        check(#rec.samples == 60 and rec.samples[60].info.barValue.v == 1100, "probe spec: the widget samples cap at 60, newest last")
        check(not containsSecret(p()), "probe spec: still no secret in the saved data")

        -- Outside a battleground nothing is read.
        mock.setInstance("Stormwind City", "none", 0)
        mock.widgets.calls = {}
        fire("UPDATE_ALL_UI_WIDGETS")
        fire("ZONE_CHANGED_NEW_AREA")
        check(next(mock.widgets.calls) == nil, "probe spec: no widget function is called outside a battleground")

        -- A function the docs flag restricted is never called; the record says it was skipped.
        setUpBattleground()
        Probe.restrictedFunctions["C_UIWidgetManager.GetStatusBarWidgetVisualizationInfo"] = "HasRestrictions"
        mock.widgets.calls = {}
        mock.now = mock.now + 100
        fire("UPDATE_ALL_UI_WIDGETS")
        check(mock.widgets.calls.GetStatusBarWidgetVisualizationInfo == nil and mock.widgets.calls.GetDoubleStatusBarWidgetVisualizationInfo == 1,
            "probe spec: a restricted visualization getter is never called, the others still are")
        check(rec.widgets[11].lastInfo == SKIPPED, "probe spec: a skipped widget read is recorded as skipped: restricted")
        Probe.restrictedFunctions["C_UIWidgetManager.GetStatusBarWidgetVisualizationInfo"] = nil
        Probe.restrictedFunctions["C_UIWidgetManager.GetTopCenterWidgetSetID"] = "HasRestrictions"
        mock.widgets.calls = {}
        fire("UPDATE_ALL_UI_WIDGETS")
        check(mock.widgets.calls.GetTopCenterWidgetSetID == nil and rec.sets.topCenter == SKIPPED and rec.setID == nil and mock.widgets.calls.GetBelowMinimapWidgetSetID == 1,
            "probe spec: a restricted set getter is never called and its set is recorded as skipped")
        Probe.restrictedFunctions["C_UIWidgetManager.GetTopCenterWidgetSetID"] = nil
        mock.setInstance("Stormwind City", "none", 0)
        mock.inInstance = false
    end

    -- Nearby players.
    do
        local nearby = function() return p().nearby or {} end
        mock.now = 5000
        mock.units.nameplate1 = { name = "Foe One", class = "Rogue", enemy = true, guid = "Player-1-A", level = 58, guild = "The Gang", dead = false }
        fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
        local s = nearby()[1]
        check(s and #nearby() == 1 and s.source == "nameplate" and s.inInstance == false and s.unit == "nameplate1", "probe spec: a name plate player is sampled")
        local f = s.fields
        check(f.name.v == "Foe One" and f.name.secret == nil and f.guid.v == "Player-1-A" and f.level.v == 58 and f.class.v == "Rogue"
            and f.isEnemy.v == true and f.canAttack.v == true and f.guild.v == "The Gang" and f.guild.more[1].v == "Member"
            and f.faction.v == mock.faction and f.deadOrGhost.v == false and f.isPlayer.v == true and f.race.v == "Human",
            "probe spec: every field of the nearby read is stored with its value")
        check(s.plate.frame == true and s.plate.count == 1 and type(s.restrictions) == "table", "probe spec: the name plate and the restriction states are recorded")

        fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
        check(#nearby() == 1 and p().nearbyStats.deduped == 1, "probe spec: the same unit inside 60 s is not sampled again")
        mock.now = 5061
        fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
        check(#nearby() == 2 and nearby()[2].restrictions ~= nil, "probe spec: after 60 s it is sampled again, with a fresh restriction read")
        mock.units.nameplate2 = { name = "Foe Two", enemy = true, guid = "Player-1-B" }
        fire("NAME_PLATE_UNIT_ADDED", "nameplate2")
        check(#nearby() == 3 and nearby()[3].restrictions == nil and nearby()[3].plate.count == 2, "probe spec: another unit is sampled; restrictions are read once a minute at most")

        mock.units.nameplate3 = { name = "Boar", player = false }
        fire("NAME_PLATE_UNIT_ADDED", "nameplate3")
        check(#nearby() == 3 and p().nearbyStats.notPlayer == 1, "probe spec: a non-player is not sampled")

        -- A secret name and GUID: stored as <secret>, deduped by source and time.
        mock.units.nameplate4 = { nameSecret = true, guid = "G4", guidSecret = true, enemy = true }
        mock.units.nameplate5 = { nameSecret = true, guid = "G5", guidSecret = true, enemy = true }
        fire("NAME_PLATE_UNIT_ADDED", "nameplate4")
        local sec = nearby()[#nearby()]
        check(#nearby() == 4 and sec.fields.name.v == SECRET and sec.fields.name.secret == true and sec.fields.guid.v == SECRET,
            "probe spec: a secret name is stored as <secret>, never as a plain name")
        fire("NAME_PLATE_UNIT_ADDED", "nameplate5")
        check(#nearby() == 4, "probe spec: secret units dedupe by source and time")
        mock.units.target = mock.units.nameplate4
        fire("PLAYER_TARGET_CHANGED")
        check(#nearby() == 5 and nearby()[5].source == "target", "probe spec: the target is its own source")
        mock.units.target = nil
        fire("PLAYER_TARGET_CHANGED")
        check(#nearby() == 5, "probe spec: clearing the target records nothing")
        mock.units.mouseover = { name = "Foe Three", enemy = true, guid = "Player-1-C" }
        fire("UPDATE_MOUSEOVER_UNIT")
        check(#nearby() == 6 and nearby()[6].source == "mouseover" and nearby()[6].fields.name.v == "Foe Three", "probe spec: the mouseover unit is sampled")
        fire("NAME_PLATE_UNIT_ADDED", mock.newSecret())
        check(#nearby() == 6 and p().nearbyStats.secretToken == 1, "probe spec: a secret unit token is counted, not read")
        check(not containsSecret(p()), "probe spec: no secret reaches the saved nearby data")
        local plain = true
        for _, sample in ipairs(nearby()) do
            local v = sample.fields.name.v
            if sample.fields.name.secret and v ~= SECRET then plain = false end
        end
        check(plain, "probe spec: every secret name is the placeholder string")

        -- A restricted function is never called.
        Probe.restrictedFunctions.UnitName = "HasRestrictions"
        local realUnitName, nameCalls = UnitName, 0
        UnitName = function(...) nameCalls = nameCalls + 1 return realUnitName(...) end
        mock.units.nameplate6 = { name = "Foe Six", enemy = true, guid = "Player-1-F" }
        fire("NAME_PLATE_UNIT_ADDED", "nameplate6")
        UnitName = realUnitName
        Probe.restrictedFunctions.UnitName = nil
        check(nameCalls == 0 and nearby()[#nearby()].fields.name == SKIPPED, "probe spec: a restricted unit function is never called and is recorded as skipped")

        -- The ring holds 150.
        for i = 1, 200 do
            mock.units["nameplate" .. (100 + i)] = { name = "P" .. i, guid = "G" .. i, enemy = true }
            fire("NAME_PLATE_UNIT_ADDED", "nameplate" .. (100 + i))
        end
        check(#nearby() == 150 and nearby()[150].fields.name.v == "P200" and nearby()[1].fields.name.v ~= "Foe One",
            "probe spec: nearby samples cap at 150, oldest dropped")

        -- Inside an instance the sample says so.
        mock.setInstance("Warsong Gulch", "pvp", 489)
        mock.inInstance = true
        mock.units.nameplate7 = { name = "Foe Seven", enemy = true, guid = "Player-1-G" }
        fire("NAME_PLATE_UNIT_ADDED", "nameplate7")
        check(nearby()[150].inInstance == true and nearby()[150].instanceType == "pvp", "probe spec: a sample taken in an instance says so")
        mock.setInstance("Stormwind City", "none", 0)
        mock.inInstance = false
    end

    -- Duels.
    do
        local duels = function() return p().duels or {} end
        fire("DUEL_REQUESTED", "Foe One")
        fire("DUEL_INBOUNDS")
        fire("DUEL_OUTOFBOUNDS")
        fire("DUEL_FINISHED")
        check(#duels() == 4 and duels()[1].event == "DUEL_REQUESTED" and duels()[1].args[1] == "Foe One" and duels()[4].event == "DUEL_FINISHED",
            "probe spec: the duel events are recorded with their payload")
        fire("DUEL_REQUESTED", mock.newSecret())
        check(duels()[5].args[1] == SECRET, "probe spec: a secret duel payload is stored as <secret>")

        local knock = DUEL_WINNER_KNOCKOUT:gsub("%%1%$s", "Anna"):gsub("%%2%$s", "Bob")
        fire("CHAT_MSG_SYSTEM", knock, "")
        local k = duels()[6]
        check(k and k.event == "CHAT_MSG_SYSTEM" and k.matched == "DUEL_WINNER_KNOCKOUT" and k.captures[1] == "Anna" and k.captures[2] == "Bob" and k.text == knock,
            "probe spec: a knockout message built from the client's string is recognised")
        local retreat = DUEL_WINNER_RETREAT:gsub("%%1%$s", "Cara"):gsub("%%2%$s", "Dan")
        fire("CHAT_MSG_SYSTEM", retreat, "")
        check(duels()[7].matched == "DUEL_WINNER_RETREAT" and duels()[7].captures[1] == "Cara" and duels()[7].captures[2] == "Dan",
            "probe spec: the retreat string's reversed argument order is honoured")
        fire("CHAT_MSG_SYSTEM", "You are now AFK.", "")
        check(#duels() == 7 and p().duelStats.CHAT_MSG_SYSTEM == 3 and p().duelStats.systemMatched == 2, "probe spec: other system messages are only counted")
        fire("CHAT_MSG_SYSTEM", mock.newSecret(), "")
        check(#duels() == 7 and p().duelStats.systemTextSecret == 1, "probe spec: a secret system message is counted, not read")
        check(p().duelStrings.DUEL_WINNER_KNOCKOUT == DUEL_WINNER_KNOCKOUT and not containsSecret(p()), "probe spec: the client's DUEL strings are saved, no secret in the data")

        for _ = 1, 60 do fire("DUEL_FINISHED") end
        check(#duels() == 50, "probe spec: duel records cap at 50")

        -- A restricted event is skipped at registration.
        Probe.restrictedEvents.DUEL_FINISHED = "HasRestrictions"
        Probe:SetArmed(false)
        Probe:SetArmed(true)
        check(not pf.__events.DUEL_FINISHED and pf.__events.DUEL_INBOUNDS and table.concat(p().registerFailed, ","):find("DUEL_FINISHED (" .. SKIPPED .. ")", 1, true),
            "probe spec: a restricted event is not registered and is listed as skipped")
        Probe.restrictedEvents.DUEL_FINISHED = nil
        Probe:SetArmed(false)
        Probe:SetArmed(true)
        check(pf.__events.DUEL_FINISHED, "probe spec: the event registers again once it is not restricted")
    end

    -- Status and clear.
    do
        mock.setInstance("Warsong Gulch", "pvp", 489)
        local at = #printed
        Probe:HandleCommand("status")
        local text = table.concat(printed, "\n", at + 1)
        check(text:find("widget maps seen: 1", 1, true) and text:find("nearby samples: 150/150", 1, true) and text:find("duel records: 50/50", 1, true),
            "probe spec: status counts widgets, nearby samples and duel records")
        Probe:HandleCommand("clear")
        check(next(p().widgets) == nil and #p().nearby == 0 and #p().duels == 0 and p().duelStats == nil and p().nearbyStats == nil,
            "probe spec: clear wipes the new records")
        at = #printed
        Probe:HandleCommand("status")
        text = table.concat(printed, "\n", at + 1)
        check(text:find("widget maps seen: 0", 1, true) and text:find("nearby samples: 0/150", 1, true) and text:find("duel records: 0/50", 1, true),
            "probe spec: status shows zero after clear")
        -- After a clear the same unit is sampled at once again.
        mock.units.nameplate1 = { name = "Foe One", enemy = true, guid = "Player-1-A" }
        fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
        check(#p().nearby == 1, "probe spec: after clear a unit is sampled again without waiting")
    end

    Probe:SetArmed(false)
    HonorLogDB.probe = saved.probe
    mock.now, mock.units, mock.instance, mock.inInstance, mock.widgets = saved.now, saved.units, saved.instance, saved.inInstance, saved.widgets
end
