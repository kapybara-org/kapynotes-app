import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/audio/adts.dart';
import 'package:kapy_notes/audio/audio_decode.dart';
import 'package:kapy_notes/audio/in_app_sound.dart';
import 'package:kapy_notes/audio/mp4_duration.dart';
import 'package:kapy_notes/audio/live_text.dart';
import 'package:kapy_notes/audio/recording_controls.dart';
import 'package:kapy_notes/audio/voice_recorder.dart';
import 'package:kapy_notes/audio/voice_recording_controller.dart';
import 'package:kapy_notes/core/platform.dart';

/// A closed MPEG-4 file whose `mvhd` says [durationMs].
///
/// `0xFFFFFFFF` is the unread duration a writer leaves when it never filled
/// the header in, which [mp4DurationMs] treats as unreadable.
Uint8List _closedFor(int durationMs) {
  List<int> box(String type, List<int> payload) {
    final size = ByteData(4)..setUint32(0, 8 + payload.length);
    return [...size.buffer.asUint8List(), ...type.codeUnits, ...payload];
  }

  final mvhd = ByteData(20);
  mvhd.setUint32(12, 1000);
  mvhd.setUint32(16, durationMs);
  return Uint8List.fromList([
    ...box('ftyp', List.filled(8, 0)),
    ...box('mdat', List.filled(16, 7)),
    ...box('moov', box('mvhd', mvhd.buffer.asUint8List())),
  ]);
}

/// A closed MPEG-4 file whose `mvhd` duration was never written.
Uint8List _closedUnreadable() => _closedFor(0xFFFFFFFF);

/// A backend with no microphone in it.
///
/// Writes real bytes to the real path it is given, because the controller
/// reads the file back to find the duration — a fake that wrote nothing would
/// silently exercise only the fallback path.
class FakeVoiceRecorder implements VoiceRecorderBackend {
  FakeVoiceRecorder({
    this.permitted = true,
    this.microphone = true,
    this.bytes,
    this.writesFile = true,
  });

  bool permitted;

  /// Whether the computer has a microphone at all.
  bool microphone;

  /// Whether `start` puts real bytes on disk. Off for the clock tests, which
  /// run inside `fakeAsync` where real file I/O would never complete.
  bool writesFile;

  /// What `start` leaves on disk. Null means "a real 5-second recording".
  List<int>? bytes;

  /// Holds `start` until completed: a microphone slow to deliver its first
  /// samples, as Linux waits for.
  Completer<void>? startGate;

  String? startedAt;

  /// Whether the app had said it records when the microphone was opened.
  bool? toldAtStart;
  bool cancelled = false;
  bool stopped = false;
  bool disposed = false;
  int pauses = 0;
  int resumes = 0;

  final amplitudes = StreamController<double>.broadcast();
  final pausedStates = StreamController<bool>.broadcast();

  @override
  Future<bool> hasPermission() async => permitted;

  @override
  Future<bool> hasMicrophone() async => microphone;

  @override
  Future<void> start(String path) async {
    startedAt = path;
    toldAtStart = inAppSound.recording.value;
    await startGate?.future;
    if (writesFile) await File(path).writeAsBytes(bytes ?? _fixture());
  }

  static List<int> _fixture() =>
      File('test/fixtures/tone_5s.m4a').readAsBytesSync();

  @override
  Future<void> pause() async => pauses++;

  @override
  Future<void> resume() async => resumes++;

  @override
  Future<String?> stop() async {
    stopped = true;
    return startedAt;
  }

  @override
  Future<void> cancel() async => cancelled = true;

  @override
  Stream<double> get amplitude => amplitudes.stream;

  @override
  Stream<bool> get paused => pausedStates.stream;

  @override
  Future<void> dispose() async {
    disposed = true;
    await amplitudes.close();
    await pausedStates.close();
  }
}

/// The notification or Live Activity, as a list of what it was asked to show.
class FakeRecordingControls implements RecordingControls {
  final calls = <String>[];
  Duration? elapsed;
  bool live = false;
  String? phrase;
  String? heard;
  LivePair? pair;
  Future<bool> Function(RecordingCommand command)? _onCommand;

  @override
  set onCommand(Future<bool> Function(RecordingCommand command)? handler) =>
      _onCommand = handler;

  /// A press on one of its buttons.
  Future<bool> press(RecordingCommand command) async =>
      await _onCommand?.call(command) ?? false;

  @override
  Future<void> prepare() async => calls.add('prepare');

  @override
  Future<void> show({
    required Duration elapsed,
    required bool paused,
    required bool interrupted,
    bool live = false,
    String? phrase,
    String? heard,
    LivePair? pair,
  }) async {
    this.elapsed = elapsed;
    this.live = live;
    this.phrase = phrase;
    this.heard = heard;
    this.pair = pair;
    calls.add(
      paused
          ? 'show paused'
          : interrupted
          ? 'show interrupted'
          : 'show',
    );
  }

  @override
  Future<void> hide() async => calls.add('hide');
}

/// Controls whose question is answered only when [_answer] completes: a
/// dialog left up, or a platform that never replies.
/// A backend whose look for a microphone fails rather than answering.
class _MicrophoneUnknown extends FakeVoiceRecorder {
  @override
  Future<bool> hasMicrophone() async => throw StateError('no answer');
}

class _UnansweredControls extends FakeRecordingControls {
  _UnansweredControls(this._answer);

  final Future<void> _answer;

  @override
  Future<void> prepare() => _answer;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory temp;
  late FakeVoiceRecorder recorder;
  late VoiceRecordingController controller;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('kapy-voice-test');
    recorder = FakeVoiceRecorder();
    controller = VoiceRecordingController(
      recorder: recorder,
      tempDirectory: temp,
      // A file that is already closed is read at once. This only bounds the
      // tests where it never becomes readable.
      fileReadyLimit: const Duration(milliseconds: 400),
    );
  });

  tearDown(() async {
    controller.dispose();
    if (await temp.exists()) await temp.delete(recursive: true);
  });

  test('a refused microphone starts nothing', () async {
    recorder.permitted = false;
    expect(await controller.start(noteId: 'n1'), isFalse);
    expect(controller.session, isNull);
    expect(recorder.startedAt, isNull);
  });

  test('the path ends in .m4a, which is what Windows muxes from', () async {
    await controller.start(noteId: 'n1');
    expect(recorder.startedAt, endsWith('.m4a'));
  });

  test('stop reports the duration from the file, not the timer', () async {
    await controller.start(noteId: 'n1');
    final result = await controller.stop();
    expect(result, isNotNull);
    // The timer never ticked; the header says five seconds.
    expect(result!.duration.inMilliseconds, closeTo(5000, 200));
    expect(result.peaks, hasLength(100));
    expect(controller.session, isNull);
  });

  test('a mis-tap shorter than a second is thrown away', () async {
    recorder.bytes = List.filled(64, 9);
    await controller.start(noteId: 'n1');
    final result = await controller.stop();
    expect(result, isNull);
    expect(await File(recorder.startedAt!).exists(), isFalse);
  });

  group('a file that is not ready when Stop returns (KAP-1114)', () {
    final tone = File('test/fixtures/tone_5s.m4a').readAsBytesSync();

    File markerOf(String audioPath) =>
        File(audioPath.replaceFirst(RegExp(r'\.m4a$'), '.json'));

    /// Replaces the file [after] Stop has already been asked, as the Mac
    /// recorder does when it returns the path before the file is closed.
    void finishLate(String path, List<int> bytes) {
      unawaited(
        Future<void>.delayed(const Duration(milliseconds: 40), () {
          File(path).writeAsBytesSync(bytes);
        }),
      );
    }

    test('a file that appears after Stop is kept', () async {
      await controller.start(noteId: 'n1');
      // Past a second, so this is a recording worth keeping. A mis-tap does
      // not wait for a file that is still being closed.
      await Future<void>.delayed(const Duration(milliseconds: 1100));
      final path = recorder.startedAt!;
      await File(path).delete();
      finishLate(path, tone);

      final result = await controller.stop();

      expect(result, isNotNull);
      expect(result!.duration.inMilliseconds, closeTo(5000, 200));
      expect(markerOf(path).existsSync(), isFalse);
      expect(controller.leftUnread, isFalse);
    });

    test('a file that is empty at first is kept once it has bytes', () async {
      await controller.start(noteId: 'n1');
      await Future<void>.delayed(const Duration(milliseconds: 1100));
      final path = recorder.startedAt!;
      await File(path).writeAsBytes([]);
      finishLate(path, tone);

      final result = await controller.stop();

      expect(result, isNotNull);
      expect(result!.duration.inMilliseconds, closeTo(5000, 200));
      expect(await File(path).exists(), isTrue);
    });

    test('a length that cannot be read at first is read once it can', () async {
      await controller.start(noteId: 'n1');
      await Future<void>.delayed(const Duration(milliseconds: 1100));
      final path = recorder.startedAt!;
      await File(path).writeAsBytes([1, 2, 3, 4, 5]);
      finishLate(path, tone);

      final result = await controller.stop();

      expect(result, isNotNull);
      // The timer ran just over a second. Only the finished file says five.
      expect(result!.duration.inMilliseconds, closeTo(5000, 200));
    });

    test('a closed file whose length cannot be read is kept at once', () async {
      // A moov box means the file is closed. Its timing can still be
      // unreadable, and waiting out the limit will not grow a header that
      // is already there. The timer's length is what is delivered.
      final own = FakeVoiceRecorder();
      final slow = VoiceRecordingController(
        recorder: own,
        tempDirectory: temp,
        fileReadyLimit: const Duration(seconds: 2),
      );
      try {
        await slow.start(noteId: 'n1');
        own.amplitudes.add(-20);
        await pumpEventQueue();
        await Future<void>.delayed(const Duration(milliseconds: 1100));
        final path = own.startedAt!;
        final closed = _closedUnreadable();
        expect(mp4HasMoov(closed), isTrue);
        expect(mp4DurationMs(closed), isNull);
        await File(path).writeAsBytes(closed);

        final started = DateTime.now();
        final result = await slow.stop();
        final waited = DateTime.now().difference(started);

        expect(result, isNotNull);
        expect(
          result!.duration,
          greaterThanOrEqualTo(VoiceRecordingController.minimumKept),
        );
        expect(result.duration, lessThan(const Duration(seconds: 4)));
        expect(slow.leftUnread, isFalse);
        expect(markerOf(path).existsSync(), isFalse);
        expect(File(path).existsSync(), isTrue);
        expect(waited, lessThan(const Duration(milliseconds: 500)));
      } finally {
        slow.dispose();
      }
    });

    test(
      'a closed file whose header is under a second is delivered at Stop',
      () async {
        // A readable length means the file is closed. Leaving it for the next
        // open would delete it there, after the person was told it would be
        // tried again. The header's length is what is delivered.
        VoiceRecordingResult? delivered;
        controller.onFinished = (result, noteId) async => delivered = result;
        await controller.start(noteId: 'n1');
        recorder.amplitudes.add(-20);
        await pumpEventQueue();
        await Future<void>.delayed(const Duration(milliseconds: 1100));
        final path = recorder.startedAt!;
        final closed = _closedFor(500);
        expect(mp4DurationMs(closed), 500);
        await File(path).writeAsBytes(closed);

        expect(
          await controller.finishRecordingAndFlush(discardSilent: true),
          isFalse,
        );

        expect(delivered, isNotNull);
        expect(delivered!.duration, const Duration(milliseconds: 500));
        expect(controller.leftUnread, isFalse);
        expect(File(path).existsSync(), isTrue);
        expect(markerOf(path).existsSync(), isFalse);

        await controller.recoverInterrupted();
        expect(delivered!.duration, const Duration(milliseconds: 500));
        expect(File(path).existsSync(), isTrue);
      },
    );

    test(
      'a mis-tap whose header is under a second is still thrown away',
      () async {
        await controller.start(noteId: 'n1');
        recorder.amplitudes.add(-20);
        await pumpEventQueue();
        final path = recorder.startedAt!;
        await File(path).writeAsBytes(_closedFor(500));

        expect(await controller.stop(), isNull);

        expect(controller.leftUnread, isFalse);
        expect(File(path).existsSync(), isFalse);
      },
    );

    test(
      'a second finish during the flush does not say the note was saved',
      () async {
        // Stop clears the session before the file is read, and the flush runs
        // after that. Closing the window in that stretch must wait, not clear
        // the flag and say the note was saved.
        final release = Completer<void>();
        final entered = Completer<void>();
        controller.onFlush = () {
          if (!entered.isCompleted) entered.complete();
          return release.future;
        };
        await controller.start(noteId: 'n1');
        recorder.amplitudes.add(-20);
        await pumpEventQueue();
        await Future<void>.delayed(const Duration(milliseconds: 1100));
        await File(recorder.startedAt!).writeAsBytes([1, 2, 3, 4, 5]);

        final first = controller.finishRecordingAndFlush(discardSilent: true);
        await entered.future;
        expect(controller.leftUnread, isTrue);

        final second = controller.finishRecordingAndFlush();
        expect(controller.leftUnread, isTrue);
        expect(identical(second, first), isTrue);

        release.complete();
        expect(await first, isFalse);
        expect(await second, isFalse);
        expect(controller.leftUnread, isTrue);
      },
    );

    test('a quiet recording nobody discarded is kept when its file is not '
        'closed', () async {
      await controller.start(noteId: 'n1');
      recorder.amplitudes.add(-160);
      await pumpEventQueue();
      await Future<void>.delayed(const Duration(milliseconds: 1100));
      final path = recorder.startedAt!;
      await File(path).writeAsBytes([1, 2, 3, 4, 5]);

      expect(await controller.stop(), isNull);

      expect(controller.leftUnread, isTrue);
      expect(File(path).existsSync(), isTrue);
      expect(markerOf(path).existsSync(), isTrue);
    });

    test('a quiet recording the person discarded is still thrown away when '
        'its file is not closed', () async {
      await controller.start(noteId: 'n1');
      recorder.amplitudes.add(-160);
      await pumpEventQueue();
      await Future<void>.delayed(const Duration(milliseconds: 1100));
      final path = recorder.startedAt!;
      await File(path).writeAsBytes([1, 2, 3, 4, 5]);

      expect(await controller.stop(discardSilent: true), isNull);

      expect(controller.leftUnread, isFalse);
      expect(File(path).existsSync(), isFalse);
      expect(markerOf(path).existsSync(), isFalse);
    });

    test('a file that never comes is not deleted, and the next launch can '
        'try again', () async {
      var delivered = 0;
      controller.onFinished = (result, noteId) async => delivered++;
      await controller.start(noteId: 'n1');
      recorder.amplitudes.add(-20);
      await pumpEventQueue();
      await Future<void>.delayed(const Duration(milliseconds: 1100));
      final path = recorder.startedAt!;
      await File(path).delete();

      expect(
        await controller.finishRecordingAndFlush(discardSilent: true),
        isFalse,
      );

      expect(delivered, 0);
      expect(controller.leftUnread, isTrue);
      expect(markerOf(path).existsSync(), isTrue);
      expect(jsonDecode(markerOf(path).readAsStringSync()), {'noteId': 'n1'});

      File(path).writeAsBytesSync(tone);
      await controller.recoverInterrupted();
      expect(delivered, 1);
      expect(markerOf(path).existsSync(), isFalse);
    });
  });

  test('cancel deletes the file and keeps nothing', () async {
    await controller.start(noteId: 'n1');
    final path = recorder.startedAt!;
    await controller.cancel();
    expect(recorder.cancelled, isTrue);
    expect(controller.session, isNull);
    expect(await File(path).exists(), isFalse);
  });

  test('a pause the user asked for reads as paused', () async {
    await controller.start(noteId: 'n1');
    await controller.pause();
    expect(controller.session!.paused, isTrue);
    expect(controller.session!.interrupted, isFalse);
    expect(recorder.pauses, 1);

    await controller.resume();
    expect(controller.session!.paused, isFalse);
    expect(recorder.resumes, 1);
  });

  test('a pause nobody asked for reads as interrupted', () async {
    // A phone call. The user has to press resume, so it cannot look the same
    // as a pause they chose.
    await controller.start(noteId: 'n1');
    recorder.pausedStates.add(true);
    await pumpEventQueue();
    expect(controller.session!.interrupted, isTrue);
    expect(controller.session!.paused, isFalse);
  });

  test('a backend pause during a user pause is not an interruption', () async {
    await controller.start(noteId: 'n1');
    await controller.pause();
    recorder.pausedStates.add(true);
    await pumpEventQueue();
    expect(controller.session!.interrupted, isFalse);
  });

  test('amplitudes become peaks, and are ignored while paused', () async {
    await controller.start(noteId: 'n1');
    recorder.amplitudes.add(0);
    await pumpEventQueue();
    expect(controller.session!.level, 1);
    expect(controller.session!.sampleSequence, 1);

    await controller.pause();
    recorder.amplitudes.add(0);
    await pumpEventQueue();
    expect(controller.session!.level, 0);
    expect(controller.session!.sampleSequence, 1);
  });

  group('a silent microphone (KAP-424)', () {
    const silence = -160.0;

    /// One level a tenth of a second, as every backend reports them.
    Future<void> hear(Iterable<double> levels) async {
      for (final level in levels) {
        recorder.amplitudes.add(level);
      }
      await pumpEventQueue();
    }

    test('a recording that never had a sound is not kept', () async {
      var delivered = 0;
      controller.onFinished = (result, noteId) async => delivered++;
      await controller.start(noteId: 'n1');
      final path = recorder.startedAt!;
      await hear(List.filled(50, silence));

      expect(
        await controller.finishRecordingAndFlush(discardSilent: true),
        isTrue,
      );
      expect(delivered, 0);
      expect(await File(path).exists(), isFalse);
      expect(controller.session, isNull);
    });

    test('a silent Stop answers without a file, inside a second', () async {
      // The menu bar's recorder fake writes no file. A person who pressed
      // Stop on a silent microphone must not wait out the file limit.
      final own = FakeVoiceRecorder(writesFile: false);
      final slow = VoiceRecordingController(
        recorder: own,
        tempDirectory: temp,
        fileReadyLimit: const Duration(seconds: 5),
      );
      try {
        await slow.start(noteId: 'n1');
        own.amplitudes.add(silence);
        await pumpEventQueue();
        await Future<void>.delayed(const Duration(milliseconds: 1100));
        final path = own.startedAt!;
        final marker = File(path.replaceFirst(RegExp(r'\.m4a$'), '.json'));
        expect(marker.existsSync(), isTrue);
        expect(File(path).existsSync(), isFalse);

        final started = DateTime.now();
        final answered = await slow.finishRecordingAndFlush(
          discardSilent: true,
        );
        final waited = DateTime.now().difference(started);

        expect(answered, isTrue);
        expect(slow.leftUnread, isFalse);
        expect(marker.existsSync(), isFalse);
        expect(waited, lessThan(const Duration(seconds: 1)));
      } finally {
        slow.dispose();
      }
    });

    test('nor is one whose only noise is a step or two of dither', () async {
      await controller.start(noteId: 'n1');
      final path = recorder.startedAt!;
      // One and two steps of a 16-bit sample.
      await hear([for (var i = 0; i < 50; i++) i.isEven ? -90.3 : -84.3]);

      expect(await controller.stop(discardSilent: true), isNull);
      expect(await File(path).exists(), isFalse);
    });

    test('a quiet room is sound, and is kept', () async {
      var delivered = 0;
      controller.onFinished = (result, noteId) async => delivered++;
      await controller.start(noteId: 'n1');
      // A laptop's microphone in a quiet room, at its quietest.
      await hear([for (var i = 0; i < 50; i++) -74.0 + (i % 5)]);

      expect(
        await controller.finishRecordingAndFlush(discardSilent: true),
        isFalse,
      );
      expect(delivered, 1);
    });

    test('one sound anywhere in it keeps the recording', () async {
      await controller.start(noteId: 'n1');
      await hear([
        ...List.filled(40, silence),
        -30,
        ...List.filled(40, silence),
      ]);

      expect(await controller.stop(discardSilent: true), isNotNull);
    });

    test('levels that never arrive keep the recording', () async {
      // A backend whose levels do not reach us says nothing about the sound,
      // and a real recording is not thrown away on a guess.
      var delivered = 0;
      controller.onFinished = (result, noteId) async => delivered++;
      await controller.start(noteId: 'n1');

      expect(
        await controller.finishRecordingAndFlush(discardSilent: true),
        isFalse,
      );
      expect(delivered, 1);
    });

    test('an ending nobody pressed Stop for keeps even silence', () async {
      // Quitting, the thirty-minute cap, Stop on a phone's notification: no
      // one is there to be told why a recording went missing, so it stays.
      var delivered = 0;
      controller.onFinished = (result, noteId) async => delivered++;
      await controller.start(noteId: 'n1');
      await hear(List.filled(50, silence));

      expect(await controller.finishRecordingAndFlush(), isFalse);
      expect(delivered, 1);
    });

    test('levels heard while paused do not count', () async {
      await controller.start(noteId: 'n1');
      await hear(List.filled(20, silence));
      await controller.pause();
      await hear([-20]);
      await controller.resume();

      expect(await controller.stop(discardSilent: true), isNull);
    });
  });

  test('the bar does not say it is recording until the microphone has '
      'started', () async {
    final gate = recorder.startGate = Completer<void>();
    final started = controller.start(noteId: 'n1');
    await pumpEventQueue();
    expect(controller.session!.starting, isTrue);

    gate.complete();
    expect(await started, isTrue);
    expect(controller.session!.starting, isFalse);
  });

  test('Discard while it is still starting ends the recording once the '
      'microphone has started, and leaves nothing to deliver', () async {
    final gate = recorder.startGate = Completer<void>();
    final started = controller.start(noteId: 'n1');
    await pumpEventQueue();
    expect(controller.session!.starting, isTrue);
    await controller.cancel();
    expect(controller.isRecording, isFalse);

    gate.complete();
    await started;
    expect(controller.isRecording, isFalse);
    expect(recorder.cancelled, isTrue);
    expect(
      temp
          .listSync()
          .map((entity) => entity.path)
          .where((path) => path.contains('voice-')),
      isEmpty,
      reason: 'a file or marker left for the next launch to deliver',
    );
    // Nothing goes on counting behind it.
    recorder.amplitudes.add(-20);
    await pumpEventQueue();
    expect(controller.session, isNull);
  });

  group('a call with Kapy gives way', () {
    test('from before the microphone opens until it is let go, a pause '
        'too', () async {
      expect(await controller.start(noteId: 'n1'), isTrue);
      expect(recorder.toldAtStart, isTrue);
      await controller.pause();
      await pumpEventQueue();
      expect(inAppSound.recording.value, isTrue);
      await controller.resume();
      expect(await controller.stop(), isNotNull);
      await pumpEventQueue();
      expect(inAppSound.recording.value, isFalse);
    });

    test('until a discarded one is gone', () async {
      await controller.start(noteId: 'n1');
      await controller.cancel();
      await pumpEventQueue();
      expect(inAppSound.recording.value, isFalse);
    });

    test('until one discarded while it was starting has let go', () async {
      final gate = recorder.startGate = Completer<void>();
      final started = controller.start(noteId: 'n1');
      await pumpEventQueue();
      await controller.cancel();
      await pumpEventQueue();
      expect(inAppSound.recording.value, isTrue);
      gate.complete();
      await started;
      await pumpEventQueue();
      expect(inAppSound.recording.value, isFalse);
    });

    test('and not for one that is refused or fails to start', () async {
      recorder.permitted = false;
      await controller.start(noteId: 'n1');
      expect(inAppSound.recording.value, isFalse);

      recorder.permitted = true;
      final gate = recorder.startGate = Completer<void>();
      final started = controller.start(noteId: 'n1');
      await pumpEventQueue();
      expect(inAppSound.recording.value, isTrue);
      gate.completeError(StateError('busy'));
      expect(await started, isFalse);
      await pumpEventQueue();
      expect(inAppSound.recording.value, isFalse);
    });
  });

  test('a recording started again while a discarded one is still starting '
      'waits for it, and is left recording', () async {
    final recorder = _LoggedRecorder();
    final controller = VoiceRecordingController(
      recorder: recorder,
      tempDirectory: temp,
    );
    addTearDown(controller.dispose);
    final gate = recorder.startGate = Completer<void>();
    final first = controller.start(noteId: 'n1');
    await pumpEventQueue();
    await controller.cancel();
    recorder.startGate = null;
    final second = controller.start(noteId: 'n2');
    await pumpEventQueue();

    gate.complete();
    await first;
    expect(await second, isTrue);
    expect(controller.isRecording, isTrue);
    expect(controller.session!.noteId, 'n2');
    expect(recorder.log.last, 'start', reason: 'its microphone was ended');
    final heard = controller.session!.sampleSequence;
    recorder.amplitudes.add(-20);
    await pumpEventQueue();
    expect(controller.session!.sampleSequence, heard + 1);
  });

  test('two callers of the finish path share one future', () async {
    // A window close and an app exit can both fire. Running the delivery twice
    // would insert the recording into the note twice.
    var delivered = 0;
    controller.onFinished = (result, noteId) async {
      delivered++;
      await Future<void>.delayed(const Duration(milliseconds: 20));
    };
    await controller.start(noteId: 'n1');
    await Future.wait([
      controller.finishRecordingAndFlush(),
      controller.finishRecordingAndFlush(),
    ]);
    expect(delivered, 1);
  });

  test('finishing with nothing recording resolves at once', () async {
    var delivered = 0;
    controller.onFinished = (result, noteId) async => delivered++;
    await controller.finishRecordingAndFlush();
    expect(delivered, 0);
  });

  test('the recording is delivered to the note it started in', () async {
    String? landedIn;
    controller.onFinished = (result, noteId) async => landedIn = noteId;
    await controller.start(noteId: 'first');
    await controller.finishRecordingAndFlush();
    expect(landedIn, 'first');
  });

  test('the stores are flushed after delivery, not before', () async {
    final order = <String>[];
    controller.onFinished = (result, noteId) async => order.add('deliver');
    controller.onFlush = () async => order.add('flush');
    await controller.start(noteId: 'n1');
    await controller.finishRecordingAndFlush();
    expect(order, ['deliver', 'flush']);
  });

  test('a failing delivery still flushes', () async {
    final order = <String>[];
    controller.onFinished = (result, noteId) async => throw StateError('nope');
    controller.onFlush = () async => order.add('flush');
    await controller.start(noteId: 'n1');
    await controller.finishRecordingAndFlush();
    expect(order, ['flush']);
  });

  test('a backend that cannot tell whether there is a microphone lets the '
      'recording try', () async {
    final controller = VoiceRecordingController(
      recorder: _MicrophoneUnknown(),
      tempDirectory: temp,
    );
    addTearDown(controller.dispose);
    expect(await controller.hasMicrophone(), isTrue);
  });

  test('the sweep removes stray recordings, and only old ones', () async {
    final old = File('${temp.path}/voice-old.m4a')..writeAsBytesSync([1]);
    final fresh = File('${temp.path}/voice-fresh.m4a')..writeAsBytesSync([1]);
    final other = File('${temp.path}/notes-export.zip')..writeAsBytesSync([1]);
    old.setLastModifiedSync(DateTime.now().subtract(const Duration(hours: 2)));

    await VoiceRecordingController.sweepTempFiles(directory: temp);

    expect(await old.exists(), isFalse);
    expect(await fresh.exists(), isTrue);
    expect(await other.exists(), isTrue);
  });

  test('the sweep removes a stray phone recording no note claims', () async {
    final stray = File('${temp.path}/voice-old.aac')..writeAsBytesSync([1]);
    final claimed = File('${temp.path}/voice-kept.aac')..writeAsBytesSync([1]);
    File('${temp.path}/voice-kept.json').writeAsStringSync('{"noteId":"n1"}');
    for (final file in [stray, claimed]) {
      file.setLastModifiedSync(
        DateTime.now().subtract(const Duration(hours: 2)),
      );
    }

    await VoiceRecordingController.sweepTempFiles(directory: temp);

    expect(await stray.exists(), isFalse);
    expect(await claimed.exists(), isTrue);
  });

  group('durationFor', () {
    test('the header wins over the timer, even when they disagree', () {
      final bytes = File('test/fixtures/tone_5s.m4a').readAsBytesSync();
      final duration = VoiceRecordingController.durationFor(
        bytes,
        const Duration(minutes: 9),
      );
      expect(duration.inMilliseconds, closeTo(5000, 200));
    });

    test('an unreadable header falls back to the timer', () {
      // A recording with a header we cannot parse is still a recording.
      final duration = VoiceRecordingController.durationFor(
        Uint8List.fromList(List.filled(64, 9)),
        const Duration(seconds: 12),
      );
      expect(duration, const Duration(seconds: 12));
    });
  });

  group('the clock', () {
    /// Runs [body] against a controller whose timers are under our control,
    /// so the thirty-minute cap costs a microsecond instead of half an hour.
    void withClock(
      void Function(FakeAsync async, VoiceRecordingController c) body, {
      bool dispose = true,
    }) {
      FakeAsync().run((async) {
        final recorder = FakeVoiceRecorder(writesFile: false);
        final controller = VoiceRecordingController(
          recorder: recorder,
          tempDirectory: temp,
          // No file is written here, and a real wait cannot run on this clock.
          fileReadyLimit: Duration.zero,
        );
        controller.start(noteId: 'n1');
        async.flushMicrotasks();
        body(async, controller);
        // A test that left a finish in flight keeps the controller: disposing
        // it here would tear it down inside its own await.
        if (dispose) controller.dispose();
      });
    }

    test('elapsed follows the wall clock', () {
      withClock((async, controller) {
        async.elapse(const Duration(seconds: 3));
        expect(controller.session!.elapsed, const Duration(seconds: 3));
      });
    });

    test('the clock stops while paused and restarts on resume', () {
      withClock((async, controller) {
        async.elapse(const Duration(seconds: 2));
        controller.pause();
        async.flushMicrotasks();
        async.elapse(const Duration(seconds: 5));
        expect(controller.session!.elapsed, const Duration(seconds: 2));

        controller.resume();
        async.flushMicrotasks();
        async.elapse(const Duration(seconds: 4));
        expect(controller.session!.elapsed, const Duration(seconds: 6));
      });
    });

    test('a tick that comes late loses no time', () {
      // A locked phone can hold timers back. The length is read off the
      // clock, so the second the tick was late for is still counted.
      withClock((async, controller) {
        async.elapse(const Duration(seconds: 2));
        async.elapseBlocking(const Duration(seconds: 5));
        async.elapse(const Duration(seconds: 1));
        expect(controller.session!.elapsed, const Duration(seconds: 8));
      });
    });

    test('the clock stops while interrupted too', () {
      // A phone call must not be counted as recorded time; the file will not
      // contain it either.
      withClock((async, controller) {
        async.elapse(const Duration(seconds: 2));
        controller.debugInterrupt();
        async.elapse(const Duration(seconds: 5));
        expect(controller.session!.elapsed, const Duration(seconds: 2));
      });
    });

    test('silence is told once it has lasted silentAfter, and no sooner', () {
      FakeAsync().run((async) {
        final recorder = FakeVoiceRecorder(writesFile: false);
        final controller = VoiceRecordingController(
          recorder: recorder,
          tempDirectory: temp,
        );
        controller.start(noteId: 'n1');
        async.flushMicrotasks();
        void hearSilence(Duration span) {
          for (var i = 0; i < span.inMilliseconds ~/ 100; i++) {
            recorder.amplitudes.add(-160);
            async.elapse(const Duration(milliseconds: 100));
          }
        }

        hearSilence(
          VoiceRecordingController.silentAfter - const Duration(seconds: 1),
        );
        expect(controller.session!.silent, isFalse);
        hearSilence(const Duration(seconds: 1));
        expect(controller.session!.silent, isTrue);

        // Unmuted: the warning goes with the first sound.
        recorder.amplitudes.add(-40);
        async.flushMicrotasks();
        expect(controller.session!.silent, isFalse);
        hearSilence(const Duration(seconds: 5));
        expect(controller.session!.silent, isFalse);
        controller.dispose();
      });
    });

    group('a silent microphone stops the bar\'s clock and asks', () {
      /// A started recording whose microphone gives digital silence, as a
      /// muted or absent one does, with [body] run against it.
      void silentFor(
        void Function(
          FakeAsync async,
          VoiceRecordingController controller,
          FakeVoiceRecorder recorder,
          void Function(Duration span, {double dbfs}) hear,
        )
        body,
      ) {
        FakeAsync().run((async) {
          final recorder = FakeVoiceRecorder(writesFile: false);
          final controller = VoiceRecordingController(
            recorder: recorder,
            tempDirectory: temp,
          );
          controller.start(noteId: 'n1');
          async.flushMicrotasks();
          void hear(Duration span, {double dbfs = -160}) {
            for (var i = 0; i < span.inMilliseconds ~/ 100; i++) {
              recorder.amplitudes.add(dbfs);
              async.elapse(const Duration(milliseconds: 100));
            }
          }

          body(async, controller, recorder, hear);
          controller.dispose();
        });
      }

      test('after silentAfter, and holds where it stopped while the '
          'recording runs on', () {
        silentFor((async, controller, recorder, hear) {
          hear(const Duration(seconds: 4));
          expect(controller.session!.heldAt, isNull);
          hear(const Duration(seconds: 1));
          expect(controller.session!.heldAt, const Duration(seconds: 5));

          hear(const Duration(seconds: 20));
          expect(controller.session!.heldAt, const Duration(seconds: 5));
          // Still recording, never ended or thrown away on its own, and its
          // true length is kept for the clip.
          expect(controller.isRecording, isTrue);
          expect(recorder.stopped, isFalse);
          expect(recorder.cancelled, isFalse);
          expect(controller.session!.elapsed, const Duration(seconds: 25));
        });
      });

      test('sound coming in carries on by itself', () {
        silentFor((async, controller, recorder, hear) {
          hear(const Duration(seconds: 6));
          expect(controller.session!.heldAt, isNotNull);

          hear(const Duration(milliseconds: 100), dbfs: -30);
          expect(controller.session!.heldAt, isNull);
          expect(controller.session!.silent, isFalse);
          hear(const Duration(seconds: 10));
          expect(controller.session!.heldAt, isNull);
        });
      });

      test('Keep recording lets the clock run and is not asked again', () {
        silentFor((async, controller, recorder, hear) {
          hear(const Duration(seconds: 6));
          controller.keepThroughSilence();
          expect(controller.session!.heldAt, isNull);
          // Still told the microphone gives nothing, but no longer held.
          expect(controller.session!.silent, isTrue);
          hear(const Duration(seconds: 10));
          expect(controller.session!.heldAt, isNull);
          expect(controller.session!.elapsed, const Duration(seconds: 16));
        });
      });

      test('a quiet room is never held', () {
        silentFor((async, controller, recorder, hear) {
          hear(const Duration(seconds: 20), dbfs: -62);
          expect(controller.session!.heldAt, isNull);
          expect(controller.session!.silent, isFalse);
        });
      });

      test('the next recording asks again', () async {
        final recorder = FakeVoiceRecorder(writesFile: false);
        final controller = VoiceRecordingController(
          recorder: recorder,
          tempDirectory: temp,
        );
        addTearDown(controller.dispose);
        Duration? heldAfterSilence() {
          Duration? held;
          FakeAsync().run((async) {
            controller.start(noteId: 'n1');
            async.flushMicrotasks();
            for (var i = 0; i < 60; i++) {
              recorder.amplitudes.add(-160);
              async.elapse(const Duration(milliseconds: 100));
            }
            held = controller.session!.heldAt;
            controller.keepThroughSilence();
            // Ending it awaits the stream's own cancel, which the fake
            // clock never runs, so it finishes out here.
            controller.cancel();
          });
          return held;
        }

        expect(heldAfterSilence(), isNotNull);
        await pumpEventQueue();
        expect(controller.isRecording, isFalse);
        expect(heldAfterSilence(), isNotNull);
        await pumpEventQueue();
      });
    });

    test('a quiet room is never told it is silent', () {
      FakeAsync().run((async) {
        final recorder = FakeVoiceRecorder(writesFile: false);
        final controller = VoiceRecordingController(
          recorder: recorder,
          tempDirectory: temp,
        );
        controller.start(noteId: 'n1');
        async.flushMicrotasks();
        for (var i = 0; i < 100; i++) {
          recorder.amplitudes.add(-74.0 + (i % 5));
          async.elapse(const Duration(milliseconds: 100));
        }
        expect(controller.session!.silent, isFalse);
        controller.dispose();
      });
    });

    test('no levels at all is not called silence', () {
      withClock((async, controller) {
        async.elapse(const Duration(seconds: 10));
        expect(controller.session!.silent, isFalse);
      });
    });

    test('cancel asks first only once there is something to lose', () {
      withClock((async, controller) {
        expect(controller.shouldConfirmCancel, isFalse);
        async.elapse(VoiceRecordingController.confirmCancelAfter);
        expect(controller.shouldConfirmCancel, isTrue);
      });
    });

    test(
      'the thirty-minute cap stops the recording rather than truncating it',
      () {
        withClock((async, controller) {
          async.elapse(
            VoiceRecordingController.maxDuration - const Duration(seconds: 1),
          );
          expect(controller.session, isNotNull);
          expect(controller.session!.finishing, isFalse);

          async.elapse(const Duration(seconds: 1));
          async.flushMicrotasks();
          // It has begun delivering itself; the file work finishes off-clock.
          expect(controller.session?.finishing ?? true, isTrue);
        }, dispose: false);
      },
    );
  });

  group('away from the app', () {
    late FakeRecordingControls controls;

    setUp(() {
      controller.dispose();
      recorder = FakeVoiceRecorder();
      controls = FakeRecordingControls();
      controller = VoiceRecordingController(
        recorder: recorder,
        tempDirectory: temp,
        controls: controls,
      );
    });

    File markerOf(String audioPath) =>
        File(audioPath.replaceFirst(RegExp(r'\.m4a$'), '.json'));

    test(
      'the phone shows the recording while it runs, and not after',
      () async {
        await controller.start(noteId: 'n1');
        await pumpEventQueue();
        // Shown again once the first recording's question is answered.
        expect(controls.calls, ['show', 'prepare', 'show']);

        await controller.finishRecordingAndFlush();
        expect(controls.calls, ['show', 'prepare', 'show', 'hide']);
      },
    );

    test('a question nobody answers holds nothing up', () async {
      final unanswered = Completer<void>();
      controller.dispose();
      recorder = FakeVoiceRecorder();
      controller = VoiceRecordingController(
        recorder: recorder,
        tempDirectory: temp,
        controls: _UnansweredControls(unanswered.future),
      );

      expect(await controller.start(noteId: 'n1'), isTrue);
      expect(controller.isRecording, isTrue);
      unanswered.complete();
    });

    test('an answer after the recording ended shows nothing', () async {
      final answer = Completer<void>();
      final slow = _UnansweredControls(answer.future);
      controller.dispose();
      recorder = FakeVoiceRecorder();
      controller = VoiceRecordingController(
        recorder: recorder,
        tempDirectory: temp,
        controls: slow,
      );

      await controller.start(noteId: 'n1');
      await controller.finishRecordingAndFlush();
      answer.complete();
      await pumpEventQueue();
      expect(slow.calls, ['show', 'hide']);
    });

    test('it follows a pause, a resume and an interruption', () async {
      await controller.start(noteId: 'n1');
      await pumpEventQueue();
      controls.calls.clear();
      await controller.pause();
      await controller.resume();
      controller.debugInterrupt();
      expect(controls.calls, ['show paused', 'show', 'show interrupted']);
    });

    test('its buttons reach the recording', () async {
      String? deliveredTo;
      controller.onFinished = (result, noteId) async => deliveredTo = noteId;
      await controller.start(noteId: 'n1');

      expect(await controls.press(RecordingCommand.pause), isTrue);
      expect(recorder.pauses, 1);
      expect(controller.session!.paused, isTrue);

      expect(await controls.press(RecordingCommand.resume), isTrue);
      expect(recorder.resumes, 1);
      expect(controller.session!.paused, isFalse);

      expect(await controls.press(RecordingCommand.stop), isTrue);
      expect(controller.session, isNull);
      expect(deliveredTo, 'n1');
    });

    test('a press with nothing recording says so', () async {
      // The iPhone ends a Live Activity that nothing is behind.
      expect(await controls.press(RecordingCommand.stop), isFalse);
      expect(recorder.stopped, isFalse);
    });

    test('a phone that cannot show any of it still records', () async {
      // Notifications refused, or no Live Activities below iOS 16.1.
      const channel = MethodChannel(PlatformRecordingControls.channelName);
      final asked = <String>[];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        asked.add(call.method);
        throw PlatformException(code: 'denied');
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      controller.dispose();
      recorder = FakeVoiceRecorder();
      controller = VoiceRecordingController(
        recorder: recorder,
        tempDirectory: temp,
        controls: PlatformRecordingControls(),
      );

      expect(await controller.start(noteId: 'n1'), isTrue);
      await pumpEventQueue();
      expect(controller.isRecording, isTrue);
      expect(asked, ['show', 'prepare', 'show']);
    });

    test('a press arrives over the platform channel', () async {
      final controls = PlatformRecordingControls();
      final pressed = <RecordingCommand>[];
      controls.onCommand = (command) async {
        pressed.add(command);
        return true;
      };
      const codec = StandardMethodCodec();
      Future<Object?> send(String method) async {
        final reply = Completer<Object?>();
        await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .handlePlatformMessage(
              PlatformRecordingControls.channelName,
              codec.encodeMethodCall(MethodCall(method)),
              (data) => reply.complete(codec.decodeEnvelope(data!)),
            );
        return reply.future;
      }

      expect(await send('pause'), isTrue);
      expect(await send('resume'), isTrue);
      expect(await send('stop'), isTrue);
      expect(await send('rewind'), isFalse);
      expect(pressed, [
        RecordingCommand.pause,
        RecordingCommand.resume,
        RecordingCommand.stop,
      ]);
    });

    test('the pair goes over the channel only while live', () async {
      const channel = MethodChannel(PlatformRecordingControls.channelName);
      final shown = <Object?>[];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        shown.add(call.arguments);
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final controls = PlatformRecordingControls();

      await controls.show(
        elapsed: Duration.zero,
        paused: false,
        interrupted: false,
      );
      await controls.show(
        elapsed: Duration.zero,
        paused: false,
        interrupted: false,
        live: true,
        pair: (from: 'es', to: 'en', fromName: 'Spanish', toName: 'English'),
      );
      expect((shown[0]! as Map).containsKey('pair'), isFalse);
      expect((shown[1]! as Map)['pair'], {
        'from': 'es',
        'to': 'en',
        'fromName': 'Spanish',
        'toName': 'English',
      });
    });

    test('a recording in progress notes its note beside it', () async {
      await controller.start(noteId: 'n1');
      final marker = markerOf(recorder.startedAt!);
      expect(jsonDecode(marker.readAsStringSync()), {'noteId': 'n1'});

      await controller.stop();
      expect(marker.existsSync(), isFalse);
    });

    test('a cancelled recording leaves no note of itself', () async {
      await controller.start(noteId: 'n1');
      final marker = markerOf(recorder.startedAt!);
      await controller.cancel();
      expect(marker.existsSync(), isFalse);
    });

    group('the next launch', () {
      late Map<String, VoiceRecordingResult> delivered;
      late int flushes;

      setUp(() {
        delivered = {};
        flushes = 0;
        controller.onFinished = (result, noteId) async =>
            delivered[noteId] = result;
        controller.onFlush = () async => flushes++;
      });

      File leftBehind(String name, String noteId, List<int> bytes) {
        File(
          '${temp.path}/$name.json',
        ).writeAsStringSync(jsonEncode({'noteId': noteId}));
        return File('${temp.path}/$name.m4a')..writeAsBytesSync(bytes);
      }

      final tone = File('test/fixtures/tone_5s.m4a').readAsBytesSync();

      test('delivers a closed file however short its header', () async {
        // The marker means the recording was worth keeping. A readable
        // header, however short, is a closed file, and is delivered.
        final audio = leftBehind('voice-17-18', 'n7', _closedFor(500));

        await controller.recoverInterrupted();

        expect(delivered.keys, ['n7']);
        expect(delivered['n7']!.duration, const Duration(milliseconds: 500));
        expect(audio.existsSync(), isTrue);
        expect(markerOf(audio.path).existsSync(), isFalse);
        expect(flushes, 1);
      });

      test('delivers what the last run never finished', () async {
        final audio = leftBehind('voice-1-2', 'n7', tone);

        await controller.recoverInterrupted();

        expect(delivered.keys, ['n7']);
        expect(delivered['n7']!.file.path, audio.path);
        expect(delivered['n7']!.duration.inMilliseconds, closeTo(5000, 200));
        expect(markerOf(audio.path).existsSync(), isFalse);
        expect(flushes, 1);
      });

      test('draws its waveform from the audio', () async {
        // One second of silence, then one at half of full scale.
        final pcm = File('${temp.path}/decoded.pcm');
        final samples = ByteData(32000 * 2);
        for (var i = 16000; i < 32000; i++) {
          samples.setInt16(i * 2, i.isEven ? 16384 : -16384, Endian.little);
        }
        pcm.writeAsBytesSync(samples.buffer.asUint8List());
        const channel = MethodChannel('test/audio_decode');
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(
          channel,
          (call) async => {
            'path': pcm.path,
            'frames': 32000,
            'sampleRate': 16000,
          },
        );
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
        AppPlatform.debugTargetPlatformOverride = TargetPlatform.android;
        addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
        leftBehind('voice-3-4', 'n7', tone);

        await controller.recoverInterrupted(
          decoder: const AudioDecoder(channel: channel),
        );

        final peaks = delivered['n7']!.peaks;
        expect(peaks.first, 0);
        expect(peaks.last, greaterThan(200));
        // The decoded copy is the caller's to throw away.
        expect(pcm.existsSync(), isFalse);
      });

      /// What a phone leaves when the app is killed outright mid-recording:
      /// its marker, and the ADTS written so far, with no `.m4a` yet.
      File killedDuring(String name, String noteId, List<int> adts) {
        File(
          '${temp.path}/$name.json',
        ).writeAsStringSync(jsonEncode({'noteId': noteId}));
        File('${temp.path}/$name.aac').writeAsBytesSync(adts);
        return File('${temp.path}/$name.m4a');
      }

      final toneAdts = File('test/fixtures/tone_5s.aac').readAsBytesSync();

      test('delivers a phone recording the app was killed during', () async {
        // 42 whole frames, and the start of a 43rd the kill cut short.
        final audio = killedDuring(
          'voice-11-12',
          'n7',
          toneAdts.sublist(0, 15000),
        );

        await controller.recoverInterrupted();

        expect(delivered.keys, ['n7']);
        expect(delivered['n7']!.file.path, audio.path);
        expect(delivered['n7']!.duration, const Duration(milliseconds: 2688));
        expect(mp4DurationMs(audio.readAsBytesSync()), 2688);
        expect(File(adtsBeside(audio.path)).existsSync(), isFalse);
        expect(markerOf(audio.path).existsSync(), isFalse);
        expect(flushes, 1);
      });

      test(
        'rewraps it again when the last launch was cut off doing so',
        () async {
          final audio = killedDuring('voice-13-14', 'n7', toneAdts)
            ..writeAsBytesSync(tone.sublist(0, 4096));

          await controller.recoverInterrupted();

          expect(delivered['n7']!.duration, const Duration(milliseconds: 5120));
          expect(File(adtsBeside(audio.path)).existsSync(), isFalse);
        },
      );

      test('lets go of one killed before its first frame', () async {
        final audio = killedDuring('voice-15-16', 'n7', [0xFF, 0xF1, 0x60]);

        await controller.recoverInterrupted();

        expect(delivered, isEmpty);
        expect(flushes, 0);
        expect(File(adtsBeside(audio.path)).existsSync(), isFalse);
        expect(markerOf(audio.path).existsSync(), isFalse);
      });

      test('leaves a file killed before it was closed to the sweep', () async {
        final audio = leftBehind('voice-5-6', 'n7', [1, 2, 3, 4]);

        await controller.recoverInterrupted();

        expect(delivered, isEmpty);
        expect(flushes, 0);
        expect(markerOf(audio.path).existsSync(), isFalse);
        expect(audio.existsSync(), isTrue);
      });

      test('leaves the recording in progress alone', () async {
        await controller.start(noteId: 'n1');

        await controller.recoverInterrupted();

        expect(delivered, isEmpty);
        expect(markerOf(recorder.startedAt!).existsSync(), isTrue);
      });

      test('waits for somewhere to put it', () async {
        controller.onFinished = null;
        final audio = leftBehind('voice-7-8', 'n7', tone);

        await controller.recoverInterrupted();

        expect(markerOf(audio.path).existsSync(), isTrue);
      });

      test('is not swept away first, however old', () async {
        final audio = leftBehind('voice-9-10', 'n7', tone);
        audio.setLastModifiedSync(
          DateTime.now().subtract(const Duration(hours: 3)),
        );

        await VoiceRecordingController.sweepTempFiles(directory: temp);

        expect(audio.existsSync(), isTrue);
      });
    });
  });
}

/// A [FakeVoiceRecorder] that keeps the order its microphone was started and
/// ended in.
class _LoggedRecorder extends FakeVoiceRecorder {
  final log = <String>[];

  @override
  Future<void> start(String path) {
    log.add('start');
    return super.start(path);
  }

  @override
  Future<void> cancel() {
    log.add('cancel');
    return super.cancel();
  }
}
