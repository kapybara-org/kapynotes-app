#include "screen_capture.h"

#include <flutter/standard_method_codec.h>

namespace {

constexpr char kChannelName[] = "kapynotes/screen_capture";

}  // namespace

std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
RegisterScreenCaptureChannel(flutter::BinaryMessenger* messenger, HWND window) {
  auto channel =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          messenger, kChannelName,
          &flutter::StandardMethodCodec::GetInstance());
  channel->SetMethodCallHandler(
      [window](const flutter::MethodCall<flutter::EncodableValue>& call,
               std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                   result) {
        if (call.method_name() != "protect") {
          result->NotImplemented();
          return;
        }
        const auto* on = std::get_if<bool>(call.arguments());
        const HWND top = ::GetAncestor(window, GA_ROOT);
        ::SetWindowDisplayAffinity(
            top ? top : window,
            on && *on ? WDA_EXCLUDEFROMCAPTURE : WDA_NONE);
        result->Success(flutter::EncodableValue(false));
      });
  return channel;
}
