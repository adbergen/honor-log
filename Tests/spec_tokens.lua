-- Design tokens (design.md 3.1, section 8): the surface and character-width constants exist, no screen paints with a
-- numeric colour literal, and the title bar's right text has a space after "in".
-- Called from run.lua as spec(ROOT, check, Window, Kit) once the addon is loaded.
return function(ROOT, check, Window, Kit)
    local function same(a, b)
        if #a ~= #b then return false end
        for i = 1, #a do if math.abs(a[i] - b[i]) > 1e-9 then return false end end
        return true
    end
    local S = Kit.SURFACES
    check(type(S) == "table", "Kit.SURFACES exists")
    check(same(S.ground, { 0.06, 0.055, 0.05 }), "SURFACES.ground")
    check(same(S.groundRaised, { 0.07, 0.065, 0.06 }), "SURFACES.groundRaised")
    check(same(S.stripe, { 1, 1, 1, 0.04 }), "SURFACES.stripe")
    check(same(S.hover, { 1, 1, 1, 0.06 }), "SURFACES.hover")
    check(same(S.selected, { 0.5, 0.08, 0.06, 0.5 }), "SURFACES.selected")
    check(same(S.accent, { 0.85, 0.66, 0.23 }), "SURFACES.accent")
    local W = Kit.CHAR_W
    check(W[12] == 6.3 and W[10] == 5.2 and W[16] == 8.4 and W[22] == 12, "Kit.CHAR_W values")

    local files = { "UI/RankPane.lua", "UI/GearVendors.lua" }
    local p = io.popen('ls "' .. ROOT .. '/UI/Screens/"*.lua')
    for path in p:lines() do files[#files + 1] = path:sub(#ROOT + 2) end
    p:close()
    check(#files >= 10, "screen files found for the literal scan")
    for _, rel in ipairs(files) do
        local f = assert(io.open(ROOT .. "/" .. rel, "r"))
        local n, offenders = 0, {}
        for line in f:lines() do
            n = n + 1
            local code = line:gsub("%-%-.*$", "")
            for _, call in ipairs({ "SetColorTexture", "SetTextColor" }) do
                if code:find(call .. "%(%s*%-?[%d%.]") then offenders[#offenders + 1] = n .. " " .. call end
            end
        end
        f:close()
        check(#offenders == 0, rel .. " has numeric colour literals at lines " .. table.concat(offenders, ", "))
    end

    local right = Window.rightText and Window.rightText:GetText() or ""
    check(right:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):find("resets in %d") ~= nil, "title bar right text has a space after 'in': " .. right)
end
