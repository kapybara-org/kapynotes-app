import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/ui/hugged_text.dart';
import 'package:kapy_notes/ui/notes_list.dart';
import 'package:kapy_notes/ui/shared_sign.dart';
import 'package:material_ui/material_ui.dart';

import 'kapy_icon_finder.dart';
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
                  previews: true,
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

  testWidgets('a long right-to-left line is cut in a few measures, not one '
      'a character', (tester) async {
    final line = List.filled(300, 'שלום עולם ').join();
    HuggedText.debugLayouts = 0;
    await _pump(tester, HuggedText(line, style: _style), 200);
    expect(_shown(tester), endsWith('…'));
    expect(HuggedText.debugLayouts, lessThan(20));
  });

  testWidgets("a desktop row's lock and shared marks sit on the title line, "
      'between the title and the time, so its preview starts on the title\'s '
      'edge', (tester) async {
    final row = Note(
      id: 'requirements',
      body: 'Requirements\n5 kW 3-Phase On-Grid Rooftop (Bifacial)',
      createdAt: DateTime(2026, 12, 5, 16, 5),
      updatedAt: DateTime(2026, 12, 5, 16, 5),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.dark(),
        home: Material(
          child: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 300,
              child: NoteListRowFace(
                note: row,
                glance: NoteGlance.of(row, null),
                date: '16:05',
                selected: false,
                hovering: false,
                locked: true,
                shared: const SharedSign(page: false, withPeople: true),
                previews: true,
              ),
            ),
          ),
        ),
      ),
    );
    final title = tester.getRect(find.text('Requirements'));
    final time = tester.getRect(find.text('16:05'));
    final preview = tester.getRect(
      find.text('5 kW 3-Phase On-Grid Rooftop (Bifacial)'),
    );
    for (final mark in [KapyIcons.lockRounded, KapyIcons.groupOutlined]) {
      final at = tester.getRect(findKapyIcon(mark));
      expect(at.center.dy, closeTo(title.center.dy, 1), reason: '$mark');
      expect(at.left, greaterThan(title.left), reason: '$mark');
      expect(at.right, lessThanOrEqualTo(time.left), reason: '$mark');
    }
    expect(preview.left, title.left);
  });
}
