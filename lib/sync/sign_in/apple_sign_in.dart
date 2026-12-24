import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart'
    show AppLifecycleListener, StringCharacters;

import '../../core/oauth/app_link_returns.dart';
import '../../core/oauth/browser.dart';
import '../../core/oauth/loopback_receiver.dart';
import '../../core/oauth/oauth_random.dart';
import '../auth_api.dart';
import 'sign_in_flow.dart';

/// The most of a name the server takes (the contract's `name`, 100 UTF-16
/// units). A longer one is cut at a whole character, rather than failing the
/// whole sign-in over it.
const int appleNameLimit = 100;

String appleNameForServer(String name) {
  if (name.length <= appleNameLimit) return name;
  final kept = StringBuffer();
  for (final character in name.characters) {
    if (kept.length + character.length > appleNameLimit) break;
    kept.write(character);
  }
  return kept.toString().trimRight();
}

/// The channel to iOS's own Sign in with Apple (ios/Runner/AppleSignIn.swift).
const MethodChannel appleSignInChannel = MethodChannel(
  'kapynotes/apple_sign_in',
);

/// Where Android's Apple sign-in comes back: `kapynotes://sign-in`, which
/// [DeepLinks] offers here before anything else sees it.
final AppLinkReturns signInReturns = AppLinkReturns(
  scheme: 'kapynotes',
  host: 'sign-in',
);

/// Apple's sign-in on each kind of device: Apple's own sheet on an iPhone,
/// and everywhere else Apple's page in a browser, which answers our server,
/// which hands the answer back to the app as a one-time handoff: to
/// 127.0.0.1 on a computer, and to `kapynotes://sign-in` on Android.
class AppleSignIn {
  AppleSignIn({
    required this.api,
    this.channel = appleSignInChannel,
    this.browser = openInSystemBrowser,
    this.tab = openInBrowserTab,
    AppLinkReturns? returns,
    this.timeout = const Duration(minutes: 5),
  }) : returns = returns ?? signInReturns;

  /// The server's address, where `sign-in/apple/start` is.
  final Uri api;
  final MethodChannel channel;
  final BrowserLauncher browser;
  final BrowserLauncher tab;
  final AppLinkReturns returns;
  final Duration timeout;

  LoopbackReceiver? _receiver;
  String? _waitingState;

  Future<void> cancel() async {
    await _receiver?.close();
    if (_waitingState case final state?) returns.stop(state);
  }

  /// Apple's start page on our server, for [to] with [state] and [nonce].
  Uri startUri({
    required String to,
    required String state,
    required SignInNonce nonce,
    int? port,
  }) => api
      .resolve('sign-in/apple/start')
      .replace(
        queryParameters: {
          'to': to,
          'port': ?port?.toString(),
          'state': state,
          'nonce': nonce.hash,
        },
      );

  /// On an iPhone or iPad: Apple's own sheet, asking for the name and the
  /// email. Apple gives the name only the first time, so it goes along
  /// whenever there is one.
  Future<SignInFlowResult> onIPhone() async {
    final nonce = SignInNonce.generate();
    final Map<Object?, Object?>? answer;
    try {
      answer = await channel.invokeMethod<Map<Object?, Object?>>('signIn', {
        'nonce': nonce.hash,
      });
    } on PlatformException catch (error) {
      return error.code == 'cancelled'
          ? const SignInFlowCancelled()
          : const SignInFlowFailed(SignInFlowProblem.failed);
    } on MissingPluginException {
      return const SignInFlowFailed(SignInFlowProblem.failed);
    }
    final identityToken = answer?['identityToken'];
    if (identityToken is! String || identityToken.isEmpty) {
      return const SignInFlowFailed(SignInFlowProblem.failed);
    }
    final code = answer?['authorizationCode'];
    final name = appleNameForServer(
      [answer?['givenName'], answer?['familyName']]
          .whereType<String>()
          .map((part) => part.trim())
          .where((part) => part.isNotEmpty)
          .join(' '),
    );
    return SignInFlowCredential(
      ProviderCredential(
        provider: SignInProvider.apple,
        nonce: nonce.raw,
        idToken: identityToken,
        authorizationCode: code is String && code.isNotEmpty ? code : null,
        name: name.isEmpty ? null : name,
      ),
    );
  }

  /// On a computer: Apple's page in the system browser, by way of the
  /// server, back to 127.0.0.1 with a handoff.
  Future<SignInFlowResult> onComputer() async {
    final nonce = SignInNonce.generate();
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
        startUri(
          to: 'loopback',
          port: receiver.port,
          state: state,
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
      return handoffResult(answer, nonce);
    } finally {
      if (identical(_receiver, receiver)) _receiver = null;
      await receiver.close();
    }
  }

  /// On Android: Apple's page in a browser tab, by way of the server, back
  /// to `kapynotes://sign-in` with a handoff. Coming back to the app with
  /// nothing, once the tab is closed, is a cancel.
  Future<SignInFlowResult> onAndroid() async {
    final nonce = SignInNonce.generate();
    final state = randomUrlSafe();
    _waitingState = state;
    final waiting = returns.wait(state, timeout);
    AppLifecycleListener? lifecycle;
    try {
      if (!await tab(startUri(to: 'app', state: state, nonce: nonce))) {
        returns.stop(state);
        await waiting;
        return const SignInFlowFailed(SignInFlowProblem.failed);
      }
      lifecycle = AppLifecycleListener(onResume: returns.resumed);
      final answer = await waiting;
      if (answer == null) {
        return returns.timedOut(state)
            ? const SignInFlowFailed(SignInFlowProblem.timedOut)
            : const SignInFlowCancelled();
      }
      return handoffResult(answer, nonce);
    } finally {
      lifecycle?.dispose();
      if (_waitingState == state) _waitingState = null;
      returns.stop(state);
    }
  }

  /// What the server's answer says: a handoff to send with [nonce], or
  /// Apple's page closed, or a failure.
  static SignInFlowResult handoffResult(
    Map<String, String> answer,
    SignInNonce nonce,
  ) {
    final handoff = answer['handoff'];
    if (handoff != null && handoff.isNotEmpty) {
      return SignInFlowCredential(
        ProviderCredential(
          provider: SignInProvider.apple,
          nonce: nonce.raw,
          handoff: handoff,
        ),
      );
    }
    return answer['error'] == 'cancelled'
        ? const SignInFlowCancelled()
        : const SignInFlowFailed(SignInFlowProblem.failed);
  }
}
