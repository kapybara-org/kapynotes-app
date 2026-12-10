import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/media_native.dart';
import 'package:kapy_notes/audio/linux_ffmpeg.dart';
import 'package:kapy_notes/audio/mp4_duration.dart';
import 'package:kapy_notes/core/platform.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel(PlatformMediaNative.channelName);
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const media = PlatformMediaNative();
  const path = '/notes/secret-trip.mov';
  final logs = <String>[];
  final print = debugPrint;

  setUp(() {
    debugPrint = (message, {wrapWidth}) => logs.add(message ?? '');
  });
  tearDown(() {
    debugPrint = print;
    logs.clear();
    messenger.setMockMethodCallHandler(channel, null);
    AppPlatform.debugTargetPlatformOverride = null;
  });

  group('over the channel', () {
    setUp(() => AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS);

    test('frames go out clamped and come back as JPEG bytes', () async {
      MethodCall? sent;
      messenger.setMockMethodCallHandler(channel, (call) async {
        sent = call;
        return [
          Uint8List.fromList([1]),
          'not a frame',
          Uint8List.fromList([2]),
        ];
      });
      final frames = await media.videoFrames(path, [-0.5, 0.5, 2], 512);
      expect(sent!.method, 'videoFrames');
      expect(sent!.arguments, {
        'path': path,
        'fractions': [0.0, 0.5, 1.0],
        'maxSide': 512,
      });
      expect(frames, [
        [1],
        [2],
      ]);
    });

    test('no frames asked for, or no room for one, asks nothing', () async {
      var calls = 0;
      messenger.setMockMethodCallHandler(channel, (_) async => calls++);
      expect(await media.videoFrames(path, [], 512), isEmpty);
      expect(await media.videoFrames(path, [0.5], 0), isEmpty);
      expect(calls, 0);
    });

    test('the sound goes to the path it was given', () async {
      MethodCall? sent;
      messenger.setMockMethodCallHandler(channel, (call) async {
        sent = call;
        return true;
      });
      expect(await media.videoAudio(path, '/tmp/out.m4a'), isTrue);
      expect(sent!.method, 'videoAudio');
      expect(sent!.arguments, {'path': path, 'outPath': '/tmp/out.m4a'});

      messenger.setMockMethodCallHandler(channel, (_) async => false);
      expect(await media.videoAudio(path, '/tmp/out.m4a'), isFalse);
      messenger.setMockMethodCallHandler(channel, (_) async => null);
      expect(await media.videoAudio(path, '/tmp/out.m4a'), isFalse);
    });

    test('a PDF\'s text comes back cut at the limit', () async {
      MethodCall? sent;
      messenger.setMockMethodCallHandler(channel, (call) async {
        sent = call;
        return 'Page one\n\nPage two';
      });
      expect(await media.pdfText('/notes/a.pdf', 8), 'Page one');
      expect(sent!.method, 'pdfText');
      expect(sent!.arguments, {'path': '/notes/a.pdf', 'maxChars': 8});
      expect(await media.pdfText('/notes/a.pdf', 100), 'Page one\n\nPage two');
    });

    test('a scan, with no text in it, is null', () async {
      messenger.setMockMethodCallHandler(channel, (_) async => ' \n ');
      expect(await media.pdfText('/notes/a.pdf', 100), isNull);
      messenger.setMockMethodCallHandler(channel, (_) async => null);
      expect(await media.pdfText('/notes/a.pdf', 100), isNull);
    });

    test(
      'a platform error is empty, false or null, and logs only its code',
      () async {
        messenger.setMockMethodCallHandler(
          channel,
          (_) async => throw PlatformException(
            code: 'unreadable',
            message: 'could not open $path',
            details: path,
          ),
        );
        expect(await media.videoFrames(path, [0.5], 512), isEmpty);
        expect(await media.videoAudio(path, '/tmp/out.m4a'), isFalse);
        expect(await media.pdfText(path, 100), isNull);
        expect(logs, [
          'KapyNotes: ai media videoFrames failed: unreadable',
          'KapyNotes: ai media videoAudio failed: unreadable',
          'KapyNotes: ai media pdfText failed: unreadable',
        ]);
      },
    );

    test('a platform without the channel is empty, false or null', () async {
      expect(await media.videoFrames(path, [0.5], 512), isEmpty);
      expect(await media.videoAudio(path, '/tmp/out.m4a'), isFalse);
      expect(await media.pdfText(path, 100), isNull);
      expect(logs, isEmpty);
    });

    test('an answer of the wrong shape is empty, false or null', () async {
      messenger.setMockMethodCallHandler(channel, (_) async => 42);
      expect(await media.videoFrames(path, [0.5], 512), isEmpty);
      expect(await media.videoAudio(path, '/tmp/out.m4a'), isFalse);
      expect(await media.pdfText(path, 100), isNull);
    });
  });

  group('on Linux', () {
    setUp(() => AppPlatform.debugTargetPlatformOverride = TargetPlatform.linux);

    test('PDF text is never asked of a channel', () async {
      var calls = 0;
      messenger.setMockMethodCallHandler(channel, (_) async => calls++);
      expect(await media.pdfText('/notes/a.pdf', 100), isNull);
      expect(calls, 0);
    });
  });

  group(
    'with ffmpeg',
    () {
      late Directory folder;

      setUp(() async {
        AppPlatform.debugTargetPlatformOverride = TargetPlatform.linux;
        folder = await Directory.systemTemp.createTemp('ai-media');
      });
      tearDown(() => folder.delete(recursive: true));

      Future<String> clip({required bool sound}) async {
        final out = '${folder.path}/clip-$sound.mp4';
        final made = await Process.run(ffmpegExecutable, [
          '-hide_banner',
          '-loglevel',
          'error',
          '-f',
          'lavfi',
          '-i',
          'testsrc=size=640x360:rate=30:duration=3',
          if (sound) ...['-f', 'lavfi', '-i', 'sine=frequency=440:duration=3'],
          '-c:v',
          'mpeg4',
          if (sound) ...['-c:a', 'aac'],
          '-y',
          out,
        ]);
        expect(made.exitCode, 0, reason: '${made.stderr}');
        return out;
      }

      test('frames come out as JPEGs within the longest side', () async {
        final frames = await media.videoFrames(await clip(sound: true), [
          0,
          0.5,
          1,
        ], 200);
        expect(frames, hasLength(3));
        for (final frame in frames) {
          expect(frame.sublist(0, 2), [0xFF, 0xD8]);
          final image = (await (await ui.instantiateImageCodec(
            frame,
          )).getNextFrame()).image;
          expect((image.width, image.height), (200, 113));
        }
      });

      test('the sound comes out as an .m4a', () async {
        final out = '${folder.path}/sound.m4a';
        expect(await media.videoAudio(await clip(sound: true), out), isTrue);
        final bytes = await File(out).readAsBytes();
        expect(String.fromCharCodes(bytes.sublist(4, 12)), 'ftypM4A ');
        expect(bytes.length, greaterThan(10000));
        expect(mp4DurationMs(bytes)!, closeTo(3000, 100));
      });

      test('a clip with no sound, or no clip, gives nothing', () async {
        final out = '${folder.path}/sound.m4a';
        expect(await media.videoAudio(await clip(sound: false), out), isFalse);
        expect(File(out).existsSync(), isFalse);
        final missing = '${folder.path}/missing.mp4';
        expect(await media.videoAudio(missing, out), isFalse);
        expect(await media.videoFrames(missing, [0.5], 200), isEmpty);
        expect(logs.where((line) => line.contains(folder.path)), isEmpty);
      });
    },
    skip:
        !Platform.isLinux ||
        Process.runSync('which', [ffmpegExecutable]).exitCode != 0,
  );
}
