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

  /// Where MainFlutterWindow.swift's WindowButtons puts close, minimise and
  /// zoom: the first [buttonsLeft] in from the window's left, all three on
  /// the window's row's middle line, [buttonsMiddle] down, at macOS 26's
  /// size and pitch.
  static const double buttonsLeft = 26;
  static const double buttonsMiddle = 32;
  static const double buttonSize = 14;
  static const double buttonPitch = 23;

  /// From the window's left edge to the zoom button's right.
  static const double buttonsEnd = buttonsLeft + 2 * buttonPitch + buttonSize;

  /// Width from the window's left edge to the first thing of ours after the
  /// buttons: past the zoom button by as much room as the buttons keep
  /// above them.
  static const double trafficLightsWidth =
      buttonsEnd + buttonsMiddle - buttonSize / 2;

  /// Height of the same region, measured to the bottom of the buttons.
  static const double trafficLightsHeight = buttonsMiddle + buttonSize / 2;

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
    if (!AppPlatform.isMacOS || shown == _buttonsShown.value) return;
    _buttonsShown.value = shown;
    _buttons.invokeMethod<void>('setShown', shown).catchError((Object _) {});
  }

  static final _buttonsShown = ValueNotifier(true);
  static const _buttons = MethodChannel('kapynotes/window_buttons');

  /// Forgets what the buttons were last told, as a new window starts.
  @visibleForTesting
  static void debugReset() => _buttonsShown.value = true;

  /// What the buttons were last told.
  @visibleForTesting
  static bool get debugButtonsShown => _buttonsShown.value;

  /// What the buttons were last told, for a picture test that paints them.
  @visibleForTesting
  static ValueListenable<bool> get debugButtonsShownListenable =>
      _buttonsShown;

  /// Whether the app paints the Mac's buttons where macOS would, for picture
  /// tests, which have no window to draw them.
  @visibleForTesting
  static bool debugPaintButtons = false;
}
