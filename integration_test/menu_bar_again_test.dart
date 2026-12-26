// The menu bar icon switched off and on again while the app runs, as Keep
// running in Settings does (DesktopIntegration), on a real Mac: the icon and
// its countdown come back, and the panel still opens under it. The app makes
// its panel once a run; only the icon goes and comes back.
//
// It runs on the Mac's CI runner (tool/ci/mac_tests.sh), after
// integration_test/menu_bar_meetings_test.dart.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/calendar/calendar_model.dart';
import 'package:kapy_notes/calendar/calendar_prefs.dart';
import 'package:kapy_notes/calendar/next_meetings.dart';
import 'package:kapy_notes/core/desktop_integration.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:material_ui/material_ui.dart';

import 'menu_bar_support.dart';
import 'offline_binding.dart';

void main() {
  final binding = offlineBinding();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  testWidgets(
    'switched off and on again, the icon, its countdown and the panel come '
    'back',
    (tester) async {
      void step(String what) => stdout.writeln(
        'MENUBAR_STEP $what at=${DateTime.now().millisecondsSinceEpoch}',
      );
      final start = DateTime.now().add(
        const Duration(minutes: 12, seconds: 30),
      );
      final standup = CalendarEvent(
        kind: CalendarKind.apple,
        accountId: deviceAccountId,
        calendarId: 'work',
        eventId: 'standup',
        title: 'Standup',
        start: start,
        end: start.add(const Duration(minutes: 15)),
        response: CalendarResponse.accepted,
      );
      final calendarPrefs = CalendarPrefs(_Memory());
      // As lib/main.dart wires it, with the integration made after the panel.
      DesktopIntegration? integration;
      final switches = _Relay();
      final meetings = NextMeetings(
        read: (from, to) async => [standup],
        isOn: () =>
            (integration?.showsTrayIcon ?? false) &&
            calendarPrefs.menuBarMeetings != MenuBarMeetings.off,
        switchChanges: Listenable.merge([calendarPrefs, switches]),
      );
      addTearDown(meetings.dispose);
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
      );
      step('pumped');
      final desktop = integration = DesktopIntegration(
        layoutPrefs: prefs,
        panel: controller,
        openLink: (link) async => true,
      )..addListener(switches.poke);
      addTearDown(desktop.dispose);
      desktop.showMeetings(meetings, calendarPrefs);
      await meetings.start();

      const icon = MethodChannel('kapynotes/menubar_icon');
      Future<Map<String, Object?>?> shown(String name) async {
        await Future<void>.delayed(const Duration(seconds: 2));
        final shown = await icon.invokeMapMethod<String, Object?>('shown');
        step('$name $shown');
        return shown;
      }

      // On by default on a computer: off first, so each round turns it on.
      prefs.keepRunningInBackground = false;
      await Future<void>.delayed(const Duration(milliseconds: 300));
      for (final round in ['first', 'again']) {
        prefs.keepRunningInBackground = true;
        final up = await shown('$round on');
        expect(desktop.showsTrayIcon, isTrue);
        expect(up?['title'], matches(RegExp(r'^Standup · in 1[23]m$')));
        expect(up?['covered'], isTrue);

        expect(
          await controller.open(),
          isTrue,
          reason: '$round: ${controller.lastMiss?.name}',
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('menu-bar-meetings')), findsOneWidget);
        step('$round panel open');
        await Future<void>.delayed(const Duration(seconds: 1));

        prefs.keepRunningInBackground = false;
        await shown('$round off');
        expect(desktop.showsTrayIcon, isFalse);
        expect(controller.isOpen, isFalse);
      }
      expect(opened, isEmpty);
    },
    timeout: const Timeout(Duration(minutes: 5)),
  );
}

class _Memory extends LocalStore {
  _Memory() : super(fileName: 'menu-bar-again-integration.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;

  @override
  void putNow(String key, Object? value) => data[key] = value;
}

class _Relay extends ChangeNotifier {
  void poke() => notifyListeners();
}
