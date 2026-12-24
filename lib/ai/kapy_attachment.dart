import 'dart:io';

import 'package:file_selector/file_selector.dart' show XFile;
import 'package:flutter/foundation.dart';

import '../audio/mp4_duration.dart';
import '../data/attachment_limits.dart';
import '../data/blob_store.dart';
import '../data/note_attachment.dart';
import '../files/file_ingest.dart';
import '../images/image_codec.dart' show supportedImageExtensions;
import '../images/image_ingest.dart';
import '../video/video_ingest.dart';

/// What a file attached to a Kapy AI question is, as Kapy AI reads it: a
/// picture it looks at, a video it reads as stills and speech, audio it
/// reads as speech, and any other file by its text, or by its name.
enum KapyAttachmentKind { picture, video, audio, file }

/// A file attached to a question: what it is and where its bytes are.
///
/// The bytes stay on the device that attached it, in [KapyAttachmentStore]
/// under [hash], stored as a note would store them (a picture already
/// compressed as the editor compresses one). The question's record, which
/// syncs, carries this description alone, so other devices name the file
/// and can't open it. [toNoteRef] is the note attachment it becomes once
/// its bytes are copied into the notes' store.
@immutable
class KapyAttachment {
  const KapyAttachment({
    required this.kind,
    required this.hash,
    required this.name,
    required this.mime,
    required this.bytes,
    this.width = 0,
    this.height = 0,
    this.durationMs = 0,
    this.thumbHash,
  });

  final KapyAttachmentKind kind;

  /// sha256 (lowercase hex) of the stored bytes: their address in
  /// [KapyAttachmentStore], and the hash they keep in the notes' store.
  final String hash;

  /// What it was called where it came from, made safe by [sanitizeFileName].
  /// A picture pasted or taken with the camera gets one made up for it.
  final String name;
  final String mime;

  /// Size of the stored bytes.
  final int bytes;

  /// A picture's or a video's size in pixels, and 0 for anything else.
  final int width;
  final int height;

  /// A video's length, or an audio file's where it could be read, else 0.
  final int durationMs;

  /// A picture's smaller preview, stored beside it, when it has one.
  final String? thumbHash;

  /// The most files one question takes.
  static const int perQuestion = 8;

  /// The longest name a record keeps.
  static const int nameMax = 120;

  Duration get duration => Duration(milliseconds: durationMs);

  /// The extension its bytes are stored under, with its dot: none for a
  /// picture, the container's for a video, the name's for anything else.
  String get storedExtension => switch (kind) {
    KapyAttachmentKind.picture => '',
    KapyAttachmentKind.video => switch (mime) {
      'video/quicktime' => '.mov',
      'video/x-m4v' => '.m4v',
      _ => '.mp4',
    },
    KapyAttachmentKind.audio ||
    KapyAttachmentKind.file => fileExtensionOf(name),
  };

  /// Every hash this keeps bytes under.
  Iterable<String> get hashes => [hash, ?thumbHash];

  /// The note attachment this is, at [offset] and sealed with [key]: a
  /// picture as a [NoteImageRef], a video as a [NoteVideoRef], and audio or
  /// any other file as a [NoteFileRef], as the editor makes each.
  NoteAttachmentRef toNoteRef({required Uint8List key, int offset = 0}) =>
      switch (kind) {
        KapyAttachmentKind.picture => NoteImageRef(
          offset: offset,
          hash: hash,
          key: key,
          mime: mime,
          bytes: bytes,
          width: width,
          height: height,
          thumbHash: thumbHash,
        ),
        KapyAttachmentKind.video => NoteVideoRef(
          offset: offset,
          hash: hash,
          key: key,
          mime: mime,
          bytes: bytes,
          width: width,
          height: height,
          durationMs: durationMs,
        ),
        KapyAttachmentKind.audio || KapyAttachmentKind.file => NoteFileRef(
          offset: offset,
          hash: hash,
          key: key,
          mime: mime,
          bytes: bytes,
          name: name,
        ),
      };

  KapyAttachment named(String name) => KapyAttachment(
    kind: kind,
    hash: hash,
    name: name,
    mime: mime,
    bytes: bytes,
    width: width,
    height: height,
    durationMs: durationMs,
    thumbHash: thumbHash,
  );

  Map<String, Object?> toJson() => {
    'k': kind.name,
    'h': hash,
    'n': name,
    'm': mime,
    'b': bytes,
    if (width > 0) 'w': width,
    if (height > 0) 'y': height,
    if (durationMs > 0) 'd': durationMs,
    't': ?thumbHash,
  };

  static final RegExp _hash = RegExp(r'^[0-9a-f]{64}$');

  /// Null for anything that isn't a whole description: a record from
  /// another device is read as untrusted, and its name made safe again.
  static KapyAttachment? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final kind = KapyAttachmentKind.values.asNameMap()[raw['k']];
    final hash = raw['h'];
    final name = raw['n'];
    final mime = raw['m'];
    final bytes = raw['b'];
    if (kind == null ||
        hash is! String ||
        !_hash.hasMatch(hash) ||
        name is! String ||
        name.isEmpty ||
        mime is! String ||
        mime.length > 128 ||
        bytes is! int ||
        bytes < 0) {
      return null;
    }
    int count(Object? value) => value is int && value > 0 ? value : 0;
    final thumb = raw['t'];
    return KapyAttachment(
      kind: kind,
      hash: hash,
      name: _clipName(sanitizeFileName(name)),
      mime: mime,
      bytes: bytes,
      width: count(raw['w']),
      height: count(raw['y']),
      durationMs: count(raw['d']),
      thumbHash: thumb is String && _hash.hasMatch(thumb) ? thumb : null,
    );
  }

  static List<KapyAttachment> listOf(Object? raw) => [
    for (final item in raw is List ? raw.take(perQuestion) : const [])
      ?KapyAttachment.fromJson(item),
  ];

  @override
  bool operator ==(Object other) =>
      other is KapyAttachment &&
      other.kind == kind &&
      other.hash == hash &&
      other.name == name &&
      other.mime == mime &&
      other.bytes == bytes &&
      other.width == width &&
      other.height == height &&
      other.durationMs == durationMs &&
      other.thumbHash == thumbHash;

  @override
  int get hashCode => Object.hash(
    kind,
    hash,
    name,
    mime,
    bytes,
    width,
    height,
    durationMs,
    thumbHash,
  );
}

/// [name] cut to [KapyAttachment.nameMax] characters, keeping its extension.
String _clipName(String name) {
  if (name.length <= KapyAttachment.nameMax) return name;
  final extension = fileExtensionOf(name);
  return '${name.substring(0, KapyAttachment.nameMax - extension.length).trimRight()}$extension';
}

/// Extensions read as audio: what the device's transcribers decode.
const Set<String> kapyAudioExtensions = {
  'm4a', 'mp3', 'wav', 'aac', 'aif', 'aiff', 'caf', 'flac', 'ogg', 'oga', //
  'opus', 'amr', 'm4b',
};

/// What a file named [name] of type [mime] is attached as. Pictures and
/// videos only in the formats a note takes as pictures and videos; anything
/// else of theirs is a file.
KapyAttachmentKind kapyAttachmentKindOf(String name, String? mime) {
  final extension = fileExtensionOf(name).replaceFirst('.', '');
  if (supportedImageExtensions.contains(extension)) {
    return KapyAttachmentKind.picture;
  }
  if (supportedVideoExtensions.contains(extension)) {
    return KapyAttachmentKind.video;
  }
  if (kapyAudioExtensions.contains(extension) ||
      (extension.isEmpty && (mime?.startsWith('audio/') ?? false))) {
    return KapyAttachmentKind.audio;
  }
  return KapyAttachmentKind.file;
}

/// What came of attaching some files: the ones attached, in order, and a
/// line for the person about the rest, or null when all went in.
class KapyAttachBatch {
  const KapyAttachBatch({this.attached = const [], this.refused});

  final List<KapyAttachment> attached;
  final String? refused;
}

/// Where the files attached to Kapy AI questions are kept: on this device
/// only, in `ai-attachments` in the app's support folder, never synced.
///
/// Each is stored the way a note stores it, so a picture is the one the
/// editor would keep, and a note made from a question takes the bytes as
/// they are. [sweep] deletes what no chat or composer still holds.
class KapyAttachmentStore {
  KapyAttachmentStore({
    BlobStore? blobs,
    VideoMetadataReader videoMetadata = readVideoMetadata,
  }) : blobs = blobs ?? BlobStore(folder: 'ai-attachments'),
       _videoMetadata = videoMetadata;

  final BlobStore blobs;
  final VideoMetadataReader _videoMetadata;

  /// The file holding [attachment]'s bytes, or null on a device that
  /// doesn't hold them.
  Future<File?> fileFor(KapyAttachment attachment) =>
      blobs.fileFor(attachment.hash);

  /// Attaches [files], at most [room] of them, each within [maxBytes].
  Future<KapyAttachBatch> addFiles(
    List<XFile> files, {
    required int maxBytes,
    int room = KapyAttachment.perQuestion,
  }) async {
    final attached = <KapyAttachment>[];
    final refusals = <String>[];
    for (final file in files.take(room < 0 ? 0 : room)) {
      final name = sanitizeFileName(displayNameOf(file));
      try {
        final one = await _add(file, name, maxBytes);
        switch (one) {
          case final KapyAttachment attachment:
            attached.add(attachment);
          case final String refusal:
            refusals.add(refusal);
        }
      } catch (error) {
        debugPrint('KapyNotes: Kapy AI could not attach: ${error.runtimeType}');
        refusals.add('“${_clipName(name)}” couldn’t be read.');
      }
    }
    final over = files.length - (room < 0 ? 0 : room);
    if (over > 0) {
      refusals.add(
        'A question takes up to ${KapyAttachment.perQuestion} files, so '
        '${over == 1 ? '1 was' : '$over were'} left out.',
      );
    }
    return KapyAttachBatch(
      attached: attached,
      refused: refusals.isEmpty ? null : refusals.take(2).join(' '),
    );
  }

  /// Attaches a picture from the clipboard, as [name].
  Future<KapyAttachBatch> addPicture(
    Uint8List bytes, {
    String name = 'Pasted picture.png',
    required int maxBytes,
  }) async {
    final picture = await _picture(bytes, mimeForFilename(name), name);
    return picture == null
        ? const KapyAttachBatch(refused: 'That picture couldn’t be read.')
        : KapyAttachBatch(attached: [picture]);
  }

  /// One file attached, or why it wasn't.
  Future<Object> _add(XFile file, String name, int maxBytes) async {
    final shown = '“${_clipName(name)}”';
    if (file.path.isNotEmpty && await FileSystemEntity.isDirectory(file.path)) {
      return '$shown is a folder. Zip it to attach it.';
    }
    final length = await file.length();
    if (length <= 0) return '$shown is empty.';
    if (length > maxFileSourceBytesFor(maxBytes)) {
      return '$shown is too big. Files can be up to '
          '${maxBytes ~/ (1024 * 1024)} MB.';
    }
    final mime = mimeForFile(file, name);
    switch (kapyAttachmentKindOf(name, file.mimeType)) {
      case KapyAttachmentKind.picture:
        final picture = await _picture(
          await file.readAsBytes(),
          file.mimeType ?? mimeForFilename(name),
          name,
        );
        if (picture != null) return picture;
      case KapyAttachmentKind.video:
        final batch = await ingestVideoFiles(
          [file],
          store: blobs,
          metadataReader: _videoMetadata,
          attachmentMaxBytes: maxBytes,
        );
        if (batch.videos.firstOrNull case final video?) {
          return KapyAttachment(
            kind: KapyAttachmentKind.video,
            hash: video.hash,
            name: _clipName(name),
            mime: video.mime,
            bytes: video.bytes,
            width: video.width,
            height: video.height,
            durationMs: video.durationMs,
          );
        }
      case KapyAttachmentKind.audio || KapyAttachmentKind.file:
        break;
    }
    // Anything that isn't a picture or a video this device reads as one is
    // attached as the file it is.
    final batch = await ingestFileAttachments(
      [file],
      store: blobs,
      attachmentMaxBytes: maxBytes,
    );
    final ref = batch.files.firstOrNull;
    if (ref == null) return '$shown couldn’t be read.';
    final audio =
        kapyAttachmentKindOf(name, file.mimeType) == KapyAttachmentKind.audio;
    return KapyAttachment(
      kind: audio ? KapyAttachmentKind.audio : KapyAttachmentKind.file,
      hash: ref.hash,
      name: _clipName(ref.name),
      mime: audio && !mime.startsWith('audio/') ? _audioMime(name) : ref.mime,
      bytes: ref.bytes,
      durationMs: audio ? await _audioLength(ref.hash, name) : 0,
    );
  }

  Future<KapyAttachment?> _picture(
    Uint8List bytes,
    String mime,
    String name,
  ) async {
    final result = await ingestImage(
      source: bytes,
      sourceMime: mime,
      store: blobs,
    );
    final ref = result.image?.ref;
    if (ref is! NoteImageRef) return null;
    return KapyAttachment(
      kind: KapyAttachmentKind.picture,
      hash: ref.hash,
      name: _clipName(sanitizeFileName(name)),
      mime: ref.mime,
      bytes: ref.bytes,
      width: ref.width,
      height: ref.height,
      thumbHash: ref.thumbHash,
    );
  }

  /// How long an audio file plays, where its container says: MPEG-4 audio
  /// and WAV. 0 for anything else.
  Future<int> _audioLength(String hash, String name) async {
    final file = await blobs.fileFor(hash);
    if (file == null) return 0;
    try {
      return switch (fileExtensionOf(name)) {
        '.m4a' ||
        '.m4b' ||
        '.aac' ||
        '.mp4' => mp4DurationMs(await file.readAsBytes()) ?? 0,
        '.wav' => wavDurationMs(await _head(file)) ?? 0,
        _ => 0,
      };
    } catch (_) {
      return 0;
    }
  }

  static Future<Uint8List> _head(File file) async {
    final open = await file.open();
    try {
      return await open.read(64 * 1024);
    } finally {
      await open.close();
    }
  }

  /// Deletes every stored file whose hash isn't in [live], leaving any
  /// written in the last few minutes.
  Future<void> sweep(Set<String> live) => blobs.sweep(live);
}

String _audioMime(String name) => switch (fileExtensionOf(name)) {
  '.mp3' => 'audio/mpeg',
  '.wav' => 'audio/wav',
  '.aac' => 'audio/aac',
  '.flac' => 'audio/flac',
  '.ogg' || '.oga' || '.opus' => 'audio/ogg',
  '.aif' || '.aiff' => 'audio/aiff',
  '.caf' => 'audio/x-caf',
  '.amr' => 'audio/amr',
  _ => 'audio/mp4',
};

/// A WAV file's length from its header in [bytes]: its data size over its
/// byte rate. Null when it isn't a RIFF WAVE header this can read.
int? wavDurationMs(Uint8List bytes) {
  if (bytes.length < 12) return null;
  final data = ByteData.sublistView(bytes);
  String tag(int at) => String.fromCharCodes(bytes.sublist(at, at + 4));
  if (tag(0) != 'RIFF' || tag(8) != 'WAVE') return null;
  int? rate;
  var at = 12;
  while (at + 8 <= bytes.length) {
    final id = tag(at);
    final size = data.getUint32(at + 4, Endian.little);
    if (id == 'fmt ' && at + 20 <= bytes.length) {
      rate = data.getUint32(at + 16, Endian.little);
    } else if (id == 'data') {
      if (rate == null || rate <= 0) return null;
      return size * 1000 ~/ rate;
    }
    at += 8 + size + (size.isOdd ? 1 : 0);
  }
  return null;
}

/// What a question with [count] files tells the model about them: that they
/// are the notes titled "Attached: …". Never their names, which are the
/// files' own words and go only where the notes, as data, go.
String kapyAttachedLine(int count) => count == 1
    ? 'With the file I attached (the note titled "Attached: …"):'
    : 'With the $count files I attached (the notes titled "Attached: …"):';

/// What a question asks when the person sent [count] files and no words.
String kapyAttachedAsk(int count) =>
    count == 1 ? 'What is this?' : 'What are these?';

/// The note attachment limit for this person: what a note made from a
/// question could hold.
int kapyAttachmentMaxBytes({required bool pro}) =>
    pro ? proAttachmentMaxBytes : freeAttachmentMaxBytes;
