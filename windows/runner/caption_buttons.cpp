#include "caption_buttons.h"

#include <commctrl.h>
#include <windowsx.h>
#include <flutter/standard_method_codec.h>
#include <flutter_windows.h>

#pragma comment(lib, "comctl32.lib")

namespace {

constexpr char kChannel[] = "kapynotes/caption";
constexpr UINT_PTR kSubclassId = 0x4b41;

double Read(const flutter::EncodableMap& map, const char* key) {
  auto found = map.find(flutter::EncodableValue(key));
  if (found == map.end()) return 0;
  if (auto value = std::get_if<double>(&found->second)) return *value;
  if (auto value = std::get_if<int32_t>(&found->second)) return *value;
  return 0;
}

}  // namespace

CaptionButtons::CaptionButtons(flutter::BinaryMessenger* messenger,
                               HWND window)
    : window_(window) {
  channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      messenger, kChannel, &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler([this](const auto& call, auto result) {
    if (call.method_name() != "maximizeButton") {
      result->NotImplemented();
      return;
    }
    left_ = top_ = width_ = height_ = 0;
    if (auto map = std::get_if<flutter::EncodableMap>(call.arguments())) {
      left_ = Read(*map, "left");
      top_ = Read(*map, "top");
      width_ = Read(*map, "width");
      height_ = Read(*map, "height");
    }
    result->Success();
  });
}

CaptionButtons::~CaptionButtons() {
  if (view_) RemoveWindowSubclass(view_, ViewProc, kSubclassId);
  channel_->SetMethodCallHandler(nullptr);
}

void CaptionButtons::AttachView(HWND view) {
  view_ = view;
  SetWindowSubclass(view, ViewProc, kSubclassId,
                    reinterpret_cast<DWORD_PTR>(this));
}

bool CaptionButtons::Over(int x, int y) const {
  if (width_ <= 0 || height_ <= 0) return false;
  POINT point{x, y};
  if (!ScreenToClient(window_, &point)) return false;
  const double scale = FlutterDesktopGetDpiForHWND(window_) / 96.0;
  const double px = point.x / scale;
  const double py = point.y / scale;
  return px >= left_ && px < left_ + width_ && py >= top_ &&
         py < top_ + height_;
}

void CaptionButtons::SetHover(bool hover) {
  if (hover_ == hover) return;
  hover_ = hover;
  channel_->InvokeMethod("maximizeHover",
                         std::make_unique<flutter::EncodableValue>(hover));
}

std::optional<LRESULT> CaptionButtons::Handle(UINT message, WPARAM wparam,
                                              LPARAM lparam) {
  switch (message) {
    case WM_NCHITTEST:
      if (Over(GET_X_LPARAM(lparam), GET_Y_LPARAM(lparam))) {
        return HTMAXBUTTON;
      }
      break;
    case WM_NCMOUSEMOVE:
      SetHover(wparam == HTMAXBUTTON);
      if (wparam == HTMAXBUTTON) {
        TRACKMOUSEEVENT track{sizeof(track), TME_LEAVE | TME_NONCLIENT,
                              window_, 0};
        TrackMouseEvent(&track);
        return 0;
      }
      break;
    case WM_NCMOUSELEAVE:
      SetHover(false);
      pressed_ = false;
      break;
    case WM_NCLBUTTONDOWN:
    case WM_NCLBUTTONDBLCLK:
      if (wparam == HTMAXBUTTON) {
        pressed_ = true;
        return 0;
      }
      break;
    case WM_NCLBUTTONUP:
      if (wparam == HTMAXBUTTON) {
        if (pressed_) {
          ShowWindow(window_, IsZoomed(window_) ? SW_RESTORE : SW_MAXIMIZE);
        }
        pressed_ = false;
        return 0;
      }
      break;
  }
  return std::nullopt;
}

LRESULT CALLBACK CaptionButtons::ViewProc(HWND view, UINT message,
                                          WPARAM wparam, LPARAM lparam,
                                          UINT_PTR, DWORD_PTR data) {
  auto* self = reinterpret_cast<CaptionButtons*>(data);
  if (message == WM_NCHITTEST &&
      self->Over(GET_X_LPARAM(lparam), GET_Y_LPARAM(lparam))) {
    return HTTRANSPARENT;
  }
  if (message == WM_MOUSEMOVE) self->SetHover(false);
  return DefSubclassProc(view, message, wparam, lparam);
}
