import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/ui/pill_scroller.dart';
import 'package:material_ui/material_ui.dart';

const _rowWidth = 300.0;
const _pillWidth = 100.0;

final _row = find.byType(PillScroller);

Finder _pill(int index) => find.byKey(ValueKey('pill-$index'));

/// A row of [count] pills, 100 px each, in a page that scrolls up and down.
/// The page is the list behind the row, where a wheel goes once the row has
/// nothing more to scroll to.
Future<List<int>> _show(
  WidgetTester tester, {
  int count = 10,
  bool mouseDrag = true,
}) async {
  final pressed = <int>[];
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: ListView(
          children: [
            const SizedBox(height: 200),
            SizedBox(
              width: _rowWidth,
              height: 40,
              child: PillScroller(
                scrollKey: const ValueKey('pills'),
                mouseDrag: mouseDrag,
                children: [
                  for (var i = 0; i < count; i++)
                    SizedBox(
                      width: _pillWidth,
                      child: TextButton(
                        key: ValueKey('pill-$i'),
                        onPressed: () => pressed.add(i),
                        style: const ButtonStyle(
                          mouseCursor: WidgetStatePropertyAll(
                            SystemMouseCursors.click,
                          ),
                        ),
                        child: Text('Pill $i'),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 3000),
          ],
        ),
      ),
    ),
  );
  return pressed;
}

ScrollPosition _scroll(WidgetTester tester) => tester
    .state<ScrollableState>(
      find.descendant(of: _row, matching: find.byType(Scrollable)),
    )
    .position;

double _offset(WidgetTester tester) => _scroll(tester).pixels;

double _page(WidgetTester tester) => tester
    .state<ScrollableState>(find.byType(Scrollable).first)
    .position
    .pixels;

Future<TestGesture> _mouse(WidgetTester tester, Offset at) async {
  final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
  await mouse.addPointer(location: at);
  addTearDown(mouse.removePointer);
  return mouse;
}

Future<void> _wheel(WidgetTester tester, Offset delta) async {
  final pointer = TestPointer(7, PointerDeviceKind.mouse, 7);
  await tester.sendEventToBinding(pointer.hover(tester.getCenter(_row)));
  await tester.sendEventToBinding(pointer.scroll(delta));
  await tester.pump();
}

/// The two-finger swipe of a trackpad, in the steps a hand makes.
Future<void> _swipe(WidgetTester tester, Offset travel, {int steps = 8}) async {
  final swipe = await tester.createGesture(kind: PointerDeviceKind.trackpad);
  final at = tester.getCenter(_row);
  await swipe.panZoomStart(at);
  for (var i = 1; i <= steps; i++) {
    await swipe.panZoomUpdate(
      at,
      pan: travel * (i / steps),
      timeStamp: Duration(milliseconds: 10 * i),
    );
  }
  await swipe.panZoomEnd(timeStamp: Duration(milliseconds: 10 * (steps + 1)));
  await tester.pumpAndSettle();
}

/// The alpha of the row at its left and right edge, where a fade shows.
Future<({int left, int right})> _edges(WidgetTester tester) async {
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(const ValueKey('edges')),
  );
  return (await tester.runAsync(() async {
    final image = await boundary.toImage();
    final data = (await image.toByteData())!;
    int alpha(int x) => data.getUint8((20 * image.width + x) * 4 + 3);
    return (left: alpha(0), right: alpha(image.width - 1));
  }))!;
}

/// A test on each desktop platform, for Flutter and for the app.
void _onDesktops(
  String description,
  Future<void> Function(WidgetTester tester) body,
) => testWidgets(description, (tester) async {
  AppPlatform.debugTargetPlatformOverride = defaultTargetPlatform;
  addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
  await body(tester);
}, variant: TargetPlatformVariant.desktop());

Widget _swatches(int count) => MaterialApp(
  home: Center(
    child: RepaintBoundary(
      key: const ValueKey('edges'),
      child: SizedBox(
        width: _rowWidth,
        height: 40,
        child: PillScroller(
          children: [
            for (var i = 0; i < count; i++)
              Container(width: _pillWidth, color: const Color(0xFFFF0000)),
          ],
        ),
      ),
    ),
  ),
);

void main() {
  _onDesktops('a wheel that turns mostly up and down, with a little '
      'sideways in it, scrolls the row by its up and down', (tester) async {
    await _show(tester);
    await _wheel(tester, const Offset(3, 60));
    expect(_offset(tester), 60);
    expect(_page(tester), 0);

    _scroll(tester).jumpTo(_scroll(tester).maxScrollExtent);
    await tester.pump();
    await _wheel(tester, const Offset(3, 60));
    expect(_offset(tester), _scroll(tester).maxScrollExtent);
    expect(_page(tester), 60, reason: 'at its end the page takes it');
  });

  _onDesktops('a mouse drag scrolls the row, and the row stops at its '
      'ends', (tester) async {
    await _show(tester);
    final mouse = await _mouse(tester, tester.getCenter(_row));
    await mouse.down(tester.getCenter(_row));
    await mouse.moveBy(const Offset(-100, 0));
    await tester.pump();
    expect(_offset(tester), 100, reason: 'the row follows the pointer');
    await mouse.moveBy(const Offset(-300, 0));
    await mouse.up();
    await tester.pumpAndSettle();
    expect(_offset(tester), _scroll(tester).maxScrollExtent);

    await mouse.down(tester.getCenter(_row));
    await mouse.moveBy(const Offset(900, 0));
    await mouse.up();
    await tester.pumpAndSettle();
    expect(_offset(tester), 0, reason: 'no bounce past the start');
    expect(_page(tester), 0);
  });

  _onDesktops('a mouse drag let go while moving flings on', (tester) async {
    await _show(tester);
    final mouse = await _mouse(tester, tester.getCenter(_row));
    await mouse.down(tester.getCenter(_row));
    for (var i = 1; i <= 6; i++) {
      await mouse.moveBy(
        const Offset(-15, 0),
        timeStamp: Duration(milliseconds: 8 * i),
      );
    }
    final let = _offset(tester);
    await mouse.up(timeStamp: const Duration(milliseconds: 56));
    await tester.pumpAndSettle();
    expect(let, 90);
    expect(_offset(tester), greaterThan(let + 100));
  });

  _onDesktops('a click that moves a few pixels still runs the pill', (
    tester,
  ) async {
    final pressed = await _show(tester);
    final mouse = await _mouse(tester, tester.getCenter(_pill(1)));
    await mouse.down(tester.getCenter(_pill(1)));
    await mouse.moveBy(const Offset(3, 2));
    await mouse.moveBy(const Offset(-2, 1));
    await mouse.up();
    await tester.pumpAndSettle();
    expect(pressed, [1]);
    expect(_offset(tester), 0);
  });

  _onDesktops('a drag never runs the pill it ends on', (tester) async {
    final pressed = await _show(tester);
    final mouse = await _mouse(tester, tester.getCenter(_pill(1)));
    await mouse.down(tester.getCenter(_pill(1)));
    await mouse.moveBy(const Offset(-8, 0));
    await mouse.moveBy(const Offset(-30, 0));
    await mouse.up();
    await tester.pumpAndSettle();
    expect(pressed, isEmpty);
    expect(_offset(tester), greaterThan(0));
  });

  _onDesktops('the plain wheel, Shift and the wheel, and a sideways '
      'wheel scroll the row', (tester) async {
    await _show(tester);
    await _wheel(tester, const Offset(0, 40));
    expect(_offset(tester), 40, reason: 'the wheel as it was handed over');
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await _wheel(tester, const Offset(0, 30));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    expect(_offset(tester), 70);
    await _wheel(tester, const Offset(25, 0));
    expect(_offset(tester), 95);
    await _wheel(tester, const Offset(0, -95));
    expect(_offset(tester), 0);
    expect(_page(tester), 0, reason: 'the page behind stayed put');
  });

  _onDesktops('a wheel with Ctrl held is left for the zoom', (tester) async {
    await _show(tester);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await _wheel(tester, const Offset(0, 40));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    expect(_page(tester), 40, reason: 'the row left it to the page');
  });

  _onDesktops('a wheel at either end goes to the page behind', (tester) async {
    await _show(tester);
    await _wheel(tester, const Offset(0, -40));
    expect(_offset(tester), 0);
    expect(_page(tester), 0, reason: 'nothing above to scroll to');
    await _wheel(tester, const Offset(0, 40));
    expect(_page(tester), 0, reason: 'the row took it');
    _scroll(tester).jumpTo(_scroll(tester).maxScrollExtent);
    await tester.pump();
    await _wheel(tester, const Offset(0, 40));
    expect(_page(tester), 40, reason: 'the row had no more to give');
    await _wheel(tester, const Offset(0, -60));
    expect(_offset(tester), _scroll(tester).maxScrollExtent - 60);
  });

  _onDesktops('a row that fits scrolls nothing, and leaves the wheel and '
      'a click alone', (tester) async {
    final pressed = await _show(tester, count: 2);
    await _wheel(tester, const Offset(0, 40));
    expect(_page(tester), 40);
    final mouse = await _mouse(tester, tester.getCenter(_pill(0)));
    await mouse.down(tester.getCenter(_pill(0)));
    await mouse.moveBy(const Offset(12, 0));
    await mouse.up();
    await tester.pumpAndSettle();
    expect(pressed, [0], reason: 'a drag with nowhere to go clicks');
  });

  _onDesktops('a trackpad swipe scrolls the row, sideways or up and '
      'down', (tester) async {
    await _show(tester);
    await _swipe(tester, const Offset(-120, 0));
    expect(_offset(tester), greaterThan(100));
    await _swipe(tester, const Offset(300, 0));
    expect(_offset(tester), 0);
    await _swipe(tester, const Offset(0, -120));
    expect(
      _offset(tester),
      greaterThan(100),
      reason: 'fingers up, as a page scrolls down',
    );
    expect(_page(tester), 0);
  });

  _onDesktops('a trackpad swipe the row cannot follow goes to the page', (
    tester,
  ) async {
    await _show(tester);
    await _swipe(tester, const Offset(0, 120));
    expect(_offset(tester), 0);
    _scroll(tester).jumpTo(_scroll(tester).maxScrollExtent);
    await tester.pump();
    await _swipe(tester, const Offset(0, -120));
    expect(_page(tester), greaterThan(0));
  });

  _onDesktops('a finger scrolls the row as it did', (tester) async {
    await _show(tester);
    await tester.drag(_row, const Offset(-100, 0));
    await tester.pumpAndSettle();
    expect(_offset(tester), greaterThan(60));
  });

  _onDesktops('a pill keeps its own cursor under the pointer', (tester) async {
    await _show(tester);
    final mouse = await _mouse(tester, tester.getCenter(_pill(0)));
    await mouse.moveTo(tester.getCenter(_pill(0)));
    await tester.pump();
    expect(
      RendererBinding.instance.mouseTracker.debugDeviceActiveCursor(1),
      SystemMouseCursors.click,
    );
  });

  _onDesktops('tabbing to a pill out of view scrolls it into view, clear '
      'of the fade', (tester) async {
    await _show(tester);
    final row = tester.getRect(_row);
    for (var i = 0; i < 10; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      final rect = tester.getRect(_pill(i));
      final more = _offset(tester) < _scroll(tester).maxScrollExtent;
      expect(rect.left, greaterThanOrEqualTo(row.left), reason: 'pill $i');
      expect(
        rect.right,
        lessThanOrEqualTo(more ? row.right - 44 : row.right),
        reason: 'pill $i',
      );
    }
    for (var i = 9; i > 0; i--) {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pumpAndSettle();
    }
    expect(_offset(tester), 0, reason: 'back to the first pill');
  });

  testWidgets('a row whose pills drag elsewhere scrolls by wheel and '
      'trackpad, not by mouse', (tester) async {
    await _show(tester, mouseDrag: false);
    final mouse = await _mouse(tester, tester.getCenter(_row));
    await mouse.down(tester.getCenter(_row));
    await mouse.moveBy(const Offset(-100, 0));
    await mouse.up();
    await tester.pumpAndSettle();
    expect(_offset(tester), 0);
    await _wheel(tester, const Offset(0, 40));
    expect(_offset(tester), 40);
    await _swipe(tester, const Offset(-60, 0));
    expect(_offset(tester), greaterThan(90));
  });

  group('the fade', () {
    testWidgets('shows on the side with more, and not at an end', (
      tester,
    ) async {
      await tester.pumpWidget(_swatches(10));
      await tester.pumpAndSettle();
      var edges = await _edges(tester);
      expect(edges.left, 255, reason: 'the start has nothing before it');
      expect(edges.right, lessThan(20), reason: 'more waits after');

      _scroll(tester).jumpTo(60);
      await tester.pumpAndSettle();
      edges = await _edges(tester);
      expect(edges.left, lessThan(60), reason: 'some is scrolled past');
      expect(edges.right, lessThan(20));

      _scroll(tester).jumpTo(_scroll(tester).maxScrollExtent);
      await tester.pumpAndSettle();
      edges = await _edges(tester);
      expect(edges.left, lessThan(20));
      expect(edges.right, 255, reason: 'nothing waits after the end');
    });

    testWidgets('paints a mask only while pills run past an edge, and keeps '
        'its scroll view as the mask comes and goes', (tester) async {
      final mask = find.descendant(of: _row, matching: find.byType(ShaderMask));
      await tester.pumpWidget(_swatches(3));
      await tester.pumpAndSettle();
      expect(mask, findsNothing);
      final scrollable = tester.state<ScrollableState>(
        find.descendant(of: _row, matching: find.byType(Scrollable)),
      );

      await tester.pumpWidget(_swatches(4));
      await tester.pumpAndSettle();
      expect(mask, findsOneWidget);
      expect(
        tester.state<ScrollableState>(
          find.descendant(of: _row, matching: find.byType(Scrollable)),
        ),
        same(scrollable),
      );

      _scroll(tester).jumpTo(_scroll(tester).maxScrollExtent);
      await tester.pumpAndSettle();
      expect(mask, findsOneWidget, reason: 'more waits before');

      await tester.pumpWidget(_swatches(3));
      await tester.pumpAndSettle();
      expect(mask, findsNothing);
      expect(
        tester.state<ScrollableState>(
          find.descendant(of: _row, matching: find.byType(Scrollable)),
        ),
        same(scrollable),
      );
    });

    testWidgets('is none when the pills fit', (tester) async {
      await tester.pumpWidget(_swatches(3));
      await tester.pumpAndSettle();
      final edges = await _edges(tester);
      expect(edges.left, 255);
      expect(edges.right, 255);
    });
  });
}
