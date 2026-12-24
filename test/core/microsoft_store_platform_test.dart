import 'package:flutter/foundation.dart' show TargetPlatform;
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/platform.dart';

void main() {
  tearDown(() {
    AppPlatform.debugTargetPlatformOverride = null;
    AppPlatform.debugIsMicrosoftStoreOverride = null;
    AppPlatform.debugIsFlatpakOverride = null;
  });

  test('the Microsoft Store updates its copy, and the app does not', () {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.windows;
    AppPlatform.debugIsMicrosoftStoreOverride = true;

    expect(AppPlatform.isMicrosoftStore, isTrue);
    expect(AppPlatform.isUpdatedByStore, isTrue);
    expect(AppPlatform.hasAutoUpdate, isFalse);
  });

  test('a setup.exe install updates itself', () {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.windows;
    AppPlatform.debugIsMicrosoftStoreOverride = false;

    expect(AppPlatform.isMicrosoftStore, isFalse);
    expect(AppPlatform.isUpdatedByStore, isFalse);
    expect(AppPlatform.hasAutoUpdate, isTrue);
  });

  test('only Windows has a Microsoft Store copy', () {
    AppPlatform.debugIsMicrosoftStoreOverride = true;
    for (final platform in [
      TargetPlatform.macOS,
      TargetPlatform.linux,
      TargetPlatform.android,
      TargetPlatform.iOS,
    ]) {
      AppPlatform.debugTargetPlatformOverride = platform;
      expect(AppPlatform.isMicrosoftStore, isFalse, reason: '$platform');
    }
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
    expect(AppPlatform.hasAutoUpdate, isTrue);
  });

  test('the Flatpak is updated by its store too', () {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.linux;
    AppPlatform.debugIsFlatpakOverride = true;

    expect(AppPlatform.isUpdatedByStore, isTrue);
    expect(AppPlatform.hasAutoUpdate, isFalse);
  });
}
