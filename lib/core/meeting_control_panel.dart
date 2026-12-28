import 'dart:async';
import 'dart:ui' show FlutterView, Size;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../meetings/meeting_control.dart';
import '../meetings/meeting_prefs.dart';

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

/// The live control's native half (macos/Runner/MeetingControlPanel.swift):
/// a panel above the menu bar holding a view on this engine, which
/// MeetingControlView draws into. It is on screen exactly while
/// [MeetingControl.face] shows something, the size of what it shows, at the
/// place the person chose.
class MeetingControlPanel extends ChangeNotifier with WidgetsBindingObserver {
  MeetingControlPanel({
    required this.control,
    required this.prefs,
    this.glassAllowed,
    this.glassChanges,
    MethodChannel channel = const MethodChannel('kapynotes/meeting_control'),
  }) : _channel = channel {
    _channel.setMethodCallHandler(_onNativeCall);
    WidgetsBinding.instance.addObserver(this);
    control.addListener(_follow);
    prefs.addListener(_follow);
    glassChanges?.addListener(_glassChanged);
    _follow();
  }

  final MeetingControl control;
  final MeetingPrefs prefs;

  /// Whether the control may be glass: macOS 26 and later, with neither
  /// Reduce Transparency nor more contrast. Around the notch it never is.
  final bool Function()? glassAllowed;

  /// Whatever changes [glassAllowed].
  final Listenable? glassChanges;
  final MethodChannel _channel;

  bool _glass = false;

  /// Whether the native side put glass behind the control, as asked: only
  /// then is the control drawn clear, never on the hope of it.
  bool get glass => _glass;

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

  /// The size the control's content measured: the panel takes it. Nothing,
  /// while the control is hidden, isn't a size: the window keeps the last
  /// face's until the next face measures.
  void fit(Size size) {
    if (size.isEmpty || _size == size) return;
    _size = size;
    if (_shown || _showing) unawaited(_placeNow());
  }

  void _follow() {
    final visible = control.face is! ControlHidden;
    if (visible && !_shown && !_showing) {
      unawaited(_show());
    } else if (!visible && (_shown || _showing)) {
      unawaited(_hide());
    } else if (visible && _shown && _place != prefs.place) {
      _place = prefs.place;
      notifyListeners();
      unawaited(_placeNow());
    } else if (visible && _shown && _small != _isSmall) {
      // From the pill's corners to the card's, or back.
      _small = _isSmall;
      unawaited(_placeNow());
    }
  }

  /// Whether this Mac's engine can hold the control. Without it nothing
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
    _screen = ControlScreen.from(await _ask<Object>('screen'));
    notifyListeners();
    final id = await _ask<int>('show', _placement());
    if (id == null) {
      _showing = false;
      return _unseen();
    }
    _viewId = id;
    final drawn = await _drawn().timeout(showTimeout, onTimeout: () => false);
    _showing = false;
    if (!drawn || control.face is ControlHidden) {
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
    _shown = false;
    _showing = false;
    notifyListeners();
    await _ask<void>('hide');
  }

  bool? _small;

  bool get _isSmall => switch (control.face) {
    ControlLive(:final open, :final menu) => !open && !menu,
    ControlWriting(:final open) => !open,
    _ => false,
  };

  Map<String, Object> _placement() {
    final size = _size ?? const Size(360, 40);
    final small = _small = _isSmall;
    return {
      'width': size.width,
      'height': size.height,
      'place': prefs.place.name,
      'glass': !aroundNotch && (glassAllowed?.call() ?? false),
      'radius': small ? 15.0 : 24.0,
    };
  }

  Future<void> _placeNow() async {
    var placement = _placement();
    if (_glass && placement['glass'] != true) {
      // Black first, then the glass away, so no frame shows the words on
      // a clear panel; then where the control is now, not before the wait.
      _glass = false;
      notifyListeners();
      await WidgetsBinding.instance.endOfFrame;
      placement = _placement();
    }
    final glass = await _ask<bool>('place', placement) ?? false;
    if (glass == _glass || _disposed) return;
    _glass = glass;
    notifyListeners();
  }

  void _glassChanged() {
    if (_shown || _showing) unawaited(_placeNow());
  }

  @override
  void didChangeMetrics() {
    if (view != null && !(_arrival?.isCompleted ?? true)) _arrival!.complete();
  }

  Future<Object?> _onNativeCall(MethodCall call) async {
    if (call.method == 'hover') control.hover(call.arguments == true);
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
    WidgetsBinding.instance.removeObserver(this);
    _channel.setMethodCallHandler(null);
    glassChanges?.removeListener(_glassChanged);
    control.removeListener(_follow);
    prefs.removeListener(_follow);
    super.dispose();
  }
}
