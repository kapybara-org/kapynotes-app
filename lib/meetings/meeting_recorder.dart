import 'dart:async';
import 'dart:io';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';

import 'meeting_audio.dart';
import 'meeting_folder.dart';

/// Where a meeting recording stands. What a person sees is drawn from this
/// alone, on every platform.
sealed class MeetingRecorderState {
  const MeetingRecorderState();
}

/// Nothing is being recorded, and nothing asked.
class NotRecording extends MeetingRecorderState {
  const NotRecording();
}

/// [call] started using the microphone, and Kapy Notes is offering to
/// record it. Nothing is recorded until the person says yes.
class Asked extends MeetingRecorderState {
  const Asked(this.call);
  final CallApp call;
}

/// A recording under way, on the record or off it.
sealed class InProgress extends MeetingRecorderState {
  const InProgress({
    required this.call,
    required this.startedAt,
    required this.hearing,
    required this.roomOnly,
  });

  /// The call it records, which ends it by ending. Null for one the person
  /// started without a call, which only they end.
  final CallApp? call;

  final DateTime startedAt;
  final MeetingHearing hearing;

  /// Why only the room is heard, when it is.
  final RoomOnlyReason? roomOnly;
}

/// Recording: both tracks, or the room alone where [hearing] says so.
class Recording extends InProgress {
  const Recording({
    required super.call,
    required super.startedAt,
    required super.hearing,
    super.roomOnly,
  });
}

/// Off the record: nothing at all is captured until the person goes back
/// on it.
class OffTheRecord extends InProgress {
  const OffTheRecord({
    required super.call,
    required super.startedAt,
    required super.hearing,
    super.roomOnly,
  });
}

/// Why a recording ended.
enum EndReason {
  /// The person stopped it.
  stopped,

  /// The call it was recording ended.
  callEnded,

  /// The person stopped it and threw it away: nothing is kept.
  deleted,

  /// The disk filled up. What was recorded is kept.
  diskFull,

  /// The recorder stopped on its own. What was recorded is kept.
  failed,
}

/// A recording is over. [tracks] is what it left, null when it was deleted
/// or held no sound, or when the disk had no room to finish it, in which case
/// its pieces wait for [MeetingRecorder.recover].
class Ended extends MeetingRecorderState {
  const Ended(this.reason, this.tracks);
  final EndReason reason;
  final MeetingTracks? tracks;
}

/// The rules of a meeting recording, the same on every platform, over a
/// [MeetingAudio] that does the platform's part.
///
/// It notices calls and asks; it never starts a recording by itself. Whether
/// a meeting set to record starts on its own is the caller's to decide, by
/// calling [record].
class MeetingRecorder extends ValueNotifier<MeetingRecorderState> {
  MeetingRecorder({
    required MeetingAudio audio,
    required Future<Directory> Function() folders,
    this.callEndGrace = const Duration(seconds: 5),
    MeetingFileWriter? write,
  }) : _audio = audio,
       _folders = folders,
       _write = write,
       super(const NotRecording());

  final MeetingAudio _audio;
  final Future<Directory> Function() _folders;
  final MeetingFileWriter? _write;

  /// How long an app must have let go of the microphone before its call
  /// counts as over. Some let go for a moment when the person changes
  /// microphone or rejoins.
  final Duration callEndGrace;

  MeetingHearing? _hearing;

  /// What this computer can hear, once [init] has asked.
  MeetingHearing? get hearing => _hearing;

  StreamSubscription<CallChange>? _calls;
  StreamSubscription<MeetingAudioEvent>? _events;
  MeetingFolder? _folder;

  /// Calls the person said no to, not asked about again until they end.
  final _declined = <CallApp>{};

  /// Calls that let go of the microphone, each until [callEndGrace] passes.
  final _ending = <CallApp, Timer>{};

  /// Everything that changes the recording runs one at a time, in order.
  Future<void> _last = Future.value();

  bool _disposed = false;

  /// Learns what this computer can hear and starts noticing calls. Asks the
  /// person nothing.
  Future<void> init() async {
    _hearing = await _audio.hearing();
    _calls ??= _audio.calls.listen(_onCall);
  }

  /// Starts recording, [call] being the one it records, if any. When Kapy
  /// Notes asked about a call, that call. Does nothing while a recording is
  /// under way. Throws [MeetingAudioException], with nothing kept, when the
  /// recorder can't start.
  Future<void> record({CallApp? call}) => _serial(() async {
    final state = value;
    if (state is InProgress) return;
    final recorded = call ?? (state is Asked ? state.call : null);
    final hearing = _hearing ??= await _audio.hearing();
    final startedAt = clock.now();
    final folder = await MeetingFolder.create(
      await _folders(),
      startedAt,
      write: _write,
    );
    _folder = folder;
    _events = _audio.events.listen(_onEvent);
    try {
      await _audio.start(folder.path);
    } catch (_) {
      await _events?.cancel();
      _events = null;
      _folder = null;
      await folder.delete();
      _set(const NotRecording());
      rethrow;
    }
    _set(
      Recording(
        call: recorded,
        startedAt: startedAt,
        hearing: hearing,
        roomOnly: hearing == MeetingHearing.roomOnly
            ? RoomOnlyReason.olderSystem
            : null,
      ),
    );
  });

  /// Says no to the call being asked about.
  void decline() {
    final state = value;
    if (state is! Asked) return;
    _declined.add(state.call);
    _set(const NotRecording());
  }

  /// Off the record.
  Future<void> pause() => _serial(() async {
    final state = value;
    if (state is! Recording) return;
    await _audio.pause();
    _set(
      OffTheRecord(
        call: state.call,
        startedAt: state.startedAt,
        hearing: state.hearing,
        roomOnly: state.roomOnly,
      ),
    );
  });

  /// Back on the record.
  Future<void> resume() => _serial(() async {
    final state = value;
    if (state is! OffTheRecord) return;
    await _audio.resume();
    _set(
      Recording(
        call: state.call,
        startedAt: state.startedAt,
        hearing: state.hearing,
        roomOnly: state.roomOnly,
      ),
    );
  });

  /// Stops and keeps the recording.
  Future<void> stop() => _serial(() => _end(EndReason.stopped));

  /// Stops and throws the recording away: no file of it stays behind.
  Future<void> stopAndDelete() => _serial(() => _end(EndReason.deleted));

  /// Finishes the recordings a quit, a crash or a full disk left unfinished,
  /// oldest first. One that still can't be finished stays for next time.
  Future<List<MeetingTracks>> recover() async {
    final finished = <MeetingTracks>[];
    for (final folder in await MeetingFolder.unfinishedIn(await _folders())) {
      if (folder.path == _folder?.path) continue;
      try {
        final tracks = await MeetingFolder(folder.dir, write: _write).finish();
        if (tracks != null) finished.add(tracks);
      } on FileSystemException {
        continue;
      }
    }
    return finished;
  }

  Future<void> _end(EndReason reason, {bool stopAudio = true}) async {
    if (value is! InProgress) return;
    if (stopAudio) await _audio.stop();
    await _events?.cancel();
    _events = null;
    final folder = _folder!;
    _folder = null;
    MeetingTracks? tracks;
    if (reason == EndReason.deleted) {
      await folder.delete();
    } else {
      try {
        tracks = await folder.finish();
      } on FileSystemException {
        tracks = null;
      }
    }
    _set(Ended(reason, tracks));
  }

  void _onEvent(MeetingAudioEvent event) {
    switch (event) {
      case SegmentStarted(:final index, :final at):
        final folder = _folder;
        if (folder != null) {
          unawaited(_serial(() => folder.notePiece(index, at)));
        }
      case CallSoundLost(:final reason):
        final state = value;
        if (state is Recording) {
          _set(
            Recording(
              call: state.call,
              startedAt: state.startedAt,
              hearing: MeetingHearing.roomOnly,
              roomOnly: reason,
            ),
          );
        } else if (state is OffTheRecord) {
          _set(
            OffTheRecord(
              call: state.call,
              startedAt: state.startedAt,
              hearing: MeetingHearing.roomOnly,
              roomOnly: reason,
            ),
          );
        }
      case DiskFull():
        unawaited(_serial(() => _end(EndReason.diskFull, stopAudio: false)));
      case RecordingFailed():
        unawaited(_serial(() => _end(EndReason.failed, stopAudio: false)));
    }
  }

  void _onCall(CallChange change) {
    final app = change.app;
    switch (change) {
      case CallStarted():
        final back = _ending.remove(app);
        if (back != null) {
          back.cancel();
          return;
        }
        if (_declined.contains(app)) return;
        final state = value;
        if (state is NotRecording || state is Ended) _set(Asked(app));
      case CallEnded():
        _ending[app]?.cancel();
        _ending[app] = Timer(callEndGrace, () {
          _ending.remove(app);
          _callGone(app);
        });
    }
  }

  void _callGone(CallApp app) {
    _declined.remove(app);
    final state = value;
    if (state is Asked && state.call == app) {
      _set(const NotRecording());
    } else if (state is InProgress && state.call == app) {
      unawaited(_serial(() => _end(EndReason.callEnded)));
    }
  }

  Future<T> _serial<T>(Future<T> Function() op) {
    final next = _last.then((_) => op());
    _last = next.then<void>((_) {}, onError: (_) {});
    return next;
  }

  void _set(MeetingRecorderState state) {
    if (!_disposed) value = state;
  }

  @override
  void dispose() {
    _disposed = true;
    for (final timer in _ending.values) {
      timer.cancel();
    }
    _ending.clear();
    unawaited(_calls?.cancel());
    unawaited(_events?.cancel());
    super.dispose();
  }
}
