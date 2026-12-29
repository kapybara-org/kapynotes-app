import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:image/image.dart' as img;
import 'package:printing/printing.dart';

import '../data/blob_store.dart';
import '../data/note.dart';
import '../data/note_attachment.dart';
import '../data/note_drawing.dart';
import '../data/notes_store.dart';
import '../mcp/mcp_library.dart';
import '../speech/transcriber.dart';
import '../ui/draw/drawing_geometry.dart';
import '../ui/draw/drawing_painter.dart';
import 'answer_engine.dart';
import 'answer_handles.dart';
import 'file_words.dart';
import 'kapy_ai.dart';
import 'media_native.dart';
import 'retrieval.dart';

/// How much of a note's pictures, videos and files one question reads.
/// Kapy AI Cloud's contract holds the same numbers.
abstract final class NoteMediaCaps {
  static const int pictures = 8;
  static const int picturesPerNote = 4;
  static const int pictureSide = 1024;
  static const int stillSide = 768;
  static const int pictureBytes = 250 * 1024;
  static const int videos = 2;
  static const int stillsPerVideo = 4;
  static const Duration heard = Duration(minutes: 10);
  static const int videoChars = 6000;
  static const int files = 4;
  static const int fileChars = 8000;
  static const int pdfPages = 2;
  static const int leftOut = 6;

  /// The largest picture or file read at all: anything bigger is left out
  /// rather than loaded whole into memory.
  static const int readBytes = 32 * 1024 * 1024;
}

/// Renders a PDF's first [pages] pages as PNGs.
typedef PdfPager = Future<List<Uint8List>> Function(Uint8List pdf, int pages);

/// What a question reads of its notes beyond their typed words.
class GatheredMedia {
  const GatheredMedia({
    required this.notes,
    required this.images,
    required this.leftOut,
    required this.read,
  });

  /// The notes, each with its videos' spoken words and its files' text
  /// added, within the budget.
  final List<ReadNote> notes;
  final List<AnswerImage> images;
  final List<String> leftOut;

  /// What was looked at, by note id.
  final Map<String, KapyMediaRead> read;
}

/// Reads the pictures, drawings, videos and files of the notes a question
/// reads, within [NoteMediaCaps], for a model that can see pictures or one
/// that reads words alone.
///
/// Words are made once per attachment and kept on this device by its hash
/// (a video's sound written out, a file's text), never synced: each device
/// makes its own. Only notes that already passed [readableNotes] come here,
/// so a hidden note's pictures never do.
class NoteMediaReader {
  NoteMediaReader({
    required BlobStore blobs,
    required MediaNative native,
    required Future<Directory> Function() cache,
    Transcriber? Function()? transcriber,
    Transcriber? Function()? cloudAudio,
    BlobStore? attachments,
    PdfPager? pdfPages,
  }) : _blobs = blobs,
       _native = native,
       _cache = cache,
       _transcriber = transcriber ?? (() => null),
       _cloudAudio = cloudAudio ?? (() => null),
       _attachments = attachments,
       _pdfPages = pdfPages ?? _rasterPdf;

  final BlobStore _blobs;
  final MediaNative _native;
  final Future<Directory> Function() _cache;

  /// This device's own transcriber, for the words in a video or an audio
  /// file.
  final Transcriber? Function() _transcriber;

  /// The person's online speech to text, only while Settings has it on, for
  /// an attached audio file: it counts toward that month's minutes.
  final Transcriber? Function() _cloudAudio;

  /// Where the files attached to questions are kept.
  final BlobStore? _attachments;
  final PdfPager _pdfPages;

  /// The words kept for each attachment, by hash, for retrieval to score.
  final Map<String, String> _words = {};
  Future<void>? _warmed;

  /// Loads the words this device has already made, once.
  Future<void> warm() => _warmed ??= _warm();

  /// Lets go of every word kept, in memory and, through whoever removes the
  /// cache folder, on disk.
  void forget() {
    _words.clear();
    _warmed = null;
  }

  /// Lets go of the words made from [hashes], in memory and on disk: the
  /// files attached to a chat that was deleted.
  Future<void> forgetWords(Iterable<String> hashes) async {
    final gone = hashes.toSet();
    if (gone.isEmpty) return;
    _words.removeWhere((hash, _) => gone.contains(hash));
    try {
      final dir = await _cache();
      for (final hash in gone) {
        final file = File('${dir.path}/$hash$_kept');
        if (await file.exists()) await file.delete();
      }
    } catch (error) {
      debugPrint(
        'KapyNotes: Kapy AI could not forget its words: ${error.runtimeType}',
      );
    }
  }

  Future<void> _warm() async {
    try {
      final dir = await _cache();
      if (!await dir.exists()) return;
      await for (final entry in dir.list()) {
        final name = entry.uri.pathSegments.last;
        if (entry is! File || !name.endsWith(_kept)) continue;
        _words[name.substring(0, name.length - _kept.length)] = await entry
            .readAsString();
      }
    } catch (error) {
      debugPrint(
        'KapyNotes: Kapy AI could not read its words: ${error.runtimeType}',
      );
    }
  }

  static const String _kept = '.words';

  /// What retrieval scores [note] by beyond its own text: the words for
  /// each kind of thing it holds ("photo", "video", "pdf"), and the words
  /// made from its videos and files.
  String wordsFor(Note note) {
    final out = <String>{};
    if (note.isDrawing) out.add(_kindWords[KapyMediaKind.drawing]!);
    for (final ref in note.attachments) {
      switch (ref) {
        case NoteImageRef():
          out.add(_kindWords[KapyMediaKind.picture]!);
        case NoteVideoRef():
          out
            ..add(_kindWords[KapyMediaKind.video]!)
            ..add(_words[ref.hash] ?? '');
        case NoteFileRef():
          out
            ..add(_kindWords[KapyMediaKind.file]!)
            ..add('${ref.name} ${ref.extension.replaceFirst('.', '')}')
            ..add(_words[ref.hash] ?? '');
        case NoteVoiceRef() || NoteMeetingRef() || NoteUnknownRef():
          break;
      }
    }
    return out.join('\n');
  }

  static const Map<KapyMediaKind, String> _kindWords = {
    KapyMediaKind.picture:
        'picture pictures photo photos image images screenshot screenshots',
    KapyMediaKind.drawing: 'drawing drawings sketch sketches doodle',
    KapyMediaKind.video: 'video videos clip clips',
    KapyMediaKind.file: 'file files document documents attachment',
  };

  /// [notes], best first, with what they hold beyond typed words: their
  /// pictures when [pictures], else a line saying they weren't read. The
  /// notes in [wordsOnly] go as their typed words alone.
  ///
  /// The files [attached] to the question come first, each as a note of its
  /// own titled [attachedTitle], read as a note's would be: a picture looked
  /// at, a video's stills and speech, an audio file's speech, a document's
  /// text, and anything else by its name and type. Never a video or a sound
  /// itself.
  ///
  /// With [handles], for a rich answer, each of those files is marked with
  /// its handle, `[Picture m1 "name"]`, and each note's own pictures, videos,
  /// recordings, files and drawing where they sit ([AnswerHandles.marked]),
  /// so the answer can show them.
  Future<GatheredMedia> gather({
    required List<ReadNote> notes,
    required NotesStore store,
    required RetrievalBudget budget,
    required bool pictures,
    Set<String> wordsOnly = const {},
    List<KapyAttachment> attached = const [],
    DateTime? attachedAt,
    AnswerHandles? handles,
  }) async {
    final byId = {for (final note in store.allNotes) note.id: note};
    final images = <AnswerImage>[];
    final read = <String, KapyMediaRead>{};
    final out = <ReadNote>[];
    var room =
        budget.chars -
        notes.fold<int>(0, (sum, note) => sum + note.text.length);
    var videos = 0, files = 0;
    var over = 0, missing = 0, unwritten = 0, unheard = 0, unread = 0;
    var crowded = 0, videosOver = 0, filesOver = 0;
    var unseen = false, unheardAudio = 0, cramped = 0;

    for (final file in attached) {
      final index = out.length;
      int free(int wanted) {
        if (!pictures) {
          unseen = true;
          return 0;
        }
        final room = min(wanted, NoteMediaCaps.pictures - images.length);
        over += wanted - room;
        return room;
      }

      void show(Uint8List jpeg, KapyMediaKind kind) {
        images.add(AnswerImage(note: index, kind: kind, jpeg: jpeg));
      }

      final words = StringBuffer();
      final stored = await _attachments?.fileFor(file.hash);
      final name = file.name.replaceAll('"', "'");
      String label(String kind, [String more = '']) => handles == null
          ? '[$kind "$name"$more]'
          : handles.mark(
              AnswerMedia.attached(
                AnswerMediaKind.ofAttached(file.kind),
                hash: file.hash,
                name: file.name,
              ),
              more: more,
            );
      switch (file.kind) {
        case KapyAttachmentKind.picture:
          words.write(label('Picture'));
          if (stored == null) {
            missing++;
          } else if (free(1) == 1) {
            final jpeg = file.bytes > NoteMediaCaps.readBytes
                ? null
                : await shrinkPicture(
                    await stored.readAsBytes(),
                    NoteMediaCaps.pictureSide,
                  );
            if (jpeg == null) {
              unread++;
            } else {
              show(jpeg, KapyMediaKind.picture);
            }
          }
        case KapyAttachmentKind.video:
          words.write(label('Video'));
          if (stored == null) {
            missing++;
          } else if (videos >= NoteMediaCaps.videos) {
            videosOver++;
          } else {
            videos++;
            final heard = await _heard(file.hash, stored);
            if (heard == null) {
              unheard++;
            } else if (heard.isNotEmpty) {
              words
                ..clear()
                ..write('${label('Video', ", what's said")}\n$heard');
            }
            final fractions = file.durationMs > 0 && file.durationMs < 10000
                ? const [0.25, 0.75]
                : const [0.10, 0.35, 0.60, 0.85];
            final taken = free(fractions.length);
            if (taken > 0) {
              for (final still in await _native.videoFrames(
                stored.path,
                fractions.sublist(0, taken),
                NoteMediaCaps.stillSide,
              )) {
                final jpeg = still.length <= NoteMediaCaps.pictureBytes
                    ? still
                    : await shrinkPicture(still, NoteMediaCaps.stillSide);
                if (jpeg != null) show(jpeg, KapyMediaKind.video);
              }
            }
          }
        case KapyAttachmentKind.audio:
          words.write(label('Audio'));
          if (stored == null) {
            missing++;
          } else {
            final heard = await _heardAudio(file, stored);
            if (heard == null) {
              unheardAudio++;
            } else if (heard.isNotEmpty) {
              words
                ..clear()
                ..write('${label('Audio', ", what's said")}\n$heard');
            }
          }
        case KapyAttachmentKind.file:
          final extension = fileExtensionOf(file.name).replaceFirst('.', '');
          final text = stored == null || files >= NoteMediaCaps.files
              ? null
              : await _fileText(file.hash, stored, extension);
          words.write(
            text == null
                ? label('File', ', ${file.mime}')
                : '${label('File')}\n$text',
          );
          if (stored == null) {
            missing++;
          } else if (files >= NoteMediaCaps.files) {
            filesOver++;
          } else {
            files++;
            if (text == null) {
              final pages = extension == 'pdf'
                  ? await _pages(stored)
                  : const <Uint8List>[];
              if (pages.isEmpty) unread++;
              final taken = free(pages.length);
              for (final page in pages.take(taken)) {
                final jpeg = await shrinkPicture(page, NoteMediaCaps.stillSide);
                if (jpeg != null) show(jpeg, KapyMediaKind.file);
              }
            }
          }
      }
      var text = words.toString();
      final fits = max(0, min(room, budget.charsPerNote));
      if (fits < text.length) {
        cramped++;
        text = text.substring(0, fits);
      }
      room -= text.length;
      out.add(
        ReadNote(
          id: '',
          title: attachedTitle(file.name),
          text: text,
          edited: attachedAt ?? DateTime.now(),
        ),
      );
    }

    for (final readNote in notes) {
      final note = readNote.id.isEmpty ? null : byId[readNote.id];
      if (note == null || wordsOnly.contains(note.id)) {
        out.add(readNote);
        continue;
      }
      final index = out.length;
      var here = 0, drawn = 0, shown = 0, played = 0;
      final named = <String>[];
      final words = StringBuffer();

      /// How many of [wanted] pictures this note may still send, counting
      /// the rest as left out.
      int free(int wanted) {
        if (!pictures) {
          unseen = true;
          return 0;
        }
        final room = min(
          wanted,
          min(
            NoteMediaCaps.pictures - images.length,
            NoteMediaCaps.picturesPerNote - here,
          ),
        );
        over += wanted - room;
        return room;
      }

      void show(Uint8List jpeg, KapyMediaKind kind) {
        images.add(AnswerImage(note: index, kind: kind, jpeg: jpeg));
        here++;
      }

      final drawing = note.drawing;
      if (drawing != null && !drawing.isEmpty && free(1) == 1) {
        final jpeg = await drawingPicture(drawing.elements);
        if (jpeg == null) {
          unread++;
        } else {
          show(jpeg, KapyMediaKind.drawing);
          drawn++;
        }
      }

      for (final ref in note.attachments) {
        switch (ref) {
          case NoteImageRef():
            final bytes = ref.src != null || ref.isPreparing
                ? null
                : await _blobs.read(ref.hash);
            if (bytes == null) {
              missing++;
            } else if (free(1) == 1) {
              final jpeg = await shrinkPicture(
                bytes,
                NoteMediaCaps.pictureSide,
              );
              if (jpeg == null) {
                unread++;
              } else {
                show(jpeg, KapyMediaKind.picture);
                shown++;
              }
            }
          case NoteVoiceRef():
            if (ref.transcript == null && ref.summary == null) unwritten++;
          case NoteVideoRef():
            if (videos >= NoteMediaCaps.videos) {
              videosOver++;
              continue;
            }
            final file = await _blobs.fileFor(ref.hash);
            if (file == null) {
              missing++;
              continue;
            }
            videos++;
            played++;
            final heard = await _heard(ref.hash, file);
            if (heard == null) {
              unheard++;
            } else if (heard.isNotEmpty) {
              words.write("\n\n[Video, what's said]\n$heard");
            }
            final fractions = ref.durationMs < 10000
                ? const [0.25, 0.75]
                : const [0.10, 0.35, 0.60, 0.85];
            final taken = free(fractions.length);
            if (taken == 0) continue;
            for (final still in await _native.videoFrames(
              file.path,
              fractions.sublist(0, taken),
              NoteMediaCaps.stillSide,
            )) {
              final jpeg = still.length <= NoteMediaCaps.pictureBytes
                  ? still
                  : await shrinkPicture(still, NoteMediaCaps.stillSide);
              if (jpeg != null) show(jpeg, KapyMediaKind.video);
            }
          case NoteFileRef():
            if (files >= NoteMediaCaps.files) {
              filesOver++;
              continue;
            }
            files++;
            named.add(KapyMediaRead.fileKey(ref.hash));
            words.write('\n\n[File "${ref.name}"]');
            final file = await _blobs.fileFor(ref.hash);
            if (file == null) {
              missing++;
              continue;
            }
            final extension = ref.extension.replaceFirst('.', '');
            if (ref.mime.startsWith('image/')) {
              if (free(1) == 0) continue;
              final jpeg = await file.length() > NoteMediaCaps.readBytes
                  ? null
                  : await shrinkPicture(
                      await file.readAsBytes(),
                      NoteMediaCaps.pictureSide,
                    );
              if (jpeg == null) {
                unread++;
              } else {
                show(jpeg, KapyMediaKind.file);
              }
              continue;
            }
            final text = await _fileText(ref.hash, file, extension);
            if (text != null) {
              words.write('\n$text');
            } else if (extension != 'pdf') {
              unread++;
            } else {
              final pages = await _pages(file);
              if (pages.isEmpty) {
                unread++;
                continue;
              }
              final taken = free(pages.length);
              for (final page in pages.take(taken)) {
                final jpeg = await shrinkPicture(page, NoteMediaCaps.stillSide);
                if (jpeg != null) show(jpeg, KapyMediaKind.file);
              }
            }
          case NoteMeetingRef() || NoteUnknownRef():
            break;
        }
      }

      var text = handles == null
          ? readNote.text
          : handles.marked(
              note,
              readNote.text,
              most: min(
                budget.charsPerNote,
                readNote.text.length + max(0, room),
              ),
            );
      room -= text.length - readNote.text.length;
      if (words.isNotEmpty) {
        final more = words.toString();
        final fits = max(0, min(room, budget.charsPerNote - text.length));
        if (fits < more.length) crowded++;
        final added = more.length <= fits ? more : more.substring(0, fits);
        text += added;
        room -= added.length;
      }
      out.add(
        ReadNote(
          id: readNote.id,
          title: readNote.title,
          text: text,
          edited: readNote.edited,
        ),
      );
      final media = KapyMediaRead(
        pictures: shown,
        drawings: drawn,
        videos: played,
        files: named,
      );
      if (!media.isEmpty) read[note.id] = media;
    }

    String n(int count, String one, [String? many]) =>
        count == 1 ? '1 $one' : '$count ${many ?? '${one}s'}';
    String are(int count) => count == 1 ? "isn't" : "aren't";
    final leftOut = [
      if (over > 0)
        'Left out ${n(over, 'picture')}. Kapy AI looks at up to '
            '${NoteMediaCaps.pictures} in one answer.',
      if (unseen) "Pictures aren't read here. Kapy AI Cloud can look at them.",
      if (missing > 0)
        'Left out ${n(missing, 'picture or file', 'pictures or files')} that '
            '${are(missing)} on this device yet.',
      if (unwritten > 0)
        'Left out ${n(unwritten, 'voice note')} that ${are(unwritten)} '
            'written out yet.',
      if (unheard > 0)
        "Left out the sound in ${n(unheard, 'video')}. It can't be written "
            'out on this device yet.',
      if (unheardAudio > 0)
        "Left out what's said in ${n(unheardAudio, 'audio file')}. It can't "
            'be written out on this device yet.',
      if (videosOver > 0)
        'Left out ${n(videosOver, 'video')}. Kapy AI looks at up to '
            '${NoteMediaCaps.videos} in one answer.',
      if (filesOver > 0)
        'Left out ${n(filesOver, 'file')}. Kapy AI reads up to '
            '${NoteMediaCaps.files} in one answer.',
      if (unread > 0)
        'Left out ${n(unread, 'file or picture', 'files or pictures')} Kapy '
            "AI can't read.",
      if (cramped > 0)
        "Left out part of what's in ${n(cramped, 'attached file')}. There "
            "wasn't room for all of it.",
      if (crowded > 0)
        "Left out part of what's in ${n(crowded, 'note')}. There wasn't room "
            'for all of it.',
    ].take(NoteMediaCaps.leftOut).toList();
    return GatheredMedia(
      notes: out,
      images: images,
      leftOut: leftOut,
      read: read,
    );
  }

  /// The words said in the first [NoteMediaCaps.heard] of a video, written
  /// out on this device and kept: empty when nobody speaks, null when this
  /// device can't write it out. Never in the cloud, which would spend the
  /// person's minutes without asking.
  Future<String?> _heard(String hash, File video) async {
    if (_words[hash] case final kept?) return kept;
    final transcriber = _transcriber();
    if (transcriber == null ||
        await transcriber.readiness() != TranscriberReadiness.ready) {
      return null;
    }
    Directory? temp;
    try {
      temp = await Directory.systemTemp.createTemp('kapy-ai-');
      final audio = File('${temp.path}/sound.m4a');
      if (!await _native.videoAudio(video.path, audio.path)) return null;
      final draft = await transcriber.transcribe(
        audio: audio,
        requestId: 'kapy-ai-video-$hash',
      );
      final said = _said(draft);
      await _keep(hash, said);
      return said;
    } catch (error) {
      debugPrint(
        'KapyNotes: Kapy AI could not hear a video: ${error.runtimeType}',
      );
      return null;
    } finally {
      try {
        await temp?.delete(recursive: true);
      } catch (_) {}
    }
  }

  /// The words said in the first [NoteMediaCaps.heard] of an attached audio
  /// file, made once and kept: empty when nobody speaks, null when nothing
  /// here can write it out. The person's online speech to text writes it
  /// when Settings has that on and the file is one it takes (an MPEG-4
  /// recording known to be no longer than that), counting toward that
  /// month's minutes; this device's transcriber does otherwise, or when the
  /// online one can't.
  Future<String?> _heardAudio(KapyAttachment file, File audio) async {
    if (_words[file.hash] case final kept?) return kept;
    final cloud = _cloudAudio();
    final candidates = [
      if (cloud != null && cloudHearsAudio(file)) cloud,
      ?_transcriber(),
    ];
    for (final transcriber in candidates) {
      try {
        if (await transcriber.readiness() != TranscriberReadiness.ready) {
          continue;
        }
        final draft = await transcriber.transcribe(
          audio: audio,
          requestId: 'kapy-ai-audio-${file.hash}',
        );
        final said = _said(draft);
        await _keep(file.hash, said);
        return said;
      } catch (error) {
        debugPrint(
          'KapyNotes: Kapy AI could not hear an audio file: '
          '${error.runtimeType}',
        );
      }
    }
    return null;
  }

  /// What [draft] says in its first [NoteMediaCaps.heard], within
  /// [NoteMediaCaps.videoChars].
  static String _said(TranscriptDraft draft) {
    final said = [
      for (final segment in draft.segments)
        if (segment.s < NoteMediaCaps.heard.inMilliseconds &&
            segment.t.trim().isNotEmpty)
          segment.t.trim(),
    ].join(' ');
    return said.length > NoteMediaCaps.videoChars
        ? said.substring(0, NoteMediaCaps.videoChars)
        : said;
  }

  /// A file's words, made once and kept, or null when it has none this
  /// device can read. A file with none is kept as having none, so it isn't
  /// read again each time.
  Future<String?> _fileText(String hash, File file, String extension) async {
    if (_words[hash] case final kept?) return kept.isEmpty ? null : kept;
    final String? text;
    if (extension == 'pdf') {
      text = await _native.pdfText(file.path, NoteMediaCaps.fileChars);
    } else if (fileWordsReads(extension)) {
      final bytes = fileWordsZipped(extension)
          ? await file.length() > NoteMediaCaps.readBytes
                ? null
                : await file.readAsBytes()
          : await _head(file);
      text = bytes == null
          ? null
          : await compute(_fileWords, (bytes, extension));
    } else {
      return null;
    }
    final words = text?.trim() ?? '';
    await _keep(hash, words);
    return words.isEmpty ? null : words;
  }

  /// The first [fileHeadBytes] of [file], all [fileWords] reads of it.
  Future<Uint8List> _head(File file) async {
    final open = await file.open();
    try {
      return await open.read(fileHeadBytes);
    } finally {
      await open.close();
    }
  }

  Future<List<Uint8List>> _pages(File file) async {
    try {
      if (await file.length() > NoteMediaCaps.readBytes) return const [];
      return await _pdfPages(await file.readAsBytes(), NoteMediaCaps.pdfPages);
    } catch (error) {
      debugPrint(
        'KapyNotes: Kapy AI could not draw a PDF: ${error.runtimeType}',
      );
      return const [];
    }
  }

  Future<void> _keep(String hash, String words) async {
    _words[hash] = words;
    try {
      final dir = await _cache();
      await dir.create(recursive: true);
      await File('${dir.path}/$hash$_kept').writeAsString(words);
    } catch (error) {
      debugPrint(
        'KapyNotes: Kapy AI could not keep words: ${error.runtimeType}',
      );
    }
  }
}

/// The title an attached file is read under, as a note of its own.
String attachedTitle(String name) => 'Attached: $name';

/// Whether online speech to text takes [file]: an MPEG-4 recording whose
/// length is known and within [NoteMediaCaps.heard], since it is sent whole
/// and each minute counts.
bool cloudHearsAudio(KapyAttachment file) =>
    file.durationMs > 0 &&
    file.durationMs <= NoteMediaCaps.heard.inMilliseconds &&
    const {'.m4a', '.m4b', '.mp4'}.contains(fileExtensionOf(file.name));

String? _fileWords((Uint8List, String) args) =>
    fileWords(args.$1, args.$2, NoteMediaCaps.fileChars);

Future<List<Uint8List>> _rasterPdf(Uint8List pdf, int pages) async {
  final out = <Uint8List>[];
  await for (final page in Printing.raster(
    pdf,
    pages: [for (var i = 0; i < pages; i++) i],
    dpi: 96,
  )) {
    out.add(await page.toPng());
  }
  return out;
}

/// [bytes], any picture the platform can decode, as a JPEG whose longest
/// side is at most [maxSide] and which weighs at most
/// [NoteMediaCaps.pictureBytes], or null when it can't be decoded or made
/// that small.
Future<Uint8List?> shrinkPicture(Uint8List bytes, int maxSide) async {
  ui.Codec? codec;
  ui.Image? image;
  try {
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    codec = await ui.instantiateImageCodecWithSize(
      buffer,
      getTargetSize: (width, height) {
        final scale = min(1.0, maxSide / max(width, height));
        return ui.TargetImageSize(
          width: max(1, (width * scale).round()),
          height: max(1, (height * scale).round()),
        );
      },
    );
    image = (await codec.getNextFrame()).image;
    return await _jpegOf(image);
  } catch (error) {
    debugPrint(
      'KapyNotes: Kapy AI could not shrink a picture: ${error.runtimeType}',
    );
    return null;
  } finally {
    image?.dispose();
    codec?.dispose();
  }
}

Future<Uint8List?> _jpegOf(ui.Image image) async {
  final rgba = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  if (rgba == null) return null;
  return compute(_encodeJpeg, (
    rgba.buffer.asUint8List(),
    image.width,
    image.height,
  ));
}

/// Quality 80, then 60 and 45, then three quarters the size, until it fits.
Uint8List? _encodeJpeg((Uint8List, int, int) args) {
  var picture = img.Image.fromBytes(
    width: args.$2,
    height: args.$3,
    bytes: args.$1.buffer,
    numChannels: 4,
  );
  for (var shrink = 0; shrink < 3; shrink++) {
    for (final quality in const [80, 60, 45]) {
      final jpeg = img.encodeJpg(picture, quality: quality);
      if (jpeg.length <= NoteMediaCaps.pictureBytes) return jpeg;
    }
    picture = img.copyResize(
      picture,
      width: max(1, picture.width * 3 ~/ 4),
      height: max(1, picture.height * 3 ~/ 4),
    );
  }
  return null;
}

/// A drawing in dark ink on white, its longest side at most
/// [NoteMediaCaps.pictureSide], fitted the way the notes list fits its
/// thumbnail.
Future<Uint8List?> drawingPicture(List<DrawElement> elements) async {
  final bounds = drawingBounds(elements);
  if (bounds == null) return null;
  const margin = 24.0;
  final zoom = min(
    4.0,
    (NoteMediaCaps.pictureSide - margin * 2) /
        max(1.0, max(bounds.width, bounds.height)),
  );
  final width = max(1, (bounds.width * zoom + margin * 2).ceil());
  final height = max(1, (bounds.height * zoom + margin * 2).ceil());
  final size = ui.Size(width.toDouble(), height.toDouble());
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder)
    ..drawRect(
      ui.Offset.zero & size,
      ui.Paint()..color = const ui.Color(0xFFFFFFFF),
    );
  const ink = ui.Color(0xFF1A1A1A);
  DrawingPainter(
    elements: elements,
    hidden: const {},
    extra: const [],
    selection: const [],
    marquee: null,
    pan: size.center(ui.Offset.zero) - bounds.center * zoom,
    zoom: zoom,
    ink: ink,
    grid: const ui.Color(0x00000000),
    edge: ink,
    textStyle: const TextStyle(color: ink, fontSize: 16),
  ).paint(canvas, size);
  final picture = recorder.endRecording();
  final image = await picture.toImage(width, height);
  picture.dispose();
  try {
    return await _jpegOf(image);
  } finally {
    image.dispose();
  }
}

/// What an assistant reads of a note's files, pictures and drawings: more
/// of a file than Kapy AI takes for one question, made fresh each time and
/// never kept.
class AssistantMedia implements McpMedia {
  AssistantMedia({
    required BlobStore blobs,
    MediaNative native = const PlatformMediaNative(),
  }) : _blobs = blobs,
       _native = native;

  final BlobStore _blobs;
  final MediaNative _native;

  /// The most of a file's words one answer holds.
  static const int fileChars = 200000;

  @override
  Future<String?> fileText(NoteFileRef file) async {
    final path = await _blobs.fileFor(file.hash);
    if (path == null) return null;
    final extension = file.extension;
    try {
      final String? text;
      if (extension == 'pdf') {
        text = await _native.pdfText(path.path, fileChars);
      } else if (fileWordsReads(extension)) {
        final zipped = fileWordsZipped(extension);
        if (zipped && await path.length() > NoteMediaCaps.readBytes) {
          return null;
        }
        final bytes = zipped ? await path.readAsBytes() : await _headOf(path);
        text = await compute(_longFileWords, (bytes, extension));
      } else {
        return null;
      }
      final words = text?.trim() ?? '';
      return words.isEmpty ? null : words;
    } catch (error) {
      debugPrint(
        'KapyNotes: an assistant could not read a file: ${error.runtimeType}',
      );
      return null;
    }
  }

  @override
  Future<Uint8List?> picture(NoteImageRef image) async {
    final bytes = await _blobs.read(image.hash);
    return bytes == null
        ? null
        : shrinkPicture(bytes, NoteMediaCaps.pictureSide);
  }

  @override
  Future<Uint8List?> drawing(Note note) async {
    final drawing = note.drawing;
    return drawing == null ? null : drawingPicture(drawing.elements);
  }

  static Future<Uint8List> _headOf(File file) async {
    final open = await file.open();
    try {
      return await open.read(fileHeadBytes);
    } finally {
      await open.close();
    }
  }
}

String? _longFileWords((Uint8List, String) args) =>
    fileWords(args.$1, args.$2, AssistantMedia.fileChars);
