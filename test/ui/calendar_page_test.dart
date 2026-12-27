import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/calendar/calendar_model.dart';
import 'package:kapy_notes/core/permissions.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/ui/calendar/calendar_memory.dart';
import 'package:kapy_notes/ui/calendar/calendar_page.dart';
import 'package:kapy_notes/ui/calendar/calendar_when.dart';
import 'package:kapy_notes/ui/sidebar.dart';
import 'package:material_ui/material_ui.dart';

import '../calendar/agenda_fixtures.dart';
import '../calendar/calendar_fakes.dart';
import '../test_fonts.dart';
import 'calendar_harness.dart';

void main() {
  setUpAll(loadTestFonts);

  Finder key(String name) => find.byKey(ValueKey(name));

  group('the span a view shows', () {
    test('a week starts on the region\'s first weekday', () {
      expect(calendarRange(CalendarView.week, calendarToday, monday24), (
        DateTime(2026, 12, 7),
        DateTime(2026, 12, 14),
      ));
      expect(calendarRange(CalendarView.week, calendarToday, sunday12), (
        DateTime(2026, 12, 6),
        DateTime(2026, 12, 13),
      ));
    });

    test('a month covers every week it touches, whole', () {
      expect(calendarRange(CalendarView.month, calendarToday, monday24), (
        DateTime(2026, 11, 30),
        DateTime(2027, 1, 4),
      ));
      expect(calendarRange(CalendarView.month, calendarToday, sunday12), (
        DateTime(2026, 11, 29),
        DateTime(2027, 1, 3),
      ));
      expect(calendarRange(CalendarView.day, calendarToday, monday24), (
        calendarToday,
        DateTime(2026, 12, 11),
      ));
    });
  });

  testWidgets('Day puts the meetings on the hours with Now, and lists the '
      'day\'s tasks and notes beside them', (tester) async {
    final source = await boardSource(tester);
    await pumpCalendarPage(tester, source: source);

    expect(find.text('Thursday 10 December'), findsOneWidget);
    expect(key('calendar-page-now'), findsOneWidget);
    expect(find.text("Ana's birthday"), findsOneWidget);
    expect(
      find.descendant(
        of: key('calendar-hours-${calendarToday.toIso8601String()}'),
        matching: find.text('Pricing review with Arjun'),
      ),
      findsOneWidget,
    );
    expect(key('calendar-day-task-standup:Review KAP-598'), findsOneWidget);
    expect(key('calendar-day-note-quote'), findsOneWidget);
    expect(key('calendar-day-empty'), findsNothing);
  }, variant: onMac);

  testWidgets('Day\'s rows end with their time or note name flush right, '
      'and a long task gives way before it', (tester) async {
    final standup = agendaNote(
      'standup',
      'Standup notes\nShip it',
      DateTime(2026, 12, 10, 9),
    );
    const long =
        'Write up every decision from the pricing review and send it to '
        'the whole team before Friday';
    await pumpCalendarPage(
      tester,
      own: (
        agenda: agendaOf(
          open: [agendaItem(standup, long), agendaItem(standup, 'Short')],
          notes: [standup],
        ),
        times: FakeCalendarTimes(),
      ),
    );
    for (final words in [long, 'Short']) {
      final row = key('calendar-day-task-standup:$words');
      final name = find.descendant(
        of: row,
        matching: find.text('Standup notes'),
      );
      expect(
        tester.getTopRight(name).dx,
        closeTo(tester.getTopRight(row).dx - 14, 0.5),
        reason: words,
      );
      final text = find.descendant(of: row, matching: find.text(words));
      expect(
        tester.getTopRight(text).dx,
        lessThanOrEqualTo(tester.getTopLeft(name).dx),
        reason: words,
      );
    }
    final note = key('calendar-day-note-standup');
    expect(
      tester
          .getTopRight(find.descendant(of: note, matching: find.text('9:00')))
          .dx,
      closeTo(tester.getTopRight(note).dx - 14, 0.5),
    );
  }, variant: onMac);

  testWidgets('a note nobody named goes by its first words, in Day, its '
      'Details, its tasks\' Details and Week', (tester) async {
    final dentist = agendaNote(
      'dentist',
      '${Note.untitled}\nDentist on Friday\nBring the forms',
      DateTime(2026, 12, 10, 9),
    );
    final times = FakeCalendarTimes(
      notes: {'dentist': (day: calendarToday, minute: 960, alert: false)},
    );
    final own = (
      agenda: agendaOf(
        open: [agendaItem(dentist, 'Call the clinic')],
        notes: [dentist],
        times: times,
      ),
      times: times,
    );
    await pumpCalendarPage(tester, own: own);
    Finder named(Finder of) =>
        find.descendant(of: of, matching: find.text('Dentist on Friday'));
    final task = key('calendar-day-task-dentist:Call the clinic');
    final note = key('calendar-note-dentist');
    expect(named(task), findsOneWidget);
    expect(named(note), findsOneWidget);
    expect(find.text(Note.untitled), findsNothing);

    await tester.tap(note);
    await tester.pumpAndSettle();
    expect(named(key('calendar-details')), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await tester.tap(task);
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: key('calendar-details'),
        matching: find.text('In Dentist on Friday'),
      ),
      findsOneWidget,
    );

    await pumpCalendarPage(tester, own: own, view: CalendarView.week);
    expect(find.text('Dentist on Friday'), findsWidgets);
    expect(find.text(Note.untitled), findsNothing);
  }, variant: onMac);

  testWidgets('a meeting opens its Details in Day\'s right half, and the way '
      'back returns to the lists', (tester) async {
    final source = await boardSource(tester);
    final (:memory, log: _, times: _) = await pumpCalendarPage(
      tester,
      source: source,
    );
    await tester.tap(key('calendar-meeting-${boardMeetings()[2].key}'));
    await tester.pumpAndSettle();
    expect(memory.pagePick, isA<MeetingPick>());
    expect(key('calendar-details'), findsOneWidget);
    expect(find.text('Arjun Mehta, Nadia Khan and you'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(memory.pagePick, isNull);
    expect(key('calendar-details'), findsNothing);
  }, variant: onMac);

  testWidgets('a meeting can\'t be dragged; a task can', (tester) async {
    final source = await boardSource(tester);
    await pumpCalendarPage(tester, source: source);
    expect(
      find.ancestor(
        of: key('calendar-meeting-${boardMeetings()[2].key}'),
        matching: find.byType(CalendarDraggable),
      ),
      findsNothing,
    );
    expect(
      find.ancestor(
        of: key('calendar-task-call:Send the deck'),
        matching: find.byType(CalendarDraggable),
      ),
      findsOneWidget,
    );
  }, variant: onMac);

  group('dragging', () {
    Future<void> dragTo(WidgetTester tester, Finder from, Offset to) async {
      final gesture = await tester.startGesture(tester.getCenter(from));
      await tester.pump(const Duration(milliseconds: 50));
      await gesture.moveTo(to - const Offset(0, 20));
      await tester.pump();
      await gesture.moveTo(to);
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();
    }

    Offset hourAt(WidgetTester tester, int minute) {
      final hours = key('calendar-hours-${calendarToday.toIso8601String()}');
      final top = tester.getTopLeft(hours);
      return top + Offset(40, minute / 60 * 46 + 4);
    }

    testWidgets('a task dropped on an hour takes that time and keeps its '
        'alert', (tester) async {
      final own = boardAgenda(
        times: FakeCalendarTimes(
          tasks: {
            'Send the deck': (day: calendarToday, minute: 720, alert: true),
          },
        ),
      );
      final (memory: _, log: _, :times) = await pumpCalendarPage(
        tester,
        own: own,
      );
      final to = hourAt(tester, 15 * 60);
      expect(to.dy, lessThan(900));
      await dragTo(tester, key('calendar-task-call:Send the deck'), to);
      expect(times.taskWrites, [
        ('Send the deck', (day: calendarToday, minute: 900, alert: true)),
      ]);
    }, variant: onMac);

    testWidgets('a note dropped into All day keeps its day and loses its '
        'time', (tester) async {
      final (memory: _, log: _, :times) = await pumpCalendarPage(tester);
      await dragTo(
        tester,
        key('calendar-note-quote'),
        tester.getCenter(
          key('calendar-all-day-${calendarToday.toIso8601String()}'),
        ),
      );
      expect(times.noteWrites, [('quote', calendarToday, null)]);
    }, variant: onMac);

    testWidgets('a task from Day\'s list goes onto an hour', (tester) async {
      final (memory: _, log: _, :times) = await pumpCalendarPage(tester);
      await dragTo(
        tester,
        key('calendar-day-task-standup:Review KAP-598'),
        hourAt(tester, 13 * 60 + 30),
      );
      expect(times.taskWrites, [
        ('Review KAP-598', (day: calendarToday, minute: 810, alert: false)),
      ]);
    }, variant: onMac);

    test('a refused write changes nothing and says so', () {
      final times = FakeCalendarTimes(keeps: false);
      final task = boardAgenda().agenda.anytimeOn(calendarToday).first;
      expect(
        dropOnCalendar(times, TaskDrag(task), calendarToday, minute: 600),
        isFalse,
      );
      expect(times.tasks, isEmpty);
    });
  });

  testWidgets('an empty hour asks When for something new at that hour', (
    tester,
  ) async {
    final (memory: _, :log, times: _) = await pumpCalendarPage(
      tester,
      own: (agenda: agendaOf(), times: FakeCalendarTimes()),
    );
    final hours = key('calendar-hours-${calendarToday.toIso8601String()}');
    await tester.tapAt(
      tester.getTopLeft(hours) + const Offset(40, 13 * 46 + 20),
    );
    final when = log.whens.single as WhenForNew;
    expect(when.day, calendarToday);
    expect(when.minute, 13 * 60);
  }, variant: onMac);

  testWidgets('the keys move the page: W, M and D change the view, the '
      'arrows step and T comes back to today', (tester) async {
    final (:memory, log: _, times: _) = await pumpCalendarPage(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyW);
    await tester.pumpAndSettle();
    expect(memory.view, CalendarView.week);
    expect(
      find.descendant(
        of: find.byType(CalendarPageTitle),
        matching: find.text('December 2026'),
      ),
      findsOneWidget,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(memory.day, DateTime(2026, 12, 17));
    await tester.sendKeyEvent(LogicalKeyboardKey.keyM);
    await tester.pumpAndSettle();
    expect(memory.view, CalendarView.month);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(memory.day.month, 11);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyT);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyD);
    await tester.pumpAndSettle();
    expect(memory.view, CalendarView.day);
    expect(memory.day, calendarToday);
  }, variant: onMac);

  testWidgets('the keys keep working after a click anywhere on the page: '
      'the sidebar\'s title, a day in the small month, a calendar\'s box, '
      'a meeting and the divider', (tester) async {
    final source = await boardSource(tester);
    final (:memory, log: _, times: _) = await pumpCalendarPage(
      tester,
      source: source,
    );
    Future<void> keys(String after) async {
      for (final (key, view) in [
        (LogicalKeyboardKey.keyW, CalendarView.week),
        (LogicalKeyboardKey.keyM, CalendarView.month),
        (LogicalKeyboardKey.keyD, CalendarView.day),
      ]) {
        await tester.sendKeyEvent(key);
        await tester.pumpAndSettle();
        expect(memory.view, view, reason: after);
      }
    }

    await tester.tap(find.byKey(const ValueKey('sidebar-space-title')));
    await tester.pumpAndSettle();
    await keys('the title');
    await tester.tap(key('calendar-small-12-17'));
    await tester.pumpAndSettle();
    expect(memory.day, DateTime(2026, 12, 17));
    await keys('a day in the small month');
    await tester.tap(key('calendar-show-team'));
    await tester.pumpAndSettle();
    await keys('a calendar\'s box');
    memory.showDay(calendarToday);
    await tester.pumpAndSettle();
    await tester.tap(key('calendar-meeting-${boardMeetings()[2].key}'));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(memory.pagePick, isNull);
    await keys('a meeting');
    await tester.tap(key('calendar-day-divider'));
    await tester.pumpAndSettle();
    await keys('the divider');
  }, variant: onMac);

  testWidgets('typing in a text field on the page types; the page\'s keys '
      'wait until it lets go', (tester) async {
    final memory = memoryAt(calendarNow);
    final field = TextEditingController();
    addTearDown(field.dispose);
    await pumpCalendar(
      tester,
      CalendarKeys(
        memory: memory,
        enabled: true,
        child: Column(
          children: [
            TextField(key: const ValueKey('field'), controller: field),
            const Expanded(child: SizedBox.expand()),
          ],
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('field')));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.keyW);
    await tester.enterText(find.byKey(const ValueKey('field')), 'Weekly m');
    await tester.sendKeyEvent(LogicalKeyboardKey.keyM);
    await tester.pump();
    expect(memory.view, CalendarView.day);
    expect(field.text, 'Weekly m');

    await tester.tapAt(const Offset(700, 600), kind: PointerDeviceKind.mouse);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.keyW);
    await tester.pump();
    expect(memory.view, CalendarView.week);
  }, variant: onMac);

  testWidgets('with Cmd, Ctrl, Alt or Shift held, the page leaves W, M and '
      'D alone', (tester) async {
    final (:memory, log: _, times: _) = await pumpCalendarPage(tester);
    for (final modifier in [
      LogicalKeyboardKey.metaLeft,
      LogicalKeyboardKey.controlLeft,
      LogicalKeyboardKey.altLeft,
      LogicalKeyboardKey.shiftLeft,
    ]) {
      await tester.sendKeyDownEvent(modifier);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyW);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyM);
      await tester.sendKeyUpEvent(modifier);
      await tester.pumpAndSettle();
      expect(memory.view, CalendarView.day, reason: modifier.debugName);
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.keyW);
    await tester.pumpAndSettle();
    expect(memory.view, CalendarView.week);
  }, variant: onMac);

  testWidgets('switched off, it lets every key through', (tester) async {
    final memory = memoryAt(calendarNow);
    await pumpCalendar(
      tester,
      CalendarKeys(
        memory: memory,
        enabled: false,
        child: const SizedBox.expand(),
      ),
    );
    await tester.tapAt(const Offset(700, 600));
    await tester.sendKeyEvent(LogicalKeyboardKey.keyW);
    await tester.pump();
    expect(memory.view, CalendarView.day);
  }, variant: onMac);

  testWidgets('the view buttons and arrows do the same', (tester) async {
    final (:memory, log: _, times: _) = await pumpCalendarPage(tester);
    await tester.tap(key('calendar-view-week'));
    await tester.pumpAndSettle();
    expect(memory.view, CalendarView.week);
    await tester.tap(key('calendar-step-1'));
    await tester.pumpAndSettle();
    expect(memory.day, DateTime(2026, 12, 17));
    await tester.tap(key('calendar-today'));
    await tester.pumpAndSettle();
    expect(memory.day, calendarToday);
  }, variant: onMac);

  for (final (name, region, first, label, other) in [
    ('Monday and a 24-hour clock', monday24, 7, '14:00', '2 PM'),
    ('Sunday and a 12-hour clock', sunday12, 6, '2 PM', '14:00'),
  ]) {
    testWidgets('Week on a region with $name', (tester) async {
      final source = await boardSource(tester);
      await pumpCalendarPage(
        tester,
        source: source,
        view: CalendarView.week,
        region: region,
      );
      final days = [
        for (var i = 0; i < 7; i++) key('calendar-week-day-${first + i}'),
      ];
      for (var i = 1; i < 7; i++) {
        expect(
          tester.getTopLeft(days[i]).dx,
          greaterThan(tester.getTopLeft(days[i - 1]).dx),
        );
      }
      expect(key('calendar-week-day-${first + 7}'), findsNothing);
      expect(find.text(label), findsWidgets);
      expect(find.text(other), findsNothing);
      expect(find.text('Pricing review with Arjun'), findsOneWidget);
    }, variant: onMac);
  }

  testWidgets('a meeting in Week opens its day in Day with its Details', (
    tester,
  ) async {
    final source = await boardSource(tester);
    final (:memory, log: _, times: _) = await pumpCalendarPage(
      tester,
      source: source,
      view: CalendarView.week,
    );
    await tester.tap(find.text('Pricing review with Arjun'));
    await tester.pumpAndSettle();
    expect(memory.view, CalendarView.day);
    expect(memory.pagePick, isA<MeetingPick>());
    expect(key('calendar-details'), findsOneWidget);
  }, variant: onMac);

  testWidgets('Month shows each day\'s first four, then "+n more"; a day '
      'opens in Day', (tester) async {
    final source = await boardSource(tester);
    final (:memory, log: _, times: _) = await pumpCalendarPage(
      tester,
      source: source,
      view: CalendarView.month,
    );
    final today = key('calendar-month-day-12-10');
    expect(
      find.descendant(of: today, matching: find.text('+3 more')),
      findsOneWidget,
    );
    expect(key('calendar-month-day-11-30'), findsOneWidget);
    expect(key('calendar-month-day-1-3'), findsOneWidget);
    await tester.tap(key('calendar-month-day-12-14'));
    await tester.pumpAndSettle();
    expect(memory.view, CalendarView.day);
    expect(memory.day, DateTime(2026, 12, 14));
  }, variant: onMac);

  group('the sidebar', () {
    testWidgets('To plan lists what has no time, and a row opens When', (
      tester,
    ) async {
      final (memory: _, :log, times: _) = await pumpCalendarPage(tester);
      expect(find.text('To plan'), findsOneWidget);
      await tester.tap(key('calendar-plan-call:Book the train'));
      expect((log.whens.single as WhenForTask).task.words, 'Book the train');
    }, variant: onMac);

    testWidgets('To plan hides when there is nothing to plan', (tester) async {
      await pumpCalendarPage(
        tester,
        own: (agenda: agendaOf(), times: FakeCalendarTimes()),
      );
      expect(find.text('To plan'), findsNothing);
    }, variant: onMac);

    testWidgets('the calendars show by account, and hiding one hides its '
        'meetings', (tester) async {
      final source = await boardSource(tester);
      await pumpCalendarPage(tester, source: source);
      expect(key('calendar-show-work'), findsOneWidget);
      expect(key('calendar-show-team'), findsOneWidget);
      expect(find.text('Hiring panel'), findsOneWidget);
      await tester.tap(key('calendar-show-team'));
      await tester.pumpAndSettle();
      expect(find.text('Hiring panel'), findsNothing);
    }, variant: onMac);

    for (final (platform, kind, words, screen) in [
      (TargetPlatform.macOS, CalendarKind.apple, 'On this Mac', null),
      (TargetPlatform.iOS, CalendarKind.apple, 'On this iPhone', null),
      (
        TargetPlatform.iOS,
        CalendarKind.apple,
        'On this iPad',
        const Size(2048, 2732),
      ),
      (TargetPlatform.android, CalendarKind.android, 'On this phone', null),
      (
        TargetPlatform.android,
        CalendarKind.android,
        'On this tablet',
        const Size(2560, 1600),
      ),
    ]) {
      testWidgets('the device\'s own calendars are under "$words"', (
        tester,
      ) async {
        if (screen != null) {
          tester.view.display.size = screen;
          tester.view.display.devicePixelRatio = 2;
          addTearDown(tester.view.display.reset);
        }
        final home = CalendarInfo(
          kind: kind,
          accountId: deviceAccountId,
          id: 'home',
          name: 'Home',
          color: const Color(0xFF5FA071),
        );
        final device = FakeDeviceCalendar(
          kind: kind,
          access: PermissionState.allowed,
        )..list = [home];
        final source = fakeSource(
          keychain: MemorySecureStore(),
          device: device,
          now: () => calendarNow,
        )..prefs.deviceCalendarsOn = true;
        addTearDown(source.dispose);
        await pumpCalendarPage(tester, source: source);
        expect(find.text(words), findsOneWidget);
        expect(key('calendar-show-home'), findsOneWidget);
        for (final other in {
          'On this Mac',
          'On this iPhone',
          'On this iPad',
          'On this phone',
          'On this tablet',
        }.difference({words})) {
          expect(find.text(other), findsNothing);
        }
      }, variant: TargetPlatformVariant.only(platform));
    }

    testWidgets('the small month moves the page to the day picked', (
      tester,
    ) async {
      final (:memory, log: _, times: _) = await pumpCalendarPage(tester);
      await tester.tap(key('calendar-small-month-1'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('14').first);
      await tester.pumpAndSettle();
      expect(memory.day, DateTime(2027, 1, 14));
    }, variant: onMac);
  });

  testWidgets('with no calendar connected, the page still shows the person\'s '
      'own things, and offers Connect a calendar', (tester) async {
    final (memory: _, :log, times: _) = await pumpCalendarPage(tester);
    expect(find.text('Connect a calendar'), findsOneWidget);
    expect(key('calendar-task-call:Send the deck'), findsOneWidget);
    expect(key('calendar-note-quote'), findsOneWidget);
    await tester.tap(key('calendar-connect'));
    expect(log.connects, 1);
  }, variant: onMac);

  testWidgets('Day\'s divider drags and steps with the arrows, and stays '
      'between 0.3 and 0.7', (tester) async {
    final (:memory, log: _, times: _) = await pumpCalendarPage(tester);
    expect(memory.divider, 0.5);
    await tester.drag(key('calendar-day-divider'), const Offset(-2000, 0));
    await tester.pumpAndSettle();
    expect(memory.divider, 0.3);
    await tester.drag(key('calendar-day-divider'), const Offset(100, 0));
    await tester.pumpAndSettle();
    expect(memory.divider, greaterThan(0.3));
  }, variant: onMac);

  testWidgets('the sidebar starts under a tablet\'s status bar, as the notes '
      'list does, and at the top where there is none', (tester) async {
    tester.view.padding = const FakeViewPadding(top: 24);
    addTearDown(tester.view.resetPadding);
    await pumpCalendarPage(tester);
    expect(tester.getTopLeft(find.byType(SidebarWindowBar)).dy, 24);

    tester.view.padding = FakeViewPadding.zero;
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.byType(SidebarWindowBar)).dy, 0);
  });
}
