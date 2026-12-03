import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';
import 'touch_sheet.dart';

/// The pill at the top of a phone sheet: 36 by 5 at the palette's 20% ink,
/// 8 down. Settings and the sheets below share it. A card has none.
class SheetPill extends StatelessWidget {
  const SheetPill({super.key});

  @override
  Widget build(BuildContext context) => inTouchCard(context)
      ? const SizedBox.shrink()
      : Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Center(
            heightFactor: 1,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: context.palette.textPrimary.withValues(alpha: 0.2),
                borderRadius: BorderRadius.circular(AppRadii.pill),
              ),
              child: const SizedBox(width: 36, height: 5),
            ),
          ),
        );
}

/// The grabber of a sheet that has no frame of its own, in a 48 high strip
/// like Material's own handle. Only a 48 by 48 box around the pill closes the
/// sheet on a tap, and it reads as a button to a screen reader. A card has
/// none.
class SheetGrabber extends StatelessWidget {
  const SheetGrabber({super.key});

  @override
  Widget build(BuildContext context) => inTouchCard(context)
      ? const SizedBox.shrink()
      : SizedBox(
          height: kMinInteractiveDimension,
          width: double.infinity,
          child: Align(
            alignment: Alignment.topCenter,
            child: Semantics(
              label: MaterialLocalizations.of(context).modalBarrierDismissLabel,
              container: true,
              button: true,
              onTap: () => Navigator.maybePop(context),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => Navigator.maybePop(context),
                child: const SizedBox.square(
                  dimension: kMinInteractiveDimension,
                  child: Align(
                    alignment: Alignment.topCenter,
                    child: SheetPill(),
                  ),
                ),
              ),
            ),
          ),
        );
}
