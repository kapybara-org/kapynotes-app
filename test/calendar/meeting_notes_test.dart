import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/calendar/calendar_model.dart';
import 'package:kapy_notes/calendar/calendar_region.dart';
import 'package:kapy_notes/calendar/meeting_notes.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/data/note_days.dart';

import '../app_test.dart' show MemoryStore;

/// A meeting note's link and words. All-day meetings are dates, never
/// instants, so run this file under a zone east of UTC and one west of it
/// too, as all_day_test.dart says:
///
///     TZ=Asia/Kolkata flutter test test/calendar/meeting_notes_test.dart
///     TZ=America/Los_Angeles flutter test test/calendar/meeting_notes_test.dart
void main() {
  const monday24 = CalendarRegion(
    firstWeekday: DateTime.monday,
    use24Hour: true,
  );
  final today = DateTime(2026, 12, 10);

  CalendarEvent meeting({
    String id = 'pricing',
    CalendarKind kind = CalendarKind.google,
    String title = 'Pricing review with Arjun',
    DateTime? start,
    Duration length = const Duration(minutes: 45),
    DateTime? occurrence,
    bool allDay = false,
    List<CalendarPerson> people = const [
      CalendarPerson(name: 'Arjun Mehta', email: 'arjun@example.com'),
      CalendarPerson(name: 'Nadia Khan', email: 'nadia@example.com'),
      CalendarPerson(name: 'Me', email: 'me@example.com', self: true),
    ],
  }) {
    final at = start ?? DateTime(2026, 12, 10, 11).toUtc();
    return CalendarEvent(
      kind: kind,
      accountId: 'person-1',
      calendarId: 'work@example.com',
      eventId: id,
      occurrence: occurrence,
      title: title,
      start: at,
      end: at.add(length),
      allDay: allDay,
      attendees: people,
    );
  }

  group('the link', () {
    test('copies which event it is, its title, time and the people other '
        'than this device\'s', () {
      final link = meetingCopyOf(meeting())!;
      expect(link.source, MeetingSource.google);
      expect(link.calendar, 'work@example.com');
      expect(link.event, 'pricing');
      expect(link.occurrence, isNull);
      expect(link.title, 'Pricing review with Arjun');
      expect(link.start, DateTime(2026, 12, 10, 11).millisecondsSinceEpoch);
      expect(
        [for (final p in link.people) p.name],
        ['Arjun Mehta', 'Nadia Khan'],
      );
    });

    test('leaves a room booked for the meeting out of its people', () {
      final link = meetingCopyOf(
        meeting(
          people: const [
            CalendarPerson(name: 'Arjun Mehta', email: 'arjun@example.com'),
            CalendarPerson(
              name: 'Room 2',
              email: 'room2@example.com',
              room: true,
            ),
          ],
        ),
      )!;
      expect([for (final p in link.people) p.name], ['Arjun Mehta']);
    });

    test('copies at most 8 people, and the note\'s words name no more', () {
      final twelve = [
        for (var i = 1; i <= 12; i++)
          CalendarPerson(name: 'Person $i', email: 'p$i@example.com'),
      ];
      final event = meeting(people: twelve);
      final link = meetingCopyOf(event)!;
      expect(link.people, hasLength(meetingPeopleMax));
      expect(link.people.last.name, 'Person 8');
      final body = meetingNoteBody(event, details: true, region: monday24);
      expect(body, contains('Person 8'));
      expect(body, isNot(contains('Person 9')));
      expect(body, isNot(contains('p9@example.com')));
      expect(body, isNot(contains('Person 12')));
    });

    test('each source keeps its own name; a phone\'s own calendars on '
        'Android link as this device\'s', () {
      expect(meetingSourceOf(CalendarKind.apple), MeetingSource.apple);
      expect(meetingSourceOf(CalendarKind.google), MeetingSource.google);
      expect(meetingSourceOf(CalendarKind.outlook), MeetingSource.microsoft);
      expect(meetingSourceOf(CalendarKind.android), MeetingSource.device);
      final android = meeting(kind: CalendarKind.android);
      final link = meetingCopyOf(android)!;
      expect(link.source, MeetingSource.device);
      expect(link.event, 'pricing');
      expect(eventMeetingKey(android), meetingKey(link));
      expect(eventMeetingKey(android), isNot(eventMeetingKey(meeting())));
      final copy = eventFromCopy(link);
      expect(copy.kind, CalendarKind.android);
      expect(copy.title, 'Pricing review with Arjun');
      expect(meetingEventOf(link, null).title, 'Pricing review with Arjun');
    });

    test('an id the contract can\'t keep makes no link', () {
      expect(meetingCopyOf(meeting(id: 'ünïcode')), isNull);
      expect(meetingCopyOf(meeting(id: 'x' * 161)), isNull);
    });

    test('each occurrence of a repeating meeting is its own', () {
      final first = meeting(
        id: 'standup',
        occurrence: DateTime.utc(2026, 12, 10, 4),
      );
      final second = meeting(
        id: 'standup',
        start: DateTime.utc(2026, 12, 11, 4),
        occurrence: DateTime.utc(2026, 12, 11, 4),
      );
      expect(
        meetingCopyOf(first)!.occurrence,
        first.occurrence!.millisecondsSinceEpoch,
      );
      expect(eventMeetingKey(first), isNot(eventMeetingKey(second)));
      expect(meetingKey(meetingCopyOf(first)!), eventMeetingKey(first));
    });
  });

  group('all day', () {
    final christmas = DateTime.utc(2026, 12, 25);
    final holiday = meeting(
      id: 'holiday',
      title: 'Christmas',
      start: christmas,
      length: const Duration(days: 1),
      allDay: true,
    );

    test('is kept as midnight UTC of its dates, the end exclusive', () {
      final link = meetingCopyOf(holiday)!;
      expect(link.allDay, isTrue);
      expect(link.start, christmas.millisecondsSinceEpoch);
      expect(link.end, DateTime.utc(2026, 12, 26).millisecondsSinceEpoch);
    });

    test('is read back as its dates, wherever the device is', () {
      final back = eventFromCopy(meetingCopyOf(holiday)!);
      expect(back.allDay, isTrue);
      expect(back.start, christmas);
      expect(back.end, DateTime.utc(2026, 12, 26));
      expect(meetingDay(back), DateTime(2026, 12, 25));
      expect(meetingDay(holiday), DateTime(2026, 12, 25));
      expect(meetingTime(meetingCopyOf(holiday)!, monday24), 'All day');
    });

    test('an occurrence the calendar gave at local midnight is its date', () {
      final repeating = meeting(
        id: 'holiday',
        title: 'Christmas',
        start: christmas,
        length: const Duration(days: 1),
        allDay: true,
        kind: CalendarKind.apple,
        occurrence: DateTime(2026, 12, 25).toUtc(),
      );
      final link = meetingCopyOf(repeating)!;
      expect(link.occurrence, christmas.millisecondsSinceEpoch);
      expect(eventMeetingKey(eventFromCopy(link)), eventMeetingKey(repeating));
    });
  });

  group('the note\'s words', () {
    test('start with the title, then the time and people when asked', () {
      expect(
        meetingNoteBody(meeting(), details: true, region: monday24),
        'Pricing review with Arjun\n'
        '11:00–11:45 · With Arjun Mehta and Nadia Khan\n\n',
      );
      expect(
        meetingNoteBody(meeting(), details: false, region: monday24),
        'Pricing review with Arjun\n\n',
      );
    });

    test('a calendar\'s words make no heading, list or task, and no '
        'second line', () {
      final body = meetingNoteBody(
        meeting(title: '- [ ] # Pay\nme now', people: const []),
        details: false,
        region: monday24,
      );
      expect(body, 'Pay me now\n\n');
      expect(
        meetingNoteBody(
          meeting(title: '☐  ', people: const []),
          details: true,
          region: monday24,
        ),
        'Meeting\n11:00–11:45\n\n',
      );
    });

    test('the line names three people, then how many more', () {
      final people = [
        for (final name in ['Asha Rao', 'Ben Ode', 'Nadia Khan', 'D', 'E'])
          MeetingPerson(name: name, email: ''),
      ];
      expect(meetingPeople(people, named: 3), 'Asha, Ben, Nadia and 2 more');
      expect(
        meetingPeople(people.take(2).toList(), named: 3),
        'Asha Rao and Ben Ode',
      );
      expect(meetingPeople(const []), '');
    });
  });

  group('notes made from a meeting', () {
    late NoteDayStore days;
    late Map<String, Note> notes;

    Note note(
      String id, {
      DateTime? trashed,
      DateTime? hidden,
      DateTime? archived,
      int at = 0,
    }) {
      final made = Note(
        id: id,
        body: id,
        createdAt: today,
        updatedAt: today.add(Duration(minutes: at)),
        trashedAt: trashed,
        hiddenAt: hidden,
        archivedAt: archived,
      );
      return notes[id] = made;
    }

    setUp(() {
      days = NoteDayStore(MemoryStore(), now: () => today);
      notes = {};
    });

    test('the note for an occurrence is found; another occurrence has '
        'none', () {
      final first = meeting(
        id: 'standup',
        occurrence: DateTime.utc(2026, 12, 10, 4),
      );
      final second = meeting(
        id: 'standup',
        start: DateTime.utc(2026, 12, 11, 4),
        occurrence: DateTime.utc(2026, 12, 11, 4),
      );
      note('n1');
      expect(meetingNoteOf(first, days, notes.get), isNull);
      expect(days.setMeeting('n1', meetingCopyOf(first)), isTrue);
      expect(meetingNoteOf(first, days, notes.get), 'n1');
      expect(meetingNoteOf(second, days, notes.get), isNull);
    });

    test("a note made from a meeting's copy in another calendar is the "
        'one shown, and the last edited wins', () {
      final google = meeting();
      final apple = CalendarEvent(
        kind: CalendarKind.apple,
        accountId: deviceAccountId,
        calendarId: 'home',
        eventId: 'A-pricing',
        title: google.title,
        start: google.start,
        end: google.end,
        attendees: google.attendees,
      );
      final shown = google.withCopies([apple]);
      note('from-apple', at: 1);
      days.setMeeting('from-apple', meetingCopyOf(apple));
      expect(meetingNoteOf(shown, days, notes.get), 'from-apple');
      expect(eventMeetingKeys(shown), {
        eventMeetingKey(google),
        eventMeetingKey(apple),
      });
      note('from-google', at: 2);
      days.setMeeting('from-google', meetingCopyOf(google));
      expect(meetingNoteOf(shown, days, notes.get), 'from-google');
      expect(meetingNoteOf(google, days, notes.get), 'from-google');
      expect(meetingNoteOf(apple, days, notes.get), 'from-apple');
      expect(
        meetingEventOf(days.meetingOf('from-apple')!, null).kind,
        CalendarKind.apple,
        reason: 'with no calendar here, the copy the note kept',
      );
      final earlier = meeting(
        id: 'earlier',
        start: DateTime.utc(2026, 12, 1, 9),
      );
      note('earlier');
      days.setMeeting('earlier', meetingCopyOf(earlier));
      expect(
        earlierNoteWithSamePeople(shown, days, notes.get),
        'earlier',
        reason: "neither copy's own note counts as an earlier one",
      );
    });

    test('a deleted, trashed or hidden note no longer counts', () {
      final event = meeting();
      days.setMeeting('gone', meetingCopyOf(event));
      expect(meetingNoteOf(event, days, notes.get), isNull);
      note('trashed', trashed: today);
      days.setMeeting('trashed', meetingCopyOf(event));
      note('hidden', hidden: today);
      days.setMeeting('hidden', meetingCopyOf(event));
      expect(meetingNoteOf(event, days, notes.get), isNull);
      note('kept');
      days.setMeeting('kept', meetingCopyOf(event));
      expect(meetingNoteOf(event, days, notes.get), 'kept');
    });

    test('the link survives every day edit to the note', () {
      final event = meeting();
      note('n1');
      days.setMeeting('n1', meetingCopyOf(event));
      days.setDay('n1', DateTime(2026, 12, 12));
      days.setTime('n1', DateTime(2026, 12, 13), 600, alert: true);
      days.clearTime('n1');
      days.clearDay('n1');
      expect(days.meetingOf('n1'), meetingCopyOf(event));
      expect(meetingNoteOf(event, days, notes.get), 'n1');
    });

    test('earlier notes with the same people: the last meeting before it '
        'with any of them', () {
      const arjun = CalendarPerson(name: 'Arjun', email: 'ARJUN@example.com');
      const ben = CalendarPerson(name: 'Ben', email: 'ben@example.com');
      final now = meeting(
        people: const [
          CalendarPerson(name: 'Arjun Mehta', email: 'arjun@example.com'),
        ],
      );
      final older = meeting(
        id: 'call-1',
        start: DateTime.utc(2026, 12, 1, 9),
        people: const [arjun],
      );
      final last = meeting(
        id: 'call-2',
        start: DateTime.utc(2026, 12, 9, 9),
        people: const [arjun, ben],
      );
      final later = meeting(
        id: 'call-3',
        start: DateTime.utc(2026, 12, 20, 9),
        people: const [arjun],
      );
      final strangers = meeting(
        id: 'other',
        start: DateTime.utc(2026, 12, 9, 10),
        people: const [ben],
      );
      for (final (id, event) in [
        ('older', older),
        ('last', last),
        ('later', later),
        ('strangers', strangers),
        ('own', now),
      ]) {
        note(id);
        days.setMeeting(id, meetingCopyOf(event));
      }
      expect(earlierNoteWithSamePeople(now, days, notes.get), 'last');
      notes['last'] = note('last', trashed: today);
      expect(earlierNoteWithSamePeople(now, days, notes.get), 'older');
      notes['older'] = note('older', archived: today);
      expect(
        earlierNoteWithSamePeople(now, days, notes.get),
        isNull,
        reason: 'an archived note is skipped too',
      );
      expect(
        earlierNoteWithSamePeople(meeting(people: const []), days, notes.get),
        isNull,
      );
    });
  });
}

extension on Map<String, Note> {
  Note? get(String id) => this[id];
}
