import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'platform.dart';

/// Space the operating system paints its own controls into, on top of the
/// app's content.
///
/// The macOS window uses a hidden title bar so the toolbar can act as window
/// chrome. That is what a native notes app looks like, but it also means the
/// traffic lights are drawn over whatever is in the window's top-left corner
/// — nothing reserves that space for us.
class WindowChrome {
  const WindowChrome._();

  /// Width from the window's left edge to the right of the zoom button, plus
  /// breathing room. MainFlutterWindow.swift's WindowButtons puts close,
  /// minimise and zoom inside the sidebar's pane, the first 26 in, and three
  /// at macOS's pitch end by x=82.
  static const double trafficLightsWidth = 90;

  /// Height of the same region, measured to the bottom of the buttons, which
  /// sit on the toolbar row's middle line, 32 down.
  static const double trafficLightsHeight = 40;

  /// True where the OS draws window controls over the app's own content.
  static bool get overlaysContent => AppPlatform.isMacOS;

  /// Whether the window fills its screen, where macOS keeps the window's
  /// buttons in the menu bar that slides down and draws nothing over the
  /// app. The desktop integration follows the window's own.
  static final ValueNotifier<bool> fullScreen = ValueNotifier(false);

  /// Whether the app draws the window's own buttons, at its top right: on
  /// Windows, whose title bar is hidden so the toolbar row is the window's
  /// one row. Linux keeps its system title bar above the row, as window
  /// managers and Wayland compositors without client-side decorations would
  /// leave a client's own buttons misplaced or doubled.
  static bool get drawsCaption => AppPlatform.isWindows;

  /// The room the window's buttons take at the top right where the app
  /// draws them: three 46 wide, 32 tall, as Windows 11 draws its own.
  static double get captionWidth => drawsCaption ? 3 * captionButtonWidth : 0;
  static double get captionHeight => drawsCaption ? 32 : 0;
  static const double captionButtonWidth = 46;

  /// Shows or hides the Mac's close, minimise and zoom buttons, which go
  /// with the row over the note while only the note shows (MainFlutterWindow
  /// .swift's WindowButtons). Elsewhere, and in full screen, nothing changes.
  static void showButtons(bool shown) {
    if (!AppPlatform.isMacOS || shown == _buttonsShown) return;
    _buttonsShown = shown;
    _buttons.invokeMethod<void>('setShown', shown).catchError((Object _) {});
  }

  static bool _buttonsShown = true;
  static const _buttons = MethodChannel('kapynotes/window_buttons');

  /// Forgets what the buttons were last told, as a new window starts.
  @visibleForTesting
  static void debugReset() => _buttonsShown = true;

  /// What the buttons were last told.
  @visibleForTesting
  static bool get debugButtonsShown => _buttonsShown;
}
