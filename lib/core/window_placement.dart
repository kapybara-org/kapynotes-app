import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show Alignment, WidgetsBinding;
import 'package:screen_retriever/screen_retriever.dart';
import 'package:window_manager/window_manager.dart';

import '../data/layout_prefs.dart';
import 'linux_desktop.dart';
import 'platform.dart';

/// The Windows runner's own placement, in physical pixels
/// (windows/runner/window_placement.h).
@visibleForTesting
const windowsPlacementChannel = MethodChannel('kapynotes/window_placement');

/// Places the native window before it is shown.
///
/// A placement the user chose wins exactly while its title area is still on
/// a connected display. A first launch, or a display which has since been
/// unplugged, gets the sticky-note default on the right of the active screen.
///
/// Wayland leaves placement to the compositor: a window there can neither
/// move itself nor read where it is, so only its size is restored.
///
/// Windows places through its runner. window_manager turns a position into
/// pixels with the scale of the monitor the window is on, and
/// screen_retriever describes each monitor with that monitor's own scale, so
/// on a laptop at 150% beside a monitor at 100% both a saved position and the
/// right-edge default came out half as far again, past every screen: a
/// taskbar button and no window, on every launch from the second monitor.
Future<void> placeInitialDesktopWindow(LayoutPrefs prefs) async {
  if (AppPlatform.isWindows && await _placeOnWindows(prefs)) return;
  final wayland = await LinuxDesktop.isWayland();
  final savedBounds = prefs.windowBounds;
  var restored = wayland;

  if (!restored && savedBounds != null && await _canRestore(savedBounds)) {
    try {
      await windowManager.setPosition(savedBounds.topLeft);
      restored = true;
    } catch (error) {
      debugPrint('KapyNotes: could not restore the window position: $error');
    }
  }

  if (!restored) {
    try {
      await windowManager.setAlignment(Alignment.centerRight);
    } catch (error) {
      // The host's own placement is still usable if display discovery is
      // unavailable. Showing the app matters more than enforcing a default.
      debugPrint('KapyNotes: could not place the window on the right: $error');
    }
  }

  try {
    // Save what the OS actually accepted. It may constrain an oversized
    // legacy window to the current work area, and that adjusted answer is the
    // one the next launch should reproduce.
    prefs.rememberWindowBounds(
      await rememberedWindowBounds(prefs, wayland: wayland),
    );
  } catch (error) {
    debugPrint('KapyNotes: could not read the initial window bounds: $error');
  }
}

Future<bool> _placeOnWindows(LayoutPrefs prefs) async {
  final saved = prefs.windowBounds;
  try {
    final placed = await windowsPlacementChannel
        .invokeMapMethod<String, Object?>('place', {
          if (saved != null) ...{'x': saved.left, 'y': saved.top},
          'width': saved?.width ?? prefs.windowSize.width,
          'height': saved?.height ?? prefs.windowSize.height,
        });
    if (placed == null) return false;
    prefs.rememberWindowBounds(
      Rect.fromLTWH(
        (placed['x']! as num).toDouble(),
        (placed['y']! as num).toDouble(),
        (placed['width']! as num).toDouble(),
        (placed['height']! as num).toDouble(),
      ),
    );
    return true;
  } catch (error) {
    debugPrint('KapyNotes: the runner could not place the window: $error');
    return false;
  }
}

/// The bounds worth saving. Wayland reports every window at the origin, so
/// there only the size is news, and the position stays the last one a session
/// that could see it saved.
Future<Rect> rememberedWindowBounds(
  LayoutPrefs prefs, {
  required bool wayland,
}) async {
  final bounds = await windowManager.getBounds();
  if (!wayland) return bounds;
  return (prefs.windowBounds?.topLeft ?? Offset.zero) & bounds.size;
}

Future<bool> _canRestore(Rect savedBounds) async {
  try {
    final displays = await screenRetriever.getAllDisplays();
    return isWindowPlacementReachable(
      savedBounds,
      displays.map(_visibleBounds),
    );
  } catch (error) {
    // Display discovery is a safety check. If it is unavailable, preserving
    // the user's exact saved position is a better fallback than discarding it.
    debugPrint('KapyNotes: could not validate the saved display: $error');
    return true;
  }
}

/// screen_retriever, asked with the main window's pixel ratio.
///
/// The package's own calls take the ratio from `platformDispatcher.views
/// .single`, which throws once the Mac's menu bar panel has opened and the app
/// has a second view: the work area then went unread, and a zoomed window
/// could grow past its screen (KAP-1015). window_manager's alignment asks
/// screen_retriever too, so this stands in for the package everywhere.
class MainWindowScreens extends ScreenRetrieverPlatform {
  static const _channel = MethodChannel(
    'dev.leanflutter.plugins/screen_retriever',
  );
  static const _events = EventChannel(
    'dev.leanflutter.plugins/screen_retriever_event',
  );

  /// Puts this in the package's place, for every caller.
  static void install() =>
      ScreenRetrieverPlatform.instance = MainWindowScreens();

  Map<String, Object?> get _arguments {
    final dispatcher = WidgetsBinding.instance.platformDispatcher;
    final window = dispatcher.implicitView ?? dispatcher.views.first;
    return {'devicePixelRatio': window.devicePixelRatio};
  }

  @override
  Stream<Map<Object?, Object?>> get onScreenEventReceiver =>
      _events.receiveBroadcastStream().cast<Map<Object?, Object?>>();

  @override
  Future<Offset> getCursorScreenPoint() async {
    final Map<Object?, Object?>? point = await _channel.invokeMethod(
      'getCursorScreenPoint',
      _arguments,
    );
    if (point == null) throw Exception('Unable to get cursor screen point.');
    return Offset(
      (point['dx']! as num).toDouble(),
      (point['dy']! as num).toDouble(),
    );
  }

  @override
  Future<Display> getPrimaryDisplay() async {
    final Map<Object?, Object?>? display = await _channel.invokeMethod(
      'getPrimaryDisplay',
      _arguments,
    );
    if (display == null) throw Exception('Unable to get primary display.');
    return Display.fromJson(display.cast<String, dynamic>());
  }

  @override
  Future<List<Display>> getAllDisplays() async {
    final Map<Object?, Object?>? all = await _channel.invokeMethod(
      'getAllDisplays',
      _arguments,
    );
    final displays = [
      for (final display in (all?['displays'] as List?) ?? const [])
        Display.fromJson(Map<String, dynamic>.from(display as Map)),
    ];
    if (displays.isEmpty) throw Exception('Unable to get all displays.');
    return displays;
  }
}

/// The work area of the display holding the middle of [window], or of the
/// first display when none does. Null when the displays cannot be asked.
Future<Rect?> workAreaHolding(Rect window) async {
  try {
    final areas = (await screenRetriever.getAllDisplays()).map(_visibleBounds);
    return areas.where((area) => area.contains(window.center)).firstOrNull ??
        areas.firstOrNull;
  } catch (error) {
    debugPrint('KapyNotes: could not read the displays: $error');
    return null;
  }
}

Rect _visibleBounds(Display display) =>
    (display.visiblePosition ?? Offset.zero) &
    (display.visibleSize ?? display.size);

/// Whether enough of the draggable top edge remains on any work area for the
/// user to recover the window themselves.
@visibleForTesting
bool isWindowPlacementReachable(Rect window, Iterable<Rect> workAreas) {
  if (!window.left.isFinite ||
      !window.top.isFinite ||
      !window.width.isFinite ||
      !window.height.isFinite) {
    return false;
  }

  final chrome = Rect.fromLTWH(
    window.left,
    window.top,
    window.width,
    math.min(window.height, 48),
  );
  final neededWidth = math.min(window.width, 80);
  final neededHeight = math.min(chrome.height, 24);

  return workAreas.any((area) {
    final visibleChrome = chrome.intersect(area);
    return visibleChrome.width >= neededWidth &&
        visibleChrome.height >= neededHeight;
  });
}
