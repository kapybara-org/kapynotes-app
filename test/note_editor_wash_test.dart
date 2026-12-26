import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/calc/engine.dart';
import 'package:kapy_notes/calc/highlight.dart';
import 'package:kapy_notes/core/editor_font.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/ui/editor/change_wash.dart';
import 'package:kapy_notes/ui/editor/note_editor.dart';
import 'package:material_ui/material_ui.dart';

import 'support/note_driver.dart';
import 'test_fonts.dart';

/// What an assistant just wrote in the open note: washed in the accent,
/// fading, brought into view, and taken back by one undo.

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'note-editor-wash-test.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;
}

late CalcEngine engine;
late ShortcutPrefs shortcutPrefs;
late String stored;
late List<String> sent;

Widget harness(String body, {Brightness brightness = Brightness.dark}) =>
    MaterialApp(
      theme: brightness == Brightness.dark
          ? KapyTheme.dark()
          : KapyTheme.light(),
      home: Scaffold(
        body: NoteEditor(
          key: const ValueKey('wash-editor'),
          noteId: 'note-1',
          initialBody: body,
          initialFormats: const [],
          engine: engine,
          highlighter: Highlighter(engine.registry),
          resultsVisible: true,
          onDocumentChanged: (body, formats, attachments, _) {
            stored = body;
            sent.add(body);
          },
          storedDocument: () =>
              (body: stored, formats: const [], attachments: const []),
          onSettingsPressed: () {},
          writingFont: WritingFont.handwritten,
          shortcuts: shortcutPrefs,
          autofocus: true,
        ),
      ),
    );

/// The assistant's write as the app makes it: into the store, the wash
/// marked, and the page rebuilt with the new body a frame later.
Future<void> assistantWrites(
  WidgetTester tester,
  String body,
  List<TextRange> ranges, {
  Brightness brightness = Brightness.dark,
  bool hold = false,
}) async {
  stored = body;
  ChangeWash.show('note-1', body, ranges, hold: hold);
  await tester.pumpWidget(harness(body, brightness: brightness));
  await tester.pump();
}

void main() {
  setUpAll(loadTestFonts);
  setUp(() {
    engine = CalcEngine(ratesPerUsd: const {'EUR': 0.86});
    shortcutPrefs = ShortcutPrefs(_MemoryStore())..load();
    sent = [];
    ChangeWash.latest.value = null;
    ChangeWash.sheetCover.value = 0;
  });

  testWidgets('washes the new text in the accent and fades in 4 seconds', (
    tester,
  ) async {
    stored = 'Groceries\nmilk\neggs';
    await tester.pumpWidget(harness(stored));
    await tester.pumpAndSettle();

    const after = 'Groceries\n- [ ] milk\n- [ ] eggs';
    await assistantWrites(tester, after, [const TextRange(start: 10, end: 30)]);
    final driver = NoteDriver(tester);
    expect(driver.value.text, after);
    final wash = driver.state.layout.marks.wash!;
    expect(wash.ranges, [const TextRange(start: 10, end: 30)]);
    final accent = tester.element(noteField).palette.accent;
    expect(wash.color.r, accent.r);
    expect(wash.color.a, closeTo(0.13, 0.001));
    expect(sent, isEmpty, reason: 'the store is not told of its own change');

    await tester.pump(const Duration(seconds: 2));
    expect(driver.state.layout.marks.wash!.color.a, lessThan(0.08));
    await tester.pump(const Duration(milliseconds: 2100));
    expect(driver.state.layout.marks.wash, isNull);
  });

  testWidgets('is 11 % on light, and keeps to its text after typing', (
    tester,
  ) async {
    stored = 'Plan\nmilk';
    await tester.pumpWidget(harness(stored, brightness: Brightness.light));
    await tester.pumpAndSettle();
    // The person typed at the top before the change.
    NoteDriver(tester).state.userUpdateTextEditingValue(
      const TextEditingValue(
        text: 'My plan\nmilk',
        selection: TextSelection.collapsed(offset: 2),
      ),
      SelectionChangedCause.keyboard,
    );
    await tester.pump();
    expect(stored, 'My plan\nmilk');
    await assistantWrites(tester, 'My plan\nmilk\neggs', [
      const TextRange(start: 12, end: 17),
    ], brightness: Brightness.light);
    final driver = NoteDriver(tester);
    expect(driver.value.text, 'My plan\nmilk\neggs');
    final wash = driver.state.layout.marks.wash!;
    expect(wash.ranges, [const TextRange(start: 12, end: 17)]);
    expect(wash.color.a, closeTo(0.11, 0.001));
  });

  testWidgets('the next keystroke ends it', (tester) async {
    stored = 'Plan\nmilk';
    await tester.pumpWidget(harness(stored));
    await tester.pumpAndSettle();
    await assistantWrites(tester, 'Plan\nmilk\neggs', [
      const TextRange(start: 9, end: 14),
    ]);
    final driver = NoteDriver(tester);
    expect(driver.state.layout.marks.wash, isNotNull);
    driver.state.userUpdateTextEditingValue(
      const TextEditingValue(
        text: 'Plan\nmilk\neggs!',
        selection: TextSelection.collapsed(offset: 15),
      ),
      SelectionChangedCause.keyboard,
    );
    await tester.pump();
    expect(driver.state.layout.marks.wash, isNull);
  });

  group('a section written from a web search', () {
    const before = 'Lisbon trip\nDay 1: Alfama';
    const after = '$before\nVisa\nApply 15 days before.';
    const added = TextRange(start: before.length + 1, end: after.length);

    Future<NoteDriver> written(WidgetTester tester) async {
      stored = before;
      await tester.pumpWidget(harness(stored));
      await tester.pumpAndSettle();
      await assistantWrites(tester, after, [added], hold: true);
      return NoteDriver(tester);
    }

    testWidgets('stays marked whole, never fading, and goes after 30 '
        'seconds', (tester) async {
      final driver = await written(tester);
      expect(driver.state.layout.marks.wash!.ranges, [added]);
      await tester.pump(const Duration(seconds: 10));
      expect(driver.state.layout.marks.wash!.color.a, closeTo(0.13, 0.001));
      await tester.pump(const Duration(seconds: 19));
      expect(driver.state.layout.marks.wash, isNotNull);
      await tester.pump(const Duration(seconds: 1));
      expect(driver.state.layout.marks.wash, isNull);
      expect(sent, isEmpty, reason: 'the mark is never saved');
    });

    testWidgets('goes when the person edits the note', (tester) async {
      final driver = await written(tester);
      driver.state.userUpdateTextEditingValue(
        const TextEditingValue(
          text: '$after!',
          selection: TextSelection.collapsed(offset: after.length + 1),
        ),
        SelectionChangedCause.keyboard,
      );
      await tester.pump();
      expect(driver.state.layout.marks.wash, isNull);
    });

    testWidgets('goes when Kapy AI closes, which a passing wash outlasts', (
      tester,
    ) async {
      final driver = await written(tester);
      ChangeWash.letGo();
      await tester.pump();
      expect(driver.state.layout.marks.wash, isNull);

      await assistantWrites(tester, '$after\nMore', [
        const TextRange(start: after.length + 1, end: after.length + 5),
      ]);
      ChangeWash.letGo();
      await tester.pump();
      expect(driver.state.layout.marks.wash, isNotNull);
      await tester.pump(const Duration(seconds: 5));
    });
  });

  testWidgets('a change below the fold scrolls into view', (tester) async {
    final lines = [for (var i = 0; i < 120; i++) 'line $i'].join('\n');
    stored = lines;
    await tester.pumpWidget(harness(stored));
    await tester.pumpAndSettle();
    final scrollable = tester.state<ScrollableState>(
      find.byType(Scrollable).first,
    );
    scrollable.position.jumpTo(0);
    await tester.pump();

    final after = '$lines\nSummary';
    await assistantWrites(tester, after, [
      TextRange(start: lines.length, end: after.length),
    ]);
    await tester.pump();
    await tester.pump();
    expect(scrollable.position.pixels, greaterThan(0));
    expect(
      scrollable.position.pixels,
      lessThanOrEqualTo(scrollable.position.maxScrollExtent),
    );
  });

  testWidgets('a change on a short note comes up above a sheet over it', (
    tester,
  ) async {
    final lines = [for (var i = 0; i < 12; i++) 'line $i'].join('\n');
    stored = lines;
    await tester.pumpWidget(harness(stored));
    await tester.pumpAndSettle();
    final scrollable = tester.state<ScrollableState>(
      find.byType(Scrollable).first,
    );
    final field = NoteDriver(tester).state;
    expect(
      field.lineTop(field.lines.length),
      lessThan(scrollable.position.viewportDimension),
      reason: 'it fits',
    );
    expect(scrollable.position.pixels, 0);
    final fits = scrollable.position.maxScrollExtent;
    final screen =
        tester.view.physicalSize.height / tester.view.devicePixelRatio;
    ChangeWash.sheetCover.value = screen * 0.6;
    await tester.pump();

    final after = '$lines\nSummary';
    await assistantWrites(tester, after, [
      TextRange(start: lines.length + 1, end: after.length),
    ]);
    await tester.pump();
    await tester.pump();
    final washed = NoteDriver(tester).state
        .caretRectAt(TextPosition(offset: after.length))!
        .shift(tester.getTopLeft(noteField));
    expect(scrollable.position.pixels, greaterThan(0));
    expect(washed.bottom, lessThan(screen * 0.4));

    ChangeWash.sheetCover.value = 0;
    await tester.pump();
    expect(
      scrollable.position.maxScrollExtent,
      fits + field.layout.rowHeight,
      reason: 'the room goes with the sheet, leaving the Summary line',
    );
  });

  testWidgets('one undo takes the whole change back, and the store hears it', (
    tester,
  ) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.windows;
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() {
      AppPlatform.debugTargetPlatformOverride = null;
      debugDefaultTargetPlatformOverride = null;
    });
    const before = 'Groceries\nmilk\neggs\nbread';
    stored = before;
    await tester.pumpWidget(harness(stored));
    await tester.pump();
    // Let EditableText commit the initial value as the undo baseline.
    await tester.pump(const Duration(milliseconds: 600));

    await assistantWrites(
      tester,
      'Groceries\n- [ ] milk\n- [ ] eggs\n- [ ] bread\n- [ ] rice',
      [const TextRange(start: 10, end: 53)],
    );
    await tester.pump(const Duration(milliseconds: 600));

    await tester.sendKeyDownEvent(
      LogicalKeyboardKey.controlLeft,
      platform: 'windows',
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.keyZ, platform: 'windows');
    await tester.sendKeyUpEvent(
      LogicalKeyboardKey.controlLeft,
      platform: 'windows',
    );
    await tester.pumpAndSettle();
    expect(NoteDriver(tester).value.text, before);
    expect(sent.last, before);
    expect(NoteDriver(tester).state.layout.marks.wash, isNull);
    debugDefaultTargetPlatformOverride = null;
  });
}
