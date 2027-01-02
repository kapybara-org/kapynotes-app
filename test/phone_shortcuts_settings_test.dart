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
import 'package:kapy_notes/data/voice_prefs.dart';
import 'package:kapy_notes/ui/settings_dialog.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';

/// The phone Shortcuts page, and the lookup that keeps a desktop request
/// for Shortcuts on the keyboard page. The two sections share a name.

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'phone-shortcuts-settings-test.json') {
    data[Onboarding.storeKey] = Onboarding.welcomeRevision;
  }

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;
}

Future<void> _open(
  WidgetTester tester, {
  required TargetPlatform platform,
  required Size size,
  int? appleVersion,
  String? iphoneMachine,
  SettingsSection? section,
}) async {
  AppPlatform.debugTargetPlatformOverride = platform;
  AppPlatform.debugAppleVersionOverride = appleVersion;
  AppPlatform.debugIphoneMachineOverride = iphoneMachine;
  addTearDown(() {
    AppPlatform.debugTargetPlatformOverride = null;
    AppPlatform.debugAppleVersionOverride = null;
    AppPlatform.debugIphoneMachineOverride = null;
  });
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  // The page hides Back Tap from the screen, not the window.
  tester.view.display.size = size;
  tester.view.display.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  addTearDown(tester.view.display.reset);

  final store = _MemoryStore();
  final notes = NotesStore(store);
  await notes.load();
  await tester.pumpWidget(
    MaterialApp(
      theme: KapyTheme.dark(),
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showSettings(
              context,
              layoutPrefs: LayoutPrefs(store),
              shortcuts: ShortcutPrefs(store)..load(),
              rates: RatesRepository(store),
              notes: notes,
              voicePrefs: VoicePrefs(store)..load(),
              updates: UpdateChecker(
                store,
                client: MockClient(
                  (_) async => throw StateError('no network here'),
                ),
                packageInfo: PackageInfo(
                  appName: 'Kapy Notes',
                  packageName: 'com.kapybara.kapynotes',
                  version: '1.0.0',
                  buildNumber: '1',
                ),
              ),
              section: section,
            ),
            child: const Text('open'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

Future<void> _scrollTo(WidgetTester tester, Finder target) async {
  await tester.scrollUntilVisible(
    target,
    80,
    scrollable: find.byType(Scrollable).last,
  );
  await tester.pumpAndSettle();
}

void main() {
  const phone = Size(390, 844);
  const tablet = Size(1024, 768);

  test('Shortcuts means the page this device lists', () {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    expect(settingsSectionNamed('Shortcuts'), SettingsSection.phoneShortcuts);
    expect(settingsSectionNamed('Notes'), SettingsSection.notes);
    expect(settingsSectionNamed('Nowhere'), isNull);

    AppPlatform.debugTargetPlatformOverride = TargetPlatform.android;
    expect(settingsSectionNamed('Shortcuts'), SettingsSection.phoneShortcuts);

    AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
    expect(settingsSectionNamed('Shortcuts'), SettingsSection.shortcuts);
  });

  testWidgets('an iPhone of unknown version shows the steps, the phrase, '
      'and never the address', (tester) async {
    await _open(
      tester,
      platform: TargetPlatform.iOS,
      size: phone,
      section: SettingsSection.phoneShortcuts,
    );

    expect(find.text('Call Kapy'), findsOneWidget);
    expect(find.text('Starts a call'), findsOneWidget);
    expect(find.text('New note'), findsOneWidget);
    expect(find.text('Opens a blank note'), findsOneWidget);
    expect(find.text('Starts recording in a new note'), findsOneWidget);
    expect(find.text('Opens the camera in a new note'), findsOneWidget);
    expect(find.text('Double tap the back'), findsOneWidget);
    expect(find.text('What to say'), findsOneWidget);
    expect(find.text('Talk to Kapy Notes'), findsOneWidget);
    expect(find.text('Talk to Kapy'), findsNothing);
    expect(find.textContaining('Start a call with Kapy Notes'), findsOneWidget);
    expect(find.text('On iPhones with an Action button'), findsOneWidget);
    expect(find.textContaining('shortcuts://'), findsNothing);
    expect(find.textContaining('This page cannot set'), findsNothing);
    expect(find.textContaining('Scroll down and tap Back Tap'), findsOneWidget);
    expect(find.textContaining('scroll down to Shortcuts'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('phone-shortcut-drawing-backTap')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('iOS 15 does not walk through Back Tap as if it were there', (
    tester,
  ) async {
    await _open(
      tester,
      platform: TargetPlatform.iOS,
      size: phone,
      appleVersion: 15,
      section: SettingsSection.phoneShortcuts,
    );

    expect(find.text('Call Kapy'), findsOneWidget);
    expect(find.text('Double tap the back'), findsNothing);
    expect(find.text('What to say'), findsNothing);
    expect(find.text('Action button'), findsNothing);
    expect(
      find.textContaining('once this iPhone is on iOS 16'),
      findsOneWidget,
    );
  });

  testWidgets(
    'an iPhone we cannot name says the Action button is not on every one',
    (tester) async {
      await _open(
        tester,
        platform: TargetPlatform.iOS,
        size: phone,
        appleVersion: 18,
        iphoneMachine: 'iPhone18,1',
        section: SettingsSection.phoneShortcuts,
      );

      await _scrollTo(tester, find.text('Action button'));
      expect(find.text('On iPhones with an Action button'), findsOneWidget);
      expect(find.textContaining('Swipe to Shortcut'), findsOneWidget);
      expect(find.textContaining('This page cannot set'), findsNothing);
      expect(find.text('Double tap the back'), findsOneWidget);
    },
  );

  testWidgets('a known Action button shows the steps, even on iOS 17', (
    tester,
  ) async {
    await _open(
      tester,
      platform: TargetPlatform.iOS,
      size: phone,
      appleVersion: 17,
      iphoneMachine: 'iPhone16,1',
      section: SettingsSection.phoneShortcuts,
    );

    await _scrollTo(tester, find.text('Choose a shortcut'));
    expect(find.text('On iPhones with an Action button'), findsNothing);
    expect(find.textContaining('Swipe to Shortcut'), findsOneWidget);
    expect(find.text('Double tap the back'), findsOneWidget);
  });

  testWidgets('an iPhone 15 has no Action button section', (tester) async {
    await _open(
      tester,
      platform: TargetPlatform.iOS,
      size: phone,
      appleVersion: 18,
      iphoneMachine: 'iPhone15,4',
      section: SettingsSection.phoneShortcuts,
    );

    expect(find.text('Action button'), findsNothing);
    expect(find.text('Double tap the back'), findsOneWidget);
  });

  testWidgets('a simulator, which names no iPhone, does not hide the button', (
    tester,
  ) async {
    await _open(
      tester,
      platform: TargetPlatform.iOS,
      size: phone,
      appleVersion: 18,
      iphoneMachine: 'arm64',
      section: SettingsSection.phoneShortcuts,
    );

    expect(find.text('On iPhones with an Action button'), findsOneWidget);
  });

  testWidgets('an iPad shows Siri only', (tester) async {
    await _open(
      tester,
      platform: TargetPlatform.iOS,
      size: tablet,
      appleVersion: 18,
      section: SettingsSection.phoneShortcuts,
    );

    expect(find.text('What to say'), findsOneWidget);
    expect(find.text('Double tap the back'), findsNothing);
    expect(find.text('Action button'), findsNothing);
    expect(find.text('Touch and hold the icon'), findsNothing);
  });

  testWidgets('Android shows the icon menu and the tiles, and says some '
      'home screens drop one', (tester) async {
    await _open(
      tester,
      platform: TargetPlatform.android,
      size: phone,
      section: SettingsSection.phoneShortcuts,
    );

    expect(find.text('Touch and hold the icon'), findsOneWidget);
    expect(find.text('Touch and hold, then lift your finger'), findsOneWidget);
    expect(find.text('Tiles'), findsOneWidget);
    expect(find.text('Swipe down twice, then add one'), findsOneWidget);
    expect(find.textContaining('swipe down twice'), findsOneWidget);
    expect(find.textContaining('Android 13'), findsOneWidget);
    expect(find.textContaining('Some home screens show four'), findsOneWidget);
    expect(find.text('Double tap the back'), findsNothing);
    expect(find.text('What to say'), findsNothing);
    expect(
      find.byKey(const ValueKey('phone-shortcut-drawing-tiles')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('a computer does not list the phone page', (tester) async {
    await _open(
      tester,
      platform: TargetPlatform.macOS,
      size: const Size(1100, 800),
    );

    expect(
      find.byKey(const ValueKey('settings-section-phoneShortcuts')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('settings-section-shortcuts')),
      findsOneWidget,
    );
  });

  testWidgets('Open starts a new shortcut, and a failure says so without '
      'the address', (tester) async {
    final launched = <String>[];
    const channel = MethodChannel('plugins.flutter.io/url_launcher');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method != 'launch') return true;
      launched.add((call.arguments as Map)['url'] as String);
      return launched.length == 1;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    await _open(
      tester,
      platform: TargetPlatform.iOS,
      size: phone,
      section: SettingsSection.phoneShortcuts,
    );
    final button = find.byKey(
      const ValueKey('phone-shortcut-open-shortcuts-button'),
    );
    await _scrollTo(tester, button);
    await tester.tap(button);
    await tester.pumpAndSettle();

    expect(launched, ['shortcuts://create-shortcut']);
    expect(find.textContaining('shortcuts://'), findsNothing);
    expect(find.text('Could not open Shortcuts'), findsNothing);

    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(find.text('Could not open Shortcuts'), findsOneWidget);
    expect(find.textContaining('shortcuts://'), findsNothing);
  });

  testWidgets('the page fits the smallest iPhone', (tester) async {
    await _open(
      tester,
      platform: TargetPlatform.iOS,
      size: const Size(320, 568),
      appleVersion: 18,
      section: SettingsSection.phoneShortcuts,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('the page fits the smallest Android phone', (tester) async {
    await _open(
      tester,
      platform: TargetPlatform.android,
      size: const Size(320, 568),
      section: SettingsSection.phoneShortcuts,
    );
    expect(tester.takeException(), isNull);
  });
}
