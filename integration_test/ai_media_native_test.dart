import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:file_selector/file_selector.dart' show XFile;
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/kapy_ai.dart' show KapyMediaKind;
import 'package:kapy_notes/ai/kapy_attachment.dart';
import 'package:kapy_notes/ai/media_native.dart';
import 'package:kapy_notes/ai/note_media.dart';
import 'package:kapy_notes/ai/retrieval.dart';
import 'package:kapy_notes/audio/mp4_duration.dart';
import 'package:kapy_notes/data/blob_store.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/notes_store.dart';

import 'offline_binding.dart';
import 'sample_video.dart';

/// KAP-615: what Kapy AI reads of a note's video, from the phone's own
/// decoder: stills at three points of the 8-second 1080p clip the shrink test
/// uses, each within the size asked for, and its sound copied out whole into
/// an `.m4a`.
void main() {
  offlineBinding();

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

  testWidgets('a video attached to a question is read on the phone as its '
      'stills, and never sent itself', (_) async {
    final folder = await Directory.systemTemp.createTemp('ai-attach');
    addTearDown(() => folder.delete(recursive: true));
    final video = File('${folder.path}/Site visit.mp4');
    await video.writeAsBytes(base64Decode(sampleVideoBase64));
    final attachments = KapyAttachmentStore(
      blobs: BlobStore(directory: Directory('${folder.path}/ai-attachments')),
    );

    final batch = await attachments.addFiles([
      XFile(video.path),
    ], maxBytes: 1 << 30);
    expect(batch.refused, isNull);
    final clip = batch.attached.single;
    expect(clip.kind, KapyAttachmentKind.video);
    expect(clip.name, 'Site visit.mp4');
    expect(clip.durationMs, closeTo(8000, 200));
    expect(clip.width, greaterThan(clip.height));

    final store = NotesStore(_Memory());
    await store.load();
    final media =
        await NoteMediaReader(
          blobs: attachments.blobs,
          native: const PlatformMediaNative(),
          cache: () async => Directory('${folder.path}/cache'),
          transcriber: () => null,
          attachments: attachments.blobs,
        ).gather(
          notes: const [],
          store: store,
          budget: RetrievalBudget.cloud,
          pictures: true,
          attached: [clip],
        );
    expect(media.notes.single.title, 'Attached: Site visit.mp4');
    expect(media.notes.single.text, startsWith('[Video "Site visit.mp4"'));
    expect(media.images, isNotEmpty);
    for (final still in media.images) {
      expect(still.note, 0);
      expect(still.kind, KapyMediaKind.video);
      expect(still.jpeg.sublist(0, 2), [0xFF, 0xD8]);
    }
  });
}

class _Memory extends LocalStore {
  _Memory() : super(fileName: 'ai-attach-integration.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;
}
