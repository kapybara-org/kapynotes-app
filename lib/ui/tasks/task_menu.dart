import 'dart:async';

import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../calendar/add_to_calendar.dart';
import '../../core/haptics.dart';
import '../../core/theme.dart';
import '../../core/toast.dart';
import '../../data/task_board.dart';
import '../../data/task_repeat.dart';
import '../calendar/add_to_calendar.dart';
import '../context_menu.dart';
import '../reminders/reminder_notices.dart' show ReminderIcons;
import 'repeat_actions.dart';
import 'task_place.dart';
import 'tasks_controller.dart';

/// One line in a task's menu. [submenu] holds the lines a line opens beside
/// the menu on a computer; a phone's sheet shows them in its group instead.
class TaskMenuChoice {
  const TaskMenuChoice(
    this.label,
    this.icon,
    this.onSelected, {
    this.destructive = false,
    this.submenu,
  }) : onSelectedAt = null;

  /// A line that opens a panel of its own where the menu was asked from. It
  /// gets no anchor from a screen reader's action, which asks from nowhere.
  TaskMenuChoice.opening(
    this.label,
    this.icon,
    void Function(Rect? anchor) open,
  ) : onSelectedAt = open,
      onSelected = (() => open(null)),
      destructive = false,
      submenu = null;

  final String label;
  final KapyIconData icon;
  final VoidCallback onSelected;
  final ValueChanged<Rect>? onSelectedAt;
  final bool destructive;
  final List<TaskMenuChoice>? submenu;
}

/// What the place a task's menu opens in does for the lines only it can
/// answer. A line whose callback is null can't apply there and is left out.
class TaskMenuPlace {
  const TaskMenuPlace({
    required this.phone,
    this.done,
    this.onTick,
    this.openTask,
    this.showNote,
    this.openInNotes,
    this.openInTasks,
    this.edit,
    this.upNext,
    this.doingNow = false,
  });

  final bool phone;

  /// Whether the row it opens on shows the task done: a tick on a day the
  /// Calendar keeps for a repeating task. By default, its line's box.
  final bool? done;

  /// Mark done or Not done, as the place's own box does; null keeps the
  /// shared tick.
  final VoidCallback? onTick;

  /// Open task: its Details beside the list, or in the Calendar's pane.
  final VoidCallback? openTask;

  /// Show note (a phone's Open note): the note, at the task.
  final VoidCallback? showNote;

  /// Open in Notes, on a computer.
  final VoidCallback? openInNotes;

  /// Open in Tasks, from anywhere but the Tasks page.
  final VoidCallback? openInTasks;

  /// Edit: its words changed in place, on a Tasks page row.
  final VoidCallback? edit;

  /// Whether the task is a pick in Up next, so Pick reads Clear pick; by
  /// default, whether it has its dot.
  final bool? upNext;

  /// The Do now card, which leaves out the task's place in the list.
  final bool doingNow;
}

/// The one task menu (KAP-1031), the same lines, words, icons and order
/// wherever a task shows: done or not, where it's opened, when it is, its
/// place in the list, its words, and Delete. A place leaves out only what
/// can't apply there.
List<List<TaskMenuChoice>> taskMenu(
  BuildContext context, {
  required TasksController tasks,
  required TaskItem item,
  required TaskMenuPlace place,
}) {
  final entry = tasks.index.byId(item.id);
  final done = place.done ?? item.line.done;
  final mine = tasks.canEdit(item.note);
  final timed = entry?.time.v != null;
  final onDay = entry?.onDay != null;
  final phone = place.phone;
  final today = dateOnlyOf(tasks.now());
  final tomorrow = DateTime(today.year, today.month, today.day + 1);
  final on = entry?.placedDay;
  // The day a task is on already isn't offered, and a phone's sheet names
  // where each line moves it, as it shows them in its group.
  final moveTo = [
    if (on != today)
      TaskMenuChoice(
        phone ? 'Move to today' : 'Today',
        KapyIcons.sunOutlined,
        () => moveTaskToDay(context, tasks, item, today),
      ),
    if (on != tomorrow)
      TaskMenuChoice(
        phone ? 'Move to tomorrow' : 'Tomorrow',
        KapyIcons.sunriseOutlined,
        () => moveTaskToDay(context, tasks, item, tomorrow),
      ),
    TaskMenuChoice(
      phone ? 'Move to another day…' : 'Another day…',
      KapyIcons.calendarDateOutlined,
      () => unawaited(chooseTaskDay(context, tasks, item, sheet: phone)),
    ),
  ];
  final draft = _draft(item, entry?.time.v?.minute, entry?.placedDay);
  return [
    [
      if (mine && (place.onTick != null || place.done == null))
        TaskMenuChoice(
          done ? 'Not done' : 'Mark done',
          done ? KapyIcons.circleOutlined : KapyIcons.checkCircleRounded,
          place.onTick ??
              () {
                done ? Haptics.unticked() : Haptics.ticked();
                unawaited(tickTask(context, tasks, item, done: !done));
              },
        ),
      if (mine && !done && entry?.skipTo(tasks.now()) != null)
        TaskMenuChoice(
          'Skip',
          ReminderIcons.repeat,
          () => skipTask(context, tasks, item),
        ),
    ],
    [
      // A tap opens the task on a phone, so its menu leaves this out.
      if (place.openTask case final open? when !phone)
        TaskMenuChoice('Open task', KapyIcons.descriptionOutlined, open),
      if (place.showNote case final show? when !tasks.read().isHome(item))
        TaskMenuChoice(
          phone ? 'Open note' : 'Show note',
          KapyIcons.noteOutlined,
          show,
        ),
      if (place.openInNotes case final open?
          when !phone && !tasks.read().isHome(item))
        TaskMenuChoice('Open in Notes', KapyIcons.openExternalRounded, open),
      if (place.openInTasks case final open?)
        TaskMenuChoice('Open in Tasks', KapyIcons.checklistRounded, open),
    ],
    if (mine && !done)
      [
        TaskMenuChoice.opening(
          timed ? 'Change time…' : 'Add a time…',
          KapyIcons.scheduleRounded,
          (anchor) =>
              unawaited(editTaskWhen(context, tasks, item, anchor: anchor)),
        ),
        if (phone)
          ...moveTo
        else
          TaskMenuChoice(
            'Move to',
            KapyIcons.calendarOutlined,
            () {},
            submenu: moveTo,
          ),
        TaskMenuChoice.opening(
          'Repeat…',
          ReminderIcons.repeat,
          (anchor) => unawaited(
            editTaskWhen(context, tasks, item, atRepeat: true, anchor: anchor),
          ),
        ),
        if (timed)
          TaskMenuChoice(
            'Remove time',
            KapyIcons.calendarRemoveOutlined,
            () => removeTaskTime(context, tasks, item),
          ),
        if (timed || onDay)
          TaskMenuChoice(
            'Remove from calendar',
            KapyIcons.calendarOffOutlined,
            () => removeTaskFromCalendar(context, tasks, item),
          ),
      ],
    if (!done && !place.doingNow)
      [
        TaskMenuChoice(
          'Do now',
          KapyIcons.playRounded,
          () => tasks.makeDoNow(item),
        ),
        if (place.upNext ?? entry?.dot.v ?? false)
          TaskMenuChoice(
            'Clear pick',
            KapyIcons.removeRounded,
            () => tasks.takeOutOfUpNext(item),
          )
        else
          TaskMenuChoice('Pick', KapyIcons.addRounded, () => tasks.dot(item)),
        TaskMenuChoice(
          'Move to the end',
          KapyIcons.forwardRounded,
          () => tasks.moveToEnd(item),
        ),
      ],
    [
      if (place.edit case final edit? when mine && !phone)
        TaskMenuChoice('Edit', KapyIcons.editOutlined, edit),
      TaskMenuChoice('Copy text', KapyIcons.copyRounded, () {
        unawaited(Clipboard.setData(ClipboardData(text: item.words)));
        Toast.show(context, 'Copied');
      }),
      if (draft != null && !done)
        TaskMenuChoice(
          copyToCalendarLabel,
          KapyIcons.calendarAddOutlined,
          () => unawaited(addToCalendar(context, draft)),
        ),
    ],
    [
      TaskMenuChoice(
        mine ? 'Delete' : 'Remove from my list',
        KapyIcons.deleteOutlined,
        () => unawaited(deleteTask(context, tasks, item)),
        destructive: true,
      ),
    ],
  ];
}

/// [menu]'s lines as a screen reader's actions on the task, each of a
/// submenu's lines named with the line that opens it: "Move to Today".
Map<CustomSemanticsAction, VoidCallback> taskMenuSemantics(
  List<List<TaskMenuChoice>> menu,
) => {
  for (final choice in menu.expand((group) => group))
    if (choice.submenu case final sub?)
      for (final line in sub)
        CustomSemanticsAction(label: '${choice.label} ${line.label}'):
            line.onSelected
    else
      CustomSemanticsAction(label: choice.label): choice.onSelected,
};

/// What Copy to another calendar… hands over: the task on its day, at its
/// minute where it has one.
CalendarDraft? _draft(TaskItem item, int? minute, DateTime? day) => day == null
    ? null
    : CalendarDraft(
        title: item.words,
        day: day,
        minute: minute,
        noteName: item.note.name,
        sourceId: item.id,
      );

/// Opens [menu] for [item]: at [position] with a pointer, Move to's days
/// beside it; as a sheet on a phone. Its groups are set off by a rule. It
/// takes the keyboard as a note's menu does, so esc closes it and never
/// reaches the page beneath.
Future<void> showTaskMenu(
  BuildContext context,
  Offset position,
  TaskItem item,
  List<List<TaskMenuChoice>> menu, {
  required bool phone,
}) async {
  final lines = {
    for (final choice in menu.expand((group) => group)) choice.label: choice,
  };
  if (lines.isEmpty) return;
  final shown = _kapyMenu(menu);
  String key(String value) => 'task-menu-$value';
  if (phone) {
    final choice = await showKapyMenuSheet(
      context,
      shown,
      title: item.words,
      key: key,
      useRootNavigator: true,
      rowHeight: 44,
    );
    if (choice != null) lines[choice]?.onSelected();
    return;
  }
  final choice = await showKapyContextMenu<String>(
    context: context,
    useRootNavigator: true,
    globalPosition: position,
    minWidth: KapyContextMenuSurface.rowMenuWidth,
    items: kapyMenuItems(shown, key: key),
    submenus: {
      for (final line in lines.values)
        if (line.submenu != null) line.label,
    },
    onSubmenu: (value, beside) async {
      final sub = lines[value]?.submenu;
      if (sub == null || !context.mounted) return true;
      final picked = await showKapyContextMenu<String>(
        context: context,
        useRootNavigator: true,
        globalPosition: beside.corner.x > 0
            ? beside.bounds.topLeft
            : beside.bounds.topRight,
        minWidth: 180,
        items: kapyMenuItems(
          _kapyMenu([sub]),
          key: (value) => 'task-menu-$value',
        ),
      );
      if (picked == null) return false;
      for (final line in sub) {
        if (line.label == picked) line.onSelected();
      }
      return true;
    },
  );
  final line = choice == null ? null : lines[choice];
  if (line == null || line.submenu != null) return;
  if (line.onSelectedAt case final open?) {
    open(position & Size.zero);
  } else {
    line.onSelected();
  }
}

KapyMenu _kapyMenu(List<List<TaskMenuChoice>> menu) => (
  heading: null,
  groups: [
    for (final group in menu)
      [
        for (final choice in group)
          KapyMenuAction(
            value: choice.label,
            label: choice.label,
            icon: choice.icon,
            destructive: choice.destructive,
            submenu: choice.submenu != null,
          ),
      ],
  ],
);
