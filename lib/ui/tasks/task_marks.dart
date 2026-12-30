import 'package:material_ui/material_ui.dart';

import '../../core/theme.dart';
import '../../data/note.dart';
import '../../data/task_board.dart';
import '../../data/task_repeat.dart';
import '../checklist_pie.dart';
import '../reminders/reminder_notices.dart';
import '../reminders/reminder_time.dart';
import '../../sync/spaces.dart';
import '../tag_colours.dart';

/// How faint a task's box is drawn on a note shared to view only, where it
/// takes no tap.
const double lockedBoxOpacity = 0.4;

/// A task's tick wherever a task is ticked, as every Refine D · v2 board
/// draws it (2L9H-0, 2MND-0): a 16 px circle with a 1.5 px ring, filled with
/// the accent and a white tick once done. A phone's Tasks list draws it at
/// 20, as the phone's Tasks board does.
class TaskTick extends StatelessWidget {
  const TaskTick({super.key, required this.done, this.size = 16});

  final bool done;
  final double size;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: done ? palette.accentFill : null,
        border: done
            ? null
            : Border.all(color: palette.checkboxBorder, width: 1.5),
        shape: BoxShape.circle,
      ),
      child: done
          ? KapyIcon(
              KapyIcons.checkRounded,
              size: size * 0.75,
              color: palette.onAccent,
            )
          : null,
    );
  }
}

/// What the Tasks sidebar narrows the page to: every open task, the Done
/// view, or one note's tasks.
@immutable
class TaskFilter {
  const TaskFilter.all() : noteId = null, done = false;
  const TaskFilter.done() : noteId = null, done = true;
  const TaskFilter.note(String this.noteId) : done = false;

  final String? noteId;
  final bool done;

  @override
  bool operator ==(Object other) =>
      other is TaskFilter && other.noteId == noteId && other.done == done;

  @override
  int get hashCode => Object.hash(noteId, done);
}

/// A note's name on a task's mark, with its space's name after it when that
/// name exists.
///
/// A personal space has no name of its own, and a team space can arrive
/// without one. [Space.name] is null in both cases. Printing it anyway shows
/// "Title · null" beside the task, on the Tasks list, on phones, and in ⌘K.
String taskNoteLabel(Note note, Space? space) {
  final name = space?.name?.trim();
  if (name == null || name.isEmpty) return note.name;
  return '${note.name} · $name';
}

/// A quiet mark that a task has details: lines for words, a picture mark for
/// a picture or a video. Never a dot, so it cannot be read as a tag.
class TaskDetailsIcon extends StatelessWidget {
  const TaskDetailsIcon({super.key, required this.item});

  final TaskItem item;

  @override
  Widget build(BuildContext context) {
    final details = item.details;
    if (details == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(left: 8),
      child: Tooltip(
        message: details.hasVideo
            ? 'Has a picture or video'
            : details.hasPicture
            ? 'Has a picture'
            : 'Has a description',
        child: KapyIcon(
          details.hasMedia ? KapyIcons.imageOutlined : KapyIcons.alignLeft,
          size: 14,
          color: context.palette.textTertiary,
        ),
      ),
    );
  }
}

/// A task's time as its row shows it, its day alone when it has no hour
/// ("Tomorrow"), or null when it has no date.
String? taskListTime(TaskItem item, DateTime now) => switch (item.entry.due) {
  (:final day, time: final time?) => listWhen(
    day,
    time.minute,
    today: dateOnly(now),
  ),
  (:final day, time: null) => reminderDay(day, today: dateOnly(now)),
  null => null,
};

/// Whether [item]'s time has gone by with it still open: its hour has
/// passed, or with no hour its day has. Its time then reads in the danger
/// colour, as on the calendar.
bool taskOverdue(TaskItem item, DateTime now) => switch (item.entry.due) {
  (:final day, time: final time?) => atMinute(day, time.minute).isBefore(now),
  (:final day, time: null) => day.isBefore(dateOnly(now)),
  null => false,
};

/// An open task's time on a card's quiet line, as its row in Up next says
/// it: after the note, in the line's [style], the danger colour once it has
/// gone by, then the repeat mark. Nothing for a task with no date.
List<Widget> taskCardTime(
  BuildContext context,
  TaskItem item,
  DateTime now,
  TextStyle style, {
  required bool afterNote,
}) {
  final time = item.line.done ? null : taskListTime(item, now);
  if (time == null) return const [];
  return [
    if (afterNote) const SizedBox(width: 6),
    Text(
      afterNote ? '·  $time' : time,
      key: const ValueKey('task-card-time'),
      maxLines: 1,
      style: taskOverdue(item, now)
          ? style.copyWith(color: context.palette.desk.overdue)
          : style,
    ),
    if (item.entry.repeating case final rule?) ...[
      const SizedBox(width: 4),
      RepeatMark(rule: rule, color: style.color!),
    ],
  ];
}

/// The repeat mark: 14 px, right after a task's time, in the time's own
/// [color]. A screen reader reads the rule, "Repeats every Friday", after
/// the time; a pointer's tooltip says the same.
class RepeatMark extends StatelessWidget {
  const RepeatMark({
    super.key,
    required this.rule,
    required this.color,
    this.size = 14,
  });

  final TaskRepeat rule;
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    final label = 'Repeats ${rule.midSentence}';
    return Tooltip(
      message: label,
      excludeFromSemantics: true,
      child: Semantics(
        label: label,
        child: KapyIcon(ReminderIcons.repeat, size: size, color: color),
      ),
    );
  }
}

/// The interface face: every label, every title and every task's words.
TextStyle uiStyle(
  double size,
  double line,
  FontWeight weight,
  Color color, {
  double? axis,
  bool tabular = false,
}) => chromeStyle(
  size: size,
  line: line,
  weight: axis ?? AppWeight.axisOf(weight),
  color: color,
  tabular: tabular,
);

/// A source mark, a date, a count: interface face, regular weight, quiet.
TextStyle metaStyle(
  double size,
  double line,
  Color color, {
  bool tabular = false,
}) => uiStyle(size, line, FontWeight.w400, color, tabular: tabular);

/// A note's quiet mark: its first tag's dot colour, as a small square, or a
/// plain one when it has no coloured tag. A dashed one stands for no note.
/// [round] draws it as a circle, as a phone's add bar does (2NTB-0).
class NoteSwatch extends StatelessWidget {
  const NoteSwatch({
    super.key,
    required this.note,
    this.size = 10,
    this.round = false,
  });

  final Note? note;
  final double size;
  final bool round;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final note = this.note;
    final radius = round
        ? size / 2
        : size >= 14
        ? 4.0
        : size <= 8
        ? 2.0
        : 3.0;
    if (note == null) {
      return CustomPaint(
        size: Size.square(size),
        painter: round
            ? _DashedSquare(palette.textTertiary, radius, width: 1.5)
            : _DashedSquare(palette.checkboxBorder, radius),
      );
    }
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color:
            TagMarks.of(context, note.id).firstOrNull?.colour?.dot(palette) ??
            palette.switchTrackOff,
        border: size <= 8
            ? null
            : Border.all(color: palette.textPrimary.withAlpha(0x24)),
        borderRadius: BorderRadius.circular(radius),
      ),
    );
  }
}

/// A note's one mark (KAP-1067): a small round dot in its first tag's
/// colour, grey with no coloured tag, which becomes a pie in that colour
/// once one of its to-dos is done, [done] of [total]. A dashed ring stands
/// for no note. It takes a 10 px slot, the dot [DeskRoles.tagDot] in it.
class NoteDot extends StatelessWidget {
  const NoteDot({super.key, required this.note, this.done, this.total});

  final Note? note;

  /// How many of the note's to-dos are done, of [total]; from the nearest
  /// [NoteDotCounts] when not given.
  final int? done;
  final int? total;

  static const double slot = 10;

  /// The colour [note]'s mark takes: its first tag's, or grey.
  static Color colourOf(BuildContext context, Note note) {
    final palette = context.palette;
    return TagMarks.of(context, note.id).firstOrNull?.colour?.dot(palette) ??
        palette.checkboxBorder;
  }

  @override
  Widget build(BuildContext context) {
    final note = this.note;
    final counts = note == null || (this.done != null && this.total != null)
        ? null
        : NoteDotCounts.of(context, note.id);
    final done = this.done ?? counts?.done ?? 0;
    final total = this.total ?? counts?.total ?? 0;
    final Widget mark;
    if (note == null) {
      mark = CustomPaint(
        size: const Size.square(DeskRoles.tagDot + 1),
        painter: _DashedSquare(
          context.palette.textTertiary,
          (DeskRoles.tagDot + 1) / 2,
        ),
      );
    } else if (done > 0 && total > 0) {
      final colour = colourOf(context, note);
      mark = ClockPie(
        key: const ValueKey('note-dot-pie'),
        share: done / total,
        fill: colour,
        track: colour,
        size: slot,
      );
    } else {
      mark = Container(
        key: const ValueKey('note-dot'),
        width: DeskRoles.tagDot,
        height: DeskRoles.tagDot,
        decoration: BoxDecoration(
          color: colourOf(context, note),
          shape: BoxShape.circle,
        ),
      );
    }
    return ExcludeSemantics(
      child: SizedBox.square(
        dimension: slot,
        child: Center(child: mark),
      ),
    );
  }
}

/// Each note's to-dos on [board], done and in all, for the [NoteDot]s
/// under it: a note's dot turns into a pie once one of them is done.
class NoteDotCounts extends InheritedWidget {
  const NoteDotCounts({super.key, required this.board, required super.child});

  final TaskBoard board;

  /// Each board's counts by note, made once however many dots read them.
  static final _counts = Expando<Map<String, ({int done, int total})>>();

  static ({int done, int total})? of(BuildContext context, String noteId) {
    final board = context
        .dependOnInheritedWidgetOfExactType<NoteDotCounts>()
        ?.board;
    if (board == null) return null;
    final counts = _counts[board] ??= _count(board);
    return counts[noteId] ?? (done: 0, total: 0);
  }

  static Map<String, ({int done, int total})> _count(TaskBoard board) {
    final counts = <String, ({int done, int total})>{};
    for (final item in board.done) {
      final (:done, :total) = counts[item.note.id] ?? (done: 0, total: 0);
      counts[item.note.id] = (done: done + 1, total: total + 1);
    }
    for (final item in board.open) {
      final (:done, :total) = counts[item.note.id] ?? (done: 0, total: 0);
      counts[item.note.id] = (done: done, total: total + 1);
    }
    return counts;
  }

  @override
  bool updateShouldNotify(NoteDotCounts old) => !identical(old.board, board);
}

class _DashedSquare extends CustomPainter {
  _DashedSquare(this.color, this.radius, {this.width = 1});

  final Color color;
  final double radius;
  final double width;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = width;
    final outline = Path()
      ..addRRect(
        RRect.fromRectAndRadius(
          (Offset.zero & size).deflate(width / 2),
          Radius.circular(radius),
        ),
      );
    for (final metric in outline.computeMetrics()) {
      for (var at = 0.0; at < metric.length; at += 4) {
        canvas.drawPath(metric.extractPath(at, at + 2), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_DashedSquare old) =>
      old.color != color || old.radius != radius || old.width != width;
}

/// The note a task lives in, at the end of its row: its dot and its name.
class NoteMark extends StatelessWidget {
  const NoteMark({
    super.key,
    required this.note,
    required this.label,
    this.onPressed,
  });

  final Note note;
  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Tooltip(
      message: 'Open $label',
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(AppRadii.control),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 24),
          child: Padding(
            padding: const EdgeInsets.only(right: 2),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                NoteDot(note: note),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextRole.secondary.inColor(
                      palette.textSecondary,
                      touch: false,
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
}
