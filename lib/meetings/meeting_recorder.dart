import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';

import '../audio/in_app_sound.dart';
import 'call_sense.dart';
import 'meeting_audio.dart';
import 'meeting_folder.dart';
import 'meeting_prefs.dart';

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
    required this.callSilent,
    required this.byItself,
    required this.nothingHeard,
  });

  /// The call it records, which ends it by ending. Null for one the person
  /// started without a call, which only they end.
  final CallApp? call;

  final DateTime startedAt;
  final MeetingHearing hearing;

  /// Why only the room is heard, when it is.
  final RoomOnlyReason? roomOnly;

  /// Other apps are playing and the call's track hears only silence: see
  /// [CallSilence]. Still recording both tracks.
  final bool callSilent;

  /// The microphone and the computer's sound have both been silent since
  /// the recording began, for [MeetingRecorder.nothingHeardFor] on the
  /// record. Still recording.
  final bool nothingHeard;

  /// It started on its own, the call's meeting being set to record, rather
  /// than because the person said yes.
  final bool byItself;

  /// The same, on the record.
  Recording get onTheRecord => Recording(
    call: call,
    startedAt: startedAt,
    hearing: hearing,
    roomOnly: roomOnly,
    callSilent: callSilent,
    byItself: byItself,
    nothingHeard: nothingHeard,
  );

  /// The same, off the record.
  OffTheRecord get offTheRecord => OffTheRecord(
    call: call,
    startedAt: startedAt,
    hearing: hearing,
    roomOnly: roomOnly,
    callSilent: callSilent,
    byItself: byItself,
    nothingHeard: nothingHeard,
  );

  InProgress copyWith({
    CallApp? call,
    MeetingHearing? hearing,
    RoomOnlyReason? roomOnly,
    bool? callSilent,
    bool? nothingHeard,
  });
}

/// Recording: both tracks, or the room alone where [hearing] says so.
class Recording extends InProgress {
  const Recording({
    required super.call,
    required super.startedAt,
    required super.hearing,
    super.roomOnly,
    super.callSilent = false,
    super.byItself = false,
    super.nothingHeard = false,
    this.stillThere = false,
  });

  /// Nobody has been heard for [MeetingRecorder.quietFor]: the person is
  /// asked whether they're still in the call, and the recording stops by
  /// itself after [MeetingRecorder.stillThereFor] unless they say so or
  /// someone speaks.
  final bool stillThere;

  @override
  Recording copyWith({
    CallApp? call,
    MeetingHearing? hearing,
    RoomOnlyReason? roomOnly,
    bool? callSilent,
    bool? nothingHeard,
    bool? stillThere,
  }) => Recording(
    call: call ?? this.call,
    startedAt: startedAt,
    hearing: hearing ?? this.hearing,
    roomOnly: roomOnly ?? this.roomOnly,
    callSilent: callSilent ?? this.callSilent,
    byItself: byItself,
    nothingHeard: nothingHeard ?? this.nothingHeard,
    stillThere: stillThere ?? this.stillThere,
  );
}

/// Off the record: nothing at all is captured until the person goes back
/// on it.
class OffTheRecord extends InProgress {
  const OffTheRecord({
    required super.call,
    required super.startedAt,
    required super.hearing,
    super.roomOnly,
    super.callSilent = false,
    super.byItself = false,
    super.nothingHeard = false,
  });

  @override
  OffTheRecord copyWith({
    CallApp? call,
    MeetingHearing? hearing,
    RoomOnlyReason? roomOnly,
    bool? callSilent,
    bool? nothingHeard,
  }) => OffTheRecord(
    call: call ?? this.call,
    startedAt: startedAt,
    hearing: hearing ?? this.hearing,
    roomOnly: roomOnly ?? this.roomOnly,
    callSilent: callSilent ?? this.callSilent,
    byItself: byItself,
    nothingHeard: nothingHeard ?? this.nothingHeard,
  );
}

/// Why a recording ended.
enum EndReason {
  /// The person stopped it.
  stopped,

  /// The person split it: a new recording of the same call follows.
  split,

  /// The call it was recording ended.
  callEnded,

  /// The person stopped it and threw it away: nothing is kept.
  deleted,

  /// The disk filled up. What was recorded is kept.
  diskFull,

  /// The recorder stopped on its own. What was recorded is kept.
  failed,

  /// Nobody was heard for [MeetingRecorder.quietFor] and nobody answered
  /// "Still in the call?". What was recorded is kept.
  quiet,

  /// It was stopped, or its call or "Still in the call?" ended it, having
  /// heard no sound on either track from start to end: nothing is kept.
  silent,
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
/// It notices calls and, as [rule] says of each, asks about it, records it
/// by itself, or lets it be.
class MeetingRecorder extends ValueNotifier<MeetingRecorderState> {
  MeetingRecorder({
    required MeetingAudio audio,
    required Future<Directory> Function() folders,
    this.callEndGrace = const Duration(seconds: 5),
    this.longest = longestRecording,
    this.quietFor = const Duration(minutes: 10),
    this.stillThereFor = const Duration(minutes: 2),
    this.nothingHeardFor = const Duration(seconds: 10),
    this.rule,
    this.stopWithCall,
    MeetingFileWriter? write,
    CallSense? sense,
    Future<bool> Function()? callOnCalendar,
  }) : _audio = audio,
       _folders = folders,
       _write = write,
       _sense =
           sense ??
           CallSense(comeBack: callEndGrace, callOnCalendar: callOnCalendar),
       super(const NotRecording());

  final MeetingAudio _audio;
  final Future<Directory> Function() _folders;
  final MeetingFileWriter? _write;

  /// Tells calls from the rest of what the platform says uses sound.
  final CallSense _sense;

  /// How long an app must have let go of the microphone before its call
  /// counts as over. Some let go for a moment when the person changes
  /// microphone or rejoins.
  final Duration callEndGrace;

  /// How long one recording goes before what follows is kept as the next,
  /// as Split here would: each is written down whole, and a very long
  /// meeting is no harder to write down than a long one.
  final Duration longest;

  /// Four hours: two hours of a call were written down on an 8-core
  /// computer in under 8 minutes in 2.2 GB, the same memory as ten minutes
  /// took, and the two tracks of four hours are about 100 MB.
  static const Duration longestRecording = Duration(hours: 4);

  Timer? _longest;

  /// How long nobody may be heard, on either track, before the person is
  /// asked whether they're still in the call. Judged by voices, not by how
  /// loud it is, and only where the platform tells voices apart.
  final Duration quietFor;

  /// How long "Still in the call?" waits for an answer before the recording
  /// stops by itself, keeping what it has.
  final Duration stillThereFor;

  /// How long a recording goes on the record with no sound on either track
  /// before it says so: [InProgress.nothingHeard].
  final Duration nothingHeardFor;

  /// The loudest a recording can be and still count as silent: −80 dBFS,
  /// as for a voice note.
  static const double silenceCeiling = 1e-4;

  /// Levels came for this recording: a platform that sends none keeps
  /// every recording.
  bool _levelsCame = false;

  /// A level above [silenceCeiling] came for this recording.
  bool _soundHeard = false;

  /// Runs out after [nothingHeardFor] on the record with no sound heard.
  Timer? _nothingHeard;

  /// The platform said this recording reports voices: [VoicesWatched].
  bool _voicesWatched = false;

  /// Runs out after [quietFor] on the record with nobody heard.
  Timer? _quiet;

  /// Runs out after [stillThereFor] of an unanswered "Still in the call?".
  Timer? _stillThere;

  /// [longest] passed off the record: the next recording starts at Resume.
  bool _overdue = false;

  /// What to do about a call that started while nothing is recorded or
  /// asked: null lets it be. Without one, every call is asked about. A rule
  /// that throws asks, since asking records nothing.
  final FutureOr<MeetingStart?> Function(CallApp call)? rule;

  /// Whether a call ending ends its recording. Without one, it does.
  final bool Function()? stopWithCall;

  /// Whether what is recorded now can have a note: false when no new note
  /// can be made and the meeting on now has none. A call set to record by
  /// itself is asked about instead, so the person hears why first.
  Future<bool> Function()? hasRoom;

  MeetingHearing? _hearing;

  /// How loud the recording is, from 0 for silence to 1: what the level
  /// bars show. 0 while nothing is recorded or off the record.
  final ValueNotifier<double> level = ValueNotifier(0);

  /// What this computer can hear, once [init] has asked.
  MeetingHearing? get hearing => _hearing;

  StreamSubscription<CallChange>? _sounds;
  StreamSubscription<CallChange>? _calls;
  StreamSubscription<MeetingAudioEvent>? _events;
  MeetingFolder? _folder;

  /// Calls the person said no to, not asked about again until they end.
  final _declined = <CallApp>{};

  /// Calls holding the microphone, or letting go of it within
  /// [callEndGrace].
  final _live = <CallApp>{};

  /// Calls that let go of the microphone, each until [callEndGrace] passes.
  final _ending = <CallApp, Timer>{};

  /// What the recorder said about the call's sound while [record] was still
  /// waiting for it to start, applied once it has.
  RoomOnlyReason? _lostAtStart;
  bool? _silentAtStart;

  /// Everything that changes the recording runs one at a time, in order.
  Future<void> _last = Future.value();

  bool _disposed = false;

  /// Learns what this computer can hear and starts noticing calls. Asks the
  /// person nothing.
  Future<void> init() async {
    _hearing = await _audio.hearing();
    _calls ??= _sense.calls.listen(_onCall);
    _sounds ??= _audio.calls.listen(_sense.add);
  }

  /// Starts recording, [call] being the one it records, if any. When Kapy
  /// Notes asked about a call, that call. Does nothing while a recording is
  /// under way. Throws [MeetingAudioException], with nothing kept, when the
  /// recorder can't start. [byItself] when no one said yes.
  Future<void> record({CallApp? call, bool byItself = false}) =>
      _serial(() async {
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
        _voicesWatched = false;
        _levelsCame = false;
        _soundHeard = false;
        _lostAtStart = null;
        _silentAtStart = null;
        _events = _audio.events.listen(_onEvent);
        inAppSound.records(this, true);
        await inAppSound.untilFree();
        if (_disposed) {
          await _events?.cancel();
          _events = null;
          _folder = null;
          await folder.delete();
          return;
        }
        try {
          await _audio.start(folder.path);
        } catch (_) {
          inAppSound.records(this, false);
          await _events?.cancel();
          _events = null;
          _folder = null;
          await folder.delete();
          _set(const NotRecording());
          rethrow;
        }
        final lost = _lostAtStart;
        _overdue = false;
        _longest?.cancel();
        _longest = Timer(longest, _onLongest);
        _set(
          Recording(
            call: recorded,
            startedAt: startedAt,
            hearing: lost != null ? MeetingHearing.roomOnly : hearing,
            roomOnly: hearing == MeetingHearing.roomOnly
                ? RoomOnlyReason.olderSystem
                : lost,
            callSilent: _silentAtStart ?? false,
            byItself: byItself,
          ),
        );
      });

  /// Says no to the call being asked about.
  void decline() {
    final state = value;
    if (state is! Asked) return;
    _declined.add(state.call);
    _set(const NotRecording());
    _askNext();
  }

  /// Off the record.
  Future<void> pause() => _serial(() async {
    final state = value;
    if (state is! Recording) return;
    await _audio.pause();
    final now = value;
    if (now is Recording) _set(now.offTheRecord);
  });

  /// Still in the call: the answer to [Recording.stillThere]. The quiet is
  /// timed again from now.
  void keepRecording() {
    final state = value;
    if (state is! Recording) return;
    if (state.stillThere) _set(state.copyWith(stillThere: false));
    _timeQuiet();
  }

  /// Times [quietFor] again from now, while on the record and voices are
  /// told apart; otherwise lets it be.
  void _timeQuiet() {
    _quiet?.cancel();
    _quiet = null;
    _stillThere?.cancel();
    _stillThere = null;
    if (!_voicesWatched || value is! Recording) return;
    _quiet = Timer(quietFor, _onQuiet);
  }

  void _onQuiet() {
    final state = value;
    if (state is! Recording) return;
    _set(state.copyWith(stillThere: true));
    _stillThere = Timer(stillThereFor, () {
      final now = value;
      if (now is Recording && now.stillThere) {
        unawaited(_serial(() => _end(EndReason.quiet)));
      }
    });
  }

  /// Times [nothingHeardFor] again from now, while on the record and
  /// nothing has been heard yet.
  void _timeNothingHeard() {
    _nothingHeard?.cancel();
    _nothingHeard = null;
    if (_soundHeard || value is! Recording) return;
    _nothingHeard = Timer(nothingHeardFor, () {
      final state = value;
      if (state is Recording && _levelsCame && !_soundHeard) {
        _set(state.copyWith(nothingHeard: true));
      }
    });
  }

  void _onLongest() {
    final state = value;
    if (state is OffTheRecord) {
      _overdue = true;
    } else if (state is Recording) {
      unawaited(_quietly(split));
    }
  }

  static Future<void> _quietly(Future<void> Function() action) async {
    try {
      await action();
    } on MeetingAudioException {
      return;
    }
  }

  /// Back on the record: in a new recording when [longest] passed off it.
  Future<void> resume() async {
    if (_overdue && value is OffTheRecord) {
      _overdue = false;
      return split();
    }
    return _resume();
  }

  Future<void> _resume() => _serial(() async {
    final state = value;
    if (state is! OffTheRecord) return;
    await _audio.resume();
    final now = value;
    if (now is OffTheRecord) _set(now.onTheRecord);
  });

  /// Stops and keeps the recording.
  Future<void> stop() => _serial(() => _end(EndReason.stopped));

  /// Keeps what was recorded so far as a recording of its own, and goes on
  /// recording the same call in a new one, on the record. Does nothing
  /// unless a recording is under way. Throws as [record] does when the new
  /// one can't start, with the first kept.
  Future<void> split() async {
    CallApp? call;
    var ended = false;
    await _serial(() async {
      final state = value;
      if (state is! InProgress) return;
      call = state.call;
      ended = true;
      await _end(EndReason.split);
    });
    if (!ended) return;
    try {
      await record(call: call);
    } finally {
      if (value is! InProgress) inAppSound.records(this, false);
    }
  }

  /// Stops and throws the recording away: no file of it stays behind.
  Future<void> stopAndDelete() => _serial(() => _end(EndReason.deleted));

  /// Finishes the recordings a quit, a crash or a full disk left unfinished,
  /// oldest first. One that still can't be finished stays for next time.
  /// What is left of one thrown away goes, and never comes back.
  Future<List<MeetingTracks>> recover() async {
    final finished = <MeetingTracks>[];
    final root = await _folders();
    await MeetingFolder.sweepThrownAway(root);
    for (final folder in await MeetingFolder.unfinishedIn(root)) {
      if (folder.path == _folder?.path) continue;
      try {
        final tracks = await MeetingFolder(folder.dir, write: _write).finish();
        if (tracks != null) finished.add(tracks);
      } catch (_) {
        continue;
      }
    }
    return finished;
  }

  Future<void> _end(EndReason reason, {bool stopAudio = true}) async {
    if (value is! InProgress) return;
    _longest?.cancel();
    _longest = null;
    _overdue = false;
    _quiet?.cancel();
    _quiet = null;
    _stillThere?.cancel();
    _stillThere = null;
    _nothingHeard?.cancel();
    _nothingHeard = null;
    try {
      if (stopAudio) await _audio.stop();
    } finally {
      // Split goes on recording: a call with Kapy isn't let back in between.
      if (reason != EndReason.split) inAppSound.records(this, false);
    }
    await _events?.cancel();
    _events = null;
    final silent =
        _levelsCame &&
        !_soundHeard &&
        const {
          EndReason.stopped,
          EndReason.callEnded,
          EndReason.quiet,
        }.contains(reason);
    final folder = _folder;
    _folder = null;
    MeetingTracks? tracks;
    // The recording is over whatever its folder says: what a held file or a
    // full disk keeps of it is finished by [recover], or, thrown away,
    // removed by it.
    try {
      if (folder != null && (reason == EndReason.deleted || silent)) {
        await folder.throwAway();
      } else if (folder != null) {
        if (reason == EndReason.quiet) await folder.noteStoppedQuiet();
        tracks = await folder.finish();
      }
    } catch (_) {
      tracks = null;
    }
    _set(Ended(silent ? EndReason.silent : reason, tracks));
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
        if (state is InProgress) {
          _set(
            state.copyWith(
              hearing: MeetingHearing.roomOnly,
              roomOnly: reason,
              callSilent: false,
            ),
          );
        } else if (_folder != null) {
          _lostAtStart = reason;
        }
      case CallSilence(:final silent):
        final state = value;
        if (state is InProgress) {
          if (state.hearing == MeetingHearing.callAndRoom) {
            _set(state.copyWith(callSilent: silent));
          }
        } else if (_folder != null) {
          _silentAtStart = silent;
        }
      case SoundLevel(:final rms):
        final state = value;
        if (state is! Recording) return;
        level.value = soundLevel(rms);
        _levelsCame = true;
        if (rms > silenceCeiling && !_soundHeard) {
          _soundHeard = true;
          _nothingHeard?.cancel();
          _nothingHeard = null;
          if (state.nothingHeard) _set(state.copyWith(nothingHeard: false));
        }
      case VoicesWatched():
        _voicesWatched = true;
        _timeQuiet();
      case VoiceHeard():
        if (value is Recording) keepRecording();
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
        _live.add(app);
        final back = _ending.remove(app);
        if (back != null) {
          back.cancel();
          return;
        }
        if (_declined.any((no) => no == app || _sameApp(no, app))) return;
        final state = value;
        // A browser can move a call's sound to a new helper process: the
        // same app under a new pid is the same call.
        final current = switch (state) {
          InProgress(:final call) => call,
          Asked(:final call) => call,
          _ => null,
        };
        if (current != null && current != app && _sameApp(current, app)) {
          _ending.remove(current)?.cancel();
          if (state is InProgress) _set(state.copyWith(call: app));
          if (state is Asked) _set(Asked(app));
          return;
        }
        // Asked about an app that has let go of the microphone, the call
        // that has started takes its place; asked about one still in a
        // call, it is asked about next.
        if (state is Asked && _ending.containsKey(state.call)) {
          _ending.remove(state.call)?.cancel();
          _live.remove(state.call);
          _set(const NotRecording());
        }
        _consider(app);
      case CallEnded():
        _ending[app]?.cancel();
        _ending[app] = Timer(callEndGrace, () {
          _ending.remove(app);
          _callGone(app);
        });
      case CallPlaying():
        // Only the platform says who plays; the sense keeps it.
        break;
    }
  }

  /// Asks about [app], or does what [rule] says of it, while nothing is
  /// recorded or asked.
  void _consider(CallApp app) {
    final state = value;
    if (state is! NotRecording && state is! Ended) return;
    if (rule == null) {
      _set(Asked(app));
    } else {
      unawaited(_judge(app));
    }
  }

  /// Once nothing is asked, the next call still on that wasn't said no to.
  void _askNext() {
    for (final app in _live) {
      if (_ending.containsKey(app) ||
          _declined.any((no) => no == app || _sameApp(no, app))) {
        continue;
      }
      return _consider(app);
    }
  }

  /// Does what [rule] says of [app], unless by then the call has ended or
  /// something else is being recorded or asked.
  Future<void> _judge(CallApp app) async {
    MeetingStart? start;
    try {
      start = await rule!(app);
    } catch (_) {
      start = MeetingStart.ask;
    }
    if (start == MeetingStart.record && hasRoom != null) {
      try {
        if (!await hasRoom!()) start = MeetingStart.ask;
      } catch (_) {
        start = MeetingStart.ask;
      }
    }
    final state = value;
    if (_disposed ||
        !_live.contains(app) ||
        (state is! NotRecording && state is! Ended)) {
      return;
    }
    switch (start) {
      case MeetingStart.ask:
        _set(Asked(app));
      case MeetingStart.record:
        try {
          await record(call: app, byItself: true);
        } catch (_) {
          // Nothing is kept; the meeting's note can still record.
        }
      case MeetingStart.never || null:
        break;
    }
  }

  static bool _sameApp(CallApp a, CallApp b) =>
      a.bundleId.isNotEmpty && a.bundleId == b.bundleId;

  void _callGone(CallApp app) {
    _live.remove(app);
    _declined.remove(app);
    final state = value;
    if (state is Asked && state.call == app) {
      _set(const NotRecording());
      _askNext();
    } else if (state is InProgress && state.call == app) {
      // Another call still on keeps the recording going, as its call,
      // unless it was said no to.
      final other = _live.where(
        (call) =>
            !_ending.containsKey(call) &&
            !_declined.any((no) => no == call || _sameApp(no, call)),
      );
      if (other.isNotEmpty) {
        _set(state.copyWith(call: other.first));
      } else if (stopWithCall?.call() ?? true) {
        unawaited(_serial(() => _end(EndReason.callEnded)));
      }
    }
  }

  Future<T> _serial<T>(Future<T> Function() op) {
    final next = _last.then((_) => op());
    _last = next.then<void>((_) {}, onError: (_) {});
    return next;
  }

  void _set(MeetingRecorderState state) {
    if (_disposed) return;
    final was = value;
    if (state is! Recording) level.value = 0;
    value = state;
    if (state is Recording) {
      if (was is! Recording) {
        _timeQuiet();
        _timeNothingHeard();
      }
    } else {
      _quiet?.cancel();
      _quiet = null;
      _stillThere?.cancel();
      _stillThere = null;
      _nothingHeard?.cancel();
      _nothingHeard = null;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    inAppSound.records(this, false);
    _longest?.cancel();
    _quiet?.cancel();
    _stillThere?.cancel();
    _nothingHeard?.cancel();
    unawaited(_sounds?.cancel());
    _sense.dispose();
    for (final timer in _ending.values) {
      timer.cancel();
    }
    _ending.clear();
    unawaited(_calls?.cancel());
    unawaited(_events?.cancel());
    level.dispose();
    super.dispose();
  }
}

/// [rms] on a scale people hear: −50 dBFS and below is 0, −10 dBFS and
/// above is 1.
double soundLevel(double rms) {
  if (rms <= 0) return 0;
  final db = 20 * math.log(rms) / math.ln10;
  return ((db + 50) / 40).clamp(0.0, 1.0);
}
