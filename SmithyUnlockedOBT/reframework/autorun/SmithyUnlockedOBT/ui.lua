-- Smithy Unlocked (Ascendance OBT): wrapped text for its settings in the REFramework menu.
-- Loaded with require("SmithyUnlockedOBT.ui").

local U = { wrap = {}, wrap_n = 0 }

-- colours, 0xAABBGGRR
U.C = { text = 0xFFF2EEEC, muted = 0xFFB4AAA4, ok = 0xFF7ED67A, warn = 0xFF4FC4F2, err = 0xFF6E6EF2 }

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

return U
