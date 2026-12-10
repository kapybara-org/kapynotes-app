import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/foundation.dart' show TargetPlatform;
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kapy_notes/calendar/calendar_model.dart';
import 'package:kapy_notes/calendar/calendar_oauth.dart';
import 'package:kapy_notes/core/platform.dart';

import 'calendar_fakes.dart';

/// A GET to the loopback listener, answering its status and body.
Future<(int, String)> _visit(
  int port,
  String pathAndQuery, {
  String? host,
}) async {
  final client = HttpClient();
  try {
    final request = await client.getUrl(
      Uri.parse('http://127.0.0.1:$port$pathAndQuery'),
    );
    if (host != null) request.headers.host = host;
    final response = await request.close();
    return (response.statusCode, await utf8.decodeStream(response));
  } finally {
    client.close(force: true);
  }
}

void main() {
  group('PKCE', () {
    test('the S256 challenge matches RFC 7636\'s example', () {
      expect(
        Pkce.challengeFor('dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk'),
        'E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM',
      );
    });

    test('a verifier is 64 unreserved characters, and each is new', () {
      final first = Pkce.generate();
      final second = Pkce.generate();
      expect(first.verifier, matches(RegExp(r'^[A-Za-z0-9\-._~]{64}$')));
      expect(first.state, matches(RegExp(r'^[A-Za-z0-9\-._~]{32}$')));
      expect(first.verifier, isNot(second.verifier));
      expect(first.state, isNot(second.state));
      expect(first.challenge, isNot(contains('=')));
    });

    test('the same random source gives the same keys', () {
      expect(
        Pkce.generate(Random(1)).verifier,
        Pkce.generate(Random(1)).verifier,
      );
    });

    test('the browser is sent the challenge, the state and the scopes', () {
      final pkce = Pkce.fixed('v' * 64, 'the-state');
      final google = testProvider(CalendarKind.google);
      final uri = CalendarSignIn.authorizeUri(
        google,
        pkce,
        'http://127.0.0.1:5000',
      );
      expect(uri.host, 'accounts.google.com');
      expect(uri.queryParameters, {
        'client_id': 'client-google',
        'response_type': 'code',
        'redirect_uri': 'http://127.0.0.1:5000',
        'scope':
            'openid email '
            'https://www.googleapis.com/auth/calendar.calendarlist.readonly '
            'https://www.googleapis.com/auth/calendar.events.readonly',
        'state': 'the-state',
        'code_challenge': Pkce.challengeFor('v' * 64),
        'code_challenge_method': 'S256',
        'access_type': 'offline',
        'prompt': 'consent',
      });
      final outlook = CalendarSignIn.authorizeUri(
        testProvider(CalendarKind.outlook),
        pkce,
        'http://localhost:5000',
      );
      expect(outlook.path, '/common/oauth2/v2.0/authorize');
      expect(
        outlook.queryParameters['scope'],
        'openid email offline_access https://graph.microsoft.com/Calendars.Read',
      );
      expect(outlook.queryParameters.containsKey('access_type'), isFalse);
    });

    test('Google names 127.0.0.1 in its redirect, Microsoft localhost', () {
      expect(CalendarProvider.google.loopbackHost, '127.0.0.1');
      expect(CalendarProvider.microsoft.loopbackHost, 'localhost');
      expect(CalendarProvider.microsoft.clientSecret, isEmpty);
    });

    test('with no client ids in the build, nothing is offered', () {
      expect(CalendarProvider.google.configured, isFalse);
      expect(CalendarProvider.microsoft.configured, isFalse);
      expect(CalendarProvider.available, isEmpty);
    });

    test("an iPhone signs in to Google with its own client, which this build "
        "doesn't have, so Google isn't offered there", () {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      expect(
        CalendarProvider.forKind(CalendarKind.google),
        same(CalendarProvider.googleIPhone),
      );
      expect(CalendarProvider.onThisPlatform, [
        CalendarProvider.googleIPhone,
        CalendarProvider.microsoft,
      ]);
      expect(CalendarProvider.googleIPhone.configured, isFalse);
      expect(CalendarProvider.available, isEmpty);
    });

    test('Android offers Outlook alone, its own calendars holding Google', () {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      expect(CalendarProvider.onThisPlatform, [CalendarProvider.microsoft]);
    });

    test('a computer offers Google and Outlook', () {
      for (final platform in [
        TargetPlatform.macOS,
        TargetPlatform.windows,
        TargetPlatform.linux,
      ]) {
        AppPlatform.debugTargetPlatformOverride = platform;
        expect(CalendarProvider.onThisPlatform, [
          CalendarProvider.google,
          CalendarProvider.microsoft,
        ], reason: platform.name);
      }
      AppPlatform.debugTargetPlatformOverride = null;
    });
  });

  group('loopback', () {
    test('only the right state on / is taken, then it closes', () async {
      final receiver = await LoopbackReceiver.start(
        host: '127.0.0.1',
        state: 'good',
      );
      final port = receiver.port;
      expect(receiver.redirectUri, 'http://127.0.0.1:$port');

      final wrongState = await _visit(port, '/?code=stolen&state=bad');
      expect(wrongState.$1, HttpStatus.badRequest);
      final noState = await _visit(port, '/?code=stolen');
      expect(noState.$1, HttpStatus.badRequest);
      final wrongPath = await _visit(port, '/favicon.ico?code=x&state=good');
      expect(wrongPath.$1, HttpStatus.notFound);
      final elsewhere = await _visit(
        port,
        '/?code=x&state=good',
        host: 'evil.example',
      );
      expect(elsewhere.$1, HttpStatus.badRequest);

      final good = await _visit(port, '/?code=the-code&state=good');
      expect(good.$1, HttpStatus.ok);
      expect(good.$2, contains('You can close this tab and go back to Kapy'));
      final answer = await receiver.answer;
      expect(answer, isA<RedirectCode>());
      expect((answer as RedirectCode).code, 'the-code');

      await expectLater(
        _visit(port, '/?code=again&state=good'),
        throwsA(isA<SocketException>()),
      );
    });

    test('localhost, as Microsoft names it, is answered too', () async {
      final receiver = await LoopbackReceiver.start(
        host: 'localhost',
        state: 's',
      );
      expect(receiver.redirectUri, 'http://localhost:${receiver.port}');
      final reply = await _visit(
        receiver.port,
        '/?code=c&state=s',
        host: 'localhost',
      );
      expect(reply.$1, HttpStatus.ok);
      expect(await receiver.answer, isA<RedirectCode>());
    });

    test('it listens on the loopback address alone', () async {
      final receiver = await LoopbackReceiver.start(
        host: '127.0.0.1',
        state: 's',
      );
      addTearDown(receiver.close);
      final outside = [
        for (final interface in await NetworkInterface.list(
          type: InternetAddressType.IPv4,
        ))
          for (final address in interface.addresses)
            if (!address.isLoopback) address,
      ];
      for (final address in outside) {
        await expectLater(
          Socket.connect(
            address,
            receiver.port,
            timeout: const Duration(seconds: 2),
          ),
          throwsA(isA<SocketException>()),
        );
      }
    });

    test('a refusal with the right state is passed on', () async {
      final receiver = await LoopbackReceiver.start(
        host: '127.0.0.1',
        state: 's',
      );
      await _visit(
        receiver.port,
        '/?error=access_denied&error_description=no&state=s',
      );
      final answer = await receiver.answer;
      expect(answer, isA<RedirectRefused>());
      expect((answer as RedirectRefused).error, 'access_denied');
    });

    test('nobody coming back in time closes it', () async {
      final receiver = await LoopbackReceiver.start(
        host: '127.0.0.1',
        state: 's',
        timeout: const Duration(milliseconds: 50),
      );
      expect(await receiver.answer, isA<RedirectClosed>());
      await expectLater(
        _visit(receiver.port, '/?code=late&state=s'),
        throwsA(isA<SocketException>()),
      );
    });

    test('closing it ends the wait', () async {
      final receiver = await LoopbackReceiver.start(
        host: '127.0.0.1',
        state: 's',
      );
      unawaited(receiver.close());
      expect(await receiver.answer, isA<RedirectClosed>());
    });
  });

  group('sign-in', () {
    late List<http.Request> posted;
    late Map<String, Object?> tokenReply;
    late int tokenStatus;

    http.Client tokenEndpoint() => MockClient((request) async {
      posted.add(request);
      return http.Response(
        jsonEncode(tokenReply),
        tokenStatus,
        headers: {'content-type': 'application/json'},
      );
    });

    /// A browser that follows the provider straight back with [query].
    BrowserLauncher returning(String Function(Uri) query) => (uri) async {
      final redirect = Uri.parse(uri.queryParameters['redirect_uri']!);
      unawaited(
        _visit(
          redirect.port,
          '/?${query(uri)}',
          host: redirect.host,
        ).catchError((_) => (0, '')),
      );
      return true;
    };

    String approve(Uri uri) =>
        'code=the-code&state=${uri.queryParameters['state']}';

    setUp(() {
      posted = [];
      tokenStatus = 200;
      tokenReply = {
        'access_token': 'access',
        'refresh_token': 'refresh',
        'expires_in': 3599,
        'id_token': idToken(sub: 'g-1', email: 'sam@rivera.studio'),
        'scope':
            'openid https://www.googleapis.com/auth/calendar.calendarlist.readonly '
            'https://www.googleapis.com/auth/calendar.events.readonly',
      };
    });

    test('Google: the code comes back and is swapped with the verifier and '
        'secret', () async {
      final now = DateTime.utc(2026, 12, 10, 9);
      final signIn = CalendarSignIn(
        client: tokenEndpoint(),
        browser: returning(approve),
        now: () => now,
      );
      final provider = testProvider(
        CalendarKind.google,
        secret: 'secret',
        wantedScopes: CalendarProvider.google.wantedScopes,
      );
      final pkce = Pkce.fixed('v' * 64, 'st');
      final result = await signIn.signIn(provider, pkce: pkce);
      expect(result.account.kind, CalendarKind.google);
      expect(result.account.id, 'g-1');
      expect(result.account.label, 'sam@rivera.studio');
      expect(result.tokens.refreshToken, 'refresh');
      expect(result.tokens.expiresAt, now.add(const Duration(seconds: 3599)));
      final form = posted.single.bodyFields;
      expect(form['grant_type'], 'authorization_code');
      expect(form['code'], 'the-code');
      expect(form['code_verifier'], 'v' * 64);
      expect(form['client_secret'], 'secret');
      expect(form['redirect_uri'], startsWith('http://127.0.0.1:'));
    });

    test('Microsoft: no secret, and the label is the sign-in name', () async {
      tokenReply['id_token'] = idToken(sub: 'o-1', username: 'sam@acme.com');
      tokenReply.remove('scope');
      final signIn = CalendarSignIn(
        client: tokenEndpoint(),
        browser: returning(approve),
      );
      final result = await signIn.signIn(testProvider(CalendarKind.outlook));
      expect(result.account.label, 'sam@acme.com');
      expect(posted.single.bodyFields.containsKey('client_secret'), isFalse);
      expect(
        posted.single.bodyFields['redirect_uri'],
        startsWith('http://localhost:'),
      );
    });

    test('a calendar box left unticked on Google\'s page is refused', () async {
      tokenReply['scope'] =
          'openid https://www.googleapis.com/auth/calendar.calendarlist.readonly';
      final signIn = CalendarSignIn(
        client: tokenEndpoint(),
        browser: returning(approve),
      );
      await expectLater(
        signIn.signIn(
          testProvider(
            CalendarKind.google,
            wantedScopes: CalendarProvider.google.wantedScopes,
          ),
        ),
        throwsA(
          isA<CalendarAuthException>().having(
            (e) => e.problem,
            'problem',
            CalendarAuthProblem.missingAccess,
          ),
        ),
      );
    });

    test('tokens it refuses are given back to Google', () async {
      tokenReply['scope'] =
          'openid https://www.googleapis.com/auth/calendar.calendarlist.readonly';
      final signIn = CalendarSignIn(
        client: tokenEndpoint(),
        browser: returning(approve),
      );
      await expectLater(
        signIn.signIn(
          testProvider(
            CalendarKind.google,
            wantedScopes: CalendarProvider.google.wantedScopes,
          ),
        ),
        throwsA(isA<CalendarAuthException>()),
      );
      expect(posted.last.url, CalendarProvider.google.revokeUrl);
      expect(posted.last.bodyFields['token'], 'refresh');
    });

    test('a sign-in with no identity gives its tokens back too', () async {
      tokenReply.remove('id_token');
      final signIn = CalendarSignIn(
        client: tokenEndpoint(),
        browser: returning(approve),
      );
      await expectLater(
        signIn.signIn(testProvider(CalendarKind.google)),
        throwsA(
          isA<CalendarAuthException>().having(
            (e) => e.problem,
            'problem',
            CalendarAuthProblem.failed,
          ),
        ),
      );
      expect(posted.last.url, CalendarProvider.google.revokeUrl);
      expect(posted.last.bodyFields['token'], 'refresh');
    });

    test('a work account an admin must allow says so', () async {
      final signIn = CalendarSignIn(
        client: tokenEndpoint(),
        browser: returning(
          (uri) =>
              'error=access_denied&error_description=AADSTS90094%3A+admin'
              '&state=${uri.queryParameters['state']}',
        ),
      );
      await expectLater(
        signIn.signIn(testProvider(CalendarKind.outlook)),
        throwsA(
          isA<CalendarAuthException>().having(
            (e) => e.problem,
            'problem',
            CalendarAuthProblem.needsAdmin,
          ),
        ),
      );
      expect(posted, isEmpty);
    });

    test('saying no is a refusal; closing the browser is a cancel', () async {
      final refused = CalendarSignIn(
        client: tokenEndpoint(),
        browser: returning(
          (uri) => 'error=access_denied&state=${uri.queryParameters['state']}',
        ),
      );
      await expectLater(
        refused.signIn(testProvider(CalendarKind.google)),
        throwsA(
          isA<CalendarAuthException>().having(
            (e) => e.problem,
            'problem',
            CalendarAuthProblem.refused,
          ),
        ),
      );
      final abandoned = CalendarSignIn(
        client: tokenEndpoint(),
        browser: (_) async => true,
        timeout: const Duration(milliseconds: 50),
      );
      await expectLater(
        abandoned.signIn(testProvider(CalendarKind.google)),
        throwsA(
          isA<CalendarAuthException>().having(
            (e) => e.problem,
            'problem',
            CalendarAuthProblem.cancelled,
          ),
        ),
      );
    });

    test('cancel stops a sign-in waiting on the browser', () async {
      final signIn = CalendarSignIn(
        client: tokenEndpoint(),
        browser: (_) async => true,
      );
      final waiting = signIn.signIn(testProvider(CalendarKind.google));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await signIn.cancel();
      await expectLater(waiting, throwsA(isA<CalendarAuthException>()));
    });

    test(
      'a refresh keeps the old refresh token unless a new one comes',
      () async {
        final signIn = CalendarSignIn(client: tokenEndpoint());
        tokenReply.remove('refresh_token');
        final kept = await signIn.refresh(
          testProvider(CalendarKind.google),
          'old',
        );
        expect(kept.refreshToken, 'old');
        expect(posted.last.bodyFields['grant_type'], 'refresh_token');
        tokenReply['refresh_token'] = 'rotated';
        final rotated = await signIn.refresh(
          testProvider(CalendarKind.outlook),
          'old',
        );
        expect(rotated.refreshToken, 'rotated');
        expect(posted.last.bodyFields['scope'], contains('offline_access'));
      },
    );

    test('invalid_grant on refresh means reconnecting', () async {
      tokenStatus = 400;
      tokenReply = {'error': 'invalid_grant'};
      final signIn = CalendarSignIn(client: tokenEndpoint());
      await expectLater(
        signIn.refresh(testProvider(CalendarKind.google), 'old'),
        throwsA(
          isA<CalendarAuthException>().having(
            (e) => e.problem,
            'problem',
            CalendarAuthProblem.needsReconnecting,
          ),
        ),
      );
    });

    test('Google is asked to revoke; Microsoft has nothing to call', () async {
      final signIn = CalendarSignIn(client: tokenEndpoint());
      await signIn.revoke(testProvider(CalendarKind.google), 'refresh');
      expect(
        posted.single.url.toString(),
        'https://oauth2.googleapis.com/revoke',
      );
      expect(posted.single.bodyFields, {'token': 'refresh'});
      await signIn.revoke(testProvider(CalendarKind.outlook), 'refresh');
      expect(posted, hasLength(1));
    });
  });

  test('an ID token names the account; a broken one names nothing', () {
    expect(identityIn(idToken(sub: 'a', email: 'a@b.c')), (
      id: 'a',
      label: 'a@b.c',
    ));
    expect(identityIn('not-a-token'), isNull);
    expect(identityIn('a.%%%.c'), isNull);
    expect(identityIn(null), isNull);
  });
}
