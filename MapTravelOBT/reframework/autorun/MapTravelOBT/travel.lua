-- MapTravelOBT/travel.lua: Map Travel (Ascendance OBT), a REFramework Lua mod for the Monster
-- Hunter Wilds DLC beta. Loaded by MapTravelOBT.lua, which shows its setting.
--
-- In the full game the world map opens outside a quest, in the Grand Hub too, and picking a region
-- on it travels there. The beta seals that: MapUtil.isCanOpenWorldMap asks the menu rules about
-- pattern MASK_033, and the beta's own situation (_Situation_ExpOBT) disables that row.
-- MapTravelOBT.lua makes the beta situation leave that row alone (MASK_PATTERN and MASK_FIXED below).
--
-- Which regions the map offers. Most of the base game's regions don't work in the beta: their
-- scenes are missing, or (Windward Plains) the region loads but crashes soon after. While travel is
-- on, the map offers only the regions in OFFER: Oilwell Basin, the beta's new region, the Grand Hub
-- and the Training Area. The map's list (GUI060009.initStageItems) shows a region when
-- MissionManager.getFirstAllOpenMission says the story has opened it, and lets you pick it when
-- MapUtil.isCanJumpStage says you can go there. While the list is being built, the first answer is
-- "no" for every other region, so they are hidden; isCanJumpStage answers "no" for them everywhere.
-- An imported base-game story has never opened the beta's new region, so for it (force below)
-- both answers are "yes", as long as its scene is loaded. The hooks change nothing while travel is
-- off, and resetting scripts removes them.

local T = { on = false, ready = false, status = nil, guarded = 0 }

T.MASK_PATTERN = 37     -- app.GUIMaskContentsDef.MASK_PATTERN.MASK_033: the world map
T.MASK_FIXED = 38       -- its MASK_PATTERN_Fixed id, as the menu row stores it

-- the regions the map offers (app.FieldDef.STAGE names)
local OFFER = {
    { name = "ST103", label = "Oilwell Basin" },
    { name = "ST106", label = "the beta's new region", force = true },
    { name = "ST502", label = "Grand Hub" },
    { name = "ST503", label = "Training Area" },
}

local MapUtil = sdk.find_type_definition("app.GUIUtilApp.MapUtil")
local m_jump = MapUtil:get_method("isCanJumpStage(app.FieldDef.STAGE)")
local m_open = sdk.find_type_definition("app.MissionManager"):get_method("getFirstAllOpenMission(app.FieldDef.STAGE)")
local m_list = sdk.find_type_definition("app.GUI060009"):get_method("initStageItems")
local SceneManager = sdk.find_type_definition("via.SceneManager")

-- app.FieldDef.STAGE name -> value
local STAGE = {}
for _, f in ipairs(sdk.find_type_definition("app.FieldDef.STAGE"):get_fields()) do
    if f:is_static() then
        local ok, v = pcall(f.get_data, f, nil)
        if ok and type(v) == "number" then STAGE[f:get_name()] = v end
    end
end

local offered = {}      -- STAGE value -> OFFER entry
for _, o in ipairs(OFFER) do
    if STAGE[o.name] then offered[STAGE[o.name]] = o end
end
local forced = {}       -- STAGE value -> true: a force region whose scene is loaded

local function current_scene()
    local sm = sdk.get_native_singleton("via.SceneManager")
    return sm and sdk.call_native_func(sm, SceneManager, "get_CurrentScene()")
end

local NO, YES = sdk.to_ptr(0), sdk.to_ptr(1)

-- isCanJumpStage(STAGE) is static, so args[2] is the stage
local asked_jump = nil
pcall(sdk.hook, m_jump,
    function(args)
        asked_jump = T.on and (sdk.to_int64(args[2]) & 0xFFFFFFFF) or nil
    end,
    function(retval)
        local s = asked_jump
        asked_jump = nil
        if not s then return retval end
        if not offered[s] then return NO end
        if forced[s] then return YES end
        return retval
    end)

-- the map's list is being built (set and cleared around initStageItems on the same thread)
local listing = false
pcall(sdk.hook, m_list,
    function(args) listing = T.on end,
    function(retval) listing = false return retval end)

-- getFirstAllOpenMission(STAGE) is an instance method: args[2] is the MissionManager, args[3] the stage
local asked_open = nil
pcall(sdk.hook, m_open,
    function(args)
        asked_open = (listing and T.on) and (sdk.to_int64(args[3]) & 0xFFFFFFFF) or nil
    end,
    function(retval)
        local s = asked_open
        asked_open = nil
        if not s then return retval end
        if not offered[s] then return NO end
        if forced[s] then return YES end
        return retval
    end)

-- Reward guard. Hovering a region on the map builds its summary, which lists the region's special
-- offers (cExFieldDirector.getSpOfferInfoList). Making an offer calls
-- ExQuestRewardSetting.getRewardTypeFromItemID, which reads the monster's reward candidates
-- (ExQuestRewardUtil.getRewardCandidate) without checking for null. The beta has those lists for
-- only a few monsters, so for the base game's monsters the list is null and the game crashes.
-- While travel is on, a null list comes back as an empty one: the monster has no candidates, which
-- the game's own code handles. The empty list is shared and never handed out with anything in it.
local m_cand = sdk.find_type_definition("app.ExQuestRewardUtil"):get_method("getRewardCandidate(app.EnemyDef.ID, System.Int32)")
local empty_cand = nil

local function make_empty_list()
    if empty_cand and sdk.is_managed_object(empty_cand) then return end
    local l = sdk.create_instance("System.Collections.Generic.List`1<app.RewardLotsData>")
    if not l then return end
    l:call(".ctor()")
    empty_cand = l:add_ref()
end

pcall(sdk.hook, m_cand, nil, function(retval)
    if T.on and empty_cand and sdk.to_int64(retval) == 0 then
        if empty_cand:call("get_Count") > 0 then empty_cand:call("Clear") end
        T.guarded = (T.guarded or 0) + 1
        return sdk.to_ptr(empty_cand:get_address())
    end
    return retval
end)

-- Decides which force regions can be offered; returns a log message once decided. Right after
-- scripts load the scene may not hold the field folders yet, so nothing is decided until the folder
-- of the stage the player is on can be found.
local function get_ready()
    local scene = current_scene()
    if not scene then return nil end
    local mf = sdk.get_managed_singleton("app.MasterFieldManager")
    local here = mf and mf:call("get_CurrentStage")
    local here_name = nil
    for n, v in pairs(STAGE) do if v == here then here_name = n end end
    if not here_name or not scene:call("findFolder(System.String)", here_name:lower()) then return nil end
    local labels, left_out = {}, {}
    forced = {}
    for _, o in ipairs(OFFER) do
        local v = STAGE[o.name]
        if v and o.force then
            if scene:call("findFolder(System.String)", o.name:lower()) then forced[v] = true else v = nil end
        end
        if v then labels[#labels + 1] = o.label else left_out[#left_out + 1] = o.label end
    end
    T.ready = true
    T.status = "The map offers " .. table.concat(labels, ", ") .. "."
    if #left_out > 0 then T.status = T.status .. " Not offered (no scene in the beta): " .. table.concat(left_out, ", ") .. "." end
    return "map travel: " .. T.status
end

-- World map cursor. Each region on the world map is its own grid, and the links between those
-- grids are authored for the full map: up and down from the top row (the beta's new region, the
-- Grand Hub) lead to regions the map no longer offers, so the cursor never reaches the bottom row
-- (Oilwell Basin, the Training Area), and back. Left and right still work within a row. While the
-- world map has the controls, an up or down press that the map doesn't act on moves the cursor to
-- the nearest region it offers in that direction, through the map's own selection
-- (cGUIInputCtrl.requestSelectIndex), so the region's summary updates as usual.
local MAP_GUI = sdk.find_type_definition("app.GUIID.ID"):get_field("UI060009"):get_data(nil)
local KEYS = { [-1] = { 0x57, 0x26 }, [1] = { 0x53, 0x28 } }   -- W, Up arrow / S, Down arrow
local PAD = { [-1] = 0x100001, [1] = 0x400002 }                 -- via.hid.GamePadButton LUp|EmuLup, LDown|EmuLdown
local NAV_WAIT = 3              -- frames the map gets to move the cursor itself
local NAV_MIN_DY = 40           -- screen pixels: how far a region must be up or down to count
local nav = { held = 0, dir = 0, from = nil, frames = 0 }
local gamepad = sdk.get_native_singleton("via.hid.GamePad")
local gamepad_td = sdk.find_type_definition("via.hid.GamePad")

local function pressed_dir()
    local pad = 0
    local ok, dev = pcall(sdk.call_native_func, gamepad, gamepad_td, "getMergedDevice", 0)
    if ok and dev then
        local ok2, b = pcall(dev.call, dev, "get_Button")
        if ok2 and b then pad = b end
    end
    for dir, keys in pairs(KEYS) do
        if (pad & PAD[dir]) ~= 0 then return dir end
        for _, vk in ipairs(keys) do
            if reframework:is_key_down(vk) then return dir end
        end
    end
    return 0
end

local function item_pos(parts, i)
    local part = parts:get_element(i)
    local item = part and part:get_field("<Item>k__BackingField")
    if not item or not item:call("get_CanSelect") then return nil end
    local p = item:call("get_GlobalPosition")
    return p and { x = p.x, y = p.y } or nil
end

-- the selectable region nearest to slot `from` in direction dir (-1 up, 1 down), or nil
local function nearest(parts, from, dir)
    local cur = item_pos(parts, from)
    if not cur then return nil end
    local best, best_score = nil, nil
    for i = 0, parts:get_size() - 1 do
        local p = i ~= from and item_pos(parts, i)
        if p then
            local dy = (p.y - cur.y) * dir
            if dy > NAV_MIN_DY then
                local score = dy + math.abs(p.x - cur.x)
                if not best_score or score < best_score then best, best_score = i, score end
            end
        end
    end
    return best
end

local function watch_map_cursor()
    if not T.on then nav.held, nav.dir = 0, 0 return end
    local dir = pressed_dir()
    local new_press = dir ~= 0 and dir ~= nav.held
    nav.held = dir
    local gm = sdk.get_managed_singleton("app.GUIManager")
    local gui = gm and gm:call("getGUI(app.GUIID.ID)", MAP_GUI)
    if not gui or not gui:call("get_IsOpenVisibleState") then nav.dir = 0 return end
    local ctrl = gui:get_field("_FluentInputCtrl")
    if not ctrl or not ctrl:get_field("<InputTarget>k__BackingField") or not ctrl:get_field("_EnableCtrl") or ctrl:call("isDisableSelect") then
        nav.dir = 0
        return
    end
    if new_press then nav.dir, nav.from, nav.frames = dir, ctrl:call("getSelectedIndex"), 0 return end
    if nav.dir == 0 then return end
    nav.frames = nav.frames + 1
    if ctrl:call("getSelectedIndex") ~= nav.from then nav.dir = 0 return end
    if nav.frames < NAV_WAIT then return end
    local parts = gui:get_field("_StagePartsList")
    local to = parts and nav.from and nav.from >= 0 and nearest(parts, nav.from, nav.dir)
    nav.dir = 0
    if to then ctrl:call("requestSelectIndex(System.Int32, System.Int32)", to, 0) end
end

re.on_frame(function()
    local ok, err = pcall(watch_map_cursor)
    if not ok then
        nav.held, nav.dir = 0, 0
        if T.nav_err ~= tostring(err) then T.nav_err = tostring(err) log.info("[MapTravelOBT] map cursor error: " .. T.nav_err) end
    end
end)

-- turns travel on or off; returns a log message when something changed
function T.sync(on)
    if not on then
        T.on = false
        return nil
    end
    make_empty_list()
    if not empty_cand then return nil end   -- no guard, no travel
    local msg = nil
    if not T.ready then msg = get_ready() end
    T.on = T.ready
    return msg
end

function T.restore_all()
    T.on, T.ready, T.status = false, false, nil
    forced = {}
end

return T
