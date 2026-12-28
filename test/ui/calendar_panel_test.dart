import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/calendar/calendar_agenda.dart';
import 'package:flutter/rendering.dart';
import 'package:kapy_notes/calendar/calendar_model.dart';
import 'package:kapy_notes/calendar/calendar_oauth.dart';
import 'package:kapy_notes/calendar/calendar_region.dart';
import 'package:kapy_notes/calendar/calendar_source.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/ui/calendar/calendar_memory.dart';
import 'package:kapy_notes/ui/calendar/calendar_panel.dart';
import 'package:kapy_notes/ui/calendar/calendar_parts.dart';
import 'package:kapy_notes/ui/calendars_pane.dart' show CalendarScope;
import 'package:material_ui/material_ui.dart';

import '../calendar/agenda_fixtures.dart';
import '../calendar/calendar_fakes.dart';
import '../test_fonts.dart';
import 'calendar_harness.dart';

void main() {
  setUpAll(loadTestFonts);

  Finder key(String name) => find.byKey(ValueKey(name));

  Future<({CalendarMemory memory, ActionLog log})> panel(
    WidgetTester tester, {
    CalendarSource? source,
    CalendarAgenda? agenda,
    DateTime? day,
    DateTime? now,
    CalendarRegion region = monday24,
  }) async {
    final memory = memoryAt(now ?? calendarNow)..setPanelOpen(true);
    final log = ActionLog();
    await pumpCalendar(
      tester,
      region: region,
      SizedBox(
        width: calendarPanelWidth,
        child: CalendarPanel(
          window: memory,
          source: source,
          agenda: agenda ?? boardAgenda().agenda,
          day: day ?? calendarToday,
          actions: log.actions,
          now: () => now ?? calendarNow,
        ),
      ),
    );
    return (memory: memory, log: log);
  }

  testWidgets('All day, Anytime with the ticked task struck through, then the '
      'hours in order with the Now line before what is next', (tester) async {
    final source = await boardSource(tester);
    await panel(tester, source: source);

    expect(find.text('Today'), findsOneWidget);
    expect(find.text('Thu 10 Dec'), findsOneWidget);
    expect(find.text('All day'), findsOneWidget);
    expect(find.text("Ana's birthday"), findsOneWidget);
    expect(find.text('Anytime'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Review KAP-598')).dy,
      greaterThan(tester.getTopLeft(find.text("Ana's birthday")).dy),
    );
    expect(
      tester.getTopLeft(find.text('Review KAP-598')).dy,
      lessThan(tester.getTopLeft(find.text('Standup')).dy),
    );
    final ticked = tester.widget<Text>(
      find.text('Move the notes into the release page'),
    );
    expect(ticked.style!.decoration, TextDecoration.lineThrough);
    expect(find.text('Book the train'), findsNothing);

    double y(Finder f) => tester.getTopLeft(f).dy;
    final order = [
      find.text('Standup'),
      key('calendar-panel-now'),
      find.text('Pricing review with Arjun'),
      find.text('Send the deck'),
      find.text('Design review: Calendar'),
      find.text('Hiring panel'),
      find.text('Quote for the deck'),
    ];
    for (var i = 1; i < order.length; i++) {
      expect(y(order[i]), greaterThan(y(order[i - 1])), reason: '$i');
    }
    expect(find.text('10:40'), findsOneWidget);
    expect(find.text('in 20 min'), findsOneWidget);
    expect(find.text('14:30–15:00 · overlaps'), findsOneWidget);
    expect(find.text('11:00–11:45 · Google Meet'), findsOneWidget);
    expect(
      find.descendant(
        of: key('calendar-note-quote'),
        matching: find.byType(ReminderBell),
      ),
      findsOneWidget,
    );
  }, variant: onMac);

  testWidgets('on a 12-hour clock every time fits on one line in its '
      'column', (tester) async {
    final source = await boardSource(tester);
    await panel(tester, source: source, region: sunday12);
    for (final time in ['9:30 AM', '10:40 AM', '11:00 AM', '12:00 PM']) {
      final text = tester.renderObject<RenderParagraph>(find.text(time).first);
      expect(
        text.getMaxIntrinsicWidth(double.infinity),
        lessThanOrEqualTo(text.size.width),
        reason: time,
      );
    }
    expect(find.text('11:00 AM–11:45 AM · Google Meet'), findsOneWidget);
  }, variant: onMac);

  testWidgets('it holds the calendars open while it is on screen, and closes '
      'them when it goes', (tester) async {
    final source = await boardSource(tester);
    await panel(tester, source: source);
    expect(source.isOpen, isTrue);
    await tester.pumpWidget(const SizedBox());
    expect(source.isOpen, isFalse);
  }, variant: onMac);

  testWidgets('a panel and the page open the calendars together and close '
      'them only once both have gone', (tester) async {
    final source = await boardSource(tester);
    source.open();
    await panel(tester, source: source);
    await tester.pumpWidget(const SizedBox());
    expect(source.isOpen, isTrue);
    source.close();
    expect(source.isOpen, isFalse);
  }, variant: onMac);

  testWidgets('an empty day says so in one line', (tester) async {
    await panel(tester, agenda: agendaOf(), day: DateTime(2026, 12, 20));
    expect(find.text('Sunday'), findsOneWidget);
    expect(find.text('20 Dec'), findsOneWidget);
    expect(find.text('Nothing on this day'), findsOneWidget);
    expect(
      find.text('Give a note or task a time to see it here.'),
      findsOneWidget,
    );
    expect(key('calendar-panel-now'), findsNothing);
  }, variant: onMac);

  testWidgets('a meeting swaps in its Details with "‹ Today", and Esc or the '
      'way back brings the day back', (tester) async {
    final source = await boardSource(tester);
    final (:memory, :log) = await panel(tester, source: source);
    await tester.tap(find.text('Pricing review with Arjun'));
    await tester.pumpAndSettle();

    expect(key('calendar-details'), findsOneWidget);
    expect(find.text('Today · 11:00–11:45 · in 20 min'), findsOneWidget);
    expect(find.text('Arjun Mehta, Nadia Khan and you'), findsOneWidget);
    expect(find.text('Google Meet'), findsOneWidget);
    expect(find.text('Review KAP-598'), findsNothing);
    await tester.tap(key('calendar-details-meeting-note'));
    expect(log.meetingNotes.single.title, 'Pricing review with Arjun');

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(memory.panelPick, isNull);
    expect(find.text('Review KAP-598'), findsOneWidget);

    await tester.tap(find.text('Pricing review with Arjun'));
    await tester.pumpAndSettle();
    await tester.tap(key('calendar-details-back'));
    await tester.pumpAndSettle();
    expect(key('calendar-details'), findsNothing);
  }, variant: onMac);

  testWidgets('a task opens the task\'s own pane under "‹ Today", and its '
      'menu on a right-click; ticking it ticks it in its note; a note opens '
      'in Notes', (tester) async {
    final (:memory, :log) = await panel(tester);
    await tester.tap(key('calendar-tick-standup:Review KAP-598'));
    expect(log.ticks, [('Review KAP-598', true)]);

    await rightClick(tester, find.text('Send the deck'));
    expect(log.menus, ['Send the deck']);
    expect(memory.panelPick, isNull, reason: 'a right-click opens nothing');

    await tester.tap(find.text('Send the deck'));
    await tester.pumpAndSettle();
    expect(memory.panelPick, const TaskPick('call:Send the deck'));
    expect(key('harness-task-pane'), findsOneWidget);
    expect(log.panes.last, 'Send the deck');
    expect(find.text('‹ Today'), findsOneWidget);
    await tester.tap(key('calendar-details-back'));
    await tester.pumpAndSettle();
    expect(memory.panelPick, isNull);

    await tester.tap(find.text('Send the deck'));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(memory.panelPick, isNull, reason: 'esc goes back to the day');

    memory.pickInPanel(null);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Quote for the deck'));
    expect(log.notes, ['quote']);
  }, variant: onMac);

  testWidgets('Open in Calendar opens the page at the panel\'s day', (
    tester,
  ) async {
    final (memory: _, :log) = await panel(tester, day: DateTime(2026, 12, 14));
    await tester.tap(key('calendar-open-in-calendar'));
    expect(log.calendars, [DateTime(2026, 12, 14)]);
  }, variant: onMac);

  testWidgets('the keyboard reaches a meeting, and Return opens it', (
    tester,
  ) async {
    final source = await boardSource(tester);
    final (:memory, log: _) = await panel(tester, source: source);
    for (var i = 0; i < 30 && memory.panelPick == null; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      final focus = FocusManager.instance.primaryFocus?.context;
      final onPricing =
          focus != null &&
          find
              .ancestor(
                of: find.byElementPredicate((e) => e == focus),
                matching: find.byKey(
                  ValueKey('calendar-meeting-${boardMeetings()[2].key}'),
                ),
              )
              .evaluate()
              .isNotEmpty;
      if (onPricing) {
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
      }
    }
    expect(memory.panelPick, isNotNull);
    expect(find.text('Arjun Mehta, Nadia Khan and you'), findsOneWidget);
  }, variant: onMac);

  testWidgets('the close button closes the panel', (tester) async {
    final (:memory, log: _) = await panel(tester);
    await tester.tap(key('calendar-panel-close'));
    expect(memory.panelOpen, isFalse);
  }, variant: onMac);

  group('the first run', () {
    testWidgets('on a Mac, Use Apple Calendar leads, with the person\'s own '
        'items listed under it; once closed it never shows again', (
      tester,
    ) async {
      final store = MemoryLocalStore();
      final apple = FakeDeviceCalendar();
      final source = fakeSource(
        keychain: MemorySecureStore(),
        store: store,
        device: apple,
        providers: [
          testProvider(CalendarKind.google),
          testProvider(CalendarKind.outlook),
        ],
        now: () => calendarNow,
      );
      addTearDown(source.dispose);
      await panel(tester, source: source);

      expect(key('calendar-panel-intro'), findsOneWidget);
      expect(find.text('See your meetings here'), findsOneWidget);
      final first = tester.widget<TextButton>(
        find.descendant(
          of: key('calendar-intro-apple'),
          matching: find.byType(TextButton),
        ),
      );
      expect(
        first.style!.backgroundColor!.resolve({}),
        tester.element(key('calendar-intro-apple')).palette.accentFill,
      );
      expect(find.text('Use Apple Calendar'), findsOneWidget);
      expect(find.text('Google Calendar'), findsOneWidget);
      expect(find.text('Outlook'), findsOneWidget);
      double top(String kind) =>
          tester.getTopLeft(key('calendar-intro-$kind')).dy;
      double left(String kind) =>
          tester.getTopLeft(key('calendar-intro-$kind')).dx;
      expect(top('google'), greaterThan(top('apple')));
      expect(top('outlook'), top('google'));
      expect(left('google'), left('apple'));
      expect(left('outlook'), greaterThan(left('google')));
      expect(
        find.text('Kapy Notes only reads your calendars.'),
        findsOneWidget,
      );
      expect(find.text('Send the deck'), findsOneWidget);

      await tester.tap(find.text('Use Apple Calendar'));
      await tester.pumpAndSettle();
      expect(apple.requests, 1);

      await tester.pumpWidget(const SizedBox());
      expect(source.prefs.panelIntroSeen, isTrue);
      final again = fakeSource(
        keychain: MemorySecureStore(),
        store: store,
        device: FakeDeviceCalendar(),
        providers: [testProvider(CalendarKind.google)],
        now: () => calendarNow,
      );
      addTearDown(again.dispose);
      await panel(tester, source: again);
      expect(key('calendar-panel-intro'), findsNothing);
    }, variant: onMac);

    testWidgets('on Linux, Google Calendar leads and Outlook is quiet', (
      tester,
    ) async {
      final source = fakeSource(
        keychain: MemorySecureStore(),
        providers: [
          testProvider(CalendarKind.google),
          testProvider(CalendarKind.outlook),
        ],
        now: () => calendarNow,
      );
      addTearDown(source.dispose);
      await panel(tester, source: source);
      expect(find.text('Use Apple Calendar'), findsNothing);
      final palette = tester.element(key('calendar-panel-intro')).palette;
      Color fill(String kind) => tester
          .widget<TextButton>(
            find.descendant(
              of: key('calendar-intro-$kind'),
              matching: find.byType(TextButton),
            ),
          )
          .style!
          .backgroundColor!
          .resolve({})!;
      expect(fill('google'), palette.accentFill);
      expect(fill('outlook'), palette.controlBackground);
      expect(key('calendar-intro-apple'), findsNothing);
      final google = tester.getTopLeft(key('calendar-intro-google'));
      final outlook = tester.getTopLeft(key('calendar-intro-outlook'));
      expect(outlook.dy, greaterThan(google.dy));
      expect(outlook.dx, google.dx);
    }, variant: onLinux);

    testWidgets('while Google is open the first run says to tick both boxes, '
        'and says why when they were left unticked', (tester) async {
      final signIn = FakeSignIn(
        failure: const CalendarAuthException(CalendarAuthProblem.missingAccess),
      )..hold = Completer<void>();
      final source = fakeSource(
        keychain: MemorySecureStore(),
        providers: [
          testProvider(CalendarKind.google),
          testProvider(CalendarKind.outlook),
        ],
        signIn: signIn,
        now: () => calendarNow,
      );
      addTearDown(source.dispose);
      await panel(tester, source: source);
      String note() =>
          tester.widget<Text>(key('calendar-intro-note')).data ?? '';
      expect(note(), 'Kapy Notes only reads your calendars.');

      await tester.tap(key('calendar-intro-google'));
      await tester.pump();
      expect(note(), "Tick both boxes on Google's page.");

      signIn.hold!.complete();
      signIn.hold = null;
      await tester.pumpAndSettle();
      expect(
        note(),
        'Kapy Notes needs to see your calendars and events. Try again and '
        "tick both boxes on Google's page.",
      );
      expect(
        tester.widget<Text>(key('calendar-intro-note')).style?.color,
        tester.element(key('calendar-panel-intro')).palette.dangerText,
      );
      expect(source.accounts, isEmpty);
      expect(key('calendar-panel-intro'), findsOneWidget);
    }, variant: onLinux);

    testWidgets('connecting Outlook from the first run keeps its line', (
      tester,
    ) async {
      final signIn = FakeSignIn(
        failure: const CalendarAuthException(CalendarAuthProblem.cancelled),
      )..hold = Completer<void>();
      final source = fakeSource(
        keychain: MemorySecureStore(),
        providers: [testProvider(CalendarKind.outlook)],
        signIn: signIn,
        now: () => calendarNow,
      );
      addTearDown(source.dispose);
      await panel(tester, source: source);
      await tester.tap(key('calendar-intro-outlook'));
      await tester.pump();
      expect(
        tester.widget<Text>(key('calendar-intro-note')).data,
        'Kapy Notes only reads your calendars.',
      );
      signIn.hold!.complete();
      signIn.hold = null;
      await tester.pumpAndSettle();
      expect(
        tester.widget<Text>(key('calendar-intro-note')).data,
        'Kapy Notes only reads your calendars.',
        reason: 'a cancelled sign-in says nothing',
      );
    }, variant: onLinux);

    testWidgets('closing the panel after its intro marks it seen once the '
        'panel is gone, with what listens to the calendars still standing', (
      tester,
    ) async {
      final source = fakeSource(
        keychain: MemorySecureStore(),
        store: MemoryLocalStore(),
        device: FakeDeviceCalendar(),
        providers: [testProvider(CalendarKind.google)],
        now: () => calendarNow,
      );
      addTearDown(source.dispose);
      final shown = ValueNotifier(true);
      addTearDown(shown.dispose);
      await pumpCalendar(
        tester,
        CalendarScope(
          source: source,
          child: ValueListenableBuilder(
            valueListenable: shown,
            builder: (context, on, _) {
              CalendarScope.maybeOf(context);
              return SizedBox(
                width: calendarPanelWidth,
                child: on
                    ? CalendarPanel(
                        window: memoryAt(calendarNow)..setPanelOpen(true),
                        source: source,
                        agenda: boardAgenda().agenda,
                        day: calendarToday,
                        actions: ActionLog().actions,
                        now: () => calendarNow,
                      )
                    : null,
              );
            },
          ),
        ),
      );
      expect(key('calendar-panel-intro'), findsOneWidget);

      shown.value = false;
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(source.prefs.panelIntroSeen, isTrue);
    }, variant: onMac);

    testWidgets('its × puts the first run away for good (KAP-1049)', (
      tester,
    ) async {
      final source = fakeSource(
        keychain: MemorySecureStore(),
        store: MemoryLocalStore(),
        device: FakeDeviceCalendar(),
        providers: [testProvider(CalendarKind.google)],
        now: () => calendarNow,
      );
      addTearDown(source.dispose);
      await panel(tester, source: source);
      expect(key('calendar-panel-intro'), findsOneWidget);
      final close = key('calendar-intro-close');
      expect(tester.getSize(close), const Size(28, 28));
      await tester.tapAt(tester.getCenter(close) + const Offset(11, 11));
      await tester.pumpAndSettle();
      expect(key('calendar-panel-intro'), findsNothing);
      expect(source.prefs.panelIntroSeen, isTrue);
      expect(tester.takeException(), isNull);
    }, variant: onMac);

    testWidgets('with a calendar connected, there is no first run', (
      tester,
    ) async {
      final source = await boardSource(tester);
      await panel(tester, source: source);
      expect(key('calendar-panel-intro'), findsNothing);
      expect(source.prefs.panelIntroSeen, isFalse);
    }, variant: onMac);
  });
}
