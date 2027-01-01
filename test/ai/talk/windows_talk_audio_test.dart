import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/talk/channel_talk_audio.dart';
import 'package:kapy_notes/ai/talk/kapy_talk.dart';
import 'package:kapy_notes/ai/talk/platform_talk_audio.dart';
import 'package:kapy_notes/ai/talk/talk_wake.dart';
import 'package:kapy_notes/audio/microphone_settings.dart';
import 'package:kapy_notes/core/platform.dart';

import 'kapy_talk_test.dart' show FakeHost;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const channel = MethodChannel('kapynotes/talk_audio');
  const launcher = MethodChannel('plugins.flutter.io/url_launcher');
  final calls = <MethodCall>[];
  late Future<bool> Function() permission;
  late Future<bool> Function() open;

  setUp(() {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.windows;
    calls.clear();
    permission = () async => true;
    open = () async => false;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      if (call.method == 'allowed') return permission();
      if (call.method == 'hear') return open();
      return null;
    });
  });
  tearDown(() {
    AppPlatform.debugTargetPlatformOverride = null;
    messenger.setMockMethodCallHandler(channel, null);
    messenger.setMockMethodCallHandler(launcher, null);
  });

  KapyTalk call() => KapyTalk(
    connect: () => fail('Must not connect without the microphone'),
    audio: platformTalkAudio()!,
    host: FakeHost(),
  );

  test('Windows uses the call channel; unknown platforms stay off', () {
    expect(platformTalks, isTrue);
    expect(platformTalkAudio(), isA<ChannelTalkAudio>());
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.fuchsia;
    expect(platformTalks, isFalse);
    expect(platformTalkAudio(), isNull);
  });

  test('Windows privacy refusal stops before opening the microphone', () async {
    permission = () async => false;
    final talk = call();
    await talk.start();
    expect(talk.stopped, TalkStop.microphoneDenied);
    expect(calls.map((c) => c.method), ['allowed', 'close']);
  });

  test('access denied on open still points to privacy settings', () async {
    open = () async => throw PlatformException(code: 'microphoneRefused');
    final talk = call();
    await talk.start();
    expect(talk.stopped, TalkStop.microphoneDenied);
    expect(calls.map((c) => c.method), ['allowed', 'hear', 'close']);
  });

  test('a missing device is not a privacy refusal', () async {
    final talk = call();
    await talk.start();
    expect(talk.stopped, TalkStop.noMicrophone);
  });

  test(
    'ending during permission check cannot open a late microphone',
    () async {
      final allowed = Completer<bool>();
      permission = () => allowed.future;
      final talk = call();
      final starting = talk.start();
      await pumpEventQueue();
      await talk.end();
      allowed.complete(true);
      await starting;
      expect(calls.map((c) => c.method), ['allowed', 'close']);
    },
  );

  test('privacy and input selection open different Windows settings', () async {
    final urls = <Object?>[];
    messenger.setMockMethodCallHandler(launcher, (call) async {
      if (call.method == 'launch') urls.add(call.arguments['url']);
      return true;
    });
    expect(await openMicrophoneSettings(permissionDenied: true), isTrue);
    expect(await openMicrophoneSettings(), isTrue);
    expect(urls, ['ms-settings:privacy-microphone', 'ms-settings:sound']);
  });

  test('Windows receives the closing tone and close together', () async {
    final tone = hangUpTone();
    await platformTalkAudio()!.close(tone: tone);
    expect(calls.single.method, 'close');
    expect(calls.single.arguments['tone'], tone);
  });
}
