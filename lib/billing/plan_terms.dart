import 'dart:async';
import 'dart:convert';
import 'dart:io' show SocketException;

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../data/local_store.dart';

/// A price as the contract's `WebPrice` puts it: [amount] in the currency's
/// smallest unit, 2400 for $24.00, and an upper-case ISO 4217 [currency].
@immutable
class WebPrice {
  const WebPrice({required this.amount, required this.currency});

  final int amount;
  final String currency;

  /// Null for anything that is not a whole, positive amount in a currency
  /// named by three capital letters: a price that can only be guessed at is
  /// not shown at all.
  static WebPrice? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final amount = raw['amount'];
    final currency = raw['currency'];
    if (amount is! int || amount <= 0) return null;
    if (currency is! String || !RegExp(r'^[A-Z]{3}$').hasMatch(currency)) {
      return null;
    }
    return WebPrice(amount: amount, currency: currency);
  }

  Map<String, Object?> toJson() => {'amount': amount, 'currency': currency};

  /// "US$24", or "US$23.50". Always named as US dollars, because the
  /// checkout may show the buyer's own currency and a bare "$" would read
  /// as theirs. Another currency, which the server does not send today,
  /// reads "24 EUR".
  String get label {
    final whole = amount ~/ 100;
    final cents = amount % 100;
    final number = cents == 0
        ? '$whole'
        : '$whole.${cents.toString().padLeft(2, '0')}';
    return currency == 'USD' ? 'US\$$number' : '$number $currency';
  }

  @override
  bool operator ==(Object other) =>
      other is WebPrice && other.amount == amount && other.currency == currency;

  @override
  int get hashCode => Object.hash(amount, currency);
}

/// What the server tells anybody who asks about plans. Mirrors `PlanTerms` in
/// the contract.
class PlanTermsAnswer {
  const PlanTermsAnswer({
    required this.enforced,
    required this.trialDays,
    required this.freeNoteLimit,
    this.devicePlaces,
    this.deviceWebPrice,
    this.proWebPrice,
    this.talkWebPrices = const {},
  });

  final bool enforced;
  final int trialDays;
  final int freeNoteLimit;

  /// How many devices Pro syncs on, present only while the server limits
  /// devices; null while it doesn't, and from a server older than the limit.
  final int? devicePlaces;

  /// One more device on the web, present only while the server limits
  /// devices.
  final WebPrice? deviceWebPrice;

  /// Pro Lifetime on the web, or null from a server older than it.
  final WebPrice? proWebPrice;

  /// Each length of talk time's web price, by its minutes. Empty while talk
  /// time is not on sale, and from a server older than it.
  final Map<int, WebPrice> talkWebPrices;
}

/// `/plans` answered, but not with an answer: the server is up and said no,
/// which is not the same as this device being offline.
class PlanTermsRefused implements Exception {
  const PlanTermsRefused(this.status);

  final int status;

  @override
  String toString() => 'plans answered $status';
}

/// Reads the contract's `talkWebPrices`, a list of `{minutes, price}`, into
/// prices by minutes. Anything that can only be guessed at is left out.
Map<int, WebPrice> talkWebPricesFrom(Object? raw) {
  if (raw is! List) return const {};
  return {
    for (final entry in raw)
      if (entry is Map &&
          entry['minutes'] is int &&
          (entry['minutes'] as int) > 0 &&
          WebPrice.tryParse(entry['price']) != null)
        entry['minutes'] as int: WebPrice.tryParse(entry['price'])!,
  };
}

List<Map<String, Object?>> _talkWebPricesJson(Map<int, WebPrice> prices) => [
  for (final MapEntry(:key, :value) in prices.entries)
    {'minutes': key, 'price': value.toJson()},
];

/// `GET /plans`: unauthenticated, and the same answer for everybody.
abstract class PlanTermsApi {
  Future<PlanTermsAnswer> fetch();
}

class HttpPlanTermsApi implements PlanTermsApi {
  HttpPlanTermsApi({required Uri baseUrl, http.Client? client})
    : _url = baseUrl.resolve('plans'),
      _client = client ?? http.Client();

  final Uri _url;
  final http.Client _client;

  @override
  Future<PlanTermsAnswer> fetch() async {
    // No token and no device id: the answer is the same for everybody, and
    // the privacy policy says this request carries nothing about anyone.
    final response = await _client
        .get(_url, headers: const {'accept': 'application/json'})
        .timeout(const Duration(seconds: 15));
    if (response.statusCode != 200) {
      throw PlanTermsRefused(response.statusCode);
    }
    final body = jsonDecode(response.body);
    if (body is! Map) throw const FormatException('plans: not an object');
    final days = body['trialDays'];
    final limit = body['freeNoteLimit'];
    final places = body['devicePlaces'];
    return PlanTermsAnswer(
      enforced: body['enforced'] == true,
      trialDays: days is int && days > 0 ? days : PlanTerms.defaultTrialDays,
      freeNoteLimit: limit is int && limit > 0
          ? limit
          : PlanTerms.defaultFreeNoteLimit,
      devicePlaces: places is int && places > 0 ? places : null,
      deviceWebPrice: WebPrice.tryParse(body['deviceWebPrice']),
      proWebPrice: WebPrice.tryParse(body['proWebPrice']),
      talkWebPrices: talkWebPricesFrom(body['talkWebPrices']),
    );
  }
}

/// This device's copy of the plan terms, and its own fourteen days.
///
/// Signed out there is no account to ask, and the note limit is the one Pro
/// feature that works without one, so the device keeps a trial of its own.
/// Its clock starts where the server's does — the first time this device
/// learns plans are enforced, from `/plans` or from an account's answer — and
/// not the day it was installed, or every install made before launch would
/// have spent its fortnight while it already had everything.
///
/// Signed in, the account's answer wins; this is only the signed-out rule.
class PlanTerms extends ChangeNotifier {
  PlanTerms({
    required LocalStore store,
    required PlanTermsApi api,
    DateTime Function()? now,
    this.checkEvery = const Duration(hours: 24),
  }) : _store = store,
       _api = api,
       _now = now ?? DateTime.now;

  static const String _key = 'plans.v1';

  /// `TRIAL_DAYS` and `FREE_NOTE_LIMIT`, until the server has said otherwise.
  static const int defaultTrialDays = 14;
  static const int defaultFreeNoteLimit = 20;

  final LocalStore _store;
  final PlanTermsApi _api;
  final DateTime Function() _now;

  /// How often to ask: while signed out, and on a computer signed in too,
  /// for [proWebPrice]. The privacy policy says "about once a day", so it
  /// must not become more often than that.
  final Duration checkEvery;

  /// How long a price heard from the server is shown for without hearing it
  /// again. Past this the Pro page says the price is shown at checkout, as
  /// it does with no answer at all.
  static const Duration priceKeptFor = Duration(days: 3);

  bool _loaded = false;
  bool _enforced = false;
  DateTime? _enforcedSince;
  int _trialDays = defaultTrialDays;
  int _freeNoteLimit = defaultFreeNoteLimit;
  DateTime? _checkedAt;
  int? _devicePlaces;
  WebPrice? _deviceWebPrice;
  WebPrice? _proWebPrice;
  Map<int, WebPrice> _talkWebPrices = const {};
  Future<void>? _asking;
  bool _lastAskOffline = false;

  /// Whether plans were enforced when this device last heard.
  bool get enforced => _enforced;

  int get freeNoteLimit => _freeNoteLimit;
  int get trialDays => _trialDays;

  /// How many devices Pro syncs on, while the server limited devices when
  /// this device last heard; null while it didn't. For saying so with no
  /// account to ask: signed in, the account's own answer says it.
  int? get devicePlaces => _devicePlaces;

  /// What one more device costs on the web, as the server last said within
  /// [priceKeptFor], or null.
  WebPrice? get deviceWebPrice {
    final checked = _checkedAt;
    if (checked == null || _now().difference(checked) >= priceKeptFor) {
      return null;
    }
    return _deviceWebPrice;
  }

  /// What Pro Lifetime costs on the web, as the server last said within
  /// [priceKeptFor], or null.
  WebPrice? get proWebPrice {
    final checked = _checkedAt;
    if (checked == null || _now().difference(checked) >= priceKeptFor) {
      return null;
    }
    return _proWebPrice;
  }

  /// Each length of talk time's web price, by its minutes, as the server
  /// last said within [priceKeptFor]. Empty otherwise.
  Map<int, WebPrice> get talkWebPrices {
    final checked = _checkedAt;
    if (checked == null || _now().difference(checked) >= priceKeptFor) {
      return const {};
    }
    return _talkWebPrices;
  }

  /// Whether this device is asking the server right now.
  bool get asking => _asking != null;

  /// Whether the last ask never reached the server: no connection, or no
  /// answer in time. A server that answered with an error is not offline.
  bool get lastAskOffline => _lastAskOffline;

  /// When this device's own fourteen days end, or null before they start.
  DateTime? get deviceTrialEndsAt =>
      _enforcedSince?.add(Duration(days: _trialDays));

  /// Whether the signed-out note limit applies now: plans are enforced and
  /// this device's own fourteen days are over.
  bool get limitApplies {
    final ends = deviceTrialEndsAt;
    return _enforced && ends != null && !_now().isBefore(ends);
  }

  /// Reads what the last run learned. After the store has loaded.
  void loadCache() {
    if (_loaded) return;
    _loaded = true;
    final raw = _store.read<Map<String, Object?>>(_key);
    if (raw == null) return;
    _enforced = raw['enforced'] == true;
    _enforcedSince = _date(raw['enforcedSince']);
    _checkedAt = _date(raw['checkedAt']);
    final days = raw['trialDays'];
    final limit = raw['freeNoteLimit'];
    if (days is int && days > 0) _trialDays = days;
    if (limit is int && limit > 0) _freeNoteLimit = limit;
    final places = raw['devicePlaces'];
    _devicePlaces = places is int && places > 0 ? places : null;
    _deviceWebPrice = WebPrice.tryParse(raw['deviceWebPrice']);
    _proWebPrice = WebPrice.tryParse(raw['proWebPrice']);
    _talkWebPrices = talkWebPricesFrom(raw['talkWebPrices']);
    notifyListeners();
  }

  /// Asks the server, unless this device asked within [checkEvery]. Quiet on
  /// failure: the answer from last time, or none, is the right one to keep.
  Future<void> refreshIfStale() {
    loadCache();
    final checked = _checkedAt;
    if (checked != null && _now().difference(checked) < checkEvery) {
      return Future.value();
    }
    return _askNow();
  }

  /// For the talk time sheet on a computer, which shows each length's web
  /// price to an account that owns Pro: asks as [refreshIfStale] does, and
  /// also within [checkEvery] when there are no talk prices to show. Opening
  /// the sheet is what asks, so this is no more often than somebody opens
  /// it without prices: its first time, or after [priceKeptFor].
  Future<void> refreshForTalkPrices() {
    loadCache();
    if (talkWebPrices.isNotEmpty) return refreshIfStale();
    return _askNow();
  }

  Future<void> _askNow() {
    final asking = _asking;
    if (asking != null) return asking;
    final ask = _ask().whenComplete(() => _asking = null);
    _asking = ask;
    return ask;
  }

  Future<void> _ask() async {
    try {
      final answer = await _api.fetch();
      _checkedAt = _now();
      _lastAskOffline = false;
      _trialDays = answer.trialDays;
      _freeNoteLimit = answer.freeNoteLimit;
      _devicePlaces = answer.devicePlaces;
      _deviceWebPrice = answer.deviceWebPrice;
      _proWebPrice = answer.proWebPrice;
      _talkWebPrices = answer.talkWebPrices;
      _record(answer.enforced);
    } catch (error) {
      debugPrint('KapyNotes: could not read the plan terms: $error');
      _lastAskOffline =
          error is http.ClientException ||
          error is SocketException ||
          error is TimeoutException;
    }
  }

  /// An account's answer showed plans are enforced — it carried a trial or a
  /// note limit — which starts this device's clock if nothing had yet, so
  /// signing out later does not hand out a fresh fortnight.
  void noteEnforced() {
    loadCache();
    if (_enforced && _enforcedSince != null) return;
    _record(true);
  }

  void _record(bool enforced) {
    _enforced = enforced;
    if (enforced) _enforcedSince ??= _now();
    _save();
    notifyListeners();
  }

  void _save() => _store.put(_key, {
    'enforced': _enforced,
    'enforcedSince': _enforcedSince?.millisecondsSinceEpoch,
    'checkedAt': _checkedAt?.millisecondsSinceEpoch,
    'trialDays': _trialDays,
    'freeNoteLimit': _freeNoteLimit,
    'devicePlaces': ?_devicePlaces,
    'deviceWebPrice': ?_deviceWebPrice?.toJson(),
    'proWebPrice': ?_proWebPrice?.toJson(),
    if (_talkWebPrices.isNotEmpty)
      'talkWebPrices': _talkWebPricesJson(_talkWebPrices),
  });

  static DateTime? _date(Object? value) =>
      value is int ? DateTime.fromMillisecondsSinceEpoch(value) : null;
}
