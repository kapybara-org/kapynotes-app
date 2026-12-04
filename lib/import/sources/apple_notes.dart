import 'dart:io';

import '../../paste/html_reader.dart';
import '../../paste/paste_tree.dart';
import '../../paste/paste_writers.dart';
import '../apple_channel.dart';
import '../content_builder.dart';
import '../import_model.dart';
import 'markdown.dart' show addHashTags;

/// Reads Notes on this Mac over Apple Events, read-only: first every folder
/// and the ids of every note, then the notes themselves [pageSize] at a
/// time, so the count moves and thousands of notes don't stall the read.
///
/// Folders nest as they do in Notes. Pictures in a note come with it, and
/// "#tags" in its words become tags. Locked notes and Recently Deleted stay
/// behind, and so does any file Notes doesn't put in a note's text, such as
/// a PDF, a scan or a drawing: the summary names the notes that had one. A
/// note Notes won't give is passed over and counted.
class AppleNotesSource extends ImportDirectSource {
  const AppleNotesSource({
    this.channel = const AppleImportChannel(),
    this.pageSize = 50,
  });

  final AppleImportChannel channel;
  final int pageSize;

  @override
  ImportApp get app => ImportApp.appleNotes;

  @override
  Future<ImportRead> readHere({
    void Function(int done, int total)? progress,
  }) async {
    final index = await channel.notesIndex();
    final folders = {
      for (final folder in appleMaps(index['folders']))
        ?appleText(folder['id']): folder,
    };
    final accounts = {
      for (final folder in folders.values)
        if (folder['trash'] != true) appleText(folder['account']),
    };
    final ids = [
      for (final id in (index['notes'] as List?) ?? const []) ?appleText(id),
    ];

    List<String> path(String? id) {
      final names = <String>[];
      final seen = <String>{};
      String? account;
      for (
        var folder = folders[id];
        folder != null && seen.add('${folder['id']}');
        folder = folders[folder['parent']]
      ) {
        names.insert(0, appleText(folder['name']) ?? 'Notes');
        account = appleText(folder['account']);
      }
      return [if (accounts.length > 1 && account != null) account, ...names];
    }

    bool trashed(String? id) {
      final seen = <String>{};
      for (
        var folder = folders[id];
        folder != null && seen.add('${folder['id']}');
        folder = folders[folder['parent']]
      ) {
        if (folder['trash'] == true) return true;
      }
      return false;
    }

    final notes = <ImportedNote>[];
    final skipped = <ImportSkip>[];
    final pictures = _Pictures();
    final pause = ImportPause();
    progress?.call(0, ids.length);
    try {
      for (var start = 0; start < ids.length; start += pageSize) {
        final page = ids.sublist(
          start,
          (start + pageSize).clamp(0, ids.length),
        );
        for (final note in await channel.notesPage(page)) {
          await pause();
          if (note['error'] != null) {
            skipped.add(const ImportSkip(ImportSkipReason.unreadable));
            continue;
          }
          final name = appleText(note['name'])?.trim();
          final folder = appleText(note['folder']);
          if (trashed(folder)) {
            skipped.add(ImportSkip(ImportSkipReason.trashed, name: name));
            continue;
          }
          if (note['locked'] == true) {
            skipped.add(ImportSkip(ImportSkipReason.locked, name: name));
            continue;
          }
          final out = writePlainPaste(
            HtmlPasteReader().read(appleText(note['body']) ?? ''),
          );
          final files = <PasteImage, ImportedFile>{};
          for (final placed in out.images) {
            final file = await pictures.keep(placed.image);
            if (file != null) files[placed.image] = file;
          }
          final content = contentFromPaste(
            name ?? '',
            out,
            picture: (image) => files[image],
          );
          if (content.text.isEmpty && content.files.isEmpty) {
            skipped.add(ImportSkip(ImportSkipReason.empty, name: name));
            continue;
          }
          final attachments = (note['attachments'] as List?)?.length ?? 0;
          if (attachments > content.files.length) {
            skipped.add(
              ImportSkip(
                ImportSkipReason.filesStayed,
                name: name ?? 'Untitled',
              ),
            );
          }
          final tags = <String>[];
          addHashTags(tags, content.text);
          final created = appleDate(note['created']);
          final modified = appleDate(note['modified']);
          final moment = created ?? modified ?? DateTime.now().toUtc();
          notes.add(
            ImportedNote(
              key: 'applenotes:${note['id']}',
              content: content,
              createdAt: moment,
              updatedAt: modified ?? moment,
              folder: path(folder),
              tags: tags,
            ),
          );
        }
        progress?.call((start + pageSize).clamp(0, ids.length), ids.length);
      }
    } on Object {
      await pictures.cleanUp();
      rethrow;
    }
    return ImportRead(
      app: app,
      notes: notes,
      skipped: skipped,
      cleanUp: pictures.cleanUp,
    );
  }
}

/// The pictures a read found, kept in a temp folder until the import is
/// written, so a library full of photos never sits in memory.
class _Pictures {
  Directory? _temp;
  var _count = 0;

  Future<ImportedFile?> keep(PasteImage image) async {
    final bytes = image.bytes;
    final mime = image.mime;
    if (bytes == null || mime == null || !mime.startsWith('image/')) {
      return null;
    }
    _temp ??= await Directory.systemTemp.createTemp('kapy-import-');
    final file = File('${_temp!.path}${Platform.pathSeparator}p${_count++}');
    await file.writeAsBytes(bytes, flush: true);
    final extension = switch (mime.substring('image/'.length)) {
      'jpeg' => 'jpg',
      'svg+xml' => 'svg',
      final other => other,
    };
    return ImportedFile(
      name: 'Picture.$extension',
      mime: mime,
      size: bytes.length,
      read: file.readAsBytes,
    );
  }

  Future<void> cleanUp() async {
    final temp = _temp;
    _temp = null;
    if (temp != null && await temp.exists()) await temp.delete(recursive: true);
  }
}
