#include "startup_log.h"

#include <shlobj.h>
#include <windows.h>

#include <cstdio>
#include <string>

#include <flutter/standard_method_codec.h>

namespace startup_log {
namespace {

using flutter::EncodableValue;

constexpr char kChannelName[] = "kapynotes/startup_log";
constexpr LONGLONG kRotateBytes = 256 * 1024;
constexpr size_t kMaxStageLength = 40;

ULONGLONG g_started_at = 0;

// Where path_provider puts the app's support folder, so the log sits beside
// kapy-notes.json: %APPDATA%\<CompanyName>\<ProductName> from Runner.rc.
std::wstring Folder() {
  PWSTR roaming = nullptr;
  if (FAILED(::SHGetKnownFolderPath(FOLDERID_RoamingAppData, 0, nullptr,
                                    &roaming))) {
    ::CoTaskMemFree(roaming);
    return L"";
  }
  std::wstring folder = std::wstring(roaming) + L"\\com.kapybara\\Kapy Notes";
  ::CoTaskMemFree(roaming);
  return folder;
}

std::wstring LogPath() {
  const std::wstring folder = Folder();
  return folder.empty() ? L"" : folder + L"\\startup.log";
}

void Append(const std::string& line) {
  const std::wstring path = LogPath();
  if (path.empty()) {
    return;
  }
  HANDLE file = ::CreateFileW(
      path.c_str(), FILE_APPEND_DATA,
      FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, nullptr,
      OPEN_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (file == INVALID_HANDLE_VALUE) {
    return;
  }
  DWORD written = 0;
  ::WriteFile(file, line.data(), static_cast<DWORD>(line.size()), &written,
              nullptr);
  ::CloseHandle(file);
}

bool IsStageName(const std::string& stage) {
  if (stage.empty() || stage.size() > kMaxStageLength) {
    return false;
  }
  for (char c : stage) {
    if (!((c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '-')) {
      return false;
    }
  }
  return true;
}

}  // namespace

void Begin() {
  g_started_at = ::GetTickCount64();
  const std::wstring folder = Folder();
  if (folder.empty()) {
    return;
  }
  ::SHCreateDirectoryExW(nullptr, folder.c_str(), nullptr);
  const std::wstring path = LogPath();
  WIN32_FILE_ATTRIBUTE_DATA info;
  if (::GetFileAttributesExW(path.c_str(), GetFileExInfoStandard, &info)) {
    const LONGLONG size =
        (static_cast<LONGLONG>(info.nFileSizeHigh) << 32) | info.nFileSizeLow;
    if (size > kRotateBytes) {
      ::MoveFileExW(path.c_str(), (path + L".old").c_str(),
                    MOVEFILE_REPLACE_EXISTING);
    }
  }
  Append("\n");
}

void Mark(const char* stage, const std::string& detail) {
  SYSTEMTIME now;
  ::GetSystemTime(&now);
  const ULONGLONG elapsed = ::GetTickCount64() - g_started_at;
  char head[96];
  std::snprintf(head, sizeof(head),
                "%04u-%02u-%02uT%02u:%02u:%02u.%03uZ +%6llums pid %lu ",
                now.wYear, now.wMonth, now.wDay, now.wHour, now.wMinute,
                now.wSecond, now.wMilliseconds,
                static_cast<unsigned long long>(elapsed),
                static_cast<unsigned long>(::GetCurrentProcessId()));
  std::string line = head;
  line += stage;
  if (!detail.empty()) {
    line += " ";
    line += detail;
  }
  line += "\r\n";
  Append(line);
}

std::unique_ptr<flutter::MethodChannel<EncodableValue>> RegisterChannel(
    flutter::BinaryMessenger* messenger) {
  auto channel = std::make_unique<flutter::MethodChannel<EncodableValue>>(
      messenger, kChannelName, &flutter::StandardMethodCodec::GetInstance());
  channel->SetMethodCallHandler(
      [](const flutter::MethodCall<EncodableValue>& call,
         std::unique_ptr<flutter::MethodResult<EncodableValue>> result) {
        if (call.method_name() != "mark") {
          result->NotImplemented();
          return;
        }
        const auto* stage = std::get_if<std::string>(call.arguments());
        if (stage != nullptr && IsStageName(*stage)) {
          Mark(("dart:" + *stage).c_str());
        }
        result->Success();
      });
  return channel;
}

}  // namespace startup_log
