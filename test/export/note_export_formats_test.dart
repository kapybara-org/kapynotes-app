import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/editor_font.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/data/note_drawing.dart';
import 'package:kapy_notes/export/archive.dart';
import 'package:kapy_notes/export/note_docx.dart';
import 'package:kapy_notes/export/note_export.dart';
import 'package:kapy_notes/export/note_text.dart';
import 'package:kapy_notes/print/note_pdf.dart';
import 'package:kapy_notes/print/print_fonts.dart';
import 'package:pdf/pdf.dart';
import 'package:xml/xml.dart';

import '../print/pdf_pages.dart';
import 'note_export_fixture.dart';

const _plainText = '''
Field trip
Tuesday, 1 December 2026 · 15:38

Bring boots, a warm coat, sandals and snacks. Map at the park site (https://parks.example.org/map).
Plan
Morning
Gear
> Leave by eight.
----------
    meet: gate 2
      bus: 7:40
- Trail
  - Lake loop
1. Pack
2. Walk
[ ] Book the bus
[x] Pay the deposit

Stop         Time
----------  -----
Lake        10:00
Café Ñandú  12:30

tickets = 4 * 12 → 48
[Picture]
[Voice note · 1:14]
Meet at the gate. Bring water.
[Bus ticket.pdf]
''';

const _markdown = r'''
Field trip
Bring \*\*boots\*\*, a \*warm\* coat, ~~sandals~~ and \`snacks\`. Map at the \[park site](https://parks.example.org/map).
\# Plan
\## Morning
\### Gear
> Leave by eight.
---
\`\`\`
meet: gate 2
  bus: 7:40
\`\`\`
- Trail
  - Lake loop
1. Pack
2. Walk
- \[ ] Book the bus
- \[x] Pay the deposit

| Stop | Time |
|------------|--:|
| Lake | 10:00 |
| Café Ñandú | 12:30 |

tickets = 4 * 12
![](../images/picture.png)
[Voice note 1:14](../attachments/voice.m4a)
[Bus ticket.pdf](../attachments/ticket.pdf)''';

const _w = 'http://schemas.openxmlformats.org/wordprocessingml/2006/main';

Archive _docx({Note? note, bool withPicture = true}) {
  final print = exportFixtureRequest(note: note).read();
  return ZipDecoder().decodeBytes(
    buildNoteDocx(
      print,
      format: PdfPageFormat.a4,
      pictures: {
        if (withPicture)
          'picture': DocxPicture(exportFixturePicture, 'png', 400, 200),
      },
    ),
  );
}

XmlDocument _part(Archive archive, String path) =>
    XmlDocument.parse(utf8.decode(archive.findFile(path)!.content));

extension on XmlElement {
  String? w(String name) => getAttribute(name, namespaceUri: _w);
  Iterable<XmlElement> all(String name) =>
      findAllElements(name, namespaceUri: _w);
  String get words => all('t').map((t) => t.innerText).join();
  String? get style => all('pStyle').firstOrNull?.w('val');
}

void main() {
  test('plain text is the words, with lists, tasks, quotes, the table and '
      'the attachments spelt out', () {
    expect(renderNotePlainText(exportFixtureRequest().read()), _plainText);
  });

  test('Markdown is what Export all writes for the note, zipped with its '
      'picture and files under the names the archive gives them', () {
    final note = exportFixtureNote();
    final single = buildNoteMarkdownExport(
      note,
      name: 'Field trip',
      exportedAt: DateTime(2026, 12, 2),
      imageBytes: exportFixtureBytes(),
    );
    expect(single.zipped, isTrue);
    final zip = ZipDecoder().decodeBytes(single.bytes);
    expect(zip.files.map((file) => file.name), [
      'notes/Field trip.md',
      'images/picture.png',
      'attachments/voice.m4a',
      'attachments/ticket.pdf',
    ]);
    final markdown = utf8.decode(zip.findFile('notes/Field trip.md')!.content);
    expect(markdown, _markdown);

    final all = ZipDecoder().decodeBytes(
      buildExportArchive(
        notes: [note],
        appVersion: '',
        exportedAt: DateTime(2026, 12, 2),
        imageBytes: exportFixtureBytes(),
      ),
    );
    expect(utf8.decode(all.findFile('notes/field-trip.md')!.content), markdown);
    expect(
      zip.findFile('images/picture.png')!.content,
      all.findFile('images/picture.png')!.content,
    );
  });

  test('a note with nothing attached is a single Markdown file', () {
    final note = Note(
      id: 'n',
      body: 'Shopping\n- [ ] Eggs',
      createdAt: exportFixtureWritten,
      updatedAt: exportFixtureWritten,
    );
    final built = buildNoteMarkdownExport(
      note,
      name: 'Shopping',
      exportedAt: DateTime(2026),
    );
    expect(built.zipped, isFalse);
    expect(utf8.decode(built.bytes), 'Shopping\n- \\[ ] Eggs');
  });

  group('Word', () {
    late Archive docx;
    late XmlElement body;
    late List<XmlElement> paragraphs;
    XmlElement paragraph(String words) =>
        paragraphs.firstWhere((p) => p.words == words);

    setUpAll(() {
      docx = _docx();
      body = _part(docx, 'word/document.xml').rootElement;
      paragraphs = body.all('p').toList();
    });

    test('is a package of the parts every word processor looks for', () {
      expect(
        docx.files.map((file) => file.name),
        containsAll([
          '[Content_Types].xml',
          '_rels/.rels',
          'word/document.xml',
          'word/styles.xml',
          'word/numbering.xml',
          'word/_rels/document.xml.rels',
          'word/media/image1.png',
        ]),
      );
      final types = utf8.decode(docx.findFile('[Content_Types].xml')!.content);
      expect(types, contains('Extension="png" ContentType="image/png"'));
      final styles = _part(docx, 'word/styles.xml');
      final fonts = styles.rootElement.all('rFonts').map((f) => f.w('ascii'));
      expect(fonts.toSet(), {
        'Arial',
        'Courier New',
        'Cambria Math',
      }, reason: 'only fonts every machine has or swaps for a match');
    });

    test('carries the title, the date, headings and inline styles', () {
      expect(paragraph('Field trip').style, 'Title');
      expect(paragraph('Tuesday, 1 December 2026 · 15:38').style, 'NoteDate');
      expect(paragraph('Plan').style, 'Heading1');
      expect(paragraph('Morning').style, 'Heading2');
      expect(paragraph('Gear').style, 'Heading3');
      final intro = paragraphs.firstWhere((p) => p.words.startsWith('Bring'));
      XmlElement run(String words) =>
          intro.all('r').firstWhere((r) => r.words == words);
      expect(run('boots').all('b'), isNotEmpty);
      expect(run('warm').all('i'), isNotEmpty);
      expect(run('sandals').all('strike'), isNotEmpty);
      expect(run('snacks').all('rStyle').single.w('val'), 'VerbatimChar');
      final link = intro.all('hyperlink').single;
      expect(link.words, 'park site');
      final rels = _part(docx, 'word/_rels/document.xml.rels');
      final target = rels.rootElement.childElements.firstWhere(
        (rel) =>
            rel.getAttribute('Id') ==
            link.getAttribute('id', namespaceUri: _relNs),
      );
      expect(target.getAttribute('Target'), 'https://parks.example.org/map');
      expect(target.getAttribute('TargetMode'), 'External');
    });

    test('keeps the quote, the divider and the code block', () {
      expect(paragraph('Leave by eight.').style, 'Quote');
      expect(paragraphs.where((p) => p.style == 'Divider'), hasLength(1));
      final code = paragraphs.where((p) => p.style == 'SourceCode');
      expect(code.map((p) => p.words), ['meet: gate 2', '  bus: 7:40']);
    });

    test('numbers its lists with their nesting, and ticks its tasks', () {
      (String?, String?) numbering(String words) {
        final numPr = paragraph(words).all('numPr').firstOrNull;
        return (
          numPr?.all('numId').single.w('val'),
          numPr?.all('ilvl').single.w('val'),
        );
      }

      expect(numbering('Trail'), ('1', '0'));
      expect(numbering('Lake loop'), ('1', '1'));
      final (numbered, level) = numbering('Pack');
      expect(level, '0');
      expect(numbered, isNot('1'));
      expect(numbering('Walk'), (numbered, '0'));
      final numberingXml = _part(docx, 'word/numbering.xml').rootElement;
      final instance = numberingXml
          .all('num')
          .firstWhere((instance) => instance.w('numId') == numbered);
      final abstract = instance.all('abstractNumId').single.w('val');
      final format = numberingXml
          .all('abstractNum')
          .firstWhere((a) => a.w('abstractNumId') == abstract)
          .all('lvl')
          .first;
      expect(format.all('numFmt').single.w('val'), 'decimal');
      expect(format.all('lvlText').single.w('val'), '%1.');

      expect(paragraph('☐Book the bus').all('numPr'), isEmpty);
      final done = paragraph('☑Pay the deposit');
      expect(
        done
            .all('r')
            .firstWhere((r) => r.words == 'Pay the deposit')
            .all('strike'),
        isNotEmpty,
      );
    });

    test('lays the table out with its header row and the width set on a '
        'column', () {
      final table = body.all('tbl').single;
      final rows = table.all('tr').toList();
      expect(rows, hasLength(3));
      expect(rows.first.all('tblHeader'), hasLength(1));
      expect(rows[1].all('tblHeader'), isEmpty);
      expect(rows.first.all('b'), isNotEmpty);
      expect(
        rows.map((row) => row.all('tc').map((cell) => cell.words).toList()),
        [
          ['Stop', 'Time'],
          ['Lake', '10:00'],
          ['Café Ñandú', '12:30'],
        ],
      );
      final grid = table.all('gridCol').map((col) => int.parse(col.w('w')!));
      expect(grid.first, 12 * 110 + 280, reason: 'twelve characters, as set');
      expect(rows[1].all('tc').last.all('jc').single.w('val'), 'right');
    });

    test('puts the calculation, the picture at the size it has in the note, '
        'and the voice note as its words', () {
      final sum = paragraph(
        'tickets = 4 * 12'
        '48',
      );
      expect(
        sum.all('tab').where((tab) => tab.w('leader') == 'dot'),
        hasLength(1),
      );

      final drawing = body.descendantElements.singleWhere(
        (e) => e.localName == 'inline',
      );
      final extent = drawing.childElements.firstWhere(
        (e) => e.localName == 'extent',
      );
      const content = 11906 - 2 * 1134;
      expect(extent.getAttribute('cx'), '${(content * 0.5 * 635).round()}');
      expect(
        extent.getAttribute('cy'),
        '${(content * 0.5 * 0.5 * 635).round()}',
      );
      final embed = body.descendantElements
          .singleWhere((e) => e.localName == 'blip')
          .getAttribute('embed', namespaceUri: _relNs);
      final rels = _part(docx, 'word/_rels/document.xml.rels');
      expect(
        rels.rootElement.childElements
            .firstWhere((rel) => rel.getAttribute('Id') == embed)
            .getAttribute('Target'),
        'media/image1.png',
      );
      expect(
        docx.findFile('word/media/image1.png')!.content,
        exportFixturePicture,
      );

      expect(paragraph('Voice note · 1:14').style, 'Attachment');
      expect(
        paragraphs.map((p) => p.words),
        contains('Meet at the gate. Bring water.'),
      );
      expect(paragraph('Bus ticket.pdf').style, 'Attachment');
    });

    test('says so where a picture is not on this device', () {
      final missing = _docx(withPicture: false);
      final words = _part(
        missing,
        'word/document.xml',
      ).rootElement.all('p').map((p) => p.words);
      expect(words, contains('Picture not on this device'));
      expect(
        missing.files.where((f) => f.name.startsWith('word/media/')),
        isEmpty,
      );
    });

    test('drops characters XML cannot hold rather than break the file', () {
      final note = Note(
        id: 'n',
        body: 'Odd \u0001one\nA < B & "C"\u0008',
        createdAt: exportFixtureWritten,
        updatedAt: exportFixtureWritten,
      );
      final document = _part(_docx(note: note), 'word/document.xml');
      expect(
        document.rootElement.all('p').map((p) => p.words),
        containsAll(['Odd one', 'A < B & "C"']),
      );
    });

    test('a drawing note is its canvas as a picture', () {
      final note = Note(
        id: 'd',
        body: 'Sketch',
        drawing: NoteDrawing([
          DrawElement(
            id: 'a',
            kind: DrawKind.pen,
            points: const [0, 0, 40, 30],
            z: 0,
          ),
        ]),
        createdAt: exportFixtureWritten,
        updatedAt: exportFixtureWritten,
      );
      final print = exportFixtureRequest(note: note).read();
      final archive = ZipDecoder().decodeBytes(
        buildNoteDocx(
          print,
          format: PdfPageFormat.letter,
          drawing: DocxPicture(exportFixturePicture, 'png', 400, 200),
        ),
      );
      expect(archive.findFile('word/media/image1.png'), isNotNull);
      expect(renderNotePlainText(print), contains('[Drawing]'));
    });
  });

  testWidgets('the PDF has the note in words, the transcript included', (
    tester,
  ) async {
    final bytes = (await tester.runAsync(
      () async => buildNotePdf(
        exportFixtureRequest().read(),
        format: PdfPageFormat.a4,
        writingFont: WritingFont.mixed,
        fonts: await PrintFonts.load(),
        imageBytes: (hash) async => exportFixtureBytes()[hash],
        compress: false,
      ),
    ))!;
    final pages = PdfPages(bytes);
    final words = pages.words.expand((page) => page).join(' ');
    for (final expected in [
      'Field trip', 'Tuesday,', 'boots', 'Plan', 'Morning', 'Gear', //
      'Leave by eight.', 'meet: gate 2', 'Trail', 'Lake loop', 'Pack',
      'Book the bus', 'Pay the deposit', 'Stop', 'Café Ñandú', '48',
      'Voice note · 1:14', 'Meet at the gate. Bring water.',
      'Bus ticket.pdf', '(parks.example.org/map)',
    ]) {
      expect(words.replaceAll(' ', ''), contains(expected.replaceAll(' ', '')));
    }
    expect(pages.pictures.expand((page) => page), hasLength(1));
    expect(
      pages.words.expand((page) => page),
      containsAll(['10:00', '12:30']),
      reason: 'a column beside a sized one still fits its words',
    );
  });

  group('file names', () {
    final day = DateTime(2026, 12, 1, 9);
    test('come from the title, made safe on every system', () {
      expect(noteExportName('Field trip', day), 'Field trip');
      expect(noteExportName('Q3: plan/review?', day), 'Q3 plan review');
      expect(noteExportName('..hidden', day), 'hidden');
      expect(noteExportName('Ends with dots...  ', day), 'Ends with dots');
      expect(noteExportName('evil\u202Etxt.exe', day), 'eviltxt.exe');
      expect(noteExportName('CON', day), 'CON note');
      expect(noteExportName('lpt1.txt', day), 'lpt1.txt note');
      expect(noteExportName('a' * 200, day), 'a' * 80);
    });

    test('read from the title as the page sets it, without its marks', () {
      final note = Note(
        id: 'n',
        body: '# **Big** plan\n${'more words\n' * 50}',
        createdAt: exportFixtureWritten,
        updatedAt: exportFixtureWritten,
      );
      expect(exportFixtureRequest(note: note).title(), 'Big plan');
    });

    test('or from the date when there is no title', () {
      expect(noteExportName('', day), '2026-12-01');
      expect(noteExportName(' / ', day), '2026-12-01');
    });
  });

  test('the four formats have plain names', () {
    expect(NoteExportFormat.values.map((format) => format.label), [
      'PDF',
      'Word document',
      'Markdown',
      'Plain text',
    ]);
  });
}

const _relNs =
    'http://schemas.openxmlformats.org/officeDocument/2006/relationships';
