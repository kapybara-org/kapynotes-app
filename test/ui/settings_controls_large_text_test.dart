import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../golden_test.dart' show pumpForGolden, tapSettings;
import '../test_fonts.dart';

/// A settings row's control that is built with a LayoutBuilder (Voice
/// notes' choices, About's update row) sits beside or under its words at
/// enlarged text without asking it for a size it can't give.
void main() {
  setUpAll(loadTestFonts);
  for (final section in const ['voice', 'about']) {
    for (final platform in const [
      TargetPlatform.macOS,
      TargetPlatform.windows,
    ]) {
      testWidgets('on ${platform.name} at 1.3x text, Settings’ $section rows '
          'lay out', (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = 1.3;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await pumpForGolden(
          tester,
          size: const Size(1000, 800),
          brightness: Brightness.dark,
          platform: platform,
          withUpdates: true,
        );
        await tapSettings(tester);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(ValueKey('settings-section-$section')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      });
    }
  }
}
