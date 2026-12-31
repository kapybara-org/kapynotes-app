import 'dart:async';
import 'dart:io';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';

import '../../audio/linux_ffmpeg.dart';
import 'talk_audio.dart';
import 'talk_protocol.dart';

/// A talk's sound on Linux, through the ffmpeg voice notes already use: one
/// capturing the default source, one playing to the default sink.
///
/// Neither PulseAudio nor PipeWire takes Kapy's voice out of what the
/// microphone hears unless the person has set that up, so on speakers Kapy
/// can hear itself; the talk suggests headphones on a computer.
class LinuxTalkAudio implements TalkAudio {
  LinuxTalkAudio({
    @visibleForTesting
    Future<Process> Function(List<String>) start = startFfmpeg,
    @visibleForTesting Future<bool> Function() installed = ffmpegIsInstalled,
  }) : _start = start,
       _installed = installed;

  final Future<Process> Function(List<String> arguments) _start;
  final Future<bool> Function() _installed;

  /// How much the player asks PulseAudio to hold: enough that a busy moment
  /// in this isolate is not a gap, little enough that a cut-in is quick.
  static const int _bufferMs = 100;

  Process? _capture;
  Process? _player;
  Future<Process>? _starting;

  /// The connecting ring, its own process: [stop] kills the voice player,
  /// and must not take the ring with it.
  Process? _ring;
  int _ringGeneration = 0;

  /// The turn playing, when it began to be heard, and when what is queued
  /// of it ends.
  int? _turn;
  DateTime? _began;
  DateTime? _ends;

  @override
  Future<bool> allowed() => _installed();

  @override
  Future<Stream<Uint8List>> hear() async {
    final capture = _capture = await _start([
      '-f',
      'pulse',
      '-name',
      'Kapy Notes',
      '-stream_name',
      'Talking with Kapy',
      '-sample_rate',
      '$talkInputRate',
      '-channels',
      '1',
      '-fragment_size',
      // 20 ms.
      '${talkInputRate * 2 ~/ 50}',
      '-i',
      'default',
      '-c:a',
      'copy',
      '-f',
      's16le',
      'pipe:1',
    ]);
    unawaited(ffmpegErrors(capture));
    return capture.stdout.map(
      (chunk) => chunk is Uint8List ? chunk : Uint8List.fromList(chunk),
    );
  }

  /// Moves on whenever playing stops, so a player still starting for what
  /// was stopped is let go.
  int _generation = 0;

  /// The player, started on the first sound of a talk and again after each
  /// cut-in, or null when what it was started for has been stopped.
  Future<Process?> _playerProcess() async {
    final running = _player;
    if (running != null) return running;
    final generation = _generation;
    final process = await (_starting ??= _start([
      '-f',
      's16le',
      '-ar',
      '$talkOutputRate',
      '-ac',
      '1',
      '-i',
      'pipe:0',
      '-f',
      'pulse',
      '-buffer_duration',
      '$_bufferMs',
      '-name',
      'Kapy Notes',
      'Kapy',
    ]));
    if (generation != _generation) {
      process.kill(ProcessSignal.sigkill);
      return null;
    }
    if (_player == null) {
      _starting = null;
      _player = process;
      unawaited(ffmpegErrors(process));
      unawaited(process.stdin.done.catchError((Object _) {}));
    }
    return _player;
  }

  /// Loops [pcm] on its own player until the next call with null. [stop]
  /// leaves it playing; [close] ends it.
  @override
  void ring(Uint8List? pcm) {
    final generation = ++_ringGeneration;
    final running = _ring;
    _ring = null;
    _silence(running);
    if (pcm == null || pcm.isEmpty) return;
    unawaited(_startRing(pcm, generation));
  }

  Future<void> _startRing(Uint8List pcm, int generation) async {
    final process = await _start([
      '-f',
      's16le',
      '-ar',
      '$talkOutputRate',
      '-ac',
      '1',
      '-i',
      'pipe:0',
      '-stream_loop',
      '-1',
      '-f',
      'pulse',
      '-name',
      'Kapy Notes',
      'Kapy',
    ]);
    if (generation != _ringGeneration) {
      process.kill(ProcessSignal.sigkill);
      return;
    }
    _ring = process;
    unawaited(ffmpegErrors(process));
    try {
      process.stdin.add(pcm);
      await process.stdin.close();
    } on Object {
      if (generation == _ringGeneration) {
        _silence(process);
        _ring = null;
      }
    }
  }

  @override
  void play(int turn, Uint8List pcm) {
    final now = clock.now();
    final length = Duration(
      microseconds:
          pcm.length * Duration.microsecondsPerSecond ~/ (talkOutputRate * 2),
    );
    final ends = _ends;
    final from = ends != null && ends.isAfter(now) ? ends : now;
    if (_turn != turn) {
      _turn = turn;
      _began = from;
    }
    _ends = from.add(length);
    unawaited(
      _playerProcess().then((player) {
        try {
          player?.stdin.add(pcm);
        } on Object {
          // The player has gone; the next turn starts another.
        }
      }),
    );
  }

  @override
  Future<Duration> stop(int turn) async {
    final heard = _heard(turn);
    final player = _player;
    _player = null;
    _starting = null;
    _generation++;
    _turn = null;
    _began = null;
    _ends = null;
    _silence(player);
    return heard;
  }

  /// Stops [player] at once. Asked to end politely, ffmpeg plays out all it
  /// has read of the answer first, two seconds and more of a voice the person
  /// has already cut in on.
  static void _silence(Process? player) => player?.kill(ProcessSignal.sigkill);

  Duration _heard(int turn) {
    final began = _began;
    final ends = _ends;
    if (_turn != turn || began == null || ends == null) return Duration.zero;
    final now = clock.now();
    final at = now.isBefore(ends) ? now : ends;
    final heard =
        at.difference(began) - const Duration(milliseconds: _bufferMs);
    return heard.isNegative ? Duration.zero : heard;
  }

  @override
  bool get playing => _ends?.isAfter(clock.now()) ?? false;

  /// A computer has no lock-screen place for a talk: it shows in the app.
  @override
  void showOutside(TalkOutside state, {required DateTime began}) {}

  @override
  void hideOutside() {}

  /// Nothing on Linux takes the sound for a call.
  @override
  Future<bool> carryOn() async => true;

  @override
  Stream<TalkPress> get presses => const Stream.empty();

  @override
  Future<void> close({Uint8List? tone}) async {
    if (tone != null) {
      final turn = _turn;
      if (turn != null) await stop(turn);
      play(talkToneTurn, tone);
      await Future<void>.delayed(
        Duration(
              microseconds:
                  tone.length *
                  Duration.microsecondsPerSecond ~/
                  (talkOutputRate * 2),
            ) +
            const Duration(milliseconds: _bufferMs),
      );
    }
    _generation++;
    _ringGeneration++;
    _starting = null;
    _capture?.kill();
    _silence(_player);
    _silence(_ring);
    _capture = null;
    _player = null;
    _ring = null;
    _turn = null;
    _began = null;
    _ends = null;
  }
}
