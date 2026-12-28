import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/calc/engine.dart';
import 'package:kapy_notes/calc/highlight.dart';
import 'package:kapy_notes/core/editor_font.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/appearance.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/kapy_peek_day.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/note_format.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/ui/compact_icon_button.dart';
import 'package:kapy_notes/ui/editor/note_editor.dart';
import 'package:kapy_notes/ui/kapy_page_peek.dart';
import 'package:kapy_notes/ui/editor/note_field.dart';
import 'package:kapy_notes/ui/editor/note_footer.dart';
import 'package:kapy_notes/ui/editor/note_header.dart';
import 'package:material_ui/material_ui.dart';

import 'support/note_driver.dart';
import 'test_fonts.dart';

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'editor-page-test.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;
}

final _now = DateTime(2026, 9, 1, 15, 38);

/// The note the page was drawn around in Paper, cut down.
const _body =
    'SnowSEO Issues\n'
    '☐ Automate Backlink Outreach\n'
    '☑ Update pricing and plans\n'
    '☐ add a report link: https://app.openseo.so/s/abc\n'
    'Tool costs per month\n'
    'ahrefs = 129 usd\n'
    'total';

late CalcEngine _engine;

Widget _page(
  String body, {
  double width = 1200,
  List<NoteFormatRange> formats = const [],
  bool readOnly = false,
  VoidCallback? onRecordVoice,
  ValueChanged<List<NoteFormatRange>>? onFormats,
  ValueChanged<String>? onBody,
  WritingFont writingFont = WritingFont.mixed,
  bool phone = false,
  bool markdown = false,
}) => MaterialApp(
  theme: KapyTheme.dark(),
  home: Scaffold(
    body: Align(
      alignment: Alignment.topLeft,
      child: SizedBox(
        width: width,
        height: 800,
        child: NoteEditor(
          key: ValueKey(body),
          noteId: 'page',
          initialBody: body,
          phone: phone,
          initialFormats: formats,
          engine: _engine,
          highlighter: Highlighter(_engine.registry),
          resultsVisible: true,
          readOnly: readOnly,
          lastUpdatedAt: _now,
          now: () => _now,
          displayTime: (time) => time,
          onDocumentChanged: (body, formats, attachments, _) {
            onBody?.call(body);
            onFormats?.call(formats);
          },
          onSettingsPressed: () {},
          onRecordVoice: onRecordVoice,
          writingFont: writingFont,
          markdownEnabled: markdown,
          shortcuts: ShortcutPrefs(_MemoryStore())..load(),
          pagePeekDay: KapyPeekDay.page(_MemoryStore(), today: () => 1),
        ),
      ),
    ),
  ),
);

NoteDriver _editable(WidgetTester tester) => NoteDriver(tester);

/// Where line [line] of the note starts and the next one does, in the
/// field's own coordinates, as the editor measured them for what it draws
/// behind the text.
(double, double) _rows(WidgetTester tester, int line) {
  final note = NoteDriver(tester);
  final lines = note.state.lines;
  double top(int line) =>
      note.caretRect(TextPosition(offset: lines.startOf(line))).top;
  return (top(line), top(line + 1));
}

InlineSpan _spanAt(WidgetTester tester, int offset) {
  final field = tester.widget<NoteField>(noteField);
  final span = field.controller.buildTextSpan(
    context: tester.element(noteField),
    style: field.style,
    withComposing: false,
  );
  return span.getSpanForPosition(TextPosition(offset: offset))!;
}

void main() {
  setUpAll(loadTestFonts);
  setUp(() => _engine = CalcEngine());

  /// Room for the 1200px editor and the 800px page under it.
  void window(WidgetTester tester) {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }

  testWidgets('the title is set in Shantell at 28 with the meta row under '
      'it', (tester) async {
    window(tester);
    await tester.pumpWidget(_page(_body));
    await tester.pumpAndSettle();

    final title = (_spanAt(tester, 2) as TextSpan).style!;
    expect(title.fontFamily, 'Shantell Sans');
    expect(title.fontSize, 28);
    expect(title.fontWeight, EditorMetrics.titleWeight);
    final (firstLine, secondLine) = _rows(tester, 1);
    expect(secondLine - firstLine, moreOrLessEquals(EditorMetrics.lineHeight));
    expect(find.text('Tue 1 Sep · 15:38'), findsOneWidget);
    expect(find.text('1 of 3 done'), findsOneWidget);
    final semantics = tester.ensureSemantics();
    await tester.pump();
    expect(find.bySemanticsLabel('1 of 3 done'), findsOneWidget);
    semantics.dispose();
    // The meta row stands in the room under the title, and the body starts
    // below it. Line positions are where a caret's top goes, a few pixels
    // into the row.
    final meta = tester.getRect(find.byType(NoteMetaRow));
    final field = _editable(tester).toGlobal(Offset.zero);
    expect(
      meta.top - field.dy,
      closeTo(EditorMetrics.titleRow + EditorMetrics.metaGap, 0.5),
    );
    final roomBelow = firstLine - (meta.bottom - field.dy);
    expect(roomBelow, greaterThanOrEqualTo(EditorMetrics.metaBottom));
    expect(roomBelow, lessThan(EditorMetrics.metaBottom + 10));
  });

  testWidgets('at twice the text size the meta row grows with its words '
      'rather than cutting them in half', (tester) async {
    window(tester);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(_page(_body));
    await tester.pumpAndSettle();

    final meta = tester.getRect(find.byType(NoteMetaRow));
    final date = tester.getRect(find.text('Tue 1 Sep · 15:38'));
    expect(meta.height, greaterThanOrEqualTo(EditorMetrics.metaRow * 2 - 0.5));
    expect(date.top, greaterThanOrEqualTo(meta.top - 0.5));
    expect(date.bottom, lessThanOrEqualTo(meta.bottom + 0.5));
    expect(tester.takeException(), isNull);
  });

  group('a long first line (KAP-746)', () {
    const pasted =
        'This is a very long single line that somebody pasted into a brand '
        'new note from a web page and it keeps going well past where any '
        'title would stop';
    final cut = Note.titleCut(pasted);

    testWidgets('is set at the title size only as far as a title holds, '
        'and the meta row stays under all of it', (tester) async {
      window(tester);
      await tester.pumpWidget(_page('$pasted\nThe writing'));
      await tester.pumpAndSettle();

      final title = (_spanAt(tester, 2) as TextSpan).style!;
      final rest = (_spanAt(tester, cut + 2) as TextSpan).style!;
      final writing = (_spanAt(tester, pasted.length + 3) as TextSpan).style!;
      expect(title.fontSize, 28);
      expect(rest.fontSize, writing.fontSize);
      expect(rest.fontSize, lessThan(28));
      expect(pasted.substring(0, cut).trimRight(), endsWith('into a'));

      final editable = _editable(tester);
      final origin = editable.toGlobal(Offset.zero);
      final last = editable.caretRect(TextPosition(offset: pasted.length));
      final meta = tester.getRect(find.byType(NoteMetaRow));
      expect(meta.top, greaterThanOrEqualTo(origin.dy + last.bottom - 0.5));
      final below = editable.caretRect(TextPosition(offset: pasted.length + 1));
      expect(origin.dy + below.top, greaterThanOrEqualTo(meta.bottom));
    });

    testWidgets('a heading counts its title past its # marks, as the list '
        'does', (tester) async {
      window(tester);
      await tester.pumpWidget(_page('# $pasted\nThe writing'));
      await tester.pumpAndSettle();

      final a = 2 + pasted.indexOf('into a') + 5;
      final title = (_spanAt(tester, a) as TextSpan).style!;
      final rest = (_spanAt(tester, 2 + cut + 1) as TextSpan).style!;
      expect(title.fontSize, 28);
      expect(rest.fontSize, lessThan(28));
    });

    testWidgets('a word typed across the limit keeps the size it started '
        'in, and the next one starts at the writing size', (tester) async {
      window(tester);
      await tester.pumpWidget(_page('Short\nThe writing'));
      await tester.pumpAndSettle();
      final controller = tester.widget<NoteField>(noteField).controller;
      final typing = '${'word ' * 11}crossing the limit';
      final crossing = typing.indexOf('crossing');
      expect(crossing, lessThan(Note.titleLimit));
      expect(crossing + 'crossing'.length, greaterThan(Note.titleLimit));

      for (var typed = crossing + 1; typed <= crossing + 9; typed++) {
        final line = typing.substring(0, typed);
        controller.value = TextEditingValue(
          text: '$line\nThe writing',
          selection: TextSelection.collapsed(offset: typed),
        );
        await tester.pump();
        expect(
          (_spanAt(tester, crossing) as TextSpan).style!.fontSize,
          28,
          reason: '"$line" keeps "crossing" at the title size',
        );
      }
      final next = crossing + 'crossing '.length;
      controller.value = TextEditingValue(
        text: '${typing.substring(0, next + 1)}\nThe writing',
        selection: TextSelection.collapsed(offset: next + 1),
      );
      await tester.pump();
      expect((_spanAt(tester, next) as TextSpan).style!.fontSize, lessThan(28));
    });
  });

  testWidgets('an empty line under the title has a row of its own, below '
      'the meta row', (tester) async {
    window(tester);
    // A title and Enter, and a title with a blank line before the writing.
    for (final body in ['Weekend\n', 'Weekend\n\nBody']) {
      await tester.pumpWidget(_page(body));
      await tester.pumpAndSettle();
      final editable = _editable(tester);
      final origin = editable.toGlobal(Offset.zero);
      final end = editable.caretRect(const TextPosition(offset: 7));
      final under = editable.caretRect(const TextPosition(offset: 8));
      final meta = tester.getRect(find.byType(NoteMetaRow));

      expect(end.left, greaterThan(100), reason: body);
      expect(under.left, lessThan(2), reason: body);
      expect(origin.dy + under.top, greaterThanOrEqualTo(meta.bottom));
      // What the field draws reads as the note, letter and break included.
      expect(editable.span.toPlainText(), body);

      // A click past the end of the title puts the caret at its end.
      await tester.tapAt(origin + Offset(end.left + 120, end.center.dy));
      await tester.pumpAndSettle();
      expect(
        tester.widget<NoteField>(noteField).controller.selection.baseOffset,
        7,
      );
    }
  });

  testWidgets(
    'the writing is a Standard-width column of the interface face at weight '
    '400',
    (tester) async {
      window(tester);
      await tester.pumpWidget(_page(_body));
      await tester.pumpAndSettle();

      final body =
          (_spanAt(tester, _body.indexOf('ahrefs')) as TextSpan).style!;
      expect(body.fontFamily, AppFonts.ui);
      expect(body.fontSize, 15);
      expect(body.fontWeight, FontWeight.w400);
      final field = _editable(tester);
      expect(field.columnWidth, closeTo(PageWidth.standard.column, 0.5));
      expect(
        field.toGlobal(Offset.zero).dx,
        closeTo((1200 - PageWidth.standard.column) / 2, 2),
      );

      await tester.pumpWidget(_page(_body, width: 500));
      await tester.pumpAndSettle();
      expect(
        _editable(tester).toGlobal(Offset.zero).dx,
        EditorMetrics.padding.left,
      );
    },
  );

  testWidgets('a heading is Shantell at 22 with room above it', (tester) async {
    window(tester);
    final start = _body.indexOf('Tool costs');
    await tester.pumpWidget(
      _page(
        _body,
        formats: [
          NoteFormatRange(
            start: start,
            end: start + 'Tool costs per month'.length,
            format: NoteFormat.heading,
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();

    final heading = (_spanAt(tester, start + 1) as TextSpan).style!;
    expect(heading.fontFamily, 'Shantell Sans');
    expect(heading.fontSize, EditorMetrics.headingFontSize(1));
    // Lines 3 and 5 are both plain rows, so their caret tops sit alike and
    // the distance between them is the two rows between.
    final (above, headingCaret) = _rows(tester, 3);
    final (bottom, _) = _rows(tester, 5);
    expect(
      bottom - above,
      closeTo(EditorMetrics.lineHeight + EditorMetrics.headingRow(1), 1),
    );
    // The room is above the words: a plain row's caret starts at its top,
    // and the heading's well below the top of its row.
    expect(
      headingCaret - (above + EditorMetrics.lineHeight),
      greaterThan(EditorMetrics.headingRow(1) / 4),
    );
  });

  testWidgets('a checkbox is drawn as a box in its own room and still ticks', (
    tester,
  ) async {
    window(tester);
    String? body;
    await tester.pumpWidget(_page(_body, onBody: (value) => body = value));
    await tester.pumpAndSettle();

    final box = (_spanAt(tester, _body.indexOf('☐')) as TextSpan).style!;
    expect(box.color!.a, 0, reason: 'the glyph gives way to the drawn box');
    final words = _editable(tester)
        .boxesFor(
          TextSelection(
            baseOffset: _body.indexOf('Automate'),
            extentOffset: _body.indexOf('Automate') + 1,
          ),
        )
        .first;
    expect(words.left, closeTo(27, 1));

    final field = _editable(tester);
    final glyph = field
        .boxesFor(
          TextSelection(
            baseOffset: _body.indexOf('☐'),
            extentOffset: _body.indexOf('☐') + 1,
          ),
        )
        .first;
    await tester.tapAt(field.toGlobal(glyph.toRect().center));
    await tester.pumpAndSettle();
    expect(body, startsWith('SnowSEO Issues\n☑ Automate'));
  });

  testWidgets('a web address is set as a Geist chip', (tester) async {
    window(tester);
    await tester.pumpWidget(_page(_body));
    await tester.pumpAndSettle();

    final link = (_spanAt(tester, _body.indexOf('openseo')) as TextSpan).style!;
    expect(link.fontFamily, AppFonts.ui);
    expect(link.fontSize, 15 * 12.5 / 16);
  });

  testWidgets('scrolled, the "+" stays on the caret\'s line', (tester) async {
    window(tester);
    final long = '$_body\n${List.filled(40, 'more').join('\n')}\n';
    await tester.pumpWidget(_page(long));
    await tester.pumpAndSettle();

    await tester.showNoteKeyboard();
    final field = tester.widget<NoteField>(noteField);
    field.controller.selection = TextSelection.collapsed(offset: long.length);
    await tester.pumpAndSettle();
    final scroll = tester.state<ScrollableState>(find.byType(Scrollable).first);
    expect(scroll.position.pixels, greaterThan(0));

    final editable = _editable(tester);
    final caret = editable.toGlobal(
      editable.caretRect(TextPosition(offset: long.length)).center,
    );
    expect(
      tester.getRect(find.byKey(const ValueKey('line-commands'))).center.dy,
      closeTo(caret.dy, 2),
    );
  });

  testWidgets('in a narrow pane the "+" sits in the margin, not on the '
      'divider', (tester) async {
    tester.view.physicalSize = const Size(500, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final empty = _body.length + 1;
    await tester.pumpWidget(_page('$_body\n\n', width: 500));
    await tester.pumpAndSettle();
    await tester.showNoteKeyboard();
    final field = tester.widget<NoteField>(noteField);
    field.controller.selection = TextSelection.collapsed(offset: empty);
    await tester.pumpAndSettle();

    final plus = tester.getRect(find.byKey(const ValueKey('line-commands')));
    final editable = _editable(tester);
    final text = editable.toGlobal(
      editable.caretRect(TextPosition(offset: empty)).center,
    );
    expect(plus.left, greaterThanOrEqualTo(0));
    expect(plus.center.dx, closeTo(text.dx / 2, 2));
  });

  testWidgets('no bar: an empty line has the "+", which opens Commands, and '
      'no "Type / for commands" hint', (tester) async {
    window(tester);
    String? body;
    final empty = _body.length + 1;
    await tester.pumpWidget(
      _page('$_body\n\n', onBody: (value) => body = value),
    );
    await tester.pumpAndSettle();
    expect(find.byType(NoteFooter), findsNothing);

    await tester.showNoteKeyboard();
    final field = tester.widget<NoteField>(noteField);
    field.controller.selection = TextSelection.collapsed(offset: empty);
    await tester.pumpAndSettle();
    final plus = find.byKey(const ValueKey('line-commands'));
    expect(plus, findsOneWidget);
    expect(find.text('Type / for commands'), findsNothing);
    // In the margin, level with the caret's empty line.
    final editable = _editable(tester);
    final line = editable.toGlobal(
      editable.caretRect(TextPosition(offset: empty)).center,
    );
    expect(tester.getRect(plus).right, lessThan(line.dx));
    expect(tester.getRect(plus).center.dy, closeTo(line.dy, 2));
    expect(tester.widget<CompactIconButton>(plus).selected, isFalse);

    // A line with words has neither.
    field.controller.selection = const TextSelection.collapsed(offset: 3);
    await tester.pumpAndSettle();
    expect(plus, findsNothing);

    // The pointer over an empty line brings the "+", lit.
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: line + const Offset(80, 0));
    addTearDown(mouse.removePointer);
    await mouse.moveBy(const Offset(1, 0));
    await tester.pumpAndSettle();
    expect(plus, findsOneWidget);
    expect(find.text('Type / for commands'), findsNothing);
    expect(tester.widget<CompactIconButton>(plus).selected, isTrue);

    // Pressed as a screen reader would, it opens Commands with a search of
    // its own, since the caret stays on the line.
    final semantics = tester.ensureSemantics();
    tester.semantics.tap(find.semantics.byLabel('Commands'));
    await tester.pumpAndSettle();
    semantics.dispose();
    expect(find.byKey(const ValueKey('slash-command-menu')), findsOneWidget);
    expect(field.focusNode.hasFocus, isFalse, reason: 'the search has it');
    await tester.enterText(
      find.byKey(const ValueKey('slash-command-search')),
      'todo',
    );
    await tester.pump();
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('slash-command-checklist')),
        matching: find.text('todo'),
      ),
      findsOneWidget,
      reason: 'the alias it was found by',
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('slash-command-menu')), findsNothing);
    expect(body, endsWith('\n☐ \n'));
    expect(field.focusNode.hasFocus, isTrue, reason: 'back in the note');

    // Esc closes the menu and gives the keyboard back to the note too.
    field.controller.selection = TextSelection.collapsed(
      offset: field.controller.text.length,
    );
    await tester.pumpAndSettle();
    await tester.tap(plus);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('slash-command-search')), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('slash-command-menu')), findsNothing);
    expect(field.focusNode.hasFocus, isTrue);
  });

  testWidgets('a read-only note has no "+" and says why in its meta row', (
    tester,
  ) async {
    window(tester);
    await tester.pumpWidget(_page(_body, readOnly: true));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('line-commands')), findsNothing);
    expect(find.byKey(const ValueKey('view-only-status')), findsOneWidget);
  });

  testWidgets(
    'Kapy peeks from the page corner once idle, clipped by its edge',
    (tester) async {
      window(tester);
      await tester.pumpWidget(_page(_body));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('page-kapy')), findsNothing);

      await tester.pump(KapyPagePeek.idleBeforePeek);
      await tester.pump();
      await tester.pump(KapyPagePeek.slide + const Duration(milliseconds: 50));
      final kapy = tester.getRect(find.byKey(const ValueKey('page-kapy')));
      expect(kapy.size, const Size(60, 113));
      expect(kapy.right, 1206);
      expect(kapy.bottom, 800);
    },
  );

  testWidgets('a phone has the page with its meta row and no footer', (
    tester,
  ) async {
    window(tester);
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    await tester.pumpWidget(_page(_body, width: 390, phone: true));
    await tester.pumpAndSettle();

    expect(find.byType(NoteFooter), findsNothing);
    // One line under the title on a phone, the tags after the facts (M07),
    // inside the room the page keeps for it to wrap into.
    expect(
      tester.getSize(find.byType(NoteMetaRow)).height,
      lessThanOrEqualTo(EditorMetrics.metaRow),
    );
    // The facts and the tags sit between the title and the writing, over
    // neither.
    final field = _editable(tester);
    final meta = tester.getRect(find.byType(NoteMetaRow));
    final title = field.caretRect(const TextPosition(offset: 1));
    final first = field.caretRect(TextPosition(offset: _body.indexOf('☐')));
    expect(meta.top, greaterThanOrEqualTo(field.toGlobal(title.bottomLeft).dy));
    expect(meta.bottom, lessThanOrEqualTo(field.toGlobal(first.topLeft).dy));
    // One line's room, as M07 and M08 draw it: the gap under the row and the
    // first line's leading, with no second row kept under it (KAPY-35).
    expect(field.toGlobal(first.topLeft).dy - meta.bottom, lessThan(40));
  });

  testWidgets('a note that opens with a table keeps its meta row above the '
      'grid, on the page, a tablet and a phone (KAP-734)', (tester) async {
    window(tester);
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    const body = '| Day | Place |\n| --- | --- |\n| Mon | Lisbon |\n\nTrain';
    for (final (name, platform, width, phone) in [
      ('page', TargetPlatform.macOS, 1200.0, false),
      ('tablet', TargetPlatform.iOS, 744.0, false),
      ('phone', TargetPlatform.iOS, 390.0, true),
      ('Android phone', TargetPlatform.android, 390.0, true),
    ]) {
      AppPlatform.debugTargetPlatformOverride = platform;
      await tester.pumpWidget(_page(body, width: width, phone: phone));
      await tester.pumpAndSettle();

      final field = _editable(tester);
      final meta = tester.getRect(find.byType(NoteMetaRow));
      final grid = field.toGlobal(
        field.caretRect(const TextPosition(offset: 0)).topLeft,
      );
      expect(meta.top, greaterThanOrEqualTo(0), reason: name);
      expect(meta.bottom, lessThanOrEqualTo(grid.dy), reason: name);
      expect(meta.left, moreOrLessEquals(grid.dx, epsilon: 1), reason: name);
    }
  });

  testWidgets('a note that opens with a code block keeps its meta row above '
      'the panel, in every window, at every text size (KAP-1042)', (
    tester,
  ) async {
    window(tester);
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    const body = '```\n- [ ] Book tickets\n- [ ] Pack bags\n```\nUnder it';
    for (final (name, platform, width, phone) in [
      ('page at 1100', TargetPlatform.macOS, 1100.0, false),
      ('page at 600', TargetPlatform.windows, 600.0, false),
      ('page at 400', TargetPlatform.linux, 400.0, false),
      ('tablet', TargetPlatform.iOS, 744.0, false),
      ('phone', TargetPlatform.iOS, 390.0, true),
      ('Android phone', TargetPlatform.android, 390.0, true),
    ]) {
      for (final scale in [1.0, 1.3, 2.0]) {
        final reason = '$name at ${(scale * 100).round()}%';
        AppPlatform.debugTargetPlatformOverride = platform;
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        await tester.pumpWidget(
          _page(body, width: width, phone: phone, markdown: true),
        );
        await tester.pumpAndSettle();

        final field = _editable(tester);
        final meta = tester.getRect(find.byType(NoteMetaRow));
        final panel = tester.getRect(
          find
              .ancestor(
                of: find.text('Copy'),
                matching: find.byType(Positioned),
              )
              .first,
        );
        final top = field.toGlobal(Offset.zero);
        expect(meta.top, greaterThanOrEqualTo(0), reason: reason);
        expect(meta.bottom, lessThan(panel.top), reason: reason);
        expect(meta.left, moreOrLessEquals(top.dx, epsilon: 1), reason: reason);
        expect(meta.right, lessThanOrEqualTo(width), reason: reason);
        expect(tester.takeException(), isNull, reason: reason);
      }
    }
  });

  testWidgets('a tablet keeps the tags on a line of their own', (tester) async {
    window(tester);
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    await tester.pumpWidget(_page(_body, width: 744));
    await tester.pumpAndSettle();

    // Taller than a window's row: the tags under the facts are 44 pt
    // targets on a touch screen, so the row grows with them (KAP-115).
    expect(
      tester.getSize(find.byType(NoteMetaRow)).height,
      greaterThanOrEqualTo(EditorMetrics.metaRow),
    );
    final field = _editable(tester);
    final meta = tester.getRect(find.byType(NoteMetaRow));
    final first = field.caretRect(TextPosition(offset: _body.indexOf('☐')));
    expect(meta.bottom, lessThanOrEqualTo(field.toGlobal(first.topLeft).dy));
  });

  group('the date line', () {
    Future<void> pumpLine(WidgetTester tester, TargetPlatform platform) async {
      AppPlatform.debugTargetPlatformOverride = platform;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      await tester.pumpWidget(
        MaterialApp(
          theme: KapyTheme.dark(),
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: NoteMetaRow(
                edited: DateTime(2026, 11, 19, 8, 55),
                today: DateTime(2026, 11, 19),
                tasks: 1,
                tags: const Text('Work'),
              ),
            ),
          ),
        ),
      );
    }

    List<Text> dots(WidgetTester tester) =>
        tester.widgetList<Text>(find.text('·')).toList();

    testWidgets('a phone keeps its dots in the divider colour, 10 clear', (
      tester,
    ) async {
      await pumpLine(tester, TargetPlatform.iOS);
      final palette = KapyTheme.darkPalette;
      expect(find.text('Edited today, 8:55'), findsOneWidget);
      for (final dot in dots(tester)) {
        expect(dot.style!.color, palette.textDivider);
      }
      final edited = tester.getRect(find.text('Edited today, 8:55'));
      final first = tester.getRect(find.text('·').first);
      expect(first.left - edited.right, 10);
    });

    testWidgets('the desktop reads day · time, its dots quiet and 4 clear, '
        'and the tags 6 after', (tester) async {
      await pumpLine(tester, TargetPlatform.macOS);
      final palette = KapyTheme.darkPalette;
      expect(find.text('Thu 19 Nov · 8:55'), findsOneWidget);
      for (final dot in dots(tester)) {
        expect(dot.style!.color, palette.textTertiary);
      }
      final edited = tester.getRect(find.text('Thu 19 Nov · 8:55'));
      expect(tester.getRect(find.text('·').first).left - edited.right, 4);
      final progress = tester.getRect(find.text('0 of 1 done'));
      expect(tester.getRect(find.text('Work')).left - progress.right, 6);
    });

    testWidgets("the desktop's line keeps to its column: what has no room "
        'there steps aside whole, with everything after it, so + Tag goes '
        'before the tags, and the date shortens last (KAP-173)', (
      tester,
    ) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      final semantics = tester.ensureSemantics();
      Future<void> pumpAt(double width) => tester.pumpWidget(
        MaterialApp(
          theme: KapyTheme.dark(),
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: width,
                child: NoteMetaRow(
                  edited: DateTime(2026, 11, 19, 8, 55),
                  today: DateTime(2026, 11, 19),
                  done: 1,
                  tasks: 3,
                  tags: const Text('Work'),
                  addTag: const Text('Add'),
                ),
              ),
            ),
          ),
        ),
      );

      final date = find.text('Thu 19 Nov · 8:55');
      final count = find.text('1 of 3 done');
      final tags = find.text('Work');
      final add = find.text('Add');
      await pumpAt(400);
      expect(date.hitTestable(), findsOneWidget);
      expect(count.hitTestable(), findsOneWidget);
      expect(find.semantics.byLabel(RegExp('1 of 3 done')), findsOneWidget);
      expect(tags.hitTestable(), findsOneWidget);
      expect(add.hitTestable(), findsOneWidget);
      final through = tester.getRect(count).right;

      await pumpAt(tester.getRect(tags).right + 0.5);
      expect(tags.hitTestable(), findsOneWidget);
      expect(add.hitTestable(), findsNothing);

      await pumpAt(through + 0.5);
      expect(count.hitTestable(), findsOneWidget);
      expect(tags.hitTestable(), findsNothing);

      await pumpAt(through - 1);
      expect(date.hitTestable(), findsOneWidget);
      expect(count.hitTestable(), findsNothing);
      expect(find.semantics.byLabel(RegExp('1 of 3 done')), findsNothing);
      expect(tags.hitTestable(), findsNothing);
      expect(
        tester.renderObject(find.byType(NoteMetaRow)),
        paintsExactlyCountTimes(#drawParagraph, 1),
      );

      await pumpAt(60);
      expect(tester.getSize(date).width, lessThanOrEqualTo(60));
      expect(
        tester.renderObject<RenderParagraph>(date).didExceedMaxLines,
        isTrue,
      );
      expect(count.hitTestable(), findsNothing);
      semantics.dispose();
    });

    testWidgets("a chip that grows by its × under the pointer keeps its place "
        "on the desktop's line, though nothing new shows past the column "
        '(KAP-173)', (tester) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      const chip = ValueKey('chip');
      Future<void> pumpAt(double width, {Key? key}) => tester.pumpWidget(
        MaterialApp(
          theme: KapyTheme.dark(),
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: NoteMetaRow(
                key: key,
                edited: DateTime(2026, 11, 19, 8, 55),
                today: DateTime(2026, 11, 19),
                width: width,
                tags: const _GrowsUnderPointer(key: chip),
              ),
            ),
          ),
        ),
      );

      await pumpAt(400);
      final rest = tester.getRect(find.byKey(chip)).right;
      await pumpAt(rest + 5);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(find.byKey(chip)));
      await tester.pumpAndSettle();
      expect(tester.getRect(find.byKey(chip)).right, rest + 15);
      expect(find.byKey(chip).hitTestable(), findsOneWidget);
      await mouse.moveTo(
        tester.getRect(find.byKey(chip)).centerRight - const Offset(2, 0),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(chip).hitTestable(), findsOneWidget);

      await pumpAt(rest - 1, key: const ValueKey('fresh'));
      expect(find.byKey(chip).hitTestable(), findsNothing);
    });
  });
}

/// Wider by a tag chip's × while the pointer is on it.
class _GrowsUnderPointer extends StatefulWidget {
  const _GrowsUnderPointer({super.key});

  @override
  State<_GrowsUnderPointer> createState() => _GrowsUnderPointerState();
}

class _GrowsUnderPointerState extends State<_GrowsUnderPointer> {
  bool _over = false;

  @override
  Widget build(BuildContext context) => MouseRegion(
    onEnter: (_) => setState(() => _over = true),
    onExit: (_) => setState(() => _over = false),
    child: SizedBox(width: _over ? 55 : 40, height: 16),
  );
}
