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
    required this.icon,
    required this.action,
    required this.onAction,
    this.prominent = false,
  });

  final String id;
  final String title;
  final String line;
  final SettingsIcon icon;
  final String action;
  final VoidCallback onAction;
  final bool prominent;
}

extension _GeneralSection on _SettingsDialogState {
  /// The suggestions that apply here and now, minus any closed with ×.
  /// [besideAccount] leaves out signing in, which the phone's account card
  /// right above them already offers.
  List<_Suggestion> _suggestions({bool besideAccount = false}) {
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
      if (account != null &&
          account.state == AccountState.signedOut &&
          !besideAccount)
        _Suggestion(
          id: 'sign-in',
          title: 'Sign in to sync your notes',
          line: 'Keep them on your other devices, encrypted.',
          icon: SettingsIcon(
            SettingsSection.account,
            size: touch ? 20 : 18,
            extent: touch ? 30 : 28,
          ),
          action: 'Sign in',
          prominent: true,
          onAction: () => _showSectionAnywhere(SettingsSection.account),
        ),
      // Before the first question, iOS's and macOS's pages have no switch
      // for the app yet; Android's has one either way, and its notAsked is
      // also "Don't ask again".
      if (microphone == PermissionState.denied ||
          AppPlatform.isAndroid && microphone == PermissionState.notAsked)
        _Suggestion(
          id: 'microphone',
          title: 'Allow the microphone',
          line: touch
              ? 'For voice notes and live translation'
              : "Voice notes can't record until $_systemName allows it",
          icon: SettingsIcon(
            SettingsSection.voice,
            size: touch ? 20 : 18,
            extent: touch ? 30 : 28,
          ),
          action: touch ? 'Allow' : _openSystemSettingsLabel,
          prominent: touch,
          onAction: () => unawaited(_openPermission(AppPermission.microphone)),
        ),
      if (ai != null && ai.device.status == DeviceModelStatus.notDownloaded)
        _Suggestion(
          id: 'kapy-device-model',
          title: 'Use Kapy AI without the internet',
          line: 'A one-time ${kapyGigabytes(ai.device.totalBytes)} GB download',
          icon: SettingsIcon(
            SettingsSection.kapyAi,
            size: touch ? 20 : 18,
            extent: touch ? 30 : 28,
          ),
          action: 'Download',
          onAction: ai.downloadDeviceModel,
        ),
      if (takenShortcut != null)
        _Suggestion(
          id: 'taken-shortcut-${takenShortcut.name}',
          title: '${_shortcutLabel(takenShortcut)} needs new keys',
          line: 'Another app took ${_keys(takenShortcut)}',
          icon: SettingsIcon(SettingsSection.shortcuts, size: 18, extent: 28),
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
  _Group? _suggestionsGroup({bool besideAccount = false}) {
    final suggestions = _suggestions(besideAccount: besideAccount);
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
    final touch = AppPlatform.isMobile;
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
                color: context.palette.dangerText,
              ),
          ],
        ),
      _Group('When Kapy Notes opens', [
        _picker(
          'default-note-setting',
          'Open on',
          about: 'Which note is open when Kapy Notes starts',
          value: _defaultNoteLabel,
          reset: _resetTo<String?>(
            prefs.defaultNoteId,
            null,
            (id) => prefs.defaultNoteId = id,
          ),
          keywords: ['note opened at launch', 'default note', 'startup'],
          onPressed: () => unawaited(_chooseDefaultNote()),
        ),
        _toggle(
          'ready-to-type-on-open-toggle',
          touch
              ? 'Open notes ready to type'
              : 'Put the cursor where you left off',
          touch
              ? 'A note opened from a list brings up the keyboard where '
                    'you left off'
              : 'The cursor goes back where it was when a note opens',
          value: prefs.readyToTypeOnOpenFor(touch: touch),
          onChanged: (value) => prefs.readyToTypeOnOpen = value,
          byDefault: !touch,
          keywords: [
            'ready to type on open',
            'keyboard',
            'cursor',
            'caret',
            'focus',
            'resume',
          ],
        ),
      ]),
      // An iPad has no haptics; an Android tablet may.
      if (AppPlatform.isAndroid || AppPlatform.isIOS && !hasTabletScreen)
        _Group(null, [
          _toggle(
            'haptics-toggle',
            AppPlatform.isIOS ? 'Haptics' : 'Touch feedback',
            AppPlatform.isIOS
                ? 'A tap you can feel when you tick, hold or move something'
                : 'A short vibration when you tick, hold or move something',
            value: prefs.haptics,
            onChanged: (value) => prefs.haptics = value,
            byDefault: true,
            keywords: ['haptics', 'vibration', 'vibrate', 'touch feedback'],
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
            subtitle: desktop ? null : _numberSample(prefs.numberSystem),
            hint: desktop ? _numberSample(prefs.numberSystem) : null,
            reset: _resetTo(
              prefs.numberSystem,
              NumberSystem.auto,
              (system) => prefs.numberSystem = system,
            ),
            buttonKey: const ValueKey('number-system-button'),
            keywords: [
              'digits',
              'grouping',
              'commas',
              'lakh',
              'exchange rates',
            ],
            onPressed: () => unawaited(_chooseNumberSystem()),
          ),
          _picker(
            'currency-setting',
            'Currency',
            about: 'The currency plain numbers count in when a note has money',
            value: _currencyLabel(prefs.currency),
            reset: _resetTo<String?>(
              prefs.currency,
              null,
              (code) => prefs.currency = code,
            ),
            buttonKey: const ValueKey('currency-button'),
            keywords: ['currency', 'money', 'dollars', 'rupees', 'euros'],
            onPressed: () => unawaited(_chooseCurrency()),
          ),
        ],
        after: [
          SettingsNote(
            rates.refreshedDate.isEmpty
                ? 'Exchange rates refresh on their own.'
                : 'Exchange rates updated ${rates.refreshedDate}.',
            link: rates.attributionRequired ? rates.attributionLabel : null,
            linkKey: const ValueKey('rate-attribution'),
            onLink: () => unawaited(_openRates()),
          ),
        ],
      ),
      // A phone has no Advanced sheet: its one setting there is a page row.
      if (!desktop) _Group('Dates', [_timeZoneSetting()], note: _timeZoneNote),
      if (desktop)
        _Group(
          null,
          const [],
          after: [
            Align(
              alignment: Alignment.centerRight,
              child: SettingsRowButton(
                key: const ValueKey('settings-advanced'),
                label: 'Advanced…',
                onPressed: () => unawaited(_showAdvanced()),
              ),
            ),
          ],
        ),
    ];
  }

  /// The settings General keeps behind Advanced…, rarely changed.
  List<_Group> _advancedGroups() => [
    _Group(null, [_timeZoneSetting()], note: _timeZoneNote),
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

  /// What the time zone is for, and what it follows until one is picked.
  String get _timeZoneNote =>
      'For note dates and times. Follows t${_here.substring(1)} unless you '
      'pick one.';

  /// The device the time zone follows by default, in the words a phone or
  /// tablet uses for itself: This iPhone, This iPad, This phone, This
  /// tablet, or This device on a computer.
  String get _here =>
      AppPlatform.isMobile ? 'This $thisDeviceWord' : 'This device';

  _Setting _timeZoneSetting() {
    final prefs = widget.layoutPrefs;
    final id = prefs.timeZoneId;
    final here = _here;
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
      reset: _resetTo<String?>(id, null, (id) => prefs.timeZoneId = id),
      keywords: ['time zone for dates', 'timezone', 'clock', 'utc', 'offset'],
      onPressed: () => unawaited(_chooseTimeZone()),
    );
  }

  /// Time zone and Notes list width, in a sheet that drops from the top of
  /// the pane, the way a Mac sheet comes down from its window's title.
  Future<void> _showAdvanced() {
    final pane = _paneKey.currentContext?.findRenderObject();
    final area = pane is RenderBox && pane.hasSize
        ? pane.localToGlobal(Offset.zero) & pane.size
        : null;
    return showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Done',
      barrierColor: const Color(0x80000000),
      transitionDuration: const Duration(milliseconds: 180),
      pageBuilder: (context, _, _) {
        final sheet = ListenableBuilder(
          listenable: widget.layoutPrefs,
          builder: (context, _) =>
              _AdvancedSheet(children: _fromGroups(_advancedGroups())),
        );
        if (area == null) {
          return SafeArea(
            child: Align(alignment: Alignment.topCenter, child: sheet),
          );
        }
        return Stack(
          children: [
            Positioned(
              left: area.left,
              top: area.top,
              width: area.width,
              child: Align(alignment: Alignment.topCenter, child: sheet),
            ),
          ],
        );
      },
      transitionBuilder: (context, animation, _, child) {
        final curved = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
        );
        return FadeTransition(
          opacity: curved,
          child: SlideTransition(
            position: Tween(
              begin: const Offset(0, -0.04),
              end: Offset.zero,
            ).animate(curved),
            child: child,
          ),
        );
      },
    );
  }

  /// 12,34,567 or 1,234,567: what a number format comes to, said quietly
  /// beside it.
  String _numberSample(NumberSystem system) =>
      widget.layoutPrefs.exampleFor(system);

  Future<void> _chooseNumberSystem() async {
    final prefs = widget.layoutPrefs;
    final chosen = await showDialog<NumberSystem>(
      context: context,
      builder: (context) => ListPickerDialog<NumberSystem>(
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

  /// A currency as the Currency row and its list name it, null being the
  /// region's: Match my region (INR).
  String _currencyLabel(String? code) =>
      code ?? 'Match my region (${widget.layoutPrefs.regionCurrency})';

  Future<void> _chooseCurrency() async {
    final prefs = widget.layoutPrefs;
    final codes = {
      'USD',
      for (final MapEntry(:key, :value) in widget.rates.rates.entries)
        if (value.isFinite && value > 0) key.toUpperCase(),
      ?prefs.currency,
    }.toList()..sort();
    final chosen = await showDialog<String>(
      context: context,
      builder: (context) => _CurrencyPickerDialog(
        codes: codes,
        selected: prefs.currency,
        label: _currencyLabel,
        words: UnitRegistry.currencyWords,
      ),
    );
    if (chosen == null || !mounted) return;
    prefs.currency = chosen.isEmpty ? null : chosen;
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

/// A suggestion: its icon, what to do and why, and the action that does it.
/// Beside a pointer, a × closes it for good.
class _SuggestionRow extends StatefulWidget {
  const _SuggestionRow({required this.suggestion, required this.onDismiss});

  final _Suggestion suggestion;
  final VoidCallback? onDismiss;

  /// The row's width under which its action goes under its words.
  static const double stackBelow = 400;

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
    final copy = SettingsRowCopy(
      title: suggestion.title,
      subtitle: suggestion.line,
      maxSubtitleLines: null,
      titleWeight: AppPlatform.hasPointer
          ? AppWeight.medium
          : AppWeight.regular,
      attention: true,
    );
    final action = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        SettingsRowButton(
          key: ValueKey('suggestion-${suggestion.id}-action'),
          label: suggestion.action,
          prominent: suggestion.prominent,
          padded: !AppPlatform.hasPointer,
          onPressed: suggestion.onAction,
        ),
        if (dismiss != null) ...[
          const SizedBox(width: 12),
          SizedBox(
            width: 20,
            child: Opacity(
              opacity: _hovered ? 1 : 0,
              child: IconButton(
                key: ValueKey('suggestion-${suggestion.id}-dismiss'),
                tooltip: 'Not now',
                onPressed: dismiss,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints.tightFor(
                  width: 20,
                  height: 20,
                ),
                icon: KapyIcon(
                  KapyIcons.closeRounded,
                  size: 11,
                  color: palette.textTertiary,
                ),
              ),
            ),
          ),
        ],
      ],
    );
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
            8,
            dismiss == null ? SettingsMetrics.inset : 10,
            8,
          ),
          child: LayoutBuilder(
            // Its words take the row's width, the action going under them,
            // at the larger text sizes and where the action beside them
            // would leave them a word or two a line (KAP-1077).
            builder: (context, constraints) =>
                accessibilityTextSize(context) ||
                    constraints.maxWidth < _SuggestionRow.stackBelow
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          suggestion.icon,
                          const SizedBox(width: 12),
                          Expanded(child: copy),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Align(
                        alignment: AlignmentDirectional.centerEnd,
                        child: action,
                      ),
                    ],
                  )
                : Row(
                    children: [
                      suggestion.icon,
                      const SizedBox(width: 12),
                      Expanded(child: copy),
                      const SizedBox(width: 12),
                      action,
                    ],
                  ),
          ),
        ),
      ),
    );
  }
}

/// Advanced…: a sheet over General with the rarely changed settings, square
/// at the top where it meets the toolbar.
class _AdvancedSheet extends StatelessWidget {
  const _AdvancedSheet({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final dark = palette.brightness == Brightness.dark;
    return Shortcuts(
      shortcuts: const {
        SingleActivator(LogicalKeyboardKey.escape): DismissIntent(),
      },
      child: Material(
        type: MaterialType.transparency,
        child: Container(
          key: const ValueKey('settings-advanced-sheet'),
          width: 470,
          padding: const EdgeInsets.fromLTRB(18, 18, 18, 16),
          decoration: BoxDecoration(
            color: palette.sidebarBackground,
            borderRadius: const BorderRadius.vertical(
              bottom: Radius.circular(12),
            ),
            boxShadow: [
              BoxShadow(
                color: dark ? const Color(0x8C000000) : const Color(0x29000000),
                offset: const Offset(0, 12),
                blurRadius: 32,
              ),
              BoxShadow(
                color: dark ? const Color(0x1FFFFFFF) : const Color(0x1F000000),
                spreadRadius: 0.5,
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Advanced',
                style: TextRole.title.inColor(
                  palette.textPrimary,
                  touch: false,
                ),
              ),
              const SizedBox(height: 18),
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
