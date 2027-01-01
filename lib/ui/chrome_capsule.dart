import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

import '../core/platform.dart';
import '../core/theme.dart';
import 'floating_glass.dart';
import 'glass_motion.dart';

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
///
/// It moves as glass does (glass-motion.md): when what it holds changes
/// size, the glass springs from its old shape to the new one, held at
/// [anchor], and shows what it holds only within itself as it goes. The
/// light under the pointer comes up on it, a press glows where it lands, and
/// on glass its rim lights up with the page's scrolling under it. Reduce
/// Motion changes its size at once and fades what it holds in.
class ChromeCapsule extends StatefulWidget {
  const ChromeCapsule({
    super.key,
    required this.child,
    this.role = CapsuleRole.group,
    this.padding = const EdgeInsets.symmetric(horizontal: side),
    this.anchor = Alignment.centerRight,
    this.shares,
    this.splitsFrom,
    this.room,
  });

  final Widget child;
  final CapsuleRole role;
  final EdgeInsetsGeometry padding;

  /// Where the glass keeps its place as it changes shape: the row's right
  /// end for what sits there, its left for the tabs.
  final Alignment anchor;

  /// The shape it shares with the date while the row is folded
  /// ([RowFold.split]), as the actions' capsule does.
  final CapsuleSplit? shares;

  /// The shape it comes out of as it arrives, as the date leaves the actions'
  /// capsule when the row unfolds: its glass grows out of that capsule's left
  /// end as it draws back, its right end held to it, on the morph spring,
  /// and what it holds fades in, so the two never lie over each other.
  final CapsuleSplit? splitsFrom;

  /// The most its glass may take from [anchor], where what it holds is laid
  /// out unbounded: the room its place in the row leaves before the next
  /// capsule. Glass still drawing in as that room narrows is held to its
  /// edge, as the tabs are to the actions' capsule while a pane opens, so it
  /// never lies under the next one. Its constraints' width otherwise.
  final double? room;

  /// From its glass's ends to what it holds, unless [padding] says other.
  static const double side = 6;

  /// A group's height in the row: 36, or 52 around a finger's 44 targets.
  static double get outer => AppPlatform.hasPointer ? 36 : 52;

  /// A tab's, a day's or a button's height inside a group: 28, or 44 for a
  /// finger.
  static double get inner => AppPlatform.hasPointer ? 28 : 44;

  /// What marks the open tab, the day shown or the open month inside a
  /// group, with [selected], or one under the pointer, with [hovered]: on
  /// glass, a wash of the ink (7% in light, so it shows on white glass, as
  /// a lit chip would not; a lit chip in dark), or a fainter wash under the
  /// pointer; solid, the control fill or the hover wash. Null for neither.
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
        color: dark ? const Color(0x12FFFFFF) : const Color(0x0A000000),
        borderRadius: shape,
      );
    }
    if (!dark) {
      return BoxDecoration(color: const Color(0x12000000), borderRadius: shape);
    }
    return BoxDecoration(
      color: const Color(0x24FFFFFF),
      borderRadius: shape,
      boxShadow: const [
        BoxShadow(
          offset: Offset(0, 1),
          blurRadius: 3,
          color: Color(0x4D000000),
        ),
      ],
    );
  }

  @override
  State<ChromeCapsule> createState() => _ChromeCapsuleState();
}

class _ChromeCapsuleState extends State<ChromeCapsule>
    with TickerProviderStateMixin {
  final _light = _CapsuleLightState();
  late final _springs = GlassSpringTicker(this, (_) => _light.changed())
    ..springs.addAll([_light.hover, _light.press]);

  void _point(Offset at, {double? hover, double? press}) {
    _light.at = at;
    if (hover != null) _light.hover.target = hover;
    if (press != null) _light.press.target = press;
    _springs.wake();
    _light.changed();
  }

  @override
  void dispose() {
    _springs.dispose();
    _light.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final look = GlassLook.of(context);
    final still = GlassMotion.still(context);
    final scroll = still ? null : GlassScroll.of(context);
    final palette = context.palette;
    // Over what the capsule holds only, so its gaps still drag the window.
    return MouseRegion(
      hitTestBehavior: HitTestBehavior.deferToChild,
      onHover: (event) => _point(event.localPosition, hover: 1),
      onExit: (event) => _point(event.localPosition, hover: 0, press: 0),
      child: Listener(
        onPointerDown: (event) {
          _light.touch = event.kind == PointerDeviceKind.touch;
          _point(event.localPosition, press: 1);
        },
        onPointerUp: (event) => _point(event.localPosition, press: 0),
        onPointerCancel: (event) => _point(event.localPosition, press: 0),
        child: _GlassMorph(
          vsync: this,
          still: still,
          anchor: widget.anchor,
          shares: widget.shares,
          splitsFrom: widget.splitsFrom,
          room: widget.room,
          scroll: scroll,
          light: still ? null : _light,
          glass: FloatingGlass(
            role: switch (widget.role) {
              CapsuleRole.group => GlassRole.bar,
              CapsuleRole.raised => GlassRole.thick,
              CapsuleRole.selected => GlassRole.selected,
            },
            look: look,
            child: CustomPaint(
              painter: _CapsuleLight(
                state: _light,
                scroll: look == GlassLook.glass ? scroll : null,
                glass: look == GlassLook.glass,
                dark: palette.brightness == Brightness.dark,
              ),
              child: const SizedBox.expand(),
            ),
          ),
          content: Container(
            height: ChromeCapsule.outer,
            padding: widget.padding,
            child: widget.child,
          ),
        ),
      ),
    );
  }
}

/// Where the pointer is on a capsule, and how far its hover and press have
/// come up, for the light it puts on the glass.
class _CapsuleLightState extends ChangeNotifier {
  Offset? at;

  /// Whether a finger presses, rather than a mouse: the whole capsule
  /// swells under it, as the phone's bar does.
  bool touch = false;
  final hover = GlassSpring(GlassMotion.press);
  final press = GlassSpring(GlassMotion.press);

  void changed() => notifyListeners();
}

/// The light on a capsule's glass: a soft glow round the pointer, brighter
/// while it presses, and on glass the rim's light with the page's scrolling.
class _CapsuleLight extends CustomPainter {
  _CapsuleLight({
    required this.state,
    required this.scroll,
    required this.glass,
    required this.dark,
  }) : super(repaint: Listenable.merge([state, ?scroll]));

  final _CapsuleLightState state;
  final ValueListenable<GlassScrollState>? scroll;
  final bool glass;
  final bool dark;

  /// The glow's strength under a pointer resting on the glass, and under a
  /// press: glass-motion.md's press glow, with a quieter hover for a mouse.
  double get _hoverAlpha =>
      glass ? (dark ? 0.07 : 0.16) : (dark ? 0.03 : 0.025);
  double get _pressAlpha => glass ? (dark ? 0.22 : 0.40) : (dark ? 0.06 : 0.05);

  @override
  void paint(Canvas canvas, Size size) {
    final shape = RRect.fromRectAndRadius(
      Offset.zero & size,
      Radius.circular(size.shortestSide / 2),
    );
    final glow =
        _hoverAlpha * state.hover.value.clamp(0.0, 1.0) +
        _pressAlpha * state.press.value.clamp(0.0, 1.0);
    if (state.at case final at? when glow > 0.002) {
      final ink = glass || dark ? Colors.white : Colors.black;
      canvas.drawRRect(
        shape,
        Paint()
          ..shader =
              RadialGradient(
                colors: [
                  ink.withValues(alpha: glow),
                  ink.withValues(alpha: 0),
                ],
              ).createShader(
                Rect.fromCircle(center: at, radius: size.height * 1.3),
              ),
      );
    }
    final sheen = scroll?.value;
    if (sheen != null && sheen.sheen > 0.002) {
      final peak = (dark ? 0.45 : 0.95) * sheen.sheen;
      final band = sheen.sheenAt;
      canvas.save();
      canvas.clipRect(Rect.fromLTWH(0, 0, size.width, size.height / 2));
      canvas.drawRRect(
        shape.deflate(0.75),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5
          ..shader = LinearGradient(
            colors: [
              Colors.white.withValues(alpha: 0),
              Colors.white.withValues(alpha: peak),
              Colors.white.withValues(alpha: 0),
            ],
            stops: [
              (band - 0.35).clamp(0.0, 1.0),
              band.clamp(0.0, 1.0),
              (band + 0.35).clamp(0.0, 1.0),
            ],
          ).createShader(Offset.zero & size),
      );
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_CapsuleLight old) =>
      old.state != state ||
      old.scroll != scroll ||
      old.glass != glass ||
      old.dark != dark;
}

enum _MorphPart { glass, content }

/// [content] over [glass], the glass springing to [content]'s size held at
/// [anchor] whenever that changes, and [content] shown only within it until
/// it settles. On a fast fling under it, the whole capsule stretches a
/// touch from its top. With [still], sizes change at once and [content]
/// fades in instead.
class _GlassMorph
    extends SlottedMultiChildRenderObjectWidget<_MorphPart, RenderBox> {
  const _GlassMorph({
    required this.vsync,
    required this.still,
    required this.anchor,
    required this.shares,
    required this.splitsFrom,
    required this.room,
    required this.scroll,
    required this.light,
    required this.glass,
    required this.content,
  });

  final TickerProvider vsync;
  final bool still;
  final Alignment anchor;
  final CapsuleSplit? shares;
  final CapsuleSplit? splitsFrom;
  final double? room;
  final ValueListenable<GlassScrollState>? scroll;
  final _CapsuleLightState? light;
  final Widget glass;
  final Widget content;

  @override
  Iterable<_MorphPart> get slots => _MorphPart.values;

  @override
  Widget childForSlot(_MorphPart slot) => switch (slot) {
    _MorphPart.glass => _GlassBody(child: glass),
    _MorphPart.content => content,
  };

  @override
  _RenderGlassMorph createRenderObject(BuildContext context) =>
      _RenderGlassMorph(vsync: vsync)
        ..still = still
        ..anchor = anchor
        ..shares = shares
        ..splitsFrom = splitsFrom
        ..room = room
        ..scroll = scroll
        ..light = light;

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderGlassMorph renderObject,
  ) => renderObject
    ..still = still
    ..anchor = anchor
    ..shares = shares
    ..splitsFrom = splitsFrom
    ..room = room
    ..scroll = scroll
    ..light = light;
}

class _RenderGlassMorph extends RenderBox
    with SlottedContainerRenderObjectMixin<_MorphPart, RenderBox> {
  _RenderGlassMorph({required TickerProvider vsync}) {
    _springs = GlassSpringTicker(vsync, _tick)
      ..springs.addAll([_width, _height])
      ..keepAwake = () => _fade < 1 || _splitting != null;
  }

  late final GlassSpringTicker _springs;
  final _width = GlassSpring(GlassMotion.morph, epsilon: 0.05);
  final _height = GlassSpring(GlassMotion.morph, epsilon: 0.05);

  /// Whether the capsule has just come: it takes its size at once.
  bool _settling = true;

  /// Reduce Motion's fade of what the capsule holds, 0 to 1 over
  /// [GlassMotion.fade].
  double _fade = 1;

  bool still = false;

  Alignment _anchor = Alignment.centerRight;
  set anchor(Alignment value) {
    if (value == _anchor) return;
    _anchor = value;
    markNeedsPaint();
  }

  CapsuleSplit? _shares;
  set shares(CapsuleSplit? value) {
    if (value == _shares) return;
    if (attached && _shares?._source == this) _shares?._source = null;
    _shares = value;
    if (attached) _shares?._source = this;
  }

  /// What it comes out of when it arrives ([ChromeCapsule.splitsFrom]).
  CapsuleSplit? splitsFrom;

  /// What it is still coming out of: until it has its size and that has
  /// drawn back, its right end is held to that one's left end.
  CapsuleSplit? _splitting;

  /// How far the capsule it comes out of has still to draw back.
  double get _drawingBack {
    final source = _splitting?._source;
    if (source == null) return 0;
    return math.max(0, source._width.value - source._width.target);
  }

  /// Where the glass is drawn now, within a capsule of [size].
  Rect _glassIn(Size size) {
    final bounds = Offset.zero & size;
    // Never past the room it is given, so glass drawing in after that room
    // has gone is held to its edge rather than lying under what is next.
    if (_splitting == null) {
      // Reaching left only while something is still coming out of this one.
      // A glass drawing back after the day has left for the row's start
      // stays in its place, so it never lies under the tabs.
      final reaching = _shares != null && _shares!._out > 0;
      final limit = reaching ? _room : math.min(_room, size.width);
      return _anchor.inscribe(
        Size(math.min(shown.width, limit), shown.height),
        bounds,
      );
    }
    final right = math.max(0.0, size.width - _drawingBack);
    final left = math.max(0.0, right - shown.width);
    final top = (size.height - shown.height) / 2;
    return Rect.fromLTRB(left, top, right, top + shown.height);
  }

  ValueListenable<GlassScrollState>? _scroll;
  set scroll(ValueListenable<GlassScrollState>? value) {
    if (value == _scroll) return;
    if (attached) _scroll?.removeListener(_scrolled);
    _scroll = value;
    if (attached) _scroll?.addListener(_scrolled);
    markNeedsPaint();
  }

  _CapsuleLightState? _light;
  set light(_CapsuleLightState? value) {
    if (value == _light) return;
    if (attached) _light?.removeListener(_pressed);
    _light = value;
    if (attached) _light?.addListener(_pressed);
    markNeedsPaint();
  }

  /// How far a finger's press has swollen the capsule, 0 to 1.
  double _press = 0;
  void _pressed() {
    final light = _light!;
    final press = light.touch ? light.press.value : 0.0;
    if (press == _press) return;
    _press = press;
    markNeedsPaint();
  }

  double _stretch = 0;
  void _scrolled() {
    final stretch = _scroll?.value.stretch ?? 0;
    if ((stretch - _stretch).abs() < 0.0005) return;
    _stretch = stretch;
    markNeedsPaint();
  }

  RenderBox? get _glass => childForSlot(_MorphPart.glass);
  RenderBox? get _content => childForSlot(_MorphPart.content);

  /// The glass's size as it is drawn now.
  Size get shown => Size(_width.value, _height.value);

  /// [split] is what this capsule is coming out of, or null once it has.
  void _comeOutOf(CapsuleSplit? split) {
    if (split == _splitting) return;
    final was = _splitting;
    if (was != null && was._out > 0) {
      was._out--;
      was._source?._glass?.markNeedsLayout();
    }
    _splitting = split;
    if (split == null) return;
    split._out++;
    split._source?._glass?.markNeedsLayout();
  }

  void _tick(double seconds) {
    if (_splitting != null && _width.settled && _drawingBack == 0) {
      _comeOutOf(null);
    }
    if (_fade < 1) {
      _fade = math.min(
        1,
        _fade + seconds / (GlassMotion.fade.inMicroseconds / 1e6),
      );
    }
    _glass?.markNeedsLayout();
    markNeedsPaint();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _scroll?.addListener(_scrolled);
    _light?.addListener(_pressed);
    _shares?._source = this;
    _comeOutOf(splitsFrom);
    if (_splitting != null) {
      _settling = false;
      _width.snap(0);
      _height.snap(0);
    } else {
      _settling = true;
      GlassMotion.afterFirstFrames(() => _settling = false);
    }
    if (_width.value != _width.target || _height.value != _height.target) {
      _springs.wake();
    }
  }

  @override
  void detach() {
    if (_shares?._source == this) _shares?._source = null;
    _comeOutOf(null);
    _scroll?.removeListener(_scrolled);
    _light?.removeListener(_pressed);
    _springs.stop();
    super.detach();
  }

  @override
  void dispose() {
    _springs.dispose();
    super.dispose();
  }

  /// The most it may be drawn wide ([ChromeCapsule.room]).
  double? _roomGiven;
  set room(double? value) {
    if (value == _roomGiven) return;
    _roomGiven = value;
    markNeedsLayout();
  }

  /// The widest it may be drawn: [room], or the room its constraints give.
  double _room = double.infinity;

  @override
  void performLayout() {
    _room = math.min(constraints.maxWidth, _roomGiven ?? double.infinity);
    final content = _content!;
    content.layout(constraints, parentUsesSize: true);
    size = content.size;
    if (_settling) {
      _width.snap(size.width);
      _height.snap(size.height);
    } else if (size.width != _width.target || size.height != _height.target) {
      if (still) {
        final changed =
            (size.width - _width.value).abs() > 1 ||
            (size.height - _height.value).abs() > 1;
        _width.snap(size.width);
        _height.snap(size.height);
        _comeOutOf(null);
        if (changed) {
          _fade = 0;
          _springs.wake();
        }
      } else {
        if (_splitting != null && _height.value == 0) {
          _height.snap(size.height);
          _fade = 0;
        }
        _width.target = size.width;
        _height.target = size.height;
        _springs.wake();
      }
    }
    _glass!.layout(BoxConstraints.tight(size));
  }

  @override
  Size computeDryLayout(BoxConstraints constraints) =>
      _content?.getDryLayout(constraints) ?? constraints.smallest;

  @override
  double computeMinIntrinsicWidth(double height) =>
      _content?.getMinIntrinsicWidth(height) ?? 0;

  @override
  double computeMaxIntrinsicWidth(double height) =>
      _content?.getMaxIntrinsicWidth(height) ?? 0;

  @override
  double computeMinIntrinsicHeight(double width) =>
      _content?.getMinIntrinsicHeight(width) ?? 0;

  @override
  double computeMaxIntrinsicHeight(double width) =>
      _content?.getMaxIntrinsicHeight(width) ?? 0;

  @override
  double? computeDistanceToActualBaseline(TextBaseline baseline) =>
      _content?.getDistanceToActualBaseline(baseline);

  /// A finger's press swells it by up to 0.04 about the finger, and a fast
  /// fling stretches it, both hanging from its top edge, the window's side,
  /// as the phone's bar stands on its foot. Null at rest.
  Matrix4? get _swell {
    final swell = 0.04 * _press;
    if (_stretch <= 0.001 && swell <= 0.0005) return null;
    final x = (1 - 0.015 * _stretch) * (1 + swell);
    final y = (1 + 0.05 * _stretch) * (1 + swell);
    final pivot = swell > 0.0005
        ? _light?.at?.dx ?? size.width / 2
        : size.width / 2;
    return Matrix4.identity()
      ..translateByDouble(pivot, 0, 0, 1)
      ..scaleByDouble(x, y, 1, 1)
      ..translateByDouble(-pivot, 0, 0, 1);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (_swell case final swell?) {
      context.pushTransform(needsCompositing, offset, swell, _paintParts);
    } else {
      _paintParts(context, offset);
    }
  }

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) {
    if (_swell case final swell?) transform.multiply(swell);
    if (child == _content) transform.translateByDouble(-_drawingBack, 0, 0, 1);
  }

  void _paintParts(PaintingContext context, Offset offset) {
    context.paintChild(_glass!, offset);
    final content = _content!;
    final glass = _glassIn(size);
    // Coming out of another capsule, what it holds rides on the glass's
    // right end, so its last mark comes first.
    final at = Offset(-_drawingBack, 0);
    void paintContent(PaintingContext context, Offset offset) {
      if (_fade < 1) {
        context.pushOpacity(
          offset,
          (Curves.easeOut.transform(_fade) * 255).round(),
          (context, offset) => context.paintChild(content, offset + at),
        );
      } else {
        context.paintChild(content, offset + at);
      }
    }

    // Within the glass's round ends, as the glass itself clips what it
    // holds, at rest and as it moves.
    context.pushClipRRect(
      needsCompositing,
      offset,
      Offset.zero & size,
      RRect.fromRectAndRadius(glass, Radius.circular(glass.shortestSide / 2)),
      paintContent,
    );
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    final content = _content;
    if (content == null) return false;
    return result.addWithPaintTransform(
      transform: _swell,
      position: position,
      hitTest: (result, position) => result.addWithPaintOffset(
        offset: Offset(-_drawingBack, 0),
        position: position,
        hitTest: (result, position) =>
            content.hitTest(result, position: position),
      ),
    );
  }
}

/// The glass of a [_GlassMorph], as big as its capsule but drawn at the
/// glass's own [_RenderGlassMorph.shown] size, held at its anchor; laid out
/// again alone on each step of the springs.
class _GlassBody extends SingleChildRenderObjectWidget {
  const _GlassBody({super.child});

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderGlassBody();
}

class _RenderGlassBody extends RenderProxyBox {
  _RenderGlassMorph get _morph => parent! as _RenderGlassMorph;

  Offset _at = Offset.zero;

  @override
  bool get sizedByParent => true;

  @override
  Size computeDryLayout(BoxConstraints constraints) => constraints.biggest;

  @override
  void performLayout() {
    final child = this.child;
    if (child == null) return;
    final glass = _morph._glassIn(size);
    child.layout(BoxConstraints.tight(glass.size));
    _at = glass.topLeft;
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    // Nothing yet of a capsule only starting to come out of another.
    if (child case final child? when child.size.width >= 1) {
      context.paintChild(child, offset + _at);
    }
  }

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) =>
      transform.translateByDouble(_at.dx, _at.dy, 0, 1);

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) => false;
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
    this.prominent = false,
  });

  final KapyIconData icon;
  final String tooltip;
  final String? semanticLabel;
  final VoidCallback? onPressed;
  final bool selected;
  final Color? color;

  /// The screen's one main action, as New: the colour on a round fill
  /// behind a white icon rather than on the icon (Liquid Glass's colour
  /// rule). A fill on the group's glass, never a glass of its own.
  final bool prominent;

  static double get width => AppPlatform.hasPointer ? 32 : 44;

  @override
  State<CapsuleButton> createState() => _CapsuleButtonState();
}

class _CapsuleButtonState extends State<CapsuleButton>
    with SingleTickerProviderStateMixin {
  bool _lit = false;

  /// A press swells it about its centre and springs back on release.
  final _press = GlassSpring(GlassMotion.press);
  late final _springs = GlassSpringTicker(this, (_) => setState(() {}))
    ..springs.add(_press);

  void _pressed(bool down) {
    _press.target = down ? 1 : 0;
    _springs.wake();
  }

  @override
  void dispose() {
    _springs.dispose();
    super.dispose();
  }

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
          child: Listener(
            onPointerDown: onPressed == null ? null : (_) => _pressed(true),
            onPointerUp: (_) => _pressed(false),
            onPointerCancel: (_) => _pressed(false),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onPressed,
              child: Transform.scale(
                scale: GlassMotion.still(context)
                    ? 1
                    : 1 + GlassMotion.buttonSwell * _press.value,
                child: widget.prominent
                    ? _prominent(palette, lit: _lit && onPressed != null)
                    : Container(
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
        ),
      ),
    );
  }

  /// [CapsuleButton.prominent]'s round fill, darker under the pointer.
  Widget _prominent(CalcPalette palette, {required bool lit}) {
    final enabled = widget.onPressed != null;
    final fill = enabled ? palette.accentFill : palette.controlBackground;
    return SizedBox(
      width: CapsuleButton.width,
      height: ChromeCapsule.inner,
      child: Center(
        child: Container(
          width: ChromeCapsule.inner,
          height: ChromeCapsule.inner,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: lit ? Color.alphaBlend(const Color(0x1F000000), fill) : fill,
          ),
          child: KapyIcon(
            widget.icon,
            size: 17,
            color: enabled ? palette.onAccent : palette.textTertiary,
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

/// The one shape the date and the actions' capsule make while the row is
/// folded, which the date's capsule comes out of as it unfolds
/// ([ChromeCapsule.shares], [ChromeCapsule.splitsFrom]).
class CapsuleSplit {
  _RenderGlassMorph? _source;

  /// How many capsules are still coming out of [_source]. While one is, the
  /// source's glass may reach left of its place, so the one coming out can
  /// hold its right end to that left end. Otherwise the glass stays in its
  /// place, and a capsule drawing back never lies under what is next.
  int _out = 0;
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

  /// The shape the date and the actions' capsule share while it is folded.
  static CapsuleSplit? split(BuildContext context) =>
      context.getInheritedWidgetOfExactType<_RowFolded>()?.split;

  /// [child] drawn as in a folded row, whatever the page's scrolling, or,
  /// with [folded] false, as the row is.
  static Widget asFolded({bool folded = true, required Widget child}) =>
      _RowFolded(folded: folded, child: child);

  /// The row tells it a pointer came onto it.
  static void pointed(BuildContext context) =>
      context.findAncestorStateOfType<_RowFoldState>()?._unfold();

  @override
  State<RowFold> createState() => _RowFoldState();
}

class _RowFoldState extends State<RowFold> {
  bool _folded = false;
  final _split = CapsuleSplit();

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
        // The row's glass reacts to the same scrolling (glass-motion.md).
        child: _RowFolded(
          folded: _folded,
          split: _split,
          child: GlassScroll(child: widget.child),
        ),
      );
}

class _RowFolded extends InheritedWidget {
  const _RowFolded({required this.folded, this.split, required super.child});

  final bool folded;
  final CapsuleSplit? split;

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
    this.stagesWhileGrown,
  });

  final double maxWidth;
  final int stages;

  /// How many of the stages it steps through while what it holds is grown
  /// open: past them it hangs out over the row as it is, rather than give
  /// up more for what is only open for now. All of them without it.
  final int? stagesWhileGrown;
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
    renderObject.configure(_fit, _build, again: true, measured: false);
  }

  @override
  void update(FirstFit newWidget) {
    final old = _fit;
    super.update(newWidget);
    final changed =
        old.stages != newWidget.stages || old.content != newWidget.content;
    renderObject.configure(
      newWidget,
      _build,
      again: changed || old.maxWidth != newWidget.maxWidth,
      measured: !changed,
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
    _child = updateChild(
      _child,
      NotificationListener<GrowsOpen>(
        onNotification: (note) {
          renderObject.grown = note.open ? note.cover : null;
          return false;
        },
        child: _fit.builder(this, stage),
      ),
      null,
    );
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
  int? _stagesWhileGrown;
  void Function(int stage)? _build;

  /// The stage shown, and whether the next layout looks again.
  int stage = 0;
  bool _again = true;
  bool _dirty = true;
  bool _clipped = false;

  /// What it holds that is grown open, as the day navigator in a row short
  /// of room: while it is there, it hangs out over the row, so the clip
  /// lets it be.
  RenderObject? Function()? _grown;
  set grown(RenderObject? Function()? value) {
    if (value == _grown) return;
    _grown = value;
    markNeedsPaint();
  }

  bool get _isGrown => _grown?.call()?.attached == true;

  bool get _clips => _clipped && !_isGrown;

  /// The stage to take at the next frame, in another group.
  int? _next;

  /// How wide each stage came out when last laid out, to know whether one
  /// in another group would fit without building it. Kept while only the
  /// room changes, so a row narrowing or widening a frame at a time steps
  /// one way, never back and forth.
  final Map<int, double> _widths = {};

  void markNeedsBuild() {
    _dirty = true;
    markNeedsLayout();
  }

  void configure(
    FirstFit widget,
    void Function(int stage) build, {
    required bool again,
    required bool measured,
  }) {
    _maxWidth = widget.maxWidth;
    _stages = widget.stages;
    _reserve = widget.reserve;
    _group = widget.group;
    _stagesWhileGrown = widget.stagesWhileGrown;
    _build = build;
    if (again) _again = true;
    if (!measured) _widths.clear();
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
    final last =
        switch (_stagesWhileGrown) {
          final grown? when _isGrown => math.min(_stages, grown),
          _ => _stages,
        } -
        1;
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
      if (at >= last) break;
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
    if (!_clips) {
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
  Rect? describeApproximatePaintClip(RenderObject child) =>
      _clips ? Offset.zero & size : null;

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    final child = this.child;
    if (child == null) return false;
    if (_clips && !size.contains(position)) return false;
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

/// The start of the toolbar row, which what grows open leftwards in it, the
/// day navigator, never reaches past: past it lie the rail and the list
/// beside the page, which would take its clicks.
class RowStart extends StatelessWidget {
  const RowStart({super.key, required this.child});

  final Widget child;

  /// How far [box]'s right edge is from the start of the row [context] is
  /// in; null outside one.
  static double? toRightOf(BuildContext context, RenderBox box) {
    final start = context
        .getInheritedWidgetOfExactType<_RowStartScope>()
        ?.start
        .findRenderObject();
    if (start is! RenderBox || !start.attached) return null;
    if (!box.attached || !box.hasSize) return null;
    return box.localToGlobal(Offset(box.size.width, 0), ancestor: start).dx;
  }

  /// How far [box]'s left edge is from the end of the row [context] is in,
  /// or from its [RowEnd] where it has one, less a gap, for what grows open
  /// rightwards from the row's start; null outside one.
  static double? toEndFrom(BuildContext context, RenderBox box) {
    final scope = context.getInheritedWidgetOfExactType<_RowStartScope>();
    final start = scope?.start.findRenderObject();
    if (start is! RenderBox || !start.attached || !start.hasSize) return null;
    if (!box.attached || !box.hasSize) return null;
    var end = start.size.width;
    void look(Element element) {
      if (element.widget is RowEnd) {
        final at = element.findRenderObject();
        if (at is RenderBox && at.attached && at.hasSize) {
          end = math.min(
            end,
            at.localToGlobal(Offset.zero, ancestor: start).dx - 8,
          );
        }
        return;
      }
      element.visitChildElements(look);
    }

    (scope!.start as Element).visitChildElements(look);
    return end - box.localToGlobal(Offset.zero, ancestor: start).dx;
  }

  /// The width of the row [context] is in, to its end; null outside one.
  static double? widthOf(BuildContext context) {
    final start = context
        .getInheritedWidgetOfExactType<_RowStartScope>()
        ?.start
        .findRenderObject();
    return start is RenderBox && start.attached && start.hasSize
        ? start.size.width
        : null;
  }

  @override
  Widget build(BuildContext context) =>
      _RowStartScope(start: context, child: child);
}

/// The row's right end, which what grows open rightwards from the row's
/// start stops short of, as it would otherwise lie under its capsule.
class RowEnd extends StatelessWidget {
  const RowEnd({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => child;
}

class _RowStartScope extends InheritedWidget {
  const _RowStartScope({required this.start, required super.child});

  final BuildContext start;

  @override
  bool updateShouldNotify(_RowStartScope oldWidget) => start != oldWidget.start;
}

/// Sent up as something in the row grows open or shuts: the day
/// navigator, which hangs out over what sits before it.
class GrowsOpen extends Notification {
  const GrowsOpen(this.open, {this.cover, this.rightwards = false});

  final bool open;

  /// What it covers now, read each frame while it is open.
  final RenderObject? Function()? cover;

  /// Whether it grows rightwards from the row's start, over what follows
  /// it, rather than leftwards from its right edge.
  final bool rightwards;

  /// Where [cover] shows on screen: the whole capsule holding it, less what
  /// a clipped row cuts away.
  static Rect? shown(RenderObject? cover) =>
      _FadesUnderCoverState._shown(cover);
}

/// A capsule the day navigator in it can take, open and short of room
/// before it in a folded row: [builder] builds its row, told whether it is
/// taken, so what else it holds steps out in place beneath the navigator
/// ([StepsOut]) and comes back as it is given back.
class GivesCapsule extends StatefulWidget {
  const GivesCapsule({super.key, required this.builder});

  final Widget Function(BuildContext context, bool taken) builder;

  /// Takes the capsule [context] is in, and returns what gives it back;
  /// null outside one.
  static VoidCallback? take(BuildContext context) =>
      context.getInheritedWidgetOfExactType<_GivesScope>()?.state._take();

  @override
  State<GivesCapsule> createState() => _GivesCapsuleState();
}

class _GivesCapsuleState extends State<GivesCapsule> {
  bool _taken = false;

  VoidCallback _take() {
    _set(true);
    return () => _set(false);
  }

  void _set(bool taken) {
    if (!mounted || taken == _taken) return;
    // Given back as the navigator goes, while the tree is being finished.
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      SchedulerBinding.instance.addPostFrameCallback((_) => _set(taken));
      return;
    }
    setState(() => _taken = taken);
  }

  @override
  Widget build(BuildContext context) =>
      _GivesScope(state: this, child: widget.builder(context, _taken));
}

class _GivesScope extends InheritedWidget {
  const _GivesScope({required this.state, required super.child});

  final _GivesCapsuleState state;

  @override
  bool updateShouldNotify(_GivesScope oldWidget) => false;
}

/// One of a [GivesCapsule]'s controls: while [out], faded and taking no
/// clicks, where it stands, so nothing in the row moves.
class StepsOut extends StatelessWidget {
  const StepsOut({super.key, required this.out, required this.child});

  final bool out;
  final Widget child;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    ignoring: out,
    child: ExcludeSemantics(
      excluding: out,
      child: AnimatedOpacity(
        opacity: out ? 0 : 1,
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 120),
        child: child,
      ),
    ),
  );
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
      if (at is RenderFirstFit && at._clips) clip = _rect(at);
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
