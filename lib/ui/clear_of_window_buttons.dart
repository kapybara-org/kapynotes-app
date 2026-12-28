import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

import '../core/window_chrome.dart';

/// Keeps the card a sheet, dialog or popover floats on out of the room a
/// Mac's close, minimise and zoom buttons keep at the window's top left
/// ([WindowChrome.buttonsRoom]). It wraps the page of the route that opens
/// the card, which fills the window, and [WindowButtonsCard] marks the card.
///
/// A card that stays out of the room lies exactly where its page puts it.
/// One that would come into it starts under the window's row instead
/// ([WindowChrome.rowBottom]), so the row stays whole above it, as it does
/// above a pane over the page: it moves down as far as it keeps as much
/// room below it as it had above it, and gives up its top beyond that, so
/// it scrolls a little more. In full screen, where the buttons are gone,
/// and off a Mac, nothing moves.
class ClearOfWindowButtons extends StatelessWidget {
  const ClearOfWindowButtons({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: WindowChrome.buttonsRoomChanges,
    builder: (context, child) => _ClearOfButtons(
      room: WindowChrome.buttonsRoom,
      under: WindowChrome.rowBottom,
      child: child,
    ),
    child: child,
  );
}

/// The card in a [ClearOfWindowButtons] page: what floats over the window,
/// with its edge, and everything in it to press or read.
class WindowButtonsCard extends SingleChildRenderObjectWidget {
  const WindowButtonsCard({super.key, super.child});

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderCard();
}

class _ClearOfButtons extends SingleChildRenderObjectWidget {
  const _ClearOfButtons({required this.room, required this.under, super.child});

  final Rect? room;
  final double under;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderClearOfButtons(room, under);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderClearOfButtons renderObject,
  ) => renderObject
    ..room = room
    ..under = under;
}

class _RenderClearOfButtons extends RenderShiftedBox {
  _RenderClearOfButtons(this._room, this._under) : super(null);

  /// The room the window's buttons keep, where there is any.
  Rect? get room => _room;
  Rect? _room;
  set room(Rect? value) {
    if (value == _room) return;
    _room = value;
    markNeedsLayout();
  }

  /// Where a card that would come into [room] starts.
  double get under => _under;
  double _under;
  set under(double value) {
    if (value == _under) return;
    _under = value;
    markNeedsLayout();
  }

  _RenderCard? _card;

  /// Whether this is laying the card out, rather than the card itself.
  bool _layingOut = false;

  @override
  Size computeDryLayout(BoxConstraints constraints) => constraints.biggest;

  @override
  void performLayout() {
    _layingOut = true;
    try {
      _layOut();
    } finally {
      _layingOut = false;
    }
  }

  void _layOut() {
    size = constraints.biggest;
    final child = this.child;
    if (child == null) return;
    // Loose, so a card that changes its size lays this out again, through
    // a page that fills the window all the same.
    final page = BoxConstraints.loose(size);
    final card = _card;
    _limit(card, double.infinity);
    child.layout(page, parentUsesSize: true);
    var shift = Offset.zero;
    final room = _room;
    final at = card == null ? null : _rectOf(card, child);
    if (room != null && at != null && at.overlaps(room)) {
      // On a whole point, so its edge stays sharp.
      final top = _under.ceilToDouble();
      // As much room under the card as it had over it, or what it has.
      final floor = math.max(at.bottom, size.height - at.top);
      _limit(card!, math.max(0.0, math.min(at.height, floor - top)));
      child.layout(page, parentUsesSize: true);
      shift = Offset(0, top - _rectOf(card, child)!.top);
    }
    (child.parentData! as BoxParentData).offset = shift;
  }

  /// Lets [card] be no taller than [height]. Everything between here and
  /// the card is laid out again, even what its own layout keeps to itself,
  /// such as a [Positioned] in a [Stack].
  void _limit(_RenderCard? card, double height) {
    if (card == null || card.maxHeight == height) return;
    invokeLayoutCallback<BoxConstraints>((_) {
      card.maxHeight = height;
      for (var node = card.parent; node != null && node != this;) {
        node.markNeedsLayout();
        node = node.parent;
      }
    });
  }

  /// Where [card] is laid out on [page]: by the offsets its parents gave
  /// it, before anything painted over them, such as a card's opening, moves
  /// it. Null while it isn't laid out there.
  Rect? _rectOf(_RenderCard card, RenderBox page) {
    final size = card.laidOut;
    if (size == null || size.isEmpty) return null;
    var at = Offset.zero;
    RenderObject node = card;
    while (node != page) {
      final parent = node.parent;
      if (parent is! RenderBox) return null;
      if (node.parentData case final BoxParentData data) at += data.offset;
      node = parent;
    }
    return at & size;
  }
}

class _RenderCard extends RenderProxyBox {
  _RenderClearOfButtons? _page;

  /// The size it was laid out at, which its page reads.
  Size? laidOut;

  /// The tallest the card may be, which its page sets.
  double get maxHeight => _maxHeight;
  double _maxHeight = double.infinity;
  set maxHeight(double value) {
    if (value == _maxHeight) return;
    _maxHeight = value;
    markNeedsLayout();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    for (var node = parent; node != null; node = node.parent) {
      if (node is _RenderClearOfButtons) {
        _page = node.._card = this;
        break;
      }
    }
  }

  @override
  void detach() {
    if (_page?._card == this) _page!._card = null;
    _page = null;
    laidOut = null;
    super.detach();
  }

  BoxConstraints _limited(BoxConstraints constraints) => constraints.copyWith(
    maxHeight: math.max(
      constraints.minHeight,
      math.min(constraints.maxHeight, _maxHeight),
    ),
  );

  @override
  Size computeDryLayout(BoxConstraints constraints) =>
      super.computeDryLayout(_limited(constraints));

  @override
  void performLayout() {
    final child = this.child;
    if (child == null) {
      laidOut = size = _limited(constraints).smallest;
      return;
    }
    final before = laidOut;
    child.layout(_limited(constraints), parentUsesSize: true);
    laidOut = size = child.size;
    // Laid out on its own, inside something that keeps its layout to
    // itself: its page looks again where it now is, from the next frame.
    final page = _page;
    if (page != null && !page._layingOut && before != size) {
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (page.attached) page.markNeedsLayout();
      });
    }
  }
}
