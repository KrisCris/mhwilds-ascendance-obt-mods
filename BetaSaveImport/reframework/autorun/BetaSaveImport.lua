-- BetaSaveImport.lua  (REFramework Lua mod for the Monster Hunter Wilds DLC beta)
--
-- Imports a base-game save (system settings + hunters) into the beta, using the beta's own
-- "old save -> per-character slots" converter (app.SaveDataManager.cFlow_LoadAndSplitUserCharSlot).
--
-- How it works:
--   * The beta uses the same save cipher as the base game, so it can read base saves directly.
--     The obstacles are that the beta only sees files Steam Cloud already tracks for the beta app,
--     and that it stores hunters in separate slot files (SS4_data002/003/004Slot.bin) that carry
--     a beta-only verification stamp.
--   * While the converter loads, this mod points the save service at a plain folder
--     (ForceWindows + SaveMountPath -> reframework/data/save_import) and segment 0, so the base
--     files are read straight from disk. Writing goes back through the normal Steam path, and the
--     game stamps the beta verification fields itself when it writes.
--
-- Usage (REFramework menu -> "Base Save Import (beta)", at the beta's title menu):
--   1. "Select save folder..." opens a Windows folder picker at the base game's save folder
--      (Steam\userdata\<id>\2246340\remote\win64_save). Confirm it; the mod checks that
--      data00-1.bin (settings) and data001Slot.bin (hunters) are there and copies them to
--      reframework/data/save_import/. The base game's folder is only read.
--   2. "Load hunters from this save" backs up the beta's saves to
--      reframework/data/beta_save_backup/auto_<date>_<time>/, imports the base game's settings,
--      and reads its hunters. The import then waits for you.
--   3. Tick the hunters to import (base slot N goes into beta slot N, which must already hold a
--      beta hunter: its online IDs are kept), optionally give them new names, and press Import.
--      Beta slots you don't tick keep their hunters. Cancel restores the backup.
--   4. When it reports success, quit and restart the beta.
--   Steps 1 and 2 use the BetaSaveImportHelper plugin (reframework/plugins). Without it, copy the
--   two files into reframework/data/save_import/ yourself and back up the beta's saves first.
--   Keep this mod installed afterwards: its content guard (below) repairs base-game references the
--   beta can't build, e.g. Seikret outfits, which otherwise crash the beta at the title screen.
--
-- Online IDs: each hunter carries a HunterId / HunterShortId that identifies it to Capcom's
-- servers, and the system save stores your account's server UserId. The import keeps the beta's
-- own values: each imported hunter gets the IDs of the beta hunter that was in that slot, so the
-- beta's servers see the same hunter with new progress and never receive the base game's IDs.
--
-- Choosing hunters: the converter (cFlow_LoadAndSplitUserCharSlot) saves the settings, loads the
-- old hunters file, then writes the three slots with app.cWriteUserCharSlotsUpdater. The mod lets it
-- check beta slot 1 right away (that also switches the save service back to the beta's own saves;
-- left idle on the import folder, that switch stalls the game for two minutes), then holds
-- the updater before its first write until you choose, then moves every slot you didn't tick
-- from "RequestWrite" straight to "DoneWrite", the path the game uses for slots it must not
-- overwrite.
--
-- Optional new names: tick "Give the imported hunters new names" and type a hunter and/or Palico
-- name before importing. They are written into every imported hunter (cBasicParam.CharName /
-- OtomoName) just before the converter saves it; an empty box keeps the imported name.
--
-- Clean-up: each imported hunter loses the base game's online and social data (other players
-- met, followed, blocked or in your records; server session, squad and login-bonus data), and
-- references to gear the beta doesn't have (weapon charms: the beta has none) are reset. See
-- "Clean-up of the imported data" below; the log lists everything that was changed.

local IMPORT_DIR_REL = "save_import/"                         -- for io.open (relative to reframework/data)
local IMPORT_MOUNT = "./reframework/data/save_import"         -- for the save service (relative to game folder)

local state = {
    importing = false,
    seg_override = false,     -- next requestSegmentChange -> segment 0
    pending_redirect = false, -- next cLoadRequest -> read from IMPORT_MOUNT
    redirect_active = false,
    orig_mount = nil,
    orig_force = nil,
    status = "idle",
    log = {},
    confirm = false,          -- manual "I backed up" (only without the helper plugin)
    hooks_installed = false,
    cb = nil,
    -- idle / backup / loading / choose / writing / cancelling / restoring
    stage = "idle",
    backup = nil,             -- folder of this import's automatic backup
    base = {},                -- [slot] = summary of the base game's hunter (read once loaded)
    chosen = {},              -- [slot] = true: import this base slot
    pick = {},                -- [slot] = checkbox state in the UI
    skipped = {},             -- [slot] = true once a slot write was skipped
    failed_before_choice = false,
}

local function L(fmt, ...)
    local ok, s = pcall(string.format, fmt, ...)
    s = os.date("[%H:%M:%S] ") .. (ok and s or tostring(fmt))
    state.log[#state.log + 1] = s
    if #state.log > 40 then table.remove(state.log, 1) end
    log.info("[BetaSaveImport] " .. s)
end

local SST = nil
local function ss(m, ...)
    SST = SST or sdk.find_type_definition("via.storage.saveService.SaveService")
    return SST:get_method(m):call(nil, ...)
end

local function file_exists(rel)
    local f = io.open(rel, "rb")
    if f then f:close() return true end
    return false
end

local function redirect_on()
    if state.redirect_active then return end
    state.orig_mount = ss("get_SaveMountPath")
    state.orig_force = ss("get_ForceWindows")
    ss("set_ForceWindows", true)
    ss("set_SaveMountPath", IMPORT_MOUNT)
    state.redirect_active = true
    L("load redirected to %s", IMPORT_MOUNT)
end

local function redirect_off()
    if not state.redirect_active then return end
    ss("set_ForceWindows", state.orig_force or false)
    ss("set_SaveMountPath", state.orig_mount or "./win64_save")
    state.redirect_active = false
    L("save service restored (mount=%s)", tostring(ss("get_SaveMountPath")))
end

---------------------------------------------------------------------------------------------
-- BetaSaveImportHelper plugin (reframework/plugins/BetaSaveImportHelper.dll)
--
-- Lua can only touch files under reframework/data, so the folder picker, the check of the
-- chosen folder and the beta save backup/restore are done by the plugin. One request at a time:
-- save_import/helper_request.txt (key=value lines, "end=1" last) -> save_import/helper_result.json.
---------------------------------------------------------------------------------------------
local HELPER_REQ = IMPORT_DIR_REL .. "helper_request.txt"
local HELPER_RES = IMPORT_DIR_REL .. "helper_result.json"
local HELPER_INFO = IMPORT_DIR_REL .. "helper_info.json"
local CONFIG = IMPORT_DIR_REL .. "import_config.json"

local helper = { alive = nil, info = nil, pending = nil, seq = 0 }
local source = { folder = nil, ok = false, files = nil, message = nil, checked = false }

local function load_json(rel)
    if not file_exists(rel) then return nil end
    local ok, t = pcall(json.load_file, rel)
    return ok and type(t) == "table" and t or nil
end

local function helper_send(op, path, on_done, timeout)
    if helper.pending then return false end
    helper.seq = helper.seq + 1
    local id = string.format("%d-%d", os.time(), helper.seq)
    local f = io.open(HELPER_REQ, "w")
    if not f then
        on_done({ status = "error", message = "couldn't write the request for the helper plugin" })
        return false
    end
    f:write("id=", id, "\nop=", op, "\n")
    if path then f:write("path=", path, "\n") end
    f:write("end=1\n")
    f:close()
    helper.pending = { id = id, op = op, on_done = on_done, since = os.time(), timeout = timeout, frames = 0 }
    return true
end

local function helper_poll()
    local p = helper.pending
    if not p then return end
    p.frames = p.frames + 1
    if p.frames % 6 ~= 0 then return end
    local r = load_json(HELPER_RES)
    if r and r.id == p.id then
        helper.pending = nil
        local ok, e = pcall(p.on_done, r)
        if not ok then L("helper %s answer handling failed: %s", p.op, tostring(e)) end
    elseif p.timeout and os.time() - p.since > p.timeout then
        helper.pending = nil
        pcall(p.on_done, { status = "timeout", message = "the helper plugin didn't answer" })
    end
end

local function remember_folder(folder)
    pcall(json.dump_file, CONFIG, { folder = folder })
end

-- the source folder result from "pick" or "check"
local function take_source(r)
    if r.status == "cancel" then return end
    source.checked = true
    source.ok = r.status == "ok" and r.copied == true
    source.folder = r.folder or source.folder
    source.files = r.files
    source.message = r.message
    if source.ok then
        remember_folder(source.folder)
        L("base save found in %s", tostring(source.folder))
    else
        L("base save folder not usable: %s", tostring(r.message))
    end
end

-- is the plugin there? (it answers "info" within a few seconds of the game starting)
helper_send("info", nil, function(r)
    helper.alive = r.status == "ok"
    helper.info = load_json(HELPER_INFO)
    if not helper.alive then L("helper plugin not available (%s); manual mode", tostring(r.message)) end
end, 20)
do
    local cfg = load_json(CONFIG)
    if cfg and type(cfg.folder) == "string" then source.folder = cfg.folder end
end
re.on_frame(function() helper_poll() end)

---------------------------------------------------------------------------------------------
-- Online identity carry-over
--
-- The converter copies the base save's online IDs. Before the import starts, this remembers the
-- beta's values as text. The converter saves the system file right after loading it, then saves
-- each hunter slot; just before each of those saves, any ID that differs from the beta's is
-- replaced with a new string holding the beta's value. (The beta's original string objects are
-- not reused: they die with the old save data the converter replaces.)
---------------------------------------------------------------------------------------------
local ids = { snap = nil, target = nil, applied = {} }

local function field_off(tn, fn)
    return sdk.find_type_definition(tn):get_field(fn):get_offset_from_base()
end
local OFF = {}
local function offs()
    if not OFF.hid then
        OFF.hid = field_off("app.savedata.cUserSaveParam", "HunterId")
        OFF.hsid = field_off("app.savedata.cUserSaveParam", "HunterShortId")
        OFF.uid = field_off("app.savedata.cSystemCommonParam", "UserId")
    end
    return OFF
end

local function sys_common(sdm)
    local ssd = sdm:get_field("_SystemSaveData")
    local d = ssd and ssd:get_field("_Data")
    return d and d:get_field("_SystemCommon")
end

-- text of a String field (nil if the field is null)
local function read_str(obj, off)
    local p = obj:read_qword(off)
    if p == 0 then return nil end
    local s = sdk.to_managed_object(p)
    local v = s:call("ToString")
    if type(v) ~= "string" then error("could not read a string field") end
    return v
end
local function show(v) return v == nil and "(none)" or v end
local function guid_str(lo, hi) return string.format("%016X%016X", hi, lo) end

-- A new managed string that the save data will own. It gets one permanent extra reference (for the
-- field it is written into); the old string in that field is left alone (a few leaked bytes).
local function owned_str(text)
    local s = sdk.create_managed_string(text)
    if not s then error("could not create a string") end
    local before = s:get_reference_count()
    if s.add_ref_permanent then s:add_ref_permanent() else s:add_ref() end
    if s:get_reference_count() <= before then error("could not take a reference on a new string") end
    return s
end

-- set a String field to `text` (nil = null); returns true if it changed
local function set_str(obj, off, text)
    if read_str(obj, off) == text then return false end
    if text == nil then
        obj:write_qword(off, 0)
    else
        obj:write_qword(off, owned_str(text):get_address())
    end
    if read_str(obj, off) ~= text then error("the new value did not stick") end
    return true
end

-- what the UI shows about a hunter slot
local function hunter_summary(us)
    local s = { active = us:get_field("Active") ~= 0, playtime = us:get_field("PlayTime") or 0 }
    local bd = us:get_field("_BasicData")
    if bd then
        s.name = read_str(bd, field_off("app.savedata.cBasicParam", "CharName"))
        s.palico = read_str(bd, field_off("app.savedata.cBasicParam", "OtomoName"))
    end
    return s
end

local function playtime_text(sec)
    sec = tonumber(sec) or 0
    return string.format("%dh %02dm", math.floor(sec / 3600), math.floor((sec % 3600) / 60))
end

local function snapshot_ids()
    local o = offs()
    owned_str("BetaSaveImport check") -- fail now, not halfway through the import, if this can't work
    local sdm = sdk.get_managed_singleton("app.SaveDataManager")
    local sc = sys_common(sdm)
    if not sc then error("system save data not loaded") end
    local snap = { uid_lo = sc:read_qword(o.uid), uid_hi = sc:read_qword(o.uid + 8), slots = {} }
    for i = 0, 2 do
        local us = sdm:call("getUserSaveData", i)
        if not us then error("user slot " .. i .. " not loaded") end
        snap.slots[i] = { hid = read_str(us, o.hid), hsid = read_str(us, o.hsid), active = us:get_field("Active"),
                          hunter = hunter_summary(us) }
    end
    ids.snap, ids.applied = snap, {}
    local lines = { "beta IDs before import " .. os.date("%Y-%m-%d %H:%M:%S"),
                    "account UserId " .. guid_str(snap.uid_lo, snap.uid_hi) }
    for i = 0, 2 do
        local s = snap.slots[i]
        lines[#lines + 1] = string.format("slot %d active=%d HunterId=%s ShortId=%s", i, s.active, show(s.hid), show(s.hsid))
    end
    for _, l in ipairs(lines) do L("%s", l) end
    local f = io.open(IMPORT_DIR_REL .. "beta_ids_before_import.txt", "w")
    if f then f:write(table.concat(lines, "\n"), "\n"); f:close() end
end

local function apply_system_ids()
    local s = ids.snap
    if not s then return end
    local o = offs()
    local sc = sys_common(sdk.get_managed_singleton("app.SaveDataManager"))
    if not sc then L("ID carry-over: no system data to patch!") return end
    local before = guid_str(sc:read_qword(o.uid), sc:read_qword(o.uid + 8))
    sc:write_qword(o.uid, s.uid_lo)
    sc:write_qword(o.uid + 8, s.uid_hi)
    ids.applied.system = true
    L("ID carry-over: system UserId %s -> %s", before, guid_str(s.uid_lo, s.uid_hi))
end

local function apply_slot_ids(slot)
    local s = ids.snap
    if not s or slot == nil or not s.slots[slot] then return end
    local o = offs()
    local us = sdk.get_managed_singleton("app.SaveDataManager"):call("getUserSaveData", slot)
    if not us then L("ID carry-over: slot %d has no data to patch!", slot) return end
    local want = s.slots[slot]
    local b1, b2 = read_str(us, o.hid), read_str(us, o.hsid)
    local c1 = set_str(us, o.hid, want.hid)
    local c2 = set_str(us, o.hsid, want.hsid)
    ids.applied[slot] = true
    if c1 or c2 then
        L("ID carry-over: slot %d HunterId %s -> %s, ShortId %s -> %s", slot, show(b1), show(want.hid), show(b2), show(want.hsid))
    else
        L("ID carry-over: slot %d already has the beta's IDs (%s)", slot, show(want.hsid))
    end
end

---------------------------------------------------------------------------------------------
-- Optional new names for the imported hunters
---------------------------------------------------------------------------------------------
local NAME_MAX = 10
local rename = { on = false, hunter = "", palico = "", done = {} }

local function clean_name(s)
    return ((s or ""):gsub("%c", ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

-- nil if the name is fine (or empty = keep), else what's wrong with it
local function name_problem(s)
    if s == "" then return nil end
    local n = utf8.len(s)
    if not n then return "isn't valid text" end
    if n > NAME_MAX then return string.format("is longer than %d characters", NAME_MAX) end
    return nil
end

local function rename_problem()
    if not rename.on then return nil end
    local hn, pn = clean_name(rename.hunter), clean_name(rename.palico)
    if hn == "" and pn == "" then return "type a new hunter or Palico name, or untick the rename box" end
    local p = name_problem(hn)
    if p then return "the hunter name " .. p end
    p = name_problem(pn)
    if p then return "the Palico name " .. p end
    return nil
end

local function apply_slot_names(us, slot)
    if not rename.on or us:get_field("Active") == 0 then return end
    local bd = us:get_field("_BasicData")
    if not bd then L("rename: slot %d has no basic data!", slot) return end
    local function one(field, label, text)
        if text == "" then return end
        local off = field_off("app.savedata.cBasicParam", field)
        local old = read_str(bd, off)
        set_str(bd, off, text)
        L("rename: slot %d %s %s -> %s", slot, label, show(old), text)
    end
    one("CharName", "hunter", clean_name(rename.hunter))
    one("OtomoName", "Palico", clean_name(rename.palico))
    rename.done[slot] = true
end

---------------------------------------------------------------------------------------------
-- Clean-up of the imported data (runs just before the converter writes each imported hunter
-- and the settings file)
--
-- Online and social data: a base-game hunter remembers other players and the base game's
-- servers: recently met hunters and what you did together, name cards you viewed, the follow
-- list, other players in your quest best-time records and ranking entries, temp-ban session IDs,
-- squad (circle) IDs and login-bonus sync data. The settings file holds the block list and
-- pending server-delete requests. None of it is valid on the beta's servers, so it is reset to the
-- game's own defaults (the game's init() for each record). Your own progress, name card, records'
-- times and settings stay. If you rename the hunter, your old name in your own records is
-- replaced too.
--
-- Gear the beta lacks: the beta ships no weapon charms (both charm tables are empty), and showing
-- a charm the beta doesn't know crashes it (app.WeaponCharmDef.Data returns null; that was the
-- crash in the loadout preview). Charms are set to "no charm" on import and, as part of the
-- content guard below, after every save load. The Kinsect appearance fields the base game didn't
-- have get the beta's default ("none") instead of 0. Layered armor the beta can't draw is reset.
-- Box gear, layered armor, weapons, talismans, kinsects, decorations, items and Palico gear are
-- checked against the beta's data and models; anything unknown is listed in the log and kept.
---------------------------------------------------------------------------------------------
local ZERO_GUID = "00000000-0000-0000-0000-000000000000"
local clean = { log = {}, fresh = {} }

-- text of a managed value; an empty String reads back as "string.Empty", which counts as ""
local function text_of(v)
    if v == nil then return "" end
    if type(v) == "string" then return v == "string.Empty" and "" or v end
    local ok, s = pcall(v.call, v, "ToString")
    if not ok or type(s) ~= "string" or s == "string.Empty" then return "" end
    return s
end

local function elems(a)
    local t = {}
    if a then for i = 0, a:get_size() - 1 do t[#t + 1] = a:get_element(i) end end
    return t
end

local function method(tn, sig)
    local td = sdk.find_type_definition(tn)
    return td and (td:get_method(sig) or td:get_method((sig:gsub(", ", ","))))
end

-- a fresh object of obj's class with the game's defaults (one per class, kept for reading and
-- for copyFrom: init() alone does not empty a filled record of some classes)
local function fresh_of(obj)
    local tn = obj:get_type_definition():get_full_name()
    local f = clean.fresh[tn]
    if f == nil then
        f = obj:call("createInstanceOfSameClass")
        if f then
            f:call("init")
            if f.add_ref_permanent then f:add_ref_permanent() else f:add_ref() end
        end
        clean.fresh[tn] = f or false
    end
    return f or nil
end

-- count array elements that hold something (not a zero GUID / empty text / 0)
local function filled(a)
    local n = 0
    for _, e in ipairs(elems(a)) do
        local s = text_of(e)
        if s ~= "" and s ~= ZERO_GUID and s ~= "0" then n = n + 1 end
    end
    return n
end

local function note(fmt_, ...)
    local m = string.format(fmt_, ...)
    clean.log[#clean.log + 1] = m
    L("%s", m)
end

-- Weapon charms --------------------------------------------------------------------------
local CHARM_DATA = nil
local function charm_ok(t)
    if t == nil or t < 0 then return true end
    CHARM_DATA = CHARM_DATA or method("app.WeaponCharmDef", "Data(app.WeaponCharmDef.TYPE)")
    local ok, d = pcall(function() return CHARM_DATA:call(nil, t) end)
    return ok and d ~= nil
end

-- every place a hunter save names a charm
local function charm_holders(us)
    local out = {}
    local eq = us:get_field("_Equip")
    if eq then
        out[#out + 1] = { "current equipment", eq:get_field("_CharmEquipped") }
        for i, ap in ipairs(elems(eq:get_field("_AppearanceMySet"))) do
            out[#out + 1] = { "appearance set " .. i, ap:get_field("_CharmEquipped") }
        end
    end
    local hp = us:get_field("_HunterProfile")
    if hp then
        local pe = hp:get_field("_Equip")
        if pe then out[#out + 1] = { "name card", pe:get_field("_FixedCharm") } end
        local top = hp:get_field("_ProfileTop")
        local am = top and top:get_field("_EquipAppearanceMyset")
        if am then out[#out + 1] = { "name card appearance", am:get_field("_CharmEquipped") } end
    end
    return out
end

-- returns how many charm references were reset
local function fix_charms(us)
    local n = 0
    for _, h in ipairs(charm_holders(us)) do
        local c = h[2]
        if c then
            for _, f in ipairs({ "MainCharm", "SubCharm" }) do
                local t = c:get_field(f)
                if not charm_ok(t) then
                    c:set_field(f, -1)
                    n = n + 1
                end
            end
        end
    end
    return n
end

-- Beta-only fields the converter leaves at 0 -----------------------------------------------
local INSECT_AP = { "OuterMainInsect_MR", "OuterReserveInsect_MR" }
local INSECT_PE = { "FixedInsectId_MR", "FixedReserveInsectId_MR", "FixedOuterInsectWeaponCurrent_MR", "FixedOuterReserveInsectCurrent_MR" }

local function fix_defaults(obj, names)
    if not obj then return 0 end
    local fr, n = fresh_of(obj), 0
    if not fr then return 0 end
    for _, f in ipairs(names) do
        local d = fr:get_field(f)
        if obj:get_field(f) == 0 and d ~= nil and d ~= 0 then
            obj:set_field(f, d)
            n = n + 1
        end
    end
    return n
end

local function fix_insects(us)
    local n = 0
    local eq = us:get_field("_Equip")
    for _, ap in ipairs(elems(eq and eq:get_field("_AppearanceMySet"))) do n = n + fix_defaults(ap, INSECT_AP) end
    local hp = us:get_field("_HunterProfile")
    if hp then
        n = n + fix_defaults(hp:get_field("_Equip"), INSECT_PE)
        local top = hp:get_field("_ProfileTop")
        n = n + fix_defaults(top and top:get_field("_EquipAppearanceMyset"), INSECT_AP)
    end
    return n
end

-- Gear the beta can't use -------------------------------------------------------------------
local GEAR = nil
local function gear_lookups()
    if GEAR then return GEAR end
    GEAR = {
        armor = method("app.EquipUtil", "getEquipArmorData(app.savedata.cEquipWork)"),
        weapon = method("app.EquipUtil", "getEquipWeaponData(app.savedata.cEquipWork)"),
        amulet = method("app.AmuletUtil", "getAmuletData(app.savedata.cEquipWork)"),
        insect = method("app.WeaponUtil", "getRodInsectData(app.savedata.cEquipWork)"),
        gauntlet = method("app.GauntletUtil", "getGauntletData(app.savedata.cEquipWork)"),
        parts = method("app.ArmorUtil", "getPartsType(app.savedata.cEquipWork)"),
        setid = method("app.ArmorUtil", "getArmorSetID(app.ArmorDef.SERIES, app.CharacterDef.GENDER)"),
        accessory = method("app.EquipDef", "Data(app.EquipDef.ACCESSORY_ID)"),
        item = method("app.ItemDef", "isValid(app.ItemDef.ID)"),
        ot_series = method("app.OtEquipDef", "Data(app.OtEquipDef.EQUIP_DATA_ID)"),
        ot_armor = method("app.OtEquipDef", "Data(app.OtEquipDef.EQUIP_TYPE, app.OtEquipDef.EQUIP_DATA_ID)"),
    }
    return GEAR
end

local function call_static(m, ...)
    local args = { ... }
    local ok, r = pcall(function() return m:call(nil, table.unpack(args)) end)
    if ok then return r end
    return nil
end

-- armor model sets the beta can draw: [gender]["id/sub"] = { [part] = true/false }
local function armor_models()
    local pm = sdk.get_managed_singleton("app.PlayerManager")
    local cat = pm and pm:call("get_Catalog")
    if not cat then return nil end
    local out = {}
    for g, nm in pairs({ [0] = "_MaleArmorList", [1] = "_FemaleArmorList" }) do
        out[g] = {}
        local list = cat:get_field(nm)
        local dict = list and list:call("get_ArmorPackages")
        local ents = dict and dict:get_field("_entries")
        for _, e in ipairs(elems(ents)) do
            local k, v = e:get_field("key"), e:get_field("value")
            if k and v then
                local parts = {}
                for p, pf in ipairs(elems(v:get_field("_PartsPrefabs"))) do
                    local ok, ex = pcall(pf.call, pf, "get_Exist")
                    parts[p - 1] = ok and ex == true
                end
                out[g][k:get_field("_ID") .. "/" .. k:get_field("_SubID")] = parts
            end
        end
    end
    return out
end

-- true / false, or nil if it can't be told
local function armor_drawable(models, series, gender, part)
    if not models or not series or series <= 0 then return true end
    local id = call_static(gear_lookups().setid, series, gender)
    if not id then return nil end
    local set = models[gender] and models[gender][id:get_field("_ID") .. "/" .. id:get_field("_SubID")]
    return set ~= nil and set[part] == true
end

-- reset layered armor the beta can't draw; returns how many parts were reset
local function fix_layered(us)
    local models = armor_models()
    if not models then return 0 end
    local n = 0
    local function one_set(label, set)
        for p, a in ipairs(elems(set and set:get_field("_Armor"))) do
            if armor_drawable(models, a:get_field("Series"), a:get_field("Gender"), p - 1) == false then
                note("layered armor in %s (series %d, part %d) can't be shown by the beta: reset", label, a:get_field("Series"), p - 1)
                a:call("init")
                n = n + 1
            end
        end
    end
    local eq = us:get_field("_Equip")
    if eq then
        one_set("current look", eq:get_field("_OuterArmorCurrent"))
        for i, ap in ipairs(elems(eq:get_field("_AppearanceMySet"))) do one_set("appearance set " .. i, ap:get_field("_OuterArmor")) end
    end
    local hp = us:get_field("_HunterProfile")
    local pe = hp and hp:get_field("_Equip")
    if pe then one_set("name card", pe:get_field("_FixedOuterArmor")) end
    return n
end

-- read-only: list gear, items and decorations the beta doesn't know
local function gear_report(us)
    local G = gear_lookups()
    local eq = us:get_field("_Equip")
    if not eq then return 0 end
    local unknown = 0
    local by_cat = { [0] = G.armor, [1] = G.weapon, [2] = G.amulet, [4] = G.insect, [5] = G.gauntlet }
    for i, w in ipairs(elems(eq:get_field("_EquipBox"))) do
        local m = by_cat[w:call("get_Category")]
        if m and call_static(m, w) == nil then
            unknown = unknown + 1
            if unknown <= 20 then note("box entry %d (kind %d, id %d/%d) isn't in the beta's data: kept", i - 1, w:call("get_Category"), w:get_field("FreeVal0"), w:get_field("FreeVal1")) end
        end
    end
    for _, a in ipairs(elems(eq:get_field("_AccessoryBox"))) do
        local id = a:get_field("ID")
        if id and id > 0 and call_static(G.accessory, id) == nil then
            unknown = unknown + 1
            note("decoration %d x%d isn't in the beta's data: kept", id, a:get_field("Num"))
        end
    end
    for _, w in ipairs(elems(eq:get_field("_OtEquipBox"))) do
        local c, s = w:get_field("Category"), w:get_field("Series")
        if s and s > 0 then
            local d = (c == 0) and call_static(G.ot_series, s) or call_static(G.ot_armor, c, s)
            if d == nil then unknown = unknown + 1 note("Palico gear (kind %d, id %d) isn't in the beta's data: kept", c, s) end
        end
    end
    local item = us:get_field("_Item")
    for _, it in ipairs(elems(item and item:get_field("_BoxItem"))) do
        local id = it:get_field("ItemIdFixed")
        if id and id > 0 and call_static(G.item, id) ~= true then
            unknown = unknown + 1
            if unknown <= 40 then note("item %d x%d isn't in the beta's data: kept", id, it:get_field("Num")) end
        end
    end
    return unknown
end

-- Identity / social data ---------------------------------------------------------------------
-- reset a record with the game's own init(); returns how many entries it held
local function reset_record(label, obj, ...)
    if not obj then return 0 end
    local held = 0
    for _, f in ipairs({ ... }) do held = held + filled(obj:get_field(f)) end
    obj:call("init")
    if held > 0 then note("cleared %s (%d entries)", label, held) end
    return held
end

local function is_player(m)
    local id = text_of(m:get_field("HunterId"))
    return (id ~= ZERO_GUID and id ~= "") or text_of(m:get_field("ShortHunterId")) ~= ""
end

-- reset one entry to the class default with the game's own copy
local function reset_entry(e)
    local fr = fresh_of(e)
    if fr then e:call("copyFrom", fr) else e:call("init") end
end

-- own_name: the hunter's name now; your own records get it in place of an older name ("" = keep)
local function scrub_records(us, own_name)
    local qr = us:get_field("_QuestRecord")
    if not qr then return 0, 0 end
    local new_name = own_name or ""
    local name_off = new_name ~= "" and field_off("app.savedata.cQuestRecordTimeDetailParam", "SelfHunterName")
    local ta_off = new_name ~= "" and field_off("app.savedata.cQuestRecordTaTimeDetailParam", "SelfHunterName")
    local members, renamed = 0, 0
    for _, nm in ipairs({ "_Time1", "_Time2", "_Time3", "_Time1_MR", "_Time2_MR", "_Time3_MR" }) do
        for _, q in ipairs(elems(qr:get_field(nm))) do
            for _, r in ipairs(elems(q:get_field("_RankingData"))) do
                for _, m in ipairs(elems(r:get_field("_Members"))) do
                    if is_player(m) then reset_entry(m) members = members + 1 end
                end
                if new_name ~= "" and text_of(r:get_field("SelfHunterName")) ~= "" then
                    local ta = r:get_type_definition():get_full_name() == "app.savedata.cQuestRecordTaTimeDetailParam"
                    local off = ta and ta_off or name_off
                    if set_str(r, off, new_name) then renamed = renamed + 1 end
                end
            end
        end
    end
    if members > 0 then note("cleared %d other players from your quest best-time records", members) end
    if renamed > 0 then note("put the new hunter name into %d of your quest records", renamed) end
    return members, renamed
end

local function scrub_slot(us, slot, own_name)
    local n = 0
    n = n + reset_record("recently met hunters", us:get_field("_NetHistory"), "HunterIds")
    n = n + reset_record("follow list", us:get_field("_FollowUserList"), "FollowHunterList")
    n = n + reset_record("temp-ban session IDs", us:get_field("_TempBanSessions"), "SessionIdList")
    n = n + reset_record("login-bonus sync data", us:get_field("_LoginBonusStatus"), "PickupTimeList")
    local circle = us:get_field("_Circle")
    local squads = 0
    for _, c in ipairs(elems(circle and circle:get_field("_CircleDisplayInfo"))) do
        if text_of(c:get_field("CircleId")) ~= "" then squads = squads + 1 end
    end
    if circle then circle:call("init") end
    if squads > 0 then note("cleared squad IDs (%d)", squads) end
    n = n + squads
    local hp = us:get_field("_HunterProfile")
    local viewed = hp and hp:get_field("ViewOtherProfileCounter")
    if viewed then
        local held = filled(viewed)
        method("System.Array", "Clear(System.Array, System.Int32, System.Int32)"):call(nil, viewed, 0, viewed:get_size())
        if held > 0 then note("cleared other hunters' name cards you viewed (%d)", held) end
        n = n + held
    end
    local rs = us:get_field("_RankingScore")
    local rk = 0
    for _, m in ipairs(elems(rs and rs:get_field("_MemberInfo"))) do
        local id = text_of(m:get_field("HunterId"))
        if id ~= ZERO_GUID and id ~= "" then reset_entry(m) rk = rk + 1 end
    end
    if rk > 0 then note("cleared %d players from your ranking entries", rk) end
    local members = scrub_records(us, own_name)
    return n + rk + members
end

-- keep_blocks: leave the block list alone (a later clean-up can't tell base-game blocks from
-- players blocked in the beta, and removing a block is worse than keeping an old one)
local function scrub_system(sc, keep_blocks)
    local n = keep_blocks and 0 or reset_record("block list", sc:get_field("_BlockUserList"))
    local sdr = sc:get_field("ServerDeleteRequest")
    if sdr then
        local pending = 0
        for i = 0, sdr:get_size() - 1 do
            if text_of(sdr:get_element(i)) ~= "NONE" then
                sdr:write_qword(0x20 + 8 * i, owned_str("NONE"):get_address())
                pending = pending + 1
            end
        end
        if pending > 0 then note("cleared %d pending base-game server delete requests", pending) end
        n = n + pending
    end
    return n
end

-- everything for one imported hunter, just before it is written
local function clean_imported_slot(slot)
    local us = sdk.get_managed_singleton("app.SaveDataManager"):call("getUserSaveData", slot)
    if not us or us:get_field("Active") == 0 then return end
    clean.slot_done = clean.slot_done or {}
    if clean.slot_done[slot] then return end
    clean.slot_done[slot] = true
    local social = scrub_slot(us, slot, rename.on and clean_name(rename.hunter) or "")
    local charms = fix_charms(us)
    if charms > 0 then note("slot %d: %d charm references reset to no charm (the beta has no charms)", slot + 1, charms) end
    local insects = fix_insects(us)
    if insects > 0 then note("slot %d: %d Kinsect appearance fields set to the beta's default", slot + 1, insects) end
    local layered = fix_layered(us)
    local unknown = gear_report(us)
    L("slot %d clean-up: %d online/social entries cleared, %d charm, %d Kinsect, %d layered fixes; %d unknown items kept",
        slot + 1, social, charms, insects, layered, unknown)
end

local function clean_imported_system()
    if clean.system_done then return end
    clean.system_done = true
    local sc = sys_common(sdk.get_managed_singleton("app.SaveDataManager"))
    if not sc then L("clean-up: no settings data to clean!") return end
    local n = scrub_system(sc)
    L("settings clean-up: %d entries cleared", n)
end

local function install_hooks()
    if state.hooks_installed then return end
    state.hooks_installed = true
    local SDM = sdk.find_type_definition("app.SaveDataManager")

    sdk.hook(SDM:get_method("setTargetUserCharSlot"), function(args)
        if state.importing then ids.target = sdk.to_int64(args[3]) & 0xFFFFFFFF end
    end, nil)
    sdk.hook(SDM:get_method("systemRequestSaveUserCharSlot"), function(args)
        if state.importing then
            local ok, e = pcall(apply_slot_ids, ids.target)
            if not ok then L("ID carry-over error (slot): %s", tostring(e)) end
            ok, e = pcall(function()
                local us = sdk.get_managed_singleton("app.SaveDataManager"):call("getUserSaveData", ids.target)
                if us then apply_slot_names(us, ids.target) end
            end)
            if not ok then L("rename error (slot %s): %s", tostring(ids.target), tostring(e)) end
            if ids.target ~= nil and state.chosen[ids.target] then
                ok, e = pcall(clean_imported_slot, ids.target)
                if not ok then L("clean-up error (slot %s): %s", tostring(ids.target), tostring(e)) end
            end
        end
    end, nil)
    sdk.hook(SDM:get_method("systemRequestSystemSave"), function(args)
        if state.importing then
            local ok, e = pcall(apply_system_ids)
            if not ok then L("ID carry-over error (system): %s", tostring(e)) end
            ok, e = pcall(clean_imported_system)
            if not ok then L("clean-up error (settings): %s", tostring(e)) end
        end
    end, nil)

    -- The slot writer: hold it before its first write until the hunters are chosen, then let
    -- only the chosen slots be written (an unchosen slot goes RequestWrite(2) -> DoneWrite(4)).
    local UPD = sdk.find_type_definition("app.cWriteUserCharSlotsUpdater")
    local hold = false
    sdk.hook(UPD:get_method("update"), function(args)
        hold = false
        if not state.importing then return end
        if state.stage == "loading" then
            -- first call: the base game's hunters are loaded now
            local sdm = sdk.get_managed_singleton("app.SaveDataManager")
            state.base, state.pick = {}, {}
            local picked_one = false
            for i = 0, 2 do
                local ok, s = pcall(function() return hunter_summary(sdm:call("getUserSaveData", i)) end)
                state.base[i] = ok and s or { active = false, error = tostring(s) }
                local beta = ids.snap and ids.snap.slots[i]
                -- preselect the first base hunter that has a beta hunter to replace
                state.pick[i] = (not picked_one) and state.base[i].active and beta ~= nil and beta.active ~= 0
                if state.pick[i] then picked_one = true end
            end
            state.stage = "choose"
            state.status = "Choose the hunters to import (below)"
            L("base game hunters loaded; waiting for your choice")
        end
        local u = sdk.to_managed_object(args[2])
        local phase = u and u:get_field("_Phase") or 0
        state.upd_phase, state.upd_slot = phase, u and u:get_field("_SlotIndex") or 0
        if state.stage == "choose" then
            -- Let the first slot's existence check (phases 0-1) run right away: it also switches the
            -- save service back from the import folder to the beta's own saves. Left idle on the
            -- import folder first, that switch stalls the whole game for two minutes. Hold at
            -- RequestWrite (2), before anything is written.
            if phase >= 2 then
                hold = true
                return sdk.PreHookResult.SKIP_ORIGINAL
            end
            return
        end
        if u and phase == 2 then
            local i = u:get_field("_SlotIndex")
            if not state.chosen[i] then
                u:set_field("_Phase", 4)
                if not state.skipped[i] then
                    state.skipped[i] = true
                    L("slot %d: not imported (the beta's hunter stays)", i + 1)
                end
            end
        end
    end, function(retval)
        if hold then
            hold = false
            return sdk.to_ptr(0)   -- "not finished yet"
        end
        return retval
    end)

    local SDMB = sdk.find_type_definition("ace.SaveDataManagerBase")
    local LREQ = sdk.find_type_definition("ace.SaveDataManagerBase.cLoadRequest")

    local function mark_load(name)
        return function(args)
            if state.importing then
                state.seg_override = true
                state.pending_redirect = true
                L("%s -> import source", name)
            end
        end
    end
    sdk.hook(SDM:get_method("systemRequestSystemLoad"), mark_load("system load"), nil)
    sdk.hook(SDM:get_method("systemRequestUserLoad"), mark_load("old user load"), nil)

    sdk.hook(SDMB:get_method("requestSegmentChange(via.storage.saveService.SaveServiceSegmentType, System.Int32, ace.SaveDataManagerBase.SaveDataRequestCallbackResultErrorOnly)"),
        function(args)
            if state.importing and state.seg_override then
                state.seg_override = false
                args[3] = sdk.to_ptr(0)
            end
        end, nil)

    sdk.hook(LREQ:get_method("execMainFunction"), function(args)
        if state.importing and state.pending_redirect then
            state.pending_redirect = false
            pcall(redirect_on)
        end
    end, nil)
    local function restore_pre(args) if state.redirect_active then pcall(redirect_off) end end
    sdk.hook(LREQ:get_method("getResult"), restore_pre, nil)
    sdk.hook(LREQ:get_method("execPostFunction"), restore_pre, nil)
end

-- Put the beta's saves back from this import's automatic backup (after a cancel or a failure).
local function restore_backup(why)
    if not (helper.alive and state.backup) then
        state.stage = "idle"
        state.status = why .. " Your beta settings may already be replaced: restore your own backup of the beta's saves, then restart the beta."
        return
    end
    state.stage = "restoring"
    state.status = why .. " Restoring your beta saves from the backup..."
    local sent = helper_send("restore", state.backup, function(r)
        state.stage = "idle"
        if r.status == "ok" then
            L("restored %s beta save files from %s", tostring(r.restored), state.backup)
            state.status = why .. " Your beta saves were restored from the backup. Quit the beta now (without playing) and start it again."
        else
            L("restore failed: %s", tostring(r.message))
            state.status = why .. " Restoring the backup FAILED (" .. tostring(r.message) .. "). Quit the beta and copy the files from " ..
                state.backup .. " back into the beta's save folder."
        end
    end, 60)
    if not sent then
        state.stage = "idle"
        state.status = why .. " Couldn't ask the helper to restore. Quit the beta and copy the files from " ..
            state.backup .. " back into the beta's save folder."
    end
end

-- Called (from the always-installed endSaveFlow hook below) when any save flow finishes.
local tidy_done = nil -- set below (the clean-up action is defined after this)

local function on_save_flow_end(r)
    if tidy_done and tidy_done(r) then return end
    if not state.importing then return end
    state.importing = false
    pcall(redirect_off)
    L("save flow ended, result=%d", r)
    local stage = state.stage
    if stage == "cancelling" then
        restore_backup("Import cancelled.")
        return
    end
    if r ~= 1 or stage ~= "writing" then
        L("import failed (result %d, stage %s)", r, stage)
        restore_backup("The import FAILED (result " .. tostring(r) .. ", see log).")
        return
    end
    state.stage = "idle"
    local missing = {}
    if not ids.applied.system then missing[#missing + 1] = "settings" end
    for i = 0, 2 do
        if state.chosen[i] and not ids.applied[i] then missing[#missing + 1] = "slot " .. (i + 1) end
    end
    if #missing > 0 then L("ID carry-over NOT applied to: %s", table.concat(missing, ", ")) end
    local renamed = 0
    for _ in pairs(rename.done) do renamed = renamed + 1 end
    if #missing > 0 then
        state.status = "IMPORTED, BUT the beta's online IDs were not kept for " .. table.concat(missing, ", ") ..
            " - stay offline and restore the backup in " .. tostring(state.backup)
    elseif rename.on and renamed == 0 then
        state.status = "IMPORTED, BUT the new names were not applied (see log) - rename in game or import again"
    else
        state.status = "SUCCESS - quit and restart the beta now"
    end
end

---------------------------------------------------------------------------------------------
-- Content guard
--
-- A base save can reference things the beta build can't build. The known case is the
-- Seikret outfit (cCharacterEdit_Seikret.Equip): the beta has the outfit's visual setting,
-- but the equipment series behind it is missing, so
-- app.cPorterCatalogHolder.duplicateEquipPrefab gets a null prefab and the game crashes at the
-- title screen. The game's own "unowned DLC" cleanup does not catch it, because the outfit counts
-- as owned.
--
-- After every save load this resets such outfits to the default look (the change is written
-- on the game's next save). As a last resort, it also stops duplicateEquipPrefab from running
-- on an unresolvable outfit, so the game doesn't dereference null.
---------------------------------------------------------------------------------------------
local guard = { fixes = {}, skipped = 0, skip_ret = false }

local function porter_pack(ptid)
    local pm = sdk.get_managed_singleton("app.PorterManager")
    local cat = pm and pm:call("get_Catalog")
    local vsh = cat and cat:get_field("_VisualSettingHolder")
    return vsh and vsh:call("getPorterVisualSettingPack", ptid or 0)
end

-- true = buildable, false = would crash, nil = can't tell yet (catalog not loaded)
local function seikret_type_ok(vtype, ptid)
    if vtype == nil or vtype == 0 then return true end
    local pack = porter_pack(ptid)
    if not pack then return nil end
    local vs = pack:call("getPorterVisualSetting", vtype)
    if not vs then return true end -- the game handles a missing setting itself
    return vs:call("get_PrefabBody") ~= nil and vs:call("get_PrefabSaddle") ~= nil
end

local function sanitize_slots(reason)
    local sdm = sdk.get_managed_singleton("app.SaveDataManager")
    if not sdm then return end
    for i = 0, 2 do
        local ok, us = pcall(sdm.call, sdm, "getUserSaveData", i)
        if ok and us and us:get_field("Active") ~= 0 then
            local okc, nc = pcall(fix_charms, us)
            if okc and nc > 0 then
                local msg = string.format("slot %d: %d charm references reset to no charm; the beta has no charms (%s)", i + 1, nc, reason)
                guard.fixes[#guard.fixes + 1] = msg
                L("%s", msg)
            elseif not okc then
                L("charm check error (slot %d): %s", i + 1, tostring(nc))
            end
            local sk = us:get_field("_CharacterEdit_Seikret")
            local eq = sk and sk:get_field("Equip")
            if eq and seikret_type_ok(eq, 0) == false then
                sk:set_field("Equip", 0)
                local msg = string.format("slot %d: Seikret outfit %d isn't available in the beta -> default look (%s)", i, eq, reason)
                guard.fixes[#guard.fixes + 1] = msg
                L("%s", msg)
            end
        end
    end
end

local function install_guard()
    local SDM = sdk.find_type_definition("app.SaveDataManager")
    sdk.hook(SDM:get_method("endSaveFlow"), function(args)
        local r = sdk.to_int64(args[3]) & 0xFFFFFFFF
        pcall(on_save_flow_end, r)
        pcall(sanitize_slots, "after save flow")
    end, nil)

    local CAT = sdk.find_type_definition("app.cPorterCatalogHolder")
    sdk.hook(CAT:get_method("duplicateEquipPrefab"), function(args)
        guard.skip_ret = false
        local ok, bad = pcall(function()
            local et = sdk.to_int64(args[3]) & 0xFFFFFFFF
            if et > 1 then return false end -- only BODY / SADDLE go through the crashing path
            local ci = sdk.to_managed_object(args[4])
            if not ci then return false end
            local ptid = ci:get_field("_PtId")
            local ovr = ci:get_field("_OverwriteVisualSettingType")
            local vtype = ((ptid | ovr) ~= 0) and ovr or ci:call("getVisualSettingType")
            if seikret_type_ok(vtype, ptid) ~= false then return false end
            sanitize_slots("at Seikret build")
            guard.skipped = guard.skipped + 1
            L("blocked Seikret part build for unavailable outfit %d (part %d)", vtype, et)
            return true
        end)
        if ok and bad then
            guard.skip_ret = true
            return sdk.PreHookResult.SKIP_ORIGINAL
        end
    end, function(retval)
        if guard.skip_ret then
            guard.skip_ret = false
            return sdk.to_ptr(0)
        end
        return retval
    end)
end
pcall(install_guard)

local function start_import()
    if state.importing then return end
    if not (file_exists(IMPORT_DIR_REL .. "data00-1.bin") and file_exists(IMPORT_DIR_REL .. "data001Slot.bin")) then
        state.stage = "idle"
        state.status = "missing files: choose the base game's save folder first"
        return
    end
    local sdm = sdk.get_managed_singleton("app.SaveDataManager")
    if not sdm then state.stage = "idle" state.status = "SaveDataManager not ready" return end
    if sdm:get_field("_CurFlow") ~= nil or sdm:get_field("_NextFlow") ~= nil then
        state.stage = "idle"
        state.status = "the game is busy with another save operation; try again in a moment"
        return
    end
    local okS, errS = pcall(snapshot_ids)
    if not okS then
        state.stage = "idle"
        state.status = "could not read the beta's hunters (" .. tostring(errS) .. "); wait at the title menu and retry"
        L("ID snapshot failed: %s", tostring(errS))
        return
    end
    install_hooks()
    state.chosen, state.skipped, state.base, state.pick = {}, {}, {}, {}
    state.upd_phase, state.upd_slot, state.step_label = 0, 0, nil
    clean.slot_done, clean.system_done, clean.log = nil, nil, {}
    rename.done = {}
    state.importing = true
    state.stage = "loading"
    state.status = "importing your settings and reading your hunters..."
    L("starting LoadAndSplit flow")

    state.cb = state.cb or sdk.create_delegate("app.SaveDataManager.SaveDataRequestAppCallback", 1)
    state.cb[0] = function() end

    sdm:call("requestFlow_LoadAndSplitUserCharSlot", state.cb)
    local flow = sdm:get_field("_NextFlow") or sdm:get_field("_CurFlow")
    if not flow or flow:get_type_definition():get_full_name() ~= "app.SaveDataManager.cFlow_LoadAndSplitUserCharSlot" then
        state.importing = false
        state.stage = "idle"
        state.status = "could not start the converter flow (nothing was changed)"
        L("flow not created (%s)", flow and flow:get_type_definition():get_full_name() or "nil")
        return
    end
    -- skip the in-game confirmation dialog (already confirmed here); chosen slots are overwritten
    flow:set_field("_Phase", 2)
    local upd = flow:get_field("_WriteUserCharSlotsUpdater")
    if upd then upd:set_field("_IsSkipWriteIfExists", false) end
    L("flow started")
end

-- step 2: back up the beta's saves, then start the converter
local function begin_import()
    if state.importing or state.stage ~= "idle" then return end
    if not helper.alive then
        state.backup = nil
        pcall(start_import)
        return
    end
    state.stage = "backup"
    state.status = "backing up your beta saves..."
    local sent = helper_send("backup", nil, function(r)
        if r.status ~= "ok" then
            state.stage = "idle"
            state.status = "backup failed (" .. tostring(r.message) .. "); nothing was changed"
            return
        end
        state.backup = r.backup
        L("beta saves backed up: %s files in %s", tostring(r.files), tostring(r.backup))
        local ok, e = pcall(start_import)
        if not ok then
            state.stage = "idle"
            state.status = "could not start: " .. tostring(e)
        end
    end, 60)
    if not sent then state.stage = "idle" state.status = "the helper is busy; try again in a moment" end
end

-- a base slot can go into the beta slot with the same number only if that holds a beta hunter
local function importable(i)
    local b = state.base[i]
    local beta = ids.snap and ids.snap.slots[i]
    return b and b.active and beta and beta.active ~= 0
end

-- step 3
local function confirm_choice()
    if state.stage ~= "choose" then return end
    local rp = rename_problem()
    if rp then state.status = "can't import yet: " .. rp return end
    local n = 0
    state.chosen = {}
    for i = 0, 2 do
        if state.pick[i] and importable(i) then state.chosen[i] = true n = n + 1 end
    end
    if n == 0 then state.status = "tick at least one hunter, or cancel" return end
    state.stage = "writing"
    state.status = "writing the chosen hunters..."
    local list = {}
    for i = 0, 2 do if state.chosen[i] then list[#list + 1] = tostring(i + 1) end end
    L("importing base slot(s) %s", table.concat(list, ", "))
end

local function cancel_choice()
    if state.stage ~= "choose" then return end
    state.chosen = {}
    state.stage = "cancelling"
    state.status = "cancelling..."
    L("import cancelled at the hunter choice")
end

---------------------------------------------------------------------------------------------
-- Clean up a hunter imported with an earlier version of this mod
--
-- The same clean-up an import does, applied to a beta slot as it is now, then saved with
-- requestSaveSystemAndUserCharSlots(null): the call the beta itself makes a few seconds after
-- every start. The beta saves are backed up first (with the helper plugin). The work runs on the
-- game thread, at the start of the next behavior update.
---------------------------------------------------------------------------------------------
local tidy = { pending = nil, active = false, slot = nil }

local function run_tidy(slot)
    local sdm = sdk.get_managed_singleton("app.SaveDataManager")
    if not sdm then error("the save manager isn't ready") end
    if sdm:get_field("_CurFlow") or sdm:get_field("_NextFlow") then error("the game is saving or loading right now; try again in a moment") end
    local us = sdm:call("getUserSaveData", slot)
    if not us or us:get_field("Active") == 0 then error("beta slot " .. (slot + 1) .. " holds no hunter") end
    clean.log = {}
    local bd = us:get_field("_BasicData")
    local own = bd and read_str(bd, field_off("app.savedata.cBasicParam", "CharName")) or ""
    local social = scrub_slot(us, slot, own or "")
    local charms = fix_charms(us)
    if charms > 0 then note("slot %d: %d charm references reset to no charm (the beta has no charms)", slot + 1, charms) end
    local insects = fix_insects(us)
    if insects > 0 then note("slot %d: %d Kinsect appearance fields set to the beta's default", slot + 1, insects) end
    local layered = fix_layered(us)
    local unknown = gear_report(us)
    local sc = sys_common(sdm)
    local sys = sc and scrub_system(sc, true) or 0
    L("clean-up of beta slot %d: %d online/social entries, %d settings entries cleared; %d charm, %d Kinsect, %d layered fixes; %d unknown items kept",
        slot + 1, social, sys, charms, insects, layered, unknown)
    tidy.active, tidy.slot = true, slot
    state.stage = "tidying"
    state.status = "saving the cleaned hunter..."
    sdm:call("requestSaveSystemAndUserCharSlots", nil)
end

local function tidy_tick()
    local slot = tidy.pending
    if slot == nil then return end
    tidy.pending = nil
    local ok, e = pcall(run_tidy, slot)
    if not ok then
        tidy.active = false
        state.stage = "idle"
        state.status = "clean-up not done: " .. tostring(e)
        L("clean-up of beta slot %d not done: %s", slot + 1, tostring(e))
    end
end
if re.on_pre_application_entry then
    re.on_pre_application_entry("UpdateBehavior", tidy_tick)
else
    re.on_frame(tidy_tick)
end

tidy_done = function(r)
    if not tidy.active then return false end
    tidy.active = false
    state.stage = "idle"
    local where = state.backup and (" Backup of the beta saves before the clean-up: " .. state.backup) or ""
    if r == 1 then
        L("clean-up of beta slot %d saved", tidy.slot + 1)
        state.status = string.format("Cleaned beta slot %d and saved it.%s", tidy.slot + 1, where)
    else
        L("saving the cleaned beta slot %d FAILED (result %d)", tidy.slot + 1, r)
        state.status = string.format("Saving the cleaned hunter FAILED (result %d, see log). Quit the beta without playing.%s", r, where)
    end
    return true
end

local function begin_tidy(slot)
    if state.importing or state.stage ~= "idle" then return end
    if not helper.alive then
        state.backup = nil
        tidy.pending = slot
        return
    end
    state.stage = "backup"
    state.status = "backing up your beta saves..."
    local sent = helper_send("backup", nil, function(r)
        if r.status ~= "ok" then
            state.stage = "idle"
            state.status = "backup failed (" .. tostring(r.message) .. "); nothing was changed"
            return
        end
        state.backup = r.backup
        L("beta saves backed up: %s files in %s", tostring(r.files), tostring(r.backup))
        tidy.pending = slot
    end, 60)
    if not sent then state.stage = "idle" state.status = "the helper is busy; try again in a moment" end
end

---------------------------------------------------------------------------------------------
-- UI
---------------------------------------------------------------------------------------------
local function hunter_text(h)
    if not h or not h.active then return "(empty)" end
    return string.format("%s, Palico %s, %s played", h.name or "?", h.palico or "?", playtime_text(h.playtime))
end

local function draw_source()
    imgui.text("1. Your Monster Hunter Wilds save")
    if helper.alive == nil then
        imgui.text("   (starting the helper plugin...)")
    end
    if helper.alive then
        if helper.pending and helper.pending.op == "pick" then
            imgui.text("   A folder picker window is open: choose the folder there and press Use this folder.")
        elseif state.stage == "idle" and not state.importing then
            if imgui.button("Select save folder...") then
                local start = source.folder or (helper.info and helper.info.base_default) or ""
                helper_send("pick", start, take_source)
            end
            local def = helper.info and helper.info.base_default
            if def and helper.info.base_default_ok and not (source.ok and source.folder == def) then
                imgui.same_line()
                if imgui.button("Use the usual Steam folder") then helper_send("check", def, take_source, 30) end
            elseif source.folder and not source.checked then
                imgui.same_line()
                if imgui.button("Use the last folder") then helper_send("check", source.folder, take_source, 30) end
            end
        end
        if source.folder then imgui.text("   Folder: " .. source.folder) end
        if source.checked then
            for _, f in ipairs(source.files or {}) do
                imgui.text(string.format("   %s %s (%s)%s", f.present and "[ok]" or "[missing]", f.name, f.role,
                    f.present and string.format(": %d KB, saved %s", math.floor((f.size or 0) / 1024), f.modified or "?") or ""))
            end
            if source.message and not source.ok then imgui.text("   -> " .. source.message) end
        elseif source.folder then
            imgui.text("   (press Select save folder... to check it)")
        end
    elseif helper.alive == false then
        imgui.text("   Helper plugin not loaded (reframework/plugins/BetaSaveImportHelper.dll).")
        imgui.text("   Copy data00-1.bin and data001Slot.bin from Steam\\userdata\\<id>\\2246340\\remote\\win64_save")
        imgui.text("   into <beta>\\reframework\\data\\save_import\\ yourself.")
        local have = file_exists(IMPORT_DIR_REL .. "data00-1.bin") and file_exists(IMPORT_DIR_REL .. "data001Slot.bin")
        imgui.text("   Files present: " .. (have and "yes" or "NO"))
    end
end

local function source_ready()
    if helper.alive then return source.ok end
    return file_exists(IMPORT_DIR_REL .. "data00-1.bin") and file_exists(IMPORT_DIR_REL .. "data001Slot.bin")
end

local function draw_load()
    imgui.text("2. Load the hunters")
    if state.stage ~= "idle" or state.importing then
        if state.backup then imgui.text("   Beta saves backed up to " .. state.backup) end
        return
    end
    if not source_ready() then
        imgui.text("   (choose a save folder first)")
        return
    end
    if helper.alive then
        imgui.text("   Backs up your beta saves, imports your game settings (options, controls),")
        imgui.text("   then shows the hunters in this save. Nothing else is written until you choose.")
    else
        imgui.text("   Imports your game settings, then shows the hunters in this save.")
        local changed, v = imgui.checkbox("I backed up my beta saves myself", state.confirm)
        if changed then state.confirm = v end
        if not state.confirm then return end
    end
    if imgui.button("Load hunters from this save") then begin_import() end
end

local function draw_choose()
    if state.stage ~= "choose" then return end
    imgui.text("3. Choose the hunters to import")
    imgui.text("   Base slot N replaces the beta hunter in slot N and keeps that hunter's online IDs.")
    for i = 0, 2 do
        local b = state.base[i]
        local beta = ids.snap and ids.snap.slots[i]
        if b and b.active then
            if importable(i) then
                local c, v = imgui.checkbox(string.format("Slot %d: %s##pick%d", i + 1, hunter_text(b), i), state.pick[i] == true)
                if c then state.pick[i] = v end
                imgui.text(string.format("      replaces beta slot %d: %s", i + 1, hunter_text(beta and beta.hunter)))
            else
                imgui.text(string.format("   Slot %d: %s", i + 1, hunter_text(b)))
                imgui.text(string.format("      can't be imported: beta slot %d is empty. Create a hunter there first", i + 1))
                imgui.text("      (it gives the imported hunter its online IDs).")
            end
        else
            imgui.text(string.format("   Slot %d: (empty in your save)", i + 1))
        end
    end
    local cr, vr = imgui.checkbox("Give the imported hunters new names", rename.on)
    if cr then rename.on = vr end
    if rename.on then
        local c1, v1 = imgui.input_text("New hunter name", rename.hunter)
        if c1 then rename.hunter = v1 end
        local c2, v2 = imgui.input_text("New Palico name", rename.palico)
        if c2 then rename.palico = v2 end
        imgui.text(string.format("   Up to %d characters. An empty box keeps the imported name.", NAME_MAX))
        local rp = rename_problem()
        if rp then imgui.text("   -> " .. rp) end
    end
    if imgui.button("Import the ticked hunters") then confirm_choice() end
    imgui.same_line()
    if imgui.button(helper.alive and state.backup and "Cancel (restore my beta saves)" or "Cancel") then cancel_choice() end
end

-- where the import is: fraction done (0-1) and what it is doing now
local FLOW_TYPE = "app.SaveDataManager.cFlow_LoadAndSplitUserCharSlot"

local function flow_phase()
    local sdm = sdk.get_managed_singleton("app.SaveDataManager")
    local f = sdm and (sdm:get_field("_CurFlow") or sdm:get_field("_NextFlow"))
    if f and f:get_type_definition():get_full_name() == FLOW_TYPE then return f:get_field("_Phase") end
    return nil
end

local function progress_info()
    local st = state.stage
    if st == "backup" then return 0.05, "Backing up your beta saves" end
    if st == "loading" then
        local p = flow_phase() or 2
        if p < 6 then return 0.10 + 0.05 * (p - 2), "Importing your game settings" end
        return 0.35, "Reading the hunters in your save"
    end
    if st == "choose" then
        if (state.upd_phase or 0) < 2 then return 0.45, "Getting the beta's save slots ready" end
        return 0.50, "Waiting for you to choose (below)"
    end
    if st == "writing" or st == "cancelling" then
        local s = math.min(state.upd_slot or 0, 2)
        local ph = math.min(state.upd_phase or 0, 4)
        local what = st == "cancelling" and "Cancelling: leaving beta slot %d as it is"
            or (state.chosen[s] and "Writing hunter to beta slot %d" or "Keeping beta slot %d")
        return 0.50 + 0.45 * (s + ph / 4) / 3, string.format(what, s + 1)
    end
    if st == "restoring" then return 0.95, "Restoring your beta saves from the backup" end
    if st == "tidying" then return 0.60, "Saving the cleaned hunter" end
    return nil
end

local function draw_progress()
    local frac, label = progress_info()
    if not frac then return end
    if label ~= state.step_label then state.step_label, state.step_since = label, os.clock() end
    imgui.progress_bar(frac, Vector2f.new(-1, 0), string.format("%d%%", math.floor(frac * 100 + 0.5)))
    local secs = os.clock() - (state.step_since or os.clock())
    if secs >= 5 and state.stage ~= "choose" then
        imgui.text(string.format("%s... (%d s)  The game can stop responding for a moment while it saves; let it finish.", label, math.floor(secs)))
    else
        imgui.text(label .. "...")
    end
end

local function draw_tidy()
    if state.stage ~= "idle" or state.importing then return end
    if not imgui.tree_node("Clean up a hunter imported with an earlier version") then return end
    imgui.text("   Removes the base game's online and social data from a beta hunter (other players met,")
    imgui.text("   viewed, followed or in your records; session, squad and login-bonus data) and resets")
    imgui.text("   gear the beta doesn't have. Imports do this by themselves now. Your block list is kept.")
    local sdm = sdk.get_managed_singleton("app.SaveDataManager")
    local ready = true
    if not helper.alive then
        local changed, v = imgui.checkbox("I backed up my beta saves myself##tidy", state.confirm)
        if changed then state.confirm = v end
        ready = state.confirm
    end
    for i = 0, 2 do
        local ok, us = pcall(function() return sdm and sdm:call("getUserSaveData", i) end)
        if ok and us and us:get_field("Active") ~= 0 then
            local okh, h = pcall(hunter_summary, us)
            local label = string.format("Clean up beta slot %d: %s##tidy%d", i + 1, okh and hunter_text(h) or "?", i)
            if ready and imgui.button(label) then begin_tidy(i) end
        end
    end
    imgui.tree_pop()
end

re.on_draw_ui(function()
    if not imgui.tree_node("Base Save Import (beta)") then return end
    draw_source()
    imgui.separator()
    draw_load()
    draw_choose()
    draw_tidy()
    imgui.separator()
    draw_progress()
    imgui.text("Status: " .. state.status)
    imgui.text(string.format("Content guard: %d save fixes, %d blocked builds", #guard.fixes, guard.skipped))
    if imgui.tree_node("Log") then
        for _, line in ipairs(state.log) do imgui.text(line) end
        imgui.tree_pop()
    end
    imgui.tree_pop()
end)

-- console access for testing
_G.BetaSaveImport = { start = start_import, begin = begin_import, confirm = confirm_choice, cancel = cancel_choice,
                      state = state, guard = guard, sanitize = sanitize_slots, seikret_type_ok = seikret_type_ok,
                      ids = ids, snapshot_ids = snapshot_ids, rename = rename, helper = helper, source = source,
                      helper_send = helper_send, take_source = take_source, clean = clean, fix_charms = fix_charms,
                      fix_insects = fix_insects, fix_layered = fix_layered, gear_report = gear_report,
                      scrub_slot = scrub_slot, scrub_system = scrub_system, charm_ok = charm_ok,
                      tidy = tidy, begin_tidy = begin_tidy }
