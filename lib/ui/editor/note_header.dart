import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/platform.dart';
import '../../core/theme.dart';
import '../../data/folders.dart';
import '../../sync/presence.dart';
import '../collaborator_colors.dart';
import '../save_status.dart';
import '../sidebar_timestamp.dart';
import 'note_footer.dart' show typingStatusText;
import 'dotted_wrap.dart';
import 'results_gutter.dart' show DashedOutline, ResultChip;

/// The note title's hand-drawn underline, under its last word: Paper's clay
/// stroke, a little longer than the word and rising slightly into it.
class NoteTitleUnderline extends StatelessWidget {
  const NoteTitleUnderline({super.key, required this.word});

  /// The last word of the title, in the coordinates this is laid out in.
  final Rect word;

  @override
  Widget build(BuildContext context) => CustomPaint(
    key: const ValueKey('note-title-underline'),
    painter: _UnderlinePainter(word, context.palette.clay),
  );
}

class _UnderlinePainter extends CustomPainter {
  _UnderlinePainter(this.word, this.color);

  final Rect word;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final scale = word.height / 48;
    final path = Path()
      ..moveTo(word.left - 2.9 * scale, word.top + 47.1 * scale)
      ..quadraticBezierTo(
        word.center.dx,
        word.top + 46.8 * scale,
        word.right + 2.9 * scale,
        word.top + 49.5 * scale,
      );
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.6 * scale
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(_UnderlinePainter old) =>
      old.word != word || old.color != color;
}

/// The save status, for the date line to carry while the page is too narrow
/// to show it in its bar.
class DateLineSaved extends InheritedWidget {
  const DateLineSaved({super.key, required this.save, required super.child});

  /// Null while the bar has room for the save status itself.
  final SaveState? save;

  static SaveState? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<DateLineSaved>()?.save;

  @override
  bool updateShouldNotify(DateLineSaved oldWidget) => save != oldWidget.save;
}

/// The folders the notes on the page are filed in, for the line above each
/// note's title while the page's days have the bar's top left.
class NoteFolders extends InheritedWidget {
  const NoteFolders({
    super.key,
    required this.tree,
    this.onOpenFolder,
    required super.child,
  });

  final FolderTree tree;

  /// Shows a folder from the line in this tab, or with behind in a new tab
  /// behind it. Null on a phone, which has no folder to show it on, so the
  /// line only says where the note is.
  final void Function(String folderId, {required bool behind})? onOpenFolder;

  static NoteFolders? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<NoteFolders>();

  @override
  bool updateShouldNotify(NoteFolders oldWidget) =>
      tree != oldWidget.tree || onOpenFolder != oldWidget.onOpenFolder;
}

/// The row under a note's title: when it was edited, how far its checklist
/// has got, its running total, and who else is in it or why it cannot be
/// changed. On the desktop it is Sanjay's date-and-time line, "Wed 19 Nov ·
/// 8:55 · 0 of 1 done" then the tags; a phone keeps "Edited today, 8:55"
/// with the day as a pill.
class NoteMetaRow extends StatelessWidget {
  const NoteMetaRow({
    super.key,
    required this.edited,
    required this.today,
    this.day,
    this.done = 0,
    this.tasks = 0,
    this.total,
    this.describeTotal,
    this.totalLeavesOut = false,
    this.typing = const [],
    this.readOnlyLabel,
    this.readOnlyIcon,
    this.onReadOnlyPressed,
    this.when,
    this.tags,
    this.addTag,
    this.phone = false,
    this.width = double.infinity,
  });

  /// When the note was last edited, or on a phone when it was written, and
  /// today, both on the reader's clock.
  final DateTime edited;
  final DateTime today;

  /// The day the note was given, where it has one, so the line reads "Fri 21
  /// Nov · 9:41" rather than the day it was last edited.
  final DateTime? day;

  /// Ticked boxes out of every box in the note. No boxes, no progress.
  final int done;
  final int tasks;

  final String? total;

  /// Writes what the total counted and how, for the hover on it; called only
  /// once someone hovers, since the note is read on every keystroke.
  final String Function()? describeTotal;

  /// Whether the total left out a line it could not join: the total is then
  /// marked the way that line's result is.
  final bool totalLeavesOut;
  final List<Collaborator> typing;

  /// Set only when the note cannot be changed: what that is called here.
  final String? readOnlyLabel;
  final KapyIconData? readOnlyIcon;
  final VoidCallback? onReadOnlyPressed;

  /// The note's time, which opens When: after the facts, before the tags.
  final Widget? when;

  /// The note's tag chips, at the end of the line.
  final Widget? tags;

  /// + Tag, after the chips: on a desktop's line, the first to step aside.
  final Widget? addTag;

  /// On a phone's note page (M07): the facts and tags share one line that
  /// wraps, where a tablet keeps the tags on a line of their own.
  final bool phone;

  /// How wide the writing column is, which a desktop's line keeps to.
  final double width;

  static const double _gap = 10;

  /// A phone's line under the title: the note's day and the time it was
  /// written, "Fri 21 · 9:41", or the time alone today. A note given a day
  /// other than the one it was written on says the day alone, since the time
  /// belongs to another day.
  String _phoneLine() {
    final written = DateTime(edited.year, edited.month, edited.day);
    final shown = day ?? written;
    final clock = SidebarTimestamp.clock(edited);
    if (shown != written) return SidebarTimestamp.weekdayAndDay(shown);
    return shown == DateTime(today.year, today.month, today.day)
        ? clock
        : '${SidebarTimestamp.weekdayAndDay(shown)} · $clock';
  }

  @override
  Widget build(BuildContext context) {
    final save = DateLineSaved.of(context);
    if (save == null) return _build(context, null);
    return ListenableBuilder(
      listenable: save.status,
      builder: (context, _) => _build(context, save),
    );
  }

  /// [save] is set while this line owns the status. It says nothing at rest
  /// and, when it does, comes last, so nothing before it moves as the words
  /// come and go.
  Widget _build(BuildContext context, SaveState? save) {
    final palette = context.palette;
    final mobile = AppPlatform.isMobile;
    final quiet = chromeStyle(
      size: mobile ? 13 : 12,
      line: mobile ? 16 : 14,
      weight: AppWeight.regular,
      color: palette.textTertiary,
    );
    final strong = quiet.copyWith(
      fontWeight: AppWeight.font(AppWeight.regular),
      fontVariations: AppWeight.wght(AppWeight.regular),
      color: palette.textSecondary,
    );
    var totalWords = total;
    if (total case final total?) {
      final tied = ResultChip.tied(total);
      final painter = TextPainter(
        text: TextSpan(text: tied, style: strong),
        textDirection: TextDirection.ltr,
        textScaler: MediaQuery.textScalerOf(context),
      )..layout();
      if (painter.width <= width) totalWords = tied;
      painter.dispose();
    }
    final dot = Text('·', style: quiet.copyWith(color: palette.textDivider));
    Widget? totalItem;
    final typingText = typingStatusText([for (final p in typing) p.name]);
    final progress = '$done of $tasks done';
    final notice = save == null || SaveStatusLabel.noticeOf(save) == null
        ? null
        : SaveStatusLabel(
            save,
            key: const ValueKey('note-saved'),
            style: quiet,
            icon: false,
          );
    final items = <Widget>[
      if (!mobile)
        Text(
          '${SidebarTimestamp.shortDay(day ?? edited, now: today)} · '
          '${SidebarTimestamp.clock(edited)}',
          key: const ValueKey('note-edited'),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: quiet.copyWith(
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        )
      else if (phone)
        Text(
          _phoneLine(),
          key: const ValueKey('note-edited'),
          style: quiet.copyWith(
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        )
      else if (day case final day?)
        Container(
          key: const ValueKey('note-day-pill'),
          padding: const EdgeInsets.symmetric(horizontal: 6),
          decoration: BoxDecoration(
            color: palette.tonalBackground,
            borderRadius: BorderRadius.circular(6),
          ),
          child: Text(
            SidebarTimestamp.weekdayAndDay(day),
            maxLines: 1,
            style: strong.copyWith(
              color: palette.tonalForeground,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
      if (mobile && !phone)
        Text(
          SidebarTimestamp.edited(
            edited,
            now: today,
            displayTime: (time) => time,
          ),
          key: const ValueKey('note-edited'),
          style: quiet,
        ),
      if (tasks > 0 && !phone)
        Text(progress, key: const ValueKey('note-progress'), style: quiet),
      if (totalWords case final totalWords?)
        totalItem = _TotalHover(
          describe: describeTotal,
          child: DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: totalLeavesOut
                ? DashedOutline(
                    palette.textSecondary.withValues(alpha: 0.45),
                    // A phone's ends are round as on a result pill, and stay a
                    // line's worth when the Total wraps, so the outline never
                    // becomes an oval that cuts the words.
                    phone
                        ? (MediaQuery.textScalerOf(
                                        context,
                                      ).scale(quiet.fontSize!) *
                                      quiet.height! +
                                  6) /
                              2
                        : 5,
                    outset: 3,
                  )
                : const BoxDecoration(),
            child: Text.rich(
              key: const ValueKey('note-total'),
              TextSpan(
                text: 'Total: ',
                children: [TextSpan(text: totalWords, style: strong)],
              ),
              style: quiet,
            ),
          ),
        ),
      if (typingText != null)
        Semantics(
          liveRegion: true,
          label: typingText,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final person in typing.take(3)) ...[
                Container(
                  width: 6,
                  height: 6,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: collaboratorColor(
                      person.userId,
                      on: palette.brightness,
                    ),
                  ),
                ),
                const SizedBox(width: 3),
              ],
              const SizedBox(width: 3),
              Text(
                typingText,
                key: const ValueKey('typing-presence'),
                style: quiet,
              ),
            ],
          ),
        ),
      if (readOnlyLabel case final label?)
        _ReadOnly(
          label: label,
          icon: readOnlyIcon,
          style: strong,
          onPressed: onReadOnlyPressed,
        ),
    ];
    final facts = [...items, ?notice];
    if (phone) {
      // One line, as M07 draws it: the facts a dot apart, then the tags after
      // a gap. It wraps when they don't fit, and the editor makes room for
      // as many lines as it takes, so a wrap never runs into the note.
      return Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: _gap + 4,
        children: [
          // A fact too long for what is left of the line moves to the next,
          // leaving its dot behind, and wraps there if it must.
          DottedWrap(
            key: const ValueKey('note-facts'),
            dot: dot,
            gap: _gap,
            items: facts,
          ),
          ?when,
          ?tags,
        ],
      );
    }
    if (AppPlatform.isMobile) {
      // Grows with the text size and the tags' 44 pt targets rather than
      // clipping them to a fixed row.
      return ConstrainedBox(
        constraints: BoxConstraints(minHeight: EditorMetrics.metaRow),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 16),
              child: DottedWrap(
                key: const ValueKey('note-facts'),
                dot: dot,
                gap: _gap,
                items: [...facts, ?when],
              ),
            ),
            const SizedBox(height: 8),
            // The tags' own targets are 44 pt tall on a phone, so the row
            // gives them the room rather than clipping them to the pill.
            SizedBox(
              height: AppPlatform.hasPointer ? 22 : 44,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (tags case final tags?) Flexible(child: tags),
                  ?addTag,
                ],
              ),
            ),
          ],
        ),
      );
    }
    final scaler = MediaQuery.textScalerOf(context);
    return _MetaLine(
      width: width,
      // As tall as its words at the reader's text size, as the editor's room
      // for it is, so larger text never cuts the line in half.
      row: scaler.scale(EditorMetrics.metaRow),
      reserveLast:
          save != null &&
          (save.problem != null || save.status.phase == SavePhase.failed),
      children: [
        for (final (index, item) in items.indexed) ...[
          if (index > 0)
            _MetaSlot(
              dot: true,
              child: Padding(
                // As wide as the spaces round the date's own dot, at any
                // text size.
                padding: EdgeInsets.symmetric(horizontal: scaler.scale(4)),
                child: Text('·', style: quiet),
              ),
            ),
          identical(item, totalItem)
              ? _MetaSlot(wraps: true, child: item)
              : item,
        ],
        if (when case final time?) ...[
          _MetaSlot(dot: true, child: SizedBox(width: scaler.scale(8))),
          _MetaSlot(wraps: true, child: time),
        ],
        if (tags case final tags?)
          Padding(padding: const EdgeInsets.only(left: 6), child: tags),
        ?addTag,
        if (notice != null)
          Padding(padding: const EdgeInsets.only(left: 12), child: notice),
      ],
    );
  }
}

/// A desktop's meta line: the facts in order, then the tags, then + Tag, each
/// whole and a dot after the one before. Where the column ends before one
/// does, it and everything after it step aside, as the bar's items do, rather
/// than run into the pane's edge. Only the date, first, shortens to fit a
/// column too narrow even for it.
///
/// The Total never steps aside (KAP-897), and nor does the note's time
/// (KAP-900): where the line has no room left for one, it starts a second
/// line under the date, without its dot, and what comes after it follows it
/// there.
///
/// With [reserveLast] the last child keeps its room first, so the others give
/// way to it: a problem with saving stays on screen until it clears.
class _MetaLine extends MultiChildRenderObjectWidget {
  const _MetaLine({
    required this.width,
    required this.row,
    required this.reserveLast,
    required super.children,
  });

  final double width;

  /// How tall each of its lines is.
  final double row;
  final bool reserveLast;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderMetaLine(width, row, reserveLast);

  @override
  void updateRenderObject(BuildContext context, _RenderMetaLine renderObject) =>
      renderObject
        ..width = width
        ..row = row
        ..reserveLast = reserveLast;
}

/// Marks a child of a [_MetaLine]: the dot before a fact, which shows only
/// with the fact after it, or the fact that starts a line of its own rather
/// than step aside.
class _MetaSlot extends ParentDataWidget<_MetaLineData> {
  const _MetaSlot({this.dot = false, this.wraps = false, required super.child});

  final bool dot;
  final bool wraps;

  @override
  void applyParentData(RenderObject renderObject) {
    final data = renderObject.parentData! as _MetaLineData;
    if (data.dot == dot && data.wraps == wraps) return;
    data
      ..dot = dot
      ..wraps = wraps;
    renderObject.parent?.markNeedsLayout();
  }

  @override
  Type get debugTypicalAncestorWidgetClass => _MetaLine;
}

class _MetaLineData extends ContainerBoxParentData<RenderBox> {
  bool shown = false;
  bool dot = false;
  bool wraps = false;
}

class _RenderMetaLine extends RenderBox
    with ContainerRenderObjectMixin<RenderBox, _MetaLineData> {
  _RenderMetaLine(this._width, this._row, this._reserveLast);

  /// How far one already showing may reach past a column that holds still
  /// before it steps aside: a tag's × as the pointer rests on its chip, so the
  /// chip never leaves from under the pointer. A column that changes gives
  /// none, so each width shows the same items however it was reached.
  static const double _grace = 15;

  double? _room;

  double get width => _width;
  double _width;
  set width(double value) {
    if (value == _width) return;
    _width = value;
    markNeedsLayout();
  }

  double get row => _row;
  double _row;
  set row(double value) {
    if (value == _row) return;
    _row = value;
    markNeedsLayout();
  }

  bool get reserveLast => _reserveLast;
  bool _reserveLast;
  set reserveLast(bool value) {
    if (value == _reserveLast) return;
    _reserveLast = value;
    markNeedsLayout();
  }

  Iterable<RenderBox> get _shown sync* {
    for (var child = firstChild; child != null; child = childAfter(child)) {
      if ((child.parentData! as _MetaLineData).shown) yield child;
    }
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _MetaLineData) child.parentData = _MetaLineData();
  }

  @override
  void performLayout() {
    final column = math.min(width, constraints.maxWidth);
    final reserved = _reserveLast ? lastChild : null;
    reserved?.layout(BoxConstraints(maxHeight: row), parentUsesSize: true);
    final room = math.max(0.0, column - (reserved?.size.width ?? 0));
    final grace = room == _room ? _grace : 0.0;
    _room = room;
    var x = 0.0;
    var top = 0.0;
    var height = row;
    var firstEnd = 0.0;
    var fits = true;
    RenderBox? dot;
    void place(RenderBox child, double at, {required bool shown}) {
      child.parentData! as _MetaLineData
        ..shown = shown
        ..offset = Offset(at, top + (height - child.size.height) / 2);
    }

    for (var child = firstChild; child != reserved; child = childAfter(child)) {
      final data = child!.parentData! as _MetaLineData;
      if (data.dot) {
        child.layout(BoxConstraints(maxHeight: row), parentUsesSize: true);
        data.shown = false;
        dot = child;
        continue;
      }
      child.layout(
        BoxConstraints(
          maxWidth: child == firstChild ? room : double.infinity,
          maxHeight: row,
        ),
        parentUsesSize: true,
      );
      final lead = dot?.size.width ?? 0;
      final before = dot;
      dot = null;
      if (data.wraps &&
          top == 0 &&
          (!fits || x + lead + child.size.width > room)) {
        firstEnd = x;
        x = 0;
        top = row;
        fits = true;
        child.layout(
          BoxConstraints(maxWidth: room, maxHeight: double.infinity),
          parentUsesSize: true,
        );
        height = math.max(row, child.size.height);
        if (before != null) place(before, 0, shown: false);
        place(child, 0, shown: true);
        x = child.size.width;
        continue;
      }
      final reach = x + lead + child.size.width - room;
      fits = data.wraps || (fits && reach <= (data.shown ? grace : 0));
      if (before != null) place(before, x, shown: fits);
      place(child, x + lead, shown: fits);
      if (fits) x += lead + child.size.width;
    }
    if (top == 0) firstEnd = x;
    if (reserved != null) {
      reserved.parentData! as _MetaLineData
        ..shown = true
        ..offset = Offset(firstEnd, (row - reserved.size.height) / 2);
      firstEnd += reserved.size.width;
    }
    size = constraints.constrain(Size(math.max(firstEnd, x), top + height));
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    for (final child in _shown) {
      context.paintChild(
        child,
        (child.parentData! as _MetaLineData).offset + offset,
      );
    }
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    for (final child in _shown) {
      if (result.addWithPaintOffset(
        offset: (child.parentData! as _MetaLineData).offset,
        position: position,
        hitTest: (result, position) =>
            child.hitTest(result, position: position),
      )) {
        return true;
      }
    }
    return false;
  }

  @override
  void visitChildrenForSemantics(RenderObjectVisitor visitor) =>
      _shown.forEach(visitor);
}

class _ReadOnly extends StatelessWidget {
  const _ReadOnly({
    required this.label,
    required this.icon,
    required this.style,
    required this.onPressed,
  });

  final String label;
  final KapyIconData? icon;
  final TextStyle style;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final content = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (icon case final icon?) ...[
          KapyIcon(icon, size: 13, color: style.color),
          const SizedBox(width: 4),
        ],
        Text(label, key: const ValueKey('view-only-status'), style: style),
      ],
    );
    return Semantics(
      button: onPressed != null,
      child: onPressed == null
          ? content
          : MouseRegion(
              cursor: SystemMouseCursors.click,
              child: GestureDetector(onTap: onPressed, child: content),
            ),
    );
  }
}

/// A tooltip whose text is worked out when the pointer arrives or touches,
/// which is before a long press has lasted long enough to show it, and not on
/// every rebuild. A [Tooltip] with no message has no gestures at all, so until
/// then it says what it is on.
class _TotalHover extends StatefulWidget {
  const _TotalHover({required this.describe, required this.child});

  final String Function()? describe;
  final Widget child;

  @override
  State<_TotalHover> createState() => _TotalHoverState();
}

class _TotalHoverState extends State<_TotalHover> {
  String? _detail;

  @override
  void didUpdateWidget(_TotalHover oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.describe != oldWidget.describe && _detail != null) {
      _detail = widget.describe?.call();
    }
  }

  void _describe() {
    if (_detail != null) return;
    setState(() => _detail = widget.describe?.call());
  }

  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: (_) => _describe(),
    child: MouseRegion(
      onEnter: (_) => _describe(),
      onExit: (_) => _detail = null,
      child: Tooltip(message: _detail ?? 'Total', child: widget.child),
    ),
  );
}
