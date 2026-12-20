-- HonorLog Window
-- The full window: a frame that looks like an extension of Blizzard's PvP tab, with one tab per registered
-- screen. Screens register themselves (UI/Screens/*.lua) with a create function; a screen's frame is
-- built the first time its tab is shown. The small frame in UI/MainFrame.lua stays the in-battleground tracker.
--
-- Nothing exists before first use: no frame, no ticker, no OnUpdate. While the window is hidden a data
-- change only marks it dirty; the next show refreshes. Loaded after Kit, before the screens.

local _, HonorLog = ...
HonorLog = HonorLog or {}

local Util = HonorLog.Util
local num, str, call = Util.num, Util.str, Util.call
local L = HonorLog.L
local Kit = HonorLog.Kit

local Window = {}
HonorLog.Window = Window

local FRAME_NAME = "HonorLogWindow"
local WIDTH, HEIGHT = 900, 540
local TICK_SECONDS = 30
local STRIP = 22 -- the demo strip along the bottom: the window grows by this much while a demo runs
Window.ICON = "Interface\\Icons\\Spell_Holy_ChampionsBond" -- the broker object's icon, used when it has none yet

Window.screens = {} -- { key, title, order, create }, in tab order
Window.frames = {}  -- key -> the screen's frame, built on first show
Window.dirty = false

local function settings() return HonorLog.db and HonorLog.db.settings end

local function report(err)
    local handler = geterrorhandler and geterrorhandler()
    if handler then handler(err) end
end

--------------------------------------------------------------------------------
-- Screens
--------------------------------------------------------------------------------

-- def = { key, title, order, create = function(parent) return frame end }; the frame has :Refresh().
function Window:RegisterScreen(def)
    if type(def) ~= "table" or not def.key or type(def.create) ~= "function" then return end
    for i, existing in ipairs(self.screens) do
        if existing.key == def.key then table.remove(self.screens, i) break end
    end
    def.order = def.order or 100
    local at = #self.screens + 1
    for i, existing in ipairs(self.screens) do
        if existing.order > def.order then at = i break end
    end
    table.insert(self.screens, at, def)
    if self.tabs then self.tabs:Add(def.key, def.title) end
end

function Window:GetScreen(key)
    for _, def in ipairs(self.screens) do
        if def.key == key then return def end
    end
end

-- Builds the screen's frame the first time, shows it and hides the others.
function Window:ShowScreen(key)
    local def = self:GetScreen(key)
    if not (def and self.frame) then return end
    local frame = self.frames[key]
    if not frame then
        local ok, made = pcall(def.create, self.frame.honorLogContent)
        if not ok then report(made) return end
        frame = made
        frame:SetAllPoints(self.frame.honorLogContent)
        self.frames[key] = frame
    end
    for k, other in pairs(self.frames) do
        if k ~= key then other:Hide() end
    end
    frame:Show()
    self.current = key
    local s = settings()
    if s then s.windowTab = key end
    if self.frame:IsShown() then self:RefreshCurrent() else self.dirty = true end
end

function Window:RefreshCurrent()
    local frame = self.current and self.frames[self.current]
    self.dirty = false
    if frame and frame.Refresh then
        local ok, err = pcall(frame.Refresh, frame)
        if not ok then report(err) end
    end
end

-- A data change: refresh now when shown, else only remember it.
function Window:OnDataChanged()
    if not self.frame then return end
    if self.frame:IsShown() then self:RefreshCurrent() else self.dirty = true end
end

--------------------------------------------------------------------------------
-- The frame
--------------------------------------------------------------------------------

function Window:UpdateTitleBar()
    if not self.frame then return end
    local demo = HonorLog.Demo and HonorLog.Demo.active
    local name = demo and HonorLog.Demo.heroName or Util.unitName("player")
    local level = demo and HonorLog.Rank and HonorLog.Rank:PlayerLevel() or num(call(UnitLevel, "player"))
    local class = str((call(UnitClass, "player")))
    local left
    if name and level then
        left = string.format(L["%s · Level %d %s"], name, level, class or "")
    else
        left = name or ""
    end
    self.leftText:SetText(left)

    local info = HonorLog.Rank and HonorLog.Rank:GetInfo()
    local seconds = info and num(info.secondsToWeeklyReset)
    if seconds and seconds > 0 then
        self.rightText:SetText(string.format(L["Rank week resets in %s"], Kit:Hex("white") .. HonorLog.Rank.FormatSpan(seconds) .. "|r"))
        self.rightText:Show()
    else
        self.rightText:SetText("")
        self.rightText:Hide()
    end
end

local function savePosition(frame)
    local s = settings()
    if not s then return end
    local point, _, relativePoint, x, y = frame:GetPoint()
    s.windowPoint = { point, relativePoint, x, y }
end

-- Builds the window, or returns nil after reporting why it could not: a failure half way never leaves a
-- frame without its tabs behind, and the next try starts again.
function Window:Create()
    if self.frame then return self.frame end
    local frame
    local ok, err = pcall(function() frame = Window:Build() end)
    if ok and frame then
        self.frame = frame
        return frame
    end
    self.tabs, self.leftText, self.rightText = nil, nil, nil
    local partial = _G[FRAME_NAME]
    if type(partial) == "table" and partial.Hide then pcall(partial.Hide, partial) end
    report(err)
    if not self.failed then
        self.failed = true
        HonorLog:Say(L["The HonorLog window could not be built on this client. /honorlog mini still opens the small frame."])
    end
    return nil
end

function Window:Build()
    local frame = Kit:Window(FRAME_NAME, WIDTH, HEIGHT)
    frame:honorLogSetTitle(L["HonorLog"])
    frame:honorLogSetPortrait((HonorLog.ldb and HonorLog.ldb.icon) or Window.ICON)

    local s = settings() or {}
    local p = s.windowPoint
    frame:ClearAllPoints()
    if type(p) == "table" and p[1] then
        frame:SetPoint(p[1], UIParent, p[2] or p[1], num(p[3]) or 0, num(p[4]) or 0)
    else
        frame:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
    end
    local scale = num(s.windowScale)
    frame:SetScale(scale and math.max(0.5, math.min(2, scale)) or 1)
    frame.honorLogOnMoved = savePosition

    if UISpecialFrames then
        local listed = false
        for _, n in ipairs(UISpecialFrames) do if n == FRAME_NAME then listed = true end end
        if not listed then table.insert(UISpecialFrames, FRAME_NAME) end
    end

    -- On the drag strip, which sits above the template's title bar art.
    local bar = frame.honorLogDrag or frame
    self.leftText = Kit:Text(bar, "grey")
    self.leftText:SetPoint("TOPLEFT", frame, "TOPLEFT", 112, -7) -- clear of the portrait frame's gold arc, which reaches about 105 px along the title bar
    self.rightText = Kit:Text(bar, "grey")
    self.rightText:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -52, -7) -- clear of the ? button
    self.rightText:SetJustifyH("RIGHT")

    self:BuildHelpButton(frame)

    self.tabs = Kit:Tabs(frame, function(key) Window:ShowScreen(key) end)
    for _, def in ipairs(self.screens) do self.tabs:Add(def.key, def.title) end

    -- Hooked, not set: a template frame may come with scripts of its own.
    frame:HookScript("OnShow", function()
        Window:UpdateTitleBar()
        if not Window.ticker then
            Window.ticker = C_Timer.NewTicker(TICK_SECONDS, function() Window:UpdateTitleBar() end)
        end
        Window:RefreshCurrent()
    end)
    frame:HookScript("OnHide", function()
        if Window.ticker then
            Window.ticker:Cancel()
            Window.ticker = nil
        end
        if HonorLog.Help then HonorLog.Help:Hide() end
        if HonorLog.Demo and HonorLog.Demo.active then HonorLog.Demo:End("closed") end
    end)
    return frame
end

-- The ? left of the close button opens "How it works" (UI/Help.lua). It sits above the drag strip, which
-- reaches to the close button.
function Window:BuildHelpButton(frame)
    local button = CreateFrame("Button", nil, frame)
    button:SetSize(18, 18)
    local drag = frame.honorLogDrag
    button:SetFrameLevel((drag and num(drag:GetFrameLevel()) or 0) + 2)
    button:SetPoint("RIGHT", frame.honorLogClose or frame, frame.honorLogClose and "LEFT" or "TOPRIGHT", -2, 0)
    local ground = button:CreateTexture(nil, "BACKGROUND")
    ground:SetAllPoints(button)
    Kit:Paint(ground, Kit.SURFACES.groundRaised)
    local line = Kit.COLORS.line
    Kit:Edges(button, line[1], line[2], line[3], 1)
    local hover = button:CreateTexture(nil, "HIGHLIGHT")
    hover:SetAllPoints(button)
    Kit:Paint(hover, Kit.SURFACES.hover)
    local mark = Kit:Text(button, "label")
    mark:SetPoint("CENTER", 0, 0)
    mark:SetText(L["?"])
    button:SetScript("OnClick", function()
        if HonorLog.Help then HonorLog.Help:Toggle() end
    end)
    button:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        GameTooltip:SetText(L["How it works"], 1, 0.82, 0)
        GameTooltip:Show()
    end)
    button:SetScript("OnLeave", function() GameTooltip:Hide() end)
    self.helpButton = button
end

--------------------------------------------------------------------------------
-- Demo strip
--------------------------------------------------------------------------------

-- While a demo runs (Modules/Demo.lua) the window is STRIP pixels taller, so the screens keep their size, and
-- a strip along the bottom says the data is sample data and has the Exit button.
function Window:SetDemo(on)
    local frame = self.frame
    if not frame then return end
    local content = frame.honorLogContent
    if on then
        if not self.demoStrip then
            local strip = CreateFrame("Frame", nil, frame)
            strip:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 6, 6)
            strip:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -6, 6)
            strip:SetHeight(STRIP)
            local wash = strip:CreateTexture(nil, "BACKGROUND")
            wash:SetAllPoints(strip)
            Kit:Paint(wash, Kit.SURFACES.selected)
            local gold = Kit.COLORS.gold
            Kit:Edges(strip, gold[1], gold[2], gold[3], 1)
            local text = Kit:FixedText(strip, "label", 500)
            text:SetPoint("LEFT", strip, "LEFT", 10, 0)
            text:SetText(L["Sample data. Nothing is saved."])
            local exit = Kit:Button(strip, L["Exit"], "small")
            exit:SetSize(70, 18)
            exit:SetPoint("RIGHT", strip, "RIGHT", -4, 0)
            exit:SetScript("OnClick", function()
                if HonorLog.Demo then HonorLog.Demo:End("exit") end
            end)
            strip.honorLogText, strip.honorLogExit = text, exit
            self.demoStrip = strip
        end
        frame:SetHeight(HEIGHT + STRIP)
        content:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -6, 6 + STRIP)
        self.demoStrip:Show()
    else
        if self.demoStrip then self.demoStrip:Hide() end
        frame:SetHeight(HEIGHT)
        content:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -6, 6)
    end
end

--------------------------------------------------------------------------------
-- Opening and closing
--------------------------------------------------------------------------------

function Window:IsShown() return self.frame ~= nil and self.frame:IsShown() end

-- Opens the window on a screen (the saved one by default).
function Window:Show(screenKey)
    local frame = self:Create()
    if not frame then return end
    local s = settings()
    local key = screenKey
    if not self:GetScreen(key) then key = s and s.windowTab end
    if not self:GetScreen(key) then key = self.screens[1] and self.screens[1].key end
    if key and (self.current ~= key or not self.frames[key]) then self.tabs:Select(key) end
    frame:Show()
    -- opened on purpose, so in front of the panels that are already up
    if type(frame.Raise) == "function" then pcall(frame.Raise, frame) end
end

function Window:Hide()
    if self.frame then self.frame:Hide() end
end

function Window:Toggle()
    if self:IsShown() then self:Hide() else self:Show() end
end

--------------------------------------------------------------------------------
-- Entry points and data changes
--------------------------------------------------------------------------------

BINDING_HEADER_HONORLOG = "HonorLog"
BINDING_NAME_HONORLOG_TOGGLE = L["Open or close HonorLog"]

function HonorLog_ToggleWindow() Window:Toggle() end
function HonorLog_OnAddonCompartmentClick() Window:Toggle() end

for _, event in ipairs({ "HonorLog_GameRecorded", "HonorLog_RankUp", "HonorLog_GoalAcquired" }) do
    HonorLog.RegisterCallback(Window, event, function() Window:OnDataChanged() end)
end
if type(HonorLog.OnDataUpdated) == "function" then
    hooksecurefunc(HonorLog, "OnDataUpdated", function()
        local ok, err = pcall(Window.OnDataChanged, Window)
        if not ok then report(err) end
    end)
end
