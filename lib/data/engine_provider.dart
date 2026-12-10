import 'package:flutter/foundation.dart';

import '../calc/engine.dart';
import '../calc/format.dart';
import '../calc/highlight.dart';
import 'layout_prefs.dart';
import 'rates.dart';

/// Keeps a [CalcEngine] in step with the current exchange rates, the number
/// system the user has chosen and the device region's currency, dating it by [_now]: the clock the
/// notes are dated by, so "today" in a line and "Today" on its card agree.
///
/// The engine is immutable in both, so either change means building a new
/// one rather than patching it — which also guarantees no line is ever
/// evaluated against a half-updated currency table.
class EngineProvider extends ChangeNotifier {
  final RatesRepository _rates;
  final LayoutPrefs _prefs;
  final DateTime Function() _now;

  late CalcEngine _engine;
  late Highlighter _highlighter;
  int _ratesRevision = -1;
  late DigitGrouping _grouping;
  String? _timeZoneId;
  late String _currency;

  EngineProvider(this._rates, this._prefs, this._now) {
    _grouping = _prefs.digitGrouping;
    _timeZoneId = _prefs.timeZoneId;
    _currency = _prefs.defaultCurrency;
    _rebuild();
    _rates.addListener(_onRatesChanged);
    _prefs.addListener(_onPrefsChanged);
  }

  CalcEngine get engine => _engine;
  Highlighter get highlighter => _highlighter;

  void _onRatesChanged() {
    final revision = _rates.snapshot?.fetchedAt.millisecondsSinceEpoch ?? -1;
    if (revision == _ratesRevision) return;
    _ratesRevision = revision;
    _rebuild();
    notifyListeners();
  }

  /// [LayoutPrefs] also notifies for panel drags, so only calculator-facing
  /// preferences are worth rebuilding for.
  void _onPrefsChanged() {
    final grouping = _prefs.digitGrouping;
    final timeZoneId = _prefs.timeZoneId;
    final currency = _prefs.defaultCurrency;
    if (grouping == _grouping &&
        timeZoneId == _timeZoneId &&
        currency == _currency) {
      return;
    }
    _grouping = grouping;
    _timeZoneId = timeZoneId;
    _currency = currency;
    _rebuild();
    notifyListeners();
  }

  void _rebuild() {
    _engine = CalcEngine(
      ratesPerUsd: _rates.rates,
      grouping: _grouping,
      timeZoneId: _timeZoneId,
      now: _now,
      ratesAsOf: _rates.refreshedDate.isEmpty ? null : _rates.refreshedDate,
      defaultCurrency: _currency,
    );
    _highlighter = Highlighter(_engine.registry);
  }

  @override
  void dispose() {
    _rates.removeListener(_onRatesChanged);
    _prefs.removeListener(_onPrefsChanged);
    super.dispose();
  }
}
