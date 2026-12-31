import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/talk/channel_talk_audio.dart';
import 'package:kapy_notes/ai/talk/talk_audio.dart';
import 'package:kapy_notes/audio/in_app_sound.dart';
import 'package:kapy_notes/core/platform.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('kapynotes/talk_audio');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late List<String> asked;

  setUp(() {
    asked = [];
    // Android refuses a call's notification from a service that isn't in
    // the foreground (Phones 52310089077, phone_talk).
    messenger.setMockMethodCallHandler(channel, (call) async {
      asked.add(call.method);
      throw PlatformException(
        code: 'error',
        message:
            'Not posted. CallStyle notifications must be for a foreground '
            'service or user initated job or use a fullScreenIntent.',
      );
    });
  });

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('a refused talk outside the app never reaches the talk', () async {
    final audio = ChannelTalkAudio(showsOutside: true);
    audio.showOutside(TalkOutside.listening, began: DateTime(2026, 12, 28));
    audio.showOutside(TalkOutside.thinking, began: DateTime(2026, 12, 28));
    audio.hideOutside();
    await pumpEventQueue();
    expect(asked, ['showOutside', 'showOutside', 'hideOutside']);
  });

  test('closing says whether the app still records, which keeps the '
      'iPhone\'s sound', () async {
    final closed = <Object?>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'close') closed.add(call.arguments);
      return null;
    });
    final one = Object();
    addTearDown(() => inAppSound.records(one, false));
    await ChannelTalkAudio(showsOutside: false).close();
    inAppSound.records(one, true);
    await ChannelTalkAudio(showsOutside: false).close();
    expect(closed, [
      {'recording': false},
      {'recording': true},
    ]);
  });

  test('closing while a recording or a video plays keeps the iPhone\'s sound '
      'for it', () async {
    final closed = <Object?>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'close') closed.add(call.arguments);
      return null;
    });
    final one = Object();
    addTearDown(() => inAppSound.plays(one, false));
    inAppSound.plays(one, true);
    await pumpEventQueue();
    await ChannelTalkAudio(showsOutside: false).close();
    expect(closed, [
      {'recording': true},
    ]);
  });

  test('Android shows a talk from the moment its sound starts; the iPhone '
      'once the server is ready', () async {
    final states = <Object?>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'showOutside') {
        states.add((call.arguments as Map)['state']);
      }
      return null;
    });
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    for (final (platform, shown) in [
      (TargetPlatform.android, ['starting', 'listening']),
      (TargetPlatform.iOS, ['listening']),
    ]) {
      AppPlatform.debugTargetPlatformOverride = platform;
      states.clear();
      final audio = ChannelTalkAudio(showsOutside: true);
      audio.showOutside(TalkOutside.starting, began: DateTime(2026, 12, 28));
      audio.showOutside(TalkOutside.listening, began: DateTime(2026, 12, 28));
      await pumpEventQueue();
      expect(states, shown, reason: '$platform');
    }
  });
}
