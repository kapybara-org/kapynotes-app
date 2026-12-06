#ifndef RUNNER_WINDOW_BOUNDS_H_
#define RUNNER_WINDOW_BOUNDS_H_

#include <windows.h>

#include <optional>
#include <vector>

// Window geometry in physical pixels, worked out against every monitor at
// once. Pure, so tool/ci/window_bounds_test.cpp can check it without a screen.
//
// Each monitor has its own scale, and a saved position is in logical pixels
// at the scale of the monitor the window was on. Converting it with any other
// monitor's scale (what window_manager does, with the scale of the window's
// current monitor) can put the window past the last screen.

struct MonitorArea {
  RECT bounds;
  RECT work;
  double scale;
  bool primary;
};

struct LogicalRect {
  double x;
  double y;
  double width;
  double height;
};

// Whether enough of the window's title bar is on some monitor for a person to
// grab it: the same rule as isWindowPlacementReachable in Dart.
bool IsTitleBarReachable(const RECT& window,
                         const std::vector<MonitorArea>& monitors);

// The window moved, and shrunk if it must be, to lie wholly inside [work].
RECT FitInto(const RECT& window, const RECT& work);

// Where the window opens: [saved] on the monitor it was saved on, fitted into
// that monitor's work area, or, with nothing saved or nowhere it can be seen,
// [size] at the middle of the right edge of the monitor under [cursor].
std::optional<RECT> PlaceWindow(const std::vector<MonitorArea>& monitors,
                                const std::optional<LogicalRect>& saved,
                                double width,
                                double height,
                                POINT cursor);

// A window no one could reach, brought back: fitted into the monitor it
// overlaps most, or centred on the primary monitor when it overlaps none.
// Nothing when it is already reachable.
std::optional<RECT> RescueWindow(const RECT& window,
                                 const std::vector<MonitorArea>& monitors);

#endif  // RUNNER_WINDOW_BOUNDS_H_
