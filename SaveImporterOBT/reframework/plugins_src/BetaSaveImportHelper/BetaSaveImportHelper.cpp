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
//   backup   copy the beta's save files (Steam\userdata\<you>\3065170\remote\win64_save) to
//            reframework/data/beta_save_backup/auto_<date>_<time>/
//   restore  copy a backup made by "backup" back into the beta's save folder
//
// Lua asks by writing reframework/data/save_import/helper_request.txt (key=value lines, last
// line "end=1"); the answer is written to helper_result.json (same folder) with the request's id.
// On start, and on an "info" request, the plugin writes helper_info.json there (default folders,
// whether a save was found, the names of the files in the beta's save folder).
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

void write_info() {
    auto base = app_saves(BASE_APP), beta = app_saves(BETA_APP);
    Files f = describe(base);
    std::error_code ec;
    std::string j = "{\"version\":2"
        ",\"steam\":" + jstr(u8(g_steam_dir)) +
        ",\"base_default\":" + jstr(u8(base)) +
        ",\"base_default_ok\":" + jbool(!base.empty() && f.settings && f.hunters) +
        ",\"beta_saves\":" + jstr(u8(beta)) +
        ",\"beta_saves_ok\":" + jbool(!beta.empty() && fs::is_directory(beta, ec)) +
        ",\"beta_files\":" + file_names(beta) +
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
int pick_folder(fs::path start, fs::path& out) {
    HRESULT hr = CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED | COINIT_DISABLE_OLE1DDE);
    bool uninit = SUCCEEDED(hr);
    int result = -1;
    IFileOpenDialog* dlg = nullptr;
    if (SUCCEEDED(CoCreateInstance(CLSID_FileOpenDialog, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&dlg)))) {
        DWORD opts = 0;
        dlg->GetOptions(&opts);
        dlg->SetOptions(opts | FOS_PICKFOLDERS | FOS_FORCEFILESYSTEM | FOS_PATHMUSTEXIST | FOS_NOCHANGEDIR);
        dlg->SetTitle(L"Select your Monster Hunter Wilds save folder (win64_save)");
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
std::string op_check(const std::string& id, const std::string& op, const fs::path& dir) {
    std::error_code ec;
    if (dir.empty() || !fs::is_directory(dir, ec)) {
        return head(id, op, "error", "That folder doesn't exist.") + ",\"folder\":" + jstr(u8(dir)) + "}";
    }
    auto beta = app_saves(BETA_APP);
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

std::string op_pick(const std::string& id, const std::string& op, const std::string& start_u8) {
    fs::path start = start_u8.empty() ? app_saves(BASE_APP) : fs::path(widen(start_u8));
    if (start.empty()) start = g_steam_dir;
    fs::path picked;
    int r = pick_folder(start, picked);
    if (r == 0) return head(id, op, "cancel", "No folder chosen.") + "}";
    if (r < 0) return head(id, op, "error", "The folder picker could not be opened.") + "}";
    return op_check(id, op, picked);
}

std::string stamp() {
    std::time_t t = std::time(nullptr);
    std::tm tm{};
    localtime_s(&tm, &t);
    char b[32];
    std::strftime(b, sizeof(b), "%Y%m%d_%H%M%S", &tm);
    return b;
}

std::string op_backup(const std::string& id, const std::string& op) {
    auto src = app_saves(BETA_APP);
    std::error_code ec;
    if (src.empty() || !fs::is_directory(src, ec)) {
        return head(id, op, "error", "The beta's save folder wasn't found.") + "}";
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
    logf("backed up %d beta save files to %s", n, u8(dst).c_str());
    return head(id, op, "ok", "Beta saves backed up.") + ",\"backup\":" + jstr(u8(dst)) +
           ",\"files\":" + std::to_string(n) + ",\"bytes\":" + std::to_string(bytes) + "}";
}

std::string op_restore(const std::string& id, const std::string& op, const std::string& from_u8) {
    fs::path from = widen(from_u8);
    auto dst = app_saves(BETA_APP);
    std::error_code ec;
    if (from.empty() || !is_inside(from, g_backup_root) || !fs::is_directory(from, ec)) {
        return head(id, op, "error", "Only a backup in reframework/data/beta_save_backup can be restored.") + "}";
    }
    if (dst.empty() || !fs::is_directory(dst, ec)) {
        return head(id, op, "error", "The beta's save folder wasn't found.") + "}";
    }
    int n = 0;
    for (auto& e : fs::directory_iterator(from, ec)) {
        if (!e.is_regular_file(ec)) continue;
        if (lower(e.path().filename().wstring()) == L"remotecache.vdf") continue;
        auto to = dst / e.path().filename();
        if (!CopyFileW(e.path().c_str(), to.c_str(), FALSE)) {
            return head(id, op, "error", "Couldn't restore " + u8(e.path().filename()) + ": " + last_error_text()) +
                   ",\"restored\":" + std::to_string(n) + "}";
        }
        ++n;
    }
    logf("restored %d beta save files from %s", n, u8(from).c_str());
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
    std::string out;
    try {
        if (op == "pick") out = op_pick(id, op, m["path"]);
        else if (op == "check") out = op_check(id, op, fs::path(widen(m["path"])));
        else if (op == "backup") out = op_backup(id, op);
        else if (op == "restore") out = op_restore(id, op, m["path"]);
        else if (op == "info") { write_info(); out = head(id, op, "ok", "") + "}"; }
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
        write_info();
        logf("ready; steam=%s, beta saves=%s", u8(g_steam_dir).c_str(), u8(app_saves(BETA_APP)).c_str());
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
