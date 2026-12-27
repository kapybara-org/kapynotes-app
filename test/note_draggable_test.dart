import 'package:flutter/gestures.dart'
    show PointerDeviceKind, kLongPressTimeout;
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/editor_workspace.dart' show PaneDropZone;
import 'package:kapy_notes/ui/editor_panes.dart';
import 'package:material_ui/material_ui.dart';

import 'test_fonts.dart';

void main() {
  setUpAll(loadTestFonts);

  /// A note row a finger holds to carry, over the left edge of a pane, where
  /// a drop opens a note on the left.
  Future<({List<Offset> held, List<PaneDropZone> dropped})> pump(
    WidgetTester tester,
  ) async {
    final held = <Offset>[];
    final dropped = <PaneDropZone>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.light(),
        home: Material(
          child: SizedBox(
            width: 800,
            height: 600,
            child: EditorPaneFrame(
              index: 0,
              paneCount: 2,
              active: true,
              onActivate: () {},
              planDrop: (_, _) => null,
              onDrop: (_, zone) => dropped.add(zone),
              child: Align(
                alignment: Alignment.topLeft,
                child: NoteDraggable(
                  data: const NoteDragData(noteId: 'lisbon', title: 'Lisbon'),
                  onHeld: held.add,
                  child: const ColoredBox(
                    key: ValueKey('row'),
                    color: Color(0xFFEEEEEE),
                    child: SizedBox(width: 100, height: 44),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    return (held: held, dropped: dropped);
  }

  Future<void> hold(WidgetTester tester, {Offset by = Offset.zero}) async {
    final gesture = await tester.startGesture(
      tester.getCenter(find.byKey(const ValueKey('row'))),
      kind: PointerDeviceKind.touch,
    );
    await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
    if (by != Offset.zero) {
      await gesture.moveBy(by);
      await tester.pump();
      await gesture.moveBy(by);
      await tester.pump();
    }
    await gesture.up();
    await tester.pumpAndSettle();
  }

  testWidgets('a note held and let go where it was opens its menu there and '
      'lands on nothing under it', (tester) async {
    final drag = await pump(tester);
    await hold(tester);
    expect(drag.held, [tester.getCenter(find.byKey(const ValueKey('row')))]);
    expect(drag.dropped, isEmpty);
    expect(NoteDraggable.carrying.value, isNull);
  });

  testWidgets('a held note moved off where it was lands where it is let go, '
      'with no menu', (tester) async {
    final drag = await pump(tester);
    await hold(tester, by: const Offset(8, 0));
    expect(drag.held, isEmpty);
    expect(drag.dropped, [PaneDropZone.left]);
  });

  testWidgets('a note held still a moment never lifts before the hold', (
    tester,
  ) async {
    final drag = await pump(tester);
    final gesture = await tester.startGesture(
      tester.getCenter(find.byKey(const ValueKey('row'))),
      kind: PointerDeviceKind.touch,
    );
    await tester.pump(kLongPressTimeout ~/ 2);
    expect(NoteDraggable.carrying.value, isNull);
    await tester.pump(kLongPressTimeout);
    expect(NoteDraggable.carrying.value?.noteId, 'lisbon');
    await gesture.up();
    await tester.pumpAndSettle();
    expect(drag.dropped, isEmpty);
  });
}
