import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';

/// The grabber at the top of a sheet that has no frame of its own: 36 by 5 at
/// the palette's 20% ink and 8 down, like the Settings and Kapy AI sheets.
/// It sits in a 48 high strip, the size Material gives its own handle, so it
/// still reads as a button to a screen reader and closes the sheet on a tap.
class SheetGrabber extends StatelessWidget {
  const SheetGrabber({super.key});

  @override
  Widget build(BuildContext context) => Semantics(
    label: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    container: true,
    button: true,
    onTap: () => Navigator.maybePop(context),
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => Navigator.maybePop(context),
      child: SizedBox(
        height: kMinInteractiveDimension,
        width: double.infinity,
        child: Align(
          alignment: Alignment.topCenter,
          child: Padding(
            padding: const EdgeInsets.only(top: 8),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: context.palette.textPrimary.withValues(alpha: 0.2),
                borderRadius: BorderRadius.circular(3),
              ),
              child: const SizedBox(width: 36, height: 5),
            ),
          ),
        ),
      ),
    ),
  );
}
