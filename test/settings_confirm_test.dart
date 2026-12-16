import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/ui/settings_rows.dart';
import 'package:material_ui/material_ui.dart';

import 'test_fonts.dart';

void main() {
  setUpAll(loadTestFonts);

  for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
    testWidgets('${platform.name}: a confirm is a card in the middle of the '
        'screen, not the whole screen', (tester) async {
      debugDefaultTargetPlatformOverride = platform;
      AppPlatform.debugTargetPlatformOverride = platform;
      tester.view.physicalSize = const Size(390, 844) * 3;
      tester.view.devicePixelRatio = 3;
      addTearDown(() {
        AppPlatform.debugTargetPlatformOverride = null;
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      bool? answer;
      await tester.pumpWidget(
        MaterialApp(
          theme: KapyTheme.dark(),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async => answer = await showSettingsConfirm(
                  context,
                  title: 'Sign out Phone?',
                  body: 'It stops syncing.',
                  action: 'Sign out',
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      final card = tester.getRect(
        find.byKey(const ValueKey('settings-confirm')),
      );
      expect(card.width, 320);
      expect(card.height, lessThan(300));
      expect(card.center.dx, closeTo(195, 1));
      expect(card.center.dy, closeTo(422, 40));

      await tester.tap(find.text('Sign out'));
      await tester.pumpAndSettle();
      expect(answer, isTrue);
      debugDefaultTargetPlatformOverride = null;
    });
  }
}
