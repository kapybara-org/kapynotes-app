import 'dart:async';

import 'package:flutter/foundation.dart';

/// What sounds in the app, as a call with Kapy and the players of recordings
/// and videos need to know of each other: the call holds its microphone off
/// while one plays, and a player started during a call leaves the phone's
/// sound to the call, which taking it would pause.
final inAppSound = InAppSound();

class InAppSound {
  final _playing = Set<Object>.identity();
  final _anyPlaying = ValueNotifier<bool>(false);

  /// Whether a recording or a video plays aloud now.
  ValueListenable<bool> get playing => _anyPlaying;

  /// Whether a call with Kapy goes on.
  bool callOn = false;

  /// Says whether [player] plays aloud. Told a moment later, since a player
  /// also stops as its widget goes.
  void plays(Object player, bool aloud) {
    if (aloud ? !_playing.add(player) : !_playing.remove(player)) return;
    scheduleMicrotask(() => _anyPlaying.value = _playing.isNotEmpty);
  }
}
