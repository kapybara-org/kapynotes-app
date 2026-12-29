import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/audio/dictation.dart';
import 'package:kapy_notes/audio/microphone_settings.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/note_attachment.dart';
import 'package:kapy_notes/speech/live_translation.dart';
import 'package:kapy_notes/speech/local_model_store.dart';
import 'package:kapy_notes/speech/local_models.dart';
import 'package:kapy_notes/speech/transcriber.dart';
import 'package:kapy_notes/ui/busy_pie.dart';
import 'package:kapy_notes/ui/dictation_button.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_panel.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ask_bar.dart';
import 'package:kapy_notes/ui/voice_note_ask.dart';
import 'package:material_ui/material_ui.dart';

import 'audio/dictation_test.dart'
    show FakeLive, FakeMicrophone, FakeTranscriber;
import 'fake_kapy_ai.dart';
import 'test_fonts.dart';
import 'support/frames.dart';

final _mic = find.byKey(const ValueKey('dictation-mic'));

/// Runs [action], then lets dictation's real microphone and file work go on,
/// a frame at a time, until [done]: a busy runner takes longer than any fixed
/// wait would allow.
Future<void> _settle(
  WidgetTester tester,
  bool Function() done, {
  Future<void> Function()? action,
}) async {
  if (action != null) await tester.runAsync(action);
  for (var wait = 0; wait < 250 && !done(); wait++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump();
  }
  await tester.pump();
}

void main() {
  setUpAll(loadTestFonts);

  group('DictationInsertion', () {
    TextEditingController field(String text, int caret, [int? end]) =>
        TextEditingController.fromValue(
          TextEditingValue(
            text: text,
            selection: TextSelection(
              baseOffset: caret,
              extentOffset: end ?? caret,
            ),
          ),
        );

    test('goes at the caret, with a space either side where needed', () {
      final words = field('What isabout', 7);
      DictationInsertion(words).write('on my list');
      expect(words.text, 'What is on my list about');
      expect(words.selection.baseOffset, 'What is on my list '.length);
    });

    test('replaces what is selected', () {
      final words = field('Ask about Monday please', 10, 16);
      DictationInsertion(words).write('Tuesday');
      expect(words.text, 'Ask about Tuesday please');
    });

    test('goes at the end of a field that was never touched', () {
      final words = TextEditingController(text: 'Hello');
      DictationInsertion(words).write('there');
      expect(words.text, 'Hello there');
    });

    test('live words replace only what they wrote before', () {
      final words = field('Remind me ', 10);
      final insertion = DictationInsertion(words);
      insertion.write('to');
      insertion.write('to call');
      insertion.write('to call Rahul.');
      expect(words.text, 'Remind me to call Rahul.');
    });

    test('words the person edits while listening are kept', () {
      final words = field('', 0);
      final insertion = DictationInsertion(words);
      insertion.write('call Rahul');
      words.value = const TextEditingValue(
        text: 'Call Rahul,',
        selection: TextSelection.collapsed(offset: 11),
      );
      insertion.write('call Rahul tomorrow at nine');
      expect(words.text, 'Call Rahul, tomorrow at nine');
    });

    test('never takes a field past its limit', () {
      final words = field('12345', 5);
      DictationInsertion(words, maxLength: 9).write('abcdefgh');
      expect(words.text, '12345 abc');
    });
  });

  group('In each composer', () {
    late Directory temp;
    late FakeMicrophone microphone;
    late FakeTranscriber device;

    setUp(() async {
      temp = await Directory.systemTemp.createTemp('dictation-ui');
      microphone = FakeMicrophone();
      device = FakeTranscriber('device');
    });

    tearDown(() async {
      AppPlatform.debugTargetPlatformOverride = null;
      await temp.delete(recursive: true);
    });

    DictationController make({
      LiveTranslationEngine? live,
      LocalModelStore? models,
    }) => DictationController(
      recorder: () => microphone,
      live: live,
      device: device,
      tempDirectory: temp,
      models: models,
    );

    Future<void> desktop(WidgetTester tester) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      tester.view
        ..physicalSize = const Size(900, 700)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
    }

    Future<(FakeKapyAi, KapyAiPanelController, List<String>)> panel(
      WidgetTester tester,
      DictationController dictation, {
      double width = 380,
      FakeKapyAi? kapyAi,
    }) async {
      final ai = kapyAi ?? FakeKapyAi(pro: true);
      final controller = KapyAiPanelController()..open();
      addTearDown(controller.dispose);
      final closed = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          theme: KapyTheme.light(),
          home: Scaffold(
            body: Align(
              alignment: Alignment.bottomRight,
              child: SizedBox(
                width: width,
                height: 600,
                child: KapyAiPanel(
                  kapyAi: ai,
                  controller: controller,
                  noteOf: (id) => (title: 'Note $id', archived: false),
                  onOpenNote: (_) {},
                  onManageAccounts: () {},
                  onClose: () => closed.add('closed'),
                  dictation: dictation,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      return (ai, controller, closed);
    }

    testWidgets(
      'the panel: live words go into the question, Esc stops, nothing is sent',
      (tester) async {
        await desktop(tester);
        final live = FakeLive();
        final dictation = make(live: live);
        addTearDown(dictation.dispose);
        final (ai, controller, closed) = await panel(tester, dictation);
        await tester.tap(find.byKey(const ValueKey('kapy-ai-field')));
        await tester.pump();
        controller.composer.value = const TextEditingValue(
          text: 'Remind me ',
          selection: TextSelection.collapsed(offset: 10),
        );
        await tester.pump();

        await _settle(
          tester,
          () => dictation.phase == DictationPhase.listening,
          action: () => tester.tap(_mic),
        );
        expect(dictation.phase, DictationPhase.listening);
        expect(find.byKey(const ValueKey('dictation-stop')), findsOneWidget);

        live.phraseEvents.add(const LivePhrase(id: 0, heard: 'to call Rahul'));
        await tester.runAsync(pumpEventQueue);
        await tester.pump();
        expect(controller.composer.text, 'Remind me to call Rahul');

        await _settle(
          tester,
          () => dictation.phase == DictationPhase.idle,
          action: () => tester.sendKeyEvent(LogicalKeyboardKey.escape),
        );
        expect(dictation.phase, DictationPhase.idle);
        expect(closed, isEmpty);
        expect(controller.composer.text, 'Remind me to call Rahul');
        expect(ai.calls.where((call) => call.startsWith('ask')), isEmpty);
        debugDefaultTargetPlatformOverride = null;
      },
    );

    testWidgets('while it writes the words out, the pie asks for a frame a '
        'step, not one every refresh', (tester) async {
      await desktop(tester);
      final dictation = make();
      addTearDown(dictation.dispose);
      await panel(tester, dictation);
      await _settle(
        tester,
        () => dictation.phase == DictationPhase.listening,
        action: () => tester.tap(_mic),
      );
      final writing = Completer<void>();
      device.hold = writing.future;
      await tester.runAsync(() async {
        await tester.tap(_mic);
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      await tester.pump(const Duration(milliseconds: 400));
      expect(dictation.phase, DictationPhase.working);

      // Once the button has changed to it, the pie alone moves.
      await tester.pump(const Duration(seconds: 1));
      expect(await framesAskedForInASecond(tester), lessThanOrEqualTo(6));
      expect(dictation.phase, DictationPhase.working);
      expect(find.byType(BusyPie), findsOneWidget);
      writing.complete();
      await _settle(tester, () => dictation.phase == DictationPhase.idle);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('the panel: without live words, the words come once it stops', (
      tester,
    ) async {
      await desktop(tester);
      final dictation = make();
      addTearDown(dictation.dispose);
      final (ai, controller, _) = await panel(tester, dictation);
      await _settle(
        tester,
        () => dictation.phase == DictationPhase.listening,
        action: () => tester.tap(_mic),
      );
      expect(dictation.phase, DictationPhase.listening);
      expect(find.byKey(const ValueKey('dictation-listening')), findsNothing);
      await _settle(
        tester,
        () =>
            dictation.phase == DictationPhase.idle &&
            controller.composer.text.isNotEmpty,
        action: () => tester.tap(_mic),
      );
      expect(controller.composer.text, 'what is on my list today');
      expect(ai.calls.where((call) => call.startsWith('ask')), isEmpty);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('the mic keeps its room beside the paperclip, the credits '
        'and Send, down to 320 px; the cost shows only where it fits whole', (
      tester,
    ) async {
      await desktop(tester);
      final dictation = make();
      addTearDown(dictation.dispose);
      final cost = find.byKey(const ValueKey('kapy-ai-credits'));
      final ring = find.byKey(const ValueKey('kapy-ai-credits-ring'));
      final send = find.byKey(const ValueKey('kapy-ai-send'));
      for (final width in [400.0, kapyAiPanelWidth, 320.0]) {
        await panel(
          tester,
          dictation,
          width: width,
          kapyAi: FakeKapyAi(
            pro: true,
            usage: CloudUsage(
              remaining: 412,
              limit: 500,
              resetsAt: DateTime(2026, 12),
            ),
          )..set(model: KapyModel.cloud),
        );
        expect(tester.takeException(), isNull);
        expect(find.byKey(const ValueKey('kapy-ai-attach')), findsOneWidget);
        expect(ring, findsOneWidget);
        if (width == 400) {
          expect(tester.widget<Text>(cost).data, 'From 1 credit');
        } else {
          expect(cost, findsNothing);
        }
        final mic = tester.getRect(_mic);
        expect(tester.getRect(ring).right, lessThanOrEqualTo(mic.left));
        expect(tester.getRect(send).left - mic.right, greaterThanOrEqualTo(8));
      }
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('a refused microphone says so, with the way to fix it', (
      tester,
    ) async {
      await desktop(tester);
      microphone.permission = false;
      final dictation = make();
      addTearDown(dictation.dispose);
      await panel(tester, dictation);
      final refused = find.text('Kapy Notes can’t use the microphone');
      await _settle(
        tester,
        () => refused.evaluate().isNotEmpty,
        action: () => tester.tap(_mic),
      );
      expect(refused, findsOneWidget);
      expect(find.text('Open Settings'), findsOneWidget);
      final card = tester.getRect(
        find.byKey(const ValueKey('dictation-microphone-denied')),
      );
      final field = tester.getRect(find.byKey(const ValueKey('kapy-ai-field')));
      expect(card.bottom, lessThan(field.top));
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('the snap says where its microphone is turned on', (
      tester,
    ) async {
      await desktop(tester);
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.linux;
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      AppPlatform.debugIsSnapOverride = true;
      addTearDown(() => AppPlatform.debugIsSnapOverride = null);
      microphone.permission = false;
      final dictation = make();
      addTearDown(dictation.dispose);
      await panel(tester, dictation);
      final refused = find.text('Kapy Notes can’t use the microphone');
      await _settle(
        tester,
        () => refused.evaluate().isNotEmpty,
        action: () => tester.tap(_mic),
      );
      expect(refused, findsOneWidget);
      expect(find.text(snapMicrophoneOff), findsOneWidget);
      expect(find.text('Open Settings'), findsNothing);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('no speech to text yet offers the one-time download', (
      tester,
    ) async {
      await desktop(tester);
      device.state = TranscriberReadiness.needsDownload;
      final models = LocalModelStore(catalogue: localSpeechModels);
      addTearDown(models.dispose);
      final dictation = make(models: models);
      addTearDown(dictation.dispose);
      await panel(tester, dictation);
      final offer = find.text(
        'To type with your voice on this Mac, download the speech model',
      );
      await _settle(
        tester,
        () => offer.evaluate().isNotEmpty,
        action: () => tester.tap(_mic),
      );
      expect(offer, findsOneWidget);
      expect(
        find.text(
          'A one-time ${fileSize(parakeetTdt06bV3Int8.bytes)} download',
        ),
        findsOneWidget,
      );
      expect(find.text('Download'), findsOneWidget);
      await tester.tap(find.text('Not now'));
      await tester.pump();
      expect(find.text('Download'), findsNothing);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets("the phone's ask box has the mic beside Ask", (tester) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
      tester.view
        ..physicalSize = const Size(390, 844)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final dictation = make();
      addTearDown(dictation.dispose);
      final ai = FakeKapyAi(pro: true);
      await tester.pumpWidget(
        MaterialApp(
          theme: KapyTheme.light(),
          home: Scaffold(
            body: KapyAskBox(
              kapyAi: ai,
              matches: (_, _, _, _) => const SizedBox.shrink(),
              onDone: (_) {},
              dictation: dictation,
            ),
          ),
        ),
      );
      final field = find.byKey(const ValueKey('kapy-ask-field'));
      await _settle(
        tester,
        () => dictation.phase == DictationPhase.listening,
        action: () => tester.tap(_mic),
      );
      await _settle(
        tester,
        () =>
            dictation.phase == DictationPhase.idle &&
            tester.widget<TextField>(field).controller!.text.isNotEmpty,
        action: () => tester.tap(_mic),
      );
      expect(
        tester.widget<TextField>(field).controller!.text,
        'what is on my list today',
      );
      expect(ai.calls.where((call) => call.startsWith('ask')), isEmpty);
    });

    testWidgets('a voice note\'s chat has the mic, off while questions are', (
      tester,
    ) async {
      await desktop(tester);
      final dictation = make();
      addTearDown(dictation.dispose);
      final ai = FakeKapyAi(pro: true);
      Widget ask({String? unavailable}) => MaterialApp(
        theme: KapyTheme.dark(),
        home: Scaffold(
          body: VoiceAsk(
            actions: VoiceAskActions(
              kapyAi: ai,
              noteId: 'n',
              onManageAccounts: () {},
              dictation: dictation,
            ),
            ref: NoteVoiceRef(
              offset: 0,
              hash: 'h',
              key: Uint8List(32),
              bytes: 1,
              durationMs: 1000,
              peaks: Uint8List(0),
              transcript: VoiceTranscript(
                lang: 'en',
                engine: 'test',
                at: 1,
                segments: const [
                  TranscriptSegment(s: 0, e: 1000, t: 'The plan goes first.'),
                ],
              ),
            ),
            page: const SizedBox.expand(),
            unavailable: unavailable,
          ),
        ),
      );
      await tester.pumpWidget(ask());
      final field = find.byKey(const ValueKey('voice-ask-field'));
      await _settle(
        tester,
        () => dictation.phase == DictationPhase.listening,
        action: () => tester.tap(_mic),
      );
      await _settle(
        tester,
        () =>
            dictation.phase == DictationPhase.idle &&
            tester.widget<TextField>(field).controller!.text.isNotEmpty,
        action: () => tester.tap(_mic),
      );
      expect(
        tester.widget<TextField>(field).controller!.text,
        'what is on my list today',
      );
      expect(ai.calls.where((call) => call.startsWith('ask')), isEmpty);

      await tester.pumpWidget(
        ask(unavailable: 'Ask once the transcript is ready'),
      );
      await tester.tap(_mic, warnIfMissed: false);
      await tester.pump();
      expect(dictation.phase, DictationPhase.idle);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('leaving the composer ends listening and keeps nothing', (
      tester,
    ) async {
      await desktop(tester);
      final dictation = make();
      addTearDown(dictation.dispose);
      await panel(tester, dictation);
      await _settle(
        tester,
        () => dictation.phase == DictationPhase.listening,
        action: () => tester.tap(_mic),
      );
      expect(dictation.phase, DictationPhase.listening);
      await _settle(
        tester,
        () => dictation.phase == DictationPhase.idle,
        action: () => tester.pumpWidget(const SizedBox()),
      );
      expect(dictation.phase, DictationPhase.idle);
      expect(microphone.calls.last, 'cancel');
      expect(device.asked, isEmpty);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('Send while listening ends it, and nothing comes after', (
      tester,
    ) async {
      await desktop(tester);
      final live = FakeLive();
      final dictation = make(live: live);
      addTearDown(dictation.dispose);
      final (ai, controller, _) = await panel(tester, dictation);
      await _settle(
        tester,
        () => dictation.phase == DictationPhase.listening,
        action: () => tester.tap(_mic),
      );
      expect(dictation.phase, DictationPhase.listening);
      live.phraseEvents.add(const LivePhrase(id: 0, heard: 'call Rahul'));
      await tester.runAsync(pumpEventQueue);
      await tester.pump();
      expect(controller.composer.text, 'call Rahul');

      await _settle(
        tester,
        () => dictation.phase == DictationPhase.idle,
        action: () => tester.tap(find.byKey(const ValueKey('kapy-ai-send'))),
      );
      expect(dictation.phase, DictationPhase.idle);
      live.phraseEvents.add(const LivePhrase(id: 1, heard: 'and Asha'));
      await tester.runAsync(pumpEventQueue);
      await tester.pump();
      expect(controller.composer.text, isEmpty);
      expect(ai.calls.where((call) => call.startsWith('ask')), hasLength(1));
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('a phone put away stops listening and keeps what it heard', (
      tester,
    ) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      tester.view
        ..physicalSize = const Size(390, 844)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final dictation = make();
      addTearDown(dictation.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: KapyTheme.light(),
          home: Scaffold(
            body: KapyAskBox(
              kapyAi: FakeKapyAi(pro: true),
              matches: (_, _, _, _) => const SizedBox.shrink(),
              onDone: (_) {},
              dictation: dictation,
            ),
          ),
        ),
      );
      await _settle(
        tester,
        () => dictation.phase == DictationPhase.listening,
        action: () => tester.tap(_mic),
      );
      expect(dictation.phase, DictationPhase.listening);
      await _settle(
        tester,
        () => dictation.phase == DictationPhase.idle,
        action: () async => tester.binding
          ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
          ..handleAppLifecycleStateChanged(AppLifecycleState.hidden),
      );
      expect(dictation.phase, DictationPhase.idle);
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('kapy-ask-field')))
            .controller!
            .text,
        'what is on my list today',
      );
      tester.binding
        ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
        ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    });
  });
}
