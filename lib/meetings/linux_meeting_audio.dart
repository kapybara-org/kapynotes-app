import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'linux_pulse.dart';
import 'linux_sleep.dart';
import 'meeting_audio.dart';

/// Free bytes on the disk holding a path.
typedef FreeBytes = int Function(String path);

/// Records a meeting on Linux as two tracks: everything the computer plays,
/// from the default output's monitor, which is the call, and the default
/// microphone, which is the room. Both come from PulseAudio, or from
/// PipeWire's PulseAudio server, which is what a current desktop runs.
///
/// It goes through the same programs voice notes do (lib/audio/
/// linux_voice_recorder.dart): an ffmpeg captures each source as raw 16 kHz
/// samples, this lines the two up, and a second ffmpeg for each track encodes
/// them as AAC in ADTS, `call-001.aac` and `room-001.aac`, which
/// lib/meetings/meeting_folder.dart joins. ADTS frames each carry a header,
/// and the encoders write each frame out as it is made, so a quit, a crash
/// or a kill leaves every piece sound up to its last whole frame: the
/// encoders see their input end and finish, and the captures lose their
/// reader and stop.
///
/// The rules are the Mac's and Windows' (macos/Runner/MeetingRecorder.swift):
///
/// - Off the record, asleep and stopped, both captures are killed outright
///   before anything else happens, and samples still on their way belong to
///   a closed piece and are dropped. Nothing is captured, not captured and
///   thrown away.
/// - A new piece starts at every resume, wake and change of the default
///   output or microphone, and when a capture ends on its own.
/// - Within a piece both tracks follow the clock: each track's first samples
///   are placed where they were captured, a track whose source stops giving
///   anything while the other goes on is caught up with silence, and at the
///   end of a piece the shorter track is filled out to the longer. The raw
///   samples carry no capture times, so a stall is told from this process
///   being held up by the other track: when both stop, both are only late.
/// - Below [reserveBytes] of free space the recording stops with every piece
///   closed, and a recording won't start.
///
/// Linux asks nothing: no permission guards the microphone or the monitor,
/// except in the snap, where [microphoneAllowed] says whether the store or
/// the person has connected its audio-record interface.
/// The monitor holds Kapy Notes' own sound too, a voice note played during
/// the call, since the sound server mixes it in before the monitor.
class LinuxMeetingAudio implements MeetingAudio {
  LinuxMeetingAudio({
    this.ffmpeg = 'ffmpeg',
    Pulse? pulse,
    StartCommand? start,
    RunCommand? run,
    SleepWatch? sleep,
    FreeBytes? freeBytes,
    Duration Function()? clock,
    this.firstSamples = const Duration(seconds: 5),
    this.settle = const Duration(milliseconds: 500),
    this.tick = const Duration(milliseconds: 250),
    this.reserveBytes = 200 * 1024 * 1024,
    Future<bool> Function()? microphoneAllowed,
  }) : _microphoneAllowed = microphoneAllowed ?? _always,
       _pulse = pulse ?? Pulse(),
       _start = start ?? Process.start,
       _run = run ?? Process.run,
       _sleep = sleep ?? LogindSleep(),
       _freeBytes = freeBytes ?? diskFreeBytes,
       _clock = clock ?? _monotonic;

  static Duration _monotonic() => _stopwatch.elapsed;
  static Future<bool> _always() async => true;

  final Future<bool> Function() _microphoneAllowed;
  static final Stopwatch _stopwatch = Stopwatch()..start();

  static const int sampleRate = 16000;
  static const int bitRate = 32000;

  /// A capture hands its samples over this often.
  static const Duration fragment = Duration(milliseconds: 50);

  /// A source that has given nothing for this long, while the other went on,
  /// has stalled, and its track is caught up with silence.
  static const Duration stalledAfter = Duration(milliseconds: 500);

  /// What a source may hold back without being stalled: a fragment or two.
  static const int inFlight = sampleRate ~/ 10;

  final String ffmpeg;
  final Pulse _pulse;
  final StartCommand _start;
  final RunCommand _run;
  final SleepWatch _sleep;
  final FreeBytes _freeBytes;
  final Duration Function() _clock;

  /// How long a start waits for the microphone's first samples, and the
  /// call's track for its own before it counts as lost.
  final Duration firstSamples;

  /// How long after a change of sound device a new piece starts.
  final Duration settle;

  /// How often the tracks are held to the clock and the disk is checked.
  final Duration tick;

  /// Below this much free space a recording stops and keeps what it has,
  /// leaving room to join its pieces.
  final int reserveBytes;

  final _events = StreamController<MeetingAudioEvent>.broadcast();

  String? _folder;
  Duration _startedAt = Duration.zero;
  Duration _pieceAt = Duration.zero;
  int _index = 0;

  /// Changes whenever a piece opens or closes.
  int _generation = 0;
  bool _paused = false;
  bool _asleep = false;

  /// False once the call's sound was lost, or where there is no monitor.
  bool _callWanted = false;
  _Track? _room;
  _Track? _call;

  /// The devices the current piece records.
  PulseDefaults? _devices;

  StreamSubscription<String>? _serverEvents;
  StreamSubscription<bool>? _sleeping;
  Timer? _ticker;
  Timer? _pendingRoll;
  int _ticks = 0;

  double _loudest = 0;
  Duration _levelAt = Duration.zero;

  Future<void> _last = Future.value();

  @override
  Future<MeetingHearing> hearing() async {
    final defaults = await _pulse.defaults();
    if (defaults != null) {
      return defaults.sink != null
          ? MeetingHearing.callAndRoom
          : MeetingHearing.roomOnly;
    }
    return await _ffmpegListsMonitor()
        ? MeetingHearing.callAndRoom
        : MeetingHearing.roomOnly;
  }

  /// Without pactl to ask: whether ffmpeg, which records, sees a monitor.
  Future<bool> _ffmpegListsMonitor() async {
    try {
      final result = await _run(ffmpeg, ['-hide_banner', '-sources', 'pulse']);
      return RegExp(
        r'^[* ] \S+\.monitor \[',
        multiLine: true,
      ).hasMatch('${result.stdout}');
    } on ProcessException {
      return false;
    }
  }

  @override
  late final Stream<CallChange> calls = _pulse.calls();

  /// False where pactl isn't installed, so no call will be noticed.
  Future<bool> noticesCalls() => _pulse.installed();

  @override
  Stream<MeetingAudioEvent> get events => _events.stream;

  @override
  Future<void> start(String folder) => _serial(() async {
    if (_folder != null) {
      throw const MeetingAudioException(MeetingAudioError.other, 'busy');
    }
    if (!await _microphoneAllowed()) {
      throw const MeetingAudioException(
        MeetingAudioError.microphoneRefused,
        'microphoneRefused',
      );
    }
    if (_freeBytes(folder) < reserveBytes) {
      throw const MeetingAudioException(MeetingAudioError.noSpace, 'noSpace');
    }
    final defaults = await _pulse.defaults();
    if (defaults != null && !defaults.hasMicrophone) {
      throw const MeetingAudioException(
        MeetingAudioError.noMicrophone,
        'noMicrophone',
      );
    }
    _folder = folder;
    _startedAt = _clock();
    _index = 0;
    _paused = false;
    _asleep = false;
    _callWanted = defaults == null
        ? await _ffmpegListsMonitor()
        : defaults.monitor != null;
    try {
      await _openPiece(defaults: defaults);
      final heard = await _room!.first.future.timeout(
        firstSamples,
        onTimeout: () => false,
      );
      if (!heard) {
        throw const MeetingAudioException(
          MeetingAudioError.other,
          'microphone',
        );
      }
    } catch (error) {
      await _closePiece();
      _folder = null;
      if (error is MeetingAudioException) rethrow;
      throw MeetingAudioException(MeetingAudioError.other, '$error');
    }
    _watch();
  });

  @override
  Future<void> pause() => _serial(() async {
    if (_folder == null || _paused) return;
    _paused = true;
    await _closePiece();
  });

  @override
  Future<void> resume() => _serial(() async {
    if (_folder == null || !_paused) return;
    _paused = false;
    if (!_asleep) await _reopen();
  });

  @override
  Future<void> stop() => _serial(_end);

  // ---------------------------------------------------------------------------
  // Pieces

  Future<void> _openPiece({PulseDefaults? defaults}) async {
    final folder = _folder;
    if (folder == null) return;
    _index++;
    _generation++;
    final piece = _generation;
    final devices = _devices = defaults ?? await _pulse.defaults();
    _pieceAt = _clock();
    _room = await _openTrack(
      MeetingTrack.room,
      devices?.source ?? 'default',
      piece,
    );
    if (_callWanted) {
      final call = _call = await _openTrack(
        MeetingTrack.call,
        devices?.monitor ?? '@DEFAULT_MONITOR@',
        piece,
      );
      unawaited(
        call.first.future.timeout(firstSamples, onTimeout: () => false).then((
          heard,
        ) async {
          if (heard) return;
          await _serial(() async {
            if (piece == _generation && identical(_call, call)) {
              await _loseCall();
            }
          });
        }),
      );
    }
    _events.add(SegmentStarted(_index, _pieceAt - _startedAt));
  }

  Future<_Track> _openTrack(MeetingTrack kind, String device, int piece) async {
    final path = '$_folder/${kind.segmentName(_index)}';
    final encoder = await _start(ffmpeg, [
      '-nostdin',
      '-hide_banner',
      '-loglevel',
      'error',
      '-f',
      's16le',
      '-ar',
      '$sampleRate',
      '-ac',
      '1',
      '-i',
      'pipe:0',
      '-c:a',
      'aac',
      '-b:a',
      '$bitRate',
      '-flush_packets',
      '1',
      '-f',
      'adts',
      '-y',
      path,
    ]);
    final track = _Track(kind, path, encoder);
    encoder.stdout.drain<void>().ignore();
    encoder.stderr.drain<void>().ignore();
    encoder.stdin.done.ignore();
    unawaited(
      encoder.exitCode.then((code) async {
        if (track.closing) return;
        await _serial(() async {
          if (track.closing || _folder == null) return;
          await _end(
            event: _freeBytes(_folder!) < reserveBytes
                ? const DiskFull()
                : const RecordingFailed('writeFailed'),
          );
        });
      }),
    );
    final Process capture;
    try {
      capture = await _start(ffmpeg, [
        '-nostdin',
        '-hide_banner',
        '-loglevel',
        'error',
        '-f',
        'pulse',
        '-name',
        'Kapy Notes',
        '-stream_name',
        kind == MeetingTrack.call ? 'Meeting: the call' : 'Meeting: the room',
        '-sample_rate',
        '$sampleRate',
        '-channels',
        '1',
        '-fragment_size',
        '${sampleRate * 2 * fragment.inMilliseconds ~/ 1000}',
        '-i',
        device,
        '-c:a',
        'copy',
        '-f',
        's16le',
        'pipe:1',
      ]);
    } catch (_) {
      track.closing = true;
      await encoder.stdin.close().catchError((Object _) {});
      rethrow;
    }
    track.capture = capture;
    capture.stderr.drain<void>().ignore();
    track.samples = capture.stdout.listen(
      (chunk) => _onSamples(track, piece, chunk),
      onError: (Object _) {},
    );
    unawaited(
      capture.exitCode.then((_) async {
        if (track.closing) return;
        if (!track.first.isCompleted) track.first.complete(false);
        await _serial(() => _captureEnded(track, piece));
      }),
    );
    return track;
  }

  /// A capture stopped by itself: its source went away. A new piece
  /// rebuilds both, unless it never gave anything, which for the call means
  /// its sound is lost and for the room ends the recording.
  Future<void> _captureEnded(_Track track, int piece) async {
    if (piece != _generation || _folder == null || track.closing) return;
    if (track.heard) return _rollSoon(piece);
    if (track.kind == MeetingTrack.call) return _loseCall();
    await _end(event: const RecordingFailed('microphone'));
  }

  void _onSamples(_Track track, int piece, List<int> chunk) {
    if (piece != _generation || track.closing || _paused || _asleep) return;
    final carry = track.carry;
    final bytes = carry == null ? chunk : [carry, ...chunk];
    final whole = bytes.length & ~1;
    track.carry = whole < bytes.length ? bytes[whole] : null;
    if (whole == 0) return;
    final samples = Uint8List.fromList(
      whole == bytes.length ? bytes : bytes.sublist(0, whole),
    );
    final frames = whole ~/ 2;
    final now = _clock();
    if (!track.heard) {
      track.heard = true;
      track.first.complete(true);
      // Its first sample was captured a chunk before it arrived.
      final lead = _framesSince(_pieceAt, now) - frames - track.frames;
      if (lead > 0) _silence(track, lead);
    } else if (now - track.lastHeard >= stalledAfter) {
      // Back after a stall the other track went on through: its first
      // sample is where the other track is now, less this chunk.
      final other = _other(track);
      if (other != null && now - other.lastHeard < stalledAfter) {
        final gap = other.frames - frames - track.frames;
        if (gap > 0) _silence(track, gap);
      }
    }
    track.lastHeard = now;
    track.write(samples);
    _noteLevel(samples, now);
  }

  int _framesSince(Duration from, Duration to) =>
      (to - from).inMicroseconds * sampleRate ~/ Duration.microsecondsPerSecond;

  void _silence(_Track track, int frames) {
    const chunk = sampleRate;
    var left = frames;
    while (left > 0) {
      final n = math.min(left, chunk);
      track.write(Uint8List(n * 2));
      left -= n;
    }
  }

  _Track? _other(_Track track) => identical(track, _room)
      ? _call
      : (identical(track, _call) ? _room : null);

  /// Holds the two tracks together: a source that has stopped giving
  /// anything while the other goes on is caught up with silence. When both
  /// stop, as while this process is held up, neither is: their sound is on
  /// its way.
  void _holdTogether() {
    final now = _clock();
    for (final track in [_room, _call]) {
      if (track == null || !track.heard || track.closing) continue;
      final other = _other(track);
      if (other == null || !other.heard) continue;
      if (now - track.lastHeard < stalledAfter) continue;
      if (now - other.lastHeard >= stalledAfter) continue;
      final behind = other.frames - track.frames;
      if (behind > inFlight) _silence(track, behind - inFlight);
    }
  }

  void _noteLevel(Uint8List samples, Duration now) {
    final data = ByteData.sublistView(samples);
    var sum = 0.0;
    final count = samples.length ~/ 2;
    for (var i = 0; i < count; i++) {
      final s = data.getInt16(i * 2, Endian.little) / 32768;
      sum += s * s;
    }
    final rms = count == 0 ? 0.0 : math.sqrt(sum / count);
    if (rms > _loudest) _loudest = rms;
    if (now - _levelAt < const Duration(milliseconds: 120)) return;
    _levelAt = now;
    _events.add(SoundLevel(_loudest));
    _loudest = 0;
  }

  /// Stops both captures at once, then closes both pieces, the shorter
  /// track filled out with silence to the longer.
  Future<void> _closePiece() async {
    _generation++;
    _pendingRoll?.cancel();
    _pendingRoll = null;
    final tracks = [?_room, ?_call];
    _room = null;
    _call = null;
    for (final track in tracks) {
      track.closing = true;
      track.capture?.kill(ProcessSignal.sigkill);
      unawaited(track.samples?.cancel());
    }
    for (final track in tracks) {
      await track.capture?.exitCode.timeout(
        const Duration(seconds: 2),
        onTimeout: () => -1,
      );
    }
    final length = tracks.fold(0, (most, t) => math.max(most, t.frames));
    for (final track in tracks) {
      _silence(track, length - track.frames);
    }
    for (final track in tracks) {
      await track.finish();
    }
  }

  Future<void> _reopen() async {
    await _closePiece();
    try {
      await _openPiece();
    } catch (error) {
      await _end(event: RecordingFailed('reopen: $error'));
    }
  }

  Future<void> _loseCall() async {
    final call = _call;
    _call = null;
    if (call != null) {
      call.closing = true;
      call.capture?.kill(ProcessSignal.sigkill);
      unawaited(call.samples?.cancel());
      await call.finish();
      if (call.frames == 0) {
        try {
          File(call.path).deleteSync();
        } on FileSystemException {
          // Never written.
        }
      }
    }
    if (!_callWanted) return;
    _callWanted = false;
    _events.add(const CallSoundLost(RoomOnlyReason.callSoundFailed));
  }

  Future<void> _end({MeetingAudioEvent? event}) async {
    if (_folder == null) return;
    await _closePiece();
    _unwatch();
    _folder = null;
    if (event != null) _events.add(event);
  }

  // ---------------------------------------------------------------------------
  // Devices, sleep and the disk

  void _watch() {
    _serverEvents = _pulse.events().listen((line) {
      if (line.contains(' on server')) {
        _rollSoon(_generation, ifDevicesChanged: true);
      }
    });
    _sleeping = _sleep.sleeping.listen((sleeping) {
      if (sleeping) {
        unawaited(_serial(_fallAsleep));
      } else {
        unawaited(_serial(_wakeUp));
      }
    });
    unawaited(_sleep.hold());
    _ticks = 0;
    _ticker = Timer.periodic(tick, (_) {
      final folder = _folder;
      if (folder == null) return;
      if (!_paused && !_asleep) _holdTogether();
      if (++_ticks * tick.inMilliseconds < 1000) return;
      _ticks = 0;
      if (_freeBytes(folder) < reserveBytes) {
        unawaited(_serial(() => _end(event: const DiskFull())));
      }
    });
  }

  void _unwatch() {
    _ticker?.cancel();
    _ticker = null;
    _pendingRoll?.cancel();
    _pendingRoll = null;
    unawaited(_serverEvents?.cancel());
    _serverEvents = null;
    unawaited(_sleeping?.cancel());
    _sleeping = null;
    _sleep.release();
  }

  /// A new piece once the sound system has settled: headphones in or out, a
  /// new default microphone, a capture whose source went away. With
  /// [ifDevicesChanged], only if the defaults are no longer the ones this
  /// piece records.
  void _rollSoon(int piece, {bool ifDevicesChanged = false}) {
    if (piece != _generation || _folder == null || _paused || _asleep) return;
    _pendingRoll?.cancel();
    _pendingRoll = Timer(settle, () {
      unawaited(
        _serial(() async {
          if (piece != _generation || _folder == null || _paused || _asleep) {
            return;
          }
          if (ifDevicesChanged) {
            final now = await _pulse.defaults();
            if (now == null || now == _devices) return;
            if (piece != _generation || _paused || _asleep) return;
          }
          await _reopen();
        }),
      );
    });
  }

  Future<void> _fallAsleep() async {
    if (_folder == null || _asleep) return;
    _asleep = true;
    if (!_paused) await _closePiece();
    _sleep.release();
  }

  Future<void> _wakeUp() async {
    if (_folder == null || !_asleep) return;
    _asleep = false;
    unawaited(_sleep.hold());
    if (!_paused) await _reopen();
  }

  Future<T> _serial<T>(Future<T> Function() op) {
    final next = _last.then((_) => op());
    _last = next.then<void>((_) {}, onError: (_) {});
    return next;
  }
}

/// One track's piece: its capture, and the encoder writing its file.
class _Track {
  _Track(this.kind, this.path, this.encoder);
  final MeetingTrack kind;
  final String path;
  final Process encoder;
  Process? capture;
  StreamSubscription<List<int>>? samples;
  final first = Completer<bool>();

  /// Frames handed to the encoder.
  int frames = 0;
  int? carry;
  bool heard = false;
  bool closing = false;
  Duration lastHeard = Duration.zero;

  void write(Uint8List bytes) {
    frames += bytes.length ~/ 2;
    try {
      encoder.stdin.add(bytes);
    } on StateError {
      // Already closed: the piece is ending.
    }
  }

  /// Lets the encoder write out what it has and end the file.
  Future<void> finish() async {
    closing = true;
    if (!first.isCompleted) first.complete(false);
    try {
      await encoder.stdin.close();
    } catch (_) {
      // Already gone; the file holds what it wrote.
    }
    await encoder.exitCode.timeout(
      const Duration(seconds: 30),
      onTimeout: () {
        encoder.kill(ProcessSignal.sigkill);
        return -1;
      },
    );
  }
}

/// Free bytes on the disk holding [path], from statvfs, or a very large
/// number when it can't be read.
int diskFreeBytes(String path) {
  try {
    final libc = DynamicLibrary.process();
    final statvfs = libc
        .lookupFunction<
          Int32 Function(Pointer<Uint8>, Pointer<Uint64>),
          int Function(Pointer<Uint8>, Pointer<Uint64>)
        >('statvfs');
    final malloc = libc
        .lookupFunction<
          Pointer<Void> Function(IntPtr),
          Pointer<Void> Function(int)
        >('malloc');
    final free = libc
        .lookupFunction<
          Void Function(Pointer<Void>),
          void Function(Pointer<Void>)
        >('free');
    final name = utf8.encode(path);
    final cPath = malloc(name.length + 1).cast<Uint8>();
    // struct statvfs is eleven 64-bit fields and some spare ints on 64-bit
    // Linux: f_bsize, f_frsize, f_blocks, f_bfree, f_bavail, ...
    final stats = malloc(256).cast<Uint64>();
    try {
      cPath.asTypedList(name.length + 1)
        ..setAll(0, name)
        ..[name.length] = 0;
      if (statvfs(cPath, stats) != 0) return 1 << 62;
      return stats[1] * stats[4];
    } finally {
      free(cPath.cast());
      free(stats.cast());
    }
  } catch (_) {
    return 1 << 62;
  }
}
