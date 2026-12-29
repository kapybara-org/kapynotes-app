import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:kapy_notes/meetings/linux_pulse.dart';
import 'package:kapy_notes/meetings/linux_sleep.dart';
import 'package:kapy_notes/meetings/meeting_audio.dart';

/// A program the Linux recorder started: what it was given on stdin, what
/// it says on stdout when the test makes it, and how it ended.
class FakeProcess implements Process {
  FakeProcess(this.executable, this.arguments, this.pid, {this.exitOnClose});

  final String executable;
  final List<String> arguments;
  @override
  final int pid;

  /// The code it exits with once its stdin is closed, as an encoder does;
  /// null for one that runs until killed.
  final int? exitOnClose;

  final _out = StreamController<List<int>>();
  final _err = StreamController<List<int>>();
  final _exit = Completer<int>();
  final received = BytesBuilder(copy: false);
  bool stdinClosed = false;
  ProcessSignal? killedWith;

  @override
  late final IOSink stdin = IOSink(_Stdin(this));

  @override
  Stream<List<int>> get stdout => _out.stream;

  @override
  Stream<List<int>> get stderr => _err.stream;

  @override
  Future<int> get exitCode => _exit.future;

  bool get running => !_exit.isCompleted;

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    killedWith ??= signal;
    end(-9);
    return true;
  }

  /// Hands [bytes] over on stdout, as a capture does.
  void say(List<int> bytes) {
    if (!_out.isClosed) _out.add(bytes);
  }

  void end(int code) {
    if (_exit.isCompleted) return;
    _exit.complete(code);
    unawaited(_out.close());
    unawaited(_err.close());
  }

  /// The 16-bit samples it was given.
  Int16List get samples {
    final bytes = Uint8List.fromList(received.toBytes());
    return Int16List.sublistView(bytes, 0, bytes.length & ~1);
  }
}

class _Stdin implements StreamConsumer<List<int>> {
  _Stdin(this.process);
  final FakeProcess process;

  @override
  Future<void> addStream(Stream<List<int>> stream) =>
      stream.forEach(process.received.add);

  @override
  Future<void> close() async {
    process.stdinClosed = true;
    final code = process.exitOnClose;
    if (code != null) process.end(code);
  }
}

/// [frames] 16 kHz samples all of [value]: each track's own, so a sample on
/// the wrong track, or from off the record, shows.
Uint8List pcm(int frames, int value) {
  final out = ByteData(frames * 2);
  for (var i = 0; i < frames; i++) {
    out.setInt16(i * 2, value, Endian.little);
  }
  return out.buffer.asUint8List();
}

/// The computer's sound as pactl and ffmpeg would show it, and every program
/// the recorder starts.
class FakeLinuxSound {
  final processes = <FakeProcess>[];
  int _nextPid = 4000;

  String info =
      'Server Name: PulseAudio (on PipeWire 1.4.2)\n'
      'Default Sink: speakers\n'
      'Default Source: mic\n';
  String sourceOutputs = '';
  String sinkInputs = '';
  String sources = '';
  String ffmpegSources = '';
  bool pactlMissing = false;

  /// pactl answers everything but who plays.
  bool sinkInputsFail = false;
  int freeBytes = 1 << 40;

  /// Processes that are Kapy Notes or its children.
  final own = <int>{};

  Future<Process> start(String executable, List<String> arguments) async {
    if (executable == 'pactl' && pactlMissing) {
      throw ProcessException(executable, arguments, 'not found', 2);
    }
    final process = FakeProcess(
      executable,
      arguments,
      _nextPid++,
      exitOnClose: arguments.contains('adts') ? 0 : null,
    );
    processes.add(process);
    if (arguments.contains('pulse')) own.add(process.pid);
    return process;
  }

  Future<ProcessResult> run(String executable, List<String> arguments) async {
    if (executable == 'pactl') {
      if (pactlMissing) {
        throw ProcessException(executable, arguments, 'not found', 2);
      }
      if (sinkInputsFail && arguments.join(' ') == 'list sink-inputs') {
        return ProcessResult(0, 1, '', 'Failure: Not supported');
      }
      final out = switch (arguments.join(' ')) {
        'info' => info,
        'list source-outputs' => sourceOutputs,
        'list sink-inputs' => sinkInputs,
        'list sources' => sources,
        _ => '',
      };
      return ProcessResult(0, 0, out, '');
    }
    return ProcessResult(0, 0, ffmpegSources, '');
  }

  Pulse pulse() => Pulse(run: run, start: start, own: own.contains);

  List<FakeProcess> get encoders =>
      processes.where((p) => p.arguments.contains('adts')).toList();

  FakeProcess encoder(MeetingTrack track, int index) => encoders.singleWhere(
    (p) => p.arguments.last.endsWith(track.segmentName(index)),
  );

  List<FakeProcess> captures(MeetingTrack track) => processes
      .where(
        (p) =>
            p.arguments.contains('pulse') &&
            p.arguments[p.arguments.indexOf('-stream_name') + 1].endsWith(
              track.name,
            ),
      )
      .toList();

  /// The capture of [track] for the current piece.
  FakeProcess capture(MeetingTrack track) => captures(track).last;

  List<FakeProcess> get running =>
      processes.where((p) => p.running && p.executable == 'ffmpeg').toList();

  /// The running `pactl subscribe`s.
  List<FakeProcess> get subscribers =>
      processes.where((p) => p.executable == 'pactl' && p.running).toList();

  /// The sound server says [line] to everything subscribed.
  void serverEvent(String line) {
    for (final subscriber in subscribers) {
      subscriber.say('$line\n'.codeUnits);
    }
  }
}

class FakeSleep implements SleepWatch {
  final _sleeping = StreamController<bool>.broadcast();
  int holds = 0;
  int releases = 0;
  bool held = false;

  /// What was held when each sleep was announced, then released.
  final log = <String>[];

  @override
  Stream<bool> get sleeping => _sleeping.stream;

  @override
  Future<void> hold() async {
    holds++;
    held = true;
  }

  @override
  void release() {
    if (held) releases++;
    held = false;
    log.add('release');
  }

  void sleep() => _sleeping.add(true);
  void wake() => _sleeping.add(false);
}
