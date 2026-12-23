import 'dart:async';
import 'dart:convert';
import 'dart:io' show SocketException;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import '../../core/oauth/browser.dart';
import '../../core/oauth/loopback_receiver.dart';
import '../../core/oauth/oauth_random.dart';
import '../../core/oauth/web_auth_session.dart';
import '../auth_api.dart';
import 'sign_in_flow.dart';

/// This build's Google clients. The IDs come in at build time
/// (`--dart-define`) and are never in the repository; one left empty
/// leaves Google off where it would be used.
class GoogleClients {
  const GoogleClients({
    this.desktop = '',
    this.desktopSecret = '',
    this.iPhone = '',
    this.web = '',
  });

  static const GoogleClients fromEnvironment = GoogleClients(
    desktop: String.fromEnvironment('KAPYNOTES_GOOGLE_CLIENT_ID'),
    desktopSecret: String.fromEnvironment('KAPYNOTES_GOOGLE_CLIENT_SECRET'),
    iPhone: String.fromEnvironment('KAPYNOTES_GOOGLE_IOS_CLIENT_ID'),
    web: String.fromEnvironment('KAPYNOTES_GOOGLE_WEB_CLIENT_ID'),
  );

  /// Mac, Windows and Linux: a desktop client, which takes a loopback
  /// redirect on any port. Google wants its secret at the token endpoint
  /// though an app can't keep one; PKCE is what protects the code.
  final String desktop;
  final String desktopSecret;

  /// iPhone and iPad: an iOS client, which answers to its ID turned around
  /// as a scheme.
  final String iPhone;

  /// Android: the web client, which Credential Manager names as the server
  /// the token is for.
  final String web;
}

/// What Google is asked for: who the person is, and nothing else.
const String googleSignInScope = 'openid email';

final Uri googleAuthorizeUrl = Uri.parse(
  'https://accounts.google.com/o/oauth2/v2/auth',
);
final Uri googleTokenUrl = Uri.parse('https://oauth2.googleapis.com/token');

/// The scheme an iOS client answers to: its ID turned around,
/// `com.googleusercontent.apps.<id>`.
String googleIPhoneScheme(String clientId) {
  const suffix = '.apps.googleusercontent.com';
  final id = clientId.endsWith(suffix)
      ? clientId.substring(0, clientId.length - suffix.length)
      : clientId;
  return 'com.googleusercontent.apps.$id';
}

String googleIPhoneRedirect(String clientId) =>
    '${googleIPhoneScheme(clientId)}:/oauthredirect';

/// Google's page for [clientId], sending the browser back to [redirectUri].
Uri googleAuthorizeUri({
  required String clientId,
  required String redirectUri,
  required String state,
  required Pkce pkce,
  required SignInNonce nonce,
}) => googleAuthorizeUrl.replace(
  queryParameters: {
    'client_id': clientId,
    'response_type': 'code',
    'redirect_uri': redirectUri,
    'scope': googleSignInScope,
    'state': state,
    'code_challenge': pkce.challenge,
    'code_challenge_method': 'S256',
    'nonce': nonce.hash,
    'prompt': 'select_account',
  },
);

/// The channel to Android's Credential Manager (GoogleSignIn.kt).
const MethodChannel googleSignInChannel = MethodChannel(
  'kapynotes/google_sign_in',
);

/// Google's sign-in on each kind of device: the system browser with a
/// loopback redirect on a computer, iOS's sign-in sheet on an iPhone, and
/// Credential Manager on Android. Every one ends with an ID token for
/// [SignInFlowCredential], swapped for on the device where there's a code.
class GoogleSignIn {
  GoogleSignIn({
    required this.clients,
    http.Client? client,
    this.browser = openInSystemBrowser,
    this.sheet = const WebAuthSession(),
    this.channel = googleSignInChannel,
    this.timeout = const Duration(minutes: 5),
  }) : _client = client ?? http.Client();

  final GoogleClients clients;
  final http.Client _client;
  final BrowserLauncher browser;
  final WebAuthSession sheet;
  final MethodChannel channel;
  final Duration timeout;

  LoopbackReceiver? _receiver;
  bool _sheetShowing = false;

  /// Stops a sign-in waiting on the browser or the sheet.
  Future<void> cancel() async {
    await _receiver?.close();
    if (_sheetShowing) await sheet.cancel();
  }

  /// On a computer: Google's page in the system browser, back to
  /// 127.0.0.1, and the code swapped here with the PKCE verifier.
  Future<SignInFlowResult> onComputer() async {
    final clientId = clients.desktop;
    if (clientId.isEmpty) {
      return const SignInFlowFailed(SignInFlowProblem.failed);
    }
    final nonce = SignInNonce.generate();
    final pkce = Pkce.generate();
    final state = randomUrlSafe();
    final LoopbackReceiver receiver;
    try {
      receiver = await LoopbackReceiver.start(state: state, timeout: timeout);
    } catch (_) {
      return const SignInFlowFailed(SignInFlowProblem.failed);
    }
    _receiver = receiver;
    try {
      final opened = await browser(
        googleAuthorizeUri(
          clientId: clientId,
          redirectUri: receiver.redirectUri,
          state: state,
          pkce: pkce,
          nonce: nonce,
        ),
      );
      if (!opened) return const SignInFlowFailed(SignInFlowProblem.failed);
      final answer = await receiver.answer;
      if (answer == null) {
        return receiver.timedOut
            ? const SignInFlowFailed(SignInFlowProblem.timedOut)
            : const SignInFlowCancelled();
      }
      return await _finish(
        answer,
        clientId: clientId,
        secret: clients.desktopSecret,
        redirectUri: receiver.redirectUri,
        pkce: pkce,
        nonce: nonce,
      );
    } finally {
      if (identical(_receiver, receiver)) _receiver = null;
      await receiver.close();
    }
  }

  /// On an iPhone or iPad: Google's page in iOS's sign-in sheet, back to
  /// the iOS client's own scheme, and the code swapped here.
  Future<SignInFlowResult> onIPhone() async {
    final clientId = clients.iPhone;
    if (clientId.isEmpty) {
      return const SignInFlowFailed(SignInFlowProblem.failed);
    }
    final nonce = SignInNonce.generate();
    final pkce = Pkce.generate();
    final state = randomUrlSafe();
    final redirect = googleIPhoneRedirect(clientId);
    final Uri? back;
    _sheetShowing = true;
    try {
      back = await sheet.start(
        googleAuthorizeUri(
          clientId: clientId,
          redirectUri: redirect,
          state: state,
          pkce: pkce,
          nonce: nonce,
        ),
        googleIPhoneScheme(clientId),
      );
    } on WebAuthSessionFailed {
      return const SignInFlowFailed(SignInFlowProblem.failed);
    } finally {
      _sheetShowing = false;
    }
    if (back == null) return const SignInFlowCancelled();
    final query = back.queryParameters;
    if (query['state'] != state) return const SignInFlowCancelled();
    return _finish(
      query,
      clientId: clientId,
      redirectUri: redirect,
      pkce: pkce,
      nonce: nonce,
    );
  }

  /// On Android: Credential Manager's own sheet, which hands the ID token
  /// straight back. Closing it, or having no Google account to choose, is
  /// a cancel.
  Future<SignInFlowResult> onAndroid() async {
    final serverClientId = clients.web;
    if (serverClientId.isEmpty) {
      return const SignInFlowFailed(SignInFlowProblem.failed);
    }
    final nonce = SignInNonce.generate();
    final String? idToken;
    try {
      idToken = await channel.invokeMethod<String>('signIn', {
        'serverClientId': serverClientId,
        'nonce': nonce.hash,
      });
    } on PlatformException catch (error) {
      return switch (error.code) {
        'cancelled' || 'no-credential' => const SignInFlowCancelled(),
        'offline' => const SignInFlowFailed(SignInFlowProblem.offline),
        _ => const SignInFlowFailed(SignInFlowProblem.failed),
      };
    } on MissingPluginException {
      return const SignInFlowFailed(SignInFlowProblem.failed);
    }
    if (idToken == null || idToken.isEmpty) {
      return const SignInFlowFailed(SignInFlowProblem.failed);
    }
    return SignInFlowCredential(
      ProviderCredential(
        provider: SignInProvider.google,
        nonce: nonce.raw,
        idToken: idToken,
      ),
    );
  }

  Future<SignInFlowResult> _finish(
    Map<String, String> answer, {
    required String clientId,
    String secret = '',
    required String redirectUri,
    required Pkce pkce,
    required SignInNonce nonce,
  }) async {
    final code = answer['code'];
    if (code == null || code.isEmpty) {
      // access_denied is the person saying no on Google's page.
      return answer['error'] == 'access_denied'
          ? const SignInFlowCancelled()
          : const SignInFlowFailed(SignInFlowProblem.failed);
    }
    final idToken = await _swap(
      clientId: clientId,
      secret: secret,
      code: code,
      redirectUri: redirectUri,
      pkce: pkce,
    );
    return switch (idToken) {
      (token: final String token, problem: null) => SignInFlowCredential(
        ProviderCredential(
          provider: SignInProvider.google,
          nonce: nonce.raw,
          idToken: token,
        ),
      ),
      (token: _, problem: final problem) => SignInFlowFailed(
        problem ?? SignInFlowProblem.failed,
      ),
    };
  }

  /// Swaps the code at Google's token endpoint for the ID token. Only the
  /// ID token is kept; the access token it comes with is for nothing.
  Future<({String? token, SignInFlowProblem? problem})> _swap({
    required String clientId,
    required String secret,
    required String code,
    required String redirectUri,
    required Pkce pkce,
  }) async {
    final http.Response response;
    try {
      response = await _client
          .post(
            googleTokenUrl,
            headers: const {'accept': 'application/json'},
            body: {
              'client_id': clientId,
              if (secret.isNotEmpty) 'client_secret': secret,
              'code': code,
              'code_verifier': pkce.verifier,
              'grant_type': 'authorization_code',
              'redirect_uri': redirectUri,
            },
          )
          .timeout(const Duration(seconds: 30));
    } on TimeoutException {
      return (token: null, problem: SignInFlowProblem.offline);
    } on SocketException {
      return (token: null, problem: SignInFlowProblem.offline);
    } on http.ClientException {
      return (token: null, problem: SignInFlowProblem.offline);
    }
    if (response.statusCode != 200) {
      debugPrint('KapyNotes: Google sign-in answered ${response.statusCode}');
      return (token: null, problem: SignInFlowProblem.failed);
    }
    try {
      final body = jsonDecode(response.body);
      final token = body is Map ? body['id_token'] : null;
      if (token is String && token.isNotEmpty) {
        return (token: token, problem: null);
      }
    } on FormatException {
      // As below.
    }
    return (token: null, problem: SignInFlowProblem.failed);
  }
}
