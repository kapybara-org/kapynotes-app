import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/app.dart';
import 'package:kapy_notes/ui/app_logo.dart';
import 'package:material_ui/material_ui.dart';

import 'billing/billing_fakes.dart';
import 'fake_kapy_ai.dart';
import 'golden_test.dart' show pumpForGolden;
import 'support/onboarding_account.dart';
import 'test_fonts.dart';

/// The first-run steps as the KAPY-137 boards draw them: the desktop window
/// at 960 x 600 and an iPhone's whole screen, dark and light, each step at
/// rest once its motion has played, plus the short version's last step.
void main() {
  setUpAll(loadTestFonts);

  const steps = [
    'welcome',
    'account',
    'appearance',
    'import',
    'kapy_ai',
    'pro',
    'done',
  ];

  Future<void> forward(WidgetTester tester) async {
    final quiet = find.byKey(const ValueKey('onboarding-not-now'));
    await tester.tap(
      quiet.evaluate().isEmpty
          ? find.byKey(const ValueKey('onboarding-primary'))
          : quiet,
    );
    await tester.pumpAndSettle();
  }

  /// The mark is decoded at the size it is drawn, a cache entry of its own.
  Future<void> warmMarks(WidgetTester tester) async {
    await tester.runAsync(
      () => Future.wait([
        for (final image in tester.widgetList<Image>(find.byType(Image)))
          if (image.image case ResizeImage(
            imageProvider: AssetImage(assetName: AppLogo.assetPath),
          ))
            precacheImage(image.image, tester.element(find.byWidget(image))),
      ]),
    );
    await tester.pumpAndSettle();
  }

  for (final (device, size, platform) in const [
    ('desktop', Size(1100, 700), null),
    ('phone', Size(390, 844), TargetPlatform.iOS),
  ]) {
    final shot = device == 'desktop'
        ? find.byKey(const ValueKey('onboarding-window'))
        : find.byType(KapyNotesApp);
    for (final brightness in Brightness.values) {
      final look = brightness.name;
      for (final (index, step) in steps.indexed) {
        testWidgets('$device $look, step ${index + 1}: $step', (tester) async {
          await pumpForGolden(
            tester,
            size: size,
            brightness: brightness,
            platform: platform,
            withNote: false,
            firstRun: true,
            onboarding: true,
            sidebarVisible: false,
            accountFor: (store, notes) => signedOutAccount(
              store,
              notes,
              purchases: FakePurchaseStore(supported: platform != null),
            ),
            kapyAi: FakeKapyAi(),
          );
          // Sign in leads to the account step; Get started goes on past it.
          if (step == 'account') {
            await tester.tap(find.byKey(const ValueKey('onboarding-sign-in')));
            await tester.pumpAndSettle();
          }
          for (var at = 0; at < (index > 1 ? index - 1 : 0); at++) {
            await forward(tester);
          }
          await warmMarks(tester);
          await expectLater(
            shot,
            matchesGoldenFile(
              'goldens/onboarding_${device}_${look}_${index + 1}_$step.png',
            ),
          );
        });
      }

      testWidgets('$device $look, the short version ends with Welcome back', (
        tester,
      ) async {
        await pumpForGolden(
          tester,
          size: size,
          brightness: brightness,
          platform: platform,
          withNote: false,
          firstRun: true,
          onboarding: true,
          sidebarVisible: false,
          signedIn: true,
          kapyAi: FakeKapyAi(),
        );
        while (find.text('Welcome back').evaluate().isEmpty) {
          await forward(tester);
        }
        await warmMarks(tester);
        await expectLater(
          shot,
          matchesGoldenFile(
            'goldens/onboarding_${device}_${look}_welcome_back.png',
          ),
        );
      });
    }
  }
}
