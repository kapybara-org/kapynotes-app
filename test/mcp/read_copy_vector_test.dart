import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography_plus/cryptography_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/sync/aead.dart';
import 'package:kapy_notes/sync/key_wrap.dart';
import 'package:kapy_notes/sync/sealed_box.dart';

/// The fixed vectors of reading at any time, computed outside Dart with
/// Python's HKDF and X25519 and a hand-written HChaCha20, which the server's
/// server/src/mcp-read.test.ts checks too: a read copy sealed with its copy
/// key, and that key sealed to the public half a token derives.
void main() {
  final copyKey = Uint8List.fromList([for (var i = 0; i < 32; i++) 0x20 + i]);
  const copyText =
      '{"v":1,"built_at":"2026-12-14T00:00:00.000Z","notes":[{"summary":{"id":"n1","title":"Groceries","pinned":false,"day":"2026-12-13","folder_id":"f1","tags":["home"]},"body":"Buy oat milk ☕","results":[],"read_only":null,"attachments":[],"search":["groceries","buy oat milk ☕"],"tasks":[]}],"folders":[{"id":"f1","name":"Home","parent_id":null,"notes":["n1"]}],"tags":[{"name":"home","colour":"green","notes":1}]}';

  test('a copy sealed elsewhere opens here byte for byte', () async {
    final opened = await openBytes(
      SealedBox.fromJson({
        'ct':
            'kwU2BL9At+PIdPxjZv5O7VXWjidZ1+9LURAUyw7BsrcZoU0rEYAKEnaIfUzrlmg9oot6DWeJFtFtNYXICqz5sjHZG+ZoJPg4Qm0pTwo9a5oZFbSV0cotis33LdOiTuUTyP2X0526tr7IGzQ18XY5d8+ge1lISZ9Ta6wFdgizuSuv2FvBXFriQRRv/+E6lKjJEvPHWkQA08yjsj7b7heqDYLSpa+4NmfsZUQVFxbNhy5K2CPKDPrY6RZKRiy3zC8p77NNwYKDIdSSmxKK4OOlcKjqmd6XNBVvgQX/w87ANe4rV2BIJ13ajTZv+ZWNsI7syI0wXV87ieHpUi1WJBcZcq4lXaNzxOsqFwrZgvWZrbzeMO5KHzSkj8G22rNVIt+TWl4kW/e2vhjC4SthsjsZ99QdE6L6X8s/9QP6AxtvckN+3anvtFgLzBHhfuTJV7ZJRdJ7bKGIEQExWt00cPDnEta0NBmbwCO7AkyyYZg1N/1dvZzQeI67Zigd4mBgh57xeiaO0x2pfsZfGqBM/duTW7Y/50PpPw2EJ/WvxdVtoC5NwayKoUBLUVqTJp4XnA==',
        'n': 'YGFiY2RlZmdoaWprbG1ub3BxcnN0dXZ3',
        'v': 1,
      })!,
      copyKey,
    );
    expect(utf8.decode(opened!), copyText);
  });

  test(
    'the copy key sealed to a token\'s key pair opens with that pair',
    () async {
      final seed = Uint8List.fromList(
        List.generate(
          32,
          (i) => int.parse(
            '3ab219f0d4b08e0852d88b9161dbdf56d856ee72e291b968bfbdc1bc658c5043'
                .substring(i * 2, i * 2 + 2),
            radix: 16,
          ),
        ),
      );
      final pair = await X25519().newKeyPairFromSeed(seed);
      final public = Uint8List.fromList((await pair.extractPublicKey()).bytes);
      expect(
        public.map((b) => b.toRadixString(16).padLeft(2, '0')).join(),
        'e9164b29c9ccb80d659f390aa98479c3c04e3cb02d753139b620102a4c65ad14',
      );
      final sealed = SealedToPublicKey.fromJson({
        'wrapped':
            'L2HpSn5a6SCyeMuMUYY3i62Gm3RGZYxFxh7KFFgccXIq3kd2n1iJegbpSJj9q763',
        'ephemeralPublic': 'ST6C/HRGSlkmiBdiPSBTxeuOLMSpiLT+4XnsawENUx0=',
        'n': 'QEFCQ0RFRkdISUpLTE1OT1BRUlNUVVZX',
        'v': 1,
      })!;
      expect(await openSealedToPublicKey(sealed, seed, public), copyKey);
    },
  );
}
