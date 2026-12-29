import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/calendar/calendar_agenda.dart';
import 'package:kapy_notes/calendar/calendar_model.dart';
import 'package:kapy_notes/calendar/calendar_prefs.dart' show calendarColors;
import 'package:kapy_notes/core/appearance.dart' show AppTheme;
import 'package:kapy_notes/core/theme.dart' show CalcPalette, KapyTheme;
import 'package:kapy_notes/core/permissions.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/data/task_board.dart' show TaskItem;
import 'package:kapy_notes/ui/calendar/calendar_memory.dart';
import 'package:kapy_notes/ui/calendar/calendar_page.dart';
import 'package:kapy_notes/ui/calendar/calendar_parts.dart'
    show
        CalendarHeading,
        CalendarTick,
        ReminderBell,
        eventColor,
        longDate,
        eventFill,
        eventInk,
        eventInkRatio;
import 'package:kapy_notes/ui/calendar/calendar_when.dart';
import 'package:kapy_notes/ui/sidebar.dart';
import 'package:kapy_notes/ui/tasks/task_place.dart' show TaskUndo;
import 'package:material_ui/material_ui.dart';

import '../calendar/agenda_fixtures.dart';
import '../calendar/calendar_fakes.dart';
import '../support/whole_words.dart';
import '../test_fonts.dart';
import 'calendar_harness.dart';

void main() {
  Finder heading(String title) => find.ancestor(
    of: find.text(title),
    matching: find.byType(CalendarHeading),
  );
  Finder dayPane(Finder inside) =>
      find.ancestor(of: inside, matching: find.byType(Semantics)).first;

  setUpAll(loadTestFonts);

  Finder key(String name) => find.byKey(ValueKey(name));

  group('the week as the title (KAP-1067 step 3)', () {
    test('a week names its days, shortening to the month; a week that '
        'starts on Sunday names those days; one across two months or two '
        'years names both', () {
      final wed = DateTime(2027, 1, 6);
      expect(CalendarPageTitle.forms(CalendarView.week, wed, monday24), [
        '4–10 January 2027',
        '4–10 Jan',
        'Jan',
      ]);
      expect(CalendarPageTitle.forms(CalendarView.week, wed, sunday12), [
        '3–9 January 2027',
        '3–9 Jan',
        'Jan',
      ]);
      expect(
        CalendarPageTitle.forms(
          CalendarView.week,
          DateTime(2027, 4, 1),
          monday24,
        ),
        ['29 March – 4 April 2027', '29 Mar – 4 Apr', 'Apr'],
      );
      expect(
        CalendarPageTitle.forms(
          CalendarView.week,
          DateTime(2026, 12, 30),
          monday24,
        ),
        ['28 December 2026 – 3 January 2027', '28 Dec – 3 Jan', 'Dec'],
      );
      expect(
        CalendarPageTitle.forms(
          CalendarView.week,
          wed,
          monday24,
          threeDays: true,
        ),
        ['6–8 January 2027', '6–8 Jan', 'Jan'],
      );
      expect(CalendarPageTitle.forms(CalendarView.month, wed, monday24), [
        'January 2027',
        'Jan 2027',
        'Jan',
      ]);
    });

    testWidgets('the page\'s title is the week shown, on a Sunday-first '
        'region too', (tester) async {
      await pumpCalendarPage(tester, view: CalendarView.week, region: sunday12);
      expect(
        tester.widget<Text>(key('calendar-page-title')).data,
        '6–12 December 2026',
      );
    }, variant: onMac);

    testWidgets('where Week shows three days, the title names those three and '
        'the small month lights only them', (tester) async {
      final (:memory, log: _, times: _) = await pumpCalendarPage(
        tester,
        view: CalendarView.week,
        size: const Size(700, 900),
      );
      await tester.pumpAndSettle();
      expect(memory.threeDays, isTrue);
      expect(
        tester.widget<Text>(key('calendar-page-title')).data,
        anyOf('10–12 December 2026', '10–12 Dec', 'Dec'),
      );
      for (final day in [10, 11, 12]) {
        expect(key('calendar-small-shown-12-$day'), findsOneWidget);
      }
      expect(key('calendar-small-shown-12-9'), findsNothing);
      expect(key('calendar-small-shown-12-13'), findsNothing);
    }, variant: onMac);
  });

  group('Week: the present loud, the past quiet (KAP-1067 step 2)', () {
    testWidgets('the time now stands in the margin, in the accent, where the '
        'hour it would touch gives way; a faint line crosses the other days '
        'and the dot and line stay on today', (tester) async {
      final now = DateTime(2026, 12, 10, 10, 55);
      await pumpCalendarPage(
        tester,
        source: await boardSource(tester),
        view: CalendarView.week,
        now: () => now,
        brightness: Brightness.light,
      );
      final time = tester.widget<Text>(
        find.descendant(
          of: key('calendar-now-time'),
          matching: find.byType(Text),
        ),
      );
      final palette = KapyTheme.palette(AppTheme.riverbank, Brightness.light);
      expect(time.data, '10:55');
      expect(time.style!.color, palette.accentText);
      expect(find.text('11:00'), findsNothing);
      expect(find.text('10:00'), findsOneWidget);
      expect(key('calendar-page-now'), findsOneWidget);
      for (final day in [7, 8, 9, 11, 12, 13]) {
        expect(key('calendar-page-now-faint-$day'), findsOneWidget);
      }
      expect(key('calendar-page-now-faint-10'), findsNothing);
    }, variant: onMac);

    testWidgets('a week without today has no time in the margin and no line', (
      tester,
    ) async {
      await pumpCalendarPage(
        tester,
        source: await boardSource(tester),
        view: CalendarView.week,
        day: DateTime(2026, 12, 20),
        brightness: Brightness.light,
      );
      expect(key('calendar-now-time'), findsNothing);
      expect(key('calendar-page-now'), findsNothing);
      expect(
        find.byWidgetPredicate(
          (w) => '${w.key}'.contains('calendar-page-now-faint'),
        ),
        findsNothing,
      );
      expect(find.text('11:00'), findsOneWidget);
    }, variant: onMac);

    testWidgets('only what is over fades: an ended meeting is grey on the '
        'past\'s wash, at 4.5:1 or better, its bar still its calendar\'s; a '
        'meeting still to come is its calendar\'s tint, its words its deep '
        'shade at 7.34:1 or better', (tester) async {
      final source = await boardSource(tester);
      await pumpCalendarPage(
        tester,
        source: source,
        view: CalendarView.week,
        brightness: Brightness.light,
      );
      final palette = KapyTheme.palette(AppTheme.riverbank, Brightness.light);
      Color ink(String title) =>
          tester.widget<Text>(find.text(title)).style!.color!;
      Iterable<BoxDecoration> boxes(String id) => tester
          .widgetList<Container>(
            find.descendant(
              of: find.byKey(ValueKey('calendar-meeting-$id')),
              matching: find.byType(Container),
            ),
          )
          .map((box) => box.decoration)
          .whereType<BoxDecoration>();
      Color fill(String id) => boxes(id).first.color!;
      Color bar(String id) => boxes(id)
          .firstWhere((box) => box.borderRadius == BorderRadius.circular(3))
          .color!;
      double contrast(Color a, Color b) {
        final x = a.computeLuminance(), y = b.computeLuminance();
        return (math.max(x, y) + 0.05) / (math.min(x, y) + 0.05);
      }

      final standup = boardMeetings()[1];
      final pricing = boardMeetings()[2];
      expect(ink('Standup'), palette.desk.past);
      expect(fill(standup.key), palette.desk.pastWash);
      expect(bar(standup.key), eventColor(source, standup));
      expect(
        contrast(palette.desk.past, fill(standup.key)),
        greaterThanOrEqualTo(4.5),
      );
      final color = eventColor(source, pricing);
      expect(fill(pricing.key), eventFill(color, palette));
      expect(fill(pricing.key).a, 1);
      expect(bar(pricing.key), color);
      expect(ink('Pricing review with Arjun'), eventInk(color, palette));
      expect(
        contrast(ink('Pricing review with Arjun'), fill(pricing.key)),
        greaterThanOrEqualTo(eventInkRatio),
      );
    }, variant: onMac);

    test('every calendar colour, in every theme, light and dark and with '
        'Increase Contrast, gives an opaque tint whose words read at 7.34:1 '
        'or better', () {
      double contrast(Color a, Color b) {
        final x = a.computeLuminance(), y = b.computeLuminance();
        return (math.max(x, y) + 0.05) / (math.min(x, y) + 0.05);
      }

      for (final theme in AppTheme.values) {
        for (final brightness in Brightness.values) {
          final base = KapyTheme.palette(theme, brightness);
          for (final palette in [base, base.withIncreasedContrast()]) {
            for (final color in [
              ...calendarColors,
              const Color(0xFF9C55B5),
              const Color(0xFF228577),
              const Color(0xFFAE730D),
              const Color(0xFFCA4975),
              const Color(0xFF808080),
              const Color(0xFFFFEB3B),
              const Color(0xFF0B3D91),
            ]) {
              final why = '$theme $brightness $color';
              final fill = eventFill(color, palette);
              final ink = eventInk(color, palette);
              expect(fill.a, 1, reason: why);
              expect(
                contrast(ink, fill),
                greaterThanOrEqualTo(eventInkRatio),
                reason: why,
              );
            }
          }
        }
      }
    });
  });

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

  testWidgets('Day puts the meetings on the hours with Now, and beside them '
      'the day at a glance: what\'s next, then its tasks and notes', (
    tester,
  ) async {
    final source = await boardSource(tester);
    await pumpCalendarPage(tester, source: source);

    final summary = key('calendar-day-summary');
    expect(
      find.descendant(
        of: summary,
        matching: find.text('Next: Pricing review with Arjun in 20 min'),
      ),
      findsOneWidget,
    );
    final pane = dayPane(summary);
    expect(
      find.descendant(of: pane, matching: find.text('Thursday 10 December')),
      findsNothing,
      reason: 'the page\'s header names the day',
    );
    expect(
      tester.widget<Semantics>(pane).properties.label,
      'Thursday 10 December',
    );
    expect(
      tester.getTopLeft(heading('Tasks on Thu 10')).dy -
          tester.getBottomLeft(summary).dy,
      20,
    );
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

  testWidgets('at the default text, each view button is 24 tall', (
    tester,
  ) async {
    final source = await boardSource(tester);
    await pumpCalendarPage(tester, source: source);
    for (final view in CalendarView.values) {
      expect(
        tester.getSize(key('calendar-view-${view.name}')).height,
        24,
        reason: view.label,
      );
    }
  }, variant: onMac);

  group('at the largest text', () {
    // Windows' largest text, 225%, with Kapy Notes' own Large on top.
    const largest = 2.25 * 1.2;
    final computers = TargetPlatformVariant(const {
      TargetPlatform.macOS,
      TargetPlatform.windows,
    });
    void largestText(WidgetTester tester) {
      tester.platformDispatcher.textScaleFactorTestValue = largest;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    }

    /// The meeting block on the grid around [title].
    Finder block(String title) => find
        .ancestor(
          of: find.text(title),
          matching: find.byWidgetPredicate(
            (w) =>
                w.key is ValueKey<String> &&
                (w.key! as ValueKey<String>).value.startsWith(
                  'calendar-meeting-',
                ),
          ),
        )
        .first;

    testWidgets('the switch between Day, Week and Month keeps its words '
        'whole, as three buttons in a wide window and as one in a narrow '
        'one', (tester) async {
      largestText(tester);
      final source = await boardSource(tester);
      for (final (width, whole) in const [(1920.0, true), (716.0, false)]) {
        final (:memory, log: _, times: _) = await pumpCalendarPage(
          tester,
          source: source,
          size: Size(width, 900),
          sidebar: whole,
        );
        expect(
          key('calendar-view-menu'),
          whole ? findsNothing : findsOneWidget,
          reason: '$width',
        );
        for (final view in CalendarView.values) {
          memory.setView(view);
          await tester.pumpAndSettle();
          final button = whole
              ? key('calendar-view-${view.name}')
              : key('calendar-view-menu');
          // Week is "3 days" where the window is too narrow for seven.
          final words = find.descendant(
            of: button,
            matching: find.text(memory.labelOf(view)),
          );
          expect(words, findsOneWidget, reason: '${view.label} at $width');
          final paragraph = tester.renderObject<RenderParagraph>(words);
          expect(
            paragraph.size.height,
            greaterThanOrEqualTo(
              paragraph.getMaxIntrinsicHeight(paragraph.size.width),
            ),
            reason: '${view.label} at $width',
          );
          expect(
            tester.getRect(button).contains(tester.getRect(words).topLeft) &&
                tester.getRect(button).bottom >=
                    tester.getRect(words).bottom - 0.5,
            isTrue,
            reason: '${view.label} at $width',
          );
          expect(
            cutWords(tester).where(
              (cut) => CalendarView.values.any(
                (view) => cut.startsWith('"${view.label}"'),
              ),
            ),
            isEmpty,
            reason: '${view.label} at $width',
          );
          expect(tester.takeException(), isNull);
        }
      }
    }, variant: computers);

    testWidgets("a meeting block holds its title whole, the shortest too, "
        "as the hours grow to hold it; at the default text they don't move", (
      tester,
    ) async {
      final source = await boardSource(tester);
      await pumpCalendarPage(tester, source: source);
      final pricing = tester.getRect(block('Pricing review with Arjun')).height;
      expect(tester.getRect(block('Standup')).height, 20);
      expect(pricing, 45 / 60 * 46 - 2);

      largestText(tester);
      for (final view in [CalendarView.day, CalendarView.week]) {
        await pumpCalendarPage(tester, source: source, view: view);
        for (final title in ['Standup', 'Pricing review with Arjun']) {
          final words = find.descendant(
            of: block(title),
            matching: find.text(title),
          );
          final paragraph = tester.renderObject<RenderParagraph>(words);
          final tall = paragraph.getMaxIntrinsicHeight(paragraph.size.width);
          expect(
            paragraph.size.height,
            greaterThanOrEqualTo(tall),
            reason: '$title in ${view.label}',
          );
          final inside = tester.getRect(block(title));
          final at = tester.getRect(words);
          expect(at.top, greaterThanOrEqualTo(inside.top), reason: title);
          expect(
            at.top + tall,
            lessThanOrEqualTo(inside.bottom),
            reason: '$title in ${view.label}',
          );
        }
        expect(
          tester.getRect(block('Pricing review with Arjun')).height,
          greaterThan(pricing),
        );
        expect(cutWords(tester), isEmpty, reason: view.label);
        expect(tester.takeException(), isNull);
      }
    }, variant: computers);

    testWidgets('no word in Day, Week or Month is cut, in any window from '
        'the widest to the narrowest', (tester) async {
      largestText(tester);
      final source = await boardSource(tester);
      for (final size in const [
        Size(1440, 900),
        Size(1024, 700),
        Size(716, 760),
        Size(400, 760),
      ]) {
        for (final view in CalendarView.values) {
          await pumpCalendarPage(
            tester,
            source: source,
            view: view,
            size: size,
            sidebar: size.width >= 1024,
          );
          final where = '${view.label} at ${size.width}';
          expect(cutWords(tester), isEmpty, reason: where);
          expect(tester.takeException(), isNull, reason: where);
        }
      }
    }, variant: computers);
  });

  testWidgets('Day\'s pane starts at Tasks, or at Notes with only notes, when '
      'nothing is next, and still names the day for a screen reader', (
    tester,
  ) async {
    final standup = agendaNote(
      'standup',
      'Standup notes\nShip it',
      DateTime(2026, 12, 10, 9),
    );
    for (final (tasks, first) in [
      ([agendaItem(standup, 'Review KAP-598')], 'Tasks on Thu 10'),
      (<TaskItem>[], 'Notes'),
    ]) {
      await pumpCalendarPage(
        tester,
        own: (
          agenda: agendaOf(open: tasks, notes: [standup]),
          times: FakeCalendarTimes(),
        ),
      );
      expect(key('calendar-day-summary'), findsNothing, reason: first);
      final top = heading(first);
      final pane = dayPane(top);
      expect(
        tester.widget<Semantics>(pane).properties.label,
        'Thursday 10 December',
      );
      expect(
        tester.getTopLeft(top).dy,
        tester.getTopLeft(pane).dy,
        reason: '$first is the pane\'s first line',
      );
    }
  }, variant: onMac);

  testWidgets('Day\'s rows end with their time, or Anytime, flush right, '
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
      final name = find.descendant(of: row, matching: find.text('Anytime'));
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
      'Details and Week', (tester) async {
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
    final note = key('calendar-note-dentist');
    expect(named(note), findsOneWidget);
    expect(find.text(Note.untitled), findsNothing);

    await tester.tap(note);
    await tester.pumpAndSettle();
    expect(named(key('calendar-details')), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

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

    test('a task with no hour of its own goes on the day it\'s dropped on '
        'without one', () {
      final times = FakeCalendarTimes();
      final task = boardAgenda().agenda.anytimeOn(calendarToday).first;
      expect(dropOnCalendar(times, TaskDrag(task), calendarToday), isTrue);
      expect(times.dayWrites, [(task.words, calendarToday)]);
      expect(times.taskWrites, isEmpty);
    });

    testWidgets('⌘Z on the page takes back the last change to a task\'s '
        'place while its toast is up, and nothing once a later change showed '
        'none', (tester) async {
      addTearDown(TaskUndo.debugReset);
      await pumpCalendarPage(tester);
      var undone = 0;
      final overlay = tester.state<OverlayState>(find.byType(Overlay).first);
      TaskUndo.offer(overlay, 'Time removed', () => undone++);
      await tester.pump();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pumpAndSettle();
      expect(undone, 1);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      expect(undone, 1, reason: 'once only');

      TaskUndo.offer(overlay, 'Time removed', () => undone++);
      await tester.pump();
      TaskUndo.offer(null, 'Time removed', () => undone++);
      expect(TaskUndo.pending, isFalse);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pumpAndSettle();
      expect(
        undone,
        1,
        reason: 'a change with no toast leaves nothing older for ⌘Z',
      );
    }, variant: onMac);

    testWidgets('a repeating task\'s date ahead or tick isn\'t picked up; '
        'its own row is', (tester) async {
      final item = boardAgenda().agenda.anytimeOn(calendarToday).first.item;
      Future<bool> picksUp(AgendaTaskKind kind) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: KapyTheme.dark(),
            home: CalendarDraggable(
              drag: TaskDrag(
                AgendaTask(
                  item,
                  time: null,
                  day: calendarToday,
                  done: kind == AgendaTaskKind.tick,
                  kind: kind,
                ),
              ),
              label: item.words,
              child: Text(item.words),
            ),
          ),
        );
        return find.byType(Draggable<CalendarDrag>).evaluate().isNotEmpty;
      }

      expect(await picksUp(AgendaTaskKind.live), isTrue);
      expect(await picksUp(AgendaTaskKind.ahead), isFalse);
      expect(await picksUp(AgendaTaskKind.tick), isFalse);
    }, variant: onMac);

    testWidgets('what is carried is known from its pick-up until the pointer '
        'lets go, even once the row it came from has gone, as To plan\'s '
        'does when its list steps aside (KAP-1051)', (tester) async {
      final task = boardAgenda().agenda.anytimeOn(calendarToday).first;
      final seen = <CalendarDrag?>[];
      void note() => seen.add(CalendarDraggable.carrying.value);
      CalendarDraggable.carrying.addListener(note);
      addTearDown(() => CalendarDraggable.carrying.removeListener(note));
      final shown = ValueNotifier(true);
      addTearDown(shown.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: KapyTheme.dark(),
          home: Material(
            child: ValueListenableBuilder(
              valueListenable: shown,
              builder: (context, on, _) => Align(
                alignment: Alignment.topLeft,
                child: on
                    ? CalendarDraggable(
                        drag: TaskDrag(task),
                        label: task.words,
                        child: Text(task.words),
                      )
                    : const SizedBox.shrink(),
              ),
            ),
          ),
        ),
      );
      final gesture = await tester.startGesture(
        tester.getCenter(find.text(task.words)),
      );
      await gesture.moveBy(const Offset(40, 40));
      await tester.pump();
      await gesture.moveBy(const Offset(40, 40));
      await tester.pump();
      expect(CalendarDraggable.carrying.value, isA<TaskDrag>());
      shown.value = false;
      await tester.pump();
      await gesture.moveBy(const Offset(40, 40));
      await tester.pump();
      expect(CalendarDraggable.carrying.value, isA<TaskDrag>());
      await gesture.up();
      await tester.pumpAndSettle();
      expect(CalendarDraggable.carrying.value, isNull);
      expect(seen.length, 2);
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

  group('a click makes a task anywhere', () {
    final day = calendarToday;
    final allDay = key('calendar-all-day-add-${day.toIso8601String()}');

    testWidgets('an hour, All day and an empty part of a day in Month ask '
        'When for something new: at the hour, or on the day with no time; '
        'a quiet block shows where it lands until When closes', (tester) async {
      final (:memory, :log, times: _) = await pumpCalendarPage(
        tester,
        view: CalendarView.week,
        own: (agenda: agendaOf(), times: FakeCalendarTimes()),
      );
      log.whenOpen = Completer();
      final hours = key('calendar-hours-${day.toIso8601String()}');
      await tester.tapAt(
        tester.getTopLeft(hours) + const Offset(40, 13 * 46 + 20),
      );
      await tester.pump();
      var when = log.whens.last as WhenForNew;
      expect((when.day, when.minute), (day, 13 * 60));
      final landing = key('calendar-landing');
      expect(landing, findsOneWidget);
      expect(
        tester.getTopLeft(landing).dy - tester.getTopLeft(hours).dy,
        moreOrLessEquals(13 * 46 + 1, epsilon: 1),
      );
      log.whenOpen!.complete();
      await tester.pumpAndSettle();
      expect(landing, findsNothing);
      expect(memory.landing, isNull);

      log.whenOpen = Completer();
      await tester.tapAt(tester.getBottomRight(allDay) - const Offset(6, 4));
      await tester.pump();
      when = log.whens.last as WhenForNew;
      expect((when.day, when.minute), (day, null));
      expect(find.descendant(of: allDay, matching: landing), findsOneWidget);
      log.whenOpen!.complete();
      await tester.pumpAndSettle();
      expect(landing, findsNothing);

      memory.setView(CalendarView.month);
      await tester.pumpAndSettle();
      log.whenOpen = Completer();
      final cell = key('calendar-month-day-${day.month}-${day.day}');
      await tester.tapAt(tester.getBottomRight(cell) - const Offset(8, 8));
      await tester.pump();
      when = log.whens.last as WhenForNew;
      expect((when.day, when.minute), (day, null));
      expect(find.descendant(of: cell, matching: landing), findsOneWidget);
      log.whenOpen!.complete();
      await tester.pumpAndSettle();
      expect(landing, findsNothing);
      expect(log.whens, hasLength(3));
      expect(memory.view, CalendarView.month, reason: 'nothing opened Day');
    }, variant: onMac);

    testWidgets('where it lands says what is typed in When as it is '
        'typed, "New task" until then, and on the hours its time too', (
      tester,
    ) async {
      final (:memory, :log, times: _) = await pumpCalendarPage(
        tester,
        view: CalendarView.week,
        own: (agenda: agendaOf(), times: FakeCalendarTimes()),
      );
      final title = key('calendar-landing-title');
      String words() => tester.widget<Text>(title).data!;

      log.whenOpen = Completer();
      await tester.tap(allDay);
      await tester.pump();
      expect(words(), 'New task');
      (log.whens.last as WhenForNew).onTitle!('Call the hotel');
      await tester.pump();
      expect(words(), 'Call the hotel');
      log.whenOpen!.complete();
      await tester.pumpAndSettle();
      expect(title, findsNothing);

      log.whenOpen = Completer();
      final hours = key('calendar-hours-${day.toIso8601String()}');
      await tester.tapAt(
        tester.getTopLeft(hours) + const Offset(40, 13 * 46 + 20),
      );
      await tester.pump();
      expect(words(), 'New task', reason: 'each new one starts empty');
      (log.whens.last as WhenForNew).onTitle!('Lunch');
      await tester.pump();
      expect(words(), 'Lunch');
      expect(
        find.descendant(
          of: key('calendar-landing'),
          matching: find.text('13:00'),
        ),
        findsOneWidget,
      );
      log.whenOpen!.complete();
      await tester.pumpAndSettle();

      memory.setView(CalendarView.month);
      await tester.pumpAndSettle();
      log.whenOpen = Completer();
      final cell = key('calendar-month-day-${day.month}-${day.day}');
      await tester.tapAt(tester.getBottomRight(cell) - const Offset(8, 8));
      await tester.pump();
      (log.whens.last as WhenForNew).onTitle!('Call the hotel');
      await tester.pump();
      expect(find.descendant(of: cell, matching: title), findsOneWidget);
      expect(words(), 'Call the hotel');
      log.whenOpen!.complete();
      await tester.pumpAndSettle();
      expect(title, findsNothing);
    }, variant: onMac);

    testWidgets('in Month the date and "+n more" still open the day', (
      tester,
    ) async {
      final (:memory, :log, times: _) = await pumpCalendarPage(
        tester,
        source: await boardSource(tester),
        view: CalendarView.month,
      );
      await tester.tap(key('calendar-month-more-12-10'));
      await tester.pumpAndSettle();
      expect(memory.view, CalendarView.day);
      expect(memory.day, DateTime(2026, 12, 10));
      memory.setView(CalendarView.month);
      await tester.pumpAndSettle();
      await tester.tap(key('calendar-month-date-12-17'));
      await tester.pumpAndSettle();
      expect(memory.view, CalendarView.day);
      expect(memory.day, DateTime(2026, 12, 17));
      expect(log.whens, isEmpty);
    }, variant: onMac);

    testWidgets('the keyboard and a screen reader get the same way in: All '
        'day\'s and Month\'s days are buttons that say so, and Enter adds', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      final (:memory, :log, times: _) = await pumpCalendarPage(
        tester,
        view: CalendarView.week,
        own: (agenda: agendaOf(), times: FakeCalendarTimes()),
      );
      expect(
        tester.getSemantics(allDay),
        isSemantics(
          label: 'Add on ${longDate(day)}',
          isButton: true,
          hasTapAction: true,
        ),
      );
      Focus.of(
        tester.element(
          find
              .descendant(of: allDay, matching: find.byType(GestureDetector))
              .first,
        ),
      ).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      final when = log.whens.single as WhenForNew;
      expect((when.day, when.minute), (day, null));

      memory.setView(CalendarView.month);
      await tester.pumpAndSettle();
      expect(
        tester.getSemantics(key('calendar-month-day-12-10')),
        isSemantics(
          label: 'Add on ${longDate(day)}',
          isButton: true,
          hasTapAction: true,
        ),
      );
      expect(
        tester.getSemantics(key('calendar-month-date-12-10')),
        isSemantics(label: longDate(day), isButton: true),
      );
      semantics.dispose();
    }, variant: onMac);
  });

  testWidgets('the keys move the page: W, M and D change the view, the '
      'arrows step and T comes back to today', (tester) async {
    final (:memory, log: _, times: _) = await pumpCalendarPage(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyW);
    await tester.pumpAndSettle();
    expect(memory.view, CalendarView.week);
    expect(
      find.descendant(
        of: find.byType(CalendarPageTitle),
        matching: find.text('7–13 December 2026'),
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

  testWidgets('a meeting in Week opens its Details in the pane beside the '
      'week, which stays, with the way back to its day', (tester) async {
    final source = await boardSource(tester);
    final (:memory, log: _, times: _) = await pumpCalendarPage(
      tester,
      source: source,
      view: CalendarView.week,
    );
    await tester.tap(find.text('Pricing review with Arjun'));
    await tester.pumpAndSettle();
    expect(memory.view, CalendarView.week);
    expect(memory.pagePick, isA<MeetingPick>());
    expect(
      find.descendant(
        of: key('calendar-pane'),
        matching: key('calendar-details'),
      ),
      findsOneWidget,
    );
    expect(find.text('Thu 10 Dec'), findsWidgets);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(memory.pagePick, isNull);
    expect(key('calendar-pane'), findsNothing);
  }, variant: onMac);

  testWidgets('a task in Week and in Month opens in the pane beside them, '
      'drawn as the open one, and offers its menu on a right-click', (
    tester,
  ) async {
    final (:memory, :log, times: _) = await pumpCalendarPage(
      tester,
      view: CalendarView.week,
    );
    final block = key('calendar-task-call:Send the deck');
    await rightClick(tester, block);
    expect(log.menus, ['Send the deck']);
    await tester.tap(block);
    await tester.pumpAndSettle();
    expect(memory.view, CalendarView.week);
    expect(memory.pagePick, const TaskPick('call:Send the deck'));
    expect(
      tester.getRect(key('calendar-week-day-13')).right,
      lessThanOrEqualTo(tester.getRect(key('calendar-pane')).left),
      reason: 'beside a wide Week the pane takes its own room',
    );
    expect(
      find.descendant(
        of: key('calendar-pane'),
        matching: find.text('‹ Thu 10 Dec'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: block, matching: key('calendar-task-selected')),
      findsOneWidget,
    );

    memory.setView(CalendarView.month);
    await tester.pumpAndSettle();
    final line = key('calendar-month-task-call:Send the deck');
    await tester.tap(line);
    await tester.pumpAndSettle();
    expect(memory.view, CalendarView.month);
    expect(memory.pagePick, const TaskPick('call:Send the deck'));
    expect(
      find.descendant(of: line, matching: key('calendar-task-selected')),
      findsOneWidget,
    );
    await rightClick(tester, line);
    expect(log.menus, ['Send the deck', 'Send the deck']);
  }, variant: onMac);

  testWidgets('the days stay beside the pane, a block under 96 a day giving '
      'its circle, bell and time to its words; in a narrower window the pane '
      'lies over the days on the side that keeps the open task\'s day in '
      'sight', (tester) async {
    final (:memory, log: _, times: _) = await pumpCalendarPage(
      tester,
      view: CalendarView.week,
      size: const Size(1250, 800),
      own: boardAgenda(
        times: FakeCalendarTimes(
          tasks: {
            'Send the deck': (day: calendarToday, minute: 720, alert: true),
          },
        ),
      ),
    );
    final block = key('calendar-task-call:Send the deck');
    await tester.tap(block);
    await tester.pumpAndSettle();
    expect(memory.pagePick, const TaskPick('call:Send the deck'));
    expect(
      tester.getRect(key('calendar-week-day-13')).right,
      lessThanOrEqualTo(tester.getRect(key('calendar-pane')).left),
      reason: 'beside, not over',
    );
    expect(tester.getSize(block).width, lessThan(90));
    expect(
      find.descendant(of: block, matching: find.text('Send the deck')),
      findsOneWidget,
    );
    for (final type in [CalendarTick, ReminderBell]) {
      expect(
        find.descendant(of: block, matching: find.byType(type)),
        findsNothing,
        reason: '$type',
      );
    }

    tester.view.physicalSize = const Size(1000, 800);
    await tester.pumpAndSettle();
    final pane = tester.getRect(key('calendar-pane'));
    final open = tester.getRect(block);
    expect(pane.overlaps(open), isFalse, reason: 'Thursday stays in sight');
    expect(pane.left, 260, reason: 'on the left, over Monday to Wednesday');
    expect(
      open.width,
      greaterThan(85),
      reason: 'the days keep their width under it',
    );
    expect(memory.pagePick, const TaskPick('call:Send the deck'));
  }, variant: onMac);

  testWidgets('a task with no day or time of its own, To plan\'s Book the '
      'train in yesterday\'s note, is on no day of Week, Day or Month', (
    tester,
  ) async {
    final (:memory, log: _, times: _) = await pumpCalendarPage(
      tester,
      day: DateTime(2026, 12, 9),
    );
    await tester.tap(key('calendar-list-toPlan'));
    await tester.pumpAndSettle();
    expect(key('calendar-plan-call:Book the train'), findsOneWidget);
    expect(key('calendar-task-call:Book the train'), findsNothing);
    expect(
      key('calendar-day-task-call:Book the train'),
      findsNothing,
      reason: 'another day\'s list leaves it to To plan beside it',
    );
    memory.setView(CalendarView.week);
    await tester.pumpAndSettle();
    expect(key('calendar-task-call:Book the train'), findsNothing);
    expect(key('calendar-task-call:Send the deck'), findsOneWidget);
    memory.setView(CalendarView.month);
    await tester.pumpAndSettle();
    expect(key('calendar-month-task-call:Book the train'), findsNothing);
    expect(key('calendar-month-task-call:Send the deck'), findsOneWidget);
  }, variant: onMac);

  group('the grid opens at 8, and at now only where 8 leaves it out of '
      'sight on today', () {
    /// Where the grid of hours is scrolled to, where 8 is, as far as it
    /// scrolls (a pixel off where All day's row settles after the first
    /// frame, as before), and how tall an hour is.
    ({double pixels, double morning, double hour}) grid(WidgetTester tester) {
      final position = tester
          .state<ScrollableState>(
            find
                .ancestor(
                  of: find.text('12:00').first,
                  matching: find.byType(Scrollable),
                )
                .first,
          )
          .position;
      final hour =
          tester.getTopLeft(find.text('13:00').first).dy -
          tester.getTopLeft(find.text('12:00').first).dy;
      return (
        pixels: position.pixels,
        morning: math.min(8 * hour - 10, position.maxScrollExtent),
        hour: hour,
      );
    }

    /// That [label] o'clock's line is inside the grid as it shows.
    void shows(WidgetTester tester, String label, String why) {
      final view = tester.getRect(
        find
            .ancestor(
              of: find.text(label).first,
              matching: find.byType(Scrollable),
            )
            .first,
      );
      final at = tester.getRect(find.text(label).first);
      expect(at.top, greaterThanOrEqualTo(view.top), reason: why);
      expect(at.bottom, lessThanOrEqualTo(view.bottom), reason: why);
    }

    for (final view in [CalendarView.day, CalendarView.week]) {
      testWidgets(
        '${view.name}: at 10:40 and at 9 PM in a window where 9 PM shows '
        'from 8, at 8',
        (tester) async {
          for (final now in [calendarNow, DateTime(2026, 12, 10, 21)]) {
            await pumpCalendarPage(
              tester,
              source: await boardSource(tester),
              view: view,
              size: const Size(1440, 900),
              now: () => now,
            );
            final (:pixels, :morning, hour: _) = grid(tester);
            expect(pixels, moreOrLessEquals(morning, epsilon: 1.5));
            await tester.pumpWidget(const SizedBox());
          }
        },
        variant: onMac,
      );

      testWidgets('${view.name}: at 9 PM where 8 leaves it out of sight, at '
          'now with a little of the hour before', (tester) async {
        await pumpCalendarPage(
          tester,
          source: await boardSource(tester),
          view: view,
          size: const Size(1440, 700),
          now: () => DateTime(2026, 12, 10, 21),
        );
        final (:pixels, :morning, :hour) = grid(tester);
        expect(pixels, greaterThan(8 * hour));
        expect(morning, 8 * hour - 10);
        shows(tester, '21:00', 'now');
        shows(tester, '20:00', 'the hour before');
      }, variant: onMac);
    }

    testWidgets('arriving on today by the arrows, Today or a day in Month '
        'opens as first opening does, at now in the evening', (tester) async {
      final (:memory, log: _, times: _) = await pumpCalendarPage(
        tester,
        source: await boardSource(tester),
        day: DateTime(2026, 12, 11),
        size: const Size(1440, 700),
        now: () => DateTime(2026, 12, 10, 21),
      );
      Finder scrollable() => find
          .ancestor(
            of: find.text('12:00').first,
            matching: find.byType(Scrollable),
          )
          .first;
      Future<void> scrolledAway() async {
        await tester.drag(scrollable(), const Offset(0, 300));
        await tester.pumpAndSettle();
      }

      await scrolledAway();
      memory.showToday();
      await tester.pumpAndSettle();
      shows(tester, '21:00', 'Today');
      shows(tester, '20:00', 'Today, the hour before');

      memory.step(-1);
      await tester.pumpAndSettle();
      await scrolledAway();
      memory.step(1);
      await tester.pumpAndSettle();
      shows(tester, '21:00', 'the arrow');

      memory.setView(CalendarView.month);
      await tester.pumpAndSettle();
      await tester.tap(key('calendar-month-date-12-10'));
      await tester.pumpAndSettle();
      expect(memory.view, CalendarView.day);
      shows(tester, '21:00', 'Month');
    }, variant: onMac);

    testWidgets('a low window at 3 PM opens at 3 PM; another day, and a '
        'scrolled grid as the hours pass, stay as they are', (tester) async {
      var now = DateTime(2026, 12, 10, 15);
      final (:memory, log: _, times: _) = await pumpCalendarPage(
        tester,
        source: await boardSource(tester),
        size: const Size(1440, 420),
        now: () => now,
      );
      shows(tester, '15:00', 'now');
      shows(tester, '14:00', 'the hour before');
      await tester.drag(
        find
            .ancestor(
              of: find.text('15:00').first,
              matching: find.byType(Scrollable),
            )
            .first,
        const Offset(0, 200),
      );
      await tester.pumpAndSettle();
      final scrolled = grid(tester).pixels;
      now = DateTime(2026, 12, 10, 22);
      memory.setDivider(memory.divider);
      await tester.pump(const Duration(minutes: 1));
      await tester.pumpAndSettle();
      expect(grid(tester).pixels, moreOrLessEquals(scrolled, epsilon: 0.5));

      await tester.pumpWidget(const SizedBox());
      await pumpCalendarPage(
        tester,
        source: await boardSource(tester),
        day: DateTime(2026, 12, 11),
        size: const Size(1440, 420),
        now: () => DateTime(2026, 12, 10, 21),
      );
      final (:pixels, :morning, hour: _) = grid(tester);
      expect(pixels, moreOrLessEquals(morning, epsilon: 1.5));
    }, variant: onMac);
  });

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
    await tester.tap(key('calendar-month-date-12-14'));
    await tester.pumpAndSettle();
    expect(memory.view, CalendarView.day);
    expect(memory.day, DateTime(2026, 12, 14));
  }, variant: onMac);

  testWidgets('one Esc takes a day opened from Month or Week back there, '
      'and none after D (KAP-1049)', (tester) async {
    final source = await boardSource(tester);
    final (:memory, log: _, times: _) = await pumpCalendarPage(
      tester,
      source: source,
      view: CalendarView.month,
    );
    await tester.tap(key('calendar-month-date-12-14'));
    await tester.pumpAndSettle();
    expect(memory.view, CalendarView.day);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(memory.view, CalendarView.month);
    expect(memory.day, DateTime(2026, 12, 14), reason: 'on the day clicked');

    memory.setView(CalendarView.week);
    await tester.pumpAndSettle();
    await tester.tap(key('calendar-week-day-14'));
    await tester.pumpAndSettle();
    expect(memory.view, CalendarView.day);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(memory.view, CalendarView.week);

    await tester.sendKeyEvent(LogicalKeyboardKey.keyD);
    await tester.pumpAndSettle();
    expect(memory.view, CalendarView.day);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(memory.view, CalendarView.day, reason: 'D is no click on a day');

    memory.setView(CalendarView.month);
    memory.showDay(DateTime(2026, 12, 15), inDay: true);
    await tester.pumpAndSettle();
    expect(memory.view, CalendarView.day);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(
      memory.view,
      CalendarView.day,
      reason: 'a meeting or a date opened from elsewhere came from no view',
    );
  }, variant: onMac);

  group('as the boards draw it', () {
    testWidgets('Day says a meeting\'s whole time on one line, with where '
        'it is, and its pane names the day\'s tasks and what\'s next in ink', (
      tester,
    ) async {
      final source = await boardSource(
        tester,
        events: [
          ...boardMeetings(),
          meeting(
            workCalendar,
            'lunch',
            'Lunch with Priya',
            DateTime(2026, 12, 10, 12),
            const Duration(minutes: 90),
            videoLink: Uri.parse('https://meet.google.com/abc-defg-hij'),
          ),
        ],
      );
      await pumpCalendarPage(tester, source: source);
      expect(find.text('12:00–13:30 · Google Meet'), findsOneWidget);
      expect(heading('Tasks on Thu 10'), findsOneWidget);
      final next = tester.widget<Text>(
        find.descendant(
          of: key('calendar-day-summary'),
          matching: find.byType(Text),
        ),
      );
      final palette = Theme.of(
        tester.element(key('calendar-day-summary')),
      ).extension<CalcPalette>()!;
      expect(next.style!.color, palette.textPrimary);

      await pumpCalendarPage(tester, source: source, view: CalendarView.week);
      expect(
        find.textContaining('12:00–13:30'),
        findsNothing,
        reason: 'a week\'s blocks keep to their start',
      );
    }, variant: onMac);

    testWidgets('Month greys the numbers of days that are over, coming days '
        'in ink, and gives the other month\'s days no ground of their own', (
      tester,
    ) async {
      await pumpCalendarPage(tester, view: CalendarView.month);
      final palette = Theme.of(
        tester.element(key('calendar-month-day-12-10')),
      ).extension<CalcPalette>()!;
      Color number(int month, int day) => tester
          .widget<Text>(
            find.descendant(
              of: key('calendar-month-date-$month-$day'),
              matching: find.text('$day'),
            ),
          )
          .style!
          .color!;
      expect(number(11, 30), palette.textTertiary, reason: 'last month, over');
      expect(number(12, 9), palette.textTertiary);
      expect(number(12, 11), palette.textPrimary);
      expect(number(1, 3), palette.textPrimary, reason: 'next month, coming');
      for (final cell in ['11-30', '12-11', '1-3']) {
        final grounds = tester.widgetList<DecoratedBox>(
          find.ancestor(
            of: key('calendar-month-day-$cell'),
            matching: find.byType(DecoratedBox),
          ),
        );
        expect(
          grounds.first.decoration,
          isA<BoxDecoration>().having((d) => d.color, 'color', isNull),
          reason: cell,
        );
      }
    }, variant: onMac);

    testWidgets('a Month title takes a second line while the day has room, '
        'and a trip over several days is a bar in its colour on each', (
      tester,
    ) async {
      await pumpCalendarPage(
        tester,
        view: CalendarView.month,
        source: await boardSource(
          tester,
          events: [
            meeting(
              workCalendar,
              'market',
              'Farmers’ market by the old river bridge',
              DateTime(2026, 12, 15, 9, 30),
              const Duration(hours: 2),
            ),
            meeting(
              teamCalendar,
              'lisbon',
              'Lisbon trip',
              DateTime.utc(2026, 12, 21),
              const Duration(days: 3),
              allDay: true,
            ),
          ],
        ),
      );
      final market = find.textContaining('Farmers’ market');
      expect(tester.widget<Text>(market).maxLines, 2);
      expect(
        tester.getSize(market).height,
        greaterThan(30),
        reason: 'it wraps',
      );
      final bars = find.ancestor(
        of: find.text('Lisbon trip'),
        matching: find.byWidgetPredicate(
          (w) =>
              w is DecoratedBox &&
              w.decoration is BoxDecoration &&
              (w.decoration as BoxDecoration).color != null &&
              (w.decoration as BoxDecoration).borderRadius ==
                  BorderRadius.circular(4),
        ),
      );
      expect(bars, findsNWidgets(3), reason: 'the 21st, 22nd and 23rd');
      expect(find.text('Lisbon trip'), findsNWidgets(3));
    }, variant: onMac);
  });

  group('the sidebar', () {
    testWidgets('To plan lists what has no day; a row opens the task in the '
        'pane, its menu on a right-click, and Today in one click under the '
        'pointer', (tester) async {
      final (:memory, :log, times: _) = await pumpCalendarPage(tester);
      expect(key('calendar-plan-call:Book the train'), findsNothing);
      await tester.tap(key('calendar-list-toPlan'));
      await tester.pumpAndSettle();
      final row = key('calendar-plan-call:Book the train');
      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(memory.pagePick, const TaskPick('call:Book the train'));
      expect(find.text('‹ To plan'), findsOneWidget, reason: 'its way back');
      expect(log.whens, isEmpty);
      expect(key('calendar-task-selected'), findsOneWidget);

      await rightClick(tester, row);
      expect(log.menus, ['Book the train']);

      final today = key('calendar-plan-today-call:Book the train');
      expect(today, findsNothing);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: tester.getCenter(row));
      addTearDown(mouse.removePointer);
      await tester.pumpAndSettle();
      expect(today, findsOneWidget);
      await tester.tap(today);
      expect(log.onDays, [('Book the train', calendarToday)]);
    }, variant: onMac);

    testWidgets('a task dropped on All day goes there without an hour, and '
        'on To plan leaves the calendar', (tester) async {
      final (memory: _, :log, times: _) = await pumpCalendarPage(tester);
      final block = key('calendar-task-call:Send the deck');
      final allDay = key('calendar-all-day-${calendarToday.toIso8601String()}');
      await tester.timedDragFrom(
        tester.getCenter(block),
        tester.getCenter(allDay) - tester.getCenter(block),
        const Duration(milliseconds: 400),
      );
      await tester.pumpAndSettle();
      expect(log.onDays, [('Send the deck', calendarToday)]);

      await tester.timedDragFrom(
        tester.getCenter(block),
        tester.getCenter(find.text('To plan')) - tester.getCenter(block),
        const Duration(milliseconds: 400),
      );
      await tester.pumpAndSettle();
      expect(log.onDays.last, ('Send the deck', null));
    }, variant: onMac);

    testWidgets('To plan with nothing to plan stays, at 0, and says so', (
      tester,
    ) async {
      await pumpCalendarPage(
        tester,
        own: (agenda: agendaOf(), times: FakeCalendarTimes()),
      );
      expect(find.text('To plan'), findsOneWidget);
      await tester.tap(key('calendar-list-toPlan'));
      await tester.pumpAndSettle();
      expect(find.text('Nothing to plan'), findsOneWidget);
    }, variant: onMac);

    testWidgets('the sidebar lists no calendars: they are switched on and off '
        'in Settings, and the page follows that one setting', (tester) async {
      final source = await boardSource(tester);
      await pumpCalendarPage(tester, source: source);
      expect(
        find.byWidgetPredicate((w) => '${w.key}'.contains('calendar-show-')),
        findsNothing,
      );
      expect(find.text('Calendars'), findsNothing);
      expect(find.text('Connect a calendar'), findsNothing);
      expect(find.text('Hiring panel'), findsOneWidget);
      source.setShown(teamCalendar, false);
      await tester.pumpAndSettle();
      expect(find.text('Hiring panel'), findsNothing);
      expect(source.prefs.isShown(teamCalendar), isFalse);
    }, variant: onMac);

    testWidgets('with only the device\'s own calendars on, the sidebar names '
        'none of them and offers no Connect', (tester) async {
      final home = CalendarInfo(
        kind: CalendarKind.apple,
        accountId: deviceAccountId,
        id: 'home',
        name: 'Home',
        color: const Color(0xFF5FA071),
      );
      final device = FakeDeviceCalendar(
        kind: CalendarKind.apple,
        access: PermissionState.allowed,
      )..list = [home];
      final source = fakeSource(
        keychain: MemorySecureStore(),
        device: device,
        now: () => calendarNow,
      )..prefs.deviceCalendarsOn = true;
      addTearDown(source.dispose);
      await pumpCalendarPage(tester, source: source);
      await tester.pumpAndSettle();
      expect(find.text('On this Mac'), findsNothing);
      expect(key('calendar-show-home'), findsNothing);
      expect(key('calendar-connect'), findsNothing);
    }, variant: onMac);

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
