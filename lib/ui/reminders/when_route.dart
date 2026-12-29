import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../calendar/add_to_calendar.dart';
import '../../core/platform.dart';
import '../../core/toast.dart';
import '../../data/note_days.dart';
import '../../data/notes_store.dart';
import '../../data/task_index.dart';
import '../../data/task_repeat.dart';
import '../calendar/add_to_calendar.dart';
import '../context_menu.dart';
import '../tag_ui.dart' show PopoverAtPoint;
import '../touch_sheet.dart';
import '../tasks/tasks_controller.dart';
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
  ({DateTime day, int? minute})? opensAt,
  DateTime? noteDay,
  VoidCallback? onRemove,
  CalendarDraft? calendarDraft,
  required DateTime Function() now,
  TaskRepeat? repeat,
  bool atRepeat = false,
  ValueChanged<String>? onTitle,
}) {
  final phone = !AppPlatform.hasPointer;
  Widget picker(BuildContext route) {
    final scope = ReminderScope.maybeOf(route);
    void close() => Navigator.of(route).pop();
    return WhenPicker(
      kind: kind,
      now: now,
      current: current,
      opensAt: opensAt,
      noteDay: noteDay,
      phone: phone,
      repeat: repeat,
      atRepeat: atRepeat,
      onTitle: onTitle,
      notice: scope?.notice(leave: close),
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
      onAddToCalendar: calendarDraft == null
          ? null
          : () {
              close();
              if (!context.mounted) return;
              unawaited(addToCalendar(context, calendarDraft, anchor: anchor));
            },
      onCancel: close,
    );
  }

  if (phone) {
    return showTouchSheet<void>(context, builder: picker);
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
///
/// A task's time may repeat, by [repeat]: Never in Repeat stops it, with
/// Undo, and Remove takes the time and the repeat together.
Future<void> editTime(
  BuildContext context, {
  required WhenFor kind,
  required ({DateTime day, int minute, bool alert})? current,
  required bool Function(WhenChoice choice) set,
  required VoidCallback clear,
  required VoidCallback restore,
  DateTime? noteDay,
  Rect? anchor,
  CalendarDraft? calendarDraft,
  required DateTime Function() now,
  TaskRepeat? repeat,
  bool atRepeat = false,
}) {
  final overlay = Overlay.of(context, rootOverlay: true);
  return showWhen(
    context,
    kind: kind,
    anchor: anchor,
    now: now,
    noteDay: noteDay,
    current: current,
    calendarDraft: calendarDraft,
    repeat: repeat,
    atRepeat: atRepeat,
    onSave: (choice) {
      if (!set(choice)) return;
      final rule = choice.repeat;
      if (repeat != null && rule == null) {
        Toast.showOn(
          overlay,
          'Stopped repeating',
          action: 'Undo',
          onAction: restore,
        );
        return;
      }
      if (!choice.alert) return;
      final when = rule != null
          ? '${rule.midSentence} at ${minuteTime(choice.minute!)}'
          : reminderWhen(
              choice.day,
              choice.minute!,
              today: dateOnly(now()),
              midSentence: true,
            );
      Toast.showOn(overlay, 'Reminder set for $when');
    },
    onRemove: current == null
        ? null
        : () => removeTime(
            overlay,
            alert: current.alert,
            repeats: repeat != null,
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
  bool repeats = false,
}) {
  clear();
  Toast.showOn(
    overlay,
    repeats
        ? 'Time and repeat removed'
        : alert
        ? 'Reminder removed'
        : 'Time removed',
    action: 'Undo',
    onAction: restore,
  );
}

/// Why a note can't be given a time, once 20,000 notes have a day.
const noteDayCapMessage =
    "Couldn't give this note a time. 20,000 notes already have a day, "
    'the most Kapy Notes keeps.';

/// What opens When for a note, in its menu and ⌘K, by the time it has:
/// Remind me… with none, Change reminder… with one that reminds, else
/// Change time….
String noteTimeAction(NoteTime? time) => switch (time) {
  null => 'Remind me…',
  NoteTime(alert: true) => 'Change reminder…',
  _ => 'Change time…',
};

/// When for a note: its time on [days]. [noteDay] is the day the note sits
/// on, its own or its last edit's. A note with a time offers Add to
/// calendar under [noteName].
Future<void> editNoteTime(
  BuildContext context, {
  required NoteDayStore days,
  required String noteId,
  required String noteName,
  required DateTime noteDay,
  Rect? anchor,
  required DateTime Function() now,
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
    calendarDraft: time == null
        ? null
        : CalendarDraft(
            title: noteName,
            day: day,
            minute: time.minute,
            noteName: noteName,
            sourceId: noteId,
          ),
    current: time == null
        ? null
        : (day: day, minute: time.minute, alert: time.alert),
    set: (choice) {
      final saved = days.setTime(
        noteId,
        choice.day,
        choice.minute!,
        alert: choice.alert,
      );
      if (!saved) {
        Toast.showOn(overlay, noteDayCapMessage, isError: true);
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

/// Why [addChosen] made nothing.
enum NotAdded {
  /// No title, or nowhere to keep that kind: no tasks or no days.
  unavailable,

  /// The free plan's notes are all used.
  noteLimit,

  /// No more notes may be given a day.
  dayLimit,

  /// The task couldn't be added to its note.
  refused,
}

/// Makes what When chose from an empty hour: a task, added where Tasks adds
/// one, with the time, or a note named by the title, on the day and at the
/// time. Returns the new task's or note's id, or, having made nothing at
/// all, why. A note is made only while [canCreateNote] allows one.
Future<({String? id, NotAdded? why})> addChosen(
  WhenChoice choice, {
  required TasksController? tasks,
  required NotesStore notes,
  required NoteDayStore? days,
  bool Function()? canCreateNote,
}) async {
  const unavailable = (id: null, why: NotAdded.unavailable);
  final title = choice.title?.trim() ?? '';
  if (title.isEmpty) return unavailable;
  switch (choice.kind) {
    case WhenFor.task:
      if (tasks == null) return unavailable;
      final minute = choice.minute;
      final id = await tasks.add(
        title,
        time: minute == null
            ? null
            : TaskTime(choice.day, minute, alert: choice.alert),
        day: minute == null ? choice.day : null,
        repeat: choice.repeat,
      );
      return id == null
          ? (id: null, why: NotAdded.refused)
          : (id: id, why: null);
    case WhenFor.note:
      if (days == null) return unavailable;
      if (!(canCreateNote?.call() ?? true)) {
        return (id: null, why: NotAdded.noteLimit);
      }
      if (days.room == 0) return (id: null, why: NotAdded.dayLimit);
      final note = notes.create(body: title);
      final minute = choice.minute;
      if (!(minute == null
          ? days.setDay(note.id, choice.day)
          : days.setTime(note.id, choice.day, minute, alert: choice.alert))) {
        notes.delete(note.id);
        return (id: null, why: NotAdded.dayLimit);
      }
      return (id: note.id, why: null);
    case WhenFor.added:
      return unavailable;
  }
}
