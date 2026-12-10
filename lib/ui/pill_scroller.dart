import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../core/platform.dart';

/// A row of pills or chips that scrolls sideways under a mouse or a trackpad
/// as well as a finger.
///
/// Flutter leaves a mouse out of what drags a scroll view, and sends a plain
/// wheel to the vertical list behind a sideways one. Here a mouse drags the
/// row, the wheel and a trackpad's swipe scroll it whichever way they go, and
/// a pill's click still lands. A fade shows on each side that has more
/// pills, and none at an end with nothing beyond it.
///
/// This widget alone changes how these devices scroll the row, never the
/// app's [ScrollBehavior], so a mouse keeps its meaning everywhere else.
class PillScroller extends StatefulWidget {
  const PillScroller({
    super.key,
    required this.children,
    this.scrollKey,
    this.fade = 44,
    this.spacing = 0,
    this.mouseDrag = true,
  });

  final List<Widget> children;

  /// Keys the scroll view inside the fade.
  final Key? scrollKey;

  /// How wide the fade is where pills run past an edge; 0 for none.
  final double fade;

  /// The gap between [children].
  final double spacing;

  /// Whether a mouse drag scrolls the row. A row whose pills drag to somewhere
  /// else leaves it off: its wheel and trackpad still scroll.
  final bool mouseDrag;

  /// How far a mouse moves before a press is a drag and not a click. Flutter's
  /// own is 1 px, which turns a click with a shaky hand into a drag.
  static const double dragSlop = 6;

  @override
  State<PillScroller> createState() => _PillScrollerState();
}

class _PillScrollerState extends State<PillScroller> {
  final _controller = ScrollController();

  /// How far the row is scrolled from its start and from its end.
  double _before = 0;
  double _after = 0;

  Drag? _drag;
  PointerDeviceKind _dragKind = PointerDeviceKind.mouse;

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addListener(_focusChanged);
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_focusChanged);
    _drag?.cancel();
    _controller.dispose();
    super.dispose();
  }

  ScrollPosition? get _position {
    if (!_controller.hasClients) return null;
    final position = _controller.position;
    return position.hasContentDimensions ? position : null;
  }

  /// Whether the row has anything to scroll to in the direction a drag of
  /// [delta] takes it: dragging right shows what's before, so [delta] > 0
  /// needs room before. A [delta] of 0 asks whether it scrolls at all.
  bool _canScroll(double delta) {
    final position = _position;
    if (position == null) return false;
    if (delta == 0) return position.maxScrollExtent > position.minScrollExtent;
    return delta > 0
        ? position.pixels > position.minScrollExtent
        : position.pixels < position.maxScrollExtent;
  }

  void _measure() {
    final position = _position;
    if (position == null) return;
    final before = position.pixels - position.minScrollExtent;
    final after = position.maxScrollExtent - position.pixels;
    if (before == _before && after == _after) return;
    setState(() {
      _before = before;
      _after = after;
    });
  }

  bool _onMetrics(ScrollMetricsNotification _) {
    _measure();
    return false;
  }

  bool _onScroll(ScrollNotification _) {
    _measure();
    return false;
  }

  void _dragStart(DragStartDetails details) {
    _dragKind = details.kind ?? PointerDeviceKind.mouse;
    _drag = _position == null
        ? null
        : _controller.position.drag(details, () => _drag = null);
  }

  /// A mouse drags along the row. A trackpad's swipe goes either way, and the
  /// way a page would scroll is the way the row does.
  double _sideways(Offset offset) =>
      _dragKind == PointerDeviceKind.mouse ? offset.dx : offset.dx + offset.dy;

  void _dragUpdate(DragUpdateDetails details) {
    final delta = _sideways(details.delta);
    _drag?.update(
      DragUpdateDetails(
        sourceTimeStamp: details.sourceTimeStamp,
        delta: Offset(delta, 0),
        primaryDelta: delta,
        globalPosition: details.globalPosition,
        localPosition: details.localPosition,
      ),
    );
  }

  void _dragEnd(DragEndDetails details) {
    final velocity = _sideways(details.velocity.pixelsPerSecond);
    _drag?.end(
      DragEndDetails(
        velocity: Velocity(pixelsPerSecond: Offset(velocity, 0)),
        primaryVelocity: velocity,
        globalPosition: details.globalPosition,
        localPosition: details.localPosition,
      ),
    );
    _drag = null;
  }

  void _dragCancel() {
    _drag?.cancel();
    _drag = null;
  }

  /// Takes a wheel that turns up and down, which the row's own scrolling
  /// ignores. A sideways one, or one with Shift held, is the row's already,
  /// and Ctrl or Meta is a zoom. At an end the wheel isn't taken, so the
  /// list behind the row scrolls with it.
  void _wheel(PointerSignalEvent event) {
    if (event is! PointerScrollEvent) return;
    final keys = HardwareKeyboard.instance;
    if (keys.isControlPressed || keys.isMetaPressed) return;
    final delta = event.scrollDelta;
    if (delta.dy == 0 || delta.dx.abs() >= delta.dy.abs()) return;
    final position = _position;
    if (position == null || !_canScroll(-delta.dy)) return;
    GestureBinding.instance.pointerSignalResolver.register(event, (_) {
      position.pointerScroll(delta.dy);
      event.respond(allowPlatformDefault: false);
    });
  }

  /// Tabbing to a pill past the edge scrolls it into view, and clear of the
  /// fade, where it would otherwise sit faded out.
  void _focusChanged() {
    if (FocusManager.instance.highlightMode != FocusHighlightMode.traditional) {
      return;
    }
    final focused = FocusManager.instance.primaryFocus?.context;
    if (focused == null ||
        focused.findAncestorStateOfType<_PillScrollerState>() != this) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !focused.mounted) return;
      final position = _position;
      final box = focused.findRenderObject();
      final row = context.findRenderObject();
      if (position == null ||
          box is! RenderBox ||
          row is! RenderBox ||
          !box.attached) {
        return;
      }
      final rect = MatrixUtils.transformRect(
        box.getTransformTo(row),
        Offset.zero & box.size,
      );
      final inset = math.min(widget.fade, row.size.width / 4);
      final shift = rect.left < inset && _before > 0
          ? rect.left - inset
          : rect.right > row.size.width - inset && _after > 0
          ? rect.right - (row.size.width - inset)
          : 0.0;
      if (shift == 0) return;
      unawaited(
        position.animateTo(
          (position.pixels + shift).clamp(
            position.minScrollExtent,
            position.maxScrollExtent,
          ),
          duration: const Duration(milliseconds: 120),
          curve: Curves.easeOut,
        ),
      );
    });
  }

  Shader _fade(Rect bounds) {
    final width = bounds.width;
    final limit = math.min(widget.fade, width / 2);
    final start = math.min(_before, limit) / width;
    final end = math.min(_after, limit) / width;
    const clear = Color(0x00FFFFFF);
    const solid = Color(0xFFFFFFFF);
    return LinearGradient(
      colors: [if (start > 0) clear, solid, solid, if (end > 0) clear],
      stops: [if (start > 0) 0, start, 1 - end, if (end > 0) 1],
    ).createShader(bounds);
  }

  final _rowKey = GlobalKey();

  /// [row] under its fade while pills run past an edge, or alone when none
  /// does, which paints no mask at all. The key keeps the scroll view and its
  /// position when the mask comes and goes.
  Widget _masked(Widget row) {
    final keyed = KeyedSubtree(key: _rowKey, child: row);
    return widget.fade == 0 || (_before == 0 && _after == 0)
        ? keyed
        : ShaderMask(
            shaderCallback: (bounds) => _fade(bounds),
            blendMode: BlendMode.dstIn,
            child: keyed,
          );
  }

  @override
  Widget build(BuildContext context) {
    const devices = {
      PointerDeviceKind.touch,
      PointerDeviceKind.stylus,
      PointerDeviceKind.invertedStylus,
      PointerDeviceKind.unknown,
    };
    return RawGestureDetector(
      behavior: HitTestBehavior.translucent,
      gestures: {
        _SidewaysDrag: GestureRecognizerFactoryWithHandlers<_SidewaysDrag>(
          () => _SidewaysDrag(canScroll: _canScroll),
          (drag) => drag
            ..supportedDevices = {
              if (widget.mouseDrag) PointerDeviceKind.mouse,
              PointerDeviceKind.trackpad,
            }
            ..dragStartBehavior = DragStartBehavior.down
            ..onStart = _dragStart
            ..onUpdate = _dragUpdate
            ..onEnd = _dragEnd
            ..onCancel = _dragCancel,
        ),
      },
      child: NotificationListener<ScrollMetricsNotification>(
        onNotification: _onMetrics,
        child: NotificationListener<ScrollNotification>(
          onNotification: _onScroll,
          child: _masked(
            ScrollConfiguration(
              behavior: ScrollConfiguration.of(context).copyWith(
                dragDevices: devices,
                scrollbars: false,
                physics: AppPlatform.isDesktop
                    ? const ClampingScrollPhysics()
                    : null,
              ),
              child: SingleChildScrollView(
                key: widget.scrollKey,
                controller: _controller,
                scrollDirection: Axis.horizontal,
                // Inside the scroll view, so the wheel reaches this
                // before the scroll view's own sideways handling claims it.
                child: Listener(
                  behavior: HitTestBehavior.translucent,
                  onPointerSignal: _wheel,
                  child: Row(
                    spacing: widget.spacing,
                    children: widget.children,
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

/// The mouse's drag and the trackpad's swipe along a [PillScroller]: a mouse
/// has to move [PillScroller.dragSlop] to drag, and a trackpad's swipe has
/// to go a way the row can scroll, so one at an end is left to what's behind.
class _SidewaysDrag extends PanGestureRecognizer {
  _SidewaysDrag({required this.canScroll});

  /// Whether the row scrolls the way a drag of the given amount takes it;
  /// an amount of 0 asks whether it scrolls at all.
  final bool Function(double delta) canScroll;

  Offset _pan = Offset.zero;

  @override
  bool isPointerAllowed(PointerEvent event) =>
      canScroll(0) && super.isPointerAllowed(event);

  @override
  bool isPointerPanZoomAllowed(PointerPanZoomStartEvent event) =>
      canScroll(0) && super.isPointerPanZoomAllowed(event);

  @override
  void handleEvent(PointerEvent event) {
    if (event is PointerPanZoomStartEvent) _pan = Offset.zero;
    if (event is PointerPanZoomUpdateEvent) _pan = event.pan;
    super.handleEvent(event);
  }

  @override
  bool hasSufficientGlobalDistanceToAccept(
    PointerDeviceKind pointerDeviceKind,
    double? deviceTouchSlop,
  ) => pointerDeviceKind == PointerDeviceKind.mouse
      ? globalDistanceMoved > PillScroller.dragSlop
      : globalDistanceMoved >
                computeHitSlop(pointerDeviceKind, gestureSettings) &&
            canScroll(_pan.dx + _pan.dy);
}
