-- Overview, Rank plan and the shared rank pane at both ends of the data: the rank week block shows in the fresh and
-- the played state, a first-run Overview has advice worth reading, the Rank plan avoids "~", reached ranks do not each
-- say "Reached", and the chart's y-axis steps are regular.
-- Called from run.lua as spec(check, Window, HL, mock) once the addon is loaded and the window works.
return function(check, Window, HL, mock)
    local char = HL.db.char
    local saveHistory, saveLevel = char.history, mock.level
    local function texts(fs) return tostring(fs:GetText() or "") end

    -- played state: three games this week
    local now = time()
    char.history = {
        { bgType = "AB", result = "win", win = true, duration = 600, honor = 450, marks = 3, rankPoints = 100, rankState = "earned", timestamp = now },
        { bgType = "WSG", result = "loss", duration = 305, honor = 120, marks = 1, rankPoints = 25, rankState = "earned", timestamp = now },
        { bgType = "AB", result = "win", win = true, duration = 700, honor = 300, marks = 2, rankPoints = 100, rankState = "earned", timestamp = now },
    }
    mock.rankWindow.noData = false
    Window:Show("overview")
    Window:RefreshCurrent()
    local left = Window.frames.overview.honorLogParts.left
    check(left.weekHeader:IsShown() and texts(left.week[1].value) == "3", "rank pane, played: the week block counts the games: " .. texts(left.week[1].value))
    check(texts(left.week[2].value) ~= "" and texts(left.week[3].value) ~= "", "rank pane, played: honor and Rank Points are written")
    check(texts(left.week[3].label) == "Rank Points", "rank pane, played: the column is called Rank Points")

    -- fresh state: no games, no rank data, a level 34 character
    char.history = {}
    mock.rankWindow.noData = true
    mock.level = 34
    Window:RefreshCurrent()
    left = Window.frames.overview.honorLogParts.left
    check(left.weekHeader:IsShown() and texts(left.week[1].value) == "0" and texts(left.week[3].value) ~= "", "rank pane, fresh: the week block shows zeros, not a blank")
    local advice = HL:GetAdvice(4)
    local actionable = false
    for _, e in ipairs(advice) do
        if e.head:find("^Queue for") or e.head:find("^Work toward") or e.head:find("unlocks") then actionable = true end
    end
    check(#advice > 1 and actionable, "fresh Overview: more than one line of advice, naming something to do: " .. #advice)
    check(advice[1].kind == "nogames" and advice[1].head == "Play your first battleground.", "fresh Overview: the first line says to play")
    check(Window.frames.overview.honorLogParts.advice.rows.count > 1, "fresh Overview: the advice list shows more than one row")

    -- the Rank plan, with rank data
    mock.rankWindow.noData = false
    mock.level = 60
    char.history = saveHistory
    Window:Show("rank")
    Window:RefreshCurrent()
    local parts = Window.frames.rank.honorLogParts
    local function noTilde(label, text)
        check(not tostring(text or ""):find("~", 1, true), "rank plan: no tilde in " .. label .. ": " .. tostring(text))
    end
    for i, pair in ipairs(parts.plan.pairs) do noTilde("plan value " .. i, pair.value:GetText()) end
    noTilde("the hold-back line", parts.plan.holdBack:GetText())
    noTilde("the plan title", parts.plan.title:GetText())
    noTilde("the quest line", parts.perGame.quest:GetText())
    local reached, saying = 0, 0
    for _, row in ipairs(parts.rankTable.rows.frames) do
        if row:IsShown() then
            noTilde("a table row", row.cell.text:GetText())
            if row.cell.check:IsShown() then reached = reached + 1 end
            if row.cell.text:GetText() == "Reached" then saying = saying + 1 end
        end
    end
    check(saying == 0, "rank table: no row says Reached in its text")
    check(reached == HL.Rank:GetInfo().rank - 1 and reached > 0, "rank table: each reached rank has a check: " .. reached)

    -- the chart's y-axis: ranks at regular steps
    local steps = {}
    for _, list in pairs(parts.chart.chart.honorLogLabels) do
        for _, fs in ipairs(list) do
            local n = fs:IsShown() and tostring(fs:GetText() or ""):match("^R(%d+)$")
            if n then steps[#steps + 1] = tonumber(n) end
        end
    end
    table.sort(steps)
    local even = #steps >= 3
    for i = 2, #steps do if steps[i] - steps[i - 1] ~= steps[2] - steps[1] then even = false end end
    check(even, "chart: the y-axis labels step evenly: " .. table.concat(steps, ","))

    char.history, mock.level = saveHistory, saveLevel
    Window:RefreshCurrent()
end
