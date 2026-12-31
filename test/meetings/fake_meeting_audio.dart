import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:kapy_notes/audio/in_app_sound.dart';
import 'package:kapy_notes/meetings/meeting_audio.dart';

/// One AAC-LC frame in ADTS, 16 kHz mono, its payload [marker] repeated: not
/// sound, but each track's own, so a frame on the wrong track shows, the way
/// a different tone on each would on a real Mac.
Uint8List adtsFrame(String marker, {int payload = 40}) {
  final length = 7 + payload;
  final out = Uint8List(length)
    ..[0] = 0xFF
    ..[1] = 0xF1
    ..[2] =
        (1 << 6) |
        (8 << 2) // AAC-LC, 16 kHz, channels' top bit 0
    ..[3] =
        (1 << 6) |
        (length >> 11) // one channel
    ..[4] = (length >> 3) & 0xFF
    ..[5] = ((length & 7) << 5) | 0x1F
    ..[6] = 0xFC;
  for (var i = 0; i < payload; i++) {
    out[7 + i] = marker.codeUnitAt(i % marker.length);
  }
  return out;
}

/// The frames in [length] of 16 kHz sound, 1024 samples each, rounded down.
int framesIn(Duration length) =>
    length.inMicroseconds * 16000 ~/ (1024 * 1000000);

/// A [MeetingAudio] with no sound device: [play] stands in for time passing
/// in a meeting, and each track that is capturing gets that many frames,
/// marked CALL or ROOM.
///
/// It keeps the rules every platform's recorder keeps: pieces numbered from
/// 1 in the folder it is given, a new one at every resume and wake, nothing
/// written while off the record, asleep or stopped, and nothing asked before
/// [start].
class FakeMeetingAudio implements MeetingAudio {
  FakeMeetingAudio({this.hearingAnswer = MeetingHearing.callAndRoom});

  MeetingHearing hearingAnswer;

  /// Tells voices apart, as a Mac does: each [start] says so first.
  bool watchesVoices = false;

  /// Thrown by the next [start].
  MeetingAudioException? startError;

  /// Whether the app had said it records at the last [start].
  bool? toldAtStart;

  /// What was called, in order.
  final calledLog = <String>[];

  late final _calls = StreamController<CallChange>.broadcast(
    onListen: () => watching = true,
    onCancel: () => watching = false,
  );
  final _events = StreamController<MeetingAudioEvent>.broadcast();

  bool watching = false;
  String? folder;
  int piece = 0;
  bool capturing = false;
  bool callSound = false;
  bool asleep = false;

  /// The meeting's clock since [start].
  Duration elapsed = Duration.zero;

  @override
  Future<MeetingHearing> hearing() async {
    calledLog.add('hearing');
    return hearingAnswer;
  }

  @override
  Stream<CallChange> get calls => _calls.stream;

  @override
  Stream<MeetingAudioEvent> get events => _events.stream;

  @override
  Future<void> start(String folder) async {
    calledLog.add('start');
    toldAtStart = inAppSound.recording.value;
    final error = startError;
    if (error != null) {
      startError = null;
      throw error;
    }
    this.folder = folder;
    piece = 0;
    elapsed = Duration.zero;
    callSound = hearingAnswer == MeetingHearing.callAndRoom;
    _open();
    if (watchesVoices) _events.add(const VoicesWatched());
  }

  /// Held open by the next [pause] or [resume] until completed, the way a
  /// platform's answer can take a while.
  Completer<void>? pauseGate;
  Completer<void>? resumeGate;

  @override
  Future<void> pause() async {
    calledLog.add('pause');
    capturing = false;
    await pauseGate?.future;
  }

  @override
  Future<void> resume() async {
    calledLog.add('resume');
    _open();
    await resumeGate?.future;
  }

  @override
  Future<void> stop() async {
    calledLog.add('stop');
    capturing = false;
    folder = null;
  }

  /// [length] of a meeting goes by.
  void play(Duration length) {
    elapsed += length;
    if (!capturing || asleep) return;
    final frames = framesIn(length);
    _append(MeetingTrack.room, 'ROOM', frames);
    if (callSound) _append(MeetingTrack.call, 'CALL', frames);
  }

  /// Someone speaks on [track].
  void voice(MeetingTrack track) => _events.add(VoiceHeard(track));

  /// The meeting's loudness, as the recorder would say it.
  void soundLevel(double rms) => _events.add(SoundLevel(rms));

  /// A call: [app] takes the microphone and plays sound.
  void startCall(CallApp app) => _calls
    ..add(CallStarted(app))
    ..add(CallPlaying(app, playing: true));

  /// [app] lets go of the microphone and goes quiet.
  void endCall(CallApp app) => _calls
    ..add(CallPlaying(app, playing: false))
    ..add(CallEnded(app));

  /// [app] takes the microphone without playing anything, as dictation and
  /// Siri's listener do, or lets go of it.
  void listen(CallApp app, {bool on = true}) =>
      _calls.add(on ? CallStarted(app) : CallEnded(app));

  /// [app] starts or stops playing sound.
  void playing(CallApp app, {bool on = true}) =>
      _calls.add(CallPlaying(app, playing: on));

  /// The call's sound can't be got, and its track stops.
  void loseCallSound() {
    callSound = false;
    _events.add(const CallSoundLost(RoomOnlyReason.callSoundFailed));
  }

  /// Other apps play while the call's track hears only silence, or no
  /// longer.
  void callSilence(bool silent) => _events.add(CallSilence(silent));

  void fillDisk() {
    capturing = false;
    folder = null;
    _events.add(const DiskFull());
  }

  /// The app is killed part-way through writing a frame of the room.
  void killMidFrame() {
    final frame = adtsFrame('ROOM');
    File(_path(MeetingTrack.room)).writeAsBytesSync(
      Uint8List.sublistView(frame, 0, frame.length ~/ 2),
      mode: FileMode.append,
      flush: true,
    );
    capturing = false;
    folder = null;
  }

  void sleep() => asleep = true;

  void wake() {
    asleep = false;
    if (capturing) _open();
  }

  void _open() {
    piece++;
    capturing = true;
    for (final track in MeetingTrack.values) {
      if (track == MeetingTrack.call && !callSound) continue;
      File(_path(track)).createSync();
    }
    _events.add(SegmentStarted(piece, elapsed));
  }

  String _path(MeetingTrack track) => '$folder/${track.segmentName(piece)}';

  void _append(MeetingTrack track, String marker, int frames) {
    final bytes = BytesBuilder(copy: false);
    for (var i = 0; i < frames; i++) {
      bytes.add(adtsFrame(marker));
    }
    File(
      _path(track),
    ).writeAsBytesSync(bytes.takeBytes(), mode: FileMode.append, flush: true);
  }
}
