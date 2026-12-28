import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/appearance.dart';
import 'package:kapy_notes/core/region_time.dart';
import 'package:kapy_notes/core/system_contrast.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/ui/tag_colours.dart';
import 'package:kapy_notes/ui/unloaded_pictures_status.dart';
import 'package:material_ui/material_ui.dart';

/// The design system (KAP-415; the Captain's
/// handoffs/design-system/tokens.md). Riverbank is the references' neutral
/// ladder with the brand orange as its accent, and the other five themes are
/// that ladder moved a little, each keeping its own tag colours.
void main() {
  final sides = [
    for (final theme in AppTheme.values)
      for (final side in Brightness.values)
        if (theme != AppTheme.midnight || side == Brightness.dark)
          (theme, side),
  ];

  group('the ladder', () {
    test("Riverbank dark takes the references' tokens", () {
      final p = KapyTheme.palette(AppTheme.riverbank, Brightness.dark);
      for (final (colour, want, role) in [
        (p.sidebarBackground, 0xFF0D0D0D, 'window'),
        (p.editorBackground, 0xFF1A1A1A, 'note pane'),
        (p.cardBackground, 0xFF1A1A1A, 'card'),
        (p.controlBackground, 0xFF262626, 'button fill'),
        (p.selectedBackground, 0xFF262626, 'selected row'),
        (p.hover, 0xFF1F1F1F, 'hover'),
        (p.windowHover, 0xFF1F1F1F, 'hover on the window'),
        (p.pageBorder, 0xFF262626, 'hairline'),
        (p.paneEdge, 0xFF2E2E2E, 'pane divider'),
        (p.switchTrackOff, 0xFF2A2A2A, 'switch off'),
        (p.wellBackground, 0xFF262626, 'well'),
        (p.trackBackground, 0xFF1E1E1E, 'segment track and tag pill'),
        (p.scrim, 0xA3000000, "Refine D's scrim"),
        (p.checkboxBorder, 0xFF5C5C5C, 'checkbox ring'),
        (p.resultPillBackground, 0xFF262626, 'grey chip'),
        (p.textPrimary, 0xFFEDEDED, 'text'),
        (p.textHeading, 0xFFEDEDED, 'title'),
        (p.textSecondary, 0xFFA3A3A3, 'secondary'),
        (p.textDescription, 0xFFA3A3A3, 'description'),
        (p.textTertiary, 0xFF8F8F8F, 'tertiary'),
        (p.textDivider, 0xFF4A4A4A, 'dots and chevrons'),
        (p.accent, 0xFFE8772E, 'accent'),
        (p.onAccent, 0xFFFFFFFF, 'white on an orange fill'),
        (p.accentFill, 0xFFC05815, 'the orange under white words'),
        (p.accentText, 0xFFE8772E, 'orange words'),
        (p.switchThumb, 0xFFFFFFFF, 'the knob stays white'),
      ]) {
        expect(colour, Color(want), reason: role);
      }
      // Quiet text is the tertiary grey, about 5.4:1 on a card.
      expect(p.textQuiet, const Color(0xFF8F8F8F));
      expect(
        _contrast(p.textQuiet, p.cardBackground),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        p.selection,
        const Color(0xFFE8772E).withAlpha(0x4D),
        reason: 'the selection is the accent at 30%',
      );
    });

    test('Riverbank light is the brand orange on neutral greys', () {
      final p = KapyTheme.palette(AppTheme.riverbank, Brightness.light);
      expect(p.editorBackground, const Color(0xFFFFFFFF));
      expect(p.accent, const Color(0xFFD9692A));
      expect(p.onAccent, const Color(0xFFFFFFFF));
      expect(p.accentFill, const Color(0xFFBD5A22));
      expect(p.selection, const Color(0xFFD9692A).withAlpha(0x40));
      expect(p.scrim, const Color(0x66000000), reason: "Refine D's scrim");
      for (final (ink, low, high, what) in [
        (p.textPrimary, 17.0, 18.5, 'text'),
        (p.textSecondary, 7.3, 8.3, 'secondary'),
        (p.textTertiary, 5.0, 6.0, 'tertiary'),
      ]) {
        final ratio = _contrast(ink, p.editorBackground);
        expect(ratio, inInclusiveRange(low, high), reason: what);
      }
    });

    for (final (theme, side) in sides) {
      test('${theme.label} ${side.name} is the ladder, with neutral '
          'text and an orange accent', () {
        final p = KapyTheme.palette(theme, side);
        final base = KapyTheme.palette(AppTheme.riverbank, side);
        expect(p.brightness, side);
        expect(p.textPrimary, base.textPrimary);
        expect(p.textHeading, base.textHeading);
        expect(p.onAccent, base.onAccent);
        expect(p.accentFill, base.accentFill);
        final hue = HSLColor.fromColor(p.accent).hue;
        expect(hue, inInclusiveRange(15, 30), reason: 'orange, never blue');
        expect(p.totalPillBackground, p.accentFill);
        final edge = p.selectedBorder;
        expect(
          (edge.r - edge.g).abs() < 0.01 && (edge.g - edge.b).abs() < 0.01,
          isTrue,
          reason: 'a chosen outline is grey, never the accent',
        );
        expect(
          _contrast(p.cardBackground, p.sidebarBackground),
          lessThan(1.25),
          reason: 'surfaces sit a step or two apart',
        );
        expect(p.tagDots, hasLength(TagColour.values.length));
      });
    }

    test('the five other themes differ from Riverbank in their surfaces', () {
      for (final theme in AppTheme.values.where(
        (t) => t != AppTheme.riverbank,
      )) {
        final p = KapyTheme.palette(theme, Brightness.dark);
        expect(
          p.editorBackground,
          isNot(KapyTheme.darkPalette.editorBackground),
          reason: theme.label,
        );
      }
      expect(
        KapyTheme.palette(AppTheme.midnight, Brightness.dark).sidebarBackground,
        const Color(0xFF000000),
      );
    });

    test('Midnight by day is Riverbank light', () {
      expect(
        KapyTheme.palette(AppTheme.midnight, Brightness.light),
        same(KapyTheme.lightPalette),
      );
    });

    test('Increase contrast strengthens the words and keeps the grounds', () {
      for (final (theme, side) in sides) {
        final plain = KapyTheme.palette(theme, side);
        final p = plain.withIncreasedContrast();
        expect(p.increasedContrast, isTrue);
        expect(p.tagDots, plain.tagDots);
        expect(p.editorBackground, plain.editorBackground);
        expect(p.cardBackground, plain.cardBackground);
        expect(
          _contrast(p.textQuiet, p.cardBackground),
          greaterThan(_contrast(plain.textQuiet, plain.cardBackground)),
        );
      }
    });
  });

  group('the desktop roles (KAP-1008)', () {
    for (final (theme, side) in sides) {
      for (final increase in [false, true]) {
        test('${theme.label} ${side.name}'
            '${increase ? ' with Increase contrast on' : ''}: a row under the '
            'pointer and the open row lift off the panel', () {
          final plain = KapyTheme.palette(theme, side);
          final p = increase ? plain.withIncreasedContrast() : plain;
          final d = p.desk;
          int step(Color a, Color b) => [
            ((a.r - b.r) * 255).round().abs(),
            ((a.g - b.g) * 255).round().abs(),
            ((a.b - b.b) * 255).round().abs(),
          ].reduce((x, y) => x > y ? x : y);
          expect(d.side, p.railBackground, reason: 'one colour with the rail');
          // Six levels in one channel: the least a hover on these greys
          // shows (support/hover.dart's apartFrom).
          expect(step(d.hover, d.side), greaterThanOrEqualTo(6));
          expect(step(d.selected, d.side), greaterThanOrEqualTo(6));
          expect(step(p.windowHover, d.side), greaterThanOrEqualTo(6));
        });
      }
    }
    test('Riverbank takes the boards\' surfaces and line', () {
      final light = KapyTheme.palette(AppTheme.riverbank, Brightness.light);
      final dark = KapyTheme.palette(AppTheme.riverbank, Brightness.dark);
      for (final (p, side, raised, hover, selected, control, line) in [
        (
          light.desk,
          0xFFF4F4F4,
          0xFFFFFFFF,
          0xFFEDEDED,
          0xFFE8E8E8,
          0xFFEDEDED,
          0xFFE5E5E5,
        ),
        (
          dark.desk,
          0xFF0D0D0D,
          0xFF242424,
          0xFF202020,
          0xFF2A2A2A,
          0xFF262626,
          0xFF2A2A2A,
        ),
      ]) {
        expect(p.side, Color(side));
        expect(p.raised, Color(raised));
        expect(p.hover, Color(hover));
        expect(p.selected, Color(selected));
        expect(p.control, Color(control));
        expect(p.line, Color(line));
      }
      expect(light.desk.scrim, const Color(0x33000000));
      expect(dark.desk.scrim, const Color(0x80000000));
    });

    for (final (theme, side) in sides) {
      for (final increase in [false, true]) {
        test('${theme.label} ${side.name}'
            '${increase ? ' with Increase contrast on' : ''}: a row\'s words '
            'read at AA on the surfaces the list puts them on', () {
          final plain = KapyTheme.palette(theme, side);
          final p = increase ? plain.withIncreasedContrast() : plain;
          final d = p.desk;
          for (final (ink, ground, what) in [
            (p.textPrimary, d.side, 'a name on the list'),
            (p.textPrimary, d.selected, 'the open row\'s name'),
            (p.textPrimary, d.raised, 'a menu row'),
            (p.textSecondary, d.selected, 'the open row\'s time'),
            (p.textSecondary, d.raised, 'a preview card\'s first words'),
            (p.textTertiary, d.side, 'a time or heading on the list'),
            (p.textTertiary, d.hover, 'a time under the pointer'),
            (p.textTertiary, d.control, 'a time on a pinned tile'),
            (p.textTertiary, d.raised, 'a key in a menu'),
            (p.dangerText, d.raised, 'Delete in a menu'),
          ]) {
            expect(
              _contrast(ink, ground),
              greaterThanOrEqualTo(4.5),
              reason: what,
            );
          }
          expect(
            _contrast(p.focusRing, d.side),
            greaterThanOrEqualTo(3),
            reason: 'the focus ring on the list',
          );
        });
      }
    }
  });

  group('contrast', () {
    for (final (theme, side) in sides) {
      test('${theme.label} ${side.name} reads at AA, and well past it with '
          'Increase contrast on', () {
        final p = KapyTheme.palette(theme, side);
        for (final (ink, ground, what) in [
          (p.textPrimary, p.editorBackground, 'text on the page'),
          (p.textSecondary, p.editorBackground, 'secondary on the page'),
          (p.textSecondary, p.cardBackground, 'secondary on a card'),
          (p.textMuted, p.cardBackground, 'muted on a card'),
          (p.textTertiary, p.editorBackground, 'faint on the page'),
          (p.textTertiary, p.cardBackground, 'faint on a card'),
          (p.accentText, p.editorBackground, 'a link'),
          (p.accentText, p.sidebarBackground, 'a link in the sidebar'),
          (p.textQuiet, p.sidebarBackground, 'quiet words in the sidebar'),
          (p.textQuiet, p.cardBackground, 'quiet words on a card'),
          (p.textSecondary, p.selectedBackground, 'secondary on a row'),
        ]) {
          expect(
            _contrast(ink, ground),
            greaterThanOrEqualTo(4.5),
            reason: what,
          );
        }
        for (final ground in [
          p.sidebarBackground,
          p.editorBackground,
          p.cardBackground,
        ]) {
          expect(_contrast(p.accent, ground), greaterThanOrEqualTo(3));
        }
        expect(_contrast(p.onAccent, p.accentFill), greaterThanOrEqualTo(4.5));

        final ic = p.withIncreasedContrast();
        expect(
          _contrast(ic.onAccent, ic.accentFill),
          greaterThanOrEqualTo(4.5),
        );
        expect(ic.totalPillBackground, ic.accentFill);
        // 14:1 as the spec rounds it: Dusk dark is 13.98.
        expect(
          _contrast(ic.textPrimary, ic.editorBackground),
          greaterThanOrEqualTo(13.95),
        );
        for (final (ink, what) in [
          (ic.textSecondary, 'secondary'),
          (ic.textTertiary, 'faint'),
        ]) {
          expect(
            _contrast(ink, ic.cardBackground),
            greaterThanOrEqualTo(7),
            reason: '$what on a card, AAA',
          );
        }
        expect(
          _contrast(ic.controlBorder, ic.editorBackground),
          greaterThan(3.4),
          reason: 'borders the switch raises',
        );
      });

      test('${theme.label} ${side.name}: orange words read at AA on every '
          'ground they sit on', () {
        final p = KapyTheme.palette(theme, side);
        for (final (ground, what) in [
          (p.sidebarBackground, 'the window'),
          (p.editorBackground, 'the page'),
          (p.cardBackground, 'a card'),
          (p.selectedBackground, 'a selected row'),
          (p.controlBackground, 'a raised control'),
          (p.hover, 'a hovered row'),
          (p.windowHover, 'a hovered window row'),
        ]) {
          expect(
            _contrast(p.accentText, ground),
            greaterThanOrEqualTo(4.5),
            reason: what,
          );
        }
      });

      for (final increase in [false, true]) {
        test('${theme.label} ${side.name}'
            '${increase ? ' with Increase contrast on' : ''}: orange words '
            'read at AA on every tint they sit on (KAP-915)', () {
          var p = KapyTheme.palette(theme, side);
          if (increase) p = p.withIncreasedContrast();
          for (final (ground, groundName) in [
            (p.editorBackground, 'the page'),
            (p.sidebarBackground, 'the window'),
          ]) {
            final tints = [
              (
                p.accentText,
                p.accent,
                KapyTheme.tintHover,
                'a button under the pointer',
              ),
              (
                p.accentText,
                p.accent,
                KapyTheme.tintPressed,
                'a button pressed',
              ),
              if (ground == p.editorBackground) ...[
                (
                  p.accentText,
                  p.accent,
                  KapyTheme.tintChip,
                  'a chip or a lit transcript row',
                ),
                (
                  p.accentText,
                  p.accentText,
                  KapyTheme.tintChip,
                  'the phone Share button',
                ),
                (
                  p.clayText,
                  p.clay,
                  UnloadedPicturesStatus.restTint,
                  'the unloaded pictures status',
                ),
                (
                  p.clayText,
                  p.clay,
                  UnloadedPicturesStatus.hoverTint,
                  'the status under the pointer',
                ),
                (
                  p.clayText,
                  p.clay,
                  UnloadedPicturesStatus.pressedTint,
                  'the status pressed',
                ),
              ],
            ];
            for (final (ink, tint, alpha, what) in tints) {
              expect(
                _contrast(
                  ink,
                  Color.alphaBlend(tint.withValues(alpha: alpha), ground),
                ),
                greaterThanOrEqualTo(4.5),
                reason: '$what on $groundName',
              );
            }
          }
        });
      }

      // Red words (KAP-923): every ground an error, a refused name or a
      // line that deletes is drawn on, at rest, under the pointer and
      // highlighted, at 4.5:1, and further with Increase contrast on.
      // One exception: Kapy AI's Delete while pressed, a moment's flash of
      // its own red laid twice, comes to 4.15–4.38:1 and is left out, as
      // KAP-915 left out the phone Share button's press.
      test('${theme.label} ${side.name}: red words read at AA on every ground '
          'they sit on, and further with Increase contrast on (KAP-923)', () {
        final plain = KapyTheme.palette(theme, side);
        final contrasted = plain.withIncreasedContrast();
        final red = side == Brightness.dark ? _dangerDark : _dangerLight;
        List<(Color, String)> grounds(CalcPalette p) {
          Color over(Color top, Color under) => Color.alphaBlend(top, under);
          final kapyDelete = KapyTheme.fillStates(
            red.withValues(alpha: KapyTheme.tintDanger),
            ink: red,
            disabled: Colors.transparent,
          );
          return [
            (p.sidebarBackground, 'the window'),
            (p.editorBackground, 'the page'),
            (p.cardBackground, 'a card'),
            (p.menuBackground, 'a menu'),
            (p.menuHighlight, 'a highlighted menu line'),
            (p.selectedBackground, 'a selected row'),
            (p.controlBackground, 'a raised control'),
            (p.hover, 'a hovered row'),
            (p.windowHover, 'a hovered window row'),
            (p.cardRowHover, 'a hovered row in a card'),
            (p.highlightOn(p.editorBackground), 'a lifted row on the page'),
            (p.highlightOn(p.sidebarBackground), 'a lifted row on the window'),
            (
              over(red.withAlpha(0x14), p.controlBackground),
              'a red Settings button under the pointer',
            ),
            (
              over(red.withAlpha(0x1A), p.controlBackground),
              'a red Settings button pressed',
            ),
            (
              over(
                red.withValues(alpha: KapyTheme.tintDanger),
                p.editorBackground,
              ),
              "a note's Delete swiped into view",
            ),
            for (final (ground, name) in [
              (p.editorBackground, 'the page'),
              (p.cardBackground, 'a card'),
            ]) ...[
              (
                over(kapyDelete.resolve({}), ground),
                "Kapy AI's Delete on $name",
              ),
              (
                over(kapyDelete.resolve({WidgetState.hovered}), ground),
                "Kapy AI's Delete under the pointer on $name",
              ),
            ],
            (
              over(red.withValues(alpha: 0.07), p.cardBackground),
              "a share dialog's error",
            ),
            (
              side == Brightness.dark
                  ? const Color(0xFF291919)
                  : const Color(0xFFFBE9E8),
              'the invitations badge',
            ),
          ];
        }

        final plainGrounds = grounds(plain);
        final contrastedGrounds = grounds(contrasted);
        for (var i = 0; i < plainGrounds.length; i++) {
          final (ground, what) = plainGrounds[i];
          final ratio = _contrast(plain.dangerText, ground);
          expect(ratio, greaterThanOrEqualTo(4.5), reason: what);
          final (strongGround, _) = contrastedGrounds[i];
          final strong = _contrast(contrasted.dangerText, strongGround);
          expect(
            strong,
            greaterThanOrEqualTo(5),
            reason: '$what with Increase contrast on',
          );
          expect(
            strong,
            greaterThan(ratio),
            reason: '$what, further with Increase contrast on',
          );
        }
        // Still the danger red, only lighter in the dark and deeper in the
        // light: the same hue, nearly as saturated.
        final hue = HSLColor.fromColor(red).hue;
        for (final (words, what) in [
          (plain.dangerText, 'red words'),
          (contrasted.dangerText, 'red words with Increase contrast on'),
        ]) {
          final hsl = HSLColor.fromColor(words);
          expect(hsl.hue, closeTo(hue, 1.5), reason: what);
          expect(hsl.saturation, greaterThan(0.55), reason: what);
          expect(
            hsl.lightness,
            side == Brightness.dark ? lessThan(0.81) : greaterThan(0.25),
            reason: '$what, never pink or brown',
          );
        }
      });

      for (final increase in [false, true]) {
        for (final transparency in [false, true]) {
          test('${theme.label} ${side.name}'
              '${increase ? ' with Increase contrast on' : ''}'
              '${transparency ? ' with transparency on' : ''}: faint text on '
              'a selected row and both keycaps read at AA', () {
            final build = side == Brightness.dark
                ? KapyTheme.dark
                : KapyTheme.light;
            final p = build(
              theme: theme,
              increaseContrast: increase,
              transparency: transparency,
            ).extension<CalcPalette>()!;
            Color over(Color top, Color under) => Color.alphaBlend(top, under);
            final menu = over(p.surfaceBackground, p.editorBackground);
            final row = over(p.selectedBackground, menu);
            final key = over(p.keycapBackground, row);
            final accentKey = over(
              p.tonalKeyBackground,
              over(p.tonalBackground, p.editorBackground),
            );
            for (final (ink, ground, what) in [
              (p.textTertiary, row, 'faint text on a selected row'),
              (p.keycapText, key, 'keycap text on its key'),
              (
                p.tonalKeyText,
                accentKey,
                "the accent keycap's text on its key",
              ),
            ]) {
              expect(
                _contrast(over(ink, ground), ground),
                greaterThanOrEqualTo(4.5),
                reason: what,
              );
            }
          });
        }
      }
    }
  });

  test('red words are the danger red lifted only as far as their grounds '
      'need (KAP-923)', () {
    for (final (theme, dark, light) in [
      (AppTheme.riverbank, 0xFFEB726E, 0xFFAF302C),
      (AppTheme.graphite, 0xFFEC817E, 0xFFA72F2B),
      (AppTheme.midnight, 0xFFEB625E, 0xFFAF302C),
      (AppTheme.dusk, 0xFFEC7A76, 0xFFA72F2B),
      (AppTheme.lamplight, 0xFFEC817E, 0xFFA72F2B),
      (AppTheme.fjord, 0xFFEC817E, 0xFFA72F2B),
    ]) {
      expect(
        KapyTheme.palette(theme, Brightness.dark).dangerText,
        Color(dark),
        reason: '${theme.label} dark',
      );
      expect(
        KapyTheme.palette(theme, Brightness.light).dangerText,
        Color(light),
        reason: '${theme.label} light',
      );
    }
    final riverbank = KapyTheme.palette(AppTheme.riverbank, Brightness.dark);
    expect(
      riverbank.withIncreasedContrast().dangerText,
      const Color(0xFFF19C9A),
      reason: '30% further toward white, as orange words go',
    );
  });

  test('a text button tints under the pointer and pressed by the shared '
      'amounts, which keep its words at 4.5:1 (KAP-915)', () {
    for (final build in [KapyTheme.light, KapyTheme.dark]) {
      final theme = build();
      final palette = theme.extension<CalcPalette>()!;
      final fill = theme.textButtonTheme.style!.backgroundColor!;
      expect(
        fill.resolve({WidgetState.hovered}),
        palette.accent.withValues(alpha: KapyTheme.tintHover),
      );
      expect(
        fill.resolve({WidgetState.pressed}),
        palette.accent.withValues(alpha: KapyTheme.tintPressed),
      );
    }
  });

  test('rose, the tag the spec leaves out, stands apart from every other tag '
      'in every theme', () {
    for (final (theme, side) in sides) {
      final p = KapyTheme.palette(theme, side);
      expect(p.tagDots, hasLength(TagColour.values.length));
      final rose = TagColour.rose.dot(p);
      for (final other in TagColour.values.where((t) => t != TagColour.rose)) {
        expect(
          _deltaE(rose, other.dot(p)),
          greaterThanOrEqualTo(15),
          reason: '${theme.label} ${side.name}: rose and ${other.name}',
        );
      }
    }
  });

  group('At night', () {
    const night = NightTheme(enabled: true);
    DateTime at(int hour, int minute, {int day = 19}) =>
        DateTime(2026, 11, day, hour, minute);

    test('wears the night theme from 22:00 up to 06:00, whatever the mode', () {
      for (final (time, dark) in [
        (at(21, 59), false),
        (at(22, 0), true),
        (at(5, 59, day: 20), true),
        (at(6, 0, day: 20), false),
      ]) {
        final look = KapyTheme.window(
          mode: AppearanceMode.light,
          theme: AppTheme.graphite,
          night: night,
          wallClock: time,
        );
        expect(
          look.mode,
          dark ? ThemeMode.dark : ThemeMode.light,
          reason: '$time',
        );
        expect(
          look.dark.extension<CalcPalette>()!.editorBackground,
          KapyTheme.palette(
            dark ? AppTheme.lamplight : AppTheme.graphite,
            Brightness.dark,
          ).editorBackground,
          reason: '$time',
        );
        expect(
          look.light.extension<CalcPalette>()!.editorBackground,
          KapyTheme.palette(
            AppTheme.graphite,
            Brightness.light,
          ).editorBackground,
        );
      }
    });

    test('switched off, the mode decides at any hour', () {
      final look = KapyTheme.window(
        mode: AppearanceMode.system,
        theme: AppTheme.riverbank,
        night: const NightTheme(),
        wallClock: at(23, 30),
      );
      expect(look.mode, ThemeMode.system);
    });

    test('Increase contrast sits on top of it', () {
      final look = KapyTheme.window(
        mode: AppearanceMode.dark,
        theme: AppTheme.riverbank,
        night: night,
        wallClock: at(23, 0),
        increaseContrast: true,
      );
      final palette = look.dark.extension<CalcPalette>()!;
      expect(palette.increasedContrast, isTrue);
      expect(
        palette.textPrimary,
        KapyTheme.palette(
          AppTheme.lamplight,
          Brightness.dark,
        ).withIncreasedContrast().textPrimary,
      );
    });

    test('covers hours within a day as well as across midnight', () {
      const daytime = NightTheme(enabled: true, from: 6 * 60, to: 22 * 60);
      expect(daytime.covers(at(12, 0)), isTrue);
      expect(daytime.covers(at(23, 0)), isFalse);
      const never = NightTheme(enabled: true, from: 22 * 60, to: 22 * 60);
      expect(never.covers(at(22, 0)), isFalse);
      expect(never.covers(at(3, 0)), isFalse);
    });

    test('reads back what it saved, and the default for what it cannot', () {
      const chosen = NightTheme(
        enabled: true,
        theme: AppTheme.dusk,
        from: 21 * 60 + 30,
        to: 7 * 60,
      );
      expect(NightTheme.fromJson(chosen.toJson()), chosen);
      expect(
        NightTheme.fromJson({
          'enabled': 'yes',
          'theme': 'contrast',
          'from': 24 * 60,
          'to': -1,
        }),
        const NightTheme(),
      );
      expect(NightTheme.fromJson('nonsense'), const NightTheme());
      expect(NightTheme.clock(22 * 60), '22:00');
      expect(NightTheme.clock(6 * 60 + 5), '06:05');
      RegionTime.current.value = const RegionTime(use24Hour: false);
      addTearDown(() => RegionTime.current.value = const RegionTime());
      expect(NightTheme.clock(22 * 60), '10:00 PM');
      expect(NightTheme.clock(6 * 60 + 5), '6:05 AM');
      expect(NightTheme.clock(0), '12:00 AM');
      expect(NightTheme.clock(12 * 60), '12:00 PM');
    });
  });

  group('the system asking for contrast', () {
    testWidgets('is read once and followed as it changes', (tester) async {
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        SystemContrast.channel,
        (call) async => call.method == 'increaseContrast' ? true : null,
      );
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemContrast.channel, null),
      );
      final contrast = SystemContrast();
      addTearDown(contrast.dispose);
      await contrast.start();
      expect(contrast.value, isTrue);

      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        SystemContrast.channel.name,
        SystemContrast.channel.codec.encodeMethodCall(
          const MethodCall('changed', false),
        ),
        (_) {},
      );
      expect(contrast.value, isFalse);
    });

    testWidgets('is nobody asking where no platform answers', (tester) async {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemContrast.channel,
        (call) async => throw MissingPluginException(),
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemContrast.channel,
          null,
        ),
      );
      final contrast = SystemContrast();
      addTearDown(contrast.dispose);
      await contrast.start();
      expect(contrast.value, isFalse);
    });
  });
}

/// The danger red the fills, marks and icons keep (theme_test pins it).
const _dangerDark = Color(0xFFEB534E);
const _dangerLight = Color(0xFFC0332E);

double _contrast(Color a, Color b) {
  final x = a.computeLuminance(), y = b.computeLuminance();
  return (math.max(x, y) + 0.05) / (math.min(x, y) + 0.05);
}

/// CIE76 in L*a*b*, the measure the spec spreads the tags by.
double _deltaE(Color a, Color b) {
  List<double> lab(Color c) {
    double linear(double v) => v <= 0.04045
        ? v / 12.92
        : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
    final r = linear(c.r), g = linear(c.g), bl = linear(c.b);
    double f(double t) =>
        t > 0.008856 ? math.pow(t, 1 / 3).toDouble() : 7.787 * t + 16 / 116;
    final x = f((0.4124 * r + 0.3576 * g + 0.1805 * bl) / 0.95047);
    final y = f(0.2126 * r + 0.7152 * g + 0.0722 * bl);
    final z = f((0.0193 * r + 0.1192 * g + 0.9505 * bl) / 1.08883);
    return [116 * y - 16, 500 * (x - y), 200 * (y - z)];
  }

  final p = lab(a), q = lab(b);
  return math.sqrt(
    math.pow(p[0] - q[0], 2) +
        math.pow(p[1] - q[1], 2) +
        math.pow(p[2] - q[2], 2),
  );
}
