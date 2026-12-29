import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'platform.dart';

/// The blur behind the window, which the runners own and this switches.
///
/// Transparency mode is two halves. Flutter thins its surfaces to tints; the
/// window puts the desktop, blurred, behind them. This is the second half:
/// macOS swaps the visual effect material under the Flutter view for a thin
/// one, and Windows asks the DWM for acrylic. Neither is a package, because
/// the macOS view is created by the runner itself and the Windows attribute
/// is a single call.
///
/// The answer matters. A Windows 10 build without the composition attribute,
/// or a runner from before this channel existed, cannot blur anything, and
/// tints painted over nothing show the black behind the window. The caller
/// keeps its opaque paint until this says the glass is really there.
class WindowMaterial {
  const WindowMaterial._();

  static const MethodChannel _channel = MethodChannel(
    'kapynotes/window_material',
  );

  /// Asks the window to put a blurred desktop behind the Flutter view, or to
  /// take it away. Returns whether the glass is on afterwards.
  ///
  /// [amount] is the settings slider, 0 to 1. The window needs it because the
  /// material has a body of its own: thinning only the tints Flutter paints
  /// leaves that body in place, and the window stops getting any clearer
  /// however far the slider goes.
  static Future<bool> setGlass(bool enabled, {double amount = 0.5}) async {
    try {
      final on = await _channel.invokeMethod<bool>('setGlass', {
        'enabled': enabled,
        'amount': amount.clamp(0.0, 1.0),
      });
      return on ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  /// What the title bar was last given, so a rebuild that changes nothing
  /// sends nothing.
  static ({Brightness brightness, bool followsSystem})? _titleBar;

  /// Gives the window's own frame the theme's [brightness] on the desktop:
  /// Windows' caption, the GTK header bar the Linux runner uses under GNOME,
  /// and the material under the Mac window, which the Mac runner also keeps
  /// for the next launch because that window shows before Dart runs. Left
  /// alone, each takes the desktop's own light or dark, which is wrong
  /// whenever Kapy Notes is set to Light or Dark against it. A phone has no
  /// window of its own.
  ///
  /// [followsSystem] says the brightness is Auto's, the system's own, which
  /// the Mac runner then leaves to the system instead of keeping it: a Mac
  /// that has turned light since must open light.
  static Future<void> setTitleBar(
    Brightness brightness, {
    bool followsSystem = false,
  }) async {
    final drawn =
        AppPlatform.isWindows || AppPlatform.isLinux || AppPlatform.isMacOS;
    final asked = (brightness: brightness, followsSystem: followsSystem);
    if (!drawn || asked == _titleBar) return;
    _titleBar = asked;
    try {
      await _channel.invokeMethod<void>('setTitleBar', {
        'dark': brightness == Brightness.dark,
        'system': followsSystem,
      });
    } on PlatformException {
      _titleBar = null;
    } on MissingPluginException {
      _titleBar = null;
    }
  }

  /// The paper the window was last given.
  static Color? _paper;

  /// Gives the window [color], the page the first frame is about to draw, to
  /// paint until that frame, on Linux and Windows, where Dart runs before the
  /// window shows. Left alone, Linux paints a light paper and Windows white,
  /// which a dark look shows as a flash at every start. A Mac window shows
  /// before Dart runs.
  static Future<void> setPaper(Color color) async {
    final drawn = AppPlatform.isLinux || AppPlatform.isWindows;
    if (!drawn || color == _paper) return;
    _paper = color;
    try {
      await _channel.invokeMethod<void>('setPaper', {
        'color': color.toARGB32(),
      });
    } on PlatformException {
      _paper = null;
    } on MissingPluginException {
      _paper = null;
    }
  }

  @visibleForTesting
  static void debugReset() {
    _titleBar = null;
    _paper = null;
  }
}

/// What a window in [mode] shows while the system is [platform].
Brightness titleBarBrightness(ThemeMode mode, Brightness platform) =>
    switch (mode) {
      ThemeMode.light => Brightness.light,
      ThemeMode.dark => Brightness.dark,
      ThemeMode.system => platform,
    };

/// Keeps the title bar on the brightness of the theme below a
/// MaterialApp: Light, Dark, and Auto as the system turns, At night included.
class TitleBarBrightness extends StatefulWidget {
  const TitleBarBrightness({super.key, required this.child});

  final Widget child;

  @override
  State<TitleBarBrightness> createState() => _TitleBarBrightnessState();
}

class _TitleBarBrightnessState extends State<TitleBarBrightness> {
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _send();
  }

  @override
  void didUpdateWidget(TitleBarBrightness oldWidget) {
    super.didUpdateWidget(oldWidget);
    _send();
  }

  /// Auto against a dark system wears the same dark as Dark, so whether it
  /// follows the system is read from the MaterialApp above, whose rebuild
  /// for a new mode rebuilds this too.
  void _send() {
    final app = context.findAncestorWidgetOfExactType<MaterialApp>();
    unawaited(
      WindowMaterial.setTitleBar(
        Theme.of(context).brightness,
        followsSystem: app?.themeMode == ThemeMode.system,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
