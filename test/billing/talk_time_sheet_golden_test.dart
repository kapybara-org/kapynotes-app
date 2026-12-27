import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/billing/billing.dart';
import 'package:kapy_notes/billing/entitlements.dart';
import 'package:kapy_notes/billing/plan_terms.dart';
import 'package:kapy_notes/billing/purchase_store.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/ui/billing/talk_time_sheet.dart';
import 'package:material_ui/material_ui.dart';

import 'billing_fakes.dart';
import '../test_fonts.dart';

final _phone = TargetPlatformVariant.only(TargetPlatform.iOS);
final _computer = TargetPlatformVariant.only(TargetPlatform.macOS);

void main() {
  late FakeSession session;
  late FakeBillingApi api;
  late FakePurchaseStore store;
  late LocalStore cache;
  late FakePlanTermsApi termsApi;
  late PlanTerms terms;
  late Billing billing;
  late List<Uri> opened;

  /// What the sheet returned, each time it closed.
  late List<TalkTime?> results;

  setUp(() {
    session = FakeSession();
    api = FakeBillingApi()..answer = proWithTalk;
    store = FakePurchaseStore()..offerList = talkOffers();
    cache = memoryStore();
    termsApi = FakePlanTermsApi(talkPrices: talkWebPrices());
    terms = termsFor(termsApi);
    opened = [];
    results = [];
  });

  Billing build() => Billing(
    session: session,
    userId: () => session.userId,
    token: () => session.userId == null ? null : 'token',
    api: (_) => api,
    store: store,
    cache: cache,
    terms: terms,
    launchWebCheckout: (url) async {
      opened.add(url);
      return true;
    },
    confirmEvery: const Duration(milliseconds: 10),
    confirmFor: const Duration(milliseconds: 50),
  );

  Future<void> openSheet(WidgetTester tester) async {
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
  }

  /// Signs in, then pumps a page whose button opens the sheet.
  Future<void> pumpPage(
    WidgetTester tester, {
    Size size = const Size(375, 812),
    Brightness brightness = Brightness.light,
    double textScale = 1,
    TalkTimeFrom from = TalkTimeFrom.settings,
    bool open = true,
    bool reduceMotion = true,
  }) async {
    final platform = debugDefaultTargetPlatformOverride;
    AppPlatform.debugTargetPlatformOverride = platform;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    if (platform == TargetPlatform.macOS) store.supported = false;
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    billing = build();
    addTearDown(() => billing.dispose());
    session.signIn('user-1');
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: brightness == Brightness.dark
            ? KapyTheme.dark()
            : KapyTheme.light(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(textScale),
            // Held still unless a test is about the motion, so waiting
            // states settle.
            disableAnimations: reduceMotion,
          ),
          child: child!,
        ),
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: Builder(
                builder: (context) => TextButton(
                  onPressed: () async => results.add(
                    await showTalkTimeSheet(
                      context,
                      billing: billing,
                      from: from,
                    ),
                  ),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    if (open) await openSheet(tester);
  }

  Finder main() => find.byKey(const ValueKey('talk-main'));
  setUpAll(loadTestFonts);

  Future<void> golden(WidgetTester tester, String name) => expectLater(
    find.byType(TalkTimeSheet),
    matchesGoldenFile('goldens/talk_time_$name.png'),
  );

  Entitlements withTime() =>
      proWithTalk(balance: const Duration(hours: 1, minutes: 12));

  testWidgets('phone, choosing, with time already there', (tester) async {
    api.answer = withTime;
    await pumpPage(tester);
    await golden(tester, 'phone_choosing_light');
  }, variant: _phone);

  testWidgets('phone, choosing, where 4 h 30 min costs what 5 h does', (
    tester,
  ) async {
    store.offerList = unevenTalkOffers();
    cache.put('billing.talk.v1', {'minutes': 270});
    await pumpPage(tester);
    await golden(tester, 'phone_choosing_uneven_light');
  }, variant: _phone);

  testWidgets('phone, choosing, in the dark', (tester) async {
    api.answer = withTime;
    await pumpPage(tester, brightness: Brightness.dark);
    await golden(tester, 'phone_choosing_dark');
  }, variant: _phone);

  testWidgets('phone, bought from voice mode', (tester) async {
    store.onBuy = () =>
        api.answer = () =>
            proWithTalk(balance: const Duration(hours: 2, minutes: 30));
    await pumpPage(tester, from: TalkTimeFrom.usedUp);
    await tester.tap(main());
    await tester.pumpAndSettle();
    await golden(tester, 'phone_bought_light');
  }, variant: _phone);

  testWidgets('phone, didn’t go through, in the dark', (tester) async {
    store.next = const PurchaseFailed('no');
    await pumpPage(tester, brightness: Brightness.dark);
    await tester.tap(main());
    await tester.pumpAndSettle();
    await golden(tester, 'phone_failed_dark');
  }, variant: _phone);

  testWidgets('phone, on the trial', (tester) async {
    api.answer = () => entitlementsFor(
      talkTime: talkTimeFor(
        used: const Duration(minutes: 4),
        quota: const Duration(minutes: 10),
        pro: const Duration(hours: 3),
        period: TalkPeriod.trial,
        canBuy: false,
      ),
    );
    await pumpPage(tester);
    await golden(tester, 'phone_trial_light');
  }, variant: _phone);

  testWidgets('phone, on the trial, before what Pro brings is set', (
    tester,
  ) async {
    api.answer = () => entitlementsFor(
      talkTime: talkTimeFor(
        used: const Duration(minutes: 4),
        quota: const Duration(minutes: 10),
        period: TalkPeriod.trial,
        canBuy: false,
      ),
    );
    await pumpPage(tester);
    await golden(tester, 'phone_trial_no_amount_light');
  }, variant: _phone);

  testWidgets('phone, at the largest text', (tester) async {
    await pumpPage(tester, textScale: 3.1);
    await golden(tester, 'phone_largest_text_light');
  }, variant: _phone);

  testWidgets('computer, choosing', (tester) async {
    api.answer = withTime;
    await pumpPage(tester, size: const Size(1100, 800));
    await golden(tester, 'computer_choosing_light');
  }, variant: _computer);

  testWidgets('computer, finishing in the browser, then bought, in the dark', (
    tester,
  ) async {
    api.answer = withTime;
    await pumpPage(
      tester,
      size: const Size(1100, 800),
      brightness: Brightness.dark,
    );
    await tester.tap(main());
    await tester.pumpAndSettle();
    await golden(tester, 'computer_browser_dark');
    api.answer = () =>
        proWithTalk(balance: const Duration(hours: 3, minutes: 42));
    await billing.refreshIfStale();
    await tester.pumpAndSettle();
    await golden(tester, 'computer_bought_dark');
  }, variant: _computer);
}
