import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ui/back_forward.dart';
import 'package:kapy_notes/ui/editor/note_field.dart';
import 'package:material_ui/material_ui.dart';

import 'support/desk.dart';
import 'test_fonts.dart';

String _note(String table) => [
  'Lisbon packing',
  for (var i = 1; i <= 20; i++) 'line before $i',
  '',
  table,
  '',
  for (var i = 1; i <= 30; i++) 'line after $i',
].join('\n');

final _table = [
  '| Item | Who | Cost |',
  '| --- | :---: | ---: |',
  for (var i = 1; i <= 12; i++) '| Thing $i | Ana | $i |',
].join('\n');

/// Wider than its frame: it scrolls sideways.
final _wide = [
  '| ${[for (var c = 1; c <= 9; c++) 'Column heading $c'].join(' | ')} |',
  '| ${List.filled(9, '---').join(' | ')} |',
  for (var r = 1; r <= 6; r++)
    '| ${[for (var c = 1; c <= 9; c++) 'cell $r.$c with words'].join(' | ')} |',
].join('\n');

void main() {
  setUpAll(loadTestFonts);

  ScrollController scrollOf(WidgetTester tester) =>
      tester.widget<NoteField>(find.byType(NoteField)).scrollController;

  /// Opens [body] with its table in the middle of the window.
  Future<Desk> open(WidgetTester tester, String body, {Size? window}) async {
    final desk = Desk(tester);
    await desk.open(body, window: window ?? const Size(640, 760));
    final scroll = scrollOf(tester);
    scroll.jumpTo(scroll.offset + desk.on('| ').dy - 150);
    await desk.settle();
    return desk;
  }

  Future<void> wheel(WidgetTester tester, Offset at, Offset delta) async {
    final pointer = TestPointer(7, PointerDeviceKind.mouse);
    await tester.sendEventToBinding(pointer.hover(at));
    await tester.sendEventToBinding(pointer.scroll(delta));
    await tester.pumpAndSettle();
  }

  Future<void> swipe(WidgetTester tester, Offset at, Offset by) async {
    final pointer = TestPointer(8, PointerDeviceKind.trackpad);
    await tester.sendEventToBinding(pointer.panZoomStart(at));
    for (var i = 1; i <= 10; i++) {
      await tester.sendEventToBinding(
        pointer.panZoomUpdate(at, pan: by * (i / 10)),
      );
      await tester.pump(const Duration(milliseconds: 16));
    }
    await tester.sendEventToBinding(pointer.panZoomEnd());
    await tester.pumpAndSettle();
  }

  /// Every place over a table, and beside it, that a pointer can be.
  Map<String, Offset> places(Desk desk) {
    final frame = desk.editor.debugTableFrames.single;
    final row = (frame.rowEdges[3] + frame.rowEdges[4]) / 2;
    final grid = frame.grid;
    return {
      'row grip': Offset(grid.left, row),
      'column grip': Offset(
        (frame.columnEdges[1] + frame.columnEdges[2]) / 2,
        grid.top,
      ),
      'cell': Offset((frame.columnEdges[1] + frame.columnEdges[2]) / 2, row),
      'border': Offset(frame.columnEdges[1], row),
      'left edge': Offset(grid.left + 2, row),
      'right edge': Offset(grid.right - 2, row),
      'left margin': Offset(grid.left - 12, row),
      'right margin': Offset(grid.right + 10, row),
      'bottom edge': Offset(grid.center.dx, grid.bottom - 1),
    };
  }

  group('the note scrolls with the pointer anywhere over a table', () {
    for (final where in [
      'row grip',
      'column grip',
      'cell',
      'border',
      'left edge',
      'right edge',
      'left margin',
      'right margin',
      'bottom edge',
    ]) {
      testWidgets('by the wheel, over its $where', (tester) async {
        final desk = await open(tester, _note(_table));
        final at = places(desk)[where]!;
        final before = scrollOf(tester).offset;
        await wheel(tester, at, const Offset(0, 120));
        expect(scrollOf(tester).offset, closeTo(before + 120, 0.5));
        await wheel(tester, at, const Offset(0, -60));
        expect(scrollOf(tester).offset, closeTo(before + 60, 0.5));
        expect(desk.text, _note(_table));
      }, variant: desktopPlatforms);

      testWidgets('by the trackpad, over its $where', (tester) async {
        final desk = await open(tester, _note(_table));
        final at = places(desk)[where]!;
        final before = scrollOf(tester).offset;
        await swipe(tester, at, const Offset(0, -120));
        expect(scrollOf(tester).offset, greaterThan(before + 60));
        final down = scrollOf(tester).offset;
        await swipe(tester, at, const Offset(0, 120));
        expect(scrollOf(tester).offset, lessThan(down - 60));
        // Nothing was picked up and moved.
        expect(desk.text, _note(_table));
        expect(desk.editor.debugTableFrames.single.rowEdges, hasLength(14));
      }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
    }

    testWidgets('and beside the writing, where there is no table', (
      tester,
    ) async {
      final desk = Desk(tester);
      await desk.open(_note(_table), window: const Size(1000, 760));
      scrollOf(tester).jumpTo(0);
      await desk.settle();
      final line = desk.on('line before 5');
      final at = Offset(line.dx - 40, line.dy);
      final before = scrollOf(tester).offset;
      await wheel(tester, at, const Offset(0, 120));
      expect(scrollOf(tester).offset, closeTo(before + 120, 0.5));
      await swipe(tester, at, const Offset(0, -120));
      expect(scrollOf(tester).offset, greaterThan(before + 180));
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
  });

  group('a sideways swipe that drifts upright still steps back', () {
    Future<List<BackForwardStep>> swipeBack(
      WidgetTester tester,
      String body, {
      required double drift,
      required bool margin,
    }) async {
      final steps = <BackForwardStep>[];
      final desk = Desk(tester);
      await desk.open(
        body,
        window: const Size(1400, 700),
        around: (editor) => BackForwardArea(
          onStep: (step) {
            steps.add(step);
            return true;
          },
          child: editor,
        ),
      );
      scrollOf(tester).jumpTo(0);
      await desk.settle();
      final line = desk.on('line before 1');
      final at = margin ? Offset(line.dx - 80, line.dy) : line;
      for (var i = 0; i < 4; i++) {
        await wheel(tester, at, Offset(-31.5, drift));
      }
      return steps;
    }

    for (final margin in [false, true]) {
      final where = margin ? 'beside the writing' : 'over the writing';
      testWidgets('on a note too short to scroll, $where', (tester) async {
        final steps = await swipeBack(
          tester,
          'Lisbon packing\nline before 1\nline before 2',
          drift: 3,
          margin: margin,
        );
        expect(steps, [BackForwardStep.back]);
      }, variant: desktopPlatforms);

      testWidgets('at the top of a long note, $where', (tester) async {
        final steps = await swipeBack(
          tester,
          _note(_table),
          drift: -3,
          margin: margin,
        );
        expect(steps, [BackForwardStep.back]);
        expect(scrollOf(tester).offset, 0);
      }, variant: desktopPlatforms);
    }
  });

  group('a table wider than its frame', () {
    testWidgets('scrolls the note under an upright wheel', (tester) async {
      final desk = await open(
        tester,
        _note(_wide),
        window: const Size(900, 600),
      );
      final frame = desk.editor.debugTableFrames.single;
      expect(frame.view, isNotNull);
      final left = frame.columnEdges.first;
      final before = scrollOf(tester).offset;
      for (final at in [
        frame.grid.center,
        Offset(frame.grid.left - 12, frame.grid.center.dy),
      ]) {
        await wheel(tester, at, const Offset(0, 40));
      }
      expect(scrollOf(tester).offset, closeTo(before + 80, 0.5));
      expect(desk.editor.debugTableFrames.single.columnEdges.first, left);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets('scrolls sideways under Shift and the wheel', (tester) async {
      final desk = await open(
        tester,
        _note(_wide),
        window: const Size(900, 600),
      );
      final frame = desk.editor.debugTableFrames.single;
      final left = frame.columnEdges.first;
      final before = scrollOf(tester).offset;
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await wheel(tester, frame.grid.center, const Offset(0, 100));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      expect(
        desk.editor.debugTableFrames.single.columnEdges.first,
        closeTo(left - 100, 0.5),
      );
      expect(scrollOf(tester).offset, before);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets('follows the stronger way a trackpad swipe goes', (
      tester,
    ) async {
      final desk = await open(
        tester,
        _note(_wide),
        window: const Size(900, 600),
      );
      final frame = desk.editor.debugTableFrames.single;
      final left = frame.columnEdges.first;
      final before = scrollOf(tester).offset;
      // Mostly sideways: the table moves, the note stays.
      await swipe(tester, frame.grid.center, const Offset(-150, -20));
      final moved = desk.editor.debugTableFrames.single.columnEdges.first;
      expect(moved, lessThan(left - 60));
      expect(scrollOf(tester).offset, before);
      // Mostly upright: the note moves, the table stays.
      await swipe(tester, frame.grid.center, const Offset(-20, -150));
      expect(scrollOf(tester).offset, greaterThan(before + 60));
      expect(desk.editor.debugTableFrames.single.columnEdges.first, moved);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
  });

  testWidgets('on a phone, an upright swipe on a grip scrolls the note', (
    tester,
  ) async {
    final desk = await open(
      tester,
      _note(_table),
      window: const Size(390, 760),
    );
    final frame = desk.editor.debugTableFrames.single;
    final row = (frame.rowEdges[3] + frame.rowEdges[4]) / 2;
    final before = scrollOf(tester).offset;
    await tester.timedDragFrom(
      Offset(frame.grid.left, row),
      const Offset(0, -200),
      const Duration(milliseconds: 300),
    );
    await tester.pumpAndSettle();
    expect(scrollOf(tester).offset, greaterThan(before + 100));
    expect(desk.text, _note(_table));
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
}
