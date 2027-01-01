import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/reader_licenses.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('native reader licences ship with the app', () async {
    LicenseRegistry.reset();
    addTearDown(LicenseRegistry.reset);
    registerReaderLicenses();
    final entries = await LicenseRegistry.licenses.toList();
    for (final (package, notices) in [
      ('zxing-cpp', ['Apache License', 'Version 2.0, January 2004']),
      ('zint', ['Robin Stuart', 'Redistribution and use', 'Project Nayuki']),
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
