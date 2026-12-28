import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ui/onboarding/onboarding_art.dart';
import 'package:kapy_notes/ui/onboarding/onboarding_flow.dart';
import 'package:kapy_notes/ui/settings_dialog.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_kapy_ai.dart';
import 'golden_test.dart' show pumpForGolden, tapSettings;
import 'support/large_text_screens.dart';
import 'test_fonts.dart';

/// KAP-1060: each first-run step, and Voice notes' choice between Online
/// and this device, read whole at 100%, 130% and 200% text on the smallest
/// phone and in windows 400, 600 and 1100 wide: no word cut or broken, no
/// line under the buttons, every line reachable by scrolling.
void main() {
  setUpAll(loadTestFonts);

  // At 1100 wide the window's quiet buttons are a line-height shorter than
  // their words at the normal size, as the goldens draw them; only the
  // larger sizes are asked there.
  final screens = [
    for (final scale in const [1.0, 1.3, 2.0])
      TextScreen(const Size(320, 568), TargetPlatform.iOS, scale),
    const TextScreen(Size(320, 568), TargetPlatform.android, androidLargest),
    for (final size in const [Size(400, 520), Size(600, 720)])
      for (final scale in const [1.0, 1.3, 2.0])
        TextScreen(size, TargetPlatform.windows, scale),
    for (final platform in const [TargetPlatform.windows, TargetPlatform.macOS])
      for (final scale in const [1.3, 2.0])
        TextScreen(const Size(1100, 720), platform, scale),
  ];

  Future<void> expectWhole(
    WidgetTester tester,
    Overflows overflows,
    Finder place, {
    Finder? scrolling,
  }) async {
    // The steps' pictures are drawn at their own sizes, and their names
    // stop at "…" as the picture has them.
    final pictured = {
      for (final element
          in find
              .descendant(
                of: find.byType(OnboardingVisual),
                matching: find.byType(RichText),
              )
              .evaluate())
        '"${(element.widget as RichText).text.toPlainText().trim()}": '
            'more lines than it may show',
    };
    final unread = place.evaluate().isEmpty
        ? const <String>[]
        : await unreadable(tester, place, scrolling: scrolling);
    final found = overflows.stop();
    expect(place, findsWidgets);
    expect([
      ...found,
      ...unread.where((line) => !pictured.contains(line)),
    ], isEmpty);
  }

  for (final (step, heading) in const [
    ('Welcome', 'Welcome to Kapy\u00A0Notes'),
    ('Make it yours', 'Make it yours'),
    ('Bring your notes', 'Bring your notes'),
    ('Ask your notes', 'Ask your notes'),
    ('How was your day?', 'How was your day?'),
    ('You’re all set', 'You’re all set'),
  ]) {
    group('the first run’s $step', () {
      for (final screen in screens) {
        testWidgets('$screen', (tester) async {
          useScreen(tester, screen);
          final overflows = Overflows();
          await pumpForGolden(
            tester,
            size: screen.size,
            brightness: Brightness.light,
            platform: screen.platform,
            withNote: false,
            firstRun: true,
            onboarding: true,
            sidebarVisible: false,
            kapyAi: FakeKapyAi(),
          );
          for (
            var i = 0;
            i < 12 && find.text(heading).evaluate().isEmpty;
            i++
          ) {
            // Only this step's own overflows count, not the ones before.
            overflows.found.clear();
            final quiet = find.byKey(const ValueKey('onboarding-not-now'));
            final button = quiet.evaluate().isEmpty
                ? find.byKey(const ValueKey('onboarding-primary'))
                : quiet;
            await tester.ensureVisible(button);
            await tester.pumpAndSettle();
            await tester.tap(button, warnIfMissed: false);
            await tester.pumpAndSettle();
          }
          expect(find.text(heading), findsWidgets);
          // At the accessibility sizes on a phone the buttons scroll with
          // the words, so no choice starts under them.
          final pinned = find.descendant(
            of: find.byType(Scrollable),
            matching: find.byKey(const ValueKey('onboarding-primary')),
          );
          final scrolls = screen.size.width < 880 && screen.scale > 1.35;

          await expectWhole(tester, overflows, find.byType(OnboardingFlow));
          if (scrolls &&
              find
                  .byKey(const ValueKey('onboarding-primary'))
                  .evaluate()
                  .isNotEmpty) {
            expect(pinned, findsOneWidget, reason: 'the buttons scroll');
          }
        });
      }
    });
  }

  group('Voice notes’ Speech to text', () {
    for (final screen in screens.where((screen) => !screen.phone)) {
      testWidgets('$screen', (tester) async {
        useScreen(tester, screen);
        final overflows = Overflows();
        await pumpForGolden(
          tester,
          size: screen.size,
          brightness: Brightness.light,
          platform: screen.platform,
        );
        await tapSettings(tester);
        await tester.pumpAndSettle();
        final section = find.byKey(const ValueKey('settings-section-voice'));
        await tester.ensureVisible(section);
        await tester.tap(section);
        await tester.pumpAndSettle();
        overflows.found.clear();
        await tester.pump();

        await expectWhole(
          tester,
          overflows,
          find.byKey(const ValueKey('transcribe-with')),
          scrolling: find.byType(SettingsDialog),
        );
      });
    }
  });

  group('Settings’ sidebar', () {
    for (final screen in screens.where((screen) => !screen.phone)) {
      testWidgets('$screen', (tester) async {
        useScreen(tester, screen);
        final overflows = Overflows();
        await pumpForGolden(
          tester,
          size: screen.size,
          brightness: Brightness.light,
          platform: screen.platform,
        );
        await tapSettings(tester);
        await tester.pumpAndSettle();
        overflows.found.clear();
        await tester.pump();

        expect(
          find.text(
            screen.scale > 1 ? 'Voice and Kapy\u00A0AI' : 'Voice and Kapy AI',
          ),
          findsOneWidget,
        );
        final section = find.byKey(const ValueKey('settings-section-voice'));
        await expectWhole(
          tester,
          overflows,
          find
              .ancestor(
                of: section,
                matching: find.byType(SingleChildScrollView),
              )
              .first,
        );
      });
    }
  });
}
