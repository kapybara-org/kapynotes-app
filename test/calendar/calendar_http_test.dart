import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kapy_notes/calendar/calendar_http.dart';
import 'package:kapy_notes/calendar/calendar_model.dart';
import 'package:kapy_notes/calendar/calendar_oauth.dart';
import 'package:kapy_notes/calendar/calendar_tokens.dart';

import 'calendar_fakes.dart';

void main() {
  final now = DateTime.utc(2026, 12, 10, 9);
  late MemorySecureStore keychain;
  late CalendarTokenStore tokens;
  late List<http.Request> requests;
  late List<http.Response Function(http.Request)> answers;
  late List<Duration> waits;
  late int tokenPosts;
  late Object tokenReply;
  late int tokenStatus;

  final api = Uri.parse('https://www.googleapis.com/calendar/v3/x');

  http.Client client() => MockClient((request) async {
    if (request.url.host == 'oauth2.googleapis.com') {
      tokenPosts++;
      return http.Response(jsonEncode(tokenReply), tokenStatus);
    }
    requests.add(request);
    return answers.removeAt(0)(request);
  });

  Future<CalendarHttp> make({DateTime? expires}) async {
    await tokens.put(
      StoredCalendarAccount(
        account: googleAccount(),
        refreshToken: 'refresh',
        accessToken: 'old-access',
        expiresAt: expires ?? DateTime.utc(2026, 12, 10, 10),
      ),
    );
    final http.Client c = client();
    return CalendarHttp(
      provider: testProvider(CalendarKind.google),
      accountKey: googleAccount().key,
      tokens: tokens,
      signIn: CalendarSignIn(client: c, now: () => now),
      client: c,
      pause: (delay) async => waits.add(delay),
      now: () => now,
    );
  }

  http.Response ok(http.Request _) => http.Response('{"ok":true}', 200);
  http.Response status(int code, [String body = '{}']) =>
      http.Response(body, code);

  setUp(() {
    keychain = MemorySecureStore();
    tokens = CalendarTokenStore(keychain);
    requests = [];
    answers = [];
    waits = [];
    tokenPosts = 0;
    tokenStatus = 200;
    tokenReply = {'access_token': 'new-access', 'expires_in': 3600};
  });

  test('a fresh token is sent as is', () async {
    final reader = await make();
    answers.add(ok);
    expect(await reader.getJson(api), {'ok': true});
    expect(requests.single.headers['Authorization'], 'Bearer old-access');
    expect(tokenPosts, 0);
  });

  test('a token about to run out is refreshed first, and saved', () async {
    final reader = await make(expires: now.add(const Duration(seconds: 30)));
    answers.add(ok);
    await reader.getJson(api);
    expect(tokenPosts, 1);
    expect(requests.single.headers['Authorization'], 'Bearer new-access');
    expect(
      (await CalendarTokenStore(keychain).read()).single.accessToken,
      'new-access',
    );
  });

  test('a 401 refreshes once and tries again', () async {
    final reader = await make();
    answers.addAll([(_) => status(401), ok]);
    expect(await reader.getJson(api), {'ok': true});
    expect(tokenPosts, 1);
    expect(requests.last.headers['Authorization'], 'Bearer new-access');
  });

  test('a second 401 means reconnecting', () async {
    final reader = await make();
    answers.addAll([(_) => status(401), (_) => status(401)]);
    await expectLater(
      reader.getJson(api),
      throwsA(
        isA<CalendarReadException>().having(
          (e) => e.problem,
          'problem',
          CalendarReadProblem.needsReconnecting,
        ),
      ),
    );
    final held = (await CalendarTokenStore(keychain).read()).single;
    expect(held.account.needsReconnecting, isTrue);
  });

  test(
    'a refresh Google refuses with invalid_grant means reconnecting',
    () async {
      final reader = await make(expires: now);
      tokenStatus = 400;
      tokenReply = {'error': 'invalid_grant'};
      await expectLater(
        reader.getJson(api),
        throwsA(
          isA<CalendarReadException>().having(
            (e) => e.problem,
            'problem',
            CalendarReadProblem.needsReconnecting,
          ),
        ),
      );
      expect(requests, isEmpty);
      expect(
        tokens.byKey(googleAccount().key)!.account.needsReconnecting,
        isTrue,
      );
    },
  );

  test('a token endpoint that is down is not a reason to reconnect', () async {
    final reader = await make(expires: now);
    tokenStatus = 503;
    tokenReply = {'error': 'temporarily_unavailable'};
    await expectLater(
      reader.getJson(api),
      throwsA(
        isA<CalendarReadException>().having(
          (e) => e.problem,
          'problem',
          CalendarReadProblem.offline,
        ),
      ),
    );
    expect(
      tokens.byKey(googleAccount().key)!.account.needsReconnecting,
      isFalse,
    );
  });

  test('a 403 is a refusal, said plainly', () async {
    final reader = await make();
    answers.add((_) => status(403, '{"error":{"code":403}}'));
    await expectLater(
      reader.getJson(api),
      throwsA(
        isA<CalendarReadException>().having(
          (e) => e.problem,
          'problem',
          CalendarReadProblem.notAllowed,
        ),
      ),
    );
  });

  test('429, 5xx and Google\'s rate-limit 403 wait and try again', () async {
    final reader = await make();
    answers.addAll([
      (_) => http.Response('{}', 429, headers: {'retry-after': '7'}),
      (_) => status(503),
      (_) =>
          status(403, '{"error":{"errors":[{"reason":"rateLimitExceeded"}]}}'),
      ok,
    ]);
    expect(await reader.getJson(api), {'ok': true});
    expect(waits, hasLength(3));
    expect(waits.first, const Duration(seconds: 7));
    expect(waits[1], greaterThanOrEqualTo(const Duration(seconds: 2)));
  });

  test('a provider that stays down gives up quietly as offline', () async {
    final reader = await make();
    answers.addAll(List.filled(4, (_) => status(500)));
    await expectLater(
      reader.getJson(api),
      throwsA(
        isA<CalendarReadException>().having(
          (e) => e.problem,
          'problem',
          CalendarReadProblem.offline,
        ),
      ),
    );
    expect(requests, hasLength(4));
  });

  test('no connection is offline', () async {
    final reader = await make();
    answers.add((_) => throw const SocketException('down'));
    await expectLater(
      reader.getJson(api),
      throwsA(
        isA<CalendarReadException>().having(
          (e) => e.problem,
          'problem',
          CalendarReadProblem.offline,
        ),
      ),
    );
  });

  test('410 is a sync token gone stale', () async {
    final reader = await make();
    answers.add((_) => status(410));
    await expectLater(reader.getJson(api), throwsA(isA<CalendarSyncReset>()));
  });
}
