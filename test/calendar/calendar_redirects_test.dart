import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kapy_notes/calendar/calendar_model.dart';
import 'package:kapy_notes/calendar/calendar_oauth.dart';
import 'package:kapy_notes/calendar/calendar_redirects.dart';
import 'package:kapy_notes/core/deep_links.dart';
import 'package:kapy_notes/core/oauth/app_link_returns.dart';
import 'package:kapy_notes/core/oauth/oauth_random.dart';
import 'package:kapy_notes/core/oauth/web_auth_session.dart';
import 'package:kapy_notes/core/oauth/google_iphone.dart';

import 'calendar_fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('the phones\' redirects', () {
    test('Google\'s iPhone client answers to its id turned around', () {
      const id = '1234-abc.apps.googleusercontent.com';
      expect(googleIPhoneScheme(id), 'com.googleusercontent.apps.1234-abc');
      expect(
        googleIPhoneRedirect(id),
        'com.googleusercontent.apps.1234-abc:/oauthredirect',
      );
    });

    test('Outlook on an iPhone answers to the app\'s msauth address', () {
      expect(outlookIPhoneRedirect, 'msauth.com.kapybara.kapynotes://auth');
    });

    test('Android\'s hash is the base64 of the certificate\'s SHA-1, '
        'escaped in the redirect', () {
      // SHA-1("abc") is a9993e36…9cd0d89d.
      final hash = androidSignatureHash(utf8.encode('abc'));
      expect(hash, 'qZk+NkcGgWq6PiVxeFDCbJzQ2J0=');
      expect(hash.length, 28);
      expect(
        outlookAndroidRedirect(hash),
        'msauth://com.kapybara.kapynotes/qZk%2BNkcGgWq6PiVxeFDCbJzQ2J0%3D',
      );
      expect(
        Uri.decodeComponent(Uri.parse(outlookAndroidRedirect(hash)).path),
        '/$hash',
      );
    });
  });

  group('Android\'s answers', () {
    const redirect =
        'msauth://com.kapybara.kapynotes/qZk%2BNkcGgWq6PiVxeFDCbJzQ2J0%3D';
    Uri answer(String query) => Uri.parse('$redirect?$query');

    test(
      'the calendar waits on the app\'s msauth address and nothing else',
      () {
        expect(calendarReturns.isReturn(answer('code=c&state=st')), isTrue);
        expect(
          calendarReturns.isReturn(Uri.parse('kapynotes://sign-in?state=st')),
          isFalse,
        );
        expect(
          calendarReturns.isReturn(
            Uri.parse('msauth://com.other.app/x?code=c&state=st'),
          ),
          isFalse,
        );
        expect(
          calendarReturns.isReturn(Uri.parse('kapynotes://join/abc')),
          isFalse,
        );
      },
    );

    test('the app\'s links hand a calendar answer to the calendar alone, and '
        'never take it as a link to open', () async {
      final calendar = AppLinkReturns(scheme: 'msauth', host: phoneAppId);
      final account = AppLinkReturns(scheme: 'kapynotes', host: 'sign-in');
      final links = DeepLinks(
        const Stream.empty(),
        returns: account,
        calendar: calendar,
      );
      var told = 0;
      links.addListener(() => told++);
      final signingIn = account.wait('st', const Duration(minutes: 5));
      final connecting = calendar.wait('st', const Duration(minutes: 5));

      links.offer(answer('code=c&state=st'));
      expect(await connecting, {'code': 'c', 'state': 'st'});
      expect(account.waiting, isTrue, reason: 'a calendar never signs in');
      expect(links.pending, isNull);
      expect(told, 0);

      final again = calendar.wait('st', const Duration(minutes: 5));
      links.offer(Uri.parse('kapynotes://sign-in?handoff=h&state=st'));
      expect(await signingIn, {'handoff': 'h', 'state': 'st'});
      expect(calendar.waiting, isTrue, reason: 'a sign-in never connects one');
      calendar.stop('st');
      expect(await again, isNull);

      links.offer(Uri.parse('kapynotes://join/AbCdEfGhIjKlMnOpQrStUv'));
      expect(links.pending, isNotNull);
      links.dispose();
    });
  });

  group('signing in on a phone', () {
    late List<http.Request> posted;
    http.Client tokenEndpoint() => MockClient((request) async {
      posted.add(request);
      return http.Response(
        jsonEncode({
          'access_token': 'access',
          'refresh_token': 'refresh',
          'expires_in': 3599,
          'id_token': idToken(sub: 'o-1', username: 'sam@acme.com'),
        }),
        200,
        headers: {'content-type': 'application/json'},
      );
    });
    const channel = MethodChannel('kapynotes/calendar_sign_in');
    const sheetChannel = MethodChannel('kapynotes/web_auth_session');
    const sheet = WebAuthSession(sheetChannel);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    AppLinkReturns msauth() =>
        AppLinkReturns(scheme: 'msauth', host: phoneAppId);

    setUp(() => posted = []);
    tearDown(() {
      messenger.setMockMethodCallHandler(channel, null);
      messenger.setMockMethodCallHandler(sheetChannel, null);
    });

    test('Android: the page opens in a tab, the answer comes back as a link, '
        'and the code is swapped with the same redirect', () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'signingCertificate');
        return Uint8List.fromList(utf8.encode('abc'));
      });
      final redirects = msauth();
      final links = DeepLinks(const Stream.empty(), calendar: redirects);
      Uri? opened;
      final signIn = CalendarSignIn(
        client: tokenEndpoint(),
        redirects: AppLinkRedirect.opener(
          channel: channel,
          browser: (uri) async {
            opened = uri;
            final back = Uri.parse(uri.queryParameters['redirect_uri']!);
            scheduleMicrotask(
              () => links.offer(
                back.replace(
                  queryParameters: {
                    'code': 'the-code',
                    'state': uri.queryParameters['state'],
                  },
                ),
              ),
            );
            return true;
          },
          returns: redirects,
        ),
      );
      final result = await signIn.signIn(
        testProvider(CalendarKind.outlook),
        pkce: Pkce.fixed('v' * 64),
        state: 'st',
      );
      expect(result.account.label, 'sam@acme.com');
      const sent =
          'msauth://com.kapybara.kapynotes/qZk%2BNkcGgWq6PiVxeFDCbJzQ2J0%3D';
      expect(opened!.queryParameters['redirect_uri'], sent);
      final form = posted.single.bodyFields;
      expect(form['code'], 'the-code');
      expect(form['redirect_uri'], sent);
      expect(redirects.waiting, isFalse);
      links.dispose();
    });

    test('Android: no browser to open the page in fails, and leaves nothing '
        'waiting', () async {
      messenger.setMockMethodCallHandler(
        channel,
        (call) async => Uint8List.fromList([1, 2, 3]),
      );
      final redirects = msauth();
      final signIn = CalendarSignIn(
        client: tokenEndpoint(),
        redirects: AppLinkRedirect.opener(
          channel: channel,
          browser: (_) async => false,
          returns: redirects,
        ),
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
      expect(redirects.waiting, isFalse);
      expect(posted, isEmpty);
    });

    test('Android: with no signing certificate there is no redirect, so it '
        'fails before any page opens', () async {
      messenger.setMockMethodCallHandler(channel, (call) async => null);
      var opened = false;
      final signIn = CalendarSignIn(
        client: tokenEndpoint(),
        redirects: AppLinkRedirect.opener(
          channel: channel,
          browser: (_) async => opened = true,
          returns: msauth(),
        ),
      );
      await expectLater(
        signIn.signIn(testProvider(CalendarKind.outlook)),
        throwsA(isA<CalendarAuthException>()),
      );
      expect(opened, isFalse);
    });

    test('iPhone: iOS\'s sheet hands back the answer on the provider\'s '
        'scheme', () async {
      final asked = <MethodCall>[];
      messenger.setMockMethodCallHandler(sheetChannel, (call) async {
        asked.add(call);
        final url = Uri.parse((call.arguments as Map)['url'] as String);
        return '${url.queryParameters['redirect_uri']}'
            '?code=the-code&state=${url.queryParameters['state']}';
      });
      final signIn = CalendarSignIn(
        client: tokenEndpoint(),
        redirects: WebAuthRedirect.opener(sheet),
      );
      await signIn.signIn(testProvider(CalendarKind.outlook));
      final args = asked.single.arguments as Map;
      expect(args['scheme'], 'msauth.com.kapybara.kapynotes');
      expect(
        Uri.parse(args['url'] as String).queryParameters['redirect_uri'],
        outlookIPhoneRedirect,
      );
      expect(posted.single.bodyFields['redirect_uri'], outlookIPhoneRedirect);
    });

    test(
      'iPhone: Google signs in with the iPhone client\'s own scheme',
      () async {
        final asked = <MethodCall>[];
        messenger.setMockMethodCallHandler(sheetChannel, (call) async {
          asked.add(call);
          final url = Uri.parse((call.arguments as Map)['url'] as String);
          return '${url.queryParameters['redirect_uri']}'
              '?code=c&state=${url.queryParameters['state']}';
        });
        final provider = CalendarProvider(
          kind: CalendarKind.google,
          clientId: '1234-abc.apps.googleusercontent.com',
          authorizeUrl: CalendarProvider.googleIPhone.authorizeUrl,
          tokenUrl: CalendarProvider.googleIPhone.tokenUrl,
          scopes: CalendarProvider.googleIPhone.scopes,
          wantedScopes: const [],
          loopbackHost: '',
        );
        final signIn = CalendarSignIn(
          client: tokenEndpoint(),
          redirects: WebAuthRedirect.opener(sheet),
        );
        await signIn.signIn(provider);
        final args = asked.single.arguments as Map;
        expect(args['scheme'], 'com.googleusercontent.apps.1234-abc');
        final form = posted.single.bodyFields;
        expect(
          form['redirect_uri'],
          'com.googleusercontent.apps.1234-abc:/oauthredirect',
        );
        expect(form.containsKey('client_secret'), isFalse);
      },
    );

    test('iPhone: closing the sheet, or an answer for another sign-in, '
        'connects nothing', () async {
      final signIn = CalendarSignIn(
        client: tokenEndpoint(),
        redirects: WebAuthRedirect.opener(sheet),
      );
      Matcher cancelled = throwsA(
        isA<CalendarAuthException>().having(
          (e) => e.problem,
          'problem',
          CalendarAuthProblem.cancelled,
        ),
      );
      messenger.setMockMethodCallHandler(
        sheetChannel,
        (call) async => throw PlatformException(code: 'cancelled'),
      );
      await expectLater(
        signIn.signIn(testProvider(CalendarKind.outlook)),
        cancelled,
      );
      messenger.setMockMethodCallHandler(
        sheetChannel,
        (call) async => '$outlookIPhoneRedirect?code=c&state=someone-else',
      );
      await expectLater(
        signIn.signIn(testProvider(CalendarKind.outlook)),
        cancelled,
      );
      messenger.setMockMethodCallHandler(
        sheetChannel,
        (call) async => 'https://evil.example/?code=c',
      );
      await expectLater(
        signIn.signIn(testProvider(CalendarKind.outlook)),
        cancelled,
      );
      // The right state, on a scheme other than the one the sheet was given.
      messenger.setMockMethodCallHandler(sheetChannel, (call) async {
        final state = Uri.parse(
          (call.arguments as Map)['url'] as String,
        ).queryParameters['state'];
        return 'msauth.com.someone.else://auth?code=c&state=$state';
      });
      await expectLater(
        signIn.signIn(testProvider(CalendarKind.outlook)),
        cancelled,
      );
      expect(posted, isEmpty);
    });

    testWidgets('Android: coming back from a tab closed without an answer '
        'ends the sign-in as cancelled, not after the long wait', (
      tester,
    ) async {
      messenger.setMockMethodCallHandler(
        channel,
        (call) async => Uint8List.fromList([1, 2, 3]),
      );
      final redirects = msauth();
      final signIn = CalendarSignIn(
        client: tokenEndpoint(),
        redirects: AppLinkRedirect.opener(
          channel: channel,
          browser: (_) async => true,
          returns: redirects,
        ),
      );
      CalendarAuthProblem? problem;
      var ended = false;
      unawaited(
        signIn
            .signIn(testProvider(CalendarKind.outlook))
            .then<void>(
              (_) {},
              onError: (Object error) =>
                  problem = (error as CalendarAuthException).problem,
            )
            .whenComplete(() => ended = true),
      );
      await tester.pump();
      expect(redirects.waiting, isTrue);

      // The tab covers the app, and is closed without signing in.
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await tester.pump(redirects.settle - const Duration(milliseconds: 1));
      expect(ended, isFalse, reason: 'an answer may still come just after');
      await tester.pump(const Duration(milliseconds: 2));
      await tester.pump();
      expect(ended, isTrue);
      expect(problem, CalendarAuthProblem.cancelled);
      expect(redirects.waiting, isFalse);
      expect(posted, isEmpty);
    });
  });
}
