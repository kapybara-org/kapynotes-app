import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../calc/engine.dart' show LineResult;
import '../core/escape_key.dart';
import '../core/theme.dart';
import '../data/blob_store.dart';
import '../data/note.dart';
import '../data/note_attachment.dart';
import '../data/note_format.dart';
import '../images/note_image_provider.dart';
import 'editor/markdown_syntax.dart' show markdownCodeBlocks;
import 'floating_surface.dart';
import 'notes_list.dart' show DrawingThumbnail, NoteMedia;
import 'sidebar_timestamp.dart';
import 'tasks/task_marks.dart' show metaStyle, uiStyle;

/// A card beside the notes list showing what is inside the note under the
/// pointer: its title, where it is and when it was last changed, and how it
/// opens.
///
/// It waits for the pointer to come to rest on a row for [rest], so a sweep
/// down the list or a pointer passing on its way to the page shows nothing,
/// and then appears beside the list's right edge, level with the row, over
/// the page. While one shows, or for [warm] after it closes, the next row's
/// shows at once, until the pointer leaves the list. It is painted in the
/// overlay and takes no pointer, focus or semantics, so nothing under it
/// moves and every click, scroll and hover reaches what it covers. It goes
/// at once when the pointer leaves the row and on any press, scroll, key,
/// change of focus, menu or dialog, window resize or the window going to the
/// back, and after a press, a scroll or a key it waits for the pointer to
/// move before it comes back.
///
/// Rows take part through [NotePreviewTarget]; anything inside a row with a
/// hover of its own, such as a button or a tooltip, sits in a
/// [NotePreviewQuiet]. Without a [NotePreview] above them, as on a phone,
/// rows show nothing.
class NotePreview extends StatefulWidget {
  const NotePreview({
    super.key,
    required this.child,
    this.images,
    this.results,
  });

  /// The list the cards stand beside.
  final Widget child;

  /// What a note shows beside its lines, by line of its body from 0, for
  /// the card to show them beside the same lines. Null shows none.
  final Map<int, LineResult> Function(Note note)? results;

  /// Where a note's pictures are kept, for the thumbnail of one. Null shows
  /// a picture as a quiet frame.
  final BlobStore? images;

  /// How long the pointer rests on a row before its card shows.
  static const rest = Duration(milliseconds: 700);

  /// How long after a card closes the next one still shows at once.
  static const warm = Duration(milliseconds: 300);

  /// The card's fade in, when it is the first in a while.
  static const fade = Duration(milliseconds: 120);

  static const double width = 320;
  static const double maxHeight = 280;

  static const cardKey = ValueKey('note-preview');

  @override
  State<NotePreview> createState() => _NotePreviewState();
}

/// A row of the notes list whose note [NotePreview] shows while the pointer
/// rests on it.
class NotePreviewTarget extends StatefulWidget {
  const NotePreviewTarget({
    super.key,
    required this.note,
    required this.now,
    required this.displayTime,
    required this.child,
    this.enabled = true,
    this.private = false,
    this.folder,
  });

  final Note note;

  /// False where the note needs no card: open in a pane already, or on a
  /// phone's row.
  final bool enabled;

  /// Whether the card keeps to what the row itself shows, the title, where
  /// and when, as for a Hidden note or one the note limit holds.
  final bool private;

  /// The folder the note is filed in, which the card names.
  final String? folder;

  final DateTime Function() now;
  final DateTime Function(DateTime) displayTime;
  final Widget child;

  @override
  State<NotePreviewTarget> createState() => _NotePreviewTargetState();
}

/// Part of a row with a hover of its own, a button or a tooltip, where the
/// card stays away so the two never show together.
class NotePreviewQuiet extends StatefulWidget {
  const NotePreviewQuiet({super.key, required this.child});

  final Widget child;

  @override
  State<NotePreviewQuiet> createState() => _NotePreviewQuietState();
}

class _NotePreviewQuietState extends State<NotePreviewQuiet> {
  _NotePreviewState? _scope;
  var _inside = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _scope = _NotePreviewScope.of(context);
  }

  /// A region taken away with the pointer on it gets no exit, so it counts
  /// itself out as it goes.
  void _out() {
    if (!_inside) return;
    _inside = false;
    _scope?._quietOut();
  }

  @override
  void dispose() {
    _out();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scope = _scope;
    if (scope == null) return widget.child;
    return MouseRegion(
      onEnter: (_) {
        _inside = true;
        scope._quietIn();
      },
      onExit: (_) => _out(),
      child: widget.child,
    );
  }
}

class _NotePreviewScope extends InheritedWidget {
  const _NotePreviewScope({required this.state, required super.child});

  final _NotePreviewState state;

  static _NotePreviewState? of(BuildContext context) =>
      context.getInheritedWidgetOfExactType<_NotePreviewScope>()?.state;

  @override
  bool updateShouldNotify(_NotePreviewScope oldWidget) => false;
}

/// What the card shows, and where.
typedef _Shown = ({
  NotePreviewContent content,
  String meta,
  bool private,
  Rect row,
  double edge,
});

class _NotePreviewState extends State<NotePreview>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  OverlayEntry? _entry;
  final _shown = ValueNotifier<_Shown?>(null);
  late final _fade = AnimationController(
    vsync: this,
    duration: NotePreview.fade,
  );
  late final _opacity = CurvedAnimation(parent: _fade, curve: Curves.easeOut);

  _NotePreviewTargetState? _target;
  _NotePreviewTargetState? _hovered;
  _NotePreviewTargetState? _pressed;
  Rect? _targetAt;
  Timer? _rest;
  Timer? _cooling;
  var _warm = false;
  var _armed = true;
  var _quiet = 0;
  var _watching = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    HardwareKeyboard.instance.addHandler(_onKey);
    GestureBinding.instance.pointerRouter.addGlobalRoute(_onPointer);
    FocusManager.instance.addListener(_onFocus);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (ModalRoute.of(context)?.isCurrent ?? true) return;
    SchedulerBinding.instance.addPostFrameCallback((_) => _disarm());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    HardwareKeyboard.instance.removeHandler(_onKey);
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_onPointer);
    FocusManager.instance.removeListener(_onFocus);
    _rest?.cancel();
    _cooling?.cancel();
    _close();
    _opacity.dispose();
    _fade.dispose();
    _shown.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _disarm();
  }

  @override
  void didChangeMetrics() => _disarm();

  bool _onKey(KeyEvent event) {
    if (event is KeyUpEvent) return false;
    if (event.logicalKey == LogicalKeyboardKey.escape && _shown.value != null) {
      EscapeKey.taken(event);
    }
    _disarm();
    return false;
  }

  void _onPointer(PointerEvent event) {
    if (event is PointerDownEvent) {
      _hide();
    } else if (event is PointerScrollEvent ||
        event is PointerScrollInertiaCancelEvent ||
        event is PointerPanZoomStartEvent ||
        event is PointerScaleEvent) {
      _disarm();
    }
  }

  void _onFocus() => _disarm();

  bool _onScroll(ScrollNotification notification) {
    if (notification is ScrollStartNotification ||
        notification is ScrollUpdateNotification) {
      _disarm();
    }
    return false;
  }

  /// Gone, and gone until the pointer moves again.
  void _disarm() {
    _armed = false;
    _hovered = null;
    _hide(warm: false);
  }

  void _quietIn() {
    _quiet++;
    _hovered = null;
    _hide();
  }

  void _quietOut() => _quiet = math.max(0, _quiet - 1);

  void _moved(_NotePreviewTargetState target, PointerHoverEvent event) {
    if (event.kind != PointerDeviceKind.mouse) return;
    if (event.delta != Offset.zero) _armed = true;
    if (!_armed ||
        _quiet > 0 ||
        identical(_pressed, target) ||
        !target.widget.enabled ||
        !(ModalRoute.of(context)?.isCurrent ?? true)) {
      if (identical(_hovered, target)) _hovered = null;
      if (identical(_target, target)) _hide();
      return;
    }
    _hovered = target;
    if (identical(_target, target)) return;
    if (_target != null || _warm) return _show(target);
    _rest?.cancel();
    _rest = Timer(NotePreview.rest, () {
      if (identical(_hovered, target)) _show(target);
    });
  }

  void _pressedOn(_NotePreviewTargetState target) {
    _pressed = target;
    _hovered = null;
    _hide();
  }

  void _left(_NotePreviewTargetState target) {
    if (identical(_pressed, target)) _pressed = null;
    if (!identical(_hovered, target) && !identical(_target, target)) return;
    _hovered = null;
    _hide();
  }

  void _gone(_NotePreviewTargetState target) {
    if (identical(_pressed, target)) _pressed = null;
    if (identical(_hovered, target)) _hovered = null;
    if (identical(_target, target)) _hide(warm: false);
  }

  /// The note changed or the row stopped wanting a card.
  void _changed(_NotePreviewTargetState target) {
    if (!identical(_target, target)) return;
    if (!target.widget.enabled) return _gone(target);
    _settled(() {
      final shown = _shown.value;
      if (shown == null || !identical(_target, target) || !target.mounted) {
        return;
      }
      _shown.value = (
        content: _contentOf(target.widget.note),
        meta: target.meta,
        private: target.widget.private,
        row: shown.row,
        edge: shown.edge,
      );
    });
  }

  NotePreviewContent _contentOf(Note note) => NotePreviewContent.of(
    note,
    results: widget.results?.call(note) ?? const {},
  );

  /// Runs [change] now, or once the frame being built is done: the overlay
  /// takes no changes while the tree is being built or torn down.
  void _settled(VoidCallback change) {
    if (SchedulerBinding.instance.schedulerPhase !=
        SchedulerPhase.persistentCallbacks) {
      return change();
    }
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (mounted) change();
    });
  }

  Rect? _rectOf(RenderObject? box, RenderBox overlay) {
    if (box is! RenderBox || !box.attached || !box.hasSize) return null;
    return MatrixUtils.transformRect(
      box.getTransformTo(overlay),
      Offset.zero & box.size,
    );
  }

  void _show(_NotePreviewTargetState target) {
    _rest?.cancel();
    if (!mounted || !target.mounted) return;
    final overlay = Overlay.maybeOf(context)?.context.findRenderObject();
    if (overlay is! RenderBox || !overlay.attached) return;
    final row = _rectOf(target.context.findRenderObject(), overlay);
    final list = _rectOf(context.findRenderObject(), overlay);
    if (row == null || list == null) return;
    final animate =
        _target == null &&
        !_warm &&
        !(MediaQuery.maybeDisableAnimationsOf(context) ?? false);
    _target = target;
    _targetAt = _rectOf(target.context.findRenderObject(), _root);
    _cooling?.cancel();
    _warm = false;
    _shown.value = (
      content: _contentOf(target.widget.note),
      meta: target.meta,
      private: target.widget.private,
      row: row,
      edge: list.right,
    );
    _open();
    if (animate) {
      _fade.forward(from: 0);
    } else {
      _fade.value = 1;
    }
    _watch();
  }

  RenderBox get _root => context.findRenderObject()! as RenderBox;

  /// Each frame while a card shows, whether its row is still where it was:
  /// a row that moves under a still pointer, as the list reorders, takes its
  /// card with it.
  void _watch() {
    if (_watching) return;
    _watching = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _watching = false;
      final target = _target;
      if (target == null || !mounted) return;
      final at = target.mounted
          ? _rectOf(target.context.findRenderObject(), _root)
          : null;
      if (at == null || at != _targetAt) return _hide(warm: false);
      _watch();
    });
  }

  void _hide({bool warm = true}) {
    _rest?.cancel();
    if (_target == null) {
      if (!warm) _cool();
      return;
    }
    _target = null;
    _targetAt = null;
    _settled(() {
      if (_target != null) return;
      _fade.value = 0;
      _shown.value = null;
      _close();
    });
    if (!warm) return _cool();
    _warm = true;
    _cooling?.cancel();
    _cooling = Timer(NotePreview.warm, _cool);
  }

  void _cool() {
    _cooling?.cancel();
    _warm = false;
  }

  /// The card's place in the window's overlay, above the list and the page.
  void _open() {
    if (_entry != null) return;
    final overlay = Overlay.maybeOf(context);
    if (overlay == null) return;
    overlay.insert(
      _entry = OverlayEntry(
        builder: (_) => IgnorePointer(
          child: ExcludeSemantics(
            child: ValueListenableBuilder(
              valueListenable: _shown,
              builder: (context, shown, _) {
                if (shown == null) return const SizedBox.shrink();
                return CustomSingleChildLayout(
                  delegate: _Placement(row: shown.row, edge: shown.edge),
                  child: FadeTransition(
                    opacity: _opacity,
                    child: NotePreviewCard(
                      content: shown.content,
                      meta: shown.meta,
                      private: shown.private,
                      images: widget.images,
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  void _close() {
    final entry = _entry;
    _entry = null;
    entry
      ?..remove()
      ..dispose();
  }

  @override
  Widget build(BuildContext context) => _NotePreviewScope(
    state: this,
    child: MouseRegion(
      opaque: false,
      onExit: (_) {
        _hovered = null;
        _hide(warm: false);
      },
      child: NotificationListener<ScrollNotification>(
        onNotification: _onScroll,
        child: widget.child,
      ),
    ),
  );
}

class _NotePreviewTargetState extends State<NotePreviewTarget> {
  _NotePreviewState? _scope;

  /// Where the note is filed and when it was last changed, as the list
  /// words it, or how long it has left in Recently deleted.
  String get meta {
    final note = widget.note;
    final ends = note.trashEndsAt;
    return [
      ?widget.folder,
      ends != null
          ? SidebarTimestamp.daysLeft(ends, now: widget.now())
          : SidebarTimestamp.edited(
              note.updatedAt,
              now: widget.now(),
              displayTime: widget.displayTime,
            ),
    ].join(' · ');
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _scope = _NotePreviewScope.of(context);
  }

  @override
  void didUpdateWidget(NotePreviewTarget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.note != widget.note ||
        oldWidget.enabled != widget.enabled ||
        oldWidget.private != widget.private ||
        oldWidget.folder != widget.folder) {
      _scope?._changed(this);
    }
  }

  @override
  void dispose() {
    _scope?._gone(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scope = _scope;
    if (scope == null) return widget.child;
    return MouseRegion(
      onHover: (event) => scope._moved(this, event),
      onExit: (_) => scope._left(this),
      child: Listener(
        onPointerDown: (_) => scope._pressedOn(this),
        child: widget.child,
      ),
    );
  }
}

/// Beside the list's right [edge], level with the [row], kept inside the
/// window. Where the window leaves no room beside the list, it goes under the
/// row, or over it, and never on it.
class _Placement extends SingleChildLayoutDelegate {
  const _Placement({required this.row, required this.edge});

  final Rect row;
  final double edge;

  static const double _margin = 8;
  static const double _gap = 8;

  bool _beside(Size size) =>
      edge + _gap + NotePreview.width + _margin <= size.width;

  double _below(Size size) => size.height - row.bottom - _gap - _margin;
  double _above() => row.top - _gap - _margin;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    final size = constraints.biggest;
    final room = _beside(size)
        ? size.height - _margin * 2
        : math.max(_below(size), _above());
    return BoxConstraints(
      maxWidth: math.max(
        0,
        math.min(NotePreview.width, size.width - _margin * 2),
      ),
      maxHeight: math.max(0, math.min(NotePreview.maxHeight, room)),
    );
  }

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    double clamp(double value, double low, double high) =>
        high < low ? low : value.clamp(low, high);
    if (_beside(size)) {
      return Offset(
        edge + _gap,
        clamp(row.top, _margin, size.height - childSize.height - _margin),
      );
    }
    final left = clamp(
      row.left,
      _margin,
      size.width - childSize.width - _margin,
    );
    final below = _below(size);
    return childSize.height <= below || below >= _above()
        ? Offset(left, row.bottom + _gap)
        : Offset(left, row.top - _gap - childSize.height);
  }

  @override
  bool shouldRelayout(_Placement oldDelegate) =>
      row != oldDelegate.row || edge != oldDelegate.edge;
}

/// What the card reads out of a note: the opening of it, a few blocks and a
/// couple of kilobytes at most, read once for each version of the note.
@immutable
class NotePreviewContent {
  const NotePreviewContent._({
    required this.title,
    required this.blocks,
    required this.more,
    required this.empty,
    this.drawing,
  });

  final String title;
  final List<PreviewBlock> blocks;

  /// Whether the note goes on past what [blocks] hold.
  final bool more;

  /// Whether the note has nothing under its title, which the card says the
  /// way the list does.
  final bool empty;

  /// The canvas of a drawing, drawn in place of [blocks].
  final Note? drawing;

  /// How much of the body is read, at most.
  static const int maxChars = 2048;

  /// How many blocks are kept, at most. The card shows about eight lines.
  static const int maxBlocks = 10;

  static final _read = Expando<(Map<int, LineResult>, NotePreviewContent)>();

  /// [note] as the card shows it, with [results] beside the lines that
  /// show one in the note.
  static NotePreviewContent of(
    Note note, {
    Map<int, LineResult> results = const {},
  }) {
    if (_read[note] case (
      final read,
      final content,
    ) when _sameResults(read, results)) {
      return content;
    }
    final content = _build(note, results);
    _read[note] = (results, content);
    return content;
  }

  static bool _sameResults(Map<int, LineResult> a, Map<int, LineResult> b) =>
      a.length == b.length &&
      a.entries.every(
        (entry) =>
            b[entry.key]?.text == entry.value.text &&
            b[entry.key]?.isTotal == entry.value.isTotal,
      );

  static final _fence = RegExp(r'^\s*(```|~~~)');
  static final _heading = RegExp(r'^\s{0,3}(#{1,6})\s+(.*)$');
  static final _task = RegExp(
    r'^([ \t]*)(?:([☐☑])|[-*+] \[([ xX])\])[ \t]+(?=\S)(.*)$',
  );
  static final _bullet = RegExp(r'^([ \t]*)[-*+•][ \t]+(.*)$');
  static final _number = RegExp(r'^([ \t]*)(\d{1,4}[.)])[ \t]+(.*)$');
  static final _quote = RegExp(r'^\s*>\s?(.*)$');
  static final _rule = RegExp(r'^\s{0,3}([-*_])(?:\s*\1){2,}\s*$');

  static NotePreviewContent _build(Note note, Map<int, LineResult> results) {
    if (note.isDrawing) {
      return NotePreviewContent._(
        title: note.name,
        blocks: const [],
        more: false,
        empty: note.isEmpty,
        drawing: note,
      );
    }
    final body = note.body;
    final source = body.length > maxChars ? body.substring(0, maxChars) : body;
    final refs = {for (final ref in note.attachments) ref.offset: ref};
    final blocks = <PreviewBlock>[];
    var more = body.length > maxChars;
    var titled = false;
    var start = 0;
    List<List<List<PreviewRun>>>? table;
    List<String>? code;

    void endTable() {
      if (table case final rows?) blocks.add(PreviewTable(rows));
      table = null;
    }

    void endCode() {
      if (code case final lines? when lines.isNotEmpty) {
        blocks.add(PreviewCode(lines.take(6).join('\n')));
      }
      code = null;
    }

    final codeBlocks = markdownCodeBlocks(source);
    var codeBlock = 0;
    final lines = source.split('\n');
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      final lineStart = start;
      final lineEnd = start + line.length;
      start += line.length + 1;
      if (blocks.length >= maxBlocks) {
        more = true;
        break;
      }
      final words = line.replaceAll(NoteAttachmentRef.placeholder, '');
      final media = <PreviewBlock>[
        for (
          var at = line.indexOf(NoteAttachmentRef.placeholder);
          at >= 0;
          at = line.indexOf(NoteAttachmentRef.placeholder, at + 1)
        )
          ?_mediaBlock(refs[lineStart + at]),
      ];
      if (!titled) {
        blocks.addAll(media);
        if (words.trim().isNotEmpty) titled = true;
        continue;
      }
      while (codeBlock < codeBlocks.length &&
          codeBlocks[codeBlock].end <= lineStart) {
        codeBlock++;
        endCode();
      }
      if (codeBlock < codeBlocks.length &&
          codeBlocks[codeBlock].start < math.max(lineEnd, lineStart + 1)) {
        // Drawn as code in the note, so shown as code here: its fences left
        // out, and nothing in it read as a task, a heading or a list.
        endTable();
        final block = codeBlocks[codeBlock];
        final opens = block.start >= lineStart;
        final closes = lineEnd >= block.end;
        if (!((opens || closes) && _fence.hasMatch(line))) {
          (code ??= []).add(words);
        }
        continue;
      }
      if (tableRowCells(words) case final cells?) {
        if (cells.isNotEmpty) {
          (table ??= []).add([for (final cell in cells) _plain(cell)]);
        }
        continue;
      }
      endTable();
      final text = words.trimRight();
      if (text.trim().isNotEmpty) {
        final block = _lineBlock(text, note, lineStart);
        blocks.add(switch ((block, results[i])) {
          (final PreviewText text, final result?) => text.withResult(result),
          _ => block,
        });
      }
      blocks.addAll(media);
    }
    endTable();
    endCode();
    final kept = blocks.length > maxBlocks
        ? blocks.sublist(0, maxBlocks)
        : blocks;
    return NotePreviewContent._(
      title: note.name,
      blocks: List.unmodifiable(kept),
      more: more || blocks.length > maxBlocks,
      empty: note.isEmpty || kept.isEmpty,
    );
  }

  static PreviewBlock? _mediaBlock(NoteAttachmentRef? ref) => switch (ref) {
    final NoteImageRef image => PreviewImage(image),
    final NoteVoiceRef voice => PreviewVoice(_heard(voice)),
    NoteVideoRef() => PreviewMedia(NoteMedia.video.icon, NoteMedia.video.label),
    final NoteFileRef file => PreviewMedia(
      KapyIcons.attachFileRounded,
      file.name,
    ),
    _ => null,
  };

  /// The opening of what a recording was heard to say, or its summary's
  /// title while there is no transcript.
  static String? _heard(NoteVoiceRef voice) {
    final segments = voice.transcript?.segments;
    if (segments != null && segments.isNotEmpty) {
      final buffer = StringBuffer();
      for (final segment in segments) {
        if (buffer.length > 240) break;
        final text = segment.t.trim();
        if (text.isEmpty) continue;
        if (buffer.isNotEmpty) buffer.write(' ');
        buffer.write(text);
      }
      if (buffer.isNotEmpty) return buffer.toString();
    }
    return voice.summary?.title.trim();
  }

  static int _depth(String indent) => indent.replaceAll('\t', '  ').length ~/ 2;

  static PreviewBlock _lineBlock(String line, Note note, int at) {
    if (_rule.hasMatch(line)) return const PreviewRule();
    if (_heading.firstMatch(line) case final match?) {
      return PreviewText(
        _plain(match.group(2)!),
        heading: match.group(1)!.length,
      );
    }
    if (_task.firstMatch(line) case final match?) {
      final glyph = match.group(2);
      return PreviewText(
        _plain(match.group(4)!),
        depth: _depth(match.group(1)!),
        task: glyph != null ? glyph == '☑' : match.group(3) != ' ',
      );
    }
    if (_bullet.firstMatch(line) case final match?) {
      return PreviewText(
        _plain(match.group(2)!),
        depth: _depth(match.group(1)!),
        marker: '•',
      );
    }
    if (_number.firstMatch(line) case final match?) {
      return PreviewText(
        _plain(match.group(3)!),
        depth: _depth(match.group(1)!),
        marker: match.group(2),
      );
    }
    if (_quote.firstMatch(line) case final match?) {
      return PreviewText(_plain(match.group(1)!), quote: true);
    }
    final format = note.formats
        .where(
          (range) =>
              range.format.isParagraph && range.start <= at && range.end > at,
        )
        .firstOrNull
        ?.format;
    return PreviewText(
      _plain(line.trim()),
      heading: format == NoteFormat.heading ? 1 : null,
      quote: format == NoteFormat.subtitle,
    );
  }

  static final _inline = RegExp(
    r'(\*\*|__)(.+?)\1|~~(.+?)~~|`([^`]+)`|\[([^\]]+)\]\([^)]*\)|(?<![\w*])\*(?![\s*])(.+?)(?<![\s*])\*(?!\*)|(?<![\w_])_(?![\s_])(.+?)(?<![\s_])_(?![\w_])|</?(?:u|ins|sup|sub|mark)>',
  );

  /// [text] with its markdown read: the words, and the runs that are bold,
  /// slanted, struck, code or a link's.
  static List<PreviewRun> _plain(String text) {
    final runs = <PreviewRun>[];
    var at = 0;
    for (final match in _inline.allMatches(text)) {
      if (match.start > at) {
        runs.add(PreviewRun(text.substring(at, match.start)));
      }
      final run = switch (match) {
        _ when match.group(2) != null => PreviewRun(
          match.group(2)!,
          strong: true,
        ),
        _ when match.group(3) != null => PreviewRun(
          match.group(3)!,
          struck: true,
        ),
        _ when match.group(4) != null => PreviewRun(
          match.group(4)!,
          code: true,
        ),
        _ when match.group(5) != null => PreviewRun(
          match.group(5)!,
          link: true,
        ),
        _ when match.group(6) != null => PreviewRun(
          match.group(6)!,
          slanted: true,
        ),
        _ when match.group(7) != null => PreviewRun(
          match.group(7)!,
          slanted: true,
        ),
        _ => null,
      };
      if (run != null) runs.add(run);
      at = match.end;
    }
    if (at < text.length) runs.add(PreviewRun(text.substring(at)));
    return runs;
  }
}

/// A stretch of a line in one style.
@immutable
class PreviewRun {
  const PreviewRun(
    this.text, {
    this.strong = false,
    this.slanted = false,
    this.struck = false,
    this.code = false,
    this.link = false,
  });

  final String text;
  final bool strong;
  final bool slanted;
  final bool struck;
  final bool code;
  final bool link;
}

/// One block of a note as the card draws it.
sealed class PreviewBlock {
  const PreviewBlock();
}

/// A line of words: a paragraph, a heading, a list item, a task or a quote.
class PreviewText extends PreviewBlock {
  const PreviewText(
    this.runs, {
    this.heading,
    this.depth = 0,
    this.marker,
    this.task,
    this.quote = false,
    this.result,
    this.total = false,
  });

  final List<PreviewRun> runs;

  /// What the calculator shows beside the line in the note, and whether
  /// that is the note's total.
  final String? result;
  final bool total;

  PreviewText withResult(LineResult line) => PreviewText(
    runs,
    heading: heading,
    depth: depth,
    marker: marker,
    task: task,
    quote: quote,
    result: line.text,
    total: line.isTotal,
  );

  /// Its level, 1 to 6, when it is a heading.
  final int? heading;

  /// How far it is indented in a list.
  final int depth;

  /// A bullet or a number.
  final String? marker;

  /// Whether a task's box is ticked; null when it is not a task.
  final bool? task;
  final bool quote;

  String get text => runs.map((run) => run.text).join();
}

class PreviewTable extends PreviewBlock {
  const PreviewTable(this.rows);

  final List<List<List<PreviewRun>>> rows;
}

class PreviewCode extends PreviewBlock {
  const PreviewCode(this.text);

  final String text;
}

class PreviewRule extends PreviewBlock {
  const PreviewRule();
}

class PreviewImage extends PreviewBlock {
  const PreviewImage(this.ref);

  final NoteImageRef ref;
}

/// A recording, by what it was heard to say.
class PreviewVoice extends PreviewBlock {
  const PreviewVoice(this.heard);

  final String? heard;
}

/// A video or a file, by its kind or name.
class PreviewMedia extends PreviewBlock {
  const PreviewMedia(this.icon, this.label);

  final KapyIconData icon;
  final String label;
}

/// The card itself: the popover surface, a step lighter in the dark and
/// darker in the light so it stands off the page it floats over.
class NotePreviewCard extends StatelessWidget {
  const NotePreviewCard({
    super.key = NotePreview.cardKey,
    required this.content,
    required this.meta,
    this.private = false,
    this.images,
  });

  final NotePreviewContent content;
  final String meta;
  final bool private;
  final BlobStore? images;

  static const double _padding = 14;

  /// A thumbnail's corners, inside the card's.
  static double get _inner =>
      math.max(AppRadii.small, FloatingSurface.radius - _padding);

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final fill = palette.menuBackground;
    final drawing = content.drawing;
    final Widget? body = private
        ? null
        : drawing != null
        ? (content.empty ? null : _drawing(context, drawing))
        : content.empty
        ? Text(
            'Empty',
            style: uiStyle(
              AppTypeScale.body,
              18,
              FontWeight.w400,
              palette.textTertiary,
            ),
          )
        : _FadeOverflow(
            more: content.more,
            fade: fill,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 4,
              children: [
                for (final block in content.blocks) _block(context, block),
              ],
            ),
          );
    return SizedBox(
      width: NotePreview.width,
      child: FloatingSurface(
        padding: const EdgeInsets.fromLTRB(_padding, 12, _padding, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              content.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: uiStyle(
                AppTypeScale.row,
                18,
                FontWeight.w500,
                palette.textPrimary,
              ),
            ),
            const SizedBox(height: 2),
            Row(
              children: [
                if (private) ...[
                  KapyIcon(
                    KapyIcons.lockRounded,
                    size: 12,
                    color: palette.textTertiary,
                  ),
                  const SizedBox(width: 4),
                ],
                Expanded(
                  child: Text(
                    meta,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: metaStyle(
                      AppTypeScale.caption,
                      16,
                      palette.textTertiary,
                      tabular: true,
                    ),
                  ),
                ),
              ],
            ),
            if (body != null) ...[
              const SizedBox(height: 10),
              Flexible(child: body),
            ],
          ],
        ),
      ),
    );
  }

  /// A line's result as the note shows it beside the line: in a pill, the
  /// note's total in its own.
  Widget _result(BuildContext context, String text, {required bool total}) {
    final palette = context.palette;
    return Container(
      key: const ValueKey('note-preview-result'),
      padding: const EdgeInsets.symmetric(horizontal: 7),
      decoration: BoxDecoration(
        color: total
            ? palette.totalPillBackground
            : palette.resultPillBackground,
        borderRadius: BorderRadius.circular(AppRadii.pill),
      ),
      child: Text(
        text,
        maxLines: 1,
        style: uiStyle(
          AppTypeScale.caption,
          18,
          total ? FontWeight.w500 : FontWeight.w400,
          total ? palette.totalPillText : palette.resultPillText,
          tabular: true,
        ),
      ),
    );
  }

  Widget _drawing(BuildContext context, Note note) => ClipRRect(
    borderRadius: BorderRadius.circular(_inner),
    child: DecoratedBox(
      decoration: BoxDecoration(color: context.palette.paperColor),
      child: SizedBox(
        height: 140,
        child: DrawingThumbnail(drawing: note.drawing),
      ),
    ),
  );

  Widget _block(BuildContext context, PreviewBlock block) {
    final palette = context.palette;
    final body = uiStyle(
      AppTypeScale.body,
      18,
      FontWeight.w400,
      palette.textSecondary,
    );
    final quiet = uiStyle(
      AppTypeScale.body,
      18,
      FontWeight.w400,
      palette.textTertiary,
    );
    switch (block) {
      case PreviewText():
        final heading = block.heading;
        final done = block.task == true;
        var style = heading != null
            ? uiStyle(
                heading <= 2 ? AppTypeScale.row : AppTypeScale.body,
                heading <= 2 ? 20 : 18,
                FontWeight.w500,
                heading >= 5 ? palette.textSecondary : palette.textPrimary,
              )
            : body;
        if (block.quote) style = style.copyWith(color: palette.textTertiary);
        if (done) {
          style = style.copyWith(
            color: palette.comment,
            decoration: TextDecoration.lineThrough,
            decorationColor: palette.comment,
          );
        }
        Widget line = Text.rich(
          TextSpan(
            children: [
              for (final run in block.runs) _span(context, run, style),
            ],
          ),
          style: style,
          maxLines: heading != null ? 1 : 2,
          overflow: TextOverflow.ellipsis,
        );
        if (heading != null && heading <= 2) {
          line = Padding(padding: const EdgeInsets.only(top: 2), child: line);
        }
        final lead = switch (block) {
          PreviewText(task: final ticked?) => _TaskBox(ticked: ticked),
          PreviewText(marker: final marker?) => Text(
            marker,
            style: quiet.copyWith(
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          _ => null,
        };
        if (block.quote && heading == null) {
          line = Container(
            padding: const EdgeInsets.only(left: 9),
            decoration: BoxDecoration(
              border: Border(
                left: BorderSide(color: palette.separator, width: 2),
              ),
            ),
            child: line,
          );
        }
        if (block.result case final result?) {
          line = Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 8,
            children: [
              Expanded(child: line),
              _result(context, result, total: block.total),
            ],
          );
        }
        if (lead == null) return line;
        return Padding(
          padding: EdgeInsets.only(left: 14.0 * math.min(block.depth, 4)),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 18,
                height: 18,
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: lead,
                ),
              ),
              Expanded(child: line),
            ],
          ),
        );
      case PreviewTable(:final rows):
        final columns = rows.map((row) => row.length).fold(0, math.max);
        if (columns == 0) return const SizedBox.shrink();
        final edge = BorderSide(
          color: palette.separator,
          width: AppHairline.of(context),
        );
        return Table(
          border: TableBorder.symmetric(
            inside: edge,
            outside: edge,
            borderRadius: BorderRadius.circular(_inner),
          ),
          defaultColumnWidth: const FlexColumnWidth(),
          children: [
            for (final (index, row) in rows.take(3).indexed)
              TableRow(
                children: [
                  for (var column = 0; column < math.min(columns, 4); column++)
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 3,
                      ),
                      child: Text.rich(
                        TextSpan(
                          children: [
                            if (column < row.length)
                              for (final run in row[column])
                                _span(context, run, body),
                          ],
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: index == 0
                            ? uiStyle(
                                AppTypeScale.caption,
                                16,
                                FontWeight.w500,
                                palette.textPrimary,
                              )
                            : uiStyle(
                                AppTypeScale.caption,
                                16,
                                FontWeight.w400,
                                palette.textSecondary,
                              ),
                      ),
                    ),
                ],
              ),
          ],
        );
      case PreviewCode(:final text):
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
          decoration: BoxDecoration(
            color: palette.fillRest,
            borderRadius: BorderRadius.circular(_inner),
          ),
          child: Text(
            text,
            maxLines: 4,
            overflow: TextOverflow.ellipsis,
            style: body.copyWith(
              fontFamily: AppFonts.mono,
              fontSize: AppTypeScale.caption,
              fontVariations: const [],
            ),
          ),
        );
      case PreviewRule():
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Divider(
            height: AppHairline.of(context),
            thickness: AppHairline.of(context),
            color: palette.separator,
          ),
        );
      case PreviewImage(:final ref):
        return Align(
          alignment: AlignmentDirectional.centerStart,
          child: _Thumbnail(ref: ref, images: images, radius: _inner),
        );
      case PreviewVoice(:final heard):
        return _withIcon(
          context,
          NoteMedia.voice.icon,
          Text(
            heard ?? NoteMedia.voice.label,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: heard == null ? quiet : body,
          ),
        );
      case PreviewMedia(:final icon, :final label):
        return _withIcon(
          context,
          icon,
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: quiet,
          ),
        );
    }
  }

  Widget _withIcon(BuildContext context, KapyIconData icon, Widget text) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      SizedBox(
        width: 18,
        height: 18,
        child: Align(
          alignment: AlignmentDirectional.centerStart,
          child: KapyIcon(icon, size: 13, color: context.palette.textTertiary),
        ),
      ),
      Expanded(child: text),
    ],
  );

  InlineSpan _span(BuildContext context, PreviewRun run, TextStyle base) {
    final palette = context.palette;
    var style = base;
    if (run.strong) {
      style = style.copyWith(
        fontWeight: AppWeight.font(AppWeight.semibold),
        fontVariations: AppWeight.wght(AppWeight.semibold, size: base.fontSize),
      );
    }
    if (run.slanted) style = style.copyWith(fontStyle: FontStyle.italic);
    if (run.struck) {
      style = style.copyWith(decoration: TextDecoration.lineThrough);
    }
    if (run.code) {
      style = style.copyWith(
        fontFamily: AppFonts.mono,
        fontVariations: const [],
        fontSize: (base.fontSize ?? 13) - 1,
        color: palette.textSubheading,
      );
    }
    if (run.link) style = style.copyWith(color: palette.accentText);
    return TextSpan(text: run.text, style: style);
  }
}

/// A task's box as a note draws it: a ring, or a filled disc with a tick.
class _TaskBox extends StatelessWidget {
  const _TaskBox({required this.ticked});

  final bool ticked;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return CustomPaint(
      size: const Size.square(12),
      painter: _TaskBoxPainter(
        ticked: ticked,
        ring: palette.textTertiary,
        fill: palette.accent,
        tick: palette.onAccent,
      ),
    );
  }
}

class _TaskBoxPainter extends CustomPainter {
  const _TaskBoxPainter({
    required this.ticked,
    required this.ring,
    required this.fill,
    required this.tick,
  });

  final bool ticked;
  final Color ring;
  final Color fill;
  final Color tick;

  @override
  void paint(Canvas canvas, Size size) {
    final side = size.shortestSide;
    final square = Offset.zero & Size.square(side);
    if (!ticked) {
      canvas.drawCircle(
        square.center,
        side / 2 - 0.6,
        Paint()
          ..color = ring
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2,
      );
      return;
    }
    canvas.drawCircle(square.center, side / 2, Paint()..color = fill);
    canvas.drawPath(
      Path()
        ..moveTo(side * 0.26, side * 0.52)
        ..lineTo(side * 0.44, side * 0.69)
        ..lineTo(side * 0.75, side * 0.33),
      Paint()
        ..color = tick
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(_TaskBoxPainter old) =>
      old.ticked != ticked ||
      old.ring != ring ||
      old.fill != fill ||
      old.tick != tick;
}

/// A picture, small, from the copy kept on this device. Nothing is fetched:
/// a picture not here yet stays a quiet frame.
class _Thumbnail extends StatelessWidget {
  const _Thumbnail({
    required this.ref,
    required this.images,
    required this.radius,
  });

  final NoteImageRef ref;
  final BlobStore? images;
  final double radius;

  static const double _height = 96;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final width = math.min(NotePreview.width - 28, _height * ref.aspectRatio);
    final height = width / ref.aspectRatio;
    final images = this.images;
    final preview = ref.previewBytes;
    final frame = Container(
      color: palette.fillRest,
      alignment: Alignment.center,
      child: KapyIcon(
        NoteMedia.image.icon,
        size: 16,
        color: palette.textTertiary,
      ),
    );
    final ImageProvider? provider = preview != null
        ? MemoryImage(preview)
        : images == null
        ? null
        : NoteImageProvider(
            hash: ref.thumbHash ?? ref.hash,
            fallbackHash: ref.thumbHash == null ? null : ref.hash,
            store: images,
            cover: true,
          );
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: SizedBox(
        width: width,
        height: math.min(height, _height),
        child: provider == null
            ? frame
            : Image(
                image: provider,
                fit: BoxFit.cover,
                gaplessPlayback: true,
                excludeFromSemantics: true,
                filterQuality: FilterQuality.medium,
                errorBuilder: (_, _, _) => frame,
              ),
      ),
    );
  }
}

/// Its child, cut at the room it is given, fading out at the foot when there
/// is more of it than shows or [more] says the note goes on.
class _FadeOverflow extends SingleChildRenderObjectWidget {
  const _FadeOverflow({required this.more, required this.fade, super.child});

  final bool more;
  final Color fade;

  @override
  _RenderFadeOverflow createRenderObject(BuildContext context) =>
      _RenderFadeOverflow(more: more, fade: fade);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderFadeOverflow renderObject,
  ) {
    renderObject
      ..more = more
      ..fade = fade;
  }
}

class _RenderFadeOverflow extends RenderProxyBox {
  _RenderFadeOverflow({required bool more, required Color fade})
    : _more = more,
      _fade = fade;

  static const double _band = 36;

  bool _more;
  set more(bool value) {
    if (value == _more) return;
    _more = value;
    markNeedsPaint();
  }

  Color _fade;
  set fade(Color value) {
    if (value == _fade) return;
    _fade = value;
    markNeedsPaint();
  }

  /// Whether the child was cut short.
  bool get cut => (child?.size.height ?? 0) > size.height + 0.5;

  @override
  void performLayout() {
    final child = this.child;
    if (child == null) {
      size = constraints.smallest;
      return;
    }
    child.layout(
      constraints.copyWith(maxHeight: double.infinity),
      parentUsesSize: true,
    );
    size = constraints.constrain(child.size);
  }

  @override
  double computeMinIntrinsicHeight(double width) => 0;

  @override
  void paint(PaintingContext context, Offset offset) {
    final child = this.child;
    if (child == null) return;
    if (!cut && !_more) return context.paintChild(child, offset);
    layer = context.pushClipRect(needsCompositing, offset, Offset.zero & size, (
      context,
      offset,
    ) {
      context.paintChild(child, offset);
      final band = Rect.fromLTWH(
        offset.dx,
        offset.dy + size.height - math.min(_band, size.height),
        size.width,
        math.min(_band, size.height),
      );
      context.canvas.drawRect(
        band,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [_fade.withValues(alpha: 0), _fade],
          ).createShader(band),
      );
    }, oldLayer: layer as ClipRectLayer?);
  }
}
