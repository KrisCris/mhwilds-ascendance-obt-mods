-- Vanilla Experience: the "Unlocks" page. Turns back on what the beta switches off but the full
-- game has. Loaded by VanillaExperience.lua.
--
-- Hub facilities: every facility has a "disable in the open beta" flag in the game's facility
-- data (app.user_data.FacilityData.cData._DisableAtOBT), and the beta's menu rules add a
-- "beta" situation (cGUIMaskContentsManager SITUATION EXP_OBT_ROM) that seals some of their menus.
-- A facility's NPC only offers its menu when NpcUtil.isEnableFacility passes, and that asks the
-- mask manager about the facility's mask pattern: the game finds the pattern's row through
-- _DataIndexTbl[pattern] and fails if any active situation's seal on that row isn't "enabled".
-- For each facility group turned on, this clears the flag and makes the beta situation leave that
-- facility's row alone (the row then follows the same rules as in the full game: online/offline,
-- during a quest, and so on). Both are changes to data in memory only; turning a group off, or
-- resetting scripts, puts the original values back. Nothing here is written to a save, but what
-- you buy, forge or eat in an unlocked facility is saved by the game as usual.
--
-- Facility talk: the beta loads NPC dialogue from its own trial catalog, which only covers the
-- facilities it keeps open, so the NPCs of the others only have a beta line ("Sorry, we're not
-- ready yet") and no dialogue that opens their menu. See "Facility talk" below.
--
-- Smithy data: with the Smithy on, VanillaExperience/forge.lua hides the weapon tree slots the
-- beta has no weapon for (the forge screen crashes on them); if "free_demo_gear" is on, it makes
-- the beta's master rank demo weapons and armor free to forge, and if "free_forging" is on, every
-- smithy recipe needs no materials and costs nothing. The beta can't load the smith's forging
-- cutscene, so a confirmed craft would wait for it forever; see "Smithing cutscene" below.
--
-- Map travel: with "travel" on, the world map opens outside a quest (in the Grand Hub too) and
-- travels to the regions that work in the beta: Oilwell Basin, the beta's new region, the Grand Hub
-- and the Training Area; see VanillaExperience/travel.lua.

local U = require("VanillaExperience.ui")
local forge = require("VanillaExperience.forge")
local travel = require("VanillaExperience.travel")
local C, para, em = U.C, U.para, U.em

local M = { title = "Unlocks", log = {}, err = nil, free_demo_gear = true, free_forging = false, travel = false }

local function L(fmt, ...)
    local ok, s = pcall(string.format, fmt, ...)
    s = os.date("[%H:%M:%S] ") .. (ok and s or tostring(fmt))
    M.log[#M.log + 1] = s
    if #M.log > 40 then table.remove(M.log, 1) end
    log.info("[VanillaExperience] " .. s)
end

---------------------------------------------------------------------------------------------
-- Settings (reframework/data/VanillaExperience/unlocks.json)

local CONFIG = "VanillaExperience/unlocks.json"

-- facility groups: ids are app.FacilityDef.ID values
local GROUPS = {
    { id = "item_shop", label = "Item shop", ids = { 0 }, on = false,
      what = "Buy items, ammo and coatings." },
    { id = "smithy", label = "Smithy", ids = { 6, 7 }, on = false,
      what = "Forge and upgrade weapons and armor." },
    { id = "food", label = "Canteen and grill", ids = { 2, 3, 10, 30 }, on = false,
      what = "Meals before a hunt, dining invitations and the grill." },
    { id = "trade", label = "Support ship and trading", ids = { 12, 4, 8, 9, 11 }, on = false,
      what = "The support ship, bartering, and trading and gathering with the Moribas." },
    { id = "support", label = "Support desk", ids = { 5, 13, 28 }, on = false,
      what = "Bounties, Palico support and the fishing counter." },
    { id = "workshop", label = "Workshop", ids = { 19, 20 }, on = false,
      what = "Smelting and alchemy." },
    { id = "hub_extras", label = "Other hub counters", ids = { 14, 15, 16, 17, 21, 22, 23, 24, 25 }, on = false,
      what = "Squad counter, messenger, training area, camp foreman, Poogie, arena, barrel bowling, Seikret customizing, guide change." },
    { id = "suite", label = "Private suite and its rooms", ids = { 31, 32, 33, 34, 35, 36, 37 }, on = false,
      what = "These need areas the beta may not ship. Experimental." },
}
M.GROUPS = GROUPS

local function load_config()
    local f = io.open(CONFIG, "r")
    if not f then return end
    f:close()
    local ok, cfg = pcall(json.load_file, CONFIG)
    if not ok or type(cfg) ~= "table" then return end
    for _, g in ipairs(GROUPS) do
        if type(cfg[g.id]) == "boolean" then g.on = cfg[g.id] end
    end
    if type(cfg.free_demo_gear) == "boolean" then M.free_demo_gear = cfg.free_demo_gear end
    if type(cfg.free_forging) == "boolean" then M.free_forging = cfg.free_forging end
    if type(cfg.travel) == "boolean" then M.travel = cfg.travel end
end

local function save_config()
    local cfg = { free_demo_gear = M.free_demo_gear, free_forging = M.free_forging, travel = M.travel }
    for _, g in ipairs(GROUPS) do cfg[g.id] = g.on end
    pcall(json.dump_file, CONFIG, cfg)
end

local function group(id)
    for _, g in ipairs(GROUPS) do if g.id == id then return g end end
    return nil
end

load_config()

---------------------------------------------------------------------------------------------
-- Facility flags and menu seals

local FD = sdk.find_type_definition("app.FacilityDef")
local m_data, m_mask, m_name = FD:get_method("Data"), FD:get_method("MaskPattern"), FD:get_method("NameString")
local SIT_FIELD = "_Situation_ExpOBT"        -- the beta's own situation in app.user_data.GUIContentsMaskData.cData
local ENABLE = 0                             -- app.GUIMaskContentsDef.SEAL_TYPE.ENABLE

local fac = {}        -- id -> { data, disabled (original flag), name }
local seal = {}       -- mask pattern -> { row, orig (original seal object) }
local applied = {}    -- id -> true when this mod changed it
local warned = {}     -- id -> true once a problem with it was logged

local function mask_module()
    local gm = sdk.get_managed_singleton("app.GUIManager")
    return gm and gm:get_field("<ContentsMaskModule>k__BackingField")
end

local function facility(id)
    local f = fac[id]
    if f and f.data and sdk.is_managed_object(f.data) then return f end
    local ok, d = pcall(m_data.call, m_data, nil, id)
    if not ok or not d then return nil end
    local okn, name = pcall(m_name.call, m_name, nil, id)
    f = { data = d, disabled = d:get_field("_DisableAtOBT"), name = okn and name or nil }
    fac[id] = f
    return f
end

-- the mask row for a facility, found the way the game finds it (_DataIndexTbl[pattern]). A row's
-- _Contents holds the pattern's Fixed id, which differs from the enum value, so the row is only
-- used when that id matches the facility's own Fixed mask id.
local function int_of(e)
    if type(e) == "number" then return e end
    for _, n in ipairs({ "mValue", "m_value", "value__" }) do
        local ok, v = pcall(e.get_field, e, n)
        if ok and type(v) == "number" then return v end
    end
    return nil
end

local function seal_row(mm, mp, fixed)
    local tbl, data = mm:get_field("_DataIndexTbl"), mm:get_field("_ContentsMaskData")
    if not tbl or not data or mp >= tbl:get_size() then return nil end
    local idx = int_of(tbl:get_element(mp))
    if not idx or idx < 0 or idx >= data:call("getDataNum") then return nil end
    local row = data:call("getDataByIndex", idx)
    local c = row and row:get_field("_Contents")
    if not c or c:get_field("_Value") ~= fixed then return nil end
    return row
end

local function enable_seal_of(mm, row)
    for _, n in ipairs({ "_Situation_Neutral", "_Situation_Online", "_Situation_SoloOnline", "_Situation_Lobby" }) do
        local s = row:get_field(n)
        if s and mm:call("getSealType", s) == ENABLE then return s end
    end
    return nil
end

-- makes the beta situation leave one menu row alone; label names the row in the log
local function open_row(mm, mp, fixed, label)
    if seal[mp] then return true end
    local row = fixed and seal_row(mm, mp, fixed)
    if not row then
        if not warned[label] then warned[label] = true L("%s: menu row for pattern %d not found; left as is", label, mp) end
        return false
    end
    local cur = row:get_field(SIT_FIELD)
    if not cur or mm:call("getSealType", cur) == ENABLE then return true end
    local en = enable_seal_of(mm, row)
    if not en then
        if not warned[label] then warned[label] = true L("%s: no plain 'enabled' rule to copy for menu %d; left as is", label, mp) end
        return false
    end
    seal[mp] = { row = row, orig = cur }
    row:set_field(SIT_FIELD, en)
    return true
end

local function open_seal(mm, id)
    local ok, mp = pcall(m_mask.call, m_mask, nil, id)
    if not ok or not mp or mp < 0 then return true end
    local f = facility(id)
    return open_row(mm, mp, f and f.data:get_field("_MaskPattern"), "facility " .. id)
end

local function restore_seals(keep)
    for mp, s in pairs(seal) do
        if not keep[mp] and sdk.is_managed_object(s.row) then
            s.row:set_field(SIT_FIELD, s.orig)
            seal[mp] = nil
        end
    end
end

-- makes the facility flags and menu seals match the settings; returns false while the game isn't ready
local function sync()
    local mm = mask_module()
    if not mm then return false end
    local want, keep_masks = {}, {}
    for _, g in ipairs(GROUPS) do
        for _, id in ipairs(g.ids) do want[id] = g.on end
    end
    for id, on in pairs(want) do
        local f = facility(id)
        if f then
            if on and f.disabled then
                if f.data:get_field("_DisableAtOBT") then f.data:set_field("_DisableAtOBT", false) end
                applied[id] = true
            elseif not on and applied[id] then
                f.data:set_field("_DisableAtOBT", f.disabled)
                applied[id] = nil
            end
            if on then
                open_seal(mm, id)
                local ok, mp = pcall(m_mask.call, m_mask, nil, id)
                if ok and mp then keep_masks[mp] = true end
            end
        end
    end
    if M.travel then
        open_row(mm, travel.MASK_PATTERN, travel.MASK_FIXED, "map travel")
        keep_masks[travel.MASK_PATTERN] = true
    end
    restore_seals(keep_masks)
    local okt, tmsg = pcall(travel.sync, M.travel)
    if not okt then
        if M.err ~= tostring(tmsg) then M.err = tostring(tmsg) L("map travel error: %s", M.err) end
    elseif tmsg then
        L("%s", tmsg)
    end
    local smithy = group("smithy").on
    local okf, msg = pcall(forge.sync, smithy, smithy and M.free_demo_gear, smithy and M.free_forging)
    if not okf then
        if M.err ~= tostring(msg) then M.err = tostring(msg) L("smithy data error: %s", M.err) end
    elseif msg then
        L("%s", msg)
    end
    return true
end

-- puts every change back (turning groups off, or scripts being reset: a new copy of this file
-- would otherwise take the changed values for the originals)
local function restore_all()
    for id in pairs(applied) do
        local f = fac[id]
        if f and sdk.is_managed_object(f.data) then f.data:set_field("_DisableAtOBT", f.disabled) end
    end
    applied = {}
    restore_seals({})
    pcall(forge.restore_all)
    pcall(travel.restore_all)
end

re.on_script_reset(function() pcall(restore_all) end)

local ready, dirty, next_check = false, true, 0
re.on_frame(function()
    if not dirty and os.clock() < next_check then return end
    local ok, r = pcall(sync)
    if not ok then
        if M.err ~= tostring(r) then M.err = tostring(r) L("unlock error: %s", M.err) end
        next_check = os.clock() + 5
        return
    end
    if r and not ready then
        ready = true
        local n, m = 0, 0
        for _ in pairs(applied) do n = n + 1 end
        for _ in pairs(seal) do m = m + 1 end
        L("hub facilities: %d beta flags cleared, %d menu rows opened", n, m)
    end
    dirty = not r
    -- re-check now and then: the game can reload its data (title screen, loading a hunter)
    next_check = os.clock() + 3
end)

---------------------------------------------------------------------------------------------
-- Facility talk
--
-- When a conversation you start with a facility NPC ends on one of the beta's own lines (a line
-- whose app.DialogueLotteryConditionUnderOBT matches the beta's package mode), and that
-- facility's group is turned on, this opens the facility's menu the way the full game's dialogue
-- does (NpcManager.openFacilityFromNpc). Nothing is hooked: the conversation is read once a
-- frame from the DialogueManager.

local DEFAULT_TALK = 1      -- app.DialogueType.TYPE.DEFAULT: a conversation the player starts
local OPEN_DELAY = 0.15     -- seconds between the end of the conversation and opening the menu
local m_fac_open = sdk.find_type_definition("app.NpcUtil"):get_method("isEnableFacility(app.cNpcContext)")
-- opened: the NPC context of the last menu this module opened, until another conversation starts
local talk = { active = false, addr = nil, npc = nil, open_at = nil, open_npc = nil, opened = nil }

local function is_beta_line(set)
    local conds = set:get_field("_LotteryConditionArray")
    for k = 0, (conds and conds:get_size() or 0) - 1 do
        local sel = conds:get_element(k)
        local c = sel and sel:get_field("_Value")
        if c and c:get_type_definition():get_full_name() == "app.DialogueLotteryConditionUnderOBT"
            and c:call("isSatisfyPackageMode") then
            return true
        end
    end
    return false
end

local function group_of(fid)
    for _, g in ipairs(GROUPS) do
        for _, id in ipairs(g.ids) do
            if id == fid then return g end
        end
    end
    return nil
end

local function open_menu(npc)
    local nm = sdk.get_managed_singleton("app.NpcManager")
    local holder = nm and nm:call("findNpcContextHolder_NpcId", npc)
    local ctx = holder and holder:get_field("_Npc")
    local fi = ctx and ctx:call("get_FacilityInfo")
    if not fi then return end
    local fid = fi:get_field("<ID_Overwrite>k__BackingField")
    if not fid or fid < 0 then fid = fi:get_field("<ID_Original>k__BackingField") end
    local g = fid and fid >= 0 and group_of(fid)
    if not g or not g.on then return end
    local f = facility(fid)
    local name = (f and f.name and f.name ~= "") and f.name or ("facility " .. tostring(fid))
    if not m_fac_open:call(nil, ctx) then
        L("%s: the beta's rules still keep it closed; menu not opened", name)
        return
    end
    nm:call("openFacilityFromNpc(app.NpcDef.ID)", npc)
    talk.opened = ctx:get_address()
    L("%s: menu opened after the beta's line", name)
end

local function watch_talk()
    local now = os.clock()
    local dm = sdk.get_managed_singleton("app.DialogueManager")
    if not dm then return end
    if talk.open_at then
        if now < talk.open_at then return end
        local npc = talk.open_npc
        talk.open_at, talk.open_npc = nil, nil
        -- another conversation started in the meantime: leave it alone
        if not dm:call("get_IsTalkingOrWaitRequest") then open_menu(npc) end
        return
    end
    if dm:call("get_IsTalking") then
        talk.active, talk.opened = true, nil
        local tp = dm:call("get_MainTalkPlayer")
        local set = tp and tp:get_field("_DialogueSetting")
        local addr = set and set:get_address()
        if addr and addr ~= talk.addr then
            talk.addr = addr
            if dm:call("get_CurrentDialogueType") == DEFAULT_TALK and is_beta_line(set) then
                talk.npc = set:get_field("_BeginNpcIdCache")
            end
        end
    elseif talk.active then
        if talk.npc and talk.npc >= 0 then talk.open_at, talk.open_npc = now + OPEN_DELAY, talk.npc end
        talk.active, talk.addr, talk.npc = false, nil, nil
    end
end

-- Crafting screens. A screen picked from a facility menu (the smithy's forge and upgrade
-- screens) waits in app.GUIFlowProcessing's FACILITY_MENU step until the "App" fade has
-- turned the screen black; in the full game the NPC conversation starts that fade
-- (app.mcEvTalk.startFade). A menu opened after the beta's line has no conversation behind it,
-- so the step waits forever and the screen stays empty. When a menu this module opened waits
-- like that, start the same fade with the conversation's own timings; the crafting flow fades
-- back in by itself once its screen is open (ProcessingGUIRequest.requestFadeIn).
--
-- The facility menu itself: without a conversation behind it, it stays open on top of the
-- crafting screen and keeps the controls, until its own Back closes it. Leaving the crafting
-- screen then brings the menu back half-way: drawn, still marked closed, and taking no input.
-- Both are a close request the menu doesn't get (GUIBase.requestClose, the call its own menu
-- items make). So once the crafting screen is open, send that request; and when the menu comes
-- back stuck like that after the crafting flow, send it again, which finishes its return
-- (watch_menu). Closing the menu any earlier (GUI090001Accessor.requestCloseMenu during the fade)
-- ends the crafting flow with it and leaves the stuck picture on screen.

local FLOW_FACILITY_MENU = 1    -- app.GUIFlowProcessing.FLOW_STATE.FACILITY_MENU
local FROM_START_MENU = 1       -- app.MenuDef.ExecuteFrom.StartMenu: opens without a fade
local ITEM_BOX_MENU = 28        -- app.FacilityMenu.TYPE.ITEM_BOX: opens without a fade
local FADE_MIDDLE = 1           -- ace.cFadeRequest.FADE_PRIORITY.MIDDLE, as the conversation uses
local FADE_OUT, FADE_WAIT, FADE_IN = 0.11, 0.11, 0.15  -- app.mcEvTalk.cParam defaults
local CRAFT_WAIT = 0.3          -- seconds the step waits on its own before the fade is started
local CRAFT_GIVE_UP = 3.0       -- seconds of black screen before the fade is taken back
local craft = { ctx = nil, since = nil, faded_at = nil, done = false, menu_at = nil }

-- the crafting flow's context while it is at the given step. GUIManager.getCurrentProcessingFlow
-- would say the step, but it faults when there is no flow yet (before the first crafting screen of
-- a session); getProcessingFlowContext returns nil then, and the step is the context's State.
local function processing_flow_at(gm, step)
    local ctx = gm:call("getProcessingFlowContext")
    if ctx and ctx:get_field("State") == step then return ctx end
    return nil
end

local function watch_craft()
    if not talk.opened then return end
    local gm = sdk.get_managed_singleton("app.GUIManager")
    local fm = sdk.get_managed_singleton("app.FadeManager")
    if not gm or not fm then return end
    local ctx = processing_flow_at(gm, FLOW_FACILITY_MENU)
    local addr = ctx and ctx:get_address()
    if addr ~= craft.ctx then craft.ctx, craft.since, craft.faded_at, craft.done = addr, os.clock(), nil, false end
    if not ctx or craft.done then return end
    if ctx:get_field("CurrentUI") then craft.done = true return end
    local now = os.clock()
    if craft.faded_at then
        if now - craft.faded_at > CRAFT_GIVE_UP then
            craft.done = true
            if fm:call("get_IsVisibleStateApp") then fm:call("endApp(System.Single, ace.cFadeRequest.FADE_PRIORITY)", FADE_IN, FADE_MIDDLE) end
            L("crafting screen did not open; screen faded back in")
        end
        return
    end
    if now - craft.since < CRAFT_WAIT then return end
    local param = ctx:get_field("<Param>k__BackingField")
    if not param or param:get_field("ExecuteFrom") == FROM_START_MENU then craft.done = true return end
    if gm:call("isActiveMenu(app.FacilityMenu.TYPE)", ITEM_BOX_MENU) then craft.done = true return end
    local npc = gm:call("getNpcContext")
    if npc and npc:get_address() ~= talk.opened then craft.done = true return end
    if fm:call("get_IsFadingApp") or fm:call("get_IsVisibleStateApp") then return end
    fm:call("beginApp(System.Single, System.Single, System.Single, ace.cFadeRequest.FADE_PRIORITY)", FADE_OUT, FADE_WAIT, FADE_IN, FADE_MIDDLE)
    craft.faded_at = now
    craft.menu_at = now
    L("crafting screen: started the fade the conversation would have started")
end

-- after the fade started above: once the crafting screen is open (the flow's CurrentUI is set),
-- send the facility menu its close request; after that crafting flow ends (no flow, another flow,
-- or its END/NONE step), send it again if the menu comes back stuck (drawn, marked closed).
-- Each wait gives up after MENU_GIVE_UP seconds.
local FLOW_NONE, FLOW_END = 0, 5    -- app.GUIFlowProcessing.FLOW_STATE
local MENU_GIVE_UP = 3.0
local menu = { flow = nil, ended_at = nil }

local function facility_menu_gui(gm)
    local acc = gm:call("get_GUI090001Accessor")
    local guis = acc and acc:get_field("GUIs")
    return guis and guis:get_size() > 0 and guis:get_element(0) or nil
end

local function watch_menu()
    local gm = sdk.get_managed_singleton("app.GUIManager")
    if not gm then return end
    local ctx = gm:call("getProcessingFlowContext")
    local now = os.clock()
    if menu.flow then
        local state = ctx and ctx:get_field("State")
        if ctx and ctx:get_address() == menu.flow and state ~= FLOW_END and state ~= FLOW_NONE then return end
        menu.flow, menu.ended_at = nil, now
    end
    if menu.ended_at then
        if now - menu.ended_at > MENU_GIVE_UP then menu.ended_at = nil return end
        local g = facility_menu_gui(gm)
        if not g or not g:get_field("_Closed") or not g:call("get_IsOpenVisibleState") then return end
        menu.ended_at = nil
        g:call("requestClose(System.Boolean)", false)
        L("crafting screen closed: facility menu back")
        return
    end
    if not craft.menu_at then return end
    if not ctx or not ctx:get_field("CurrentUI") then
        if now - craft.menu_at > MENU_GIVE_UP then craft.menu_at = nil end
        return
    end
    craft.menu_at = nil
    local g = facility_menu_gui(gm)
    if not g or g:get_field("_Closed") or not g:call("get_IsOpenVisibleState") then return end
    g:call("requestClose(System.Boolean)", false)
    menu.flow = ctx:get_address()
    L("crafting screen open: facility menu closed under it")
end

-- Smithing cutscene. Confirming a craft asks for the smith's forging cutscene
-- (app.GUIFlowProcessing.cContext.DemoRequestFlag), and the screen waits in its PROCESSING step
-- until app.FacilityProcessing has loaded it. The beta never finishes loading that cutscene, and
-- the step's own way out (give up once _LoadFailedTimer runs out) only counts down while a load
-- is under way, so the screen waits forever. As soon as a cutscene is requested and isn't loaded,
-- run that timer out: the flow then takes its own failure path (Flow.Demo closes the screen and
-- opens it again) and asks whether to equip the new item, as it does after the cutscene. The item
-- itself is made when the craft is confirmed.

local FLOW_PROCESSING = 2       -- app.GUIFlowProcessing.FLOW_STATE.PROCESSING
local demo = { logged = false }

local function watch_demo()
    if not group("smithy").on then return end
    local gm = sdk.get_managed_singleton("app.GUIManager")
    local fm = sdk.get_managed_singleton("app.FacilityManager")
    if not gm or not fm then return end
    local ctx = processing_flow_at(gm, FLOW_PROCESSING)
    if not ctx or not ctx:get_field("<DemoRequestFlag>k__BackingField") then return end
    local fp = fm:get_field("<Processing>k__BackingField")
    if not fp or fp:call("isLoadedDemo(System.Boolean)", false) then return end
    if fp:get_field("_LoadFailedTimer") < 0 then return end
    fp:set_field("_LoadFailedTimer", -1.0)
    if not demo.logged then
        demo.logged = true
        L("smithing cutscene can't load in the beta; skipping it after each craft")
    end
end

re.on_frame(function()
    local any = false
    for _, g in ipairs(GROUPS) do
        if g.on then any = true break end
    end
    if not any then
        talk.active, talk.addr, talk.npc, talk.open_at, talk.opened = false, nil, nil, nil, nil
        return
    end
    local ok, err = pcall(watch_talk)
    if not ok then
        talk.active, talk.addr, talk.npc, talk.open_at = false, nil, nil, nil
        if M.err ~= tostring(err) then M.err = tostring(err) L("facility talk error: %s", M.err) end
    end
    ok, err = pcall(watch_craft)
    if not ok then
        craft.done = true
        if M.err ~= tostring(err) then M.err = tostring(err) L("crafting screen error: %s", M.err) end
    end
    ok, err = pcall(watch_menu)
    if not ok then
        craft.menu_at, menu.flow, menu.ended_at = nil, nil, nil
        if M.err ~= tostring(err) then M.err = tostring(err) L("facility menu error: %s", M.err) end
    end
    ok, err = pcall(watch_demo)
    if not ok then
        if M.err ~= tostring(err) then M.err = tostring(err) L("smithing cutscene error: %s", M.err) end
    end
end)

function M.set_group(g, on)
    if g.on == on then return end
    g.on = on
    dirty = true
    save_config()
    L("%s: %s", g.label, on and "on" or "off")
end

function M.set_free_forging(on)
    if M.free_forging == on then return end
    M.free_forging = on
    dirty = true
    save_config()
    L("free forging: %s", on and "on" or "off")
end

function M.set_free_demo_gear(on)
    if M.free_demo_gear == on then return end
    M.free_demo_gear = on
    dirty = true
    save_config()
    L("master rank demo gear free to forge: %s", on and "on" or "off")
end

function M.set_travel(on)
    if M.travel == on then return end
    M.travel = on
    dirty = true
    save_config()
    L("map travel: %s", on and "on" or "off")
end

---------------------------------------------------------------------------------------------
-- Page

local function group_names(g)
    local t = {}
    for _, id in ipairs(g.ids) do
        local f = fac[id]
        if f and f.name and f.name ~= "" then t[#t + 1] = f.name end
    end
    return table.concat(t, ", ")
end

function M.draw()
    U.heading("Turn back on what the beta switched off", C.text, 1.35)
    para("Restores parts of the full game that this beta turns off on purpose. Changes apply right away and are kept for next time. Some facilities only appear after you next enter the Grand Hub.", C.muted)
    para("If a facility's NPC only says the beta's \"not ready\" line, talk to them as usual: the menu opens when the line ends.", C.muted)
    imgui.spacing()
    U.card_begin("facilities")
    U.heading("Hub facilities")
    if not ready then para("Waiting for the game to finish loading...", C.warn) end
    for _, g in ipairs(GROUPS) do
        imgui.spacing()
        local changed, v = imgui.checkbox(g.label .. "##grp_" .. g.id, g.on)
        if changed then M.set_group(g, v) end
        imgui.indent(em() * 1.8)
        para(g.what, C.muted)
        local names = group_names(g)
        if names ~= "" then para("In game: " .. names, C.muted) end
        if g.id == "smithy" and g.on then
            if forge.status then para(forge.status .. ", so the weapon trees open without crashing.", C.muted) end
            local ch, v = imgui.checkbox("Master rank demo gear is free to forge##free_demo_gear", M.free_demo_gear)
            if ch then M.set_free_demo_gear(v) end
            para("A hunter imported from the full game doesn't have the beta's demo weapons and EX armor. Each demo weapon is at the end of the first row of its weapon tree; the armor is on the master rank tab. No materials, no cost.", C.muted)
            local chf, vf = imgui.checkbox("Everything at the smithy is free##free_forging", M.free_forging)
            if chf then M.set_free_forging(vf) end
            para("Every weapon, armor piece, Palico item and kinsect needs no materials and costs no zenny, and so do armor upgrades. Recipes still unlock as usual. Off puts the costs back.", C.muted)
        end
        imgui.unindent(em() * 1.8)
    end
    U.card_end("facilities")
    imgui.spacing()
    U.card_begin("travel")
    U.heading("Map travel")
    local cht, vt = imgui.checkbox("Travel from the world map outside a quest##travel", M.travel)
    if cht then M.set_travel(vt) end
    imgui.indent(em() * 1.8)
    para("Open the world map anywhere, the Grand Hub included, and pick a region and camp to travel there, as in the full game. Only the regions that work in the beta are on the map: Oilwell Basin, the beta's new region, the Grand Hub and the Training Area. The other regions are missing from the beta or crash it.", C.muted)
    if M.travel and travel.status then para(travel.status, C.muted) end
    imgui.unindent(em() * 1.8)
    U.card_end("travel")
    if M.err then para("Error: " .. M.err, C.err) end
    imgui.spacing()
    if imgui.tree_node("Unlock log") then
        for _, line in ipairs(M.log) do para(line, C.muted) end
        imgui.tree_pop()
    end
end

function M.summary()
    local n = 0
    for _, g in ipairs(GROUPS) do if g.on then n = n + 1 end end
    return string.format("%d facility groups turned back on%s", n, M.travel and ", map travel on" or ""), C.muted
end

return M
