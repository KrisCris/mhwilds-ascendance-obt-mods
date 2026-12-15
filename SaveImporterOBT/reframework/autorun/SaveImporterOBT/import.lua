-- SaveImporterOBT/import.lua: Save Importer (Ascendance OBT), a REFramework Lua mod for the
-- Monster Hunter Wilds DLC beta. Loaded by SaveImporterOBT.lua, which draws its window.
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
-- Usage: at the beta's title screen, open the REFramework menu, then "Save Importer (Ascendance
-- OBT)" -> "Open the window". The window walks through four steps:
--   1. Find your save: "Choose folder..." opens a Windows folder picker at the base game's save
--      folder (Steam\userdata\<id>\2246340\remote\win64_save). The mod checks that
--      data00-1.bin (settings) and data001Slot.bin (hunters) are there and copies them to
--      reframework/data/save_import/. The base game's folder is only read. A save only loads
--      under the Steam ID that saved it: when another Steam account saved it (a friend's save,
--      or a beta that runs under another Steam ID), the copies are converted for the account
--      that plays the beta. The step says whose save it is (account numbers are never shown).
--   2. Back up and load: backs up the beta's saves to
--      reframework/data/beta_save_backup/auto_<date>_<time>/, imports the base game's settings,
--      and reads its hunters. The import then waits for you. If the beta's save folder isn't
--      found where Steam keeps it, this step asks for it with a folder picker
--      and remembers it, or, after a second click, goes on without a backup.
--   3. Choose a hunter: tick the base game hunter to import. It goes into beta slot 1, which must
--      already hold a beta hunter (its online IDs are kept). Optionally give it new names, then
--      press Import. Cancel restores the backup.
--   4. Import: when it reports success, start the game from the title screen (no restart needed:
--      Start keeps only the current hunter, beta slot 1, and drops the full game's other hunters,
--      which were loaded but never written). One import per game session.
--   Steps 1 and 2 use the BetaSaveImportHelper plugin (reframework/plugins). Without it, copy the
--   two files into reframework/data/save_import/ yourself and back up the beta's saves first.
--   Keep this mod installed afterwards: its content guard (below) repairs base-game references the
--   beta can't build, e.g. Seikret outfits, which otherwise crash the beta at the title screen,
--   and name card photos the beta has no file for.
--
-- Online IDs: each hunter carries a HunterId / HunterShortId that identifies it to Capcom's
-- servers, and the system save stores your account's server UserId. The import keeps the beta's
-- own values: each imported hunter gets the IDs of the beta hunter that was in that slot, so the
-- beta's servers see the same hunter with new progress and never receive the base game's IDs.
-- The IDs themselves stay out of the log (people share it); the beta's values before the import
-- are kept in reframework/data/save_import/beta_ids_before_import.txt.
--
-- Choosing hunters: the converter (cFlow_LoadAndSplitUserCharSlot) saves the settings, loads the
-- old hunters file, then writes the three slots with app.cWriteUserCharSlotsUpdater. The mod lets it
-- check beta slot 1 right away (that also switches the save service back to the beta's own saves;
-- the game can stop responding for up to two minutes during that switch, so it happens before you
-- choose rather than after; the log records how long it took), then holds
-- the updater before its first write until you choose, then moves every slot you didn't tick
-- from "RequestWrite" straight to "DoneWrite", the path the game uses for slots it must not
-- overwrite.
--
-- Optional new names: tick "Give the imported hunter new names" and type a hunter and/or Palico
-- name before importing. They are written into every imported hunter (cBasicParam.CharName /
-- OtomoName) just before the converter saves it; an empty box keeps the imported name.
--
-- Clean-up: each imported hunter loses the base game's online and social data (other players
-- met, followed, blocked or in your records; server session, squad and login-bonus data), and
-- references to gear the beta doesn't have (weapon charms: the beta has none) are reset. Photos on
-- the name card are reset too: they are separate save files the import doesn't bring over. See
-- "Clean-up of the imported data" below; the log lists everything that was changed.

local IMPORT_DIR_REL = "save_import/"                         -- for io.open (relative to reframework/data)
local IMPORT_MOUNT = "./reframework/data/save_import"         -- for the save service (relative to game folder)
local TARGET = 0   -- the beta slot the chosen hunter goes into (beta slot 1: the beta keeps one hunter)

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
    backup_from = nil,        -- the beta save folder it was made from (restore puts it back there)
    backup_failed = nil,      -- why the last backup failed
    no_backup = false,        -- this import runs without a backup (the player confirmed it twice)
    base = {},                -- [slot] = summary of the base game's hunter (read once loaded)
    chosen = {},              -- [slot] = true: write this beta slot (only TARGET)
    source = nil,             -- the base slot whose hunter goes into TARGET
    pick = {},                -- [slot] = checkbox state in the UI
    skipped = {},             -- [slot] = true once a slot write was skipped
    failed_before_choice = false,
}

-- a folder path (or any text) with the Steam account number hidden, for the log and the window
local function shown_path(p)
    return (tostring(p):gsub("([Uu][Ss][Ee][Rr][Dd][Aa][Tt][Aa][\\/]+)%d+", "%1***"))
end

local function L(fmt, ...)
    local ok, s = pcall(string.format, fmt, ...)
    s = shown_path(os.date("[%H:%M:%S] ") .. (ok and s or tostring(fmt)))
    state.log[#state.log + 1] = s
    if #state.log > 40 then table.remove(state.log, 1) end
    log.info("[SaveImporterOBT] " .. s)
end

-- the status shown in the window; tone (info / ok / warn / error) and title colour and head it
local function set_status(text, tone, title)
    text = shown_path(text)
    state.status, state.tone, state.tone_title, state.tone_text = text, tone or "info", title, text
end

-- frames drawn so far (tells a game that stopped responding from one that was only waiting)
local frames = 0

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
-- chosen folder and the beta save backup/restore are done by the plugin. Its helper_info.json
-- also lists the files in the beta's save folder (for the content guard's photo check).
-- One request at a time: save_import/helper_request.txt (key=value lines, "end=1" last) ->
-- save_import/helper_result.json.
--
-- The beta's save folder: the plugin takes the folder the game's own Steam API points at, then
-- the folder the player chose (import_config.json "beta_folder", sent with every request as
-- "beta="), then Steam's records, then the usual folder under %APPDATA% for a beta started
-- without Steam. When none of these has its saves, step 2 offers the folder picker, or an import
-- without a backup.
--
-- A save only loads under the Steam ID that wrote it. The plugin's "check" also tells whose save
-- it is ("owner"): when another Steam account than the one the beta plays as saved it, the plugin
-- re-signs its copies in save_import for the beta's account (the full game's files are only read).
-- Finding that account can take a while; the plugin's helper_progress.json says how far it is.
---------------------------------------------------------------------------------------------
local HELPER_REQ = IMPORT_DIR_REL .. "helper_request.txt"
local HELPER_RES = IMPORT_DIR_REL .. "helper_result.json"
local HELPER_INFO = IMPORT_DIR_REL .. "helper_info.json"
local HELPER_PROGRESS = IMPORT_DIR_REL .. "helper_progress.json"
local CONFIG = IMPORT_DIR_REL .. "import_config.json"

local helper = { alive = nil, info = nil, pending = nil, seq = 0, info_at = 0, progress = nil }
-- owner: whose save it is, from the plugin's check ("same", "resigned", "unknown", "beta_unknown",
-- "unreadable"; nil from an older plugin)
local source = { folder = nil, ok = false, files = nil, message = nil, checked = false, owner = nil }
-- step 2: the beta save folder picker's last complaint, and the "import without a backup" question
local beta_ui = { message = nil, asking = false }

local function load_json(rel)
    if not file_exists(rel) then return nil end
    local ok, t = pcall(json.load_file, rel)
    return ok and type(t) == "table" and t or nil
end

-- import_config.json: folder = the full game's save folder (step 1), beta_folder = the beta's
-- save folder the player chose (step 2)
local config = load_json(CONFIG) or {}
local function save_config() pcall(json.dump_file, CONFIG, config) end

-- a request value is one line
local function req_value(v) return (tostring(v):gsub("[\r\n]", " ")) end

-- extra: more key = value lines for the request
local function helper_send(op, path, on_done, timeout, extra)
    if helper.pending then return false end
    helper.seq = helper.seq + 1
    local id = string.format("%d-%d", os.time(), helper.seq)
    local f = io.open(HELPER_REQ, "w")
    if not f then
        on_done({ status = "error", message = "couldn't write the request for the helper plugin" })
        return false
    end
    f:write("id=", id, "\nop=", op, "\n")
    if path then f:write("path=", req_value(path), "\n") end
    if type(config.beta_folder) == "string" and config.beta_folder ~= "" then
        f:write("beta=", req_value(config.beta_folder), "\n")
    end
    for k, v in pairs(extra or {}) do f:write(k, "=", req_value(v), "\n") end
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
        helper.progress = nil
        local ok, e = pcall(p.on_done, r)
        if not ok then L("helper %s answer handling failed: %s", p.op, tostring(e)) end
    elseif p.timeout and os.time() - p.since > p.timeout then
        helper.pending = nil
        helper.progress = nil
        pcall(p.on_done, { status = "timeout", message = "the helper plugin didn't answer" })
    elseif (p.op == "check" or p.op == "pick") and p.frames % 30 == 0 then
        local g = load_json(HELPER_PROGRESS)
        helper.progress = g and g.id == p.id and type(g.text) == "string" and g.text ~= "" and g or nil
    end
end

local function remember_folder(folder)
    config.folder = folder
    save_config()
end

-- the source folder result from "pick" or "check"
local function take_source(r)
    if r.status == "cancel" then return end
    source.checked = true
    source.ok = r.status == "ok" and r.copied == true
    source.folder = r.folder or source.folder
    source.files = r.files
    source.message = r.message
    source.owner = type(r.owner) == "string" and r.owner ~= "" and r.owner or nil
    if source.ok then
        remember_folder(source.folder)
        L("base save found in %s", shown_path(source.folder))
        if source.owner then
            local by = type(r.owner_found_by) == "string" and r.owner_found_by ~= "" and (", found by " .. r.owner_found_by) or ""
            L("whose save: %s%s", source.owner, by)
        end
    else
        L("base save folder not usable: %s", tostring(r.message))
    end
end

-- the beta's save folder as the plugin found it, and how ("game", "chosen" or "steam"); nil = not found
local function beta_folder()
    local i = helper.info
    if i and i.beta_saves_ok and type(i.beta_saves) == "string" and i.beta_saves ~= "" then
        return i.beta_saves, i.beta_source
    end
    return nil
end

local function log_beta_folder()
    local dir, how = beta_folder()
    if dir then
        L("beta save folder: %s (%s)", shown_path(dir), tostring(how or "found"))
    else
        L("beta save folder not found")
    end
    local why = helper.info and helper.info.beta_chosen_problem
    if type(why) == "string" and why ~= "" then L("the beta save folder chosen earlier isn't used: %s", why) end
end

-- ask the plugin again where things are (helper_info.json); then_do(r) afterwards
local function refresh_info(then_do)
    return helper_send("info", nil, function(r)
        helper.info_at = os.time()
        if r.status == "ok" then helper.info = load_json(HELPER_INFO) or helper.info end
        if then_do then then_do(r) end
    end, 20)
end

-- the answer to "pick_beta" (the beta save folder picker)
local function take_beta_folder(r)
    if r.status == "cancel" then return end
    if r.status == "ok" and type(r.folder) == "string" then
        config.beta_folder = r.folder
        save_config()
        beta_ui.message = nil
        helper.info = load_json(HELPER_INFO) or helper.info -- the plugin rewrote it with this folder
        helper.info_at = os.time()
        L("beta save folder chosen: %s", shown_path(r.folder))
        log_beta_folder()
    elseif r.message == "unknown request" then
        beta_ui.message = "The helper plugin is an older version. Install the BetaSaveImportHelper.dll that came with this version of the mod."
    else
        beta_ui.message = tostring(r.message)
        L("beta save folder not usable: %s", tostring(r.message))
    end
end

-- is the plugin there? (it answers "info" within a few seconds of the game starting)
if type(config.folder) == "string" then source.folder = config.folder end
helper_send("info", nil, function(r)
    helper.alive = r.status == "ok"
    helper.info = load_json(HELPER_INFO)
    helper.info_at = os.time()
    if not helper.alive then
        L("helper plugin not available (%s); manual mode", tostring(r.message))
    else
        log_beta_folder()
    end
end, 20)
re.on_frame(function()
    frames = frames + 1
    helper_poll()
end)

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

-- A new managed string that the save data will own. Writing the pointer into a field doesn't take a
-- reference, so the string gets a permanent extra one, and the script also keeps it in kept_strings
-- for the rest of the session. Whether a write worked is checked by reading the field back, not by
-- the count: some REFramework builds report a new string's count as 4294967295 (-1 read unsigned)
-- and 1 after add_ref_permanent. The old string in that field is left alone (a few leaked bytes).
local kept_strings = {}
local ref_note_done = false
local function ref_count(s) -- signed 32-bit, or nil
    local ok, n = pcall(s.get_reference_count, s)
    if not ok or math.type(n) ~= "integer" then return nil end
    n = n & 0xFFFFFFFF
    return n >= 0x80000000 and n - 0x100000000 or n
end
local function owned_str(text)
    local ok, s = pcall(sdk.create_managed_string, text)
    if not ok or not s then
        error(string.format("could not create a string (%d characters)%s", utf8.len(text) or #text,
            ok and "" or ": " .. tostring(s)))
    end
    local before = ref_count(s)
    if s.add_ref_permanent then s:add_ref_permanent() else s:add_ref() end
    kept_strings[#kept_strings + 1] = s
    local after = ref_count(s)
    if not ref_note_done and before and after and after <= before then
        ref_note_done = true
        L("note: new strings' reference count stays at %d here; the script keeps them alive instead", after)
    end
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
    -- fail now, not halfway through the import, if new strings can't be made or don't read back
    if owned_str("BetaSaveImport check"):call("ToString") ~= "BetaSaveImport check" then
        error("a new string reads back wrong")
    end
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
    local hunters = 0
    for i = 0, 2 do if snap.slots[i].active ~= 0 then hunters = hunters + 1 end end
    L("noted the beta's online IDs (account and %d hunters) in save_import/beta_ids_before_import.txt", hunters)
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
    L("ID carry-over: settings %s the beta's account ID", before == guid_str(s.uid_lo, s.uid_hi) and "already had" or "now keep")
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
        L("ID carry-over: slot %d now keeps the beta hunter's online IDs", slot + 1)
    else
        L("ID carry-over: slot %d already had the beta hunter's online IDs", slot + 1)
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
--
-- Name card photos: the name card can show two photo panels and a photo background. The photos
-- are separate save files (see fix_photos), which the import doesn't bring over, so they are reset
-- to what a hunter made in the beta has: no photo panels and the first background.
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

-- Name card photos --------------------------------------------------------------------------
-- The name card (cUserSaveParam._HunterProfile) points at up to three photos:
--   part 0 / 1: a picture panel, a _ProfileTop._SetWidget entry of type PICTURE whose
--               IntParams[0] is 0 (first photo) or 1 (second photo);
--   part 2:     the background, when CurrentBackground is BG_SELECT_PHOTO.
-- Each photo is its own save file (app.savedata.cHunterProfilePhotoData) with file index
-- 101 + hunter slot + 10 * part (SaveDataManager.systemRequestHunterProfilePhotoLoad). The game
-- reads them when the hunter goes online (the profile upload) and when a name card is shown; a
-- missing file gives "couldn't read the photo set in the hunter profile" (notify window
-- RefSystem_MR_001, shown by cFlowHunterProfilePhotoLoad on NO_DATA).
-- A reset panel gets the game's own cProfileWidgetParam.initialize(), as removeWidget() does and
-- as every panel of a new hunter has; the background goes back to BG_000, cHunterProfileParam's
-- init() value.
local PHOTO = nil
local PHOTO_PART = { [0] = "first photo panel", [1] = "second photo panel", [2] = "photo background" }

local function photo_ids()
    if not PHOTO then
        local function enum(tn, name) return sdk.find_type_definition(tn):get_field(name):get_data(nil) end
        PHOTO = {
            picture = enum("app.HunterProfileDef.WIDGET_TYPE_Fixed", "PICTURE") & 0xFFFFFFFF,
            bg_photo = enum("app.HunterProfileDef.BG_ID_Fixed", "BG_SELECT_PHOTO"),
            bg_default = enum("app.HunterProfileDef.BG_ID_Fixed", "BG_000"),
        }
    end
    return PHOTO
end

-- reset the photos on a hunter's name card; part = 0, 1 or 2 for one of them, nil for all.
-- Returns how many were reset and their names.
local function fix_photos(us, part)
    local hp = us:get_field("_HunterProfile")
    if not hp then return 0, {} end
    local P, n, what = photo_ids(), 0, {}
    local top = hp:get_field("_ProfileTop")
    for _, w in ipairs(elems(top and top:get_field("_SetWidget"))) do
        if (w:get_field("TypeFixed") & 0xFFFFFFFF) == P.picture then
            local ip = w:get_field("IntParams")
            local which = (ip and ip:get_size() > 0) and ip:read_dword(0x20) or 0
            if part == nil or part == which then
                w:call("initialize")
                n = n + 1
                what[#what + 1] = PHOTO_PART[which] or ("photo panel " .. tostring(which))
            end
        end
    end
    if (part == nil or part == 2) and hp:get_field("CurrentBackground") == P.bg_photo then
        hp:set_field("CurrentBackground", P.bg_default)
        n = n + 1
        what[#what + 1] = PHOTO_PART[2]
    end
    return n, what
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

-- Layered armor ownership. cEquipParam._OuterArmorFlags holds one bit per armor piece and gender,
-- at gender * (series count * 5) + series * 5 + part (cEquipParam.getOuterArmorFlagIndex). The beta
-- has more armor series than the base game (497 against 241), so its female block starts later: a
-- base save's female bits land where the beta keeps male bits for its new series, and a female
-- hunter's layered armor from the base game all reads as not owned (the armor itself and its
-- "crafted" flags are fine). This moves those bits to the beta's place; returns how many moved.
-- A bit stays put when the hunter also made the male armor the beta reads there, because then the
-- beta set that bit itself. Once moved, nothing is left in the old place, so running it again
-- changes nothing.
local BASE_ARMOR_SERIES = 241       -- app.ArmorDef.SERIES.MAX in the base game
local m_outer_index = sdk.find_type_definition("app.savedata.cEquipParam"):get_method("getOuterArmorFlagIndex(app.ArmorDef.ARMOR_PARTS, app.ArmorDef.SERIES, app.CharacterDef.GENDER)")
local m_armor_flag = sdk.find_type_definition("app.ArmorUtil"):get_method("getArmorFlag(app.savedata.cArmorFlagParam, app.ArmorDef.ARMOR_PARTS, app.ArmorDef.SERIES)")

local function fix_outer_flags(us)
    local eq = us:get_field("_Equip")
    local bits = eq and eq:get_field("_OuterArmorFlags")
    if not bits then return 0 end
    local new0 = m_outer_index:call(eq, 0, 0, 1)     -- female helm of series 0, where the beta keeps it
    local old0 = BASE_ARMOR_SERIES * 5                -- the same bit in the base game's layout
    if not new0 or new0 <= old0 or new0 + old0 > bits:call("getMaxElement") then return 0 end
    local male = eq:get_field("_ArmorMaleFlagParam")
    local made = male and male:get_field("_ArmorCreatedParam")
    local beta_series = new0 // 5
    local moved = 0
    for s = 0, BASE_ARMOR_SERIES - 1 do
        for p = 0, 4 do
            local old = old0 + s * 5 + p
            if bits:call("isOn(System.Int32)", old) then
                local ms = BASE_ARMOR_SERIES + s    -- the male armor the beta reads at this bit
                local own = ms < beta_series and made and m_armor_flag:call(nil, made, p, ms)
                if not own then
                    bits:call("on(System.Int32)", new0 + s * 5 + p)
                    bits:call("off(System.Int32)", old)
                    moved = moved + 1
                end
            end
        end
    end
    return moved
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

local function scrub_system(sc)
    local n = reset_record("block list", sc:get_field("_BlockUserList"))
    local sdr = sc:get_field("ServerDeleteRequest")
    if sdr then
        local pending, missed = 0, 0
        for i = 0, sdr:get_size() - 1 do
            if text_of(sdr:get_element(i)) ~= "NONE" then
                sdr:write_qword(0x20 + 8 * i, owned_str("NONE"):get_address())
                if text_of(sdr:get_element(i)) == "NONE" then pending = pending + 1 else missed = missed + 1 end
            end
        end
        if pending > 0 then note("cleared %d pending base-game server delete requests", pending) end
        if missed > 0 then note("couldn't clear %d base-game server delete requests (the new value didn't stick)", missed) end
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
    if charms > 0 then note("slot %d: %d pendant references reset to no pendant (the beta has no pendants)", slot + 1, charms) end
    local insects = fix_insects(us)
    if insects > 0 then note("slot %d: %d Kinsect appearance fields set to the beta's default", slot + 1, insects) end
    local photos, which = fix_photos(us)
    if photos > 0 then
        note("slot %d: name card photos reset (%s); the full game's photos aren't brought over", slot + 1, table.concat(which, ", "))
    end
    local layered = fix_layered(us)
    local unknown = gear_report(us)
    L("slot %d clean-up: %d online/social entries cleared, %d pendant, %d Kinsect, %d photo, %d layered fixes; %d unknown items kept",
        slot + 1, social, charms, insects, photos, layered, unknown)
end

local function clean_imported_system()
    if clean.system_done then return end
    clean.system_done = true
    local sc = sys_common(sdk.get_managed_singleton("app.SaveDataManager"))
    if not sc then L("clean-up: no settings data to clean!") return end
    local n = scrub_system(sc)
    L("settings clean-up: %d entries cleared", n)
    local ok, last = pcall(sc.get_field, sc, "LastUserIndex")
    if ok and last ~= nil and last ~= TARGET then
        sc:set_field("LastUserIndex", TARGET)
        L("settings: last played slot index %s -> %d (the imported hunter's slot)", tostring(last), TARGET)
    end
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
                local beta = ids.snap and ids.snap.slots[TARGET]
                -- preselect the first base hunter, if beta slot 1 holds a beta hunter to replace
                state.pick[i] = (not picked_one) and state.base[i].active and beta ~= nil and beta.active ~= 0
                if state.pick[i] then picked_one = true end
            end
            state.stage = "choose"
            set_status("Choose the hunter to import.")
            state.wait = { from = os.clock(), frames = frames }
            L("base game hunters loaded; waiting for your choice")
        end
        local u = sdk.to_managed_object(args[2])
        local phase = u and u:get_field("_Phase") or 0
        state.upd_phase, state.upd_slot = phase, u and u:get_field("_SlotIndex") or 0
        if state.wait and phase >= 2 then
            L("the beta's save slots were ready after %.1f s (%d frames drawn meanwhile)",
                os.clock() - state.wait.from, frames - state.wait.frames)
            state.wait = nil
        end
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
-- tone: how the finished restore is shown ("warn" after a cancel, "error" after a failure)
local function restore_backup(why, tone, title)
    if state.no_backup then
        state.stage = "idle"
        set_status(why .. " There was no backup to put back (you imported without one), so the beta's settings (options, controls) may already be the full game's" ..
            (tone == "warn" and "" or ", and the beta's saves may be damaged") ..
            ". Quit the beta now (without playing). If you copied the beta's save files yourself, put them back before you start it again.", tone or "error", title)
        return
    end
    if not (helper.alive and state.backup) then
        state.stage = "idle"
        set_status(why .. " Your beta settings may already be replaced: put your own backup of the beta's saves back, then restart the beta.", "error", title)
        return
    end
    state.stage = "restoring"
    set_status(why .. " Putting your beta saves back from the backup...")
    -- back into the folder the backup came from (an older plugin answers without "from")
    local into = state.backup_from or "the beta's save folder"
    local sent = helper_send("restore", state.backup, function(r)
        state.stage = "idle"
        if r.status == "ok" then
            L("restored %s beta save files from %s", tostring(r.restored), state.backup)
            set_status(why .. " Your beta saves were put back from the backup. Quit the beta now (without playing) and start it again.", tone or "error", title)
        else
            L("restore failed: %s", tostring(r.message))
            set_status(why .. " Putting the backup back FAILED (" .. tostring(r.message) .. "). Quit the beta and copy the files from " ..
                state.backup .. " back into " .. into .. ".", "error", title)
        end
    end, 60, { to = state.backup_from })
    if not sent then
        state.stage = "idle"
        set_status(why .. " Couldn't ask the helper plugin to put the backup back. Quit the beta and copy the files from " ..
            state.backup .. " back into " .. into .. ".", "error", title)
    end
end

-- Called (from the always-installed endSaveFlow hook below) when any save flow finishes.
local function on_save_flow_end(r)
    if not state.importing then return end
    state.importing = false
    pcall(redirect_off)
    L("save flow ended, result=%d", r)
    local stage = state.stage
    if stage == "cancelling" then
        restore_backup("Import cancelled.", "warn", "Import cancelled")
        return
    end
    if r ~= 1 or stage ~= "writing" then
        L("import failed (result %d, stage %s)", r, stage)
        restore_backup("The import failed (result " .. tostring(r) .. ", see Details and log).", "error", "The import failed")
        return
    end
    state.stage = "idle"
    state.finished = true
    local missing = {}
    if not ids.applied.system then missing[#missing + 1] = "settings" end
    for i = 0, 2 do
        if state.chosen[i] and not ids.applied[i] then missing[#missing + 1] = "slot " .. (i + 1) end
    end
    if #missing > 0 then L("ID carry-over NOT applied to: %s", table.concat(missing, ", ")) end
    -- Start (TitleController.cTitleMenu -> releaseUnusedUserCharSlotsMemoryData) keeps only the slot
    -- at _CurrentUserDataIndex; the import doesn't change it, so it should still be beta slot 1
    local okc, cur = pcall(function()
        return sdk.get_managed_singleton("app.SaveDataManager"):get_field("_CurrentUserDataIndex")
    end)
    L("after the import: current hunter slot index %s (beta slot 1 is %d)", okc and tostring(cur) or "unknown", TARGET)
    local renamed = 0
    for _ in pairs(rename.done) do renamed = renamed + 1 end
    if #missing > 0 then
        set_status("The hunter was imported, but the beta's online IDs were not kept for " .. table.concat(missing, ", ") ..
            ". Stay offline, and put back " .. (state.backup and ("the backup in " .. state.backup) or "your own copy of the beta's save files") ..
            ".", "error", "Imported with a problem")
    elseif rename.on and renamed == 0 then
        set_status("The hunter was imported, but the new names were not applied (see Details and log). Rename in the game, or import again.",
            "warn", "Imported without the new names")
    else
        set_status("Start the game from the title screen to play the imported hunter.", "ok", "Import finished")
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
--
-- It also moves a female hunter's layered armor flags from the base game's layout to the beta's
-- (see fix_outer_flags), so layered armor made in the base game shows as owned.
--
-- Name card photos (hunters imported before 1.0.2 still point at the full game's photos, which
-- the beta doesn't have). At hunter login the game uploads the name card
-- (cGUIHunterProfileController.requestUpload builds it from the save right then); a photo it
-- can't load sends that upload to its FailLoad step and the login to an app error. Players with
-- such hunters reported the "couldn't read the photo set in the hunter profile" message, a black
-- screen after the server check and a crash entering the lobby. So, after every save load and
-- just before that upload, a photo panel or background whose save file isn't in the beta's save
-- folder is reset as on import (fix_photos); the change is written on the game's next save.
-- Name card photo i (hunter slot + 10 * part) is the file "SS<n>_data<101 + i>Slot.bin"; the
-- helper plugin lists the folder in helper_info.json when the game starts. Without that list
-- nothing is cleared up front, and once the game saves a name card photo in this session the
-- list is out of date, so the check stops until the next start: a photo set in the beta stays.
-- Fallback: when a photo load ends with NO_DATA (the message), that photo is reset too.
---------------------------------------------------------------------------------------------
local guard = { fixes = {}, skipped = 0, skip_ret = false }

-- true / false = name card photo `index` has / hasn't a save file; nil = can't tell
local photo_files = { off = false }
local function photo_file_exists(index)
    if photo_files.off then return nil end
    local files = helper.info and helper.info.beta_files
    if type(files) ~= "table" then return nil end
    local want, settings, found = string.format("data%03dslot.bin", 101 + index), false, false
    for _, f in ipairs(files) do
        local n = tostring(f):lower()
        if n:find("data00-1.bin", 1, true) then settings = true end
        if n == want or n:match("^ss%d+_(.+)$") == want then found = true end
    end
    if not settings then return nil end -- no beta save in that folder: don't trust the list
    return found
end

local function clear_missing_photos(reason)
    if state.importing then return end -- the slots in memory are the full game's then
    local sdm = sdk.get_managed_singleton("app.SaveDataManager")
    if not sdm then return end
    for slot = 0, 2 do
        local ok, us = pcall(sdm.call, sdm, "getUserSaveData", slot)
        if ok and us and us:get_field("Active") ~= 0 then
            for part = 0, 2 do
                if photo_file_exists(slot + 10 * part) == false then
                    local n, which = fix_photos(us, part)
                    if n > 0 then
                        local msg = string.format("slot %d: %s reset; its photo file isn't in the beta's save folder (%s)",
                            slot + 1, table.concat(which, ", "), reason)
                        guard.fixes[#guard.fixes + 1] = msg
                        L("%s", msg)
                    end
                end
            end
        end
    end
end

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
                local msg = string.format("slot %d: %d pendant references reset to no pendant; the beta has no pendants (%s)", i + 1, nc, reason)
                guard.fixes[#guard.fixes + 1] = msg
                L("%s", msg)
            elseif not okc then
                L("pendant check error (slot %d): %s", i + 1, tostring(nc))
            end
            local okl, nl = pcall(fix_outer_flags, us)
            if okl and nl > 0 then
                local msg = string.format("slot %d: %d female layered armor pieces moved to the beta's layout, so they show as owned again (%s)", i + 1, nl, reason)
                guard.fixes[#guard.fixes + 1] = msg
                L("%s", msg)
            elseif not okl then
                L("layered armor check error (slot %d): %s", i + 1, tostring(nl))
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
    local okp, ep = pcall(clear_missing_photos, reason)
    if not okp then L("name card photo file check error: %s", tostring(ep)) end
end

-- The end of a name card photo load (cFlowHunterProfilePhotoLoad's callback, which shows the
-- message on NO_DATA). _HunterProfilePhotoSaveDataCache.Index is the photo being read:
-- hunter slot + 10 * part.
local NO_DATA = 3 -- ace.SaveDataManagerBase.ERROR_TYPE
local function on_photo_loaded(data)
    if not data or data:get_field("<Result>k__BackingField") == 1 then return end -- 1 = SUCCESS
    if data:get_field("<Error>k__BackingField") ~= NO_DATA then return end
    local sdm = sdk.get_managed_singleton("app.SaveDataManager")
    local cache = sdm and sdm:get_field("_HunterProfilePhotoSaveDataCache")
    local idx = cache and cache:get_field("Index")
    if not idx or idx < 0 then return end
    local slot, part = idx % 10, idx // 10
    if slot > 2 or part > 2 then return end
    local us = sdm:call("getUserSaveData", slot)
    if not us or us:get_field("Active") == 0 then return end
    local n, which = fix_photos(us, part)
    if n > 0 then
        local msg = string.format("slot %d: %s reset; the beta has no save file for that photo (written on the next save)",
            slot + 1, table.concat(which, ", "))
        guard.fixes[#guard.fixes + 1] = msg
        L("%s", msg)
    end
end

local function install_guard()
    local SDM = sdk.find_type_definition("app.SaveDataManager")
    sdk.hook(SDM:get_method("endSaveFlow"), function(args)
        local r = sdk.to_int64(args[3]) & 0xFFFFFFFF
        pcall(on_save_flow_end, r)
        pcall(sanitize_slots, "after save flow")
    end, nil)

    local ok, e = pcall(function()
        local PL = sdk.find_type_definition("app.SaveDataManager.cFlowHunterProfilePhotoLoad.<>c__DisplayClass0_0")
        local m = PL and PL:get_method("<enter>b__0")
        if not m then error("photo load callback not found") end
        sdk.hook(m, function(args)
            local okp, ep = pcall(on_photo_loaded, sdk.to_managed_object(args[3]))
            if not okp then L("name card photo check error: %s", tostring(ep)) end
        end, nil)
    end)
    if not ok then L("name card photo check not installed: %s", tostring(e)) end

    ok, e = pcall(function()
        local GC = sdk.find_type_definition("app.cGUIHunterProfileController")
        local m = GC and GC:get_method("requestUpload")
        if not m then error("name card upload not found") end
        sdk.hook(m, function(args)
            local okc, ec = pcall(clear_missing_photos, "before the name card upload")
            if not okc then L("name card photo file check error: %s", tostring(ec)) end
        end, nil)
        local n = 0
        for _, sm in ipairs(SDM:get_methods()) do
            local name = sm:get_name()
            if name == "requestPhotoDataSave" or name == "systemRequestHunterProfilePhotoSave" then
                sdk.hook(sm, function(args)
                    if not photo_files.off then
                        photo_files.off = true
                        L("the game is saving a photo; the name card photo file check is off until the next start")
                    end
                end, nil)
                n = n + 1
            end
        end
        if n == 0 then error("photo save not found") end
    end)
    if not ok then
        photo_files.off = true
        L("name card photo file check not installed: %s", tostring(e))
    end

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
        set_status("Choose your save folder first (step 1).", "error", "Can't start yet")
        return
    end
    local sdm = sdk.get_managed_singleton("app.SaveDataManager")
    if not sdm then
        state.stage = "idle"
        set_status("The game isn't ready yet. Wait at the title screen and try again.", "error", "Can't start yet")
        return
    end
    if sdm:get_field("_CurFlow") ~= nil or sdm:get_field("_NextFlow") ~= nil then
        state.stage = "idle"
        set_status("The game is saving or loading right now. Try again in a moment.", "warn", "Can't start yet")
        return
    end
    local okS, errS = pcall(snapshot_ids)
    if not okS then
        state.stage = "idle"
        set_status("Couldn't read the beta's hunters (" .. tostring(errS) .. "). Wait at the title screen and try again.", "error", "Can't start yet")
        L("ID snapshot failed: %s", tostring(errS))
        return
    end
    install_hooks()
    state.chosen, state.skipped, state.base, state.pick, state.source = {}, {}, {}, {}, nil
    state.upd_phase, state.upd_slot, state.step_label, state.wait = 0, 0, nil, nil
    clean.slot_done, clean.system_done, clean.log = nil, nil, {}
    rename.done = {}
    photo_files.off = true -- the import (or a restore) changes the save folder: its list is out of date
    state.importing = true
    state.stage = "loading"
    set_status("Bringing over your settings and reading your hunters...")
    L("starting LoadAndSplit flow")

    state.cb = state.cb or sdk.create_delegate("app.SaveDataManager.SaveDataRequestAppCallback", 1)
    state.cb[0] = function() end

    sdm:call("requestFlow_LoadAndSplitUserCharSlot", state.cb)
    local flow = sdm:get_field("_NextFlow") or sdm:get_field("_CurFlow")
    if not flow or flow:get_type_definition():get_full_name() ~= "app.SaveDataManager.cFlow_LoadAndSplitUserCharSlot" then
        state.importing = false
        state.stage = "idle"
        set_status("Couldn't start the game's save converter. Nothing was changed.", "error", "Can't start")
        L("flow not created (%s)", flow and flow:get_type_definition():get_full_name() or "nil")
        return
    end
    -- skip the in-game confirmation dialog (already confirmed here); chosen slots are overwritten
    flow:set_field("_Phase", 2)
    local upd = flow:get_field("_WriteUserCharSlotsUpdater")
    if upd then upd:set_field("_IsSkipWriteIfExists", false) end
    L("flow started")
end

-- step 2: back up the beta's saves, then start the converter. no_backup: the player confirmed
-- twice that the import goes ahead without a backup (Cancel and a failure then can't undo it)
local function begin_import(no_backup)
    if state.importing or state.stage ~= "idle" then return end
    state.finished = false
    state.backup, state.backup_from, state.backup_failed, state.no_backup = nil, nil, nil, false
    beta_ui.asking = false
    local function go()
        local ok, e = pcall(start_import)
        if not ok then
            state.stage = "idle"
            set_status("Couldn't start: " .. tostring(e), "error", "Can't start")
        end
    end
    if not helper.alive then
        go()
        return
    end
    if no_backup then
        state.no_backup = true
        L("importing WITHOUT a backup of the beta's saves (confirmed by the player)")
        go()
        return
    end
    state.stage = "backup"
    set_status("Backing up your beta saves...")
    local sent = helper_send("backup", nil, function(r)
        if r.status ~= "ok" then
            state.stage = "idle"
            state.backup_failed = tostring(r.message)
            L("backup failed: %s", tostring(r.message))
            if r.reason == "no_folder" then
                set_status("The beta's save folder wasn't found where Steam keeps it, so nothing was backed up or changed. Choose the beta's save folder in step 2, or import without a backup.",
                    "error", "Backup failed")
                refresh_info(log_beta_folder)
            else
                set_status("The backup failed (" .. tostring(r.message) .. "). Nothing was changed.", "error", "Backup failed")
            end
            return
        end
        state.backup = r.backup
        state.backup_from = type(r.from) == "string" and r.from or nil
        L("beta saves backed up: %s files from %s (%s) to %s", tostring(r.files), shown_path(r.from or "the beta's save folder"),
            tostring(r.source or "?"), tostring(r.backup))
        go()
    end, 60)
    if not sent then
        state.stage = "idle"
        set_status("The helper plugin is busy. Try again in a moment.", "warn", "Can't start yet")
    end
end

-- any base hunter can be imported; it goes into beta slot 1, which must hold a beta hunter
-- (that hunter's online IDs are kept)
local function target_ready()
    local beta = ids.snap and ids.snap.slots[TARGET]
    return beta ~= nil and beta.active ~= 0
end

local function importable(i)
    local b = state.base[i]
    return b and b.active and target_ready()
end

-- The slot writer saves beta slot N from entry N of the loaded hunter list. To put base hunter
-- src into beta slot dst, the two entries trade places; only dst is written, so the hunter that
-- moves to src is never saved.
local function move_hunter(src, dst)
    local sdm = sdk.get_managed_singleton("app.SaveDataManager")
    local usd = sdm:get_field("_UserSaveData")
    local arr = usd and usd:get_field("_Data")
    if not arr then error("the loaded hunters aren't there") end
    local a, b = arr[src], arr[dst]
    if not a or not b then error("a hunter slot isn't loaded") end
    arr[dst] = a
    arr[src] = b
    local now = sdm:call("getUserSaveData", dst)
    if not now or now:get_address() ~= a:get_address() then
        arr[dst], arr[src] = b, a
        error("the game didn't take the change")
    end
end

local function picked_count()
    local n = 0
    for i = 0, 2 do
        if state.pick[i] and importable(i) then n = n + 1 end
    end
    return n
end

-- step 3
local function confirm_choice()
    if state.stage ~= "choose" then return end
    local rp = rename_problem()
    if rp then set_status("Can't import yet: " .. rp .. ".", "warn") return end
    local src
    for i = 0, 2 do
        if state.pick[i] and importable(i) then src = i break end
    end
    if not src then set_status("Tick a hunter to import, or press Cancel.", "warn") return end
    if src ~= TARGET then
        local ok, e = pcall(move_hunter, src, TARGET)
        if not ok then
            set_status("Couldn't put that hunter into beta slot 1 (" .. tostring(e) .. ").", "error", "Can't import")
            L("moving base slot %d into beta slot %d failed: %s", src + 1, TARGET + 1, tostring(e))
            return
        end
    end
    state.chosen = { [TARGET] = true }
    state.source = src
    state.stage = "writing"
    set_status("Writing your hunter...")
    L("importing base slot %d into beta slot %d", src + 1, TARGET + 1)
end

local function cancel_choice()
    if state.stage ~= "choose" then return end
    state.chosen = {}
    state.stage = "cancelling"
    set_status("Cancelling...")
    L("import cancelled at the hunter choice")
end

---------------------------------------------------------------------------------------------
-- UI
--
-- The REFramework menu has a short entry that opens the mod's own window. The window lays the
-- import out as four numbered steps, each in its own card, with the progress and the result
-- above them and the log under "Details and log". While the import is working, the window stays
-- up with the REFramework menu closed, so the progress stays visible.
---------------------------------------------------------------------------------------------
local function source_ready()
    if helper.alive then return source.ok end
    return file_exists(IMPORT_DIR_REL .. "data00-1.bin") and file_exists(IMPORT_DIR_REL .. "data001Slot.bin")
end

-- where the import is: fraction done (0-1) and what it is doing now
local FLOW_TYPE = "app.SaveDataManager.cFlow_LoadAndSplitUserCharSlot"

local function flow_phase()
    local sdm = sdk.get_managed_singleton("app.SaveDataManager")
    local f = sdm and (sdm:get_field("_CurFlow") or sdm:get_field("_NextFlow"))
    if f and f:get_type_definition():get_full_name() == FLOW_TYPE then return f:get_field("_Phase") end
    return nil
end

local function switching_back()
    return state.stage == "choose" and (state.upd_phase or 0) < 2
end

local function progress_info()
    local st = state.stage
    if st == "backup" then return 0.05, "Backing up your beta saves" end
    if st == "loading" then
        local p = flow_phase() or 2
        if p < 6 then return 0.10 + 0.05 * (p - 2), "Bringing over your game settings" end
        return 0.35, "Reading the hunters in your save"
    end
    if st == "choose" then
        if switching_back() then return 0.45, "Switching the game back to the beta's saves" end
        return 0.50, "Waiting for you to choose the hunter"
    end
    if st == "writing" or st == "cancelling" then
        local s = math.min(state.upd_slot or 0, 2)
        local ph = math.min(state.upd_phase or 0, 4)
        local what = st == "cancelling" and "Cancelling: leaving beta slot %d as it is"
            or (state.chosen[s] and "Writing your hunter into beta slot %d" or "Finishing up")
        return 0.50 + 0.45 * (s + ph / 4) / 3, string.format(what, s + 1)
    end
    if st == "restoring" then return 0.95, "Putting your beta saves back from the backup" end
    return nil
end

local U = require("SaveImporterOBT.ui")
local C, TONE, em = U.C, U.TONE, U.em
local para, heading, right_tag, button = U.para, U.heading, U.right_tag, U.button
local card_begin, card_end = U.card_begin, U.card_end
local ui = { err = nil }

-- the Steam account number in a Steam\userdata\<account>\... path
local function account_of(p)
    return p and tostring(p):match("[Uu][Ss][Ee][Rr][Dd][Aa][Tt][Aa][\\/](%d+)[\\/]") or nil
end

-- whose save the checked folder holds, against the Steam account the beta plays as (the
-- plugin's "owner"; account numbers are never shown)
local OWNER_LINE = {
    same = { "Saved by the Steam account that plays this beta.", "ok" },
    resigned = { "Saved by another Steam account than the one that plays this beta. The mod converted its copy of this save for this beta's account; the full game's save isn't changed.", "ok" },
    unknown = { "Saved by another Steam account than the one that plays this beta, and the mod couldn't tell which one, so it can't convert this save and it may not load. Check that this is the save you want.", "warn" },
    beta_unknown = { "The mod couldn't tell which Steam account plays this beta. If this save is from another Steam account, it may not load.", "warn" },
    unreadable = { "The mod couldn't tell which Steam account saved this, so it may not load in this beta.", "warn" },
}

local function owner_line()
    if source.checked and source.owner then
        local o = OWNER_LINE[source.owner]
        if o then return o[1], C[o[2]] end
        return nil
    end
    -- not checked yet with this plugin, or an older plugin: compare the Steam\userdata account folders
    if source.checked or ((helper.info and helper.info.version or 0) < 4) then
        local mine = account_of(source.folder)
        local beta = helper.info and account_of(helper.info.beta_saves)
        if mine and beta then
            if mine == beta then return "Steam account: the one that plays this beta.", C.ok end
            return "Steam account: not the one that plays this beta. Check that this is the save you want.", C.warn
        end
    end
    return nil
end

local WORKING = { backup = true, loading = true, writing = true, cancelling = true, restoring = true }
local STEPS = { "Find your save", "Back up and load", "Choose a hunter", "Import" }

-- the step the import is on; 5 = all done
local function current_step()
    local st = state.stage
    if st == "writing" or st == "cancelling" or st == "restoring" then return 4 end
    if st == "choose" then return 3 end
    if st == "backup" or st == "loading" then return 2 end
    if state.finished then return 5 end
    return source_ready() and 2 or 1
end

local function card_title(n, title, now)
    heading(string.format("%d   %s", n, title), n > now and C.muted or C.text)
    if n < now then right_tag("Done", C.ok) end
end

local function draw_steps(now)
    local e = em()
    imgui.push_style_var(17, Vector2f.new(e * 0.6, e * 0.35)) -- CellPadding
    imgui.push_style_color(47, 0xF51C1816)                     -- TableBorderLight: the window background
    if imgui.begin_table("##steps", 4, 32768 + 512) then       -- SizingStretchSame | BordersInnerV
        imgui.table_next_row()
        for i, name in ipairs(STEPS) do
            imgui.table_next_column()
            imgui.table_set_bg_color(3, i < now and C.step_done or (i == now and C.step_now or C.step_next))
            imgui.text_colored(string.format("%d  %s", i, name), i > now and C.muted or C.text)
        end
        imgui.end_table()
    end
    imgui.pop_style_color(1)
    imgui.pop_style_var(1)
end

local function draw_banner()
    if state.stage ~= "idle" then return end
    local tone = state.tone_text == state.status and TONE[state.tone or ""] or nil
    if not tone then return end
    card_begin("banner", tone.bg, tone.fg)
    heading(state.tone_title or tone.title, tone.fg)
    para(state.status)
    if state.finished then para("The window does one import per game session: to import another hunter, restart the beta first.", C.muted) end
    card_end("banner")
    imgui.spacing()
end

local function draw_progress()
    local frac, label = progress_info()
    if not frac or (state.stage == "choose" and not switching_back()) then return end
    if label ~= state.step_label then state.step_label, state.step_since = label, os.clock() end
    local secs = math.floor(os.clock() - (state.step_since or os.clock()))
    card_begin("progress")
    heading(label, C.text)
    imgui.push_style_color(43, C.accent) -- PlotHistogram
    imgui.progress_bar(frac, Vector2f.new(-1, em() * 1.4), string.format("%d%%", math.floor(frac * 100 + 0.5)))
    imgui.pop_style_color(1)
    if secs >= 3 then imgui.text_colored(string.format("%d s on this step", secs), C.muted) end
    if state.stage == "loading" or switching_back() then
        para("The game can stop responding for up to two minutes at this step. Leave it running, and don't click or drag this window until it responds again.", C.warn)
    elseif secs >= 5 then
        para("The game can stop responding for a moment while it saves. Let it finish.", C.warn)
    end
    card_end("progress")
    imgui.spacing()
end

local function draw_source_card(now)
    card_begin("source")
    card_title(1, "Find your Monster Hunter Wilds save", now)
    local idle = state.stage == "idle" and not state.importing
    if helper.alive == nil then
        para("Starting the helper plugin...", C.muted)
    elseif helper.alive then
        if now <= 1 then
            para("Choose the folder that holds your save from the full game. The mod only reads it and never changes it.", C.muted)
        end
        if source.folder then
            imgui.text_colored("Folder:", C.muted)
            imgui.same_line()
            para(shown_path(source.folder))
            -- whose save this is, against the Steam account that plays the beta
            local text, color = owner_line()
            if text then para(text, color) end
        end
        if source.checked and source.files and imgui.begin_table("##files", 4, 8192) then -- SizingFixedFit
            for _, f in ipairs(source.files) do
                imgui.table_next_row()
                imgui.table_next_column()
                imgui.text_colored(f.present and "Found" or "Missing", f.present and C.ok or C.err)
                imgui.table_next_column()
                imgui.text(f.name or "?")
                imgui.table_next_column()
                imgui.text_colored(f.role or "", C.muted)
                imgui.table_next_column()
                if f.present then
                    imgui.text_colored(string.format("%d KB, saved %s", math.floor((f.size or 0) / 1024), f.modified or "?"), C.muted)
                end
            end
            imgui.end_table()
        end
        if source.checked and source.message and not source.ok then para(source.message, C.err) end
        local busy = helper.pending and (helper.pending.op == "pick" or helper.pending.op == "check")
        local g = helper.progress ---@type table?
        if busy and g then
            -- the plugin is finding which Steam account saved this (it tries every account number)
            local frac = math.max(0, math.min(1, (tonumber(g.permille) or 0) / 1000))
            para(tostring(g.text) .. "...", C.text)
            imgui.push_style_color(43, C.accent) -- PlotHistogram
            imgui.progress_bar(frac, Vector2f.new(-1, em() * 1.2), string.format("%d%%", math.floor(frac * 100 + 0.5)))
            imgui.pop_style_color(1)
            para("Another Steam account saved this. The mod is finding which one, so it can convert its copy for this beta's account. This can take a minute or two, and the game may run slower meanwhile.", C.muted)
        elseif busy and helper.pending.op == "check" then
            para("Checking the save...", C.muted)
        elseif helper.pending and helper.pending.op == "pick" then
            para("A folder picker is open. Choose the folder there, then press \"Use this folder\".", C.warn)
        elseif idle and not state.finished then
            -- a save in the usual Steam folder is the likely choice: its button comes first, in green,
            -- and the folder picker becomes the plain one
            local def = helper.info and helper.info.base_default
            local offer_def = def and helper.info.base_default_ok and not (source.ok and source.folder == def)
            if offer_def and not source.ok then para("Found a save in the usual Steam folder.", C.ok) end
            imgui.spacing()
            if offer_def then
                if button("Use the usual Steam folder", not helper.pending, "go") then helper_send("check", def, take_source, 300) end
                imgui.same_line()
            end
            if button(source.ok and "Choose another folder..." or "Choose folder...", not helper.pending, not source.ok and not offer_def) then
                helper_send("pick", source.folder or def or "", take_source)
            end
            if not offer_def and source.folder and not source.checked then
                imgui.same_line()
                if button("Check this folder", not helper.pending, false) then helper_send("check", source.folder, take_source, 300) end
            end
        end
    else
        para("The helper plugin isn't loaded (reframework\\plugins\\BetaSaveImportHelper.dll), so do this step by hand: copy data00-1.bin and data001Slot.bin from Steam\\userdata\\<your id>\\2246340\\remote\\win64_save into the beta's reframework\\data\\save_import folder.", C.muted)
        local have = source_ready()
        imgui.text_colored(have and "Both files found." or "Files not found yet.", have and C.ok or C.warn)
    end
    card_end("source")
end

-- how the plugin found the beta's save folder
local BETA_HOW = {
    game = "Where the game saves",
    chosen = "The folder you chose",
    steam = "Found in Steam's user folder",
    appdata = "Found in your AppData folder",
}

local function pick_beta_folder()
    beta_ui.message = nil
    helper_send("pick_beta", nil, take_beta_folder, nil, { base = source.folder })
end

-- step 2: where the beta's saves are (helper plugin only)
local function draw_beta_folder(idle)
    if helper.pending and helper.pending.op == "pick_beta" then
        para("A folder picker is open. Choose the beta's save folder there, then press \"Use this folder\".", C.warn)
        return
    end
    local i = helper.info or {}
    local dir, how = beta_folder()
    if dir then
        imgui.text_colored("Beta saves:", C.muted)
        imgui.same_line()
        para(shown_path(dir))
        local line = BETA_HOW[how or ""] or "Found"
        if type(i.beta_modified) == "string" and i.beta_modified ~= "" then line = line .. ", last saved " .. i.beta_modified end
        para(line .. ".", C.muted)
    elseif helper.info then
        para("The beta's save folder wasn't found where Steam keeps it, so the mod can't back it up yet. Choose the folder that holds the beta's saves: a win64_save folder with SS4_data00-1.bin in it.", C.warn)
        -- the game may set up Steam after the plugin's first look: look again now and then
        if idle and not helper.pending and os.time() - (helper.info_at or 0) >= 15 then refresh_info() end
    end
    local why = i.beta_chosen_problem
    if type(why) == "string" and why ~= "" then para("The folder you chose earlier isn't used. " .. why, C.warn) end
    if beta_ui.message then para(beta_ui.message, C.err) end
end

local function draw_load_card(now)
    card_begin("load")
    card_title(2, "Back up and load your hunters", now)
    if now <= 2 then
        local idle = state.stage == "idle" and not state.importing
        if helper.alive ~= false then
            para("Backs up the beta's saves, brings over your game settings (options, controls) and reads the hunters in your save. No beta hunter changes until you choose in step 3.", C.muted)
            if helper.alive then draw_beta_folder(idle) end
        else
            para("Brings over your game settings (options, controls) and reads the hunters in your save. Without the helper plugin there's no automatic backup: copy the beta's save files somewhere safe first.", C.muted)
            local changed, v = imgui.checkbox("I backed up my beta saves myself", state.confirm)
            if changed then state.confirm = v end
        end
        para("Use this at the title screen. It can take up to two minutes, and the game may stop responding for part of it.", C.muted)
        imgui.spacing()
        local ready = idle and source_ready() and not helper.pending
        -- without the plugin (or before it answers) the usual button shows
        local found = beta_folder() ~= nil or not (helper.alive and helper.info)
        if helper.alive and beta_ui.asking then
            -- the second click of "import without a backup"
            heading("Import without a backup?", C.err, 1.05)
            para("Then Cancel and a failed import can't put your old beta saves back. Loading replaces the beta's settings (options, controls) with the full game's straight away, and a failed import can damage the beta's saves. Go on only if you copied the beta's save files somewhere yourself, or don't mind losing them.", C.warn)
            if button("Yes, import without a backup", ready, "danger") then begin_import(true) end
            imgui.same_line()
            if button("Back##nobackup", true, false) then beta_ui.asking = false end
        elseif not found then
            if button("Choose the beta's save folder...", idle and not helper.pending, true) then pick_beta_folder() end
            imgui.same_line()
            if button("Import without a backup...", ready, false) then beta_ui.asking = true end
        else
            if button("Back up and load hunters", ready and (helper.alive or state.confirm), true) then begin_import() end
            local _, how = beta_folder()
            if helper.alive and how ~= "game" and idle then
                imgui.same_line()
                if button("Choose another beta save folder...", not helper.pending, false) then pick_beta_folder() end
            end
            if helper.alive and state.backup_failed and idle then
                imgui.same_line()
                if button("Import without a backup...", ready, false) then beta_ui.asking = true end
            end
        end
        if idle and not source_ready() then
            imgui.same_line()
            imgui.text_colored("Finish step 1 first.", C.muted)
        end
    elseif state.backup then
        para("Beta saves backed up to " .. state.backup, C.muted)
    elseif state.no_backup then
        para("No backup was made: you chose to import without one.", C.warn)
    end
    card_end("load")
end

local function draw_choose_card(now)
    card_begin("choose")
    card_title(3, "Choose the hunter to import", now)
    if state.stage ~= "choose" then
        if now < 3 then
            para("Your hunters show up here after step 2.", C.muted)
        else
            local src = state.source
            para(src and string.format("Chosen: slot %d (%s), into beta slot %d.", src + 1,
                state.base[src] and state.base[src].name or "?", TARGET + 1) or "No hunter was chosen.", C.muted)
        end
        card_end("choose")
        return
    end
    para("Tick the hunter to bring over. It goes into beta slot 1 and takes over the online IDs of the beta hunter there.", C.muted)
    imgui.spacing()
    local e = em()
    imgui.push_style_var(17, Vector2f.new(e * 0.5, e * 0.35)) -- CellPadding
    if imgui.begin_table("##hunters", 2, 64 + 128 + 24576 + 2097152) then -- RowBg | BordersInnerH | SizingStretchProp | PadOuterX
        imgui.table_setup_column("Import", 16, e * 3.5)              -- WidthFixed
        imgui.table_setup_column("Your hunter (full game)", 8, 1.0)  -- WidthStretch
        imgui.table_headers_row()
        for i = 0, 2 do
            local b = state.base[i]
            local has_base = b and b.active
            imgui.table_next_row()
            imgui.table_next_column()
            if has_base and importable(i) then
                local c, v = imgui.checkbox("##pick" .. i, state.pick[i] == true)
                if c then
                    for j = 0, 2 do state.pick[j] = false end -- one hunter at a time
                    state.pick[i] = v
                end
            end
            imgui.table_next_column()
            if has_base then
                imgui.text(string.format("Slot %d: %s", i + 1, b.name or "?"))
                imgui.text_colored(string.format("Palico %s, %s played", b.palico or "?", playtime_text(b.playtime)), C.muted)
            else
                imgui.text_colored(string.format("Slot %d: empty", i + 1), C.muted)
            end
        end
        imgui.end_table()
    end
    imgui.pop_style_var(1)
    imgui.spacing()
    local bh = ids.snap and ids.snap.slots[TARGET] and ids.snap.slots[TARGET].hunter
    if target_ready() and bh then
        imgui.text(string.format("Beta slot %d now: %s", TARGET + 1, bh.name or "?"))
        local fate = picked_count() > 0 and "replaced by your hunter" or "stays as it is"
        imgui.text_colored(string.format("Palico %s, %s played, %s", bh.palico or "?", playtime_text(bh.playtime), fate), C.muted)
    else
        para(string.format("Beta slot %d is empty. Create a hunter in the beta first, then import into it.", TARGET + 1), C.warn)
    end
    imgui.spacing()
    local cr, vr = imgui.checkbox("Give the imported hunter new names", rename.on)
    if cr then rename.on = vr end
    if rename.on then
        imgui.indent(e * 1.6)
        imgui.set_next_item_width(e * 9)
        local c1, v1 = imgui.input_text("Hunter name", rename.hunter)
        if c1 then rename.hunter = v1 end
        imgui.same_line()
        imgui.set_next_item_width(e * 9)
        local c2, v2 = imgui.input_text("Palico name", rename.palico)
        if c2 then rename.palico = v2 end
        para(string.format("Up to %d characters each. Leave a box empty to keep that name.", NAME_MAX), C.muted)
        local rp = rename_problem()
        if rp then para("To fix: " .. rp .. ".", C.warn) end
        imgui.unindent(e * 1.6)
    end
    imgui.spacing()
    local n = picked_count()
    if button("Import the ticked hunter", n > 0 and not rename_problem(), true) then
        confirm_choice()
    end
    imgui.same_line()
    if button(helper.alive and state.backup and "Cancel and restore my beta saves" or "Cancel", true, false) then cancel_choice() end
    if n == 0 then para("Tick a hunter to import, or press Cancel.", C.muted) end
    if state.tone_text == state.status and state.tone == "warn" then para(state.status, C.warn) end
    card_end("choose")
end

local function draw_details()
    imgui.spacing()
    if not imgui.tree_node("Details and log") then return end
    if state.backup then para("Backup of the beta saves: " .. state.backup, C.muted) end
    if state.backup_from then para("Backed up from: " .. shown_path(state.backup_from), C.muted) end
    para(string.format("Content guard (repairs references the beta can't build, after every save load): %d save fixes, %d blocked builds since the game started.",
        #guard.fixes, guard.skipped), C.muted)
    if ui.err then para("Window error: " .. ui.err, C.err) end
    if imgui.button("Copy the log") then imgui.set_clipboard(table.concat(state.log, "\n")) end
    for _, line in ipairs(state.log) do para(line, C.muted) end
    imgui.tree_pop()
end

local function draw_window_contents()
    local now = current_step()
    heading("Import your hunter into the beta", C.text, 1.35)
    para("Copies a hunter from your Monster Hunter Wilds save into this beta. It keeps the beta's online IDs and leaves out the full game's online contacts and gear the beta doesn't have.", C.muted)
    imgui.spacing()
    draw_steps(now)
    imgui.spacing()
    draw_banner()
    draw_progress()
    draw_source_card(now)
    imgui.spacing()
    draw_load_card(now)
    imgui.spacing()
    draw_choose_card(now)
    draw_details()
end

local M = {
    title = "Import a save",
    state = state, guard = guard, ui = ui,
    -- keep the window up while the import is working, even with the REFramework menu closed
    working = function() return WORKING[state.stage] == true end,
    draw = function()
        local ok, err = pcall(draw_window_contents)
        if not ok and ui.err ~= tostring(err) then
            ui.err = tostring(err)
            L("window error: %s", ui.err)
        end
    end,
    -- one line for the REFramework menu
    summary = function()
        if state.stage ~= "idle" then return "Import in progress", C.warn end
        return string.format("Content guard: %d save fixes, %d blocked builds", #guard.fixes, guard.skipped), C.muted
    end,
    -- console access for testing
    start = start_import, begin = begin_import, confirm = confirm_choice, cancel = cancel_choice,
    sanitize = sanitize_slots, seikret_type_ok = seikret_type_ok,
    ids = ids, snapshot_ids = snapshot_ids, rename = rename, helper = helper, source = source,
    helper_send = helper_send, take_source = take_source, clean = clean, fix_charms = fix_charms,
    fix_insects = fix_insects, fix_layered = fix_layered, fix_photos = fix_photos, gear_report = gear_report,
    scrub_slot = scrub_slot, scrub_system = scrub_system, charm_ok = charm_ok,
}
return M
