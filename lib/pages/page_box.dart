import 'dart:convert';

import 'package:crypto/crypto.dart' as hashes;
import 'package:cryptography_plus/cryptography_plus.dart';
import 'package:flutter/foundation.dart';

import '../sync/aead.dart';
import '../sync/sealed_box.dart';
import 'page_document.dart';

/// How a page is locked (KAP-1080, plan §1).
///
/// The device makes the page's key K, 32 random bytes, and the link carries
/// it after the `#`, which browsers never send: `https://kapynotes.com/n/<id>#<K>`.
/// The document is sealed with K as a [SealedBox], XChaCha20-Poly1305 with a
/// fresh nonce and no associated data, the cipher sync uses; each picture as
/// raw bytes, its nonce and then its ciphertext with the tag. K is used as it
/// is, for this page alone: switching a page on again makes a new id and a
/// new K, and an Update reuses K with fresh nonces.
///
/// The document carries the page's id, its update counter and each sealed
/// picture's SHA-256, so a reader can check the id against its URL and every
/// picture against the document, and the server can't mix one page's parts
/// with another's.
class PageKey {
  PageKey(this.bytes)
    : assert(bytes.length == keyLength, 'A page key is 32 bytes.');

  /// A new key for a new page.
  factory PageKey.random() => PageKey(randomKey());

  /// The key as the link carries it, or null for anything else.
  static PageKey? fromLink(String text) {
    if (!RegExp(r'^[A-Za-z0-9_-]{43}$').hasMatch(text)) return null;
    final bytes = base64Url.decode('$text=');
    return bytes.length == keyLength ? PageKey(bytes) : null;
  }

  final Uint8List bytes;

  /// 43 base64url characters, without padding.
  String get linkText => base64Url.encode(bytes).replaceAll('=', '');
}

/// Where pages are read: the site's /n/ page.
final Uri pageSite = Uri.parse('https://kapynotes.com/n/');

/// The link a page is shared by. Only the part before `#` ever reaches a
/// server.
Uri pageLink(String id, PageKey key) =>
    pageSite.resolve(id).replace(fragment: key.linkText);

/// The only [SealedBox.version] a page's document is sealed under.
const int pageBoxVersion = 1;

const int _nonceLength = SealedBox.nonceLength;

final Cipher _cipher = Xchacha20.poly1305Aead();

/// Seals [document] under [key]. [nonce] is for the shared vectors alone:
/// everything else gets a fresh one.
Future<SealedBox> sealPageDocument(
  PageDocument document,
  PageKey key, {
  @visibleForTesting List<int>? nonce,
}) async {
  final box = await _cipher.encrypt(
    utf8.encode(document.encode()),
    secretKey: SecretKey(key.bytes),
    nonce: nonce,
  );
  return SealedBox(
    cipherText: concatBytes(box.cipherText, box.mac.bytes),
    nonce: Uint8List.fromList(box.nonce),
    version: pageBoxVersion,
  );
}

/// Opens a page's document, or null: the wrong key, a changed byte, a box of
/// another version, a document that isn't one, or one whose id isn't [id].
Future<PageDocument?> openPageDocument(
  SealedBox box,
  PageKey key, {
  required String id,
}) async {
  if (box.version != pageBoxVersion) return null;
  final clear = await openBytes(box, key.bytes);
  if (clear == null) return null;
  try {
    final document = PageDocument.fromJson(jsonDecode(utf8.decode(clear)));
    return document?.id == id ? document : null;
  } on FormatException {
    return null;
  }
}

/// Seals a picture's bytes under [key]: the nonce, then the ciphertext and
/// its tag, raw. [nonce] is for the shared vectors alone.
Future<Uint8List> sealPagePicture(
  Uint8List picture,
  PageKey key, {
  @visibleForTesting List<int>? nonce,
}) async {
  final box = await _cipher.encrypt(
    picture,
    secretKey: SecretKey(key.bytes),
    nonce: nonce,
  );
  return Uint8List.fromList([
    ...box.nonce,
    ...box.cipherText,
    ...box.mac.bytes,
  ]);
}

/// Opens a sealed picture, or null unless it is whole and its SHA-256 is
/// [sha256], the one the document names.
Future<Uint8List?> openPagePicture(
  Uint8List sealed,
  PageKey key, {
  required String sha256,
}) async {
  if (sealed.length < _nonceLength + SealedBox.macLength) return null;
  if (pagePictureHash(sealed) != sha256) return null;
  return openBytes(
    SealedBox(
      cipherText: Uint8List.sublistView(sealed, _nonceLength),
      nonce: Uint8List.sublistView(sealed, 0, _nonceLength),
      version: pageBoxVersion,
    ),
    key.bytes,
  );
}

/// What the document names a sealed picture by: the SHA-256 of its sealed
/// bytes, base64url without padding.
String pagePictureHash(Uint8List sealed) =>
    base64Url.encode(hashes.sha256.convert(sealed).bytes).replaceAll('=', '');
