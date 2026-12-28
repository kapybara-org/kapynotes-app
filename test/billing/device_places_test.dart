import 'dart:async';

import 'package:flutter/foundation.dart' show TargetPlatform;
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/billing/billing.dart';
import 'package:kapy_notes/billing/entitlements.dart';
import 'package:kapy_notes/billing/plan_terms.dart';
import 'package:kapy_notes/billing/purchase_store.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/sync/sync_api.dart';
import 'package:kapy_notes/ui/save_status.dart';

import 'billing_fakes.dart';

class _Store extends LocalStore {
  _Store() : super(fileName: 'device-places-test.json');
  @override
  Future<void> load() async {}
  @override
  Future<void> flush() async {}
  @override
  void put(String key, Object? value) => data[key] = value;
}

class _TermsApi implements PlanTermsApi {
  int? devicePlaces;
  WebPrice? deviceWebPrice;

  @override
  Future<PlanTermsAnswer> fetch() async => PlanTermsAnswer(
    enforced: true,
    trialDays: 14,
    freeNoteLimit: 20,
    devicePlaces: devicePlaces,
    deviceWebPrice: deviceWebPrice,
    proWebPrice: const WebPrice(amount: 2400, currency: 'USD'),
  );
}

/// The server's answer for an account whose devices are limited.
Entitlements limited({
  bool pro = true,
  int? places = 3,
  int extra = 0,
  int used = 3,
  bool waiting = false,
  bool? canAdd,
  DateTime? trialEndsAt,
}) => Entitlements.fromJson({
  'plan': pro ? 'pro' : 'free',
  'storageBytes': proStorageBytes,
  'storageUsedBytes': 0,
  'speechSecondsPerMonth': 7200,
  'speechCreditSeconds': 0,
  'sync': true,
  'sharing': true,
  'trialEndsAt': ?trialEndsAt?.toUtc().toIso8601String(),
  'devices': {
    'places': places,
    'extraPlaces': extra,
    'used': used,
    'waiting': waiting,
    'canAdd': canAdd ?? (pro && places != null),
  },
});

/// An answer that leaves when asked and arrives when [gate] opens, as one
/// given just before a device signs out elsewhere would.
class _SlowApi extends FakeBillingApi {
  Completer<void>? gate;

  @override
  Future<Entitlements> entitlements() async {
    calls++;
    final given = answer();
    await gate?.future;
    return given;
  }
}

void main() {
  test('places that move while an answer is on its way are asked about '
      'again', () async {
    final session = FakeSession();
    final api = _SlowApi()..answer = () => limited(waiting: true);
    final billing = Billing(
      session: session,
      userId: () => session.userId,
      token: () => session.userId == null ? null : 'token',
      api: (_) => api,
      store: FakePurchaseStore(supported: false),
    );
    addTearDown(billing.dispose);
    session.signIn('user-1');
    await pumpEventQueue();
    expect(billing.deviceWaiting, isTrue);

    api.gate = Completer<void>();
    final first = billing.refresh();
    await pumpEventQueue();
    api.answer = () => limited();
    unawaited(billing.placesMayHaveChanged());
    api.gate!.complete();
    await first;
    await pumpEventQueue();
    expect(billing.deviceWaiting, isFalse);
    expect(api.calls, 3);
  });

  test('the save status says why a waiting device is not syncing, and '
      'offers adding it only where it can be added', () {
    final sold = syncProblem(
      null,
      waitingForPlace: true,
      canAddThisDevice: true,
    )!;
    expect(sold.label, 'Not syncing yet');
    expect(
      sold.tooltip,
      'Saved on this device. It syncs once you sign out one of your other '
      'devices or add this one.',
    );
    expect(
      syncProblem(null, waitingForPlace: true)!.tooltip,
      'Saved on this device. It syncs once you sign out one of your other '
      'devices.',
    );
    expect(syncProblem(null), isNull);
  });

  group('the answer', () {
    test('no devices field is no limit, and says the limit is off', () {
      final plan = Entitlements.fromJson({'plan': 'pro', 'sync': true});
      expect(plan.devices, isNull);
      expect(plan.deviceLimitOn, isFalse);
      expect(plan.toJson().containsKey('devices'), isFalse);
    });

    test('devices: null is a plan that does not sync, with the limit on', () {
      final plan = Entitlements.fromJson({'plan': 'free', 'devices': null});
      expect(plan.devices, isNull);
      expect(plan.deviceLimitOn, isTrue);
      final again = Entitlements.fromJson(plan.toJson());
      expect(again.deviceLimitOn, isTrue);
    });

    test('an object is read whole, and survives the cache', () {
      final plan = limited(extra: 1, used: 4, places: 4, waiting: true);
      expect(
        plan.devices,
        const DevicePlaces(
          places: 4,
          extraPlaces: 1,
          used: 4,
          waiting: true,
          canAdd: true,
        ),
      );
      expect(Entitlements.fromJson(plan.toJson()).devices, plan.devices);
    });

    test('places: null is an account with no limit', () {
      final plan = limited(places: null, used: 5);
      expect(plan.devices!.places, isNull);
      expect(plan.devices!.limited, isFalse);
      expect(plan.devices!.canAdd, isFalse);
    });

    test('a half-understood devices field is no limit', () {
      final plan = Entitlements.fromJson({
        'plan': 'pro',
        'devices': {'places': 3},
      });
      expect(plan.devices, isNull);
    });

    test('plan terms carry the limit only while the server says it', () async {
      final api = _TermsApi();
      final terms = PlanTerms(store: _Store(), api: api);
      await terms.refreshIfStale();
      expect(terms.devicePlaces, isNull);
      expect(terms.deviceWebPrice, isNull);

      api
        ..devicePlaces = 3
        ..deviceWebPrice = const WebPrice(amount: 1000, currency: 'USD');
      final later = PlanTerms(store: _Store(), api: api);
      await later.refreshIfStale();
      expect(later.devicePlaces, 3);
      expect(later.deviceWebPrice!.label, r'US$10');
    });
  });

  group('billing', () {
    late FakeSession session;
    late FakeBillingApi api;
    late FakePurchaseStore store;
    late _TermsApi termsApi;
    late PlanTerms terms;
    late Billing billing;
    final opened = <Uri>[];

    Billing make({required bool storeSells}) => Billing(
      session: session,
      userId: () => session.userId,
      token: () => session.userId == null ? null : 'token',
      api: (_) => api,
      store: store..supported = storeSells,
      terms: terms,
      launchWebCheckout: (url) async {
        opened.add(url);
        return true;
      },
      confirmEvery: const Duration(milliseconds: 1),
      confirmFor: const Duration(milliseconds: 50),
    );

    setUp(() {
      session = FakeSession();
      api = FakeBillingApi();
      store = FakePurchaseStore();
      store.offerList = [
        ...store.offerList,
        const StoreOffer(sku: Sku.device1, price: r'$10.00'),
      ];
      termsApi = _TermsApi();
      terms = PlanTerms(store: _Store(), api: termsApi);
      opened.clear();
    });

    tearDown(() {
      billing.dispose();
      terms.dispose();
    });

    Future<void> signIn(Entitlements answer) async {
      api.answer = () => answer;
      session.signIn('user-1');
      await pumpEventQueue();
    }

    test('words promise every device until the server limits them', () async {
      billing = make(storeSells: true);
      // Signed out: the plan terms say it, and say nothing yet.
      await terms.refreshIfStale();
      expect(billing.devicesPromised, isNull);

      termsApi.devicePlaces = 3;
      final heard = PlanTerms(store: _Store(), api: termsApi);
      await heard.refreshIfStale();
      final signedOut = Billing(
        session: FakeSession(),
        userId: () => null,
        token: () => null,
        api: (_) => api,
        store: FakePurchaseStore(supported: false),
        terms: heard,
      );
      expect(signedOut.devicesPromised, 3);
      signedOut.dispose();
      heard.dispose();

      // Signed in, the account's answer, whatever the plan terms said.
      await signIn(entitlementsFor());
      expect(billing.devicesPromised, isNull);
    });

    test('a free account with the limit on is promised three', () async {
      billing = make(storeSells: true);
      await signIn(
        Entitlements.fromJson({'plan': 'free', 'sync': true, 'devices': null}),
      );
      expect(billing.devicesPromised, 3);
      expect(billing.devicePlaces, isNull);
      expect(billing.canAddDevice, isFalse);
      final refused = await billing.buy(Sku.device1);
      expect((refused as PurchaseFailed).message, Billing.deviceNeedsPro);
      expect(store.log.where((l) => l.startsWith('buy')), isEmpty);

      // The number is the server's, signed in as signed out.
      termsApi.devicePlaces = 5;
      await terms.refreshIfStale();
      expect(billing.devicesPromised, 5);
    });

    test('an account with no limit keeps the old words', () async {
      billing = make(storeSells: true);
      await signIn(limited(places: null, used: 5));
      expect(billing.devicesPromised, isNull);
      expect(billing.canAddDevice, isFalse);
    });

    test('a phone sells one more device from the store and sees it '
        'arrive', () async {
      billing = make(storeSells: true);
      await signIn(limited(used: 3, waiting: true));
      await billing.loadOffers();
      expect(billing.deviceWaiting, isTrue);
      expect(billing.canAddDevice, isTrue);
      expect(billing.devicePrice, r'$10.00');

      store.onBuy = () =>
          api.answer = () => limited(places: 4, extra: 1, used: 4);
      final outcome = await billing.buy(Sku.device1);
      expect(outcome, isA<PurchaseCompleted>());
      expect(store.log, contains('buy device_1 as user-1'));
      expect(billing.deviceWaiting, isFalse);
      expect(billing.devicePlaces!.extraPlaces, 1);
      expect(billing.notice, isNull);
    });

    test('a trial is never sold one more device, even if asked', () async {
      billing = make(storeSells: true);
      await signIn(
        limited(
          pro: false,
          waiting: true,
          trialEndsAt: DateTime.now().add(const Duration(days: 5)),
        ),
      );
      expect(billing.trialRunning, isTrue);
      expect(billing.canAddDevice, isFalse);
      final outcome = await billing.buy(Sku.device1);
      expect(outcome, isA<PurchaseFailed>());
      expect((outcome as PurchaseFailed).message, Billing.deviceNeedsPro);
      expect(store.log.where((l) => l.startsWith('buy')), isEmpty);
    });

    test('a cancelled purchase leaves everything as it was', () async {
      billing = make(storeSells: true);
      await signIn(limited(waiting: true));
      store.next = const PurchaseCancelled();
      final outcome = await billing.buy(Sku.device1);
      expect(outcome, isA<PurchaseCancelled>());
      expect(billing.deviceWaiting, isTrue);
      expect(billing.notice, isNull);
    });

    test("the Mac App Store's copy buys through the App Store, and never "
        'opens the browser, even with no store to sell through', () async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
      AppPlatform.debugIsMacAppStoreOverride = true;
      addTearDown(() {
        AppPlatform.debugTargetPlatformOverride = null;
        AppPlatform.debugIsMacAppStoreOverride = null;
      });
      billing = make(storeSells: true);
      await signIn(limited(waiting: true));
      expect(billing.usesWebCheckout, isFalse);
      expect(billing.canPurchase, isTrue);
      final outcome = await billing.buy(Sku.device1);
      expect(outcome, isNot(isA<PurchaseOpened>()));
      expect(store.log.where((l) => l.startsWith('buy')), hasLength(1));
      expect(api.checkoutSkus, isEmpty);
      expect(opened, isEmpty);
      billing.dispose();

      billing = make(storeSells: false);
      expect(billing.usesWebCheckout, isFalse);
      expect(billing.canPurchase, isFalse);
      expect(billing.webPrice, isNull);
    });

    test('a computer opens checkout for device_1 and waits for it', () async {
      billing = make(storeSells: false);
      await signIn(limited(waiting: true));
      expect(billing.usesWebCheckout, isTrue);

      final outcome = await billing.buy(Sku.device1);
      expect(outcome, isA<PurchaseOpened>());
      expect(api.checkoutSkus, [Sku.device1]);
      expect(opened, hasLength(1));
      expect(billing.addingDeviceInBrowser, isTrue);
      expect(billing.notice, isNull);

      // The payment arrives; the next answer shows this device's place.
      api.answer = () => limited(places: 4, extra: 1, used: 4);
      await billing.refresh();
      expect(billing.addingDeviceInBrowser, isFalse);
      expect(billing.deviceWaiting, isFalse);
    });

    test(
      'a place freed elsewhere while checkout is open ends the wait',
      () async {
        billing = make(storeSells: false);
        await signIn(limited(waiting: true));
        await billing.buy(Sku.device1);
        expect(billing.addingDeviceInBrowser, isTrue);

        // Nothing has changed yet: still waiting for the browser.
        await billing.refresh();
        expect(billing.addingDeviceInBrowser, isTrue);

        // Another device signed out before the payment: no place bought, but
        // this device no longer waits.
        api.answer = () => limited();
        await billing.refresh();
        expect(billing.deviceWaiting, isFalse);
        expect(billing.addingDeviceInBrowser, isFalse);
      },
    );

    test('Cancel stops waiting for the browser', () async {
      billing = make(storeSells: false);
      await signIn(limited(waiting: true));
      await billing.buy(Sku.device1);
      billing.stopWaitingForBrowser();
      expect(billing.addingDeviceInBrowser, isFalse);
    });

    test('web checkout refusals say something true', () async {
      billing = make(storeSells: false);
      await signIn(limited(waiting: true));

      api.checkoutFailure = const SyncRefusedException(409, 'pro-not-owned', {
        'error': 'pro-not-owned',
      });
      var outcome = await billing.buy(Sku.device1);
      expect((outcome as PurchaseFailed).message, Billing.deviceNeedsPro);

      api.checkoutFailure = const SyncRefusedException(409, 'no-device-limit', {
        'error': 'no-device-limit',
      });
      outcome = await billing.buy(Sku.device1);
      expect((outcome as PurchaseFailed).message, Billing.deviceNoLimit);

      // Not set up yet on the server: the same calm words as Pro's.
      api.checkoutFailure = const SyncTransientException(
        'server returned 503',
        answered: true,
      );
      outcome = await billing.buy(Sku.device1);
      expect(
        (outcome as PurchaseFailed).message,
        'Secure checkout is not available right now. Try again shortly.',
      );
      expect(billing.addingDeviceInBrowser, isFalse);
    });

    test('Pro on the web still sends no body', () async {
      billing = make(storeSells: false);
      await signIn(entitlementsFor());
      await billing.buy(Sku.proLifetime);
      expect(api.checkoutSkus, [Sku.proLifetime]);
    });
  });
}
