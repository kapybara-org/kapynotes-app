import 'package:material_ui/material_ui.dart';

import '../../calendar/calendar_model.dart';
import '../../core/theme.dart';
import '../large_text.dart';
import '../sharing_sheet.dart';
import '../store_rating_scope.dart';
import '../tonal_button.dart';
import '../touch_sheet.dart';

/// Asks once per account, before its first change, whether Kapy Notes may
/// change its events, saying what comes next for [account]'s kind. A sheet
/// on a phone and the centred alert on a computer. True to continue.
Future<bool> showChangeEventsSheet(
  BuildContext context,
  CalendarAccount account,
) async {
  StoreRatingScope.maybeOf(context)?.holdBack();
  const title = 'Change events from Kapy Notes?';
  final body = changeEventsBody(account.kind);
  final go = await showSharingSheet<bool>(
    context,
    (asSheet) => asSheet
        ? SharingSheetFrame(
            child: _ChangeEventsSheet(title: title, body: body),
          )
        : _ChangeEventsDialog(title: title, body: body),
  );
  return go ?? false;
}

/// What the first change says comes next, for each kind of account.
String changeEventsBody(CalendarKind kind) => switch (kind) {
  CalendarKind.google =>
    'Kapy Notes changes an event only when you do. '
        "You'll sign in to Google again to allow it.",
  CalendarKind.outlook =>
    'Kapy Notes changes an event only when you do. '
        "You'll sign in to Microsoft again to allow it.",
  CalendarKind.apple =>
    'Kapy Notes changes an event in Apple Calendar only when you do.',
  CalendarKind.android =>
    'Kapy Notes changes an event only when you do. Your phone asks once.',
};

class _ChangeEventsDialog extends StatelessWidget {
  const _ChangeEventsDialog({required this.title, required this.body});

  final String title;
  final String body;

  @override
  Widget build(BuildContext context) => AlertDialog(
    key: const ValueKey('change-events'),
    scrollable: true,
    titlePadding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
    contentPadding: const EdgeInsets.fromLTRB(20, 10, 20, 0),
    actionsPadding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
    title: Text(title),
    content: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 380),
      child: Text(
        body,
        style: TextStyle(
          fontSize: AppTypeScale.control,
          height: 1.4,
          color: context.palette.textPrimary,
        ),
      ),
    ),
    actions: [
      QuietTextButton(
        key: const ValueKey('change-events-not-now'),
        onPressed: () => Navigator.of(context).pop(false),
        child: const Text('Not now'),
      ),
      FilledButton(
        key: const ValueKey('change-events-continue'),
        onPressed: () => Navigator.of(context).pop(true),
        child: const Text('Continue'),
      ),
    ],
  );
}

/// The phone's: the calendar beside the title, the words under it, then
/// Not now and Continue side by side, Continue on the right and filled. In
/// a tablet's card, as much room above and below as at the sides.
class _ChangeEventsSheet extends StatelessWidget {
  const _ChangeEventsSheet({required this.title, required this.body});

  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(AppRadii.control),
    );
    TextStyle label(Color color) =>
        TextRole.control.inColor(color, touch: true);
    return SingleChildScrollView(
      key: const ValueKey('change-events'),
      // The card's frame leaves 8 under it.
      padding: inTouchCard(context)
          ? const EdgeInsets.fromLTRB(20, 20, 20, 12)
          : const EdgeInsets.fromLTRB(20, 10, 20, 10),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              KapyIcon(
                KapyIcons.calendarOutlined,
                size: 19,
                color: palette.textPrimary,
              ),
              const SizedBox(width: 9),
              Expanded(child: Text(title, style: surfaceTitleStyle(palette))),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            body,
            style: TextStyle(
              fontSize: 15,
              height: 22 / 15,
              color: palette.textSecondary,
            ),
          ),
          const SizedBox(height: 16),
          LayoutBuilder(
            builder: (context, constraints) {
              final notNow = TextButton(
                key: const ValueKey('change-events-not-now'),
                onPressed: () => Navigator.of(context).pop(false),
                style: TextButton.styleFrom(
                  minimumSize: const Size.fromHeight(44),
                  foregroundColor: palette.textPrimary,
                  textStyle: label(palette.textPrimary),
                  shape: shape.copyWith(
                    side: BorderSide(
                      color: palette.separator,
                      width: AppHairline.of(context),
                    ),
                  ),
                ),
                child: const Text('Not now'),
              );
              final go = TextButton(
                key: const ValueKey('change-events-continue'),
                onPressed: () => Navigator.of(context).pop(true),
                style: TextButton.styleFrom(
                  minimumSize: const Size.fromHeight(44),
                  backgroundColor: palette.accentFill,
                  foregroundColor: palette.onAccent,
                  textStyle: label(palette.onAccent),
                  shape: shape,
                ),
                child: const Text('Continue'),
              );
              final inset = textButtonPadding(context).horizontal;
              final room = (constraints.maxWidth - 8) / 2 - inset;
              if (textWidth(context, 'Not now', label(palette.textPrimary)) <=
                  room) {
                return Row(
                  children: [
                    Expanded(child: notNow),
                    const SizedBox(width: 8),
                    Expanded(child: go),
                  ],
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 8,
                children: [go, notNow],
              );
            },
          ),
        ],
      ),
    );
  }
}
