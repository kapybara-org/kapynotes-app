import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/audio/in_app_sound.dart';
import 'package:kapy_notes/audio/mp4_duration.dart';
import 'package:kapy_notes/meetings/call_sense.dart';
import 'package:kapy_notes/meetings/meeting_audio.dart';
import 'package:kapy_notes/meetings/meeting_folder.dart';
import 'package:kapy_notes/calendar/calendar_model.dart';
import 'package:kapy_notes/meetings/meeting_prefs.dart';
import 'package:kapy_notes/meetings/meeting_recorder.dart';
import 'package:kapy_notes/meetings/meeting_rules.dart';

import '../calendar/calendar_fakes.dart';
import 'fake_meeting_audio.dart';

const _zoom = CallApp(pid: 501, bundleId: 'us.zoom.xos', name: 'zoom.us');
const _chrome = CallApp(
  pid: 777,
  bundleId: 'com.google.Chrome',
  name: 'Google Chrome',
);
const _grace = Duration(milliseconds: 60);

void main() {
  late Directory root;
  late FakeMeetingAudio audio;
  late MeetingRecorder recorder;

  MeetingRecorder make({MeetingFileWriter? write, Duration? longest}) =>
      MeetingRecorder(
        audio: audio,
        folders: () async => root,
        callEndGrace: _grace,
        longest: longest ?? MeetingRecorder.longestRecording,
        sense: CallSense(hold: Duration.zero),
        write: write,
      );

  setUp(() async {
    root = await Directory.systemTemp.createTemp('meetings');
    audio = FakeMeetingAudio();
    recorder = make();
    await recorder.init();
  });

  tearDown(() async {
    recorder.dispose();
    // A recording still under way can be writing its manifest a moment
    // longer.
    for (var tries = 0; await root.exists(); tries++) {
      try {
        await root.delete(recursive: true);
      } on FileSystemException {
        if (tries >= 20) rethrow;
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    }
  });

  Future<void> settle([Duration extra = Duration.zero]) =>
      Future<void>.delayed(const Duration(milliseconds: 5) + extra);

  /// [folder] held as a virus scanner or a full disk holds it: nothing in
  /// it can be written, replaced or removed, until the test lets it go.
  void hold(Directory folder) {
    expect(Process.runSync('chmod', ['0555', folder.path]).exitCode, 0);
    addTearDown(() => Process.runSync('chmod', ['0755', folder.path]));
  }

  void letGo(Directory folder) =>
      expect(Process.runSync('chmod', ['0755', folder.path]).exitCode, 0);

  /// Where the recording under way is written.
  Directory recordingFolder() => root.listSync().whereType<Directory>().single;

  /// The recording's end, which a call ending or a full disk brings about
  /// without anything to await.
  Future<Ended> whenEnded() async {
    final done = Completer<Ended>();
    void check() {
      final state = recorder.value;
      if (state is Ended && !done.isCompleted) done.complete(state);
    }

    recorder.addListener(check);
    check();
    try {
      return await done.future.timeout(const Duration(seconds: 10));
    } finally {
      recorder.removeListener(check);
    }
  }

  String text(File file) => latin1.decode(file.readAsBytesSync());

  Future<Duration> length(File file) async =>
      Duration(milliseconds: mp4DurationMs(file.readAsBytesSync())!);

  group('asking', () {
    test(
      'init looks at what it can hear and watches calls, asking nothing',
      () {
        expect(audio.calledLog, ['hearing']);
        expect(audio.watching, isTrue);
        expect(recorder.hearing, MeetingHearing.callAndRoom);
        expect(recorder.value, isA<NotRecording>());
        expect(root.listSync(), isEmpty);
      },
    );

    test(
      'a call asks, and nothing is recorded until the person says yes',
      () async {
        audio.startCall(_zoom);
        await settle();
        expect((recorder.value as Asked).call, _zoom);
        audio.play(const Duration(seconds: 3));
        expect(audio.calledLog, isNot(contains('start')));
        expect(root.listSync(), isEmpty);
      },
    );

    test('a declined call is not asked about again until it ends', () async {
      audio.startCall(_zoom);
      await settle();
      recorder.decline();
      expect(recorder.value, isA<NotRecording>());

      // Rejoining lets go of the microphone for a moment.
      audio
        ..endCall(_zoom)
        ..startCall(_zoom);
      await settle(_grace * 2);
      expect(recorder.value, isA<NotRecording>());

      audio.endCall(_zoom);
      await settle(_grace * 2);
      audio.startCall(_zoom);
      await settle();
      expect((recorder.value as Asked).call, _zoom);
    });

    test('the question goes away when its call ends', () async {
      audio.startCall(_zoom);
      await settle();
      audio.endCall(_zoom);
      await settle(_grace * 2);
      expect(recorder.value, isA<NotRecording>());
    });

    test('a second call while one is asked about keeps the first', () async {
      audio
        ..startCall(_zoom)
        ..startCall(_chrome);
      await settle();
      expect((recorder.value as Asked).call, _zoom);
    });
  });

  group('recording', () {
    test('two tracks, each with only its own sound', () async {
      audio.startCall(_zoom);
      await settle();
      await recorder.record();
      final state = recorder.value as Recording;
      expect(state.call, _zoom);
      expect(state.hearing, MeetingHearing.callAndRoom);
      expect(state.roomOnly, isNull);

      audio.play(const Duration(seconds: 4));
      await recorder.stop();

      final ended = recorder.value as Ended;
      expect(ended.reason, EndReason.stopped);
      final tracks = ended.tracks!;
      expect(text(tracks.call!), contains('CALL'));
      expect(text(tracks.call!), isNot(contains('ROOM')));
      expect(text(tracks.room!), contains('ROOM'));
      expect(text(tracks.room!), isNot(contains('CALL')));
      expect(await length(tracks.room!), await length(tracks.call!));
      final pieces = [
        MeetingPiece(
          Duration.zero,
          frameTime(framesIn(const Duration(seconds: 4))),
        ),
      ];
      expect(tracks.roomPieces, pieces);
      expect(tracks.callPieces, pieces);
      // Only the finished files and the manifest are left.
      expect(
        tracks.folder.listSync().map((e) => e.uri.pathSegments.last).toSet(),
        {'call.m4a', 'room.m4a', MeetingFolder.manifestName},
      );
    });

    test('off the record captures nothing at all', () async {
      await recorder.record();
      audio.play(const Duration(seconds: 2));
      await recorder.pause();
      expect(recorder.value, isA<OffTheRecord>());
      final before = _sizes(root);

      audio.play(const Duration(seconds: 5));
      expect(_sizes(root), before, reason: 'nothing written off the record');

      await recorder.resume();
      expect(recorder.value, isA<Recording>());
      audio.play(const Duration(seconds: 3));
      await recorder.stop();

      final tracks = (recorder.value as Ended).tracks!;
      final two = frameTime(framesIn(const Duration(seconds: 2)));
      final three = frameTime(framesIn(const Duration(seconds: 3)));
      expect(tracks.roomPieces, [
        MeetingPiece(Duration.zero, two),
        MeetingPiece(const Duration(seconds: 7), three),
      ]);
      expect(_near(await length(tracks.room!), two + three), isTrue);
      expect(_near(await length(tracks.call!), two + three), isTrue);
    });

    test('stop and delete leaves no file behind', () async {
      await recorder.record();
      audio.play(const Duration(seconds: 3));
      await recorder.pause();
      await recorder.resume();
      audio.play(const Duration(seconds: 3));
      await recorder.stopAndDelete();

      final ended = recorder.value as Ended;
      expect(ended.reason, EndReason.deleted);
      expect(ended.tracks, isNull);
      expect(root.listSync(recursive: true), isEmpty);
    });

    test('stop and delete ends the recording though its folder is held, '
        'never brings it back, and removes it at a later start', () async {
      await recorder.record();
      audio.play(const Duration(seconds: 3));
      final folder = recordingFolder();
      hold(folder);
      await recorder.stopAndDelete();
      final ended = recorder.value as Ended;
      expect(ended.reason, EndReason.deleted);
      expect(ended.tracks, isNull);

      await recorder.record();
      expect(recorder.value, isA<Recording>(), reason: 'not stuck');
      await recorder.stopAndDelete();

      expect(await recorder.recover(), isEmpty, reason: 'still held');
      expect(await MeetingFolder.unfinishedIn(root), isEmpty);
      letGo(folder);
      recorder.dispose();
      recorder = make();
      await recorder.init();
      expect(await recorder.recover(), isEmpty, reason: 'not after a restart');
      expect(root.listSync(recursive: true), isEmpty, reason: 'gone now');
    }, skip: Platform.isWindows ? 'holds a folder with chmod' : null);

    test(
      'stop and delete off the record leaves no file behind either',
      () async {
        await recorder.record();
        audio.play(const Duration(seconds: 1));
        await recorder.pause();
        await recorder.stopAndDelete();
        expect(root.listSync(recursive: true), isEmpty);
      },
    );

    test('the call ending ends its recording, and keeps it', () async {
      audio.startCall(_zoom);
      await settle();
      await recorder.record();
      audio.play(const Duration(seconds: 2));

      // A moment without the microphone is not the end.
      audio
        ..endCall(_zoom)
        ..startCall(_zoom);
      await settle(_grace * 2);
      expect(recorder.value, isA<Recording>());

      audio.endCall(_zoom);
      final ended = await whenEnded();
      expect(ended.reason, EndReason.callEnded);
      expect(ended.tracks!.room, isNotNull);
      expect(audio.calledLog.last, 'stop');
    });

    test(
      'a recording started without a call is ended only by the person',
      () async {
        await recorder.record();
        audio
          ..startCall(_chrome)
          ..endCall(_chrome);
        await settle(_grace * 2);
        expect(recorder.value, isA<Recording>());
      },
    );

    test('a new call after a recording ended asks again', () async {
      await recorder.record();
      await recorder.stop();
      audio.startCall(_chrome);
      await settle();
      expect((recorder.value as Asked).call, _chrome);
    });

    test('record while recording changes nothing', () async {
      await recorder.record();
      await recorder.record();
      expect(audio.calledLog.where((c) => c == 'start'), hasLength(1));
      expect(root.listSync(), hasLength(1));
    });

    test('a recorder that cannot start keeps nothing and says why', () async {
      audio.startError = const MeetingAudioException(
        MeetingAudioError.microphoneRefused,
      );
      await expectLater(
        recorder.record(),
        throwsA(
          isA<MeetingAudioException>().having(
            (e) => e.error,
            'error',
            MeetingAudioError.microphoneRefused,
          ),
        ),
      );
      expect(recorder.value, isA<NotRecording>());
      expect(root.listSync(), isEmpty);
    });
  });

  group('what the recorder says while it pauses or resumes', () {
    test('the call\'s sound lost while pausing stays lost', () async {
      await recorder.record();
      audio.pauseGate = Completer<void>();
      final pausing = recorder.pause();
      while (!audio.calledLog.contains('pause')) {
        await settle();
      }
      audio.loseCallSound();
      await settle();
      audio.pauseGate!.complete();
      await pausing;
      await settle();
      final state = recorder.value as OffTheRecord;
      expect(state.hearing, MeetingHearing.roomOnly);
      expect(state.roomOnly, RoomOnlyReason.callSoundFailed);
    });

    test('the call\'s sound lost while resuming stays lost', () async {
      await recorder.record();
      await recorder.pause();
      audio.resumeGate = Completer<void>();
      final resuming = recorder.resume();
      while (!audio.calledLog.contains('resume')) {
        await settle();
      }
      audio.loseCallSound();
      await settle();
      audio.resumeGate!.complete();
      await resuming;
      await settle();
      final state = recorder.value as Recording;
      expect(state.hearing, MeetingHearing.roomOnly);
      expect(state.roomOnly, RoomOnlyReason.callSoundFailed);
    });
  });

  group('a folder that can\'t be finished', () {
    Future<void> spoil(Directory folder) async {
      final file = File('${folder.path}/${MeetingFolder.manifestName}');
      // On Windows the recorder replacing it holds it for a moment.
      Map manifest() {
        for (var tries = 1; ; tries++) {
          try {
            return jsonDecode(file.readAsStringSync()) as Map;
          } on PathAccessException {
            if (tries == 50) rethrow;
            sleep(const Duration(milliseconds: 5));
          }
        }
      }

      while (!(manifest()['pieces'] as Map).containsKey('1')) {
        await settle();
      }
      await settle();
      final spoilt = manifest();
      spoilt['startedAt'] = 'not a time';
      await file.writeAsString(jsonEncode(spoilt));
    }

    test('ends the recording anyway, its pieces kept', () async {
      await recorder.record();
      audio.play(const Duration(seconds: 2));
      await settle();
      final folder = root.listSync().single as Directory;
      await spoil(folder);
      await recorder.stop();
      final ended = recorder.value as Ended;
      expect(ended.reason, EndReason.stopped);
      expect(ended.tracks, isNull);
      final names = folder.listSync().map((e) => e.uri.pathSegments.last);
      expect(names, containsAll(['room-001.aac', 'call-001.aac']));
    });

    test('is left for later while recover finishes the rest', () async {
      await recorder.record();
      audio.play(const Duration(seconds: 2));
      audio.killMidFrame();
      await settle();
      final spoilt = root.listSync().single as Directory;
      await spoil(spoilt);
      recorder.dispose();
      await Future<void>.delayed(const Duration(milliseconds: 1100));
      audio = FakeMeetingAudio();
      recorder = make();
      await recorder.init();
      await recorder.record();
      audio.play(const Duration(seconds: 2));
      audio.killMidFrame();
      recorder.dispose();
      audio = FakeMeetingAudio();
      recorder = make();
      await recorder.init();

      final recovered = await recorder.recover();
      expect(recovered, hasLength(1));
      expect(recovered.single.folder.path, isNot(spoilt.path));
      expect((await MeetingFolder.unfinishedIn(root)).map((f) => f.path), [
        spoilt.path,
      ]);
    });
  });

  group('hearing only the room', () {
    test('an older Mac records the room alone and says so', () async {
      recorder.dispose();
      audio = FakeMeetingAudio(hearingAnswer: MeetingHearing.roomOnly);
      recorder = make();
      await recorder.init();
      expect(recorder.hearing, MeetingHearing.roomOnly);

      await recorder.record();
      final state = recorder.value as Recording;
      expect(state.hearing, MeetingHearing.roomOnly);
      expect(state.roomOnly, RoomOnlyReason.olderSystem);
      audio.play(const Duration(seconds: 2));
      await recorder.stop();
      final tracks = (recorder.value as Ended).tracks!;
      expect(tracks.call, isNull);
      expect(text(tracks.room!), contains('ROOM'));
    });

    test('losing the call\'s sound carries on with the room', () async {
      await recorder.record();
      audio.loseCallSound();
      await settle();
      final state = recorder.value as Recording;
      expect(state.hearing, MeetingHearing.roomOnly);
      expect(state.roomOnly, RoomOnlyReason.callSoundFailed);

      audio.play(const Duration(seconds: 2));
      await recorder.pause();
      expect(
        (recorder.value as OffTheRecord).roomOnly,
        RoomOnlyReason.callSoundFailed,
      );
      await recorder.resume();
      expect(
        (recorder.value as Recording).roomOnly,
        RoomOnlyReason.callSoundFailed,
      );
      await recorder.stop();
      final tracks = (recorder.value as Ended).tracks!;
      expect(tracks.call, isNull);
      expect(tracks.room, isNotNull);
    });

    test('the call\'s sound lost while the recorder starts still says only '
        'the room is heard', () async {
      recorder.dispose();
      audio = _LosesCallAtStart();
      recorder = make();
      await recorder.init();

      await recorder.record();
      await settle();
      final state = recorder.value as Recording;
      expect(state.hearing, MeetingHearing.roomOnly);
      expect(state.roomOnly, RoomOnlyReason.callSoundFailed);
    });
  });

  group('a call track hearing only silence', () {
    test('is said while it lasts, and recording carries on', () async {
      await recorder.record();
      audio.callSilence(true);
      await settle();
      var state = recorder.value as Recording;
      expect(state.callSilent, isTrue);
      expect(state.hearing, MeetingHearing.callAndRoom);

      await recorder.pause();
      expect((recorder.value as OffTheRecord).callSilent, isTrue);
      await recorder.resume();

      audio.callSilence(false);
      await settle();
      state = recorder.value as Recording;
      expect(state.callSilent, isFalse);
    });

    test('said before the recorder answered still counts', () async {
      recorder.dispose();
      audio = _SilentAtStart();
      recorder = make();
      await recorder.init();
      await recorder.record();
      expect((recorder.value as Recording).callSilent, isTrue);
    });

    test('is not said once the call\'s sound is lost', () async {
      await recorder.record();
      audio.callSilence(true);
      await settle();
      audio.loseCallSound();
      await settle();
      expect((recorder.value as Recording).callSilent, isFalse);
      audio.callSilence(true);
      await settle();
      expect((recorder.value as Recording).callSilent, isFalse);
    });
  });

  group('nothing heard from start to end', () {
    Future<void> silence([int levels = 5]) async {
      for (var i = 0; i < levels; i++) {
        audio.soundLevel(0);
      }
      await settle();
    }

    test(
      'a recording silent on both tracks keeps no file, and says why',
      () async {
        await recorder.record();
        audio.play(const Duration(seconds: 15));
        await silence();
        await recorder.stop();

        final ended = recorder.value as Ended;
        expect(ended.tracks, isNull);
        expect(root.listSync(recursive: true), isEmpty);
        expect(ended.reason, EndReason.silent);
      },
    );

    test('one that ends with its call, or unanswered, is the same', () async {
      audio.startCall(_zoom);
      await settle();
      await recorder.record();
      audio.play(const Duration(seconds: 3));
      await silence();
      audio.endCall(_zoom);
      final ended = await whenEnded();
      expect(ended.tracks, isNull);
      expect(root.listSync(recursive: true), isEmpty);
      expect(ended.reason, EndReason.silent);
    });

    test('any sound at all keeps it, however late or faint', () async {
      await recorder.record();
      audio.play(const Duration(seconds: 15));
      await silence();
      audio.soundLevel(MeetingRecorder.silenceCeiling * 2);
      await silence();
      await recorder.stop();

      final ended = recorder.value as Ended;
      expect(ended.reason, EndReason.stopped);
      expect(ended.tracks, isNotNull);
    });

    test('a level of exactly -80 dBFS is still silence; just over it is '
        'kept', () async {
      await recorder.record();
      audio.play(const Duration(seconds: 15));
      audio.soundLevel(MeetingRecorder.silenceCeiling);
      await silence();
      await recorder.stop();
      expect((recorder.value as Ended).reason, EndReason.silent);
      expect(root.listSync(recursive: true), isEmpty);

      await recorder.record();
      audio.play(const Duration(seconds: 15));
      audio.soundLevel(MeetingRecorder.silenceCeiling * 1.01);
      await silence();
      await recorder.stop();
      expect((recorder.value as Ended).reason, EndReason.stopped);
      expect((recorder.value as Ended).tracks, isNotNull);
    });

    test('a sound while off the record does not keep it', () async {
      await recorder.record();
      audio.play(const Duration(seconds: 15));
      await silence();
      await recorder.pause();
      audio.soundLevel(0.5);
      await settle();
      await recorder.resume();
      await silence();
      await recorder.stop();
      final ended = recorder.value as Ended;
      expect(ended.reason, EndReason.silent);
      expect(ended.tracks, isNull);
      expect(root.listSync(recursive: true), isEmpty);
    });

    test('kept when the platform says nothing of how loud it is', () async {
      await recorder.record();
      audio.play(const Duration(seconds: 15));
      await recorder.stop();
      expect((recorder.value as Ended).tracks, isNotNull);
    });

    test('stop and delete still says Deleted', () async {
      await recorder.record();
      await silence();
      await recorder.stopAndDelete();
      expect((recorder.value as Ended).reason, EndReason.deleted);
    });

    test('is said while recording, and unsaid once a sound comes', () async {
      recorder.dispose();
      recorder = MeetingRecorder(
        audio: audio,
        folders: () async => root,
        sense: CallSense(hold: Duration.zero),
        nothingHeardFor: const Duration(milliseconds: 40),
      );
      await recorder.init();
      await recorder.record();
      audio.play(const Duration(seconds: 3));
      await silence();
      expect((recorder.value as Recording).nothingHeard, isFalse);
      await settle(const Duration(milliseconds: 60));
      expect((recorder.value as Recording).nothingHeard, isTrue);

      audio.soundLevel(0.2);
      await settle();
      expect((recorder.value as Recording).nothingHeard, isFalse);
      await settle(const Duration(milliseconds: 60));
      expect((recorder.value as Recording).nothingHeard, isFalse);
      await recorder.stop();
      expect((recorder.value as Ended).tracks, isNotNull);
    });

    test('is not said where the platform sends no levels', () async {
      recorder.dispose();
      recorder = MeetingRecorder(
        audio: audio,
        folders: () async => root,
        sense: CallSense(hold: Duration.zero),
        nothingHeardFor: const Duration(milliseconds: 20),
      );
      await recorder.init();
      await recorder.record();
      await settle(const Duration(milliseconds: 60));
      expect((recorder.value as Recording).nothingHeard, isFalse);
    });
  });

  group('a call moving to a new process', () {
    const helper = CallApp(
      pid: 778,
      bundleId: 'com.google.Chrome',
      name: 'Google Chrome',
    );

    test('is the same call: its recording goes on', () async {
      audio.startCall(_chrome);
      await settle();
      await recorder.record();
      audio
        ..startCall(helper)
        ..endCall(_chrome);
      await settle(_grace * 2);
      final state = recorder.value as Recording;
      expect(state.call, helper);

      audio.endCall(helper);
      expect((await whenEnded()).reason, EndReason.callEnded);
    });

    test('the same call, when asked about, is asked about once', () async {
      audio.startCall(_chrome);
      await settle();
      audio
        ..endCall(_chrome)
        ..startCall(helper);
      await settle(_grace * 2);
      expect((recorder.value as Asked).call, helper);
    });

    test('two apps with no bundle id are two calls, not one, and the '
        'recording goes on while either is', () async {
      const first = CallApp(pid: 901, bundleId: '', name: 'Call');
      const second = CallApp(pid: 902, bundleId: '', name: 'Other');
      audio.startCall(first);
      await settle();
      await recorder.record();
      audio.startCall(second);
      await settle();
      expect((recorder.value as Recording).call, first);

      audio.endCall(first);
      await Future<void>.delayed(_grace * 2);
      expect((recorder.value as Recording).call, second);
      audio.endCall(second);
      expect((await whenEnded()).reason, EndReason.callEnded);
    });

    test('the same call, once declined, is not asked about again', () async {
      audio.startCall(_chrome);
      await settle();
      recorder.decline();
      audio.startCall(helper);
      await settle();
      expect(recorder.value, isA<NotRecording>());
    });
  });

  group('a call with Kapy gives way', () {
    test('from before the microphone opens until it is let go, off the '
        'record too', () async {
      audio.startCall(_zoom);
      await settle();
      expect(recorder.value, isA<Asked>());
      expect(inAppSound.recording.value, isFalse);
      await recorder.record();
      expect(audio.toldAtStart, isTrue);
      await recorder.pause();
      await settle();
      expect(inAppSound.recording.value, isTrue);
      await recorder.resume();
      audio.play(const Duration(seconds: 1));
      await recorder.stop();
      await settle();
      expect(inAppSound.recording.value, isFalse);
    });

    test('until it is thrown away', () async {
      await recorder.record();
      await recorder.stopAndDelete();
      await settle();
      expect(inAppSound.recording.value, isFalse);
    });

    test('until one that heard nothing ends, keeping nothing', () async {
      await recorder.record();
      audio.play(const Duration(seconds: 15));
      audio.soundLevel(0);
      await settle();
      expect(inAppSound.recording.value, isTrue);
      await recorder.stop();
      expect((recorder.value as Ended).reason, EndReason.silent);
      expect(root.listSync(recursive: true), isEmpty);
      await settle();
      expect(inAppSound.recording.value, isFalse);
    });

    test('and hears again when a recorder cannot start', () async {
      audio.startError = const MeetingAudioException(
        MeetingAudioError.microphoneRefused,
      );
      await expectLater(
        recorder.record(),
        throwsA(isA<MeetingAudioException>()),
      );
      await settle();
      expect(audio.toldAtStart, isTrue);
      expect(inAppSound.recording.value, isFalse);
    });
  });

  group('a very long recording', () {
    const longest = Duration(milliseconds: 150);

    /// What the recorder went through up to the next recording, and the
    /// folders then: taken as that recording starts, so a runner however
    /// slow can't let a later split in.
    Future<({List<MeetingRecorderState> seen, List<FileSystemEntity> folders})>
    untilNext([Future<void> Function()? during]) async {
      final seen = <MeetingRecorderState>[];
      final next =
          Completer<
            ({List<MeetingRecorderState> seen, List<FileSystemEntity> folders})
          >();
      void note() {
        final state = recorder.value;
        seen.add(state);
        if (state is Recording &&
            seen.any((one) => one is Ended) &&
            !next.isCompleted) {
          next.complete((seen: List.of(seen), folders: root.listSync()));
        }
      }

      recorder.addListener(note);
      try {
        await during?.call();
        return await next.future.timeout(const Duration(seconds: 10));
      } finally {
        recorder.removeListener(note);
      }
    }

    test('goes on as the next recording, the first kept whole', () async {
      recorder.dispose();
      recorder = make(longest: longest);
      await recorder.init();
      await recorder.record(call: _zoom);
      audio.play(const Duration(seconds: 2));
      final (:seen, :folders) = await untilNext();
      final ended = seen.whereType<Ended>().single;
      expect(ended.reason, EndReason.split);
      expect(ended.tracks!.room, isNotNull);
      expect((seen.last as Recording).call, _zoom);
      expect(folders, hasLength(2));
    });

    test('and a call with Kapy isn\'t let back in between', () async {
      recorder.dispose();
      recorder = make(longest: longest);
      await recorder.init();
      final told = <bool>[];
      void note() => told.add(inAppSound.recording.value);
      inAppSound.recording.addListener(note);
      addTearDown(() => inAppSound.recording.removeListener(note));
      await recorder.record(call: _zoom);
      audio.play(const Duration(seconds: 2));
      await untilNext();
      expect(told, [true]);
    });

    test('off the record, it waits for Resume to start the next', () async {
      recorder.dispose();
      recorder = make(longest: longest);
      await recorder.init();
      await recorder.record(call: _zoom);
      audio.play(const Duration(seconds: 1));
      await recorder.pause();
      await settle(longest * 2);
      expect(recorder.value, isA<OffTheRecord>());
      expect(root.listSync(), hasLength(1));

      final (:seen, :folders) = await untilNext(recorder.resume);
      expect(seen.whereType<Ended>().single.reason, EndReason.split);
      expect(seen.last, isA<Recording>());
      expect(folders, hasLength(2));
    });
  });

  group('two calls, and what isn’t a call', () {
    const teams = CallApp(
      pid: 620,
      bundleId: 'com.microsoft.teams2',
      name: 'Microsoft Teams',
    );
    const siri = CallApp(pid: 872, bundleId: 'com.apple.CoreSpeech', name: '');

    test('a call that starts while another is asked about is asked about '
        'next', () async {
      audio.startCall(_zoom);
      await settle();
      audio.startCall(teams);
      await settle();
      expect((recorder.value as Asked).call, _zoom);
      recorder.decline();
      expect((recorder.value as Asked).call, teams);
    });

    test('a call takes the place of an ask whose app has let go of the '
        'microphone', () async {
      audio.startCall(_zoom);
      await settle();
      audio.endCall(_zoom);
      audio.startCall(teams);
      await settle();
      expect((recorder.value as Asked).call, teams);
      await settle(_grace * 2);
      expect((recorder.value as Asked).call, teams);
    });

    test('once an ask closes as its call ends, a call still on is asked '
        'about', () async {
      audio.startCall(_zoom);
      await settle();
      audio.startCall(teams);
      await settle();
      audio.endCall(_zoom);
      await settle(_grace * 2);
      expect((recorder.value as Asked).call, teams);
    });

    test('a recording ends with its call though a call said no to is '
        'still on', () async {
      audio.startCall(_zoom);
      await settle();
      audio.startCall(teams);
      await settle();
      recorder.decline();
      expect((recorder.value as Asked).call, teams);
      await recorder.record();
      expect((recorder.value as Recording).call, teams);

      audio.endCall(teams);
      expect((await whenEnded()).reason, EndReason.callEnded);
      await settle(_grace * 2);
      expect(recorder.value, isA<Ended>());
    });

    test('when the call asked about next ends, a call said no to that goes '
        'on is neither asked about nor recorded', () async {
      audio.startCall(_zoom);
      await settle();
      audio.startCall(teams);
      await settle();
      recorder.decline();
      expect((recorder.value as Asked).call, teams);

      audio.endCall(teams);
      await settle(_grace * 2);
      expect(recorder.value, isA<NotRecording>());
      expect(audio.calledLog, isNot(contains('start')));
    });

    test(
      'Siri’s listener is never asked about, nor what Spokenly hears',
      () async {
        audio
          ..listen(siri)
          ..playing(siri)
          ..listen(const CallApp(pid: 9, bundleId: 'app.spokenly', name: 'S'));
        await settle();
        expect(recorder.value, isA<NotRecording>());
      },
    );

    test('a recording made while Siri’s listener is on ends with the call, '
        'the listener staying on', () async {
      audio.listen(siri);
      audio.startCall(_zoom);
      await settle();
      await recorder.record();
      audio.play(const Duration(seconds: 1));
      final started = DateTime.now();
      audio.endCall(_zoom);
      expect((await whenEnded()).reason, EndReason.callEnded);
      expect(
        DateTime.now().difference(started),
        lessThan(_grace + const Duration(seconds: 1)),
      );
    });
  });

  test('a call that lets go of the microphone for a moment, longer than '
      'the sense waits to judge it but inside the grace, records on', () async {
    final rejoin = MeetingRecorder(
      audio: audio,
      folders: () async => root,
      callEndGrace: const Duration(milliseconds: 600),
      sense: CallSense(hold: const Duration(milliseconds: 400)),
    );
    addTearDown(rejoin.dispose);
    await rejoin.init();
    audio.startCall(_zoom);
    await settle(const Duration(milliseconds: 450));
    expect((rejoin.value as Asked).call, _zoom);
    await rejoin.record();
    expect(rejoin.value, isA<Recording>());

    audio.endCall(_zoom);
    await settle(const Duration(milliseconds: 350));
    audio.startCall(_zoom);
    await settle(const Duration(milliseconds: 1000));
    expect(
      (rejoin.value as Recording).call,
      _zoom,
      reason: 'back inside the grace, so the same recording goes on',
    );
  });

  // The quiet is timed on real timers, so what is checked is when each
  // change came, read off one stopwatch, never that a change hasn't come by
  // a given wait: a machine that stalls between starting a timer and the
  // test's next step only makes a wait longer (KAPY-339's Suite 52395273766).
  group('nobody heard for a while', () {
    const quiet = Duration(milliseconds: 400);
    const answer = Duration(milliseconds: 300);
    late MeetingRecorder quietly;
    late Stopwatch watch;

    /// When "Still in the call?" came up, and when the recording ended.
    late List<Duration> asks;
    late List<Duration> ends;

    bool asking() => switch (quietly.value) {
      Recording(:final stillThere) => stillThere,
      _ => false,
    };

    setUp(() async {
      audio.watchesVoices = true;
      quietly = MeetingRecorder(
        audio: audio,
        folders: () async => root,
        callEndGrace: _grace,
        quietFor: quiet,
        stillThereFor: answer,
        sense: CallSense(hold: Duration.zero),
      );
      addTearDown(quietly.dispose);
      watch = Stopwatch()..start();
      asks = [];
      ends = [];
      var asked = false;
      quietly.addListener(() {
        if (asking() && !asked) asks.add(watch.elapsed);
        asked = asking();
        if (quietly.value is Ended) ends.add(watch.elapsed);
      });
      await quietly.init();
    });

    /// The first "Still in the call?" after [after].
    Future<Duration> askedAfter(Duration after) async {
      final by = watch.elapsed + const Duration(seconds: 10);
      while (watch.elapsed < by) {
        for (final at in asks) {
          if (at > after) return at;
        }
        await settle(const Duration(milliseconds: 10));
      }
      fail('never asked after $after');
    }

    /// No sooner than [quiet] after [from]: a timer never fires early.
    void timedFrom(Duration asked, Duration from, {Duration wait = quiet}) =>
        expect(
          asked - from,
          greaterThanOrEqualTo(wait - const Duration(milliseconds: 2)),
          reason: 'asked ${asked - from} after, not $wait',
        );

    Future<Ended> ended() async {
      final done = Completer<Ended>();
      void check() {
        if (quietly.value case final Ended state when !done.isCompleted) {
          done.complete(state);
        }
      }

      quietly.addListener(check);
      check();
      try {
        return await done.future.timeout(const Duration(seconds: 10));
      } finally {
        quietly.removeListener(check);
      }
    }

    test('asks "Still in the call?", then stops by itself and keeps what '
        'it has, saying why', () async {
      final started = watch.elapsed;
      await quietly.record(call: _zoom);
      audio.play(const Duration(seconds: 2));
      final asked = await askedAfter(Duration.zero);
      timedFrom(asked, started);
      expect(asks, hasLength(1));

      final end = await ended();
      expect(end.reason, EndReason.quiet);
      expect(end.tracks, isNotNull);
      expect(end.tracks!.stoppedQuiet, isTrue);
      expect(audio.calledLog.last, 'stop');
      timedFrom(ends.single, asked, wait: answer);
    });

    test('stopped by itself with nothing heard, it keeps nothing and says '
        'why', () async {
      await quietly.record(call: _zoom);
      audio.play(const Duration(seconds: 2));
      for (var i = 0; i < 5; i++) {
        audio.soundLevel(0);
      }
      await askedAfter(Duration.zero);
      final end = await ended();
      expect(end.reason, EndReason.silent);
      expect(end.tracks, isNull);
      expect(root.listSync(recursive: true), isEmpty);
    });

    test('stopped by itself with its folder held, it still ends, and is kept '
        'for the next start', () async {
      await quietly.record(call: _zoom);
      audio.play(const Duration(seconds: 2));
      await askedAfter(Duration.zero);
      final folder = recordingFolder();
      hold(folder);
      final end = await ended();
      expect(end.reason, EndReason.quiet);

      letGo(folder);
      final kept = await quietly.recover();
      expect(kept, hasLength(1), reason: 'what it had is kept');
      expect(kept.single.room, isNotNull);
    }, skip: Platform.isWindows ? 'holds a folder with chmod' : null);

    test('voices on either track keep it from asking; loudness alone '
        'does not', () async {
      final started = watch.elapsed;
      await quietly.record(call: _zoom);
      audio.play(const Duration(seconds: 2));
      final voices = <Duration>[];
      for (var i = 0; i < 6; i++) {
        await settle(const Duration(milliseconds: 80));
        audio.soundLevel(0.5);
        voices.add(watch.elapsed);
        audio.voice(i.isEven ? MeetingTrack.call : MeetingTrack.room);
      }
      // Only a stall longer than [quiet] between two voices could ask.
      for (final at in asks) {
        timedFrom(at, voices.lastWhere((v) => v < at, orElse: () => started));
      }
      final heard = watch.elapsed;
      final loud = asks.length;
      // Loud right up to the ask: loudness that kept it from asking would
      // leave it never asking, and a stall only brings the ask sooner.
      final by = heard + const Duration(seconds: 10);
      while (asks.length == loud) {
        if (watch.elapsed > by) fail('a fan kept it from asking');
        await settle(const Duration(milliseconds: 60));
        audio.soundLevel(0.8);
      }
      final asked = asks[loud];
      expect(asks, hasLength(loud + 1), reason: 'a fan is loud, and nobody');
      timedFrom(asked, voices.last);
    });

    test('someone speaking, or Keep recording, answers it and times the '
        'quiet again', () async {
      await quietly.record(call: _zoom);
      audio.play(const Duration(seconds: 2));
      await askedAfter(Duration.zero);
      final spoke = watch.elapsed;
      audio.voice(MeetingTrack.room);
      await settle();
      expect(asking(), isFalse);

      final asked = await askedAfter(spoke);
      timedFrom(asked, spoke);
      final answered = watch.elapsed;
      quietly.keepRecording();
      expect(asking(), isFalse);
      final again = await askedAfter(answered);
      timedFrom(again, answered);
      expect(ends, isEmpty, reason: 'Keep recording kept it going');
      expect(quietly.value, isA<Recording>());
    });

    test('Stop while asked keeps it as stopped by the person', () async {
      await quietly.record(call: _zoom);
      audio.play(const Duration(seconds: 2));
      await askedAfter(Duration.zero);
      expect(asking(), isTrue);
      await quietly.stop();
      final end = quietly.value as Ended;
      expect(end.reason, EndReason.stopped);
      expect(end.tracks!.stoppedQuiet, isFalse);
    });

    test('off the record never counts as quiet; back on it, the quiet is '
        'timed from then', () async {
      await quietly.record(call: _zoom);
      audio.play(const Duration(seconds: 1));
      await settle(quiet ~/ 4);
      final before = asks.length;
      await quietly.pause();
      final paused = watch.elapsed;
      await settle(quiet + answer + const Duration(milliseconds: 50));
      expect(quietly.value, isA<OffTheRecord>());
      final resumed = watch.elapsed;
      expect(
        asks.where((at) => at > paused),
        isEmpty,
        reason: 'never asked off the record',
      );
      await quietly.resume();
      audio.play(const Duration(seconds: 1));
      final asked = await askedAfter(resumed);
      timedFrom(asked, resumed);
      expect(asks, hasLength(before + 1));
      expect(ends, isEmpty);
    });

    test('where voices aren\'t told apart, it never asks', () async {
      audio.watchesVoices = false;
      await quietly.record(call: _zoom);
      audio.play(const Duration(seconds: 2));
      await settle(quiet + answer + const Duration(milliseconds: 80));
      expect(quietly.value, isA<Recording>());
      expect(asks, isEmpty);
    });
  });

  group('what was recorded is not lost', () {
    test('a full disk ends the recording and keeps it', () async {
      await recorder.record();
      audio.play(const Duration(seconds: 3));
      audio.fillDisk();
      final ended = await whenEnded();
      expect(ended.reason, EndReason.diskFull);
      expect(
        _near(
          await length(ended.tracks!.room!),
          frameTime(framesIn(const Duration(seconds: 3))),
        ),
        isTrue,
      );
      expect(
        audio.calledLog,
        isNot(contains('stop')),
        reason: 'the recorder had already stopped',
      );
    });

    test('a disk too full to finish keeps the pieces for next time', () async {
      recorder.dispose();
      var full = true;
      recorder = make(
        write: (file, bytes) async {
          if (full) {
            await file.writeAsBytes(bytes.sublist(0, bytes.length ~/ 3));
            throw const FileSystemException('No space left on device');
          }
          await file.writeAsBytes(bytes, flush: true);
        },
      );
      await recorder.init();
      await recorder.record();
      audio.play(const Duration(seconds: 3));
      audio.fillDisk();
      final ended = await whenEnded();
      expect(ended.reason, EndReason.diskFull);
      expect(ended.tracks, isNull);
      final folder = root.listSync().single as Directory;
      final names = folder.listSync().map((e) => e.uri.pathSegments.last);
      expect(names, isNot(contains('room.m4a')), reason: 'no half file');
      expect(names, containsAll(['room-001.aac', 'call-001.aac']));

      full = false;
      final recovered = await recorder.recover();
      expect(recovered, hasLength(1));
      expect(text(recovered.single.room!), contains('ROOM'));
      expect(await MeetingFolder.unfinishedIn(root), isEmpty);
    });

    test('a quit part-way loses only the frame being written', () async {
      await recorder.record();
      audio.play(const Duration(seconds: 2));
      await recorder.pause();
      await recorder.resume();
      audio.play(const Duration(seconds: 2));
      audio.killMidFrame();

      // The next launch.
      recorder.dispose();
      audio = FakeMeetingAudio();
      recorder = make();
      await recorder.init();
      final recovered = await recorder.recover();
      final tracks = recovered.single;
      final two = frameTime(framesIn(const Duration(seconds: 2)));
      expect(tracks.roomPieces.map((p) => p.length), [two, two]);
      expect(tracks.callPieces.map((p) => p.length), [two, two]);
      expect(_near(await length(tracks.room!), two * 2), isTrue);
      expect(_near(await length(tracks.call!), two * 2), isTrue);
      expect(await recorder.recover(), isEmpty, reason: 'finished once');
    });

    test(
      'sleeping starts a new piece, with the time asleep left out',
      () async {
        await recorder.record();
        audio.play(const Duration(seconds: 2));
        audio.sleep();
        audio.play(const Duration(minutes: 10));
        audio.wake();
        audio.play(const Duration(seconds: 2));
        await settle();
        await recorder.stop();
        final pieces = (recorder.value as Ended).tracks!.roomPieces;
        expect(pieces.map((p) => p.at), [
          Duration.zero,
          const Duration(minutes: 10, seconds: 2),
        ]);
      },
    );

    test('a recording under way is not finished by recover', () async {
      await recorder.record();
      audio.play(const Duration(seconds: 1));
      expect(await recorder.recover(), isEmpty);
      expect(recorder.value, isA<Recording>());
    });
  });

  group('the person\'s rules', () {
    /// The recorder, now following [rule], and [stopWithCall] if given.
    Future<void> following(
      FutureOr<MeetingStart?> Function(CallApp call) rule, {
      bool Function()? stopWithCall,
    }) async {
      recorder.dispose();
      recorder = MeetingRecorder(
        audio: audio,
        folders: () async => root,
        callEndGrace: _grace,
        sense: CallSense(hold: Duration.zero),
        rule: rule,
        stopWithCall: stopWithCall,
      );
      await recorder.init();
    }

    /// The recording [following]'s rule starts by itself, once its folder
    /// is made: a settle alone is too short for that on a busy computer.
    Future<Recording> started() async {
      for (var i = 0; i < 400 && recorder.value is! Recording; i++) {
        await settle();
      }
      return recorder.value as Recording;
    }

    test('a meeting joined from Kapy Notes, in the browser its link opens, '
        'is asked about like any other call, and records by itself only when '
        'that meeting is set to Record', () async {
      final prefs = MeetingPrefs(MemoryLocalStore());
      final one = event(
        calendar(googleAccount(), 'sam@rivera.studio', 'Work'),
        'sync',
        DateTime.now().subtract(const Duration(minutes: 2)),
      );
      final sync = CalendarEvent(
        kind: one.kind,
        accountId: one.accountId,
        calendarId: one.calendarId,
        eventId: one.eventId,
        title: 'Weekly design sync',
        start: one.start,
        end: one.end,
        videoLink: Uri.parse('https://meet.google.com/abc-defg-hij'),
      );
      await following(meetingRule(prefs, readMeetings: (_, _) async => [sync]));
      audio.startCall(_chrome);
      for (var i = 0; i < 400 && recorder.value is! Asked; i++) {
        await settle();
      }
      expect((recorder.value as Asked).call, _chrome);
      expect(audio.calledLog, isNot(contains('start')));
      recorder.decline();
      audio.endCall(_chrome);
      await Future<void>.delayed(_grace * 2);

      prefs.setMeetingStart(meetingSeriesKeys(sync), MeetingStart.record);
      audio.startCall(_chrome);
      final state = await started();
      expect(state.byItself, isTrue);
      expect(state.call, _chrome);
      await recorder.stopAndDelete();
    });

    test('ask asks, and records nothing', () async {
      await following((_) => MeetingStart.ask);
      audio.startCall(_zoom);
      await settle();
      expect((recorder.value as Asked).call, _zoom);
      expect(audio.calledLog, isNot(contains('start')));
    });

    test('never, or a call that doesn\'t count, is let be', () async {
      await following((call) => call == _zoom ? MeetingStart.never : null);
      audio
        ..startCall(_zoom)
        ..startCall(_chrome);
      await settle();
      expect(recorder.value, isA<NotRecording>());
      expect(audio.calledLog, isNot(contains('start')));
      expect(root.listSync(), isEmpty);
    });

    test('record starts by itself, says so, and records the call', () async {
      await following((_) => MeetingStart.record);
      audio.startCall(_zoom);
      final state = await started();
      expect(state.byItself, isTrue);
      expect(state.call, _zoom);
      expect(audio.calledLog, contains('start'));

      await recorder.pause();
      expect((recorder.value as OffTheRecord).byItself, isTrue);
      await recorder.resume();
      expect((recorder.value as Recording).byItself, isTrue);

      // Don't record: nothing is kept.
      await recorder.stopAndDelete();
      expect(root.listSync(), isEmpty);
    });

    test('record asks instead while its note would have no room', () async {
      await following((_) => MeetingStart.record);
      recorder.hasRoom = () async => false;
      audio.startCall(_zoom);
      for (var i = 0; i < 400 && recorder.value is! Asked; i++) {
        await settle();
      }
      expect((recorder.value as Asked).call, _zoom);
      expect(audio.calledLog, isNot(contains('start')));
    });

    test(
      'record asks instead when whether there is room cannot be told',
      () async {
        await following((_) => MeetingStart.record);
        recorder.hasRoom = () async => throw StateError('no account yet');
        audio.startCall(_zoom);
        for (var i = 0; i < 400 && recorder.value is! Asked; i++) {
          await settle();
        }
        expect((recorder.value as Asked).call, _zoom);
        expect(audio.calledLog, isNot(contains('start')));
      },
    );

    test('a call going quiet keeps that it started by itself', () async {
      await following((_) => MeetingStart.record);
      audio.startCall(_zoom);
      await started();
      audio.callSilence(true);
      await settle();
      final state = recorder.value as Recording;
      expect(state.callSilent, isTrue);
      expect(state.byItself, isTrue);
      await recorder.stopAndDelete();
    });

    test(
      'a recording the person starts while the rule thinks is let be',
      () async {
        final answer = Completer<MeetingStart?>();
        await following((_) => answer.future);
        audio.startCall(_zoom);
        await settle();
        await recorder.record();
        answer.complete(MeetingStart.ask);
        await settle();
        final state = recorder.value as Recording;
        expect(state.byItself, isFalse);
        await recorder.stopAndDelete();
      },
    );

    test('a recording the person started is not by itself', () async {
      await following((_) => MeetingStart.ask);
      audio.startCall(_zoom);
      await settle();
      await recorder.record();
      expect((recorder.value as Recording).byItself, isFalse);
    });

    test('record that can\'t start keeps nothing and asks nothing', () async {
      await following((_) => MeetingStart.record);
      audio.startError = const MeetingAudioException(
        MeetingAudioError.microphoneRefused,
      );
      audio.startCall(_zoom);
      for (var i = 0; i < 200 && !audio.calledLog.contains('start'); i++) {
        await settle();
      }
      await settle();
      expect(audio.calledLog, contains('start'));
      expect(recorder.value, isA<NotRecording>());
      expect(root.listSync(), isEmpty);
    });

    test('a call that ends while the rule thinks is let be', () async {
      final answer = Completer<MeetingStart?>();
      await following((_) => answer.future);
      audio.startCall(_zoom);
      await settle();
      audio.endCall(_zoom);
      await settle(_grace * 2);
      answer.complete(MeetingStart.record);
      await settle();
      expect(recorder.value, isA<NotRecording>());
      expect(audio.calledLog, isNot(contains('start')));
    });

    test(
      'a second call while the first is being judged waits its turn',
      () async {
        final first = Completer<MeetingStart?>();
        await following(
          (call) => call == _zoom ? first.future : MeetingStart.ask,
        );
        audio
          ..startCall(_zoom)
          ..startCall(_chrome);
        await settle();
        expect((recorder.value as Asked).call, _chrome);
        first.complete(MeetingStart.record);
        await settle();
        expect((recorder.value as Asked).call, _chrome);
        expect(audio.calledLog, isNot(contains('start')));
      },
    );

    test('a rule that fails asks', () async {
      await following((_) => throw StateError('no calendar'));
      audio.startCall(_zoom);
      await settle();
      expect((recorder.value as Asked).call, _zoom);
    });

    test(
      'with Stop when the call ends off, the call ending changes nothing',
      () async {
        var stop = false;
        await following((_) => MeetingStart.record, stopWithCall: () => stop);
        audio.startCall(_zoom);
        await started();
        audio.play(const Duration(seconds: 1));
        audio.endCall(_zoom);
        await settle(_grace * 2);
        expect(recorder.value, isA<Recording>());

        // Turned back on: the next call's end ends its recording.
        stop = true;
        audio.startCall(_zoom);
        await settle();
        audio.endCall(_zoom);
        expect((await whenEnded()).reason, EndReason.callEnded);
      },
    );
  });

  test('a recording of nothing leaves nothing', () async {
    await recorder.record();
    await recorder.stop();
    final ended = recorder.value as Ended;
    expect(ended.tracks, isNull);
    expect(root.listSync(), isEmpty);
  });
}

Duration frameTime(int frames) =>
    Duration(microseconds: frames * 1024 * 1000000 ~/ 16000);

/// Within a frame: an MPEG-4 file's length is counted in milliseconds.
bool _near(Duration a, Duration b) =>
    (a - b).abs() <= const Duration(milliseconds: 64);

Map<String, int> _sizes(Directory root) => {
  for (final f in root.listSync(recursive: true).whereType<File>())
    f.path: f.lengthSync(),
};

/// A recorder that says the call's sound is lost before `start` answers,
/// as MeetingRecorder.swift can when the tap can't be made.
class _LosesCallAtStart extends FakeMeetingAudio {
  @override
  Future<void> start(String folder) async {
    await super.start(folder);
    loseCallSound();
    await Future<void>.delayed(Duration.zero);
  }
}

class _SilentAtStart extends FakeMeetingAudio {
  @override
  Future<void> start(String folder) async {
    await super.start(folder);
    callSilence(true);
    await Future<void>.delayed(Duration.zero);
  }
}
