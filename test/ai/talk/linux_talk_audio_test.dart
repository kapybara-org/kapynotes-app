import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/talk/linux_talk_audio.dart';

class _Ffmpeg implements Process {
  _Ffmpeg(this.arguments, {int? holdAfter}) : _into = _Into(holdAfter);

  final List<String> arguments;

  /// Stop pulling after this many writes, until [kill]. A ring feeds itself
  /// forever; without this the test never gets a turn to stop it.
  final _Into _into;
  final out = StreamController<List<int>>();
  final _exit = Completer<int>();
  ProcessSignal? killedWith;
  bool get killed => killedWith != null;
  List<List<int>> get written => _into.written;

  @override
  late final IOSink stdin = IOSink(_into);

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
    _into.release();
    if (!_exit.isCompleted) _exit.complete(-9);
    return true;
  }

  /// The process ended on its own, without being killed.
  void ended() {
    if (!_exit.isCompleted) _exit.complete(0);
  }
}

class _Into implements StreamConsumer<List<int>> {
  _Into(this._holdAfter);

  final int? _holdAfter;
  final written = <List<int>>[];
  bool _holding = false;

  void release() => _holding = false;

  @override
  Future<void> addStream(Stream<List<int>> stream) async {
    await for (final chunk in stream) {
      written.add(List<int>.from(chunk));
      final after = _holdAfter;
      if (after != null && written.length >= after) {
        _holding = true;
        while (_holding) {
          await Future<void>.delayed(const Duration(milliseconds: 1));
        }
      }
    }
  }

  @override
  Future<void> close() async {}
}

/// The voice player's arguments, which the ring must use exactly.
const _playerArguments = [
  '-probesize',
  '32',
  '-analyzeduration',
  '0',
  '-f',
  's16le',
  '-ar',
  '24000',
  '-ac',
  '1',
  '-i',
  'pipe:0',
  '-f',
  'pulse',
  '-buffer_duration',
  '100',
  '-name',
  'Kapy Notes',
  'Kapy',
];

void main() {
  late List<_Ffmpeg> started;
  LinuxTalkAudio audio() => LinuxTalkAudio(
    start: (arguments) async {
      final process = _Ffmpeg(arguments);
      started.add(process);
      return process;
    },
    installed: () async => true,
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
        expect(started.single.arguments, _playerArguments);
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

  test('a capture that ends twice closes the stream', () async {
    final it = audio();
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

  test('a capture that will not reopen ends the stream', () async {
    var opens = 0;
    final it = LinuxTalkAudio(
      start: (arguments) async {
        opens++;
        if (opens > 1) throw StateError('no microphone');
        final process = _Ffmpeg(arguments);
        started.add(process);
        return process;
      },
      installed: () async => true,
    );
    final sound = await it.hear();
    var done = false;
    sound.listen((_) {}, onDone: () => done = true);
    await started.single.out.close();
    await pumpEventQueue();
    expect(done, isTrue);
    await it.close();
  });

  test(
    'a frame from the reopened capture lets a later end try once more',
    () async {
      final it = audio();
      final sound = await it.hear();
      var done = false;
      sound.listen((_) {}, onDone: () => done = true);
      await started.first.out.close();
      await pumpEventQueue();
      expect(started, hasLength(2));
      started.last.out.add([1]);
      await pumpEventQueue();
      await started.last.out.close();
      await pumpEventQueue();
      expect(started, hasLength(3));
      expect(done, isFalse);
      await started.last.out.close();
      await pumpEventQueue();
      expect(done, isTrue);
      await it.close();
    },
  );

  test('carryOn stays true and does not open the microphone again', () async {
    final it = audio();
    await it.hear();
    expect(await it.carryOn(), isTrue);
    expect(started, hasLength(1));
    started.single.kill();
    await pumpEventQueue();
    expect(await it.carryOn(), isTrue);
    expect(started, hasLength(1));
    await it.close();
  });

  test(
    'the ring uses the voice player, with no stream loop, and is written more than once',
    () async {
      final it = LinuxTalkAudio(
        start: (arguments) async {
          final process = _Ffmpeg(arguments, holdAfter: 2);
          started.add(process);
          return process;
        },
        installed: () async => true,
      );
      it.ring(Uint8List.fromList([1, 2, 3, 4]));
      final until = DateTime.now().add(const Duration(seconds: 2));
      while (started.isEmpty || started.single.written.length < 2) {
        expect(
          DateTime.now().isBefore(until),
          isTrue,
          reason: 'the ring was not written again',
        );
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
      expect(started.single.arguments, _playerArguments);
      expect(started.single.arguments, isNot(contains('-stream_loop')));
      it.ring(null);
      await pumpEventQueue();
      expect(started.single.killedWith, ProcessSignal.sigkill);
      expect(started.single.written.length, greaterThan(1));
    },
  );

  test(
    'a player that has exited is forgotten, so the next voice starts another',
    () async {
      final it = audio();
      it.play(1, Uint8List(480));
      await pumpEventQueue();
      expect(started, hasLength(1));
      expect(started.single.killed, isFalse);
      started.single.ended();
      await pumpEventQueue();
      it.play(1, Uint8List(480));
      await pumpEventQueue();
      expect(started, hasLength(2));
      expect(started.first.killed, isFalse);
      expect(started.last.written, isNotEmpty);
    },
  );
}
