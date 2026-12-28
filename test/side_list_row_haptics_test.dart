import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/haptics.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/ui/side_list_row.dart';
import 'package:material_ui/material_ui.dart';

import 'support/haptics.dart';

void main() {
  tearDown(() {
    Haptics.on = true;
    AppPlatform.debugTargetPlatformOverride = null;
  });

  Future<void> hold(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.light(),
        home: Scaffold(
          body: SideListRow(
            mark: const SizedBox.square(dimension: 18),
            label: 'Groceries',
            onPressed: () {},
            onMenu: (_, _) {},
          ),
        ),
      ),
    );
    await tester.longPress(find.text('Groceries'));
    await tester.pumpAndSettle();
  }

  testWidgets('a held side-list row buzzes once on Android', (tester) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.android;
    final played = listenForHaptics(busy: false);
    await hold(tester);
    expect(played, [Felt.longPress]);
  }, variant: const TargetPlatformVariant({TargetPlatform.android}));

  testWidgets('with Touch feedback off, a held side-list row is still', (
    tester,
  ) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.android;
    Haptics.on = false;
    final played = listenForHaptics(busy: false);
    await hold(tester);
    expect(played, isEmpty);
  }, variant: const TargetPlatformVariant({TargetPlatform.android}));

  testWidgets('during a call, a held side-list row is still', (tester) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.android;
    final played = listenForHaptics(busy: true);
    await hold(tester);
    expect(played, isEmpty);
  }, variant: const TargetPlatformVariant({TargetPlatform.android}));
}
