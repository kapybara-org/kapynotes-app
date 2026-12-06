// Checks windows/runner/window_bounds.cpp against the monitor layouts that
// put the window off screen before it existed. Built and run by Desktop CI's
// Windows job:
//
//   cmake -S tool/ci/window_bounds -B build/window_bounds
//   cmake --build build/window_bounds --config Release
//   build/window_bounds/Release/window_bounds_test.exe

#include <cstdio>
#include <cstdlib>

#include "../../../windows/runner/window_bounds.h"

namespace {

int failures = 0;

void Check(bool ok, const char* what) {
  std::printf("%s  %s\n", ok ? "ok  " : "FAIL", what);
  if (!ok) {
    ++failures;
  }
}

bool Inside(const RECT& inner, const RECT& outer) {
  return inner.left >= outer.left && inner.top >= outer.top &&
         inner.right <= outer.right && inner.bottom <= outer.bottom;
}

bool Same(const RECT& a, LONG left, LONG top, LONG width, LONG height) {
  return a.left == left && a.top == top && a.right - a.left == width &&
         a.bottom - a.top == height;
}

// A 150% laptop screen, the primary, with a 100% monitor to its right: the
// layout in which window_manager's arithmetic overshoots.
const MonitorArea kLaptop = {{0, 0, 1920, 1080}, {0, 0, 1920, 1032}, 1.5, true};
const MonitorArea kExternal = {
    {1920, 0, 3840, 1080}, {1920, 0, 3840, 1040}, 1.0, false};
const std::vector<MonitorArea> kMixed = {kLaptop, kExternal};

}  // namespace

int main() {
  const POINT on_laptop = {600, 500};
  const POINT on_external = {2800, 500};

  {
    // Saved while on the 100% monitor; window_manager put it at x = 4500.
    const auto placed = PlaceWindow(kMixed, LogicalRect{3000, 180, 600, 720},
                                    600, 720, on_laptop);
    Check(placed && Same(*placed, 3000, 180, 600, 720),
          "a window saved on the 100% monitor reopens where it was");
  }
  {
    const auto placed = PlaceWindow(kMixed, LogicalRect{400, 100, 600, 720},
                                    600, 720, on_external);
    Check(placed && Same(*placed, 600, 0, 900, 1032),
          "a window saved on the 150% screen reopens there, fitted");
  }
  {
    // The first-launch default with the pointer on the 100% monitor;
    // window_manager put it at x = 4860.
    const auto placed = PlaceWindow(kMixed, std::nullopt, 600, 720, on_external);
    Check(placed && Same(*placed, 3240, 160, 600, 720),
          "the default opens on the right of the monitor under the pointer");
  }
  {
    const auto placed = PlaceWindow(kMixed, std::nullopt, 600, 720, on_laptop);
    Check(placed && Same(*placed, 1020, 0, 900, 1032),
          "the default on the 150% screen is scaled and fits its work area");
  }
  {
    const auto placed = PlaceWindow(
        kMixed, LogicalRect{-32000, -32000, 160, 28}, 600, 720, on_laptop);
    Check(placed && Same(*placed, 1020, 0, 900, 1032),
          "a minimised position is never restored");
  }
  {
    const auto placed = PlaceWindow(kMixed, LogicalRect{5200, 80, 600, 720},
                                    600, 720, on_laptop);
    Check(placed && Inside(*placed, kLaptop.work),
          "a position on a monitor that has gone falls back to the default");
  }
  {
    const auto placed = PlaceWindow(kMixed, LogicalRect{2000, 100, 9000, 9000},
                                    600, 720, on_laptop);
    Check(placed && Same(*placed, 1920, 0, 1920, 1040),
          "a window larger than its monitor is fitted to the work area");
  }
  {
    const auto placed =
        PlaceWindow(kMixed, LogicalRect{2000, 100, 0, -5}, 0, 0, on_laptop);
    Check(placed && Same(*placed, 1320, 126, 600, 780),
          "a zero or negative size never makes an empty window");
  }
  {
    Check(!PlaceWindow({}, std::nullopt, 600, 720, on_laptop),
          "no monitors, no placement");
  }
  {
    Check(!RescueWindow(RECT{3000, 180, 3600, 900}, kMixed),
          "a window on screen is left where it is");
    Check(!RescueWindow(RECT{3700, 180, 4300, 900}, kMixed),
          "a window half off the edge, title bar in reach, is left alone");
  }
  {
    const auto rescued = RescueWindow(RECT{4500, 180, 5100, 900}, kMixed);
    Check(rescued && Same(*rescued, 660, 126, 600, 780),
          "a window past every screen comes back, centred on the primary");
  }
  {
    const auto rescued = RescueWindow(RECT{2200, -700, 2800, 20}, kMixed);
    Check(rescued && Same(*rescued, 2200, 0, 600, 720),
          "a window whose title bar is above the screen is brought down");
  }
  {
    const auto rescued =
        RescueWindow(RECT{-32000, -32000, -31840, -31972}, kMixed);
    Check(rescued && Same(*rescued, 660, 126, 600, 780),
          "a window parked at -32000 is brought back");
    const auto empty = RescueWindow(RECT{100, 100, 100, 100}, kMixed);
    Check(empty && Same(*empty, 660, 126, 600, 780),
          "a zero-size window is given a size");
  }

  std::printf("%d failure(s)\n", failures);
  return failures == 0 ? EXIT_SUCCESS : EXIT_FAILURE;
}
