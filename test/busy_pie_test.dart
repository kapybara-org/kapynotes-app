import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/ui/busy_pie.dart';
import 'package:kapy_notes/ui/settings_rows.dart' show SettingsPie;
import 'package:material_ui/material_ui.dart';

import 'support/frames.dart';

void main() {
  Widget pie({bool still = false}) => MaterialApp(
    theme: KapyTheme.dark(),
    home: Builder(
      builder: (context) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: still),
        child: const Center(child: BusyPie()),
      ),
    ),
  );

  double fraction(WidgetTester tester) =>
      tester.widget<SettingsPie>(find.byType(SettingsPie)).fraction!;

  testWidgets('the pie fills in steps, a frame a step, not one every refresh', (
    tester,
  ) async {
    await tester.pumpWidget(pie());
    final first = fraction(tester);
    await tester.pump(BusyPie.step);
    expect(fraction(tester), greaterThan(first));

    expect(
      await framesAskedForInASecond(tester),
      lessThanOrEqualTo(6),
      reason: 'five steps a second',
    );
  });

  testWidgets('with less motion asked for it stands still, a quarter full, '
      'and asks for no frames', (tester) async {
    await tester.pumpWidget(pie(still: true));
    await tester.pump();
    expect(fraction(tester), 0.25);
    expect(await framesAskedForInASecond(tester), 0);
    expect(fraction(tester), 0.25);
  });
}
