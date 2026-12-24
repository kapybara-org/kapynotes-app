import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/region_time.dart';
import '../note_day_scope.dart';
import 'reminder_notices.dart';
import 'reminder_scope.dart';
import 'reminder_time.dart';
import 'when_route.dart';

/// A note's time in its info line (D2, P2, F08): a tinted bell chip when it
/// reminds, a plain time chip when it doesn't, opening When on [now], the
/// app's clock. Null for a note with no time. [noteName] is read when When
/// opens, for Add to calendar.
Widget? noteTimeMark(
  BuildContext context, {
  required String noteId,
  required String Function() noteName,
  required DateTime noteDay,
  required bool phone,
  required DateTime Function() now,
}) {
  final days = NoteDayScope.maybeOf(context);
  final time = days?.timeOf(noteId);
  if (days == null || time == null) return null;
  final scope = ReminderScope.maybeOf(context);
  return ValueListenableBuilder<RegionTime>(
    key: const ValueKey('note-time'),
    valueListenable: RegionTime.current,
    builder: (context, _, _) => Builder(
      builder: (mark) => ReminderMark(
        time: minuteTime(time.minute),
        alert: time.alert,
        off: scope?.cantRemind ?? false,
        device: ReminderScope.device,
        phone: phone,
        onTap: () => unawaited(
          editNoteTime(
            mark,
            days: days,
            noteId: noteId,
            noteName: noteName(),
            noteDay: noteDay,
            now: now,
          ),
        ),
      ),
    ),
  );
}
