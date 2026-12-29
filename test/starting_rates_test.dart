import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kapy_notes/calc/engine.dart';
import 'package:kapy_notes/calc/lexer.dart';
import 'package:kapy_notes/data/engine_provider.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/rates.dart';
import 'package:kapy_notes/data/starting_rates.dart';

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'starting-rates-test.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;
}

/// The app's own calculator over [rates], as a launch builds it.
EngineProvider _calculator(_MemoryStore store, RatesRepository rates) {
  rates.loadCache();
  final engines = EngineProvider(
    rates,
    LayoutPrefs(store),
    () => DateTime(2026, 12, 29),
  );
  addTearDown(engines.dispose);
  addTearDown(rates.dispose);
  return engines;
}

/// Each answered line of [body] by its text.
Map<String, String> _answers(EngineProvider engines, String body) {
  final lines = body.split('\n');
  return {
    for (final MapEntry(:key, :value)
        in engines.engine.evaluateDocument(body).entries)
      lines[key]: value.text,
  };
}

double _number(String answer) =>
    double.parse(answer.split(' ').first.replaceAll(',', ''));

const _trip = 'Flights: €412\neSIM: ₹1,299\n\nTotal';
const _stay = 'flights = 412 eur\nnightly = 128 eur\nnightly * 7\ntotal';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('a new install that cannot reach the rate services', () {
    late _MemoryStore store;
    late List<Uri> requests;
    late RatesRepository rates;
    late EngineProvider engines;

    setUp(() {
      store = _MemoryStore();
      requests = [];
      rates = RatesRepository(
        store,
        client: MockClient((request) async {
          requests.add(request.url);
          throw http.ClientException('offline', request.url);
        }),
      );
    });

    test('answers money from the starting rates', () {
      engines = _calculator(store, rates);

      final trip = _answers(engines, _trip);
      expect(trip['Flights: €412'], '412.00 EUR');
      expect(trip['eSIM: ₹1,299'], '1,299.00 INR');
      expect(trip['Total'], endsWith(' USD'));
      expect(
        _number(trip['Total']!),
        closeTo(
          412 / startingRatesPerUsd['EUR']! +
              1299 / startingRatesPerUsd['INR']!,
          0.01,
        ),
      );
      expect(_answers(engines, 'dinner = 80 gbp'), {
        'dinner = 80 gbp': '80.00 GBP',
      });
      expect(_answers(engines, _stay)['total'], '1,308.00 EUR');
    });

    test('keeps them through a failed fetch and stores nothing', () async {
      engines = _calculator(store, rates);

      expect(rates.isStale, isTrue);
      await rates.initialize();

      expect(requests, [
        RatesRepository.frankfurterEndpoint,
        RatesRepository.exchangeRateApiEndpoint,
      ]);
      expect(rates.rates, startingRatesPerUsd);
      expect(store.data, isNot(contains(RatesRepository.storeKey)));
    });

    test("dates them by the table's own day", () {
      engines = _calculator(store, rates);

      final day = DateTime.parse(startingRatesDate);
      expect(rates.refreshedDate, startsWith(startingRatesDate.substring(8)));
      expect(rates.refreshedDate, endsWith(' ${day.year}'));
      expect(rates.attributionRequired, isFalse);
      expect(
        engines.engine.evaluateDocumentWithSummary('€412\n₹1,299').totalDetail,
        contains('(rates of ${rates.refreshedDate})'),
      );
    });
  });

  test('the first fetch replaces the starting rates', () async {
    final store = _MemoryStore();
    final requests = <Uri>[];
    // Twice the starting table's rates, so no answer can come from both.
    final fetched = {
      for (final MapEntry(:key, :value) in startingRatesPerUsd.entries)
        if (const {'EUR', 'GBP', 'INR', 'JPY'}.contains(key) ||
            key.startsWith('A') ||
            key.startsWith('B'))
          key: value * 2,
    };
    final rates = RatesRepository(
      store,
      client: MockClient((request) async {
        requests.add(request.url);
        return http.Response(
          jsonEncode([
            for (final MapEntry(:key, :value) in fetched.entries)
              {
                'date': '2027-01-04',
                'base': 'USD',
                'quote': key,
                'rate': value,
              },
          ]),
          200,
        );
      }),
    );
    final engines = _calculator(store, rates);
    final before = _number(_answers(engines, '€412 in usd')['€412 in usd']!);

    await rates.initialize();

    expect(requests, [RatesRepository.frankfurterEndpoint]);
    expect(rates.rates, {'USD': 1, ...fetched});
    expect(store.data, contains(RatesRepository.storeKey));
    expect(rates.isStale, isFalse);
    expect(
      _number(_answers(engines, '€412 in usd')['€412 in usd']!),
      closeTo(before / 2, 0.01),
    );
  });

  test('rates already on the device are read as they were', () async {
    final store = _MemoryStore();
    final stored = RateSnapshot(
      base: 'USD',
      date: '01 Sep 2026',
      fetchedAt: DateTime.now(),
      rates: const {'EUR': 0.5},
      provider: RateProvider.frankfurter,
    ).toJson();
    store.data[RatesRepository.storeKey] = stored;
    var requests = 0;
    final rates = RatesRepository(
      store,
      client: MockClient((_) async {
        requests++;
        return http.Response('{}', 500);
      }),
    );
    final engines = _calculator(store, rates);

    await rates.initialize();

    expect(requests, 0);
    expect(rates.rates, {'EUR': 0.5});
    expect(store.data[RatesRepository.storeKey], same(stored));
    expect(_answers(engines, '80 gbp'), {'80 gbp': '80'});
  });

  test('the starting rates hold every currency the app counts on', () {
    final rates = RatesRepository(_MemoryStore())..loadCache();
    addTearDown(rates.dispose);

    expect(
      rates.rates.keys,
      containsAll({
        'USD',
        'EUR',
        'GBP',
        'JPY',
        'INR',
        ...currencySymbolCodes.values,
      }),
    );
    expect(rates.rates.keys, everyElement(isIn(isoCurrencyCodes)));
    expect(
      rates.rates.values,
      everyElement(allOf(greaterThan(0), lessThan(double.infinity))),
    );
  });

  test('codes that are words stay words with the starting rates', () {
    final rates = RatesRepository(_MemoryStore())..loadCache();
    addTearDown(rates.dispose);
    final registry = CalcEngine(ratesPerUsd: rates.rates).registry;

    for (final code in wordLikeCurrencyCodes) {
      expect(registry.isCurrency(code.toLowerCase()), isFalse, reason: code);
    }
    expect(registry.isCurrency('TRY'), isTrue);
    for (final word in ['link', 'dot', 'near', 'sol']) {
      expect(registry.isCurrency(word), isFalse, reason: word);
    }
  });
}
