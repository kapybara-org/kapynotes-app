@TestOn('linux')
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/audio/audio_decode.dart';
import 'package:kapy_notes/audio/linux_ffmpeg.dart';
import 'package:kapy_notes/audio/linux_voice_player.dart';
import 'package:kapy_notes/audio/linux_voice_recorder.dart';
import 'package:kapy_notes/audio/mp4_duration.dart';
import 'package:kapy_notes/audio/voice_recording_controller.dart';

/// Voice notes on Linux, through the real ffmpeg and a real PulseAudio
/// server: the rest of the suite runs against fakes, so this is the only
/// place that finds out whether recording, decoding and playback work here.
///
/// Skipped where ffmpeg cannot capture from a sound server. A machine with no
/// sound card gets one, with a microphone that hears a tone and a speaker
/// nobody hears, from `headless_pulse.sh`:
///
///     bash test/audio/headless_pulse.sh
///     flutter test test/audio/linux_voice_test.dart
void main() {
  final skip = _canCapture()
      ? false
      : 'needs ffmpeg on PATH and a PulseAudio server to capture from';

  group('a microphone', () {
    // What ffmpeg 7.1's `-sources pulse` prints, read off a PulseAudio
    // server with nothing but its null sink, then with a source added.
    const nullSinkOnly = '''
Auto-detected sources for pulse:
* auto_null.monitor [Monitor of Dummy Output] (none)
''';
    const withSource = '''
Auto-detected sources for pulse:
  auto_null.monitor [Monitor of Dummy Output] (none)
* fakemic [Null Input] (none)
''';

    test('is a source that is not a monitor', () {
      expect(LinuxVoiceRecorder.listsMicrophone(withSource), isTrue);
    });

    test('is found when the default source is a monitor', () {
      expect(
        LinuxVoiceRecorder.listsMicrophone(
          'Auto-detected sources for pulse:\n'
          '* auto_null.monitor [Monitor of Dummy Output] (none)\n'
          '  fakemic [Null Input] (none)\n',
        ),
        isTrue,
      );
    });

    test('is not an output\'s monitor, which records silence', () {
      expect(LinuxVoiceRecorder.listsMicrophone(nullSinkOnly), isFalse);
    });

    test('is not there when there is no sound server to ask', () {
      expect(
        LinuxVoiceRecorder.listsMicrophone(
          'Auto-detected sources for pulse:\n'
          'Cannot list sources: Generic error in an external library\n',
        ),
        isFalse,
      );
    });

    test('is not ruled out by an answer that says neither', () {
      expect(LinuxVoiceRecorder.listsMicrophone(''), isNull);
      expect(
        LinuxVoiceRecorder.listsMicrophone(
          'Auto-detected sources for pulse:\n',
        ),
        isNull,
      );
      expect(
        LinuxVoiceRecorder.listsMicrophone('Unknown input format: pulse\n'),
        isNull,
      );
    });
  });

  late Directory temp;
  late VoiceRecordingController controller;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('kapy-linux-voice');
    controller = VoiceRecordingController(
      recorder: LinuxVoiceRecorder(),
      tempDirectory: temp,
    );
  });

  tearDown(() async {
    controller.dispose();
    if (await temp.exists()) await temp.delete(recursive: true);
  });

  group('recording', () {
    test('finds the microphone first, then records sound from it', () async {
      expect(await controller.hasMicrophone(), isTrue);

      expect(await controller.start(noteId: 'n1'), isTrue);
      await Future<void>.delayed(const Duration(seconds: 2));
      final result = await controller.stop();

      expect(result, isNotNull);
      expect(
        result!.peaks.reduce((a, b) => a > b ? a : b),
        greaterThan(0),
        reason: 'the recording is silent',
      );
    }, skip: skip);

    test('stops into an .m4a whose header has its length', () async {
      expect(await controller.start(noteId: 'n1'), isTrue);
      await Future<void>.delayed(const Duration(seconds: 3));
      final result = await controller.stop();

      expect(result, isNotNull);
      final ms = mp4DurationMs(await result!.file.readAsBytes());
      expect(ms, isNotNull, reason: 'the encoder did not finish the file');
      expect(ms, inInclusiveRange(2500, 3500));
      expect(result.duration, Duration(milliseconds: ms!));
      expect(result.peaks, hasLength(100));
      expect(_capturing(), isEmpty);
    }, skip: skip);

    test('a pause is not in the file', () async {
      expect(await controller.start(noteId: 'n1'), isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 1500));
      await controller.pause();
      expect(
        _capturing(),
        isEmpty,
        reason: 'a paused recording holds no microphone',
      );
      await Future<void>.delayed(const Duration(seconds: 3));
      await controller.resume();
      expect(controller.session!.paused, isFalse);
      await Future<void>.delayed(const Duration(milliseconds: 1500));
      final result = await controller.stop();

      // Three seconds recorded around a three-second pause. Six would mean
      // the pause was recorded too.
      final ms = mp4DurationMs(await result!.file.readAsBytes());
      expect(ms, inInclusiveRange(2500, 3700));
    }, skip: skip);

    test(
      'stopping while paused finishes the file and frees the microphone',
      () async {
        expect(await controller.start(noteId: 'n1'), isTrue);
        await Future<void>.delayed(const Duration(milliseconds: 1500));
        await controller.pause();
        final result = await controller.stop();

        expect(mp4DurationMs(await result!.file.readAsBytes()), isNotNull);
        expect(_capturing(), isEmpty);
      },
      skip: skip,
    );

    test('cancelling leaves nothing on disk or on the microphone', () async {
      expect(await controller.start(noteId: 'n1'), isTrue);
      await Future<void>.delayed(const Duration(seconds: 1));
      await controller.cancel();

      expect(await temp.list().toList(), isEmpty);
      expect(_capturing(), isEmpty);
    }, skip: skip);

    test('a tone is never called silence', () async {
      expect(await controller.start(noteId: 'n1'), isTrue);
      await Future<void>.delayed(
        VoiceRecordingController.silentAfter + const Duration(seconds: 1),
      );

      expect(controller.session!.silent, isFalse);
      expect(
        await controller.finishRecordingAndFlush(discardSilent: true),
        isFalse,
      );
    }, skip: skip);

    test(
      'a microphone that hears nothing is told, and saves nothing (KAP-424)',
      () async {
        final before = _defaultSource();
        _useSource('kapy_silent_mic');
        addTearDown(() => _useSource(before));

        expect(await controller.hasMicrophone(), isTrue);
        expect(await controller.start(noteId: 'n1'), isTrue);
        await Future<void>.delayed(
          VoiceRecordingController.silentAfter + const Duration(seconds: 1),
        );
        expect(controller.session!.elapsed.inSeconds, greaterThanOrEqualTo(3));
        expect(controller.session!.silent, isTrue);

        expect(
          await controller.finishRecordingAndFlush(discardSilent: true),
          isTrue,
        );
        expect(await temp.list().toList(), isEmpty);
        expect(_capturing(), isEmpty);
      },
      skip: skip,
    );

    test(
      'the speech model gets 16 kHz mono samples of the whole recording',
      () async {
        expect(await controller.start(noteId: 'n1'), isTrue);
        await Future<void>.delayed(const Duration(seconds: 2));
        final result = await controller.stop();

        final decoded = await const AudioDecoder().decode(result!.file);
        addTearDown(decoded.dispose);
        expect(decoded.sampleRate, 16000);
        expect(
          decoded.duration.inMilliseconds,
          closeTo(result.duration.inMilliseconds, 100),
        );
        await decoded.dispose();
        expect(await decoded.file.exists(), isFalse);
      },
      skip: skip,
    );
  });

  group('playback', () {
    late LinuxVoicePlayerBackend player;
    final positions = <Duration>[];
    late StreamSubscription<Duration> listening;

    setUp(() {
      player = LinuxVoicePlayerBackend();
      positions.clear();
      listening = player.positions.listen(positions.add);
    });

    tearDown(() async {
      await listening.cancel();
      await player.dispose();
    });

    /// How long it takes [player] to reach the end of what is left.
    Future<Duration> untilDone() async {
      final clock = Stopwatch()..start();
      await player.completions.first.timeout(const Duration(seconds: 15));
      return clock.elapsed;
    }

    test('plays to the end, and says so', () async {
      final length = await player.load(File('test/fixtures/tone_5s.m4a'));
      expect(length!.inMilliseconds, closeTo(5000, 50));

      await player.play();
      expect(_playing(), hasLength(1));
      final took = await untilDone();

      // Paced by PulseAudio rather than written out at decoding speed. The
      // top end is loose: a null sink in a virtual machine can take half as
      // long again, and playing it twice would still be past it.
      expect(took.inMilliseconds, inInclusiveRange(4800, 9000));
      expect(positions.last, length);
      expect(_playing(), isEmpty);
    }, skip: skip);

    test('pausing silences it and keeps its place', () async {
      await player.load(File('test/fixtures/tone_5s.m4a'));
      await player.play();
      await Future<void>.delayed(const Duration(seconds: 1));
      await player.pause();
      await Future<void>.delayed(Duration.zero);
      final paused = positions.last;

      // Counted from the first samples, which come a moment after play.
      expect(paused.inMilliseconds, inInclusiveRange(600, 1300));
      expect(_playing(), isEmpty);
      await Future<void>.delayed(const Duration(milliseconds: 600));
      expect(positions.last, paused);

      await player.play();
      final took = await untilDone();
      expect(took.inMilliseconds, inInclusiveRange(3600, 8000));
    }, skip: skip);

    test('a seek and a faster speed both reach ffmpeg', () async {
      await player.load(File('test/fixtures/tone_5s.m4a'));
      await player.setSpeed(2);
      await player.seek(const Duration(seconds: 3));
      await player.play();

      final decoders = _decoders();
      expect(decoders, hasLength(1));
      expect(decoders.single, containsAllInOrder(['-ss', '3.000', '-i']));
      expect(decoders.single, contains('atempo=2.0'));

      // Two seconds left at twice the speed: one second of sound, where all
      // five at normal speed would mean neither took.
      final took = await untilDone();
      expect(took.inMilliseconds, inInclusiveRange(900, 4000));
    }, skip: skip);

    test(
      'a run of seeks while playing starts one player, once they stop',
      () async {
        // Which seek took is read off the decoder's arguments rather than
        // timed: how long PulseAudio's null sink takes over a second of sound
        // moves in steps of about a second with its own timing and the
        // machine's load, and a busy runner can take seconds more to start
        // ffmpeg (KAP-803). Whether playback keeps pace is the first test's.
        final starts = <List<String>>[];
        final seeking = LinuxVoicePlayerBackend(
          start: (arguments) {
            starts.add(arguments);
            return startFfmpeg(arguments);
          },
        );
        addTearDown(seeking.dispose);
        final heard = <Duration>[];
        final hearing = seeking.positions.listen(heard.add);
        addTearDown(hearing.cancel);

        final length = await seeking.load(File('test/fixtures/tone_5s.m4a'));
        await seeking.play();
        for (var ms = 1000; ms <= 4000; ms += 100) {
          await seeking.seek(Duration(milliseconds: ms));
          await Future<void>.delayed(const Duration(milliseconds: 16));
        }
        final dragged = starts.length;
        expect(
          _playing(),
          isEmpty,
          reason: 'still dragging: nothing should play',
        );

        await seeking.completions.first.timeout(const Duration(seconds: 15));
        final after = starts.sublist(dragged);
        expect(after, hasLength(2), reason: 'one decoder, then one player');
        expect(after.first, containsAllInOrder(['-ss', '4.000', '-i']));
        expect(after.last, contains('pulse'));
        expect(heard.last, length);
        expect(_playing(), isEmpty);
      },
      skip: skip,
    );

    test('a file with no header will not open', () async {
      final broken = File('${temp.path}/broken.m4a')
        ..writeAsBytesSync([0, 0, 0, 8]);

      await expectLater(player.load(broken), throwsFormatException);
    }, skip: skip);
  });
}

/// Whether ffmpeg on PATH can capture from the default PulseAudio source.
bool _canCapture() {
  try {
    final probe = Process.runSync(ffmpegExecutable, [
      '-nostdin',
      '-loglevel',
      'error',
      '-f',
      'pulse',
      '-i',
      'default',
      '-t',
      '0.2',
      '-f',
      's16le',
      '-',
    ], stdoutEncoding: null);
    return probe.exitCode == 0 && (probe.stdout as List<int>).isNotEmpty;
  } on ProcessException {
    return false;
  }
}

/// The source a recording captures from when it asks for the default.
String _defaultSource() =>
    (Process.runSync('pactl', ['get-default-source']).stdout as String).trim();

/// Makes [name] the default source, which is what the recorder captures.
void _useSource(String name) {
  final result = Process.runSync('pactl', ['set-default-source', name]);
  if (result.exitCode != 0) {
    throw StateError('pactl could not choose $name: ${result.stderr}');
  }
}

/// This process's ffmpegs reading from PulseAudio: a microphone held open.
List<int> _capturing() =>
    _children((arguments) => _before(arguments, '-i', 'pulse'));

/// This process's ffmpegs writing to PulseAudio: something audible.
List<int> _playing() => _children(
  (arguments) =>
      arguments.contains('pulse') && !_before(arguments, '-i', 'pulse'),
);

/// The arguments of this process's ffmpegs decoding a recording to play.
List<List<String>> _decoders() => [
  for (final id in _children(
    (arguments) => arguments.contains('-ss') && arguments.contains('pipe:1'),
  ))
    _argumentsOf(id),
];

bool _before(List<String> arguments, String marker, String value) {
  final at = arguments.indexOf(marker);
  return at > 0 && arguments.sublist(0, at).contains(value);
}

List<int> _children(bool Function(List<String> arguments) matches) => [
  for (final entry in Directory('/proc').listSync())
    if (int.tryParse(entry.uri.pathSegments.where((s) => s.isNotEmpty).last)
        case final id?)
      if (_parentOf(id) == pid && matches(_argumentsOf(id))) id,
];

int? _parentOf(int id) {
  try {
    final status = File('/proc/$id/status').readAsLinesSync();
    final line = status.firstWhere((line) => line.startsWith('PPid:'));
    return int.parse(line.substring(5).trim());
  } on Object {
    return null;
  }
}

List<String> _argumentsOf(int id) {
  try {
    return File('/proc/$id/cmdline').readAsStringSync().split('\u0000');
  } on Object {
    return const [];
  }
}
