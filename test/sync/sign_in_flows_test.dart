import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kapy_notes/core/oauth/app_link_returns.dart';
import 'package:kapy_notes/core/oauth/oauth_random.dart';
import 'package:kapy_notes/core/oauth/web_auth_session.dart';
import 'package:kapy_notes/sync/auth_api.dart';
import 'package:kapy_notes/sync/sign_in/apple_sign_in.dart';
import 'package:kapy_notes/sync/sign_in/google_sign_in.dart';
import 'package:kapy_notes/sync/sign_in/sign_in_flow.dart';

/// A browser that comes straight back to the loopback address with what
/// [answer] makes of the page it was opened at.
Future<bool> Function(Uri) _browserAnswering(
  Map<String, String> Function(Uri page) answer, {
  List<Uri>? opened,
  required Uri Function(Uri page) back,
}) => (page) async {
  opened?.add(page);
  unawaited(() async {
    final client = HttpClient();
    try {
      final request = await client.getUrl(
        back(page).replace(queryParameters: answer(page)),
      );
      await (await request.close()).drain<void>();
    } finally {
      client.close(force: true);
    }
  }());
  return true;
};

const _clients = GoogleClients(
  desktop: 'desktop.apps.googleusercontent.com',
  desktopSecret: 'secret',
  iPhone: '1234-abc.apps.googleusercontent.com',
  web: 'web.apps.googleusercontent.com',
);

http.Client _tokenEndpoint(List<http.Request> seen, {int status = 200}) =>
    MockClient((request) async {
      seen.add(request);
      return http.Response(
        jsonEncode({'id_token': 'google-id-token', 'access_token': 'a'}),
        status,
      );
    });

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Google on a computer', () {
    test(
      'asks for openid email with a hashed nonce, and swaps the code',
      () async {
        final opened = <Uri>[];
        final token = <http.Request>[];
        final google = GoogleSignIn(
          clients: _clients,
          client: _tokenEndpoint(token),
          browser: _browserAnswering(
            (page) => {
              'code': 'the-code',
              'state': page.queryParameters['state']!,
            },
            opened: opened,
            back: (page) => Uri.parse(page.queryParameters['redirect_uri']!),
          ),
        );
        final result = await google.onComputer();
        expect(result, isA<SignInFlowCredential>());
        final credential = (result as SignInFlowCredential).credential;
        final page = opened.single.queryParameters;
        expect(opened.single.host, 'accounts.google.com');
        expect(page['scope'], 'openid email');
        expect(page['prompt'], 'select_account');
        expect(page['client_id'], _clients.desktop);
        expect(page['code_challenge_method'], 'S256');
        expect(page['redirect_uri'], startsWith('http://127.0.0.1:'));
        expect(credential.provider, SignInProvider.google);
        expect(credential.idToken, 'google-id-token');
        expect(credential.nonce, hasLength(43));
        expect(page['nonce'], SignInNonce.fixed(credential.nonce).hash);

        final swap = token.single.bodyFields;
        expect(swap['code'], 'the-code');
        expect(swap['client_id'], _clients.desktop);
        expect(swap['client_secret'], 'secret');
        expect(swap['redirect_uri'], page['redirect_uri']);
        expect(sha256UrlSafe(swap['code_verifier']!), page['code_challenge']);
      },
    );

    test('saying no on Google\'s page is a cancel', () async {
      final google = GoogleSignIn(
        clients: _clients,
        client: _tokenEndpoint([]),
        browser: _browserAnswering(
          (page) => {
            'error': 'access_denied',
            'state': page.queryParameters['state']!,
          },
          back: (page) => Uri.parse(page.queryParameters['redirect_uri']!),
        ),
      );
      expect(await google.onComputer(), isA<SignInFlowCancelled>());
    });

    test('a token endpoint that refuses is a failure', () async {
      final google = GoogleSignIn(
        clients: _clients,
        client: _tokenEndpoint([], status: 400),
        browser: _browserAnswering(
          (page) => {'code': 'c', 'state': page.queryParameters['state']!},
          back: (page) => Uri.parse(page.queryParameters['redirect_uri']!),
        ),
      );
      expect(
        (await google.onComputer() as SignInFlowFailed).problem,
        SignInFlowProblem.failed,
      );
    });

    test('nothing back in time is a timeout; cancel is a cancel', () async {
      final quiet = GoogleSignIn(
        clients: _clients,
        client: _tokenEndpoint([]),
        browser: (_) async => true,
        timeout: const Duration(milliseconds: 50),
      );
      expect(
        (await quiet.onComputer() as SignInFlowFailed).problem,
        SignInFlowProblem.timedOut,
      );

      final closed = GoogleSignIn(
        clients: _clients,
        client: _tokenEndpoint([]),
        browser: (_) async => true,
      );
      final running = closed.onComputer();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await closed.cancel();
      expect(await running, isA<SignInFlowCancelled>());
    });

    test('a browser that will not open is a failure', () async {
      final google = GoogleSignIn(
        clients: _clients,
        client: _tokenEndpoint([]),
        browser: (_) async => false,
      );
      expect(await google.onComputer(), isA<SignInFlowFailed>());
    });
  });

  group('Google on an iPhone', () {
    const channel = MethodChannel('test/web_auth');

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    test(
      "comes back to the iOS client's own scheme and swaps the code",
      () async {
        final token = <http.Request>[];
        Map<Object?, Object?>? asked;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (call) async {
              asked = call.arguments as Map<Object?, Object?>;
              final page = Uri.parse(asked!['url']! as String);
              return '${page.queryParameters['redirect_uri']}?code=c&state=${page.queryParameters['state']}';
            });
        final google = GoogleSignIn(
          clients: _clients,
          client: _tokenEndpoint(token),
          sheet: const WebAuthSession(channel),
        );
        final result = await google.onIPhone();
        expect(result, isA<SignInFlowCredential>());
        expect(asked!['scheme'], 'com.googleusercontent.apps.1234-abc');
        final page = Uri.parse(asked!['url']! as String).queryParameters;
        expect(
          page['redirect_uri'],
          'com.googleusercontent.apps.1234-abc:/oauthredirect',
        );
        expect(page['scope'], 'openid email');
        expect(token.single.bodyFields.containsKey('client_secret'), isFalse);
      },
    );

    test('an answer with another state swaps nothing', () async {
      final token = <http.Request>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            final page = Uri.parse(
              (call.arguments as Map<Object?, Object?>)['url']! as String,
            );
            return '${page.queryParameters['redirect_uri']}?code=c&state=other';
          });
      final google = GoogleSignIn(
        clients: _clients,
        client: _tokenEndpoint(token),
        sheet: const WebAuthSession(channel),
      );
      expect(await google.onIPhone(), isA<SignInFlowCancelled>());
      expect(token, isEmpty);
    });

    test('closing the sheet is a cancel', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            channel,
            (call) async => throw PlatformException(code: 'cancelled'),
          );
      final google = GoogleSignIn(
        clients: _clients,
        client: _tokenEndpoint([]),
        sheet: const WebAuthSession(channel),
      );
      expect(await google.onIPhone(), isA<SignInFlowCancelled>());
    });
  });

  group('Google on Android', () {
    const channel = MethodChannel('test/google');

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    test(
      'Credential Manager gets the web client and the hashed nonce',
      () async {
        Map<Object?, Object?>? asked;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (call) async {
              asked = call.arguments as Map<Object?, Object?>;
              return 'android-id-token';
            });
        final google = GoogleSignIn(clients: _clients, channel: channel);
        final result = await google.onAndroid() as SignInFlowCredential;
        expect(asked!['serverClientId'], _clients.web);
        expect(
          asked!['nonce'],
          SignInNonce.fixed(result.credential.nonce).hash,
        );
        expect(result.credential.idToken, 'android-id-token');
      },
    );

    test('closing it, or no account to choose, is a cancel', () async {
      for (final code in ['cancelled', 'no-credential']) {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
              channel,
              (call) async => throw PlatformException(code: code),
            );
        final google = GoogleSignIn(clients: _clients, channel: channel);
        expect(
          await google.onAndroid(),
          isA<SignInFlowCancelled>(),
          reason: code,
        );
      }
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            channel,
            (call) async => throw PlatformException(code: 'failed'),
          );
      expect(
        await GoogleSignIn(clients: _clients, channel: channel).onAndroid(),
        isA<SignInFlowFailed>(),
      );
    });
  });

  group('Apple', () {
    final api = Uri.parse('https://sync.test/');

    test('on a computer, by way of the server, back to 127.0.0.1', () async {
      final opened = <Uri>[];
      final apple = AppleSignIn(
        api: api,
        browser: _browserAnswering(
          (page) => {
            'handoff': 'h' * 20,
            'state': page.queryParameters['state']!,
          },
          opened: opened,
          back: (page) =>
              Uri.parse('http://127.0.0.1:${page.queryParameters['port']}/'),
        ),
      );
      final result = await apple.onComputer() as SignInFlowCredential;
      final page = opened.single;
      expect(page.path, '/sign-in/apple/start');
      expect(page.queryParameters['to'], 'loopback');
      expect(int.parse(page.queryParameters['port']!), greaterThan(0));
      expect(page.queryParameters['state'], hasLength(43));
      expect(
        page.queryParameters['nonce'],
        SignInNonce.fixed(result.credential.nonce).hash,
      );
      expect(result.credential.handoff, 'h' * 20);
      expect(result.credential.idToken, isNull);
    });

    test("the server's cancelled and failed answers", () async {
      for (final (error, type) in [
        ('cancelled', SignInFlowCancelled),
        ('failed', SignInFlowFailed),
      ]) {
        final apple = AppleSignIn(
          api: api,
          browser: _browserAnswering(
            (page) => {'error': error, 'state': page.queryParameters['state']!},
            back: (page) =>
                Uri.parse('http://127.0.0.1:${page.queryParameters['port']}/'),
          ),
        );
        expect((await apple.onComputer()).runtimeType, type);
      }
    });

    test('on Android, a browser tab whose answer comes back as a link', () async {
      final returns = AppLinkReturns(scheme: 'kapynotes', host: 'sign-in');
      final opened = <Uri>[];
      final apple = AppleSignIn(
        api: api,
        returns: returns,
        tab: (page) async {
          opened.add(page);
          scheduleMicrotask(() {
            returns.offer(
              Uri.parse(
                'kapynotes://sign-in?handoff=${'h' * 20}&state=${page.queryParameters['state']}',
              ),
            );
          });
          return true;
        },
      );
      final result = await apple.onAndroid() as SignInFlowCredential;
      expect(opened.single.queryParameters['to'], 'app');
      expect(opened.single.queryParameters.containsKey('port'), isFalse);
      expect(result.credential.handoff, 'h' * 20);
      expect(returns.waiting, isFalse);
    });

    test('on Android, coming back with nothing is a cancel', () async {
      final returns = AppLinkReturns(
        scheme: 'kapynotes',
        host: 'sign-in',
        settle: const Duration(milliseconds: 10),
      );
      final apple = AppleSignIn(
        api: api,
        returns: returns,
        tab: (page) async {
          scheduleMicrotask(returns.resumed);
          return true;
        },
      );
      expect(await apple.onAndroid(), isA<SignInFlowCancelled>());
    });

    group('on an iPhone', () {
      const channel = MethodChannel('test/apple');

      tearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      test("sends Apple's token, code and the name it gave", () async {
        Map<Object?, Object?>? asked;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (call) async {
              asked = call.arguments as Map<Object?, Object?>;
              return {
                'identityToken': 'apple-id-token',
                'authorizationCode': 'apple-code',
                'givenName': 'Ada',
                'familyName': 'Lovelace',
              };
            });
        final apple = AppleSignIn(api: api, channel: channel);
        final result = await apple.onIPhone() as SignInFlowCredential;
        expect(
          asked!['nonce'],
          SignInNonce.fixed(result.credential.nonce).hash,
        );
        expect(result.credential.idToken, 'apple-id-token');
        expect(result.credential.authorizationCode, 'apple-code');
        expect(result.credential.name, 'Ada Lovelace');
      });

      test(
        'a name longer than the server takes is cut at a whole character',
        () {
          expect(appleNameForServer('Ada Lovelace'), 'Ada Lovelace');
          final long = '${'a' * 99}👩‍💻 Lovelace';
          final cut = appleNameForServer(long);
          expect(cut, 'a' * 99);
          expect(appleNameForServer('b' * 150), 'b' * 100);
        },
      );

      test(
        "a long name from Apple reaches the server cut to its limit",
        () async {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(
                channel,
                (call) async => {
                  'identityToken': 'apple-id-token',
                  'authorizationCode': 'apple-code',
                  'givenName': 'b' * 150,
                },
              );
          final apple = AppleSignIn(api: api, channel: channel);
          final result = await apple.onIPhone() as SignInFlowCredential;
          expect(result.credential.name, 'b' * appleNameLimit);
        },
      );

      test('no name the second time, and closing the sheet', () async {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
              channel,
              (call) async => {'identityToken': 'apple-id-token'},
            );
        final apple = AppleSignIn(api: api, channel: channel);
        final result = await apple.onIPhone() as SignInFlowCredential;
        expect(result.credential.name, isNull);
        expect(result.credential.authorizationCode, isNull);

        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
              channel,
              (call) async => throw PlatformException(code: 'cancelled'),
            );
        expect(await apple.onIPhone(), isA<SignInFlowCancelled>());
      });
    });
  });
}
