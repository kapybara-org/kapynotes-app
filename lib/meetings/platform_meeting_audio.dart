import 'package:flutter/services.dart';

import 'meeting_audio.dart';

/// The desktop's [MeetingAudio], over the same channels on each system:
///
/// - Mac, macos/Runner/MeetingAudio.swift. macOS 14.2 and later hear the call
///   through a Core Audio process tap of everything but Kapy Notes, and say
///   which apps hold the microphone. Older Macs hear the room only and notice
///   no calls.
/// - Windows, windows/runner/meeting_audio.cpp. Build 20348 and later hear the
///   call through process loopback of everything but Kapy Notes; older ones
///   hear the room only. Every Windows says which apps hold the microphone,
///   each app named by its lower-case exe, `zoom.exe`, as its bundle id.
class PlatformMeetingAudio implements MeetingAudio {
  PlatformMeetingAudio({
    MethodChannel channel = const MethodChannel(channelName),
    EventChannel events = const EventChannel(eventsName),
    EventChannel calls = const EventChannel(callsName),
  }) : _channel = channel,
       _eventChannel = events,
       _callChannel = calls;

  static const channelName = 'kapynotes/meeting_audio';
  static const eventsName = 'kapynotes/meeting_audio/events';
  static const callsName = 'kapynotes/meeting_audio/calls';

  final MethodChannel _channel;
  final EventChannel _eventChannel;
  final EventChannel _callChannel;

  @override
  Future<MeetingHearing> hearing() async {
    try {
      return await _channel.invokeMethod<String>('hearing') == 'callAndRoom'
          ? MeetingHearing.callAndRoom
          : MeetingHearing.roomOnly;
    } on PlatformException {
      return MeetingHearing.roomOnly;
    } on MissingPluginException {
      return MeetingHearing.roomOnly;
    }
  }

  @override
  late final Stream<CallChange> calls = _callChannel
      .receiveBroadcastStream()
      .expand((event) => [?_callChange(event)]);

  @override
  late final Stream<MeetingAudioEvent> events = _eventChannel
      .receiveBroadcastStream()
      .expand((event) => [?_event(event)]);

  @override
  Future<void> start(String folder) async {
    try {
      await _channel.invokeMethod<void>('start', {'folder': folder});
    } on PlatformException catch (e) {
      throw MeetingAudioException(switch (e.code) {
        'microphoneRefused' => MeetingAudioError.microphoneRefused,
        'noMicrophone' => MeetingAudioError.noMicrophone,
        'noSpace' => MeetingAudioError.noSpace,
        _ => MeetingAudioError.other,
      }, e.code);
    }
  }

  @override
  Future<void> pause() => _channel.invokeMethod<void>('pause');

  @override
  Future<void> resume() => _channel.invokeMethod<void>('resume');

  @override
  Future<void> stop() => _channel.invokeMethod<void>('stop');

  /// Whether the person has said no to the microphone. Asks nothing, and
  /// false when the computer can't say.
  Future<bool> microphoneRefused() async {
    try {
      return await _channel.invokeMethod<bool>('microphoneRefused') ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  /// The icon of the app [bundleId] names, as a 64-pixel PNG, or null when
  /// no such app is installed or the system gives none. Asks nothing.
  Future<Uint8List?> appIcon(String bundleId) async {
    if (bundleId.isEmpty) return null;
    try {
      return await _channel.invokeMethod<Uint8List>('appIcon', {
        'bundleId': bundleId,
      });
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  static CallChange? _callChange(Object? event) {
    if (event is! Map) return null;
    final pid = event['pid'];
    if (pid is! int) return null;
    final app = CallApp(
      pid: pid,
      bundleId: event['bundleId'] as String? ?? '',
      name: event['name'] as String? ?? '',
    );
    return switch (event['type']) {
      'started' => CallStarted(app),
      'ended' => CallEnded(app),
      'playing' => CallPlaying(
        app,
        playing: event['playing'] == true,
        onItsMicrophoneOnly: event['onItsMicrophoneOnly'] == true,
      ),
      _ => null,
    };
  }

  static MeetingAudioEvent? _event(Object? event) {
    if (event is! Map) return null;
    return switch (event['type']) {
      'segment' => SegmentStarted(
        event['index'] as int,
        Duration(milliseconds: event['atMs'] as int),
      ),
      'callSoundLost' => const CallSoundLost(RoomOnlyReason.callSoundFailed),
      'callSilent' => CallSilence(event['silent'] == true),
      'level' => switch (event['value']) {
        final num rms => SoundLevel(rms.toDouble()),
        _ => null,
      },
      'voicesWatched' => const VoicesWatched(),
      'voice' => switch (event['track']) {
        'call' => const VoiceHeard(MeetingTrack.call),
        'room' => const VoiceHeard(MeetingTrack.room),
        _ => null,
      },
      'diskFull' => const DiskFull(),
      'failed' => RecordingFailed(event['code'] as String? ?? ''),
      _ => null,
    };
  }
}
