import 'package:material_ui/material_ui.dart';

import '../../core/toast.dart';
import '../../data/check_in_prefs.dart';
import '../../notify/check_in_offer.dart';
import '../../notify/day_check_in.dart' show checkInTitle;
import '../../notify/reminder_scheduler.dart';
import '../list_notice_card.dart';
import 'check_in_time.dart';

/// The offer's line under its question.
const checkInOfferLine = 'Kapy Notes can ask once a day, at a time you choose.';

/// What the toast says once the question is on: when it asks and where to
/// change it, or that notifications are off and so it can't.
String checkInOnWords(int minute, {required bool canNotify}) => canNotify
    ? 'Kapy Notes will ask each day at ${checkInClock(minute)}. '
          'Change it in Settings › Notes.'
    : 'Notifications are off for Kapy Notes, so it can’t ask. '
          'See Settings › Notes.';

/// Ask me each day from the list's offer: what the first-run step's does,
/// the question on and then the system's question about notifications, and
/// after it a line that says what happens now. [context] is the page's, which
/// stays when the card goes.
Future<void> askEachDayFromOffer(
  BuildContext context, {
  required CheckInOffer offer,
  required CheckInPrefs prefs,
  required ReminderScheduler reminders,
}) async {
  offer.close();
  prefs.isOn = true;
  await reminders.askPermission();
  if (!context.mounted) return;
  Toast.show(
    context,
    checkInOnWords(prefs.minute, canNotify: reminders.canNotify.value),
    long: true,
  );
}

/// The offer of the day's question at the top of the notes list, in the
/// form of the list's other one-time notices: see [CheckInOffer].
class CheckInOfferRow extends StatelessWidget {
  const CheckInOfferRow({super.key, required this.offer, required this.onAsk});

  final CheckInOffer offer;

  /// Ask me each day: see [askEachDayFromOffer].
  final VoidCallback onAsk;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: offer,
    builder: (context, _) => AnimatedSize(
      duration: const Duration(milliseconds: 160),
      curve: Curves.easeOutCubic,
      alignment: Alignment.topCenter,
      child: !offer.showing
          ? const SizedBox(width: double.infinity)
          : ListNoticeCard(
              name: 'check-in-offer',
              title: checkInTitle,
              body: checkInOfferLine,
              action: ('Ask me each day', onAsk),
              actionKey: const ValueKey('check-in-offer-ask'),
              onClose: offer.close,
            ),
    ),
  );
}
