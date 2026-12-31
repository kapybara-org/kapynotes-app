import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

/// The elements of the disk image's icon, by their four-letter kind.
Map<String, Uint8List> _elements() {
  final bytes = File('packaging/dmg/VolumeIcon.icns').readAsBytesSync();
  final data = ByteData.sublistView(bytes);
  final elements = <String, Uint8List>{};
  for (var at = 8; at < bytes.length; at += data.getUint32(at + 4)) {
    elements[String.fromCharCodes(bytes, at, at + 4)] = Uint8List.sublistView(
      bytes,
      at + 8,
      at + data.getUint32(at + 4),
    );
  }
  return elements;
}

/// How many bytes ICNS run-length packed data unpacks to.
int _unpackedLength(Uint8List packed) {
  var length = 0;
  var at = 0;
  while (at < packed.length) {
    final head = packed[at];
    length += head < 128 ? head + 1 : head - 125;
    at += head < 128 ? head + 2 : 2;
  }
  expect(at, packed.length, reason: 'the last run is cut short');
  return length;
}

void main() {
  // A PNG at these sizes shows as static in the installer window's title bar.
  test('the disk image icon holds 16 and 32 px as ARGB, not PNG', () {
    final elements = _elements();
    expect(elements.keys, isNot(contains('icp4')));
    expect(elements.keys, isNot(contains('icp5')));
    for (final (kind, side) in [('ic04', 16), ('ic05', 32)]) {
      final element = elements[kind]!;
      expect(String.fromCharCodes(element, 0, 4), 'ARGB', reason: kind);
      expect(
        _unpackedLength(Uint8List.sublistView(element, 4)),
        side * side * 4,
        reason: kind,
      );
    }
  });
}
