#ifndef RUNNER_CAPTION_BUTTONS_H_
#define RUNNER_CAPTION_BUTTONS_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <windows.h>

#include <memory>
#include <optional>

// Snap Layouts for the window buttons Kapy Notes draws itself
// (lib/ui/caption_buttons.dart). Windows 11 offers its layouts when the
// pointer rests on a window's maximise button, and it only knows where that
// button is from WM_NCHITTEST answering HTMAXBUTTON. Dart says where its
// maximise button is on the `kapynotes/caption` channel; the Flutter view
// lets that spot through to the window, which answers HTMAXBUTTON for it,
// presses it on a click and tells Dart when the pointer is over it, because
// Flutter no longer sees the pointer there.
class CaptionButtons {
 public:
  CaptionButtons(flutter::BinaryMessenger* messenger, HWND window);
  ~CaptionButtons();

  // Lets the maximise button's spot on [view], the Flutter view, through to
  // the window.
  void AttachView(HWND view);

  // The window's answer to [message] over the maximise button, if it has one.
  std::optional<LRESULT> Handle(UINT message, WPARAM wparam, LPARAM lparam);

 private:
  static LRESULT CALLBACK ViewProc(HWND view, UINT message, WPARAM wparam,
                                   LPARAM lparam, UINT_PTR id,
                                   DWORD_PTR data);

  // Whether the screen point [x], [y] is on the maximise button.
  bool Over(int x, int y) const;
  void SetHover(bool hover);

  HWND window_;
  HWND view_ = nullptr;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;

  // In logical pixels from the window's client area's top left; empty while
  // the button isn't drawn.
  double left_ = 0, top_ = 0, width_ = 0, height_ = 0;
  bool hover_ = false;
  bool pressed_ = false;
};

#endif  // RUNNER_CAPTION_BUTTONS_H_
