import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';
import 'kapy_ai/kapy_ask_bar.dart' show KapyBarGround;

/// A pane standing [inset] in from the window's edges, with [radius] corners,
/// which share the centre of a macOS 26 window's 26 corner (26 − 8 = 18):
/// the rail and the notes list on the left, Kapy AI or the calendar on the
/// right (Liquid Glass, Final M1 and M3). It casts the board's lift and a
/// half-point ring, and under Increase Contrast it is outlined. What it holds
/// paints its own window colour, so the pane only shapes and lifts it.
class WindowPane extends StatelessWidget {
  const WindowPane({super.key, required this.child});

  final Widget child;

  static const double inset = 8;
  static const double radius = 18;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final dark = palette.brightness == Brightness.dark;
    final shape = BorderRadius.circular(radius);
    // What the pane holds keeps its own nodes, so a tooltip in the rail
    // never merges into its neighbours and drops the menus they open from
    // a screen reader.
    return Semantics(
      explicitChildNodes: true,
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          borderRadius: shape,
          border: palette.increasedContrast
              ? Border.all(color: palette.textPrimary, width: 1.5)
              : null,
        ),
        child: KapyBarGround(
          color: palette.sidebarColor,
          radius: radius,
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: shape,
              color: palette.sidebarColor,
              boxShadow: [
                BoxShadow(
                  color: dark
                      ? const Color(0xB3000000)
                      : const Color(0x1A000000),
                  spreadRadius: 0.5,
                ),
                ...dark ? _darkLift : _lightLift,
              ],
            ),
            child: ClipRRect(borderRadius: shape, child: child),
          ),
        ),
      ),
    );
  }

  static const _lightLift = [
    BoxShadow(offset: Offset(0, 10), blurRadius: 28, color: Color(0x1A000000)),
    BoxShadow(offset: Offset(0, 1), blurRadius: 3, color: Color(0x0F000000)),
  ];

  static const _darkLift = [
    BoxShadow(offset: Offset(0, 12), blurRadius: 32, color: Color(0x80000000)),
    BoxShadow(offset: Offset(0, 1), blurRadius: 3, color: Color(0x66000000)),
  ];
}
