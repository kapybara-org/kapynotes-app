import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/calendar/calendar_model.dart';
import 'package:kapy_notes/calendar/calendar_oauth.dart';
import 'package:kapy_notes/calendar/calendar_source.dart';
import 'package:kapy_notes/calendar/calendar_writer.dart';
import 'package:kapy_notes/calendar/change_events_in_build.dart';
import 'package:kapy_notes/core/toast.dart';
import 'package:kapy_notes/ui/calendar/calendar_details.dart';
import 'package:kapy_notes/ui/calendar/calendar_memory.dart';
import 'package:kapy_notes/ui/calendar/change_event.dart';
import 'package:kapy_notes/ui/calendar/event_editor.dart';
import 'package:material_ui/material_ui.dart';

import '../calendar/calendar_fakes.dart';
import '../test_fonts.dart';
import 'calendar_harness.dart';

void main() {
  setUpAll(loadTestFonts);
  setUp(() => changeEventsInBuild = true);
  tearDown(() => changeEventsInBuild = false);

  Finder key(String name) => find.byKey(ValueKey(name));

  final standup = CalendarEvent(
    kind: workCalendar.kind,
    accountId: workCalendar.accountId,
    calendarId: workCalendar.id,
    eventId: 'standup',
    title: 'Standup',
    start: DateTime(2026, 12, 10, 10).toUtc(),
    end: DateTime(2026, 12, 10, 10, 30).toUtc(),
    response: CalendarResponse.accepted,
    version: 'v1',
  );
  final weekly = CalendarEvent(
    kind: standup.kind,
    accountId: standup.accountId,
    calendarId: standup.calendarId,
    eventId: 'weekly',
    version: 'v1',
    title: 'Weekly sync',
    start: DateTime(2026, 12, 10, 12).toUtc(),
    end: DateTime(2026, 12, 10, 13).toUtc(),
    occurrence: DateTime(2026, 12, 10, 12).toUtc(),
  );
  final review = CalendarEvent(
    kind: standup.kind,
    accountId: standup.accountId,
    calendarId: standup.calendarId,
    eventId: 'review',
    version: 'v1',
    title: 'Pricing review',
    start: DateTime(2026, 12, 10, 15).toUtc(),
    end: DateTime(2026, 12, 10, 16).toUtc(),
    organizer: const CalendarPerson(name: 'Sam', self: true),
    attendees: const [
      CalendarPerson(name: 'Priya Rao', email: 'priya@acme.com'),
      CalendarPerson(name: 'Arjun Mehta', email: 'arjun@acme.com'),
      CalendarPerson(name: 'Nadia Khan', email: 'nadia@acme.com'),
    ],
  );
  final theirs = CalendarEvent(
    kind: standup.kind,
    accountId: standup.accountId,
    calendarId: standup.calendarId,
    eventId: 'theirs',
    version: 'v1',
    title: 'Board meeting',
    start: DateTime(2026, 12, 10, 17).toUtc(),
    end: DateTime(2026, 12, 10, 18).toUtc(),
    organizer: const CalendarPerson(name: 'Priya Rao'),
    lock: CalendarLock.organizer,
  );

  final trip = CalendarEvent(
    kind: standup.kind,
    accountId: standup.accountId,
    calendarId: standup.calendarId,
    eventId: 'trip',
    title: 'Offsite',
    start: DateTime.utc(2026, 12, 10),
    end: DateTime.utc(2026, 12, 12),
    allDay: true,
    version: 'v1',
  );

  late FakeSignIn signIn;
  late FakeWriter writer;

  /// A source over one Google account holding the events above, its
  /// changes allowed when [allowed].
  Future<CalendarSource> sourceOf(
    WidgetTester tester, {
    bool allowed = true,
  }) async {
    final keychain = MemorySecureStore();
    signIn = FakeSignIn()
      ..changeAnswer = CalendarTokens(
        accessToken: 'change-access',
        refreshToken: 'change-refresh',
        expiresAt: DateTime.utc(2100),
      );
    writer = FakeWriter();
    final source = fakeSource(
      keychain: keychain,
      now: () => calendarNow,
      signIn: signIn,
      providers: [testProvider(CalendarKind.google)],
      readers: {
        googleAccount().key: FakeReader(
          [workCalendar],
          {
            'work': [standup, weekly, review, theirs, trip],
          },
        ),
      },
      writers: {googleAccount().key: writer},
    );
    addTearDown(source.dispose);
    await connectAccounts(keychain, [googleAccount()]);
    source.open();
    await source.refresh();
    if (allowed) await source.allowChanges(googleAccount());
    addTearDown(source.close);
    return source;
  }

  CalendarEvent shown(CalendarSource source, String id) => source
      .eventsBetween(calendarToday, calendarToday.add(const Duration(days: 1)))
      .firstWhere((e) => e.eventId == id);

  bool showing(CalendarSource source, String id) => source
      .eventsBetween(calendarToday, calendarToday.add(const Duration(days: 1)))
      .any((e) => e.eventId == id);

  /// A page to change things from, and its context.
  Future<BuildContext> page(WidgetTester tester) async {
    late BuildContext context;
    await pumpCalendar(
      tester,
      Builder(
        builder: (inner) {
          context = inner;
          return const SizedBox.expand();
        },
      ),
    );
    return context;
  }

  CalendarChange later(CalendarEvent event, Duration by) => CalendarChange(
    title: event.title,
    start: event.start.add(by),
    end: event.end.add(by),
    location: event.location,
  );

  testWidgets('a build without the switch changes nothing and asks nothing', (
    tester,
  ) async {
    final source = await sourceOf(tester, allowed: false);
    changeEventsInBuild = false;
    final context = await page(tester);
    unawaited(
      changeCalendarEvent(
        context,
        source,
        shown(source, 'standup'),
        later(standup, const Duration(minutes: 45)),
      ),
    );
    unawaited(deleteCalendarEvent(context, source, shown(source, 'standup')));
    await tester.pumpAndSettle();
    expect(key('change-events'), findsNothing);
    expect(find.byType(SnackBar), findsNothing);
    expect(signIn.changeAsked, isEmpty);
    expect(writer.writes, isEmpty);
    expect(showing(source, 'standup'), isTrue);
  });

  testWidgets('a meeting\'s Details offer no change or delete without the '
      'switch, and Change and Delete event with it', (tester) async {
    final source = await sourceOf(tester);
    Future<void> details() => pumpCalendar(
      tester,
      SizedBox(
        width: CalendarDetails.width,
        child: CalendarDetails(
          pick: MeetingPick(shown(source, 'standup')),
          agenda: boardAgenda().agenda,
          events: [shown(source, 'standup')],
          source: source,
          actions: ActionLog().actions,
          now: calendarNow,
          back: 'Today',
          onBack: () {},
        ),
      ),
    );

    changeEventsInBuild = false;
    await details();
    expect(key('calendar-details-change'), findsNothing);
    expect(find.text('Delete event'), findsNothing);

    changeEventsInBuild = true;
    await tester.pumpWidget(const SizedBox());
    await details();
    expect(key('calendar-details-change'), findsOneWidget);
    expect(find.text('Delete event'), findsOneWidget);
  });

  testWidgets('the first change in an account asks once, and Not now changes '
      'nothing', (tester) async {
    final source = await sourceOf(tester, allowed: false);
    final context = await page(tester);
    unawaited(
      changeCalendarEvent(
        context,
        source,
        shown(source, 'standup'),
        later(standup, const Duration(minutes: 45)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Change events from Kapy Notes?'), findsOneWidget);
    expect(
      find.text(
        "Kapy Notes changes an event only when you do. You'll sign in to "
        'Google again to allow it.',
      ),
      findsOneWidget,
    );
    await tester.tap(key('change-events-not-now'));
    await tester.pumpAndSettle();
    expect(signIn.changeAsked, isEmpty);
    expect(writer.writes, isEmpty);
    expect(source.canChange(googleAccount()), isFalse);
  });

  testWidgets('Continue signs in to change, then the move is written and its '
      'Undo writes it back', (tester) async {
    final source = await sourceOf(tester, allowed: false);
    final context = await page(tester);
    unawaited(
      changeCalendarEvent(
        context,
        source,
        shown(source, 'standup'),
        later(standup, const Duration(minutes: 45)),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(key('change-events-continue'));
    await tester.pumpAndSettle();
    expect(signIn.changeAsked, [googleAccount()]);
    expect(
      writer.writes.single.$2!.start,
      standup.start.add(const Duration(minutes: 45)),
    );
    expect(find.text('Moved to Thu 10:45'), findsOneWidget);

    await tester.tap(key('toast-action'));
    await tester.pumpAndSettle();
    expect(writer.writes, hasLength(2));
    expect(writer.writes.last.$2!.start, standup.start);
    expect(writer.writes.last.$2!.end, standup.end);
  });

  testWidgets('a move snaps its start to a quarter hour and keeps its length; '
      'a resize keeps its start', (tester) async {
    final source = await sourceOf(tester);
    final context = await page(tester);
    unawaited(
      moveCalendarEvent(
        context,
        source,
        shown(source, 'standup'),
        const Duration(minutes: 37),
      ),
    );
    await tester.pumpAndSettle();
    final moved = writer.writes.single.$2!;
    expect(moved.start.toLocal(), DateTime(2026, 12, 10, 10, 30));
    expect(moved.end.difference(moved.start), const Duration(minutes: 30));
    await tester.pump(calendarUndoTime);
    await tester.pumpAndSettle();

    final before = writer.writes.length;
    final reread = shown(source, 'standup');
    unawaited(
      resizeCalendarEvent(
        context,
        source,
        reread,
        eventStart(reread).add(const Duration(minutes: 52)),
      ),
    );
    await tester.pumpAndSettle();
    expect(writer.writes, hasLength(before + 1));
    final longer = writer.writes.last.$2!;
    expect(longer.start, reread.start);
    expect(longer.end.difference(longer.start), const Duration(minutes: 45));
  });

  testWidgets('a repeating event asks which, with This one as the main '
      'button, and All of them changes the series', (tester) async {
    final source = await sourceOf(tester);
    final context = await page(tester);
    unawaited(
      changeCalendarEvent(
        context,
        source,
        shown(source, 'weekly'),
        later(weekly, const Duration(minutes: 30)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Change this one, or all of them?'), findsOneWidget);
    expect(
      find.descendant(
        of: key('toast-second-action'),
        matching: find.text('This one'),
      ),
      findsOneWidget,
    );
    expect(
      find.ancestor(
        of: find.text('This one'),
        matching: find.byType(FilledButton),
      ),
      findsOneWidget,
    );
    await tester.tap(key('toast-action'));
    await tester.pumpAndSettle();
    expect(writer.asked.single.$1, CalendarSpan.all);
  });

  testWidgets('all of a series that is another day where it repeats asks to '
      'move only this one, naming its city where it can', (tester) async {
    expect(
      seriesDayLine('America/New_York'),
      'For all of them, that’s another day in New York, where this event '
      'repeats. You can move only this one, or use your calendar.',
    );
    expect(
      seriesDayLine('Eastern Standard Time'),
      'For all of them, that’s another day in this event’s own time zone. '
      'You can move only this one, or use your calendar.',
    );
    final source = await sourceOf(tester);
    final context = await page(tester);
    writer.answer = const CalendarWriteResult(
      CalendarWriteOutcome.refused,
      otherDay: true,
      zone: 'America/New_York',
    );
    unawaited(
      changeCalendarEvent(
        context,
        source,
        shown(source, 'weekly'),
        later(weekly, const Duration(minutes: 30)),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(key('toast-action'));
    await tester.pumpAndSettle();
    expect(find.text(seriesDayLine('America/New_York')), findsOneWidget);
    expect(find.text('Cancel'), findsOneWidget);
    writer.answer = const CalendarWriteResult(
      CalendarWriteOutcome.done,
      version: 'v2',
    );
    await tester.tap(find.text('Move this one'));
    await tester.pumpAndSettle();
    expect(writer.asked.map((each) => each.$1), [
      CalendarSpan.all,
      CalendarSpan.one,
    ]);
    expect(find.textContaining('Moved to'), findsOneWidget);
    await tester.pump(calendarUndoTime);
    await tester.pumpAndSettle();
  });

  testWidgets('a repeating event moved to another day can move only this one', (
    tester,
  ) async {
    final source = await sourceOf(tester);
    final context = await page(tester);
    unawaited(
      changeCalendarEvent(
        context,
        source,
        shown(source, 'weekly'),
        later(weekly, const Duration(days: 1)),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Only this one can move to another day here. To move all of them, '
        'use your calendar.',
      ),
      findsOneWidget,
    );
    await tester.tap(key('toast-second-action'));
    await tester.pumpAndSettle();
    expect(writer.asked.single.$1, CalendarSpan.one);
  });

  testWidgets('guests are asked about first: Cancel writes nothing, Send '
      'tells them and says so', (tester) async {
    final source = await sourceOf(tester);
    final context = await page(tester);
    final move = later(review, const Duration(hours: 1));
    unawaited(
      changeCalendarEvent(context, source, shown(source, 'review'), move),
    );
    await tester.pumpAndSettle();
    expect(find.text('Tell 3 guests about the new time?'), findsOneWidget);
    await tester.tap(key('toast-action'));
    await tester.pumpAndSettle();
    expect(writer.writes, isEmpty);

    unawaited(
      changeCalendarEvent(context, source, shown(source, 'review'), move),
    );
    await tester.pumpAndSettle();
    await tester.tap(key('toast-second-action'));
    await tester.pumpAndSettle();
    expect(writer.asked.single, (CalendarSpan.one, true));
    expect(find.text('Moved to Thu 16:00. Guests were told.'), findsOneWidget);
    expect(find.text('Guests get told again.'), findsOneWidget);
  });

  testWidgets('someone else\'s meeting says who can change it, and nothing '
      'is asked or written', (tester) async {
    final source = await sourceOf(tester, allowed: false);
    final context = await page(tester);
    unawaited(
      changeCalendarEvent(
        context,
        source,
        shown(source, 'theirs'),
        later(theirs, const Duration(hours: 1)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Only Priya can change this meeting.'), findsOneWidget);
    expect(key('change-events'), findsNothing);
    expect(writer.writes, isEmpty);
  });

  testWidgets('a change made elsewhere first offers Try again, and nothing '
      'is tried again on its own', (tester) async {
    final source = await sourceOf(tester);
    writer.answer = const CalendarWriteResult(
      CalendarWriteOutcome.changedElsewhere,
    );
    final context = await page(tester);
    unawaited(
      changeCalendarEvent(
        context,
        source,
        shown(source, 'standup'),
        later(standup, const Duration(minutes: 45)),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.text("This changed in Google Calendar, so your change wasn't made."),
      findsOneWidget,
    );
    expect(find.text('Try again'), findsOneWidget);
    await tester.pump(const Duration(minutes: 1));
    expect(writer.writes, hasLength(1));

    writer.answer = CalendarWriteResult.noConnection;
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(writer.writes, hasLength(2));
    expect(
      find.text("No connection. Your change wasn't made."),
      findsOneWidget,
    );
  });

  group('a delete', () {
    setUp(() => Toast.debugAnimateLifetimeInTests = true);
    tearDown(() => Toast.debugAnimateLifetimeInTests = false);

    testWidgets('leaves at once and goes to the calendar only once its Undo '
        'is gone', (tester) async {
      final source = await sourceOf(tester);
      final context = await page(tester);
      unawaited(deleteCalendarEvent(context, source, shown(source, 'standup')));
      await tester.pump();
      await tester.pump();
      expect(find.text('Deleted'), findsOneWidget);
      expect(showing(source, 'standup'), isFalse);
      expect(writer.writes, isEmpty);

      await tester.pump(calendarUndoTime - const Duration(seconds: 1));
      expect(writer.writes, isEmpty);
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(writer.writes.single.$2, isNull);
      expect(writer.writes.single.$1.eventId, 'standup');
    });

    testWidgets('taken back with Undo is never sent', (tester) async {
      final source = await sourceOf(tester);
      final context = await page(tester);
      unawaited(deleteCalendarEvent(context, source, shown(source, 'standup')));
      await tester.pump();
      await tester.pump();
      await tester.tap(key('toast-action'));
      await tester.pump();
      expect(showing(source, 'standup'), isTrue);
      await tester.pump(calendarUndoTime * 2);
      await tester.pumpAndSettle();
      expect(writer.writes, isEmpty);
    });

    testWidgets('of a meeting with guests asks to cancel it for them first', (
      tester,
    ) async {
      final source = await sourceOf(tester);
      final context = await page(tester);
      unawaited(deleteCalendarEvent(context, source, shown(source, 'review')));
      await tester.pump();
      await tester.pump();
      expect(find.text('Cancel this meeting for 3 guests?'), findsOneWidget);
      expect(find.text('Keep it'), findsOneWidget);
      await tester.tap(find.text('Keep it'));
      await tester.pump();
      expect(showing(source, 'review'), isTrue);
      await tester.pump(calendarUndoTime * 2);
      await tester.pumpAndSettle();
      expect(writer.writes, isEmpty);
    });
  });

  test('the words for what changed, and for what didn\'t go through', () {
    final from = standup;
    CalendarChange by(Duration move, [Duration longer = Duration.zero]) =>
        CalendarChange(
          title: from.title,
          start: from.start.add(move),
          end: from.end.add(move + longer),
        );
    expect(
      changedLine(monday24, from, by(const Duration(days: 1, hours: 5))),
      'Moved to Fri 15:00',
    );
    expect(
      changedLine(
        monday24,
        from,
        by(Duration.zero, const Duration(minutes: 60)),
      ),
      'Now 10:00 to 11:30',
    );
    expect(
      changedLine(
        monday24,
        from,
        CalendarChange(
          title: 'Standup, short',
          start: from.start,
          end: from.end,
        ),
      ),
      'Changed',
    );
    expect(allowLine(CalendarAllowResult.allowed), isNull);
    expect(
      allowLine(CalendarAllowResult.needsAdmin),
      'Your organization has to allow this first. Kapy Notes still shows your '
      'events.',
    );
    expect(
      allowLine(CalendarAllowResult.stopped),
      'Nothing changed. Your events still show as before.',
    );
  });

  testWidgets('an all-day event moves by whole days, and less than half a '
      'day moves nothing', (tester) async {
    final source = await sourceOf(tester);
    final context = await page(tester);
    unawaited(
      moveCalendarEvent(
        context,
        source,
        shown(source, 'trip'),
        const Duration(hours: 5),
      ),
    );
    await tester.pumpAndSettle();
    expect(writer.writes, isEmpty);

    unawaited(
      moveCalendarEvent(
        context,
        source,
        shown(source, 'trip'),
        const Duration(days: 1, hours: 3),
      ),
    );
    await tester.pumpAndSettle();
    final moved = writer.writes.single.$2!;
    expect(moved.allDay, isTrue);
    expect(moved.start, DateTime.utc(2026, 12, 11));
    expect(moved.end, DateTime.utc(2026, 12, 13));
  });

  testWidgets('Change opens the editor in Details; Done writes what changed, '
      'and nothing when nothing did', (tester) async {
    final source = await sourceOf(tester);
    addTearDown(() => calendarChanging.value = null);
    await pumpCalendar(
      tester,
      SizedBox(
        width: CalendarDetails.width,
        child: CalendarDetails(
          pick: MeetingPick(shown(source, 'standup')),
          agenda: boardAgenda().agenda,
          events: [shown(source, 'standup')],
          source: source,
          actions: ActionLog().actions,
          now: calendarNow,
          back: 'Today',
          onBack: () {},
        ),
      ),
    );

    await tester.tap(key('calendar-details-change'));
    await tester.pumpAndSettle();
    expect(key('calendar-event-editor'), findsOneWidget);
    await tester.tap(key('calendar-edit-done'));
    await tester.pumpAndSettle();
    expect(key('calendar-event-editor'), findsNothing);
    expect(writer.writes, isEmpty);

    await tester.tap(key('calendar-details-change'));
    await tester.pumpAndSettle();
    await tester.enterText(key('calendar-edit-title'), 'Standup, longer');
    await tester.tap(key('calendar-edit-done'));
    await tester.pumpAndSettle();
    final changed = writer.writes.single.$2!;
    expect(changed.title, 'Standup, longer');
    expect(changed.start, standup.start);
    expect(changed.end, standup.end);
    expect(find.text('Changed'), findsOneWidget);
  });

  group('dragging', () {
    Future<void> dragBy(WidgetTester tester, Finder from, Offset by) async {
      final start = tester.getCenter(from);
      final gesture = await tester.startGesture(start);
      await tester.pump(const Duration(milliseconds: 50));
      await gesture.moveTo(start + by - const Offset(0, 20));
      await tester.pump();
      await gesture.moveTo(start + by);
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();
    }

    testWidgets('a meeting dragged down the hours moves later, on a quarter '
        'hour, and keeps its length', (tester) async {
      final source = await sourceOf(tester);
      await pumpCalendarPage(tester, source: source);
      final standup = shown(source, 'standup');
      await dragBy(
        tester,
        key('calendar-meeting-${standup.key}'),
        const Offset(0, 46 * 2),
      );
      final moved = writer.writes.single.$2!;
      final start = moved.start.toLocal();
      expect(start.day, 10);
      expect(start.hour, greaterThanOrEqualTo(11));
      expect(start.minute % 15, 0);
      expect(moved.end.difference(moved.start), const Duration(minutes: 30));
    }, variant: onMac);

    testWidgets('an all-day event dragged by its second day to the next day '
        'in Week moves a whole day', (tester) async {
      final source = await sourceOf(tester);
      await pumpCalendarPage(tester, source: source, view: CalendarView.week);
      final trip = shown(source, 'trip');
      final bar = key('calendar-meeting-${trip.key}').last;
      final next = key(
        'calendar-all-day-${calendarToday.add(const Duration(days: 2)).toIso8601String()}',
      );
      await dragBy(
        tester,
        bar,
        Offset(tester.getCenter(next).dx - tester.getCenter(bar).dx, 0),
      );
      final moved = writer.writes.single.$2!;
      expect(moved.allDay, isTrue);
      expect(moved.start, DateTime.utc(2026, 12, 11));
      expect(moved.end, DateTime.utc(2026, 12, 13));
    }, variant: onMac);
  });
}
