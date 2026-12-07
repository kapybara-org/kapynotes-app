import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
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

import 'support/store_updates.dart';
import 'test_fonts.dart';

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'settings-usage-counts-test.json') {
    data[Onboarding.storeKey] = Onboarding.welcomeRevision;
  }

  @override
  Future<void> load() async {}
  @override
  Future<void> flush() async {}
  @override
  void put(String key, Object? value) => data[key] = value;
  @override
  void putNow(String key, Object? value) => data[key] = value;
}

const _row = ValueKey('share-usage-counts');

void main() {
  setUpAll(loadTestFonts);
  tearDown(() => AppPlatform.debugTargetPlatformOverride = null);

  Future<(LayoutPrefs, LocalStore)> pumpSettings(
    WidgetTester tester, {
    required bool phone,
  }) async {
    tester.view.physicalSize = phone
        ? const Size(400, 860)
        : const Size(1100, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final store = _MemoryStore();
    final notes = NotesStore(store);
    await notes.load();
    final prefs = LayoutPrefs(store)..load();
    PackageInfo.setMockInitialValues(
      appName: 'Kapy Notes',
      packageName: 'com.kapybara.kapynotes',
      version: '1.0.0',
      buildNumber: '1',
      buildSignature: '',
    );
    final updates = phone
        ? null
        : UpdateChecker(
            store,
            client: MockClient(
              (_) async => throw StateError('no network in this test'),
            ),
            packageInfo: PackageInfo(
              appName: 'Kapy Notes',
              packageName: 'com.kapybara.kapynotes',
              version: '1.0.0',
              buildNumber: '1',
            ),
          );
    await updates?.history.load();
    await tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.dark(),
        home: Scaffold(
          body: SettingsDialog(
            layoutPrefs: prefs,
            shortcuts: ShortcutPrefs(store)..load(),
            rates: RatesRepository(store),
            notes: notes,
            updates: updates,
            storeUpdates: phone
                ? fakeStoreUpdates(store, installed: '1.0.0')
                : null,
            section: SettingsSection.about,
            asSheet: phone,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return (prefs, store as LocalStore);
  }

  for (final platform in [
    TargetPlatform.macOS,
    TargetPlatform.windows,
    TargetPlatform.linux,
    TargetPlatform.iOS,
    TargetPlatform.android,
  ]) {
    testWidgets('on ${platform.name}, About & updates has the switch, on by '
        'default, and turning it off is kept', (tester) async {
      AppPlatform.debugTargetPlatformOverride = platform;
      final phone =
          platform == TargetPlatform.iOS || platform == TargetPlatform.android;
      final (prefs, store) = await pumpSettings(tester, phone: phone);

      final row = find.byKey(_row);
      await tester.scrollUntilVisible(
        row,
        200,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.pumpAndSettle();
      expect(find.text('Privacy'), findsOneWidget);
      expect(find.text('Share anonymous usage counts'), findsOneWidget);
      expect(
        find.text('A daily count, with nothing about you or your notes'),
        findsOneWidget,
      );
      expect(prefs.shareUsageCounts, isTrue);

      await tester.tap(find.text('Share anonymous usage counts'));
      await tester.pumpAndSettle();
      expect(prefs.shareUsageCounts, isFalse);
      expect(store.data['shareUsageCounts.v1'], isFalse);
      expect((LayoutPrefs(store)..load()).shareUsageCounts, isFalse);

      await tester.tap(find.text('Share anonymous usage counts'));
      await tester.pumpAndSettle();
      expect(prefs.shareUsageCounts, isTrue);

      // The detail lives on the privacy page, one tap away.
      final launched = <String>[];
      const channel = MethodChannel('plugins.flutter.io/url_launcher');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method != 'launch') return null;
        launched.add((call.arguments as Map)['url'] as String);
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final details = find.byKey(const ValueKey('usage-counts-details'));
      await tester.scrollUntilVisible(
        details,
        100,
        scrollable: find.byType(Scrollable).last,
      );
      expect(find.text('What’s sent, on kapynotes.com'), findsOneWidget);
      await tester.tap(details);
      await tester.pumpAndSettle();
      expect(launched, ['https://kapynotes.com/privacy#usage-counts']);
      expect(tester.takeException(), isNull);
    });
  }
}
