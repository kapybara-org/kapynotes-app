import 'dart:async';
import 'dart:convert';
import 'dart:io' show SocketException;

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kapy_notes/core/talk_in_build.dart';
import 'package:kapy_notes/billing/billing.dart';
import 'package:kapy_notes/billing/billing_api.dart';
import 'package:kapy_notes/billing/entitlements.dart';
import 'package:kapy_notes/billing/plan_terms.dart';
import 'package:kapy_notes/billing/purchase_store.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/sync/sync_api.dart';

import 'billing_fakes.dart';

/// Lets the fire-and-forget work a session change starts run to the end.
Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 5));

void main() {
  group('skus', () {
    test('there is one for each 5 hours from 5 h to 50 h', () {
      expect(Sku.talkLengths.map((sku) => sku.talkMinutes), [
        for (var m = 300; m <= 3000; m += 300) m,
      ]);
      expect(Sku.talk(1500), Sku.talk1500);
      expect(Sku.talk1500.id, 'talk_1500');
      expect(Sku.talk1500.storeProductId, 'com.kapybara.kapynotes.talk_1500');
      expect(
        Sku.forStoreProduct('com.kapybara.kapynotes.talk_3000'),
        Sku.talk3000,
      );
    });

    test('no half-hour length is sold any more', () {
      for (final minutes in [30, 60, 90, 150, 270, 330, 570]) {
        expect(Sku.talk(minutes), isNull, reason: '$minutes');
        expect(
          Sku.forStoreProduct('com.kapybara.kapynotes.talk_$minutes'),
          isNull,
          reason: '$minutes',
        );
      }
    });

    test('a length not sold and every other sku have no talk minutes', () {
      expect(Sku.talk(45), isNull);
      expect(Sku.talk(0), isNull);
      expect(Sku.talk(3300), isNull);
      expect(Sku.proLifetime.talkMinutes, isNull);
      expect(Sku.storage5gb.talkMinutes, isNull);
      expect(Sku.voice1000.talkMinutes, isNull);
    });
  });

  group('entitlements', () {
    test('a build without talking reads no talk time, whatever the server '
        'sends', () {
      talkInBuild = false;
      addTearDown(() => talkInBuild = true);
      final read = Entitlements.fromJson({
        'plan': 'pro',
        'talkTime': {
          'usedSeconds': 0,
          'quotaSeconds': 0,
          'creditSeconds': 4320,
          'proSeconds': 10800,
          'period': 'balance',
          'canBuy': true,
        },
      });
      expect(read.talkTime, isNull);
    });

    test('an answer or a cache from before talk time reads as none', () {
      final old = Entitlements.fromJson({'plan': 'pro', 'sync': true});
      expect(old.talkCreditSeconds, 0);
      expect(old.talkTime, isNull);
    });

    test('Pro’s talk time is one balance with no date, and survives the '
        'cache', () {
      final read = Entitlements.fromJson({
        'plan': 'pro',
        'talkCreditSeconds': 4320,
        'talkTime': {
          'usedSeconds': 0,
          'quotaSeconds': 0,
          'creditSeconds': 4320,
          'proSeconds': 10800,
          'period': 'balance',
          'canBuy': true,
        },
      });
      expect(read.talkCreditSeconds, 4320);
      final talk = read.talkTime!;
      expect(talk.allowanceLeft, Duration.zero);
      expect(talk.credit, const Duration(hours: 1, minutes: 12));
      expect(talk.left, const Duration(hours: 1, minutes: 12));
      expect(talk.proSeconds, 10800);
      expect(talk.pro, const Duration(hours: 3));
      expect(talk.period, TalkPeriod.balance);
      expect(talk.canBuy, isTrue);

      final cached = read.toJson()['talkTime']! as Map;
      expect(cached.containsKey('resetsAt'), isFalse);
      final again = Entitlements.fromJson(read.toJson());
      expect(again.talkCreditSeconds, 4320);
      expect(again.talkTime, talk);
    });

    test('an answer cached before the balance, with a date and a month, '
        'still reads, as the balance', () {
      final read = Entitlements.fromJson({
        'plan': 'pro',
        'talkCreditSeconds': 3600,
        'talkTime': {
          'usedSeconds': 1080,
          'quotaSeconds': 1800,
          'creditSeconds': 3600,
          'resetsAt': '2027-01-01T00:00:00.000Z',
          'period': 'month',
          'canBuy': true,
        },
      });
      final talk = read.talkTime!;
      expect(talk.period, TalkPeriod.balance);
      expect(talk.proSeconds, 0);
      expect(talk.left, const Duration(hours: 1, minutes: 12));
      expect(Entitlements.fromJson(read.toJson()).talkTime, talk);
    });

    test('a proSeconds that isn’t a count reads as 0', () {
      for (final odd in [-60, 'lots', null]) {
        final read = Entitlements.fromJson({
          'plan': 'free',
          'talkTime': {
            'usedSeconds': 0,
            'quotaSeconds': 0,
            'creditSeconds': 0,
            'proSeconds': odd,
            'period': 'balance',
            'canBuy': false,
          },
        });
        expect(read.talkTime!.proSeconds, 0);
      }
    });

    test('a trial’s talk time, which a trial can’t add to', () {
      final read = Entitlements.fromJson({
        'plan': 'free',
        'talkCreditSeconds': 0,
        'talkTime': {
          'usedSeconds': 240,
          'quotaSeconds': 600,
          'creditSeconds': 0,
          'proSeconds': 10800,
          'period': 'trial',
          'canBuy': false,
        },
      });
      expect(read.talkTime!.period, TalkPeriod.trial);
      expect(read.talkTime!.canBuy, isFalse);
      expect(read.talkTime!.left, const Duration(minutes: 6));
      expect(read.talkTime!.pro, const Duration(hours: 3));
    });

    test('half an answer offers nothing for sale', () {
      final read = Entitlements.fromJson({
        'plan': 'pro',
        'talkTime': {'usedSeconds': 10, 'canBuy': true},
      });
      expect(read.talkTime, isNull);
      expect(read.talkCreditSeconds, 0);
    });

    test('without talkCreditSeconds the talk time’s credit stands in', () {
      final read = Entitlements.fromJson({
        'plan': 'pro',
        'talkTime': {
          'usedSeconds': 0,
          'quotaSeconds': 0,
          'creditSeconds': 900,
          'canBuy': true,
        },
      });
      expect(read.talkCreditSeconds, 900);
      expect(read.talkTime!.period, TalkPeriod.balance);
      expect(read.talkTime!.proSeconds, 0);
    });
  });

  group('plan terms', () {
    test(
      '/plans’ talk prices are read by length, and anything odd left out',
      () async {
        final api = HttpPlanTermsApi(
          baseUrl: Uri.parse('https://api.example.test/'),
          client: MockClient(
            (_) async => http.Response(
              jsonEncode({
                'enforced': true,
                'trialDays': 14,
                'freeNoteLimit': 20,
                'talkWebPrices': [
                  {
                    'minutes': 300,
                    'price': {'amount': 999, 'currency': 'USD'},
                  },
                  {
                    'minutes': 1500,
                    'price': {'amount': 4999, 'currency': 'USD'},
                  },
                  {
                    'minutes': 600,
                    'price': {'amount': -1, 'currency': 'USD'},
                  },
                  {'minutes': 'x'},
                ],
              }),
              200,
            ),
          ),
        );
        final answer = await api.fetch();
        expect(answer.talkWebPrices.keys, [300, 1500]);
        expect(answer.talkWebPrices[1500]!.label, r'US$49.99');
      },
    );

    test('a server from before talk time sends no talk prices', () async {
      final api = HttpPlanTermsApi(
        baseUrl: Uri.parse('https://api.example.test/'),
        client: MockClient(
          (_) async => http.Response('{"enforced":true}', 200),
        ),
      );
      expect((await api.fetch()).talkWebPrices, isEmpty);
    });

    test('they are kept, and shown only within priceKeptFor', () async {
      var clock = DateTime(2026, 12, 26, 9);
      final store = memoryStore();
      final api = FakePlanTermsApi(talkPrices: talkWebPrices());
      final terms = PlanTerms(store: store, api: api, now: () => clock);
      await terms.refreshIfStale();
      expect(terms.talkWebPrices[300]!.label, r'US$9.99');

      // A later launch reads them from the cache without asking.
      final later = PlanTerms(store: store, api: api, now: () => clock);
      later.loadCache();
      expect(later.talkWebPrices, hasLength(10));

      clock = clock.add(PlanTerms.priceKeptFor);
      expect(later.talkWebPrices, isEmpty);
    });

    test(
      'the talk sheet asks within checkEvery only when it has no prices',
      () async {
        final clock = DateTime(2026, 12, 26, 9);
        final api = FakePlanTermsApi();
        final terms = termsFor(api, now: () => clock);
        await terms.refreshIfStale();
        expect(api.calls, 1);

        // Talk time went on sale since: the sheet asks again at once.
        api.talkPrices = talkWebPrices();
        await terms.refreshForTalkPrices();
        expect(api.calls, 2);
        expect(terms.talkWebPrices, hasLength(10));

        // With prices in hand it keeps to once a day.
        await terms.refreshForTalkPrices();
        expect(api.calls, 2);
      },
    );

    test('no connection is offline; a server that said no is not', () async {
      final api = FakePlanTermsApi()
        ..failure = http.ClientException('Connection refused');
      final terms = termsFor(api);
      await terms.refreshForTalkPrices();
      expect(terms.lastAskOffline, isTrue);

      api.failure = const PlanTermsRefused(503);
      await terms.refreshForTalkPrices();
      expect(terms.lastAskOffline, isFalse);
    });

    test('no answer in time, or no socket, is offline too', () async {
      final api = FakePlanTermsApi()
        ..failure = TimeoutException('no answer', const Duration(seconds: 15));
      final terms = termsFor(api);
      await terms.refreshForTalkPrices();
      expect(terms.lastAskOffline, isTrue);

      api.failure = const FormatException('plans: not an object');
      await terms.refreshForTalkPrices();
      expect(terms.lastAskOffline, isFalse);

      api.failure = const SocketException('Network is unreachable');
      await terms.refreshForTalkPrices();
      expect(terms.lastAskOffline, isTrue);
    });

    test('a non-200 from /plans is refused, not offline', () async {
      final api = HttpPlanTermsApi(
        baseUrl: Uri.parse('https://api.example.test/'),
        client: MockClient((_) async => http.Response('', 503)),
      );
      await expectLater(api.fetch(), throwsA(isA<PlanTermsRefused>()));
    });
  });

  group('web checkout request', () {
    late List<http.Request> sent;
    late HttpBillingApi api;

    setUp(() {
      sent = [];
      api = HttpBillingApi(
        baseUrl: Uri.parse('https://api.example.test/'),
        token: () async => 'account-token',
        client: MockClient((request) async {
          sent.add(request);
          return http.Response('{"url":"https://pay.rev.cat/talk/u1"}', 200);
        }),
      );
    });

    test('a length of talk time names its sku', () async {
      await api.webCheckout(sku: Sku.talk1500);
      expect(sent.single.url.path, '/billing/web-checkout');
      expect(jsonDecode(sent.single.body), {'sku': 'talk_1500'});
      expect(
        sent.single.headers['content-type'],
        startsWith('application/json'),
      );
    });

    test('Pro keeps the empty body every server reads as Pro', () async {
      await api.webCheckout();
      expect(sent.single.body, isEmpty);
    });

    test('a refusal arrives with its code', () async {
      final refusing = HttpBillingApi(
        baseUrl: Uri.parse('https://api.example.test/'),
        token: () async => 'account-token',
        client: MockClient(
          (_) async => http.Response('{"error":"talk-needs-pro"}', 409),
        ),
      );
      await expectLater(
        refusing.webCheckout(sku: Sku.talk300),
        throwsA(
          isA<SyncRefusedException>()
              .having((e) => e.status, 'status', 409)
              .having((e) => e.code, 'code', 'talk-needs-pro'),
        ),
      );
    });
  });

  group('buying', () {
    late FakeSession session;
    late FakeBillingApi api;
    late FakePurchaseStore store;
    late LocalStore cache;
    late FakePlanTermsApi termsApi;
    late PlanTerms terms;
    late List<Uri> opened;
    late Billing billing;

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
      confirmEvery: const Duration(milliseconds: 5),
      confirmFor: const Duration(milliseconds: 60),
    );

    setUp(() {
      session = FakeSession();
      api = FakeBillingApi()..answer = proWithTalk;
      store = FakePurchaseStore()..offerList = talkOffers();
      cache = memoryStore();
      termsApi = FakePlanTermsApi(talkPrices: talkWebPrices());
      terms = termsFor(termsApi);
      opened = [];
      billing = build();
    });

    tearDown(() {
      billing.dispose();
      AppPlatform.debugTargetPlatformOverride = null;
    });

    Future<void> signIn() async {
      session.signIn('user-1');
      await settle();
    }

    group('only an account that owns Pro is sold talk time', () {
      // Talking needs Pro, and a store grants what it was paid for whoever
      // paid, so a free account or a trial must never reach a store or a
      // checkout, whatever the server's answer says.
      final refused = <String, Entitlements Function()>{
        'a free account': () =>
            entitlementsFor(talkTime: talkTimeFor(canBuy: false)),
        'a trial': () => entitlementsFor(
          trialEndsAt: DateTime.now().add(const Duration(days: 3)),
          talkTime: talkTimeFor(period: TalkPeriod.trial, canBuy: false),
        ),
        'a free account the server wrongly lets buy': () =>
            entitlementsFor(talkTime: talkTimeFor()),
        'Pro the server doesn’t let buy': () =>
            entitlementsFor(pro: true, talkTime: talkTimeFor(canBuy: false)),
      };

      for (final platform in [TargetPlatform.iOS, TargetPlatform.macOS]) {
        group(platform.name, () {
          setUp(() {
            AppPlatform.debugTargetPlatformOverride = platform;
            store.supported = platform == TargetPlatform.iOS;
          });

          for (final MapEntry(key: who, value: answer) in refused.entries) {
            test('$who is refused before any store or checkout', () async {
              api.answer = answer;
              await signIn();
              expect(billing.canBuyTalkTime, isFalse);

              final outcome = await billing.buy(Sku.talk600);

              expect((outcome as PurchaseFailed).message, Billing.talkNeedsPro);
              expect(
                store.log.where((line) => line.startsWith('buy')),
                isEmpty,
              );
              expect(api.checkoutCalls, 0);
              expect(opened, isEmpty);
            });
          }

          test('Pro, however the plan came to be Pro, is sold it', () async {
            await signIn();
            expect(billing.canBuyTalkTime, isTrue);

            await billing.buy(Sku.talk600);

            if (platform == TargetPlatform.iOS) {
              expect(store.log, contains('buy talk_600 as user-1'));
            } else {
              expect(api.checkoutSkus, [Sku.talk600]);
            }
          });

          test('an account not answered yet is asked first', () async {
            api.answer = () =>
                entitlementsFor(talkTime: talkTimeFor(canBuy: false));
            session.signIn('user-1');

            final outcome = await billing.buy(Sku.talk600);

            expect((outcome as PurchaseFailed).message, Billing.talkNeedsPro);
            expect(store.log.where((line) => line.startsWith('buy')), isEmpty);
            expect(api.checkoutCalls, 0);
          });
        });
      }
    });

    group('in a phone’s store', () {
      setUp(() => AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS);

      test(
        'the time arrives: done, nothing to say, length remembered',
        () async {
          await signIn();
          expect(billing.lastTalkMinutes, isNull);
          store.onBuy = () =>
              api.answer = () => proWithTalk(balance: const Duration(hours: 5));

          final outcome = await billing.buy(Sku.talk300);

          expect(outcome, isA<PurchaseCompleted>());
          expect(store.log, contains('buy talk_300 as user-1'));
          expect(billing.notice, isNull);
          expect(billing.entitlements!.talkCreditSeconds, 18000);
          expect(billing.lastTalkMinutes, 300);
          expect(billing.activity, BillingActivity.idle);
        },
      );

      test('paid but not arrived yet: says it is on its way', () async {
        await signIn();
        final outcome = await billing.buy(Sku.talk600);
        expect(outcome, isA<PurchaseCompleted>());
        expect(billing.notice, contains('payment has gone through'));
        expect(billing.lastTalkMinutes, 600);
      });

      test('waiting for approval says so', () async {
        await signIn();
        store.next = const PurchasePending();
        final outcome = await billing.buy(Sku.talk900);
        expect(outcome, isA<PurchasePending>());
        expect(billing.notice, contains('waiting for approval'));
        expect(billing.lastTalkMinutes, isNull);
      });

      test('a failure is passed on, and remembers no length', () async {
        await signIn();
        store.next = const PurchaseFailed('Something went wrong.');
        final outcome = await billing.buy(Sku.talk900);
        expect(outcome, isA<PurchaseFailed>());
        expect(billing.lastTalkMinutes, isNull);
        expect(billing.notice, isNull);
      });

      test('a cancel is nothing at all', () async {
        await signIn();
        store.next = const PurchaseCancelled();
        final outcome = await billing.buy(Sku.talk900);
        expect(outcome, isA<PurchaseCancelled>());
        expect(billing.notice, isNull);
        expect(billing.lastTalkMinutes, isNull);
      });

      test('signed out, nothing is sold', () async {
        final outcome = await billing.buy(Sku.talk1500);
        expect(outcome, isA<PurchaseFailed>());
        expect(store.log.where((line) => line.startsWith('buy')), isEmpty);
      });

      test('the store’s prices are the talk prices', () async {
        await signIn();
        await billing.loadTalkPrices();
        expect(billing.talkPrice(Sku.talk300), r'$9.99');
        expect(billing.talkPrice(Sku.talk3000), r'$99.99');
        expect(billing.talkPricesOffline, isFalse);
        expect(billing.canBuyTalkTime, isTrue);
        expect(billing.talkLengths, [for (var m = 300; m <= 3000; m += 300) m]);
      });

      test(
        'a length that costs as much as a longer one is not offered',
        () async {
          store.offerList = unevenTalkOffers();
          await signIn();
          await billing.loadTalkPrices();
          expect(billing.talkLengths, [
            for (var m = 300; m <= 3000; m += 300)
              if (m != 1200 && m != 2400 && m != 2700) m,
          ]);
        },
      );

      test('nor one that costs more than a longer one', () async {
        store.offerList = [
          for (final offer in talkOffers())
            if (offer.sku == Sku.talk900)
              unevenTalkOffer(Sku.talk900, 3000)
            else
              offer,
        ];
        await signIn();
        await billing.loadTalkPrices();
        expect(billing.talkLengths, isNot(contains(900)));
        expect(billing.talkLengths, hasLength(9));
      });

      test('a length the store gave no price for stays', () async {
        store.offerList = [
          for (final offer in unevenTalkOffers())
            if (offer.sku == Sku.talk2400)
              StoreOffer(sku: offer.sku, price: offer.price)
            else
              offer,
        ];
        await signIn();
        await billing.loadTalkPrices();
        expect(billing.talkLengths, contains(2400));
        expect(billing.talkLengths, isNot(contains(2700)));
      });

      test('a length with no price is no gap for the ones below it', () async {
        store.offerList = [
          for (final offer in unevenTalkOffers())
            if (offer.sku == Sku.talk2700)
              StoreOffer(sku: offer.sku, price: offer.price)
            else
              offer,
        ];
        await signIn();
        await billing.loadTalkPrices();
        expect(billing.talkLengths, contains(2700));
        expect(
          billing.talkLengths,
          isNot(contains(2400)),
          reason: '40 h still costs what 50 h does',
        );
      });

      test(
        'a store out of reach is offline; one that failed otherwise is not',
        () async {
          await signIn();
          store.offersFailure = const StoreOfflineException();
          await billing.loadTalkPrices();
          expect(billing.talkPrice(Sku.talk300), isNull);
          expect(billing.talkPricesOffline, isTrue);

          store.offersFailure = Exception('the store said no');
          await billing.loadTalkPrices();
          expect(billing.talkPricesOffline, isFalse);
          expect(billing.offersFailed, isTrue);
        },
      );

      test('the last length is kept on the device across launches', () async {
        await signIn();
        store.onBuy = () =>
            api.answer = () => proWithTalk(balance: const Duration(hours: 20));
        await billing.buy(Sku.talk1200);
        billing.dispose();
        billing = build();
        expect(billing.lastTalkMinutes, 1200);
      });

      test('a trial can’t buy; the account says so', () async {
        api.answer = () => entitlementsFor(
          talkTime: talkTimeFor(period: TalkPeriod.trial, canBuy: false),
        );
        await signIn();
        expect(billing.canBuyTalkTime, isFalse);
      });

      test('restoring stays Pro only', () async {
        await signIn();
        store.owned = {Sku.proLifetime};
        await billing.restore();
        expect(store.log, contains('restore as user-1'));
      });
    });

    group('on a computer', () {
      setUp(() {
        AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
        store.supported = false;
      });

      test('the server’s prices are the talk prices', () async {
        await signIn();
        await billing.loadTalkPrices();
        expect(billing.talkPrice(Sku.talk300), r'US$9.99');
        expect(billing.talkPrice(Sku.talk3000), r'US$99.99');
        expect(billing.canBuyTalkTime, isTrue);
        expect(billing.talkLengths, [for (var m = 300; m <= 3000; m += 300) m]);
      });

      test('no connection to the server is offline', () async {
        termsApi.failure = http.ClientException('Connection refused');
        await signIn();
        await billing.loadTalkPrices();
        expect(billing.talkPrice(Sku.talk300), isNull);
        expect(billing.talkPricesOffline, isTrue);
      });

      test('a length opens its own checkout and says nothing itself', () async {
        await signIn();
        final outcome = await billing.buy(Sku.talk300);
        expect(outcome, isA<PurchaseOpened>());
        expect(api.checkoutSkus, [Sku.talk300]);
        expect(opened, [api.checkoutUrl]);
        expect(billing.notice, isNull);
      });

      test('coming back waits for the time, then stops waiting', () async {
        await signIn();
        await billing.buy(Sku.talk300);
        api.answer = () => proWithTalk(balance: const Duration(hours: 5));

        await billing.refreshIfStale();

        expect(billing.entitlements!.talkCreditSeconds, 5 * 3600);
        expect(billing.lastTalkMinutes, 300);
        final asked = api.calls;
        await billing.refreshIfStale();
        expect(api.calls, asked, reason: 'no checkout is waiting any more');
      });

      test('coming back before the time keeps waiting for it', () async {
        await signIn();
        await billing.buy(Sku.talk300);
        await billing.refreshIfStale();
        expect(billing.lastTalkMinutes, isNull);

        api.answer = () => proWithTalk(balance: const Duration(hours: 5));
        await billing.refreshIfStale();
        expect(billing.lastTalkMinutes, 300);
      });

      test('Pro waits on its own return the way it did', () async {
        api.answer = entitlementsFor;
        await signIn();
        final outcome = await billing.buy(Sku.proLifetime);
        expect(outcome, isA<PurchaseOpened>());
        expect(api.checkoutSkus, [Sku.proLifetime]);
        expect(billing.notice, contains('Finish the purchase in your browser'));
        api.answer = () => entitlementsFor(pro: true);
        await billing.refreshIfStale();
        expect(billing.notice, isNull);
      });

      test('an account without Pro is told talk time comes with Pro', () async {
        await signIn();
        api.checkoutFailure = const SyncRefusedException(
          409,
          'talk-needs-pro',
          {'error': 'talk-needs-pro'},
        );
        final outcome = await billing.buy(Sku.talk1500);
        expect(outcome, isA<PurchaseFailed>());
        expect((outcome as PurchaseFailed).message, Billing.talkNeedsPro);
        expect(opened, isEmpty);
      });

      test('a server not selling talk time says so', () async {
        await signIn();
        api.checkoutFailure = const SyncRefusedException(404, 'talk-time-off', {
          'error': 'talk-time-off',
        });
        final outcome = await billing.buy(Sku.talk1500);
        expect((outcome as PurchaseFailed).message, Billing.talkTimeOff);
      });

      test('any other refusal is the plain checkout failure', () async {
        await signIn();
        api.checkoutFailure = const SyncRefusedException(400, 'bad-sku', {});
        final outcome = await billing.buy(Sku.talk1500);
        expect(
          (outcome as PurchaseFailed).message,
          contains('Secure checkout is not available'),
        );
      });

      test('the packs still aren’t sold on a computer', () async {
        await signIn();
        final outcome = await billing.buy(Sku.storage5gb);
        expect(outcome, isA<PurchaseFailed>());
        expect(api.checkoutCalls, 0);
      });

      test('a checkout waiting for one account is dropped when another '
          'signs in: its bought time is not the purchase', () async {
        await signIn();
        await billing.buy(Sku.talk300);

        api.answer = () => proWithTalk(balance: const Duration(hours: 5));
        session.signIn('user-2');
        await settle();
        await billing.refreshIfStale();

        expect(billing.entitlements!.talkCreditSeconds, 5 * 3600);
        expect(billing.lastTalkMinutes, isNull);
        final asked = api.calls;
        await billing.refreshIfStale();
        expect(api.calls, asked, reason: 'nothing waits for user-2');
      });

      test('signing out drops a waiting checkout: signed in again, '
          'nothing waits', () async {
        await signIn();
        await billing.buy(Sku.talk300);

        session.userId = null;
        session.notifyListeners();
        await settle();
        await signIn();
        final asked = api.calls;
        await billing.refreshIfStale();
        expect(
          api.calls,
          asked,
          reason: 'the answer is fresh, and nothing waits',
        );
        expect(billing.lastTalkMinutes, isNull);
      });

      test('a checkout opened before the account answered waits for new '
          'time, not the time already there', () async {
        api.answer = () => proWithTalk(balance: const Duration(hours: 2));
        api.adoptFailure = Exception('offline');
        api.entitlementsFailure = Exception('offline');
        await signIn();
        expect(billing.entitlements, isNull);

        api.adoptFailure = null;
        api.entitlementsFailure = null;
        await billing.buy(Sku.talk300);
        await billing.refreshIfStale();
        expect(billing.entitlements!.talkCreditSeconds, 2 * 3600);
        expect(billing.lastTalkMinutes, isNull);

        api.answer = () => proWithTalk(balance: const Duration(hours: 7));
        await billing.refreshIfStale();
        expect(billing.lastTalkMinutes, 300);
      });

      test('another account signing in while the time before is asked for '
          'opens no checkout', () async {
        api.adoptFailure = Exception('offline');
        api.entitlementsFailure = Exception('offline');
        await signIn();
        api.adoptFailure = null;
        api.entitlementsFailure = null;
        api.answer = () {
          if (session.userId == 'user-1') session.signIn('user-2');
          return proWithTalk();
        };

        final outcome = await billing.buy(Sku.talk300);

        expect(outcome, isA<PurchaseFailed>());
        expect(api.checkoutCalls, 0);
        expect(opened, isEmpty);
      });

      test('signed out, a computer asks for an account first', () async {
        final outcome = await billing.buy(Sku.talk1500);
        expect(
          (outcome as PurchaseFailed).message,
          contains('Talk time is added to your Kapy Notes account'),
        );
      });
    });
  });
}
