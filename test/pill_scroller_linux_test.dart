import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/linux_wheel.dart';
import 'package:kapy_notes/ui/pill_scroller.dart';
import 'package:material_ui/material_ui.dart';

/// The test binding with the wheel the app's Linux binding has.
class _GtkWheelBinding extends AutomatedTestWidgetsFlutterBinding
    with GtkWheelSteps {}

void main() {
  _GtkWheelBinding();

  testWidgets('a notch of the wheel moves the row as far as GTK moves a pane '
      'the window\'s height', (tester) async {
    tester.view
      ..physicalSize = const Size(800 * 2, 848 * 2)
      ..devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 300,
            height: 40,
            child: PillScroller(
              children: [
                for (var i = 0; i < 10; i++)
                  SizedBox(width: 100, child: Text('Pill $i')),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.sendEventToBinding(
      const PointerScrollEvent(
        position: Offset(150, 20),
        scrollDelta: Offset(0, GtkWheelSteps.engineNotch),
      ),
    );
    await tester.pumpAndSettle();
    final position = tester
        .state<ScrollableState>(find.byType(Scrollable))
        .position;
    expect(position.pixels, closeTo(89.59, 0.01));
  });
}
