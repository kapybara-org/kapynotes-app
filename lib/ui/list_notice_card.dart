import 'package:material_ui/material_ui.dart';

import '../core/platform.dart';
import '../core/theme.dart';
import 'compact_icon_button.dart';

/// A one-time notice at the top of the notes list, under the search, in
/// the list's own card: a title, one line, one action and a ×. The trial's
/// notice and the offer of the day's question both take this form.
class ListNoticeCard extends StatelessWidget {
  const ListNoticeCard({
    super.key,
    required this.name,
    required this.title,
    required this.body,
    required this.action,
    required this.actionKey,
    required this.onClose,
  });

  /// Keys the card as [name] and its × as [name]-close.
  final String name;
  final String title;
  final String body;

  /// The one action's word and what it does.
  final (String, VoidCallback) action;
  final Key actionKey;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final phone = !AppPlatform.hasPointer;
    return Padding(
      key: ValueKey(name),
      padding: phone
          ? const EdgeInsets.fromLTRB(20, 4, 20, 8)
          : const EdgeInsets.fromLTRB(16, 0, 16, 10),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: palette.cardBackground,
          borderRadius: BorderRadius.circular(
            phone ? AppRadii.phoneList : AppRadii.card,
          ),
        ),
        child: Padding(
          padding: phone
              ? const EdgeInsets.fromLTRB(16, 2, 4, 4)
              : const EdgeInsets.fromLTRB(14, 6, 2, 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Padding(
                  // The ×'s target is centred on the title's first line.
                  padding: EdgeInsets.only(top: phone ? 10 : 5),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: chromeStyle(
                          size: phone ? 15 : 13,
                          line: phone ? 20 : 18,
                          weight: AppWeight.medium,
                          color: palette.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        body,
                        style: chromeStyle(
                          size: phone ? 14 : 12,
                          line: phone ? 19 : 16,
                          weight: AppWeight.regular,
                          color: palette.textSecondary,
                        ),
                      ),
                      SizedBox(height: phone ? 10 : 8),
                      _Action(
                        key: actionKey,
                        phone: phone,
                        label: action.$1,
                        onPressed: action.$2,
                      ),
                    ],
                  ),
                ),
              ),
              CompactIconButton(
                key: ValueKey('$name-close'),
                icon: KapyIcon(
                  KapyIcons.closeRounded,
                  size: 14,
                  color: palette.textTertiary,
                ),
                tooltip: 'Close',
                semanticLabel: 'Close',
                extent: phone ? 40 : 28,
                radius: phone ? 20 : AppRadii.control,
                foregroundColor: palette.textTertiary,
                onPressed: onClose,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The notice's one action, in the accent on a tonal fill, as the update
/// notice's Update is.
class _Action extends StatelessWidget {
  const _Action({
    super.key,
    required this.phone,
    required this.label,
    required this.onPressed,
  });

  final bool phone;
  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return TextButton(
      onPressed: onPressed,
      style: TextButton.styleFrom(
        minimumSize: Size(0, phone ? 32 : 26),
        padding: EdgeInsets.symmetric(horizontal: phone ? 12 : 10),
        tapTargetSize: phone
            ? MaterialTapTargetSize.padded
            : MaterialTapTargetSize.shrinkWrap,
        backgroundColor: palette.tonalBackground,
        foregroundColor: palette.accentText,
        textStyle: chromeStyle(
          size: phone ? 14 : 12,
          line: phone ? 18 : 16,
          weight: AppWeight.medium,
          color: palette.accentText,
        ),
        shape: const StadiumBorder(),
      ),
      child: Text(label),
    );
  }
}
