part of '../settings_dialog.dart';

extension _AppearanceSection on _SettingsDialogState {
  /// The slider's left end is Off, and the rest of it is the amount from its
  /// subtlest to its clearest, so "on, at the subtlest" never reads as off.
  static const double _transparencyFloor = 0.08;

  List<_Group> _appearanceGroups() {
    final prefs = widget.layoutPrefs;
    final touch = !AppPlatform.hasPointer;
    final night = prefs.nightTheme;
    final brightness = context.palette.brightness;
    final light = KapyTheme.palette(prefs.theme, Brightness.light);
    final dark = KapyTheme.palette(prefs.theme, Brightness.dark);
    // The app puts every platform's request for more contrast here, the ones
    // Flutter cannot read included.
    final systemAsks = MediaQuery.highContrastOf(context);
    final transparency = prefs.transparencyEnabled
        ? _transparencyFloor +
              (1 - _transparencyFloor) * prefs.transparencyAmount
        : 0.0;
    final zoom = prefs.zoom;
    final zoomPercent = '${(zoom * 100).round()}%';
    final hours =
        '${NightTheme.clock(night.from)}–${NightTheme.clock(night.to)}';
    final hoursChanged =
        night.from != const NightTheme().from ||
        night.to != const NightTheme().to;
    const hoursKeywords = ['from', 'bedtime', 'hours', 'time', 'until'];
    final resetHours = hoursChanged
        ? () => prefs.nightTheme = night.copyWith(
            from: const NightTheme().from,
            to: const NightTheme().to,
          )
        : null;
    final resetAppearance = _resetTo(
      prefs.appearance,
      AppearanceMode.system,
      (mode) => prefs.appearance = mode,
    );
    final resetTheme = _resetTo(
      prefs.theme,
      AppTheme.riverbank,
      (theme) => prefs.theme = theme,
    );
    return [
      _Group(
        null,
        [
          _Setting(
            'mode-setting',
            'Light or dark',
            about: 'Auto follows $_yourDevice',
            keywords: [
              'mode',
              'dark mode',
              'light mode',
              'night',
              'auto',
              'system',
              'colour',
              'color',
            ],
            value: prefs.appearance.label,
            reset: resetAppearance,
            row: _PictureRow(
              title: 'Light or dark',
              onReset: resetAppearance,
              choices: _PictureChoices<AppearanceMode>(
                options: AppearanceMode.values,
                selected: prefs.appearance,
                onSelected: (mode) => prefs.appearance = mode,
                labelFor: (mode) => mode.label,
                keyFor: (mode) => ValueKey('appearance-${mode.name}'),
                size: const Size(80, 52),
                gap: 14,
                picture: (mode) => KapyWindowPicture(
                  mode == AppearanceMode.dark ? dark : light,
                  right: mode == AppearanceMode.system ? dark : null,
                ),
              ),
            ),
          ),
          _Setting(
            'theme-setting',
            'Theme',
            about: 'Every theme has a light and a dark side',
            keywords: [
              'colour',
              'color',
              'palette',
              'scheme',
              for (final theme in AppTheme.values) theme.label,
            ],
            value: prefs.theme.label,
            reset: resetTheme,
            row: _PictureRow(
              title: 'Theme',
              onReset: resetTheme,
              choices: _PictureChoices<AppTheme>(
                options: AppTheme.values,
                selected: prefs.theme,
                onSelected: (theme) => prefs.theme = theme,
                labelFor: (theme) => theme.label,
                keyFor: (theme) => ValueKey('theme-${theme.name}'),
                size: const Size(56, 38),
                gap: touch ? 6 : 10,
                tooltipFor: (theme) => switch (theme.badge) {
                  final badge? =>
                    '${theme.label} · $badge\n${theme.description}',
                  null => '${theme.label}\n${theme.description}',
                },
                picture: (theme) =>
                    KapyWindowPicture(KapyTheme.palette(theme, brightness)),
              ),
            ),
          ),
        ],
        note:
            'Auto follows $_yourDevice. Every theme has a light and a dark '
            'side.',
      ),
      _Group(
        null,
        [
          _toggle(
            'increase-contrast-setting',
            'Increase contrast',
            'Stronger text, borders and tag labels',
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
        ],
        note: touch
            ? 'Stronger text, borders and tag labels.'
            : 'Stronger text, borders and tag labels. Turns on with '
                  '$_yourDevice’s setting.',
      ),
      _Group('At night', [
        _toggle(
          'night-theme-setting',
          'Different theme at night',
          'Switches by itself, and back in the morning',
          value: night.enabled,
          onChanged: (on) => prefs.nightTheme = night.copyWith(enabled: on),
          byDefault: false,
          keywords: [
            'use a different theme at night',
            'bedtime',
            'evening',
            'schedule',
            'sleep',
            'late',
          ],
        ),
        if (night.enabled) ...[
          _picker(
            'night-theme-choice-setting',
            'Night theme',
            value: night.theme.label,
            leading: touch ? null : ThemeSwatch(night.theme, size: 11),
            reset: _resetTo(
              night.theme,
              const NightTheme().theme,
              (theme) => prefs.nightTheme = night.copyWith(theme: theme),
            ),
            buttonKey: const ValueKey('night-theme-button'),
            keywords: ['bedtime', 'evening'],
            onPressed: () => unawaited(_chooseNightTheme()),
          ),
          if (touch)
            _picker(
              'night-hours-setting',
              'Hours',
              value: hours,
              reset: resetHours,
              buttonKey: const ValueKey('night-hours-button'),
              keywords: hoursKeywords,
              onPressed: () => unawaited(_chooseNightHours()),
            )
          else
            _Setting(
              'night-hours-setting',
              'Hours',
              keywords: hoursKeywords,
              value: hours,
              reset: resetHours,
              control: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SettingsMenuButton(
                    key: const ValueKey('night-from-button'),
                    label: NightTheme.clock(night.from),
                    onPressed: () => _chooseNightHour(start: true),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    child: Text(
                      'to',
                      style: chromeStyle(
                        size: 13,
                        line: 16,
                        weight: AppWeight.regular,
                        color: context.palette.textTertiary,
                      ),
                    ),
                  ),
                  SettingsMenuButton(
                    key: const ValueKey('night-to-button'),
                    label: NightTheme.clock(night.to),
                    onPressed: () => _chooseNightHour(start: false),
                  ),
                ],
              ),
            ),
        ],
      ], note: 'Switches by itself, and back in the morning.'),
      _Group(
        'Size',
        [
          _Setting(
            'app-text-size-setting',
            'Text size',
            about: 'For menus, lists and labels',
            keywords: [
              'interface text size',
              'font size',
              'ui scale',
              'bigger text',
              'larger',
            ],
            value: prefs.appTextSize.label,
            reset: _resetTo(
              prefs.appTextSize,
              AppTextSize.standard,
              (size) => prefs.appTextSize = size,
            ),
            control: touch
                ? _textSizeStepper(prefs)
                : _TextSizeChoice(
                    selected: prefs.appTextSize,
                    onSelected: (size) => prefs.appTextSize = size,
                  ),
          ),
          if (!touch)
            _Setting(
              'zoom-setting',
              'Zoom',
              about: 'Scales everything, notes included',
              keywords: [
                'ui scale',
                'bigger',
                'larger',
                'smaller',
                'magnify',
                'text size',
              ],
              value: zoomPercent,
              reset: zoom != 1 ? prefs.resetZoom : null,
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
        note: touch
            ? 'For menus, lists and labels. Note text size is in Notes.'
            : 'Text size is for menus, lists and labels. Zoom scales '
                  'everything, notes included${_zoomKeys()}.',
      ),
      if (LayoutPrefs.supportsTransparency)
        _Group('Window', [
          _Setting(
            'transparency-setting',
            'Transparency',
            about: 'Lets your desktop show through the window',
            keywords: [
              'blur',
              'glass',
              'translucent',
              'see-through',
              'opacity',
            ],
            value: prefs.transparencyEnabled ? 'On' : 'Off',
            reset: prefs.transparencyEnabled
                ? () => prefs.transparencyEnabled = false
                : null,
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
        ], note: 'Lets your desktop show through the window.'),
    ];
  }

  /// " (⌘+ and ⌘−)", or nothing when zoom has no keys of its own.
  String _zoomKeys() {
    final zoomIn = _keys(ShortcutAction.zoomIn);
    final zoomOut = _keys(ShortcutAction.zoomOut);
    if (zoomIn.isEmpty || zoomOut.isEmpty) return '';
    return ' ($zoomIn and $zoomOut)';
  }

  /// A phone's Text size: the three sizes a step at a time, as a percentage.
  Widget _textSizeStepper(LayoutPrefs prefs) {
    const sizes = AppTextSize.values;
    final index = sizes.indexOf(prefs.appTextSize);
    return SettingsStepper(
      label: '${(prefs.appTextSize.scaleFactor * 100).round()}%',
      onDecrease: index > 0 ? () => prefs.appTextSize = sizes[index - 1] : null,
      onIncrease: index < sizes.length - 1
          ? () => prefs.appTextSize = sizes[index + 1]
          : null,
    );
  }

  /// A phone's Hours: when the night starts, then when it ends.
  Future<void> _chooseNightHours() async {
    if (await _chooseNightHour(start: true) && mounted) {
      await _chooseNightHour(start: false);
    }
  }

  /// "your Mac", "your PC", "your iPhone": what Auto and contrast follow.
  String get _yourDevice =>
      'your ${AppPlatform.isWindows ? 'PC' : kapyDeviceWord}';
}

/// Text size beside a pointer: "Aa" at each of the three sizes, the chosen
/// one raised on the track.
class _TextSizeChoice extends StatelessWidget {
  const _TextSizeChoice({required this.selected, required this.onSelected});

  final AppTextSize selected;
  final ValueChanged<AppTextSize> onSelected;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final light = palette.brightness == Brightness.light;
    final raised = light
        ? palette.cardBackground
        : Color.alphaBlend(
            palette.textPrimary.withValues(alpha: 0.09),
            palette.controlBackground,
          );
    Widget segment(AppTextSize size) {
      final chosen = size == selected;
      final (font, line) = switch (size) {
        AppTextSize.small => (11.0, 15.0),
        AppTextSize.standard => (14.0, 18.0),
        AppTextSize.large => (18.0, 22.0),
      };
      return Tooltip(
        message: size.label,
        child: Semantics(
          button: true,
          selected: chosen,
          inMutuallyExclusiveGroup: true,
          label: size.label,
          child: InkWell(
            key: ValueKey('app-text-size-${size.name}'),
            onTap: () {
              if (!chosen) onSelected(size);
            },
            borderRadius: BorderRadius.circular(5),
            child: Container(
              width: 42,
              height: 28,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: chosen ? raised : null,
                borderRadius: BorderRadius.circular(5),
                border: chosen && palette.increasedContrast
                    ? Border.all(color: palette.selectedBorder)
                    : null,
                boxShadow: chosen && light
                    ? const [
                        BoxShadow(
                          color: Color(0x1A000000),
                          offset: Offset(0, 1),
                          blurRadius: 2,
                        ),
                        BoxShadow(color: Color(0x0F000000), spreadRadius: 0.5),
                      ]
                    : null,
              ),
              child: ExcludeSemantics(
                child: Text(
                  'Aa',
                  style: chromeStyle(
                    size: font,
                    line: line,
                    weight: AppWeight.medium,
                    color: chosen ? palette.textPrimary : palette.textSecondary,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: palette.controlBackground,
        borderRadius: BorderRadius.circular(7),
        border: palette.increasedContrast
            ? Border.all(color: palette.controlBorder)
            : null,
      ),
      child: InkLayer(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final size in AppTextSize.values) ...[
              if (size != AppTextSize.values.first) const SizedBox(width: 2),
              segment(size),
            ],
          ],
        ),
      ),
    );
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
    final end = chromeStyle(
      size: 12,
      line: 16,
      weight: AppWeight.regular,
      color: palette.textTertiary,
    );
    final slider = SliderTheme(
      data: SliderThemeData(
        trackHeight: 4,
        activeTrackColor: palette.accentFill,
        inactiveTrackColor: palette.controlBackground,
        thumbColor: palette.switchThumb,
        overlayColor: Colors.transparent,
        thumbShape: const RoundSliderThumbShape(
          enabledThumbRadius: 8,
          elevation: 1.5,
        ),
        overlayShape: const RoundSliderOverlayShape(overlayRadius: 8),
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
        const SizedBox(width: 2),
        if (AppPlatform.hasPointer)
          Flexible(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 176),
              child: slider,
            ),
          )
        else
          Expanded(child: slider),
        const SizedBox(width: 2),
        Text('More', style: end),
      ],
    );
  }
}
