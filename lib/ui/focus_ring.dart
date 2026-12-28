import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/platform.dart';
import '../core/theme.dart';

/// The one mark of keyboard focus: a ring in the theme's focus colour around
/// whatever a key last moved focus to, drawn over the whole window. On a
/// phone or tablet only Tab and Shift+Tab bring it, never a touch or the
/// on-screen keyboard. A press anywhere puts it away until a key moves focus
/// again, so a click never leaves one behind. A text field has none: its caret
/// and its own neutral edge already say where typing goes.
///
/// Only a control is ringed, as Apple has it: a ring for fields and buttons,
/// a highlight for lists. A list or a page that holds the keys for what is in
/// it takes them with a [NoRingFocusNode] and has none: the row its arrow
/// keys choose shows where they are. Nor is a control ringed while something
/// lies over it, which the ring would cross.
class FocusRing extends StatefulWidget {
  const FocusRing({super.key, required this.child});

  final Widget child;

  /// How far the ring stands off the edge of what it marks.
  static const double gap = 2;

  /// Whether a key, rather than a press, moved the keyboard last: for a list
  /// that shows its chosen row only to somebody using the keys.
  static bool get byKey => _FocusRingState._shown?._keyed ?? false;

  @override
  State<FocusRing> createState() => _FocusRingState();
}

/// Where the ring goes when the control around this has keyboard focus, for
/// a control whose focus belongs on one part of it: a space on the rail rings
/// its tile, not the tile and the name under it.
class FocusRingTarget extends StatelessWidget {
  const FocusRingTarget({super.key, required this.radius, required this.child});

  /// The corner radius of [child], which the ring's corners follow
  /// [FocusRing.gap] further out.
  final double radius;

  final Widget child;

  @override
  Widget build(BuildContext context) => child;
}

/// A focus node the ring leaves alone: a surface for writing or drawing,
/// where the caret or the pen shows focus, or a list or page that takes the
/// keys for what it holds, where the row they choose does, and a ring would
/// only frame the page. The note and its table cells use one, as do a
/// drawing's canvas and the text being written on it, Tasks' list and the
/// Notebooks tree.
class NoRingFocusNode extends FocusNode {
  NoRingFocusNode({super.debugLabel, super.onKeyEvent});
}

class _FocusRingState extends State<FocusRing> {
  static _FocusRingState? _shown;

  final ValueNotifier<FocusNode?> _target = ValueNotifier(null);
  bool _keyed = false;

  @override
  void initState() {
    super.initState();
    _shown = this;
    HardwareKeyboard.instance.addHandler(_onKey);
    GestureBinding.instance.pointerRouter.addGlobalRoute(_onPointer);
    FocusManager.instance.addListener(_onFocus);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_onPointer);
    FocusManager.instance.removeListener(_onFocus);
    if (_shown == this) _shown = null;
    _target.dispose();
    super.dispose();
  }

  bool _onKey(KeyEvent event) {
    if (event is KeyDownEvent) {
      _keyed =
          AppPlatform.isDesktop || event.logicalKey == LogicalKeyboardKey.tab;
    }
    return false;
  }

  void _onPointer(PointerEvent event) {
    if (event is! PointerDownEvent) return;
    _keyed = false;
    _target.value = null;
  }

  void _onFocus() {
    final node = FocusManager.instance.primaryFocus;
    final state = WidgetsBinding.instance.lifecycleState;
    if (state != null && state != AppLifecycleState.resumed) {
      _keyed = _target.value != null;
    }
    _target.value =
        _keyed &&
            node != null &&
            node is! FocusScopeNode &&
            node is! NoRingFocusNode &&
            !node.skipTraversal &&
            node.context?.findAncestorStateOfType<EditableTextState>() == null
        ? node
        : null;
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Stack(
      fit: StackFit.expand,
      alignment: Alignment.topLeft,
      children: [
        widget.child,
        _Ring(
          key: const ValueKey('focus-ring'),
          target: _target,
          color: palette.focusRing,
          width: palette.increasedContrast ? 3 : 2,
        ),
      ],
    );
  }
}

class _Ring extends LeafRenderObjectWidget {
  const _Ring({
    super.key,
    required this.target,
    required this.color,
    required this.width,
  });

  final ValueListenable<FocusNode?> target;
  final Color color;
  final double width;

  @override
  _RenderRing createRenderObject(BuildContext context) =>
      _RenderRing(target: target, color: color, width: width);

  @override
  void updateRenderObject(BuildContext context, _RenderRing ring) {
    ring
      ..target = target
      ..color = color
      ..width = width;
  }
}

class _RenderRing extends RenderBox {
  _RenderRing({
    required ValueListenable<FocusNode?> target,
    required Color color,
    required double width,
  }) : _target = target,
       _color = color,
       _width = width;

  ValueListenable<FocusNode?> _target;
  set target(ValueListenable<FocusNode?> value) {
    if (value == _target) return;
    if (attached) {
      _target.removeListener(markNeedsPaint);
      value.addListener(markNeedsPaint);
    }
    _target = value;
    markNeedsPaint();
  }

  Color _color;
  set color(Color value) {
    if (value == _color) return;
    _color = value;
    markNeedsPaint();
  }

  double _width;
  set width(double value) {
    if (value == _width) return;
    _width = value;
    markNeedsPaint();
  }

  /// The ring as last painted. A frame can move what it marks, a scroll or a
  /// panel sliding, or take away what lay over it, without repainting the
  /// ring, so each frame while something has the keyboard checks whether the
  /// ring still fits and paints it again if not.
  (RRect, Rect)? _painted;
  bool _watching = false;

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _target.addListener(markNeedsPaint);
  }

  @override
  void detach() {
    _target.removeListener(markNeedsPaint);
    super.detach();
  }

  @override
  bool get isRepaintBoundary => true;

  @override
  bool get sizedByParent => true;

  @override
  Size computeDryLayout(BoxConstraints constraints) => constraints.biggest;

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) => false;

  (RRect, Rect)? _ring() {
    final context = _target.value?.context;
    if (context == null || !context.mounted) return null;
    // mounted stays true while an element is deactivated, and looking up an
    // ancestor of one throws. A control that rebuilds as it is activated,
    // such as a tab, is gone for this frame: paint nothing.
    var deactivated = false;
    assert(() {
      deactivated = context is Element && !context.debugIsActive;
      return true;
    }());
    if (deactivated) return null;
    // A control with a [FocusRingTarget] in it is marked there, and a text
    // field whole, its box and border, not just the line of text that holds
    // the focus.
    final target = _targetIn(context);
    final field = context.findAncestorStateOfType<State<TextField>>();
    final box = (target ?? field?.context ?? context).findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return null;
    if (_root(box) != _root(this)) return null;
    final toRing = getTransformTo(null);
    if (toRing.invert() == 0) return null;
    Rect inRing(RenderObject from, Rect rect) => MatrixUtils.transformRect(
      toRing.clone()..multiply(from.getTransformTo(null)),
      rect,
    );
    final bounds = inRing(box, Offset.zero & box.size);
    var shown = Offset.zero & size;
    RenderObject child = box;
    for (var parent = box.parent; parent != null; parent = parent.parent) {
      final clip = parent.describeApproximatePaintClip(child);
      if (clip != null) shown = shown.intersect(inRing(parent, clip));
      child = parent;
    }
    if (!bounds.overlaps(shown)) return null;
    if (_covered(box, bounds.intersect(shown))) return null;
    final rect = bounds
        .inflate(FocusRing.gap + _width / 2)
        .intersect((Offset.zero & size).deflate(_width / 2));
    if (rect.width <= 0 || rect.height <= 0) return null;
    final radius = (target?.widget as FocusRingTarget?)?.radius;
    return (
      RRect.fromRectAndRadius(
        rect,
        Radius.circular((radius ?? AppRadii.control) + FocusRing.gap),
      ),
      shown.inflate(FocusRing.gap + _width),
    );
  }

  /// The [FocusRingTarget] in the control at [context], short of any control
  /// inside it, which is marked on its own.
  static Element? _targetIn(BuildContext context) {
    Element? found;
    void look(Element element) {
      if (found != null || element.widget is Focus) return;
      if (element.widget is FocusRingTarget) {
        found = element;
      } else {
        element.visitChildren(look);
      }
    }

    (context as Element).visitChildren(look);
    return found;
  }

  /// Whether something lies over part of [box] where it shows, at [seen] in
  /// the ring's space: a pane or a sheet that has come over it. Where a press
  /// would reach neither [box] nor anything inside it, but something around
  /// it, that is only a gap in it.
  bool _covered(RenderBox box, Rect seen) {
    final view = _root(this);
    if (view is! RenderView) return false;
    final fromRing = getTransformTo(null);
    for (final (x, y) in const [
      (.5, .5),
      (.2, .2),
      (.8, .2),
      (.2, .8),
      (.8, .8),
    ]) {
      final at = MatrixUtils.transformPoint(
        fromRing,
        Offset(seen.left + seen.width * x, seen.top + seen.height * y),
      );
      final hit = HitTestResult();
      view.hitTest(hit, position: at);
      final top = hit.path.firstOrNull?.target;
      if (top is! RenderObject) continue;
      if (hit.path.any((entry) => entry.target == box)) continue;
      if (!_holds(top, box)) return true;
    }
    return false;
  }

  /// Whether [outer] is [inner] or lies around it.
  static bool _holds(RenderObject outer, RenderObject inner) {
    for (RenderObject? up = inner; up != null; up = up.parent) {
      if (up == outer) return true;
    }
    return false;
  }

  static RenderObject _root(RenderObject node) {
    var root = node;
    for (var up = node.parent; up != null; up = up.parent) {
      root = up;
    }
    return root;
  }

  void _watch() {
    if (_watching) return;
    _watching = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _watching = false;
      if (!attached || _target.value == null) return;
      if (_ring() != _painted) {
        markNeedsPaint();
      } else {
        _watch();
      }
    }, debugLabel: 'FocusRing.watch');
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final ring = _painted = _ring();
    if (_target.value != null) _watch();
    if (ring == null) return;
    final (rrect, shown) = ring;
    context.canvas
      ..save()
      ..clipRect(shown.shift(offset))
      ..drawRRect(
        rrect.shift(offset),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = _width
          ..color = _color,
      )
      ..restore();
  }
}
