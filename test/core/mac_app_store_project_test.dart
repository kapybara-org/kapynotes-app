import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The Xcode project, Podfile, entitlements and Info.plist behind the two
/// Mac builds: the Developer ID copy from our site keeps its updater and its
/// helper exactly as before, and only the Release-AppStore configuration,
/// which packaging/release.sh mac-store archives, drops them.
String _read(String path) => File(path).readAsStringSync();

final String _project = _read('macos/Runner.xcodeproj/project.pbxproj');

/// Every build configuration in the project named [name], by its settings.
List<String> _configs(String name) => [
  for (final match in RegExp(
    r'\t\t[0-9A-F]{24} /\* ([^*]+) \*/ = \{\n\t\t\tisa = XCBuildConfiguration;\n(.*?)\n\t\t\};',
    dotAll: true,
  ).allMatches(_project))
    if (match[1] == name) match[2]!,
];

/// The Runner target's configuration named [name]: the one that sets the
/// app's entitlements.
String _runner(String name) =>
    _configs(name).singleWhere((c) => c.contains('INFOPLIST_FILE = Runner/'));

List<String> _keys(String plist) => [
  for (final match in RegExp(r'<key>([^<]+)</key>').allMatches(plist))
    match[1]!,
];

const _machLookup =
    'com.apple.security.temporary-exception.mach-lookup.global-name';

void main() {
  group('the copy from our site', () {
    test('links Sparkle in every configuration it is built with', () {
      expect(
        _read('macos/Podfile'),
        contains(
          "pod 'Sparkle', '~> 2.9.6', "
          ":configurations => ['Debug', 'Profile', 'Release']",
        ),
      );
    });

    test('keeps its entitlements, its helper and its updater keys', () {
      final release = _runner('Release');
      expect(
        release,
        contains(
          r'CODE_SIGN_ENTITLEMENTS = "Runner/$(KAPY_ENTITLEMENTS).entitlements";',
        ),
      );
      expect(release, isNot(contains('KAPY_MAC_APP_STORE')));
      expect(release, isNot(contains('KAPY_TOOL_RUNNER')));
      expect(
        _read('macos/Runner/Configs/AppInfo.xcconfig'),
        contains('KAPY_TOOL_RUNNER = YES'),
      );
      for (final file in ['DeveloperID', 'Release']) {
        final entitlements = _read('macos/Runner/$file.entitlements');
        expect(_keys(entitlements), contains(_machLookup), reason: file);
        expect(entitlements, contains(r'$(PRODUCT_BUNDLE_IDENTIFIER)-spks'));
        expect(entitlements, contains(r'$(PRODUCT_BUNDLE_IDENTIFIER)-spki'));
      }
      expect(
        _keys(_read('macos/Runner/Info.plist')),
        containsAll([
          'SUPublicEDKey',
          'SUEnableInstallerLauncherService',
          'SUEnableAutomaticChecks',
          'SUAllowsAutomaticUpdates',
          'SUAutomaticallyUpdate',
        ]),
      );
    });

    test('registers the updater and the helper outside the Store build', () {
      final window = _read('macos/Runner/MainFlutterWindow.swift');
      final guarded = RegExp(
        r'#if !KAPY_MAC_APP_STORE\s+updaterChannel = AppUpdater\.register\('
        r'.*?toolRunnerChannel = ToolRunnerClient\.register\(.*?#endif',
        dotAll: true,
      );
      expect(guarded.hasMatch(window), isTrue);
      for (final file in ['AppUpdater', 'ToolRunnerClient']) {
        final swift = _read('macos/Runner/$file.swift');
        expect(swift, contains('#if !KAPY_MAC_APP_STORE\n'), reason: file);
        expect(swift.trimRight(), endsWith('#endif'), reason: file);
      }
    });
  });

  group('the Mac App Store copy', () {
    test('asks for a rating through the App Store, in its build alone', () {
      final window = _read('macos/Runner/MainFlutterWindow.swift');
      final guarded = RegExp(
        r'#if !KAPY_MAC_APP_STORE\s.*?#else\s+'
        r'storeReviewChannel = StoreReview\.register\(.*?#endif',
        dotAll: true,
      );
      expect(guarded.hasMatch(window), isTrue);
      final swift = _read('macos/Runner/StoreReview.swift');
      expect(swift, contains('#if KAPY_MAC_APP_STORE\n'));
      expect(swift.trimRight(), endsWith('#endif'));
      expect(swift, contains('"kapynotes/store_update"'));
      expect(_project, contains('/* StoreReview.swift in Sources */,'));
    });

    test('has a configuration in every list, built as a release', () {
      final lists = RegExp(
        r'Build configuration list for [^*]+\*/ = \{.*?buildConfigurations = \((.*?)\);',
        dotAll: true,
      ).allMatches(_project).toList();
      expect(lists, hasLength(6));
      for (final list in lists) {
        expect(list[1], contains('/* Release-AppStore */'));
      }
      expect(_configs('Release-AppStore'), hasLength(6));
      expect(
        _read('macos/Podfile'),
        contains("'Release-AppStore' => :release,"),
      );
    });

    test('drops the updater and the helper', () {
      final store = _runner('Release-AppStore');
      expect(
        store,
        contains('CODE_SIGN_ENTITLEMENTS = Runner/AppStore.entitlements;'),
      );
      expect(store, contains('KAPY_MAC_APP_STORE = YES;'));
      expect(store, contains('KAPY_TOOL_RUNNER = NO;'));
      expect(
        store,
        contains(
          r'SWIFT_ACTIVE_COMPILATION_CONDITIONS = "$(inherited) KAPY_MAC_APP_STORE";',
        ),
      );
      expect(store, contains('PROVISIONING_PROFILE_SPECIFIER = "";'));
      expect(_project, contains('/* Drop the updater keys */,'));
    });

    test('has the Developer ID entitlements without Sparkle\'s exceptions', () {
      final developerId = _keys(_read('macos/Runner/DeveloperID.entitlements'));
      final store = _read('macos/Runner/AppStore.entitlements');
      expect(_keys(store), [
        for (final key in developerId)
          if (key != _machLookup) key,
      ]);
      expect(store, isNot(contains('-spks')));
      expect(store, isNot(contains('-spki')));
      expect(store, isNot(contains('mach-lookup')));
    });
  });
}
