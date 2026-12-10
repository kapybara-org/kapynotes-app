#include "window_placement.h"

#include <flutter_windows.h>

#include <cstdio>
#include <optional>
#include <string>
#include <vector>

#include <flutter/standard_method_codec.h>

#include "startup_log.h"
#include "window_bounds.h"

namespace {

using flutter::EncodableMap;
using flutter::EncodableValue;

constexpr char kChannelName[] = "kapynotes/window_placement";

BOOL CALLBACK AddMonitor(HMONITOR monitor, HDC, LPRECT, LPARAM data) {
  MONITORINFO info = {sizeof(info)};
  if (::GetMonitorInfoW(monitor, &info)) {
    auto* monitors = reinterpret_cast<std::vector<MonitorArea>*>(data);
    monitors->push_back({info.rcMonitor, info.rcWork,
                         FlutterDesktopGetDpiForMonitor(monitor) / 96.0,
                         (info.dwFlags & MONITORINFOF_PRIMARY) != 0});
  }
  return TRUE;
}

std::vector<MonitorArea> Monitors() {
  std::vector<MonitorArea> monitors;
  ::EnumDisplayMonitors(nullptr, nullptr, AddMonitor,
                        reinterpret_cast<LPARAM>(&monitors));
  return monitors;
}

std::string Describe(const RECT& rect) {
  char text[64];
  std::snprintf(text, sizeof(text), "%ld,%ld %ldx%ld", rect.left, rect.top,
                rect.right - rect.left, rect.bottom - rect.top);
  return text;
}

std::string DescribeMonitors(const std::vector<MonitorArea>& monitors) {
  std::string text = "monitors";
  for (const auto& monitor : monitors) {
    char scale[32];
    std::snprintf(scale, sizeof(scale), " @%.0f%%%s", monitor.scale * 100,
                  monitor.primary ? " primary" : "");
    text += " [" + Describe(monitor.bounds) + " work " +
            Describe(monitor.work) + scale + "]";
  }
  return text;
}

// Moves the window to [target], twice where the first move crossed onto a
// monitor of another scale: the runner answers that crossing by resizing the
// window to Windows' suggestion, which is not the size asked for.
void MoveTo(HWND window, const RECT& target) {
  for (int attempt = 0; attempt < 2; ++attempt) {
    ::SetWindowPos(window, nullptr, target.left, target.top,
                   target.right - target.left, target.bottom - target.top,
                   SWP_NOZORDER | SWP_NOACTIVATE | SWP_NOOWNERZORDER);
    RECT now;
    if (!::GetWindowRect(window, &now) || ::EqualRect(&now, &target)) {
      return;
    }
  }
}

std::optional<double> ReadDouble(const EncodableMap& map, const char* key) {
  const auto found = map.find(EncodableValue(key));
  if (found == map.end()) {
    return std::nullopt;
  }
  if (const auto* value = std::get_if<double>(&found->second)) {
    return *value;
  }
  if (const auto* value = std::get_if<int32_t>(&found->second)) {
    return *value;
  }
  return std::nullopt;
}

}  // namespace

std::string DescribeWindow(HWND window) {
  RECT rect = {};
  ::GetWindowRect(window, &rect);
  const UINT dpi =
      FlutterDesktopGetDpiForMonitor(::MonitorFromWindow(window, MONITOR_DEFAULTTONEAREST));
  char state[96];
  std::snprintf(state, sizeof(state), " @%u%%%s%s%s", dpi * 100 / 96,
                ::IsWindowVisible(window) ? " visible" : " hidden",
                ::IsIconic(window) ? " minimised" : "",
                ::IsZoomed(window) ? " maximised" : "");
  return Describe(rect) + state;
}

void KeepWindowReachable(HWND window, const char* reason) {
  if (::IsIconic(window) || ::IsZoomed(window)) {
    return;
  }
  RECT rect;
  if (!::GetWindowRect(window, &rect)) {
    return;
  }
  const std::vector<MonitorArea> monitors = Monitors();
  const std::optional<RECT> rescued = RescueWindow(rect, monitors);
  if (!rescued) {
    return;
  }
  MoveTo(window, *rescued);
  startup_log::Mark("rescued", std::string(reason) + " from " + Describe(rect) +
                                   " to " + DescribeWindow(window) + " " +
                                   DescribeMonitors(monitors));
}

std::unique_ptr<flutter::MethodChannel<EncodableValue>>
RegisterWindowPlacementChannel(flutter::BinaryMessenger* messenger,
                               HWND window) {
  auto channel = std::make_unique<flutter::MethodChannel<EncodableValue>>(
      messenger, kChannelName, &flutter::StandardMethodCodec::GetInstance());

  channel->SetMethodCallHandler(
      [window](const flutter::MethodCall<EncodableValue>& call,
               std::unique_ptr<flutter::MethodResult<EncodableValue>> result) {
        const auto* args = std::get_if<EncodableMap>(call.arguments());
        if (call.method_name() != "place" || args == nullptr) {
          result->NotImplemented();
          return;
        }
        const auto width = ReadDouble(*args, "width");
        const auto height = ReadDouble(*args, "height");
        const auto x = ReadDouble(*args, "x");
        const auto y = ReadDouble(*args, "y");
        std::optional<LogicalRect> saved;
        if (x && y && width && height) {
          saved = LogicalRect{*x, *y, *width, *height};
        }

        POINT cursor = {};
        ::GetCursorPos(&cursor);
        const std::vector<MonitorArea> monitors = Monitors();
        const std::optional<RECT> target = PlaceWindow(
            monitors, saved, width.value_or(0), height.value_or(0), cursor);
        if (!target) {
          startup_log::Mark("placed", "no monitors");
          result->Success();
          return;
        }
        MoveTo(window, *target);

        RECT placed = {};
        ::GetWindowRect(window, &placed);
        const double scale =
            FlutterDesktopGetDpiForMonitor(
                ::MonitorFromWindow(window, MONITOR_DEFAULTTONEAREST)) /
            96.0;
        startup_log::Mark("placed", std::string(saved ? "saved" : "default") +
                                        " " + DescribeWindow(window) + " " +
                                        DescribeMonitors(monitors));
        result->Success(EncodableValue(EncodableMap{
            {EncodableValue("x"), EncodableValue(placed.left / scale)},
            {EncodableValue("y"), EncodableValue(placed.top / scale)},
            {EncodableValue("width"),
             EncodableValue((placed.right - placed.left) / scale)},
            {EncodableValue("height"),
             EncodableValue((placed.bottom - placed.top) / scale)},
        }));
      });

  return channel;
}
