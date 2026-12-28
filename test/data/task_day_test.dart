import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/crdt/note_doc.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/stamped.dart';
import 'package:kapy_notes/data/task_index.dart';
import 'package:kapy_notes/data/task_repeat.dart';

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'task-day-test.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;
}

const noteId = '0195f0d0-1111-4222-8333-444455556666';

// Real stamps: thirteen digits, as every one since 2001 is.
const t0 = 1764400000000;
const t1 = 1764500000000;
const t2 = 1764500060000;
const t3 = 1764500120000;

final sunday = DateTime(2026, 12, 27);
final monday = DateTime(2026, 12, 28);
final ten = TaskTime(DateTime(2026, 12, 27), 10 * 60, alert: true);

TaskEntry base() => const TaskEntry(
  id: 'id',
  noteId: noteId,
  anchor: 'aaaaaaaaaaaa:3',
  words: Stamped('0000000000000000', 100),
  addedAt: 100,
);

/// [entry] on [day] with no hour, set at [at], as setDay writes it.
TaskEntry onDay(TaskEntry entry, DateTime day, int at) =>
    entry.copyWith(time: Stamped(null, at), day: Stamped(day, at));

/// [entry]'s payload as the server carries it: JSON text.
Map<String, Object?> wire(TaskEntry entry) =>
    (jsonDecode(jsonEncode(entry.toPayload())) as Map).cast();

/// A record as a build from before `day` holds it: every field it knows,
/// and `day` among the fields it keeps without reading.
TaskEntry heldByOlder(Map<String, Object?> payload) {
  final read = TaskEntry.fromPayload('id', payload)!;
  return TaskEntry(
    id: read.id,
    noteId: read.noteId,
    anchor: read.anchor,
    words: read.words,
    addedAt: read.addedAt,
    enteredAt: read.enteredAt,
    touchedAt: read.touchedAt,
    dot: read.dot,
    doNow: read.doNow,
    doneAt: read.doneAt,
    dismissed: read.dismissed,
    time: read.time,
    repeat: read.repeat,
    ticks: read.ticks,
    extra: {
      ...read.extra,
      if (payload.containsKey('day')) 'day': payload['day'],
    },
  );
}

/// What a build from before `day` shows: a task with a time, or none.
TaskTime? olderShows(TaskEntry older) => older.time.v;

void main() {
  group('the day field', () {
    test('is left out until a task first has one', () {
      expect(base().toPayload().containsKey('day'), isFalse);
      expect(TaskEntry.fromPayload('id', base().toPayload())!.day.at, 0);
      expect(
        base().copyWith(time: Stamped(ten, t1)).toPayload().keys,
        isNot(contains('day')),
      );
    });

    test('round-trips with its stamp first, a day key or null', () {
      final placed = onDay(base(), sunday, t1);
      final payload = wire(placed);
      expect(jsonEncode(payload['day']), '{"at":$t1,"v":"2026-12-27"}');
      final read = TaskEntry.fromPayload('id', payload)!;
      expect(read.day, Stamped<DateTime?>(sunday, t1));
      expect(read.extra, isEmpty);
      expect(read, placed);
      expect(read.onDay, sunday);
      expect(read.placedDay, sunday);
      expect(read.due, (day: sunday, time: null));

      final cleared = placed.copyWith(day: const Stamped(null, t2));
      final back = TaskEntry.fromPayload('id', wire(cleared))!;
      expect(jsonEncode(wire(cleared)['day']), '{"at":$t2,"v":null}');
      expect(back.day, const Stamped<DateTime?>(null, t2));
      expect(back.placedDay, isNull);
    });

    test('one this build cannot read stays in extra and is written back as '
        'it came', () {
      for (final odd in <Object?>[
        {'at': t1, 'v': '2026-02-30'},
        {'at': t1, 'v': '27-12-2026'},
        {'at': t1, 'v': 20261227},
        {
          'at': t1,
          'v': {'day': '2026-12-27'},
        },
        {'at': '1', 'v': null},
        {'at': 0, 'v': '2026-12-27'},
        {'at': t1},
        'soon',
      ]) {
        final read = TaskEntry.fromPayload('id', {
          ...base().toPayload(),
          'time': {'at': t1, 'v': null},
          'day': odd,
        });
        expect(read, isNotNull, reason: '$odd');
        expect(read!.day.v, isNull, reason: '$odd');
        expect(read.placedDay, isNull, reason: '$odd');
        expect(read.extra['day'], odd, reason: '$odd');
        expect(read.toPayload()['day'], odd, reason: '$odd');
      }
    });

    test('a time makes it timed, whatever the day says', () {
      final both = base().copyWith(
        time: Stamped(ten, t1),
        day: Stamped(monday, t2),
      );
      expect(both.onDay, isNull);
      expect(both.placedDay, sunday);
      expect(both.due, (day: sunday, time: ten));
    });

    test('a day older than the time taken away counts for nothing', () {
      final stale = base().copyWith(
        time: const Stamped(null, t2),
        day: Stamped(sunday, t1),
      );
      expect(stale.onDay, isNull);
      expect(stale.placedDay, isNull);
      expect(stale.due, isNull);
      expect(onDay(base(), sunday, t2).onDay, sunday);
    });
  });

  group('two devices', () {
    test('a day and a time set apart merge the same whichever side merges, '
        'and the later wins', () {
      final day = onDay(base(), monday, t2);
      final timed = base().copyWith(time: Stamped(ten, t1));
      expect(day.merge(timed), timed.merge(day));
      expect(day.merge(timed).onDay, monday);
      expect(day.merge(timed).time.v, isNull);

      final laterTime = base().copyWith(time: Stamped(ten, t3));
      expect(day.merge(laterTime), laterTime.merge(day));
      expect(day.merge(laterTime).time.v, ten);
      expect(day.merge(laterTime).onDay, isNull);
    });

    test('two days set at once settle on one, the same on both', () {
      final a = onDay(base(), sunday, t1);
      final b = onDay(base(), monday, t1);
      expect(a.merge(b), b.merge(a));
      expect(a.merge(b).onDay, monday);
    });

    test('taken off the calendar on one while put on a day on the other: '
        'the later wins either way round', () {
      final placed = onDay(base(), sunday, t1);
      final removed = base().copyWith(time: const Stamped(null, t2));
      expect(placed.merge(removed), removed.merge(placed));
      expect(placed.merge(removed).placedDay, isNull);

      final placedLater = onDay(base(), sunday, t3);
      expect(placedLater.merge(removed), removed.merge(placedLater));
      expect(placedLater.merge(removed).onDay, sunday);
    });
  });

  group('an older build', () {
    late _MemoryStore store;
    late DateTime clock;
    late TaskIndex index;

    setUp(() {
      store = _MemoryStore();
      clock = DateTime(2026, 12, 27, 9);
      index = TaskIndex(store, now: () => clock);
    });

    /// This device puts the task on [day] with no hour and the server takes
    /// it. Returns what the server holds.
    Map<String, Object?> placedHere(DateTime day, {TaskEntry? from}) {
      index.update(onDay(from ?? base(), day, t1));
      final sent = index.owed.single;
      index.acknowledge(sent.id, sent.updatedAt);
      expect(index.owed, isEmpty);
      return wire(index.byId('id')!);
    }

    test('keeps a day it can\'t read, writes it back unchanged, and nothing '
        'goes back and forth', () {
      final server = placedHere(sunday);
      final older = heldByOlder(server);
      expect(olderShows(older), isNull);
      expect(older.extra['day'], server['day']);

      // The older build changes something else and sends the record back.
      final sentBack = older.copyWith(dot: const Stamped(true, t2));
      final payload = wire(sentBack);
      expect(payload['day'], server['day']);

      final read = TaskEntry.fromPayload('id', payload)!;
      expect(read.onDay, sunday);
      expect(read.dot.v, isTrue);
      final updatedAt = DateTime(2026, 12, 27, 10).millisecondsSinceEpoch;
      index.applyRemote(read, updatedAt);
      expect(index.owed, isEmpty);
      index.applyRemote(read, updatedAt);
      expect(index.owed, isEmpty);
      expect(index.byId('id')!.onDay, sunday);

      // And the older build reading this device's record again changes
      // nothing either.
      final again = heldByOlder(wire(index.byId('id')!));
      expect(again.merge(sentBack), sentBack.merge(again));
      expect(
        jsonEncode(again.merge(sentBack).toPayload()),
        jsonEncode(payload),
      );
    });

    test('still holding the time it had, it takes the later removal and '
        'writes the day back, so this device still sees the day', () {
      final timedThere = base().copyWith(time: Stamped(ten, t0));
      final server = placedHere(sunday, from: timedThere);
      final older = heldByOlder(wire(timedThere)).merge(heldByOlder(server));
      expect(olderShows(older), isNull);
      final read = TaskEntry.fromPayload('id', wire(older))!;
      expect(read.onDay, sunday);
      index.applyRemote(
        read,
        DateTime(2026, 12, 27, 10).millisecondsSinceEpoch,
      );
      expect(index.owed, isEmpty);
    });

    test('that gives it a time makes it timed here', () {
      final server = placedHere(sunday);
      final older = heldByOlder(server);
      final monTen = TaskTime(monday, 10 * 60, alert: true);
      final timed = older.copyWith(time: Stamped(monTen, t2));
      final read = TaskEntry.fromPayload('id', wire(timed))!;
      expect(read.time.v, monTen);
      expect(read.onDay, isNull);
      expect(read.placedDay, monday);
      index.applyRemote(
        read,
        DateTime(2026, 12, 27, 10).millisecondsSinceEpoch,
      );
      expect(index.byId('id')!.due, (day: monday, time: monTen));
    });

    test('that takes a time away after this device put it on a day leaves '
        'it with no date, as that build showed', () {
      // Timed on both; this device puts it on Sunday with no hour while the
      // older build, not yet seeing that, takes its time away later.
      final timed = base().copyWith(time: Stamped(ten, t0));
      final server = placedHere(sunday, from: timed);
      final older = heldByOlder(wire(timed));
      final removed = older.copyWith(time: const Stamped(null, t2));
      final merged = removed.merge(heldByOlder(server));
      expect(merged, heldByOlder(server).merge(removed));
      expect(olderShows(merged), isNull);

      final read = TaskEntry.fromPayload('id', wire(merged))!;
      expect(read.placedDay, isNull);
      expect(index.byId('id')!.merge(read).placedDay, isNull);
      expect(read.merge(index.byId('id')!).placedDay, isNull);
    });
  });

  group('a repeat on a day with no hour', () {
    final daily = TaskRepeat.daily(DateTime(2026, 11, 17));
    final tuesday = DateTime(2026, 11, 17);

    TaskEntry repeating() =>
        onDay(base(), tuesday, t1).copyWith(repeat: Stamped(daily, t1));

    test('repeats, and a day older than the time taken away doesn\'t', () {
      expect(repeating().repeating, daily);
      expect(
        repeating().copyWith(time: const Stamped(null, t2)).repeating,
        isNull,
      );
    });

    test('a tick records its day and moves the day on, keeping no hour', () {
      final ticked = repeating().tickRepeat(
        at: t2,
        today: DateTime(2026, 11, 16, 9),
        stamp: t2,
      );
      expect(ticked.last, isFalse);
      expect(ticked.day, tuesday);
      expect(ticked.entry.ticks, {'2026-11-17': t2});
      expect(ticked.entry.time.v, isNull);
      expect(ticked.entry.onDay, DateTime(2026, 11, 18));
      expect(ticked.entry.day.at, t2);
    });

    test('an overdue tick counts for today', () {
      final ticked = repeating().tickRepeat(
        at: t2,
        today: DateTime(2026, 11, 20, 9),
        stamp: t2,
      );
      expect(ticked.day, DateTime(2026, 11, 20));
      expect(ticked.entry.onDay, DateTime(2026, 11, 21));
    });

    test('skip goes to the next day, or an overdue one to today', () {
      expect(
        repeating().skipTo(DateTime(2026, 11, 16)),
        DateTime(2026, 11, 18),
      );
      expect(
        repeating().skipTo(DateTime(2026, 11, 20)),
        DateTime(2026, 11, 20),
      );
    });

    test('ticks from two devices meet and the day moves past both, '
        'whichever side merges', () {
      final phone = repeating().copyWith(
        ticks: {'2026-11-17': t1 + 5},
        day: Stamped(DateTime(2026, 11, 18), t1 + 5),
      );
      final mac = repeating().copyWith(
        ticks: {'2026-11-17': t1 + 7, '2026-11-18': t1 + 8},
        day: Stamped(DateTime(2026, 11, 19), t1 + 3),
      );
      final merged = phone.merge(mac);
      expect(merged, mac.merge(phone));
      expect(merged.onDay, DateTime(2026, 11, 19));
      expect(merged.time.v, isNull);
    });

    group('ticked in its note', () {
      late _MemoryStore store;
      late DateTime clock;
      late TaskIndex index;
      late NoteDoc doc;

      setUp(() {
        store = _MemoryStore();
        clock = DateTime.utc(2026, 11, 17, 9);
        index = TaskIndex(store, now: () => clock);
        doc = NoteDoc(replica: 'aaaaaaaaaaaa');
      });

      void write(String body) => doc.reconcile(
        body: body,
        formats: const [],
        attachments: const [],
        createdAt: DateTime.utc(2026, 11, 1),
      );

      void reconcile() =>
          index.reconcileNote(noteId, doc, idFor: (anchor) => 'id:$anchor');

      TaskEntry onLine(String words, {TaskRepeat? rule}) {
        write('☐ $words');
        reconcile();
        final entry = index.entries.single;
        index.update(
          onDay(
            entry,
            tuesday,
            t1,
          ).copyWith(repeat: Stamped(rule ?? daily, t1)),
        );
        return index.entries.single;
      }

      void tickInNote(String words) {
        clock = clock.add(const Duration(minutes: 1));
        write('☑ $words');
        reconcile();
      }

      test('here, it moves the day on and empties the box', () {
        final entry = onLine('Water the plants');
        tickInNote('Water the plants');
        final ticked = index.byId(entry.id)!;
        expect(ticked.onDay, DateTime(2026, 11, 18));
        expect(ticked.time.v, isNull);
        expect(ticked.ticks.keys, ['2026-11-17']);
        expect(index.takeRepeatResets((_) => true), {entry.id});
      });

      test('by an older build, which sees no repeat and ticks it as done: '
          'the tick is taken here, the day moves on, and the box empties '
          'once the server has this device\'s record', () {
        final entry = onLine('Water the plants');
        final older = heldByOlder(wire(entry));
        expect(olderShows(older), isNull);
        final olderAt = clock.millisecondsSinceEpoch + 30000;
        final done = older.copyWith(doneAt: Stamped(olderAt, olderAt));
        index.applyRemote(
          TaskEntry.fromPayload(entry.id, wire(done))!,
          olderAt,
        );
        tickInNote('Water the plants');
        final healed = index.byId(entry.id)!;
        expect(healed.ticks, {'2026-11-17': olderAt});
        expect(healed.onDay, DateTime(2026, 11, 18));
        expect(healed.time.v, isNull);
        expect(index.takeRepeatResets((_) => true), isEmpty);

        final sent = index.owed.single;
        index.acknowledge(sent.id, sent.updatedAt);
        expect(index.takeRepeatResets((_) => true), {entry.id});

        // The older build reads the healed record: still no time, and the
        // day kept for this one.
        final back = heldByOlder(wire(healed));
        expect(olderShows(back), isNull);
        expect(
          TaskEntry.fromPayload(entry.id, wire(back))!.onDay,
          DateTime(2026, 11, 18),
        );
      });

      test('the last day ticked is done, and unticking it opens it again on '
          'that day', () {
        final entry = onLine(
          'Water the plants',
          rule: TaskRepeat(
            every: RepeatEvery.day,
            start: DateTime(2026, 11, 15),
            endsOn: tuesday,
          ),
        );
        tickInNote('Water the plants');
        final done = index.byId(entry.id)!;
        expect(done.doneAt.v, isNotNull);
        expect(done.onDay, tuesday);

        clock = clock.add(const Duration(minutes: 1));
        write('☐ Water the plants');
        reconcile();
        final open = index.byId(entry.id)!;
        expect(open.doneAt.v, isNull);
        expect(open.ticks.values.single, isNegative);
        expect(open.onDay, tuesday);
      });
    });
  });
}
