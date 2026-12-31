import 'dart:async';

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/calendar/calendar_model.dart';
import 'package:kapy_notes/calendar/calendar_oauth.dart';
import 'package:kapy_notes/calendar/calendar_source.dart';
import 'package:kapy_notes/calendar/calendar_writer.dart';
import 'package:kapy_notes/calendar/change_events_in_build.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/core/toast.dart';
import 'package:kapy_notes/ui/calendar/calendar_details.dart';
import 'package:kapy_notes/ui/calendar/calendar_memory.dart';
import 'package:kapy_notes/ui/calendar/calendar_parts.dart';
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
    List<CalendarEvent> more = const [],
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
            'work': [standup, weekly, review, theirs, trip, ...more],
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

  testWidgets(
    'the first change\'s Continue is filled, on a phone\'s sheet '
    'and in a computer\'s alert, and the alert keeps 20 at its top and '
    'foot as at its sides',
    (tester) async {
      final source = await sourceOf(tester, allowed: false);
      final mac = defaultTargetPlatform == TargetPlatform.macOS;
      late BuildContext context;
      await pumpCalendar(
        tester,
        Builder(
          builder: (inner) {
            context = inner;
            return const SizedBox.expand();
          },
        ),
        size: mac ? const Size(1000, 625) : const Size(393, 852),
      );
      unawaited(
        changeCalendarEvent(
          context,
          source,
          shown(source, 'standup'),
          later(standup, const Duration(minutes: 45)),
        ),
      );
      await tester.pumpAndSettle();
      final go = key('change-events-continue');
      final words = find.text('Continue');
      expect(
        Material.of(tester.element(words)).color,
        context.palette.accentFill,
      );
      expect(
        tester.renderObject<RenderParagraph>(words).text.style?.color,
        context.palette.onAccent,
      );
      if (mac) {
        final card = tester.getRect(
          find
              .descendant(
                of: key('change-events'),
                matching: find.byType(Material),
              )
              .first,
        );
        final title = tester.getRect(
          find.text('Change events from Kapy Notes?'),
        );
        final button = tester.getRect(go);
        expect(title.top - card.top, moreOrLessEquals(20, epsilon: 0.5));
        expect(title.left - card.left, moreOrLessEquals(20, epsilon: 0.5));
        expect(card.bottom - button.bottom, moreOrLessEquals(20, epsilon: 0.5));
        expect(card.right - button.right, moreOrLessEquals(20, epsilon: 0.5));
      }
      await tester.tap(key('change-events-not-now'));
      await tester.pumpAndSettle();
      expect(writer.writes, isEmpty);
    },
    variant: TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.macOS,
    }),
  );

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

  testWidgets(
    'no line about a change that wasn\'t made, nor any can\'t-change line, '
    'shows a tick or any other icon',
    (tester) async {
      final desktop = defaultTargetPlatform == TargetPlatform.macOS;
      final tick = key('toast-status-icon');
      CalendarEvent locked(String id, CalendarLock? lock) => CalendarEvent(
        kind: standup.kind,
        accountId: standup.accountId,
        calendarId: standup.calendarId,
        eventId: id,
        version: 'v1',
        title: id,
        start: DateTime(2026, 12, 10, 20).toUtc(),
        end: DateTime(2026, 12, 10, 21).toUtc(),
        lock: lock,
      );
      final locks = [
        for (final lock in CalendarLock.values)
          locked('lock-${lock.name}', lock),
      ];
      final spare = locked('spare', null);
      var source = await sourceOf(tester, more: [...locks, spare]);
      var context = await page(tester);
      Future<void> change(CalendarEvent event) async {
        unawaited(
          changeCalendarEvent(
            context,
            source,
            shown(source, event.eventId),
            later(event, const Duration(minutes: 45)),
          ),
        );
        await tester.pumpAndSettle();
      }

      await change(standup);
      expect(find.text('Moved to Thu 10:45'), findsOneWidget);
      expect(tick, desktop ? findsOneWidget : findsNothing);
      await tester.tap(key('toast-action'));
      await tester.pumpAndSettle();

      for (final (outcome, event) in [
        (CalendarWriteOutcome.changedElsewhere, standup),
        (CalendarWriteOutcome.noConnection, standup),
        (CalendarWriteOutcome.notAllowed, standup),
        (CalendarWriteOutcome.refused, standup),
        (CalendarWriteOutcome.gone, spare),
        (CalendarWriteOutcome.needsPermission, standup),
      ]) {
        writer.answer = CalendarWriteResult(outcome);
        final line = whyNotLine(source, shown(source, event.eventId), outcome);
        await change(event);
        expect(find.text(line), findsOneWidget, reason: outcome.name);
        expect(tick, findsNothing, reason: outcome.name);
      }

      for (final event in [theirs, ...locks]) {
        await change(event);
        final line = cantChangeLine(source, shown(source, event.eventId));
        expect(find.text(line), findsOneWidget, reason: event.eventId);
        expect(tick, findsNothing, reason: event.eventId);
      }

      source = await sourceOf(tester, allowed: false);
      context = await page(tester);
      for (final (problem, line) in [
        (
          CalendarAuthProblem.needsAdmin,
          allowLine(CalendarAllowResult.needsAdmin)!,
        ),
        (CalendarAuthProblem.offline, allowLine(CalendarAllowResult.offline)!),
        (CalendarAuthProblem.refused, allowLine(CalendarAllowResult.stopped)!),
      ]) {
        signIn.changeFailure = CalendarAuthException(problem);
        await change(standup);
        await tester.tap(key('change-events-continue'));
        await tester.pumpAndSettle();
        expect(find.text(line), findsOneWidget, reason: problem.name);
        expect(tick, findsNothing, reason: problem.name);
      }
      expect(writer.writes, isEmpty);
    },
    variant: TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.macOS,
    }),
  );

  testWidgets('the editor says which calendar a change goes to where the '
      'event shows from more than one, and nothing where it shows from one', (
    tester,
  ) async {
    final source = await sourceOf(tester);
    final outlook = CalendarEvent(
      kind: CalendarKind.outlook,
      accountId: 'outlook-account',
      calendarId: 'outlook-calendar',
      eventId: 'standup-outlook',
      title: standup.title,
      start: standup.start,
      end: standup.end,
      response: CalendarResponse.accepted,
      version: 'o1',
    );
    for (final (event, line) in [
      (
        standup.withCopies([outlook]),
        'Changes in Google Calendar. Outlook updates on its own.',
      ),
      (standup, null),
    ]) {
      await pumpCalendar(
        tester,
        CalendarEventEditor(
          event: event,
          source: source,
          sheet: false,
          today: calendarToday,
        ),
      );
      expect(copiesLine(source, event), line);
      expect(
        find.textContaining('on its own'),
        line == null ? findsNothing : findsOneWidget,
      );
      if (line != null) expect(find.text(line), findsOneWidget);
    }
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

  testWidgets('an overnight end shows its real day, Done writes nothing '
      'unchanged, and moving the start keeps the length', (tester) async {
    final night = CalendarEvent(
      kind: standup.kind,
      accountId: standup.accountId,
      calendarId: standup.calendarId,
      eventId: 'night',
      version: 'v1',
      title: 'Night train',
      start: DateTime(2026, 12, 10, 22).toUtc(),
      end: DateTime(2026, 12, 11, 9).toUtc(),
    );
    final source = await sourceOf(tester, more: [night]);
    addTearDown(() => calendarChanging.value = null);
    await pumpCalendarPage(tester, source: source);

    Future<void> openEditor() async {
      final meeting = key('calendar-meeting-${shown(source, 'night').key}');
      await tester.ensureVisible(meeting.first);
      await tester.pumpAndSettle();
      await tester.tap(meeting.first);
      await tester.pumpAndSettle();
      await tester.tap(key('calendar-details-change'));
      await tester.pumpAndSettle();
    }

    String endLabel() => tester
        .widget<Text>(
          find.descendant(
            of: key('calendar-edit-end'),
            matching: find.byType(Text),
          ),
        )
        .data!;

    await openEditor();
    expect(endLabel(), 'Tomorrow · 9:00');
    await tester.tap(key('calendar-edit-done'));
    await tester.pumpAndSettle();
    expect(writer.writes, isEmpty);

    await openEditor();
    await tester.enterText(key('calendar-edit-title'), 'Night train, quiet');
    await tester.tap(key('calendar-edit-done'));
    await tester.pumpAndSettle();
    final titled = writer.writes.single.$2!;
    expect(titled.title, 'Night train, quiet');
    expect(titled.start, night.start);
    expect(titled.end, night.end);
    writer.writes.clear();

    await openEditor();
    await tester.tap(key('calendar-edit-start'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(key('calendar-edit-time-1260'));
    await tester.tap(key('calendar-edit-time-1260'));
    await tester.pumpAndSettle();
    expect(endLabel(), 'Tomorrow · 8:00');
    await tester.tap(key('calendar-edit-done'));
    await tester.pumpAndSettle();
    final moved = writer.writes.single.$2!;
    expect(moved.start, DateTime(2026, 12, 10, 21).toUtc());
    expect(moved.end, DateTime(2026, 12, 11, 8).toUtc());
  });

  testWidgets('the person\'s own other address is not a guest', (tester) async {
    final mirror = CalendarEvent(
      kind: standup.kind,
      accountId: standup.accountId,
      calendarId: standup.calendarId,
      eventId: 'mirror',
      version: 'v1',
      title: 'Mirror',
      start: DateTime(2026, 12, 10, 11).toUtc(),
      end: DateTime(2026, 12, 10, 11, 30).toUtc(),
      organizer: const CalendarPerson(name: 'Sam', self: true),
      attendees: const [
        CalendarPerson(name: 'Sam Rivera', email: 'sam@rivera.studio'),
      ],
    );
    final source = await sourceOf(tester, more: [mirror]);
    addTearDown(() => calendarChanging.value = null);
    await pumpCalendarPage(tester, source: source);
    final meeting = key('calendar-meeting-${shown(source, 'mirror').key}');
    await tester.ensureVisible(meeting);
    await tester.pumpAndSettle();
    await tester.tap(meeting);
    await tester.pumpAndSettle();
    await tester.tap(key('calendar-details-change'));
    await tester.pumpAndSettle();
    expect(key('calendar-edit-guests'), findsNothing);
    await tester.enterText(key('calendar-edit-title'), 'Mirror, renamed');
    await tester.tap(key('calendar-edit-done'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Tell '), findsNothing);
    expect(writer.writes.single.$2!.title, 'Mirror, renamed');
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

    testWidgets('an all-day event dropped on the hours moves by that '
        'column\'s day only, and the same day writes nothing', (tester) async {
      final source = await sourceOf(tester);
      await pumpCalendarPage(tester, source: source, view: CalendarView.week);
      final trip = shown(source, 'trip');
      final bar = key('calendar-meeting-${trip.key}').first;

      Future<void> dropOn(DateTime day, int minute) async {
        final hours = key('calendar-hours-${day.toIso8601String()}');
        final box = tester.renderObject<RenderBox>(hours);
        final hour = box.size.height / 24;
        final at = box.localToGlobal(
          Offset(box.size.width / 2, minute / 60 * hour + 2),
        );
        final scrollables = find.ancestor(
          of: hours,
          matching: find.byType(Scrollable),
        );
        ScrollableState? vertical;
        for (var i = 0; i < tester.widgetList(scrollables).length; i++) {
          final state = tester.state<ScrollableState>(scrollables.at(i));
          if (state.position.axis == Axis.vertical) {
            vertical = state;
            break;
          }
        }
        final view = tester.getRect(scrollables.at(0));
        if (vertical != null &&
            (at.dy < view.top + 8 || at.dy > view.bottom - 8)) {
          final delta = at.dy - (view.top + view.height / 2);
          vertical.position.jumpTo(
            (vertical.position.pixels + delta).clamp(
              vertical.position.minScrollExtent,
              vertical.position.maxScrollExtent,
            ),
          );
          await tester.pumpAndSettle();
        }
        final landed = tester
            .renderObject<RenderBox>(hours)
            .localToGlobal(Offset(box.size.width / 2, minute / 60 * hour + 2));
        await dragBy(tester, bar, landed - tester.getCenter(bar));
      }

      await dropOn(calendarToday, 14 * 60);
      expect(writer.writes, isEmpty);

      await dropOn(calendarToday.add(const Duration(days: 1)), 14 * 60);
      final moved = writer.writes.single.$2!;
      expect(moved.allDay, isTrue);
      expect(moved.start, DateTime.utc(2026, 12, 11));
      expect(moved.end, DateTime.utc(2026, 12, 13));
    }, variant: onMac);

    /// Whether what [meeting] finds is drawn faded, as a change waits.
    Finder faded(Finder meeting) => find.ancestor(
      of: meeting,
      matching: find.byWidgetPredicate(
        (widget) => widget is Opacity && widget.opacity == calendarWaitingFade,
      ),
    );

    testWidgets('a moved meeting waits at its new place, faded, with its old '
        'place outlined while the question is open; Cancel puts it back', (
      tester,
    ) async {
      final source = await sourceOf(tester);
      await pumpCalendarPage(tester, source: source);
      final review = shown(source, 'review');
      final meeting = key('calendar-meeting-${review.key}');
      final was = key('calendar-meeting-was-${review.key}');
      final top = tester.getTopLeft(meeting).dy;
      await dragBy(tester, meeting, const Offset(0, 46 * 2));

      expect(find.text('Tell 3 guests about the new time?'), findsOneWidget);
      expect(writer.writes, isEmpty);
      expect(faded(meeting), findsOneWidget);
      expect(tester.getTopLeft(meeting).dy, greaterThan(top + 40));
      expect(tester.getTopLeft(was).dy, moreOrLessEquals(top, epsilon: 2));
      expect(
        tester.getSize(was).height,
        moreOrLessEquals(tester.getSize(meeting).height, epsilon: 2),
      );

      await tester.tap(key('toast-action'));
      await tester.pumpAndSettle();
      expect(writer.writes, isEmpty);
      expect(was, findsNothing);
      expect(faded(meeting), findsNothing);
      expect(tester.getTopLeft(meeting).dy, moreOrLessEquals(top));
    }, variant: onMac);

    testWidgets('with nothing to ask it waits at its new place, faded only '
        'while the write is under way, and no second drag starts', (
      tester,
    ) async {
      final source = await sourceOf(tester);
      writer.slow = Completer();
      await pumpCalendarPage(tester, source: source);
      final standup = shown(source, 'standup');
      final meeting = key('calendar-meeting-${standup.key}');
      final top = tester.getTopLeft(meeting).dy;
      await dragBy(tester, meeting, const Offset(0, 46 * 2));

      expect(writer.writes, hasLength(1));
      expect(faded(meeting), findsOneWidget);
      expect(key('calendar-meeting-was-${standup.key}'), findsNothing);
      final waitingTop = tester.getTopLeft(meeting).dy;
      expect(waitingTop, greaterThan(top + 40));

      await dragBy(tester, meeting, const Offset(0, 46 * 2));
      expect(writer.writes, hasLength(1));
      expect(
        tester.getTopLeft(meeting).dy,
        moreOrLessEquals(waitingTop, epsilon: 2),
      );

      writer.slow!.complete(
        const CalendarWriteResult(CalendarWriteOutcome.done, version: 'v2'),
      );
      await tester.pumpAndSettle();
      expect(faded(meeting), findsNothing);
      expect(find.textContaining('Moved to Thu'), findsOneWidget);
    }, variant: onMac);

    testWidgets('a resize waits at its new length, faded, and while it is '
        'under way neither its edge, Change nor Delete starts', (tester) async {
      final source = await sourceOf(tester);
      writer.slow = Completer();
      await pumpCalendarPage(tester, source: source);
      final standup = shown(source, 'standup');
      final meeting = key('calendar-meeting-${standup.key}');
      final edge = key('calendar-meeting-edge-${standup.key}');
      final height = tester.getSize(meeting).height;
      await tester.tap(meeting);
      await tester.pumpAndSettle();
      expect(key('calendar-details-change'), findsOneWidget);
      expect(key('calendar-details-delete'), findsOneWidget);
      await dragBy(tester, edge, const Offset(0, 46));

      expect(writer.writes, hasLength(1));
      final change = writer.writes.single.$2!;
      expect(change.start, standup.start);
      expect(change.end.isAfter(standup.end), isTrue);
      expect(faded(meeting), findsOneWidget);
      expect(tester.getSize(meeting).height, greaterThan(height + 15));
      expect(edge, findsNothing);
      expect(key('calendar-details-change'), findsNothing);
      expect(key('calendar-details-delete'), findsNothing);
      await deleteCalendarEvent(
        tester.element(meeting),
        source,
        shown(source, 'standup'),
      );
      await tester.pump();
      expect(writer.writes, hasLength(1));
      expect(meeting, findsOneWidget);

      writer.slow!.complete(
        const CalendarWriteResult(CalendarWriteOutcome.done, version: 'v2'),
      );
      await tester.pumpAndSettle();
      expect(faded(meeting), findsNothing);
      expect(key('calendar-details-change'), findsOneWidget);
      expect(key('calendar-details-delete'), findsOneWidget);
    }, variant: onMac);

    testWidgets('a resize of one of a series asks which, waits at its new '
        'length meanwhile, and the answer goes through', (tester) async {
      final source = await sourceOf(tester);
      await pumpCalendarPage(tester, source: source);
      final weekly = shown(source, 'weekly');
      final meeting = key('calendar-meeting-${weekly.key}');
      final height = tester.getSize(meeting).height;
      await dragBy(
        tester,
        key('calendar-meeting-edge-${weekly.key}'),
        const Offset(0, 46),
      );
      expect(find.text('Change this one, or all of them?'), findsOneWidget);
      expect(faded(meeting), findsOneWidget);
      expect(tester.getSize(meeting).height, greaterThan(height + 15));
      expect(key('calendar-meeting-was-${weekly.key}'), findsOneWidget);
      expect(writer.writes, isEmpty);

      await tester.tap(key('toast-action'));
      await tester.pumpAndSettle();
      expect(writer.writes, hasLength(1));
      expect(writer.writes.single.$2!.start, weekly.start);
      expect(writer.writes.single.$2!.end.isAfter(weekly.end), isTrue);
    }, variant: onMac);

    testWidgets('a write that fails puts the meeting back where its calendar '
        'has it, then says why', (tester) async {
      final source = await sourceOf(tester);
      writer.slow = Completer();
      await pumpCalendarPage(tester, source: source);
      final standup = shown(source, 'standup');
      final meeting = key('calendar-meeting-${standup.key}');
      final top = tester.getTopLeft(meeting).dy;
      await dragBy(tester, meeting, const Offset(0, 46 * 2));
      expect(faded(meeting), findsOneWidget);
      expect(
        find.text("No connection. Your change wasn't made."),
        findsNothing,
      );

      writer.slow!.complete(CalendarWriteResult.noConnection);
      await tester.pump();
      await tester.pump();
      expect(faded(meeting), findsNothing);
      expect(tester.getTopLeft(meeting).dy, moreOrLessEquals(top));
      await tester.pumpAndSettle();
      expect(
        find.text("No connection. Your change wasn't made."),
        findsOneWidget,
      );
    }, variant: onMac);

    testWidgets('All of them shows only the picked one at its new place '
        'while it waits', (tester) async {
      final next = CalendarEvent(
        kind: weekly.kind,
        accountId: weekly.accountId,
        calendarId: weekly.calendarId,
        eventId: weekly.eventId,
        version: 'v1',
        title: weekly.title,
        start: DateTime(2026, 12, 11, 12).toUtc(),
        end: DateTime(2026, 12, 11, 13).toUtc(),
        occurrence: DateTime(2026, 12, 11, 12).toUtc(),
      );
      final source = await sourceOf(tester, more: [next]);
      writer.slow = Completer();
      await pumpCalendarPage(tester, source: source, view: CalendarView.week);
      final picked = key('calendar-meeting-${shown(source, 'weekly').key}');
      final other = key('calendar-meeting-${next.key}');
      final top = tester.getTopLeft(picked).dy;
      final otherAt = tester.getTopLeft(other);
      await dragBy(tester, picked, const Offset(0, 46 * 2));
      expect(find.text('Change this one, or all of them?'), findsOneWidget);
      await tester.tap(key('toast-action'));
      await tester.pumpAndSettle();

      expect(writer.asked.single.$1, CalendarSpan.all);
      expect(faded(picked), findsOneWidget);
      expect(tester.getTopLeft(picked).dy, greaterThan(top + 40));
      expect(faded(other), findsNothing);
      expect(tester.getTopLeft(other), otherAt);
      writer.slow!.complete(CalendarWriteResult.noConnection);
      await tester.pumpAndSettle();
    }, variant: onMac);

    testWidgets('an all-day event waits on its new day in the all-day row, '
        'its old day outlined while the question is open', (tester) async {
      final party = CalendarEvent(
        kind: trip.kind,
        accountId: trip.accountId,
        calendarId: trip.calendarId,
        eventId: 'party',
        title: 'Team lunch',
        start: DateTime.utc(2026, 12, 10),
        end: DateTime.utc(2026, 12, 11),
        allDay: true,
        version: 'v1',
        organizer: review.organizer,
        attendees: review.attendees,
      );
      final source = await sourceOf(tester, more: [party]);
      await pumpCalendarPage(tester, source: source, view: CalendarView.week);
      final shownParty = shown(source, 'party');
      final bar = key('calendar-meeting-${shownParty.key}');
      final was = key('calendar-meeting-was-${shownParty.key}');
      final next = key(
        'calendar-all-day-${calendarToday.add(const Duration(days: 1)).toIso8601String()}',
      );
      final barAt = tester.getTopLeft(bar);
      await dragBy(
        tester,
        bar,
        Offset(tester.getCenter(next).dx - tester.getCenter(bar).dx, 0),
      );

      expect(find.text('Tell 3 guests about the new time?'), findsOneWidget);
      expect(faded(bar.first), findsNothing);
      expect(faded(bar.last), findsOneWidget);
      expect(tester.getTopLeft(bar.last).dx, greaterThan(barAt.dx + 20));
      expect(tester.getTopLeft(was).dx, moreOrLessEquals(barAt.dx, epsilon: 1));

      await tester.tap(key('toast-action'));
      await tester.pumpAndSettle();
      expect(writer.writes, isEmpty);
      expect(was, findsNothing);
      expect(bar, findsOneWidget);
      expect(faded(bar), findsNothing);
      expect(tester.getTopLeft(bar), barAt);
    }, variant: onMac);
  });

  testWidgets('on a phone, the day list shows the event waiting while the '
      'question about it is open, its old place outlined', (tester) async {
    final source = await sourceOf(tester);
    addTearDown(() => calendarChanging.value = null);
    await pumpPhoneCalendar(tester, source: source);
    final review = shown(source, 'review');
    final row = key('calendar-meeting-${review.key}');
    await tester.ensureVisible(row);
    await tester.pumpAndSettle();
    await tester.tap(row);
    await tester.pumpAndSettle();
    await tester.tap(key('calendar-details-change'));
    await tester.pumpAndSettle();
    await tester.enterText(key('calendar-edit-title'), 'Pricing review, final');
    await tester.tap(key('calendar-edit-done'));
    await tester.pumpAndSettle();

    expect(find.text('Tell 3 guests about the change?'), findsOneWidget);
    expect(key('calendar-meeting-was-${review.key}'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byWidgetPredicate(
          (widget) =>
              widget is Opacity && widget.opacity == calendarWaitingFade,
        ),
        matching: find.text('Pricing review, final'),
      ),
      findsWidgets,
    );
    await tester.tap(key('toast-action'));
    await tester.pumpAndSettle();
    expect(key('calendar-meeting-was-${review.key}'), findsNothing);
    expect(find.text('Pricing review, final'), findsNothing);
    expect(writer.writes, isEmpty);
  });

  testWidgets('a phone\'s editor draws Done 34 high with round ends, pressed '
      'anywhere in its 44 high row, and says "3 guests" when the names '
      'don\'t fit whole', (tester) async {
    final pair = CalendarEvent(
      kind: standup.kind,
      accountId: standup.accountId,
      calendarId: standup.calendarId,
      eventId: 'pair',
      version: 'v1',
      title: 'Pair',
      start: DateTime(2026, 12, 10, 17).toUtc(),
      end: DateTime(2026, 12, 10, 18).toUtc(),
      organizer: const CalendarPerson(name: 'Sam', self: true),
      attendees: const [
        CalendarPerson(name: 'Al', email: 'al@acme.com'),
        CalendarPerson(name: 'Bo', email: 'bo@acme.com'),
      ],
    );
    final source = await sourceOf(tester, more: [pair]);
    addTearDown(() => calendarChanging.value = null);
    await pumpPhoneCalendar(tester, source: source);

    Future<void> edit(String id) async {
      final row = key('calendar-meeting-${shown(source, id).key}');
      await tester.ensureVisible(row);
      await tester.pumpAndSettle();
      await tester.tap(row);
      await tester.pumpAndSettle();
      await tester.tap(key('calendar-details-change'));
      await tester.pumpAndSettle();
    }

    await edit('review');
    final guests = key('calendar-edit-guests');
    expect(tester.widget<Text>(guests).data, '3 guests');
    expect(
      tester.renderObject<RenderParagraph>(guests).didExceedMaxLines,
      isFalse,
    );

    final done = key('calendar-edit-done');
    final drawn = find.descendant(of: done, matching: find.byType(TextButton));
    expect(
      tester.getRect(guests).right,
      moreOrLessEquals(tester.getRect(drawn).right, epsilon: 1),
    );
    expect(tester.getSize(done).height, 44);
    expect(tester.getSize(drawn).height, 34);
    final shape = tester.widget<TextButton>(drawn).style!.shape!.resolve({});
    expect(shape, isA<StadiumBorder>());
    final area = tester.getRect(done);
    expect(area.top, lessThan(tester.getRect(drawn).top - 4));
    await tester.tapAt(Offset(tester.getRect(drawn).center.dx, area.top + 2));
    await tester.pumpAndSettle();
    expect(key('calendar-event-editor'), findsNothing);
    expect(writer.writes, isEmpty);

    await tester.tap(find.byType(ModalBarrier).last, warnIfMissed: false);
    await tester.pumpAndSettle();
    await edit('pair');
    expect(tester.widget<Text>(guests).data, 'Al and Bo');
    expect(
      tester.getRect(guests).right,
      moreOrLessEquals(tester.getRect(drawn).right, epsilon: 1),
    );
  });
}
