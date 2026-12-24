import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/sync/account.dart';
import 'package:kapy_notes/sync/auth_api.dart';
import 'package:kapy_notes/ui/account/sync_pane.dart';
import 'package:kapy_notes/ui/onboarding/onboarding_flow.dart';
import 'package:material_ui/material_ui.dart';

import '../ai/ai_fakes.dart' show MemoryStore;
import '../link/fake_link_flows.dart';
import '../support/onboarding_account.dart';
import '../test_fonts.dart';
import 'fake_server.dart';
import 'fake_sign_in_flows.dart';

/// Continue with Apple and Google on an iPhone's whole screen, Apple first:
/// the first-run sign-in choice (choosing email from it leads to the email
/// form alone) and Settings' sign-in form.
/// Rendered by the Goldens workflow on macOS only.
void main() {
  setUpAll(loadTestFonts);

  final iPhone = TargetPlatformVariant.only(TargetPlatform.iOS);
  const screen = Size(390, 844);

  Future<Account> signedOut(WidgetTester tester) async {
    final store = MemoryStore();
    final notes = NotesStore(store);
    final account = signedOutAccount(
      store,
      notes,
      auth: FakeAuth()
        ..providersOn = const SignInProviders(google: true, apple: true),
      signInFlows: FakeSignInFlows(),
    );
    account.links = FakeLinkFlows();
    await tester.runAsync(() async {
      await notes.load();
      await account.restore();
    });
    return account;
  }

  /// Lets the marks' SVGs load, then settles.
  Future<void> settle(WidgetTester tester) async {
    await tester.pumpAndSettle();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pumpAndSettle();
  }

  Future<void> pump(WidgetTester tester, Widget home, bool dark) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    tester.view
      ..physicalSize = screen
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: dark ? KapyTheme.dark() : KapyTheme.light(),
        home: RepaintBoundary(key: const ValueKey('shot'), child: home),
      ),
    );
    await settle(tester);
  }

  Widget onboarding(Account account) => OnboardingFlow(
    prefs: LayoutPrefs(MemoryStore())..load(),
    account: account,
    onImport: (_) async => false,
    onFinish: () {},
  );

  for (final dark in [false, true]) {
    final theme = dark ? 'dark' : 'light';

    testWidgets('first-run sign-in choice on an iPhone golden $theme', (
      tester,
    ) async {
      await pump(tester, onboarding(await signedOut(tester)), dark);
      await tester.tap(find.byKey(const ValueKey('onboarding-sign-in')));
      await settle(tester);
      expect(find.text('Continue with Apple'), findsOneWidget);
      await expectLater(
        find.byKey(const ValueKey('shot')),
        matchesGoldenFile('goldens/sign_in_phone_choice_$theme.png'),
      );
    }, variant: iPhone);

    testWidgets('Settings sign-in form on an iPhone golden $theme', (
      tester,
    ) async {
      final account = await signedOut(tester);
      await pump(
        tester,
        Builder(
          builder: (context) => Scaffold(
            backgroundColor: context.palette.sidebarBackground,
            body: SafeArea(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: SyncPane(account: account),
              ),
            ),
          ),
        ),
        dark,
      );
      expect(find.text('Continue with Apple'), findsOneWidget);
      await expectLater(
        find.byKey(const ValueKey('shot')),
        matchesGoldenFile('goldens/sign_in_phone_settings_$theme.png'),
      );
    }, variant: iPhone);
  }
}
