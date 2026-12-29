#ifndef RUNNER_SYSTEM_SHARE_H_
#define RUNNER_SYSTEM_SHARE_H_

#include <windows.h>

#include <memory>

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>

// Backs the `kapynotes/system_share` channel: "Other apps…", Windows' own
// Share window for |window|, for a note's text or a file. See
// lib/core/system_share.dart.
//
// The returned channel must be kept alive for as long as the engine is.
std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
RegisterSystemShareChannel(flutter::BinaryMessenger* messenger, HWND window);

#endif  // RUNNER_SYSTEM_SHARE_H_
