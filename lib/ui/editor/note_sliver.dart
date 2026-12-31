import 'dart:collection';
import 'dart:math' as math;
import 'dart:ui' show BoxHeightStyle, BoxWidthStyle, ClipOp, LineMetrics;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme.dart';
import 'line_heights.dart';
import 'note_lines.dart';

/// What a line draws: its runs, and the size of each widget among them, in
/// the order they come. A [folded] line takes no room and draws nothing. A
/// line with a [row] is exactly that tall, in pixels at the note's own text
/// size, rather than as tall as the note's strut and its writing make it. A
/// line with an [inset] starts that far in from the column, and ends as far
/// short of it. A line that wraps starts its later rows under its character
/// at [hang], where its words begin after a list's marker or an indent.
/// A row that starts at one of [leads], where a web address set as a chip
/// begins with no room before it on that row, is set in by the chip's
/// lead, so that its pill and icon start inside the column (KAP-907).
/// Where a row breaks inside one of [pills], the addresses set as chips
/// from where each is shown to its end, the pill is cut square on both
/// rows with the room of its round end between the cut and the address:
/// the row it goes on to is set in by that room, and the row it leaves ends
/// that far short of the column (KAP-911).
/// A line with [scrolls] is a code block's, whose opening fence's line
/// starts at that offset: it runs on without wrapping, and the block's lines
/// scroll sideways together when they run past the column (KAP-739).
typedef LineSpan = ({
  InlineSpan span,
  List<PlaceholderDimensions> placeholders,
  bool folded,
  double? row,
  double inset,
  int hang,
  List<int> leads,
  List<TextRange> pills,
  int? scrolls,
});

/// How the field draws its caret: [width] wide, [height] tall or a row of
/// the note's base style, with ends rounded by [radius], moved by [offset],
/// over the text or under it, and snapped to the pixels of a screen with
/// [pixelRatio] of them to a point.
typedef NoteCaret = ({
  double width,
  double? height,
  Radius? radius,
  Offset offset,
  bool aboveText,
  double pixelRatio,
});

/// What the lines draw besides their text: the selection, in
/// [selectionColor] while it shows, the caret, in [caretColor] while it
/// shows, what a find in the note [found], and the [wash] over text an
/// assistant just wrote. While [handles] are given, the
/// lines holding the selection's ends lead them, for the selection handles to
/// follow.
typedef NoteMarks = ({
  TextSelection selection,
  Color? selectionColor,
  Color? caretColor,
  NoteCaret caret,
  ({LayerLink start, LayerLink end})? handles,
  NoteFound? found,
  NoteWash? wash,
});

/// Text an assistant just wrote: [ranges], sorted and apart, each line of
/// them filled in [color] under the writing, as a rounded band reaching a
/// little past the words on either side.
typedef NoteWash = ({List<TextRange> ranges, Color color});

/// What a find in the note found: [ranges], sorted and apart, each filled
/// in [color] under the writing, and the one at [current] in [currentColor],
/// with its writing redrawn in [currentInk] whatever colour that writing was.
typedef NoteFound = ({
  List<TextRange> ranges,
  int current,
  Color color,
  Color currentColor,
  Color currentInk,
});

/// What a line shows past its writing, such as a calculation's result:
/// [child], centred on the line's last row, with its right edge at [right]
/// in the line. When the writing on that row runs too near, the child moves
/// out past [right] after it, as far as the line reaches, and covers the
/// writing only once there's no room left. [leader], when given, fills the
/// space between the writing and the child.
///
/// With [room], the writing stops that far short of the line's end when it
/// fits on one row beside the child, so the child never covers it. When it
/// doesn't, it runs the full width, wrapping as any writing does, and the
/// child takes a row of its own under it. A child that follows the writing,
/// with [right] at 0, stays after the words on their last row while [room]
/// is left there, and otherwise takes the row under it, lined up with that
/// row's words. A line with [room] has no
/// [leader]. The line is at least [height] tall, for a child that takes more
/// rows than the writing, and the child is then centred on the whole line.
/// The line also keeps [below] of room under its writing, such as a title's
/// for the row under it, whatever else it shows.
///
/// With no [room], [fit] is how wide the child is: where the writing's last
/// row leaves less than that beside it, the child takes a row of its own
/// under the writing rather than cover it or be cut (KAP-897).
typedef LineTrailing = ({
  Widget child,
  Widget? leader,
  double right,
  double room,
  double height,
  double below,
  double fit,
});

/// The space a line keeps between its writing, the leader of what it shows
/// past the writing, and what it shows.
const double lineTrailingGap = 12;

/// Where a selection handle points in [paragraph], for the part of the
/// selection a line holds, [range], in the line's own offsets: under the
/// first or last box of it, or under the caret where it has none, as
/// [RenderEditable.getEndpointsForSelection] puts it, on a line [width] wide.
Offset handlePointIn(
  TextPainter paragraph,
  TextSelection range, {
  required bool start,
  required double width,
}) {
  if (!range.isCollapsed) {
    final boxes = paragraph.getBoxesForSelection(
      range,
      boxHeightStyle: BoxHeightStyle.strut,
    );
    if (boxes.isNotEmpty) {
      final box = start ? boxes.first : boxes.last;
      return Offset(
        clampDouble(start ? box.start : box.end, 0, math.max(width, 0)),
        box.bottom,
      );
    }
  }
  return paragraph.getOffsetForCaret(
        start ? range.base : range.extent,
        Rect.zero,
      ) +
      Offset(0, paragraph.preferredLineHeight);
}

/// Where the caret at [position] in [paragraph] is drawn, in the
/// paragraph's coordinates, as [RenderEditable.getLocalRectForCaret] puts
/// it, on a line [width] wide.
Rect caretRectIn(
  TextPainter paragraph,
  TextPosition position,
  NoteCaret caret,
  double width,
) {
  final height = caret.height ?? paragraph.preferredLineHeight;
  final apple = switch (defaultTargetPlatform) {
    TargetPlatform.iOS || TargetPlatform.macOS => true,
    _ => false,
  };
  final prototype = apple
      ? Rect.fromLTWH(0, 0, caret.width, height + 2)
      : Rect.fromLTWH(0, 2, caret.width, height - 4);
  var at = paragraph.getOffsetForCaret(position, prototype);
  // Past a run of hidden markdown at the end of a line, the engine puts the
  // caret before the last character shown. The character before the caret
  // says where it really is, when it sits on the caret's row.
  if (position.offset > 0) {
    final before = paragraph.getBoxesForSelection(
      TextSelection(
        baseOffset: position.offset - 1,
        extentOffset: position.offset,
      ),
      boxHeightStyle: BoxHeightStyle.max,
    );
    if (before.isNotEmpty) {
      final box = before.last;
      final middle = at.dy + prototype.center.dy;
      if (middle >= box.top && middle <= box.bottom) {
        at = Offset(
          box.direction == TextDirection.ltr ? box.right : box.left,
          at.dy,
        );
      }
    }
  }
  final rect = prototype.shift(at + caret.offset);
  final left = clampDouble(rect.left, 0, math.max(width, 0));
  final full = paragraph.getFullHeightForCaret(position, prototype);
  return apple
      ? Rect.fromLTWH(
          left,
          rect.top + (full - rect.height) / 2,
          rect.width,
          rect.height,
        )
      : Rect.fromLTWH(
          left,
          rect.top - 2 + (full - height) / 2,
          rect.width,
          height,
        );
}

/// The note laid out a line at a time for [NoteSliver]: each line's
/// paragraph, made when the line is first shown and kept by what it draws,
/// and every line's height.
///
/// After an edit to [lines], call [edited] with what the edit did, and after
/// a change to what lines draw that came without one, call [restyled]. Either
/// way, build the [NoteSliver] again in the same frame.
class NoteLayout {
  NoteLayout({
    required this.lines,
    required this.spanOf,
    required this.style,
    required this.strut,
    this.scaler = TextScaler.noScaling,
    this.caretRoom = 0,
  });

  final NoteLines lines;

  /// What a line draws.
  final LineSpan Function(int line) spanOf;

  /// The note's base style, which an empty line is laid out in.
  final TextStyle style;

  final StrutStyle strut;

  final TextScaler scaler;

  /// The room each row keeps at its end for the caret, when [columnWidth]
  /// is null.
  final double caretRoom;

  /// How wide the writing runs, when it's narrower than the lines: the room
  /// past it is for what lines show beside their writing. The lines' width
  /// less [caretRoom] when null.
  double? get columnWidth => _columnWidth;
  double? _columnWidth;
  set columnWidth(double? value) {
    if (value == _columnWidth) return;
    _columnWidth = value;
    _sliver?.markNeedsLayout();
  }

  /// How far over and under the viewport the rows are drawn, where the page
  /// fades them out under the row and the bar at its foot.
  EdgeInsets get bleed => _bleed;
  EdgeInsets _bleed = EdgeInsets.zero;
  set bleed(EdgeInsets value) {
    if (value == _bleed) return;
    _bleed = value;
    _sliver?.markNeedsPaint();
  }

  /// What a line shows past its writing, built for the lines in view.
  LineTrailing? Function(int line)? trailingOf;

  /// Where the selection shows on a line that something other than its
  /// writing draws, such as a table's row: rects in the line's coordinates
  /// for the part of the selection it holds, [selected], in the line's own
  /// offsets. Null, or null for a line, to fill the writing's own boxes.
  List<Rect>? Function(int line, TextRange selected)? selectionOf;

  /// The shape the rects [selectionOf] gives for a line are cut to, in the
  /// line's coordinates, such as a table's rounded edge; null for none.
  RRect? Function(int line)? selectionClipOf;

  /// Where a selection handle points, in the coordinates of the line holding
  /// [offset], when its end of the selection is somewhere the writing doesn't
  /// show, such as a table's edge: the start handle when [start], the end
  /// handle otherwise. Null, or null for an offset, to point under the
  /// writing as usual.
  Offset? Function(int offset, {required bool start})? handleAt;

  /// Where the caret at [offset] stands, as the middle of its left side in
  /// the coordinates of the line holding it, when that is somewhere the
  /// writing doesn't show, such as a table's end. Null, or null for an
  /// offset, to draw it in the writing as usual.
  Offset? Function(int offset)? caretAt;

  /// Where the caret at [offset], [local] in its line's [paragraph], is
  /// drawn, in the line's coordinates: see [caretAt].
  Rect caretRectOn(
    TextPainter paragraph,
    int offset,
    int local,
    TextAffinity affinity,
    NoteCaret caret,
  ) {
    final drawn = caretRectIn(
      paragraph,
      TextPosition(offset: local, affinity: affinity),
      caret,
      width!,
    );
    final at = caretAt?.call(offset);
    if (at == null) return drawn;
    return Rect.fromLTWH(
      at.dx,
      at.dy - drawn.height / 2,
      drawn.width,
      drawn.height,
    );
  }

  /// Paragraphs of lines shown before, by what they draw, so that a line
  /// scrolled back into view, or moved by an edit above it, isn't laid out
  /// again. The least recently used go first.
  final LinkedHashMap<_Drawn, TextPainter> _kept = LinkedHashMap();
  static const _keep = 2048;

  /// Each line's span and paragraph, until the next edit or restyle.
  final Map<int, LineSpan> _spans = {};
  final Map<int, TextPainter> _paragraphs = {};

  /// The lines whose writing runs the full width, with what they show past
  /// it on a row of its own under it; see [LineTrailing.room].
  final Set<int> _under = {};

  double? _width;

  /// How far a line reaches across: past [width] by the margin a pill may
  /// step out into.
  double? _extent;
  LineHeights? _heights;
  RenderNoteSliver? _sliver;

  /// What the lines draw besides their text. Setting it repaints them.
  NoteMarks get marks => _marks;
  NoteMarks _marks = (
    selection: const TextSelection.collapsed(offset: -1),
    selectionColor: null,
    caretColor: null,
    caret: (
      width: 2,
      height: null,
      radius: null,
      offset: Offset.zero,
      aboveText: false,
      pixelRatio: 1,
    ),
    handles: null,
    found: null,
    wash: null,
  );
  set marks(NoteMarks value) {
    if (value == _marks) return;
    final moved = value.selection.extent != _marks.selection.extent;
    _marks = value;
    if (moved) revealSideways(value.selection.extentOffset);
    _sliver?.markNeedsPaint();
  }

  // Code blocks scrolled sideways (KAP-739).

  /// How far each code block is scrolled sideways, by its first line.
  final Map<int, double> _sideScroll = {};

  /// How far each code block can scroll sideways, by its first line, until
  /// the next edit, restyle or width.
  final Map<int, double> _sideExtents = {};

  /// The block the pointer is over, whose scrollbar shows.
  int? _sideHovered;

  /// The block whose scrollbar is being dragged, which shows its scrollbar
  /// wherever the pointer goes.
  int? get sideDragged => _sideDragged;
  int? _sideDragged;
  set sideDragged(int? block) {
    if (block == _sideDragged) return;
    _sideDragged = block;
    _sliver?.markNeedsPaint();
  }

  /// Where the scrollbar painted last, in the coordinates of the line it
  /// was painted with, for a pointer to find.
  ({int block, RenderNoteLine line, Rect thumb, Rect track})? _sideBar;

  /// The scrollbar's colour and thickness, as the app's scrollbars have them.
  Color sideBarColor = const Color(0x66000000);
  double sideBarThickness = 4;

  /// Told when a block scrolls sideways, as what follows the caret must be.
  VoidCallback? onSideScrolled;

  /// The code block [line] belongs to, by its opening fence's line, when its
  /// lines scroll sideways; see [LineSpan.scrolls].
  int? sideBlockOf(int line) => switch (spanAt(line).scrolls) {
    final from? => lines.lineAt(from),
    null => null,
  };

  /// How far [block] is scrolled sideways.
  double sideScrolled(int block) => _sideScroll[block] ?? 0;

  /// How far [block] can scroll sideways: how much wider than the column
  /// its widest line runs, its inset on both sides included.
  double sideExtent(int block) {
    final width = _width;
    if (width == null) return 0;
    return _sideExtents[block] ??= () {
      final from = lines.startOf(block);
      var widest = 0.0;
      // From the opening fence's line, or the code under it while the fence
      // is hidden.
      var line = spanAt(block).scrolls == from ? block : block + 1;
      for (; line < length && spanAt(line).scrolls == from; line++) {
        if (paragraphOf(line) case final SideScrollTextPainter painter) {
          widest = math.max(widest, painter.contentWidth);
        }
      }
      return math.max(0.0, widest - width);
    }();
  }

  /// Scrolls [block] sideways [by] pixels, as far as it goes, and says
  /// whether it moved.
  bool scrollSideways(int block, double by) =>
      _scrollSidewaysTo(block, sideScrolled(block) + by);

  bool _scrollSidewaysTo(int block, double to) {
    final clamped = to.clamp(0.0, sideExtent(block));
    if (clamped == sideScrolled(block)) return false;
    _sideScroll[block] = clamped;
    _sliver?.markNeedsPaint();
    onSideScrolled?.call();
    return true;
  }

  /// Scrolls the code block holding [offset] sideways, if one does, as
  /// little as brings the caret at [offset] inside its panel.
  void revealSideways(int offset) {
    final width = _width;
    if (width == null || offset < 0 || offset > lines.textLength) return;
    final line = lines.lineAt(offset);
    final block = sideBlockOf(line);
    if (block == null) return;
    final painter = paragraphOf(line);
    if (painter is! SideScrollTextPainter) return;
    final scrolled = sideScrolled(block);
    final x =
        painter
            .getOffsetForCaret(
              TextPosition(offset: offset - lines.startOf(line)),
              Rect.zero,
            )
            .dx +
        scrolled;
    final room = painter.inset;
    if (x < scrolled + room) {
      _scrollSidewaysTo(block, x - room);
    } else if (x > scrolled + width - room) {
      _scrollSidewaysTo(block, x - width + room);
    }
  }

  /// The code block that runs past the column under [global], a point on
  /// screen, by its first line; null where there is none.
  int? sideBlockAt(Offset global) {
    final sliver = _sliver;
    if (sliver == null || !sliver.attached || _width == null) return null;
    for (var child = sliver.firstChild; child != null;) {
      if (child is RenderNoteLine && child.hasSize) {
        final local = child.globalToLocal(global);
        if (local.dy >= 0 && local.dy < child.size.height) {
          if (local.dx < 0 || local.dx > _width!) return null;
          final block = sideBlockOf(child.line);
          return block != null && sideExtent(block) > 0 ? block : null;
        }
      }
      child = sliver.childAfter(child);
    }
    return null;
  }

  /// Shows the scrollbar of the code block under [global], a point on
  /// screen, or none for null.
  void hoverSideways(Offset? global) {
    final block = global == null ? null : sideBlockAt(global);
    if (block == _sideHovered) return;
    _sideHovered = block;
    _sliver?.markNeedsPaint();
  }

  /// The scrollbar under [global], a point on screen, with its block and
  /// how far the block scrolls for each pixel the thumb moves; null where
  /// there is none.
  ({int block, double ratio})? sideBarAt(Offset global) {
    final bar = _sideBar;
    if (bar == null ||
        !bar.line.attached ||
        (bar.block != _sideHovered && bar.block != sideDragged)) {
      return null;
    }
    final local = bar.line.globalToLocal(global);
    if (!bar.track.inflate(4).contains(local)) return null;
    final travel = bar.track.width - bar.thumb.width;
    return (
      block: bar.block,
      ratio: travel <= 0 ? 0 : sideExtent(bar.block) / travel,
    );
  }

  /// How wide the writing runs, once the sliver has been laid out.
  double? get width => _width;

  /// A row of the note's base style.
  double get rowHeight => _row;

  int get length => lines.length;

  /// Every line's height: measured for the lines laid out so far, and
  /// estimated for the rest. Null until the sliver's first layout gives the
  /// column its width.
  LineHeights? get heights => _heights;

  /// What [line] draws, built once until the next edit or restyle.
  LineSpan spanAt(int line) => _spans[line] ??= spanOf(line);

  /// [line]'s paragraph, laid out across the column.
  TextPainter paragraphOf(int line) =>
      _paragraphs[line] ??= _paragraphFor(line);

  /// Whether [line], once laid out, shows what is past its writing on a row
  /// of its own under it.
  bool trailsUnder(int line) => _under.contains(line);

  /// Lays [line] out, unless it is already, and records its height.
  double measure(int line) {
    final height = spanAt(line).folded ? 0.0 : _heightOf(line);
    _heights!.measure(line, height);
    return height;
  }

  double _heightOf(int line) {
    final writing = paragraphOf(line).height;
    final trailing = trailingOf?.call(line);
    final height = trailing?.height ?? 0;
    return (trailsUnder(line)
            ? writing + math.max(_row, height)
            : math.max(writing, height)) +
        (trailing?.below ?? 0);
  }

  /// Where each scrolled code block's first line starts once `[start,
  /// oldEnd)` of the text is `[start, newEnd)`, with how far it is
  /// scrolled; asked before [lines] takes the edit, for [edited]. A block
  /// whose first line the edit reaches into is left out.
  Map<int, double> sideScrollAfter(int start, int oldEnd, int newEnd) => {
    for (final MapEntry(key: block, value: by) in _sideScroll.entries)
      if (lines.startOf(block) case final at when at < start || at >= oldEnd)
        (at < start ? at : at - oldEnd + newEnd): by,
  };

  /// [sideScroll] is what [sideScrollAfter] said before the edit.
  void edited(LineEdit edit, Map<int, double> sideScroll) {
    _spans.clear();
    _paragraphs.clear();
    _under.clear();
    _sideExtents.clear();
    // A block keeps its place sideways while it's written in, and follows
    // its first line when lines above it come or go.
    _sideScroll
      ..clear()
      ..addAll({
        for (final MapEntry(key: at, value: by) in sideScroll.entries)
          lines.lineAt(at): by,
      });
    if (_sideHovered case final hovered? when hovered > edit.line) {
      _sideHovered = null;
    }
    _heights?.apply(edit, _estimate);
    _sliver?._edited(edit);
  }

  /// Follows on from [before], the same lines at another size: each code
  /// block stays as far sideways as it was, and a line not laid out yet is
  /// guessed from the height it had.
  void resize(NoteLayout before) {
    _sideScroll.addAll(before._sideScroll);
    final heights = before._heights;
    if (heights == null) return;
    final scale = _row / before._row;
    _heights = LineHeights([
      for (var line = 0; line < length; line++) heights.heightOf(line) * scale,
    ]);
  }

  /// Lays the lines out again, as they stand.
  void relayout() => _sliver?.markNeedsLayout();

  void restyled() {
    _spans.clear();
    _paragraphs.clear();
    _under.clear();
    _sideExtents.clear();
    _sliver?.markNeedsLayout();
  }

  /// Scrolls [position] so that the note's last line ends at the bottom of
  /// the viewport, exactly, or [below] above it, measuring the last
  /// screenful first, and says whether it scrolled. It scrolls only when the
  /// last line ends lower than that: scrolled further, into the room after
  /// the note, the last line already shows. It scrolls as a jump does, so
  /// what follows the scroll offset follows this too.
  bool jumpToEnd(ScrollPosition position, {double below = 0}) {
    final sliver = _sliver;
    if (_heights == null || sliver == null) return false;
    final end =
        sliver.constraints.precedingScrollExtent +
        endOffset(sliver.constraints, below: below);
    if (position.pixels >= end - precisionErrorTolerance) return false;
    sliver._anchor = null;
    position.jumpTo(end);
    return true;
  }

  /// How far into the note it is scrolled when its last line ends at the
  /// bottom of the viewport, exactly, or [below] above it, measuring the
  /// last screenful first.
  double endOffset(SliverConstraints constraints, {double below = 0}) {
    final viewport = constraints.viewportMainAxisExtent - below;
    var covered = 0.0;
    for (var line = length - 1; line >= 0 && covered < viewport; line--) {
      covered += measure(line);
    }
    return math.max(0, _heights!.total - viewport);
  }

  /// Asked once, at the sliver's next layout, how far into the note it
  /// should be scrolled instead, or null to stay; so the frame it paints is
  /// already there, rather than the one after.
  double? Function(SliverConstraints constraints)? revealOnLayout;

  /// A line [revealOnLayout] placed by its estimated top, and that top: the
  /// lines above it are still to be measured, and the scroll offset follows
  /// them so the line stays where it was placed.
  ({int line, double top})? revealAnchor;

  /// How much of a viewport that tall is covered over its bottom, such as by
  /// a keyboard on its way: the note's end shows on the bottom of what is
  /// left above it.
  double Function(double viewport)? coveredBelow;

  /// Hears that the sliver moved the scroll offset itself while laying out,
  /// to keep the note's end on the bottom, which a [ScrollPosition] makes
  /// without telling its listeners.
  VoidCallback? onEndKept;

  void _setWidth(double width, double extent) {
    if (width == _width && extent == _extent) return;
    _width = width;
    _extent = extent;
    _kept.clear();
    _paragraphs.clear();
    _under.clear();
    _sideExtents.clear();
    final heights = _heights;
    if (heights == null) {
      _heights = LineHeights([
        for (var line = 0; line < length; line++) _estimate(line),
      ]);
    } else {
      heights.forget();
    }
  }

  TextPainter _paragraphFor(int line) {
    _under.remove(line);
    final trailing = trailingOf?.call(line);
    final room = trailing?.room ?? 0;
    if (room > 0 && trailing!.right <= 0) {
      final whole = _laidOut(line, _width!);
      if (_lastRowOf(whole, lines[line].length).right + room > _width!) {
        _under.add(line);
      }
      return whole;
    }
    final beside = _laidOut(line, math.max(0.0, _width! - room));
    if (room == 0) {
      final fit = trailing?.fit ?? 0;
      if (fit > 0 &&
          _lastRowOf(beside, lines[line].length).right + lineTrailingGap + fit >
              math.max(_width!, _extent!)) {
        _under.add(line);
      }
      return beside;
    }
    if (beside.computeLineMetrics().length < 2) return beside;
    _under.add(line);
    return _laidOut(line, _width!);
  }

  /// [line]'s paragraph laid out [width] wide, kept for the next time.
  TextPainter _laidOut(int line, double width) {
    final drawn = spanAt(line);
    final block = sideBlockOf(line);
    final key = _Drawn(
      drawn.span,
      drawn.placeholders,
      drawn.row,
      drawn.inset,
      drawn.hang,
      drawn.leads,
      drawn.pills,
      width,
      block,
    );
    final kept = _kept.remove(key);
    if (kept != null) return _kept[key] = kept;
    // In one paragraph of the whole note, an empty line takes its height
    // from its newline, in the base style. An empty paragraph would take the
    // paragraph style's instead.
    final text = lines[line].isEmpty
        ? TextSpan(text: ' ', style: style)
        : drawn.span;
    final strutStyle = drawn.row == null ? strut : _forced(drawn.row!);
    final painter =
        (block != null
              ? SideScrollTextPainter(
                  scrolled: () => sideScrolled(block),
                  inset: scaler.scale(
                    drawn.inset *
                        strut.fontSize! *
                        strut.height! /
                        EditorMetrics.lineHeight,
                  ),
                  text: text,
                  textDirection: TextDirection.ltr,
                  strutStyle: strutStyle,
                  textScaler: scaler,
                )
              : drawn.inset == 0 &&
                    drawn.hang == 0 &&
                    drawn.leads.isEmpty &&
                    drawn.pills.isEmpty
              ? TextPainter(
                  text: text,
                  textDirection: TextDirection.ltr,
                  strutStyle: strutStyle,
                  textScaler: scaler,
                )
              : InsetTextPainter(
                  // In pixels at the note's own size, so it grows with the
                  // editor's zoom as a forced row does, then with the text.
                  inset: scaler.scale(
                    drawn.inset *
                        strut.fontSize! *
                        strut.height! /
                        EditorMetrics.lineHeight,
                  ),
                  hang: drawn.hang,
                  leads: drawn.leads,
                  lead: scaler.scale(EditorMetrics.linkChipLead),
                  pills: drawn.pills,
                  cut: scaler.scale(EditorMetrics.linkChipTrail),
                  text: text,
                  textDirection: TextDirection.ltr,
                  strutStyle: strutStyle,
                  textScaler: scaler,
                ))
          ..setPlaceholderDimensions(drawn.placeholders)
          ..layout(maxWidth: width);
    _kept[key] = painter;
    if (_kept.length > _keep) _kept.remove(_kept.keys.first);
    return painter;
  }

  /// The strut that makes a row exactly [row] tall, at the size the note's
  /// own strut gives a row of 28.
  StrutStyle _forced(double row) => StrutStyle(
    fontFamily: strut.fontFamily,
    fontFamilyFallback: strut.fontFamilyFallback,
    fontSize: strut.fontSize,
    height: row * strut.height! / EditorMetrics.lineHeight,
    forceStrutHeight: true,
    leading: 0,
  );

  /// A guess at [line]'s height before it is laid out: as many rows as its
  /// characters fill at an average advance.
  double _estimate(int line) {
    final rows = (lines[line].length * _advance / math.max(_width!, 1)).ceil();
    return math.max(1, rows) * _row;
  }

  late final double _row = _measured(' ').height;

  late final double _advance = () {
    const sample =
        'Plain prose for a note, with a total of 4 + 5 in it. The quick '
        'brown fox jumps over the lazy dog.';
    return _measured(sample).width / sample.length;
  }();

  Size _measured(String text) {
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: TextDirection.ltr,
      strutStyle: strut,
      textScaler: scaler,
    )..layout();
    final size = painter.size;
    painter.dispose();
    return size;
  }
}

/// What a line draws, as the key its paragraph is kept under.
@immutable
class _Drawn {
  const _Drawn(
    this.span,
    this.placeholders,
    this.row,
    this.inset,
    this.hang,
    this.leads,
    this.pills,
    this.width,
    this.block,
  );

  final InlineSpan span;
  final List<PlaceholderDimensions> placeholders;
  final double? row;
  final double inset;
  final int hang;
  final List<int> leads;
  final List<TextRange> pills;
  final double width;

  /// The code block whose sideways scroll the line follows, by its first
  /// line; null for a line that wraps.
  final int? block;

  @override
  bool operator ==(Object other) =>
      other is _Drawn &&
      other.span == span &&
      other.row == row &&
      other.inset == inset &&
      other.hang == hang &&
      listEquals(other.leads, leads) &&
      listEquals(other.pills, pills) &&
      other.width == width &&
      other.block == block &&
      listEquals(other.placeholders, placeholders);

  @override
  int get hashCode => Object.hash(
    span,
    row,
    inset,
    hang,
    Object.hashAll(leads),
    Object.hashAll(pills),
    width,
    block,
    Object.hashAll(placeholders),
  );
}

/// A line's paragraph set [inset] in from both edges of its column: it wraps
/// [inset] short of each, and every place it is asked about or drawn is
/// [inset] right of where the paragraph under it puts it, so that the line
/// answers in its own, column coordinates, as a line with no inset does.
///
/// When the line wraps, its rows after the first also start under its
/// character at [hang], and wrap that much shorter, as a list item's do.
///
/// A row that starts at one of [leads] is set [lead] further in. Where a
/// row breaks inside one of [pills], the row it goes on to is set [cut]
/// further in, and the row it leaves keeps [cut] clear at its end. When a
/// row needs either, every row wraps as much shorter as the row that needs
/// the most, so that each still ends in the column. That only grows while
/// the line is laid out, starting from the line laid out without it, so
/// that setting a row in never makes it start somewhere else and back.
class InsetTextPainter extends TextPainter {
  InsetTextPainter({
    this.inset = 0,
    this.hang = 0,
    this.leads = const [],
    this.lead = 0,
    this.pills = const [],
    this.cut = 0,
    super.text,
    super.textDirection,
    super.strutStyle,
    super.textScaler,
  });

  final double inset;
  final int hang;
  final List<int> leads;
  final double lead;
  final List<TextRange> pills;
  final double cut;

  /// How far right the rows after the first are moved, and where the first
  /// row ends, once laid out.
  double _hanging = 0;
  double _firstRowBottom = double.infinity;

  /// How much shorter every row wraps for [leads] and [pills], where each
  /// row ends, which rows are set in by [lead], by the lead each starts at,
  /// and which by [cut], by the offset each starts at inside a pill, once
  /// laid out.
  double _narrowed = 0;
  List<double> _rowBottoms = const [];
  Map<int, int> _led = const {};
  Map<int, int> _cuts = const {};

  Offset get _in => Offset(inset, 0);

  int _rowAt(double y) => _rowIn(_rowBottoms, y);

  static int _rowIn(List<double> bottoms, double y) {
    for (var row = 0; row < bottoms.length - 1; row++) {
      if (y < bottoms[row]) return row;
    }
    return bottoms.length - 1;
  }

  double _shiftOf(int row) =>
      inset +
      (row > 0 ? _hanging : 0) +
      (_led.containsKey(row) ? lead : 0) +
      (_cuts.containsKey(row) ? cut : 0);

  double _shiftAt(double y) => _rowBottoms.isEmpty
      ? inset + (y >= _firstRowBottom ? _hanging : 0)
      : _shiftOf(_rowAt(y));

  TextBox _shifted(TextBox box) {
    final dx = _shiftAt((box.top + box.bottom) / 2);
    return TextBox.fromLTRBD(
      box.left + dx,
      box.top,
      box.right + dx,
      box.bottom,
      box.direction,
    );
  }

  @override
  void layout({double minWidth = 0.0, double maxWidth = double.infinity}) {
    final min = math.max(0.0, minWidth - 2 * inset);
    final max = math.max(0.0, maxWidth - 2 * inset);
    _narrowed = 0;
    _rowBottoms = const [];
    _led = const {};
    _cuts = const {};
    _hangOut(min, max);
    if (leads.isEmpty && pills.isEmpty) return;
    var rows = _rows();
    while (rows.needed > _narrowed) {
      _narrowed = rows.needed;
      _hangOut(math.max(0.0, min - _narrowed), math.max(0.0, max - _narrowed));
      rows = _rows();
    }
    if (_narrowed == 0) return;
    _rowBottoms = rows.bottoms;
    _led = rows.led;
    _cuts = rows.cuts;
  }

  /// The paragraph's rows as laid out: where each ends, which start at a
  /// lead, and which inside a pill, by the offset each starts at, and how
  /// much shorter they must all wrap for the row that needs the most.
  ({List<double> bottoms, Map<int, int> led, Map<int, int> cuts, double needed})
  _rows() {
    final bottoms = [
      for (final row in super.computeLineMetrics()) row.baseline + row.descent,
    ];
    int rowOf(int at) => _rowIn(
      bottoms,
      super.getOffsetForCaret(TextPosition(offset: at), Rect.zero).dy + 0.5,
    );
    final led = <int, int>{
      if (lead > 0)
        for (final at in leads)
          if (_startsRow(at)) rowOf(at): at,
    };
    final cuts = <int, int>{
      if (cut > 0 && bottoms.length > 1)
        for (final pill in pills)
          for (var at = pill.start + 1; at < pill.end; at++)
            if (_startsRow(at)) rowOf(at): at,
    };
    var needed = 0.0;
    for (var row = 0; row < bottoms.length; row++) {
      needed = math.max(
        needed,
        (led.containsKey(row) ? lead : 0) +
            (cuts.containsKey(row) ? cut : 0) +
            (cuts.containsKey(row + 1) ? cut : 0),
      );
    }
    return (bottoms: bottoms, led: led, cuts: cuts, needed: needed);
  }

  /// Whether a row of the paragraph as laid out starts at [at].
  bool _startsRow(int at) =>
      at == 0 || super.getLineBoundary(TextPosition(offset: at)).start == at;

  /// Lays the paragraph out [max] wide, with its rows after the first
  /// [hang]ing if it wraps.
  void _hangOut(double min, double max) {
    _hanging = 0;
    _firstRowBottom = double.infinity;
    super.layout(minWidth: min, maxWidth: max);
    if (hang <= 0 || super.computeLineMetrics().length < 2) return;
    final hanging = super
        .getOffsetForCaret(TextPosition(offset: hang), Rect.zero)
        .dx;
    if (hanging <= 0 || hanging >= max / 2) return;
    super.layout(
      minWidth: math.max(0.0, min - hanging),
      maxWidth: max - hanging,
    );
    final first = super.computeLineMetrics().first;
    _hanging = hanging;
    _firstRowBottom = first.baseline + first.descent;
  }

  @override
  double get width => super.width + 2 * inset + _hanging + _narrowed;

  @override
  Size get size => Size(width, height);

  @override
  List<TextBox>? get inlinePlaceholderBoxes =>
      super.inlinePlaceholderBoxes?.map(_shifted).toList();

  @override
  void paint(Canvas canvas, Offset offset) {
    if (_hanging == 0 && _led.isEmpty && _cuts.isEmpty) {
      return super.paint(canvas, offset + _in);
    }
    // Each run of rows moved by the same amount, painted on its own.
    final bands = _rowBottoms.isEmpty
        ? [(_firstRowBottom, inset), (double.infinity, inset + _hanging)]
        : [
            for (var row = 0; row < _rowBottoms.length; row++)
              if (row == _rowBottoms.length - 1 ||
                  _shiftOf(row + 1) != _shiftOf(row))
                (
                  row == _rowBottoms.length - 1
                      ? double.infinity
                      : _rowBottoms[row],
                  _shiftOf(row),
                ),
          ];
    // Each band is clipped inside a box round the line, as far again as the
    // line on every side for ink past its rows, not to the far edges of
    // the plane: on Android a clip out there drew none of the line's text
    // (KAP-911).
    final far = (offset & size).inflate(size.longestSide);
    var top = far.top;
    for (final (bottom, shift) in bands) {
      final end = bottom == double.infinity ? far.bottom : offset.dy + bottom;
      canvas
        ..save()
        ..clipRect(Rect.fromLTRB(far.left, top, far.right, end));
      super.paint(canvas, offset + Offset(shift, 0));
      canvas.restore();
      top = end;
    }
  }

  @override
  TextPosition getPositionForOffset(Offset offset) =>
      super.getPositionForOffset(offset - Offset(_shiftAt(offset.dy), 0));

  @override
  Offset getOffsetForCaret(TextPosition position, Rect caretPrototype) {
    final at = super.getOffsetForCaret(position, caretPrototype);
    return at + Offset(_shiftAt(at.dy + caretPrototype.height / 2 + 1), 0);
  }

  @override
  List<TextBox> getBoxesForSelection(
    TextSelection selection, {
    BoxHeightStyle boxHeightStyle = BoxHeightStyle.tight,
    BoxWidthStyle boxWidthStyle = BoxWidthStyle.tight,
  }) => [
    for (final box in super.getBoxesForSelection(
      selection,
      boxHeightStyle: boxHeightStyle,
      boxWidthStyle: boxWidthStyle,
    ))
      _shifted(box),
  ];

  /// The boxes a selection is filled in: [getBoxesForSelection]'s, widened
  /// over the room at a pill's cut beside a selected character, and over
  /// the room a row is set in by for a pill's lead before its selected
  /// first character, as the selection fills the room spaced out before
  /// and after a pill on its row.
  List<TextBox> getFillsForSelection(
    TextSelection selection, {
    BoxHeightStyle boxHeightStyle = BoxHeightStyle.tight,
  }) {
    final boxes = getBoxesForSelection(
      selection,
      boxHeightStyle: boxHeightStyle,
    );
    if ((_cuts.isEmpty && _led.isEmpty) || boxes.isEmpty) return boxes;
    void widen(int row, double room, {required bool before}) {
      int? edge;
      for (var i = 0; i < boxes.length; i++) {
        if (_rowAt((boxes[i].top + boxes[i].bottom) / 2) != row) continue;
        if (edge == null ||
            (before
                ? boxes[i].left < boxes[edge].left
                : boxes[i].right > boxes[edge].right)) {
          edge = i;
        }
      }
      if (edge == null) return;
      final box = boxes[edge];
      boxes[edge] = TextBox.fromLTRBD(
        before ? box.left - room : box.left,
        box.top,
        before ? box.right : box.right + room,
        box.bottom,
        box.direction,
      );
    }

    for (final MapEntry(key: row, value: at) in _led.entries) {
      if (selection.start <= at && selection.end > at) {
        widen(row, lead, before: true);
      }
    }
    for (final MapEntry(key: row, value: at) in _cuts.entries) {
      if (selection.start < at && selection.end >= at) {
        widen(row - 1, cut, before: false);
      }
      if (selection.start <= at && selection.end > at) {
        widen(row, cut, before: true);
      }
    }
    return boxes;
  }

  @override
  List<LineMetrics> computeLineMetrics() => [
    for (final line in super.computeLineMetrics())
      LineMetrics(
        hardBreak: line.hardBreak,
        ascent: line.ascent,
        descent: line.descent,
        unscaledAscent: line.unscaledAscent,
        height: line.height,
        width: line.width,
        left: line.left + _shiftOf(line.lineNumber),
        baseline: line.baseline,
        lineNumber: line.lineNumber,
      ),
  ];
}

/// A code block's line: laid out on one row however long it runs, and
/// moved left by how far its block is [scrolled] sideways, everywhere it is
/// drawn or asked about, so that it answers in its column's coordinates as
/// a line that wraps does. It is as wide as its column; [contentWidth] is
/// how far its writing runs.
class SideScrollTextPainter extends InsetTextPainter {
  SideScrollTextPainter({
    required this.scrolled,
    super.inset,
    super.text,
    super.textDirection,
    super.strutStyle,
    super.textScaler,
  });

  /// How far the line's block is scrolled sideways now.
  final double Function() scrolled;

  double _column = 0;

  Offset get _by => Offset(-scrolled(), 0);

  TextBox _moved(TextBox box) {
    final dx = _by.dx;
    return TextBox.fromLTRBD(
      box.left + dx,
      box.top,
      box.right + dx,
      box.bottom,
      box.direction,
    );
  }

  /// How wide the writing runs on its one row, its inset on both sides
  /// included.
  double get contentWidth => super.width;

  @override
  void layout({double minWidth = 0.0, double maxWidth = double.infinity}) {
    _column = maxWidth;
    super.layout();
  }

  @override
  double get width => _column;

  @override
  Size get size => Size(width, height);

  @override
  List<TextBox>? get inlinePlaceholderBoxes =>
      super.inlinePlaceholderBoxes?.map(_moved).toList();

  @override
  void paint(Canvas canvas, Offset offset) => super.paint(canvas, offset + _by);

  @override
  TextPosition getPositionForOffset(Offset offset) =>
      super.getPositionForOffset(offset - _by);

  @override
  Offset getOffsetForCaret(TextPosition position, Rect caretPrototype) =>
      super.getOffsetForCaret(position, caretPrototype) + _by;

  @override
  List<TextBox> getBoxesForSelection(
    TextSelection selection, {
    BoxHeightStyle boxHeightStyle = BoxHeightStyle.tight,
    BoxWidthStyle boxWidthStyle = BoxWidthStyle.tight,
  }) => [
    for (final box in super.getBoxesForSelection(
      selection,
      boxHeightStyle: boxHeightStyle,
      boxWidthStyle: boxWidthStyle,
    ))
      _moved(box),
  ];

  @override
  List<LineMetrics> computeLineMetrics() => [
    for (final line in super.computeLineMetrics())
      LineMetrics(
        hardBreak: line.hardBreak,
        ascent: line.ascent,
        descent: line.descent,
        unscaledAscent: line.unscaledAscent,
        height: line.height,
        width: line.width,
        left: line.left + _by.dx,
        baseline: line.baseline,
        lineNumber: line.lineNumber,
      ),
  ];
}

/// The note's lines in a scroll view, each one a widget of its own, laid
/// out only where they show: in the viewport and its cache extent.
class NoteSliver extends SliverMultiBoxAdaptorWidget {
  NoteSliver({super.key, required this.layout})
    : super(
        delegate: SliverChildBuilderDelegate(
          (context, line) => _NoteLine(
            layout,
            line,
            layout.spanAt(line),
            layout.trailingOf?.call(line),
          ),
          childCount: layout.length,
          addAutomaticKeepAlives: false,
          addRepaintBoundaries: false,
          addSemanticIndexes: false,
        ),
      );

  final NoteLayout layout;

  @override
  RenderNoteSliver createRenderObject(BuildContext context) => RenderNoteSliver(
    childManager: context as SliverMultiBoxAdaptorElement,
    noteLayout: layout,
  );

  @override
  void updateRenderObject(BuildContext context, RenderNoteSliver renderObject) {
    renderObject.noteLayout = layout;
  }
}

/// Lays out the lines in the viewport and its cache extent, placing each at
/// its top in the note's [LineHeights].
///
/// When lines above the first one in view turn out taller or shorter than
/// their estimates, or an edit changes them, the scroll offset moves by the
/// same amount, so the first line in view stays where it is on screen.
class RenderNoteSliver extends RenderSliverMultiBoxAdaptor {
  RenderNoteSliver({
    required super.childManager,
    required NoteLayout noteLayout,
  }) : _noteLayout = noteLayout;

  NoteLayout _noteLayout;
  NoteLayout get noteLayout => _noteLayout;
  set noteLayout(NoteLayout value) {
    if (identical(value, _noteLayout)) return;
    if (identical(_noteLayout._sliver, this)) _noteLayout._sliver = null;
    _noteLayout = value;
    _anchor = null;
    if (attached) value._sliver = this;
    markNeedsLayout();
  }

  /// The first line in view at the last layout, and its top then.
  ({int line, double top})? _anchor;

  /// How far into the note it was scrolled at the last layout with its end
  /// on the bottom. A view no further than that was no view into the room
  /// after the note, and the note getting shorter or the viewport taller
  /// doesn't put it there: it keeps the end on the bottom, as before there
  /// was room past it. Null after a reveal, which places the view itself.
  double? _lastEnd;

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _noteLayout._sliver = this;
  }

  @override
  void detach() {
    if (identical(_noteLayout._sliver, this)) _noteLayout._sliver = null;
    super.detach();
  }

  void _edited(LineEdit edit) {
    final anchor = _anchor;
    if (anchor != null && anchor.line > edit.line) {
      _anchor = (
        line: anchor.line < edit.line + edit.removed
            ? edit.line
            : anchor.line - edit.removed + edit.inserted,
        top: anchor.top,
      );
    }
    markNeedsLayout();
  }

  BoxConstraints _constraintsFor(int line) {
    final height = _noteLayout._heights!.heightOf(line);
    return constraints.asBoxConstraints(minExtent: height, maxExtent: height);
  }

  void _place(RenderBox child, int line) {
    (child.parentData! as SliverMultiBoxAdaptorParentData).layoutOffset =
        _noteLayout._heights!.topOf(line);
  }

  @override
  void performLayout() {
    final constraints = this.constraints;
    childManager
      ..didStartLayout()
      ..setDidUnderflow(false);
    final layout = _noteLayout
      .._setWidth(
        _noteLayout.columnWidth ??
            math.max(0.0, constraints.crossAxisExtent - _noteLayout.caretRoom),
        constraints.crossAxisExtent,
      );
    final heights = layout._heights!;
    final count = heights.length;
    assert(count == layout.length, 'The note was edited without edited().');

    final reveal = layout.revealOnLayout;
    layout.revealOnLayout = null;
    final target = reveal?.call(constraints);
    if (target != null) {
      final moved = target - constraints.scrollOffset;
      if (moved.abs() > precisionErrorTolerance) {
        _anchor = layout.revealAnchor;
        _lastEnd = null;
        geometry = SliverGeometry(scrollOffsetCorrection: moved);
        layout.revealAnchor = null;
        return;
      }
    }
    layout.revealAnchor = null;

    final anchor = _anchor;
    if (anchor != null && anchor.line < count) {
      final moved = heights.topOf(anchor.line) - anchor.top;
      if (moved.abs() > precisionErrorTolerance) {
        _anchor = (line: anchor.line, top: anchor.top + moved);
        geometry = SliverGeometry(scrollOffsetCorrection: moved);
        return;
      }
    }

    final scrollOffset = constraints.scrollOffset;
    final below =
        layout.coveredBelow?.call(constraints.viewportMainAxisExtent) ?? 0;
    final shown = constraints.viewportMainAxisExtent - below;
    final lastEnd = _lastEnd;
    if (lastEnd != null &&
        scrollOffset <= lastEnd + precisionErrorTolerance &&
        scrollOffset + 2 * shown >= heights.total) {
      final end = layout.endOffset(constraints, below: below);
      if (scrollOffset > end + precisionErrorTolerance) {
        _anchor = null;
        layout.onEndKept?.call();
        geometry = SliverGeometry(scrollOffsetCorrection: end - scrollOffset);
        return;
      }
    }

    final first = heights.lineAt(scrollOffset);
    final firstTop = heights.topOf(first);
    final cacheStart = scrollOffset + constraints.cacheOrigin;
    final cacheEnd = cacheStart + constraints.remainingCacheExtent;
    for (
      var line = first, top = firstTop;
      line < count && top < cacheEnd;
      line++
    ) {
      top += layout.measure(line);
    }
    for (
      var line = first - 1;
      line >= 0 && heights.topOf(line + 1) > cacheStart;
      line--
    ) {
      layout.measure(line);
    }
    final moved = heights.topOf(first) - firstTop;
    if (moved.abs() > precisionErrorTolerance) {
      _anchor = (line: first, top: firstTop + moved);
      geometry = SliverGeometry(scrollOffsetCorrection: moved);
      return;
    }

    final firstIndex = heights.lineAt(math.max(0, cacheStart));
    final lastIndex = math.max(firstIndex, heights.lineAt(cacheEnd));
    var leading = 0;
    for (
      var child = firstChild;
      child != null && indexOf(child) < firstIndex;
      child = childAfter(child)
    ) {
      leading++;
    }
    var trailing = 0;
    for (
      var child = lastChild;
      child != null && indexOf(child) > lastIndex;
      child = childBefore(child)
    ) {
      trailing++;
    }
    collectGarbage(leading, trailing);

    if (firstChild == null &&
        !addInitialChild(
          index: firstIndex,
          layoutOffset: heights.topOf(firstIndex),
        )) {
      geometry = SliverGeometry(
        scrollExtent: heights.total,
        maxPaintExtent: heights.total,
      );
      childManager.didFinishLayout();
      return;
    }

    RenderBox? previous;
    for (var line = indexOf(firstChild!) - 1; line >= firstIndex; line--) {
      layout.measure(line);
      final child = insertAndLayoutLeadingChild(_constraintsFor(line))!;
      _place(child, line);
      previous ??= child;
    }
    if (previous == null) {
      final line = indexOf(firstChild!);
      layout.measure(line);
      firstChild!.layout(_constraintsFor(line));
      _place(firstChild!, line);
      previous = firstChild;
    }
    for (var line = indexOf(previous!) + 1; line <= lastIndex; line++) {
      layout.measure(line);
      var child = childAfter(previous!);
      if (child == null || indexOf(child) != line) {
        child = insertAndLayoutChild(_constraintsFor(line), after: previous);
        if (child == null) break;
      } else {
        child.layout(_constraintsFor(line));
      }
      _place(child, line);
      previous = child;
    }

    final from = heights.topOf(indexOf(firstChild!));
    final to = heights.topOf(indexOf(lastChild!) + 1);
    final total = heights.total;
    geometry = SliverGeometry(
      scrollExtent: total,
      paintExtent: calculatePaintOffset(constraints, from: from, to: to),
      cacheExtent: calculateCacheOffset(constraints, from: from, to: to),
      maxPaintExtent: total,
      hasVisualOverflow: true,
    );
    _anchor = (line: first, top: firstTop);
    _lastEnd = math.max(0, total - shown);
    childManager.didFinishLayout();
  }

  /// Every row in the viewport or in the bleed over and under it, whole:
  /// the adaptor's own paint leaves out a row lying wholly outside the
  /// viewport, which would pop away rather than slide under the row.
  @override
  void paint(PaintingContext context, Offset offset) {
    assert(constraints.axisDirection == AxisDirection.down);
    final bleed = _noteLayout.bleed;
    final end = constraints.remainingPaintExtent + bleed.bottom;
    for (var child = firstChild; child != null; child = childAfter(child)) {
      final top = childMainAxisPosition(child);
      if (top < end && top + paintExtentOf(child) > -bleed.top) {
        context.paintChild(
          child,
          offset + Offset(childCrossAxisPosition(child), top),
        );
      }
    }
  }
}

class _NoteLine extends MultiChildRenderObjectWidget {
  _NoteLine(this.layout, this.line, this.span, this.trailing)
    : super(
        children: [
          ...WidgetSpan.extractFromInlineSpan(span.span, layout.scaler),
          ?trailing?.leader,
          ?trailing?.child,
        ],
      );

  final NoteLayout layout;
  final int line;
  final LineSpan span;
  final LineTrailing? trailing;

  LineTrailingPlacement? get _placement => switch (trailing) {
    null => null,
    final trailing => (
      right: trailing.right,
      leader: trailing.leader != null,
      height: trailing.height,
    ),
  };

  @override
  RenderNoteLine createRenderObject(BuildContext context) =>
      RenderNoteLine(layout, line, span, _placement);

  @override
  void updateRenderObject(BuildContext context, RenderNoteLine renderObject) {
    renderObject
      ..noteLayout = layout
      ..line = line
      ..span = span
      ..trailing = _placement;
  }
}

/// Where a line puts what it shows past its writing; see [LineTrailing].
typedef LineTrailingPlacement = ({double right, bool leader, double height});

/// One line of the note: its paragraph, the widgets set in it, and what it
/// shows past its writing, which comes after them among its children.
class RenderNoteLine extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, TextParentData>,
        RenderInlineChildrenContainerDefaults {
  RenderNoteLine(this._noteLayout, this._line, this._span, this._trailing);

  NoteLayout _noteLayout;
  set noteLayout(NoteLayout value) {
    if (identical(value, _noteLayout)) return;
    _noteLayout = value;
    markNeedsLayout();
  }

  int _line;
  int get line => _line;
  set line(int value) {
    if (value == _line) return;
    _line = value;
    markNeedsLayout();
  }

  LineSpan _span;
  set span(LineSpan value) {
    if (identical(value, _span)) return;
    _span = value;
    _widgets = null;
    markNeedsLayout();
  }

  /// Where each widget set in the line sits among its characters, in the
  /// order they come.
  List<int> get _widgetOffsets => _widgets ??= () {
    if (_span.placeholders.isEmpty) return const <int>[];
    final offsets = <int>[];
    var at = 0;
    _span.span.visitChildren((span) {
      if (span is PlaceholderSpan) {
        offsets.add(at++);
      } else if (span is TextSpan) {
        at += span.text?.length ?? 0;
      }
      return true;
    });
    return offsets;
  }();
  List<int>? _widgets;

  LineTrailingPlacement? _trailing;
  set trailing(LineTrailingPlacement? value) {
    if (value == _trailing) return;
    _trailing = value;
    markNeedsLayout();
  }

  /// What the line shows past its writing, and the leader to it, and where
  /// each is, once laid out.
  RenderBox? get _trailingChild => _trailing == null ? null : lastChild;
  RenderBox? get _leaderChild =>
      _trailing?.leader ?? false ? childBefore(lastChild!) : null;
  Offset? _trailingAt;
  Offset? _leaderAt;

  TextPainter? _paragraph;

  /// The paragraph the line was last laid out with.
  TextPainter get paragraph => _paragraph!;

  @override
  bool get sizedByParent => true;

  @override
  Size computeDryLayout(BoxConstraints constraints) => constraints.biggest;

  @override
  void performLayout() {
    final paragraph = _paragraph = _noteLayout.paragraphOf(_line);
    // As a paragraph lays its inline widgets out: as wide as the line at
    // most, and as tall as they like.
    final inline = BoxConstraints(maxWidth: _noteLayout.width!);
    var child = firstChild;
    for (var i = 0; i < _span.placeholders.length && child != null; i++) {
      child.layout(inline);
      child = childAfter(child);
    }
    positionInlineChildren(paragraph.inlinePlaceholderBoxes ?? const []);
    _layOutTrailing(paragraph);
  }

  void _layOutTrailing(TextPainter paragraph) {
    final trailing = _trailing;
    final child = _trailingChild;
    if (trailing == null || child == null) return;
    child.layout(BoxConstraints(maxWidth: size.width), parentUsesSize: true);
    final width = child.size.width;
    if (_noteLayout.trailsUnder(_line)) {
      final top = paragraph.height;
      _trailingAt = Offset(
        trailing.right <= 0
            ? _wordsLeft(paragraph)
            : math.max(0.0, trailing.right - width),
        top + (size.height - top - child.size.height) / 2,
      );
      // Under the writing there is nothing for a leader to lead from.
      _leaderChild?.layout(BoxConstraints.tight(Size.zero));
      _leaderAt = Offset.zero;
      return;
    }
    final row = _lastRowOf(paragraph, _noteLayout.lines[_line].length);
    final start = row.right + lineTrailingGap;
    var left = trailing.right - width;
    if (left < start) left = math.min(start, size.width - width);
    left = math.max(0.0, left);
    final middle = trailing.height > row.height
        ? size.height / 2
        : row.top + row.height / 2;
    _trailingAt = Offset(left, middle - child.size.height / 2);
    final leader = _leaderChild;
    if (leader == null) return;
    // A result's figures and the dots that lead to them stand on the
    // writing's baseline, as a contents page sets its leaders.
    final metrics = paragraph.computeLineMetrics();
    final baseline = metrics.isEmpty ? null : metrics.last.baseline;
    final figures = child.getDistanceToBaseline(
      TextBaseline.alphabetic,
      onlyReal: true,
    );
    if (baseline != null && figures != null) {
      _trailingAt = Offset(left, baseline - figures);
    }
    leader.layout(
      BoxConstraints.tight(
        Size(
          math.max(0.0, left - lineTrailingGap - start),
          baseline == null ? row.height : baseline - row.top,
        ),
      ),
    );
    _leaderAt = Offset(start, row.top);
  }

  /// Where the line's words start, past a list's marker, as its later rows
  /// do: a child under the writing lines up with them.
  double _wordsLeft(TextPainter paragraph) => _span.hang > 0
      ? paragraph
            .getOffsetForCaret(TextPosition(offset: _span.hang), Rect.zero)
            .dx
      : _lastRowOf(paragraph, _noteLayout.lines[_line].length).left;

  /// Under a code block's last line, while the pointer is over a block that
  /// runs past the column: a thin scrollbar in the panel's foot, as Kapy
  /// AI's answers show one.
  void _paintSideBar(Canvas canvas, Offset offset) {
    final layout = _noteLayout;
    final block = layout.sideBlockOf(_line);
    if (block == null ||
        (block != layout._sideHovered && block != layout.sideDragged)) {
      return;
    }
    final last =
        _line + 1 >= layout.length ||
        layout.spanAt(_line + 1).scrolls != _span.scrolls;
    if (!last) return;
    final extent = layout.sideExtent(block);
    if (extent <= 0) return;
    final width = layout.width!;
    // A hidden closing fence keeps a row of the panel's foot and the gap
    // after it; the panel's foot is the room for the bar.
    var bottom = size.height;
    if (_line + 1 < layout.length) {
      final next = layout.spanAt(_line + 1);
      if (next.scrolls == null && next.row == EditorMetrics.codeCloseRow) {
        final row = layout.paragraphOf(_line + 1).height;
        bottom += EditorMetrics.codePanelBottom * row / next.row!;
      }
    }
    final thickness = layout.sideBarThickness;
    const margin = 10.0;
    final track = Rect.fromLTRB(
      margin,
      bottom - 3 - thickness,
      width - margin,
      bottom - 3,
    );
    final length = math.max(24.0, track.width * width / (width + extent));
    final left =
        track.left +
        (track.width - length) * layout.sideScrolled(block) / extent;
    final thumb = Rect.fromLTWH(left, track.top, length, thickness);
    layout._sideBar = (block: block, line: this, thumb: thumb, track: track);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        thumb.shift(offset),
        Radius.circular(thickness / 2),
      ),
      Paint()..color = layout.sideBarColor,
    );
  }

  /// Fades the writing in [room] out over its last [codeFade] at the edges
  /// past which the line goes on.
  static void _fadeCutEdges(
    Canvas canvas,
    Rect room, {
    required bool left,
    required bool right,
  }) {
    final fade = math.min(codeFade, room.width / 4);
    void edge(Rect rect, Alignment from, Alignment to) => canvas.drawRect(
      rect,
      Paint()
        ..blendMode = BlendMode.dstOut
        ..shader = LinearGradient(
          begin: from,
          end: to,
          colors: const [Color(0x00000000), Color(0xFF000000)],
        ).createShader(rect),
    );
    if (left) {
      edge(
        Rect.fromLTWH(room.left, room.top, fade, room.height),
        Alignment.centerRight,
        Alignment.centerLeft,
      );
    }
    if (right) {
      edge(
        Rect.fromLTWH(room.right - fade, room.top, fade, room.height),
        Alignment.centerLeft,
        Alignment.centerRight,
      );
    }
  }

  /// How wide the fade at a code line's cut edge is.
  static const double codeFade = 24;

  @override
  void paint(PaintingContext context, Offset offset) {
    if (_span.folded) return;
    final layout = _noteLayout;
    final marks = layout.marks;
    final paragraph = _paragraph!;
    final start = layout.lines.startOf(_line);
    final end = start + layout.lines[_line].length;
    final selection = marks.selection;
    final inked = <Rect>[];
    // A code block's line scrolled sideways shows its writing only between
    // the panel's paddings, which stay where they are as it goes under them.
    final sideways = paragraph is SideScrollTextPainter;
    Rect? room;
    var cutLeft = false;
    var cutRight = false;
    if (sideways) {
      room = Rect.fromLTWH(
        offset.dx + paragraph.inset,
        offset.dy,
        math.max(0.0, layout.width! - 2 * paragraph.inset),
        size.height,
      );
      // Writing that runs on under either padding fades out at that edge,
      // so a cut line shows there is more of it (KAP-1052).
      final scrolled = paragraph.scrolled();
      cutLeft = scrolled > 0.5;
      cutRight = paragraph.contentWidth - layout.width! - scrolled > 0.5;
      context.canvas
        ..save()
        ..clipRect(room);
      if (cutLeft || cutRight) context.canvas.saveLayer(room, Paint());
    }
    if (marks.wash case final wash?) {
      _paintWash(context.canvas, offset, wash, start, end);
    }
    if (marks.found case final found?) {
      _paintFound(context.canvas, offset, found, start, end, inked);
    }
    final selectionColor = marks.selectionColor;
    final fill =
        selectionColor != null &&
            selection.isValid &&
            selection.start <= end &&
            selection.end > start
        ? (Paint()..color = selectionColor)
        : null;
    final selectedWidgets = fill == null
        ? const <({int widget, Rect? row})>[]
        : _paintSelection(
            context.canvas,
            offset,
            math.max(selection.start, start) - start,
            math.min(selection.end, end) - start,
            fill,
          );
    final caretColor = marks.caretColor;
    final extent = selection.extentOffset;
    final caret =
        caretColor != null &&
            selection.isValid &&
            selection.isCollapsed &&
            extent >= start &&
            extent <= end
        ? layout.caretRectOn(
            paragraph,
            extent,
            extent - start,
            selection.affinity,
            marks.caret,
          )
        : null;
    if (caret != null && !marks.caret.aboveText && !sideways) {
      _paintCaret(context.canvas, caret, offset, marks.caret, caretColor!);
    }
    if (inked.isEmpty) {
      paragraph.paint(context.canvas, offset);
    } else {
      // The match being looked at is set in one ink on its strong fill, so a
      // unit or a keyword in a quieter ink still reads on it: the writing is
      // drawn around it as usual, then again inside it in that ink.
      final canvas = context.canvas;
      canvas.save();
      for (final rect in inked) {
        canvas.clipRect(rect, clipOp: ClipOp.difference);
      }
      paragraph.paint(canvas, offset);
      canvas.restore();
      canvas.save();
      canvas.clipPath(inked.fold(Path(), (path, rect) => path..addRect(rect)));
      canvas.saveLayer(
        inked.reduce((a, b) => a.expandToInclude(b)),
        Paint()
          ..colorFilter = ColorFilter.mode(
            marks.found!.currentInk,
            BlendMode.srcATop,
          ),
      );
      paragraph.paint(canvas, offset);
      canvas.restore();
      canvas.restore();
    }
    if (sideways) {
      if (cutLeft || cutRight) {
        _fadeCutEdges(context.canvas, room!, left: cutLeft, right: cutRight);
        context.canvas.restore();
      }
      context.canvas.restore();
      _paintSideBar(context.canvas, offset);
    }
    paintInlineChildren(context, offset);
    // A widget draws over whatever is under it, so the selection over one
    // is drawn after it, as far as the widget reaches: no taller than its
    // row when it shares the line with writing.
    var child = firstChild;
    var index = 0;
    for (final (:widget, :row) in selectedWidgets) {
      for (; index < widget; index++) {
        child = childAfter(child!);
      }
      final at = (child!.parentData! as TextParentData).offset;
      if (at == null) continue;
      final drawn = at & child.size;
      context.canvas.drawRect(
        (row == null
                ? drawn
                : Rect.fromLTRB(
                    math.min(row.left, drawn.left),
                    row.top,
                    math.max(row.right, drawn.right),
                    row.bottom,
                  ))
            .shift(offset),
        fill!,
      );
    }
    if (caret != null && (marks.caret.aboveText || sideways)) {
      // A caret at either end of a code line sits in its padding, so it is
      // clipped to the column rather than to the writing's room.
      if (sideways) {
        context.canvas
          ..save()
          ..clipRect(
            Rect.fromLTWH(offset.dx, offset.dy, layout.width!, size.height),
          );
      }
      _paintCaret(context.canvas, caret, offset, marks.caret, caretColor!);
      if (sideways) context.canvas.restore();
    }
    if (_leaderChild case final leader?) {
      context.paintChild(leader, offset + _leaderAt!);
    }
    if (_trailingChild case final child?) {
      context.paintChild(child, offset + _trailingAt!);
    }
    final handles = marks.handles;
    if (handles == null || !selection.isValid) return;
    void lead(LayerLink link, {required bool first}) {
      final range = TextSelection(
        baseOffset: math.max(selection.start, start) - start,
        extentOffset: math.min(selection.end, end) - start,
        affinity: selection.affinity,
      );
      final at = layout.handleAt?.call(
        first ? selection.start : selection.end,
        start: first,
      );
      context.pushLayer(
        LeaderLayer(
          link: link,
          offset:
              offset +
              (at ??
                  handlePointIn(
                    paragraph,
                    range,
                    start: first,
                    width: layout.width!,
                  )),
        ),
        (context, offset) {},
        Offset.zero,
      );
    }

    if (selection.start >= start && selection.start <= end) {
      lead(handles.start, first: true);
    }
    if (selection.end >= start && selection.end <= end) {
      lead(handles.end, first: false);
    }
  }

  /// Fills what [wash] covers on this line, [start] to [end] in the note,
  /// a rounded band to a row, 8 px past the words on either side.
  void _paintWash(
    Canvas canvas,
    Offset offset,
    NoteWash wash,
    int start,
    int end,
  ) {
    final fill = Paint()..color = wash.color;
    for (final range in wash.ranges) {
      final from = math.max(range.start, start) - start;
      final to = math.min(range.end, end) - start;
      if (from >= to) continue;
      final rows = <Rect>[];
      final drawn =
          _noteLayout.selectionOf?.call(
            _line,
            TextRange(start: from, end: to),
          ) ??
          [
            for (final box in _paragraph!.getBoxesForSelection(
              TextSelection(baseOffset: from, extentOffset: to),
              boxHeightStyle: BoxHeightStyle.strut,
            ))
              box.toRect(),
          ];
      for (final rect in drawn) {
        final row = rows.indexWhere((row) => (row.top - rect.top).abs() < 0.5);
        if (row < 0) {
          rows.add(rect);
        } else {
          rows[row] = rows[row].expandToInclude(rect);
        }
      }
      for (final row in rows) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTRB(
              row.left - 8,
              row.top,
              row.right + 8,
              row.bottom,
            ).shift(offset),
            const Radius.circular(8),
          ),
          fill,
        );
      }
    }
  }

  /// Fills what a find found on this line, [start] to [end] in the note,
  /// under its writing, the way the selection is filled.
  void _paintFound(
    Canvas canvas,
    Offset offset,
    NoteFound found,
    int start,
    int end,
    List<Rect> inked,
  ) {
    final ranges = found.ranges;
    var first = 0;
    var last = ranges.length;
    while (first < last) {
      final middle = (first + last) >> 1;
      if (ranges[middle].end <= start) {
        first = middle + 1;
      } else {
        last = middle;
      }
    }
    for (var i = first; i < ranges.length && ranges[i].start < end; i++) {
      final from = math.max(ranges[i].start, start) - start;
      final to = math.min(ranges[i].end, end) - start;
      if (from >= to) continue;
      _paintSelection(
        canvas,
        offset,
        from,
        to,
        Paint()..color = i == found.current ? found.currentColor : found.color,
        i == found.current ? inked : null,
      );
    }
  }

  /// Fills the selection under the line's writing, from [from] to [to] in
  /// the line's own offsets, and answers which of the widgets set in the line
  /// it holds, by their place among them, and the row each stands on where
  /// the line holds writing as well.
  List<({int widget, Rect? row})> _paintSelection(
    Canvas canvas,
    Offset offset,
    int from,
    int to,
    Paint fill, [
    List<Rect>? drawnInto,
  ]) {
    void fillRect(Rect rect) {
      canvas.drawRect(rect, fill);
      drawnInto?.add(rect);
    }

    final layout = _noteLayout;
    final paragraph = _paragraph!;
    final length = layout.lines[_line].length;
    if (from == to) {
      // A blank line shows its line break selected as a selected space,
      // which is how its paragraph is laid out, unless the layout draws it.
      if (length == 0 && _line < layout.length - 1) {
        final drawn = layout.selectionOf?.call(_line, TextRange.collapsed(0));
        if (drawn != null) {
          for (final rect in drawn) {
            fillRect(rect.shift(offset));
          }
          return const [];
        }
        for (final box in paragraph.getBoxesForSelection(
          const TextSelection(baseOffset: 0, extentOffset: 1),
          boxHeightStyle: BoxHeightStyle.strut,
        )) {
          fillRect(box.toRect().shift(offset));
        }
      }
      return const [];
    }
    final drawn = layout.selectionOf?.call(
      _line,
      TextRange(start: from, end: to),
    );
    if (drawn != null) {
      final clip = layout.selectionClipOf?.call(_line);
      if (clip != null) {
        canvas
          ..save()
          ..clipRRect(clip.shift(offset));
      }
      for (final rect in drawn) {
        fillRect(rect.shift(offset));
      }
      if (clip != null) canvas.restore();
      return const [];
    }
    final widgets = _widgetOffsets;
    final held = <({int widget, Rect? row})>[];
    final alone = widgets.length == length;
    var shown = false;
    var at = from;
    void fillWriting(int until) {
      if (at >= until) return;
      final selected = TextSelection(baseOffset: at, extentOffset: until);
      for (final box
          in paragraph is InsetTextPainter
              ? paragraph.getFillsForSelection(
                  selected,
                  boxHeightStyle: BoxHeightStyle.strut,
                )
              : paragraph.getBoxesForSelection(
                  selected,
                  boxHeightStyle: BoxHeightStyle.strut,
                )) {
        final rect = box.toRect();
        shown |= rect.width >= 1;
        fillRect(rect.shift(offset));
      }
    }

    for (var i = 0; i < widgets.length && widgets[i] < to; i++) {
      if (widgets[i] < from) continue;
      fillWriting(widgets[i]);
      final boxes = alone
          ? const <TextBox>[]
          : paragraph.getBoxesForSelection(
              TextSelection(
                baseOffset: widgets[i],
                extentOffset: widgets[i] + 1,
              ),
              boxHeightStyle: BoxHeightStyle.strut,
            );
      held.add((
        widget: i,
        row: boxes.isEmpty
            ? null
            : boxes
                  .map((box) => box.toRect())
                  .reduce((a, b) => a.expandToInclude(b)),
      ));
      at = widgets[i] + 1;
    }
    fillWriting(to);
    // A line whose writing is all hidden, such as a rule drawn in its place,
    // shows selected across the column once the whole of it is.
    if (!shown && held.isEmpty && from == 0 && to == length) {
      fillRect(Rect.fromLTWH(0, 0, layout.width!, size.height).shift(offset));
    }
    return held;
  }

  /// Draws the caret at [rect], snapped to the screen's pixels as
  /// [RenderEditable] snaps it.
  void _paintCaret(
    Canvas canvas,
    Rect rect,
    Offset offset,
    NoteCaret caret,
    Color color,
  ) {
    final global = localToGlobal(rect.topLeft);
    final pixel = 1 / caret.pixelRatio;
    final snapped = rect.shift(
      offset +
          Offset(
            (global.dx / pixel).round() * pixel - global.dx,
            (global.dy / pixel).round() * pixel - global.dy,
          ),
    );
    final fill = Paint()..color = color;
    final radius = caret.radius;
    if (radius == null) {
      canvas.drawRect(snapped, fill);
    } else {
      canvas.drawRRect(RRect.fromRectAndRadius(snapped, radius), fill);
    }
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    final trailing = _trailingChild;
    final at = _trailingAt;
    // A pill on a row of its own under the writing takes no tap on the
    // writing, which its target would otherwise reach up into.
    final onWriting =
        _noteLayout.trailsUnder(_line) && position.dy < paragraph.height;
    if (trailing != null &&
        at != null &&
        !onWriting &&
        result.addWithPaintOffset(
          offset: at,
          position: position,
          hitTest: (result, position) =>
              trailing.hitTest(result, position: position),
        )) {
      return true;
    }
    return hitTestInlineChildren(result, position);
  }

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) {
    final at = identical(child, _trailingChild)
        ? _trailingAt
        : identical(child, _leaderChild)
        ? _leaderAt
        : null;
    if (at == null) return defaultApplyPaintTransform(child, transform);
    transform.translateByDouble(at.dx, at.dy, 0, 1);
  }
}

/// The last row of a line [length] long laid out as [paragraph]: as tall as
/// the row, and as wide as the writing on it.
Rect _lastRowOf(TextPainter paragraph, int length) {
  final boxes = length == 0
      ? const <TextBox>[]
      : paragraph.getBoxesForSelection(
          TextSelection(baseOffset: 0, extentOffset: length),
          boxHeightStyle: BoxHeightStyle.max,
        );
  if (boxes.isEmpty) {
    return Rect.fromLTWH(0, 0, 0, paragraph.preferredLineHeight);
  }
  final top = boxes.map((box) => box.top).reduce(math.max);
  final row = boxes.where((box) => (box.top - top).abs() < 0.5);
  return Rect.fromLTRB(
    row.map((box) => box.left).reduce(math.min),
    top,
    row.map((box) => box.right).reduce(math.max),
    row.map((box) => box.bottom).reduce(math.max),
  );
}
