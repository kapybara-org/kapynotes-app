import 'package:kapy_notes/calendar/calendar_agenda.dart';
import 'package:kapy_notes/calendar/calendar_times.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/data/stamped.dart';
import 'package:kapy_notes/data/task_board.dart';
import 'package:kapy_notes/data/task_index.dart';
import 'package:kapy_notes/data/task_lines.dart';

import 'calendar_fakes.dart';

/// A note last edited at [edited].
Note agendaNote(String id, String body, DateTime edited) =>
    Note(id: id, body: body, createdAt: edited, updatedAt: edited);

/// A task with [words] in [note], ticked at [doneAt] when given.
TaskItem agendaItem(Note note, String words, {DateTime? doneAt}) => TaskItem(
  entry: TaskEntry(
    id: '${note.id}:$words',
    noteId: note.id,
    anchor: 'r:1',
    words: Stamped(wordsDigest(words), 1),
    addedAt: 1,
    doneAt: Stamped(doneAt?.millisecondsSinceEpoch, 1),
  ),
  note: note,
  words: words,
  line: TaskLine(start: 0, end: 1, textStart: 0, done: doneAt != null),
);

/// The agenda over [open] and [done] tasks and [notes], each note on the
/// day it was last edited.
CalendarAgenda agendaOf({
  List<TaskItem> open = const [],
  List<TaskItem> done = const [],
  List<Note> notes = const [],
  CalendarTimes? times,
}) => CalendarAgenda(
  open: open,
  done: done,
  notes: notes,
  dayOf: (note) => DateTime(
    note.updatedAt.year,
    note.updatedAt.month,
    note.updatedAt.day,
  ),
  dayOfInstant: (at) => DateTime(at.year, at.month, at.day),
  times: times ?? FakeCalendarTimes(),
);
