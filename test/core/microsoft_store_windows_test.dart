@TestOn('windows')
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/platform.dart';

/// The real package check, on a real Windows machine. Everywhere else the
/// answer is overridden, so this is the only test that calls kernel32: a
/// test run is never started from an MSIX package.
void main() {
  test('a process started outside a package is not the Store copy', () {
    expect(AppPlatform.isMicrosoftStore, isFalse);
    expect(AppPlatform.hasAutoUpdate, isTrue);
  });
}
