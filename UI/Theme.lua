-- HonorLog Theme
-- What is left of the 1.x theme: the battleground registry other files read (order, icons, colours as hex) and
-- the rank badge names. The 1.x colour table and layout constants went with the small frame; UI/Tracker.lua
-- is on the Kit's tokens.

local ADDON_NAME, HonorLog = ...

-- Colour of the "limited by" tag in the Rank tab.
HonorLog.RANK_TAG_COLORS = {
    cap = { 1.0, 0.55, 0.20, 1 },
    pace = { 0.35, 0.78, 1.0, 1 },
    season = { 0.95, 0.35, 0.35, 1 },
    reached = { 0.30, 0.90, 0.40, 1 },
    level = { 0.78, 0.63, 1.0, 1 },
    nopoints = { 0.62, 0.65, 0.70, 1 },
}

-- Rank icons: the atlas Blizzard's own rank window uses, then the classic badge file, then a neutral icon.
HonorLog.RANK_ICON_ATLAS = "UI-Character-Info-Honor-Icon-%d"
HonorLog.RANK_ICON_FILE = "Interface\\PvPRankBadges\\PvPRank%02d"
HonorLog.RANK_ICON_FALLBACK = "Interface\\Icons\\Spell_Holy_ChampionsBond"

--------------------------------------------------------------------------------
-- BG-SPECIFIC COLORS
--------------------------------------------------------------------------------

-- Primary BG colors (for cards, icons, highlights). The single source: BG_COLOR_HEX is derived from it.
local function hexColor(hex)
    return { tonumber(hex:sub(1, 2), 16) / 255, tonumber(hex:sub(3, 4), 16) / 255, tonumber(hex:sub(5, 6), 16) / 255, 1 }
end
HonorLog.BG_COLORS = {
    AV = { 0.45, 0.75, 1.0, 1 },   -- Ice blue
    AB = hexColor("e65959"),       -- Red
    WSG = hexColor("59d973"),      -- Green
    DI = hexColor("59d9a6"),       -- Island teal
}

-- Hex codes for inline text coloring, derived from BG_COLORS
HonorLog.BG_COLOR_HEX = {}
for bgType, c in pairs(HonorLog.BG_COLORS) do
    HonorLog.BG_COLOR_HEX[bgType] = string.format("%02x%02x%02x", math.floor(c[1] * 255 + 0.5),
        math.floor(c[2] * 255 + 0.5), math.floor(c[3] * 255 + 0.5))
end

-- Mark of Honor icons, one per battleground mark item
HonorLog.BG_ICONS = {
    AV = "Interface\\Icons\\INV_Jewelry_Necklace_21",   -- Alterac Valley Mark
    AB = "Interface\\Icons\\INV_Jewelry_Amulet_07",     -- Arathi Basin Mark
    WSG = "Interface\\Icons\\INV_Misc_Rune_07",         -- Warsong Gulch Mark
    DI = 237427,                                        -- Darkspear Islands Mark (item 274895): its own icon file id from the 1.60.1 client data
}

--------------------------------------------------------------------------------
-- BATTLEGROUND ORDER
--------------------------------------------------------------------------------
-- Active BGs for UI display.
HonorLog.BG_ORDER = { "AV", "WSG", "AB", "DI" }

