import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/calc/engine.dart';
import 'package:kapy_notes/calc/highlight.dart';
import 'package:kapy_notes/core/appearance.dart';
import 'package:kapy_notes/core/editor_font.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/kapy_peek_day.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/ui/editor/note_editor.dart';
import 'package:kapy_notes/ui/kapy_page_peek.dart';
import 'package:kapy_notes/ui/editor/table_controls.dart';
import 'package:material_ui/material_ui.dart';

import 'support/note_driver.dart';
import 'test_fonts.dart';

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'page-width-test.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;

  @override
  void putNow(String key, Object? value) => data[key] = value;
}

final _now = DateTime(2026, 12, 4, 10, 33);

/// Sanjay's table, 4 Dec: seven columns, one of them long prose.
const _quote =
    'Proposed system\n'
    '\n'
    '| S.No. | Material | Make | Specification | Nos | Units | Warranty |\n'
    '| --- | --- | --- | --- | --- | --- | --- |\n'
    '| 1 | Solar Panel | Reliance | RNE Pro-L 710 Wp HJT bifacial, DCR + '
    'ALMM listed; datasheet, flash-test reports and DCR certificate; serials '
    'on invoice | 7 | Nos. | Product ___ yrs; performance ___ % at 25/30 yrs '
    '(registered in our name) |\n'
    '| 2 | Solar Inverter | Deye | SUN-5K-G06P3-EU-CM2-P1, 5 kW, 3-phase '
    'on-grid; made within last 6 months; BIS licence R-41179760 | 1 | Nos. | '
    '10 yrs, Deye India confirmation for our serial |\n'
    '\n'
    'After the table';

const _small = 'Costs\n\n| Item | Cost |\n| --- | --- |\n| Tea | 4 |\n\nEnd';

late CalcEngine _engine;

Widget _editor(
  String body, {
  PageWidth pageWidth = PageWidth.standard,
  bool phone = false,
  Key? key,
}) => NoteEditor(
  key: key ?? ValueKey('$body $pageWidth'),
  noteId: 'page-width',
  initialBody: body,
  phone: phone,
  engine: _engine,
  highlighter: Highlighter(_engine.registry),
  resultsVisible: true,
  lastUpdatedAt: _now,
  now: () => _now,
  displayTime: (time) => time,
  onDocumentChanged: (_, _, _, _) {},
  onSettingsPressed: () {},
  writingFont: WritingFont.clean,
  pageWidth: pageWidth,
  shortcuts: ShortcutPrefs(_MemoryStore())..load(),
  pagePeekDay: KapyPeekDay.page(_MemoryStore(), today: () => 1),
);

Widget _page(
  String body, {
  double width = 1440,
  PageWidth pageWidth = PageWidth.standard,
  bool phone = false,
}) => MaterialApp(
  theme: KapyTheme.dark(),
  home: Scaffold(
    body: Align(
      alignment: Alignment.topLeft,
      child: SizedBox(
        width: width,
        height: 800,
        child: _editor(body, pageWidth: pageWidth, phone: phone),
      ),
    ),
  ),
);

TableFrame _frame(WidgetTester tester, [int pane = 0]) => tester
    .state<NoteEditorState>(find.byType(NoteEditor).at(pane))
    .debugTableFrames
    .single;

/// Where the note's first line is drawn, which moves if the note scrolls.
Offset _firstLine(WidgetTester tester) {
  final note = NoteDriver(tester);
  return note.toGlobal(note.caretRect(const TextPosition(offset: 0)).topLeft);
}

void main() {
  setUpAll(loadTestFonts);
  setUp(() => _engine = CalcEngine());

  void window(WidgetTester tester, Size size) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }

  /// Desktop for Flutter and for the app both, cleared before the test ends.
  void onDesktop() {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
  }

  void onPhone() {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
  }

  void cleared() {
    debugDefaultTargetPlatformOverride = null;
    AppPlatform.debugTargetPlatformOverride = null;
  }

  group('the page width', () {
    test('is Standard until it is changed, and kept on the device', () {
      final store = _MemoryStore();
      final prefs = LayoutPrefs(store)..load();
      expect(prefs.pageWidth, PageWidth.standard);

      var told = 0;
      prefs
        ..addListener(() => told++)
        ..pageWidth = PageWidth.wide;
      expect(told, 1);
      expect(store.data['pageWidth.v1'], 'wide');
      prefs.pageWidth = PageWidth.wide;
      expect(told, 1, reason: 'the same width again changes nothing');

      expect((LayoutPrefs(store)..load()).pageWidth, PageWidth.wide);
    });

    test('a width this version does not know reads as Standard', () {
      final store = _MemoryStore()..data['pageWidth.v1'] = 'ultra';
      expect((LayoutPrefs(store)..load()).pageWidth, PageWidth.standard);
    });

    test('Full, from a build that offered it, reads as Wide', () {
      final store = _MemoryStore()..data['pageWidth.v1'] = 'full';
      expect((LayoutPrefs(store)..load()).pageWidth, PageWidth.wide);
    });

    test('Standard is a little wider than the old 680px page, and Wide has '
        'no limit', () {
      expect(PageWidth.standard.column, 760);
      expect(PageWidth.wide.column, double.infinity);
      expect(PageWidth.values.map((width) => width.label), [
        'Standard',
        'Wide',
      ]);
    });

    testWidgets('sets the writing column, centred, in a 1440px window', (
      tester,
    ) async {
      onDesktop();
      window(tester, const Size(1440, 800));
      for (final (width, column) in [
        (PageWidth.standard, 760.0),
        (PageWidth.wide, 1440 - EditorMetrics.padding.horizontal),
      ]) {
        await tester.pumpWidget(_page(_small, pageWidth: width));
        await tester.pumpAndSettle();
        final note = NoteDriver(tester);
        expect(note.columnWidth, closeTo(column, 0.5), reason: '$width');
        expect(
          note.toGlobal(Offset.zero).dx,
          closeTo((1440 - column) / 2, 0.5),
          reason: '$width',
        );
      }
      cleared();
    });

    testWidgets('a narrow window gives every width what it has', (
      tester,
    ) async {
      onDesktop();
      window(tester, const Size(700, 800));
      for (final width in PageWidth.values) {
        await tester.pumpWidget(_page(_small, width: 700, pageWidth: width));
        await tester.pumpAndSettle();
        expect(
          NoteDriver(tester).columnWidth,
          closeTo(700 - EditorMetrics.padding.horizontal, 0.5),
          reason: '$width',
        );
      }
      cleared();
    });

    testWidgets("a phone's page is its screen, whatever the width", (
      tester,
    ) async {
      onPhone();
      window(tester, const Size(390, 800));
      final columns = <double>{};
      for (final width in PageWidth.values) {
        await tester.pumpWidget(
          _page(_small, width: 390, pageWidth: width, phone: true),
        );
        await tester.pumpAndSettle();
        columns.add(NoteDriver(tester).columnWidth.roundToDouble());
      }
      expect(columns, hasLength(1));
      expect(
        columns.single,
        closeTo(390 - EditorMetrics.phonePadding.horizontal, 2),
      );
      cleared();
    });
  });

  group('a table', () {
    testWidgets('that fits keeps to the writing column', (tester) async {
      onDesktop();
      window(tester, const Size(1440, 800));
      await tester.pumpWidget(_page(_small));
      await tester.pumpAndSettle();
      final note = NoteDriver(tester);
      final left = note.toGlobal(Offset.zero).dx;
      final frame = _frame(tester);
      expect(frame.view, isNull);
      expect(frame.columnEdges.first, closeTo(left, 0.5));
      expect(frame.columnEdges.last, closeTo(left + note.columnWidth, 0.5));
      cleared();
    });

    testWidgets('that needs more room grows evenly into both margins while '
        'the words stay in the column', (tester) async {
      onDesktop();
      window(tester, const Size(1440, 800));
      await tester.pumpWidget(_page(_quote));
      await tester.pumpAndSettle();
      final note = NoteDriver(tester);
      final left = note.toGlobal(Offset.zero).dx;
      final right = left + note.columnWidth;
      expect(note.columnWidth, closeTo(760, 0.5));

      final grid = _frame(tester).grid;
      expect(grid.width, greaterThan(note.columnWidth + 100));
      expect(left - grid.left, closeTo(grid.right - right, 1));
      expect(grid.left, greaterThanOrEqualTo(EditorMetrics.padding.left - 0.5));
      expect(
        grid.right,
        lessThanOrEqualTo(1440 - EditorMetrics.padding.right + 0.5),
      );
      cleared();
    });

    testWidgets('takes a click in the margin it has grown into', (
      tester,
    ) async {
      onDesktop();
      window(tester, const Size(1440, 800));
      await tester.pumpWidget(_page(_quote));
      await tester.pumpAndSettle();
      final left = NoteDriver(tester).toGlobal(Offset.zero).dx;
      final frame = _frame(tester);
      final x = (frame.columnEdges[0] + frame.columnEdges[1]) / 2;
      expect(x, lessThan(left), reason: 'the first column is in the margin');
      await tester.tapAt(
        Offset(x, (frame.rowEdges[1] + frame.rowEdges[2]) / 2),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      final cell = find.descendant(
        of: find.byKey(const ValueKey('table-cell-editor')),
        matching: find.byType(EditableText),
      );
      expect(tester.widget<EditableText>(cell).controller.text, '1');
      cleared();
    });

    testWidgets('is as wide as it wants at Standard once the window has '
        'room, and fills a Wide page', (tester) async {
      onDesktop();
      window(tester, const Size(1440, 800));
      final widths = <PageWidth, double>{};
      for (final width in PageWidth.values) {
        await tester.pumpWidget(_page(_quote, pageWidth: width));
        await tester.pumpAndSettle();
        widths[width] = _frame(tester).grid.width;
        expect(_frame(tester).view, isNull, reason: '$width');
      }
      expect(widths[PageWidth.standard], greaterThan(960));
      expect(
        widths[PageWidth.wide],
        closeTo(1440 - EditorMetrics.padding.horizontal, 1),
      );
      cleared();
    });

    testWidgets('too wide for the window scrolls sideways in its frame, and '
        'nothing else on the page moves', (tester) async {
      onDesktop();
      window(tester, const Size(480, 800));
      await tester.pumpWidget(_page(_quote, width: 480));
      await tester.pumpAndSettle();
      final before = _frame(tester);
      final view = before.view!;
      expect(view.left, closeTo(EditorMetrics.padding.left, 0.5));
      expect(view.right, closeTo(480 - EditorMetrics.padding.right, 0.5));
      expect(before.columnEdges.last, greaterThan(view.right));
      final firstLine = _firstLine(tester);

      final over = Offset(
        (view.left + view.right) / 2,
        (before.rowEdges[1] + before.rowEdges[2]) / 2,
      );
      final mouse = TestPointer(1, PointerDeviceKind.mouse);
      await tester.sendEventToBinding(mouse.hover(over));
      await tester.sendEventToBinding(mouse.scroll(const Offset(80, 0)));
      await tester.pumpAndSettle();
      final scrolled = _frame(tester);
      expect(
        scrolled.columnEdges.first,
        closeTo(before.columnEdges.first - 80, 0.5),
      );
      expect(scrolled.view, view, reason: 'the frame stays where it was');
      expect(_firstLine(tester), firstLine, reason: 'the note did not scroll');

      // Shift turns an upright wheel sideways.
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendEventToBinding(mouse.scroll(const Offset(0, 40)));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pumpAndSettle();
      expect(
        _frame(tester).columnEdges.first,
        closeTo(before.columnEdges.first - 120, 0.5),
      );
      expect(_firstLine(tester), firstLine);

      // It stops at the grid's end, with its last column ending at the frame's.
      await tester.sendEventToBinding(mouse.scroll(const Offset(5000, 0)));
      await tester.pumpAndSettle();
      expect(_frame(tester).columnEdges.last, closeTo(view.right, 0.5));
      cleared();
    });

    testWidgets('a column scrolled out of the frame has no grip and takes no '
        'click', (tester) async {
      onDesktop();
      window(tester, const Size(480, 800));
      await tester.pumpWidget(_page(_quote, width: 480));
      await tester.pumpAndSettle();
      final frame = _frame(tester);
      final view = frame.view!;
      final last = frame.columns - 1;
      expect(frame.columnEdges[last], greaterThan(view.right));
      expect(frame.columnAt(view.right + 2), isNull);
      expect(frame.band(TableAxis.column, last).width, 0);
      expect(frame.grid.right, closeTo(view.right, 0.5));
      cleared();
    });

    testWidgets('a wheel turned upright over a scrolling table still scrolls '
        'the note', (tester) async {
      onDesktop();
      window(tester, const Size(480, 300));
      await tester.pumpWidget(_page(_quote, width: 480));
      await tester.pumpAndSettle();
      final before = _frame(tester);
      final view = before.view!;
      // Inside the 300px window: the first body row starts above its foot.
      final over = Offset(
        (view.left + view.right) / 2,
        before.rowEdges[1] + 10,
      );
      final firstLine = _firstLine(tester);
      final mouse = TestPointer(1, PointerDeviceKind.mouse);
      await tester.sendEventToBinding(mouse.hover(over));
      await tester.sendEventToBinding(mouse.scroll(const Offset(0, 60)));
      await tester.pumpAndSettle();
      expect(_firstLine(tester).dy, lessThan(firstLine.dy));
      expect(
        _frame(tester).columnEdges.first,
        closeTo(before.columnEdges.first, 0.5),
      );
      cleared();
    });

    testWidgets('on a phone, a finger scrolls a wide table sideways', (
      tester,
    ) async {
      AppPlatform.debugTargetPlatformOverride = defaultTargetPlatform;
      window(tester, const Size(390, 800));
      await tester.pumpWidget(_page(_quote, width: 390, phone: true));
      await tester.pumpAndSettle();
      final before = _frame(tester);
      final view = before.view!;
      expect(
        view.right - view.left,
        closeTo(NoteDriver(tester).columnWidth, 1),
      );
      final firstLine = _firstLine(tester);

      // A finger moves a few pixels at a time, as a phone reports it.
      await tester.timedDragFrom(
        Offset(view.right - 20, (before.rowEdges[1] + before.rowEdges[2]) / 2),
        const Offset(-150, 0),
        const Duration(milliseconds: 300),
      );
      await tester.pumpAndSettle();
      expect(
        _frame(tester).columnEdges.first,
        lessThan(before.columnEdges.first - 100),
      );
      expect(_firstLine(tester), firstLine);
      AppPlatform.debugTargetPlatformOverride = null;
    }, variant: TargetPlatformVariant.mobile());

    testWidgets('typing in a cell keeps it in sight on a phone', (
      tester,
    ) async {
      onPhone();
      window(tester, const Size(390, 800));
      await tester.pumpWidget(_page(_quote, width: 390, phone: true));
      await tester.pumpAndSettle();
      final start = _frame(tester);
      final view = start.view!;
      final y = (start.rowEdges[1] + start.rowEdges[2]) / 2;
      await tester.dragFrom(Offset(view.right - 20, y), const Offset(-2000, 0));
      await tester.pumpAndSettle();
      final last = _frame(tester).columns - 1;
      expect(_frame(tester).columnEdges.last, closeTo(view.right, 0.5));

      final frame = _frame(tester);
      await tester.tapAt(
        Offset((frame.columnEdges[last] + frame.columnEdges[last + 1]) / 2, y),
      );
      await tester.pumpAndSettle();
      final cell = find.descendant(
        of: find.byKey(const ValueKey('table-cell-editor')),
        matching: find.byType(EditableText),
      );
      expect(cell, findsOneWidget);
      await tester.enterText(
        cell,
        'Twenty-five years on the panels, ten on the inverter, and a '
        'performance guarantee in our own name',
      );
      await tester.pumpAndSettle();
      final typed = _frame(tester);
      expect(typed.columnEdges[last], greaterThanOrEqualTo(view.left - 0.5));
      expect(typed.columnEdges[last + 1], lessThanOrEqualTo(view.right + 0.5));
      expect(
        tester.getRect(cell).left,
        greaterThanOrEqualTo(view.left - 0.5),
        reason: 'the cell being typed in is on screen',
      );

      // Dragged back, the table goes all the way to its start with the cell
      // still open, so every column can be reached while one is typed in.
      await tester.dragFrom(
        Offset(view.left + 20, typed.rowEdges[0] + 4),
        const Offset(2000, 0),
      );
      await tester.pumpAndSettle();
      final dragged = _frame(tester);
      expect(dragged.columnEdges.first, closeTo(view.left, 0.5));
      expect(dragged.columnEdges[last], greaterThan(view.right));
      expect(cell, findsOneWidget);
      cleared();
    });

    testWidgets('in a quote or a list breaks out the same way', (tester) async {
      onDesktop();
      window(tester, const Size(1440, 800));
      final rows = _quote.split('\n').where((line) => line.startsWith('|'));
      for (final body in [
        ['Quoted', '', ...rows.map((row) => '> $row'), '', 'End'].join('\n'),
        [
          'Listed',
          '',
          '- item',
          '',
          ...rows.map((row) => '  $row'),
          '',
          'End',
        ].join('\n'),
      ]) {
        await tester.pumpWidget(_page(body));
        await tester.pumpAndSettle();
        final note = NoteDriver(tester);
        final left = note.toGlobal(Offset.zero).dx;
        final grid = _frame(tester).grid;
        expect(grid.left, lessThan(left - 20), reason: body);
        expect(
          grid.right,
          greaterThan(left + note.columnWidth + 20),
          reason: body,
        );
      }
      cleared();
    });

    testWidgets('in Split view each pane keeps its own page and reach', (
      tester,
    ) async {
      onDesktop();
      window(tester, const Size(1860, 800));
      await tester.pumpWidget(
        MaterialApp(
          theme: KapyTheme.dark(),
          home: Scaffold(
            body: Row(
              children: [
                SizedBox(
                  width: 1300,
                  child: _editor(_quote, key: const ValueKey('wide-pane')),
                ),
                SizedBox(
                  width: 560,
                  child: _editor(_quote, key: const ValueKey('narrow-pane')),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final wide = _frame(tester, 0);
      final narrow = _frame(tester, 1);
      expect(wide.view, isNull);
      expect(wide.grid.left, greaterThanOrEqualTo(EditorMetrics.padding.left));
      expect(
        wide.grid.right,
        lessThanOrEqualTo(1300 - EditorMetrics.padding.right + 0.5),
      );
      expect(narrow.view, isNotNull);
      expect(
        narrow.view!.left,
        closeTo(1300 + EditorMetrics.padding.left, 0.5),
      );
      expect(
        narrow.view!.right,
        closeTo(1860 - EditorMetrics.padding.right, 0.5),
      );
      cleared();
    });
  });

  group('Kapy at the page corner', () {
    Future<Rect?> idle(WidgetTester tester) async {
      for (var i = 0; i < 125; i++) {
        await tester.pump(const Duration(milliseconds: 500));
      }
      await tester.pump(KapyPagePeek.slide + const Duration(milliseconds: 50));
      final kapy = find.byKey(KapyPagePeek.imageKey);
      return kapy.evaluate().isEmpty ? null : tester.getRect(kapy);
    }

    testWidgets('waits while a table that grew into the margin covers its '
        'corner', (tester) async {
      onDesktop();
      window(tester, const Size(1100, 800));
      final below = 'Notes\n${'Line\n' * 20}$_quote';
      await tester.pumpWidget(_page(below, width: 1100));
      await tester.pumpAndSettle();
      final grid = _frame(tester).grid;
      final spot = Rect.fromLTRB(
        1106 - KapyPagePeek.width,
        800 - KapyPagePeek.height,
        1106,
        800,
      );
      expect(grid.overlaps(spot), isTrue, reason: '$grid');
      expect(await idle(tester), isNull);
      cleared();
    });

    testWidgets('peeks beside a table that leaves its corner free', (
      tester,
    ) async {
      onDesktop();
      window(tester, const Size(1100, 800));
      await tester.pumpWidget(_page(_quote, width: 1100));
      await tester.pumpAndSettle();
      expect(await idle(tester), isNotNull);
      cleared();
    });
  });
}
