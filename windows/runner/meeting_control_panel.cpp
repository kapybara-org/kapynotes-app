#include "meeting_control_panel.h"

#include <commctrl.h>
#include <dwmapi.h>
#include <flutter/standard_method_codec.h>

#include <cmath>

using flutter::EncodableMap;
using flutter::EncodableValue;

// In flutter_windows.dll but not yet in its public header: a view of its own
// on an engine that already runs, which the engine doesn't own.
extern "C" {
typedef struct {
  int width;
  int height;
} FlutterDesktopViewControllerProperties;

FLUTTER_EXPORT FlutterDesktopViewControllerRef
FlutterDesktopEngineCreateViewController(
    FlutterDesktopEngineRef engine,
    const FlutterDesktopViewControllerProperties* properties);

FLUTTER_EXPORT FlutterDesktopEngineRef
FlutterDesktopEngineForId(int64_t engine_id);
}

namespace {

constexpr char kChannel[] = "kapynotes/meeting_control";
constexpr wchar_t kWindowClass[] = L"KapyNotesMeetingControl";
constexpr UINT_PTR kTopmostTimer = 1;
constexpr UINT_PTR kViewSubclass = 0x4b4d43;

// How far the control sits from the screen's top edge, and from the corner.
constexpr double kEdgeGap = 8;
constexpr double kCornerGap = 10;

const EncodableValue* Field(const EncodableValue* arguments, const char* key) {
  const auto* map = std::get_if<EncodableMap>(arguments);
  if (!map) return nullptr;
  auto found = map->find(EncodableValue(key));
  return found == map->end() ? nullptr : &found->second;
}

double Number(const EncodableValue* arguments, const char* key,
              double otherwise) {
  const EncodableValue* value = Field(arguments, key);
  if (!value) return otherwise;
  if (const auto* d = std::get_if<double>(value)) return *d;
  if (const auto* i = std::get_if<int32_t>(value)) return *i;
  if (const auto* l = std::get_if<int64_t>(value))
    return static_cast<double>(*l);
  return otherwise;
}

double ScaleOf(HMONITOR monitor) {
  const UINT dpi = FlutterDesktopGetDpiForMonitor(monitor);
  return dpi == 0 ? 1.0 : dpi / 96.0;
}

// The screen the person is looking at: the one holding the window in front,
// which is the call's.
HMONITOR CallScreen(HWND own) {
  HWND front = ::GetForegroundWindow();
  if (!front || front == own) front = ::GetDesktopWindow();
  return ::MonitorFromWindow(front, MONITOR_DEFAULTTOPRIMARY);
}

void KeepOnTop(HWND window) {
  ::SetWindowPos(window, HWND_TOPMOST, 0, 0, 0, 0,
                 SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE | SWP_NOOWNERZORDER);
}

}  // namespace

MeetingControlPanel::MeetingControlPanel(flutter::BinaryMessenger* messenger) {
  channel_ = std::make_unique<flutter::MethodChannel<EncodableValue>>(
      messenger, kChannel, &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler([this](const auto& call, auto result) {
    Handle(call, std::move(result));
  });
}

MeetingControlPanel::~MeetingControlPanel() {
  channel_->SetMethodCallHandler(nullptr);
  if (view_) ::RemoveWindowSubclass(view_, ViewProc, kViewSubclass);
  // Before the engine it is a view of.
  if (controller_) FlutterDesktopViewControllerDestroy(controller_);
  if (window_) ::DestroyWindow(window_);
}

void MeetingControlPanel::Handle(
    const flutter::MethodCall<EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<EncodableValue>> result) {
  const std::string& method = call.method_name();
  const EncodableValue* arguments = call.arguments();
  if (method == "isSupported") {
    result->Success(EncodableValue(true));
  } else if (method == "screen") {
    // No notch and no menu bar on Windows: only how wide the screen is.
    HMONITOR monitor = CallScreen(window_);
    MONITORINFO info{sizeof(info)};
    ::GetMonitorInfoW(monitor, &info);
    const double width =
        (info.rcMonitor.right - info.rcMonitor.left) / ScaleOf(monitor);
    result->Success(EncodableValue(
        EncodableMap{{EncodableValue("width"), EncodableValue(width)}}));
  } else if (method == "show") {
    if (!Ensure(arguments)) return result->Success();
    monitor_ = CallScreen(window_);
    Placement placement;
    placement.width = Number(arguments, "width", 360);
    placement.height = Number(arguments, "height", 40);
    const auto* place = Field(arguments, "place");
    const auto* name = place ? std::get_if<std::string>(place) : nullptr;
    placement.corner = name && *name == "corner";
    // Composed but unseen until "reveal", so its first frame is drawn
    // before anyone sees it.
    BOOL cloak = TRUE;
    ::DwmSetWindowAttribute(window_, DWMWA_CLOAK, &cloak, sizeof(cloak));
    Place(placement);
    ::ShowWindow(window_, SW_SHOWNOACTIVATE);
    KeepOnTop(window_);
    ::SetTimer(window_, kTopmostTimer, 1000, nullptr);
    result->Success(EncodableValue(static_cast<int64_t>(
        FlutterDesktopViewControllerGetViewId(controller_))));
  } else if (method == "reveal") {
    if (window_ && ::IsWindowVisible(window_)) {
      BOOL cloak = FALSE;
      ::DwmSetWindowAttribute(window_, DWMWA_CLOAK, &cloak, sizeof(cloak));
      KeepOnTop(window_);
    }
    result->Success();
  } else if (method == "place") {
    if (window_) {
      Placement placement;
      placement.width = Number(arguments, "width", 360);
      placement.height = Number(arguments, "height", 40);
      const auto* place = Field(arguments, "place");
      const auto* name = place ? std::get_if<std::string>(place) : nullptr;
      placement.corner = name && *name == "corner";
      Place(placement);
    }
    result->Success();
  } else if (method == "hide") {
    if (window_) {
      ::KillTimer(window_, kTopmostTimer);
      ::ShowWindow(window_, SW_HIDE);
    }
    if (hovering_) Hover(false);
    result->Success();
  } else {
    result->NotImplemented();
  }
}

bool MeetingControlPanel::Ensure(const EncodableValue* arguments) {
  if (controller_) return true;
  const EncodableValue* id = Field(arguments, "engine");
  int64_t engine_id = 0;
  if (id) {
    if (const auto* l = std::get_if<int64_t>(id)) engine_id = *l;
    if (const auto* i = std::get_if<int32_t>(id)) engine_id = *i;
  }
  if (engine_id == 0) return false;
  FlutterDesktopEngineRef engine = FlutterDesktopEngineForId(engine_id);
  if (!engine) return false;

  WNDCLASSW window_class{};
  window_class.lpfnWndProc = WindowProc;
  window_class.hInstance = ::GetModuleHandleW(nullptr);
  window_class.hCursor = ::LoadCursorW(nullptr, IDC_ARROW);
  window_class.lpszClassName = kWindowClass;
  ::RegisterClassW(&window_class);
  window_ = ::CreateWindowExW(
      WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE, kWindowClass,
      L"Kapy Notes", WS_POPUP | WS_CLIPCHILDREN, 0, 0, 360, 40, nullptr,
      nullptr, window_class.hInstance, this);
  if (!window_) return false;
  // The DWM paints what Flutter leaves clear, so the control's rounded shape
  // shows what is behind it; no frame, shadow or rounding of the DWM's own.
  MARGINS margins{-1, -1, -1, -1};
  ::DwmExtendFrameIntoClientArea(window_, &margins);
  DWMNCRENDERINGPOLICY policy = DWMNCRP_DISABLED;
  ::DwmSetWindowAttribute(window_, DWMWA_NCRENDERING_POLICY, &policy,
                          sizeof(policy));
  DWORD corners = 1;  // DWMWCP_DONOTROUND, on Windows 11.
  ::DwmSetWindowAttribute(window_, 33 /* DWMWA_WINDOW_CORNER_PREFERENCE */,
                          &corners, sizeof(corners));
  BOOL no_transitions = TRUE;
  ::DwmSetWindowAttribute(window_, DWMWA_TRANSITIONS_FORCEDISABLED,
                          &no_transitions, sizeof(no_transitions));

  FlutterDesktopViewControllerProperties properties{360, 40};
  controller_ = FlutterDesktopEngineCreateViewController(engine, &properties);
  if (!controller_) {
    ::DestroyWindow(window_);
    window_ = nullptr;
    return false;
  }
  view_ = FlutterDesktopViewGetHWND(
      FlutterDesktopViewControllerGetView(controller_));
  ::SetParent(view_, window_);
  ::SetWindowSubclass(view_, ViewProc, kViewSubclass,
                      reinterpret_cast<DWORD_PTR>(this));
  ::ShowWindow(view_, SW_SHOW);
  return true;
}

// At the top edge, centred, just under the top of the screen; or in the top
// right corner, clear of a taskbar at the top either way.
void MeetingControlPanel::Place(const Placement& placement) {
  placement_ = placement;
  if (!window_) return;
  if (!monitor_) monitor_ = CallScreen(window_);
  MONITORINFO info{sizeof(info)};
  if (!::GetMonitorInfoW(monitor_, &info)) return;
  const double scale = ScaleOf(monitor_);
  const int width = static_cast<int>(std::ceil(placement.width * scale));
  const int height = static_cast<int>(std::ceil(placement.height * scale));
  const RECT& work = info.rcWork;
  int x;
  int y;
  if (placement.corner) {
    x = work.right - width - static_cast<int>(std::lround(kCornerGap * scale));
    y = work.top + static_cast<int>(std::lround(kCornerGap * scale));
  } else {
    x = info.rcMonitor.left +
        (info.rcMonitor.right - info.rcMonitor.left - width) / 2;
    y = work.top + static_cast<int>(std::lround(kEdgeGap * scale));
  }
  ::SetWindowPos(window_, HWND_TOPMOST, x, y, width, height,
                 SWP_NOACTIVATE | SWP_NOOWNERZORDER);
  if (view_) ::MoveWindow(view_, 0, 0, width, height, TRUE);
}

void MeetingControlPanel::Hover(bool over) {
  hovering_ = over;
  channel_->InvokeMethod("hover", std::make_unique<EncodableValue>(over));
}

LRESULT CALLBACK MeetingControlPanel::WindowProc(HWND window, UINT message,
                                                 WPARAM wparam, LPARAM lparam) {
  if (message == WM_NCCREATE) {
    auto* create = reinterpret_cast<CREATESTRUCTW*>(lparam);
    ::SetWindowLongPtrW(window, GWLP_USERDATA,
                        reinterpret_cast<LONG_PTR>(create->lpCreateParams));
  }
  switch (message) {
    case WM_MOUSEACTIVATE:
      return MA_NOACTIVATE;
    case WM_TIMER:
      if (wparam == kTopmostTimer) {
        KeepOnTop(window);
        return 0;
      }
      break;
    case WM_SIZE: {
      HWND child = ::GetWindow(window, GW_CHILD);
      if (child) {
        ::MoveWindow(child, 0, 0, LOWORD(lparam), HIWORD(lparam), TRUE);
      }
      return 0;
    }
    case WM_DPICHANGED: {
      auto* self = reinterpret_cast<MeetingControlPanel*>(
          ::GetWindowLongPtrW(window, GWLP_USERDATA));
      if (self) self->Place(self->placement_);
      return 0;
    }
  }
  return ::DefWindowProcW(window, message, wparam, lparam);
}

LRESULT CALLBACK MeetingControlPanel::ViewProc(HWND window, UINT message,
                                               WPARAM wparam, LPARAM lparam,
                                               UINT_PTR, DWORD_PTR data) {
  auto* self = reinterpret_cast<MeetingControlPanel*>(data);
  switch (message) {
    // The engine's view would take the keyboard on a click; the call keeps
    // it.
    case WM_MOUSEACTIVATE:
      return MA_NOACTIVATE;
    case WM_MOUSEMOVE:
      if (!self->hovering_) {
        TRACKMOUSEEVENT track{sizeof(track), TME_LEAVE, window, 0};
        ::TrackMouseEvent(&track);
        self->Hover(true);
      }
      break;
    case WM_MOUSELEAVE:
      if (self->hovering_) self->Hover(false);
      break;
  }
  return ::DefSubclassProc(window, message, wparam, lparam);
}
