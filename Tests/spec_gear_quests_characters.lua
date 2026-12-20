-- Gear goals, Quests and Characters polish (3.0): goal texts say what is unknown in words and never claim a
-- finished goal while something cannot be read; every recommended reason shows whole (two or three lines) or has
-- its full text in a tooltip; the first run shows a recommendation in the middle pane; a quest row with nothing
-- measured says nothing and one key line explains it; Forget asks before it forgets.
-- Called from run.lua as spec(ROOT, check, Window, Kit, HL, phase, ctx) at four places where the fixtures live:
-- "texts" (no window needed), "vendors", "empty" (the Gear goals screen), "quests", "characters".
return function(ROOT, check, Window, Kit, HL, phase, ctx)
    local function plain(text)
        return (tostring(text or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|T[^|]*|t", ""))
    end
    local function width(text, size) return #plain(text) * Kit.CHAR_W[size] end
    local function same(c, rgb) return c and c[1] == rgb[1] and c[2] == rgb[2] and c[3] == rgb[3] end

    if phase == "texts" then
        local unknownRep = { kind = "rep", faction = 1, factionName = "Stormpike Guard", needed = 5, standingName = "Honored", known = false, met = false, remaining = 1, percent = 0 }
        local anyRep = { kind = "rep", needed = 5, standingName = "Honored", known = false, met = false, remaining = 1, percent = 0 }
        local unknownRank = { kind = "rank", needed = 8, known = false, met = false, remaining = 8, percent = 0 }
        local honor = { kind = "honor", needed = 1000, current = 1000, met = true, remaining = 0, percent = 100 }
        local function goal(fields)
            local gp = { rows = { honor }, missing = {}, unverified = {}, isComplete = true, honor = honor }
            for k, v in pairs(fields) do gp[k] = v end
            return gp
        end
        local cases = {
            repUnknown = goal({ rep = unknownRep, rows = { honor, unknownRep }, unverified = { unknownRep } }),
            anyRepUnknown = goal({ rep = anyRep, rows = { honor, anyRep }, unverified = { anyRep } }),
            rankUnknown = goal({ rank = unknownRank, rows = { honor, unknownRank }, missing = { unknownRank }, isComplete = false }),
            plain = goal({}),
        }
        for name, gp in pairs(cases) do
            local texts = { HL:GoalReadyText(gp), HL:GoalCurrencyLine(gp, 1), HL:GoalMissingText(gp) }
            for _, row in ipairs(gp.rows) do texts[#texts + 1] = HL:GoalRowText(row, 1) end
            for i, text in ipairs(texts) do
                check(not plain(text):find("?", 1, true), "goal text " .. name .. " #" .. i .. " has no question mark: " .. plain(text))
            end
        end
        check(plain(HL:GoalRowText(unknownRep, 1)) == "Reputation not known yet", "an unreadable standing reads as words: " .. plain(HL:GoalRowText(unknownRep, 1)))
        check(plain(HL:GoalRowText(unknownRank, 1)) == "Rank not known yet", "an unreadable rank reads as words")
        check(plain(HL:GoalRowText(anyRep, 1)) == "Needs Honored reputation", "a several-faction requirement reads as a need: " .. plain(HL:GoalRowText(anyRep, 1)))
        for _, name in ipairs({ "repUnknown", "anyRepUnknown", "rankUnknown" }) do
            local gp = cases[name]
            check(HL:GetGoalPercent(gp) < 100, "an unknown requirement is never 100%: " .. name)
            check(not plain(HL:GoalReadyText(gp)):find("Ready to buy", 1, true), "an unknown requirement is not 'Ready to buy': " .. name)
        end
        check(plain(HL:GoalReadyText(cases.repUnknown)):find("Reputation not known yet", 1, true), "the status names the unknown standing")
        check(HL:GetGoalPercent(cases.plain) == 100 and plain(HL:GoalReadyText(cases.plain)) == "Ready to buy", "a goal with everything met is 100% and 'Ready to buy'")
        local unmetRep = { kind = "rep", faction = 1, factionName = "Stormpike Guard", needed = 5, standingName = "Honored", current = 4, known = true, met = false, remaining = 1, percent = 0 }
        local needs = HL:GoalReadyText(goal({ rep = unmetRep, rows = { honor, unmetRep }, missing = { unmetRep }, isComplete = false }))
        check(plain(needs):find("Needs Honored with Stormpike Guard", 1, true), "status: Needs <standing> with <faction>: " .. plain(needs))
        local rank = { kind = "rank", needed = 8, current = 5, known = true, met = false, remaining = 3, percent = 60 }
        local rankText = HL:GoalReadyText(goal({ rank = rank, rows = { honor, rank }, missing = { rank }, isComplete = false }))
        check(plain(rankText):find("Needs Rank 8", 1, true), "status: Needs Rank N: " .. plain(rankText))
        local short = { kind = "honor", needed = 1000, current = 200, met = false, remaining = 800, percent = 20 }
        local honorText = HL:GoalReadyText({ rows = { short }, missing = { short }, unverified = {}, isComplete = false, honor = short })
        check(plain(honorText) == "Needs 800 more honor", "status: Needs N more honor: " .. plain(honorText))
    end

    if phase == "vendors" then
        -- the vendor browser's recommended view: a reason shows whole on two lines, a status on three
        local rows = ctx.stock.stack.pools.rec
        local audit = "Wrist \194\183 +20 item levels over Bracers of the Ford. Buy the blue piece first, then upgrade it with a Seal."
        local status = "Needs Rank 11, locked until week 7 \194\183 Ready on Dec 08"
        local w = ctx.Vend.REC_COL.text.w
        check(width(audit, 10) <= ctx.Vend.REC_WHY_LINES * w, "the audit reason fits two lines of " .. w .. " px (" .. width(audit, 10) .. ")")
        check(width(status, 10) <= 3 * ctx.Vend.REC_COL.status.w, "the longest status fits three lines")
        for i, r in ipairs(rows) do
            if r:IsShown() then
                check(r.why.__maxLines == 2 and r.why.__wrapWidth == w and r.status.__maxLines == 3, "recommended row " .. i .. " wraps its reason to two lines and its status to three")
                local text = plain(r.why:GetText())
                check(width(text, 10) <= 2 * w or r.whyCell.tip:find(text, 1, true), "recommended row " .. i .. " reason shows whole, or the tooltip has it")
                check(not plain(r.status:GetText()):find("?", 1, true), "recommended row " .. i .. " status has no question mark")
                check(r:GetHeight() >= 40 + 16, "recommended row " .. i .. " is taller than a two-line list row")
            end
        end
    end

    if phase == "empty" then
        local list, detail = ctx.parts.list, ctx.parts.detail
        for i, r in ipairs(list.recRows) do
            if r:IsShown() then
                local text = plain(r.reason:GetText())
                check(width(text, 10) <= ctx.Gear.REC_REASON_LINES * ctx.Gear.REC_TEXT_W, "first run: row " .. i .. " reason fits its lines")
                check(r.cell.tip:find(plain(ctx.E[i].reason), 1, true) ~= nil, "first run: row " .. i .. " tooltip has the whole reason")
            end
        end
        check(not detail.none:IsShown() and detail.name:IsShown() and plain(detail.name:GetText()):find(ctx.E[1].name, 1, true),
            "first run: the middle pane shows the top recommendation, not one grey line")
        check(detail.icon.honorLogItemID == ctx.E[1].itemID and detail.takesHeader:IsShown() and detail.soldHeader:IsShown(), "first run: what it takes and who sells it")
        check(detail.buttons[2]:IsShown() and detail.buttons[2]:GetText() == "Add to goals" and not detail.buttons[3]:IsShown(), "first run: an Add button")
        detail.buttons[2].honorLogAction()
        check(HL:IsGoal(ctx.E[1].itemID), "first run: Add makes the goal")
        HL:RemoveGoal(ctx.E[1].itemID)
    end

    if phase == "quests" then
        local seen = {}
        for state, row in pairs(ctx.rows) do
            check(row.mark.__texture ~= nil and type(row.markHit.honorLogTip) == "string", "quest row " .. state .. ": an icon with a tooltip, not a hollow box")
            seen[row.mark.__texture] = true
            for _, p in ipairs(row.paid) do
                check(not p.text:IsShown() or not plain(p.text:GetText()):find("not measured yet", 1, true), "quest row " .. state .. " does not say 'not measured yet'")
            end
        end
        local distinct = 0
        for _ in pairs(seen) do distinct = distinct + 1 end
        check(distinct == 4, "the four quest states have four different icons")
        check(ctx.list.key:IsShown() and plain(ctx.list.key:GetText()):find("handed a quest in", 1, true), "one key line under the list explains the empty right-hand side")
    end

    if phase == "questdetail" then
        local D = ctx.D
        check(D.about[1].label:IsShown() and D.about[2].label:IsShown() and D.hint:IsShown() and not D.objNone:IsShown(),
            "a quest not picked up shows its battleground, level and how to pick it up")
    end

    if phase == "characters" then
        local c = ctx.card
        c.forget.__scripts.OnLeave(c.forget)
        local quiet = same(c.forget.honorLogText.__textColor, Kit.COLORS.grey)
        c.forget.__scripts.OnEnter(c.forget)
        check(quiet and same(c.forget.honorLogText.__textColor, Kit.COLORS.gold), "Forget is a quiet text: grey, gold on hover, not a red button")
        c.forget.__scripts.OnLeave(c.forget)
        local existsBefore = ctx.exists()
        ctx.click(c.forget)
        check(existsBefore and c.confirm:IsShown() and plain(c.confirm.prompt:GetText()) == "Forget " .. ctx.name .. "?" and ctx.exists(), "Forget asks first and forgets nothing")
        ctx.click(c.confirm.no)
        check(not c.confirm:IsShown() and ctx.exists(), "No leaves the character")
        check(c.confirm.yes:GetParent() == c.confirm and c.confirm.no:GetParent() == c.confirm,
            "Yes and No belong to the question, so they hide with it")
    end
end
