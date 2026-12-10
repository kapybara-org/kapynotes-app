import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/writing_streak.dart';
import 'package:kapy_notes/ui/spaces_rail.dart';
import 'package:material_ui/material_ui.dart';

import 'test_fonts.dart';

/// The writing streak at the foot of the desktop rail, red in both themes
/// whether today has been written in or not.
void main() {
  setUpAll(loadTestFonts);
  setUp(() => AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS);
  tearDown(() => AppPlatform.debugTargetPlatformOverride = null);

  for (final (mode, theme) in [
    ('dark', KapyTheme.dark()),
    ('light', KapyTheme.light()),
  ]) {
    for (final (state, wroteToday) in [('waiting', false), ('written', true)]) {
      testWidgets('rail streak, $mode, $state', (tester) async {
        tester.view.physicalSize = const Size(160, 420);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            home: Material(
              child: RepaintBoundary(
                key: const ValueKey('shot'),
                child: Align(
                  alignment: Alignment.topLeft,
                  child: SpacesRail(
                    space: LibrarySpace.notes,
                    onSelected: (_) {},
                    onSettingsPressed: () {},
                    streak: WritingStreak(days: 9, wroteToday: wroteToday),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await expectLater(
          find.byKey(const ValueKey('shot')),
          matchesGoldenFile('goldens/streak_rail_${mode}_$state.png'),
        );
      });
    }
  }
}
