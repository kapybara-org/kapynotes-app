import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/foundation.dart' show TargetPlatform;
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kapy_notes/calendar/calendar_model.dart';
import 'package:kapy_notes/calendar/calendar_oauth.dart';
import 'package:kapy_notes/core/oauth/browser.dart';
import 'package:kapy_notes/core/oauth/oauth_random.dart';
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
  group('the provider\'s page', () {
    test('the browser is sent the challenge, the state and the scopes', () {
      final pkce = Pkce.fixed('v' * 64);
      final google = testProvider(CalendarKind.google);
      final uri = CalendarSignIn.authorizeUri(
        google,
        pkce,
        'the-state',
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
        'code_challenge': pkce.challenge,
        'code_challenge_method': 'S256',
        'access_type': 'offline',
        'prompt': 'consent',
      });
      final outlook = CalendarSignIn.authorizeUri(
        testProvider(CalendarKind.outlook),
        pkce,
        'the-state',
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

  group('a computer\'s redirect', () {
    Future<SignInRedirect> open(CalendarKind kind, {Duration? timeout}) =>
        LoopbackRedirect.opener((_) async => true)(
          testProvider(kind),
          's',
          timeout ?? const Duration(minutes: 5),
        );

    test('Google is sent back to 127.0.0.1, Microsoft to localhost, on the '
        'listener\'s port', () async {
      final google = await open(CalendarKind.google);
      final outlook = await open(CalendarKind.outlook);
      addTearDown(google.close);
      addTearDown(outlook.close);
      expect(google.redirectUri, matches(RegExp(r'^http://127\.0\.0\.1:\d+$')));
      expect(outlook.redirectUri, matches(RegExp(r'^http://localhost:\d+$')));
      final reply = await _visit(
        Uri.parse(outlook.redirectUri).port,
        '/?code=c&state=s',
        host: 'localhost',
      );
      expect(reply.$1, HttpStatus.ok);
      final answer = await outlook.answer(Uri.parse('https://example.com'));
      expect((answer as RedirectCode).code, 'c');
    });

    test('a refusal with the right state is passed on', () async {
      final redirect = await open(CalendarKind.google);
      final answer = redirect.answer(Uri.parse('https://example.com'));
      await _visit(
        Uri.parse(redirect.redirectUri).port,
        '/?error=access_denied&error_description=no&state=s',
      );
      final refused = await answer;
      expect(refused, isA<RedirectRefused>());
      expect((refused as RedirectRefused).error, 'access_denied');
      expect(refused.description, 'no');
    });

    test(
      'nobody coming back in time, or closing it, is a closed page',
      () async {
        final late = await open(
          CalendarKind.google,
          timeout: const Duration(milliseconds: 50),
        );
        expect(
          await late.answer(Uri.parse('https://example.com')),
          isA<RedirectClosed>(),
        );
        final closed = await open(CalendarKind.google);
        final answer = closed.answer(Uri.parse('https://example.com'));
        await closed.close();
        expect(await answer, isA<RedirectClosed>());
      },
    );

    test('a browser that won\'t open fails', () async {
      final redirect = await LoopbackRedirect.opener((_) async => false)(
        testProvider(CalendarKind.google),
        's',
        const Duration(minutes: 5),
      );
      addTearDown(redirect.close);
      await expectLater(
        redirect.answer(Uri.parse('https://example.com')),
        throwsA(isA<CalendarAuthException>()),
      );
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
      final pkce = Pkce.fixed('v' * 64);
      final result = await signIn.signIn(provider, pkce: pkce, state: 'st');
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

    test('To Do signs in once: Tasks.Read alone, no offline access, and the '
        'access token alone comes back', () async {
      tokenReply = {
        'access_token': 'access',
        'refresh_token': 'refresh',
        'expires_in': 3599,
        'id_token': idToken(sub: 'o-1', username: 'sam@acme.com'),
      };
      final asked = <Uri>[];
      final signIn = CalendarSignIn(
        client: tokenEndpoint(),
        browser: returning((uri) {
          asked.add(uri);
          return approve(uri);
        }),
      );
      final real = CalendarProvider.microsoftTasks;
      final tasks = CalendarProvider(
        kind: real.kind,
        clientId: 'client-tasks',
        authorizeUrl: real.authorizeUrl,
        tokenUrl: real.tokenUrl,
        scopes: real.scopes,
        wantedScopes: real.wantedScopes,
        loopbackHost: real.loopbackHost,
        extraParameters: real.extraParameters,
      );
      final tokens = await signIn.signInOnce(tasks);
      expect(tokens.accessToken, 'access');
      expect(tokens.refreshToken, isNull);
      expect(tokens.idToken, isNull);
      final scope = asked.single.queryParameters['scope'];
      expect(scope, 'https://graph.microsoft.com/Tasks.Read');
      expect(scope, isNot(contains('offline_access')));
      expect(asked.single.queryParameters['prompt'], 'select_account');
      expect(posted.single.bodyFields['grant_type'], 'authorization_code');
      expect(
        posted.single.bodyFields['scope'] ?? '',
        isNot(contains('offline_access')),
      );
    });

    test('the calendar sign-in still refuses tokens with no refresh token, '
        'while To Do takes them', () async {
      tokenReply = {
        'access_token': 'access',
        'expires_in': 3599,
        'id_token': idToken(sub: 'o-1', username: 'sam@acme.com'),
      };
      final signIn = CalendarSignIn(
        client: tokenEndpoint(),
        browser: returning(approve),
      );
      await expectLater(
        signIn.signIn(testProvider(CalendarKind.outlook)),
        throwsA(
          isA<CalendarAuthException>().having(
            (e) => e.problem,
            'problem',
            CalendarAuthProblem.failed,
          ),
        ),
      );
    });

    test('an organisation that must approve the app first says an admin is '
        'needed', () async {
      final signIn = CalendarSignIn(
        client: tokenEndpoint(),
        browser: returning(
          (uri) =>
              'error=access_denied&error_description=AADSTS90095%3A+admin'
              '&state=${uri.queryParameters['state']}',
        ),
      );
      await expectLater(
        signIn.signInOnce(testProvider(CalendarKind.outlook)),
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

    group('signing in again to change events', () {
      const account = CalendarAccount(
        kind: CalendarKind.google,
        id: 'g-1',
        label: 'sam@rivera.studio',
      );
      const changing =
          'openid https://www.googleapis.com/auth/calendar.calendarlist.readonly '
          'https://www.googleapis.com/auth/calendar.events';
      late Uri opened;

      BrowserLauncher watching(BrowserLauncher browser) => (uri) {
        opened = uri;
        return browser(uri);
      };

      CalendarProvider google() => testProvider(
        CalendarKind.google,
        wantedScopes: CalendarProvider.google.wantedScopes,
      );

      test('asks for events in place of reading them, names the account, and '
          'answers the tokens', () async {
        tokenReply['scope'] = changing;
        final signIn = CalendarSignIn(
          client: tokenEndpoint(),
          browser: watching(returning(approve)),
        );
        final tokens = await signIn.signInToChange(google(), account);
        expect(tokens.refreshToken, 'refresh');
        expect(
          opened.queryParameters['scope']!.split(' '),
          allOf(
            contains('https://www.googleapis.com/auth/calendar.events'),
            isNot(
              contains(
                'https://www.googleapis.com/auth/calendar.events.readonly',
              ),
            ),
            contains(
              'https://www.googleapis.com/auth/calendar.calendarlist.readonly',
            ),
          ),
        );
        expect(opened.queryParameters['login_hint'], 'sam@rivera.studio');
        expect(
          posted.where((r) => r.url == CalendarProvider.google.revokeUrl),
          isEmpty,
        );
      });

      test('Outlook asks for Calendars.ReadWrite', () {
        final uri = CalendarSignIn.authorizeUri(
          testProvider(CalendarKind.outlook).toChange,
          Pkce.fixed('v' * 64),
          'st',
          'http://localhost:5000',
          hint: 'sam@acme.com',
        );
        expect(
          uri.queryParameters['scope'],
          'openid email offline_access '
          'https://graph.microsoft.com/Calendars.ReadWrite',
        );
        expect(uri.queryParameters['login_hint'], 'sam@acme.com');
      });

      test('the first sign-in names no account', () {
        final uri = CalendarSignIn.authorizeUri(
          google(),
          Pkce.fixed('v' * 64),
          'st',
          'http://127.0.0.1:5000',
        );
        expect(uri.queryParameters.containsKey('login_hint'), isFalse);
      });

      test(
        'the change box left unticked stops it, and nothing is revoked',
        () async {
          final signIn = CalendarSignIn(
            client: tokenEndpoint(),
            browser: returning(approve),
          );
          await expectLater(
            signIn.signInToChange(google(), account),
            throwsA(
              isA<CalendarAuthException>().having(
                (e) => e.problem,
                'problem',
                CalendarAuthProblem.missingAccess,
              ),
            ),
          );
          expect(
            posted.where((r) => r.url == CalendarProvider.google.revokeUrl),
            isEmpty,
          );
        },
      );

      test('another account signed in on the page stops it', () async {
        tokenReply['scope'] = changing;
        tokenReply['id_token'] = idToken(sub: 'g-2', email: 'other@x.com');
        final signIn = CalendarSignIn(
          client: tokenEndpoint(),
          browser: returning(approve),
        );
        await expectLater(
          signIn.signInToChange(google(), account),
          throwsA(
            isA<CalendarAuthException>().having(
              (e) => e.problem,
              'problem',
              CalendarAuthProblem.failed,
            ),
          ),
        );
        expect(
          posted.where((r) => r.url == CalendarProvider.google.revokeUrl),
          isEmpty,
        );
      });

      test(
        'a refresh of tokens that change events asks for the same',
        () async {
          final signIn = CalendarSignIn(client: tokenEndpoint());
          await signIn.refresh(
            testProvider(CalendarKind.outlook).toChange,
            'old',
          );
          expect(
            posted.last.bodyFields['scope'],
            contains('https://graph.microsoft.com/Calendars.ReadWrite'),
          );
        },
      );
    });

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
