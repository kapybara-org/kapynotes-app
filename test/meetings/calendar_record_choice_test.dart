import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/calendar/calendar_model.dart';
import 'package:kapy_notes/meetings/meeting_prefs.dart';
import 'package:kapy_notes/meetings/meeting_rules.dart';
import 'package:kapy_notes/ui/calendar/calendar_details.dart';
import 'package:kapy_notes/ui/calendar/calendar_memory.dart';
import 'package:kapy_notes/ui/calendar/calendar_parts.dart';
import 'package:material_ui/material_ui.dart';

import '../calendar/agenda_fixtures.dart';
import '../calendar/calendar_fakes.dart';
import '../test_fonts.dart';
import '../ui/calendar_harness.dart';

CalendarEvent _sync({DateTime? start, bool allDay = false}) {
  final at = start ?? DateTime(2026, 12, 10, 14);
  return CalendarEvent(
    kind: CalendarKind.google,
    accountId: 'a',
    calendarId: 'work',
    eventId: 'weekly-sync',
    occurrence: at,
    title: 'Weekly design sync',
    start: at,
    end: at.add(const Duration(minutes: 30)),
    allDay: allDay,
  );
}

void main() {
  setUpAll(loadTestFonts);

  late MeetingPrefs prefs;
  setUp(() => prefs = MeetingPrefs(MemoryLocalStore()));

  Future<void> details(
    WidgetTester tester,
    CalendarEvent event, {
    bool records = true,
  }) async {
    final log = ActionLog().actions;
    await pumpCalendar(
      tester,
      SizedBox(
        width: CalendarDetails.width,
        child: CalendarDetails(
          pick: MeetingPick(event),
          agenda: agendaOf(),
          events: [event],
          source: null,
          actions: CalendarActions(
            openNote: log.openNote,
            openTask: log.openTask,
            openInCalendar: log.openInCalendar,
            setDone: log.setDone,
            connect: log.connect,
            when: log.when,
            meetingPrefs: records ? prefs : null,
          ),
          now: calendarNow,
          back: 'Today',
          onBack: () {},
        ),
      ),
    );
  }

  final choice = find.byKey(const ValueKey('calendar-details-record'));

  Future<void> pick(WidgetTester tester, String value) async {
    await tester.tap(choice);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey('calendar-details-record-$value')));
    await tester.pumpAndSettle();
  }

  testWidgets('a meeting follows Settings until it chooses for itself', (
    tester,
  ) async {
    prefs.start = MeetingStart.never;
    await details(tester, _sync());
    expect(
      find.descendant(of: choice, matching: find.text('Won’t record')),
      findsOneWidget,
    );

    await tester.tap(choice);
    await tester.pumpAndSettle();
    expect(find.text('When the call starts'), findsOneWidget);
    expect(find.text('A short question first'), findsOneWidget);
    expect(find.text('Starts on its own'), findsOneWidget);
    expect(find.text('Record by itself'), findsOneWidget);
    expect(find.text('Nothing records'), findsOneWidget);
    await tester.tap(
      find.byKey(const ValueKey('calendar-details-record-record')),
    );
    await tester.pumpAndSettle();

    expect(prefs.meetingStart(meetingSeriesKeys(_sync())), MeetingStart.record);
    expect(
      find.descendant(of: choice, matching: find.text('Records by itself')),
      findsOneWidget,
    );
  }, variant: onMac);

  testWidgets('every time a repeating meeting comes round keeps its choice', (
    tester,
  ) async {
    await details(tester, _sync());
    await pick(tester, 'record');
    await details(tester, _sync(start: DateTime(2026, 12, 17, 14)));
    expect(
      find.descendant(of: choice, matching: find.text('Records by itself')),
      findsOneWidget,
    );
  }, variant: onMac);

  testWidgets('choosing what Settings says goes back to following it', (
    tester,
  ) async {
    await details(tester, _sync());
    await pick(tester, 'never');
    expect(prefs.meetingStart(meetingSeriesKeys(_sync())), MeetingStart.never);
    await pick(tester, 'ask');
    expect(prefs.meetingStart(meetingSeriesKeys(_sync())), isNull);
    prefs.start = MeetingStart.record;
    await tester.pump();
    expect(
      find.descendant(of: choice, matching: find.text('Records by itself')),
      findsOneWidget,
    );
  }, variant: onMac);

  testWidgets('nothing to choose where nothing records, or all day', (
    tester,
  ) async {
    await details(tester, _sync(), records: false);
    expect(choice, findsNothing);
    await details(tester, _sync(allDay: true));
    expect(choice, findsNothing);
  }, variant: onMac);
}
