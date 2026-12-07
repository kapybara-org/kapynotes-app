part of '../settings_dialog.dart';

/// General's sheet of rarely changed settings, as a search result names it.
const _advancedPage = 'advanced';

/// One suggestion at the top of General: something worth doing, with the
/// one action that does it. It goes away once done, or when closed.
class _Suggestion {
  const _Suggestion({
    required this.id,
    required this.title,
    required this.line,
    required this.tile,
    required this.action,
    required this.onAction,
    this.prominent = false,
  });

  final String id;
  final String title;
  final String line;
  final SettingsTile tile;
  final String action;
  final VoidCallback onAction;
  final bool prominent;
}

extension _GeneralSection on _SettingsDialogState {
  /// The suggestions that apply here and now, minus any closed with ×.
  List<_Suggestion> _suggestions() {
    final prefs = widget.layoutPrefs;
    final dismissed = prefs.settingsSuggestionsDismissed;
    final account = widget.account;
    final ai = _kapyAi;
    final integration = widget.desktopIntegration;
    final takenShortcut = integration == null
        ? null
        : ShortcutAction.values
              .where((action) => action.group == _ShortcutGroup.fromAnywhere)
              .where(integration.isTaken)
              .firstOrNull;
    final microphone = _permissions[AppPermission.microphone];
    final touch = !AppPlatform.hasPointer;
    final all = [
      if (account != null && account.state == AccountState.signedOut)
        _Suggestion(
          id: 'sign-in',
          title: 'Sign in to sync your notes',
          line: 'Keep them on every device, encrypted.',
          tile: SettingsTile(
            tint: SettingsSection.privacy.tint,
            glyph: SettingsTileGlyphs.sync,
            size: touch ? 30 : 28,
          ),
          action: 'Sign in',
          prominent: true,
          onAction: () => _showSectionAnywhere(SettingsSection.account),
        ),
      if (microphone == PermissionState.denied ||
          microphone == PermissionState.notAsked)
        _Suggestion(
          id: 'microphone',
          title: 'Allow the microphone',
          line: touch
              ? 'For voice notes and live translation'
              : "Voice notes can't record until $_systemName allows it",
          tile: SettingsTile.of(SettingsSection.voice, size: touch ? 30 : 28),
          action: touch ? 'Allow' : _openSystemSettingsLabel,
          prominent: touch,
          onAction: () => unawaited(_openPermission(AppPermission.microphone)),
        ),
      if (ai != null && ai.device.status == DeviceModelStatus.notDownloaded)
        _Suggestion(
          id: 'kapy-device-model',
          title: 'Use Kapy AI without the internet',
          line: 'A one-time ${kapyGigabytes(ai.device.totalBytes)} GB download',
          tile: SettingsTile.of(SettingsSection.kapyAi, size: touch ? 30 : 28),
          action: 'Download',
          onAction: ai.downloadDeviceModel,
        ),
      if (takenShortcut != null)
        _Suggestion(
          id: 'taken-shortcut-${takenShortcut.name}',
          title: '${_shortcutLabel(takenShortcut)} needs new keys',
          line: 'Another app took ${_keys(takenShortcut)}',
          tile: SettingsTile.of(SettingsSection.shortcuts, size: 28),
          action: 'Change',
          onAction: () => _showSectionAnywhere(SettingsSection.shortcuts),
        ),
    ];
    return [
      for (final suggestion in all)
        if (!dismissed.contains(suggestion.id)) suggestion,
    ];
  }

  /// The suggestions as a group, or null when there are none.
  _Group? _suggestionsGroup() {
    final suggestions = _suggestions();
    if (suggestions.isEmpty) return null;
    final touch = !AppPlatform.hasPointer;
    return _Group('Suggestions', [
      for (final suggestion in suggestions)
        _Setting(
          'suggestion-${suggestion.id}',
          suggestion.title,
          about: suggestion.line,
          row: _SuggestionRow(
            suggestion: suggestion,
            onDismiss: touch
                ? null
                : () => widget.layoutPrefs.dismissSettingsSuggestion(
                    suggestion.id,
                  ),
          ),
        ),
    ], note: touch ? 'Each suggestion goes away once it’s done.' : null);
  }

  /// The section a suggestion points to, in whichever shape this is.
  void _showSectionAnywhere(SettingsSection section) {
    if (widget.asSheet) {
      _openSheetSection(section);
    } else {
      _showSection(section);
    }
  }

  List<_Group> _generalGroups() {
    final prefs = widget.layoutPrefs;
    final integration = widget.desktopIntegration;
    final desktop = AppPlatform.isDesktop;
    final rates = widget.rates;
    final suggestions = _suggestionsGroup();
    return [
      if (suggestions != null && !widget.asSheet) suggestions,
      if (desktop)
        _Group(
          'Startup',
          [
            // Absent rather than off where the system has no way this app
            // is allowed to use: macOS 12 predates the one the sandbox
            // permits.
            if (integration != null && integration.loginItemSupported)
              _toggle(
                'login-item-toggle',
                'Open at login',
                'Start when you sign in to this computer',
                value: integration.loginItemEnabled,
                onChanged: (value) => unawaited(_setLoginItem(value)),
                byDefault: true,
                keywords: ['startup', 'launch at login', 'login item', 'boot'],
              ),
            if (integration?.canKeepRunningInBackground ?? true)
              _toggle(
                'keep-running-toggle',
                AppPlatform.isMacOS
                    ? 'Keep running in the menu bar'
                    : AppPlatform.isWindows
                    ? 'Keep running in the notification area'
                    : 'Keep running in the system tray',
                AppPlatform.isMacOS
                    ? 'Quick notes and tasks from the menu bar icon'
                    : 'Shortcuts keep working after the window closes',
                value: prefs.keepRunningInBackground,
                onChanged: _setKeepRunning,
                byDefault: true,
                keywords: ['background', 'menu bar', 'tray', 'close', 'quit'],
              ),
          ],
          after: [
            if (_loginItemError case final error?)
              SettingsNote(
                error,
                key: const ValueKey('login-item-error'),
                color: Theme.of(context).colorScheme.error,
              ),
          ],
        ),
      _Group('When Kapy Notes opens', [
        _picker(
          'default-note-setting',
          'Open on',
          about: 'Which note is open when Kapy Notes starts',
          value: _defaultNoteLabel,
          changed: prefs.defaultNoteId != null,
          keywords: ['note opened at launch', 'default note', 'startup'],
          onPressed: () => unawaited(_chooseDefaultNote()),
        ),
        _toggle(
          'ready-to-type-on-open-toggle',
          'Put the cursor where you left off',
          'The cursor goes back where it was when a note opens',
          value: prefs.readyToTypeOnOpen,
          onChanged: (value) => prefs.readyToTypeOnOpen = value,
          byDefault: true,
          keywords: [
            'ready to type on open',
            'cursor',
            'caret',
            'focus',
            'resume',
          ],
        ),
      ]),
      if (desktop)
        _Group('Window', [
          _toggle(
            'sidebar-toggle',
            'Show the notes list',
            'Your notes beside the page',
            value: prefs.sidebarVisible,
            onChanged: (_) => prefs.toggleSidebar(),
            keys: _keys(ShortcutAction.toggleSidebar),
            keywords: ['sidebar', 'notes list', 'show', 'hide'],
          ),
          _toggle(
            'always-on-top-toggle',
            'Keep window on top',
            'Above every other window',
            value: prefs.alwaysOnTop,
            onChanged: (value) => prefs.alwaysOnTop = value,
            byDefault: false,
            keys: _keys(ShortcutAction.toggleAlwaysOnTop),
            keywords: ['pin', 'float', 'always on top', 'above'],
          ),
        ]),
      _Group(
        'Numbers',
        [
          _picker(
            'number-format-setting',
            'Number format',
            about: 'How numbers are grouped, and the exchange rates',
            value: prefs.numberSystem.label,
            hint: AppPlatform.hasPointer
                ? _numberSample(prefs.numberSystem)
                : null,
            changed: prefs.numberSystem != NumberSystem.auto,
            buttonKey: const ValueKey('number-system-button'),
            keywords: [
              'digits',
              'grouping',
              'commas',
              'lakh',
              'exchange rates',
              'currency',
            ],
            onPressed: () => unawaited(_chooseNumberSystem()),
          ),
        ],
        after: [
          SettingsNote(
            rates.refreshedDate.isEmpty
                ? 'Exchange rates refresh on their own.'
                : 'Exchange rates updated ${rates.refreshedDate}.',
            link: rates.attributionLabel.isEmpty
                ? null
                : rates.attributionLabel,
            linkKey: const ValueKey('rate-attribution'),
            onLink: () => unawaited(_openRates()),
          ),
        ],
      ),
      // A phone has no Advanced sheet: its one setting there is a page row.
      if (!desktop) _Group('Dates', [_timeZoneSetting()]),
      if (desktop)
        _Group(
          null,
          const [],
          after: [
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Align(
                alignment: Alignment.centerRight,
                child: SettingsRowButton(
                  key: const ValueKey('settings-advanced'),
                  label: 'Advanced…',
                  onPressed: () => unawaited(_showAdvanced()),
                ),
              ),
            ),
          ],
        ),
    ];
  }

  /// The settings General keeps behind Advanced…, rarely changed.
  List<_Group> _advancedGroups() => [
    _Group(
      null,
      [_timeZoneSetting()],
      note:
          'For note dates and times. Follows this device unless you pick one.',
    ),
    _Group(null, [
      _Setting(
        'panel-widths-setting',
        'Notes list width',
        about: 'Put the notes list back to its first width',
        keywords: ['panel widths', 'reset', 'resize', 'sidebar width'],
        control: SettingsRowButton(
          key: const ValueKey('reset-panel-widths'),
          label: 'Reset',
          onPressed: widget.layoutPrefs.resetPanelWidths,
        ),
      ),
    ]),
  ];

  _Setting _timeZoneSetting() {
    final prefs = widget.layoutPrefs;
    final id = prefs.timeZoneId;
    final here = AppPlatform.isIOS ? 'This iPhone' : 'This device';
    final value = id == null
        ? AppPlatform.hasPointer
              ? '$here · ${AppTimeZones.displayName(null)}'
              : here
        : AppTimeZones.displayName(id);
    return _picker(
      'time-zone-setting',
      'Time zone',
      about: 'For note dates and times',
      value: value,
      changed: id != null,
      keywords: ['time zone for dates', 'timezone', 'clock', 'utc', 'offset'],
      onPressed: () => unawaited(_chooseTimeZone()),
    );
  }

  /// Time zone and Notes list width, in a sheet over General.
  Future<void> _showAdvanced() => showDialog<void>(
    context: context,
    builder: (context) => ListenableBuilder(
      listenable: widget.layoutPrefs,
      builder: (context, _) =>
          _AdvancedSheet(children: _fromGroups(_advancedGroups())),
    ),
  );

  /// 12,34,567 or 1,234,567: what a number format comes to, said quietly
  /// beside it.
  String _numberSample(NumberSystem system) =>
      widget.layoutPrefs.exampleFor(system);

  Future<void> _chooseNumberSystem() async {
    final prefs = widget.layoutPrefs;
    final chosen = await showDialog<NumberSystem>(
      context: context,
      builder: (context) => _ListPickerDialog<NumberSystem>(
        title: 'Number format',
        options: NumberSystem.values,
        selected: prefs.numberSystem,
        label: (system) => system.label,
        keyFor: (system) => 'number-system-${system.name}',
      ),
    );
    if (chosen == null || !mounted) return;
    prefs.numberSystem = chosen;
  }

  /// What a person's own system is called, for the words that send them to
  /// it.
  String get _systemName => AppPlatform.isMacOS
      ? 'macOS'
      : AppPlatform.isWindows
      ? 'Windows'
      : AppPlatform.isIOS
      ? 'iOS'
      : AppPlatform.isAndroid
      ? 'Android'
      : 'your system';

  String get _openSystemSettingsLabel => AppPlatform.isMacOS
      ? 'Open System Settings'
      : AppPlatform.isWindows
      ? 'Open Windows Settings'
      : 'Open Settings';
}

/// A suggestion: its tile, what to do and why, and the action that does it.
/// Beside a pointer, a × closes it for good.
class _SuggestionRow extends StatefulWidget {
  const _SuggestionRow({required this.suggestion, required this.onDismiss});

  final _Suggestion suggestion;
  final VoidCallback? onDismiss;

  @override
  State<_SuggestionRow> createState() => _SuggestionRowState();
}

class _SuggestionRowState extends State<_SuggestionRow> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final suggestion = widget.suggestion;
    final dismiss = widget.onDismiss;
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: ColoredBox(
        color: _hovered && dismiss != null
            ? palette.hoverWash
            : Colors.transparent,
        child: Container(
          constraints: BoxConstraints(
            minHeight: SettingsMetrics.describedRowHeight + 4,
          ),
          padding: EdgeInsets.fromLTRB(
            SettingsMetrics.inset,
            9,
            dismiss == null ? SettingsMetrics.inset : 8,
            9,
          ),
          child: Row(
            children: [
              suggestion.tile,
              const SizedBox(width: 12),
              Expanded(
                child: SettingsRowCopy(
                  title: suggestion.title,
                  subtitle: suggestion.line,
                  titleWeight: AppPlatform.hasPointer
                      ? AppWeight.medium
                      : AppWeight.regular,
                ),
              ),
              SizedBox(width: SettingsMetrics.gap),
              SettingsRowButton(
                key: ValueKey('suggestion-${suggestion.id}-action'),
                label: suggestion.action,
                prominent: suggestion.prominent,
                onPressed: suggestion.onAction,
              ),
              if (dismiss != null)
                SizedBox(
                  width: 30,
                  child: Opacity(
                    opacity: _hovered ? 1 : 0,
                    child: IconButton(
                      key: ValueKey('suggestion-${suggestion.id}-dismiss'),
                      tooltip: 'Not now',
                      onPressed: dismiss,
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints.tightFor(
                        width: 22,
                        height: 22,
                      ),
                      icon: SettingsGlyphIcon(
                        SettingsGlyph.close,
                        size: 11,
                        color: palette.textTertiary,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Advanced…: a small sheet over General with the rarely changed settings.
class _AdvancedSheet extends StatelessWidget {
  const _AdvancedSheet({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Dialog(
      backgroundColor: palette.sidebarBackground,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
          child: Column(
            key: const ValueKey('settings-advanced-sheet'),
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Advanced',
                style: chromeStyle(
                  size: 15,
                  line: 20,
                  weight: AppWeight.semibold,
                  color: palette.textPrimary,
                ),
              ),
              const SizedBox(height: 14),
              ...children,
              const SizedBox(height: 18),
              Align(
                alignment: Alignment.centerRight,
                child: SettingsRowButton(
                  key: const ValueKey('settings-advanced-done'),
                  label: 'Done',
                  prominent: true,
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
