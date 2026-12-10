import '../data/note.dart';
import '../data/note_days.dart';
import '../data/task_board.dart';
import 'calendar_model.dart';
import 'calendar_times.dart';
import 'meeting_notes.dart';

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
  const AgendaNote(
    this.note, {
    required this.day,
    required this.time,
    this.meeting,
  });

  final Note note;
  final DateTime day;
  final CalendarTime? time;

  /// The meeting it was made from, as its link keeps it.
  final NoteMeeting? meeting;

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
    NoteMeeting? Function(String noteId)? meetingOf,
  }) {
    for (final note in notes) {
      if (note.isTrashed || note.isArchived || note.isHidden) continue;
      if (note.isDrawing && !note.hasTextBesideDrawing) continue;
      final time = times.ofNote(note.id);
      final day = time?.day ?? dayOf(note);
      final meeting = meetingOf?.call(note.id);
      _noteDays[note.id] = dayOf(note);
      final agendaNote = AgendaNote(
        note,
        day: day,
        time: time,
        meeting: meeting,
      );
      _noteIndex[note.id] = agendaNote;
      (_notes[_key(day)] ??= []).add(agendaNote);
      if (meeting != null) {
        (_meetingNotes[meetingKey(meeting)] ??= []).add(agendaNote);
      }
    }
    for (final item in open) {
      final time = times.ofTask(item.entry);
      final task = AgendaTask(item, time: time, done: false);
      _taskIndex[task.id] = task;
      (_openByNote[item.note.id] ??= []).add(task);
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
    for (final list in [..._notes.values, ..._meetingNotes.values]) {
      list.sort((a, b) => b.note.updatedAt.compareTo(a.note.updatedAt));
    }
  }

  final Map<String, List<AgendaNote>> _meetingNotes = {};
  final Map<String, List<AgendaTask>> _openByNote = {};

  /// The tasks still open in [noteId].
  List<AgendaTask> openTasksIn(String noteId) =>
      _openByNote[noteId] ?? const [];

  /// The notes made from [event], this occurrence of it, the last edited
  /// first.
  List<AgendaNote> notesOfMeeting(CalendarEvent event) =>
      switch (eventMeetingKey(event)) {
        final key? => _meetingNotes[key] ?? const [],
        null => const [],
      };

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

/// Something on one of a day's hours.
sealed class AgendaTimed {
  const AgendaTimed(this.at);

  /// When it starts, on this device's clock.
  final DateTime at;
}

class TimedMeeting extends AgendaTimed {
  const TimedMeeting(super.at, this.event);
  final CalendarEvent event;
}

class TimedTask extends AgendaTimed {
  const TimedTask(super.at, this.task);
  final AgendaTask task;
}

class TimedNote extends AgendaTimed {
  const TimedNote(super.at, this.note);
  final AgendaNote note;
}

/// What's on one day, in the order every calendar list shows it: All day,
/// then Anytime, then the hours, then the day's notes. The panel, the
/// phone's Calendar tab and the page's lists all read a day from here, so
/// they never disagree.
class AgendaDay {
  AgendaDay._({
    required this.day,
    required this.allDay,
    required this.anytime,
    required this.timed,
    required this.notes,
    required this.overlapping,
  });

  /// [day] in [agenda], with [events], the shown events that touch it.
  factory AgendaDay.of(
    CalendarAgenda agenda,
    DateTime day,
    List<CalendarEvent> events,
  ) {
    const order = {TimedMeeting: 0, TimedTask: 1, TimedNote: 2};
    final timed =
        <AgendaTimed>[
          for (final event in events)
            if (!event.allDay) TimedMeeting(eventStart(event), event),
          for (final task in agenda.timedTasksOn(day))
            TimedTask(calendarTimeStart(task.time!), task),
          for (final note in agenda.timedNotesOn(day))
            TimedNote(calendarTimeStart(note.time!), note),
        ]..sort((a, b) {
          final at = a.at.compareTo(b.at);
          return at != 0
              ? at
              : order[a.runtimeType]!.compareTo(order[b.runtimeType]!);
        });
    return AgendaDay._(
      day: day,
      allDay: [
        for (final event in events)
          if (event.allDay) event,
      ],
      anytime: agenda.anytimeOn(day),
      timed: timed,
      notes: agenda.notesOn(day),
      overlapping: overlappingEvents(events),
    );
  }

  final DateTime day;

  /// The all-day events.
  final List<CalendarEvent> allDay;

  /// The tasks with no time: the open ones in the day's notes, then those
  /// ticked on it.
  final List<AgendaTask> anytime;

  /// Meetings, tasks and notes with a time, soonest first; at the same
  /// minute a meeting leads, then tasks, then notes.
  final List<AgendaTimed> timed;

  /// The day's notes, the last edited first.
  final List<AgendaNote> notes;

  /// The meetings that start before an earlier one has ended.
  final Set<String> overlapping;

  /// Whether the day has nothing on its hours, All day or Anytime.
  bool get empty => allDay.isEmpty && anytime.isEmpty && timed.isEmpty;

  /// The next meeting to start after [now], when it starts within the hour:
  /// the one that says "in 20 min".
  TimedMeeting? soonAfter(DateTime now) {
    final next = timed
        .whereType<TimedMeeting>()
        .where((m) => m.at.isAfter(now))
        .firstOrNull;
    return next != null && next.at.difference(now).inMinutes < 60 ? next : null;
  }

  /// Where the Now line goes among [timed] on today: before the first thing
  /// still to start, or after the last. Null on another day, or a day with
  /// no hours.
  int? nowIndex(DateTime now) {
    if (timed.isEmpty ||
        day.year != now.year ||
        day.month != now.month ||
        day.day != now.day) {
      return null;
    }
    final next = timed.indexWhere((item) => item.at.isAfter(now));
    return next < 0 ? timed.length : next;
  }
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
