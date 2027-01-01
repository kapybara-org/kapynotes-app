import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

void registerReaderLicenses() {
  LicenseRegistry.addLicense(() async* {
    for (final package in ['zxing-cpp', 'zint', 'zueci']) {
      yield LicenseEntryWithLineBreaks([
        package,
      ], await rootBundle.loadString('assets/link/$package-LICENSE.txt'));
    }
  });
}
