import 'dart:async';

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
import 'package:kapy_notes/data/update_installer.dart';
import 'package:kapy_notes/ui/settings_dialog.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'fake_update_installer.dart';
import 'support/store_updates.dart';
import 'test_fonts.dart';

class _MemoryStore extends LocalStore {
  _MemoryStore({bool changelog = true})
    : super(fileName: 'settings-about-test.json') {
    data[Onboarding.storeKey] = Onboarding.welcomeRevision;
    if (!changelog) return;
    data['changelog.v1'] = {
      'fetchedAt': DateTime.now().toIso8601String(),
      'releases': [
        {
          'version': '1.0.1',
          'date': '2026-09-10',
          'summary': 'Not the one running.',
          'changes': ['A later release.'],
        },
        {
          'version': '1.0.0',
          'date': '2026-09-02',
          'summary': 'The build these tests are running.',
          'changes': ['Everything, in long form.'],
          'highlights': [
            'Tasks keeps one list across every note.',
            'Press # in the command menu to filter by tag.',
            'Typing keeps up in notes of thousands of lines.',
          ],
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
}

UpdateChecker _checker(
  LocalStore store, {
  UpdateInstaller? installer,
  String version = '1.0.0',
}) => UpdateChecker(
  store,
  client: MockClient((_) async => throw StateError('no network in this test')),
  packageInfo: PackageInfo(
    appName: 'Kapy Notes',
    packageName: 'com.kapybara.kapynotes',
    version: version,
    buildNumber: '1',
  ),
  installer: installer,
);

Matcher _dismissed(String version) => isA<LayoutPrefs>().having(
  (prefs) => prefs.dismissedWhatsNewVersion,
  'dismissedWhatsNewVersion',
  version,
);

Future<(UpdateChecker, FakeUpdateInstaller)> _readyChecker(
  LocalStore store,
) async {
  store.put('updates.v1', {
    'available': {
      'version': '1.0.1',
      'build': 2,
      'notesUrl': 'https://example.test/notes',
    },
    'checkedAt': DateTime.now().toIso8601String(),
  });
  final installer = FakeUpdateInstaller()
    ..onDisk = const StagedUpdate(version: '1.0.1', build: 2);
  final checker = _checker(store, installer: installer)
    ..onBeforeQuitForUpdate = () async {};
  await checker.checkIfDue();
  return (checker, installer);
}

/// The system's back, which steps a page out to the one before it.
Future<void> _back(WidgetTester tester) async {
  await tester.binding.handlePopRoute();
  await tester.pumpAndSettle();
}

List<Object?> _mockLaunches() {
  final launched = <Object?>[];
  const channel = MethodChannel('plugins.flutter.io/url_launcher');
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'launch') launched.add(call.arguments);
        return true;
      });
  addTearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null),
  );
  return launched;
}

void main() {
  setUpAll(loadTestFonts);
  setUp(() => AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS);
  tearDown(() => AppPlatform.debugTargetPlatformOverride = null);

  Future<void> pumpAbout(
    WidgetTester tester,
    LocalStore store,
    UpdateChecker updates, {
    Size size = const Size(1000, 860),
    SettingsSection section = SettingsSection.about,
    VoidCallback? onReplayIntro,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final notes = NotesStore(store);
    await notes.load();
    await tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.dark(),
        home: Scaffold(
          body: SettingsDialog(
            layoutPrefs: LayoutPrefs(store)..load(),
            shortcuts: ShortcutPrefs(store)..load(),
            rates: RatesRepository(store),
            notes: notes,
            updates: updates,
            section: section,
            onReplayIntro: onReplayIntro,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  // KAP-885: Skip ends the first-run steps for good, so About plays them
  // again, last on the page as on a phone.
  testWidgets('About ends with Replay intro, which plays the steps again', (
    tester,
  ) async {
    final store = _MemoryStore();
    var replays = 0;
    await pumpAbout(
      tester,
      store,
      _checker(store),
      onReplayIntro: () => replays++,
    );
    final replay = find.byKey(const ValueKey('replay-intro'));
    await tester.ensureVisible(replay);
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: replay, matching: find.text('Replay intro')),
      findsOneWidget,
    );
    // A computer has no store rating to ask for.
    expect(find.text('Rate Kapy Notes'), findsNothing);
    expect(
      tester.getTopLeft(replay).dy,
      greaterThan(
        tester.getTopLeft(find.byKey(const ValueKey('changelog-page'))).dy,
      ),
    );
    await tester.tap(replay);
    await tester.pumpAndSettle();
    expect(replays, 1);
  });

  testWidgets('About names the running version, says what it brought, and '
      'keeps every release one level in', (tester) async {
    final store = _MemoryStore();
    await pumpAbout(tester, store, _checker(store));
    final launched = _mockLaunches();

    expect(
      find.descendant(
        of: find.byKey(const ValueKey('app-version')),
        matching: find.text('Version 1.0.0 (1)'),
      ),
      findsOneWidget,
    );
    final notes = find.byKey(const ValueKey('changelog'));
    for (final text in [
      'The build these tests are running.',
      'Everything, in long form.',
    ]) {
      expect(
        find.descendant(of: notes, matching: find.text(text)),
        findsOneWidget,
      );
    }
    expect(find.text('A later release.'), findsNothing);
    expect(find.byKey(const ValueKey('settings-update-card')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('changelog-page')));
    await tester.pumpAndSettle();
    expect(
      launched.single,
      containsPair('url', 'https://kapynotes.com/changelog'),
    );

    await tester.ensureVisible(find.byKey(const ValueKey('earlier-versions')));
    await tester.tap(find.byKey(const ValueKey('earlier-versions')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('release-1.0.1')), findsOneWidget);
    expect(find.byKey(const ValueKey('release-1.0.0')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('settings-back')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('earlier-versions')), findsOneWidget);
  });

  group("the sidebar's What's new card", () {
    final card = find.byKey(const ValueKey('settings-whats-new'));
    setUp(
      () => PackageInfo.setMockInitialValues(
        appName: 'Kapy Notes',
        packageName: 'com.kapybara.kapynotes',
        version: '1.0.0',
        buildNumber: '1',
        buildSignature: '',
      ),
    );

    testWidgets('after an update it leads to About, which marks it read', (
      tester,
    ) async {
      final store = _MemoryStore();
      await pumpAbout(
        tester,
        store,
        _checker(store),
        section: SettingsSection.general,
      );
      expect(card, findsOneWidget);
      expect(
        find.descendant(of: card, matching: find.text("What's new in 1.0.0")),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const ValueKey('settings-whats-new-open')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('app-version')), findsOneWidget);
      expect(card, findsNothing);
      expect(LayoutPrefs(store)..load(), _dismissed('1.0.0'));
    });

    testWidgets('× hides it until the next version, and stays on the page', (
      tester,
    ) async {
      final store = _MemoryStore();
      await pumpAbout(
        tester,
        store,
        _checker(store),
        section: SettingsSection.general,
      );
      await tester.tap(find.byKey(const ValueKey('settings-whats-new-hide')));
      await tester.pumpAndSettle();
      expect(card, findsNothing);
      expect(find.byKey(const ValueKey('app-version')), findsNothing);
      expect(LayoutPrefs(store)..load(), _dismissed('1.0.0'));
    });

    testWidgets('opened on About, the notes are already in view', (
      tester,
    ) async {
      final store = _MemoryStore();
      await pumpAbout(tester, store, _checker(store));
      expect(card, findsNothing);
      expect(LayoutPrefs(store)..load(), _dismissed('1.0.0'));
    });
  });

  testWidgets('a downloaded update puts a dot beside About from every other '
      'page, and on the update row inside', (tester) async {
    final store = _MemoryStore();
    final (checker, _) = await _readyChecker(store);
    final dot = find.byKey(const ValueKey('settings-attention-dot'));
    for (final section in [
      SettingsSection.general,
      SettingsSection.appearance,
      SettingsSection.shortcuts,
    ]) {
      await tester.pumpWidget(const SizedBox.shrink());
      await pumpAbout(tester, store, checker, section: section);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('settings-section-about')),
          matching: dot,
        ),
        findsOneWidget,
        reason: 'on ${section.name}',
      );
    }
    await tester.tap(find.byKey(const ValueKey('settings-section-about')));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('update-row')),
        matching: dot,
      ),
      findsOneWidget,
    );
  });

  testWidgets('the dot stays off while an update downloads on its own, and '
      'comes back when it needs the restart', (tester) async {
    final store = _MemoryStore();
    store.put('updates.v1', {
      'available': {
        'version': '1.0.1',
        'build': 2,
        'notesUrl': 'https://example.test/notes',
      },
      'checkedAt': DateTime.now().toIso8601String(),
    });
    final installer = FakeUpdateInstaller();
    final checker = _checker(store, installer: installer)..autoDownload = false;
    await checker.checkIfDue();
    final dot = find.byKey(const ValueKey('settings-attention-dot'));
    Finder dotIn(String key) =>
        find.descendant(of: find.byKey(ValueKey(key)), matching: dot);

    await pumpAbout(tester, store, checker);
    expect(dotIn('settings-section-about'), findsOneWidget);
    expect(dotIn('update-row'), findsOneWidget);

    unawaited(checker.download());
    await tester.pump();
    expect(checker.isDownloading, isTrue);
    expect(dot, findsNothing);

    installer.finish();
    await tester.pumpAndSettle();
    expect(checker.staged, isNotNull);
    expect(dotIn('settings-section-about'), findsOneWidget);
    expect(dotIn('update-row'), findsOneWidget);

    // Update and restart pressed: the app is quitting, and asks for nothing.
    checker.onBeforeQuitForUpdate = () => Completer<void>().future;
    unawaited(checker.installAndRestart());
    await tester.pump();
    expect(checker.isInstalling, isTrue);
    expect(dot, findsNothing);
  });

  testWidgets('a downloaded update is one button that installs it', (
    tester,
  ) async {
    final store = _MemoryStore();
    final (updates, installer) = await _readyChecker(store);
    await pumpAbout(tester, store, updates);

    expect(find.text('Version 1.0.1 is ready'), findsOneWidget);
    final action = find.byKey(const ValueKey('update-action'));
    expect(
      find.descendant(of: action, matching: find.text('Update and restart')),
      findsOneWidget,
    );
    await tester.tap(action);
    await tester.pumpAndSettle();
    expect(installer.installs, 1);
  });

  testWidgets('a long update error stays on one line beside its button', (
    tester,
  ) async {
    final store = _MemoryStore();
    final (updates, installer) = await _readyChecker(store);
    installer.installError = UpdateInstallerException(
      List.filled(40, 'The installer could not be started').join('. '),
    );
    await updates.installAndRestart();
    await pumpAbout(tester, store, updates, size: const Size(760, 520));

    final status = find.byKey(const ValueKey('update-status'));
    expect(status, findsOneWidget);
    expect(tester.widget<Text>(status).maxLines, 1);
    await tester.ensureVisible(status);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('update-action')).hitTestable(),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  // main.dart builds no UpdateChecker on a phone, so Settings gets updates:
  // null there, and the phone's store in its place. What's new must not
  // depend on an updater.
  for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
    testWidgets('on ${platform.name}, About says what is new until it is '
        'opened, and describes the version it runs', (tester) async {
      AppPlatform.debugTargetPlatformOverride = platform;
      var running = '1.0.0';
      Future<void> runVersion(String version) async {
        running = version;
        PackageInfo.setMockInitialValues(
          appName: 'Kapy Notes',
          packageName: 'com.kapybara.kapynotes',
          version: version,
          buildNumber: '1',
          buildSignature: '',
        );
      }

      await runVersion('1.0.0');
      tester.view.physicalSize = const Size(400, 860);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final store = _MemoryStore();
      final notes = NotesStore(store);
      await notes.load();
      Future<void> pumpSheet() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpWidget(
          MaterialApp(
            theme: KapyTheme.dark(),
            home: Scaffold(
              body: SettingsDialog(
                layoutPrefs: LayoutPrefs(store)..load(),
                shortcuts: ShortcutPrefs(store)..load(),
                rates: RatesRepository(store),
                notes: notes,
                storeUpdates: fakeStoreUpdates(store, installed: running),
                asSheet: true,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      final about = find.byKey(const ValueKey('settings-section-about'));
      Finder whatsNew() =>
          find.descendant(of: about, matching: find.text("What's new"));

      await pumpSheet();
      await tester.ensureVisible(about);
      await tester.pumpAndSettle();
      expect(whatsNew(), findsOneWidget);

      final launched = _mockLaunches();
      await tester.tap(about);
      await tester.pumpAndSettle();
      final release = find.byKey(const ValueKey('changelog'));
      expect(find.textContaining('Version 1.0.0 ('), findsOneWidget);
      for (final text in [
        "What's new in 1.0.0",
        'Tasks keeps one list across every note.',
      ]) {
        expect(
          find.descendant(of: release, matching: find.text(text)),
          findsOneWidget,
        );
      }
      await tester.ensureVisible(find.byKey(const ValueKey('changelog-page')));
      await tester.tap(find.byKey(const ValueKey('changelog-page')));
      await tester.pumpAndSettle();
      expect(
        launched.single,
        containsPair('url', 'https://kapynotes.com/changelog'),
      );

      await _back(tester);
      expect(whatsNew(), findsNothing);
      expect(store.data['whatsNewDismissed.v1'], '1.0.0');

      await pumpSheet();
      expect(whatsNew(), findsNothing, reason: 'seen stays seen');

      await runVersion('1.2.0');
      await pumpSheet();
      await tester.ensureVisible(about);
      await tester.pumpAndSettle();
      expect(whatsNew(), findsOneWidget, reason: 'a newer version is news');
    });
  }
}
