import 'dart:io';
import 'dart:isolate';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';

import '../audio/audio_decode.dart';
import '../audio/mp4_duration.dart';
import '../audio/peaks.dart';
import '../data/attachment_limits.dart';
import '../data/blob_store.dart';
import '../data/note_attachment.dart';
import '../files/file_ingest.dart';
import '../images/image_ingest.dart';
import '../sync/aead.dart';
import '../video/video_ingest.dart';

/// The most files one note made from a question holds.
const int attachedMediaMax = 10;

/// [files], attached to a question, as a note holds them, in the same order:
/// a picture as a picture, a video as a video, an AAC recording in an MPEG-4
/// file (.m4a) as a voice note, and anything else, other audio included, as
/// a file. One that can't be read as its kind is kept as a file; one that
/// can't be read at all, or is past [attachmentMaxBytes], is left out and
/// named in `leftOut`. Every file is copied into [store].
Future<({List<NoteAttachmentRef> refs, List<String> leftOut})> noteMediaOf(
  List<XFile> files, {
  required BlobStore store,
  int attachmentMaxBytes = freeAttachmentMaxBytes,
  VideoMetadataReader videoMetadata = readVideoMetadata,
  AudioDecoder? decoder,
}) async {
  final refs = <NoteAttachmentRef>[];
  final leftOut = <String>[];
  for (final file in files.take(attachedMediaMax)) {
    final name = displayNameOf(file);
    final ref = await _refOf(
      file,
      name,
      store: store,
      attachmentMaxBytes: attachmentMaxBytes,
      videoMetadata: videoMetadata,
      decoder: decoder,
    );
    if (ref == null) {
      leftOut.add(name);
    } else {
      refs.add(ref);
    }
  }
  for (final file in files.skip(attachedMediaMax)) {
    leftOut.add(displayNameOf(file));
  }
  return (refs: refs, leftOut: leftOut);
}

Future<NoteAttachmentRef?> _refOf(
  XFile file,
  String name, {
  required BlobStore store,
  required int attachmentMaxBytes,
  required VideoMetadataReader videoMetadata,
  required AudioDecoder? decoder,
}) async {
  final mime = mimeForFile(file, name);
  final lower = name.toLowerCase();
  try {
    if (mime.startsWith('image/') && mime != 'image/svg+xml') {
      final length = await file.length();
      if (length <= maxSourceBytes) {
        final image = await ingestImage(
          source: await file.readAsBytes(),
          sourceMime: mime,
          store: store,
        );
        if (image.image case final ingested?) return ingested.ref;
      }
    } else if (extensionForVideoFilename(name) != null &&
        !lower.endsWith('.m4a')) {
      final batch = await ingestVideoFiles(
        [file],
        store: store,
        metadataReader: videoMetadata,
        attachmentMaxBytes: attachmentMaxBytes,
      );
      if (batch.videos.firstOrNull case final video?) return video;
    } else if (lower.endsWith('.m4a') ||
        mime == 'audio/mp4' ||
        mime == 'audio/x-m4a') {
      final voice = await _voiceOf(
        file,
        store: store,
        attachmentMaxBytes: attachmentMaxBytes,
        decoder: decoder,
      );
      if (voice != null) return voice;
    }
  } catch (error) {
    debugPrint('KapyNotes: could not read an attached file as media: $error');
  }
  final batch = await ingestFileAttachments(
    [file],
    store: store,
    attachmentMaxBytes: attachmentMaxBytes,
  );
  return batch.files.firstOrNull;
}

/// An .m4a recording as a voice note: its length read from its container,
/// and its waveform drawn when [decoder] can decode it. Null when it isn't
/// one the voice note's player can play.
Future<NoteVoiceRef?> _voiceOf(
  XFile file, {
  required BlobStore store,
  required int attachmentMaxBytes,
  required AudioDecoder? decoder,
}) async {
  final length = await file.length();
  if (length <= 0 || length > maxFileSourceBytesFor(attachmentMaxBytes)) {
    return null;
  }
  final bytes = await file.readAsBytes();
  final durationMs = mp4DurationMs(bytes);
  if (durationMs == null || durationMs <= 0) return null;
  final hash = await store.put(bytes, extension: NoteVoiceRef.voiceExtension);
  return NoteVoiceRef(
    offset: 0,
    hash: hash,
    key: randomKey(),
    bytes: bytes.length,
    durationMs: durationMs,
    peaks: decoder == null ? null : await _peaksOf(store, hash, decoder),
  );
}

Future<Uint8List?> _peaksOf(
  BlobStore store,
  String hash,
  AudioDecoder decoder,
) async {
  final File? stored = await store.fileFor(hash);
  if (stored == null) return null;
  try {
    final decoded = await decoder.decode(stored);
    try {
      final path = decoded.file.path;
      final sampleRate = decoded.sampleRate;
      return await Isolate.run(
        () => bucketPeaks(levelsFromPcm(path, sampleRate)),
      );
    } finally {
      await decoded.dispose();
    }
  } catch (error) {
    debugPrint('KapyNotes: could not draw an attached recording: $error');
    return null;
  }
}
