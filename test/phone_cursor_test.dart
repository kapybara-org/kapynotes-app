// Moving the caret from a phone's keyboard, as in any other editor.
//
// On an iPhone or iPad, the space bar held, or two fingers on an iPad's
// keyboard, turn the keyboard into a trackpad, and the platform sends the
// moves through TextInputClient.updateFloatingCursor. The note's field moves
// a caret over the note and puts the caret where it is let go, as
// EditableText does.
//
// On Android, Gboard's and Samsung Keyboard's space-bar swipe and Gboard's
// swipe left from delete set the selection through the input connection,
// which reaches the field as deltas against the window it was sent, and a
// keyboard's arrow keys come as key events.
import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoColors;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ui/editor/note_editor.dart';
import 'package:kapy_notes/ui/editor/note_field.dart';
import 'package:kapy_notes/ui/kapy_cursor_peek.dart';

import 'support/note_driver.dart';
import 'support/phone_keyboard.dart';
import 'test_fonts.dart';

/// Sends the field the floating cursor's [state], as the iOS engine does
/// from the keyboard's trackpad, with an update's point [at], measured from
/// where the move started.
Future<void> _float(
  WidgetTester tester,
  FloatingCursorDragState state, [
  Offset at = Offset.zero,
]) async {
  final client =
      tester.testTextInput.log
              .lastWhere((call) => call.method == 'TextInput.setClient')
              .arguments[0]
          as int;
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    SystemChannels.textInput.name,
    SystemChannels.textInput.codec.encodeMethodCall(
      MethodCall('TextInputClient.updateFloatingCursor', [
        client,
        'FloatingCursorDragState.${state.name.toLowerCase()}',
        {'X': at.dx, 'Y': at.dy},
      ]),
    ),
    (_) {},
  );
  await tester.pump();
}

/// Lets go of the floating cursor and lets it settle.
Future<void> _letGo(WidgetTester tester) async {
  await _float(tester, FloatingCursorDragState.End);
  await tester.pumpAndSettle();
}

/// The place in the note under [local], a point in the field.
int _under(NoteDriver driver, Offset local) =>
    driver.state.positionAt(driver.toGlobal(local)).offset;

void main() {
  setUpAll(loadTestFonts);

  testWidgets('a held space bar walks the caret across lines and lands it '
      'where it is let go', (tester) async {
    const body = 'Trip\nFirst line of words\nSecond line of words\nThird';
    final driver = await openOnPhone(tester, body, body.indexOf('First'));
    final start = driver.caretRect(driver.value.selection.extent);
    final row = driver.rowHeight;

    await _float(tester, FloatingCursorDragState.Start);
    expect(driver.state.floatingCaret, isNotNull);
    await _float(tester, FloatingCursorDragState.Update, const Offset(30, 0));
    await _float(tester, FloatingCursorDragState.Update, Offset(60, row));
    // Only the floating caret moves until it is let go.
    expect(driver.value.selection.baseOffset, body.indexOf('First'));
    final floating = driver.state.floatingCaret!;
    expect(floating.center.dx, closeTo(start.center.dx + 60, 1));
    expect(floating.center.dy, closeTo(start.center.dy + row, 2));
    final aim = _under(
      driver,
      Offset(start.center.dx + 60, start.center.dy + row),
    );
    expect(
      aim,
      inExclusiveRange(body.indexOf('Second'), body.indexOf('\nThird')),
    );
    expect(aim, isNot(body.indexOf('Second')));

    await _letGo(tester);
    expect(driver.state.floatingCaret, isNull);
    expect(driver.value.selection.baseOffset, aim);
  }, variant: iOS);

  testWidgets('the floating caret is drawn bigger, over a grey caret at its '
      'place, and settles onto the place when let go', (tester) async {
    final body = noteLines(6);
    final driver = await openOnPhone(tester, body, body.indexOf('Line 2'));
    final caret = driver.caretRect(driver.value.selection.extent);
    await _float(tester, FloatingCursorDragState.Start);
    // Over the caret, the grey caret stays hidden under it.
    expect(driver.state.layout.marks.caretColor, isNull);
    final floating = driver.state.floatingCaret!;
    expect(floating.width, closeTo(caret.width + 1, 0.01));
    expect(floating.height, closeTo(caret.height + 2, 0.5));

    await _float(tester, FloatingCursorDragState.Update, const Offset(300, 3));
    final marks = driver.state.layout.marks;
    final place = _under(driver, driver.state.floatingCaret!.center);
    expect(marks.selection.baseOffset, place);
    expect(
      marks.caretColor,
      CupertinoColors.inactiveGray.darkColor,
      reason: 'the caret at the place is grey, as TextField has it',
    );

    final from = driver.state.floatingCaret!;
    final to = driver.caretRect(TextPosition(offset: place));
    await _float(tester, FloatingCursorDragState.End);
    await tester.pump(const Duration(milliseconds: 60));
    final settling = driver.state.floatingCaret!;
    expect(settling.width, lessThan(from.width));
    expect(settling.left, inExclusiveRange(to.left - 1, from.left));
    expect(driver.state.layout.marks.caretColor, isNull);
    expect(driver.value.selection.baseOffset, body.indexOf('Line 2'));
    await tester.pumpAndSettle();
    expect(driver.state.floatingCaret, isNull);
    expect(driver.value.selection.baseOffset, place);
    expect(driver.state.layout.marks.caretColor, isNotNull);
  }, variant: iOS);

  testWidgets('pushed past the bottom of the text in view, the floating '
      'caret scrolls the note, and stops when it comes back', (tester) async {
    final body = noteLines(120);
    final driver = await openOnPhone(tester, body, body.indexOf('Line 3 '));
    final scroll = tester.widget<NoteField>(noteField).scrollController;
    final opened = scroll.offset;

    await _float(tester, FloatingCursorDragState.Start);
    await _float(tester, FloatingCursorDragState.Update, const Offset(0, 900));
    final pinned = driver.state.floatingCaret!;
    expect(pinned.bottom, lessThanOrEqualTo(driver.size.height + 6));
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    final scrolled = scroll.offset;
    expect(scrolled, greaterThan(opened + driver.rowHeight * 4));
    expect(driver.state.floatingCaret!.top, closeTo(pinned.top, 0.01));

    // A move back stops the note, and the next moves the caret.
    await _float(tester, FloatingCursorDragState.Update, const Offset(0, 880));
    final stopped = scroll.offset;
    await tester.pump(const Duration(milliseconds: 200));
    expect(scroll.offset, stopped);
    expect(driver.state.floatingCaret!.top, closeTo(pinned.top, 0.01));
    await _float(tester, FloatingCursorDragState.Update, const Offset(0, 860));
    expect(driver.state.floatingCaret!.top, closeTo(pinned.top - 20, 0.01));

    final aim = _under(driver, driver.state.floatingCaret!.center);
    await _letGo(tester);
    expect(driver.value.selection.baseOffset, aim);
    final line = RegExp(
      r'Line (\d+)',
    ).allMatches(body.substring(0, aim + 1)).last.group(1)!;
    expect(int.parse(line), greaterThan(12));
    final caret = driver.caretRect(driver.value.selection.extent);
    expect(caret.top, greaterThanOrEqualTo(0));
    expect(caret.bottom, lessThanOrEqualTo(driver.size.height));
  }, variant: iOS);

  testWidgets('pushed past the top, it scrolls the note back up to its '
      'start', (tester) async {
    final body = noteLines(120);
    final driver = await openOnPhone(tester, body, body.indexOf('Line 100 '));
    final scroll = tester.widget<NoteField>(noteField).scrollController;
    final from = scroll.offset;
    expect(from, greaterThan(0));

    await _float(tester, FloatingCursorDragState.Start);
    await _float(
      tester,
      FloatingCursorDragState.Update,
      const Offset(-400, -1200),
    );
    for (var i = 0; i < 600 && scroll.offset > 0; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(scroll.offset, 0);
    await _letGo(tester);
    expect(driver.value.selection.baseOffset, lessThan(body.indexOf('Line 2')));
  }, variant: iOS);

  testWidgets('a move back from past the end of a row moves the caret at '
      'once', (tester) async {
    const body = 'Trip\nShort\nA longer line of words';
    final driver = await openOnPhone(tester, body, body.indexOf('Short'));
    await _float(tester, FloatingCursorDragState.Start);
    await _float(tester, FloatingCursorDragState.Update, const Offset(600, 0));
    final edge = driver.state.floatingCaret!.left;
    expect(edge, lessThanOrEqualTo(driver.columnWidth + 5));
    await _float(tester, FloatingCursorDragState.Update, const Offset(580, 0));
    expect(driver.state.floatingCaret!.left, closeTo(edge, 0.01));
    await _float(tester, FloatingCursorDragState.Update, const Offset(560, 0));
    expect(driver.state.floatingCaret!.left, closeTo(edge - 20, 0.01));
  }, variant: iOS);

  testWidgets('let go over a table or a heading\'s hidden mark, the caret '
      'lands outside them', (tester) async {
    const body =
        'Trip\nBefore the table\n| Item | Cost |\n|---|---|\n| Tea | 4 |\n'
        '| Cake | 6 |\nAfter the table\n## Plans\nLast line';
    final table = (start: body.indexOf('| Item'), end: body.indexOf('\nAfter'));
    final driver = await openOnPhone(tester, body, body.indexOf('Before'));
    final row = driver.rowHeight;
    final before = driver.caretRect(driver.value.selection.extent);
    final tableTop = driver.state.caretRectAt(
      TextPosition(offset: body.indexOf('| Tea')),
    )!;

    await _float(tester, FloatingCursorDragState.Start);
    await _float(
      tester,
      FloatingCursorDragState.Update,
      Offset(60, tableTop.center.dy - before.center.dy),
    );
    await _letGo(tester);
    final inTable = driver.value.selection.baseOffset;
    expect(
      inTable <= table.start || inTable >= table.end,
      isTrue,
      reason: 'the caret landed at $inTable, inside the table',
    );

    final heading = body.indexOf('## Plans');
    driver.state.userUpdateTextEditingValue(
      driver.value.copyWith(
        selection: TextSelection.collapsed(offset: body.indexOf('Last')),
      ),
      SelectionChangedCause.tap,
    );
    await tester.pumpAndSettle();
    await _float(tester, FloatingCursorDragState.Start);
    await _float(tester, FloatingCursorDragState.Update, Offset(-300, -row));
    await _letGo(tester);
    expect(driver.value.selection.baseOffset, heading + 3);
  }, variant: iOS);

  testWidgets('Kapy never peeks at the caret left behind while the floating '
      'caret moves, and peeks where it landed once all is still', (
    tester,
  ) async {
    final body = noteLines(6);
    var today = 20000;
    final driver = await openOnPhone(
      tester,
      body,
      body.indexOf('Line 2'),
      kapyPeekToday: () => today,
    );
    final peek = find.byKey(KapyCursorPeek.overlayKey);
    await tester.pump(NoteEditor.kapyPeekIdleDelay);
    await tester.pump();
    expect(peek, findsOneWidget);
    // A new day, so Kapy may peek once more.
    today++;

    await _float(tester, FloatingCursorDragState.Start);
    await tester.pump();
    expect(peek, findsNothing);
    await _float(tester, FloatingCursorDragState.Update, const Offset(40, 0));
    // Held still on the trackpad far longer than Kapy waits.
    await tester.pump(NoteEditor.kapyPeekIdleDelay * 2);
    await tester.pump();
    expect(peek, findsNothing);

    await _letGo(tester);
    expect(driver.value.selection.baseOffset, isNot(body.indexOf('Line 2')));
    await tester.pump(NoteEditor.kapyPeekIdleDelay);
    await tester.pump();
    expect(peek, findsOneWidget);
  }, variant: iOS);

  testWidgets('a selection the keyboard makes meanwhile is kept when the '
      'floating caret is let go, as two fingers on an iPad make one', (
    tester,
  ) async {
    final body = noteLines(6);
    final driver = await openOnPhone(tester, body, body.indexOf('Line 2'));
    await _float(tester, FloatingCursorDragState.Start);
    await _float(tester, FloatingCursorDragState.Update, const Offset(40, 0));
    final selected = TextSelection(
      baseOffset: body.indexOf('Line 2'),
      extentOffset: body.indexOf('Line 2') + 4,
    );
    driver.state.userUpdateTextEditingValue(
      driver.value.copyWith(selection: selected),
      SelectionChangedCause.keyboard,
    );
    await tester.pump();
    expect(driver.state.floatingCaret, isNull);
    await _letGo(tester);
    expect(driver.value.selection, selected);
  }, variant: iOS);
  testWidgets('iOS is told where each character in view is drawn, in the '
      'window it holds, so that its trackpad measures from the caret', (
    tester,
  ) async {
    // About 2,600 characters, so that the window starts inside the note.
    final body = noteLines(130);
    final caret = body.indexOf('Line 120 ') + 5;
    final driver = await openOnPhone(tester, body, caret);
    await tester.pump();
    final state =
        tester.testTextInput.log
                .lastWhere((call) => call.method == 'TextInput.setEditingState')
                .arguments
            as Map;
    final windowStart = caret - (state['selectionBase'] as int);
    expect(windowStart, greaterThan(0));
    final rects = [
      for (final rect
          in tester.testTextInput.log
                  .lastWhere(
                    (call) => call.method == 'TextInput.setSelectionRects',
                  )
                  .arguments
              as List)
        (rect as List).cast<num>(),
    ];
    final positions = [for (final rect in rects) rect[4].toInt()];
    expect(positions, orderedEquals([...positions]..sort()));
    final at = rects.firstWhere((rect) => rect[4] == caret - windowStart);
    final caretRect = driver.caretRect(TextPosition(offset: caret));
    expect(at[0], closeTo(caretRect.left, 3));
    expect(at[1] + at[3] / 2, closeTo(caretRect.center.dy, 3));
    // Only the rows in view.
    final field = driver.size;
    for (final rect in rects) {
      expect(rect[1] + rect[3], greaterThan(0));
      expect(rect[1], lessThan(field.height));
    }
  }, variant: iOS);

  testWidgets('Android is told no character places', (tester) async {
    await openOnPhone(tester, noteLines(20), 5);
    expect(
      tester.testTextInput.log.where(
        (call) => call.method == 'TextInput.setSelectionRects',
      ),
      isEmpty,
    );
  }, variant: android);

  testWidgets('Gboard\'s space-bar swipe walks the caret a character at a '
      'time through a long note, past where the window moves, and back', (
    tester,
  ) async {
    // About 13,000 characters, three windows' worth.
    final body = noteLines(600);
    final from = body.indexOf('Line 300 ');
    final driver = await openOnPhone(tester, body, from);
    final platform = PhonePlatform(tester);
    final windows = {platform.windowStart};
    for (var i = 1; i <= 1700; i++) {
      await platform.select(1);
      windows.add(platform.windowStart);
    }
    expect(driver.value.text, body);
    expect(
      driver.value.selection,
      TextSelection.collapsed(offset: from + 1700),
    );
    expect(windows.length, greaterThan(1), reason: 'the window moved');
    for (var i = 1; i <= 1700; i++) {
      await platform.select(-1);
    }
    expect(driver.value.text, body);
    expect(driver.value.selection, TextSelection.collapsed(offset: from));
  }, variant: android);

  testWidgets('Gboard\'s swipe left from delete selects back from the caret, '
      'and letting go deletes what it selected', (tester) async {
    final body = noteLines(40);
    final caret = body.indexOf(' of the note', body.indexOf('Line 20 '));
    final driver = await openOnPhone(tester, body, caret);
    final platform = PhonePlatform(tester);
    await platform.select(-7, extend: true);
    await platform.select(-12, extend: true);
    expect(
      driver.value.selection,
      TextSelection(baseOffset: caret, extentOffset: caret - 19),
    );
    await platform.deleteSelection();
    expect(driver.value.text, body.replaceRange(caret - 19, caret, ''));
    expect(driver.value.selection, TextSelection.collapsed(offset: caret - 19));
  }, variant: android);

  testWidgets('a keyboard\'s arrow keys move the caret on an Android phone', (
    tester,
  ) async {
    final body = noteLines(10);
    final caret = body.indexOf('Line 3 ') + 2;
    final driver = await openOnPhone(tester, body, caret);
    await tester.sendKeyEvent(
      LogicalKeyboardKey.arrowRight,
      platform: 'android',
    );
    await tester.pump();
    expect(driver.value.selection.baseOffset, caret + 1);
    await tester.sendKeyEvent(
      LogicalKeyboardKey.arrowLeft,
      platform: 'android',
    );
    await tester.sendKeyEvent(
      LogicalKeyboardKey.arrowLeft,
      platform: 'android',
    );
    await tester.pump();
    expect(driver.value.selection.baseOffset, caret - 1);
    await tester.sendKeyEvent(
      LogicalKeyboardKey.arrowDown,
      platform: 'android',
    );
    await tester.pump();
    final line4 = body.indexOf('Line 4 ');
    expect(
      driver.value.selection.baseOffset,
      inInclusiveRange(line4, line4 + 3),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp, platform: 'android');
    await tester.pump();
    expect(driver.value.selection.baseOffset, caret - 1);
    expect(driver.value.text, body);
  }, variant: android);
}
