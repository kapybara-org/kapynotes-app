import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';
import '../data/note.dart';

/// The tiles over the folder tree in the regular layout's list column
/// (p-E-0), a row each: Drawings, which counts the drawings and names the
/// newest with its day, and Shared, which counts the shared notes, names the
/// latest with its day and marks the invitations waiting there. A phone has
/// these places in its Notebooks sidebar instead.
class PhoneFolderTiles extends StatelessWidget {
  const PhoneFolderTiles({
    super.key,
    required this.drawings,
    required this.newest,
    required this.onOpenDrawings,
    this.shared,
    this.latest,
    this.invitations = 0,
    this.onOpenShared,
  });

  final List<Note> drawings;

  /// The newest drawing's title and day, such as "Deck flow · Today".
  final String? newest;
  final VoidCallback onOpenDrawings;

  /// Every shared note, newest first. Null leaves Shared's half empty, for a
  /// phone with no account to share from.
  final List<Note>? shared;

  /// The latest shared note's title and day, such as "Trip budget · Today".
  final String? latest;

  /// Invitations waiting under Shared, counted on its icon.
  final int invitations;
  final VoidCallback? onOpenShared;

  @override
  Widget build(BuildContext context) {
    final drawingsTile = _FolderTile(
      key: const ValueKey('folders-drawings-tile'),
      icon: KapyIcons.penRounded,
      name: 'Drawings',
      notes: drawings,
      line: newest ?? 'No drawings yet',
      onPressed: onOpenDrawings,
    );
    final sharedTile = switch (shared) {
      final shared? => _FolderTile(
        key: const ValueKey('folders-shared-tile'),
        icon: KapyIcons.groupOutlined,
        name: 'Shared',
        notes: shared,
        line: latest ?? 'Nothing shared yet',
        invitations: invitations,
        onPressed: onOpenShared,
      ),
      null => null,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        drawingsTile,
        if (sharedTile != null) ...[const SizedBox(height: 8), sharedTile],
      ],
    );
  }
}

class _FolderTile extends StatelessWidget {
  const _FolderTile({
    super.key,
    required this.icon,
    required this.name,
    required this.notes,
    required this.line,
    required this.onPressed,
    this.invitations = 0,
  });

  final KapyIconData icon;
  final String name;
  final List<Note> notes;

  /// The one line under the name.
  final String line;
  final VoidCallback? onPressed;
  final int invitations;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final count = notes.length;
    final large = MediaQuery.textScalerOf(context).scale(13) > 13;
    final waiting = switch (invitations) {
      0 => '',
      1 => ', 1 invitation waiting',
      _ => ', $invitations invitations waiting',
    };
    final iconBox = Stack(
      clipBehavior: Clip.none,
      children: [
        Container(
          key: const ValueKey('folders-tile-icon'),
          width: 32,
          height: 32,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: palette.controlBackground,
            borderRadius: BorderRadius.circular(AppRadii.control),
          ),
          child: KapyIcon(icon, size: 18, color: palette.textSecondary),
        ),
        if (invitations > 0)
          Positioned(
            top: -6,
            right: -6,
            child: Container(
              key: const ValueKey('folders-shared-invitations'),
              height: 16,
              constraints: const BoxConstraints(minWidth: 16),
              padding: const EdgeInsets.symmetric(horizontal: 4),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.errorContainer,
                borderRadius: BorderRadius.circular(AppRadii.pill),
              ),
              child: Text(
                invitations > 99 ? '99+' : '$invitations',
                textScaler: TextScaler.noScaling,
                style: chromeStyle(
                  size: 11,
                  line: 12,
                  weight: AppWeight.regular,
                  color: palette.dangerText,
                  tabular: true,
                ),
              ),
            ),
          ),
      ],
    );
    final countText = Text(
      '$count',
      style: chromeStyle(
        size: 13,
        line: 16,
        weight: 400,
        color: palette.textQuiet,
        tabular: true,
      ),
    );
    final nameText = Text(
      name,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: chromeStyle(
        size: AppTypeScale.row,
        line: 22,
        weight: AppWeight.regular,
        color: palette.textPrimary,
      ),
    );
    final lineText = Text(
      line,
      maxLines: large ? 3 : 1,
      overflow: TextOverflow.ellipsis,
      style: chromeStyle(
        size: 13,
        line: 16,
        weight: 400,
        color: palette.textSecondary,
      ),
    );
    return Semantics(
      container: true,
      button: onPressed != null,
      label: '$name, $count ${count == 1 ? 'note' : 'notes'}$waiting',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onPressed,
        child: ExcludeSemantics(
          child: Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: palette.cardBackground,
              borderRadius: BorderRadius.circular(AppRadii.card),
            ),
            child: Row(
              children: [
                iconBox,
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [nameText, const SizedBox(height: 2), lineText],
                  ),
                ),
                if (count > 0) ...[const SizedBox(width: 12), countText],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
