import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/calc/engine.dart';
import 'package:kapy_notes/calc/highlight.dart';
import 'package:kapy_notes/core/editor_font.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/ui/editor/note_editor.dart';
import 'package:kapy_notes/ui/editor/note_field.dart';
import 'package:material_ui/material_ui.dart';

import 'support/desk.dart';
import 'support/note_driver.dart';
import 'test_fonts.dart';

/// A note keeps where it was scrolled to when the editor is rebuilt on a
/// switch of tab or day (KAP-699), instead of scrolling back to the caret.

final _long =
    'Long note\n${[for (var i = 1; i <= 200; i++) 'Line $i'].join('\n')}';

ScrollPosition _position(WidgetTester tester) =>
    NoteDriver(tester).state.widget.scrollController.position;

/// How far below the top of the view [line] starts, which is what a person
/// sees the note scrolled to.
double _shownAt(WidgetTester tester, int line) =>
    NoteDriver(tester).state.layout.heights!.topOf(line) -
    _position(tester).pixels;

Future<void> _scrollTo(WidgetTester tester, double offset) async {
  _position(tester).jumpTo(offset);
  await tester.pumpAndSettle();
}

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'note-scroll-restore-test.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;
}

void main() {
  setUpAll(loadTestFonts);

  group('on a desktop', () {
    testWidgets('a note rebuilt on a switch of tab opens where it was '
        'scrolled to, not at the caret, with the caret left where it was', (
      tester,
    ) async {
      final desk = Desk(tester);
      ScrollSpot? spot;
      await desk.open(_long, onScrolled: (value) => spot = value);
      await _scrollTo(tester, 0);
      await desk.click(desk.on('Line 3'));
      final caret = desk.selection.extent.offset;
      await _scrollTo(tester, 900);
      expect(spot, isNotNull);
      final shown = spot!.line;
      final top = _shownAt(tester, shown);

      await tester.pumpWidget(const SizedBox());
      await desk.open(
        _long,
        initialCaret: caret,
        initialScroll: spot,
        onScrolled: (value) => spot = value,
      );
      expect(_shownAt(tester, shown), moreOrLessEquals(top, epsilon: 1));
      expect(desk.selection.extent.offset, caret);
    }, variant: desktopPlatforms);

    testWidgets('a note with no place remembered opens at the caret, as it '
        'did', (tester) async {
      final desk = Desk(tester);
      await desk.open(_long, initialCaret: _long.length);
      expect(_position(tester).pixels, greaterThan(1000));
    }, variant: desktopPlatforms);

    testWidgets('typing in a note opened where it was scrolled brings the '
        'caret back into view', (tester) async {
      final desk = Desk(tester);
      ScrollSpot? spot;
      await desk.open(_long, onScrolled: (value) => spot = value);
      await _scrollTo(tester, 0);
      await desk.click(desk.on('Line 3'));
      final caret = desk.selection.extent.offset;
      await _scrollTo(tester, 900);

      await tester.pumpWidget(const SizedBox());
      await desk.open(_long, initialCaret: caret, initialScroll: spot);
      expect(_position(tester).pixels, greaterThan(500));
      await desk.type('x');
      expect(_position(tester).pixels, lessThan(300));
    }, variant: desktopPlatforms);

    testWidgets('a note shorter than where it was scrolled to opens at its '
        'end', (tester) async {
      final desk = Desk(tester);
      await desk.open('Short\nOne\nTwo', initialScroll: (line: 150, into: 4));
      expect(_position(tester).pixels, 0);
    }, variant: desktopPlatforms);
  });

  group('on a phone', () {
    final phones = TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    });

    Future<void> open(
      WidgetTester tester, {
      ScrollSpot? scroll,
      int? caret,
      ValueChanged<ScrollSpot>? onScrolled,
    }) async {
      AppPlatform.debugTargetPlatformOverride = defaultTargetPlatform;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final engine = CalcEngine();
      await tester.pumpWidget(
        MaterialApp(
          theme: KapyTheme.dark(),
          home: Scaffold(
            body: NoteEditor(
              noteId: 'phone',
              initialBody: _long,
              engine: engine,
              highlighter: Highlighter(engine.registry),
              resultsVisible: true,
              markdownEnabled: true,
              autofocus: true,
              startAtEnd: true,
              ensureKeyboardVisible: true,
              initialCaret: caret,
              initialScroll: scroll,
              onScrolled: onScrolled,
              onDocumentChanged: (_, _, _, _) {},
              onSettingsPressed: () {},
              shortcuts: ShortcutPrefs(_MemoryStore())..load(),
              writingFont: WritingFont.handwritten,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('a note opens where it was scrolled to, with the caret '
        'left where it was', (tester) async {
      ScrollSpot? spot;
      await open(tester, caret: 5, onScrolled: (value) => spot = value);
      await _scrollTo(tester, 900);
      expect(spot, isNotNull);
      final shown = spot!.line;
      final top = _shownAt(tester, shown);

      await tester.pumpWidget(const SizedBox());
      await open(tester, caret: 5, scroll: spot);
      expect(_shownAt(tester, shown), moreOrLessEquals(top, epsilon: 1));
      expect(NoteDriver(tester).value.selection.extent.offset, 5);
    }, variant: phones);
  });
}
