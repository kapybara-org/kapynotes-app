import 'dart:convert';
import 'dart:io';

import '../../images/image_ingest.dart' show mimeForFilename;
import '../../paste/html_reader.dart';
import '../../paste/paste_tree.dart';
import '../../paste/paste_writers.dart';
import '../content_builder.dart';
import '../csv.dart';
import '../import_entries.dart';
import '../import_model.dart';

/// Reads Google Keep from a Takeout zip, or from the unzipped Takeout or Keep
/// folder. Keep has no folders, so every note lands in the app's own, and a
/// checklist stays a checklist inside its note.
class KeepSource extends ImportSource {
  const KeepSource({this.now});

  final DateTime Function()? now;

  @override
  ImportApp get app => ImportApp.keep;

  @override
  bool claims(ImportInput input) {
    if (input.isDirectory) {
      return input.name == 'Keep' ||
          input.name == 'Takeout' ||
          Directory(input.path).listSync().any(
            (e) =>
                e is Directory &&
                (e.path.endsWith('${Platform.pathSeparator}Keep') ||
                    e.path.endsWith('${Platform.pathSeparator}Takeout')),
          );
    }
    if (!input.name.toLowerCase().endsWith('.zip')) return false;
    final head = firstBytesAsText(input.path);
    return head != null &&
        head.startsWith('PK') &&
        (head.contains('Takeout/') || head.contains('Keep/'));
  }

  @override
  Future<ImportRead> read(List<ImportInput> inputs) async {
    final clock = now ?? DateTime.now;
    final notes = <ImportedNote>[];
    final skipped = <ImportSkip>[];
    final keys = <String, int>{};
    var found = false;
    final open = <ImportEntries>[];
    final pause = ImportPause();

    for (final input in inputs) {
      final ImportEntries entries;
      final List<String> names;
      try {
        entries = ImportEntries.of(input);
        names = entries.names.where(importEntryVisible).toList()..sort();
        if (names.isEmpty) throw const FormatException('Nothing in it');
      } on Object {
        skipped.add(ImportSkip(ImportSkipReason.unreadable, name: input.name));
        continue;
      }
      final present = names.toSet();
      for (final name in names.where(
        (n) => n.toLowerCase().endsWith('.json'),
      )) {
        await pause();
        final Object? json;
        try {
          if (entries.size(name) > _noteBytesMax) {
            throw const FormatException('Too large for a note');
          }
          json = jsonDecode(utf8.decode(await entries.load(name)));
        } on Object {
          skipped.add(
            ImportSkip(
              ImportSkipReason.unreadable,
              name: importEntryLeaf(name),
            ),
          );
          continue;
        }
        if (json is! Map<String, dynamic> ||
            !json.containsKey('userEditedTimestampUsec')) {
          continue;
        }
        found = true;
        final note = _note(name, json, entries, present, clock(), skipped);
        if (note == null) continue;
        final seen = keys.update(note.key, (n) => n + 1, ifAbsent: () => 1);
        notes.add(seen == 1 ? note : _renamed(note, '${note.key}~$seen'));
      }
      if (entries.pending == 0) {
        entries.release();
      } else {
        open.add(entries);
      }
    }

    if (!found) throw const ImportNotThisApp(ImportApp.keep);
    return ImportRead(
      app: app,
      notes: notes,
      skipped: skipped,
      inputNames: [for (final input in inputs) input.name],
      cleanUp: () async {
        for (final entries in open) {
          entries.release();
        }
      },
    );
  }

  ImportedNote? _note(
    String entry,
    Map<String, dynamic> json,
    ImportEntries entries,
    Set<String> present,
    DateTime now,
    List<ImportSkip> skipped,
  ) {
    final label = importEntryLeaf(entry).replaceFirst(RegExp(r'\.json$'), '');
    if (json['isTrashed'] == true) {
      skipped.add(ImportSkip(ImportSkipReason.trashed, name: label));
      return null;
    }
    final title = _string(json['title']).trim();
    final html = _string(json['textContentHtml']);
    final body = html.trim().isEmpty
        ? PasteOutput(text: _string(json['textContent']))
        : writePlainPaste(
            HtmlPasteReader().read(
              html.replaceAll(RegExp(r'</p>\s*<p[^>]*>'), '<br>'),
            ),
          );

    final lines = <String>[];
    for (final item in _maps(json['listContent'])) {
      final text = _string(item['text']).trim();
      if (text.isNotEmpty) {
        lines.add('${item['isChecked'] == true ? '☑' : '☐'} $text');
      }
    }
    for (final link in _maps(json['annotations'])) {
      final url = _string(link['url']).trim();
      final name = _string(link['title']).trim();
      if (url.isNotEmpty) {
        lines.add(name.isEmpty || name == url ? url : '$name ($url)');
      }
    }

    final dir = entry.substring(0, entry.lastIndexOf('/') + 1);
    final files = <ImportedFile>[];
    for (final item in _maps(json['attachments'])) {
      final name = _attachmentEntry(dir, _string(item['filePath']), present);
      if (name == null) continue;
      final given = _string(item['mimetype']);
      files.add(
        entries.file(
          name,
          mime: given.contains('/') ? given : mimeForFilename(name),
        ),
      );
    }

    final text = body.text.trimRight();
    final parts = [
      if (text.isNotEmpty) text,
      ...lines,
      for (var i = 0; i < files.length; i++) importFileMark(i),
    ];
    if (title.isEmpty && parts.isEmpty) {
      skipped.add(ImportSkip(ImportSkipReason.empty, name: label));
      return null;
    }
    final updated = _usec(json['userEditedTimestampUsec']);
    final created = _usec(json['createdTimestampUsec']);
    return ImportedNote(
      key: 'keep:$label',
      content: contentFromPaste(
        title,
        PasteOutput(text: parts.join('\n'), formats: body.formats),
        files: files,
      ),
      createdAt: created ?? updated ?? now,
      updatedAt: updated ?? created ?? now,
      tags: [
        for (final tag in _maps(json['labels']))
          if (_string(tag['name']).trim().isNotEmpty)
            _string(tag['name']).trim(),
      ],
      pinned: json['isPinned'] == true,
      archived: json['isArchived'] == true,
    );
  }
}

ImportedNote _renamed(ImportedNote note, String key) => ImportedNote(
  key: key,
  content: note.content,
  createdAt: note.createdAt,
  updatedAt: note.updatedAt,
  tags: note.tags,
  pinned: note.pinned,
  archived: note.archived,
);

String _string(Object? value) => value is String ? value : '';

Iterable<Map<String, dynamic>> _maps(Object? value) =>
    value is List ? value.whereType<Map<String, dynamic>>() : const [];

DateTime? _usec(Object? value) => value is num && value > 0
    ? DateTime.fromMicrosecondsSinceEpoch(value.toInt())
    : null;

/// The entry an attachment names, beside its note. Takeout sometimes writes
/// ".jpg" in the note and ".jpeg" in the zip, so a file with the same name
/// before its extension is taken when there is exactly one.
String? _attachmentEntry(String dir, String path, Set<String> present) {
  if (path.isEmpty) return null;
  final exact = '$dir$path';
  if (present.contains(exact)) return exact;
  final stem = exact.substring(
    0,
    exact.lastIndexOf('.').clamp(0, exact.length),
  );
  final like = [
    for (final name in present)
      if (stem.isNotEmpty &&
          name.startsWith('$stem.') &&
          !name.endsWith('.json') &&
          !name.endsWith('.html'))
        name,
  ];
  return like.length == 1 ? like.single : null;
}

/// More than any Keep note's JSON holds; its pictures are files of their own.
const _noteBytesMax = 16 << 20;
