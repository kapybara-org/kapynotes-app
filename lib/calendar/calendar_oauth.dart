import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

import '../core/platform.dart';
import 'calendar_model.dart';
import 'calendar_redirects.dart';

/// How a Google or Microsoft sign-in is set up for this build.
///
/// The client ids come in at build time (`--dart-define`) and are never in
/// the repository. A provider whose id is empty is not offered.
class CalendarProvider {
  const CalendarProvider({
    required this.kind,
    required this.clientId,
    required this.authorizeUrl,
    required this.tokenUrl,
    required this.scopes,
    required this.loopbackHost,
    required this.wantedScopes,
    this.clientSecret = '',
    this.revokeUrl,
    this.extraParameters = const {},
  });

  final CalendarKind kind;
  final String clientId;

  /// Google's desktop clients need their secret at the token endpoint, even
  /// though an app can't keep one; Microsoft's public clients have none.
  final String clientSecret;
  final Uri authorizeUrl;
  final Uri tokenUrl;
  final Uri? revokeUrl;
  final List<String> scopes;

  /// The scopes reading needs. Google lets a person untick a scope on its
  /// consent page, so the grant is checked for these.
  final List<String> wantedScopes;

  /// What the redirect names this computer as. The listener is always on
  /// 127.0.0.1; only the name in the redirect differs, to match what each
  /// provider has registered.
  final String loopbackHost;
  final Map<String, String> extraParameters;

  bool get configured => clientId.isNotEmpty;

  static const String _googleClientId = String.fromEnvironment(
    'KAPYNOTES_GOOGLE_CLIENT_ID',
  );

  /// The iPhone's own Google client, which has no secret and answers to its
  /// id turned around as a scheme.
  static const String _googleIPhoneClientId = String.fromEnvironment(
    'KAPYNOTES_GOOGLE_IOS_CLIENT_ID',
  );
  static const String _googleClientSecret = String.fromEnvironment(
    'KAPYNOTES_GOOGLE_CLIENT_SECRET',
  );
  static const String _microsoftClientId = String.fromEnvironment(
    'KAPYNOTES_MICROSOFT_CLIENT_ID',
  );

  static const String _calendarList =
      'https://www.googleapis.com/auth/calendar.calendarlist.readonly';
  static const String _calendarEvents =
      'https://www.googleapis.com/auth/calendar.events.readonly';
  static const String _graphCalendars =
      'https://graph.microsoft.com/Calendars.Read';

  /// Google's desktop clients accept http://127.0.0.1 on any port.
  static const String googleLoopbackHost = '127.0.0.1';

  /// The app registration lists `http://localhost` for certain (and
  /// 127.0.0.1 only if Entra accepted it), and Entra ignores the port for
  /// either, so the redirect says localhost. The listener still binds to
  /// 127.0.0.1 alone, which the browser reaches for localhost.
  static const String microsoftLoopbackHost = 'localhost';

  static final CalendarProvider google = CalendarProvider(
    kind: CalendarKind.google,
    clientId: _googleClientId,
    clientSecret: _googleClientSecret,
    authorizeUrl: Uri.parse('https://accounts.google.com/o/oauth2/v2/auth'),
    tokenUrl: Uri.parse('https://oauth2.googleapis.com/token'),
    revokeUrl: Uri.parse('https://oauth2.googleapis.com/revoke'),
    scopes: const ['openid', 'email', _calendarList, _calendarEvents],
    wantedScopes: const [_calendarList, _calendarEvents],
    loopbackHost: googleLoopbackHost,
    extraParameters: const {'access_type': 'offline', 'prompt': 'consent'},
  );

  /// Google on an iPhone, signing in through iOS's own sign-in sheet.
  static final CalendarProvider googleIPhone = CalendarProvider(
    kind: CalendarKind.google,
    clientId: _googleIPhoneClientId,
    authorizeUrl: google.authorizeUrl,
    tokenUrl: google.tokenUrl,
    revokeUrl: google.revokeUrl,
    scopes: google.scopes,
    wantedScopes: google.wantedScopes,
    loopbackHost: googleLoopbackHost,
    extraParameters: google.extraParameters,
  );

  static final CalendarProvider microsoft = CalendarProvider(
    kind: CalendarKind.outlook,
    clientId: _microsoftClientId,
    authorizeUrl: Uri.parse(
      'https://login.microsoftonline.com/common/oauth2/v2.0/authorize',
    ),
    tokenUrl: Uri.parse(
      'https://login.microsoftonline.com/common/oauth2/v2.0/token',
    ),
    scopes: const ['openid', 'email', 'offline_access', _graphCalendars],
    wantedScopes: const [],
    loopbackHost: microsoftLoopbackHost,
    extraParameters: const {'prompt': 'select_account'},
  );

  /// This device's provider for [kind]: an iPhone has a Google client of
  /// its own.
  static CalendarProvider forKind(CalendarKind kind) =>
      kind == CalendarKind.google
      ? (AppPlatform.isIOS ? googleIPhone : google)
      : microsoft;

  /// The providers this platform offers, with or without a client id. An
  /// Android phone's own calendars already hold its Google accounts, so it
  /// offers Outlook alone.
  static List<CalendarProvider> get onThisPlatform => AppPlatform.isAndroid
      ? [microsoft]
      : [forKind(CalendarKind.google), microsoft];

  /// The providers this build can connect here, saying once in a debug build
  /// which ones it left out and why.
  static List<CalendarProvider> get available {
    final providers = onThisPlatform;
    if (kDebugMode && !_saidMissing) {
      _saidMissing = true;
      for (final provider in providers) {
        if (!provider.configured) {
          debugPrint(
            'KapyNotes: ${provider.kind.label} is not offered: this build '
            'has no client id for it',
          );
        }
      }
    }
    return [
      for (final provider in providers)
        if (provider.configured) provider,
    ];
  }

  static bool _saidMissing = false;
}

/// A verifier and its S256 challenge, plus the state that ties a browser's
/// answer to the request this app made (RFC 7636, RFC 6749 §10.12).
class Pkce {
  Pkce._(this.verifier, this.state);

  factory Pkce.generate([Random? random]) {
    final source = random ?? Random.secure();
    return Pkce._(_randomText(source, 64), _randomText(source, 32));
  }

  @visibleForTesting
  factory Pkce.fixed(String verifier, String state) => Pkce._(verifier, state);

  final String verifier;
  final String state;

  String get challenge => challengeFor(verifier);

  static String challengeFor(String verifier) => base64Url
      .encode(sha256.convert(ascii.encode(verifier)).bytes)
      .replaceAll('=', '');

  static const String _unreserved =
      'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~';

  static String _randomText(Random random, int length) => String.fromCharCodes(
    List.generate(
      length,
      (_) => _unreserved.codeUnitAt(random.nextInt(_unreserved.length)),
    ),
  );
}

/// What came back to the redirect: the loopback address on a computer, or
/// the app's own address on a phone.
sealed class RedirectAnswer {
  const RedirectAnswer();
}

class RedirectCode extends RedirectAnswer {
  const RedirectCode(this.code);
  final String code;
}

/// The provider said no: the person cancelled, or an admin hasn't allowed
/// the app. [error] is the provider's code, [description] its words.
class RedirectRefused extends RedirectAnswer {
  const RedirectRefused(this.error, this.description);
  final String error;
  final String? description;
}

/// Nobody came back before the wait ran out, or the wait was cancelled.
class RedirectClosed extends RedirectAnswer {
  const RedirectClosed();
}

/// What a redirect's query says, when its state is the one [state] names:
/// the code, or the provider's refusal. Null for any other state, which is
/// not this sign-in's answer.
RedirectAnswer? redirectAnswer(Map<String, String> query, String state) {
  if (query['state'] != state) return null;
  final code = query['code'];
  if (code != null && code.isNotEmpty) return RedirectCode(code);
  return RedirectRefused(
    query['error'] ?? 'no_code',
    query['error_description'],
  );
}

/// Where one sign-in's answer comes back, opened for it alone.
abstract class SignInRedirect {
  /// The redirect the provider is handed, and the token endpoint again.
  String get redirectUri;

  /// Shows the provider's page at [authorize] and waits for its answer.
  Future<RedirectAnswer> answer(Uri authorize);

  /// Stops waiting. The answer, if not given yet, is [RedirectClosed].
  Future<void> close();
}

/// Opens a [SignInRedirect] for [provider], whose answer carries [state].
typedef SignInRedirects =
    Future<SignInRedirect> Function(
      CalendarProvider provider,
      String state,
      Duration timeout,
    );

/// A computer's redirect: the system browser, answering to a [LoopbackReceiver].
class LoopbackRedirect implements SignInRedirect {
  LoopbackRedirect._(this._receiver, this._browser);

  static SignInRedirects opener(BrowserLauncher browser) =>
      (provider, state, timeout) async => LoopbackRedirect._(
        await LoopbackReceiver.start(
          host: provider.loopbackHost,
          state: state,
          timeout: timeout,
        ),
        browser,
      );

  final LoopbackReceiver _receiver;
  final BrowserLauncher _browser;

  @override
  String get redirectUri => _receiver.redirectUri;

  @override
  Future<RedirectAnswer> answer(Uri authorize) async {
    if (!await _browser(authorize)) {
      throw const CalendarAuthException(CalendarAuthProblem.failed);
    }
    return _receiver.answer;
  }

  @override
  Future<void> close() => _receiver.close();
}

/// A one-shot listener on 127.0.0.1 for the browser's redirect.
///
/// Bound to the IPv4 loopback address alone, on a port the system picks.
/// Only a GET to `/` from a loopback address, naming this computer and
/// carrying the expected state, is taken as the answer; anything else is
/// turned away and the wait goes on. It closes after the answer, the
/// timeout, or [close].
class LoopbackReceiver {
  LoopbackReceiver._(this._server, this.host, this._state, Duration timeout)
    : port = _server.port {
    _timer = Timer(timeout, close);
    _server.listen(_handle, onError: (_) {}, cancelOnError: false);
  }

  static Future<LoopbackReceiver> start({
    required String host,
    required String state,
    Duration timeout = const Duration(minutes: 5),
  }) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.autoCompress = false;
    server.serverHeader = null;
    return LoopbackReceiver._(server, host, state, timeout);
  }

  final HttpServer _server;
  final String host;
  final String _state;
  late final Timer _timer;
  final Completer<RedirectAnswer> _answer = Completer();

  final int port;

  /// The redirect to hand the provider: no path, as both have it registered.
  String get redirectUri => 'http://$host:$port';

  Future<RedirectAnswer> get answer => _answer.future;

  static const String _closePage =
      '<!doctype html><html><head><meta charset="utf-8">'
      '<title>Kapy Notes</title></head>'
      '<body style="font-family:system-ui,sans-serif;margin:48px">'
      '<p>You can close this tab and go back to Kapy Notes.</p>'
      '</body></html>';

  Future<void> _handle(HttpRequest request) async {
    final response = request.response;
    response.headers
      ..set(HttpHeaders.cacheControlHeader, 'no-store')
      ..set('Referrer-Policy', 'no-referrer')
      ..set(HttpHeaders.connectionHeader, 'close');
    final hostHeader = request.headers.host;
    final fromHere = request.connectionInfo?.remoteAddress.isLoopback ?? false;
    final namedHere =
        hostHeader == host ||
        hostHeader == InternetAddress.loopbackIPv4.address ||
        hostHeader == 'localhost';
    final query = request.uri.queryParameters;
    final answers =
        request.method == 'GET' &&
        request.uri.path == '/' &&
        fromHere &&
        namedHere &&
        !_answer.isCompleted &&
        query['state'] == _state;
    if (!answers) {
      response.statusCode = request.uri.path == '/'
          ? HttpStatus.badRequest
          : HttpStatus.notFound;
      await _finish(response);
      return;
    }
    _answer.complete(redirectAnswer(query, _state)!);
    response
      ..statusCode = HttpStatus.ok
      ..headers.contentType = ContentType.html
      ..write(_closePage);
    await _finish(response);
    await close();
  }

  Future<void> _finish(HttpResponse response) async {
    try {
      await response.close();
    } catch (_) {}
  }

  Future<void> close() async {
    _timer.cancel();
    if (!_answer.isCompleted) _answer.complete(const RedirectClosed());
    await _server.close(force: true);
  }
}

/// What a token endpoint gave back.
class CalendarTokens {
  const CalendarTokens({
    required this.accessToken,
    required this.expiresAt,
    this.refreshToken,
    this.idToken,
    this.scope,
  });

  final String accessToken;
  final DateTime expiresAt;
  final String? refreshToken;
  final String? idToken;
  final String? scope;
}

/// Why connecting or reading an account stopped.
enum CalendarAuthProblem {
  /// The browser was closed, or nobody came back in time.
  cancelled,

  /// The person said no on the provider's page.
  refused,

  /// A work account whose admin hasn't allowed Kapy Notes.
  needsAdmin,

  /// Google's page let the person untick calendar access.
  missingAccess,

  /// The saved sign-in no longer works.
  needsReconnecting,

  /// No connection to the provider.
  offline,

  /// Anything else the provider said.
  failed,
}

class CalendarAuthException implements Exception {
  const CalendarAuthException(this.problem);
  final CalendarAuthProblem problem;

  @override
  String toString() => 'CalendarAuthException(${problem.name})';
}

/// Who signed in, read from the ID token that came over TLS from the token
/// endpoint. Its signature isn't checked: it names the account for display
/// and filing, and grants nothing.
({String id, String label})? identityIn(String? idToken) {
  if (idToken == null) return null;
  final parts = idToken.split('.');
  if (parts.length < 2) return null;
  try {
    final claims = jsonDecode(
      utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))),
    );
    if (claims is! Map) return null;
    final id = claims['sub'];
    final label = claims['email'] ?? claims['preferred_username'];
    if (id is! String || id.isEmpty) return null;
    return (id: id, label: label is String ? label : '');
  } on FormatException {
    return null;
  }
}

/// Opens [uri] in the system browser, answering whether it opened.
typedef BrowserLauncher = Future<bool> Function(Uri uri);

Future<bool> _openInBrowser(Uri uri) =>
    launchUrl(uri, mode: LaunchMode.externalApplication);

/// Signs in to Google or Microsoft in the browser, and keeps the sign-in
/// working: authorization code with PKCE, refreshes, and Google's revoke.
/// The answer comes back to a loopback address on a computer, to iOS's own
/// sign-in sheet on an iPhone, and to the app's own link on Android (see
/// [phoneRedirects]). Nothing here keeps tokens; [CalendarTokenStore] does.
class CalendarSignIn {
  CalendarSignIn({
    http.Client? client,
    this.browser = _openInBrowser,
    SignInRedirects? redirects,
    this.timeout = const Duration(minutes: 5),
    DateTime Function()? now,
  }) : _client = client ?? http.Client(),
       _redirects =
           redirects ??
           (AppPlatform.isMobile
               ? phoneRedirects()
               : LoopbackRedirect.opener(browser)),
       _now = now ?? DateTime.now;

  final http.Client _client;
  final BrowserLauncher browser;
  final SignInRedirects _redirects;
  final Duration timeout;
  final DateTime Function() _now;

  SignInRedirect? _waiting;

  /// Stops a sign-in waiting on the browser.
  Future<void> cancel() async => _waiting?.close();

  /// Runs the whole sign-in for [provider], answering the account it
  /// connected and its tokens.
  Future<({CalendarAccount account, CalendarTokens tokens})> signIn(
    CalendarProvider provider, {
    Pkce? pkce,
  }) async {
    final keys = pkce ?? Pkce.generate();
    final redirect = await _redirects(provider, keys.state, timeout);
    _waiting = redirect;
    try {
      final uri = authorizeUri(provider, keys, redirect.redirectUri);
      final answer = await redirect.answer(uri);
      final code = switch (answer) {
        RedirectCode(:final code) => code,
        RedirectRefused(:final error, :final description) =>
          throw CalendarAuthException(_refusal(error, description)),
        RedirectClosed() => throw const CalendarAuthException(
          CalendarAuthProblem.cancelled,
        ),
      };
      final tokens = await _token(provider, {
        'grant_type': 'authorization_code',
        'code': code,
        'redirect_uri': redirect.redirectUri,
        'code_verifier': keys.verifier,
      });
      // Nothing keeps tokens it refuses, so the provider shouldn't either.
      Future<Never> refuse(CalendarAuthProblem problem) async {
        await revoke(provider, tokens.refreshToken ?? tokens.accessToken);
        throw CalendarAuthException(problem);
      }

      if (!_grants(provider, tokens.scope)) {
        await refuse(CalendarAuthProblem.missingAccess);
      }
      final who = identityIn(tokens.idToken);
      if (who == null || tokens.refreshToken == null) {
        await refuse(CalendarAuthProblem.failed);
      }
      return (
        account: CalendarAccount(
          kind: provider.kind,
          id: who.id,
          label: who.label,
        ),
        tokens: tokens,
      );
    } finally {
      if (identical(_waiting, redirect)) _waiting = null;
      await redirect.close();
    }
  }

  /// The page the browser opens.
  static Uri authorizeUri(
    CalendarProvider provider,
    Pkce pkce,
    String redirectUri,
  ) => provider.authorizeUrl.replace(
    queryParameters: {
      'client_id': provider.clientId,
      'response_type': 'code',
      'redirect_uri': redirectUri,
      'scope': provider.scopes.join(' '),
      'state': pkce.state,
      'code_challenge': pkce.challenge,
      'code_challenge_method': 'S256',
      ...provider.extraParameters,
    },
  );

  /// A new access token for [refreshToken]. Microsoft may hand back a new
  /// refresh token too, which replaces the old one.
  Future<CalendarTokens> refresh(
    CalendarProvider provider,
    String refreshToken,
  ) async {
    final tokens = await _token(provider, {
      'grant_type': 'refresh_token',
      'refresh_token': refreshToken,
      if (provider.kind == CalendarKind.outlook)
        'scope': provider.scopes.join(' '),
    });
    return CalendarTokens(
      accessToken: tokens.accessToken,
      expiresAt: tokens.expiresAt,
      refreshToken: tokens.refreshToken ?? refreshToken,
      idToken: tokens.idToken,
      scope: tokens.scope,
    );
  }

  /// Tells Google to forget the sign-in. Microsoft has no way for a public
  /// client to do that, so there the tokens are only deleted. Best effort:
  /// the tokens are deleted here whatever Google answers.
  Future<void> revoke(CalendarProvider provider, String token) async {
    final url = provider.revokeUrl;
    if (url == null) return;
    try {
      await _client
          .post(url, body: {'token': token})
          .timeout(const Duration(seconds: 15));
    } catch (_) {
      debugPrint('KapyNotes: could not reach ${provider.kind.label} to revoke');
    }
  }

  Future<CalendarTokens> _token(
    CalendarProvider provider,
    Map<String, String> fields,
  ) async {
    final http.Response response;
    try {
      response = await _client
          .post(
            provider.tokenUrl,
            headers: const {'Accept': 'application/json'},
            body: {
              'client_id': provider.clientId,
              if (provider.clientSecret.isNotEmpty)
                'client_secret': provider.clientSecret,
              ...fields,
            },
          )
          .timeout(const Duration(seconds: 30));
    } on TimeoutException {
      throw const CalendarAuthException(CalendarAuthProblem.offline);
    } on SocketException {
      throw const CalendarAuthException(CalendarAuthProblem.offline);
    } on http.ClientException {
      throw const CalendarAuthException(CalendarAuthProblem.offline);
    }
    Object? body;
    try {
      body = jsonDecode(response.body);
    } on FormatException {
      body = null;
    }
    final map = body is Map ? body : const {};
    if (response.statusCode != 200) {
      final error = map['error'];
      debugPrint(
        'KapyNotes: ${provider.kind.label} sign-in answered '
        '${response.statusCode} ${error is String ? error : ''}',
      );
      if (error == 'invalid_grant') {
        throw const CalendarAuthException(
          CalendarAuthProblem.needsReconnecting,
        );
      }
      final description = map['error_description'];
      throw CalendarAuthException(
        _refusal(
          error is String ? error : 'failed',
          description is String ? description : null,
        ),
      );
    }
    final access = map['access_token'];
    final expiresIn = map['expires_in'];
    if (access is! String || access.isEmpty) {
      throw const CalendarAuthException(CalendarAuthProblem.failed);
    }
    final seconds = expiresIn is num
        ? expiresIn.toInt()
        : int.tryParse('$expiresIn') ?? 3600;
    final refresh = map['refresh_token'];
    final id = map['id_token'];
    final scope = map['scope'];
    return CalendarTokens(
      accessToken: access,
      expiresAt: _now().toUtc().add(Duration(seconds: seconds)),
      refreshToken: refresh is String && refresh.isNotEmpty ? refresh : null,
      idToken: id is String ? id : null,
      scope: scope is String ? scope : null,
    );
  }

  static bool _grants(CalendarProvider provider, String? scope) {
    if (provider.wantedScopes.isEmpty) return true;
    final granted = (scope ?? '').split(' ').toSet();
    return provider.wantedScopes.every(granted.contains);
  }

  /// What a provider's refusal means for the person. Entra's AADSTS65001
  /// (consent needed) and AADSTS90094 (an admin must approve) both mean
  /// their IT admin has to allow the app first.
  static CalendarAuthProblem _refusal(String error, String? description) {
    final words = description ?? '';
    if (error == 'consent_required' ||
        error == 'admin_consent_required' ||
        RegExp(r'AADSTS(65001|90094)').hasMatch(words)) {
      return CalendarAuthProblem.needsAdmin;
    }
    if (error == 'access_denied') return CalendarAuthProblem.refused;
    if (error == 'invalid_grant') return CalendarAuthProblem.needsReconnecting;
    return CalendarAuthProblem.failed;
  }

  void dispose() => _client.close();
}
