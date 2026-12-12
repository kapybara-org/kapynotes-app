import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';

/// What a capsule in the window's toolbar row is (Liquid Glass, Final M1).
enum CapsuleRole {
  /// A group at rest in the row: the tabs, the date, the note's actions.
  group,

  /// What grows out of the row over the page: the date's navigator.
  raised,

  /// The open tab, or the day shown, inside a group.
  selected,
}

/// A capsule of the toolbar row, as [role] draws it: in today's solid
/// colours with the Read me's soft lift, and under Increase Contrast with a
/// 1.5 outline in the text colour.
class ChromeCapsule extends StatelessWidget {
  const ChromeCapsule({
    super.key,
    required this.child,
    this.role = CapsuleRole.group,
    this.padding = const EdgeInsets.symmetric(horizontal: 6),
    this.height = height36,
  });

  final Widget child;
  final CapsuleRole role;
  final EdgeInsetsGeometry padding;
  final double height;

  /// A group's height in the row.
  static const double height36 = 36;

  /// A tab's, a day's or a button's height inside a group.
  static const double inner = 28;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final dark = palette.brightness == Brightness.dark;
    final shape = BorderRadius.circular(height / 2);
    final lifted = role != CapsuleRole.selected;
    return Container(
      height: height,
      padding: padding,
      decoration: BoxDecoration(
        borderRadius: shape,
        color: role == CapsuleRole.selected
            ? palette.controlBackground
            : palette.cardBackground,
        border: palette.increasedContrast && lifted
            ? Border.all(color: palette.textPrimary, width: 1.5)
            : null,
        boxShadow: lifted
            ? [
                BoxShadow(
                  color: dark
                      ? const Color(0xB3000000)
                      : const Color(0x1A000000),
                  spreadRadius: 0.5,
                ),
                ...dark ? _darkLift : _lightLift,
              ]
            : null,
      ),
      child: child,
    );
  }

  static const _lightLift = [
    BoxShadow(offset: Offset(0, 8), blurRadius: 24, color: Color(0x1F000000)),
  ];

  static const _darkLift = [
    BoxShadow(offset: Offset(0, 12), blurRadius: 32, color: Color(0x80000000)),
    BoxShadow(offset: Offset(0, 1), blurRadius: 3, color: Color(0x66000000)),
  ];
}

/// A 32 × 28 icon button inside a capsule, its hover a capsule fill.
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

  static const double width = 32;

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
      selected: widget.selected,
      label: widget.semanticLabel ?? widget.tooltip.split('  ').first,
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
              decoration: BoxDecoration(
                color: widget.selected
                    ? palette.tonalBackground
                    : _lit && onPressed != null
                    ? palette.hoverWash
                    : null,
                borderRadius: BorderRadius.circular(ChromeCapsule.inner / 2),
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
