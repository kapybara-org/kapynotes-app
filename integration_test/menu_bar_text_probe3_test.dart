// KAP-1014, a third probe on a real Mac and never a check of its own: the
// scene the garble was first filmed in, on KAP-1012's branch. The panel lists
// made-up meetings above its empty state, with the caret in its field, over a
// main window hidden from the start that holds Settings › Calendars, and the
// icon counts down beside it. It is opened and held again and again; with
// mac.yml's `film` input the run is filmed and every frame of the panel is
// read afterwards for text drawn wrong. MENUBAR_PROBE lines give each
// opening's time, to find it in the film. [run] with `icon: false` leaves the
// icon and its countdown out, to tell the rows from the icon; with
// `quietWindow: true` the hidden window draws nothing while the panel is open.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/calendar/calendar_model.dart';
import 'package:kapy_notes/calendar/calendar_prefs.dart';
import 'package:kapy_notes/calendar/next_meetings.dart';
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

void main() => run(icon: true);

void run({required bool icon, bool quietWindow = false, int openings = 24}) {
  final binding = offlineBinding();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  testWidgets(
    'the panel with meetings opened $openings times over hidden Settings'
    '${icon ? ', the icon counting down' : ''}',
    (tester) async {
      void mark(String what) => stdout.writeln(
        'MENUBAR_PROBE $what at=${DateTime.now().millisecondsSinceEpoch}',
      );
      final clock = DateTime(2027, 1, 8, 10, 29);
      const work = CalendarInfo(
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
        read: source.readMeetings,
        isOn: () => calendarPrefs.menuBarMeetings != MenuBarMeetings.off,
        switchChanges: calendarPrefs,
        now: () => clock,
      );
      addTearDown(meetings.dispose);

      final quiet = ValueNotifier(false);
      addTearDown(quiet.dispose);
      final store = MemoryLocalStore();
      final layoutPrefs = LayoutPrefs(store)..load();
      final (
        notes: _,
        tasks: _,
        :prefs,
        :controller,
        :opened,
      ) = await pumpMenuBarPanel(
        tester,
        takesKey: false,
        meetings: meetings,
        handedOn: icon,
        window: ValueListenableBuilder(
          valueListenable: quiet,
          builder: (context, hidden, child) =>
              Offstage(offstage: hidden, child: child),
          child: CalendarScope(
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
        ),
      );
      mark('pumped');
      if (icon) {
        final integration = DesktopIntegration(
          layoutPrefs: prefs,
          panel: controller,
          openLink: (link) async => true,
        );
        addTearDown(integration.dispose);
        integration.showMeetings(meetings, calendarPrefs);
        prefs.keepRunningInBackground = false;
        await Future<void>.delayed(const Duration(milliseconds: 300));
        prefs.keepRunningInBackground = true;
        await Future<void>.delayed(const Duration(seconds: 1));
        await windowManager.hide();
        expect(integration.showsTrayIcon, isTrue);
      }
      await meetings.start();
      await meetings.refresh();
      expect(meetings.meetings, isNotEmpty);
      mark('meetings on');

      for (var i = 1; i <= openings; i++) {
        quiet.value = quietWindow;
        expect(await controller.open(), isTrue, reason: 'opening $i');
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('menu-bar-meetings')), findsOneWidget);
        expect(find.text('No notes yet'), findsOneWidget);
        mark('open $i');
        await Future<void>.delayed(const Duration(milliseconds: 2500));
        await controller.close();
        quiet.value = false;
        mark('closed $i');
        await Future<void>.delayed(const Duration(milliseconds: 400));
      }
      expect(opened, isEmpty, reason: 'nothing asked for the window');
      // flutter_test draws once more after the test; only a window on screen
      // draws.
      await windowManager.show();
    },
    timeout: const Timeout(Duration(minutes: 6)),
  );
}
