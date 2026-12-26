import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';
import '../core/toast.dart';
import '../data/update_checker.dart';
import 'chrome_capsule.dart';

/// The row's update button, the whole of an update once a release has
/// downloaded and passed its checks: a quiet icon button like its neighbours
/// in the actions' capsule, with an accent dot while there is something to
/// install. Its tooltip says what a click does: install that version and
/// restart.
///
/// In the toolbar because the toolbar is always there: the notes list
/// starts every launch closed, so a button inside it would first need the
/// list opened. Draws nothing at all until there is something to install,
/// or while a newer release downloads over it, as the updates row does, and
/// listens to the checker itself, so a download counting up its percent
/// rebuilds this and not the page under it.
class UpdateRestartButton extends StatelessWidget {
  const UpdateRestartButton({super.key, required this.updates});

  final UpdateChecker updates;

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
      if (staged == null || updates.isDownloading) {
        return const SizedBox.shrink();
      }
      final installing = updates.isInstalling;
      return Stack(
        clipBehavior: Clip.none,
        children: [
          CapsuleButton(
            key: const ValueKey('toolbar-update-restart'),
            tooltip: installing
                ? 'Restarting…'
                : 'Update to ${staged.version} and restart',
            icon: KapyIcons.downloadRounded,
            onPressed: installing
                ? null
                : () => unawaited(install(context, updates)),
          ),
          // The same dot as More's while an update waits in its menu.
          if (!installing)
            Positioned(
              top: 5,
              right: 6,
              child: IgnorePointer(
                child: Container(
                  key: const ValueKey('toolbar-update-dot'),
                  width: 6,
                  height: 6,
                  decoration: BoxDecoration(
                    color: context.palette.accent,
                    shape: BoxShape.circle,
                  ),
                ),
              ),
            ),
        ],
      );
    },
  );
}
