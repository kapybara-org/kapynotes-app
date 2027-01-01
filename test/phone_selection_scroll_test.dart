// What a finger's scroll does to the words selected in a note on a phone, or
// in any other text there: nothing (KAP-1106). They stay selected and lit, with
// their handles, and the menu over them comes back once the page is still.
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/phone_keyboard.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/ui/editor/note_editor.dart';
import 'package:kapy_notes/ui/editor/phone_format_bar.dart';
import 'package:material_ui/material_ui.dart';

import 'support/note_driver.dart';
import 'support/phone_keyboard.dart';
import 'test_fonts.dart';

const _phones = TargetPlatformVariant({
  TargetPlatform.android,
  TargetPlatform.iOS,
});

final _copy = find.text('Copy');

/// Where [words] is on the screen.
Offset _at(NoteDriver note, String words) {
  final start = note.value.text.indexOf(words);
  final box = note
      .boxesFor(
        TextSelection(baseOffset: start, extentOffset: start + words.length),
      )
      .first;
  return note.toGlobal(box.toRect().center);
}

/// Just above the bar, where a long note still shows past the field's edge.
Offset _overTheBar(WidgetTester tester) =>
    tester.getRect(find.byType(PhoneFormatBar)).topCenter - const Offset(0, 4);

double _bottomOf(NoteDriver note) => note.state.box!
    .localToGlobal(note.state.box!.size.bottomLeft(Offset.zero))
    .dy;

String _selected(TextEditingValue value) =>
    value.selection.textInside(value.text);

/// Double taps at [spot], which selects the word there.
Future<void> _doubleTap(WidgetTester tester, Offset spot) async {
  await tester.tapAt(spot);
  await tester.pump(const Duration(milliseconds: 60));
  await tester.tapAt(spot);
  await tester.pumpAndSettle();
}

/// Drags a finger [by] from [from], a few points a frame, and holds it.
Future<TestGesture> _drag(WidgetTester tester, Offset from, double by) async {
  final finger = await tester.startGesture(from);
  for (var i = 0; i < 20; i++) {
    await finger.moveBy(Offset(0, by / 20));
    await tester.pump(const Duration(milliseconds: 16));
  }
  return finger;
}

/// Drags as [_drag] does, holds still so that nothing is flung, and lets go.
Future<void> _scroll(WidgetTester tester, Offset from, double by) async {
  final finger = await _drag(tester, from, by);
  await tester.pump(const Duration(milliseconds: 200));
  await finger.up();
  await _settle(tester);
}

/// Long enough for the menu to know that the page is still.
Future<void> _settle(WidgetTester tester) async {
  await tester.pumpAndSettle();
  await tester.pump(const Duration(milliseconds: 200));
  await tester.pumpAndSettle();
}

/// A list with [child] at its top, in the app's own rules for a finger.
Future<void> _openList(
  WidgetTester tester,
  Widget child, {
  ScrollPhysics? physics,
}) async {
  AppPlatform.debugTargetPlatformOverride = defaultTargetPlatform;
  addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
  await tester.pumpWidget(
    MaterialApp(
      actions: {...WidgetsApp.defaultActions, ...touchUnfocusActions},
      home: Scaffold(
        body: ListView(
          physics: physics,
          children: [
            const SizedBox(height: 100),
            child,
            for (var i = 0; i < 60; i++)
              SizedBox(height: 40, child: Text('Row $i')),
          ],
        ),
      ),
    ),
  );
}

void main() {
  setUpAll(loadTestFonts);

  const low = Offset(200, 400);

  void expectLit(NoteDriver note, String words) {
    expect(_selected(note.value), words);
    expect(note.state.widget.focusNode.hasFocus, isTrue);
    expect(note.selectionColor, isNotNull);
    expect(note.state.handlesWanted, isTrue);
  }

  group('in a note', () {
    testWidgets('a scroll keeps the words, and their menu comes back', (
      tester,
    ) async {
      final note = await openOnPhone(tester, noteLines(200), 0);
      await _doubleTap(tester, _at(note, 'Line 8 '));
      expectLit(note, 'Line');
      expect(_copy, findsOneWidget);
      tester.testTextInput.log.clear();

      final finger = await _drag(tester, low, -100);
      expectLit(note, 'Line');
      expect(_copy, findsNothing);
      await finger.up();
      await _settle(tester);
      expect(note.state.widget.scrollController.offset, greaterThan(50));
      expectLit(note, 'Line');
      expect(_copy, findsOneWidget);
      // The keyboard neither went nor came.
      final calls = tester.testTextInput.log.map((call) => call.method);
      expect(calls, isNot(contains('TextInput.hide')));
      expect(calls, isNot(contains('TextInput.clearClient')));
      expect(calls, isNot(contains('TextInput.show')));
    }, variant: _phones);

    testWidgets('words scrolled out of sight and back still copy', (
      tester,
    ) async {
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = (call.arguments as Map)['text'] as String;
          }
          return null;
        },
      );
      final note = await openOnPhone(tester, noteLines(200), 0);
      await _doubleTap(tester, _at(note, 'Line 8 '));
      for (var i = 0; i < 6; i++) {
        await _scroll(tester, low, -300);
      }
      expectLit(note, 'Line');
      expect(_copy, findsNothing);
      for (var i = 0; i < 6; i++) {
        await _scroll(tester, const Offset(200, 100), 300);
      }
      expectLit(note, 'Line');
      expect(_copy, findsOneWidget);
      await tester.tap(_copy);
      await tester.pumpAndSettle();
      expect(copied, 'Line');
    }, variant: _phones);

    testWidgets('both handles stand at the words after a long scroll, and one '
        'dragged past the edge runs the note on', (tester) async {
      final note = await openOnPhone(tester, noteLines(200), 0);
      await _doubleTap(tester, _at(note, 'Line 8 '));
      Rect handle(LayerLink link) => tester.getRect(
        find
            .descendant(
              of: find.byWidgetPredicate(
                (widget) =>
                    widget is CompositedTransformFollower &&
                    identical(widget.link, link),
              ),
              matching: find.byType(CustomPaint),
            )
            .first,
      );
      void expectHandles() {
        final box = note.boxesFor(note.value.selection).single.toRect();
        final left = handle(note.state.layout.marks.handles!.start);
        final right = handle(note.state.layout.marks.handles!.end);
        final from = note.toGlobal(box.bottomLeft);
        final to = note.toGlobal(box.bottomRight);
        expect(left.inflate(12).contains(from), isTrue, reason: '$left $from');
        expect(right.inflate(12).contains(to), isTrue, reason: '$right $to');
      }

      expectHandles();
      await _scroll(tester, low, -60);
      expectHandles();
      for (var i = 0; i < 6; i++) {
        await _scroll(tester, low, -300);
      }
      for (var i = 0; i < 6; i++) {
        await _scroll(tester, const Offset(200, 480), 300);
      }
      expectHandles();

      expect(_at(note, 'Line 8 ').dy, inInclusiveRange(60, 500));

      final scroll = note.state.widget.scrollController;
      final before = scroll.offset;
      final finger = await tester.startGesture(
        handle(note.state.layout.marks.handles!.end).center,
      );
      await finger.moveBy(const Offset(0, 40));
      await tester.pump();
      for (var i = 0; i < 60; i++) {
        await finger.moveTo(Offset(200, 560.0 + i % 2));
        await tester.pump(const Duration(milliseconds: 50));
      }
      await finger.up();
      await _settle(tester);
      expect(scroll.offset, greaterThan(before + 60));
      expect(_selected(note.value).split('\n').length, greaterThan(10));
      expect(note.state.widget.focusNode.hasFocus, isTrue);
      expect(_copy, findsOneWidget);
    }, variant: _phones);

    testWidgets('a menu already put away stays away', (tester) async {
      final note = await openOnPhone(tester, noteLines(200), 0);
      await _doubleTap(tester, _at(note, 'Line 8 '));
      note.state.hideToolbar(false);
      await tester.pumpAndSettle();
      await _scroll(tester, low, -100);
      expectLit(note, 'Line');
      expect(_copy, findsNothing);
    }, variant: _phones);

    testWidgets('a tap elsewhere lets the words go', (tester) async {
      final note = await openOnPhone(tester, noteLines(200), 0);
      await _doubleTap(tester, _at(note, 'Line 8 '));
      await _scroll(tester, low, -100);
      await tester.tapAt(_at(note, 'Line 14'));
      await _settle(tester);
      expect(note.value.selection.isCollapsed, isTrue);
      expect(_copy, findsNothing);
    }, variant: _phones);

    testWidgets('on a line over the bar, a scroll keeps the words and '
        'a tap puts the caret there', (tester) async {
      final note = await openOnPhone(tester, noteLines(200), 0);
      final spot = _overTheBar(tester);
      expect(spot.dy, greaterThan(_bottomOf(note)));
      await _doubleTap(tester, _at(note, 'Line 8 '));
      await _scroll(tester, spot, -100);
      expect(note.state.widget.scrollController.offset, greaterThan(50));
      expectLit(note, 'Line');
      expect(_copy, findsOneWidget);
      final position = note.state.positionAt(spot);
      await tester.tapAt(spot);
      await _settle(tester);
      expect(note.state.widget.focusNode.hasFocus, isTrue);
      expect(note.value.selection, TextSelection.fromPosition(position));
      final caret = note.toGlobal(note.caretRect(position).bottomCenter);
      expect(caret.dy, lessThanOrEqualTo(_bottomOf(note)));
      expect(_copy, findsNothing);
    }, variant: _phones);

    testWidgets('past the last line, a tap over the bar puts the keyboard '
        'away', (tester) async {
      final note = await openOnPhone(tester, noteLines(3), 0);
      final bare = _overTheBar(tester);
      expect(note.state.showsLineAt(bare), isFalse);
      await _doubleTap(tester, _at(note, 'Line 2 '));
      expectLit(note, 'Line');
      await tester.tapAt(bare);
      await _settle(tester);
      expect(note.state.widget.focusNode.hasFocus, isFalse);
      expect(note.selectionColor, isNull);
      expect(_copy, findsNothing);
    }, variant: _phones);

    Future<void> stopFling(WidgetTester tester, {required bool overBar}) async {
      final note = await openOnPhone(tester, noteLines(200), 0);
      final spot = overBar ? _overTheBar(tester) : low;
      await _doubleTap(tester, _at(note, 'Line 8 '));
      final selection = note.value.selection;
      await tester.flingFrom(spot, const Offset(0, -200), 3000);
      await tester.pump(const Duration(milliseconds: 100));
      final scroll = note.state.widget.scrollController;
      expect(scroll.position.isScrollingNotifier.value, isTrue);
      final before = scroll.offset;
      await tester.tapAt(spot);
      final stopped = scroll.offset;
      expect(stopped, before);
      await _settle(tester);
      expect(scroll.offset, stopped);
      expect(note.value.selection, selection);
      expectLit(note, 'Line');
    }

    testWidgets(
      'a tap on a line over the bar that stops a fling keeps the words',
      (tester) => stopFling(tester, overBar: true),
      variant: _phones,
    );

    testWidgets(
      'a tap in the field that stops a fling keeps the words',
      (tester) => stopFling(tester, overBar: false),
      variant: _phones,
    );

    testWidgets('with only the caret, a scroll puts the keyboard away', (
      tester,
    ) async {
      final note = await openOnPhone(tester, noteLines(200), 3);
      await _scroll(tester, low, -100);
      expect(note.state.widget.focusNode.hasFocus, isFalse);
    }, variant: _phones);

    testWidgets('words in the title stay too', (tester) async {
      final note = await openOnPhone(tester, 'Packing\n${noteLines(200)}', 0);
      await _doubleTap(tester, _at(note, 'Packing'));
      await _scroll(tester, low, -60);
      expectLit(note, 'Packing');
    }, variant: _phones);

    testWidgets('and in a note that can only be read', (tester) async {
      final note = await openOnPhone(tester, noteLines(200), 0, readOnly: true);
      await _doubleTap(tester, _at(note, 'Line 8 '));
      expect(_copy, findsOneWidget);
      await _scroll(tester, low, -100);
      expectLit(note, 'Line');
      expect(_copy, findsOneWidget);
    }, variant: _phones);
  });

  group('on a computer, words stay through a scroll', () {
    Future<void> check(
      WidgetTester tester,
      Future<void> Function(NoteDriver note) scroll,
    ) async {
      final note = await openOnPhone(tester, noteLines(200), 0);
      final start = note.value.text.indexOf('Line 8 ');
      note.state.userUpdateTextEditingValue(
        note.value.copyWith(
          selection: TextSelection(baseOffset: start, extentOffset: start + 6),
        ),
        SelectionChangedCause.drag,
      );
      await tester.pumpAndSettle();
      await scroll(note);
      await _settle(tester);
      expect(note.state.widget.scrollController.offset, greaterThan(20));
      expect(_selected(note.value), 'Line 8');
      expect(note.state.widget.focusNode.hasFocus, isTrue);
      expect(note.selectionColor, isNotNull);
    }

    testWidgets('of the wheel', (tester) async {
      await check(tester, (note) async {
        final mouse = TestPointer(1, PointerDeviceKind.mouse)..hover(low);
        await tester.sendEventToBinding(mouse.scroll(const Offset(0, 100)));
      });
    }, variant: TargetPlatformVariant.desktop());

    testWidgets('of a trackpad', (tester) async {
      await check(tester, (note) async {
        final fingers = await tester.createGesture(
          kind: PointerDeviceKind.trackpad,
        );
        await fingers.panZoomStart(low);
        for (var i = 1; i <= 10; i++) {
          await fingers.panZoomUpdate(low, pan: Offset(0, -10.0 * i));
          await tester.pump(const Duration(milliseconds: 16));
        }
        await fingers.panZoomEnd();
      });
    }, variant: TargetPlatformVariant.desktop());

    testWidgets('of a finger on its screen', (tester) async {
      await check(tester, (note) => _scroll(tester, low, -100));
    }, variant: TargetPlatformVariant.desktop());

    testWidgets('of the scroll bar', (tester) async {
      await check(tester, (note) async {
        // The bar can be taken hold of only while it shows, as the wheel
        // makes it.
        final wheel = TestPointer(1, PointerDeviceKind.mouse)..hover(low);
        await tester.sendEventToBinding(wheel.scroll(const Offset(0, 10)));
        await tester.pump(const Duration(milliseconds: 400));
        final scroll = note.state.widget.scrollController;
        final before = scroll.offset;
        final paint = find
            .byWidgetPredicate(
              (widget) =>
                  widget is CustomPaint &&
                  widget.foregroundPainter is ScrollbarPainter,
            )
            .first;
        final painter =
            tester.widget<CustomPaint>(paint).foregroundPainter!
                as ScrollbarPainter;
        final size = tester.getSize(paint);
        final thumb =
            [
              for (var y = 0.0; y < size.height; y++) Offset(size.width - 4, y),
            ].firstWhere(
              (at) => painter.hitTestOnlyThumbInteractive(
                at,
                PointerDeviceKind.mouse,
              ),
            );
        final mouse = await tester.startGesture(
          tester.getTopLeft(paint) + thumb + const Offset(0, 6),
          kind: PointerDeviceKind.mouse,
        );
        // Held long enough for a press on the words to move the caret.
        await tester.pump(const Duration(milliseconds: 200));
        for (var i = 0; i < 5; i++) {
          await mouse.moveBy(const Offset(0, 6));
          await tester.pump(const Duration(milliseconds: 16));
        }
        await mouse.up();
        expect(scroll.offset, greaterThan(before));
      });
    }, variant: TargetPlatformVariant.desktop());
  });

  group('in a table cell', () {
    final cell = find.byKey(const ValueKey('table-cell-editor'));
    TextField field(WidgetTester tester) => tester.widget<TextField>(cell);

    Future<NoteDriver> openInCell(WidgetTester tester) async {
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
      );
      final grid = tester
          .state<NoteEditorState>(find.byType(NoteEditor))
          .debugTableFrames
          .single;
      final at = Offset(
        grid.columnEdges[0] + 25,
        (grid.rowEdges[1] + grid.rowEdges[2]) / 2,
      );
      await tester.tapAt(at);
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 1));
      await _doubleTap(tester, at);
      expect(_selected(field(tester).controller!.value), 'Tent');
      return note;
    }

    testWidgets('a scroll from outside the table keeps the words', (
      tester,
    ) async {
      final note = await openInCell(tester);
      await _scroll(tester, low, -60);
      expect(note.state.widget.scrollController.offset, greaterThan(20));
      expect(_selected(field(tester).controller!.value), 'Tent');
      expect(field(tester).focusNode!.hasFocus, isTrue);
    }, variant: _phones);

    testWidgets(
      'a tap that stops a fling leaves the cell and its words alone',
      (tester) async {
        final note = await openInCell(tester);
        final scroll = note.state.widget.scrollController;
        await tester.flingFrom(low, const Offset(0, -60), 1000);
        await tester.pump(const Duration(milliseconds: 30));
        expect(scroll.position.isScrollingNotifier.value, isTrue);
        await tester.tapAt(low);
        final stopped = scroll.offset;
        await _settle(tester);
        expect(scroll.offset, stopped);
        expect(_selected(field(tester).controller!.value), 'Tent');
        expect(field(tester).focusNode!.hasFocus, isTrue);
      },
      variant: _phones,
    );

    testWidgets('and so does one from the bare page over the bar, where a tap '
        'closes the cell', (tester) async {
      final note = await openInCell(tester);
      final bare = _overTheBar(tester);
      expect(bare.dy, greaterThan(_bottomOf(note)));
      await _scroll(tester, bare, -60);
      expect(note.state.widget.scrollController.offset, greaterThan(20));
      expect(_selected(field(tester).controller!.value), 'Tent');
      expect(field(tester).focusNode!.hasFocus, isTrue);
      await tester.tapAt(bare);
      await _settle(tester);
      expect(cell, findsNothing);
    }, variant: _phones);

    testWidgets('a tap outside the table still closes the cell', (
      tester,
    ) async {
      final note = await openInCell(tester);
      await tester.tapAt(_at(note, 'after 3'));
      await _settle(tester);
      expect(cell, findsNothing);
    }, variant: _phones);

    testWidgets('and so does a press held there', (tester) async {
      final note = await openInCell(tester);
      await tester.longPressAt(_at(note, 'after 3'));
      await _settle(tester);
      expect(cell, findsNothing);
      expect(note.state.widget.focusNode.hasFocus, isTrue);
      // On iOS a press held in a note being written in moves the caret.
      expect(
        _selected(note.value),
        defaultTargetPlatform == TargetPlatform.iOS ? '' : 'after',
      );
    }, variant: _phones);
  });

  group('in text outside a note', () {
    for (final (name, readOnly) in [('only read', true), ('in a box', false)]) {
      testWidgets('$name, a scroll keeps the words and a tap lets them go', (
        tester,
      ) async {
        final text = TextEditingController(text: 'Pack the tent');
        final focus = FocusNode();
        addTearDown(text.dispose);
        addTearDown(focus.dispose);
        await _openList(
          tester,
          TextField(controller: text, focusNode: focus, readOnly: readOnly),
        );
        final words = tester.getTopLeft(find.byType(EditableText));
        await _doubleTap(tester, words + const Offset(20, 10));
        expect(_selected(text.value), 'Pack');
        await _scroll(tester, low, -60);
        expect(_selected(text.value), 'Pack');
        expect(focus.hasFocus, isTrue);
        await tester.tapAt(low);
        await _settle(tester);
        expect(focus.hasFocus, isFalse);
      }, variant: _phones);
    }

    testWidgets('a button that asks for another box gets it the keyboard', (
      tester,
    ) async {
      final text = TextEditingController(text: 'Pack the tent');
      final focus = FocusNode();
      final other = FocusNode();
      addTearDown(text.dispose);
      addTearDown(focus.dispose);
      addTearDown(other.dispose);
      await _openList(
        tester,
        Column(
          children: [
            TextField(controller: text, focusNode: focus),
            TextField(focusNode: other),
            TextButton(
              onPressed: other.requestFocus,
              child: const Text('Next'),
            ),
          ],
        ),
        // Where nothing scrolls, the button wins the finger as it lands and
        // acts as soon as it lifts.
        physics: const NeverScrollableScrollPhysics(),
      );
      final words = tester.getTopLeft(find.byType(EditableText).first);
      await _doubleTap(tester, words + const Offset(20, 10));
      expect(_selected(text.value), 'Pack');
      expect(focus.hasFocus, isTrue);
      await tester.tap(find.text('Next'));
      await _settle(tester);
      expect(focus.hasFocus, isFalse);
      expect(other.hasFocus, isTrue);
      expect(tester.testTextInput.isVisible, isTrue);
    }, variant: _phones);

    testWidgets('a box with only a caret closes its keyboard at the touch', (
      tester,
    ) async {
      final focus = FocusNode();
      addTearDown(focus.dispose);
      await _openList(tester, TextField(focusNode: focus));
      focus.requestFocus();
      await tester.pumpAndSettle();
      final finger = await tester.startGesture(low);
      await tester.pumpAndSettle();
      expect(focus.hasFocus, isFalse);
      await finger.up();
    }, variant: _phones);

    testWidgets('an answer keeps the words through a scroll', (tester) async {
      String? words;
      await _openList(
        tester,
        SelectionArea(
          onSelectionChanged: (content) => words = content?.plainText,
          child: const Text('Pack the tent'),
        ),
      );
      final at = tester.getTopLeft(find.text('Pack the tent'));
      await tester.longPressAt(at + const Offset(20, 8));
      await tester.pumpAndSettle();
      expect(words, 'Pack');
      await _scroll(tester, low, -60);
      expect(words, 'Pack');
      expect(_copy, findsOneWidget);
    }, variant: _phones);
  });
}
