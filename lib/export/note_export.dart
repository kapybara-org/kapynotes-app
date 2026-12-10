import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:ui' as ui;

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';

import '../ai/note_media.dart' show drawingPicture;
import '../calc/engine.dart';
import '../core/editor_font.dart';
import '../core/file_export.dart';
import '../core/system_region.dart';
import '../data/note.dart';
import '../data/note_format.dart';
import '../print/note_pdf.dart';
import '../print/note_print.dart';
import '../print/print_fonts.dart';
import '../print/print_note.dart' show paperFor;
import 'archive.dart';
import 'note_docx.dart';
import 'note_text.dart';

/// The four ways one note can leave the app, by the names a person knows.
enum NoteExportFormat {
  pdf('PDF', 'pdf', 'application/pdf'),
  word(
    'Word document',
    'docx',
    'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
  ),
  markdown('Markdown', 'md', 'text/markdown'),
  plainText('Plain text', 'txt', 'text/plain');

  const NoteExportFormat(this.label, this.extension, this.mimeType);

  final String label;
  final String extension;
  final String mimeType;
}

/// A note, and everything about how it reads on screen, for an export.
class NoteExportRequest {
  const NoteExportRequest({
    required this.note,
    required this.markdown,
    required this.showResults,
    required this.calculationsHidden,
    required this.engine,
    required this.writingFont,
    required this.bytesOf,
    this.day,
  });

  final Note note;
  final bool markdown;
  final bool showResults;
  final bool calculationsHidden;
  final CalcEngine engine;
  final WritingFont writingFont;

  /// An attachment's bytes by hash, from this device only, or null.
  final Future<Uint8List?> Function(String hash) bytesOf;
  final DateTime? day;

  NotePrint read() => NotePrint.read(
    note,
    markdown: markdown,
    showResults: showResults,
    calculationsHidden: calculationsHidden,
    engine: engine,
    day: day,
  );

  /// [read] on another isolate, for a PDF, which takes the longest.
  Future<NotePrint> readAway() => NotePrint.readAway(
    note,
    markdown: markdown,
    showResults: showResults,
    calculationsHidden: calculationsHidden,
    engine: engine,
    day: day,
  );

  /// The title as the page sets it, read from the first line alone, so
  /// naming the file costs nothing however long the note is.
  String title() {
    final body = note.body;
    final newline = body.indexOf('\n');
    final first = newline < 0 ? body : body.substring(0, newline);
    return NotePrint.read(
      note.copyWith(
        body: first,
        formats: [
          for (final range in note.formats)
            if (range.start < first.length)
              NoteFormatRange(
                start: range.start,
                end: range.end < first.length ? range.end : first.length,
                format: range.format,
              ),
        ],
        attachments: const [],
        drawing: null,
      ),
      markdown: markdown,
      showResults: false,
      calculationsHidden: true,
      engine: engine,
      day: day,
    ).titleText;
  }
}

/// What an export writes: its bytes, the file name it suggests, and its type.
class NoteExportFile {
  const NoteExportFile(this.bytes, this.name, this.mimeType);

  final Uint8List bytes;
  final String name;
  final String mimeType;
}

/// A file name every system accepts, from a note's title, or its date when
/// it has none: no characters Windows forbids or a path could be made of, no
/// invisible direction marks that could disguise an extension, no leading
/// dot that hides it, no trailing dot or space Windows drops, none of the
/// device names Windows reserves, and short enough for any disk.
String noteExportName(String title, DateTime date) {
  var name = title
      .replaceAll(RegExp(r'[\x00-\x1F\x7F<>:"/\\|?*]'), ' ')
      .replaceAll(RegExp('[\u200E\u200F\u202A-\u202E\u2066-\u2069\uFFFC]'), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .replaceAll(RegExp(r'^[.\s]+|[.\s]+$'), '');
  final runes = name.runes.toList();
  if (runes.length > 80) {
    name = String.fromCharCodes(
      runes.take(80),
    ).replaceAll(RegExp(r'[.\s]+$'), '');
  }
  if (name.isEmpty) {
    final local = date.toLocal();
    String two(int value) => value.toString().padLeft(2, '0');
    name = '${local.year}-${two(local.month)}-${two(local.day)}';
  }
  if (RegExp(
    r'^(con|prn|aux|nul|com[0-9]|lpt[0-9])(\..*)?$',
    caseSensitive: false,
  ).hasMatch(name)) {
    name = '$name note';
  }
  return name;
}

/// Builds and hands over one note's export.
///
/// The desktops ask where with the system's own Save window before anything
/// is built, and write straight there. The phones build first, into a
/// temporary file, because both their save sheet and their share sheet take
/// a file that already exists; the copy is removed afterwards. Everything
/// happens on the device.
class NoteExporter {
  NoteExporter({
    @visibleForTesting
    Future<String?> Function(String suggestedName, NoteExportFormat format)?
    chooseLocation,
    @visibleForTesting PdfPageFormat? paper,
    @visibleForTesting DateTime Function()? now,
  }) : _chooseLocation = chooseLocation ?? _systemSaveLocation,
       _paper = paper,
       _now = now ?? DateTime.now;

  final Future<String?> Function(String, NoteExportFormat) _chooseLocation;
  final PdfPageFormat? _paper;
  final DateTime Function() _now;

  /// Desktop: asks where, then writes there.
  Future<NoteExportResult> saveToChosenPlace(
    NoteExportFormat format,
    NoteExportRequest request, {
    VoidCallback? onBuilding,
  }) async {
    final Map<String, Uint8List> attachments;
    final String name;
    try {
      attachments = await _attachmentBytes(request);
      name = _fileName(format, request, attachments);
    } catch (error, stack) {
      debugPrint(
        'KapyNotes: could not read the note to export: $error\n$stack',
      );
      return const NoteExportResult(NoteExportOutcome.failed);
    }
    final String? path;
    try {
      path = await _chooseLocation(name, format);
    } catch (error, stack) {
      debugPrint('KapyNotes: could not open a save window: $error\n$stack');
      return const NoteExportResult(NoteExportOutcome.failed);
    }
    if (path == null) {
      return const NoteExportResult(NoteExportOutcome.cancelled);
    }
    onBuilding?.call();
    try {
      final file = await _build(format, request, attachments, name);
      await File(path).writeAsBytes(file.bytes, flush: true);
      return const NoteExportResult(NoteExportOutcome.saved);
    } catch (error, stack) {
      debugPrint('KapyNotes: note export failed: $error\n$stack');
      return const NoteExportResult(NoteExportOutcome.failed);
    }
  }

  /// Phones: builds the file, then offers it to the system's save sheet, or,
  /// with [share], to its share sheet for another app.
  Future<NoteExportResult> handOver(
    NoteExportFormat format,
    NoteExportRequest request, {
    required bool share,
    VoidCallback? onBuilding,
    VoidCallback? onBuilt,
  }) async {
    onBuilding?.call();
    final File temporary;
    try {
      final attachments = await _attachmentBytes(request);
      final name = _fileName(format, request, attachments);
      final file = await _build(format, request, attachments, name);
      final directory = Directory(
        '${(await getTemporaryDirectory()).path}/export',
      );
      // A share sheet reads its file after it answers, so an earlier one's
      // copy goes only now, when the next export starts.
      if (directory.existsSync()) await directory.delete(recursive: true);
      await directory.create(recursive: true);
      temporary = File('${directory.path}/${file.name}');
      await temporary.writeAsBytes(file.bytes, flush: true);
    } catch (error, stack) {
      debugPrint('KapyNotes: note export failed: $error\n$stack');
      return const NoteExportResult(NoteExportOutcome.failed);
    }
    onBuilt?.call();
    final name = temporary.uri.pathSegments.last;
    final mimeType = name.endsWith('.zip')
        ? 'application/zip'
        : format.mimeType;
    final result = share
        ? await FileExport.share(
            path: temporary.path,
            suggestedName: name,
            mimeType: mimeType,
          )
        : await FileExport.save(
            path: temporary.path,
            suggestedName: name,
            mimeType: mimeType,
          );
    if (result.outcome == FileExportOutcome.unsupported) {
      return _keepInDocuments(temporary, name);
    }
    if (!share || result.outcome != FileExportOutcome.saved) {
      await _discard(temporary);
    }
    return NoteExportResult(switch (result.outcome) {
      FileExportOutcome.saved =>
        share ? NoteExportOutcome.shared : NoteExportOutcome.saved,
      FileExportOutcome.cancelled => NoteExportOutcome.cancelled,
      _ => NoteExportOutcome.failed,
    });
  }

  /// For a build whose save sheet can't be reached at all: the file goes to
  /// the app's own documents folder, which Files and the Android file
  /// manager both show, and the caller says where.
  static Future<NoteExportResult> _keepInDocuments(
    File temporary,
    String name,
  ) async {
    try {
      final documents = await getApplicationDocumentsDirectory();
      await temporary.copy('${documents.path}/$name');
      return NoteExportResult(NoteExportOutcome.saved, keptAs: name);
    } catch (error, stack) {
      debugPrint('KapyNotes: could not keep the export: $error\n$stack');
      return const NoteExportResult(NoteExportOutcome.failed);
    } finally {
      await _discard(temporary);
    }
  }

  static Future<void> _discard(File file) async {
    try {
      if (file.existsSync()) await file.delete();
    } catch (_) {}
  }

  static Future<String?> _systemSaveLocation(
    String suggestedName,
    NoteExportFormat format,
  ) async {
    final zip = suggestedName.endsWith('.zip');
    final location = await getSaveLocation(
      suggestedName: suggestedName,
      acceptedTypeGroups: [
        XTypeGroup(
          label: zip ? 'Markdown with its files' : format.label,
          extensions: [zip ? 'zip' : format.extension],
          mimeTypes: [zip ? 'application/zip' : format.mimeType],
          uniformTypeIdentifiers: [
            switch ((zip, format)) {
              (true, _) => 'public.zip-archive',
              (_, NoteExportFormat.pdf) => 'com.adobe.pdf',
              (_, NoteExportFormat.word) =>
                'org.openxmlformats.wordprocessingml.document',
              (_, NoteExportFormat.markdown) => 'net.daringfireball.markdown',
              (_, NoteExportFormat.plainText) => 'public.plain-text',
            },
          ],
        ),
      ],
    );
    return location?.path;
  }

  /// Every attachment of the note this device holds, by hash.
  static Future<Map<String, Uint8List>> _attachmentBytes(
    NoteExportRequest request,
  ) async {
    final bytes = <String, Uint8List>{};
    for (final ref in request.note.attachments) {
      if (bytes.containsKey(ref.hash)) continue;
      final data = await request.bytesOf(ref.hash);
      if (data != null && data.isNotEmpty) bytes[ref.hash] = data;
    }
    return bytes;
  }

  String _fileName(
    NoteExportFormat format,
    NoteExportRequest request,
    Map<String, Uint8List> attachments,
  ) {
    final base = noteExportName(
      request.title(),
      request.day ?? request.note.updatedAt,
    );
    final zipped =
        format == NoteExportFormat.markdown &&
        exportNoteMarkdown(request.note, attachments).attachments.isNotEmpty;
    return '$base.${zipped ? 'zip' : format.extension}';
  }

  Future<PdfPageFormat> _paperFormat() async =>
      _paper ?? paperFor(await SystemRegion.read());

  Future<NoteExportFile> _build(
    NoteExportFormat format,
    NoteExportRequest request,
    Map<String, Uint8List> attachments,
    String name,
  ) async {
    final print = switch (format) {
      NoteExportFormat.markdown => null,
      NoteExportFormat.pdf => await request.readAway(),
      _ => request.read(),
    };
    switch (format) {
      case NoteExportFormat.pdf:
        final bytes = await buildNotePdf(
          print!,
          format: await _paperFormat(),
          writingFont: request.writingFont,
          fonts: await PrintFonts.load(),
          imageBytes: (hash) async => attachments[hash],
        );
        return NoteExportFile(bytes, name, format.mimeType);
      case NoteExportFormat.word:
        final pictures = await _pictures(print!, attachments);
        final drawing = await _drawing(print);
        final paper = await _paperFormat();
        final bytes = await Isolate.run(
          () => buildNoteDocx(
            print,
            format: paper,
            pictures: pictures,
            drawing: drawing,
          ),
        );
        return NoteExportFile(bytes, name, format.mimeType);
      case NoteExportFormat.markdown:
        final note = request.note;
        final base = name.substring(0, name.lastIndexOf('.'));
        final exportedAt = _now();
        final built = await Isolate.run(
          () => buildNoteMarkdownExport(
            note,
            name: base,
            exportedAt: exportedAt,
            imageBytes: attachments,
          ),
        );
        return NoteExportFile(
          built.bytes,
          name,
          built.zipped ? 'application/zip' : format.mimeType,
        );
      case NoteExportFormat.plainText:
        return NoteExportFile(
          Uint8List.fromList(utf8.encode(renderNotePlainText(print!))),
          name,
          format.mimeType,
        );
    }
  }

  /// Each picture as PNG or JPEG with its size. Anything else the system
  /// can open becomes a PNG; anything it can't is left out, and the
  /// document says so where it was.
  static Future<Map<String, DocxPicture>> _pictures(
    NotePrint print,
    Map<String, Uint8List> attachments,
  ) async {
    final pictures = <String, DocxPicture>{};
    for (final block in print.blocks) {
      if (block is! PrintImage) continue;
      final ref = block.image;
      final bytes = attachments[ref.hash];
      if (bytes == null || pictures.containsKey(ref.hash)) continue;
      final kept = switch (ref.mime) {
        'image/png' => 'png',
        'image/jpeg' => 'jpeg',
        _ => null,
      };
      if (kept != null && ref.width > 0 && ref.height > 0) {
        pictures[ref.hash] = DocxPicture(bytes, kept, ref.width, ref.height);
        continue;
      }
      final picture = await _decoded(bytes, kept);
      if (picture != null) pictures[ref.hash] = picture;
    }
    return pictures;
  }

  static Future<DocxPicture?> _decoded(Uint8List bytes, String? kept) async {
    try {
      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      final image = frame.image;
      try {
        if (kept != null) {
          return DocxPicture(bytes, kept, image.width, image.height);
        }
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        if (png == null) return null;
        return DocxPicture(
          png.buffer.asUint8List(),
          'png',
          image.width,
          image.height,
        );
      } finally {
        image.dispose();
        codec.dispose();
      }
    } catch (_) {
      return null;
    }
  }

  static Future<DocxPicture?> _drawing(NotePrint print) async {
    for (final block in print.blocks) {
      if (block is! PrintDrawing) continue;
      final elements = block.note.drawing?.elements ?? const [];
      final jpeg = await drawingPicture(elements);
      if (jpeg == null) return null;
      return _decoded(jpeg, 'jpeg');
    }
    return null;
  }
}

enum NoteExportOutcome { saved, shared, cancelled, failed }

class NoteExportResult {
  const NoteExportResult(this.outcome, {this.keptAs});

  final NoteExportOutcome outcome;

  /// Set only where no save sheet could be reached and the file went to the
  /// app's own folder instead, which is the one time the place needs saying.
  final String? keptAs;
}
