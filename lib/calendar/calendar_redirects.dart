import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener;

import '../core/oauth/app_link_returns.dart';
import '../core/oauth/browser.dart';
import '../core/oauth/google_iphone.dart';
import '../core/oauth/web_auth_session.dart';
import '../core/platform.dart';
import 'calendar_model.dart';
import 'calendar_oauth.dart';

/// The app's id on both phones, which Microsoft's phone redirects name.
const String phoneAppId = 'com.kapybara.kapynotes';

/// The channel that reads Android's signing certificate
/// (CalendarSignIn.kt), which Microsoft's Android redirect is named by.
const MethodChannel calendarSignInChannel = MethodChannel(
  'kapynotes/calendar_sign_in',
);

/// Microsoft's redirect for Kapy Notes on an iPhone.
const String outlookIPhoneRedirect = 'msauth.$phoneAppId://auth';

/// What Microsoft names an Android app's signing key by: the base64 of its
/// certificate's SHA-1.
String androidSignatureHash(List<int> certificate) =>
    base64.encode(sha1.convert(certificate).bytes);

/// Microsoft's redirect for Kapy Notes on Android, signed with the key
/// [hash] names.
String outlookAndroidRedirect(String hash) =>
    'msauth://$phoneAppId/${Uri.encodeComponent(hash)}';

/// Where an Android calendar sign-in's answer comes back:
/// `msauth://com.kapybara.kapynotes/<hash>?code=…&state=…`, handed over by
/// CalendarRedirectActivity and app_links, then by [DeepLinks].
final AppLinkReturns calendarReturns = AppLinkReturns(
  scheme: 'msauth',
  host: phoneAppId,
);

/// How a phone's sign-in comes back: through iOS's sign-in sheet on an
/// iPhone, and through the app's own link on Android.
SignInRedirects phoneRedirects({
  WebAuthSession sheet = const WebAuthSession(),
  MethodChannel channel = calendarSignInChannel,
  BrowserLauncher browser = openInBrowserTab,
  AppLinkReturns? returns,
}) => AppPlatform.isIOS
    ? WebAuthRedirect.opener(sheet)
    : AppLinkRedirect.opener(
        channel: channel,
        browser: browser,
        returns: returns ?? calendarReturns,
      );

/// An iPhone's redirect: iOS's own sign-in sheet ([WebAuthSession]), on
/// the provider's iPhone address.
class WebAuthRedirect implements SignInRedirect {
  WebAuthRedirect(this.redirectUri, this._scheme, this._state, this._sheet);

  static SignInRedirects opener(WebAuthSession sheet) =>
      (provider, state, timeout) async => provider.kind == CalendarKind.google
      ? WebAuthRedirect(
          googleIPhoneRedirect(provider.clientId),
          googleIPhoneScheme(provider.clientId),
          state,
          sheet,
        )
      : WebAuthRedirect(
          outlookIPhoneRedirect,
          'msauth.$phoneAppId',
          state,
          sheet,
        );

  @override
  final String redirectUri;
  final String _scheme;
  final String _state;
  final WebAuthSession _sheet;
  bool _showing = false;

  @override
  Future<RedirectAnswer> answer(Uri authorize) async {
    _showing = true;
    final Uri? back;
    try {
      back = await _sheet.start(authorize, _scheme);
    } on WebAuthSessionFailed {
      debugPrint('KapyNotes: the sign-in sheet failed');
      throw const CalendarAuthException(CalendarAuthProblem.failed);
    } finally {
      _showing = false;
    }
    if (back == null) return const RedirectClosed();
    return redirectAnswer(back.queryParameters, _state) ??
        const RedirectClosed();
  }

  @override
  Future<void> close() async {
    if (_showing) await _sheet.cancel();
  }
}

/// Android's redirect: Microsoft's page in a browser tab, whose answer comes
/// back as `msauth://com.kapybara.kapynotes/<hash>` to [calendarReturns],
/// which gives it to the sign-in waiting with the same state.
class AppLinkRedirect implements SignInRedirect {
  AppLinkRedirect(
    this.redirectUri,
    this._state,
    this._timeout,
    this._browser,
    this._returns,
  );

  static SignInRedirects opener({
    required MethodChannel channel,
    required BrowserLauncher browser,
    required AppLinkReturns returns,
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
      returns,
    );
  };

  @override
  final String redirectUri;
  final String _state;
  final Duration _timeout;
  final BrowserLauncher _browser;
  final AppLinkReturns _returns;
  AppLifecycleListener? _lifecycle;

  @override
  Future<RedirectAnswer> answer(Uri authorize) async {
    final answer = _returns.wait(_state, _timeout);
    if (!await _browser(authorize)) {
      _returns.stop(_state);
      throw const CalendarAuthException(CalendarAuthProblem.failed);
    }
    _lifecycle = AppLifecycleListener(onResume: _returns.resumed);
    final query = await answer;
    if (query == null) return const RedirectClosed();
    return redirectAnswer(query, _state) ?? const RedirectClosed();
  }

  @override
  Future<void> close() async {
    _lifecycle?.dispose();
    _lifecycle = null;
    _returns.stop(_state);
  }
}
