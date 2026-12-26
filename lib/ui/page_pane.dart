import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';

/// The page the open note is written on: the window's paper beside the
/// sidebar's pane, under the toolbar row (Liquid Glass, Final M1).
///
/// In glass mode the pane has no fill: everything on it paints its own
/// translucent paper.
class PagePane extends StatelessWidget {
  const PagePane({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
    key: const ValueKey('page-pane'),
    color: context.palette.isGlass ? null : context.palette.paperColor,
    child: InkLayer(child: child),
  );
}
