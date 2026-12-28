import 'dart:async';

/// What this computer can hear of a meeting.
enum MeetingHearing {
  /// Two tracks: everything the computer plays but Kapy Notes' own sound,
  /// which is the call, and the microphone, which is the room.
  callAndRoom,

  /// The microphone alone. A Mac before macOS 14.2 has no way to hear other
  /// apps short of screen recording, and so does one whose owner refused
  /// that.
  roomOnly,
}

/// Why only the room is heard.
enum RoomOnlyReason {
  /// The system is too old to hear other apps.
  olderSystem,

  /// The call's sound could not be got.
  callSoundFailed,
}

/// An app using the microphone, other than Kapy Notes: a call, most likely.
class CallApp {
  const CallApp({
    required this.pid,
    required this.bundleId,
    required this.name,
  });

  final int pid;

  /// The app's, not the helper process's that holds the microphone: a
  /// browser's call reports the browser. Empty when the system names none.
  final String bundleId;

  /// What the system calls the app. Never shown without [bundleId] mapped
  /// to something the person knows, because a helper can be named oddly.
  final String name;

  @override
  bool operator ==(Object other) => other is CallApp && other.pid == pid;

  @override
  int get hashCode => pid.hashCode;

  @override
  String toString() => 'CallApp($pid, $bundleId)';
}

/// From the platform: an app started or stopped using the microphone, or
/// playing sound. CallSense, in call_sense.dart, tells the calls among
/// them, and says each as a [CallStarted] and a [CallEnded] of its own.
sealed class CallChange {
  const CallChange(this.app);
  final CallApp app;
}

class CallStarted extends CallChange {
  const CallStarted(super.app);
}

class CallEnded extends CallChange {
  const CallEnded(super.app);
}

/// An app started, or stopped, playing sound.
class CallPlaying extends CallChange {
  const CallPlaying(
    super.app, {
    required this.playing,
    this.onItsMicrophoneOnly = false,
  });
  final bool playing;

  /// Whether every device it plays on is one it listens on. On a Mac, an
  /// app that only listens, on a microphone that is also a speaker (a
  /// headset, AirPods), can show as playing there: running the microphone
  /// runs the whole device. So that is no proof of sound.
  final bool onItsMicrophoneOnly;
}

/// What a recording in progress reports.
sealed class MeetingAudioEvent {
  const MeetingAudioEvent();
}

/// Both tracks began a new piece, numbered [index] from 1, at [at] after the
/// recording started. A piece ends at every pause, sleep and change of
/// sound device, so the time between pieces is time not recorded.
class SegmentStarted extends MeetingAudioEvent {
  const SegmentStarted(this.index, this.at);
  final int index;
  final Duration at;
}

/// The call's track stopped: from here on only the room is recorded.
class CallSoundLost extends MeetingAudioEvent {
  const CallSoundLost(this.reason);
  final RoomOnlyReason reason;
}

/// Other apps are playing, yet the call's track has heard only silence:
/// most likely the person hasn't allowed the call's sound, or the system is
/// still asking. The track keeps recording; [silent] goes false once it
/// hears something.
class CallSilence extends MeetingAudioEvent {
  const CallSilence(this.silent);
  final bool silent;
}

/// How loud the meeting is: the louder track's root mean square, 0 for
/// silence. Only while on the record, a few times a second.
class SoundLevel extends MeetingAudioEvent {
  const SoundLevel(this.rms);
  final double rms;
}

/// The recorder can tell voices from other sound on this recording: from
/// here on it says when it hears one, by [VoiceHeard]. A platform that
/// can't never says this, and quiet stretches are never asked about there.
class VoicesWatched extends MeetingAudioEvent {
  const VoicesWatched();
}

/// Someone was heard speaking on [track] while on the record: a voice, not
/// a fan or a keyboard. At most every few seconds per track.
class VoiceHeard extends MeetingAudioEvent {
  const VoiceHeard(this.track);
  final MeetingTrack track;
}

/// The disk is all but full. The recording has stopped and every piece
/// written so far is closed.
class DiskFull extends MeetingAudioEvent {
  const DiskFull();
}

/// The recording stopped on its own for some other reason, with every
/// piece written so far closed.
class RecordingFailed extends MeetingAudioEvent {
  const RecordingFailed(this.code);
  final String code;
}

/// Why a recording could not start.
enum MeetingAudioError {
  /// The microphone was refused, now or before.
  microphoneRefused,

  /// This computer has no microphone.
  noMicrophone,

  /// Too little room on the disk to start.
  noSpace,

  /// Something else; [MeetingAudioException.code] says what.
  other,
}

class MeetingAudioException implements Exception {
  const MeetingAudioException(this.error, [this.code = '']);
  final MeetingAudioError error;
  final String code;

  @override
  String toString() => 'MeetingAudioException($error, $code)';
}

/// The track a piece belongs to, and its file name in a meeting's folder:
/// `call-001.aac` and `room-001.aac`, ADTS AAC, which every platform's
/// recorder writes so a recording cut off by a quit is still sound up to
/// its last frame.
enum MeetingTrack {
  call,
  room;

  String segmentName(int index) =>
      '$name-${index.toString().padLeft(3, '0')}.aac';
}

/// What a platform has to do to record a meeting. One for each desktop
/// system, and a fake in the tests that every one of them is held to.
///
/// Nothing here asks the person anything but [start]: [hearing] and
/// [calls] only look.
abstract class MeetingAudio {
  /// What this computer can hear, without asking for anything.
  Future<MeetingHearing> hearing();

  /// Apps starting and stopping use of the microphone, Kapy Notes' own use
  /// never among them. Watching begins with the first listener and ends with
  /// the last, and asks for no permission. Empty where the system can't
  /// say.
  Stream<CallChange> get calls;

  /// Starts recording into [folder], asking for the microphone and the
  /// call's sound if the person hasn't answered yet. Answers once the room
  /// is being recorded; trouble with the call's sound follows as [events],
  /// possibly before this answers. Throws [MeetingAudioException].
  Future<void> start(String folder);

  /// Off the record: both tracks stop capturing at once, and nothing at all
  /// is heard until [resume].
  Future<void> pause();

  /// Back on the record, in a new piece.
  Future<void> resume();

  /// Ends the recording with every piece closed.
  Future<void> stop();

  Stream<MeetingAudioEvent> get events;
}
