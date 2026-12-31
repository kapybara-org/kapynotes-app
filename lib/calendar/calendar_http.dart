import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'calendar_model.dart';
import 'calendar_oauth.dart';
import 'calendar_tokens.dart';

/// A sync token or delta link the provider no longer knows: read the whole
/// window again.
class CalendarSyncReset implements Exception {
  const CalendarSyncReset();
}

/// What stopped a read, said in the account's row.
enum CalendarReadProblem {
  /// The saved sign-in stopped working.
  needsReconnecting,

  /// The provider refused: for a work account, usually an admin's rule.
  notAllowed,

  /// No connection, or the provider is down. The last events stay.
  offline,
}

class CalendarReadException implements Exception {
  const CalendarReadException(this.problem);
  final CalendarReadProblem problem;

  @override
  String toString() => 'CalendarReadException(${problem.name})';
}

/// Waits [delay]; a test passes one that doesn't.
typedef CalendarPause = Future<void> Function(Duration delay);

Future<void> _pause(Duration delay) => Future<void>.delayed(delay);

/// GETs JSON for one connected account, keeping its access token fresh.
///
/// A token about to expire is refreshed first. A 401 refreshes once and
/// tries again; a second, or a refresh the provider refuses, means the
/// account needs reconnecting. 429 and 5xx (and Google's rate-limit 403s)
/// wait and try again, a few times, honouring Retry-After. 410 is a sync
/// token gone stale.
class CalendarHttp {
  CalendarHttp({
    required this.provider,
    required this.accountKey,
    required this.tokens,
    required this.signIn,
    required http.Client client,
    this.pause = _pause,
    DateTime Function()? now,
  }) : _client = client,
       _now = now ?? DateTime.now;

  final CalendarProvider provider;
  final String accountKey;
  final CalendarTokenStore tokens;
  final CalendarSignIn signIn;
  final http.Client _client;
  final CalendarPause pause;
  final DateTime Function() _now;

  static const int _tries = 4;
  static const Duration _maxWait = Duration(seconds: 30);

  Future<String> _accessToken({bool force = false}) async {
    final stored = tokens.byKey(accountKey);
    if (stored == null || stored.account.needsReconnecting) {
      throw const CalendarReadException(CalendarReadProblem.needsReconnecting);
    }
    final access = stored.accessToken;
    final expires = stored.expiresAt;
    final fresh =
        !force &&
        access != null &&
        expires != null &&
        expires.isAfter(_now().toUtc().add(const Duration(seconds: 60)));
    if (fresh) return access;
    final CalendarTokens next;
    try {
      next = await signIn.refresh(
        stored.canChange ? provider.toChange : provider,
        stored.refreshToken,
      );
    } on CalendarAuthException catch (e) {
      switch (e.problem) {
        case CalendarAuthProblem.needsReconnecting:
          await tokens.markNeedsReconnecting(accountKey);
          throw const CalendarReadException(
            CalendarReadProblem.needsReconnecting,
          );
        case CalendarAuthProblem.needsAdmin:
          throw const CalendarReadException(CalendarReadProblem.notAllowed);
        default:
          // The provider down, or this build unable to sign in: try again
          // later rather than ask the person to reconnect.
          throw const CalendarReadException(CalendarReadProblem.offline);
      }
    }
    await tokens.updateTokens(accountKey, next);
    return next.accessToken;
  }

  Future<Map<String, Object?>> getJson(
    Uri uri, {
    Map<String, String> headers = const {},
  }) async {
    var refreshed = false;
    for (var attempt = 1; ; attempt++) {
      final token = await _accessToken();
      final http.Response response;
      try {
        response = await _client
            .get(
              uri,
              headers: {
                'Authorization': 'Bearer $token',
                'Accept': 'application/json',
                ...headers,
              },
            )
            .timeout(const Duration(seconds: 30));
      } on TimeoutException {
        throw const CalendarReadException(CalendarReadProblem.offline);
      } on SocketException {
        throw const CalendarReadException(CalendarReadProblem.offline);
      } on http.ClientException {
        throw const CalendarReadException(CalendarReadProblem.offline);
      }
      final status = response.statusCode;
      if (status == 200) {
        try {
          final body = jsonDecode(response.body);
          if (body is Map<String, Object?>) return body;
        } on FormatException {
          // Said below.
        }
        throw const CalendarReadException(CalendarReadProblem.offline);
      }
      if (status == 401) {
        if (refreshed) {
          await tokens.markNeedsReconnecting(accountKey);
          throw const CalendarReadException(
            CalendarReadProblem.needsReconnecting,
          );
        }
        refreshed = true;
        await _accessToken(force: true);
        continue;
      }
      if (status == 410) throw const CalendarSyncReset();
      final busy =
          status == 429 ||
          status >= 500 ||
          (status == 403 && rateLimited(response.body));
      if (busy && attempt < _tries) {
        await pause(_waitFor(response, attempt));
        continue;
      }
      debugPrint('KapyNotes: ${provider.kind.label} answered $status');
      if (status == 403) {
        throw const CalendarReadException(CalendarReadProblem.notAllowed);
      }
      throw const CalendarReadException(CalendarReadProblem.offline);
    }
  }

  /// Sends one request that may write: [method] to [uri], with [body] as
  /// JSON, and gives back the answer whatever it is, for the writer to read.
  /// Nothing is tried again but a 401, once with a fresh token, since that
  /// wrote nothing; no connection is [CalendarReadProblem.offline].
  Future<http.Response> send(
    String method,
    Uri uri, {
    Object? body,
    Map<String, String> headers = const {},
  }) async {
    var refreshed = false;
    while (true) {
      final token = await _accessToken();
      final request = http.Request(method, uri)
        ..headers.addAll({
          'Authorization': 'Bearer $token',
          'Accept': 'application/json',
          ...headers,
        });
      if (body != null) {
        request.headers['Content-Type'] = 'application/json';
        request.body = jsonEncode(body);
      }
      final http.Response response;
      try {
        response = await _client
            .send(request)
            .then(http.Response.fromStream)
            .timeout(const Duration(seconds: 30));
      } on TimeoutException {
        throw const CalendarReadException(CalendarReadProblem.offline);
      } on SocketException {
        throw const CalendarReadException(CalendarReadProblem.offline);
      } on http.ClientException {
        throw const CalendarReadException(CalendarReadProblem.offline);
      }
      if (response.statusCode != 401) return response;
      if (refreshed) {
        await tokens.markNeedsReconnecting(accountKey);
        throw const CalendarReadException(
          CalendarReadProblem.needsReconnecting,
        );
      }
      refreshed = true;
      await _accessToken(force: true);
    }
  }

  static bool rateLimited(String body) =>
      body.contains('rateLimitExceeded') ||
      body.contains('userRateLimitExceeded') ||
      body.contains('quotaExceeded');

  static Duration _waitFor(http.Response response, int attempt) {
    final retryAfter = int.tryParse(response.headers['retry-after'] ?? '');
    if (retryAfter != null && retryAfter >= 0) {
      final wait = Duration(seconds: retryAfter);
      return wait > _maxWait ? _maxWait : wait;
    }
    final base = Duration(milliseconds: 1000 * pow(2, attempt - 1).toInt());
    return base + Duration(milliseconds: Random().nextInt(500));
  }
}

/// Reads one connected account's calendars and events.
abstract class RemoteCalendarReader {
  Future<List<CalendarInfo>> calendars();

  /// The events of [calendar] in [window], read incrementally where the
  /// provider allows: what's held from the last read, plus what changed.
  Future<List<CalendarEvent>> events(
    CalendarInfo calendar,
    CalendarWindow window,
  );
}

/// What a reader holds for one calendar between reads: the window it read,
/// the provider's token for what changed since, and the events by their id
/// where they live. In memory only.
class CalendarSyncState {
  CalendarSyncState(this.window);

  final CalendarWindow window;
  String? token;
  final Map<String, CalendarEvent> events = {};
}
