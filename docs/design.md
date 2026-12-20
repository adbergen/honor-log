# HonorLog 3.0 design

This document is the contract for HonorLog 3.0. Every change works against it. A change that departs from it updates this file in the same pull request.

HonorLog 3.0 is the one PvP addon a WoW Forever player needs: records, planning, gear, the battleground itself and the open world. It must read as a mature product. In practice that means:
- nothing appears that the player did not ask for;
- every number says where it came from;
- the same words mean the same things everywhere;
- no screen looks unfinished, at any amount of data.

## 1. Promises

1. **Measured, not guessed.** Honor, marks, Rank Points and reputation come from the player's own currencies, bags, rank and factions.
   - An estimate is labelled as one ("about", "at your pace").
   - Nothing is estimated before a game has been measured.
   - Unknown values are said in words, never shown as "?" or 0.
2. **Nothing uninvited.** Anything new in 3.0 that plays a sound, opens a frame or writes to chat is off until the player turns it on, or HonorLog asks once (§7.2).
3. **Nothing leaves the computer** unless the player turns on a sharing feature, which says what it sends (§6.8).
4. **One look.** Every frame is built from `UI/Kit.lua` and the tokens in §3. That includes the small tracker, the cards, the battleground box and the nearby list.
5. **No errors.** Every client read goes through `Util.call` / `str` / `num`. Every screen part refreshes under `pcall`. Secret values are checked with `issecretvalue` before use (CLAUDE.md, "Forever facts").
6. **PvP only.** No feature outside PvP.

## 2. Copy rules

All interface text goes through `HonorLog.L` (`Util.lua`). That includes options, chat lines, alerts and slash-command help.

**Terms.** One word per thing, the game's own where it has one (checked against `GlobalStrings`, build 1.60.1.71542).

| Thing | Write | Never |
|---|---|---|
| Rank progress | Rank Points (capitalised, as the game's rank frame writes it) | rank points, RP, Rank pts |
| Honor | honor in a sentence; Honor as a label; "Honor Points" only beside the game's own "Rank Points" line | HP |
| Marks | marks; the item name ("Alterac Valley Mark of Honor") in tooltips | tokens |
| The weekly limit | the weekly cap | the rank cap, cap rank |
| The reset week | the rank week | PvP week |
| Battlegrounds | the full name in text and headers; AV, WSG, AB, DI only in chips and table cells | BG in text |
| Kills | killing blows and honorable kills in text; KB and HK only as table column headers, with a tooltip | |
| The small frame | small tracker | mini, small frame |
| The goals screen | Gear goals (tab), goals (text) | wishlist |
| Faction standing | reputation, and the standing's own name (Honored) | rep |

**Style**
- Sentence case for labels, buttons, headers and options ("Show small tracker").
- Short sentences. No exclamation marks, no em dashes, no hype words (best ever, powerful, ultimate, seamless).
- An empty state is one sentence that says what to do: "Play a battleground and HonorLog records it here."
- Estimates use "about": "about 10 games", never "~10".
- Numbers use thousands separators (`HonorLog.Rank.FormatNumber`). Durations are written like "42m 11s"; dates like "Nov 24".
- Win and loss counts are written "18 - 13", with a label saying which is which on first use in a pane.
- A word that can be cut is cut. "Ready to buy" beats "Ready to purchase".
- An abbreviation appears only where the full word does not fit, and then it has a tooltip.

## 3. Look

### 3.1 Tokens
These are the only colours, fonts and sizes a frame may use. They live in `UI/Kit.lua`. A screen never calls `SetColorTexture` with a literal or creates a font string outside `Kit:Text`.

- **Colours (`Kit.COLORS`)**

| Name | Value | Use |
|---|---|---|
| white | 1, 1, 1 | values |
| gold | 1, 0.82, 0 | labels, headers, links to places |
| grey | 0.66, 0.64, 0.59 | notes, secondary text |
| green | 0.25, 0.88, 0.38 | wins, gains, done |
| red | 1, 0.35, 0.28 | losses, deaths |
| orange | 1, 0.6, 0.24 | near a cap |
| line | 0.43, 0.42, 0.38 | rules and borders |

- **New in 3.0 (`Kit.SURFACES`)**, replacing the literals now scattered across the screens:

| Name | Value | Use |
|---|---|---|
| ground | 0.06, 0.055, 0.05 | window and card ground |
| groundRaised | 0.07, 0.065, 0.06 | insets |
| stripe | 1, 1, 1, 0.04 | alternate table rows |
| hover | 1, 1, 1, 0.06 | row hover |
| selected | 0.5, 0.08, 0.06, 0.5 | selected row wash |
| accent | 0.85, 0.66, 0.23 | bullets, the rank pane rule |

- **Fonts (`Kit.FONTS`):** label, labelSmall, value, grey, title, big, as today.
- **Character widths** become constants (`Kit.CHAR_W`): 6.3 px at 12 pt, 5.2 px at 10 pt, 8.4 px at 16 pt, 12 px at 22 pt. Layout code sizes fixed texts from them.
- **Spacing:** the screen inset is 10, the gap between panes 8, tile padding 12, the card padding 12.
- **Row heights:** table 20, list 24, two-line list 40, card row 36.
- **Layers:** the window is MEDIUM and top-level. Cards and the battleground box are HIGH. The nearby list is MEDIUM. An overlapping sibling gets an explicit frame level.
- **Class colours** come from `Kit:ClassText`, and quality colours from `Kit:QualityColor`. Neither is ever a literal.

### 3.2 Text that does not fit
- A one-line text has a fixed width and is cut with "..." (`Kit:FixedText`). It shows the whole text in a tooltip.
- A headline number is never cut.
- A table column is wide enough for its common case. The audit cases go into the tests ("Orgrimmar · Hall of Legends", "Silvermoon Sentinel Aurelia").
- A reason or explanation line wraps to two lines rather than being cut.

### 3.3 Every pane has three states
Each pane is designed and drawn in all three. The renderer's `fresh`, `real` and `veteran` states cover them.
- **First run:** no data. One sentence, and where possible something useful now. A level 34 character sees what it can work toward at its level, not an empty box.
- **Some data:** one to five games.
- **A full season.**

## 4. Load order and files

Load order is the `.toc`, mirrored in `Tests/run.lua` `FILES`. 3.0 adds:

| File | After | What |
|---|---|---|
| `Modules/Ledger.lua` | `Modules/Met.lua` | §6.2 |
| `Modules/Duels.lua` | `Modules/Ledger.lua` | §6.5 |
| `Modules/Battleground.lua` | `Modules/Duels.lua` | live battleground state for the box (§6.6) |
| `Modules/Nearby.lua` | `Modules/Battleground.lua` | §6.7 |
| `Modules/Guild.lua` | `Modules/Nearby.lua` | §6.8 |
| `UI/Tracker.lua` | `UI/Window.lua` | the small tracker on the Kit, replacing `UI/MainFrame.lua` |
| `UI/Help.lua` | `UI/Tracker.lua` | "How it works" (§5.10) |
| `Modules/Demo.lua` | `UI/Moments.lua` (last) | the demo (§5.13); it replaces and holds back functions from the modules and cards before it |
| `UI/BattlegroundBox.lua` | `UI/Help.lua` | §6.6 |
| `UI/Nearby.lua` | `UI/BattlegroundBox.lua` | §6.7 |
| `UI/Screens/Guild.lua` | `UI/Screens/Characters.lua` | §5.9 |

3.0 removes `UI/GoalsPanel.lua` (the 1.x goals panel, replaced by Gear goals) and `UI/MainFrame.lua` (replaced by `UI/Tracker.lua`). `UI/Theme.lua` stays for now as the battleground and rank registry other files read (`BG_ORDER`, `BG_ICONS`, `BG_COLOR_HEX`, the rank icon names and tag colours); its 1.x colour table and layout constants are gone, and the one colour still used (the map pin's gold) is `Kit.COLORS.honor`. It goes once those move. `Options.lua` moves to the Kit tokens.

## 5. Screens

The window (`UI/Window.lua`) is 900 x 540, with the content area 888 x 510 and screens laid out in 868 x 490.

**Title bar:** the character on the left, clear of the portrait ring; the rank week on the right. A `?` button left of the close button opens "How it works".

**Tabs, in order:** Overview, Rank plan, Gear goals, Battlegrounds, World PvP, Quests, Players, Characters, Guild.

### 5.1 Overview
- The rank pane (`UI/RankPane.lua`) fills its height. Under the unlock icons it shows this rank week: games, honor and Rank Points against the weekly cap.
- The four tiles stay.
- "What to do next" shows up to four lines from `GetAdvice`.
- "Next goal".
- Recent games: six rows. The columns are spaced to the table's width, and a marker after a number is explained in a tooltip and a key line.
- **First run:** the advice says what this character can do now at its level (its first battleground, the first rank, the first item it can buy). The next goal offers the top recommended item with an Add button.

### 5.2 Rank plan
- The chart, and "Plan to" with the pace.
- The bottom-left panel has three chips:
  - **Ranks:** the 14-rank table. Reached ranks are dimmed with a check, instead of the word "Reached" on every row.
  - **Did it count?:** the ledger (§6.2) for this rank week. Each change to Rank Points, honor, marks and reputation appears with its cause, plus the reason a game or quest gave no Rank Points.
  - **Season journey:** the ten Field of Honor weeklies. For each week it shows whether the quest is done, in the log, open or later, and what it paid.
- The side column shows Rank Points per game per battleground, measured.

### 5.3 Gear goals
- As today, in two modes (goals and vendors).
- Recommended rows show their reason on two lines.
- The middle pane on first run shows the top recommendation's detail instead of an empty pane.
- Statuses: "Ready to buy", "Needs Rank N", "Needs N more honor", and so on.

### 5.4 Battlegrounds
- Cards, honor by day, best hours, and the games table as today.
- The filter chips are grouped and labelled ("Map", "Result", "Whose") so two "All" chips never sit side by side.
- A row opens that game's **scoreboard** (§6.4): both teams, sortable like the game's own, with the player's row marked. A Back button returns to the table.

### 5.5 World PvP
- The tiles, the log, Head to head and Where you fight.
- The log's chips: All, Kills, Deaths, Duels. With Duels selected, the side column shows the duel record by class and by player (§6.5).
- The Where column shows the subzone and puts the zone in the tooltip.
- A "Nearby" button opens the nearby list (§6.7). The button explains the feature and offers to turn it on if it is off.

### 5.6 Quests
- As today. A quest with nothing measured shows no number, with one key line explaining it.
- The status marks are icons with a tooltip, not boxes that look clickable.

### 5.7 Players
- As today. No sentence repeats its label.
- The detail pane spaces its sections evenly.

### 5.8 Characters
- As today. "Forget" is a small quiet text button, and it asks for confirmation inline.

### 5.9 Guild (new)
- **Sharing off (the default):** one explanation of what sharing sends, and a button to turn it on.
- **Sharing on:** the guild board for the rank week. Members running HonorLog with sharing on are ranked on wins, win rate, honor, killing blows and world kills. Rank is shown but not ranked, because the weekly cap flattens it.

### 5.10 How it works (new, `UI/Help.lua`)
- A Kit card opened from the `?` button, which sits left of the close button on the title bar. The card closes with the window.
- One short paragraph per number: honor, marks, Rank Points, reputation, the estimates (about N games, ready dates), what is saved and what is shared (nothing leaves the computer today).
- The ledger, the battleground box, nearby enemies and the guild board get their paragraphs when they ship.
- It is written in the copy rules' style and has no marketing.

### 5.11 Small tracker (`UI/Tracker.lua`)
- A Kit card (`Kit:Card`, medium layer, gold border, title strip with the close button), 290 px wide, built the first time it is shown. From the same data as 2.0.2:
  - honor today, this week and this session (`GetHonorSummary`): one "Honor" label over three equal columns, each with its number and its label (Today, This week, Session) centred;
  - honor an hour in battlegrounds ("about 1,240", or "Not yet" with a tooltip);
  - a status line: the running game's name, time and honor, or, compact only and only when the session has a kill or a death, the world PvP session;
  - the Rank Points bar against the weekly cap (`Rank:GetInfo`): the rank badge and title, the points in the rank, the cap as words ("Weekly cap: rank 6", "Capped at rank 6", or the level gate) and a marker where the cap falls inside the rank. Clicking it opens Rank plan; its tooltip is the rank tooltip.
- It is compact by default. The + button adds one row per battleground (games, won - lost, honor, for the viewed scope and the battlegrounds the options leave on) under a grey line naming the scope, World PvP as a row of the same table (kills - deaths, honor when there is any), the session's won - lost and the marks earned this session (each icon and count in its own slot, wrapping to a second line). A row's tooltip is the old one (recent games, world PvP detail).
- No `OnUpdate`: a `C_Timer` ticker runs once a second only while the tracker is shown inside a battleground.
- Its close button hides it and prints the way back once; the minimap button's right-click menu (kept in this file) offers "Show small tracker" / "Hide small tracker"; the options box and `/honorlog mini` do the same.
- Settings keep their keys and meaning: `frameVisible`, `frameExpanded` (the + button), `framePoint`, `frameScale`, `frameLocked`, `frameSize` (width only, 290 to 450), `frameResizable`, `showRankBar`, `visibleCards` and `viewMode`.
- The 1.x frame's Goals and Rank tabs are gone with their panels: goals are Gear goals (`/honorlog goals` opens it) and the rank table is Rank plan.

### 5.12 Cards (`UI/Moments.lua`)
- As today: the game report, rank up, the honor cap and the weekly recap.
- The recap gives the reason when a week gave no Rank Points (`GetWeekRankReason`) and puts values on its day bars.
- New card kind **ask** (§7.2) for one-time questions.

### 5.13 Demo (`Modules/Demo.lua`)
- `/honorlog demo` fills every screen with sample data. It saves nothing and is never used for marketing pictures.
- `HonorLog.db` is a table of references to `HonorLogDB` and `HonorLogCharDB`. The demo swaps it for a table over stores of its own (made by `InitializeDB` with the two globals set aside, then put back) and restores the real table when it ends. The saved variables are not changed by one byte.
- The sample is built with `RecordGame`, `RecordWorldKill`, `RecordWorldDeath`, `AddHonorGain` and `AddGoal`, from invented names and a fixed seed, with chat lines, sounds and cards held back while it is built.
- The client reads behind `Rank:GetInfo`, `Rank:PlayerLevel`, `GetHonorSummary`, `GetCurrentHonor`, `GetHonorCap`, `GetCurrentMarks`, `GetAllCurrentMarks` and `GetReputationProgress` answer with sample values. Vendor scans, quest rewards and bag contents stay real.
- The window grows by one strip: "Sample data. Nothing is saved." and an Exit button.
- It ends on a second `/honorlog demo`, Exit, closing the window, entering any instance, a real PvP event (a kill, a death, honor gained, a game starting) and logout. Each ends it before the event is handled, so the event lands in the player's own data. It does not start inside an instance.

## 6. Systems

### 6.1 Data version 4
`Data.lua` `DB_VERSION` becomes 4. `STEPS[4]` is additive only: it creates the new tables, so a 2.0 client reading the save keeps working. The new keys and their caps:

| Store | Key | Shape | Cap |
|---|---|---|---|
| char | `ledger` | { t, kind (honor, rank, marks, rep), amount, cause, detail } | 1,000 entries or 30 days |
| char | history entry `board` | compact scoreboard rows (§6.4) | the last 100 games; older entries drop `board` |
| char | `duels` | { t, name, class, won, zone, subzone, length } | 500 |
| account | `marks` | name -> { mark (kos, rival, watch), note, set } | 500 |
| char | `season` | journey week -> { quest, state, paid } | 10 per season |
| account | `guild` | member -> last shared summary, with a time | 200, dropped after 14 days |

New settings, each with its default:

| Key | Default | Meaning |
|---|---|---|
| `bgBox` | nil | nil = ask on the next battleground; true / false = the answer |
| `nearbyEnabled` | false | the nearby list |
| `nearbySound` | false | sounds for marked players |
| `stealthAlert` | false | the stealth warning |
| `guildShare` | false | sharing with the guild |
| `chatAfterGame` | true | the one chat line after each game (existing behaviour, now with a setting) |
| `tooltipHistory` | true | history lines on player tooltips (read-only, nothing appears unasked) |
| `askedOnce` | {} | which one-time questions were answered |
| `lastSeenVersion` | nil | the version the account last ran; a change prints the one "Updated to version" line, a fresh install stores it silently |

### 6.2 Ledger (`Modules/Ledger.lua`)
- It records each change as it happens:
  - honor from `CURRENCY_DISPLAY_UPDATE` (currency 1792);
  - Rank Points from the renown change;
  - reputation from `UPDATE_FACTION`;
  - marks from bag deltas.
- **The cause** is the context at that moment:
  - inside a battleground: the game;
  - `QUEST_TURNED_IN` within 2 s: that quest;
  - `CHAT_MSG_COMBAT_HONOR_GAIN` in the world: a kill;
  - `MERCHANT_SHOW` open: a purchase.
- **Honor lost at the cap:** the chat line reported honor while the currency was at 25,000 and did not rise. It is recorded as kind honor with cause "cap", and shown as lost honor.
- **No Rank Points:** when a game or quest gave none, the reason comes from `Rank:GetWeekRankReason` and `Rank:GetGate`.
- **Reads:** `Ledger:GetWeek(week)`, `Ledger:GetLostHonor(span)`, `Ledger:Explain(entry)`.

### 6.3 Rank level gates and the season journey
- **Gates:** `Rank.LEVEL_GATES` lists a gate only with evidence. Evidence is live game data, or at least two independent player reports with no contrary observation. The existing disproof logic (`Rank:CheckGateEvidence`) stays. The rival claims of rank 5 at level 50 and rank 7 at level 60 are checked before they are added.
- **Journey:** the ten "Field of Honor: Week N" quests (`Data/Quests.lua`, ids 96912 to 96921) and what each paid (`HonorLogDB.questRewards`). Legacy Points appear only if game data confirms them.

### 6.4 Scoreboards
- `Core.lua` `ReadScoreboard` already reads every row after `PVP_MATCH_COMPLETE`. 3.0 keeps the rows on the history entry as `board`, for the last 100 games.
- A row is stored compactly: name, class token, faction, killing blows, honorable kills, deaths, honor and damage, healing and objectives when readable.
- "Led your team" is computed from it.
- Nothing is stored from a board that is not fully readable.

### 6.5 Duels (`Modules/Duels.lua`)
- **Sources:** the duel events in the client's documentation (`DuelInfo`) and the system message naming the winner, with patterns built from the client's own global strings.
- **What is kept:** the result, the opponent, their class, the place and the length.
- Duels never count as world kills or deaths.

### 6.6 Battleground box (`Modules/Battleground.lua`, `UI/BattlegroundBox.lua`)
- **Built on the probe:** `/honorlog probe ui` records the top-centre widget set inside each battleground (`C_UIWidgetManager.GetTopCenterWidgetSetID` and the widget readers). Only what reads as non-secret is used.
- **The strip:** a thin bar at the top centre, HIGH strata.
  - the score or resources;
  - the bases held, flag captures and time;
  - in Alterac Valley, the towers, bunkers, graveyards and mines with their owners.
- **Win predictor** (Arathi Basin, Darkspear Islands):
  - It projects both sides' resources at the current hold rate, learned from the player's own games.
  - It says who wins and when.
  - When losing, it names the smallest change that wins.
  - Shown as an estimate.
- **Calls:** buttons send one message to instance chat per click ("Inc LM", "Inc 3+ ST", "Safe", "Need help"). They are never sent automatically.
- **Asked once:** the first battleground after updating shows an ask card ("Show the battleground box?"). The answer is saved in `bgBox` and can be changed in the options.

### 6.7 Nearby (`Modules/Nearby.lua`, `UI/Nearby.lua`)
- **Built on a probe:** whether enemy player names, levels and classes read from nameplates, target and mouseover in the open world on Forever. If names are secret, the feature ships only with what reads.
- **The list:** enemies seen in the last few minutes, with class, level, guild, mark and how long ago.
  - Updated on `NAME_PLATE_UNIT_ADDED` / `REMOVED`, `PLAYER_TARGET_CHANGED` and `UPDATE_MOUSEOVER_UNIT`. No polling.
- **Marks:** Kill on sight, Rival and Watch, stored per account with an optional note.
- **Alerts**, each off until turned on:
  - a marked player seen;
  - a stealthed class in view (the stealth alert);
  - a revenge suggestion after three deaths to one player within an hour (`Modules/WorldLog.lua`).
- It is hidden inside instances.

### 6.8 Guild (`Modules/Guild.lua`)
- **Messages:** `C_ChatInfo.SendAddonMessage` on the GUILD channel, prefix `HonorLog`.
  - One summary is sent when the player logs in, after each game and at most every 5 minutes.
  - The summary holds week wins and losses, honor, killing blows, world kills, rank and class.
  - Nothing is sent unless `guildShare` is on.
- Received summaries are kept for 14 days.
- **Chat reports:** a tab's summary to guild, party or say. It is sent only after a confirmation, and not offered inside a battleground.
- **Backup:** an export string of the saved data, and an import that shows what it will replace before doing it.

## 7. Behaviour rules

### 7.1 Chat, sound and alerts
These are the 3.0 states of what 2.0 already does:
- **The login line** ("HonorLog loaded...") is removed. After an update, one line names the version and points to `/honorlog`, and only once.
- **The "entered battleground, tracking started" line** is removed.
- **The line after each game** stays, behind `chatAfterGame`.
- **The rank-up and goal-acquired sounds** follow their card settings: with the card off, there is no sound.
- **Goal acquired** is reported once. The second path in `UI/GoalsPanel.lua` goes with that file.

### 7.2 One-time questions
- A question is an ask card: a title, one sentence and two buttons. It is shown at most once and stored in `askedOnce`.
- It never appears in combat. It waits for `PLAYER_REGEN_ENABLED`, as cards do.

### 7.3 Performance
- No `OnUpdate`. Timers are `C_Timer`, and fading is an `AnimationGroup`.
- The battleground box redraws on `UPDATE_UI_WIDGET` only, at most four times a second.
- The nearby list redraws on events and expires entries with one 5-second ticker, which runs only while the list is shown.
- No frame is built until it is first shown.

## 8. Testing contract

Each area has:
- a spec file `Tests/spec_<area>.lua`, loaded from `Tests/run.lua`;
- a step in the wowless driver (`HonorLog/.claude/wowless/addons/HonorLogDriver`);
- a renderer shot in all three states.

A pull request passes:
- the headless test on lua and luajit;
- luacheck with no warnings;
- `api_audit.py` with no new names and nothing with `HasRestrictions`;
- `script_audit.py`;
- wowless with no error naming HonorLog;
- the renderer with no new findings, and the pictures looked at.

The rules in §1 and §7 have tests:
- every new setting defaults as in §6.1;
- no chat line, sound or frame comes from a 3.0 feature while its setting is off;
- every `L` key is used;
- no screen file has a colour literal outside `UI/Kit.lua`.
