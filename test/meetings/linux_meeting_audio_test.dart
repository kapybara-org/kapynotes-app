import 'dart:async';
import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/meetings/linux_meeting_audio.dart';
import 'package:kapy_notes/meetings/meeting_audio.dart';

import 'fake_linux_sound.dart';

const _room = 1000;
const _call = 2000;
const _offTheRecord = 7777;

/// 50 ms of 16 kHz sound: what a capture hands over at a time.
const _chunk = 800;

void main() {
  late FakeLinuxSound sound;
  late FakeSleep sleep;
  late List<MeetingAudioEvent> events;

  setUp(() {
    sound = FakeLinuxSound();
    sleep = FakeSleep();
    events = [];
  });

  LinuxMeetingAudio audioIn(FakeAsync time) {
    final audio = LinuxMeetingAudio(
      pulse: sound.pulse(),
      start: sound.start,
      run: sound.run,
      sleep: sleep,
      freeBytes: (_) => sound.freeBytes,
      clock: () => time.elapsed,
    );
    audio.events.listen(events.add);
    return audio;
  }

  /// Starts a recording into /meetings/a and lets the microphone answer.
  LinuxMeetingAudio recording(FakeAsync time) {
    final audio = audioIn(time);
    var started = false;
    unawaited(audio.start('/meetings/a').then((_) => started = true));
    time.flushMicrotasks();
    sound.capture(MeetingTrack.room).say(pcm(_chunk, _room));
    sound.capture(MeetingTrack.call).say(pcm(_chunk, _call));
    time.flushMicrotasks();
    expect(started, isTrue);
    return audio;
  }

  /// [seconds] of the meeting go by, both sources giving their sound.
  void play(
    FakeAsync time,
    double seconds, {
    int room = _room,
    int call = _call,
  }) {
    final steps = (seconds * 20).round();
    for (var i = 0; i < steps; i++) {
      time.elapse(const Duration(milliseconds: 50));
      for (final (track, value) in [
        (MeetingTrack.room, room),
        (MeetingTrack.call, call),
      ]) {
        final captures = sound.captures(track);
        if (captures.isNotEmpty && captures.last.running) {
          captures.last.say(pcm(_chunk, value));
        }
      }
      time.flushMicrotasks();
    }
  }

  Iterable<SegmentStarted> segments() => events.whereType<SegmentStarted>();

  group('hearing', () {
    test('the call and the room where there is an output; the room only '
        'where there is none', () {
      fakeAsync((time) {
        final audio = audioIn(time);
        MeetingHearing? heard;
        unawaited(audio.hearing().then((h) => heard = h));
        time.flushMicrotasks();
        expect(heard, MeetingHearing.callAndRoom);
        sound.info = 'Default Source: mic\n';
        unawaited(audio.hearing().then((h) => heard = h));
        time.flushMicrotasks();
        expect(heard, MeetingHearing.roomOnly);
      });
    });

    test('without pactl, ffmpeg says whether there is a monitor', () {
      fakeAsync((time) {
        sound.pactlMissing = true;
        final audio = audioIn(time);
        MeetingHearing? heard;
        sound.ffmpegSources =
            'Auto-detected sources for pulse:\n'
            '  speakers.monitor [Monitor of Speakers]\n'
            '* mic [Mic]\n';
        unawaited(audio.hearing().then((h) => heard = h));
        time.flushMicrotasks();
        expect(heard, MeetingHearing.callAndRoom);
        sound.ffmpegSources = 'Auto-detected sources for pulse:\n* mic [Mic]\n';
        unawaited(audio.hearing().then((h) => heard = h));
        time.flushMicrotasks();
        expect(heard, MeetingHearing.roomOnly);
      });
    });

    test('notices calls only where pactl is installed', () {
      fakeAsync((time) {
        bool? notices;
        unawaited(audioIn(time).noticesCalls().then((n) => notices = n));
        time.flushMicrotasks();
        expect(notices, isTrue);
        sound.pactlMissing = true;
        unawaited(audioIn(time).noticesCalls().then((n) => notices = n));
        time.flushMicrotasks();
        expect(notices, isFalse);
      });
    });

    test('asks nothing and starts nothing', () {
      fakeAsync((time) {
        unawaited(audioIn(time).hearing());
        time.flushMicrotasks();
        expect(sound.processes, isEmpty);
      });
    });
  });

  group('recording', () {
    test('without pactl it still records, the room and the call, from what '
        'ffmpeg finds', () {
      fakeAsync((time) {
        sound.pactlMissing = true;
        sound.ffmpegSources =
            'Auto-detected sources for pulse:\n'
            '  speakers.monitor [Monitor of Speakers]\n'
            '* mic [Mic]\n';
        recording(time);
        play(time, 1);
        final room = sound.encoder(MeetingTrack.room, 1);
        final call = sound.encoder(MeetingTrack.call, 1);
        expect(room.arguments.last, '/meetings/a/room-001.aac');
        expect(call.arguments.last, '/meetings/a/call-001.aac');
        expect(room.samples, contains(_room));
        expect(call.samples, contains(_call));
        expect(segments().single.index, 1);
      });
    });

    test('each track is its own ADTS piece, from the default microphone and '
        'the default output’s monitor, and neither hears the other', () {
      fakeAsync((time) {
        recording(time);
        play(time, 1);
        final room = sound.encoder(MeetingTrack.room, 1);
        final call = sound.encoder(MeetingTrack.call, 1);
        expect(room.arguments, containsAllInOrder(['-f', 'adts']));
        expect(room.arguments.last, '/meetings/a/room-001.aac');
        expect(call.arguments.last, '/meetings/a/call-001.aac');
        String device(MeetingTrack track) {
          final args = sound.capture(track).arguments;
          return args[args.indexOf('-i') + 1];
        }

        expect(device(MeetingTrack.room), 'mic');
        expect(device(MeetingTrack.call), 'speakers.monitor');
        expect(room.samples.where((s) => s != 0), everyElement(_room));
        expect(call.samples.where((s) => s != 0), everyElement(_call));
        expect(room.samples, contains(_room));
        expect(call.samples, contains(_call));
        expect(segments().single.index, 1);
        expect(segments().single.at, Duration.zero);
      });
    });

    test('off the record kills both captures before it answers, nothing '
        'they still send reaches a file, and back on the record is a new '
        'piece', () {
      fakeAsync((time) {
        final audio = recording(time);
        play(time, 2);
        final room = sound.capture(MeetingTrack.room);
        final call = sound.capture(MeetingTrack.call);
        var paused = false;
        unawaited(audio.pause().then((_) => paused = true));
        // Sent as the person pressed it, and after.
        room.say(pcm(_chunk, _offTheRecord));
        call.say(pcm(_chunk, _offTheRecord));
        time.flushMicrotasks();
        expect(paused, isTrue);
        expect(room.killedWith, ProcessSignal.sigkill);
        expect(call.killedWith, ProcessSignal.sigkill);
        expect(
          sound.running,
          isEmpty,
          reason: 'nothing captures, nothing encodes',
        );
        expect(sound.encoder(MeetingTrack.room, 1).stdinClosed, isTrue);
        expect(sound.encoder(MeetingTrack.call, 1).stdinClosed, isTrue);

        play(time, 3, room: _offTheRecord, call: _offTheRecord);
        expect(sound.captures(MeetingTrack.room), hasLength(1));

        unawaited(audio.resume());
        time.flushMicrotasks();
        play(time, 1);
        unawaited(audio.stop());
        time.flushMicrotasks();

        for (final encoder in sound.encoders) {
          expect(encoder.samples, isNot(contains(_offTheRecord)));
        }
        expect(segments().map((s) => s.index), [1, 2]);
        expect(segments().last.at.inMilliseconds, closeTo(5000, 100));
        expect(sound.encoder(MeetingTrack.room, 2).samples, contains(_room));
        expect(sound.running, isEmpty);
      });
    });

    test('both tracks of a piece are the same length: the shorter is filled '
        'out with silence', () {
      fakeAsync((time) {
        final audio = recording(time);
        play(time, 1);
        sound.capture(MeetingTrack.room).say(pcm(_chunk * 3, _room));
        time.flushMicrotasks();
        unawaited(audio.stop());
        time.flushMicrotasks();
        final room = sound.encoder(MeetingTrack.room, 1).samples;
        final call = sound.encoder(MeetingTrack.call, 1).samples;
        expect(call.length, room.length);
        expect(call.sublist(call.length - _chunk * 2), everyElement(0));
      });
    });

    test('a source that stops giving is caught up with silence by the '
        'clock, and its track stays lined up with the other', () {
      fakeAsync((time) {
        recording(time);
        play(time, 1);
        // The output's monitor gives nothing for three seconds.
        for (var i = 0; i < 60; i++) {
          time.elapse(const Duration(milliseconds: 50));
          sound.capture(MeetingTrack.room).say(pcm(_chunk, _room));
          time.flushMicrotasks();
        }
        play(time, 1);
        final room = sound.encoder(MeetingTrack.room, 1).samples.length;
        final call = sound.encoder(MeetingTrack.call, 1).samples.length;
        expect(
          (room - call).abs(),
          lessThan(LinuxMeetingAudio.sampleRate ~/ 5),
        );
      });
    });

    test('a source that keeps up gets no silence added', () {
      fakeAsync((time) {
        recording(time);
        play(time, 5);
        final room = sound.encoder(MeetingTrack.room, 1).samples;
        expect(room.where((s) => s == 0), isEmpty);
      });
    });

    test('a track’s first samples are put where they were captured', () {
      fakeAsync((time) {
        final audio = audioIn(time);
        unawaited(audio.start('/meetings/a'));
        time.flushMicrotasks();
        time.elapse(const Duration(milliseconds: 150));
        sound.capture(MeetingTrack.room).say(pcm(_chunk, _room));
        time.elapse(const Duration(milliseconds: 100));
        sound.capture(MeetingTrack.call).say(pcm(_chunk, _call));
        time.flushMicrotasks();
        // 150 ms in, a 50 ms chunk: its first sample is 100 ms in.
        final room = sound.encoder(MeetingTrack.room, 1).samples;
        final call = sound.encoder(MeetingTrack.call, 1).samples;
        expect(room.indexOf(_room), 1600);
        expect(call.indexOf(_call), 3200);
      });
    });

    test('how loud: the louder track, a few times a second', () {
      fakeAsync((time) {
        recording(time);
        play(time, 1, room: 3277, call: 16384);
        final levels = events.whereType<SoundLevel>().toList();
        expect(levels.length, inInclusiveRange(6, 10));
        expect(levels.last.rms, closeTo(0.5, 0.01));
      });
    });

    test('stop closes both pieces and leaves nothing running; again does '
        'nothing', () {
      fakeAsync((time) {
        final audio = recording(time);
        play(time, 1);
        unawaited(audio.stop());
        time.flushMicrotasks();
        expect(sound.running, isEmpty);
        expect(sound.subscribers, isEmpty);
        expect(sleep.held, isFalse);
        final count = sound.processes.length;
        unawaited(audio.stop());
        unawaited(audio.pause());
        unawaited(audio.resume());
        time.flushMicrotasks();
        expect(sound.processes, hasLength(count));
      });
    });

    test('a second start while recording is refused', () {
      fakeAsync((time) {
        final audio = recording(time);
        Object? error;
        unawaited(
          audio.start('/meetings/b').catchError((Object e) => error = e),
        );
        time.flushMicrotasks();
        expect(error, isA<MeetingAudioException>());
      });
    });
  });

  group('devices', () {
    test('a new default output or microphone starts a new piece, once '
        'things settle', () {
      fakeAsync((time) {
        recording(time);
        play(time, 1);
        sound.info = 'Default Sink: headphones\nDefault Source: headset\n';
        sound.serverEvent("Event 'change' on server #-1");
        play(time, 1);
        expect(segments().map((s) => s.index), [1, 2]);
        String device(MeetingTrack track) {
          final args = sound.capture(track).arguments;
          return args[args.indexOf('-i') + 1];
        }

        expect(device(MeetingTrack.room), 'headset');
        expect(device(MeetingTrack.call), 'headphones.monitor');
        expect(sound.captures(MeetingTrack.room).first.running, isFalse);
      });
    });

    test('a server change that changes neither default is no new piece', () {
      fakeAsync((time) {
        recording(time);
        play(time, 1);
        sound.serverEvent("Event 'change' on server #-1");
        play(time, 1);
        expect(segments(), hasLength(1));
      });
    });

    test('a capture that ends by itself after giving sound starts a new '
        'piece', () {
      fakeAsync((time) {
        recording(time);
        play(time, 1);
        sound.capture(MeetingTrack.call).end(1);
        play(time, 1);
        expect(segments().map((s) => s.index), [1, 2]);
        expect(events.whereType<CallSoundLost>(), isEmpty);
      });
    });

    test('off the record, a device change opens nothing', () {
      fakeAsync((time) {
        final audio = recording(time);
        unawaited(audio.pause());
        time.flushMicrotasks();
        sound.info = 'Default Sink: headphones\nDefault Source: headset\n';
        sound.serverEvent("Event 'change' on server #-1");
        time.elapse(const Duration(seconds: 2));
        expect(sound.running, isEmpty);
        expect(segments(), hasLength(1));
      });
    });
  });

  group('sleep', () {
    test('sleep is held off while recording; going to sleep closes both '
        'pieces before letting it go ahead, and waking opens a new one', () {
      fakeAsync((time) {
        recording(time);
        play(time, 1);
        expect(sleep.held, isTrue);
        sleep.sleep();
        time.flushMicrotasks();
        expect(sound.running, isEmpty);
        expect(sound.encoder(MeetingTrack.room, 1).stdinClosed, isTrue);
        expect(sleep.held, isFalse);
        play(time, 2, room: _offTheRecord, call: _offTheRecord);
        sleep.wake();
        time.flushMicrotasks();
        expect(sleep.held, isTrue);
        play(time, 1);
        expect(segments().map((s) => s.index), [1, 2]);
        for (final encoder in sound.encoders) {
          expect(encoder.samples, isNot(contains(_offTheRecord)));
        }
      });
    });

    test('off the record through a sleep stays off the record on waking', () {
      fakeAsync((time) {
        final audio = recording(time);
        unawaited(audio.pause());
        time.flushMicrotasks();
        sleep.sleep();
        time.flushMicrotasks();
        sleep.wake();
        time.flushMicrotasks();
        time.elapse(const Duration(seconds: 1));
        expect(sound.running, isEmpty);
        expect(segments(), hasLength(1));
      });
    });
  });

  group('failures', () {
    test('too little room on the disk: nothing starts', () {
      fakeAsync((time) {
        sound.freeBytes = 150 * 1024 * 1024;
        Object? error;
        unawaited(
          audioIn(
            time,
          ).start('/meetings/a').catchError((Object e) => error = e),
        );
        time.flushMicrotasks();
        expect(
          error,
          isA<MeetingAudioException>().having(
            (e) => e.error,
            'error',
            MeetingAudioError.noSpace,
          ),
        );
        expect(sound.processes, isEmpty);
      });
    });

    test('the disk filling up stops the recording with both pieces closed', () {
      fakeAsync((time) {
        recording(time);
        play(time, 1);
        sound.freeBytes = 199 * 1024 * 1024;
        play(time, 1.5);
        expect(events.whereType<DiskFull>(), hasLength(1));
        expect(sound.running, isEmpty);
        expect(sound.encoders.every((e) => e.stdinClosed), isTrue);
        expect(sleep.held, isFalse);
      });
    });

    test('an encoder that dies: a full disk if it is, failed if not', () {
      for (final (free, full) in [(10 << 20, true), (1 << 40, false)]) {
        fakeAsync((time) {
          sound = FakeLinuxSound();
          events = [];
          recording(time);
          play(time, 1);
          sound.freeBytes = free;
          sound.encoder(MeetingTrack.room, 1).end(1);
          time.flushMicrotasks();
          expect(events.whereType<DiskFull>(), full ? hasLength(1) : isEmpty);
          expect(
            events.whereType<RecordingFailed>(),
            full ? isEmpty : hasLength(1),
          );
          expect(sound.running, isEmpty);
        });
      }
    });

    test('a microphone not allowed: refused before anything starts', () {
      fakeAsync((time) {
        Object? error;
        unawaited(
          LinuxMeetingAudio(
            pulse: sound.pulse(),
            start: sound.start,
            run: sound.run,
            sleep: sleep,
            freeBytes: (_) => sound.freeBytes,
            clock: () => time.elapsed,
            microphoneAllowed: () async => false,
          ).start('/meetings/a').catchError((Object e) => error = e),
        );
        time.flushMicrotasks();
        expect(
          (error as MeetingAudioException?)?.error,
          MeetingAudioError.microphoneRefused,
        );
        expect(sound.processes, isEmpty);
      });
    });

    test('no microphone: the computer offers only an output’s monitor', () {
      fakeAsync((time) {
        sound.info =
            'Default Sink: speakers\nDefault Source: speakers.monitor\n';
        Object? error;
        unawaited(
          audioIn(
            time,
          ).start('/meetings/a').catchError((Object e) => error = e),
        );
        time.flushMicrotasks();
        expect(
          (error as MeetingAudioException?)?.error,
          MeetingAudioError.noMicrophone,
        );
        expect(sound.processes, isEmpty);
      });
    });

    test('a microphone that gives nothing: the start fails, with nothing '
        'left running', () {
      fakeAsync((time) {
        Object? error;
        unawaited(
          audioIn(
            time,
          ).start('/meetings/a').catchError((Object e) => error = e),
        );
        time.elapse(const Duration(seconds: 6));
        expect(
          (error as MeetingAudioException?)?.error,
          MeetingAudioError.other,
        );
        expect(sound.running, isEmpty);
        expect(sleep.held, isFalse);
      });
    });

    test('a microphone capture that dies at once: the start fails', () {
      fakeAsync((time) {
        Object? error;
        unawaited(
          audioIn(
            time,
          ).start('/meetings/a').catchError((Object e) => error = e),
        );
        time.flushMicrotasks();
        sound.capture(MeetingTrack.room).end(1);
        time.flushMicrotasks();
        expect(error, isA<MeetingAudioException>());
        expect(sound.running, isEmpty);
      });
    });

    test('the call’s sound never coming: only the room from then on', () {
      fakeAsync((time) {
        final dir = Directory.systemTemp.createTempSync('linux-meeting');
        addTearDown(() => dir.deleteSync(recursive: true));
        final audio = audioIn(time);
        unawaited(audio.start(dir.path));
        time.flushMicrotasks();
        final empty = File('${dir.path}/call-001.aac')..createSync();
        for (var i = 0; i < 120; i++) {
          time.elapse(const Duration(milliseconds: 50));
          sound.capture(MeetingTrack.room).say(pcm(_chunk, _room));
          time.flushMicrotasks();
        }
        expect(events.whereType<CallSoundLost>(), hasLength(1));
        expect(sound.capture(MeetingTrack.call).running, isFalse);
        expect(sound.capture(MeetingTrack.room).running, isTrue);
        expect(empty.existsSync(), isFalse);
        unawaited(audio.pause());
        time.flushMicrotasks();
        unawaited(audio.resume());
        time.flushMicrotasks();
        expect(sound.captures(MeetingTrack.call), hasLength(1));
        expect(sound.captures(MeetingTrack.room), hasLength(2));
      });
    });

    test('a microphone that goes and never comes back ends the recording', () {
      fakeAsync((time) {
        recording(time);
        play(time, 1);
        sound.capture(MeetingTrack.room).end(1);
        time.elapse(const Duration(seconds: 1));
        sound.capture(MeetingTrack.room).end(1);
        time.flushMicrotasks();
        expect(events.whereType<RecordingFailed>(), hasLength(1));
        expect(sound.running, isEmpty);
      });
    });
  });
}
