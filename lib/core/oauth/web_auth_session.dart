import 'package:flutter/services.dart';

/// The channel behind iOS's own sign-in sheet (ios/Runner/WebAuthSession.swift).
const MethodChannel webAuthSessionChannel = MethodChannel(
  'kapynotes/web_auth_session',
);

/// The sheet couldn't be shown, or it failed for a reason other than the
/// person closing it.
class WebAuthSessionFailed implements Exception {
  const WebAuthSessionFailed();
}

/// An iPhone's browser sign-in: iOS's own sheet (ASWebAuthenticationSession),
/// which shows a provider's page and hands back the address it was sent to.
/// It shares Safari's sign-ins, and it catches its scheme itself, so no
/// other app can take the answer.
class WebAuthSession {
  const WebAuthSession([this._channel = webAuthSessionChannel]);

  final MethodChannel _channel;

  /// Shows [url] and answers the address it came back to on [scheme], or
  /// null when the person closed the sheet. Throws [WebAuthSessionFailed].
  Future<Uri?> start(Uri url, String scheme) async {
    final String? back;
    try {
      back = await _channel.invokeMethod<String>('start', {
        'url': url.toString(),
        'scheme': scheme,
      });
    } on PlatformException catch (error) {
      if (error.code == 'cancelled') return null;
      throw const WebAuthSessionFailed();
    } on MissingPluginException {
      throw const WebAuthSessionFailed();
    }
    final uri = back == null ? null : Uri.tryParse(back);
    if (uri == null || uri.scheme != scheme.toLowerCase()) return null;
    return uri;
  }

  /// Closes the sheet if it's showing; its [start] answers null.
  Future<void> cancel() async {
    try {
      await _channel.invokeMethod<void>('cancel');
    } on PlatformException {
      // Already gone.
    } on MissingPluginException {
      // As above.
    }
  }
}
