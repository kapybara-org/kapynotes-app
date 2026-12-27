// The menu bar's upcoming meetings on a real Mac (KAP-1012): the countdown
// beside the icon as MenuBarIcon.swift draws it, cut to fit and read by
// VoiceOver, then a walk-through on made-up meetings, the way a person sees
// it: counting down, the panel with Join, Settings set to only the time, and
// the icon alone when nothing is coming up. The meetings are read through the
// app's own path, from a fake calendar on a fake clock.
//
// It runs on the Mac's CI runner (tool/ci/mac_tests.sh). With mac.yml's
// `film` input the runner films the screen while it runs; MENUBAR_FILM lines
// give each scene's time, to cut the film by.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/calendar/calendar_model.dart';
import 'package:kapy_notes/calendar/calendar_prefs.dart';
import 'package:kapy_notes/calendar/next_meetings.dart';
import 'package:kapy_notes/core/app_tray.dart';
import 'package:kapy_notes/core/desktop_integration.dart';
import 'package:kapy_notes/core/permissions.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/rates.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/ui/calendars_pane.dart';
import 'package:kapy_notes/ui/settings_dialog.dart';
import 'package:material_ui/material_ui.dart';
import 'package:window_manager/window_manager.dart';

import '../test/calendar/calendar_fakes.dart';
import 'menu_bar_support.dart';
import 'offline_binding.dart';

void main() {
  final binding = offlineBinding();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  testWidgets(
    'the countdown stands beside the icon, cut to fit, read by VoiceOver, '
    'with clicks on its text reaching the icon; then made-up meetings as a '
    'person sees them',
    (tester) async {
      void step(String what) => stdout.writeln(
        'MENUBAR_STEP $what at=${DateTime.now().millisecondsSinceEpoch}',
      );
      var clock = DateTime(2027, 1, 8, 8, 20);
      final work = const CalendarInfo(
        kind: CalendarKind.apple,
        accountId: deviceAccountId,
        id: 'work',
        name: 'Work',
        color: Color(0xFF6D88BE),
        group: 'iCloud',
      );
      CalendarEvent meeting(
        String title,
        int hour,
        int minute, {
        Duration length = const Duration(minutes: 30),
        String? place,
        Uri? call,
      }) {
        final start = DateTime(2027, 1, 8, hour, minute);
        return CalendarEvent(
          kind: work.kind,
          accountId: work.accountId,
          calendarId: work.id,
          eventId: title,
          title: title,
          start: start,
          end: start.add(length),
          location: place,
          videoLink: call,
          response: CalendarResponse.accepted,
        );
      }

      final device = FakeDeviceCalendar(access: PermissionState.allowed)
        ..list = [work]
        ..all = [
          meeting(
            'Design review',
            10,
            30,
            call: Uri.parse('https://meet.example.com/design-review'),
          ),
          meeting(
            'Pricing review with Arjun',
            14,
            0,
            call: Uri.parse('https://meet.example.com/pricing'),
          ),
          meeting(
            'Team lunch',
            12,
            30,
            length: const Duration(hours: 1),
            place: 'Café Lisboa',
          ),
          meeting(
            'Dinner with Maya',
            19,
            30,
            length: const Duration(hours: 2),
            place: 'Taberna',
          ),
        ];
      final source = fakeSource(keychain: MemorySecureStore(), device: device);
      final calendarPrefs = source.prefs..deviceCalendarsOn = true;
      final meetings = NextMeetings(
        read: (from, to) => source.readMeetings(
          from,
          to,
          running: true,
          only: calendarPrefs.inMenuBar,
        ),
        choice: () => calendarPrefs.menuBarChoice,
        isOn: () => calendarPrefs.menuBarMeetings != MenuBarMeetings.off,
        switchChanges: calendarPrefs,
        now: () => clock,
      );
      addTearDown(meetings.dispose);

      final store = MemoryLocalStore();
      final layoutPrefs = LayoutPrefs(store)..load();
      final (
        :notes,
        :tasks,
        :prefs,
        :controller,
        :opened,
      ) = await pumpMenuBarPanel(
        tester,
        takesKey: false,
        meetings: meetings,
        handedOn: true,
        window: CalendarScope(
          source: source,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: KapyTheme.light(),
            home: Scaffold(
              body: SettingsDialog(
                layoutPrefs: layoutPrefs..keepRunningInBackground = true,
                shortcuts: ShortcutPrefs(store)..load(),
                rates: RatesRepository(store),
                notes: NotesStore(store),
                section: SettingsSection.calendars,
              ),
            ),
          ),
        ),
      );
      step('pumped');
      final tray = AppTray(
        onOpen: () => opened.add('open'),
        onNewNote: () => opened.add('new note'),
        onNewTask: () => opened.add('new task'),
        onSettings: () => opened.add('settings'),
        onQuit: () => opened.add('quit'),
        onClick: controller.click,
      );
      await tray.setVisible(true);
      step('icon up');
      const icon = MethodChannel('kapynotes/menubar_icon');
      Future<Map<String, Object?>> standing(MeetingCountdown? countdown) async {
        await tray.setMeetings((
          countdown: countdown,
          rows: const [],
          join: null,
        ));
        await Future<void>.delayed(const Duration(seconds: 1));
        final shown = await icon.invokeMapMethod<String, Object?>('shown');
        stdout.writeln('MENUBAR_COUNTDOWN $shown');
        return shown!;
      }

      var now = await standing((
        name: 'Standup',
        count: 1,
        when: 'in 12m',
        at: 'in 12 min',
        now: false,
        onlyMeetings: false,
      ));
      expect(now['title'], 'Standup • in 12m');
      expect(now['label'], 'Kapy Notes, Standup, in 12 minutes');
      expect(now['covered'], isTrue);

      now = await standing((
        name: 'Quarterly planning with the whole design team and friends',
        count: 1,
        when: 'in 12m',
        at: 'in 12 min',
        now: false,
        onlyMeetings: false,
      ));
      expect(now['title'], 'Quarter… • in 12m');
      expect(now['width'] as double, lessThanOrEqualTo(164.5));
      expect(now['covered'], isTrue);

      now = await standing((
        name: null,
        count: 2,
        when: '9:30',
        at: '9:30',
        now: false,
        onlyMeetings: false,
      ));
      expect(now['title'], '2 events • 9:30');

      now = await standing(null);
      expect(now['title'], '');
      expect(now['label'], 'Kapy Notes');
      expect(now['covered'], isTrue);
      await tray.setVisible(false);
      tray.dispose();

      step('countdown checked');
      final integration = DesktopIntegration(
        layoutPrefs: prefs,
        panel: controller,
        openLink: (link) async {
          opened.add('link $link');
          return true;
        },
      );
      addTearDown(integration.dispose);
      integration.showMeetings(meetings, calendarPrefs);
      // On by default on a computer: off first, so turning it on puts the
      // icon up, as Keep running does.
      prefs.keepRunningInBackground = false;
      await Future<void>.delayed(const Duration(milliseconds: 300));
      prefs.keepRunningInBackground = true;
      await Future<void>.delayed(const Duration(seconds: 1));
      // Turning it off brought the window forward, as it does in the app; the
      // film starts on the icon alone.
      await windowManager.hide();
      await meetings.start();
      step('meetings on');

      // Only a window on screen draws a frame, so a pump waits for ever while
      // the panel and the window are both away: the scenes only wait.
      Future<Map<String, Object?>> scene(String name, {double hold = 2}) async {
        await Future<void>.delayed(
          Duration(milliseconds: (hold * 1000).round()),
        );
        final shown = (await icon.invokeMapMethod<String, Object?>('shown'))!;
        stdout.writeln(
          'MENUBAR_FILM $name at=${DateTime.now().millisecondsSinceEpoch} '
          '$shown',
        );
        return shown;
      }

      Future<void> at(int hour, int minute) async {
        clock = DateTime(2027, 1, 8, hour, minute);
        await meetings.refresh();
      }

      expect(integration.showsTrayIcon, isTrue);
      var shown = await scene('far');
      expect(shown['title'], 'Design… • in 2h 10m');
      expect(shown['width'] as double, lessThanOrEqualTo(164.5));

      await at(10, 18);
      shown = await scene('twelve');
      expect(shown['title'], 'Design… • in 12m');
      await at(10, 28);
      shown = await scene('two');
      expect(shown['title'], 'Design… • in 2m');
      await at(10, 29);
      shown = await scene('one', hold: 1.5);
      expect(shown['title'], 'Design… • in 1m');
      expect(shown['label'], 'Kapy Notes, Design review, in 1 minute');

      expect(await controller.open(), isTrue);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('menu-bar-meetings')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('menu-bar-meeting-0-join')),
        findsOneWidget,
      );
      await scene('panel', hold: 4);
      await controller.close();

      await at(10, 30);
      shown = await scene('started');
      expect(shown['title'], 'Design… • 30m left');
      expect(shown['label'], 'Kapy Notes, Design review, 30 minutes left');

      await at(10, 47);
      shown = await scene('left');
      expect(shown['title'], 'Design… • 13m left');

      await at(13, 48);
      shown = await scene('long name');
      expect(shown['title'], 'Pricing… • in 12m');

      // Top right, under the icon. Not setAlignment: the screen_retriever it
      // asks takes the app for one view, and the panel makes two.
      final display = tester.binding.platformDispatcher.displays.first;
      final screen = display.size / display.devicePixelRatio;
      await windowManager.setBounds(
        Rect.fromLTWH(screen.width - 760 - 16, 40, 760, 620),
      );
      await windowManager.show();
      await tester.pumpAndSettle();
      await scene('settings', hold: 1.5);
      await tester.tap(find.byKey(const ValueKey('calendars-menu-bar-button')));
      await tester.pumpAndSettle();
      await Future<void>.delayed(const Duration(milliseconds: 1200));
      await tester.tap(
        find.byKey(const ValueKey('calendars-menu-bar-timeOnly')),
      );
      await tester.pumpAndSettle();
      shown = await scene('only the time', hold: 2.5);
      expect(calendarPrefs.menuBarMeetings, MenuBarMeetings.timeOnly);
      expect(shown['title'], 'in 12m');
      await windowManager.hide();

      await at(21, 45);
      shown = await scene('nothing coming', hold: 3);
      expect(shown['title'], '');
      expect(opened, isEmpty, reason: 'nothing asked for the window');
      // flutter_test pumps once more after the test, and only a window on
      // screen draws the frame it waits for.
      await windowManager.show();
    },
    timeout: const Timeout(Duration(minutes: 5)),
  );
}
