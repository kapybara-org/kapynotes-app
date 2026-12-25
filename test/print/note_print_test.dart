import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/calc/engine.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/data/note_attachment.dart';
import 'package:kapy_notes/data/note_format.dart';
import 'package:kapy_notes/export/note_text.dart';
import 'package:kapy_notes/print/note_print.dart';

final _written = DateTime(2026, 12, 1, 15, 38);

Note _note(
  String body, {
  List<NoteAttachmentRef> attachments = const [],
  List<NoteFormatRange> formats = const [],
}) => Note(
  id: 'n',
  body: body,
  attachments: attachments,
  formats: formats,
  createdAt: _written,
  updatedAt: _written,
);

NotePrint _read(
  String body, {
  bool markdown = true,
  bool showResults = true,
  bool calculationsHidden = false,
  List<NoteAttachmentRef> attachments = const [],
  List<NoteFormatRange> formats = const [],
  DateTime? day,
}) => NotePrint.read(
  _note(body, attachments: attachments, formats: formats),
  markdown: markdown,
  showResults: showResults,
  calculationsHidden: calculationsHidden,
  engine: CalcEngine(),
  day: day,
);

String _words(List<PrintRun> runs) => runs.map((run) => run.text).join();

List<PrintLine> _lines(NotePrint print) =>
    print.blocks.whereType<PrintLine>().toList();

void main() {
  test('the first line is the title, and the date says the day in full', () {
    final print = _read('Lisbon trip\nFlights');
    expect(print.titleText, 'Lisbon trip');
    expect(print.dateLine, 'Tuesday, 1 December 2026 · 15:38');
    expect(_words(_lines(print).single.runs), 'Flights');
  });

  test('a note given another day says that day alone', () {
    final print = _read('Plan', day: DateTime(2026, 12, 24));
    expect(print.dateLine, 'Thursday, 24 December 2026');
  });

  test("markdown's syntax is left out and its styles kept", () {
    final runs = _lines(
      _read('T\nFlights are **booked**, hotels *open*'),
    ).single.runs;
    expect(_words(runs), 'Flights are booked, hotels open');
    expect(runs.firstWhere((run) => run.text == 'booked').bold, isTrue);
    expect(runs.firstWhere((run) => run.text == 'open').italic, isTrue);
  });

  test('with markdown off, its marks print as written', () {
    final runs = _lines(_read('T\n**booked**', markdown: false)).single.runs;
    expect(_words(runs), '**booked**');
  });

  test('headings keep their level, and the paragraph styles print too', () {
    final lines = _lines(
      _read(
        'T\n## Budget\nPlain\nStyled',
        formats: const [
          NoteFormatRange(start: 18, end: 24, format: NoteFormat.subtitle),
        ],
      ),
    );
    expect(lines[0].kind, PrintLineKind.heading);
    expect(lines[0].level, 2);
    expect(_words(lines[0].runs), 'Budget');
    expect(lines[1].kind, PrintLineKind.text);
    expect(lines[2].kind, PrintLineKind.subtitle);
  });

  test('tasks, bullets and numbers keep their markers and nesting', () {
    final lines = _lines(
      _read('T\n- [x] Passports\n- [ ] Hotel\n- Lisbon\n  - Tram 28\n1. Belém'),
    );
    expect(
      [for (final line in lines) _words(line.runs)],
      ['Passports', 'Hotel', 'Lisbon', 'Tram 28', 'Belém'],
    );
    expect((lines[0].marker! as PrintCheckbox).checked, isTrue);
    expect(lines[0].runs.single.strike, isTrue);
    expect(lines[0].runs.single.quiet, isTrue);
    expect((lines[1].marker! as PrintCheckbox).checked, isFalse);
    expect(lines[2].marker, isA<PrintBullet>());
    expect(lines[3].depth, 1);
    expect((lines[4].marker! as PrintNumber).label, '1.');
  });

  test('a table prints its rows and cells, header first', () {
    final table =
        _read(
              'T\n| Nights | Hotel |\n|---|--:|\n| 1 to 3 | **Memmo** |',
            ).blocks.single
            as PrintTable;
    expect(
      [
        for (final row in table.rows) [for (final cell in row) _words(cell)],
      ],
      [
        ['Nights', 'Hotel'],
        ['1 to 3', 'Memmo'],
      ],
    );
  });

  test("a table carries the widths a person set, and fits a sized one "
      'to the page', () {
    final table =
        _read(
              'T\n| Stop | Time |\n|------------|---|\n| Lake | 10:00 |',
            ).blocks.single
            as PrintTable;
    expect(table.widths, [12, null]);
    expect(table.columnWidths(room: 500, charWidth: 5, padding: 7), [74, 39]);
    expect(
      table
          .columnWidths(room: 50, charWidth: 5, padding: 7)
          .fold<double>(0, (sum, width) => sum + width),
      closeTo(50, 0.001),
    );
    final unsized =
        _read('T\n| A | Bb |\n|---|---|\n| 1 | 2 |').blocks.single
            as PrintTable;
    expect(unsized.widths, [null, null]);
    expect(unsized.columnWidths(room: 300, charWidth: 5, padding: 7), [
      100,
      200,
    ]);
  });

  test('a code block prints its lines without its fences', () {
    final code =
        _read('T\n```\nwifi: Guest\n\nkey: 42\n```').blocks.single as PrintCode;
    expect(code.lines, ['wifi: Guest', '', 'key: 42']);
  });

  test(
    "a link prints its address after its words, unless they're the same",
    () {
      final runs = _lines(
        _read(
          'T\nSee [the sheet](https://docs.example.com/a) or https://kapy.app',
        ),
      ).single.runs;
      expect(
        runs.firstWhere((run) => run.text == 'the sheet').address,
        'https://docs.example.com/a',
      );
      expect(
        runs.firstWhere((run) => run.text == 'https://kapy.app').address,
        isNull,
      );
    },
  );

  test("results print as the note shows them, and not when it hides them", () {
    final shown = _lines(_read('T\n1200 * 3')).single.result;
    expect(shown?.text, '3,600');
    expect(
      _lines(_read('T\n1200 * 3', showResults: false)).single.result,
      isNull,
    );
  });

  test('a note with its calculations hidden prints without results', () {
    expect(
      _lines(_read('T\n1200 * 3', calculationsHidden: true)).single.result,
      isNull,
    );
  });

  test('only the lines that show a result in the note print one', () {
    final lines = _lines(_read('T\nClips: 25mm\nhotel = 7 * 128\nRun 5 km'));
    expect(lines.map((line) => line.result?.text), [null, '896', null]);
  });

  test('an item written twice prints its answer, and each total the '
      "currency its lines show, as Sanjay's note does in the app (KAP-975)", () {
    final print = NotePrint.read(
      _note(
        'Welcome to Kapy Notes\n\nCoffee: 12.40\nOats: 3.99\nPastries: 6.50\n\n'
        'total\n\nCoffee: 12.40\nRs20 + Rs30\niPhone 16: 799\ntotal',
      ),
      markdown: true,
      showResults: true,
      calculationsHidden: false,
      engine: CalcEngine(
        ratesPerUsd: const {'INR': 85},
        defaultCurrency: 'INR',
      ),
    );
    expect(
      [
        for (final line in _lines(print))
          if (line.result case final result?) result.text,
      ],
      [
        '12.40 INR',
        '3.99 INR',
        '6.50 INR',
        '22.89 INR',
        '12.40 INR',
        '50.00 INR',
        '799.00 INR',
        '884.29 INR',
      ],
    );
  });

  test('a formula set apart prints as one, inline ones stay in the line', () {
    final blocks = _read('T\n\$\$x^2\$\$\nArea \$\\pi r^2\$ here').blocks;
    expect((blocks[0] as PrintFormula).tex, 'x^2');
    final runs = (blocks[1] as PrintLine).runs;
    expect(runs.firstWhere((run) => run.math).text, r'\pi r^2');
  });

  test('pictures, voice notes, videos and files print where they sit', () {
    final key = Uint8List(32);
    final print = _read(
      'T\n\uFFFC\n\uFFFC\n\uFFFC',
      attachments: [
        NoteImageRef(
          offset: 2,
          hash: 'img',
          key: key,
          mime: 'image/png',
          bytes: 1,
          width: 400,
          height: 300,
        ),
        NoteVoiceRef(
          offset: 4,
          hash: 'v',
          key: key,
          bytes: 1,
          durationMs: 134000,
        ),
        NoteFileRef(
          offset: 6,
          hash: 'f',
          key: key,
          mime: 'application/pdf',
          bytes: 1,
          name: 'Tickets.pdf',
        ),
      ],
    );
    expect((print.blocks[0] as PrintImage).image.hash, 'img');
    expect((print.blocks[1] as PrintAttachment).label, 'Voice note · 2:14');
    expect((print.blocks[1] as PrintAttachment).words, isNull);
    expect((print.blocks[2] as PrintAttachment).label, 'Tickets.pdf');
  });

  test('read away from the app, a note reads as it does here, with the '
      "engine's rates and its day", () async {
    final engine = CalcEngine(ratesPerUsd: const {'EUR': 0.9, 'INR': 83});
    final note = _note('Trip\nrent = 12 EUR to INR\nrent * 2\ntoday');
    final here = renderNotePlainText(
      NotePrint.read(
        note,
        markdown: true,
        showResults: true,
        calculationsHidden: false,
        engine: engine,
      ),
    );
    final away = renderNotePlainText(
      await NotePrint.readAway(
        note,
        markdown: true,
        showResults: true,
        calculationsHidden: false,
        engine: engine,
      ),
    );
    expect(away, here);
    expect(away, contains('INR'));
  });
}
