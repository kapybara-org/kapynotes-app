import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a release build CI launches on a device sends no usage count', () {
    // The emulator's app does not see CI=true, so UsageCounts cannot tell it
    // is on CI: the build itself has to say so.
    final phones = File('.github/workflows/phones.yml').readAsStringSync();
    final builds = RegExp(
      r'^\s*flags=\(--release[^\n]*\)',
      multiLine: true,
    ).allMatches(phones).map((match) => match[0]!).toList();
    expect(builds, isNotEmpty);
    for (final flags in builds) {
      expect(flags, contains('--dart-define=KAPYNOTES_USAGE=false'));
    }
  });
}
