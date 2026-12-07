part of '../settings_dialog.dart';

extension _AppearanceSection on _SettingsDialogState {
  /// The slider's left end is Off, and the rest of it is the amount from its
  /// subtlest to its clearest, so "on, at the subtlest" never reads as off.
  static const double _transparencyFloor = 0.08;

  List<_Group> _appearanceGroups() {
    final prefs = widget.layoutPrefs;
    final touch = !AppPlatform.hasPointer;
    final night = prefs.nightTheme;
    // The app puts every platform's request for more contrast here, the ones
    // Flutter cannot read included.
    final systemAsks = MediaQuery.highContrastOf(context);
    final scale = prefs.editorTextScale;
    final percent = '${(scale * 100).round()}%';
    final transparency = prefs.transparencyEnabled
        ? _transparencyFloor +
              (1 - _transparencyFloor) * prefs.transparencyAmount
        : 0.0;
    final zoom = prefs.zoom;
    final zoomPercent = '${(zoom * 100).round()}%';
    return [
      _Group(null, [
        _Setting(
          'mode-setting',
          'Mode',
          keywords: ['dark mode', 'light mode', 'night', 'colour', 'color'],
          value: prefs.appearance.label,
          changed: prefs.appearance != AppearanceMode.system,
          wide: true,
          control: touch
              ? SettingsSegmented<AppearanceMode>(
                  options: AppearanceMode.values,
                  selected: prefs.appearance,
                  labelFor: (mode) => mode.label,
                  keyFor: (mode) => ValueKey('appearance-${mode.name}'),
                  onSelected: (mode) => prefs.appearance = mode,
                )
              : AppearanceModes(
                  theme: prefs.theme,
                  selected: prefs.appearance,
                  onSelected: (mode) => prefs.appearance = mode,
                ),
        ),
        _Setting(
          'theme-setting',
          'Theme',
          keywords: [
            'colour',
            'color',
            'palette',
            'scheme',
            for (final theme in AppTheme.values) theme.label,
          ],
          value: prefs.theme.label,
          changed: prefs.theme != AppTheme.riverbank,
          wide: true,
          control: ThemeSwatches(
            selected: prefs.theme,
            onSelected: (theme) => prefs.theme = theme,
          ),
        ),
        _toggle(
          'increase-contrast-setting',
          'Increase contrast',
          touch
              ? 'Stronger text and borders in any theme.'
              : 'Stronger text, borders and tag labels in any theme. Turns '
                    'on with your system setting.',
          value: prefs.increaseContrast ?? systemAsks,
          onChanged: (on) => prefs.setIncreaseContrast(on, asks: systemAsks),
          byDefault: systemAsks,
          keywords: [
            'accessibility',
            'high contrast',
            'legibility',
            'readability',
            'borders',
          ],
        ),
      ]),
      _Group('At night', [
        _toggle(
          'night-theme-setting',
          'Use a different theme at night',
          touch
              ? 'Switches back in the morning.'
              : 'It switches by itself, and back again in the morning.',
          value: night.enabled,
          onChanged: (on) => prefs.nightTheme = night.copyWith(enabled: on),
          byDefault: false,
          keywords: ['bedtime', 'evening', 'schedule', 'sleep', 'late'],
        ),
        if (night.enabled) ...[
          _Setting(
            'night-theme-choice-setting',
            'Night theme',
            keywords: ['bedtime', 'evening'],
            value: night.theme.label,
            changed: night.theme != const NightTheme().theme,
            control: SettingsMenuButton(
              key: const ValueKey('night-theme-button'),
              leading: ThemeSwatch(night.theme, size: 8),
              label: night.theme.label,
              onPressed: _chooseNightTheme,
            ),
          ),
          _Setting(
            'night-hours-setting',
            'From',
            keywords: ['bedtime', 'hours', 'time', 'until'],
            value:
                '${NightTheme.clock(night.from)} to '
                '${NightTheme.clock(night.to)}',
            changed:
                night.from != const NightTheme().from ||
                night.to != const NightTheme().to,
            control: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SettingsMenuButton(
                  key: const ValueKey('night-from-button'),
                  label: NightTheme.clock(night.from),
                  chevron: false,
                  onPressed: () => _chooseNightHour(start: true),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  child: Text(
                    'to',
                    style: chromeStyle(
                      size: 12,
                      line: 14,
                      weight: AppWeight.regular,
                      color: context.palette.textSecondary,
                    ),
                  ),
                ),
                SettingsMenuButton(
                  key: const ValueKey('night-to-button'),
                  label: NightTheme.clock(night.to),
                  chevron: false,
                  onPressed: () => _chooseNightHour(start: false),
                ),
              ],
            ),
          ),
        ],
      ]),
      if (LayoutPrefs.supportsTransparency)
        _Group(null, [
          _Setting(
            'transparency-setting',
            'Transparency',
            subtitle: 'Let the desktop show through the window',
            keywords: [
              'blur',
              'glass',
              'translucent',
              'see-through',
              'opacity',
            ],
            value: prefs.transparencyEnabled ? 'On' : 'Off',
            changed: prefs.transparencyEnabled,
            wide: true,
            control: _TransparencySlider(
              value: transparency,
              onChanged: (value) {
                prefs.transparencyEnabled = value >= _transparencyFloor / 2;
                if (!prefs.transparencyEnabled) return;
                prefs.transparencyAmount =
                    ((value - _transparencyFloor) / (1 - _transparencyFloor))
                        .clamp(0.0, 1.0);
              },
            ),
          ),
        ]),
      _Group(
        'Paper and text',
        [
          _choice<PaperStyle>(
            'paper-setting',
            'Paper',
            touch ? 'The background behind your writing' : null,
            options: PaperStyle.values,
            selected: prefs.paperStyle,
            label: (paper) => paper.label,
            onSelected: (paper) => prefs.paperStyle = paper,
            byDefault: PaperStyle.plain,
            keyPrefix: 'paper-style',
            keywords: ['ruled', 'lined', 'notepad', 'plain', 'texture'],
          ),
          if (EditorMetrics.page)
            _choice<PageWidth>(
              'page-width-setting',
              'Page width',
              'How wide notes are in the window',
              options: PageWidth.values,
              selected: prefs.pageWidth,
              label: (width) => width.label,
              onSelected: (width) => prefs.pageWidth = width,
              byDefault: PageWidth.standard,
              keyPrefix: 'page-width',
              keywords: ['wider', 'narrow', 'margins', 'column', 'full width'],
            ),
          _choice<WritingFont>(
            'writing-font-setting',
            'Writing font',
            prefs.writingFont.description,
            options: WritingFont.values,
            selected: prefs.writingFont,
            label: (font) => switch (font) {
              WritingFont.monospace => 'Mono',
              WritingFont.handwritten when !AppPlatform.hasPointer => 'Hand',
              _ => font.label,
            },
            onSelected: (font) => prefs.writingFont = font,
            byDefault: WritingFont.clean,
            keyPrefix: 'writing-font',
            styleFor: (font) {
              // Mixed is named in the hand its titles are written in.
              final shown = font == WritingFont.mixed
                  ? WritingFont.handwritten
                  : font;
              return TextStyle(
                fontFamily: shown.fontFamily,
                fontFamilyFallback: shown.fontFamilyFallback,
                fontVariations: shown.fontVariations,
              );
            },
            keywords: [
              'font',
              'typeface',
              'handwritten',
              'mono',
              'clean',
              'pixel',
              'retro',
            ],
          ),
          _Setting(
            'note-text-size-setting',
            'Note text size',
            subtitle: 'Text inside notes',
            keywords: ['bigger text', 'larger', 'smaller', 'font size'],
            value: percent,
            changed: scale != LayoutPrefs.defaultEditorTextScale,
            control: SettingsStepper(
              label: percent,
              onDecrease: scale > LayoutPrefs.minEditorTextScale
                  ? prefs.decreaseEditorTextSize
                  : null,
              onIncrease: scale < LayoutPrefs.maxEditorTextScale
                  ? prefs.increaseEditorTextSize
                  : null,
            ),
          ),
          _choice<AppTextSize>(
            'app-text-size-setting',
            'Interface text size',
            'Menus, lists and labels',
            options: AppTextSize.values,
            selected: prefs.appTextSize,
            label: (size) => size.label,
            onSelected: (size) => prefs.appTextSize = size,
            byDefault: AppTextSize.standard,
            keyPrefix: 'app-text-size',
            keywords: ['font size', 'ui scale', 'bigger text', 'larger'],
          ),
          if (!touch)
            _Setting(
              'zoom-setting',
              'Zoom',
              subtitle: 'The whole window',
              keywords: [
                'ui scale',
                'bigger',
                'larger',
                'smaller',
                'magnify',
                'text size',
              ],
              value: zoomPercent,
              changed: zoom != 1,
              control: SettingsStepper(
                label: zoomPercent,
                onDecrease: zoom > LayoutPrefs.zoomLevels.first
                    ? prefs.zoomOut
                    : null,
                onIncrease: zoom < LayoutPrefs.zoomLevels.last
                    ? prefs.zoomIn
                    : null,
              ),
            ),
        ],
        lead: AppPlatform.hasPointer ? _AppearancePreview(prefs: prefs) : null,
      ),
    ];
  }
}

/// Transparency as one slider whose left end is Off.
class _TransparencySlider extends StatelessWidget {
  const _TransparencySlider({required this.value, required this.onChanged});

  final double value;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final end = TextStyle(fontSize: 12, color: palette.textTertiary);
    final slider = SliderTheme(
      data: SliderThemeData(
        trackHeight: 4,
        activeTrackColor: palette.accentFill,
        inactiveTrackColor: palette.switchTrackOff,
        thumbColor: palette.switchThumb,
        overlayColor: Colors.transparent,
        thumbShape: const RoundSliderThumbShape(
          enabledThumbRadius: 8,
          elevation: 1.5,
        ),
        overlayShape: const RoundSliderOverlayShape(overlayRadius: 10),
        trackShape: const RoundedRectSliderTrackShape(),
      ),
      child: Slider(
        key: const ValueKey('transparency-slider'),
        value: value,
        onChanged: onChanged,
        semanticFormatterCallback: (value) =>
            value <= 0 ? 'Off' : '${(value * 100).round()}%',
      ),
    );
    return Row(
      mainAxisSize: AppPlatform.hasPointer
          ? MainAxisSize.min
          : MainAxisSize.max,
      children: [
        Text('Off', style: end),
        const SizedBox(width: 4),
        if (AppPlatform.hasPointer)
          Flexible(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 160),
              child: slider,
            ),
          )
        else
          Expanded(child: slider),
        const SizedBox(width: 4),
        Text('More', style: end),
      ],
    );
  }
}
