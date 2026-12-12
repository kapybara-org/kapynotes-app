import 'package:flutter/rendering.dart';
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

/// [child] at its own width, or scaled down to [maxWidth] in a window too
/// narrow for the row. A click still reaches what [child] holds past its
/// edges, as the open day navigator overhangs it.
class ScaleDownTo extends SingleChildRenderObjectWidget {
  const ScaleDownTo({super.key, required this.maxWidth, required super.child});

  final double maxWidth;

  @override
  RenderScaleDownTo createRenderObject(BuildContext context) =>
      RenderScaleDownTo(maxWidth);

  @override
  void updateRenderObject(
    BuildContext context,
    RenderScaleDownTo renderObject,
  ) => renderObject.maxWidth = maxWidth;
}

class RenderScaleDownTo extends RenderProxyBox {
  RenderScaleDownTo(this._maxWidth);

  double _maxWidth;
  set maxWidth(double value) {
    if (value == _maxWidth) return;
    _maxWidth = value;
    markNeedsLayout();
  }

  double _scale = 1;

  @override
  void performLayout() {
    final child = this.child;
    if (child == null) {
      size = constraints.smallest;
      return;
    }
    child.layout(
      BoxConstraints(maxHeight: constraints.maxHeight),
      parentUsesSize: true,
    );
    final width = child.size.width;
    _scale = width > _maxWidth && width > 0 ? _maxWidth / width : 1;
    size = constraints.constrain(child.size * _scale);
  }

  Matrix4 get _transform => Matrix4.diagonal3Values(_scale, _scale, 1)
    ..setTranslationRaw(0, (size.height - child!.size.height * _scale) / 2, 0);

  @override
  void paint(PaintingContext context, Offset offset) {
    final child = this.child;
    if (child == null) return;
    if (_scale == 1) {
      context.paintChild(child, offset);
      return;
    }
    context.pushTransform(needsCompositing, offset, _transform, (context, at) {
      context.paintChild(child, at);
    });
  }

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) {
    if (_scale != 1) transform.multiply(_transform);
  }

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    final child = this.child;
    if (child == null) return false;
    final hit = result.addWithPaintTransform(
      transform: _scale == 1 ? null : _transform,
      position: position,
      // Past the child's own bounds too, where the day navigator overhangs.
      hitTest: (result, position) =>
          // ignore: invalid_use_of_protected_member
          child.hitTestChildren(result, position: position),
    );
    if (hit) result.add(BoxHitTestEntry(this, position));
    return hit;
  }
}
