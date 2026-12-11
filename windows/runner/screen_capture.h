#ifndef RUNNER_SCREEN_CAPTURE_H_
#define RUNNER_SCREEN_CAPTURE_H_

#include <windows.h>

#include <memory>

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>

// Backs the `kapynotes/screen_capture` channel: while a link code shows,
// the window is left out of screenshots, recordings and screen sharing with
// SetWindowDisplayAffinity(WDA_EXCLUDEFROMCAPTURE). Windows older than
// 10 2004 refuse it, and the code shows as before. See
// lib/core/screen_capture.dart.
//
// The returned channel must be kept alive for as long as the engine is.
std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
RegisterScreenCaptureChannel(flutter::BinaryMessenger* messenger, HWND window);

#endif  // RUNNER_SCREEN_CAPTURE_H_
