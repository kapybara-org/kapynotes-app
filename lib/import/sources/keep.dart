import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import '../../images/image_ingest.dart' show mimeForFilename;
import '../../paste/html_reader.dart';
import '../../paste/paste_tree.dart';
import '../../paste/paste_writers.dart';
import '../content_builder.dart';
import '../csv.dart';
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
    final open = <_Entries>[];
    final pause = ImportPause();

    for (final input in inputs) {
      final _Entries entries;
      final List<String> names;
      try {
        entries = input.isDirectory
            ? _FolderEntries(input.path)
            : _ZipEntries(input.path);
        names = entries.names.where(_visible).toList()..sort();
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
            ImportSkip(ImportSkipReason.unreadable, name: _leaf(name)),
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
    _Entries entries,
    Set<String> present,
    DateTime now,
    List<ImportSkip> skipped,
  ) {
    final label = _leaf(entry).replaceFirst(RegExp(r'\.json$'), '');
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
      entries.pending++;
      files.add(
        ImportedFile(
          name: _leaf(name),
          mime: given.contains('/') ? given : mimeForFilename(name),
          size: entries.size(name),
          read: () async {
            try {
              return await entries.load(name);
            } finally {
              if (--entries.pending <= 0) entries.release();
            }
          },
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

String _leaf(String entry) => entry.substring(entry.lastIndexOf('/') + 1);

bool _visible(String entry) =>
    !entry.split('/').any((part) => part.startsWith('.') || part == '__MACOSX');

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

/// The files of one input, read when asked.
abstract class _Entries {
  List<String> get names;

  int size(String name);

  Future<Uint8List> load(String name);

  /// Attachments handed out and not yet read.
  int pending = 0;

  /// Lets go of the file once nothing more needs it; it is opened again if
  /// something does.
  void release() {}
}

class _FolderEntries extends _Entries {
  _FolderEntries(this.root);

  final String root;

  @override
  late final List<String> names = [
    for (final e in Directory(root).listSync(recursive: true))
      if (e is File)
        e.path
            .substring(root.length + 1)
            .replaceAll(Platform.pathSeparator, '/'),
  ];

  File _file(String name) => File(
    '$root${Platform.pathSeparator}${name.replaceAll('/', Platform.pathSeparator)}',
  );

  @override
  int size(String name) => _file(name).lengthSync();

  @override
  Future<Uint8List> load(String name) => _file(name).readAsBytes();
}

/// More than any Keep note's JSON holds; its pictures are files of their own.
const _noteBytesMax = 16 << 20;

class _ZipEntries extends _Entries {
  _ZipEntries(this.path) {
    names = [
      for (final f in _archive.files)
        if (f.isFile) f.name,
    ];
  }

  final String path;
  InputFileStream? _stream;
  Archive? _open;

  @override
  late final List<String> names;

  Archive get _archive =>
      _open ??= ZipDecoder().decodeStream(_stream = InputFileStream(path));

  @override
  int size(String name) => _archive.findFile(name)?.size ?? 0;

  /// Inflates no more than the entry says it holds, because the import
  /// judges a file by that size before it reads it.
  @override
  Future<Uint8List> load(String name) async {
    final file = _archive.findFile(name);
    if (file == null) throw FileSystemException('Missing entry', name);
    // bzip2 decodes whole before it writes out, past any cap; Takeout only
    // stores or deflates.
    if (file.compression == CompressionType.bzip2) {
      throw FormatException('Compressed in a way Takeout never uses', name);
    }
    final out = _Capped(file.size);
    file.writeContent(out);
    return out.getBytes();
  }

  @override
  void release() {
    _stream?.closeSync();
    _stream = null;
    _open = null;
  }
}

class _Capped extends OutputMemoryStream {
  _Capped(this.cap);

  final int cap;

  void _check(int more) {
    if (length + more > cap) {
      throw const FormatException('The entry is larger than it says');
    }
  }

  @override
  void writeByte(int value) {
    _check(1);
    super.writeByte(value);
  }

  @override
  void writeBytes(List<int> bytes, {int? length}) {
    _check(length ?? bytes.length);
    super.writeBytes(bytes, length: length);
  }

  @override
  void writeStream(InputStream stream) {
    _check(stream.length);
    super.writeStream(stream);
  }
}
