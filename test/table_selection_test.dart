import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/data/blob_store.dart';
import 'package:kapy_notes/ui/editor/note_field.dart';
import 'package:material_ui/material_ui.dart';

import 'support/desk.dart';
import 'test_fonts.dart';

const _table =
    '| Material | Make | Specification |\n'
    '| --- | --- | --- |\n'
    '| Solar Panel | Reliance | RNE Pro-L 710 Wp HJT bifacial |\n'
    '| DC Cable | Polycab | 1 Core x 4 sq mm copper solar cable |\n'
    '| Conduit | Polycab | UV-resistant outdoor conduit |';
const _body =
    'Requirements\n'
    '# 5 kW Rooftop\n'
    'Sites: Shyampur and Badowala\n'
    '\n'
    '$_table\n'
    '\n'
    'after the table';

/// Wide enough that the grid reaches into the margin on either side.
const _spread =
    '| Material | Make | Specification | Warranty |\n'
    '| --- | --- | --- | --- |\n'
    '| Solar Panel | Reliance | RNE Pro-L 710 Wp HJT bifacial, DCR + '
    'flash-test reports and DCR certificate; serials on invoice | '
    'Product 15 yrs; performance 30 yrs |\n'
    '| DC Cable | Polycab | 1 Core x 4 sq mm copper solar cable, EN 50618 | - |\n'
    '| Conduit | Polycab | UV-resistant heavy-duty outdoor conduit | - |';

/// Wider than its frame: it scrolls sideways.
final _scrolling = [
  '| ${[for (var c = 1; c <= 9; c++) 'Column heading $c'].join(' | ')} |',
  '| ${List.filled(9, '---').join(' | ')} |',
  for (var r = 1; r <= 3; r++)
    '| ${[for (var c = 1; c <= 9; c++) 'cell $r.$c with words'].join(' | ')} |',
].join('\n');

void main() {
  late Directory folder;
  late BlobStore store;

  setUpAll(() async {
    await loadTestFonts();
    folder = await Directory.systemTemp.createTemp('kapy_table_selection_');
    store = BlobStore(directory: folder);
  });

  tearDownAll(() => folder.delete(recursive: true));

  final tableStart = _body.indexOf(_table);
  final tableEnd = tableStart + _table.length;

  Future<Desk> open(WidgetTester tester, {String body = _body}) async {
    final desk = Desk(tester);
    await desk.open(body, window: const Size(1000, 900), images: store);
    return desk;
  }

  /// The middle of a cell of the grid, on the screen.
  Offset cell(Desk desk, int row, int column) {
    final frame = desk.editor.debugTableFrames.single;
    return Offset(
      (frame.columnEdges[column] + frame.columnEdges[column + 1]) / 2,
      (frame.rowEdges[row] + frame.rowEdges[row + 1]) / 2,
    );
  }

  group('a selection reaching into a table takes all of it', () {
    testWidgets('dragged down from the words above', (tester) async {
      final desk = await open(tester);
      await desk.drag(desk.on('5 kW'), cell(desk, 2, 1));
      final from = desk.text.indexOf('5 kW');
      expect(desk.selection.baseOffset, from);
      expect(desk.selection.extentOffset, tableEnd);
    }, variant: desktopPlatforms);

    testWidgets('dragged up from the words below', (tester) async {
      final desk = await open(tester);
      await desk.drag(desk.on('the table', 3), cell(desk, 1, 2));
      expect(desk.selection.baseOffset, desk.text.indexOf('the table') + 3);
      expect(desk.selection.extentOffset, tableStart);
    }, variant: desktopPlatforms);

    testWidgets('Shift-clicked from a caret above', (tester) async {
      final desk = await open(tester);
      desk.place(desk.text.indexOf('Shyampur'));
      await desk.settle();
      await desk.click(cell(desk, 3, 0), shift: true);
      expect(desk.selection.baseOffset, desk.text.indexOf('Shyampur'));
      expect(desk.selection.extentOffset, tableEnd);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets('set by a handle or a program from inside the grid', (
      tester,
    ) async {
      final desk = await open(tester);
      final row = desk.text.indexOf('DC Cable');
      desk.note.controller.selection = TextSelection(
        baseOffset: row + 3,
        extentOffset: desk.text.length,
      );
      await desk.settle();
      expect(
        desk.selection,
        TextSelection(baseOffset: tableStart, extentOffset: desk.text.length),
      );
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testWidgets('the end handle dragged into the grid on a phone', (
      tester,
    ) async {
      final desk = Desk(tester);
      await desk.open(
        _body,
        phone: true,
        window: const Size(390, 900),
        now: () => DateTime(2026, 12, 5, 11, 56),
      );
      final word = desk.on('Shyampur', 2);
      await tester.tapAt(word);
      await tester.pump(const Duration(milliseconds: 80));
      await tester.tapAt(word);
      await desk.settle();
      final start = desk.text.indexOf('Shyampur');
      expect(desk.selection.start, start);
      final knob = desk.at(desk.selection.end) + const Offset(0, 5);
      final gesture = await tester.startGesture(knob);
      final into = cell(desk, 2, 0);
      for (var i = 1; i <= 10; i++) {
        await gesture.moveTo(Offset.lerp(knob, into, i / 10)!);
        await tester.pump(const Duration(milliseconds: 16));
      }
      await gesture.up();
      await desk.settle();
      expect(
        desk.selection,
        TextSelection(baseOffset: start, extentOffset: tableEnd),
      );
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/selection_table_phone_dark.png'),
      );
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
  });

  testWidgets('a drag into a table taller than the window stays where it is', (
    tester,
  ) async {
    final tall = [
      '| Item | Cost |',
      '| --- | --- |',
      for (var i = 1; i <= 30; i++) '| Thing $i | $i |',
    ].join('\n');
    final body = 'Title\none\ntwo\nthree\n\n$tall\n\nafter';
    final desk = Desk(tester);
    await desk.open(body, window: const Size(900, 600));
    final scroll = tester
        .widget<NoteField>(find.byType(NoteField))
        .scrollController;
    scroll.jumpTo(0);
    await desk.settle();
    await desk.drag(desk.on('two'), cell(desk, 3, 1));
    expect(desk.selection.extentOffset, body.indexOf(tall) + tall.length);
    expect(scroll.offset, 0);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('Shift with an arrow walks over a table and back', (
    tester,
  ) async {
    final desk = await open(tester);
    final sites = desk.text.indexOf('Sites');
    desk.place(sites);
    await desk.settle();
    await desk.key(LogicalKeyboardKey.arrowDown, shift: true);
    await desk.settle();
    expect(desk.selection.extentOffset, tableStart - 1);
    await desk.key(LogicalKeyboardKey.arrowDown, shift: true);
    await desk.settle();
    expect(desk.selection.extentOffset, tableEnd);
    await desk.key(LogicalKeyboardKey.arrowDown, shift: true);
    await desk.settle();
    expect(desk.selection.extentOffset, tableEnd + 1);
    await desk.key(LogicalKeyboardKey.arrowUp, shift: true);
    await desk.settle();
    expect(desk.selection.extentOffset, tableEnd);
    await desk.key(LogicalKeyboardKey.arrowUp, shift: true);
    await desk.settle();
    expect(desk.selection.extentOffset, tableStart);
    expect(desk.selection.baseOffset, sites);
  }, variant: desktopPlatforms);

  testWidgets('Shift with an arrow walks up over a table and back', (
    tester,
  ) async {
    final desk = await open(tester);
    final after = desk.text.indexOf('after');
    desk.place(after);
    await desk.settle();
    for (var i = 0; i < 2; i++) {
      await desk.key(LogicalKeyboardKey.arrowUp, shift: true);
      await desk.settle();
    }
    expect(desk.selection.extentOffset, tableStart);
    await desk.key(LogicalKeyboardKey.arrowDown, shift: true);
    await desk.settle();
    expect(desk.selection.extentOffset, tableEnd);
    expect(desk.selection.baseOffset, after);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('a selection inside one table is left as it is', (tester) async {
    final desk = await open(tester);
    final solar = desk.text.indexOf('Solar');
    final cable = desk.text.indexOf('Cable');
    final inside = TextSelection(baseOffset: solar + 2, extentOffset: cable);
    desk.note.controller.selection = inside;
    await desk.settle();
    expect(desk.selection, inside);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('a selection in a note with no table is left as it is', (
    tester,
  ) async {
    final desk = await open(tester, body: 'one two\nthree four\nfive');
    await desk.drag(desk.on('two'), desk.on('four', 2));
    expect(
      desk.selection,
      TextSelection(
        baseOffset: desk.text.indexOf('two'),
        extentOffset: desk.text.indexOf('four') + 2,
      ),
    );
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  group('a selection over a table', () {
    Future<Desk> selected(WidgetTester tester) async {
      final desk = await open(tester);
      await desk.drag(desk.on('Sites'), cell(desk, 2, 1));
      expect(
        desk.selection,
        TextSelection(
          baseOffset: desk.text.indexOf('Sites'),
          extentOffset: tableEnd,
        ),
      );
      return desk;
    }

    testWidgets('copies the whole table, as Markdown and as rich text', (
      tester,
    ) async {
      final desk = await selected(tester);
      Map<String, Object?>? written;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('kapynotes/rich_clipboard'),
        (call) async {
          if (call.method == 'write') {
            written = Map<String, Object?>.from(call.arguments as Map);
          }
          return null;
        },
      );
      await tester.runAsync(() async {
        await desk.key(LogicalKeyboardKey.keyC, primary: true);
        await Future<void>.delayed(const Duration(milliseconds: 200));
      });
      await desk.settle();
      expect(written, isNotNull);
      final text = written!['text'] as String;
      expect(text, startsWith('Sites: Shyampur and Badowala'));
      expect(text, contains(_table));
      final html = written!['html'] as String;
      expect(html, contains('<table'));
      expect(html, contains('Solar Panel'));
      expect(html, contains('Conduit'));
      expect(desk.text, _body);
    }, variant: desktopPlatforms);

    testWidgets('cuts the whole table, and Undo brings it back', (
      tester,
    ) async {
      final desk = await selected(tester);
      await tester.runAsync(() async {
        await desk.key(LogicalKeyboardKey.keyX, primary: true);
        await Future<void>.delayed(const Duration(milliseconds: 200));
      });
      await desk.settle();
      expect(desk.text, 'Requirements\n# 5 kW Rooftop\n\n\nafter the table');
      expect(desk.editor.debugTableFrames, isEmpty);
      await desk.undo();
      expect(desk.text, _body);
      expect(desk.editor.debugTableFrames, hasLength(1));
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets('Delete removes just what is highlighted, and Undo brings '
        'it back', (tester) async {
      final desk = await selected(tester);
      await desk.key(LogicalKeyboardKey.backspace);
      await desk.settle();
      expect(desk.text, 'Requirements\n# 5 kW Rooftop\n\n\nafter the table');
      await desk.undo();
      expect(desk.text, _body);
      expect(desk.editor.debugTableFrames, hasLength(1));
    }, variant: desktopPlatforms);
  });

  group('how a selection over a table shows', () {
    /// The colour of each pixel the screen shows at [points].
    Future<List<Color>> pixels(WidgetTester tester, List<Offset> points) async {
      final bytes = (await tester.runAsync(() async {
        final image = await captureImage(
          find.byType(MaterialApp).evaluate().single,
        );
        final data = await image.toByteData();
        final width = image.width;
        image.dispose();
        return (data!, width);
      }))!;
      return [
        for (final point in points)
          () {
            final at = (point.dy.round() * bytes.$2 + point.dx.round()) * 4;
            return Color.fromARGB(
              bytes.$1.getUint8(at + 3),
              bytes.$1.getUint8(at),
              bytes.$1.getUint8(at + 1),
              bytes.$1.getUint8(at + 2),
            );
          }(),
      ];
    }

    Matcher tinted(Color under, Color tint) {
      final expected = Color.alphaBlend(tint, under);
      return predicate<Color>(
        (color) =>
            ((color.r - expected.r) * 255).abs() <= 3 &&
            ((color.g - expected.g) * 255).abs() <= 3 &&
            ((color.b - expected.b) * 255).abs() <= 3,
        'within 3 of $expected',
      );
    }

    String note(String table) =>
        'Requirements\n# 5 kW Rooftop\nSites: Shyampur and Badowala\n\n'
        '$table\n\nafter the table';

    for (final brightness in Brightness.values) {
      final name = brightness.name;
      testWidgets('over a grid reaching into the margin, $name', (
        tester,
      ) async {
        final desk = Desk(tester);
        await desk.open(
          note(_spread),
          window: const Size(1210, 760),
          brightness: brightness,
          now: () => DateTime(2026, 12, 5, 11, 56),
        );
        await desk.settle();
        final frame = desk.editor.debugTableFrames.single;
        final column = desk.at(0).dx;
        expect(frame.grid.left, lessThan(column - 20));
        // In the margin, over the first column, and in the blank line
        // between the words and the grid.
        final points = [
          Offset(
            frame.grid.left + 6,
            (frame.rowEdges[2] + frame.rowEdges[3]) / 2,
          ),
          Offset(column + 2, frame.grid.top - 8),
        ];
        final before = await pixels(tester, points);
        await desk.drag(desk.on('5 kW'), desk.on('the table', 3));
        expect(desk.selection.end, desk.text.indexOf('the table') + 3);
        final after = await pixels(tester, points);
        expect(after[0], tinted(before[0], desk.note.selectionColor!));
        expect(after[1], before[1]);
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('goldens/selection_table_over_$name.png'),
        );
      }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
    }

    testWidgets('dragged into a grid that scrolls sideways', (tester) async {
      final desk = Desk(tester);
      await desk.open(
        note(_scrolling),
        window: const Size(1000, 640),
        now: () => DateTime(2026, 12, 5, 11, 56),
      );
      await desk.settle();
      final start = desk.text.indexOf(_scrolling);
      await desk.drag(desk.on('Sites'), cell(desk, 2, 1));
      expect(desk.selection.extentOffset, start + _scrolling.length);
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/selection_table_scrolling_dark.png'),
      );
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
  });
}
