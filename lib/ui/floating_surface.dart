import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';

/// The look every panel that floats over the app shares — tooltips, popovers,
/// the keyword explainer — and the text context they do not otherwise have.
///
/// The text context is the important half. An entry inserted straight into
/// the root overlay is not a descendant of any route, so there is no
/// `Material` above it and therefore no `DefaultTextStyle` either. What is
/// left is Flutter's fallback: red type, underlined twice in yellow. A `Text`
/// naming only its size and colour *merges* with that rather than replacing
/// it, so the colour looked right and the underline came along — which is
/// exactly the stray double line that turned up under these panels.
///
/// With a pointer it stands on the raised surface with the one floating
/// shadow, as the menus do; on touch it is flat, with a hairline ring.
class FloatingSurface extends StatelessWidget {
  const FloatingSurface({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
    this.constraints,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final BoxConstraints? constraints;

  /// One radius for everything that floats, the menus' (Paper 1TRM-0).
  static double get radius => AppRadii.menu;

  /// The style a floating panel's text starts from.
  ///
  /// Complete rather than partial — `decoration` included — because the point
  /// is to stop inheriting the fallback rather than to sit on top of it.
  static TextStyle textStyle(BuildContext context) =>
      (Theme.of(context).textTheme.bodyMedium ?? const TextStyle()).copyWith(
        color: context.palette.textPrimary,
        decoration: TextDecoration.none,
      );

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return DefaultTextStyle(
      style: textStyle(context),
      child: Container(
        constraints: constraints,
        padding: padding,
        decoration: BoxDecoration(
          color: palette.menuBackground,
          borderRadius: BorderRadius.circular(radius),
          border: Border.fromBorderSide(palette.menuEdge),
          boxShadow: palette.menuShadow,
        ),
        child: InkLayer(child: child),
      ),
    );
  }
}
