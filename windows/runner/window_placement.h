#ifndef RUNNER_WINDOW_PLACEMENT_H_
#define RUNNER_WINDOW_PLACEMENT_H_

#include <windows.h>

#include <memory>
#include <string>

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>

// Backs `kapynotes/window_placement`: places the main window before it is
// shown, in physical pixels, from the bounds Dart saved. See
// lib/core/window_placement.dart and window_bounds.h for why window_manager
// cannot be trusted with this on a desktop whose monitors scale differently.
//
// The returned channel must be kept alive for as long as the engine is.
std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
RegisterWindowPlacementChannel(flutter::BinaryMessenger* messenger, HWND window);

// Moves [window] onto a monitor when no one could reach its title bar, and
// logs it. Leaves a minimised or maximised window alone.
void KeepWindowReachable(HWND window, const char* reason);

// The window's bounds and its monitor's, for the start-up log.
std::string DescribeWindow(HWND window);

#endif  // RUNNER_WINDOW_PLACEMENT_H_
