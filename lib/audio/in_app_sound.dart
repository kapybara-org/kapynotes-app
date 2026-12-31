import 'dart:async';

import 'package:flutter/foundation.dart';

/// What sounds in the app, as a call with Kapy, the players of recordings
/// and videos, and the recorders need to know of each other. The call holds
/// its microphone off while one plays or records, and Kapy says nothing into
/// a recording. A player or recorder started during a call leaves the phone's
/// sound to the call, which taking it would pause.
final inAppSound = InAppSound();

class InAppSound {
  final _playing = Set<Object>.identity();
  final _anyPlaying = ValueNotifier<bool>(false);
  final _recording = Set<Object>.identity();
  final _anyRecording = ValueNotifier<bool>(false);

  /// Whether a recording or a video plays aloud now.
  ValueListenable<bool> get playing => _anyPlaying;

  /// Whether anything in the app records: a voice note, a meeting, dictation
  /// or a video, a paused one too.
  ValueListenable<bool> get recording => _anyRecording;

  /// Whether a call with Kapy goes on.
  bool callOn = false;

  /// Says whether [player] plays aloud. Told a moment later, since a player
  /// also stops as its widget goes.
  void plays(Object player, bool aloud) {
    if (aloud ? !_playing.add(player) : !_playing.remove(player)) return;
    scheduleMicrotask(() => _anyPlaying.value = _playing.isNotEmpty);
  }

  /// Says whether [recorder] records: on before it opens the microphone, told
  /// at once so Kapy is silent by then, and off once it has let go of it, told
  /// a moment later, as for [plays].
  void records(Object recorder, bool on) {
    if (on ? !_recording.add(recorder) : !_recording.remove(recorder)) return;
    if (on) {
      _anyRecording.value = true;
    } else {
      scheduleMicrotask(() => _anyRecording.value = _recording.isNotEmpty);
    }
  }
}
