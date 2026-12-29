import 'package:material_ui/material_ui.dart';

import '../../core/theme.dart';
import '../fading_scroll.dart';
import '../large_text.dart';
import '../store_rating_scope.dart';
import 'trial_offer.dart';
import '../tonal_button.dart';

/// Says why a note will not change, or why a new one will not start, and
/// what can be done about it. True if the answer was to go and get Pro.
///
/// The limit is never a dead end, and the words say so first: nothing is
/// deleted, pinning chooses which notes stay editable, and deleting one makes
/// room. Buying is offered wherever this build can sell something, signed in
/// or not — lifting this limit is the one thing Pro does that needs no
/// account. Signed out, [trialDays] says what a new account starts with,
/// which lifts the limit too.
Future<bool> showNoteLimitDialog(
  BuildContext context, {
  required int limit,
  required bool creating,
  required bool canBuy,
  int? trialDays,
}) async {
  StoreRatingScope.maybeOf(context)?.holdBack();
  final number = _spelled(limit);
  final title = creating
      ? 'Free keeps up to $number notes'
      : 'This note is read-only on Free';
  final body = creating
      ? 'A new note can be started once you have fewer than $number. Nothing '
            'you have is deleted: delete a note you no longer need to make '
            'room, or get Pro Lifetime for as many as you like.'
      : 'Free keeps $number notes editable: the $number at the top of your '
            'list, pinned ones first. The rest stay here to read, copy, '
            'export or delete, and nothing is deleted.\n\nPin this note to '
            'keep it editable instead of another, or get Pro Lifetime to edit '
            'every note.';

  final answer = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      key: const ValueKey('note-limit-dialog'),
      semanticLabel: title,
      // Once large text stacks the buttons, Get Pro leads and OK closes,
      // both at the end.
      actionsOverflowDirection: textEnlarged(context)
          ? VerticalDirection.up
          : null,
      actionsOverflowAlignment: textEnlarged(context)
          ? OverflowBarAlignment.end
          : null,
      contentPadding: EdgeInsets.zero,
      // Large text can make the title and words taller than the window:
      // they scroll, fading where more lies beyond, above buttons that
      // stay where they are.
      content: FadingScroll(
        fadeKey: const ValueKey('note-limit-fade'),
        padding: _padding(context),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 380),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Semantics(
                header: true,
                child: Text(
                  title,
                  style: DialogTheme.of(context).titleTextStyle,
                ),
              ),
              const SizedBox(height: 16),
              Text(
                body,
                style: TextStyle(
                  fontSize: AppTypeScale.control,
                  color: context.palette.textPrimary,
                  height: 1.4,
                ),
              ),
              if (trialDays != null) ...[
                const SizedBox(height: 10),
                Text(
                  newAccountTrialLine(trialDays),
                  key: const ValueKey('note-limit-trial-offer'),
                  style: TextStyle(
                    fontSize: AppTypeScale.caption,
                    color: context.palette.textSecondary,
                    height: 1.4,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        QuietTextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('OK'),
        ),
        if (canBuy)
          FilledButton(
            key: const ValueKey('note-limit-get-pro'),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(
              'Get Pro',
              textAlign: textEnlarged(context) ? TextAlign.center : null,
            ),
          ),
      ],
    ),
  );
  return answer ?? false;
}

/// The room an alert keeps around its title and words, narrowing at larger
/// text as Material's own does, from 24 down to 8 at twice the size.
EdgeInsets _padding(BuildContext context) {
  final growth = MediaQuery.textScalerOf(context).scale(14) / 14;
  final side = 24 * (1 - (growth.clamp(1.0, 2.0) - 1) * 2 / 3);
  return EdgeInsets.fromLTRB(side, side, side, 24);
}

String _spelled(int n) => switch (n) {
  1 => 'one',
  2 => 'two',
  3 => 'three',
  4 => 'four',
  5 => 'five',
  6 => 'six',
  7 => 'seven',
  8 => 'eight',
  9 => 'nine',
  10 => 'ten',
  _ => '$n',
};
