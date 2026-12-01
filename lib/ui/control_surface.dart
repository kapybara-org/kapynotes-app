import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';

/// The app's outlined field treatment for forms and search controls.
///
/// This is deliberately opt-in. The note editor is also implemented with a
/// text field, but it is a writing surface and must never acquire form chrome.
InputDecoration kapyFieldDecoration(
  BuildContext context, {
  String? hintText,
  TextStyle? hintStyle,
  Widget? prefixIcon,
  BoxConstraints? prefixIconConstraints,
  Widget? suffixIcon,
  BoxConstraints? suffixIconConstraints,
  EdgeInsetsGeometry? contentPadding,
  Color? fillColor,
  double? borderWidth,
  double? radius,

  /// The outline at rest, for a field whose fill alone marks it out.
  Color? borderColor,

  /// Keeps the resting outline in focus, for a field that opens focused as
  /// the one place to type on its surface, where the caret marks focus.
  bool caretFocus = false,
}) {
  final palette = context.palette;
  final rest = borderColor ?? palette.controlBorder;
  final error = Theme.of(context).colorScheme.error;
  OutlineInputBorder border(Color color, {double? width}) => OutlineInputBorder(
    borderRadius: BorderRadius.circular(radius ?? AppRadii.control),
    borderSide: BorderSide(color: color, width: width ?? borderWidth ?? 1),
  );

  return InputDecoration(
    hintText: hintText,
    hintStyle: hintStyle,
    isDense: true,
    filled: true,
    fillColor: fillColor ?? palette.controlBackground,
    contentPadding:
        contentPadding ??
        EdgeInsets.symmetric(
          horizontal: 12,
          vertical: AppControlMetrics.fieldVerticalPadding,
        ),
    prefixIcon: prefixIcon,
    prefixIconConstraints: prefixIconConstraints,
    suffixIcon: suffixIcon,
    suffixIconConstraints: suffixIconConstraints,
    border: WidgetStateInputBorder.resolveWith((states) {
      final focused = states.contains(WidgetState.focused);
      if (states.contains(WidgetState.disabled)) {
        return border(
          borderColor ?? palette.controlBorder.withValues(alpha: 0.55),
        );
      }
      if (states.contains(WidgetState.error)) {
        return focused
            ? border(error, width: 1.25)
            : border(error.withValues(alpha: 0.8));
      }
      if (!focused || caretFocus) return border(rest);
      return border(palette.focusEdge.color, width: palette.focusEdge.width);
    }),
  );
}

/// A flat, rounded group for related controls.
///
/// Dialog sections and settings groups use the same quiet surface so the app
/// has one visual grammar. The one-pixel outline supplies separation without
/// adding elevation or a shadow.
class KapyControlSurface extends StatelessWidget {
  const KapyControlSurface({
    super.key,
    required this.child,
    this.padding = EdgeInsets.zero,
    this.radius = AppRadii.surface,
    this.color,
    this.borderColor,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;
  final Color? color;
  final Color? borderColor;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final content = padding == EdgeInsets.zero
        ? child
        : Padding(padding: padding, child: child);

    return Material(
      color: color ?? palette.controlBackground,
      elevation: 0,
      shadowColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(radius),
        side: BorderSide(color: borderColor ?? palette.controlBorder),
      ),
      clipBehavior: Clip.antiAlias,
      child: content,
    );
  }
}
