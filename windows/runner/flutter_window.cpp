#include "flutter_window.h"

#include <commctrl.h>

#include <cwchar>
#include <optional>

#include <flutter/standard_method_codec.h>

#include "flutter/generated_plugin_registrant.h"
#include "startup_log.h"
#include "synthetic_keys.h"
#include "system_region.h"
#include "system_share.h"
#include "window_placement.h"

namespace {

// Restart Manager gives an application that answers its shutdown messages 30
// seconds before it terminates it, so this deadline is only ever reached by a
// Dart side that is wedged. Leaving under our own power is worth waiting for:
// a terminated process leaves its tray icon on screen until the next
// mouse-over sweeps it up, and whatever it had not written yet is gone.
constexpr UINT_PTR kLeaveTimerId = 1;
constexpr UINT kLeaveDeadlineMs = 10000;

// The window waits for Dart to place it and for the first frame, which is
// what keeps it from showing in the wrong place or empty. Past this, a late
// window is better than none: a start-up stuck on a plugin or a slow disk
// would otherwise leave the app running with nothing on screen.
constexpr UINT_PTR kShowTimerId = 2;
constexpr UINT kShowDeadlineMs = 5000;

// One message, one direction. The Dart end is lib/core/system_shutdown.dart.
constexpr char kShutdownChannel[] = "kapynotes/system_shutdown";

// A launch at login, which the Run entry starts with --background: Dart shows
// the window, or keeps it in the notification area, so neither the first
// frame nor the deadline does.
bool StartedInBackground() {
  int count = 0;
  wchar_t** arguments = ::CommandLineToArgvW(::GetCommandLineW(), &count);
  if (arguments == nullptr) {
    return false;
  }
  bool background = false;
  for (int i = 1; i < count; i++) {
    if (::wcscmp(arguments[i], L"--background") == 0) {
      background = true;
    }
  }
  ::LocalFree(arguments);
  return background;
}

// The Flutter view's own paint until the first frame: the paper, where
// Windows would show white whatever the look.
constexpr UINT_PTR kPaperSubclassId = 0x9a9e5;

LRESULT CALLBACK PaperProc(HWND view, UINT message, WPARAM wparam,
                           LPARAM lparam, UINT_PTR id, DWORD_PTR) {
  switch (message) {
    case WM_ERASEBKGND:
      if (Win32Window::PaintPaper(view, reinterpret_cast<HDC>(wparam))) {
        return 1;
      }
      break;
    case WM_PAINT: {
      HDC dc = ::GetDC(view);
      Win32Window::PaintPaper(view, dc);
      ::ReleaseDC(view, dc);
      break;
    }
    case WM_NCDESTROY:
      ::RemoveWindowSubclass(view, PaperProc, id);
      break;
  }
  return ::DefSubclassProc(view, message, wparam, lparam);
}

}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  login_item_channel_ =
      RegisterLoginItemChannel(flutter_controller_->engine()->messenger());
  rich_clipboard_channel_ = RegisterRichClipboardChannel(
      flutter_controller_->engine()->messenger(), GetHandle());
  spell_check_channel_ =
      RegisterSpellCheckChannel(flutter_controller_->engine()->messenger());
  window_material_channel_ = RegisterWindowMaterialChannel(
      flutter_controller_->engine()->messenger(), GetHandle());
  audio_decode_channel_ =
      RegisterAudioDecodeChannel(flutter_controller_->engine()->messenger());
  ai_media_channel_ =
      RegisterAiMediaChannel(flutter_controller_->engine()->messenger());
  system_region_channel_ =
      RegisterSystemRegionChannel(flutter_controller_->engine()->messenger());
  system_share_channel_ = RegisterSystemShareChannel(
      flutter_controller_->engine()->messenger(), GetHandle());
  startup_log_channel_ = startup_log::RegisterChannel(
      flutter_controller_->engine()->messenger());
  window_placement_channel_ = RegisterWindowPlacementChannel(
      flutter_controller_->engine()->messenger(), GetHandle());
  screen_capture_channel_ = RegisterScreenCaptureChannel(
      flutter_controller_->engine()->messenger(), GetHandle());
  meeting_audio_ = std::make_unique<MeetingAudio>(
      flutter_controller_->engine()->messenger());
  talk_audio_ = std::make_unique<TalkAudio>(
      flutter_controller_->engine()->messenger(), GetHandle());
  meeting_control_panel_ = std::make_unique<MeetingControlPanel>(
      flutter_controller_->engine()->messenger());
  shutdown_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), kShutdownChannel,
          &flutter::StandardMethodCodec::GetInstance());
  SetChildContent(flutter_controller_->view()->GetNativeWindow());
  caption_buttons_ = std::make_unique<CaptionButtons>(
      flutter_controller_->engine()->messenger(), GetHandle());
  caption_buttons_->AttachView(flutter_controller_->view()->GetNativeWindow());
  // Before the first keystroke can arrive: the engine's window is where key
  // messages land, and those that other programs send need mending first.
  RepairSyntheticKeys(flutter_controller_->view()->GetNativeWindow());
  const HWND view = flutter_controller_->view()->GetNativeWindow();
  ::SetWindowSubclass(view, PaperProc, kPaperSubclassId, 0);

  const bool background = StartedInBackground();
  flutter_controller_->engine()->SetNextFrameCallback([this, background,
                                                       view]() {
    startup_log::Mark("first-frame");
    Win32Window::PaperDone();
    ::RemoveWindowSubclass(view, PaperProc, kPaperSubclassId);
    if (!background) {
      this->Show();
    }
  });
  if (!background) {
    ::SetTimer(GetHandle(), kShowTimerId, kShowDeadlineMs, nullptr);
  }
  startup_log::Mark("engine-started", DescribeWindow(GetHandle()));

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  // Before the engine it borrows its messenger from.
  login_item_channel_ = nullptr;
  rich_clipboard_channel_ = nullptr;
  spell_check_channel_ = nullptr;
  window_material_channel_ = nullptr;
  shutdown_channel_ = nullptr;
  startup_log_channel_ = nullptr;
  window_placement_channel_ = nullptr;
  caption_buttons_ = nullptr;
  screen_capture_channel_ = nullptr;
  system_share_channel_ = nullptr;
  meeting_audio_ = nullptr;
  talk_audio_ = nullptr;
  meeting_control_panel_ = nullptr;
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

// Begins leaving, from whichever of Restart Manager's messages arrives first.
//
// The quit itself belongs to Dart: it is the one that knows there are notes to
// write, a recording to stop and a tray icon to take down, and it ends by
// destroying this window. All this does is start it and refuse to wait
// forever.
void FlutterWindow::LeaveForShutdown() {
  if (leaving_) {
    return;
  }
  leaving_ = true;

  // No engine to ask means nothing to flush and nobody to wait for.
  if (!shutdown_channel_) {
    Destroy();
    return;
  }

  ::SetTimer(GetHandle(), kLeaveTimerId, kLeaveDeadlineMs, nullptr);
  shutdown_channel_->InvokeMethod("shutdown", nullptr);
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // Answered before Flutter and its plugins are offered the message, because
  // one of those plugins is the reason this exists: with "keep running in the
  // background" on, window_manager answers a close with -1 and the app hides
  // to the tray instead of ending. An installer that asks the window to close
  // and gets a hide is left overwriting files this process still holds open,
  // which is the update that fails.
  // Ahead of window_manager too, which answers WM_NCHITTEST for the edges of
  // a window with no title bar and would never say HTMAXBUTTON.
  if (caption_buttons_) {
    if (auto handled = caption_buttons_->Handle(message, wparam, lparam)) {
      return *handled;
    }
  }

  switch (message) {
    case TalkAudio::kReady:
      if (talk_audio_) talk_audio_->Deliver();
      return 0;
    case WM_QUERYENDSESSION:
      // How the installer's Restart Manager asks, and how a logoff or a
      // restart asks too. Yes — a refusal cancels the shutdown, and an
      // installer told no has nothing left to try.
      //
      // Only yes, though. Windows asks every application before it tells any
      // of them to go, and one of the others answering no calls the whole
      // thing off; quitting here would leave the app gone from a shutdown
      // that never happened.
      return TRUE;

    case WM_ENDSESSION:
      // And this is the one that means it. wparam is false for the shutdown
      // that was called off, which is nothing to do.
      if (wparam) {
        LeaveForShutdown();
        return 0;
      }
      break;

    case WM_CLOSE:
      // Restart Manager's last resort for an application still running after
      // WM_ENDSESSION. It is answered here rather than passed on, because
      // passing it on is what went wrong: window_manager turns it into a hide
      // and the process stays. Nothing else to do — the quit is already
      // running, and it ends by destroying this window itself. Cutting it
      // short here would be taking the notes off it mid-write.
      if (leaving_) {
        return 0;
      }
      break;

    case WM_TIMER:
      if (wparam == kLeaveTimerId) {
        ::KillTimer(hwnd, kLeaveTimerId);
        Destroy();
        return 0;
      }
      if (wparam == kShowTimerId) {
        ::KillTimer(hwnd, kShowTimerId);
        if (!::IsWindowVisible(hwnd)) {
          startup_log::Mark("show-timeout", DescribeWindow(hwnd));
          Show();
        }
        return 0;
      }
      break;

    // Whatever showed the window, and wherever it put it: Dart, the first
    // frame, the timeout above, or a second launch handing over to this one.
    // Activation covers a window that is already showing somewhere no one
    // can see, when its taskbar button is clicked.
    case WM_SHOWWINDOW:
      if (wparam) {
        KeepWindowReachable(hwnd, "on show");
        if (!shown_) {
          shown_ = true;
          startup_log::Mark("showing", DescribeWindow(hwnd));
        }
      }
      break;

    case WM_ACTIVATE:
      if (LOWORD(wparam) != WA_INACTIVE) {
        KeepWindowReachable(hwnd, "on activate");
      }
      break;
  }

  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
