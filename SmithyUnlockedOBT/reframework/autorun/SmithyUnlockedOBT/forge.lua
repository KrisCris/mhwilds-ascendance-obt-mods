-- Smithy Unlocked (Ascendance OBT): smithy data fixes. Loaded by SmithyUnlockedOBT/unlock.lua,
-- which calls sync() while the smithy is on and restore_all() when it is turned off or scripts reset.
--
-- Weapon trees: the beta ships the full game's weapon trees but not the weapons and recipes of
-- many of their slots. The forge screen (app.GUI080101.setDispWeaponType) builds an
-- app.EquipDef.WeaponRecipeInfo for every slot whose _WeaponID isn't -1 and reads its recipe
-- without checking it, so opening a weapon tree crashes the game. Each slot is checked here with
-- that same constructor; a slot the game can't build gets _WeaponID -1, which the screen skips.
--
-- Master rank demo gear (optional): the beta's master rank weapons (one per weapon type) and
-- armor (five EX series) have no recipes, so they can't be forged; a hunter imported from the
-- full game doesn't have them. With this on, each demo weapon gets a free recipe and an empty
-- slot at the end of its weapon tree's first row with room (it's forged directly, not upgraded),
-- and each demo armor piece gets a free recipe, so it shows on the forge's master rank tab. Their
-- price is set to 0.
--
-- Free forging (optional): every smithy recipe (weapons, armor, Palico gear, kinsects, armor
-- special upgrades) loses its materials, and what the smithy charges becomes 0: weapon prices
-- (app.user_data.WeaponData.cData._Price), armor and Palico gear series prices, and armor
-- upgrade costs. A recipe's unlock conditions stay as they are.
--
-- All of it changes game data in memory only and keeps the original values to put back.

local F = { status = nil }

local WEAPON_TYPES = { "LongSword", "ShortSword", "TwinSword", "Tachi", "Hammer", "Whistle", "Lance",
    "GunLance", "SlashAxe", "ChargeAxe", "Rod", "Bow", "HeavyBowgun", "LightBowgun" }
local CREATE = 0                    -- app.EquipDef.ProcessingMode.CREATE
local RECIPE_NO_BASE = 900000       -- recipe numbers for the added recipes, clear of the game's own

local m_tree = sdk.find_type_definition("app.WeaponUtil"):get_method("getWeaponTree(app.WeaponDef.TYPE)")
local m_armor_recipe = sdk.find_type_definition("app.EquipUtil"):get_method("getRecipeData(app.user_data.ArmorData.cData)")
local m_msg = sdk.find_type_definition("via.gui.message"):get_method("get(System.Guid)")
local m_info_ctor = sdk.find_type_definition("app.EquipDef.WeaponRecipeInfo")
    :get_method(".ctor(app.user_data.WeaponTree.cWeaponTree, app.WeaponDef.TYPE, System.Boolean)")

-- what this module changed, to put back
local st = { eds = nil, hidden = {}, gear = nil, free = nil }
-- hidden: list of { node, id }
-- gear: { fields = { {obj, field, orig} }, weapons = n, armor = n }
-- free: { fields = { {obj, field, orig} }, recipes = n, prices = n }

local function equip_data()
    local vdm = sdk.get_managed_singleton("app.VariousDataManager")
    local s = vdm and vdm:get_field("_Setting")
    return s and s:get_field("_EquipDatas")
end

-- the forge screen's own view of a tree slot
local function slot_info(node, ty)
    local info = sdk.create_instance("app.EquipDef.WeaponRecipeInfo", true)
    if not info then return nil end
    local ok = pcall(m_info_ctor.call, m_info_ctor, info, node, ty, false)
    if not ok or not info:get_field("_WeaponRecipeData") or not info:get_field("_WeaponData") then return nil end
    return info
end

local function tree_nodes(ty)
    local ok, tree = pcall(m_tree.call, m_tree, nil, ty)
    local list = ok and tree and tree:get_field("_WeaponTreeList")
    return list
end

local function message(guid)
    local ok, s = pcall(m_msg.call, m_msg, nil, guid)
    return ok and s or nil
end

local function value_of(v)
    if type(v) == "userdata" then
        local ok, x = pcall(v.get_field, v, "_Value")
        if ok then return x end
    end
    return v
end

---------------------------------------------------------------------------------------------
-- Weapon trees

local function hide_broken_slots()
    local n = 0
    for ty = 0, #WEAPON_TYPES - 1 do
        local list = tree_nodes(ty)
        for i = 0, (list and list:get_size() or 0) - 1 do
            local node = list:get_element(i)
            local id = node:get_field("_WeaponID")
            if id ~= -1 and not slot_info(node, ty) then
                node:add_ref()
                st.hidden[#st.hidden + 1] = { node = node, id = id, ty = ty }
                node:set_field("_WeaponID", -1)
                n = n + 1
            end
        end
    end
    return n
end

local function restore_slots()
    for _, h in ipairs(st.hidden) do
        if not h.used and sdk.is_managed_object(h.node) then h.node:set_field("_WeaponID", h.id) end
    end
    st.hidden = {}
end

---------------------------------------------------------------------------------------------
-- Master rank demo gear

-- keeps a field's value to put back; an object taken out of the game's data is held with
-- add_ref so it stays alive until then
local function remember_in(list, obj, field)
    local o = obj:get_field(field)
    if type(o) == "userdata" and o.add_ref then o:add_ref() end
    list[#list + 1] = { obj = obj, field = field, orig = o }
end

local function put_back(list)
    for i = #list, 1, -1 do
        local f = list[i]
        if sdk.is_managed_object(f.obj) then f.obj:set_field(f.field, f.orig) end
    end
end

local function remember(obj, field) remember_in(st.gear.fields, obj, field) end

-- a copy of a recipe row with fresh, empty material lists (the copy must not share the
-- template's arrays)
local function free_recipe_from(tmpl, no)
    local r = tmpl:call("MemberwiseClone")
    if not r then return nil end
    r:add_ref()
    r:set_field("_Item", sdk.create_managed_array("app.ItemDef.ID_Fixed", 4):add_ref())
    r:set_field("<Item>k__BackingField", sdk.create_managed_array("app.ItemDef.ID", 4):add_ref())
    r:set_field("_ItemNum", sdk.create_managed_array("System.UInt32", 4):add_ref())
    r:set_field("_RecipeNo", no)
    r:set_field("_KeyItemId", 0)
    r:set_field("_KeyEnemyId", 0)
    r:set_field("_KeyStoryNo", 0)
    r:set_field("_FlagHunterRank", 0)
    return r
end

-- replaces a recipe table's rows with its old rows plus extra ones
local function add_rows(tbl, extra)
    local old = tbl:get_field("_Values")
    local n = old and old:get_size() or 0
    local arr = sdk.create_managed_array("ace.user_data.ExcelUserData.cData", n + #extra):add_ref()
    for i = 0, n - 1 do arr[i] = old:get_element(i) end
    for i, r in ipairs(extra) do
        r:set_field("_Index", n + i - 1)
        r:call("onLoad")
        arr[n + i - 1] = r
    end
    remember(tbl, "_Values")
    tbl:set_field("_Values", arr)
end

-- a list holding the same Guids as list, without one of them
local function list_without(list, guid)
    local copy = sdk.create_instance(list:get_type_definition():get_full_name())
    if not copy then return nil end
    copy:call(".ctor")
    copy:add_ref()
    for i = 0, list:call("get_Count") - 1 do
        local g = list:call("get_Item", i)
        if not g:call("Equals(System.Guid)", guid) then copy:call("Add", g) end
    end
    return copy
end

-- an empty slot for a demo weapon: a slot hidden above, in the first row that has one after its
-- last weapon, so the demo weapon sits at the end of that row
local function demo_slot(ty)
    local list = tree_nodes(ty)
    if not list then return nil end
    local last = {}                      -- row -> last column with a weapon
    for i = 0, list:get_size() - 1 do
        local node = list:get_element(i)
        if node:get_field("_WeaponID") ~= -1 then
            local r, c = node:get_field("_RowDataLevel"), node:get_field("_ColumnDataLevel")
            if not last[r] or c > last[r] then last[r] = c end
        end
    end
    local best
    for _, h in ipairs(st.hidden) do
        if h.ty == ty and not h.used and sdk.is_managed_object(h.node) then
            local r, c = h.node:get_field("_RowDataLevel"), h.node:get_field("_ColumnDataLevel")
            if c > (last[r] or -1) and (not best or r < best.r or (r == best.r and c < best.c)) then
                best = { h = h, r = r, c = c }
            end
        end
    end
    return best and best.h
end

-- makes a tree slot a weapon of its own (no weapon before it), so it's forged directly
local function make_root(node, list)
    local pre = node:get_field("_PreDataGuidList")
    if pre and pre:call("get_Count") > 0 then
        local guid = node:get_field("_Guid")
        for i = 0, list:get_size() - 1 do
            local other = list:get_element(i)
            local nx = other:get_field("_NextDataGuidList")
            if nx then
                for k = 0, nx:call("get_Count") - 1 do
                    if nx:call("get_Item", k):call("Equals(System.Guid)", guid) then
                        local copy = list_without(nx, guid)
                        if copy then remember(other, "_NextDataGuidList") other:set_field("_NextDataGuidList", copy) end
                        break
                    end
                end
            end
        end
        local empty = sdk.create_instance(pre:get_type_definition():get_full_name())
        empty:call(".ctor")
        empty:add_ref()
        remember(node, "_PreDataGuidList")
        node:set_field("_PreDataGuidList", empty)
    end
end

local function add_demo_weapons(eds)
    local n = 0
    for t, name in ipairs(WEAPON_TYPES) do
        local ty = t - 1
        local rows = eds:get_field("_Weapon" .. name .. "_MR")
        local tmpl_tbl = eds:get_field("_Weapon" .. name .. "Recipe")
        local mr_tbl = eds:get_field("_Weapon" .. name .. "Recipe_MR")
        local tmpl = tmpl_tbl and tmpl_tbl:call("getDataNum") > 0 and tmpl_tbl:call("getDataByIndex", 0)
        local recipes, slots = {}, {}
        for i = 0, (rows and tmpl and mr_tbl) and rows:call("getDataNum") - 1 or -1 do
            local wd = rows:call("getDataByIndex", i)
            local label = message(wd:get_field("_Name"))
            local fixed = value_of(wd:get_field("_" .. name))
            -- the beta keeps a placeholder row per type named "#Rejected#"
            if label and label ~= "" and not label:find("Rejected", 1, true) and type(fixed) == "number" then
                local h = demo_slot(ty)
                local r = h and free_recipe_from(tmpl, RECIPE_NO_BASE + ty * 100 + i)
                if r then
                    h.used = true
                    for _, other in ipairs(WEAPON_TYPES) do r:set_field("_" .. other, 0) end
                    r:set_field("_" .. name, fixed)
                    r:set_field("_canShortcut", true)
                    recipes[#recipes + 1] = r
                    slots[#slots + 1] = { h = h, fixed = fixed, wd = wd }
                end
            end
        end
        if #recipes > 0 then
            add_rows(mr_tbl, recipes)
            local list = tree_nodes(ty)
            for _, s in ipairs(slots) do
                make_root(s.h.node, list)
                s.h.node:set_field("_WeaponID", s.fixed)
                local info = slot_info(s.h.node, ty)
                if info and info:get_field("_Mode") == CREATE then
                    remember(s.wd, "_Price")
                    s.wd:set_field("_Price", 0)
                    n = n + 1
                else
                    -- the game doesn't take it: leave the slot empty
                    s.h.node:set_field("_WeaponID", -1)
                end
            end
        end
    end
    return n
end

local function add_demo_armor(eds)
    local rows = eds:get_field("_ArmorData_MR")
    local tmpl_tbl, mr_tbl = eds:get_field("_ArmorRecipe"), eds:get_field("_ArmorRecipe_MR")
    if not rows or not tmpl_tbl or not mr_tbl or tmpl_tbl:call("getDataNum") == 0 then return 0 end
    local tmpl = tmpl_tbl:call("getDataByIndex", 0)
    local recipes = {}
    for i = 0, rows:call("getDataNum") - 1 do
        local a = rows:call("getDataByIndex", i)
        local series, parts = value_of(a:get_field("_Series")), value_of(a:get_field("_PartsType"))
        if type(series) == "number" and type(parts) == "number" and not m_armor_recipe:call(nil, a) then
            local r = free_recipe_from(tmpl, RECIPE_NO_BASE + 5000 + i)
            if r then
                r:set_field("_SeriesId", series)
                r:set_field("_PartsType", parts)
                recipes[#recipes + 1] = r
            end
        end
    end
    if #recipes == 0 then return 0 end
    add_rows(mr_tbl, recipes)
    local series = eds:get_field("_ArmorSeriesData_MR")
    for i = 0, (series and series:call("getDataNum") or 0) - 1 do
        local s = series:call("getDataByIndex", i)
        remember(s, "_Price")
        s:set_field("_Price", 0)
    end
    local n = 0
    for i = 0, rows:call("getDataNum") - 1 do
        if m_armor_recipe:call(nil, rows:call("getDataByIndex", i)) then n = n + 1 end
    end
    return n
end

local function restore_gear()
    if not st.gear then return end
    put_back(st.gear.fields)
    for _, h in ipairs(st.hidden) do
        if h.used then
            h.used = nil
            if sdk.is_managed_object(h.node) then h.node:set_field("_WeaponID", -1) end
        end
    end
    st.gear = nil
end

---------------------------------------------------------------------------------------------
-- Free forging

-- recipe tables in app.user_data.EquipDataSetting whose rows list materials
local FREE_RECIPE_TABLES = { "_ArmorRecipe", "_ArmorRecipe_MR", "_OtomoEquipRecipe", "_OtomoEquipRecipe_MR",
    "_ArmorSpUpgradeRecipe", "_ArmorSpUpgradeRecipe_MR", "_RodInsectRecipeData" }
-- tables whose rows hold what the smithy charges, and the field that holds it
local FREE_PRICE_TABLES = { { "_ArmorSeriesData", "_Price" }, { "_ArmorSeriesData_MR", "_Price" },
    { "_ArmorUpgradeData", "_Price" }, { "_ArmorUpgradeData_MR", "_Price" },
    { "_ArmorSpUpgradeCostTable", "_Cost" }, { "_ArmorSpUpgradeCostTable_MR", "_Cost" },
    { "_OtomoEquipSeriesData", "_Price" }, { "_OtomoEquipSeriesData_MR", "_Price" } }
for _, name in ipairs(WEAPON_TYPES) do
    FREE_RECIPE_TABLES[#FREE_RECIPE_TABLES + 1] = "_Weapon" .. name .. "Recipe"
    FREE_RECIPE_TABLES[#FREE_RECIPE_TABLES + 1] = "_Weapon" .. name .. "Recipe_MR"
    FREE_PRICE_TABLES[#FREE_PRICE_TABLES + 1] = { "_Weapon" .. name, "_Price" }
    FREE_PRICE_TABLES[#FREE_PRICE_TABLES + 1] = { "_Weapon" .. name .. "_MR", "_Price" }
end
-- a row's material list (serialized Fixed ids) and the list the game makes from it on load
local MATERIAL_FIELDS = { { "_Item", "<Item>k__BackingField" }, { "_ItemId", "<ItemId>k__BackingField" } }

local function rows_of(eds, name)
    local ok, tbl = pcall(eds.get_field, eds, name)
    local vals = ok and tbl and tbl:get_field("_Values")
    return vals
end

-- an all-zero array of the same type and length: no material (Fixed id 0), count 0
local function blank_like(arr)
    local name = arr:get_type_definition():get_full_name():gsub("%[%]$", "")
    return sdk.create_managed_array(name, arr:get_size()):add_ref()
end

local function free_row(list, r)
    local td = r:get_type_definition()
    local counts = td:get_field("_ItemNum") and r:get_field("_ItemNum")
    if not counts then return false end
    local done = false
    for _, mf in ipairs(MATERIAL_FIELDS) do
        local items = td:get_field(mf[1]) and r:get_field(mf[1])
        if items then
            remember_in(list, r, mf[1])
            r:set_field(mf[1], blank_like(items))
            -- a fresh list for the game's copy too, so onLoad doesn't write into the kept one
            local copy = td:get_field(mf[2]) and r:get_field(mf[2])
            if copy then
                remember_in(list, r, mf[2])
                r:set_field(mf[2], blank_like(copy))
            end
            done = true
        end
    end
    if not done then return false end
    remember_in(list, r, "_ItemNum")
    r:set_field("_ItemNum", blank_like(counts))
    r:call("onLoad")
    return true
end

local function apply_free(eds)
    st.free = { fields = {}, recipes = 0, prices = 0 }
    local list = st.free.fields
    for _, name in ipairs(FREE_RECIPE_TABLES) do
        local vals = rows_of(eds, name)
        for i = 0, (vals and vals:get_size() or 0) - 1 do
            local r = vals:get_element(i)
            if r and free_row(list, r) then st.free.recipes = st.free.recipes + 1 end
        end
    end
    for _, p in ipairs(FREE_PRICE_TABLES) do
        local vals = rows_of(eds, p[1])
        for i = 0, (vals and vals:get_size() or 0) - 1 do
            local r = vals:get_element(i)
            if r and r:get_type_definition():get_field(p[2]) and r:get_field(p[2]) ~= 0 then
                remember_in(list, r, p[2])
                r:set_field(p[2], 0)
                st.free.prices = st.free.prices + 1
            end
        end
    end
    return st.free.recipes, st.free.prices
end

local function restore_free()
    if not st.free then return end
    put_back(st.free.fields)
    st.free = nil
end

---------------------------------------------------------------------------------------------

-- puts back everything this module changed (in the reverse order of applying it)
function F.restore_all()
    restore_free()
    restore_gear()
    restore_slots()
    st.eds = nil
    F.status = nil
end

-- applies the fixes (fix_trees), the demo gear (free_gear) and free forging (free_all); returns
-- a log line when something changed, nil otherwise. Cheap once applied.
function F.sync(fix_trees, free_gear, free_all)
    local eds = equip_data()
    if not eds then return nil end
    if st.eds and st.eds ~= eds then
        -- the game loaded its equipment data again: the old changes went with the old data
        st.hidden, st.gear, st.free, st.eds = {}, nil, nil, nil
    end
    local msg
    if not fix_trees then
        if st.eds then F.restore_all() msg = "smithy fixes taken back" end
        return msg
    end
    if not st.eds then
        st.eds = eds
        eds:add_ref()
        local n = hide_broken_slots()
        F.status = string.format("%d weapon tree slots the beta has no weapon for are hidden", n)
        msg = "weapon trees: " .. F.status
    end
    local function add(s) msg = (msg and (msg .. "; ") or "") .. s end
    local gear_change = (free_gear and not st.gear) or (not free_gear and st.gear)
    local free_change = (free_all and not st.free) or (not free_all and st.free)
    if gear_change or free_change then
        -- free forging keeps the values it found, so it comes off before the demo gear changes
        -- and goes back on after
        local was_free = st.free ~= nil
        restore_free()
        if free_gear and not st.gear then
            st.gear = { fields = {} }
            local w = add_demo_weapons(eds)
            local a = add_demo_armor(eds)
            st.gear.weapons, st.gear.armor = w, a
            add(string.format("master rank demo gear free to forge: %d weapons, %d armor pieces", w, a))
        elseif not free_gear and st.gear then
            restore_gear()
            add("master rank demo gear: recipes taken back")
        end
        if free_all then
            local r, p = apply_free(eds)
            if not was_free then add(string.format("free forging: materials taken off %d recipes, %d prices set to 0", r, p)) end
        elseif was_free then
            add("free forging: materials and prices put back")
        end
    end
    return msg
end

function F.gear_counts()
    if not st.gear then return nil end
    return st.gear.weapons, st.gear.armor
end

function F.free_counts()
    if not st.free then return nil end
    return st.free.recipes, st.free.prices
end

return F
