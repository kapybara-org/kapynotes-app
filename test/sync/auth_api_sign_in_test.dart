import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kapy_notes/sync/auth_api.dart';

HttpAuthApi _answering(int status, Object? body, {List<http.Request>? seen}) =>
    HttpAuthApi(
      baseUrl: Uri.parse('https://sync.test/'),
      client: MockClient((request) async {
        seen?.add(request);
        return http.Response(body is String ? body : jsonEncode(body), status);
      }),
    );

final _nonce = 'n' * 43;

ProviderCredential _google() => ProviderCredential(
  provider: SignInProvider.google,
  nonce: _nonce,
  idToken: 'id-token',
);

void main() {
  group('providers', () {
    test('reads which the server takes', () async {
      final seen = <http.Request>[];
      final on = await _answering(200, {
        'google': true,
        'apple': false,
        'web': {'google': true, 'apple': false},
      }, seen: seen).providers();
      expect(seen.single.method, 'GET');
      expect(seen.single.url.toString(), 'https://sync.test/sign-in/providers');
      expect(on!.google, isTrue);
      expect(on.apple, isFalse);
      expect(on.has(SignInProvider.google, onIPhone: false), isTrue);
    });

    test("reads whether Apple's browser flow is there too", () async {
      final on = await _answering(200, {
        'google': false,
        'apple': true,
        'web': {'google': false, 'apple': false},
      }).providers();
      expect(on!.has(SignInProvider.apple, onIPhone: true), isTrue);
      expect(on.has(SignInProvider.apple, onIPhone: false), isFalse);
    });

    test('a server from before them takes neither', () async {
      final on = await _answering(404, '{"error":"not found"}').providers();
      expect(on!.google, isFalse);
      expect(on.apple, isFalse);
    });

    test('a bad minute says nothing', () async {
      expect(await _answering(502, 'oops').providers(), isNull);
      expect(await _answering(200, '<html>').providers(), isNull);
    });
  });

  group('signInWithProvider', () {
    test('sends the proof and the raw nonce, and answers a session', () async {
      final seen = <http.Request>[];
      final result = await _answering(200, {
        'token': 'session',
        'user': {'id': 'u1', 'email': 'a@b.co'},
        'created': true,
      }, seen: seen).signInWithProvider(_google());
      expect(seen.single.url.path, '/api/auth/sign-in/provider');
      expect(jsonDecode(seen.single.body), {
        'provider': 'google',
        'nonce': _nonce,
        'idToken': 'id-token',
      });
      expect(result, isA<AuthSignedIn>());
      expect((result as AuthSignedIn).token, 'session');
    });

    test(
      "an Apple handoff goes with its code and name only when there",
      () async {
        final seen = <http.Request>[];
        await _answering(200, {
          'token': 't',
          'user': {'id': 'u1', 'email': 'a@b.co'},
        }, seen: seen).signInWithProvider(
          ProviderCredential(
            provider: SignInProvider.apple,
            nonce: _nonce,
            idToken: 'apple-token',
            authorizationCode: 'code',
            name: '  Ada Lovelace ',
          ),
        );
        expect(jsonDecode(seen.single.body), {
          'provider': 'apple',
          'nonce': _nonce,
          'idToken': 'apple-token',
          'authorizationCode': 'code',
          'name': 'Ada Lovelace',
        });
      },
    );

    test('an address with an account asks for the emailed code', () async {
      final result = await _answering(200, {
        'confirm': {'email': 'a@b.co', 'ticket': 't' * 43},
      }).signInWithProvider(_google());
      expect(result, isA<AuthConfirmEmail>());
      expect((result as AuthConfirmEmail).email, 'a@b.co');
      expect(result.ticket, 't' * 43);
      expect('$result', isNot(contains('t' * 43)));
    });

    test("refusals keep the contract's code, from code or error", () async {
      for (final (status, body, code) in [
        (401, {'code': 'invalid-token', 'message': 'nope'}, 'invalid-token'),
        (403, {'code': 'email-unverified'}, 'email-unverified'),
        (404, {'error': 'provider-off'}, 'provider-off'),
        (
          409,
          {'error': 'linked-elsewhere', 'code': 'linked-elsewhere'},
          'linked-elsewhere',
        ),
      ]) {
        final result = await _answering(
          status,
          body,
        ).signInWithProvider(_google());
        expect(result, isA<AuthRejected>(), reason: '$body');
        expect((result as AuthRejected).code, code, reason: '$body');
        expect(result.status, status);
      }
    });

    test('a server in trouble is unreachable, not a refusal', () async {
      expect(
        await _answering(503, '').signInWithProvider(_google()),
        isA<AuthUnreachable>(),
      );
    });
  });

  group('signInMethods', () {
    test("reads the account's ways in", () async {
      final seen = <http.Request>[];
      final methods = await _answering(200, {
        'methods': [
          {'kind': 'code', 'email': 'a@b.co', 'reachable': true},
          {'kind': 'password'},
          {
            'kind': 'google',
            'email': 'a@gmail.com',
            'privateEmail': false,
            'linkedAt': '2026-12-23T00:00:00Z',
            'removable': true,
          },
          {
            'kind': 'apple',
            'email': 'x@privaterelay.appleid.com',
            'privateEmail': true,
            'linkedAt': '2026-12-23T00:00:00Z',
            'removable': false,
          },
          {'kind': 'something-new'},
        ],
      }, seen: seen).signInMethods('session');
      expect(seen.single.url.path, '/account/sign-in-methods');
      expect(seen.single.headers['authorization'], 'Bearer session');
      expect(methods!.map((m) => m.kind), [
        SignInMethodKind.code,
        SignInMethodKind.password,
        SignInMethodKind.google,
        SignInMethodKind.apple,
      ]);
      expect(methods[0].email, 'a@b.co');
      expect(methods[2].provider, SignInProvider.google);
      expect(methods[2].removable, isTrue);
      expect(methods[3].privateEmail, isTrue);
      expect(methods[3].removable, isFalse);
    });

    test('no answer is null', () async {
      expect(await _answering(500, '').signInMethods('t'), isNull);
      expect(await _answering(200, '[]').signInMethods('t'), isNull);
    });
  });

  group('linkProvider and unlinkProvider', () {
    test('links with a proof', () async {
      final seen = <http.Request>[];
      final change = await _answering(
        200,
        '{}',
        seen: seen,
      ).linkProvider('session', credential: _google());
      expect(change, isA<MethodChanged>());
      expect(seen.single.method, 'POST');
      expect(seen.single.url.path, '/account/sign-in-methods');
      expect(seen.single.headers['authorization'], 'Bearer session');
      expect(jsonDecode(seen.single.body)['idToken'], 'id-token');
    });

    test('links with the ticket the emailed code was for', () async {
      final seen = <http.Request>[];
      await _answering(
        200,
        '{}',
        seen: seen,
      ).linkProvider('session', ticket: 't' * 43);
      expect(jsonDecode(seen.single.body), {'ticket': 't' * 43});
    });

    test('removes with DELETE on the provider', () async {
      final seen = <http.Request>[];
      final change = await _answering(
        204,
        '',
        seen: seen,
      ).unlinkProvider('session', SignInProvider.apple);
      expect(change, isA<MethodChanged>());
      expect(seen.single.method, 'DELETE');
      expect(seen.single.url.path, '/account/sign-in-methods/apple');
    });

    test('refusals name their code', () async {
      final change = await _answering(409, {
        'error': 'last-way-in',
      }).unlinkProvider('s', SignInProvider.apple);
      expect(change, isA<MethodRefused>());
      expect((change as MethodRefused).code, 'last-way-in');
      expect(change.status, 409);

      final other = await _answering(409, {
        'error': 'something people read',
      }).linkProvider('s', credential: _google());
      expect((other as MethodRefused).code, isNull);
    });

    test('busy or unreachable is unreachable', () async {
      expect(
        await _answering(503, '').unlinkProvider('s', SignInProvider.google),
        isA<MethodUnreachable>(),
      );
      final api = HttpAuthApi(
        baseUrl: Uri.parse('https://sync.test/'),
        client: MockClient((_) async => throw http.ClientException('offline')),
      );
      expect(
        await api.linkProvider('s', ticket: 't' * 43),
        isA<MethodUnreachable>(),
      );
    });
  });
}
