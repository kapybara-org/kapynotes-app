import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:url_launcher/url_launcher.dart';

import '../core/platform.dart';
import 'calendar_model.dart';
import 'calendar_oauth.dart';

/// The app's id on both phones, which Microsoft's phone redirects name.
const String phoneAppId = 'com.kapybara.kapynotes';

/// The channel the phones sign in through: iOS's sign-in sheet
/// (ios/Runner/CalendarSignIn.swift), and Android's signing certificate
/// (CalendarSignIn.kt).
const MethodChannel calendarSignInChannel = MethodChannel(
  'kapynotes/calendar_sign_in',
);

/// Microsoft's redirect for Kapy Notes on an iPhone.
const String outlookIPhoneRedirect = 'msauth.$phoneAppId://auth';

/// The scheme a Google iPhone client answers to: its id turned around,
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

/// What Microsoft names an Android app's signing key by: the base64 of its
/// certificate's SHA-1.
String androidSignatureHash(List<int> certificate) =>
    base64.encode(sha1.convert(certificate).bytes);

/// Microsoft's redirect for Kapy Notes on Android, signed with the key
/// [hash] names.
String outlookAndroidRedirect(String hash) =>
    'msauth://$phoneAppId/${Uri.encodeComponent(hash)}';

/// How a phone's sign-in comes back: through iOS's sign-in sheet on an
/// iPhone, and through the app's own link on Android.
SignInRedirects phoneRedirects({
  MethodChannel channel = calendarSignInChannel,
  BrowserLauncher browser = openInBrowserTab,
  CalendarRedirects? redirects,
}) => AppPlatform.isIOS
    ? WebAuthRedirect.opener(channel)
    : AppLinkRedirect.opener(
        channel: channel,
        browser: browser,
        redirects: redirects ?? CalendarRedirects.instance,
      );

/// Opens [uri] in a browser tab over the app: a Custom Tab where the phone
/// has one, else its browser.
Future<bool> openInBrowserTab(Uri uri) =>
    launchUrl(uri, mode: LaunchMode.inAppBrowserView);

/// An iPhone's redirect: iOS's own sign-in sheet
/// (ASWebAuthenticationSession), which shows the provider's page and hands
/// back the address it was sent to. It shares Safari's sign-ins, and it
/// catches its scheme itself, so no other app can take the answer.
class WebAuthRedirect implements SignInRedirect {
  WebAuthRedirect(this.redirectUri, this._scheme, this._state, this._channel);

  static SignInRedirects opener(MethodChannel channel) =>
      (provider, state, timeout) async => provider.kind == CalendarKind.google
      ? WebAuthRedirect(
          googleIPhoneRedirect(provider.clientId),
          googleIPhoneScheme(provider.clientId),
          state,
          channel,
        )
      : WebAuthRedirect(
          outlookIPhoneRedirect,
          'msauth.$phoneAppId',
          state,
          channel,
        );

  @override
  final String redirectUri;
  final String _scheme;
  final String _state;
  final MethodChannel _channel;
  bool _showing = false;

  @override
  Future<RedirectAnswer> answer(Uri authorize) async {
    _showing = true;
    final String? back;
    try {
      back = await _channel.invokeMethod<String>('start', {
        'url': authorize.toString(),
        'scheme': _scheme,
      });
    } on PlatformException catch (error) {
      if (error.code == 'cancelled') return const RedirectClosed();
      debugPrint('KapyNotes: the sign-in sheet failed: ${error.code}');
      throw const CalendarAuthException(CalendarAuthProblem.failed);
    } on MissingPluginException {
      throw const CalendarAuthException(CalendarAuthProblem.failed);
    } finally {
      _showing = false;
    }
    final uri = back == null ? null : Uri.tryParse(back);
    if (uri == null || uri.scheme != _scheme.toLowerCase()) {
      return const RedirectClosed();
    }
    return redirectAnswer(uri.queryParameters, _state) ??
        const RedirectClosed();
  }

  @override
  Future<void> close() async {
    if (!_showing) return;
    try {
      await _channel.invokeMethod<void>('cancel');
    } on PlatformException {
      // Already gone.
    } on MissingPluginException {
      // As above.
    }
  }
}

/// Android's redirect: Microsoft's page in a browser tab, whose answer comes
/// back as `msauth://com.kapybara.kapynotes/<hash>`. Android hands that link
/// to the app like any other (CalendarRedirectActivity, then app_links), and
/// [DeepLinks] passes it to [CalendarRedirects], which gives it to the
/// sign-in waiting with the same state.
class AppLinkRedirect implements SignInRedirect {
  AppLinkRedirect(
    this.redirectUri,
    this._state,
    this._timeout,
    this._browser,
    this._redirects,
  );

  static SignInRedirects opener({
    required MethodChannel channel,
    required BrowserLauncher browser,
    required CalendarRedirects redirects,
  }) => (provider, state, timeout) async {
    final List<int>? certificate;
    try {
      certificate = await channel.invokeMethod<Uint8List>('signingCertificate');
    } on PlatformException catch (error) {
      debugPrint('KapyNotes: no signing certificate: ${error.code}');
      throw const CalendarAuthException(CalendarAuthProblem.failed);
    } on MissingPluginException {
      throw const CalendarAuthException(CalendarAuthProblem.failed);
    }
    if (certificate == null || certificate.isEmpty) {
      throw const CalendarAuthException(CalendarAuthProblem.failed);
    }
    return AppLinkRedirect(
      outlookAndroidRedirect(androidSignatureHash(certificate)),
      state,
      timeout,
      browser,
      redirects,
    );
  };

  @override
  final String redirectUri;
  final String _state;
  final Duration _timeout;
  final BrowserLauncher _browser;
  final CalendarRedirects _redirects;
  AppLifecycleListener? _lifecycle;

  @override
  Future<RedirectAnswer> answer(Uri authorize) async {
    final answer = _redirects.wait(redirectUri, _state, _timeout);
    if (!await _browser(authorize)) {
      _redirects.stop(_state);
      throw const CalendarAuthException(CalendarAuthProblem.failed);
    }
    _lifecycle = AppLifecycleListener(onResume: _redirects.resumed);
    return answer;
  }

  @override
  Future<void> close() async {
    _lifecycle?.dispose();
    _lifecycle = null;
    _redirects.stop(_state);
  }
}

/// The one Android sign-in waiting for its answer, and the links that may
/// be it.
///
/// A link is an answer only when it's addressed to the app's sign-in
/// (`msauth://com.kapybara.kapynotes/…`), to the redirect being waited on,
/// and carries the waiting sign-in's state. Every such link is kept from
/// the app's other links, and one that isn't the awaited answer is dropped:
/// a stale tab, another state, or nothing waiting at all.
class CalendarRedirects {
  CalendarRedirects({this.settle = const Duration(seconds: 2)});

  static final CalendarRedirects instance = CalendarRedirects();

  /// How long after the person comes back to the app an answer may still
  /// arrive. Past it, they closed the page without signing in.
  final Duration settle;

  _Waiting? _waiting;

  bool get waiting => _waiting != null;

  static bool isSignInLink(Uri uri) =>
      uri.scheme == 'msauth' && uri.host == phoneAppId;

  /// Waits for the answer to the sign-in with [state], sent to
  /// [redirectUri], until [timeout]. A wait already here is let go.
  Future<RedirectAnswer> wait(
    String redirectUri,
    String state,
    Duration timeout,
  ) {
    _end(const RedirectClosed());
    final waiting = _Waiting(Uri.parse(redirectUri), state);
    waiting.timeout = Timer(
      timeout,
      () => _end(const RedirectClosed(), waiting),
    );
    _waiting = waiting;
    return waiting.answer.future;
  }

  /// Takes [uri] when it's a sign-in answer, answering whether it was one,
  /// so nothing else acts on it.
  bool offer(Uri uri) {
    if (!isSignInLink(uri)) return false;
    final waiting = _waiting;
    if (waiting == null) {
      debugPrint('KapyNotes: a sign-in answer came with no sign-in waiting');
      return true;
    }
    if (Uri.decodeComponent(uri.path) !=
        Uri.decodeComponent(waiting.redirect.path)) {
      debugPrint('KapyNotes: a sign-in answer came to another address');
      return true;
    }
    final answer = redirectAnswer(uri.queryParameters, waiting.state);
    if (answer == null) {
      debugPrint('KapyNotes: a sign-in answer came for another sign-in');
      return true;
    }
    _end(answer, waiting);
    return true;
  }

  /// The app is in front again: an answer still to come arrives within
  /// [settle], or the person closed the page.
  void resumed() {
    final waiting = _waiting;
    if (waiting == null) return;
    waiting.settle?.cancel();
    waiting.settle = Timer(settle, () => _end(const RedirectClosed(), waiting));
  }

  /// Lets go of the wait for [state], if it's still here.
  void stop(String state) {
    final waiting = _waiting;
    if (waiting != null && waiting.state == state) {
      _end(const RedirectClosed(), waiting);
    }
  }

  void _end(RedirectAnswer answer, [_Waiting? only]) {
    final waiting = _waiting;
    if (waiting == null || (only != null && !identical(waiting, only))) return;
    _waiting = null;
    waiting.timeout?.cancel();
    waiting.settle?.cancel();
    if (!waiting.answer.isCompleted) waiting.answer.complete(answer);
  }
}

class _Waiting {
  _Waiting(this.redirect, this.state);

  final Uri redirect;
  final String state;
  final Completer<RedirectAnswer> answer = Completer();
  Timer? timeout;
  Timer? settle;
}
