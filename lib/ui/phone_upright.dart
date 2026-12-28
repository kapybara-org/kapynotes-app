import 'dart:async';
import 'dart:ui' show FlutterView, Size;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../core/platform.dart';
import 'regular_width.dart';

/// Whether a display of [size], in logical pixels, keeps the app upright: a
/// phone's, and a foldable's while it is closed. A tablet's, and a foldable's
/// opened, turn.
bool uprightDisplay(Size size) => size.shortestSide < kRegularWidth;

/// Keeps the app upright on an Android phone when it is turned, decided
/// while the app runs from the smallest side of the display it is on, so a
/// foldable follows at once as it is opened or closed. An iPhone's is fixed
/// in Info.plist. Split screen and floating windows can still be wide and
/// low, so the layout keeps deciding by the window's size (KAP-607).
class PhoneUpright with WidgetsBindingObserver {
  PhoneUpright();

  static final instance = PhoneUpright();

  bool? _upright;
  Completer<void>? _turning;

  /// Starts following the display. Completes once the app may draw: when a
  /// phone opened on its side has turned upright, or after a second, so its
  /// first frame is never laid out sideways.
  Future<void> start() async {
    if (!AppPlatform.isAndroid) return;
    WidgetsBinding.instance.addObserver(this);
    await _follow();
    if (_upright == true && _sideways(_view)) {
      final turning = _turning = Completer<void>();
      await turning.future.timeout(
        const Duration(seconds: 1),
        onTimeout: () {},
      );
      _turning = null;
    }
  }

  @override
  void didChangeMetrics() {
    unawaited(_follow());
    final turning = _turning;
    if (turning != null && !turning.isCompleted && !_sideways(_view)) {
      turning.complete();
    }
  }

  FlutterView? get _view =>
      WidgetsBinding.instance.platformDispatcher.implicitView;

  Future<void> _follow() async {
    final display = _view?.display;
    if (display == null || display.devicePixelRatio <= 0) return;
    final upright = uprightDisplay(display.size / display.devicePixelRatio);
    if (upright == _upright) return;
    _upright = upright;
    await SystemChrome.setPreferredOrientations(
      upright ? const [DeviceOrientation.portraitUp] : const [],
    );
  }

  /// Whether [view] fills its display on its side: as wide as the display is
  /// long, which a pane of split screen or a floating window never is.
  static bool _sideways(FlutterView? view) {
    if (view == null) return false;
    final size = view.physicalSize;
    return size.width > size.height &&
        size.width >= view.display.size.longestSide * 0.9;
  }
}
