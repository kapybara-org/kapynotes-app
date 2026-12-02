import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/data/note_attachment.dart';
import 'package:kapy_notes/data/note_format.dart';
import 'package:kapy_notes/import/import_model.dart';
import 'package:kapy_notes/import/sources/markdown.dart';

const _vault = ImportInput('test/fixtures/import/markdown/Vault');
const _notion = ImportInput('test/fixtures/import/markdown/Notion Export');
const _apple = ImportInput('test/fixtures/import/apple-notes/Shopping.md');
const _png = [0x89, 0x50, 0x4E, 0x47];

Directory _temp() {
  final dir = Directory.systemTemp.createTempSync('kapy-import-test-');
  addTearDown(() => dir.deleteSync(recursive: true));
  return dir;
}

File _write(Directory dir, String path, String text) =>
    File('${dir.path}/$path')
      ..createSync(recursive: true)
      ..writeAsStringSync(text);

File _bytes(Directory dir, String path, List<int> bytes) =>
    File('${dir.path}/$path')
      ..createSync(recursive: true)
      ..writeAsBytesSync(bytes);

void main() {
  final now = DateTime(2026, 12, 2, 10);
  final source = MarkdownSource(now: () => now);

  ImportedNote byKey(ImportRead read, String key) =>
      read.notes.singleWhere((n) => n.key == key);

  Future<ImportedNote> one(String name, String text, {Directory? in_}) async {
    final dir = in_ ?? _temp();
    final file = _write(dir, name, text);
    return (await source.read([ImportInput(file.path)])).notes.single;
  }

  group('folder of notes', () {
    test(
      'reads .md and .txt files recursively, keyed by their path from the folder',
      () async {
        final read = await source.read([_vault]);
        expect(read.app, ImportApp.other);
        expect(read.notes.map((n) => n.key).toList(), [
          'md:Meeting notes.md',
          'md:Projects/Kapy launch.md',
          'md:plain.txt',
        ]);
        expect(read.inputNames, ['Vault']);
      },
    );

    test(
      'files a note under its folders from the chosen one, not including it',
      () async {
        final read = await source.read([_vault]);
        expect(byKey(read, 'md:Projects/Kapy launch.md').folder, ['Projects']);
        expect(byKey(read, 'md:Meeting notes.md').folder, isEmpty);
      },
    );

    test(
      'skips hidden folders and files, and says an empty note is empty',
      () async {
        final read = await source.read([_vault]);
        expect(read.notes.any((n) => n.key.contains('obsidian')), isFalse);
        expect(read.skipped.map((s) => (s.reason, s.name)).toList(), [
          (ImportSkipReason.empty, 'empty.md'),
        ]);
        final dir = _temp();
        _write(dir, '.trash/Old.md', 'old');
        _write(dir, '.hidden.md', 'secret');
        _write(dir, 'Shown.md', 'shown');
        _write(dir, 'sub/.git/x.md', 'git');
        final plain = await source.read([ImportInput(dir.path)]);
        expect(plain.notes.map((n) => n.key), ['md:Shown.md']);
      },
    );

    test(
      'reads front matter, inline tags, formats, tasks and a picture',
      () async {
        final note = byKey(
          await source.read([_vault]),
          'md:Projects/Kapy launch.md',
        );
        expect(
          note.content.text,
          'Kapy launch\nShip 1.0 by Friday.\n\n☑ Write changelog\n☐ Record demo\n\n\uFFFC\n\nSee Meeting notes and #urgent.',
        );
        expect(note.tags, ['launch', 'work', 'urgent']);
        expect(note.createdAt, DateTime.parse('2025-06-01T09:00:00Z'));
        expect(note.updatedAt, DateTime.parse('2025-06-03T18:00:00Z'));
        final formats = {
          for (final f in note.content.formats)
            f.format: note.content.text.substring(f.start, f.end),
        };
        expect(formats, {NoteFormat.bold: '1.0', NoteFormat.italic: 'Friday'});
        expect(note.pinned, isFalse);
        expect(note.archived, isFalse);
      },
    );

    test(
      'finds a picture named in an Obsidian embed beside the note',
      () async {
        final note = byKey(
          await source.read([_vault]),
          'md:Projects/Kapy launch.md',
        );
        final place = note.content.files.single;
        expect(note.content.text[place.offset], NoteAttachmentRef.placeholder);
        expect(place.file.name, 'cover.png');
        expect(place.file.mime, 'image/png');
        expect(place.file.isImage, isTrue);
        final bytes = await place.file.read();
        expect(
          bytes,
          File(
            'test/fixtures/import/markdown/Vault/Projects/cover.png',
          ).readAsBytesSync(),
        );
        expect(place.file.size, bytes.length);
      },
    );

    test(
      'finds a picture by a relative, percent-encoded path, and takes the heading as the title',
      () async {
        final note = byKey(await source.read([_vault]), 'md:Meeting notes.md');
        expect(
          note.content.text,
          'Meeting notes\n1. Budget\n2. Hiring\n\n\uFFFC',
        );
        final file = note.content.files.single.file;
        expect(file.name, 'diagram one.png');
        expect((await file.read()).sublist(0, 4), _png);
      },
    );

    test(
      'uses the file\'s own modified time when there is no front matter',
      () async {
        final read = await source.read([_vault]);
        for (final (key, path) in [
          ('md:Meeting notes.md', 'Vault/Meeting notes.md'),
          ('md:plain.txt', 'Vault/plain.txt'),
        ]) {
          final modified = File(
            'test/fixtures/import/markdown/$path',
          ).lastModifiedSync();
          expect(byKey(read, key).createdAt, modified);
          expect(byKey(read, key).updatedAt, modified);
        }
      },
    );

    test('reads a text file as plain text titled by its file name', () async {
      final note = byKey(await source.read([_vault]), 'md:plain.txt');
      expect(note.content.text, 'plain\nJust a text file\nsecond line');
      expect(note.content.formats, isEmpty);
      expect(note.tags, isEmpty);
    });

    test(
      'takes Notion\'s id from titles and folder names but not from the key',
      () async {
        final read = await source.read([_notion]);
        final note = read.notes.single;
        expect(note.key, 'md:Roadmap 3f2a9c0d1e2b4a5c8d7e6f5a4b3c2d1e.md');
        expect(note.content.text.split('\n').first, 'Roadmap');
        expect(note.content.text, contains('Status: In progress'));
        expect(note.content.text, contains('Import'));
        expect(note.folder, isEmpty);

        final dir = _temp();
        _write(
          dir,
          'Team 0123456789abcdef0123456789ABCDEF/Plan 0123456789abcdef0123456789abcdef.md',
          'x',
        );
        final nested = (await source.read([
          ImportInput(dir.path),
        ])).notes.single;
        expect(nested.folder, ['Team']);
        expect(nested.content.text, 'Plan\nx');
      },
    );
  });

  group('loose files', () {
    test('reads Apple Notes\' Markdown export', () async {
      final read = await source.read([_apple]);
      final note = read.notes.single;
      expect(note.key, 'md:Shopping.md');
      expect(note.folder, isEmpty);
      expect(
        note.content.text,
        'Shopping\n☐ Oat milk\n☑ Coffee\n\nRemember the bags',
      );
      final bold = note.content.formats.single;
      expect(bold.format, NoteFormat.bold);
      expect(note.content.text.substring(bold.start, bold.end), 'Remember');
    });

    test('finds pictures only beside a loose file', () async {
      final dir = _temp();
      _bytes(dir, 'a/pic.png', _png);
      _bytes(dir, 'b/other.png', _png);
      final note = _write(
        dir,
        'a/n.md',
        '![[pic.png]]\n![x](../b/other.png)\n![[other.png]]',
      );
      final read = await source.read([ImportInput(note.path)]);
      expect(read.notes.single.content.files.map((f) => f.file.name), [
        'pic.png',
      ]);
    });

    test('keeps two files of the same name from two folders apart', () async {
      final a = _write(_temp(), 'n.md', 'one');
      final b = _write(_temp(), 'n.md', 'two');
      final read = await source.read([
        ImportInput(a.path),
        ImportInput(b.path),
      ]);
      expect(read.notes.map((n) => n.key), ['md:n.md', 'md:n.md~2']);
    });

    test('reads a file given twice once', () async {
      final a = _write(_temp(), 'n.md', 'one');
      final read = await source.read([
        ImportInput(a.path),
        ImportInput(a.path),
      ]);
      expect(read.notes, hasLength(1));
    });
  });

  group('titles', () {
    test('takes the first heading when it opens the file', () async {
      final note = await one('file name.md', '\n# **Bold** title ##\n\nBody');
      expect(note.content.text, 'Bold title\nBody');
    });

    test(
      'takes the file name when the heading does not open the file',
      () async {
        final note = await one('Name.md', 'Intro\n\n# Later\nBody');
        expect(note.content.text.split('\n').first, 'Name');
        expect(note.content.text, contains('Intro'));
        expect(note.content.text, contains('Later'));
      },
    );

    test(
      'keeps a note that is only a heading and skips one with nothing',
      () async {
        final title = await one('x.md', '# Only a title');
        expect(title.content.text, 'Only a title');
        final dir = _temp();
        _write(dir, 'blank.md', '  \n\n');
        _write(dir, 'front.md', '---\ntags: [a]\n---\n');
        final read = await source.read([ImportInput(dir.path)]);
        expect(read.notes, isEmpty);
        expect(read.skipped.map((s) => s.reason), [
          ImportSkipReason.empty,
          ImportSkipReason.empty,
        ]);
      },
    );

    test('reads a file with a byte order mark and CRLF line ends', () async {
      final dir = _temp();
      final file = File('${dir.path}/crlf.md')
        ..writeAsStringSync('\uFEFF# Title\r\n\r\nline one\r\nline two\r\n');
      final note = (await source.read([ImportInput(file.path)])).notes.single;
      expect(note.content.text, 'Title\nline one\nline two');
    });

    test('does not read markdown in a .txt file', () async {
      final note = await one(
        'notes.txt',
        '# not a heading\n- [ ] not a task\n[[not a link]] #nottag',
      );
      expect(
        note.content.text,
        'notes\n# not a heading\n- [ ] not a task\n[[not a link]] #nottag',
      );
      expect(note.tags, isEmpty);
    });
  });

  group('front matter', () {
    test('reads tags in every form, with created and updated', () async {
      final note = await one(
        'a.md',
        '---\ntags:\n  - "Alpha"\n  - #beta\ntag: gamma, delta epsilon\ndate: 2025-01-02\nmodified: "2025-01-03 10:00"\n---\n# T\nbody',
      );
      expect(note.tags, ['Alpha', 'beta', 'gamma', 'delta', 'epsilon']);
      expect(note.createdAt, DateTime.parse('2025-01-02'));
      expect(note.updatedAt, DateTime.parse('2025-01-03 10:00'));
      expect(note.content.text, 'T\nbody');
    });

    test('reads a flow list of tags', () async {
      final note = await one(
        'a.md',
        '---\ntags: [one, "two words", #three]\n---\nbody',
      );
      expect(note.tags, ['one', 'two', 'words', 'three']);
    });

    test(
      'uses the one date it has for both, and the file time when it has none',
      () async {
        final both = await one(
          'a.md',
          '---\ncreated: 2025-01-02T03:04:05Z\n---\nbody',
        );
        expect(both.createdAt, DateTime.parse('2025-01-02T03:04:05Z'));
        expect(both.updatedAt, both.createdAt);
        final none = await one(
          'b.md',
          '---\ntitle: x\ncreated: not a date\n---\nbody',
        );
        expect(none.createdAt, none.updatedAt);
        expect(
          none.createdAt.difference(DateTime.now()).inMinutes.abs(),
          lessThan(5),
        );
      },
    );

    test('skips a removed note as trashed', () async {
      final dir = _temp();
      _write(dir, 'gone.md', '---\nremoved: true\n---\nbody');
      _write(dir, 'dated.md', '---\nremoved: 2025-01-01\n---\nbody');
      _write(dir, 'kept.md', '---\nremoved: false\n---\nbody');
      final read = await source.read([ImportInput(dir.path)]);
      expect(read.notes.map((n) => n.key), ['md:kept.md']);
      expect(read.skipped.map((s) => (s.reason, s.name)).toList(), [
        (ImportSkipReason.trashed, 'dated.md'),
        (ImportSkipReason.trashed, 'gone.md'),
      ]);
    });

    test('leaves a block that never closes in the text', () async {
      final note = await one('a.md', '---\ntags: [x]\nbody');
      expect(note.tags, isEmpty);
      expect(note.content.text, contains('tags: [x]'));
    });
  });

  group('inline tags', () {
    test(
      'become tags; a/b stays a/b; words, headings, numbers and code do not count',
      () async {
        final note = await one(
          'a.md',
          'Title line\n# Heading\n#first and #Second_two and #a/b/ #99 #x-\nfoo#bar https://x.com/#anchor [t](#top)\n`#inline` #FIRST\n```\n#include <x.h>\n```\n##double #',
        );
        expect(note.tags, ['first', 'Second_two', 'a/b', 'x']);
      },
    );

    test('are cut to 32 characters and stay in the text', () async {
      final long = 'a' * 40;
      final note = await one('a.md', 'body #$long');
      expect(note.tags, ['a' * 32]);
      expect(note.content.text, contains('#$long'));
    });

    test('add to the front matter\'s without repeating one', () async {
      final note = await one('a.md', '---\ntags: [work]\n---\nbody #Work #new');
      expect(note.tags, ['work', 'new']);
    });
  });

  group('links and files', () {
    test(
      'keeps the words of wiki links, using an alias when there is one',
      () async {
        final note = await one(
          'a.md',
          '[[Meeting notes]] [[Page#Part]] [[Page|shown]] [[Folder/Page]]',
        );
        expect(note.content.text, 'a\nMeeting notes Page shown Folder/Page');
      },
    );

    test('leaves code alone', () async {
      final note = await one('a.md', '```\nx[[0]] ![[a.png]]\n```');
      expect(note.content.text, contains('x[[0]] ![[a.png]]'));
      expect(note.content.files, isEmpty);
    });

    test('finds a file anywhere under the chosen folder by its name', () async {
      final dir = _temp();
      _bytes(dir, 'deep/er/Pic.PNG', _png);
      _write(dir, 'n.md', 'x\n\n![[pic.png]]\n\n![[deep/er/Pic.PNG|200]]');
      final note = (await source.read([ImportInput(dir.path)])).notes.single;
      expect(note.content.files, hasLength(2));
      expect(note.content.files.map((f) => f.file.name), [
        'Pic.PNG',
        'Pic.PNG',
      ]);
    });

    test(
      'brings a file that is not a picture in as a file in its place',
      () async {
        final dir = _temp();
        _bytes(dir, 'docs/plan.pdf', [37, 80, 68, 70]);
        _write(
          dir,
          'n.md',
          '# N\n\nSee ![[plan.pdf]] and\n\n![the plan](docs/plan.pdf)\n',
        );
        final note = (await source.read([ImportInput(dir.path)])).notes.single;
        expect(note.content.text, 'N\nSee\n\n\uFFFC\n\nand\n\n\uFFFC');
        final file = note.content.files.first.file;
        expect(file.name, 'plan.pdf');
        expect(file.isImage, isFalse);
        expect(file.size, 4);
        expect(await file.read(), [37, 80, 68, 70]);
      },
    );

    test(
      'leaves the name of an embed it cannot find or that is another note',
      () async {
        final dir = _temp();
        _write(dir, 'Other note.md', 'x');
        final note = await one(
          'a.md',
          '![[Missing.png]] ![[Other note]] ![[Other note.md]]',
          in_: dir,
        );
        expect(note.content.text, 'a\nMissing.png Other note Other note');
        expect(note.content.files, isEmpty);
      },
    );

    test('does not read a file from outside the folder', () async {
      final outer = _temp();
      _bytes(outer, 'secret.png', _png);
      final chosen = Directory('${outer.path}/notes')..createSync();
      File('${outer.path}/leak.png').writeAsBytesSync(_png);
      Link('${chosen.path}/link.png').createSync('${outer.path}/leak.png');
      _write(
        chosen,
        'n.md',
        '# N\n![a](../secret.png)\n![b](${outer.path}/secret.png)\n![c](file://${outer.path}/secret.png)\n![d](link.png)\n![[link.png]]',
      );
      final note = (await source.read([ImportInput(chosen.path)])).notes.single;
      expect(note.content.files, isEmpty);
    });

    test('leaves a picture on the web out', () async {
      final note = await one(
        'a.md',
        '# A\n![web](https://example.com/p.png)\ntext',
      );
      expect(note.content.files, isEmpty);
      expect(note.content.text, isNot(contains('\uFFFC')));
      expect(note.content.text, contains('text'));
    });
  });

  group('Apple Notes', () {
    final notes = MarkdownSource(now: () => now, app: ImportApp.appleNotes);

    test('reads its Markdown export into From Apple Notes', () async {
      final read = await notes.read([_apple]);
      expect(read.app, ImportApp.appleNotes);
      expect(read.notes.single.content.text, startsWith('Shopping\n'));
    });

    test('says when a file is not one of its exports', () async {
      await expectLater(
        notes.read([
          const ImportInput('test/fixtures/import/todoist/Home.csv'),
        ]),
        throwsA(
          isA<ImportNotThisApp>().having(
            (e) => e.app,
            'app',
            ImportApp.appleNotes,
          ),
        ),
      );
    });
  });

  group('wrong files', () {
    test('throws when every input is a file that is not text', () async {
      await expectLater(
        source.read([
          const ImportInput('test/fixtures/import/todoist/Home.csv'),
          const ImportInput('test/fixtures/import/keep/takeout-keep.zip'),
        ]),
        throwsA(
          isA<ImportNotThisApp>().having((e) => e.app, 'app', ImportApp.other),
        ),
      );
    });

    test('reads the text among other files', () async {
      final read = await source.read([
        const ImportInput('test/fixtures/import/todoist/Home.csv'),
        _apple,
      ]);
      expect(read.notes.single.key, 'md:Shopping.md');
    });

    test('finds nothing in a folder with no text and does not throw', () async {
      final dir = _temp();
      _bytes(dir, 'a.png', _png);
      final read = await source.read([ImportInput(dir.path)]);
      expect(read.notes, isEmpty);
      expect(read.skipped, isEmpty);
    });
  });

  group('claims', () {
    test('text files and folders', () {
      expect(source.claims(_apple), isTrue);
      expect(
        source.claims(
          const ImportInput('test/fixtures/import/markdown/Vault/plain.txt'),
        ),
        isTrue,
      );
      expect(source.claims(_vault), isTrue);
      expect(source.claims(const ImportInput('x/Note.MARKDOWN')), isTrue);
    });

    test('not other exports', () {
      expect(
        source.claims(
          const ImportInput('test/fixtures/import/todoist/Home.csv'),
        ),
        isFalse,
      );
      expect(
        source.claims(
          const ImportInput('test/fixtures/import/keep/takeout-keep.zip'),
        ),
        isFalse,
      );
      expect(source.claims(const ImportInput('Takeout')), isFalse);
    });
  });
}
