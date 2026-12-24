import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kapy_notes/sync/auth_api.dart';

HttpAuthApi _answering(int status, String body, {List<http.Request>? seen}) =>
    HttpAuthApi(
      baseUrl: Uri.parse('https://sync.test/'),
      client: MockClient((request) async {
        seen?.add(request);
        return http.Response(body, status);
      }),
    );

void main() {
  group('checkSession', () {
    test('a user is an active session', () async {
      final check = await _answering(
        200,
        jsonEncode({
          'session': {'token': 't'},
          'user': {'id': 'u1', 'email': 'a@b.co'},
        }),
      ).checkSession('t');
      expect(check, isA<SessionActive>());
    });

    test('200 null is Better Auth saying the session has ended', () async {
      expect(
        await _answering(200, 'null').checkSession('t'),
        isA<SessionRejected>(),
      );
    });

    test("a 401 in the server's words is the session rejected", () async {
      for (final body in [
        '{"message":"Unauthorized","code":"UNAUTHORIZED"}',
        '{"error":"unauthorized"}',
      ]) {
        expect(
          await _answering(401, body).checkSession('t'),
          isA<SessionRejected>(),
          reason: body,
        );
      }
    });

    test('a 401 from anything else revokes nothing', () async {
      for (final body in ['', '<html>Log in</html>', '{"error":"denied"}']) {
        expect(
          await _answering(401, body).checkSession('t'),
          isA<SessionUnreachable>(),
          reason: body,
        );
      }
    });

    test('a 403 from something in between revokes nothing', () async {
      expect(
        await _answering(403, '<html>Forbidden</html>').checkSession('t'),
        isA<SessionUnreachable>(),
      );
    });

    test('a captive portal page revokes nothing and does not throw', () async {
      expect(
        await _answering(
          200,
          '<html>Sign in to the Wi-Fi</html>',
        ).checkSession('t'),
        isA<SessionUnreachable>(),
      );
    });

    test('a 5xx or a 429 revokes nothing', () async {
      for (final status in [429, 500, 502, 503]) {
        expect(
          await _answering(status, '').checkSession('t'),
          isA<SessionUnreachable>(),
          reason: '$status',
        );
      }
    });
  });

  group('hasPassword', () {
    test('a credential account is a password', () async {
      final seen = <http.Request>[];
      final api = _answering(
        200,
        jsonEncode([
          {'providerId': 'credential'},
        ]),
        seen: seen,
      );

      expect(await api.hasPassword('tok'), isTrue);
      expect(seen.single.url.path, '/api/auth/list-accounts');
      expect(seen.single.headers['authorization'], 'Bearer tok');
    });

    test('no accounts, or only other kinds, is no password', () async {
      for (final body in [
        '[]',
        jsonEncode([
          {'providerId': 'google'},
        ]),
      ]) {
        expect(
          await _answering(200, body).hasPassword('tok'),
          isFalse,
          reason: body,
        );
      }
    });

    test('anything else is not knowing', () async {
      for (final (status, body) in [
        (401, '{"code":"UNAUTHORIZED"}'),
        (500, ''),
        (200, '<html>Sign in to the Wi-Fi</html>'),
        (200, '{}'),
      ]) {
        expect(
          await _answering(status, body).hasPassword('tok'),
          isNull,
          reason: '$status $body',
        );
      }
    });
  });

  group('resetPassword', () {
    test("sends this device's session only when given one", () async {
      final seen = <http.Request>[];
      final api = _answering(200, '{"success":true}', seen: seen);

      expect(
        await api.resetPassword(
          email: 'a@b.co',
          code: '123456',
          password: 'a new password',
          token: 'tok',
        ),
        isA<AuthPasswordChanged>(),
      );
      expect(
        await api.resetPassword(
          email: 'a@b.co',
          code: '123456',
          password: 'a new password',
        ),
        isA<AuthPasswordChanged>(),
      );
      expect(seen.first.url.path, '/api/auth/email-otp/reset-password');
      expect(seen.first.headers['authorization'], 'Bearer tok');
      expect(seen.last.headers.containsKey('authorization'), isFalse);
    });

    test('a password that does not match points to the code, without '
        'saying whether the address has an account', () async {
      final result = await _answering(
        401,
        '{"code":"INVALID_EMAIL_OR_PASSWORD","message":"Invalid email or password"}',
      ).signIn(email: 'new@example.com', password: 'made-up');
      expect(
        result,
        isA<AuthRejected>()
            .having((r) => r.message, 'message', HttpAuthApi.wrongPasswordText)
            .having((r) => r.code, 'code', 'INVALID_EMAIL_OR_PASSWORD'),
      );
      expect(HttpAuthApi.wrongPasswordText, contains('one-time code'));
      expect(HttpAuthApi.wrongPasswordText, isNot(contains('account')));
    });

    test("a refusal keeps the server's status and code", () async {
      Future<AuthResult> answer(int status, String body) =>
          _answering(status, body).resetPassword(
            email: 'a@b.co',
            code: '000000',
            password: 'pw',
            token: 't',
          );

      expect(
        await answer(400, '{"code":"INVALID_OTP","message":"Invalid OTP"}'),
        isA<AuthRejected>()
            .having((r) => r.status, 'status', 400)
            .having((r) => r.code, 'code', 'INVALID_OTP'),
      );
      expect(
        await answer(
          403,
          '{"code":"TOO_MANY_ATTEMPTS","message":"Too many attempts"}',
        ),
        isA<AuthRejected>()
            .having((r) => r.status, 'status', 403)
            .having((r) => r.code, 'code', 'TOO_MANY_ATTEMPTS'),
      );
      expect(
        await answer(429, '{"message":"Too many requests."}'),
        isA<AuthRejected>()
            .having((r) => r.status, 'status', 429)
            .having((r) => r.code, 'code', isNull),
      );
    });
  });

  group('revokeOtherSessions', () {
    test('posts with the bearer and reports success', () async {
      final seen = <http.Request>[];
      final api = _answering(200, '{"status":true}', seen: seen);

      expect(await api.revokeOtherSessions('tok'), SignOutElsewhere.done);
      expect(seen.single.url.path, '/api/auth/revoke-other-sessions');
      expect(seen.single.headers['authorization'], 'Bearer tok');
    });

    test("only the server's 401 says this session has ended", () async {
      expect(
        await _answering(
          401,
          '{"message":"Unauthorized","code":"UNAUTHORIZED"}',
        ).revokeOtherSessions('tok'),
        SignOutElsewhere.sessionEnded,
      );
      for (final (status, body) in [(401, '<html/>'), (503, ''), (403, '')]) {
        expect(
          await _answering(status, body).revokeOtherSessions('tok'),
          SignOutElsewhere.failed,
          reason: '$status',
        );
      }
    });
  });

  group('acknowledgeRemoval', () {
    test('posts with the ended session', () async {
      final seen = <http.Request>[];
      expect(
        await _answering(204, '', seen: seen).acknowledgeRemoval('ended'),
        isTrue,
      );
      expect(seen.single.method, 'POST');
      expect(seen.single.url.path, '/signed-out/removed');
      expect(seen.single.headers['authorization'], 'Bearer ended');
    });

    test(
      'busy or unreached is tried again; any other answer is done',
      () async {
        for (final status in [429, 500, 502, 503]) {
          expect(
            await _answering(status, '').acknowledgeRemoval('ended'),
            isFalse,
            reason: '$status',
          );
        }
        for (final status in [200, 204, 401, 404]) {
          expect(
            await _answering(status, '').acknowledgeRemoval('ended'),
            isTrue,
            reason: '$status',
          );
        }
        final offline = HttpAuthApi(
          baseUrl: Uri.parse('https://sync.test/'),
          client: MockClient((_) => throw http.ClientException('offline')),
        );
        expect(await offline.acknowledgeRemoval('ended'), isFalse);
      },
    );
  });

  group('signedOut', () {
    test('asks with the ended session and reads whether to remove', () async {
      final seen = <http.Request>[];
      expect(
        await _answering(
          200,
          '{"removeNotes":true}',
          seen: seen,
        ).signedOut('ended'),
        SignedOutAnswer.removeNotes,
      );
      expect(seen.single.method, 'POST');
      expect(seen.single.url.path, '/signed-out');
      expect(seen.single.headers['authorization'], 'Bearer ended');
      expect(
        await _answering(200, '{"removeNotes":false}').signedOut('ended'),
        SignedOutAnswer.signedOut,
      );
    });

    test('a server from before, and any refusal, is only signed out', () async {
      for (final status in [401, 403, 404]) {
        expect(
          await _answering(status, 'Not Found').signedOut('ended'),
          SignedOutAnswer.signedOut,
          reason: '$status',
        );
      }
    });

    test('no answer is asked again later', () async {
      for (final (status, body) in [
        (429, '{"error":"slow down"}'),
        (502, '<html/>'),
        (200, '<html>Sign in to the Wi-Fi</html>'),
        (200, '{"removeNotes":"yes"}'),
        (200, '[]'),
      ]) {
        expect(
          await _answering(status, body).signedOut('ended'),
          SignedOutAnswer.unreachable,
          reason: '$status $body',
        );
      }
      final offline = HttpAuthApi(
        baseUrl: Uri.parse('https://sync.test/'),
        client: MockClient((_) => throw http.ClientException('offline')),
      );
      expect(await offline.signedOut('ended'), SignedOutAnswer.unreachable);
    });
  });
}
