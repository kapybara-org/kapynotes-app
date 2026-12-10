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
/// one place the panel and the page reach them. A task's is on its record
/// (TaskEntry `time`, with its alert), a note's on its day record (NoteDay
/// `time`).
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

/// The times this build keeps: a note's on [days], a task's on its record,
/// written through [setTaskTime], the Tasks controller's own.
class KeptCalendarTimes extends ChangeNotifier implements CalendarTimes {
  KeptCalendarTimes(this.days, {this.setTaskTime}) {
    days?.addListener(notifyListeners);
  }

  /// The notes' own days. Null in a build without them.
  final NoteDayStore? days;

  /// Writes a task's time, or takes it away with null. Null in a build
  /// without Tasks.
  final void Function(TaskItem task, TaskTime? time)? setTaskTime;

  @override
  CalendarTime? ofTask(TaskEntry entry) => switch (entry.time.v) {
    final time? => (day: time.day, minute: time.minute, alert: time.alert),
    null => null,
  };

  @override
  CalendarTime? ofNote(String noteId) {
    final days = this.days;
    final time = days?.timeOf(noteId);
    final day = days?.dayOf(noteId);
    if (time == null || day == null) return null;
    return (day: day, minute: time.minute, alert: time.alert);
  }

  @override
  bool setTask(TaskItem task, CalendarTime? time) {
    final set = setTaskTime;
    if (set == null) return false;
    set(
      task,
      time == null
          ? null
          : TaskTime(_date(time.day), time.minute, alert: time.alert),
    );
    return true;
  }

  @override
  bool setNote(String noteId, DateTime day, CalendarTime? time) {
    final days = this.days;
    if (days == null) return false;
    if (time != null) {
      return days.setTime(noteId, _date(day), time.minute, alert: time.alert);
    }
    if (!days.setDay(noteId, _date(day))) return false;
    days.clearTime(noteId);
    return true;
  }

  static DateTime _date(DateTime day) => DateTime(day.year, day.month, day.day);

  @override
  void dispose() {
    days?.removeListener(notifyListeners);
    super.dispose();
  }
}
