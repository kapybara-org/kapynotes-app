import 'dart:ffi';
import 'dart:io'
    show File, FileSystemException, Platform, Process, ProcessException;

import 'package:flutter/foundation.dart';

import 'app_image.dart';

/// Platform questions the UI actually needs answered, in one place.
class AppPlatform {
  const AppPlatform._();

  @visibleForTesting
  static TargetPlatform? debugTargetPlatformOverride;

  @visibleForTesting
  static bool? debugIsFlatpakOverride;

  @visibleForTesting
  static bool? debugIsMicrosoftStoreOverride;

  @visibleForTesting
  static bool? debugIsSnapOverride;

  @visibleForTesting
  static bool Function(String plug)? debugSnapConnectedOverride;

  @visibleForTesting
  static bool? debugIsReplaceableAppImageOverride;

  @visibleForTesting
  static bool? debugIsUpdatedByAptOverride;

  @visibleForTesting
  static int? debugAppleVersionOverride;

  /// This iPhone's hardware id, such as `iPhone16,1`. A test sets it so the
  /// Shortcuts page can tell an Action button from a phone that has none.
  @visibleForTesting
  static String? debugIphoneMachineOverride;

  /// The hardware id a test set, or null so the page reads the phone. Empty
  /// means the test wants that read to fail.
  static String? get testingIphoneMachine => debugIphoneMachineOverride;

  /// The process is iOS, ignoring [debugTargetPlatformOverride]. A test that
  /// pretends to be an iPhone does not ask device_info.
  static bool get isHostIOS => !kIsWeb && Platform.isIOS;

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
      (isIOS || isMacOS) && appleMajorVersion >= 26;

  /// The major version of iOS or macOS this runs on, or 0 elsewhere and
  /// under `flutter test`. A test sets [debugAppleVersionOverride]; the Mac
  /// that runs the tests never decides what they draw.
  static int get appleMajorVersion =>
      debugAppleVersionOverride ?? _appleVersion;

  /// From "Version 26.1 (Build …)", or 0 where this is not Apple's system.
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

  /// The Snap Store's copy: the Linux release build in the strictly confined
  /// snap named [snapName], which snapd keeps up to date and whose home
  /// directory is a folder of its own (packaging/linux/snap). snapd names the
  /// snap in SNAP_NAME and its mount in SNAP. A terminal that another snap
  /// started passes both on to whatever runs in it, so the binary has to run
  /// from under that mount too.
  static bool get isSnap => isLinux && (debugIsSnapOverride ?? _inSnap);

  static const String snapName = 'kapy-notes';

  /// Whether snapd has connected the snap's [plug], such as audio-record,
  /// which the store or the person does. snapctl says, and a strictly
  /// confined app may ask it. True where it can't say.
  static Future<bool> snapConnected(String plug) async {
    final override = debugSnapConnectedOverride;
    if (override != null) return override(plug);
    try {
      final result = await Process.run('snapctl', ['is-connected', plug]);
      return result.exitCode == 0;
    } on ProcessException {
      return true;
    }
  }

  static final bool _inSnap =
      !kIsWeb &&
      Platform.isLinux &&
      runsInSnap(Platform.environment, Platform.resolvedExecutable);

  @visibleForTesting
  static bool runsInSnap(Map<String, String> environment, String executable) {
    final mount = environment['SNAP'] ?? '';
    return environment['SNAP_NAME'] == snapName &&
        mount.startsWith('/') &&
        executable.startsWith('$mount/');
  }

  /// The Microsoft Store's copy: a Windows build running from its MSIX
  /// package, which the Store keeps up to date. Windows gives a process a
  /// package family name only when it was started from a package.
  static bool get isMicrosoftStore =>
      isWindows && (debugIsMicrosoftStoreOverride ?? _inMsixPackage);

  static final bool _inMsixPackage =
      !kIsWeb && Platform.isWindows && _hasPackageIdentity();

  /// `GetCurrentPackageFamilyName` asked for the name's length: a packaged
  /// process is told its buffer is too small, and any other is told it has
  /// no package. The length is allocated with kernel32's own `LocalAlloc`,
  /// so this needs nothing beyond the library it reads.
  static bool _hasPackageIdentity() {
    final kernel32 = DynamicLibrary.open('kernel32.dll');
    final localAlloc = kernel32
        .lookupFunction<
          Pointer<Uint32> Function(Uint32, IntPtr),
          Pointer<Uint32> Function(int, int)
        >('LocalAlloc');
    final localFree = kernel32
        .lookupFunction<
          IntPtr Function(Pointer<Uint32>),
          int Function(Pointer<Uint32>)
        >('LocalFree');
    final familyName = kernel32
        .lookupFunction<
          Int32 Function(Pointer<Uint32>, Pointer<Uint16>),
          int Function(Pointer<Uint32>, Pointer<Uint16>)
        >('GetCurrentPackageFamilyName');
    const zeroInit = 0x40;
    const errorInsufficientBuffer = 122;
    final length = localAlloc(zeroInit, 4);
    if (length == nullptr) return false;
    try {
      return familyName(length, nullptr) == errorInsufficientBuffer;
    } finally {
      localFree(length);
    }
  }

  /// The .deb, with Kapy Notes' apt repository among the system's sources:
  /// the system's own updates bring new versions. The package adds the
  /// source once (packaging/linux/apt/postinst); a .deb whose source was
  /// taken out or set to "Enabled: no" is left to Download, as before.
  static bool get isUpdatedByApt =>
      isLinux &&
      !isFlatpak &&
      (debugIsUpdatedByAptOverride ?? _debWithAptSource);

  static final bool _debWithAptSource =
      !kIsWeb &&
      Platform.isLinux &&
      Platform.resolvedExecutable == '/usr/lib/kapynotes/kapynotes' &&
      aptSourceEnabled(_readOrNull(aptSourcePath));

  static const aptSourcePath = '/etc/apt/sources.list.d/kapynotes.sources';

  /// What apt's StringToBool reads as false.
  static const _aptFalse = {'no', 'false', 'without', 'off', 'disable', '0'};

  static String? _readOrNull(String path) {
    try {
      return File(path).readAsStringSync();
    } on FileSystemException {
      return null;
    }
  }

  /// Whether a deb822 sources file has a stanza apt uses: one whose
  /// `Enabled` is missing or not a value apt reads as false. Field names are
  /// case-insensitive, and `#` starts a comment line.
  @visibleForTesting
  static bool aptSourceEnabled(String? contents) {
    if (contents == null) return false;
    final stanzas = <List<String>>[[]];
    for (final raw in contents.split('\n')) {
      final line = raw.trimRight();
      if (line.startsWith('#')) continue;
      if (line.trim().isEmpty) {
        if (stanzas.last.isNotEmpty) stanzas.add([]);
        continue;
      }
      stanzas.last.add(line);
    }
    return stanzas.any((fields) {
      if (fields.isEmpty) return false;
      for (final field in fields) {
        final colon = field.indexOf(':');
        if (colon < 0) continue;
        if (field.substring(0, colon).trim().toLowerCase() == 'enabled') {
          return !_aptFalse.contains(
            field.substring(colon + 1).trim().toLowerCase(),
          );
        }
      }
      return true;
    });
  }

  /// Where something other than the app keeps it up to date on a desktop:
  /// Flatpak, the Snap Store, the Microsoft Store, or the system's updates
  /// for a .deb with Kapy Notes' apt source. The app neither checks for a
  /// release nor offers a download there.
  static bool get isUpdatedByStore =>
      isFlatpak || isSnap || isMicrosoftStore || isUpdatedByApt;

  /// An AppImage the app may put a newer release in place of: see
  /// [RunningAppImage]. Not the .deb, the tarball or the Flatpak.
  static bool get isReplaceableAppImage =>
      isLinux &&
      !isFlatpak &&
      (debugIsReplaceableAppImageOverride ?? RunningAppImage.current != null);

  /// Where the app updates itself: Sparkle on macOS, on Windows the app's
  /// own download of the signed installer, except in the Microsoft Store's
  /// copy, and on Linux the same for an AppImage it may replace. The .deb
  /// and the tarball have no equivalent, and the stores update the phones.
  static bool get hasAutoUpdate =>
      isMacOS || (isWindows && !isMicrosoftStore) || isReplaceableAppImage;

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
