-- Save Importer (Ascendance OBT)  (REFramework Lua mod for the Monster Hunter Wilds DLC beta)
--
-- Copies your hunters from your full-game save into the beta, keeping the beta's online IDs, and
-- repairs base-game data the beta can't use after every save load (the content guard). The work
-- is in SaveImporterOBT/import.lua; this file draws its window. The folder picker, the copy and
-- the backup use the BetaSaveImportHelper plugin (reframework/plugins) when it is installed.
--
-- Open it from the REFramework menu: "Save Importer (Ascendance OBT)" -> "Open the window".

local U = require("SaveImporterOBT.ui")
local import = require("SaveImporterOBT.import")

local NAME = "Save Importer (Ascendance OBT)"
local view = { open = false, err = nil }

re.on_frame(function()
    if not view.open then return end
    -- with the REFramework menu closed, the window stays up only while the import is working
    local busy = import.working()
    if not (reframework:is_drawing_ui() or busy) then return end
    local still_open, err = U.window(NAME .. "##SaveImporterOBTWindow", { x = 40, y = 38 }, import.draw)
    if err and view.err ~= err then
        view.err = err
        log.info("[SaveImporterOBT] window error: " .. err)
    end
    if not still_open then view.open = false end
end)

re.on_draw_ui(function()
    if not imgui.tree_node(NAME) then return end
    imgui.text("Copies your hunters from your full-game save into the beta.")
    if imgui.button(view.open and "Close the window" or "Open the window") then view.open = not view.open end
    local ok, text, color = pcall(import.summary)
    if ok then imgui.text_colored(text, color or U.C.muted) end
    imgui.tree_pop()
end)

-- console access for testing
_G.SaveImporterOBT = { view = view, ui = U, import = import }
