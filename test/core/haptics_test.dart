import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/haptics.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/local_store.dart';

import '../support/haptics.dart';

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'haptics-test.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;

  @override
  void putNow(String key, Object? value) => data[key] = value;
}

/// Each name, and what an iPhone and an Android phone play for it.
final _feels = <String, (void Function(), String, String)>{
  'ticked': (Haptics.ticked, Felt.light, Felt.light),
  'unticked': (Haptics.unticked, Felt.selection, Felt.selection),
  'swipePassed': (Haptics.swipePassed, Felt.light, Felt.light),
  'held': (Haptics.held, Felt.medium, Felt.longPress),
  'pickedUp': (Haptics.pickedUp, Felt.medium, Felt.longPress),
  'movedOver': (Haptics.movedOver, Felt.selection, Felt.selection),
  'dropped': (Haptics.dropped, Felt.light, Felt.light),
  'stepped': (Haptics.stepped, Felt.selection, Felt.selection),
  'reachedEnd': (Haptics.reachedEnd, Felt.medium, Felt.medium),
  'switched': (Haptics.switched, Felt.light, Felt.light),
  'answerStarted': (Haptics.answerStarted, Felt.light, Felt.light),
  'succeeded': (Haptics.succeeded, Felt.success, Felt.success),
  'failed': (Haptics.failed, Felt.error, Felt.error),
};

Future<void> _settle() => Future<void>.delayed(Duration.zero);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    AppPlatform.debugTargetPlatformOverride = null;
    Haptics.on = true;
  });

  for (final MapEntry(key: name, value: (play, iPhone, android))
      in _feels.entries) {
    test('$name plays $iPhone once on an iPhone', () async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
      final played = listenForHaptics();
      play();
      await _settle();
      expect(played, [iPhone]);
    });

    test('$name plays $android once on Android', () async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.android;
      final played = listenForHaptics(busy: false);
      play();
      await _settle();
      expect(played, [android]);
    });

    test('$name plays nothing with the switch off', () async {
      for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
        AppPlatform.debugTargetPlatformOverride = platform;
        final played = listenForHaptics(busy: false);
        Haptics.on = false;
        play();
        await _settle();
        expect(played, isEmpty, reason: '$platform');
      }
    });

    test(
      '$name plays nothing on Android during a call or a recording',
      () async {
        AppPlatform.debugTargetPlatformOverride = TargetPlatform.android;
        final played = listenForHaptics(busy: true);
        play();
        await _settle();
        expect(played, isEmpty);
      },
    );

    test('$name plays no phone haptic on Windows, Linux or a Mac', () async {
      for (final platform in [
        TargetPlatform.windows,
        TargetPlatform.linux,
        TargetPlatform.macOS,
      ]) {
        AppPlatform.debugTargetPlatformOverride = platform;
        final played = listenForHaptics();
        play();
        await _settle();
        expect(played, isEmpty, reason: '$platform');
      }
    });
  }

  group("the Mac's trackpad", () {
    List<String> listenOnMac() {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
      final aligned = <String>[];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const channel = MethodChannel('kapynotes/haptics');
      messenger.setMockMethodCallHandler(channel, (call) async {
        aligned.add(call.method);
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      return aligned;
    }

    test('aligns once each time a carried thing reaches a new place', () async {
      final played = listenForHaptics();
      final aligned = listenOnMac();
      Haptics.movedOver();
      await _settle();
      expect(aligned, ['align']);
      expect(played, isEmpty);
    });

    test('plays nothing else: no ticks, holds, drops or outcomes', () async {
      final aligned = listenOnMac();
      for (final MapEntry(key: name, value: (play, _, _)) in _feels.entries) {
        if (name == 'movedOver') continue;
        play();
      }
      await _settle();
      expect(aligned, isEmpty);
    });

    test('plays nothing with the switch off', () async {
      final aligned = listenOnMac();
      Haptics.on = false;
      Haptics.movedOver();
      await _settle();
      expect(aligned, isEmpty);
    });
  });

  test(
    'Android still plays where nothing says whether the audio is busy',
    () async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.android;
      final played = listenForHaptics();
      Haptics.ticked();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(played, [Felt.light]);
    },
  );

  test(
    "Kapy AI's first words play nothing with the app behind others",
    () async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
      final binding = TestWidgetsFlutterBinding.instance;
      final played = listenForHaptics();
      binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      addTearDown(() {
        binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      });
      Haptics.answerStarted();
      await _settle();
      expect(played, isEmpty);
      Haptics.ticked();
      await _settle();
      expect(played, [Felt.light], reason: 'only the answer waits for the app');
    },
  );

  group("Settings' switch", () {
    test('is on until turned off, and the haptics follow it', () {
      final store = _MemoryStore();
      final prefs = LayoutPrefs(store)..load();
      expect(prefs.haptics, isTrue);
      expect(Haptics.on, isTrue);
      prefs.haptics = false;
      expect(Haptics.on, isFalse);
      expect(store.data['haptics.v1'], isFalse);
    });

    test('stays off once turned off', () {
      final store = _MemoryStore()..data['haptics.v1'] = false;
      final prefs = LayoutPrefs(store)..load();
      expect(prefs.haptics, isFalse);
      expect(Haptics.on, isFalse);
    });
  });
}
