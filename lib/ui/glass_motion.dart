import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/gestures.dart'
    show PointerScrollEvent, PointerSignalEvent;
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

/// The springs, fades and scroll reaction every glass surface moves with,
/// the phone's bar (KAP-881) and the desktop chrome alike, as
/// handoffs/design-system/glass-motion.md gives them. Mass is 1 throughout.
abstract final class GlassMotion {
  /// A selection's edge on the side it travels towards.
  static const lead = (stiffness: 600.0, damping: 35.0);

  /// A selection's other edge: its lag is the stretch.
  static const trail = (stiffness: 260.0, damping: 25.0);

  /// A capsule changing shape: the row folding, the date opening into its
  /// navigator, a pane opening. Passes its mark a little, then settles.
  static final morph = (stiffness: 300.0, damping: 2 * 0.78 * math.sqrt(300));

  /// A press swelling and settling back.
  static const press = (stiffness: 500.0, damping: 27.0);

  /// The glass stretching on a fast fling, with one jiggle as it ends.
  static const fling = (stiffness: 180.0, damping: 12.0);

  /// The light along the rim fading in and out with scrolling.
  static const sheen = (stiffness: 60.0, damping: 15.5);

  /// Reduce Motion's fade, in place of every move.
  static const fade = Duration(milliseconds: 150);

  /// A capsule button's swell under a press, about its centre.
  static const buttonSwell = 0.08;

  /// A tab's swell under a press.
  static const tabSwell = 0.04;

  /// Calls [settled] once the frame being built and the one after it have
  /// passed. A surface takes what its first frames give it at once, while
  /// the layout round it settles, and moves only for changes after that.
  static void afterFirstFrames(VoidCallback settled) =>
      SchedulerBinding.instance.addPostFrameCallback(
        (_) => SchedulerBinding.instance.addPostFrameCallback((_) => settled()),
      );

  /// Whether the system asks for less motion: fades instead of moves.
  static bool still(BuildContext context) =>
      MediaQuery.maybeDisableAnimationsOf(context) ?? false;
}

/// One value on a spring, stepped a frame at a time with semi-implicit Euler
/// in substeps of at most 1/240 s, as the phone's bar steps its own.
class GlassSpring {
  GlassSpring(this.spring, {double value = 0, this.epsilon = 0.001})
    : value = value,
      target = value;

  final ({double stiffness, double damping}) spring;

  /// How near counts as there, in the value's own units.
  final double epsilon;

  double value;
  double velocity = 0;
  double target;

  bool get settled =>
      (value - target).abs() < epsilon && velocity.abs() < epsilon * 10;

  /// Jumps straight to [to], at rest.
  void snap(double to) {
    value = target = to;
    velocity = 0;
  }

  /// Steps [seconds] on; true while it still moves.
  bool step(double seconds) {
    if (settled) {
      snap(target);
      return false;
    }
    final steps = math.max(1, (seconds * 240).ceil());
    final h = seconds / steps;
    for (var i = 0; i < steps; i++) {
      final force =
          -spring.stiffness * (value - target) - spring.damping * velocity;
      velocity += force * h;
      value += velocity * h;
    }
    if (settled) snap(target);
    return !settled;
  }
}

/// Steps [springs] once a frame while any of them moves, telling [onTick]
/// after each step.
class GlassSpringTicker {
  GlassSpringTicker(TickerProvider vsync, this.onTick) {
    _ticker = vsync.createTicker(_tick);
  }

  /// Told after each step, with the seconds it stepped.
  final void Function(double seconds) onTick;
  late final Ticker _ticker;
  final springs = <GlassSpring>[];

  /// Keeps it stepping after its springs settle, for a fade that runs on
  /// time rather than a spring.
  bool Function() keepAwake = _never;
  static bool _never() => false;
  Duration _last = Duration.zero;

  /// Starts stepping, if it isn't already.
  void wake() {
    if (_ticker.isActive) return;
    _last = Duration.zero;
    _ticker.start();
  }

  void _tick(Duration elapsed) {
    final seconds = ((elapsed - _last).inMicroseconds / 1e6).clamp(0.0, 0.05);
    _last = elapsed;
    var moving = false;
    for (final spring in springs) {
      if (spring.step(seconds)) moving = true;
    }
    onTick(seconds);
    if (!moving && !keepAwake()) _ticker.stop();
  }

  /// Stops stepping where the springs are, as when what moves leaves the
  /// screen.
  void stop() => _ticker.stop();

  void dispose() => _ticker.dispose();
}

/// How the page under the toolbar row is scrolling, for the glass to react
/// to: [sheen] lights the rims with speed, round a band that drifts with
/// [scrolled]; [stretch] widens and lifts a capsule a touch on a fast fling.
@immutable
class GlassScrollState {
  const GlassScrollState({this.sheen = 0, this.stretch = 0, this.scrolled = 0});

  final double sheen;
  final double stretch;
  final double scrolled;

  /// Where along a capsule's width the rim's light peaks, 0 to 1.
  double get sheenAt => 0.5 + 0.38 * math.sin(scrolled / 240);

  static const rest = GlassScrollState();
}

/// Reads the page's own vertical scrolling under [child] and gives the glass
/// over it a [GlassScrollState] that follows speed: the light comes up on
/// the rims and fades on a slow spring as scrolling stops, and a fling past
/// 1500 px/s stretches the capsules.
class GlassScroll extends StatefulWidget {
  const GlassScroll({super.key, required this.child});

  final Widget child;

  /// The scrolling the glass at [context] reacts to; at rest where nothing
  /// scrolls under it.
  static ValueListenable<GlassScrollState> of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_GlassScrollScope>()?.state ??
      _rest;

  static final _rest = ValueNotifier(GlassScrollState.rest);

  @override
  State<GlassScroll> createState() => _GlassScrollState();
}

class _GlassScrollState extends State<GlassScroll>
    with SingleTickerProviderStateMixin {
  final _state = ValueNotifier(GlassScrollState.rest);
  late final Ticker _ticker = createTicker(_tick);
  final _sheen = GlassSpring(GlassMotion.sheen);
  final _stretch = GlassSpring(GlassMotion.fling);
  double _speed = 0;
  double _moved = 0;
  double _scrolled = 0;
  Duration _last = Duration.zero;

  /// Whether a hand moves the page: a drag and the fling after it, or a
  /// wheel's turn this frame. A jump the app makes, as to a note's place,
  /// lights nothing.
  bool _dragged = false;
  bool _wheeled = false;

  void _onSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent || _wheeled) return;
    _wheeled = true;
    SchedulerBinding.instance.addPostFrameCallback((_) => _wheeled = false);
  }

  bool _onScroll(ScrollNotification notification) {
    if (notification.metrics.axis != Axis.vertical) {
      return false;
    }
    if (notification is ScrollStartNotification) {
      _dragged = notification.dragDetails != null;
    } else if (notification is ScrollEndNotification) {
      _dragged = false;
    }
    if (notification is ScrollUpdateNotification &&
        (_dragged || _wheeled || notification.dragDetails != null)) {
      _moved += (notification.scrollDelta ?? 0).abs();
      _scrolled = notification.metrics.pixels;
      if (!_ticker.isActive) {
        _last = Duration.zero;
        _ticker.start();
      }
    }
    return false;
  }

  void _tick(Duration elapsed) {
    final seconds = (elapsed - _last).inMicroseconds / 1e6;
    _last = elapsed;
    if (seconds <= 0) return;
    final raw = _moved / seconds.clamp(1 / 240, 0.05);
    _moved = 0;
    _speed += (raw - _speed) * 0.35;
    if (_speed < 1) _speed = 0;
    _sheen.target = (_speed / 2500).clamp(0.0, 1.0);
    _stretch.target = ((_speed - 1500) / 4000).clamp(0.0, 1.0);
    final step = seconds.clamp(0.0, 0.05);
    final sheenMoves = _sheen.step(step);
    final stretchMoves = _stretch.step(step);
    _state.value = GlassScrollState(
      sheen: _sheen.value.clamp(0.0, 1.0),
      stretch: _stretch.value,
      scrolled: _scrolled,
    );
    if (!sheenMoves && !stretchMoves && _speed == 0) _ticker.stop();
  }

  @override
  void dispose() {
    _ticker.dispose();
    _state.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Listener(
    onPointerSignal: _onSignal,
    child: NotificationListener<ScrollNotification>(
      onNotification: _onScroll,
      child: _GlassScrollScope(state: _state, child: widget.child),
    ),
  );
}

class _GlassScrollScope extends InheritedWidget {
  const _GlassScrollScope({required this.state, required super.child});

  final ValueNotifier<GlassScrollState> state;

  @override
  bool updateShouldNotify(_GlassScrollScope oldWidget) =>
      state != oldWidget.state;
}

/// [child] at [opacity], for Reduce Motion's fade of what a surface holds:
/// drawn as it is, on no layer of its own, at 1, so it changes nothing at
/// rest, and kept in the tree throughout, so nothing it holds is rebuilt as
/// the fade ends.
class GlassFade extends SingleChildRenderObjectWidget {
  const GlassFade({super.key, required this.opacity, super.child});

  final double opacity;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderGlassFade()..opacity = opacity;

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) =>
      (renderObject as _RenderGlassFade).opacity = opacity;
}

class _RenderGlassFade extends RenderProxyBox {
  double _opacity = 1;
  set opacity(double value) {
    if (value == _opacity) return;
    _opacity = value;
    markNeedsPaint();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (_opacity >= 1) {
      layer = null;
      super.paint(context, offset);
      return;
    }
    layer = context.pushOpacity(
      offset,
      (_opacity.clamp(0.0, 1.0) * 255).round(),
      super.paint,
      oldLayer: layer as OpacityLayer?,
    );
  }
}
