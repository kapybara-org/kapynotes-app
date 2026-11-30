import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/ui/empty_state.dart';
import 'package:material_ui/material_ui.dart';

import 'test_fonts.dart';

void main() {
  setUpAll(loadTestFonts);

  testWidgets('the hint breaks after its first sentence, so no word is left '
      'alone on a second line, from a narrow pane to a wide one', (
    tester,
  ) async {
    for (final width in [320.0, 420.0, 760.0]) {
      tester.view.physicalSize = Size(width, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: KapyTheme.dark(),
          home: Scaffold(body: EmptyState(onCreate: () {})),
        ),
      );
      final hint = find.text(
        'Start writing.\nCalculations resolve as you type.',
      );
      expect(hint, findsOneWidget, reason: '$width');
      final style = tester.widget<Text>(hint).style!;
      expect(
        tester.getSize(hint).height / (style.fontSize! * style.height!),
        moreOrLessEquals(2, epsilon: 0.1),
        reason: '$width',
      );
    }
  });
}
