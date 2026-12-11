import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/note_days.dart';
import 'package:kapy_notes/data/stamped.dart';

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'note-days-test.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;
}

const noteA = '0195f0d0-1111-4222-8333-00000000000a';
const noteB = '0195f0d0-1111-4222-8333-00000000000b';
const noteC = '0195f0d0-1111-4222-8333-00000000000c';

String noteIdFor(int i) =>
    '0195f0d0-2222-4333-8444-${i.toRadixString(16).padLeft(12, '0')}';

void acknowledgeAll(NoteDayStore days) {
  days.hold();
  for (final record in days.owed) {
    days.acknowledge(record);
  }
  days.release();
}

void main() {
  late _MemoryStore store;
  late DateTime clock;
  late NoteDayStore days;

  DateTime tick() => clock = clock.add(const Duration(milliseconds: 1));

  setUp(() {
    store = _MemoryStore();
    clock = DateTime.utc(2026, 11, 19, 9);
    days = NoteDayStore(store, now: tick);
  });

  test(
    'a day is set, read back, and a note sits on it rather than its last edit',
    () {
      expect(days.dayOf(noteA), isNull);

      expect(days.setDay(noteA, DateTime(2026, 11, 21)), isTrue);
      expect(days.dayOf(noteA), DateTime(2026, 11, 21));
      expect(days.owed.single.key, noteA);
      expect(days.owed.single.payload, {
        'kind': 'noteDay',
        'noteId': noteA,
        'day': {'v': '2026-11-21', 'at': days.owed.single.updatedAt},
      });
    },
  );

  test('setting the same day again writes nothing', () {
    days.setDay(noteA, DateTime(2026, 11, 21));
    acknowledgeAll(days);
    expect(days.setDay(noteA, DateTime(2026, 11, 21)), isTrue);
    expect(days.owed, isEmpty);
  });

  test('a note started on a day is shown on it with nothing written, until '
      'its first words give it the day', () {
    var told = 0;
    days.addListener(() => told++);

    days.startOn(noteA, DateTime(2026, 11, 17));
    days.startOn(noteA, DateTime(2026, 11, 20));
    expect(days.shownDayOf(noteA), DateTime(2026, 11, 17));
    expect(days.dayOf(noteA), isNull);
    expect(days.unwrittenIds, [noteA]);
    expect(days.owed, isEmpty);
    expect(told, 1);

    expect(days.settle(noteA, write: true), isTrue);
    expect(days.shownDayOf(noteA), DateTime(2026, 11, 17));
    expect(days.dayOf(noteA), DateTime(2026, 11, 17));
    expect(days.unwrittenIds, isEmpty);
    expect(days.owed.single.key, noteA);
  });

  test('a day picked for a note started on another day replaces its start, '
      'and its first words keep the pick', () {
    days.startOn(noteA, DateTime(2026, 11, 17));
    expect(days.setDay(noteA, DateTime(2026, 11, 20)), isTrue);
    expect(days.shownDayOf(noteA), DateTime(2026, 11, 20));
    expect(days.unwrittenIds, isEmpty);

    expect(days.settle(noteA, write: true), isTrue);
    expect(days.shownDayOf(noteA), DateTime(2026, 11, 20));
  });

  test('a note started on a day and dropped leaves nothing behind', () {
    days.startOn(noteA, DateTime(2026, 11, 17));
    expect(days.settle(noteA, write: false), isTrue);
    expect(days.shownDayOf(noteA), isNull);
    expect(days.owed, isEmpty);
    expect(days.settle(noteA, write: true), isTrue, reason: 'nothing pending');
    expect(days.owed, isEmpty);
  });

  test('a note started past the cap stays off its day and says so', () {
    for (var i = 0; i < noteDayRecordsMax; i++) {
      days.setDay(noteIdFor(i), DateTime(2026, 11, 20));
    }
    days.startOn(noteA, DateTime(2026, 11, 17));
    expect(days.settle(noteA, write: true), isFalse);
    expect(days.shownDayOf(noteA), isNull);
  });

  test('a day is a calendar date, so a time it carries is dropped', () {
    days.setDay(noteA, DateTime(2026, 11, 21, 15, 40));
    expect(days.dayOf(noteA), DateTime(2026, 11, 21));
  });

  test(
    'clearing goes back to the last-edit day, and clearing an undated note changes nothing',
    () {
      days.setDay(noteA, DateTime(2026, 11, 21));
      acknowledgeAll(days);
      expect(days.clearDay(noteA), isTrue);
      expect(days.dayOf(noteA), isNull);
      expect(days.owed.single.payload, isNull, reason: 'a tombstone');
      expect(days.clearDay(noteA), isFalse);
      expect(days.clearDay(noteB), isFalse);
    },
  );

  test(
    'a clear that reached the server ahead of this clock can be outranked by a day set here',
    () {
      final ahead = clock.millisecondsSinceEpoch + 3600 * 1000;
      days.applyRemote(
        NoteDay(noteId: noteA, day: const Stamped('2026-11-21', 5)),
        5,
      );
      days.applyRemoteDelete(noteA, ahead);
      expect(days.dayOf(noteA), isNull);
      expect(days.noteIds, [noteA], reason: 'the clear is still ahead of us');

      expect(days.setDay(noteA, DateTime(2026, 11, 22)), isTrue);
      final owed = days.owed.single;
      expect(owed.updatedAt, ahead + 1);
      expect(owed.payload!['day'], {'v': '2026-11-22', 'at': ahead + 1});
    },
  );

  test(
    'a clear is let go once this clock passes it, when its note goes, and on signing out',
    () {
      final ahead = clock.millisecondsSinceEpoch + 3600 * 1000;
      days.setDay(noteA, DateTime(2026, 11, 21));
      days.setDay(noteB, DateTime(2026, 11, 22));
      acknowledgeAll(days);

      days.clearDay(noteA);
      acknowledgeAll(days);
      expect(days.noteIds, [noteB], reason: 'this clock has passed the clear');

      days.setDay(noteA, DateTime(2026, 11, 30));
      acknowledgeAll(days);
      days.applyRemoteDelete(noteA, ahead);
      days.applyRemoteDelete(noteB, ahead);
      expect(
        days.noteIds,
        unorderedEquals([noteA, noteB]),
        reason: 'both clears are ahead of us',
      );

      days.forgetNote(noteA);
      expect(days.noteIds, [noteB]);
      expect(days.owed, isEmpty);

      days.forgetAccount();
      expect(days.noteIds, isEmpty);
    },
  );

  test('a task waits only while its note waits for a later day', () {
    days.setDay(noteA, DateTime(2026, 11, 21));
    days.setDay(noteB, DateTime(2026, 11, 19));
    final today = DateTime(2026, 11, 19);
    expect(days.taskWaits(noteA, today), isTrue);
    expect(days.taskWaits(noteB, today), isFalse, reason: 'its day is today');
    expect(days.taskWaits(noteIdFor(2), today), isFalse, reason: 'no day');
    expect(days.taskWaits(noteA, DateTime(2026, 11, 21)), isFalse);
  });

  test('the later day wins, whichever device merges', () {
    days.applyRemote(
      NoteDay(noteId: noteA, day: const Stamped('2026-11-21', 5)),
      5,
    );
    days.applyRemote(
      NoteDay(noteId: noteA, day: const Stamped('2026-11-23', 7)),
      7,
    );
    expect(days.dayOf(noteA), DateTime(2026, 11, 23));
    days.applyRemote(
      NoteDay(noteId: noteA, day: const Stamped('2026-11-21', 5)),
      5,
    );
    expect(days.dayOf(noteA), DateTime(2026, 11, 23), reason: 'a replay');
  });

  test('fields a later build wrote are kept and written back', () {
    final later = NoteDay.fromPayload({
      'kind': 'noteDay',
      'noteId': noteA,
      'day': {'v': '2026-11-21', 'at': 4},
      'colour': {'v': 'teal', 'at': 4},
    })!;
    days.applyRemote(later, 4);
    expect(days.owed, isEmpty);
    days.setDay(noteA, DateTime(2026, 11, 22));
    expect(days.owed.single.payload!['colour'], {'v': 'teal', 'at': 4});
  });

  test(
    'a payload that is not a calendar date, or names another note, is refused',
    () {
      expect(
        NoteDay.fromPayload({
          'kind': 'noteDay',
          'noteId': noteA,
          'day': {'v': '2026-11-21T00:00:00Z', 'at': 4},
        }),
        isNull,
      );
      expect(
        NoteDay.fromPayload({
          'kind': 'noteDay',
          'noteId': noteA,
          'day': {'v': '21 November', 'at': 4},
        }),
        isNull,
      );
      for (final day in ['2026-02-30', '2026-13-01', '2026-02-29']) {
        expect(
          NoteDay.fromPayload({
            'kind': 'noteDay',
            'noteId': noteA,
            'day': {'v': day, 'at': 4},
          }),
          isNull,
          reason: day,
        );
      }
      days.applyRemote(
        NoteDay(noteId: noteB, day: const Stamped('2026-11-21', 4)),
        4,
      );
      expect(days.dayOf(noteA), isNull);
      expect(days.dayOf(noteB), DateTime(2026, 11, 21));
    },
  );

  test(
    'a stamp past the largest safe integer is refused, and none is written past it',
    () {
      const max = 9007199254740991;
      expect(
        NoteDay.fromPayload({
          'kind': 'noteDay',
          'noteId': noteA,
          'day': {'v': '2026-11-21', 'at': max + 1},
        }),
        isNull,
      );
      days.applyRemote(
        NoteDay(noteId: noteA, day: const Stamped('2026-11-20', max - 1)),
        max - 1,
      );
      expect(days.setDay(noteA, DateTime(2026, 11, 21)), isTrue);
      expect(days.setDay(noteA, DateTime(2026, 11, 22)), isTrue);
      expect((days.owed.single.payload!['day'] as Map)['at'], max);
    },
  );

  test(
    'a day for every note is the whole budget, and past it nothing is written',
    () {
      expect(noteDayRecordsMax, 20000);
      days.hold();
      for (var i = 0; i < noteDayRecordsMax; i++) {
        days.applyRemote(
          NoteDay(noteId: noteIdFor(i), day: const Stamped('2026-11-21', 4)),
          4,
        );
      }
      days.release();
      expect(days.room, 0);
      expect(days.setDay(noteA, DateTime(2026, 11, 21)), isFalse);
      expect(days.noteIds.contains(noteA), isFalse);
      expect(
        days.setDay(noteIdFor(noteDayRecordsMax), DateTime(2026, 11, 25)),
        isFalse,
      );
      expect(days.clearDay(noteIdFor(3)), isTrue);
      acknowledgeAll(days);
      expect(days.room, 1);
      expect(
        days.setDay(noteIdFor(noteDayRecordsMax), DateTime(2026, 11, 25)),
        isTrue,
      );
      expect(days.room, 0);
    },
  );

  test('survives a reload, owed records included', () async {
    days.setDay(noteA, DateTime(2026, 11, 21));
    final again = NoteDayStore(store, now: tick);
    expect(await again.load(), isTrue);
    expect(again.dayOf(noteA), DateTime(2026, 11, 21));
    expect(again.owed.single.key, noteA);
    expect(jsonEncode(store.data['noteDays.v1']), contains('2026-11-21'));
  });

  group('time', () {
    test('an undated note given one takes its day, and it reads back', () {
      expect(
        days.setTime(noteA, DateTime(2026, 11, 21), 600, alert: true),
        isTrue,
      );
      expect(days.dayOf(noteA), DateTime(2026, 11, 21));
      expect(days.timeOf(noteA), const NoteTime(600, alert: true));
      final payload = days.owed.single.payload!;
      expect(payload['time'], {
        'at': (payload['day']! as Map)['at'],
        'v': {'minute': 600, 'alert': true},
      });
      expect(days.times.toList(), [
        (noteId: noteA, day: DateTime(2026, 11, 21), minute: 600, alert: true),
      ]);
    });

    test('a time without an alert is kept and shown, and says so', () {
      days.setTime(noteA, DateTime(2026, 11, 21), 840, alert: false);
      expect(days.timeOf(noteA), const NoteTime(840, alert: false));
      expect(days.times.single.alert, isFalse);
      final read = NoteDay.fromPayload(days.owed.single.payload)!;
      expect(read.time.v, const NoteTime(840, alert: false));
      days.setTime(noteA, DateTime(2026, 11, 21), 840, alert: true);
      expect(days.timeOf(noteA)!.alert, isTrue, reason: 'Remind me turned on');
    });

    test('is written stamp first, and left out until there is one', () {
      days.setDay(noteA, DateTime(2026, 11, 21));
      expect(days.owed.single.payload!.containsKey('time'), isFalse);
      days.setTime(noteA, DateTime(2026, 11, 21), 600, alert: true);
      expect(
        jsonEncode(days.owed.single.payload!['time']),
        startsWith('{"at":'),
      );
    });

    test('a time on another day moves the note, and moving keeps it', () {
      days.setTime(noteA, DateTime(2026, 11, 21), 600, alert: true);
      days.setTime(noteA, DateTime(2026, 11, 22), 615, alert: false);
      expect(days.dayOf(noteA), DateTime(2026, 11, 22));
      expect(days.timeOf(noteA), const NoteTime(615, alert: false));

      days.setDay(noteA, DateTime(2026, 11, 25));
      expect(days.timeOf(noteA), const NoteTime(615, alert: false));
    });

    test('removing keeps the day; clearing the day takes it with it', () {
      days.setTime(noteA, DateTime(2026, 11, 21), 600, alert: true);
      expect(days.clearTime(noteA), isTrue);
      expect(days.timeOf(noteA), isNull);
      expect(days.dayOf(noteA), DateTime(2026, 11, 21));
      expect((days.owed.single.payload!['time']! as Map)['v'], isNull);
      expect(days.clearTime(noteA), isFalse);

      days.setTime(noteA, DateTime(2026, 11, 21), 600, alert: true);
      days.clearDay(noteA);
      expect(days.timeOf(noteA), isNull);
      expect(days.times, isEmpty);
      days.setDay(noteA, DateTime(2026, 11, 21));
      expect(days.timeOf(noteA), isNull, reason: 'not back with the day');
    });

    test('the later edit wins on each side, a removal included', () {
      final day = const Stamped('2026-11-21', 5);
      final set = NoteDay(
        noteId: noteA,
        day: day,
        time: const Stamped(NoteTime(600, alert: true), 6),
      );
      final moved = NoteDay(
        noteId: noteA,
        day: day,
        time: const Stamped(NoteTime(660, alert: false), 8),
      );
      final removed = NoteDay(
        noteId: noteA,
        day: day,
        time: const Stamped(null, 9),
      );
      expect(set.merge(moved).time.v, const NoteTime(660, alert: false));
      expect(moved.merge(set).time.v, const NoteTime(660, alert: false));
      expect(set.merge(moved).merge(removed).time.v, isNull);
      expect(removed.merge(moved).merge(set).time.v, isNull);
    });

    test('a pulled time merges into one set here, the later winning', () {
      days.setTime(noteA, DateTime(2026, 11, 21), 600, alert: true);
      acknowledgeAll(days);
      final at = clock.millisecondsSinceEpoch + 1000;
      days.applyRemote(
        NoteDay(
          noteId: noteA,
          day: const Stamped('2026-11-21', 1),
          time: Stamped(const NoteTime(720, alert: false), at),
        ),
        at,
      );
      expect(days.timeOf(noteA), const NoteTime(720, alert: false));
      days.applyRemote(
        NoteDay(
          noteId: noteA,
          day: const Stamped('2026-11-21', 1),
          time: const Stamped(NoteTime(540, alert: true), 2),
        ),
        at + 1,
      );
      expect(days.timeOf(noteA), const NoteTime(720, alert: false));
    });

    test('an older build that only keeps it keeps the later edit', () {
      Object? kept(Stamped<NoteTime?> time) =>
          jsonDecode(jsonEncode(time.toJsonStampFirst((v) => v?.toJson())));
      final older = {
        'time': kept(const Stamped(NoteTime(1439, alert: true), 1764500000000)),
      };
      final newer = {
        'time': kept(const Stamped(NoteTime(0, alert: false), 1764500000001)),
      };
      final removed = {'time': kept(const Stamped(null, 1764500060000))};
      expect(mergeExtra(older, newer), newer);
      expect(mergeExtra(newer, older), newer);
      expect(mergeExtra(removed, older), removed);
      expect(mergeExtra(older, removed), removed);
    });

    test('one this build cannot read stays as it came', () {
      for (final odd in <Object?>[
        {
          'at': 4,
          'v': {'minute': 1440, 'alert': true},
        },
        {
          'at': 4,
          'v': {'minute': -1, 'alert': true},
        },
        {
          'at': 4,
          'v': {'minute': 600},
        },
        {'at': 4, 'v': 600},
        {
          'at': 0,
          'v': {'minute': 600, 'alert': true},
        },
        {'at': 4},
        720,
      ]) {
        final read = NoteDay.fromPayload({
          'kind': 'noteDay',
          'noteId': noteA,
          'day': {'v': '2026-11-21', 'at': 4},
          'time': odd,
        });
        expect(read!.time.v, isNull, reason: '$odd');
        expect(read.toPayload()['time'], odd, reason: '$odd');
      }
    });

    test('remindAt, which never shipped, is just a field this build keeps', () {
      final read = NoteDay.fromPayload({
        'kind': 'noteDay',
        'noteId': noteA,
        'day': {'v': '2026-11-21', 'at': 4},
        'remindAt': {'at': 4, 'v': 600},
      })!;
      expect(read.time.v, isNull);
      expect(read.extra, {
        'remindAt': {'at': 4, 'v': 600},
      });
    });

    test('a full account gives no undated note a time', () {
      days.hold();
      for (var i = 0; i < noteDayRecordsMax; i++) {
        days.applyRemote(
          NoteDay(noteId: noteIdFor(i), day: const Stamped('2026-11-21', 4)),
          4,
        );
      }
      days.release();
      expect(
        days.setTime(noteA, DateTime(2026, 11, 21), 600, alert: true),
        isFalse,
      );
      expect(days.timeOf(noteA), isNull);
      expect(
        days.setTime(noteIdFor(0), DateTime(2026, 11, 21), 600, alert: true),
        isTrue,
      );
    });
  });

  group('meeting', () {
    NoteMeeting standup({
      String title = 'Standup',
      List<MeetingPerson> people = const [
        MeetingPerson(name: 'Asha', email: 'asha@example.com'),
      ],
      String calendar = 'cal-1',
      String event = 'evt-1',
      int start = 1765353600000,
      int end = 1765355400000,
    }) => NoteMeeting(
      source: MeetingSource.google,
      calendar: calendar,
      event: event,
      title: title,
      start: start,
      end: end,
      people: people,
    );

    test('lives on its own record, which no day edit reaches', () {
      days.setDay(noteA, DateTime(2026, 11, 21));
      expect(days.setMeeting(noteA, standup()), isTrue);
      expect(days.meetingOf(noteA), standup());
      final record = days.owedMeetings.single;
      expect(record.payload!['kind'], 'noteMeeting');
      expect(jsonEncode(record.payload!['meeting']), startsWith('{"at":'));
      expect(days.owed.single.payload!.containsKey('meeting'), isFalse);
      acknowledgeAll(days);
      days.acknowledgeMeeting(record);

      days.setDay(noteA, DateTime(2026, 11, 24));
      expect(days.meetingOf(noteA), standup(), reason: 'moved');
      days.clearDay(noteA);
      expect(days.meetingOf(noteA), standup(), reason: 'cleared');
      days.setDay(noteA, DateTime(2026, 11, 21));
      expect(days.meetingOf(noteA), standup(), reason: 'given again');
      days.startOn(noteB, DateTime(2026, 11, 21));
      expect(days.owedMeetings, isEmpty, reason: 'no day edit touched it');
    });

    test('an all-day meeting is whole UTC days, or it is not linked', () {
      const day = Duration.millisecondsPerDay;
      final dec10 = DateTime.utc(2026, 12, 10).millisecondsSinceEpoch;
      NoteMeeting allDay({int? start, int? end, int? occurrence}) =>
          NoteMeeting(
            source: MeetingSource.apple,
            calendar: 'cal-1',
            event: 'evt-1',
            title: 'Offsite',
            start: start ?? dec10,
            end: end ?? dec10 + 2 * day,
            occurrence: occurrence,
            allDay: true,
          );
      expect(days.setMeeting(noteA, allDay()), isTrue);
      expect(days.meetingOf(noteA), allDay());
      expect(days.setMeeting(noteB, allDay(occurrence: dec10)), isTrue);
      const ist = 330 * 60 * 1000;
      for (final bad in [
        allDay(start: dec10 - ist, end: dec10 + day - ist),
        allDay(end: dec10 + day - 1),
        allDay(end: dec10),
        allDay(occurrence: dec10 + 9 * 3600 * 1000),
      ]) {
        expect(days.setMeeting(noteC, bad), isFalse);
        expect(bad.trimmed(), isNull);
        expect(NoteMeeting.fromJson(bad.toJson()), isNull);
      }
      expect(days.meetingOf(noteC), isNull);
      expect(
        NoteMeeting.fromJson(
          standup(start: dec10 + 1, end: dec10 + 2).toJson(),
        ),
        isNotNull,
        reason: 'a timed meeting keeps any instant',
      );
    });

    test('round-trips, and survives a reload', () async {
      days.setMeeting(noteA, standup());
      final read = NoteMeetingLink.fromPayload(
        jsonDecode(jsonEncode(days.owedMeetings.single.payload)),
      )!;
      expect(read.meeting.v, standup());
      expect(read.extra, isEmpty);
      final again = NoteDayStore(store, now: tick);
      expect(await again.load(), isTrue);
      expect(again.meetingOf(noteA), standup());
      expect(again.owedMeetings.single.key, noteA);
    });

    test('unlinking writes null, and beats an older link', () {
      days.setMeeting(noteA, standup());
      final linked = NoteMeetingLink.fromPayload(
        days.owedMeetings.single.payload,
      )!;
      expect(days.setMeeting(noteA, null), isTrue);
      expect(days.meetingOf(noteA), isNull);
      final unlinked = NoteMeetingLink.fromPayload(
        days.owedMeetings.single.payload,
      )!;
      expect(unlinked.meeting.v, isNull);
      expect(unlinked.meeting.at, greaterThan(linked.meeting.at));
      expect(linked.merge(unlinked).meeting.v, isNull);
      expect(unlinked.merge(linked).meeting.v, isNull);

      days.applyRemoteMeeting(linked, linked.meeting.at);
      expect(days.meetingOf(noteA), isNull, reason: 'the older link');
    });

    test('a newer link from elsewhere wins over one here', () {
      days.setMeeting(noteA, standup());
      final at = clock.millisecondsSinceEpoch + 1000;
      days.applyRemoteMeeting(
        NoteMeetingLink(
          noteId: noteA,
          meeting: Stamped(standup(title: 'Retro'), at),
        ),
        at,
      );
      expect(days.meetingOf(noteA)!.title, 'Retro');
    });

    test('forgetting the note deletes it; dropping it never sends it', () {
      days.setMeeting(noteA, standup());
      days.acknowledgeMeeting(days.owedMeetings.single);
      days.forgetNote(noteA);
      expect(days.meetingOf(noteA), isNull);
      final deleted = days.owedMeetings.single;
      expect(deleted.payload, isNull);
      days.acknowledgeMeeting(deleted);
      expect(days.meetingNoteIds, isEmpty);

      days.setMeeting(noteB, standup());
      days.dropNote(noteB);
      expect(days.owedMeetings, isEmpty);
      expect(days.meetingOf(noteB), isNull);
    });

    test('a full account links no more meetings', () {
      days.hold();
      for (var i = 0; i < meetingRecordsMax; i++) {
        days.applyRemoteMeeting(
          NoteMeetingLink(noteId: noteIdFor(i), meeting: Stamped(standup(), 4)),
          4,
        );
      }
      days.release();
      expect(days.setMeeting(noteA, standup()), isFalse);
      expect(days.meetingOf(noteA), isNull);
      expect(days.setMeeting(noteIdFor(0), standup(title: 'Retro')), isTrue);
    });

    test(
      'text past the caps is trimmed, and what can\'t be kept is dropped',
      () {
        final long = standup(
          title: 'Plan\u0007 the ${'q' * 100}',
          people: [
            const MeetingPerson(name: 'Zoë', email: 'zoë@example.com'),
            const MeetingPerson(name: 'Quote', email: '"q"@x.io'),
            for (var i = 0; i < 10; i++)
              MeetingPerson(name: 'Person $i ${'n' * 40}', email: 'p$i@x.io'),
            const MeetingPerson(name: '\u0000', email: ''),
          ],
        );
        expect(days.setMeeting(noteA, long), isTrue);
        final kept = days.meetingOf(noteA)!;
        expect(kept.title, startsWith('Plan the '));
        expect(kept.title.length, meetingTitleMax);
        expect(kept.people, hasLength(meetingPeopleMax));
        expect(kept.people.first.name.length, meetingPersonNameMax);
        expect(
          kept.people.map((p) => p.email),
          isNot(contains('zoë@example.com')),
        );

        expect(
          standup(
            title: 'A \uD83D\uDE00 and a lone \uD800 one',
          ).trimmed()!.title,
          'A \uD83D\uDE00 and a lone  one',
        );
        expect(
          standup(title: '${'a' * 79}\uD83D\uDE00').trimmed()!.title,
          'a' * 79,
          reason: 'a pair is never split',
        );

        for (final bad in [
          standup(calendar: 'kalender-ü'),
          standup(event: 'say "hi"'),
          standup(event: 'x' * (meetingIdMax + 1)),
          standup(event: ''),
          standup(start: 10, end: 5),
        ]) {
          expect(days.setMeeting(noteB, bad), isFalse, reason: bad.event);
        }
        expect(days.meetingOf(noteB), isNull);
      },
    );

    test('reads every source, a phone\'s own calendar too', () {
      for (final source in MeetingSource.values) {
        final json = {...standup().toJson(), 'source': source.name};
        expect(NoteMeeting.fromJson(json)?.source, source);
      }
      expect(MeetingSource.values.map((s) => s.name), [
        'apple',
        'google',
        'microsoft',
        'device',
      ]);
      final phone = NoteMeeting(
        source: MeetingSource.device,
        calendar: '3',
        event: '1042',
        title: 'Standup',
        start: 1765353600000,
        end: 1765355400000,
      );
      expect(days.setMeeting(noteA, phone), isTrue);
      final read = NoteMeetingLink.fromPayload(
        jsonDecode(jsonEncode(days.owedMeetings.single.payload)),
      )!;
      expect(read.meeting.v, phone);
    });

    test('one this build cannot read is refused whole', () {
      final good = standup().toJson();
      for (final odd in <Map<String, Object?>>[
        {...good, 'source': 'yahoo'},
        {...good, 'source': 'android'},
        {...good, 'source': 'Device'},
        {...good, 'calendar': ''},
        {...good, 'event': 'é'},
        {...good, 'title': 't' * (meetingTitleMax + 1)},
        {...good, 'title': 'bell\u0007'},
        {...good, 'end': 1},
        {...good, 'occurrence': -1},
        {...good, 'allDay': 'no'},
        {...good}..remove('occurrence'),
        {
          ...good,
          'people': [
            for (var i = 0; i <= meetingPeopleMax; i++)
              {'name': 'P', 'email': ''},
          ],
        },
        {
          ...good,
          'people': [
            {'name': '', 'email': ''},
          ],
        },
      ]) {
        expect(NoteMeeting.fromJson(odd), isNull, reason: '$odd');
        final link = NoteMeetingLink.fromPayload({
          'kind': 'noteMeeting',
          'noteId': noteA,
          'meeting': {'at': 4, 'v': odd},
        });
        expect(link, isNull, reason: '$odd');
      }
      expect(NoteMeeting.fromJson(good), standup());
      final later = NoteMeetingLink.fromPayload({
        'kind': 'noteMeeting',
        'noteId': noteA,
        'meeting': {'at': 4, 'v': good},
        'pinned': true,
      })!;
      expect(later.toPayload()['pinned'], isTrue);
    });
  });
}
