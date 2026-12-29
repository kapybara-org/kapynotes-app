import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/pages/page_box.dart';
import 'package:kapy_notes/pages/page_document.dart';
import 'package:kapy_notes/sync/sealed_box.dart';

/// The shared vectors of a page (KAP-1080): the same K, nonces, document and
/// picture as kapynotes' server/src/page-box.test.ts, which the site's reader
/// opens too. Dart makes the very same bytes and opens them.
void main() {
  final k = PageKey(Uint8List.fromList(List.generate(32, (i) => i + 1)));
  const link = 'AQIDBAUGBwgJCgsMDQ4PEBESExQVFhcYGRobHB0eHyA';
  final docNonce = List.generate(24, (i) => 0x40 + i);
  final pictureNonce = List.generate(24, (i) => 0x60 + i);
  final picturePlain = Uint8List.fromList(List.generate(64, (i) => i));
  const id = 'AAECAwQFBgcICQoLDA0ODw';
  const pictureHash = 'Su_uUHRjqjXdAXyjNCCu2SLqC2BQH7A3m5bLyKRp3qQ';
  const doc =
      '{"v":1,"id":"AAECAwQFBgcICQoLDA0ODw","update":0,"kind":"note","title":"Lisbon trip ☀","sender":"Priya",'
      '"updatedAt":"2026-12-29T10:00:00.000Z","meeting":null,"blocks":[{"t":"paragraph","runs":[{"text":"Pack light."}]},'
      '{"t":"picture","n":0}],"pictures":[{"sha256":"Su_uUHRjqjXdAXyjNCCu2SLqC2BQH7A3m5bLyKRp3qQ","width":8,"height":8}]}';
  const sealedCt =
      'dC9C0e3HrC7rF+e7i/AHcRp9Sphro1tHFe2S7RJ1Xj+O0tXB5XD5hQveE7ZGOaHBEiZ/MeMZ/NLjTNkKPWEfqKgMup683MZpwnTM2NXwTMbWbtx7kV7zwD2XUyZas2VF'
      'OE9YPeG4DNhmqyJu4tGFGRodi8pb6b0sQHBiO06aky5ORJVgmp8ikLIID0jVMeI7HFqGKrJi+95vnv33311pMc5RzCgwJyFtL13CK/RbMryTHWkyF2o7eWHsnBIp6+fi'
      'nLOI+vutr+wUPD90Z5a2ZOnyvrXbGHJ+8TH+wWsgiT/qWTlLn4AakYw/kQmVeaVCK73MBo7tacy3sP2Ds/UpWKzPAFRTSLveZr4dITT3ErcCuxMbAWznxKciZHNbCqnh'
      'djmUjD9FxWA4Sc2UUdnpzyLKxErr6wL3cT/jv4zMBLvfgwUvZM+1cAZ6qJ9OMh7g3ET724O7AmwKpcd0nw==';
  const sealedNonce = 'QEFCQ0RFRkdISUpLTE1OT1BRUlNUVVZX';
  const sealedPicture =
      'YGFiY2RlZmdoaWprbG1ub3BxcnN0dXZ3j5lGf6c80gL9gwxiFsSVHDA5mHRn2OtCY7MBoxSVN16VuXReoEgxCkOZXv4tT0k0KgCXzKod0ajRwWwrREqP30x5iCkwuyDG9/kCFZM2+jA=';

  final document = PageDocument(
    id: id,
    update: 0,
    kind: PageKind.note,
    title: 'Lisbon trip ☀',
    sender: 'Priya',
    updatedAt: DateTime.utc(2026, 12, 29, 10),
    meeting: null,
    blocks: const [
      PageParagraph([PageRun('Pack light.')]),
      PagePictureBlock(0),
    ],
    pictures: const [PagePicture(sha256: pictureHash, width: 8, height: 8)],
  );

  SealedBox vectorBox({String ct = sealedCt, int version = 1}) => SealedBox(
    cipherText: base64.decode(ct),
    nonce: base64.decode(sealedNonce),
    version: version,
  );

  test('the link carries K as 43 base64url characters', () {
    expect(k.linkText, link);
    expect(PageKey.fromLink(link)!.bytes, k.bytes);
    expect(pageLink(id, k).toString(), 'https://kapynotes.com/n/$id#$link');
  });

  test('a key that is not 43 base64url characters is no key', () {
    expect(PageKey.fromLink(''), isNull);
    expect(PageKey.fromLink('${link}A'), isNull);
    expect(PageKey.fromLink(link.substring(1)), isNull);
    expect(PageKey.fromLink(link.replaceFirst('A', '+')), isNull);
  });

  test('the document is written byte for byte as the contract writes it', () {
    expect(document.encode(), doc);
  });

  test('the document seals to the fixed vector', () async {
    final box = await sealPageDocument(document, k, nonce: docNonce);
    expect(base64.encode(box.cipherText), sealedCt);
    expect(base64.encode(box.nonce), sealedNonce);
    expect(box.version, 1);
  });

  test('the vector opens to the same page', () async {
    final opened = await openPageDocument(vectorBox(), k, id: id);
    expect(opened, isNotNull);
    expect(opened!.encode(), doc);
    expect(opened.title, 'Lisbon trip ☀');
  });

  test(
    'a picture is its nonce then its ciphertext, raw, under its hash',
    () async {
      final sealed = await sealPagePicture(
        picturePlain,
        k,
        nonce: pictureNonce,
      );
      expect(base64.encode(sealed), sealedPicture);
      expect(pagePictureHash(sealed), pictureHash);
      expect(
        await openPagePicture(sealed, k, sha256: pictureHash),
        picturePlain,
      );
    },
  );

  test('a fresh seal opens, and never repeats its nonce', () async {
    final one = await sealPageDocument(document, k);
    final two = await sealPageDocument(document, k);
    expect(one.nonce, isNot(two.nonce));
    expect((await openPageDocument(one, k, id: id))!.encode(), doc);
  });

  group('nothing opens', () {
    test('under another key', () async {
      final other = PageKey(
        Uint8List.fromList(List.generate(32, (i) => 200 - i)),
      );
      expect(await openPageDocument(vectorBox(), other, id: id), isNull);
    });

    test('with one bit flipped in the tag or the text', () async {
      final bytes = base64.decode(sealedCt);
      for (final at in [0, bytes.length - 1]) {
        final flipped = Uint8List.fromList(bytes)..[at] ^= 1;
        expect(
          await openPageDocument(
            vectorBox(ct: base64.encode(flipped)),
            k,
            id: id,
          ),
          isNull,
        );
      }
    });

    test('from a box of another version', () async {
      expect(await openPageDocument(vectorBox(version: 2), k, id: id), isNull);
    });

    test('when the id is not the URL\'s', () async {
      expect(
        await openPageDocument(vectorBox(), k, id: 'BBECAwQFBgcICQoLDA0ODw'),
        isNull,
      );
    });

    test('a picture whose hash is not the document\'s', () async {
      final sealed = base64.decode(sealedPicture);
      expect(await openPagePicture(sealed, k, sha256: 'A' * 43), isNull);
      final changed = Uint8List.fromList(sealed)..[30] ^= 1;
      expect(await openPagePicture(changed, k, sha256: pictureHash), isNull);
    });
  });

  group('a document from the server is checked like the contract does', () {
    Map<String, Object?> json() => jsonDecode(doc) as Map<String, Object?>;

    PageDocument? read(void Function(Map<String, Object?>) change) {
      final raw = json();
      change(raw);
      return PageDocument.fromJson(raw);
    }

    test('the vector reads', () {
      expect(read((_) {}), isNotNull);
    });

    test('a link that is not http, https or mailto is refused', () {
      for (final href in [
        'javascript:alert(1)',
        'data:text/html,hi',
        'file:///etc/passwd',
      ]) {
        expect(
          read(
            (raw) => raw['blocks'] = [
              {
                't': 'paragraph',
                'runs': [
                  {'text': 'x', 'href': href},
                ],
              },
            ],
          ),
          isNull,
          reason: href,
        );
      }
      expect(
        read(
          (raw) => raw['blocks'] = [
            {
              't': 'paragraph',
              'runs': [
                {'text': 'x', 'href': 'https://example.com'},
              ],
            },
          ],
        ),
        isNotNull,
      );
    });

    test('a picture block naming a picture it has not is refused', () {
      expect(read((raw) => raw['pictures'] = []), isNull);
    });

    test('a meeting page must have its meeting, and a note none', () {
      expect(read((raw) => raw['kind'] = 'meeting'), isNull);
    });

    test('another version, a long title or an unknown block is refused', () {
      expect(read((raw) => raw['v'] = 2), isNull);
      expect(read((raw) => raw['title'] = 'x' * 301), isNull);
      expect(
        read(
          (raw) => raw['blocks'] = [
            {'t': 'script', 'src': 'x'},
          ],
        ),
        isNull,
      );
    });
  });
}
