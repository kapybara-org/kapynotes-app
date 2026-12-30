import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:tray_manager/tray_manager.dart';

import '../calendar/next_meetings.dart';
import 'platform.dart';

/// The meetings the icon shows: what stands beside it, and on Windows and
/// Linux the rows at the top of its menu, with Join for the meeting that is
/// on or about to start, if it has a call.
typedef TrayMeetings = ({
  MeetingCountdown? countdown,
  List<String> rows,
  String? join,
});

/// The meeting recording as the icon's menu offers it: nothing while
/// meeting notes are off, Record meeting while nothing records, and for the
/// recording under way Off the record (or Resume recording) and Stop
/// recording.
enum TrayRecording { none, idle, recording, offTheRecord }

/// The notification-area icon on Windows, the menu bar item on macOS, and
/// on Linux the indicator a panel draws.
///
/// It exists only while the app is set to keep running past its window, and
/// that is not a coincidence: a hidden window with nothing in the tray is an
/// app with no way back and no way out. The two are switched together, and
/// [DesktopIntegration] is the only thing that switches them.
class AppTray with TrayListener {
  AppTray({
    required this.onOpen,
    required this.onNewNote,
    required this.onNewTask,
    required this.onSettings,
    required this.onQuit,
    required this.onClick,
    this.onMeeting,
    this.onJoin,
    this.onChooseMeetings,
    this.onTimeChanged,
    this.onRecord,
    this.onOffTheRecord,
    this.onStopRecording,
  });

  /// Bring the window forward. Also what a Windows tray click means.
  final VoidCallback onOpen;
  final VoidCallback onNewNote;
  final VoidCallback onNewTask;
  final VoidCallback onSettings;
  final VoidCallback onQuit;

  /// A plain click on the macOS menu bar item: opens or closes the menu bar
  /// panel and answers true, or answers false for the menu to open instead.
  final Future<bool> Function() onClick;

  /// A meeting's row in the menu, by its place in [TrayMeetings.rows].
  final ValueChanged<int>? onMeeting;

  /// The menu's Join.
  final VoidCallback? onJoin;

  /// The menu's way to what the icon shows, in Settings › Calendars: on a
  /// Mac always, elsewhere under the meetings it lists.
  final VoidCallback? onChooseMeetings;

  /// The Mac woke, or its clock or time zone changed.
  final VoidCallback? onTimeChanged;

  /// The menu's Record meeting, Off the record or Resume recording, and Stop
  /// recording.
  final VoidCallback? onRecord;
  final VoidCallback? onOffTheRecord;
  final VoidCallback? onStopRecording;

  static const String _openKey = 'open';
  static const String _newNoteKey = 'new-note';
  static const String _newTaskKey = 'new-task';
  static const String _settingsKey = 'settings';
  static const String _quitKey = 'quit';
  static const String _meetingKey = 'meeting-';
  static const String _joinKey = 'join';
  static const String _chooseKey = 'choose-meetings';
  static const String _recordKey = 'record-meeting';
  static const String _offTheRecordKey = 'off-the-record';
  static const String _stopRecordingKey = 'stop-recording';

  /// The longest name beside the icon, in characters, the ellipsis
  /// included: "Bengalu…". A Mac also cuts it by its width when its menu bar
  /// is short of room (macos/Runner/MenuBarIcon.swift).
  static const int labelName = 8;

  /// The longest meeting name in the menu, in characters.
  static const int rowName = 48;

  /// Windows draws the notification area from an .ico and picks the size it
  /// wants out of it; macOS is handed one template image and tints it. A
  /// Linux panel scales one full-colour PNG, which reads on light panels and
  /// dark ones alike.
  static const String _icon = 'assets/branding/kapynotes_tray_windows.ico';
  static const String templateIcon = 'assets/branding/kapynotes_tray_macos.png';
  static const String _linuxIcon = 'assets/branding/kapynotes_tray_linux.png';

  /// The icon's own button, which takes a press through accessibility
  /// (macos/Runner/MenuBarIcon.swift). tray_manager only hears the mouse.
  static const MethodChannel _button = MethodChannel('kapynotes/menubar_icon');

  bool _visible = false;
  String _toolTip = 'Kapy Notes';
  TrayMeetings _meetings = (countdown: null, rows: const [], join: null);
  TrayRecording _recording = TrayRecording.none;

  bool get isVisible => _visible;

  /// The hover text: what the caller set, and on Windows, where nothing can
  /// stand beside the icon, the countdown after it.
  String get _shownToolTip => switch (_meetings.countdown) {
    final countdown? when AppPlatform.isWindows =>
      '$_toolTip · ${meetingCountdownSentence(countdownNaming(countdown, switch (countdown.name) {
        final name? => cutName(name, rowName),
        null => null,
      }))}',
    _ => _toolTip,
  };

  /// Never throws. A tray is a convenience, and a host that refuses one —
  /// a Windows session with the notification area locked down, a macOS menu
  /// bar with no room left — must not take the app down with it.
  Future<void> setVisible(bool visible, {String toolTip = 'Kapy Notes'}) async {
    if (visible == _visible) return;
    _visible = visible;
    _toolTip = toolTip;

    try {
      if (!visible) {
        trayManager.removeListener(this);
        if (AppPlatform.isMacOS) _button.setMethodCallHandler(null);
        await trayManager.destroy();
        return;
      }

      trayManager.addListener(this);
      await trayManager.setIcon(
        AppPlatform.isMacOS
            ? templateIcon
            : AppPlatform.isLinux
            ? _linuxIcon
            : _icon,
        isTemplate: true,
      );
      // An indicator has no tooltip, and tray_manager's Linux side refuses
      // the call rather than ignoring it.
      if (!AppPlatform.isLinux) await trayManager.setToolTip(_shownToolTip);
      await trayManager.setContextMenu(_menu());
      if (AppPlatform.isMacOS) unawaited(_takePresses());
      if (_meetings.countdown != null) await _showCountdown();
    } catch (error, stack) {
      // Leaves the flag where the caller asked for it: a second attempt is
      // the user toggling the setting again, which should retry rather than
      // silently no-op.
      _visible = !visible;
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stack,
          library: 'kapy notes',
          context: ErrorDescription('setting up the tray icon'),
        ),
      );
    }
  }

  Menu _menu() => Menu(
    items: [
      // A Mac lists them in the panel; its menu stays as it was.
      if (!AppPlatform.isMacOS && _meetings.rows.isNotEmpty) ...[
        for (final (index, row) in _meetings.rows.indexed)
          MenuItem(key: '$_meetingKey$index', label: _label(row)),
        // A line of its own, so it doesn't read as one more meeting.
        if (_meetings.join case final join?) ...[
          MenuItem.separator(),
          MenuItem(key: _joinKey, label: _label(join)),
        ],
        if (onChooseMeetings != null) ...[
          MenuItem.separator(),
          MenuItem(key: _chooseKey, label: 'Choose what shows here…'),
        ],
        MenuItem.separator(),
      ],
      MenuItem(key: _openKey, label: 'Open Kapy Notes'),
      // A Mac's menus are in title case; Windows' and Linux's in sentence
      // case, as their other items are.
      MenuItem(
        key: _newNoteKey,
        label: AppPlatform.isMacOS ? 'New Note' : 'New note',
      ),
      if (AppPlatform.isMacOS) MenuItem(key: _newTaskKey, label: 'New Task'),
      ..._recordingItems(),
      if (AppPlatform.isMacOS) ...[
        MenuItem.separator(),
        if (onChooseMeetings != null)
          MenuItem(key: _chooseKey, label: 'Choose What Shows Here…'),
        MenuItem(key: _settingsKey, label: 'Settings…'),
      ] else
        MenuItem.separator(),
      // Always last, always present. This is the only way out of an app whose
      // window closes to the tray, so nothing may ever hide it.
      MenuItem(key: _quitKey, label: 'Quit Kapy Notes'),
    ],
  );

  /// The recording's items, in the Mac's title case or Windows' and Linux's
  /// sentence case, as the items around them are.
  List<MenuItem> _recordingItems() {
    String cased(String mac, String other) => AppPlatform.isMacOS ? mac : other;
    return switch (_recording) {
      TrayRecording.none => const [],
      TrayRecording.idle => [
        MenuItem(
          key: _recordKey,
          label: cased('Record Meeting', 'Record meeting'),
        ),
      ],
      TrayRecording.recording || TrayRecording.offTheRecord => [
        MenuItem(
          key: _offTheRecordKey,
          label: _recording == TrayRecording.offTheRecord
              ? cased('Resume Recording', 'Resume recording')
              : cased('Off the Record', 'Off the record'),
        ),
        MenuItem(
          key: _stopRecordingKey,
          label: cased('Stop Recording', 'Stop recording'),
        ),
      ],
    };
  }

  /// The menu offers [recording] from now on. Never throws.
  Future<void> setRecording(TrayRecording recording) async {
    if (recording == _recording) return;
    _recording = recording;
    if (!_visible) return;
    try {
      await trayManager.setContextMenu(_menu());
    } catch (error) {
      debugPrint(
        'KapyNotes: could not show the recording in the tray menu: '
        '${error.runtimeType}',
      );
    }
  }

  /// A menu item's words as written: Windows reads an ampersand as the key
  /// that picks the item, and two as one.
  static String _label(String text) =>
      AppPlatform.isWindows ? text.replaceAll('&', '&&') : text;

  /// Changes what the icon says on hover, while it is showing.
  Future<void> setToolTip(String toolTip) async {
    _toolTip = toolTip;
    if (!_visible || AppPlatform.isLinux) return;
    try {
      await trayManager.setToolTip(_shownToolTip);
    } catch (_) {
      // Only the hover text; the icon itself is unaffected.
    }
  }

  /// Shows [meetings]: beside the icon where the system allows it (the menu
  /// bar on a Mac, an indicator's label on Linux, the tooltip on Windows),
  /// and on Windows and Linux at the top of the menu. Never throws: the icon
  /// and its menu matter more than the meetings on them.
  Future<void> setMeetings(TrayMeetings meetings) async {
    final before = _meetings;
    _meetings = meetings;
    if (!_visible) return;
    try {
      if (!listEquals(before.rows, meetings.rows) ||
          before.join != meetings.join) {
        if (!AppPlatform.isMacOS) await trayManager.setContextMenu(_menu());
      }
      if (before.countdown != meetings.countdown) {
        if (AppPlatform.isWindows) {
          await trayManager.setToolTip(_shownToolTip);
        } else {
          await _showCountdown();
        }
      }
    } catch (error) {
      debugPrint(
        'KapyNotes: could not show the meetings on the tray icon: '
        '${error.runtimeType}',
      );
    }
  }

  /// The countdown beside the icon: the Mac measures and cuts the name
  /// itself, by its width; an indicator's label takes it cut by characters.
  Future<void> _showCountdown() async {
    final countdown = _meetings.countdown;
    if (AppPlatform.isMacOS) {
      try {
        await _button.invokeMethod<void>(
          'setCountdown',
          countdown == null
              ? null
              : {
                  'label': ?countdownLabel(countdown, labelName),
                  'when': countdown.when,
                  'spoken': meetingCountdownSpoken(countdown),
                },
        );
      } on MissingPluginException {
        // No native side, as under flutter test.
      }
    } else if (AppPlatform.isLinux) {
      await trayManager.setTitle(switch (countdown) {
        null => '',
        final countdown => switch (countdownLabel(countdown, labelName)) {
          final label? => '$label • ${countdown.when}',
          null => countdown.when,
        },
      });
    }
  }

  @override
  void onTrayIconMouseDown() {
    // A Windows tray icon opens its app on click and its menu on right-click.
    // A macOS menu bar item opens the menu bar panel on click, and its menu on
    // right-click, ⌃-click, or wherever there is no panel.
    if (AppPlatform.isMacOS) {
      unawaited(_click());
      return;
    }
    onOpen();
  }

  /// A press on the icon through accessibility is a click on it.
  Future<void> _takePresses() async {
    _button.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'pressed':
          await _click();
        case 'timeChanged':
          onTimeChanged?.call();
      }
    });
    try {
      await _button.invokeMethod<bool>('takePresses');
    } on MissingPluginException {
      // No native side, as under flutter test: only the mouse opens it.
    }
  }

  Future<void> _click() async {
    if (await onClick()) return;
    await _showMenu();
  }

  @override
  void onTrayIconRightMouseDown() => unawaited(_showMenu());

  /// Opens the menu, and on Windows makes it possible to close again.
  ///
  /// `TrackPopupMenu` only cancels on a click elsewhere when the window that
  /// owns it is the foreground window. Microsoft has said so since KB135788,
  /// and `tray_manager` calls `SetForegroundWindow` only when asked — which it
  /// is not by default. Without this the menu opens over the notification area
  /// and then will not go away: clicking outside does nothing, and it sits on
  /// top of every other window until an item is picked.
  ///
  /// Upstream deprecates the parameter for being Windows-only, which is
  /// exactly what it is wanted for, so the deprecation is the wrong signal
  /// rather than a warning worth acting on. If a later `tray_manager` removes
  /// it this stops compiling, which beats quietly returning to a menu nobody
  /// can dismiss. There is nowhere newer to move: 0.5.3 is the latest release
  /// and carries the same code.
  Future<void> _showMenu() => trayManager.popUpContextMenu(
    // ignore: deprecated_member_use
    bringAppToFront: AppPlatform.isWindows,
  );

  @override
  void onTrayMenuItemClick(MenuItem menuItem) {
    switch (menuItem.key) {
      case _openKey:
        onOpen();
      case _newNoteKey:
        onNewNote();
      case _newTaskKey:
        onNewTask();
      case _settingsKey:
        onSettings();
      case _quitKey:
        onQuit();
      case _joinKey:
        onJoin?.call();
      case _chooseKey:
        onChooseMeetings?.call();
      case _recordKey:
        onRecord?.call();
      case _offTheRecordKey:
        onOffTheRecord?.call();
      case _stopRecordingKey:
        onStopRecording?.call();
      case final key? when key.startsWith(_meetingKey):
        if (int.tryParse(key.substring(_meetingKey.length)) case final index?) {
          onMeeting?.call(index);
        }
    }
  }

  Future<void> dispose() async {
    trayManager.removeListener(this);
    if (_visible) {
      _visible = false;
      try {
        await trayManager.destroy();
      } catch (_) {
        // Nothing left to do about it; the process is on its way out.
      }
    }
  }
}
