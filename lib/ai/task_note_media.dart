import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';

import '../audio/audio_decode.dart';
import '../audio/mp4_duration.dart';
import '../audio/peaks.dart';
import '../data/blob_store.dart';
import '../data/note_attachment.dart';
import '../mcp/mcp_library.dart';
import '../sync/aead.dart';
import 'kapy_attachment.dart';

/// [attached], the files attached to a question, as a note holds them, in
/// the same order, their bytes copied from [from], where Kapy AI keeps
/// them, into [to], the notes' store: a picture as a picture with its
/// preview, a video as a video, an AAC recording in an MPEG-4 file (.m4a)
/// as a voice note, its waveform drawn when [decoder] can read it, and
/// anything else, other audio included, as a file. Refused, in a sentence
/// the person can read, when a file isn't on this device.
Future<List<NoteAttachmentRef>> noteMediaOf(
  List<KapyAttachment> attached, {
  required BlobStore from,
  required BlobStore to,
  AudioDecoder? decoder,
}) async {
  final refs = <NoteAttachmentRef>[];
  for (final attachment in attached) {
    final file = await from.fileFor(attachment.hash);
    if (file == null) {
      throw McpRefusal(
        '“${attachment.name}” isn’t on this device any more, so it can’t go '
        'in the note. Attach it again.',
      );
    }
    if (_voice(attachment)) {
      final voice = await _voiceOf(attachment, file, to, decoder);
      if (voice != null) {
        refs.add(voice);
        continue;
      }
    }
    final hash = await to.importStream(
      file.openRead(),
      extension: attachment.storedExtension,
    );
    if (attachment.thumbHash case final thumb?) {
      final preview = await from.fileFor(thumb);
      if (preview != null) await to.put(await preview.readAsBytes());
    }
    final ref = attachment.toNoteRef(key: randomKey());
    refs.add(hash == attachment.hash ? ref : _rehashed(ref, attachment, hash));
  }
  return refs;
}

bool _voice(KapyAttachment attachment) =>
    attachment.kind == KapyAttachmentKind.audio &&
    (attachment.name.toLowerCase().endsWith('.m4a') ||
        attachment.mime == NoteVoiceRef.voiceMime ||
        attachment.mime == 'audio/x-m4a');

/// [ref] under [hash], when the copy came out with other bytes than the
/// description says: kept as the file it is.
NoteAttachmentRef _rehashed(
  NoteAttachmentRef ref,
  KapyAttachment attachment,
  String hash,
) => NoteFileRef(
  offset: 0,
  hash: hash,
  key: ref.key,
  mime: attachment.mime,
  bytes: attachment.bytes,
  name: attachment.name,
);

/// An .m4a recording as a voice note: its length read from its container.
/// Null when it isn't one the voice note's player can play.
Future<NoteVoiceRef?> _voiceOf(
  KapyAttachment attachment,
  File file,
  BlobStore to,
  AudioDecoder? decoder,
) async {
  final bytes = await file.readAsBytes();
  final durationMs = mp4DurationMs(bytes);
  if (durationMs == null || durationMs <= 0) return null;
  final hash = await to.put(bytes, extension: NoteVoiceRef.voiceExtension);
  return NoteVoiceRef(
    offset: 0,
    hash: hash,
    key: randomKey(),
    bytes: bytes.length,
    durationMs: durationMs,
    peaks: decoder == null ? null : await _peaksOf(to, hash, decoder),
  );
}

Future<Uint8List?> _peaksOf(
  BlobStore store,
  String hash,
  AudioDecoder decoder,
) async {
  final stored = await store.fileFor(hash);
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
