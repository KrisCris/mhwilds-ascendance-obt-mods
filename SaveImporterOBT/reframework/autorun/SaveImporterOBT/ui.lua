-- Save Importer (Ascendance OBT): the window's look and small layout helpers.
-- Loaded with require("SaveImporterOBT.ui"); see SaveImporterOBT.lua.

local U = { card_h = {}, wrap = {}, wrap_n = 0 }

-- REFramework applies its font and font size only inside its own menu. Our window is drawn
-- outside it, so it pushes REFramework's default font (load_font without a file gives that
-- font) at REFramework's current font size.
do
    local ok, f = pcall(imgui.load_font, nil, imgui.get_default_font_size())
    U.font = ok and f or nil
end

-- colours, 0xAABBGGRR
local C = {
    text = 0xFFF2EEEC, muted = 0xFFB4AAA4,
    accent = 0xFFC2782E, accent_hi = 0xFFD98E40, accent_lo = 0xFFA86424,
    go = 0xFF3C8A3A, go_hi = 0xFF4AA348, go_lo = 0xFF2F702E,
    danger = 0xFF3434A8, danger_hi = 0xFF4444C4, danger_lo = 0xFF2A2A8A,
    ok = 0xFF7ED67A, warn = 0xFF4FC4F2, err = 0xFF6E6EF2,
    card = 0xFF2E2925, card_border = 0xFF4A423C,
    step_now = 0xFFC2782E, step_done = 0xFF3F6B37, step_next = 0xFF3A3632,
    ok_bg = 0xFF2C4A2A, warn_bg = 0xFF1E3E52, err_bg = 0xFF2A2A5A,
}
U.C = C
U.TONE = {
    ok = { bg = C.ok_bg, fg = C.ok, title = "Done" },
    warn = { bg = C.warn_bg, fg = C.warn, title = "Please note" },
    error = { bg = C.err_bg, fg = C.err, title = "Something went wrong" },
}

-- window-wide look (ImGuiCol indices)
local WINDOW_COLORS = {
    { 0, C.text }, { 2, 0xF51C1816 }, { 10, 0xFF28221E }, { 11, 0xFF342C26 },
    { 7, 0xFF3F3732 }, { 8, 0xFF4E443E }, { 9, 0xFF5A4E46 }, { 18, 0xFFFFBE78 },
    { 21, 0xFF4A403A }, { 22, 0xFF5C5048 }, { 23, 0xFF6A5C54 },
    { 24, 0xFF3A322D }, { 25, 0xFF4A403A }, { 26, 0xFF5A4E46 },
    { 45, 0xFF342D28 }, { 47, 0xFF3A342F }, { 48, 0x00000000 }, { 49, 0x08FFFFFF },
}

local function em() return imgui.get_default_font_size() end
U.em = em

-- text split into lines no wider than width (pixels); a long folder path breaks after a separator
local function wrap_lines(text, width)
    local key = text .. "\0" .. math.floor(width)
    local hit = U.wrap[key]
    if hit then return hit end
    local function fits(s) return imgui.calc_text_size(s).x <= width end
    local lines, line = {}, ""
    for word in text:gmatch("%S+") do
        local try = line == "" and word or (line .. " " .. word)
        if fits(try) then
            line = try
        else
            if line ~= "" then lines[#lines + 1] = line end
            line = word
            while not fits(line) do
                local cut = nil
                for i = #line - 1, 1, -1 do
                    local ch = line:sub(i, i)
                    if (ch == "\\" or ch == "/") and fits(line:sub(1, i)) then cut = i break end
                end
                if not cut then break end
                lines[#lines + 1] = line:sub(1, cut)
                line = line:sub(cut + 1)
            end
        end
    end
    if line ~= "" then lines[#lines + 1] = line end
    if U.wrap_n > 300 then U.wrap, U.wrap_n = {}, 0 end
    U.wrap[key], U.wrap_n = lines, U.wrap_n + 1
    return lines
end

-- a wrapped paragraph that fits the current window or card
function U.para(text, color)
    local w = imgui.get_window_size().x - imgui.get_cursor_pos().x - em() * 1.2
    for _, line in ipairs(wrap_lines(text, math.max(w, em() * 8))) do
        if color then imgui.text_colored(line, color) else imgui.text(line) end
    end
end

function U.heading(text, color, scale)
    local ok = pcall(imgui.push_font_size, em() * (scale or 1.2))
    imgui.text_colored(text, color or C.text)
    if ok then imgui.pop_font_size() end
end

-- text at the right edge of the current line
function U.right_tag(text, color)
    imgui.same_line()
    local p = imgui.get_cursor_pos()
    local x = imgui.get_window_size().x - imgui.calc_text_size(text).x - em() * 1.0
    if x > p.x then imgui.set_cursor_pos(Vector2f.new(x, p.y)) end
    imgui.text_colored(text, color)
end

-- a button; primary ones are filled with the accent colour, primary = "go" fills it green
-- (the choice the mod recommends) and primary = "danger" red (a choice that can lose data).
-- Returns true when pressed and enabled.
local FILLS = {
    accent = { C.accent, C.accent_hi, C.accent_lo },
    go = { C.go, C.go_hi, C.go_lo },
    danger = { C.danger, C.danger_hi, C.danger_lo },
}
function U.button(label, enabled, primary)
    if not enabled then imgui.begin_disabled(true) end
    if primary then
        local fill = FILLS[primary] or FILLS.accent
        imgui.push_style_color(21, fill[1])
        imgui.push_style_color(22, fill[2])
        imgui.push_style_color(23, fill[3])
    end
    imgui.push_style_var(11, Vector2f.new(em() * 0.9, em() * 0.4)) -- FramePadding
    local pressed = imgui.button(label)
    imgui.pop_style_var(1)
    if primary then imgui.pop_style_color(3) end
    if not enabled then imgui.end_disabled() end
    return pressed and enabled
end

-- a card: a rounded, filled box as wide as the window. Its height is what its content needed
-- on the previous frame.
function U.card_begin(id, bg, border)
    local e = em()
    imgui.push_style_color(3, bg or C.card)                    -- ChildBg
    imgui.push_style_color(5, border or C.card_border)         -- Border
    imgui.push_style_var(7, e * 0.5)                           -- ChildRounding
    imgui.push_style_var(2, Vector2f.new(e * 0.9, e * 0.7))    -- WindowPadding
    imgui.begin_child_window("##card_" .. id, Vector2f.new(0, U.card_h[id] or e * 3), true, 8 + 16) -- no scrolling
    imgui.pop_style_var(2)
    imgui.pop_style_color(2)
end

function U.card_end(id)
    U.card_h[id] = imgui.get_cursor_pos().y + em() * 0.45
    imgui.end_child_window()
end

-- draws a whole window in the mod's look. draw() fills it; returns false once the user closed it.
function U.window(title, size_em, draw)
    local e = em()
    local ds = imgui.get_display_size()
    local font_pushed = true
    if U.font then
        imgui.push_font(U.font, e)
    else
        font_pushed = pcall(imgui.push_font_size, e)
    end
    imgui.set_next_window_pos(Vector2f.new(ds.x * 0.5, ds.y * 0.5), 4, Vector2f.new(0.5, 0.5)) -- FirstUseEver, centred
    imgui.set_next_window_size(Vector2f.new(math.min(e * size_em.x, ds.x * 0.9), math.min(e * size_em.y, ds.y * 0.85)), 4)
    for _, c in ipairs(WINDOW_COLORS) do imgui.push_style_color(c[1], c[2]) end
    imgui.push_style_var(3, e * 0.5)                         -- WindowRounding
    imgui.push_style_var(2, Vector2f.new(e * 1.0, e * 0.8))  -- WindowPadding
    imgui.push_style_var(12, e * 0.3)                        -- FrameRounding
    imgui.push_style_var(14, Vector2f.new(e * 0.5, e * 0.4)) -- ItemSpacing
    local still_open = imgui.begin_window(title, true, 32)   -- NoCollapse
    local ok, err = pcall(draw)
    imgui.end_window()
    imgui.pop_style_var(4)
    imgui.pop_style_color(#WINDOW_COLORS)
    if font_pushed then imgui.pop_font() end
    return still_open ~= false, (not ok) and tostring(err) or nil
end

-- a row of page buttons; the current page is filled with the accent colour. Returns the page picked.
function U.pages(list, current)
    local picked = current
    for i, p in ipairs(list) do
        if i > 1 then imgui.same_line() end
        if U.button(p.label .. "##page_" .. p.id, true, p.id == current) then picked = p.id end
    end
    return picked
end

return U
