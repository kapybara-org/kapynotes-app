import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/calendar/calendar_copies.dart';
import 'package:kapy_notes/calendar/calendar_model.dart';

void main() {
  CalendarEvent copy(
    CalendarKind kind,
    String calendar,
    String id, {
    String? shared,
    String title = 'Pricing review',
    DateTime? start,
    Duration length = const Duration(minutes: 30),
    DateTime? occurrence,
    bool allDay = false,
    String? organizer,
    String? version = 'v1',
    CalendarLock? lock,
  }) {
    final at = start ?? DateTime.utc(2026, 12, 10, 10);
    return CalendarEvent(
      kind: kind,
      accountId: switch (kind) {
        CalendarKind.apple || CalendarKind.android => deviceAccountId,
        CalendarKind.google => 'g-1',
        CalendarKind.outlook => 'o-1',
      },
      calendarId: calendar,
      eventId: id,
      title: title,
      start: at,
      end: at.add(length),
      occurrence: occurrence,
      allDay: allDay,
      sharedId: shared,
      organizer: organizer == null ? null : CalendarPerson(email: organizer),
      version: version,
      lock: lock,
    );
  }

  List<String> shown(List<CalendarEvent> events) => [
    for (final event in events) event.key,
  ];

  group('by the id every calendar shares', () {
    test('an event in Google and in Apple Calendar shows once, as the '
        "connected account's, and still answers to the other's key", () {
      final google = copy(
        CalendarKind.google,
        'work',
        'g1',
        shared: 'abc123@google.com',
      );
      final apple = copy(
        CalendarKind.apple,
        'home',
        'A-1',
        shared: 'ABC123@google.com',
      );
      final other = copy(
        CalendarKind.apple,
        'home',
        'A-2',
        shared: 'zzz@google.com',
        title: 'Retro',
      );
      final one = oneOfEach([apple, other, google]);
      expect(shown(one), [google.key, other.key]);
      expect(one.first.copies.single.key, apple.key);
      expect(one.first.answersTo(apple.key), isTrue);
      expect(one.first.answersTo(google.key), isTrue);
      expect(one.first.keys, [google.key, apple.key]);
      expect(one.last.copies, isEmpty);
    });

    test('the same copy stands for the rest whatever order they come in', () {
      final events = [
        copy(CalendarKind.apple, 'home', 'A-1', shared: 'u1'),
        copy(CalendarKind.outlook, 'team', 'O-1', shared: 'u1'),
        copy(CalendarKind.google, 'work', 'g1', shared: 'u1'),
      ];
      final keys = {
        for (final order in [events, events.reversed.toList()])
          oneOfEach(order).single.key,
      };
      expect(keys, {events[2].key});
    });

    test('a calendar that gives no shared id is never folded, however '
        'alike', () {
      final events = [
        copy(CalendarKind.google, 'work', 'g1'),
        copy(CalendarKind.apple, 'home', 'A-1'),
      ];
      expect(oneOfEach(events), same(events));
    });

    test('two meetings at the same hour with the same title but different '
        'ids stay two', () {
      final events = [
        copy(CalendarKind.google, 'work', 'g1', shared: 'one'),
        copy(CalendarKind.apple, 'home', 'A-1', shared: 'two'),
      ];
      expect(oneOfEach(events), hasLength(2));
    });

    test("a repeating meeting's occurrences stay apart, and each folds with "
        'its own copy', () {
      final monday = DateTime.utc(2026, 12, 7, 10);
      final tuesday = DateTime.utc(2026, 12, 8, 10);
      final events = [
        for (final day in [monday, tuesday]) ...[
          copy(
            CalendarKind.google,
            'work',
            'series',
            shared: 'standup@google.com',
            start: day,
            occurrence: day,
          ),
          copy(
            CalendarKind.apple,
            'home',
            'A-series',
            shared: 'standup@google.com',
            start: day,
            occurrence: day,
          ),
        ],
      ];
      final one = oneOfEach(events);
      expect([for (final e in one) e.start], [monday, tuesday]);
      expect(
        [for (final e in one) e.kind],
        [CalendarKind.google, CalendarKind.google],
      );
      expect(
        [for (final e in one) e.copies.single.occurrence],
        [monday, tuesday],
      );
    });

    test('a moved occurrence folds by the start the series gave it, not by '
        'where it is now', () {
      final given = DateTime.utc(2026, 12, 8, 10);
      final moved = DateTime.utc(2026, 12, 9, 15);
      final google = copy(
        CalendarKind.google,
        'work',
        'series',
        shared: 'u',
        start: moved,
        occurrence: given,
      );
      final apple = copy(
        CalendarKind.apple,
        'home',
        'A-series',
        shared: 'u',
        start: moved,
        occurrence: given,
      );
      final wednesday = copy(
        CalendarKind.apple,
        'home',
        'A-series',
        shared: 'u',
        start: moved,
        occurrence: moved,
      );
      final one = oneOfEach([google, apple, wednesday]);
      expect(shown(one), [google.key, wednesday.key]);
    });

    test('a meeting that only one calendar says repeats folds while it is '
        'where the series put it', () {
      final at = DateTime.utc(2026, 12, 8, 10);
      final one = oneOfEach([
        copy(CalendarKind.google, 'work', 'g', shared: 'u', start: at),
        copy(
          CalendarKind.apple,
          'home',
          'A',
          shared: 'u',
          start: at,
          occurrence: at,
        ),
      ]);
      expect(one, hasLength(1));
    });

    test('an all-day event folds by its date, whichever way the calendar '
        'gave the day', () {
      final day = DateTime.utc(2026, 12, 25);
      final google = copy(
        CalendarKind.google,
        'work',
        'xmas',
        shared: 'holiday',
        start: day,
        length: const Duration(days: 1),
        occurrence: day,
        allDay: true,
      );
      final apple = copy(
        CalendarKind.apple,
        'home',
        'A-xmas',
        shared: 'holiday',
        start: day,
        length: const Duration(days: 1),
        occurrence: DateTime(2026, 12, 25),
        allDay: true,
      );
      final timed = copy(
        CalendarKind.apple,
        'home',
        'A-xmas-party',
        shared: 'holiday',
        start: day,
      );
      final one = oneOfEach([google, apple, timed]);
      expect(shown(one), [google.key, timed.key]);
      expect(one.first.copies.single.key, apple.key);
    });
  });

  group("Exchange's ids", () {
    const series =
        '040000008200E00074C5B7101A82E00800000000'
        'D0F1C2B3A4E5D9010000000000000000100000001A2B3C4D5E6F7A8B9C0D1E2F3A4B5C6D';

    test("an occurrence's date bytes are cleared, so it is the series' id "
        'other calendars hold', () {
      final occurrence =
          '${series.substring(0, 32)}07EA0C08${series.substring(40)}';
      expect(sharedEventId(occurrence), series.toLowerCase());
      expect(sharedEventId(series), series.toLowerCase());
    });

    test("a meeting from another calendar answers to that calendar's UID", () {
      final uid = 'abc123@google.com';
      final data = [
        for (final unit in 'vCal-Uid'.codeUnits)
          unit.toRadixString(16).padLeft(2, '0'),
      ].join();
      final bytes = [
        for (final unit in uid.codeUnits)
          unit.toRadixString(16).padLeft(2, '0'),
      ].join();
      final wrapped =
          '040000008200E00074C5B7101A82E00800000000'
          '00000000000000000000000000000000'
          '33000000${data}01000000${bytes}00';
      expect(sharedEventId(wrapped.toUpperCase()), uid);
    });

    test('anything else is only compared without case', () {
      expect(sharedEventId(' Event-1@iCloud.com '), 'event-1@icloud.com');
      expect(
        sharedEventId('040000008200E00074C5B710'),
        '040000008200e00074c5b710',
      );
    });

    test('an Outlook occurrence folds with the same occurrence held by '
        'Google', () {
      final at = DateTime.utc(2026, 12, 8, 10);
      final dated = '${series.substring(0, 32)}07EA0C08${series.substring(40)}';
      final one = oneOfEach([
        copy(
          CalendarKind.outlook,
          'team',
          'O-occ',
          shared: dated,
          start: at,
          occurrence: at,
        ),
        copy(
          CalendarKind.google,
          'work',
          'g',
          shared: series,
          start: at,
          occurrence: at,
        ),
      ]);
      expect(one, hasLength(1));
      expect(one.single.kind, CalendarKind.google);
    });
  });

  group('an Outlook account that is on the device as well', () {
    bool yes(CalendarEvent onDevice, CalendarEvent outlook) => true;

    test('folds with the device copy by title, start, end and all-day when '
        'the two come from the same account', () {
      final outlook = copy(CalendarKind.outlook, 'team', 'O-1', shared: 'x1');
      final apple = copy(CalendarKind.apple, 'exchange', 'A-1', shared: 'e1');
      final one = oneOfEach([apple, outlook], sameOutlook: yes);
      expect(shown(one), [outlook.key]);
      expect(one.single.copies.single.key, apple.key);
      expect(oneOfEach([apple, outlook]), hasLength(2), reason: 'by id only');
    });

    test('never when the device says it is another account', () {
      final events = [
        copy(CalendarKind.outlook, 'team', 'O-1'),
        copy(CalendarKind.apple, 'exchange', 'A-1'),
      ];
      expect(oneOfEach(events, sameOutlook: (_, _) => false), hasLength(2));
    });

    test('never when the title, start, end or all-day differ, or the '
        'organizers do', () {
      final outlook = copy(
        CalendarKind.outlook,
        'team',
        'O-1',
        organizer: 'asha@acme.com',
      );
      for (final apple in [
        copy(CalendarKind.apple, 'exchange', 'A-1', title: 'Pricing'),
        copy(
          CalendarKind.apple,
          'exchange',
          'A-1',
          start: DateTime.utc(2026, 12, 10, 10, 5),
        ),
        copy(
          CalendarKind.apple,
          'exchange',
          'A-1',
          length: const Duration(hours: 1),
        ),
        copy(CalendarKind.apple, 'exchange', 'A-1', organizer: 'ben@acme.com'),
      ]) {
        expect(oneOfEach([outlook, apple], sameOutlook: yes), hasLength(2));
      }
      expect(
        oneOfEach([
          outlook,
          copy(
            CalendarKind.apple,
            'exchange',
            'A-1',
            organizer: 'ASHA@acme.com',
          ),
        ], sameOutlook: yes),
        hasLength(1),
      );
    });

    test('pairs one to one, so two alike meetings still show as two', () {
      final events = [
        copy(CalendarKind.outlook, 'team', 'O-1'),
        copy(CalendarKind.outlook, 'team', 'O-2'),
        copy(CalendarKind.apple, 'exchange', 'A-1'),
        copy(CalendarKind.apple, 'exchange', 'A-2'),
      ];
      final one = oneOfEach(events, sameOutlook: yes);
      expect(shown(one), [events[0].key, events[1].key]);
      expect(
        [for (final e in one) e.copies.single.key],
        [events[2].key, events[3].key],
      );
      expect(
        oneOfEach(events.sublist(0, 3), sameOutlook: yes),
        hasLength(2),
        reason: 'one device copy pairs with one of the two',
      );
    });

    test('an event already folded by id is left as it is', () {
      final google = copy(CalendarKind.google, 'work', 'g1', shared: 'u');
      final apple = copy(CalendarKind.apple, 'exchange', 'A-1', shared: 'u');
      final outlook = copy(CalendarKind.outlook, 'team', 'O-1');
      final one = oneOfEach([google, apple, outlook], sameOutlook: yes);
      expect(shown(one), [google.key, outlook.key]);
      expect(one.last.copies, isEmpty);
    });

    test('two Outlook or two device events never pair with each other', () {
      expect(
        oneOfEach([
          copy(CalendarKind.outlook, 'team', 'O-1'),
          copy(CalendarKind.outlook, 'other', 'O-2'),
        ], sameOutlook: yes),
        hasLength(2),
      );
      expect(
        oneOfEach([
          copy(CalendarKind.apple, 'exchange', 'A-1'),
          copy(CalendarKind.android, '7', '12'),
        ], sameOutlook: yes),
        hasLength(2),
      );
    });
  });

  group('a one-off event moved here', () {
    final ten = DateTime.utc(2026, 12, 10, 10);
    final eleven = DateTime.utc(2026, 12, 10, 11);
    var now = DateTime.utc(2026, 12, 10, 9);
    late CalendarMoves moves;
    setUp(() {
      now = DateTime.utc(2026, 12, 10, 9);
      moves = CalendarMoves(now: () => now);
    });

    test('keeps a copy still at the old time folded into it, names that copy '
        'after the hold, and lets go once it catches up', () {
      final google = copy(CalendarKind.google, 'work', 'g1', shared: 'u1');
      final apple = copy(CalendarKind.apple, 'home', 'A-1', shared: 'u1');
      moves.moved(google, eleven);
      expect(moves.isEmpty, isFalse);

      final movedGoogle = copy(
        CalendarKind.google,
        'work',
        'g1',
        shared: 'u1',
        start: eleven,
      );
      var one = oneOfEach([apple, movedGoogle], moves: moves);
      expect(shown(one), [movedGoogle.key]);
      expect(one.single.copies.single.key, apple.key);
      expect(moves.behind(one.single), isEmpty);

      now = now.add(CalendarMoves.hold);
      expect([for (final c in moves.behind(one.single)) c.key], [apple.key]);

      final caughtUp = copy(
        CalendarKind.apple,
        'home',
        'A-1',
        shared: 'u1',
        start: eleven,
      );
      moves.settle([movedGoogle, caughtUp]);
      expect(moves.isEmpty, isTrue);
      one = oneOfEach([caughtUp, movedGoogle], moves: moves);
      expect(shown(one), [movedGoogle.key]);
      expect(moves.behind(one.single), isEmpty);
    });

    test('the moved copy stands for the rest, even over one that comes '
        'first otherwise', () {
      final google = copy(CalendarKind.google, 'work', 'g1', shared: 'u1');
      final apple = copy(CalendarKind.apple, 'home', 'A-1', shared: 'u1');
      moves.moved(apple, eleven);
      final movedApple = copy(
        CalendarKind.apple,
        'home',
        'A-1',
        shared: 'u1',
        start: eleven,
      );
      final one = oneOfEach([google, movedApple], moves: moves);
      expect(shown(one), [movedApple.key]);
      expect(one.single.copies.single.key, google.key);
      expect(oneOfEach([google, movedApple]), hasLength(2));
    });

    test('moving it again goes on from the first start, and moving it back '
        'lets go', () {
      final google = copy(CalendarKind.google, 'work', 'g1', shared: 'u1');
      final apple = copy(CalendarKind.apple, 'home', 'A-1', shared: 'u1');
      final noon = DateTime.utc(2026, 12, 10, 12);
      moves.moved(google, eleven);
      final atEleven = copy(
        CalendarKind.google,
        'work',
        'g1',
        shared: 'u1',
        start: eleven,
      );
      moves.moved(atEleven, noon);
      final atNoon = copy(
        CalendarKind.google,
        'work',
        'g1',
        shared: 'u1',
        start: noon,
      );
      expect(shown(oneOfEach([apple, atNoon], moves: moves)), [atNoon.key]);

      moves.moved(atNoon, ten);
      expect(moves.isEmpty, isTrue);
    });

    test('a repeating event or one with no shared id needs no noting', () {
      moves.moved(
        copy(CalendarKind.google, 'work', 'g1', shared: 'u1', occurrence: ten),
        eleven,
      );
      moves.moved(copy(CalendarKind.google, 'work', 'g2'), eleven);
      expect(moves.isEmpty, isTrue);
    });
  });

  group('the copy a change goes to', () {
    test("is the organizer's, of those that can be changed", () {
      final google = copy(
        CalendarKind.google,
        'work',
        'g1',
        shared: 'u1',
        organizer: 'priya@acme.com',
      );
      final outlook = CalendarEvent(
        kind: CalendarKind.outlook,
        accountId: 'o-1',
        calendarId: 'team',
        eventId: 'O-1',
        title: 'Pricing review',
        start: google.start,
        end: google.end,
        sharedId: 'u1',
        organizer: const CalendarPerson(email: 'sam@acme.com', self: true),
        attendees: const [CalendarPerson(email: 'priya@acme.com')],
        version: 'ck',
      );
      final shown = google.withCopies([outlook]);
      expect(copyToChange(shown)?.key, outlook.key);
    });

    test('is the one that comes first when none or both organize it', () {
      final google = copy(CalendarKind.google, 'work', 'g1', shared: 'u1');
      final apple = copy(CalendarKind.apple, 'home', 'A-1', shared: 'u1');
      expect(copyToChange(apple.withCopies([google]))?.key, google.key);
    });

    test('skips a copy that only reads, and is null when every copy does', () {
      final locked = copy(
        CalendarKind.google,
        'work',
        'g1',
        shared: 'u1',
        lock: CalendarLock.organizer,
      );
      final unread = copy(
        CalendarKind.outlook,
        'team',
        'O-1',
        shared: 'u1',
        version: null,
      );
      final apple = copy(CalendarKind.apple, 'home', 'A-1', shared: 'u1');
      expect(copyToChange(locked.withCopies([unread, apple]))?.key, apple.key);
      expect(copyToChange(locked.withCopies([unread])), isNull);
    });
  });
}
