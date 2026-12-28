import 'package:flutter/foundation.dart' show TargetPlatform;
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/billing/purchase_store.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/sync/config.dart';

void main() {
  tearDown(() {
    AppPlatform.debugTargetPlatformOverride = null;
    AppPlatform.debugIsMacAppStoreOverride = null;
  });

  test('the Mac App Store updates its copy, and the app does not', () {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
    AppPlatform.debugIsMacAppStoreOverride = true;

    expect(AppPlatform.isMacAppStore, isTrue);
    expect(AppPlatform.isUpdatedByStore, isTrue);
    expect(AppPlatform.hasAutoUpdate, isFalse);
  });

  test('the copy from our site updates itself, as before', () {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
    AppPlatform.debugIsMacAppStoreOverride = false;

    expect(AppPlatform.isMacAppStore, isFalse);
    expect(AppPlatform.isUpdatedByStore, isFalse);
    expect(AppPlatform.hasAutoUpdate, isTrue);
  });

  test('a build without the define is the copy from our site', () {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;

    expect(AppPlatform.isMacAppStore, isFalse);
    expect(AppPlatform.hasAutoUpdate, isTrue);
  });

  test('the Mac App Store sells through the App Store, like an iPhone', () {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
    AppPlatform.debugIsMacAppStoreOverride = true;
    expect(storeKeyForThisBuild, kRevenueCatAppleKey);
    expect(storeKeyForThisBuild, isNotEmpty);

    AppPlatform.debugIsMacAppStoreOverride = false;
    expect(storeKeyForThisBuild, isEmpty, reason: 'the copy from our site');

    AppPlatform.debugIsMacAppStoreOverride = null;
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
    expect(storeKeyForThisBuild, kRevenueCatAppleKey);
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.android;
    expect(storeKeyForThisBuild, kRevenueCatGoogleKey);
    for (final computer in [TargetPlatform.windows, TargetPlatform.linux]) {
      AppPlatform.debugTargetPlatformOverride = computer;
      expect(storeKeyForThisBuild, isEmpty, reason: '$computer');
    }
  });

  test('only macOS has a Mac App Store copy', () {
    AppPlatform.debugIsMacAppStoreOverride = true;
    for (final platform in [
      TargetPlatform.windows,
      TargetPlatform.linux,
      TargetPlatform.android,
      TargetPlatform.iOS,
    ]) {
      AppPlatform.debugTargetPlatformOverride = platform;
      expect(AppPlatform.isMacAppStore, isFalse, reason: '$platform');
    }
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.windows;
    expect(AppPlatform.hasAutoUpdate, isTrue);
  });
}
