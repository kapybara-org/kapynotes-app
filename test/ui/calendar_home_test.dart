import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride, defaultTargetPlatform;
import 'package:flutter/rendering.dart' show OffsetLayer;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/calendar/calendar_source.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/ui/calendar/calendar_memory.dart';
import 'package:kapy_notes/ui/calendar/calendar_page.dart';
import 'package:kapy_notes/ui/calendar/calendar_panel.dart';
import 'package:kapy_notes/ui/calendar/phone_calendar.dart';
import 'package:kapy_notes/ui/chrome_capsule.dart'
    show ChromeCapsule, FirstFit, RenderFirstFit;
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_panel.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ask_bar.dart' show KapyPageBar;
import 'package:kapy_notes/ui/calendar/calendar_day.dart' show CalendarDay;
import 'package:kapy_notes/ui/note_tabs.dart' show NoteTabRow;
import 'package:kapy_notes/ui/settings_dialog.dart' show SettingsDialog;
import 'package:kapy_notes/ui/phone_bar_edge.dart';
import 'package:kapy_notes/ui/spaces_rail.dart'
    show PhoneSpaces, PhoneTab, SpacesRail;
import 'package:material_ui/material_ui.dart';

import '../fake_kapy_ai.dart';
import '../golden_test.dart' show pumpForGolden;
import '../support/haptics.dart';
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

  testWidgets("under the bar at the page's foot, Day's pane keeps its own "
      'colour down to the window\'s edge', (tester) async {
    await app(tester);
    await tester.tap(key('rail-calendar'));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.keyD);
    await tester.pumpAndSettle();
    expect(find.byType(KapyPageBar), findsOneWidget);
    final pane = tester
        .element(find.byType(CalendarPageBody))
        .palette
        .sidebarBackground;
    final page = tester
        .element(find.byType(CalendarPageBody))
        .palette
        .paperColor;
    expect(pane, isNot(page));

    final image = (await tester.runAsync(() async {
      final layer = tester.binding.renderViews.first.debugLayer! as OffsetLayer;
      final picture = await layer.toImage(
        const Offset(0, 0) & const Size(1440, 900),
      );
      final bytes = await picture.toByteData();
      picture.dispose();
      return bytes!;
    }))!;
    Color at(double x, double y) {
      final i = (y.toInt() * 1440 + x.toInt()) * 4;
      return Color.fromARGB(
        image.getUint8(i + 3),
        image.getUint8(i),
        image.getUint8(i + 1),
        image.getUint8(i + 2),
      );
    }

    final bar = tester.getRect(find.byType(KapyPageBar));
    for (final y in [bar.top - 20, 900 - 4.0]) {
      final x = 1440 - 30.0;
      expect(at(x, y), pane, reason: 'at ${Offset(x, y)}');
    }
  }, variant: onMac);

  testWidgets('beside Windows\' own buttons at 400 and 2× text, More holds '
      'Day, Week and Month and the ways through time, and still opens the '
      'calendar settings', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final source = await boardSource(tester);
    await pumpForGolden(
      tester,
      size: const Size(1440, 900),
      brightness: Brightness.light,
      platform: TargetPlatform.windows,
      calendars: source,
    );
    await tester.pumpAndSettle();
    await tester.tap(key('rail-calendar'));
    await tester.pumpAndSettle();
    tester.view.physicalSize = const Size(400, 760);
    await tester.pumpAndSettle();
    final memory = tester
        .widget<CalendarPageBody>(find.byType(CalendarPageBody))
        .memory;
    memory.setView(CalendarView.month);
    await tester.pumpAndSettle();
    expect(key('calendar-view-menu'), findsNothing);

    await tester.tap(key('page-more'));
    await tester.pumpAndSettle();
    expect(key('page-more-calendar-view-today'), findsOneWidget);
    await tester.tap(key('page-more-calendar-view-week'));
    await tester.pumpAndSettle();
    expect(memory.view, CalendarView.week);
    expect(key('calendar-view-menu'), findsNothing);
    expect(find.byType(SettingsDialog), findsNothing);

    // Settings' Calendars pane doesn't fit this narrow at 2×, apart from
    // this row, so it opens at the default text.
    tester.platformDispatcher.textScaleFactorTestValue = 1;
    await tester.pumpAndSettle();
    await tester.tap(key('page-more'));
    await tester.pumpAndSettle();
    await tester.tap(key('page-more-calendar-settings'));
    await tester.pumpAndSettle();
    expect(find.byType(SettingsDialog), findsOneWidget);
    expect(memory.view, CalendarView.week);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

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
    await tester.tap(key('page-show-list'));
    await tester.pumpAndSettle();
    expect(key('sidebar-space-title').hitTestable(), findsNothing);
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

  group('in the narrowest window', () {
    final onMacAndWindows = TargetPlatformVariant({
      TargetPlatform.macOS,
      TargetPlatform.windows,
    });

    Finder keyStarting(String prefix) => find.byWidgetPredicate((widget) {
      final key = widget.key;
      return key is ValueKey<String> && key.value.startsWith(prefix);
    });

    Future<void> narrow(
      WidgetTester tester, {
      bool update = false,
      double width = 400,
    }) async {
      final wasAvailable = kapyAiAvailable;
      kapyAiAvailable = true;
      addTearDown(() => kapyAiAvailable = wasAvailable);
      await pumpForGolden(
        tester,
        size: const Size(1440, 760),
        brightness: Brightness.dark,
        platform: defaultTargetPlatform,
        calendars: await boardSource(tester),
        kapyAi: FakeKapyAi(),
        withUpdates: update,
        updateReady: update,
      );
      await tester.pumpAndSettle();
      tester.view.physicalSize = Size(width, 760);
      await tester.pumpAndSettle();
    }

    final closeTab = keyStarting('close-tab-');
    final ownRow = key('page-tabs-row');

    Future<void> openMore(WidgetTester tester) async {
      await tester.tap(key('page-more'));
      await tester.pumpAndSettle();
    }

    /// How wide the open tab's name is drawn.
    double openName(WidgetTester tester) {
      final row = tester.widget<NoteTabRow>(find.byType(NoteTabRow));
      final open = row.tabs.firstWhere((tab) => tab.id == row.activeId);
      return tester
          .getSize(
            find.descendant(
              of: find.byType(NoteTabRow),
              matching: find.text(open.title),
            ),
          )
          .width;
    }

    testWidgets('the row fits at every width a window takes: the date and '
        'the actions\' capsule are never cut, and the open tab keeps its '
        'name and ×, beside them or in a row of its own', (tester) async {
      await narrow(tester);
      for (var width = 1000.0; width >= 400; width -= 10) {
        tester.view.physicalSize = Size(width, 760);
        await tester.pumpAndSettle();
        final fit = tester.renderObject<RenderFirstFit>(
          find.byType(FirstFit).first,
        );
        expect(
          fit.child!.size.width,
          lessThanOrEqualTo(fit.size.width + 0.5),
          reason: 'the capsule is cut at $width',
        );
        // The date leads the row (Sanjay, 27 Dec), or with no room there
        // stands in the right end as before; it is never cut either way.
        final room = fit.localToGlobal(Offset.zero).dx;
        final day = tester.getRect(key('day-strip-date'));
        final page = tester.getRect(key('page-toolbar'));
        expect(
          day.left >= room - 0.5 || day.left >= page.left && day.right <= room,
          isTrue,
          reason: 'the date is cut at $width: $day, the right end from $room',
        );
        expect(
          openName(tester),
          greaterThan(24),
          reason: 'the open tab has no name at $width',
        );
        expect(closeTab, findsWidgets, reason: 'no × at $width');
        final tabs = tester.getRect(find.byType(NoteTabRow));
        final capsule = tester.getRect(
          find
              .descendant(
                of: find.byType(NoteTabRow),
                matching: find.byType(ChromeCapsule),
              )
              .first,
        );
        expect(
          capsule.right,
          lessThanOrEqualTo(tabs.right + 0.5),
          reason: 'the open tab is cut at $width',
        );
        if (ownRow.evaluate().isEmpty) {
          expect(tabs.right, lessThanOrEqualTo(room + 0.5));
        } else {
          expect(
            tabs.top,
            greaterThanOrEqualTo(
              fit.localToGlobal(Offset.zero).dy + fit.size.height,
            ),
            reason: 'the tabs\' own row is under the toolbar\'s at $width',
          );
          expect(capsule.right, lessThanOrEqualTo(width - 16 + 0.5));
        }
      }
    }, variant: onMacAndWindows);

    testWidgets('on Linux the way to the list and New lead the first line, '
        'in the corner over the rail, as in a wide window, with the tabs '
        'in a row of their own; Kapy AI or the calendar may be in More', (
      tester,
    ) async {
      await narrow(tester);
      expect(ownRow, findsOneWidget);
      final list = tester.getRect(key('page-show-list'));
      final more = tester.getRect(key('page-more'));
      expect(list.center.dy, moreOrLessEquals(more.center.dy, epsilon: 0.5));
      expect(list.left, lessThan(tester.getRect(key('day-strip-date')).left));
      expect(
        tester.getRect(key('page-new')).right,
        lessThanOrEqualTo(tester.getRect(find.byType(SpacesRail)).right + 16),
      );
      expect(key('note-calculations'), findsOneWidget);
      // The arrows keep the row. Only Kapy AI or the calendar may have
      // stepped into More so they can.
      for (final (shown, inMore) in [
        ('page-calendar', 'page-more-show-calendar'),
        ('page-kapy-ai', 'page-more-kapy-ai'),
      ]) {
        if (key(shown).evaluate().isNotEmpty) continue;
        await openMore(tester);
        expect(
          key(inMore),
          findsOneWidget,
          reason: '$shown is neither in the row nor in More',
        );
        await tester.tapAt(Offset.zero);
        await tester.pumpAndSettle();
      }
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('on a Mac and on Windows the tabs take a row of their own, '
        'and the calculations switch, the calendar and Kapy AI stay in the '
        'row across the window', (tester) async {
      await narrow(tester);
      expect(ownRow, findsOneWidget);
      expect(key('note-calculations'), findsOneWidget);
      expect(key('page-calendar'), findsOneWidget);
      expect(key('page-kapy-ai'), findsOneWidget);
      expect(closeTab, findsOneWidget);
      expect(key('day-strip-date'), findsOneWidget);
    }, variant: onMacAndWindows);

    testWidgets('at 740 px with the list shown, the tabs take a row of '
        'their own, and the calendar and Kapy AI stay', (tester) async {
      await narrow(tester, width: 740);
      expect(find.text('My notes'), findsOneWidget, reason: 'the list shows');
      expect(ownRow, findsOneWidget);
      expect(key('note-calculations'), findsOneWidget);
      expect(key('page-calendar'), findsOneWidget);
      expect(key('page-kapy-ai'), findsOneWidget);
      expect(closeTab, findsOneWidget);
    }, variant: onMacAndWindows);

    testWidgets('an update ready waits in More on a Mac, whose row keeps '
        'the way to the list and New on its first line, and comes back to '
        'the row with room; on Windows the row across the window holds it', (
      tester,
    ) async {
      await narrow(tester, update: true);
      final restart = key('toolbar-update-restart');
      final dot = key('page-more-update-dot');
      for (final shown in [
        'note-calculations',
        'page-calendar',
        'page-kapy-ai',
      ]) {
        expect(key(shown), findsOneWidget, reason: shown);
      }
      if (defaultTargetPlatform == TargetPlatform.windows) {
        expect(restart, findsOneWidget);
        expect(dot, findsNothing);
        return;
      }
      expect(restart, findsNothing);
      expect(dot, findsOneWidget);
      await openMore(tester);
      expect(key('page-more-update'), findsOneWidget);
      await tester.tapAt(Offset.zero);
      await tester.pumpAndSettle();
      tester.view.physicalSize = const Size(1440, 760);
      await tester.pumpAndSettle();
      expect(restart, findsOneWidget);
      expect(dot, findsNothing);
    }, variant: onMacAndWindows);

    // At double-size text a Mac's narrowest row sends Kapy AI into More;
    // the calculations switch is in More in every state.
    Future<void> narrowDouble(WidgetTester tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await narrow(tester);
      expect(key('page-kapy-ai'), findsNothing);
    }

    testWidgets('each control in More does what its button did', (
      tester,
    ) async {
      await narrowDouble(tester);
      await openMore(tester);
      expect(find.text('Hide results'), findsOneWidget);
      await tester.tap(key('page-more-calculations'));
      await tester.pumpAndSettle();
      await openMore(tester);
      expect(find.text('Show results'), findsOneWidget);
    }, variant: onMac);

    testWidgets('Kapy AI opens from More', (tester) async {
      await narrowDouble(tester);
      await openMore(tester);
      expect(find.text('Ask Kapy AI'), findsOneWidget);
      await tester.tap(key('page-more-kapy-ai'));
      await tester.pumpAndSettle();
      expect(find.byType(KapyAiPanel), findsOneWidget);
    }, variant: onMac);
  });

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
    Future<CalendarSource> phone(
      WidgetTester tester, {
      TargetPlatform platform = TargetPlatform.iOS,
    }) async {
      final source = await boardSource(tester);
      await pumpForGolden(
        tester,
        size: const Size(393, 852),
        brightness: Brightness.dark,
        platform: platform,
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

    testWidgets('a swipe on the week strip turns the week, never the tab', (
      tester,
    ) async {
      await phone(tester);
      await tester.tap(key('bar-calendar'));
      await tester.pumpAndSettle();
      final week = key('phone-calendar-week');
      expect(key('phone-calendar-day-2026-9-1'), findsOneWidget);

      // Towards Tasks, the tab before Calendar.
      await tester.fling(week, const Offset(240, 0), 1500);
      await tester.pumpAndSettle();
      expect(lit(tester), PhoneTab.calendar);
      expect(key('phone-calendar-day-2026-8-25'), findsOneWidget);

      await tester.fling(week, const Offset(-240, 0), 1500);
      await tester.pumpAndSettle();
      await tester.fling(week, const Offset(-240, 0), 1500);
      await tester.pumpAndSettle();
      expect(lit(tester), PhoneTab.calendar);
      expect(key('phone-calendar-day-2026-9-8'), findsOneWidget);
    }, variant: onIPhone);

    testWidgets('each week the strip turns to is felt once as a selection '
        'tick', (tester) async {
      await phone(tester);
      await tester.tap(key('bar-calendar'));
      await tester.pumpAndSettle();
      final felt = listenForHaptics();

      final week = key('phone-calendar-week');
      await tester.fling(week, const Offset(240, 0), 1500);
      await tester.pumpAndSettle();
      await tester.fling(week, const Offset(-240, 0), 1500);
      await tester.pumpAndSettle();
      expect(felt, [Felt.selection, Felt.selection]);

      await tester.tap(key('phone-calendar-day-2026-9-2'));
      await tester.pumpAndSettle();
      expect(felt, hasLength(2), reason: 'a tap on a day is silent');
    }, variant: onIPhone);

    testWidgets(
      "Calendar's day runs under the bar to the screen edge, "
      "as Notes' and Tasks' lists do",
      (tester) async {
        await phone(tester, platform: debugDefaultTargetPlatformOverride!);
        await tester.tap(key('bar-calendar'));
        await tester.pumpAndSettle();
        // The ask bar sits over the tabs at rest (KAP-1000): the bar's top
        // is its top.
        final barTop = tester.getTopLeft(key('kapy-ask-bar')).dy;
        final day = find.byType(CalendarDay);
        expect(tester.getBottomLeft(day).dy, 852);
        expect(tester.getTopLeft(find.byType(PhoneBarEdge)).dy, barTop - 16);
        expect(tester.widget<CalendarDay>(day).bottom, 852 - barTop + 16);
      },
      variant: const TargetPlatformVariant({
        TargetPlatform.iOS,
        TargetPlatform.android,
      }),
    );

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
      expect(find.text('New task'), findsOneWidget, reason: 'When, adding');
      Navigator.of(tester.element(find.text('New task'))).pop();
      await tester.pumpAndSettle();
      expect(find.text('New task'), findsNothing);

      await tester.longPress(key('phone-new'));
      await tester.pumpAndSettle();
      expect(key('phone-new-note'), findsOneWidget);
    }, variant: onIPhone);
  });
}
