import 'dart:io' show File, Platform;

import 'package:flutter/foundation.dart';

/// Platform questions the UI actually needs answered, in one place.
class AppPlatform {
  const AppPlatform._();

  @visibleForTesting
  static TargetPlatform? debugTargetPlatformOverride;

  @visibleForTesting
  static bool? debugIsFlatpakOverride;

  @visibleForTesting
  static int? debugAppleVersionOverride;

  static bool _is(TargetPlatform target, bool hostValue) =>
      !kIsWeb &&
      (debugTargetPlatformOverride == null
          ? hostValue
          : debugTargetPlatformOverride == target);

  static bool get isMacOS => _is(TargetPlatform.macOS, Platform.isMacOS);
  static bool get isWindows => _is(TargetPlatform.windows, Platform.isWindows);
  static bool get isLinux => _is(TargetPlatform.linux, Platform.isLinux);
  static bool get isIOS => _is(TargetPlatform.iOS, Platform.isIOS);
  static bool get isAndroid => _is(TargetPlatform.android, Platform.isAndroid);

  static bool get isDesktop => isMacOS || isWindows || isLinux;
  static bool get isMobile => isIOS || isAndroid;

  /// iOS, iPadOS and macOS 26 and later, whose controls float on glass.
  /// Everywhere else, and on older versions, they keep solid colours.
  static bool get hasLiquidGlass =>
      (isIOS || isMacOS) && (debugAppleVersionOverride ?? _appleVersion) >= 26;

  /// The major version of iOS or macOS this runs on, from "Version 26.1
  /// (Build …)", or 0 elsewhere. 0 under `flutter test` too, so the Mac
  /// that runs the tests never decides what they draw.
  static final int _appleVersion =
      !kIsWeb &&
          (Platform.isIOS || Platform.isMacOS) &&
          !Platform.environment.containsKey('FLUTTER_TEST')
      ? int.tryParse(
              RegExp(r'\d+').firstMatch(Platform.operatingSystemVersion)?[0] ??
                  '',
            ) ??
            0
      : 0;

  /// Where Kapy Notes has a camera window of its own: Linux has no camera
  /// package, and phones use the full-screen camera.
  static bool get hasDesktopCamera => isMacOS || isWindows;

  /// The Flatpak: a Linux build in Flatpak's sandbox, which Flatpak keeps up
  /// to date and whose own paths mean nothing outside it. Flatpak names the
  /// app in FLATPAK_ID and mounts /.flatpak-info in every sandbox it starts.
  static bool get isFlatpak =>
      isLinux && (debugIsFlatpakOverride ?? _inFlatpakSandbox);

  static final bool _inFlatpakSandbox =
      Platform.environment.containsKey('FLATPAK_ID') ||
      File('/.flatpak-info').existsSync();

  /// Where the app updates itself: Sparkle on macOS, and on Windows the
  /// app's own download of the signed installer. Linux has no equivalent,
  /// and the stores update the phones.
  static bool get hasAutoUpdate => isMacOS || isWindows;

  /// Widget tests render without a native window behind transparent surfaces,
  /// so they keep the opaque fallback used on non-vibrant platforms.
  static bool get isFlutterTest =>
      !kIsWeb && Platform.environment['FLUTTER_TEST'] == 'true';

  /// True where the primary input is a mouse and a physical keyboard, which
  /// is what decides hover affordances and menu shortcuts.
  static bool get hasPointer => isDesktop;

  /// The native sans face used by the clean writing style.
  ///
  /// Keeping this explicit matters beyond appearance: the editor and its
  /// results rail lay the same rich text out independently. Leaving the
  /// family null lets a TextField inherit one face while a standalone
  /// TextPainter falls back to another, which moves wrap points and results.
  static String get uiFontFamily {
    if (isWindows) return 'Segoe UI';
    if (isAndroid) return 'Roboto';
    if (isLinux) return 'Noto Sans';
    return '.AppleSystemUIFont';
  }

  static const List<String> uiFontFallback = [
    '.SF Pro Text',
    'Segoe UI',
    'Roboto',
    'Noto Sans',
    'Arial',
    'sans-serif',
  ];

  /// The monospace stack the editor and gutter share. Both layers must use
  /// exactly the same list or measured line positions drift.
  static const List<String> monoFontFallback = [
    'SF Mono',
    'SFMono-Regular',
    'Menlo',
    'Cascadia Mono',
    'Consolas',
    'Roboto Mono',
    'DejaVu Sans Mono',
    'monospace',
  ];
}
