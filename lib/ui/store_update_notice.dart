import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../core/platform.dart';
import '../core/theme.dart';
import '../core/toast.dart';
import '../data/store_updates.dart';
import 'compact_icon_button.dart';

/// Opens the update, or installs one Google Play has downloaded, and says so
/// when neither the store nor its page would open.
Future<void> actOnStoreUpdate(
  BuildContext context,
  StoreUpdates updates,
) async {
  final downloaded = updates.downloaded;
  final done = downloaded
      ? await updates.restart()
      : await updates.openUpdate();
  if (done || !context.mounted) return;
  Toast.show(
    context,
    downloaded
        ? 'Could not restart to update'
        : AppPlatform.isIOS
        ? 'Could not open the App Store'
        : 'Could not open Google Play',
    icon: KapyIcons.errorOutlined,
    isError: true,
  );
}

/// What the notice says, and its button's word.
(String, String) _words(StoreUpdates updates) => updates.downloaded
    ? ('Update downloaded', 'Restart')
    : ('A new version is ready', 'Update');

/// The row at the top of a phone's Notes list, in the list's own card,
/// while [StoreUpdates.noticeShown]: what is waiting, its button, and a
/// close that keeps it away for [StoreUpdates.closedFor].
class StoreUpdateRow extends StatelessWidget {
  const StoreUpdateRow({super.key, required this.updates});

  final StoreUpdates updates;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: updates,
    builder: (context, _) {
      final palette = context.palette;
      final (words, action) = _words(updates);
      return AnimatedSize(
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOutCubic,
        alignment: Alignment.topCenter,
        child: !updates.noticeShown
            ? const SizedBox(width: double.infinity)
            : Padding(
                key: const ValueKey('store-update-row'),
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: palette.cardBackground,
                    borderRadius: BorderRadius.circular(AppRadii.phoneList),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 6, 4, 6),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            words,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: chromeStyle(
                              size: 14,
                              line: 18,
                              weight: AppWeight.regular,
                              color: palette.textSecondary,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        _ActionButton(
                          key: const ValueKey('store-update-action'),
                          label: action,
                          onPressed: () =>
                              unawaited(actOnStoreUpdate(context, updates)),
                        ),
                        _CloseButton(onPressed: updates.closeNotice),
                      ],
                    ),
                  ),
                ),
              ),
      );
    },
  );
}

/// Update, or Restart: the notice's one action, in the accent on a tonal
/// fill.
class _ActionButton extends StatelessWidget {
  const _ActionButton({
    super.key,
    required this.label,
    required this.onPressed,
  });

  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return TextButton(
      onPressed: onPressed,
      style: TextButton.styleFrom(
        minimumSize: const Size(0, 32),
        padding: const EdgeInsets.symmetric(horizontal: 12),
        tapTargetSize: MaterialTapTargetSize.padded,
        backgroundColor: palette.tonalBackground,
        foregroundColor: palette.accentText,
        textStyle: chromeStyle(
          size: 14,
          line: 18,
          weight: AppWeight.medium,
          color: palette.accentText,
        ),
        shape: const StadiumBorder(),
      ),
      child: Text(label),
    );
  }
}

class _CloseButton extends StatelessWidget {
  const _CloseButton({required this.onPressed});

  final VoidCallback onPressed;

  static const String label = 'Close';

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return CompactIconButton(
      key: const ValueKey('store-update-close'),
      icon: KapyIcon(
        KapyIcons.closeRounded,
        size: 14,
        color: palette.textTertiary,
      ),
      tooltip: label,
      semanticLabel: label,
      extent: 40,
      radius: 20,
      foregroundColor: palette.textTertiary,
      onPressed: onPressed,
    );
  }
}
