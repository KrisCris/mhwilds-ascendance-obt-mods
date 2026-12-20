-- MapTravelOBT/quests.lua: Map Travel (Ascendance OBT), a REFramework Lua mod for the Monster
-- Hunter Wilds DLC beta. Loaded by MapTravelOBT/field.lua.
--
-- Turns the monsters field.lua adds into a quest, from the map, from the region's overview and by
-- attacking them. In the full game that makes up a quest for the monster, which needs reward lists
-- the beta doesn't have. Here it starts the beta's own quest for that monster, the one the quest
-- counter has. From an attack it starts on the spot, for the monster you are fighting. From the map it
-- starts on the spot too if you are in that region and the monster is there; otherwise it is loaded
-- fresh, the way the quest counter starts it.
--
-- * The game asks whether a monster can be a quest through QuestUtil.isEnableExecute_Instant, with
--   the monster's entry in the region's schedule or, for a map icon, with the monster itself. Both
--   are answered "yes" for these monsters. An attack asks with the monster too.
-- * The game counts the damage you do and, once it is enough, calls MissionManager's
--   startInstantQuestByAttack. Ours does what that function does for a story quest: accept the quest,
--   then depart without loading. The game then looks for a living monster with the target's number from
--   the quest (StoryTargetID), so the one being fought is given that number first.
-- * The quest itself comes from QuestUtil.createActiveQuestData_Instant, answered with the beta's.
-- * Departing without loading, and staying in the field afterwards, is something the game only does for
--   quests it made up itself (INSTANTQUEST). For ours it is told so at the points where it decides:
--   when departing (questDepartInOffline, questDepartAsHost) and at the end (cQuestClear,
--   cQuestResult, isSceneJumpQuestEnd). A completed quest ends like a made-up one. One you abandon or
--   fail ends like a failed quest in a link party: the game puts you at the region's base camp.
-- * The overview lists monsters on three pages: the topics (MapUtil.getRecommendFrameList), the
--   region's events (GUI060102PartsSummary.getSummaryList) and the timeline
--   (GUI060102PartsForcastSummary). Seen from elsewhere, Oilwell Basin's are the base game's
--   monsters, whose files the beta doesn't have, and the new region's are empty. Lines for monsters
--   that aren't there are taken out, and the region's own monster is put first. Only the pages
--   change, never a schedule or a save.
-- * The beta shows a large monster's map icon but switches off picking it (IsCanInteract). It also
--   switches off confirming in the overview, twice: for the whole list when the page is made
--   (setDisableDecide at the end of onSetup) and for each line as it is selected
--   (decideCheckSummaryItem). All of it is switched back on for these monsters only.
-- * The topics write an elder dragon's name inside a text of the full game that the beta doesn't have,
--   so Teostra's line stays without a name. It gets the monster's plain name.
--
-- Only in your own field and outside a quest, like the rest of the mod.

local YES = sdk.to_ptr(1)
local QUEST_FREE = 1            -- app.GUI050000.QUEST_TYPE.FREE: an ordinary quest
local FROM_COUNTER = 0          -- app.cGUIQuestOrderParam.QUEST_START_TYPE.QUEST_COUNTER
local BY_ATTACK = 1             -- the same, DIRECT_ATTACK
local BY_MAP = 2                -- the same, MAP
local MADE_UP = 5               -- app.MissionTypeList.TYPE.INSTANTQUEST: a quest the game made up for a monster in the field
local QUEST_SESSION = 2         -- app.net_session_manager.SESSION_TYPE.QUEST
local LEFT, CLEARED, FAILED = 1, 2, 3       -- app.cQuestDirector.QUEST_END_TYPE: LEAVE, CLEAR, FAILED
local NO_ENTRY = -1             -- the schedule number of a monster that isn't in the schedule
local QUEST_MARGIN = 5          -- minutes Teostra's visit outlasts the quest's time limit, for its start and end
local NO = sdk.to_ptr(0)

-- lines of the overview (app.cGUISummaryViewItem.ITEM_TYPE) that stand for a large monster
local LINE_ENEMY = 1
local LINE_MONSTER = { [LINE_ENEMY] = true, [4] = true, [5] = true, [7] = true, [13] = true }   -- also SP_OFFER, BATTLE_FIELD, BOOST, ELDER_DRAGON
-- the same for the timeline, whose lines are schedule entries
local ENTRY_MONSTER = { ["app.cExFieldEvent_Battlefield"] = true, ["app.cExFieldEvent_EmReward"] = true,
    ["app.cExFieldEvent_SpecialOffer"] = true, ["app.cExFieldEvent_SpOfferMore"] = true }

local function int32(p)
    local v = sdk.to_int64(p) & 0xFFFFFFFF
    return v >= 0x80000000 and v - 0x100000000 or v
end

-- the method that takes exactly these parameters; the game has several with the same name
local function overload(type_name, name, ...)
    local want = { ... }
    for _, m in ipairs(sdk.find_type_definition(type_name):get_methods()) do
        local types = m:get_name() == name and m:get_param_types()
        if types and #types == #want then
            local same = true
            for i, t in ipairs(types) do
                -- a by-reference number counts as the number
                if t:get_full_name():gsub("&$", "") ~= want[i] then same = false end
            end
            if same then return m end
        end
    end
    error(type_name .. "." .. name .. "(" .. table.concat(want, ", ") .. ") not found")
end

return function(X)
    local F, EYRIE, BASIN, VISIT, fail, method = X.F, X.EYRIE, X.BASIN, X.VISIT, X.fail, X.method

    -- the region whose monster this is
    local function region_of(monster, stage)
        for _, r in ipairs({ EYRIE, BASIN }) do
            if monster == r.monster and stage == r.stage then return r end
        end
        return nil
    end

    local function region_at(stage)
        return stage == EYRIE.stage and EYRIE or stage == BASIN.stage and BASIN or nil
    end

    local function entry_region(ptr)
        if sdk.to_int64(ptr) == 0 then return nil end
        local e = sdk.to_managed_object(ptr)
        return region_of(e:call("get_EmID"), e:call("get_StageType"))
    end

    local function current_stage()
        local mf = sdk.get_managed_singleton("app.MasterFieldManager")
        return mf and mf:call("get_CurrentStage")
    end

    -- A monster in your field (cEnemyContext). Only the quest's target counts: of the Araketa pack that
    -- is the leader (role BOSS); the quest lists the other two as extras, not as targets.
    local function is_target(region, em)
        if not region.role then
            local q, why = X.quest_target(region)
            if not q then error(why) end
            region.role = q.role
        end
        return em:call("get_RoleID") == region.role
    end

    local function target_region(em)
        local r = em and region_of(em:call("get_EmID"), current_stage())
        return r and X.own_field() and is_target(r, em) and r or nil
    end

    -- the same for a monster's map icon (cGUIBeaconEM)
    local function icon_region(ptr)
        local holder = sdk.to_managed_object(ptr):call("get_ContextHolder")
        return holder and target_region(holder:call("get_Em"))
    end

    -- false for a monster that is dead, captured or leaving the region
    local function can_be_hunted(em)
        local b = em:call("get_Browser")
        return b ~= nil and b:call("get_IsContextValid") and not b:call("get_IsDie") and not b:call("get_IsCapture")
            and not b:call("get_IsEscape")
    end

    -- the region's target in your field, or nil if it isn't there or can't be hunted
    local function living_target(region)
        if current_stage() ~= region.stage or sdk.get_managed_singleton("app.EnvironmentManager"):call("get_IsExGuest") then return nil end
        local list = sdk.get_managed_singleton("app.EnemyManager"):call("findEnemyContextList_EmID(app.EnemyDef.ID)", region.monster)
        for i = 0, (list and list:get_size() or 0) - 1 do
            local holder = list:get_element(i)
            local em = holder and holder:call("get_Em")
            if em and is_target(region, em) and can_be_hunted(em) then return em end
        end
        return nil
    end

    -- runs get(args) before method m; a result other than nil is used instead of the game's own code
    local function answer(what, m, get)
        sdk.hook(m, function(args)
            if not F.on then return end
            local ok, r = pcall(get, args)
            if not ok then fail(what, r) return end
            if r == nil then return end
            thread.get_hook_storage()["answer"] = r
            return sdk.PreHookResult.SKIP_ORIGINAL
        end, function(retval)
            local r = thread.get_hook_storage()["answer"]
            if r == nil then return retval end
            return r
        end)
    end

    -----------------------------------------------------------------------------------------
    -- Can this monster be a quest?

    -- static: args[2] is the reason (out), args[3] the entry, args[4] the monster if it is asked about one
    answer("quest check", overload("app.QuestUtil", "isEnableExecute_Instant", "System.Int32", VISIT, "app.cEnemyContext",
        "System.Boolean", "System.Single", "System.Boolean", "System.Boolean"), function(args)
        if sdk.to_int64(args[4]) == 0 and entry_region(args[3]) and X.own_field() then return YES end
    end)

    -- the same question for a monster you attack or pick on the map; args[3] is the monster
    answer("quest check for the monster", overload("app.QuestUtil", "isEnableExecute_Instant", "System.Int32", "app.cEnemyContext",
        "System.Boolean", "System.Boolean"), function(args)
        if sdk.to_int64(args[3]) == 0 then return nil end
        local em = sdk.to_managed_object(args[3])
        if target_region(em) and can_be_hunted(em) then return YES end
    end)

    local icon = false          -- the map is asking about the icon of one of these monsters
    sdk.hook(method("app.cGUIBeaconEM", "getMapInteractInfo"), function(args)
        icon = false
        if not F.on then return end
        local ok, r = pcall(icon_region, args[2])
        if not ok then fail("map icon", r) return end
        icon = r ~= nil
    end, function(retval)
        local ours = icon
        icon = false
        if ours and sdk.to_int64(retval) ~= 0 then
            local ok, err = pcall(function() sdk.to_managed_object(retval):set_field("IsCanInteract", true) end)
            if not ok then fail("map icon", err) end
        end
        return retval
    end)

    -- Picking the icon opens the region's overview, where the monster is the first line. The page the
    -- full game opens needs an entry in the schedule, which the Araketa don't have.
    sdk.hook(method("app.cGUIBeaconEM", "onInteract"), function(args)
        if not F.on then return end
        local ok, r = pcall(function()
            if not icon_region(args[2]) then return false end
            local map = sdk.get_managed_singleton("app.GUIManager"):call("get_MAP3D"):call("get_GUIFront")
            map:call("get_OtherInput"):call("openSummary")
            return true
        end)
        if not ok then fail("map icon", r) return end
        if r then return sdk.PreHookResult.SKIP_ORIGINAL end
    end, nil)

    -- The overview also asks whether quests can be started from the field at all
    -- (isEnableExQuestStart). The story can forbid that while one of its own missions is open, which
    -- says nothing about the beta's quests, so in these two regions, and while looking at one of them
    -- from elsewhere, the check sees no open mission.
    -- It still refuses during a quest and for a guest in a link party.
    local asking, told = false, false
    local viewed = nil          -- the region whose topics the game listed last
    sdk.hook(method("app.QuestUtil", "isEnableExQuestStart"), function(args)
        asking = false
        if not F.on or sdk.to_int64(args[3]) ~= 0 then return end     -- args[3]: the monster, if asked about one
        local ok, r = pcall(function()
            return (viewed or region_at(current_stage())) ~= nil and X.own_field()
        end)
        if ok then asking = r else fail("quest check for the region", r) end
    end, function(retval)
        asking = false
        return retval
    end)

    sdk.hook(method("app.MissionManager", "getEnableMainMissionID"), nil, function(retval)
        if not asking then return retval end
        local mission = int32(retval)
        if mission ~= -1 and not told then
            told = true
            F.log("the story's mission %d is open; quests from the map ignore it", mission)
        end
        return sdk.to_ptr(-1)
    end)

    -----------------------------------------------------------------------------------------
    -- The quest

    local function quest_data(region)
        local data = sdk.get_managed_singleton("app.MissionManager"):call("getQuestData(app.MissionIDList.ID)", region.mission)
        if not data then error("not found") end
        return data
    end

    -- Made anew each time, as the game does; add_ref keeps the quest from being freed before the game
    -- holds it. Only asked for when a quest is picked or started, so that is little.
    local function new_quest(data)
        local quest = sdk.create_instance("app.cActiveQuestData", true)
        quest:add_ref()
        quest:call(".ctor(app.user_data.QuestData, System.Boolean)", data, false)
        return quest
    end

    -- static: args[2] is the entry
    answer("the beta's quest", overload("app.QuestUtil", "createActiveQuestData_Instant", VISIT, "app.FieldDef.STAGE",
        "System.Boolean"), function(args)
        local region = entry_region(args[2])
        if not region then return nil end
        region.quest = new_quest(quest_data(region))
        return sdk.to_ptr(region.quest:get_address())
    end)

    local spot = nil            -- the quest that was started on the spot last (cActiveQuestData)

    local function same(a, b) return a ~= nil and b ~= nil and a:get_address() == b:get_address() end

    local function quest_director()
        return sdk.get_managed_singleton("app.MissionManager"):get_field("_QuestDirector")
    end

    -- makes monster em the one the region's quest looks for, and keeps it there while the quest can last
    local function set_target(region, em, data)
        local target = data:call("get_ClearCondition"):get_field("_TargetInfoArray"):get_element(0)
        em:set_field("StoryTargetID", target:call("get_EmTargetID"))
        -- the game keeps the target of a quest it made up itself from leaving; this isn't one
        if region == BASIN then X.keep_visit(em, data:call("get_TimeLimit") + QUEST_MARGIN) end
    end

    -- Starts the region's quest on the spot, with monster em as its target.
    local function start_here(region, em)
        local data = quest_data(region)
        set_target(region, em, data)
        local quest = new_quest(data)
        local director = quest_director()
        director:call("acceptQuest", quest, nil, false, false, false)
        if not director:call("get_IsActiveQuest") then error("not accepted") end
        quest:call("get_AcceptArg"):set_field("StartType", BY_ATTACK)
        spot = quest
        director:call("goQuest", true, false, false, false, false)      -- true: without loading
    end

    -- args[3] is the monster. The game's own code never runs for these, also not when this fails: it
    -- would make up a quest without rewards.
    answer("attack", method("app.MissionManager", "startInstantQuestByAttack"), function(args)
        if sdk.to_int64(args[3]) == 0 then return nil end
        local em = sdk.to_managed_object(args[3])
        local region = target_region(em)
        if not region then return nil end
        local ok, err = pcall(start_here, region, em)
        if ok then F.log("%s: attacking started the beta's quest for %s", region.label, region.monster_label)
        else fail("the beta's quest, from an attack", err) end
        return YES
    end)

    -- The order as the map fills it in is for a made-up quest that begins on the spot. Ours gets what
    -- the quest counter fills in. static: args[2] is the order (cGUIQuestOrderParam)
    sdk.hook(method("app.GUIFlowQuestCounter", "start"), function(args)
        if not F.on or sdk.to_int64(args[2]) == 0 then return end
        local ok, err = pcall(function()
            local order = sdk.to_managed_object(args[2])
            local quest = order:get_field("ActiveQuestData")
            if not quest then return end
            for _, r in ipairs({ EYRIE, BASIN }) do
                if r.quest and r.quest:get_address() == quest:get_address() then
                    order:set_field("QuestType", QUEST_FREE)
                    order:set_field("QuestStartType", FROM_COUNTER)
                    order:set_field("IsSeamlessStartSameStage", false)
                    r.ordered = r.quest
                    F.log("%s: the beta's quest for %s was chosen on the map", r.label, r.monster_label)
                end
            end
        end)
        if not ok then fail("quest order", err) end
    end, nil)

    -- the region whose quest this is, if it was picked on the map
    local function quest_region(quest)
        for _, r in ipairs({ EYRIE, BASIN }) do
            if same(r.ordered, quest) then return r end
        end
        return nil
    end

    -- The order's window offers a camp to start from, except for a quest that begins on the spot.
    answer("quest window", method("app.cGUIQuestOrderParam", "get_IsSameStageDeclaration"), function(args)
        local region = quest_region(sdk.to_managed_object(args[2]):get_field("ActiveQuestData"))
        if region and living_target(region) then return YES end
    end)

    -- Departing. The game starts on the spot if the quest is one it made up and you are in its region,
    -- so ours passes for one while that is checked. goQuest, which does the starting, sees what it is.
    local passing = nil         -- the quest and its own type, meanwhile
    local function restore_type()
        if not passing then return end
        passing.quest:set_field("_MissionType", passing.kind)
        passing = nil
    end

    local function depart()
        local quest = quest_director():get_field("_QuestData")
        local region = quest_region(quest)
        if not region or current_stage() ~= region.stage then return end
        -- others who joined the quest before it starts have to be brought there, so it is loaded
        if sdk.get_managed_singleton("app.NetworkManager"):call("get_SessionService"):call("getEnableMemberNum", QUEST_SESSION) > 1 then
            F.log("%s: others joined the quest, so it is loaded", region.label)
            return
        end
        local em = living_target(region)
        if not em then F.log("%s: %s isn't there, so the quest is loaded", region.label, region.monster_label) return end
        set_target(region, em, quest_data(region))
        quest:call("get_AcceptArg"):set_field("StartType", BY_MAP)
        passing = { quest = quest, kind = quest:get_field("_MissionType") }
        quest:set_field("_MissionType", MADE_UP)
        spot = quest
        F.log("%s: the beta's quest for %s starts on the spot", region.label, region.monster_label)
    end

    for _, name in ipairs({ "questDepartInOffline", "questDepartAsHost" }) do
        sdk.hook(method("app.GUIUtilApp.QuestUtil", name), function()
            if not F.on then return end
            local ok, err = pcall(depart)
            if not ok then restore_type() fail("departing", err) end
        end, function(retval)
            restore_type()
            return retval
        end)
    end

    -- args[3]: without loading. A quest that is loaded after all, such as a retry, also ends that way.
    sdk.hook(method("app.cQuestDirector", "goQuest"), function(args)
        restore_type()
        if sdk.to_int64(args[3]) & 0xFF == 0 then spot = nil end
    end, nil)

    -----------------------------------------------------------------------------------------
    -- The end of a quest that started on the spot. These don't ask whether the mod is still switched
    -- on: the quest has to end the way it began. Each step (cQuestFlowPartsBase) knows its quest
    -- director and the quest's state (cQuestFlowParam).

    local function at_end(type_name, pre, post)
        sdk.hook(method(type_name, "enter"), function(args)
            if not spot then return end
            local ok, err = pcall(function()
                local step = sdk.to_managed_object(args[2])
                if not same(step:call("get_Owner"):get_field("_QuestData"), spot) then return end
                if pre then pre(step:call("get_Param")) end
                thread.get_hook_storage()["step"] = step
            end)
            if not ok then fail("the quest's end", err) end
        end, function(retval)
            local step = thread.get_hook_storage()["step"]
            if step and post then
                local ok, err = pcall(function() post(step:call("get_Param")) end)
                if not ok then fail("the quest's end", err) end
            end
            return retval
        end)
    end

    -- completed: the results come up in the field, without the black screen before a load
    at_end("app.cQuestClear", nil, function(param) param:set_field("IsResultSeamless", true) end)

    -- abandoned or failed: the game takes you to the base camp here if this is set
    at_end("app.cQuestResult", function(param)
        local how = param:get_field("QuestEndType")
        if how == LEFT or how == FAILED then param:set_field("IsFailedInPartySync", true) end
    end, nil)

    -- Does the quest's end load another place? Only "no" if the steps above prepared for it, because
    -- otherwise the screen would stay black. args[2] is the quest director.
    sdk.hook(method("app.cQuestDirector", "isSceneJumpQuestEnd"), function(args)
        if spot then thread.get_hook_storage()["director"] = sdk.to_managed_object(args[2]) end
    end, function(retval)
        local director = thread.get_hook_storage()["director"]
        if not director or sdk.to_int64(retval) & 0xFF == 0 then return retval end
        local ok, stay = pcall(function()
            if not same(director:get_field("_QuestData"), spot) or director:get_field("IsInvitePartyLinkSyncAccept") then return false end
            local param = director:call("get_Param")
            local how = param:get_field("QuestEndType")
            if how == CLEARED then return param:get_field("IsResultSeamless") end
            return (how == LEFT or how == FAILED) and param:get_field("IsFailedInPartySync")
        end)
        if not ok then fail("the quest's end", stay) return retval end
        return stay and NO or retval
    end)

    -----------------------------------------------------------------------------------------
    -- The overview

    local function create(type_name)
        local o = sdk.create_instance(type_name, true)
        return o:add_ref()
    end

    -- The region's monster as a schedule entry, with the quest's own values, for when there is no
    -- entry of its own. It is only shown, never put in a schedule.
    local function make_entry(region)
        local q, why = X.quest_target(region)
        if not q then error(why) end
        local e = create(VISIT)
        e:call(".ctor()")
        -- the pack's monsters have the same number, so the line finds them on the map
        e:set_field("_UniqueIndex", NO_ENTRY)
        e:set_field("_IsWorking", true)
        e:call("set_EmID", region.monster)
        e:call("set_StageType", region.stage)
        e:call("set_DifficultyHash", q.difficulty)
        e:call("set_RouteHash", q.route)
        e:call("set_AreaNo", q.area)
        e:call("set_RoleID", q.role)
        e:call("set_LegendaryID", q.legendary)
        e:call("set_PopEmType", X.POP_NORMAL)
        e:call("set_OptionTagIndex", 0)
        e:call("set_OptionTagValue", q.tag)
        return e
    end

    -- The region's line (app.cGUISummaryViewItemEnemy), for Teostra's current visit if there is one.
    -- Made once for each entry. The game doesn't count what is in a list it is still filling, so every
    -- use adds a reference, which keeps the line from being freed while the game has it.
    local function region_line(region)
        local e = region == BASIN and X.teostra_visit() or nil
        if not e then
            region.entry = region.entry or make_entry(region)
            e = region.entry
        end
        if not region.line or region.line_for ~= e:get_address() then
            local rewards = create("app.cExEnemyRewardItemInfo")    -- no extra rewards
            rewards:call(".ctor()")
            local line = create("app.cGUISummaryViewItemEnemy")
            line:call(".ctor(app.cExFieldEvent_PopEnemy, app.cExEnemyRewardItemInfo)", e, rewards)
            region.line, region.line_for = line, e:get_address()
        end
        return region.line:add_ref()
    end

    -- takes the lines of monsters that aren't there out of a page's list, and puts the region's own first
    local function fix_lines(region, list)
        local keep, ours = {}, false
        local n = list:call("get_Count")
        for i = 0, n - 1 do
            local item = list:call("get_Item", i)
            local kind = item and item:call("get_Type")
            local own = false
            if kind == LINE_ENEMY then
                local e = item:call("get_PopEm")
                own = e ~= nil and region_of(e:call("get_EmID"), region.stage) ~= nil
            end
            ours = ours or own
            if item and (own or not LINE_MONSTER[kind]) then keep[#keep + 1] = item end
        end
        if ours and #keep == n then return end
        if not ours then table.insert(keep, 1, region_line(region)) end     -- before the list is touched
        list:call("Clear")
        for _, item in ipairs(keep) do list:call("Add", item) end
    end

    -- fixes the list method m returns; find(args) is the region the list is for, if it is one of ours
    local function fix_list(what, m, find)
        sdk.hook(m, function(args)
            if not F.on then return end
            local ok, r = pcall(find, args)
            if ok then thread.get_hook_storage()["region"] = r else fail(what, r) end
        end, function(retval)
            local region = thread.get_hook_storage()["region"]
            if not region or sdk.to_int64(retval) == 0 then return retval end
            local ok, err = pcall(function()
                if X.own_field() then fix_lines(region, sdk.to_managed_object(retval)) end
            end)
            if not ok then fail(what, err) end
            return retval
        end)
    end

    -- the region a page of the overview shows; nil when it shows a quest's
    local function page_region(args)
        local page = sdk.to_managed_object(args[2])
        if page:call("isQuestDataBase") then return nil end
        return region_at(page:call("get__MyOwner"):call("get_TargetStage"))
    end

    -- Asked each time a line is selected: can it be confirmed? The beta's answer is always no, and its
    -- list ignores clicks on top of that. args[2] is the page, args[3] the line. The timeline passes a
    -- line that only exists during the call, so that page is left alone.
    sdk.hook(overload("app.cGUIPartsGUI060102PageSummaryBase", "decideCheckSummaryItem", "app.cGUISummaryViewItem"),
        function(args)
            local ok, page, region = pcall(function()
                local page = sdk.to_managed_object(args[2])
                if page:get_type_definition():get_full_name() ~= "app.GUI060102PartsSummary" then return nil end
                if not F.on then return page end
                local line = sdk.to_managed_object(args[3])
                local e = line:call("get_Type") == LINE_ENEMY and line:call("get_PopEm")
                local region = e and region_of(e:call("get_EmID"), e:call("get_StageType"))
                return page, region and X.own_field() and region or nil
            end)
            local st = thread.get_hook_storage()
            if ok then st["page"], st["region"] = page, region else fail("the overview's line", page) end
        end, function(retval)
            local st = thread.get_hook_storage()
            local page, region = st["page"], st["region"]
            if page then
                local ok, err = pcall(function()
                    local list, locked = page:get_field("_CtrlEvent"), region == nil
                    if list:call("isDisableDecide") ~= locked then list:call("setDisableDecide", locked) end
                    if not region then return end
                    page:call("get__MyOwner"):call("setEnableDecideInput", true)
                    if not region.told_line then
                        region.told_line = true
                        F.log("%s: the overview's line for %s can be picked", region.label, region.monster_label)
                    end
                end)
                if not ok then fail("the overview's line", err) end
            end
            return retval
        end)

    -- only for the log: a click that got through
    sdk.hook(sdk.find_type_definition("app.GUI060102PartsSummary"):get_method("callbackDecide"), function()
        if F.on then F.log("a line of the overview was picked") end
    end)

    -- A topic's line is being filled in; args[4] is the line. The text setter below is only called there
    -- for an elder dragon's name: args[3] is the text element.
    -- On its own, so that a problem with the name leaves the quests alone.
    local named, why = pcall(function()
        local naming = nil
        local m_name = method("app.EnemyDef", "NameString(app.EnemyDef.ID, app.EnemyDef.ROLE_ID, app.EnemyDef.LEGENDARY_ID)")
        sdk.hook(method("app.GUI060102PartsSummary", "updateFluentItemRecommend_Enemy"), function(args)
            naming = nil
            if not F.on or sdk.to_int64(args[4]) == 0 then return end
            local ok, r = pcall(function()
                local line = sdk.to_managed_object(args[4])
                local e = line:call("get_Type") == LINE_ENEMY and line:call("get_PopEm")
                return e and region_of(e:call("get_EmID"), e:call("get_StageType")) and { entry = e } or nil
            end)
            if ok then naming = r else fail("the monster's name", r) end
        end, function(retval)
            local n = naming
            naming = nil
            if n and n.text then
                local ok, err = pcall(function()
                    local e, text = n.entry, sdk.to_managed_object(n.text)
                    local name = m_name:call(nil, e:call("get_EmID"), e:call("get_RoleID"), e:call("get_LegendaryID"))
                    local shown = text:call("get_Message")
                    if name and not (shown and shown:find(name, 1, true)) then text:call("set_Message", name) end
                end)
                if not ok then fail("the monster's name", err) end
            end
            return retval
        end)

        sdk.hook(overload("app.GUIBaseApp", "setMessageApp", "via.gui.Text", "System.Guid", "System.String",
            "System.Func`2<System.String,System.String>"), function(args)
            if naming then naming.text = args[3] end
        end, nil)
    end)
    if not named then fail("the monster's name", why) end

    -- the topics; static: args[2] is the stage
    fix_list("the overview's topics", overload("app.GUIUtilApp.MapUtil", "getRecommendFrameList", "app.FieldDef.STAGE",
        "System.Boolean", "System.Boolean"), function(args)
        viewed = region_at(int32(args[2]))
        return viewed
    end)

    -- the events: from the region you are in, and from its saved state when you are elsewhere
    for _, from in ipairs({ "app.FieldDef.STAGE", "app.cExFieldScheduleExportData" }) do
        fix_list("the overview's events", overload("app.GUI060102PartsSummary", "getSummaryList", from, "System.Boolean"), page_region)
    end

    -- The timeline leaves out what isExistTimeRange says is not in its range; static: args[2] is the entry.
    local timeline = nil
    sdk.hook(method("app.GUI060102PartsForcastSummary", "initEventList"), function(args)
        timeline = nil
        if not F.on then return end
        local ok, r = pcall(function() return X.own_field() and page_region(args) or nil end)
        if ok then timeline = r else fail("the overview's timeline", r) end
    end, function(retval)
        timeline = nil
        return retval
    end)

    sdk.hook(method("app.ExFieldUtil", "isExistTimeRange"), function(args)
        if not timeline or sdk.to_int64(args[2]) == 0 then return end
        local ok, drop = pcall(function()
            local e = sdk.to_managed_object(args[2])
            local kind = e:get_type_definition():get_full_name()
            return ENTRY_MONSTER[kind] or kind == VISIT and e:call("get_EmID") ~= timeline.monster
        end)
        if not ok then fail("the overview's timeline", drop) return end
        if drop then
            thread.get_hook_storage()["drop"] = true
            return sdk.PreHookResult.SKIP_ORIGINAL
        end
    end, function(retval)
        if thread.get_hook_storage()["drop"] then return NO end
        return retval
    end)
end
