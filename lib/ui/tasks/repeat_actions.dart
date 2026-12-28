import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/toast.dart';
import '../../data/task_board.dart';
import '../../data/task_repeat.dart';
import 'tasks_controller.dart';

/// Ticks or unticks [item] from a box the person used on this device: a
/// row, the Task sheet or panel, the note's line, the Calendar, Space or
/// the menu bar. A repeating task's tick goes through the one tick and says
/// so, "Next: Fri 19 Dec" or, on its last date, "Done. That was the last
/// one.", with Undo. Anything else ticks as it always has.
Future<void> tickTask(
  BuildContext context,
  TasksController tasks,
  TaskItem item, {
  required bool done,
}) async {
  if (!done || tasks.index.byId(item.id)?.repeating == null) {
    await tasks.setDone(item, done: done);
    return;
  }
  final overlay = Overlay.of(context, rootOverlay: true);
  final tick = await tasks.tickRepeat(item);
  if (tick == null || !overlay.mounted) return;
  final next = tick.next;
  Toast.showOn(
    overlay,
    next == null
        ? 'Done. That was the last one.'
        : 'Next: ${firstOnLabel(next)}',
    action: 'Undo',
    onAction: () => unawaited(tasks.undoTick(item, tick)),
  );
}

/// Skips [item]'s date without a tick, saying where it went, with Undo.
void skipTask(BuildContext context, TasksController tasks, TaskItem item) {
  final overlay = Overlay.of(context, rootOverlay: true);
  final skipped = tasks.skip(item);
  if (skipped == null) return;
  Toast.showOn(
    overlay,
    'Skipped to ${firstOnLabel(skipped.to)}',
    action: 'Undo',
    onAction: () => tasks.restorePlace(item, skipped.from),
  );
}
