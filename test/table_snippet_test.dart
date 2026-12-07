import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/calc/engine.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/ui/notes_list.dart';

import 'support/desk.dart';
import 'test_fonts.dart';

void main() {
  setUpAll(loadTestFonts);

  final desktop = TargetPlatformVariant({
    TargetPlatform.macOS,
    TargetPlatform.windows,
    TargetPlatform.linux,
  });

  Future<Desk> tableIn(WidgetTester tester, String body) async {
    final desk = Desk(tester);
    await desk.open(body, initialCaret: body.length);
    await desk.type('/table');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await desk.settle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await desk.settle();
    return desk;
  }

  Future<void> fill(WidgetTester tester, Desk desk, List<String> cells) async {
    for (final (i, cell) in cells.indexed) {
      if (i > 0) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await desk.settle();
      }
      if (cell.isNotEmpty) await desk.typeInField(cell);
    }
  }

  Note written(Desk desk) => Note(
    id: 'note-1',
    body: desk.text,
    createdAt: DateTime(2026, 12, 7),
    updatedAt: DateTime(2026, 12, 7),
  );

  String? listed(Note note) =>
      NoteGlance.of(note, CalcEngine(ratesPerUsd: const {})).listed;

  group('the snippet of a note with a table the editor wrote', () {
    testWidgets('names the first body row, under the new note\'s title', (
      tester,
    ) async {
      final desk = await tableIn(tester, Note.blankBody);
      await fill(tester, desk, ['Item', 'Qty', 'Milk', '2']);
      final note = written(desk);
      expect(note.title, 'New Note');
      expect(listed(note), 'Milk · 2');
    }, variant: desktop);

    testWidgets('names the first body row of a note the table opens', (
      tester,
    ) async {
      final desk = await tableIn(tester, '');
      await fill(tester, desk, ['Item', 'Qty', 'Milk', '2']);
      final note = written(desk);
      expect(note.title, 'Item · Qty');
      expect(listed(note), 'Milk · 2');
    }, variant: desktop);

    testWidgets('prefers the words after the table to its rows', (
      tester,
    ) async {
      final desk = await tableIn(tester, '');
      await fill(tester, desk, ['Item', 'Qty', 'Milk', '2']);
      desk.note.controller.text = '${desk.text}\n\nBuy before Friday';
      expect(listed(written(desk)), 'Buy before Friday');
    }, variant: desktop);

    testWidgets('has none while the table holds only its header', (
      tester,
    ) async {
      final desk = await tableIn(tester, Note.blankBody);
      await fill(tester, desk, ['Item', 'Qty']);
      expect(listed(written(desk)), isNull);
    }, variant: desktop);
  });
}
