import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/calendar/calendar_agenda.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/region_time.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/ui/calendar/calendar_when.dart';
import 'package:kapy_notes/ui/reminders/when_picker.dart';
import 'package:kapy_notes/ui/reminders/when_route.dart'
    show NotAdded, noteDayCapMessage;
import 'package:material_ui/material_ui.dart';

import '../calendar/agenda_fixtures.dart';
import '../calendar/calendar_fakes.dart';
import '../test_fonts.dart';

void main() {
  setUpAll(loadTestFonts);
  final today = DateTime(2026, 12, 10);
  final call = agendaNote(
    'call',
    'Call with Arjun\n☐ Send the deck',
    DateTime(2026, 12, 9, 15),
  );
  final deck = agendaItem(call, 'Send the deck');

  late FakeCalendarTimes times;
  late List<WhenChoice> added;
  late NotAdded? why;
  late int limits;

  Future<void> open(WidgetTester tester, CalendarWhenFor request) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
    RegionTime.current.value = const RegionTime(use24Hour: true);
    addTearDown(() {
      AppPlatform.debugTargetPlatformOverride = null;
      RegionTime.current.value = const RegionTime();
    });
    await tester.binding.setSurfaceSize(const Size(1000, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final when = calendarWhen(
      times: times,
      noteLimit: () => limits++,
      now: () => DateTime(2026, 12, 10, 9),
      add: (choice) async {
        added.add(choice);
        return (id: why == null ? 'made' : null, why: why);
      },
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.dark(),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => when(context, request),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
  }

  Future<void> save(WidgetTester tester) async {
    await tester.tap(find.byKey(const ValueKey('when-save')));
    await tester.pumpAndSettle();
  }

  setUp(() {
    times = FakeCalendarTimes();
    added = [];
    why = null;
    limits = 0;
  });

  testWidgets("a task's time is saved through the calendar's times", (
    tester,
  ) async {
    await open(tester, WhenForTask(AgendaTask(deck, time: null, done: false)));
    await tester.tap(find.byKey(const ValueKey('when-time-900')));
    await save(tester);
    expect(times.taskWrites.single, (
      'Send the deck',
      (day: today, minute: 900, alert: true),
    ));
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets("a note's time is changed, and removed with Undo", (
    tester,
  ) async {
    final at = (day: today, minute: 960, alert: false);
    times.notes['call'] = at;
    await open(tester, WhenForNote(AgendaNote(call, day: today, time: at)));
    await tester.tap(find.byKey(const ValueKey('when-remove')));
    await tester.pumpAndSettle();
    expect(times.noteWrites.single, ('call', today, null));
    expect(find.text('Time removed'), findsOneWidget);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(times.noteWrites.last, ('call', today, at));
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets("a note the account has no room for says so", (tester) async {
    times.keeps = false;
    await open(tester, WhenForNote(AgendaNote(call, day: today, time: null)));
    await tester.tap(find.byKey(const ValueKey('when-time-900')));
    await save(tester);
    expect(find.text(noteDayCapMessage), findsOneWidget);
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('an empty hour adds what When chose, at that hour', (
    tester,
  ) async {
    await open(tester, WhenForNew(today, 13 * 60));
    await tester.enterText(
      find.descendant(
        of: find.byKey(const ValueKey('when-title')),
        matching: find.byType(TextField),
      ),
      'Plan the offsite',
    );
    await tester.tap(find.byKey(const ValueKey('when-add-note')));
    await tester.pump();
    await save(tester);
    expect(added.single, (
      kind: WhenFor.note,
      day: today,
      minute: 13 * 60,
      alert: true,
      title: 'Plan the offsite',
      repeat: null,
    ));
    expect(find.text(noteDayCapMessage), findsNothing);
  });

  testWidgets('a note an empty hour could not make says why', (tester) async {
    why = NotAdded.dayLimit;
    await open(tester, WhenForNew(today, 13 * 60));
    await tester.enterText(
      find.descendant(
        of: find.byKey(const ValueKey('when-title')),
        matching: find.byType(TextField),
      ),
      'Plan the offsite',
    );
    await tester.tap(find.byKey(const ValueKey('when-add-note')));
    await tester.pump();
    await save(tester);
    expect(find.text(noteDayCapMessage), findsOneWidget);
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('a note past the free plan\'s limit says so as New note does, '
      'and nothing else', (tester) async {
    why = NotAdded.noteLimit;
    await open(tester, WhenForNew(today, 13 * 60));
    await tester.enterText(
      find.descendant(
        of: find.byKey(const ValueKey('when-title')),
        matching: find.byType(TextField),
      ),
      'Plan the offsite',
    );
    await tester.tap(find.byKey(const ValueKey('when-add-note')));
    await tester.pump();
    await save(tester);
    expect(limits, 1);
    expect(find.text(noteDayCapMessage), findsNothing);
  });
}
