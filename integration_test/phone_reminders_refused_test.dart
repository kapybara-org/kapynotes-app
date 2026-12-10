// Reminders on an iPhone that refused Kapy Notes: the screen that points to
// Settings, board P8. Run by tool/ci/phone_screenshots.sh on an iPhone
// simulator, after it revokes the app's Reminders. Android has no Reminders,
// and under plain `flutter test`, with no host, it skips.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'import_support.dart';
import 'offline_binding.dart';
import 'screenshot.dart';

void main() {
  offlineBinding();

  for (final dark in [false, true]) {
    testWidgets('a refusal points to Settings, ${dark ? 'dark' : 'light'}', (
      tester,
    ) async {
      if (!Platform.isIOS || !hostReadsScreens) {
        markTestSkipped('Needs an iPhone under tool/ci/phone_screenshots.sh.');
        return;
      }
      await openImport(tester, dark: dark);
      await readHere(tester, 'reminders');
      await waitFor(
        tester,
        readDone,
        limit: const Duration(seconds: 30),
        meanwhile: answerReminders('Don’t Allow'),
      );

      expect(find.text('Kapy Notes can’t see your reminders'), findsOneWidget);
      expect(find.text('Open Settings'), findsOneWidget);
      await screenshot(
        'p8-reminders-not-allowed-${dark ? 'dark' : 'light'}',
        device: true,
      );
    });
  }
}
