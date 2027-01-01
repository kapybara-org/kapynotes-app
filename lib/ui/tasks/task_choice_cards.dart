import 'dart:math' as math;

import 'package:flutter/services.dart';

import 'package:material_ui/material_ui.dart';

import '../../core/haptics.dart';
import '../../core/platform.dart';
import '../../core/theme.dart';
import '../../data/blob_store.dart';
import '../../data/task_board.dart';
import '../checklist_pie.dart';
import '../sidebar_timestamp.dart';
import 'task_choice.dart';
import 'task_marks.dart';
import 'task_sheet.dart';

/// The Tasks boards' colours (KAPY-62, row D; Refine D v2), each the nearest
/// of the palette's own. In dark, the few the palette has no role for are
/// steps off the well, worked out from the neutral ladder's steps.
class TaskInk {
  const TaskInk._({
    required this.card,
    required this.ring,
    required this.fill,
    required this.raised,
    required this.lifted,
    required this.rowHover,
    required this.chip,
    required this.text,
    required this.secondary,
    required this.quiet,
    required this.sage,
    required this.mark,
    required this.doneFill,
    required this.doneInk,
    required this.quietOnLift,
    required this.edge,
    required this.keyEdge,
    required this.hairline,
  });

  factory TaskInk.of(BuildContext context) {
    final palette = context.palette;
    final contrast = palette.increasedContrast;
    if (palette.brightness == Brightness.dark) {
      final well = palette.wellBackground;
      final text = palette.textPrimary;
      Color step(Color toward, double amount) => Color(
        Color.alphaBlend(toward.withValues(alpha: amount), well).toARGB32(),
      );
      final chip = step(text, 0.0817);
      final doneFill = step(palette.accentText, 0.09);
      Color legible(Color ink, Color ground) {
        double luminance(Color c) => c.computeLuminance() + 0.05;
        var shown = ink;
        for (
          var step = 0;
          step < 20 &&
              luminance(text) > luminance(shown) &&
              luminance(shown) / luminance(ground) < 4.5;
          step++
        ) {
          shown = Color.lerp(shown, text, 0.1)!;
        }
        return shown;
      }

      final secondary = legible(palette.textSecondary, chip);
      return TaskInk._(
        card: palette.cardBackground,
        ring: contrast ? palette.controlBorder : const Color(0x12FFFFFF),
        fill: palette.controlBackground,
        raised: step(text, 0.05),
        lifted: step(text, 0.06),
        rowHover: palette.hover,
        chip: chip,
        text: text,
        secondary: secondary,
        quiet: palette.textTertiary,
        sage: legible(palette.accentText, palette.cardBackground),
        mark: palette.selectedBorder,
        doneFill: doneFill,
        doneInk: legible(palette.accentText, doneFill),
        quietOnLift: secondary,
        edge: contrast ? palette.controlBorder : text.withAlpha(0x14),
        keyEdge: contrast ? palette.checkboxBorder : text.withAlpha(0x24),
        hairline: palette.separator,
      );
    }
    return TaskInk._(
      card: palette.cardBackground,
      ring: contrast ? palette.controlBorder : const Color(0x0F000000),
      fill: palette.controlBackground,
      raised: palette.cardBackground,
      lifted: palette.sidebarBackground,
      rowHover: palette.hover,
      chip: palette.selectedBackground,
      text: palette.textPrimary,
      secondary: palette.textSecondary,
      quiet: palette.textTertiary,
      sage: palette.accentText,
      mark: palette.selectedBorder,
      doneFill: palette.accentFill,
      doneInk: palette.onAccent,
      quietOnLift: palette.textTertiary,
      edge: palette.controlBorder,
      keyEdge: palette.keycapBorder,
      hairline: palette.separator,
    );
  }

  /// A Tasks card: Do now, the pair and the add row sit in the card colour.
  final Color card;

  /// The card's 0.5 px ring.
  final Color ring;

  /// A control's fill on a card: a pair's choice, Done, the note picker.
  final Color fill;
  final Color raised;
  final Color lifted;
  final Color rowHover;
  final Color chip;
  final Color text;
  final Color secondary;
  final Color quiet;
  final Color sage;

  /// The outline round a card under the pointer, a picked one or the key's.
  final Color mark;
  final Color doneFill;

  /// The phone's Done on [doneFill]: the accent on its wash in dark, white on
  /// the filled orange in light, where no wash keeps the accent at 4.5 : 1.
  final Color doneInk;

  /// Quiet words on a lift (a button, a chip, a choice): the quiet ink in
  /// light, the secondary in dark, where the quiet ink on a lift reads under
  /// 4.5 : 1.
  final Color quietOnLift;
  final Color edge;
  final Color keyEdge;
  final Color hairline;
}

/// A Tasks card as Refine D v2 draws Do now (2L9H-0, 2L2Y-0, 2MND-0): the
/// card colour with a 0.5 px ring just outside it, and in light a faint
/// shadow under it.
BoxDecoration taskCard(BuildContext context) {
  final ink = TaskInk.of(context);
  return BoxDecoration(
    color: ink.card,
    borderRadius: BorderRadius.circular(14),
    boxShadow: [
      if (context.palette.brightness == Brightness.light)
        const BoxShadow(
          color: Color(0x0A000000),
          offset: Offset(0, 1),
          blurRadius: 2,
        ),
      BoxShadow(color: ink.ring, spreadRadius: 0.5),
    ],
  );
}

/// Increase contrast's 1 px outline for a Tasks control of [radius], drawn
/// over it so nothing moves. Null with Increase contrast off.
/// How wide [text] runs on one line in [style] at the window's text size.
double _lineWidth(BuildContext context, String text, TextStyle style) {
  final painter = TextPainter(
    text: TextSpan(text: text, style: style),
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context),
    maxLines: 1,
  )..layout();
  final width = painter.width;
  painter.dispose();
  return width;
}

/// Text set past 1.3x, where a phone's pair stacks Pick under the task
/// and Stop choosing under the foot, so the words keep the card's width.
bool taskLargeText(BuildContext context) =>
    MediaQuery.textScalerOf(context).scale(16) > 16 * 1.3;

BoxDecoration? taskContrastEdge(BuildContext context, double radius) =>
    context.palette.increasedContrast
    ? BoxDecoration(
        border: Border.all(color: TaskInk.of(context).edge),
        borderRadius: BorderRadius.circular(radius),
      )
    : null;

TextStyle taskText(
  double size,
  double line,
  Color color, [
  double weight = 400,
]) => uiStyle(size, line, FontWeight.w400, color, axis: weight);

TextStyle _mono(Color color) => TextStyle(
  fontFamily: AppFonts.ui,
  fontFamilyFallback: AppFonts.uiFallback,
  fontSize: 11,
  height: 14 / 11,
  color: color,
);

/// Whether [item] has sat untouched long enough to ask if it's still wanted.
bool taskIsStale(TaskItem item, DateTime now) =>
    !item.doNow &&
    now.millisecondsSinceEpoch - item.lastTouched >=
        TaskBoard.staleAfter.inMilliseconds;

/// The quiet line under a task on a card: its note, ↺ if it came back, and
/// when it was added if that matters.
class TaskCardMeta extends StatelessWidget {
  const TaskCardMeta({
    super.key,
    required this.item,
    required this.label,
    this.added,
    this.now,
    this.phone = false,
  });

  final TaskItem item;
  final String? label;
  final String? added;

  /// The clock its time is read by, as the row's; null leaves the time out.
  final DateTime? now;
  final bool phone;

  @override
  Widget build(BuildContext context) {
    final ink = TaskInk.of(context);
    final words = [?label, ?added].join(' · ');
    final style = phone
        ? TextRole.body.inColor(ink.secondary, touch: false)
        : TextRole.secondary.inColor(ink.secondary, touch: false);
    final shown = words.isEmpty ? (phone ? 'No note' : '') : words;
    return Row(
      children: [
        if (label != null) ...[
          NoteDot(note: item.note),
          const SizedBox(width: 6),
        ],
        Flexible(
          child: Text(
            shown,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: style,
          ),
        ),
        if (now case final now?)
          ...taskCardTime(
            context,
            item,
            now,
            style,
            afterNote: shown.isNotEmpty,
          ),
        if (item.entry.enteredAt != 0) ...[
          const SizedBox(width: 6),
          KapyIcon(KapyIcons.undoRounded, size: 14, color: ink.quiet),
        ],
      ],
    );
  }
}

/// The share of a row a note's name may take beside a task's words, so the
/// words always keep most of it.
const double taskMarkShare = 0.4;

/// The widest a note's name grows beside a task's words in a row [row] wide.
double taskMarkWidth(double row) => math.min(220, row * taskMarkShare);

/// How wide the pair must be for its two cards to sit side by side; a
/// narrower one stacks them.
const double _pairBesideWidth = 440;

/// How wide Do now must be for Not finished and Done to sit beside the task;
/// a narrower card puts them under it. A wider card still puts them under
/// when the words would get less than [_doNowWordsLeast] beside the buttons
/// and would need more than two lines there.
const double _doNowBesideWidth = 420;

/// The least the words keep beside the buttons, at normal text. Less than
/// this, a title that needs more than two lines puts the buttons under the
/// words. Larger text asks for more by the same measure as [_doNowBesideWidth].
const double _doNowWordsLeast = 240;

/// How wide the words get when the buttons sit beside them in a card [inner]
/// wide. [done] is false where Done is not shown.
double _doNowWordsBeside(
  BuildContext context, {
  required double inner,
  required bool done,
  required String? shortcut,
}) {
  final ink = TaskInk.of(context);
  final scaler = MediaQuery.textScalerOf(context);
  double textWidth(String text, TextStyle style) {
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: TextDirection.ltr,
      textScaler: scaler,
      maxLines: 1,
    )..layout();
    final width = painter.width;
    painter.dispose();
    return width;
  }

  // The button's own padding, its icon and the gap before its words.
  double button(String label, TextStyle style, {String? chord}) {
    var width = 10 + 14 + 6 + textWidth(label, style) + 10;
    if (chord != null) width += 6 + textWidth(chord, _mono(ink.quietOnLift));
    return width;
  }

  final buttons =
      button(
        'Not finished',
        TextRole.body.inColor(ink.secondary, touch: false),
      ) +
      (done
          ? 6 +
                button(
                  'Done',
                  TextRole.body.inColor(ink.text, touch: false),
                  chord: shortcut,
                )
          : 0);
  return inner - 16 - buttons;
}

/// How many lines [words] needs at [width], in the style Do now sets them.
int _doNowTitleLines(BuildContext context, String words, double width) {
  if (words.isEmpty || width <= 0 || !width.isFinite) return 3;
  final painter = TextPainter(
    text: TextSpan(
      text: words,
      style: TextRole.body.inColor(TaskInk.of(context).text, touch: true),
    ),
    textDirection: TextDirection.ltr,
    textScaler: MediaQuery.textScalerOf(context),
  )..layout(maxWidth: width);
  final lines = painter.computeLineMetrics().length;
  painter.dispose();
  return lines;
}

/// "Which is more important?": your pick so far against the next task on the
/// list, with "or" between them. ← or a click keeps the left, → or a click
/// takes the right, and Stop choosing (↵) starts your pick so far.
class TaskPairCard extends StatefulWidget {
  const TaskPairCard({
    super.key,
    required this.pair,
    required this.now,
    required this.labelOf,
    required this.onKeep,
    required this.onTake,
    required this.onStart,
    this.onMenu,
    this.justDone,
    this.phone = false,
    this.keysWork = true,
  });

  final PairStage pair;
  final DateTime now;
  final String? Function(TaskItem item) labelOf;
  final VoidCallback onKeep;
  final VoidCallback onTake;
  final VoidCallback onStart;

  /// A task's menu, asked for at a point by a right-click on its side.
  final void Function(TaskItem item, Offset at)? onMenu;

  /// The task just finished, when the pair asks about tasks that joined
  /// since you chose.
  final TaskItem? justDone;

  final bool phone;

  /// Whether ← → and ↵ choose, which they do not while the add field has the
  /// keys: the arrows move its cursor and ↵ adds a task there.
  final bool keysWork;

  @override
  State<TaskPairCard> createState() => _TaskPairCardState();
}

class _TaskPairCardState extends State<TaskPairCard> {
  /// While Stop choosing is hovered or focused, the task it starts is
  /// outlined.
  bool _startLit = false;

  ValueChanged<Offset>? _menu(TaskItem item) => switch (widget.onMenu) {
    final onMenu? => (at) => onMenu(item, at),
    null => null,
  };

  String? _added(TaskItem item, {required bool joined}) {
    final at = DateTime.fromMillisecondsSinceEpoch(item.entry.addedAt);
    if (joined) return 'added ${SidebarTimestamp.clock(at)}';
    if (taskIsStale(item, widget.now)) {
      return 'added ${SidebarTimestamp.shortDay(at, now: widget.now)}';
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final ink = TaskInk.of(context);
    final pair = widget.pair;
    final phone = widget.phone;
    final last = pair.pairsLeft == 0;
    final window = MediaQuery.sizeOf(context);
    final tight = !phone && (window.width < 900 || window.height < 800);
    final left = _PairOption(
      key: const ValueKey('tasks-pair-left'),
      heading: pair.chosen ? 'Most important so far' : 'First on your list',
      item: pair.left,
      meta: TaskCardMeta(
        item: pair.left,
        label: widget.labelOf(pair.left),
        added: _added(pair.left, joined: false),
        now: widget.now,
        phone: phone,
      ),
      keyLabel: widget.keysWork ? '←' : null,
      marked: _startLit,
      onPressed: widget.onKeep,
      onMenu: _menu(pair.left),
      phone: phone,
      tight: tight,
    );
    final right = _PairOption(
      key: const ValueKey('tasks-pair-right'),
      heading: pair.joined ? 'New since you started' : 'Next on your list',
      item: pair.right,
      meta: TaskCardMeta(
        item: pair.right,
        label: widget.labelOf(pair.right),
        added: _added(pair.right, joined: pair.joined),
        now: widget.now,
        phone: phone,
      ),
      keyLabel: widget.keysWork ? '→' : null,
      marked: false,
      onPressed: widget.onTake,
      onMenu: _menu(pair.right),
      phone: phone,
      tight: tight,
    );
    final quiet = phone
        ? TextRole.body.inColor(ink.quiet, touch: false)
        : TextRole.secondary.inColor(ink.quiet, touch: false);
    final countStyle = TextRole.secondary
        .inColor(ink.quiet, touch: false)
        .copyWith(fontFeatures: const [FontFeature.tabularFigures()]);
    Widget count(String label, {required bool pie}) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (pie) ...[
          ExcludeSemantics(
            child: ChecklistPie(
              done: pair.seen,
              total: pair.total,
              fill: ink.quiet,
              track: ink.quiet,
              check: ink.card,
            ),
          ),
          const SizedBox(width: 6),
        ],
        Text(label, style: countStyle),
      ],
    );
    final stacked =
        phone && MediaQuery.textScalerOf(context).scale(13) > 13 * 1.5;
    const question = 'Which is more important?';
    final titleStyle = phone
        ? TextRole.body.inColor(
            ink.text,
            weight: AppWeight.semibold,
            touch: true,
          )
        : taskText(18, 23, ink.text, AppWeight.semibold);
    final title = Semantics(
      header: true,
      child: Text(question, style: titleStyle),
    );
    Widget progress({required bool apart}) => Stack(
      alignment: apart ? Alignment.centerLeft : Alignment.centerRight,
      children: [
        Visibility(
          visible: false,
          maintainState: true,
          maintainAnimation: true,
          maintainSize: true,
          child: count('${pair.total} of ${pair.total} seen', pie: true),
        ),
        count(
          last
              ? 'Last one'
              : pair.joined
              ? '${pair.seen} of ${pair.total} new'
              : '${pair.seen} of ${pair.total} seen',
          pie: !last,
        ),
      ],
    );
    Widget head({required bool apart}) => apart
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 2,
            children: [title, progress(apart: true)],
          )
        : Row(
            children: [
              Expanded(child: title),
              const SizedBox(width: 8),
              progress(apart: false),
            ],
          );
    final explain =
        !pair.chosen &&
        !pair.joined &&
        !(tight && MediaQuery.textScalerOf(context).scale(16) >= 16 * 1.5);
    final or = ExcludeSemantics(
      child: Text(
        'or',
        textAlign: TextAlign.center,
        style: TextRole.secondary.inColor(ink.quiet, touch: false),
      ),
    );
    final foot = Text(
      last
          ? 'Nothing comes off your list. Your pick becomes Do now.'
          : explain
          ? 'Nothing comes off your list.'
          : 'Nothing comes off your list. Earlier picks wait in Up next.',
      style: quiet,
    );
    final start = _StopButton(
      task: pair.left.words,
      onPressed: widget.onStart,
      onLit: (lit) {
        if (lit != _startLit) setState(() => _startLit = lit);
      },
      phone: phone,
      showEnter: widget.keysWork,
    );
    final done = widget.justDone;
    return Container(
      key: const ValueKey('tasks-pair'),
      padding: phone
          ? const EdgeInsets.fromLTRB(16, 16, 16, 3)
          : tight
          ? const EdgeInsets.fromLTRB(14, 14, 14, 8)
          : const EdgeInsets.fromLTRB(18, 18, 18, 12),
      decoration: BoxDecoration(
        color: context.palette.trackBackground,
        borderRadius: BorderRadius.circular(18),
      ),
      foregroundDecoration: taskContrastEdge(context, 18),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final beside =
              !phone &&
              constraints.maxWidth >=
                  _pairBesideWidth *
                      MediaQuery.textScalerOf(context).scale(16) /
                      16;
          final headApart =
              stacked ||
              (tight &&
                  _lineWidth(context, question, titleStyle) +
                          8 +
                          20 +
                          _lineWidth(
                            context,
                            '${pair.total} of ${pair.total} seen',
                            countStyle,
                          ) >
                      constraints.maxWidth);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: tight ? 8 : 12,
            children: [
              if (done != null && done.doneAt != null)
                Row(
                  key: const ValueKey('tasks-just-done'),
                  children: [
                    KapyIcon(
                      KapyIcons.checkCircleRounded,
                      size: 16,
                      color: ink.secondary,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '${done.words} is done.',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextRole.body.inColor(
                          ink.secondary,
                          touch: false,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      SidebarTimestamp.clock(done.doneAt!),
                      style: TextRole.secondary
                          .inColor(ink.quiet, touch: false)
                          .copyWith(
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                    ),
                  ],
                ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 4,
                children: [
                  head(apart: headApart),
                  if (explain)
                    Text(
                      phone
                          ? 'Tasks shows two at a time. Tap the more important '
                                'one. The most important becomes Do now.'
                          : 'Tasks shows two at a time. Pick the more '
                                'important one. The most important becomes Do '
                                'now.',
                      key: const ValueKey('tasks-pair-explain'),
                      style: phone
                          ? TextRole.body.inColor(ink.secondary, touch: false)
                          : TextRole.secondary.inColor(
                              ink.secondary,
                              touch: false,
                            ),
                    ),
                ],
              ),
              if (beside)
                IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 6,
                    children: [
                      Expanded(child: left),
                      SizedBox(width: 20, child: Center(child: or)),
                      Expanded(child: right),
                    ],
                  ),
                )
              else
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: phone || tight ? 0 : 4,
                  children: [left, or, right],
                ),
              if ((phone && !taskLargeText(context)) || tight)
                Row(
                  spacing: 8,
                  children: [
                    Expanded(child: foot),
                    start,
                  ],
                )
              else
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: phone ? 0 : 4,
                  children: [foot, start],
                ),
            ],
          );
        },
      ),
    );
  }
}

class _PairOption extends StatefulWidget {
  const _PairOption({
    super.key,
    required this.heading,
    required this.item,
    required this.meta,
    required this.keyLabel,
    required this.marked,
    required this.onPressed,
    this.onMenu,
    required this.phone,
    this.tight = false,
  });

  final String heading;
  final TaskItem item;
  final Widget meta;
  final String? keyLabel;

  /// Outlined as the task Stop choosing starts.
  final bool marked;
  final VoidCallback onPressed;
  final ValueChanged<Offset>? onMenu;
  final bool phone;

  /// In a narrow or low window: closer to its words.
  final bool tight;

  @override
  State<_PairOption> createState() => _PairOptionState();
}

class _PairOptionState extends State<_PairOption> {
  bool _hovered = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final ink = TaskInk.of(context);
    final phone = widget.phone;
    final pickBeside = phone && !taskLargeText(context);
    final lit = (_hovered && !phone) || _focused || widget.marked;
    final key = widget.keyLabel;
    final palette = context.palette;
    final pick = Container(
      height: phone ? 36 : 28,
      padding: EdgeInsets.only(
        left: phone ? 16 : 10,
        right: phone ? 16 : (key != null ? 4 : 10),
      ),
      decoration: BoxDecoration(
        color: lit ? palette.desk.hover : ink.fill,
        borderRadius: BorderRadius.circular(AppRadii.pill),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'Pick',
            style: TextRole.secondary.inColor(
              ink.text,
              weight: AppWeight.semibold,
              touch: false,
            ),
          ),
          if (!phone && key != null) ...[
            const SizedBox(width: 6),
            TaskKey(key),
          ],
        ],
      ),
    );
    return Semantics(
      button: true,
      label: '${widget.heading}: ${widget.item.words}',
      hint: 'Pick',
      excludeSemantics: true,
      onTap: widget.onPressed,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: TaskCardMenu(
          phone: phone,
          onMenu: widget.onMenu,
          onActivate: widget.onPressed,
          onFocusChange: (focused) => setState(() => _focused = focused),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onPressed,
            child: Container(
              constraints: BoxConstraints(minHeight: phone ? 44 : 0),
              padding: widget.tight
                  ? const EdgeInsets.symmetric(horizontal: 12, vertical: 10)
                  : const EdgeInsets.symmetric(horizontal: 15, vertical: 14),
              decoration: BoxDecoration(
                color: ink.card,
                border: Border.all(
                  color: lit && !phone
                      ? ink.mark
                      : palette.increasedContrast
                      ? palette.controlBorder
                      : palette.desk.line,
                ),
                borderRadius: BorderRadius.circular(13),
              ),
              foregroundDecoration: phone && widget.marked
                  ? BoxDecoration(
                      border: Border.all(color: ink.mark),
                      borderRadius: BorderRadius.circular(13),
                    )
                  : null,
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      spacing: phone ? 2 : 4,
                      children: [
                        Text(
                          widget.heading,
                          style: TextRole.secondary.inColor(
                            ink.secondary,
                            touch: false,
                          ),
                        ),
                        Text(
                          widget.item.words,
                          maxLines: phone ? 3 : 2,
                          overflow: TextOverflow.ellipsis,
                          style: phone
                              ? TextRole.row.inColor(
                                  ink.text,
                                  weight: AppWeight.semibold,
                                  line: 22,
                                  touch: true,
                                )
                              : taskText(
                                  18,
                                  23,
                                  ink.text,
                                  570,
                                ).copyWith(letterSpacing: -0.25),
                        ),
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Row(
                            children: [
                              Expanded(child: widget.meta),
                              if (!pickBeside) ...[
                                const SizedBox(width: 8),
                                pick,
                              ],
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (pickBeside) ...[const SizedBox(width: 12), pick],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// What opens a card's task menu where it was asked for: a right-click, the
/// menu key or Shift+F10 on the focused card, which opens it at the card's
/// left, and on a [phone] a long press, as on a row. ↵ or space on the focused
/// card does [onActivate], as its click does. With [ringRadius] the focused
/// card is outlined; [onFocusChange] tells a card that outlines itself.
class TaskCardMenu extends StatefulWidget {
  const TaskCardMenu({
    super.key,
    required this.onMenu,
    required this.child,
    this.onActivate,
    this.onFocusChange,
    this.ringRadius,
    this.phone = false,
  });

  final bool phone;
  final ValueChanged<Offset>? onMenu;
  final VoidCallback? onActivate;
  final ValueChanged<bool>? onFocusChange;
  final double? ringRadius;
  final Widget child;

  @override
  State<TaskCardMenu> createState() => _TaskCardMenuState();
}

class _TaskCardMenuState extends State<TaskCardMenu> {
  bool _focused = false;

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    final onMenu = widget.onMenu;
    if (onMenu == null || event is! KeyDownEvent) return KeyEventResult.ignored;
    final keyboard = HardwareKeyboard.instance;
    final asked =
        event.logicalKey == LogicalKeyboardKey.contextMenu ||
        (event.logicalKey == LogicalKeyboardKey.f10 &&
            keyboard.isShiftPressed &&
            !keyboard.isControlPressed &&
            !keyboard.isAltPressed &&
            !keyboard.isMetaPressed);
    final box = node.context?.findRenderObject() as RenderBox?;
    if (!asked || box == null) return KeyEventResult.ignored;
    onMenu(box.localToGlobal(Offset(16, box.size.height / 2)));
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final onMenu = widget.onMenu;
    final onActivate = widget.onActivate;
    final ring = widget.ringRadius;
    Widget child = widget.child;
    if (ring != null && _focused) {
      child = DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          border: Border.all(color: TaskInk.of(context).mark),
          borderRadius: BorderRadius.circular(ring),
        ),
        child: child,
      );
    }
    child = GestureDetector(
      onSecondaryTapUp: onMenu == null
          ? null
          : (details) => onMenu(details.globalPosition),
      onLongPressStart:
          onMenu == null || (AppPlatform.hasPointer && !widget.phone)
          ? null
          : (details) {
              Haptics.held();
              onMenu(details.globalPosition);
            },
      child: child,
    );
    if (onMenu == null || widget.phone) return child;
    return Actions(
      actions: {
        if (onActivate != null)
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              onActivate();
              return null;
            },
          ),
      },
      child: Focus(
        onKeyEvent: _key,
        onFocusChange: (focused) {
          setState(() => _focused = focused);
          widget.onFocusChange?.call(focused);
        },
        child: child,
      ),
    );
  }
}

/// A key printed on a card, as the boards draw it.
class TaskKey extends StatelessWidget {
  const TaskKey(this.label, {super.key});

  final String label;

  @override
  Widget build(BuildContext context) {
    final ink = TaskInk.of(context);
    return ExcludeSemantics(
      child: Container(
        height: 20,
        constraints: const BoxConstraints(minWidth: 22),
        padding: const EdgeInsets.symmetric(horizontal: 4),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: ink.card,
          border: Border.all(color: ink.keyEdge),
          borderRadius: BorderRadius.circular(5),
        ),
        child: Text(
          label,
          style: TextRole.secondary.inColor(
            ink.secondary,
            weight: AppWeight.medium,
            line: 16,
            touch: false,
          ),
        ),
      ),
    );
  }
}

/// "Stop choosing", a quiet line under the foot: your pick so far becomes Do
/// now. Screen readers hear the task it starts. On a phone it keeps a 44 pt
/// target around its one small line.
/// While it is hovered or focused, [onLit] has the pair outline that task.
class _StopButton extends StatefulWidget {
  const _StopButton({
    required this.task,
    required this.onPressed,
    required this.onLit,
    required this.phone,
    required this.showEnter,
  });

  final String task;
  final VoidCallback onPressed;
  final ValueChanged<bool> onLit;
  final bool phone;
  final bool showEnter;

  @override
  State<_StopButton> createState() => _StopButtonState();
}

class _StopButtonState extends State<_StopButton> {
  bool _hovered = false;
  bool _focused = false;

  void _light({bool? hovered, bool? focused}) {
    setState(() {
      _hovered = hovered ?? _hovered;
      _focused = focused ?? _focused;
    });
    widget.onLit(_hovered || _focused);
  }

  @override
  Widget build(BuildContext context) {
    final ink = TaskInk.of(context);
    final phone = widget.phone;
    final color = _hovered || _focused ? ink.secondary : ink.text;
    return Semantics(
      button: true,
      label: 'Stop choosing and start ${widget.task}',
      excludeSemantics: true,
      onTap: widget.onPressed,
      child: Actions(
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              widget.onPressed();
              return null;
            },
          ),
        },
        child: Focus(
          onFocusChange: (focused) => _light(focused: focused),
          child: MouseRegion(
            key: const ValueKey('tasks-start'),
            cursor: SystemMouseCursors.click,
            onEnter: (_) => _light(hovered: true),
            onExit: (_) => _light(hovered: false),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: widget.onPressed,
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: phone ? 44 : 28),
                child: Align(
                  alignment: Alignment.centerLeft,
                  widthFactor: 1,
                  heightFactor: 1,
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      if (_focused)
                        Positioned(
                          left: -6,
                          right: -6,
                          top: -3,
                          bottom: -3,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              border: Border.all(color: ink.mark),
                              borderRadius: BorderRadius.circular(6),
                            ),
                          ),
                        ),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(
                            child: Text(
                              'Stop choosing',
                              style: phone
                                  ? TextRole.body.inColor(
                                      color,
                                      weight: AppWeight.semibold,
                                      touch: false,
                                    )
                                  : TextRole.secondary.inColor(
                                      color,
                                      weight: AppWeight.semibold,
                                      touch: false,
                                    ),
                            ),
                          ),
                          if (!phone &&
                              AppPlatform.hasPointer &&
                              widget.showEnter) ...[
                            const SizedBox(width: 8),
                            const TaskKey('↵'),
                          ],
                        ],
                      ),
                    ],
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

/// A plain filled button as the Tasks boards draw them.
class TaskButton extends StatefulWidget {
  const TaskButton({
    super.key,
    required this.semantics,
    required this.onPressed,
    required this.children,
    this.fill,
    this.outline,
    this.height = 32,
    double? innerHeight,
    this.radius = 6,
    this.padding = 10,
    this.start,
  }) : innerHeight = innerHeight ?? height;

  final String semantics;
  final VoidCallback onPressed;
  final List<Widget> children;
  final Color? fill;

  /// Drawn over the button, so it moves nothing.
  final Decoration? outline;

  /// The target's height; [innerHeight] is the drawn button's.
  final double height;
  final double innerHeight;
  final double radius;
  final double padding;

  /// The padding before the words, where it differs from [padding].
  final double? start;

  @override
  State<TaskButton> createState() => _TaskButtonState();
}

class _TaskButtonState extends State<TaskButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final fill = widget.fill ?? Colors.transparent;
    return Semantics(
      button: true,
      label: widget.semantics,
      excludeSemantics: true,
      onTap: widget.onPressed,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onPressed,
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: widget.height),
            child: Center(
              widthFactor: 1,
              heightFactor: 1,
              child: Container(
                constraints: BoxConstraints(minHeight: widget.innerHeight),
                padding: EdgeInsetsDirectional.fromSTEB(
                  widget.start ?? widget.padding,
                  2,
                  widget.padding,
                  2,
                ),
                decoration: BoxDecoration(
                  color: _hovered ? context.palette.highlightOn(fill) : fill,
                  borderRadius: BorderRadius.circular(widget.radius),
                ),
                foregroundDecoration: widget.outline,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: widget.children,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Do now: the task, its note and the first line of its details with its
/// picture, then Not finished and Done ⌘↵. On a phone, Done comes first.
class TaskDoNowCard extends StatelessWidget {
  const TaskDoNowCard({
    super.key,
    required this.item,
    required this.label,
    required this.onOpen,
    required this.onNotFinished,
    required this.onDone,
    this.onMenu,
    this.images,
    this.doneShortcut,
    required this.now,
    this.phone = false,
  });

  final TaskItem item;
  final String? label;

  /// The clock its time is read by, as the row's in Up next.
  final DateTime now;
  final VoidCallback onOpen;
  final VoidCallback onNotFinished;

  /// Null on a note shared to view only, where Done is not shown.
  final VoidCallback? onDone;

  /// The task's menu, asked for at a point by a right-click on the card.
  final ValueChanged<Offset>? onMenu;
  final BlobStore? images;
  final String? doneShortcut;
  final bool phone;

  @override
  Widget build(BuildContext context) {
    final ink = TaskInk.of(context);
    final details = item.details;
    final label = this.label;
    final noteStyle = phone
        ? TextRole.body.inColor(ink.quiet, line: 16, touch: false)
        : TextRole.secondary.inColor(ink.quiet, touch: false);
    final notFinished = TaskButton(
      key: const ValueKey('tasks-not-finished'),
      semantics: 'Not finished',
      onPressed: onNotFinished,
      fill: phone ? ink.lifted : null,
      height: phone ? 44 : 32,
      innerHeight: phone ? 36 : 32,
      radius: phone ? 8 : 6,
      padding: phone ? 14 : 10,
      children: [
        KapyIcon(
          KapyIcons.undoRounded,
          size: phone ? 16 : 14,
          color: phone ? ink.text : ink.secondary,
        ),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            'Not finished',
            style: phone
                ? TextRole.body.inColor(
                    ink.text,
                    weight: AppWeight.medium,
                    touch: true,
                  )
                : TextRole.body.inColor(ink.secondary, touch: false),
          ),
        ),
      ],
    );
    final onDone = this.onDone;
    final done = onDone == null
        ? null
        : TaskButton(
            key: const ValueKey('tasks-done'),
            semantics: 'Done',
            onPressed: onDone,
            fill: phone ? ink.doneFill : ink.fill,
            height: phone ? 44 : 32,
            innerHeight: phone ? 36 : 32,
            radius: phone ? 8 : 6,
            padding: phone ? 14 : 10,
            children: [
              KapyIcon(
                KapyIcons.checkRounded,
                size: phone ? 16 : 14,
                color: phone ? ink.doneInk : context.palette.accent,
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  'Done',
                  style: phone
                      ? TextRole.body.inColor(
                          ink.doneInk,
                          weight: AppWeight.medium,
                          touch: true,
                        )
                      : TextRole.body.inColor(ink.text, touch: false),
                ),
              ),
              if (!phone && doneShortcut != null) ...[
                const SizedBox(width: 6),
                ExcludeSemantics(
                  child: Text(doneShortcut!, style: _mono(ink.quietOnLift)),
                ),
              ],
            ],
          );
    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Semantics(
          header: true,
          child: Text(
            'Do now',
            style: phone
                ? TextRole.body.inColor(ink.sage, touch: false)
                : TextRole.secondary.inColor(ink.sage, touch: false),
          ),
        ),
        SizedBox(height: phone ? 4 : 6),
        Semantics(
          button: true,
          hint: 'Opens its details',
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onOpen,
            child: Text(
              item.words,
              style: phone
                  ? TextRole.title.inColor(
                      ink.text,
                      weight: AppWeight.regular,
                      touch: true,
                    )
                  : TextRole.body.inColor(ink.text, touch: true),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Row(
            children: [
              if (label != null) ...[
                NoteDot(note: item.note),
                const SizedBox(width: 6),
              ],
              Flexible(
                child: Text(
                  label ?? (phone ? 'No note' : ''),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: noteStyle,
                ),
              ),
              ...taskCardTime(
                context,
                item,
                now,
                noteStyle,
                afterNote: label != null || phone,
              ),
            ],
          ),
        ),
        if (details != null)
          Padding(
            padding: EdgeInsets.only(top: phone ? 12 : 10),
            child: Row(
              children: [
                TaskDetailPicture(
                  item: item,
                  details: details,
                  images: images,
                  size: 36,
                ),
                if (details.hasPicture) const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    details.preview.trim(),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: phone
                        ? TextRole.body.inColor(ink.secondary, touch: false)
                        : TextRole.secondary.inColor(
                            ink.secondary,
                            touch: false,
                          ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
    final card = Container(
      key: const ValueKey('tasks-do-now'),
      padding: phone
          ? const EdgeInsets.all(16)
          : const EdgeInsets.fromLTRB(16, 14, 14, 14),
      decoration: taskCard(context),
      child: phone
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                body,
                const SizedBox(height: 6),
                Wrap(spacing: 8, runSpacing: 8, children: [?done, notFinished]),
              ],
            )
          : LayoutBuilder(
              builder: (context, constraints) {
                final scale = MediaQuery.textScalerOf(context).scale(16) / 16;
                final wordsBeside = _doNowWordsBeside(
                  context,
                  inner: constraints.maxWidth,
                  done: done != null,
                  shortcut: doneShortcut,
                );
                if (constraints.maxWidth >= _doNowBesideWidth * scale &&
                    (wordsBeside >= _doNowWordsLeast * scale ||
                        _doNowTitleLines(context, item.words, wordsBeside) <=
                            2)) {
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Expanded(child: body),
                      const SizedBox(width: 16),
                      notFinished,
                      if (done != null) ...[const SizedBox(width: 6), done],
                    ],
                  );
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 10,
                  children: [
                    body,
                    Align(
                      alignment: Alignment.centerRight,
                      child: Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        alignment: WrapAlignment.end,
                        children: [notFinished, ?done],
                      ),
                    ),
                  ],
                );
              },
            ),
    );
    return TaskCardMenu(
      phone: phone,
      onMenu: onMenu,
      onActivate: onOpen,
      ringRadius: 14,
      child: card,
    );
  }
}

/// The evening: "Done for today.", the tasks left in the order they wait for
/// tomorrow, and Keep going.
class TaskEveningCard extends StatelessWidget {
  const TaskEveningCard({
    super.key,
    required this.finished,
    required this.left,
    required this.onKeepGoing,
    this.phone = false,
  });

  final int finished;

  /// The rows of the tasks left, built by the page.
  final List<Widget> left;
  final VoidCallback onKeepGoing;
  final bool phone;

  @override
  Widget build(BuildContext context) {
    final ink = TaskInk.of(context);
    final count = left.length;
    final rest = count == 1
        ? 'The 1 left waits here for tomorrow.'
        : 'The $count left wait here for tomorrow, in this order.';
    return Container(
      key: const ValueKey('tasks-evening'),
      padding: const EdgeInsets.fromLTRB(16, 18, 16, 16),
      decoration: taskCard(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              KapyIcon(KapyIcons.sunsetRounded, size: 16, color: ink.secondary),
              const SizedBox(width: 8),
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text(
                    'Done for today.',
                    style: TextRole.body.inColor(
                      ink.text,
                      weight: 520,
                      line: 22,
                      touch: true,
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            '$finished finished. $rest',
            style: TextRole.body.inColor(ink.secondary, touch: false),
          ),
          const SizedBox(height: 10),
          ...left,
          const SizedBox(height: 14),
          Align(
            alignment: Alignment.centerLeft,
            child: TaskButton(
              key: const ValueKey('tasks-keep-going'),
              semantics: 'Keep going',
              onPressed: onKeepGoing,
              fill: ink.raised,
              height: phone ? 44 : 32,
              innerHeight: phone ? 36 : 32,
              padding: 12,
              children: [
                Text(
                  'Keep going',
                  style: phone
                      ? TextRole.body.inColor(
                          ink.text,
                          weight: AppWeight.medium,
                          touch: true,
                        )
                      : TextRole.body.inColor(
                          ink.text,
                          weight: 460,
                          touch: false,
                        ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// "5 finished today" under the evening card; opens Done. The tasks
/// themselves are the done rows at the end of Today.
class TaskFinishedLine extends StatelessWidget {
  const TaskFinishedLine({
    super.key,
    required this.count,
    required this.onPressed,
  });

  final int count;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final ink = TaskInk.of(context);
    final title = '$count finished today';
    return Semantics(
      button: true,
      label: title,
      hint: 'Opens Done',
      excludeSemantics: true,
      onTap: onPressed,
      child: InkWell(
        key: const ValueKey('tasks-finished-today'),
        onTap: onPressed,
        borderRadius: BorderRadius.circular(6),
        hoverColor: ink.rowHover,
        child: Container(
          constraints: const BoxConstraints(minHeight: 36),
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: Row(
            children: [
              KapyIcon(KapyIcons.checkRounded, size: 16, color: ink.quiet),
              const SizedBox(width: 10),
              Text(
                title,
                style: TextRole.body.inColor(
                  ink.secondary,
                  weight: 460,
                  touch: false,
                ),
              ),
              const Spacer(),
              KapyIcon(
                KapyIcons.chevronRightRounded,
                size: 14,
                color: ink.quiet,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// "Still want this?": the old tasks one at a time, as the pair asks its
/// question. ← or Keep leaves the task on the list and stops it asking for
/// two weeks, → or Remove takes it off, Undo steps back one, and Stop (esc)
/// ends the round wherever it is.
class TaskReviewCard extends StatelessWidget {
  const TaskReviewCard({
    super.key,
    required this.item,
    required this.label,
    required this.now,
    required this.place,
    required this.total,
    required this.canChange,
    required this.onKeep,
    required this.onRemove,
    required this.onUndo,
    required this.onStop,
    this.phone = false,
    this.keysWork = true,
  });

  final TaskItem item;
  final String? label;
  final DateTime now;

  /// [item]'s place in the round, counting from 1, and the round's length.
  final int place;
  final int total;

  /// Whether this person can change [item]'s note; on a note shared to view
  /// only, Remove takes the task off their list alone.
  final bool canChange;
  final VoidCallback onKeep;
  final VoidCallback onRemove;

  /// Null before the first answer.
  final VoidCallback? onUndo;
  final VoidCallback onStop;
  final bool phone;

  /// Whether ← → and esc answer, which they don't while a field has the keys.
  final bool keysWork;

  @override
  Widget build(BuildContext context) {
    final ink = TaskInk.of(context);
    final keys = keysWork && !phone && AppPlatform.hasPointer;
    final quiet = phone
        ? TextRole.body.inColor(ink.quiet, touch: false)
        : TextRole.secondary.inColor(ink.quiet, touch: false);
    final added = DateTime.fromMillisecondsSinceEpoch(item.entry.addedAt);
    final title = Semantics(
      header: true,
      child: Text(
        'Still want this?',
        style: phone
            ? TextRole.body.inColor(ink.text, touch: true)
            : TextRole.body.inColor(ink.text, line: 22, touch: true),
      ),
    );
    final count = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        ExcludeSemantics(
          child: ChecklistPie(
            done: place,
            total: total,
            fill: ink.quiet,
            check: ink.card,
          ),
        ),
        const SizedBox(width: 6),
        Text(
          '$place of $total',
          key: const ValueKey('tasks-review-count'),
          style: TextRole.secondary
              .inColor(ink.quiet, touch: false)
              .copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
        ),
      ],
    );
    final task = Container(
      key: const ValueKey('tasks-review-task'),
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: ink.fill,
        border: phone ? null : Border.all(color: ink.edge),
        borderRadius: BorderRadius.circular(phone ? 8 : 7),
      ),
      foregroundDecoration: phone ? taskContrastEdge(context, 8) : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: phone ? 2 : 4,
        children: [
          Text(
            'Added ${SidebarTimestamp.shortDay(added, now: now)}',
            style: TextRole.secondary.inColor(
              phone ? ink.secondary : ink.quietOnLift,
              touch: false,
            ),
          ),
          Text(
            item.words,
            maxLines: phone ? 3 : 2,
            overflow: TextOverflow.ellipsis,
            style: phone
                ? TextRole.row.inColor(ink.text, line: 22, touch: true)
                : TextRole.row.inColor(
                    ink.text,
                    weight: AppWeight.regular,
                    line: 20,
                    touch: false,
                  ),
          ),
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: TaskCardMeta(item: item, label: label, phone: phone),
          ),
        ],
      ),
    );
    final answers = Row(
      spacing: 8,
      children: [
        Expanded(
          child: _ReviewAnswer(
            key: const ValueKey('tasks-review-keep'),
            label: 'Keep',
            keyLabel: keys ? '←' : null,
            onPressed: onKeep,
            phone: phone,
          ),
        ),
        Expanded(
          child: _ReviewAnswer(
            key: const ValueKey('tasks-review-remove'),
            label: canChange ? 'Remove' : 'Remove from my list',
            keyLabel: keys ? '→' : null,
            onPressed: onRemove,
            phone: phone,
          ),
        ),
      ],
    );
    final undo = onUndo;
    final foot = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: phone ? 0 : 4,
      children: [
        Text('Kept tasks won’t come up again for two weeks.', style: quiet),
        Wrap(
          spacing: 18,
          children: [
            _ReviewLink(
              key: const ValueKey('tasks-review-stop'),
              label: 'Stop',
              semantics: 'Stop going through old tasks',
              keyLabel: keys ? 'esc' : null,
              onPressed: onStop,
              phone: phone,
            ),
            if (undo != null)
              _ReviewLink(
                key: const ValueKey('tasks-review-undo'),
                label: 'Undo',
                semantics: 'Undo the last answer',
                keyLabel: keys ? (AppPlatform.isMacOS ? '⌘Z' : 'Ctrl+Z') : null,
                onPressed: undo,
                phone: phone,
              ),
          ],
        ),
      ],
    );
    return Container(
      key: const ValueKey('tasks-review'),
      padding: phone
          ? const EdgeInsets.fromLTRB(16, 16, 16, 3)
          : const EdgeInsets.fromLTRB(16, 16, 16, 10),
      decoration: taskCard(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          Row(
            children: [
              Expanded(child: title),
              const SizedBox(width: 8),
              count,
            ],
          ),
          task,
          answers,
          foot,
        ],
      ),
    );
  }
}

/// Keep or Remove on the old tasks' card: a choice drawn as the pair's are,
/// with its key.
class _ReviewAnswer extends StatefulWidget {
  const _ReviewAnswer({
    super.key,
    required this.label,
    required this.keyLabel,
    required this.onPressed,
    required this.phone,
  });

  final String label;
  final String? keyLabel;
  final VoidCallback onPressed;
  final bool phone;

  @override
  State<_ReviewAnswer> createState() => _ReviewAnswerState();
}

class _ReviewAnswerState extends State<_ReviewAnswer> {
  bool _hovered = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final ink = TaskInk.of(context);
    final phone = widget.phone;
    final lit = (_hovered && !phone) || _focused;
    final key = widget.keyLabel;
    return Semantics(
      button: true,
      label: widget.label,
      excludeSemantics: true,
      onTap: widget.onPressed,
      child: Actions(
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              widget.onPressed();
              return null;
            },
          ),
        },
        child: Focus(
          onFocusChange: (focused) => setState(() => _focused = focused),
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            onEnter: (_) => setState(() => _hovered = true),
            onExit: (_) => setState(() => _hovered = false),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: widget.onPressed,
              child: Container(
                constraints: BoxConstraints(minHeight: phone ? 44 : 36),
                padding: const EdgeInsets.symmetric(horizontal: 12),
                decoration: BoxDecoration(
                  color: lit && !phone ? ink.lifted : ink.fill,
                  border: phone
                      ? null
                      : Border.all(color: lit ? ink.mark : ink.edge),
                  borderRadius: BorderRadius.circular(phone ? 8 : 7),
                ),
                foregroundDecoration: phone
                    ? taskContrastEdge(context, 8)
                    : null,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Flexible(
                      child: Text(
                        widget.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: phone
                            ? TextRole.body.inColor(
                                ink.text,
                                weight: AppWeight.medium,
                                touch: true,
                              )
                            : TextRole.body.inColor(ink.text, touch: false),
                      ),
                    ),
                    if (key != null) ...[
                      const SizedBox(width: 8),
                      TaskKey(key),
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
}

/// Stop or Undo under the old tasks' card: a quiet line with its key, a
/// 44 pt target on a phone.
class _ReviewLink extends StatefulWidget {
  const _ReviewLink({
    super.key,
    required this.label,
    required this.semantics,
    required this.keyLabel,
    required this.onPressed,
    required this.phone,
  });

  final String label;
  final String semantics;
  final String? keyLabel;
  final VoidCallback onPressed;
  final bool phone;

  @override
  State<_ReviewLink> createState() => _ReviewLinkState();
}

class _ReviewLinkState extends State<_ReviewLink> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final ink = TaskInk.of(context);
    final phone = widget.phone;
    final color = _hovered ? ink.secondary : ink.quiet;
    final key = widget.keyLabel;
    return Semantics(
      button: true,
      label: widget.semantics,
      excludeSemantics: true,
      onTap: widget.onPressed,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onPressed,
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: phone ? 44 : 28),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  widget.label,
                  style: phone
                      ? TextRole.body.inColor(color, touch: false)
                      : TextRole.secondary.inColor(color, touch: false),
                ),
                if (key != null) ...[const SizedBox(width: 8), TaskKey(key)],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
