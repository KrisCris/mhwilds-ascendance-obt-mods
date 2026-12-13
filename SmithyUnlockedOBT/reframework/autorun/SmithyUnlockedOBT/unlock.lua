-- SmithyUnlockedOBT/unlock.lua: Smithy Unlocked (Ascendance OBT), a REFramework Lua mod for the
-- Monster Hunter Wilds DLC beta. Loaded by SmithyUnlockedOBT.lua, which shows its settings.
--
-- Smithy access: every facility has a "disable in the open beta" flag in the game's facility
-- data (app.user_data.FacilityData.cData._DisableAtOBT), and the beta's menu rules add a
-- "beta" situation (cGUIMaskContentsManager SITUATION EXP_OBT_ROM) that seals some of their menus.
-- A facility's NPC only offers its menu when NpcUtil.isEnableFacility passes, and that asks the
-- mask manager about the facility's mask pattern: the game finds the pattern's row through
-- _DataIndexTbl[pattern] and fails if any active situation's seal on that row isn't "enabled".
-- A facility can also wait for a story flag (its data's StoryPackage; the smithy's is STORY_000128,
-- which the full game sets during the story): a hunter imported from the full game has it, a new
-- beta save never gets it, and NpcUtil.isEnableFacilityCore fails before anything else.
-- With the smithy on, this clears the flag and the story flag of both smithy entries and makes the
-- beta situation leave their rows alone (the rows then follow the same rules as in the full game:
-- online/offline, during a quest, and so on). All are changes to data in memory only; turning the
-- smithy off, or resetting scripts, puts the original values back. Nothing here is written to a save, but what
-- you forge is saved by the game as usual.
--
-- Smithy menu items: on a new beta save most of the smithy menu waits for story progress, and the
-- menu has no Back; see "Smithy menu items" below.
--
-- Facility talk: the beta loads NPC dialogue from its own trial catalog, which doesn't cover the
-- smithy, so the smith only has a beta line ("Sorry, we're not ready yet") and no dialogue that
-- opens the menu. See "Facility talk" below.
--
-- Smithy data: SmithyUnlockedOBT/forge.lua hides the weapon tree slots the beta has no weapon for
-- (the forge screen crashes on them); if "free_demo_gear" is on, it makes the beta's master rank
-- demo weapons and armor free to forge (with "hidden_gear" on, also the armor set, kinsects and
-- weapons the beta ships without data), if "free_forging" is on, every smithy recipe needs no
-- materials and costs nothing, and if "unlock_recipes" is on, no recipe waits for a key item,
-- monster, story mission or rank. The beta can't load the smith's forging cutscene, so a confirmed
-- craft would wait for it forever; see "Smithing cutscene" below. Palico gear try-on can crash the
-- beta, and so can any button on an empty Palico gear list; see "Palico gear" below.
--
-- Story progress: a hunter started in the beta gets the full game's progress when the smith is first
-- talked to (or with a button), unless that is turned off; see SmithyUnlockedOBT/progress.lua.
--
-- Layered armor: every piece the game has counts as owned (not paid DLC), and the master rank armor,
-- which the beta has no layered armor for, gets some, unless that is turned off; see
-- SmithyUnlockedOBT/layered.lua.

local U = require("SmithyUnlockedOBT.ui")
local forge = require("SmithyUnlockedOBT.forge")
local progress = require("SmithyUnlockedOBT.progress")
local layered = require("SmithyUnlockedOBT.layered")
local C, para, em = U.C, U.para, U.em

local M = { log = {}, err = nil, free_demo_gear = true, free_forging = true, hidden_gear = true,
    unlock_recipes = true }

local function L(fmt, ...)
    local ok, s = pcall(string.format, fmt, ...)
    s = os.date("[%H:%M:%S] ") .. (ok and s or tostring(fmt))
    M.log[#M.log + 1] = s
    if #M.log > 40 then table.remove(M.log, 1) end
    log.info("[SmithyUnlockedOBT] " .. s)
end

---------------------------------------------------------------------------------------------
-- Settings (reframework/data/SmithyUnlockedOBT/settings.json)

local CONFIG = "SmithyUnlockedOBT/settings.json"

-- the smithy's facility entries (app.FacilityDef.ID: PROCESSING_SHOP, PROCESSING_SHOP_SIMPLE)
local GROUPS = {
    { id = "smithy", label = "Smithy", ids = { 6, 7 }, on = true },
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
    if type(cfg.hidden_gear) == "boolean" then M.hidden_gear = cfg.hidden_gear end
    if type(cfg.unlock_recipes) == "boolean" then M.unlock_recipes = cfg.unlock_recipes end
    if type(cfg.full_game_progress) == "boolean" then progress.auto = cfg.full_game_progress end
    if type(cfg.all_layered_armor) == "boolean" then layered.on = cfg.all_layered_armor end
end

local function save_config()
    local cfg = { free_demo_gear = M.free_demo_gear, free_forging = M.free_forging, hidden_gear = M.hidden_gear,
        unlock_recipes = M.unlock_recipes, full_game_progress = progress.auto, all_layered_armor = layered.on }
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

local fac = {}        -- id -> { data, disabled (original flag), story (original story flag), name }
local STORY = "<StoryPackage>k__BackingField"    -- app.StoryPackageFlag.TYPE, -1: no story flag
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
    f = { data = d, disabled = d:get_field("_DisableAtOBT"), story = d:get_field(STORY), name = okn and name or nil }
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
            local gated = f.story ~= nil and f.story ~= -1
            if on and (f.disabled or gated) then
                if f.data:get_field("_DisableAtOBT") then f.data:set_field("_DisableAtOBT", false) end
                if gated and f.data:get_field(STORY) ~= -1 then f.data:set_field(STORY, -1) end
                applied[id] = true
            elseif not on and applied[id] then
                f.data:set_field("_DisableAtOBT", f.disabled)
                f.data:set_field(STORY, f.story)
                applied[id] = nil
            end
            if on then
                open_seal(mm, id)
                local ok, mp = pcall(m_mask.call, m_mask, nil, id)
                if ok and mp then keep_masks[mp] = true end
            end
        end
    end
    restore_seals(keep_masks)
    local smithy = group("smithy").on
    local okf, msg = pcall(forge.sync, smithy, smithy and M.free_demo_gear, smithy and M.free_forging, M.hidden_gear,
        smithy and M.unlock_recipes)
    if not okf then
        if M.err ~= tostring(msg) then M.err = tostring(msg) L("smithy data error: %s", M.err) end
    elseif msg then
        L("%s", msg)
    end
    local okl, lmsg = pcall(layered.sync)
    if not okl then
        if M.err ~= tostring(lmsg) then M.err = tostring(lmsg) L("layered armor error: %s", M.err) end
    elseif lmsg then
        L("%s", lmsg)
    end
    return true
end

-- puts every change back (turning groups off, or scripts being reset: a new copy of this file
-- would otherwise take the changed values for the originals)
local function restore_all()
    for id in pairs(applied) do
        local f = fac[id]
        if f and sdk.is_managed_object(f.data) then
            f.data:set_field("_DisableAtOBT", f.disabled)
            f.data:set_field(STORY, f.story)
        end
    end
    applied = {}
    restore_seals({})
    pcall(forge.restore_all)
    layered.restore_all()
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
        L("smithy: %d facility entries opened (beta flag, story flag), %d menu rows opened", n, m)
    end
    dirty = not r
    -- re-check now and then: the game can reload its data (title screen, loading a hunter)
    next_check = os.clock() + 3
end)

---------------------------------------------------------------------------------------------
-- Smithy menu items
--
-- On a save without the full game's story progress (a new beta save), the smithy menu offers only
-- armor ("You cannot do this right now" for the rest). Each item's own check asks for story flags
-- (MissionUtil.isEnableNoSyncStoryPackingFlag): the weapon forge's (cGUICommonMenu_Processing,
-- shared with ProcessingWeaponNormal) wants STORY_000248, and the check shared by the wishlist,
-- upgrade from box, Palico gear and kinsect items (cGUICommonMenu_ProcessingWishlist and the
-- others) wants STORY_000248 and then STORY_000249 or a cleared mission. With the smithy on, these
-- items pass that check; the menu's own rules (during a quest, online and so on) still apply. The
-- two checks are hooked once each (the other items run the same code), and only these item types
-- are passed.

local STORY_ITEMS = {
    ["app.cGUICommonMenu_Processing"] = true, ["app.cGUICommonMenu_ProcessingWeaponNormal"] = true,
    ["app.cGUICommonMenu_UpgradeInBox"] = true, ["app.cGUICommonMenu_ProcessingWishlist"] = true,
    ["app.cGUICommonMenu_ProcessingOtomoEquip"] = true, ["app.cGUICommonMenu_InsectParent"] = true }
local item_check = { this = nil, logged = false }

do
    local function pre(args)
        item_check.this = nil
        if not group("smithy").on then return end
        local ok, name = pcall(function() return sdk.to_managed_object(args[2]):get_type_definition():get_full_name() end)
        if ok and STORY_ITEMS[name] then item_check.this = name end
    end
    local function post(retval)
        local name = item_check.this
        item_check.this = nil
        if name and (sdk.to_int64(retval) & 1) == 0 then
            if not item_check.logged then
                item_check.logged = true
                L("smithy menu: items that wait for story progress are offered (%s)", name)
            end
            return sdk.to_ptr(1)
        end
        return retval
    end
    for _, tn in ipairs({ "app.cGUICommonMenu_Processing", "app.cGUICommonMenu_ProcessingWishlist" }) do
        local td = sdk.find_type_definition(tn)
        local m = td and td:get_method("isEnable(System.Guid)")
        if m then sdk.hook(m, pre, post) end
    end
end

-- The same save also gets a smithy menu without Back: until those story flags are set, the full
-- game keeps you in the smithy menu for your first forge. The menu screen's setupButton
-- (app.GUI090001) asks for STORY_000248, then STORY_000249 or STORY_000250 with a cleared
-- mission, and if they are missing it turns off Back on the menu list and the category tabs when
-- the menu is the smithy's (FacilityMenu.TYPE.PROCESSING_SHOP). With the smithy on, during that
-- one call (and only for the smithy's menu) those three flags count as set, so the menu gets the
-- buttons it has on a save with the story done. The story check is hooked for this, where
-- MissionUtil.isEnableNoSyncStoryPackingFlag passes it on (MissionManager.checkLocalStoryPackageFlag:
-- REFramework would put a hook on the MissionUtil method there anyway, with the arguments of this
-- one); the game doesn't call it while a menu is open.

local PROCESSING_SHOP = 6   -- app.FacilityMenu.TYPE.PROCESSING_SHOP
local menu_buttons = { on = false, force = false, logged = false }

do
    local g9 = sdk.find_type_definition("app.GUI090001")
    local m_setup = g9 and g9:get_method("setupButton")
    local m_flag = sdk.find_type_definition("app.MissionManager"):get_method(
        "checkLocalStoryPackageFlag(app.StoryPackageFlag.TYPE_Fixed, System.Int32)")
    if m_setup and m_flag then
        sdk.hook(m_setup, function(args)
            menu_buttons.on = false
            if not group("smithy").on then return end
            local ok, menu = pcall(function() return sdk.to_managed_object(args[2]):get_field("_CurrentMenu") end)
            menu_buttons.on = ok and menu == PROCESSING_SHOP
        end, function(retval)
            menu_buttons.on = false
            return retval
        end)
        sdk.hook(m_flag, function(args)
            menu_buttons.force = false
            if not menu_buttons.on then return end
            local flag = sdk.to_int64(args[3]) & 0xffffffff     -- args[2] is the MissionManager
            menu_buttons.force = flag >= 248 and flag <= 250
        end, function(retval)
            if not menu_buttons.force then return retval end
            menu_buttons.force = false
            if (sdk.to_int64(retval) & 1) ~= 0 and not menu_buttons.logged then
                menu_buttons.logged = true
                L("smithy menu: Back offered (the story would keep you in the menu)")
            end
            return sdk.to_ptr(0)
        end)
    end
end

---------------------------------------------------------------------------------------------
-- Facility talk
--
-- When a conversation you start with a facility NPC ends on one of the beta's own lines (a line
-- whose app.DialogueLotteryConditionUnderOBT matches the beta's package mode), and that
-- facility's group is turned on, this opens the facility's menu the way the full game's dialogue
-- does (NpcManager.openFacilityFromNpc). If the conversation had no such line (the beta may pick
-- another line, depending on the save or the voice language), the menu is opened all the same a
-- moment later, unless the game opened a facility menu itself. Nothing is hooked: the
-- conversation is read once a frame from the DialogueManager.

local DEFAULT_TALK = 1      -- app.DialogueType.TYPE.DEFAULT: a conversation the player starts
local OPEN_DELAY = 0.15     -- seconds between the end of the conversation and opening the menu
local OPEN_DELAY_OTHER = 0.6    -- the same after a line that isn't the beta's (the game may open one)
local m_fac_open = sdk.find_type_definition("app.NpcUtil"):get_method("isEnableFacility(app.cNpcContext)")
-- opened: the NPC context of the last menu this module opened, until another conversation starts
local talk = { active = false, addr = nil, npc = nil, beta = false, open_at = nil, open_npc = nil,
    open_beta = false, opened = nil }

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

-- a facility menu the game opened itself (app.GUI090001, still open)
local function game_menu_open()
    local gm = sdk.get_managed_singleton("app.GUIManager")
    local acc = gm and gm:call("get_GUI090001Accessor")
    local guis = acc and acc:get_field("GUIs")
    local g = guis and guis:get_size() > 0 and guis:get_element(0)
    return (g and not g:get_field("_Closed")) and true or false
end

local function open_menu(npc, after_beta_line)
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
    if not after_beta_line and game_menu_open() then return end
    -- a hunter started in the beta gets the full game's progress here (see progress.lua)
    if g.id == "smithy" then progress.auto_apply(L) end
    if not m_fac_open:call(nil, ctx) then
        L("%s: the beta's rules still keep it closed; menu not opened", name)
        return
    end
    nm:call("openFacilityFromNpc(app.NpcDef.ID)", npc)
    talk.opened = ctx:get_address()
    L("%s: menu opened after %s", name, after_beta_line and "the beta's line" or "the conversation (its line wasn't the beta's)")
end

local function watch_talk()
    local now = os.clock()
    local dm = sdk.get_managed_singleton("app.DialogueManager")
    if not dm then return end
    if talk.open_at then
        if now < talk.open_at then return end
        local npc, beta = talk.open_npc, talk.open_beta
        talk.open_at, talk.open_npc, talk.open_beta = nil, nil, false
        -- another conversation started in the meantime: leave it alone
        if not dm:call("get_IsTalkingOrWaitRequest") then open_menu(npc, beta) end
        return
    end
    if dm:call("get_IsTalking") then
        talk.active, talk.opened = true, nil
        local tp = dm:call("get_MainTalkPlayer")
        local set = tp and tp:get_field("_DialogueSetting")
        local addr = set and set:get_address()
        if addr and addr ~= talk.addr then
            talk.addr = addr
            if dm:call("get_CurrentDialogueType") == DEFAULT_TALK then
                local npc = set:get_field("_BeginNpcIdCache")
                if is_beta_line(set) then
                    talk.npc, talk.beta = npc, true
                elseif not talk.npc then
                    talk.npc, talk.beta = npc, false
                end
            end
        end
    elseif talk.active then
        if talk.npc and talk.npc >= 0 then
            talk.open_at = now + (talk.beta and OPEN_DELAY or OPEN_DELAY_OTHER)
            talk.open_npc, talk.open_beta = talk.npc, talk.beta
        end
        talk.active, talk.addr, talk.npc, talk.beta = false, nil, nil, false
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

---------------------------------------------------------------------------------------------
-- Palico gear. Try-on (and other Palico previews) gives the preview Palico's weapon an owner to
-- sit on. When the weapon starts (app.OtWeapon.doStart -> changeWeaponConst_Default) it attaches
-- itself to that owner's transform without checking there is one: sheathed, the owner comes from
-- _OwnerObjGetter (an app.IOwnerOtomoGameObjectGetter), drawn it's _Owner, and so it is for
-- changeWeaponConst_ShowCase. In the beta the owner can be missing (trying on low rank Palico gear
-- crashed the game this way), so these calls are skipped when it is: the weapon then just isn't
-- placed. This is on whenever the mod is loaded; it only acts where the game would crash.
-- With the master rank demo gear off, the Palico forge's master rank tab is empty, and its extra
-- buttons (callbackButtonOther) and confirm (callbackDecide) read the selected entry without
-- checking there is one; on an empty list they're ignored while the smithy is on.

local palico = { logged = {}, getters = {} }

local function palico_note(key, text)
    if palico.logged[key] then return end
    palico.logged[key] = true
    L("%s", text)
end

-- the getter's method that returns the owner: its parameterless method returning a GameObject,
-- looked up once per type (the types implementing the interface aren't known in advance)
local function owner_method(getter)
    local td = getter:get_type_definition()
    local name = td:get_full_name()
    local m = palico.getters[name]
    if m == nil then
        m = false
        local t = td
        while t and not m do
            for _, cand in ipairs(t:get_methods()) do
                local r = cand:get_return_type()
                if not cand:is_static() and cand:get_num_params() == 0 and r and r:get_full_name() == "via.GameObject" then
                    m = cand
                    break
                end
            end
            t = t:get_parent_type()
        end
        palico.getters[name] = m
    end
    return m or nil
end

local function has_transform(obj)
    return obj ~= nil and obj:call("get_Transform") ~= nil
end

-- true when the weapon has no owner to attach to, so the original would crash
local function owner_missing(weapon, sheathed_uses_getter)
    if not sheathed_uses_getter or weapon:get_field("_IsWeaponOn") then
        return not has_transform(weapon:get_field("_Owner"))
    end
    local g = weapon:get_field("_OwnerObjGetter")
    if g == nil then return false end           -- the game checks this one itself
    local m = owner_method(g)
    if not m then return false end
    return not has_transform(m:call(g))
end

local function guard_weapon(sheathed_uses_getter)
    return function(args)
        local ok, missing = pcall(function()
            local w = sdk.to_managed_object(args[2])
            return w ~= nil and owner_missing(w, sheathed_uses_getter)
        end)
        if ok and missing then
            palico_note("owner", "a Palico weapon had nothing to attach to, so it wasn't placed (the game would crash)")
            return sdk.PreHookResult.SKIP_ORIGINAL
        end
    end
end

local function list_is_empty(args)
    local ok, empty = pcall(function()
        local this = sdk.to_managed_object(args[2])
        local list = this and this:get_field("_DispSeries")
        return list == nil or list:call("get_Count") == 0
    end)
    return ok and empty
end

local function guard_empty_list(args)
    if group("smithy").on and list_is_empty(args) then
        palico_note("empty", "Palico gear list is empty: its buttons are ignored there (the game would crash)")
        return sdk.PreHookResult.SKIP_ORIGINAL
    end
end

do
    local wt = sdk.find_type_definition("app.OtWeapon")
    local md, ms = wt and wt:get_method("changeWeaponConst_Default"), wt and wt:get_method("changeWeaponConst_ShowCase")
    if md then sdk.hook(md, guard_weapon(true), nil) end
    if ms then sdk.hook(ms, guard_weapon(false), nil) end
    local td = sdk.find_type_definition("app.GUI080107OtomoEquipSeriesList")
    for _, name in ipairs({ "callbackButtonOther", "callbackDecide" }) do
        local m = td and td:get_method(name)
        if m then sdk.hook(m, guard_empty_list, nil) end
    end
end

re.on_frame(function()
    local any = false
    for _, g in ipairs(GROUPS) do
        if g.on then any = true break end
    end
    if not any then
        talk.active, talk.addr, talk.npc, talk.beta, talk.open_at, talk.open_beta, talk.opened = false, nil, nil, false, nil, false, nil
        return
    end
    local ok, err = pcall(watch_talk)
    if not ok then
        talk.active, talk.addr, talk.npc, talk.beta, talk.open_at, talk.open_beta = false, nil, nil, false, nil, false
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

function M.set_hidden_gear(on)
    if M.hidden_gear == on then return end
    M.hidden_gear = on
    dirty = true
    save_config()
    L("hidden gear: %s", on and "on" or "off")
end

function M.set_unlock_recipes(on)
    if M.unlock_recipes == on then return end
    M.unlock_recipes = on
    dirty = true
    save_config()
    L("unlocked recipes: %s", on and "on" or "off")
end

function M.set_free_demo_gear(on)
    if M.free_demo_gear == on then return end
    M.free_demo_gear = on
    dirty = true
    save_config()
    L("master rank demo gear free to forge: %s", on and "on" or "off")
end

---------------------------------------------------------------------------------------------
-- Settings in the REFramework menu (drawn by SmithyUnlockedOBT.lua)

function M.draw()
    local g = group("smithy")
    local changed, v = imgui.checkbox("Unlock the smithy##smithy_on", g.on)
    if changed then M.set_group(g, v) end
    imgui.indent(em() * 1.8)
    para("Talk to the smith as usual: when their \"not ready yet\" line ends, the smithy menu opens. Forging and upgrading work as in the full game. The forging cutscene, which the beta can't load, is skipped.", C.muted)
    if g.on and not ready then para("Waiting for the game to finish loading...", C.warn) end
    if g.on and forge.status then para(forge.status .. ", so the weapon trees open without crashing.", C.muted) end
    imgui.unindent(em() * 1.8)
    if g.on then
        imgui.spacing()
        local ch, dv = imgui.checkbox("Master rank demo gear is free to forge##free_demo_gear", M.free_demo_gear)
        if ch then M.set_free_demo_gear(dv) end
        imgui.indent(em() * 1.8)
        para("The beta's master rank weapons, EX armor and Palico gear have no recipes, and a hunter imported from the full game doesn't have them. Each demo weapon is at the end of the first row of its weapon tree; the armor is on the master rank tab, and so is the Palico gear at Forge Palico Gear. Some Palico pieces have no model in the beta, so the Palico shows without them. No materials, no cost.", C.muted)
        if M.free_demo_gear then
            imgui.spacing()
            local chh, hv = imgui.checkbox("Also add the gear the beta hides##hidden_gear", M.hidden_gear)
            if chh then M.set_hidden_gear(hv) end
            imgui.indent(em() * 1.8)
            para("The beta ships an EX armor set, eight kinsects and recolors of the starter insect glaive and bow without any data. Each borrows the name and stats of a similar piece: the armor is on the master rank tab under the first EX set's name, the kinsects are at Manage/Buy Kinsects, and the two weapons are at the end of their weapon tree.", C.muted)
            imgui.unindent(em() * 1.8)
        end
        imgui.unindent(em() * 1.8)
        imgui.spacing()
        local chf, fv = imgui.checkbox("Everything at the smithy is free##free_forging", M.free_forging)
        if chf then M.set_free_forging(fv) end
        imgui.indent(em() * 1.8)
        para("Every weapon, armor piece, Palico item and kinsect needs no materials and costs no zenny, and so do armor upgrades. Off puts the costs back.", C.muted)
        imgui.unindent(em() * 1.8)
        imgui.spacing()
        local chu, uv = imgui.checkbox("Every recipe is unlocked##unlock_recipes", M.unlock_recipes)
        if chu then M.set_unlock_recipes(uv) end
        imgui.indent(em() * 1.8)
        para("Weapons, armor, Palico gear and kinsects no longer wait for a key item, a monster you've hunted, story progress or your hunter rank, so nothing at the smithy shows a padlock or ?????z. Off puts the conditions back.", C.muted)
        imgui.unindent(em() * 1.8)
    end
    imgui.spacing()
    imgui.separator()
    imgui.spacing()
    progress.draw(L, function(on)
        save_config()
        L("full game progress when you talk to the smith: %s", on and "on" or "off")
    end)
    imgui.spacing()
    layered.draw(function(on)
        dirty = true
        save_config()
        L("every layered armor piece unlocked: %s", on and "on" or "off")
    end)
    if M.err then para("Error: " .. M.err, C.err) end
    imgui.spacing()
    if imgui.tree_node("Log##SmithyUnlockedOBTLog") then
        for _, line in ipairs(M.log) do para(line, C.muted) end
        imgui.tree_pop()
    end
end

return M
