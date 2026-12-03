import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/data/note_format.dart';
import 'package:kapy_notes/import/import_model.dart';
import 'package:kapy_notes/import/sources/evernote.dart';

const _fixtures = 'test/fixtures/import/evernote';

const _head =
    '<?xml version="1.0" encoding="UTF-8"?>\n'
    '<!DOCTYPE en-export SYSTEM "http://xml.evernote.com/pub/evernote-export4.dtd">\n'
    '<en-export export-date="20261201T090000Z" application="Evernote" version="10.105.4">\n';

String _note({
  String title = 'Note',
  String created = '20240101T100000Z',
  String body = '<div>Words</div>',
  String extra = '',
}) =>
    '<note><title>$title</title><created>$created</created>'
    '<updated>$created</updated><content><![CDATA['
    '<?xml version="1.0" encoding="UTF-8"?><en-note>$body</en-note>'
    ']]></content>$extra</note>\n';

String _resource(List<int> bytes, String mime, {String? name, int wrap = 76}) {
  final encoded = base64.encode(bytes);
  final lines = [
    for (var i = 0; i < encoded.length; i += wrap)
      encoded.substring(
        i,
        i + wrap > encoded.length ? encoded.length : i + wrap,
      ),
  ].join('\n');
  final attributes = name == null
      ? ''
      : '<resource-attributes><file-name>$name</file-name></resource-attributes>';
  return '<resource><data encoding="base64">$lines</data><mime>$mime</mime>'
      '$attributes</resource>';
}

String _media(List<int> bytes, String mime) =>
    '<en-media hash="${md5.convert(bytes)}" type="$mime"/>';

String _task(
  String title, {
  String status = 'open',
  String? due,
  String option = 'date_only',
}) {
  final date = due == null
      ? ''
      : '<dueDate>$due</dueDate><dueDateUIOption>$option</dueDateUIOption>';
  return '<task><title>$title</title><taskStatus>$status</taskStatus>$date</task>';
}

void main() {
  late Directory dir;
  final source = EvernoteSource(now: () => DateTime(2026, 12, 2));

  setUp(() => dir = Directory.systemTemp.createTempSync('kapy-evernote-test-'));
  tearDown(() => dir.deleteSync(recursive: true));

  ImportInput fixture(String name) => ImportInput('$_fixtures/$name');

  ImportInput write(String name, String text) {
    final file = File('${dir.path}/$name')..writeAsStringSync(text);
    return ImportInput(file.path);
  }

  Future<ImportRead> readOne(List<String> notes, {String name = 'Book.enex'}) =>
      source.read([write(name, '$_head${notes.join()}</en-export>\n')]);

  group('the Travel fixture', () {
    late ImportRead read;
    setUp(() async => read = await source.read([fixture('Travel.enex')]));

    test('keeps the notes and leaves out the locked and empty ones', () {
      expect(read.app, ImportApp.evernote);
      expect(read.inputNames, ['Travel.enex']);
      expect(read.cutOff, isEmpty);
      expect(read.notes.map((n) => n.key), [
        'evernote:Travel:1710231300000:Lisbon trip',
        'evernote:Travel:1710231300000:Lisbon trip:tasks:day:2026-12-15',
      ]);
      expect(read.skipped.map((s) => (s.reason, s.name)), [
        (ImportSkipReason.locked, 'Safe codes'),
        (ImportSkipReason.empty, null),
      ]);
    });

    test('maps the note: notebook, tags, dates, words and formats', () {
      final note = read.notes.first;
      expect(note.folder, ['Travel']);
      expect(note.tags, ['travel', '2024']);
      expect(note.createdAt, DateTime.utc(2024, 3, 12, 8, 15));
      expect(note.updatedAt, DateTime.utc(2024, 4, 20, 19, 30));
      expect(note.pinned, isFalse);
      expect(note.archived, isFalse);
      expect(note.day, isNull);
      expect(
        note.content.text,
        'Lisbon trip\n\n'
        'Flights are booked, hotel pending.\n\n'
        '• Pastéis de nata\n'
        '• Tram 28\n\n'
        '☑ Passport\n'
        '☐ Adapter\n\n'
        '☑ Book museum\n'
        '☐ Pack sunscreen\n\n'
        'Map:\n\uFFFC\n\n'
        '\uFFFC\n\n'
        '| Day 1 | Alfama |\n| --- | --- |\n| Day 2 | Belém |\n\n'
        'Tickets (https://example.com/tickets)',
      );
      final text = note.content.text;
      String formatted(NoteFormat format) => [
        for (final f in note.content.formats)
          if (f.format == format) text.substring(f.start, f.end),
      ].join('|');
      expect(formatted(NoteFormat.heading), 'Lisbon trip');
      expect(formatted(NoteFormat.bold), 'booked');
      expect(formatted(NoteFormat.italic), 'pending');
    });

    test('counts old and new checklists as tasks', () {
      expect(read.notes.first.tasks, 4);
      expect(read.taskCount, 5);
    });

    test(
      'places the picture and the file where their en-media stood',
      () async {
        final note = read.notes.first;
        final files = note.content.files;
        expect(files.map((f) => (f.file.name, f.file.mime, f.file.size)), [
          ('map.png', 'image/png', 73),
          ('itinerary.pdf', 'application/pdf', 125),
        ]);
        for (final place in files) {
          expect(note.content.text[place.offset], '\uFFFC');
        }
        expect(files.first.file.isImage, isTrue);
        expect(files.last.file.isImage, isFalse);
        final png = await files.first.file.read();
        expect(md5.convert(png).toString(), 'd3f159ed2eb1ea2e874b07bd3a02b668');
        expect(png.sublist(1, 4), 'PNG'.codeUnits);
        final pdf = await files.last.file.read();
        expect(utf8.decode(pdf.sublist(0, 8)), '%PDF-1.4');
        expect(read.fileCount, 2);
        expect(read.fileBytes, 73 + 125);
      },
    );

    test('puts a dated task in a note for its day', () {
      final day = read.notes.last;
      expect(day.day, DateTime(2026, 12, 15));
      expect(day.folder, ['Travel']);
      expect(day.content.text, 'Lisbon trip · Tue 15 Dec\n☐ Renew passport');
      expect(day.tasks, 1);
      expect(day.createdAt, DateTime.utc(2024, 3, 12, 8, 15));
    });
  });

  test('reads the Recipes fixture', () async {
    final read = await source.read([fixture('Recipes.enex')]);
    expect(read.skipped, isEmpty);
    final note = read.notes.single;
    expect(note.key, 'evernote:Recipes:1662379200000:Dal tadka');
    expect(note.folder, ['Recipes']);
    expect(note.tags, ['food', 'Indian food']);
    expect(note.createdAt, DateTime.utc(2022, 9, 5, 12));
    expect(note.updatedAt, DateTime.utc(2025, 1, 1, 8));
    expect(
      note.content.text,
      'Dal tadka\nServes 4\n\n1. Rinse 1 cup toor dal\n2. Pressure cook 3 whistles\n\nCost: 120 + 45',
    );
    final bold = note.content.formats.single;
    expect(bold.format, NoteFormat.bold);
    expect(note.content.text.substring(bold.start, bold.end), 'Serves 4');
    expect(note.tasks, 0);
  });

  group('a file that ends part way', () {
    test(
      'is listed in cutOff and gives no notes when nothing came first',
      () async {
        final read = await source.read([fixture('broken.enex')]);
        expect(read.notes, isEmpty);
        expect(read.cutOff, ['broken.enex']);
        expect(read.inputNames, ['broken.enex']);
      },
    );

    test('keeps the notes read before the break', () async {
      final input = write(
        'Cut.enex',
        '$_head${_note(title: 'First')}${_note(title: 'Second')}<note><title>Third',
      );
      final read = await source.read([input]);
      expect(read.notes.map((n) => n.content.text.split('\n').first), [
        'First',
        'Second',
      ]);
      expect(read.cutOff, ['Cut.enex']);
    });

    test('only names the file that broke when several are read', () async {
      final read = await source.read([
        fixture('Recipes.enex'),
        fixture('broken.enex'),
      ]);
      expect(read.notes, hasLength(1));
      expect(read.cutOff, ['broken.enex']);
    });

    test('leaves a note with no end tag out of the result', () async {
      final half = _note(title: 'Half').replaceAll('</note>\n', '');
      final input = write('Cut.enex', '$_head${_note(title: 'Whole')}$half');
      final read = await source.read([input]);
      expect(read.notes, hasLength(1));
      expect(read.cutOff, ['Cut.enex']);
    });
  });

  test('reads several notebooks at once, each in its own folder', () async {
    final read = await source.read([
      fixture('Travel.enex'),
      fixture('Recipes.enex'),
    ]);
    expect(read.inputNames, ['Travel.enex', 'Recipes.enex']);
    expect(read.notes.map((n) => n.folder.single).toSet(), {
      'Travel',
      'Recipes',
    });
    expect(read.notes, hasLength(3));
    expect(read.notes.map((n) => n.key).toSet(), hasLength(3));
  });

  group('is this app', () {
    test('claims .enex files by name and by their first bytes', () {
      expect(source.claims(fixture('Travel.enex')), isTrue);
      expect(source.claims(write('export.xml', '$_head</en-export>')), isTrue);
      expect(
        source.claims(write('notes.xml', '<html><body/></html>')),
        isFalse,
      );
      expect(source.claims(write('notes.txt', 'hello')), isFalse);
      expect(source.claims(ImportInput(dir.path)), isFalse);
      expect(source.claims(ImportInput('${dir.path}/missing.json')), isFalse);
    });

    test('throws when no input is an Evernote export', () async {
      final inputs = [
        write('notes.txt', 'hello'),
        write('other.xml', '<?xml version="1.0"?><feed><entry/></feed>'),
        write('Fake.enex', 'not xml at all'),
        write('Html.enex', '<html><body>hi</body></html>'),
        write('Empty.enex', ''),
      ];
      for (final input in inputs) {
        await expectLater(
          source.read([input]),
          throwsA(
            isA<ImportNotThisApp>().having(
              (e) => e.app,
              'app',
              ImportApp.evernote,
            ),
          ),
          reason: input.name,
        );
      }
      await expectLater(
        source.read(const []),
        throwsA(isA<ImportNotThisApp>()),
      );
    });

    test('ignores a stray file next to real exports', () async {
      final read = await source.read([
        write('notes.txt', 'hello'),
        fixture('Recipes.enex'),
      ]);
      expect(read.notes, hasLength(1));
      expect(read.inputNames, ['Recipes.enex']);
    });
  });

  group('checklists', () {
    test(
      'turns en-todo and v10 list items into tasks with their ticks',
      () async {
        final read = await readOne([
          _note(
            title: 'List',
            body:
                '<div><en-todo checked="true"/>Done</div>'
                '<div><en-todo/>Open</div>'
                '<ul style="--en-todo:true;">'
                '<li style="--en-checked:false;"><div>Outer</div>'
                '<ul style="--en-todo:true;"><li style="--en-checked:true;"><div>Inner</div></li></ul>'
                '</li></ul>',
          ),
        ]);
        expect(
          read.notes.single.content.text,
          'List\n☑ Done\n☐ Open\n\n☐ Outer\n  ☑ Inner',
        );
        expect(read.notes.single.tasks, 4);
      },
    );
  });

  group("a note's tasks", () {
    test(
      'puts undated ones under a Tasks subtitle, done ones ticked',
      () async {
        final read = await readOne([
          _note(
            title: 'Plan',
            body: '<div>Intro</div>',
            extra:
                _task('Buy tickets') +
                _task('Pack & go', status: 'completed') +
                _task(''),
          ),
        ]);
        final note = read.notes.single;
        expect(
          note.content.text,
          'Plan\nIntro\n\nTasks\n☐ Buy tickets\n☑ Pack & go',
        );
        expect(note.tasks, 2);
        final subtitle = note.content.formats.singleWhere(
          (f) => f.format == NoteFormat.subtitle,
        );
        expect(
          note.content.text.substring(subtitle.start, subtitle.end),
          'Tasks',
        );
        expect(read.notes, hasLength(1));
      },
    );

    test('keeps a note with only tasks', () async {
      final read = await readOne([
        _note(title: 'Todo', body: '<div><br/></div>', extra: _task('One')),
      ]);
      expect(read.notes.single.content.text, 'Todo\n\nTasks\n☐ One');
    });

    test(
      'gives dated ones a note per day and keeps undated ones in the note',
      () async {
        final read = await readOne([
          _note(
            title: 'Move',
            body: '<div>Boxes</div>',
            extra:
                _task('Undated') +
                _task('Book van', due: '20261215T090000Z') +
                _task(
                  'Return keys',
                  status: 'completed',
                  due: '20261215T090000Z',
                ) +
                _task('Cancel internet', due: '20270105T090000Z'),
          ),
        ]);
        expect(read.notes.map((n) => n.key), [
          'evernote:Book:1704103200000:Move',
          'evernote:Book:1704103200000:Move:tasks:day:2026-12-15',
          'evernote:Book:1704103200000:Move:tasks:day:2027-01-05',
        ]);
        expect(read.notes[0].content.text, 'Move\nBoxes\n\nTasks\n☐ Undated');
        expect(
          read.notes[1].content.text,
          'Move · Tue 15 Dec\n☐ Book van\n☑ Return keys',
        );
        expect(read.notes[1].tasks, 2);
        expect(read.notes[1].day, DateTime(2026, 12, 15));
        expect(
          read.notes[2].content.text,
          'Move · Tue 5 Jan 2027\n☐ Cancel internet',
        );
        expect(read.notes[2].folder, ['Book']);
        expect(read.taskCount, 4);
      },
    );

    test('keeps the time of a task that has one, in the local zone', () async {
      final read = await readOne([
        _note(
          title: 'Call',
          body: '<div>x</div>',
          extra: _task(
            'Dentist',
            due: '20261215T093000Z',
            option: 'date_and_time',
          ),
        ),
      ]);
      final local = DateTime.utc(2026, 12, 15, 9, 30).toLocal();
      String two(int n) => n.toString().padLeft(2, '0');
      final day = read.notes.last;
      expect(day.day, DateTime(local.year, local.month, local.day));
      expect(
        day.content.text.split('\n').last,
        '☐ Dentist · ${two(local.hour)}:${two(local.minute)}',
      );
    });
  });

  group('files', () {
    test(
      'matches pictures and files to en-media by the MD5 of their bytes',
      () async {
        final a = [for (var i = 0; i < 300; i++) i % 251 + 1];
        final b = [for (var i = 0; i < 200; i++) (i * 7) % 253 + 1];
        final read = await readOne([
          _note(
            title: 'Mixed',
            body:
                '<div>${_media(b, 'audio/mpeg')}</div><div>text</div>'
                '<div>${_media(a, 'image/jpeg')}</div>',
            extra:
                _resource(a, 'image/jpeg') +
                _resource(b, 'audio/mpeg', name: 'clip.mp3'),
          ),
        ]);
        final files = read.notes.single.content.files;
        expect(files.map((f) => (f.file.name, f.file.mime)), [
          ('clip.mp3', 'audio/mpeg'),
          ('attachment.jpg', 'image/jpeg'),
        ]);
        expect(await files[0].file.read(), Uint8List.fromList(b));
        expect(await files[1].file.read(), Uint8List.fromList(a));
        expect(
          read.notes.single.content.text,
          'Mixed\n\uFFFC\n\ntext\n\n\uFFFC',
        );
      },
    );

    test('decodes a large attachment with wrapped base64 to disk', () async {
      final big = Uint8List.fromList([
        for (var i = 0; i < 3 * 1024 * 1024 + 5; i++) (i * 31) & 0xFF,
      ]);
      final read = await readOne([
        _note(
          title: 'Big',
          body: _media(big, 'application/zip'),
          extra: _resource(big, 'application/zip', name: 'big.zip'),
        ),
      ]);
      final file = read.notes.single.content.files.single.file;
      expect(file.size, big.length);
      expect(md5.convert(await file.read()), md5.convert(big));
    });

    test('adds a resource that no en-media shows at the end', () async {
      final bytes = [for (var i = 1; i < 50; i++) i];
      final read = await readOne([
        _note(
          title: 'Loose',
          body: '<div>Hi</div>',
          extra: _resource(bytes, 'application/pdf', name: 'a.pdf'),
        ),
      ]);
      final note = read.notes.single;
      expect(note.content.text, 'Loose\nHi\n\n\uFFFC');
      expect(note.content.files.single.file.name, 'a.pdf');
    });

    test('leaves out an en-media with no resource', () async {
      final read = await readOne([
        _note(
          title: 'Gone',
          body:
              '<div>Hi</div><en-media hash="00112233445566778899aabbccddeeff" type="image/png"/>',
        ),
      ]);
      expect(read.notes.single.content.text, 'Gone\nHi');
      expect(read.notes.single.content.files, isEmpty);
    });

    test('keeps a note that holds only a file', () async {
      final bytes = [for (var i = 1; i < 50; i++) i];
      final read = await readOne([
        _note(
          title: '',
          body: _media(bytes, 'application/pdf'),
          extra: _resource(bytes, 'application/pdf', name: 'only.pdf'),
        ),
      ]);
      expect(read.notes.single.content.files, hasLength(1));
      expect(read.skipped, isEmpty);
    });
  });

  group('locked and empty', () {
    test('drops the encrypted part and keeps the rest of the note', () async {
      final read = await readOne([
        _note(
          title: 'Mixed',
          body:
              '<div>Public</div><en-crypt hint="h" cipher="AES" length="128">XYZ</en-crypt>',
        ),
      ]);
      expect(read.notes.single.content.text, 'Mixed\nPublic');
      expect(read.skipped, isEmpty);
    });

    test(
      'skips a note that only held en-crypt, and one with nothing at all',
      () async {
        final read = await readOne([
          _note(title: 'Secret', body: '<en-crypt>XYZ</en-crypt>'),
          _note(
            title: 'Blank',
            body: '<div> </div>',
            created: '20240102T100000Z',
          ),
          _note(title: '', body: '<div> </div>', created: '20240103T100000Z'),
        ]);
        expect(read.skipped.map((s) => (s.reason, s.name)), [
          (ImportSkipReason.locked, 'Secret'),
          (ImportSkipReason.empty, null),
        ]);
        expect(read.notes.single.content.text, 'Blank');
      },
    );
  });

  group('titles, dates and keys', () {
    test(
      'reads entities in the title and uses the first line when untitled',
      () async {
        final read = await readOne([
          _note(title: 'Q&amp;A &lt;draft&gt;', body: '<div>Body</div>'),
          _note(
            title: '',
            body: '<div>First words</div><div>More</div>',
            created: '20240102T100000Z',
          ),
        ]);
        expect(read.notes[0].content.text, 'Q&A <draft>\nBody');
        expect(read.notes[0].key, 'evernote:Book:1704103200000:Q&A <draft>');
        expect(read.notes[1].content.text, 'First words\n\nMore');
      },
    );

    test(
      'keeps keys apart when notes share a notebook, time and title',
      () async {
        final read = await readOne([
          _note(title: 'Same'),
          _note(title: 'Same'),
        ]);
        expect(read.notes.map((n) => n.key), [
          'evernote:Book:1704103200000:Same',
          'evernote:Book:1704103200000:Same#2',
        ]);
      },
    );

    test('gives the same keys when read twice', () async {
      final input = fixture('Travel.enex');
      final first = await source.read([input]);
      final second = await source.read([input]);
      expect(second.notes.map((n) => n.key), first.notes.map((n) => n.key));
    });

    test('falls back to the other date, then to now', () async {
      final read = await source.read([
        write(
          'Dates.enex',
          '$_head'
              '<note><title>A</title><updated>20240105T000000Z</updated><content><![CDATA[<en-note><div>a</div></en-note>]]></content></note>'
              '<note><title>B</title><content><![CDATA[<en-note><div>b</div></en-note>]]></content></note>'
              '</en-export>',
        ),
      ]);
      expect(read.notes[0].createdAt, DateTime.utc(2024, 1, 5));
      expect(read.notes[0].updatedAt, DateTime.utc(2024, 1, 5));
      expect(read.notes[1].createdAt, DateTime(2026, 12, 2).toUtc());
    });

    test(
      'uses the file name without .enex as the notebook, in any case',
      () async {
        final read = await readOne([_note()], name: 'My notes.ENEX');
        expect(read.notes.single.folder, ['My notes']);
        expect(read.notes.single.key, startsWith('evernote:My notes:'));
      },
    );
  });
}
