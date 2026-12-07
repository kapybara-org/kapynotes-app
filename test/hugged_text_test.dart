import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/ui/hugged_text.dart';
import 'package:kapy_notes/ui/notes_list.dart';
import 'package:material_ui/material_ui.dart';

import 'test_fonts.dart';

const _style = TextStyle(fontFamily: 'Arial', fontSize: 12, height: 14 / 12);

double _width(String text) {
  final painter = TextPainter(
    text: TextSpan(text: text, style: _style),
    textDirection: TextDirection.ltr,
  )..layout();
  final width = painter.width;
  painter.dispose();
  return width;
}

Future<void> _pump(WidgetTester tester, Widget child, double width) =>
    tester.pumpWidget(
      MaterialApp(
        home: Material(
          child: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(width: width, child: child),
          ),
        ),
      ),
    );

String _shown(WidgetTester tester) => tester
    .widget<RichText>(
      find.descendant(
        of: find.byType(HuggedText),
        matching: find.byType(RichText),
      ),
    )
    .text
    .toPlainText();

void main() {
  setUpAll(loadTestFonts);

  const preview = 'Item · Qty · Description · Estimate (incl GST)';

  testWidgets('a cut that lands after a space hugs the … to the last '
      'character, and a screen reader still hears it whole', (tester) async {
    final semantics = tester.ensureSemantics();
    // Room for "… Estimate (incl " and the "…", so a plain ellipsis would
    // leave the space before it.
    final room =
        _width('Item · Qty · Description · Estimate (incl ') +
        _width('…') +
        0.5;
    await _pump(tester, HuggedText(preview, style: _style), room);
    expect(_shown(tester), 'Item · Qty · Description · Estimate (incl…');
    expect(find.bySemanticsLabel(preview), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('it cuts by character, not by word', (tester) async {
    final room = _width('Item · Qty · Descrip') + _width('…') + 0.5;
    await _pump(tester, HuggedText(preview, style: _style), room);
    // Mid-word, a character either side of the measured cut.
    expect(_shown(tester), startsWith('Item · Qty · Descr'));
    expect(_shown(tester), endsWith('…'));
    expect(_shown(tester).length, lessThan('Item · Qty · Description'.length));
  });

  testWidgets('text that fits is shown as it is', (tester) async {
    await _pump(tester, HuggedText(preview, style: _style), 1000);
    expect(_shown(tester), preview);
  });

  testWidgets('it never splits a character made of several code units', (
    tester,
  ) async {
    const trip = 'Trip 👨‍👩‍👧 plans for the long weekend';
    for (var room = 30.0; room < 160; room += 3) {
      await _pump(tester, HuggedText(trip, style: _style), room);
      final shown = _shown(tester);
      final kept = shown.endsWith('…')
          ? shown.substring(0, shown.length - 1)
          : shown;
      expect(trip.startsWith(kept), isTrue, reason: shown);
      expect(
        trip.characters.take(kept.characters.length).toString(),
        kept,
        reason: shown,
      );
      expect(kept, isNot(endsWith(' ')), reason: shown);
    }
  });

  testWidgets("a desktop row's title and preview cut short hug their …", (
    tester,
  ) async {
    final row = Note(
      id: 'solar',
      body:
          'Solar Requirements for the rooftop\n'
          '5 kW 3-Phase On-Grid Rooftop (Bifacial panels, 10 kW inverter)',
      createdAt: DateTime(2026, 12, 7, 11, 42),
      updatedAt: DateTime(2026, 12, 7, 11, 42),
    );
    for (var width = 160.0; width <= 320; width += 1) {
      await tester.pumpWidget(
        MaterialApp(
          theme: KapyTheme.dark(),
          home: Material(
            child: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: width,
                child: NoteListRowFace(
                  note: row,
                  glance: NoteGlance.of(row, null),
                  date: '11:42',
                  selected: false,
                  hovering: false,
                  carded: true,
                ),
              ),
            ),
          ),
        ),
      );
      for (final text in tester.widgetList<RichText>(
        find.descendant(
          of: find.byType(HuggedText),
          matching: find.byType(RichText),
        ),
      )) {
        final shown = text.text.toPlainText();
        expect(shown, isNot(contains(' …')), reason: 'at $width');
        expect(shown, isNot(contains('\u00A0…')), reason: 'at $width');
      }
    }
  });
}
