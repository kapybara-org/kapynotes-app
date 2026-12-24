import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/appearance.dart';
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

  // A main button that waits on its field looks as quiet as Settings' own
  // disabled buttons (KAP-920, after KAP-833), in every theme and with more
  // contrast, and turns red with white words once the field is filled.
  group("a confirm's disabled main button", () {
    Color label(WidgetTester tester, String text) => tester
        .renderObject<RenderParagraph>(find.text(text))
        .text
        .style!
        .color!;
    Color fill(WidgetTester tester, String text) => tester
        .widget<Material>(
          find
              .ancestor(of: find.text(text), matching: find.byType(Material))
              .first,
        )
        .color!;

    for (final platform in const [
      TargetPlatform.macOS,
      TargetPlatform.iOS,
      TargetPlatform.android,
    ]) {
      for (final theme in AppTheme.values) {
        for (final dark in const [false, true]) {
          for (final contrast in const [false, true]) {
            for (final destructive in const [true, false]) {
              final side = dark ? 'dark' : 'light';
              testWidgets('on ${platform.name}, ${theme.name} $side'
                  '${contrast ? ' with more contrast' : ''}'
                  '${destructive ? '' : ', not destructive'}', (tester) async {
                AppPlatform.debugTargetPlatformOverride = platform;
                addTearDown(
                  () => AppPlatform.debugTargetPlatformOverride = null,
                );
                final ready = ValueNotifier(false);
                addTearDown(ready.dispose);
                await tester.pumpWidget(
                  MaterialApp(
                    theme: dark
                        ? KapyTheme.dark(
                            theme: theme,
                            increaseContrast: contrast,
                          )
                        : KapyTheme.light(
                            theme: theme,
                            increaseContrast: contrast,
                          ),
                    home: Scaffold(
                      body: Builder(
                        builder: (context) => TextButton(
                          onPressed: () => showSettingsConfirm(
                            context,
                            title: 'Delete this account?',
                            body: 'Type your email to confirm.',
                            action: 'Delete account',
                            destructive: destructive,
                            ready: ready,
                          ),
                          child: const Text('Open'),
                        ),
                      ),
                    ),
                  ),
                );
                await tester.tap(find.text('Open'));
                await tester.pumpAndSettle();

                final palette = tester
                    .element(find.text('Delete account'))
                    .palette;
                final action = find.byKey(
                  const ValueKey('settings-confirm-action'),
                );
                expect(tester.widget<TextButton>(action).onPressed, isNull);
                final (offFill, offWords) = SettingsRowButton.disabledColors(
                  palette,
                );
                expect(label(tester, 'Delete account'), palette.textTertiary);
                expect(label(tester, 'Delete account'), offWords);
                expect(
                  fill(tester, 'Delete account'),
                  palette.controlBackground.withValues(alpha: 0.55),
                );
                expect(fill(tester, 'Delete account'), offFill);
                expect(label(tester, 'Cancel'), palette.textPrimary);
                expect(fill(tester, 'Cancel'), palette.controlBackground);

                ready.value = true;
                await tester.pumpAndSettle();
                expect(tester.widget<TextButton>(action).onPressed, isNotNull);
                expect(label(tester, 'Delete account'), Colors.white);
                expect(
                  fill(tester, 'Delete account'),
                  destructive ? const Color(0xFFC93B36) : palette.accentFill,
                );
              });
            }
          }
        }
      }
    }
  });
}
