import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/haptics.dart';
import '../../core/platform.dart';
import '../../core/theme.dart';
import '../../data/blob_store.dart';
import '../../data/note_attachment.dart';
import '../../data/task_board.dart';
import '../../data/task_details.dart';
import '../../data/task_repeat.dart';
import '../../images/note_image_provider.dart';
import '../editor/editor_context_menu.dart';
import '../page_toolbar.dart';
import '../reminders/reminder_notices.dart';
import '../reminders/reminder_scope.dart';
import '../reminders/reminder_time.dart';
import '../reminders/task_time_row.dart';
import '../sheet_grabber.dart';
import '../compact_icon_button.dart';
import '../side_panel.dart';
import '../touch_sheet.dart';
import '../window_drag_area.dart';
import 'task_marks.dart';
import 'tasks_controller.dart';
import 'repeat_actions.dart';
import 'task_place.dart';

/// What a task's sheet or panel does beyond writing its own fields, which
/// the page answers: it knows the list, the note picker and the toasts.
class TaskActions {
  const TaskActions({
    required this.onDone,
    required this.onOpenNote,
    required this.onRemove,
    this.onMove,
    this.onDoNow,
    this.onMoveToEnd,
    this.onShowInCalendar,
    this.onMenu,
  });

  /// Done: the sheet closes, or the panel.
  final VoidCallback onDone;

  /// The Note row: the note, at the task.
  final VoidCallback onOpenNote;

  /// Remove, or Remove from my list on a note shared to view only.
  final VoidCallback onRemove;

  /// Move, from beside the note's name, with where it was tapped; null for
  /// a task that stays in its note.
  final ValueChanged<BuildContext>? onMove;

  final VoidCallback? onDoNow;
  final VoidCallback? onMoveToEnd;

  /// Show in Calendar, under a task's time (V08).
  final ValueChanged<DateTime>? onShowInCalendar;

  /// ⋯: the task's menu (KAP-1031), under the button it was opened from.
  final ValueChanged<BuildContext>? onMenu;
}

/// A phone's Task sheet (Phone 1), over the page and its bar, with what
/// [actionsFor] gives it to do. It follows the task as it is changed, here
/// or in its note, and closes once the task has gone.
Future<void> showTaskSheet(
  BuildContext context, {
  required TasksController tasks,
  required TaskItem item,
  required BlobStore? images,
  required TaskActions Function(
    TaskItem current, {
    required VoidCallback close,
    required ValueChanged<String> follow,
  })
  actionsFor,
}) {
  final shown = ValueNotifier(item.id);
  return showTouchSheet<void>(
    context,
    useRootNavigator: true,
    builder: (route) {
      void close() {
        if (ModalRoute.of(route)?.isCurrent ?? false) {
          Navigator.of(route).pop();
        }
      }

      return ListenableBuilder(
        listenable: Listenable.merge([tasks, shown]),
        builder: (context, _) {
          final current = tasks.read().byId(shown.value);
          if (current == null) {
            WidgetsBinding.instance.addPostFrameCallback((_) => close());
            return const SizedBox.shrink();
          }
          return TaskEditor(
            item: current,
            tasks: tasks,
            images: images,
            phone: true,
            onRenamed: (id) => shown.value = id,
            actions: actionsFor(
              current,
              close: close,
              follow: (id) => shown.value = id,
            ),
          );
        },
      );
    },
  ).whenComplete(shown.dispose);
}

/// The way back at the top of the Calendar's pane, in place of a panel's
/// own header: "‹ Thu 10 Dec", which closes the task.
typedef TaskEditorBack = ({String label, VoidCallback onBack});

/// One task, to read and change in one place (Phone 1, Desktop 3): its box
/// and Done, its words and description as fields written straight into its
/// note, When and its Note, then what can be done to it. A phone shows it as
/// a sheet over the list; a window as the panel at the list's right edge.
/// In a note shared to view only it reads, and offers Remove from my list.
class TaskEditor extends StatefulWidget {
  const TaskEditor({
    super.key,
    required this.item,
    required this.tasks,
    required this.actions,
    this.images,
    this.phone = false,
    this.onRenamed,
    this.back,
  });

  final TaskItem item;
  final TasksController tasks;
  final TaskActions actions;
  final BlobStore? images;
  final bool phone;

  /// The task's id once new words have been written, which a new first
  /// character can change.
  final ValueChanged<String>? onRenamed;

  /// In the Calendar's pane: its way back leads, and ⋯ ends the row, in
  /// place of the panel's header with Done; the pane draws its own edge.
  final TaskEditorBack? back;

  @override
  State<TaskEditor> createState() => _TaskEditorState();
}

class _TaskEditorState extends State<TaskEditor> {
  /// A run of picture marks, with the line breaks around it.
  static final _markRun = RegExp('\n?\uFFFC(?:\n?\uFFFC)*\n?');

  late final TextEditingController _title = TextEditingController(
    text: widget.item.words,
  );
  final FocusNode _titleFocus = FocusNode(debugLabel: 'Task title');

  /// The words around each run of picture marks, a field each, and the runs
  /// between them exactly as the note holds them, so a write puts every mark
  /// back where it was. One field and no runs on a desktop.
  List<TextEditingController> _parts = const [];
  List<FocusNode> _focuses = const [];
  List<String> _marks = const [];

  /// Which fields were empty when the description was last read.
  List<bool> _wereEmpty = const [];

  @override
  void initState() {
    super.initState();
    _titleFocus.addListener(_titleFocusChanged);
    _show(_plain(widget.item));
  }

  @override
  void didUpdateWidget(TaskEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    final item = widget.item;
    if (!_titleFocus.hasFocus && _title.text != item.words) {
      _title.text = item.words;
    }
    final plain = _plain(item);
    if (oldWidget.item.id != item.id &&
        oldWidget.item.note.id != item.note.id) {
      _show(plain);
      return;
    }
    if (plain != _text && !_focuses.any((focus) => focus.hasFocus)) {
      _show(plain);
    }
  }

  @override
  void dispose() {
    _saveTitle(follow: false);
    _titleFocus.removeListener(_titleFocusChanged);
    _titleFocus.dispose();
    _title.dispose();
    for (final part in _parts) {
      part.dispose();
    }
    for (final focus in _focuses) {
      focus.dispose();
    }
    super.dispose();
  }

  bool get _editable => widget.tasks.canEdit(widget.item.note);

  void _titleFocusChanged() {
    if (!_titleFocus.hasFocus) _saveTitle();
  }

  /// Writes the title into the task's line, as typed, once it is finished
  /// with. Emptied, it goes back to the words the task has. [follow] keeps
  /// the sheet on the task under its new words; a sheet closing or moving
  /// on lets it go.
  void _saveTitle({bool follow = true}) {
    final words = _title.text.trim();
    final item = widget.item;
    if (words.isEmpty) {
      if (mounted) _title.text = item.words;
      return;
    }
    if (words == item.words || !_editable) return;
    final renamed = follow ? widget.onRenamed : null;
    unawaited(
      widget.tasks.setWords(item, words).then((id) {
        if (id != null) renamed?.call(id);
      }),
    );
  }

  void _done() {
    _saveTitle(follow: false);
    widget.actions.onDone();
  }

  String _plain(TaskItem item) => taskDetailsWords(item.note.body, item.line);

  void _show(String plain) {
    final runs = widget.phone
        ? _markRun.allMatches(plain).toList()
        : const <RegExpMatch>[];
    final parts = <String>[];
    var from = 0;
    for (final run in runs) {
      parts.add(plain.substring(from, run.start));
      from = run.end;
    }
    parts.add(plain.substring(from));
    final marks = [for (final run in runs) run[0]!];
    _wereEmpty = [for (final part in parts) part.isEmpty];
    if (listEquals(marks, _marks) && parts.length == _parts.length) {
      for (var i = 0; i < parts.length; i++) {
        if (_parts[i].text != parts[i]) _parts[i].text = parts[i];
      }
      return;
    }
    final old = <ChangeNotifier>[..._parts, ..._focuses];
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final notifier in old) {
        notifier.dispose();
      }
    });
    _marks = marks;
    _parts = [for (final part in parts) TextEditingController(text: part)];
    _focuses = [for (final _ in parts) FocusNode()];
  }

  /// The description as the fields hold it, each run of marks back in its
  /// place. Words emptied take a line break with them, so no blank line is
  /// left in the note, and words written before the first run or after the
  /// last where there were none bring one, so they never share the picture's
  /// line. A field left as it was read puts back exactly what was there.
  String get _text {
    final parts = [for (final part in _parts) part.text];
    final marks = [..._marks];
    for (var i = 0; i < parts.length && marks.isNotEmpty; i++) {
      final emptied = parts[i].isEmpty && !_wereEmpty[i];
      final written = parts[i].isNotEmpty && _wereEmpty[i];
      if (i == 0) {
        final run = marks.first;
        if (emptied && run.startsWith('\n')) marks.first = run.substring(1);
        if (written && !run.startsWith('\n')) marks.first = '\n$run';
      } else if (i == parts.length - 1) {
        final run = marks.last;
        if (emptied && run.endsWith('\n')) {
          marks.last = run.substring(0, run.length - 1);
        }
        if (written && !run.endsWith('\n')) marks.last = '$run\n';
      } else if (emptied &&
          marks[i - 1].endsWith('\n') &&
          marks[i].startsWith('\n')) {
        marks[i] = marks[i].substring(1);
      }
    }
    return [
      for (var i = 0; i < parts.length; i++) ...[
        if (i > 0) marks[i - 1],
        parts[i],
      ],
    ].join();
  }

  TextStyle _style(double size, double line, Color color, [FontWeight? w]) =>
      uiStyle(size, line, w ?? FontWeight.w400, color);

  InputDecoration _bare(String? hint, TextStyle style) => InputDecoration(
    border: InputBorder.none,
    filled: false,
    isCollapsed: true,
    contentPadding: EdgeInsets.zero,
    hintText: hint,
    hintStyle: style.copyWith(color: context.palette.textTertiary),
  );

  Widget _titleField() {
    final palette = context.palette;
    final phone = widget.phone;
    final style = _style(
      AppTypeScale.paneTitle,
      AppTypeScale.paneTitle + (phone ? 6 : 5),
      widget.item.line.done ? palette.textTertiary : palette.textPrimary,
      FontWeight.w600,
    );
    return TextField(
      key: const ValueKey('task-title'),
      contextMenuBuilder: kapyTextFieldMenu,
      controller: _title,
      focusNode: _titleFocus,
      readOnly: !_editable,
      minLines: 1,
      maxLines: null,
      style: style,
      textInputAction: TextInputAction.done,
      inputFormatters: [FilteringTextInputFormatter.deny('\n')],
      onSubmitted: (_) => _titleFocus.unfocus(),
      decoration: _bare(null, style),
    );
  }

  Widget _descriptionField(int i) {
    final palette = context.palette;
    final phone = widget.phone;
    final style = _style(
      AppTypeScale.body,
      AppTypeScale.body + (phone ? 6 : 7),
      palette.textSecondary,
    );
    return TextField(
      key: i == 0 ? const ValueKey('task-description') : null,
      contextMenuBuilder: kapyTextFieldMenu,
      controller: _parts[i],
      focusNode: _focuses[i],
      readOnly: !_editable,
      minLines: 1,
      maxLines: null,
      style: style,
      decoration: _bare(
        _editable && _marks.isEmpty && i == 0 ? 'Add a description' : null,
        style,
      ),
      onChanged: (_) => widget.tasks.setDetails(widget.item, _text),
    );
  }

  /// The description's fields, with each picture where its mark sits on a
  /// phone, and the first picture over the words on a desktop.
  List<Widget> _description() {
    final item = widget.item;
    final details = item.details;
    final editable = _editable;
    if (!widget.phone) {
      return [
        if (details != null)
          TaskDetailPicture(
            item: item,
            details: details,
            images: widget.images,
          ),
        if (editable || _parts.first.text.isNotEmpty) _descriptionField(0),
      ];
    }
    final body = item.note.body;
    final at = [
      if (details != null)
        for (var i = details.start; i < details.end; i++)
          if (body.codeUnitAt(i) == 0xFFFC) i,
    ];
    final column = <Widget>[
      if (editable || _parts.first.text.isNotEmpty) _descriptionField(0),
    ];
    var mark = 0;
    for (var i = 1; i < _parts.length; i++) {
      for (final _ in '\uFFFC'.allMatches(_marks[i - 1])) {
        if (details != null && mark < at.length) {
          column.add(
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: TaskDetailPicture(
                item: item,
                details: details,
                images: widget.images,
                at: at[mark],
                size: 96,
                width: 200,
              ),
            ),
          );
        }
        mark++;
      }
      if (editable || _parts[i].text.isNotEmpty) {
        column.add(_descriptionField(i));
      }
    }
    return column;
  }

  /// When: the task's time, or the day it sits on without one, opening
  /// When. Its ✕ takes one step off: the time, keeping the day, or the day.
  /// A task with no day offers Today, Tomorrow and Pick a day…. Show in
  /// Calendar follows a time on the Tasks page.
  Widget _when() {
    final item = widget.item;
    final tasks = widget.tasks;
    final entry = tasks.index.byId(item.id) ?? item.entry;
    final time = entry.time.v;
    final day = entry.onDay;
    final editable = _editable && !item.line.done;
    return Builder(
      builder: (row) => TaskTimeRow(
        time: time,
        day: day,
        today: dateOnly(tasks.now()),
        phone: widget.phone,
        onShowInCalendar: switch ((
          entry.placedDay,
          widget.actions.onShowInCalendar,
        )) {
          (final day?, final show?) => () => show(day),
          _ => null,
        },
        off: ReminderScope.maybeOf(row)?.cantRemind ?? false,
        onTap: !editable ? null : () => _openWhen(row),
        onPlan: !editable || time != null || day != null
            ? null
            : (day) => day == null
                  ? unawaited(
                      chooseTaskDay(row, tasks, item, sheet: widget.phone),
                    )
                  : moveTaskToDay(row, tasks, item, day),
        onClear: !editable
            ? null
            : time != null
            ? () => removeTaskTime(row, tasks, item)
            : day != null
            ? () => removeTaskFromCalendar(row, tasks, item)
            : null,
      ),
    );
  }

  /// Opens When for the task, at Repeat when [atRepeat].
  void _openWhen(BuildContext row, {bool atRepeat = false}) => unawaited(
    editTaskWhen(row, widget.tasks, widget.item, atRepeat: atRepeat),
  );

  /// Repeat, under When: the rule, or Never, "Last done" under it once
  /// ticked, and Skip as a pill. The row opens When at Repeat. A note
  /// shared to view only shows the rule alone.
  Widget _repeat() {
    final item = widget.item;
    final rule = (widget.tasks.index.byId(item.id) ?? item.entry).repeating;
    final palette = context.palette;
    final phone = widget.phone;
    final editable = _editable;
    final taken = takenDays(item.entry.ticks);
    final last = taken.isEmpty ? null : taken.last;
    final canSkip =
        editable &&
        rule != null &&
        item.entry.skipTo(widget.tasks.now()) != null;
    final opens = editable && !item.line.done;
    final words = _style(
      AppTypeScale.body,
      AppTypeScale.body + 5,
      palette.textSecondary,
    );
    return Builder(
      builder: (row) => Semantics(
        button: editable,
        label:
            'Repeat, ${rule?.short ?? 'Never'}${last == null ? '' : ', last done ${firstOnLabel(last)}'}',
        hint: opens ? 'Changes how it repeats' : null,
        child: InkWell(
          key: const ValueKey('task-repeat-row'),
          onTap: opens ? () => _openWhen(row, atRepeat: true) : null,
          child: Container(
            constraints: BoxConstraints(minHeight: phone ? 52 : 40),
            padding: const EdgeInsets.symmetric(vertical: 6),
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(
                  color: palette.pageBorder,
                  width: AppHairline.of(context),
                ),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    KapyIcon(
                      ReminderIcons.repeat,
                      size: phone ? 20 : 16,
                      color: palette.textSecondary,
                    ),
                    SizedBox(width: phone ? 12 : 10),
                    ExcludeSemantics(child: Text('Repeat', style: words)),
                    const SizedBox(width: 12),
                    Expanded(
                      child: ExcludeSemantics(
                        child: Text(
                          rule?.short ?? 'Never',
                          textAlign: TextAlign.right,
                          style: _style(
                            AppTypeScale.body,
                            AppTypeScale.body + 5,
                            rule == null
                                ? palette.textTertiary
                                : palette.textPrimary,
                            rule == null ? null : FontWeight.w500,
                          ),
                        ),
                      ),
                    ),
                    if (canSkip) ...[
                      SizedBox(width: phone ? 10 : 8),
                      _Pill(
                        key: const ValueKey('task-skip'),
                        label: 'Skip',
                        phone: phone,
                        onPressed: () => skipTask(row, widget.tasks, item),
                      ),
                    ],
                    if (opens) ...[
                      SizedBox(width: phone ? 6 : 4),
                      KapyIcon(
                        KapyIcons.chevronRightRounded,
                        size: phone ? 16 : 13,
                        color: palette.textTertiary,
                      ),
                    ],
                  ],
                ),
                if (last != null && rule != null)
                  Padding(
                    padding: EdgeInsets.only(left: phone ? 32 : 26),
                    child: ExcludeSemantics(
                      child: Text(
                        'Last done ${firstOnLabel(last)}',
                        key: const ValueKey('task-last-done'),
                        style: _style(
                          AppTypeScale.caption,
                          AppTypeScale.caption + 4,
                          palette.textTertiary,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Note: its name opens it, and Move, before the ›, takes the task to
  /// another. The name stands beside them where it fits whole, and on a
  /// line of its own under them where it doesn't (KAP-1051).
  Widget _note() {
    final palette = context.palette;
    final phone = widget.phone;
    final onMove = widget.actions.onMove;
    final words = _style(
      AppTypeScale.body,
      AppTypeScale.body + 5,
      palette.textSecondary,
    );
    final home = widget.tasks.read().isHome(widget.item);
    final name = home ? 'No note' : widget.item.note.name;
    final nameStyle = _style(
      AppTypeScale.body,
      AppTypeScale.body + 5,
      home ? palette.textPrimary : palette.accentText,
      FontWeight.w500,
    );
    final lead = phone ? 32.0 : 26.0;
    final ends = [
      if (onMove != null) ...[
        SizedBox(width: phone ? 10 : 8),
        Builder(
          builder: (pill) => _Pill(
            key: const ValueKey('task-move'),
            label: 'Move',
            phone: phone,
            onPressed: () => onMove(pill),
          ),
        ),
      ],
      SizedBox(width: phone ? 6 : 4),
      KapyIcon(
        KapyIcons.chevronRightRounded,
        size: phone ? 16 : 13,
        color: palette.textTertiary,
      ),
    ];
    return Semantics(
      button: true,
      label: 'Note, $name',
      hint: 'Opens the note',
      child: InkWell(
        key: const ValueKey('task-note-row'),
        onTap: widget.actions.onOpenNote,
        child: Container(
          constraints: BoxConstraints(minHeight: phone ? 52 : 40),
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                color: palette.pageBorder,
                width: AppHairline.of(context),
              ),
            ),
          ),
          child: LayoutBuilder(
            builder: (context, box) {
              final scaler = MediaQuery.textScalerOf(context);
              double width(String text, TextStyle style) {
                final painter = TextPainter(
                  text: TextSpan(text: text, style: style),
                  textDirection: TextDirection.ltr,
                  textScaler: scaler,
                  maxLines: 1,
                )..layout();
                final width = painter.width;
                painter.dispose();
                return width.ceilToDouble();
              }

              final room =
                  box.maxWidth -
                  lead -
                  width('Note', words) -
                  12 -
                  (onMove == null
                      ? 0
                      : (phone ? 10 : 8) +
                            2 * (phone ? 12 : 9) +
                            width('Move', _Pill.styleOf(palette))) -
                  (phone ? 6 : 4) -
                  (phone ? 16 : 13);
              final beside = width(name, nameStyle) <= room;
              final label = ExcludeSemantics(
                child: Text(
                  name,
                  textAlign: beside ? TextAlign.right : TextAlign.left,
                  style: nameStyle,
                ),
              );
              final row = Row(
                children: [
                  KapyIcon(
                    KapyIcons.noteOutlined,
                    size: phone ? 20 : 16,
                    color: palette.textSecondary,
                  ),
                  SizedBox(width: phone ? 12 : 10),
                  ExcludeSemantics(child: Text('Note', style: words)),
                  const SizedBox(width: 12),
                  Expanded(child: beside ? label : const SizedBox.shrink()),
                  ...ends,
                ],
              );
              if (beside) return row;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ConstrainedBox(
                    constraints: BoxConstraints(minHeight: phone ? 52 : 40),
                    child: row,
                  ),
                  Padding(
                    key: const ValueKey('task-note-name-under'),
                    padding: EdgeInsets.only(left: lead, bottom: 10),
                    child: label,
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _foot() {
    final phone = widget.phone;
    final actions = widget.actions;
    final error = context.palette.dangerText;
    final remove = TextButton.icon(
      key: const ValueKey('task-delete'),
      onPressed: actions.onRemove,
      style: TextButton.styleFrom(
        foregroundColor: error,
        padding: EdgeInsets.symmetric(horizontal: phone ? 4 : 2),
        minimumSize: Size(0, phone ? 44 : 28),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      icon: KapyIcon(
        KapyIcons.deleteOutlined,
        size: phone ? 17 : 14,
        color: error,
      ),
      label: Text(
        _editable ? 'Delete' : 'Remove from my list',
        style: _style(AppTypeScale.body, AppTypeScale.body + 5, error),
      ),
    );
    final pills = [
      if (actions.onDoNow case final doNow?)
        _Pill(
          key: const ValueKey('task-do-now'),
          label: 'Do now',
          icon: KapyIcons.playRounded,
          phone: phone,
          onPressed: doNow,
        ),
      if (actions.onMoveToEnd case final toEnd?)
        _Pill(
          key: const ValueKey('task-move-to-end'),
          label: 'Move to the end',
          icon: KapyIcons.forwardRounded,
          phone: phone,
          onPressed: toEnd,
        ),
    ];
    if (phone) {
      return Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        alignment: WrapAlignment.spaceBetween,
        children: [
          Wrap(spacing: 8, runSpacing: 8, children: pills),
          remove,
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (pills.isNotEmpty) Wrap(spacing: 6, runSpacing: 6, children: pills),
        SizedBox(height: pills.isEmpty ? 0 : 12),
        remove,
      ],
    );
  }

  Widget _box() {
    final item = widget.item;
    final done = item.line.done;
    final editable = _editable;
    final tick = editable
        ? () {
            done ? Haptics.unticked() : Haptics.ticked();
            unawaited(tickTask(context, widget.tasks, item, done: !done));
          }
        : null;
    final size = widget.phone || !AppPlatform.hasPointer ? 44.0 : 28.0;
    return Semantics(
      checked: done,
      label: item.words,
      enabled: editable,
      excludeSemantics: true,
      onTap: tick,
      child: GestureDetector(
        key: const ValueKey('task-box'),
        behavior: HitTestBehavior.opaque,
        onTap: tick,
        child: SizedBox.square(
          dimension: size,
          child: Center(
            child: Opacity(
              opacity: editable ? 1 : lockedBoxOpacity,
              child: TaskTick(done: done),
            ),
          ),
        ),
      ),
    );
  }

  Widget _doneButton() {
    final palette = context.palette;
    final phone = widget.phone;
    return TextButton(
      key: const ValueKey('task-done'),
      onPressed: _done,
      style: TextButton.styleFrom(
        padding: EdgeInsets.symmetric(horizontal: phone ? 12 : 8),
        minimumSize: Size(44, phone ? 44 : 28),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      child: Text(
        'Done',
        style: _style(
          phone ? AppTypeScale.title : AppTypeScale.control,
          (phone ? AppTypeScale.title : AppTypeScale.control) + 5,
          palette.accentText,
          FontWeight.w600,
        ),
      ),
    );
  }

  Widget? _viewOnly() => _editable
      ? null
      : Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(
            'You can view this note, not change it.',
            style: _style(
              AppTypeScale.body,
              AppTypeScale.body + 5,
              context.palette.textTertiary,
            ),
          ),
        );

  @override
  Widget build(BuildContext context) =>
      widget.phone ? _phoneSheet(context) : _panel(context);

  Widget _phoneSheet(BuildContext context) {
    final palette = context.palette;
    final bottom = MediaQuery.viewInsetsOf(context).bottom;
    final safe = MediaQuery.paddingOf(context).bottom;
    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): _done},
      child: Container(
        key: const ValueKey('task-sheet'),
        decoration: BoxDecoration(
          color: palette.cardBackground,
          borderRadius: const BorderRadius.vertical(
            top: Radius.circular(AppRadii.phoneList),
          ),
        ),
        padding: EdgeInsets.only(bottom: bottom > 0 ? bottom + 12 : safe + 16),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              const SheetPill(),
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 4, 8, 0),
                child: Row(
                  children: [
                    _box(),
                    const Spacer(),
                    ?_menuButton(),
                    _doneButton(),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(52, 0, 20, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 4,
                  children: [_titleField(), ..._description(), ?_viewOnly()],
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [_when(), _repeat(), _note()],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 16, 0),
                child: _foot(),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// ⋯, opening the task's menu under it.
  Widget? _menuButton() {
    final onMenu = widget.actions.onMenu;
    if (onMenu == null) return null;
    final phone = widget.phone;
    return Builder(
      builder: (button) => CompactIconButton(
        key: const ValueKey('task-more'),
        tooltip: 'More',
        extent: phone ? 44 : SidePanelHeader.button.extent,
        radius: SidePanelHeader.button.radius,
        onPressed: () => onMenu(button),
        icon: KapyIcon(
          KapyIcons.moreHorizontalRounded,
          size: phone ? 20 : 16,
          color: context.palette.textSecondary,
        ),
      ),
    );
  }

  /// The Calendar's pane (KAP-1031): the way back and ⋯ over the task, the
  /// rest as the panel has it, in the pane's own frame and scroll.
  Widget _pane(BuildContext context, TaskEditorBack back) {
    final palette = context.palette;
    return Column(
      key: const ValueKey('task-pane'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            InkWell(
              key: const ValueKey('calendar-details-back'),
              onTap: back.onBack,
              borderRadius: BorderRadius.circular(AppRadii.small),
              child: Semantics(
                button: true,
                label: 'Back to ${back.label}',
                excludeSemantics: true,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 4,
                    children: [
                      KapyIcon(
                        KapyIcons.chevronLeftRounded,
                        size: 14,
                        color: palette.textTertiary,
                      ),
                      Text(
                        back.label,
                        style: chromeStyle(
                          size: AppTypeScale.body,
                          line: AppTypeScale.body + 4,
                          weight: AppWeight.regular,
                          color: palette.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const Spacer(),
            ?_menuButton(),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _box(),
            const SizedBox(width: 6),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(top: 3),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 6,
                  children: [_titleField(), ..._description(), ?_viewOnly()],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Padding(
          padding: const EdgeInsets.only(left: 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _when(),
              _repeat(),
              _note(),
              const SizedBox(height: 14),
              _foot(),
            ],
          ),
        ),
      ],
    );
  }

  Widget _panel(BuildContext context) {
    if (widget.back case final back?) return _pane(context, back);
    final palette = context.palette;
    final edge = BorderSide(color: palette.railBorder);
    // Over the page, in a pane of its own, its edge is the pane's.
    final floats = SidePanelDock.floats(context);
    return DecoratedBox(
      key: const ValueKey('task-panel'),
      decoration: BoxDecoration(border: floats ? null : Border(left: edge)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            key: const ValueKey('task-panel-header'),
            height: AppControlMetrics.scaleBar(context, PageToolbar.height),
            padding: const EdgeInsets.only(left: 20, right: 12),
            foregroundDecoration: BoxDecoration(border: Border(bottom: edge)),
            child: Row(
              children: [
                Text(
                  'Task',
                  style: _style(
                    AppTypeScale.body,
                    AppTypeScale.body + 5,
                    palette.textPrimary,
                  ),
                ),
                const Expanded(child: WindowDragArea(child: SizedBox.expand())),
                ?_menuButton(),
                _doneButton(),
              ],
            ),
          ),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(14, 16, 20, 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(top: 0),
                        child: _box(),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.only(top: 3),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            spacing: 6,
                            children: [
                              _titleField(),
                              ..._description(),
                              ?_viewOnly(),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Padding(
                    padding: const EdgeInsets.only(left: 6),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _when(),
                        _repeat(),
                        _note(),
                        const SizedBox(height: 14),
                        _foot(),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A quiet outlined pill: Do now, Move to the end, and Move.
class _Pill extends StatelessWidget {
  const _Pill({
    super.key,
    required this.label,
    required this.phone,
    required this.onPressed,
    this.icon,
  });

  final String label;
  final KapyIconData? icon;
  final bool phone;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final icon = this.icon;
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      onTap: onPressed,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onPressed,
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: phone ? 44 : 28),
          child: Center(
            widthFactor: 1,
            heightFactor: 1,
            child: Container(
              constraints: BoxConstraints(minHeight: phone ? 36 : 26),
              padding: EdgeInsets.symmetric(horizontal: phone ? 12 : 9),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(AppRadii.pill),
                border: Border.all(
                  color: palette.pageBorder,
                  width: AppHairline.of(context),
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (icon != null) ...[
                    KapyIcon(
                      icon,
                      size: phone ? 16 : 13,
                      color: palette.textSecondary,
                    ),
                    SizedBox(width: phone ? 6 : 5),
                  ],
                  Text(label, style: styleOf(palette)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Its words' style.
  static TextStyle styleOf(CalcPalette palette) => uiStyle(
    AppTypeScale.small,
    AppTypeScale.small + 4,
    FontWeight.w400,
    palette.textSecondary,
  );
}

/// A picture under a task, small, or a play mark when it is a video.
class TaskDetailPicture extends StatelessWidget {
  const TaskDetailPicture({
    super.key,
    required this.item,
    required this.details,
    required this.images,
    this.at,
    this.size = 72,
    this.width,
  });

  final TaskItem item;
  final TaskDetails details;
  final BlobStore? images;

  /// The mark it draws, by where that sits in the note. Without it, the
  /// first picture under the task.
  final int? at;

  /// How tall it is, and how wide too unless [width] says otherwise.
  final double size;
  final double? width;

  @override
  Widget build(BuildContext context) {
    if (!details.hasMedia) return const SizedBox.shrink();
    NoteImageRef? picture;
    var video = false;
    for (final ref in item.note.attachments) {
      final here = at == null
          ? ref.offset >= details.start && ref.offset <= details.end
          : ref.offset == at;
      if (!here) continue;
      if (ref is NoteImageRef && picture == null) picture = ref;
      if (ref is NoteVideoRef) video = true;
    }
    final store = images;
    final child = picture != null && store != null
        ? Image(
            image: NoteImageProvider(hash: picture.hash, store: store),
            width: width ?? size,
            height: size,
            fit: BoxFit.cover,
            errorBuilder: (context, error, stack) => _mark(context, video),
          )
        : _mark(context, video);
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Align(
        alignment: Alignment.centerLeft,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(AppRadii.control),
          child: SizedBox(width: width ?? size, height: size, child: child),
        ),
      ),
    );
  }

  Widget _mark(BuildContext context, bool video) => ColoredBox(
    color: context.palette.controlBackground,
    child: Center(
      child: KapyIcon(
        video ? KapyIcons.playRounded : KapyIcons.imageOutlined,
        size: 18,
        color: context.palette.textTertiary,
      ),
    ),
  );
}
