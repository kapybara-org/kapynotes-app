import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/billing/billing.dart';
import 'package:kapy_notes/billing/plan_terms.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/sync/account.dart';
import 'package:kapy_notes/sync/auth_api.dart';
import 'package:kapy_notes/ui/account/sync_pane.dart';
import 'package:kapy_notes/ui/billing/note_limit_dialog.dart';
import 'package:kapy_notes/ui/billing/pro_sheet.dart';
import 'package:material_ui/material_ui.dart';

import '../ai/ai_fakes.dart' show MemoryStore;
import '../support/onboarding_account.dart';
import '../sync/fake_server.dart';
import '../sync/fake_sign_in_flows.dart';
import '../test_fonts.dart';
import 'billing_fakes.dart';

/// KAP-988: somebody who is not signed in is told that a new account starts
/// with days of Pro, free, and nobody else is.
void main() {
  setUpAll(loadTestFonts);

  const offer = 'New accounts get 14 days of Pro free, no card needed.';

  late FakeSession session;
  late FakeBillingApi api;
  late FakePurchaseStore store;
  late FakePlanTermsApi termsApi;
  late PlanTerms terms;
  late MemoryStore cache;
  late Billing billing;

  Billing build({bool proBoughtHere = false}) {
    if (proBoughtHere) {
      cache.put('billing.device.v1', {'pro': true});
      store.ownsPro = true;
    }
    return Billing(
      session: session,
      userId: () => session.userId,
      token: () => session.userId == null ? null : 'token',
      api: (_) => api,
      store: store,
      cache: cache,
      terms: terms,
    );
  }

  setUp(() async {
    session = FakeSession();
    api = FakeBillingApi();
    store = FakePurchaseStore();
    termsApi = FakePlanTermsApi();
    cache = MemoryStore();
    terms = await termsHeard(termsApi);
    billing = build();
  });

  tearDown(() {
    billing.dispose();
    AppPlatform.debugTargetPlatformOverride = null;
  });

  group('who is told', () {
    test('signed out, once plans are enforced, with the server\'s number', () {
      expect(billing.newAccountTrialDays, 14);
    });

    test('nobody before plans are enforced: a new account has nothing to '
        'try', () async {
      termsApi.enforced = false;
      billing.dispose();
      terms = await termsHeard(termsApi);
      billing = build();
      expect(billing.newAccountTrialDays, isNull);
    });

    test('nobody before this device has heard at all', () {
      billing.dispose();
      terms = PlanTerms(store: MemoryStore(), api: termsApi);
      billing = build();
      expect(billing.newAccountTrialDays, isNull);
    });

    test('the number follows the server, never a written 14', () async {
      termsApi.trialDays = 21;
      billing.dispose();
      terms = await termsHeard(termsApi);
      billing = build();
      expect(billing.newAccountTrialDays, 21);
    });

    test('nobody signed in: on Free, in the trial, or with Pro', () async {
      for (final plan in [
        afterTrial(),
        trialFor(const Duration(days: 10)),
        entitlementsFor(pro: true),
      ]) {
        api.answer = () => plan;
        session.signIn('user-1');
        await billing.refresh();
        expect(billing.newAccountTrialDays, isNull, reason: '$plan');
        billing.dispose();
        session = FakeSession();
        billing = build();
      }
    });

    test('nobody on an iPhone or iPad, and Android is told', () {
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
      expect(billing.newAccountTrialDays, isNull);
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.android;
      expect(billing.newAccountTrialDays, 14);
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
      expect(billing.newAccountTrialDays, 14);
    });

    test("nobody in the Mac App Store's copy, which Apple sells", () {
      addTearDown(() {
        AppPlatform.debugTargetPlatformOverride = null;
        AppPlatform.debugIsMacAppStoreOverride = null;
      });
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
      AppPlatform.debugIsMacAppStoreOverride = true;
      expect(billing.newAccountTrialDays, isNull);
      AppPlatform.debugIsMacAppStoreOverride = false;
      expect(billing.newAccountTrialDays, 14);
    });

    test('nobody with Pro bought on this device', () {
      billing.dispose();
      billing = build(proBoughtHere: true);
      expect(billing.proOnThisDevice, isTrue);
      expect(billing.newAccountTrialDays, isNull);
    });
  });

  group('the Pro page', () {
    Future<void> pumpSheet(
      WidgetTester tester, {
      TargetPlatform platform = TargetPlatform.android,
      Size size = const Size(390, 844),
    }) async {
      AppPlatform.debugTargetPlatformOverride = platform;
      store.supported = platform != TargetPlatform.macOS;
      tester.view
        ..physicalSize = size
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final phone = platform != TargetPlatform.macOS;
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: KapyTheme.light(),
          home: Scaffold(
            body: RepaintBoundary(
              key: const ValueKey('shot'),
              child: ProSheet(billing: billing, asSheet: phone),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    for (final platform in [TargetPlatform.android, TargetPlatform.macOS]) {
      final where = platform == TargetPlatform.android ? 'phone' : 'computer';

      testWidgets('signed out on a $where, the line sits under the offer and '
          'its words', (tester) async {
        await pumpSheet(tester, platform: platform);
        final line = find.byKey(const ValueKey('pro-trial-offer'));
        expect(tester.widget<Text>(line).data, offer);
        expect(
          tester.getTopLeft(line).dy,
          greaterThan(
            tester.getBottomLeft(find.byKey(const ValueKey('pro-offer'))).dy,
          ),
        );
        if (platform == TargetPlatform.android) {
          expect(
            tester.getBottomLeft(line).dy,
            lessThanOrEqualTo(
              tester.getTopLeft(find.byKey(const ValueKey('pro-sign-in'))).dy,
            ),
            reason: 'Sign in first is one tap away, under it',
          );
        } else {
          expect(find.text('Sign in to buy on the web'), findsOneWidget);
        }
      });
    }

    testWidgets('the credits it lists say the trial has fewer than Pro', (
      tester,
    ) async {
      await pumpSheet(tester);
      expect(
        find.text(
          'Ask about your notes on your phone, tablet or computer. Most '
          'questions take one credit. The trial has 50 a month.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('no line signed in, on Free, in the trial or with Pro', (
      tester,
    ) async {
      for (final plan in [
        afterTrial(),
        trialFor(const Duration(days: 10)),
        entitlementsFor(pro: true),
      ]) {
        api.answer = () => plan;
        session.signIn('user-1');
        await tester.runAsync(billing.refresh);
        await pumpSheet(tester);
        expect(find.text(offer), findsNothing, reason: '$plan');
      }
    });

    testWidgets('on an iPhone, the page is as it was: no line, and no trial '
        'credits', (tester) async {
      await pumpSheet(tester, platform: TargetPlatform.iOS);
      expect(find.text(offer), findsNothing);
      expect(find.textContaining('The trial has'), findsNothing);
      expect(find.byKey(const ValueKey('pro-sign-in')), findsOneWidget);
    });

    testWidgets('no line with Pro bought on this device', (tester) async {
      billing.dispose();
      billing = build(proBoughtHere: true);
      await pumpSheet(tester);
      expect(find.byKey(const ValueKey('pro-owned-here')), findsOneWidget);
      expect(find.text(offer), findsNothing);
    });

    testWidgets('no line before plans are enforced', (tester) async {
      termsApi.enforced = false;
      billing.dispose();
      terms = (await tester.runAsync(() => termsHeard(termsApi)))!;
      billing = build();
      await pumpSheet(tester);
      expect(find.text(offer), findsNothing);
      expect(
        find.textContaining('The trial has'),
        findsNothing,
        reason: 'no trial on offer, so none to tell apart from Pro',
      );
    });

    testWidgets('signed out on an Android phone golden', (tester) async {
      await pumpSheet(tester);
      await expectLater(
        find.byKey(const ValueKey('shot')),
        matchesGoldenFile('goldens/pro_sheet_trial_offer_android_light.png'),
      );
    });

    testWidgets('signed out on a computer golden', (tester) async {
      await pumpSheet(
        tester,
        platform: TargetPlatform.macOS,
        size: const Size(700, 820),
      );
      await expectLater(
        find.byKey(const ValueKey('shot')),
        matchesGoldenFile('goldens/pro_sheet_trial_offer_computer_light.png'),
      );
    });
  });

  group('the note limit', () {
    Future<void> openDialog(
      WidgetTester tester, {
      int? trialDays,
      TargetPlatform platform = TargetPlatform.android,
    }) async {
      AppPlatform.debugTargetPlatformOverride = platform;
      final phone = platform == TargetPlatform.android;
      tester.view
        ..physicalSize = phone ? const Size(390, 844) : const Size(900, 640)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: KapyTheme.light(),
          // Around the navigator, so the dialog is in the picture.
          builder: (context, child) =>
              RepaintBoundary(key: const ValueKey('shot'), child: child),
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () => showNoteLimitDialog(
                    context,
                    limit: 20,
                    creating: true,
                    canBuy: true,
                    trialDays: trialDays,
                  ),
                  child: const Text('New note'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('New note'));
      await tester.pumpAndSettle();
    }

    testWidgets('signed out, the dialog says what a new account starts with', (
      tester,
    ) async {
      await openDialog(tester, trialDays: 14);
      final line = find.byKey(const ValueKey('note-limit-trial-offer'));
      expect(tester.widget<Text>(line).data, offer);
      expect(
        tester.getTopLeft(line).dy,
        greaterThan(
          tester.getBottomLeft(find.textContaining('A new note can be')).dy,
        ),
      );
      expect(find.text('Get Pro'), findsOneWidget);
    });

    testWidgets('without the days, it says nothing of them', (tester) async {
      await openDialog(tester);
      expect(
        find.byKey(const ValueKey('note-limit-trial-offer')),
        findsNothing,
      );
    });

    for (final platform in [TargetPlatform.android, TargetPlatform.macOS]) {
      final where = platform == TargetPlatform.android ? 'android' : 'computer';
      testWidgets(
        'signed out on ${platform == TargetPlatform.android ? 'an Android phone' : 'a computer'} golden',
        (tester) async {
          await openDialog(tester, trialDays: 14, platform: platform);
          await expectLater(
            find.byKey(const ValueKey('shot')),
            matchesGoldenFile(
              'goldens/note_limit_trial_offer_${where}_light.png',
            ),
          );
        },
      );
    }
  });

  group('the sign-in form', () {
    Future<Account> signedOut(WidgetTester tester, {PlanTerms? with_}) async {
      final store = MemoryStore();
      final notes = NotesStore(store);
      final account = signedOutAccount(
        store,
        notes,
        auth: FakeAuth()
          ..providersOn = const SignInProviders(google: true, apple: true),
        signInFlows: FakeSignInFlows(),
        terms: with_,
      );
      await tester.runAsync(() async {
        await notes.load();
        await account.restore();
      });
      return account;
    }

    Future<void> pumpPane(
      WidgetTester tester,
      Account account, {
      TargetPlatform platform = TargetPlatform.android,
    }) async {
      AppPlatform.debugTargetPlatformOverride = platform;
      tester.view
        ..physicalSize = const Size(620, 900)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: KapyTheme.light(),
          home: Scaffold(
            body: SingleChildScrollView(child: SyncPane(account: account)),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    final line = find.byKey(const ValueKey('sign-in-trial-offer'));

    testWidgets('on a phone, under New here, beside the ways in', (
      tester,
    ) async {
      await pumpPane(tester, await signedOut(tester, with_: terms));
      expect(tester.widget<Text>(line).data, offer);
      await tester.tap(find.byKey(const ValueKey('sign-in-with-email')));
      await tester.pumpAndSettle();
      expect(line, findsOneWidget, reason: 'email makes an account too');
    });

    testWidgets('on a computer, under the email form, and not over a code', (
      tester,
    ) async {
      final account = await signedOut(tester, with_: terms);
      await pumpPane(tester, account, platform: TargetPlatform.macOS);
      expect(find.descendant(of: line, matching: find.text(offer)), findsOne);
      await tester.tap(find.byKey(const ValueKey('sign-in-forgot')));
      await tester.pumpAndSettle();
      expect(line, findsNothing, reason: 'a password reset is its own task');
    });

    testWidgets('nothing on an iPhone', (tester) async {
      await pumpPane(
        tester,
        await signedOut(tester, with_: terms),
        platform: TargetPlatform.iOS,
      );
      expect(
        find.text('New here? The same buttons make your account.'),
        findsOneWidget,
      );
      expect(line, findsNothing);
    });

    testWidgets('nothing before plans are enforced', (tester) async {
      termsApi.enforced = false;
      final heard = (await tester.runAsync(() => termsHeard(termsApi)))!;
      await pumpPane(tester, await signedOut(tester, with_: heard));
      expect(line, findsNothing);
    });

    testWidgets('it comes in once this device hears plans are enforced', (
      tester,
    ) async {
      termsApi.enforced = false;
      final heard = PlanTerms(store: MemoryStore(), api: termsApi);
      await pumpPane(tester, await signedOut(tester, with_: heard));
      expect(line, findsNothing);
      termsApi.enforced = true;
      await tester.runAsync(heard.refreshIfStale);
      await tester.pumpAndSettle();
      expect(line, findsOneWidget);
    });
  });
}
