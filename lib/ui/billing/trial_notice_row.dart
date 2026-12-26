import 'package:material_ui/material_ui.dart';

import '../../billing/trial_notice.dart';
import '../../core/platform.dart';
import '../../core/theme.dart';
import '../compact_icon_button.dart';
import '../store_rating_scope.dart';

const _months = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

/// The notice's two lines: when the trial ends, then what changes that day
/// and the two things the trial card on the Pro page says too.
(String, String) trialNoticeWords(TrialEnding ending, DateTime now) {
  final title = ending.stage == TrialNoticeStage.lastDay
      ? 'Last day of your Pro trial'
      : 'Your Pro trial ends in ${ending.daysLeft} days';
  final ends = ending.endsAt.toLocal();
  final today = DateUtils.dateOnly(now);
  final day = DateUtils.dateOnly(ends);
  final when = switch (day.difference(today).inDays) {
    0 => 'Later today',
    1 => 'Tomorrow',
    _ => 'On ${ends.day} ${_months[ends.month - 1]}',
  };
  final locking = ending.notesLocking;
  // Word joiners keep "read-only" on one line; the fonts have no
  // non-breaking hyphen.
  final notes =
      '$locking of your ${ending.ownNotes} notes '
      '${locking == 1 ? 'turns' : 'turn'} read\u2060-\u2060only';
  final what = switch ((ending.signedIn, locking)) {
    (true, > 0) => '$notes and sync pauses.',
    (true, _) => 'sync pauses, and sharing and Kapy AI Cloud stop.',
    (false, _) => '$notes.',
  };
  return (
    title,
    '$when, $what You will not be charged, and nothing is deleted.',
  );
}

/// The notice at the top of the notes list, under the search, while a Pro
/// trial is about to end: see [TrialNotice]. In the list's own card, as
/// Home's update notice is on a phone, with one action, See Pro, and a ×.
class TrialNoticeRow extends StatelessWidget {
  const TrialNoticeRow({
    super.key,
    required this.notice,
    required this.onSeePro,
    this.now,
  });

  final TrialNotice notice;

  /// Opens the page that sells Pro.
  final VoidCallback onSeePro;

  final DateTime Function()? now;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: notice,
    builder: (context, _) {
      final ending = notice.showing;
      return AnimatedSize(
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOutCubic,
        alignment: Alignment.topCenter,
        child: ending == null
            ? const SizedBox(width: double.infinity)
            : HoldsRatingBack(
                child: _Card(
                  ending: ending,
                  now: (now ?? DateTime.now)(),
                  onSeePro: () {
                    notice.close();
                    onSeePro();
                  },
                  onClose: notice.close,
                ),
              ),
      );
    },
  );
}

class _Card extends StatelessWidget {
  const _Card({
    required this.ending,
    required this.now,
    required this.onSeePro,
    required this.onClose,
  });

  final TrialEnding ending;
  final DateTime now;
  final VoidCallback onSeePro;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final phone = !AppPlatform.hasPointer;
    final (title, body) = trialNoticeWords(ending, now);
    return Padding(
      key: const ValueKey('trial-notice'),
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
                      _SeePro(phone: phone, onPressed: onSeePro),
                    ],
                  ),
                ),
              ),
              CompactIconButton(
                key: const ValueKey('trial-notice-close'),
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

/// See Pro: the notice's one action, in the accent on a tonal fill, as the
/// update notice's Update is.
class _SeePro extends StatelessWidget {
  const _SeePro({required this.phone, required this.onPressed});

  final bool phone;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return TextButton(
      key: const ValueKey('trial-notice-see-pro'),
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
      child: const Text('See Pro'),
    );
  }
}
