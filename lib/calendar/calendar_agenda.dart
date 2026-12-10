import '../data/note.dart';
import '../data/task_board.dart';
import 'calendar_model.dart';
import 'calendar_times.dart';

/// A task as the calendar shows it: its line, and its time where it has one.
class AgendaTask {
  const AgendaTask(this.item, {required this.time, required this.done});

  final TaskItem item;
  final CalendarTime? time;
  final bool done;

  String get id => item.id;
  String get words => item.words;
  Note get note => item.note;
}

/// A note as the calendar shows it: on its day, and on its hour when it has
/// a time.
class AgendaNote {
  const AgendaNote(this.note, {required this.day, required this.time});

  final Note note;
  final DateTime day;
  final CalendarTime? time;

  /// Whether it reminds: a time with its alert on.
  bool get reminds => time?.alert ?? false;
}

/// The person's own items by day, the same set in the panel and on the page.
///
/// The day's tasks are those given a time on it, the open ones with no time
/// in its notes, and those ticked on it, which stay until the day ends. Open
/// tasks with no time in other days' notes aren't the day's: they wait in
/// [toPlan]. A note is on the day it sits on in the list, or on its time's.
class CalendarAgenda {
  CalendarAgenda({
    required List<TaskItem> open,
    required List<TaskItem> done,
    required Iterable<Note> notes,
    required DateTime Function(Note note) dayOf,
    required DateTime Function(DateTime instant) dayOfInstant,
    required CalendarTimes times,
  }) {
    for (final note in notes) {
      if (note.isTrashed || note.isArchived || note.isHidden) continue;
      if (note.isDrawing && !note.hasTextBesideDrawing) continue;
      final time = times.ofNote(note.id);
      final day = time?.day ?? dayOf(note);
      _noteDays[note.id] = dayOf(note);
      final agendaNote = AgendaNote(note, day: day, time: time);
      _noteIndex[note.id] = agendaNote;
      (_notes[_key(day)] ??= []).add(agendaNote);
    }
    for (final item in open) {
      final time = times.ofTask(item.entry);
      final task = AgendaTask(item, time: time, done: false);
      _taskIndex[task.id] = task;
      if (time != null) {
        (_tasks[_key(time.day)] ??= []).add(task);
      } else if (_noteDays[item.note.id] case final day?) {
        (_anytime[_key(day)] ??= []).add(task);
        _unplanned.add(task);
      }
    }
    for (final item in done) {
      final at = item.doneAt;
      if (at == null) continue;
      final time = times.ofTask(item.entry);
      final task = AgendaTask(item, time: time, done: true);
      _taskIndex[task.id] = task;
      final day = dayOfInstant(at);
      if (time != null && _key(time.day) == _key(day)) {
        (_tasks[_key(day)] ??= []).add(task);
      } else {
        (_ticked[_key(day)] ??= []).add(task);
      }
    }
    for (final list in _tasks.values) {
      list.sort((a, b) => a.time!.minute.compareTo(b.time!.minute));
    }
    for (final list in _notes.values) {
      list.sort((a, b) => b.note.updatedAt.compareTo(a.note.updatedAt));
    }
  }

  final Map<int, List<AgendaTask>> _tasks = {};
  final Map<int, List<AgendaTask>> _anytime = {};
  final Map<int, List<AgendaTask>> _ticked = {};
  final Map<int, List<AgendaNote>> _notes = {};
  final Map<String, DateTime> _noteDays = {};
  final Map<String, AgendaTask> _taskIndex = {};
  final Map<String, AgendaNote> _noteIndex = {};
  final List<AgendaTask> _unplanned = [];

  static int _key(DateTime day) => day.year * 10000 + day.month * 100 + day.day;

  /// [day]'s tasks with a time, soonest first, ticked ones among them.
  List<AgendaTask> timedTasksOn(DateTime day) => _tasks[_key(day)] ?? const [];

  /// [day]'s tasks with no time: the open ones in its notes, then those
  /// ticked on it.
  List<AgendaTask> anytimeOn(DateTime day) => [
    ...?_anytime[_key(day)],
    ...?_ticked[_key(day)],
  ];

  /// Every task of [day]: those with a time, then those without.
  List<AgendaTask> tasksOn(DateTime day) => [
    ...timedTasksOn(day),
    ...anytimeOn(day),
  ];

  /// [day]'s notes, the last edited first.
  List<AgendaNote> notesOn(DateTime day) => _notes[_key(day)] ?? const [];

  /// [day]'s notes with a time, soonest first.
  List<AgendaNote> timedNotesOn(DateTime day) => [
    for (final note in notesOn(day))
      if (note.time != null) note,
  ]..sort((a, b) => a.time!.minute.compareTo(b.time!.minute));

  AgendaTask? task(String id) => _taskIndex[id];
  AgendaNote? note(String id) => _noteIndex[id];

  /// Open tasks with no time whose notes are on other days than [today].
  List<AgendaTask> toPlan(DateTime today) => [
    for (final task in _unplanned)
      if (_key(_noteDays[task.note.id]!) != _key(today)) task,
  ];
}

/// The keys of [events] that start before an earlier one has ended: the
/// meetings that say "overlaps". All-day events never overlap anything.
Set<String> overlappingEvents(List<CalendarEvent> events) {
  final timed = [
    for (final event in events)
      if (!event.allDay) event,
  ]..sort((a, b) => a.start.compareTo(b.start));
  final overlapping = <String>{};
  DateTime? latestEnd;
  for (final event in timed) {
    if (latestEnd != null && event.start.isBefore(latestEnd)) {
      overlapping.add(event.key);
    }
    if (latestEnd == null || event.end.isAfter(latestEnd)) {
      latestEnd = event.end;
    }
  }
  return overlapping;
}
