import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/app_tray.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:tray_manager/tray_manager.dart';

/// The tray icon's menu, which is easy to break and impossible to notice.
///
/// Everything here rides on one argument. A menu that will not close is not a
/// crash and not a failing test; it is a report from somebody on Windows, days
/// later, holding a screenshot of a menu stuck over their taskbar.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late List<MethodCall> calls;

  setUp(() {
    calls = [];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('tray_manager'), (
          call,
        ) async {
          calls.add(call);
          return true;
        });
  });

  tearDown(() {
    AppPlatform.debugTargetPlatformOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('tray_manager'), null);
  });

  AppTray tray({Future<bool> Function()? onClick}) => AppTray(
    onOpen: () {},
    onNewNote: () {},
    onNewTask: () {},
    onSettings: () {},
    onQuit: () {},
    onClick: onClick ?? () async => false,
  );

  Object? frontArgOf(MethodCall call) =>
      (call.arguments as Map)['bringAppToFront'];

  test(
    'a right-click on Windows opens a menu that a click elsewhere closes',
    () async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.windows;

      tray().onTrayIconRightMouseDown();
      await Future<void>.delayed(Duration.zero);

      expect(calls.single.method, 'popUpContextMenu');
      // The whole fix. `TrackPopupMenu` ignores clicks outside itself unless the
      // owning window is foreground, and this is what asks for that.
      expect(
        frontArgOf(calls.single),
        isTrue,
        reason: 'without this the Windows tray menu cannot be dismissed',
      );
    },
  );

  test('macOS is left alone, since the parameter is Windows-only', () async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;

    // A right-click is the menu on macOS as well, and there is no foreground
    // rule to satisfy: asking would be noise the platform ignores. It never
    // reaches the menu bar panel.
    tray(
      onClick: () async => fail('a right-click is the menu'),
    ).onTrayIconRightMouseDown();
    await Future<void>.delayed(Duration.zero);

    expect(calls.single.method, 'popUpContextMenu');
    expect(frontArgOf(calls.single), isFalse);
  });

  test('Linux shows the colour icon and asks for no tooltip', () async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.linux;
    final linux = tray();

    await linux.setVisible(true);

    // tray_manager's Linux side answers setToolTip with not-implemented,
    // which would leave the tray switched off.
    expect(calls.map((call) => call.method), ['setIcon', 'setContextMenu']);
    expect(
      (calls.first.arguments as Map)['iconPath'],
      endsWith('assets/branding/kapynotes_tray_linux.png'),
    );
    expect(linux.isVisible, isTrue);
  });

  test('a plain click on Windows opens the app rather than the menu', () async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.windows;
    var opened = 0;

    AppTray(
      onOpen: () => opened++,
      onNewNote: () {},
      onNewTask: () {},
      onSettings: () {},
      onQuit: () {},
      onClick: () async => fail('Windows has no menu bar panel'),
    ).onTrayIconMouseDown();
    await Future<void>.delayed(Duration.zero);

    expect(opened, 1);
    expect(calls, isEmpty, reason: 'a left click is not a menu on Windows');
  });

  test('a plain click on Linux opens the app, as on Windows', () async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.linux;
    var opened = 0;

    AppTray(
      onOpen: () => opened++,
      onNewNote: () {},
      onNewTask: () {},
      onSettings: () {},
      onQuit: () {},
      onClick: () async => fail('Linux has no menu bar panel'),
    ).onTrayIconMouseDown();
    await Future<void>.delayed(Duration.zero);

    expect(opened, 1);
    expect(calls, isEmpty);
  });

  test('Linux has the Windows menu: open, a new note and quit', () async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.linux;

    await tray().setVisible(true);

    final menu = calls.singleWhere((call) => call.method == 'setContextMenu');
    final items = ((menu.arguments as Map)['menu'] as Map)['items'] as List;
    expect(
      [for (final item in items) (item as Map)['label']],
      ['Open Kapy Notes', 'New note', '', 'Quit Kapy Notes'],
    );
  });

  test('a click on the Mac opens the menu bar panel, not the menu', () async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
    var clicks = 0;

    tray(
      onClick: () async {
        clicks++;
        return true;
      },
    ).onTrayIconMouseDown();
    await Future<void>.delayed(Duration.zero);

    expect(clicks, 1);
    expect(calls, isEmpty);
  });

  test('with no panel to open, a click on the Mac opens the menu', () async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;

    tray(onClick: () async => false).onTrayIconMouseDown();
    await Future<void>.delayed(Duration.zero);

    expect(calls.single.method, 'popUpContextMenu');
  });

  group('an accessibility press on the Mac icon', () {
    const icon = MethodChannel('kapynotes/menubar_icon');
    late List<String> iconCalls;

    setUp(() {
      iconCalls = [];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(icon, (call) async {
            iconCalls.add(call.method);
            return true;
          });
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(icon, null);
    });

    /// The icon's button saying it was pressed, as VoiceOver presses it.
    Future<void> press() async {
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
            icon.name,
            const StandardMethodCodec().encodeMethodCall(
              const MethodCall('pressed'),
            ),
            (_) {},
          );
      await Future<void>.delayed(Duration.zero);
    }

    test('opens the panel, as a click does', () async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
      var clicks = 0;
      final subject = tray(onClick: () async => ++clicks > 0);
      await subject.setVisible(true);
      await Future<void>.delayed(Duration.zero);
      expect(iconCalls, ['takePresses']);
      calls.clear();

      await press();
      expect(clicks, 1);
      expect(
        calls.map((call) => call.method),
        isNot(contains('popUpContextMenu')),
      );
    });

    test('opens the menu where there is no panel', () async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
      final subject = tray(onClick: () async => false);
      await subject.setVisible(true);
      calls.clear();

      await press();
      expect(calls.single.method, 'popUpContextMenu');
    });

    test('does nothing once the icon is gone', () async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
      var clicks = 0;
      final subject = tray(onClick: () async => ++clicks > 0);
      await subject.setVisible(true);
      await subject.setVisible(false);

      await press();
      expect(clicks, 0);
    });

    test('is not asked for on Windows', () async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.windows;
      await tray().setVisible(true);
      await Future<void>.delayed(Duration.zero);
      expect(iconCalls, isEmpty);
    });
  });

  group('the meetings on the icon', () {
    const icon = MethodChannel('kapynotes/menubar_icon');
    late List<MethodCall> iconCalls;

    setUp(() {
      iconCalls = [];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(icon, (call) async {
            iconCalls.add(call);
            return true;
          });
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(icon, null);
    });

    const soon = (
      name: 'Standup',
      count: 1,
      when: 'in 12m',
      at: 'in 12 min',
      now: false,
      onlyMeetings: false,
    );
    const TrayMeetings meetings = (
      countdown: soon,
      rows: ['Standup · in 12 min', 'R&D review · 14:00'],
      join: 'Join Standup',
    );

    List<Object?> menuLabels(MethodCall call) => [
      for (final item
          in ((call.arguments as Map)['menu'] as Map)['items'] as List)
        (item as Map)['type'] == 'separator' ? '—' : item['label'],
    ];

    test('on a Mac: beside the icon only, the menu as it was', () async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
      final subject = tray();
      await subject.setMeetings(meetings);
      await subject.setVisible(true);
      final menu = calls.lastWhere((call) => call.method == 'setContextMenu');
      expect(menuLabels(menu), isNot(contains('Standup · in 12 min')));
      expect(menuLabels(menu), isNot(contains('Join Standup')));
      expect(menuLabels(menu).first, 'Open Kapy Notes');
      expect(iconCalls.map((call) => call.method), contains('setCountdown'));
    });

    test('on Windows: at the top of the menu, and the countdown in the '
        'tooltip', () async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.windows;
      final subject = tray();
      await subject.setVisible(true);
      calls.clear();

      await subject.setMeetings(meetings);

      final menu = calls.firstWhere((call) => call.method == 'setContextMenu');
      expect(menuLabels(menu), [
        'Standup · in 12 min',
        // An ampersand alone would underline the next letter instead.
        'R&&D review · 14:00',
        '—',
        'Join Standup',
        '—',
        'Open Kapy Notes',
        'New note',
        '—',
        'Quit Kapy Notes',
      ]);
      final tip = calls.lastWhere((call) => call.method == 'setToolTip');
      expect(
        (tip.arguments as Map)['toolTip'],
        'Kapy Notes · Standup in 12 min',
      );
      expect(iconCalls, isEmpty);
    });

    test('on Windows the tooltip keeps what the caller set before the '
        'countdown', () async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.windows;
      final subject = tray();
      await subject.setMeetings(meetings);
      await subject.setVisible(true, toolTip: 'Kapy Notes');
      final tip = calls.firstWhere((call) => call.method == 'setToolTip');
      expect(
        (tip.arguments as Map)['toolTip'],
        'Kapy Notes · Standup in 12 min',
      );
      calls.clear();
      await subject.setMeetings((countdown: null, rows: [], join: null));
      expect(menuLabels(calls.first), [
        'Open Kapy Notes',
        'New note',
        '—',
        'Quit Kapy Notes',
      ]);
      expect((calls.last.arguments as Map)['toolTip'], 'Kapy Notes');
    });

    test('on Linux: the label beside the icon, cut by characters, and the '
        'menu', () async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.linux;
      final subject = tray();
      await subject.setVisible(true);
      calls.clear();

      await subject.setMeetings(meetings);
      expect(menuLabels(calls.first).first, 'Standup · in 12 min');
      expect((calls.last.arguments as Map)['title'], 'Standup • in 12m');
      expect(calls.map((call) => call.method), isNot(contains('setToolTip')));

      await subject.setMeetings((
        countdown: (
          name: 'Quarterly planning with the whole design team',
          count: 1,
          when: 'now',
          at: 'now',
          now: true,
          onlyMeetings: false,
        ),
        rows: meetings.rows,
        join: meetings.join,
      ));
      expect((calls.last.arguments as Map)['title'], 'Quarter… • now');

      await subject.setMeetings((
        countdown: (
          name: null,
          count: 2,
          when: '9:30',
          at: '9:30',
          now: false,
          onlyMeetings: true,
        ),
        rows: meetings.rows,
        join: meetings.join,
      ));
      expect(
        (calls.last.arguments as Map)['title'],
        '2 meetings • 9:30',
        reason: 'only meetings with someone else count',
      );

      await subject.setMeetings((
        countdown: (
          name: null,
          count: 1,
          when: '9:30',
          at: '9:30',
          now: false,
          onlyMeetings: false,
        ),
        rows: meetings.rows,
        join: meetings.join,
      ));
      expect((calls.last.arguments as Map)['title'], '9:30');

      await subject.setMeetings((
        countdown: (
          name: null,
          count: 2,
          when: 'in 2h 10m',
          at: '12:30',
          now: false,
          onlyMeetings: false,
        ),
        rows: meetings.rows,
        join: meetings.join,
      ));
      expect(
        (calls.last.arguments as Map)['title'],
        '2 events • in 2h 10m',
        reason: 'the label counts down, as the Mac does',
      );

      await subject.setMeetings((
        countdown: (
          name: null,
          count: 1,
          when: 'in 19h',
          at: 'tomorrow 9:30',
          now: false,
          onlyMeetings: false,
        ),
        rows: meetings.rows,
        join: meetings.join,
      ));
      expect((calls.last.arguments as Map)['title'], 'in 19h');

      await subject.setMeetings((countdown: null, rows: const [], join: null));
      expect((calls.last.arguments as Map)['title'], '');
    });

    test('on the Mac: the countdown goes to the icon, which cuts it to fit, '
        'and the menu stays as it was', () async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
      final subject = tray();
      await subject.setVisible(true);
      calls.clear();
      iconCalls.clear();

      await subject.setMeetings(meetings);
      expect(calls, isEmpty);
      final countdown = iconCalls.singleWhere(
        (call) => call.method == 'setCountdown',
      );
      expect(countdown.arguments, {
        'label': 'Standup',
        'when': 'in 12m',
        'spoken': 'Standup, in 12 minutes',
      });

      await subject.setMeetings((
        countdown: (
          name: 'Bengaluru sync',
          count: 1,
          when: '53m left',
          at: '53 min left',
          now: true,
          onlyMeetings: false,
        ),
        rows: meetings.rows,
        join: meetings.join,
      ));
      expect(iconCalls.last.arguments, {
        'label': 'Bengalu…',
        'when': '53m left',
        'spoken': 'Bengaluru sync, 53 minutes left',
      });

      await subject.setMeetings((
        countdown: (
          name: null,
          count: 1,
          when: '53m left',
          at: '53 min left',
          now: true,
          onlyMeetings: false,
        ),
        rows: meetings.rows,
        join: meetings.join,
      ));
      expect(iconCalls.last.arguments, {
        'when': '53m left',
        'spoken': 'Next event, 53 minutes left',
      }, reason: 'only the time: nothing before it');

      await subject.setMeetings((countdown: null, rows: [], join: null));
      expect(iconCalls.last.method, 'setCountdown');
      expect(iconCalls.last.arguments, isNull);
    });

    test('meetings set before the icon shows appear with it', () async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.linux;
      final subject = tray();
      await subject.setMeetings(meetings);
      expect(calls, isEmpty);

      await subject.setVisible(true);
      expect(menuLabels(calls[1]).first, 'Standup · in 12 min');
      expect((calls.last.arguments as Map)['title'], 'Standup • in 12m');
    });

    test('the way to what the icon shows: on a Mac beside Settings, on '
        'Windows and Linux under the meetings', () async {
      var chosen = 0;
      AppTray subject() => AppTray(
        onOpen: () {},
        onNewNote: () {},
        onNewTask: () {},
        onSettings: () {},
        onQuit: () {},
        onClick: () async => false,
        onChooseMeetings: () => chosen++,
      );
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
      await subject().setVisible(true);
      expect(menuLabels(calls.lastWhere((c) => c.method == 'setContextMenu')), [
        'Open Kapy Notes',
        'New Note',
        'New Task',
        '—',
        'Choose What Shows Here…',
        'Settings…',
        'Quit Kapy Notes',
      ]);

      AppPlatform.debugTargetPlatformOverride = TargetPlatform.windows;
      final windows = subject();
      await windows.setVisible(true);
      expect(
        menuLabels(calls.lastWhere((c) => c.method == 'setContextMenu')),
        isNot(contains('Choose what shows here…')),
        reason: 'with no meetings listed, there is nothing to choose from',
      );
      await windows.setMeetings(meetings);
      expect(menuLabels(calls.lastWhere((c) => c.method == 'setContextMenu')), [
        'Standup · in 12 min',
        'R&&D review · 14:00',
        '—',
        'Join Standup',
        '—',
        'Choose what shows here…',
        '—',
        'Open Kapy Notes',
        'New note',
        '—',
        'Quit Kapy Notes',
      ]);
      windows.onTrayMenuItemClick(MenuItem(key: 'choose-meetings', label: ''));
      expect(chosen, 1);
    });

    test('a meeting row opens that meeting, and Join its call', () async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.windows;
      final opened = <int>[];
      var joined = 0;
      final subject = AppTray(
        onOpen: () {},
        onNewNote: () {},
        onNewTask: () {},
        onSettings: () {},
        onQuit: () {},
        onClick: () async => false,
        onMeeting: opened.add,
        onJoin: () => joined++,
      );
      await subject.setVisible(true);
      await subject.setMeetings(meetings);

      subject.onTrayMenuItemClick(MenuItem(key: 'meeting-1', label: ''));
      subject.onTrayMenuItemClick(MenuItem(key: 'join', label: ''));
      expect(opened, [1]);
      expect(joined, 1);
    });

    test('the Mac waking, or its clock changing, is passed on', () async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
      var changed = 0;
      final subject = AppTray(
        onOpen: () {},
        onNewNote: () {},
        onNewTask: () {},
        onSettings: () {},
        onQuit: () {},
        onClick: () async => false,
        onTimeChanged: () => changed++,
      );
      await subject.setVisible(true);
      await Future<void>.delayed(Duration.zero);

      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
            icon.name,
            const StandardMethodCodec().encodeMethodCall(
              const MethodCall('timeChanged'),
            ),
            (_) {},
          );
      expect(changed, 1);
    });
  });

  // KAP-1092: the menu records a meeting by hand, and stops it, on every
  // computer, while meeting notes are on.
  group('the meeting recording', () {
    late List<String> chosen;

    AppTray recordingTray() => AppTray(
      onOpen: () {},
      onNewNote: () {},
      onNewTask: () {},
      onSettings: () {},
      onQuit: () {},
      onClick: () async => false,
      onRecord: () => chosen.add('record'),
      onOffTheRecord: () => chosen.add('off'),
      onStopRecording: () => chosen.add('stop'),
    );

    setUp(() => chosen = []);

    List<Map> lastItems() => [
      for (final item
          in ((calls
                          .lastWhere((call) => call.method == 'setContextMenu')
                          .arguments
                      as Map)['menu']
                  as Map)['items']
              as List)
        item as Map,
    ];

    List<Object?> labels() => [
      for (final item in lastItems())
        item['type'] == 'separator' ? '—' : item['label'],
    ];

    void choose(AppTray tray, String label) {
      final item = lastItems().singleWhere((item) => item['label'] == label);
      tray.onTrayMenuItemClick(MenuItem(key: item['key'] as String?));
    }

    test('on Windows and Linux: Record meeting under New note, then Off the '
        'record and Stop recording while it records', () async {
      for (final platform in [TargetPlatform.windows, TargetPlatform.linux]) {
        AppPlatform.debugTargetPlatformOverride = platform;
        calls.clear();
        final subject = recordingTray();
        await subject.setVisible(true);
        expect(labels(), [
          'Open Kapy Notes',
          'New note',
          '—',
          'Quit Kapy Notes',
        ]);

        await subject.setRecording(TrayRecording.idle);
        expect(labels(), [
          'Open Kapy Notes',
          'New note',
          'Record meeting',
          '—',
          'Quit Kapy Notes',
        ]);
        choose(subject, 'Record meeting');

        await subject.setRecording(TrayRecording.recording);
        expect(labels(), [
          'Open Kapy Notes',
          'New note',
          'Off the record',
          'Stop recording',
          '—',
          'Quit Kapy Notes',
        ]);
        choose(subject, 'Off the record');

        await subject.setRecording(TrayRecording.offTheRecord);
        expect(labels(), contains('Resume recording'));
        choose(subject, 'Resume recording');
        choose(subject, 'Stop recording');
        await subject.setVisible(false);
      }
      expect(chosen, [
        for (var i = 0; i < 2; i++) ...['record', 'off', 'off', 'stop'],
      ]);
    });

    test('on a Mac, in title case after New Task', () async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
      final subject = recordingTray();
      await subject.setRecording(TrayRecording.idle);
      await subject.setVisible(true);
      expect(labels().take(4), [
        'Open Kapy Notes',
        'New Note',
        'New Task',
        'Record Meeting',
      ]);
      await subject.setRecording(TrayRecording.offTheRecord);
      expect(labels().skip(3).take(2), ['Resume Recording', 'Stop Recording']);
    });

    test(
      'with meeting notes off, or the icon gone, the menu is untouched',
      () async {
        AppPlatform.debugTargetPlatformOverride = TargetPlatform.windows;
        final subject = recordingTray();
        await subject.setRecording(TrayRecording.idle);
        expect(calls, isEmpty);
        await subject.setVisible(true);
        await subject.setRecording(TrayRecording.none);
        expect(labels(), isNot(contains('Record meeting')));
      },
    );
  });
}
