import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/oauth/oauth_random.dart';

void main() {
  final urlSafe = RegExp(r'^[A-Za-z0-9_-]+$');

  test('a nonce is 32 random bytes as 43 base64url characters', () {
    final nonce = SignInNonce.generate();
    expect(nonce.raw, hasLength(43));
    expect(nonce.raw, matches(urlSafe));
    expect(nonce.hash, hasLength(43));
    expect(nonce.hash, matches(urlSafe));
    expect(nonce.hash, isNot(nonce.raw));
  });

  test('every sign-in gets a fresh nonce and state', () {
    final nonces = {for (var i = 0; i < 50; i++) SignInNonce.generate().raw};
    final states = {for (var i = 0; i < 50; i++) randomUrlSafe()};
    expect(nonces, hasLength(50));
    expect(states, hasLength(50));
  });

  test('the provider gets SHA-256 of the nonce, base64url without padding', () {
    // sha256("abc") = ba7816bf…15ad
    expect(
      SignInNonce.fixed('abc').hash,
      'ungWv48Bz-pBQUDeXa4iI7ADYaOWF3qctBD_YfIAFa0',
    );
    expect(sha256UrlSafe('abc'), isNot(contains('=')));
  });

  test("PKCE's S256 challenge matches RFC 7636's example", () {
    final pkce = Pkce.fixed('dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk');
    expect(pkce.challenge, 'E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM');
  });

  test('a generated verifier is 64 unreserved characters', () {
    final pkce = Pkce.generate(Random(1));
    expect(pkce.verifier, hasLength(64));
    expect(pkce.verifier, matches(urlSafe));
  });

  test('neither says its secret when printed', () {
    final nonce = SignInNonce.generate();
    final pkce = Pkce.generate();
    expect('$nonce', isNot(contains(nonce.raw)));
    expect('$pkce', isNot(contains(pkce.verifier)));
  });
}
