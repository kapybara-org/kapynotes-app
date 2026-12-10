import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/crdt/crdt.dart';

import 'helpers.dart';

void main() {
  test('20k single-char appends are not quadratic', () {
    final doc = NoteDoc(replica: 'a');
    final buffer = StringBuffer();
    final watch = Stopwatch()..start();
    for (var i = 0; i < 20000; i++) {
      buffer.writeCharCode(0x61 + (i % 26));
      type(doc, buffer.toString());
    }
    watch.stop();
    expect(doc.length, 20000);
    expect(doc.text, buffer.toString());
    // Generous: this guards against a blow-up, not a regression of 10%.
    expect(watch.elapsed, lessThan(const Duration(seconds: 10)));
  });

  test('a large paste and a large snapshot stay linear', () {
    // Measured as a ratio rather than against the clock: the suite runs in
    // parallel on whatever machine it runs on, and a fixed bound on a
    // megabyte of text was the first thing to fail there. What matters is
    // that four times the text costs about four times the work, not sixteen.
    Duration cost(int lines) {
      final doc = NoteDoc(replica: 'a');
      final big = List.generate(lines, (i) => 'line $i = $i * 2').join('\n');
      final watch = Stopwatch()..start();
      type(doc, big);
      final snapshot = doc.toSnapshot();
      final restored = NoteDoc.fromSnapshot(snapshot, replica: 'b');
      watch.stop();
      expect(restored.text, big);
      return watch.elapsed;
    }

    // Warm the JIT so the first measurement is not paying for compilation.
    cost(2000);
    expect(growth(cost, 5000), lessThan(8));
  });

  test('the linearity check fails a quadratic cost', () {
    var sink = 0;
    Duration quadratic(int size) {
      final watch = Stopwatch()..start();
      for (var i = 0; i < size; i++) {
        for (var j = 0; j < size ~/ 8; j++) {
          sink += i ^ j;
        }
      }
      watch.stop();
      return watch.elapsed;
    }

    quadratic(2000);
    expect(growth(quadratic, 5000), greaterThanOrEqualTo(8));
    expect(sink, isNot(0));
  });
}

/// How many times longer [cost] takes on four times [size] than on [size].
///
/// Each size runs [rounds] times, the two interleaved, and the fastest run of
/// each counts: a busy runner only ever adds time, so the fastest is the one
/// it slowed least, and one slow run, which used to be the whole measurement
/// (KAP-600), can't swing the ratio.
double growth(Duration Function(int size) cost, int size, {int rounds = 5}) {
  var small = cost(size);
  var large = cost(size * 4);
  for (var round = 1; round < rounds; round++) {
    final s = cost(size);
    final l = cost(size * 4);
    if (s < small) small = s;
    if (l < large) large = l;
  }
  final ratio = large.inMicroseconds / small.inMicroseconds.clamp(1, 1 << 62);
  printOnFailure('fastest of $rounds: small=$small large=$large');
  return ratio;
}
