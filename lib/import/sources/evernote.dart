import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:xml/xml.dart' show XmlException;
import 'package:xml/xml_events.dart';

import '../../data/note_format.dart';
import '../../paste/html_reader.dart';
import '../../paste/paste_writers.dart';
import '../content_builder.dart';
import '../import_model.dart';
import '../task_lists.dart';

/// Reads Evernote's .enex exports, one file per notebook: the file's name,
/// without ".enex", is the notebook.
///
/// A file is read as a stream of XML events, one note at a time, so one of
/// several gigabytes never sits in memory. Each attachment is decoded from
/// its base64 straight into a temp file and read back only when the note is
/// written.
class EvernoteSource extends ImportSource {
  EvernoteSource({DateTime Function()? now}) : _now = now ?? DateTime.now;

  final DateTime Function() _now;

  @override
  ImportApp get app => ImportApp.evernote;

  @override
  bool claims(ImportInput input) {
    if (input.isDirectory) return false;
    if (input.name.toLowerCase().endsWith('.enex')) return true;
    try {
      final file = File(input.path).openSync();
      try {
        return latin1.decode(file.readSync(512)).contains('<en-export');
      } finally {
        file.closeSync();
      }
    } on FileSystemException {
      return false;
    }
  }

  @override
  Future<ImportRead> read(List<ImportInput> inputs) async {
    final run = _Run(_now);
    for (final input in inputs) {
      if (claims(input)) await run.readFile(input);
    }
    if (run.inputNames.isEmpty && run.skipped.isEmpty) {
      throw ImportNotThisApp(app);
    }
    return ImportRead(
      app: app,
      notes: run.notes,
      skipped: run.skipped,
      cutOff: run.cutOff,
      inputNames: run.inputNames,
      cleanUp: run.cleanUp,
    );
  }
}

const _interesting = {
  'note/title',
  'note/created',
  'note/updated',
  'note/tag',
  'note/content',
  'note/resource/mime',
  'note/resource/data',
  'note/resource/resource-attributes/file-name',
  'note/task/title',
  'note/task/taskStatus',
  'note/task/dueDate',
  'note/task/dueDateUIOption',
};

class _Run {
  _Run(this.now);

  final DateTime Function() now;
  final List<ImportedNote> notes = [];
  final List<ImportSkip> skipped = [];
  final List<String> cutOff = [];
  final List<String> inputNames = [];
  final Set<String> _keys = {};
  final _pause = ImportPause();
  Directory? _temp;
  var _resources = 0;

  /// Reads one file, or leaves it alone when it isn't an Evernote export.
  Future<void> readFile(ImportInput input) async {
    final notebook = input.name.replaceFirst(
      RegExp(r'\.enex$', caseSensitive: false),
      '',
    );
    final path = <String>[];
    final text = StringBuffer();
    String? key;
    _Draft? draft;
    var sawRoot = false;
    var closed = false;

    Future<void> start(String name) async {
      path.add(name);
      final joined = path.skip(1).join('/');
      if (path.length == 2 && name == 'note') draft = _Draft();
      final current = draft;
      if (current == null) return;
      if (joined == 'note/resource') current.resources.add(_Resource());
      if (joined == 'note/task') current.tasks.add(_Task());
      key = _interesting.contains(joined) ? joined : null;
      text.clear();
      if (key == 'note/resource/data') {
        await current.resources.last.begin(await _nextTemp());
      }
    }

    Future<void> end(String name) async {
      final joined = path.skip(1).join('/');
      final current = draft;
      if (current != null && key != null && key == joined) {
        await current.commit(joined.substring('note/'.length), text.toString());
      }
      if (path.length == 2 && name == 'note' && current != null) {
        draft = null;
        await _finishNote(current, notebook);
        await _pause();
      }
      if (path.length == 1) closed = true;
      path.removeLast();
      key = null;
    }

    try {
      final events = File(input.path)
          .openRead()
          .transform(const Utf8Decoder(allowMalformed: true))
          .toXmlEvents()
          .flatten();
      await for (final event in events) {
        switch (event) {
          case XmlStartElementEvent():
            if (path.isEmpty && !sawRoot) {
              if (event.name != 'en-export') return;
              sawRoot = true;
            }
            await start(event.name);
            if (event.isSelfClosing) await end(event.name);
          case XmlEndElementEvent():
            if (path.isNotEmpty) await end(event.name);
          case XmlTextEvent(:final value) || XmlCDATAEvent(:final value):
            if (key == 'note/resource/data') {
              await draft?.resources.last.feed(value);
            } else if (key != null) {
              text.write(value);
            }
          default:
        }
      }
    } on XmlException {
      if (!sawRoot) return;
    } on FormatException {
      if (!sawRoot) return;
    } on FileSystemException {
      skipped.add(ImportSkip(ImportSkipReason.unreadable, name: input.name));
      return;
    }
    if (!sawRoot) return;
    inputNames.add(input.name);
    if (!closed) cutOff.add(input.name);
  }

  Future<void> cleanUp() async {
    final temp = _temp;
    _temp = null;
    if (temp != null && await temp.exists()) await temp.delete(recursive: true);
  }

  Future<String> _nextTemp() async {
    _temp ??= await Directory.systemTemp.createTemp('kapy-import-');
    return '${_temp!.path}${Platform.pathSeparator}r${_resources++}';
  }

  Future<void> _finishNote(_Draft draft, String notebook) async {
    final created =
        _date(draft.created) ?? _date(draft.updated) ?? now().toUtc();
    final updated = _date(draft.updated) ?? created;
    final title = draft.title.trim();
    final noteKey = _uniqueKey(
      'evernote:$notebook:${created.millisecondsSinceEpoch}:$title',
    );
    final resources = draft.resources.where((r) => r.valid).toList();
    final byHash = {for (final r in resources.reversed) r.hash!: r};
    final used = <_Resource>{};
    final files = <ImportedFile>[];
    final pictures = <String, ImportedFile>{};

    String place(_Resource resource) {
      used.add(resource);
      if (resource.isPicture) {
        final src = Uri.file(resource.path!).toString();
        pictures[src] = resource.file;
        return '<img src="$src">';
      }
      files.add(resource.file);
      return '<div>${importFileMark(files.length - 1)}</div>';
    }

    final enml = draft.content;
    final hadCrypt = RegExp(
      '<en-crypt\\b',
      caseSensitive: false,
    ).hasMatch(enml);
    final html = StringBuffer(
      enml
          .replaceAll(
            RegExp(
              r'<en-crypt\b[^>]*?(?:/>|>.*?</en-crypt>)',
              caseSensitive: false,
              dotAll: true,
            ),
            '',
          )
          .replaceAllMapped(
            RegExp(r'<en-todo\b([^>]*?)/?>(?:</en-todo>)?'),
            (m) =>
                RegExp('checked\\s*=\\s*["\']true["\']').hasMatch(m.group(1)!)
                ? '<input type="checkbox" checked>'
                : '<input type="checkbox">',
          )
          .replaceAllMapped(
            RegExp(r'<li\b[^>]*--en-checked\s*:\s*(true|false)[^>]*>'),
            (m) => m.group(1) == 'true'
                ? '<li><input type="checkbox" checked>'
                : '<li><input type="checkbox">',
          )
          .replaceAllMapped(RegExp(r'<en-media\b([^>]*?)/?>(?:</en-media>)?'), (
            m,
          ) {
            final hash = RegExp(
              'hash\\s*=\\s*["\']([0-9a-fA-F]+)["\']',
            ).firstMatch(m.group(1)!)?.group(1);
            final resource = hash == null ? null : byHash[hash.toLowerCase()];
            return resource == null ? '' : place(resource);
          }),
    );
    for (final resource in resources) {
      if (!used.contains(resource)) html.write(place(resource));
    }

    final dated = <ImportedTask>[];
    final undated = <_Task>[];
    for (final task in draft.tasks) {
      if (task.title.isEmpty) continue;
      final due = _date(task.dueDate)?.toLocal();
      if (due == null) {
        undated.add(task);
        continue;
      }
      dated.add(
        ImportedTask(
          text: task.title,
          done: task.done,
          due: DateTime(due.year, due.month, due.day),
          dueMinute: task.dueDateUiOption.contains('time')
              ? due.hour * 60 + due.minute
              : null,
        ),
      );
    }
    final out = writePlainPaste(HtmlPasteReader().read(html.toString()));
    var content = contentFromPaste(
      title,
      out,
      picture: (image) => pictures[image.src],
      files: files,
    );
    if (undated.isNotEmpty) {
      final text = StringBuffer(content.text);
      if (content.text.isNotEmpty) text.write('\n\n');
      final start = text.length;
      text.write('Tasks');
      final end = text.length;
      for (final task in undated) {
        text.write('\n${task.done ? '☑' : '☐'} ${task.title}');
      }
      content = ImportedContent(
        text: text.toString(),
        formats: [
          ...content.formats,
          NoteFormatRange(start: start, end: end, format: NoteFormat.subtitle),
        ],
        files: content.files,
      );
    }
    final dayNotes = [
      if (dated.isNotEmpty)
        for (final note in taskListNotes(
          key: '$noteKey:tasks',
          list: title.isEmpty ? 'Tasks' : title,
          folder: [notebook],
          tasks: dated,
          createdAt: created,
          updatedAt: updated,
          now: now(),
        ))
          if (note.day != null) note,
    ];

    final name = title.isEmpty ? null : title;
    if (hadCrypt &&
        !out.hasWords &&
        content.files.isEmpty &&
        draft.tasks.isEmpty) {
      skipped.add(ImportSkip(ImportSkipReason.locked, name: name));
      return;
    }
    if (content.text.isEmpty && content.files.isEmpty) {
      if (dayNotes.isEmpty) {
        skipped.add(ImportSkip(ImportSkipReason.empty, name: name));
      }
      notes.addAll(dayNotes);
      return;
    }
    notes.add(
      ImportedNote(
        key: noteKey,
        content: content,
        createdAt: created,
        updatedAt: updated,
        folder: [notebook],
        tags: draft.tags,
        tasks: RegExp(
          r'^[ \t]*[☐☑] ',
          multiLine: true,
        ).allMatches(content.text).length,
      ),
    );
    notes.addAll(dayNotes);
  }

  String _uniqueKey(String key) {
    if (_keys.add(key)) return key;
    for (var n = 2; ; n++) {
      if (_keys.add('$key#$n')) return '$key#$n';
    }
  }

  static DateTime? _date(String? value) {
    final m = RegExp(
      r'^(\d{4})(\d\d)(\d\d)T(\d\d)(\d\d)(\d\d)Z?$',
    ).firstMatch(value?.trim() ?? '');
    if (m == null) return null;
    final [y, mo, d, h, mi, s] = [
      for (var i = 1; i <= 6; i++) int.parse(m.group(i)!),
    ];
    return DateTime.utc(y, mo, d, h, mi, s);
  }
}

class _Task {
  String title = '';
  String status = '';
  String dueDate = '';
  String dueDateUiOption = '';

  bool get done => status == 'completed';
}

class _Draft {
  String title = '';
  String created = '';
  String updated = '';
  String content = '';
  final List<String> tags = [];
  final List<_Resource> resources = [];
  final List<_Task> tasks = [];

  Future<void> commit(String key, String value) async {
    switch (key) {
      case 'title':
        title = value;
      case 'created':
        created = value;
      case 'updated':
        updated = value;
      case 'content':
        content = value;
      case 'tag':
        if (value.trim().isNotEmpty) tags.add(value.trim());
      case 'resource/mime':
        resources.last.mime = value.trim();
      case 'resource/data':
        await resources.last.finish();
      case 'resource/resource-attributes/file-name':
        resources.last.name = value.trim();
      case 'task/title':
        tasks.last.title = value.trim().replaceAll(RegExp(r'\s+'), ' ');
      case 'task/taskStatus':
        tasks.last.status = value.trim();
      case 'task/dueDate':
        tasks.last.dueDate = value;
      case 'task/dueDateUIOption':
        tasks.last.dueDateUiOption = value.trim();
    }
  }
}

class _DigestCatcher implements Sink<Digest> {
  Digest? value;

  @override
  void add(Digest data) => value = data;

  @override
  void close() {}
}

/// One attachment, decoded to disk as its base64 arrives.
class _Resource {
  String mime = '';
  String name = '';
  String? path;
  String? hash;
  int size = 0;
  var _broken = false;
  var _pending = '';
  RandomAccessFile? _file;
  final _DigestCatcher _digest = _DigestCatcher();
  late final ByteConversionSink _hasher = md5.startChunkedConversion(_digest);

  bool get valid => hash != null && !_broken && size > 0;

  bool get isPicture => mime.startsWith('image/') && !mime.contains('svg');

  late final ImportedFile file = ImportedFile(
    name: name.isEmpty ? _fallbackName : name,
    mime: mime.isEmpty ? 'application/octet-stream' : mime,
    size: size,
    read: () => File(path!).readAsBytes(),
  );

  String get _fallbackName {
    const extensions = {
      'image/png': 'png',
      'image/jpeg': 'jpg',
      'image/gif': 'gif',
      'image/webp': 'webp',
      'application/pdf': 'pdf',
    };
    final extension = extensions[mime];
    return extension == null ? 'attachment' : 'attachment.$extension';
  }

  Future<void> begin(String target) async {
    path = target;
    _file = await File(target).open(mode: FileMode.write);
  }

  Future<void> feed(String chunk) async {
    const slice = 1 << 20;
    for (var i = 0; i < chunk.length; i += slice) {
      await _consume(chunk.substring(i, min(i + slice, chunk.length)));
    }
  }

  Future<void> _consume(String piece) async {
    if (_broken) return;
    _pending += piece.replaceAll(RegExp(r'\s+'), '');
    final usable = _pending.length - _pending.length % 4;
    if (usable == 0) return;
    final block = _pending.substring(0, usable);
    _pending = _pending.substring(usable);
    await _write(block);
  }

  Future<void> _write(String block) async {
    final Uint8List bytes;
    try {
      bytes = base64.decode(block);
    } on FormatException {
      _broken = true;
      return;
    }
    size += bytes.length;
    _hasher.add(bytes);
    await _file!.writeFrom(bytes);
  }

  Future<void> finish() async {
    if (_pending.isNotEmpty && !_broken) {
      final padded = _pending.padRight((_pending.length + 3) ~/ 4 * 4, '=');
      _pending = '';
      await _write(padded);
    }
    await _file?.close();
    _file = null;
    _hasher.close();
    hash = _digest.value?.toString();
  }
}
