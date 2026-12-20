-- MapTravelOBT/field.lua: Map Travel (Ascendance OBT), a REFramework Lua mod for the Monster
-- Hunter Wilds DLC beta. Loaded by MapTravelOBT.lua, which shows its setting.
--
-- Outside a quest the two regions you can travel to are empty: the beta's new region has nothing
-- set up for exploring, and Oilwell Basin still plans its visits for the base game's monsters, whose
-- files the beta doesn't have. This file gives each region the monsters of the beta's own quest
-- there, with that quest's difficulty, area and route. Nothing is made up: every value is read from
-- the quest or from the region's own schedule.
--
-- The beta's new region (ST106), from MISSION_810000: when the game sets up a region's monsters it
-- asks MissionManager.getEnableMissionBossZakoLayoutData (large and small monsters) and
-- getEnableMissionAnimalSetTag (wildlife) and gets nothing outside a quest. While the region is
-- being set up, "nothing" is answered with the quest's own data, so the game places the Araketa pack
-- itself. The quest's extra Nerscylla is left out (ContextLayouter's isCreatablePoint).
-- The region has no schedule, and the game only brings small monsters back by itself, so a hunted pack
-- would stay away until your next arrival. Once its leader has been gone for as long as a visit lasts
-- in the other regions (30 minutes in the beta's own settings), the region is set up again the way it
-- is when you arrive.
--
-- Oilwell Basin (ST103), from MISSION_810001: the region runs on a schedule of visits
-- (cExFieldDirector.cScheduleTimeline). Just before the game works through it, visits are given to
-- Teostra, one after the other, through the game's own function for swapping a visit's monster
-- (PopEnemy.overrideEmInfo); each keeps the time and length it had. The region's other visits are
-- taken out. The quest the game would make up for such a visit is switched off, because the rewards
-- for it are missing from the beta; MapTravelOBT/quests.lua offers the beta's own quest instead.
--
-- Only your own field is changed, never one you are visiting, and nothing while a quest is active.

local F = { on = false, log = function() end, err = nil }

local function enum(type_name)
    local t = {}
    for _, f in ipairs(sdk.find_type_definition(type_name):get_fields()) do
        if f:is_static() then
            local ok, v = pcall(f.get_data, f, nil)
            if ok and type(v) == "number" then t[f:get_name()] = v end
        end
    end
    return t
end

local STAGE, EM, EM_FIXED = enum("app.FieldDef.STAGE"), enum("app.EnemyDef.ID"), enum("app.EnemyDef.ID_Fixed")
local MISSION = enum("app.MissionIDList.ID")

-- each region, the quest it follows, and that quest's target: the Araketa pack's leader, and Teostra
local EYRIE = { stage = STAGE.ST106, mission = MISSION.MISSION_810000, label = "the beta's new region",
    monster = EM.EM0167_00_0, monster_fixed = EM_FIXED.EM0167_00_0, monster_label = "the Araketa pack" }
local BASIN = { stage = STAGE.ST103, mission = MISSION.MISSION_810001, label = "Oilwell Basin",
    monster = EM.EM0027_00_0, monster_fixed = EM_FIXED.EM0027_00_0, monster_label = "Teostra" }
local TEOSTRA = BASIN.monster
local NERSCYLLA = EM_FIXED.EM0070_00_0 & 0xFFFFFFFF

local CLEAR_ALL = 1             -- app.EnemyDef.LAYOUT_CHANGE_TYPE: place the region's monsters anew, as on arrival
local IMMEDIATE = 0             -- app.EnemyDef.LAYOUT_CHANGE_OPTION
local QUEST_SESSION = 2         -- app.net_session_manager.SESSION_TYPE.QUEST
local LAYOUT_MISSION_BOSS = 1   -- app.ContextLayouter.ENEMY_LAYOUT_TYPE.MISSION_BOSS: a quest's extra large monsters
local VISIT = "app.cExFieldEvent_PopEnemy"      -- a schedule entry for a large monster's visit
local POP_NORMAL = 1            -- app.ExDef.POP_EM_TYPE_Fixed.NORMAL
-- visits that belong to another part of the schedule (siege fights, cocoons, set pieces); left alone
local POP_LINKED = { [10] = true, [11] = true, [12] = true, [13] = true }

local NO = sdk.to_ptr(0)

local function fail(what, err)
    err = what .. ": " .. tostring(err)
    if F.err ~= err then F.err = err F.log("%s", err) end
end

local function method(type_name, name)
    local td = sdk.find_type_definition(type_name)
    local m = td and td:get_method(name)
    if not m then error(type_name .. "." .. name .. " not found") end
    return m
end

local function quest_active()
    local mm = sdk.get_managed_singleton("app.MissionManager")
    local qd = mm and mm:get_field("_QuestDirector")
    return not qd or qd:call("get_IsActiveQuest") == true
end

-- exploring your own field: no quest, and not a guest in someone else's
local function own_field()
    local env = sdk.get_managed_singleton("app.EnvironmentManager")
    return env ~= nil and not env:call("get_IsExGuest") and not quest_active()
end

-- the quest's monsters (app.user_data.EnemyLayoutDataBossZako), from the game's loaded quest list
local function quest_monsters(region)
    return sdk.get_managed_singleton("app.MissionManager"):call("getBossZakoLayoutData(app.MissionIDList.ID)", region.mission)
end

local function first(arr)
    return arr and arr:get_size() > 0 and arr:get_element(0) or nil
end

-- the quest's wildlife tag (app.cEnemyLayoutTagAnimal)
local function quest_wildlife(region)
    local md = sdk.get_managed_singleton("app.MissionManager"):call("getMissionData(app.MissionIDList.ID)", region.mission)
    local list = md and first(md:get_field("_EnemySetDataList"))
    local set = list and first(list:get_field("_EmSetDataList"))
    return set and set:get_field("_EmSet_AnimalTag")
end

-- The hash the game uses for a System.Guid: its four 32-bit parts xor'ed, as a signed number.
-- Returns nil for an empty Guid. obj is the managed object holding it at offset off.
local function guid_hash(obj, off)
    local h, any = 0, 0
    for i = 0, 3 do
        local v = obj:read_dword(off + i * 4) & 0xFFFFFFFF
        h, any = h ~ v, any | v
    end
    if any == 0 then return nil end
    return h >= 0x80000000 and h - 0x100000000 or h
end

local function guid_field(obj, name)
    local holder = obj:get_field(name)      -- the Guid is the holder's only field, at 0x10
    return holder and guid_hash(holder, 0x10)
end

-- the region's monster as the quest sets it up, or nil with the reason
local function quest_target(region)
    local data = quest_monsters(region)
    local t = data and first(data:call("get_MainTargetDataList"))
    if not t then return nil, "no target" end
    if (t:call("get_FixedID") & 0xFFFFFFFF) ~= (region.monster_fixed & 0xFFFFFFFF) then return nil, "another monster" end
    local tag = t:call("get_OptionTag")
    local q = {
        -- master rank first, the order of cMainTarget.get_DifficultyRankId
        difficulty = guid_field(t, "_DifficultyRankId_MR") or guid_field(t, "_DifficultyRankId"),
        route = guid_field(t, "_RouteID"),
        area = t:call("get_SetAreaNo"),
        role = t:call("get_RoleID"),
        legendary = t:call("get_LegendaryID"),
        tag = tag and tag:get_field("Value") or 0,
    }
    if not q.difficulty or not q.route then return nil, "no difficulty or route" end
    return q
end

---------------------------------------------------------------------------------------------
-- The beta's new region: the quest's own placement

local setting_up = false        -- the game is choosing this region's monsters, outside a quest

-- updateEnemyLayoutTag(STAGE): args[2] is the EnemyManager, args[3] the stage
local function layout_pre(args)
    setting_up = false
    if not F.on or (sdk.to_int64(args[3]) & 0xFFFFFFFF) ~= EYRIE.stage then return end
    local ok, r = pcall(own_field)
    if ok then setting_up = r else fail("field check", r) end
end

local function layout_post(retval)
    setting_up = false
    return retval
end

-- answers the game's "nothing" with get(EYRIE) while the region is being set up
local function quest_answer(what, get, done)
    return function(retval)
        if not setting_up or sdk.to_int64(retval) ~= 0 then return retval end
        local ok, r = pcall(get, EYRIE)
        if not ok then fail(what, r) return retval end
        if not r then fail(what, "not found in the quest") return retval end
        if done then done() end
        return sdk.to_ptr(r:get_address())
    end
end

-- isCreatablePoint(point, ...): args[2] is the ContextLayouter, args[3] the point. Asked for every
-- point, so the cheap test comes first. A quest's extras are only placed outside a quest by the code above.
local function point_pre(args)
    if not F.on then return end
    local ok, skip = pcall(function()
        if sdk.to_managed_object(args[2]):get_field("_LayoutTypeEm") ~= LAYOUT_MISSION_BOSS then return false end
        local id = sdk.to_managed_object(args[3]):call("get_FixedID")
        return (id & 0xFFFFFFFF) == NERSCYLLA and not quest_active()
    end)
    if not ok then fail("monster filter", skip) return end
    if skip then
        thread.get_hook_storage()["skip"] = true
        return sdk.PreHookResult.SKIP_ORIGINAL
    end
end

local function point_post(retval)
    if thread.get_hook_storage()["skip"] then return NO end
    return retval
end

-- is the pack's leader in the region, alive?
local function leader_here(role)
    local list = sdk.get_managed_singleton("app.EnemyManager"):call("findEnemyContextList_EmID(app.EnemyDef.ID)", EYRIE.monster)
    for i = 0, (list and list:get_size() or 0) - 1 do
        local holder = list:get_element(i)
        local em = holder and holder:call("get_Em")
        local b = em and em:call("get_RoleID") == role and em:call("get_Browser")
        if b and b:call("get_IsContextValid") and not b:call("get_IsDie") and not b:call("get_IsCapture") then return true end
    end
    return false
end

-- how long a large monster's visit lasts in the regions with a schedule, in real minutes
local function visit_minutes()
    local setting = sdk.get_managed_singleton("app.VariousDataManager"):call("get_Setting")
    return setting:call("get_ExFieldParam"):call("get_ExEnemyGlobalParam"):call("get_StayMinute")
end

-- Not while others are with you, in a fight, or where the pack would appear: everything in the region
-- is replaced, its small monsters and wildlife too.
local function good_moment(area)
    if not own_field() then return false end
    if sdk.get_managed_singleton("app.NetworkManager"):call("get_SessionService"):call("getEnableMemberNum", QUEST_SESSION) > 1 then return false end
    local player = sdk.get_managed_singleton("app.PlayerManager"):call("getMasterPlayer")
    local hunter = player and player:call("get_Character")
    if not hunter or hunter:call("get_IsCombat") then return false end
    return area < 0 or not method("app.EnemyUtil", "isInAreaPlayer"):call(nil, area)
end

local LOOK_EVERY = 5            -- seconds
local next_look = 0
local gone_since = nil          -- when the pack's leader was first missed

local function look_for_pack()
    local mf = sdk.get_managed_singleton("app.MasterFieldManager")
    local env = sdk.get_managed_singleton("app.EnvironmentManager")
    if not F.on or not mf or not env or mf:call("get_CurrentStage") ~= EYRIE.stage or env:call("get_IsExGuest") then
        gone_since = nil
        return
    end
    local q, why = quest_target(EYRIE)
    if not q then error(why) end
    if leader_here(q.role) then gone_since = nil return end
    gone_since = gone_since or os.clock()
    if os.clock() - gone_since < visit_minutes() * 60 or not good_moment(q.area) then return end
    gone_since = nil
    F.log("%s: %s comes back", EYRIE.label, EYRIE.monster_label)
    sdk.get_managed_singleton("app.EnemyManager"):call("requestChangeLayout", CLEAR_ALL, EYRIE.stage, IMMEDIATE)
end

re.on_pre_application_entry("UpdateBehavior", function()
    if os.clock() < next_look then return end
    next_look = os.clock() + LOOK_EVERY
    local ok, err = pcall(look_for_pack)
    if not ok then
        next_look = os.clock() + 60
        fail("the pack's return", err)
    end
end)

---------------------------------------------------------------------------------------------
-- Oilwell Basin: Teostra's visits

local m_override = method(VISIT, "overrideEmInfo")
local m_remove = method("app.cExFieldDirector.cScheduleTimeline", "removeKey")

-- gives visit e to Teostra; its time, length and place in the schedule stay
local function give_to_teostra(e, q)
    local none = sdk.create_managed_array("System.Int32", 0)    -- no extra rewards
    if not none or none:get_size() ~= 0 then error("no empty list") end
    m_override:call(e, TEOSTRA, BASIN.stage, q.difficulty, q.role, q.legendary, e:call("get_EnvType"), POP_NORMAL,
        false, q.route, q.area, e:call("get_GroupIDNo"), false, none)
    e:call("set_OptionTagIndex", 0)
    e:call("set_OptionTagValue", q.tag)
    e:call("turnOffAllQuestTarget")
    e:call("turnOnIsDoneLotSpOffer")
    e:set_field("_IsActive", true)          -- false once the game has tried and failed to place a visit
end

-- game minutes in a real minute (visits start in game minutes and last real minutes)
local function minutes_per_real()
    local data = sdk.get_managed_singleton("app.EnvironmentManager"):get_field("_EnvListData")
    return 1440 / data:get_field("_ONE_DAY_MINUTE")
end

local function plan_visits(tl)
    local now, rate = tl:call("get_AdvancedGameMinute"), minutes_per_real()
    local keys = tl:get_field("_KeyList")
    local open, busy = {}, math.mininteger  -- visits still to hand out; when Teostra's last one ends
    for i = 0, keys:call("get_Count") - 1 do
        local e = keys:call("get_Item", i)
        if e and e:get_type_definition():get_full_name() == VISIT and e:call("get_StageType") == BASIN.stage then
            local start = e:get_field("_ExecMinute")
            local stop = start + e:call("get_StayMinute_Real") * rate
            if e:call("get_EmID") == TEOSTRA then
                busy = math.max(busy, stop)
            elseif stop > now and not e:get_field("_Executed") and not POP_LINKED[e:call("get_PopEmType")] then
                open[#open + 1] = { e = e, i = i, id = e:get_field("_UniqueIndex"), start = start, stop = stop }
            end
        end
    end
    if #open == 0 then return end

    local q, why = quest_target(BASIN)
    if not q then fail("Teostra's quest", why) return end

    -- of the visits due right now, the one that lasts longest; then each next one after the last
    local given, due = 0, nil
    if busy <= now then
        for _, v in ipairs(open) do
            if v.start <= now and (not due or v.stop > due.stop) then due = v end
        end
    end
    if due then due.keep, busy = true, due.stop end
    for _, v in ipairs(open) do
        if not v.keep and v.start > now and v.start >= busy then v.keep, busy = true, v.stop end
    end

    local out = sdk.create_instance("System.Collections.Generic.List`1<System.Int32>")
    out:call(".ctor()")
    for _, v in ipairs(open) do
        if v.keep then
            give_to_teostra(v.e, q)
            given = given + 1
        else
            -- removeKey skips the schedule's first entry, so a visit taken out is also marked as over
            v.e:set_field("_Executed", true)
            v.e:set_field("_IsActive", false)
            out:call("Add", v.id)
        end
    end
    if out:call("get_Count") > 0 then m_remove:call(tl, out, false) end

    -- a visit the game already passed over is tried again
    if due then
        keys = tl:get_field("_KeyList")
        for i = 0, math.min(tl:get_field("_CurrentIndex"), keys:call("get_Count")) - 1 do
            if keys:call("get_Item", i):get_field("_UniqueIndex") == due.id then tl:set_field("_CurrentIndex", i) break end
        end
    end
    F.log("%s: Teostra takes %d of the %d planned visits%s", BASIN.label, given, #open, due and ", one of them now" or "")
end

-- the visit Teostra is on right now in your own field, or nil
local function teostra_visit()
    local env = sdk.get_managed_singleton("app.EnvironmentManager")
    local dir = env and env:get_field("_ExFieldDirector")
    local tl = dir and dir:call("get_ExCurrentStage") == BASIN.stage and dir:get_field("_ScheduleTimeline")
    if not tl then return nil end
    local now, rate = tl:call("get_AdvancedGameMinute"), minutes_per_real()
    local keys = tl:get_field("_KeyList")
    for i = 0, keys:call("get_Count") - 1 do
        local e = keys:call("get_Item", i)
        if e and e:get_type_definition():get_full_name() == VISIT and e:call("get_EmID") == TEOSTRA
            and e:get_field("_IsWorking") and now < e:get_field("_ExecMinute") + e:call("get_StayMinute_Real") * rate then
            return e
        end
    end
    return nil
end

-- keeps Teostra (em, a cEnemyContext) in the region for this many more real minutes, if its visit
-- would end sooner
local function keep_visit(em, minutes)
    local tl = sdk.get_managed_singleton("app.EnvironmentManager"):get_field("_ExFieldDirector"):get_field("_ScheduleTimeline")
    local e = tl:call("findKeyFromUniqueIndex", em:get_field("ExSpawnUniqueIndex"))
    if not e or e:get_type_definition():get_full_name() ~= VISIT then return end
    local rate = minutes_per_real()
    local till = tl:call("get_AdvancedGameMinute") + minutes * rate
    if e:get_field("_ExecMinute") + e:call("get_StayMinute_Real") * rate >= till then return end
    e:set_field("_ExitMinute_StayGuarantee", till)
    e:call("set_EnableStayGuarantee", true)
end

-- update_AdvanceSchedule(real seconds): args[2] is the cExFieldDirector. Runs every frame, right
-- before the game starts the visits that are due; the plan is only redone when the list changed.
local planned = nil             -- the list as it was after the last plan
local retry_at = 0

local function list_stamp(tl)
    local keys = tl:get_field("_KeyList")
    return string.format("%x:%x", keys:get_address(), keys:read_dword(0x1C))    -- List<T>._version
end

local function schedule_pre(args)
    if not F.on then planned = nil return end
    local ok, err = pcall(function()
        local dir = sdk.to_managed_object(args[2])
        if dir:call("get_ExCurrentStage") ~= BASIN.stage then planned = nil return end
        local tl = dir:get_field("_ScheduleTimeline")
        if not tl or list_stamp(tl) == planned or os.clock() < retry_at then return end
        if not own_field() then return end
        plan_visits(tl)
        planned = list_stamp(tl)
    end)
    if not ok then
        retry_at = os.clock() + 10
        fail("Oilwell Basin's schedule", err)
    end
end

---------------------------------------------------------------------------------------------

local function hook(type_name, name, pre, post)
    sdk.hook(method(type_name, name), pre, post)
end

hook("app.EnemyManager", "updateEnemyLayoutTag(app.FieldDef.STAGE)", layout_pre, layout_post)
hook("app.MissionManager", "getEnableMissionBossZakoLayoutData(app.FieldDef.STAGE)", nil,
    quest_answer("the quest's monsters", quest_monsters, function() F.log("%s: the Araketa pack is being placed", EYRIE.label) end))
hook("app.MissionManager", "getEnableMissionAnimalSetTag(app.FieldDef.STAGE)", nil,
    quest_answer("the quest's wildlife", quest_wildlife))
hook("app.ContextLayouter", "<createContextEnemy>g__isCreatablePoint|15_1", point_pre, point_post)
hook("app.cExFieldDirector", "update_AdvanceSchedule", schedule_pre, nil)

-- the monsters as quests; the regions keep their monsters if this part doesn't load
local ok, err = pcall(function()
    require("MapTravelOBT.quests")({ F = F, EYRIE = EYRIE, BASIN = BASIN, VISIT = VISIT, POP_NORMAL = POP_NORMAL,
        fail = fail, method = method, own_field = own_field, quest_target = quest_target, teostra_visit = teostra_visit, keep_visit = keep_visit })
end)
if not ok then fail("quests for these monsters", err) end

return F
