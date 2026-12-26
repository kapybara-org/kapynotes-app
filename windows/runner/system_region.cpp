#include "system_region.h"

#include <windows.h>

#include <memory>
#include <string>

#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include "utils.h"

namespace {

using flutter::EncodableValue;

constexpr char kChannelName[] = "kapynotes/region";

// "Country or region" in Settings — the home location, which is the setting
// that actually says where the user is. Resolved at run time rather than
// linked: it arrived in Windows 10 1709, and looking it up this way means the
// runner still builds against an SDK that predates it and still runs on a
// system that lacks it.
std::wstring GeoName() {
  using GetUserDefaultGeoNameFn = int(WINAPI*)(LPWSTR, int);
  HMODULE kernel = ::GetModuleHandleW(L"kernel32.dll");
  if (kernel == nullptr) {
    return L"";
  }
  auto get_geo_name = reinterpret_cast<GetUserDefaultGeoNameFn>(
      ::GetProcAddress(kernel, "GetUserDefaultGeoName"));
  if (get_geo_name == nullptr) {
    return L"";
  }
  // Asks for the length first; the answer counts the terminator.
  int length = get_geo_name(nullptr, 0);
  if (length <= 1) {
    return L"";
  }
  std::wstring buffer(length, L'\0');
  if (get_geo_name(buffer.data(), length) == 0) {
    return L"";
  }
  buffer.resize(::wcslen(buffer.c_str()));
  return buffer;
}

// The regional format's own country, for systems too old to have the setting
// above. Not as direct — it is the format the user reads numbers in rather
// than where they live — but on this question those two agree.
std::wstring FormatCountry() {
  wchar_t buffer[16] = {};
  int written = ::GetLocaleInfoEx(LOCALE_NAME_USER_DEFAULT,
                                  LOCALE_SISO3166CTRYNAME, buffer,
                                  static_cast<int>(std::size(buffer)));
  if (written <= 1) {
    return L"";
  }
  return std::wstring(buffer, written - 1);
}

// "First day of week" in Region settings, as Dart's DateTime.weekday: Windows
// counts Monday as 0 and Dart as 1. Null where Windows did not answer.
EncodableValue FirstWeekday() {
  wchar_t buffer[4] = {};
  if (::GetLocaleInfoEx(LOCALE_NAME_USER_DEFAULT, LOCALE_IFIRSTDAYOFWEEK,
                        buffer, static_cast<int>(std::size(buffer))) <= 1) {
    return EncodableValue();
  }
  int day = buffer[0] - L'0';
  if (day < 0 || day > 6) {
    return EncodableValue();
  }
  return EncodableValue(day + 1);
}

// Whether the "Short time" format the taskbar clock uses is 24-hour: "HH:mm"
// has an H, "h:mm tt" an h. Text in single quotes is literal and skipped.
EncodableValue Use24Hour() {
  wchar_t buffer[80] = {};
  if (::GetLocaleInfoEx(LOCALE_NAME_USER_DEFAULT, LOCALE_SSHORTTIME, buffer,
                        static_cast<int>(std::size(buffer))) <= 1) {
    return EncodableValue();
  }
  bool quoted = false;
  for (const wchar_t* c = buffer; *c != L'\0'; ++c) {
    if (*c == L'\'') {
      quoted = !quoted;
    } else if (!quoted && *c == L'H') {
      return EncodableValue(true);
    } else if (!quoted && *c == L'h') {
      return EncodableValue(false);
    }
  }
  return EncodableValue();
}

}  // namespace

std::unique_ptr<flutter::MethodChannel<EncodableValue>>
RegisterSystemRegionChannel(flutter::BinaryMessenger* messenger) {
  auto channel = std::make_unique<flutter::MethodChannel<EncodableValue>>(
      messenger, kChannelName, &flutter::StandardMethodCodec::GetInstance());

  channel->SetMethodCallHandler(
      [](const flutter::MethodCall<EncodableValue>& call,
         std::unique_ptr<flutter::MethodResult<EncodableValue>> result) {
        if (call.method_name() == "time") {
          result->Success(EncodableValue(flutter::EncodableMap{
              {EncodableValue("firstWeekday"), FirstWeekday()},
              {EncodableValue("use24Hour"), Use24Hour()},
          }));
          return;
        }
        if (call.method_name() != "region") {
          result->NotImplemented();
          return;
        }
        std::wstring region = GeoName();
        if (region.empty()) {
          region = FormatCountry();
        }
        // Null rather than an empty string where nothing named a country:
        // Dart reads that as "fall back to the language".
        if (region.empty()) {
          result->Success();
          return;
        }
        result->Success(EncodableValue(Utf8FromUtf16(region.c_str())));
      });

  return channel;
}
