import 'dart:math' as math;
import 'dart:ui' show GestureSettings;

import 'package:flutter/foundation.dart' show defaultTargetPlatform;

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ui/page_turn.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  /// Two tabs, each a list with a sideways scroller at its top, under a
  /// text field with [field], on a phone with its own touch slop.
  Future<(List<int>, ScrollController, ScrollController)> pump(
    WidgetTester tester, {
    bool field = false,
  }) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    // Android tells the phone's own touch slop, 8 on most; an iPhone keeps
    // Flutter's 18.
    if (defaultTargetPlatform == TargetPlatform.android) {
      tester.view.gestureSettings = const GestureSettings(physicalTouchSlop: 8);
    }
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
              if (field && tab == 0)
                const Material(child: TextField(key: ValueKey('field'))),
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

  group('a text field on the page (KAP-903)', () {
    final field = find.byKey(const ValueKey('field'));

    /// A slow swipe along [field], a move each 8 ms.
    Future<void> along(WidgetTester tester) async {
      final from = tester.getCenter(field) + const Offset(100, 0);
      final finger = await tester.startGesture(from);
      for (var i = 0; i < 25; i++) {
        await finger.moveBy(const Offset(-8, 0));
        await tester.pump(const Duration(milliseconds: 8));
      }
      await finger.up();
      await tester.pumpAndSettle();
    }

    testWidgets(
      "without the keyboard, lets a swipe along it turn the tabs, as it "
      'does nothing with the drag',
      (tester) async {
        final (turned, _, _) = await pump(tester, field: true);
        await along(tester);
        expect(turned, [1]);
      },
      variant: const TargetPlatformVariant({
        TargetPlatform.iOS,
        TargetPlatform.android,
      }),
    );

    testWidgets(
      'with the keyboard, keeps the drag, for its cursor and selection',
      (tester) async {
        final (turned, _, _) = await pump(tester, field: true);
        await tester.tap(field);
        await tester.pump();
        expect(
          tester
              .widget<EditableText>(find.byType(EditableText))
              .focusNode
              .hasFocus,
          isTrue,
        );
        await along(tester);
        expect(turned, isEmpty);
      },
      variant: const TargetPlatformVariant({
        TargetPlatform.iOS,
        TargetPlatform.android,
      }),
    );
  });
}
