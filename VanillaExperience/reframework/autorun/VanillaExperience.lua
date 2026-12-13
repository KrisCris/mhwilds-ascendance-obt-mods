-- Vanilla Experience  (REFramework Lua mod for the Monster Hunter Wilds DLC beta "Ascendance")
--
-- Gives the beta back what the full game has:
--   * Unlocks (VanillaExperience/unlocks.lua): turns back on hub facilities and other parts the
--     beta switches off on purpose. Memory only; turning an unlock off puts the beta's values back.
--   * Import a save (VanillaExperience/import.lua): copies a hunter from your full-game save into
--     the beta, keeping the beta's online IDs. Uses the BetaSaveImportHelper plugin
--     (reframework/plugins) for the folder picker, the copy and the backup.
--
-- Open it from the REFramework menu: "Vanilla Experience" -> "Open the window".
-- Settings are kept in reframework/data/VanillaExperience/.

local U = require("VanillaExperience.ui")
local PAGES = {
    { id = "unlocks", mod = require("VanillaExperience.unlocks") },
    { id = "import", mod = require("VanillaExperience.import") },
}
for _, p in ipairs(PAGES) do p.label = p.mod.title end

local view = { open = false, page = "unlocks", err = nil }

local function page_mod(id)
    for _, p in ipairs(PAGES) do if p.id == id then return p.mod end end
    return PAGES[1].mod
end

local function working()
    for _, p in ipairs(PAGES) do
        if p.mod.working and p.mod.working() then return p end
    end
    return nil
end

re.on_frame(function()
    if not view.open then return end
    -- with the REFramework menu closed, the window stays up only while a page is working
    local busy = working()
    if not (reframework:is_drawing_ui() or busy) then return end
    if busy then view.page = busy.id end
    local still_open, err = U.window("Vanilla Experience##VanillaExperienceWindow", { x = 40, y = 38 }, function()
        view.page = U.pages(PAGES, view.page)
        imgui.separator()
        imgui.spacing()
        page_mod(view.page).draw()
    end)
    if err and view.err ~= err then
        view.err = err
        log.info("[VanillaExperience] window error: " .. err)
    end
    if not still_open then view.open = false end
end)

re.on_draw_ui(function()
    if not imgui.tree_node("Vanilla Experience") then return end
    imgui.text("Gives the beta back what the full game has.")
    if imgui.button(view.open and "Close the window" or "Open the window") then view.open = not view.open end
    for _, p in ipairs(PAGES) do
        if p.mod.summary then
            local text, color = p.mod.summary()
            imgui.text_colored(p.label .. ": " .. text, color or U.C.muted)
        end
    end
    imgui.tree_pop()
end)

-- console access for testing
_G.VanillaExperience = { view = view, ui = U }
for _, p in ipairs(PAGES) do _G.VanillaExperience[p.id] = p.mod end
