import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../../paste/paste_tree.dart';
import '../content_builder.dart';
import '../csv.dart';
import '../import_entries.dart';
import '../import_model.dart';
import 'markdown.dart' show addHashTags;

/// Reads the copy of iCloud Notes that Apple sends from its Data and Privacy
/// page, on any device: the zip "iCloud Notes", or its parts "iCloud Notes
/// Part 1 of 3" and on, as downloaded or unzipped.
///
/// What it relies on was settled from published descriptions and readers of
/// the copy, two that agree for each (handoffs/KAP-962 in the Captain's
/// drive): each note is a folder of its own, named for its title, inside a
/// folder named for its Notes folder; its words are a plain .txt file, whose
/// name can end in the moment it was made, in UTC; its pictures and files sit
/// in the same folder or below it; and a "Notes Details" table lists each
/// note's title, when it was made and changed, and whether it is pinned,
/// deleted or holds a drawing. Apple keeps no formatting, so checklists
/// arrive as lines of words. Locked notes aren't in the copy.
///
/// Anything else is read without being relied on: the folders above a note
/// become notebooks as they are, every file below it comes with it, and a
/// note with no row in the table keeps the moment in its file's name.
class AppleCopySource extends ImportCountingSource {
  const AppleCopySource({this.now});

  final DateTime Function()? now;

  @override
  ImportApp get app => ImportApp.appleCopy;

  @override
  bool claims(ImportInput input) {
    if (_copyRoot.hasMatch(input.name)) return true;
    if (input.isDirectory) {
      try {
        return Directory(input.path).listSync().any(
          (e) => e is Directory && _copyRoot.hasMatch(_leafOf(e.path)),
        );
      } on FileSystemException {
        return false;
      }
    }
    if (!input.name.toLowerCase().endsWith('.zip')) return false;
    final head = firstBytesAsText(input.path);
    return head != null &&
        head.startsWith('PK') &&
        head.contains('iCloud Notes');
  }

  @override
  Future<ImportRead> readCounting(
    List<ImportInput> inputs, {
    void Function(int done, int total)? progress,
  }) async {
    final clock = now ?? DateTime.now;
    final skipped = <ImportSkip>[];
    final cutOff = <String>[];
    final files = <String, _Entry>{};
    final open = <ImportEntries>[];
    final parts = <int>{};
    var partsOf = 0;
    String? holds;
    var isCopy = false;
    final pause = ImportPause();

    void part(String name) {
      final match = _partOf.firstMatch(name);
      if (match == null) return;
      parts.add(int.parse(match.group(1)!));
      final of = int.parse(match.group(2)!);
      if (of > partsOf) partsOf = of;
    }

    for (final input in inputs) {
      if (_copyRoot.hasMatch(input.name)) {
        isCopy = true;
        part(input.name);
      } else {
        holds ??= _otherPart(input.name);
      }
      final ImportEntries entries;
      final List<String> names;
      try {
        entries = ImportEntries.of(input);
        names = entries.names.where(importEntryVisible).toList();
        if (names.isEmpty) throw const FormatException('Nothing in it');
      } on Object {
        if (_copyRoot.hasMatch(input.name)) {
          cutOff.add(input.name);
        } else {
          skipped.add(
            ImportSkip(ImportSkipReason.unreadable, name: input.name),
          );
        }
        continue;
      }
      open.add(entries);
      // In a folder that holds the copy among other things, only the copy.
      bool rooted(String name) {
        final cut = name.indexOf('/');
        return cut > 0 && _copyRoot.hasMatch(name.substring(0, cut));
      }

      final inCopy = names.any(rooted);
      for (final name in names) {
        if (inCopy && !rooted(name)) continue;
        var path = name.split('/');
        if (path.length > 1 && _copyRoot.hasMatch(path.first)) {
          isCopy = true;
          part(path.first);
          path = path.sublist(1);
        } else if (path.length > 1) {
          holds ??= _otherPart(path.first);
        }
        files.putIfAbsent(path.join('/'), () => _Entry(entries, name));
      }
    }

    final byDir = <String, List<String>>{};
    for (final path in files.keys) {
      byDir.putIfAbsent(_parentOf(path), () => []).add(path);
    }
    // A note's folder holds a text file named for it. Failing that, a
    // folder with text in it and no such folder below is taken as a note.
    // Text that fits neither, at the top of the copy or several to a
    // folder with none named for it, means a layout this doesn't know.
    final named = <String>{};
    final loose = <String>{};
    final stray = <String>[];
    for (final MapEntry(key: dir, value: inside) in byDir.entries) {
      final texts = inside.where(_isText).toList();
      if (dir.isEmpty) {
        stray.addAll(texts);
      } else if (texts.any((path) => _namedFor(path, dir))) {
        named.add(dir);
      } else if (texts.length == 1) {
        loose.add(dir);
      } else if (texts.isNotEmpty) {
        stray.addAll(texts);
      }
    }
    final noteDirs = {
      for (final dir in named)
        if (!_ancestors(dir).any(named.contains)) dir,
    };
    final above = {
      for (final dir in {...named, ...loose}) ..._ancestors(dir),
    };
    for (final dir in loose) {
      if (_ancestors(dir).any(noteDirs.contains)) continue;
      if (above.contains(dir)) {
        stray.addAll(byDir[dir]!.where(_isText));
      } else {
        noteDirs.add(dir);
      }
    }

    final rows = <_Row>[];
    final details = [
      for (final path in files.keys)
        if (path.toLowerCase().endsWith('.csv') &&
            !_ancestors(path).any(noteDirs.contains))
          path,
    ]..sort();
    for (final path in details) {
      final entry = files[path]!;
      try {
        if (entry.size > _textBytesMax) continue;
        rows.addAll(_rows(_decode(await entry.load())));
      } on Object {
        skipped.add(
          ImportSkip(ImportSkipReason.unreadable, name: _leafOf(path)),
        );
      }
    }

    // Nothing named for the copy and no Notes Details table: another part
    // of Apple's copy, or files of some other kind.
    if (!isCopy && (rows.isEmpty || holds != null)) {
      for (final entries in open) {
        entries.release();
      }
      throw ImportNotThisApp(app, holds: holds);
    }

    void unfamiliar() {
      for (final entries in open) {
        entries.release();
      }
      throw ImportUnfamiliar(app);
    }

    // Refused only when nothing, or hardly anything, fits: a note that
    // doesn't is named below with the files outside every note, and a part
    // left out says so instead.
    final unplaced = {
      for (final path in stray)
        if (!_ancestors(path).any(noteDirs.contains)) _parentOf(path),
    }.length;
    final partLeft =
        (partsOf > 1 && parts.length < partsOf) || cutOff.isNotEmpty;
    if (!partLeft) {
      if (unplaced > noteDirs.length) unfamiliar();
      if (noteDirs.isEmpty &&
          files.keys.any((path) => !path.toLowerCase().endsWith('.csv'))) {
        unfamiliar();
      }
    }

    final within = <String, List<String>>{};
    for (final path in files.keys) {
      final dir = _ancestors(path).where(noteDirs.contains).firstOrNull;
      if (dir != null) {
        within.putIfAbsent(dir, () => []).add(path);
      } else if (!partLeft && !path.toLowerCase().endsWith('.csv')) {
        skipped.add(
          ImportSkip(ImportSkipReason.unreadable, name: _leafOf(path)),
        );
      }
    }

    final found = <_Found>[];
    final ordered = noteDirs.toList()..sort();
    final total = ordered.length;
    progress?.call(0, total);
    for (final (i, dir) in ordered.indexed) {
      await pause();
      final folderName = _leafOf(dir);
      final inside = within[dir]!..sort();
      final textPath = _textOf(dir, folderName, inside);
      final stamp = _stamp.firstMatch(_leafOf(textPath));
      String text;
      try {
        final entry = files[textPath]!;
        if (entry.size > _textBytesMax) {
          throw const FormatException('Too large for a note');
        }
        text = _clean(_decode(await entry.load()));
      } on Object {
        skipped.add(
          ImportSkip(ImportSkipReason.unreadable, name: _leafOf(textPath)),
        );
        progress?.call(i + 1, total);
        continue;
      }
      found.add(
        _Found(
          dir: dir,
          folderName: folderName,
          text: text,
          made: stamp == null ? null : _utcOf(stamp),
          madeRaw: stamp?.group(2)!.replaceAll('_', ':').toUpperCase(),
          attachments: [
            for (final path in inside)
              if (path != textPath) path,
          ],
        ),
      );
      progress?.call(i + 1, total);
    }

    final offset = _match(found, rows);
    // Notes Apple's table lists that no folder brought, beyond what an
    // untitled or doubled note can account for.
    final missing =
        rows.where((row) => !row.claimed && !row.deleted).length -
        found.where((note) => note.row == null).length;
    if (missing > 0 && partsOf <= 1) {
      for (var i = 0; i < missing; i++) {
        skipped.add(const ImportSkip(ImportSkipReason.unreadable));
      }
    }

    final notes = <ImportedNote>[];
    final keys = <String, int>{};
    for (final note in found) {
      final row = note.row;
      final firstLine = note.text.split('\n').first.trim();
      final title = row?.title.trim().isNotEmpty == true
          ? row!.title.trim()
          : firstLine.isNotEmpty
          ? firstLine
          : note.folderName;
      final path = note.dir.split('/');
      final folder = path.sublist(0, path.length - 1);
      if (row?.deleted == true ||
          folder.any((name) => name.toLowerCase() == 'recently deleted')) {
        skipped.add(ImportSkip(ImportSkipReason.trashed, name: title));
        continue;
      }
      final attached = [
        for (final path in note.attachments)
          files[path]!.entries.file(files[path]!.name),
      ];
      if (note.text.trim().isEmpty && attached.isEmpty) {
        skipped.add(
          ImportSkip(
            row?.drawing == true
                ? ImportSkipReason.drawing
                : ImportSkipReason.empty,
            name: title,
          ),
        );
        continue;
      }
      if (row?.drawing == true) {
        skipped.add(ImportSkip(ImportSkipReason.drawing, name: title));
      }
      final body = [
        if (note.text.trim().isNotEmpty) note.text.trimRight(),
        for (var i = 0; i < attached.length; i++) importFileMark(i),
      ].join('\n');
      final created = note.made ?? row?.made?.at(offset);
      final changed = row?.changed?.at(offset);
      final moment = created ?? changed ?? clock().toUtc();
      final tags = <String>[];
      addHashTags(tags, note.text);
      final base =
          'applecopy:${note.madeRaw ?? row?.madeRaw ?? 'in:${note.dir}'}'
          '|${_fold(title)}';
      final seen = keys.update(base, (n) => n + 1, ifAbsent: () => 1);
      notes.add(
        ImportedNote(
          key: seen == 1 ? base : '$base~$seen',
          content: contentFromPaste(
            note.text.trim().isEmpty ? title : '',
            PasteOutput(text: body),
            files: attached,
          ),
          createdAt: moment,
          updatedAt: changed ?? moment,
          folder: folder,
          tags: tags,
          pinned: row?.pinned == true,
        ),
      );
    }

    if (partsOf > 1) {
      for (var n = 1; n <= partsOf; n++) {
        if (!parts.contains(n)) {
          skipped.add(
            ImportSkip(
              ImportSkipReason.partMissing,
              name: 'Part $n of $partsOf',
            ),
          );
        }
      }
    }

    for (final entries in open) {
      if (entries.pending == 0) entries.release();
    }
    return ImportRead(
      app: app,
      notes: notes,
      skipped: skipped,
      cutOff: cutOff,
      inputNames: [for (final input in inputs) input.name],
      cleanUp: () async {
        for (final entries in open) {
          entries.release();
        }
      },
    );
  }
}

/// The name Apple gives the copy's zips and the folder inside each.
final _copyRoot = RegExp(r'^iCloud Notes\b', caseSensitive: false);

final _partOf = RegExp(r'Part (\d+) of (\d+)', caseSensitive: false);

/// Another part of Apple's copy, such as "iCloud Photos Part 1 of 2.zip",
/// named as Apple names it: "iCloud Photos".
String? _otherPart(String name) {
  final clean = name
      .replaceFirst(RegExp(r'\.zip$', caseSensitive: false), '')
      .replaceFirst(RegExp(r'\s*\(\d+\)$'), '')
      .replaceFirst(RegExp(r'\s*Part \d+ of \d+$', caseSensitive: false), '')
      .trim();
  return RegExp(r'^(iCloud|Apple)\s', caseSensitive: false).hasMatch(clean)
      ? clean
      : null;
}

/// A note's text file name: its title, then the moment it was made in UTC,
/// "Week 1-2019-10-08T13:51:05Z.txt". A copy unzipped on Windows can have
/// "_" for ":".
final _stamp = RegExp(
  r'^(.*)-(\d{4}-\d{2}-\d{2}T\d{2}[:_]\d{2}[:_]\d{2}Z)\.txt$',
  caseSensitive: false,
);

DateTime? _utcOf(RegExpMatch stamp) =>
    DateTime.tryParse(stamp.group(2)!.replaceAll('_', ':').toUpperCase());

/// More than any note's words; pictures and files are entries of their own.
const _textBytesMax = 16 << 20;

class _Entry {
  _Entry(this.entries, this.name);

  final ImportEntries entries;
  final String name;

  int get size => entries.size(name);

  Future<Uint8List> load() => entries.load(name);
}

class _Found {
  _Found({
    required this.dir,
    required this.folderName,
    required this.text,
    required this.made,
    required this.madeRaw,
    required this.attachments,
  });

  final String dir;
  final String folderName;
  final String text;
  final DateTime? made;
  final String? madeRaw;
  final List<String> attachments;
  _Row? row;
}

/// A wall-clock time from the table, which names no time zone.
class _Clock {
  const _Clock(this.y, this.mo, this.d, this.h, this.mi, this.s);

  final int y, mo, d, h, mi, s;

  DateTime get asUtc => DateTime.utc(y, mo, d, h, mi, s);

  /// The moment, when the table's times are [offset] ahead of UTC, or read
  /// as this device's own time when the copy doesn't show their offset.
  DateTime at(Duration? offset) => offset == null
      ? DateTime(y, mo, d, h, mi, s).toUtc()
      : asUtc.subtract(offset);
}

class _Row {
  _Row({
    required this.title,
    required this.madeRaw,
    required this.made,
    required this.changed,
    required this.pinned,
    required this.deleted,
    required this.drawing,
  });

  final String title;
  final String madeRaw;
  final _Clock? made;
  final _Clock? changed;
  final bool pinned;
  final bool deleted;
  final bool drawing;
  bool claimed = false;
}

/// "10-08-2019 06:51:05": month first, as the table writes it.
final _clock = RegExp(r'^(\d{2})-(\d{2})-(\d{4})\s+(\d{2}):(\d{2}):(\d{2})$');

_Clock? _clockOf(String cell) {
  final m = _clock.firstMatch(cell.trim());
  if (m == null) return null;
  final [mo, d, y, h, mi, s] = [for (var i = 1; i <= 6; i++) int.parse(m[i]!)];
  if (mo < 1 || mo > 12 || d < 1 || d > 31 || h > 23 || mi > 59 || s > 59) {
    return null;
  }
  return _Clock(y, mo, d, h, mi, s);
}

/// The rows of a "Notes Details" table. A title with a comma in it isn't
/// always quoted, so a row longer than the header gives its extra cells to
/// the title, which comes first.
List<_Row> _rows(String text) {
  final records = parseCsv(text);
  if (records.isEmpty) return const [];
  final header = [for (final h in records.first) h.trim().toLowerCase()];
  int at(bool Function(String h) test) => header.indexWhere(test);
  final titleAt = at((h) => h == 'title');
  final madeAt = at((h) => h.startsWith('created'));
  final changedAt = at((h) => h.startsWith('modified'));
  if (titleAt != 0 || (madeAt < 0 && changedAt < 0)) return const [];
  final pinnedAt = at((h) => h.contains('pinned'));
  final deletedAt = at((h) => h.contains('deleted'));
  final drawingAt = at(
    (h) => h.contains('drawing') || h.contains('handwriting'),
  );
  final rows = <_Row>[];
  for (final cells in records.skip(1)) {
    final extra = cells.length - header.length;
    if (extra < 0) continue;
    String cell(int column) => column < 0
        ? ''
        : column == 0
        ? cells.sublist(0, extra + 1).join(',')
        : cells[column + extra].trim();
    bool yes(int column) =>
        const {'yes', 'true', '1'}.contains(cell(column).toLowerCase());
    final made = cell(madeAt);
    rows.add(
      _Row(
        title: cell(titleAt),
        madeRaw: made,
        made: _clockOf(made),
        changed: _clockOf(cell(changedAt)),
        pinned: yes(pinnedAt),
        deleted: yes(deletedAt),
        drawing: yes(drawingAt),
      ),
    );
  }
  return rows;
}

/// Gives each note its row of the table, and returns how far the table's
/// times are ahead of UTC, when the copy shows it.
///
/// A note whose title has one row takes it. Where a text file's name carries
/// the moment the note was made, those notes show the table's offset, and
/// notes with the same title are then told apart by that moment. A note
/// left with several rows it could be takes none.
Duration? _match(List<_Found> notes, List<_Row> rows) {
  final byTitle = <String, List<_Row>>{};
  for (final row in rows) {
    byTitle.putIfAbsent(_fold(row.title), () => []).add(row);
  }
  List<_Row> rowsFor(_Found note) {
    final firstLine = note.text.split('\n').first;
    final numbered = note.folderName.replaceFirst(RegExp(r'\d+$'), '');
    return {
      for (final key in {note.folderName, numbered, firstLine})
        if (_fold(key).isNotEmpty) ...?byTitle[_fold(key)],
    }.toList();
  }

  final counts = <int, int>{};
  for (final note in notes) {
    final made = note.made;
    final only = rowsFor(note);
    if (made == null || only.length != 1) continue;
    final clock = only.single.made;
    if (clock == null) continue;
    final seconds = clock.asUtc.difference(made).inSeconds;
    final rounded = (seconds / 900).round() * 15;
    if (rounded.abs() > 14 * 60 || (seconds - rounded * 60).abs() > 60) {
      continue;
    }
    counts.update(rounded, (n) => n + 1, ifAbsent: () => 1);
  }
  final offset = counts.isEmpty
      ? null
      : Duration(
          minutes: counts.entries
              .reduce((a, b) => b.value > a.value ? b : a)
              .key,
        );

  if (offset != null) {
    for (final note in notes) {
      final made = note.made;
      if (made == null) continue;
      for (final row in rowsFor(note)) {
        final at = row.made?.at(offset);
        if (!row.claimed &&
            at != null &&
            at.difference(made).inSeconds.abs() <= 60) {
          row.claimed = true;
          note.row = row;
          break;
        }
      }
    }
  }
  for (final note in notes) {
    if (note.row != null) continue;
    final open = [
      for (final row in rowsFor(note))
        if (!row.claimed) row,
    ];
    if (open.length == 1) {
      open.single.claimed = true;
      note.row = open.single;
    }
  }
  return offset;
}

/// A title as compared: no accents, no case, one space between words, and
/// "/" as ":", which a file name can't hold.
String _fold(String text) => text
    .replaceAll(RegExp('[\u0300-\u036f]'), '')
    .replaceAll('/', ':')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim()
    .toLowerCase();

/// The note's own text file among the files in its folder: the one named
/// for the folder, or else the first.
String _textOf(String dir, String folderName, List<String> inside) {
  final texts = [
    for (final path in inside)
      if (_parentOf(path) == dir && _isText(path)) path,
  ];
  return texts.where((path) => _namedFor(path, dir)).firstOrNull ?? texts.first;
}

/// Whether the text file at [path] is named for the folder [dir]: "Week 1"
/// holds "Week 1.txt" or "Week 1-2019-10-08T13:51:05Z.txt", and the second
/// "Groceries", "Groceries1", can hold "Groceries.txt".
bool _namedFor(String path, String dir) {
  final leaf = _leafOf(path);
  final stem =
      _stamp.firstMatch(leaf)?.group(1) ??
      leaf.substring(0, leaf.length - '.txt'.length);
  final folder = _leafOf(dir);
  return _fold(stem) == _fold(folder) ||
      _fold(stem) == _fold(folder.replaceFirst(RegExp(r'\d+$'), ''));
}

bool _isText(String path) => path.toLowerCase().endsWith('.txt');

String _leafOf(String path) {
  final clean = path.replaceAll(Platform.pathSeparator, '/');
  return clean.substring(clean.lastIndexOf('/') + 1);
}

String _parentOf(String path) {
  final cut = path.lastIndexOf('/');
  return cut < 0 ? '' : path.substring(0, cut);
}

/// The folders [path] sits in, nearest first.
Iterable<String> _ancestors(String path) sync* {
  for (var dir = _parentOf(path); dir.isNotEmpty; dir = _parentOf(dir)) {
    yield dir;
  }
}

/// Text in the encoding its first bytes show: UTF-16 with a byte order mark,
/// UTF-8 otherwise.
String _decode(Uint8List bytes) {
  if (bytes.length >= 2 &&
      ((bytes[0] == 0xFF && bytes[1] == 0xFE) ||
          (bytes[0] == 0xFE && bytes[1] == 0xFF))) {
    final little = bytes[0] == 0xFF;
    return String.fromCharCodes([
      for (var i = 2; i + 1 < bytes.length; i += 2)
        little ? bytes[i] | bytes[i + 1] << 8 : bytes[i] << 8 | bytes[i + 1],
    ]);
  }
  final text = utf8.decode(bytes, allowMalformed: true);
  return text.startsWith('\uFEFF') ? text.substring(1) : text;
}

/// The words with one kind of line end, and without the marks that stood
/// for what the copy leaves out, such as a table, or that Import uses for
/// its own files.
String _clean(String text) => text
    .replaceAll('\r\n', '\n')
    .replaceAll('\r', '\n')
    .replaceAll(RegExp('[\uFFFC\uE000\uE001]'), '');
