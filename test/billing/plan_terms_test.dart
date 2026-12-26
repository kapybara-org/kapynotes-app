import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kapy_notes/billing/plan_terms.dart';
import 'package:kapy_notes/data/local_store.dart';

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'plan-terms-test.json');
  @override
  Future<void> load() async {}
  @override
  Future<void> flush() async {}
  @override
  void put(String key, Object? value) => data[key] = value;
}

class _FakeTermsApi implements PlanTermsApi {
  bool enforced = false;
  bool fail = false;
  int calls = 0;
  WebPrice? price;

  @override
  Future<PlanTermsAnswer> fetch() async {
    calls++;
    if (fail) throw Exception('offline');
    return PlanTermsAnswer(
      enforced: enforced,
      trialDays: 14,
      freeNoteLimit: 5,
      proWebPrice: price,
    );
  }
}

void main() {
  late _MemoryStore store;
  late _FakeTermsApi api;
  late DateTime clock;

  PlanTerms build() => PlanTerms(store: store, api: api, now: () => clock);

  setUp(() {
    store = _MemoryStore();
    api = _FakeTermsApi();
    clock = DateTime.utc(2026, 10, 1, 9);
  });

  test(
    'before launch nothing applies, however long the app has been here',
    () async {
      final terms = build();
      await terms.refreshIfStale();
      clock = clock.add(const Duration(days: 90));
      expect(terms.enforced, isFalse);
      expect(terms.deviceTrialEndsAt, isNull);
      expect(terms.limitApplies, isFalse);
    },
  );

  test(
    'the fortnight starts when this device hears plans are enforced',
    () async {
      final terms = build();
      await terms.refreshIfStale();
      clock = clock.add(const Duration(days: 40));
      api.enforced = true;
      await terms.refreshIfStale();
      final heard = clock;

      expect(terms.deviceTrialEndsAt, heard.add(const Duration(days: 14)));
      expect(terms.limitApplies, isFalse);
      clock = heard.add(const Duration(days: 14));
      expect(terms.limitApplies, isTrue);
    },
  );

  test('it asks about once a day, and never twice at once', () async {
    final terms = build();
    await Future.wait([terms.refreshIfStale(), terms.refreshIfStale()]);
    await terms.refreshIfStale();
    expect(api.calls, 1);

    clock = clock.add(const Duration(hours: 25));
    await terms.refreshIfStale();
    expect(api.calls, 2);
  });

  test(
    'a failed check keeps what was known, and tries again next time',
    () async {
      api.enforced = true;
      final terms = build();
      await terms.refreshIfStale();
      final ends = terms.deviceTrialEndsAt;

      api.fail = true;
      clock = clock.add(const Duration(days: 2));
      await terms.refreshIfStale();
      expect(terms.enforced, isTrue);
      expect(terms.deviceTrialEndsAt, ends);
      await terms.refreshIfStale();
      expect(api.calls, 3, reason: 'a failure is not a check');
    },
  );

  test('an account showing plans are enforced starts the clock once', () {
    final terms = build();
    terms.noteEnforced();
    final first = terms.deviceTrialEndsAt;
    clock = clock.add(const Duration(days: 5));
    terms.noteEnforced();
    expect(terms.deviceTrialEndsAt, first, reason: 'never restarted');
  });

  test('what was learned survives a relaunch', () async {
    api.enforced = true;
    await build().refreshIfStale();
    final again = build()..loadCache();
    expect(again.enforced, isTrue);
    // Read back in local time; the same instant is what matters.
    expect(
      again.deviceTrialEndsAt!.isAtSameMomentAs(
        clock.add(const Duration(days: 14)),
      ),
      isTrue,
    );
    await again.refreshIfStale();
    expect(api.calls, 1, reason: 'checked today already');
  });

  group('Pro\'s web price', () {
    const usd24 = WebPrice(amount: 2400, currency: 'USD');

    Future<PlanTermsAnswer> answer(Object body) => HttpPlanTermsApi(
      baseUrl: Uri.parse('https://api.example/'),
      client: MockClient((request) async {
        // Signed in or out, the same request: nothing about the person.
        expect(request.method, 'GET');
        expect(request.url.toString(), 'https://api.example/plans');
        expect(request.headers, {'accept': 'application/json'});
        return http.Response(jsonEncode(body), 200);
      }),
    ).fetch();

    test('is read from /plans, with no token', () async {
      final read = await answer({
        'enforced': true,
        'trialDays': 14,
        'freeNoteLimit': 20,
        'proWebPrice': {'amount': 2400, 'currency': 'USD'},
      });
      expect(read.proWebPrice, usd24);
      expect(read.freeNoteLimit, 20);
    });

    test('is absent from a server older than it', () async {
      final read = await answer({
        'enforced': true,
        'trialDays': 14,
        'freeNoteLimit': 20,
      });
      expect(read.proWebPrice, isNull);
      expect(read.enforced, isTrue);
    });

    test('is left out when it could only be guessed at', () async {
      for (final price in [
        {'amount': 24.5, 'currency': 'USD'},
        {'amount': 0, 'currency': 'USD'},
        {'amount': 2400, 'currency': 'usd'},
        {'amount': 2400},
        '\$24',
      ]) {
        final read = await answer({
          'enforced': true,
          'trialDays': 14,
          'freeNoteLimit': 20,
          'proWebPrice': price,
        });
        expect(read.proWebPrice, isNull, reason: '$price');
      }
    });

    test('names US dollars, so nobody reads it as their own', () {
      expect(usd24.label, r'US$24');
      expect(const WebPrice(amount: 2350, currency: 'USD').label, r'US$23.50');
      expect(const WebPrice(amount: 2405, currency: 'USD').label, r'US$24.05');
      expect(const WebPrice(amount: 2400, currency: 'EUR').label, '24 EUR');
    });

    test('is kept across a relaunch, and only while it is fresh', () async {
      api.price = usd24;
      await build().refreshIfStale();
      final again = build()..loadCache();
      expect(again.proWebPrice, usd24);

      clock = clock.add(const Duration(days: 2));
      expect(again.proWebPrice, usd24);
      clock = clock.add(const Duration(days: 1));
      expect(again.proWebPrice, isNull, reason: 'three days without hearing');
    });

    test(
      'a check that fails keeps the price only as long as it is fresh',
      () async {
        api.price = usd24;
        final terms = build();
        await terms.refreshIfStale();
        api.fail = true;
        clock = clock.add(const Duration(days: 1));
        await terms.refreshIfStale();
        expect(terms.proWebPrice, usd24);
        clock = clock.add(const Duration(days: 2));
        await terms.refreshIfStale();
        expect(terms.proWebPrice, isNull);
      },
    );

    test('goes when the server stops sending it', () async {
      api.price = usd24;
      final terms = build();
      await terms.refreshIfStale();
      api.price = null;
      clock = clock.add(const Duration(days: 1));
      await terms.refreshIfStale();
      expect(terms.proWebPrice, isNull);
    });
  });
}
