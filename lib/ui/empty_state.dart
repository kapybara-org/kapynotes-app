import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';
import 'keycap.dart';

/// Shown in the main pane when there is no note to edit.
class EmptyState extends StatelessWidget {
  const EmptyState({
    super.key,
    required VoidCallback this.onCreate,
    this.hint = true,
  }) : drawings = false,
       shortcut = null,
       day = null;

  /// A day's own page, with no tab in front: the day's name, and New note in
  /// the middle to write on it. Enter makes the note too.
  const EmptyState.day({
    super.key,
    required String this.day,
    required VoidCallback this.onCreate,
  }) : drawings = false,
       hint = false,
       shortcut = null;

  /// The page in Drawings with nothing open: a quiet hint at New drawing,
  /// which is already in the window bar over the list.
  const EmptyState.drawings({super.key, this.shortcut})
    : drawings = true,
      hint = false,
      onCreate = null,
      day = null;

  final VoidCallback? onCreate;
  final bool drawings;

  /// Whether to point at the list, which has notes to pick.
  final bool hint;

  /// The keys for New drawing, named in the hint.
  final String? shortcut;

  /// The day's name, "Friday, 4 December", on a day's own page.
  final String? day;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    if (drawings) {
      return Container(
        color: palette.paperColor,
        alignment: Alignment.center,
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            KapyIcon(
              KapyIcons.penRounded,
              size: 30,
              color: palette.textTertiary,
            ),
            const SizedBox(height: 10),
            Text('No drawing open', style: handAccent(palette)),
            const SizedBox(height: 6),
            Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 5,
              children: [
                Text(
                  shortcut == null
                      ? 'Start one with New drawing'
                      : 'Start one with New drawing or',
                  style: TextStyle(
                    fontSize: AppTypeScale.small,
                    fontWeight: AppWeight.font(AppWeight.regular),
                    fontVariations: AppWeight.wght(
                      AppWeight.regular,
                      size: AppTypeScale.small,
                    ),
                    color: palette.textTertiary,
                  ),
                ),
                if (shortcut case final shortcut?) Keycap(shortcut),
              ],
            ),
          ],
        ),
      );
    }

    // The paper runs to the window's edges; the words in it stay clear of the
    // home indicator, the same bargain the notes list makes.
    final page = Container(
      color: palette.paperColor,
      alignment: Alignment.center,
      padding: EdgeInsets.fromLTRB(
        32,
        32,
        32,
        32 + MediaQuery.paddingOf(context).bottom,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            day ?? 'No note open',
            style: TextStyle(
              fontSize: AppTypeScale.title,
              height: 20 / 15,
              fontWeight: AppWeight.font(AppWeight.medium),
              fontVariations: AppWeight.wght(AppWeight.medium),
              color: palette.textPrimary,
            ),
          ),
          if (hint) ...[
            const SizedBox(height: 6),
            Text(
              'Pick a note on the left to open it.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: AppTypeScale.body,
                height: 18 / 13,
                color: palette.textSecondary,
              ),
            ),
          ],
          const SizedBox(height: 16),
          Material(
            color: palette.controlBackground,
            borderRadius: BorderRadius.circular(7),
            child: Semantics(
              button: true,
              child: InkWell(
                key: const ValueKey('empty-new-note'),
                onTap: onCreate,
                borderRadius: BorderRadius.circular(7),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 6,
                    children: [
                      KapyIcon(
                        KapyIcons.addRounded,
                        size: 14,
                        color: palette.textPrimary,
                      ),
                      Text(
                        'New note',
                        style: TextStyle(
                          fontSize: AppTypeScale.control,
                          height: 18 / 13,
                          fontWeight: AppWeight.font(AppWeight.regular),
                          fontVariations: AppWeight.wght(AppWeight.regular),
                          color: palette.textPrimary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
    if (day == null) return page;
    return Focus(
      autofocus: true,
      onKeyEvent: (_, event) {
        if (event is! KeyDownEvent ||
            (event.logicalKey != LogicalKeyboardKey.enter &&
                event.logicalKey != LogicalKeyboardKey.numpadEnter)) {
          return KeyEventResult.ignored;
        }
        onCreate?.call();
        return KeyEventResult.handled;
      },
      child: page,
    );
  }
}
