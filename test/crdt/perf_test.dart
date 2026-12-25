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
    // that eight times the text costs about eight times the work, not
    // sixty-four. See [growth] for what the ratio is taken against.
    Duration cost(int lines) {
      final doc = NoteDoc(replica: 'a');
      final big = _text(lines);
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
    expect(growth(cost, 2500), lessThan(4));
  });

  test('the linearity check fails a quadratic cost', () {
    // The same linear work, done again for every 128 lines: eight times the
    // lines is sixty-four times the work, slowed by the machine just as a
    // quadratic paste would be. From 1,000 lines, so that even the smaller
    // size takes long enough that a collector's pause can't swing it: from
    // 250, one pause on a runner turned 0.8 ms into 6.9 and read 2.4. It
    // takes some 8 s on capy-dock, and a busy runner may take twice that.
    Duration quadratic(int lines) {
      final watch = Stopwatch()..start();
      for (var i = 0; i < lines ~/ 128; i++) {
        _linearWork(lines);
      }
      watch.stop();
      return watch.elapsed;
    }

    quadratic(1000);
    expect(growth(quadratic, 1000), greaterThanOrEqualTo(4));
  }, timeout: const Timeout(Duration(minutes: 1)));
}

String _text(int lines) =>
    List.generate(lines, (i) => 'line $i = $i * 2').join('\n');

class _Unit {
  _Unit(this.code, this.before);
  final int code;
  final _Unit? before;
}

/// Work that is linear by construction and allocates as a note does, an
/// object for each character of [lines] lines and the text again from them.
Duration _linearWork(int lines) {
  final watch = Stopwatch()..start();
  final units = <_Unit>[];
  _Unit? before;
  for (final code in _text(lines).codeUnits) {
    units.add(before = _Unit(code, before));
  }
  final text = String.fromCharCodes(units.map((unit) => unit.code));
  watch.stop();
  expect(text.length, units.length);
  return watch.elapsed;
}

/// How many times faster [cost] grows than linear work from [size] to eight
/// times [size]: near 1 for a linear cost, near 8 for a quadratic one.
///
/// A busy runner slows the larger size more than the smaller one by itself,
/// through memory and garbage collection rather than the code. GitHub's
/// Linux runner measured a linear paste at up to 9.9 times on four times the
/// text, and nothing in lib/crdt is to blame (KAP-851): on capy-dock the paste
/// grows as plain linear work of the same shape does, 5.15 times against
/// 4.98, and on the runner, under the suite's load, the two swing together,
/// from 3.9 to 8.8 times and from 4.3 to 7.7, both a little faster than
/// linear there. So the growth is taken against [_linearWork] on the same
/// two sizes, all four measured in turn in each of [rounds] rounds, and the
/// fastest of each counts: a busy runner only ever adds time, so the fastest
/// is the one it slowed least (KAP-600).
double growth(Duration Function(int size) cost, int size, {int rounds = 7}) {
  final fastest = List<int>.filled(4, 1 << 62);
  _linearWork(size * 8);
  for (var round = 0; round < rounds; round++) {
    // The larger size first, and an untimed run of the small linear work
    // before each small measurement, to pay for the garbage the one before
    // it left: a collector's pause would otherwise land on the few
    // milliseconds the small linear work takes, again and again.
    final large = cost(size * 8);
    final linearLarge = _linearWork(size * 8);
    _linearWork(size);
    final small = cost(size);
    _linearWork(size);
    final times = [small, large, _linearWork(size), linearLarge];
    for (var i = 0; i < 4; i++) {
      final micros = times[i].inMicroseconds.clamp(1, 1 << 62);
      if (micros < fastest[i]) fastest[i] = micros;
    }
  }
  final measured = fastest[1] / fastest[0];
  final linear = fastest[3] / fastest[2];
  printOnFailure(
    'fastest of $rounds, in µs: $size and ${size * 8} took '
    '${fastest[0]} and ${fastest[1]} (${measured.toStringAsFixed(2)}x), '
    'linear work ${fastest[2]} and ${fastest[3]} '
    '(${linear.toStringAsFixed(2)}x)',
  );
  return measured / linear;
}
