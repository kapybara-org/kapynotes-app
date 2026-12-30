import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../calendar/calendar_agenda.dart';
import '../../calendar/calendar_region.dart';
import '../../calendar/calendar_source.dart';
import '../../calendar/calendar_times.dart' show calendarTimeStart;
import '../../core/platform.dart';
import '../../core/theme.dart';
import '../../core/toast.dart';
import '../../data/note.dart';
import '../../data/task_board.dart';
import '../../data/task_folds.dart';
import '../../data/task_index.dart' show TaskTime;
import '../../data/task_repeat.dart';
import '../notes_list.dart' show NoteListRowFace;
import '../reminders/when_picker.dart' show WhenFor;
import '../reminders/when_route.dart';
import '../tasks/task_composer.dart';
import '../tasks/task_marks.dart';
import '../tasks/tasks_controller.dart';
import 'calendar_memory.dart';
import 'calendar_page.dart';
import 'calendar_parts.dart';

/// What the Calendar's sidebar lists of the tasks, from the Tasks page's
/// own controller, so both pages read the same live tasks.
class CalendarSidebarTasks {
  const CalendarSidebarTasks({
    required this.controller,
    required this.today,
    required this.labelOf,
    this.folds,
    this.onNoteMenu,
  });

  final TasksController controller;

  /// Tasks' own Today, the same list and count as the Tasks page's.
  final List<TaskItem> today;

  /// A note's name as Tasks writes it.
  final String Function(Note note) labelOf;

  /// Which groups are folded, on this device only.
  final TaskFolds? folds;

  /// A group's note menu, as Tasks' From notes rows have it.
  final void Function(BuildContext context, Note note, Offset at)? onNoteMenu;
}

/// The Calendar page's sidebar (KAP-1067): the small month, Connect a
/// calendar under it while none is connected, then Today, To plan and
/// Done, Add a task…, and the chosen list's tasks grouped under their
/// notes, scrolling on their own. While Day shows another day, the first
/// list is that day's and takes its name (KAP-1104). Which calendars show is chosen in
/// Settings, Calendars.
class CalendarSidebar extends StatefulWidget {
  const CalendarSidebar({
    super.key,
    required this.memory,
    required this.source,
    required this.agenda,
    required this.actions,
    required this.now,
    required this.windowBar,
    this.tasks,
  });

  final CalendarMemory memory;
  final CalendarSource? source;
  final CalendarAgenda agenda;
  final CalendarActions actions;
  final DateTime Function() now;

  /// The list's bar: the page's name, and the way to hide the sidebar.
  final Widget windowBar;

  /// The tasks, where this build has Tasks; without them the sidebar lists
  /// the agenda's To plan alone, with no Add.
  final CalendarSidebarTasks? tasks;

  @override
  State<CalendarSidebar> createState() => _CalendarSidebarState();
}

class _CalendarSidebarState extends State<CalendarSidebar> {
  final _top = GlobalKey();

  /// The height the parts over the groups took last, to tell whether the
  /// groups still have room to scroll under them.
  double? _topHeight;

  /// How many rows the groups keep at least before the whole sidebar
  /// scrolls instead.
  static const int _leastRows = 3;

  /// The task just added from Add a task… that the list shows: its row
  /// takes the wash Tasks gives a new row, and comes into view.
  String? _washId;
  final _washKey = GlobalKey();

  /// Ends the wash once it has faded, so a row built again later, as a
  /// fold or another list brings it back, doesn't wash a second time.
  Timer? _washEnd;

  @override
  void dispose() {
    _washEnd?.cancel();
    super.dispose();
  }

  void _added(String id) {
    setState(() => _washId = id);
    _washEnd?.cancel();
    _washEnd = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _washId = null);
    });
    _reveal();
  }

  /// Brings the row just added into view after the next frame, in whichever
  /// scroll then holds it: the list's own, or the whole sidebar's once Add
  /// a task… has grown the parts over the list.
  void _reveal() {
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      for (final policy in [
        ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
        ScrollPositionAlignmentPolicy.keepVisibleAtStart,
      ]) {
        final row = _washKey.currentContext;
        if (!mounted || row == null || !row.mounted) return;
        await Scrollable.ensureVisible(
          row,
          alignmentPolicy: policy,
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOut,
        );
      }
    });
  }

  void _measure() {
    if (!mounted) return;
    final height = _top.currentContext?.size?.height;
    if (height != null && height != _topHeight) {
      setState(() => _topHeight = height);
      if (_washId != null) _reveal();
    }
  }

  @override
  Widget build(BuildContext context) {
    final source = widget.source;
    final today = dateOf(widget.now());
    WidgetsBinding.instance.addPostFrameCallback((_) => _measure());
    final top = Column(
      key: _top,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: _Grid.underTitle),
        _SmallMonth(memory: widget.memory, today: today),
        if (source == null)
          _Connect(onConnect: widget.actions.connect)
        else
          ListenableBuilder(
            listenable: source,
            builder: (context, _) => calendarConnected(source)
                ? const SizedBox.shrink()
                : _Connect(onConnect: widget.actions.connect),
          ),
        const SizedBox(height: _Grid.monthToTabs),
        ListenableBuilder(
          listenable: widget.memory,
          builder: (context, _) => _Tabs(
            memory: widget.memory,
            otherDay: _otherDay(widget.memory, today),
            counts: {
              for (final list in CalendarTaskList.values)
                list: _items(list, today).length,
            },
          ),
        ),
        if (widget.tasks case final tasks?) ...[
          const SizedBox(height: _Grid.tabsToField),
          _AddTask(
            tasks: tasks,
            memory: widget.memory,
            today: today,
            onAdded: _added,
          ),
        ],
        const SizedBox(height: _Grid.fieldToList),
      ],
    );
    return SafeArea(
      right: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          widget.windowBar,
          Expanded(
            child: _DropToPlan(
              actions: widget.actions,
              child: LayoutBuilder(
                builder: (context, box) {
                  final row = _Grid.rowIn(context);
                  // Until the parts over the groups are measured, the
                  // whole sidebar scrolls, so a short window never
                  // overflows on its first frame.
                  final roomy =
                      _topHeight != null &&
                      box.maxHeight - _topHeight! >= _leastRows * row;
                  final groups = ListenableBuilder(
                    listenable: widget.memory,
                    builder: (context, _) => _Groups(
                      key: ValueKey(
                        'calendar-groups-${widget.memory.taskList.name}',
                      ),
                      list: widget.memory.taskList,
                      otherDay: _otherDay(widget.memory, today),
                      tasks: _items(widget.memory.taskList, today),
                      board: widget.tasks?.controller.read(),
                      sidebar: widget,
                      today: today,
                      scrolls: roomy,
                      washId: _washId,
                      washKey: _washKey,
                    ),
                  );
                  if (roomy) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          child: top,
                        ),
                        Expanded(child: groups),
                      ],
                    );
                  }
                  // Too low for the groups to scroll under the rest: the
                  // whole sidebar scrolls, so everything stays in reach.
                  return SingleChildScrollView(
                    key: const ValueKey('calendar-sidebar-scrolls'),
                    padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [top, groups],
                    ),
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// The tasks [list] holds, as the calendar knows them: Today is Tasks'
  /// own, or another day's open tasks as Day lists them, To plan the
  /// agenda's, Done Tasks' own.
  List<AgendaTask> _items(CalendarTaskList list, DateTime today) {
    final agenda = widget.agenda;
    final tasks = widget.tasks;
    AgendaTask of(TaskItem item) =>
        agenda.task(item.id) ??
        AgendaTask(item, time: null, done: item.line.done);
    final day = _otherDay(widget.memory, today);
    return switch (list) {
      CalendarTaskList.today when day != null => [
        for (final task in [
          ...agenda.allDayOn(day),
          ...agenda.timedTasksOn(day),
        ])
          if (!task.done) task,
      ],
      CalendarTaskList.today => [
        for (final item in tasks?.today ?? const <TaskItem>[]) of(item),
      ],
      CalendarTaskList.toPlan => agenda.toPlan(today),
      CalendarTaskList.done => [
        for (final item in tasks?.controller.read().done ?? const <TaskItem>[])
          of(item),
      ],
    };
  }
}

/// The sidebar's one grid (KAP-1094). The tabs' pill, the lit week, Add a
/// task… and a row under the pointer share the column's two edges; what
/// is read or pressed inside them starts [inner] in from the left, and
/// counts and times end [inner] in from the right. In the list, a note's
/// mark and a task's box share the [mark] column, and its name and the
/// task's words start [text] in.
abstract final class _Grid {
  /// From the column's edge to the words inside it, as the page's title
  /// sits over them.
  static const double inner = 10;

  /// Where a note's fold chevron starts, so its stroke meets [inner].
  static const double chevronAt = 7;
  static const double chevron = 14;

  /// The column a note's mark and a task's box are centred in.
  static const double markAt = chevronAt + chevron + 4;
  static const double mark = 20;

  /// Where a note's name and a task's words start.
  static const double text = markAt + mark + 6;

  /// The line a task's words sit on, and one row's height beside a
  /// pointer and for touch.
  static const double line = 20;
  static double get row => AppPlatform.hasPointer ? 36 : 44;

  /// From the page's title to the month's name.
  static const double underTitle = AppSpace.s12;

  /// From the month's name to the weekday letters, and from the letters
  /// to the first week.
  static const double underMonthName = AppSpace.s12;
  static const double underLetters = AppSpace.s8;

  /// A day's cell in the small month, and the air between two weeks.
  static const double day = 28;
  static const double betweenWeeks = 6;

  /// From the month to the tabs: the sidebar's widest gap, so the month
  /// and the list read as two parts. Connect a calendar, under the month
  /// while none is, sits [tabsToField] under it.
  static const double monthToTabs = 28;

  /// From the tabs to Add a task…, and from Add a task… to the list.
  static const double tabsToField = AppSpace.s16;
  static const double fieldToList = AppSpace.s20;

  /// Between two notes' groups: more than a row's own air, so a note's
  /// first task sits closer to its name than to the group before.
  static const double group = AppSpace.s16;

  /// [row] at the reader's text size.
  static double rowIn(BuildContext context) =>
      MediaQuery.textScalerOf(context).scale(row);
}

/// The day the first list is for, while it isn't today: the one Day shows.
/// Week and Month show no one day, so the list stays Today.
DateTime? _otherDay(CalendarMemory memory, DateTime today) =>
    memory.view == CalendarView.day && !sameDay(memory.day, today)
    ? memory.day
    : null;

/// Today, To plan and Done, one group of tabs, each with its count. While
/// one has the keyboard, ← and → move between them, not the days.
class _Tabs extends StatelessWidget {
  const _Tabs({
    required this.memory,
    required this.otherDay,
    required this.counts,
  });

  final CalendarMemory memory;

  /// Names the first tab, "Fri 1", while it isn't today.
  final DateTime? otherDay;
  final Map<CalendarTaskList, int> counts;

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final by = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowLeft => -1,
      LogicalKeyboardKey.arrowRight => 1,
      _ => 0,
    };
    if (by == 0) return KeyEventResult.ignored;
    const lists = CalendarTaskList.values;
    final at = (memory.taskList.index + by).clamp(0, lists.length - 1);
    if (at != memory.taskList.index) {
      memory.showTaskList(lists[at]);
      FocusManager.instance.primaryFocus?.focusInDirection(
        by < 0 ? TraversalDirection.left : TraversalDirection.right,
      );
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: _onKey,
      child: Wrap(
        spacing: AppSpace.s2,
        runSpacing: AppSpace.s2,
        children: [
          for (final list in CalendarTaskList.values)
            Builder(
              builder: (context) {
                final selected = memory.taskList == list;
                final count = counts[list] ?? 0;
                final label = switch (otherDay) {
                  final day? when list == CalendarTaskList.today =>
                    '${shortWeekday(day)} ${day.day}',
                  _ => list.label,
                };
                return Semantics(
                  selected: selected,
                  inMutuallyExclusiveGroup: true,
                  child: CalendarTap(
                    key: ValueKey('calendar-list-${list.name}'),
                    label: '$label, $count ${count == 1 ? 'task' : 'tasks'}',
                    radius: AppRadii.pill,
                    hoverColor: palette.desk.hover,
                    onTap: () => memory.showTaskList(list),
                    child: Container(
                      constraints: const BoxConstraints(minHeight: 32),
                      padding: const EdgeInsets.symmetric(
                        horizontal: _Grid.inner,
                      ),
                      decoration: BoxDecoration(
                        color: selected ? palette.desk.selected : null,
                        borderRadius: BorderRadius.circular(AppRadii.pill),
                      ),
                      child: Center(
                        widthFactor: 1,
                        heightFactor: 1,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.baseline,
                          textBaseline: TextBaseline.alphabetic,
                          spacing: 6,
                          children: [
                            Text(
                              label,
                              style: TextRole.control.inColor(
                                selected
                                    ? palette.textPrimary
                                    : palette.textSecondary,
                                weight: selected
                                    ? AppWeight.medium
                                    : AppWeight.regular,
                                touch: false,
                              ),
                            ),
                            Text(
                              '$count',
                              style: TextRole.meta.inColor(
                                selected
                                    ? palette.textSecondary
                                    : palette.desk.count,
                                touch: false,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
        ],
      ),
    );
  }
}

/// Where a task dropped takes its date off: back to To plan, with Undo.
class _DropToPlan extends StatelessWidget {
  const _DropToPlan({required this.actions, required this.child});

  final CalendarActions actions;
  final Widget child;

  @override
  Widget build(BuildContext context) => DragTarget<CalendarDrag>(
    key: const ValueKey('calendar-to-plan'),
    onWillAcceptWithDetails: (details) => switch (details.data) {
      TaskDrag(:final task) =>
        actions.taskOnDay != null && task.placedDay != null,
      _ => false,
    },
    onAcceptWithDetails: (details) => switch (details.data) {
      TaskDrag(:final task) => actions.taskOnDay?.call(context, task, null),
      _ => null,
    },
    builder: (context, candidates, _) => DecoratedBox(
      decoration: BoxDecoration(
        color: candidates.isEmpty
            ? null
            : context.palette.desk.hover.withAlpha(0xB3),
      ),
      child: child,
    ),
  );
}

/// One group: a note and the chosen list's tasks in it, in their order.
/// [note] is null for No note, Tasks' home note.
typedef _Group = ({Note? note, String noteId, List<AgendaTask> tasks});

/// The chosen list's tasks under their notes: the notes in the order their
/// first task comes, No note last, each with a chevron that folds it.
class _Groups extends StatefulWidget {
  const _Groups({
    super.key,
    required this.list,
    required this.otherDay,
    required this.tasks,
    required this.board,
    required this.sidebar,
    required this.today,
    required this.scrolls,
    this.washId,
    this.washKey,
  });

  /// The row just added, and the key it is found by to bring it into view.
  final String? washId;
  final GlobalKey? washKey;

  final CalendarTaskList list;

  /// The day the first list is for, while it isn't today.
  final DateTime? otherDay;
  final List<AgendaTask> tasks;
  final TaskBoard? board;
  final CalendarSidebar sidebar;
  final DateTime today;

  /// Whether the groups scroll on their own under the sidebar's other
  /// parts, or are laid out whole in the sidebar's one scroll.
  final bool scrolls;

  @override
  State<_Groups> createState() => _GroupsState();
}

class _GroupsState extends State<_Groups> {
  /// What a fold is kept under, beside the note: the list it was made in.
  String get _anchor => 'calendar-${widget.list.name}';

  bool _folded(String noteId) =>
      widget.sidebar.tasks?.folds?.isFolded(noteId, _anchor, done: false) ??
      false;

  void _fold(String noteId) {
    final folds = widget.sidebar.tasks?.folds;
    if (folds == null) return;
    setState(() => folds.setFolded(noteId, _anchor, folded: !_folded(noteId)));
  }

  List<_Group> get _groups {
    final home = widget.board?.home?.id;
    final byNote = <String, _Group>{};
    for (final task in widget.tasks) {
      final id = task.note.id;
      (byNote[id] ??= (
        note: id == home ? null : task.note,
        noteId: id,
        tasks: <AgendaTask>[],
      )).tasks.add(task);
    }
    return [
      for (final group in byNote.values)
        if (group.noteId != home) group,
      ?byNote[home],
    ];
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final groups = _groups;
    if (groups.isEmpty) {
      // On the rows' inner edge, where the list scrolls on its own and
      // where it is laid out in the sidebar's one scroll.
      final side = (widget.scrolls ? AppSpace.s8 : 0) + _Grid.inner;
      return Align(
        alignment: AlignmentDirectional.topStart,
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: _Grid.rowIn(context)),
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            heightFactor: 1,
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: side),
              child: Text(
                switch (widget.list) {
                  CalendarTaskList.today => switch (widget.otherDay) {
                    final day? => 'No tasks for ${longDate(day)}',
                    null => 'No tasks for today',
                  },
                  CalendarTaskList.toPlan => 'Nothing to plan',
                  CalendarTaskList.done => 'No finished tasks',
                },
                key: const ValueKey('calendar-list-empty'),
                style: TextRole.secondary.inColor(
                  palette.textTertiary,
                  touch: false,
                ),
              ),
            ),
          ),
        ),
      );
    }
    final children = [
      for (final (index, group) in groups.indexed) ...[
        if (index > 0) const SizedBox(height: _Grid.group),
        _GroupHead(
          group: group,
          board: widget.board,
          folded: _folded(group.noteId),
          labelOf: widget.sidebar.tasks?.labelOf,
          onFold: () => _fold(group.noteId),
          onMenu: switch ((group.note, widget.sidebar.tasks?.onNoteMenu)) {
            (final note?, final menu?) => (at) => menu(context, note, at),
            _ => null,
          },
        ),
        if (!_folded(group.noteId))
          for (final task in group.tasks)
            _TaskRow(
              key: task.id == widget.washId
                  ? widget.washKey
                  : ValueKey('calendar-side-row-${task.id}'),
              wash: task.id == widget.washId,
              task: task,
              sidebar: widget.sidebar,
              today: widget.today,
              toPlan: widget.list == CalendarTaskList.toPlan,
              dayNamed:
                  widget.list == CalendarTaskList.today &&
                  widget.otherDay != null,
            ),
      ],
    ];
    if (!widget.scrolls) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      );
    }
    // Today's rows are all laid out, so a task just added there can be
    // brought into view wherever its note puts it.
    if (widget.list == CalendarTaskList.today) {
      return SingleChildScrollView(
        key: const ValueKey('calendar-groups-scroll'),
        padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        ),
      );
    }
    return ListView(
      key: const ValueKey('calendar-groups-scroll'),
      padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
      children: children,
    );
  }
}

/// A group's heading: its chevron, the note's dot or pie, its name and how
/// many of the list's tasks are in it. A press folds it; a right-click
/// opens the note's menu.
class _GroupHead extends StatelessWidget {
  const _GroupHead({
    required this.group,
    required this.board,
    required this.folded,
    required this.labelOf,
    required this.onFold,
    required this.onMenu,
  });

  final _Group group;
  final TaskBoard? board;
  final bool folded;
  final String Function(Note note)? labelOf;
  final VoidCallback onFold;
  final ValueChanged<Offset>? onMenu;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final note = group.note;
    final name = switch (note) {
      null => 'No note',
      final note => switch (labelOf?.call(note) ?? note.name) {
        final name when name.trim().isEmpty => 'Untitled note',
        final name => name,
      },
    };
    final count = group.tasks.length;
    final board = this.board;
    int inNote(List<TaskItem> items) =>
        items.where((item) => item.note.id == group.noteId).length;
    final done = board == null ? 0 : inNote(board.done);
    final open = board == null ? 0 : inNote(board.open);
    // The name groups its tasks without shouting over them: a row's name,
    // the tasks' size a step heavier, on one line.
    final nameStyle = TextRole.row.inColor(palette.textPrimary, touch: false);
    return Semantics(
      expanded: !folded,
      child: CalendarTap(
        key: ValueKey('calendar-group-${group.noteId}'),
        label: '$name, $count ${count == 1 ? 'task' : 'tasks'}',
        radius: AppRadii.control,
        hoverColor: palette.desk.hover,
        onTap: onFold,
        onMenu: onMenu,
        child: Container(
          constraints: BoxConstraints(minHeight: _Grid.rowIn(context)),
          padding: const EdgeInsetsDirectional.only(
            start: _Grid.chevronAt,
            end: _Grid.inner,
          ),
          child: Row(
            children: [
              SizedBox(
                width: _Grid.chevron,
                child: KapyIcon(
                  folded
                      ? KapyIcons.chevronRightRounded
                      : KapyIcons.chevronDownRounded,
                  size: _Grid.chevron,
                  color: palette.textTertiary,
                ),
              ),
              const SizedBox(
                width: _Grid.markAt - _Grid.chevronAt - _Grid.chevron,
              ),
              SizedBox(
                width: _Grid.mark,
                child: Center(
                  child: NoteDot(note: note, done: done, total: done + open),
                ),
              ),
              const SizedBox(width: _Grid.text - _Grid.markAt - _Grid.mark),
              Expanded(child: _WholeOnHover(name, style: nameStyle)),
              const SizedBox(width: AppSpace.s8),
              Text(
                '$count',
                key: ValueKey('calendar-group-count-${group.noteId}'),
                style: TextRole.meta.inColor(palette.desk.count, touch: false),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// [name] on one line, ending in "…" when it doesn't fit, with the whole
/// of it in a tooltip then.
class _WholeOnHover extends StatelessWidget {
  const _WholeOnHover(this.name, {required this.style});

  final String name;
  final TextStyle style;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final text = Text(
        name,
        maxLines: 1,
        softWrap: false,
        overflow: TextOverflow.ellipsis,
        style: style,
      );
      final painter = TextPainter(
        text: TextSpan(text: name, style: style),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
        maxLines: 1,
      )..layout(maxWidth: box.maxWidth);
      final cut = painter.didExceedMaxLines;
      painter.dispose();
      if (!cut) return text;
      return Tooltip(message: name, excludeFromSemantics: true, child: text);
    },
  );
}

/// A task in a group: its tick (faint and still on a note this person can
/// only read), its words on up to two lines, and its time or day as the
/// grid says it. A click opens it in the pane, ringed while it's open
/// there; in To plan the pointer offers Today in one click; its menu opens
/// on a right-click or a long press; an open task drags onto a day or an
/// hour.
class _TaskRow extends StatefulWidget {
  const _TaskRow({
    super.key,
    required this.task,
    required this.sidebar,
    required this.today,
    required this.toPlan,
    required this.dayNamed,
    this.wash = false,
  });

  /// Just added: a sage wash that fades, as on Tasks.
  final bool wash;
  final AgendaTask task;
  final CalendarSidebar sidebar;
  final DateTime today;
  final bool toPlan;

  /// The tab names the day the row is on, so the row leaves it out.
  final bool dayNamed;

  @override
  State<_TaskRow> createState() => _TaskRowState();
}

class _TaskRowState extends State<_TaskRow> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final memory = widget.sidebar.memory;
    return ListenableBuilder(
      listenable: memory,
      builder: (context, _) =>
          _row(context, memory.pagePick == TaskPick(widget.task.id)),
    );
  }

  /// When the task is, as the grid says it, and whether that has gone by:
  /// its hour today, a weekday and hour within the week, a date and hour
  /// further off, a day without an hour by its name; nothing once done.
  (String, bool)? _when(BuildContext context) {
    final task = widget.task;
    if (task.done) return null;
    final region = CalendarRegion.of(context);
    final now = widget.sidebar.now();
    final today = widget.today;
    if (task.time case final time?) {
      final day = dateOf(time.day);
      final days = day.difference(today).inHours ~/ 24;
      final hour = region.minute(time.minute);
      final words = switch (days) {
        _ when widget.dayNamed => hour,
        0 => hour,
        > 0 && < 7 => '${shortWeekday(day)} $hour',
        _ => '${dayAndMonth(day)} $hour',
      };
      return (words, calendarTimeStart(time).isBefore(now));
    }
    if (task.day case final day? when !widget.dayNamed) {
      return (relativeDay(day, today), dateOf(day).isBefore(today));
    }
    return null;
  }

  /// How far the To plan's Today reaches past the words' right edge.
  static const double _todayPad = 6;

  Widget _row(BuildContext context, bool selected) {
    final scaler = MediaQuery.textScalerOf(context);
    // The task's words lead: the list's reading size, a step over the
    // notes' names, on the grid's line.
    final words = (TextRole.row.sizeOn(touch: false), _Grid.line);
    final wordsLine = scaler.scale(words.$2);
    final line = math.max(wordsLine, _Grid.mark);
    final pad = math.max(0.0, (_Grid.rowIn(context) - line) / 2);
    final task = widget.task;
    final sidebar = widget.sidebar;
    final actions = sidebar.actions;
    final memory = sidebar.memory;
    final palette = context.palette;
    final tasks = sidebar.tasks;
    final editable = tasks?.controller.canEdit(task.note) ?? true;
    void open() => memory.pickOnPage(TaskPick(task.id));
    final onDay = actions.taskOnDay;
    final when = _when(context);
    final Widget? trailing;
    if (widget.toPlan && _hovered && onDay != null && editable) {
      // Its word ends where a time's would; its tile reaches past it.
      trailing = CalendarTap(
        key: ValueKey('calendar-plan-today-${task.id}'),
        label: 'Today',
        radius: AppRadii.small,
        onTap: () => onDay(context, task, widget.today),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: _todayPad,
            vertical: 2,
          ),
          child: Text(
            'Today',
            style: chromeStyle(
              size: AppTypeScale.caption,
              line: AppTypeScale.caption + 4,
              weight: AppWeight.medium,
              color: palette.accentText,
            ),
          ),
        ),
      );
    } else if (when case (final words, final late)) {
      trailing = Padding(
        padding: const EdgeInsetsDirectional.only(end: _todayPad),
        child: Text(
          words,
          key: ValueKey('calendar-side-when-${task.id}'),
          maxLines: 1,
          style: TextRole.meta.inColor(
            late
                ? palette.desk.overdue
                : selected
                ? palette.textSecondary
                : palette.desk.count,
            touch: false,
          ),
        ),
      );
    } else {
      trailing = null;
    }
    final noteName = switch (tasks) {
      null => null,
      final tasks when task.note.id == tasks.controller.read().home?.id =>
        'No note',
      final tasks => tasks.labelOf(task.note),
    };
    final row = CalendarTap(
      key: ValueKey(
        widget.toPlan ? 'calendar-plan-${task.id}' : 'calendar-side-${task.id}',
      ),
      label: [task.words, ?when?.$1, ?noteName].join(', '),
      radius: AppRadii.control,
      hoverColor: palette.desk.hover,
      onTap: open,
      onMenu: switch (actions.taskMenu) {
        final menu? => (at) => menu(context, task, at, open: open),
        null => null,
      },
      // One line or two, the row keeps the same air over and under its
      // words, and its box and time stay on the first line.
      child: Padding(
        padding: EdgeInsetsDirectional.fromSTEB(
          _Grid.markAt,
          pad,
          _Grid.inner - _todayPad,
          pad,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: _Grid.mark,
              height: line,
              child: Center(
                child: Opacity(
                  opacity: editable ? 1 : lockedBoxOpacity,
                  child: CalendarTick(
                    task: task,
                    onChanged: editable ? actions.setDone : null,
                  ),
                ),
              ),
            ),
            const SizedBox(width: _Grid.text - _Grid.markAt - _Grid.mark),
            Expanded(
              child: Padding(
                padding: EdgeInsets.only(top: (line - wordsLine) / 2),
                child: Text(
                  task.words,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: taskWordsStyle(
                    palette,
                    done: task.done,
                    ahead: task.ahead,
                    size: words,
                  ),
                ),
              ),
            ),
            if (trailing != null) ...[
              const SizedBox(width: AppSpace.s8),
              SizedBox(
                height: line,
                child: Center(child: trailing),
              ),
            ],
          ],
        ),
      ),
    );
    final framed = selected
        ? DecoratedBox(
            key: const ValueKey('calendar-task-selected'),
            position: DecorationPosition.foreground,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(AppRadii.control),
              border: Border.all(color: palette.accentFill, width: 1.5),
            ),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: palette.desk.selected,
                borderRadius: BorderRadius.circular(AppRadii.control),
              ),
              child: row,
            ),
          )
        : row;
    final washed = TweenAnimationBuilder<double>(
      tween: Tween(begin: widget.wash ? 1 : 0, end: 0),
      duration: const Duration(seconds: 2),
      curve: Curves.easeIn,
      builder: (context, wash, child) => wash > 0
          ? DecoratedBox(
              key: const ValueKey('calendar-side-wash'),
              decoration: BoxDecoration(
                color: palette.tonalBackground.withValues(alpha: wash),
                borderRadius: BorderRadius.circular(AppRadii.control),
              ),
              child: child,
            )
          : child!,
      child: framed,
    );
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: task.done
          ? washed
          : CalendarDraggable(
              drag: TaskDrag(task),
              label: task.words,
              child: washed,
            ),
    );
  }
}

/// Add a task…: Tasks' own Add row, writing where Tasks' does, No note into
/// Tasks' home note. A task the list chosen won't show says where it went.
class _AddTask extends StatefulWidget {
  const _AddTask({
    required this.tasks,
    required this.memory,
    required this.today,
    required this.onAdded,
  });

  /// A task added that the list on show holds.
  final ValueChanged<String> onAdded;
  final CalendarSidebarTasks tasks;
  final CalendarMemory memory;
  final DateTime today;

  @override
  State<_AddTask> createState() => _AddTaskState();
}

class _AddTaskState extends State<_AddTask> {
  final _words = TextEditingController();
  final _description = TextEditingController();
  final _focus = FocusNode();
  final _descriptionFocus = FocusNode();
  TaskTime? _time;
  TaskRepeat? _repeat;
  String? _target;
  bool _picking = false;

  TasksController get _controller => widget.tasks.controller;

  @override
  void initState() {
    super.initState();
    _focus.addListener(_changed);
    _descriptionFocus.addListener(_changed);
  }

  void _changed() => setState(() {});

  @override
  void dispose() {
    _words.dispose();
    _description.dispose();
    _focus.dispose();
    _descriptionFocus.dispose();
    super.dispose();
  }

  Future<void> _add() async {
    final words = _words.text;
    if (words.trim().isEmpty) return;
    final description = _description.text;
    final time = _time;
    final repeat = _repeat;
    final shown = _otherDay(widget.memory, widget.today);
    final coming =
        time == null &&
            widget.memory.taskList == CalendarTaskList.today &&
            shown != null &&
            shown.isAfter(widget.today)
        ? shown
        : null;
    _words.clear();
    _description.clear();
    setState(() {
      _time = null;
      _repeat = null;
    });
    if (_descriptionFocus.hasFocus) _focus.requestFocus();
    final id = await _controller.add(
      words,
      noteId: _target,
      time: time,
      day: coming,
      repeat: repeat,
      description: description,
    );
    if (id == null || !mounted) return;
    final inToday = _controller.openIn(null).any((item) => item.id == id);
    final on = time?.day ?? coming;
    final listed = switch (_otherDay(widget.memory, widget.today)) {
      final shown? => on != null && sameDay(on, shown),
      null => inToday,
    };
    if (listed && widget.memory.taskList == CalendarTaskList.today) {
      widget.onAdded(id);
      return;
    }
    Toast.show(context, switch (on) {
      _ when inToday => 'Added to Today',
      final on? =>
        'Added for ${switch (relativeDay(on, widget.today)) {
          final day && ('Today' || 'Tomorrow' || 'Yesterday') => day.toLowerCase(),
          final day => day,
        }}',
      null => 'Added to To plan',
    });
  }

  Future<void> _pickTime(BuildContext chip) async {
    final time = _time;
    final back = _descriptionFocus.hasFocus ? _descriptionFocus : _focus;
    setState(() => _picking = true);
    await showWhen(
      chip,
      kind: WhenFor.task,
      now: _controller.now,
      current: time == null
          ? null
          : (day: time.day, minute: time.minute, alert: time.alert),
      repeat: _repeat,
      onSave: (choice) => setState(() {
        _time = TaskTime(choice.day, choice.minute!, alert: choice.alert);
        _repeat = choice.repeat;
      }),
      onRemove: time == null
          ? null
          : () => setState(() {
              _time = null;
              _repeat = null;
            }),
    );
    if (!mounted) return;
    setState(() => _picking = false);
    back.requestFocus();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _controller,
    builder: (context, _) {
      final board = _controller.read();
      final target = switch (_target) {
        final id? => _controller.notes.byId(id),
        null => null,
      };
      return TaskComposer(
        phone: false,
        controller: _words,
        focus: _focus,
        description: _description,
        descriptionFocus: _descriptionFocus,
        open:
            _focus.hasFocus ||
            _descriptionFocus.hasFocus ||
            _picking ||
            _description.text.isNotEmpty ||
            _time != null,
        time: _time,
        repeat: _repeat,
        today: widget.today,
        shortcut: null,
        target: target,
        labelOf: widget.tasks.labelOf,
        choices: taskPickerNotes(board, canEdit: _controller.canEdit),
        onChoose: (noteId) => setState(() => _target = noteId),
        onWhen: _pickTime,
        onPicking: (picking) => setState(() => _picking = picking),
        onSubmit: () => unawaited(_add()),
        onLeave: _focus.unfocus,
      );
    },
  );
}

/// One line of the sidebar, a row high, its [mark] and [label] where Add a
/// task… has its + and its words.
class _Line extends StatelessWidget {
  const _Line({required this.mark, required this.label});

  final Widget mark;
  final String label;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      constraints: BoxConstraints(minHeight: _Grid.rowIn(context)),
      padding: const EdgeInsets.symmetric(horizontal: taskComposerStart),
      child: Row(
        spacing: taskComposerIndent - taskComposerMark,
        children: [
          SizedBox.square(
            dimension: taskComposerMark,
            child: OverflowBox(
              maxWidth: double.infinity,
              maxHeight: double.infinity,
              child: mark,
            ),
          ),
          Expanded(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: NoteListRowFace.nameStyle(palette.textPrimary),
            ),
          ),
        ],
      ),
    );
  }
}

/// Whether any calendar is connected: an account with calendars, or the
/// device's own, switched on and with some.
bool calendarConnected(CalendarSource source) =>
    source.accounts.any((account) => source.calendarsOf(account).isNotEmpty) ||
    (source.prefs.deviceCalendarsOn && source.deviceCalendars.isNotEmpty);

/// The way to connect a calendar, under the small month while none is.
class _Connect extends StatelessWidget {
  const _Connect({required this.onConnect});

  final VoidCallback onConnect;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Padding(
      padding: const EdgeInsets.only(top: _Grid.tabsToField),
      child: CalendarTap(
        key: const ValueKey('calendar-connect'),
        onTap: onConnect,
        label: 'Connect a calendar',
        radius: AppRadii.control,
        hoverColor: palette.desk.hover,
        child: _Line(
          mark: KapyIcon(
            KapyIcons.addRounded,
            size: taskComposerMark,
            color: palette.textSecondary,
          ),
          label: 'Connect a calendar',
        ),
      ),
    );
  }
}

/// The small month: its days, the page's week lit, today in the accent, and
/// a click on a day showing it.
class _SmallMonth extends StatefulWidget {
  const _SmallMonth({required this.memory, required this.today});

  final CalendarMemory memory;
  final DateTime today;

  @override
  State<_SmallMonth> createState() => _SmallMonthState();
}

class _SmallMonthState extends State<_SmallMonth> {
  /// An arrow's tile beside a pointer, whose chevron's stroke then ends on
  /// the grid's right inner edge, and for touch.
  static double get _arrow => AppPlatform.hasPointer ? 24 : 28;

  DateTime? _month;
  DateTime? _followed;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.memory,
    builder: (context, _) {
      final palette = context.palette;
      final region = CalendarRegion.of(context);
      final day = widget.memory.day;
      if (_followed == null || !sameDay(_followed!, day)) {
        _followed = day;
        _month = DateTime(day.year, day.month);
      }
      final month = _month!;
      final (first, end) = calendarRange(CalendarView.month, month, region);
      final weeks = end.difference(first).inHours ~/ 24 ~/ 7;
      // Week lights its row; three days light only themselves.
      final threeDays =
          widget.memory.view == CalendarView.week && widget.memory.threeDays;
      final lit = switch (widget.memory.view) {
        CalendarView.month => null,
        _ when threeDays => null,
        _ => region.weekOf(day),
      };
      final (shownFrom, shownTo) = threeDays
          ? calendarRange(CalendarView.week, day, region, threeDays: true)
          : (null, null);
      bool shown(DateTime date) =>
          shownFrom != null &&
          !date.isBefore(shownFrom) &&
          date.isBefore(shownTo!);
      Widget arrow(KapyIconData icon, String tooltip, int by) => CalendarTap(
        key: ValueKey('calendar-small-month-$by'),
        onTap: () =>
            setState(() => _month = DateTime(month.year, month.month + by)),
        label: tooltip,
        radius: AppRadii.control,
        hoverColor: palette.desk.hover,
        child: SizedBox.square(
          dimension: _arrow,
          child: Center(
            child: KapyIcon(icon, size: 16, color: palette.textSecondary),
          ),
        ),
      );
      TextStyle small(Color color, {double weight = AppWeight.regular}) =>
          chromeStyle(
            size: 12,
            line: 16,
            weight: weight,
            color: color,
            tabular: true,
          );
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // The month's name on the inner edge; the arrows' strokes end on
          // the right one.
          Padding(
            padding: const EdgeInsetsDirectional.only(
              start: _Grid.inner,
              bottom: _Grid.underMonthName,
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '${monthName(month)} ${month.year}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: NoteListRowFace.nameStyle(
                      palette.textPrimary,
                      open: true,
                    ),
                  ),
                ),
                arrow(KapyIcons.chevronLeftRounded, 'Previous month', -1),
                arrow(KapyIcons.chevronRightRounded, 'Next month', 1),
              ],
            ),
          ),
          // The lit week spans the column, as the tabs and Add a task… do.
          // At the largest text the days stay whole and apart: no larger
          // than seven of the widest number fit side by side, 8 apart.
          LayoutBuilder(
            builder: (context, box) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: calendarFitted(context, box.maxWidth / 7 - 8, [
                  ('00', small(const Color(0xFF000000))),
                ]),
              ),
              child: Builder(
                builder: (context) {
                  final cell = _Grid.day * calendarGrowth(context, 12);
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          for (final weekday in region.weekdays)
                            Expanded(
                              child: Center(
                                child: Text(
                                  'MTWTFSS'[weekday - 1],
                                  style: small(palette.textTertiary),
                                ),
                              ),
                            ),
                        ],
                      ),
                      for (var week = 0; week < weeks; week++) ...[
                        SizedBox(
                          height: week == 0
                              ? _Grid.underLetters
                              : _Grid.betweenWeeks,
                        ),
                        Builder(
                          builder: (context) {
                            final start = DateTime(
                              first.year,
                              first.month,
                              first.day + 7 * week,
                            );
                            final isLit = lit != null && sameDay(lit, start);
                            return Container(
                              key: isLit
                                  ? const ValueKey('calendar-small-lit')
                                  : null,
                              decoration: BoxDecoration(
                                color: isLit ? palette.desk.selected : null,
                                borderRadius: BorderRadius.circular(
                                  AppRadii.control,
                                ),
                              ),
                              child: Row(
                                children: [
                                  for (var i = 0; i < 7; i++)
                                    Expanded(
                                      child: Builder(
                                        builder: (context) {
                                          final date = DateTime(
                                            start.year,
                                            start.month,
                                            start.day + i,
                                          );
                                          final isToday = sameDay(
                                            date,
                                            widget.today,
                                          );
                                          final inMonth =
                                              date.month == month.month;
                                          final run = shown(date);
                                          final before = shown(
                                            DateTime(
                                              date.year,
                                              date.month,
                                              date.day - 1,
                                            ),
                                          );
                                          final after = shown(
                                            DateTime(
                                              date.year,
                                              date.month,
                                              date.day + 1,
                                            ),
                                          );
                                          final round = Radius.circular(
                                            AppRadii.control,
                                          );
                                          final dayTap = CalendarTap(
                                            key: ValueKey(
                                              'calendar-small-'
                                              '${date.month}-${date.day}',
                                            ),
                                            onTap: () =>
                                                widget.memory.showDay(date),
                                            label: longDate(date),
                                            radius: AppRadii.pill,
                                            hoverColor: palette.desk.hover,
                                            child: SizedBox(
                                              height: cell,
                                              child: Center(
                                                child: isToday
                                                    ? Container(
                                                        width: cell,
                                                        height: cell,
                                                        alignment:
                                                            Alignment.center,
                                                        decoration:
                                                            BoxDecoration(
                                                              color: palette
                                                                  .accentFill,
                                                              shape: BoxShape
                                                                  .circle,
                                                            ),
                                                        child: Text(
                                                          '${date.day}',
                                                          style: small(
                                                            palette.onAccent,
                                                            weight: AppWeight
                                                                .medium,
                                                          ),
                                                        ),
                                                      )
                                                    : Opacity(
                                                        opacity: inMonth
                                                            ? 1
                                                            : 0.6,
                                                        child: Text(
                                                          '${date.day}',
                                                          style: small(
                                                            inMonth
                                                                ? palette
                                                                      .textPrimary
                                                                : palette
                                                                      .textTertiary,
                                                          ),
                                                        ),
                                                      ),
                                              ),
                                            ),
                                          );
                                          if (!run) return dayTap;
                                          return DecoratedBox(
                                            key: ValueKey(
                                              'calendar-small-shown-'
                                              '${date.month}-${date.day}',
                                            ),
                                            decoration: BoxDecoration(
                                              color: palette.desk.selected,
                                              borderRadius:
                                                  BorderRadius.horizontal(
                                                    left: before && i > 0
                                                        ? Radius.zero
                                                        : round,
                                                    right: after && i < 6
                                                        ? Radius.zero
                                                        : round,
                                                  ),
                                            ),
                                            child: dayTap,
                                          );
                                        },
                                      ),
                                    ),
                                ],
                              ),
                            );
                          },
                        ),
                      ],
                    ],
                  );
                },
              ),
            ),
          ),
        ],
      );
    },
  );
}
