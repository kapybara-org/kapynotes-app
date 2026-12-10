import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/calendar/calendar_agenda.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/region_time.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/ui/calendar/calendar_when.dart';
import 'package:kapy_notes/ui/reminders/when_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../calendar/agenda_fixtures.dart';
import '../calendar/calendar_fakes.dart';
import 'calendar_harness.dart';

/// The calendar's door to KAPY-116's When: a task's and a note's time set,
/// changed and removed through the calendar's times, and Add from an empty
/// hour or + making something new.
void main() {
  Finder key(String name) => find.byKey(ValueKey(name));

  final call = agendaNote('call', 'Call with Arjun', calendarNow);
  final deck = AgendaTask(
    agendaItem(call, 'Send the deck'),
    time: null,
    done: false,
  );
  final timedDeck = AgendaTask(
    agendaItem(call, 'Send the deck'),
    time: (day: calendarToday, minute: 720, alert: true),
    done: false,
  );
  final note = AgendaNote(call, day: calendarToday, time: null);

  late FakeCalendarTimes times;
  late List<WhenChoice> added;
  late bool adds;

  Future<void> open(WidgetTester tester, CalendarWhenFor request) async {
    await tester.tap(find.text('Open When'));
    await tester.pumpAndSettle();
  }

  Future<void> pump(
    WidgetTester tester,
    CalendarWhenFor request, {
    bool phone = false,
  }) async {
    times = FakeCalendarTimes();
    added = [];
    adds = true;
    AppPlatform.debugTargetPlatformOverride = defaultTargetPlatform;
    RegionTime.current.value = const RegionTime(
      firstWeekday: DateTime.monday,
      use24Hour: true,
    );
    addTearDown(() {
      AppPlatform.debugTargetPlatformOverride = null;
      RegionTime.current.value = const RegionTime();
    });
    tester.view.physicalSize = phone
        ? const Size(393, 852)
        : const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.dark(),
        home: Scaffold(
          body: Center(
            child: Builder(
              builder: (context) => TextButton(
                onPressed: () => unawaited(
                  openCalendarWhen(
                    context,
                    request,
                    times: times,
                    now: () => calendarNow,
                    add: (choice) async {
                      added.add(choice);
                      return adds;
                    },
                  ),
                ),
                child: const Text('Open When'),
              ),
            ),
          ),
        ),
      ),
    );
    await open(tester, request);
  }

  group('on a computer', () {
    testWidgets("a task's time is set through the calendar's times, its "
        'alert with it', (tester) async {
      await pump(tester, WhenForTask(deck));
      expect(key('when-popover'), findsOneWidget);
      await tester.tap(key('when-time-900'));
      await tester.pump();
      await tester.tap(key('when-save'));
      await tester.pumpAndSettle();
      expect(times.taskWrites, [
        ('Send the deck', (day: calendarToday, minute: 900, alert: true)),
      ]);
    }, variant: onMac);

    testWidgets("Remove takes a task's time away, and Undo puts it back", (
      tester,
    ) async {
      await pump(tester, WhenForTask(timedDeck));
      await tester.tap(key('when-remove'));
      await tester.pumpAndSettle();
      expect(times.taskWrites, [('Send the deck', null)]);
      expect(find.text('Reminder removed'), findsOneWidget);
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(times.taskWrites.last, (
        'Send the deck',
        (day: calendarToday, minute: 720, alert: true),
      ));
    }, variant: onMac);

    testWidgets("a note's time goes on the day picked; a note that can't "
        'keep one says why', (tester) async {
      await pump(tester, WhenForNote(note));
      await tester.tap(key('when-remind'));
      await tester.pump();
      await tester.tap(key('when-time-720'));
      await tester.pump();
      await tester.tap(key('when-save'));
      await tester.pumpAndSettle();
      expect(times.noteWrites, [
        (
          'call',
          calendarToday,
          (day: calendarToday, minute: 720, alert: false),
        ),
      ]);

      times.keeps = false;
      await open(tester, WhenForNote(note));
      await tester.tap(key('when-time-900'));
      await tester.pump();
      await tester.tap(key('when-save'));
      await tester.pumpAndSettle();
      expect(times.noteWrites, hasLength(2));
      expect(find.textContaining("Couldn't give this note a time"), findsOne);
    }, variant: onMac);

    testWidgets('an empty hour adds a task named there, and Add waits for a '
        'name', (tester) async {
      await pump(tester, WhenForNew(calendarToday, 15 * 60));
      expect(key('when-title'), findsOneWidget);
      expect(find.text('Add today at 15:00'), findsOneWidget);
      await tester.tap(key('when-save'));
      await tester.pumpAndSettle();
      expect(added, isEmpty);
      await tester.enterText(key('when-title'), 'Call the bank');
      await tester.pump();
      await tester.tap(key('when-save'));
      await tester.pumpAndSettle();
      expect(added, [
        (
          kind: WhenFor.task,
          day: calendarToday,
          minute: 900,
          alert: true,
          title: 'Call the bank',
        ),
      ]);
      expect(find.textContaining('Reminder set for'), findsOneWidget);
    }, variant: onMac);

    testWidgets('Note makes a note instead', (tester) async {
      await pump(tester, WhenForNew(calendarToday, 15 * 60));
      await tester.tap(key('when-add-note'));
      await tester.pump();
      await tester.enterText(key('when-title'), 'Pricing ideas');
      await tester.pump();
      await tester.tap(key('when-save'));
      await tester.pumpAndSettle();
      expect(added.single.kind, WhenFor.note);
      expect(added.single.title, 'Pricing ideas');
      expect(added.single.minute, 900);
    }, variant: onMac);

    testWidgets('something that can\'t be added says so', (tester) async {
      await pump(tester, WhenForNew(calendarToday, 15 * 60));
      adds = false;
      await tester.enterText(key('when-title'), 'Call the bank');
      await tester.pump();
      await tester.tap(key('when-save'));
      await tester.pumpAndSettle();
      expect(added, hasLength(1));
      expect(find.text("Couldn't add it here."), findsOneWidget);
    }, variant: onMac);

    testWidgets('Escape cancels When and changes nothing', (tester) async {
      await pump(tester, WhenForTask(timedDeck));
      await tester.tap(key('when-time-900'));
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(key('when-popover'), findsNothing);
      expect(times.taskWrites, isEmpty);
      expect(times.noteWrites, isEmpty);
      expect(added, isEmpty);
    }, variant: onMac);
  });

  group('on a phone', () {
    testWidgets('When is a sheet, and closing it changes nothing', (
      tester,
    ) async {
      await pump(tester, WhenForTask(deck), phone: true);
      expect(key('when-sheet'), findsOneWidget);
      await tester.tap(key('when-time-900'));
      await tester.pump();
      Navigator.of(tester.element(key('when-sheet'))).pop();
      await tester.pumpAndSettle();
      expect(key('when-sheet'), findsNothing);
      expect(times.taskWrites, isEmpty);
    }, variant: onPhones);

    testWidgets('+ on Calendar adds with a name', (tester) async {
      await pump(tester, WhenForNew(calendarToday, 11 * 60), phone: true);
      await tester.enterText(key('when-title'), 'Call the bank');
      await tester.pump();
      await tester.tap(key('when-save'));
      await tester.pumpAndSettle();
      expect(added.single.kind, WhenFor.task);
      expect(added.single.title, 'Call the bank');
      expect(added.single.minute, 11 * 60);
    }, variant: onPhones);
  });
}
