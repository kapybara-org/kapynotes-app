import '../crdt/note_doc.dart';
import '../data/note.dart';
import '../data/task_index.dart';
import '../data/task_lines.dart';
import 'reminder.dart';

/// The longest a notification's body runs before it is cut.
const int _bodyLimit = 120;

final RegExp _lineMarker = RegExp(r'^(#{1,6}\s+|[-*+]\s+(\[[ xX]\]\s+)?)');

/// Every reminder the synced data holds that can still go off: each note
/// day's time and each task's time whose alert is on. A time without one
/// reminds of nothing. A note that is gone, archived or in
/// Recently deleted reminds of nothing, and neither do its tasks; a task done
/// or dismissed reminds of nothing either. A hidden note's reminder says only
/// that it comes from a hidden note.
///
/// A task whose line [docOf] cannot find, because its note's document is not
/// read yet or the line went before the record caught up, is left out until
/// it can be.
List<Reminder> readReminders({
  required Iterable<({String noteId, DateTime day, int minute, bool alert})>
  noteTimes,
  required Iterable<TaskEntry> tasks,
  required Note? Function(String noteId) noteOf,
  required NoteDoc? Function(String noteId) docOf,
}) {
  final reminders = <Reminder>[];
  for (final reminder in noteTimes) {
    if (!reminder.alert) continue;
    final note = _live(noteOf(reminder.noteId));
    if (note == null) continue;
    reminders.add(
      Reminder(
        kind: ReminderKind.note,
        recordId: note.id,
        noteId: note.id,
        day: reminder.day,
        minute: reminder.minute,
        title: note.isHidden ? hiddenReminderTitle : note.title,
        body: note.isHidden ? hiddenReminderBody : _bodyOf(note),
      ),
    );
  }
  for (final task in tasks) {
    final time = task.time.v;
    if (time == null || !time.alert) continue;
    if (task.doneAt.v != null || task.dismissed.v) continue;
    final note = _live(noteOf(task.noteId));
    final doc = note == null ? null : docOf(note.id);
    if (note == null || doc == null) continue;
    final text = doc.text;
    final lines = taskLines(text);
    final index = taskLineIndex(doc, lines, task.anchor);
    if (index < 0 || lines[index].done) continue;
    final line = lines[index];
    final words = text.substring(line.textStart, line.end).trim();
    reminders.add(
      Reminder(
        kind: ReminderKind.task,
        recordId: task.id,
        noteId: note.id,
        day: time.day,
        minute: time.minute,
        title: note.isHidden
            ? hiddenReminderTitle
            : words.isEmpty
            ? note.title
            : words,
        body: note.isHidden ? hiddenReminderBody : note.title,
      ),
    );
  }
  return reminders;
}

Note? _live(Note? note) =>
    note == null || note.isArchived || note.isTrashed ? null : note;

/// A note's first line under its name, without a heading's or a list's
/// marks; empty when it has none.
String _bodyOf(Note note) {
  var named = false;
  for (final line in note.body.split('\n')) {
    final trimmed = line.trim();
    if (trimmed.isEmpty) continue;
    if (!named) {
      named = true;
      continue;
    }
    final words = trimmed.replaceFirst(_lineMarker, '').trim();
    if (words.isEmpty) continue;
    return words.length > _bodyLimit
        ? '${words.substring(0, _bodyLimit).trimRight()}…'
        : words;
  }
  return '';
}
