import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../core/platform.dart';
import '../core/system_questions.dart';
import 'local_store.dart';
import 'onboarding.dart';
import 'store_updates.dart';

/// Asks for a rating on the App Store or Google Play, through the store's
/// own request, right after something has gone well: a voice note's
/// summary from the third on, a day with a note once there have been five,
/// or a recap opened.
///
/// Both stores set the rules this keeps to. Everyone gets the same request,
/// with nothing asked first: Apple allows only its own prompt (App Review
/// Guidelines 5.6.1), and Google Play forbids asking anything before or
/// while its card shows, such as whether somebody likes the app. Neither
/// store says whether its request showed, and Apple shows at most three a
/// year, so a request this makes counts whether or not anyone saw it.
///
/// It is kept rare: at most [perYear] in any [year], never twice for one
/// version, never on the first day or before the first-run steps are done,
/// not for [quietAfterTrouble] after an error or a message about paying, and
/// not for [quietAfterQuestion] after the system asked leave for
/// notifications or the device's calendars, which also lets a waiting moment
/// go. It waits until nothing is in the way, as [calm] says (typing, recording,
/// a sheet), and until the app has been in front for [awakeFor], so it never
/// comes up as the app opens. A moment it can't use within [momentLasts]
/// is let go.
///
/// Only a count of summaries and a few dates stay on this device, and
/// nothing is sent anywhere.
class StoreRating {
  StoreRating(
    this._store, {
    required bool Function() calm,
    Future<String> Function()? version,
    Future<bool> Function()? reviewable,
    Future<void> Function()? request,
  }) : _calm = calm,
       _version = version ?? _installedVersion,
       _reviewable = reviewable ?? _storeReviewable,
       _request = request ?? _storeRequest;

  static const String storeKey = 'storeRating.v1';
  static const _laterKey = 'callReviewLater';

  static bool deferred(LocalStore store) {
    final later = store.read<int>(_laterKey);
    return later != null && clock.now().millisecondsSinceEpoch < later;
  }

  static void notNow(LocalStore store) => store.putNow(
    _laterKey,
    clock.now().add(const Duration(days: 7)).millisecondsSinceEpoch,
  );

  /// Summaries finished before the third, which is the first good moment.
  static const int summariesFirst = 3;

  /// Different days with a note before the fifth is a good moment.
  static const int daysFirst = 5;

  static const int perYear = 2;
  static const Duration year = Duration(days: 365);
  static const Duration quietAfterTrouble = Duration(days: 1);

  /// How long no request comes up after one of [SystemQuestions], counted
  /// from its answer.
  static const Duration quietAfterQuestion = Duration(minutes: 10);

  /// How long the app has been in front before the request may come up.
  static const Duration awakeFor = Duration(seconds: 30);

  /// How long a good moment waits for the screen to be calm.
  static const Duration momentLasts = Duration(minutes: 10);

  /// How often a waiting moment looks again, and so how long it pauses
  /// before the first look.
  static const Duration lookEvery = Duration(seconds: 2);

  final LocalStore _store;
  final bool Function() _calm;
  final Future<String> Function() _version;
  final Future<bool> Function() _reviewable;
  final Future<void> Function() _request;

  DateTime _foregroundAt = clock.now();
  DateTime? _momentUntil;
  Timer? _looking;
  int? _writingDays;
  bool _asking = false;
  bool _disposed = false;

  /// Whether a good moment is waiting for the screen to be calm.
  @visibleForTesting
  bool get waiting => _looking != null;

  Map<String, Object?> get _saved =>
      _store.read<Map<String, Object?>>(storeKey) ?? const {};

  /// Summaries finished on this device, as far as [summaryFinished] counted.
  int get summaries => switch (_saved['summaries']) {
    final int count when count > 0 => count,
    _ => 0,
  };

  DateTime? get _firstDay => _time(_saved['firstDay']);
  DateTime? get _trouble => _time(_saved['trouble']);

  /// When each request went out and for which version, the latest last.
  List<({DateTime at, String version})> get asked => [
    for (final entry in switch (_saved['asked']) {
      final List<Object?> list => list,
      _ => const <Object?>[],
    })
      if (entry case {'at': final String at, 'version': final String version})
        if (DateTime.tryParse(at) case final time?)
          (at: time, version: version),
  ];

  /// The app came to the front, or opened with its store loaded. The first
  /// time on this device also marks its first day.
  void foreground() {
    final now = clock.now();
    _foregroundAt = now;
    if (_firstDay == null) _save(firstDay: now);
  }

  /// The app went behind others or closed: a waiting moment goes with it.
  void background() => _stopLooking();

  /// A voice note's summary has been written.
  void summaryFinished() {
    if (_disposed) return;
    final count = summaries + 1;
    _save(summaries: count);
    if (count >= summariesFirst) _moment();
  }

  /// How many different days something has been written on. The first call
  /// only takes note of it: a new day after that is a good moment once
  /// there have been [daysFirst].
  void writingDays(int days) {
    final before = _writingDays;
    _writingDays = days;
    if (before != null && days > before && days >= daysFirst) _moment();
  }

  /// A recap opened.
  void recapOpened() => _moment();

  /// An error was shown, or a message about paying: no request for
  /// [quietAfterTrouble], and a waiting moment is let go.
  void holdBack() {
    if (_disposed) return;
    _stopLooking();
    _save(trouble: clock.now());
  }

  void _moment() {
    if (_disposed || !AppPlatform.isMobile || !_mayAsk(clock.now())) return;
    _momentUntil = clock.now().add(momentLasts);
    _looking ??= Timer.periodic(lookEvery, (_) => _look());
  }

  void _look() {
    final now = clock.now();
    final until = _momentUntil;
    if (until == null || now.isAfter(until) || !_mayAsk(now)) {
      _stopLooking();
      return;
    }
    if (_asking || now.difference(_foregroundAt) < awakeFor || !_calm()) {
      return;
    }
    _stopLooking();
    unawaited(_ask());
  }

  void _stopLooking() {
    _looking?.cancel();
    _looking = null;
    _momentUntil = null;
  }

  /// Whether the rules allow a request now, apart from the version, which
  /// [_ask] reads.
  bool _mayAsk(DateTime now) {
    _bringBack(now);
    if (deferred(_store) || Onboarding(_store).setupDue) return false;
    final first = _firstDay;
    if (first == null) {
      _save(firstDay: now);
      return false;
    }
    if (!_dayOf(first).isBefore(_dayOf(now))) return false;
    final trouble = _trouble;
    if (trouble != null && now.difference(trouble) < quietAfterTrouble) {
      return false;
    }
    if (SystemQuestions.within(quietAfterQuestion)) return false;
    final lastYear = asked.where((ask) => now.difference(ask.at) < year);
    return lastYear.length < perYear;
  }

  Future<void> _ask() async {
    _asking = true;
    try {
      final version = (await _version()).trim();
      if (_disposed || version.isEmpty) return;
      if (asked.any((ask) => ask.version == version)) return;
      if (!await _reviewable() || _disposed) return;
      final now = clock.now();
      if (!_mayAsk(now) || !_calm()) return;
      // Counted as it goes out: neither store says whether it showed.
      _save(
        asked: [
          for (final ask in asked)
            if (now.difference(ask.at) < year) ask,
          (at: now, version: version),
        ],
      );
      await SystemQuestions.ask(_request);
    } catch (error) {
      debugPrint('KapyNotes: the store could not ask for a rating: $error');
    } finally {
      _asking = false;
    }
  }

  /// A clock set back leaves dates ahead of it. Each is taken as now, so a
  /// request, an error or the first day still counts from here, and the
  /// limits can neither lapse nor lock for years.
  void _bringBack(DateTime now) {
    DateTime? back(DateTime? at) => at != null && at.isAfter(now) ? now : at;
    final first = _firstDay;
    final trouble = _trouble;
    final asks = asked;
    if (back(first) == first &&
        back(trouble) == trouble &&
        asks.every((ask) => back(ask.at) == ask.at)) {
      return;
    }
    _save(
      firstDay: back(first),
      trouble: back(trouble),
      asked: [
        for (final ask in asks) (at: back(ask.at)!, version: ask.version),
      ],
    );
  }

  void _save({
    int? summaries,
    DateTime? firstDay,
    DateTime? trouble,
    List<({DateTime at, String version})>? asked,
  }) {
    final saved = _saved;
    _store.putNow(storeKey, {
      ...saved,
      'summaries': ?summaries,
      'firstDay': ?firstDay?.toIso8601String(),
      'trouble': ?trouble?.toIso8601String(),
      if (asked != null)
        'asked': [
          for (final ask in asked.skip(
            asked.length > perYear ? asked.length - perYear : 0,
          ))
            {'at': ask.at.toIso8601String(), 'version': ask.version},
        ],
    });
  }

  static DateTime _dayOf(DateTime at) {
    final local = at.toLocal();
    return DateTime(local.year, local.month, local.day);
  }

  static DateTime? _time(Object? value) =>
      value is String ? DateTime.tryParse(value) : null;

  static Future<String> _installedVersion() async =>
      (await PackageInfo.fromPlatform()).version;

  /// Only a release build the store itself installed: a debug or profile
  /// build, TestFlight, a simulator or a copy Google Play didn't install
  /// would spend a real request on nobody.
  static Future<bool> _storeReviewable() async {
    if (!kReleaseMode) return false;
    return await StoreUpdates.channel.invokeMethod<bool>('reviewable') ?? false;
  }

  static Future<void> _storeRequest() =>
      StoreUpdates.channel.invokeMethod<void>('review');

  void dispose() {
    _disposed = true;
    _stopLooking();
  }
}
