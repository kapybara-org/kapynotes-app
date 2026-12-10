import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../../images/image_ingest.dart' show mimeForFilename;
import '../../paste/markdown_text.dart';
import '../../paste/paste_tree.dart';
import '../../paste/paste_writers.dart';
import '../content_builder.dart';
import '../import_model.dart';

/// Reads Markdown and text files and folders: Obsidian, Bear, Notion,
/// Simplenote, Joplin, Apple Notes' Markdown export, or any folder of notes.
/// A folder inside the chosen one is a folder in Kapy Notes; the chosen
/// folder itself is not.
class MarkdownSource extends ImportSource {
  const MarkdownSource({this.now, this.app = ImportApp.other});

  final DateTime Function()? now;

  /// Other apps, or Apple Notes, whose Markdown export reads the same way.
  @override
  final ImportApp app;

  @override
  bool claims(ImportInput input) => input.isDirectory
      ? input.name != 'Keep' && input.name != 'Takeout'
      : _isText(input.name);

  @override
  Future<ImportRead> read(List<ImportInput> inputs) async {
    final moment = (now ?? DateTime.now)();
    if (inputs.every((i) => !i.isDirectory && !_isText(i.name))) {
      throw ImportNotThisApp(app);
    }
    final notes = <ImportedNote>[];
    final skipped = <ImportSkip>[];
    final keys = <String, int>{};
    final read = <String>{};
    final pause = ImportPause();

    for (final input in inputs) {
      final folder = input.isDirectory ? _Folder.scan(input.path) : null;
      final texts = folder?.texts ?? [if (_isText(input.name)) input.path];
      for (final path in texts) {
        if (!read.add(path)) continue;
        await pause();
        final dir = Directory(path).parent.path;
        final note = _note(
          File(path),
          folder?.relative(path).split('/') ?? [input.name],
          folder ?? _Folder.loose(dir),
          dir,
          moment,
          skipped,
        );
        if (note == null) continue;
        final seen = keys.update(note.key, (n) => n + 1, ifAbsent: () => 1);
        notes.add(seen == 1 ? note : _renamed(note, '${note.key}~$seen'));
      }
    }

    return ImportRead(
      app: app,
      notes: notes,
      skipped: skipped,
      inputNames: [for (final input in inputs) input.name],
    );
  }

  ImportedNote? _note(
    File file,
    List<String> parts,
    _Folder folder,
    String noteDir,
    DateTime moment,
    List<ImportSkip> skipped,
  ) {
    final fileName = parts.last;
    final dot = fileName.lastIndexOf('.');
    final stem = _withoutNotionId(
      dot > 0 ? fileName.substring(0, dot) : fileName,
    );
    final String raw;
    try {
      raw = utf8.decode(file.readAsBytesSync(), allowMalformed: true);
    } on FileSystemException {
      skipped.add(ImportSkip(ImportSkipReason.unreadable, name: fileName));
      return null;
    }
    var text = (raw.startsWith('\uFEFF') ? raw.substring(1) : raw).replaceAll(
      RegExp(r'\r\n?'),
      '\n',
    );
    final markdown = !fileName.toLowerCase().endsWith('.txt');
    if (markdown) text = text.replaceAll(RegExp('[\u2997\u2998]'), '');

    final matter = markdown ? _frontMatter(text) : null;
    if (matter != null) text = matter.body;
    if (matter?.removed ?? false) {
      skipped.add(ImportSkip(ImportSkipReason.trashed, name: fileName));
      return null;
    }

    var title = stem;
    var titled = false;
    final tags = [...?matter?.tags];
    PasteOutput out;
    final files = <ImportedFile>[];
    final pictures = <String, ImportedFile>{};

    if (markdown) {
      final lines = text.split('\n');
      final first = lines.indexWhere((l) => l.trim().isNotEmpty);
      final heading = first < 0 ? null : _heading.firstMatch(lines[first]);
      if (heading != null) {
        final words = _plain(_withoutWikiLinks(heading.group(2)!));
        if (words.isNotEmpty) {
          title = words;
          titled = true;
          lines.removeAt(first);
        }
      }
      var fenced = false;
      final body = <String>[];
      for (final line in lines) {
        if (_fence.hasMatch(line)) {
          fenced = !fenced;
          body.add(line);
          continue;
        }
        if (fenced) {
          body.add(line);
          continue;
        }
        addHashTags(tags, line.replaceAll(_codeSpan, ' '));
        body.add(
          _withoutWikiLinks(
            _withPictures(line, noteDir, folder, files, pictures),
          ),
        );
      }
      final written = writePlainPaste(readNoteMarkdown(body.join('\n')));
      out = PasteOutput(
        text: written.text.replaceAllMapped(
          _fileToken,
          (m) => importFileMark(int.parse(m.group(1)!)),
        ),
        formats: written.formats,
        images: written.images,
      );
    } else {
      out = PasteOutput(text: text);
    }

    if (out.text.trim().isEmpty && !titled) {
      skipped.add(ImportSkip(ImportSkipReason.empty, name: fileName));
      return null;
    }
    final modified = _modified(file) ?? moment;
    final created = matter?.created ?? matter?.updated ?? modified;
    final updated = matter?.updated ?? matter?.created ?? modified;
    final dir = [
      for (final p in parts.take(parts.length - 1)) _withoutNotionId(p),
    ];
    return ImportedNote(
      key: 'md:${parts.join('/')}',
      content: contentFromPaste(
        title,
        out,
        files: files,
        picture: (image) {
          final src = image.src == null ? null : Uri.tryParse(image.src!);
          if (src == null || src.scheme != 'file') return null;
          try {
            return pictures[src.toFilePath()];
          } on UnsupportedError {
            return null;
          }
        },
      ),
      createdAt: created,
      updatedAt: updated,
      folder: dir,
      tags: tags,
    );
  }
}

bool _isText(String name) {
  final lower = name.toLowerCase();
  return lower.endsWith('.md') ||
      lower.endsWith('.markdown') ||
      lower.endsWith('.txt');
}

ImportedNote _renamed(ImportedNote note, String key) => ImportedNote(
  key: key,
  content: note.content,
  createdAt: note.createdAt,
  updatedAt: note.updatedAt,
  folder: note.folder,
  tags: note.tags,
);

DateTime? _modified(File file) {
  try {
    return file.lastModifiedSync();
  } on FileSystemException {
    return null;
  }
}

/// Stands for a file's mark in text the Markdown reader reads, since the
/// reader drops the private-use characters of [importFileMark]. It has the
/// mark's length, so it is swapped back without moving anything.
final RegExp _fileToken = RegExp('\u2997(\\d+)\u2998');

final RegExp _notionId = RegExp(r'\s+[0-9a-fA-F]{32}$');

/// [name] without the id Notion adds to the files and folders it exports.
String _withoutNotionId(String name) {
  final clean = name.replaceFirst(_notionId, '');
  return clean.isEmpty ? name : clean;
}

final RegExp _heading = RegExp(
  r'^ {0,3}(#{1,6})[ \t]+(.+?)(?:[ \t]+#+)?[ \t]*$',
);
final RegExp _fence = RegExp(r'^ {0,3}(`{3,}|~{3,})');
final RegExp _codeSpan = RegExp(r'`[^`\n]*`');
final RegExp _tag = RegExp(
  r'(?<=^|\s)#([\p{L}\p{N}_][\p{L}\p{N}_\-/]*)',
  unicode: true,
);
final RegExp _embed = RegExp(r'!\[\[([^\]|]+?)(?:\|[^\]]*)?\]\]');
final RegExp _image = RegExp(
  r'''!\[([^\]]*)\]\((<[^>]*>|[^)\s]*)(?:\s+(?:"[^"]*"|'[^']*'))?\)''',
);
final RegExp _wiki = RegExp(r'\[\[([^\]\n]+?)\]\]');

/// Adds the "#tags" in [text] to [tags], each once whatever its case.
void addHashTags(List<String> tags, String text) {
  for (final match in _tag.allMatches(text)) {
    final tag = _cleanTag(match.group(1)!);
    if (tag != null && !tags.any((t) => t.toLowerCase() == tag.toLowerCase())) {
      tags.add(tag);
    }
  }
}

String? _cleanTag(String tag) {
  var clean = tag.replaceAll(RegExp(r'[/\-]+$'), '');
  if (clean.isEmpty || RegExp(r'^\d+$').hasMatch(clean)) return null;
  if (clean.length > 32) {
    clean = clean.substring(0, 32).replaceAll(RegExp(r'[/\-]+$'), '');
  }
  return clean.isEmpty ? null : clean;
}

/// "[[Page|shown]]" as "shown", "[[Page#Part]]" as "Page".
String _withoutWikiLinks(String line) => line.replaceAllMapped(_wiki, (m) {
  final inner = m.group(1)!;
  final bar = inner.indexOf('|');
  if (bar >= 0) return inner.substring(bar + 1).trim();
  return inner.split(RegExp(r'[#^]')).first.trim();
});

/// A heading's words with its markdown read away.
String _plain(String markdown) {
  final out = writePlainPaste(readNoteMarkdown(markdown)).text.trim();
  return (out.isEmpty ? markdown : out).replaceAll(RegExp(r'\s+'), ' ').trim();
}

class _FrontMatter {
  _FrontMatter(this.body);

  final String body;
  final tags = <String>[];
  DateTime? created;
  DateTime? updated;
  bool removed = false;
}

/// The YAML block at the top of [text] ("---" lines around it): tags or tag,
/// created or date, updated or modified, and removed, as far as a note app
/// writes them. Null when there is none.
_FrontMatter? _frontMatter(String text) {
  if (!text.startsWith('---')) return null;
  final lines = text.split('\n');
  if (lines.first.trim() != '---') return null;
  final end = lines.indexWhere(
    (l) => l.trim() == '---' || l.trim() == '...',
    1,
  );
  if (end < 0) return null;
  final matter = _FrontMatter(lines.skip(end + 1).join('\n'));
  final values = <String, List<String>>{};
  String? key;
  for (final line in lines.sublist(1, end)) {
    final pair = RegExp(r'^([A-Za-z_][\w -]*):\s*(.*)$').firstMatch(line);
    if (pair != null) {
      key = pair.group(1)!.trim().toLowerCase();
      var value = pair.group(2)!.trim();
      if (value.startsWith('[') && value.endsWith(']')) {
        values[key] = [
          for (final item in value.substring(1, value.length - 1).split(','))
            if (_unquote(item).isNotEmpty) _unquote(item),
        ];
      } else {
        value = _unquote(value);
        values[key] = [if (value.isNotEmpty) value];
      }
      continue;
    }
    final item = RegExp(r'^\s+-\s+(.*)$').firstMatch(line);
    if (item != null && key != null && _unquote(item.group(1)!).isNotEmpty) {
      values[key]!.add(_unquote(item.group(1)!));
    }
  }
  for (final name in ['tags', 'tag']) {
    for (final value in values[name] ?? const <String>[]) {
      for (final part in value.split(RegExp(r'[,\s]+'))) {
        final tag = _cleanTag(part.replaceFirst(RegExp(r'^#+'), ''));
        if (tag != null &&
            !matter.tags.any((t) => t.toLowerCase() == tag.toLowerCase())) {
          matter.tags.add(tag);
        }
      }
    }
  }
  DateTime? date(List<String> names) {
    for (final name in names) {
      final value = values[name]?.firstOrNull;
      final parsed = value == null ? null : DateTime.tryParse(value);
      if (parsed != null) return parsed;
    }
    return null;
  }

  matter.created = date(['created', 'date']);
  matter.updated = date(['updated', 'modified']);
  final removed = values['removed']?.firstOrNull?.toLowerCase();
  matter.removed =
      removed != null &&
      !const {'false', 'no', 'null', '~', '0'}.contains(removed);
  return matter;
}

String _unquote(String value) {
  final v = value.trim();
  return v.length >= 2 &&
          (v.startsWith('"') && v.endsWith('"') ||
              v.startsWith("'") && v.endsWith("'"))
      ? v.substring(1, v.length - 1).trim()
      : v;
}

/// The files under a chosen folder, minus hidden ones, for the pictures its
/// notes refer to.
class _Folder {
  _Folder._(this.root, this.texts, this._byName);

  /// A file chosen on its own: only what is beside it is found.
  _Folder.loose(String directory) : this._(directory, const [], const {});

  factory _Folder.scan(String chosen) {
    final root = chosen.replaceFirst(RegExp(r'[/\\]+$'), '');
    final texts = <String>[];
    final byName = <String, List<String>>{};
    for (final entity in Directory(
      root,
    ).listSync(recursive: true, followLinks: false)) {
      if (entity is! File) continue;
      final relative = entity.path.substring(root.length + 1);
      if (relative
          .split(Platform.pathSeparator)
          .any((p) => p.startsWith('.'))) {
        continue;
      }
      if (_isText(entity.path)) texts.add(entity.path);
      byName
          .putIfAbsent(entity.uri.pathSegments.last.toLowerCase(), () => [])
          .add(entity.path);
    }
    texts.sort();
    for (final paths in byName.values) {
      paths.sort();
    }
    return _Folder._(root, texts, byName);
  }

  final String root;
  final List<String> texts;
  final Map<String, List<String>> _byName;

  String relative(String path) =>
      path.substring(root.length + 1).replaceAll(Platform.pathSeparator, '/');

  /// The file a note refers to as [ref]: beside the note, from the chosen
  /// folder, or anywhere under it by its name. Never one outside the folder.
  File? find(String ref, String noteDir) {
    final String decoded;
    try {
      decoded = Uri.decodeFull(ref.trim()).replaceAll('\\', '/');
    } on ArgumentError {
      return null;
    }
    if (decoded.isEmpty ||
        RegExp(r'^[A-Za-z][A-Za-z0-9+.-]*:').hasMatch(decoded)) {
      return null;
    }
    final canonicalRoot = Directory(root).resolveSymbolicLinksSync();
    for (final base in [noteDir, root]) {
      final candidate = File.fromUri(
        Directory(base).uri.resolveUri(Uri(path: decoded)),
      );
      try {
        final real = candidate.resolveSymbolicLinksSync();
        if (real.startsWith(canonicalRoot + Platform.pathSeparator) &&
            FileSystemEntity.isFileSync(real)) {
          return File(real);
        }
      } on FileSystemException {
        continue;
      }
    }
    final named = _byName[decoded.split('/').last.toLowerCase()];
    return named == null ? null : File(named.first);
  }
}

/// [line] with the pictures and files it embeds put in as the note's own.
/// A picture is written as a link to its file, which [MarkdownSource] reads
/// back by path, and any other file stands as a mark for its place.
String _withPictures(
  String line,
  String noteDir,
  _Folder folder,
  List<ImportedFile> files,
  Map<String, ImportedFile> pictures,
) {
  if (!line.contains('![')) return line;
  String? place(String ref, String alt) {
    final found = folder.find(ref, noteDir);
    if (found == null) return null;
    final name = found.uri.pathSegments.last;
    if (_isText(name)) return null;
    final mime = mimeForFilename(name);
    final file = pictures.putIfAbsent(
      found.path,
      () => ImportedFile(
        name: name,
        mime: mime,
        size: found.lengthSync(),
        read: () async => Uint8List.fromList(await found.readAsBytes()),
      ),
    );
    if (file.isImage) {
      final url = found.uri
          .toString()
          .replaceAll('(', '%28')
          .replaceAll(')', '%29');
      return '![$alt]($url)';
    }
    files.add(file);
    return '\n\n\u2997${files.length - 1}\u2998\n\n';
  }

  return line
      .replaceAllMapped(_embed, (m) {
        final ref = m.group(1)!.trim();
        return place(ref, '') ??
            ref.split('/').last.replaceFirst(RegExp(r'\.md$'), '');
      })
      .replaceAllMapped(_image, (m) {
        final ref = m.group(2)!.replaceAll(RegExp(r'^<|>$'), '');
        return place(ref, m.group(1)!) ?? m.group(0)!;
      });
}
