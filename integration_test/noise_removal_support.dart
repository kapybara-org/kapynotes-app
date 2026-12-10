// Remove noise on a real device, for the tests that run on one: the model
// fetched from the app's own hosts, the recording decoded and cleaned here, the
// clean copy encoded by this platform's own encoder, read back by its decoder
// and played. `flutter test` covers the same steps with stand-ins for every
// one of them; this is where a platform's half could still be wrong.
import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/audio/audio_decode.dart';
import 'package:kapy_notes/audio/noise_background.dart';
import 'package:kapy_notes/audio/noise_removal.dart';
import 'package:kapy_notes/audio/noise_removals.dart';
import 'package:kapy_notes/audio/voice_player.dart';
import 'package:kapy_notes/data/clean_copies.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/voice_prefs.dart';
import 'package:kapy_notes/speech/local_model_store.dart';
import 'package:kapy_notes/speech/local_models.dart';

import '../test/support/no_network.dart';
import 'screenshot.dart';

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'remove-noise-integration.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;
}

/// The hosts the model is fetched from, the one network these tests use on
/// purpose: fetching it is part of what they check.
void _allowModelHosts() =>
    allowNetworkTo(['dl.kapynotes.com', 'huggingface.co', 'hf.co']);

/// Removes the noise from [recording] the way a press on Remove noise does,
/// with everything it writes kept under [temp], and plays the clean copy.
Future<void> removeNoiseAndPlay(File recording, Directory temp) async {
  _allowModelHosts();
  expect(
    NoiseRemover.isPossibleHere,
    isTrue,
    reason: 'this build carries no noise removal library',
  );

  final original = await const AudioDecoder().decode(recording);
  final originalMs = original.frames * 1000 ~/ original.sampleRate;
  await original.dispose();
  expect(originalMs, greaterThan(1500));

  final hash = sha256.convert(await recording.readAsBytes()).toString();
  final switched = <String>[];
  final noise = NoiseRemovals(
    models: LocalModelStore(
      catalogue: const [noiseRemovalModel],
      directory: Directory('${temp.path}/models'),
    ),
    prefs: VoicePrefs(_MemoryStore()),
    copies: CleanCopies(directory: Directory('${temp.path}/clean')),
    originals: (_) async => recording,
    switched: switched.add,
  );
  addTearDown(noise.dispose);

  final problem = await noise.turnOn(hash).timeout(const Duration(minutes: 5));
  expect(problem, isNull, reason: 'Remove noise gave up: $problem');
  expect(noise.stateOf(hash).stage, NoiseStage.on);
  expect(switched, [hash], reason: 'playback was not moved to the copy');

  final clean = await noise.playable(hash);
  expect(clean, isNotNull, reason: 'no clean copy to play');
  expect(clean!.path, isNot(recording.path));

  final decoded = await const AudioDecoder().decode(clean);
  final cleanMs = decoded.frames * 1000 ~/ decoded.sampleRate;
  await decoded.dispose();
  expect(cleanMs, closeTo(originalMs, 500));

  final player = VoicePlayer(files: (_) async => clean);
  addTearDown(player.dispose);
  await player.play(hash);
  expect(player.duration, isNotNull, reason: 'the player could not read it');
  expect(player.duration!.inMilliseconds, closeTo(originalMs, 500));
  await player.stop();
}

/// [minutes] of hiss, encoded as a recording is, under [temp]: long enough
/// that a run is still going once the app is out of sight. An emulator or a
/// simulator cleans about three minutes of audio a minute, so 3 leaves it a
/// minute to be seen going, and encoding the hiss and the clean copy scales
/// with the length too.
Future<File> longRecording(Directory temp, {int minutes = 3}) async {
  final random = Random(11);
  final samples = Int16List(minutes * 60 * 16000);
  for (var i = 0; i < samples.length; i++) {
    samples[i] = (3000 * (random.nextDouble() - 0.5)).round();
  }
  final pcm = await File(
    '${temp.path}/long.pcm',
  ).writeAsBytes(samples.buffer.asUint8List());
  final recording = File('${temp.path}/long.m4a');
  await const AacEncoder().encode(pcm, recording);
  await pcm.delete();
  return recording;
}

/// Removes the noise from [recording] the way a press on Remove noise does,
/// with the app sent out of sight while it runs, and checks it went on
/// there and finished: on Android in its foreground service, with the
/// notification saying how far along it is and then that it is done; on an
/// iPhone with the system's own progress.
Future<void> removeNoiseOutOfSight(File recording, Directory temp) async {
  _allowModelHosts();
  final hash = sha256.convert(await recording.readAsBytes()).toString();
  final noise = NoiseRemovals(
    models: LocalModelStore(
      catalogue: const [noiseRemovalModel],
      directory: Directory('${temp.path}/models'),
    ),
    prefs: VoicePrefs(_MemoryStore()),
    copies: CleanCopies(directory: Directory('${temp.path}/clean')),
    originals: (_) async => recording,
    switched: (_) {},
    background: NoiseBackground(
      describe: (_) => (name: 'Standup', noteId: null),
    ),
  );
  addTearDown(noise.dispose);

  double progress() => noise.stateOf(hash).progress;

  // The shade, once it has come all the way down.
  Future<void> shade(String shot) async {
    expect(await deviceAction('shade'), isNull);
    await Future<void>.delayed(const Duration(seconds: 2));
    await deviceShot(shot);
    expect(await deviceAction('collapse'), isNull);
  }

  // Says how far along it is every ten seconds while it waits: the host
  // stops a file whose log goes quiet for four minutes.
  Future<void> until(bool Function() done, String what) async {
    for (var i = 0; i < 1200 && !done(); i++) {
      if (i % 20 == 0) {
        debugPrint(
          'Remove noise: ${noise.stateOf(hash).stage.name}, '
          '${(progress() * 100).floor()}%, waiting until $what',
        );
      }
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    expect(done(), isTrue, reason: 'never: $what');
  }

  bool inFront() =>
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;

  final run = noise.turnOn(hash);
  await until(
    () => noise.stateOf(hash).stage == NoiseStage.removing && progress() > 0.01,
    'the run gets going',
  );
  if (Platform.isAndroid) {
    expect(await deviceAction('foreground:NoiseRemovalService'), isNull);
  }

  // Away. Nothing here pumps a frame until the app is back: a phone draws
  // none for an app out of sight.
  expect(await deviceAction('other-app'), isNull);
  await until(() => !inFront(), 'the app is out of sight');
  final away = progress();
  await Future<void>.delayed(const Duration(seconds: 5));
  expect(progress(), greaterThan(away), reason: 'it stopped out of sight');
  if (Platform.isAndroid) {
    expect(await deviceAction('notification:Removing noise · '), isNull);
    await shade('remove-noise-away');
  } else {
    await deviceShot('remove-noise-away', island: true);
    await deviceAction('system-log');
  }

  NoiseProblem? problem;
  var finished = false;
  unawaited(
    run.then((value) {
      problem = value;
      finished = true;
    }),
  );
  await until(() => finished, 'the run finishes');
  expect(problem, isNull, reason: 'Remove noise gave up: $problem');
  expect(noise.stateOf(hash).stage, NoiseStage.on);
  expect(await noise.playable(hash), isNotNull, reason: 'no clean copy');
  if (Platform.isAndroid) {
    expect(await deviceAction('foreground:NoiseRemovalService'), isNotNull);
    expect(await deviceAction('notification:Noise removed'), isNull);
    await shade('remove-noise-done');
  } else {
    await deviceShot('remove-noise-done', island: true);
  }
  expect(await deviceAction('back'), isNull);
  await until(inFront, 'the app is back');
}
