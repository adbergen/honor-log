-- Copy and chat rules (design.md 2 and 7.1): the addon is quiet, and every string a player reads goes through the
-- string table and follows the copy rules.
--   run(ctx):    chat lines, sounds and the source scans. Called from run.lua at the end, with the helpers of the
--                battleground scenarios in ctx.
--   recap(ctx):  the weekly recap card, called from inside the recap block of run.lua, which owns the stubs.
local function readFile(path)
    local f = assert(io.open(path, "r"))
    local text = f:read("*a")
    f:close()
    return text
end

local FILES = { "Core.lua", "Data.lua", "Modules/Rank.lua", "UI/Options.lua", "UI/Moments.lua", "UI/Tracker.lua", "UI/Help.lua", "Modules/Demo.lua" }

-- A call of one of these with a bare string literal as its first argument is a string that skipped the table.
-- A line marked "-- debug" is a developer aid and may print plain text. An empty literal is not a sentence.
local CALLS = { "print", "SetText", "Announce", "Say", "AddLine", "AddDoubleLine" }

return {
    run = function(c)
        local check, mock, HL, printed, ROOT = c.check, c.mock, c.HL, c.printed, c.ROOT
        local function count(pattern)
            local n = 0
            for _, line in ipairs(printed) do if line:find(pattern) then n = n + 1 end end
            return n
        end

        -- ── the login line is gone; one line follows an update, once ──
        check(count("loaded%. Type") == 0 and count("Type |cffffffff/honorlog") == 0, "copy: no login line in the whole run")
        local base = count("Updated to version")
        check(base <= 1, "copy: a whole run of loads says the version at most once")
        local S = HL.db.settings
        local realMeta = C_AddOns.GetAddOnMetadata
        C_AddOns.GetAddOnMetadata = function() return "3.0.0" end
        S.lastSeenVersion = "2.0.1"
        HL:SayVersionChange(false)
        check(count("Updated to version 3%.0%.0%. Type /honorlog") == 1 and count("Updated to version") == base + 1, "copy: one line after the version changes, naming it and pointing to /honorlog")
        check(S.lastSeenVersion == "3.0.0", "copy: the version is stored")
        HL:SayVersionChange(false)
        check(count("Updated to version") == base + 1, "copy: the next load says nothing")
        S.lastSeenVersion = nil
        HL:SayVersionChange(true)
        check(count("Updated to version") == base + 1 and S.lastSeenVersion == "3.0.0", "copy: a fresh install says nothing and remembers the version")
        S.lastSeenVersion = nil
        HL:SayVersionChange(false)
        check(count("Updated to version") == base + 2, "copy: an account from before the setting existed is told once")
        C_AddOns.GetAddOnMetadata = realMeta

        -- ── defaults ──
        check(S.chatAfterGame == true and type(S.askedOnce) == "table" and next(S.askedOnce) == nil, "copy: chatAfterGame defaults to true and askedOnce to an empty table")
        local box = _G.HonorLogChatAfterGameCheck
        check(box ~= nil and box.Text:GetText() == "Chat line after each game", "copy: the options have the checkbox")

        -- ── a game: no tracking line, one chat line only while the setting is on ──
        local function playGame()
            local lines, entered = count("%+%d+ honor, %+%d+ marks, %+%d+ Rank Points"), count("tracking started")
            c.resetPvP()
            c.enter("Warsong Gulch", 489)
            mock.pvp.matchActive, mock.pvp.duration = true, 30
            mock.fireEvent("PVP_MATCH_ACTIVE")
            mock.advance(300)
            c.gainHonor(100)
            mock.pvp.roster, mock.pvp.scoresSecret, mock.pvp.matchComplete, mock.pvp.matchActive = c.roster(), false, true, false
            mock.fireEvent("PVP_MATCH_COMPLETE", 1, 612)
            mock.fireEvent("UPDATE_BATTLEFIELD_SCORE")
            mock.advance(25)
            c.leave()
            return count("%+%d+ honor, %+%d+ marks, %+%d+ Rank Points") - lines, count("tracking started") - entered
        end
        local history = #HL.db.char.history
        S.chatAfterGame = false
        local line, tracking = playGame()
        check(#HL.db.char.history == history + 1, "copy: the game was recorded")
        check(line == 0, "copy: with chatAfterGame off the game prints nothing: " .. line)
        check(tracking == 0, "copy: entering a battleground prints no 'tracking started' line")
        S.chatAfterGame = true
        line, tracking = playGame()
        check(#HL.db.char.history == history + 2 and line == 1, "copy: with chatAfterGame on the game prints one line: " .. line)
        check(tracking == 0, "copy: still no 'tracking started' line")

        -- ── the rank-up sound and extra lines follow the card ──
        local sounds = 0
        local realPlay = _G.PlaySound
        _G.PlaySound = function() sounds = sounds + 1 end
        local char = HL.db.char
        local cardBefore = S.momentRankUp
        S.momentRankUp = false
        char.rankCelebrated = 0
        local extra = count("Next reward at Rank")
        local rankLines = count("Rank 11:")
        HL.Rank:OnRenownChanged(2800, 11, 10)
        check(sounds == 0, "copy: with the rank-up card off a rank-up plays no sound: " .. sounds)
        check(count("Next reward at Rank") == extra, "copy: with the card off there are no extra chat lines")
        check(count("Rank 11:") == rankLines + 1, "copy: the one essential 'Rank N: Title' line stays")
        S.momentRankUp = true
        char.rankCelebrated = 0
        HL.Rank:OnRenownChanged(2800, 11, 10)
        check(sounds == 1, "copy: with the card on the rank-up plays its sound once: " .. sounds)
        S.momentRankUp = cardBefore
        char.rankCelebrated = 0
        _G.PlaySound = realPlay

        -- ── the source: every string through L, and the copy rules inside the keys ──
        for _, rel in ipairs(FILES) do
            local text = readFile(ROOT .. "/" .. rel)
            local n, bare = 0, {}
            for line in (text .. "\n"):gmatch("(.-)\n") do
                n = n + 1
                if not line:find("%-%- debug") then
                    local code = line:gsub("%-%-.*$", "")
                    for _, call in ipairs(CALLS) do
                        local at = 1
                        while true do
                            local s, e = code:find("[%.:]?" .. call .. "%(%s*\"", at)
                            if not s then break end
                            -- an empty literal ("") or a lone space is layout, not text
                            local rest = code:sub(e + 1)
                            if rest:find("^[^\"]*%a") and not rest:find("^%s*\"") then bare[#bare + 1] = n .. " " .. call end
                            at = e + 1
                        end
                    end
                end
            end
            check(#bare == 0, rel .. ": a string skips the string table at line " .. table.concat(bare, ", "))
            -- one check per rule per file, naming every key that breaks it
            local keys, bang, dash, lower = 0, {}, {}, {}
            for key in text:gmatch('L%["([^"]*)"%]') do
                keys = keys + 1
                if key:find("!", 1, true) then bang[#bang + 1] = key end
                if key:find("\226\128\148", 1, true) or key:find("\\226\\128\\148", 1, true) then dash[#dash + 1] = key end
                if key:find("[Rr]ank points") then lower[#lower + 1] = key end
            end
            check(#bang == 0, rel .. ": no exclamation mark in a key: " .. table.concat(bang, " | "))
            check(#dash == 0, rel .. ": no em dash in a key: " .. table.concat(dash, " | "))
            check(#lower == 0, rel .. ": 'Rank Points' is capitalised in every key: " .. table.concat(lower, " | "))
            check(keys > 0, rel .. ": has keys in the string table")
        end
    end,

    recap = function(c)
        local check, show, recaps, recapOf, tipText = c.check, c.show, c.recaps, c.recapOf, c.tipText
        -- 0 Rank Points with no reason from the saved games: the card says why in the note and the tooltip
        c.setReason(nil)
        recaps[0] = recapOf(0, { rankGained = 0 })
        local p = show(0)
        check(p.tiles[3].value:GetText() == "0" and p.tiles[3].note:GetText() == "Games gave none"
            and p.tiles[3].honorLogTipButton.honorLogText == "The games this week gave no Rank Points.", "copy: the recap gives a reason when the week gave no Rank Points")
        recaps[0] = recapOf(0, { rankGained = 0, played = 0, wins = 0, losses = 0 })
        p = show(0)
        check(p.tiles[3].note:GetText() == "No games played", "copy: a week without games says so")
        c.setReason("cap")
        p = show(0)
        check(p.tiles[3].note:GetText() == "Weekly cap reached", "copy: the weekly cap is still the reason when it is")
        c.setReason("gate")
        recaps[0] = recapOf(0, { rankGained = 150 })
        p = show(0)
        check(p.tiles[3].note:GetText() == "", "copy: a week that gave Rank Points has no reason")
        c.setReason(nil)

        -- the values over the day bars: thousands for every bar when whole numbers do not fit, else whole numbers
        local function labels()
            local out = {}
            for _, fs in ipairs(p.chart.honorLogLabels["grey/"] or {}) do out[fs:GetText()] = true end
            return out
        end
        recaps[0] = recapOf(0)
        p = show(0)
        local seen = labels()
        check(seen["1.4k"] and seen["2.9k"] and seen["4.5k"] and seen["2.5k"] and seen["5.3k"] and seen["3.9k"] and seen["0"],
            "copy: the bars show their values in thousands when whole numbers would be cut")
        check(not seen["1,400"] and not seen["5,300"], "copy: and no bar mixes in a whole number")
        c.setDays({ 120, 300, 0, 450, 250, 530, 390 })
        p = show(0)
        seen = labels()
        check(seen["120"] and seen["300"] and seen["450"] and seen["530"] and seen["390"] and seen["0"] and not seen["0.5k"],
            "copy: small values show whole")
        c.setDays({ 1400, 2900, 0, 4500, 2500, 5300, 3900 })
        check(tipText(p.chartTip) ~= nil, "copy: the chart tooltip still reads")
    end,
}
