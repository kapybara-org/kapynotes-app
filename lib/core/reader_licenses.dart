import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'platform.dart';

void registerReaderLicenses() {
  if (!AppPlatform.isMobile) return;
  LicenseRegistry.addLicense(() async* {
    for (final package in ['flutter_zxing', 'zxing-cpp', 'zueci']) {
      yield LicenseEntryWithLineBreaks(
        [package],
        await rootBundle.loadString(
          'packages/flutter_zxing/licenses/$package-LICENSE.txt',
        ),
      );
    }
  });
}
