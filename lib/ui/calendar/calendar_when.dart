import 'package:material_ui/material_ui.dart';

import '../../calendar/calendar_agenda.dart';
import '../../calendar/calendar_times.dart';
import '../../core/toast.dart';
import '../reminders/reminder_time.dart';
import '../reminders/when_picker.dart' show WhenFor;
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
class WhenForNew extends CalendarWhenFor {
  const WhenForNew(this.day, this.minute);
  final DateTime day;
  final int minute;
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

/// Makes something new from When's Add: [title] at [time]. False, having
/// made nothing, when it can't be kept.
typedef CalendarAdd = Future<bool> Function(String title, CalendarTime time);

/// When (F08, P1) for [request]: a task's or a note's time set, changed or
/// removed through [times], or something new added at an empty hour through
/// [add].
Future<void> openCalendarWhen(
  BuildContext context,
  CalendarWhenFor request, {
  required CalendarTimes times,
  required CalendarAdd add,
  Rect? anchor,
  DateTime Function()? now,
}) {
  final clock = now ?? DateTime.now;
  final overlay = Overlay.of(context, rootOverlay: true);
  void say(String words, {bool error = false}) =>
      Toast.showOn(overlay, words, isError: error);
  ({DateTime day, int minute, bool alert})? shown(CalendarTime? time) =>
      time == null
      ? null
      : (day: time.day, minute: time.minute, alert: time.alert);
  switch (request) {
    case WhenForTask(:final task):
      final time = task.time;
      return editTime(
        context,
        kind: WhenFor.task,
        anchor: anchor,
        now: clock,
        current: shown(time),
        set: (choice) => times.setTask(task.item, (
          day: choice.day,
          minute: choice.minute,
          alert: choice.alert,
        )),
        clear: () => times.setTask(task.item, null),
        restore: () => times.setTask(task.item, time),
      );
    case WhenForNote(:final note):
      final time = note.time;
      return editTime(
        context,
        kind: WhenFor.note,
        anchor: anchor,
        now: clock,
        noteDay: note.day,
        current: shown(time),
        set: (choice) {
          final saved = times.setNote(note.note.id, choice.day, (
            day: choice.day,
            minute: choice.minute,
            alert: choice.alert,
          ));
          if (!saved) {
            say(
              "Couldn't give this note a time. 20,000 notes already have a "
              'day, the most Kapy Notes keeps.',
              error: true,
            );
          }
          return saved;
        },
        clear: () => times.setNote(note.note.id, note.day, null),
        restore: () => times.setNote(note.note.id, note.day, time),
      );
    case WhenForNew(:final day, :final minute):
      return showWhen(
        context,
        kind: WhenFor.added,
        anchor: anchor,
        now: clock,
        opensAt: (day: dateOnly(day), minute: minute),
        onSave: (choice) async {
          final title = choice.title?.trim() ?? '';
          if (title.isEmpty) return;
          final added = await add(title, (
            day: choice.day,
            minute: choice.minute,
            alert: choice.alert,
          ));
          if (!added) {
            say("Couldn't add it here.", error: true);
          } else if (choice.alert) {
            final when = reminderWhen(
              choice.day,
              choice.minute,
              today: dateOnly(clock()),
              midSentence: true,
            );
            say('Reminder set for $when');
          }
        },
      );
  }
}
