import '../data/note.dart';
import '../data/note_days.dart';
import '../data/task_board.dart';
import '../data/task_repeat.dart';
import 'calendar_model.dart';
import 'calendar_times.dart';
import 'meeting_notes.dart';

/// What a row of a task is: the task itself; a date ahead of a repeating
/// task's, which can't be ticked since only the next is real; or a day a
/// repeating task was ticked for, struck.
enum AgendaTaskKind { live, ahead, tick }

/// A task as the calendar shows it: its line, and its time where it has
/// one, or the day it sits on without an hour (KAP-1031).
class AgendaTask {
  const AgendaTask(
    this.item, {
    required this.time,
    this.day,
    required this.done,
    this.kind = AgendaTaskKind.live,
    this.undoable = false,
  });

  final TaskItem item;
  final CalendarTime? time;

  /// The day it sits on with no hour, in All day; null with a [time].
  final DateTime? day;
  final bool done;
  final AgendaTaskKind kind;

  /// A tick that can still be taken back from its box: the latest.
  final bool undoable;

  bool get ahead => kind == AgendaTaskKind.ahead;
  bool get tick => kind == AgendaTaskKind.tick;

  /// How the task repeats, for the mark after its time.
  TaskRepeat? get repeat => item.entry.repeating;

  /// The task's own id, or, for a date ahead or a tick, the task's with the
  /// day, so each row is its own; [CalendarAgenda.task] finds the task by
  /// either.
  String get id => kind == AgendaTaskKind.live
      ? item.id
      : '${item.id}@${dayKey(placedDay!)}';

  /// The day it's on: its time's, or the one it sits on without an hour.
  DateTime? get placedDay => time?.day ?? day;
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
/// The calendar's own tasks are those with a day or a time of their own
/// (KAP-1031): given a time on a day, or put on it without an hour. Those
/// alone are drawn on the grid. A day's list also has Anytime: the open
/// tasks with neither in its notes, and those ticked on it, which stay
/// until the day ends. Open tasks with neither in other days' notes, and
/// every task taken off the calendar, wait in [toPlan]. A note is on the
/// day it sits on in the list, or on its time's.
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
      final onDay = time == null ? times.dayOfTask(item.entry) : null;
      final task = AgendaTask(item, time: time, day: onDay, done: false);
      _taskIndex[task.id] = task;
      if (time != null && item.entry.repeating != null) _repeating.add(task);
      if (onDay != null && item.entry.repeating != null) {
        _repeatingDays.add(task);
      }
      _addTicks(item, time, onDay, null);
      (_openByNote[item.note.id] ??= []).add(task);
      if (time != null) {
        (_tasks[_key(time.day)] ??= []).add(task);
      } else if (onDay != null) {
        (_allDay[_key(onDay)] ??= []).add(task);
      } else if (times.tookOff(item.entry)) {
        _offCalendar.add(task);
      } else if (_noteDays[item.note.id] case final day?) {
        (_anytime[_key(day)] ??= []).add(task);
        _unplanned.add(task);
      }
    }
    for (final item in done) {
      final at = item.doneAt;
      if (at == null) continue;
      final time = times.ofTask(item.entry);
      final onDay = time == null ? times.dayOfTask(item.entry) : null;
      final task = AgendaTask(item, time: time, day: onDay, done: true);
      _taskIndex[task.id] = task;
      _addTicks(item, time, onDay, at);
      final day = dayOfInstant(at);
      if (time != null && _key(time.day) == _key(day)) {
        (_tasks[_key(day)] ??= []).add(task);
      } else if (onDay != null && _key(onDay) == _key(day)) {
        (_allDay[_key(day)] ??= []).add(task);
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

  /// [item]'s ticks, each struck on its own day at the task's time, or
  /// with none on the day itself, but the one that finished it, which shows
  /// as the task itself.
  void _addTicks(
    TaskItem item,
    CalendarTime? time,
    DateTime? onDay,
    DateTime? finished,
  ) {
    if ((time == null && onDay == null) || item.entry.repeating == null) {
      return;
    }
    final ticks = item.entry.ticks;
    final days = takenDays(ticks);
    for (final day in days) {
      final at = ticks[dayKey(day)]!;
      if (finished != null && at == finished.millisecondsSinceEpoch) continue;
      final task = AgendaTask(
        item,
        time: time == null
            ? null
            : (day: day, minute: time.minute, alert: false),
        day: time == null ? day : null,
        done: true,
        kind: AgendaTaskKind.tick,
        undoable: finished == null && day == days.last,
      );
      _taskIndex[task.id] = task;
      ((time == null ? _allDay : _tasks)[_key(day)] ??= []).add(task);
    }
  }

  /// The open repeating tasks with a time, whose dates ahead show.
  final List<AgendaTask> _repeating = [];

  /// The open repeating tasks on a day without an hour, whose days ahead
  /// show in All day.
  final List<AgendaTask> _repeatingDays = [];
  final Map<int, List<AgendaTask>> _withAhead = {};

  final Map<String, List<AgendaNote>> _meetingNotes = {};
  final Map<String, List<AgendaTask>> _openByNote = {};

  /// The tasks still open in [noteId].
  List<AgendaTask> openTasksIn(String noteId) =>
      _openByNote[noteId] ?? const [];

  /// The notes made from [event], this occurrence of it, or from its copy in
  /// another calendar, the last edited first.
  List<AgendaNote> notesOfMeeting(CalendarEvent event) {
    final lists = [
      for (final key in eventMeetingKeys(event)) ?_meetingNotes[key],
    ];
    if (lists.length < 2) return lists.firstOrNull ?? const [];
    return [for (final list in lists) ...list]
      ..sort((a, b) => b.note.updatedAt.compareTo(a.note.updatedAt));
  }

  final Map<int, List<AgendaTask>> _tasks = {};
  final Map<int, List<AgendaTask>> _allDay = {};
  final Map<int, List<AgendaTask>> _anytime = {};
  final Map<int, List<AgendaTask>> _ticked = {};
  final Map<int, List<AgendaNote>> _notes = {};
  final Map<String, DateTime> _noteDays = {};
  final Map<String, AgendaTask> _taskIndex = {};
  final Map<String, AgendaNote> _noteIndex = {};
  final List<AgendaTask> _unplanned = [];
  final List<AgendaTask> _offCalendar = [];

  static int _key(DateTime day) => day.year * 10000 + day.month * 100 + day.day;

  /// [day]'s tasks with a time, soonest first, ticked ones among them, and
  /// the dates ahead of repeating tasks that fall on it, up to their end.
  List<AgendaTask> timedTasksOn(DateTime day) {
    final key = _key(day);
    final own = _tasks[key] ?? const <AgendaTask>[];
    if (_repeating.isEmpty) return own;
    return _withAhead[key] ??= () {
      final date = DateTime(day.year, day.month, day.day);
      final ahead = [
        for (final task in _repeating)
          if (date.isAfter(task.time!.day) && task.repeat!.fallsOn(date))
            AgendaTask(
              task.item,
              time: (day: date, minute: task.time!.minute, alert: false),
              done: false,
              kind: AgendaTaskKind.ahead,
            ),
      ];
      if (ahead.isEmpty) return own;
      return [...own, ...ahead]
        ..sort((a, b) => a.time!.minute.compareTo(b.time!.minute));
    }();
  }

  /// [day]'s tasks put on it without an hour, the days ahead of repeating
  /// ones that fall on it among them: the grid's All day.
  List<AgendaTask> allDayOn(DateTime day) {
    final date = DateTime(day.year, day.month, day.day);
    return [
      ...?_allDay[_key(day)],
      for (final task in _repeatingDays)
        if (date.isAfter(task.day!) && task.repeat!.fallsOn(date))
          AgendaTask(
            task.item,
            time: null,
            day: date,
            done: false,
            kind: AgendaTaskKind.ahead,
          ),
    ];
  }

  /// [day]'s Anytime: the open tasks in its notes with no day or time of
  /// their own, then those ticked on it. Never on the grid.
  List<AgendaTask> anytimeOn(DateTime day) => [
    ...?_anytime[_key(day)],
    ...?_ticked[_key(day)],
  ];

  /// Every task of [day]: those with a time, then All day, then Anytime.
  List<AgendaTask> tasksOn(DateTime day) => [
    ...timedTasksOn(day),
    ...allDayOn(day),
    ...anytimeOn(day),
  ];

  /// [day]'s notes, the last edited first.
  List<AgendaNote> notesOn(DateTime day) => _notes[_key(day)] ?? const [];

  /// [day]'s notes with a time, soonest first.
  List<AgendaNote> timedNotesOn(DateTime day) => [
    for (final note in notesOn(day))
      if (note.time != null) note,
  ]..sort((a, b) => a.time!.minute.compareTo(b.time!.minute));

  /// The task [id] names, a row's of a date ahead or a tick included,
  /// which finds the task itself.
  AgendaTask? task(String id) =>
      _taskIndex[id] ?? _taskIndex[id.split('@').first];
  AgendaNote? note(String id) => _noteIndex[id];

  /// The open tasks with no day or time of their own: those in notes on
  /// other days than [today], then every one taken off the calendar,
  /// whatever day its note is on.
  List<AgendaTask> toPlan(DateTime today) => [
    for (final task in _unplanned)
      if (_key(_noteDays[task.note.id]!) != _key(today)) task,
    ..._offCalendar,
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
    required this.allDayTasks,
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
      allDayTasks: agenda.allDayOn(day),
      anytime: agenda.anytimeOn(day),
      timed: timed,
      notes: agenda.notesOn(day),
      overlapping: overlappingEvents(events),
    );
  }

  final DateTime day;

  /// The all-day events.
  final List<CalendarEvent> allDay;

  /// The tasks put on the day without an hour, under All day.
  final List<AgendaTask> allDayTasks;

  /// Anytime: the open tasks in the day's notes with no day or time of
  /// their own, then those ticked on it.
  final List<AgendaTask> anytime;

  /// Meetings, tasks and notes with a time, soonest first; at the same
  /// minute a meeting leads, then tasks, then notes.
  final List<AgendaTimed> timed;

  /// The day's notes, the last edited first.
  final List<AgendaNote> notes;

  /// The meetings that start before an earlier one has ended.
  final Set<String> overlapping;

  /// Whether the day has nothing on its hours, All day or Anytime.
  bool get empty =>
      allDay.isEmpty && allDayTasks.isEmpty && anytime.isEmpty && timed.isEmpty;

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
