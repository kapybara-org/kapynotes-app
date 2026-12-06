import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../core/platform.dart';
import '../sync/config.dart';
import 'layout_prefs.dart';
import 'local_store.dart';

/// `POST /usage`: one anonymous count, mirroring `UsagePing` in the
/// contract. True once the server has taken it (202). When [abort] completes
/// first, the request is called off.
abstract class UsageCountApi {
  Future<bool> send(Map<String, Object> count, {Future<void>? abort});
}

class HttpUsageCountApi implements UsageCountApi {
  HttpUsageCountApi({required Uri baseUrl, http.Client? client})
    : _url = baseUrl.resolve('usage'),
      _client = client ?? http.Client();

  final Uri _url;
  final http.Client _client;

  @override
  Future<bool> send(Map<String, Object> count, {Future<void>? abort}) async {
    // No token, no device id and no account: the privacy policy says this
    // request carries nothing that could say who sent it.
    final request = http.AbortableRequest('POST', _url, abortTrigger: abort)
      ..headers['content-type'] = 'application/json'
      ..body = jsonEncode(count);
    final response = await _client
        .send(request)
        .then(http.Response.fromStream)
        .timeout(const Duration(seconds: 10));
    return response.statusCode == 202;
  }
}

/// The app's anonymous daily usage count, for "Share anonymous usage counts".
///
/// Once a calendar day, the first time the app comes to the front, it sends
/// the platform, the version, and whether this is the install's first open
/// ever and its first this month. Nothing else: no account, no note, no
/// device id. All it keeps is the day it last sent one and whether the
/// first open is still to be counted. It never holds up start-up, never
/// queues: offline or refused, that try is dropped, and the next time the app
/// comes forward (after [retryAfter]) it tries again for the day it is then.
class UsageCounts {
  UsageCounts({
    required LocalStore store,
    required LayoutPrefs prefs,
    required UsageCountApi api,
    required Future<String> Function() version,
    String? platform,
    DateTime Function()? now,
    this.retryAfter = const Duration(hours: 1),
  }) : _store = store,
       _prefs = prefs,
       _api = api,
       _version = version,
       _platform = platform ?? currentPlatform(),
       _now = now ?? DateTime.now;

  /// Whether this build may send at all: a release build, with a server, and
  /// not on CI. Tests, debug and profile builds, and the crew's builds made
  /// with KAPYNOTES_SYNC=false or KAPYNOTES_USAGE=false never send.
  static bool get allowedInThisBuild => allowedWhere(
    release: kReleaseMode,
    sync: kSyncEnabled,
    usage: const bool.fromEnvironment('KAPYNOTES_USAGE', defaultValue: true),
    test: AppPlatform.isFlutterTest,
    ci: Platform.environment['CI'] == 'true',
  );

  /// [allowedInThisBuild] from what this build is.
  @visibleForTesting
  static bool allowedWhere({
    required bool release,
    required bool sync,
    required bool usage,
    required bool test,
    required bool ci,
  }) => release && sync && usage && !test && !ci;

  static String currentPlatform() => AppPlatform.isIOS
      ? 'ios'
      : AppPlatform.isAndroid
      ? 'android'
      : AppPlatform.isMacOS
      ? 'macos'
      : AppPlatform.isWindows
      ? 'windows'
      : 'linux';

  /// `{'day': 'yyyy-mm-dd' of the last count taken, 'firstOpen': still to count}`.
  static const String storeKey = 'usageCounts.v1';

  final LocalStore _store;
  final LayoutPrefs _prefs;
  final UsageCountApi _api;
  final Future<String> Function() _version;
  final String _platform;
  final DateTime Function() _now;

  /// How long after a failed try the next one waits.
  final Duration retryAfter;

  Future<void>? _sending;
  DateTime? _failedAt;

  /// The app came to the front. After the store has loaded. Sends today's
  /// count unless it has gone, the switch is off, or a try failed lately.
  Future<void> cameForward() {
    if (!_prefs.shareUsageCounts) return Future.value();
    final now = _now();
    if (_read().day == _dayOf(now)) return Future.value();
    final failed = _failedAt;
    if (failed != null && now.difference(failed) < retryAfter) {
      return Future.value();
    }
    // One at a time, and a second caller does not wait for the first.
    if (_sending != null) return Future.value();
    return _sending = _send().whenComplete(() => _sending = null);
  }

  Future<void> _send() async {
    try {
      final version = await _version();
      // The switch may have gone off while the version was read.
      if (!_prefs.shareUsageCounts) return;
      final now = _now();
      final today = _dayOf(now);
      final saved = _read();
      final count = <String, Object>{
        'platform': _platform,
        'version': version,
        'first_open': saved.firstOpen,
        'first_open_this_month':
            saved.day == null ||
            saved.day!.substring(0, 7) != today.substring(0, 7),
      };
      // Turned off while it is on its way, it is called off.
      final off = Completer<void>();
      void turnedOff() {
        if (!_prefs.shareUsageCounts && !off.isCompleted) off.complete();
      }

      _prefs.addListener(turnedOff);
      try {
        if (await _api.send(count, abort: off.future)) {
          _failedAt = null;
          _store.put(storeKey, {'day': today, 'firstOpen': false});
        } else {
          _failedAt = _now();
        }
      } finally {
        _prefs.removeListener(turnedOff);
      }
    } catch (_) {
      // Offline, slow or refused: nothing waits, nothing is kept.
      _failedAt = _now();
    }
  }

  ({String? day, bool firstOpen}) _read() {
    final saved = _store.read<Map<String, Object?>>(storeKey);
    if (saved != null) {
      final day = saved['day'];
      return (
        day: day is String ? day : null,
        firstOpen: saved['firstOpen'] == true,
      );
    }
    // The first look on this install. A store an earlier run left behind
    // means the app was here before the counts were, so its first open has
    // already happened; a new store means this is the first.
    final firstOpen = !_store.foundOnDisk;
    _store.put(storeKey, {'day': null, 'firstOpen': firstOpen});
    return (day: null, firstOpen: firstOpen);
  }

  static String _dayOf(DateTime t) =>
      '${t.year.toString().padLeft(4, '0')}-'
      '${t.month.toString().padLeft(2, '0')}-'
      '${t.day.toString().padLeft(2, '0')}';
}
