import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/data/note_attachment.dart';
import 'package:kapy_notes/data/note_format.dart';
import 'package:kapy_notes/import/import_model.dart';
import 'package:kapy_notes/import/sources/keep.dart';

const _zip = ImportInput('test/fixtures/import/keep/takeout-keep.zip');

Directory _temp() {
  final dir = Directory.systemTemp.createTempSync('kapy-import-test-');
  addTearDown(() => dir.deleteSync(recursive: true));
  return dir;
}

Directory _unzipped() {
  final dir = _temp();
  final archive = ZipDecoder().decodeBytes(File(_zip.path).readAsBytesSync());
  for (final entry in archive.files.where((f) => f.isFile)) {
    File('${dir.path}/${entry.name}')
      ..createSync(recursive: true)
      ..writeAsBytesSync(entry.readBytes()!);
  }
  return dir;
}

String _json(Map<String, Object?> note) => jsonEncode({
  'color': 'DEFAULT',
  'isTrashed': false,
  'isPinned': false,
  'isArchived': false,
  'title': '',
  'userEditedTimestampUsec': 1700000000000000,
  'createdTimestampUsec': 1690000000000000,
  ...note,
});

DateTime _usec(int usec) => DateTime.fromMicrosecondsSinceEpoch(usec);

void main() {
  final now = DateTime(2026, 12, 2, 10);
  final source = KeepSource(now: () => now);

  Future<ImportRead> readZip() => source.read([_zip]);

  ImportedNote byKey(ImportRead read, String key) =>
      read.notes.singleWhere((n) => n.key == key);

  test('reads every note of the Takeout zip, keyed by its file name', () async {
    final read = await readZip();
    expect(read.app, ImportApp.keep);
    expect(read.notes.map((n) => n.key).toList(), [
      'keep:2024-01-05T10_00_00.000+05_30',
      'keep:Groceries',
      'keep:Voice memo',
      'keep:Wifi password',
    ]);
    expect(read.inputNames, ['takeout-keep.zip']);
    expect(
      read.notes.every((n) => n.folder.isEmpty && n.times.isEmpty),
      isTrue,
    );
    expect(read.notes.every((n) => n.tasks == 0), isTrue);
  });

  test(
    'puts the title first, then the body from the HTML with its bold',
    () async {
      final note = byKey(await readZip(), 'keep:Wifi password');
      expect(
        note.content.text,
        'Wifi password\nNetwork: kapy-home\nPassword is on the router',
      );
      final bold = note.content.formats.single;
      expect(bold.format, NoteFormat.bold);
      expect(note.content.text.substring(bold.start, bold.end), 'kapy-home');
      expect(note.pinned, isTrue);
      expect(note.archived, isFalse);
      expect(note.tags, ['Home']);
      expect(note.createdAt, _usec(1600000000000000));
      expect(note.updatedAt, _usec(1700000000000000));
    },
  );

  test('writes a list as ticked and unticked lines of its own note', () async {
    final note = byKey(await readZip(), 'keep:Groceries');
    expect(
      note.content.text,
      'Groceries\n☐ Milk\n☑ Eggs\n☐ Bread\n${NoteAttachmentRef.placeholder}',
    );
    expect(note.tags, ['Home']);
    expect(note.createdAt, _usec(1650000000000000));
    expect(note.updatedAt, _usec(1710000000000000));
  });

  test(
    'gives a picture its place, name, type and size, and reads it later',
    () async {
      final note = byKey(await readZip(), 'keep:Groceries');
      final place = note.content.files.single;
      expect(note.content.text[place.offset], NoteAttachmentRef.placeholder);
      expect(place.file.name, '1a2b3c.png');
      expect(place.file.mime, 'image/png');
      expect(place.file.isImage, isTrue);
      expect(place.file.size, 73);
      final bytes = await place.file.read();
      expect(bytes.length, 73);
      expect(bytes.sublist(0, 8), [
        0x89,
        0x50,
        0x4E,
        0x47,
        0x0D,
        0x0A,
        0x1A,
        0x0A,
      ]);
      expect((await place.file.read()).length, 73);
    },
  );

  test('brings a voice memo in as a plain file', () async {
    final note = byKey(await readZip(), 'keep:Voice memo');
    expect(note.content.text, 'Voice memo\nIdea for the garden\n\uFFFC');
    final file = note.content.files.single.file;
    expect(file.name, 'memo.3gp');
    expect(file.mime, 'audio/3gpp');
    expect(file.isImage, isFalse);
    expect((await file.read()).length, file.size);
  });

  test(
    'uses the first words as the title of an untitled note, with links',
    () async {
      final note = byKey(await readZip(), 'keep:2024-01-05T10_00_00.000+05_30');
      expect(
        note.content.text,
        'Call the plumber about the kitchen tap\nPlumbers near me (https://example.com/plumbers)',
      );
      expect(note.archived, isTrue);
      expect(note.pinned, isFalse);
      expect(note.tags, ['Work']);
    },
  );

  test('skips trashed and empty notes and says why', () async {
    final read = await readZip();
    expect(
      read.skipped.map((s) => (s.reason, s.name)).toList(),
      containsAll([
        (ImportSkipReason.trashed, 'Old idea'),
        (ImportSkipReason.empty, 'Blank'),
      ]),
    );
    expect(read.skipped, hasLength(2));
    expect(read.notes.any((n) => n.key == 'keep:Old idea'), isFalse);
  });

  test('reads the same notes from the unzipped Takeout folder', () async {
    final fromZip = await readZip();
    final dir = _unzipped();
    final fromFolder = await source.read([ImportInput(dir.path)]);
    expect(fromFolder.notes.map((n) => n.key), fromZip.notes.map((n) => n.key));
    expect(
      fromFolder.notes.map((n) => n.content.text),
      fromZip.notes.map((n) => n.content.text),
    );
    final picture = byKey(
      fromFolder,
      'keep:Groceries',
    ).content.files.single.file;
    expect((await picture.read()).length, 73);

    final keep = await source.read([ImportInput('${dir.path}/Takeout/Keep')]);
    expect(keep.notes.map((n) => n.key), fromZip.notes.map((n) => n.key));
  });

  test(
    'finds a picture whose extension differs between note and zip',
    () async {
      final dir = _temp();
      File('${dir.path}/a.json').writeAsStringSync(
        _json({
          'title': 'Pic',
          'attachments': [
            {'filePath': 'pic.jpg', 'mimetype': 'image/jpeg'},
            {'filePath': 'gone.png', 'mimetype': 'image/png'},
          ],
        }),
      );
      File('${dir.path}/pic.jpeg').writeAsBytesSync([1, 2, 3]);
      final read = await source.read([ImportInput(dir.path)]);
      final files = read.notes.single.content.files;
      expect(files, hasLength(1));
      expect(files.single.file.name, 'pic.jpeg');
      expect(files.single.file.mime, 'image/jpeg');
      expect(await files.single.file.read(), [1, 2, 3]);
    },
  );

  test('keeps keys apart for notes of the same name in two inputs', () async {
    final a = _temp();
    final b = _temp();
    for (final dir in [a, b]) {
      File('${dir.path}/Keep/Same.json')
        ..createSync(recursive: true)
        ..writeAsStringSync(_json({'title': 'Same', 'textContent': dir.path}));
    }
    final read = await source.read([ImportInput(a.path), ImportInput(b.path)]);
    expect(read.notes.map((n) => n.key), ['keep:Same', 'keep:Same~2']);
  });

  test('falls back to the other date, then to now', () async {
    final dir = _temp();
    File('${dir.path}/only-edited.json').writeAsStringSync(
      '{"title":"A","userEditedTimestampUsec":1700000000000000}',
    );
    File(
      '${dir.path}/neither.json',
    ).writeAsStringSync('{"title":"B","userEditedTimestampUsec":0}');
    final read = await source.read([ImportInput(dir.path)]);
    final a = byKey(read, 'keep:only-edited');
    expect(a.createdAt, _usec(1700000000000000));
    expect(byKey(read, 'keep:neither').createdAt, now);
    expect(byKey(read, 'keep:neither').updatedAt, now);
  });

  test('plain text keeps its blank lines', () async {
    final dir = _temp();
    File(
      '${dir.path}/t.json',
    ).writeAsStringSync(_json({'title': 'T', 'textContent': 'one\n\ntwo'}));
    final read = await source.read([ImportInput(dir.path)]);
    expect(read.notes.single.content.text, 'T\none\n\ntwo');
  });

  test('a note with only a checklist or only files is not empty', () async {
    final dir = _temp();
    File('${dir.path}/list.json').writeAsStringSync(
      _json({
        'listContent': [
          {'text': 'x', 'isChecked': true},
          {'text': '  ', 'isChecked': false},
        ],
      }),
    );
    File('${dir.path}/files.json').writeAsStringSync(
      _json({
        'attachments': [
          {'filePath': 'a.bin', 'mimetype': 'application/octet-stream'},
        ],
      }),
    );
    File('${dir.path}/a.bin').writeAsBytesSync([9]);
    final read = await source.read([ImportInput(dir.path)]);
    expect(byKey(read, 'keep:list').content.text, '☑ x');
    expect(byKey(read, 'keep:files').content.files, hasLength(1));
    expect(read.skipped, isEmpty);
  });

  test('a zip entry larger than it says is not inflated past that', () async {
    final archive = Archive()
      ..addFile(
        ArchiveFile.string(
          'Takeout/Keep/Big.json',
          _json({
            'textContent': 'Look',
            'attachments': [
              {'filePath': 'big.bin', 'mimetype': 'application/octet-stream'},
            ],
          }),
        ),
      )
      ..addFile(ArchiveFile.bytes('Takeout/Keep/big.bin', Uint8List(200000)));
    final bytes = Uint8List.fromList(ZipEncoder().encodeBytes(archive));
    const entry = 'Takeout/Keep/big.bin';
    final name = utf8.encode(entry);
    final data = ByteData.sublistView(bytes);
    for (var at = 0; at + 4 < bytes.length; at++) {
      final signature = data.getUint32(at, Endian.little);
      final (nameAt, sizeAt) = switch (signature) {
        0x04034b50 => (30, 22),
        0x02014b50 => (46, 24),
        _ => (0, 0),
      };
      if (nameAt == 0 || at + nameAt + name.length > bytes.length) continue;
      final here = bytes.sublist(at + nameAt, at + nameAt + name.length);
      if (utf8.decode(here, allowMalformed: true) != entry) continue;
      data.setUint32(at + sizeAt, 10, Endian.little);
    }
    final zip = File('${_temp().path}/takeout.zip')..writeAsBytesSync(bytes);

    final read = await source.read([ImportInput(zip.path)]);
    final file = read.notes.single.content.files.single.file;
    expect(file.size, 10);
    await expectLater(file.read(), throwsFormatException);
  });

  test('a bzip2 entry, which would decode whole first, is refused', () async {
    final archive = Archive()
      ..addFile(
        ArchiveFile.string(
          'Takeout/Keep/Packed.json',
          _json({
            'textContent': 'Look',
            'attachments': [
              {
                'filePath': 'packed.bin',
                'mimetype': 'application/octet-stream',
              },
            ],
          }),
        ),
      )
      ..addFile(
        ArchiveFile.bytes('Takeout/Keep/packed.bin', Uint8List(1000))
          ..compression = CompressionType.bzip2,
      );
    final zip = File('${_temp().path}/takeout.zip')
      ..writeAsBytesSync(ZipEncoder().encodeBytes(archive));

    final read = await source.read([ImportInput(zip.path)]);
    final file = read.notes.single.content.files.single.file;
    await expectLater(file.read(), throwsFormatException);
  });

  test('skips a damaged note but reads the rest', () async {
    final dir = _temp();
    File('${dir.path}/bad.json').writeAsStringSync('{"title": ');
    File('${dir.path}/ok.json').writeAsStringSync(_json({'title': 'Ok'}));
    final read = await source.read([ImportInput(dir.path)]);
    expect(read.notes.single.key, 'keep:ok');
    expect(read.skipped.single.reason, ImportSkipReason.unreadable);
    expect(read.skipped.single.name, 'bad.json');
  });

  test('ignores hidden files and unrelated JSON in a folder', () async {
    final dir = _temp();
    File('${dir.path}/other.json').writeAsStringSync('{"name":"x"}');
    File('${dir.path}/__MACOSX/Keep.json').createSync(recursive: true);
    File('${dir.path}/ok.json').writeAsStringSync(_json({'title': 'Ok'}));
    final read = await source.read([ImportInput(dir.path)]);
    expect(read.notes.map((n) => n.key), ['keep:ok']);
    expect(read.skipped, isEmpty);
  });

  test('throws when no input is a Keep export', () async {
    final dir = _temp();
    File('${dir.path}/readme.json').writeAsStringSync('{"a":1}');
    Future<void> expectNot(List<ImportInput> inputs) => expectLater(
      source.read(inputs),
      throwsA(
        isA<ImportNotThisApp>().having((e) => e.app, 'app', ImportApp.keep),
      ),
    );
    await expectNot([ImportInput(dir.path)]);
    await expectNot([
      const ImportInput(
        'test/fixtures/import/todoist/Todoist backup 2026-12-01.zip',
      ),
    ]);
    await expectNot([
      const ImportInput('test/fixtures/import/todoist/Home.csv'),
    ]);
  });

  test('reads the good input when another is not Keep', () async {
    final read = await source.read([
      const ImportInput('test/fixtures/import/todoist/Home.csv'),
      _zip,
    ]);
    expect(read.notes, hasLength(4));
    expect(read.skipped.first, isA<ImportSkip>());
    expect(
      read.skipped
          .where((s) => s.reason == ImportSkipReason.unreadable)
          .map((s) => s.name),
      ['Home.csv'],
    );
  });

  group('claims', () {
    test('a Takeout zip and a Keep or Takeout folder', () {
      expect(source.claims(_zip), isTrue);
      final dir = _unzipped();
      expect(source.claims(ImportInput(dir.path)), isTrue);
      expect(source.claims(ImportInput('${dir.path}/Takeout/Keep')), isTrue);
    });

    test('nothing else', () {
      expect(
        source.claims(
          const ImportInput(
            'test/fixtures/import/todoist/Todoist backup 2026-12-01.zip',
          ),
        ),
        isFalse,
      );
      expect(
        source.claims(const ImportInput('test/fixtures/import/ticktick')),
        isFalse,
      );
      expect(
        source.claims(
          const ImportInput('test/fixtures/import/markdown/Vault/plain.txt'),
        ),
        isFalse,
      );
      expect(
        source.claims(const ImportInput('test/fixtures/import/nope.zip')),
        isFalse,
      );
    });
  });
}
