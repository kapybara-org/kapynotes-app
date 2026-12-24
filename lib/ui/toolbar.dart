import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';
import '../core/toast.dart';
import '../data/update_checker.dart';
import 'compact_icon_button.dart';

/// The bar's update button, the whole of an update once a release has
/// downloaded and passed its checks: a quiet icon button like its neighbours,
/// with a dot while there is something to install. Its tooltip says what a
/// click does: install that version and restart.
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
    required this.extent,
    required this.radius,
    this.gap = 6,
  });

  final UpdateChecker updates;

  /// The bar's button size and corner, so it sits level with the others.
  final double extent;
  final double radius;

  /// The space before the next button, kept inside so it goes with this.
  final double gap;

  static const double _iconSize = 16;

  Future<void> _install(BuildContext context) async {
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
      final palette = context.palette;
      final installing = updates.isInstalling;
      return Padding(
        padding: EdgeInsets.only(right: gap),
        child: CompactIconButton(
          key: const ValueKey('toolbar-update-restart'),
          tooltip: installing
              ? 'Restarting…'
              : 'Update to ${staged.version} and restart',
          extent: extent,
          radius: radius,
          onPressed: installing ? null : () => unawaited(_install(context)),
          foregroundColor: installing ? palette.textTertiary : null,
          icon: DottedIcon(
            KapyIcons.downloadRounded,
            size: _iconSize,
            dotKey: installing ? null : const ValueKey('toolbar-update-dot'),
          ),
        ),
      );
    },
  );
}

/// A bar button's icon with the accent dot at its top right while something
/// waits behind it: an update to install, or a notice in a hidden list. No
/// dot while [dotKey] is null.
class DottedIcon extends StatelessWidget {
  const DottedIcon(this.icon, {super.key, required this.size, this.dotKey});

  final KapyIconData icon;
  final double size;
  final Key? dotKey;

  static const double _dotSize = 6;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: size,
    child: Stack(
      clipBehavior: Clip.none,
      children: [
        KapyIcon(icon, size: size),
        if (dotKey case final key?)
          Positioned(
            top: -2,
            right: -2,
            child: Container(
              key: key,
              width: _dotSize,
              height: _dotSize,
              decoration: BoxDecoration(
                color: context.palette.accent,
                shape: BoxShape.circle,
              ),
            ),
          ),
      ],
    ),
  );
}
