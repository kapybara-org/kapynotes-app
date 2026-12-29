import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/meetings/meeting_audio.dart';
import 'package:kapy_notes/meetings/platform_meeting_audio.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const channel = MethodChannel(PlatformMeetingAudio.channelName);
  const events = EventChannel(PlatformMeetingAudio.eventsName);
  const calls = EventChannel(PlatformMeetingAudio.callsName);

  final called = <MethodCall>[];

  setUp(() => called.clear());

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    messenger.setMockStreamHandler(events, null);
    messenger.setMockStreamHandler(calls, null);
  });

  void answer(Object? Function(MethodCall call) reply) =>
      messenger.setMockMethodCallHandler(channel, (call) async {
        called.add(call);
        return reply(call);
      });

  test('what the computer can hear', () async {
    answer((_) => 'callAndRoom');
    expect(await PlatformMeetingAudio().hearing(), MeetingHearing.callAndRoom);
    answer((_) => 'roomOnly');
    expect(await PlatformMeetingAudio().hearing(), MeetingHearing.roomOnly);
    answer((_) => throw PlatformException(code: 'x'));
    expect(await PlatformMeetingAudio().hearing(), MeetingHearing.roomOnly);
    expect(called.map((c) => c.method), everyElement('hearing'));
  });

  test('a runner without the channel hears the room only', () async {
    expect(await PlatformMeetingAudio().hearing(), MeetingHearing.roomOnly);
  });

  test('start, pause, resume and stop reach the runner', () async {
    answer((_) => null);
    final audio = PlatformMeetingAudio();
    await audio.start('/meetings/a');
    await audio.pause();
    await audio.resume();
    await audio.stop();
    expect(called.map((c) => c.method), ['start', 'pause', 'resume', 'stop']);
    expect(called.first.arguments, {'folder': '/meetings/a'});
  });

  test('why a start failed', () async {
    for (final (code, error) in [
      ('microphoneRefused', MeetingAudioError.microphoneRefused),
      ('noMicrophone', MeetingAudioError.noMicrophone),
      ('noSpace', MeetingAudioError.noSpace),
      ('busy', MeetingAudioError.other),
    ]) {
      answer((_) => throw PlatformException(code: code));
      await expectLater(
        PlatformMeetingAudio().start('/m'),
        throwsA(
          isA<MeetingAudioException>()
              .having((e) => e.error, 'error', error)
              .having((e) => e.code, 'code', code),
        ),
      );
    }
  });

  test('calls, with anything malformed dropped', () async {
    messenger.setMockStreamHandler(
      calls,
      MockStreamHandler.inline(
        onListen: (_, sink) {
          sink
            ..success({
              'type': 'started',
              'pid': 501,
              'bundleId': 'us.zoom.xos',
              'name': 'zoom.us',
            })
            ..success({'type': 'started'})
            ..success('nonsense')
            ..success({'type': 'ended', 'pid': 501})
            ..success({
              'type': 'playing',
              'pid': 640,
              'playing': true,
              'onItsMicrophoneOnly': true,
            })
            ..success({'type': 'playing', 'pid': 641, 'playing': true})
            ..endOfStream();
        },
      ),
    );
    final changes = await PlatformMeetingAudio().calls.toList();
    expect(changes, hasLength(4));
    expect(changes[0], isA<CallStarted>());
    expect(changes[0].app.bundleId, 'us.zoom.xos');
    expect(changes[0].app.name, 'zoom.us');
    expect(changes[1], isA<CallEnded>());
    expect(changes[1].app, changes[0].app);
    expect(changes[1].app.bundleId, '');
    final headset = changes[2] as CallPlaying;
    expect(headset.playing, isTrue);
    expect(headset.onItsMicrophoneOnly, isTrue);
    final speakers = changes[3] as CallPlaying;
    expect(speakers.playing, isTrue);
    expect(speakers.onItsMicrophoneOnly, isFalse);
  });

  test('recording events', () async {
    messenger.setMockStreamHandler(
      events,
      MockStreamHandler.inline(
        onListen: (_, sink) {
          sink
            ..success({'type': 'segment', 'index': 2, 'atMs': 61500})
            ..success({'type': 'callSoundLost'})
            ..success({'type': 'callSilent', 'silent': true})
            ..success({'type': 'diskFull'})
            ..success({'type': 'failed', 'code': 'writeFailed'})
            ..success({'type': 'level', 'value': 0.25})
            ..success({'type': 'level', 'value': 'loud'})
            ..success({'type': 'unknown'})
            ..endOfStream();
        },
      ),
    );
    final got = await PlatformMeetingAudio().events.toList();
    expect(got, hasLength(6));
    final segment = got[0] as SegmentStarted;
    expect(segment.index, 2);
    expect(segment.at, const Duration(milliseconds: 61500));
    expect((got[1] as CallSoundLost).reason, RoomOnlyReason.callSoundFailed);
    expect((got[2] as CallSilence).silent, isTrue);
    expect(got[3], isA<DiskFull>());
    expect((got[4] as RecordingFailed).code, 'writeFailed');
    expect((got[5] as SoundLevel).rms, 0.25);
  });

  test('an app\'s icon, or null where the Mac gives none', () async {
    final png = Uint8List.fromList([0x89, 0x50, 0x4E, 0x47]);
    answer(
      (call) =>
          (call.arguments as Map)['bundleId'] == 'us.zoom.xos' ? png : null,
    );
    final audio = PlatformMeetingAudio();
    expect(await audio.appIcon('us.zoom.xos'), png);
    expect(await audio.appIcon('com.example.gone'), isNull);
    expect(called.map((call) => call.method), ['appIcon', 'appIcon']);

    // No id asks nothing.
    expect(await audio.appIcon(''), isNull);
    expect(called, hasLength(2));

    answer((_) => throw PlatformException(code: 'boom'));
    expect(await audio.appIcon('us.zoom.xos'), isNull);
    messenger.setMockMethodCallHandler(channel, null);
    expect(await audio.appIcon('us.zoom.xos'), isNull);
  });

  test('whether the microphone was refused, asking nothing', () async {
    answer((call) => call.method == 'microphoneRefused' ? true : null);
    final audio = PlatformMeetingAudio();
    expect(await audio.microphoneRefused(), isTrue);
    answer((_) => false);
    expect(await audio.microphoneRefused(), isFalse);
    answer((_) => throw PlatformException(code: 'boom'));
    expect(await audio.microphoneRefused(), isFalse);
    messenger.setMockMethodCallHandler(channel, null);
    expect(await audio.microphoneRefused(), isFalse);
  });
}
