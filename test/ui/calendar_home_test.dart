import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/calendar/calendar_source.dart';
import 'package:kapy_notes/ui/calendar/calendar_memory.dart';
import 'package:kapy_notes/ui/calendar/calendar_page.dart';
import 'package:kapy_notes/ui/calendar/calendar_panel.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_panel.dart';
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
}
