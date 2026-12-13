-- SmithyUnlockedOBT/layered.lua: "every layered armor piece" in Smithy Unlocked (Ascendance OBT).
-- Loaded with require("SmithyUnlockedOBT.layered"); SmithyUnlockedOBT/unlock.lua draws it.
--
-- The layered armor screen (app.GUI080200) lists a piece when the game's data has it
-- (ArmorDef.OuterArmorData(parts, series)) and the hunter owns it. Owning is a bit in the save
-- (_Equip._OuterArmorFlags) that forging the armor sets, read by EquipUtil.isHaveOuterArmor. That
-- method is what the screen asks to list, preview, equip and save layered armor, and to open its
-- rank tabs. With this on, it says yes for every piece in the game's data except paid DLC (the DLC
-- module's OUTER_ARMOR links), which stays as the game decides. The save's bits aren't touched;
-- the pieces you wear are saved as usual.
--
-- The beta's data has no master rank layered armor: EquipDataSetting._OuterArmorData_MR is empty,
-- and ArmorDef.OuterArmorData looks master rank series (241 and up) up there, so forging master
-- rank armor adds none and the master rank tab stays locked. With this on, each master rank armor
-- piece the game has (ArmorDef.Data(parts, series)) gets a layered armor row there: a copy of the
-- first full-game row with that piece's series, part and name. The game then builds its lookup
-- table again (createOuterArmorDataIndex). A layered piece is saved as its series, and the game
-- draws it with that series' model, as it does the armor. The rows are in memory only: turning
-- this off, or resetting scripts, takes them out again.

local U = require("SmithyUnlockedOBT.ui")
local C, para, em = U.C, U.para, U.em

local Y = { on = true, err = nil, master = nil }

local OUTER_ARMOR = 4   -- app.DLC_ITEM_TYPE.OUTER_ARMOR: index into cGUISystemModuleDlc._Links

local AD = sdk.find_type_definition("app.ArmorDef")
local m_data = AD and AD:get_method("OuterArmorData(app.ArmorDef.ARMOR_PARTS, app.ArmorDef.SERIES)")
local EU = sdk.find_type_definition("app.EquipUtil")
local m_have = EU and EU:get_method("isHaveOuterArmor")

-- series numbers run from 0 to SERIES.MAX - 1, armor parts from HELM (0) to LEG (4)
local SERIES_MAX = 0
do
    local st = sdk.find_type_definition("app.ArmorDef.SERIES")
    local f = st and st:get_field("MAX")
    local ok, v = pcall(function() return f:get_data(nil) end)
    if ok and type(v) == "number" then SERIES_MAX = v end
end

local has_data = {}   -- [series * 8 + parts] = the game's data has this layered piece
local dlc = {}        -- [series] = paid DLC layered armor

local function is_dlc(series)
    local v = dlc[series]
    if v ~= nil then return v end
    local gm = sdk.get_managed_singleton("app.GUIManager")
    local mod = gm and gm:get_field("<DLC>k__BackingField")
    local links = mod and mod:get_field("_Links")
    local d = links and links:get_size() > OUTER_ARMOR and links:get_element(OUTER_ARMOR)
    if not d then return nil end   -- not loaded yet: decide nothing
    v = d:call("ContainsKey", series) == true
    if d:call("get_Count") > 0 then dlc[series] = v end
    return v
end

local function int32(p)
    local v = sdk.to_int64(p) & 0xFFFFFFFF
    if v >= 0x80000000 then v = v - 0x100000000 end
    return v
end

local function unlockable(series, parts)
    if series < 0 or series >= SERIES_MAX or parts < 0 or parts > 4 then return false end
    local key = series * 8 + parts
    local d = has_data[key]
    if d == nil then
        d = m_data:call(nil, parts, series) ~= nil
        has_data[key] = d
    end
    return d and is_dlc(series) == false
end

-- EquipUtil.isHaveOuterArmor(SERIES, ARMOR_PARTS, GENDER, Int32 save slot), static: args[2] is the series
if m_have and m_data and SERIES_MAX > 0 then
    sdk.hook(m_have, function(args)
        local st = thread.get_hook_storage()
        st.yes = false
        if not Y.on then return end
        local ok, yes = pcall(unlockable, int32(args[2]), int32(args[3]))
        if ok then
            st.yes = yes
        elseif Y.err ~= tostring(yes) then
            Y.err = tostring(yes)
            log.info("[SmithyUnlockedOBT] layered armor error: " .. Y.err)
        end
    end, function(retval)
        local st = thread.get_hook_storage()
        if st.yes then
            st.yes = false
            return sdk.to_ptr(1)
        end
        return retval
    end)
else
    Y.err = "the game's layered armor check wasn't found"
end

---------------------------------------------------------------------------------------------
-- Master rank layered armor

local MR_FIRST = 241   -- the first master rank series (ArmorDef.OuterArmorData's own split)
local m_series_data = AD and AD:get_method("Data(app.ArmorDef.SERIES)")
local m_part_data = AD and AD:get_method("Data(app.ArmorDef.ARMOR_PARTS, app.ArmorDef.SERIES)")

local function setting()
    local vdm = sdk.get_managed_singleton("app.VariousDataManager")
    return vdm and vdm:get_field("_Setting")
end

local function equip_data()
    local s = setting()
    return s and s:get_field("_EquipDatas")
end

local function enum(type_name)
    local t = {}
    local td = sdk.find_type_definition(type_name)
    for _, f in ipairs(td and td:get_fields() or {}) do
        if f:is_static() and f:get_name() ~= "value__" then
            local ok, v = pcall(f.get_data, f, nil)
            if ok and type(v) == "number" then t[f:get_name()] = v end
        end
    end
    return t
end

-- [SERIES] = SERIES_Fixed and [ARMOR_PARTS] = ARMOR_PARTS_Fixed (data rows hold Fixed ids), by name
local fixed_series, fixed_parts = nil, nil
local function fixed_ids()
    if fixed_series then return end
    local se, sf = enum("app.ArmorDef.SERIES"), enum("app.ArmorDef.SERIES_Fixed")
    local pe, pf = enum("app.ArmorDef.ARMOR_PARTS"), enum("app.ArmorDef.ARMOR_PARTS_Fixed")
    fixed_series, fixed_parts = {}, {}
    for k, v in pairs(sf) do if se[k] then fixed_series[se[k]] = v end end
    for k, v in pairs(pf) do if pe[k] then fixed_parts[pe[k]] = v end end
end

local mr = nil   -- the rows added: { eds, ud, orig (the list's own _Values), key, n }

-- the master rank armor pieces the game has data for, and a key that names them
local function master_pieces()
    fixed_ids()
    local out, names = {}, {}
    for s = MR_FIRST, SERIES_MAX - 1 do
        if fixed_series[s] and m_series_data:call(nil, s) then
            for p = 0, 4 do
                local row = fixed_parts[p] and m_part_data:call(nil, p, s)
                if row then
                    out[#out + 1] = { s = s, p = p, row = row }
                    names[#names + 1] = s * 8 + p
                end
            end
        end
    end
    return out, table.concat(names, ",")
end

local function rebuild_index(eds)
    local s = setting()
    if s and sdk.is_managed_object(eds) then eds:call("createOuterArmorDataIndex", s) end
    has_data = {}
end

local function copy_guid(dst, dst_field, src, src_field)
    local doff = dst:get_type_definition():get_field(dst_field):get_offset_from_base()
    local soff = src:get_type_definition():get_field(src_field):get_offset_from_base()
    dst:write_qword(doff, src:read_qword(soff))
    dst:write_qword(doff + 8, src:read_qword(soff + 8))
end

local function serial(type_name, value)
    local o = sdk.create_instance(type_name, true)
    o:add_ref()
    o:set_field("_Value", value)
    return o
end

local function add_master(eds, pieces, key)
    local ud, base = eds:call("get_OuterArmorData_MR"), eds:call("get_OuterArmorData")
    local old, brows = ud and ud:get_field("_Values"), base and base:get_field("_Values")
    if not old or not brows or brows:get_size() == 0 then return 0 end
    if old:get_size() > 0 then return 0 end   -- the game has its own: leave them
    local idx, dv = -1, -1
    for i = 0, brows:get_size() - 1 do
        local r = brows:get_element(i)
        if r then
            idx = math.max(idx, r:get_field("_Index"))
            dv = math.max(dv, r:get_field("_DataValue"))
        end
    end
    local tmpl = brows:get_element(0)
    local arr = sdk.create_managed_array("ace.user_data.ExcelUserData.cData", #pieces):add_ref()
    for i, pc in ipairs(pieces) do
        local c = tmpl:call("MemberwiseClone")
        c:add_ref()
        idx, dv = idx + 1, dv + 1
        c:set_field("_Index", idx)
        c:set_field("_DataValue", dv)
        c:set_field("_Series", serial("app.ArmorDef.SERIES_Serializable", fixed_series[pc.s]))
        c:set_field("_PartsType", serial("app.ArmorDef.ARMOR_PARTS_Serializable", fixed_parts[pc.p]))
        copy_guid(c, "_NameMale", pc.row, "_Name")
        copy_guid(c, "_NameFemale", pc.row, "_Name")
        arr[i - 1] = c
    end
    old:add_ref()
    ud:set_field("_Values", arr)
    mr = { eds = eds, ud = ud, orig = old, key = key, n = #pieces }
    rebuild_index(eds)
    return #pieces
end

local function restore_master()
    if not mr then return end
    local m = mr
    mr, Y.master = nil, nil
    if sdk.is_managed_object(m.ud) then m.ud:set_field("_Values", m.orig) end
    rebuild_index(m.eds)
end

function Y.restore_all()
    pcall(restore_master)
end

-- adds or takes back the master rank layered armor rows to match the setting and the armor the game
-- has (the hidden EX set comes and goes with the hidden gear); called every few seconds by
-- SmithyUnlockedOBT/unlock.lua; returns a log line when something changed
function Y.sync()
    if not (m_series_data and m_part_data and m_data and SERIES_MAX > 0) then return nil end
    local eds = equip_data()
    if not eds then return nil end
    if mr and mr.eds ~= eds then
        -- the game loaded its equipment data again: the rows went with the old data
        mr, Y.master, has_data = nil, nil, {}
    end
    if not Y.on then
        if mr then
            restore_master()
            return "master rank layered armor taken back"
        end
        return nil
    end
    local pieces, key = master_pieces()
    if mr and mr.key == key then return nil end
    restore_master()
    if #pieces == 0 then return nil end
    local n = add_master(eds, pieces, key)
    if n == 0 then return nil end
    Y.master = n
    return string.format("master rank layered armor: %d pieces added", n)
end

function Y.draw(on_change)
    local ch, v = imgui.checkbox("Every layered armor piece is unlocked##all_layered", Y.on)
    if ch then
        Y.on = v
        on_change(v)
    end
    imgui.indent(em() * 1.8)
    para("Layered armor lists every piece the game has, not only the armor you've forged. Paid DLC layered armor isn't included. The beta has no master rank layered armor, so its master rank armor is added as layered armor too. Your save's list of owned pieces isn't changed; the pieces you wear are saved as usual. Reopen the layered armor screen to see a change.", C.muted)
    if Y.on and Y.master then para(string.format("Master rank layered armor: %d pieces added.", Y.master), C.muted) end
    if Y.err then para("Error: " .. Y.err, C.err) end
    imgui.unindent(em() * 1.8)
end

return Y
