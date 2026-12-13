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
-- price is set to 0. The beta's master rank Palico gear (six series, each with a weapon and two
-- armor pieces) has no recipes either, so the Palico forge's master rank tab is empty; each piece
-- gets a free recipe there too. So does every low and high rank weapon that has data but no
-- recipe and no tree slot (six per weapon type), the same way as the demo weapons.
--
-- Hidden gear (optional, with the demo gear): the beta ships the models of gear it has no data
-- for: an EX armor set (model 140, sub 10), eight kinsects (models 30002, 30012, 30030-30035) and
-- recolors of the starter insect glaive and bow (model 100106). Each gets a data row copied from
-- a similar piece (so it borrows that piece's name and stats) under an id the beta leaves free:
-- armor series ID_388 (after the EX series 383-387), kinsect ids 30-37, weapon ids Rod_452 and
-- Bow_451. The demo gear code then gives the armor and weapons free recipes (the weapons get a
-- weapon tree slot like the demo weapons); the kinsects get free recipes here.
--
-- Free forging (optional): every smithy recipe (weapons, armor, Palico gear, kinsects, armor
-- special upgrades) loses its materials, and what the smithy charges becomes 0: weapon prices
-- (app.user_data.WeaponData.cData._Price), armor and Palico gear series prices, kinsect prices,
-- and armor upgrade costs. Unlock conditions are a separate option (below).
--
-- Unlocked recipes (optional): a recipe can wait for a key item, a hunted monster, a story
-- mission, a hunter rank or a time rank (the forge shows a padlock and "?????z"). With this on,
-- every weapon, armor, Palico gear and kinsect recipe has none of these: each condition's stored
-- id is set to 0, the value the game's own unconditional recipes use. Some weapons that are forged
-- directly hang off another weapon on the tree (a dotted line), and the forge offers them only
-- once that weapon has been forged (app.EquipDef.WeaponRecipeInfo.isCreatedPreWeapon); with this
-- on, that check passes for weapons forged directly. Upgrades still need the weapon they upgrade.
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
local st = { eds = nil, hidden = {}, gear = nil, free = nil, unlock = nil }
-- hidden: list of { node, id }
-- gear: { fields = { {obj, field, orig} }, weapons = n, armor = n }
-- free: { fields = { {obj, field, orig} }, recipes = n, prices = n }
-- unlock: { fields = { {obj, field, orig} }, recipes = n }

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
    if no then r:set_field("_RecipeNo", no) end
    r:set_field("_KeyItemId", 0)
    r:set_field("_KeyEnemyId", 0)
    r:set_field("_KeyStoryNo", 0)
    r:set_field("_FlagHunterRank", 0)
    return r
end

-- replaces a data table's rows with its old rows plus extra ones; rows get _Index by position
-- unless keep_index is set (rows that carry an index of their own)
local function add_rows(tbl, extra, keep_index)
    local old = tbl:get_field("_Values")
    local n = old and old:get_size() or 0
    local arr = sdk.create_managed_array("ace.user_data.ExcelUserData.cData", n + #extra):add_ref()
    for i = 0, n - 1 do arr[i] = old:get_element(i) end
    for i, r in ipairs(extra) do
        if not keep_index then r:set_field("_Index", n + i - 1) end
        pcall(r.call, r, "onLoad")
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

---------------------------------------------------------------------------------------------
-- Hidden gear

local HIDDEN_SERIES = "ID_388"                         -- app.ArmorDef.SERIES, after the EX series
local HIDDEN_ARMOR = { model = 140, sub = 10 }
local HIDDEN_KINSECTS = {                               -- app.WeaponDef.RodInsectID, model
    { "RodInsectID_030", 30002 }, { "RodInsectID_031", 30012 }, { "RodInsectID_032", 30030 },
    { "RodInsectID_033", 30031 }, { "RodInsectID_034", 30032 }, { "RodInsectID_035", 30033 },
    { "RodInsectID_036", 30034 }, { "RodInsectID_037", 30035 } }
local HIDDEN_WEAPONS = {                                -- type, free id, model of the copied weapon, model
    { "Rod", "Rod_452", 2, 100106 }, { "Bow", "Bow_451", 0, 100106 } }

local function enum_of(type_name, name)
    local td = sdk.find_type_definition(type_name)
    local f = td and td:get_field(name)
    return f and f:get_data(nil)
end

local function setting()
    local vdm = sdk.get_managed_singleton("app.VariousDataManager")
    return vdm and vdm:get_field("_Setting")
end

-- the game's lookup tables for armor, weapons and kinsects, built from their data tables
local function rebuild_indexes(eds)
    local s = setting()
    if not s or not sdk.is_managed_object(eds) then return end
    pcall(eds.call, eds, "createArmorDataIndex", s)
    pcall(eds.call, eds, "createArmorSeriesSameModelTable")
    pcall(eds.call, eds, "createWeaponDataIndex", s)
    pcall(eds.call, eds, "createRodInsectDataIndex", s)
end

-- a fresh serializable value holder (a copied row must not share the original's)
local function serial_like(src, value)
    local td = src:get_type_definition()
    if td:is_value_type() then src:set_field("_Value", value) return src end
    local n = sdk.create_instance(td:get_full_name(), true)
    n:add_ref()
    n:set_field("_Value", value)
    return n
end

local function data_rows(tbl)
    local out = {}
    for i = 0, (tbl and tbl:call("getDataNum") or 0) - 1 do out[#out + 1] = tbl:call("getDataByIndex", i) end
    return out
end

local function clone(r)
    local c = r:call("MemberwiseClone")
    if c then c:add_ref() end
    return c
end

-- model 140 as series ID_388: a copy of the first EX series and its five pieces
local function add_hidden_armor(eds)
    local hash = enum_of("app.ArmorDef.SERIES_Fixed", HIDDEN_SERIES)
    local sd, ad = eds:get_field("_ArmorSeriesData_MR"), eds:get_field("_ArmorData_MR")
    local srows, arows = data_rows(sd), data_rows(ad)
    if not hash or #srows == 0 or #arows == 0 then return 0 end
    for _, s in ipairs(srows) do
        if value_of(s:get_field("_Series")) == hash then return 0 end        -- already there
    end
    local tmpl = srows[1]
    local tmpl_hash = value_of(tmpl:get_field("_Series"))
    local s = clone(tmpl)
    if not s then return 0 end
    s:set_field("_Series", serial_like(s:get_field("_Series"), hash))
    s:set_field("_ModId", HIDDEN_ARMOR.model)
    s:set_field("_ModSubMaleId", HIDDEN_ARMOR.sub)
    s:set_field("_ModSubFemaleId", HIDDEN_ARMOR.sub)
    s:set_field("_SortId", srows[#srows]:get_field("_SortId") + 1)
    s:set_field("_Index", srows[#srows]:get_field("_Index") + 1)
    local parts = {}
    local idx, dv = arows[#arows]:get_field("_Index"), arows[#arows]:get_field("_DataValue")
    for _, a in ipairs(arows) do
        if value_of(a:get_field("_Series")) == tmpl_hash then
            local c = clone(a)
            if c then
                c:set_field("_Series", serial_like(c:get_field("_Series"), hash))
                c:set_field("_PartsType", serial_like(c:get_field("_PartsType"), value_of(a:get_field("_PartsType"))))
                idx, dv = idx + 1, dv + 1
                c:set_field("_Index", idx)
                c:set_field("_DataValue", dv)
                parts[#parts + 1] = c
            end
        end
    end
    if #parts == 0 then return 0 end
    add_rows(sd, { s }, true)
    add_rows(ad, parts, true)
    return #parts
end

-- the eight kinsects: copies of the first kinsect, each with a free recipe
local function add_hidden_kinsects(eds)
    local kd, kr = eds:get_field("_RodInsectData"), eds:get_field("_RodInsectRecipeData")
    local krows, rrows = data_rows(kd), data_rows(kr)
    if #krows == 0 or #rrows == 0 then return 0 end
    local have, idx, sort = {}, 0, 0
    for _, k in ipairs(krows) do
        have[k:get_field("<Id>k__BackingField")] = true
        idx, sort = math.max(idx, k:get_field("_Index")), math.max(sort, k:get_field("_SortID"))
    end
    local tmpl, rtmpl = krows[1], rrows[1]
    local rows, recipes = {}, {}
    for _, h in ipairs(HIDDEN_KINSECTS) do
        local id = enum_of("app.WeaponDef.RodInsectID", h[1])
        local fixed = enum_of("app.WeaponDef.RodInsectID_Fixed", h[1])
        if id and fixed and not have[id] then
            local k, r = clone(tmpl), clone(rtmpl)
            if k and r then
                idx, sort = idx + 1, sort + 1
                k:set_field("<Id>k__BackingField", id)
                k:set_field("_Id", serial_like(k:get_field("_Id"), fixed))
                k:set_field("_ModelID", h[2])
                k:set_field("_Index", idx)
                k:set_field("_SortID", sort)
                k:set_field("_Price", 0)
                r:set_field("<ID>k__BackingField", id)
                r:set_field("_ID", fixed)
                r:set_field("<PrevID>k__BackingField", -1)
                r:set_field("_PrevID", enum_of("app.WeaponDef.RodInsectID_Fixed", "INVALID"))
                r:set_field("_ItemId", sdk.create_managed_array("app.ItemDef.ID_Fixed", 4):add_ref())
                r:set_field("<ItemId>k__BackingField", sdk.create_managed_array("app.ItemDef.ID", 4):add_ref())
                r:set_field("_ItemNum", sdk.create_managed_array("System.UInt32", 4):add_ref())
                r:set_field("_Index", idx)
                rows[#rows + 1], recipes[#recipes + 1] = k, r
            end
        end
    end
    if #rows == 0 then return 0 end
    add_rows(kd, rows, true)
    add_rows(kr, recipes, true)
    return #rows
end

-- the two recolors: copies of the last weapon of the starter line, on the master rank table
local function add_hidden_weapons(eds)
    local n = 0
    for _, h in ipairs(HIDDEN_WEAPONS) do
        local name, idname, from, model = h[1], h[2], h[3], h[4]
        local fixed = enum_of("app.WeaponDef." .. name .. "Id_Fixed", idname)
        local base, mr = eds:get_field("_Weapon" .. name), eds:get_field("_Weapon" .. name .. "_MR")
        local mrows = data_rows(mr)
        local src, taken = nil, false
        for _, r in ipairs(mrows) do if r:get_field("_" .. name) == fixed then taken = true end end
        for _, r in ipairs(data_rows(base)) do
            if r:get_field("_ModelId") == from and (not src or r:get_field("_SortId") > src:get_field("_SortId")) then src = r end
        end
        if fixed and src and #mrows > 0 and not taken then
            local w = clone(src)
            if w then
                w:set_field("_" .. name, fixed)
                w:set_field("_ModelId", model)
                w:set_field("_CustomModelId", 0)
                w:set_field("_Index", mrows[#mrows]:get_field("_Index") + 1)
                w:set_field("_SortId", 10000)
                add_rows(mr, { w }, true)
                n = n + 1
            end
        end
    end
    return n
end

local function add_hidden_gear(eds)
    local h = { armor = add_hidden_armor(eds), kinsects = add_hidden_kinsects(eds), weapons = add_hidden_weapons(eds) }
    rebuild_indexes(eds)
    return h
end

-- the weapon ids of a type that already have a recipe
local function weapons_with_recipe(eds, name)
    local has = {}
    for _, suffix in ipairs({ "", "_MR" }) do
        local tbl = eds:get_field("_Weapon" .. name .. "Recipe" .. suffix)
        for i = 0, (tbl and tbl:call("getDataNum") or 0) - 1 do
            local id = value_of(tbl:call("getDataByIndex", i):get_field("_" .. name))
            if type(id) == "number" then has[id] = true end
        end
    end
    return has
end

-- the master rank weapons (recipes on the master rank table), then the low and high rank weapons
-- without a recipe (recipes on the low/high rank table); each part numbers its recipes apart
local WEAPON_PARTS = { { rows = "_MR", recipes = "Recipe_MR", no = 0 }, { rows = "", recipes = "Recipe", no = 2000 } }

local function add_demo_weapons(eds)
    local n = 0
    for t, name in ipairs(WEAPON_TYPES) do
      local ty = t - 1
      local has = weapons_with_recipe(eds, name)
      for _, part in ipairs(WEAPON_PARTS) do
        local rows = eds:get_field("_Weapon" .. name .. part.rows)
        local tmpl_tbl = eds:get_field("_Weapon" .. name .. "Recipe")
        local mr_tbl = eds:get_field("_Weapon" .. name .. part.recipes)
        local tmpl = tmpl_tbl and tmpl_tbl:call("getDataNum") > 0 and tmpl_tbl:call("getDataByIndex", 0)
        local recipes, slots = {}, {}
        for i = 0, (rows and tmpl and mr_tbl) and rows:call("getDataNum") - 1 or -1 do
            local wd = rows:call("getDataByIndex", i)
            local label = message(wd:get_field("_Name"))
            local fixed = value_of(wd:get_field("_" .. name))
            -- the beta keeps a placeholder row per type named "#Rejected#"
            if label and label ~= "" and not label:find("Rejected", 1, true) and type(fixed) == "number" and not has[fixed] then
                local h = demo_slot(ty)
                local r = h and free_recipe_from(tmpl, RECIPE_NO_BASE + part.no + ty * 100 + i)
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

-- the master rank Palico gear: a free recipe for each series' weapon and armor pieces, numbered
-- after the last low/high rank recipe (app.user_data.OtomoEquipRecipe.cData._DataId)
local OT_TYPES = { 0, 1, 2 }        -- app.OtEquipDef.EQUIP_TYPE: weapon, helm, body

local function add_demo_otomo(eds)
    local series = eds:get_field("_OtomoEquipSeriesData_MR")
    local tmpl_tbl, mr_tbl = eds:get_field("_OtomoEquipRecipe"), eds:get_field("_OtomoEquipRecipe_MR")
    if not series or not tmpl_tbl or not mr_tbl or tmpl_tbl:call("getDataNum") == 0 then return 0 end
    if mr_tbl:call("getDataNum") > 0 then return 0 end          -- the game has recipes of its own
    local has = {}                                              -- series id -> { [EQUIP_TYPE] = true }
    local function mark(sid, ty)
        if type(sid) == "number" and type(ty) == "number" then
            has[sid] = has[sid] or {}
            has[sid][ty] = true
        end
    end
    local weapons, armor = eds:get_field("_OtomoWeaponData_MR"), eds:get_field("_OtomoArmorData_MR")
    for i = 0, (weapons and weapons:call("getDataNum") or 0) - 1 do
        mark(value_of(weapons:call("getDataByIndex", i):get_field("_Series")), OT_TYPES[1])
    end
    for i = 0, (armor and armor:call("getDataNum") or 0) - 1 do
        local a = armor:call("getDataByIndex", i)
        mark(value_of(a:get_field("_Series")), value_of(a:get_field("_EquipCategory")))
    end
    local tmpl = tmpl_tbl:call("getDataByIndex", 0)
    local next_id = 1
    for i = 0, tmpl_tbl:call("getDataNum") - 1 do
        local id = tmpl_tbl:call("getDataByIndex", i):get_field("_DataId")
        if type(id) == "number" and id >= next_id then next_id = id + 1 end
    end
    local recipes = {}
    for i = 0, series:call("getDataNum") - 1 do
        local srow = series:call("getDataByIndex", i)
        local sid = value_of(srow:get_field("_Series"))
        for _, ty in ipairs(OT_TYPES) do
            local r = has[sid] and has[sid][ty] and free_recipe_from(tmpl, nil)
            if r then
                r:set_field("_DataId", next_id)
                r:set_field("_SeriesId", sid)
                r:set_field("_EquipCategory", ty)
                next_id = next_id + 1
                recipes[#recipes + 1] = r
            end
        end
        remember(srow, "_Price")
        srow:set_field("_Price", 0)
    end
    if #recipes == 0 then return 0 end
    add_rows(mr_tbl, recipes)
    return #recipes
end

local function restore_gear()
    if not st.gear then return end
    put_back(st.gear.fields)
    -- the lookup tables still point at the added rows until they're built again
    if st.gear.hidden then rebuild_indexes(st.eds or equip_data()) end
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
    { "_OtomoEquipSeriesData", "_Price" }, { "_OtomoEquipSeriesData_MR", "_Price" },
    { "_RodInsectData", "_Price" } }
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
-- Unlocked recipes

local UNLOCK_TABLES = { "_ArmorRecipe", "_ArmorRecipe_MR", "_OtomoEquipRecipe", "_OtomoEquipRecipe_MR",
    "_RodInsectRecipeData" }
for _, name in ipairs(WEAPON_TYPES) do
    UNLOCK_TABLES[#UNLOCK_TABLES + 1] = "_Weapon" .. name .. "Recipe"
    UNLOCK_TABLES[#UNLOCK_TABLES + 1] = "_Weapon" .. name .. "Recipe_MR"
end
-- a recipe's conditions: stored (Fixed) ids, 0 for none; onLoad makes the game's copy of each
local UNLOCK_IDS = { "_KeyItemId", "_KeyEnemyId", "_KeyStoryNo", "_TimeRank" }

local function unlock_row(list, r)
    local td = r:get_type_definition()
    local changed = false
    for _, name in ipairs(UNLOCK_IDS) do
        local v = td:get_field(name) and value_of(r:get_field(name))
        if type(v) == "number" and v ~= 0 then
            remember_in(list, r, name)
            local copy = "<" .. name:sub(2) .. ">k__BackingField"
            if td:get_field(copy) then remember_in(list, r, copy) end
            r:set_field(name, 0)
            changed = true
        end
    end
    if td:get_field("_FlagHunterRank") and (r:get_field("_FlagHunterRank") or 0) ~= 0 then
        remember_in(list, r, "_FlagHunterRank")
        r:set_field("_FlagHunterRank", 0)
        changed = true
    end
    if changed then pcall(r.call, r, "onLoad") end
    return changed
end

local function apply_unlock(eds)
    st.unlock = { fields = {}, recipes = 0 }
    for _, name in ipairs(UNLOCK_TABLES) do
        local vals = rows_of(eds, name)
        for i = 0, (vals and vals:get_size() or 0) - 1 do
            local r = vals:get_element(i)
            if r and unlock_row(st.unlock.fields, r) then st.unlock.recipes = st.unlock.recipes + 1 end
        end
    end
    return st.unlock.recipes
end

local function restore_unlock()
    if not st.unlock then return end
    put_back(st.unlock.fields)
    st.unlock = nil
end

local pre_check = { force = false }
do
    local m = sdk.find_type_definition("app.EquipDef.WeaponRecipeInfo"):get_method("isCreatedPreWeapon")
    if m then
        sdk.hook(m, function(args)
            pre_check.force = false
            if not st.unlock then return end
            local ok, mode = pcall(function() return sdk.to_managed_object(args[2]):get_field("_Mode") end)
            pre_check.force = ok and mode == CREATE
        end, function(retval)
            if pre_check.force then
                pre_check.force = false
                return sdk.to_ptr(1)
            end
            return retval
        end)
    end
end

---------------------------------------------------------------------------------------------

-- puts back everything this module changed (in the reverse order of applying it)
function F.restore_all()
    restore_unlock()
    restore_free()
    restore_gear()
    restore_slots()
    st.eds = nil
    F.status = nil
end

-- applies the fixes (fix_trees), the demo gear (free_gear), with the hidden gear (hidden_gear),
-- free forging (free_all) and unlocked recipes (unlock_all); returns a log line when something
-- changed, nil otherwise. Cheap once applied.
function F.sync(fix_trees, free_gear, free_all, hidden_gear, unlock_all)
    hidden_gear = (free_gear and hidden_gear) and true or false
    local eds = equip_data()
    if not eds then return nil end
    if st.eds and st.eds ~= eds then
        -- the game loaded its equipment data again: the old changes went with the old data
        st.hidden, st.gear, st.free, st.unlock, st.eds = {}, nil, nil, nil, nil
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
    local hidden_change = st.gear and ((st.gear.hidden ~= nil) ~= hidden_gear)
    local gear_change = (free_gear and not st.gear) or (not free_gear and st.gear) or hidden_change
    local free_change = (free_all and not st.free) or (not free_all and st.free)
    if gear_change or free_change then
        -- free forging keeps the values it found, so it comes off before the demo gear changes
        -- and goes back on after
        local was_free = st.free ~= nil
        restore_free()
        -- the hidden gear goes in with the demo gear, so switching it redoes both
        if hidden_change and free_gear then restore_gear() end
        if free_gear and not st.gear then
            st.gear = { fields = {} }
            -- hidden rows first: the demo gear code gives them their recipes and tree slots
            local h = hidden_gear and add_hidden_gear(eds) or nil
            st.gear.hidden = h
            local w = add_demo_weapons(eds)
            local a = add_demo_armor(eds)
            local o = add_demo_otomo(eds)
            st.gear.weapons, st.gear.armor, st.gear.otomo = w, a, o
            add(string.format("demo gear free to forge: %d weapons, %d armor pieces, %d Palico pieces", w, a, o))
            if h then
                add(string.format("hidden gear added: %d armor pieces, %d kinsects, %d weapons", h.armor, h.kinsects, h.weapons))
            end
        elseif not free_gear and st.gear then
            restore_gear()
            add("demo gear: recipes taken back")
        end
        if free_all then
            local r, p = apply_free(eds)
            if not was_free then add(string.format("free forging: materials taken off %d recipes, %d prices set to 0", r, p)) end
        elseif was_free then
            add("free forging: materials and prices put back")
        end
    end
    -- the conditions are fields of each row, so the recipes added above already have none
    if unlock_all and not st.unlock then
        add(string.format("unlocked recipes: conditions taken off %d recipes", apply_unlock(eds)))
    elseif not unlock_all and st.unlock then
        restore_unlock()
        add("unlocked recipes: conditions put back")
    end
    return msg
end

function F.gear_counts()
    if not st.gear then return nil end
    return st.gear.weapons, st.gear.armor, st.gear.otomo
end

function F.unlock_counts()
    return st.unlock and st.unlock.recipes or nil
end

function F.hidden_counts()
    local h = st.gear and st.gear.hidden
    if not h then return nil end
    return h.armor, h.kinsects, h.weapons
end

function F.free_counts()
    if not st.free then return nil end
    return st.free.recipes, st.free.prices
end

return F
