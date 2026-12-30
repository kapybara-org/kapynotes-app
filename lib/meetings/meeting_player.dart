import 'dart:async';

import 'package:flutter/foundation.dart';

import '../audio/voice_player.dart';
import 'meeting_folder.dart';
import 'meeting_words.dart';

/// Plays a meeting's two tracks together, the call and the microphone, as
/// one: in meeting time, the stretches nothing was recorded jumped.
///
/// The microphone's track leads, or the call's when there is no other, and
/// the other is moved to the same moment at every play and seek.
class MeetingPlayer extends ChangeNotifier {
  MeetingPlayer({required VoicePlayerBackend Function() backend})
    : _backend = backend;

  final VoicePlayerBackend Function() _backend;

  final List<({VoicePlayerBackend audio, List<MeetingPiece> pieces})> _tracks =
      [];
  StreamSubscription<Duration>? _positions;
  StreamSubscription<void>? _completions;
  bool _playing = false;
  bool _disposed = false;
  int _lengthMs = 0;
  int _soundMs = 0;
  double _speed = 1;

  /// Where playback is, in milliseconds after the meeting started.
  final ValueNotifier<int> position = ValueNotifier(0);

  bool get playing => _playing;
  bool get ready => _tracks.isNotEmpty;
  double get speed => _speed;

  /// To the end of the last thing recorded, in meeting time.
  int get lengthMs => _lengthMs;

  /// How long the sound is: the leading track's, with nothing of the
  /// stretches off the record or asleep, which it never holds.
  int get soundMs => _soundMs;

  /// Where [meetingMs] is in the sound: for a moment nothing was recorded,
  /// where the sound goes on.
  int soundAt(int meetingMs) => _tracks.isEmpty
      ? meetingMs
      : trackTimeOf(meetingMs, _tracks.first.pieces).clamp(0, _soundMs);

  /// Goes to [soundMs] into the sound.
  Future<void> seekSound(int soundMs) => seek(
    _tracks.isEmpty
        ? soundMs
        : meetingTimeOf(soundMs.clamp(0, _soundMs), _tracks.first.pieces),
  );

  /// Opens [tracks]. False when neither of its files opens.
  Future<bool> open(MeetingTracks tracks) async {
    await _close();
    for (final (file, pieces) in [
      (tracks.room, tracks.roomPieces),
      (tracks.call, tracks.callPieces),
    ]) {
      if (file == null) continue;
      final audio = _backend();
      try {
        final length = await audio.load(file);
        if (length == null) throw StateError('no length');
        _tracks.add((audio: audio, pieces: pieces));
        if (_tracks.length == 1) _soundMs = length.inMilliseconds;
        final end = meetingTimeOf(length.inMilliseconds, pieces);
        if (end > _lengthMs) _lengthMs = end;
      } catch (_) {
        await audio.dispose();
      }
    }
    if (_disposed) {
      await _close();
      return false;
    }
    if (_tracks.isEmpty) return false;
    final lead = _tracks.first;
    _positions = lead.audio.positions.listen((at) {
      position.value = meetingTimeOf(at.inMilliseconds, lead.pieces);
    });
    _completions = lead.audio.completions.listen((_) {
      _playing = false;
      _notify();
    });
    _notify();
    return true;
  }

  Future<void> play({int? fromMs}) async {
    if (_tracks.isEmpty) return;
    if (fromMs != null) {
      await seek(fromMs);
    } else if (position.value >= _lengthMs) {
      await seek(0);
    }
    _playing = true;
    _notify();
    await Future.wait([for (final track in _tracks) track.audio.play()]);
  }

  Future<void> pause() async {
    _playing = false;
    _notify();
    await Future.wait([for (final track in _tracks) track.audio.pause()]);
  }

  Future<void> seek(int meetingMs) async {
    final to = meetingMs.clamp(0, _lengthMs);
    position.value = to;
    await Future.wait([
      for (final track in _tracks)
        track.audio.seek(Duration(milliseconds: trackTimeOf(to, track.pieces))),
    ]);
  }

  Future<void> setSpeed(double speed) async {
    _speed = speed;
    _notify();
    await Future.wait([
      for (final track in _tracks) track.audio.setSpeed(speed),
    ]);
  }

  Future<void> _close() async {
    await _positions?.cancel();
    await _completions?.cancel();
    _positions = null;
    _completions = null;
    final tracks = [..._tracks];
    _tracks.clear();
    _lengthMs = 0;
    _soundMs = 0;
    _playing = false;
    for (final track in tracks) {
      await track.audio.dispose();
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_close());
    position.dispose();
    super.dispose();
  }
}
