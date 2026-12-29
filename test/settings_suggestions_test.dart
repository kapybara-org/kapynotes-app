import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'golden_test.dart' show pumpForGolden, tapSettings;
import 'support/onboarding_account.dart';
import 'test_fonts.dart';

/// Settings › General's suggestions on a computer (KAP-1077). The account
/// a test is given finds it has no session only once in a test file, so this
/// file holds the one test.
void main() {
  setUpAll(loadTestFonts);

  // KAP-1077: in Linux's first window, 600 by 720, the line under "Sign in
  // to sync your notes" stopped at "Keep them on your other devices, encr…".
  testWidgets("on a computer, General's sign-in suggestion says all of its "
      'line in a 600 by 720 window, at the normal text size and larger', (
    tester,
  ) async {
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pumpForGolden(
      tester,
      size: const Size(600, 720),
      brightness: Brightness.light,
      platform: TargetPlatform.linux,
      accountFor: (store, notes) => signedOutAccount(store, notes),
    );
    await tapSettings(tester);
    await tester.pumpAndSettle();
    final row = find.byKey(const ValueKey('suggestion-sign-in'));
    // The account finds it has no session off the test's clock.
    for (var i = 0; i < 40 && row.evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pumpAndSettle();
    }
    for (final text in const [1.0, 1.3]) {
      tester.platformDispatcher.textScaleFactorTestValue = text;
      await tester.pumpAndSettle();
      final paragraphs = tester
          .renderObjectList<RenderParagraph>(
            find.descendant(of: row, matching: find.byType(RichText)),
          )
          .toList();
      RenderParagraph saying(String words) => paragraphs.singleWhere(
        (paragraph) => paragraph.text.toPlainText().startsWith(words),
      );
      for (final words in ['Sign in to sync', 'Keep them on your other']) {
        expect(
          saying(words).didExceedMaxLines,
          isFalse,
          reason: '$words at ${text}x',
        );
      }
      expect(
        saying('Keep them on your other').size.width,
        greaterThan(tester.getSize(row).width / 2),
        reason:
            'at ${text}x the line has the room of the row, not a word or two '
            'a line',
      );
      expect(tester.takeException(), isNull);
    }
  });
}
