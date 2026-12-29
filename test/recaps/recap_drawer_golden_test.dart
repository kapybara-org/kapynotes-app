import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/ui/recaps/recap_drawer.dart';
import 'package:material_ui/material_ui.dart';

import '../test_fonts.dart';
import 'recap_fixtures.dart';
import 'recap_maker_fixtures.dart';

/// The recaps drawer signed out, with a new account's days of Pro (KAP-988),
/// on an Android phone, since an iPhone never offers them, and a computer.
/// Rendered by the Goldens workflow on macOS only.
void main() {
  setUpAll(loadTestFonts);

  late MakerWorld w;

  setUp(() => w = MakerWorld());
  tearDown(() {
    w.maker.dispose();
    AppPlatform.debugTargetPlatformOverride = null;
  });

  for (final desktop in [false, true]) {
    testWidgets('signed out, with a new account\'s days of Pro, on '
        '${desktop ? 'a computer' : 'an Android phone'}', (tester) async {
      await tester.runAsync(
        () => w.start(engine: ScriptedEngine([monthDigest, monthAnswer])),
      );
      w.ai
        ..held = const KapyCloudLocked(signIn: true, upgrade: true)
        ..trialOffer = 14;
      AppPlatform.debugTargetPlatformOverride = desktop
          ? TargetPlatform.macOS
          : TargetPlatform.android;
      tester.view
        ..physicalSize = desktop ? const Size(1440, 900) : const Size(393, 852)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: KapyTheme.dark(),
          home: Builder(
            builder: (context) => Material(
              child: Align(
                alignment: Alignment.topLeft,
                child: GestureDetector(
                  onTap: () => showRecapDrawer(
                    context,
                    w.month,
                    maker: w.maker,
                    hooks: RecapDrawerHooks(
                      onAsk: (_) {},
                      saveAsNote: (_) {},
                      shareImage: (_, _, _) async {},
                      onManageAccounts: () {},
                      onSignIn: () {},
                      onUpgrade: () {},
                    ),
                    anchor: const Rect.fromLTWH(300, 200, 24, 24),
                  ),
                  child: const Text('Recap icon'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Recap icon'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('recap-trial-offer')), findsOneWidget);
      await expectLater(
        find.byKey(const ValueKey('recap-drawer')),
        matchesGoldenFile(
          'goldens/recap_drawer_trial_offer_${desktop ? 'desktop' : 'android'}'
          '_dark.png',
        ),
      );
    });
  }
}
