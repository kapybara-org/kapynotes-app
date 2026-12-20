import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/calc/engine.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/paste/clipboard_snapshot.dart';
import 'package:kapy_notes/paste/paste_converter.dart';
import 'package:kapy_notes/ui/editor/markdown_editing.dart';
import 'package:kapy_notes/ui/editor/markdown_syntax.dart';
import 'package:kapy_notes/ui/notes_list.dart';

import 'paste/fixture_pipeline_test.dart' show fixtureChannelData;
import 'support/desk.dart';
import 'test_fonts.dart';

Note _note(String body) => Note(
  id: 'note-1',
  body: body,
  createdAt: DateTime(2026, 12, 7),
  updatedAt: DateTime(2026, 12, 7),
);

String? _listed(String body) =>
    NoteGlance.of(_note(body), CalcEngine(ratesPerUsd: const {})).listed;

String _pasted(ClipboardSnapshot snapshot) =>
    convertPaste(snapshot).output.text;

String _fixture(String name) => _pasted(
  ClipboardSnapshot.fromChannel(
    fixtureChannelData(Directory('test/fixtures/paste/$name')),
  ),
);

void main() {
  setUpAll(loadTestFonts);

  group('a table made in the editor', () {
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

    Future<void> fill(
      WidgetTester tester,
      Desk desk,
      List<String> cells,
    ) async {
      for (final (i, cell) in cells.indexed) {
        if (i > 0) {
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await desk.settle();
        }
        if (cell.isNotEmpty) await desk.typeInField(cell);
      }
    }

    testWidgets("names the first body row, under the new note's title", (
      tester,
    ) async {
      final desk = await tableIn(tester, Note.blankBody);
      await fill(tester, desk, ['Item', 'Qty', 'Milk', '2']);
      expect(_note(desk.text).title, 'New Note');
      expect(_listed(desk.text), 'Milk · 2');
    }, variant: TargetPlatformVariant.all());

    testWidgets('names the first body row of a note the table opens', (
      tester,
    ) async {
      final desk = await tableIn(tester, '');
      await fill(tester, desk, ['Item', 'Qty', 'Milk', '2']);
      expect(_note(desk.text).title, 'Item · Qty');
      expect(_listed(desk.text), 'Milk · 2');
    }, variant: TargetPlatformVariant.all());

    testWidgets('keeps the body row once the columns are aligned and a row '
        'is added, by the editor\'s own edits', (tester) async {
      final desk = await tableIn(tester, Note.blankBody);
      await fill(tester, desk, ['Item', 'Qty', 'Milk', '2']);
      final controller = desk.note.controller;
      MarkdownTable table() => markdownTableAt(
        controller.markdownFor(controller.text),
        controller.text.indexOf('| Item'),
      )!;
      controller.value = setMarkdownTableColumnAlign(
        controller.value,
        table(),
        column: 1,
        align: MarkdownCellAlign.end,
      ).value;
      controller.value = insertMarkdownTableRow(
        controller.value,
        table(),
        after: 1,
      ).value;
      expect(controller.text, contains('| --- | ---: |'));
      expect(_listed(controller.text), 'Milk · 2');
    }, variant: TargetPlatformVariant.desktop());

    testWidgets('prefers the words after the table to its rows', (
      tester,
    ) async {
      final desk = await tableIn(tester, '');
      await fill(tester, desk, ['Item', 'Qty', 'Milk', '2']);
      expect(_listed('${desk.text}\n\nBuy before Friday'), 'Buy before Friday');
    }, variant: TargetPlatformVariant.desktop());

    testWidgets('names the note by the header while the rows are empty, '
        'under New Note as at its top', (tester) async {
      final under = await tableIn(tester, Note.blankBody);
      await fill(tester, under, ['Item', 'Qty']);
      expect(_note(under.text).name, 'Item · Qty', reason: 'KAP-893');
      expect(_listed(under.text), isNull);

      final opening = await tableIn(tester, '');
      await fill(tester, opening, ['Item', 'Qty']);
      expect(_note(opening.text).title, 'Item · Qty');
      expect(_listed(opening.text), isNull);
    }, variant: TargetPlatformVariant.desktop());
  });

  group('a markdown table pasted', () {
    String markdown(String text) => _pasted(ClipboardSnapshot(text: text));

    test('into an empty note, and under the new note\'s title', () {
      for (final text in [
        '| Item | Qty |\n| --- | --- |\n| Milk | 2 |',
        '| Item | Qty |\n|---|---|\n| Milk | 2 |\n',
        '\n| Item | Qty |\n| :-- | --: |\n| Milk | 2 |',
      ]) {
        final body = markdown(text);
        expect(_listed(body), 'Milk · 2', reason: text);
        expect(_listed('${Note.blankBody}$body'), 'Milk · 2', reason: text);
      }
    });

    test('with no pipe at its ends reads as the table it is', () {
      final body = markdown('Item | Qty\n--- | ---\nMilk | 2');
      expect(_listed(body), 'Milk | 2');
      expect(_listed('${Note.blankBody}$body'), 'Milk | 2');
    });

    test('with no body rows names the note by its header', () {
      final body = markdown('| Item | Qty |\n| --- | --- |');
      expect(_listed(body), isNull);
      expect(_note('${Note.blankBody}$body').name, 'Item · Qty');
      expect(_listed('${Note.blankBody}$body'), isNull);
    });
  });

  group('an HTML table pasted', () {
    String html(String table) =>
        _pasted(ClipboardSnapshot(text: 'x', html: table));

    test('from a spreadsheet, with cells and no header', () {
      final body = html(
        '<table><tr><td>Item</td><td>Qty</td></tr>'
        '<tr><td>Milk</td><td>2</td></tr></table>',
      );
      expect(_note(body).title, 'Item · Qty');
      expect(_listed(body), 'Milk · 2');
    });

    test('from a web page, with a head and a body', () {
      final body = html(
        '<table><thead><tr><th>Item</th><th>Qty</th></tr></thead>'
        '<tbody><tr><td>Milk</td><td>2</td></tr></tbody></table>',
      );
      expect(_listed(body), 'Milk · 2');
      expect(_listed('${Note.blankBody}$body'), 'Milk · 2');
    });

    test('from a web page, with only a head', () {
      final body = html(
        '<table><thead><tr><th>Item</th><th>Qty</th></tr></thead></table>',
      );
      expect(_listed(body), isNull);
      expect(_note('${Note.blankBody}$body').name, 'Item · Qty');
      expect(_listed('${Note.blankBody}$body'), isNull);
    });

    test('copied from Google Sheets, Excel and Numbers', () {
      expect(
        _listed(_fixture('google-sheets/class-data-plain-view-only')),
        'Andrew · Male · 1. Freshman · SD · Math',
      );
      expect(
        _listed(_fixture('excel/budget-range-mac')),
        // Its bold header cells read as their words (KAP-902).
        'Item · Qty · Unit price · Total',
      );
      expect(
        _listed(_fixture('numbers/table-cells')),
        'Notebooks · 12 · \$3.50',
      );
    });

    test('copied from a web page, as its first body row', () {
      expect(
        _listed(_fixture('wikipedia/periodic-table-merged-cells')),
        'Orbital · s · p · d · f · g · h · i',
      );
      expect(
        _listed(_fixture('wikipedia/einstein-infobox-lead')),
        'Personal',
        reason: 'the first words after the infobox, not the rule before them',
      );
    });
  });

  group('a table synced from 1.35.23', () {
    test('reads as its first body row, with or without a closing line', () {
      for (final body in [
        '| Item | Qty |\n| --- | --- |\n| Milk | 2 |',
        '| Item | Qty |\n| --- | ---: |\n| Milk | 2 |\n',
        'New Note\n| Column 1 | Column 2 |\n| --- | --- |\n| Milk | 2 |\n',
      ]) {
        expect(_listed(body), 'Milk · 2', reason: body);
      }
    });
  });

  group('a rule between paragraphs', () {
    test('is no words for the snippet', () {
      expect(_listed('Title\n---\nFirst words'), 'First words');
      expect(_listed('Title\n\n***\n\n- - -\n___\nFirst words'), 'First words');
      expect(_listed('Title\n---'), isNull);
    });
  });
}
