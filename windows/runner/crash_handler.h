#ifndef RUNNER_CRASH_HANDLER_H_
#define RUNNER_CRASH_HANDLER_H_

#include <memory>

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>

// Writes a native crash as module names and offsets, then lets Windows
// handle it. The file is the same one Dart reads on the next open.
void install_crash_handler();

// The returned channel must be kept alive for as long as the engine is.
std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
RegisterCrashChannel(flutter::BinaryMessenger* messenger);

#endif  // RUNNER_CRASH_HANDLER_H_
