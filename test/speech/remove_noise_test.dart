import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:denoise/denoise.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kapy_notes/audio/audio_decode.dart';
import 'package:kapy_notes/audio/noise_removal.dart';
import 'package:kapy_notes/audio/noise_removals.dart';
import 'package:kapy_notes/audio/voice_player.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/clean_copies.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/note_attachment.dart';
import 'package:kapy_notes/data/voice_prefs.dart';
import 'package:kapy_notes/speech/local_model_store.dart';
import 'package:kapy_notes/speech/local_models.dart';
import 'package:kapy_notes/ui/editor/voice_chip.dart';
import 'package:kapy_notes/ui/voice_note_dialog.dart';
import 'package:material_ui/material_ui.dart';

import '../kapy_icon_finder.dart';

final String hash = 'ab' * 32;

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'remove-noise-test.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;

  @override
  void putNow(String key, Object? value) => data[key] = value;
}

/// Answers without the disk, which a fake-async test never gets back from.
class _Copies extends CleanCopies {
  _Copies({required this.made});

  final bool made;

  @override
  Future<File?> existing(String hash) async =>
      made ? File('/tmp/$hash.m4a') : null;
}

class _Backend implements VoicePlayerBackend {
  @override
  Future<Duration?> load(File file) async => const Duration(seconds: 60);
  @override
  Future<void> play() async {}
  @override
  Future<void> pause() async {}
  @override
  Future<void> seek(Duration position) async {}
  @override
  Future<void> setSpeed(double value) async {}
  @override
  Future<void> stop() async {}
  @override
  Stream<Duration> get positions => const Stream.empty();
  @override
  Stream<void> get completions => const Stream.empty();
  @override
  Stream<bool> get aloud => const Stream.empty();
  @override
  Future<void> dispose() async {}
}

/// A second of silence, decoded.
class _Decoder extends AudioDecoder {
  _Decoder(this.dir);

  final Directory dir;

  @override
  Future<DecodedAudio> decode(File source, {int sampleRate = 16000}) async {
    final file = await File(
      '${dir.path}/decoded.pcm',
    ).writeAsBytes(Uint8List(32000));
    return DecodedAudio(file: file, sampleRate: sampleRate, frames: 16000);
  }
}

/// The cleaner, held until the test lets it finish.
class _Denoise implements DenoiseRun {
  _Denoise(this.input, this.output);

  final String input;
  final String output;
  final Completer<void> gate = Completer();
  double value = 0;

  @override
  late Future<void> done = gate.future.then((_) => File(input).copy(output));

  @override
  double get progress => value;

  @override
  void cancel() {}
}

/// A run of Remove noise held at [value] of the way through.
class _Counting extends NoiseRemovals {
  _Counting({
    required super.models,
    required super.prefs,
    required super.copies,
    required super.originals,
    required super.switched,
  });

  double value = 0.04;

  void advance(double to) {
    value = to;
    notifyListeners();
  }

  @override
  NoiseState stateOf(String hash) =>
      NoiseState(NoiseStage.removing, progress: value);
}

final NoteVoiceRef ref = NoteVoiceRef(
  offset: 0,
  hash: hash,
  key: Uint8List(32),
  bytes: 2048,
  durationMs: 60000,
  peaks: Uint8List.fromList(List.filled(100, 128)),
);

void main() {
  late VoicePrefs prefs;
  late VoicePlayer player;
  late List<String> switched;

  setUp(() {
    prefs = VoicePrefs(_MemoryStore())..load();
    player = VoicePlayer(
      backend: _Backend(),
      files: (hash) async => File('/tmp/$hash.m4a'),
    );
    switched = [];
  });
  tearDown(() => player.dispose());

  NoiseRemovals noise({
    required bool made,
    Directory? models,
    http.Client? client,
  }) => NoiseRemovals(
    models: LocalModelStore(directory: models, client: client),
    prefs: prefs,
    copies: _Copies(made: made),
    originals: (_) async => File('/tmp/original.m4a'),
    switched: switched.add,
  );

  Widget host(NoiseRemovals noise, Widget child) => MaterialApp(
    theme: KapyTheme.dark(),
    builder: (context, child) =>
        NoiseRemovalScope(notifier: noise, child: child!),
    home: Scaffold(body: child),
  );

  Finder toggle({required bool on}) => find.byWidgetPredicate(
    (widget) =>
        widget is Semantics &&
        widget.properties.label == 'Remove noise' &&
        widget.properties.toggled == on,
  );

  testWidgets('one toggle switches between the copy and the original', (
    tester,
  ) async {
    prefs.setNoiseOff(hash, true);
    final removals = noise(made: true);
    addTearDown(removals.dispose);
    await tester.pumpWidget(
      host(removals, VoiceNotePlayerRow(ref: ref, player: player)),
    );
    await tester.pump();

    expect(find.text('Remove noise'), findsOneWidget);
    expect(toggle(on: false), findsOneWidget);
    expect(find.byTooltip('Remove noise'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('voice-remove-noise')));
    await tester.pump();
    expect(toggle(on: true), findsOneWidget);
    expect(find.byTooltip('Play the original'), findsOneWidget);
    expect(prefs.isNoiseOff(hash), isFalse);
    expect(switched, [hash]);

    await tester.tap(find.byKey(const ValueKey('voice-remove-noise')));
    await tester.pump();
    expect(toggle(on: false), findsOneWidget);
    expect(prefs.isNoiseOff(hash), isTrue);
    expect(switched, [hash, hash]);
  });

  testWidgets('explains itself on a recording never cleaned', (tester) async {
    final removals = noise(made: false);
    addTearDown(removals.dispose);
    await tester.pumpWidget(
      host(removals, VoiceNotePlayerRow(ref: ref, player: player)),
    );
    await tester.pump();
    expect(
      find.byTooltip('Clears background noise. Your original is kept.'),
      findsOneWidget,
    );
  });

  for (final phone in [false, true]) {
    testWidgets(
      'the first press downloads, shows it, and the × stops it${phone ? ' on a phone' : ''}',
      (tester) async {
        if (phone) {
          AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
          addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
        }
        final dir = (await tester.runAsync(
          () => Directory.systemTemp.createTemp('kapy-remove-noise'),
        ))!;
        addTearDown(() => dir.delete(recursive: true));
        final answer = Completer<http.StreamedResponse>();
        final removals = noise(
          made: false,
          models: dir,
          client: MockClient.streaming((_, _) => answer.future),
        );
        addTearDown(removals.dispose);
        await tester.pumpWidget(
          host(removals, VoiceNotePlayerRow(ref: ref, player: player)),
        );
        await tester.pump();

        await tester.tap(find.byKey(const ValueKey('voice-remove-noise')));
        await settle(tester);
        expect(find.text('Downloading'), findsOneWidget);
        expect(find.byTooltip('Stop'), findsOneWidget);
        expect(
          tester.getSize(find.byKey(const ValueKey('voice-remove-noise-stop'))),
          AppPlatform.hasPointer ? const Size(24, 24) : const Size(44, 44),
        );
        expect(find.byKey(const ValueKey('voice-remove-noise')), findsNothing);

        await tester.tap(find.byKey(const ValueKey('voice-remove-noise-stop')));
        answer.completeError(http.ClientException('stopped'));
        await settle(tester);
        expect(find.text('Remove noise'), findsOneWidget);
        expect(switched, isEmpty);
      },
    );
  }

  for (final phone in [false, true]) {
    testWidgets(
      'closing the player leaves the run going, and the card shows how far '
      'along it is${phone ? ' on a phone' : ''}',
      (tester) async {
        if (phone) {
          AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
          addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
        }
        final dir = (await tester.runAsync(
          () => Directory.systemTemp.createTemp('kapy-remove-noise'),
        ))!;
        addTearDown(() => dir.delete(recursive: true));
        final weights = File(
          'packages/denoise/test/identity.onnx',
        ).readAsBytesSync();
        final model = LocalSpeechModel(
          id: 'noise-test',
          name: 'Noise',
          vendor: 'Nobody',
          license: 'Apache-2.0',
          licenseUrl: 'https://example.test/licence',
          summary: '',
          languages: const [],
          englishWordErrorRate: 0,
          speedFactor: 1,
          files: [
            LocalModelFile(
              name: 'model.onnx',
              urls: const ['https://models.test/model.onnx'],
              bytes: weights.length,
              sha256: sha256.convert(weights).toString(),
            ),
          ],
        );
        final copies = CleanCopies(directory: Directory('${dir.path}/clean'));
        _Denoise? denoise;
        final removals = NoiseRemovals(
          models: LocalModelStore(
            catalogue: [model],
            directory: Directory('${dir.path}/models'),
            client: MockClient((_) async => http.Response.bytes(weights, 200)),
          ),
          model: model,
          prefs: prefs,
          copies: copies,
          originals: (_) async => File('${dir.path}/original.m4a'),
          switched: switched.add,
          remover: NoiseRemover(
            copies: copies,
            decoder: _Decoder(dir),
            encode: (pcm, destination) => pcm.copy(destination.path),
            start: ({required model, required input, required output}) =>
                denoise = _Denoise(input, output),
          ),
        );
        addTearDown(removals.dispose);
        await tester.pumpWidget(
          host(
            removals,
            Builder(
              builder: (context) => Column(
                children: [
                  NoteVoiceChip(
                    ref: ref,
                    state: VoiceChipState.done,
                    progress: const AlwaysStoppedAnimation<double?>(null),
                    playing: false,
                  ),
                  TextButton(
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => Scaffold(
                          body: VoiceNotePlayerRow(ref: ref, player: player),
                        ),
                      ),
                    ),
                    child: const Text('Open'),
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey('voice-remove-noise')));
        for (var i = 0; i < 50 && denoise == null; i++) {
          await settle(tester);
        }
        expect(denoise, isNotNull, reason: 'the cleaner never started');
        denoise!.value = 0.5;
        await tester.pump(const Duration(milliseconds: 200));

        tester.state<NavigatorState>(find.byType(Navigator)).pop();
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        await tester.pump();
        expect(find.byType(VoiceNotePlayerRow), findsNothing);
        expect(removals.stateOf(hash).stage, NoiseStage.removing);
        expect(find.text('Removing noise · 47%'), findsOneWidget);

        denoise!.gate.complete();
        for (
          var i = 0;
          i < 50 && removals.stateOf(hash).stage != NoiseStage.on;
          i++
        ) {
          await settle(tester);
        }
        expect(removals.stateOf(hash).stage, NoiseStage.on);
        await tester.pump();
        expect(switched, [hash]);
        expect(find.byTooltip('Noise removed'), findsOneWidget);
      },
    );
  }

  for (final (width, counted) in [(320.0, false), (900.0, true)]) {
    testWidgets('on a phone ${width.toInt()} wide, the card '
        '${counted ? 'counts' : 'does not count'} the whole run', (
      tester,
    ) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      tester.view.physicalSize = Size(width, 400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final removals = _Counting(
        models: LocalModelStore(),
        prefs: prefs,
        copies: _Copies(made: false),
        originals: (_) async => File('/tmp/original.m4a'),
        switched: switched.add,
      );
      addTearDown(removals.dispose);
      await tester.pumpWidget(
        host(
          removals,
          Padding(
            padding: const EdgeInsets.all(16),
            child: NoteVoiceChip(
              ref: ref,
              state: VoiceChipState.done,
              progress: const AlwaysStoppedAnimation<double?>(null),
              playing: false,
            ),
          ),
        ),
      );
      await tester.pump();
      for (final (at, shown) in [(0.04, '4%'), (0.42, '42%'), (0.99, '99%')]) {
        removals.advance(at);
        await tester.pump();
        expect(
          find.text(counted ? 'Removing noise · $shown' : 'Removing noise…'),
          findsOneWidget,
          reason: 'at $shown',
        );
      }
    });
  }

  testWidgets('the card shows the sign once the noise is removed', (
    tester,
  ) async {
    final removals = noise(made: true);
    addTearDown(removals.dispose);
    await tester.pumpWidget(
      host(
        removals,
        NoteVoiceChip(
          ref: ref,
          state: VoiceChipState.done,
          progress: const AlwaysStoppedAnimation<double?>(null),
          playing: false,
        ),
      ),
    );
    await tester.pump();
    expect(findKapyIcon(KapyIcons.voiceIdRounded), findsOneWidget);
    expect(find.byTooltip('Noise removed'), findsOneWidget);

    removals.turnOff(hash);
    await tester.pump();
    expect(findKapyIcon(KapyIcons.voiceIdRounded), findsNothing);
  });
}

/// Lets real file and network work started in the test's fake-async zone
/// finish: each round hands the real event loop a moment, then runs what it
/// woke.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
  }
}
