import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:kapy_notes/ai/media_native.dart';
import 'package:kapy_notes/audio/mp4_duration.dart';

import 'sample_video.dart';

/// KAP-615: what Kapy AI reads of a note's video, from the phone's own
/// decoder: stills at three points of the 8-second 1080p clip the shrink test
/// uses, each within the size asked for, and its sound copied out whole into
/// an `.m4a`.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('the phone reads stills and the sound of a video', (_) async {
    final folder = await Directory.systemTemp.createTemp('ai-media');
    addTearDown(() => folder.delete(recursive: true));
    final video = File('${folder.path}/clip.mp4');
    await video.writeAsBytes(base64Decode(sampleVideoBase64));
    const media = PlatformMediaNative();

    final frames = await media.videoFrames(video.path, [0, 0.5, 1], 480);
    expect(frames, hasLength(3));
    for (final frame in frames) {
      expect(frame.sublist(0, 2), [0xFF, 0xD8]);
      final codec = await ui.instantiateImageCodec(frame);
      final image = (await codec.getNextFrame()).image;
      expect(math.max(image.width, image.height), lessThanOrEqualTo(480));
      expect(image.width / image.height, closeTo(16 / 9, 0.05));
    }

    final sound = File('${folder.path}/sound.m4a');
    expect(await media.videoAudio(video.path, sound.path), isTrue);
    final bytes = await sound.readAsBytes();
    expect(bytes.length, greaterThan(1000));
    expect(mp4DurationMs(bytes)!, closeTo(8000, 200));
  });
}
