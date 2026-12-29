import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/appearance.dart';
import 'package:kapy_notes/core/editor_font.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/region_time.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/rates.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/data/tags.dart';
import 'package:kapy_notes/ui/settings_dialog.dart';
import 'package:kapy_notes/ui/settings_rows.dart';
import 'package:kapy_notes/ui/theme_cards.dart';
import 'package:material_ui/material_ui.dart';

import 'support/haptics.dart';

class _Store extends LocalStore {
  _Store() : super(fileName: 'settings-appearance-test.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;

  @override
  void putNow(String key, Object? value) => data[key] = value;
}

void main() {
  /// Both overrides, cleared before the test returns. Flutter checks its own
  /// before tearDown runs, so a tearDown is too late for that one.
  Future<T> on<T>(TargetPlatform platform, Future<T> Function() body) async {
    debugDefaultTargetPlatformOverride = platform;
    AppPlatform.debugTargetPlatformOverride = platform;
    try {
      return await body();
    } finally {
      debugDefaultTargetPlatformOverride = null;
      AppPlatform.debugTargetPlatformOverride = null;
    }
  }

  /// Settings open on [section]: the dialog beside a pointer, the sheet's
  /// page on a phone.
  Future<LayoutPrefs> open(
    WidgetTester tester,
    SettingsSection section, {
    Brightness brightness = Brightness.dark,
    TagStore? tags,
    Size? window,
  }) async {
    final phone = !AppPlatform.hasPointer;
    tester.view.physicalSize =
        window ?? (phone ? const Size(393, 1600) : const Size(1100, 1400));
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final store = _Store();
    final notes = NotesStore(store);
    await notes.load();
    final prefs = LayoutPrefs(store)..load();
    await tester.pumpWidget(
      MaterialApp(
        theme: brightness == Brightness.dark
            ? KapyTheme.dark()
            : KapyTheme.light(),
        home: Scaffold(
          body: SettingsDialog(
            layoutPrefs: prefs,
            shortcuts: ShortcutPrefs(store)..load(),
            rates: RatesRepository(store),
            notes: notes,
            tags: tags,
            listedTags: tags == null
                ? null
                : () => [for (final tag in tags.tags) (tag: tag, count: 24)],
            section: section,
            asSheet: phone,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return prefs;
  }

  KapyWindowPicture picture(WidgetTester tester, String key) =>
      tester.widget<KapyWindowPicture>(
        find.descendant(
          of: find.byKey(ValueKey(key)),
          matching: find.byType(KapyWindowPicture),
        ),
      );

  /// The ring a picture choice wears: accent when chosen, a hairline else.
  BorderSide ring(WidgetTester tester, String key) {
    final card = tester.widget<Container>(
      find
          .descendant(
            of: find.byKey(ValueKey(key)),
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is Container && widget.foregroundDecoration != null,
            ),
          )
          .first,
    );
    return ((card.foregroundDecoration! as BoxDecoration).border! as Border)
        .top;
  }

  // KAP-1077: first run's Light was a flat light card, which read as an empty
  // slot beside Auto and Dark.
  for (final phone in [false, true]) {
    for (final side in Brightness.values) {
      testWidgets('first run draws Auto, Light and Dark each as a small '
          "picture of the app in the theme's colours, "
          '${phone ? 'on a phone' : 'on a computer'}, ${side.name}', (
        tester,
      ) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: side == Brightness.dark
                ? KapyTheme.dark()
                : KapyTheme.light(),
            home: Scaffold(
              body: Center(
                child: AppearanceModes(
                  theme: AppTheme.fjord,
                  selected: AppearanceMode.system,
                  onSelected: (_) {},
                  phone: phone,
                ),
              ),
            ),
          ),
        );
        final light = KapyTheme.palette(AppTheme.fjord, Brightness.light);
        final dark = KapyTheme.palette(AppTheme.fjord, Brightness.dark);
        for (final (mode, left, right) in [
          (AppearanceMode.system, light, dark),
          (AppearanceMode.light, light, null),
          (AppearanceMode.dark, dark, null),
        ]) {
          final drawn = picture(tester, 'appearance-window-${mode.name}');
          expect(drawn.palette, left, reason: mode.name);
          expect(drawn.right, right, reason: mode.name);
          expect(drawn.lights, !phone, reason: 'a phone has no lights');
        }
      });
    }
  }

  for (final (platform, scale) in [
    (TargetPlatform.macOS, 1.0),
    (TargetPlatform.macOS, 1.5),
    (TargetPlatform.macOS, 2.0),
    (TargetPlatform.iOS, 1.0),
    (TargetPlatform.iOS, 1.5),
    (TargetPlatform.iOS, 2.0),
  ]) {
    for (final side in Brightness.values) {
      testWidgets('the chosen mode ring sits inside its own bounds, '
          '${platform.name} at ${scale}x, ${side.name}', (tester) async {
        debugDefaultTargetPlatformOverride = platform;
        AppPlatform.debugTargetPlatformOverride = platform;
        try {
          await tester.pumpWidget(
            MaterialApp(
              theme: side == Brightness.dark
                  ? KapyTheme.dark()
                  : KapyTheme.light(),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: TextScaler.linear(scale)),
                child: child!,
              ),
              home: Scaffold(
                body: Center(
                  child: AppearanceModes(
                    theme: AppTheme.riverbank,
                    selected: AppearanceMode.light,
                    onSelected: (_) {},
                  ),
                ),
              ),
            ),
          );
          final whole = tester.getRect(find.byType(AppearanceModes));
          for (final mode in AppearanceMode.values) {
            final window = tester.getRect(
              find.byKey(ValueKey('appearance-window-${mode.name}')),
            );
            final ring = window.inflate(mode == AppearanceMode.light ? 2 : 1);
            expect(
              whole.expandToInclude(ring),
              whole,
              reason: "the ${mode.name} window's ring stays inside the control",
            );
            final hit = tester.getRect(
              find.byKey(ValueKey('appearance-${mode.name}')),
            );
            expect(
              hit.expandToInclude(window.inflate(2)),
              hit,
              reason: 'its hit area carries the ring room',
            );
          }
        } finally {
          debugDefaultTargetPlatformOverride = null;
          AppPlatform.debugTargetPlatformOverride = null;
        }
      });
    }
  }

  for (final brightness in Brightness.values) {
    testWidgets('Light or dark and Theme are live windows, each theme in its '
        '${brightness.name} side', (tester) async {
      await on(TargetPlatform.macOS, () async {
        final prefs = await open(
          tester,
          SettingsSection.appearance,
          brightness: brightness,
        );
        expect(find.text('Light or dark'), findsOneWidget);
        expect(find.text('Mode'), findsNothing);
        expect(find.byType(KapyWindowPicture), findsNWidgets(9));
        expect(
          find.text(
            'Auto follows your Mac. Every theme has a light and a dark side.',
          ),
          findsOneWidget,
        );

        final light = KapyTheme.palette(AppTheme.riverbank, Brightness.light);
        final dark = KapyTheme.palette(AppTheme.riverbank, Brightness.dark);
        final auto = picture(tester, 'appearance-system');
        expect(auto.palette.editorBackground, light.editorBackground);
        expect(auto.right?.editorBackground, dark.editorBackground);
        expect(picture(tester, 'appearance-light').right, isNull);
        expect(
          picture(tester, 'appearance-dark').palette.sidebarBackground,
          dark.sidebarBackground,
        );
        for (final theme in AppTheme.values) {
          final drawn = picture(tester, 'theme-${theme.name}').palette;
          final side = KapyTheme.palette(theme, brightness);
          expect(drawn.sidebarBackground, side.sidebarBackground);
          expect(drawn.editorBackground, side.editorBackground);
          expect(drawn.accent, side.accent);
        }

        final palette = tester
            .element(find.byKey(const ValueKey('theme-setting')))
            .palette;
        expect(ring(tester, 'theme-riverbank').color, palette.accent);
        expect(ring(tester, 'theme-riverbank').width, 2);
        expect(ring(tester, 'theme-dusk').color, palette.separator);

        await tester.tap(find.byKey(const ValueKey('theme-dusk')));
        await tester.pumpAndSettle();
        expect(prefs.theme, AppTheme.dusk);
        await tester.tap(find.byKey(const ValueKey('appearance-dark')));
        await tester.pumpAndSettle();
        expect(prefs.appearance, AppearanceMode.dark);
        expect(ring(tester, 'appearance-dark').color, palette.accent);
      });
    });
  }

  testWidgets('At night shows its theme and hours only once it is on', (
    tester,
  ) async {
    await on(TargetPlatform.macOS, () async {
      final prefs = await open(tester, SettingsSection.appearance);
      expect(find.text('Different theme at night'), findsOneWidget);
      expect(find.byKey(const ValueKey('night-theme-button')), findsNothing);
      expect(find.byKey(const ValueKey('night-from-button')), findsNothing);

      await tester.tap(find.byKey(const ValueKey('night-theme-setting')));
      await tester.pumpAndSettle();
      expect(prefs.nightTheme.enabled, isTrue);
      final swatch = tester.widget<ThemeSwatch>(
        find.descendant(
          of: find.byKey(const ValueKey('night-theme-button')),
          matching: find.byType(ThemeSwatch),
        ),
      );
      expect(swatch.theme, prefs.nightTheme.theme);
      expect(swatch.size, 11);
      expect(find.text('Hours'), findsOneWidget);
      expect(find.text('From'), findsNothing);

      await tester.tap(find.byKey(const ValueKey('night-to-button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('night-hour-420')));
      await tester.pumpAndSettle();
      expect(prefs.nightTheme.to, 420);
      expect(find.text('07:00'), findsOneWidget);
    });
  });

  testWidgets('At night writes its hours on the region\'s 12-hour clock', (
    tester,
  ) async {
    RegionTime.current.value = const RegionTime(use24Hour: false);
    addTearDown(() => RegionTime.current.value = const RegionTime());
    await on(TargetPlatform.macOS, () async {
      final prefs = await open(tester, SettingsSection.appearance);
      prefs.nightTheme = prefs.nightTheme.copyWith(enabled: true);
      await tester.pumpAndSettle();
      expect(find.text('10:00 PM'), findsOneWidget);
      expect(find.text('6:00 AM'), findsOneWidget);
      expect(find.text('22:00'), findsNothing);

      await tester.tap(find.byKey(const ValueKey('night-to-button')));
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('night-hour-420')),
          matching: find.text('7:00 AM'),
        ),
        findsOneWidget,
      );
      expect(find.text('07:00'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('night-hour-420')));
      await tester.pumpAndSettle();
      expect(prefs.nightTheme.to, 420);
      expect(find.text('7:00 AM'), findsOneWidget);
    });
    await on(TargetPlatform.iOS, () async {
      final prefs = await open(tester, SettingsSection.appearance);
      prefs.nightTheme = prefs.nightTheme.copyWith(enabled: true);
      await tester.pumpAndSettle();
      expect(find.text('10:00 PM–6:00 AM'), findsOneWidget);
    });
  });

  testWidgets('a phone sets its hours in one row: when night starts, then '
      'when it ends', (tester) async {
    await on(TargetPlatform.iOS, () async {
      final prefs = await open(tester, SettingsSection.appearance);
      prefs.nightTheme = prefs.nightTheme.copyWith(enabled: true);
      await tester.pumpAndSettle();
      expect(find.text('22:00–06:00'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('night-hours-setting')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('night-hour-1260')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('night-hour-420')));
      await tester.pumpAndSettle();
      expect(prefs.nightTheme.from, 1260);
      expect(prefs.nightTheme.to, 420);
      expect(find.text('21:00–07:00'), findsOneWidget);

      // Cancelling the start leaves both hours as they were.
      await tester.tap(find.byKey(const ValueKey('night-hours-setting')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.text('Cancel'), findsNothing);
      expect(prefs.nightTheme.to, 420);
    });
  });

  testWidgets('Text size is three Aa beside a pointer, and Zoom steps', (
    tester,
  ) async {
    await on(TargetPlatform.macOS, () async {
      final prefs = await open(tester, SettingsSection.appearance);
      expect(find.text('Interface text size'), findsNothing);
      for (final size in AppTextSize.values) {
        final segment = find.byKey(ValueKey('app-text-size-${size.name}'));
        expect(
          find.descendant(of: segment, matching: find.text('Aa')),
          findsOneWidget,
        );
        expect(find.bySemanticsLabel(size.label), findsWidgets);
      }
      final small = tester.widget<Text>(
        find.descendant(
          of: find.byKey(const ValueKey('app-text-size-small')),
          matching: find.text('Aa'),
        ),
      );
      final large = tester.widget<Text>(
        find.descendant(
          of: find.byKey(const ValueKey('app-text-size-large')),
          matching: find.text('Aa'),
        ),
      );
      expect(small.style!.fontSize, 11);
      expect(large.style!.fontSize, 18);

      await tester.tap(find.byKey(const ValueKey('app-text-size-large')));
      await tester.pumpAndSettle();
      expect(prefs.appTextSize, AppTextSize.large);

      expect(find.text('Zoom'), findsOneWidget);
      await tester.tap(
        find.descendant(
          of: find.byKey(const ValueKey('zoom-setting')),
          matching: find.byKey(const ValueKey('stepper-up')),
        ),
      );
      await tester.pumpAndSettle();
      expect(prefs.zoom, greaterThan(1));
    });
  });

  testWidgets('a phone steps Text size as a percentage, and has no zoom', (
    tester,
  ) async {
    await on(TargetPlatform.iOS, () async {
      final prefs = await open(tester, SettingsSection.appearance);
      expect(find.text('Zoom'), findsNothing);
      expect(find.text('100%'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('stepper-up')));
      await tester.pumpAndSettle();
      expect(prefs.appTextSize, AppTextSize.large);
      expect(find.text('120%'), findsOneWidget);
      final up = tester.widget<InkWell>(
        find.byKey(const ValueKey('stepper-up')),
      );
      expect(up.onTap, isNull, reason: 'Large is the end of the range');
      await tester.tap(find.byKey(const ValueKey('stepper-down')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('stepper-down')));
      await tester.pumpAndSettle();
      expect(prefs.appTextSize, AppTextSize.small);
      expect(find.text('90%'), findsOneWidget);
    });
  });

  testWidgets('a phone scrolls the themes sideways, the last one past the '
      'edge', (tester) async {
    await on(TargetPlatform.iOS, () async {
      await open(tester, SettingsSection.appearance);
      final card = tester.getRect(find.byKey(const ValueKey('theme-setting')));
      final last = tester.getRect(find.byKey(const ValueKey('theme-fjord')));
      final first = tester.getRect(
        find.byKey(const ValueKey('theme-riverbank')),
      );
      expect(first.left, greaterThan(card.left));
      expect(last.right, greaterThan(card.right));
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('theme-setting')),
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is SingleChildScrollView &&
                widget.scrollDirection == Axis.horizontal,
          ),
        ),
        findsOneWidget,
      );
    });
  });

  // KAP-1077: in Linux's first window at Large text the themes stopped at
  // "Midni", with nothing to say more lay beyond.
  for (final text in const [1.0, 1.2, 2.0]) {
    testWidgets('on a computer in a 600 by 720 window at ${text}x text, the '
        'pictures go under their names and every one shows whole, with no '
        'sideways scrolling to find it', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = text;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await on(TargetPlatform.linux, () async {
        final prefs = await open(
          tester,
          SettingsSection.appearance,
          window: const Size(600, 720),
        );
        for (final (setting, keys) in [
          (
            'mode-setting',
            [
              for (final mode in AppearanceMode.values)
                'appearance-${mode.name}',
            ],
          ),
          (
            'theme-setting',
            [for (final theme in AppTheme.values) 'theme-${theme.name}'],
          ),
        ]) {
          final card = tester.getRect(find.byKey(ValueKey(setting)));
          final name = tester.getRect(
            find
                .descendant(
                  of: find.byKey(ValueKey(setting)),
                  matching: find.byType(Text),
                )
                .first,
          );
          for (final key in keys) {
            final choice = tester.getRect(find.byKey(ValueKey(key)));
            expect(
              choice.top,
              greaterThan(name.bottom),
              reason: '$key goes under the name',
            );
            expect(
              card.expandToInclude(choice),
              card,
              reason: '$key shows whole, at $choice in $card',
            );
          }
        }
        for (final theme in AppTheme.values.reversed) {
          await tester.ensureVisible(
            find.byKey(ValueKey('theme-${theme.name}')),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(ValueKey('theme-${theme.name}')));
          await tester.pumpAndSettle();
          expect(prefs.theme, theme);
        }
        for (final mode in AppearanceMode.values.reversed) {
          await tester.ensureVisible(
            find.byKey(ValueKey('appearance-${mode.name}')),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(ValueKey('appearance-${mode.name}')));
          await tester.pumpAndSettle();
          expect(prefs.appearance, mode);
        }
        expect(tester.takeException(), isNull);
      });
    });
  }

  // KAP-1049: at Large, Dark went alone onto a second line under Auto and
  // Light, and Fjord under five themes, which read as a mistake.
  for (final (width, text) in const [
    (600.0, 1.2),
    (700.0, 1.2),
    (800.0, 2.0),
    (900.0, 2.0),
    (600.0, 2.0),
  ]) {
    testWidgets('on a computer in a $width wide window at ${text}x text, '
        'the pictures that wrap under their name keep even lines, none '
        'alone on the last', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = text;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await on(TargetPlatform.linux, () async {
        await open(
          tester,
          SettingsSection.appearance,
          window: Size(width, 720),
        );
        for (final (setting, keys) in [
          (
            'mode-setting',
            [
              for (final mode in AppearanceMode.values)
                'appearance-${mode.name}',
            ],
          ),
          (
            'theme-setting',
            [for (final theme in AppTheme.values) 'theme-${theme.name}'],
          ),
        ]) {
          final card = tester.getRect(find.byKey(ValueKey(setting)));
          final lines = <double, int>{};
          for (final key in keys) {
            final choice = tester.getRect(find.byKey(ValueKey(key)));
            expect(
              card.expandToInclude(choice),
              card,
              reason: '$key shows whole, at $choice in $card',
            );
            lines.update(
              choice.top.roundToDouble(),
              (count) => count + 1,
              ifAbsent: () => 1,
            );
          }
          final counts = lines.values.toList();
          expect(
            counts.last > 1 || counts.every((count) => count == 1),
            isTrue,
            reason: '$setting\'s lines hold $counts',
          );
          expect(
            counts.take(counts.length - 1).toSet().length,
            lessThanOrEqualTo(1),
            reason: '$setting\'s lines hold $counts',
          );
          expect(
            counts.last,
            lessThanOrEqualTo(counts.first),
            reason: '$setting\'s lines hold $counts',
          );
        }
        expect(tester.takeException(), isNull);
      });
    });
  }

  testWidgets('on a computer with the room, the pictures sit beside their '
      'name on one line, each its own full size', (tester) async {
    await on(TargetPlatform.linux, () async {
      await open(tester, SettingsSection.appearance);
      for (final keys in [
        [for (final mode in AppearanceMode.values) 'appearance-${mode.name}'],
        [for (final theme in AppTheme.values) 'theme-${theme.name}'],
      ]) {
        final tops = {
          for (final key in keys) tester.getRect(find.byKey(ValueKey(key))).top,
        };
        expect(tops, hasLength(1));
      }
      expect(
        tester.getSize(find.byKey(const ValueKey('appearance-dark'))).width,
        greaterThanOrEqualTo(84),
      );
    });
  });

  for (final brightness in Brightness.values) {
    testWidgets('a chosen segment has a fill of its own on the track, '
        '${brightness.name}', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: brightness == Brightness.dark
              ? KapyTheme.dark()
              : KapyTheme.light(),
          home: Scaffold(
            body: Center(
              child: SettingsSegmented<PaperStyle>(
                options: PaperStyle.values,
                selected: PaperStyle.plain,
                labelFor: (paper) => paper.label,
                keyFor: (paper) => ValueKey('segment-${paper.name}'),
                onSelected: (_) {},
              ),
            ),
          ),
        ),
      );
      final palette = tester
          .element(find.byKey(const ValueKey('segment-plain')))
          .palette;
      Color? fill(PaperStyle paper) =>
          ((tester
                      .widget<AnimatedContainer>(
                        find.descendant(
                          of: find.byKey(ValueKey('segment-${paper.name}')),
                          matching: find.byType(AnimatedContainer),
                        ),
                      )
                      .decoration)
                  as BoxDecoration?)
              ?.color;
      expect(
        fill(PaperStyle.plain),
        brightness == Brightness.light
            ? palette.cardBackground
            : Color.alphaBlend(
                palette.textPrimary.withValues(alpha: 0.09),
                palette.controlBackground,
              ),
      );
      expect(fill(PaperStyle.notepad), isNull);
      Color? ink(PaperStyle paper) => tester
          .widget<Text>(
            find.descendant(
              of: find.byKey(ValueKey('segment-${paper.name}')),
              matching: find.byType(Text),
            ),
          )
          .style!
          .color;
      expect(ink(PaperStyle.plain), palette.textPrimary);
      expect(ink(PaperStyle.notepad), palette.textSecondary);
      expect(
        fill(PaperStyle.plain),
        isNot(palette.controlBackground),
        reason: 'the choice shows on its track',
      );
    });
  }

  testWidgets('Notes leads with the preview, then paper, writing font, text '
      'size and page width', (tester) async {
    await on(TargetPlatform.macOS, () async {
      final prefs = await open(tester, SettingsSection.notes);
      final preview = tester.getRect(
        find.byKey(const ValueKey('appearance-preview')),
      );
      final paper = tester.getRect(find.byKey(const ValueKey('paper-setting')));
      expect(preview.bottom, lessThan(paper.top));
      expect(find.text('Preview'), findsOneWidget);
      expect(find.text('Changes as you choose'), findsNothing);
      double top(String key) => tester.getTopLeft(find.byKey(ValueKey(key))).dy;
      expect(top('paper-setting'), lessThan(top('writing-font-setting')));
      expect(
        top('writing-font-setting'),
        lessThan(top('note-text-size-setting')),
      );
      expect(
        top('note-text-size-setting'),
        lessThan(top('page-width-setting')),
      );
      expect(find.text('Monospace'), findsOneWidget);
      expect(find.text('Mono'), findsNothing);
      expect(find.text('Note text size'), findsNothing);
      for (final font in WritingFont.values) {
        expect(
          find.descendant(
            of: find.byKey(ValueKey('writing-font-${font.name}')),
            matching: find.text('Aa'),
          ),
          findsOneWidget,
        );
      }

      await tester.tap(find.byKey(const ValueKey('writing-font-monospace')));
      await tester.tap(find.byKey(const ValueKey('paper-style-ruled')));
      await tester.tap(find.byKey(const ValueKey('page-width-wide')));
      await tester.pumpAndSettle();
      expect(prefs.writingFont, WritingFont.monospace);
      expect(prefs.paperStyle, PaperStyle.ruled);
      expect(prefs.pageWidth, PageWidth.wide);

      await tester.tap(
        find.descendant(
          of: find.byKey(const ValueKey('note-text-size-setting')),
          matching: find.byKey(const ValueKey('stepper-up')),
        ),
      );
      await tester.pumpAndSettle();
      expect(prefs.editorTextScale, greaterThan(1));
    });
  });

  for (final (name, window) in [
    ('phone', Size(393, 1600)),
    ('tablet', Size(1100, 1400)),
  ]) {
    testWidgets('on a $name, Open notes ready to type starts off and turns '
        'on (KAPY-192, KAP-1049)', (tester) async {
      await on(TargetPlatform.iOS, () async {
        final prefs = await open(
          tester,
          SettingsSection.general,
          window: window,
        );
        final toggle = find.byKey(
          const ValueKey('ready-to-type-on-open-toggle'),
        );
        await tester.ensureVisible(toggle);
        await tester.pumpAndSettle();
        expect(
          find.descendant(
            of: toggle,
            matching: find.text('Open notes ready to type'),
          ),
          findsOneWidget,
        );
        expect(prefs.readyToTypeOnOpenFor(touch: true), isFalse);

        await tester.tap(toggle);
        await tester.pumpAndSettle();
        expect(prefs.readyToTypeOnOpenFor(touch: true), isTrue);
      });
    });
  }

  testWidgets("on an iPhone, General's Haptics is on, a light tap when "
      'turned back on and nothing when turned off; any switch taps the same', (
    tester,
  ) async {
    await on(TargetPlatform.iOS, () async {
      final prefs = await open(tester, SettingsSection.general);
      final felt = listenForHaptics();
      final toggle = find.byKey(const ValueKey('haptics-toggle'));
      await tester.ensureVisible(toggle);
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: toggle, matching: find.text('Haptics')),
        findsOneWidget,
      );
      expect(prefs.haptics, isTrue);

      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(prefs.haptics, isFalse);
      expect(felt, isEmpty);
      await tester.tap(
        find.byKey(const ValueKey('ready-to-type-on-open-toggle')),
      );
      await tester.pumpAndSettle();
      expect(felt, isEmpty, reason: 'off is off everywhere');

      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(prefs.haptics, isTrue);
      expect(felt, [Felt.light]);
      await tester.tap(
        find.byKey(const ValueKey('ready-to-type-on-open-toggle')),
      );
      await tester.pumpAndSettle();
      expect(felt, [Felt.light, Felt.light]);
    });
  });

  testWidgets("Android calls it Touch feedback; an iPad and a computer, which "
      "can't play it, have no such switch", (tester) async {
    await on(TargetPlatform.android, () async {
      await open(tester, SettingsSection.general);
      final toggle = find.byKey(const ValueKey('haptics-toggle'));
      await tester.ensureVisible(toggle);
      expect(
        find.descendant(of: toggle, matching: find.text('Touch feedback')),
        findsOneWidget,
      );
    });
    for (final platform in [
      TargetPlatform.macOS,
      TargetPlatform.windows,
      TargetPlatform.linux,
    ]) {
      await on(platform, () async {
        await open(tester, SettingsSection.general);
        expect(
          find.byKey(const ValueKey('haptics-toggle')),
          findsNothing,
          reason: '$platform',
        );
      });
    }
    tester.view.display.size = const Size(1640, 2360);
    addTearDown(tester.view.display.reset);
    await on(TargetPlatform.iOS, () async {
      await open(tester, SettingsSection.general);
      expect(find.byKey(const ValueKey('haptics-toggle')), findsNothing);
    });
  });

  testWidgets('Notes keeps only its own settings: opening, dates, numbers, '
      'backup and Hidden Notes live elsewhere', (tester) async {
    await on(TargetPlatform.macOS, () async {
      await open(tester, SettingsSection.notes);
      for (final key in [
        'default-note-setting',
        'ready-to-type-on-open-toggle',
        'time-zone-setting',
        'number-format-setting',
        'export-notes',
        'import-notes',
        'hidden-notes-sidebar-toggle',
      ]) {
        expect(find.byKey(ValueKey(key)), findsNothing, reason: key);
      }
      expect(find.text('Format as you type'), findsOneWidget);
      expect(find.text('A date line each day'), findsOneWidget);
      expect(find.text('Ask before deleting a note'), findsOneWidget);
      expect(
        find.text(
          'Deleted notes wait in Recently deleted for 30 days. A note '
          'shared with others always asks.',
        ),
        findsOneWidget,
      );
    });
  });

  testWidgets('a phone says Hand, and has no page width to choose: its page '
      'is its screen', (tester) async {
    await on(TargetPlatform.iOS, () async {
      await open(tester, SettingsSection.notes);
      expect(find.byKey(const ValueKey('appearance-preview')), findsOneWidget);
      expect(find.text('Hand'), findsOneWidget);
      expect(find.text('Handwritten'), findsNothing);
      expect(find.text('Page width'), findsNothing);
      expect(find.byKey(const ValueKey('page-width-standard')), findsNothing);
      expect(
        find.text(
          'The preview shows your choices. This text size is for '
          'notes.',
        ),
        findsOneWidget,
      );
    });
  });

  testWidgets('New tag sits at the heading and opens a field for the name', (
    tester,
  ) async {
    await on(TargetPlatform.macOS, () async {
      final tags = TagStore(_Store());
      await open(tester, SettingsSection.notes, tags: tags);
      expect(find.text('No tags yet'), findsOneWidget);
      expect(
        find.text(
          'A note takes its first tag’s colour. Drag to reorder. Only you '
          'see your tags.',
        ),
        findsOneWidget,
        reason: "a note's own tags keep its order, so not everywhere",
      );
      await tester.ensureVisible(
        find.byKey(const ValueKey('settings-new-tag')),
      );
      await tester.pumpAndSettle();
      final heading = tester.getRect(find.text('Tags'));
      final action = tester.getRect(
        find.byKey(const ValueKey('settings-new-tag')),
      );
      expect((action.center.dy - heading.center.dy).abs(), lessThan(4));

      await tester.tap(find.byKey(const ValueKey('settings-new-tag')));
      await tester.pumpAndSettle();
      expect(find.text('No tags yet'), findsNothing);
      await tester.enterText(find.byType(TextField).last, 'Work');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      final work = tags.named('Work');
      expect(work, isNotNull);
      expect(find.byKey(ValueKey('settings-tag-${work!.id}')), findsOneWidget);
      expect(find.text('24 notes'), findsOneWidget);
      expect(
        find.byKey(ValueKey('settings-tag-more-${work.id}')),
        findsOneWidget,
      );

      await tester.tap(find.byKey(ValueKey('settings-tag-more-${work.id}')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('tag-action-rename')), findsOneWidget);
      expect(find.byKey(const ValueKey('tag-action-colour')), findsOneWidget);
      expect(find.byKey(const ValueKey('tag-action-delete')), findsOneWidget);
    });
  });

  testWidgets('a phone taps a tag for its menu, and says how to reorder', (
    tester,
  ) async {
    await on(TargetPlatform.iOS, () async {
      final tags = TagStore(_Store());
      final work = tags.create('Work')!;
      await open(tester, SettingsSection.notes, tags: tags);
      expect(find.byKey(const ValueKey('settings-new-tag')), findsOneWidget);
      expect(
        find.text(
          'A note takes its first tag’s colour. Touch and hold to '
          'reorder.',
        ),
        findsOneWidget,
      );
      await tester.tap(find.byKey(ValueKey('settings-tag-more-${work.id}')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('tag-action-rename')), findsOneWidget);
    });
  });
}
