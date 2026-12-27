import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/onboarding.dart';
import 'package:kapy_notes/data/rates.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/data/update_checker.dart';
import 'package:kapy_notes/ui/settings_dialog.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';

/// The updates row in About, for the tests and goldens that read it state by
/// state. The running build is 1.0.0 and the release on offer is 1.0.1.
class UpdateRowStore extends LocalStore {
  UpdateRowStore() : super(fileName: 'update-row-test.json') {
    data[Onboarding.storeKey] = Onboarding.welcomeRevision;
    data['changelog.v1'] = {
      'fetchedAt': DateTime.now().toIso8601String(),
      'releases': [
        {
          'version': '1.0.0',
          'date': '2026-09-02',
          'summary': 'The build these tests are running.',
          'changes': ['Nothing that matters to the row.'],
        },
      ],
    };
  }

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;

  @override
  void putNow(String key, Object? value) => data[key] = value;

  /// The last check found [version], or nothing newer when it is null.
  /// With [appImage], the notice carries an AppImage for this computer, as
  /// latest-linux.json does once the AppImage updates itself.
  void seedCheck({
    String? version = '1.0.1',
    bool linux = false,
    bool appImage = false,
  }) {
    data['updates.v1'] = {
      'available': version == null
          ? null
          : {
              'version': version,
              'build': 2,
              'notesUrl': 'https://example.test/notes',
              if (linux) 'downloadUrl': 'https://example.test/linux',
              if (appImage)
                'appImage': {
                  'x86_64': {
                    'url': 'https://example.test/KapyNotes-x86_64.AppImage',
                    'length': 1024,
                    'dsaSignature': 'c2lnbmF0dXJl',
                  },
                },
            },
      'checkedAt': DateTime.now().toIso8601String(),
    };
  }
}

UpdateChecker updateRowChecker(
  LocalStore store, {
  UpdateInstaller? installer,
  http.Client? client,
}) => UpdateChecker(
  store,
  client:
      client ??
      MockClient((_) async => throw StateError('no network in this test')),
  packageInfo: PackageInfo(
    appName: 'Kapy Notes',
    packageName: 'com.kapybara.kapynotes',
    version: '1.0.0',
    buildNumber: '1',
  ),
  installer: installer,
);

/// Opens About on [platform] with [updates] and waits for it to settle.
Future<void> pumpUpdateRow(
  WidgetTester tester,
  LocalStore store,
  UpdateChecker updates, {
  TargetPlatform platform = TargetPlatform.macOS,
  Brightness brightness = Brightness.dark,
  Size size = const Size(1000, 860),
}) async {
  AppPlatform.debugTargetPlatformOverride = platform;
  addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  updates.loadCache();
  final notes = NotesStore(store);
  await notes.load();
  await tester.pumpWidget(
    MaterialApp(
      theme: brightness == Brightness.dark
          ? KapyTheme.dark()
          : KapyTheme.light(),
      home: Scaffold(
        body: SettingsDialog(
          layoutPrefs: LayoutPrefs(store)..load(),
          shortcuts: ShortcutPrefs(store)..load(),
          rates: RatesRepository(store),
          notes: notes,
          updates: updates,
          section: SettingsSection.about,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}
