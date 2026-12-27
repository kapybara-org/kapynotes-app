import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/ai/meeting_brief.dart' show KapyLinkKind;
import 'package:kapy_notes/calendar/calendar_http.dart';
import 'package:kapy_notes/calendar/calendar_model.dart';
import 'package:kapy_notes/calendar/calendar_region.dart';
import 'package:kapy_notes/calendar/calendar_source.dart';
import 'package:kapy_notes/calendar/meeting_notes.dart';
import 'package:kapy_notes/calendar/upcoming_meetings.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/data/note_days.dart';
import 'package:kapy_notes/notify/reminder.dart';
import 'package:kapy_notes/notify/reminder_scheduler.dart';
import 'package:kapy_notes/ui/calendar/calendar_page.dart';
import 'package:kapy_notes/ui/calendar/calendar_panel.dart';
import 'package:kapy_notes/ui/calendar/meeting_line.dart' show meetingMention;
import 'package:kapy_notes/ui/editor/note_field.dart';
import 'package:kapy_notes/ui/editor/note_header.dart';
import 'package:material_ui/material_ui.dart';

import '../calendar/calendar_fakes.dart';
import '../fake_kapy_ai.dart';
import '../golden_test.dart'
    show goldenDays, goldenNotes, goldenTasks, pumpForGolden;
import '../notify/fakes.dart' as notify;
import '../test_fonts.dart';
import 'calendar_harness.dart';

/// Meeting to note (F10, V09, P04) through the whole window: Meeting note in
/// a meeting's Details makes the note on the meeting's day with its link,
/// and from then on opens it.
void main() {
  setUpAll(loadTestFonts);

  Finder key(String name) => find.byKey(ValueKey(name));

  /// The golden window's day, 1 September 2026, at 15:38.
  final day = DateTime(2026, 9, 1);

  CalendarEvent pricing({
    String id = 'pricing',
    DateTime? start,
    DateTime? occurrence,
    int people = 2,
  }) => CalendarEvent(
    kind: workCalendar.kind,
    accountId: workCalendar.accountId,
    calendarId: workCalendar.id,
    eventId: id,
    occurrence: occurrence,
    title: 'Pricing review with Arjun',
    start: (start ?? DateTime(2026, 9, 1, 16)).toUtc(),
    end: (start ?? DateTime(2026, 9, 1, 16))
        .add(const Duration(minutes: 45))
        .toUtc(),
    attendees: [
      const CalendarPerson(name: 'Sam', self: true),
      for (var i = 1; i <= people; i++)
        CalendarPerson(
          name: i == 1
              ? 'Arjun Mehta'
              : i == 2
              ? 'Nadia Khan'
              : 'Person $i',
          email: 'p$i@example.com',
        ),
    ],
  );

  Future<CalendarSource> app(
    WidgetTester tester, {
    List<CalendarEvent>? events,
    TargetPlatform platform = TargetPlatform.macOS,
    Size size = const Size(1440, 900),
    bool withTasks = false,
    Brightness brightness = Brightness.dark,
    KapyAi? kapyAi,
  }) async {
    final source = await boardSource(tester, events: events ?? [pricing()]);
    source.prefs.panelIntroSeen = true;
    await pumpForGolden(
      tester,
      size: size,
      brightness: brightness,
      platform: platform,
      calendars: source,
      withDays: true,
      withTasks: withTasks,
      kapyAi: kapyAi,
    );
    await tester.pumpAndSettle();
    return source;
  }

  Future<void> openPanel(WidgetTester tester) async {
    await tester.tap(key('page-calendar'));
    await tester.pumpAndSettle();
    expect(find.byType(CalendarPanel), findsOneWidget);
  }

  Note? madeFrom(CalendarEvent event) {
    for (final note in goldenNotes.notes) {
      final meeting = goldenDays.meetingOf(note.id);
      if (meeting != null && meetingKey(meeting) == eventMeetingKey(event)) {
        return note;
      }
    }
    return null;
  }

  Future<void> meetingNote(WidgetTester tester, CalendarEvent event) async {
    await tester.tap(key('calendar-meeting-${event.key}'));
    await tester.pumpAndSettle();
    await tester.tap(key('calendar-details-meeting-note'));
    await tester.pumpAndSettle();
  }

  // KAP-1000: "What's on this afternoon?" lists every event then, so the
  // brief says the afternoon is empty only once the calendar has been read.
  group('a question about a part of the day', () {
    Future<FakeKapyAi> ask(
      WidgetTester tester, {
      TargetPlatform platform = TargetPlatform.iOS,
      Size size = const Size(402, 874),
      CalendarSource? calendars,
    }) async {
      final wasAvailable = kapyAiAvailable;
      kapyAiAvailable = true;
      addTearDown(() => kapyAiAvailable = wasAvailable);
      final kapyAi = FakeKapyAi();
      final source =
          calendars ?? await boardSource(tester, events: [pricing()]);
      source.prefs.panelIntroSeen = true;
      await pumpForGolden(
        tester,
        size: size,
        brightness: Brightness.light,
        platform: platform,
        calendars: source,
        withDays: true,
        withNote: false,
        withTasks: true,
        kapyAi: kapyAi,
      );
      await tester.pumpAndSettle();
      if (key('note-back').evaluate().isNotEmpty) {
        await tester.tap(key('note-back'));
        await tester.pumpAndSettle();
      }
      return kapyAi;
    }

    testWidgets('on a phone, before the Calendar tab has shown, the brief '
        'never says the afternoon is empty', (tester) async {
      final kapyAi = await ask(tester);
      final brief = kapyAi.meetings!('What’s on this afternoon?');
      expect(
        brief?.text ?? '',
        isNot(contains('Nothing is on the calendar then.')),
      );
    });

    testWidgets('on a phone, a calendar that couldn’t be read is never told '
        'as an empty afternoon', (tester) async {
      final keychain = MemorySecureStore();
      await tester.runAsync(() => connectAccounts(keychain, [googleAccount()]));
      final source = fakeSource(
        keychain: keychain,
        now: () => calendarNow,
        providers: [testProvider(CalendarKind.google)],
        readers: {
          googleAccount().key: FakeReader(
            [workCalendar],
            {
              'work': [pricing()],
            },
          )..fail = const CalendarReadException(CalendarReadProblem.offline),
        },
      );
      addTearDown(source.dispose);
      final kapyAi = await ask(tester, calendars: source);
      await tester.tap(key('bar-calendar'));
      await tester.pumpAndSettle();
      final brief = kapyAi.meetings!('What’s on this afternoon?');
      expect(
        brief?.text ?? '',
        isNot(contains('Nothing is on the calendar then.')),
      );
    });

    testWidgets('on a phone, once the Calendar tab has shown, the brief '
        'lists the afternoon', (tester) async {
      final kapyAi = await ask(tester);
      await tester.tap(key('bar-calendar'));
      await tester.pumpAndSettle();
      final brief = kapyAi.meetings!('What’s on this afternoon?')!;
      expect(brief.text, contains('- 16:00–16:45: Pricing review with Arjun'));
      expect(brief.text, isNot(contains('Nothing is on the calendar then.')));
      expect(
        [for (final link in brief.links) link.kind],
        [KapyLinkKind.meeting],
      );
    });

    testWidgets('on a computer, before the calendar has shown, the brief '
        'never says the afternoon is empty', (tester) async {
      final kapyAi = await ask(
        tester,
        platform: TargetPlatform.macOS,
        size: const Size(1440, 900),
      );
      final brief = kapyAi.meetings!('What’s on this afternoon?');
      expect(
        brief?.text ?? '',
        isNot(contains('Nothing is on the calendar then.')),
      );
    });
  });

  group('on a computer', () {
    testWidgets('Meeting note makes a note titled after the meeting on its '
        'day, linked to it, open in a tab: the title, then a line to type '
        'on, with the time and people in its meeting line', (tester) async {
      final event = pricing();
      await app(tester);
      await openPanel(tester);
      final before = goldenNotes.notes.length;
      await meetingNote(tester, event);

      expect(goldenNotes.notes, hasLength(before + 1));
      final note = madeFrom(event)!;
      expect(note.body, 'Pricing review with Arjun\n\n');
      expect(goldenDays.dayOf(note.id), day);
      final link = goldenDays.meetingOf(note.id)!;
      expect(link.source, MeetingSource.google);
      expect(link.event, 'pricing');
      expect(
        [for (final p in link.people) p.name],
        ['Arjun Mehta', 'Nadia Khan'],
      );
      expect(key('note-meeting-line'), findsOneWidget);
      expect(find.text('16:00–16:45 · Arjun Mehta and Nadia Khan'), findsOne);
      // The list row names the meeting by its time and people, never its
      // title a second time.
      expect(
        find.textContaining('● 16:00–16:45 · Arjun Mehta', findRichText: true),
        findsOneWidget,
      );
      expect(
        find.textContaining('● Pricing review', findRichText: true),
        findsNothing,
      );

      // Its Details now open it, and it sits under its meeting.
      expect(find.text('Open note'), findsOneWidget);
      await tester.tap(key('calendar-details-meeting-note'));
      await tester.pumpAndSettle();
      expect(goldenNotes.notes, hasLength(before + 1));
      await tester.tap(key('calendar-details-back'));
      await tester.pumpAndSettle();
      expect(key('calendar-meeting-note-${note.id}'), findsOneWidget);
    }, variant: onMac);

    // KAP-939: Kapy AI reads a meeting's own note as that meeting, never as
    // an earlier one with the same people, and reads it as a note.
    testWidgets("Get me ready reads the meeting's own note as the same "
        'meeting', (tester) async {
      final wasAvailable = kapyAiAvailable;
      kapyAiAvailable = true;
      addTearDown(() => kapyAiAvailable = wasAvailable);
      final kapyAi = FakeKapyAi();
      final event = pricing();
      await app(tester, kapyAi: kapyAi);
      await openPanel(tester);
      await meetingNote(tester, event);
      final note = madeFrom(event)!;

      final brief = kapyAi.meetings!('Get me ready for the pricing review')!;
      expect(
        brief.text,
        contains('Its meeting note, the same meeting: ${note.title}'),
      );
      expect(brief.text, isNot(contains('Last note with the same people')));
      expect(brief.noteIds, [note.id]);
      expect(
        [
          for (final link in brief.links)
            if (link.kind == KapyLinkKind.note) link.id,
        ],
        [note.id],
      );
    });

    testWidgets('a meeting note nobody named, its first words the meeting\'s '
        'title, still names the meeting by its time and people in its row', (
      tester,
    ) async {
      final event = pricing();
      await app(tester);
      await openPanel(tester);
      await meetingNote(tester, event);
      final note = madeFrom(event)!;
      goldenNotes.updateBody(
        note.id,
        '${Note.untitled}\nPricing review with Arjun\n',
      );
      await tester.pumpAndSettle();
      expect(
        find.textContaining('● 16:00–16:45 · Arjun Mehta', findRichText: true),
        findsOneWidget,
      );
      expect(
        find.textContaining('● Pricing review', findRichText: true),
        findsNothing,
      );
    }, variant: onMac);

    testWidgets('a meeting with twelve people copies eight, in the link and '
        'in the note', (tester) async {
      final event = pricing(people: 12);
      final source = await app(tester, events: [event]);
      source.prefs.meetingDetails = true;
      await openPanel(tester);
      await meetingNote(tester, event);
      final note = madeFrom(event)!;
      expect(goldenDays.meetingOf(note.id)!.people, hasLength(8));
      expect(note.body, contains('Person 8'));
      expect(note.body, isNot(contains('Person 9')));
      expect(note.body, isNot(contains('Person 12')));
    }, variant: onMac);

    testWidgets('with "Put the time and people in the note" on, the body '
        'starts with them under the title', (tester) async {
      final event = pricing();
      final source = await app(tester);
      source.prefs.meetingDetails = true;
      await openPanel(tester);
      await meetingNote(tester, event);
      expect(
        madeFrom(event)!.body,
        'Pricing review with Arjun\n'
        '16:00–16:45 · With Arjun Mehta and Nadia Khan\n\n',
      );
    }, variant: onMac);

    testWidgets('a deleted note no longer counts: Meeting note makes another', (
      tester,
    ) async {
      final event = pricing();
      await app(tester);
      await openPanel(tester);
      await meetingNote(tester, event);
      final first = madeFrom(event)!;
      expect(find.text('Open note'), findsOneWidget);
      goldenNotes.delete(first.id);
      await tester.pumpAndSettle();
      expect(find.text('Meeting note'), findsOneWidget);
      await tester.tap(key('calendar-details-meeting-note'));
      await tester.pumpAndSettle();
      expect(madeFrom(event)!.id, isNot(first.id));
    }, variant: onMac);

    testWidgets('each occurrence of a repeating meeting gets its own note', (
      tester,
    ) async {
      final today = pricing(
        id: 'weekly',
        occurrence: DateTime(2026, 9, 1, 16).toUtc(),
      );
      final nextWeek = pricing(
        id: 'weekly',
        start: DateTime(2026, 9, 8, 16),
        occurrence: DateTime(2026, 9, 8, 16).toUtc(),
      );
      await app(tester, events: [today, nextWeek]);
      await openPanel(tester);
      await meetingNote(tester, today);
      expect(madeFrom(today), isNotNull);
      expect(madeFrom(nextWeek), isNull);
      expect(meetingNoteOf(nextWeek, goldenDays, goldenNotes.byId), isNull);
    }, variant: onMac);

    for (final on in [true, false]) {
      testWidgets(
        on
            ? 'with "Link earlier notes with the same people" on, Details '
                  'names the last note with them'
            : 'with it off, Details links no earlier note',
        (tester) async {
          final source = await app(tester);
          source.prefs.linkEarlierNotes = on;
          final note = goldenNotes.notes.firstWhere((n) => !n.isDrawing);
          expect(
            goldenDays.setMeeting(
              note.id,
              meetingCopyOf(
                pricing(id: 'last-week', start: DateTime(2026, 8, 25, 16)),
              ),
            ),
            isTrue,
          );
          await openPanel(tester);
          await tester.tap(key('calendar-meeting-${pricing().key}'));
          await tester.pumpAndSettle();
          expect(
            find.textContaining('Last time: ${note.title}'),
            on ? findsOneWidget : findsNothing,
          );
        },
        variant: onMac,
      );
    }

    testWidgets('Last time names a note nobody named by its first words', (
      tester,
    ) async {
      final source = await app(tester);
      source.prefs.linkEarlierNotes = true;
      final note = goldenNotes.notes.firstWhere((n) => !n.isDrawing);
      goldenNotes.updateBody(
        note.id,
        '${Note.untitled}\nPricing, the old plan\n',
      );
      expect(
        goldenDays.setMeeting(
          note.id,
          meetingCopyOf(
            pricing(id: 'last-week', start: DateTime(2026, 8, 25, 16)),
          ),
        ),
        isTrue,
      );
      await openPanel(tester);
      await tester.tap(key('calendar-meeting-${pricing().key}'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Last time: Pricing, the old plan'),
        findsOneWidget,
      );
      expect(find.textContaining('Last time: ${Note.untitled}'), findsNothing);
    }, variant: onMac);

    testWidgets('the meeting line of a note whose calendar this device '
        'doesn\'t have opens Details from the note\'s copy', (tester) async {
      await app(tester, events: const []);
      final note = goldenNotes.notes.firstWhere((n) => !n.isDrawing);
      expect(
        goldenDays.setMeeting(
          note.id,
          const NoteMeeting(
            source: MeetingSource.microsoft,
            calendar: 'elsewhere',
            event: 'gone',
            title: 'Budget sync',
            start: 1788271200000,
            end: 1788274800000,
            people: [MeetingPerson(name: 'Asha Rao', email: '')],
          ),
        ),
        isTrue,
      );
      await tester.tap(find.text(note.title).first);
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: key('note-meeting-line'),
          matching: find.textContaining('Budget sync · '),
        ),
        findsOneWidget,
      );
      await tester.tap(key('note-meeting-line'));
      await tester.pumpAndSettle();
      expect(find.byType(CalendarPanel), findsOneWidget);
      expect(key('calendar-details'), findsOneWidget);
      expect(
        find.descendant(
          of: key('calendar-details'),
          matching: find.text('Budget sync'),
        ),
        findsOneWidget,
      );
      expect(find.text('Asha Rao'), findsOneWidget);
      expect(find.text('Open note'), findsOneWidget);
    }, variant: onMac);
  });

  group('on a phone', () {
    testWidgets('Meeting note leaves the Details sheet for the new note\'s '
        'page', (tester) async {
      final event = pricing();
      await app(
        tester,
        platform: TargetPlatform.iOS,
        size: const Size(393, 852),
      );
      final back = key('note-back');
      if (back.evaluate().isNotEmpty) {
        await tester.tap(back);
        await tester.pumpAndSettle();
      }
      await tester.tap(key('bar-calendar'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Pricing review with Arjun'));
      await tester.pumpAndSettle();
      expect(key('phone-calendar-details'), findsOneWidget);
      await tester.tap(key('calendar-details-meeting-note'));
      await tester.pumpAndSettle();
      expect(key('phone-calendar-details'), findsNothing);
      final note = madeFrom(event)!;
      expect(goldenDays.dayOf(note.id), day);
      expect(key('note-meeting-line'), findsOneWidget);

      await tester.tap(key('note-meeting-line'));
      await tester.pumpAndSettle();
      expect(key('phone-calendar-details'), findsOneWidget);
      expect(find.text('Open note'), findsOneWidget);
    }, variant: onIPhone);
  });

  group('a tapped meeting-start reminder', () {
    Future<ReminderScheduler> withReminders(
      WidgetTester tester, {
      required bool on,
      TargetPlatform platform = TargetPlatform.macOS,
      Size size = const Size(1440, 900),
      List<CalendarEvent>? events,
    }) async {
      final reminders = ReminderScheduler(
        host: notify.FakeHost(),
        read: () => const [],
        store: notify.MemoryStore(),
        now: () => calendarNow,
      );
      addTearDown(reminders.dispose);
      final source = await boardSource(tester, events: events ?? [pricing()]);
      source.prefs
        ..panelIntroSeen = true
        ..meetingReminders = on;
      await pumpForGolden(
        tester,
        size: size,
        brightness: Brightness.dark,
        platform: platform,
        calendars: source,
        withDays: true,
        reminders: reminders,
      );
      await tester.pumpAndSettle();
      return reminders;
    }

    Future<void> tap(
      WidgetTester tester,
      ReminderScheduler reminders,
      CalendarEvent event,
    ) async {
      reminders.taps.offer(
        ReminderTap(
          ReminderKind.meeting,
          recordId: meetingReminderId(event)!,
          noteId: '',
        ).payload(at: calendarNow, exact: true),
      );
      await tester.pumpAndSettle();
      expect(reminders.taps.pending, isNull);
    }

    testWidgets('takes notes: it makes the meeting\'s note, and once made, '
        'opens it', (tester) async {
      final event = pricing();
      final reminders = await withReminders(tester, on: true);
      final before = goldenNotes.notes.length;
      await tap(tester, reminders, event);
      expect(goldenNotes.notes, hasLength(before + 1));
      final note = madeFrom(event)!;
      expect(goldenDays.dayOf(note.id), day);
      expect(key('note-meeting-line'), findsOneWidget);

      await tap(tester, reminders, event);
      expect(goldenNotes.notes, hasLength(before + 1));
    }, variant: onMac);

    testWidgets('of two meetings starting in the same minute, it takes notes '
        'for the one it was for', (tester) async {
      final first = pricing();
      final second = pricing(id: 'second');
      final reminders = await withReminders(
        tester,
        on: true,
        events: [first, second],
      );
      await tap(tester, reminders, second);
      expect(madeFrom(second), isNotNull);
      expect(madeFrom(first), isNull);
    }, variant: onMac);

    testWidgets('on a phone, the note opens as the page', (tester) async {
      final event = pricing();
      final reminders = await withReminders(
        tester,
        on: true,
        platform: TargetPlatform.iOS,
        size: const Size(402, 874),
      );
      await tap(tester, reminders, event);
      expect(madeFrom(event), isNotNull);
      expect(key('note-meeting-line'), findsOneWidget);
    }, variant: onIPhone);

    testWidgets('with the switch turned off since, it reads nothing and opens '
        'the meeting\'s day in Calendar', (tester) async {
      final event = pricing();
      final reminders = await withReminders(tester, on: false);
      final before = goldenNotes.notes.length;
      await tap(tester, reminders, event);
      expect(goldenNotes.notes, hasLength(before));
      expect(find.byType(CalendarPageBody), findsOneWidget);
    }, variant: onMac);
  });

  group("When's Add from Calendar's +", () {
    /// Adds [title] from a phone's Calendar +, as a note with [note]; the
    /// notes there were before.
    Future<int> add(
      WidgetTester tester,
      String title, {
      bool note = false,
    }) async {
      await app(
        tester,
        platform: TargetPlatform.iOS,
        size: const Size(393, 852),
        withTasks: true,
      );
      final before = goldenNotes.notes.length;
      final back = key('note-back');
      if (back.evaluate().isNotEmpty) {
        await tester.tap(back);
        await tester.pumpAndSettle();
      }
      await tester.tap(key('bar-calendar'));
      await tester.pumpAndSettle();
      await tester.tap(key('phone-new'));
      await tester.pumpAndSettle();
      if (note) {
        await tester.tap(key('when-add-note'));
        await tester.pump();
      }
      await tester.enterText(key('when-title'), title);
      await tester.pump();
      await tester.tap(key('when-save'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 6));
      return before;
    }

    testWidgets('makes a task with its time, by default', (tester) async {
      await add(tester, 'Call the bank');
      final made = [
        for (final entry in goldenTasks.index.entries)
          if (entry.time.v != null) entry,
      ];
      expect(made, hasLength(1));
      expect(
        goldenNotes.notes.where((n) => n.body == 'Call the bank'),
        isEmpty,
      );
    }, variant: onIPhone);

    testWidgets('with Note, makes a note named by the title, on the day and '
        'at the time', (tester) async {
      final before = await add(tester, 'Standup prep', note: true);
      expect(goldenNotes.notes, hasLength(before + 1));
      final made = goldenNotes.notes.singleWhere(
        (n) => n.body == 'Standup prep',
      );
      expect(goldenDays.timeOf(made.id), isNotNull);
      expect(goldenDays.dayOf(made.id), isNotNull);
      expect([
        for (final entry in goldenTasks.index.entries)
          if (entry.time.v != null) entry,
      ], isEmpty);
    }, variant: onIPhone);
  });

  // KAP-900: the meeting line and the body sit under the header however its
  // details wrap, beside a reminder time and a Total, on a computer and on a
  // tablet alike.
  group('a meeting note with a time and a Total', () {
    const title = 'Pricing prep notes for the quarterly review';

    /// Opens the note in a [size] window on [platform].
    Future<void> open(
      WidgetTester tester,
      Size size,
      TargetPlatform platform,
    ) async {
      await app(tester, size: size, platform: platform);
      final note = goldenNotes.notes.firstWhere((n) => !n.isDrawing);
      goldenNotes.updateBody(
        note.id,
        '$title\n- [ ] pay the deposit\nrent: 1200 eur\n'
        'deposit: 15000000 eur',
      );
      expect(
        goldenDays.setTime(note.id, day, 17 * 60 + 30, alert: true),
        isTrue,
      );
      expect(goldenDays.setMeeting(note.id, meetingCopyOf(pricing())), isTrue);
      await tester.pumpAndSettle();
    }

    /// In a [size] window: where the note's date, Total, time and meeting
    /// line are, and where its body starts.
    Future<({Rect edited, Rect total, Rect time, Rect meeting, double body})>
    header(WidgetTester tester, Size size) async {
      tester.view.physicalSize = size;
      await tester.pumpAndSettle();
      final field = tester.state<NoteFieldState>(find.byType(NoteField).first);
      for (final name in ['note-total', 'note-time']) {
        expect(
          key(name).hitTestable(),
          findsOneWidget,
          reason: '$name at $size',
        );
      }
      expect(
        tester.getRect(key('note-meeting-line')).right,
        lessThanOrEqualTo(
          tester.getRect(find.byType(NoteMetaRow)).left +
              tester.widget<NoteMetaRow>(find.byType(NoteMetaRow)).width +
              0.5,
        ),
        reason: 'the meeting line inside the column at $size',
      );
      expect(tester.takeException(), isNull);
      return (
        edited: tester.getRect(key('note-edited')),
        total: tester.getRect(key('note-total')),
        time: tester.getRect(key('note-time')),
        meeting: tester.getRect(key('note-meeting-line')),
        body: field.box!.localToGlobal(Offset(0, field.lineTop(1)!)).dy,
      );
    }

    void under(
      ({Rect edited, Rect total, Rect time, Rect meeting, double body}) wrapped,
      ({Rect edited, Rect total, Rect time, Rect meeting, double body}) wide,
    ) {
      expect(
        wrapped.time.top,
        greaterThanOrEqualTo(wrapped.edited.bottom - 0.5),
        reason: 'the details wrap',
      );
      expect(
        wrapped.meeting.top,
        greaterThanOrEqualTo(
          [
            wrapped.total.bottom,
            wrapped.time.bottom,
          ].reduce((a, b) => a > b ? a : b),
        ),
        reason: 'the meeting line under the wrapped details',
      );
      expect(
        wide.body,
        greaterThanOrEqualTo(wide.meeting.bottom),
        reason: 'the body under the meeting line with the details on one line',
      );
      expect(
        wrapped.body - wrapped.meeting.bottom,
        closeTo(wide.body - wide.meeting.bottom, 1),
        reason: 'the body as far under it as with the details on one line',
      );
    }

    testWidgets('in a narrow window, the meeting line and the body sit under '
        'the details where the Total and the time wrap', (tester) async {
      await open(tester, const Size(1440, 900), TargetPlatform.macOS);
      final wide = await header(tester, const Size(1440, 900));
      expect(wide.time.center.dy, closeTo(wide.edited.center.dy, 1));
      under(await header(tester, const Size(760, 900)), wide);
    }, variant: onMac);

    testWidgets('as the window narrows, the time never steps aside: it '
        'follows the Total onto the line under the date', (tester) async {
      await open(tester, const Size(1200, 900), TargetPlatform.macOS);
      for (var width = 1200.0; width >= 600; width -= 10) {
        final at = await header(tester, Size(width, 900));
        expect(
          at.time.left,
          greaterThanOrEqualTo(at.edited.left - 0.5),
          reason: 'at $width',
        );
      }
    }, variant: onMac);

    testWidgets('on an iPad in portrait, the meeting line and the body sit '
        'under the details where they wrap', (tester) async {
      await open(tester, const Size(1180, 820), TargetPlatform.iOS);
      final wide = await header(tester, const Size(1180, 820));
      under(await header(tester, const Size(820, 1180)), wide);
    }, variant: const TargetPlatformVariant({TargetPlatform.iOS}));
  });

  group('goldens', () {
    for (final brightness in Brightness.values) {
      final name = brightness.name;

      testWidgets('a meeting note beside its Details, $name', (tester) async {
        await app(tester, brightness: brightness);
        await openPanel(tester);
        await meetingNote(tester, pricing());
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('goldens/meeting_note_macos_$name.png'),
        );
      }, variant: onMac);

      testWidgets("a meeting note as a phone's page, $name", (tester) async {
        await app(
          tester,
          platform: TargetPlatform.iOS,
          size: const Size(393, 852),
          brightness: brightness,
        );
        final back = key('note-back');
        if (back.evaluate().isNotEmpty) {
          await tester.tap(back);
          await tester.pumpAndSettle();
        }
        await tester.tap(key('bar-calendar'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Pricing review with Arjun'));
        await tester.pumpAndSettle();
        await tester.tap(key('calendar-details-meeting-note'));
        await tester.pumpAndSettle();
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('goldens/meeting_note_phone_$name.png'),
        );
      }, variant: onIPhone);
    }
  });

  test('a row names a meeting by its title only where the note is named '
      'otherwise', () {
    final meeting = meetingCopyOf(pricing())!;
    const region = CalendarRegion(
      firstWeekday: DateTime.monday,
      use24Hour: true,
    );
    expect(
      meetingMention(meeting, 'Pricing review with Arjun', region),
      '16:00–16:45 · Arjun Mehta and Nadia Khan',
    );
    expect(
      meetingMention(meeting, 'Pricing prep', region),
      'Pricing review with Arjun',
    );
  });
}
