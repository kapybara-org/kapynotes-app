import 'package:flutter/services.dart';

import 'meeting_audio.dart';

/// The Mac's [MeetingAudio], over macos/Runner/MeetingAudio.swift.
///
/// macOS 14.2 and later hear the call through a Core Audio process tap of
/// everything but Kapy Notes, and say which apps hold the microphone. Older
/// Macs hear the room only and notice no calls.
class MacMeetingAudio implements MeetingAudio {
  MacMeetingAudio({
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
      'callSoundLost' => CallSoundLost(
        event['reason'] == 'refused'
            ? RoomOnlyReason.callSoundRefused
            : RoomOnlyReason.callSoundFailed,
      ),
      'diskFull' => const DiskFull(),
      'failed' => RecordingFailed(event['code'] as String? ?? ''),
      _ => null,
    };
  }
}
