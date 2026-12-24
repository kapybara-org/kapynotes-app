import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/billing/billing.dart';
import 'package:kapy_notes/billing/plan_terms.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/ui/billing/pro_sheet.dart';
import 'package:material_ui/material_ui.dart';

import 'billing_fakes.dart';
import '../test_fonts.dart';

class _Session extends ChangeNotifier {
  String? userId;
  void signIn(String id) {
    userId = id;
    notifyListeners();
  }
}

class _Store extends LocalStore {
  _Store() : super(fileName: 'pro-web-price-test.json');
  @override
  Future<void> load() async {}
  @override
  Future<void> flush() async {}
  @override
  void put(String key, Object? value) => data[key] = value;
}

class _TermsApi implements PlanTermsApi {
  WebPrice? price = const WebPrice(amount: 2400, currency: 'USD');
  int calls = 0;
  bool offline = false;

  @override
  Future<PlanTermsAnswer> fetch() async {
    calls++;
    if (offline) throw Exception('offline');
    return PlanTermsAnswer(
      enforced: true,
      trialDays: 14,
      freeNoteLimit: 20,
      proWebPrice: price,
    );
  }
}

void main() {
  late _Session session;
  late FakeBillingApi api;
  late _TermsApi termsApi;
  late PlanTerms terms;
  late Billing billing;
  late DateTime clock;

  setUpAll(loadTestFonts);

  setUp(() {
    clock = DateTime(2026, 12, 25, 9);
    session = _Session();
    api = FakeBillingApi();
    termsApi = _TermsApi();
    terms = PlanTerms(store: _Store(), api: termsApi, now: () => clock);
    billing = Billing(
      session: session,
      userId: () => session.userId,
      token: () => session.userId == null ? null : 'token',
      api: (_) => api,
      store: FakePurchaseStore(supported: false),
      terms: terms,
      now: () => clock,
      launchWebCheckout: (_) async => true,
    );
  });

  tearDown(() {
    billing.dispose();
    terms.dispose();
  });

  Future<void> pumpSheet(
    WidgetTester tester, {
    TargetPlatform platform = TargetPlatform.macOS,
    ProFocus focus = ProFocus.notes,
  }) async {
    AppPlatform.debugTargetPlatformOverride = platform;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    tester.view.physicalSize = const Size(900, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.light(),
        home: Scaffold(
          body: ProSheet(billing: billing, focus: focus),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Text price(WidgetTester tester) =>
      tester.widget<Text>(find.byKey(const ValueKey('pro-price')));

  testWidgets('a computer shows the server’s price, named as US dollars', (
    tester,
  ) async {
    session.signIn('user-1');
    await pumpSheet(tester);
    expect(termsApi.calls, 1, reason: 'opening the sheet asks, once a day');
    expect(price(tester).data, r'US$24');
    expect(find.text('One-time purchase'), findsOneWidget);
    expect(find.text('Secure web checkout. No subscription.'), findsOneWidget);
  });

  testWidgets('with no answer from the server it says checkout shows it', (
    tester,
  ) async {
    termsApi.price = null;
    session.signIn('user-1');
    await pumpSheet(tester);
    expect(price(tester).data, 'Price shown\nat checkout');
  });

  testWidgets('a price last heard days ago, and offline since, is not shown', (
    tester,
  ) async {
    await terms.refreshIfStale();
    expect(terms.proWebPrice, isNotNull);
    clock = clock.add(PlanTerms.priceKeptFor);
    termsApi.offline = true;
    session.signIn('user-1');
    await pumpSheet(tester);
    expect(price(tester).data, 'Price shown\nat checkout');
  });

  testWidgets('an account that owns Pro is shown no price and never asks', (
    tester,
  ) async {
    api.answer = () => entitlementsFor(pro: true);
    session.signIn('user-1');
    await billing.refresh();
    await pumpSheet(tester);
    expect(find.byKey(const ValueKey('pro-price')), findsNothing);
    expect(termsApi.calls, 0);
  });

  testWidgets('an account whose plan is not known yet is asked nothing', (
    tester,
  ) async {
    api.answer = () => entitlementsFor(pro: true);
    api.entitlementsFailure = Exception('offline');
    api.adoptFailure = Exception('offline');
    session.signIn('user-1');
    await pumpSheet(tester);
    expect(billing.entitlements, isNull);
    expect(termsApi.calls, 0, reason: 'it may own Pro');
    expect(price(tester).data, 'Price shown\nat checkout');
  });

  testWidgets('a phone shows the store’s price, never the server’s', (
    tester,
  ) async {
    final phone = Billing(
      session: session,
      userId: () => session.userId,
      token: () => null,
      api: (_) => api,
      store: FakePurchaseStore(),
      terms: terms,
    );
    addTearDown(phone.dispose);
    await terms.refreshIfStale();
    expect(phone.webPrice, isNull);
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    await tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.light(),
        home: Scaffold(body: ProSheet(billing: phone)),
      ),
    );
    await tester.pumpAndSettle();
    expect(price(tester).data, r'$24.00');
  });

  group('what somebody came for leads Everything included', () {
    List<String> order(WidgetTester tester) =>
        [
          for (final key in const [
            'pro-benefit-notes',
            'pro-benefit-kapy-ai',
            'pro-benefit-recaps',
          ])
            key,
        ]..sort(
          (a, b) => tester
              .getTopLeft(find.byKey(ValueKey(a)))
              .dy
              .compareTo(tester.getTopLeft(find.byKey(ValueKey(b))).dy),
        );

    testWidgets('notes first by default', (tester) async {
      await pumpSheet(tester);
      expect(order(tester), [
        'pro-benefit-notes',
        'pro-benefit-kapy-ai',
        'pro-benefit-recaps',
      ]);
    });

    testWidgets('Kapy AI, from its locked card', (tester) async {
      await pumpSheet(tester, focus: ProFocus.kapyAi);
      expect(order(tester), [
        'pro-benefit-kapy-ai',
        'pro-benefit-notes',
        'pro-benefit-recaps',
      ]);
      // Below the offer still: buying stays the first thing.
      expect(
        tester.getTopLeft(find.byKey(const ValueKey('pro-offer'))).dy,
        lessThan(
          tester
              .getTopLeft(find.byKey(const ValueKey('pro-benefit-kapy-ai')))
              .dy,
        ),
      );
    });

    testWidgets('recaps, from the recaps drawer', (tester) async {
      await pumpSheet(tester, focus: ProFocus.recaps);
      expect(order(tester).first, 'pro-benefit-recaps');
    });
  });
}
