import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';
import '../core/toast.dart';
import '../data/update_checker.dart';

/// "Update and restart", the whole of an update once a release has downloaded
/// and passed its checks.
///
/// In the title bar because the title bar is always there: the notes list
/// starts every launch closed, so a button inside it would first need the
/// list opened. Draws nothing at all until there is something to install,
/// or while a newer release downloads over it, as the updates row does, and
/// listens to the checker itself, so a download counting up its percent
/// rebuilds this and not the page under it.
class UpdateRestartButton extends StatelessWidget {
  const UpdateRestartButton({
    super.key,
    required this.updates,
    required this.wide,
    this.iconOnly = false,
    this.gap = 6,
  });

  final UpdateChecker updates;
  final bool wide;

  /// In a row short of room: the icon alone, a 28 px button, still named
  /// "Update and restart" to a screen reader and in its tooltip.
  final bool iconOnly;

  /// The space before the next button, kept inside so it goes with this.
  final double gap;

  /// Whether there is a downloaded release to install.
  static bool ready(UpdateChecker updates) =>
      updates.staged != null && !updates.isDownloading;

  /// Installs and restarts, and says so where it can't.
  static Future<void> install(
    BuildContext context,
    UpdateChecker updates,
  ) async {
    if (await updates.installAndRestart() || !context.mounted) return;
    Toast.show(
      context,
      updates.downloadError ?? 'Could not install the update',
      icon: KapyIcons.errorOutlined,
      isError: true,
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: updates,
    builder: (context, _) {
      final staged = updates.staged;
      if (staged == null || !ready(updates)) {
        return const SizedBox.shrink();
      }
      final palette = context.palette;
      final installing = updates.isInstalling;
      final onPressed = installing
          ? null
          : () => unawaited(install(context, updates));
      final side = BorderSide(
        color: palette.chipCurrency.withValues(alpha: 0.35),
        width: AppHairline.of(context),
      );
      if (iconOnly) {
        return Padding(
          padding: EdgeInsets.only(right: gap),
          child: Tooltip(
            message: 'Update and restart',
            child: Semantics(
              button: true,
              label: installing ? 'Restarting…' : 'Update and restart',
              excludeSemantics: true,
              child: TextButton(
                key: const ValueKey('toolbar-update-restart'),
                onPressed: onPressed,
                style: TextButton.styleFrom(
                  backgroundColor: palette.selectedBackground,
                  fixedSize: const Size.square(28),
                  minimumSize: const Size.square(28),
                  padding: EdgeInsets.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  shape: CircleBorder(side: side),
                ),
                child: KapyIcon(
                  KapyIcons.systemUpdateRounded,
                  size: 14,
                  color: installing
                      ? palette.textTertiary
                      : palette.chipCurrency,
                ),
              ),
            ),
          ),
        );
      }
      final label = installing
          ? 'Restarting…'
          : wide
          ? 'Update and restart'
          : 'Update';
      return Padding(
        padding: EdgeInsets.only(right: gap),
        child: Tooltip(
          message: 'Install Kapy Notes ${staged.version} and restart',
          child: TextButton.icon(
            key: const ValueKey('toolbar-update-restart'),
            onPressed: onPressed,
            icon: KapyIcon(
              KapyIcons.systemUpdateRounded,
              size: 14,
              color: installing ? palette.textTertiary : palette.chipCurrency,
            ),
            label: Text(
              label,
              maxLines: 1,
              style: TextStyle(
                fontSize: AppTypeScale.small,
                fontWeight: AppWeight.font(AppWeight.regular),
                fontVariations: AppWeight.wght(
                  AppWeight.regular,
                  size: AppTypeScale.small,
                ),
              ),
            ),
            style: TextButton.styleFrom(
              foregroundColor: palette.chipCurrency,
              disabledForegroundColor: palette.textTertiary,
              backgroundColor: palette.selectedBackground,
              minimumSize: Size(0, AppControlMetrics.iconButtonExtent),
              padding: const EdgeInsets.symmetric(horizontal: 9),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              visualDensity: VisualDensity.compact,
              shape: StadiumBorder(side: side),
            ),
          ),
        ),
      );
    },
  );
}
