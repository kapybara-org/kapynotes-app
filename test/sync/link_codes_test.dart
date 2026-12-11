import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/sync/link.dart';
import 'package:kapy_notes/sync/link_api.dart';
import 'package:kapy_notes/sync/sealed_box.dart';

void main() {
  group('typed code', () {
    final secret = Uint8List.fromList([0x12, 0x34, 0x56, 0x78, 0x9a]);

    test('formats as LLLL CCCC CCCC and reads back', () {
      final shown = formatTypedLinkCode('K7QM', secret);
      expect(shown, matches(RegExp(r'^K7QM [0-9A-Z]{4} [0-9A-Z]{4}$')));
      final read = parseTypedLinkCode(shown)!;
      expect(read.locator, 'K7QM');
      expect(read.secret, secret);
    });

    test('forgives case, spaces, dashes, I, L and O', () {
      final shown = formatTypedLinkCode('1Q0M', secret);
      final sloppy = shown
          .toLowerCase()
          .replaceFirst('1', 'I')
          .replaceFirst('0', 'o')
          .replaceAll(' ', ' - ');
      final read = parseTypedLinkCode('  $sloppy ')!;
      expect(read.locator, '1Q0M');
      expect(read.secret, secret);
      expect(parseTypedLinkCode(shown.replaceFirst('1', 'l'))!.locator, '1Q0M');
    });

    test('refuses the wrong length and letters outside the alphabet', () {
      expect(parseTypedLinkCode('K7QM 2XD9 T4R'), isNull);
      expect(parseTypedLinkCode('K7QM 2XD9 T4RBB'), isNull);
      expect(parseTypedLinkCode('K7QM 2XD9 T4RU'), isNull);
      expect(parseTypedLinkCode(''), isNull);
    });

    test('every 40-bit secret round-trips', () {
      for (final bytes in [
        Uint8List(5),
        Uint8List(5)..fillRange(0, 5, 0xff),
        Uint8List.fromList([1, 2, 3, 4, 5]),
      ]) {
        expect(
          parseTypedLinkCode(formatTypedLinkCode('0000', bytes))!.secret,
          bytes,
        );
      }
    });
  });

  group('square code', () {
    final linkId = Uint8List.fromList(List.generate(16, (i) => i));
    final secret = Uint8List.fromList(List.generate(32, (i) => 200 - i));

    test('is the site link with version, linkId and S after the #', () {
      final url = linkCodeUrl(linkId, secret);
      expect(url, startsWith('https://kapynotes.com/link#1.'));
      expect(url.split('#').last.split('.'), ['1', b64u(linkId), b64u(secret)]);
      final read = parseLinkCodeUrl(url)!;
      expect(read.linkId, linkId);
      expect(read.secret, secret);
    });

    test('anything else keeps the scanner scanning', () {
      final good = linkCodeUrl(linkId, secret);
      for (final text in [
        'hello',
        'https://kapynotes.com/link',
        'https://kapynotes.com/other#1.${b64u(linkId)}.${b64u(secret)}',
        good.replaceFirst('#1.', '#2.'),
        good.substring(0, good.length - 2),
        'mailto:x@y.z#1.a.b',
      ]) {
        expect(parseLinkCodeUrl(text), isNull, reason: text);
      }
    });
  });

  group('MACs', () {
    LinkHello hello(String name, String version) => LinkHello(
      joinPublic: Uint8List(32),
      name: name,
      platform: 'ios',
      appVersion: version,
    );

    test('inputs are framed, so moved bytes never collide', () {
      final bind = Uint8List(16);
      expect(
        helloMacInput(bind, hello('ab', 'c')),
        isNot(helloMacInput(bind, hello('a', 'bc'))),
      );
      final input = helloMacInput(bind, hello('Sam', '1.0'));
      expect(utf8.decode(input.sublist(4, 4 + 23)), 'kapynotes link v1 hello');
      expect(input.sublist(0, 4), [0, 0, 0, 23]);
    });

    test('match in constant time and fail on any flipped bit', () async {
      final key = Uint8List(32)..[0] = 9;
      final input = Uint8List.fromList(utf8.encode('x'));
      final mac = await linkMac(key, input);
      expect(await linkMacMatches(key, input, mac), isTrue);
      expect(
        await linkMacMatches(key, input, Uint8List.fromList(mac)..[31] ^= 1),
        isFalse,
      );
      expect(await linkMacMatches(key, input, mac.sublist(0, 31)), isFalse);
    });

    test('K_qr and proofQr depend on S and linkId, and differ', () async {
      final s = Uint8List(32)..[0] = 1;
      final a = await qrLinkKeys(s, Uint8List(16));
      final b = await qrLinkKeys(s, Uint8List(16)..[0] = 1);
      final c = await qrLinkKeys(Uint8List(32), Uint8List(16));
      expect(a.key, isNot(b.key));
      expect(a.key, isNot(c.key));
      expect(a.proof, isNot(b.proof));
      expect(a.key, isNot(a.proof));
      expect(a.key, hasLength(32));
      expect(a.proof, hasLength(32));
      expect(await proofHash(a.proof), hasLength(32));
      expect(await proofHash(a.proof), isNot(a.proof));
    });
  });

  group('Argon2id for the typed code', () {
    test('defaults to the vault\'s own cost', () {
      const kdf = LinkKdf();
      expect(kdf.memory, KdfParams.defaultMemory);
      expect(kdf.iterations, KdfParams.defaultIterations);
      expect(kdf.parallelism, KdfParams.defaultParallelism);
    });

    test(
      'stays fast with injected test parameters, salted by the locator',
      () async {
        const cheap = LinkKdf(memory: 8, iterations: 1, parallelism: 1);
        final c = Uint8List.fromList([1, 2, 3, 4, 5]);
        final watch = Stopwatch()..start();
        final a = await typedLinkKeys(c, 'K7QM', kdf: cheap);
        final b = await typedLinkKeys(c, 'K7QN', kdf: cheap);
        final again = await typedLinkKeys(c, 'K7QM', kdf: cheap);
        watch.stop();
        expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
        expect(a.key, again.key);
        expect(a.proof, again.proof);
        expect(a.key, isNot(b.key));
        expect(a.key, isNot(a.proof));
      },
    );

    test('T is the first 16 bytes of SHA-256 over the locator', () async {
      expect(await typedSalt('K7QM'), hasLength(16));
      expect(await typedSalt('K7QM'), isNot(await typedSalt('K7QN')));
    });

    test('a drawn locator is four characters a typed code reads', () {
      for (var i = 0; i < 50; i++) {
        final locator = drawLocator();
        expect(normalizeCrockford(locator), locator);
        expect(locator, hasLength(4));
      }
    });
  });

  group('names', () {
    test('control characters and direction marks are stripped', () {
      expect(
        cleanLinkName('Sam\u202Es\u200F iPhone\u0007\n\u2066'),
        'Sams iPhone',
      );
      expect(cleanLinkName('  Zoë’s Mac  '), 'Zoë’s Mac');
      expect(cleanLinkName('\u061C\u2069'), '');
    });
  });

  group('grant', () {
    LinkGrant grant({Map<String, Object?>? settings}) => LinkGrant(
      masterKey: Uint8List(32)..[0] = 4,
      generation: 3,
      accountEmail: 'sam@example.com',
      fromName: 'Sam’s Mac',
      fromPlatform: 'macos',
      settings: settings,
    );

    test('round-trips', () {
      final back = LinkGrant.decode(
        grant(settings: {'theme.v1': 'dusk'}).encode(),
      )!;
      expect(back.masterKey[0], 4);
      expect(back.generation, 3);
      expect(back.accountEmail, 'sam@example.com');
      expect(back.fromPlatform, 'macos');
      expect(back.settings, {'theme.v1': 'dusk'});
    });

    test('drops carets, then settings, to stay small', () {
      final carets = {
        for (var i = 0; i < 400; i++) 'note-$i-padding-padding': [i, i],
      };
      final trimmed = LinkGrant.decode(
        grant(settings: {'theme.v1': 'dusk', 'caret.v1': carets}).encode(),
      )!;
      expect(trimmed.settings, {'theme.v1': 'dusk'});
      final huge = LinkGrant.decode(
        grant(settings: {'theme.v1': 'x' * 9000}).encode(),
      )!;
      expect(huge.settings, isNull);
      expect(huge.masterKey[0], 4);
    });

    test('refuses junk', () {
      for (final text in [
        'not json',
        '[]',
        '{"v":2}',
        '{"v":1,"masterKey":"AAAA","generation":1,"accountEmail":"a","fromName":"b","fromPlatform":"ios"}',
        jsonEncode({
          'v': 1,
          'masterKey': b64u(Uint8List(32)),
          'generation': 0,
          'accountEmail': 'a',
          'fromName': 'b',
          'fromPlatform': 'ios',
        }),
      ]) {
        expect(LinkGrant.decode(Uint8List.fromList(utf8.encode(text))), isNull);
      }
    });
  });
}
