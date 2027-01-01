import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show FlutterView, PlatformDispatcher, Size;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../meetings/meeting_control.dart';
import '../meetings/meeting_recorder.dart';
import '../meetings/meeting_prefs.dart';
import 'platform.dart';

/// The screen the control shows on: its notch, where it has one.
class ControlScreen {
  const ControlScreen({this.notchWidth, this.notchHeight, this.menuBar = 24});

  /// Null on a screen without a notch.
  final double? notchWidth;
  final double? notchHeight;
  final double menuBar;

  bool get hasNotch => notchWidth != null && notchHeight != null;

  static ControlScreen from(Object? info) {
    if (info is! Map) return const ControlScreen();
    double? number(String key) => switch (info[key]) {
      final num value when value > 0 => value.toDouble(),
      _ => null,
    };
    return ControlScreen(
      notchWidth: number('notchWidth'),
      notchHeight: number('notchHeight'),
      menuBar: number('menuBar') ?? 24,
    );
  }
}

/// The live control's native half: on a Mac a panel above the menu bar
/// (macos/Runner/MeetingControlPanel.swift), on Windows a topmost window that
/// never takes the keyboard (windows/runner/meeting_control_panel.cpp), each
/// holding a view on this engine, which
/// MeetingControlView draws into. It is on screen exactly while
/// [MeetingControl.face] shows something, the size of what it shows, at the
/// place the person chose; on Windows and Linux it steps aside for a
/// recording under way, and for the notice that a silent or deleted
/// recording just ended, while Kapy Notes is in front ([_stepsAside]).
class MeetingControlPanel extends ChangeNotifier with WidgetsBindingObserver {
  MeetingControlPanel({
    required this.control,
    required this.prefs,
    MethodChannel channel = const MethodChannel('kapynotes/meeting_control'),
  }) : _channel = channel {
    _channel.setMethodCallHandler(_onNativeCall);
    WidgetsBinding.instance.addObserver(this);
    if (AppPlatform.isWindows) {
      _front =
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    }
    control.addListener(_follow);
    control.pageCovered.addListener(_follow);
    prefs.addListener(_follow);
    _follow();
  }

  final MeetingControl control;
  final MeetingPrefs prefs;
  final MethodChannel _channel;

  /// How long a first showing may take to reach the screen before it is
  /// given up; the next change of face tries again.
  static const Duration showTimeout = Duration(seconds: 6);

  int? _viewId;
  bool _shown = false;
  bool _showing = false;
  Size? _size;
  MeetingPlace? _place;
  ControlScreen _screen = const ControlScreen();
  Completer<void>? _arrival;
  bool? _supported;

  /// Kapy Notes' own window is the one in front. Windows says so through
  /// the app's lifecycle; Linux, where a window manager may call a window
  /// in front that isn't, through the control's channel.
  bool _front = false;

  /// While Kapy Notes is in front, a recording under way is the window's
  /// own, at the top of the page with its time and Stop, and a recording
  /// that just ended silent or deleted is the same page's notice, below
  /// the tabs. Either overlay would only cover the window's title and
  /// tabs, and on Linux it takes Ctrl+K and Alt+6 until the note is
  /// clicked. It comes back as soon as another app is in front, or
  /// Settings or Kapy AI made large covers the page
  /// ([MeetingControl.pageCovered]). A Mac's control sits in the menu bar,
  /// clear of every window, and never steps aside.
  bool get _stepsAside {
    if (!_front || control.pageCovered.value || AppPlatform.isMacOS) {
      return false;
    }
    return switch (control.face) {
      ControlStarted() || ControlLive() => control.recorder.value is InProgress,
      ControlDeleted() => true,
      _ => false,
    };
  }

  /// Whether the control should be on screen.
  bool get _wanted => control.face is! ControlHidden && !_stepsAside;

  ControlScreen get screen => _screen;

  /// Where the control is now: at the top edge, or in the corner.
  MeetingPlace get place => prefs.place;

  /// Whether the control sits around a notch.
  bool get aroundNotch => place == MeetingPlace.topEdge && _screen.hasNotch;

  FlutterView? get view {
    final id = _viewId;
    if (id == null) return null;
    for (final view in WidgetsBinding.instance.platformDispatcher.views) {
      if (view.viewId == id) return view;
    }
    return null;
  }

  bool get isShown => _shown;

  /// The size the face is going to, and how long it flows there, if it
  /// does: the panel takes it. While a face flows into the next, the window
  /// takes once the size that holds both, the face's shape flows inside it,
  /// and the window takes the new face's size when the flow is over. A
  /// window resized at every step of the flow can't keep up on a Mac: it
  /// showed the old size empty, then the new face at once. Nothing, while
  /// the control is hidden, isn't a size: the window keeps the last face's
  /// until the next face measures.
  void fit(Size size, {Duration? flowing}) {
    if (size.isEmpty) return;
    _face = size;
    _settle?.cancel();
    final now = _size;
    if (flowing == null || now == null || !_shown) return _resize(size);
    final holds = Size(
      math.max(now.width, size.width),
      math.max(now.height, size.height),
    );
    if (holds != size) _settle = Timer(flowing, () => _resize(size));
    _resize(holds);
  }

  /// What the face is going to, while the window may still hold more.
  Size? _face;
  Timer? _settle;

  void _resize(Size size) {
    if (_size == size) return;
    _size = size;
    if (_shown || _showing) unawaited(_placeNow());
  }

  void _follow() {
    final visible = _wanted;
    if (visible && !_shown && !_showing) {
      unawaited(_show());
    } else if (!visible && (_shown || _showing)) {
      unawaited(_hide());
    } else if (visible && _shown && _place != prefs.place) {
      _place = prefs.place;
      notifyListeners();
      unawaited(_placeNow());
    }
  }

  /// Whether this computer's engine can hold the control. Without it nothing
  /// may ask or record, since nothing would show it.
  static Future<bool> supported({
    MethodChannel channel = const MethodChannel('kapynotes/meeting_control'),
  }) async {
    try {
      return await channel.invokeMethod<bool>('isSupported') ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  Future<void> _show() async {
    _supported ??= await _ask<bool>('isSupported') ?? false;
    if (!_supported!) return _unseen();
    _showing = true;
    _place = prefs.place;
    final screen = await _ask<Object>('screen');
    _screen = ControlScreen.from(screen);
    if (screen case {'front': final bool front}) _front = front;
    notifyListeners();
    if (!_wanted) {
      _showing = false;
      return;
    }
    final id = await _ask<int>('show', _placement());
    if (id == null) {
      _showing = false;
      return _unseen();
    }
    _viewId = id;
    final drawn = await _drawn().timeout(showTimeout, onTimeout: () => false);
    _showing = false;
    if (!drawn || !_wanted) {
      await _ask<void>('hide');
      if (!drawn) await _unseen();
      return;
    }
    _shown = true;
    await _placeNow();
    await WidgetsBinding.instance.endOfFrame;
    await _ask<void>('reveal');
  }

  Future<bool> _drawn() async {
    if (view == null) {
      _arrival = Completer<void>();
      await _arrival!.future;
    }
    notifyListeners();
    await WidgetsBinding.instance.endOfFrame;
    return true;
  }

  Future<void> _unseen() async {
    if (_disposed) return;
    notifyListeners();
    await control.unseen();
  }

  Future<void> _hide() async {
    _settle?.cancel();
    if (_face case final face?) _size = face;
    _shown = false;
    _showing = false;
    notifyListeners();
    await _ask<void>('hide');
  }

  Map<String, Object> _placement() {
    final size = _size ?? const Size(360, 40);
    return {
      'width': size.width,
      'height': size.height,
      'place': prefs.place.name,
      // Windows makes the control's view on this engine, and can find the
      // engine only by this.
      'engine': ?PlatformDispatcher.instance.engineId,
    };
  }

  Future<void> _placeNow() => _ask<void>('place', _placement());

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!AppPlatform.isWindows) return;
    _front = state == AppLifecycleState.resumed;
    _follow();
  }

  @override
  void didChangeMetrics() {
    if (view != null && !(_arrival?.isCompleted ?? true)) _arrival!.complete();
  }

  Future<Object?> _onNativeCall(MethodCall call) async {
    switch (call.method) {
      case 'hover':
        control.hover(call.arguments == true);
      case 'front':
        _front = call.arguments == true;
        _follow();
    }
    return null;
  }

  Future<T?> _ask<T>(String method, [Object? arguments]) async {
    try {
      return await _channel.invokeMethod<T>(method, arguments);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  /// Gone with the app, while a showing may still be answering.
  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    _settle?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _channel.setMethodCallHandler(null);
    control.removeListener(_follow);
    control.pageCovered.removeListener(_follow);
    prefs.removeListener(_follow);
    super.dispose();
  }
}
