import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/calendar/calendar_model.dart';
import 'package:kapy_notes/calendar/calendar_source.dart';
import 'package:kapy_notes/ui/calendar/calendar_memory.dart';
import 'package:kapy_notes/ui/calendar/calendar_panel.dart';
import 'package:material_ui/material_ui.dart';

import '../calendar/calendar_fakes.dart';
import '../test_fonts.dart';
import 'calendar_harness.dart';

void main() {
  setUpAll(loadTestFonts);

  Future<void> panel(
    WidgetTester tester,
    Brightness brightness, {
    CalendarSource? source,
    CalendarPick? pick,
  }) async {
    final memory = memoryAt(calendarNow)..setPanelOpen(true);
    await pumpCalendar(
      tester,
      brightness: brightness,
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

  for (final brightness in Brightness.values) {
    final name = brightness.name;

    testWidgets('the panel, $name', (tester) async {
      await panel(tester, brightness, source: await boardSource(tester));
      await expectLater(
        find.byType(CalendarPanel),
        matchesGoldenFile('goldens/calendar_panel_macos_$name.png'),
      );
    }, variant: onMac);

    testWidgets('a meeting\'s Details in the panel, $name', (tester) async {
      await panel(
        tester,
        brightness,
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
        apple: FakeAppleCalendar(),
        providers: [
          testProvider(CalendarKind.google),
          testProvider(CalendarKind.outlook),
        ],
        now: () => calendarNow,
      );
      addTearDown(source.dispose);
      await panel(tester, brightness, source: source);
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
      );
      memory.pickOnPage(MeetingPick(boardMeetings()[2]));
      await tester.pumpAndSettle();
      await expectLater(
        find.byType(Row).first,
        matchesGoldenFile('goldens/calendar_page_day_details_macos_$name.png'),
      );
    }, variant: onMac);

    testWidgets('the page with no calendar connected, $name', (tester) async {
      await pumpCalendarPage(tester, brightness: brightness);
      await expectLater(
        find.byType(Row).first,
        matchesGoldenFile(
          'goldens/calendar_page_not_connected_macos_$name.png',
        ),
      );
    }, variant: onMac);
  }
}
