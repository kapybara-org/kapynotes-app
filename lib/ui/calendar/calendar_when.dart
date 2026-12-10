import 'package:material_ui/material_ui.dart';

import '../../calendar/calendar_agenda.dart';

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

/// Something new on an empty hour of the page, which When names (F08).
class WhenForNew extends CalendarWhenFor {
  const WhenForNew(this.day, this.minute);
  final DateTime day;
  final int minute;
}

/// The one door from the calendar to When, under [anchor].
///
/// TODO(KAPY-116): open When from `kapy116/reminders` once it's on
/// next/calendar: `editTime` with `WhenFor.task` for [WhenForTask],
/// `editNoteTime` for [WhenForNote], and `showWhen` with `WhenFor.added`
/// and `opensAt` for [WhenForNew], saving through CalendarTimes. Until then
/// it does nothing.
typedef CalendarWhen =
    Future<void> Function(
      BuildContext context,
      CalendarWhenFor request, {
      Rect? anchor,
    });

Future<void> openCalendarWhen(
  BuildContext context,
  CalendarWhenFor request, {
  Rect? anchor,
}) async {}
