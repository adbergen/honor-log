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
local DOT = " \194\183 "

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
    local cells = {}
    local defs = {
        { key = "today", label = L["Honor today"], tip = L["Honor earned today. It starts again at midnight, server time."], width = 80, anchor = "LEFT", justify = "LEFT" },
        { key = "week", label = L["Honor this week"], tip = L["Honor earned since the weekly reset."], width = 92, anchor = "CENTER", justify = "CENTER" },
        { key = "session", label = L["Honor this session"], tip = L["Honor earned since you logged in, or since you reset today's stats."], width = 100, anchor = "RIGHT", justify = "RIGHT" },
    }
    for i, def in ipairs(defs) do
        local cell = CreateFrame("Frame", nil, row)
        cell:SetSize(def.width, 34)
        cell:SetPoint(def.anchor, row, def.anchor, 0, 0)
        wire(self, cell)
        cell:SetScript("OnEnter", function(owner) showTip(owner, def.label, { def.tip }) end)
        cell:SetScript("OnLeave", hideTip)
        cell.value = text(cell, "value", nil, def.justify)
        cell.value:SetPoint("TOP" .. (def.anchor == "CENTER" and "" or def.anchor), cell, "TOP" .. (def.anchor == "CENTER" and "" or def.anchor), 0, -1)
        cell.label = text(cell, "grey", def.width, def.justify)
        cell.label:SetPoint("BOTTOM" .. (def.anchor == "CENTER" and "" or def.anchor), cell, "BOTTOM" .. (def.anchor == "CENTER" and "" or def.anchor), 0, 1)
        cell.label:SetText(def.label)
        cells[def.key] = cell
    end
    self.cells = cells

    local rate = CreateFrame("Frame", nil, body)
    self.rateRow = rate
    wire(self, rate)
    rate:SetScript("OnEnter", function(owner)
        showTip(owner, L["Honor an hour in battlegrounds"], { L["Honor earned in battlegrounds this session, over the time spent in them. It needs a minute of play before it shows."] })
    end)
    rate:SetScript("OnLeave", hideTip)
    rate.label = text(rate, "grey", 190)
    rate.label:SetPoint("LEFT", rate, "LEFT", 0, 0)
    rate.label:SetText(L["Honor an hour in battlegrounds"])
    rate.value = text(rate, "value", 80, "RIGHT")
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
    rank.bar:SetBarColor(Kit.SURFACES.accent[1], Kit.SURFACES.accent[2], Kit.SURFACES.accent[3])
    rank.barText = Kit:Text(rank.bar, "value")
    rank.barText:SetPoint("CENTER", rank.bar, "CENTER", 0, 0)
    rank.barText:SetJustifyH("CENTER")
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

    local function columns(row)
        row.name = text(row, "labelSmall", 90)
        row.name:SetPoint("LEFT", row, "LEFT", 0, 0)
        row.games = text(row, "value", 56, "RIGHT")
        row.games:SetPoint("RIGHT", row, "RIGHT", -176, 0)
        row.record = text(row, "value", 84, "RIGHT")
        row.record:SetPoint("RIGHT", row, "RIGHT", -88, 0)
        row.honor = text(row, "value", 84, "RIGHT")
        row.honor:SetPoint("RIGHT", row, "RIGHT", 0, 0)
    end

    local header = CreateFrame("Frame", nil, rows)
    self.headerRow = header
    wire(self, header)
    columns(header)
    for _, key in ipairs({ "name", "games", "record", "honor" }) do Kit:PaintText(header[key], Kit.COLORS.grey) end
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

    local world = CreateFrame("Frame", nil, rows)
    self.worldRow = world
    wire(self, world)
    Kit:Hover(world)
    world.text = text(world, "value", 268)
    world.text:SetPoint("LEFT", world, "LEFT", 0, 0)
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
    marks.label = text(marks, "grey", 120)
    marks.label:SetPoint("LEFT", marks, "LEFT", 0, 0)
    marks.label:SetText(L["Marks this session"])
    marks.slots = {}
    local x = 124
    for _, bgType in ipairs(HonorLog.BG_ORDER) do
        local slot = CreateFrame("Frame", nil, marks)
        slot:SetSize(60, LINE_H)
        slot:SetPoint("LEFT", marks, "LEFT", x, 0)
        slot.icon = Kit:MarkIcon(slot, 14)
        slot.icon:SetPoint("LEFT", slot, "LEFT", 0, 0)
        slot.icon:SetBattleground(bgType)
        slot.count = text(slot, "value", 40)
        slot.count:SetPoint("LEFT", slot.icon, "RIGHT", 4, 0)
        marks.slots[bgType] = slot
        x = x + 36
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
    else
        rate.value:SetText(L["Not measured yet"])
    end
end

local function updateStatus(self)
    local status = self.statusRow
    local bg = HonorLog:GetCurrentBG()
    if bg then
        local started = HonorLog:GetBGStartTime()
        local elapsed = started and math.max(0, math.floor(GetTime() - started)) or 0
        local line = string.format(L["%s, %s"], HonorLog:GetBGDisplayName(bg), HonorLog:FormatDuration(elapsed))
        local gained = HonorLog:GetBGHonorAccumulated() or 0
        if gained > 0 then line = line .. string.format(L[", +%s honor"], commas(gained)) end
        status.text:SetText(line)
        status.tip = line
    else
        local w = HonorLog:GetSessionWorldPvPStats() or {}
        local line = string.format(L["World PvP this session: %d kills, %d deaths"], w.kills or 0, w.deaths or 0)
        if (w.honor or 0) > 0 then line = line .. string.format(L[", +%s honor"], commas(w.honor)) end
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
        rank.note:SetText(string.format(info.capped and L["Capped at rank %d"] or L["Weekly cap: rank %d"], info.weekCapRank))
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

    self.headerRow.name:SetText(scope == "account" and L["Account-wide"] or L["Character"])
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
        local honor = w.honor or 0
        self.worldRow.text:SetText(string.format(L["World PvP: %d kills, %d deaths, %s honor"], w.kills or 0, w.deaths or 0, commas(honor)))
        put(self.worldRow, LINE_H)
    end

    local total = HonorLog:GetTotalSessionStats()
    if total.played > 0 then
        self.recordRow.text:SetText(string.format(L["Won - lost this session: %d - %d, %.0f%% won"], total.wins, total.losses, total.winrate))
    else
        self.recordRow.text:SetText(L["No games this session"])
    end
    put(self.recordRow, LINE_H)

    local any = false
    local sessionStats = HonorLog.db.char.session
    for _, bgType in ipairs(HonorLog.BG_ORDER) do
        local slot = self.marksRow.slots[bgType]
        local count = sessionStats[bgType] and num(sessionStats[bgType].marks) or 0
        if count > 0 then
            any = true
            slot.count:SetText(commas(count))
            slot:Show()
        else
            slot:Hide()
        end
    end
    self.marksRow.label:SetText(any and L["Marks this session"] or L["No marks this session"])
    put(self.marksRow, LINE_H)

    self.rowsHeight = y + GAP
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
    put(self.honorRow, 34)
    put(self.rateRow, LINE_H)
    put(self.statusRow, LINE_H)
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
    -- the title strip's own text and the toggle's label follow the state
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
        add(menuItem(s.frameLocked and L["Unlock frame"] or L["Lock frame"], function()
            Tracker:SetLocked(not settings().frameLocked)
            HonorLog:Say(settings().frameLocked and L["Frame locked."] or L["Frame unlocked."])
        end))
        add(menuItem(s.frameResizable and L["Turn resizing off"] or L["Turn resizing on"], function()
            Tracker:SetResizable(not settings().frameResizable)
            HonorLog:Say(settings().frameResizable and L["Frame resizing is on."] or L["Frame resizing is off."])
        end))
        add(menuItem(L["Reset frame size"], function() Tracker:ResetSize() end))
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
