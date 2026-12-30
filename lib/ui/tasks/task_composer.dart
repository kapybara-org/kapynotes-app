import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/platform.dart';
import '../../core/theme.dart';
import '../../core/toast.dart';
import '../../data/note.dart';
import '../../data/task_board.dart';
import '../../data/task_index.dart' show TaskTime;
import '../../data/task_repeat.dart';
import '../context_menu.dart';
import '../editor/editor_context_menu.dart';
import '../reminders/reminder_notices.dart' show ReminderIcons;
import '../reminders/reminder_time.dart';
import 'task_choice_cards.dart';
import 'task_marks.dart';
import 'tasks_controller.dart';

/// The notes an Add row can write into: the ones with tasks this person
/// can change, [canEdit] says, with the note for tasks with no note left
/// out, as the picker offers it first as "No note".
List<Note> taskPickerNotes(
  TaskBoard board, {
  required bool Function(Note note) canEdit,
}) {
  final seen = <String>{?board.home?.id};
  return [
    for (final item in [...board.open, ...board.done])
      if (canEdit(item.note) && seen.add(item.note.id)) item.note,
  ];
}

/// Where a window's Add row starts its +, in from the row's edge, so the
/// stroke falls on the Calendar sidebar's inner edge (KAP-1094).
const double taskComposerStart = 8;

/// The + of a window's Add row.
const double taskComposerMark = 16;

/// Where a window's Add row starts its words, in from [taskComposerStart].
double get taskComposerIndent => AppPlatform.hasPointer ? 30 : 36;

/// Adding a task (Phone 2, Desktop 3): the words, and under them, while it
/// is being written, a quiet Description line, then When, the note it goes
/// into, and Add. Return in either field adds and keeps the composer for the
/// next one; Shift-Return, or a phone keyboard's return, starts a new line
/// in the description; esc leaves. On a window it rests as one row in the
/// card's colour with its note and key; on a phone it is the sheet over the
/// keyboard.
class TaskComposer extends StatelessWidget {
  const TaskComposer({
    super.key,
    required this.phone,
    required this.controller,
    required this.focus,
    required this.description,
    required this.descriptionFocus,
    required this.open,
    required this.time,
    required this.repeat,
    required this.today,
    required this.shortcut,
    required this.target,
    required this.labelOf,
    required this.choices,
    required this.onChoose,
    required this.onWhen,
    required this.onPicking,
    required this.onSubmit,
    this.onDoNow,
    required this.onLeave,
  });

  /// A phone's composer: larger words, the round arrow, and no keys.
  final bool phone;
  final TextEditingController controller;
  final FocusNode focus;
  final TextEditingController description;
  final FocusNode descriptionFocus;

  /// Whether the description, When and Add show under the words.
  final bool open;
  final TaskTime? time;

  /// How the task will repeat, for the When chip: null for one date.
  final TaskRepeat? repeat;
  final DateTime today;
  final String? shortcut;
  final Note? target;
  final String Function(Note note) labelOf;
  final List<Note> choices;
  final ValueChanged<String?> onChoose;
  final ValueChanged<BuildContext> onWhen;
  final ValueChanged<bool> onPicking;
  final VoidCallback onSubmit;

  /// Adds the task as Do now: its button beside Add while there are words,
  /// or ⌘↵ / Ctrl+↵ in the fields. That chord finishes Do now elsewhere;
  /// in the fields it never does, so the two can't be mixed up. Null
  /// leaves both out, as the Calendar's sidebar does.
  final VoidCallback? onDoNow;

  void _doNowKey() {
    if (controller.text.trim().isNotEmpty) onDoNow?.call();
  }

  /// Escape: hands the keys back to the page, so ←, → and esc reach the pair.
  final VoidCallback onLeave;

  InputDecoration _bare(String hint, TextStyle style, TaskInk ink) =>
      InputDecoration(
        isDense: true,
        filled: false,
        border: InputBorder.none,
        enabledBorder: InputBorder.none,
        focusedBorder: InputBorder.none,
        hintText: hint,
        hintStyle: style.copyWith(color: ink.quiet),
        contentPadding: EdgeInsets.zero,
      );

  /// Return in the description adds, on a window; Shift-Return falls
  /// through to the field as a new line.
  KeyEventResult _descriptionKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    if (event.logicalKey == LogicalKeyboardKey.escape) {
      onLeave();
      return KeyEventResult.handled;
    }
    final enter =
        event.logicalKey == LogicalKeyboardKey.enter ||
        event.logicalKey == LogicalKeyboardKey.numpadEnter;
    final keys = HardwareKeyboard.instance;
    if (onDoNow != null &&
        enter &&
        (AppPlatform.isMacOS ? keys.isMetaPressed : keys.isControlPressed)) {
      _doNowKey();
      return KeyEventResult.handled;
    }
    if (phone || !enter || keys.isShiftPressed) {
      return KeyEventResult.ignored;
    }
    onSubmit();
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final ink = TaskInk.of(context);
    final focused = focus.hasFocus || descriptionFocus.hasFocus;
    final words = phone
        ? TextRole.title.inColor(
            ink.text,
            weight: AppWeight.medium,
            touch: true,
          )
        : TextRole.body.inColor(ink.text, touch: false);
    final quiet = phone
        ? TextRole.body.inColor(ink.secondary, touch: true)
        : TextRole.body.inColor(ink.secondary, touch: false);
    final title = CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): onLeave,
        if (onDoNow != null)
          SingleActivator(
            LogicalKeyboardKey.enter,
            meta: AppPlatform.isMacOS,
            control: !AppPlatform.isMacOS,
          ): _doNowKey,
      },
      child: TextField(
        key: const ValueKey('tasks-add-field'),
        contextMenuBuilder: kapyTextFieldMenu,
        controller: controller,
        focusNode: focus,
        onSubmitted: (_) => onSubmit(),
        onEditingComplete: () {},
        textInputAction: TextInputAction.done,
        cursorColor: ink.sage,
        style: words,
        decoration: _bare(phone ? 'Add a task' : 'Add a task…', words, ink)
            .copyWith(
              contentPadding: EdgeInsets.symmetric(
                vertical: phone || open ? 0 : 11,
              ),
            ),
      ),
    );
    final details = Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: _descriptionKey,
      child: TextField(
        key: const ValueKey('tasks-add-description'),
        contextMenuBuilder: kapyTextFieldMenu,
        controller: description,
        focusNode: descriptionFocus,
        minLines: 1,
        maxLines: phone ? 4 : 6,
        keyboardType: TextInputType.multiline,
        textInputAction: TextInputAction.newline,
        cursorColor: ink.sage,
        style: quiet,
        decoration: _bare('Description', quiet, ink),
      ),
    );
    Widget picker(double maxWidth, {bool boxed = true}) => _NotePicker(
      fields: [(focus, controller), (descriptionFocus, description)],
      target: target,
      labelOf: labelOf,
      choices: choices,
      onChoose: onChoose,
      onPicking: onPicking,
      chevron: true,
      phone: phone,
      maxWidth: maxWidth,
      boxed: boxed,
    );
    final time = this.time;
    final when = Builder(
      builder: (chip) => _WhenChip(
        phone: phone,
        label: time == null
            ? null
            : repeat != null
            ? '${repeat!.short} ${minuteTime(time.minute)}'
            : listWhen(time.day, time.minute, today: today),
        repeats: time != null && repeat != null,
        onPressed: () => onWhen(chip),
      ),
    );
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final ready = controller.text.trim().isNotEmpty;
        final add = _AddButton(phone: phone, ready: ready, onPressed: onSubmit);
        final onDoNow = this.onDoNow;
        Widget? doNow({bool chord = true}) => ready && onDoNow != null
            ? Padding(
                padding: EdgeInsets.only(right: phone ? 4 : 6),
                child: _DoNowButton(
                  phone: phone,
                  chord: chord,
                  onPressed: onDoNow,
                ),
              )
            : null;
        if (phone) {
          // The title keeps its place as the rest opens around it, so the
          // field the + focused keeps its keyboard.
          return Column(
            key: const ValueKey('tasks-add-row'),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: open
                    ? const EdgeInsets.fromLTRB(4, 10, 4, 0)
                    : const EdgeInsets.symmetric(horizontal: 4, vertical: 11),
                child: title,
              ),
              if (open) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 6, 4, 4),
                  child: details,
                ),
                LayoutBuilder(
                  builder: (context, constraints) {
                    // At large text the chips stand one over the other, so
                    // the note keeps its whole name (KAP-468).
                    if (MediaQuery.textScalerOf(context).scale(13) > 13 * 1.5) {
                      return Row(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                when,
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 8),
                                  child: picker(constraints.maxWidth - 52),
                                ),
                              ],
                            ),
                          ),
                          ?doNow(),
                          add,
                        ],
                      );
                    }
                    return Row(
                      children: [
                        when,
                        const SizedBox(width: 8),
                        Expanded(
                          child: Align(
                            alignment: AlignmentDirectional.centerStart,
                            child: picker(
                              math.min(
                                180,
                                constraints.maxWidth * taskMarkShare,
                              ),
                            ),
                          ),
                        ),
                        ?doNow(),
                        add,
                      ],
                    );
                  },
                ),
              ],
            ],
          );
        }
        final indent = taskComposerIndent;
        return Container(
          key: const ValueKey('tasks-add-row'),
          constraints: const BoxConstraints(minHeight: 40),
          padding: EdgeInsets.fromLTRB(
            taskComposerStart,
            open ? 11 : 0,
            8,
            open ? 8 : 0,
          ),
          decoration: BoxDecoration(
            color: ink.card,
            borderRadius: BorderRadius.circular(AppRadii.control),
          ),
          // Written in, it takes the focused field's edge (Desktop 3).
          foregroundDecoration: focused
              ? BoxDecoration(
                  borderRadius: BorderRadius.circular(AppRadii.control),
                  border: Border.all(
                    color: context.palette.accent.withValues(alpha: 0.4),
                  ),
                )
              // Always a decoration, so the fields keep their place in
              // the tree as focus comes and goes: a thin line round it.
              : taskContrastEdge(context, AppRadii.control) ??
                    BoxDecoration(
                      borderRadius: BorderRadius.circular(AppRadii.control),
                      border: Border.all(
                        color: context.palette.separator,
                        width: AppHairline.of(context),
                      ),
                    ),
          // Closed, its words and its note sit in the middle of the row; in
          // a row too narrow for both, the note goes under the words.
          child: LayoutBuilder(
            builder: (context, box) {
              final under =
                  !open &&
                  box.maxWidth <
                      MediaQuery.textScalerOf(context).scale(_besideLeast);
              // At rest the note is words alone; its tile comes under the
              // pointer, and once the row is in use.
              final resting = picker(
                under
                    ? math.max(0.0, box.maxWidth - indent + _pickerInset)
                    : 200,
                boxed: false,
              );
              return Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      KapyIcon(
                        KapyIcons.addRounded,
                        size: taskComposerMark,
                        color: focused ? ink.sage : ink.quiet,
                      ),
                      SizedBox(width: indent - taskComposerMark),
                      Expanded(child: title),
                      if (!open && !under) ...[
                        const SizedBox(width: 8),
                        resting,
                        if (shortcut != null) ...[
                          const SizedBox(width: 10),
                          TaskKey(shortcut!),
                        ],
                      ],
                    ],
                  ),
                  if (under)
                    Padding(
                      padding: EdgeInsets.only(
                        left: indent - _pickerInset,
                        bottom: 6,
                      ),
                      child: Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: resting,
                      ),
                    ),
                  if (open) ...[
                    Padding(
                      padding: EdgeInsets.only(left: indent, top: 6, bottom: 8),
                      child: details,
                    ),
                    Padding(
                      padding: EdgeInsets.only(left: indent - 2),
                      // Narrow, Do now leaves its chord to ↵ Add's side.
                      child: LayoutBuilder(
                        builder: (context, box) => Row(
                          children: [
                            when,
                            const SizedBox(width: 6),
                            Expanded(
                              child: Align(
                                alignment: AlignmentDirectional.centerStart,
                                child: picker(200),
                              ),
                            ),
                            ?doNow(chord: box.maxWidth >= 480),
                            add,
                          ],
                        ),
                      ),
                    ),
                  ],
                ],
              );
            },
          ),
        );
      },
    );
  }

  /// The narrowest a window's closed row keeps its note beside its words.
  static const double _besideLeast = 200;

  /// How far a note chip's swatch sits in from its tile's edge.
  static const double _pickerInset = 9;
}

/// When, on the composer: an outlined chip until a time is chosen, then
/// filled with it.
class _WhenChip extends StatelessWidget {
  const _WhenChip({
    required this.phone,
    required this.label,
    required this.onPressed,
    this.repeats = false,
  });

  final bool phone;

  /// The time chosen, as the list writes it, or null for none yet.
  final String? label;

  /// Whether the time repeats: the chip leads with the repeat mark, and
  /// [label] says the rule and the time.
  final bool repeats;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final ink = TaskInk.of(context);
    final label = this.label;
    final on = label != null;
    final radius = phone ? 7.0 : 6.0;
    final ink2 = on ? ink.text : ink.secondary;
    return Semantics(
      button: true,
      label: on ? 'When, $label' : 'When',
      excludeSemantics: true,
      onTap: onPressed,
      child: InkWell(
        key: const ValueKey('tasks-add-when'),
        canRequestFocus: false,
        borderRadius: BorderRadius.circular(radius),
        onTap: onPressed,
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: phone ? 44 : 28),
          child: Center(
            widthFactor: 1,
            heightFactor: 1,
            child: Container(
              constraints: BoxConstraints(minHeight: phone ? 30 : 28),
              padding: EdgeInsets.symmetric(horizontal: phone ? 10 : 9),
              decoration: BoxDecoration(
                color: on ? ink.fill : null,
                borderRadius: BorderRadius.circular(radius),
                border: on
                    ? null
                    : Border.all(
                        color: ink.hairline,
                        width: AppHairline.of(context),
                      ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  KapyIcon(
                    repeats ? ReminderIcons.repeat : KapyIcons.calendarOutlined,
                    size: phone ? 15 : 13,
                    color: ink2,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    label ?? 'When',
                    style: phone
                        ? TextRole.body.inColor(ink2, touch: false)
                        : TextRole.secondary.inColor(ink2, touch: false),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Do now, beside Add while there are words: the task is added and
/// starts at once. A window prints its chord, as ↵ Add does.
class _DoNowButton extends StatelessWidget {
  const _DoNowButton({
    required this.phone,
    required this.onPressed,
    this.chord = true,
  });

  final bool phone;
  final VoidCallback onPressed;
  final bool chord;

  @override
  Widget build(BuildContext context) {
    final ink = TaskInk.of(context);
    final chord = phone || !AppPlatform.hasPointer || !this.chord
        ? null
        : AppPlatform.isMacOS
        ? '⌘↵'
        : 'Ctrl+↵';
    return Semantics(
      button: true,
      label: 'Add as Do now',
      excludeSemantics: true,
      onTap: onPressed,
      child: GestureDetector(
        key: const ValueKey('tasks-add-do-now'),
        behavior: HitTestBehavior.opaque,
        onTap: onPressed,
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: phone ? 44 : 28),
          child: Center(
            widthFactor: 1,
            heightFactor: 1,
            child: Container(
              height: phone ? 34 : 26,
              padding: const EdgeInsets.symmetric(horizontal: 9),
              decoration: BoxDecoration(
                color: ink.fill,
                borderRadius: BorderRadius.circular(phone ? 17 : 6),
              ),
              alignment: Alignment.center,
              child: Text(
                chord == null ? 'Do now' : '$chord Do now',
                style: TextRole.secondary.inColor(
                  ink.secondary,
                  weight: AppWeight.medium,
                  touch: false,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Add: the round arrow on a phone, grey until there are words to add,
/// then orange; on a window a quiet ↵ Add, as Return does it.
class _AddButton extends StatelessWidget {
  const _AddButton({
    required this.phone,
    required this.ready,
    required this.onPressed,
  });

  final bool phone;
  final bool ready;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final ink = TaskInk.of(context);
    final size = phone ? 34.0 : 26.0;
    return Semantics(
      button: true,
      enabled: ready,
      label: 'Add task',
      excludeSemantics: true,
      onTap: ready ? onPressed : null,
      child: GestureDetector(
        key: const ValueKey('tasks-add-button'),
        behavior: HitTestBehavior.opaque,
        onTap: ready ? onPressed : null,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minWidth: phone ? 44 : size,
            minHeight: phone ? 44 : 28,
          ),
          child: Center(
            widthFactor: 1,
            heightFactor: 1,
            child: Container(
              height: size,
              width: phone ? size : null,
              padding: phone ? null : const EdgeInsets.symmetric(horizontal: 9),
              decoration: BoxDecoration(
                color: ready && phone ? palette.accentFill : ink.fill,
                borderRadius: BorderRadius.circular(phone ? size / 2 : 6),
              ),
              alignment: Alignment.center,
              child: phone
                  ? KapyIcon(
                      KapyIcons.arrowUpRounded,
                      size: 18,
                      color: ready ? palette.onAccent : ink.quiet,
                    )
                  : Text(
                      '↵ Add',
                      style: TextRole.secondary.inColor(
                        ready ? ink.secondary : ink.quiet,
                        weight: AppWeight.medium,
                        touch: false,
                      ),
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Move: the note picker under [anchor], offering the notes [tasks] keeps
/// tasks in that this person can change, then the task goes to the note
/// chosen, with Undo in the toast. Returns its id there.
Future<String?> moveTaskToNote(
  BuildContext anchor,
  TasksController tasks,
  TaskItem item, {
  required String Function(Note note) labelOf,
}) async {
  final board = tasks.read();
  final here = board.isHome(item) ? null : item.note.id;
  final seen = <String>{?board.home?.id, item.note.id};
  final choice = await pickTaskNote(
    anchor,
    choices: [
      for (final task in [...board.open, ...board.done])
        if (tasks.canEdit(task.note) && seen.add(task.note.id)) task.note,
    ],
    labelOf: labelOf,
    leaveOut: here == null ? const {''} : const {},
  );
  if (choice == null || !anchor.mounted) return null;
  final to = choice.isEmpty ? null : choice;
  if (to == here) return null;
  final overlay = Overlay.maybeOf(anchor, rootOverlay: true);
  final moved = await tasks.moveTo(item, to);
  if (moved == null || overlay == null) return null;
  final target = to == null ? null : tasks.notes.byId(to);
  Toast.showOn(
    overlay,
    target == null ? 'Moved to No note' : 'Moved to “${labelOf(target)}”',
    action: 'Undo',
    onAction: () => unawaited(moved.undo()),
  );
  return moved.id;
}

/// The notes a task can go into, as a menu under [anchor]: No note, then
/// [choices]. Returns the note's id, '' for No note, or null when nothing
/// was picked. [leaveOut] holds the choices not to offer.
Future<String?> pickTaskNote(
  BuildContext anchor, {
  required List<Note> choices,
  required String Function(Note note) labelOf,
  Set<String> leaveOut = const {},
}) {
  final box = anchor.findRenderObject() as RenderBox?;
  if (box == null) return Future.value();
  Widget row(Note? note) => Row(
    children: [
      NoteSwatch(note: note),
      const SizedBox(width: 10),
      Expanded(
        child: Text(
          note == null ? 'No note' : labelOf(note),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
    ],
  );
  return showKapyContextMenu<String>(
    context: anchor,
    useRootNavigator: true,
    requestFocus: false,
    globalPosition: box.localToGlobal(Offset(0, box.size.height + 4)),
    items: [
      if (!leaveOut.contains(''))
        PopupMenuItem(
          key: const ValueKey('task-note-choice-none'),
          value: '',
          height: AppControlMetrics.menuRow(),
          child: row(null),
        ),
      for (final note in choices)
        if (!leaveOut.contains(note.id))
          PopupMenuItem(
            key: ValueKey('task-note-choice-${note.id}'),
            value: note.id,
            height: AppControlMetrics.menuRow(),
            child: row(note),
          ),
    ],
  );
}

/// Which note a new task goes into. Opens in one click, and once the menu is
/// closed, by a pick or not, the keys are back in whichever of [fields] had
/// them, with the cursor where it was (a desktop field would select all it
/// holds as it takes focus, and the next key would replace it), so Enter
/// adds and typing goes on.
class _NotePicker extends StatefulWidget {
  const _NotePicker({
    required this.fields,
    required this.target,
    required this.labelOf,
    required this.choices,
    required this.onChoose,
    required this.chevron,
    required this.phone,
    required this.maxWidth,
    this.boxed = true,
    this.onPicking,
  });

  /// Whether its tile shows when the pointer isn't over it: not on a
  /// window's Add row at rest, where it is its words alone unless
  /// Increase contrast is on.
  final bool boxed;

  /// Told when the menu opens and closes.
  final ValueChanged<bool>? onPicking;

  final Note? target;

  /// The add row's fields, the title first and then the description.
  final List<(FocusNode, TextEditingController)> fields;
  final String Function(Note note) labelOf;
  final List<Note> choices;
  final ValueChanged<String?> onChoose;
  final bool chevron;

  /// Whether this sits in a phone's row, where a target is 44 pt tall.
  final bool phone;

  /// The widest the chip grows, so the field beside it keeps most of the row.
  final double maxWidth;

  @override
  State<_NotePicker> createState() => _NotePickerState();
}

class _NotePickerState extends State<_NotePicker> {
  /// The field that held focus as the pointer went down on the chip, which
  /// on a desktop already took it away by the time the menu opens.
  (FocusNode, TextEditingController)? _held;
  bool _pressed = false;
  bool _hovered = false;

  (FocusNode, TextEditingController)? _focused() {
    for (final field in widget.fields) {
      if (field.$1.hasFocus) return field;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final ink = TaskInk.of(context);
    final target = widget.target;
    final radius = widget.phone ? 7.0 : AppRadii.pill;
    // Increase contrast keeps every control's edge in sight, at rest too.
    final edge = taskContrastEdge(context, radius);
    final boxed = widget.boxed || _hovered || edge != null;
    return Tooltip(
      message: 'Add to a note',
      child: Listener(
        onPointerDown: (_) {
          _pressed = true;
          _held = _focused();
        },
        child: InkWell(
          key: const ValueKey('tasks-note-picker'),
          canRequestFocus: false,
          borderRadius: BorderRadius.circular(radius),
          onHover: (on) => setState(() => _hovered = on),
          onTap: () => _open(context),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: widget.phone ? 44 : 28),
            child: Center(
              widthFactor: 1,
              heightFactor: 1,
              child: Container(
                constraints: BoxConstraints(
                  minHeight: widget.phone ? 30 : 28,
                  maxWidth: widget.maxWidth,
                ),
                padding: EdgeInsets.only(
                  left: widget.phone ? 10 : TaskComposer._pickerInset,
                  right: widget.phone ? 10 : 8,
                ),
                decoration: BoxDecoration(
                  color: boxed ? ink.fill : null,
                  borderRadius: BorderRadius.circular(radius),
                ),
                foregroundDecoration: edge,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    NoteSwatch(
                      note: target,
                      size: widget.phone ? 16 : 8,
                      round: widget.phone,
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        target == null ? 'No note' : widget.labelOf(target),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: widget.phone
                            ? TextRole.body.inColor(ink.secondary, touch: false)
                            : TextRole.secondary.inColor(
                                ink.secondary,
                                touch: false,
                              ),
                      ),
                    ),
                    if (widget.chevron) ...[
                      const SizedBox(width: 6),
                      KapyIcon(
                        KapyIcons.chevronDownRounded,
                        size: 12,
                        color: ink.quiet,
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _open(BuildContext context) {
    final held = _pressed ? _held : _focused();
    _pressed = false;
    _held = null;
    final cursor = held == null
        ? null
        : held.$2.selection.isValid
        ? held.$2.selection
        : TextSelection.collapsed(offset: held.$2.text.length);
    widget.onPicking?.call(true);
    unawaited(
      pickTaskNote(
        context,
        choices: widget.choices,
        labelOf: widget.labelOf,
      ).then((choice) {
        widget.onPicking?.call(false);
        if (choice != null) widget.onChoose(choice.isEmpty ? null : choice);
        if (!mounted || held == null || cursor == null) return;
        final (focus, controller) = held;
        focus.requestFocus();
        scheduleMicrotask(() {
          if (cursor.end <= controller.text.length) {
            controller.selection = cursor;
          }
        });
      }),
    );
  }
}
