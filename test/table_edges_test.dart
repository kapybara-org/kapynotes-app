import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/paste/markdown_text.dart';
import 'package:kapy_notes/paste/paste_tree.dart';
import 'package:kapy_notes/ui/editor/markdown_editing.dart';
import 'package:kapy_notes/ui/editor/markdown_syntax.dart';
import 'package:material_ui/material_ui.dart';

import 'support/desk.dart';
import 'test_fonts.dart';

/// The end of Sanjay's solar quote as his recording of 4 Dec shows it: a
/// line of words straight under the table's last row, with no blank line.
const _table =
    '| Item | Make | Spec | Price |\n'
    '| --- | --- | --- | --- |\n'
    '| **Inverter** | Deye | 5 kW hybrid | — |\n'
    '| Labels | — | "Dual supply" warnings at UPCL meter, outdoor box, '
    'ACDB, DCDB | — |';
const _stray = '**Cableq mm ₹____/m · AC 4C × 6 sq mm';
const _after =
    '**Scope and terms**\n'
    '- R\n'
    'gistered PM Surya Ghar vendor (Uttarakhand); write vendor ID on the '
    'quote.\n'
    '- You handle the subsidy, UPCL NOC, agreement and net\n'
    'meter; UPCL fees at actual with receipts.';
const _tail = 'Solar quote\n\n$_table\n$_stray\n\n$_after';

final _mac = TargetPlatformVariant.only(TargetPlatform.macOS);

void main() {
  setUpAll(loadTestFonts);

  group('a line straight after a table', () {
    test('is the paragraph after it, not one more row', () {
      final analysis = MarkdownAnalyzer.analyzeWhole(_tail);
      final table = analysis.tables.single;
      expect(table.rows, hasLength(3));
      expect(_tail.substring(table.start, table.end), _table);
      expect(
        markdownTableAt(analysis, _tail.indexOf(_stray)),
        isNull,
        reason: 'so a selection in it is drawn over its words',
      );
    });

    test('is copied as the paragraph after the table', () {
      final blocks = readNoteMarkdown(_tail);
      final table = blocks.whereType<PasteTable>().single;
      expect(table.rows, hasLength(3));
      expect(blocks[blocks.indexOf(table) + 1], isA<PasteParagraph>());
    });

    test('a row with pipes still joins the table, as GFM has it', () {
      const note = '$_table\nPanels | Waaree | 540 W\nwords';
      final table = MarkdownAnalyzer.analyzeWhole(note).tables.single;
      expect(table.rows, hasLength(4));
      expect(note.substring(table.end), '\nwords');
    });

    test('what claims a line before a table still does', () {
      const note = '# Title | x\n| --- | --- |\n| a | b |';
      expect(MarkdownAnalyzer.analyzeWhole(note).tables, isEmpty);
    });

    testWidgets('opens outside the table, with every word kept', (
      tester,
    ) async {
      final desk = Desk(tester);
      await desk.open(_tail, window: const Size(900, 700));
      await desk.settle();
      final frame = desk.editor.debugTableFrames.single;
      expect(frame.rowEdges, hasLength(4), reason: 'three rows, no fourth');
      expect(desk.text, _tail, reason: 'opening a note writes nothing');

      final start = _tail.indexOf(_stray);
      final boxes = desk.note.state.boxesFor(
        TextSelection(baseOffset: start, extentOffset: start + 12),
      );
      expect(boxes, isNotEmpty, reason: 'its words select as words');
      for (final box in boxes) {
        expect(
          desk.note.toGlobal(Offset(0, box.top)).dy,
          greaterThanOrEqualTo(frame.grid.bottom - 1),
        );
      }
    }, variant: _mac);

    for (final scale in [1.0, 1.5]) {
      testWidgets('sits a blank line below the grid from the start, so the '
          'first edit anywhere in the note moves nothing, at $scale×', (
        tester,
      ) async {
        final desk = Desk(tester);
        await desk.open(
          _tail,
          window: const Size(900, 700),
          editorTextScale: scale,
        );
        await desk.settle();
        // From the title, which an edit there may scroll into view.
        List<double> where() {
          final frame = desk.editor.debugTableFrames.single;
          final title = desk.on('quote').dy;
          return [
            for (final y in [
              ...frame.rowEdges,
              desk.on(_stray).dy,
              desk.on('Scope and terms').dy,
            ])
              y - title,
          ];
        }

        final before = where();
        expect(
          before[before.length - 2] - before[before.length - 3],
          greaterThan(20),
          reason: 'a blank line of room between the grid and the words',
        );

        desk.place('Solar'.length);
        await desk.type('s');
        await desk.settle();
        expect(desk.text, startsWith('Solars quote\n\n'));
        expect(
          desk.text,
          contains('DCDB | — |\n\n'),
          reason: 'the edit wrote the blank line',
        );
        expect(where(), before);
      }, variant: _mac);
    }

    testWidgets('a click in that room puts the caret at the start of the '
        'words, as on the blank line it stands for', (tester) async {
      final desk = Desk(tester);
      await desk.open(_tail, window: const Size(900, 700));
      await desk.settle();
      final frame = desk.editor.debugTableFrames.single;
      await desk.click(
        Offset(frame.columnEdges.first + 40, frame.rowEdges.last + 4),
      );
      await desk.settle();
      expect(find.byKey(const ValueKey('table-cell-editor')), findsNothing);
      expect(
        desk.selection,
        TextSelection.collapsed(offset: _tail.indexOf(_stray)),
      );
      expect(desk.text, _tail);
    }, variant: _mac);

    testWidgets('gains a blank line above it once the note is edited, so '
        'older versions read it the same way', (tester) async {
      final desk = Desk(tester);
      await desk.open(_tail, window: const Size(900, 700));
      desk.place(_tail.indexOf('AC 4C'));
      await desk.type('·');
      expect(
        desk.text,
        'Solar quote\n\n$_table\n\n${_stray.replaceFirst('AC 4C', '·AC 4C')}'
        '\n\n$_after',
      );
      expect(desk.selection.baseOffset, desk.text.indexOf('AC 4C'));
    }, variant: _mac);
  });

  group('Backspace at the start of the paragraph after a table', () {
    const note = 'Solar quote\n\n$_table\n\n$_after';

    testWidgets('goes to the end of the last cell and changes nothing', (
      tester,
    ) async {
      final desk = Desk(tester);
      await desk.open(note, window: const Size(900, 700));
      desk.place(note.indexOf('**Scope'));
      await desk.settle();
      await desk.key(LogicalKeyboardKey.backspace);
      await desk.settle();
      expect(desk.text, note);
      final field = tester.widget<TextField>(
        find.byKey(const ValueKey('table-cell-editor')),
      );
      expect(field.controller!.text, '—');
      expect(
        field.controller!.selection,
        const TextSelection.collapsed(offset: 1),
      );
    }, variant: _mac);

    testWidgets('of a line written straight under it, too', (tester) async {
      final desk = Desk(tester);
      await desk.open(_tail, window: const Size(900, 700));
      desk.place(_tail.indexOf(_stray));
      await desk.settle();
      await desk.key(LogicalKeyboardKey.backspace);
      await desk.settle();
      expect(desk.text, _tail);
      expect(find.byKey(const ValueKey('table-cell-editor')), findsOneWidget);
    }, variant: _mac);

    testWidgets('takes an empty line away', (tester) async {
      const spaced = 'Solar quote\n\n$_table\n\n\n$_after';
      final desk = Desk(tester);
      await desk.open(spaced, window: const Size(900, 700));
      desk.place(spaced.indexOf('\n\n\n') + 2);
      await desk.settle();
      await desk.key(LogicalKeyboardKey.backspace);
      await desk.settle();
      expect(desk.text, note);
      expect(find.byKey(const ValueKey('table-cell-editor')), findsNothing);
    }, variant: _mac);
  });

  test('Backspace under more than one blank line after a table takes one '
      'away, as it joins nothing', () {
    for (final gap in ['\n\n\n', '\n\n\n\n']) {
      final old = '$_table$gap$_stray';
      final at = old.indexOf(_stray);
      expect(
        backspaceIntoTable(
          TextEditingValue(
            text: old,
            selection: TextSelection.collapsed(offset: at),
          ),
          TextEditingValue(
            text: old.replaceRange(at - 1, at, ''),
            selection: TextSelection.collapsed(offset: at - 1),
          ),
          MarkdownAnalyzer.analyzeWhole(old),
        ),
        isNull,
        reason: '${gap.length} line breaks',
      );
    }
  });

  test('a blank line is written after each table a paragraph meets', () {
    const value = TextEditingValue(
      text: '$_table\nwords\n\n$_table\nmore',
      selection: TextSelection.collapsed(offset: 4),
    );
    final edit = separateTextFromTables(
      value,
      MarkdownAnalyzer.analyzeWhole(value.text),
    )!;
    expect(edit.text, '$_table\n\nwords\n\n$_table\n\nmore');
    expect(edit.selection, value.selection);
    const apart = '$_table\n\nwords';
    expect(
      separateTextFromTables(
        const TextEditingValue(text: apart),
        MarkdownAnalyzer.analyzeWhole(apart),
      ),
      isNull,
    );
  });
}
