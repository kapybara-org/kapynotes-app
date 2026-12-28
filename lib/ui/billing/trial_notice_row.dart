import 'package:material_ui/material_ui.dart';

import '../../billing/trial_notice.dart';
import '../list_notice_card.dart';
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

  Widget _card(TrialEnding ending) {
    final (title, body) = trialNoticeWords(ending, (now ?? DateTime.now)());
    return ListNoticeCard(
      name: 'trial-notice',
      title: title,
      body: body,
      action: (
        'See Pro',
        () {
          notice.close();
          onSeePro();
        },
      ),
      actionKey: const ValueKey('trial-notice-see-pro'),
      onClose: notice.close,
    );
  }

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
            : HoldsRatingBack(child: _card(ending)),
      );
    },
  );
}
