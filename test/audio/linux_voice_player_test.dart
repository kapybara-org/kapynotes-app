import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/audio/linux_ffmpeg.dart';
import 'package:kapy_notes/audio/linux_voice_player.dart';

/// The seek debounce in [LinuxVoicePlayerBackend], on a fake clock and with
/// ffmpegs that take as long to start as each case says, so that a seek lands
/// while a run is waiting to start, starting its decoder, or starting its
/// player (KAP-803). linux_voice_test.dart plays through the real ones.
void main() {
  final skip = _ffmpegOnPath() ? false : 'load() looks for ffmpeg on PATH';

  test(
    'a run of seeks plays from the last one, however slowly ffmpeg starts',
    () async {
      for (final startTakes in [0, 60, 200, 300, 1000]) {
        for (final gap in [16, 100, 130, 400]) {
          final started = <_FakeFfmpeg>[];
          final player = LinuxVoicePlayerBackend(
            start: (arguments) {
              final ffmpeg = _FakeFfmpeg(arguments);
              started.add(ffmpeg);
              return Future.delayed(
                Duration(milliseconds: startTakes),
                () => ffmpeg,
              );
            },
          );
          await player.load(File('test/fixtures/tone_5s.m4a'));
          final why =
              'ffmpeg taking $startTakes ms to start, '
              '$gap ms between seeks';

          fakeAsync((async) {
            var completions = 0;
            player.completions.listen((_) => completions++);
            unawaited(player.play());
            async.elapse(Duration(milliseconds: 2 * startTakes + 10));
            expect(started, hasLength(2), reason: why);

            late int lastSeekAt;
            for (var ms = 1000; ms <= 4000; ms += 100) {
              lastSeekAt = started.length;
              unawaited(player.seek(Duration(milliseconds: ms)));
              async.elapse(Duration(milliseconds: gap));
            }
            async.elapse(const Duration(seconds: 5));

            final decoders = [
              for (final ffmpeg in started.skip(lastSeekAt))
                if (ffmpeg.decodes) ffmpeg,
            ];
            expect(decoders, hasLength(1), reason: why);
            expect(
              decoders.single.arguments,
              containsAllInOrder(['-ss', '4.000', '-i']),
              reason: why,
            );
            final alive = [
              for (final ffmpeg in started)
                if (!ffmpeg.killed) ffmpeg,
            ];
            expect(
              alive,
              hasLength(2),
              reason: 'one decoder, one player: $why',
            );
            expect(alive.first, same(decoders.single), reason: why);

            decoders.single.finish();
            async.elapse(const Duration(seconds: 1));
            expect(completions, 1, reason: why);
            expect(alive.last.exited, isTrue, reason: why);
          });
          await player.dispose();
        }
      }
    },
    skip: skip,
  );
}

bool _ffmpegOnPath() => (Platform.environment['PATH'] ?? '')
    .split(':')
    .any(
      (directory) =>
          directory.isNotEmpty &&
          File('$directory/$ffmpegExecutable').existsSync(),
    );

/// An ffmpeg that is killed or finishes when told to. A player finishes once
/// its input ends, as the real one does.
class _FakeFfmpeg implements Process {
  _FakeFfmpeg(this.arguments);

  final List<String> arguments;
  final _stdout = StreamController<List<int>>();
  final _stderr = StreamController<List<int>>();
  final _exit = Completer<int>();
  bool killed = false;

  bool get decodes => arguments.contains('pipe:1');
  bool get exited => _exit.isCompleted;

  @override
  late final IOSink stdin = IOSink(_Input(this));

  @override
  Stream<List<int>> get stdout => _stdout.stream;

  @override
  Stream<List<int>> get stderr => _stderr.stream;

  @override
  Future<int> get exitCode => _exit.future;

  @override
  int get pid => 0;

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    if (exited) return false;
    killed = true;
    _end(-9);
    return true;
  }

  /// The decoder reaching the end of the file.
  void finish() {
    _stdout.add(Uint8List(9600));
    _end(0);
  }

  void _end(int code) {
    if (exited) return;
    unawaited(_stdout.close());
    unawaited(_stderr.close());
    _exit.complete(code);
  }
}

class _Input implements StreamConsumer<List<int>> {
  _Input(this._process);

  final _FakeFfmpeg _process;

  @override
  Future<void> addStream(Stream<List<int>> stream) =>
      stream.listen((_) {}).asFuture<void>();

  @override
  Future<void> close() async => _process._end(0);
}
