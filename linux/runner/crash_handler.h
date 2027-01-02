#ifndef RUNNER_CRASH_HANDLER_H_
#define RUNNER_CRASH_HANDLER_H_

#include <flutter_linux/flutter_linux.h>

// Writes a native crash as module names and offsets, then lets the system
// handle the signal. The file is the same one Dart reads on the next open.
void install_crash_handler();

typedef struct _CrashChannel CrashChannel;

CrashChannel* crash_channel_new(FlBinaryMessenger* messenger);
void crash_channel_free(CrashChannel* channel);

#endif  // RUNNER_CRASH_HANDLER_H_
