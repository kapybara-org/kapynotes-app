import 'dart:math' as math;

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
import 'package:kapy_notes/ui/editor/note_field.dart';
import 'package:material_ui/material_ui.dart';

import 'support/desk.dart';
import 'support/note_driver.dart';
import 'test_fonts.dart';

/// The room after a note's end (KAPY-158): every note can be scrolled until
/// its last line ends a row below the middle of what shows of it, without
/// anything added to the note.

String _lines(int count, [String word = 'Line']) =>
    [for (var i = 1; i <= count; i++) '$word $i'].join('\n');

final _long = 'Long note\n${_lines(200)}';

NoteFieldState _field(WidgetTester tester) => NoteDriver(tester).state;

ScrollPosition _position(WidgetTester tester) =>
    _field(tester).widget.scrollController.position;

double _row(WidgetTester tester) => _field(tester).layout.rowHeight;

/// The room after the note in a field showing [shown] of its height.
double _room(WidgetTester tester, [double? shown]) => math.max(
  0,
  (shown ?? _position(tester).viewportDimension) / 2 - _row(tester),
);

/// Where the note's last line ends, from the top of the field.
double _end(WidgetTester tester) {
  final field = _field(tester);
  return field.lineTop(field.lines.length)!;
}

double _total(WidgetTester tester) => _field(tester).layout.heights!.total;

Future<void> _scrollTo(WidgetTester tester, double offset) async {
  _position(tester).jumpTo(offset);
  await tester.pumpAndSettle();
}

Future<void> _scrollToBottom(WidgetTester tester) =>
    _scrollTo(tester, _position(tester).maxScrollExtent);

/// A point in the room after the note, [above] the field's bottom.
Offset _inTheRoom(WidgetTester tester, {double above = 24}) {
  final box = tester.getRect(noteField);
  return Offset(box.left + 60, box.bottom - above);
}

void _expectEndAtMiddle(WidgetTester tester, [double? shown]) {
  final view = shown ?? _position(tester).viewportDimension;
  expect(_end(tester), moreOrLessEquals(view / 2 + _row(tester)));
}

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'note-end-room-test.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;
}

const _phone = Size(390, 844);
const _keyboard = 300.0;
const _bar = ValueKey('phone-format-bar');

void main() {
  setUpAll(loadTestFonts);

  group('on a desktop', () {
    testWidgets('a long note scrolls on past its end until its last line '
        'ends a row below the middle, and no further', (tester) async {
      final desk = Desk(tester);
      await desk.open(_long);
      final position = _position(tester);
      expect(
        position.maxScrollExtent,
        moreOrLessEquals(
          _total(tester) + _room(tester) - position.viewportDimension,
        ),
      );
      await _scrollToBottom(tester);
      _expectEndAtMiddle(tester);
      expect(desk.text, _long);
      expect(desk.stored, _long);
    }, variant: desktopPlatforms);

    for (final (name, body) in [
      ('an empty note', ''),
      ('a one-line note', 'Groceries'),
      ('a note of a few lines', 'Groceries\n${_lines(4, 'Item')}'),
    ]) {
      testWidgets('$name does not scroll', (tester) async {
        final desk = Desk(tester);
        await desk.open(body);
        expect(_position(tester).maxScrollExtent, 0);
        await tester.drag(find.byType(NoteField), const Offset(0, -300));
        await tester.pumpAndSettle();
        expect(_position(tester).pixels, 0);
        expect(desk.text, body);
      }, variant: desktopPlatforms);
    }

    testWidgets('a note just shorter than half the view plus a row does not '
        'scroll, and one more row makes it scroll by that row', (tester) async {
      final desk = Desk(tester);
      await desk.open('Title');
      final view = _position(tester).viewportDimension;
      final row = _row(tester);
      // Rows to fill half the view and a row, less the title's own height.
      final title = _total(tester);
      final rows = ((view / 2 + row - title) / row).floor();
      await desk.open('Title\n${_lines(rows)}');
      expect(_total(tester), lessThanOrEqualTo(view / 2 + row));
      expect(_position(tester).maxScrollExtent, 0);
      await desk.open('Title\n${_lines(rows + 1)}');
      expect(
        _position(tester).maxScrollExtent,
        moreOrLessEquals(_total(tester) - view / 2 - row),
      );
      expect(_position(tester).maxScrollExtent, lessThanOrEqualTo(row));
    }, variant: desktopPlatforms);

    testWidgets('a note a screen tall scrolls by the room alone', (
      tester,
    ) async {
      final desk = Desk(tester);
      await desk.open('Title');
      final view = _position(tester).viewportDimension;
      final row = _row(tester);
      final rows = ((view - _total(tester)) / row).floor();
      await desk.open('Title\n${_lines(rows)}');
      expect(_total(tester), lessThanOrEqualTo(view));
      expect(_total(tester), greaterThan(view - row));
      expect(
        _position(tester).maxScrollExtent,
        moreOrLessEquals(_total(tester) + _room(tester) - view),
      );
      await _scrollToBottom(tester);
      _expectEndAtMiddle(tester);
    }, variant: desktopPlatforms);

    testWidgets('a click in the room puts the caret at the end, adds '
        'nothing and moves nothing', (tester) async {
      final desk = Desk(tester);
      await desk.open(_long);
      desk.place(0);
      await desk.settle();
      await _scrollToBottom(tester);
      final scrolled = _position(tester).pixels;
      await desk.click(_inTheRoom(tester));
      expect(desk.selection, TextSelection.collapsed(offset: _long.length));
      expect(desk.text, _long);
      expect(desk.stored, _long);
      expect(_position(tester).pixels, scrolled);
      await desk.click(_inTheRoom(tester, above: 120));
      expect(desk.text, _long);
      expect(_position(tester).pixels, scrolled);
    }, variant: desktopPlatforms);

    testWidgets('a click in the room under a checklist goes to the end of '
        'its last item', (tester) async {
      final body =
          'Errands\n${[for (var i = 1; i <= 60; i++) '☐ Item $i'].join('\n')}';
      final desk = Desk(tester);
      await desk.open(body);
      await _scrollToBottom(tester);
      await desk.click(_inTheRoom(tester));
      expect(desk.text, body);
      expect(desk.selection, TextSelection.collapsed(offset: body.length));
    }, variant: desktopPlatforms);

    testWidgets('a click in the room under a table opens one line to write '
        'on, as a click under it always has, and only one', (tester) async {
      final body =
          '${_lines(40)}\n\n| a | b |\n| --- | --- |\n| Tea | 4 |\n| Oats | 2 |';
      final desk = Desk(tester);
      await desk.open(body);
      await _scrollToBottom(tester);
      final scrolled = _position(tester).pixels;
      for (final click in ['first', 'second']) {
        await desk.click(_inTheRoom(tester));
        expect(desk.text, '$body\n', reason: click);
        expect(
          desk.selection,
          TextSelection.collapsed(offset: body.length + 1),
          reason: click,
        );
      }
      expect(_position(tester).pixels, lessThanOrEqualTo(scrolled));
      expect(
        _end(tester),
        lessThanOrEqualTo(_position(tester).viewportDimension),
      );
    }, variant: desktopPlatforms);

    testWidgets('typing and Enter at the end, scrolled into the room, move '
        'nothing until the caret nears the bottom, then a row at a time', (
      tester,
    ) async {
      final desk = Desk(tester);
      await desk.open(_long);
      await _scrollToBottom(tester);
      await desk.click(_inTheRoom(tester));
      final view = _position(tester).viewportDimension;
      final row = _row(tester);
      var before = _position(tester).pixels;
      await desk.type(' and more');
      expect(_position(tester).pixels, before, reason: 'typing on the line');
      var moved = false;
      for (var i = 0; i < 30; i++) {
        await desk.enter();
        await desk.type('new $i');
        final now = _position(tester).pixels;
        final caret = desk.note.caretRect(desk.selection.extent);
        expect(caret.bottom, lessThanOrEqualTo(view + 0.01));
        expect(caret.top, greaterThanOrEqualTo(0));
        expect(now, greaterThanOrEqualTo(before), reason: 'never back up');
        expect(now - before, lessThanOrEqualTo(row + 0.01), reason: 'line $i');
        if (now > before) moved = true;
        before = now;
      }
      expect(moved, isTrue);
      expect(_end(tester), moreOrLessEquals(view), reason: 'at the bottom');
    }, variant: desktopPlatforms);

    testWidgets('the end of the note by key lands it on the bottom, and from '
        'the room leaves the note where it is', (tester) async {
      final desk = Desk(tester);
      await desk.open(_long);
      Future<void> toEnd() async {
        await (desk.mac
            ? desk.key(LogicalKeyboardKey.arrowDown, primary: true)
            : desk.key(LogicalKeyboardKey.end, primary: true));
        await desk.settle();
      }

      await toEnd();
      expect(desk.selection, TextSelection.collapsed(offset: _long.length));
      expect(
        _end(tester),
        moreOrLessEquals(_position(tester).viewportDimension),
      );
      await _scrollToBottom(tester);
      final scrolled = _position(tester).pixels;
      await toEnd();
      expect(_position(tester).pixels, scrolled);
      await desk.key(LogicalKeyboardKey.keyA, primary: true);
      await desk.settle();
      expect(
        desk.selection,
        TextSelection(baseOffset: 0, extentOffset: _long.length),
      );
      expect(_position(tester).pixels, scrolled);
      expect(desk.text, _long);
    }, variant: desktopPlatforms);

    testWidgets('undo and redo at the end leave the note where it is in the '
        'room', (tester) async {
      final desk = Desk(tester);
      await desk.open(_long);
      await _scrollToBottom(tester);
      await desk.click(_inTheRoom(tester));
      await desk.enter();
      await desk.type('added');
      final scrolled = _position(tester).pixels;
      await desk.undo();
      await desk.settle();
      expect(desk.text, '$_long\n');
      expect(_position(tester).pixels, lessThanOrEqualTo(scrolled));
      final undone = _position(tester).pixels;
      await desk.redo();
      await desk.settle();
      expect(desk.text, '$_long\nadded');
      expect(_position(tester).pixels, undone);
    }, variant: desktopPlatforms);

    testWidgets('a drag past the end, into the room, selects to the end and '
        'nothing more', (tester) async {
      final desk = Desk(tester);
      await desk.open(_long);
      await _scrollToBottom(tester);
      final from = desk.on('Line 195');
      await desk.drag(from, _inTheRoom(tester, above: 4));
      final start = _long.indexOf('Line 195');
      expect(desk.selection.start, start);
      expect(desk.selection.end, _long.length);
      expect(desk.text, _long);
    }, variant: desktopPlatforms);

    testWidgets('a find on the last line brings it up to the middle', (
      tester,
    ) async {
      final desk = Desk(tester);
      await desk.open('$_long\nThe very last words');
      desk.place(0);
      await desk.settle();
      await _scrollTo(tester, 0);
      desk.editor.openFind();
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('note-find-field')),
        'very last',
      );
      await desk.settle();
      final view = _position(tester).viewportDimension;
      final found = desk.note.caretRect(
        TextPosition(offset: desk.text.indexOf('very last')),
      );
      expect(
        found.center.dy,
        inInclusiveRange(view / 2 - 1, view / 2 + _row(tester) / 2 + 1),
      );
    }, variant: desktopPlatforms);

    testWidgets('a read-only note has the room too', (tester) async {
      final desk = Desk(tester);
      await desk.open(_long, readOnly: true);
      await _scrollToBottom(tester);
      _expectEndAtMiddle(tester);
      await desk.click(_inTheRoom(tester));
      expect(desk.text, _long);
    }, variant: desktopPlatforms);

    testWidgets('a narrow panel and a resized window work the room out '
        'again without moving the note', (tester) async {
      final desk = Desk(tester);
      await desk.open(_long, window: const Size(360, 640));
      await _scrollToBottom(tester);
      _expectEndAtMiddle(tester);
      await _scrollTo(tester, _position(tester).pixels - 40);
      final scrolled = _position(tester).pixels;
      tester.view.physicalSize = const Size(360, 900);
      await tester.pumpAndSettle();
      expect(
        _position(tester).pixels,
        moreOrLessEquals(math.min(scrolled, _position(tester).maxScrollExtent)),
        reason: 'it moves only as far as a taller window has to',
      );
      tester.view.physicalSize = const Size(360, 640);
      await tester.pumpAndSettle();
      final shorter = _position(tester).pixels;
      tester.view.physicalSize = const Size(300, 640);
      await tester.pumpAndSettle();
      expect(
        _position(tester).pixels,
        lessThanOrEqualTo(_position(tester).maxScrollExtent),
      );
      tester.view.physicalSize = const Size(360, 640);
      await tester.pumpAndSettle();
      expect(
        _position(tester).pixels,
        lessThanOrEqualTo(_position(tester).maxScrollExtent),
      );
      expect(shorter, lessThanOrEqualTo(_position(tester).maxScrollExtent));
      expect(
        _position(tester).maxScrollExtent,
        moreOrLessEquals(
          _total(tester) + _room(tester) - _position(tester).viewportDimension,
        ),
      );
      await _scrollToBottom(tester);
      _expectEndAtMiddle(tester);
    }, variant: desktopPlatforms);

    testWidgets('a note at its end that gets shorter keeps its end on the '
        'bottom, and never shows the room for it', (tester) async {
      final desk = Desk(tester);
      await desk.open(_long);
      await (desk.mac
          ? desk.key(LogicalKeyboardKey.arrowDown, primary: true)
          : desk.key(LogicalKeyboardKey.end, primary: true));
      await desk.settle();
      final view = _position(tester).viewportDimension;
      expect(_end(tester), moreOrLessEquals(view));
      final shorter = 'Long note\n${_lines(120)}';
      desk.note.controller.value = TextEditingValue(
        text: shorter,
        selection: TextSelection.collapsed(offset: shorter.length),
      );
      await tester.pump();
      expect(_end(tester), moreOrLessEquals(view), reason: 'the same frame');
      await desk.settle();
      expect(_end(tester), moreOrLessEquals(view));
      const fits = 'Flat move\ndeposit 2000\nrent 1200\ntotal';
      desk.note.controller.value = const TextEditingValue(
        text: fits,
        selection: TextSelection.collapsed(offset: fits.length),
      );
      await desk.settle();
      expect(_position(tester).pixels, 0, reason: 'it fits, from the top');
    }, variant: desktopPlatforms);

    testWidgets('a note in the room that gets shorter stays where it is', (
      tester,
    ) async {
      final desk = Desk(tester);
      await desk.open(_long);
      await _scrollTo(tester, _position(tester).maxScrollExtent - 100);
      final scrolled = _position(tester).pixels;
      final shorter = _long.substring(0, _long.lastIndexOf('\n'));
      desk.note.controller.value = TextEditingValue(
        text: shorter,
        selection: TextSelection.collapsed(offset: shorter.length),
      );
      await desk.settle();
      expect(_position(tester).pixels, scrolled);
    }, variant: desktopPlatforms);

    testWidgets(
      'a taller window keeps the end of a note on the bottom when it was '
      'there',
      (tester) async {
        final desk = Desk(tester);
        await desk.open(_long, window: const Size(720, 500));
        await (desk.mac
            ? desk.key(LogicalKeyboardKey.arrowDown, primary: true)
            : desk.key(LogicalKeyboardKey.end, primary: true));
        await desk.settle();
        expect(
          _end(tester),
          moreOrLessEquals(_position(tester).viewportDimension),
        );
        tester.view.physicalSize = const Size(720, 760);
        await tester.pump();
        expect(
          _end(tester),
          moreOrLessEquals(_position(tester).viewportDimension),
        );
      },
      variant: desktopPlatforms,
    );

    testWidgets('a place in the room stays exactly while a sheet comes up '
        'over the note and goes again', (tester) async {
      final desk = Desk(tester);
      await desk.open(_long);
      await _scrollToBottom(tester);
      final scrolled = _position(tester).pixels;
      final view = _position(tester).viewportDimension;
      ChangeWash.sheetCover.value = 200;
      addTearDown(() => ChangeWash.sheetCover.value = 0);
      await tester.pumpAndSettle();
      expect(_position(tester).pixels, scrolled);
      expect(
        _position(tester).maxScrollExtent,
        moreOrLessEquals(
          _total(tester) + 200 + _room(tester, view - 200) - view,
        ),
      );
      ChangeWash.sheetCover.value = 0;
      await tester.pumpAndSettle();
      expect(_position(tester).pixels, scrolled);
      _expectEndAtMiddle(tester);
    }, variant: desktopPlatforms);
  });

  group('on a phone', () {
    late CalcEngine engine;
    late ShortcutPrefs shortcuts;
    setUp(() {
      engine = CalcEngine();
      shortcuts = ShortcutPrefs(_MemoryStore())..load();
    });

    final phones = TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    });

    Future<void> open(WidgetTester tester, String body) async {
      AppPlatform.debugTargetPlatformOverride = defaultTargetPlatform;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      tester.view.physicalSize = _phone;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: KapyTheme.dark(),
          home: Scaffold(
            body: NoteEditor(
              noteId: 'end-room',
              initialBody: body,
              engine: engine,
              highlighter: Highlighter(engine.registry),
              resultsVisible: true,
              markdownEnabled: true,
              onDocumentChanged: (_, _, _, _) {},
              onSettingsPressed: () {},
              shortcuts: shortcuts,
              writingFont: WritingFont.handwritten,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    Future<void> keyboardTo(WidgetTester tester, double height) async {
      final from = tester.view.viewInsets.bottom;
      for (var step = 1; step <= 4; step++) {
        final inset = from + (height - from) * step / 4;
        tester.view.viewInsets = inset == 0
            ? FakeViewPadding.zero
            : FakeViewPadding(bottom: inset);
        await tester.pump(const Duration(milliseconds: 16));
      }
      await tester.pumpAndSettle();
    }

    testWidgets('a short note does not scroll', (tester) async {
      await open(tester, 'Groceries\nMilk\nOats');
      expect(_position(tester).maxScrollExtent, 0);
    }, variant: phones);

    testWidgets('a tap in the room puts the caret at the end, adds nothing, '
        'and with the keyboard up the last line still rises to the middle of '
        'what shows above it', (tester) async {
      await open(tester, _long);
      await _scrollToBottom(tester);
      _expectEndAtMiddle(tester);
      await tester.tapAt(_inTheRoom(tester));
      await tester.pump();
      await keyboardTo(tester, _keyboard);
      final driver = NoteDriver(tester);
      expect(driver.value.text, _long);
      expect(
        driver.value.selection,
        TextSelection.collapsed(offset: _long.length),
      );
      final bar = tester.getRect(find.byKey(_bar));
      expect(bar.bottom, moreOrLessEquals(_phone.height - _keyboard - 6));
      final caret = driver
          .caretRect(driver.value.selection.extent)
          .shift(driver.toGlobal(Offset.zero));
      expect(caret.bottom, lessThanOrEqualTo(bar.top));
      final field = tester.getRect(noteField);
      expect(
        field.bottom,
        lessThanOrEqualTo(bar.top + 0.01),
        reason: 'what shows of the note ends above the bar and the keyboard',
      );
      await _scrollToBottom(tester);
      _expectEndAtMiddle(tester);
      expect(_end(tester) + field.top, lessThan(bar.top));
    }, variant: phones);

    testWidgets('typing at the end with the keyboard up keeps the caret '
        'above it without a jump', (tester) async {
      await open(tester, _long);
      await _scrollToBottom(tester);
      await tester.tapAt(_inTheRoom(tester));
      await tester.pump();
      await keyboardTo(tester, _keyboard);
      final driver = NoteDriver(tester);
      final row = _row(tester);
      var before = _position(tester).pixels;
      for (var i = 0; i < 20; i++) {
        final value = driver.value;
        final caret = value.selection.start;
        tester.testTextInput.updateEditingValue(
          TextEditingValue(
            text: value.text.replaceRange(caret, caret, '\nLine $i'),
            selection: TextSelection.collapsed(offset: caret + 6 + '$i'.length),
          ),
        );
        await tester.pumpAndSettle();
        final now = _position(tester).pixels;
        expect(now, greaterThanOrEqualTo(before));
        expect(now - before, lessThanOrEqualTo(row + 0.01));
        final shown = driver
            .caretRect(driver.value.selection.extent)
            .shift(driver.toGlobal(Offset.zero));
        expect(
          shown.bottom,
          lessThanOrEqualTo(tester.getRect(find.byKey(_bar)).top),
        );
        before = now;
      }
    }, variant: phones);

    testWidgets('the keyboard going down brings the end typed at above it '
        'down to the bottom, in the frame the page grows', (tester) async {
      await open(tester, _long);
      await _scrollToBottom(tester);
      await tester.tapAt(_inTheRoom(tester));
      await tester.pump();
      await keyboardTo(tester, _keyboard);
      await _scrollTo(tester, 0);
      NoteDriver(
        tester,
      ).state.bringIntoView(TextPosition(offset: _long.length));
      await tester.pumpAndSettle();
      final shown = _position(tester).viewportDimension;
      final handleRoom = defaultTargetPlatform == TargetPlatform.android
          ? 12
          : 0;
      expect(_end(tester), moreOrLessEquals(shown - handleRoom));
      tester.view.viewInsets = FakeViewPadding.zero;
      await tester.pump();
      final grown = _position(tester).viewportDimension;
      expect(grown, greaterThan(shown));
      expect(_end(tester), moreOrLessEquals(grown), reason: 'the same frame');
      await tester.pumpAndSettle();
      expect(_end(tester), moreOrLessEquals(grown));
      expect(NoteDriver(tester).value.text, _long);
    }, variant: phones);

    testWidgets('the keyboard going down with the note scrolled into the room '
        'brings it down by as much as the page grows', (tester) async {
      await open(tester, _long);
      await tester.tapAt(_inTheRoom(tester));
      await tester.pump();
      await keyboardTo(tester, _keyboard);
      await _scrollToBottom(tester);
      final shown = _position(tester).viewportDimension;
      _expectEndAtMiddle(tester, shown);
      final end = _end(tester);
      tester.view.viewInsets = FakeViewPadding.zero;
      await tester.pump();
      final grown = _position(tester).viewportDimension - shown;
      expect(_end(tester), moreOrLessEquals(end + grown));
      await tester.pumpAndSettle();
      expect(_end(tester), moreOrLessEquals(end + grown));
      expect(
        _position(tester).pixels,
        lessThanOrEqualTo(_position(tester).maxScrollExtent),
      );
    }, variant: phones);

    testWidgets('turning the phone works the room out again without moving '
        'the note', (tester) async {
      await open(tester, _long);
      await _scrollTo(tester, _position(tester).maxScrollExtent - 50);
      final scrolled = _position(tester).pixels;
      tester.view.physicalSize = Size(_phone.height, _phone.width);
      await tester.pumpAndSettle();
      final position = _position(tester);
      expect(
        position.maxScrollExtent,
        moreOrLessEquals(
          _total(tester) + _room(tester) - position.viewportDimension,
        ),
      );
      expect(
        position.pixels,
        moreOrLessEquals(math.min(scrolled, position.maxScrollExtent)),
      );
    }, variant: phones);
  });
}
