// Two fingers on a note on a phone or a tablet: they make its writing bigger
// or smaller, and do nothing else (KAP-1107).
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/ui/editor/note_editor.dart';
import 'package:kapy_notes/ui/editor/phone_format_bar.dart';
import 'package:kapy_notes/ui/page_turn.dart';
import 'package:material_ui/material_ui.dart';

import 'support/note_driver.dart';
import 'support/phone_keyboard.dart';
import 'test_fonts.dart';

const _phones = TargetPlatformVariant({
  TargetPlatform.android,
  TargetPlatform.iOS,
});

Rect _box(NoteDriver note, String words) {
  final start = note.value.text.indexOf(words);
  final box = note
      .boxesFor(
        TextSelection(baseOffset: start, extentOffset: start + words.length),
      )
      .first
      .toRect();
  return note.toGlobal(box.topLeft) & box.size;
}

Offset _at(NoteDriver note, String words) => _box(note, words).center;

/// Two fingers, one above the point between them and one below it.
class _Fingers {
  _Fingers(this.tester, this.between, this.apart);

  final WidgetTester tester;
  Offset between;
  double apart;
  late final TestGesture first;
  late final TestGesture second;

  /// Past every finger before, so that no two touches make a double tap.
  static Duration _time = Duration.zero;

  Offset get _above => between - Offset(0, apart / 2);
  Offset get _below => between + Offset(0, apart / 2);

  Future<void> land() async {
    first = await tester.createGesture(pointer: 71);
    second = await tester.createGesture(pointer: 72);
    await first.down(_above, timeStamp: _time += const Duration(seconds: 1));
    await tester.pump(const Duration(milliseconds: 30));
    await second.down(
      _below,
      timeStamp: _time += const Duration(milliseconds: 30),
    );
    await tester.pump(const Duration(milliseconds: 16));
  }

  /// Goes to [apart] and [by] over ten frames, calling [each] after each.
  Future<void> move({
    double? apart,
    Offset by = Offset.zero,
    VoidCallback? each,
  }) async {
    final from = this.apart;
    final start = between;
    for (var i = 1; i <= 10; i++) {
      this.apart = from + ((apart ?? from) - from) * i / 10;
      between = start + by * (i / 10);
      _time += const Duration(milliseconds: 16);
      await first.moveTo(_above, timeStamp: _time);
      await second.moveTo(_below, timeStamp: _time);
      await tester.pump(const Duration(milliseconds: 16));
      each?.call();
    }
  }

  Future<void> lift() async {
    await tester.pump(const Duration(milliseconds: 200));
    await first.up();
    await second.up();
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpAndSettle();
  }
}

Future<_Fingers> _land(
  WidgetTester tester,
  Offset between, [
  double apart = 100,
]) async {
  final fingers = _Fingers(tester, between, apart);
  await fingers.land();
  return fingers;
}

void main() {
  setUpAll(loadTestFonts);

  late ValueNotifier<double> size;
  late List<double> kept;
  setUp(() {
    size = ValueNotifier(1);
    kept = [];
    size.addListener(() => kept.add(size.value));
  });

  const middle = Offset(200, 300);

  for (final (name, to, bigger) in [
    ('apart make the writing bigger', 160.0, true),
    ('together make it smaller', 60.0, false),
  ]) {
    testWidgets('fingers moved $name, round the words between them', (
      tester,
    ) async {
      final note = await openOnPhone(
        tester,
        noteLines(200),
        0,
        textScale: size,
      );
      note.state.widget.scrollController.jumpTo(900);
      await tester.pumpAndSettle();
      final text = note.value.text;
      final offset = note.state.positionAt(middle).offset;
      final line = text.substring(
        text.lastIndexOf('\n', offset - 1) + 1,
        text.indexOf('\n', offset),
      );
      final before = _box(note, line);
      final part = (middle.dy - before.top) / before.height;
      final row = note.rowHeight;

      final fingers = await _land(tester, middle);
      await fingers.move(
        apart: to,
        each: () {
          final now = _box(note, line);
          expect(now.top + part * now.height, closeTo(middle.dy, 3));
        },
      );
      expect(note.rowHeight, bigger ? greaterThan(row) : lessThan(row));
      // Kept once, as a finger lifts, and nothing jumps then.
      expect(kept, isEmpty);
      final held = _box(note, line);
      await fingers.lift();
      expect(_box(note, line).top, closeTo(held.top, 0.5));
      expect(_box(note, line).height, closeTo(held.height, 0.5));
      expect(kept, [size.value]);
      expect(size.value, bigger ? greaterThan(1.2) : lessThan(0.95));
    }, variant: _phones);
  }

  testWidgets('the size stops at its ends and turns back at once', (
    tester,
  ) async {
    final note = await openOnPhone(tester, noteLines(200), 0, textScale: size);
    final row = note.rowHeight;
    final fingers = await _land(tester, middle, 60);
    await fingers.move(apart: 400);
    expect(note.rowHeight, closeTo(row * 1.8, 1));
    await fingers.move(apart: 360);
    expect(note.rowHeight, lessThan(row * 1.7));
    await fingers.move(apart: 40);
    expect(note.rowHeight, closeTo(row * 0.8, 1));
    await fingers.lift();
    expect(kept, [0.8]);
  }, variant: _phones);

  testWidgets('fingers moving together only scroll', (tester) async {
    final note = await openOnPhone(tester, noteLines(200), 0, textScale: size);
    final scroll = note.state.widget.scrollController;
    final fingers = await _land(tester, middle);
    await fingers.move(by: const Offset(0, -120));
    expect(scroll.offset, closeTo(120, 1));
    await fingers.lift();
    expect(kept, isEmpty);
    expect(scroll.offset, closeTo(120, 1));
  }, variant: _phones);

  testWidgets('and fling the note on when let go moving', (tester) async {
    final note = await openOnPhone(tester, noteLines(200), 0, textScale: size);
    final fingers = await _land(tester, middle);
    await fingers.move(by: const Offset(0, -150));
    await fingers.first.up();
    await fingers.second.up();
    await tester.pumpAndSettle();
    expect(note.state.widget.scrollController.offset, greaterThan(200));
    expect(kept, isEmpty);
  }, variant: _phones);

  testWidgets('a second finger takes over a scroll', (tester) async {
    final note = await openOnPhone(tester, noteLines(200), 0, textScale: size);
    final scroll = note.state.widget.scrollController;
    final first = await tester.startGesture(const Offset(200, 420));
    for (var i = 0; i < 10; i++) {
      await first.moveBy(const Offset(0, -10));
      await tester.pump(const Duration(milliseconds: 16));
    }
    final at = scroll.offset;
    expect(at, greaterThan(50));
    final second = await tester.startGesture(const Offset(200, 220));
    await tester.pump(const Duration(milliseconds: 16));
    expect(scroll.offset, at);
    for (var i = 0; i < 10; i++) {
      await second.moveBy(const Offset(0, -10));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await second.up();
    await first.up();
    await tester.pumpAndSettle();
    expect(kept.single, greaterThan(1.2));
  }, variant: _phones);

  testWidgets('the finger left after a pinch does nothing until it lifts', (
    tester,
  ) async {
    final note = await openOnPhone(tester, noteLines(200), 0, textScale: size);
    final fingers = await _land(tester, middle);
    await fingers.move(apart: 150);
    await fingers.first.up();
    await tester.pump(const Duration(seconds: 1));
    final at = note.state.widget.scrollController.offset;
    await fingers.second.moveBy(const Offset(0, -80));
    await tester.pump(const Duration(milliseconds: 16));
    await fingers.second.up();
    await tester.pumpAndSettle();
    expect(note.state.widget.scrollController.offset, at);
    expect(note.value.selection, const TextSelection.collapsed(offset: 0));
    expect(kept, hasLength(1));
  }, variant: _phones);

  testWidgets('a pinch leaves the caret and the keyboard as they were', (
    tester,
  ) async {
    final note = await openOnPhone(tester, noteLines(200), 3, textScale: size);
    tester.testTextInput.log.clear();
    final fingers = await _land(tester, middle);
    // Long enough for a press-and-hold, had it been one finger.
    await tester.pump(const Duration(seconds: 1));
    await fingers.move(apart: 150);
    await fingers.lift();
    expect(note.value.selection, const TextSelection.collapsed(offset: 3));
    expect(note.state.widget.focusNode.hasFocus, isTrue);
    final calls = tester.testTextInput.log.map((call) => call.method);
    expect(calls, isNot(contains('TextInput.hide')));
    expect(calls, isNot(contains('TextInput.clearClient')));
    expect(calls, isNot(contains('TextInput.show')));
  }, variant: _phones);

  testWidgets('selected words stay so, and their menu comes back', (
    tester,
  ) async {
    final note = await openOnPhone(tester, noteLines(200), 0, textScale: size);
    final spot = _at(note, 'Line 8 ');
    await tester.tapAt(spot);
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tapAt(spot);
    await tester.pumpAndSettle();
    expect(find.text('Copy'), findsOneWidget);
    final selection = note.value.selection;
    final fingers = await _land(tester, middle);
    await fingers.move(apart: 130);
    expect(find.text('Copy'), findsNothing);
    await fingers.lift();
    expect(note.value.selection, selection);
    expect(note.selectionColor, isNotNull);
    expect(find.text('Copy'), findsOneWidget);
  }, variant: _phones);

  testWidgets('and so with the first finger on the bare page over the bar', (
    tester,
  ) async {
    final note = await openOnPhone(tester, noteLines(200), 0, textScale: size);
    await tester.longPressAt(_at(note, 'Line 8 '));
    await tester.pumpAndSettle();
    final selection = note.value.selection;
    final bar = tester.getRect(find.byType(PhoneFormatBar));
    final fingers = await _land(
      tester,
      bar.topCenter - const Offset(0, 154),
      -300,
    );
    await fingers.move(apart: -220);
    await fingers.lift();
    expect(kept, hasLength(1));
    expect(size.value, lessThan(0.95));
    expect(note.value.selection, selection);
    expect(note.selectionColor, isNotNull);
  }, variant: _phones);

  testWidgets('a pinch that starts on a checkbox does not tick it', (
    tester,
  ) async {
    final note = await openOnPhone(
      tester,
      ['Packing', for (var i = 0; i < 40; i++) '- [ ] thing $i'].join('\n'),
      0,
      textScale: size,
    );
    final row = _at(note, 'thing 4').dy;
    final fingers = await _land(tester, Offset(30, row + 50));
    await fingers.move(apart: 150);
    await fingers.lift();
    expect(note.value.text, isNot(contains('[x]')));
    expect(kept, hasLength(1));
  }, variant: _phones);

  testWidgets('a note that can only be read changes size too', (tester) async {
    await openOnPhone(
      tester,
      noteLines(200),
      0,
      readOnly: true,
      textScale: size,
    );
    final fingers = await _land(tester, middle);
    await fingers.move(apart: 150);
    await fingers.lift();
    expect(kept.single, greaterThan(1.1));
  }, variant: _phones);

  for (final (name, body) in [
    ('an empty note', ''),
    ('a note shorter than the screen', 'Packing\nTent'),
  ]) {
    testWidgets('$name changes size and stays put', (tester) async {
      final note = await openOnPhone(tester, body, 0, textScale: size);
      final fingers = await _land(tester, middle);
      await fingers.move(apart: 150);
      await fingers.lift();
      expect(kept.single, greaterThan(1.1));
      expect(note.state.widget.scrollController.offset, 0);
    }, variant: _phones);
  }

  testWidgets('an open table cell stays open and its writing changes size', (
    tester,
  ) async {
    final cell = find.byKey(const ValueKey('table-cell-editor'));
    final note = await openOnPhone(
      tester,
      [
        'Packing',
        '',
        '| What | Who |',
        '| --- | --- |',
        '| Tent | Ada |',
        '| Stove | Ben |',
        '',
        for (var i = 0; i < 60; i++) 'after $i',
      ].join('\n'),
      0,
      textScale: size,
    );
    Offset tent() {
      final grid = tester
          .state<NoteEditorState>(find.byType(NoteEditor))
          .debugTableFrames
          .single;
      return Offset(
        grid.columnEdges[0] + 25,
        (grid.rowEdges[1] + grid.rowEdges[2]) / 2,
      );
    }

    await tester.tapAt(tent());
    await tester.pumpAndSettle();
    TextField field() => tester.widget<TextField>(cell);
    final font = field().style!.fontSize!;
    final caret = field().controller!.selection;

    Future<void> pinch(Offset between, double apart) async {
      final was = field().style!.fontSize!;
      final fingers = await _land(tester, between, apart);
      await fingers.move(apart: apart + 40);
      expect(cell, findsOneWidget);
      expect(field().style!.fontSize, greaterThan(was));
      await fingers.lift();
      expect(field().focusNode!.hasFocus, isTrue);
      expect(field().controller!.selection, caret);
    }

    // Clear of the table, then with a finger in the cell.
    await pinch(_at(note, 'after 3'), 80);
    await pinch(tent() + const Offset(0, 60), 120);
    expect(kept, hasLength(2));
    expect(field().style!.fontSize, closeTo(font * size.value, 0.01));
  }, variant: _phones);

  testWidgets('one finger scrolling still closes a cell and the keyboard', (
    tester,
  ) async {
    final note = await openOnPhone(
      tester,
      [
        'Packing',
        '',
        '| What | Who |',
        '| --- | --- |',
        '| Tent | Ada |',
        '',
        for (var i = 0; i < 60; i++) 'after $i',
      ].join('\n'),
      0,
      textScale: size,
    );
    final grid = tester
        .state<NoteEditorState>(find.byType(NoteEditor))
        .debugTableFrames
        .single;
    await tester.tapAt(
      Offset(
        grid.columnEdges[0] + 25,
        (grid.rowEdges[1] + grid.rowEdges[2]) / 2,
      ),
    );
    await tester.pumpAndSettle();
    final cell = find.byKey(const ValueKey('table-cell-editor'));
    expect(cell, findsOneWidget);
    final finger = await tester.startGesture(_at(note, 'after 5'));
    for (var i = 0; i < 6; i++) {
      await finger.moveBy(const Offset(0, -10));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await finger.up();
    await tester.pumpAndSettle();
    expect(cell, findsNothing);
    expect(note.state.widget.focusNode.hasFocus, isFalse);
    expect(note.state.widget.scrollController.offset, greaterThan(20));
  }, variant: _phones);

  group('beside the tabs', () {
    late List<int> turned;
    setUp(() => turned = []);

    Future<void> open(WidgetTester tester) => openOnPhone(
      tester,
      noteLines(200),
      0,
      textScale: size,
      around: (editor) => TabPages<int>(
        tabs: const [0, 1, 2],
        open: 1,
        canStart: (_) => true,
        onTurn: turned.add,
        builder: (context, tab) => tab == 1 ? editor : Text('tab $tab'),
      ),
    );

    testWidgets('a pinch across does not turn them', (tester) async {
      await open(tester);
      final left = await tester.startGesture(const Offset(170, 300));
      final right = await tester.startGesture(const Offset(230, 300));
      for (var i = 0; i < 10; i++) {
        await left.moveBy(const Offset(-10, 0));
        await right.moveBy(const Offset(10, 0));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await left.up();
      await right.up();
      await tester.pumpAndSettle();
      expect(turned, isEmpty);
      expect(kept.single, 1.8);
    }, variant: _phones);

    testWidgets('a turn under way is not a pinch', (tester) async {
      await open(tester);
      final first = await tester.startGesture(const Offset(300, 300));
      for (var i = 0; i < 10; i++) {
        await first.moveBy(const Offset(-15, 0));
        await tester.pump(const Duration(milliseconds: 16));
      }
      final second = await tester.startGesture(const Offset(150, 420));
      for (var i = 0; i < 10; i++) {
        await second.moveBy(const Offset(0, 10));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await second.up();
      await first.up();
      await tester.pumpAndSettle();
      expect(kept, isEmpty);
    }, variant: _phones);
  });

  testWidgets('on a computer two fingers change nothing', (tester) async {
    final note = await openOnPhone(tester, noteLines(200), 0, textScale: size);
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
    final row = note.rowHeight;
    final trackpad = await tester.createGesture(
      kind: PointerDeviceKind.trackpad,
    );
    await trackpad.panZoomStart(middle);
    await trackpad.panZoomUpdate(middle, scale: 1.5);
    await trackpad.panZoomEnd();
    final fingers = await _land(tester, middle);
    await fingers.move(apart: 160);
    await fingers.lift();
    expect(kept, isEmpty);
    expect(note.rowHeight, row);
  });
}
