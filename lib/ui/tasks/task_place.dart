import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/platform.dart';
import '../../core/toast.dart';
import '../../data/task_board.dart';
import '../../data/task_index.dart';
import '../../data/task_repeat.dart';
import '../day_strip.dart' show showDayPicker;
import '../notes_grouping.dart' show firstWeekday;
import '../reminders/when_picker.dart' show WhenFor;
import '../reminders/when_route.dart';
import 'tasks_controller.dart';

/// The last change to a task that can still be taken back: what its
/// toast's Undo does, and ⌘Z (Ctrl+Z) where a page takes it, while that
/// toast shows. A newer change takes its place.
class TaskUndo {
  const TaskUndo._();

  static VoidCallback? _last;
  static int _generation = 0;

  /// Whether ⌘Z has something to take back.
  static bool get pending => _last != null;

  /// Shows [message] with Undo, which runs [undo] once, as does ⌘Z while
  /// the toast is there. With no overlay to show it on, nothing is offered,
  /// and the change before it can't be taken back past this one either.
  /// [onGone] runs once the toast goes without its Undo, or at once when
  /// nothing is offered; [lifetime] is how long it stays, and [note] a
  /// quieter line under [message].
  static void offer(
    OverlayState? overlay,
    String message,
    VoidCallback undo, {
    Duration? lifetime,
    FutureOr<void> Function()? onGone,
    String? note,
  }) {
    final generation = ++_generation;
    if (overlay == null || !overlay.mounted) {
      _last = null;
      final gone = onGone?.call();
      if (gone is Future<void>) unawaited(gone);
      return;
    }
    var used = false;
    void once() {
      if (used) return;
      used = true;
      if (_generation == generation) _last = null;
      undo();
    }

    _last = once;
    Toast.showOn(
      overlay,
      message,
      action: 'Undo',
      onAction: once,
      lifetime: lifetime,
      note: note,
      onGone: () async {
        if (_generation == generation) _last = null;
        await onGone?.call();
      },
    );
  }

  /// Takes the last change back, as its Undo would. False with none.
  static bool undo() {
    final last = _last;
    if (last == null) return false;
    last();
    return true;
  }

  /// Whether [event] is ⌘Z on a Mac, or Ctrl+Z elsewhere, without Shift.
  static bool isUndoKey(KeyEvent event) {
    if (event is! KeyDownEvent || event.logicalKey != LogicalKeyboardKey.keyZ) {
      return false;
    }
    final keys = HardwareKeyboard.instance;
    if (keys.isShiftPressed || keys.isAltPressed) return false;
    return AppPlatform.isMacOS ? keys.isMetaPressed : keys.isControlPressed;
  }

  @visibleForTesting
  static void debugReset() {
    _last = null;
    _generation++;
  }
}

/// Changes where [item] sits on the calendar through [change], then offers
/// [message] with Undo, which puts back its time, day and repeat as they
/// were. Nothing happens in a note shared to view only.
void placeTask(
  BuildContext context,
  TasksController tasks,
  TaskItem item, {
  required String message,
  required void Function() change,
}) {
  if (!tasks.canEdit(item.note)) return;
  final before = tasks.placeOf(item);
  if (before == null) return;
  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  change();
  TaskUndo.offer(overlay, message, () => tasks.restorePlace(item, before));
}

/// Remove time: [item] keeps its day, without an hour, in All day. A time
/// that reminded says its reminder went with it.
void removeTaskTime(
  BuildContext context,
  TasksController tasks,
  TaskItem item,
) => placeTask(
  context,
  tasks,
  item,
  message: tasks.index.byId(item.id)?.time.v?.alert ?? false
      ? 'Reminder removed'
      : 'Time removed',
  change: () => tasks.removeTime(item),
);

/// Remove from calendar: [item] loses its day too, and waits in To plan.
void removeTaskFromCalendar(
  BuildContext context,
  TasksController tasks,
  TaskItem item,
) => placeTask(
  context,
  tasks,
  item,
  message: 'Removed from the calendar',
  change: () => tasks.setDay(item, null),
);

/// Move to [day]: [item] keeps its hour where it has one.
void moveTaskToDay(
  BuildContext context,
  TasksController tasks,
  TaskItem item,
  DateTime day,
) {
  final today = dateOnlyOf(tasks.now());
  final date = dateOnlyOf(day);
  final words = switch (date.difference(today).inDays) {
    0 => 'Today',
    1 => 'Tomorrow',
    _ => firstOnLabel(date),
  };
  placeTask(
    context,
    tasks,
    item,
    message: 'Moved to $words',
    change: () => tasks.moveToDay(item, date),
  );
}

/// What dropping [item] on a day's All day, or on To plan with a null
/// [day], does: on its own day it keeps the day and loses the hour (Remove
/// time); on another it goes there without an hour; on To plan it leaves
/// the calendar. With Undo.
void putTaskOnDay(
  BuildContext context,
  TasksController tasks,
  TaskItem item,
  DateTime? day,
) {
  if (day == null) {
    return placeTask(
      context,
      tasks,
      item,
      message: 'Moved to To plan',
      change: () => tasks.setDay(item, null),
    );
  }
  final date = dateOnlyOf(day);
  final entry = tasks.index.byId(item.id);
  if (entry?.placedDay == date) {
    if (entry?.time.v != null) removeTaskTime(context, tasks, item);
    return;
  }
  final today = dateOnlyOf(tasks.now());
  final words = switch (date.difference(today).inDays) {
    0 => 'Today',
    1 => 'Tomorrow',
    _ => firstOnLabel(date),
  };
  placeTask(
    context,
    tasks,
    item,
    message: 'Moved to $words',
    change: () => tasks.setDay(item, date),
  );
}

/// Another day…: a month to pick from, then Move to that day.
Future<void> chooseTaskDay(
  BuildContext context,
  TasksController tasks,
  TaskItem item, {
  bool sheet = false,
}) async {
  final today = dateOnlyOf(tasks.now());
  final picked = await showDayPicker(
    context,
    today: today,
    filled: tasks.index.byId(item.id)?.placedDay ?? today,
    firstWeekday: firstWeekday(context),
    sheet: sheet,
  );
  if (picked == null || !context.mounted) return;
  moveTaskToDay(context, tasks, item, picked);
}

/// When for [item], at Repeat with [atRepeat]: a time picked keeps its
/// day, a repeat its rule. Undo puts back what it had.
Future<void> editTaskWhen(
  BuildContext context,
  TasksController tasks,
  TaskItem item, {
  bool atRepeat = false,
  Rect? anchor,
}) {
  final entry = tasks.index.byId(item.id);
  final time = entry?.time.v;
  final day = entry?.onDay;
  final rule = entry?.repeating;
  final before = tasks.placeOf(item);
  return editTime(
    context,
    kind: WhenFor.task,
    now: tasks.now,
    anchor: anchor,
    current: time != null
        ? (day: time.day, minute: time.minute, alert: time.alert)
        : null,
    noteDay: day,
    repeat: rule,
    atRepeat: atRepeat,
    set: (choice) {
      tasks.setWhen(
        item,
        TaskTime(choice.day, choice.minute!, alert: choice.alert),
        repeat: choice.repeat,
      );
      return true;
    },
    clear: () => tasks.removeTime(item),
    restore: () {
      if (before != null) tasks.restorePlace(item, before);
    },
  );
}

/// Delete: the line comes out of its note, or, from a note shared to view
/// only, the task leaves this person's list and the line stays. Undo in the
/// toast and on ⌘Z.
Future<void> deleteTask(
  BuildContext context,
  TasksController tasks,
  TaskItem item,
) async {
  final mine = tasks.canEdit(item.note);
  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  final undo = await tasks.remove(item);
  if (undo == null) return;
  TaskUndo.offer(
    overlay,
    mine ? 'Task deleted' : 'Removed from your list',
    () => unawaited(undo()),
  );
}
