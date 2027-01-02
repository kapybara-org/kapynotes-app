import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';

import 'talk_audio.dart';
import 'talk_protocol.dart';

/// Kapy's voice on its way to the speaker, at the person's speed.
///
/// The server sends a whole answer's voice far faster than it is heard, so
/// it waits here and goes to [TalkAudio] a little at a time, stretched to
/// the speed at the same pitch as it goes: a new speed is heard within a
/// moment, even in the middle of an answer. What was heard of a turn is
/// told in the voice's own time, whatever the speed.
class TalkVoice {
  TalkVoice(
    this._audio, {
    this.speed = 1,
    @visibleForTesting Duration ahead = const Duration(milliseconds: 150),
    @visibleForTesting Duration step = const Duration(milliseconds: 20),
  }) : _ahead = ahead,
       _step = step;

  final TalkAudio _audio;
  final Duration _ahead;
  final Duration _step;

  /// How fast the voice plays, from the next piece that goes to the
  /// speaker on.
  double speed;

  /// What is still to go to the speaker, in order.
  final List<(int, Int16List)> _waiting = [];
  int _waitingAt = 0;

  /// The turn going to the speaker, and how its voice was stretched: what
  /// went, in the voice's own samples and in the samples played.
  int? _turn;
  final List<(int, int)> _went = [];
  final Stretcher _stretcher = Stretcher();

  /// How loud the voice goes out, eased over a few milliseconds.
  double _gain = 1;
  double _gainTo = 1;

  void duck(bool down) {
    _gainTo = down ? ducked : 1;
  }

  /// While the phone has the sound for a call: what is still to be said is
  /// dropped, and so is what comes meanwhile, so nothing is asked of a
  /// speaker the phone took. The server cuts the answer as well.
  set hushed(bool value) {
    _hushed = value;
    if (value) close();
  }

  bool _hushed = false;

  /// How loud the voice is while turned down.
  static const double ducked = 0.25;

  /// Turns that were stopped, and how much of each was heard: anything more
  /// of them is dropped.
  final Map<int, Future<Duration>> _stopped = {};

  /// While the app records: what is being said stops at once, and what comes
  /// meanwhile is never said, so none of it is in the recording.
  set withheld(bool value) {
    _withheld = value;
    if (!value) return;
    for (final turn in {?_turn, for (final (turn, _) in _waiting) turn}) {
      unawaited(stop(turn));
    }
  }

  bool _withheld = false;

  /// When what has gone to the speaker ends.
  DateTime _queuedUntil = DateTime.fromMillisecondsSinceEpoch(0);
  Timer? _pump;

  /// Queues [pcm] of [turn], 24 kHz mono 16-bit little-endian.
  void add(int turn, Uint8List pcm) {
    if (_withheld) unawaited(stop(turn));
    if (_hushed || _stopped.containsKey(turn) || pcm.lengthInBytes < 2) return;
    final samples = Int16List(pcm.lengthInBytes ~/ 2);
    final bytes = ByteData.sublistView(pcm);
    for (var i = 0; i < samples.length; i++) {
      samples[i] = bytes.getInt16(i * 2, Endian.little);
    }
    _waiting.add((turn, samples));
    _feed();
    _pump ??= Timer.periodic(_step, (_) => _feed());
  }

  /// Sends the speaker what keeps it [_ahead] of what is heard.
  void _feed() {
    final now = clock.now();
    while (_waiting.isNotEmpty && _queuedUntil.difference(now) < _ahead) {
      final (turn, samples) = _waiting.first;
      if (_turn != turn) {
        _flush(now);
        _gain = 1;
        _turn = turn;
        _went.clear();
      }
      // 40 ms of the voice at a time, so a speed or a turning down is heard
      // soon.
      final take = math.min(talkOutputRate ~/ 25, samples.length - _waitingAt);
      final piece = Int16List.sublistView(
        samples,
        _waitingAt,
        _waitingAt + take,
      );
      _waitingAt += take;
      if (_waitingAt >= samples.length) {
        _waiting.removeAt(0);
        _waitingAt = 0;
      }
      if (speed == 1) _flush(now);
      final played = speed == 1 ? piece : _stretcher.process(piece, speed);
      _went.add((take, played.length));
      _play(turn, played, now);
    }
    // The voice ran dry before the speaker did: what the stretcher holds goes
    // too, so none of it waits on voice that may not come.
    if (_waiting.isEmpty && _queuedUntil.difference(now) <= _step) _flush(now);
    if (_waiting.isEmpty && !_stretcher.holding) {
      _pump?.cancel();
      _pump = null;
    }
  }

  double _level = 0;
  double get level => clock.now().isBefore(_queuedUntil) ? _level : 0;

  void _play(int turn, Int16List samples, DateTime now) {
    if (samples.isEmpty) return;
    if (_gain != 1 || _gainTo != 1) samples = _loudness(samples);
    final start = _queuedUntil.isAfter(now) ? _queuedUntil : now;
    _queuedUntil = start.add(
      Duration(microseconds: samples.length * 1000000 ~/ talkOutputRate),
    );
    var peak = 0;
    for (var i = 0; i < samples.length; i += 8) {
      peak = math.max(peak, samples[i].abs());
    }
    _level = math.sqrt(peak / 32768);
    _audio.play(turn, Uint8List.sublistView(samples));
  }

  /// [samples] at the voice's loudness, eased over 10 ms to a new one.
  Int16List _loudness(Int16List samples) {
    const ease = talkOutputRate ~/ 100;
    final out = Int16List(samples.length);
    final from = _gain;
    for (var i = 0; i < samples.length; i++) {
      final gain = i < ease
          ? from + (_gainTo - from) * (i + 1) / ease
          : _gainTo;
      out[i] = (samples[i] * gain).round().clamp(-32768, 32767);
    }
    _gain = _gainTo;
    return out;
  }

  /// What the stretcher still holds of the turn's voice, played as it is.
  void _flush(DateTime now) {
    final turn = _turn;
    if (turn == null || !_stretcher.holding) return;
    final rest = _stretcher.flush();
    _went.add((0, rest.length));
    _play(turn, rest, now);
  }

  /// Stops [turn] at once and says how much of it was heard, in the
  /// voice's own time.
  Future<Duration> stop(int turn) => _stopped[turn] ??= _stop(turn);

  Future<Duration> _stop(int turn) async {
    if (_waiting.isNotEmpty && _waiting.first.$1 == turn) _waitingAt = 0;
    _waiting.removeWhere((each) => each.$1 == turn);
    final went = _turn == turn ? List.of(_went) : const <(int, int)>[];
    if (_turn == turn) {
      _turn = null;
      _went.clear();
      _stretcher.reset();
      _queuedUntil = clock.now();
    }
    final heard = await _audio.stop(turn);
    return Duration(
      microseconds:
          ownSamples(went, heard.inMicroseconds * talkOutputRate ~/ 1000000) *
          1000000 ~/
          talkOutputRate,
    );
  }

  /// Whether any of Kapy's voice is still to be heard.
  bool get playing =>
      _waiting.isNotEmpty || _stretcher.holding || _audio.playing;

  void close() {
    _pump?.cancel();
    _pump = null;
    _waiting.clear();
    _waitingAt = 0;
    _stretcher.reset();
  }

  /// [played] samples of a turn that [went] as it did, in the voice's own
  /// samples; any played beyond what went count as they are.
  @visibleForTesting
  static int ownSamples(List<(int, int)> went, int played) {
    var own = 0;
    var left = played;
    for (final (taken, out) in went) {
      if (left <= 0) break;
      if (left >= out) {
        own += taken;
        left -= out;
      } else {
        own += taken * left ~/ out;
        left = 0;
      }
    }
    return own + math.max(0, left);
  }
}

/// Speech made faster or slower at the same pitch, a piece at a time
/// (WSOLA): 30 ms windows of the voice, each taken where it best carries on
/// from the last, laid half over each other at the speed's pace. At speed 1
/// the voice comes out as it went in.
class Stretcher {
  static const int _n = 720;
  static const int _hop = _n ~/ 2;
  static const int _search = 240;

  static final Float64List _window = Float64List.fromList([
    for (var i = 0; i < _n; i++) 0.5 - 0.5 * math.cos(2 * math.pi * i / _n),
  ]);

  Float64List _in = Float64List(0);
  int _inLength = 0;

  /// Where the next window would be taken at the speed's pace, and where
  /// the last one was, in [_in].
  double _pos = 0;
  int _last = -1;

  /// The second half of the last window, still to be laid under the next.
  final Float64List _overlap = Float64List(_hop);

  Int16List process(Int16List input, double speed) {
    _append(input);
    final out = <int>[];
    final pace = _hop * speed;
    for (;;) {
      final int start;
      if (_last < 0) {
        start = 0;
      } else {
        final follow = _last + _hop;
        if (speed == 1) {
          start = follow;
        } else {
          final centre = _pos.round();
          final low = math.max(0, centre - _search);
          final high = centre + _search;
          if (high + _n > _inLength || follow + _hop > _inLength) break;
          start = _best(follow, low, high);
        }
      }
      if (start + _n > _inLength) break;
      for (var i = 0; i < _hop; i++) {
        out.add(_clamp(_overlap[i] + _in[start + i] * _window[i]));
        _overlap[i] = _in[start + _hop + i] * _window[_hop + i];
      }
      if (speed == 1 || _last < 0) {
        _pos = (start + pace).toDouble();
      } else {
        _pos += pace;
      }
      _last = start;
    }
    _trim();
    return Int16List.fromList(out);
  }

  /// Whether any voice is held back, waiting for more to window it with.
  bool get holding => _inLength > 0;

  /// What is held back, played on as it is: the last window's second half
  /// laid over the voice that follows it is that voice itself.
  Int16List flush() {
    final from = _last < 0 ? 0 : _last + _hop;
    final rest = Int16List.fromList([
      for (var i = from; i < _inLength; i++) _clamp(_in[i]),
    ]);
    reset();
    return rest;
  }

  void reset() {
    _in = Float64List(0);
    _inLength = 0;
    _pos = 0;
    _last = -1;
    _overlap.fillRange(0, _hop, 0);
  }

  /// The window start in [low]..[high] most like what follows the last
  /// window, so the voice carries on without a seam.
  int _best(int follow, int low, int high) {
    var best = low;
    var bestScore = double.negativeInfinity;
    var energy = 0.0;
    for (var i = 0; i < _hop; i++) {
      energy += _in[low + i] * _in[low + i];
    }
    for (var c = low; c <= high; c++) {
      if (c > low) {
        final gone = _in[c - 1];
        final come = _in[c + _hop - 1];
        energy += come * come - gone * gone;
      }
      var dot = 0.0;
      for (var i = 0; i < _hop; i++) {
        dot += _in[follow + i] * _in[c + i];
      }
      final score = dot / math.sqrt(math.max(energy, 1));
      if (score > bestScore) {
        bestScore = score;
        best = c;
      }
    }
    return best;
  }

  void _append(Int16List input) {
    if (_inLength + input.length > _in.length) {
      final grown = Float64List(
        math.max(_in.length * 2, _inLength + input.length),
      );
      grown.setRange(0, _inLength, _in);
      _in = grown;
    }
    for (var i = 0; i < input.length; i++) {
      _in[_inLength + i] = input[i].toDouble();
    }
    _inLength += input.length;
  }

  /// Drops what no window can be taken from any more.
  void _trim() {
    if (_last < 0) return;
    final keep = math.max(0, math.min(_last, _pos.floor() - _search));
    if (keep <= 0) return;
    _in.setRange(0, _inLength - keep, _in, keep);
    _inLength -= keep;
    _last -= keep;
    _pos -= keep;
  }

  static int _clamp(double v) => v.round().clamp(-32768, 32767);
}
