import 'dart:math' as math;
import 'dart:ui' show GestureSettings;

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ui/page_turn.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  /// Two tabs, each a list with a sideways scroller at its top.
  Future<(List<int>, ScrollController, ScrollController)> pump(
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    tester.view.gestureSettings = const GestureSettings(physicalTouchSlop: 8);
    addTearDown(tester.view.reset);
    final turned = <int>[];
    final strip = ScrollController();
    final list = ScrollController();
    addTearDown(strip.dispose);
    addTearDown(list.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: TabPages<int>(
          tabs: const [0, 1],
          open: 0,
          canStart: (_) => true,
          onTurn: turned.add,
          builder: (context, tab) => ListView(
            controller: tab == 0 ? list : null,
            children: [
              SizedBox(
                height: 100,
                child: ListView(
                  controller: tab == 0 ? strip : null,
                  scrollDirection: Axis.horizontal,
                  children: [
                    for (var cell = 0; cell < 20; cell++)
                      SizedBox(width: 80, child: Text('cell $cell')),
                  ],
                ),
              ),
              for (var row = 0; row < 30; row++)
                SizedBox(height: 60, child: Text('row $row')),
            ],
          ),
        ),
      ),
    );
    return (turned, strip, list);
  }

  /// A quick thumb's swipe at 60 Hz: four moves 16 ms apart, the first
  /// already past the slop both across and up.
  Future<void> quick(WidgetTester tester, Offset from, double degrees) async {
    const across = -240.0;
    final by = Offset(across, across * math.tan(degrees * math.pi / 180));
    var at = const Duration(seconds: 1);
    final finger = await tester.createGesture();
    await finger.down(from, timeStamp: at);
    for (var i = 0; i < 4; i++) {
      at += const Duration(milliseconds: 16);
      await finger.moveBy(by / 4, timeStamp: at);
      await tester.pump(const Duration(milliseconds: 16));
    }
    await finger.up(timeStamp: at);
    await tester.pumpAndSettle();
  }

  group("a quick thumb's swipe whose first move is past the slop both "
      'across and up (KAP-903)', () {
    testWidgets('turns the tabs ahead of the list under it', (tester) async {
      final (turned, _, list) = await pump(tester);
      await quick(tester, const Offset(300, 500), 22);
      expect(turned, [1]);
      expect(list.offset, 0);
    });

    testWidgets('leaves a sideways scroller under the finger its drag', (
      tester,
    ) async {
      final (turned, strip, _) = await pump(tester);
      await quick(tester, const Offset(300, 50), 22);
      expect(turned, isEmpty);
      expect(strip.offset, greaterThan(100));
    });

    testWidgets('steeper than 30°, scrolls the list and never turns', (
      tester,
    ) async {
      final (turned, _, list) = await pump(tester);
      await quick(tester, const Offset(300, 500), 40);
      expect(turned, isEmpty);
      expect(list.offset, greaterThan(0));
    });
  });
}
