#ifndef RUNNER_DESKTOP_SESSION_H_
#define RUNNER_DESKTOP_SESSION_H_

#include <flutter_linux/flutter_linux.h>

// Backs the `kapynotes/linux` channel: what the desktop session can do for
// the app, which on Linux depends on the session rather than the OS.
//
//   isWayland    -> bool, whether GTK draws through Wayland
//   hasTrayHost  -> bool, whether a StatusNotifierWatcher with a host is on
//                   the session bus, so that a tray icon will be shown
//   setMinimumSize {width, height}
//                -> null, the least size of the Flutter view. GTK adds the
//                   header bar and the shadow it draws round the window to
//                   that itself, so the contents keep the size asked for
//                   under a client-side header bar and a window manager's
//                   frame alike.
//   newNote      <- sent to Dart when a launch asks for a new note
//                   (`kapynotes --new-note`, a system shortcut on Wayland)
typedef struct _DesktopSession DesktopSession;

DesktopSession* desktop_session_new(FlBinaryMessenger* messenger,
                                    GtkWidget* view);

void desktop_session_request_new_note(DesktopSession* session);

void desktop_session_free(DesktopSession* session);

#endif  // RUNNER_DESKTOP_SESSION_H_
