import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

/// Who is signed in. Only what the UI needs to show.
class AccountUser {
  final String id;
  final String email;
  final bool emailVerified;
  final String name;
  final String? image;

  const AccountUser({
    required this.id,
    required this.email,
    required this.emailVerified,
    this.name = '',
    this.image,
  });

  static AccountUser? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    final email = raw['email'];
    if (id is! String || email is! String) return null;
    return AccountUser(
      id: id,
      email: email,
      emailVerified: raw['emailVerified'] == true,
      name: raw['name'] is String ? (raw['name'] as String).trim() : '',
      image: raw['image'] is String && (raw['image'] as String).isNotEmpty
          ? raw['image'] as String
          : null,
    );
  }

  String get displayName {
    final clean = name.trim();
    if (clean.isNotEmpty && clean.toLowerCase() != email.toLowerCase()) {
      return clean;
    }
    final local = email.split('@').first.trim();
    return local.isEmpty ? email : local;
  }

  bool get needsName =>
      name.trim().isEmpty || name.trim().toLowerCase() == email.toLowerCase();
}

/// A provider a person can sign in with instead of an emailed code. Its
/// [label] is the only name for it a person ever sees.
enum SignInProvider {
  google('Google'),
  apple('Apple');

  const SignInProvider(this.label);
  final String label;

  static SignInProvider? named(Object? name) => switch (name) {
    'google' => google,
    'apple' => apple,
    _ => null,
  };
}

/// Which providers the server takes right now (`GET /sign-in/providers`).
/// A server from before them takes neither.
class SignInProviders {
  const SignInProviders({
    this.google = false,
    this.apple = false,
    bool? appleInBrowser,
  }) : appleInBrowser = appleInBrowser ?? apple;

  static const none = SignInProviders();

  final bool google;
  final bool apple;

  /// Whether the server can also run Apple's browser flow, which Apple
  /// takes everywhere but the iPhone and iPad.
  final bool appleInBrowser;

  bool has(SignInProvider provider, {required bool onIPhone}) =>
      switch (provider) {
        SignInProvider.google => google,
        SignInProvider.apple => apple && (onIPhone || appleInBrowser),
      };
}

/// One proof from a provider, as the contract's `ProviderCredential`:
/// its token straight from its own sign-in, or the handoff the server made
/// when the provider's answer came back to it in a browser. [nonce] is the
/// raw one the provider saw only the hash of.
class ProviderCredential {
  const ProviderCredential({
    required this.provider,
    required this.nonce,
    this.idToken,
    this.handoff,
    this.authorizationCode,
    this.name,
  }) : assert((idToken == null) != (handoff == null));

  final SignInProvider provider;
  final String nonce;
  final String? idToken;
  final String? handoff;

  /// Apple's code from the iPhone's own sign-in, which the server swaps for
  /// what it needs to let go of the link later.
  final String? authorizationCode;

  /// The name Apple's own sign-in gave, which it gives only the first time.
  final String? name;

  Map<String, Object?> toJson() => {
    'provider': provider.name,
    'nonce': nonce,
    'idToken': ?idToken,
    'handoff': ?handoff,
    'authorizationCode': ?authorizationCode,
    if (name case final name? when name.trim().isNotEmpty) 'name': name.trim(),
  };

  @override
  String toString() => 'ProviderCredential(${provider.name})';
}

/// What each way into an account is.
enum SignInMethodKind { code, password, google, apple }

/// One way into the account, as `GET /account/sign-in-methods` lists them.
class SignInMethod {
  const SignInMethod({
    required this.kind,
    this.email,
    this.reachable = true,
    this.privateEmail = false,
    this.removable = false,
  });

  final SignInMethodKind kind;

  /// The account's address for the emailed code; the address Google or
  /// Apple gave for theirs, which may differ from the account's.
  final String? email;

  /// False only for an Apple hidden address whose forwarding is off.
  final bool reachable;

  /// Apple's hide-my-email address.
  final bool privateEmail;

  /// Whether removing it now is allowed: false when it's the last way in
  /// that works.
  final bool removable;

  SignInProvider? get provider => switch (kind) {
    SignInMethodKind.google => SignInProvider.google,
    SignInMethodKind.apple => SignInProvider.apple,
    _ => null,
  };

  static SignInMethod? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final email = raw['email'] is String ? raw['email'] as String : null;
    return switch (raw['kind']) {
      'code' => SignInMethod(
        kind: SignInMethodKind.code,
        email: email,
        reachable: raw['reachable'] != false,
      ),
      'password' => const SignInMethod(kind: SignInMethodKind.password),
      'google' || 'apple' => SignInMethod(
        kind: raw['kind'] == 'google'
            ? SignInMethodKind.google
            : SignInMethodKind.apple,
        email: email,
        privateEmail: raw['privateEmail'] == true,
        removable: raw['removable'] == true,
      ),
      _ => null,
    };
  }
}

/// The refusals the sign-in routes answer with (the contract's
/// `SIGN_IN_ERRORS`).
const Set<String> signInErrorCodes = {
  'provider-off',
  'invalid-token',
  'email-unverified',
  'linked-elsewhere',
  'already-linked',
  'ticket-invalid',
  'last-way-in',
};

/// A refusal's code: Better Auth's routes give it in `code`, the account
/// routes in `error`. Only [signInErrorCodes] are read from `error`, which
/// otherwise holds words.
String? refusalCode(Map<Object?, Object?> body) {
  final code = body['code'];
  if (code is String && code.isNotEmpty) return code;
  final error = body['error'];
  return error is String && signInErrorCodes.contains(error) ? error : null;
}

/// How adding or removing a way in went.
sealed class MethodChange {
  const MethodChange();
}

class MethodChanged extends MethodChange {
  const MethodChanged();
}

/// The server said no; [code] is one of [signInErrorCodes] when it said why.
class MethodRefused extends MethodChange {
  const MethodRefused({this.code, this.status});
  final String? code;
  final int? status;
}

class MethodUnreachable extends MethodChange {
  const MethodUnreachable();
}

/// The outcome of trying to sign in or sign up.
///
/// Modelled as separate cases rather than an exception because three of them
/// are ordinary things a person does — mistyping a password, not having
/// confirmed their address yet, being on a train — and each needs its own
/// sentence rather than a stack trace.
sealed class AuthResult {
  const AuthResult();
}

class AuthSignedIn extends AuthResult {
  const AuthSignedIn(this.token, this.user);
  final String token;
  final AccountUser user;
}

/// The account exists but the address has not been confirmed. Better Auth
/// sends a fresh confirmation email on each attempt, so the screen can simply
/// say to go and look.
class AuthNeedsVerification extends AuthResult {
  const AuthNeedsVerification(this.email);
  final String email;
}

/// A code is on its way. Nothing more happens until it is typed back.
class AuthCodeSent extends AuthResult {
  const AuthCodeSent(this.email);
  final String email;
}

/// Google or Apple vouched for an address that already has an account, and
/// isn't that address's own provider, so the emailed code comes first: it is
/// already on its way to [email]. Signing in with it, then linking with
/// [ticket], adds the provider to the account.
class AuthConfirmEmail extends AuthResult {
  const AuthConfirmEmail(this.email, this.ticket);
  final String email;
  final String ticket;

  @override
  String toString() => 'AuthConfirmEmail(…)';
}

/// The password was changed. There is no session yet: signing in with the new
/// one is the next step, and doing it explicitly means a reset never silently
/// signs somebody in on a device they only borrowed to type a code.
class AuthPasswordChanged extends AuthResult {
  const AuthPasswordChanged();
}

class AuthProfileUpdated extends AuthResult {
  const AuthProfileUpdated(this.user);
  final AccountUser user;
}

/// The server said no, and the reason is worth showing.
class AuthRejected extends AuthResult {
  const AuthRejected(this.message, {this.status, this.code});
  final String message;

  /// The HTTP status and Better Auth's error code, for a caller that answers
  /// some refusals in its own words.
  final int? status;
  final String? code;
}

/// Nothing was reached. Distinct from rejection because the answer is "try
/// again", not "check what you typed".
class AuthUnreachable extends AuthResult {
  const AuthUnreachable(this.message);
  final String message;
}

/// The Better Auth endpoints, kept apart from [SyncApi] because signing in and
/// syncing are genuinely different concerns: one proves who you are, the other
/// moves sealed bytes. Collapsing them would invite the server to be trusted
/// with both.
/// What asking about a stored session found.
///
/// Three answers rather than two, because the difference between them is the
/// difference between a sign-out and a bad moment. "The server says no" means
/// the session is gone and the device should forget it. "I could not ask"
/// means nothing at all about the session — and reading it as a no is how a
/// launch with no network, or one made a second after an installer finished,
/// used to throw the key away.
sealed class SessionCheck {
  const SessionCheck();
}

class SessionActive extends SessionCheck {
  const SessionActive(this.user);
  final AccountUser user;
}

/// The server was asked and answered no: expired, revoked, signed out
/// elsewhere.
class SessionRejected extends SessionCheck {
  const SessionRejected();
}

/// Offline, timed out, or the server is having trouble. Says nothing about
/// whether the session is still good.
class SessionUnreachable extends SessionCheck {
  const SessionUnreachable();
}

/// How asking to end another device's session, or every other one, went.
enum SignOutElsewhere { done, sessionEnded, failed }

/// What the server said about a session it ended: whether the device that
/// held it was also asked, from another device, to remove the notes it keeps.
enum SignedOutAnswer {
  /// Remove what this device keeps for the account.
  removeNotes,

  /// Only signed out, or a server that has never heard of removing notes.
  signedOut,

  /// No answer: ask again later.
  unreachable,
}

/// A 401 in the server's own words: Better Auth's `{"code":"UNAUTHORIZED"}`
/// or the sync API's `{"error":"unauthorized"}`. A 401 from a proxy or a
/// captive portal says nothing about the session, and ending one over it
/// would wipe the key for a bad Wi-Fi network.
bool _serverSaysUnauthorized(http.Response response) {
  if (response.statusCode != 401) return false;
  try {
    final body = jsonDecode(response.body);
    return body is Map &&
        (body['code'] == 'UNAUTHORIZED' || body['error'] == 'unauthorized');
  } on FormatException {
    return false;
  }
}

abstract class AuthApi {
  Future<AuthResult> signIn({required String email, required String password});

  /// Asks for a six-digit code. Works for an address that has never signed
  /// up: the code is what creates the account.
  Future<AuthResult> sendCode(String email);

  /// Sends a code for setting a new password. Same shape as signing in,
  /// deliberately: there is nothing about forgetting a password that should
  /// need a browser.
  Future<AuthResult> requestPasswordReset(String email);

  /// Sets a new password with a code from [requestPasswordReset]. Without
  /// [token] the server ends every session of the account, which is how a
  /// lost device gets signed out. With the session of a device signed in to
  /// the same account it keeps that one and ends the rest: that is a
  /// password made in Settings.
  Future<AuthResult> resetPassword({
    required String email,
    required String code,
    required String password,
    String? token,
  });

  /// Whether the account has a password. Accounts are made by emailed code
  /// without one, and a reset is what adds it, as Better Auth's `credential`
  /// account. Null when the server could not say.
  Future<bool?> hasPassword(String token);

  /// Exchanges a code for a session. The code proves control of the address,
  /// so this both creates the account and marks the email confirmed.
  Future<AuthResult> signInWithCode({
    required String email,
    required String code,
  });

  Future<AuthResult> updateProfile({
    required String token,
    required String name,
    String? image,
    bool replaceImage = false,
  });

  /// Best-effort: a token the server has already forgotten is still a token
  /// this device should drop.
  Future<void> signOut(String token);

  /// Whether a stored token is still a session, and whose.
  Future<SessionCheck> checkSession(String token);

  /// Ends every session of this account except the one holding [token].
  Future<SignOutElsewhere> revokeOtherSessions(String token);

  /// Asked with a session the server has ended: whether this device should
  /// also remove its notes. The server answers yes each time until this
  /// device acknowledges it ([acknowledgeRemoval]).
  Future<SignedOutAnswer> signedOut(String token);

  /// Tells the server, with the ended session, that this device has recorded
  /// the removal and will finish it on its own. False when it should be
  /// tried again later.
  Future<bool> acknowledgeRemoval(String token);

  /// Which providers the server takes. Null when it couldn't be asked.
  Future<SignInProviders?> providers();

  /// Signs in with a provider's proof: a session, as an emailed code gives
  /// one, or [AuthConfirmEmail] when the code has to come first.
  Future<AuthResult> signInWithProvider(ProviderCredential credential);

  /// The ways into the signed-in account. Null when it couldn't be asked.
  Future<List<SignInMethod>?> signInMethods(String token);

  /// Adds Google or Apple to the signed-in account, with its proof or with
  /// the ticket a confirmed sign-in left. Exactly one of the two.
  Future<MethodChange> linkProvider(
    String token, {
    ProviderCredential? credential,
    String? ticket,
  });

  /// Takes Google or Apple off the signed-in account.
  Future<MethodChange> unlinkProvider(String token, SignInProvider provider);
}

class HttpAuthApi implements AuthApi {
  HttpAuthApi({
    required Uri baseUrl,
    http.Client? client,
    this.timeout = const Duration(seconds: 30),
  }) : _baseUrl = baseUrl,
       _client = client ?? http.Client();

  final Uri _baseUrl;
  final http.Client _client;
  final Duration timeout;

  @override
  Future<AuthResult> signIn({
    required String email,
    required String password,
  }) async {
    final result = await _authenticate('api/auth/sign-in/email', {
      'email': email,
      'password': password,
    }, email);
    // Whether the address has an account stays unsaid; a new address, or
    // one that never had a password, gets in by the emailed code.
    if (result is AuthRejected && result.code == 'INVALID_EMAIL_OR_PASSWORD') {
      return AuthRejected(
        wrongPasswordText,
        status: result.status,
        code: result.code,
      );
    }
    return result;
  }

  /// A password that didn't sign in, said without telling whether the
  /// address has an account, and pointing to the emailed code.
  static const wrongPasswordText =
      'That email and password don’t match. New here, or never set a '
      'password? Use a one-time code instead.';

  @override
  Future<AuthResult> sendCode(String email) async {
    final response = await _post('api/auth/email-otp/send-verification-otp', {
      'email': email,
      'type': 'sign-in',
    });
    if (response is _Failure) return response.result;
    return AuthCodeSent(email);
  }

  @override
  Future<AuthResult> requestPasswordReset(String email) async {
    final response = await _post('api/auth/email-otp/request-password-reset', {
      'email': email,
    });
    return response is _Failure ? response.result : AuthCodeSent(email);
  }

  @override
  Future<AuthResult> resetPassword({
    required String email,
    required String code,
    required String password,
    String? token,
  }) async {
    final response = await _post('api/auth/email-otp/reset-password', {
      'email': email,
      'otp': code,
      'password': password,
    }, token: token);
    return response is _Failure ? response.result : const AuthPasswordChanged();
  }

  @override
  Future<bool?> hasPassword(String token) async {
    try {
      final response = await _client
          .get(
            _baseUrl.resolve('api/auth/list-accounts'),
            headers: {
              'authorization': 'Bearer $token',
              'accept': 'application/json',
            },
          )
          .timeout(timeout);
      if (response.statusCode != 200) return null;
      final accounts = jsonDecode(response.body);
      if (accounts is! List) return null;
      return accounts.any(
        (account) => account is Map && account['providerId'] == 'credential',
      );
    } catch (_) {
      return null;
    }
  }

  @override
  Future<AuthResult> signInWithCode({
    required String email,
    required String code,
  }) => _authenticate('api/auth/sign-in/email-otp', {
    'email': email,
    'otp': code,
  }, email);

  @override
  Future<AuthResult> updateProfile({
    required String token,
    required String name,
    String? image,
    bool replaceImage = false,
  }) async {
    final payload = <String, Object?>{'name': name};
    if (replaceImage) payload['image'] = image;

    final http.Response response;
    try {
      response = await _client
          .patch(
            _baseUrl.resolve('account'),
            headers: {
              'authorization': 'Bearer $token',
              'content-type': 'application/json',
              'accept': 'application/json',
            },
            body: jsonEncode(payload),
          )
          .timeout(timeout);
    } on TimeoutException {
      return const AuthUnreachable('That took too long.');
    } catch (_) {
      return const AuthUnreachable(
        'Could not reach KapyNotes. Check your connection.',
      );
    }

    Map<String, Object?> body = const {};
    if (response.body.isNotEmpty) {
      try {
        final decoded = jsonDecode(response.body);
        if (decoded is Map<String, Object?>) body = decoded;
      } on FormatException {
        // Read from the status below.
      }
    }
    if (response.statusCode >= 500) {
      return const AuthUnreachable(
        'KapyNotes is having a problem. Try again shortly.',
      );
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      return _rejection(response.statusCode, body);
    }
    final user = AccountUser.fromJson(body['user']);
    return user == null
        ? const AuthRejected('The server sent no account.')
        : AuthProfileUpdated(user);
  }

  @override
  Future<void> signOut(String token) async {
    try {
      await _client
          .post(
            _baseUrl.resolve('api/auth/sign-out'),
            headers: {'authorization': 'Bearer $token'},
          )
          .timeout(timeout);
    } catch (_) {
      // The local key and token are cleared either way. A sign-out that could
      // not reach the server must not leave the app looking signed in.
    }
  }

  @override
  Future<SessionCheck> checkSession(String token) async {
    final http.Response response;
    try {
      response = await _client
          .get(
            _baseUrl.resolve('api/auth/get-session'),
            headers: {'authorization': 'Bearer $token'},
          )
          .timeout(timeout);
    } catch (_) {
      // No answer at all. The session is whatever it was.
      return const SessionUnreachable();
    }
    // Only the server saying so revokes anything. A 500 or a 502 is the
    // server having a bad minute — which a release, of all times, is when it
    // is most likely to be having one — and a 403 or a page that is not JSON
    // is a proxy or a captive portal speaking, not the server.
    if (_serverSaysUnauthorized(response)) return const SessionRejected();
    if (response.statusCode != 200) return const SessionUnreachable();
    final Object? body;
    try {
      body = jsonDecode(response.body);
    } on FormatException {
      return const SessionUnreachable();
    }
    // Better Auth's answer for a session that has expired or was revoked: 200
    // and `null`, never a 401.
    if (body == null) return const SessionRejected();
    if (body is! Map) return const SessionUnreachable();
    final user = AccountUser.fromJson(body['user']);
    return user == null ? const SessionUnreachable() : SessionActive(user);
  }

  @override
  Future<SignOutElsewhere> revokeOtherSessions(String token) async {
    try {
      final response = await _client
          .post(
            _baseUrl.resolve('api/auth/revoke-other-sessions'),
            headers: {
              'authorization': 'Bearer $token',
              'content-type': 'application/json',
            },
            body: '{}',
          )
          .timeout(timeout);
      if (response.statusCode == 200) return SignOutElsewhere.done;
      return _serverSaysUnauthorized(response)
          ? SignOutElsewhere.sessionEnded
          : SignOutElsewhere.failed;
    } catch (_) {
      return SignOutElsewhere.failed;
    }
  }

  @override
  Future<bool> acknowledgeRemoval(String token) async {
    final http.Response response;
    try {
      response = await _client
          .post(
            _baseUrl.resolve('signed-out/removed'),
            headers: {'authorization': 'Bearer $token'},
          )
          .timeout(timeout);
    } catch (_) {
      return false;
    }
    final status = response.statusCode;
    // Busy or not reached: again later. Any other answer has nothing left to
    // acknowledge, which is all a retry could learn.
    return status != 429 && status < 500;
  }

  @override
  Future<SignedOutAnswer> signedOut(String token) async {
    final http.Response response;
    try {
      response = await _client
          .post(
            _baseUrl.resolve('signed-out'),
            headers: {'authorization': 'Bearer $token'},
          )
          .timeout(timeout);
    } catch (_) {
      return SignedOutAnswer.unreachable;
    }
    final status = response.statusCode;
    // Busy, or not the server at all (a captive portal's page): ask again.
    if (status == 429 || status >= 500) return SignedOutAnswer.unreachable;
    // A server from before removing notes has no such route, so its 404
    // means only signed out, as does any other refusal.
    if (status != 200) return SignedOutAnswer.signedOut;
    try {
      final body = jsonDecode(response.body);
      if (body is! Map || body['removeNotes'] is! bool) {
        return SignedOutAnswer.unreachable;
      }
      return body['removeNotes'] == true
          ? SignedOutAnswer.removeNotes
          : SignedOutAnswer.signedOut;
    } on FormatException {
      return SignedOutAnswer.unreachable;
    }
  }

  @override
  Future<SignInProviders?> providers() async {
    final http.Response response;
    try {
      response = await _client
          .get(
            _baseUrl.resolve('sign-in/providers'),
            headers: const {'accept': 'application/json'},
          )
          .timeout(timeout);
    } catch (_) {
      return null;
    }
    // A server from before Google and Apple has no such route.
    if (response.statusCode == 404) return SignInProviders.none;
    if (response.statusCode != 200) return null;
    try {
      final body = jsonDecode(response.body);
      if (body is! Map) return null;
      final web = body['web'];
      return SignInProviders(
        google: body['google'] == true,
        apple: body['apple'] == true,
        appleInBrowser: web is Map && web['apple'] == true,
      );
    } on FormatException {
      return null;
    }
  }

  @override
  Future<AuthResult> signInWithProvider(ProviderCredential credential) async {
    final response = await _post(
      'api/auth/sign-in/provider',
      credential.toJson(),
    );
    if (response is _Failure) return response.result;
    final body = (response as _Success).body;
    if (body['confirm'] case {
      'email': final String email,
      'ticket': final String ticket,
    }) {
      return AuthConfirmEmail(email, ticket);
    }
    final user = AccountUser.fromJson(body['user']);
    final token = body['token'];
    if (user == null || token is! String || token.isEmpty) {
      return const AuthRejected('The server sent no account.');
    }
    return AuthSignedIn(token, user);
  }

  @override
  Future<List<SignInMethod>?> signInMethods(String token) async {
    try {
      final response = await _client
          .get(
            _baseUrl.resolve('account/sign-in-methods'),
            headers: {
              'authorization': 'Bearer $token',
              'accept': 'application/json',
            },
          )
          .timeout(timeout);
      if (response.statusCode != 200) return null;
      final body = jsonDecode(response.body);
      if (body is! Map || body['methods'] is! List) return null;
      return [
        for (final raw in body['methods'] as List) ?SignInMethod.fromJson(raw),
      ];
    } catch (_) {
      return null;
    }
  }

  @override
  Future<MethodChange> linkProvider(
    String token, {
    ProviderCredential? credential,
    String? ticket,
  }) {
    assert((credential == null) != (ticket == null));
    return _changeMethod(
      'POST',
      'account/sign-in-methods',
      token,
      credential?.toJson() ?? {'ticket': ticket},
    );
  }

  @override
  Future<MethodChange> unlinkProvider(String token, SignInProvider provider) =>
      _changeMethod(
        'DELETE',
        'account/sign-in-methods/${provider.name}',
        token,
        null,
      );

  Future<MethodChange> _changeMethod(
    String method,
    String path,
    String token,
    Map<String, Object?>? payload,
  ) async {
    final http.Response response;
    try {
      final request = http.Request(method, _baseUrl.resolve(path))
        ..headers.addAll({
          'authorization': 'Bearer $token',
          'accept': 'application/json',
          if (payload != null) 'content-type': 'application/json',
        });
      if (payload != null) request.body = jsonEncode(payload);
      response = await http.Response.fromStream(
        await _client.send(request).timeout(timeout),
      ).timeout(timeout);
    } catch (_) {
      return const MethodUnreachable();
    }
    final status = response.statusCode;
    if (status >= 200 && status < 300) return const MethodChanged();
    if (status == 429 || status >= 500) return const MethodUnreachable();
    Map<Object?, Object?> body = const {};
    try {
      final decoded = jsonDecode(response.body);
      if (decoded is Map) body = decoded;
    } on FormatException {
      // A page that isn't the server's: no reason to read.
    }
    return MethodRefused(code: refusalCode(body), status: status);
  }

  /// Sign-in and sign-up differ only in the path: both answer with a session
  /// or with a reason there is not one.
  Future<AuthResult> _authenticate(
    String path,
    Map<String, Object?> payload,
    String email,
  ) async {
    final response = await _post(path, payload);
    if (response is _Failure) return response.result;

    final body = (response as _Success).body;
    final user = AccountUser.fromJson(body['user']);
    final token = body['token'];
    if (user == null) return const AuthRejected('The server sent no account.');

    // Sign-up with verification required answers 200 and no token: the
    // account exists, but nothing is signed in until the email is confirmed.
    if (token is! String || token.isEmpty) return AuthNeedsVerification(email);
    return AuthSignedIn(token, user);
  }

  Future<_Response> _post(
    String path,
    Map<String, Object?> payload, {
    String? token,
  }) async {
    final http.Response response;
    try {
      response = await _client
          .post(
            _baseUrl.resolve(path),
            headers: {
              'content-type': 'application/json',
              'accept': 'application/json',
              if (token != null) 'authorization': 'Bearer $token',
            },
            body: jsonEncode(payload),
          )
          .timeout(timeout);
    } on TimeoutException {
      return const _Failure(AuthUnreachable('That took too long.'));
    } catch (_) {
      return const _Failure(
        AuthUnreachable('Could not reach KapyNotes. Check your connection.'),
      );
    }

    Map<String, Object?> body = const {};
    if (response.body.isNotEmpty) {
      try {
        final decoded = jsonDecode(response.body);
        if (decoded is Map<String, Object?>) body = decoded;
      } on FormatException {
        // Falls through to the status-based reading below.
      }
    }

    if (response.statusCode >= 200 && response.statusCode < 300) {
      return _Success(body);
    }
    if (response.statusCode >= 500) {
      return const _Failure(
        AuthUnreachable('KapyNotes is having a problem. Try again shortly.'),
      );
    }
    return _Failure(_rejection(response.statusCode, body));
  }

  /// Better Auth answers 403 for an unconfirmed address and 4xx with a
  /// message otherwise. The message is shown as-is when there is one: it is
  /// written for a person, and second-guessing it tends to lose the detail
  /// that would have helped.
  AuthResult _rejection(int status, Map<String, Object?> body) {
    final code = refusalCode(body);
    final message = body['message'];
    if (code != null && signInErrorCodes.contains(code)) {
      // Google's or Apple's answer, which the caller words itself.
      return AuthRejected('That did not work.', status: status, code: code);
    }
    if (status == 403 || (code != null && code.contains('VERIFIED'))) {
      return AuthRejected(
        'Confirm your email address first. Check your inbox.',
        status: status,
        code: code,
      );
    }
    if (message is String && message.isNotEmpty) {
      return AuthRejected(message, status: status, code: code);
    }
    return AuthRejected(
      'That did not work. Check your details.',
      status: status,
      code: code,
    );
  }

  void close() => _client.close();
}

sealed class _Response {
  const _Response();
}

class _Success extends _Response {
  const _Success(this.body);
  final Map<String, Object?> body;
}

class _Failure extends _Response {
  const _Failure(this.result);
  final AuthResult result;
}
