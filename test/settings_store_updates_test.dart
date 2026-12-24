import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/rates.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/data/store_updates.dart';
import 'package:kapy_notes/ui/settings_dialog.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'support/store_updates.dart';

class _Store extends LocalStore {
  _Store() : super(fileName: 'settings-store-updates-test.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;
}

final _about = find.byKey(const ValueKey('settings-section-about'));
final _release = find.byKey(const ValueKey('changelog'));
final _storeButton = find.byKey(const ValueKey('store-update-open'));
final _earlier = find.byKey(const ValueKey('earlier-versions'));

/// The dot beside About that says a new version is waiting.
final _aboutDot = find.descendant(
  of: _about,
  matching: find.byKey(const ValueKey('settings-attention-dot')),
);

/// Settings as a phone's sheet on [platform], running 1.35.4, with
/// [updates] for what its store says.
Future<void> _pump(
  WidgetTester tester,
  TargetPlatform platform,
  LocalStore store,
  StoreUpdates updates, {
  VoidCallback? onReplayIntro,
}) async {
  AppPlatform.debugTargetPlatformOverride = platform;
  addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
  PackageInfo.setMockInitialValues(
    appName: 'Kapy Notes',
    packageName: StoreUpdates.bundleId,
    version: '1.35.4',
    buildNumber: '46',
    buildSignature: '',
  );
  tester.view.physicalSize = const Size(390, 844);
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
          storeUpdates: updates,
          onReplayIntro: onReplayIntro,
          asSheet: true,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

/// The system's back, which steps a category's page out to the list.
Future<void> _back(WidgetTester tester) async {
  await tester.binding.handlePopRoute();
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

/// The store's page inside the app, which can't open here, so the button
/// goes on to the store's own app or the web.
void _noStoreInApp() {
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(StoreUpdates.channel, (_) async => null);
  addTearDown(
    () => messenger.setMockMethodCallHandler(StoreUpdates.channel, null),
  );
}

/// Every link opened from here on, each opening or not as [opens] says.
List<String> _launches(bool Function(String url) opens) {
  final launched = <String>[];
  const channel = MethodChannel('plugins.flutter.io/url_launcher');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(channel, (call) async {
    if (call.method != 'launch') return null;
    final url = (call.arguments as Map)['url'] as String;
    launched.add(url);
    return opens(url);
  });
  addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
  return launched;
}

void main() {
  testWidgets('on iOS, an update in the App Store marks the list until About '
      '& updates is opened', (tester) async {
    final store = _Store();
    final updates = fakeStoreUpdates(
      store,
      releases: aboutReleases(),
      answer: () async =>
          const StoreOffer(version: '1.35.5', released: '2026-11-25T12:00:00Z'),
    );
    await _pump(tester, TargetPlatform.iOS, store, updates);
    expect(_aboutDot, findsOneWidget);

    await _tap(tester, _about);
    for (final text in [
      'Version 1.35.4 (46)',
      'Version 1.35.5 is out',
      'Released 25 Nov 2026',
      'Swipe a note on Home to pin or archive it.',
      'Update on the App Store',
      'Earlier versions',
      'Changelog on kapynotes.com',
    ]) {
      expect(find.text(text), findsOneWidget, reason: text);
    }
    // The card says what is new in a few lines; every change is a level in.
    expect(find.text('Folders open where you left them.'), findsNothing);
    expect(find.textContaining('latest version'), findsNothing);

    // p-J-0 ends the card with the action, under what the update brings.
    expect(
      tester.getTopLeft(_storeButton).dy,
      greaterThan(
        tester
            .getTopLeft(find.text('Swipe a note on Home to pin or archive it.'))
            .dy,
      ),
    );

    await _tap(tester, _earlier);
    await _tap(tester, find.byKey(const ValueKey('release-1.35.5')));
    expect(find.text('Folders open where you left them.'), findsOneWidget);
    await _back(tester);

    await _back(tester);
    expect(_aboutDot, findsNothing);
    expect(store.data['storeUpdate.seen.v1'], '1.35.5');
  });

  testWidgets("the dot beside About points to the update's card, and the list "
      'drops it once the update has been seen', (tester) async {
    final store = _Store();
    final updates = fakeStoreUpdates(
      store,
      releases: aboutReleases(),
      answer: () async =>
          const StoreOffer(version: '1.35.5', released: '2026-11-25T12:00:00Z'),
    );
    final dot = find.byKey(const ValueKey('settings-attention-dot'));
    await _pump(tester, TargetPlatform.iOS, store, updates);
    expect(find.descendant(of: _about, matching: dot), findsOneWidget);
    // The dot stands for the words, which don't fit beside it.
    expect(
      find.descendant(of: _about, matching: find.text('Update available')),
      findsNothing,
    );

    await _tap(tester, _about);
    expect(find.descendant(of: _release, matching: dot), findsOneWidget);
    expect(updates.updateUnseen, isFalse);

    await _back(tester);
    expect(dot, findsNothing);
    await _tap(tester, _about);
    expect(find.text('Version 1.35.5 is out'), findsOneWidget);
    expect(dot, findsNothing);
  });

  testWidgets('the list follows the store: the dot goes as soon as the update '
      'is seen anywhere', (tester) async {
    final store = _Store();
    final updates = fakeStoreUpdates(
      store,
      releases: aboutReleases(),
      answer: () async => const StoreOffer(version: '1.35.5'),
    );
    await _pump(tester, TargetPlatform.iOS, store, updates);
    expect(_aboutDot, findsOneWidget);
    updates.markSeen();
    await tester.pumpAndSettle();
    expect(_aboutDot, findsNothing);
  });

  testWidgets('the App Store button opens the App Store, or its page on the '
      'web when that will not open', (tester) async {
    final store = _Store();
    final updates = fakeStoreUpdates(
      store,
      releases: aboutReleases(),
      answer: () async => const StoreOffer(version: '1.35.5'),
    );
    await _pump(tester, TargetPlatform.iOS, store, updates);
    await _tap(tester, _about);

    _noStoreInApp();
    var opens = (String url) => url.startsWith('https:');
    final launched = _launches((url) => opens(url));
    await _tap(tester, _storeButton);
    expect(launched, [
      'itms-apps://apps.apple.com/app/id6807810082',
      'https://apps.apple.com/app/id6807810082',
    ]);
    expect(find.text('Could not open the App Store'), findsNothing);

    opens = (_) => false;
    launched.clear();
    await tester.tap(_storeButton);
    await tester.pump();
    await tester.pump();
    expect(launched, hasLength(2));
    expect(find.text('Could not open the App Store'), findsOneWidget);
    await tester.pump(const Duration(seconds: 10));
    await tester.pumpAndSettle();
  });

  testWidgets('on Android, an update Google Play offers before the changelog '
      'names its build says a new version is out', (tester) async {
    final store = _Store();
    final updates = fakeStoreUpdates(
      store,
      releases: [aboutReleases().last],
      answer: () async => const StoreOffer(build: 47),
    );
    await _pump(tester, TargetPlatform.android, store, updates);
    expect(_aboutDot, findsOneWidget);

    await _tap(tester, _about);
    expect(find.text('A new version is out'), findsOneWidget);
    expect(find.text('Update on Google Play'), findsOneWidget);
    expect(find.textContaining('Swipe'), findsNothing);
    expect(find.text('Version 1.35.4 (46)'), findsOneWidget);

    _noStoreInApp();
    final launched = _launches((_) => true);
    await _tap(tester, _storeButton);
    expect(launched, ['market://details?id=com.kapybara.kapynotes']);
  });

  testWidgets('on Android, the changelog finds what Google Play is offering '
      'by its build', (tester) async {
    final store = _Store();
    final updates = fakeStoreUpdates(
      store,
      releases: aboutReleases(),
      answer: () async => const StoreOffer(build: 47),
    );
    await _pump(tester, TargetPlatform.android, store, updates);
    await _tap(tester, _about);
    expect(find.text('Version 1.35.5 is out'), findsOneWidget);
    expect(find.text('Released 25 Nov 2026'), findsOneWidget);
    expect(
      find.text('Swipe a note on Home to pin or archive it.'),
      findsOneWidget,
    );
    expect(find.text('Update on Google Play'), findsOneWidget);
  });

  testWidgets('the App Store notes stand in until the changelog has the '
      'version', (tester) async {
    final store = _Store();
    final updates = fakeStoreUpdates(
      store,
      releases: [aboutReleases().last],
      answer: () async => const StoreOffer(
        version: '1.35.5',
        notes:
            'Kapy Notes 1.35.5\n\n- Swipe a note to pin it.\n'
            '• Home puts your notes first.\n',
        released: '2026-11-25T12:00:00Z',
      ),
    );
    await _pump(tester, TargetPlatform.iOS, store, updates);
    await _tap(tester, _about);
    expect(find.text('Version 1.35.5 is out'), findsOneWidget);
    expect(find.text('Released 25 Nov 2026'), findsOneWidget);
    expect(find.text('Swipe a note to pin it.'), findsOneWidget);
    expect(find.text('Home puts your notes first.'), findsOneWidget);
    expect(find.textContaining('Kapy Notes 1.35.5'), findsNothing);
  });

  // KAP-885: Skip ends the first-run steps for good, so About plays them
  // again, on a phone as on a computer.
  testWidgets('About has Replay intro, under the versions', (tester) async {
    final store = _Store();
    final updates = fakeStoreUpdates(
      store,
      releases: aboutReleases(),
      answer: () async => const StoreOffer(version: '1.35.4'),
    );
    var replays = 0;
    await _pump(
      tester,
      TargetPlatform.android,
      store,
      updates,
      onReplayIntro: () => replays++,
    );
    await _tap(tester, _about);
    final replay = find.byKey(const ValueKey('replay-intro'));
    expect(
      find.descendant(of: replay, matching: find.text('Replay intro')),
      findsOneWidget,
    );
    expect(
      tester.getTopLeft(replay).dy,
      greaterThan(tester.getTopLeft(_earlier).dy),
    );
    await _tap(tester, replay);
    expect(replays, 1);
  });

  testWidgets('Rate Kapy Notes opens the App Store where a review is '
      'written, or its page on the web', (tester) async {
    final store = _Store();
    final updates = fakeStoreUpdates(
      store,
      releases: aboutReleases(),
      answer: () async => const StoreOffer(version: '1.35.4'),
    );
    var replays = 0;
    await _pump(
      tester,
      TargetPlatform.iOS,
      store,
      updates,
      onReplayIntro: () => replays++,
    );
    await _tap(tester, _about);
    final rate = find.byKey(const ValueKey('rate-app'));
    expect(
      find.descendant(of: rate, matching: find.text('Rate Kapy Notes')),
      findsOneWidget,
    );
    // Under the versions, and over Replay intro.
    expect(
      tester.getTopLeft(rate).dy,
      greaterThan(tester.getTopLeft(_earlier).dy),
    );
    expect(
      tester.getTopLeft(rate).dy,
      lessThan(
        tester.getTopLeft(find.byKey(const ValueKey('replay-intro'))).dy,
      ),
    );

    // A link to the store, and never the store's own request.
    final asked = <String>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(StoreUpdates.channel, (call) async {
      asked.add(call.method);
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(StoreUpdates.channel, null),
    );
    var opens = (String url) => url.startsWith('https:');
    final launched = _launches((url) => opens(url));
    await _tap(tester, rate);
    expect(launched, [
      'itms-apps://apps.apple.com/app/id6807810082?action=write-review',
      'https://apps.apple.com/app/id6807810082?action=write-review',
    ]);
    expect(asked, isEmpty);
    expect(find.text('Could not open the App Store'), findsNothing);

    opens = (_) => false;
    launched.clear();
    await tester.tap(rate);
    await tester.pump();
    await tester.pump();
    expect(launched, hasLength(2));
    expect(find.text('Could not open the App Store'), findsOneWidget);
    await tester.pump(const Duration(seconds: 10));
    await tester.pumpAndSettle();
    expect(replays, 0);
  });

  testWidgets('on Android, Rate Kapy Notes opens Google Play', (tester) async {
    final store = _Store();
    final updates = fakeStoreUpdates(
      store,
      releases: aboutReleases(),
      answer: () async => const StoreOffer(version: '1.35.4'),
    );
    await _pump(tester, TargetPlatform.android, store, updates);
    await _tap(tester, _about);
    final launched = _launches((_) => true);
    await _tap(tester, find.text('Rate Kapy Notes'));
    expect(launched, ['market://details?id=com.kapybara.kapynotes']);
  });

  testWidgets('the latest version says so, and Earlier versions opens every '
      'change', (tester) async {
    final store = _Store();
    final updates = fakeStoreUpdates(
      store,
      releases: aboutReleases(),
      answer: () async => const StoreOffer(version: '1.35.4'),
    );
    await _pump(tester, TargetPlatform.iOS, store, updates);
    expect(_aboutDot, findsNothing);

    await _tap(tester, _about);
    expect(
      find.descendant(
        of: _release,
        matching: find.text("What's new in 1.35.4"),
      ),
      findsOneWidget,
    );
    expect(
      find.text('Released 23 Nov 2026 · You have the latest version'),
      findsOneWidget,
    );
    expect(
      find.text(
        'Undo right after removing someone from a shared note takes it '
        'back, so they keep the note.',
      ),
      findsOneWidget,
    );
    expect(_storeButton, findsNothing);
    expect(find.byKey(const ValueKey('changelog-page')), findsOneWidget);

    const later = 'Tasks remember the folder they were made in.';
    expect(find.text(later), findsNothing);
    await _tap(tester, _earlier);
    final installed = find.byKey(const ValueKey('release-1.35.4'));
    expect(
      find.descendant(
        of: installed,
        matching: find.text('23 Nov 2026 · Installed'),
      ),
      findsOneWidget,
    );
    await _tap(tester, installed);
    expect(find.text(later), findsOneWidget);
    await _tap(tester, installed);
    expect(find.text(later), findsNothing);
  });

  for (final scale in [2.0, 2.35]) {
    testWidgets('an update lays out at ${scale}x text, its button words '
        'wrapping', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final store = _Store();
      final updates = fakeStoreUpdates(
        store,
        releases: aboutReleases(),
        answer: () async => const StoreOffer(version: '1.35.5'),
      );
      await _pump(tester, TargetPlatform.iOS, store, updates);
      await _tap(tester, _about);
      expect(tester.takeException(), isNull);
      expect(find.text('Update on the App Store'), findsOneWidget);
      await _tap(tester, _earlier);
      expect(tester.takeException(), isNull);
    });
  }

  for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
    testWidgets('on ${platform.name}, a store that did not answer claims '
        'neither an update nor the latest version', (tester) async {
      final store = _Store();
      final updates = fakeStoreUpdates(
        store,
        releases: aboutReleases(),
        answer: () async => throw const SocketException('offline'),
      );
      await _pump(tester, platform, store, updates);
      expect(_aboutDot, findsNothing);

      await _tap(tester, _about);
      expect(
        find.descendant(
          of: _release,
          matching: find.text("What's new in 1.35.4"),
        ),
        findsOneWidget,
      );
      expect(find.text('Released 23 Nov 2026'), findsOneWidget);
      expect(find.textContaining('latest version'), findsNothing);
      expect(_storeButton, findsNothing);
    });
  }
}
