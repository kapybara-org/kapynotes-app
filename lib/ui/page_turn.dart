import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart'
    show listEquals, precisionErrorTolerance;
import 'package:flutter/gestures.dart';
import 'package:flutter/physics.dart' show SpringDescription, SpringSimulation;
import 'package:flutter/rendering.dart'
    show
        RenderAbstractViewport,
        RenderEditable,
        RenderMetaData,
        RenderObjectWithChildMixin,
        RenderViewportBase;
import 'package:material_ui/material_ui.dart';

/// A phone's sideways page turn that follows the finger: the page on screen
/// moves with the drag, and the one it turns to slides in beside it. Let go
/// past [PageTurn.distance] of the width, or with a flick of
/// [PageTurn.speed] that way, and it settles on that page; anything less
/// springs back, as does a drag back the way it came. Where there is no page
/// further on, the drag meets resistance and springs back.
///
/// A turn starts only from a drag that is plainly sideways: [PageTurn.start]
/// across before it has gone [PageTurn.slop] up or down, at no steeper than
/// [PageTurn.steepest]. So a scroll, a tap, a long press or a wobble never
/// moves the page, and a row's own swipe or a sideways scroller under the
/// finger, which take a drag sooner, keep theirs. On Android a drag from
/// inside the system's back gesture edges never starts one, though on a
/// page with [PageTurn.onBack] the left edge goes back, as the system's own
/// gesture there does.
///
/// [before] and [after] are built only while they show, except [before] with
/// [keepBefore], which stays built out of sight, as a list does under the
/// page it turned to. Each page is told apart by its key, so once a turn
/// settles and [onTurn] has made the page turned to [child], it keeps its
/// state, as does a page kept out of sight. A page with no page before it
/// may still go back, with [onBack], from a drag right.
///
/// A page may keep a part of itself still above the turn, its [top], such
/// as a header, which shows the page turned to as soon as a turn is let go.
/// A part that has no place on a moving page, such as the keyboard's bar,
/// fades while a turn moves, inside [HiddenWhileTurning].
///
/// Under reduce motion nothing moves with the finger: a turn past the same
/// marks crossfades to its page instead.
class PageTurn extends StatefulWidget {
  const PageTurn({
    super.key,
    required this.child,
    this.before,
    this.after,
    this.keepBefore = false,
    this.onTurn,
    this.onBack,
    this.canStart,
    this.top,
    this.onlyFromTop = false,
  });

  final Widget child;

  /// Build the page a drag to the right turns back to, and the page a drag
  /// to the left turns on to, when they first show, once for each build of
  /// the turn. Null where there is none.
  final WidgetBuilder? before;
  final WidgetBuilder? after;

  /// Whether [before] stays built while it is out of sight.
  final bool keepBefore;

  /// Called once a turn has settled, true for [after] and false for
  /// [before], to make that page [child].
  final ValueChanged<bool>? onTurn;

  /// Called from a drag right, past the same marks as a turn, where there is
  /// no page before, to go back as the page's Back does.
  final VoidCallback? onBack;

  /// Whether a drag that lands at this global position may turn the page.
  final bool Function(Offset position)? canStart;

  /// The part above the pages that stays put while they turn, built with
  /// the way a turn let go is settling, true for [after] and false for
  /// [before], or null while none is, so it shows the page turned to from
  /// then on.
  final Widget Function(BuildContext context, bool? turning)? top;

  /// Whether a turn starts only from a drag on [top].
  final bool onlyFromTop;

  /// How far a drag goes across before it is a turn, and how far up or down
  /// it may go before that, at no steeper than [steepest] (rise over run).
  static const double start = 2 * kTouchSlop;
  static const double slop = kTouchSlop;
  static const double steepest = 0.4;

  /// How far across, as a share of the width, or how fast, a drag has to go
  /// to turn the page.
  static const double distance = 0.25;
  static const double speed = 700;

  /// The settle: one motion for every turn, the same as the week's and the
  /// tabs' slides, shortened by however far the drag already took it.
  static const Duration motion = Duration(milliseconds: 250);
  static const Curve curve = Curves.easeOutCubic;

  /// The crossfade under reduce motion, and how a part fades as a turn
  /// starts.
  static const Duration fade = Duration(milliseconds: 150);

  /// How far in from the left iOS's own back swipe starts, which a turn
  /// leaves to it on a page it can take back, and takes itself where it
  /// can't, as over a notebook opened in a notebook; and how far in a drag on
  /// Android goes back ahead of a row's own swipe, from the phone's own
  /// touch slop across, at most [slop], as soon as the row's would take it.
  static const double backEdge = 20;

  /// How far a drag with no page beyond can pull the page, as a share of
  /// the width.
  static const double give = 0.08;

  @override
  State<PageTurn> createState() => _PageTurnState();
}

class _PageTurnState extends State<PageTurn> with TickerProviderStateMixin {
  /// Where the page on screen stands, as a share of the width: negative as
  /// it moves left, towards [PageTurn.after].
  late final AnimationController _shift = AnimationController.unbounded(
    vsync: this,
  );

  /// The crossfade under reduce motion, to the page after when true.
  late final AnimationController _fade = AnimationController(
    vsync: this,
    duration: PageTurn.fade,
  );
  bool? _fadingTo;

  /// The way a turn let go is settling, until it has and [PageTurn.onTurn]
  /// has built the page turned to.
  bool? _settlingTo;

  final _top = GlobalKey();

  /// Whether a turn moves, from its drag's start until it has settled and
  /// [PageTurn.onTurn] has built the page turned to, or it has sprung back.
  bool _moving = false;

  void _stop() {
    if (_moving && !_dragging) setState(() => _moving = false);
  }

  double _width = 1;
  double _pulled = 0;
  bool _dragging = false;

  bool get _still => MediaQuery.disableAnimationsOf(context);

  /// [PageTurn.before] and [PageTurn.after] as built, until the turn is
  /// built again.
  Widget? _before;
  Widget? _after;

  @override
  void didUpdateWidget(PageTurn oldWidget) {
    super.didUpdateWidget(oldWidget);
    _before = _after = null;
    if (!_shift.isAnimating && !_fade.isAnimating) {
      _settlingTo = null;
      if (!_dragging) _moving = false;
    }
  }

  @override
  void dispose() {
    _shift.dispose();
    _fade.dispose();
    super.dispose();
  }

  /// Whether a drag from [event] may start, on the page or, with [edge],
  /// on Android's left edge strip, which goes back as the system's own back
  /// gesture there does.
  bool _allowed(PointerDownEvent event, {bool edge = false}) {
    if (_fadingTo != null) return false;
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return false;
    if (!box.size.contains(box.globalToLocal(event.position))) return false;
    if (widget.onlyFromTop) {
      final top = _top.currentContext?.findRenderObject();
      if (top is! RenderBox ||
          !top.hasSize ||
          !top.size.contains(top.globalToLocal(event.position))) {
        return false;
      }
    }
    final media = MediaQuery.of(context);
    final edges = media.systemGestureInsets;
    final x = event.position.dx;
    switch (Theme.of(context).platform) {
      case TargetPlatform.android
          when !edge && (x < edges.left || x > media.size.width - edges.right):
        return false;
      case TargetPlatform.iOS
          when x < PageTurn.backEdge &&
              (ModalRoute.of(context)?.popGestureEnabled ?? false):
        return false;
      case _:
    }
    return widget.canStart?.call(event.position) ?? true;
  }

  void _begin(DragStartDetails details) {
    _shift.stop();
    _dragging = true;
    _pulled = _shift.value;
    if (!_moving) setState(() => _moving = true);
  }

  void _drag(DragUpdateDetails details) {
    if (!_dragging) return;
    _pulled = (_pulled + (details.primaryDelta ?? 0) / _width).clamp(-1, 1);
    if (_still) return;
    final beyond = _pulled < 0 ? widget.after : widget.before;
    _shift.value = beyond != null ? _pulled : _give(_pulled);
  }

  void _end(DragEndDetails details) {
    if (!_dragging) return;
    _dragging = false;
    final velocity = details.primaryVelocity ?? 0;
    final forward = _pulled < 0;
    // A flick decides on its own, so a flick back calls the turn off; else
    // it is how far the page has been pulled.
    final turns = velocity.abs() >= PageTurn.speed
        ? (velocity < 0) == forward && _pulled != 0
        : _pulled.abs() >= PageTurn.distance;
    if (turns && !forward && widget.before == null) {
      _settleBack();
      return widget.onBack?.call();
    }
    if (!turns || (forward ? widget.after : widget.before) == null) {
      return _settleBack();
    }
    if (_still) {
      _crossfade(forward);
      return;
    }
    _settle(forward, velocity.abs());
  }

  void _cancel() {
    if (!_dragging) return;
    _dragging = false;
    _settleBack();
  }

  void _settleBack() {
    _pulled = 0;
    final from = _shift.value.abs();
    if (from == 0) return _stop();
    _shift
        .animateTo(0, duration: _left(from, 0), curve: PageTurn.curve)
        .whenCompleteOrCancel(() {
          if (mounted && _shift.value == 0) _stop();
        });
  }

  void _settle(bool forward, double speed) {
    final to = forward ? -1.0 : 1.0;
    final left = (to - _shift.value).abs();
    if (widget.top != null) setState(() => _settlingTo = forward);
    _shift
        .animateTo(to, duration: _left(left, speed), curve: PageTurn.curve)
        .whenCompleteOrCancel(() {
          if (!mounted) return;
          if (_shift.value == to) return _turned(forward);
          if (_settlingTo != null) setState(() => _settlingTo = null);
        });
  }

  /// The settle's time for [share] of the width still to go: the full
  /// motion for the whole width, never under a third of it, and quicker
  /// for a flick that would get there sooner.
  Duration _left(double share, double speed) {
    final full = PageTurn.motion.inMicroseconds.toDouble();
    var micros = (full * share).clamp(full / 3, full);
    if (speed > 0) {
      final flick = share * _width / speed * 2e6;
      micros = math.min(micros, math.max(flick, full / 3));
    }
    return Duration(microseconds: micros.round());
  }

  Future<void> _crossfade(bool forward) async {
    _pulled = 0;
    setState(() {
      _fadingTo = forward;
      if (widget.top != null) _settlingTo = forward;
    });
    try {
      await _fade.forward(from: 0).orCancel;
    } on TickerCanceled {
      return;
    }
    if (mounted) _turned(forward);
  }

  void _turned(bool forward) {
    setState(() {
      _fadingTo = null;
      _fade.value = 0;
      _shift.value = 0;
      _pulled = 0;
    });
    widget.onTurn?.call(forward);
  }

  Widget _slot(Widget page, {required double at, double opacity = 1}) {
    final shown = at.abs() < 1;
    return Positioned.fill(
      key: ValueKey<Key?>(page.key),
      child: Offstage(
        offstage: !shown,
        child: TickerMode(
          enabled: shown,
          child: Transform.translate(
            offset: Offset(at * _width, 0),
            child: Opacity(
              opacity: opacity,
              child: RepaintBoundary(
                child: _Shifted(offset: at * _width, child: page),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final on =
        widget.before != null || widget.after != null || widget.onBack != null;
    Map<Type, GestureRecognizerFactory> turn({bool edge = false}) => {
      if (on)
        _SidewaysDragRecognizer:
            GestureRecognizerFactoryWithHandlers<_SidewaysDragRecognizer>(
              () => _SidewaysDragRecognizer(debugOwner: this),
              (drag) => drag
                ..edge = edge
                ..gestureSettings = MediaQuery.maybeGestureSettingsOf(context)
                ..allowed = ((event) => _allowed(event, edge: edge))
                ..dragStartBehavior = DragStartBehavior.down
                ..onStart = _begin
                ..onUpdate = _drag
                ..onEnd = _end
                ..onCancel = _cancel,
            ),
    };
    final pages = LayoutBuilder(
      builder: (context, constraints) {
        _width = math.max(constraints.maxWidth, 1);
        return AnimatedBuilder(
          animation: Listenable.merge([_shift, _fade]),
          builder: (context, _) {
            final shift = _shift.value;
            final fading = _fadingTo;
            final showsBefore = shift > 0 || fading == false;
            final showsAfter = shift < 0 || fading == true;
            final before = showsBefore || widget.keepBefore
                ? _before ??= widget.before?.call(context)
                : null;
            final after = showsAfter
                ? _after ??= widget.after?.call(context)
                : null;
            assert(
              (before == null && after == null) ||
                  (widget.child.key != null &&
                      (before == null || before.key != null) &&
                      (after == null || after.key != null)),
              'A page that turns is told apart by its key.',
            );
            return Stack(
              fit: StackFit.expand,
              children: [
                _slot(widget.child, at: shift),
                if (before != null)
                  _slot(
                    before,
                    at: fading == false ? 0 : (showsBefore ? shift - 1 : -1),
                    opacity: fading == false ? _fade.value : 1,
                  ),
                if (after != null)
                  _slot(
                    after,
                    at: fading == true ? 0 : shift + 1,
                    opacity: fading == true ? _fade.value : 1,
                  ),
              ],
            );
          },
        );
      },
    );
    final top = widget.top;
    final turning = _Moving(moving: _moving, child: pages);
    final page = RawGestureDetector(
      gestures: turn(),
      child: top == null
          ? turning
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Listener(
                  key: _top,
                  behavior: HitTestBehavior.opaque,
                  child: top(context, _settlingTo ?? _fadingTo),
                ),
                Expanded(child: turning),
              ],
            ),
    );
    // Android's pages have no back swipe of their own, so there the left
    // edge goes back ahead of a row's swipe, outside the system's own back
    // gesture edges.
    if (widget.onBack == null ||
        Theme.of(context).platform == TargetPlatform.iOS) {
      return page;
    }
    return Stack(
      fit: StackFit.passthrough,
      children: [
        page,
        PositionedDirectional(
          start: 0,
          top: 0,
          bottom: 0,
          width: PageTurn.backEdge,
          child: RawGestureDetector(
            behavior: HitTestBehavior.translucent,
            gestures: turn(edge: true),
            child: const SizedBox.expand(),
          ),
        ),
      ],
    );
  }
}

/// A part of a page under a [PageTurn] that fades over [fade] while a turn
/// moves, back too if the turn springs back, held where it stands on the
/// screen while it does.
class HiddenWhileTurning extends StatelessWidget {
  const HiddenWhileTurning({
    super.key,
    required this.fade,
    required this.child,
  });

  final Duration fade;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final moving =
        context.dependOnInheritedWidgetOfExactType<_Moving>()?.moving ?? false;
    final shifted =
        context.dependOnInheritedWidgetOfExactType<_Shifted>()?.offset ?? 0;
    return IgnorePointer(
      ignoring: moving,
      child: Transform.translate(
        offset: Offset(-shifted, 0),
        child: AnimatedOpacity(
          opacity: moving ? 0 : 1,
          duration: fade,
          child: child,
        ),
      ),
    );
  }
}

/// A pull with no page beyond: firm at once, then ever firmer, up to
/// [PageTurn.give].
double _give(double pulled) {
  const give = PageTurn.give;
  return pulled.sign * give * (1 - 1 / (pulled.abs() * 2.2 / give + 1));
}

/// A phone's tabs side by side, in the bar's order: [open] on screen, and a
/// sideways drag on it brings in the tab beside it under the finger. Let go
/// past [PageTurn.distance] of the width, or with a flick of [PageTurn.speed]
/// that way, and it springs on to that tab, carrying the flick; anything
/// less springs back. Past the first and the last tab the drag meets
/// resistance.
///
/// A drag turns the tabs once it has gone the phone's own touch slop
/// across, at no steeper than [steepest], and only where [canStart] allows
/// it; with none, the tabs never turn. That is before a scroll under the
/// finger can take a drag that slants, even one whose first move is already
/// past the slop both ways, and before anything else under it. A row's own
/// swipe, a sideways scroller and a text field with the keyboard keep their
/// drags: see [SidewaysDragOwner]. A [TabSwipeArea] given [swipe], such as
/// the bar over the tabs, turns them too. [travel] follows the drag, in tabs
/// from [open], positive towards the next.
///
/// A tab is built while it shows, and [kept] stays built out of sight. Each
/// is told apart by its tab, so the one turned to keeps the state it slid in
/// with. Under reduce motion nothing follows the finger: a drag past the
/// same marks crossfades to the tab.
class TabPages<T extends Object> extends StatefulWidget {
  const TabPages({
    super.key,
    required this.tabs,
    required this.open,
    required this.builder,
    required this.onTurn,
    this.kept,
    this.canStart,
    this.travel,
    this.swipe,
    this.pullBefore,
  });

  final List<T> tabs;
  final T open;
  final Widget Function(BuildContext context, T tab) builder;

  /// Called once a turn has settled on [T], to make it [open].
  final ValueChanged<T> onTurn;

  final T? kept;

  /// Whether a drag that lands at this global position may turn the tabs.
  final bool Function(Offset position)? canStart;

  final ValueNotifier<double>? travel;

  /// Lets a part outside the tabs, in a [TabSwipeArea], turn them too.
  final TabSwipe? swipe;

  /// What a drag right on the first tab pulls in, where there is no tab
  /// before it to turn to, such as a phone's sidebar. Only a drag on the
  /// tabs themselves pulls it, never one on a [TabSwipeArea]. On an
  /// iPhone the left 20 pt are left to an [EdgePull] for it, on every tab.
  final SidePull? pullBefore;

  /// How steep a drag across may run and still turn the tabs (rise over
  /// run): a thumb's swipe slants up to about 30°.
  static const double steepest = 0.58;

  /// The settle: a spring that carries the flick it was let go with and
  /// comes to rest on the tab without passing it.
  static const SpringDescription spring = SpringDescription(
    mass: 1,
    stiffness: 380,
    damping: 39,
  );

  @override
  State<TabPages<T>> createState() => _TabPagesState<T>();
}

class _TabPagesState<T extends Object> extends State<TabPages<T>>
    with TickerProviderStateMixin {
  /// Where [TabPages.open] stands, as a share of the width: negative as it
  /// moves left, towards the next tab.
  late final AnimationController _shift = AnimationController.unbounded(
    vsync: this,
  )..addListener(_tell);

  /// The crossfade under reduce motion, to [_fadingTo], which keeps its
  /// time there rather than being cut short.
  late final AnimationController _fade = AnimationController(
    vsync: this,
    duration: PageTurn.fade,
    animationBehavior: AnimationBehavior.preserve,
  );
  T? _fadingTo;

  double _width = 1;
  double _pulled = 0;
  bool _dragging = false;
  _SidewaysDragRecognizer? _turn;

  /// Whether the drag going on pulls [TabPages.pullBefore] rather than
  /// turning the tabs.
  bool _pullingBefore = false;

  /// The tabs as built, until the pages are built again.
  final Map<T, Widget> _built = {};

  bool get _still => MediaQuery.disableAnimationsOf(context);

  int get _at => widget.tabs.indexOf(widget.open);

  /// The tab [step] along from the open one, or null past either end.
  T? _beside(int step) {
    final at = _at + step;
    return _at >= 0 && at >= 0 && at < widget.tabs.length
        ? widget.tabs[at]
        : null;
  }

  void _tell() => widget.travel?.value = -_shift.value.clamp(-1.0, 1.0);

  @override
  void initState() {
    super.initState();
    widget.swipe?._pages = this;
  }

  @override
  void didUpdateWidget(TabPages<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.swipe != widget.swipe) {
      if (identical(oldWidget.swipe?._pages, this)) {
        oldWidget.swipe?._pages = null;
      }
      widget.swipe?._pages = this;
    }
    _built.clear();
    if (widget.open == oldWidget.open &&
        listEquals(widget.tabs, oldWidget.tabs)) {
      return;
    }
    // Another way to a tab, such as the bar, takes over from a drag.
    _dragging = false;
    _pulled = 0;
    _fadingTo = null;
    _fade.value = 0;
    _shift.stop();
    _shift.value = 0;
  }

  @override
  void dispose() {
    if (identical(widget.swipe?._pages, this)) widget.swipe?._pages = null;
    _shift.dispose();
    _fade.dispose();
    super.dispose();
  }

  bool _allowed(PointerDownEvent event) {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return false;
    if (!box.size.contains(box.globalToLocal(event.position))) return false;
    return _mayStart(event);
  }

  /// Whether a drag from [event], on the tabs or in a [TabSwipeArea], may
  /// turn them.
  bool _mayStart(PointerDownEvent event) {
    final canStart = widget.canStart;
    if (!mounted || widget.tabs.length < 2) return false;
    if (canStart == null || _fadingTo != null) return false;
    // An iPhone's left 20 pt pull out what comes before the tabs, from any
    // tab, through an [EdgePull] over them.
    if (widget.pullBefore != null &&
        Theme.of(context).platform == TargetPlatform.iOS &&
        event.position.dx < PageTurn.backEdge) {
      return false;
    }
    if (Theme.of(context).platform == TargetPlatform.android) {
      final media = MediaQuery.of(context);
      final edges = media.systemGestureInsets;
      final x = event.position.dx;
      if (x < edges.left || x > media.size.width - edges.right) return false;
    }
    return canStart(event.position);
  }

  void _begin(DragStartDetails details) {
    _shift.stop();
    _dragging = true;
    _pulled = _shift.value;
  }

  /// A drag on the tabs themselves: one going right from the first tab
  /// pulls [TabPages.pullBefore], to its end.
  void _dragOwn(DragUpdateDetails details) {
    final pull = widget.pullBefore;
    if (_pullingBefore) return pull?.update(details.primaryDelta ?? 0);
    if (pull != null &&
        _dragging &&
        _pulled == 0 &&
        (details.primaryDelta ?? 0) > 0 &&
        _beside(-1) == null) {
      _pullingBefore = true;
      _dragging = false;
      pull.start();
      return pull.update(details.primaryDelta ?? 0);
    }
    _drag(details);
  }

  void _endOwn(DragEndDetails details) {
    if (!_pullingBefore) return _end(details);
    _pullingBefore = false;
    widget.pullBefore?.end(details.primaryVelocity ?? 0);
  }

  void _cancelOwn() {
    if (!_pullingBefore) return _cancel();
    _pullingBefore = false;
    widget.pullBefore?.end(0);
  }

  void _drag(DragUpdateDetails details) {
    if (!_dragging) return;
    _pulled = (_pulled + (details.primaryDelta ?? 0) / _width).clamp(-1, 1);
    if (_still) return;
    _shift.value = _beside(_pulled < 0 ? 1 : -1) != null
        ? _pulled
        : _give(_pulled);
  }

  void _end(DragEndDetails details) {
    if (!_dragging) return;
    _dragging = false;
    final velocity = details.primaryVelocity ?? 0;
    final forward = _pulled < 0;
    // A flick decides on its own, so a flick back calls the turn off; else
    // it is how far the page has been pulled.
    final turns = velocity.abs() >= PageTurn.speed
        ? (velocity < 0) == forward && _pulled != 0
        : _pulled.abs() >= PageTurn.distance;
    final to = turns ? _beside(forward ? 1 : -1) : null;
    _pulled = 0;
    if (to == null) return _settle(0, velocity);
    if (_still) return unawaited(_crossfade(to));
    _settle(forward ? -1 : 1, velocity, to: to);
  }

  void _cancel() {
    if (!_dragging) return;
    _dragging = false;
    _pulled = 0;
    _settle(0, 0);
  }

  void _settle(double at, double velocity, {T? to}) {
    if (_shift.value == at && to == null) return;
    unawaited(
      _shift
          .animateWith(
            SpringSimulation(
              TabPages.spring,
              _shift.value,
              at,
              velocity / _width,
            ),
          )
          .then((_) {
            if (!mounted) return;
            if (to != null) return _turned(to);
            _shift.value = 0;
          }),
    );
  }

  Future<void> _crossfade(T to) async {
    setState(() => _fadingTo = to);
    try {
      await _fade.forward(from: 0).orCancel;
    } on TickerCanceled {
      return;
    }
    if (mounted) _turned(to);
  }

  /// The turn has settled on [to]: it becomes the open tab, standing where
  /// the open one stood.
  void _turned(T to) {
    setState(() {
      _fadingTo = null;
      _fade.value = 0;
    });
    widget.onTurn(to);
    _shift.value = 0;
  }

  Widget _slot(
    T tab,
    Widget page, {
    required double at,
    required bool shown,
    double opacity = 1,
  }) => Positioned.fill(
    key: ValueKey<T>(tab),
    child: Offstage(
      offstage: !shown,
      child: TickerMode(
        enabled: shown,
        child: Transform.translate(
          offset: Offset(at * _width, 0),
          child: Opacity(
            opacity: opacity,
            child: RepaintBoundary(child: page),
          ),
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final pages = LayoutBuilder(
      builder: (context, constraints) {
        _width = math.max(constraints.maxWidth, 1);
        return AnimatedBuilder(
          animation: Listenable.merge([_shift, _fade]),
          builder: (context, _) {
            final at = _at;
            if (at < 0) {
              return _built[widget.open] ??= widget.builder(
                context,
                widget.open,
              );
            }
            final shift = _shift.value.clamp(-1.0, 1.0);
            final fading = _fadingTo;
            final slots = <Widget>[];
            Widget? over;
            for (final (index, tab) in widget.tabs.indexed) {
              final from = index - at + shift;
              final fadingIn = tab == fading;
              final shown =
                  fadingIn ||
                  (fading == null ? from.abs() < 1 : tab == widget.open);
              if (!shown && tab != widget.kept && tab != widget.open) {
                continue;
              }
              final slot = _slot(
                tab,
                _built[tab] ??= widget.builder(context, tab),
                at: fadingIn ? 0 : from,
                shown: shown,
                opacity: fadingIn ? _fade.value : 1,
              );
              fadingIn ? over = slot : slots.add(slot);
            }
            return Stack(fit: StackFit.expand, children: [...slots, ?over]);
          },
        );
      },
    );
    return Listener(
      onPointerMove: (event) => _turn?.preview(event),
      child: RawGestureDetector(
        gestures: {
          if (widget.tabs.length > 1 && widget.canStart != null)
            _SidewaysDragRecognizer:
                GestureRecognizerFactoryWithHandlers<_SidewaysDragRecognizer>(
                  () => _turn = _SidewaysDragRecognizer(debugOwner: this),
                  (drag) => drag
                    ..gestureSettings = MediaQuery.maybeGestureSettingsOf(
                      context,
                    )
                    ..atSlop = true
                    ..steepest = TabPages.steepest
                    ..allowed = _allowed
                    ..owners = ((event) => _ownersUnder(context, event))
                    ..dragStartBehavior = DragStartBehavior.down
                    ..onStart = _begin
                    ..onUpdate = _dragOwn
                    ..onEnd = _endOwn
                    ..onCancel = _cancelOwn,
                ),
        },
        child: pages,
      ),
    );
  }
}

/// What under the finger, between it and [context]'s widget, takes a drag
/// across of its own: a row's swipe, a sideways scroller, or a text field
/// while it has the keyboard.
List<SidewaysDragOwner> _ownersUnder(
  BuildContext context,
  PointerDownEvent event,
) {
  final top = context.findRenderObject();
  final hits = HitTestResult();
  WidgetsBinding.instance.hitTestInView(
    hits,
    event.position,
    View.of(context).viewId,
  );
  final owners = <SidewaysDragOwner>[];
  for (final entry in hits.path) {
    switch (entry.target) {
      case final target when identical(target, top):
        return owners;
      case RenderMetaData(metaData: final SidewaysDragOwner owner):
        owners.add(owner);
      case RenderViewportBase(axis: Axis.horizontal, :final offset)
          when offset is! ScrollPosition ||
              offset.physics.shouldAcceptUserOffset(offset):
        owners.add(SidewaysDragOwner.always);
      // A SingleChildScrollView's, whose content runs wider than it.
      case RenderAbstractViewport() &&
              RenderObjectWithChildMixin<RenderBox>(
                child: RenderBox(size: Size(width: final content)),
              ) &&
              RenderBox(size: Size(:final width))
          when content > width + precisionErrorTolerance:
        owners.add(SidewaysDragOwner.always);
      case RenderEditable(hasFocus: true):
        owners.add(SidewaysDragOwner.always);
      case _:
    }
  }
  return owners;
}

/// Lets a part outside [TabPages], such as the bar a phone floats over its
/// tabs, turn them too: give the [TabPages] and a [TabSwipeArea] round the
/// part the same one.
class TabSwipe {
  _TabPagesState<Object>? _pages;
}

/// A part outside [TabPages], such as the bar's row of tabs, where a
/// sideways drag turns the tabs by the page's own marks, the way the finger
/// goes along it: a drag of one [stride] to the right brings the next tab,
/// so what the part shows of the open tab follows the finger, and the pages
/// turn to match. See [TabSwipe].
class TabSwipeArea extends StatefulWidget {
  const TabSwipeArea({
    super.key,
    required this.swipe,
    required this.stride,
    required this.child,
  });

  final TabSwipe swipe;

  /// How far along the part one tab lies from the next.
  final double Function() stride;

  final Widget child;

  @override
  State<TabSwipeArea> createState() => _TabSwipeAreaState();
}

class _TabSwipeAreaState extends State<TabSwipeArea> {
  _SidewaysDragRecognizer? _turn;

  /// A drag along the part, in the pages' own terms: a stride the other way
  /// across the page's width.
  double get _scale {
    final pages = widget.swipe._pages;
    return pages == null ? 0 : -pages._width / math.max(widget.stride(), 1);
  }

  void _update(DragUpdateDetails details) {
    final scale = _scale;
    widget.swipe._pages?._drag(
      DragUpdateDetails(
        sourceTimeStamp: details.sourceTimeStamp,
        delta: details.delta * scale,
        primaryDelta: (details.primaryDelta ?? 0) * scale,
        globalPosition: details.globalPosition,
        localPosition: details.localPosition,
      ),
    );
  }

  void _end(DragEndDetails details) {
    final scale = _scale;
    widget.swipe._pages?._end(
      DragEndDetails(
        velocity: Velocity(
          pixelsPerSecond: details.velocity.pixelsPerSecond * scale,
        ),
        primaryVelocity: (details.primaryVelocity ?? 0) * scale,
        globalPosition: details.globalPosition,
        localPosition: details.localPosition,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final swipe = widget.swipe;
    return Listener(
      onPointerMove: (event) => _turn?.preview(event),
      child: RawGestureDetector(
        gestures: {
          _SidewaysDragRecognizer:
              GestureRecognizerFactoryWithHandlers<_SidewaysDragRecognizer>(
                () => _turn = _SidewaysDragRecognizer(debugOwner: this),
                (drag) => drag
                  ..gestureSettings = MediaQuery.maybeGestureSettingsOf(context)
                  ..atSlop = true
                  ..steepest = TabPages.steepest
                  ..allowed = ((event) =>
                      swipe._pages?._mayStart(event) ?? false)
                  ..owners = ((event) => _ownersUnder(context, event))
                  ..dragStartBehavior = DragStartBehavior.down
                  ..onStart = ((details) => swipe._pages?._begin(details))
                  ..onUpdate = _update
                  ..onEnd = _end
                  ..onCancel = (() => swipe._pages?._cancel()),
              ),
        },
        child: widget.child,
      ),
    );
  }
}

/// Something a sideways drag pulls in from the screen's left edge, such as
/// a phone's sidebar: told as the drag starts, how far it moves across,
/// negative to the left, and its speed across once let go.
abstract class SidePull {
  void start();
  void update(double across);
  void end(double velocity);
}

/// A strip along the screen's left edge where a drag right pulls [pull], as
/// iOS's own edge swipe does: from the touch slop across, at most
/// [PageTurn.slop], so ahead of anything under the strip that takes a drag
/// across, such as the week strip. A tap goes through it.
class EdgePull extends StatelessWidget {
  const EdgePull({
    super.key,
    required this.pull,
    this.width = PageTurn.backEdge,
  });

  final SidePull pull;
  final double width;

  @override
  Widget build(BuildContext context) => PositionedDirectional(
    start: 0,
    top: 0,
    bottom: 0,
    width: width,
    child: RawGestureDetector(
      key: const ValueKey('edge-pull'),
      behavior: HitTestBehavior.translucent,
      gestures: {
        _SidewaysDragRecognizer:
            GestureRecognizerFactoryWithHandlers<_SidewaysDragRecognizer>(
              () => _SidewaysDragRecognizer(debugOwner: this),
              (drag) => drag
                ..edge = true
                ..gestureSettings = MediaQuery.maybeGestureSettingsOf(context)
                ..dragStartBehavior = DragStartBehavior.down
                ..onStart = ((_) => pull.start())
                ..onUpdate = ((details) =>
                    pull.update(details.primaryDelta ?? 0))
                ..onEnd = ((details) => pull.end(details.primaryVelocity ?? 0))
                ..onCancel = (() => pull.end(0)),
            ),
      },
      child: const SizedBox.expand(),
    ),
  );
}

/// Set as a [MetaData]'s data on a widget that takes a drag across of its
/// own, such as a row's swipe, so [TabPages] leaves it the drags it [keeps]:
/// told how far across the drag has gone, negative to the left.
class SidewaysDragOwner {
  const SidewaysDragOwner(this.keeps);

  final bool Function(double across) keeps;

  static const always = SidewaysDragOwner(_always);
  static bool _always(double _) => true;
}

/// How far the [PageTurn] has moved the page under it across the screen, so
/// a part that only fades can hold its place instead.
class _Shifted extends InheritedWidget {
  const _Shifted({required this.offset, required super.child});

  final double offset;

  @override
  bool updateShouldNotify(_Shifted oldWidget) => offset != oldWidget.offset;
}

/// Whether the [PageTurn] over the pages under it moves a turn.
class _Moving extends InheritedWidget {
  const _Moving({required this.moving, required super.child});

  final bool moving;

  @override
  bool updateShouldNotify(_Moving oldWidget) => moving != oldWidget.moving;
}

/// A horizontal drag that wins only once it is plainly sideways:
/// [PageTurn.start] across before [PageTurn.slop] up or down, at no steeper
/// than [steepest], or with [atSlop] the touch slop across before as much up
/// or down. A drag that goes up or down first is let go, so the scroll under
/// it keeps it.
class _SidewaysDragRecognizer extends HorizontalDragGestureRecognizer {
  _SidewaysDragRecognizer({super.debugOwner}) {
    // Won by default, as where nothing else wants the drag, it still waits
    // until the drag is plainly sideways.
    onlyAcceptDragOnThreshold = true;
  }

  /// Whether this is Android's left edge strip, whose drag goes back from
  /// the phone's own touch slop across, so ahead of a row's swipe.
  bool edge = false;

  /// Whether the drag wins from the touch slop across, as [TabPages]' does,
  /// rather than twice it.
  bool atSlop = false;
  double steepest = PageTurn.steepest;

  bool Function(PointerDownEvent event) allowed = _always;

  /// With [atSlop], what under the finger takes a drag across of its own,
  /// found as it goes down.
  List<SidewaysDragOwner> Function(PointerDownEvent event)? owners;
  List<SidewaysDragOwner>? _owners;
  static bool _always(PointerDownEvent _) => true;

  final Map<int, Offset> _downs = {};
  Offset _moved = Offset.zero;
  bool _sideways = false;

  @override
  bool isPointerAllowed(PointerEvent event) =>
      (event is! PointerDownEvent || allowed(event)) &&
      super.isPointerAllowed(event);

  @override
  void addAllowedPointer(PointerDownEvent event) {
    if (_downs.isEmpty) {
      _moved = Offset.zero;
      _sideways = false;
      _owners = owners?.call(event);
    }
    _downs[event.pointer] = event.position;
    super.addAllowedPointer(event);
  }

  /// Sees a move before anything under the finger does, so the tabs turn
  /// ahead of whatever else would take the drag, unless one of [owners]
  /// keeps it. A scroll under the finger, being nearer it, would else take a
  /// thumb's quick first move that goes past the slop both across and up at
  /// once, and a text field on an iPhone a drag it does nothing with.
  void preview(PointerMoveEvent event) {
    final down = _downs[event.pointer];
    if (down == null || _owners == null || _sideways) return;
    final moved = event.position - down;
    final across = moved.dx.abs();
    if (across <= computeHitSlop(event.kind, gestureSettings) ||
        moved.dy.abs() > across * steepest ||
        _kept(moved.dx)) {
      return;
    }
    _moved = moved;
    _sideways = true;
    resolve(GestureDisposition.accepted);
  }

  /// Whether something under the finger keeps a drag [across].
  bool _kept(double across) =>
      _owners?.any((owner) => owner.keeps(across)) ?? false;

  @override
  void handleEvent(PointerEvent event) {
    final down = _downs[event.pointer];
    if (down != null && event is PointerMoveEvent && !_sideways) {
      _moved = event.position - down;
      final slop = atSlop
          ? computeHitSlop(event.kind, gestureSettings)
          : PageTurn.slop;
      if (_moved.dy.abs() > slop) {
        resolve(GestureDisposition.rejected);
        stopTrackingPointer(event.pointer);
        return;
      }
    }
    super.handleEvent(event);
  }

  @override
  bool hasSufficientGlobalDistanceToAccept(
    PointerDeviceKind pointerDeviceKind,
    double? deviceTouchSlop,
  ) {
    final across = _moved.dx.abs();
    final far = switch ((edge, atSlop)) {
      (true, _) =>
        across >= math.min(PageTurn.slop, deviceTouchSlop ?? PageTurn.slop),
      // Past the slop, as a row's own swipe goes, which is nearer the finger
      // and so takes the drag first.
      (_, true) =>
        across > computeHitSlop(pointerDeviceKind, gestureSettings) &&
            !_kept(_moved.dx),
      _ => across >= PageTurn.start,
    };
    return _sideways =
        _sideways || (far && _moved.dy.abs() <= across * steepest);
  }

  @override
  void didStopTrackingLastPointer(int pointer) {
    _downs.clear();
    super.didStopTrackingLastPointer(pointer);
  }

  @override
  String get debugDescription => 'sideways page turn';
}
