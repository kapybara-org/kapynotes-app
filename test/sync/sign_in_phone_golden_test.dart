import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/billing/plan_terms.dart';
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
import '../billing/billing_fakes.dart';
import '../link/fake_link_flows.dart';
import '../support/onboarding_account.dart';
import '../test_fonts.dart';
import 'fake_server.dart';
import 'fake_sign_in_flows.dart';

/// Sign in on a phone's whole screen, with Google and Apple on: the
/// first-run sign-in page (Apple first on an iPhone, Google first on
/// Android), the email form Continue with email opens, Settings' sign-in,
/// the name a new account chooses straight after, a small phone and the
/// largest text.
/// Rendered by the Goldens workflow on macOS only.
void main() {
  setUpAll(loadTestFonts);

  final iPhone = TargetPlatformVariant.only(TargetPlatform.iOS);
  const screen = Size(390, 844);

  Future<Account> signedOut(
    WidgetTester tester, {
    String name = 'Someone',
    PlanTerms? terms,
  }) async {
    final store = MemoryStore();
    final notes = NotesStore(store);
    final account = signedOutAccount(
      store,
      notes,
      auth: FakeAuth(name: name)
        ..providersOn = const SignInProviders(google: true, apple: true),
      signInFlows: FakeSignInFlows(),
      terms: terms,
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

  Future<void> pump(
    WidgetTester tester,
    Widget home,
    bool dark, {
    Size size = screen,
    TargetPlatform platform = TargetPlatform.iOS,
  }) async {
    AppPlatform.debugTargetPlatformOverride = platform;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    tester.view
      ..physicalSize = size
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

    testWidgets('first-run sign-in page on an iPhone golden $theme', (
      tester,
    ) async {
      await pump(tester, onboarding(await signedOut(tester)), dark);
      await tester.tap(find.byKey(const ValueKey('onboarding-sign-in')));
      await settle(tester);
      expect(
        tester.getTopLeft(find.text('Continue with Apple')).dy,
        lessThan(tester.getTopLeft(find.text('Continue with Google')).dy),
      );
      await expectLater(
        find.byKey(const ValueKey('shot')),
        matchesGoldenFile('goldens/sign_in_phone_choice_$theme.png'),
      );
    }, variant: iPhone);

    testWidgets('Continue with email on an iPhone golden $theme', (
      tester,
    ) async {
      await pump(tester, onboarding(await signedOut(tester)), dark);
      await tester.tap(find.byKey(const ValueKey('onboarding-sign-in')));
      await settle(tester);
      await tester.tap(find.byKey(const ValueKey('sign-in-with-email')));
      await settle(tester);
      expect(find.byKey(const ValueKey('sign-in-password')), findsOneWidget);
      await expectLater(
        find.byKey(const ValueKey('shot')),
        matchesGoldenFile('goldens/sign_in_phone_email_$theme.png'),
      );
    }, variant: iPhone);

    testWidgets('a new account names itself straight after signing in, on an '
        'iPhone golden $theme', (tester) async {
      await pump(tester, onboarding(await signedOut(tester, name: '')), dark);
      await tester.tap(find.byKey(const ValueKey('onboarding-sign-in')));
      await settle(tester);
      await tester.tap(find.text('Continue with Apple'));
      await settle(tester);
      expect(find.text('What should people call you?'), findsOneWidget);
      expect(find.byKey(const ValueKey('sign-in-later')), findsOneWidget);
      await expectLater(
        find.byKey(const ValueKey('shot')),
        matchesGoldenFile('goldens/sign_in_phone_then_name_$theme.png'),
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

  // KAP-988.
  testWidgets('Settings sign-in form with a new account\'s days of Pro on an '
      'Android phone golden', (tester) async {
    final terms = (await tester.runAsync(
      () => termsHeard(FakePlanTermsApi()),
    ))!;
    final account = await signedOut(tester, terms: terms);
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
      false,
      platform: TargetPlatform.android,
    );
    final offer = find.byKey(const ValueKey('sign-in-trial-offer'));
    expect(
      tester.getTopLeft(offer).dy,
      greaterThan(
        tester
            .getTopLeft(
              find.text('New here? The same buttons make your account.'),
            )
            .dy,
      ),
    );
    await expectLater(
      find.byKey(const ValueKey('shot')),
      matchesGoldenFile('goldens/sign_in_phone_trial_offer_android_light.png'),
    );
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('first-run sign-in page on Android golden', (tester) async {
    await pump(
      tester,
      onboarding(await signedOut(tester)),
      false,
      platform: TargetPlatform.android,
    );
    await tester.tap(find.byKey(const ValueKey('onboarding-sign-in')));
    await settle(tester);
    expect(
      tester.getTopLeft(find.text('Continue with Google')).dy,
      lessThan(tester.getTopLeft(find.text('Continue with Apple')).dy),
    );
    await expectLater(
      find.byKey(const ValueKey('shot')),
      matchesGoldenFile('goldens/sign_in_phone_choice_android_light.png'),
    );
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('first-run sign-in page on a small iPhone golden', (
    tester,
  ) async {
    await pump(
      tester,
      onboarding(await signedOut(tester)),
      false,
      size: const Size(375, 667),
    );
    await tester.tap(find.byKey(const ValueKey('onboarding-sign-in')));
    await settle(tester);
    await expectLater(
      find.byKey(const ValueKey('shot')),
      matchesGoldenFile('goldens/sign_in_phone_small_light.png'),
    );
  }, variant: iPhone);

  testWidgets('first-run sign-in page at the largest text golden', (
    tester,
  ) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pump(
      tester,
      onboarding(await signedOut(tester)),
      false,
      size: const Size(375, 667),
    );
    await tester.tap(find.byKey(const ValueKey('onboarding-sign-in')));
    await settle(tester);
    expect(tester.takeException(), isNull);
    await expectLater(
      find.byKey(const ValueKey('shot')),
      matchesGoldenFile('goldens/sign_in_phone_large_text_light.png'),
    );
  }, variant: iPhone);
}
