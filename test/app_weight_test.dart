import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  void onLinux() {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.linux;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
  }

  test(
    'the interface has three weights, and anything under 400 is left alone',
    () {
      onLinux();
      expect(AppWeight.regular, 400);
      expect(AppWeight.medium, 500);
      expect(AppWeight.semibold, 600);
      expect(AppWeight.axisOf(FontWeight.w300), 300);
      expect(AppWeight.axisOf(FontWeight.w400), 400);
      expect(AppWeight.axisOf(FontWeight.w500), 500);
      expect(AppWeight.axisOf(FontWeight.w600), 600);
      expect(AppWeight.axisOf(FontWeight.w700), 600);

      final style = chromeStyle(
        size: 13,
        line: 20,
        weight: AppWeight.regular,
        color: const Color(0xFF2B2B2B),
        tabular: true,
      );
      expect(style.fontVariations, contains(const FontVariation('wght', 400)));
      expect(style.fontFeatures, contains(FontFeature.tabularFigures()));
      expect(style.fontFeatures, contains(FontFeature.liningFigures()));
      expect(style.letterSpacing, AppTracking.of(13));
      expect(style.fontFamily, AppFonts.ui);
    },
  );

  test('font and wght give a style its step, and Bold Text raises both', () {
    onLinux();
    expect(AppWeight.font(AppWeight.regular), FontWeight.w400);
    expect(AppWeight.wght(AppWeight.regular), [
      const FontVariation('wght', 400),
    ]);
    expect(AppWeight.font(AppWeight.semibold), FontWeight.w600);
    expect(
      AppWeight.wght(
        AppWeight.regular,
        extra: const [FontVariation('INFM', 0), FontVariation('wght', 300)],
      ),
      [const FontVariation('INFM', 0), const FontVariation('wght', 400)],
    );

    final binding = TestWidgetsFlutterBinding.instance;
    binding.platformDispatcher.accessibilityFeaturesTestValue =
        FakeAccessibilityFeatures.allOn;
    addTearDown(binding.platformDispatcher.clearAccessibilityFeaturesTestValue);
    expect(AppWeight.font(AppWeight.regular), FontWeight.w600);
    expect(AppWeight.wght(AppWeight.regular), [
      const FontVariation('wght', 600),
    ]);
    expect(AppWeight.font(AppWeight.semibold), FontWeight.w700);
    expect(AppWeight.wght(AppWeight.semibold), [
      const FontVariation('wght', 700),
    ]);
  });

  test("the text theme's styles sit on regular, Bold Text off and on", () {
    final dispatcher = TestWidgetsFlutterBinding.instance.platformDispatcher;
    addTearDown(dispatcher.clearAccessibilityFeaturesTestValue);
    for (final boldText in [false, true]) {
      dispatcher.accessibilityFeaturesTestValue = FakeAccessibilityFeatures(
        boldText: boldText,
      );
      for (final theme in [KapyTheme.light(), KapyTheme.dark()]) {
        final text = theme.textTheme;
        final styles = <String, TextStyle?>{
          'displayLarge': text.displayLarge,
          'displayMedium': text.displayMedium,
          'displaySmall': text.displaySmall,
          'headlineLarge': text.headlineLarge,
          'headlineMedium': text.headlineMedium,
          'headlineSmall': text.headlineSmall,
          'titleLarge': text.titleLarge,
          'titleMedium': text.titleMedium,
          'titleSmall': text.titleSmall,
          'bodyLarge': text.bodyLarge,
          'bodyMedium': text.bodyMedium,
          'bodySmall': text.bodySmall,
          'labelLarge': text.labelLarge,
          'labelMedium': text.labelMedium,
          'labelSmall': text.labelSmall,
        };
        for (final MapEntry(key: name, value: style) in styles.entries) {
          if (style == null) continue;
          final reason = '$name, ${theme.brightness.name}, Bold Text $boldText';
          expect(
            style.fontWeight,
            AppWeight.font(AppWeight.regular),
            reason: reason,
          );
          expect(
            style.fontVariations,
            AppWeight.wght(AppWeight.regular, brightness: theme.brightness),
            reason: reason,
          );
        }
      }
    }
  });

  group('text drawn by CoreText', () {
    final binding = TestWidgetsFlutterBinding.instance;
    final dispatcher = binding.platformDispatcher;
    final view = dispatcher.implicitView!;

    void on(TargetPlatform platform, {double pixelRatio = 2}) {
      AppPlatform.debugTargetPlatformOverride = platform;
      view.devicePixelRatio = pixelRatio;
    }

    tearDown(() {
      AppPlatform.debugTargetPlatformOverride = null;
      AppWeight.mode = ThemeMode.system;
      view.resetDevicePixelRatio();
      dispatcher.clearPlatformBrightnessTestValue();
      dispatcher.clearAccessibilityFeaturesTestValue();
    });

    test(
      'draws lighter on a Mac and an iPhone, most in dark on a 1x screen',
      () {
        for (final platform in [TargetPlatform.macOS, TargetPlatform.iOS]) {
          on(platform, pixelRatio: 1);
          expect(AppWeight.drawn(500, brightness: Brightness.light), 430);
          expect(AppWeight.drawn(500, brightness: Brightness.dark), 310);
          on(platform);
          expect(AppWeight.drawn(500, brightness: Brightness.light), 415);
          expect(AppWeight.drawn(500, brightness: Brightness.dark), 350);
          on(platform, pixelRatio: 3);
          expect(AppWeight.drawn(500, brightness: Brightness.light), 415);
          expect(AppWeight.drawn(500, brightness: Brightness.dark), 370);
        }
      },
    );

    test(
      'takes at most 100 off text under 13 px, so captions stay readable',
      () {
        on(TargetPlatform.macOS, pixelRatio: 1);
        expect(
          AppWeight.drawn(400, brightness: Brightness.dark, size: 11),
          300,
        );
        expect(
          AppWeight.drawn(400, brightness: Brightness.dark, size: 13),
          210,
        );
        expect(
          AppWeight.drawn(400, brightness: Brightness.light, size: 11),
          330,
        );
        AppWeight.mode = ThemeMode.dark;
        final caption = chromeStyle(
          size: 11,
          line: 14,
          weight: AppWeight.regular,
          color: const Color(0xFF8F8F8F),
        );
        expect(caption.fontVariations, [const FontVariation('wght', 300)]);
        expect(AppWeight.wght(AppWeight.regular, size: 12), [
          const FontVariation('wght', 300),
        ]);
      },
    );

    test('keeps the design axis everywhere else', () {
      for (final platform in [
        TargetPlatform.android,
        TargetPlatform.windows,
        TargetPlatform.linux,
      ]) {
        on(platform, pixelRatio: 1);
        expect(AppWeight.drawn(500, brightness: Brightness.dark), 500);
        expect(AppWeight.wght(AppWeight.medium), [
          const FontVariation('wght', 500),
        ]);
      }
    });

    test(
      "weighs for the windows' mode, and the system's when it follows it",
      () {
        on(TargetPlatform.macOS);
        AppWeight.mode = ThemeMode.dark;
        expect(AppWeight.drawn(400), 250);
        AppWeight.mode = ThemeMode.light;
        expect(AppWeight.drawn(400), 315);
        AppWeight.mode = ThemeMode.system;
        dispatcher.platformBrightnessTestValue = Brightness.dark;
        expect(AppWeight.drawn(400), 250);
        dispatcher.platformBrightnessTestValue = Brightness.light;
        expect(AppWeight.drawn(400), 315);
      },
    );

    test(
      'font keeps the step and wght draws it lighter, Bold Text on both',
      () {
        for (final platform in [TargetPlatform.macOS, TargetPlatform.iOS]) {
          on(platform);
          AppWeight.mode = ThemeMode.light;
          dispatcher.clearAccessibilityFeaturesTestValue();
          expect(AppWeight.font(AppWeight.regular), FontWeight.w400);
          expect(AppWeight.wght(AppWeight.regular), [
            const FontVariation('wght', 315),
          ]);
          expect(
            AppWeight.wght(
              AppWeight.regular,
              extra: const [
                FontVariation('INFM', 0),
                FontVariation('wght', 300),
              ],
            ),
            [const FontVariation('INFM', 0), const FontVariation('wght', 315)],
          );
          dispatcher.accessibilityFeaturesTestValue =
              FakeAccessibilityFeatures.allOn;
          expect(AppWeight.font(AppWeight.regular), FontWeight.w600);
          expect(AppWeight.wght(AppWeight.regular), [
            const FontVariation('wght', 515),
          ]);
        }
      },
    );

    test('a style keeps its named weight, and Bold Text still raises it', () {
      on(TargetPlatform.macOS);
      AppWeight.mode = ThemeMode.dark;
      TextStyle medium() => chromeStyle(
        size: 14,
        line: 16,
        weight: AppWeight.medium,
        color: const Color(0xFFEDEDED),
      );
      expect(medium().fontWeight, FontWeight.w500);
      expect(medium().fontVariations, [const FontVariation('wght', 350)]);
      expect(ladder(const TextStyle(), AppWeight.semibold)!.fontVariations, [
        const FontVariation('wght', 450),
      ]);

      dispatcher.accessibilityFeaturesTestValue =
          FakeAccessibilityFeatures.allOn;
      expect(medium().fontWeight, FontWeight.w700);
      expect(medium().fontVariations, [const FontVariation('wght', 550)]);
    });

    test("weighs for the screen it's given rather than the window's", () {
      on(TargetPlatform.macOS);
      expect(AppWeight.drawn(500, brightness: Brightness.dark, ratio: 1), 310);
      expect(KapyTheme.dark(ratio: 1).textTheme.bodyMedium!.fontVariations, [
        const FontVariation('wght', 210),
      ]);
      on(TargetPlatform.macOS, pixelRatio: 1);
      expect(AppWeight.drawn(500, brightness: Brightness.dark, ratio: 2), 350);
      expect(
        chromeStyle(
          size: 14,
          line: 16,
          weight: AppWeight.medium,
          color: const Color(0xFFEDEDED),
          ratio: 2,
        ).fontVariations,
        [const FontVariation('wght', 415)],
      );
    });

    test('a theme weighs its text for its own appearance', () {
      on(TargetPlatform.macOS);
      AppWeight.mode = ThemeMode.light;
      expect(KapyTheme.dark().textTheme.bodyMedium!.fontVariations, [
        const FontVariation('wght', 250),
      ]);
      AppWeight.mode = ThemeMode.dark;
      expect(KapyTheme.light().textTheme.bodyMedium!.fontVariations, [
        const FontVariation('wght', 315),
      ]);
    });
  });
}
