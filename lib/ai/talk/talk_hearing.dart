import 'dart:math' as math;
import 'dart:typed_data';

enum TalkSensitivity {
  low('Less', -42, 18),
  normal('Nearby voices', -50, 12),
  high('More', -58, 8);

  const TalkSensitivity(this.label, this.minimumDb, this.marginDb);
  final String label;
  final double minimumDb;
  final double marginDb;
}

class TalkHearing {
  TalkHearing([this.sensitivity = TalkSensitivity.normal]);

  final TalkSensitivity sensitivity;

  /// 20 ms of 16 kHz sound.
  static const int _block = 320;

  /// The room's noise is the quietest moment of the last eight seconds.
  static const int _floorBlocks = 400;
  static const int _leadBlocks = 5;
  static const int _tailBlocks = 15;
  static const int _shortestPeriod = 40;
  static const int _longestPeriod = 200;
  double _extraMargin = 0;

  final List<double> _levels = [];
  final Int16List _partial = Int16List(_block);
  int _partialLength = 0;
  final List<double> _voicedLevels = [];
  final List<Uint8List> _lead = [];
  int _tail = 0;
  int _speechBlocks = 0;
  int _quietBlocks = 0;

  /// How long the voice has gone on without a break.
  Duration get speech => Duration(milliseconds: _speechBlocks * 20);

  /// How long since the voice was last heard.
  Duration get quiet => Duration(milliseconds: _quietBlocks * 20);

  /// Takes [pcm], 16 kHz mono 16-bit little-endian.
  void hear(Uint8List pcm, {void Function(Uint8List)? send}) {
    final bytes = ByteData.sublistView(pcm);
    for (var at = 0; at + 1 < pcm.lengthInBytes; at += 2) {
      _partial[_partialLength++] = bytes.getInt16(at, Endian.little);
      if (_partialLength == _block) {
        _partialLength = 0;
        _blockHeard();
        if (send != null) {
          _lead.add(Uint8List.fromList(_partial.buffer.asUint8List()));
          if (_speechBlocks > 0) _tail = _leadBlocks + _tailBlocks;
          final delayed = _lead.length > _leadBlocks ? _lead.removeAt(0) : null;
          send(_tail > 0 && delayed != null ? delayed : Uint8List(_block * 2));
          if (_tail > 0) _tail--;
        }
      }
    }
  }

  /// Something other than the person was taken for them: a voice must stand
  /// further above the room until the next quiet spell.
  void harder() => _extraMargin = 6;

  void _blockHeard() {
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
    final room = _levels.reduce(math.min);
    final floor = _levels.length <= _leadBlocks ? math.min(-68.0, room) : room;
    final threshold = math.max(
      floor + sensitivity.marginDb + _extraMargin,
      sensitivity.minimumDb,
    );
    if (floor <= -38 && level > threshold && voiced(_partial)) {
      _voicedLevels.add(level);
      if (_voicedLevels.length > 8) _voicedLevels.removeAt(0);
    } else {
      _voicedLevels.clear();
    }
    if (_voicedLevels.length >= 3 &&
        _voicedLevels.reduce(math.max) - _voicedLevels.reduce(math.min) > 1) {
      _speechBlocks = _speechBlocks == 0
          ? _voicedLevels.length
          : _speechBlocks + 1;
      _quietBlocks = 0;
    } else {
      _speechBlocks = 0;
      _quietBlocks++;
      if (_quietBlocks >= 250) _extraMargin = 0;
    }
  }

  static bool voiced(Int16List samples) {
    var energy = 0;
    var change = 0;
    for (var i = 1; i < _block; i++) {
      final step = samples[i] - samples[i - 1];
      energy += samples[i] * samples[i];
      change += step * step;
    }
    if (change < energy * .0005 || change > energy * .2) return false;
    var previous = 0.0;
    var peak = 0.0;
    for (var lag = _shortestPeriod - 1; lag <= _longestPeriod + 1; lag++) {
      var cross = 0.0;
      var a = 0.0;
      var b = 0.0;
      for (var i = 0; i + lag < _block; i++) {
        final x = samples[i].toDouble();
        final y = samples[i + lag].toDouble();
        cross += x * y;
        a += x * x;
        b += y * y;
      }
      final score = cross <= 0 ? 0.0 : cross * cross / (a * b);
      if (lag > _shortestPeriod &&
          peak >= .7 * .7 &&
          peak > previous &&
          peak >= score &&
          _shapeRepeats(samples, lag - 1)) {
        return true;
      }
      previous = peak;
      peak = score;
    }
    return false;
  }

  static bool _shapeRepeats(Int16List samples, int period) {
    var cross = 0.0;
    var a = 0.0;
    var b = 0.0;
    const step = 5;
    for (var i = step; i + period < _block; i++) {
      final x = (samples[i] - samples[i - step]).toDouble();
      final y = (samples[i + period] - samples[i + period - step]).toDouble();
      cross += x * y;
      a += x * x;
      b += y * y;
    }
    return cross > 0 && cross * cross >= .55 * .55 * a * b;
  }
}
