import 'dart:math' as math;
import 'dart:typed_data';

import 'talk_protocol.dart';

const _onMs = 420;
const _secondMs = _onMs + 200;
const talkRingSecond = Duration(milliseconds: _secondMs);
const talkRingCycle = Duration(milliseconds: _secondMs + _onMs + 1350);

/// A quiet phone trill, 24 kHz mono 16-bit, looped while a call connects.
///
/// Two notes, 1320 Hz and 1056 Hz, changing 22 times a second: 0.42 s on,
/// 0.20 s off, 0.42 s on, then 1.35 s quiet. The peak is 0.24. It is never
/// sent to the listener.
Uint8List talkRingPcm() => _kept ??= _make();

Uint8List? _kept;

Uint8List _make() {
  const high = 1320.0;
  const low = 1056.0;
  const changesPerSecond = 22.0;
  const on = _onMs / 1000;
  const peak = 0.24;
  final total = talkRingCycle.inMilliseconds * talkOutputRate ~/ 1000;
  final wave = Float64List(total);
  _burst(wave, 0, on, high, low, changesPerSecond);
  _burst(
    wave,
    talkRingSecond.inMilliseconds / 1000,
    on,
    high,
    low,
    changesPerSecond,
  );
  var loudest = 0.0;
  for (final sample in wave) {
    final level = sample.abs();
    if (level > loudest) loudest = level;
  }
  final bytes = Uint8List(total * 2);
  final data = ByteData.sublistView(bytes);
  for (var i = 0; i < total; i++) {
    final scaled = wave[i] / loudest * peak;
    data.setInt16(i * 2, (scaled * 32767).truncate(), Endian.little);
  }
  return bytes;
}

void _burst(
  Float64List wave,
  double start,
  double on,
  double high,
  double low,
  double changesPerSecond,
) {
  final rate = talkOutputRate;
  var from = -1;
  var to = -1;
  for (var i = 0; i < wave.length; i++) {
    final t = i / rate;
    if (t >= start && t < start + on) {
      if (from < 0) from = i;
      to = i;
    }
  }
  if (from < 0) return;
  final count = to - from + 1;
  final gate = Float64List(count);
  for (var j = 0; j < count; j++) {
    final u = (from + j) / rate - start;
    gate[j] = math.sin(2 * math.pi * changesPerSecond * u) > 0 ? 1.0 : 0.0;
  }
  var phase = 0.0;
  for (var j = 0; j < count; j++) {
    final blend = _glide(gate, j);
    phase += high * blend + low * (1 - blend);
    final angle = 2 * math.pi * phase / rate;
    final tone =
        math.sin(angle) +
        0.28 * math.sin(2 * angle) +
        0.12 * math.sin(3 * angle);
    final u = (from + j) / rate - start;
    final attack = math.min(1.0, u / 0.01);
    final release = math.min(1.0, (on - u) / 0.06);
    wave[from + j] += tone * attack * release;
  }
}

/// Two milliseconds, 24 samples back and 23 ahead, so a note change is a
/// slide and not a click.
double _glide(Float64List gate, int i) {
  const samples = 48;
  var sum = 0.0;
  final last = gate.length - 1;
  final lo = i - samples ~/ 2;
  final hi = lo + samples - 1;
  final from = lo < 0 ? 0 : lo;
  final to = hi > last ? last : hi;
  for (var j = from; j <= to; j++) {
    sum += gate[j];
  }
  return sum / samples;
}
