import 'package:flutter/foundation.dart';

import '../data/note_days.dart';
import '../data/task_board.dart';
import '../data/task_index.dart';

/// A time on the calendar: a minute of a local day, and whether it reminds.
/// The same shape as When's own, so a time passes between them as it is.
typedef CalendarTime = ({DateTime day, int minute, bool alert});

/// The moment [time] names on this device's clock.
DateTime calendarTimeStart(CalendarTime time) => DateTime(
  time.day.year,
  time.day.month,
  time.day.day,
  time.minute ~/ 60,
  time.minute % 60,
);

/// The times tasks and notes keep, read and written for the calendar: the
/// one place the panel and the page reach them.
///
/// KAPY-116 keeps them: a task's on its record (TaskEntry `time`, with its
/// alert), a note's on its day record (NoteDay `time`). Until those land,
/// [KeptCalendarTimes] reads none and writes only a note's day.
abstract class CalendarTimes implements Listenable {
  CalendarTime? ofTask(TaskEntry entry);

  /// A note's time. Its day is the note's own.
  CalendarTime? ofNote(String noteId);

  /// Gives [task] [time], or takes its time away with null. False, changing
  /// nothing, when the time can't be kept.
  bool setTask(TaskItem task, CalendarTime? time);

  /// Puts [noteId] on [day] at [time]'s minute, or on [day] with no time
  /// when [time] is null. False, changing nothing, when it can't be kept.
  bool setNote(String noteId, DateTime day, CalendarTime? time);
}

/// The times this build keeps.
///
/// TODO(KAPY-116): read and write the times once `kapy116/task-times` and
/// `kapy116/reminders` are on next/calendar:
/// - [ofTask]: `entry.time.v` as (day, minute, alert);
/// - [ofNote]: `days.timeOf(noteId)` on `days.dayOf(noteId)`;
/// - [setTask]: the task index's `setTime` with a `TaskTime`, or null;
/// - [setNote]: `days.setTime`, or `days.clearTime` then `setDay`.
class KeptCalendarTimes extends ChangeNotifier implements CalendarTimes {
  KeptCalendarTimes(this.days) {
    days?.addListener(notifyListeners);
  }

  /// The notes' own days. Null in a build without them.
  final NoteDayStore? days;

  @override
  CalendarTime? ofTask(TaskEntry entry) => null;

  @override
  CalendarTime? ofNote(String noteId) => null;

  @override
  bool setTask(TaskItem task, CalendarTime? time) => false;

  @override
  bool setNote(String noteId, DateTime day, CalendarTime? time) {
    final days = this.days;
    if (days == null || time != null) return false;
    return days.setDay(noteId, day);
  }

  @override
  void dispose() {
    days?.removeListener(notifyListeners);
    super.dispose();
  }
}
