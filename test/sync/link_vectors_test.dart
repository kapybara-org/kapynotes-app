import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/sync/key_wrap.dart';
import 'package:kapy_notes/sync/link.dart';
import 'package:kapy_notes/sync/link_api.dart';

/// Fixed vectors for spec §3 and WIRE.md, computed outside Dart with Python's
/// HKDF, Argon2id, HMAC and SHA-256. Both devices run this same code, so a
/// change on both sides at once passes every round trip; these pin the bytes.
void main() {
  String hex(List<int> bytes) =>
      bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  Uint8List filled(int length, int value) =>
      Uint8List(length)..fillRange(0, length, value);

  final s = Uint8List.fromList(List.generate(32, (i) => i + 1));
  final linkId = Uint8List.fromList(List.generate(16, (i) => 0x40 + i));
  final c = Uint8List.fromList([0x12, 0x34, 0x56, 0x78, 0x9a]);
  const locator = 'K7QM';
  final hello = LinkHello(
    joinPublic: filled(32, 7),
    name: 'Sam’s iPhone',
    platform: 'ios',
    appVersion: '1.36.0',
  );

  test('K_qr, proofQr and the hash create sends', () async {
    final qr = await qrLinkKeys(s, linkId);
    expect(
      hex(qr.key),
      'f79f949ca6a5362f9988a36d2e737edb144e558cf4b187b2b3f136cb4d7609a9',
    );
    expect(
      hex(qr.proof),
      '5287a3b10061a727e6d5a6899eef2816550372f1bdd2842630c42b5daf581041',
    );
    expect(
      hex(await proofHash(qr.proof)),
      'e6ddc571d0e2a27995d74fd304d4b33f7438f480006195bd40a41eabb9038d2f',
    );
  });

  test('T, K_typed, proofTyped and its hash', () async {
    expect(hex(await typedSalt(locator)), 'f8fdca6409bba42df5b6dd0581c1c504');
    final typed = await typedLinkKeys(c, locator);
    expect(
      hex(typed.key),
      '50039f4fb45df9c6ec8404b1376e5687071f5aef58cae8a5b1fd844a2a64bddd',
    );
    expect(
      hex(typed.proof),
      '385f344faf9428ca0b54a0e15f425e6fa898a65b7e85f5989f8dd47a1989f083',
    );
    expect(
      hex(await proofHash(typed.proof)),
      '45054c079092db230330eb3f4b733d4ea81d81f2dd65e8a23d9982907584d1cd',
    );
  });

  test('the hello MAC, bound to linkId and to a locator', () async {
    final qr = await qrLinkKeys(s, linkId);
    expect(
      hex(await linkMac(qr.key, helloMacInput(linkId, hello))),
      'acd0980b2be520a30d7623d97cdbc314d5e42f5cc191e05242931686cd35861a',
    );
    final typed = await typedLinkKeys(c, locator);
    expect(
      hex(await linkMac(typed.key, helloMacInput(locatorBind(locator), hello))),
      '73e0818df894de695b35b8edb4d6db26b3ac7dd23c020f1a017c9fbb93513801',
    );
  });

  test('the grant MAC', () async {
    final qr = await qrLinkKeys(s, linkId);
    final sealed = SealedToPublicKey(
      ephemeralPublic: filled(32, 9),
      nonce: filled(24, 3),
      wrapped: filled(48, 5),
      version: 1,
    );
    expect(
      hex(await linkMac(qr.key, grantMacInput(linkId, sealed))),
      '8eb5b7397abe6c699e75f3b1855cfcf13cdd75c43a43370b08b817c3d6c9befa',
    );
  });
}
