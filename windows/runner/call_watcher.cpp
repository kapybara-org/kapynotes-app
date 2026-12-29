#include "call_watcher.h"

#include <audiopolicy.h>
#include <mmdeviceapi.h>
#include <tlhelp32.h>
#include <wrl/client.h>

#include <atomic>
#include <mutex>
#include <vector>

using Microsoft::WRL::ComPtr;

namespace {

std::mutex known_paths_mutex;
std::map<std::string, std::wstring> known_paths;

std::string Utf8(const std::wstring& text) {
  if (text.empty()) return {};
  const int size = ::WideCharToMultiByte(CP_UTF8, 0, text.data(),
                                         static_cast<int>(text.size()), nullptr,
                                         0, nullptr, nullptr);
  std::string out(size, '\0');
  ::WideCharToMultiByte(CP_UTF8, 0, text.data(), static_cast<int>(text.size()),
                        out.data(), size, nullptr, nullptr);
  return out;
}

std::wstring Wide(const std::string& text) {
  if (text.empty()) return {};
  const int size = ::MultiByteToWideChar(
      CP_UTF8, 0, text.data(), static_cast<int>(text.size()), nullptr, 0);
  std::wstring out(size, L'\0');
  ::MultiByteToWideChar(CP_UTF8, 0, text.data(), static_cast<int>(text.size()),
                        out.data(), size);
  return out;
}

std::wstring FileDescription(const std::wstring& path) {
  DWORD ignored = 0;
  const DWORD size = ::GetFileVersionInfoSizeW(path.c_str(), &ignored);
  if (size == 0) return {};
  std::vector<BYTE> info(size);
  if (!::GetFileVersionInfoW(path.c_str(), 0, size, info.data())) return {};
  struct Translation {
    WORD language;
    WORD code_page;
  }* translations = nullptr;
  UINT length = 0;
  if (!::VerQueryValueW(info.data(), L"\\VarFileInfo\\Translation",
                        reinterpret_cast<void**>(&translations), &length) ||
      length < sizeof(Translation)) {
    return {};
  }
  wchar_t key[64];
  swprintf(key, 64, L"\\StringFileInfo\\%04x%04x\\FileDescription",
           translations[0].language, translations[0].code_page);
  wchar_t* value = nullptr;
  if (!::VerQueryValueW(info.data(), key, reinterpret_cast<void**>(&value),
                        &length) ||
      length == 0) {
    return {};
  }
  return std::wstring(value);
}

std::wstring ImagePath(DWORD pid) {
  HANDLE process = ::OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid);
  if (!process) return {};
  wchar_t path[MAX_PATH * 2];
  DWORD size = static_cast<DWORD>(std::size(path));
  const bool read = ::QueryFullProcessImageNameW(process, 0, path, &size);
  ::CloseHandle(process);
  return read ? std::wstring(path, size) : std::wstring();
}

std::wstring Lower(std::wstring text) {
  ::CharLowerBuffW(text.data(), static_cast<DWORD>(text.size()));
  return text;
}

std::wstring FileName(const std::wstring& path) {
  return path.substr(path.find_last_of(L"\\/") + 1);
}

// When the process started, which tells a pid's process from a later one
// given the same pid. Zero when it can't be read.
uint64_t StartedAt(DWORD pid) {
  HANDLE process = ::OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid);
  if (!process) return 0;
  FILETIME created, exited, kernel, user;
  uint64_t at = 0;
  if (::GetProcessTimes(process, &created, &exited, &kernel, &user)) {
    at = (static_cast<uint64_t>(created.dwHighDateTime) << 32) |
         created.dwLowDateTime;
  }
  ::CloseHandle(process);
  return at;
}

constexpr wchar_t kWebView[] = L"msedgewebview2.exe";

// The app a WebView2 process works for: its nearest ancestor that isn't
// WebView2 itself. Zero when there is none to be sure of.
DWORD WebViewHost(DWORD pid) {
  HANDLE snapshot = ::CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
  if (snapshot == INVALID_HANDLE_VALUE) return 0;
  std::map<DWORD, std::pair<DWORD, std::wstring>> processes;
  PROCESSENTRY32W entry{};
  entry.dwSize = sizeof(entry);
  for (BOOL more = ::Process32FirstW(snapshot, &entry); more;
       more = ::Process32NextW(snapshot, &entry)) {
    processes[entry.th32ProcessID] = {entry.th32ParentProcessID,
                                      Lower(entry.szExeFile)};
  }
  ::CloseHandle(snapshot);
  DWORD at = pid;
  for (int depth = 0; depth < 8; ++depth) {
    const auto found = processes.find(at);
    if (found == processes.end()) return 0;
    if (found->second.second != kWebView) return at == pid ? 0 : at;
    const DWORD parent = found->second.first;
    const uint64_t parent_started = parent ? StartedAt(parent) : 0;
    if (parent_started == 0 || parent_started > StartedAt(at)) return 0;
    at = parent;
  }
  return 0;
}

MicUser Describe(DWORD pid) {
  MicUser user;
  user.pid = pid;
  std::wstring path = ImagePath(pid);
  if (path.empty()) return user;
  if (Lower(FileName(path)) == kWebView) {
    const DWORD host = WebViewHost(pid);
    const std::wstring host_path = host ? ImagePath(host) : std::wstring();
    if (!host_path.empty()) path = host_path;
  }
  std::wstring file = FileName(path);
  const std::wstring lower = Lower(file);
  user.bundle_id = Utf8(lower);
  std::wstring name = FileDescription(path);
  if (name.empty()) {
    const size_t dot = file.find_last_of(L'.');
    name = dot == std::wstring::npos ? file : file.substr(0, dot);
  }
  user.name = Utf8(name);
  std::lock_guard<std::mutex> lock(known_paths_mutex);
  known_paths[user.bundle_id] = path;
  return user;
}

// Says when Windows makes a new session, so a call is noticed at once.
class SessionCreated : public IAudioSessionNotification {
 public:
  explicit SessionCreated(HANDLE rescan) : rescan_(rescan) {}

  ULONG STDMETHODCALLTYPE AddRef() override { return ++references_; }
  ULONG STDMETHODCALLTYPE Release() override {
    const ULONG left = --references_;
    if (left == 0) delete this;
    return left;
  }
  HRESULT STDMETHODCALLTYPE QueryInterface(REFIID id, void** out) override {
    if (id == __uuidof(IUnknown) || id == __uuidof(IAudioSessionNotification)) {
      *out = static_cast<IAudioSessionNotification*>(this);
      AddRef();
      return S_OK;
    }
    *out = nullptr;
    return E_NOINTERFACE;
  }
  HRESULT STDMETHODCALLTYPE OnSessionCreated(IAudioSessionControl*) override {
    ::SetEvent(rescan_);
    return S_OK;
  }

 private:
  virtual ~SessionCreated() = default;
  HANDLE rescan_;
  std::atomic<ULONG> references_{1};
};

// The processes with an active session on any active device of |flow|,
// Windows' own sounds left out.
template <typename Visit>
void ForEachActiveSession(IMMDeviceEnumerator* devices, EDataFlow flow,
                          Visit visit) {
  ComPtr<IMMDeviceCollection> collection;
  if (FAILED(devices->EnumAudioEndpoints(flow, DEVICE_STATE_ACTIVE,
                                         &collection))) {
    return;
  }
  UINT count = 0;
  collection->GetCount(&count);
  for (UINT i = 0; i < count; ++i) {
    ComPtr<IMMDevice> device;
    if (FAILED(collection->Item(i, &device))) continue;
    visit(device.Get(), nullptr);
  }
}

// Only an app that's still running counts, whatever its session says.
bool Running(DWORD pid) {
  HANDLE process = ::OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid);
  if (!process) return ::GetLastError() == ERROR_ACCESS_DENIED;
  DWORD code = 0;
  const bool running =
      ::GetExitCodeProcess(process, &code) && code == STILL_ACTIVE;
  ::CloseHandle(process);
  return running;
}

void ActivePids(IAudioSessionManager2* manager, std::set<DWORD>* pids) {
  ComPtr<IAudioSessionEnumerator> sessions;
  if (FAILED(manager->GetSessionEnumerator(&sessions))) return;
  int count = 0;
  sessions->GetCount(&count);
  for (int i = 0; i < count; ++i) {
    ComPtr<IAudioSessionControl> control;
    ComPtr<IAudioSessionControl2> session;
    if (FAILED(sessions->GetSession(i, &control)) ||
        FAILED(control.As(&session))) {
      continue;
    }
    AudioSessionState state = AudioSessionStateInactive;
    if (FAILED(session->GetState(&state)) || state != AudioSessionStateActive) {
      continue;
    }
    if (session->IsSystemSoundsSession() == S_OK) continue;
    DWORD pid = 0;
    if (FAILED(session->GetProcessId(&pid)) || pid == 0) continue;
    if (!Running(pid)) continue;
    pids->insert(pid);
  }
}

}  // namespace

CallWatcher::CallWatcher(Handler on_change, std::set<DWORD> also_ignored)
    : on_change_(std::move(on_change)), ignored_(std::move(also_ignored)) {
  ignored_.insert(::GetCurrentProcessId());
  stop_ = ::CreateEventW(nullptr, TRUE, FALSE, nullptr);
  rescan_ = ::CreateEventW(nullptr, FALSE, FALSE, nullptr);
  thread_ = std::thread([this] { Loop(); });
}

CallWatcher::~CallWatcher() {
  ::SetEvent(stop_);
  thread_.join();
  ::CloseHandle(stop_);
  ::CloseHandle(rescan_);
}

void CallWatcher::Loop() {
  ::CoInitializeEx(nullptr, COINIT_MULTITHREADED);
  {
    ComPtr<IMMDeviceEnumerator> devices;
    ::CoCreateInstance(__uuidof(MMDeviceEnumerator), nullptr, CLSCTX_ALL,
                       IID_PPV_ARGS(&devices));
    struct Watched {
      ComPtr<IAudioSessionManager2> manager;
      SessionCreated* notification = nullptr;
    };
    std::map<std::wstring, Watched> watched;
    // By pid and when its process started, so a pid Windows gives to a new
    // process is a new app.
    using Running = std::pair<DWORD, uint64_t>;
    std::map<Running, MicUser> listening;
    std::map<Running, MicUser> playing;
    HANDLE waits[2] = {stop_, rescan_};
    do {
      if (!devices) continue;
      std::set<DWORD> listeners;
      std::set<DWORD> players;
      std::set<std::wstring> present;
      const auto scan = [&](EDataFlow flow, std::set<DWORD>* pids) {
        ForEachActiveSession(
            devices.Get(), flow, [&](IMMDevice* device, void*) {
              LPWSTR id = nullptr;
              if (FAILED(device->GetId(&id))) return;
              const std::wstring key =
                  std::wstring(flow == eCapture ? L"in " : L"out ") + id;
              ::CoTaskMemFree(id);
              present.insert(key);
              auto found = watched.find(key);
              if (found == watched.end()) {
                Watched entry;
                if (FAILED(device->Activate(
                        __uuidof(IAudioSessionManager2), CLSCTX_ALL, nullptr,
                        reinterpret_cast<void**>(
                            entry.manager.GetAddressOf())))) {
                  return;
                }
                // Listing once first is what makes Windows send the notices.
                ActivePids(entry.manager.Get(), pids);
                entry.notification = new SessionCreated(rescan_);
                if (FAILED(entry.manager->RegisterSessionNotification(
                        entry.notification))) {
                  entry.notification->Release();
                  entry.notification = nullptr;
                }
                found = watched.emplace(key, std::move(entry)).first;
              }
              ActivePids(found->second.manager.Get(), pids);
            });
      };
      scan(eCapture, &listeners);
      scan(eRender, &players);
      for (auto it = watched.begin(); it != watched.end();) {
        if (present.count(it->first)) {
          ++it;
          continue;
        }
        if (it->second.notification) {
          it->second.manager->UnregisterSessionNotification(
              it->second.notification);
          it->second.notification->Release();
        }
        it = watched.erase(it);
      }
      const auto update = [&](const std::set<DWORD>& pids,
                              std::map<Running, MicUser>* known, Change began,
                              Change ended) {
        std::map<Running, MicUser> now;
        for (DWORD pid : pids) {
          if (ignored_.count(pid)) continue;
          const Running running{pid, StartedAt(pid)};
          auto seen = known->find(running);
          now[running] = seen != known->end() ? seen->second : Describe(pid);
        }
        for (const auto& [running, user] : *known) {
          if (!now.count(running)) on_change_(ended, user);
        }
        for (const auto& [running, user] : now) {
          if (!known->count(running)) on_change_(began, user);
        }
        *known = std::move(now);
      };
      update(listeners, &listening, Change::kStarted, Change::kEnded);
      update(players, &playing, Change::kPlaying, Change::kStoppedPlaying);
    } while (::WaitForMultipleObjects(2, waits, FALSE, 1000) != WAIT_OBJECT_0);
    for (auto& [key, entry] : watched) {
      if (entry.notification) {
        entry.manager->UnregisterSessionNotification(entry.notification);
        entry.notification->Release();
      }
    }
  }
  ::CoUninitialize();
}

bool OtherAppsPlaying(DWORD excluded) {
  ComPtr<IMMDeviceEnumerator> devices;
  if (FAILED(::CoCreateInstance(__uuidof(MMDeviceEnumerator), nullptr,
                                CLSCTX_ALL, IID_PPV_ARGS(&devices)))) {
    return false;
  }
  std::set<DWORD> pids;
  ForEachActiveSession(devices.Get(), eRender, [&](IMMDevice* device, void*) {
    ComPtr<IAudioSessionManager2> manager;
    if (SUCCEEDED(device->Activate(
            __uuidof(IAudioSessionManager2), CLSCTX_ALL, nullptr,
            reinterpret_cast<void**>(manager.GetAddressOf())))) {
      ActivePids(manager.Get(), &pids);
    }
  });
  pids.erase(excluded);
  pids.erase(::GetCurrentProcessId());
  return !pids.empty();
}

std::wstring ExePathFor(const std::string& bundle_id) {
  if (bundle_id.empty()) return {};
  {
    std::lock_guard<std::mutex> lock(known_paths_mutex);
    auto found = known_paths.find(bundle_id);
    if (found != known_paths.end()) return found->second;
  }
  const std::wstring key =
      L"Software\\Microsoft\\Windows\\CurrentVersion\\App Paths\\" +
      Wide(bundle_id);
  for (HKEY root : {HKEY_CURRENT_USER, HKEY_LOCAL_MACHINE}) {
    wchar_t path[MAX_PATH * 2];
    DWORD size = sizeof(path);
    if (::RegGetValueW(root, key.c_str(), nullptr, RRF_RT_REG_SZ, nullptr, path,
                       &size) == ERROR_SUCCESS) {
      std::wstring found(path);
      if (found.size() > 1 && found.front() == L'"') {
        found = found.substr(1, found.find(L'"', 1) - 1);
      }
      return found;
    }
  }
  return {};
}
