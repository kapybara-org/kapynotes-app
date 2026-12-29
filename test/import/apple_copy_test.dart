import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/data/note_attachment.dart';
import 'package:kapy_notes/import/import_model.dart';
import 'package:kapy_notes/import/sources/apple_copy.dart';

// Every file here is made up. The layouts follow what published readers and
// descriptions of Apple's copy show (handoffs/KAP-962/format.md in the
// Captain's drive), never anyone's own notes.

Directory _temp() {
  final dir = Directory.systemTemp.createTempSync('kapy-apple-copy-test-');
  addTearDown(() => dir.deleteSync(recursive: true));
  return dir;
}

/// A zip named [name] in a fresh folder, holding [files] by path.
ImportInput _zip(String name, Map<String, Object> files, {Directory? dir}) {
  final archive = Archive();
  for (final MapEntry(key: path, value: content) in files.entries) {
    archive.addFile(
      content is String
          ? ArchiveFile.string(path, content)
          : ArchiveFile.bytes(path, content as List<int>),
    );
  }
  final file = File('${(dir ?? _temp()).path}/$name')
    ..writeAsBytesSync(ZipEncoder().encodeBytes(archive));
  return ImportInput(file.path);
}

/// The same files unzipped into a folder, as a person on a computer might.
ImportInput _folder(String name, Map<String, Object> files) {
  final root = Directory('${_temp().path}/$name')..createSync();
  for (final MapEntry(key: path, value: content) in files.entries) {
    final file = File('${root.path}/$path')..createSync(recursive: true);
    if (content is String) {
      file.writeAsStringSync(content);
    } else {
      file.writeAsBytesSync(content as List<int>);
    }
  }
  return ImportInput(root.path);
}

final _png = Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 1, 2, 3]);

String _details(List<List<String>> rows) => [
  'Title, Created On, Modified On, Pinned, Deleted, Drawing/Handwriting, '
      'ContentHash at Import',
  for (final row in rows) row.join(','),
].join('\n');

void main() {
  final now = DateTime.utc(2026, 12, 29, 9);
  final source = AppleCopySource(now: () => now);

  ImportedNote titled(ImportRead read, String title) =>
      read.notes.singleWhere((n) => n.content.text.split('\n').first == title);

  test('claims Apple’s zip and its parts by name, and nothing else', () {
    final dir = _temp();
    expect(source.claims(_zip('iCloud Notes.zip', {'a': 'b'}, dir: dir)), true);
    expect(
      source.claims(_zip('iCloud Notes Part 2 of 3.zip', {'a': 'b'}, dir: dir)),
      true,
    );
    expect(
      source.claims(
        _zip('copy.zip', {'iCloud Notes/Notes/A/A.txt': 'A'}, dir: dir),
      ),
      true,
    );
    expect(
      source.claims(_zip('takeout.zip', {'Takeout/Keep/a.json': '{}'})),
      false,
    );
    expect(
      source.claims(_folder('iCloud Notes', {'Notes/A/A.txt': 'A'})),
      true,
    );
    expect(source.claims(_folder('Recipes', {'A.txt': 'A'})), false);
  });

  test('reads folders, words, pictures and dates from a dated copy', () async {
    final read = await source.read([
      _zip('iCloud Notes.zip', {
        'iCloud Notes/Epigenetic Control Of Genes/Week 1/'
                'Week 1-2019-10-08T13:51:05Z.txt':
            'Week 1\n\nGenes switch on and off.\nMethyl groups #biology',
        'iCloud Notes/Epigenetic Control Of Genes/Week 1/Attachments/Image.png':
            _png,
        'iCloud Notes/Epigenetic Control Of Genes/Week 1/Attachments/'
            'Paper.pdf': [
          1,
          2,
          3,
        ],
        'iCloud Notes/Notes/Shopping/Shopping-2024-03-01T08:00:00Z.txt':
            'Shopping\nEggs\nMilk',
      }),
    ]);
    expect(read.app, ImportApp.appleCopy);
    expect(read.notes, hasLength(2));

    final week = titled(read, 'Week 1');
    expect(week.folder, ['Epigenetic Control Of Genes']);
    expect(week.createdAt, DateTime.utc(2019, 10, 8, 13, 51, 5));
    expect(week.updatedAt, week.createdAt);
    expect(week.tags, ['biology']);
    expect(
      week.content.text,
      'Week 1\n\nGenes switch on and off.\nMethyl groups #biology\n'
      '${NoteAttachmentRef.placeholder}\n${NoteAttachmentRef.placeholder}',
    );
    final files = [for (final place in week.content.files) place.file];
    expect([for (final f in files) f.name], ['Image.png', 'Paper.pdf']);
    expect(
      [for (final f in files) f.mime],
      ['image/png', 'application/octet-stream'],
    );
    expect(await files.first.read(), _png);
    expect(files.last.size, 3);

    final shopping = titled(read, 'Shopping');
    expect(shopping.folder, ['Notes']);
    expect(shopping.content.text, 'Shopping\nEggs\nMilk');
    expect(shopping.content.files, isEmpty);
    await read.cleanUp?.call();
  });

  test(
    'reads Notes Details for dates, pins, deleted notes and drawings',
    () async {
      final read = await source.read([
        _zip('iCloud Notes.zip', {
          'iCloud Notes/Notes Details.csv': _details([
            [
              'Groceries',
              '01-31-2025 10:11:12',
              '02-01-2025 18:00:00',
              'true',
              'false',
              'false',
              '',
            ],
            [
              'Old plan',
              '02-06-2025 10:11:12',
              '02-07-2025 10:11:12',
              'false',
              'true',
              'false',
              '',
            ],
            [
              'Sketch',
              '02-08-2025 10:11:12',
              '02-09-2025 10:11:12',
              'false',
              'false',
              'true',
              '',
            ],
            [
              'Doodle',
              '02-10-2025 10:11:12',
              '02-11-2025 10:11:12',
              'No',
              'No',
              'Yes',
              '',
            ],
          ]),
          'iCloud Notes/Notes/Groceries/Groceries.txt': 'Groceries\nEggs',
          'iCloud Notes/Notes/Old plan/Old plan.txt': 'Old plan\nGone',
          'iCloud Notes/Notes/Sketch/Sketch.txt': 'Sketch\nBelow it',
          'iCloud Notes/Notes/Doodle/Doodle.txt': '',
        }),
      ]);
      final groceries = titled(read, 'Groceries');
      expect(groceries.pinned, true);
      expect(groceries.createdAt, DateTime(2025, 1, 31, 10, 11, 12).toUtc());
      expect(groceries.updatedAt, DateTime(2025, 2, 1, 18).toUtc());
      expect(titled(read, 'Sketch').pinned, false);
      expect(read.notes, hasLength(2));
      expect(
        [for (final s in read.skipped) (s.reason, s.name)],
        unorderedEquals([
          (ImportSkipReason.trashed, 'Old plan'),
          (ImportSkipReason.drawing, 'Sketch'),
          (ImportSkipReason.drawing, 'Doodle'),
        ]),
      );
    },
  );

  test('works out the table’s time zone from the dated file names', () async {
    final read = await source.read([
      _zip('iCloud Notes.zip', {
        'iCloud Notes/Notes Details.csv': _details([
          [
            'Trip',
            '03-10-2024 15:30:00',
            '03-12-2024 09:00:00',
            'No',
            'No',
            'No',
            'a',
          ],
          [
            'Ideas',
            '05-01-2024 05:30:00',
            '05-02-2024 06:00:00',
            'No',
            'No',
            'No',
            'b',
          ],
          [
            'Ideas',
            '06-01-2024 05:30:00',
            '06-02-2024 06:00:00',
            'No',
            'No',
            'No',
            'c',
          ],
        ]),
        'iCloud Notes/Notes/Trip/Trip-2024-03-10T10:00:00Z.txt': 'Trip',
        'iCloud Notes/Notes/Ideas/Ideas-2024-06-01T00:00:00Z.txt':
            'Ideas\nJune',
        'iCloud Notes/Notes/Ideas1/Ideas-2024-05-01T00:00:00Z.txt':
            'Ideas\nMay',
      }),
    ]);
    // 15:30 in the table is 10:00 UTC, so the table is 5½ hours ahead.
    final trip = titled(read, 'Trip');
    expect(trip.updatedAt, DateTime.utc(2024, 3, 12, 3, 30));
    final june = read.notes.singleWhere((n) => n.content.text.endsWith('June'));
    final may = read.notes.singleWhere((n) => n.content.text.endsWith('May'));
    expect(june.updatedAt, DateTime.utc(2024, 6, 2, 0, 30));
    expect(may.updatedAt, DateTime.utc(2024, 5, 2, 0, 30));
    expect(june.key, isNot(may.key));
  });

  test(
    'a title with an unquoted comma keeps its comma and its dates',
    () async {
      final read = await source.read([
        _zip('iCloud Notes.zip', {
          'iCloud Notes/Notes Details.csv': _details([
            [
              'Eggs, milk',
              '01-02-2025 03:04:05',
              '01-03-2025 03:04:05',
              'Yes',
              'No',
              'No',
              'x',
            ],
          ]),
          'iCloud Notes/Notes/Eggs, milk/Eggs, milk.txt':
              'Eggs, milk\nAnd bread',
        }),
      ]);
      final note = read.notes.single;
      expect(note.pinned, true);
      expect(note.createdAt, DateTime(2025, 1, 2, 3, 4, 5).toUtc());
    },
  );

  test('leaves Recently Deleted out and counts it', () async {
    final read = await source.read([
      _zip('iCloud Notes.zip', {
        'iCloud Notes/Notes/Kept/Kept.txt': 'Kept',
        'iCloud Notes/Recently Deleted/Gone/Gone.txt': 'Gone',
      }),
    ]);
    expect(read.notes.single.content.text, 'Kept');
    expect(read.skipped.single.reason, ImportSkipReason.trashed);
    expect(read.skipped.single.name, 'Gone');
  });

  test('a picture-only note takes its title from its folder', () async {
    final read = await source.read([
      _zip('iCloud Notes.zip', {
        'iCloud Notes/Notes/Whiteboard/Whiteboard.txt': '',
        'iCloud Notes/Notes/Whiteboard/Attachment.png': _png,
        'iCloud Notes/Notes/Nothing/Nothing.txt': '  \n',
      }),
    ]);
    final note = read.notes.single;
    expect(note.content.text, 'Whiteboard\n${NoteAttachmentRef.placeholder}');
    expect(note.content.files.single.file.name, 'Attachment.png');
    expect(read.skipped.single.reason, ImportSkipReason.empty);
    expect(read.skipped.single.name, 'Nothing');
  });

  test(
    'marks for what the copy leaves out are taken out of the words',
    () async {
      final read = await source.read([
        _zip('iCloud Notes.zip', {
          'iCloud Notes/Notes/Gym/Gym.txt':
              'Gym\r\nSets:\uFFFC\r\nSneaky \uE0000\uE001 mark\rEnd',
        }),
      ]);
      final note = read.notes.single;
      expect(note.content.text, 'Gym\nSets:\nSneaky 0 mark\nEnd');
      expect(note.content.files, isEmpty);
    },
  );

  test('reads UTF-8 with or without a byte order mark, and UTF-16', () async {
    final utf16 = <int>[0xFF, 0xFE];
    for (final unit in 'Café\nNaïve'.codeUnits) {
      utf16.addAll([unit & 0xFF, unit >> 8]);
    }
    final read = await source.read([
      _zip('iCloud Notes.zip', {
        'iCloud Notes/Notes/Café/Café.txt': utf16,
        'iCloud Notes/Notes/日記/日記.txt': [
          0xEF,
          0xBB,
          0xBF,
          ...utf8.encode('日記\n晴れ'),
        ],
      }),
    ]);
    expect(titled(read, 'Café').content.text, 'Café\nNaïve');
    expect(titled(read, '日記').content.text, '日記\n晴れ');
  });

  test('brings a note together across the parts of a copy', () async {
    final dir = _temp();
    final read = await source.read([
      _zip('iCloud Notes Part 1 of 2.zip', {
        'iCloud Notes Part 1 of 2/Travel/Rome/Rome-2023-04-01T09:00:00Z.txt':
            'Rome\nColosseum',
      }, dir: dir),
      _zip('iCloud Notes Part 2 of 2.zip', {
        'iCloud Notes Part 2 of 2/Travel/Rome/Attachments/Forum.jpg': _png,
      }, dir: dir),
    ]);
    final note = read.notes.single;
    expect(note.folder, ['Travel']);
    expect(note.content.files.single.file.name, 'Forum.jpg');
    expect(await note.content.files.single.file.read(), _png);
    expect(read.skipped, isEmpty);
    await read.cleanUp?.call();
  });

  test('says which part of the copy wasn’t chosen', () async {
    final read = await source.read([
      _zip('iCloud Notes Part 2 of 3.zip', {
        'iCloud Notes Part 2 of 3/Notes/A/A.txt': 'A',
      }),
    ]);
    expect(read.notes, hasLength(1));
    expect(
      [for (final s in read.skipped) (s.reason, s.name)],
      [
        (ImportSkipReason.partMissing, 'Part 1 of 3'),
        (ImportSkipReason.partMissing, 'Part 3 of 3'),
      ],
    );
  });

  test(
    'another part of Apple’s copy is named, to pick the right one',
    () async {
      await expectLater(
        source.read([
          _zip('iCloud Photos Part 1 of 4.zip', {
            'iCloud Photos Part 1 of 4/Photos/IMG_0001.HEIC': _png,
          }),
        ]),
        throwsA(
          isA<ImportNotThisApp>()
              .having((e) => e.app, 'app', ImportApp.appleCopy)
              .having((e) => e.holds, 'holds', 'iCloud Photos'),
        ),
      );
      await expectLater(
        source.read([
          _zip('holiday.zip', {'Pictures/a.png': _png}),
        ]),
        throwsA(
          isA<ImportNotThisApp>().having((e) => e.holds, 'holds', isNull),
        ),
      );
    },
  );

  test('another part with a text file in it is named, not read', () async {
    await expectLater(
      source.read([
        _zip('iCloud Drive Part 1 of 1.zip', {
          'iCloud Drive Part 1 of 1/Documents/Taxes/readme.txt': 'hello',
          'iCloud Drive Part 1 of 1/Documents/Taxes/return.pdf': _png,
        }),
      ]),
      throwsA(
        isA<ImportNotThisApp>().having((e) => e.holds, 'holds', 'iCloud Drive'),
      ),
    );
    await expectLater(
      source.read([
        _zip('notes.zip', {'Recipes/Soup/Soup.txt': 'Soup'}),
      ]),
      throwsA(isA<ImportNotThisApp>()),
    );
  });

  test('a folder that holds the copy reads only the copy', () async {
    final read = await source.read([
      _folder('Downloads', {
        'iCloud Notes/Notes/A/A.txt': 'A',
        'Recipes/Soup/Soup.txt': 'Soup',
      }),
    ]);
    expect([for (final n in read.notes) n.content.text], ['A']);
  });

  test('a copy cut off in the download is named, not refused', () async {
    final file = File('${_temp().path}/iCloud Notes.zip')
      ..writeAsBytesSync([0x50, 0x4B, 3, 4, 0, 0]);
    final read = await source.read([ImportInput(file.path)]);
    expect(read.notes, isEmpty);
    expect(read.cutOff, ['iCloud Notes.zip']);
  });

  test(
    'the same copy, zipped or unzipped on Windows, gives the same keys',
    () async {
      final zipped = await source.read([
        _zip('iCloud Notes.zip', {
          'iCloud Notes/Notes/A/A-2024-01-01T10:00:00Z.txt': 'A',
          'iCloud Notes/Notes/B/B.txt': 'B',
        }),
      ]);
      final again = await source.read([
        _zip('iCloud Notes.zip', {
          'iCloud Notes/Notes/A/A-2024-01-01T10:00:00Z.txt': 'A',
          'iCloud Notes/Notes/B/B.txt': 'B',
        }),
      ]);
      final unzipped = await source.read([
        _folder('iCloud Notes', {
          'Notes/A/A-2024-01-01T10_00_00Z.txt': 'A',
          'Notes/B/B.txt': 'B',
        }),
      ]);
      List<String> keys(ImportRead read) => [for (final n in read.notes) n.key];
      expect(keys(zipped), keys(again));
      expect(keys(zipped), keys(unzipped));
      expect(keys(zipped).toSet(), hasLength(2));
    },
  );

  group('a copy laid out another way is refused rather than half read', () {
    for (final (what, files) in [
      (
        'a note’s words without a folder of their own',
        {
          'iCloud Notes/Notes/Paint.txt': 'Paint\nThe shed',
          'iCloud Notes/Notes/Bills.txt': 'Bills\nWater',
        },
      ),
      (
        'notes kept as something other than text',
        {
          'iCloud Notes/Notes Details.csv': _details([
            [
              'Paint',
              '01-31-2025 10:11:12',
              '01-31-2025 10:11:12',
              'false',
              'false',
              'false',
              '',
            ],
          ]),
          'iCloud Notes/Notes/Paint/Paint.html': '<p>Paint</p>',
        },
      ),
    ]) {
      test(what, () async {
        await expectLater(
          source.read([_zip('iCloud Notes.zip', files)]),
          throwsA(isA<ImportUnfamiliar>()),
        );
      });
    }
  });

  group('one thing that doesn’t fit is named and the rest come', () {
    for (final (what, files, left) in [
      (
        'words at the top of the copy',
        {'iCloud Notes/Read me.txt': 'About this copy'},
        ['Read me.txt'],
      ),
      (
        'words beside the notes’ folders',
        {'iCloud Notes/Notes/Bills.txt': 'Bills\nWater'},
        ['Bills.txt'],
      ),
      (
        'a note whose words aren’t named for it, with words attached',
        {
          'iCloud Notes/Notes/Trip to the c/Trip to the coast.txt': 'Trip',
          'iCloud Notes/Notes/Trip to the c/Packing.txt': 'Socks',
        },
        ['Packing.txt', 'Trip to the coast.txt'],
      ),
    ]) {
      test(what, () async {
        final read = await source.read([
          _zip('iCloud Notes.zip', {
            ...files,
            'iCloud Notes/Notes/Paint/Paint.txt': 'Paint\nThe shed',
          }),
        ]);
        expect(read.notes.single.content.text, 'Paint\nThe shed');
        expect(
          [for (final s in read.skipped) (s.reason, s.name)],
          unorderedEquals([
            for (final name in left) (ImportSkipReason.unreadable, name),
          ]),
        );
        await read.cleanUp?.call();
      });
    }
  });

  test('a part with only pictures in it asks for every part', () async {
    final read = await source.read([
      _zip('iCloud Notes Part 2 of 2.zip', {
        'iCloud Notes Part 2 of 2/Travel/Rome/Attachments/Forum.jpg': _png,
      }),
    ]);
    expect(read.notes, isEmpty);
    expect(
      [for (final s in read.skipped) (s.reason, s.name)],
      [(ImportSkipReason.partMissing, 'Part 1 of 2')],
      reason: 'its picture belongs to a note in the part left out',
    );
    await read.cleanUp?.call();
  });

  test('notes Apple’s table lists that no folder brings are counted', () async {
    final read = await source.read([
      _zip('iCloud Notes.zip', {
        'iCloud Notes/Notes Details.csv': _details([
          for (final title in ['Paint', 'Bills', 'Trip'])
            [
              title,
              '01-31-2025 10:11:12',
              '01-31-2025 10:11:12',
              'false',
              'false',
              'false',
              '',
            ],
        ]),
        'iCloud Notes/Notes/Paint/Paint.txt': 'Paint\nThe shed',
      }),
    ]);
    expect(read.notes, hasLength(1));
    expect(
      [for (final s in read.skipped) (s.reason, s.name)],
      [
        (ImportSkipReason.unreadable, null),
        (ImportSkipReason.unreadable, null),
      ],
    );
    await read.cleanUp?.call();
  });

  test('a whole two-part copy counts table notes no folder brings', () async {
    final dir = _temp();
    final read = await source.read([
      _zip('iCloud Notes Part 1 of 2.zip', {
        'iCloud Notes Part 1 of 2/Notes Details.csv': _details([
          for (final title in ['Paint', 'Bills', 'Trip'])
            [
              title,
              '01-31-2025 10:11:12',
              '01-31-2025 10:11:12',
              'false',
              'false',
              'false',
              '',
            ],
        ]),
        'iCloud Notes Part 1 of 2/Notes/Paint/Paint.txt': 'Paint\nThe shed',
      }, dir: dir),
      _zip('iCloud Notes Part 2 of 2.zip', {
        'iCloud Notes Part 2 of 2/Notes/Paint/Attachments/Forum.jpg': _png,
      }, dir: dir),
    ]);
    expect(read.notes, hasLength(1));
    expect(
      [for (final s in read.skipped) (s.reason, s.name)],
      [
        (ImportSkipReason.unreadable, null),
        (ImportSkipReason.unreadable, null),
      ],
    );
    await read.cleanUp?.call();
  });

  test('a file outside every note is named as left out', () async {
    final read = await source.read([
      _zip('iCloud Notes.zip', {
        'iCloud Notes/Notes/Cover.jpg': _png,
        'iCloud Notes/Notes/Paint/Paint.txt': 'Paint\nThe shed',
      }),
    ]);
    expect(read.notes, hasLength(1));
    expect(
      [for (final s in read.skipped) (s.reason, s.name)],
      [(ImportSkipReason.unreadable, 'Cover.jpg')],
    );
    await read.cleanUp?.call();
  });

  test('counts the notes as it reads them', () async {
    final heard = <(int, int)>[];
    await source.readCounting([
      _zip('iCloud Notes.zip', {
        for (var i = 0; i < 3; i++) 'iCloud Notes/Notes/N$i/N$i.txt': 'N$i',
      }),
    ], progress: (done, total) => heard.add((done, total)));
    expect(heard.first, (0, 3));
    expect(heard.last, (3, 3));
  });

  test(
    '3,000 notes with pictures are read without reading the pictures',
    () async {
      final files = <String, Object>{};
      for (var i = 0; i < 3000; i++) {
        files['iCloud Notes/Notes/Note $i/Note $i-2025-01-01T00:00:00Z.txt'] =
            'Note $i\nLine';
        files['iCloud Notes/Notes/Note $i/Attachments/Photo.jpg'] = Uint8List(
          2048,
        );
      }
      final input = _zip('iCloud Notes.zip', files);
      final watch = Stopwatch()..start();
      final read = await source.read([input]);
      expect(read.notes, hasLength(3000));
      expect(read.fileCount, 3000);
      expect(read.fileBytes, 3000 * 2048);
      expect(watch.elapsed, lessThan(const Duration(seconds: 20)));
      await read.cleanUp?.call();
    },
  );
}
