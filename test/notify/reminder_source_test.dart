import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/crdt/note_doc.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/data/note_days.dart';
import 'package:kapy_notes/data/stamped.dart';
import 'package:kapy_notes/data/task_index.dart';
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
  void timeTasks(String noteId, int minute) {
    for (final entry
        in index.entries.where((e) => e.noteId == noteId).toList()) {
      index.update(entry.copyWith(time: Stamped(TaskTime(day, minute), 1)));
    }
  }

  List<Reminder> read() => readReminders(
    noteReminders: days.reminders,
    tasks: index.entries,
    noteOf: (id) => notes[id],
    docOf: (id) => docs[id],
  );

  test("a note's reminder shows its name and the first line under it", () {
    note('a', '# Trip to Goa\n\n- Pack the charger\nBook a cab');
    days.setReminder('a', day, 600);
    final reminder = read().single;
    expect(reminder.kind, ReminderKind.note);
    expect(reminder.title, 'Trip to Goa');
    expect(reminder.body, 'Pack the charger');
    expect(reminder.noteId, 'a');
    expect(reminder.wallClock, DateTime(2026, 12, 1, 10));
  });

  test("a note with nothing under its name has an empty body", () {
    note('a', 'Trip\n');
    days.setReminder('a', day, 600);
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

  test('a hidden note never shows its name or words', () {
    note('a', 'Diary\nSecret line\n☐ Secret task', hiddenAt: DateTime(2026));
    days.setReminder('a', day, 600);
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
      days.setReminder(id, day, 600);
      timeTasks(id, 700);
    }
    notes.remove('gone');
    expect(read(), isEmpty);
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
