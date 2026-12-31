import 'dart:math' as math;
import 'dart:typed_data';

/// Whether the person has begun to speak while a talk is paused after a
/// quiet spell: the phone listens on its own, sends nothing, and carries the
/// talk on when they do.
///
/// A voice is told from a cough, a door or a clap by being loud above the
/// room and voiced, its sound repeating at a speaking pitch (80 to 400 Hz),
/// for half of 0.7 s with at least 0.16 s of it unbroken. Measured on 31
/// recordings of speech and 480 of everyday sounds (ESC-50, 5 s each): every
/// speech woke it, after 0.66 s at the median; 7 of 40 recordings of coughs
/// did, 20 of 40 of knocks on a door. The last [keep] of what was heard is
/// held, so the words that carried the talk on go first.
class TalkWake {
  TalkWake({this.keep = const Duration(milliseconds: 1500)});

  /// How much of the sound before the voice is held.
  final Duration keep;

  /// 20 ms of 16 kHz sound.
  static const int _block = 320;

  /// Of the last [_window] moments, [_voicedNeeded] must be a voice, and
  /// [_runNeeded] of them in a row.
  static const int _window = 35;
  static const int _voicedNeeded = 18;
  static const int _runNeeded = 8;

  /// The room's noise is the quietest moment of the last eight seconds.
  static const int _floorBlocks = 400;
  static const double _aboveFloorDb = 15;
  static const double _speechMinDb = -50;

  /// How alike a moment is to itself one pitch period on: a voice repeats,
  /// a noise doesn't.
  static const double _voicedMin = 0.7;
  static const int _lagLow = 40;
  static const int _lagHigh = 200;

  final List<double> _levels = [];
  final List<bool> _recent = [];
  final Int16List _partial = Int16List(_block);
  int _partialLength = 0;
  bool _woke = false;

  final List<Uint8List> _kept = [];
  int _keptBytes = 0;

  int get _keepBytes => keep.inMilliseconds * 32;

  /// Takes [pcm], 16 kHz mono 16-bit little-endian, from after the pause
  /// began. True once, the moment the person's voice is heard.
  bool hear(Uint8List pcm) {
    _kept.add(Uint8List.fromList(pcm));
    _keptBytes += pcm.length;
    while (_kept.isNotEmpty && _keptBytes - _kept.first.length >= _keepBytes) {
      _keptBytes -= _kept.removeAt(0).length;
    }
    if (_woke) return false;
    final bytes = ByteData.sublistView(pcm);
    for (var at = 0; at + 1 < pcm.lengthInBytes; at += 2) {
      _partial[_partialLength++] = bytes.getInt16(at, Endian.little);
      if (_partialLength == _block) {
        _partialLength = 0;
        if (_blockHeard()) {
          _woke = true;
          return true;
        }
      }
    }
    return false;
  }

  /// The sound held, oldest first, given up.
  List<Uint8List> takeKept() {
    final kept = List<Uint8List>.of(_kept);
    _kept.clear();
    _keptBytes = 0;
    return kept;
  }

  bool _blockHeard() {
    var sum = 0.0;
    for (final sample in _partial) {
      sum += sample * sample;
    }
    final level =
        10 *
        math.log(math.max(sum / _block, 1) / (32768.0 * 32768)) /
        math.ln10;
    _levels.add(level);
    if (_levels.length > _floorBlocks) _levels.removeAt(0);
    final floor = _levels.reduce(math.min);
    final loud =
        _levels.length > 5 &&
        level > math.max(floor + _aboveFloorDb, _speechMinDb);
    _recent.add(loud && _voiced());
    if (_recent.length > _window) _recent.removeAt(0);
    if (_recent.where((voiced) => voiced).length < _voicedNeeded) return false;
    var run = 0;
    for (final voiced in _recent) {
      run = voiced ? run + 1 : 0;
      if (run >= _runNeeded) return true;
    }
    return false;
  }

  /// Whether this moment repeats at a speaking pitch.
  bool _voiced() {
    var best = 0.0;
    for (var lag = _lagLow; lag <= _lagHigh; lag++) {
      var cross = 0.0;
      var a = 0.0;
      var b = 0.0;
      for (var i = 0; i + lag < _block; i++) {
        final x = _partial[i].toDouble();
        final y = _partial[i + lag].toDouble();
        cross += x * y;
        a += x * x;
        b += y * y;
      }
      if (a <= 0 || b <= 0) continue;
      final r = cross / math.sqrt(a * b);
      if (r > best) best = r;
    }
    return best >= _voicedMin;
  }
}

/// The short falling tone a call that ends by itself plays, so someone
/// listening with the screen off knows: two notes, 24 kHz mono 16-bit.
Uint8List hangUpTone() {
  const rate = 24000;
  final notes = [(hz: 620.0, ms: 150), (hz: 0.0, ms: 40), (hz: 470.0, ms: 220)];
  final total = notes.fold<int>(0, (sum, note) => sum + note.ms) * rate ~/ 1000;
  final samples = Int16List(total);
  var at = 0;
  for (final note in notes) {
    final length = note.ms * rate ~/ 1000;
    final fade = rate ~/ 100;
    for (var i = 0; i < length; i++) {
      if (note.hz > 0) {
        final edge = math.min(1.0, math.min(i, length - 1 - i) / fade);
        samples[at + i] =
            (math.sin(2 * math.pi * note.hz * i / rate) * 9000 * edge).round();
      }
    }
    at += length;
  }
  return samples.buffer.asUint8List();
}
