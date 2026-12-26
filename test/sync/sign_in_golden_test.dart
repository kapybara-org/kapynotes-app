import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/billing/plan_terms.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/sync/account.dart';
import 'package:kapy_notes/sync/auth_api.dart';
import 'package:kapy_notes/ui/account/password_row.dart';
import 'package:kapy_notes/ui/account/sign_in_ways.dart';
import 'package:kapy_notes/ui/account/sync_pane.dart';
import 'package:kapy_notes/ui/onboarding/onboarding_flow.dart';
import 'package:kapy_notes/ui/settings_rows.dart';
import 'package:material_ui/material_ui.dart';

import '../ai/ai_fakes.dart' show MemoryStore;
import '../billing/billing_fakes.dart';
import '../link/fake_link_flows.dart';
import '../support/onboarding_account.dart';
import '../test_fonts.dart';
import 'fake_server.dart';
import 'fake_sign_in_flows.dart';

/// Continue with Google and Apple on Settings' sign-in form, and Sign-in
/// and security's Ways to sign in, as a Mac draws them. Rendered by the
/// Goldens workflow on macOS only.
void main() {
  setUpAll(loadTestFonts);

  final mac = TargetPlatformVariant.only(TargetPlatform.macOS);

  Future<Account> account(
    WidgetTester tester, {
    bool ready = false,
    PlanTerms? terms,
  }) async {
    final store = MemoryStore();
    final notes = NotesStore(store);
    final auth = FakeAuth()
      ..providersOn = const SignInProviders(google: true, apple: true)
      ..passwordSet = true
      ..methods = [
        const SignInMethod(
          kind: SignInMethodKind.code,
          email: 'someone@example.com',
        ),
        const SignInMethod(kind: SignInMethodKind.password),
        const SignInMethod(
          kind: SignInMethodKind.google,
          email: 'someone@gmail.com',
          removable: true,
        ),
      ];
    final account = signedOutAccount(
      store,
      notes,
      auth: auth,
      signInFlows: FakeSignInFlows(),
      terms: terms,
    );
    await tester.runAsync(() async {
      await notes.load();
      await account.restore();
      if (ready) {
        await account.signIn(email: 'someone@example.com', password: 'x');
        account.firstRecoveryKeySaved(
          (await account.createPassphrase('a good passphrase'))!,
        );
      }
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

  Future<void> pump(WidgetTester tester, Widget child, bool dark) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    tester.view
      ..physicalSize = const Size(620, 760)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: dark ? KapyTheme.dark() : KapyTheme.light(),
        home: Builder(
          builder: (context) => Scaffold(
            backgroundColor: context.palette.sidebarBackground,
            body: SingleChildScrollView(
              child: RepaintBoundary(
                key: const ValueKey('shot'),
                child: ColoredBox(
                  color: context.palette.sidebarBackground,
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: child,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await settle(tester);
  }

  for (final dark in [false, true]) {
    final theme = dark ? 'dark' : 'light';

    testWidgets('sign-in form with Google and Apple golden $theme', (
      tester,
    ) async {
      final signedOut = await account(tester);
      await pump(tester, SyncPane(account: signedOut), dark);
      await expectLater(
        find.byKey(const ValueKey('shot')),
        matchesGoldenFile('goldens/sign_in_providers_$theme.png'),
      );
    }, variant: mac);

    // KAP-988.
    testWidgets('sign-in form with a new account\'s days of Pro golden '
        '$theme', (tester) async {
      final terms = (await tester.runAsync(
        () => termsHeard(FakePlanTermsApi()),
      ))!;
      final signedOut = await account(tester, terms: terms);
      await pump(tester, SyncPane(account: signedOut), dark);
      expect(
        find.text('New accounts get 14 days of Pro free, no card needed.'),
        findsOneWidget,
      );
      await expectLater(
        find.byKey(const ValueKey('shot')),
        matchesGoldenFile('goldens/sign_in_trial_offer_$theme.png'),
      );
    }, variant: mac);

    testWidgets('ways to sign in golden $theme', (tester) async {
      final ready = await account(tester, ready: true);
      await pump(
        tester,
        ListenableBuilder(
          listenable: ready,
          builder: (context, _) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SettingsLabel('Ways to sign in'),
              SettingsGroup(
                children: [
                  EmailCodeRow(account: ready),
                  for (final provider in providerWays(ready))
                    ProviderWayRow(account: ready, provider: provider),
                ],
              ),
              SizedBox(height: SettingsMetrics.groupGap),
              SettingsGroup(children: [PasswordRow(account: ready)]),
              SettingsNote(passwordNote(ready.hasPassword)),
            ],
          ),
        ),
        dark,
      );
      await expectLater(
        find.byKey(const ValueKey('shot')),
        matchesGoldenFile('goldens/ways_to_sign_in_$theme.png'),
      );
    }, variant: mac);
  }

  for (final dark in [false, true]) {
    final theme = dark ? 'dark' : 'light';
    testWidgets('first-run sign-in page on a Mac golden $theme', (
      tester,
    ) async {
      final signedOut = await account(tester);
      signedOut.links = FakeLinkFlows();
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      tester.view
        ..physicalSize = const Size(1100, 700)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: dark ? KapyTheme.dark() : KapyTheme.light(),
          home: OnboardingFlow(
            prefs: LayoutPrefs(MemoryStore())..load(),
            account: signedOut,
            onImport: (_) async => false,
            onFinish: () {},
          ),
        ),
      );
      await settle(tester);
      await tester.tap(find.byKey(const ValueKey('onboarding-sign-in')));
      await settle(tester);
      await expectLater(
        find.byKey(const ValueKey('onboarding-window')),
        matchesGoldenFile('goldens/sign_in_mac_onboarding_$theme.png'),
      );
    }, variant: mac);
  }
}
