-- SmithyUnlockedOBT/progress.lua: "the full game's progress" in Smithy Unlocked (Ascendance OBT).
-- Loaded with require("SmithyUnlockedOBT.progress"); SmithyUnlockedOBT/unlock.lua draws it.
--
-- A hunter started in the beta has none of the full game's story: no story flags, a few missions
-- cleared and hunter rank 1. Much of the smithy waits for that story (the later columns of the
-- weapon trees, rarer armor and Palico gear, most of the smithy menu and its Back), and a hunter
-- imported from the full game has all of it. This writes the full game's progress into the hunter
-- that is loaded (app.savedata.cUserSaveParam from SaveDataManager.getCurrentUserSaveData):
--   - every story flag of the full game on (_Story._StoryFlag),
--   - every mission of the full game cleared, and its quest too (_Mission._MissionClearFlag and
--     _QuestClearFlag),
--   - enough hunter points for hunter rank 100 (_BasicData.HunterPoint, the highest rank any unlock
--     in the game's data asks for), if the hunter has fewer,
-- then has the game redo its story unlocks from that (MissionManager.updateSaveStoryPackageFlag)
-- and the hunter rank from the points (cSaveDataHelper_CommonParam.updateHunterRank), so both show
-- at once. It only adds: nothing is turned off, and points are only raised. The changes are in
-- memory until the game saves.
--
-- It leaves alone what the beta adds: the master rank story's flags and missions, and the story
-- flags of features new in the beta. With those set, the game uploads the hunter's My House when it
-- logs in, the beta's servers answer "Not Found" and the game shows error ES_500. Master rank stays
-- as it is. Which flags and missions are the beta's: the names the full game's executable doesn't
-- have (both games as of December 2026), listed below.
--
-- When: with "auto" on (the default), the first time the smith is talked to on a hunter that lacks
-- any of it (SmithyUnlockedOBT/unlock.lua calls P.auto_apply before it opens the smithy menu), and
-- otherwise when the button is pressed. Not as a new hunter is made: the beta's opening plays with
-- the beta's own progress, and by the time you reach the smith it is over.

local U = require("SmithyUnlockedOBT.ui")
local C, para, em = U.C, U.para, U.em

local P = { auto = true, confirm = false, done = nil, err = nil }

-- the beta's own missions: the master rank story (MISSION_4_30 and on; MISSION_4_19..29 are in the
-- full game) and two new mission groups
local function beta_mission(name)
    local n = name:match("^MISSION_4_(%d+)$")
    if n then return tonumber(n) >= 30 end
    return name:find("^MISSION_81%d%d%d%d$") ~= nil or name:find("^MISSION_82%d%d%d%d$") ~= nil
end

-- the beta's own story flags: the master rank story (MsM, MsE) and new features
local BETA_FLAG_PREFIX = { "MsM", "MsE", "MSE", "HOUSE_", "FIELDSURVAY_", "ANIMALPARK", "PUGEE_COS_" }
local BETA_FLAG = { MEAL_10 = true, Ms410000_00 = true, Ms410001_00 = true, Ms532030_00 = true,
    Ms532030_01 = true, Ms533010_00 = true, Ms533010_01 = true, GIMMICK_00 = true, FACILITY_00 = true,
    READED_BG = true,
    -- not progress: "none", and a flag that turns a mission off
    STORY_FLAG_NONE = true, STORY_FLAG_DESABLE_Ms99999 = true }
local function beta_flag(name)
    if BETA_FLAG[name] then return true end
    for _, p in ipairs(BETA_FLAG_PREFIX) do
        if name:sub(1, #p) == p then return true end
    end
    return false
end

local HR_TARGET = 100


-- the full game's story flag and mission IDs (values of the game's enums), found once
local ids = nil
local function enum_values(type_name, keep)
    local out = {}
    local td = sdk.find_type_definition(type_name)
    for _, f in ipairs(td:get_fields()) do
        if f:is_static() then
            local v = f:get_data(nil)
            if type(v) == "number" and v >= 0 and keep(f:get_name()) then out[#out + 1] = v end
        end
    end
    table.sort(out)
    return out
end
local function full_game_ids()
    if ids then return ids end
    ids = {
        flags = enum_values("app.StoryFlagList.STORY_FLAG_TYPE", function(n) return not beta_flag(n) end),
        missions = enum_values("app.MissionIDList.ID",
            function(n) return n ~= "MAX" and n ~= "INVALID" and not beta_mission(n) end),
    }
    return ids
end

-- the loaded hunter's save data, or nil at the title screen
local function hunter()
    local pm = sdk.get_managed_singleton("app.PlayerManager")
    if not pm or not pm:call("getMasterPlayer") then return nil end
    local sdm = sdk.get_managed_singleton("app.SaveDataManager")
    if not sdm or sdm:call("get_IsSaveLoadFlowRunning") then return nil end
    return sdm:call("getCurrentUserSaveData")
end

local function need_points()
    local m = sdk.find_type_definition("app.BasicParamUtil"):get_method("getNeedHunterPoint")
    local ok, v = pcall(m.call, m, nil, HR_TARGET)
    return (ok and type(v) == "number" and v > 0) and v or 178670
end

local function parts(u)
    local story, mission = u:get_field("_Story"), u:get_field("_Mission")
    return story:get_field("_StoryFlag"), mission:get_field("_MissionClearFlag"),
        mission:get_field("_QuestClearFlag"), u:get_field("_BasicData")
end

-- what the hunter lacks: { flags = n, missions = n, points = n or nil }
local function missing(u)
    local I = full_game_ids()
    local flags, clears, quests, basic = parts(u)
    local r = { flags = 0, missions = 0 }
    for _, v in ipairs(I.flags) do
        if not flags:call("isOn(System.Int32)", v) then r.flags = r.flags + 1 end
    end
    for _, v in ipairs(I.missions) do
        if not clears:call("isOn(System.Int32)", v) or not quests:call("isOn(System.Int32)", v) then
            r.missions = r.missions + 1
        end
    end
    local have, need = basic:get_field("HunterPoint"):call("decode"), need_points()
    if have < need then r.points = need end
    return r
end

local function apply(L)
    local u = hunter()
    if not u then error("no hunter is loaded") end
    local I = full_game_ids()
    local flags, clears, quests, basic = parts(u)
    local nf, nm = 0, 0
    for _, v in ipairs(I.flags) do
        if not flags:call("isOn(System.Int32)", v) then flags:call("on(System.Int32)", v); nf = nf + 1 end
    end
    for _, v in ipairs(I.missions) do
        local a, b = clears:call("isOn(System.Int32)", v), quests:call("isOn(System.Int32)", v)
        if not a then clears:call("on(System.Int32)", v) end
        if not b then quests:call("on(System.Int32)", v) end
        if not (a and b) then nm = nm + 1 end
    end
    -- HunterPoint is a value type (via.rds.Mandrake): change the copy, then store it back
    local hp = basic:get_field("HunterPoint")
    local before, need = hp:call("decode"), need_points()
    if before < need then
        hp:call("encode(System.Int64)", need)
        basic:set_field("HunterPoint", hp)
    end
    sdk.get_managed_singleton("app.MissionManager"):call("updateSaveStoryPackageFlag")
    local sdm = sdk.get_managed_singleton("app.SaveDataManager")
    local helper = sdm and sdm:call("get_Helper")
    local common = helper and helper:call("get_CommonParam")
    if common then pcall(common.call, common, "updateHunterRank") end
    local hr = sdk.find_type_definition("app.BasicParamUtil"):get_method("getHunterRank")
    local okr, rank = pcall(hr.call, hr, nil)
    L("full game progress: %d story flags and %d missions added, hunter points %d -> %d, hunter rank now %s",
        nf, nm, before, basic:get_field("HunterPoint"):call("decode"), okr and tostring(rank) or "?")
    return { flags = nf, missions = nm, rank = okr and rank or nil, hunter = u:get_address() }
end

-- called by unlock.lua just before it opens the smithy menu
function P.auto_apply(L)
    if not P.auto then return end
    local okh, u = pcall(hunter)
    if not okh or not u then return end
    local ok, r = pcall(missing, u)
    if not ok or (r.flags == 0 and r.missions == 0 and not r.points) then return end
    local oka, res = pcall(apply, L)
    if oka then P.done = res else P.err = tostring(res); L("full game progress: %s", P.err) end
end

local cache, cache_at = nil, -10
function P.draw(L, on_auto)
    local ch, v = imgui.checkbox("Give the hunter the full game's progress##auto_progress", P.auto)
    if ch then P.auto = v; if on_auto then on_auto(v) end end
    imgui.indent(em() * 1.8)
    para("A hunter started in the beta has none of the full game's story, so much of the smithy stays locked: the later columns of the weapon trees, rarer armor and Palico gear, most of the smithy menu. A hunter imported from the full game has it all. When you first talk to the smith, this marks the full game's story, missions and quests as done and raises your hunter rank to 100, if the hunter lacks any of it. The beta's master rank story stays where it is. It becomes part of the hunter's save when the game saves.", C.muted)
    local now = os.clock()
    if now - cache_at > 2 then
        cache_at = now
        local okh, u = pcall(hunter)
        if okh and u then
            if P.done and P.done.hunter ~= u:get_address() then P.done = nil end
            local ok, r = pcall(missing, u)
            cache = ok and r or { err = tostring(r) }
        else
            cache = nil
            P.done, P.confirm = nil, false   -- back at the title screen: the next hunter starts fresh
        end
    end
    if P.err then para("Error: " .. P.err, C.err) end
    if P.done then
        para("Added to this hunter" .. (P.done.rank and (" (hunter rank " .. tostring(P.done.rank) .. " now)") or "") .. ". If something still looks locked, save the game, go back to the title screen and load the hunter again.", C.ok)
    elseif not cache then
        para("Load a hunter to use this.", C.warn)
    elseif cache.err then
        para("Can't read this hunter's progress: " .. cache.err, C.err)
    elseif cache.flags == 0 and cache.missions == 0 and not cache.points then
        para("This hunter already has the full game's progress.", C.ok)
    else
        local lack = {}
        if cache.missions > 0 then lack[#lack + 1] = cache.missions .. " missions" end
        if cache.flags > 0 then lack[#lack + 1] = cache.flags .. " story steps" end
        if cache.points then lack[#lack + 1] = "hunter rank " .. HR_TARGET end
        para("This hunter doesn't have " .. table.concat(lack, ", ") .. " of the full game.", C.muted)
        if P.auto then
            para("It's added when you talk to the smith, or now:", C.muted)
        end
        if not P.confirm then
            if imgui.button("Add it now##base_progress") then P.confirm = true end
        else
            para("This becomes part of the hunter's save the next time the game saves, and can't be taken back after that.", C.warn)
            if imgui.button("Add it##base_progress_yes") then
                P.confirm, P.err = false, nil
                local ok, r = pcall(apply, L)
                if ok then P.done = r else P.err = tostring(r) end
                cache_at = -10
            end
            imgui.same_line()
            if imgui.button("Cancel##base_progress_no") then P.confirm = false end
        end
    end
    imgui.unindent(em() * 1.8)
end

return P
