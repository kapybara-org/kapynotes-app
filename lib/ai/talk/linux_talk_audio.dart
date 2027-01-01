import 'dart:async';
import 'dart:convert';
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
    @visibleForTesting Future<String?> Function()? defaults,
    @visibleForTesting Stream<String> Function()? events,
  }) : _start = start,
       _installed = installed,
       _defaults = defaults,
       _events = events;

  final Future<Process> Function(List<String> arguments) _start;
  final Future<bool> Function() _installed;

  /// `pactl info`, or null when there is no pactl. Tests answer in its place.
  final Future<String?> Function()? _defaults;

  /// `pactl subscribe`, a line each. Tests answer in its place.
  final Stream<String> Function()? _events;

  /// How much the player asks PulseAudio to hold: enough that a busy moment
  /// in this isolate is not a gap, little enough that a cut-in is quick.
  static const int _bufferMs = 100;

  Process? _capture;
  Process? _player;
  Future<Process>? _starting;

  /// What the microphone's listener hears. The capture is opened again when
  /// the default device changes, onto this same stream, so a call follows
  /// it instead of going silent.
  final _microphone = StreamController<Uint8List>();
  StreamSubscription<List<int>>? _frames;
  StreamSubscription<String>? _serverEvents;
  Future<void>? _following;
  String? _source;
  String? _sink;
  bool _captureGone = false;
  bool _closed = false;

  /// The connecting ring, its own process: [stop] kills the voice player,
  /// and must not take the ring with it. Kept so a new sink can start it
  /// again.
  Process? _ring;
  Uint8List? _ringPcm;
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
    final names = await _readDefaults();
    _source = names?.source;
    _sink = names?.sink;
    if (!await _openCapture()) {
      throw StateError('no microphone');
    }
    _watch();
    return _microphone.stream;
  }

  /// The default source and sink, as `pactl info` names them. Null when
  /// pactl cannot be asked, in which case a call stays on what it opened.
  Future<_PulseNames?> _readDefaults() async {
    final ask = _defaults;
    final info = ask != null ? await ask() : await _pactl(['info']);
    return info == null ? null : _PulseNames.parse(info);
  }

  Future<String?> _pactl(List<String> arguments) async {
    try {
      final result = await Process.run(
        'pactl',
        arguments,
        environment: pactlEnvironment(),
      );
      if (result.exitCode != 0) return null;
      return '${result.stdout}';
    } on ProcessException {
      return null;
    }
  }

  /// Opens the default source into [_microphone]. False when it will not open,
  /// which ends the talk rather than leaving it silent.
  Future<bool> _openCapture() async {
    final Process capture;
    try {
      capture = await _start([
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
    } on Object {
      return false;
    }
    if (_closed) {
      capture.kill(ProcessSignal.sigkill);
      return false;
    }
    final previous = _capture;
    await _frames?.cancel();
    _silence(previous);
    _capture = capture;
    _captureGone = false;
    unawaited(ffmpegErrors(capture));
    unawaited(
      capture.exitCode.then((_) {
        if (_capture == capture) _captureGone = true;
      }),
    );
    _frames = capture.stdout.listen(
      (chunk) {
        if (_microphone.isClosed) return;
        _microphone.add(chunk is Uint8List ? chunk : Uint8List.fromList(chunk));
      },
      onDone: () {
        if (_closed || _microphone.isClosed) return;
        unawaited(_follow(becauseGone: true));
      },
    );
    return true;
  }

  void _watch() {
    final events = _events ?? _subscribe;
    _serverEvents = events().listen((line) {
      if (line.contains(' on server') ||
          line.contains(' on source') ||
          line.contains(' on sink')) {
        unawaited(_follow());
      }
    });
  }

  /// `pactl subscribe`, a line each, killed when the listen is cancelled.
  Stream<String> _subscribe() {
    Process? process;
    var starting = true;
    late final StreamController<String> out;
    out = StreamController<String>(
      onListen: () async {
        try {
          process = await Process.start('pactl', [
            'subscribe',
          ], environment: pactlEnvironment());
        } on ProcessException {
          if (!out.isClosed) await out.close();
          return;
        }
        starting = false;
        final started = process!;
        if (out.isClosed) {
          started.kill(ProcessSignal.sigkill);
          return;
        }
        unawaited(started.stderr.drain<void>());
        started.stdout
            .transform(const Utf8Decoder(allowMalformed: true))
            .transform(const LineSplitter())
            .listen(
              (line) {
                if (!out.isClosed) out.add(line);
              },
              onDone: () {
                if (!out.isClosed) unawaited(out.close());
              },
            );
      },
      onCancel: () {
        if (!starting) process?.kill(ProcessSignal.sigkill);
      },
    );
    return out.stream;
  }

  Future<void> _follow({bool becauseGone = false}) {
    final next = (_following ?? Future<void>.value()).then(
      (_) => _apply(becauseGone: becauseGone),
    );
    _following = next.then<void>((_) {}, onError: (_) {});
    return next;
  }

  /// Already opened this default once after it ended. A second end closes
  /// the stream, so a device that will not come back cannot be opened again
  /// forever.
  bool _retried = false;

  /// The default device changed, or the capture ended. Opens the new one.
  /// A player on the old sink is let go, so the next of Kapy's voice uses
  /// the new one. When the microphone will not open, the stream ends and
  /// the talk says so, rather than staying silent.
  Future<void> _apply({bool becauseGone = false}) async {
    if (_closed || _microphone.isClosed) return;
    final now = await _readDefaults();
    if (_closed || _microphone.isClosed) return;
    final sourceChanged = now != null && now.source != _source;
    final sinkChanged = now != null && now.sink != _sink;
    if (!sourceChanged && !sinkChanged && !becauseGone && !_captureGone) {
      return;
    }
    if (now != null) {
      _source = now.source;
      _sink = now.sink;
    }
    if (sinkChanged) _restartPlayer();
    if (sourceChanged) _retried = false;
    if (sourceChanged || becauseGone || _captureGone) {
      if (!sourceChanged && _retried) {
        if (!_microphone.isClosed) await _microphone.close();
        return;
      }
      if (!sourceChanged) _retried = true;
      final opened = await _openCapture();
      if (!opened && !_microphone.isClosed) await _microphone.close();
    }
  }

  /// Lets go of a player opened on the old sink. The ring, which loops, is
  /// started again on the new one.
  void _restartPlayer() {
    final player = _player;
    _player = null;
    _starting = null;
    _generation++;
    _silence(player);
    final ringing = _ringPcm;
    if (ringing != null && ringing.isNotEmpty) ring(ringing);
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
    _ringPcm = pcm == null || pcm.isEmpty ? null : pcm;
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

  /// A computer has no phone call to take the sound. Two seconds without a
  /// frame, or Carry on, opens the microphone again on the default device.
  /// False when that will not open: the stream has ended, and the talk says so.
  @override
  Future<bool> carryOn() async {
    if (_closed || _microphone.isClosed) return false;
    await _follow(becauseGone: _captureGone || _capture == null);
    return !_closed &&
        !_microphone.isClosed &&
        _capture != null &&
        !_captureGone;
  }

  @override
  Stream<TalkPress> get presses => const Stream.empty();

  @override
  Future<void> close({Uint8List? tone}) async {
    _closed = true;
    await _serverEvents?.cancel();
    _serverEvents = null;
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
    _ringPcm = null;
    _starting = null;
    await _frames?.cancel();
    _frames = null;
    _capture?.kill();
    _silence(_player);
    _silence(_ring);
    _capture = null;
    _player = null;
    _ring = null;
    _turn = null;
    _began = null;
    _ends = null;
    // Nobody may be listening yet. Waiting for them would never return.
    if (!_microphone.isClosed) unawaited(_microphone.close());
  }
}

/// What `pactl` is started with. The words it prints are parsed, so it
/// speaks C, and it must see the same sound server ffmpeg does. Replacing
/// the environment would drop `PULSE_SERVER` and the runtime directory, and
/// a device change on that server would never be noticed.
@visibleForTesting
Map<String, String> pactlEnvironment([Map<String, String>? parent]) {
  return {...parent ?? Platform.environment, 'LC_ALL': 'C', 'LANG': 'C'};
}

/// The default source and sink, as `pactl info` names them in the C locale.
class _PulseNames {
  const _PulseNames({this.source, this.sink});

  final String? source;
  final String? sink;

  static _PulseNames parse(String info) {
    String? field(String label) {
      final match = RegExp(
        '^$label: *(.*)\$',
        multiLine: true,
      ).firstMatch(info);
      final value = match?.group(1)?.trim();
      return value == null || value.isEmpty || value == 'n/a' ? null : value;
    }

    return _PulseNames(
      source: field('Default Source'),
      sink: field('Default Sink'),
    );
  }
}
