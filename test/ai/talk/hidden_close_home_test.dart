import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/ai/talk/kapy_talk.dart';
import 'package:kapy_notes/ai/talk/talk_protocol.dart';
import 'package:kapy_notes/app.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/onboarding.dart';
import 'package:kapy_notes/data/rates.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/ui/hidden_notes_gate.dart';

import '../../app_test.dart' show pressShortcut;
import '../../fake_kapy_ai.dart';
import '../../test_fonts.dart';
import '../ai_fakes.dart';
import 'talk_fakes.dart';

/// Counts [KapyTalk.hiddenClosed], so the test goes red if HomePage stops
/// calling it when Hidden Notes lock.
class _Told extends KapyTalk {
  _Told()
    : super(
        connect: () async => throw StateError('unused'),
        audio: FakeAudio(),
        host: _Host(),
      );

  var closes = 0;

  @override
  void hiddenClosed() => closes++;
}

class _Host implements TalkHost {
  @override
  String? get lang => 'en';

  @override
  Map<String, Object?> context(String heard) => const {'notes': []};

  @override
  Future<String?> answered(String question, TalkDone done) async => null;

  @override
  Future<void> heardOnly(String answerId, String heard) async {}
}

class _OpenHiddenGate implements HiddenNotesGate {
  @override
  Future<bool> ensureConfigured(BuildContext context) async => true;

  @override
  Future<bool> isConfigured() async => true;

  @override
  Future<bool> unlock(BuildContext context) async => true;

  @override
  Future<bool> usesPin() async => false;

  @override
  Future<bool> changePin(BuildContext context) async => false;
}

void main() {
  setUpAll(loadTestFonts);

  late bool wasAvailable;
  late MemoryStore store;
  late NotesStore notes;
  late FakeKapyAi ai;
  late ShortcutPrefs shortcuts;

  setUp(() {
    wasAvailable = kapyAiAvailable;
    kapyAiAvailable = true;
    store = MemoryStore();
    notes = NotesStore(store, now: () => DateTime(2026, 11, 17, 16, 40));
    ai = FakeKapyAi();
    shortcuts = ShortcutPrefs(store);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('kapynotes/window_material'),
          (call) async => false,
        );
  });
  tearDown(() {
    kapyAiAvailable = wasAvailable;
    ai.dispose();
  });

  testWidgets('leaving Hidden Notes tells the open talk they closed', (
    tester,
  ) async {
    notes.hide(notes.create(body: 'Diary\nThe private plan').id);
    final talk = _Told();
    ai.talkShown = talk;
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    store.data[Onboarding.storeKey] = Onboarding.welcomeRevision;
    tester.view.physicalSize = const Size(1500, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await notes.load();
    final prefs = LayoutPrefs(store)..load();
    shortcuts.load();
    await tester.pumpWidget(
      KapyNotesApp(
        store: store,
        notes: notes,
        rates: RatesRepository(store),
        prefs: prefs,
        shortcuts: shortcuts,
        kapyAi: ai,
        hiddenNotesGate: _OpenHiddenGate(),
      ),
    );
    await tester.pumpAndSettle();

    final hidden = shortcuts.bindingFor(ShortcutAction.toggleHiddenFolder)!;
    await pressShortcut(tester, hidden);
    expect(talk.closes, 0, reason: 'opening Hidden Notes tells no one');

    await pressShortcut(tester, hidden);
    expect(talk.closes, 1);
    await talk.end();
  });
}
