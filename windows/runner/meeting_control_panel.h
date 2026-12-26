#ifndef RUNNER_MEETING_CONTROL_PANEL_H_
#define RUNNER_MEETING_CONTROL_PANEL_H_

#include <windows.h>

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <flutter_windows.h>

#include <memory>

// The live meeting control: a second Flutter view on the app's own engine, in
// a borderless topmost window at the top centre of the screen or in its top
// right corner. Backs lib/core/meeting_control_panel.dart, as
// macos/Runner/MeetingControlPanel.swift does on a Mac.
//
// Everything in it is Flutter; this places it, shows and hides it, keeps it
// above other windows (full-screen calls too) and says when the pointer comes
// over it or leaves. It never takes the keyboard and never brings Kapy Notes
// forward, so a click on it leaves the call app in front.
class MeetingControlPanel {
 public:
  explicit MeetingControlPanel(flutter::BinaryMessenger* messenger);
  ~MeetingControlPanel();

  MeetingControlPanel(const MeetingControlPanel&) = delete;
  MeetingControlPanel& operator=(const MeetingControlPanel&) = delete;

 private:
  struct Placement {
    double width = 360;
    double height = 40;
    bool corner = false;
  };

  void Handle(const flutter::MethodCall<flutter::EncodableValue>& call,
              std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                  result);
  // Makes the window and its view the first time; false without an engine.
  bool Ensure(const flutter::EncodableValue* arguments);
  void Place(const Placement& placement);
  void Hover(bool over);

  static LRESULT CALLBACK WindowProc(HWND window, UINT message, WPARAM wparam,
                                     LPARAM lparam);
  static LRESULT CALLBACK ViewProc(HWND window, UINT message, WPARAM wparam,
                                   LPARAM lparam, UINT_PTR id, DWORD_PTR self);

  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
  HWND window_ = nullptr;
  HWND view_ = nullptr;
  FlutterDesktopViewControllerRef controller_ = nullptr;
  // The screen the control is on: the call's, when it was shown.
  HMONITOR monitor_ = nullptr;
  Placement placement_;
  bool hovering_ = false;
};

#endif  // RUNNER_MEETING_CONTROL_PANEL_H_
