-- Smithy Unlocked (Ascendance OBT)  (REFramework Lua mod for the Monster Hunter Wilds DLC beta)
--
-- Opens the smithy, which the beta switches off, and fixes what stops it from working there: the
-- smith's menu opens after their beta line, weapon tree slots the beta has no weapon for are
-- hidden, the forging cutscene the beta can't load is skipped, and the facility menu no longer
-- covers the forge screen. By default the beta's master rank demo gear and all forging are free,
-- since the beta has no quests to earn materials with; both can be turned off in the menu. A hunter
-- started in the beta gets the full game's story progress, which the smithy waits for, when the smith
-- is first talked to, and every layered armor piece the game has (not paid DLC) is unlocked. See
-- SmithyUnlockedOBT/unlock.lua, forge.lua, progress.lua and layered.lua.
--
-- Settings: REFramework menu -> "Smithy Unlocked (Ascendance OBT)". They are kept in
-- reframework/data/SmithyUnlockedOBT/settings.json. Everything else is in memory only: turning the
-- smithy off, or resetting scripts, puts the beta's own values back. Only that progress becomes part
-- of the hunter's save, once the game saves.

local smithy = require("SmithyUnlockedOBT.unlock")

local NAME = "Smithy Unlocked (Ascendance OBT)"
local draw_err = nil

re.on_draw_ui(function()
    if not imgui.tree_node(NAME) then return end
    local ok, err = pcall(smithy.draw)
    if not ok and draw_err ~= tostring(err) then
        draw_err = tostring(err)
        log.info("[SmithyUnlockedOBT] menu error: " .. draw_err)
    end
    imgui.tree_pop()
end)

-- console access for testing
_G.SmithyUnlockedOBT = smithy
