import 'package:material_ui/material_ui.dart';

import '../core/appearance.dart';
import '../core/platform.dart';
import '../core/theme.dart';
import 'large_text.dart';

/// Onboarding's appearance step: Auto, half light and half dark, then Light
/// and Dark, each a window in the chosen theme's own colours with its name
/// under it. On a [phone] the windows have no traffic lights.
class AppearanceModes extends StatelessWidget {
  const AppearanceModes({
    super.key,
    required this.theme,
    required this.selected,
    required this.onSelected,
    this.phone = false,
  });

  final AppTheme theme;
  final AppearanceMode selected;
  final ValueChanged<AppearanceMode> onSelected;
  final bool phone;

  /// The chosen window's ring is drawn outside it, so each window carries
  /// this much room all round for the ring to sit inside its own bounds.
  static const _ring = 2.0;

  @override
  Widget build(BuildContext context) {
    final ground = context.palette;
    final light = KapyTheme.palette(theme, Brightness.light);
    final dark = KapyTheme.palette(theme, Brightness.dark);
    const lights = [Color(0xFFFF5F57), Color(0xFFFEBC2E), Color(0xFF28C840)];
    const width = 92.0;
    const height = 60.0;

    Widget window(AppearanceMode mode) {
      final chosen = mode == selected;
      BoxDecoration fill(Color Function(CalcPalette p) tone) => BoxDecoration(
        gradient: LinearGradient(
          colors: switch (mode) {
            AppearanceMode.system => [
              tone(light),
              tone(light),
              tone(dark),
              tone(dark),
            ],
            AppearanceMode.light => [tone(light), tone(light)],
            AppearanceMode.dark => [tone(dark), tone(dark)],
          },
          stops: mode == AppearanceMode.system ? const [0, 0.5, 0.5, 1] : null,
        ),
      );

      final preview = Container(
        key: ValueKey('appearance-window-${mode.name}'),
        width: width,
        height: height,
        clipBehavior: Clip.antiAlias,
        foregroundDecoration: BoxDecoration(
          borderRadius: BorderRadius.circular(5),
          border: Border.all(
            color: chosen ? ground.selectedBorder : ground.switchTrackOff,
            width: chosen ? _ring : 1,
            strokeAlign: BorderSide.strokeAlignOutside,
          ),
        ),
        decoration: fill(
          (p) => p.controlBackground,
        ).copyWith(borderRadius: BorderRadius.circular(5)),
        child: Align(
          alignment: Alignment.topCenter,
          child: Container(
            height: height / 4,
            decoration: fill((p) => p.switchTrackOff),
            padding: const EdgeInsets.only(left: 3),
            alignment: Alignment.centerLeft,
            child: Row(
              children: [
                if (!phone)
                  for (final colour in lights) ...[
                    if (colour != lights.first) const SizedBox(width: 1.5),
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: colour,
                        shape: BoxShape.circle,
                      ),
                      child: const SizedBox.square(dimension: 2),
                    ),
                  ],
              ],
            ),
          ),
        ),
      );
      return Semantics(
        button: true,
        selected: chosen,
        inMutuallyExclusiveGroup: true,
        label: mode.label,
        child: InkWell(
          key: ValueKey('appearance-${mode.name}'),
          onTap: chosen ? null : () => onSelected(mode),
          borderRadius: BorderRadius.circular(7),
          child: Padding(
            padding: const EdgeInsets.all(_ring),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                preview,
                const SizedBox(height: 6),
                ExcludeSemantics(
                  child: Text(
                    mode.label,
                    style: TextRole.secondary.inColor(
                      chosen ? ground.textPrimary : ground.textSecondary,
                      touch: false,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final mode in AppearanceMode.values) ...[
          if (mode != AppearanceMode.values.first)
            const SizedBox(width: 14 - 2 * _ring),
          window(mode),
        ],
      ],
    );
  }
}

/// Kapy Notes as a small window in [palette]'s colours: the notes list with
/// its traffic lights, and a page with a few lines and a result. With
/// [right], its right half is drawn in that palette instead, as Auto is.
class KapyWindowPicture extends StatelessWidget {
  const KapyWindowPicture(this.palette, {super.key, this.right});

  final CalcPalette palette;
  final CalcPalette? right;

  static const _lights = [
    Color(0xFFFF5F57),
    Color(0xFFFEBC2E),
    Color(0xFF28C840),
  ];

  static Widget _window(CalcPalette p) {
    final line = Color.alphaBlend(
      p.textTertiary.withValues(alpha: 0.3),
      p.editorBackground,
    );
    Widget bar(double width, double height, {double opacity = 1}) =>
        FractionallySizedBox(
          widthFactor: width,
          alignment: Alignment.centerLeft,
          child: Container(
            height: height,
            decoration: BoxDecoration(
              color: line.withValues(alpha: opacity),
              borderRadius: BorderRadius.circular(2),
            ),
          ),
        );
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          flex: 3,
          child: ColoredBox(
            color: p.sidebarBackground,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 5),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    height: 3,
                    child: ClipRect(
                      child: OverflowBox(
                        alignment: Alignment.centerLeft,
                        maxWidth: double.infinity,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            for (final colour in _lights) ...[
                              if (colour != _lights.first)
                                const SizedBox(width: 2),
                              DecoratedBox(
                                decoration: BoxDecoration(
                                  color: colour,
                                  shape: BoxShape.circle,
                                ),
                                child: const SizedBox.square(dimension: 3),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 5),
                  bar(0.8, 3),
                  const SizedBox(height: 3),
                  bar(0.6, 3),
                ],
              ),
            ),
          ),
        ),
        Expanded(
          flex: 7,
          child: ColoredBox(
            color: p.editorBackground,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  bar(0.6, 4),
                  const SizedBox(height: 4),
                  bar(0.85, 3, opacity: 0.7),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Expanded(flex: 3, child: bar(1, 3, opacity: 0.7)),
                      const SizedBox(width: 3),
                      Container(
                        width: 12,
                        height: 5,
                        decoration: BoxDecoration(
                          color: p.accent,
                          borderRadius: BorderRadius.circular(9),
                        ),
                      ),
                      const Spacer(),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final right = this.right;
    if (right == null) return _window(palette);
    return LayoutBuilder(
      builder: (context, box) => Stack(
        fit: StackFit.expand,
        children: [
          _window(palette),
          Positioned(
            top: 0,
            bottom: 0,
            right: 0,
            width: box.maxWidth / 2,
            child: ClipRect(
              child: OverflowBox(
                alignment: Alignment.centerRight,
                minWidth: box.maxWidth,
                maxWidth: box.maxWidth,
                child: _window(right),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A theme as a coin: its dark page on the left, its light page on the right.
class ThemeSwatch extends StatelessWidget {
  const ThemeSwatch(this.theme, {super.key, this.size = 16});

  final AppTheme theme;
  final double size;

  @override
  Widget build(BuildContext context) {
    final dark = KapyTheme.palette(theme, Brightness.dark).sidebarBackground;
    final light = KapyTheme.palette(theme, Brightness.light).sidebarBackground;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(
          colors: [dark, dark, light, light],
          stops: const [0, 0.5, 0.5, 1],
        ),
        border: Border.all(
          color: context.palette.switchTrackOff,
          strokeAlign: BorderSide.strokeAlignOutside,
        ),
      ),
    );
  }
}

/// The six themes as swatches, the chosen one named beside them and ringed
/// in the accent. Each theme's line about itself, and its Default, Dark only
/// or New, is in its tooltip.
class ThemeSwatches extends StatelessWidget {
  const ThemeSwatches({
    super.key,
    required this.selected,
    required this.onSelected,
  });

  final AppTheme selected;
  final ValueChanged<AppTheme> onSelected;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final pointer = AppPlatform.hasPointer;
    final size = pointer ? 16.0 : 24.0;

    Widget swatch(AppTheme theme) {
      final chosen = theme == selected;
      final badge = theme.badge;
      return Tooltip(
        message: badge == null
            ? '${theme.label}\n${theme.description}'
            : '${theme.label} · $badge\n${theme.description}',
        child: Semantics(
          button: true,
          selected: chosen,
          inMutuallyExclusiveGroup: true,
          label: theme.label,
          child: InkWell(
            key: ValueKey('theme-${theme.name}'),
            onTap: () => onSelected(theme),
            customBorder: const CircleBorder(),
            child: Container(
              width: size + 6,
              height: size + 6,
              margin: const EdgeInsets.symmetric(horizontal: 1),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: chosen ? palette.selectedBorder : Colors.transparent,
                  width: 1.5,
                ),
              ),
              child: ThemeSwatch(theme, size: size),
            ),
          ),
        ),
      );
    }

    final name = TextRole.body.inColor(palette.textSecondary);
    // Larger text: the theme's name goes above the swatches, whole.
    if (textEnlarged(context)) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(selected.label, textAlign: TextAlign.center, style: name),
          const SizedBox(height: 4),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [for (final theme in AppTheme.values) swatch(theme)],
          ),
        ],
      );
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 120),
            child: Text(
              selected.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: name,
            ),
          ),
        ),
        const SizedBox(width: 4),
        for (final theme in AppTheme.values) swatch(theme),
      ],
    );
  }
}
