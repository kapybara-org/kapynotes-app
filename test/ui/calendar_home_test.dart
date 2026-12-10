import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/calendar/calendar_source.dart';
import 'package:kapy_notes/ui/calendar/calendar_memory.dart';
import 'package:kapy_notes/ui/calendar/calendar_page.dart';
import 'package:kapy_notes/ui/calendar/calendar_panel.dart';
import 'package:kapy_notes/ui/calendar/phone_calendar.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_panel.dart';
import 'package:kapy_notes/ui/spaces_rail.dart' show PhoneSpaces, PhoneTab;
import 'package:material_ui/material_ui.dart';

import '../fake_kapy_ai.dart';
import '../golden_test.dart' show pumpForGolden;
import '../test_fonts.dart';
import 'calendar_harness.dart';

void main() {
  setUpAll(loadTestFonts);

  Finder key(String name) => find.byKey(ValueKey(name));

  Future<CalendarSource> app(
    WidgetTester tester, {
    Size size = const Size(1440, 900),
    FakeKapyAi? kapyAi,
  }) async {
    final source = await boardSource(tester);
    await pumpForGolden(
      tester,
      size: size,
      brightness: Brightness.dark,
      platform: TargetPlatform.macOS,
      calendars: source,
      kapyAi: kapyAi,
    );
    await tester.pumpAndSettle();
    return source;
  }

  testWidgets('Calendar sits on the rail before Drawings, and opens the page; '
      'the calendars are read only while it shows', (tester) async {
    final source = await app(tester);
    final notes = tester.getCenter(key('rail-notes')).dy;
    final calendar = tester.getCenter(key('rail-calendar')).dy;
    final drawings = tester.getCenter(key('rail-drawings')).dy;
    expect(calendar, greaterThan(notes));
    expect(drawings, greaterThan(calendar));
    expect(source.isOpen, isFalse);

    await tester.tap(key('rail-calendar'));
    await tester.pumpAndSettle();
    expect(find.byType(CalendarPageBody), findsOneWidget);
    expect(find.byType(CalendarPageTitle), findsOneWidget);
    expect(source.isOpen, isTrue);

    await tester.tap(key('rail-notes'));
    await tester.pumpAndSettle();
    expect(find.byType(CalendarPageBody), findsNothing);
    expect(source.isOpen, isFalse);
  }, variant: onMac);

  testWidgets('Option-Command-6 goes to Calendar', (tester) async {
    await app(tester);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.digit6);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
    await tester.pumpAndSettle();
    expect(find.byType(CalendarPageBody), findsOneWidget);
    expect(FocusManager.instance.primaryFocus?.skipTraversal, isTrue);
  }, variant: onMac);

  testWidgets('the page\'s keys work after the list is hidden and shown '
      'again, and leave the notes alone once Notes shows', (tester) async {
    await app(tester);
    await tester.tap(key('rail-calendar'));
    await tester.pumpAndSettle();
    final memory = tester
        .widget<CalendarPageBody>(find.byType(CalendarPageBody))
        .memory;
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

    await keys('opening the page');
    await tester.tap(key('sidebar-hide'));
    await tester.pumpAndSettle();
    expect(key('sidebar-hide').hitTestable(), findsNothing);
    await keys('hiding the list');
    await tester.tap(key('page-show-list'));
    await tester.pumpAndSettle();
    await keys('showing the list');

    await tester.tap(key('rail-notes'));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.keyW);
    await tester.pumpAndSettle();
    expect(memory.view, CalendarView.day);
  }, variant: onMac);

  testWidgets('the note header\'s calendar opens the panel beside the note, '
      'closed in a new window, and closes it again', (tester) async {
    final source = await app(tester);
    expect(find.byType(CalendarPanel), findsNothing);
    await tester.tap(key('page-calendar'));
    await tester.pumpAndSettle();
    expect(find.byType(CalendarPanel), findsOneWidget);
    expect(source.isOpen, isTrue);
    expect(key('calendar-panel-overlay'), findsNothing);

    await tester.tap(key('page-calendar'));
    await tester.pumpAndSettle();
    expect(find.byType(CalendarPanel), findsNothing);
    expect(source.isOpen, isFalse);
  }, variant: onMac);

  testWidgets('in a narrow window the panel lies over the note', (
    tester,
  ) async {
    await app(tester, size: const Size(1000, 760));
    await tester.tap(key('page-calendar'));
    await tester.pumpAndSettle();
    expect(key('calendar-panel-overlay'), findsOneWidget);
  }, variant: onMac);

  testWidgets('Kapy AI and the calendar share the right side: opening one '
      'closes the other', (tester) async {
    final wasAvailable = kapyAiAvailable;
    kapyAiAvailable = true;
    addTearDown(() => kapyAiAvailable = wasAvailable);
    await app(tester, kapyAi: FakeKapyAi());
    await tester.tap(key('page-calendar'));
    await tester.pumpAndSettle();
    expect(find.byType(CalendarPanel), findsOneWidget);

    await tester.tap(key('page-kapy-ai'));
    await tester.pumpAndSettle();
    expect(find.byType(KapyAiPanel), findsOneWidget);
    expect(find.byType(CalendarPanel), findsNothing);

    await tester.tap(key('page-calendar'));
    await tester.pumpAndSettle();
    expect(find.byType(CalendarPanel), findsOneWidget);
    expect(find.byType(KapyAiPanel), findsNothing);
  }, variant: onMac);

  testWidgets('Open in Calendar takes the panel\'s day to the page', (
    tester,
  ) async {
    await app(tester);
    await tester.tap(key('page-calendar'));
    await tester.pumpAndSettle();
    await tester.tap(key('calendar-open-in-calendar'));
    await tester.pumpAndSettle();
    expect(find.byType(CalendarPageBody), findsOneWidget);
    expect(find.byType(CalendarPanel), findsNothing);
  }, variant: onMac);

  group('on a phone', () {
    Future<CalendarSource> phone(WidgetTester tester) async {
      final source = await boardSource(tester);
      await pumpForGolden(
        tester,
        size: const Size(393, 852),
        brightness: Brightness.dark,
        platform: TargetPlatform.iOS,
        withNote: false,
        withTasks: true,
        calendars: source,
      );
      final back = key('note-back');
      if (back.evaluate().isNotEmpty) {
        await tester.tap(back);
        await tester.pumpAndSettle();
      }
      return source;
    }

    PhoneTab lit(WidgetTester tester) =>
        tester.widget<PhoneSpaces>(find.byType(PhoneSpaces)).tab;

    testWidgets('Calendar follows Tasks on the bar and opens the Calendar tab; '
        'the calendars are read only while it shows', (tester) async {
      final source = await phone(tester);
      expect(
        tester.getCenter(key('bar-calendar')).dx,
        greaterThan(tester.getCenter(key('bar-tasks')).dx),
      );
      expect(source.isOpen, isFalse);

      await tester.tap(key('bar-calendar'));
      await tester.pumpAndSettle();
      expect(lit(tester), PhoneTab.calendar);
      expect(find.byType(PhoneCalendar), findsOneWidget);
      expect(source.isOpen, isTrue);
      expect(find.text('Today'), findsOneWidget);
      expect(find.text('September'), findsOneWidget);

      await tester.tap(key('bar-notes'));
      await tester.pumpAndSettle();
      expect(find.byType(PhoneCalendar), findsNothing);
      expect(source.isOpen, isFalse);
    }, variant: onIPhone);

    testWidgets('Calendar again goes back to today', (tester) async {
      await phone(tester);
      await tester.tap(key('bar-calendar'));
      await tester.pumpAndSettle();
      await tester.tap(key('phone-calendar-day-2026-9-3'));
      await tester.pumpAndSettle();
      expect(find.text('Thursday'), findsOneWidget);
      expect(find.text('Today'), findsNothing);

      await tester.tap(key('bar-calendar'));
      await tester.pumpAndSettle();
      expect(find.text('Today'), findsOneWidget);
      expect(find.text('Thursday'), findsNothing);
    }, variant: onIPhone);

    testWidgets("a note's date, tapped again in its week, opens Calendar at "
        'that day', (tester) async {
      final source = await boardSource(tester);
      await pumpForGolden(
        tester,
        size: const Size(393, 852),
        brightness: Brightness.dark,
        platform: TargetPlatform.iOS,
        withDays: true,
        calendars: source,
      );
      final shown = key('day-strip-2026-9-1');
      if (shown.evaluate().isEmpty) {
        await tester.tap(key('page-day'));
        await tester.pumpAndSettle();
      }
      await tester.tap(shown);
      await tester.pumpAndSettle();
      expect(lit(tester), PhoneTab.calendar);
      expect(find.byType(PhoneCalendar), findsOneWidget);
      expect(find.text('Today'), findsOneWidget);
      expect(source.isOpen, isTrue);
    }, variant: onIPhone);

    testWidgets('on Calendar the + adds to Calendar, and a hold still opens '
        'New', (tester) async {
      await phone(tester);
      await tester.tap(key('bar-calendar'));
      await tester.pumpAndSettle();
      expect(
        tester.getSemantics(key('phone-new')).label,
        contains('Add to Calendar'),
      );
      await tester.tap(key('phone-new'));
      await tester.pumpAndSettle();
      expect(key('phone-new-note'), findsNothing);
      expect(find.byType(PhoneCalendar), findsOneWidget);
      expect(key('when-title'), findsOneWidget);
      expect(key('when-add-task'), findsOneWidget);
      expect(
        find.ancestor(
          of: find.textContaining(RegExp('^Add today at ')),
          matching: find.byType(FilledButton),
        ),
        findsOneWidget,
      );
      Navigator.of(tester.element(key('when-title'))).pop();
      await tester.pumpAndSettle();
      expect(key('when-title'), findsNothing);

      await tester.longPress(key('phone-new'));
      await tester.pumpAndSettle();
      expect(key('phone-new-note'), findsOneWidget);
    }, variant: onIPhone);
  });
}
