#include "window_bounds.h"

#include <algorithm>
#include <cmath>

namespace {

constexpr double kMinimumWidth = 400;
constexpr double kMinimumHeight = 520;

LONG Width(const RECT& rect) {
  return rect.right - rect.left;
}

LONG Height(const RECT& rect) {
  return rect.bottom - rect.top;
}

LONG Area(const RECT& a, const RECT& b) {
  RECT overlap;
  if (!::IntersectRect(&overlap, &a, &b)) {
    return 0;
  }
  return Width(overlap) * Height(overlap);
}

bool Usable(double value) {
  return std::isfinite(value) && std::abs(value) < 1e6;
}

LONG Scaled(double logical, double scale) {
  return static_cast<LONG>(std::lround(logical * scale));
}

const MonitorArea* Primary(const std::vector<MonitorArea>& monitors) {
  for (const auto& monitor : monitors) {
    if (monitor.primary) {
      return &monitor;
    }
  }
  return monitors.empty() ? nullptr : &monitors.front();
}

bool ReachableOn(const RECT& window, const MonitorArea& monitor,
                 const RECT& area) {
  const LONG chrome = std::min<LONG>(Height(window), Scaled(48, monitor.scale));
  const RECT title_bar = {window.left, window.top, window.right,
                          window.top + chrome};
  RECT visible;
  if (!::IntersectRect(&visible, &title_bar, &area)) {
    return false;
  }
  return Width(visible) >= std::min<LONG>(Width(window), Scaled(80, monitor.scale)) &&
         Height(visible) >= std::min<LONG>(chrome, Scaled(24, monitor.scale));
}

RECT Sized(const MonitorArea& monitor, double width, double height) {
  const double w = Usable(width) ? std::max(width, kMinimumWidth) : kMinimumWidth;
  const double h = Usable(height) ? std::max(height, kMinimumHeight) : kMinimumHeight;
  return {0, 0, Scaled(w, monitor.scale), Scaled(h, monitor.scale)};
}

}  // namespace

bool IsTitleBarReachable(const RECT& window,
                         const std::vector<MonitorArea>& monitors) {
  if (Width(window) <= 0 || Height(window) <= 0) {
    return false;
  }
  return std::any_of(monitors.begin(), monitors.end(),
                     [&](const MonitorArea& monitor) {
                       return ReachableOn(window, monitor, monitor.bounds);
                     });
}

RECT FitInto(const RECT& window, const RECT& work) {
  const LONG width = std::clamp<LONG>(Width(window), 1, std::max<LONG>(Width(work), 1));
  const LONG height = std::clamp<LONG>(Height(window), 1, std::max<LONG>(Height(work), 1));
  const LONG left = std::clamp<LONG>(window.left, work.left, work.right - width);
  const LONG top = std::clamp<LONG>(window.top, work.top, work.bottom - height);
  return {left, top, left + width, top + height};
}

std::optional<RECT> PlaceWindow(const std::vector<MonitorArea>& monitors,
                                const std::optional<LogicalRect>& saved,
                                double width,
                                double height,
                                POINT cursor) {
  if (monitors.empty()) {
    return std::nullopt;
  }

  if (saved && Usable(saved->x) && Usable(saved->y) &&
      Usable(saved->width) && Usable(saved->height) && saved->width > 0 &&
      saved->height > 0) {
    const MonitorArea* best = nullptr;
    RECT best_rect = {};
    LONG best_area = -1;
    for (const auto& monitor : monitors) {
      const RECT sized = Sized(monitor, saved->width, saved->height);
      const RECT candidate = {Scaled(saved->x, monitor.scale),
                              Scaled(saved->y, monitor.scale),
                              Scaled(saved->x, monitor.scale) + Width(sized),
                              Scaled(saved->y, monitor.scale) + Height(sized)};
      if (!ReachableOn(candidate, monitor, monitor.work)) {
        continue;
      }
      const LONG area = Area(candidate, monitor.work);
      if (area > best_area) {
        best = &monitor;
        best_rect = candidate;
        best_area = area;
      }
    }
    if (best != nullptr) {
      return FitInto(best_rect, best->work);
    }
  }

  const MonitorArea* target = nullptr;
  for (const auto& monitor : monitors) {
    if (::PtInRect(&monitor.bounds, cursor)) {
      target = &monitor;
      break;
    }
  }
  if (target == nullptr) {
    target = Primary(monitors);
  }
  const RECT& work = target->work;
  const RECT sized = FitInto(Sized(*target, width, height), work);
  const LONG left = work.right - Width(sized);
  const LONG top = work.top + (Height(work) - Height(sized)) / 2;
  return RECT{left, top, left + Width(sized), top + Height(sized)};
}

std::optional<RECT> RescueWindow(const RECT& window,
                                 const std::vector<MonitorArea>& monitors) {
  if (monitors.empty() || IsTitleBarReachable(window, monitors)) {
    return std::nullopt;
  }

  const MonitorArea* overlapped = nullptr;
  LONG most = 0;
  for (const auto& monitor : monitors) {
    const LONG area = Area(window, monitor.bounds);
    if (area > most) {
      overlapped = &monitor;
      most = area;
    }
  }
  if (overlapped != nullptr && Width(window) > 0 && Height(window) > 0) {
    return FitInto(window, overlapped->work);
  }

  const MonitorArea& primary = *Primary(monitors);
  const RECT& work = primary.work;
  RECT sized = Sized(primary, 0, 0);
  if (Width(window) > 0 && Height(window) > 0) {
    sized = {0, 0, std::max(Width(window), Width(sized)),
             std::max(Height(window), Height(sized))};
  }
  sized = FitInto(sized, work);
  const LONG left = work.left + (Width(work) - Width(sized)) / 2;
  const LONG top = work.top + (Height(work) - Height(sized)) / 2;
  return RECT{left, top, left + Width(sized), top + Height(sized)};
}
