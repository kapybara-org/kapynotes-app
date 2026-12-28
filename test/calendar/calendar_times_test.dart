import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/calendar/calendar_times.dart';
import 'package:kapy_notes/data/note_days.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/task_board.dart';
import 'package:kapy_notes/data/task_index.dart';
import 'package:kapy_notes/data/task_library.dart';
import 'package:kapy_notes/sync/doc_store.dart';
import 'package:kapy_notes/ui/tasks/tasks_controller.dart';

import '../notify/fakes.dart' show MemoryStore;

void main() {
  final today = DateTime(2026, 12, 10);
  final yesterday = DateTime(2026, 12, 9);
  late DateTime clock;
  late NotesStore notes;
  late TaskLibrary library;
  late TasksController tasks;
  late NoteDayStore days;
  late KeptCalendarTimes times;
  late String noteId;

  DateTime tick() => clock = clock.add(const Duration(milliseconds: 1));

  setUp(() async {
    clock = DateTime(2026, 12, 10, 9);
    final store = MemoryStore();
    notes = NotesStore(store, now: tick);
    library = TaskLibrary(
      notes: notes,
      store: store,
      storage: MemoryDocStorage(),
      now: tick,
    );
    await notes.load();
    await library.load();
    noteId = notes.create(body: 'Call with Arjun\n☐ Send the deck').id;
    tasks = TasksController(
      notes: notes,
      library: library,
      canEdit: (_) => true,
      now: tick,
    );
    await tasks.reconcileNow();
    days = NoteDayStore(MemoryStore(), now: tick);
    times = KeptCalendarTimes(days, tasks: tasks);
    addTearDown(() {
      times.dispose();
      tasks.dispose();
      library.dispose();
    });
  });

  TaskItem deck() => tasks.read().open.single;

  test("a task's time is read from its record and written to it", () {
    expect(times.ofTask(deck().entry), isNull);
    var told = 0;
    times.addListener(() => told++);
    expect(
      times.setTask(deck(), (day: today, minute: 720, alert: true)),
      isTrue,
    );
    expect(told, greaterThan(0));
    expect(
      tasks.index.byId(deck().id)!.time.v,
      TaskTime(today, 720, alert: true),
    );
    expect(times.ofTask(deck().entry), (day: today, minute: 720, alert: true));
    expect(times.setTask(deck(), null), isTrue);
    expect(times.ofTask(deck().entry), isNull);
  });

  test('a task taken off the calendar, from a time or from a day, says so; '
      'one never on it, or on it now, does not', () {
    TaskEntry entry() => tasks.index.byId(deck().id)!;
    expect(times.tookOff(entry()), isFalse, reason: 'never on it');
    times.setTask(deck(), (day: today, minute: 720, alert: false));
    expect(times.tookOff(entry()), isFalse);
    times.setTaskDay(deck(), null);
    expect(times.tookOff(entry()), isTrue);
    times.setTaskDay(deck(), today);
    expect(times.tookOff(entry()), isFalse, reason: 'on a day again');
    times.setTask(deck(), (day: today, minute: 600, alert: false));
    tasks.removeTime(deck());
    expect(entry().onDay, today);
    expect(times.tookOff(entry()), isFalse, reason: 'Remove time keeps it');
    times.setTaskDay(deck(), null);
    expect(times.tookOff(entry()), isTrue);
  });

  test("a note's time is its day record's, on the note's day", () {
    expect(times.ofNote(noteId), isNull);
    var told = 0;
    times.addListener(() => told++);
    expect(
      times.setNote(noteId, yesterday, (
        day: yesterday,
        minute: 960,
        alert: false,
      )),
      isTrue,
    );
    expect(told, greaterThan(0));
    expect(times.ofNote(noteId), (day: yesterday, minute: 960, alert: false));
    expect(days.timeOf(noteId)!.alert, isFalse);
  });

  test("with no time, a note goes on the day and its time is taken away", () {
    times.setNote(noteId, yesterday, (
      day: yesterday,
      minute: 960,
      alert: true,
    ));
    expect(times.setNote(noteId, today, null), isTrue);
    expect(days.dayOf(noteId), today);
    expect(days.timeOf(noteId), isNull);
    expect(times.ofNote(noteId), isNull);
  });

  test('a day only, on a note that has none, gives it the day', () {
    expect(times.setNote(noteId, yesterday, null), isTrue);
    expect(days.dayOf(noteId), yesterday);
    expect(times.ofNote(noteId), isNull);
  });

  test('past the notes\' day cap, a note is given nothing', () {
    days.hold();
    for (var i = 0; i < noteDayRecordsMax; i++) {
      days.setDay('held-$i', today);
    }
    days.release();
    expect(
      times.setNote(noteId, today, (day: today, minute: 600, alert: true)),
      isFalse,
    );
    expect(times.setNote(noteId, today, null), isFalse);
    expect(days.dayOf(noteId), isNull);
  });

  test('a task gone from the index keeps nothing', () async {
    final item = deck();
    notes.updateBody(noteId, 'Call with Arjun');
    await tasks.reconcileNow();
    expect(
      times.setTask(item, (day: today, minute: 600, alert: false)),
      isFalse,
    );
  });

  test('without tasks or days, nothing is read or written', () {
    final bare = KeptCalendarTimes(null);
    addTearDown(bare.dispose);
    expect(bare.ofTask(deck().entry), isNull);
    expect(bare.ofNote(noteId), isNull);
    expect(
      bare.setTask(deck(), (day: today, minute: 600, alert: false)),
      isFalse,
    );
    expect(bare.setNote(noteId, today, null), isFalse);
  });
}
