import 'dart:math' as math;
import 'dart:typed_data';

/// Whether the person is speaking, told from the loudness of the
/// microphone's sound alone, a moment at a time: their voice stands well
/// above the room's own noise. A room too loud to tell a voice from, before
/// anyone has spoken over it, is never taken for speech.
///
/// The server tells the end of a turn the same way.
class TalkHearing {
  /// 20 ms of 16 kHz sound.
  static const int _block = 320;

  /// The room's noise is the quietest moment of the last eight seconds.
  static const int _floorBlocks = 400;
  static const double _speechMinDb = -50;
  static const double _loudRoomDb = -38;

  /// How far above the room a voice is, in dB; raised by [harder].
  double _aboveFloorDb = 12;

  final List<double> _levels = [];
  final Int16List _partial = Int16List(_block);
  int _partialLength = 0;
  bool _spoke = false;
  int _speechBlocks = 0;
  int _quietBlocks = 0;

  /// How long the voice has gone on without a break.
  Duration get speech => Duration(milliseconds: _speechBlocks * 20);

  /// How long since the voice was last heard.
  Duration get quiet => Duration(milliseconds: _quietBlocks * 20);

  /// Takes [pcm], 16 kHz mono 16-bit little-endian.
  void hear(Uint8List pcm) {
    final bytes = ByteData.sublistView(pcm);
    for (var at = 0; at + 1 < pcm.lengthInBytes; at += 2) {
      _partial[_partialLength++] = bytes.getInt16(at, Endian.little);
      if (_partialLength == _block) {
        _partialLength = 0;
        _blockHeard();
      }
    }
  }

  /// Something other than the person was taken for them: a voice must stand
  /// further above the room from now on.
  void harder() => _aboveFloorDb = math.min(_aboveFloorDb + 6, 30);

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
    final floor = _levels.reduce(math.min);
    final speaking =
        !(floor > _loudRoomDb && !_spoke) &&
        level > math.max(floor + _aboveFloorDb, _speechMinDb);
    if (speaking) {
      _spoke = true;
      _speechBlocks++;
      _quietBlocks = 0;
    } else {
      _speechBlocks = 0;
      _quietBlocks++;
    }
  }
}
