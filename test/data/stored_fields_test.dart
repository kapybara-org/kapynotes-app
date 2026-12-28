import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/data/data_version.dart';

/// Holds [kDataVersion] to its promise: it rises whenever a field is added
/// to what Kapy Notes writes into a person's notes, tasks, notebooks, chats
/// and the files beside them. A copy from before that field would read the
/// note, re-save it without the field, and the field would be gone.
///
/// test/data/stored_fields.txt lists those fields file by file, read from
/// the source rather than from a sample store, so a field that is written
/// only now and then is listed too. It also names every other file that
/// writes into the store, with why its values aren't listed one by one.
///
/// A file comes into the list as "new" and is filled in once, as it is,
/// by whoever judged what it already writes. From then on a "fields" line
/// is held to its fields, an empty one too.
const _listPath = 'test/data/stored_fields.txt';

/// A key in a map literal or map pattern: `'body': …` or `if (x) 'at': …`,
/// not the middle of `a ? 'x' : 'y'` or a `case 'x':`.
final _mapKey = RegExp(r'''(['"])([A-Za-z_][A-Za-z0-9_]*)\1\s*:(?!:)''');

/// A key held in a constant, as lib/crdt/note_doc.dart keeps them. The
/// store's own top-level keys have a version in them (`notes.v2`), and an
/// older copy keeps a top-level key it doesn't know, so those aren't fields.
final _constKey = RegExp(
  r'''static const String _?[A-Za-z]*Key = '([A-Za-z_][A-Za-z0-9_]*)';''',
);

/// What writes into the store: a `put` or `putNow` on it.
final _writesStore = RegExp(
  r'\b(_store|store|_cache|cache|_local|local)\.(put|putNow)\(',
);

/// What turns a type into a map that can be stored: a `toJson`, `toMap`,
/// `encode` or `toStore` that returns one.
final _makesMap = RegExp(
  r'\bMap<String,\s*(Object\?|Object|dynamic)>\s+'
  r'(toJson|toMap|encode|toStore)\w*\s*\(',
);

final _import = RegExp(r"""^(?:import|export)\s+'([^']+)'""", multiLine: true);

/// The files under lib that [path] imports or exports.
List<String> _importsOf(String path) {
  const package = 'package:kapy_notes/';
  final dir = File(path).parent.uri;
  return [
    for (final match in _import.allMatches(File(path).readAsStringSync()))
      if (match[1]!.startsWith(package))
        'lib/${match[1]!.substring(package.length)}'
      else if (!match[1]!.contains(':'))
        dir.resolve(match[1]!).path,
  ].where((target) => File(target).existsSync()).toList();
}

Set<String> _fieldsIn(String source) {
  final fields = <String>{};
  for (final match in _mapKey.allMatches(source)) {
    var at = match.start - 1;
    while (at >= 0 && ' \t\n'.contains(source[at])) {
      at--;
    }
    if (at >= 0 && '{,()'.contains(source[at])) fields.add(match[2]!);
  }
  for (final match in _constKey.allMatches(source)) {
    fields.add(match[1]!);
  }
  return fields;
}

class _List {
  _List(this.dataVersion, this.fields, this.fresh, this.keeps);

  final int dataVersion;
  final Map<String, Set<String>> fields;

  /// Files listed as "new", to be filled in as they are.
  final Set<String> fresh;
  final Map<String, String> keeps;

  bool has(String path) =>
      fields.containsKey(path) ||
      fresh.contains(path) ||
      keeps.containsKey(path);

  static _List read() {
    var version = 0;
    final fields = <String, Set<String>>{};
    final fresh = <String>{};
    final keeps = <String, String>{};
    for (final line in File(_listPath).readAsLinesSync()) {
      if (line.startsWith('dataVersion ')) {
        version = int.parse(line.substring('dataVersion '.length));
      } else if (line.startsWith('fields ')) {
        final colon = line.indexOf(':');
        fields[line.substring(7, colon)] = line
            .substring(colon + 1)
            .trim()
            .split(' ')
            .where((field) => field.isNotEmpty)
            .toSet();
      } else if (line.startsWith('new ')) {
        fresh.add(line.substring(4, line.indexOf(':')));
      } else if (line.startsWith('keeps ')) {
        final colon = line.indexOf(':');
        keeps[line.substring(6, colon)] = line.substring(colon + 1).trim();
      }
    }
    return _List(version, fields, fresh, keeps);
  }

  String write(Map<String, Set<String>> found) {
    final out = StringBuffer()
      ..writeln(_header.trim())
      ..writeln()
      ..writeln('dataVersion $kDataVersion')
      ..writeln();
    for (final path in found.keys.toList()..sort()) {
      out.writeln('fields $path: ${(found[path]!.toList()..sort()).join(' ')}');
    }
    out.writeln();
    for (final path in keeps.keys.toList()..sort()) {
      out.writeln('keeps $path: ${keeps[path]}');
    }
    return out.toString();
  }
}

const _header = '''
# Every field Kapy Notes writes into a person's notes, tasks, notebooks,
# chats and the files beside them, by the file that writes it, and the data
# version they were written at. Read by test/data/stored_fields_test.dart.
#
# A new field here means a copy from before it would drop it the next time
# it saved. So adding one raises kDataVersion in lib/data/data_version.dart;
# a copy that finds a newer data version opens nothing and asks to be
# updated. Then: UPDATE_STORED_FIELDS=1 flutter test test/data/stored_fields_test.dart
#
# A file is added as "new <path>:" and filled in by the command above,
# which writes it as it stands, whatever it already stores. From then on
# its "fields" line holds it, an empty one too.
#
# "keeps" names each other file that writes into the store, with why its
# values aren't listed: an older copy keeps a top-level key it doesn't know,
# and settings, hints and caches it may reset lose nothing a person wrote.
# It also names a file a listed one brings in whose maps are never stored.
''';

void main() {
  final list = _List.read();

  Set<String> fieldsOf(String path) => File(path).existsSync()
      ? _fieldsIn(File(path).readAsStringSync())
      : <String>{};

  test('the list was written at the data version the app has', () {
    expect(
      list.dataVersion,
      kDataVersion,
      reason:
          'kDataVersion is $kDataVersion but $_listPath was written at '
          '${list.dataVersion}. Run UPDATE_STORED_FIELDS=1 flutter test '
          'test/data/stored_fields_test.dart.',
    );
  });

  test('a field added to what is stored raises the data version', () {
    final now = {for (final path in list.fields.keys) path: fieldsOf(path)};
    final added = <String>[
      for (final path in now.keys)
        for (final field in now[path]!.difference(list.fields[path]!))
          '$path: $field',
    ];
    final gone = <String>[
      for (final path in now.keys)
        for (final field in list.fields[path]!.difference(now[path]!))
          '$path: $field',
    ];
    if (Platform.environment['UPDATE_STORED_FIELDS'] == '1') {
      if (added.isNotEmpty && list.dataVersion >= kDataVersion) {
        fail(
          'New stored fields (${added.join(', ')}) need kDataVersion raised '
          'in lib/data/data_version.dart before the list is written again. '
          'A copy of Kapy Notes from before them would drop them.',
        );
      }
      File(_listPath).writeAsStringSync(
        list.write({
          ...now,
          for (final path in list.fresh) path: fieldsOf(path),
        }),
      );
      return;
    }
    expect(
      list.fresh,
      isEmpty,
      reason:
          'These files are listed as new and not filled in yet. Run '
          'UPDATE_STORED_FIELDS=1 flutter test test/data/stored_fields_test.dart.',
    );
    expect(
      added,
      isEmpty,
      reason:
          'These fields are new to what Kapy Notes stores. A copy from '
          'before them would drop them the next time it saved, so raise '
          'kDataVersion in lib/data/data_version.dart, then run '
          'UPDATE_STORED_FIELDS=1 flutter test test/data/stored_fields_test.dart.',
    );
    expect(
      gone,
      isEmpty,
      reason:
          'These fields are no longer written. Nothing is lost by that, so '
          'kDataVersion can stay; run UPDATE_STORED_FIELDS=1 flutter test '
          'test/data/stored_fields_test.dart to write the list again.',
    );
  });

  test('every file that writes into the store is in the list', () {
    final writers = [
      for (final entity in Directory('lib').listSync(recursive: true))
        if (entity is File &&
            entity.path.endsWith('.dart') &&
            !entity.path.endsWith('.g.dart') &&
            _writesStore.hasMatch(entity.readAsStringSync()))
          entity.path.replaceAll(r'\', '/'),
    ];
    final unlisted = [
      for (final path in writers)
        if (!list.has(path)) path,
    ];
    expect(
      unlisted,
      isEmpty,
      reason:
          'These files write into the store and $_listPath doesn\'t say '
          'what they write. Add each as "new <path>:" when it stores '
          'something a person wrote (then UPDATE_STORED_FIELDS=1 fills it '
          'in), or as "keeps <path>: <why>" when an older copy loses '
          'nothing a person wrote by resetting it.',
    );
  });

  test('every stored type a listed file brings in is in the list', () {
    // A listed file stores other types by their toJson, whose fields are in
    // the files that declare them, so those files are listed too.
    final unlisted = <String, Set<String>>{};
    for (final path in [...list.fields.keys, ...list.fresh]) {
      if (!File(path).existsSync()) continue;
      for (final imported in _importsOf(path)) {
        if (list.has(imported)) continue;
        if (!_makesMap.hasMatch(File(imported).readAsStringSync())) continue;
        (unlisted[imported] ??= {}).add(path);
      }
    }
    expect(
      [
        for (final entry in unlisted.entries)
          '${entry.key}, from ${entry.value.join(' and ')}',
      ],
      isEmpty,
      reason:
          'Listed files bring in these files, which turn a type into a map. '
          'Add each as "new <path>:" when what it makes is stored with '
          'notes or chats, or as "keeps <path>: <why>" when it is not.',
    );
  });

  test('reads keys from map literals, not from ternaries or cases', () {
    expect(
      _fieldsIn('''
        Map<String, Object?> toJson() => {
          'id': id,
          if (at != null) 'at': at,
          "kind": kind,
        };
        final word = done ? 'yes' : 'no';
        switch (x) { case 'old': break; }
        static const String _fmtKey = 'fmt';
        static const String _key = 'notes.v2';
      '''),
      {'id', 'at', 'kind', 'fmt'},
    );
  });
}
