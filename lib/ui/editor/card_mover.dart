import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/note_attachment.dart';

/// A card picked up to be moved: the pointer holding it, where it was
/// picked up, and the card as it looked there.
typedef CardLift = ({
  int pointer,
  Offset position,
  Rect rect,
  ui.Image picture,
  bool dragging,
  ValueChanged<Offset>? menu,
  VoidCallback settled,
});

/// How a card that has a line of its own moves to another line: held and
/// dragged, or a line at a time from its menu, which is also how a screen
/// reader moves it.
class CardMoves {
  const CardMoves({required this.lift, this.up, this.down});

  /// Picks the card up. The editor follows the pointer from there until it
  /// lets go, then calls [CardLift.settled].
  final ValueChanged<CardLift> lift;
  final VoidCallback? up;
  final VoidCallback? down;

  Map<CustomSemanticsAction, VoidCallback> get semanticsActions => {
    const CustomSemanticsAction(label: 'Move up'): ?up,
    const CustomSemanticsAction(label: 'Move down'): ?down,
  };
}

/// A card that a long press lifts and the mouse drags.
///
/// The press lifts the card where it is, so it can be dragged at once.
/// Letting go without moving opens [onMenu] instead, as a long press always
/// did. A scroll that starts on the card is the scroll's before the press is
/// long, so the note still scrolls under a finger that only passes over it.
class CardMover extends StatefulWidget {
  const CardMover({
    super.key,
    required this.moves,
    this.onMenu,
    required this.child,
  });

  final CardMoves? moves;
  final ValueChanged<Offset>? onMenu;
  final Widget child;

  @override
  State<CardMover> createState() => _CardMoverState();
}

class _CardMoverState extends State<CardMover> {
  final _picture = GlobalKey();
  int? _pointer;
  bool _lifted = false;

  void _lift(Offset position, {required bool dragging}) {
    final moves = widget.moves;
    final pointer = _pointer;
    final box = _picture.currentContext?.findRenderObject();
    if (moves == null ||
        pointer == null ||
        box is! RenderRepaintBoundary ||
        !box.hasSize) {
      if (!dragging) widget.onMenu?.call(position);
      return;
    }
    final picture = box.toImageSync(
      pixelRatio: MediaQuery.devicePixelRatioOf(context),
    );
    setState(() => _lifted = true);
    moves.lift((
      pointer: pointer,
      position: position,
      rect: box.localToGlobal(Offset.zero) & box.size,
      picture: picture,
      dragging: dragging,
      menu: widget.onMenu,
      settled: () {
        if (mounted) setState(() => _lifted = false);
      },
    ));
  }

  @override
  Widget build(BuildContext context) {
    final moves = widget.moves;
    return Listener(
      onPointerDown: (event) => _pointer = event.pointer,
      child: RawGestureDetector(
        gestures: {
          if (moves != null || widget.onMenu != null)
            LongPressGestureRecognizer:
                GestureRecognizerFactoryWithHandlers<
                  LongPressGestureRecognizer
                >(
                  () => LongPressGestureRecognizer(debugOwner: this),
                  (recognizer) =>
                      recognizer.onLongPressStart = (details) =>
                          _lift(details.globalPosition, dragging: false),
                ),
          if (moves != null)
            PanGestureRecognizer:
                GestureRecognizerFactoryWithHandlers<PanGestureRecognizer>(
                  () => PanGestureRecognizer(
                    debugOwner: this,
                    supportedDevices: const {PointerDeviceKind.mouse},
                  ),
                  (recognizer) =>
                      recognizer.onStart = (details) =>
                          _lift(details.globalPosition, dragging: true),
                ),
        },
        child: RepaintBoundary(
          key: _picture,
          child: Opacity(opacity: _lifted ? 0.3 : 1, child: widget.child),
        ),
      ),
    );
  }
}

/// A note after a card moved from one line to another.
typedef CardLineMove = ({
  String body,
  List<NoteAttachmentRef> attachments,

  /// Where an offset in the note before the move is after it.
  int Function(int offset) map,
});

/// The line a card has to itself in [body] at [anchor], or null when the
/// anchor shares its line.
int? cardLineOf(String body, int anchor) {
  if (anchor < 0 ||
      anchor >= body.length ||
      body[anchor] != NoteAttachmentRef.placeholder ||
      (anchor > 0 && body.codeUnitAt(anchor - 1) != 0x0A) ||
      (anchor + 1 < body.length && body.codeUnitAt(anchor + 1) != 0x0A)) {
    return null;
  }
  return '\n'.allMatches(body.substring(0, anchor)).length;
}

/// The last place a card can be put in [body]: under the last line, or over
/// the empty line a note ends with.
int lastCardGap(String body) {
  final lines = '\n'.allMatches(body).length + 1;
  return body.isEmpty || body.endsWith('\n') ? lines - 1 : lines;
}

/// Moves the card alone on [line] of [body] to [gap], the gap above that
/// line, so that it ends up between lines [gap] - 1 and [gap] as they are
/// now. Every other line keeps its words, in order; only the card's line
/// moves. Null when [gap] is where the card already is.
CardLineMove? moveCardLine(
  String body,
  List<NoteAttachmentRef> attachments, {
  required int line,
  required int gap,
}) {
  final lines = body.split('\n');
  if (line < 0 ||
      line >= lines.length ||
      lines[line] != NoteAttachmentRef.placeholder ||
      gap < 0 ||
      gap > lastCardGap(body) ||
      gap == line ||
      gap == line + 1) {
    return null;
  }
  final order = [for (var i = 0; i < lines.length; i++) i]
    ..removeAt(line)
    ..insert(gap > line ? gap - 1 : gap, line);
  final oldStarts = List<int>.filled(lines.length, 0);
  for (var i = 1; i < lines.length; i++) {
    oldStarts[i] = oldStarts[i - 1] + lines[i - 1].length + 1;
  }
  final newStarts = List<int>.filled(lines.length, 0);
  var at = 0;
  for (final old in order) {
    newStarts[old] = at;
    at += lines[old].length + 1;
  }
  int map(int offset) {
    var low = 0;
    var high = lines.length - 1;
    while (low < high) {
      final middle = (low + high + 1) >> 1;
      if (oldStarts[middle] <= offset) {
        low = middle;
      } else {
        high = middle - 1;
      }
    }
    return newStarts[low] + offset - oldStarts[low];
  }

  final moved = [for (final old in order) lines[old]].join('\n');
  return (
    body: moved,
    attachments: normalizeNoteAttachments([
      for (final ref in attachments) ref.copyWith(offset: map(ref.offset)),
    ], moved),
    map: map,
  );
}
