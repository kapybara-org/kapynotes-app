import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/ui/settings_rows.dart';
import 'package:material_ui/material_ui.dart';

import 'test_fonts.dart';

void main() {
  setUpAll(loadTestFonts);

  testWidgets('a confirm with a field stays above the keyboard', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
    tester.view.physicalSize = const Size(390, 844) * 3;
    tester.view.devicePixelRatio = 3;
    tester.view.viewInsets = const FakeViewPadding(bottom: 336 * 3);
    addTearDown(() {
      AppPlatform.debugTargetPlatformOverride = null;
      tester.view.reset();
    });
    await tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.dark(),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showSettingsConfirm(
                context,
                title: 'Delete your account?',
                body:
                    'Type your email to delete everything. This cannot be '
                    'undone.',
                action: 'Delete',
                actionKey: const ValueKey('probe-action'),
                field: const TextField(key: ValueKey('probe-field')),
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    const keyboardTop = 844.0 - 336;
    expect(
      tester.getRect(find.byKey(const ValueKey('probe-field'))).bottom,
      lessThanOrEqualTo(keyboardTop),
    );
    expect(
      tester.getRect(find.byKey(const ValueKey('probe-action'))).bottom,
      lessThanOrEqualTo(keyboardTop),
    );
    debugDefaultTargetPlatformOverride = null;
  });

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
