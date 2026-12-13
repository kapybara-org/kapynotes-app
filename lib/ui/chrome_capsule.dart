import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

import '../core/platform.dart';
import '../core/theme.dart';
import 'floating_glass.dart';

/// What a capsule in the window's toolbar row is (Liquid Glass, Final M1).
enum CapsuleRole {
  /// A group at rest in the row: the tabs, the date, the note's actions.
  group,

  /// What grows out of the row over the page: the date's navigator.
  raised,

  /// The open tab, or the day shown, inside a group.
  selected,
}

/// A capsule of the toolbar row, as [role] draws it in [FloatingGlass]: glass
/// on macOS and iPadOS 26 and later, today's solid colours with the Read
/// me's soft lift elsewhere and under Reduce Transparency, and under Increase
/// Contrast solid with a 1.5 outline in the text colour.
class ChromeCapsule extends StatelessWidget {
  const ChromeCapsule({
    super.key,
    required this.child,
    this.role = CapsuleRole.group,
    this.padding = const EdgeInsets.symmetric(horizontal: 6),
  });

  final Widget child;
  final CapsuleRole role;
  final EdgeInsetsGeometry padding;

  /// A group's height in the row: 36, or 52 around a finger's 44 targets.
  static double get outer => AppPlatform.hasPointer ? 36 : 52;

  /// A tab's, a day's or a button's height inside a group: 28, or 44 for a
  /// finger.
  static double get inner => AppPlatform.hasPointer ? 28 : 44;

  /// What marks the open tab, the day shown or the open month inside a
  /// group, with [selected], or one under the pointer, with [hovered]: on
  /// glass, a lit chip (the board's inner selection) or a faint wash; solid,
  /// the control fill or the hover wash. Null for neither.
  static BoxDecoration? innerFill(
    BuildContext context, {
    required bool selected,
    required bool hovered,
  }) {
    if (!selected && !hovered) return null;
    final palette = context.palette;
    final dark = palette.brightness == Brightness.dark;
    final shape = BorderRadius.circular(inner / 2);
    if (GlassLook.of(context) != GlassLook.glass) {
      return BoxDecoration(
        color: selected ? palette.controlBackground : palette.hoverWash,
        borderRadius: shape,
      );
    }
    if (!selected) {
      return BoxDecoration(
        color: dark ? const Color(0x12FFFFFF) : const Color(0x0E000000),
        borderRadius: shape,
      );
    }
    return BoxDecoration(
      color: dark ? const Color(0x24FFFFFF) : const Color(0xE6FFFFFF),
      borderRadius: shape,
      boxShadow: dark
          ? const [
              BoxShadow(
                offset: Offset(0, 1),
                blurRadius: 3,
                color: Color(0x4D000000),
              ),
            ]
          : const [
              BoxShadow(color: Color(0x0F000000), spreadRadius: 0.5),
              BoxShadow(
                offset: Offset(0, 1),
                blurRadius: 3,
                color: Color(0x1A000000),
              ),
            ],
    );
  }

  @override
  Widget build(BuildContext context) => FloatingGlass(
    role: switch (role) {
      CapsuleRole.group => GlassRole.bar,
      CapsuleRole.raised => GlassRole.thick,
      CapsuleRole.selected => GlassRole.selected,
    },
    look: GlassLook.of(context),
    child: Container(height: outer, padding: padding, child: child),
  );
}

/// A 32 × 28 icon button inside a capsule, its hover a capsule fill; 44 × 44
/// for a finger.
class CapsuleButton extends StatefulWidget {
  const CapsuleButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.semanticLabel,
    this.selected = false,
    this.color,
  });

  final KapyIconData icon;
  final String tooltip;
  final String? semanticLabel;
  final VoidCallback? onPressed;
  final bool selected;
  final Color? color;

  static double get width => AppPlatform.hasPointer ? 32 : 44;

  @override
  State<CapsuleButton> createState() => _CapsuleButtonState();
}

class _CapsuleButtonState extends State<CapsuleButton> {
  bool _lit = false;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final onPressed = widget.onPressed;
    return Semantics(
      button: true,
      enabled: onPressed != null,
      focusable: onPressed != null,
      selected: widget.selected,
      label: widget.semanticLabel ?? widget.tooltip.split('  ').first,
      tooltip: widget.tooltip,
      excludeSemantics: true,
      onTap: onPressed,
      child: FocusableActionDetector(
        enabled: onPressed != null,
        mouseCursor: onPressed == null
            ? SystemMouseCursors.basic
            : SystemMouseCursors.click,
        onShowHoverHighlight: (lit) => setState(() => _lit = lit),
        onShowFocusHighlight: (lit) => setState(() => _lit = lit),
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) => onPressed?.call(),
          ),
        },
        child: Tooltip(
          message: widget.tooltip,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onPressed,
            child: Container(
              width: CapsuleButton.width,
              height: ChromeCapsule.inner,
              alignment: Alignment.center,
              decoration: widget.selected
                  ? BoxDecoration(
                      color: palette.tonalBackground,
                      borderRadius: BorderRadius.circular(
                        ChromeCapsule.inner / 2,
                      ),
                    )
                  : ChromeCapsule.innerFill(
                      context,
                      selected: false,
                      hovered: _lit && onPressed != null,
                    ),
              child: KapyIcon(
                widget.icon,
                size: 17,
                color: onPressed == null
                    ? palette.textTertiary
                    : widget.selected
                    ? palette.tonalForeground
                    : widget.color ?? palette.textSecondary,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The hairline between the parts of a capsule: 1 × 16.
class CapsuleDivider extends StatelessWidget {
  const CapsuleDivider({super.key});

  @override
  Widget build(BuildContext context) => Container(
    width: 1,
    height: 16,
    margin: const EdgeInsets.symmetric(horizontal: 2),
    color: context.palette.textPrimary.withValues(
      alpha: context.palette.brightness == Brightness.dark ? 0.10 : 0.08,
    ),
  );
}

/// Whether the toolbar row is folded for a page scrolled down (Final M1,
/// Scrolled): the tabs down to the open note with a count, and the date and
/// the note's actions into one capsule. Scrolling up, coming back to the
/// top, a pointer on the row, or another page unfolds it.
class RowFold extends StatefulWidget {
  const RowFold({super.key, required this.page, required this.child});

  /// The page shown; another one starts unfolded.
  final Object? page;

  /// The page and the row over it. Only the page's own scrolling folds it.
  final Widget child;

  /// How far down a page scrolls before the row folds.
  static const double after = 24;

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_RowFolded>()?.folded ?? false;

  /// [child] drawn as in a folded row, whatever the page's scrolling.
  static Widget asFolded({required Widget child}) =>
      _RowFolded(folded: true, child: child);

  /// The row tells it a pointer came onto it.
  static void pointed(BuildContext context) =>
      context.findAncestorStateOfType<_RowFoldState>()?._unfold();

  @override
  State<RowFold> createState() => _RowFoldState();
}

class _RowFoldState extends State<RowFold> {
  bool _folded = false;

  @override
  void didUpdateWidget(RowFold oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.page != oldWidget.page) _folded = false;
  }

  void _unfold() {
    if (_folded) setState(() => _folded = false);
  }

  /// Whether the reader is scrolling: a page that moves itself, as a note
  /// opening at its end does, leaves the row as it is.
  bool _byReader = false;

  bool _onScroll(ScrollNotification notification) {
    final metrics = notification.metrics;
    if (metrics.axis != Axis.vertical) return false;
    if (notification is UserScrollNotification) {
      _byReader = notification.direction != ScrollDirection.idle;
    }
    final byReader =
        _byReader ||
        notification is ScrollUpdateNotification &&
            notification.dragDetails != null;
    final folded = metrics.pixels <= RowFold.after
        ? false
        : switch (notification) {
            ScrollUpdateNotification(:final scrollDelta?)
                when byReader && scrollDelta > 0 =>
              true,
            ScrollUpdateNotification(:final scrollDelta?)
                when byReader && scrollDelta < 0 =>
              false,
            _ => _folded,
          };
    if (folded != _folded) setState(() => _folded = folded);
    return false;
  }

  @override
  Widget build(BuildContext context) =>
      NotificationListener<ScrollNotification>(
        onNotification: _onScroll,
        child: _RowFolded(folded: _folded, child: widget.child),
      );
}

class _RowFolded extends InheritedWidget {
  const _RowFolded({required this.folded, required super.child});

  final bool folded;

  @override
  bool updateShouldNotify(_RowFolded oldWidget) => folded != oldWidget.folded;
}

/// The first of [stages] forms of what [builder] builds that fits in
/// [maxWidth] beside the room [reserve] keeps for that stage, tried in turn,
/// so the row gives way one step at a time rather than scaling. The last
/// stands where none fits, clipped to the room it leaves.
///
/// It looks again when [maxWidth] or [content] changes, and
/// otherwise keeps its stage, stepping on only if that stops fitting, so
/// what the stage holds keeps its state while the page rebuilds. A click
/// still reaches what the child holds past its edges, as the open day
/// navigator overhangs it.
class FirstFit extends RenderObjectWidget {
  const FirstFit({
    super.key,
    required this.maxWidth,
    required this.stages,
    required this.builder,
    this.reserve,
    this.group,
    this.content,
  });

  final double maxWidth;
  final int stages;
  final Widget Function(BuildContext context, int stage) builder;

  /// The room to leave beside the child at [stage]; none without it.
  final double Function(int stage)? reserve;

  /// Stages that move a keyed child to another parent are in different
  /// groups: a step between groups waits for the next frame, since a key
  /// may move only once a frame. All in one group without it.
  final int Function(int stage)? group;

  /// What the stages hold: a change starts the search over.
  final Object? content;

  @override
  RenderObjectElement createElement() => _FirstFitElement(this);

  @override
  RenderFirstFit createRenderObject(BuildContext context) => RenderFirstFit();
}

class _FirstFitElement extends RenderObjectElement {
  _FirstFitElement(FirstFit super.widget);

  Element? _child;

  @override
  RenderFirstFit get renderObject => super.renderObject as RenderFirstFit;

  FirstFit get _fit => widget as FirstFit;

  @override
  void visitChildren(ElementVisitor visitor) {
    if (_child case final child?) visitor(child);
  }

  @override
  void forgetChild(Element child) {
    _child = null;
    super.forgetChild(child);
  }

  @override
  void mount(Element? parent, Object? newSlot) {
    super.mount(parent, newSlot);
    renderObject.configure(_fit, _build, again: true);
  }

  @override
  void update(FirstFit newWidget) {
    final old = _fit;
    super.update(newWidget);
    renderObject.configure(
      newWidget,
      _build,
      again:
          old.maxWidth != newWidget.maxWidth ||
          old.stages != newWidget.stages ||
          old.content != newWidget.content,
    );
  }

  @override
  void performRebuild() {
    renderObject.markNeedsBuild();
    super.performRebuild();
  }

  @override
  void unmount() {
    renderObject.forget();
    super.unmount();
  }

  void _build(int stage) => owner!.buildScope(this, () {
    _child = updateChild(_child, _fit.builder(this, stage), null);
  });

  @override
  void insertRenderObjectChild(RenderBox child, Object? slot) =>
      renderObject.child = child;

  @override
  void moveRenderObjectChild(
    RenderObject child,
    Object? oldSlot,
    Object? newSlot,
  ) {}

  @override
  void removeRenderObjectChild(RenderBox child, Object? slot) =>
      renderObject.child = null;
}

class RenderFirstFit extends RenderBox
    with RenderObjectWithChildMixin<RenderBox> {
  double _maxWidth = double.infinity;
  int _stages = 1;
  double Function(int stage)? _reserve;
  int Function(int stage)? _group;
  void Function(int stage)? _build;

  /// The stage shown, and whether the next layout looks again.
  int stage = 0;
  bool _again = true;
  bool _dirty = true;
  bool _clipped = false;

  /// The stage to take at the next frame, in another group.
  int? _next;

  /// How wide each stage came out when last laid out, to know whether one
  /// in another group would fit without building it.
  final Map<int, double> _widths = {};

  void markNeedsBuild() {
    _dirty = true;
    markNeedsLayout();
  }

  void configure(
    FirstFit widget,
    void Function(int stage) build, {
    required bool again,
  }) {
    _maxWidth = widget.maxWidth;
    _stages = widget.stages;
    _reserve = widget.reserve;
    _group = widget.group;
    _build = build;
    if (again) {
      _again = true;
      _widths.clear();
    }
    markNeedsBuild();
  }

  int _groupOf(int stage) => _group?.call(stage) ?? 0;

  void _takeNextFrame(int stage) {
    if (_next == stage) return;
    _next = stage;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (attached && _next == stage) markNeedsBuild();
    });
  }

  void forget() => _build = null;

  double _room(int stage) =>
      math.max(0, _maxWidth - (_reserve?.call(stage) ?? 0));

  @override
  void performLayout() {
    final build = _build;
    final loose = BoxConstraints(maxHeight: constraints.maxHeight);
    var at = stage.clamp(0, _stages - 1);
    if (_next case final next? when _dirty) {
      at = next;
    } else if (_again) {
      // From the first stage of the group shown, where no key moves.
      while (at > 0 && _groupOf(at - 1) == _groupOf(at)) {
        at--;
      }
    }
    _next = null;
    var dirty = _dirty || at != stage || this.child == null;
    _again = false;
    _dirty = false;
    while (true) {
      if (build != null && dirty) {
        invokeLayoutCallback<BoxConstraints>((_) => build(at));
      }
      dirty = true;
      final child = this.child;
      if (child == null) break;
      child.layout(loose, parentUsesSize: true);
      _widths[at] = child.size.width;
      if (child.size.width <= _room(at)) {
        // An earlier group's last stage that fits now comes back.
        final back = at - 1;
        if (back >= 0 && _groupOf(back) != _groupOf(at)) {
          final width = _widths[back];
          if (width == null || width <= _room(back)) _takeNextFrame(back);
        }
        break;
      }
      if (at == _stages - 1) break;
      if (_groupOf(at + 1) != _groupOf(at)) {
        _takeNextFrame(at + 1);
        break;
      }
      at++;
    }
    stage = at;
    final child = this.child;
    if (child == null) {
      size = constraints.smallest;
      _clipped = false;
      return;
    }
    final width = math.min(child.size.width, _room(at));
    _clipped = child.size.width > width;
    size = constraints.constrain(Size(width, child.size.height));
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final child = this.child;
    if (child == null) return;
    final at = Offset(size.width - child.size.width, 0);
    if (!_clipped) {
      context.paintChild(child, offset + at);
      return;
    }
    context.pushClipRect(
      needsCompositing,
      offset,
      Offset.zero & size,
      (context, offset) => context.paintChild(child, offset + at),
    );
  }

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) =>
      transform.translateByDouble(size.width - child.size.width, 0, 0, 1);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    final child = this.child;
    if (child == null) return false;
    if (_clipped && !size.contains(position)) return false;
    return result.addWithPaintOffset(
      offset: Offset(size.width - child.size.width, 0),
      position: position,
      // Past the child's own bounds too, where the day navigator overhangs.
      hitTest: (result, position) =>
          // ignore: invalid_use_of_protected_member
          child.hitTestChildren(result, position: position),
    );
  }

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    if (!hitTestChildren(result, position: position)) return false;
    result.add(BoxHitTestEntry(this, position));
    return true;
  }

  @override
  Size computeDryLayout(BoxConstraints constraints) {
    final child = this.child;
    if (child == null) return constraints.smallest;
    final natural = child.getDryLayout(
      BoxConstraints(maxHeight: constraints.maxHeight),
    );
    return constraints.constrain(
      Size(math.min(natural.width, _maxWidth), natural.height),
    );
  }

  @override
  double computeMinIntrinsicWidth(double height) => 0;

  @override
  double computeMaxIntrinsicWidth(double height) =>
      math.min(child?.getMaxIntrinsicWidth(height) ?? 0, _maxWidth);

  @override
  double computeMinIntrinsicHeight(double width) =>
      child?.getMinIntrinsicHeight(width) ?? 0;

  @override
  double computeMaxIntrinsicHeight(double width) =>
      child?.getMaxIntrinsicHeight(width) ?? 0;
}

/// Sent up as something in the row grows open or shuts: the day
/// navigator, which hangs out over what sits before it.
class GrowsOpen extends Notification {
  const GrowsOpen(this.open, {this.cover});

  final bool open;

  /// What it covers now, read each frame while it is open.
  final RenderObject? Function()? cover;
}

/// Fades out each [FadesUnder] below it that what grows open covers or
/// touches, so no half control shows at its edge, and brings it back as it
/// shuts.
class FadesUnderCover extends StatefulWidget {
  const FadesUnderCover({super.key, required this.child});

  final Widget child;

  @override
  State<FadesUnderCover> createState() => _FadesUnderCoverState();
}

class _FadesUnderCoverState extends State<FadesUnderCover> {
  final _faders = <_FadesUnderState>{};
  RenderObject? Function()? _cover;
  bool _watching = false;

  static Rect? _rect(RenderObject? box) =>
      box is RenderBox && box.attached && box.hasSize
      ? MatrixUtils.transformRect(
          box.getTransformTo(null),
          Offset.zero & box.size,
        )
      : null;

  /// What [box] covers as shown: the whole capsule holding it, if one
  /// does, less what a clipped row cuts away.
  static Rect? _shown(RenderObject? box) {
    var shown = box;
    Rect? clip;
    for (var at = box?.parent; at != null; at = at.parent) {
      if (at is _RenderHoldWidth) shown = at.child;
      if (at is RenderFirstFit && at._clipped) clip = _rect(at);
    }
    final rect = _rect(shown);
    if (rect == null || clip == null) return rect;
    return clip.overlaps(rect) ? clip.intersect(rect) : null;
  }

  void _look() {
    final cover = _shown(_cover?.call())?.inflate(_FadesUnderState.touch);
    for (final fader in _faders) {
      final mine = cover == null
          ? null
          : _rect(fader.context.findRenderObject());
      fader.hidden = mine != null && mine.overlaps(cover!);
    }
  }

  void _watch() {
    if (_watching) return;
    _watching = true;
    void frame(Duration _) {
      if (!mounted || _cover == null) {
        _watching = false;
        return;
      }
      _look();
      SchedulerBinding.instance.addPostFrameCallback(frame);
    }

    SchedulerBinding.instance.addPostFrameCallback(frame);
  }

  @override
  Widget build(BuildContext context) => NotificationListener<GrowsOpen>(
    onNotification: (note) {
      _cover = note.open ? note.cover : null;
      if (_cover == null) {
        _look();
      } else {
        _watch();
      }
      return false;
    },
    child: _FadeScope(state: this, child: widget.child),
  );
}

class _FadeScope extends InheritedWidget {
  const _FadeScope({required this.state, required super.child});

  final _FadesUnderCoverState state;

  @override
  bool updateShouldNotify(_FadeScope oldWidget) => state != oldWidget.state;
}

/// A control in the row that fades out, and takes no clicks, while what
/// grows open in a [FadesUnderCover] covers or touches it.
class FadesUnder extends StatefulWidget {
  const FadesUnder({super.key, required this.child});

  final Widget child;

  @override
  State<FadesUnder> createState() => _FadesUnderState();
}

class _FadesUnderState extends State<FadesUnder> {
  /// How near counts as touching.
  static const double touch = 2;

  _FadesUnderCoverState? _scope;
  bool _hidden = false;

  set hidden(bool value) {
    if (value != _hidden) setState(() => _hidden = value);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scope = context
        .dependOnInheritedWidgetOfExactType<_FadeScope>()
        ?.state;
    if (scope == _scope) return;
    _scope?._faders.remove(this);
    _scope = scope?.._faders.add(this);
  }

  @override
  void dispose() {
    _scope?._faders.remove(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => IgnorePointer(
    ignoring: _hidden,
    child: AnimatedOpacity(
      opacity: _hidden ? 0 : 1,
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 120),
      child: widget.child,
    ),
  );
}

/// Keeps the width [child] had shut while something inside it grows open,
/// so the growth hangs leftwards over what sits before it in the row,
/// taking the clicks there, rather than pushing it along.
class HoldsShutWidth extends StatefulWidget {
  const HoldsShutWidth({super.key, required this.child});

  final Widget child;

  @override
  State<HoldsShutWidth> createState() => _HoldsShutWidthState();
}

class _HoldsShutWidthState extends State<HoldsShutWidth> {
  bool _open = false;

  @override
  Widget build(BuildContext context) => NotificationListener<GrowsOpen>(
    onNotification: (note) {
      if (note.open != _open) setState(() => _open = note.open);
      return false;
    },
    child: _HoldWidth(open: _open, child: widget.child),
  );
}

class _HoldWidth extends SingleChildRenderObjectWidget {
  const _HoldWidth({required this.open, super.child});

  final bool open;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderHoldWidth(open);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderHoldWidth renderObject,
  ) => renderObject.open = open;
}

class _RenderHoldWidth extends RenderProxyBox {
  _RenderHoldWidth(this._open);

  bool _open;
  set open(bool value) {
    if (value == _open) return;
    _open = value;
    markNeedsLayout();
  }

  /// The width shut, held until the child has shrunk back into it.
  double? _shut;

  Offset get _at => Offset(size.width - child!.size.width, 0);

  @override
  void performLayout() {
    final child = this.child;
    if (child == null) {
      size = constraints.smallest;
      return;
    }
    child.layout(constraints.loosen(), parentUsesSize: true);
    final width = child.size.width;
    if (_open) {
      _grown = true;
    } else if (_grown && width <= (_shut ?? width)) {
      _grown = false;
    }
    final shut = !_grown || _shut == null ? width : _shut!;
    _shut = shut;
    size = constraints.constrain(
      Size(math.min(width, shut), child.size.height),
    );
  }

  /// Whether the child is open, or still shrinking back from it.
  bool _grown = false;

  @override
  Size computeDryLayout(BoxConstraints constraints) {
    final child = this.child;
    if (child == null) return constraints.smallest;
    return constraints.constrain(child.getDryLayout(constraints.loosen()));
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (child case final child?) context.paintChild(child, offset + _at);
  }

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) =>
      transform.translateByDouble(_at.dx, 0, 0, 1);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    final child = this.child;
    if (child == null) return false;
    return result.addWithPaintOffset(
      offset: _at,
      position: position,
      hitTest: (result, position) => child.hitTest(result, position: position),
    );
  }

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    if (!hitTestChildren(result, position: position)) return false;
    result.add(BoxHitTestEntry(this, position));
    return true;
  }
}
