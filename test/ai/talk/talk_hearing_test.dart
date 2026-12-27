import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/talk/talk_hearing.dart';

/// [ms] of 16 kHz sound: a tone [db] below full scale, or a quiet room.
Uint8List sound(int ms, [double? db]) {
  final samples = Int16List(ms * 16);
  final amplitude = db == null ? 0.0 : 32767 * math.pow(10, db / 20);
  for (var i = 0; i < samples.length; i++) {
    samples[i] =
        (amplitude * math.sin(2 * math.pi * 200 * i / 16000)).round() +
        i % 3 -
        1;
  }
  return Uint8List.sublistView(samples);
}

void main() {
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
}
