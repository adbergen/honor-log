-- HonorLog Help
-- "How it works": a Kit card, opened from the ? button on the window's title bar, with one short paragraph for
-- each number the addon shows. It is built the first time it is shown. Nothing runs per frame.
--
-- Loaded after UI/Window.lua, which opens it. The ledger, the battleground box, nearby enemies and the guild
-- board are left out until they exist.

local _, HonorLog = ...
HonorLog = HonorLog or {}

local Util = HonorLog.Util
local num = Util.num
local L = HonorLog.L
local Kit = HonorLog.Kit

local Help = {}
HonorLog.Help = Help

local CARD_NAME = "HonorLogHelpCard"
local WIDTH = 520
local PAD, GAP, HEAD = 12, 8, 16
local LINE = 14 -- a line of the paragraph text, when the client does not measure it

-- Heading and paragraph, in the order a player meets the numbers.
local TOPICS = {
    { L["Honor"], L["Honor is the currency you spend on PvP gear. HonorLog reads your total from the game and adds up what you earn today, this week and this session. Honor stops counting at the cap."] },
    { L["Marks"], L["Marks of Honor come from battlegrounds, one kind for each. HonorLog counts the marks you hold, in your bags and bank, and the marks each game gave."] },
    { L["Rank Points"], L["Rank Points fill your PvP rank. The game sets a weekly cap on your rank, and the cap rises each rank week. The Rank plan shows what is left to earn."] },
    { L["Reputation"], L["Each battleground has its own faction. HonorLog reads your reputation with it from the game and shows the standing, such as Honored, and how much is left to the next one."] },
    { L["Estimates"], L["Numbers marked \"about\", such as \"about 10 games\", and ready dates are estimates. They use the average of your saved games, so they get better as you play."] },
    { L["What is saved"], L["HonorLog saves your games, kills, goals and settings on this computer, in the game's own saved data. Some of it belongs to each character and some to your account."] },
    { L["What is shared"], L["Nothing leaves your computer. HonorLog sends your data to no one."] },
}

local function build()
    local card = Kit:Card(CARD_NAME, WIDTH)
    card:SetTitle(L["How it works"])
    local body, inner = card.honorLogBody, WIDTH - 2 - 2 * PAD
    local y, parts = PAD, {}
    for i, topic in ipairs(TOPICS) do
        local head = Kit:Text(body, "label")
        head:SetPoint("TOPLEFT", body, "TOPLEFT", PAD, -y)
        head:SetText(topic[1])
        local text = Kit:Text(body, "value")
        text:SetWidth(inner)
        text:SetWordWrap(true)
        text:SetJustifyV("TOP")
        text:SetPoint("TOPLEFT", body, "TOPLEFT", PAD, -(y + HEAD))
        text:SetText(topic[2])
        local height = num(text:GetStringHeight())
        if not height or height <= 0 then
            height = math.ceil(Kit:Chars(topic[2]) * Kit.CHAR_W[12] / inner) * LINE
        end
        parts[i] = { head = head, text = text }
        y = y + HEAD + height + GAP
    end
    card:SetBodyHeight(y - GAP + PAD)
    card.honorLogParts = parts
    return card
end

function Help:IsShown() return self.card ~= nil and self.card:IsShown() end

function Help:Show()
    if not self.card then
        local ok, made = pcall(build)
        if not ok then
            local handler = geterrorhandler and geterrorhandler()
            if handler then handler(made) end
            return
        end
        self.card = made
    end
    local window = HonorLog.Window and HonorLog.Window.frame
    self.card:ClearAllPoints()
    self.card:SetPoint("CENTER", window or UIParent, "CENTER", 0, 0)
    self.card:Show()
    if type(self.card.Raise) == "function" then self.card:Raise() end
end

function Help:Hide()
    if self.card then self.card:Hide() end
end

function Help:Toggle()
    if self:IsShown() then self:Hide() else self:Show() end
end
