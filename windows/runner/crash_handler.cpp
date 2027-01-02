#define _CRT_RAND_S

#include "crash_handler.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include <flutter/standard_method_codec.h>
#include <windows.h>

namespace {

wchar_t inbox_dir[MAX_PATH];
LPTOP_LEVEL_EXCEPTION_FILTER previous_filter = nullptr;

bool ModuleOk(const char* name) {
  if (name == nullptr || name[0] == '\0') return false;
  int length = 0;
  for (const char* cursor = name; *cursor != '\0'; ++cursor) {
    char character = *cursor;
    bool letter = (character >= 'A' && character <= 'Z') ||
                  (character >= 'a' && character <= 'z');
    bool digit = character >= '0' && character <= '9';
    bool mark = character == '.' || character == '_' || character == '+' ||
                character == '-';
    if (length == 0 && !letter && !digit) return false;
    if (!letter && !digit && !mark) return false;
    if (++length > 64) return false;
  }
  return true;
}

int Append(char* out, int used, int cap, const char* text) {
  for (const char* cursor = text; *cursor != '\0' && used < cap - 1; ++cursor) {
    out[used++] = *cursor;
  }
  out[used] = '\0';
  return used;
}

void HexWrite(char* out, int* used, int cap, unsigned long long value) {
  char reversed[16];
  int count = 0;
  if (value == 0) {
    reversed[count++] = '0';
  } else {
    while (value != 0 && count < 16) {
      unsigned digit = static_cast<unsigned>(value & 0xfull);
      reversed[count++] = static_cast<char>(
          digit < 10 ? '0' + digit : 'a' + digit - 10);
      value >>= 4;
    }
  }
  for (int index = count - 1; index >= 0 && *used < cap - 1; --index) {
    out[(*used)++] = reversed[index];
  }
  out[*used] = '\0';
}

void WriteUuid(char out[37]) {
  unsigned int values[4] = {};
  for (int index = 0; index < 4; ++index) {
    if (rand_s(&values[index]) != 0) values[index] = 0;
  }
  unsigned char bytes[16];
  memcpy(bytes, values, sizeof(bytes));
  bytes[6] = static_cast<unsigned char>((bytes[6] & 0x0f) | 0x40);
  bytes[8] = static_cast<unsigned char>((bytes[8] & 0x3f) | 0x80);
  static const char* digits = "0123456789abcdef";
  int at = 0;
  for (int index = 0; index < 16; ++index) {
    if (index == 4 || index == 6 || index == 8 || index == 10) out[at++] = '-';
    out[at++] = digits[bytes[index] >> 4];
    out[at++] = digits[bytes[index] & 0x0f];
  }
  out[at] = '\0';
}

bool IdOk(const std::string& id) {
  static const int groups[] = {8, 4, 4, 4, 12};
  int at = 0;
  if (id.size() != 36) return false;
  for (int group = 0; group < 5; ++group) {
    if (group > 0 && id[at++] != '-') return false;
    for (int index = 0; index < groups[group]; ++index) {
      char character = id[at++];
      bool hex = (character >= '0' && character <= '9') ||
                 (character >= 'a' && character <= 'f');
      if (!hex) return false;
    }
  }
  return true;
}

void RememberDirectory() {
  inbox_dir[0] = L'\0';
  wchar_t local[MAX_PATH];
  DWORD got = ::GetEnvironmentVariableW(L"LOCALAPPDATA", local, MAX_PATH);
  if (got == 0 || got >= MAX_PATH) return;
  for (wchar_t* cursor = local; *cursor != L'\0'; ++cursor) {
    if (*cursor == L'\n' || *cursor == L'\r') return;
  }
  wchar_t notes[MAX_PATH];
  wchar_t crashes[MAX_PATH];
  if (swprintf_s(notes, L"%s\\KapyNotes", local) < 0) return;
  if (swprintf_s(crashes, L"%s\\crashes", notes) < 0) return;
  if (swprintf_s(inbox_dir, L"%s\\inbox", crashes) < 0) {
    inbox_dir[0] = L'\0';
    return;
  }
  ::CreateDirectoryW(notes, nullptr);
  ::CreateDirectoryW(crashes, nullptr);
  ::CreateDirectoryW(inbox_dir, nullptr);
}

const char* BaseName(const char* path) {
  const char* slash = strrchr(path, '\\');
  const char* other = strrchr(path, '/');
  if (other != nullptr && (slash == nullptr || other > slash)) slash = other;
  return slash == nullptr ? path : slash + 1;
}

void WriteNativeCrash(EXCEPTION_POINTERS* info) {
  if (inbox_dir[0] == L'\0' || info == nullptr ||
      info->ExceptionRecord == nullptr) {
    return;
  }
  char signal[9];
  sprintf_s(signal, "%08x", info->ExceptionRecord->ExceptionCode);
  void* frames[32];
  USHORT count = ::CaptureStackBackTrace(0, 32, frames, nullptr);
  char body[8192];
  int used = 0;
  char id[37];
  WriteUuid(id);
  used = Append(body, used, sizeof(body), "{\"id\":\"");
  used = Append(body, used, sizeof(body), id);
  used = Append(body, used, sizeof(body), "\",\"kind\":\"native\",\"signal\":\"");
  used = Append(body, used, sizeof(body), signal);
  used = Append(body, used, sizeof(body), "\",\"frames\":[");
  int written = 0;
  for (USHORT index = 0; index < count && written < 32; ++index) {
    HMODULE module = nullptr;
    if (!::GetModuleHandleExW(
            GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS |
                GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT,
            reinterpret_cast<LPCWSTR>(frames[index]), &module) ||
        module == nullptr) {
      continue;
    }
    wchar_t path[MAX_PATH];
    DWORD length = ::GetModuleFileNameW(module, path, MAX_PATH);
    if (length == 0 || length >= MAX_PATH) continue;
    char narrow[MAX_PATH];
    int copied = ::WideCharToMultiByte(CP_UTF8, 0, path, -1, narrow, MAX_PATH,
                                       nullptr, nullptr);
    if (copied <= 0) continue;
    const char* name = BaseName(narrow);
    if (!ModuleOk(name)) continue;
    auto address = reinterpret_cast<uintptr_t>(frames[index]);
    auto base = reinterpret_cast<uintptr_t>(module);
    unsigned long long offset = address >= base ? address - base : address;
    if (written > 0) used = Append(body, used, sizeof(body), ",");
    used = Append(body, used, sizeof(body), "{\"module\":\"");
    used = Append(body, used, sizeof(body), name);
    used = Append(body, used, sizeof(body), "\",\"offset\":\"");
    HexWrite(body, &used, sizeof(body), offset);
    used = Append(body, used, sizeof(body), "\"}");
    written++;
  }
  used = Append(body, used, sizeof(body), "]}");
  wchar_t file_name[MAX_PATH];
  if (swprintf_s(file_name, L"%s\\%hs.json", inbox_dir, id) < 0) return;
  HANDLE file = ::CreateFileW(file_name, GENERIC_WRITE, 0, nullptr,
                              CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (file == INVALID_HANDLE_VALUE) return;
  DWORD wrote = 0;
  ::WriteFile(file, body, static_cast<DWORD>(used), &wrote, nullptr);
  ::CloseHandle(file);
}

LONG WINAPI OnCrash(EXCEPTION_POINTERS* info) {
  WriteNativeCrash(info);
  if (previous_filter != nullptr) return previous_filter(info);
  return EXCEPTION_CONTINUE_SEARCH;
}

flutter::EncodableList ReadInbox() {
  flutter::EncodableList list;
  if (inbox_dir[0] == L'\0') return list;
  wchar_t pattern[MAX_PATH];
  if (swprintf_s(pattern, L"%s\\*.json", inbox_dir) < 0) return list;
  WIN32_FIND_DATAW found;
  HANDLE search = ::FindFirstFileW(pattern, &found);
  if (search == INVALID_HANDLE_VALUE) return list;
  do {
    if ((found.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) != 0) continue;
    wchar_t path[MAX_PATH];
    if (swprintf_s(path, L"%s\\%s", inbox_dir, found.cFileName) < 0) continue;
    HANDLE file = ::CreateFileW(path, GENERIC_READ, FILE_SHARE_READ, nullptr,
                                OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
    if (file == INVALID_HANDLE_VALUE) continue;
    DWORD size = ::GetFileSize(file, nullptr);
    if (size == 0 || size >= 65536) {
      ::CloseHandle(file);
      continue;
    }
    std::string contents(size, '\0');
    DWORD read = 0;
    BOOL ok = ::ReadFile(file, contents.data(), size, &read, nullptr);
    ::CloseHandle(file);
    if (!ok || read != size || contents.find('\0') != std::string::npos) {
      continue;
    }
    list.push_back(flutter::EncodableValue(contents));
  } while (::FindNextFileW(search, &found));
  ::FindClose(search);
  return list;
}

void DeleteAcked(const flutter::EncodableValue* args) {
  if (inbox_dir[0] == L'\0' || args == nullptr) return;
  const auto* ids = std::get_if<flutter::EncodableList>(args);
  if (ids == nullptr) return;
  for (const auto& item : *ids) {
    const auto* id = std::get_if<std::string>(&item);
    if (id == nullptr || !IdOk(*id)) continue;
    wchar_t path[MAX_PATH];
    if (swprintf_s(path, L"%s\\%hs.json", inbox_dir, id->c_str()) < 0) continue;
    ::DeleteFileW(path);
  }
}

}  // namespace

void install_crash_handler() {
  RememberDirectory();
  previous_filter = ::SetUnhandledExceptionFilter(OnCrash);
#ifndef NDEBUG
  wchar_t probe[16];
  DWORD got = ::GetEnvironmentVariableW(L"KAPYNOTES_CRASH", probe, 16);
  if (got > 0 && got < 16 && wcscmp(probe, L"segv") == 0) {
    volatile int* fault = nullptr;
    *fault = 1;
  }
#endif
}

std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
RegisterCrashChannel(flutter::BinaryMessenger* messenger) {
  if (inbox_dir[0] == L'\0') RememberDirectory();
  auto channel =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          messenger, "kapynotes/crashes",
          &flutter::StandardMethodCodec::GetInstance());
  channel->SetMethodCallHandler(
      [](const flutter::MethodCall<flutter::EncodableValue>& call,
         std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
             result) {
        if (call.method_name() == "take") {
          result->Success(flutter::EncodableValue(ReadInbox()));
          return;
        }
        if (call.method_name() == "ack") {
          DeleteAcked(call.arguments());
          result->Success();
          return;
        }
        result->NotImplemented();
      });
  return channel;
}
