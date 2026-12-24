import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

/// [bytes] random bytes as unpadded base64url: 43 characters for 32.
String randomUrlSafe({int bytes = 32, Random? random}) {
  final source = random ?? Random.secure();
  return _unpadded(List<int>.generate(bytes, (_) => source.nextInt(256)));
}

/// SHA-256 of [text] as unpadded base64url: what a provider is handed in
/// place of a nonce, and what PKCE's S256 challenge is.
String sha256UrlSafe(String text) =>
    _unpadded(sha256.convert(utf8.encode(text)).bytes);

String _unpadded(List<int> bytes) =>
    base64Url.encode(bytes).replaceAll('=', '');

/// The random text one sign-in is tied to (OpenID Connect's nonce).
///
/// The provider is given only [hash] and puts it in the token it signs; the
/// server is given [raw] and checks the token's hash against it. A token or
/// a handoff picked up on its way back is useless without [raw], which never
/// leaves this app. Each sign-in makes a new one.
class SignInNonce {
  SignInNonce._(this.raw);

  factory SignInNonce.generate([Random? random]) =>
      SignInNonce._(randomUrlSafe(random: random));

  @visibleForTesting
  factory SignInNonce.fixed(String raw) => SignInNonce._(raw);

  final String raw;

  String get hash => sha256UrlSafe(raw);

  @override
  String toString() => 'SignInNonce(…)';
}

/// A PKCE verifier and its S256 challenge (RFC 7636): the code a browser
/// hands back can only be swapped by whoever holds [verifier].
class Pkce {
  Pkce._(this.verifier);

  factory Pkce.generate([Random? random]) =>
      Pkce._(randomUrlSafe(bytes: 48, random: random));

  @visibleForTesting
  factory Pkce.fixed(String verifier) => Pkce._(verifier);

  /// 64 characters, all of them RFC 7636's unreserved ones.
  final String verifier;

  String get challenge => sha256UrlSafe(verifier);

  @override
  String toString() => 'Pkce(…)';
}
