import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/appearance.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/rates.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/ui/settings_dialog.dart';
import 'package:kapy_notes/ui/settings_search.dart';
import 'package:kapy_notes/ui/settings_rows.dart';
import 'package:kapy_notes/ui/theme_cards.dart';
import 'package:material_ui/material_ui.dart';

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
  Future<T> onDesktop<T>(Future<T> Function() body) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
    try {
      return await body();
    } finally {
      debugDefaultTargetPlatformOverride = null;
      AppPlatform.debugTargetPlatformOverride = null;
    }
  }

  /// A window drawn at `zoom` is laid out in a window that many times
  /// smaller, which is the same as a screen with that many times the pixels.
  Future<LayoutPrefs> open(
    WidgetTester tester, {
    Size size = const Size(1100, 860),
    double zoom = 1,
    Brightness brightness = Brightness.dark,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = zoom;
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
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return prefs;
  }

  testWidgets('the dialog closes with a round button, and groups its rail', (
    tester,
  ) async {
    await onDesktop(() async {
      await open(tester);

      expect(find.text('Done'), findsNothing);
      expect(find.text('esc'), findsNothing);
      expect(find.text('Follow your computer, or choose one.'), findsNothing);
      expect(find.byTooltip('Close'), findsOneWidget);
      expect(find.text('General'), findsOneWidget);
      // No account and no updater in this harness, so that group has nothing
      // to list and stays out.
      expect(find.text('Account'), findsNothing);
      expect(find.text('Paper and text'), findsOneWidget);
      expect(find.text('PAPER AND TEXT'), findsNothing);
      // The rail keeps no count of changed settings (KAP-500).
      expect(find.text('Changed from default'), findsNothing);

      await tester.tap(find.byKey(const ValueKey('settings-done')));
      await tester.pumpAndSettle();
      expect(find.byType(SettingsDialog), findsNothing);
    });
  });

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

  testWidgets('Appearance shows mode windows, theme swatches and a capsule', (
    tester,
  ) async {
    await onDesktop(() async {
      final prefs = await open(tester);

      expect(find.byType(AppearanceModes), findsOneWidget);
      expect(find.byType(ThemeSwatches), findsOneWidget);
      expect(find.text('Riverbank'), findsWidgets);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('increase-contrast-setting')),
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is KapyIcon &&
                widget.icon == KapyIcons.visibilityOutlined,
          ),
        ),
        findsOneWidget,
      );

      final indicator = find.byKey(const ValueKey('compact-switch-indicator'));
      expect(tester.getSize(indicator.first), const Size(36, 16));

      await tester.tap(find.byKey(const ValueKey('night-theme-setting')));
      await tester.pumpAndSettle();
      expect(prefs.nightTheme.enabled, isTrue);
      final nightSwitch = tester.widget<AnimatedContainer>(
        find.descendant(
          of: find.byKey(const ValueKey('night-theme-setting')),
          matching: find.byKey(const ValueKey('compact-switch-indicator')),
        ),
      );
      expect(
        (nightSwitch.decoration as BoxDecoration).color,
        const Color(0xFFC05815),
      );
      expect(find.byKey(const ValueKey('night-theme-button')), findsOneWidget);
      final night = tester.widget<SettingsRow>(
        find.descendant(
          of: find.byKey(const ValueKey('night-theme-choice-setting')),
          matching: find.byType(SettingsRow),
        ),
      );
      expect(night.icon, isNull);
      expect(night.iconSlot, isTrue);

      await tester.tap(find.byKey(const ValueKey('appearance-dark')));
      await tester.pumpAndSettle();
      expect(prefs.appearance, AppearanceMode.dark);
    });
  });

  for (final zoom in [1.5, 2.0]) {
    for (final (name, window) in [
      ('a narrow window', const Size(560, 640)),
      ('the smallest window', const Size(400, 520)),
    ]) {
      testWidgets('keeps its spacing at ${(zoom * 100).round()}% in $name', (
        tester,
      ) async {
        await onDesktop(() async {
          await open(
            tester,
            size: Size(window.width * zoom, window.height * zoom),
            zoom: zoom,
          );
          expect(
            find.byKey(const ValueKey('settings-sheet')),
            findsNothing,
            reason: 'the dialog stacks its sections in a window this narrow',
          );

          Rect rect(Finder finder) => tester.getRect(finder.first);
          final title = rect(find.byKey(const ValueKey('settings-pane-title')));
          final search = rect(find.byType(SettingsSearchField));
          final modeTitle = rect(find.text('Mode'));
          final modes = rect(
            find.byKey(const ValueKey('appearance-window-system')),
          );
          final themeTitle = rect(find.text('Theme'));
          final swatches = rect(find.byKey(const ValueKey('theme-riverbank')));
          final contrast = rect(find.text('Increase contrast'));

          expect(search.top - title.bottom, greaterThanOrEqualTo(12));
          expect(modes.top - modeTitle.bottom, greaterThanOrEqualTo(8));
          expect(
            themeTitle.top - modes.bottom,
            greaterThanOrEqualTo(16),
            reason:
                'the Mode swatches and the Theme heading both clear the '
                'divider between them',
          );
          expect(swatches.top - themeTitle.bottom, greaterThanOrEqualTo(8));
          expect(contrast.top - swatches.bottom, greaterThanOrEqualTo(8));
        });
      });
    }
  }

  for (final brightness in Brightness.values) {
    testWidgets('the frame is a ring outside the edge, and the pane is '
        'the board\'s, ${brightness.name}', (tester) async {
      await onDesktop(() async {
        await open(tester, brightness: brightness);
        final palette = tester
            .element(find.byKey(const ValueKey('settings-dialog-content')))
            .palette;
        final dialog = tester.widget<Container>(
          find.byKey(const ValueKey('settings-dialog-content')),
        );
        final decoration = dialog.decoration! as BoxDecoration;
        expect(decoration.border, isNull, reason: 'no line inside the edge');
        expect(
          decoration.color,
          brightness == Brightness.dark
              ? palette.surfaceBackground
              : palette.sidebarBackground,
          reason: 'light cards need the page grey behind them',
        );
        final ring =
            (dialog.foregroundDecoration! as BoxDecoration).border! as Border;
        expect(ring.top.width, 3);
        expect(ring.top.strokeAlign, BorderSide.strokeAlignOutside);

        final box = tester.getRect(
          find.byKey(const ValueKey('settings-dialog-content')),
        );
        final close = tester.getRect(
          find.byKey(const ValueKey('settings-done')),
        );
        expect(box.right - close.right, 22);
        expect(close.top - box.top, 12);

        final search = tester.getRect(
          find.byKey(const ValueKey('settings-search')),
        );
        expect(search.height, 28);
        expect(search.top - box.top, 16);
        expect(
          tester.getTopLeft(find.text('General')).dy - box.top,
          62,
          reason: 'the rail\'s first label starts 62 down',
        );
        expect(
          tester
                  .getTopLeft(
                    find.byKey(const ValueKey('settings-section-appearance')),
                  )
                  .dy -
              box.top,
          82,
          reason: 'and its first item 82',
        );
      });
    });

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
      expect(fill(PaperStyle.plain), palette.segmentSelected);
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
      expect(ink(PaperStyle.notepad), palette.textDescription);
      expect(
        palette.segmentSelected,
        isNot(palette.wellBackground),
        reason: 'the choice shows on its track',
      );
    });
  }

  testWidgets('the rows without an icon start on the title column, and the '
      'preview is the board\'s', (tester) async {
    await onDesktop(() async {
      await open(tester);
      final column = tester.getTopLeft(find.text('Mode')).dx;
      for (final title in ['Paper', 'Writing font', 'Note text size', 'Zoom']) {
        expect(tester.getTopLeft(find.text(title)).dx, column, reason: title);
      }
      expect(find.text('The background behind your writing'), findsNothing);
      final heading = tester.widget<Text>(find.text('Trip budget'));
      expect(heading.style!.fontWeight, FontWeight.w600);
      expect(
        tester.getSize(find.byKey(const ValueKey('appearance-preview'))).height,
        108,
      );
    });
  });

  testWidgets('a row moved off its default carries no dot and no reset, and '
      'the rail still shows the dot', (tester) async {
    await onDesktop(() async {
      final prefs = await open(tester);
      prefs.theme = AppTheme.values.firstWhere(
        (theme) => theme != AppTheme.riverbank,
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('settings-reset')), findsNothing);
      final rail = find.byKey(const ValueKey('settings-changed-dot'));
      expect(rail, findsOneWidget, reason: 'the rail marks Appearance');
      expect(tester.getTopLeft(rail).dx, lessThan(260));
    });
  });

  testWidgets('Page width offers Standard, Wide and Full, and keeps the '
      'choice', (tester) async {
    await onDesktop(() async {
      final prefs = await open(tester);
      final wide = find.byKey(const ValueKey('page-width-wide'));
      await tester.ensureVisible(wide);
      await tester.pumpAndSettle();
      expect(find.text('Page width'), findsOneWidget);
      expect(find.text('How wide notes are in the window'), findsOneWidget);
      for (final PageWidth(:name) in PageWidth.values) {
        expect(find.byKey(ValueKey('page-width-$name')), findsOneWidget);
      }
      await tester.tap(wide);
      await tester.pumpAndSettle();
      expect(prefs.pageWidth, PageWidth.wide);
    });
  });

  testWidgets('a phone has no page width to choose: its page is its screen', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
    try {
      await open(tester, size: const Size(390, 860));
      // Built beside Paper, so with Paper in sight it would be too.
      await tester.ensureVisible(
        find.byKey(const ValueKey('paper-style-plain')),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('writing-font-clean')), findsOneWidget);
      expect(find.text('Page width'), findsNothing);
      expect(find.byKey(const ValueKey('page-width-standard')), findsNothing);
    } finally {
      debugDefaultTargetPlatformOverride = null;
      AppPlatform.debugTargetPlatformOverride = null;
    }
  });
}
