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
  static const double buttonsLeft = 25;
  static const double buttonsMiddle = 32;
  static const double buttonSize = 14;
  static const double buttonPitch = 23;

  /// The row across the window at the usual text size: 14 above and below
  /// a 36 capsule, the page's row and what a pane under it keeps clear of.
  static const double rowHeight = 64;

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

  /// Whether the window's row runs across the whole window, the list
  /// button and New at its start in every state, after a Mac's buttons,
  /// with the rail, the list and the page under it: on every computer, so
  /// no edge of a card ever meets a Mac's buttons, and the row keeps its
  /// groups in the same places on each system (KAP-1008).
  static bool get rowAcross => AppPlatform.isDesktop;

  /// The window's row's middle line, which the buttons sit on:
  /// [buttonsMiddle] down, and lower as the row grows with the text.
  static ValueListenable<bool> get buttonsShown => _buttonsShown;
  static ValueListenable<double> get rowMiddle => _rowMiddle;
  static final _rowMiddle = ValueNotifier<double>(buttonsMiddle);

  /// Puts the buttons on the row's middle line, [middle] down.
  static void placeButtons(double middle) {
    if (!AppPlatform.isMacOS || middle == _rowMiddle.value) return;
    _rowMiddle.value = middle;
    _buttons.invokeMethod<void>('setMiddle', middle).catchError((Object _) {});
  }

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

  /// How far round the buttons nothing of ours comes.
  static const double buttonsClearance = 8;

  /// The room the Mac's buttons keep for themselves while macOS draws them
  /// over the window: the three on the row's middle line, and
  /// [buttonsClearance] all round them. Null elsewhere, in full screen and
  /// while they are hidden, where nothing is drawn over the window.
  static Rect? get buttonsRoom {
    if (!overlaysContent || fullScreen.value || !_buttonsShown.value) {
      return null;
    }
    final middle = _rowMiddle.value;
    return Rect.fromLTRB(
      buttonsLeft,
      middle - buttonSize / 2,
      buttonsEnd,
      middle + buttonSize / 2,
    ).inflate(buttonsClearance);
  }

  /// Where the window's row, whose middle line the buttons sit on, ends.
  static double get rowBottom => 2 * _rowMiddle.value;

  /// Tells when [buttonsRoom] or [rowBottom] may have changed.
  static final Listenable buttonsRoomChanges = Listenable.merge([
    fullScreen,
    _buttonsShown,
    _rowMiddle,
  ]);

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
  static void debugReset() {
    _buttonsShown.value = true;
    _rowMiddle.value = buttonsMiddle;
  }

  /// What the buttons were last told.
  @visibleForTesting
  static bool get debugButtonsShown => _buttonsShown.value;

  /// Whether the app paints the Mac's buttons where macOS would, for picture
  /// tests, which have no window to draw them ([DrawnWindowButtons]).
  static bool debugPaintButtons = false;
}
