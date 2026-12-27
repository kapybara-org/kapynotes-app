import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ui/calendar/calendar_memory.dart';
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

  Future<CalendarMemory> narrow(
    WidgetTester tester,
    double width, {
    CalendarView view = CalendarView.day,
    Brightness brightness = Brightness.light,
    bool meetings = true,
  }) async {
    final (:memory, log: _, times: _) = await pumpCalendarPage(
      tester,
      source: meetings ? await boardSource(tester) : null,
      view: view,
      brightness: brightness,
      size: Size(width, 760),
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
      expect(['Thu 10 Dec', 'Thu 10'], contains(title(tester)));
      expect(whole(tester, key('calendar-page-title')), isTrue);
      expect(
        find.bySemanticsLabel(RegExp('Thursday 10 December')),
        findsWidgets,
        reason: 'a screen reader still hears the whole day',
      );
      semantics.dispose();
      memory.setView(CalendarView.week);
      await tester.pumpAndSettle();
      expect(['December 2026', 'Dec 2026'], contains(title(tester)));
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
}
