import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/talk/talk_audio.dart';
import 'package:kapy_notes/ai/talk/talk_voice.dart';

/// A speaker that keeps what it is given, and says a set share was heard.
class _Speaker implements TalkAudio {
  final played = <int, BytesBuilder>{};
  Duration heard = Duration.zero;
  final stopped = <int>[];

  int samples(int turn) => (played[turn]?.length ?? 0) ~/ 2;

  @override
  void play(int turn, Uint8List pcm) =>
      (played[turn] ??= BytesBuilder()).add(pcm);

  @override
  void ring(Uint8List? pcm) {}

  @override
  Future<Duration> stop(int turn) async {
    stopped.add(turn);
    return heard;
  }

  @override
  bool get playing => false;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// [seconds] of a [hz] tone at 24 kHz, as the server sends it.
Uint8List tone(double seconds, {double hz = 200}) {
  final samples = Int16List((seconds * 24000).round());
  for (var i = 0; i < samples.length; i++) {
    samples[i] = (8000 * math.sin(2 * math.pi * hz * i / 24000)).round();
  }
  return Uint8List.sublistView(samples);
}

/// The tone's pitch, from how often it crosses zero going up.
double pitch(Int16List samples) {
  var rising = 0;
  for (var i = 1; i < samples.length; i++) {
    if (samples[i - 1] < 0 && samples[i] >= 0) rising++;
  }
  return rising / (samples.length / 24000);
}

void main() {
  test('at 1x the voice goes to the speaker as it came, a little ahead of '
      'what is heard', () {
    fakeAsync((async) {
      final speaker = _Speaker();
      final voice = TalkVoice(speaker);
      final sent = tone(2);
      voice.add(1, sent);
      // About 0.15 s ahead of the speaker, not the whole answer at once.
      expect(speaker.samples(1), inInclusiveRange(3600, 4800));
      async.elapse(const Duration(seconds: 3));
      expect(speaker.played[1]!.toBytes(), sent);
      expect(voice.playing, isFalse);
    });
  });

  for (final speed in [0.75, 1.25, 1.5, 2.0]) {
    test('at ${speed}x the voice is ${speed}x as fast at the same pitch', () {
      fakeAsync((async) {
        final speaker = _Speaker();
        final voice = TalkVoice(speaker, speed: speed);
        for (var i = 0; i < 10; i++) {
          voice.add(1, tone(0.3));
        }
        async.elapse(const Duration(seconds: 6));
        final out = Int16List.sublistView(speaker.played[1]!.toBytes());
        expect(out.length / 24000, closeTo(3 / speed, 0.05));
        expect(pitch(out), closeTo(200, 4));
      });
    });
  }

  test('withheld, the voice stops at once with nothing more of that answer, '
      'and an answer that comes meanwhile is never said', () {
    fakeAsync((async) {
      final speaker = _Speaker();
      final voice = TalkVoice(speaker);
      voice
        ..add(1, tone(4))
        ..add(2, tone(4));
      async.elapse(const Duration(seconds: 1));
      final said = speaker.samples(1);
      voice.withheld = true;
      expect(speaker.stopped, contains(1));
      voice
        ..add(1, tone(1))
        ..add(3, tone(1));
      async.elapse(const Duration(seconds: 10));
      expect(speaker.samples(1), said);
      expect(speaker.played.keys, [1]);
      expect(voice.playing, isFalse);

      voice.withheld = false;
      voice
        ..add(1, tone(1))
        ..add(3, tone(1));
      async.elapse(const Duration(seconds: 3));
      expect(speaker.played.keys, [1], reason: 'the rest of what was stopped');
      voice.add(4, tone(1));
      async.elapse(const Duration(seconds: 3));
      expect(speaker.samples(4), 24000);
    });
  });

  test('a new speed is heard from the next moment of the voice, in the '
      'middle of an answer', () {
    fakeAsync((async) {
      final speaker = _Speaker();
      final voice = TalkVoice(speaker);
      voice.add(1, tone(4));
      async.elapse(const Duration(seconds: 1));
      final before = speaker.samples(1);
      voice.speed = 2;
      async.elapse(const Duration(seconds: 4));
      final rest = speaker.samples(1) - before;
      // What was still to come, about 4 s less what had gone, at half length.
      expect(rest / 24000, closeTo((4 - before / 24000) / 2, 0.05));
    });
  });

  test('what was heard of a cut answer is told in the voice\'s own time, '
      'whatever the speed', () {
    fakeAsync((async) {
      final speaker = _Speaker();
      final voice = TalkVoice(speaker, speed: 2);
      voice.add(1, tone(6));
      async.elapse(const Duration(seconds: 1));
      // One second of the doubled voice heard is two of the voice's own.
      speaker.heard = const Duration(seconds: 1);
      late Duration heard;
      unawaited(voice.stop(1).then((value) => heard = value));
      async.flushMicrotasks();
      expect(heard.inMilliseconds, closeTo(2000, 50));
      // Nothing more of it goes to the speaker, even what comes after.
      final went = speaker.samples(1);
      voice.add(1, tone(1));
      async.elapse(const Duration(seconds: 2));
      expect(speaker.samples(1), went);
      // The next turn plays as usual.
      voice.speed = 1;
      voice.add(2, tone(0.5));
      async.elapse(const Duration(seconds: 1));
      expect(speaker.samples(2), 12000);
    });
  });

  test('a speed changed mid-answer keeps what was heard right', () {
    fakeAsync((async) {
      final speaker = _Speaker();
      final voice = TalkVoice(speaker);
      voice.add(1, tone(6));
      async.elapse(const Duration(seconds: 1));
      voice.speed = 1.5;
      async.elapse(const Duration(seconds: 2));
      // Heard: everything that went at 1x, then two seconds at 1.5x.
      final atOne = 24000 * 1.3;
      speaker.heard = Duration(
        microseconds: (speaker.samples(1) / 24000 * 1000000).round(),
      );
      late Duration heard;
      unawaited(voice.stop(1).then((value) => heard = value));
      async.flushMicrotasks();
      final played = speaker.samples(1) / 24000;
      final own = atOne / 24000 + (played - atOne / 24000) * 1.5;
      expect(heard.inMilliseconds / 1000, closeTo(own, 0.1));
    });
  });

  test('turned down, the voice goes out a quarter as loud from the next '
      'moment on, eased so it does not click, and back up when told', () {
    fakeAsync((async) {
      final speaker = _Speaker();
      final voice = TalkVoice(speaker);
      voice.add(
        1,
        Uint8List.sublistView(Int16List(24000 * 2)..fillRange(0, 48000, 8000)),
      );
      final before = speaker.samples(1);
      voice.duck(true);
      async.elapse(const Duration(milliseconds: 500));
      final out = Int16List.sublistView(speaker.played[1]!.toBytes());
      expect(out.sublist(0, before).every((v) => v == 8000), isTrue);
      expect(out[before], lessThan(8000));
      expect(out[before], greaterThan(2000));
      expect(out.sublist(before + 240).every((v) => v == 2000), isTrue);
      voice.duck(false);
      async.elapse(const Duration(seconds: 2));
      final rest = Int16List.sublistView(speaker.played[1]!.toBytes());
      expect(rest.last, 8000);
    });
  });

  test('while the phone has the sound for a call, nothing goes to the speaker, '
      'and only what comes afterwards is said', () {
    fakeAsync((async) {
      for (final speed in [1.0, 1.5]) {
        final speaker = _Speaker();
        final voice = TalkVoice(speaker, speed: speed)..add(1, tone(4));
        async.elapse(const Duration(seconds: 1));
        final said = speaker.samples(1);
        voice.hushed = true;
        voice
          ..add(1, tone(1))
          ..add(2, tone(1));
        async.elapse(const Duration(seconds: 10));
        expect(speaker.samples(1), said);
        expect(speaker.played.keys, [1]);
        expect(voice.playing, isFalse);

        voice.hushed = false;
        async.elapse(const Duration(seconds: 3));
        expect(speaker.samples(1), said);
        voice.add(3, tone(1));
        async.elapse(const Duration(seconds: 3));
        expect(speaker.samples(3) / 24000, closeTo(1 / speed, 0.1));
      }
    });
  });

  test('played samples map back to the voice\'s own', () {
    expect(TalkVoice.ownSamples([(2400, 2400), (2400, 1200)], 3000), 3600);
    expect(TalkVoice.ownSamples([(2400, 1200), (0, 360)], 1560), 2400);
    expect(TalkVoice.ownSamples([], 500), 500);
  });
}
