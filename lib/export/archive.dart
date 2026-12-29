import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import '../data/note.dart';
import '../data/note_attachment.dart';
import '../data/note_format.dart';
import '../meetings/meeting_timeline.dart';
import '../sync/aead.dart' show randomKey;
import 'manifest.dart';
import 'markdown.dart';

/// Writes and reads the `.zip` an export is.
///
/// Both directions are pure functions over bytes so they can run in an
/// isolate — see `ExportService` — and so a test can round-trip an archive
/// without touching a disk or a plugin.

/// What a picture is called inside an archive: its content hash, plus an
/// extension so the file opens by double-clicking it.
String archiveImageName(NoteAttachmentRef ref) =>
    '${ref.hash}${extensionForImageMime(ref.mime)}';

/// What a recording is called inside an archive. `.m4a` so it plays when a
/// person double-clicks it, which is most of what an export is for.
String archiveVoiceName(NoteVoiceRef ref) =>
    '${ref.hash}${NoteVoiceRef.voiceExtension}';

String archiveVideoName(NoteVideoRef ref) => '${ref.hash}${ref.extension}';

/// A file keeps its own extension, so it opens from the unzipped folder.
String archiveAttachedFileName(NoteFileRef ref) =>
    '${ref.hash}${ref.extension}';

String extensionForImageMime(String mime) => switch (mime) {
  'image/png' => '.png',
  'image/jpeg' => '.jpg',
  'image/webp' => '.webp',
  'image/gif' => '.gif',
  'image/bmp' => '.bmp',
  'image/tiff' => '.tif',
  'image/heic' => '.heic',
  'image/heif' => '.heif',
  _ => '.bin',
};

/// Replaces each U+FFFC in rendered markdown with an ordinary markdown image
/// link, in order.
///
/// Positional rather than offset-based, and safely so: [images] is built from
/// the note's own ordered attachments, and rendering never reorders or removes
/// a placeholder. The result is a file that reads as an illustrated note in
/// any markdown editor, which is the whole point of exporting as markdown.
///
/// A placeholder with no picture behind it — an image this device never
/// downloaded — is dropped rather than written out. U+FFFC must never reach
/// the file: it is invisible in every editor, so it would read as a stray
/// character nobody can see, delete, or explain.
String withImageLinks(String markdown, List<Object?> images) {
  if (!markdown.contains(NoteAttachmentRef.placeholder)) return markdown;
  final buffer = StringBuffer();
  var next = 0;
  for (var i = 0; i < markdown.length; i++) {
    if (markdown.codeUnitAt(i) == 0xFFFC) {
      if (next < images.length) {
        // Null holds the place of an attachment whose bytes are not on this
        // device, so every later placeholder still gets its own link.
        final attachment = images[next++];
        if (attachment == null) continue;
        // What stands in the place of something with no file of its own,
        // a meeting's words, is written as it is.
        if (attachment is String) {
          buffer.write(attachment);
          continue;
        }
        attachment as ExportedAttachment;
        // Moving media is a plain link, not an image link: `![]()` on audio or
        // video renders as a broken picture in ordinary markdown editors.
        buffer.write(
          attachment.isVoice
              ? '[${voiceLinkLabel(attachment)}](../${attachment.path})'
              : attachment.isFile
              ? '[${fileLinkLabel(attachment)}](../${attachment.path})'
              : attachment.isVideo
              ? '[${videoLinkLabel(attachment)}](../${attachment.path})'
              : '![](../${attachment.path})',
        );
      }
      continue;
    }
    buffer.writeCharCode(markdown.codeUnitAt(i));
  }
  return buffer.toString();
}

/// What a recording's link says. The summary's title when there is one, so an
/// exported note reads as prose rather than as a row of identical links.
String voiceLinkLabel(ExportedAttachment attachment) {
  final title = attachment.summary?['title'];
  final duration = Duration(milliseconds: attachment.durationMs ?? 0);
  final seconds = duration.inSeconds;
  final stamp = '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
  if (title is String && title.trim().isNotEmpty) {
    return '${title.trim()} $stamp';
  }
  return 'Voice note $stamp';
}

/// A file's link says its name. Brackets are swapped for parentheses, since
/// the reader finds the link by its closing bracket.
String fileLinkLabel(ExportedAttachment attachment) =>
    (attachment.name ?? 'File').replaceAll('[', '(').replaceAll(']', ')');

String videoLinkLabel(ExportedAttachment attachment) {
  final duration = Duration(milliseconds: attachment.durationMs ?? 0);
  final seconds = duration.inSeconds;
  final stamp = '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
  return 'Video $stamp';
}

/// The inverse: turns image links back into the placeholder the note stores.
///
/// Recognises exactly what [withImageLinks] writes, and nothing else. A
/// markdown image somebody added by hand in another editor stays as text —
/// there are no bytes in the archive behind it, so inventing an attachment for
/// it would produce a note pointing at a picture that does not exist.
({String markdown, List<String> paths}) withoutImageLinks(String markdown) {
  final paths = <String>[];
  // Both shapes this writes: an image link, and a recording's titled link.
  // Anything else a person typed by hand stays as text, because there are no
  // bytes in the archive behind it.
  final pattern = RegExp(
    r'!\[\]\(\.\./(images/[^)\s]+)\)'
    r'|\[[^\]]*\]\(\.\./(attachments/[^)\s]+)\)',
  );
  final replaced = markdown.replaceAllMapped(pattern, (match) {
    paths.add(match.group(1) ?? match.group(2)!);
    return NoteAttachmentRef.placeholder;
  });
  return (markdown: replaced, paths: paths);
}

/// Builds the archive for [notes].
///
/// Every note contributes a markdown file under `notes/` and an entry in the
/// manifest. Tombstones are not written: they are sync bookkeeping.
///
/// [imageBytes] maps a content hash to the picture behind it, for every image
/// any note in [notes] holds. Bytes are passed in rather than read here so
/// this stays a pure function over data, testable without a disk — and so the
/// reading, which is I/O, happens before the isolate hop rather than inside
/// it. A hash with no entry is simply left out: the note still exports, and
/// its markdown says an image was there.
Uint8List buildExportArchive({
  required List<Note> notes,
  required String appVersion,
  required DateTime exportedAt,
  Map<String, Uint8List> imageBytes = const {},
}) {
  final archive = Archive();
  final entries = <ExportedNote>[];
  final taken = <String>{};
  final modified = exportedAt.millisecondsSinceEpoch ~/ 1000;

  final files = <ArchiveFile>[];
  // The same picture in four notes is written once.
  final imagePaths = <String>{};

  for (final note in notes) {
    // `Note.title` reports a placeholder for a note with nothing to take a
    // title from. That is a label for a sidebar, not a file name — two of them
    // would only be told apart by a counter — so those fall back to the id.
    final title = note.title == Note.untitled ? '' : note.title;
    final name = archiveFileName(title, note.id, taken);
    final path = '$exportNotesDirectory/$name';

    final (:markdown, attachments: images) = exportNoteMarkdown(
      note,
      imageBytes,
    );

    files.add(ArchiveFile.string(path, markdown)..lastModTime = modified);
    for (final image in images) {
      final bytes = imageBytes[image.hash];
      if (bytes == null || imagePaths.contains(image.path)) continue;
      imagePaths.add(image.path);
      files.add(ArchiveFile.bytes(image.path, bytes)..lastModTime = modified);
    }
    entries.add(
      ExportedNote(
        id: note.id,
        path: path,
        updatedAt: note.updatedAt,
        createdAt: note.createdAt.millisecondsSinceEpoch,
        archivedAt: note.archivedAt,
        hiddenAt: note.hiddenAt,
        bodyHash: bodyHashOf(markdown),
        formats: note.formats,
        images: images,
      ),
    );
  }

  final manifest = ExportManifest(
    appVersion: appVersion,
    exportedAt: exportedAt,
    notes: entries,
    // Files are what an older build could not read, so an archive with none
    // stays at the schema before them, and a build from before files can
    // still restore it.
    schema: entries.any((note) => note.images.any((image) => image.isFile))
        ? exportSchemaVersion
        : exportSchemaVersion - 1,
  );
  // The manifest goes in first so a reader can know what it is holding before
  // it walks the rest. It does not rescue a truncated archive — a zip is
  // indexed from its tail, so one that stops early has no readable entries at
  // all — but the partial losses that *are* recoverable, a note whose file is
  // missing or unreadable, are reported per note rather than costing the run.
  archive.add(
    ArchiveFile.string(exportManifestPath, manifest.encode())
      ..lastModTime = modified,
  );
  for (final file in files) {
    archive.add(file);
  }

  return ZipEncoder().encodeBytes(archive);
}

/// What [note] writes into an export: its markdown, with each placeholder
/// turned into a link, and the attachments those links point at, with the
/// paths they have in the archive. Only what [imageBytes] holds is linked.
({String markdown, List<ExportedAttachment> attachments}) exportNoteMarkdown(
  Note note,
  Map<String, Uint8List> imageBytes,
) {
  // Images are woven in after the markdown is rendered, so nothing here has
  // to think about how a placeholder interacts with formatting offsets: at
  // this point the ranges have already been turned into characters.
  final images = <ExportedAttachment>[];
  // One entry per placeholder, in order, with a gap where nothing could be
  // written; [images] is the same list without the gaps.
  final linked = <Object?>[];
  for (final ref in note.attachments) {
    final before = images.length;
    // A meeting's sound never leaves the computer that recorded it; what it
    // came to and its words are in the note, and go in as text.
    if (ref is NoteMeetingRef) {
      linked.add(meetingMarkdown(ref));
      continue;
    }
    // Only what this device actually holds the bytes for. A placeholder with
    // nothing behind it is dropped rather than written out.
    if (!imageBytes.containsKey(ref.hash)) {
      linked.add(null);
      continue;
    }
    if (ref is NoteFileRef) {
      images.add(
        ExportedAttachment(
          kind: 'file',
          hash: ref.hash,
          path: '$exportAttachmentsDirectory/${archiveAttachedFileName(ref)}',
          mime: ref.mime,
          name: ref.name,
          bytes: ref.bytes,
        ),
      );
    } else if (ref is NoteImageRef) {
      images.add(
        ExportedAttachment(
          hash: ref.hash,
          path: '$exportImagesDirectory/${archiveImageName(ref)}',
          mime: ref.mime,
          width: ref.width,
          height: ref.height,
          widthFactor: ref.widthFactor,
        ),
      );
    } else if (ref is NoteVoiceRef) {
      images.add(
        ExportedAttachment(
          kind: 'voice',
          hash: ref.hash,
          path: '$exportAttachmentsDirectory/${archiveVoiceName(ref)}',
          mime: ref.mime,
          durationMs: ref.durationMs,
          // The words go in the manifest, so a re-import restores a
          // transcript that was paid for rather than transcribing it again.
          transcript: ref.transcript?.toJson(),
          summary: ref.summary?.toJson(),
        ),
      );
    } else if (ref is NoteVideoRef) {
      images.add(
        ExportedAttachment(
          kind: 'video',
          hash: ref.hash,
          path: '$exportAttachmentsDirectory/${archiveVideoName(ref)}',
          mime: ref.mime,
          width: ref.width,
          height: ref.height,
          widthFactor: ref.widthFactor,
          durationMs: ref.durationMs,
        ),
      );
    }
    linked.add(images.length > before ? images.last : null);
  }
  final markdown = withImageLinks(
    renderNoteMarkdown(note.body, note.formats),
    linked,
  );
  return (markdown: markdown, attachments: images);
}

/// [note] on its own, exactly as the archive writes it: a lone `.md`, or,
/// when it links to pictures or files, a `.zip` of the `.md` under `notes/`
/// with those files where the archive keeps them, so every link still opens.
({Uint8List bytes, bool zipped}) buildNoteMarkdownExport(
  Note note, {
  required String name,
  required DateTime exportedAt,
  Map<String, Uint8List> imageBytes = const {},
}) {
  final (:markdown, :attachments) = exportNoteMarkdown(note, imageBytes);
  if (attachments.isEmpty) {
    return (bytes: Uint8List.fromList(utf8.encode(markdown)), zipped: false);
  }
  final modified = exportedAt.millisecondsSinceEpoch ~/ 1000;
  final archive = Archive()
    ..add(
      ArchiveFile.string('$exportNotesDirectory/$name.md', markdown)
        ..lastModTime = modified,
    );
  final written = <String>{};
  for (final attachment in attachments) {
    if (!written.add(attachment.path)) continue;
    archive.add(
      ArchiveFile.bytes(attachment.path, imageBytes[attachment.hash]!)
        ..lastModTime = modified,
    );
  }
  return (bytes: ZipEncoder().encodeBytes(archive), zipped: true);
}

/// Builds an archive from `Note.toJson()` maps.
///
/// The isolate hop wants plain JSON on the wire, and this keeps the decision
/// about what is cheap to send in one place rather than in the caller.
Uint8List buildExportArchiveFromJson({
  required List<Object?> notes,
  required String appVersion,
  required DateTime exportedAt,
  Map<String, Uint8List> imageBytes = const {},
}) => buildExportArchive(
  notes: notes.map(Note.fromJson).whereType<Note>().toList(growable: false),
  appVersion: appVersion,
  exportedAt: exportedAt,
  imageBytes: imageBytes,
);

/// Why an archive could not be opened.
enum ArchiveFault {
  /// Not a zip, or one that stops in the middle. Both are ordinary for a file
  /// that lives in a sync folder.
  unreadable,

  /// A zip, but not one of ours.
  noManifest,

  /// Ours, from a version that knows something this one does not.
  futureSchema,
}

class ArchiveContents {
  const ArchiveContents({
    required this.manifest,
    required this.markdown,
    this.images = const {},
    this.problems = const [],
  }) : fault = null,
       schema = null;

  const ArchiveContents.failed(
    this.fault, {
    this.schema,
    this.problems = const [],
  }) : manifest = null,
       markdown = const {},
       images = const {};

  final ExportManifest? manifest;

  /// Archive path to the markdown found there.
  final Map<String, String> markdown;

  /// Archive path to the picture found there.
  final Map<String, Uint8List> images;

  /// What was wrong but survivable, in words meant for the person importing.
  final List<String> problems;

  final ArchiveFault? fault;

  /// The schema an archive from the future claims, so the message can say it.
  final int? schema;

  bool get isReadable => manifest != null;
}

ArchiveContents readExportArchive(Uint8List bytes) {
  final Archive archive;
  try {
    archive = ZipDecoder().decodeBytes(bytes);
  } catch (_) {
    // Anything the decoder throws — a bad signature, a truncated central
    // directory, a range error off the end of the buffer — means the same
    // thing to the user, and none of it should reach them as a stack trace.
    return const ArchiveContents.failed(ArchiveFault.unreadable);
  }

  if (archive.files.isEmpty) {
    // A zero-length file decodes to nothing at all rather than throwing, and
    // an empty archive is not something to report as missing a manifest.
    return const ArchiveContents.failed(ArchiveFault.unreadable);
  }

  final problems = <String>[];
  final markdown = <String, String>{};
  final images = <String, Uint8List>{};
  String? manifestJson;
  var unsafe = 0;

  for (final file in archive.files) {
    if (!file.isFile) continue;
    final name = file.name;
    if (!isSafeArchivePath(name)) {
      // Zip-slip. Refused at the door rather than on the way to disk.
      unsafe++;
      continue;
    }

    final data = file.readBytes();
    if (data == null) continue;

    // Pictures are read as bytes and never decoded as text, which is the
    // whole reason this branch comes first.
    if (name.startsWith('$exportImagesDirectory/') ||
        name.startsWith('$exportAttachmentsDirectory/')) {
      images[name] = Uint8List.fromList(data);
      continue;
    }

    final String text;
    try {
      text = utf8.decode(data);
    } on FormatException {
      problems.add('$name is not text and was skipped.');
      continue;
    }

    if (name == exportManifestPath) {
      manifestJson = text;
    } else if (name.startsWith('$exportNotesDirectory/')) {
      markdown[name] = text;
    }
  }

  if (unsafe > 0) {
    problems.add(
      '$unsafe ${unsafe == 1 ? 'entry' : 'entries'} had an unsafe path and '
      'were ignored.',
    );
  }

  if (manifestJson == null) {
    return ArchiveContents.failed(ArchiveFault.noManifest, problems: problems);
  }

  final result = readExportManifest(manifestJson);
  if (result.manifest == null) {
    return ArchiveContents.failed(
      result.fault == ManifestFault.futureSchema
          ? ArchiveFault.futureSchema
          : ArchiveFault.unreadable,
      schema: result.schema,
      problems: problems,
    );
  }
  if (result.skipped > 0) {
    problems.add(
      '${result.skipped} ${result.skipped == 1 ? 'note was' : 'notes were'} '
      'listed in a way this version could not read.',
    );
  }

  final listed = {for (final note in result.manifest!.notes) note.path};
  final stray = markdown.keys.where((path) => !listed.contains(path)).length;
  if (stray > 0) {
    problems.add(
      '$stray markdown ${stray == 1 ? 'file was' : 'files were'} not listed in '
      'the manifest and were skipped.',
    );
  }

  return ArchiveContents(
    manifest: result.manifest,
    markdown: markdown,
    images: images,
    problems: problems,
  );
}

/// Reads an archive from bytes that arrived as a plain list, for the isolate.
ArchiveContents readExportArchiveFromBytes(List<int> bytes) =>
    readExportArchive(Uint8List.fromList(bytes));

/// The note [entry] describes, or null if its markdown is missing.
///
/// The manifest is authoritative while it still matches the file. Once the
/// hash disagrees, somebody has edited the markdown by hand and their edit is
/// the newer intent, so the ranges are re-read from the text instead.
({Note note, bool handEdited})? noteFromArchive(
  ExportedNote entry,
  Map<String, String> markdown, {
  Set<String> availableImages = const {},
}) {
  final source = markdown[entry.path];
  if (source == null) return null;

  final handEdited = bodyHashOf(source) != entry.bodyHash;

  // Image links become placeholders again *before* parsing, so the format
  // ranges recorded against the original body still line up: one link becomes
  // exactly the one character it was rendered from.
  final stripped = withoutImageLinks(source);
  final parsed = parseNoteMarkdown(stripped.markdown);
  final formats = handEdited ? parsed.formats : entry.formats;

  // Paired by archive path, not by position: a link the reader could not find
  // bytes for drops out, and the placeholder it left behind is cleaned up by
  // the same rule that governs every other orphan.
  final byPath = {for (final image in entry.images) image.path: image};
  final attachments = <NoteAttachmentRef>[];
  var anchor = 0;
  for (final path in stripped.paths) {
    anchor = parsed.body.indexOf(NoteAttachmentRef.placeholder, anchor);
    if (anchor < 0) break;
    final image = byPath[path];
    if (image != null && availableImages.contains(path)) {
      // A fresh key in both branches. The archive carried none, and this
      // device is the only place this copy has ever lived.
      if (image.isFile) {
        attachments.add(
          NoteFileRef(
            offset: anchor,
            hash: image.hash,
            key: randomKey(),
            mime: image.mime,
            bytes: image.bytes ?? 0,
            name: image.name ?? 'File',
          ),
        );
      } else if (image.isVoice) {
        attachments.add(
          NoteVoiceRef(
            offset: anchor,
            hash: image.hash,
            key: randomKey(),
            mime: image.mime,
            bytes: 0,
            durationMs: image.durationMs ?? 1,
            transcript: VoiceTranscript.fromJson(image.transcript),
            summary: VoiceSummary.fromJson(image.summary),
          ),
        );
      } else if (image.isVideo) {
        attachments.add(
          NoteVideoRef(
            offset: anchor,
            hash: image.hash,
            key: randomKey(),
            mime: image.mime,
            bytes: 0,
            width: image.width ?? 1,
            height: image.height ?? 1,
            durationMs: image.durationMs ?? 1,
            widthFactor: image.widthFactor ?? 1,
          ),
        );
      } else {
        attachments.add(
          NoteImageRef(
            offset: anchor,
            hash: image.hash,
            key: randomKey(),
            mime: image.mime,
            width: image.width ?? 1,
            height: image.height ?? 1,
            bytes: 0,
            widthFactor: image.widthFactor ?? 1,
          ),
        );
      }
    }
    anchor++;
  }

  final body = parsed.body;
  return (
    note: Note(
      id: entry.id,
      body: body,
      formats: normalizeNoteFormats(formats, body.length),
      attachments: normalizeNoteAttachments(attachments, body),
      createdAt: DateTime.fromMillisecondsSinceEpoch(entry.createdAt),
      updatedAt: entry.updatedAt,
      archivedAt: entry.archivedAt,
      hiddenAt: entry.hiddenAt,
    ),
    handEdited: handEdited,
  );
}
