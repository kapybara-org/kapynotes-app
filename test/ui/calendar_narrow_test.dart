import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ui/calendar/calendar_memory.dart';
import 'package:kapy_notes/ui/chrome_capsule.dart' show RowEnd;
import 'package:kapy_notes/ui/page_toolbar.dart' show PageToolbar;
import 'package:material_ui/material_ui.dart';

import '../test_fonts.dart';
import 'calendar_harness.dart';

/// The Calendar in a narrow window, as the window lays it out with the list
/// hidden (KAP-1036): every word whole, nothing run together.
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
      expect(['December 2026', 'Dec 2026', 'Dec'], contains(title(tester)));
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
      await narrow(tester, 600, view: CalendarView.week, meetings: false);
      expect(key('calendar-week-day-stacked-10'), findsOneWidget);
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
      await tester.tap(key('calendar-view-week'));
      await tester.pumpAndSettle();
      expect(memory.view, CalendarView.week);
      expect(
        find.descendant(of: button, matching: find.text('Week')),
        findsOneWidget,
      );
    }, variant: onMac);
  });

  group('Week\'s day headings', () {
    testWidgets('stand the weekday over the number where a column is too '
        'narrow for both', (tester) async {
      await narrow(tester, 400, view: CalendarView.week);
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

  group('Day\'s task rows', () {
    testWidgets('lead with the task\'s name: Anytime goes, and an hour moves '
        'under it', (tester) async {
      await narrow(tester, 400);
      final review = key('calendar-day-task-standup:Review KAP-598');
      await tester.ensureVisible(review);
      expect(
        find.descendant(of: review, matching: find.text('Review KAP-598')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: review, matching: find.text('Anytime')),
        findsNothing,
      );
      final deck = find.ancestor(
        of: find.descendant(
          of: find.byType(Scrollable).last,
          matching: find.text('Send the deck'),
        ),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget.key is ValueKey<String> &&
              (widget.key! as ValueKey<String>).value.startsWith(
                'calendar-day-task-',
              ) &&
              !(widget.key! as ValueKey<String>).value.contains('-when-'),
        ),
      );
      final name = find.descendant(
        of: deck,
        matching: find.text('Send the deck'),
      );
      final hour = find.descendant(of: deck, matching: find.text('12:00'));
      expect(name, findsOneWidget);
      expect(hour, findsOneWidget);
      expect(
        tester.getTopLeft(hour).dy,
        greaterThanOrEqualTo(tester.getBottomLeft(name).dy),
      );
      expect(whole(tester, name), isTrue);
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
          matching: find.text(view.label),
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
}
