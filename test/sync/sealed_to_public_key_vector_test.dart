import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography_plus/cryptography_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/sync/key_wrap.dart';

/// A change an assistant on the web asks for while no device answers is
/// sealed by the server (server/src/sealed-box.ts) and opened here. This box
/// was made there, from fixed keys, and checked against a separate Python
/// implementation; the app has to open it byte for byte.
void main() {
  final recipientSeed = Uint8List.fromList(List.generate(32, (i) => i + 1));
  const plaintext =
      '{"v":1,"name":"append_to_note","args":{"text":"Buy oat milk ☕"}}';
  final sealed = SealedToPublicKey.fromJson({
    'wrapped':
        'Cy6elUelXJICnJC9T8EzSaIqmi6SvIrZSkBQLBoC0hr2SHSSF0IfpuGY7apRZGrmUT/0'
        'nVU36sTSmwoNcwRtHgkVgEw0uXYwbdcI473+fZ50Xw==',
    'ephemeralPublic': 'ST6C/HRGSlkmiBdiPSBTxeuOLMSpiLT+4XnsawENUx0=',
    'n': 'QEFCQ0RFRkdISUpLTE1OT1BRUlNUVVZX',
    'v': 1,
  })!;

  Future<Uint8List> publicOf(Uint8List seed) async {
    final pair = await X25519().newKeyPairFromSeed(seed);
    return Uint8List.fromList((await pair.extractPublicKey()).bytes);
  }

  test('the recipient public key matches the server\'s', () async {
    final public = await publicOf(recipientSeed);
    expect(
      public.map((b) => b.toRadixString(16).padLeft(2, '0')).join(),
      '07a37cbc142093c8b755dc1b10e86cb426374ad16aa853ed0bdfc0b2b86d1c7c',
    );
  });

  test('a box the server sealed opens to the exact bytes', () async {
    final opened = await openSealedPayload(
      sealed,
      recipientSeed,
      await publicOf(recipientSeed),
    );
    expect(opened, isNotNull);
    expect(utf8.decode(opened!), plaintext);
  });

  test('it does not open for another key', () async {
    final other = Uint8List.fromList(List.generate(32, (i) => 0xa0 + i));
    expect(
      await openSealedPayload(sealed, other, await publicOf(other)),
      isNull,
    );
  });

  test('a changed byte does not open', () async {
    final tampered = SealedToPublicKey.fromJson({
      ...sealed.toJson(),
      'wrapped': base64.encode(Uint8List.fromList(sealed.wrapped)..[0] ^= 1),
    })!;
    expect(
      await openSealedPayload(
        tampered,
        recipientSeed,
        await publicOf(recipientSeed),
      ),
      isNull,
    );
  });

  test('what the app seals for itself opens again', () async {
    final public = await publicOf(recipientSeed);
    final bytes = Uint8List.fromList(utf8.encode(plaintext));
    final box = await sealToPublicKey(bytes, public);
    expect(
      utf8.decode((await openSealedPayload(box, recipientSeed, public))!),
      plaintext,
    );
  });
}
