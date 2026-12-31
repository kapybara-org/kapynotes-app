import 'dart:math' as math;
import 'dart:typed_data';

import 'talk_protocol.dart';

/// A quiet two-beat ring, 24 kHz mono 16-bit, looped while a call connects.
///
/// Original: two short tones and a rest. It is not a phone's ringtone, and
/// it is never sent to the listener.
Uint8List talkRingPcm() {
  const beat = 0.28;
  const gap = 0.16;
  const rest = 0.72;
  final total = ((beat + gap + beat + rest) * talkOutputRate).round();
  final bytes = Uint8List(total * 2);
  final data = ByteData.sublistView(bytes);
  for (var i = 0; i < total; i++) {
    final t = i / talkOutputRate;
    final second = t - beat - gap;
    final local = t < beat
        ? t
        : (second >= 0 && second < beat)
        ? second
        : -1.0;
    if (local < 0) continue;
    final env = _env(local, beat);
    final sample =
        env *
        0.11 *
        (math.sin(2 * math.pi * 520 * t) + math.sin(2 * math.pi * 660 * t));
    data.setInt16(i * 2, (sample * 32767).round(), Endian.little);
  }
  return bytes;
}

double _env(double t, double beat) {
  const attack = 0.015;
  const release = 0.05;
  if (t < attack) return t / attack;
  if (t > beat - release) return ((beat - t) / release).clamp(0, 1);
  return 1;
}
