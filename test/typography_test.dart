import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/editor_font.dart';
import 'package:kapy_notes/core/font_licenses.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/ui/editor/editor_formatting.dart';
import 'package:material_ui/material_ui.dart';

import 'test_fonts.dart';

void main() {
  setUpAll(loadTestFonts);

  final darkInk = KapyTheme.darkPalette.textPrimary;
  final lightInk = KapyTheme.lightPalette.textPrimary;

  double? wght(TextStyle style) =>
      style.fontVariations?.where((v) => v.axis == 'wght').firstOrNull?.value;

  test('writing is set at the regular weight in whole pixels', () {
    for (final font in WritingFont.values) {
      final style = EditorMetrics.textStyle(lightInk, font);
      expect(style.fontWeight, FontWeight.w400, reason: font.name);
      expect(style.fontSize! % 1, 0, reason: font.name);
    }
    expect(EditorMetrics.textStyle(lightInk, WritingFont.clean).fontSize, 15);
  });

  test('writing is drawn at 400 on dark paper as on light, as 2KEM-0 draws '
      'it', () {
    for (final ink in [darkInk, lightInk]) {
      expect(
        wght(EditorMetrics.textStyle(ink, WritingFont.clean)),
        AppWeight.drawn(400),
      );
    }
  });

  test('on a Mac in dark, the page is drawn lighter like the interface, '
      'its title and headings a step above', () {
    final view =
        TestWidgetsFlutterBinding.instance.platformDispatcher.implicitView!;
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
    AppWeight.mode = ThemeMode.dark;
    view.devicePixelRatio = 2;
    addTearDown(() {
      AppPlatform.debugTargetPlatformOverride = null;
      AppWeight.mode = ThemeMode.system;
      view.resetDevicePixelRatio();
    });
    final base = EditorMetrics.textStyle(darkInk, WritingFont.handwritten);
    expect(wght(base), 250);
    expect(
      base.fontVariations,
      containsAll(WritingFont.handwritten.faceVariations),
    );
    expect(
      wght(noteTitleStyle(base, writingFont: WritingFont.handwritten)),
      450,
    );
    expect(
      wght(markdownHeadingStyle(base, 2, writingFont: WritingFont.handwritten)),
      450,
    );
    expect(EditorMetrics.writingWeight(WritingFont.clean, FontWeight.w600), [
      const FontVariation('wght', 450),
    ]);
  });

  test('a face keeps its own variations on dark paper', () {
    final dark = EditorMetrics.textStyle(darkInk, WritingFont.handwritten);
    for (final own in WritingFont.handwritten.faceVariations) {
      expect(dark.fontVariations, contains(own));
    }
  });

  test('the title and headings are drawn at 600 in dark', () {
    for (final font in WritingFont.values) {
      final base = EditorMetrics.textStyle(darkInk, font);
      final title = noteTitleStyle(base, writingFont: font);
      expect(wght(title), AppWeight.drawn(600), reason: font.name);
      for (final level in [1, 2, 3, 4]) {
        final heading = markdownHeadingStyle(base, level, writingFont: font);
        expect(
          heading.fontWeight,
          FontWeight.w600,
          reason: '${font.name} h$level',
        );
        expect(
          wght(heading),
          AppWeight.drawn(600),
          reason: '${font.name} h$level',
        );
      }
    }
  });

  test('the default writing font titles a note in the interface face', () {
    final base = EditorMetrics.textStyle(lightInk, WritingFont.clean);
    final title = noteTitleStyle(base, writingFont: WritingFont.clean);
    expect(title.fontFamily, AppFonts.ui);
    expect(title.fontWeight, FontWeight.w600);
    expect(title.fontFamilyFallback!.first, AppFonts.uiFallback.first);
    expect(title.fontSize, 28);
    expect(title.fontSize! / base.fontSize!, inInclusiveRange(1.5, 1.9));
  });

  test("a writing font the person picked titles the note too", () {
    for (final (font, family) in [
      (WritingFont.handwritten, WritingFont.handwritten.fontFamily),
      (WritingFont.mixed, WritingFont.handwritten.fontFamily),
      (WritingFont.monospace, WritingFont.monospace.fontFamily),
    ]) {
      final base = EditorMetrics.textStyle(lightInk, font);
      final title = noteTitleStyle(base, writingFont: font);
      expect(title.fontFamily, family, reason: font.name);
      expect(title.fontWeight, EditorMetrics.titleWeight, reason: font.name);
    }
  });

  test('Pixel sets the whole note in Geist Pixel at 17 on the page, with Geist '
      'drawing what it lacks, and its title at 29 in its one weight '
      '(2LQO-0)', () {
    final base = EditorMetrics.textStyle(lightInk, WritingFont.pixel);
    expect(base.fontFamily, 'Geist Pixel');
    expect(base.fontFamilyFallback!.first, AppFonts.ui);
    expect(base.fontSize, 17);
    final title = noteTitleStyle(base, writingFont: WritingFont.pixel);
    expect(title.fontFamily, 'Geist Pixel');
    expect(title.fontSize, 29);
    expect(title.fontSize! * title.height!, closeTo(30, 0.001));
    expect(title.fontWeight, FontWeight.w400);
    expect(title.letterSpacing, -0.26);
    expect(title.fontFamilyFallback!.first, AppFonts.ui);
  });

  test('every heading stays under the title', () {
    for (final level in [1, 2, 3, 4]) {
      expect(
        EditorMetrics.headingFontSize(level),
        lessThan(EditorMetrics.titleFontSize),
      );
    }
  });

  testWidgets('a Greek title falls back to the writing face, not to tofu', (
    tester,
  ) async {
    final base = EditorMetrics.textStyle(lightInk, WritingFont.clean);
    final title = noteTitleStyle(base, writingFont: WritingFont.clean);
    double width(String text, TextStyle style) {
      final painter = TextPainter(
        text: TextSpan(text: text, style: style),
        textDirection: TextDirection.ltr,
      )..layout();
      final width = painter.width;
      painter.dispose();
      return width;
    }

    // No spaces: the fallback face has those, and draws them itself.
    const greek = 'Λισαβόνα';
    expect(
      width(greek, title),
      isNot(greek.length * title.fontSize!),
      reason: 'the test font draws every glyph a square em wide',
    );
  });

  test('Geist, its Mono and Pixel cuts and Shantell are on the licences page, '
      'and the retired faces go', () async {
    final entries = await fontLicenseEntries().toList();
    final names = entries.expand((e) => e.packages).toList();
    expect(
      names,
      containsAll(['Geist', 'Geist Mono', 'Geist Pixel', 'Shantell Sans']),
    );
    for (final gone in ['Figtree', 'Newsreader', 'Inter']) {
      expect(names, isNot(contains(gone)), reason: gone);
    }
    for (final family in ['Geist', 'Geist Pixel']) {
      expect(
        entries
            .firstWhere((e) => e.packages.contains(family))
            .paragraphs
            .map((p) => p.text)
            .join(' '),
        contains('SIL Open Font License'),
        reason: family,
      );
    }
  });

  test('the interface type scale stays on whole and half points', () {
    for (final size in [
      AppTypeScale.micro,
      AppTypeScale.keycap,
      AppTypeScale.caption,
      AppTypeScale.small,
      AppTypeScale.body,
      AppTypeScale.result,
      AppTypeScale.control,
      AppTypeScale.title,
      AppTypeScale.spaceTitle,
      AppTypeScale.wordmark,
      AppTypeScale.display,
    ]) {
      expect(size * 2 % 1, 0);
    }
  });
}
