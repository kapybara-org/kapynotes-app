import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/reader_licenses.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    LicenseRegistry.reset();
    addTearDown(LicenseRegistry.reset);
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
  });

  test('a computer has no reader licences', () async {
    registerReaderLicenses();
    expect(await LicenseRegistry.licenses.toList(), isEmpty);
  });

  test('native reader licences ship with the phone app', () async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
    registerReaderLicenses();
    final entries = await LicenseRegistry.licenses.toList();
    expect(entries, hasLength(3));
    for (final (package, notices) in [
      ('flutter_zxing', ['MIT License', 'Khoren Markosyan']),
      ('zxing-cpp', ['Apache License', 'Version 2.0, January 2004']),
      ('zueci', ['gitlost', 'Redistribution and use', 'Bjoern Hoehrmann']),
    ]) {
      final entry = entries.singleWhere((e) => e.packages.contains(package));
      final text = entry.paragraphs.map((p) => p.text).join(' ');
      for (final notice in notices) {
        expect(text, contains(notice), reason: package);
      }
    }
  });
}
