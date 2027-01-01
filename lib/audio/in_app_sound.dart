import 'dart:async';

import 'package:flutter/foundation.dart';

/// What sounds in the app, as a call with Kapy, the players of recordings
/// and videos, and the recorders need to know of each other. The call holds
/// its microphone off while one plays or records, and Kapy says nothing into
/// a recording. A player or recorder started during a call leaves the phone's
/// sound to the call, which taking it would pause. The call counts as holding
/// the sound until its close has answered, or for 3 seconds if that close
/// fails or never answers, so a voice note, a recording or a new call starts
/// only after that, and is never blocked for good.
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

  /// Whether a call with Kapy holds the sound: while the call goes on, and
  /// until its close has answered.
  bool get callOn => _live || _lettingGo != null;

  set callOn(bool value) => _live = value;

  bool _live = false;

  /// The close still letting the sound go, and the future it was given, so
  /// telling the same close again does not replace the wait.
  Future<void>? _lettingGo;
  Future<void>? _held;

  /// The call holds the sound until [close] has answered. A close that fails
  /// is swallowed, and one that has not answered after 3 seconds is given up,
  /// so a later voice note, recording or call is not blocked.
  void holdsUntil(Future<void> close) {
    if (identical(_held, close)) return;
    _held = close;
    final done = Completer<void>();
    final timer = Timer(const Duration(seconds: 3), () {
      if (!done.isCompleted) done.complete();
    });
    unawaited(
      close.then((_) {}, onError: (_) {}).whenComplete(() {
        timer.cancel();
        if (!done.isCompleted) done.complete();
      }),
    );
    final lettingGo = done.future.whenComplete(() {
      if (!identical(_held, close)) return;
      _held = null;
      _lettingGo = null;
    });
    _lettingGo = lettingGo;
  }

  /// A voice note, a recording or a new call waits here, so it starts only
  /// once the call has let the sound go. A close that began after this wait
  /// is waited for too.
  Future<void> untilFree() async {
    var lettingGo = _lettingGo;
    while (lettingGo != null) {
      await lettingGo;
      lettingGo = _lettingGo;
    }
  }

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
