import 'package:material_ui/material_ui.dart';

import '../../calendar/add_to_calendar.dart';
import '../../calendar/calendar_agenda.dart';
import '../../calendar/calendar_times.dart';
import '../../core/toast.dart';
import '../reminders/when_picker.dart';
import '../reminders/when_route.dart';

/// What When is opened for from the calendar.
sealed class CalendarWhenFor {
  const CalendarWhenFor();
}

/// A task's time, from its Details' time chip or Add a time.
class WhenForTask extends CalendarWhenFor {
  const WhenForTask(this.task);
  final AgendaTask task;
}

/// A note's time, from its Details' time chip or Add a time.
class WhenForNote extends CalendarWhenFor {
  const WhenForNote(this.note);
  final AgendaNote note;
}

/// Something new on an empty hour of the page, which When names (F08), or
/// from + on a phone's Calendar tab at the next hour of the day shown (P03).
/// From All day or an empty part of a day in Month it has no [minute]: it
/// goes on that day with no time unless When is given one.
class WhenForNew extends CalendarWhenFor {
  const WhenForNew(this.day, this.minute, {this.onTitle});
  final DateTime day;
  final int? minute;

  /// Hears the title as it's typed, for where it will land.
  final ValueChanged<String>? onTitle;
}

/// The one door from the calendar to When, under [anchor] on a computer.
/// A phone passes no anchor: there When is time-plan P1's sheet, from a
/// task's or a note's Details, a row of To plan, and + on Calendar.
typedef CalendarWhen =
    Future<void> Function(
      BuildContext context,
      CalendarWhenFor request, {
      Rect? anchor,
    });

/// The calendar's When: a task's or a note's time set, changed or removed
/// through [times], and an empty hour's task or note made through [add]
/// ([addChosen]), on [now]'s clock. A note the free plan has no room for
/// goes to [noteLimit], which says so as New note does.
CalendarWhen calendarWhen({
  required CalendarTimes times,
  required Future<({String? id, NotAdded? why})> Function(WhenChoice choice)
  add,
  required VoidCallback noteLimit,
  required DateTime Function() now,
}) => (context, request, {anchor}) {
  CalendarTime timeOf(WhenChoice choice) =>
      (day: choice.day, minute: choice.minute!, alert: choice.alert);
  final overlay = Overlay.of(context, rootOverlay: true);
  void full() => Toast.showOn(overlay, noteDayCapMessage, isError: true);
  switch (request) {
    case WhenForTask(:final task):
      return editTime(
        context,
        kind: WhenFor.task,
        anchor: anchor,
        now: now,
        current: task.time,
        repeat: task.repeat,
        set: (choice) =>
            times.setTaskWhen(task.item, timeOf(choice), choice.repeat),
        clear: () => times.setTask(task.item, null),
        restore: () => times.setTaskWhen(task.item, task.time, task.repeat),
      );
    case WhenForNote(:final note):
      final id = note.note.id;
      return editTime(
        context,
        kind: WhenFor.note,
        anchor: anchor,
        now: now,
        noteDay: note.day,
        current: note.time,
        calendarDraft: switch (note.time) {
          final time? => CalendarDraft(
            title: note.note.name,
            day: time.day,
            minute: time.minute,
            noteName: note.note.name,
            sourceId: id,
          ),
          null => null,
        },
        set: (choice) {
          final saved = times.setNote(id, choice.day, timeOf(choice));
          if (!saved) full();
          return saved;
        },
        clear: () => times.setNote(id, note.day, null),
        restore: () => times.setNote(id, note.day, note.time),
      );
    case WhenForNew(:final day, :final minute, :final onTitle):
      return showWhen(
        context,
        kind: WhenFor.added,
        anchor: anchor,
        now: now,
        opensAt: (day: day, minute: minute),
        onTitle: onTitle,
        onSave: (choice) async {
          switch ((await add(choice)).why) {
            case NotAdded.noteLimit:
              noteLimit();
            case NotAdded.dayLimit:
              full();
            case NotAdded.unavailable || NotAdded.refused || null:
              break;
          }
        },
      );
  }
};
