import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:kapy_notes/calc/engine.dart';
import 'package:kapy_notes/core/editor_font.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/data/note_attachment.dart';
import 'package:kapy_notes/data/note_drawing.dart';
import 'package:kapy_notes/print/note_pdf.dart';
import 'package:kapy_notes/print/note_print.dart';
import 'package:kapy_notes/print/print_fonts.dart';
import 'package:kapy_notes/print/print_note.dart';
import 'package:pdf/pdf.dart';

import 'pdf_pages.dart';

final _written = DateTime(2026, 12, 1, 15, 38);

Note _note(
  String body, {
  List<NoteAttachmentRef> attachments = const [],
  NoteDrawing? drawing,
}) => Note(
  id: 'n',
  body: body,
  attachments: attachments,
  drawing: drawing,
  createdAt: _written,
  updatedAt: _written,
);

Future<Uint8List> _pdf(
  WidgetTester tester,
  Note note, {
  bool showResults = true,
  Map<String, Uint8List> images = const {},
}) async => (await tester.runAsync(
  () async => buildNotePdf(
    NotePrint.read(
      note,
      markdown: true,
      showResults: showResults,
      calculationsHidden: false,
      engine: CalcEngine(),
    ),
    format: PdfPageFormat.a4,
    writingFont: WritingFont.mixed,
    fonts: await PrintFonts.load(),
    imageBytes: (hash) async => images[hash],
    compress: false,
  ),
))!;

Future<PdfPages> _pages(
  WidgetTester tester,
  String body, {
  bool showResults = true,
  List<NoteAttachmentRef> attachments = const [],
  Map<String, Uint8List> images = const {},
}) async => PdfPages(
  await _pdf(
    tester,
    _note(body, attachments: attachments),
    showResults: showResults,
    images: images,
  ),
);

NoteImageRef _image(String hash, int offset, int width, int height) =>
    NoteImageRef(
      offset: offset,
      hash: hash,
      key: Uint8List(32),
      mime: 'image/png',
      bytes: 1,
      width: width,
      height: height,
    );

Uint8List _png(int width, int height) => img.encodePng(
  img.Image(width: width, height: height)..clear(img.ColorRgb8(176, 190, 197)),
);

/// The Paper frame's note (KAPY-134), less what only a device can draw.
const _lisbon = '''
Lisbon trip
Flights are **booked**, hotels are *still open*. Prices are in the [shared sheet](https://docs.google.com/spreadsheets/d/1x).

## Budget
flights = 412
hotel = 7 * 128
food = 55 * 7
total

## Before we go
- [x] Renew passports
- [ ] Book the Alfama hotel
- Lisbon, 4 nights
  - Tram 28 early, before the queue

## Where we stay
| Nights | Hotel | Per night |
|---|---|--:|
| 1 to 3 | Memmo Alfama | 142 EUR |
| 4 to 6 | Casa do Príncipe | 118 EUR |
| 7 | Near the airport | 96 EUR |

> Pack for rain, it is December.

1. Belém in the morning
2. Sintra by train

```
wifi: Alfama-Guest
```

---
￼''';

void main() {
  testWidgets('every kind of line prints as real text, links with their '
      'address and results beside their lines', (tester) async {
    final pages = await _pages(
      tester,
      _lisbon,
      attachments: [_image('photo', _lisbon.length - 1, 1200, 560)],
      images: {'photo': _png(1200, 560)},
    );
    final words = pages.words.expand((page) => page).toList();
    for (final word in [
      'Lisbon', 'Tuesday,', 'booked', 'Budget', 'Renew', 'Tram', 'Nights', //
      'Príncipe',
      'Pack',
      'Belém',
      'wifi:',
      '(docs.google.com/spreadsheets/d/1x)',
      '412', '896', '385', '1,693', '1', 'of',
    ]) {
      expect(words, contains(word));
    }
    expect(words.join(), isNot(contains('**')));
    expect(words.join(), isNot(contains('https')));
    expect(pages.pictures.expand((page) => page), hasLength(1));
  });

  testWidgets("results don't print when the note hides them", (tester) async {
    final shown = await _pages(tester, 'Rent\n1200 * 3');
    final hidden = await _pages(tester, 'Rent\n1200 * 3', showResults: false);
    expect(shown.words.single, contains('3,600'));
    expect(hidden.words.single, isNot(contains('3,600')));
  });

  testWidgets('the footer numbers the pages, and names the note from page 2', (
    tester,
  ) async {
    final pages = await _pages(
      tester,
      ['Packing list', for (var i = 1; i <= 45; i++) 'Item $i'].join('\n'),
    );
    expect(pages.length, greaterThan(1));
    for (var page = 0; page < pages.length; page++) {
      expect(pages.text(page), contains('${page + 1} of ${pages.length}'));
      // Page 1 has the title at its top; later pages, in their footer.
      expect(
        pages.words[page].where((word) => word == 'Packing'),
        hasLength(1),
        reason: 'page ${page + 1}',
      );
    }
  });

  testWidgets('a heading never ends a page: it moves over with the line '
      'after it', (tester) async {
    var moved = false;
    for (var filler = 28; filler <= 52; filler++) {
      final pages = await _pages(
        tester,
        [
          'Trip',
          for (var i = 1; i <= filler; i++) 'Line $i',
          '## Hotels',
          'Memmo Alfama',
        ].join('\n'),
      );
      final heading = pages.pageOf('Hotels');
      expect(pages.pageOf('Memmo'), heading, reason: '$filler lines first');
      if (heading == 1) moved = true;
    }
    expect(moved, isTrue, reason: 'some heading should have reached page 2');
  });

  testWidgets('a table that runs onto another page repeats its header row, '
      'and no row is cut', (tester) async {
    final pages = await _pages(
      tester,
      [
        'Stays',
        '| Nights | Where |',
        '|---|---|',
        for (var i = 1; i <= 70; i++) '| $i | Stay $i |',
      ].join('\n'),
    );
    expect(pages.length, greaterThan(1));
    for (var page = 0; page < pages.length; page++) {
      expect(pages.words[page], contains('Nights'), reason: 'page $page');
    }
    for (var i = 1; i <= 70; i++) {
      final stay = pages.words.indexWhere(
        (page) => page.join(' ').contains('Stay $i'),
      );
      expect(stay, greaterThanOrEqualTo(0), reason: 'Stay $i');
    }
  });

  testWidgets('a picture taller than a page is drawn whole on one page', (
    tester,
  ) async {
    final pages = await _pages(
      tester,
      'Plan\nThe whole route\n￼',
      attachments: [_image('tall', 21, 400, 4000)],
      images: {'tall': _png(400, 4000)},
    );
    final drawn = pages.pictures.expand((page) => page).toList();
    expect(drawn, hasLength(1));
    final page = PdfPageFormat.a4.height - 28 * PdfPageFormat.mm;
    expect(drawn.single, lessThan(page));
  });

  testWidgets("words the font can't draw become pictures of themselves, "
      'and the words around them stay text', (tester) async {
    final pages = await _pages(tester, 'Hello\nHello नमस्ते 🎉 world');
    expect(pages.words.single, containsAll(['Hello', 'world']));
    expect(pages.text(0), isNot(contains('नमस्ते')));
    expect(pages.pictures.single, hasLength(2));
  });

  testWidgets('words written without spaces the font cannot draw, as '
      'Japanese, become a picture a word, so the line wraps on the page', (
    tester,
  ) async {
    final pages = await _pages(
      tester,
      'Trip\n${'東京で友達と会って、美味しいラーメンを食べました。' * 12}',
    );
    expect(pages.length, 1);
    expect(pages.pictures.single.length, greaterThan(12));
  });

  testWidgets('a closing mark goes with the word before it, and an opening '
      'one with the word after it, so no line starts on 。 or ends on 「', (
    tester,
  ) async {
    Future<int> pictures(String text) async => (await _pages(
      tester,
      'Trip\n${text * 20}',
    )).pictures.expand((page) => page).length;
    expect(await pictures('「東京」へ行く。'), await pictures('東京へ行く'));
  });

  testWidgets('a drawing prints its strokes as lines, not as a picture', (
    tester,
  ) async {
    final bytes = await _pdf(
      tester,
      _note(
        'Route',
        drawing: NoteDrawing([
          DrawElement(
            id: 'a',
            kind: DrawKind.pen,
            points: const [0, 0, 40, 30, 80, 10, 120, 60],
            z: 0,
          ),
          DrawElement(
            id: 'b',
            kind: DrawKind.arrow,
            points: const [0, 80, 120, 80],
            z: 1,
          ),
        ]),
      ),
    );
    final pages = PdfPages(bytes);
    expect(pages.words.single, contains('Route'));
    expect(pages.pictures.single, isEmpty);
    expect(RegExp(r' c ').allMatches(latin1.decode(bytes)).length, 2);
  });

  test('paper is Letter where Letter is the norm, and A4 elsewhere', () {
    expect(paperFor('US'), PdfPageFormat.letter);
    expect(paperFor('CA'), PdfPageFormat.letter);
    expect(paperFor('IN'), PdfPageFormat.a4);
    expect(paperFor('GB'), PdfPageFormat.a4);
    expect(paperFor(null), PdfPageFormat.a4);
  });

  testWidgets('a 3,000-line note is read and laid out away from the app, to '
      'the same PDF', (tester) async {
    final body = [
      'Long note',
      for (var line = 0; line < 3000; line++)
        switch (line % 6) {
          0 => '# Heading $line',
          1 => 'Some **bold** and *italic* words in line $line with `code`.',
          2 => '- item $line of a list',
          3 => '- [ ] task $line',
          4 => 'rent = ${line + 1} * 12',
          _ => 'Plain prose line number $line, as long as a real note line.',
        },
    ].join('\n');
    final note = _note(body);
    Future<Uint8List> pdf(NotePrint print) async => buildNotePdf(
      print,
      format: PdfPageFormat.a4,
      writingFont: WritingFont.mixed,
      fonts: await PrintFonts.load(),
      imageBytes: (hash) async => null,
      compress: false,
    );

    final (away, held, here) = (await tester.runAsync(() async {
      await PrintFonts.load();
      var last = DateTime.now();
      var worst = Duration.zero;
      final watch = Timer.periodic(const Duration(milliseconds: 5), (_) {
        final now = DateTime.now();
        if (now.difference(last) > worst) worst = now.difference(last);
        last = now;
      });
      final away = await pdf(
        await NotePrint.readAway(
          note,
          markdown: true,
          showResults: true,
          calculationsHidden: false,
          engine: CalcEngine(),
        ),
      );
      watch.cancel();
      final here = await pdf(
        NotePrint.read(
          note,
          markdown: true,
          showResults: true,
          calculationsHidden: false,
          engine: CalcEngine(),
        ),
      );
      return (away, worst, here);
    }))!;
    expect(steady(away), steady(here));
    expect(
      held,
      lessThan(const Duration(milliseconds: 150)),
      reason: 'the app was held that long at once while the PDF was made',
    );
  });

  testWidgets('the Paper frame note matches its golden PDF', (tester) async {
    final bytes = steady(
      await _pdf(
        tester,
        _note(
          _lisbon,
          attachments: [_image('photo', _lisbon.length - 1, 1200, 560)],
        ),
        images: {'photo': _png(120, 56)},
      ),
    );
    final golden = File('test/print/goldens/lisbon_trip_a4.pdf');
    if (autoUpdateGoldenFiles) {
      golden
        ..createSync(recursive: true)
        ..writeAsBytesSync(bytes);
    }
    expect(bytes, golden.readAsBytesSync());
  });
}
