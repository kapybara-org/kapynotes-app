import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/ai/kapy_ai_store.dart';
import 'package:kapy_notes/ai/talk/talk_protocol.dart';
import 'package:kapy_notes/audio/in_app_sound.dart';
import 'package:kapy_notes/audio/mp4_duration.dart';
import 'package:kapy_notes/audio/voice_player.dart';
import 'package:kapy_notes/audio/voice_preview.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/rates.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/ui/settings/talk_voice_cards.dart';
import 'package:kapy_notes/ui/settings_dialog.dart';
import 'package:kapy_notes/ui/settings_search.dart';
import 'package:material_ui/material_ui.dart';

import '../ai/ai_fakes.dart';
import '../audio/voice_player_test.dart' show FakeBackend;
import '../fake_kapy_ai.dart';

class _Ai extends FakeKapyAi {
  _Ai() : super(pro: true);

  final store = KapyAiStore(MemoryStore());

  @override
  String get talkVoice => store.talkVoice;

  @override
  set talkVoice(String value) {
    store.talkVoice = value;
    notifyListeners();
  }

  @override
  bool inCall = false;

  void call(bool on) {
    inCall = on;
    notifyListeners();
  }
}

class _Clip extends FakeBackend implements JustAudioBackend {
  Completer<Duration?>? loading;

  @override
  Future<Duration?> loadAsset(String asset) async {
    loaded.add(asset);
    if (failLoad) throw StateError('Could not open');
    return loading?.future;
  }
}

void main() {
  final names = talkVoices.keys.toList();
  Finder card(int index) =>
      find.byKey(ValueKey('kapy-ai-voice-${names[index]}'));
  late _Ai ai;
  late List<_Clip> clips;

  setUp(() {
    ai = _Ai();
    clips = [];
  });

  Future<void> show(
    WidgetTester tester, {
    VoicePlayer? notes,
    _Clip Function()? make,
    double scale = 1,
  }) async {
    AppPlatform.debugTargetPlatformOverride = defaultTargetPlatform;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    await tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.light(),
        home: Scaffold(
          body: MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(scale)),
            child: SingleChildScrollView(
              child: ListenableBuilder(
                listenable: ai,
                builder: (_, _) => TalkVoiceCards(
                  ai: ai,
                  notes: notes,
                  language: 'hi',
                  createPlayer: () {
                    final clip = make?.call() ?? _Clip();
                    clips.add(clip);
                    return clip;
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> tap(WidgetTester tester, int index) async {
    await tester.tap(card(index));
    await tester.pump();
  }

  test('a retired voice falls back to the first, a new choice persists', () {
    final store = MemoryStore()..putNow('kapyAi.v1', {'talkVoice': 'Retired'});
    final ai = KapyAiStore(store);
    expect(ai.talkVoice, names.first);
    ai.talkVoice = names.last;
    ai.talkVoice = 'Retired';
    expect(KapyAiStore(store).talkVoice, names.last);
  });

  test('the spoken language wins, then the device, then English', () {
    expect(voicePreviewAsset('Test', 'pt', 'hi'), endsWith('/test-pt.m4a'));
    expect(voicePreviewAsset('Test', null, 'es'), endsWith('/test-es.m4a'));
    expect(voicePreviewAsset('Test', 'ja', 'fr'), endsWith('/test-fr.m4a'));
    expect(voicePreviewAsset('Test', 'nl', 'it'), endsWith('/test-en.m4a'));
  });

  test('all five voices ship with six playable previews', () async {
    expect(names, hasLength(5));
    expect(previewLanguages, {'en', 'hi', 'es', 'fr', 'de', 'pt'});
    for (final name in names) {
      for (final code in previewLanguages) {
        final asset = voicePreviewAsset(name, code, 'en');
        final data = await rootBundle.load(asset);
        expect(
          mp4DurationMs(Uint8List.sublistView(data)),
          greaterThan(0),
          reason: asset,
        );
      }
    }
  });

  testWidgets(
    'the cards are inline above sensitivity and searchable by name or voice',
    (tester) async {
      final available = kapyAiAvailable;
      kapyAiAvailable = true;
      addTearDown(() => kapyAiAvailable = available);
      final store = MemoryStore();
      final notes = NotesStore(store);
      await notes.load();
      late SettingsIndex index;
      Widget settings({ValueChanged<SettingsIndex>? lend}) => MaterialApp(
        theme: KapyTheme.dark(),
        home: Scaffold(
          body: SettingsDialog(
            key: ValueKey(lend == null),
            layoutPrefs: LayoutPrefs(store)..load(),
            shortcuts: ShortcutPrefs(store)..load(),
            rates: RatesRepository(store),
            notes: notes,
            kapyAi: ai,
            section: SettingsSection.kapyAi,
            onIndex: lend,
          ),
        ),
      );
      await tester.pumpWidget(settings(lend: (value) => index = value));
      for (final query in ['voice', ...names]) {
        expect(
          searchSettings(index(), query).map((entry) => entry.target),
          contains('kapy-ai-voice'),
        );
      }
      await tester.pumpWidget(settings());
      await tester.pumpAndSettle();
      for (final entry in talkVoices.entries) {
        expect(find.text(entry.key), findsOneWidget);
        expect(find.text(entry.value), findsOneWidget);
      }
      expect(
        tester.getBottomLeft(card(names.length - 1)).dy,
        lessThan(tester.getTopLeft(find.text('Mic sensitivity')).dy),
      );
    },
  );

  testWidgets(
    'tap chooses and plays, tapping again stops, switching and completion leave one choice',
    (tester) async {
      await show(tester);
      expect(clips, isEmpty);
      await tap(tester, 1);
      expect(ai.talkVoice, names[1]);
      expect(clips.single.loaded, [voicePreviewAsset(names[1], 'hi', 'en')]);
      expect(clips.single.plays, 1);
      expect(
        tester.getSemantics(card(1)),
        matchesSemantics(
          isButton: true,
          isSelected: true,
          hasSelectedState: true,
          hasTapAction: true,
          label: '${names[1]}, ${talkVoices[names[1]]}',
          value: 'Playing',
          hint: 'Stop preview',
        ),
      );
      await tap(tester, 1);
      expect(clips.single.disposals, 1);
      expect(ai.talkVoice, names[1]);
      await tap(tester, 1);
      await tap(tester, 2);
      expect(clips[1].disposals, 1);
      expect(clips.last.plays, 1);
      clips.last.completionController.add(null);
      await tester.pumpAndSettle();
      expect(clips.last.disposals, 1);
      expect(ai.talkVoice, names[2]);
      expect(tester.getSemantics(card(2)).hint, 'Play preview');
    },
  );

  testWidgets(
    'a late load cannot restart over a different choice or after leaving',
    (tester) async {
      final pending = Completer<Duration?>();
      await show(
        tester,
        make: () => _Clip()..loading = clips.isEmpty ? pending : null,
      );
      await tap(tester, 0);
      await tap(tester, 1);
      pending.complete(const Duration(seconds: 4));
      await tester.pump();
      expect(clips.first.plays, 0);
      expect(clips.last.plays, 1);
      await tester.pumpWidget(const SizedBox());
      expect(clips.last.disposals, 1);
      expect(inAppSound.playing.value, isFalse);
    },
  );

  testWidgets('backgrounding stops playback; returning never starts it', (
    tester,
  ) async {
    await show(tester);
    await tap(tester, 0);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(clips.single.disposals, 1);
    expect(tester.getSemantics(card(0)).hint, 'Play preview');
  });

  testWidgets(
    'opening another page stops a preview even when Settings stays mounted',
    (tester) async {
      await show(tester);
      await tap(tester, 0);
      final navigator = Navigator.of(tester.element(card(0)));
      unawaited(
        navigator.push<void>(
          MaterialPageRoute(builder: (_) => const Scaffold()),
        ),
      );
      await tester.pumpAndSettle();
      expect(clips.single.disposals, 1);
      navigator.pop();
      await tester.pumpAndSettle();
      expect(tester.getSemantics(card(0)).hint, 'Play preview');
      expect(clips.single.plays, 1);
    },
  );

  testWidgets(
    'preview pauses a playing note; a call stops it and allows only a silent choice',
    (tester) async {
      final note = FakeBackend();
      final notes = VoicePlayer(
        files: (_) async => File('note'),
        backend: note,
      );
      await notes.play('note');
      await show(tester, notes: notes);
      await tap(tester, 1);
      expect(note.pauses, 1);
      ai.call(true);
      await tester.pump();
      expect(clips.single.disposals, 1);
      await tap(tester, names.length - 1);
      expect(ai.talkVoice, names.last);
      expect(clips, hasLength(1));
      expect(find.textContaining('For your next call'), findsOneWidget);
      ai.call(false);
      await tester.pump();
      expect(inAppSound.playing.value, isFalse);
      notes.dispose();
    },
  );

  testWidgets('load failure keeps the choice and permits another preview', (
    tester,
  ) async {
    await show(tester, make: () => _Clip()..failLoad = clips.isEmpty);
    await tap(tester, 1);
    expect(ai.talkVoice, names[1]);
    expect(clips.single.disposals, 1);
    expect(find.textContaining('Couldn’t play the preview'), findsOneWidget);
    expect(tester.getSemantics(card(1)).hint, 'Play preview');
    await tap(tester, 1);
    expect(clips.last.plays, 1);
    expect(find.textContaining('Couldn’t play the preview'), findsNothing);
    await tap(tester, 1);
  });

  testWidgets('an audio interruption ends the preview but not the choice', (
    tester,
  ) async {
    await show(tester);
    await tap(tester, 2);
    clips.single.aloudController.add(false);
    await tester.pumpAndSettle();
    expect(ai.talkVoice, names[2]);
    expect(clips.single.disposals, 1);
    expect(inAppSound.playing.value, isFalse);
    expect(tester.getSemantics(card(2)).hint, 'Play preview');
  });

  testWidgets(
    'scroll to the last card and hear the full longest preview after a slow load',
    (tester) async {
      tester.view.physicalSize = const Size(320, 340);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final pending = Completer<Duration?>();
      await show(tester, make: () => _Clip()..loading = pending);
      final last = names.length - 1;
      expect(tester.getTopLeft(card(last)).dy, greaterThan(300));
      await tester.ensureVisible(card(last));
      await tap(tester, last);
      await tester.pump(const Duration(seconds: 3));
      const length = Duration(milliseconds: 8100);
      pending.complete(length);
      await tester.pump();
      await tester.pump(length);
      expect(clips.single.plays, 1);
      expect(clips.single.disposals, 0);
      expect(tester.getSemantics(card(last)).value, 'Playing');
      clips.single.completionController.add(null);
      await tester.pumpAndSettle();
      expect(clips.single.disposals, 1);
      expect(ai.talkVoice, names.last);
    },
  );

  testWidgets('Tab and Return choose a voice at large text sizes', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await show(tester, scale: 2);
    for (var i = 0; i < 2; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(ai.talkVoice, names[1]);
    expect(clips.single.plays, 1);
    await tester.pumpWidget(const SizedBox());
  }, variant: TargetPlatformVariant.desktop());
}
