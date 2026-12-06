#ifndef RUNNER_STARTUP_LOG_H_
#define RUNNER_STARTUP_LOG_H_

#include <memory>
#include <string>

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>

// A few lines per launch in %APPDATA%\com.kapybara\Kapy Notes\startup.log:
// when each stage of start-up happened, and where the window went. Stage
// names and window geometry only, never note content, paths or links, so a
// person can send the file as it is when the app will not open.
namespace startup_log {

// Starts this launch's lines, moving a log that has grown large aside first.
void Begin();

// One line: the time, the time since Begin, [stage] and [detail].
void Mark(const char* stage, const std::string& detail = "");

// Backs `kapynotes/startup_log`, through which Dart marks its own stages.
// Only short names made of a-z, 0-9 and "-" are written.
std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
RegisterChannel(flutter::BinaryMessenger* messenger);

}  // namespace startup_log

#endif  // RUNNER_STARTUP_LOG_H_
