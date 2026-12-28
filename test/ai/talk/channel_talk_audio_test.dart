import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/talk/channel_talk_audio.dart';
import 'package:kapy_notes/ai/talk/talk_audio.dart';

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
}
