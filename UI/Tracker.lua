-- HonorLog Tracker
-- The small tracker: a card in the Kit's look (UI/Kit.lua, design.md 5.11) that stays on screen beside the game.
-- It shows honor today, this week and this session, honor an hour in battlegrounds and the Rank Points bar
-- against the weekly cap. It is compact by default; the "+" button adds one row per battleground (games, won -
-- lost, honor), a world PvP line and the session's record and marks. It replaces the 1.x small frame, and keeps
-- that frame's settings: frameVisible, frameExpanded, framePoint, frameScale, frameLocked, frameSize (the width
-- only), frameResizable, showRankBar, visibleCards and viewMode.
--
-- The minimap button's right-click menu lives here too: it is the tracker's way back once it is closed.
--
-- No OnUpdate. While the tracker is shown inside a battleground a C_Timer ticker refreshes the running game's
-- time and honor once a second; the ticker stops when either stops being true. Every number comes from Data.lua,
-- Model.lua and Modules/Rank.lua; this file lays them out, each part under pcall, so one failing part leaves the
-- rest drawn.
--
-- Loaded after UI/Window.lua. Nothing is built until the tracker is first shown.

local _, HonorLog = ...
HonorLog = HonorLog or {}

local Util = HonorLog.Util
local num = Util.num
local L = HonorLog.L
local Kit = HonorLog.Kit

local Tracker = {}
HonorLog.Tracker = Tracker

local FRAME_NAME = "HonorLogTracker"
local WIDTH, MIN_WIDTH, MAX_WIDTH = 290, 290, 450
local PAD = 10            -- inset from the card's edges
local GAP = 6             -- between sections
local ROW_H = 20          -- a battleground row
local LINE_H = 18         -- a text line
local TICK_SECONDS = 1
local COLUMNS = { name = 68, games = 36, record = 84, honor = 68, gap = 4 } -- the rows table, left to right
Tracker.COLUMNS = COLUMNS
local MARK_ICON, MARK_GAP = 14, 8

local function settings() return HonorLog.db and HonorLog.db.settings end
local function commas(n) return HonorLog.Rank.FormatNumber(num(n) or 0) end

local function report(err)
    local handler = geterrorhandler and geterrorhandler()
    if handler then handler(err) end
end

-- One part of an update. A part that raises is reported and the others still draw.
local function part(fn, ...)
    local ok, err = pcall(fn, ...)
    if not ok then report(err) end
end

local function showTip(owner, title, lines)
    GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
    GameTooltip:ClearLines()
    if title then GameTooltip:AddLine(title, 1, 0.82, 0) end
    for _, line in ipairs(lines or {}) do
        if type(line) == "table" then
            GameTooltip:AddDoubleLine(line[1], line[2], 0.66, 0.64, 0.59, 1, 1, 1)
        else
            GameTooltip:AddLine(line, 1, 1, 1, true)
        end
    end
    GameTooltip:Show()
end

local function hideTip() GameTooltip:Hide() end

--------------------------------------------------------------------------------
-- Tooltips of the rows
--------------------------------------------------------------------------------

local RECENT_GAMES = 5

local function showBattlegroundTip(owner, bgType)
    local scope = settings().viewMode
    local stats = HonorLog:GetBGStats(bgType, scope)
    GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
    GameTooltip:ClearLines()
    GameTooltip:AddLine(HonorLog:GetBGDisplayName(bgType), 1, 0.82, 0)
    GameTooltip:AddDoubleLine(L["Won - lost"], string.format("%d - %d", stats.wins, stats.losses), 0.66, 0.64, 0.59, 1, 1, 1)
    if (stats.draws or 0) > 0 or (stats.left or 0) > 0 then
        GameTooltip:AddDoubleLine(L["Draws, left early"], string.format("%d, %d", stats.draws or 0, stats.left or 0), 0.66, 0.64, 0.59, 1, 1, 1)
    end
    local shown = 0
    for _, entry in ipairs(HonorLog:GetHistory(scope, 500)) do
        if entry.bgType == bgType then
            if shown == 0 then
                GameTooltip:AddLine(" ")
                GameTooltip:AddLine(L["Recent games"], 1, 0.82, 0)
            end
            GameTooltip:AddLine(HonorLog:FormatHistoryRow(entry), 1, 1, 1)
            shown = shown + 1
            if shown >= RECENT_GAMES then break end
        end
    end
    GameTooltip:Show()
end

local function showWorldTip(owner)
    local scope = settings().viewMode
    local world = HonorLog:GetWorldPvPStats(scope)
    GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
    GameTooltip:ClearLines()
    GameTooltip:AddLine(L["World PvP"], 1, 0.82, 0)
    GameTooltip:AddDoubleLine(L["Kills, deaths"], string.format("%d, %d", world.kills, world.deaths), 0.66, 0.64, 0.59, 1, 1, 1)
    if (world.killingBlows or 0) > 0 or (world.unknownKills or 0) > 0 then
        GameTooltip:AddDoubleLine(L["Killing blows, unattributed"], string.format("%d, %d", world.killingBlows or 0, world.unknownKills or 0), 0.66, 0.64, 0.59, 1, 1, 1)
    end
    local split = HonorLog:GetWorldHonorSplit(scope)
    GameTooltip:AddDoubleLine(L["Honor from kills, awards, other"],
        string.format("%d, %d, %d", split.kill, split.award, split.other), 0.66, 0.64, 0.59, 1, 0.82, 0)
    local top = HonorLog:GetTopOpponents(5)
    if #top > 0 then
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine(L["Top opponents (kills, deaths)"], 1, 0.82, 0)
        for _, o in ipairs(top) do
            GameTooltip:AddDoubleLine(o.name .. (o.class and (" " .. o.class) or ""),
                string.format("%d, %d", o.kills, o.deaths), 1, 1, 1, 0.66, 0.64, 0.59)
        end
    end
    GameTooltip:Show()
end

--------------------------------------------------------------------------------
-- Building the card
--------------------------------------------------------------------------------

-- Every mouse-enabled part drags the card and opens the menu on a right click, like the card itself.
local function wire(tracker, frame)
    frame:EnableMouse(true)
    frame:RegisterForDrag("LeftButton")
    frame:SetScript("OnDragStart", function() tracker:StartMove() end)
    frame:SetScript("OnDragStop", function() tracker:StopMove() end)
    frame:SetScript("OnMouseUp", function(_, button)
        if button == "RightButton" then tracker:ShowMenu() end
    end)
end

local function text(parent, style, width, justify)
    local fs = width and Kit:FixedText(parent, style, width) or Kit:Text(parent, style)
    if justify then fs:SetJustifyH(justify) end
    return fs
end

local function buildHonor(self, body)
    local row = CreateFrame("Frame", nil, body)
    self.honorRow = row
    -- One small "Honor" label over three equal columns, each with its number and its label centred.
    row.header = Kit:Header(row, L["Honor"])
    row.header:SetPoint("TOPLEFT", row, "TOPLEFT", 0, 0)
    row.header:SetPoint("TOPRIGHT", row, "TOPRIGHT", 0, 0)
    local cells = {}
    self.cellOrder = {}
    local defs = {
        { key = "today", title = L["Honor today"], label = L["Today"], tip = L["Honor earned today. It starts again at midnight, server time."] },
        { key = "week", title = L["Honor this week"], label = L["This week"], tip = L["Honor earned since the weekly reset."] },
        { key = "session", title = L["Honor this session"], label = L["Session"], tip = L["Honor earned since you logged in, or since you reset today's stats."] },
    }
    for _, def in ipairs(defs) do
        local cell = CreateFrame("Frame", nil, row)
        cell:SetSize(80, 34)
        wire(self, cell)
        cell:SetScript("OnEnter", function(owner) showTip(owner, def.title, { def.tip }) end)
        cell:SetScript("OnLeave", hideTip)
        cell.value = text(cell, "value", nil, "CENTER")
        cell.value:SetPoint("TOP", cell, "TOP", 0, -1)
        cell.label = text(cell, "grey", 80, "CENTER")
        cell.label:SetPoint("BOTTOM", cell, "BOTTOM", 0, 1)
        cell.label:SetText(def.label)
        cells[def.key] = cell
        self.cellOrder[#self.cellOrder + 1] = cell
    end
    self.cells = cells

    local rate = CreateFrame("Frame", nil, body)
    self.rateRow = rate
    wire(self, rate)
    rate:SetScript("OnEnter", function(owner)
        if rate.unmeasured then
            showTip(owner, L["Honor an hour in battlegrounds"], { L["Play a battleground to measure it."] })
        else
            showTip(owner, L["Honor an hour in battlegrounds"], { L["Honor earned in battlegrounds this session, over the time spent in them. It needs a minute of play before it shows."] })
        end
    end)
    rate:SetScript("OnLeave", hideTip)
    rate.label = text(rate, "grey", 164)
    rate.label:SetPoint("LEFT", rate, "LEFT", 0, 0)
    rate.label:SetText(L["Honor an hour in battlegrounds"])
    rate.value = text(rate, "value", 100, "RIGHT")
    rate.value:SetPoint("RIGHT", rate, "RIGHT", 0, 0)

    local status = CreateFrame("Frame", nil, body)
    self.statusRow = status
    wire(self, status)
    status.text = text(status, "grey", 268)
    status.text:SetPoint("LEFT", status, "LEFT", 0, 0)
    status:SetScript("OnEnter", function(owner)
        if status.tip then showTip(owner, nil, { status.tip }) end
    end)
    status:SetScript("OnLeave", hideTip)
end

local function buildRank(self, body)
    local rank = CreateFrame("Frame", nil, body)
    self.rankRow = rank
    wire(self, rank)
    rank.badge = Kit:RankBadge(rank, 18)
    rank.badge:SetPoint("TOPLEFT", rank, "TOPLEFT", 0, 0)
    rank.title = text(rank, "labelSmall", 150)
    rank.title:SetPoint("LEFT", rank.badge, "RIGHT", 6, 0)
    rank.note = text(rank, "grey", 100, "RIGHT")
    rank.note:SetPoint("TOPRIGHT", rank, "TOPRIGHT", 0, -3)
    rank.bar = Kit:Bar(rank)
    rank.bar:SetPoint("TOPLEFT", rank, "TOPLEFT", 0, -22)
    rank.bar:SetPoint("TOPRIGHT", rank, "TOPRIGHT", 0, -22)
    -- a darker bronze than the accent, so the white numbers on it read on the fill and on the empty track alike
    rank.bar:SetBarColor(Kit.SURFACES.accent[1] * 0.55, Kit.SURFACES.accent[2] * 0.55, Kit.SURFACES.accent[3] * 0.55)
    rank.barText = Kit:Text(rank.bar, "value")
    rank.barText:SetPoint("CENTER", rank.bar, "CENTER", 0, 0)
    rank.barText:SetJustifyH("CENTER")
    rank.barText:SetShadowColor(0, 0, 0, 1)
    rank.barText:SetShadowOffset(1, -1)
    -- Where the weekly cap falls inside the current rank.
    rank.marker = rank.bar:CreateTexture(nil, "OVERLAY")
    rank.marker:SetWidth(2)
    Kit:Paint(rank.marker, Kit.COLORS.orange)
    rank.marker:Hide()
    rank.bar:SetScript("OnSizeChanged", function() Tracker:PlaceMarker() end)
    rank:SetScript("OnEnter", function(owner)
        GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
        GameTooltip:ClearLines()
        if HonorLog.Rank and HonorLog.Rank:AddTooltipLines(GameTooltip) then GameTooltip:Show() end
    end)
    rank:SetScript("OnLeave", hideTip)
    local base = rank:GetScript("OnMouseUp")
    rank:SetScript("OnMouseUp", function(f, button)
        if button == "LeftButton" and HonorLog.Window then
            HonorLog.Window:Show("rank")
        elseif base then
            base(f, button)
        end
    end)
end

-- Header, one row per battleground, the world line, the session record and the marks.
local function buildRows(self, body)
    local rows = CreateFrame("Frame", nil, body)
    self.rowsSection = rows
    local line = rows:CreateTexture(nil, "ARTWORK")
    line:SetHeight(1)
    line:SetPoint("TOPLEFT", rows, "TOPLEFT", 0, 0)
    line:SetPoint("TOPRIGHT", rows, "TOPRIGHT", 0, 0)
    Kit:Paint(line, Kit.COLORS.line, 0.5)

    -- one small grey line says whose games the table counts
    local scope = CreateFrame("Frame", nil, rows)
    self.scopeRow = scope
    scope.text = text(scope, "grey", 268)
    scope.text:SetPoint("LEFT", scope, "LEFT", 0, 0)

    local function columns(row, style)
        style = style or "value"
        row.name = text(row, style == "grey" and "grey" or "labelSmall", COLUMNS.name)
        row.name:SetPoint("LEFT", row, "LEFT", 0, 0)
        row.games = text(row, style, COLUMNS.games, "RIGHT")
        row.games:SetPoint("RIGHT", row, "RIGHT", -(COLUMNS.honor + COLUMNS.record + 2 * COLUMNS.gap), 0)
        row.record = text(row, style, COLUMNS.record, "RIGHT")
        row.record:SetPoint("RIGHT", row, "RIGHT", -(COLUMNS.honor + COLUMNS.gap), 0)
        row.honor = text(row, style, COLUMNS.honor, "RIGHT")
        row.honor:SetPoint("RIGHT", row, "RIGHT", 0, 0)
    end

    local header = CreateFrame("Frame", nil, rows)
    self.headerRow = header
    wire(self, header)
    columns(header, "grey")
    header.name:SetText(L["Battleground"])
    header.games:SetText(L["Games"])
    header.record:SetText(L["Won - lost"])
    header.honor:SetText(L["Honor"])

    self.bgRows = {}
    for _, bgType in ipairs(HonorLog.BG_ORDER) do
        local row = CreateFrame("Frame", nil, rows)
        row.bgType = bgType
        wire(self, row)
        columns(row)
        Kit:Hover(row)
        row:SetScript("OnEnter", function(owner) showBattlegroundTip(owner, bgType) end)
        row:SetScript("OnLeave", hideTip)
        row.name:SetText(HonorLog:GetBGShortName(bgType))
        self.bgRows[bgType] = row
    end

    -- World PvP is a row of the table: kills - deaths, and the honor when there is any
    local world = CreateFrame("Frame", nil, rows)
    self.worldRow = world
    wire(self, world)
    columns(world)
    Kit:Hover(world)
    world.name:SetText(L["World PvP"])
    world:SetScript("OnEnter", function(owner) showWorldTip(owner) end)
    world:SetScript("OnLeave", hideTip)

    local record = CreateFrame("Frame", nil, rows)
    self.recordRow = record
    wire(self, record)
    record.text = text(record, "value", 268)
    record.text:SetPoint("LEFT", record, "LEFT", 0, 0)

    local marks = CreateFrame("Frame", nil, rows)
    self.marksRow = marks
    wire(self, marks)
    marks.label = text(marks, "grey", 268)
    marks.label:SetPoint("TOPLEFT", marks, "TOPLEFT", 0, -1)
    marks.label:SetText(L["Marks this session"])
    marks.slots = {}
    for _, bgType in ipairs(HonorLog.BG_ORDER) do
        local slot = CreateFrame("Frame", nil, marks)
        slot:SetSize(MARK_ICON, LINE_H)
        slot.icon = Kit:MarkIcon(slot, MARK_ICON)
        slot.icon:SetPoint("LEFT", slot, "LEFT", 0, 0)
        slot.icon:SetBattleground(bgType)
        slot.count = text(slot, "value", 30)
        slot.count:SetPoint("LEFT", slot.icon, "RIGHT", 4, 0)
        marks.slots[bgType] = slot
    end
end

local function buildCard(self)
    local width = WIDTH
    local saved = settings().frameSize
    if type(saved) == "table" and num(saved[1]) then width = math.max(MIN_WIDTH, math.min(MAX_WIDTH, num(saved[1]))) end

    local card = Kit:Card(FRAME_NAME, width)
    card:SetFrameStrata("MEDIUM")
    card:SetMovable(true)
    card:SetResizable(true)
    card:SetTitle(L["HonorLog"])
    card.honorLogTitleText:SetWidth(width - 80)
    self.frame = card

    -- The body follows the card's width, so a resize moves the right edge along.
    local body = card.honorLogBody
    body:SetPoint("TOPRIGHT", card, "TOPRIGHT", -1, -(Kit.CARD_STRIP + 1))
    self.body = body

    card:RegisterForDrag("LeftButton")
    card:SetScript("OnDragStart", function() self:StartMove() end)
    card:SetScript("OnDragStop", function() self:StopMove() end)
    card:SetScript("OnMouseUp", function(_, button)
        if button == "RightButton" then self:ShowMenu() end
    end)
    card:SetScript("OnShow", function() self:Update() end)
    card:SetScript("OnHide", function() self:SyncTicker() end)

    -- The close button: hides the card, and says how to bring it back (a click here is the one way to lose the
    -- tracker without having typed the way back).
    card.honorLogClose:SetScript("OnClick", function() self:Close() end)

    -- "+" adds the battleground rows, "-" takes them away.
    local toggle = Kit:Button(card, "+", "small")
    toggle:SetSize(22, 18)
    toggle:SetPoint("TOPRIGHT", card, "TOPRIGHT", -(Kit.CARD_STRIP + 4), -4)
    toggle:SetFrameLevel(card:GetFrameLevel() + 5)
    toggle:SetScript("OnClick", function() self:ToggleRows() end)
    toggle:SetScript("OnEnter", function(owner)
        showTip(owner, nil, { settings().frameExpanded and L["Hide the battleground rows"] or L["Show a row for each battleground"] })
    end)
    toggle:SetScript("OnLeave", hideTip)
    card.honorLogToggle = toggle

    -- A grip for the width; the height follows the content.
    local grip = CreateFrame("Button", nil, card)
    grip:SetSize(16, 16)
    grip:SetPoint("BOTTOMRIGHT", card, "BOTTOMRIGHT", -2, 2)
    grip:SetFrameLevel(card:GetFrameLevel() + 10)
    local gripTexture = grip:CreateTexture(nil, "ARTWORK")
    gripTexture:SetAllPoints()
    gripTexture:SetTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
    grip:SetScript("OnMouseDown", function(_, button)
        local s = settings()
        if button == "LeftButton" and s.frameResizable and not s.frameLocked then
            local h = card:GetHeight() or 1
            card:SetResizeBounds(MIN_WIDTH, h, MAX_WIDTH, h)
            card:StartSizing("BOTTOMRIGHT")
            self.sizing = true
        end
    end)
    grip:SetScript("OnMouseUp", function()
        if not self.sizing then return end
        self.sizing = false
        card:StopMovingOrSizing()
        settings().frameSize = { card:GetWidth(), card:GetHeight() }
        self:Update()
    end)
    card.honorLogGrip = grip

    buildHonor(self, body)
    buildRank(self, body)
    buildRows(self, body)

    -- Position, scale and the rows state come from the saved settings.
    local s = settings()
    local p = s.framePoint
    card:ClearAllPoints()
    if type(p) == "table" and p[1] then
        card:SetPoint(p[1], UIParent, p[3] or p[1], num(p[4]) or 0, num(p[5]) or 0)
    else
        card:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
    end
    card:SetScale(num(s.frameScale) or 1)
    self:UpdateGrip()
    return card
end

--------------------------------------------------------------------------------
-- Moving, sizing, showing
--------------------------------------------------------------------------------

function Tracker:StartMove()
    if not self.frame or settings().frameLocked then return end
    self.moving = true
    self.frame:StartMoving()
end

function Tracker:StopMove()
    if not self.frame or not self.moving then return end
    self.moving = false
    self.frame:StopMovingOrSizing()
    local point, _, relPoint, x, y = self.frame:GetPoint()
    settings().framePoint = { point, nil, relPoint, x, y }
end

-- The size grip shows while resizing is on and the card is not locked.
function Tracker:UpdateGrip()
    if not self.frame then return end
    local s = settings()
    self.frame.honorLogGrip:SetShown(s.frameResizable and not s.frameLocked and true or false)
end

function Tracker:SetLocked(locked)
    settings().frameLocked = locked and true or false
    self:UpdateGrip()
end

function Tracker:SetResizable(on)
    settings().frameResizable = on and true or false
    self:UpdateGrip()
end

function Tracker:ResetSize()
    settings().frameSize = nil
    if self.frame then
        self.frame:SetWidth(WIDTH)
        self:Update()
    end
end

function Tracker:SetScale(scale)
    if self.frame then self.frame:SetScale(num(scale) or 1) end
end

-- Back to the middle of the screen at full scale (the options' "Reset frame").
function Tracker:ResetPosition()
    local s = settings()
    s.framePoint = { "CENTER", nil, "CENTER", 0, 0 }
    s.frameScale = 1.0
    if self.frame then
        self.frame:ClearAllPoints()
        self.frame:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
        self.frame:SetScale(1.0)
    end
end

function Tracker:IsShown() return self.frame ~= nil and self.frame:IsShown() end

function Tracker:SetShown(show)
    local s = settings()
    if not s then return end
    s.frameVisible = show and true or false
    if show then
        if not self.frame then buildCard(self) end
        self.frame:Show()
        self:Update()
    elseif self.frame then
        self.frame:Hide()
    end
    self:SyncTicker()
end

function Tracker:Toggle()
    self:SetShown(not self:IsShown())
end

function Tracker:Close()
    self:SetShown(false)
    HonorLog:Say(L["Small tracker hidden. Bring it back with /honorlog mini, the minimap button's right-click menu or the options."])
end

function Tracker:SetRows(on)
    settings().frameExpanded = on and true or false
    self:Update()
end

function Tracker:ToggleRows()
    self:SetRows(not settings().frameExpanded)
end

-- Builds the card when it is to be shown at login.
function Tracker:Init()
    local s = settings()
    if not s then return end
    if s.frameVisible then self:SetShown(true) end
end

--------------------------------------------------------------------------------
-- Ticker: the running game's clock, only while it is on screen
--------------------------------------------------------------------------------

function Tracker:SyncTicker()
    local wanted = self:IsShown() and HonorLog:IsInBG() and true or false
    if wanted and not self.ticker then
        self.ticker = C_Timer.NewTicker(TICK_SECONDS, function() Tracker:Update() end)
    elseif not wanted and self.ticker then
        self.ticker:Cancel()
        self.ticker = nil
    end
end

--------------------------------------------------------------------------------
-- Updating
--------------------------------------------------------------------------------

function Tracker:PlaceMarker()
    local rank = self.rankRow
    if not rank or not self.markerAt then
        if rank then rank.marker:Hide() end
        return
    end
    local w = rank.bar:GetWidth() or 0
    rank.marker:ClearAllPoints()
    rank.marker:SetPoint("TOP", rank.bar, "TOPLEFT", w * self.markerAt, 0)
    rank.marker:SetPoint("BOTTOM", rank.bar, "BOTTOMLEFT", w * self.markerAt, 0)
    rank.marker:Show()
end

local function updateHonor(self)
    local h = HonorLog:GetHonorSummary()
    self.cells.today.value:SetText(commas(h.today))
    self.cells.week.value:SetText(commas(h.week))
    self.cells.session.value:SetText(commas(h.session))
    local rate = self.rateRow
    if (h.perHour or 0) > 0 then
        rate.value:SetText(string.format(L["about %s"], commas(h.perHour)))
        rate.unmeasured = false
    else
        rate.value:SetText(L["Not yet"]) -- the tooltip says why
        rate.unmeasured = true
    end
end

-- The line under the numbers: the running game, or (compact only, and only when something happened) the
-- world PvP of this session. With the rows open the world line is a row of the table instead.
local function updateStatus(self)
    local status = self.statusRow
    status.shown = false
    local bg = HonorLog:GetCurrentBG()
    local line
    if bg then
        local started = HonorLog:GetBGStartTime()
        local elapsed = started and math.max(0, math.floor(GetTime() - started)) or 0
        line = string.format(L["%s, %s"], HonorLog:GetBGDisplayName(bg), HonorLog:FormatDuration(elapsed))
        local gained = HonorLog:GetBGHonorAccumulated() or 0
        if gained > 0 then line = line .. string.format(L[", +%s honor"], commas(gained)) end
    elseif not settings().frameExpanded then
        local w = HonorLog:GetSessionWorldPvPStats() or {}
        if (w.kills or 0) > 0 or (w.deaths or 0) > 0 then
            line = string.format(L["World PvP this session: %d kills, %d deaths"], w.kills or 0, w.deaths or 0)
            if (w.honor or 0) > 0 then line = line .. string.format(L[", +%s honor"], commas(w.honor)) end
        end
    end
    if line then
        status.shown = true
        status.text:SetText(line)
        status.tip = line
    end
end

local function updateRank(self)
    local rank = self.rankRow
    local info = HonorLog.Rank and HonorLog.Rank:GetInfo()
    local s = settings()
    if not info or s.showRankBar == false then
        self.rankShown = false
        return
    end
    self.rankShown = true
    rank.badge.number:SetText(info.rank > 0 and tostring(info.rank) or "")
    local title = info.rank > 0 and string.format(L["Rank %d: %s"], info.rank, info.title) or info.title
    rank.title:SetText(title)
    if info.gate and info.gate.blocking then
        rank.note:SetText(string.format(L["Rank %d needs level %d"], info.gate.rank, info.gate.level))
    elseif info.weekCapRank > 0 then
        rank.note:SetText(string.format(info.capped and L["Capped at Rank %d"] or L["Weekly cap: Rank %d"], info.weekCapRank))
    else
        rank.note:SetText("")
    end
    if info.threshold > 0 then
        rank.barText:SetText(string.format(L["%s / %s Rank Points"], commas(info.points), commas(info.threshold)))
    else
        rank.barText:SetText(string.format(L["%s Rank Points"], commas(info.totalPoints)))
    end
    rank.bar:SetValue01((info.percent or 0) / 100)
    local capPos = info.weekCapTotal - (info.totalPoints - info.points)
    self.markerAt = (info.threshold > 0 and capPos > 0 and capPos < info.threshold) and (capPos / info.threshold) or nil
    self:PlaceMarker()
end

-- The rows below the compact part. Sets self.rowsHeight (0 when they are off) and places each row.
local function updateRows(self)
    local s = settings()
    local section = self.rowsSection
    if not s.frameExpanded then
        self.rowsHeight = 0
        section:Hide()
        return
    end
    section:Show()
    local scope = s.viewMode
    local cards = s.visibleCards or {}
    local y = GAP

    local function put(frame, h)
        frame:ClearAllPoints()
        frame:SetPoint("TOPLEFT", section, "TOPLEFT", 0, -y)
        frame:SetPoint("TOPRIGHT", section, "TOPRIGHT", 0, -y)
        frame:SetHeight(h)
        frame:Show()
        y = y + h
    end

    self.scopeRow.text:SetText(scope == "account" and L["Account, all games"] or L["This character, all games"])
    put(self.scopeRow, LINE_H)
    put(self.headerRow, LINE_H)

    for _, bgType in ipairs(HonorLog.BG_ORDER) do
        local row = self.bgRows[bgType]
        if cards[bgType] == false then
            row:Hide()
        else
            local stats = HonorLog:GetBGStats(bgType, scope)
            put(row, ROW_H)
            if stats.played > 0 then
                row.games:SetText(commas(stats.played))
                row.record:SetText(string.format("%s - %s", commas(stats.wins), commas(stats.losses)))
                row.honor:SetText(commas(stats.honorLifetime))
                Kit:PaintText(row.name, Kit.COLORS.gold)
            else
                row.games:SetText("0")
                row.record:SetText("0 - 0")
                row.honor:SetText("0")
            end
        end
    end

    if cards.World == false then
        self.worldRow:Hide()
    else
        local w = HonorLog:GetWorldPvPStats(scope)
        local row = self.worldRow
        row.games:SetText("")
        row.record:SetText(string.format("%s - %s", commas(w.kills or 0), commas(w.deaths or 0)))
        row.honor:SetText((w.honor or 0) > 0 and commas(w.honor) or "") -- no "0 honor"
        put(row, ROW_H)
    end

    local total = HonorLog:GetTotalSessionStats()
    if total.played > 0 then
        self.recordRow.text:SetText(string.format(L["Won - lost this session: %d - %d, %.0f%% won"], total.wins, total.losses, total.winrate))
    else
        self.recordRow.text:SetText(L["No games this session"])
    end
    put(self.recordRow, LINE_H)

    -- Each icon and its count get a slot sized from the count's text; the slots wrap to the next line when the
    -- row is full.
    local any = false
    local sessionStats = HonorLog.db.char.session
    local inner = self:InnerWidth()
    local x, line = 0, 1
    for _, bgType in ipairs(HonorLog.BG_ORDER) do
        local slot = self.marksRow.slots[bgType]
        local count = sessionStats[bgType] and num(sessionStats[bgType].marks) or 0
        if count > 0 then
            any = true
            local label = commas(count)
            local countW = math.ceil(Kit:Chars(label) * 8) + 2 -- digits of the value font run wider than the 12 point average
            local w = MARK_ICON + 4 + countW
            if x > 0 and x + w > inner then x, line = 0, line + 1 end
            slot.count:SetText(label)
            slot.count:SetWidth(countW)
            slot:SetSize(w, LINE_H)
            slot:ClearAllPoints()
            slot:SetPoint("TOPLEFT", self.marksRow, "TOPLEFT", x, -(LINE_H * line))
            slot.honorLogX, slot.honorLogWidth, slot.honorLogLine = x, w, line
            slot:Show()
            x = x + w + MARK_GAP
        else
            slot:Hide()
        end
    end
    self.marksRow.label:SetText(any and L["Marks this session"] or L["No marks this session"])
    put(self.marksRow, LINE_H * (any and (line + 1) or 1))

    self.rowsHeight = y + GAP
end

-- The width the sections have: the card less its edges and the inset on both sides.
function Tracker:InnerWidth()
    local w = self.frame and self.frame:GetWidth() or 0
    if w <= 0 then w = WIDTH end
    return w - 2 - 2 * PAD
end

-- Three equal columns of honor, each centred on its own.
function Tracker:PlaceColumns()
    local w = math.floor(self:InnerWidth() / 3)
    for i, cell in ipairs(self.cellOrder) do
        cell:SetSize(w, 34)
        cell.label:SetWidth(w)
        cell:ClearAllPoints()
        cell:SetPoint("TOPLEFT", self.honorRow, "TOPLEFT", (i - 1) * w, -20)
        cell.honorLogX, cell.honorLogWidth = (i - 1) * w, w
    end
end

-- Stacks the sections and sizes the card around them.
function Tracker:Layout()
    local body = self.body
    local y = 8
    local function put(frame, h)
        frame:ClearAllPoints()
        frame:SetPoint("TOPLEFT", body, "TOPLEFT", PAD, -y)
        frame:SetPoint("TOPRIGHT", body, "TOPRIGHT", -PAD, -y)
        frame:SetHeight(h)
        frame:Show()
        y = y + h + GAP
    end
    self.frame.honorLogTitleText:SetWidth(math.max(40, (self.frame:GetWidth() or WIDTH) - 80))
    put(self.honorRow, 54)
    self:PlaceColumns()
    put(self.rateRow, LINE_H)
    if self.statusRow.shown then
        put(self.statusRow, LINE_H)
    else
        self.statusRow:Hide()
    end
    if self.rankShown then
        put(self.rankRow, 38)
    else
        self.rankRow:Hide()
    end
    if (self.rowsHeight or 0) > 0 then
        self.rowsSection:ClearAllPoints()
        self.rowsSection:SetPoint("TOPLEFT", body, "TOPLEFT", PAD, -(y - GAP))
        self.rowsSection:SetPoint("TOPRIGHT", body, "TOPRIGHT", -PAD, -(y - GAP))
        self.rowsSection:SetHeight(self.rowsHeight)
        y = y - GAP + self.rowsHeight
    end
    self.frame:SetBodyHeight(y)
    -- the toggle's label follows the state
    local expanded = settings().frameExpanded
    self.frame.honorLogToggle:SetText(expanded and "-" or "+")
end

function Tracker:Update()
    local s = settings()
    if not (s and self.frame and self.frame:IsShown()) then
        self:SyncTicker()
        return
    end
    part(updateHonor, self)
    part(updateStatus, self)
    part(updateRank, self)
    part(updateRows, self)
    part(self.Layout, self)
    self:SyncTicker()
end

--------------------------------------------------------------------------------
-- The right-click menu (the card, and the minimap button)
--------------------------------------------------------------------------------

local menuFrame

local function resetStats(scopeName)
    local db = HonorLog.db
    if scopeName == "char" then
        for bgType in pairs(db.char.battlegrounds) do db.char.battlegrounds[bgType] = HonorLog.NewBGStats() end
        db.char.worldPvP = HonorLog.NewWorldStats()
        db.char.opponents = {}
        db.char.history = {}
        if HonorLog.WorldLog then HonorLog.WorldLog:Reset() end
        if HonorLog.Weeks then HonorLog.Weeks:Reset() end
        if HonorLog.Met then HonorLog.Met:Reset() end
        HonorLog:ResetSession()
        HonorLog:Say(L["Character stats reset."])
    else
        for bgType in pairs(db.global.battlegrounds) do db.global.battlegrounds[bgType] = HonorLog.NewBGStats() end
        db.global.worldPvP = HonorLog.NewWorldStats()
        db.global.history = {}
        HonorLog:Say(L["Account stats reset."])
    end
    Tracker:Update()
end

local function menuItem(text, func, extra)
    local info = UIDropDownMenu_CreateInfo()
    info.text = text
    info.notCheckable = true
    info.func = func
    for k, v in pairs(extra or {}) do info[k] = v end
    return info
end

local function initMenu(_, level, menuList)
    level = level or 1
    local s = settings()
    local function add(info) UIDropDownMenu_AddButton(info, level) end
    if level == 1 then
        add(menuItem(Kit:Hex("gold") .. L["HonorLog"] .. "|r", nil, { isTitle = true }))
        add(menuItem(L["Open HonorLog"], function()
            if HonorLog.Window then HonorLog.Window:Show() end
        end))
        -- The minimap button's menu is where a player looks once the tracker is gone.
        add(menuItem(s.frameVisible and L["Hide small tracker"] or L["Show small tracker"], function()
            Tracker:SetShown(not settings().frameVisible)
        end))
        add(menuItem("", nil, { disabled = true }))
        add(menuItem(string.format(L["View: %s"], s.viewMode == "account" and L["Account-wide"] or L["Character"]), function()
            local st = settings()
            st.viewMode = st.viewMode == "account" and "character" or "account"
            Tracker:Update()
        end))
        add(menuItem(s.frameLocked and L["Unlock small tracker"] or L["Lock small tracker"], function()
            Tracker:SetLocked(not settings().frameLocked)
            HonorLog:Say(settings().frameLocked and L["Small tracker locked."] or L["Small tracker unlocked."])
        end))
        add(menuItem(s.frameResizable and L["Turn resizing off"] or L["Turn resizing on"], function()
            Tracker:SetResizable(not settings().frameResizable)
            HonorLog:Say(settings().frameResizable and L["Small tracker resizing is on."] or L["Small tracker resizing is off."])
        end))
        add(menuItem(L["Reset small tracker size"], function() Tracker:ResetSize() end))
        add(menuItem("", nil, { disabled = true }))
        add(menuItem(L["Print stats"], function() HonorLog:PrintStats() end))
        add(menuItem(L["Reset today"], function()
            HonorLog:ResetSession()
            HonorLog:Say(L["Today's stats reset."])
        end))
        add(menuItem(L["Reset stats"], nil, { hasArrow = true, menuList = "RESET_STATS" }))
        add(menuItem(L["Export data"], function() HonorLog:ShowExportFrame() end))
        add(menuItem("", nil, { disabled = true }))
        add(menuItem(L["Options"], function() HonorLog:OpenOptions() end))
        add(menuItem(L["Close"], function() CloseDropDownMenus() end))
    elseif level == 2 and menuList == "RESET_STATS" then
        add(menuItem(L["Character stats"], function() resetStats("char") end))
        add(menuItem(L["Account stats"], function() resetStats("account") end))
    end
end

function Tracker:ShowMenu()
    if not menuFrame then
        menuFrame = CreateFrame("Frame", "HonorLogTrackerMenu", UIParent, "UIDropDownMenuTemplate")
    end
    -- Initialised on each show, so the entries read the current state.
    UIDropDownMenu_Initialize(menuFrame, initMenu, "MENU")
    local x, y = GetCursorPosition()
    local scale = UIParent:GetEffectiveScale()
    menuFrame:ClearAllPoints()
    menuFrame:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", x / scale, y / scale)
    ToggleDropDownMenu(1, nil, menuFrame, "cursor", 0, 0)
end

Tracker.initMenu = initMenu -- the test builds the entries from it
