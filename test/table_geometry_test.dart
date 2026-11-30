import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ui/editor/markdown_syntax.dart';
import 'package:kapy_notes/ui/editor/table_geometry.dart';

const _base = TextStyle(fontSize: 14);

/// The geometry of the one table in [note].
///
/// Exact pixel widths belong to whichever font the test runner has, so what is
/// asserted below is the arithmetic — padding, capping, fitting, the sum of the
/// columns — rather than numbers that would only be true here.
TableGeometry geometryFor(
  String note, {
  double? fitToWidth,
  double minRowHeight = 0,
}) {
  final analysis = MarkdownAnalyzer.analyzeWhole(note);
  final geometry = TableGeometry(
    table: analysis.tables.single,
    analysis: analysis,
    base: _base,
    scaler: TextScaler.noScaling,
    runStyle: (base, styles, words) => base,
    fitToWidth: fitToWidth,
    minRowHeight: minRowHeight,
  );
  addTearDown(geometry.dispose);
  return geometry;
}

const simple = '| Item | Cost |\n| --- | --- |\n| Tea | 4 |';

/// A table whose first column wants far more room than its second.
const lopsided =
    '| Notes | N |\n'
    '| --- | --- |\n'
    '| a sentence long enough to want a great deal of room | 4 |';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('columns, at their natural size', () {
    test('one per column of the table', () {
      expect(geometryFor(simple).columns.length, 2);
      expect(
        geometryFor(
          '| a | b | c |\n|---|---|---|\n| 1 | 2 | 3 |',
        ).columns.length,
        3,
      );
    });

    test('each is its widest cell plus padding on both sides', () {
      final geometry = geometryFor(simple);
      for (var c = 0; c < geometry.columns.length; c++) {
        expect(
          geometry.columns[c],
          greaterThan(TableGeometry.padding * 2),
          reason: 'column $c has words in it',
        );
        expect(
          geometry.innerWidth(c),
          closeTo(geometry.columns[c] - TableGeometry.padding * 2, 0.001),
        );
      }
    });

    test('a column holding longer words is wider', () {
      final narrow = geometryFor('| a |\n| --- |\n| b |');
      final wide = geometryFor(
        '| a |\n| --- |\n| a much longer cell than that |',
      );
      expect(wide.columns.single, greaterThan(narrow.columns.single));
    });

    test('an empty cell still leaves a column to click in', () {
      final geometry = geometryFor('| a | b |\n| --- | --- |\n|  |  |');
      expect(geometry.columns.length, 2);
      for (final column in geometry.columns) {
        expect(column, greaterThanOrEqualTo(TableGeometry.padding * 2));
      }
    });

    test('a very long cell is cut short rather than crowding the rest out', () {
      final geometry = geometryFor('| a |\n| --- |\n| ${'word ' * 300} |');
      expect(
        geometry.columns.single,
        lessThanOrEqualTo(
          TableGeometry.maxCellWidth + TableGeometry.padding * 2 + 0.001,
        ),
      );
    });

    test('the width is the sum of every column', () {
      final geometry = geometryFor(simple);
      expect(
        geometry.width,
        closeTo(geometry.columns.reduce((a, b) => a + b), 0.001),
      );
    });
  });

  group('fitted into a width', () {
    test('a table that already fits is left exactly as it was', () {
      final natural = geometryFor(simple);
      final fitted = geometryFor(simple, fitToWidth: natural.width + 200);
      expect(fitted.width, closeTo(natural.width, 0.001));
      for (var c = 0; c < fitted.columns.length; c++) {
        expect(fitted.columns[c], closeTo(natural.columns[c], 0.001));
      }
    });

    test('a table too wide is brought inside the width given', () {
      final fitted = geometryFor(lopsided, fitToWidth: 200);
      expect(fitted.width, lessThanOrEqualTo(200.001));
    });

    test('the widest column gives up the room, not the narrow one', () {
      final natural = geometryFor(lopsided);
      final fitted = geometryFor(lopsided, fitToWidth: 200);
      final wideLoss = natural.columns[0] - fitted.columns[0];
      final narrowLoss = natural.columns[1] - fitted.columns[1];
      expect(wideLoss, greaterThan(narrowLoss));
      expect(
        narrowLoss,
        closeTo(0, 0.001),
        reason: 'a column of one digit had nothing to give',
      );
    });

    test('an impossibly narrow width is shared equally', () {
      final fitted = geometryFor(lopsided, fitToWidth: 40);
      expect(fitted.width, lessThanOrEqualTo(40.001));
      expect(fitted.columns[0], closeTo(fitted.columns[1], 0.001));
    });

    test('words wrap instead of being cut short', () {
      final wide = geometryFor(lopsided);
      final narrow = geometryFor(lopsided, fitToWidth: 200);
      final row = narrow.table.rows.last;
      expect(
        narrow.cell(row, 0)!.height,
        greaterThan(wide.cell(wide.table.rows.last, 0)!.height),
        reason: 'the same sentence needs more lines in a narrower column',
      );
      expect(
        narrow.cell(row, 0)!.didExceedMaxLines,
        isFalse,
        reason: 'nothing is hidden behind an ellipsis when it can wrap',
      );
    });

    test('a cell is laid out inside its own column', () {
      final narrow = geometryFor(lopsided, fitToWidth: 200);
      final row = narrow.table.rows.last;
      expect(
        narrow.cell(row, 0)!.width,
        lessThanOrEqualTo(narrow.innerWidth(0) + 0.001),
      );
    });
  });

  group('row heights', () {
    test('a row is at least as tall as one line of the note', () {
      final geometry = geometryFor(simple, minRowHeight: 29);
      for (final row in geometry.table.rows) {
        expect(geometry.rowHeight(row), greaterThanOrEqualTo(29));
      }
    });

    test('a wrapped row is taller than a row of one line', () {
      final narrow = geometryFor(lopsided, fitToWidth: 200, minRowHeight: 29);
      expect(
        narrow.rowHeight(narrow.table.rows.last),
        greaterThan(narrow.rowHeight(narrow.table.rows.first)),
      );
    });

    test('a row is its tallest cell plus padding above and below', () {
      final geometry = geometryFor(simple);
      final row = geometry.table.rows.first;
      final tallest = [
        for (var c = 0; c < geometry.columns.length; c++)
          geometry.cell(row, c)!.height,
      ].reduce((a, b) => a > b ? a : b);
      expect(
        geometry.rowHeight(row),
        closeTo(tallest + TableGeometry.verticalPadding * 2, 0.001),
      );
    });

    test('the height is every row added up', () {
      final geometry = geometryFor(simple, minRowHeight: 29);
      expect(
        geometry.height,
        closeTo(
          geometry.table.rows.map(geometry.rowHeight).reduce((a, b) => a + b),
          0.001,
        ),
      );
    });
  });

  group('cells', () {
    test('carry the words, with the markdown taken off', () {
      final geometry = geometryFor('| a |\n| --- |\n| **bold** |');
      expect(
        geometry.cell(geometry.table.rows.last, 0)?.plainText,
        'bold',
        reason: 'the asterisks are syntax, not words',
      );
    });

    test('a column the row does not have has no words', () {
      final geometry = geometryFor(simple);
      expect(geometry.cell(geometry.table.rows.first, 5), isNull);
    });

    test('a short row has an empty cell where it stops', () {
      final geometry = geometryFor('| a | b | c |\n|---|---|---|\n| 1 |');
      final row = geometry.table.rows.last;
      expect(geometry.cell(row, 0)?.plainText, '1');
      expect(geometry.cell(row, 2)?.plainText, isEmpty);
    });
  });

  group('finding a column by where it is', () {
    test('left edges add up', () {
      final geometry = geometryFor(simple);
      expect(geometry.columnLeft(0), 0);
      expect(geometry.columnLeft(1), closeTo(geometry.columns[0], 0.001));
      expect(geometry.columnLeft(2), closeTo(geometry.width, 0.001));
    });

    test('an offset names the column it is in', () {
      final geometry = geometryFor(simple);
      expect(geometry.columnAt(0), 0);
      expect(geometry.columnAt(geometry.columns[0] - 0.1), 0);
      expect(geometry.columnAt(geometry.columns[0]), 1);
      expect(geometry.columnAt(geometry.width - 0.1), 1);
    });

    test('and nothing outside the grid', () {
      final geometry = geometryFor(simple);
      expect(geometry.columnAt(-1), isNull);
      expect(geometry.columnAt(geometry.width), isNull);
      expect(geometry.columnAt(geometry.width + 50), isNull);
    });
  });

  group('collaborator carets', () {
    test('stay inside the visible cell and advance through its words', () {
      final geometry = geometryFor(simple, minRowHeight: 29);
      final row = geometry.table.rows.last;
      final source = row.cells.first;
      final start = geometry.caretRectInCell(row, 0, source.start)!;
      final end = geometry.caretRectInCell(row, 0, source.end)!;

      expect(start.left, greaterThanOrEqualTo(TableGeometry.padding));
      expect(end.left, greaterThan(start.left));
      expect(start.top, greaterThanOrEqualTo(0));
      expect(end.bottom, lessThanOrEqualTo(geometry.rowHeight(row) + 0.001));
    });

    test('follow wrapped words onto their visible line', () {
      final geometry = geometryFor(lopsided, fitToWidth: 120, minRowHeight: 29);
      final row = geometry.table.rows.last;
      final source = row.cells.first;
      final start = geometry.caretRectInCell(row, 0, source.start)!;
      final end = geometry.caretRectInCell(row, 0, source.end)!;

      expect(end.top, greaterThan(start.top));
    });

    test('honour the column alignment', () {
      final startAligned = geometryFor('| a long heading |\n| :--- |\n| x |');
      final endAligned = geometryFor('| a long heading |\n| ---: |\n| x |');
      final startRow = startAligned.table.rows.last;
      final endRow = endAligned.table.rows.last;

      expect(
        endAligned.caretRectInCell(endRow, 0, endRow.cells.first.start)!.left,
        greaterThan(
          startAligned
              .caretRectInCell(startRow, 0, startRow.cells.first.start)!
              .left,
        ),
      );
    });
  });

  group('a formatted cell', () {
    /// Where [painted] sits in the cell's painted words, as the grid draws it.
    List<Rect> painted(
      TableGeometry geometry,
      MarkdownTableRow row,
      String words,
    ) {
      final cell = geometry.cell(row, 0)!;
      final at = cell.plainText.indexOf(words);
      final caret = geometry.caretRectInCell(row, 0, row.cells.first.start)!;
      return [
        for (final box in cell.getBoxesForSelection(
          TextSelection(baseOffset: at, extentOffset: at + words.length),
        ))
          box.toRect().shift(
            Offset(caret.left, caret.top) -
                cell.getOffsetForCaret(
                  const TextPosition(offset: 0),
                  Rect.zero,
                ),
          ),
      ];
    }

    for (final (source, words) in [
      ('**ab** cd', 'cd'),
      ('*ab* cd', 'cd'),
      ('`ab` cd', 'cd'),
      ('[ab](https://example.com/a/long/path) cd', 'cd'),
      ('ab **cd** ef', 'cd'),
      ('~~ab~~ 東京 🍵', '東京'),
    ]) {
      test('selecting "$words" in `$source` covers exactly those glyphs', () {
        final note = '| a |\n| --- |\n| $source |';
        final geometry = geometryFor(note);
        final row = geometry.table.rows.last;
        final start = note.lastIndexOf(words);
        final selected = geometry.selectionInCell(
          row,
          0,
          start,
          start + words.length,
        );
        expect(selected, painted(geometry, row, words));
      });

      test(
        'the caret before "$words" in `$source` stands at its first glyph',
        () {
          final note = '| a |\n| --- |\n| $source |';
          final geometry = geometryFor(note);
          final row = geometry.table.rows.last;
          final caret = geometry.caretRectInCell(
            row,
            0,
            note.lastIndexOf(words),
          )!;
          expect(caret.left, painted(geometry, row, words).first.left);
        },
      );
    }

    test('a caret on a hidden marker stands where the words meet', () {
      const note = '| a |\n| --- |\n| **ab** cd |';
      final geometry = geometryFor(note);
      final row = geometry.table.rows.last;
      final closing = note.indexOf('** cd');
      final afterB = geometry.caretRectInCell(row, 0, closing)!;
      expect(afterB.left, painted(geometry, row, 'b').first.right);
      expect(geometry.caretRectInCell(row, 0, closing + 2)!.left, afterB.left);
    });
  });

  group('the cache', () {
    TableGeometry ask(
      TableGeometryCache cache,
      MarkdownAnalysis analysis, {
      double? fitToWidth,
      TextStyle base = _base,
    }) => cache.of(
      table: analysis.tables.single,
      analysis: analysis,
      base: base,
      scaler: TextScaler.noScaling,
      runStyle: (base, styles, words) => base,
      fitToWidth: fitToWidth,
    );

    test('typing in one cell measures only that row again', () {
      final cache = TableGeometryCache();
      addTearDown(cache.dispose);
      const before =
          '| Item | Cost |\n| --- | --- |\n| Tea | 4 |\n| Cake | 5 |';
      final first = ask(cache, MarkdownAnalyzer.analyzeWhole(before));
      final tea = first.cell(first.table.rows[1], 0);
      final cake = first.cell(first.table.rows[2], 0);

      final after = MarkdownAnalyzer.analyzeWhole(
        before.replaceFirst('Tea', 'Green tea'),
      );
      final second = ask(cache, after);
      final rows = second.table.rows;
      expect(identical(second.cell(rows[2], 0), cake), isTrue);
      expect(identical(second.cell(rows[1], 0), tea), isFalse);
      expect(second.cell(rows[1], 0)!.plainText, 'Green tea');
      expect(second.cell(rows[2], 0)!.plainText, 'Cake');
      expect(
        second.columns.first,
        greaterThan(first.columns.first),
        reason: 'the longer words widen their column',
      );
      // The grid it kept them from is disposed, and they still lay out.
      second.cell(rows[2], 0)!.layout(maxWidth: 200);
      expect(second.cell(rows[2], 0)!.width, greaterThan(0));
    });

    test('measures one table once', () {
      final cache = TableGeometryCache();
      addTearDown(cache.dispose);
      final analysis = MarkdownAnalyzer.analyzeWhole(simple);
      expect(identical(ask(cache, analysis), ask(cache, analysis)), isTrue);
    });

    test('measures again when the width it is fitted into changes', () {
      final cache = TableGeometryCache();
      addTearDown(cache.dispose);
      final analysis = MarkdownAnalyzer.analyzeWhole(simple);
      expect(
        identical(
          ask(cache, analysis, fitToWidth: 600),
          ask(cache, analysis, fitToWidth: 400),
        ),
        isFalse,
        reason: 'a narrower column cannot reuse a wider answer',
      );
    });

    test('measures again when the style changes', () {
      final cache = TableGeometryCache();
      addTearDown(cache.dispose);
      final analysis = MarkdownAnalyzer.analyzeWhole(simple);
      expect(
        identical(
          ask(cache, analysis),
          ask(cache, analysis, base: const TextStyle(fontSize: 22)),
        ),
        isFalse,
      );
    });

    test('hands back the grid for a table that only moved', () {
      final cache = TableGeometryCache();
      addTearDown(cache.dispose);
      final first = MarkdownAnalyzer.analyzeWhole(simple);
      final moved = MarkdownAnalyzer.analyzeWhole('Above it\n\n$simple');
      final before = ask(cache, first);
      final after = ask(cache, moved);
      final rows = first.tables.single.rows;
      final movedRows = moved.tables.single.rows;
      expect(after.table, same(moved.tables.single));
      expect(after.columns, same(before.columns));
      for (var i = 0; i < rows.length; i++) {
        expect(after.rowHeight(movedRows[i]), before.rowHeight(rows[i]));
        expect(after.cell(movedRows[i], 0), same(before.cell(rows[i], 0)));
      }
    });

    test('measures again when a table\'s words change', () {
      final cache = TableGeometryCache();
      addTearDown(cache.dispose);
      final before = ask(cache, MarkdownAnalyzer.analyzeWhole(simple));
      final edited = MarkdownAnalyzer.analyzeWhole('$simple more');
      expect(ask(cache, edited).columns, isNot(same(before.columns)));
    });

    test('forgets everything when the note is read again', () {
      final cache = TableGeometryCache();
      addTearDown(cache.dispose);
      final first = MarkdownAnalyzer.analyzeWhole(simple);
      final second = MarkdownAnalyzer.analyzeWhole(simple);
      expect(
        identical(ask(cache, first), ask(cache, second)),
        isFalse,
        reason: 'every offset held came from the analysis that was replaced',
      );
    });
  });

  group('fitted, words kept whole', () {
    // Short labels beside a column of prose, as a budget table has them.
    const budget =
        '| Item | Cost | Notes |\n'
        '| --- | --- | --- |\n'
        '| Flights | 420 usd | Booked through the airline, window seats |\n'
        '| Hotel | 610 usd | Three nights, breakfast included |';

    double longestWord(String word) {
      final painter = TextPainter(
        text: TextSpan(text: word, style: _base),
        textDirection: TextDirection.ltr,
      )..layout();
      addTearDown(painter.dispose);
      return painter.width + TableGeometry.padding * 2;
    }

    test('no column is narrower than its longest word while they all fit', () {
      final natural = geometryFor(budget);
      final needed =
          longestWord('Flights') +
          longestWord('420') +
          longestWord('breakfast');
      // Room for every longest word, but nowhere near the natural width.
      final width = needed + 30;
      expect(natural.width, greaterThan(width));
      final fitted = geometryFor(budget, fitToWidth: width);
      expect(fitted.width, closeTo(width, 0.5));
      expect(
        fitted.columns[2],
        greaterThanOrEqualTo(longestWord('breakfast') - 0.5),
        reason: 'the prose column keeps room for its longest word',
      );
      expect(
        fitted.columns[0],
        greaterThanOrEqualTo(longestWord('Flights') - 0.5),
      );
    });

    test('too narrow even for that, it still fits the width it is given', () {
      final fitted = geometryFor(budget, fitToWidth: 120);
      expect(fitted.width, closeTo(120, 0.5));
    });
  });

  group('a column someone widened', () {
    final dashes = '-' * 60;
    final widened =
        '| Item | Who | Cost |\n'
        '| $dashes | --- | --- |\n'
        '| Tickets | Sanjay | 896 |';

    test('leaves every other column room for its longest word', () {
      final natural = geometryFor(widened.replaceFirst(dashes, '---'));
      final fitted = geometryFor(widened, fitToWidth: 400);
      expect(fitted.width, lessThanOrEqualTo(400.001));
      expect(
        fitted.columns[1],
        greaterThanOrEqualTo(natural.columns[1] - 0.001),
      );
      expect(
        fitted.columns[2],
        greaterThanOrEqualTo(natural.columns[2] - 0.001),
      );
      expect(fitted.columns[0], greaterThan(natural.columns[0]));
    });

    test('is brought up to its own longest word, whatever was set', () {
      final narrow = widened.replaceFirst(dashes, '----');
      final fitted = geometryFor(narrow, fitToWidth: 400);
      expect(
        fitted.columns[0],
        greaterThanOrEqualTo(fitted.minimums[0] - 0.001),
      );
    });

    test('has a drag limit that keeps the others at their minimum', () {
      final fitted = geometryFor(widened, fitToWidth: 400);
      expect(
        fitted.maximumWidth(0),
        closeTo(400 - fitted.minimums[1] - fitted.minimums[2], 0.001),
      );
      expect(geometryFor(widened).maximumWidth(0), isNull);
    });

    test('is limited by its own minimum when the table cannot fit', () {
      final fitted = geometryFor(widened, fitToWidth: 120);
      expect(fitted.maximumWidth(0), fitted.minimums[0]);
    });
  });

  group('a <br> in a cell', () {
    test('starts a line of its own, at the natural size and fitted alike', () {
      for (final fitToWidth in [null, 400.0]) {
        final geometry = geometryFor(
          '| a |\n| --- |\n| one<br>two |',
          fitToWidth: fitToWidth,
        );
        final [header, row] = geometry.table.rows;
        final cell = geometry.cell(row, 0)!;
        expect(cell.plainText, 'one\ntwo', reason: '$fitToWidth');
        expect(cell.computeLineMetrics(), hasLength(2), reason: '$fitToWidth');
        expect(
          geometry.rowHeight(row),
          greaterThan(geometry.rowHeight(header)),
          reason: '$fitToWidth',
        );
      }
    });

    test('at the natural size, cuts each of its lines short on its own', () {
      final long = List.filled(40, 'word').join(' ');
      final geometry = geometryFor('| a |\n| --- |\n| $long<br>short |');
      final cell = geometry.cell(geometry.table.rows[1], 0)!;
      final lines = cell.plainText.split('\n');
      expect(lines, hasLength(2));
      expect(lines.first, endsWith('…'));
      expect(lines.last, 'short');
      expect(cell.computeLineMetrics(), hasLength(2));
      expect(cell.width, lessThanOrEqualTo(TableGeometry.maxCellWidth));
    });
  });
}
