import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ui/calendar/calendar_memory.dart';
import 'package:kapy_notes/ui/calendar/calendar_page.dart'
    show CalendarPageBody;
import 'package:kapy_notes/ui/calendar/calendar_when.dart' show WhenForNew;
import 'package:kapy_notes/ui/chrome_capsule.dart' show RowEnd;
import 'package:kapy_notes/ui/page_toolbar.dart' show PageToolbar;
import 'package:material_ui/material_ui.dart';

import '../calendar/agenda_fixtures.dart';
import '../calendar/calendar_fakes.dart' show FakeCalendarTimes;
import '../test_fonts.dart';
import 'calendar_harness.dart';

/// The Calendar in a narrow window, as the window lays it out with the list
/// hidden (KAP-1036, KAP-1051): every word whole, nothing run together.
void main() {
  setUpAll(loadTestFonts);

  Finder key(String name) => find.byKey(ValueKey(name));

  String title(WidgetTester tester) =>
      tester.widget<Text>(key('calendar-page-title')).data!;

  /// Whether [finder]'s text is laid out whole: no ellipsis, nothing cut.
  bool whole(WidgetTester tester, Finder finder) {
    final paragraph = tester.renderObject<RenderParagraph>(
      find.descendant(of: finder, matching: find.byType(RichText)).first,
    );
    return paragraph.size.width + 0.5 >=
            paragraph.getMaxIntrinsicWidth(double.infinity) &&
        !paragraph.text.toPlainText().endsWith('…');
  }

  /// That the row's controls are each inside it, in order, none over
  /// another, with the title and the view's button whole.
  void rowWhole(WidgetTester tester, String why) {
    final row = tester.getRect(find.byType(PageToolbar));
    final shown = [
      key('page-show-list'),
      key('calendar-page-title'),
      key('calendar-view-menu'),
      key('calendar-step--1'),
      key('calendar-today'),
      key('calendar-step-1'),
      key('page-more'),
    ].where((finder) => finder.evaluate().isNotEmpty).toList();
    final rects = [for (final each in shown) tester.getRect(each)];
    for (final rect in rects) {
      expect(rect.left, greaterThanOrEqualTo(row.left), reason: why);
      expect(rect.right, lessThanOrEqualTo(row.right), reason: why);
    }
    for (var i = 1; i < rects.length; i++) {
      expect(
        rects[i].left,
        greaterThanOrEqualTo(rects[i - 1].right),
        reason: '$why: ${shown[i]} overlaps ${shown[i - 1]}',
      );
    }
    expect(whole(tester, key('calendar-page-title')), isTrue, reason: why);
  }

  Future<CalendarMemory> narrow(
    WidgetTester tester,
    double width, {
    CalendarView view = CalendarView.day,
    Brightness brightness = Brightness.light,
    bool meetings = true,
    double height = 760,
    DateTime? day,
  }) async {
    final (:memory, log: _, times: _) = await pumpCalendarPage(
      tester,
      source: meetings ? await boardSource(tester) : null,
      view: view,
      day: day,
      brightness: brightness,
      size: Size(width, height),
      sidebar: false,
    );
    return memory;
  }

  group('the title takes the longest form that fits whole', () {
    testWidgets('a wide window says the whole day', (tester) async {
      await narrow(tester, 1100);
      expect(title(tester), 'Thursday 10 December');
    }, variant: onMac);

    testWidgets('400 wide never cuts it short', (tester) async {
      final semantics = tester.ensureSemantics();
      final memory = await narrow(tester, 400);
      expect(['Thu 10 Dec', 'Thu 10', '10'], contains(title(tester)));
      expect(whole(tester, key('calendar-page-title')), isTrue);
      expect(
        find.bySemanticsLabel(RegExp('Thursday 10 December')),
        findsWidgets,
        reason: 'a screen reader still hears the whole day',
      );
      semantics.dispose();
      memory.setView(CalendarView.week);
      await tester.pumpAndSettle();
      expect([
        '10–12 December 2026',
        '10–12 Dec',
        'Dec',
      ], contains(title(tester)));
      expect(whole(tester, key('calendar-page-title')), isTrue);
    }, variant: onMac);

    testWidgets('600 wide, the first window, shows it whole', (tester) async {
      await narrow(tester, 600);
      expect(whole(tester, key('calendar-page-title')), isTrue);
    }, variant: onMac);

    testWidgets('at the largest text it is still whole', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      // The hour grid's meetings overflow at 2× on main too; that is its
      // own fix, so this one is drawn without them.
      for (final view in CalendarView.values) {
        await narrow(tester, 600, view: view, meetings: false);
        expect(whole(tester, key('calendar-page-title')), isTrue);
      }
      // At 2x a 600 window is too narrow for seven days (KAP-1076).
      await narrow(tester, 600, view: CalendarView.week, meetings: false);
      expect(key('calendar-week-day-10'), findsOneWidget);
      expect(key('calendar-week-day-13'), findsNothing);
      expect(whole(tester, key('calendar-page-title')), isTrue);
    }, variant: onMac);

    testWidgets("it stands at 17, the page name's size, where its form fits "
        'whole at it, and a size down where only that keeps the weekday', (
      tester,
    ) async {
      double size() =>
          tester.widget<Text>(key('calendar-page-title')).style!.fontSize!;
      for (final width in [600.0, 716.0, 1100.0]) {
        await narrow(tester, width);
        expect(title(tester), 'Thursday 10 December', reason: '$width wide');
        expect(size(), 17, reason: '$width wide');
      }
      await narrow(tester, 400);
      expect(title(tester), 'Thu 10');
      expect(size(), 17);
      // Previous, Today and Next as one group leave the title these 10.
      await narrow(tester, 390);
      expect(title(tester), 'Thu 10');
      expect(size(), 15);
      await narrow(tester, 400, view: CalendarView.week);
      expect(title(tester), 'Dec');
      expect(size(), 17);
    }, variant: onMac);
  });

  group('Day, Week and Month', () {
    testWidgets('are a switch while it fits whole', (tester) async {
      await narrow(tester, 1100);
      for (final view in CalendarView.values) {
        expect(key('calendar-view-${view.name}'), findsOneWidget);
      }
      expect(key('calendar-view-menu'), findsNothing);
    }, variant: onMac);

    testWidgets('become one button naming the view where it doesn\'t, '
        'opening the three with a tick', (tester) async {
      final memory = await narrow(tester, 400);
      final button = key('calendar-view-menu');
      expect(button, findsOneWidget);
      expect(
        find.descendant(of: button, matching: find.text('Day')),
        findsOneWidget,
      );
      expect(key('calendar-view-week'), findsNothing);
      await tester.tap(button);
      await tester.pumpAndSettle();
      for (final view in CalendarView.values) {
        expect(key('calendar-view-${view.name}'), findsOneWidget);
      }
      // A window too narrow for seven days calls Week "3 days" (KAP-1076).
      expect(
        find.descendant(
          of: key('calendar-view-week'),
          matching: find.text(CalendarMemory.threeDaysLabel),
        ),
        findsOneWidget,
      );
      await tester.tap(key('calendar-view-week'));
      await tester.pumpAndSettle();
      expect(memory.view, CalendarView.week);
      expect(
        find.descendant(
          of: button,
          matching: find.text(CalendarMemory.threeDaysLabel),
        ),
        findsOneWidget,
      );
    }, variant: onMac);
  });

  group('Week\'s day headings', () {
    testWidgets('stand the weekday over the number where a column is too '
        'narrow for both', (tester) async {
      // Seven days narrowed by a pane beside them: a window too narrow
      // for seven shows three (KAP-1076), with room for both.
      final memory = await narrow(tester, 876, view: CalendarView.week);
      memory.pickOnPage(const TaskPick('call:Send the deck'));
      await tester.pumpAndSettle();
      expect(key('calendar-pane'), findsOneWidget);
      for (final day in [7, 8, 9, 10, 11, 12, 13]) {
        final heading = key('calendar-week-day-$day');
        expect(
          find.descendant(
            of: heading,
            matching: key('calendar-week-day-stacked-$day'),
          ),
          findsOneWidget,
          reason: '$day',
        );
      }
      final days = [
        for (final day in [7, 8, 9, 10, 11, 12, 13])
          tester.getRect(key('calendar-week-day-$day')),
      ];
      for (var i = 1; i < days.length; i++) {
        expect(days[i].left, greaterThanOrEqualTo(days[i - 1].right));
      }
    }, variant: onMac);

    testWidgets('keep them side by side where they fit', (tester) async {
      await narrow(tester, 1100, view: CalendarView.week);
      expect(
        find.byKey(const ValueKey('calendar-week-day-stacked-10')),
        findsNothing,
      );
    }, variant: onMac);
  });

  group('Week in a window too narrow for seven days (KAP-1076)', () {
    final desktops = TargetPlatformVariant({
      TargetPlatform.macOS,
      TargetPlatform.linux,
      TargetPlatform.windows,
    });

    /// The days Week shows, by their headings' day of the month.
    List<int> days() => [
      for (var day = 1; day <= 31; day++)
        if (key('calendar-week-day-$day').evaluate().isNotEmpty) day,
    ];

    for (final (width, shown) in [
      (400.0, [10, 11, 12]),
      (500.0, [10, 11, 12]),
      (600.0, [7, 8, 9, 10, 11, 12, 13]),
      (900.0, [7, 8, 9, 10, 11, 12, 13]),
    ]) {
      testWidgets('${width.toInt()} wide shows ${shown.length} days', (
        tester,
      ) async {
        final memory = await narrow(tester, width, view: CalendarView.week);
        expect(days(), shown);
        expect(memory.threeDays, shown.length == 3);
        if (key('calendar-view-menu').evaluate().isNotEmpty) {
          expect(
            find.descendant(
              of: key('calendar-view-menu'),
              matching: find.text(
                shown.length == 3 ? CalendarMemory.threeDaysLabel : 'Week',
              ),
            ),
            findsOneWidget,
          );
        } else {
          expect(find.text('Week'), findsOneWidget);
        }
        rowWhole(tester, '${width.toInt()}');
      }, variant: desktops);
    }

    testWidgets('on an iPad, 400 wide still shows the whole week', (
      tester,
    ) async {
      await narrow(tester, 400, view: CalendarView.week);
      expect(days(), [7, 8, 9, 10, 11, 12, 13]);
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testWidgets('the arrows move by three days, Today comes back, and a '
        'wider window shows the week the days are in', (tester) async {
      final memory = await narrow(tester, 400, view: CalendarView.week);
      await tester.tap(key('calendar-step-1'));
      await tester.pumpAndSettle();
      expect(days(), [13, 14, 15]);
      expect(memory.day, DateTime(2026, 12, 13));
      for (var i = 0; i < 2; i++) {
        await tester.tap(key('calendar-step--1'));
        await tester.pumpAndSettle();
      }
      expect(days(), [7, 8, 9]);
      await tester.tap(key('calendar-today'));
      await tester.pumpAndSettle();
      expect(days(), [10, 11, 12]);

      await tester.tap(key('calendar-step-1'));
      await tester.pumpAndSettle();
      await tester.tap(key('calendar-step-1'));
      await tester.pumpAndSettle();
      expect(days(), [16, 17, 18]);
      tester.view.physicalSize = const Size(900, 760);
      await tester.pumpAndSettle();
      expect(days(), [14, 15, 16, 17, 18, 19, 20]);
      expect(memory.threeDays, isFalse);
      tester.view.physicalSize = const Size(400, 760);
      await tester.pumpAndSettle();
      expect(days(), [16, 17, 18], reason: 'narrowed, from the same day');
    }, variant: onMac);

    testWidgets('All day holds each of the three days and Ana\'s birthday, '
        'and a task or note dragged to another day goes there', (tester) async {
      final (memory: _, :log, :times) = await pumpCalendarPage(
        tester,
        source: await boardSource(tester),
        view: CalendarView.week,
        size: const Size(400, 2000),
        sidebar: false,
      );
      for (final day in [10, 11, 12]) {
        expect(
          key('calendar-all-day-${DateTime(2026, 12, day).toIso8601String()}'),
          findsOneWidget,
        );
      }
      expect(find.text("Ana's birthday"), findsOneWidget);

      final friday = DateTime(2026, 12, 11);
      final hours = key('calendar-hours-${friday.toIso8601String()}');
      final to =
          tester.getTopLeft(hours) +
          Offset(tester.getSize(hours).width / 2, 15 * 46 + 4);
      await tester.timedDragFrom(
        tester.getCenter(key('calendar-task-call:Send the deck')),
        to - tester.getCenter(key('calendar-task-call:Send the deck')),
        const Duration(milliseconds: 400),
      );
      await tester.pumpAndSettle();
      expect(times.taskWrites.last.$1, 'Send the deck');
      expect(times.taskWrites.last.$2?.day, friday);
      expect(times.taskWrites.last.$2?.minute, 900);

      final saturday = DateTime(2026, 12, 12);
      final allDay = key('calendar-all-day-${saturday.toIso8601String()}');
      final quote = key('calendar-note-quote');
      await tester.timedDragFrom(
        tester.getCenter(quote),
        tester.getCenter(allDay) - tester.getCenter(quote),
        const Duration(milliseconds: 400),
      );
      await tester.pumpAndSettle();
      expect(times.noteWrites.last, ('quote', saturday, null));
    }, variant: onMac);

    testWidgets('meetings at the same time stand side by side in their day', (
      tester,
    ) async {
      await narrow(tester, 400, view: CalendarView.week, height: 2000);
      final design = tester.getRect(find.text('Design review: Calendar'));
      final hiring = tester.getRect(find.text('Hiring panel'));
      final thursday = tester.getRect(
        key('calendar-hours-${calendarToday.toIso8601String()}'),
      );
      expect(design.overlaps(hiring), isFalse);
      expect(design.right, lessThanOrEqualTo(hiring.left + 0.5));
      for (final words in [design, hiring]) {
        expect(words.left, greaterThanOrEqualTo(thursday.left));
        expect(words.right, lessThanOrEqualTo(thursday.right + 0.5));
      }
    }, variant: onMac);

    testWidgets('400 wide, a title too narrow for one of its words keeps it '
        'whole on one line, cut with an ellipsis, and no line of a meeting '
        'breaks inside a word', (tester) async {
      await narrow(tester, 400, view: CalendarView.week);
      final design = tester.renderObject<RenderParagraph>(
        find.text('Design review: Calendar'),
      );
      expect(design.maxLines, 1, reason: '"Desi" / "gn" before');
      for (final element in find.byType(Text).evaluate()) {
        final text = element.widget as Text;
        final words = text.data;
        if (words == null || !words.contains(' ')) continue;
        final paragraph = element.renderObject! as RenderParagraph;
        if ((paragraph.maxLines ?? 2) < 2) continue;
        final boxes = paragraph.getBoxesForSelection(
          TextSelection(baseOffset: 0, extentOffset: words.length),
        );
        final tops = {for (final box in boxes) box.top}.toList()..sort();
        for (final top in tops.skip(1)) {
          final start = paragraph
              .getPositionForOffset(Offset(0, top + 1))
              .offset;
          if (start <= 0 || start >= words.length) continue;
          expect(
            words[start - 1] == ' ' || words[start] == ' ',
            isTrue,
            reason: '"$words" breaks at $start',
          );
        }
      }
    }, variant: onMac);

    testWidgets('at the largest text, 400 and 500 wide show three days with '
        'every heading and the row whole', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      for (final width in [400.0, 500.0]) {
        // As above, the grid's meetings overflow at 2x on main too.
        await narrow(tester, width, view: CalendarView.week, meetings: false);
        expect(days(), [10, 11, 12], reason: '$width');
        for (final day in [10, 11, 12]) {
          for (final words
              in find
                  .descendant(
                    of: key('calendar-week-day-$day'),
                    matching: find.byType(Text),
                  )
                  .evaluate()) {
            expect(
              whole(tester, find.byWidget(words.widget)),
              isTrue,
              reason: '$width, $day',
            );
          }
        }
        rowWhole(tester, '$width');
        expect(tester.takeException(), isNull);
      }
    }, variant: onMac);
  });

  group('Day in a page of one column (KAP-1051)', () {
    Finder list() =>
        key('calendar-day-list-${calendarToday.toIso8601String()}');

    /// Every name the day shows: its tasks, meetings and notes.
    const names = [
      'Review KAP-598',
      'Move the notes into the release page',
      'Send the deck',
      'Standup',
      'Pricing review with Arjun',
      'Design review: Calendar',
      'Hiring panel',
      'Quote for the deck',
    ];

    for (final scale in [1.0, 1.3, 2.0]) {
      testWidgets('at ${scale}x text, 400 and 500 wide are one list with '
          'every name whole, wrapping where it must', (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        for (final width in [400.0, 500.0]) {
          await narrow(tester, width, height: 4000);
          expect(key('calendar-day-divider'), findsNothing, reason: '$width');
          expect(list(), findsOneWidget, reason: '$width');
          for (final name in names) {
            final shown = find.descendant(
              of: list(),
              matching: find.text(name),
            );
            expect(shown, findsWidgets, reason: '$name at $width');
            for (final each in shown.evaluate()) {
              final paragraph = tester.renderObject<RenderParagraph>(
                find.descendant(
                  of: find.byWidget(each.widget),
                  matching: find.byType(RichText),
                ),
              );
              expect(
                paragraph.didExceedMaxLines,
                isFalse,
                reason: '$name at $width, ${scale}x',
              );
              expect(
                paragraph.size.width,
                lessThanOrEqualTo(tester.getSize(list()).width),
              );
            }
          }
          expect(tester.takeException(), isNull);
        }
      }, variant: onMac);
    }

    group('it opens as the grid does, today at now', () {
      /// 3 PM on the board's day, with a meeting at 2 and 2:30.
      final threePm = DateTime(2026, 12, 10, 15);

      Future<CalendarMemory> at3(
        WidgetTester tester,
        double width, {
        CalendarView view = CalendarView.day,
        double height = 760,
      }) async {
        final (:memory, log: _, times: _) = await pumpCalendarPage(
          tester,
          source: await boardSource(tester),
          view: view,
          size: Size(width, height),
          sidebar: false,
          now: () => threePm,
        );
        return memory;
      }

      Finder dayList(DateTime day) =>
          key('calendar-day-list-${day.toIso8601String()}');
      Rect hour(WidgetTester tester, int at) =>
          tester.getRect(key('calendar-day-hour-drop-$at'));

      /// That the list of [day] shows [at] o'clock, and with [before] a
      /// little of the hour before it, else starts at it; or, where the day
      /// is too short to bring it up there and it shows from the top, opens
      /// at the top, unless it must have [scrolled].
      void opensAt(
        WidgetTester tester,
        DateTime day,
        int at, {
        required bool before,
        bool scrolled = false,
        String? why,
      }) {
        final view = tester.getRect(dayList(day));
        final top = view.top + 6;
        final position = tester
            .state<ScrollableState>(
              find
                  .descendant(
                    of: dayList(day),
                    matching: find.byType(Scrollable),
                  )
                  .first,
            )
            .position;
        final end = position.pixels >= position.maxScrollExtent;
        expect(
          hour(tester, at).top,
          greaterThanOrEqualTo(view.top),
          reason: why,
        );
        expect(hour(tester, at).bottom, lessThan(view.bottom), reason: why);
        if (!scrolled && position.pixels == 0) {
          expect(
            find.descendant(
              of: dayList(day),
              matching: find.text(day == calendarToday ? 'Today' : 'All day'),
            ),
            findsWidgets,
            reason: '$why: the day\'s head shows',
          );
          return;
        }
        if (before) {
          expect(hour(tester, at - 1).bottom, greaterThan(top), reason: why);
          expect(hour(tester, at).top, greaterThan(top), reason: why);
          expect(
            hour(tester, 0).bottom,
            lessThanOrEqualTo(view.top),
            reason: '$why: midnight is scrolled past',
          );
        } else if (!end) {
          expect(
            hour(tester, at).top,
            moreOrLessEquals(view.top, epsilon: 1),
            reason: why,
          );
        }
        if (position.maxScrollExtent > 0) {
          expect(position.pixels, greaterThan(0), reason: why);
        }
      }

      for (final (width, scale, height) in const [
        (400.0, 1.0, 500.0),
        (400.0, 2.0, 760.0),
        (600.0, 2.0, 760.0),
        (800.0, 2.0, 760.0),
      ]) {
        testWidgets('${width.toInt()} x ${height.toInt()} at ${scale}x text, '
            'Day at 3 PM opens at 3 PM, not at midnight', (t) async {
          t.platformDispatcher.textScaleFactorTestValue = scale;
          addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
          await at3(t, width, height: height);
          expect(dayList(calendarToday), findsOneWidget);
          opensAt(
            t,
            calendarToday,
            15,
            before: true,
            scrolled: true,
            why: '$width, ${scale}x',
          );
          expect(t.takeException(), isNull);
        }, variant: onMac);
      }

      testWidgets('400 x 760: at 10:40, where now and the hour after show '
          'from the top, today opens at its head with its own items; at '
          '9 PM, at now', (t) async {
        for (final (now, head) in [
          (calendarNow, true),
          (DateTime(2026, 12, 10, 21), false),
        ]) {
          await pumpCalendarPage(
            t,
            source: await boardSource(t),
            size: const Size(400, 760),
            sidebar: false,
            now: () => now,
          );
          final position = t
              .state<ScrollableState>(
                find
                    .descendant(
                      of: dayList(calendarToday),
                      matching: find.byType(Scrollable),
                    )
                    .first,
              )
              .position;
          final view = t.getRect(dayList(calendarToday));
          final at = now.hour;
          if (head) {
            expect(position.pixels, 0, reason: '$now');
            for (final words in ['Today', 'All day', 'Anytime']) {
              expect(
                t
                    .getRect(
                      find
                          .descendant(
                            of: dayList(calendarToday),
                            matching: find.text(words),
                          )
                          .first,
                    )
                    .top,
                greaterThanOrEqualTo(view.top),
                reason: '$words at $now',
              );
            }
            expect(hour(t, at + 1).bottom, lessThanOrEqualTo(view.bottom));
          } else {
            expect(position.pixels, greaterThan(0), reason: '$now');
            expect(hour(t, at).top, greaterThanOrEqualTo(view.top));
            expect(hour(t, at).bottom, lessThan(view.bottom));
            expect(hour(t, 0).bottom, lessThanOrEqualTo(view.top));
          }
          await t.pumpWidget(const SizedBox());
        }
      }, variant: onMac);

      testWidgets('a day too short to bring 3 PM up opens at its head, '
          'where 3 PM already shows', (t) async {
        await at3(t, 400);
        final position = t
            .state<ScrollableState>(
              find
                  .descendant(
                    of: dayList(calendarToday),
                    matching: find.byType(Scrollable),
                  )
                  .first,
            )
            .position;
        expect(position.maxScrollExtent, greaterThan(0));
        expect(position.pixels, 0);
        final view = t.getRect(dayList(calendarToday));
        expect(hour(t, 15).bottom, lessThanOrEqualTo(view.bottom));
        expect(
          t
              .getRect(
                find.descendant(
                  of: dayList(calendarToday),
                  matching: find.text('Today'),
                ),
              )
              .top,
          greaterThanOrEqualTo(view.top),
        );
      }, variant: onMac);

      testWidgets('600 wide at the default text keeps the grid, which '
          'shows 3 PM too', (t) async {
        await at3(t, 600);
        expect(dayList(calendarToday), findsNothing);
        final grid = find.ancestor(
          of: find.text('15:00'),
          matching: find.byType(SingleChildScrollView),
        );
        expect(
          t.getRect(find.text('15:00')).bottom,
          lessThanOrEqualTo(t.getRect(grid.first).bottom),
        );
      }, variant: onMac);

      testWidgets('another day with something all day opens at its head, '
          'All day in view; one without still opens at 8 (KAP-1051 N1)', (
        t,
      ) async {
        final (:memory, log: _, times: _) = await pumpCalendarPage(
          t,
          source: await boardSource(t),
          day: calendarToday,
          size: const Size(400, 760),
          sidebar: false,
          now: () => DateTime(2026, 12, 9, 10, 40),
        );
        final view = t.getRect(dayList(calendarToday));
        ScrollPosition position(DateTime day) => t
            .state<ScrollableState>(
              find
                  .descendant(
                    of: dayList(day),
                    matching: find.byType(Scrollable),
                  )
                  .first,
            )
            .position;
        expect(position(calendarToday).maxScrollExtent, greaterThan(0));
        expect(position(calendarToday).pixels, 0);
        for (final words in ['All day', "Ana's birthday"]) {
          expect(
            t
                .getRect(
                  find
                      .descendant(
                        of: dayList(calendarToday),
                        matching: find.text(words),
                      )
                      .first,
                )
                .top,
            greaterThanOrEqualTo(view.top),
            reason: words,
          );
        }

        final next = DateTime(2026, 12, 11);
        memory.step(1);
        await t.pumpAndSettle();
        opensAt(t, next, 8, before: false, why: 'nothing all day');
      }, variant: onMac);

      testWidgets('the arrows and a day clicked in Month open another day '
          'where the grid starts it, and Today goes back to now', (t) async {
        final memory = await at3(t, 400);
        final tomorrow = DateTime(2026, 12, 11);
        memory.step(1);
        await t.pumpAndSettle();
        opensAt(t, tomorrow, 8, before: false, why: 'the arrow');
        memory.showToday();
        await t.pumpAndSettle();
        opensAt(t, calendarToday, 15, before: true, why: 'Today');

        memory.setView(CalendarView.month);
        await t.pumpAndSettle();
        await t.tap(key('calendar-month-date-12-14'));
        await t.pumpAndSettle();
        expect(memory.view, CalendarView.day);
        opensAt(t, DateTime(2026, 12, 14), 8, before: false, why: 'Month');
      }, variant: onMac);

      testWidgets('once scrolled, nothing pulls it back: not the minute '
          'turning, nor a pane opened over it and closed', (t) async {
        var now = threePm;
        final (:memory, log: _, times: _) = await pumpCalendarPage(
          t,
          source: await boardSource(t),
          size: const Size(400, 760),
          sidebar: false,
          now: () => now,
        );
        await t.drag(dayList(calendarToday), const Offset(0, 300));
        await t.pumpAndSettle();
        final left = hour(t, 15).top;

        now = threePm.add(const Duration(hours: 1));
        memory.setDivider(memory.divider);
        await t.pump(const Duration(minutes: 1));
        await t.pumpAndSettle();
        expect(hour(t, 15).top, moreOrLessEquals(left, epsilon: 0.5));

        memory.pickOnPage(const TaskPick('call:Send the deck'));
        await t.pumpAndSettle();
        expect(key('calendar-pane'), findsOneWidget);
        memory.pickOnPage(null);
        await t.pumpAndSettle();
        expect(hour(t, 15).top, moreOrLessEquals(left, epsilon: 0.5));
      }, variant: onMac);

      testWidgets('never scrolled, it stays at the hour it opened at as '
          'the clock turns past the next', (t) async {
        var now = threePm;
        final (:memory, log: _, times: _) = await pumpCalendarPage(
          t,
          source: await boardSource(t),
          size: const Size(400, 500),
          sidebar: false,
          now: () => now,
        );
        final opened = hour(t, 15).top;
        now = DateTime(2026, 12, 10, 16, 5);
        memory.setDivider(memory.divider);
        await t.pump(const Duration(minutes: 1));
        await t.pumpAndSettle();
        expect(hour(t, 15).top, moreOrLessEquals(opened, epsilon: 0.5));
      }, variant: onMac);

      testWidgets('a day with meetings and no task or note only says what '
          'to drag, never that nothing is on it', (t) async {
        await pumpCalendarPage(
          t,
          source: await boardSource(t),
          own: (agenda: agendaOf(), times: FakeCalendarTimes()),
          size: const Size(400, 760),
          sidebar: false,
          now: () => threePm,
        );
        expect(find.text('Standup'), findsOneWidget);
        expect(find.text('Drag a task from To plan onto an hour.'), findsOne);
        expect(find.text('Nothing on this day'), findsNothing);
      }, variant: onMac);

      testWidgets('a day with no task or note says what to drag onto it, '
          'from To plan, as the two columns do', (t) async {
        final memory = await at3(t, 400);
        const hint = 'Drag a task from To plan onto an hour.';
        expect(find.text(hint), findsNothing, reason: 'today has tasks');
        memory.step(5);
        await t.pumpAndSettle();
        expect(find.text(hint), findsOneWidget);
        expect(find.text('Nothing on this day'), findsOneWidget);
        expect(
          t.getRect(find.text(hint)).bottom,
          lessThanOrEqualTo(760),
          reason: 'on screen wherever the hours open',
        );
        expect(t.takeException(), isNull);
      }, variant: onMac);
    });

    testWidgets('600 wide keeps its two columns at the default text', (
      tester,
    ) async {
      await narrow(tester, 600);
      expect(key('calendar-day-divider'), findsOneWidget);
      expect(list(), findsNothing);
    }, variant: onMac);

    testWidgets('a window dragged across the line settles on one side of it, '
        'two columns coming back only some way past where they went', (
      tester,
    ) async {
      await narrow(tester, 600);
      bool one() => list().evaluate().isNotEmpty;
      Future<void> size(double width) async {
        tester.view.physicalSize = Size(width, 760);
        await tester.pumpAndSettle();
      }

      for (final (width, expected) in const [
        (520.0, false),
        (505.0, true),
        (515.0, true),
        (525.0, true),
        (535.0, false),
        (515.0, false),
        (505.0, true),
      ]) {
        await size(width);
        expect(one(), expected, reason: '$width');
      }
    }, variant: onMac);

    testWidgets('every hour takes a drop, as on the grid: a task dropped on '
        '15:00 goes there, and on All day loses its hour', (tester) async {
      final (:memory, :log, :times) = await pumpCalendarPage(
        tester,
        view: CalendarView.day,
        size: const Size(400, 2000),
        sidebar: false,
      );
      final review = key('calendar-task-standup:Review KAP-598');
      final hour = key('calendar-day-hour-15');
      await tester.ensureVisible(hour);
      await tester.pumpAndSettle();
      await tester.timedDragFrom(
        tester.getCenter(review),
        tester.getCenter(hour) - tester.getCenter(review),
        const Duration(milliseconds: 400),
      );
      await tester.pumpAndSettle();
      expect(times.taskWrites.last.$1, 'Review KAP-598');
      expect(times.taskWrites.last.$2?.minute, 900);
      expect(times.taskWrites.last.$2?.day, calendarToday);

      final deck = key('calendar-task-call:Send the deck');
      final allDay = key(
        'calendar-day-all-day-${calendarToday.toIso8601String()}',
      );
      await tester.timedDragFrom(
        tester.getCenter(deck),
        tester.getCenter(allDay) - tester.getCenter(deck),
        const Duration(milliseconds: 400),
      );
      await tester.pumpAndSettle();
      expect(log.onDays, [('Send the deck', calendarToday)]);
      expect(memory.pagePick, isNull, reason: 'a drop opens nothing');
    }, variant: onMac);

    testWidgets('a click on an empty hour adds there, and a right-click on a '
        'task opens its menu', (tester) async {
      final (memory: _, :log, times: _) = await pumpCalendarPage(
        tester,
        size: const Size(400, 2000),
        sidebar: false,
      );
      await tester.tap(key('calendar-day-hour-17'));
      await tester.pumpAndSettle();
      final when = log.whens.single as WhenForNew;
      expect((when.day, when.minute), (calendarToday, 17 * 60));
      await rightClick(tester, key('calendar-task-call:Send the deck'));
      expect(log.menus, ['Send the deck']);
    }, variant: onMac);

    for (final view in CalendarView.values) {
      testWidgets('in ${view.name}, an open item takes the whole page, with '
          'the way back and Esc returning to the view as it was', (
        tester,
      ) async {
        final memory = await narrow(tester, 400, view: view, height: 1000);
        memory.pickOnPage(const TaskPick('call:Send the deck'));
        await tester.pumpAndSettle();
        expect(
          tester.getRect(key('calendar-pane')),
          tester.getRect(find.byType(CalendarPageBody)),
        );
        expect(key('calendar-day-divider'), findsNothing);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(memory.pagePick, isNull);
        expect(key('calendar-pane'), findsNothing);

        memory.pickOnPage(const TaskPick('call:Send the deck'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('‹ Thu 10 Dec'));
        await tester.pumpAndSettle();
        expect(memory.pagePick, isNull);
      }, variant: onMac);
    }

    testWidgets('a meeting and a note with a time open their panes over the '
        'page from the list', (tester) async {
      final memory = await narrow(tester, 400, height: 2000);
      await tester.tap(
        find.descendant(of: list(), matching: find.text('Standup')),
      );
      await tester.pumpAndSettle();
      expect(memory.pagePick, isA<MeetingPick>());
      expect(key('calendar-pane'), findsOneWidget);
      memory.pickOnPage(null);
      await tester.pumpAndSettle();
      await tester.tap(key('calendar-note-quote'));
      await tester.pumpAndSettle();
      expect(memory.pagePick, const NotePick('quote'));
      expect(key('calendar-pane'), findsOneWidget);
    }, variant: onMac);
  });

  group('on Linux and Windows, where the way to the list starts the row and '
      'Windows\' own buttons end it', () {
    final others = TargetPlatformVariant({
      TargetPlatform.linux,
      TargetPlatform.windows,
    });

    testWidgets('400 wide, every view shows its button whole, with the title '
        'and the ways through time whole beside it', (tester) async {
      for (final view in CalendarView.values) {
        // Month's cells run out of height in a short window on main as well;
        // that isn't this row's, so it is drawn taller.
        await narrow(tester, 400, view: view, height: 1000);
        final row = tester.getRect(find.byType(PageToolbar));
        final button = key('calendar-view-menu');
        expect(button, findsOneWidget, reason: '$view');
        final label = find.descendant(
          of: button,
          matching: find.text(
            view == CalendarView.week
                ? CalendarMemory.threeDaysLabel
                : view.label,
          ),
        );
        expect(whole(tester, label), isTrue, reason: '$view');
        expect(whole(tester, key('calendar-page-title')), isTrue);
        final shown = [
          key('page-show-list'),
          key('calendar-page-title'),
          button,
          key('calendar-step--1'),
          key('calendar-today'),
          key('calendar-step-1'),
          key('page-more'),
        ].where((finder) => finder.evaluate().isNotEmpty).toList();
        final rects = [for (final each in shown) tester.getRect(each)];
        for (final rect in rects) {
          expect(rect.left, greaterThanOrEqualTo(row.left), reason: '$view');
          expect(rect.right, lessThanOrEqualTo(row.right), reason: '$view');
        }
        for (var i = 1; i < rects.length; i++) {
          expect(
            rects[i].left,
            greaterThanOrEqualTo(rects[i - 1].right),
            reason: '$view: ${shown[i]} overlaps ${shown[i - 1]}',
          );
        }
        final label0 = tester.getRect(label);
        final box = tester.getRect(button);
        expect(label0.left, greaterThanOrEqualTo(box.left), reason: '$view');
      }
    }, variant: others);

    testWidgets('400 wide, a month in another year still has a title, its '
        'year only where it fits', (tester) async {
      for (final view in [CalendarView.week, CalendarView.month]) {
        await narrow(
          tester,
          400,
          view: view,
          day: DateTime(2027, 1, 14),
          height: 1000,
        );
        expect(
          ['January 2027', 'Jan 2027', 'Jan'],
          contains(title(tester)),
          reason: '$view',
        );
        rowWhole(tester, '$view');
        // As in this year: the title shortens before the ways through
        // time leave a row that has room for them.
        if (defaultTargetPlatform == TargetPlatform.linux) {
          expect(key('calendar-today'), findsOneWidget, reason: '$view');
        }
      }
    }, variant: others);

    testWidgets(
      'beside Windows\' own buttons at 400, the ways through time are in '
      'the button\'s menu',
      (tester) async {
        final memory = await narrow(tester, 400);
        expect(key('calendar-today'), findsNothing);
        expect(key('calendar-step-1'), findsNothing);
        await tester.tap(key('calendar-view-menu'));
        await tester.pumpAndSettle();
        expect(key('calendar-view-today'), findsOneWidget);
        expect(key('calendar-view-previous'), findsOneWidget);
        await tester.tap(key('calendar-view-next'));
        await tester.pumpAndSettle();
        expect(memory.day, DateTime(2026, 12, 11));
      },
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
    );

    testWidgets(
      'beside Windows\' own buttons at 400, the title never lies over the '
      'view\'s button at any text size: where even the button leaves the '
      'title no room, Day, Week and Month and the ways through time move '
      'into More',
      (tester) async {
        final source = await boardSource(tester);
        final inMore = <String>{};
        for (final scale in const [1.0, 1.15, 1.3, 1.5, 2.0, 2.25 * 1.2]) {
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          for (final view in CalendarView.values) {
            final (:memory, log: _, times: _) = await pumpCalendarPage(
              tester,
              source: source,
              view: view,
              size: const Size(400, 760),
              sidebar: false,
            );
            final why = '${view.label} at ${scale}x';
            rowWhole(tester, why);
            expect(tester.takeException(), isNull, reason: why);
            final button = key('calendar-view-menu');
            if (button.evaluate().isNotEmpty) {
              // Whole within the row's end, nothing of it clipped away.
              final end = find.ancestor(
                of: button,
                matching: find.byType(RowEnd),
              );
              expect(
                tester.getRect(button).left,
                greaterThanOrEqualTo(tester.getRect(end).left),
                reason: why,
              );
              expect(whole(tester, button), isTrue, reason: why);
              continue;
            }
            inMore.add(why);
            await tester.tap(key('page-more'));
            await tester.pumpAndSettle();
            for (final line in [
              ...CalendarView.values.map((view) => view.name),
              'previous',
              'today',
              'next',
            ]) {
              expect(
                key('page-more-calendar-view-$line'),
                findsOneWidget,
                reason: why,
              );
            }
            expect(
              key('page-more-calendar-settings'),
              findsOneWidget,
              reason: why,
            );
            final other = CalendarView.values[(view.index + 1) % 3];
            await tester.tap(key('page-more-calendar-view-${other.name}'));
            await tester.pumpAndSettle();
            expect(memory.view, other, reason: why);
            final day = memory.day;
            await tester.tap(key('page-more'));
            await tester.pumpAndSettle();
            await tester.tap(key('page-more-calendar-view-next'));
            await tester.pumpAndSettle();
            expect(memory.day, isNot(day), reason: why);
            rowWhole(tester, '$why, after');
          }
        }
        tester.platformDispatcher.clearTextScaleFactorTestValue();
        // At the default text every view keeps its button, whole; the
        // button leaves only where it can't fit.
        expect(inMore.where((why) => why.endsWith(' 1.0x')), isEmpty);
        expect(inMore, contains('Month at ${2.25 * 1.2}x'));
      },
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
    );

    for (final platform in [TargetPlatform.linux, TargetPlatform.windows]) {
      testWidgets('400_week golden on ${platform.name}', (tester) async {
        await narrow(tester, 400, view: CalendarView.week);
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile(
            'goldens/calendar_narrow_${platform.name}_400_week_light.png',
          ),
        );
      }, variant: TargetPlatformVariant.only(platform));
    }
  });

  group('goldens', () {
    for (final width in [400.0, 600.0]) {
      for (final brightness in Brightness.values) {
        for (final view in [CalendarView.day, CalendarView.week]) {
          final name = '${width.toInt()}_${view.name}_${brightness.name}';
          testWidgets(name, (tester) async {
            await narrow(tester, width, view: view, brightness: brightness);
            await expectLater(
              find.byType(MaterialApp),
              matchesGoldenFile('goldens/calendar_narrow_macos_$name.png'),
            );
          }, variant: onMac);
        }
      }
    }
  });
  testWidgets('400 wide, a Month day with more than its cell holds shows '
      'what fits and counts the rest on one line, cutting nothing', (
    tester,
  ) async {
    final cell = key(
      'calendar-month-day-${calendarToday.month}-${calendarToday.day}',
    );
    final more = find.descendant(
      of: cell,
      matching: find.textContaining(RegExp(r'^\+\d+( more)?$')),
    );

    /// The day's lines shown, and the count under them.
    (int, int) shown() {
      final texts = find.descendant(of: cell, matching: find.byType(Text));
      final count = tester.widget<Text>(more).data!;
      return (
        texts.evaluate().length - 2,
        int.parse(count.split(' ').first.substring(1)),
      );
    }

    final seen = <double, (int, int)>{};
    for (final height in [1000.0, 760.0, 600.0]) {
      await narrow(tester, 400, view: CalendarView.month, height: height);
      expect(tester.takeException(), isNull, reason: '$height tall');
      expect(more, findsOneWidget, reason: '$height tall');
      final day = tester.getRect(cell);
      final count = tester.getRect(more);
      expect(
        count.bottom,
        lessThanOrEqualTo(day.bottom),
        reason: '$height tall: the count at $count, the day at $day',
      );
      expect(count.height, lessThan(20), reason: '$height tall: one line');
      // A screen reader hears the words, even where only "+n" is drawn.
      final drawn = tester.widget<Text>(more);
      expect(
        drawn.semanticsLabel,
        '${drawn.data!.split(' ').first.substring(1)} more',
        reason: '$height tall',
      );
      seen[height] = shown();
    }
    final (tallLines, tallMore) = seen[1000]!;
    expect(tallLines, 4);
    for (final MapEntry(key: height, value: (lines, rest)) in seen.entries) {
      expect(lines + rest, tallLines + tallMore, reason: '$height tall');
    }
    expect(seen[600]!.$1, lessThan(4));
  }, variant: onMac);

  for (final view in CalendarView.values) {
    testWidgets('in ${view.name} at 400, Tab from the pane that takes the page '
        'never reaches the view hidden under it', (tester) async {
      final (:memory, log: _, times: _) = await pumpCalendarPage(
        tester,
        view: view,
        size: const Size(400, 1000),
        sidebar: false,
      );
      memory.pickOnPage(const TaskPick('call:Send the deck'));
      await tester.pumpAndSettle();
      for (var i = 0; i < 40; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        final focused = FocusManager.instance.primaryFocus?.context;
        if (focused == null) continue;
        var hidden = false;
        focused.visitAncestorElements((element) {
          final widget = element.widget;
          if (widget is Offstage && widget.offstage) hidden = true;
          return !hidden;
        });
        expect(hidden, isFalse, reason: 'Tab ${i + 1}: $focused');
      }
      expect(memory.pagePick, isNotNull);
    }, variant: onMac);
  }
}
