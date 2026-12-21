import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';

/// What the page toolbar says in place of Saved while the open note has
/// pictures that didn't load: the note is saved and syncs, but those pictures
/// are still only the addresses they were pasted from. Pressing it shows the
/// first of them.
class UnloadedPicturesStatus extends StatelessWidget {
  const UnloadedPicturesStatus({
    super.key,
    required this.count,
    required this.onPressed,
  });

  final int count;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    Color tint(double alpha) => palette.clay.withValues(alpha: alpha);
    return FilledButton(
      onPressed: onPressed,
      style: ButtonStyle(
        minimumSize: WidgetStatePropertyAll(
          Size(0, AppControlMetrics.tonalButtonHeight),
        ),
        shape: const WidgetStatePropertyAll(
          RoundedRectangleBorder(
            borderRadius: BorderRadius.all(Radius.circular(AppRadii.control)),
          ),
        ),
        padding: const WidgetStatePropertyAll(
          EdgeInsets.symmetric(horizontal: 10),
        ),
        backgroundColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.pressed)) {
            return tint(KapyTheme.tintChip);
          }
          if (states.contains(WidgetState.hovered)) {
            return tint(KapyTheme.tintPressed);
          }
          return tint(KapyTheme.tintHover);
        }),
        foregroundColor: WidgetStatePropertyAll(palette.clayText),
        textStyle: WidgetStatePropertyAll(
          Theme.of(context).textTheme.labelLarge?.copyWith(
            fontSize: AppTypeScale.body,
            fontWeight: AppWeight.font(AppWeight.regular),
            fontVariations: AppWeight.wght(AppWeight.regular),
          ),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          KapyIcon(KapyIcons.errorOutlined, size: 15, color: palette.clay),
          const SizedBox(width: 6),
          Text(
            count == 1
                ? "1 picture didn't load"
                : "$count pictures didn't load",
            maxLines: 1,
          ),
        ],
      ),
    );
  }
}
