import 'dart:async';

import 'package:flutter/services.dart'
    show KeyDownEvent, KeyEvent, LogicalKeyboardKey;
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/theme.dart';
import '../../data/note.dart';
import '../../data/task_board.dart';
import '../notes_list.dart' show NotesGroupHeading;
import '../side_list_row.dart';
import 'task_choice_cards.dart';
import 'task_marks.dart';

/// Forster's own instructions for Final Version Perfected.
final Uri fvpInstructions = Uri.parse(
  'http://markforster.squarespace.com/blog/2021/11/16/'
  'the-final-version-perfected-fvp-instructions-reposted.html',
);

/// One way to narrow Tasks: Today, Done, or a note with tasks on today's list.
class TaskFilterChoice {
  const TaskFilterChoice(
    this.filter,
    this.label,
    this.count, {
    this.note,
    this.noNote = false,
  });

  final TaskFilter filter;
  final String label;
  final int count;

  /// The note whose swatch marks it; null for Today, Done and No note.
  final Note? note;

  /// The tasks with no note of their own, marked by a dashed swatch.
  final bool noNote;

  /// Names the choice's row, in the sidebar and in a phone's filter.
  String get key => switch (filter) {
    _ when noNote => 'no-note',
    TaskFilter(:final noteId?) => noteId,
    TaskFilter(done: true) => 'done',
    _ => 'all',
  };
}

/// What Tasks can be narrowed to, in the order the sidebar and a phone's
/// filter list them: Today and Done, then each note with tasks on [today]'s
/// list, the most first, with No note last. A note whose tasks all wait for
/// a later day isn't listed.
List<TaskFilterChoice> taskFilterChoices({
  required TaskBoard board,
  required List<TaskItem> today,
  required String Function(Note note) labelOf,
}) {
  final counts = <String, int>{};
  final notes = <String, Note>{};
  for (final item in today) {
    counts.update(item.note.id, (n) => n + 1, ifAbsent: () => 1);
    notes[item.note.id] = item.note;
  }
  final home = board.home;
  final homeCount = home == null ? 0 : counts.remove(home.id) ?? 0;
  final ordered = counts.keys.toList()
    ..sort((a, b) {
      final byCount = counts[b]!.compareTo(counts[a]!);
      return byCount != 0
          ? byCount
          : labelOf(
              notes[a]!,
            ).toLowerCase().compareTo(labelOf(notes[b]!).toLowerCase());
    });
  return [
    TaskFilterChoice(const TaskFilter.all(), 'Today', today.length),
    TaskFilterChoice(const TaskFilter.done(), 'Done', board.done.length),
    for (final id in ordered)
      TaskFilterChoice(
        TaskFilter.note(id),
        labelOf(notes[id]!),
        counts[id]!,
        note: notes[id],
      ),
    if (home != null && homeCount > 0)
      TaskFilterChoice(
        TaskFilter.note(home.id),
        'No note',
        homeCount,
        noNote: true,
      ),
  ];
}

/// The mark before a filter's name: Today's list, Done's tick, or the note's
/// dot, in [ink].
Widget taskFilterMark(TaskFilterChoice choice, Color ink, {double size = 16}) =>
    switch (choice) {
      TaskFilterChoice(noNote: true) => const NoteDot(note: null),
      TaskFilterChoice(:final note?) => NoteDot(note: note),
      TaskFilterChoice(filter: TaskFilter(done: true)) => KapyIcon(
        KapyIcons.checkRounded,
        size: size,
        color: ink,
      ),
      _ => KapyIcon(KapyIcons.checklistRounded, size: size, color: ink),
    };

/// The list beside Tasks: a filter, not a second list. Today, Done, then
/// each note with tasks on today's list and how many, with No note last; and
/// at its foot, where the method comes from.
class TasksSidebar extends StatelessWidget {
  const TasksSidebar({
    super.key,
    required this.board,
    required this.today,
    required this.filter,
    required this.onFilter,
    required this.labelOf,
    required this.windowBar,
    this.onGotIt,
    this.onNoteMenu,
  });

  final TaskBoard board;

  /// Today's open tasks, without those whose note waits for a later day.
  final List<TaskItem> today;
  final TaskFilter filter;
  final ValueChanged<TaskFilter> onFilter;
  final String Function(Note note) labelOf;
  final Widget windowBar;

  /// While set, "How Tasks works" sits at the foot until Got it, which
  /// calls this.
  final VoidCallback? onGotIt;

  /// A note's own menu, from a right-click or a long press on its row.
  final void Function(BuildContext context, Note note, Offset at)? onNoteMenu;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final choices = taskFilterChoices(
      board: board,
      today: today,
      labelOf: labelOf,
    );
    return NoteDotCounts(
      board: board,
      child: ColoredBox(
        color: palette.sidebarColor,
        child: SafeArea(
          right: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              windowBar,
              Expanded(
                // The rows' fill and hover are ink, which lands on the nearest
                // Material: this one, over the sidebar's colour, not the
                // window's under it.
                child: Material(
                  type: MaterialType.transparency,
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
                    children: [
                      for (final (index, choice) in choices.indexed) ...[
                        if (index == 2)
                          const Padding(
                            padding: EdgeInsets.only(top: 16, bottom: 4),
                            child: NotesGroupHeading(
                              label: 'From notes',
                              section: true,
                            ),
                          ),
                        SideListRow(
                          key: ValueKey('tasks-filter-${choice.key}'),
                          mark: taskFilterMark(
                            choice,
                            SideListRow.markInk(
                              palette,
                              selected: filter == choice.filter,
                            ),
                            size: SideListRow.markSize,
                          ),
                          label: choice.label,
                          meta: '${choice.count}',
                          selected: filter == choice.filter,
                          onPressed: () => onFilter(choice.filter),
                          onMenu: switch ((choice.note, onNoteMenu)) {
                            (final note?, final onMenu?) when !choice.noNote =>
                              (context, at) => onMenu(context, note, at),
                            _ => null,
                          },
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              if (onGotIt case final onGotIt?)
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
                  child: HowTasksWorksCard(onGotIt: onGotIt),
                ),
              const _MethodLine(),
            ],
          ),
        ),
      ),
    );
  }
}

/// "Based on Final Version Perfected by Mark Forster": a click, or Enter or
/// Space with the keyboard on it, opens "How Tasks works", so the steps stay
/// in reach once its first card is put away. Another click, Esc, or a click
/// anywhere else puts it away. A pointer passing over it opens nothing.
class _MethodLine extends StatefulWidget {
  const _MethodLine();

  static const credit = 'Based on Final Version Perfected by Mark Forster';

  @override
  State<_MethodLine> createState() => _MethodLineState();
}

class _MethodLineState extends State<_MethodLine> {
  final _portal = OverlayPortalController();
  final _link = LayerLink();
  final _region = Object();
  final _focus = FocusNode(debugLabel: 'tasks-method-line');
  bool _hovering = false;

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  void _toggle() => setState(_portal.toggle);

  /// A click takes the keyboard too, so Esc puts the card away.
  void _clicked() {
    _focus.requestFocus();
    _toggle();
  }

  void _close() {
    if (_portal.isShowing) setState(_portal.hide);
  }

  /// Esc puts the card away, and only while it is out: a closed card leaves
  /// the key to Tasks.
  KeyEventResult _escape(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.escape ||
        !_portal.isShowing) {
      return KeyEventResult.ignored;
    }
    _close();
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final open = _portal.isShowing;
    final lit = open || _hovering;
    return OverlayPortal(
      controller: _portal,
      overlayChildBuilder: (context) => CompositedTransformFollower(
        link: _link,
        targetAnchor: Alignment.topLeft,
        followerAnchor: Alignment.bottomLeft,
        offset: const Offset(-12, -4),
        child: Align(
          alignment: Alignment.bottomLeft,
          child: TapRegion(
            groupId: _region,
            child: const HowTasksWorksCard(floating: true),
          ),
        ),
      ),
      child: CompositedTransformTarget(
        link: _link,
        child: TapRegion(
          groupId: _region,
          onTapOutside: (_) => _close(),
          child: Focus(
            canRequestFocus: false,
            skipTraversal: true,
            onKeyEvent: _escape,
            child: Semantics(
              button: true,
              expanded: open,
              child: FocusableActionDetector(
                key: const ValueKey('tasks-method-line'),
                focusNode: _focus,
                mouseCursor: SystemMouseCursors.click,
                onShowHoverHighlight: (hovering) =>
                    setState(() => _hovering = hovering),
                actions: {
                  ActivateIntent: CallbackAction<ActivateIntent>(
                    onInvoke: (_) => _toggle(),
                  ),
                },
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _clicked,
                  child: Container(
                    padding: const EdgeInsets.all(16),
                    alignment: Alignment.centerLeft,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // At the largest text it wraps rather than run past
                        // the sidebar's edge.
                        Flexible(
                          child: Text(
                            _MethodLine.credit,
                            style: TextRole.meta.inColor(
                              lit
                                  ? palette.textSecondary
                                  : palette.textTertiary,
                              touch: false,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        KapyIcon(
                          KapyIcons.infoOutlined,
                          size: 14,
                          color: lit
                              ? palette.textSecondary
                              : palette.textTertiary,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// "How Tasks works": the method in four plain lines and the way to
/// Forster's own steps. On a first visit it sits at the sidebar's foot with
/// Got it; afterwards it opens from the credit.
class HowTasksWorksCard extends StatelessWidget {
  const HowTasksWorksCard({super.key, this.onGotIt, this.floating = false});

  final VoidCallback? onGotIt;

  /// Opened from the credit, over the sidebar, with a shadow.
  final bool floating;

  static const _lines = [
    'Today has one list. New tasks show under Just added first, then join '
        'the end. Do now on a task starts it at once.',
    'To choose, Tasks shows two at a time. Pick the more important one with '
        '← or →, and the next one comes in.',
    'Your last pick becomes Do now, and earlier picks wait in Up next. Not '
        'finished sends a task to the end of the list.',
    'A task left alone for two weeks asks if you still want it.',
  ];

  @override
  Widget build(BuildContext context) {
    final ink = TaskInk.of(context);
    final desk = context.palette.desk;
    final onGotIt = this.onGotIt;
    return Material(
      type: MaterialType.transparency,
      child: Container(
        key: ValueKey(floating ? 'tasks-method-card' : 'tasks-how-it-works'),
        width: floating ? 316 : null,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        decoration: BoxDecoration(
          color: floating ? desk.raised : desk.control,
          borderRadius: BorderRadius.circular(12),
          boxShadow: floating ? desk.floating : null,
        ),
        child: InkLayer(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 6,
            children: [
              Padding(
                padding: const EdgeInsets.only(bottom: 2),
                child: Semantics(
                  header: true,
                  child: Text(
                    'How Tasks works',
                    style: TextRole.body.inColor(
                      ink.text,
                      weight: AppWeight.medium,
                      touch: false,
                    ),
                  ),
                ),
              ),
              for (final line in _lines)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: 4,
                      height: 4,
                      margin: const EdgeInsets.only(top: 7),
                      decoration: BoxDecoration(
                        color: ink.sage,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        line,
                        style: TextRole.secondary.inColor(
                          ink.secondary,
                          line: 18,
                          touch: false,
                        ),
                      ),
                    ),
                  ],
                ),
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Row(
                  children: [
                    Expanded(
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: InkWell(
                          key: const ValueKey('tasks-read-fvp'),
                          onTap: () => unawaited(
                            launchUrl(
                              fvpInstructions,
                              mode: LaunchMode.externalApplication,
                            ),
                          ),
                          child: Text(
                            'Read Mark Forster’s own steps',
                            style: TextRole.secondary.inColor(
                              ink.sage,
                              weight: AppWeight.medium,
                              touch: false,
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (onGotIt != null)
                      TaskButton(
                        key: const ValueKey('tasks-got-it'),
                        semantics: 'Got it',
                        onPressed: onGotIt,
                        fill: ink.chip,
                        height: 24,
                        radius: 5,
                        children: [
                          Text(
                            'Got it',
                            style: TextRole.secondary.inColor(
                              ink.text,
                              weight: 460,
                              touch: false,
                            ),
                          ),
                        ],
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
