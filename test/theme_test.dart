import 'dart:io';
import 'dart:ui' show ImageByteFormat;
import 'package:flutter/foundation.dart';
import 'dart:math';

import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/appearance.dart';
import 'package:kapy_notes/core/editor_font.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:material_ui/material_ui.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/layout_prefs.dart';

void main() {
  test('dark theme is the design system neutral ladder', () {
    final palette = KapyTheme.darkPalette;

    expect(palette.editorBackground, const Color(0xFF1A1A1A));
    expect(palette.gutterBackground, palette.editorBackground);
    expect(palette.textPrimary, const Color(0xFFEDEDED));
    expect(palette.paperFiber, Colors.transparent);

    // Names and figures stay in the note's ink; only the operators, the
    // units and comments step back.
    expect(
      {palette.number, palette.keyword, palette.function, palette.variable},
      {palette.textPrimary},
    );
    expect(palette.textTertiary, const Color(0xFF8F8F8F));
    expect(
      {palette.operator, palette.unit, palette.currency, palette.comment},
      {palette.textTertiary},
    );
    expect(palette.railBackground, palette.sidebarBackground);
    expect(palette.raisedBackground, isNull);
    expect(palette.raisedBorder, isNull);
    // A result is a grey chip: the note's ink on #262626.
    expect(
      {
        palette.chipNumber,
        palette.chipCurrency,
        palette.chipUnit,
        palette.chipBoolean,
        palette.chipOther,
      },
      {palette.textPrimary},
    );
    expect(palette.resultPillBackground, const Color(0xFF262626));
    final theme = KapyTheme.dark();
    expect(theme.colorScheme.primary, const Color(0xFFE8772E));
    expect(theme.colorScheme.onPrimary, const Color(0xFFFFFFFF));
    expect(theme.colorScheme.error, const Color(0xFFEB534E));
    expect(theme.colorScheme.errorContainer, const Color(0xFF291919));
    expect(theme.textTheme.bodyMedium?.fontWeight, FontWeight.w400);
    expect(theme.textTheme.titleMedium?.fontWeight, FontWeight.w400);
    expect(theme.textTheme.displayLarge?.fontWeight, FontWeight.w400);
    expect(theme.dialogTheme.titleTextStyle?.fontWeight, FontWeight.w600);
    expect(theme.shadowColor, Colors.transparent);
    expect(theme.popupMenuTheme.elevation, 0);
    expect(
      (theme.tooltipTheme.decoration! as BoxDecoration).boxShadow,
      anyOf(isNull, isEmpty),
    );
  });

  group('the radii', () {
    tearDown(() => AppPlatform.debugTargetPlatformOverride = null);

    test('sit on the 4 px grid beside a pointer (KAP-1008)', () {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
      expect(AppRadii.mini, 2);
      expect(AppRadii.small, 4);
      expect(AppRadii.control, 8);
      expect(AppRadii.group, 12);
      expect(AppRadii.surface, 12);
      expect(AppRadii.card, 12);
      expect(AppRadii.menu, 12);
      expect(AppRadii.dialog, 16);
      final dialog =
          KapyTheme.dark().dialogTheme.shape! as RoundedRectangleBorder;
      expect(dialog.borderRadius, BorderRadius.circular(16));
    });

    test("keep the phone's under a finger", () {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
      expect(AppRadii.control, 7);
      expect(AppRadii.group, 8);
      expect(AppRadii.surface, 12);
      expect(AppRadii.card, 14);
      expect(AppRadii.menu, 20);
      expect(AppRadii.phoneList, 18);
      final dialog =
          KapyTheme.dark().dialogTheme.shape! as RoundedRectangleBorder;
      expect(dialog.borderRadius, BorderRadius.circular(12));
    });
  });

  test('the spacing scale is the 4 px grid, with 2 for the finest', () {
    expect(
      [
        AppSpace.s2,
        AppSpace.s4,
        AppSpace.s8,
        AppSpace.s12,
        AppSpace.s16,
        AppSpace.s20,
        AppSpace.s24,
        AppSpace.s32,
        AppSpace.s40,
        AppSpace.s48,
        AppSpace.s64,
      ],
      [2, 4, 8, 12, 16, 20, 24, 32, 40, 48, 64],
    );
  });

  test('controls are flat, borderless and orange where they are on', () {
    final theme = KapyTheme.dark();
    final palette = KapyTheme.darkPalette;
    final filled = theme.filledButtonTheme.style!;
    final outlined = theme.outlinedButtonTheme.style!;
    final segmented = theme.segmentedButtonTheme.style!;

    expect(filled.elevation!.resolve({}), 0);
    expect(filled.shadowColor!.resolve({}), Colors.transparent);
    expect(filled.minimumSize!.resolve({})!.height, 36);
    expect(filled.visualDensity, VisualDensity.standard);
    expect(filled.padding!.resolve({})!.vertical, greaterThanOrEqualTo(16));
    expect(filled.textStyle!.resolve({})!.fontWeight, FontWeight.w400);
    expect(filled.backgroundColor!.resolve({}), palette.accentFill);
    expect(filled.foregroundColor!.resolve({}), palette.onAccent);
    expect(
      (filled.shape!.resolve({})! as RoundedRectangleBorder).borderRadius,
      BorderRadius.circular(AppRadii.control),
    );
    // A quiet button is a fill with no border, and focus rings it in grey.
    expect(outlined.side!.resolve({}), BorderSide.none);
    expect(outlined.backgroundColor!.resolve({}), palette.controlBackground);
    // Keyboard focus is the shared neutral ring, not a second border.
    expect(outlined.side!.resolve({WidgetState.focused}), BorderSide.none);
    expect(outlined.minimumSize!.resolve({})!.height, 36);
    expect(
      theme.textButtonTheme.style!.foregroundColor!.resolve({}),
      palette.accentText,
    );
    expect(segmented.side!.resolve({}), BorderSide.none);
    expect(
      segmented.backgroundColor!.resolve({WidgetState.selected}),
      palette.segmentSelected,
    );
    expect(segmented.iconSize!.resolve({}), AppControlMetrics.iconControl);
    final field = theme.inputDecorationTheme;
    expect(field.filled, isTrue);
    // One stateful border, so a field that brings its own, such as
    // InputDecoration.collapsed's none, keeps it when focused.
    final border = field.border! as WidgetStateInputBorder;
    expect(
      (border.resolve({}) as OutlineInputBorder).borderRadius,
      BorderRadius.circular(AppRadii.control),
    );
    expect(border.resolve({}).borderSide.color, Colors.transparent);
    expect(border.resolve({WidgetState.focused}).borderSide, palette.focusEdge);
    expect(palette.focusEdge.width, 1);
    expect(
      border.resolve({WidgetState.error}).borderSide.color,
      theme.colorScheme.error,
    );
    expect(field.enabledBorder, isNull);
    expect(field.focusedBorder, isNull);

    final switches = theme.switchTheme;
    expect(switches.thumbColor!.resolve({}), const Color(0xFFFFFFFF));
    expect(
      switches.trackColor!.resolve({WidgetState.selected}),
      palette.accentFill,
    );
    expect(switches.trackColor!.resolve({}), palette.switchTrackOff);
    final checkbox = theme.checkboxTheme;
    expect(checkbox.shape, const CircleBorder());
    expect(
      checkbox.fillColor!.resolve({WidgetState.selected}),
      palette.accentFill,
    );
    expect(
      (checkbox.side! as WidgetStateProperty<BorderSide?>).resolve({})!.color,
      palette.checkboxBorder,
    );
    expect(theme.chipTheme.shape, const StadiumBorder());
    expect(theme.chipTheme.side, BorderSide.none);
    expect(theme.dividerTheme.color, palette.pageBorder);
  });

  testWidgets('a collapsed field stays borderless when focused, and a plain '
      'one takes the neutral focus edge', (tester) async {
    final collapsed = FocusNode();
    final plain = FocusNode();
    addTearDown(collapsed.dispose);
    addTearDown(plain.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.light(),
        home: Material(
          child: Column(
            children: [
              TextField(
                key: const ValueKey('collapsed'),
                focusNode: collapsed,
                decoration: const InputDecoration.collapsed(hintText: 'Ask'),
              ),
              TextField(key: const ValueKey('plain'), focusNode: plain),
            ],
          ),
        ),
      ),
    );
    InputDecoration decorationOf(String key) => tester
        .widget<InputDecorator>(
          find.descendant(
            of: find.byKey(ValueKey(key)),
            matching: find.byType(InputDecorator),
          ),
        )
        .decoration;

    collapsed.requestFocus();
    await tester.pump();
    final quiet = decorationOf('collapsed');
    expect(quiet.focusedBorder, isNull);
    expect(quiet.border, InputBorder.none);

    plain.requestFocus();
    await tester.pump();
    final ring = (decorationOf('plain').border! as WidgetStateInputBorder)
        .resolve({WidgetState.focused});
    expect(ring.borderSide, KapyTheme.lightPalette.focusEdge);
  });

  testWidgets('a field that brings its own outline shows the theme\'s sides '
      'on it: none at rest, the neutral edge when focused', (tester) async {
    final own = FocusNode();
    final plain = FocusNode();
    addTearDown(own.dispose);
    addTearDown(plain.dispose);
    final keys = [GlobalKey(), GlobalKey()];
    await tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.light(),
        home: Material(
          child: Column(
            children: [
              for (final (index, focus) in [own, plain].indexed)
                RepaintBoundary(
                  key: keys[index],
                  child: SizedBox(
                    width: 200,
                    child: TextField(
                      focusNode: focus,
                      decoration: InputDecoration(
                        border: focus == own
                            ? OutlineInputBorder(
                                borderRadius: BorderRadius.circular(8),
                              )
                            : null,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    Future<List<int>> edgeOf(GlobalKey key) async =>
        (await tester.runAsync(() async {
          final image =
              await (key.currentContext!.findRenderObject()!
                      as RenderRepaintBoundary)
                  .toImage();
          final data = await image.toByteData(format: ImageByteFormat.rawRgba);
          final at = (image.height ~/ 2) * image.width * 4;
          return data!.buffer.asUint8List().sublist(at, at + 4);
        }))!;

    expect(await edgeOf(keys[0]), await edgeOf(keys[1]), reason: 'at rest');
    own.requestFocus();
    await tester.pumpAndSettle();
    final ringed = await edgeOf(keys[0]);
    plain.requestFocus();
    await tester.pumpAndSettle();
    expect(ringed, await edgeOf(keys[1]), reason: 'focused');
  });

  test('three weights: regular, medium for row titles, semibold for '
      'headings', () {
    expect(AppWeight.regular, 400);
    expect(AppWeight.medium, 500);
    expect(AppWeight.semibold, 600);
    expect(AppWeight.axisOf(FontWeight.w500), AppWeight.medium);
    expect(AppWeight.named(AppWeight.medium), FontWeight.w500);
    expect(AppWeight.axisOf(FontWeight.w700), AppWeight.semibold);
    expect(AppWeight.named(AppWeight.regular), FontWeight.w400);
    expect(AppWeight.named(AppWeight.semibold), FontWeight.w600);
    expect(AppWeight.named(700), FontWeight.w700);
  });

  test('the handwritten accent is one quiet line in Shantell Sans', () {
    final palette = KapyTheme.darkPalette;
    final style = handAccent(palette);
    expect(style.fontFamily, 'Shantell Sans');
    expect(style.fontSize, 17);
    expect(style.height, 24 / 17);
    expect(style.fontWeight, FontWeight.w400);
    expect(style.color, palette.textSecondary);
    expect(style.letterSpacing, 0);
  });

  test('Windows keeps readable sizes for small interface copy', () {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);

    final theme = KapyTheme.dark();

    // Geist, bundled, with Segoe UI drawing whatever it lacks.
    expect(theme.textTheme.bodyMedium?.fontFamily, 'Geist');
    expect(theme.textTheme.bodyMedium?.fontFamilyFallback?.first, 'Segoe UI');
    expect(theme.textTheme.bodyMedium?.fontWeight, FontWeight.w400);
    expect(theme.textTheme.bodySmall?.fontWeight, FontWeight.w400);
    expect(theme.textTheme.bodySmall?.fontSize, 13);
    expect(theme.textTheme.labelMedium?.fontSize, 13);
    expect(theme.textTheme.labelSmall?.fontSize, 12);
    expect(AppTypeScale.micro, 12);
    expect(AppTypeScale.caption, 13);
    expect(AppTypeScale.small, 13);
    expect(AppTypeScale.body, 14);
    expect(AppTypeScale.control, 14);
  });

  test('nothing on Windows or on a phone is smaller than in 1.38.0', () {
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    final palette = KapyTheme.darkPalette;
    // 1.38.0's sizes (train 4, b6a8de5fc) for each name, on Windows and for
    // touch (the Captain's rule, 27 Dec 20:48Z).
    void atLeast(String name, double now, double before) =>
        expect(now, greaterThanOrEqualTo(before), reason: name);
    for (final (platform, touch) in [
      (TargetPlatform.windows, false),
      (TargetPlatform.iOS, true),
      (TargetPlatform.android, true),
    ]) {
      AppPlatform.debugTargetPlatformOverride = platform;
      final on = platform.name;
      atLeast('$on micro', AppTypeScale.micro, touch ? 13 : 12);
      atLeast('$on keycap', AppTypeScale.keycap, touch ? 13 : 12);
      atLeast('$on caption', AppTypeScale.caption, 13);
      atLeast('$on small', AppTypeScale.small, touch ? 14 : 13);
      atLeast('$on body', AppTypeScale.body, touch ? 15 : 14);
      atLeast('$on control', AppTypeScale.control, touch ? 15 : 14);
      atLeast('$on row', AppTypeScale.row, touch ? 16 : 14);
      atLeast('$on chip', AppTypeScale.chip, touch ? 12 : 11);
      atLeast('$on title', AppTypeScale.title, touch ? 17 : 15.5);
      atLeast('$on spaceTitle', AppTypeScale.spaceTitle, touch ? 26 : 15.5);
      atLeast(
        '$on surfaceTitleStyle',
        surfaceTitleStyle(palette).fontSize!,
        touch ? 17 : 16,
      );
      atLeast(
        '$on groupHeadingStyle',
        groupHeadingStyle(palette).fontSize!,
        touch ? 13 : 12,
      );
    }
  });

  test('transparency thins the surfaces and never the type', () {
    final palette = KapyTheme.translucentDarkPalette;

    expect(palette.isGlass, isTrue);
    expect(palette.translucency, lessThan(1));
    expect(palette.paperTranslucency, lessThan(1));
    expect(KapyTheme.darkPalette.isGlass, isFalse);
    expect(KapyTheme.darkPalette.translucency, 1);
    expect(KapyTheme.darkPalette.paperTranslucency, 1);

    // The colours are untouched; the paint derived from them is what thins.
    // Dialogs, menus and tooltips read the colours and so stay exactly as
    // legible as they are with transparency off.
    expect(palette.editorBackground, KapyTheme.darkPalette.editorBackground);
    expect(palette.gutterBackground, KapyTheme.darkPalette.gutterBackground);
    expect(palette.surfaceBackground, KapyTheme.darkPalette.surfaceBackground);
    expect(palette.paperColor.a, lessThan(1));
    expect(palette.gutterColor.a, palette.paperColor.a);
    // The notes list is not one of the thinned surfaces: it is a panel over
    // the glass, and a column of titles has no body of its own to hold them
    // off a wallpaper.
    expect(palette.sidebarColor.a, 1);
    expect(KapyTheme.darkPalette.sidebarColor.a, 1);
    expect(
      KapyTheme.glassPalette(KapyTheme.darkPalette, 1).sidebarColor,
      palette.sidebarColor,
      reason: 'and the slider does not reach it at either end',
    );
    expect(KapyTheme.darkPalette.paperColor.a, 1);
    expect(palette.textPrimary.a, 1);
    expect(palette.textSecondary.a, 1);
    expect(palette.number.a, 1);

    // The paper keeps more body than the chrome: a paragraph needs it.
    expect(palette.paperTranslucency, greaterThan(palette.translucency));
    expect(
      KapyTheme.translucentLightPalette.paperTranslucency,
      greaterThan(palette.paperTranslucency),
      reason: 'dark text over a bright wallpaper loses contrast sooner',
    );

    // The rim only exists on light glass: opaque chrome grows no edge, and a
    // lit edge on charcoal reads as an outline rather than a reflection.
    expect(KapyTheme.translucentLightPalette.glassHighlight.a, greaterThan(0));
    expect(palette.glassHighlight.a, 0);
    expect(KapyTheme.darkPalette.glassHighlight.a, 0);
    expect(palette.opaque.isGlass, isFalse);
    expect(palette.opaque.glassHighlight.a, 0);
    expect(KapyTheme.darkPalette.opaque, same(KapyTheme.darkPalette));

    // The slider: more amount, thinner paint, never none.
    final subtle = KapyTheme.glassPalette(KapyTheme.darkPalette, 0);
    final middle = KapyTheme.glassPalette(KapyTheme.darkPalette, 0.5);
    final clear = KapyTheme.glassPalette(KapyTheme.darkPalette, 1);
    expect(subtle.isGlass, isTrue);
    expect(subtle.paperTranslucency, greaterThan(middle.paperTranslucency));
    expect(clear.paperTranslucency, lessThan(middle.paperTranslucency));
    // And it starts at the subtle end: switching the mode on says nothing
    // about how far it should be taken, so every drag takes more away.
    expect(palette.paperTranslucency, subtle.paperTranslucency);
    expect(LayoutPrefs.defaultTransparencyAmount, 0);
    // The far end is a film, not a fill — but never nothing, since the type
    // needs something to stand on even over a blur.
    expect(clear.paperTranslucency, lessThan(0.1));
    expect(clear.paperTranslucency, greaterThan(0));
    expect(clear.translucency, greaterThan(0));
    expect(clear.translucency, lessThan(clear.paperTranslucency));
    // The subtle end is where the old scale ended: properly see-through.
    expect(subtle.paperTranslucency, lessThan(0.5));
    expect(
      KapyTheme.glassPalette(KapyTheme.darkPalette, 5).paperTranslucency,
      clear.paperTranslucency,
      reason: 'out-of-range amounts clamp',
    );
    expect(
      KapyTheme.dark(
        transparency: true,
      ).extension<CalcPalette>()!.paperTranslucency,
      palette.paperTranslucency,
    );
    expect(KapyTheme.translucentLightPalette.isGlass, isTrue);
    expect(
      KapyTheme.translucentLightPalette.paperFiber.a,
      0,
      reason: 'fibres read as noise on glass',
    );
  });

  test('the Riverbank tokens copy and blend like every other colour', () {
    final dark = KapyTheme.darkPalette;
    final light = KapyTheme.lightPalette;
    final tokens = <String, Color Function(CalcPalette)>{
      'railBackground': (p) => p.railBackground,
      'railBorder': (p) => p.railBorder,
      'tonalBackground': (p) => p.tonalBackground,
      'tonalForeground': (p) => p.tonalForeground,
      'tonalKeyBackground': (p) => p.tonalKeyBackground,
      'tonalKeyText': (p) => p.tonalKeyText,
      'keycapBackground': (p) => p.keycapBackground,
      'keycapBorder': (p) => p.keycapBorder,
      'keycapText': (p) => p.keycapText,
      'scrim': (p) => p.scrim,
      'resultPillBackground': (p) => p.resultPillBackground,
      'resultPillText': (p) => p.resultPillText,
      'totalPillBackground': (p) => p.totalPillBackground,
      'totalPillText': (p) => p.totalPillText,
      'clay': (p) => p.clay,
      'clayText': (p) => p.clayText,
    };
    const marker = Color(0xFF123456);
    final copied = dark.copyWith();
    final scrimOnly = dark.copyWith(scrim: marker);
    final atDark = dark.lerp(light, 0);
    final atLight = dark.lerp(light, 1);

    for (final MapEntry(key: name, value: token) in tokens.entries) {
      expect(token(copied), token(dark), reason: name);
      expect(
        token(scrimOnly),
        name == 'scrim' ? marker : token(dark),
        reason: name,
      );
      expect(token(atDark), isSameColorAs(token(dark)), reason: name);
      expect(token(atLight), isSameColorAs(token(light)), reason: name);
    }
  });

  test('a modal dims the window with the palette scrim', () {
    expect(
      KapyTheme.dark().drawerTheme.scrimColor,
      KapyTheme.darkPalette.scrim,
    );
    expect(
      KapyTheme.light().drawerTheme.scrimColor,
      KapyTheme.lightPalette.scrim,
    );
  });

  test('the interface is Geist on every platform, and each device draws what '
      'it lacks', () {
    addTearDown(() {
      AppPlatform.debugTargetPlatformOverride = null;
      debugDefaultTargetPlatformOverride = null;
    });

    for (final platform in [
      TargetPlatform.macOS,
      TargetPlatform.iOS,
      TargetPlatform.windows,
      TargetPlatform.android,
      TargetPlatform.linux,
    ]) {
      const face = 'Geist';
      AppPlatform.debugTargetPlatformOverride = platform;
      debugDefaultTargetPlatformOverride = platform;
      final text = KapyTheme.light().textTheme;
      for (final style in [text.bodyMedium, text.labelLarge, text.titleSmall]) {
        expect(style?.fontFamily, face, reason: '$platform');
        expect(
          style?.fontFamilyFallback?.first,
          AppPlatform.uiFontFamily,
          reason: 'the system face draws what the interface face lacks',
        );
      }
      expect(WritingFont.clean.fontFamily, face, reason: '$platform');
      expect(WritingFont.mixed.fontFamily, face, reason: '$platform');
    }
  });

  test(
    'the interface faces are bundled under the names the theme asks for',
    () {
      final pubspec = File('pubspec.yaml').readAsStringSync();

      expect(pubspec, contains('- family: ${AppFonts.ui}\n'));
      expect(pubspec, contains('- family: ${AppFonts.pixel}\n'));
      expect(pubspec, contains('- family: ${AppFonts.hand}\n'));
      // San Francisco's licence keeps it out of the bundle, and the faces
      // the design system replaced are gone with their files.
      for (final gone in ['Figtree', 'Newsreader', 'SF Pro', 'Inter']) {
        expect(pubspec, isNot(contains(gone)), reason: gone);
      }
      expect(pubspec, contains('- family: ${AppFonts.mono}\n'));
      for (final file in RegExp(r'(assets/fonts/\S+)').allMatches(pubspec)) {
        expect(File(file[1]!).existsSync(), isTrue, reason: file[1]);
      }
    },
  );

  test('handwritten editor face stays restrained', () {
    expect(WritingFont.handwritten.fontFamily, 'Shantell Sans');
    expect(WritingFont.handwritten.editorSize, 15);
    expect(WritingFont.handwritten.fontVariations, const [
      FontVariation('INFM', 16),
      FontVariation('BNCE', 0),
      FontVariation('SPAC', 0),
    ]);
  });

  test('mixed editor face writes in the interface face at 15 on the page', () {
    expect(WritingFont.mixed.label, 'Mixed');
    expect(WritingFont.mixed.fontFamily, AppFonts.ui);
    expect(WritingFont.mixed.fontFamilyFallback, AppFonts.uiFallback);
    expect(WritingFont.mixed.editorSize, 15);
  });

  test('muted text holds 4.5:1 on every surface it sits on', () {
    double contrast(Color a, Color b) {
      final la = a.computeLuminance(), lb = b.computeLuminance();
      return (max(la, lb) + 0.05) / (min(la, lb) + 0.05);
    }

    for (final palette in [KapyTheme.darkPalette, KapyTheme.lightPalette]) {
      for (final surface in [
        palette.editorBackground,
        palette.sidebarBackground,
        palette.railBackground,
        palette.controlBackground,
        palette.cardBackground,
        palette.wellBackground,
        palette.keycapBackground,
        palette.selectedBackground,
        palette.hover,
      ]) {
        expect(
          contrast(palette.textTertiary, surface),
          greaterThanOrEqualTo(4.5),
          reason: '${palette.textTertiary} on $surface',
        );
      }
    }
  });

  test('the new Calendar and Tasks roles read in every theme, both sides '
      'and with Increase Contrast, and leave the older roles as they were', () {
    double contrast(Color a, Color b) {
      final la = a.computeLuminance(), lb = b.computeLuminance();
      return (max(la, lb) + 0.05) / (min(la, lb) + 0.05);
    }

    expect(DeskRoles.tagDot, 7);
    final light = KapyTheme.palette(AppTheme.riverbank, Brightness.light);
    expect(light.desk.side, const Color(0xFFF4F4F4));
    expect(light.desk.count, const Color(0xFF6B6B6B));
    expect(light.desk.overdue, light.dangerText);
    final dark = KapyTheme.palette(AppTheme.riverbank, Brightness.dark);
    expect(dark.desk.count, const Color(0xFF8F8F8F));
    for (final theme in AppTheme.values) {
      for (final side in Brightness.values) {
        final plain = KapyTheme.palette(theme, side);
        for (final p in [plain, plain.withIncreasedContrast()]) {
          final why =
              '${theme.name} ${side.name} '
              '${p.increasedContrast ? 'contrast' : ''}';
          final desk = p.desk;
          for (final ground in [desk.side, desk.hover]) {
            expect(
              contrast(desk.count, ground),
              greaterThanOrEqualTo(4.5),
              reason: '$why count on $ground',
            );
          }
          for (final ground in [desk.pastWash, p.editorBackground]) {
            expect(
              contrast(desk.past, ground),
              greaterThanOrEqualTo(4.5),
              reason: '$why past on $ground',
            );
          }
          expect(
            contrast(desk.overdue, p.editorBackground),
            greaterThanOrEqualTo(4.5),
            reason: '$why overdue',
          );
          expect(desk.pastWash, isNot(p.editorBackground), reason: why);
        }
      }
    }
  });

  group('menus, popovers and dialogs (KAP-1008)', () {
    tearDown(() => AppPlatform.debugTargetPlatformOverride = null);

    test('with a pointer float on the raised surface with the one shadow, '
        'menu lines 28 tall', () {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
      for (final theme in AppTheme.values) {
        for (final side in Brightness.values) {
          final p = KapyTheme.palette(theme, side);
          final why = '${theme.name} ${side.name}';
          expect(p.menuBackground, p.desk.raised, reason: why);
          expect(p.menuShadow, p.desk.floating, reason: why);
          expect(p.menuEdge, BorderSide.none, reason: why);
          expect(p.menuRule, p.desk.line, reason: why);
          expect(
            p.menuHighlight,
            side == Brightness.dark ? p.desk.selected : p.desk.hover,
            reason: why,
          );
          final app = side == Brightness.dark
              ? KapyTheme.dark(theme: theme)
              : KapyTheme.light(theme: theme);
          expect(app.popupMenuTheme.color, p.menuBackground, reason: why);
          final dialog = app.dialogTheme;
          expect(dialog.elevation, greaterThan(0), reason: why);
          expect(dialog.shadowColor, p.desk.shadow, reason: why);
          final shape = dialog.shape! as RoundedRectangleBorder;
          expect(shape.side.color, p.desk.shadowEdge, reason: why);
          expect(shape.side.width, 0.5, reason: why);
        }
      }
      expect(AppControlMetrics.menuRow(), 28);
      expect(AppControlMetrics.menuRow(touch: 44), 28);
    });

    test(
      'on touch stand on the card, ringed by the in-card hairline, flat',
      () {
        AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
        for (final theme in AppTheme.values) {
          for (final side in Brightness.values) {
            final p = KapyTheme.palette(theme, side);
            final why = '${theme.name} ${side.name}';
            expect(p.menuBackground, p.cardBackground, reason: why);
            expect(
              p.menuEdge.color,
              side == Brightness.dark ? p.pageBorder : p.separator,
              reason: why,
            );
            expect(p.menuEdge.width, 1);
            expect(p.menuRule, p.menuEdge.color, reason: why);
            expect(p.menuShadow, isEmpty);
            if (side == Brightness.dark) {
              expect(
                p.menuHighlight.computeLuminance(),
                greaterThan(p.menuBackground.computeLuminance()),
                reason: 'a row lifts off the menu in ${theme.name}',
              );
            }
            final app = side == Brightness.dark
                ? KapyTheme.dark(theme: theme)
                : KapyTheme.light(theme: theme);
            final popup = app.popupMenuTheme;
            expect(popup.color, p.menuBackground);
            expect((popup.shape as RoundedRectangleBorder).side, p.menuEdge);
            expect(app.dialogTheme.elevation, 0, reason: why);
            expect(app.dialogTheme.shadowColor, Colors.transparent);
            expect(
              (app.dialogTheme.shape! as RoundedRectangleBorder).side,
              BorderSide(color: p.controlBorder),
            );
          }
        }
        expect(AppControlMetrics.menuRow(), 36);
        expect(AppControlMetrics.menuRow(touch: 44), 44);
      },
    );
  });

  testWidgets('a sheet with no colour of its own takes the surface, with no '
      'seed tint, in every theme', (tester) async {
    for (final theme in AppTheme.values) {
      for (final side in Brightness.values) {
        final p = KapyTheme.palette(theme, side);
        await tester.pumpWidget(
          MaterialApp(
            theme: side == Brightness.dark
                ? KapyTheme.dark(theme: theme)
                : KapyTheme.light(theme: theme),
            home: Builder(
              builder: (context) => TextButton(
                onPressed: () => showModalBottomSheet<void>(
                  context: context,
                  showDragHandle: true,
                  builder: (_) => const SizedBox(height: 80),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        );
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();
        final sheet = tester.widget<Material>(
          find
              .descendant(
                of: find.byType(BottomSheet),
                matching: find.byType(Material),
              )
              .first,
        );
        expect(
          sheet.color,
          p.surfaceBackground,
          reason: '${theme.name} ${side.name}',
        );
        expect(sheet.surfaceTintColor, Colors.transparent);
        Navigator.of(tester.element(find.byType(BottomSheet))).pop();
        await tester.pumpAndSettle();
      }
    }
  });

  test('the find match you are on stands out from the rest and the writing on '
      'it still reads, in every theme', () {
    double over(Color top, Color ground) =>
        Color.alphaBlend(top, ground).computeLuminance();
    double ratio(double a, double b) => (max(a, b) + 0.05) / (min(a, b) + 0.05);
    for (final theme in AppTheme.values) {
      for (final side in Brightness.values) {
        final p = KapyTheme.palette(theme, side);
        final others = p.clay.withValues(alpha: 0.2);
        final reason = '${theme.name} ${side.name}';
        expect(
          ratio(over(p.foundCurrent, p.paperColor), over(others, p.paperColor)),
          greaterThanOrEqualTo(1.25),
          reason: 'clearly stronger than the others, $reason',
        );
        final fill = Color.alphaBlend(p.foundCurrent, p.paperColor);
        expect(
          ratio(p.textPrimary.computeLuminance(), fill.computeLuminance()),
          greaterThanOrEqualTo(4.5),
          reason: 'the writing reads on it, $reason',
        );
      }
    }
  });

  testWidgets('a hairline is one physical pixel at every display scale', (
    tester,
  ) async {
    for (final scale in [1.0, 1.25, 1.5, 2.0, 3.0]) {
      late double width;
      await tester.pumpWidget(
        MediaQuery(
          data: MediaQueryData(devicePixelRatio: scale),
          child: Builder(
            builder: (context) {
              width = AppHairline.of(context);
              return const SizedBox();
            },
          ),
        ),
      );
      expect(width * scale, 1, reason: 'at ${scale}x');
    }
  });
}
