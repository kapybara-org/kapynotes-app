import '../crdt/note_doc.dart';
import '../data/note.dart';
import '../data/task_index.dart';
import '../data/task_lines.dart';
import '../data/task_repeat.dart';
import 'reminder.dart';

/// The longest a notification's body runs before it is cut.
const int _bodyLimit = 120;

final RegExp _lineMarker = RegExp(r'^(#{1,6}\s+|[-*+]\s+(\[[ xX]\]\s+)?)');

/// Every reminder the synced data holds that can still go off: each note
/// day's time and each task's time whose alert is on. A time without one
/// reminds of nothing, and neither does a task on a day with no hour. A note that is gone, archived or in
/// Recently deleted reminds of nothing, and neither do its tasks; a task done
/// or dismissed reminds of nothing either. A hidden note's reminder says only
/// that it comes from a hidden note.
///
/// A repeating task reminds of its date and the rule's dates after it, or
/// of the rule's from [today] once its date has passed: up to
/// [repeatReminders] of them, and none past its end.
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
  DateTime? today,
}) {
  final from = dateOnlyOf(today ?? DateTime.now());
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
    final rule = task.repeating;
    final days = rule == null ? [time.day] : _datesOf(rule, time.day, from);
    for (final day in days) {
      reminders.add(
        Reminder(
          kind: ReminderKind.task,
          recordId: task.id,
          noteId: note.id,
          day: day,
          minute: time.minute,
          title: note.isHidden
              ? hiddenReminderTitle
              : words.isEmpty
              ? note.title
              : words,
          body: note.isHidden ? hiddenReminderBody : note.title,
          repeats: rule != null,
        ),
      );
    }
  }
  return reminders;
}

/// A repeating task's dates: its own, which may be a date moved off the
/// rule, then the rule's; from [today] once its own has passed.
List<DateTime> _datesOf(TaskRepeat rule, DateTime own, DateTime today) {
  final out = <DateTime>[];
  for (
    var day = own.isBefore(today) ? rule.onOrAfter(today) : own;
    day != null && out.length < repeatReminders;
    day = rule.nextAfter(day)
  ) {
    out.add(day);
  }
  return out;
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
