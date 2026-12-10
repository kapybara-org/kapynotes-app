import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/platform.dart';
import '../../core/toast.dart';
import '../../data/note_days.dart';
import '../context_menu.dart';
import '../tag_ui.dart' show PopoverAtPoint;
import '../touch_sheet.dart';
import 'reminder_scope.dart';
import 'reminder_time.dart';
import 'when_picker.dart';

/// Where [context]'s box sits on screen, for When to open under it.
Rect? globalRectOf(BuildContext context) {
  final box = context.findRenderObject() as RenderBox?;
  if (box == null || !box.hasSize) return null;
  return box.localToGlobal(Offset.zero) & box.size;
}

/// Opens When: on a desktop as a popover under [anchor], on a phone as a
/// sheet. Saving or removing closes it, then calls [onSave] or [onRemove].
/// With Remind me on, saving asks for permission the first time.
Future<void> showWhen(
  BuildContext context, {
  required WhenFor kind,
  required ValueChanged<WhenChoice> onSave,
  Rect? anchor,
  ({DateTime day, int minute, bool alert})? current,
  ({DateTime day, int minute})? opensAt,
  DateTime? noteDay,
  VoidCallback? onRemove,
  DateTime Function()? now,
}) {
  final phone = !AppPlatform.hasPointer;
  Widget picker(BuildContext route) {
    final scope = ReminderScope.maybeOf(route);
    void close() => Navigator.of(route).pop();
    return WhenPicker(
      kind: kind,
      now: now ?? DateTime.now,
      current: current,
      opensAt: opensAt,
      noteDay: noteDay,
      phone: phone,
      notice: scope?.notice(),
      askPermission: () => scope?.askPermission(),
      onSave: (choice) {
        close();
        onSave(choice);
      },
      onRemove: onRemove == null
          ? null
          : () {
              close();
              onRemove();
            },
      onCancel: close,
    );
  }

  if (phone) {
    return showTouchSheet<void>(
      context,
      builder: (route) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(route).bottom),
        child: picker(route),
      ),
    );
  }
  final at = anchor ?? globalRectOf(context);
  return showKapyPopover<void>(
    context: context,
    barrierLabel: 'Close When',
    pageBuilder: (route, _, _) => CustomSingleChildLayout(
      delegate: PopoverAtPoint(
        at == null ? Offset.zero : at.bottomLeft + const Offset(0, 4),
      ),
      child: picker(route),
    ),
  );
}

/// When for a time already shown somewhere: [current] set, changed or
/// removed through [set] and [clear], with the toasts that say so and Undo
/// after a removal, which [restore] answers. [set] returns false when it
/// changed nothing, having said why.
Future<void> editTime(
  BuildContext context, {
  required WhenFor kind,
  required ({DateTime day, int minute, bool alert})? current,
  required bool Function(WhenChoice choice) set,
  required VoidCallback clear,
  required VoidCallback restore,
  DateTime? noteDay,
  Rect? anchor,
  DateTime Function()? now,
}) {
  final clock = now ?? DateTime.now;
  final overlay = Overlay.of(context, rootOverlay: true);
  return showWhen(
    context,
    kind: kind,
    anchor: anchor,
    now: clock,
    noteDay: noteDay,
    current: current,
    onSave: (choice) {
      if (!set(choice) || !choice.alert) return;
      final when = reminderWhen(
        choice.day,
        choice.minute,
        today: dateOnly(clock()),
        midSentence: true,
      );
      Toast.showOn(overlay, 'Reminder set for $when');
    },
    onRemove: current == null
        ? null
        : () => removeTime(
            overlay,
            alert: current.alert,
            clear: clear,
            restore: restore,
          ),
  );
}

/// Takes a time away through [clear], saying so with Undo, which [restore]
/// answers.
void removeTime(
  OverlayState overlay, {
  required bool alert,
  required VoidCallback clear,
  required VoidCallback restore,
}) {
  clear();
  Toast.showOn(
    overlay,
    alert ? 'Reminder removed' : 'Time removed',
    action: 'Undo',
    onAction: restore,
  );
}

/// When for a note: its time on [days]. [noteDay] is the day the note sits
/// on, its own or its last edit's.
Future<void> editNoteTime(
  BuildContext context, {
  required NoteDayStore days,
  required String noteId,
  required DateTime noteDay,
  Rect? anchor,
  DateTime Function()? now,
}) {
  final time = days.timeOf(noteId);
  final day = days.dayOf(noteId) ?? noteDay;
  final overlay = Overlay.of(context, rootOverlay: true);
  return editTime(
    context,
    kind: WhenFor.note,
    anchor: anchor,
    now: now,
    noteDay: noteDay,
    current: time == null
        ? null
        : (day: day, minute: time.minute, alert: time.alert),
    set: (choice) {
      final saved = days.setTime(
        noteId,
        choice.day,
        choice.minute,
        alert: choice.alert,
      );
      if (!saved) {
        Toast.showOn(
          overlay,
          "Couldn't give this note a time. 20,000 notes already have a day, "
          'the most Kapy Notes keeps.',
          isError: true,
        );
      }
      return saved;
    },
    clear: () => days.clearTime(noteId),
    restore: () {
      if (time != null) {
        days.setTime(noteId, day, time.minute, alert: time.alert);
      }
    },
  );
}
