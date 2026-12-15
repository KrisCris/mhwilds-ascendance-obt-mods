// BetaSaveImportHelper  (REFramework plugin for the Monster Hunter Wilds DLC beta)
//
// The file-system half of BetaSaveImport.lua. REFramework's Lua can only touch files under
// reframework/data, so this plugin does the parts that need the rest of the disk:
//
//   pick     Windows folder picker, opened at the base game's save folder
//            (Steam\userdata\<you>\2246340\remote\win64_save), then "check"
//   check    are data00-1.bin (settings) and data001Slot.bin (hunters) in that folder?
//            If so, copy them to reframework/data/save_import/ for the importer.
//            The base game's folder is only ever read.
//   backup   copy the beta's save files to reframework/data/beta_save_backup/auto_<date>_<time>/
//   restore  copy a backup made by "backup" back into the folder it came from ("to")
//   pick_beta  folder picker for the beta's save folder, for when it isn't found (below)
//
// The beta's save folder, in this order:
//   1. where the running game's Steam API keeps the beta's files (steam_api64.dll,
//      ISteamUser::GetUserDataFolder: <root>\3065170\local, so <root>\3065170\remote\win64_save).
//      That is Steam\userdata\<you>\3065170\... under Steam, and the stand-in's own folder when
//      the beta is started without Steam. It counts only if it holds the beta's saves.
//   2. the folder the player chose with "pick_beta" (Lua remembers it and sends it as "beta=").
//   3. Steam\userdata\<you>\3065170\remote\win64_save from Steam's registry entries.
//   4. when Steam's records find nothing: %APPDATA%\GSE Saves\3065170\remote\win64_save (or
//      Goldberg SteamEmu Saves), the usual place for a beta started without Steam, if it holds
//      the beta's saves. The folder picker also opens there when it exists.
//   The chosen folder comes before Steam's records: those can't tell the folder the beta uses now
//   from one it used earlier through Steam, and a player who starts the beta without Steam often
//   still has that older folder. The game's own answer comes first, so a remembered choice can't
//   outlive a change of setup. A folder under ...\2246340\ (the full game's) is never used.
//
// Lua asks by writing reframework/data/save_import/helper_request.txt (key=value lines, last
// line "end=1"); the answer is written to helper_result.json (same folder) with the request's id.
// On start, and on an "info" request, the plugin writes helper_info.json there (default folders,
// whether a save was found, the beta's save folder and how it was found, the names of its files).
//
// Build (x64 Native Tools prompt):  build.cmd
// Install: copy BetaSaveImportHelper.dll to <beta>\reframework\plugins\

#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#include <windows.h>
#include <shobjidl.h>

#include <atomic>
#include <cstdarg>
#include <cstdio>
#include <ctime>
#include <filesystem>
#include <fstream>
#include <map>
#include <string>
#include <thread>
#include <vector>

#include "reframework/API.h"

namespace fs = std::filesystem;

namespace {

const wchar_t* BASE_APP = L"2246340";   // Monster Hunter Wilds
const wchar_t* BETA_APP = L"3065170";   // Monster Hunter Wilds: Ascendance beta

const REFrameworkPluginInitializeParam* g_param = nullptr;
fs::path g_game_dir, g_bridge_dir, g_backup_root;
fs::path g_steam_dir, g_user_dir;       // Steam\, Steam\userdata\<account>\

// ------------------------------------------------------------------------------------------
// small helpers
// ------------------------------------------------------------------------------------------
void logf(const char* fmt, ...) {
    char buf[1024];
    va_list ap;
    va_start(ap, fmt);
    vsnprintf(buf, sizeof(buf), fmt, ap);
    va_end(ap);
    if (g_param && g_param->functions && g_param->functions->log_info) {
        g_param->functions->log_info("[BetaSaveImportHelper] %s", buf);
    }
}

std::wstring widen(const std::string& s) {
    if (s.empty()) return {};
    int n = MultiByteToWideChar(CP_UTF8, 0, s.data(), (int)s.size(), nullptr, 0);
    std::wstring w(n, L'\0');
    MultiByteToWideChar(CP_UTF8, 0, s.data(), (int)s.size(), w.data(), n);
    return w;
}

std::string narrow(const std::wstring& w) {
    if (w.empty()) return {};
    int n = WideCharToMultiByte(CP_UTF8, 0, w.data(), (int)w.size(), nullptr, 0, nullptr, nullptr);
    std::string s(n, '\0');
    WideCharToMultiByte(CP_UTF8, 0, w.data(), (int)w.size(), s.data(), n, nullptr, nullptr);
    return s;
}

std::string u8(const fs::path& p) { return narrow(p.wstring()); }

std::string jstr(const std::string& s) {
    std::string o = "\"";
    for (unsigned char c : s) {
        switch (c) {
        case '"': o += "\\\""; break;
        case '\\': o += "\\\\"; break;
        case '\n': o += "\\n"; break;
        case '\r': o += "\\r"; break;
        case '\t': o += "\\t"; break;
        default:
            if (c < 0x20) {
                char b[8];
                snprintf(b, sizeof(b), "\\u%04x", c);
                o += b;
            } else {
                o += (char)c;
            }
        }
    }
    return o + "\"";
}

std::string jbool(bool b) { return b ? "true" : "false"; }

std::string last_error_text(DWORD e = GetLastError()) {
    wchar_t* msg = nullptr;
    FormatMessageW(FORMAT_MESSAGE_ALLOCATE_BUFFER | FORMAT_MESSAGE_FROM_SYSTEM | FORMAT_MESSAGE_IGNORE_INSERTS,
                   nullptr, e, 0, (LPWSTR)&msg, 0, nullptr);
    std::wstring w = msg ? msg : L"";
    if (msg) LocalFree(msg);
    while (!w.empty() && (w.back() == L'\n' || w.back() == L'\r' || w.back() == L' ')) w.pop_back();
    char code[32];
    snprintf(code, sizeof(code), " (error %lu)", e);
    return narrow(w) + code;
}

std::wstring lower(std::wstring s) {
    for (auto& c : s) c = (wchar_t)towlower(c);
    return s;
}

std::wstring norm(const fs::path& p) {
    std::error_code ec;
    auto c = fs::weakly_canonical(p, ec);
    std::wstring s = lower((ec ? p : c).lexically_normal().wstring());
    while (s.size() > 3 && (s.back() == L'\\' || s.back() == L'/')) s.pop_back();
    return s;
}

bool is_inside(const fs::path& child, const fs::path& parent) {
    auto c = norm(child), p = norm(parent);
    return c.size() > p.size() && c.compare(0, p.size(), p) == 0 && (c[p.size()] == L'\\' || c[p.size()] == L'/');
}

std::string file_time_text(const fs::path& p) {
    WIN32_FILE_ATTRIBUTE_DATA a{};
    if (!GetFileAttributesExW(p.c_str(), GetFileExInfoStandard, &a)) return "";
    FILETIME lt{};
    SYSTEMTIME st{};
    FileTimeToLocalFileTime(&a.ftLastWriteTime, &lt);
    FileTimeToSystemTime(&lt, &st);
    char b[32];
    snprintf(b, sizeof(b), "%04d-%02d-%02d %02d:%02d", st.wYear, st.wMonth, st.wDay, st.wHour, st.wMinute);
    return b;
}

std::wstring reg_str(HKEY root, const wchar_t* sub, const wchar_t* name) {
    wchar_t buf[1024];
    DWORD size = sizeof(buf);
    if (RegGetValueW(root, sub, name, RRF_RT_REG_SZ, nullptr, buf, &size) == ERROR_SUCCESS) return buf;
    return {};
}

DWORD reg_dword(HKEY root, const wchar_t* sub, const wchar_t* name) {
    DWORD v = 0, size = sizeof(v);
    if (RegGetValueW(root, sub, name, RRF_RT_REG_DWORD, nullptr, &v, &size) == ERROR_SUCCESS) return v;
    return 0;
}

// ------------------------------------------------------------------------------------------
// where things are
// ------------------------------------------------------------------------------------------
fs::path app_saves(const wchar_t* app) {
    if (g_user_dir.empty()) return {};
    return g_user_dir / app / L"remote" / L"win64_save";
}

void find_steam() {
    std::wstring sp = reg_str(HKEY_CURRENT_USER, L"Software\\Valve\\Steam", L"SteamPath");
    if (sp.empty()) sp = reg_str(HKEY_LOCAL_MACHINE, L"SOFTWARE\\WOW6432Node\\Valve\\Steam", L"InstallPath");
    if (sp.empty()) return;
    g_steam_dir = fs::path(sp).make_preferred();
    std::error_code ec;
    DWORD active = reg_dword(HKEY_CURRENT_USER, L"Software\\Valve\\Steam\\ActiveProcess", L"ActiveUser");
    if (active != 0) {
        auto d = g_steam_dir / L"userdata" / std::to_wstring(active);
        if (fs::is_directory(d / BETA_APP, ec) || fs::is_directory(d / BASE_APP, ec)) {
            g_user_dir = d;
            return;
        }
    }
    // no signed-in user recorded: take the account folder whose beta saves changed last
    fs::file_time_type best{};
    for (auto& e : fs::directory_iterator(g_steam_dir / L"userdata", ec)) {
        auto saves = e.path() / BETA_APP / L"remote" / L"win64_save";
        if (!fs::is_directory(saves, ec)) continue;
        auto t = fs::last_write_time(saves, ec);
        if (g_user_dir.empty() || t > best) {
            g_user_dir = e.path();
            best = t;
        }
    }
}

// ------------------------------------------------------------------------------------------
// the beta's save folder (order: see the top of this file)
// ------------------------------------------------------------------------------------------
using SteamUserFn = void* (__cdecl*)();
using GetUserDataFolderFn = bool(__cdecl*)(void* user, char* buf, int size);

// Asks the game's steam_api64.dll (only if the game loaded it) for the app's user data folder.
// 1 = answered, 0 = no answer, -1 = the call faulted. No C++ objects in here (SEH).
int steam_user_data_folder(char* buf, int size) {
    HMODULE api = GetModuleHandleW(L"steam_api64.dll");
    if (!api) return 0;
    auto get = reinterpret_cast<GetUserDataFolderFn>(GetProcAddress(api, "SteamAPI_ISteamUser_GetUserDataFolder"));
    if (!get) return 0;
    static const char* const ACCESSORS[] = {
        "SteamAPI_SteamUser_v021", "SteamAPI_SteamUser_v022", "SteamAPI_SteamUser_v023", "SteamAPI_SteamUser_v020",
    };
    __try {
        for (const char* name : ACCESSORS) {
            auto user_fn = reinterpret_cast<SteamUserFn>(GetProcAddress(api, name));
            if (!user_fn) continue;
            void* user = user_fn();
            if (!user) continue;
            buf[0] = 0;
            if (get(user, buf, size) && buf[0]) {
                buf[size - 1] = 0;
                return 1;
            }
        }
    } __except (EXCEPTION_EXECUTE_HANDLER) {
        return -1;
    }
    return 0;
}

// the beta's save folder as the game's Steam API places it ("" = no answer)
fs::path game_beta_saves() {
    char buf[2048] = {};
    int r = steam_user_data_folder(buf, sizeof(buf));
    if (r < 0) {
        static bool told = false;
        if (!told) logf("asking the game's Steam API for its save folder failed");
        told = true;
    }
    if (r <= 0) return {};
    std::wstring local = widen(buf);   // ...\<app>\local
    while (!local.empty() && (local.back() == L'\\' || local.back() == L'/')) local.pop_back();
    if (local.empty()) return {};
    return fs::path(local).make_preferred().parent_path() / L"remote" / L"win64_save";
}

// the beta's settings file: SS<n>_data00-1.bin (the full game's is plain data00-1.bin)
bool is_beta_settings_name(const std::wstring& name) {
    std::wstring n = lower(name);
    if (n.size() < 3 || n.compare(0, 2, L"ss") != 0) return false;
    size_t i = 2;
    while (i < n.size() && iswdigit(n[i])) ++i;
    return i > 2 && n.compare(i, std::wstring::npos, L"_data00-1.bin") == 0;
}

bool has_beta_saves(const fs::path& dir) {
    std::error_code ec;
    if (dir.empty() || !fs::is_directory(dir, ec)) return false;
    for (auto& e : fs::directory_iterator(dir, ec)) {
        if (e.is_regular_file(ec) && is_beta_settings_name(e.path().filename().wstring())) return true;
    }
    return false;
}

// when the newest file in the folder was written ("" = no files)
std::string newest_file_time(const fs::path& dir) {
    std::error_code ec;
    if (dir.empty() || !fs::is_directory(dir, ec)) return "";
    fs::path best;
    fs::file_time_type best_t{};
    for (auto& e : fs::directory_iterator(dir, ec)) {
        if (!e.is_regular_file(ec)) continue;
        auto t = e.last_write_time(ec);
        if (ec) continue;
        if (best.empty() || t > best_t) {
            best = e.path();
            best_t = t;
        }
    }
    return best.empty() ? "" : file_time_text(best);
}

// Why `dir` must never be written as the beta's save folder ("" = it may be): it doesn't exist,
// it is the full game's (any folder under ...\2246340\, the usual one, or `base`, the one the
// player chose in step 1), or it is one of the mod's own folders.
std::string beta_folder_unsafe(const fs::path& dir, const fs::path& base) {
    std::error_code ec;
    if (dir.empty() || !fs::is_directory(dir, ec)) return "That folder doesn't exist.";
    std::wstring d = norm(dir);
    auto base_default = app_saves(BASE_APP);
    if ((d + L"\\").find(std::wstring(L"\\") + BASE_APP + L"\\") != std::wstring::npos ||
        (!base_default.empty() && d == norm(base_default)) || (!base.empty() && d == norm(base))) {
        return "That is the full game's save folder. Choose the beta's.";
    }
    auto mods = g_game_dir / L"reframework";
    if (d == norm(mods) || is_inside(dir, mods)) return "That is one of the mod's folders. Choose the beta's save folder.";
    return "";
}

// as above, and it must hold the beta's saves
std::string beta_folder_problem(const fs::path& dir, const fs::path& base) {
    std::string why = beta_folder_unsafe(dir, base);
    if (!why.empty()) return why;
    if (!has_beta_saves(dir)) return "No beta save here: SS4_data00-1.bin not found.";
    return "";
}

// %APPDATA%\<root>\3065170\remote\win64_save for the usual roots of a beta started without Steam
// (only the folders that exist)
std::vector<fs::path> appdata_beta_folders() {
    std::vector<fs::path> out;
    wchar_t appdata[MAX_PATH];
    DWORD n = GetEnvironmentVariableW(L"APPDATA", appdata, MAX_PATH);
    if (n == 0 || n >= MAX_PATH) return out;
    std::error_code ec;
    for (auto root : { L"GSE Saves", L"Goldberg SteamEmu Saves" }) {
        auto p = fs::path(appdata) / root / BETA_APP / L"remote" / L"win64_save";
        if (fs::is_directory(p, ec)) out.push_back(p);
    }
    return out;
}

struct Beta {
    fs::path dir;                // the folder to back up ("" = not found)
    std::string source;          // "game", "chosen", "steam", "appdata" or ""
    fs::path game;               // where the game's Steam API keeps the beta's saves, if they are there
    std::string chosen_problem;  // why the folder the player chose isn't used ("" = it is, or none)
};

// ask_game = false at start-up only (the game may not have set up its Steam API yet)
Beta resolve_beta(const std::string& chosen_u8, bool ask_game = true) {
    Beta b;
    std::error_code ec;
    if (ask_game) {
        fs::path g = game_beta_saves();
        if (!g.empty() && beta_folder_problem(g, {}).empty()) {
            b.game = g;
            b.dir = g;
            b.source = "game";
        }
    }
    if (!chosen_u8.empty()) {
        fs::path chosen = fs::path(widen(chosen_u8)).make_preferred();
        std::string why = beta_folder_problem(chosen, {});
        if (!why.empty()) {
            b.chosen_problem = why;
        } else if (b.dir.empty()) {
            b.dir = chosen;
            b.source = "chosen";
        } else if (norm(chosen) != norm(b.dir)) {
            b.chosen_problem = "The game keeps its saves in another folder.";
        }
    }
    if (b.dir.empty()) {
        auto s = app_saves(BETA_APP);
        if (!s.empty() && fs::is_directory(s, ec) && beta_folder_unsafe(s, {}).empty()) {
            b.dir = s;
            b.source = "steam";
        }
    }
    if (b.dir.empty()) {
        for (auto& p : appdata_beta_folders()) {
            if (beta_folder_problem(p, {}).empty()) {
                b.dir = p;
                b.source = "appdata";
                break;
            }
        }
    }
    return b;
}

// a picked folder one or two levels above win64_save is taken as the win64_save inside it
fs::path settle_beta_folder(const fs::path& picked) {
    if (has_beta_saves(picked)) return picked;
    for (auto sub : { fs::path(L"win64_save"), fs::path(L"remote") / L"win64_save" }) {
        if (has_beta_saves(picked / sub)) return picked / sub;
    }
    return picked;
}

// ------------------------------------------------------------------------------------------
// the bridge files
// ------------------------------------------------------------------------------------------
void write_json(const fs::path& name, const std::string& json) {
    std::error_code ec;
    fs::create_directories(g_bridge_dir, ec);
    auto tmp = g_bridge_dir / (name.wstring() + L".tmp");
    auto dst = g_bridge_dir / name;
    {
        std::ofstream f(tmp, std::ios::binary | std::ios::trunc);
        f << json;
    }
    if (!MoveFileExW(tmp.c_str(), dst.c_str(), MOVEFILE_REPLACE_EXISTING)) {
        logf("could not write %s: %s", u8(dst).c_str(), last_error_text().c_str());
    }
}

struct Files {
    bool settings = false, hunters = false;
    std::string json;
};

const struct { const wchar_t* name; const char* role; } SAVE_FILES[] = {
    { L"data00-1.bin", "settings" },
    { L"data001Slot.bin", "hunters" },
};

Files describe(const fs::path& dir) {
    Files r;
    r.json = "[";
    std::error_code ec;
    bool first = true;
    for (auto& f : SAVE_FILES) {
        auto p = dir / f.name;
        bool present = fs::is_regular_file(p, ec);
        auto size = present ? fs::file_size(p, ec) : 0;
        if (f.role[0] == 's') r.settings = present; else r.hunters = present;
        if (!first) r.json += ",";
        first = false;
        r.json += "{\"name\":" + jstr(narrow(f.name)) + ",\"role\":" + jstr(f.role) +
                  ",\"present\":" + jbool(present) + ",\"size\":" + std::to_string(size) +
                  ",\"modified\":" + jstr(present ? file_time_text(p) : "") + "}";
    }
    r.json += "]";
    return r;
}

// names of the files in the beta's save folder; the Lua side looks for name card photo files there
std::string file_names(const fs::path& dir) {
    std::string j = "[";
    std::error_code ec;
    bool first = true;
    if (!dir.empty() && fs::is_directory(dir, ec)) {
        for (auto& e : fs::directory_iterator(dir, ec)) {
            if (!e.is_regular_file(ec)) continue;
            if (!first) j += ",";
            first = false;
            j += jstr(u8(e.path().filename()));
        }
    }
    return j + "]";
}

// chosen = the beta save folder the player chose (from Lua's "beta=")
void write_info(const std::string& chosen = "", bool ask_game = true) {
    auto base = app_saves(BASE_APP);
    Beta b = resolve_beta(chosen, ask_game);
    Files f = describe(base);
    std::error_code ec;
    std::string j = "{\"version\":3"
        ",\"steam\":" + jstr(u8(g_steam_dir)) +
        ",\"base_default\":" + jstr(u8(base)) +
        ",\"base_default_ok\":" + jbool(!base.empty() && f.settings && f.hunters) +
        ",\"beta_saves\":" + jstr(u8(b.dir)) +
        ",\"beta_saves_ok\":" + jbool(!b.dir.empty() && fs::is_directory(b.dir, ec)) +
        ",\"beta_source\":" + jstr(b.source) +
        ",\"beta_game\":" + jstr(u8(b.game)) +
        ",\"beta_chosen\":" + jstr(chosen) +
        ",\"beta_chosen_problem\":" + jstr(b.chosen_problem) +
        ",\"beta_modified\":" + jstr(newest_file_time(b.dir)) +
        ",\"beta_files\":" + file_names(b.dir) +
        ",\"backup_root\":" + jstr(u8(g_backup_root)) + "}";
    write_json(L"helper_info.json", j);
}

std::string head(const std::string& id, const std::string& op, const char* status, const std::string& message) {
    return "{\"id\":" + jstr(id) + ",\"op\":" + jstr(op) + ",\"status\":" + jstr(status) +
           ",\"message\":" + jstr(message);
}

// ------------------------------------------------------------------------------------------
// folder picker
// ------------------------------------------------------------------------------------------

// the game's own window: the largest visible top-level window of this process (not the dialog)
struct FindGame { HWND skip, best; LONG area; };

BOOL CALLBACK find_game_window(HWND h, LPARAM lp) {
    auto* f = reinterpret_cast<FindGame*>(lp);
    DWORD pid = 0;
    GetWindowThreadProcessId(h, &pid);
    if (pid != GetCurrentProcessId() || h == f->skip || !IsWindowVisible(h) || IsIconic(h)) return TRUE;
    RECT r{};
    GetWindowRect(h, &r);
    LONG area = (r.right - r.left) * (r.bottom - r.top);
    if (area > f->area) {
        f->best = h;
        f->area = area;
    }
    return TRUE;
}

// put the dialog in the middle of the game's monitor, in front of the game
void present_dialog(HWND dlg) {
    FindGame f{ dlg, nullptr, 0 };
    EnumWindows(find_game_window, reinterpret_cast<LPARAM>(&f));
    RECT d{};
    GetWindowRect(dlg, &d);
    int w = d.right - d.left, h = d.bottom - d.top, x = d.left, y = d.top;
    if (f.best) {
        MONITORINFO mi{ sizeof(mi) };
        if (GetMonitorInfoW(MonitorFromWindow(f.best, MONITOR_DEFAULTTONEAREST), &mi)) {
            const RECT& a = mi.rcWork;
            w = std::min<int>(w, a.right - a.left);
            h = std::min<int>(h, a.bottom - a.top);
            x = a.left + ((a.right - a.left) - w) / 2;
            y = a.top + ((a.bottom - a.top) - h) / 2;
        }
    }
    SetWindowPos(dlg, HWND_TOPMOST, x, y, w, h, SWP_SHOWWINDOW);
    SetForegroundWindow(dlg);
}

class DialogEvents final : public IFileDialogEvents {
    LONG m_ref = 1;
    bool m_raised = false;

public:
    IFACEMETHODIMP QueryInterface(REFIID riid, void** ppv) override {
        if (riid == IID_IUnknown || riid == __uuidof(IFileDialogEvents)) {
            *ppv = static_cast<IFileDialogEvents*>(this);
            AddRef();
            return S_OK;
        }
        *ppv = nullptr;
        return E_NOINTERFACE;
    }
    IFACEMETHODIMP_(ULONG) AddRef() override { return InterlockedIncrement(&m_ref); }
    IFACEMETHODIMP_(ULONG) Release() override {
        LONG r = InterlockedDecrement(&m_ref);
        if (r == 0) delete this;
        return r;
    }
    // first folder shown: bring the dialog in front of the game window
    IFACEMETHODIMP OnFolderChange(IFileDialog* d) override {
        if (m_raised) return S_OK;
        m_raised = true;
        IOleWindow* w = nullptr;
        if (SUCCEEDED(d->QueryInterface(IID_PPV_ARGS(&w)))) {
            HWND h = nullptr;
            if (SUCCEEDED(w->GetWindow(&h)) && h) present_dialog(h);
            w->Release();
        }
        return S_OK;
    }
    IFACEMETHODIMP OnFileOk(IFileDialog*) override { return S_OK; }
    IFACEMETHODIMP OnFolderChanging(IFileDialog*, IShellItem*) override { return S_OK; }
    IFACEMETHODIMP OnSelectionChange(IFileDialog*) override { return S_OK; }
    IFACEMETHODIMP OnShareViolation(IFileDialog*, IShellItem*, FDE_SHAREVIOLATION_RESPONSE*) override { return S_OK; }
    IFACEMETHODIMP OnTypeChange(IFileDialog*) override { return S_OK; }
    IFACEMETHODIMP OnOverwrite(IFileDialog*, IShellItem*, FDE_OVERWRITE_RESPONSE*) override { return S_OK; }
};

// 1 = picked, 0 = cancelled, -1 = the dialog could not be shown
int pick_folder(fs::path start, fs::path& out,
                const wchar_t* title = L"Select your Monster Hunter Wilds save folder (win64_save)") {
    HRESULT hr = CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED | COINIT_DISABLE_OLE1DDE);
    bool uninit = SUCCEEDED(hr);
    int result = -1;
    IFileOpenDialog* dlg = nullptr;
    if (SUCCEEDED(CoCreateInstance(CLSID_FileOpenDialog, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&dlg)))) {
        DWORD opts = 0;
        dlg->GetOptions(&opts);
        dlg->SetOptions(opts | FOS_PICKFOLDERS | FOS_FORCEFILESYSTEM | FOS_PATHMUSTEXIST | FOS_NOCHANGEDIR);
        dlg->SetTitle(title);
        dlg->SetOkButtonLabel(L"Use this folder");
        std::error_code ec;
        while (!start.empty() && !fs::is_directory(start, ec)) {
            auto parent = start.parent_path();
            if (parent == start) break;
            start = parent;
        }
        IShellItem* si = nullptr;
        if (!start.empty() && SUCCEEDED(SHCreateItemFromParsingName(start.c_str(), nullptr, IID_PPV_ARGS(&si)))) {
            dlg->SetFolder(si);
            si->Release();
        }
        auto* ev = new DialogEvents();
        DWORD cookie = 0;
        bool advised = SUCCEEDED(dlg->Advise(ev, &cookie));
        hr = dlg->Show(nullptr);
        if (advised) dlg->Unadvise(cookie);
        ev->Release();
        if (SUCCEEDED(hr)) {
            IShellItem* r = nullptr;
            if (SUCCEEDED(dlg->GetResult(&r))) {
                PWSTR p = nullptr;
                if (SUCCEEDED(r->GetDisplayName(SIGDN_FILESYSPATH, &p))) {
                    out = p;
                    CoTaskMemFree(p);
                    result = 1;
                }
                r->Release();
            }
        } else if (hr == HRESULT_FROM_WIN32(ERROR_CANCELLED)) {
            result = 0;
        }
        dlg->Release();
    }
    if (uninit) CoUninitialize();
    return result;
}

// ------------------------------------------------------------------------------------------
// operations
// ------------------------------------------------------------------------------------------
std::string op_check(const std::string& id, const std::string& op, const fs::path& dir, const std::string& chosen) {
    std::error_code ec;
    if (dir.empty() || !fs::is_directory(dir, ec)) {
        return head(id, op, "error", "That folder doesn't exist.") + ",\"folder\":" + jstr(u8(dir)) + "}";
    }
    auto beta = resolve_beta(chosen).dir;
    if (!beta.empty() && norm(dir) == norm(beta)) {
        return head(id, op, "error",
                    "That is the beta's own save folder. Choose the base game's folder "
                    "(Steam\\userdata\\<your id>\\2246340\\remote\\win64_save).") +
               ",\"folder\":" + jstr(u8(dir)) + "}";
    }
    Files f = describe(dir);
    std::string tail = ",\"folder\":" + jstr(u8(dir)) +
                       ",\"is_default\":" + jbool(norm(dir) == norm(app_saves(BASE_APP))) +
                       ",\"looks_base\":" + jbool(norm(dir).find(L"\\2246340\\") != std::wstring::npos) +
                       ",\"files\":" + f.json;
    if (!f.settings || !f.hunters) {
        std::string missing = !f.settings && !f.hunters ? "data00-1.bin and data001Slot.bin"
                            : !f.settings ? "data00-1.bin" : "data001Slot.bin";
        return head(id, op, "missing", "No Monster Hunter Wilds save here: " + missing + " not found.") +
               tail + ",\"copied\":false}";
    }
    fs::create_directories(g_bridge_dir, ec);
    for (auto& sf : SAVE_FILES) {
        auto src = dir / sf.name, dst = g_bridge_dir / sf.name;
        if (!CopyFileW(src.c_str(), dst.c_str(), FALSE)) {
            return head(id, op, "error", "Couldn't copy " + narrow(sf.name) + ": " + last_error_text()) +
                   tail + ",\"copied\":false}";
        }
    }
    logf("save found in %s; copied to %s", u8(dir).c_str(), u8(g_bridge_dir).c_str());
    return head(id, op, "ok", "Save found.") + tail + ",\"copied\":true}";
}

std::string op_pick(const std::string& id, const std::string& op, const std::string& start_u8, const std::string& chosen) {
    fs::path start = start_u8.empty() ? app_saves(BASE_APP) : fs::path(widen(start_u8));
    if (start.empty()) start = g_steam_dir;
    fs::path picked;
    int r = pick_folder(start, picked);
    if (r == 0) return head(id, op, "cancel", "No folder chosen.") + "}";
    if (r < 0) return head(id, op, "error", "The folder picker could not be opened.") + "}";
    return op_check(id, op, picked, chosen);
}

// the beta's save folder, chosen by the player when it isn't found. base = the full game's folder
// from step 1 (refused here). On success helper_info.json is rewritten with the new folder.
std::string op_pick_beta(const std::string& id, const std::string& op, const std::string& chosen, const std::string& base_u8) {
    Beta now = resolve_beta(chosen);
    fs::path start = now.dir;
    if (start.empty()) {
        // the usual folder of a beta started without Steam, even without saves in it yet
        auto ad = appdata_beta_folders();
        if (!ad.empty()) start = ad.front();
    }
    if (start.empty()) start = app_saves(BETA_APP);
    if (start.empty()) start = g_game_dir;
    fs::path picked;
    int r = pick_folder(start, picked, L"Select the beta's save folder (win64_save)");
    if (r == 0) return head(id, op, "cancel", "No folder chosen.") + "}";
    if (r < 0) return head(id, op, "error", "The folder picker could not be opened.") + "}";
    picked = settle_beta_folder(picked);
    fs::path base = base_u8.empty() ? fs::path() : fs::path(widen(base_u8));
    std::string why = beta_folder_problem(picked, base);
    if (!why.empty()) return head(id, op, "error", why) + ",\"folder\":" + jstr(u8(picked)) + "}";
    logf("beta save folder chosen: %s", u8(picked).c_str());
    write_info(u8(picked));
    return head(id, op, "ok", "Beta save folder found.") + ",\"folder\":" + jstr(u8(picked)) +
           ",\"modified\":" + jstr(newest_file_time(picked)) + "}";
}

std::string stamp() {
    std::time_t t = std::time(nullptr);
    std::tm tm{};
    localtime_s(&tm, &t);
    char b[32];
    std::strftime(b, sizeof(b), "%Y%m%d_%H%M%S", &tm);
    return b;
}

// the note left in each backup: where its files came from (restore skips it)
const wchar_t* BACKUP_NOTE = L"beta_save_folder.txt";

std::string op_backup(const std::string& id, const std::string& op, const std::string& chosen) {
    Beta b = resolve_beta(chosen);
    auto src = b.dir;
    std::error_code ec;
    if (src.empty() || !fs::is_directory(src, ec)) {
        return head(id, op, "error", "The beta's save folder wasn't found.") + ",\"reason\":\"no_folder\"}";
    }
    auto dst = g_backup_root / widen("auto_" + stamp());
    fs::create_directories(dst, ec);
    if (ec) return head(id, op, "error", "Couldn't create the backup folder: " + ec.message()) + "}";
    int n = 0;
    uintmax_t bytes = 0;
    for (auto& e : fs::directory_iterator(src, ec)) {
        if (!e.is_regular_file(ec)) continue;
        auto to = dst / e.path().filename();
        if (!CopyFileW(e.path().c_str(), to.c_str(), FALSE)) {
            return head(id, op, "error", "Couldn't back up " + u8(e.path().filename()) + ": " + last_error_text()) + "}";
        }
        ++n;
        bytes += e.file_size(ec);
    }
    if (n == 0) return head(id, op, "error", "The beta's save folder is empty.") + "}";
    // Steam's sync record, for reference only (restore never writes it back)
    auto vdf = src.parent_path().parent_path() / L"remotecache.vdf";
    if (fs::is_regular_file(vdf, ec)) CopyFileW(vdf.c_str(), (dst / L"remotecache.vdf").c_str(), FALSE);
    {
        std::ofstream note(dst / BACKUP_NOTE, std::ios::binary | std::ios::trunc);
        note << "These files were backed up from:\r\n" << u8(src) << "\r\n";
    }
    logf("backed up %d beta save files from %s (%s) to %s", n, u8(src).c_str(), b.source.c_str(), u8(dst).c_str());
    return head(id, op, "ok", "Beta saves backed up.") + ",\"backup\":" + jstr(u8(dst)) +
           ",\"from\":" + jstr(u8(src)) + ",\"source\":" + jstr(b.source) +
           ",\"files\":" + std::to_string(n) + ",\"bytes\":" + std::to_string(bytes) + "}";
}

// to = the folder the backup came from (its "from"); without it, the beta's save folder as found now
std::string op_restore(const std::string& id, const std::string& op, const std::string& from_u8,
                       const std::string& to_u8, const std::string& chosen) {
    fs::path from = widen(from_u8);
    fs::path dst = to_u8.empty() ? resolve_beta(chosen).dir : fs::path(widen(to_u8)).make_preferred();
    std::error_code ec;
    if (from.empty() || !is_inside(from, g_backup_root) || !fs::is_directory(from, ec)) {
        return head(id, op, "error", "Only a backup in reframework/data/beta_save_backup can be restored.") + "}";
    }
    if (dst.empty() || !fs::is_directory(dst, ec)) {
        return head(id, op, "error", "The beta's save folder wasn't found.") + "}";
    }
    std::string why = beta_folder_unsafe(dst, {});
    if (!why.empty()) return head(id, op, "error", "Won't restore into " + u8(dst) + ": " + why) + "}";
    int n = 0;
    for (auto& e : fs::directory_iterator(from, ec)) {
        if (!e.is_regular_file(ec)) continue;
        auto lname = lower(e.path().filename().wstring());
        if (lname == L"remotecache.vdf" || lname == lower(BACKUP_NOTE)) continue;
        auto to = dst / e.path().filename();
        if (!CopyFileW(e.path().c_str(), to.c_str(), FALSE)) {
            return head(id, op, "error", "Couldn't restore " + u8(e.path().filename()) + ": " + last_error_text()) +
                   ",\"restored\":" + std::to_string(n) + "}";
        }
        ++n;
    }
    logf("restored %d beta save files from %s to %s", n, u8(from).c_str(), u8(dst).c_str());
    return head(id, op, "ok", "Beta saves restored.") + ",\"restored\":" + std::to_string(n) + "}";
}

// ------------------------------------------------------------------------------------------
// request loop
// ------------------------------------------------------------------------------------------
std::map<std::string, std::string> read_request(const fs::path& p) {
    std::map<std::string, std::string> m;
    std::ifstream f(p, std::ios::binary);
    std::string line;
    while (std::getline(f, line)) {
        if (!line.empty() && line.back() == '\r') line.pop_back();
        auto eq = line.find('=');
        if (eq != std::string::npos) m[line.substr(0, eq)] = line.substr(eq + 1);
    }
    return m;
}

void handle(std::map<std::string, std::string>& m) {
    const std::string id = m["id"], op = m["op"];
    const std::string chosen = m["beta"];   // the beta save folder the player chose ("" = none)
    std::string out;
    try {
        if (op == "pick") out = op_pick(id, op, m["path"], chosen);
        else if (op == "check") out = op_check(id, op, fs::path(widen(m["path"])), chosen);
        else if (op == "pick_beta") out = op_pick_beta(id, op, chosen, m["base"]);
        else if (op == "backup") out = op_backup(id, op, chosen);
        else if (op == "restore") out = op_restore(id, op, m["path"], m["to"], chosen);
        else if (op == "info") { write_info(chosen); out = head(id, op, "ok", "") + "}"; }
        else out = head(id, op, "error", "unknown request") + "}";
    } catch (const std::exception& e) {
        out = head(id, op, "error", std::string("helper error: ") + e.what()) + "}";
    }
    write_json(L"helper_result.json", out);
    logf("%s -> %s", op.c_str(), out.substr(0, 160).c_str());
}

void worker() {
    try {
        find_steam();
        write_info("", false);   // Lua's first "info" request asks the game too
        logf("ready; steam=%s, beta saves in Steam's folder=%s", u8(g_steam_dir).c_str(), u8(app_saves(BETA_APP)).c_str());
    } catch (const std::exception& e) {
        logf("start-up error: %s", e.what());
    }
    const auto req = g_bridge_dir / L"helper_request.txt";
    int partial = 0;
    for (;;) {
        Sleep(150);
        std::error_code ec;
        if (!fs::exists(req, ec)) continue;
        auto m = read_request(req);
        if (!m.count("end") && ++partial < 20) continue;   // still being written
        partial = 0;
        fs::remove(req, ec);
        if (!m.count("end")) {
            logf("ignored an incomplete request");
            continue;
        }
        handle(m);
    }
}

} // namespace

extern "C" __declspec(dllexport) void reframework_plugin_required_version(REFrameworkPluginVersion* version) {
    version->major = REFRAMEWORK_PLUGIN_VERSION_MAJOR;
    version->minor = 0;
    version->patch = 0;
}

extern "C" __declspec(dllexport) bool reframework_plugin_initialize(const REFrameworkPluginInitializeParam* param) {
    g_param = param;
    wchar_t exe[4096];
    DWORD n = GetModuleFileNameW(nullptr, exe, 4096);
    if (n == 0 || n >= 4096) return false;
    g_game_dir = fs::path(exe).parent_path();
    g_bridge_dir = g_game_dir / L"reframework" / L"data" / L"save_import";
    g_backup_root = g_game_dir / L"reframework" / L"data" / L"beta_save_backup";
    std::thread(worker).detach();
    return true;
}
