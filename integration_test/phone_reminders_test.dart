// Reminders on an iPhone that allowed Kapy Notes: Read from Reminders asks
// EventKit for the simulator's own lists, which hold nothing, and says so.
// Run by tool/ci/phone_screenshots.sh on an iPhone simulator, after it grants
// the app's Reminders. Android has no Reminders, and under plain
// `flutter test`, with no host, it skips.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'import_support.dart';
import 'offline_binding.dart';
import 'screenshot.dart';

void main() {
  offlineBinding();

  testWidgets('Read from Reminders reads the iPhone’s lists', (tester) async {
    if (!Platform.isIOS || !hostReadsScreens) {
      markTestSkipped('Needs an iPhone under tool/ci/phone_screenshots.sh.');
      return;
    }
    await openImport(tester);
    await readHere(tester, 'reminders');
    await waitFor(
      tester,
      readDone,
      limit: const Duration(seconds: 30),
      meanwhile: answerReminders('Allow'),
    );

    expect(find.byKey(const ValueKey('import-problem')), findsNothing);
    await screenshot('reminders-read-iphone', device: true);
  });
}
