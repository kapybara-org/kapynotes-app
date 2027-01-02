import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/talk/talk_protocol.dart';
import 'package:kapy_notes/ai/talk/talk_ring.dart';
import 'package:kapy_notes/ai/talk/talk_wake.dart';

void main() {
  test('a phone trill, two notes then quiet, joining in silence', () {
    final samples = Int16List.sublistView(talkRingPcm());
    // 0.42 + 0.20 + 0.42 + 1.35 seconds.
    expect(samples.length, (2.39 * talkOutputRate).round());
    expect(samples.first, 0);
    expect(samples.last, 0);
    expect((samples.first - samples.last).abs(), 0);

    final on = (0.42 * talkOutputRate).round();
    final second = ((0.42 + 0.20) * talkOutputRate).round();
    final rest = ((0.42 + 0.20 + 0.42) * talkOutputRate).round();
    expect(_peak(samples.sublist(0, on)), 7864);
    expect(_peak(samples.sublist(second, rest)), 7864);
    _expectSilent(samples, on, second);
    _expectSilent(samples, rest, samples.length);

    // The body of one change: the higher note, then the lower, 22 times a
    // second. Harmonics pull a pure count a little off 1320 and 1056.
    expect(_hz(samples, 1170, 1556), inInclusiveRange(1250, 1380));
    expect(_hz(samples, 1716, 2101), inInclusiveRange(1000, 1120));
    expect(_hz(samples, 16050, 16436), inInclusiveRange(1250, 1380));

    // The sound that was picked, not a nearby one.
    expect(samples[1], 28);
    expect(samples[2000], -1101);
    expect(samples[5000], 427);
    expect(samples[20000], 5379);
  });

  test('made once and kept, and not the beeps a call ends on', () {
    final ring = talkRingPcm();
    expect(identical(ring, talkRingPcm()), isTrue);
    final end = hangUpTone();
    expect(ring.length, isNot(end.length));
    expect(ring, isNot(end));
  });
}

int _peak(List<int> samples) {
  var peak = 0;
  for (final sample in samples) {
    final level = sample.abs();
    if (level > peak) peak = level;
  }
  return peak;
}

void _expectSilent(Int16List samples, int from, int to) {
  for (var i = from; i < to; i++) {
    if (samples[i] != 0) {
      fail('sample $i is ${samples[i]}, and that part of the ring is quiet');
    }
  }
}

double _hz(Int16List samples, int from, int to) {
  var rising = 0;
  for (var i = from + 1; i < to; i++) {
    if (samples[i - 1] < 0 && samples[i] >= 0) rising++;
  }
  return rising * talkOutputRate / (to - from);
}
