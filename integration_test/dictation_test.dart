import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/audio/adts.dart';
import 'package:kapy_notes/audio/dictation.dart';
import 'package:kapy_notes/audio/linux_ffmpeg.dart';
import 'package:kapy_notes/audio/linux_voice_recorder.dart';
import 'package:kapy_notes/audio/voice_recorder.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/speech/apple_transcriber.dart';
import 'package:kapy_notes/speech/local_model_store.dart';
import 'package:kapy_notes/speech/live_translation.dart';
import 'package:kapy_notes/speech/local_models.dart';
import 'package:kapy_notes/speech/runtime_pack.dart';
import 'package:kapy_notes/speech/sherpa_transcriber.dart';
import 'package:kapy_notes/speech/transcriber.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_panel.dart';
import 'package:material_ui/material_ui.dart';

import '../test/fake_kapy_ai.dart';
import 'offline_binding.dart';

/// Dictation into the Kapy AI panel on a real computer: the real composer,
/// mic and controller, the real on-device speech to text reading a real
/// recording, and the real microphone check.
///
/// The recording is test/fixtures/speech.m4a, which the recorder hands over
/// as it stops, because a test machine has no voice to record. Skips when
/// the speech model isn't downloaded: put it in KAPY_DICTATION_MODELS, or
/// download it in Settings.
void main() {
  offlineBinding();

  final mic = find.byKey(const ValueKey('dictation-mic'));
  final field = find.byKey(const ValueKey('kapy-ai-field'));

  Future<KapyAiPanelController> pumpPanel(
    WidgetTester tester,
    DictationController dictation,
  ) async {
    final controller = KapyAiPanelController()..open();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.light(),
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomRight,
            child: SizedBox(
              width: 380,
              height: 600,
              child: KapyAiPanel(
                kapyAi: FakeKapyAi(pro: true),
                controller: controller,
                noteOf: (id) => (title: 'Note $id', archived: false),
                onOpenNote: (_) {},
                onManageAccounts: () {},
                onClose: () {},
                dictation: dictation,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return controller;
  }

  testWidgets('spoken words go into the question, on this device', (
    tester,
  ) async {
    final where = Platform.environment['KAPY_DICTATION_MODELS'];
    final models = LocalModelStore(
      catalogue: localSpeechModels,
      directory: where == null ? null : Directory(where),
    );
    await models.refresh();
    if (!SherpaTranscriber.isPossibleHere && !AppleTranscriber.isPossibleHere) {
      markTestSkipped('No speech to text on this platform');
      return;
    }
    final device = DeviceTranscriber([
      AppleTranscriber(),
      if (SherpaTranscriber.isPossibleHere) SherpaTranscriber(models: models),
    ]);
    if (await device.readiness() != TranscriberReadiness.ready) {
      markTestSkipped('The speech model is not downloaded');
      return;
    }
    final speech = File(
      Platform.environment['KAPY_DICTATION_SPEECH'] ??
          'test/fixtures/speech.m4a',
    );
    final temp = await Directory.systemTemp.createTemp('dictation-run');
    addTearDown(() => temp.delete(recursive: true));
    final dictation = DictationController(
      recorder: () => _Played(speech),
      device: device,
      tempDirectory: temp,
      models: models,
    );
    addTearDown(dictation.dispose);
    final controller = await pumpPanel(tester, dictation);
    await tester.tap(field);
    await tester.pump();

    await tester.tap(mic);
    for (
      var i = 0;
      i < 50 && dictation.phase != DictationPhase.listening;
      i++
    ) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(dictation.phase, DictationPhase.listening);
    expect(dictation.route, DictationRoute.device);

    final started = DateTime.now();
    await tester.tap(mic);
    for (var i = 0; i < 600 && controller.composer.text.isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    // ignore: avoid_print
    print(
      'DICTATED in ${DateTime.now().difference(started).inMilliseconds} ms: '
      '${controller.composer.text.length} characters',
    );
    expect(
      controller.composer.text.toLowerCase(),
      anyOf(contains('milk'), contains('foundations')),
    );
    expect(dictation.phase, DictationPhase.idle);
    expect(temp.listSync(), isEmpty, reason: 'dictation audio is not kept');
  });

  testWidgets('a computer with no microphone says so', (tester) async {
    if (!AppPlatform.isLinux) {
      markTestSkipped('Reads the Linux sound server');
      return;
    }
    final sources = await Process.run(ffmpegExecutable, [
      '-hide_banner',
      '-sources',
      'pulse',
    ]);
    if (LinuxVoiceRecorder.listsMicrophone('${sources.stdout}') ?? false) {
      markTestSkipped('This computer has a microphone');
      return;
    }
    final recorder = LinuxVoiceRecorder();
    final dictation = DictationController(
      recorder: () => recorder,
      device: _Ready(),
    );
    addTearDown(dictation.dispose);
    await pumpPanel(tester, dictation);
    await tester.tap(mic);
    for (
      var i = 0;
      i < 50 && find.text('No microphone found').evaluate().isEmpty;
      i++
    ) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('No microphone found'), findsOneWidget);
    expect(find.text('Sound settings'), findsOneWidget);
  });
  testWidgets('with this device\'s own microphone and speech to text', (
    tester,
  ) async {
    final models = LocalModelStore(
      catalogue: [if (SherpaTranscriber.isPossibleHere) ...localSpeechModels],
      runtime: PlayRuntimePack.isPossibleHere
          ? PlayRuntimePack()
          : const BundledRuntimePack(),
    );
    await models.refresh();
    final temp = await Directory.systemTemp.createTemp('dictation-device');
    addTearDown(() => temp.delete(recursive: true));
    final dictation = DictationController(
      recorder: () =>
          AppPlatform.isLinux ? LinuxVoiceRecorder() : VoiceRecorder(),
      live: PlatformLiveTranslation(),
      device: DeviceTranscriber([
        AppleTranscriber(),
        if (SherpaTranscriber.isPossibleHere) SherpaTranscriber(models: models),
      ]),
      tempDirectory: temp,
      models: models,
    );
    addTearDown(dictation.dispose);
    final controller = await pumpPanel(tester, dictation);
    final cards = find.byWidgetPredicate(
      (widget) =>
          widget.key is ValueKey<String> &&
          (widget.key! as ValueKey<String>).value.startsWith('dictation-') &&
          widget.key != const ValueKey('dictation-mic'),
    );
    await tester.tap(mic);
    for (var i = 0; i < 300; i++) {
      await tester.pump(const Duration(milliseconds: 100));
      if (dictation.phase == DictationPhase.listening) break;
      if (cards.evaluate().isNotEmpty) break;
    }
    String state() => dictation.phase == DictationPhase.listening
        ? 'listening ${dictation.route?.name}'
        : cards
              .evaluate()
              .map((e) => (e.widget.key! as ValueKey).value)
              .join(',');
    // ignore: avoid_print
    print('DICTATION STATE: ${state()}');
    expect(state(), isNotEmpty);
    // Held still, for the host to read the screen.
    await tester.pump(const Duration(seconds: 4));
    if (dictation.phase == DictationPhase.listening) {
      await tester.tap(mic);
      for (var i = 0; i < 300 && dictation.phase != DictationPhase.idle; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      await tester.pump(const Duration(milliseconds: 300));
      // ignore: avoid_print
      print('DICTATION AFTER STOP: ${state()} "${controller.composer.text}"');
      await tester.pump(const Duration(seconds: 4));
      expect(dictation.phase, DictationPhase.idle);
    }
    expect(temp.listSync(), isEmpty, reason: 'dictation audio is not kept');
  });
}

/// A microphone that hears [speech]: it records nothing and hands the
/// recording over as it stops.
class _Played implements VoiceRecorderBackend {
  _Played(this.speech);

  final File speech;
  String? _path;

  @override
  Future<bool> hasMicrophone() async => true;
  @override
  Future<bool> hasPermission() async => true;

  @override
  Future<void> start(String path) async {
    _path = path;
    await File(adtsBeside(path)).writeAsBytes(const []);
  }

  @override
  Future<String?> stop() async {
    final path = _path!;
    await File(adtsBeside(path)).delete();
    await speech.copy(path);
    return path;
  }

  @override
  Future<void> cancel() async {}
  @override
  Future<void> pause() async {}
  @override
  Future<void> resume() async {}
  @override
  Stream<double> get amplitude => const Stream.empty();
  @override
  Stream<bool> get paused => const Stream.empty();
  @override
  Future<void> dispose() async {}
}

/// Speech to text that could run, so the microphone is what is in the way.
class _Ready implements Transcriber {
  @override
  Future<TranscriberReadiness> readiness() async => TranscriberReadiness.ready;

  @override
  Future<TranscriptDraft> transcribe({
    required File audio,
    required String requestId,
    String? language,
  }) => throw UnimplementedError('never reached without a microphone');
}
