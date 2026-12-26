// About & updates on a real phone, drawn for 1.35.5 (47), whatever the
// pubspec says. The build, the changelog and the store's answer are all faked,
// so the shots never depend on the site, either store or the version being
// shot: this build, offered to a phone that runs it and to one on the release
// before it (1E0B-0).
//
//   flutter drive --driver test_driver/integration_test.dart \
//     --target integration_test/phone_about_test.dart -d <device> \
//     --dart-define=KAPYNOTES_SYNC=false
//
// The store's button is left alone: it leaves the app for the store.
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/app.dart';
import 'package:kapy_notes/core/appearance.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/onboarding.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/data/store_updates.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../test/support/store_updates.dart';
import 'offline_binding.dart';
import 'rates_support.dart';
import 'screenshot.dart';

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'phone-about-integration.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;
}

void main() {
  offlineBinding();

  late PackageInfo build;
  late List<Map<String, Object?>> releases;

  setUpAll(() async {
    final platform = await PackageInfo.fromPlatform();
    PackageInfo.setMockInitialValues(
      appName: platform.appName,
      packageName: platform.packageName,
      version: '1.35.5',
      buildNumber: '47',
      buildSignature: platform.buildSignature,
      installerStore: platform.installerStore,
      installTime: platform.installTime,
      updateTime: platform.updateTime,
    );
    build = await PackageInfo.fromPlatform();
    releases = aboutReleases();
  });

  Future<void> tap(WidgetTester tester, String key) async {
    final target = find.byKey(ValueKey(key));
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  for (final waiting in [false, true]) {
    final state = waiting ? 'update' : 'latest';
    testWidgets('About & updates, $state, dark', (tester) async {
      final version = build.version;
      final number = int.parse(build.buildNumber);
      final before = releases.last;
      final beforeVersion = before['version']! as String;
      final beforeBuild = before['build']! as int;
      final store = _MemoryStore();
      store.data[Onboarding.storeKey] = Onboarding.welcomeRevision;
      final notes = NotesStore(store);
      final prefs = LayoutPrefs(store)..load();
      await notes.load();
      notes.create(body: 'Groceries\nOat milk, lemons');
      prefs.appearance = AppearanceMode.dark;
      final play = AppPlatform.isAndroid;
      if (waiting) {
        PackageInfo.setMockInitialValues(
          appName: build.appName,
          packageName: build.packageName,
          version: beforeVersion,
          buildNumber: '$beforeBuild',
          buildSignature: build.buildSignature,
        );
        addTearDown(
          () => PackageInfo.setMockInitialValues(
            appName: build.appName,
            packageName: build.packageName,
            version: build.version,
            buildNumber: build.buildNumber,
            buildSignature: build.buildSignature,
            installerStore: build.installerStore,
            installTime: build.installTime,
            updateTime: build.updateTime,
          ),
        );
      }

      await tester.pumpWidget(
        KapyNotesApp(
          store: store,
          notes: notes,
          rates: offlineRates(store),
          prefs: prefs,
          shortcuts: ShortcutPrefs(store)..load(),
          storeUpdates: fakeStoreUpdates(
            _MemoryStore(),
            installed: waiting ? beforeVersion : version,
            build: waiting ? beforeBuild : number,
            releases: releases,
            answer: () async =>
                play ? StoreOffer(build: number) : StoreOffer(version: version),
          ),
        ),
      );
      await tester.pumpAndSettle(const Duration(seconds: 1));
      final home = find.byKey(const ValueKey('note-back'));
      if (home.evaluate().isNotEmpty) {
        await tester.tap(home);
        await tester.pumpAndSettle();
      }

      await tap(tester, 'phone-account');
      await tester.ensureVisible(
        find.byKey(const ValueKey('settings-section-about')),
      );
      await tester.pumpAndSettle();
      final marked = find.descendant(
        of: find.byKey(const ValueKey('settings-section-about')),
        matching: find.byKey(const ValueKey('settings-attention-dot')),
      );
      expect(marked, waiting ? findsOneWidget : findsNothing);
      await screenshot('phone-about-$state-list');

      await tap(tester, 'settings-section-about');
      final highlights = releases.first['highlights']! as List<Object?>;
      expect(find.text(highlights.first! as String), findsOneWidget);
      expect(
        find.text(
          !waiting ? 'Version $version ($number)' : 'Version $version is out',
        ),
        findsOneWidget,
      );
      expect(
        find.textContaining('You have the latest version'),
        waiting ? findsNothing : findsOneWidget,
      );
      expect(
        find.text(play ? 'Update on Google Play' : 'Update on the App Store'),
        waiting ? findsOneWidget : findsNothing,
      );
      expect(tester.takeException(), isNull);
      await screenshot('phone-about-$state', device: true);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(marked, findsNothing, reason: 'seen once it is opened');
    });
  }
}
