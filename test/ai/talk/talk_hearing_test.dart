import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/talk/talk_hearing.dart';

import 'talk_fakes.dart';

int _at(List<int> sent, List<int> needle) {
  for (var i = 0; i + needle.length <= sent.length; i++) {
    if (listEquals(sent.sublist(i, i + needle.length), needle)) return i;
  }
  return -1;
}

void main() {
  test('changing rumble and whine do not count as a voice', () {
    for (final hz in [30, 2000]) {
      final gate = TalkHearing()..hear(sound(400));
      final input = Int16List.fromList(
        List.generate(
          16000,
          (i) =>
              (3000 *
                      (1 + .4 * math.sin(i / 230)) *
                      math.sin(2 * math.pi * hz * i / 16000))
                  .round(),
        ),
      );
      gate.hear(Uint8List.sublistView(input));
      expect(gate.quiet, const Duration(milliseconds: 1400));
    }
  });

  test('a soft first word does not need a quiet run-up', () {
    final sent = <int>[];
    final voice = sound(240, -44);
    final gate = TalkHearing();
    gate.hear(voice, send: sent.addAll);
    // The whole word is out before the voice has finished arriving. A hold
    // of 300 ms would still be sitting on it.
    expect(_at(sent, voice), greaterThanOrEqualTo(0));
  });

  test('noise and a distant voice cannot duck Kapy or reach the listener', () {
    final random = math.Random(23);
    final noise = Int16List.fromList(
      List.generate(16000, (_) => random.nextInt(8000) - 4000),
    );
    for (final input in [
      Uint8List.sublistView(noise),
      sound(1000, -24, false),
      sound(1000, -54),
    ]) {
      final gate = TalkHearing()..hear(sound(500));
      final sent = <int>[];
      gate.hear(input, send: sent.addAll);
      expect(gate.quiet, const Duration(milliseconds: 1500));
      expect(sent, hasLength(input.length));
      expect(sent.every((byte) => byte == 0), isTrue);
    }
  });

  test(
    'a soft nearby voice passes, including its onset, and both steps change what passes',
    () {
      bool heard(TalkSensitivity step, double db) {
        final gate = TalkHearing(step);
        final sent = <int>[];
        final speech = sound(300, db);
        for (final frame in [sound(500), speech, sound(500)]) {
          gate.hear(frame, send: sent.addAll);
        }
        return _at(sent, speech) >= 0;
      }

      expect(heard(TalkSensitivity.normal, -44), isTrue);
      expect(heard(TalkSensitivity.low, -44), isFalse);
      expect(heard(TalkSensitivity.high, -52), isTrue);
      expect(heard(TalkSensitivity.normal, -52), isFalse);
    },
  );

  test('a voice over a quiet room is heard as it goes on, and the quiet '
      'after it', () {
    final hearing = TalkHearing()..hear(sound(500));
    expect(hearing.speech, Duration.zero);
    hearing.hear(sound(60, -20));
    expect(hearing.speech, const Duration(milliseconds: 60));
    hearing.hear(sound(300));
    expect(hearing.speech, Duration.zero);
    expect(hearing.quiet, const Duration(milliseconds: 300));
  });

  test('frames of any size are heard alike', () {
    final hearing = TalkHearing()..hear(sound(500));
    final voice = sound(100, -20);
    for (var at = 0; at < voice.length; at += 202) {
      hearing.hear(
        Uint8List.sublistView(voice, at, math.min(at + 202, voice.length)),
      );
    }
    expect(hearing.speech, const Duration(milliseconds: 100));
  });

  test('a room too loud to tell a voice from is never taken for one', () {
    final hearing = TalkHearing()
      ..hear(sound(3000, -30))
      ..hear(sound(500, -10));
    expect(hearing.speech, Duration.zero);
  });

  test('made harder, a sound just above the room is no longer a voice', () {
    final hearing = TalkHearing()
      ..hear(sound(500, -60))
      ..hear(sound(100, -45));
    expect(hearing.speech, const Duration(milliseconds: 100));
    hearing
      ..hear(sound(200, -60))
      ..harder()
      ..hear(sound(100, -45));
    expect(hearing.speech, Duration.zero);
  });

  test('a voice goes out with its start, then about a second of what follows, '
      'and a long silence puts the stream back with the clock', () {
    final gate = TalkHearing();
    final sent = <int>[];
    var total = 0;
    void take(Uint8List pcm) => gate.hear(
      pcm,
      send: (bytes) {
        sent.addAll(bytes);
        total += bytes.length;
      },
    );
    final quiet = sound(500);
    final speech = sound(400, -20);
    final tail = sound(1000);
    final rest = sound(1000);
    take(quiet);
    take(speech);
    final once = _at(sent, speech);
    expect(once, greaterThanOrEqualTo(0));
    expect(_at(sent.sublist(once + speech.length), speech), -1);
    final atTail = sent.length;
    take(tail);
    expect(listEquals(sent.sublist(atTail), tail), isTrue);
    final beforeRest = total;
    take(rest);
    expect(total, quiet.length + speech.length + tail.length + rest.length);
    expect(total, lessThan(beforeRest + rest.length));
  });
}
