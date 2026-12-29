import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/calendar/calendar_source.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/ui/calendar/calendar_memory.dart';
import 'package:kapy_notes/ui/calendar/calendar_panel.dart';
import 'package:kapy_notes/ui/calendar/calendar_parts.dart';
import 'package:material_ui/material_ui.dart';

import '../test_fonts.dart';
import 'calendar_harness.dart';

/// The device's wall clock: [start], moved on by the test's own time and by
/// [zone] once the device has changed time zone.
class FakeWallClock {
  FakeWallClock(WidgetTester tester, this.start)
    : _binding = tester.binding,
      _from = tester.binding.clock.now();

  final TestWidgetsFlutterBinding _binding;
  final DateTime _from;
  final DateTime start;
  Duration zone = Duration.zero;

  DateTime now() => start.add(_binding.clock.now().difference(_from)).add(zone);

  /// How long until the minute turns.
  Duration get toMinute {
    const minute = Duration.microsecondsPerMinute;
    return Duration(
      microseconds: minute - now().microsecondsSinceEpoch % minute,
    );
  }
}

void main() {
  setUpAll(loadTestFonts);

  Finder key(String name) => find.byKey(ValueKey(name));

  String nowLabel(WidgetTester tester) => tester
      .widget<Text>(
        find.descendant(
          of: key('calendar-panel-now'),
          matching: find.byType(Text),
        ),
      )
      .data!;

  Future<void> toMinute(WidgetTester tester, FakeWallClock clock) =>
      tester.pump(clock.toMinute);

  void background(WidgetTester tester) {
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
  }

  void foreground(WidgetTester tester) {
    for (final state in [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
  }

  Future<CalendarMemory> panel(
    WidgetTester tester,
    FakeWallClock clock, {
    CalendarSource? source,
    DateTime? day,
    bool onScreen = true,
  }) async {
    final memory = CalendarMemory(now: clock.now)..setPanelOpen(true);
    await pumpPanel(tester, clock, memory, source, day, onScreen: onScreen);
    return memory;
  }

  group('the panel beside a note', () {
    testWidgets('the Now line, its time and "in 20 min" move on as each '
        'minute turns, and not before', (tester) async {
      final source = await boardSource(tester);
      final clock = FakeWallClock(tester, DateTime(2026, 12, 10, 10, 40, 30));
      await panel(tester, clock, source: source);
      expect(nowLabel(tester), '10:40');
      expect(find.text('in 20 min'), findsOneWidget);

      await tester.pump(clock.toMinute - const Duration(milliseconds: 1));
      expect(nowLabel(tester), '10:40');

      await tester.pump(const Duration(milliseconds: 1));
      expect(nowLabel(tester), '10:41');
      expect(find.text('in 19 min'), findsOneWidget);

      await tester.pump(const Duration(minutes: 5));
      expect(nowLabel(tester), '10:46');
      expect(find.text('in 14 min'), findsOneWidget);
    }, variant: onMac);

    testWidgets('the line passes a meeting as it starts, and a meeting that '
        'ends while it is on screen turns to over', (tester) async {
      final source = await boardSource(tester);
      final clock = FakeWallClock(tester, DateTime(2026, 12, 10, 10, 59, 10));
      await panel(tester, clock, source: source);
      double y(Finder f) => tester.getTopLeft(f).dy;
      final pricing = find.text('Pricing review with Arjun');
      expect(y(key('calendar-panel-now')), lessThan(y(pricing)));
      expect(find.text('in 1 min'), findsOneWidget);

      await toMinute(tester, clock);
      expect(nowLabel(tester), '11:00');
      expect(y(key('calendar-panel-now')), greaterThan(y(pricing)));
      expect(find.text('in 1 min'), findsNothing);

      final palette = tester.element(pricing).palette;
      final color = eventColor(source, boardMeetings()[2]);
      expect(
        tester.widget<Text>(pricing).style!.color,
        eventInk(color, palette),
      );
      await tester.pump(const Duration(minutes: 45));
      expect(nowLabel(tester), '11:45');
      expect(tester.widget<Text>(pricing).style!.color, palette.desk.past);
    }, variant: onMac);

    testWidgets('a new time zone shows within a minute, with the tab left '
        'open', (tester) async {
      final source = await boardSource(tester);
      final clock = FakeWallClock(tester, DateTime(2026, 12, 10, 10, 40, 30));
      await panel(tester, clock, source: source);
      expect(nowLabel(tester), '10:40');

      clock.zone = const Duration(hours: 5, minutes: 30);
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(minutes: 1));
      expect(nowLabel(tester), '16:11');
    }, variant: onMac);

    testWidgets('it keeps time only while it is on screen with the app in '
        'sight, and catches up the moment the app comes back', (tester) async {
      final source = await boardSource(tester);
      final clock = FakeWallClock(tester, DateTime(2026, 12, 10, 10, 40, 30));
      final memory = await panel(tester, clock, source: source);
      expect(CalendarNow.debugTicking, 1);
      await toMinute(tester, clock);
      expect(nowLabel(tester), '10:41');

      background(tester);
      await tester.pump();
      expect(CalendarNow.debugTicking, 0);
      await tester.pump(const Duration(minutes: 3));
      expect(nowLabel(tester), '10:41');

      foreground(tester);
      await tester.pump();
      expect(nowLabel(tester), '10:44');
      expect(CalendarNow.debugTicking, 1);

      await pumpPanel(tester, clock, memory, source, null, onScreen: false);
      expect(CalendarNow.debugTicking, 0);
      await pumpPanel(tester, clock, memory, source, null);
      expect(CalendarNow.debugTicking, 1);

      await tester.pumpWidget(const SizedBox());
      expect(CalendarNow.debugTicking, 0);
    }, variant: onMac);

    testWidgets('a day that is not today keeps no timer', (tester) async {
      final source = await boardSource(tester);
      final clock = FakeWallClock(tester, DateTime(2026, 12, 10, 10, 40, 30));
      await panel(tester, clock, source: source, day: DateTime(2026, 12, 11));
      expect(CalendarNow.debugTicking, 0);
      await pumpPanel(
        tester,
        clock,
        CalendarMemory(now: clock.now)..setPanelOpen(true),
        source,
        calendarToday,
      );
      expect(CalendarNow.debugTicking, 1);
      expect(nowLabel(tester), '10:40');
      await toMinute(tester, clock);
      expect(nowLabel(tester), '10:41');
    }, variant: onMac);

    testWidgets('an open meeting stays open as the minute turns, and its '
        '"in 20 min" moves on', (tester) async {
      final source = await boardSource(tester);
      final clock = FakeWallClock(tester, DateTime(2026, 12, 10, 10, 40, 30));
      await panel(tester, clock, source: source);
      await tester.tap(find.text('Pricing review with Arjun'));
      await tester.pumpAndSettle();
      expect(find.text('Today · 11:00–11:45 · in 20 min'), findsOneWidget);

      await toMinute(tester, clock);
      expect(key('calendar-details'), findsOneWidget);
      expect(find.text('Today · 11:00–11:45 · in 19 min'), findsOneWidget);
    }, variant: onMac);
  });

  group('the Calendar page', () {
    Finder pageNow() => key('calendar-page-now');

    testWidgets('Day\'s line moves down as each minute turns, and the '
        'scroll and an open meeting stay where they are', (tester) async {
      final source = await boardSource(tester);
      final clock = FakeWallClock(tester, DateTime(2026, 12, 10, 10, 40, 30));
      final (:memory, log: _, times: _) = await pumpCalendarPage(
        tester,
        source: source,
        now: clock.now,
      );
      final hours = find.ancestor(
        of: key('calendar-hours-${calendarToday.toIso8601String()}'),
        matching: find.byType(Scrollable),
      );
      final scroll = tester.state<ScrollableState>(hours.first).position;
      scroll.jumpTo(300);
      await tester.pump();
      memory.pickOnPage(MeetingPick(boardMeetings()[2]));
      await tester.pumpAndSettle();
      expect(find.text('Today · 11:00–11:45 · in 20 min'), findsOneWidget);
      final before = tester.getTopLeft(pageNow()).dy;

      await tester.pump(clock.toMinute + const Duration(minutes: 2));
      expect(tester.getTopLeft(pageNow()).dy - before, closeTo(46 / 20, 0.01));
      expect(scroll.pixels, 300);
      expect(find.text('Today · 11:00–11:45 · in 17 min'), findsOneWidget);
      expect(memory.pagePick, MeetingPick(boardMeetings()[2]));
    }, variant: onMac);

    testWidgets('a drag in progress carries on across the minute and drops '
        'where it is let go', (tester) async {
      final clock = FakeWallClock(tester, DateTime(2026, 12, 10, 10, 40, 30));
      final (memory: _, log: _, :times) = await pumpCalendarPage(
        tester,
        now: clock.now,
      );
      final gesture = await tester.startGesture(
        tester.getCenter(key('calendar-task-call:Send the deck')),
      );
      await tester.pump(const Duration(milliseconds: 50));
      final hours = key('calendar-hours-${calendarToday.toIso8601String()}');
      final to = tester.getTopLeft(hours) + const Offset(40, 15 * 46 + 4);
      await gesture.moveTo(to - const Offset(0, 20));
      await tester.pump();
      final before = tester.getTopLeft(pageNow()).dy;

      await toMinute(tester, clock);
      expect(tester.getTopLeft(pageNow()).dy, greaterThan(before));
      await gesture.moveTo(to);
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();
      expect(times.taskWrites, [
        ('Send the deck', (day: calendarToday, minute: 900, alert: false)),
      ]);
    }, variant: onMac);

    testWidgets('Week keeps time while it holds today, and keeps no timer on '
        'another week', (tester) async {
      final clock = FakeWallClock(tester, DateTime(2026, 12, 10, 10, 40, 30));
      final (:memory, log: _, times: _) = await pumpCalendarPage(
        tester,
        view: CalendarView.week,
        now: clock.now,
      );
      expect(CalendarNow.debugTicking, 1);
      final before = tester.getTopLeft(pageNow()).dy;
      await tester.pump(clock.toMinute + const Duration(minutes: 5));
      expect(tester.getTopLeft(pageNow()).dy - before, closeTo(46 / 10, 0.01));

      memory.step(1);
      await tester.pumpAndSettle();
      expect(pageNow(), findsNothing);
      expect(CalendarNow.debugTicking, 0);

      memory.step(-1);
      await tester.pumpAndSettle();
      expect(CalendarNow.debugTicking, 1);
    }, variant: onMac);

    testWidgets('left open on today across midnight, Day moves on to the '
        'next day with its line', (tester) async {
      final clock = FakeWallClock(tester, DateTime(2026, 12, 10, 23, 59, 30));
      final (:memory, log: _, times: _) = await pumpCalendarPage(
        tester,
        now: clock.now,
      );
      memory.showToday();
      await tester.pumpAndSettle();
      Finder nowOn(DateTime day) => find.descendant(
        of: key('calendar-hours-${day.toIso8601String()}'),
        matching: pageNow(),
      );
      expect(nowOn(calendarToday), findsOneWidget);

      await toMinute(tester, clock);
      await tester.pumpAndSettle();
      expect(nowOn(calendarToday), findsNothing);
      expect(nowOn(DateTime(2026, 12, 11)), findsOneWidget);
      expect(CalendarNow.debugTicking, 1);
    }, variant: onMac);
  });

  group('the phone\'s Calendar tab', () {
    testWidgets('its line keeps time, stops in the background and catches up '
        'on the way back', (tester) async {
      final source = await boardSource(tester);
      final clock = FakeWallClock(tester, DateTime(2026, 12, 10, 10, 40, 30));
      await pumpPhoneCalendar(tester, source: source, now: clock.now);
      expect(nowLabel(tester), '10:40');
      await toMinute(tester, clock);
      expect(nowLabel(tester), '10:41');
      expect(find.text('in 19 min'), findsOneWidget);

      background(tester);
      await tester.pump();
      expect(CalendarNow.debugTicking, 0);
      await tester.pump(const Duration(minutes: 3));
      expect(nowLabel(tester), '10:41');
      foreground(tester);
      await tester.pump();
      expect(nowLabel(tester), '10:44');
      expect(CalendarNow.debugTicking, 1);
    }, variant: onPhones);

    testWidgets('a meeting\'s sheet counts down while it is open', (
      tester,
    ) async {
      final source = await boardSource(tester);
      final clock = FakeWallClock(tester, DateTime(2026, 12, 10, 10, 40, 30));
      await pumpPhoneCalendar(tester, source: source, now: clock.now);
      await tester.tap(find.text('Pricing review with Arjun'));
      await tester.pumpAndSettle();
      expect(find.text('Today · 11:00–11:45 · in 20 min'), findsOneWidget);

      await toMinute(tester, clock);
      expect(key('phone-calendar-details'), findsOneWidget);
      expect(find.text('Today · 11:00–11:45 · in 19 min'), findsOneWidget);
    }, variant: onPhones);
  });
}

Future<void> pumpPanel(
  WidgetTester tester,
  FakeWallClock clock,
  CalendarMemory memory,
  CalendarSource? source,
  DateTime? day, {
  bool onScreen = true,
}) => pumpCalendar(
  tester,
  TickerMode(
    enabled: onScreen,
    child: SizedBox(
      width: calendarPanelWidth,
      child: CalendarPanel(
        window: memory,
        source: source,
        agenda: boardAgenda().agenda,
        day: day ?? calendarToday,
        actions: ActionLog().actions,
        now: clock.now,
      ),
    ),
  ),
);
