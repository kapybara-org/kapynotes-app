// Sanjay tries the calendar as a 1.36.0 beta on the same account, and on the
// same Mac or iPhone, as this release line. So this build has to read what the
// beta writes and keep what it adds: a task's time and repeat, a note's time
// on its day, a note's meeting and the calendar settings.
//
// test/fixtures/calendar_beta_store.json is a store next/calendar wrote
// (5489398de): a note with two tasks, one given 10:00 on 18 Dec with an alert
// and a weekday repeat, and a meeting note on 17 Dec at 9:30 with an alert,
// linked to its Standup, with the meeting-start reminder on.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/note_days.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/stamped.dart';
import 'package:kapy_notes/data/task_index.dart';

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'calendar-beta-store-test.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;
}

const timedTask = 'local-daeecc88faa60c15db958686a4bdf215';
const listNote = '70de245d-ffe2-4a00-b501-6efd3513cfe2';
const meetingNote = '78f71e83-4c14-43da-80fe-15228055229b';

Map<String, Object?> beta() =>
    jsonDecode(
          File('test/fixtures/calendar_beta_store.json').readAsStringSync(),
        )
        as Map<String, Object?>;

void main() {
  late Map<String, Object?> written;
  late _MemoryStore store;
  late DateTime clock;

  DateTime tick() => clock = clock.add(const Duration(milliseconds: 1));

  Map<String, Object?> betaTask() {
    final entries = (written['tasks.v1']! as Map)['entries'] as List;
    return (entries.firstWhere((e) => (e as Map)['id'] == timedTask)
            as Map)['payload']
        as Map<String, Object?>;
  }

  Map<String, Object?> betaDay() =>
      ((written['noteDays.v1']! as Map)['days'] as List).single['payload']
          as Map<String, Object?>;

  setUp(() {
    written = beta();
    store = _MemoryStore()..data.addAll(beta());
    clock = DateTime.utc(2026, 12, 20, 9);
  });

  test('the beta store opens: its notes, its tasks and its days', () async {
    final notes = NotesStore(store);
    await notes.load();
    expect({for (final note in notes.notes) note.id}, {listNote, meetingNote});

    final tasks = TaskIndex(store, now: tick)..load();
    expect(tasks.entries, hasLength(2));
    final task = tasks.byId(timedTask)!;
    expect(task.noteId, listNote);
    expect(task.toPayload()['time'], betaTask()['time']);
    expect(task.toPayload()['repeat'], betaTask()['repeat']);

    final days = NoteDayStore(store, now: tick);
    expect(await days.load(), isTrue);
    expect(days.dayOf(meetingNote), DateTime(2026, 12, 17));
  });

  test("a task edited here keeps the beta's time and repeat", () {
    final tasks = TaskIndex(store, now: tick)..load();
    final task = tasks.byId(timedTask)!;
    tasks.update(
      task.copyWith(dot: Stamped(true, tick().millisecondsSinceEpoch)),
    );

    final sent = tasks.owed.firstWhere((o) => o.id == timedTask).entry!;
    final payload = sent.toPayload();
    expect(payload['dot'], isA<Map>().having((d) => d['v'], 'v', true));
    expect(payload['time'], betaTask()['time']);
    expect(payload['repeat'], betaTask()['repeat']);

    final again = TaskIndex(store, now: tick)..load();
    expect(again.byId(timedTask)!.toPayload()['time'], betaTask()['time']);
  });

  test("a later time the beta sends wins over the one kept here, and an "
      'older one does not', () {
    final tasks = TaskIndex(store, now: tick)..load();
    final kept = betaTask()['time']! as Map;
    final later = {
      'at': (kept['at']! as int) + 1000,
      'v': {'day': '2026-12-19', 'minute': 660, 'alert': false},
    };
    final older = {
      'at': (kept['at']! as int) - 1000,
      'v': {'day': '2026-12-01', 'minute': 60, 'alert': true},
    };
    TaskEntry sentBy(Map<String, Object?> time) =>
        TaskEntry.fromPayload(timedTask, {...betaTask(), 'time': time})!;

    tasks.applyRemote(sentBy(later), 1797413774000);
    expect(tasks.byId(timedTask)!.toPayload()['time'], later);
    tasks.applyRemote(sentBy(older), 1797413775000);
    expect(tasks.byId(timedTask)!.toPayload()['time'], later);
  });

  test(
    "a note moved to another day here keeps the beta's time on it",
    () async {
      final days = NoteDayStore(store, now: tick);
      await days.load();
      expect(days.setDay(meetingNote, DateTime(2026, 12, 18)), isTrue);
      final payload = days.owed.single.payload!;
      expect(
        payload['day'],
        isA<Map>().having((d) => d['v'], 'v', '2026-12-18'),
      );
      expect(payload['time'], betaDay()['time']);
    },
  );

  test("what this build doesn't know is left as the beta wrote it", () async {
    final notes = NotesStore(store);
    await notes.load();
    final tasks = TaskIndex(store, now: tick)..load();
    final days = NoteDayStore(store, now: tick);
    await days.load();
    notes.create(body: 'Written on 1.35');
    tasks.update(
      tasks
          .byId(timedTask)!
          .copyWith(dot: Stamped(true, tick().millisecondsSinceEpoch)),
    );
    days.setDay(meetingNote, DateTime(2026, 12, 18));

    for (final key in ['noteMeetings.v1', 'calendars.v1']) {
      expect(
        jsonEncode(store.data[key]),
        jsonEncode(written[key]),
        reason: key,
      );
    }
  });
}
