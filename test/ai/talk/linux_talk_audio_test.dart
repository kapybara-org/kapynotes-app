import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/talk/linux_talk_audio.dart';

class _Ffmpeg implements Process {
  _Ffmpeg(this.arguments);

  final List<String> arguments;
  final out = StreamController<List<int>>();
  final written = <List<int>>[];
  final _exit = Completer<int>();
  ProcessSignal? killedWith;
  bool get killed => killedWith != null;

  @override
  late final IOSink stdin = IOSink(_Into(written));

  @override
  Stream<List<int>> get stdout => out.stream;

  @override
  Stream<List<int>> get stderr => const Stream.empty();

  @override
  Future<int> get exitCode => _exit.future;

  @override
  int get pid => 0;

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    killedWith = signal;
    if (!_exit.isCompleted) _exit.complete(-9);
    return true;
  }
}

class _Into implements StreamConsumer<List<int>> {
  _Into(this.written);
  final List<List<int>> written;

  @override
  Future<void> addStream(Stream<List<int>> stream) =>
      stream.forEach(written.add);

  @override
  Future<void> close() async {}
}

void main() {
  late List<_Ffmpeg> started;
  LinuxTalkAudio audio() => LinuxTalkAudio(
    start: (arguments) async {
      final process = _Ffmpeg(arguments);
      started.add(process);
      return process;
    },
    installed: () async => true,
    defaults: () async => null,
    events: () => const Stream.empty(),
  );

  setUp(() => started = []);

  test('hears the default source at 16 kHz in 20 ms pieces', () async {
    final it = audio();
    final sound = await it.hear();
    final heard = <Uint8List>[];
    sound.listen(heard.add);
    started.single.out.add([1, 2, 3, 4]);
    await pumpEventQueue();
    expect(heard.single, [1, 2, 3, 4]);
    final arguments = started.single.arguments;
    expect(arguments, containsAllInOrder(['-f', 'pulse']));
    expect(
      arguments,
      containsAllInOrder(['-sample_rate', '16000', '-channels', '1']),
    );
    expect(arguments, containsAllInOrder(['-fragment_size', '640']));
  });

  test(
    'plays a turn through one player, and a cut-in stops it there and says how much was heard',
    () {
      fakeAsync((async) {
        final it = audio();
        // A second of voice, in two halves.
        it.play(1, Uint8List(24000));
        it.play(1, Uint8List(24000));
        async.flushMicrotasks();
        expect(started, hasLength(1));
        expect(
          started.single.arguments,
          containsAllInOrder(['-ar', '24000', '-i', 'pipe:0', '-f', 'pulse']),
        );
        async.flushMicrotasks();
        expect(it.playing, isTrue);
        async.elapse(const Duration(milliseconds: 600));
        Duration? heard;
        it.stop(1).then((value) => heard = value);
        async.flushMicrotasks();
        expect(heard, const Duration(milliseconds: 500));
        // At once, not after playing out what it has read.
        expect(started.single.killedWith, ProcessSignal.sigkill);
        expect(it.playing, isFalse);
        // The next turn starts a player of its own.
        it.play(2, Uint8List(4800));
        async.flushMicrotasks();
        expect(started, hasLength(2));
        async.elapse(const Duration(seconds: 2));
        expect(it.playing, isFalse);
        // 100 ms of voice, all of it heard by now, less what the player held.
        it.stop(2).then((value) => heard = value);
        async.flushMicrotasks();
        expect(heard, Duration.zero);
      }, initialTime: DateTime(2026, 12, 26));
    },
  );

  test('a player still starting when the turn is stopped is let go', () async {
    final starting = Completer<Process>();
    final made = <_Ffmpeg>[];
    final it = LinuxTalkAudio(
      start: (arguments) {
        final process = _Ffmpeg(arguments);
        made.add(process);
        return starting.future;
      },
      installed: () async => true,
    );
    it.play(1, Uint8List(480));
    unawaited(it.stop(1));
    starting.complete(made.single);
    await pumpEventQueue();
    expect(made.single.killed, isTrue);
    expect(made.single.written, isEmpty);
  });

  test('closing ends both', () async {
    final it = audio();
    await it.hear();
    it.play(1, Uint8List(480));
    await pumpEventQueue();
    await it.close();
    expect(started.every((process) => process.killed), isTrue);
    expect(started.last.killedWith, ProcessSignal.sigkill);
  });

  test('a new default source is opened onto the same stream', () async {
    final events = StreamController<String>();
    var info = 'Default Sink: speakers\nDefault Source: mic-a\n';
    final it = LinuxTalkAudio(
      start: (arguments) async {
        final process = _Ffmpeg(arguments);
        started.add(process);
        return process;
      },
      installed: () async => true,
      defaults: () async => info,
      events: () => events.stream,
    );
    final sound = await it.hear();
    final heard = <Uint8List>[];
    sound.listen(heard.add);
    started.first.out.add([1]);
    await pumpEventQueue();
    info = 'Default Sink: speakers\nDefault Source: mic-b\n';
    events.add("Event 'change' on server #0");
    await pumpEventQueue();
    expect(started, hasLength(2));
    expect(started.first.killed, isTrue);
    expect(started.last.arguments, contains('default'));
    started.last.out.add([2]);
    await pumpEventQueue();
    expect(heard, [
      [1],
      [2],
    ]);
    await it.close();
    await events.close();
  });

  test('a new default sink restarts the player and the ring', () async {
    final events = StreamController<String>();
    var info = 'Default Sink: speakers\nDefault Source: mic-a\n';
    final it = LinuxTalkAudio(
      start: (arguments) async {
        final process = _Ffmpeg(arguments);
        started.add(process);
        return process;
      },
      installed: () async => true,
      defaults: () async => info,
      events: () => events.stream,
    );
    await it.hear();
    it.ring(Uint8List(48));
    it.play(1, Uint8List(48));
    await pumpEventQueue();
    final before = started.length;
    expect(before, greaterThan(1));
    info = 'Default Sink: headphones\nDefault Source: mic-a\n';
    events.add("Event 'change' on sink #1");
    await pumpEventQueue();
    expect(started.length, greaterThan(before));
    expect(
      started.where((process) => process.killed).length,
      greaterThanOrEqualTo(2),
    );
    expect(started.last.arguments, contains('-stream_loop'));
    await it.close();
    await events.close();
  });

  test('a microphone that will not reopen ends the stream', () async {
    final events = StreamController<String>();
    var info = 'Default Sink: speakers\nDefault Source: mic-a\n';
    var fail = false;
    final it = LinuxTalkAudio(
      start: (arguments) async {
        if (fail && arguments.contains('default')) {
          throw StateError('no microphone');
        }
        final process = _Ffmpeg(arguments);
        started.add(process);
        return process;
      },
      installed: () async => true,
      defaults: () async => info,
      events: () => events.stream,
    );
    final sound = await it.hear();
    var done = false;
    sound.listen((_) {}, onDone: () => done = true);
    fail = true;
    info = 'Default Sink: speakers\nDefault Source: mic-b\n';
    events.add("Event 'change' on server #0");
    await pumpEventQueue();
    expect(done, isTrue);
    await it.close();
    await events.close();
  });

  test('a capture that ends twice closes the stream', () async {
    final it = LinuxTalkAudio(
      start: (arguments) async {
        final process = _Ffmpeg(arguments);
        started.add(process);
        return process;
      },
      installed: () async => true,
      defaults: () async => 'Default Sink: speakers\nDefault Source: mic-a\n',
      events: () => const Stream.empty(),
    );
    final sound = await it.hear();
    var done = false;
    sound.listen((_) {}, onDone: () => done = true);
    await started.first.out.close();
    await pumpEventQueue();
    expect(started, hasLength(2));
    expect(done, isFalse);
    await started.last.out.close();
    await pumpEventQueue();
    expect(done, isTrue);
    await it.close();
  });

  test('carryOn opens the microphone again', () async {
    final it = LinuxTalkAudio(
      start: (arguments) async {
        final process = _Ffmpeg(arguments);
        started.add(process);
        return process;
      },
      installed: () async => true,
      defaults: () async => 'Default Sink: speakers\nDefault Source: mic-a\n',
      events: () => const Stream.empty(),
    );
    await it.hear();
    final first = started.single;
    first.kill();
    await pumpEventQueue();
    expect(await it.carryOn(), isTrue);
    expect(started, hasLength(2));
    expect(first.killed, isTrue);
    await it.close();
  });

  test('pactl keeps the sound server and speaks C', () {
    final env = pactlEnvironment({
      'PULSE_SERVER': 'unix:/tmp/kapy-pulse',
      'XDG_RUNTIME_DIR': '/run/user/1',
      'LC_ALL': 'en_US.UTF-8',
      'LANG': 'en_US.UTF-8',
      'PATH': '/usr/bin',
    });
    expect(env['PULSE_SERVER'], 'unix:/tmp/kapy-pulse');
    expect(env['XDG_RUNTIME_DIR'], '/run/user/1');
    expect(env['PATH'], '/usr/bin');
    expect(env['LC_ALL'], 'C');
    expect(env['LANG'], 'C');
  });
}
