import 'package:flutter/foundation.dart';

import '../data/note_days.dart';
import '../data/task_board.dart';
import '../data/task_index.dart';
import '../data/task_repeat.dart';
import '../ui/tasks/tasks_controller.dart';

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

  /// The day a task sits on without an hour (TaskEntry `day`), null while
  /// it has a time or no day.
  DateTime? dayOfTask(TaskEntry entry);

  /// Whether [entry] was taken off the calendar: it had a day or a time,
  /// and has neither now. Such a task waits in To plan, whatever day its
  /// note is on.
  bool tookOff(TaskEntry entry);

  /// A note's time. Its day is the note's own.
  CalendarTime? ofNote(String noteId);

  /// Gives [task] [time], or takes its time away with null. False, changing
  /// nothing, when the time can't be kept.
  bool setTask(TaskItem task, CalendarTime? time);

  /// Puts [task] on [day] without an hour, keeping how it repeats, or takes
  /// it off the calendar with null. False, changing nothing, when it can't.
  bool setTaskDay(TaskItem task, DateTime? day);

  /// Gives [task] [time] and how it repeats, as When saves them: [repeat]
  /// a rule, or null for one date.
  bool setTaskWhen(TaskItem task, CalendarTime? time, TaskRepeat? repeat);

  /// Puts [noteId] on [day] at [time]'s minute, or on [day] with no time
  /// when [time] is null. False, changing nothing, when it can't be kept.
  bool setNote(String noteId, DateTime day, CalendarTime? time);
}

/// The times this build keeps: the tasks' through [tasks], the notes'
/// through [days]. Either may be missing in a build without it, and its
/// times are then none and can't be set. Tells whenever either changes.
class KeptCalendarTimes extends ChangeNotifier implements CalendarTimes {
  KeptCalendarTimes(this.days, {this.tasks}) {
    days?.addListener(notifyListeners);
    tasks?.index.addListener(notifyListeners);
  }

  /// The notes' own days and times.
  final NoteDayStore? days;

  /// The tasks, whose records keep their times.
  final TasksController? tasks;

  @override
  CalendarTime? ofTask(TaskEntry entry) => switch (entry.time.v) {
    final time? => (day: time.day, minute: time.minute, alert: time.alert),
    null => null,
  };

  @override
  DateTime? dayOfTask(TaskEntry entry) => entry.onDay;

  @override
  bool tookOff(TaskEntry entry) =>
      entry.time.v == null &&
      entry.onDay == null &&
      (entry.time.at > 0 || entry.day.at > 0);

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
    final tasks = this.tasks;
    if (tasks == null || tasks.index.byId(task.id) == null) return false;
    tasks.setTime(
      task,
      time == null
          ? null
          : TaskTime(
              DateTime(time.day.year, time.day.month, time.day.day),
              time.minute,
              alert: time.alert,
            ),
    );
    return true;
  }

  @override
  bool setTaskDay(TaskItem task, DateTime? day) {
    final tasks = this.tasks;
    if (tasks == null || tasks.index.byId(task.id) == null) return false;
    tasks.setDay(
      task,
      day == null ? null : DateTime(day.year, day.month, day.day),
    );
    return true;
  }

  @override
  bool setTaskWhen(TaskItem task, CalendarTime? time, TaskRepeat? repeat) {
    final tasks = this.tasks;
    if (tasks == null || tasks.index.byId(task.id) == null) return false;
    tasks.setWhen(
      task,
      time == null
          ? null
          : TaskTime(
              DateTime(time.day.year, time.day.month, time.day.day),
              time.minute,
              alert: time.alert,
            ),
      repeat: repeat,
    );
    return true;
  }

  @override
  bool setNote(String noteId, DateTime day, CalendarTime? time) {
    final days = this.days;
    if (days == null) return false;
    if (time != null) {
      return days.setTime(noteId, day, time.minute, alert: time.alert);
    }
    days.clearTime(noteId);
    return days.setDay(noteId, day);
  }

  @override
  void dispose() {
    days?.removeListener(notifyListeners);
    tasks?.index.removeListener(notifyListeners);
    super.dispose();
  }
}
