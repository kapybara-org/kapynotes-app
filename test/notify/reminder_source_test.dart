import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/crdt/note_doc.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/data/note_days.dart';
import 'package:kapy_notes/data/stamped.dart';
import 'package:kapy_notes/data/task_index.dart';
import 'package:kapy_notes/data/task_repeat.dart';
import 'package:kapy_notes/notify/reminder.dart';
import 'package:kapy_notes/notify/reminder_source.dart';

import 'fakes.dart';

void main() {
  final day = DateTime(2026, 12, 1);
  late TaskIndex index;
  late NoteDayStore days;
  late Map<String, NoteDoc> docs;
  late Map<String, Note> notes;

  setUp(() {
    final store = MemoryStore();
    index = TaskIndex(store, now: () => DateTime(2026, 11, 30, 9));
    days = NoteDayStore(store, now: () => DateTime(2026, 11, 30, 9));
    docs = {};
    notes = {};
  });

  Note note(
    String id,
    String body, {
    DateTime? archivedAt,
    DateTime? hiddenAt,
    DateTime? trashedAt,
  }) {
    final made = Note(
      id: id,
      body: body,
      createdAt: DateTime(2026, 11, 1),
      updatedAt: DateTime(2026, 11, 1),
      archivedAt: archivedAt,
      hiddenAt: hiddenAt,
      trashedAt: trashedAt,
    );
    final doc = docs[id] ??= NoteDoc(replica: 'aaaaaaaaaaaa');
    doc.reconcile(
      body: body,
      formats: const [],
      attachments: const [],
      createdAt: made.createdAt,
    );
    index.reconcileNote(id, doc, idFor: (anchor) => '$id:$anchor');
    return notes[id] = made;
  }

  /// Gives every task of [noteId] a time on [day] at [minute].
  void timeTasks(String noteId, int minute, {bool alert = true}) {
    for (final entry
        in index.entries.where((e) => e.noteId == noteId).toList()) {
      index.update(
        entry.copyWith(time: Stamped(TaskTime(day, minute, alert: alert), 1)),
      );
    }
  }

  List<Reminder> read({DateTime? today}) => readReminders(
    noteTimes: days.times,
    tasks: index.entries,
    noteOf: (id) => notes[id],
    docOf: (id) => docs[id],
    today: today ?? DateTime(2026, 11, 30),
  );

  /// Gives [noteId]'s one task [rule], on [on] at 16:00.
  void repeatTask(String noteId, TaskRepeat rule, {DateTime? on}) {
    final entry = index.entries.singleWhere((e) => e.noteId == noteId);
    index.update(
      entry.copyWith(
        time: Stamped(TaskTime(on ?? rule.start, 16 * 60, alert: true), 1),
        repeat: Stamped(rule, 1),
      ),
    );
  }

  group('a repeating task', () {
    test('reminds of its next 8 dates, each with an id of its own', () {
      note('a', 'Home\n☐ Water the plants');
      repeatTask('a', TaskRepeat.daily(day));
      final reminders = read();
      expect(reminders, hasLength(repeatReminders));
      expect(reminders.first.day, day);
      expect(reminders.last.day, DateTime(2026, 12, 8));
      expect({for (final r in reminders) r.id}, hasLength(repeatReminders));
      expect(
        reminders.every((r) => r.recordId == reminders.first.recordId),
        isTrue,
      );
      expect(reminders.first.tap.recordId, reminders.first.recordId);
    });

    test('a date moved off the rule rings, then the rule\'s', () {
      note('a', 'Team\n☐ Send the report');
      repeatTask(
        'a',
        TaskRepeat.weekly(DateTime(2026, 12, 4)),
        on: DateTime(2026, 12, 3),
      );
      expect(
        [for (final r in read().take(3)) r.day],
        [DateTime(2026, 12, 3), DateTime(2026, 12, 4), DateTime(2026, 12, 11)],
      );
    });

    test('an overdue one rings from today, and none rings past its end', () {
      note('a', 'Home\n☐ Water the plants');
      repeatTask(
        'a',
        TaskRepeat(
          every: RepeatEvery.day,
          start: DateTime(2026, 11, 20),
          endsOn: DateTime(2026, 12, 2),
        ),
      );
      expect(
        [for (final r in read(today: DateTime(2026, 11, 30))) r.day],
        [DateTime(2026, 11, 30), DateTime(2026, 12, 1), DateTime(2026, 12, 2)],
      );
    });

    test('ticked, its date goes and the others keep their ids', () {
      note('a', 'Home\n☐ Water the plants');
      repeatTask('a', TaskRepeat.daily(day));
      final before = {for (final r in read()) r.id};
      final entry = index.entries.single;
      final ticked = entry.tickRepeat(
        at: 5,
        today: DateTime(2026, 11, 30),
        stamp: 2,
      );
      index.update(ticked.entry);
      final after = {for (final r in read()) r.id};
      final gone = before.difference(after);
      expect(gone, hasLength(1));
      expect(after.difference(before), hasLength(1));
      expect(
        gone.single,
        reminderId(ReminderKind.task, '${entry.id}:2026-12-01'),
      );
    });

    test('a one-off keeps the id it always had', () {
      note('a', 'Errands\n☐ Call the bank');
      timeTasks('a', 15 * 60);
      final reminder = read().single;
      expect(reminder.repeats, isFalse);
      expect(reminder.id, reminderId(ReminderKind.task, reminder.recordId));
    });
  });

  test("a note's reminder shows its name and the first line under it", () {
    note('a', '# Trip to Goa\n\n- Pack the charger\nBook a cab');
    days.setTime('a', day, 600, alert: true);
    final reminder = read().single;
    expect(reminder.kind, ReminderKind.note);
    expect(reminder.title, 'Trip to Goa');
    expect(reminder.body, 'Pack the charger');
    expect(reminder.noteId, 'a');
    expect(reminder.wallClock, DateTime(2026, 12, 1, 10));
  });

  test("a note with nothing under its name has an empty body", () {
    note('a', 'Trip\n');
    days.setTime('a', day, 600, alert: true);
    expect(read().single.body, '');
  });

  test("a task's time shows the task and its note's name", () {
    note('a', 'Errands\n☐ Call the bank\n☐ Post the letter');
    timeTasks('a', 15 * 60);
    final reminders = read();
    expect(
      [for (final r in reminders) r.title],
      ['Call the bank', 'Post the letter'],
    );
    expect(reminders.first.body, 'Errands');
    expect(reminders.first.kind, ReminderKind.task);
    expect(reminders.first.noteId, 'a');
    expect(reminders.first.minute, 900);
  });

  test('a timed task whose line is drawn as code reminds of nothing until '
      'the line is out again', () {
    note('a', 'Trip\n☐ Book tickets');
    timeTasks('a', 9 * 60);
    expect(read(), hasLength(1));
    note('a', 'Trip\n```\n☐ Book tickets');
    expect(read(), isEmpty);
    note('a', 'Trip\n☐ Book tickets');
    expect(read().single.title, 'Book tickets');
  });

  test('a hidden note never shows its name or words', () {
    note('a', 'Diary\nSecret line\n☐ Secret task', hiddenAt: DateTime(2026));
    days.setTime('a', day, 600, alert: true);
    timeTasks('a', 700);
    final reminders = read();
    expect(reminders, hasLength(2));
    for (final reminder in reminders) {
      expect(reminder.title, 'Reminder');
      expect(reminder.body, 'From a hidden note');
      expect(reminder.lateBody, isNot(contains('Secret')));
    }
  });

  test('archived, deleted and gone notes remind of nothing, '
      'their tasks included', () {
    note('archived', 'A\n☐ a', archivedAt: DateTime(2026));
    note('trashed', 'T\n☐ t', trashedAt: DateTime(2026));
    note('gone', 'G\n☐ g');
    for (final id in ['archived', 'trashed', 'gone']) {
      days.setTime(id, day, 600, alert: true);
      timeTasks(id, 700);
    }
    notes.remove('gone');
    expect(read(), isEmpty);
  });

  test('a task on a day with no hour reminds of nothing, repeating or '
      'not, and one whose hour was taken away stops reminding', () {
    note('a', 'Errands\n☐ Call the bank');
    note('b', 'Home\n☐ Water the plants');
    note('c', 'Team\n☐ Send the report');
    TaskEntry only(String noteId) =>
        index.entries.singleWhere((e) => e.noteId == noteId);
    index.update(
      only('a').copyWith(time: const Stamped(null, 2), day: Stamped(day, 2)),
    );
    index.update(
      only('b').copyWith(
        time: const Stamped(null, 2),
        day: Stamped(day, 2),
        repeat: Stamped(TaskRepeat.daily(day), 2),
      ),
    );
    timeTasks('c', 700);
    expect(only('b').repeating, isNotNull);
    expect([for (final r in read()) r.title], ['Send the report']);

    index.update(
      only('c').copyWith(time: const Stamped(null, 3), day: Stamped(day, 3)),
    );
    expect(only('c').onDay, day);
    expect(read(), isEmpty);
  });

  test('a time with its alert off shows but reminds of nothing', () {
    note('a', 'Errands\n☐ Call the bank');
    note('b', 'Plan\n☐ Write it');
    days.setTime('a', day, 600, alert: false);
    timeTasks('a', 700, alert: false);
    days.setTime('b', day, 610, alert: true);
    timeTasks('b', 710);
    expect(days.times.where((t) => t.noteId == 'a'), hasLength(1));
    expect([for (final r in read()) r.title], ['Plan', 'Write it']);
  });

  test('a done or dismissed task reminds of nothing', () {
    note('a', 'Errands\n☐ Done one\n☐ Dismissed one\n☑ Ticked one\n☐ Open one');
    timeTasks('a', 700);
    final entries = index.entries.toList()
      ..sort((x, y) => x.addedAt.compareTo(y.addedAt));
    index.update(entries[0].copyWith(doneAt: const Stamped(5, 5)));
    index.update(entries[1].copyWith(dismissed: const Stamped(true, 5)));
    expect([for (final r in read()) r.title], ['Open one']);
  });

  test('a task whose note is not read yet waits', () {
    note('a', 'Errands\n☐ Call the bank');
    timeTasks('a', 700);
    docs.clear();
    expect(read(), isEmpty);
  });

  test('older records with no reminder and no time remind of nothing', () {
    note('a', 'Errands\n☐ Call the bank');
    final older = NoteDay.fromPayload({
      'kind': 'noteDay',
      'noteId': 'a',
      'day': {'v': '2026-12-01', 'at': 3},
    })!;
    days.applyRemote(older, 3);
    final entry = index.entries.single;
    final payload = entry.toPayload()..remove('time');
    final task = TaskEntry.fromPayload(entry.id, payload)!;
    expect(task.time.v, isNull);
    index.applyRemote(task, 3);
    expect(days.dayOf('a'), day);
    expect(read(), isEmpty);
  });

  test(
    'a tap carries what to open, and a payload from elsewhere is ignored',
    () {
      const tap = ReminderTap(ReminderKind.task, recordId: 't', noteId: 'a');
      final payload = tap.payload(at: DateTime.utc(2026), exact: true);
      expect(ReminderTap.parse(payload), tap);
      for (final other in [
        null,
        '',
        'note:a',
        '[]',
        '{"kind":"note"}',
        '{"kind":"alarm","id":"x","note":"a"}',
        '{',
      ]) {
        expect(ReminderTap.parse(other), isNull, reason: other);
      }
    },
  );
}
