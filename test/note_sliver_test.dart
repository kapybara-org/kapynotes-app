import 'dart:math' as math;

import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/calc/engine.dart';
import 'package:kapy_notes/calc/highlight.dart';
import 'package:kapy_notes/core/editor_font.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/appearance.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/ui/editor/highlighting_controller.dart';
import 'package:kapy_notes/ui/editor/note_lines.dart';
import 'package:kapy_notes/ui/editor/note_sliver.dart';
import 'package:material_ui/material_ui.dart';

import 'test_fonts.dart';

TextStyle get _style =>
    EditorMetrics.textStyle(const Color(0xFF000000), WritingFont.handwritten);

/// Lines of every height a note has: blank, one row, wrapped onto several,
/// and headings in a larger face.
String _note(int count) {
  final random = math.Random(count);
  return [
    for (var i = 0; i < count; i++)
      switch (random.nextInt(6)) {
        0 => '',
        1 => '# Heading $i',
        2 =>
          'Line $i, which wraps onto a second row of the column and then a '
              'third, because it goes on and on with words until it is well past '
              'the width of the note ${'and on ' * random.nextInt(20)}',
        _ => 'Line $i',
      },
  ].join('\n');
}

NoteLayout _layout(NoteLines lines) => NoteLayout(
  lines: lines,
  spanOf: (line) {
    final text = lines[line];
    return (
      span: TextSpan(
        text: text,
        style: text.startsWith('#') ? _style.copyWith(fontSize: 30) : _style,
      ),
      placeholders: const [],
      folded: false,
      row: null,
      inset: 0,
      hang: 0,
      leads: const [],
      pills: const [],
      scrolls: null,
    );
  },
  style: _style,
  strut: EditorMetrics.strut(WritingFont.handwritten),
);

Widget _view(
  NoteLayout layout,
  ScrollController scroll, {
  double height = 600,
  double cacheExtent = 250,
}) => Directionality(
  textDirection: TextDirection.ltr,
  child: Align(
    alignment: Alignment.topLeft,
    child: SizedBox(
      width: PageWidth.standard.column,
      height: height,
      child: CustomScrollView(
        controller: scroll,
        scrollCacheExtent: ScrollCacheExtent.pixels(cacheExtent),
        slivers: [NoteSliver(layout: layout)],
      ),
    ),
  ),
);

/// Every line laid out now, each once: a line's render object is also the
/// render object of the widgets above it in the sliver.
List<RenderNoteLine> _shown(WidgetTester tester) =>
    tester.allRenderObjects.whereType<RenderNoteLine>().toSet().toList();

RenderNoteLine _line(WidgetTester tester, int line) =>
    _shown(tester).singleWhere((shown) => shown.line == line);

double _top(WidgetTester tester, int line) =>
    _line(tester, line).localToGlobal(Offset.zero).dy;

/// The first line whose box reaches below the top of the viewport.
int _firstInView(WidgetTester tester) {
  final shown = _shown(tester)..sort((a, b) => a.line.compareTo(b.line));
  return shown
      .firstWhere(
        (line) => line.localToGlobal(Offset.zero).dy + line.size.height > 0,
      )
      .line;
}

void main() {
  setUpAll(loadTestFonts);

  testWidgets('only the lines in view and in the cache extent are laid out', (
    tester,
  ) async {
    final lines = NoteLines(_note(5000));
    final layout = _layout(lines);
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    await tester.pumpWidget(_view(layout, scroll));

    final shown = _shown(tester).map((line) => line.line).toList()..sort();
    expect(shown.first, 0);
    expect(shown.length, lessThan(60));
    expect(scroll.position.maxScrollExtent, greaterThan(5000 * 29 - 600));

    scroll.jumpTo(scroll.position.maxScrollExtent / 2);
    await tester.pump();
    final middle = _shown(tester).map((line) => line.line).toList()..sort();
    expect(middle.length, lessThan(60));
    expect(middle.first, greaterThan(1000));
    for (final line in _shown(tester)) {
      expect(
        line.size.height,
        layout.paragraphOf(line.line).height,
        reason: 'line ${line.line}',
      );
    }
  });

  testWidgets('measuring the lines above the first in view keeps it where it '
      'is on screen', (tester) async {
    final lines = NoteLines(_note(2000));
    final layout = _layout(lines);
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    await tester.pumpWidget(_view(layout, scroll));
    scroll.jumpTo(30000);
    await tester.pump();

    var corrected = false;
    for (var step = 0; step < 60; step++) {
      final first = _firstInView(tester);
      final top = _top(tester, first);
      final before = scroll.offset;
      scroll.jumpTo(before - 200);
      await tester.pump();
      if ((scroll.offset - (before - 200)).abs() > 0.001) corrected = true;
      expect(
        _top(tester, first),
        moreOrLessEquals(top + 200, epsilon: 0.01),
        reason: 'step $step',
      );
    }
    expect(corrected, isTrue, reason: 'no estimate was wrong');
  });

  testWidgets('an edit above the first line in view keeps it where it is on '
      'screen', (tester) async {
    final lines = NoteLines(_note(2000));
    final layout = _layout(lines);
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    await tester.pumpWidget(_view(layout, scroll));
    scroll.jumpTo(20000);
    await tester.pump();

    final first = _firstInView(tester);
    final text = lines[first];
    final top = _top(tester, first);
    final start = lines.startOf(10);
    final edit = lines.replace(start, start, 'One\n# Two\n\nFour\n');
    expect(edit, (line: 10, removed: 1, inserted: 5));
    layout.edited(edit, const {});
    await tester.pumpWidget(_view(layout, scroll));

    expect(lines[first + 4], text);
    expect(_top(tester, first + 4), moreOrLessEquals(top, epsilon: 0.01));

    final end = lines.endOf(12);
    final removal = lines.replace(lines.startOf(5), end, '');
    layout.edited(removal, const {});
    await tester.pumpWidget(_view(layout, scroll));
    expect(lines[first - 3], text);
    expect(_top(tester, first - 3), moreOrLessEquals(top, epsilon: 0.01));
  });

  testWidgets('an edit to a line in view lays out that line again', (
    tester,
  ) async {
    final lines = NoteLines(_note(200));
    final layout = _layout(lines);
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    await tester.pumpWidget(_view(layout, scroll));

    final edit = lines.replace(
      lines.endOf(3),
      lines.endOf(3),
      ' ${'and more words ' * 30}',
    );
    layout.edited(edit, const {});
    await tester.pumpWidget(_view(layout, scroll));
    final edited = _line(tester, 3);
    expect(edited.paragraph.plainText, lines[3]);
    expect(edited.size.height, greaterThan(3 * 29));
    expect(_top(tester, 4), _top(tester, 3) + edited.size.height);
  });

  testWidgets('jumping to the end lands the last line on the bottom of the '
      'viewport', (tester) async {
    final lines = NoteLines(_note(3000));
    final layout = _layout(lines);
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    await tester.pumpWidget(_view(layout, scroll));

    var notified = 0;
    scroll.addListener(() => notified++);
    layout.jumpToEnd(scroll.position);
    await tester.pump();
    expect(notified, greaterThan(0));
    final last = _line(tester, lines.length - 1);
    expect(
      last.localToGlobal(Offset(0, last.size.height)).dy,
      moreOrLessEquals(600, epsilon: 0.01),
    );
    expect(scroll.offset, moreOrLessEquals(scroll.position.maxScrollExtent));
  });

  for (final (name, platform) in [
    ('on a desktop', TargetPlatform.macOS),
    ('on a phone', TargetPlatform.iOS),
  ]) {
    testWidgets('lines laid out one at a time sit where one paragraph of the '
        'whole note puts them, $name', (tester) async {
      AppPlatform.debugTargetPlatformOverride = platform;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      // The page sets a code block's rows itself, as no one paragraph can, so
      // the block is left to the tests of those rows there.
      final body = '''Groceries and sums
## Monday
- [ ] milk \$2.50
- [x] bread
  1. nested *item* with **bold**
12. a wider number
> quoted `code` and a [link](https://example.com)
### A third-level heading with **bold** in it
###### Small heading
Some **bold**, some *italic*, some ***both*** and some `code`.

price = 4 usd
price * 3 // a comment
☐ a box with https://kapynotes.app/help in it
☑ done
A line long enough to wrap onto a second row of the column and then a third row as well, because it simply keeps going with more and more words, and **bold** words too, until it is well past the width of the note.

total''';
      final engine = CalcEngine();
      final controller = HighlightingController(
        highlighter: Highlighter(engine.registry),
        palette: KapyTheme.lightPalette,
        writingFont: WritingFont.handwritten,
        markdown: true,
        text: body,
      )..spellingSuggestions = const [];
      addTearDown(controller.dispose);
      late BuildContext context;
      await tester.pumpWidget(
        MaterialApp(
          theme: KapyTheme.light(),
          home: Builder(
            builder: (inner) {
              context = inner;
              return const SizedBox();
            },
          ),
        ),
      );
      final strut = EditorMetrics.strut(WritingFont.handwritten);
      final whole = TextPainter(
        text: controller.buildTextSpan(
          context: context,
          style: _style,
          withComposing: false,
        ),
        textDirection: TextDirection.ltr,
        strutStyle: strut,
      )..layout(maxWidth: PageWidth.standard.column);
      addTearDown(whole.dispose);
      final spansIn = controller.spansIn(context, _style);

      final lines = NoteLines(body);
      final layout = NoteLayout(
        lines: lines,
        spanOf: (line) => spansIn(lines.startOf(line), lines.endOf(line)),
        style: _style,
        strut: strut,
      );
      final scroll = ScrollController();
      addTearDown(scroll.dispose);
      await tester.pumpWidget(_view(layout, scroll, cacheExtent: 5000));
      expect(_shown(tester), hasLength(lines.length));

      final rows = whole.computeLineMetrics();
      final heights = layout.heights!;
      var row = 0;
      final off = <String>[];
      for (var line = 0; line < lines.length; line++) {
        final top = heights.topOf(line);
        for (final mine in layout.paragraphOf(line).computeLineMetrics()) {
          final theirs = rows[row++];
          final down = (top + mine.baseline - theirs.baseline).abs();
          final across = lines[line].isEmpty
              ? 0.0
              : math.max(
                  (mine.left - theirs.left).abs(),
                  (mine.width - theirs.width).abs(),
                );
          if (down >= 0.01 || across >= 0.05) {
            off.add(
              'line $line row ${mine.lineNumber}: $down down, $across across',
            );
          }
        }
      }
      expect(off, isEmpty);
      expect(row, rows.length);
      expect(heights.total, moreOrLessEquals(whole.height, epsilon: 0.01));
    });
  }

  group('a row set in for a pill (KAP-907)', () {
    const style = TextStyle(fontFamily: 'FlutterTest', fontSize: 10);
    const lead = 28.0;

    InsetTextPainter painter(String text, List<int> leads, double width) =>
        InsetTextPainter(
          leads: leads,
          lead: lead,
          text: TextSpan(text: text, style: style),
          textDirection: TextDirection.ltr,
        )..layout(maxWidth: width);

    List<Rect> boxes(TextPainter painter, String text) => [
      for (var at = 0; at < text.length; at++)
        for (final box in painter.getBoxesForSelection(
          TextSelection(baseOffset: at, extentOffset: at + 1),
        ))
          box.toRect(),
    ];

    test('a row that starts at a lead is set in by it, and every row wraps '
        'that much shorter', () {
      const text = 'aaaa bbbb cccc dd';
      final set = painter(text, [10], 100);
      addTearDown(set.dispose);
      // 72 wide, less the lead: "aaaa", "bbbb", then "cccc dd" set in.
      final rows = set.computeLineMetrics();
      expect(rows, hasLength(3));
      expect(rows[2].left, lead);
      expect(rows[0].left, 0);
      final caret = set.getOffsetForCaret(
        const TextPosition(offset: 10),
        Rect.zero,
      );
      expect(caret.dx, lead);
      expect(caret.dy, rows[2].baseline - rows[2].ascent);
      final c = set.getBoxesForSelection(
        const TextSelection(baseOffset: 10, extentOffset: 14),
      );
      expect(c.single.left, lead);
      expect(c.single.right, lead + 40);
      // Finding a place on the row set in is the caret's own way back.
      expect(
        set.getPositionForOffset(Offset(lead + 12, caret.dy + 5)).offset,
        11,
      );
      for (final box in boxes(set, text)) {
        expect(box.right, lessThanOrEqualTo(100));
      }
      expect(set.width, 100);
    });

    test('a lead the line starts at sets its first row in', () {
      const text = 'cccc dd ee';
      final set = painter(text, [0], 100);
      addTearDown(set.dispose);
      expect(set.computeLineMetrics().first.left, lead);
      expect(
        set.getOffsetForCaret(const TextPosition(offset: 0), Rect.zero).dx,
        lead,
      );
    });

    test('leads that start no row lay the line out as it is without them', () {
      const text = 'aaaa cccc dd';
      final plain = TextPainter(
        text: const TextSpan(text: text, style: style),
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: 200);
      final set = painter(text, [5], 200);
      addTearDown(plain.dispose);
      addTearDown(set.dispose);
      expect(boxes(set, text), boxes(plain, text));
      expect(set.width, plain.width);
      expect(set.height, plain.height);
      expect(
        set.computeLineMetrics().map((row) => (row.left, row.baseline)),
        plain.computeLineMetrics().map((row) => (row.left, row.baseline)),
      );
    });

    test('where setting a row in moves the lead off the start of its row, '
        'the rows are settled once and stay in the column', () {
      // 100 wide, "aaaaaaa bb" fills the first row and "cccc" starts the
      // next. Set in, the rows are 72 wide: "aaaaaaa", then "bb cccc", where
      // the address no longer starts a row and needs no room.
      const text = 'aaaaaaa bb cccc';
      final set = painter(text, [11], 100);
      addTearDown(set.dispose);
      final rows = set.computeLineMetrics();
      expect(rows, hasLength(2));
      expect(rows.map((row) => row.left), [0, 0]);
      expect(
        set.getOffsetForCaret(const TextPosition(offset: 11), Rect.zero).dx,
        30,
      );
      final before = boxes(set, text);
      for (final box in before) {
        expect(box.right, lessThanOrEqualTo(100));
      }
      // The same again, however often it is laid out.
      set.layout(maxWidth: 100);
      expect(boxes(set, text), before);
      expect(set.width, 100);
    });
  });

  group('a pill cut where its row breaks (KAP-911)', () {
    const style = TextStyle(fontFamily: 'FlutterTest', fontSize: 10);
    const lead = 28.0;
    const cut = 12.0;
    // An address with a place to break after each slash, from 5 to 19.
    const text = 'aaaa bb/bb/bb/bb/bb cc';
    const pill = TextRange(start: 5, end: 19);

    InsetTextPainter painter(
      String text,
      List<TextRange> pills,
      double width, {
      List<int> leads = const [],
    }) => InsetTextPainter(
      leads: leads,
      lead: lead,
      pills: pills,
      cut: cut,
      text: TextSpan(text: text, style: style),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: width);

    /// Where each row starts, by its first character's offset.
    List<int> rowStarts(TextPainter painter, String text) => [
      for (final row in painter.computeLineMetrics())
        painter
            .getPositionForOffset(
              Offset(row.left + 1, row.baseline - row.ascent + 1),
            )
            .offset,
    ];

    test('the row a pill goes on to is set in by the cut, and the row it '
        'leaves ends that far short of the column', () {
      final set = painter(text, [pill], 100);
      addTearDown(set.dispose);
      final rows = set.computeLineMetrics();
      final starts = rowStarts(set, text);
      // 100 wide, a row in the middle of the address would need the room
      // at both its ends, so every row wraps 24 shorter: "aaaa ",
      // "bb/bb/", "bb/bb/" set in, then "bb cc" set in.
      expect(starts, [0, 5, 11, 17]);
      expect(rows.map((row) => row.left), [0, 0, cut, cut]);
      for (final (index, row) in rows.indexed) {
        final ends = index + 1 < starts.length && starts[index + 1] < pill.end;
        expect(
          row.left + row.width + (ends ? cut : 0),
          lessThanOrEqualTo(100),
          reason: 'row $index',
        );
      }
      // The caret before a carried-on row's first letter stands at it.
      expect(
        set.getOffsetForCaret(const TextPosition(offset: 11), Rect.zero).dx,
        cut,
      );
      expect(
        set
            .getBoxesForSelection(
              const TextSelection(baseOffset: 11, extentOffset: 12),
            )
            .single
            .left,
        cut,
      );
      // And a place on the row finds the letter drawn there.
      expect(
        set.getPositionForOffset(Offset(cut + 12, rows[2].baseline)).offset,
        12,
      );
      expect(set.width, 100);
    });

    test('a selection fills the room at each cut beside a selected '
        'character, and not past one it leaves out', () {
      final set = painter(text, [pill], 100);
      addTearDown(set.dispose);
      List<Rect> fills(int from, int to) => [
        for (final box in set.getFillsForSelection(
          TextSelection(baseOffset: from, extentOffset: to),
        ))
          box.toRect(),
      ];
      final whole = fills(pill.start, pill.end);
      expect(whole.map((box) => (box.left, box.right)), [
        (0, 60 + cut),
        (0, cut + 60 + cut),
        (0, cut + 20),
      ]);
      // From the middle of a row to its cut, and from the next row's first
      // letter on.
      expect(fills(8, 11).single.right, 60 + cut);
      expect(fills(11, 13).single.left, 0);
      // Not beside the cut: as the boxes are.
      expect(fills(12, 14).single.left, cut + 10);
      expect(fills(6, 8).single.right, 30);
    });

    test('each run of rows is painted clipped inside a box round the line, '
        'not out to the plane\'s far edges', () {
      final set = painter(text, [pill], 100);
      addTearDown(set.dispose);
      const at = Offset(20, 30);
      final canvas = TestRecordingCanvas();
      set.paint(canvas, at);
      final clips = [
        for (final call in canvas.invocations)
          if (call.invocation.memberName == #clipRect)
            call.invocation.positionalArguments.first as Rect,
      ];
      final paragraphs = canvas.invocations.where(
        (call) => call.invocation.memberName == #drawParagraph,
      );
      // Rows set in by the cut and rows not: two runs, each its own clip.
      expect(clips, hasLength(2));
      expect(paragraphs, hasLength(2));
      final around = (at & set.size).inflate(set.size.longestSide);
      for (final clip in clips) {
        expect(around.expandToInclude(clip), around, reason: '$clip');
      }
      expect(clips.first.bottom, clips.last.top);
    });

    test('a pill that does not break lays the line out as it is', () {
      const short = 'aaaa bb/bb cc';
      final plain = TextPainter(
        text: const TextSpan(text: short, style: style),
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: 100);
      final set = painter(short, [const TextRange(start: 5, end: 10)], 100);
      addTearDown(plain.dispose);
      addTearDown(set.dispose);
      expect(
        set.computeLineMetrics().map((row) => (row.left, row.width)),
        plain.computeLineMetrics().map((row) => (row.left, row.width)),
      );
      expect(set.width, plain.width);
      expect(set.height, plain.height);
    });

    test('a bare address that starts a row and breaks keeps its lead and '
        'the room at its cut, inside the column', () {
      const bare = 'aaaa bb/bb/bb/bb/bb';
      const address = TextRange(start: 5, end: 19);
      final set = painter(bare, [address], 100, leads: [5]);
      addTearDown(set.dispose);
      final rows = set.computeLineMetrics();
      final starts = rowStarts(set, bare);
      // The address starts the second row, set in by its lead, and the
      // rows it goes on to by the cut.
      expect(starts[1], address.start);
      expect(rows.length, greaterThan(2));
      expect(rows[1].left, lead);
      for (final (index, row) in rows.indexed) {
        if (index > 1) expect(row.left, cut, reason: 'row $index');
        final ends = index > 0 && index + 1 < rows.length;
        expect(
          row.left + row.width + (ends ? cut : 0),
          lessThanOrEqualTo(100),
          reason: 'row $index',
        );
      }
      // A selection from its first letter fills the room the row is set in
      // by, back to the column, as it fills the room spaced out before a
      // pill on its row; from its second letter, it does not.
      Rect fill(int from, int to) => set
          .getFillsForSelection(
            TextSelection(baseOffset: from, extentOffset: to),
          )
          .single
          .toRect();
      expect(fill(5, 7).left, 0);
      expect(fill(5, 7).right, lead + 20);
      expect(fill(6, 7).left, lead + 10);
    });

    test('the rows are settled once, however often the line is laid out, '
        'at every width round where the address breaks', () {
      for (var width = 60.0; width <= 240; width += 2.5) {
        final set = painter(text, [pill], width);
        addTearDown(set.dispose);
        final rows = set.computeLineMetrics().map(
          (row) => (row.left, row.width),
        );
        final starts = rowStarts(set, text);
        for (final (index, row) in rows.indexed) {
          // A row the address goes on from ends a cut short of the column.
          final ends =
              index + 1 < starts.length &&
              starts[index + 1] > pill.start &&
              starts[index + 1] < pill.end;
          expect(
            row.$1 + row.$2 + (ends ? cut : 0),
            lessThanOrEqualTo(width + 0.01),
            reason: 'row $index, $width wide',
          );
        }
        for (var again = 0; again < 2; again++) {
          set.layout(maxWidth: width);
          expect(
            set.computeLineMetrics().map((row) => (row.left, row.width)),
            rows,
            reason: '$width wide',
          );
          expect(rowStarts(set, text), starts);
        }
      }
    });
  });
}
