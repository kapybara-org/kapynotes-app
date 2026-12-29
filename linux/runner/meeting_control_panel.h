#ifndef RUNNER_MEETING_CONTROL_PANEL_H_
#define RUNNER_MEETING_CONTROL_PANEL_H_

#include <flutter_linux/flutter_linux.h>
#include <gtk/gtk.h>

// Backs the `kapynotes/meeting_control` channel on Linux, the same calls as
// macos/Runner/MeetingControlPanel.swift and
// windows/runner/meeting_control_panel.cpp make:
//
//   isSupported                     -> whether this desktop lets the control
//                                      be placed: X11, or a Wayland one with
//                                      layer shell (KDE, Sway, Hyprland), not
//                                      GNOME on Wayland
//   screen                          -> {} (no notch on Linux)
//   show {width, height, place}     -> the view id, the window up but
//                                      unseen until reveal
//   place {width, height, place}    -> null
//   reveal                          -> null
//   hide                            -> null
//   activationToken token           -> null: the next window brought forward
//                                      comes with the token (Wayland), as a
//                                      notification's Open hands it over
//
// and calls `hover` (bool) as the pointer comes over the control and leaves.
//
// The window holds a second view on the app's engine. On X11 it's a popup,
// which the window manager neither moves nor gives the keyboard, kept above
// other windows; on Wayland it's a layer shell surface on the overlay layer,
// anchored to the top edge or the top right corner, which takes no keyboard.
// Layer shell comes from libgtk-layer-shell.so.0 when the system has it,
// loaded only then, so the app doesn't depend on it.
typedef struct _MeetingControlPanel MeetingControlPanel;

// [window] is the app's own window. While it is closed to the tray or
// minimized, the control is the only thing of the app on screen.
MeetingControlPanel* meeting_control_panel_new(FlBinaryMessenger* messenger,
                                               FlEngine* engine,
                                               GtkWindow* window);

#endif  // RUNNER_MEETING_CONTROL_PANEL_H_
