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
      'remindAt': {'v': 540, 'at': 4},
    })!;
    days.applyRemote(later, 4);
    expect(days.owed, isEmpty);
    days.setDay(noteA, DateTime(2026, 11, 22));
    expect(days.owed.single.payload!['remindAt'], {'v': 540, 'at': 4});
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

  group('reminder', () {
    test('an undated note given one takes its day, and it reads back', () {
      expect(days.setReminder(noteA, DateTime(2026, 11, 21), 600), isTrue);
      expect(days.dayOf(noteA), DateTime(2026, 11, 21));
      expect(days.reminderOf(noteA), 600);
      final payload = days.owed.single.payload!;
      expect(payload['remindAt'], {
        'at': (payload['day']! as Map)['at'],
        'v': 600,
      });
      expect(days.reminders.toList(), [
        (noteId: noteA, day: DateTime(2026, 11, 21), minute: 600),
      ]);
    });

    test('is written stamp first, and left out until there is one', () {
      days.setDay(noteA, DateTime(2026, 11, 21));
      expect(days.owed.single.payload!.containsKey('remindAt'), isFalse);
      days.setReminder(noteA, DateTime(2026, 11, 21), 600);
      expect(
        jsonEncode(days.owed.single.payload!['remindAt']),
        startsWith('{"at":'),
      );
    });

    test('picking another day moves the note, and moving keeps it', () {
      days.setReminder(noteA, DateTime(2026, 11, 21), 600);
      days.setReminder(noteA, DateTime(2026, 11, 22), 615);
      expect(days.dayOf(noteA), DateTime(2026, 11, 22));
      expect(days.reminderOf(noteA), 615);

      days.setDay(noteA, DateTime(2026, 11, 25));
      expect(days.reminderOf(noteA), 615);
    });

    test('removing keeps the day; clearing the day takes it with it', () {
      days.setReminder(noteA, DateTime(2026, 11, 21), 600);
      expect(days.clearReminder(noteA), isTrue);
      expect(days.reminderOf(noteA), isNull);
      expect(days.dayOf(noteA), DateTime(2026, 11, 21));
      expect((days.owed.single.payload!['remindAt']! as Map)['v'], isNull);
      expect(days.clearReminder(noteA), isFalse);

      days.setReminder(noteA, DateTime(2026, 11, 21), 600);
      days.clearDay(noteA);
      expect(days.reminderOf(noteA), isNull);
      expect(days.reminders, isEmpty);
      days.setDay(noteA, DateTime(2026, 11, 21));
      expect(days.reminderOf(noteA), isNull, reason: 'not back with the day');
    });

    test('the later edit wins on each side, a removal included', () {
      final day = const Stamped('2026-11-21', 5);
      final set = NoteDay(
        noteId: noteA,
        day: day,
        remindAt: const Stamped(600, 6),
      );
      final moved = NoteDay(
        noteId: noteA,
        day: day,
        remindAt: const Stamped(660, 8),
      );
      final removed = NoteDay(
        noteId: noteA,
        day: day,
        remindAt: const Stamped(null, 9),
      );
      expect(set.merge(moved).remindAt.v, 660);
      expect(moved.merge(set).remindAt.v, 660);
      expect(set.merge(moved).merge(removed).remindAt.v, isNull);
      expect(removed.merge(moved).merge(set).remindAt.v, isNull);
    });

    test('an older build that only keeps it keeps the later edit', () {
      Object? kept(Stamped<int?> remindAt) =>
          jsonDecode(jsonEncode(remindAt.toJsonStampFirst((v) => v)));
      final older = {'remindAt': kept(const Stamped(1439, 1764500000000))};
      final newer = {'remindAt': kept(const Stamped(0, 1764500000001))};
      final removed = {'remindAt': kept(const Stamped(null, 1764500060000))};
      expect(mergeExtra(older, newer), newer);
      expect(mergeExtra(newer, older), newer);
      expect(mergeExtra(removed, older), removed);
    });

    test('one this build cannot read stays as it came', () {
      for (final odd in <Object?>[
        {'at': 4, 'v': 1440},
        {'at': 4, 'v': -1},
        {'at': 4, 'v': '10:00'},
        {'at': 0, 'v': 600},
        {'at': 4},
        720,
      ]) {
        final read = NoteDay.fromPayload({
          'kind': 'noteDay',
          'noteId': noteA,
          'day': {'v': '2026-11-21', 'at': 4},
          'remindAt': odd,
        });
        expect(read!.remindAt.v, isNull, reason: '$odd');
        expect(read.toPayload()['remindAt'], odd, reason: '$odd');
      }
    });

    test('a full account gives no undated note a reminder', () {
      days.hold();
      for (var i = 0; i < noteDayRecordsMax; i++) {
        days.applyRemote(
          NoteDay(noteId: noteIdFor(i), day: const Stamped('2026-11-21', 4)),
          4,
        );
      }
      days.release();
      expect(days.setReminder(noteA, DateTime(2026, 11, 21), 600), isFalse);
      expect(days.reminderOf(noteA), isNull);
      expect(
        days.setReminder(noteIdFor(0), DateTime(2026, 11, 21), 600),
        isTrue,
      );
    });
  });
}
