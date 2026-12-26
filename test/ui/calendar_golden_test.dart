import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/calendar/calendar_model.dart';
import 'package:kapy_notes/calendar/calendar_region.dart';
import 'package:kapy_notes/calendar/calendar_source.dart';
import 'package:kapy_notes/core/permissions.dart';
import 'package:kapy_notes/ui/calendar/calendar_memory.dart';
import 'package:kapy_notes/ui/calendar/calendar_panel.dart';
import 'package:kapy_notes/ui/calendar/calendar_sidebar.dart';
import 'package:kapy_notes/ui/calendar/phone_calendar.dart';
import 'package:material_ui/material_ui.dart';

import '../calendar/agenda_fixtures.dart';
import '../calendar/calendar_fakes.dart';
import '../test_fonts.dart';
import 'calendar_harness.dart';

void main() {
  setUpAll(loadTestFonts);

  Future<void> panel(
    WidgetTester tester,
    Brightness brightness,
    CalendarRegion region, {
    CalendarSource? source,
    CalendarPick? pick,
  }) async {
    final memory = memoryAt(calendarNow)..setPanelOpen(true);
    await pumpCalendar(
      tester,
      brightness: brightness,
      region: region,
      size: const Size(calendarPanelWidth, 900),
      CalendarPanel(
        window: memory,
        source: source,
        agenda: boardAgenda().agenda,
        day: calendarToday,
        actions: ActionLog().actions,
        now: () => calendarNow,
      ),
    );
    if (pick != null) {
      memory.pickInPanel(pick);
      await tester.pumpAndSettle();
    }
  }

  // As the boards draw them: dark on a Monday-first, 24-hour region, and
  // light on a Sunday-first, 12-hour one.
  for (final (brightness, region) in [
    (Brightness.dark, monday24),
    (Brightness.light, sunday12),
  ]) {
    final name = brightness.name;

    testWidgets('the panel, $name', (tester) async {
      await panel(
        tester,
        brightness,
        region,
        source: await boardSource(tester),
      );
      await expectLater(
        find.byType(CalendarPanel),
        matchesGoldenFile('goldens/calendar_panel_macos_$name.png'),
      );
    }, variant: onMac);

    testWidgets('a meeting\'s Details in the panel, $name', (tester) async {
      await panel(
        tester,
        brightness,
        region,
        source: await boardSource(tester),
        pick: MeetingPick(boardMeetings()[2]),
      );
      await expectLater(
        find.byType(CalendarPanel),
        matchesGoldenFile('goldens/calendar_panel_details_macos_$name.png'),
      );
    }, variant: onMac);

    testWidgets('the panel\'s first run, $name', (tester) async {
      final source = fakeSource(
        keychain: MemorySecureStore(),
        device: FakeDeviceCalendar(),
        providers: [
          testProvider(CalendarKind.google),
          testProvider(CalendarKind.outlook),
        ],
        now: () => calendarNow,
      );
      addTearDown(source.dispose);
      await panel(tester, brightness, region, source: source);
      await expectLater(
        find.byType(CalendarPanel),
        matchesGoldenFile('goldens/calendar_panel_first_run_macos_$name.png'),
      );
    }, variant: onMac);

    for (final view in CalendarView.values) {
      testWidgets('the page in ${view.name}, $name', (tester) async {
        await pumpCalendarPage(
          tester,
          source: await boardSource(tester),
          view: view,
          brightness: brightness,
          region: region,
        );
        await expectLater(
          find.byType(Row).first,
          matchesGoldenFile(
            'goldens/calendar_page_${view.name}_macos_$name.png',
          ),
        );
      }, variant: onMac);
    }

    testWidgets('a meeting\'s Details beside Day, $name', (tester) async {
      final (:memory, log: _, times: _) = await pumpCalendarPage(
        tester,
        source: await boardSource(tester),
        brightness: brightness,
        region: region,
      );
      memory.pickOnPage(MeetingPick(boardMeetings()[2]));
      await tester.pumpAndSettle();
      await expectLater(
        find.byType(Row).first,
        matchesGoldenFile('goldens/calendar_page_day_details_macos_$name.png'),
      );
    }, variant: onMac);

    testWidgets('the page with no calendar connected, $name', (tester) async {
      await pumpCalendarPage(tester, brightness: brightness, region: region);
      await expectLater(
        find.byType(Row).first,
        matchesGoldenFile(
          'goldens/calendar_page_not_connected_macos_$name.png',
        ),
      );
    }, variant: onMac);
    testWidgets('the phone\'s tab, $name', (tester) async {
      await pumpPhoneCalendar(
        tester,
        source: await boardSource(tester),
        brightness: brightness,
        region: region,
      );
      await expectLater(
        find.byType(PhoneCalendar),
        matchesGoldenFile('goldens/calendar_phone_$name.png'),
      );
    }, variant: onIPhone);

    testWidgets('the phone\'s month, $name', (tester) async {
      await pumpPhoneCalendar(
        tester,
        source: await boardSource(tester),
        brightness: brightness,
        region: region,
      );
      await tester.tap(find.byKey(const ValueKey('phone-calendar-month')));
      await tester.pumpAndSettle();
      await expectLater(
        find.byType(PhoneCalendar),
        matchesGoldenFile('goldens/calendar_phone_month_$name.png'),
      );
    }, variant: onIPhone);

    testWidgets('a meeting\'s Details as a phone\'s sheet, $name', (
      tester,
    ) async {
      await pumpPhoneCalendar(
        tester,
        source: await boardSource(tester),
        brightness: brightness,
        region: region,
      );
      await tester.tap(find.text('Pricing review with Arjun'));
      await tester.pumpAndSettle();
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/calendar_phone_details_$name.png'),
      );
    }, variant: onIPhone);
  }

  testWidgets('a phone\'s empty day, dark', (tester) async {
    await pumpPhoneCalendar(
      tester,
      source: await boardSource(tester),
      agenda: agendaOf(),
      day: DateTime(2026, 12, 20),
    );
    await expectLater(
      find.byType(PhoneCalendar),
      matchesGoldenFile('goldens/calendar_phone_empty_dark.png'),
    );
  }, variant: onIPhone);

  testWidgets('To plan as a phone\'s sheet, dark', (tester) async {
    await pumpPhoneCalendar(tester, source: await boardSource(tester));
    final row = find.byKey(const ValueKey('phone-calendar-to-plan-row'));
    await tester.scrollUntilVisible(
      row,
      200,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.tap(row);
    await tester.pumpAndSettle();
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/calendar_phone_to_plan_dark.png'),
    );
  }, variant: onIPhone);

  for (final (platform, kind, providers, brightness) in [
    (
      TargetPlatform.iOS,
      CalendarKind.apple,
      [CalendarKind.google, CalendarKind.outlook],
      Brightness.dark,
    ),
    (
      TargetPlatform.android,
      CalendarKind.android,
      [CalendarKind.outlook],
      Brightness.light,
    ),
  ]) {
    final phone = platform == TargetPlatform.iOS ? 'iphone' : 'android';
    testWidgets('the phone\'s first run, $phone, ${brightness.name}', (
      tester,
    ) async {
      final source = fakeSource(
        keychain: MemorySecureStore(),
        device: FakeDeviceCalendar(kind: kind),
        providers: [for (final kind in providers) testProvider(kind)],
        now: () => calendarNow,
      );
      addTearDown(source.dispose);
      await pumpPhoneCalendar(
        tester,
        source: source,
        brightness: brightness,
        region: brightness == Brightness.dark ? monday24 : sunday12,
      );
      await expectLater(
        find.byType(PhoneCalendar),
        matchesGoldenFile(
          'goldens/calendar_phone_first_run_${phone}_${brightness.name}.png',
        ),
      );
    }, variant: TargetPlatformVariant.only(platform));
  }

  // The device's own calendars beside the Calendar page on a tablet, under
  // its own name (KAP-981).
  for (final (name, platform, kind, screen, brightness) in [
    (
      'ipad',
      TargetPlatform.iOS,
      CalendarKind.apple,
      const Size(1180, 820),
      Brightness.dark,
    ),
    (
      'android_tablet',
      TargetPlatform.android,
      CalendarKind.android,
      const Size(1280, 800),
      Brightness.light,
    ),
  ]) {
    testWidgets('the sidebar on $name, ${brightness.name}', (tester) async {
      tester.view.display.size = screen;
      tester.view.display.devicePixelRatio = 1;
      addTearDown(tester.view.display.reset);
      final device =
          FakeDeviceCalendar(kind: kind, access: PermissionState.allowed)
            ..list = [
              CalendarInfo(
                kind: kind,
                accountId: deviceAccountId,
                id: 'home',
                name: 'Home',
                color: const Color(0xFF5FA071),
              ),
              CalendarInfo(
                kind: kind,
                accountId: deviceAccountId,
                id: 'family',
                name: 'Family',
                color: const Color(0xFFC9A447),
              ),
            ];
      final source = fakeSource(
        keychain: MemorySecureStore(),
        device: device,
        now: () => calendarNow,
      )..prefs.deviceCalendarsOn = true;
      addTearDown(source.dispose);
      await pumpCalendarPage(tester, source: source, brightness: brightness);
      expect(
        find.text(
          platform == TargetPlatform.iOS ? 'On this iPad' : 'On this tablet',
        ),
        findsOneWidget,
      );
      await expectLater(
        find.byType(CalendarSidebar),
        matchesGoldenFile(
          'goldens/calendar_sidebar_${name}_${brightness.name}.png',
        ),
      );
    }, variant: TargetPlatformVariant.only(platform));
  }
}
