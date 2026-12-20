-- Map Travel (Ascendance OBT)  (REFramework Lua mod for the Monster Hunter Wilds DLC beta)
--
-- Lets the world map open outside a quest, the Grand Hub included, and travel from it, as in the
-- full game. The map offers only the regions that work in the beta: Oilwell Basin, the beta's new
-- region, the Grand Hub and the Training Area. See MapTravelOBT/travel.lua. The regions themselves are
-- empty outside a quest; MapTravelOBT/field.lua gives them the monsters of the beta's quests, and
-- MapTravelOBT/quests.lua lets those quests be started from the map.
--
-- Settings: REFramework menu -> "Map Travel (Ascendance OBT)". They are kept in
-- reframework/data/MapTravelOBT/settings.json. Everything is in memory only: turning travel off,
-- or resetting scripts, puts the beta's own values back.

local U = require("MapTravelOBT.ui")
local travel = require("MapTravelOBT.travel")
local C, para, em = U.C, U.para, U.em

local NAME = "Map Travel (Ascendance OBT)"
local M = { on = true, monsters = true, log = {}, err = nil }

local function L(fmt, ...)
    local ok, s = pcall(string.format, fmt, ...)
    s = os.date("[%H:%M:%S] ") .. (ok and s or tostring(fmt))
    M.log[#M.log + 1] = s
    if #M.log > 40 then table.remove(M.log, 1) end
    log.info("[MapTravelOBT] " .. s)
end

local function set_err(what, err)
    if M.err ~= tostring(err) then
        M.err = tostring(err)
        L("%s: %s", what, M.err)
    end
end

-- the map still works if this part doesn't load
local field = { on = false }
do
    local ok, r = pcall(require, "MapTravelOBT.field")
    if ok then field = r else set_err("monsters", r) end
    field.log = L
    if field.err then L("%s", field.err) end
end

---------------------------------------------------------------------------------------------
-- Settings (reframework/data/MapTravelOBT/settings.json)

local CONFIG = "MapTravelOBT/settings.json"

local function load_config()
    local f = io.open(CONFIG, "r")
    if not f then return end
    f:close()
    local ok, cfg = pcall(json.load_file, CONFIG)
    if not ok or type(cfg) ~= "table" then return end
    if type(cfg.enabled) == "boolean" then M.on = cfg.enabled end
    if type(cfg.monsters) == "boolean" then M.monsters = cfg.monsters end
end

local function save_config()
    pcall(json.dump_file, CONFIG, { enabled = M.on, monsters = M.monsters })
end

load_config()
field.on = M.on and M.monsters

---------------------------------------------------------------------------------------------
-- The world map's menu row
--
-- MapUtil.isCanOpenWorldMap asks the menu rules (app.cGUIMaskContentsManager) about pattern
-- MASK_033. The game finds the pattern's row through _DataIndexTbl[pattern] and fails if any active
-- situation's seal on that row isn't "enabled"; the beta's own situation (_Situation_ExpOBT)
-- disables it. While travel is on, that seal is swapped for the row's own "enabled" seal (the one
-- the full game's situations use), so the row follows the full game's rules; the original seal is
-- put back when travel is turned off or scripts reset. A row's _Contents holds the pattern's Fixed
-- id, so the row is only used when that id matches.

local SIT_FIELD = "_Situation_ExpOBT"
local ENABLE = 0        -- app.GUIMaskContentsDef.SEAL_TYPE.ENABLE
local opened = nil      -- { row, orig } while this mod changed the row
local warned = false

local function mask_module()
    local gm = sdk.get_managed_singleton("app.GUIManager")
    return gm and gm:get_field("<ContentsMaskModule>k__BackingField")
end

local function int_of(e)
    if type(e) == "number" then return e end
    for _, n in ipairs({ "mValue", "m_value", "value__" }) do
        local ok, v = pcall(e.get_field, e, n)
        if ok and type(v) == "number" then return v end
    end
    return nil
end

local function map_row(mm)
    local tbl, data = mm:get_field("_DataIndexTbl"), mm:get_field("_ContentsMaskData")
    local mp = travel.MASK_PATTERN
    if not tbl or not data or mp >= tbl:get_size() then return nil end
    local idx = int_of(tbl:get_element(mp))
    if not idx or idx < 0 or idx >= data:call("getDataNum") then return nil end
    local row = data:call("getDataByIndex", idx)
    local c = row and row:get_field("_Contents")
    if not c or c:get_field("_Value") ~= travel.MASK_FIXED then return nil end
    return row
end

local function enable_seal_of(mm, row)
    for _, n in ipairs({ "_Situation_Neutral", "_Situation_Online", "_Situation_SoloOnline", "_Situation_Lobby" }) do
        local s = row:get_field(n)
        if s and mm:call("getSealType", s) == ENABLE then return s end
    end
    return nil
end

local function open_row(mm)
    if opened and sdk.is_managed_object(opened.row) then return end
    opened = nil
    local row = map_row(mm)
    if not row then
        if not warned then warned = true L("the world map's menu row wasn't found; left as is") end
        return
    end
    local cur = row:get_field(SIT_FIELD)
    if not cur or mm:call("getSealType", cur) == ENABLE then return end
    local en = enable_seal_of(mm, row)
    if not en then
        if not warned then warned = true L("no plain 'enabled' rule to copy for the world map's menu row; left as is") end
        return
    end
    opened = { row = row, orig = cur }
    row:set_field(SIT_FIELD, en)
end

local function restore_row()
    if opened and sdk.is_managed_object(opened.row) then opened.row:set_field(SIT_FIELD, opened.orig) end
    opened = nil
end

---------------------------------------------------------------------------------------------

-- makes the menu row and the map's hooks match the setting; returns false while the game isn't ready
local function sync()
    local mm = mask_module()
    if not mm then return false end
    if M.on then open_row(mm) else restore_row() end
    local ok, msg = pcall(travel.sync, M.on)
    if not ok then
        set_err("map travel error", msg)
    elseif msg then
        L("%s", msg)
    end
    return true
end

-- puts every change back (turning travel off, or scripts being reset: a new copy of this file
-- would otherwise take the changed values for the originals)
local function restore_all()
    field.on = false
    restore_row()
    pcall(travel.restore_all)
end

re.on_script_reset(function() pcall(restore_all) end)

local dirty, next_check = true, 0
re.on_frame(function()
    if not dirty and os.clock() < next_check then return end
    local ok, r = pcall(sync)
    if not ok then
        set_err("map travel error", r)
        next_check = os.clock() + 5
        return
    end
    dirty = not r
    -- re-check now and then: the game can reload its data (title screen, loading a hunter)
    next_check = os.clock() + 3
end)

---------------------------------------------------------------------------------------------
-- Settings in the REFramework menu

local function set_on(on)
    if M.on == on then return end
    M.on = on
    field.on = M.on and M.monsters
    dirty = true
    save_config()
    L("map travel: %s", on and "on" or "off")
end

local function set_monsters(on)
    if M.monsters == on then return end
    M.monsters = on
    field.on = M.on and M.monsters
    save_config()
    L("monsters in the regions: %s", on and "on" or "off")
end

local function draw()
    local changed, v = imgui.checkbox("Travel from the world map outside a quest##maptravel_on", M.on)
    if changed then set_on(v) end
    imgui.indent(em() * 1.8)
    para("Open the world map anywhere, the Grand Hub included, and pick a region and camp to travel there, as in the full game. Only the regions that work in the beta are on the map: Oilwell Basin, the beta's new region, the Grand Hub and the Training Area. The other regions are missing from the beta or crash it.", C.muted)
    if M.on and travel.status then para(travel.status, C.muted) end
    if M.on then
        imgui.spacing()
        changed, v = imgui.checkbox("Large monsters in the regions##maptravel_monsters", M.monsters)
        if changed then set_monsters(v) end
        para("The regions are empty outside a quest. This adds the monsters of the beta's two quests: the Araketa pack in the beta's new region, and Teostra, which comes and goes, in Oilwell Basin. After a hunt the pack comes back in about half an hour, as long as you are alone in the region. To start the beta's quest for Teostra or the pack's leader, attack it until the quest begins, or pick it on the map or in the region's overview. A change shows the next time you arrive in a region.", C.muted)
    end
    imgui.unindent(em() * 1.8)
    if M.err then para("Error: " .. M.err, C.err) end
    if field.err then para("Error: " .. field.err, C.err) end
    imgui.spacing()
    if imgui.tree_node("Log##MapTravelOBTLog") then
        for _, line in ipairs(M.log) do para(line, C.muted) end
        imgui.tree_pop()
    end
end

local draw_err = nil
re.on_draw_ui(function()
    if not imgui.tree_node(NAME) then return end
    local ok, err = pcall(draw)
    if not ok and draw_err ~= tostring(err) then
        draw_err = tostring(err)
        log.info("[MapTravelOBT] menu error: " .. draw_err)
    end
    imgui.tree_pop()
end)

-- console access for testing
_G.MapTravelOBT = { state = M, travel = travel, field = field }
