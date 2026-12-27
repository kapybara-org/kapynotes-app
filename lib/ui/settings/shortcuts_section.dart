part of '../settings_dialog.dart';

/// What a shortcut with no keys shows, and what finds it in the search.
const _notSet = 'Not set';

extension _ShortcutsSection on _SettingsDialogState {
  static String _count(int count, String one) => switch (count) {
    0 => 'No ${one}s',
    1 => '1 $one',
    _ => '$count ${one}s',
  };

  /// Every key, under what it acts on. The system-wide pair leads: they are
  /// the ones that reach the app from outside it, the ones another app can
  /// refuse, and what people come here to change.
  List<_Group> _shortcutGroups({bool filtered = true}) {
    final filter = filtered ? _shortcutFilter.text.trim().toLowerCase() : '';
    bool shows(ShortcutAction action) =>
        ((action != ShortcutAction.toggleKapyAi &&
                action != ShortcutAction.newKapyChat) ||
            kapyAiAvailable) &&
        (action != ShortcutAction.openMenuBarPanel || AppPlatform.isMacOS) &&
        (action != ShortcutAction.justTheNote || AppPlatform.isDesktop) &&
        (action != ShortcutAction.openCamera || AppPlatform.hasDesktopCamera) &&
        (filter.isEmpty ||
            _shortcutLabel(action).toLowerCase().contains(filter) ||
            _keys(action).toLowerCase() == filter ||
            (widget.shortcuts.bindingFor(action) == null &&
                _notSet.toLowerCase().contains(filter)));
    final systemShortcuts =
        widget.desktopIntegration?.systemShortcutsSupported ?? true;
    return [
      for (final group in _ShortcutGroup.values)
        if (group == _ShortcutGroup.fromAnywhere && !systemShortcuts) ...[
          if (filter.isEmpty) _Group(group.title, [_systemShortcut()]),
        ] else if (ShortcutAction.values
                .where((action) => action.group == group && shows(action))
                .toList()
            case final actions when actions.isNotEmpty)
          _Group(
            group.title,
            [for (final action in actions) _shortcut(action)],
            note: group == _ShortcutGroup.fromAnywhere
                ? 'These work even when another app is in front.'
                : null,
          ),
    ];
  }

  /// Wayland keeps keys pressed in other apps for the desktop itself, so the
  /// shortcuts that work from anywhere are the desktop's own, set to run the
  /// app. A launch while it is running hands over to the running copy.
  _Setting _systemShortcut() {
    final command = LinuxDesktop.shortcutCommand();
    return _Setting(
      'system-shortcut-setting',
      'Use a system shortcut',
      subtitle:
          'Add one in your system’s keyboard settings that runs $command, '
          'or $command --new-note for a new note',
      keywords: ['shortcut', 'hotkey', 'keyboard', 'wayland', 'global'],
      control: SettingsRowButton(
        key: const ValueKey('copy-system-shortcut'),
        label: 'Copy',
        onPressed: () {
          unawaited(
            Clipboard.setData(ClipboardData(text: '$command --new-note')),
          );
          Toast.show(
            context,
            'Copied the new note command',
            icon: KapyIcons.checkRounded,
          );
        },
      ),
    );
  }

  _Setting _shortcut(ShortcutAction action) {
    final binding = widget.shortcuts.bindingFor(action);
    final standard = ShortcutPrefs.defaultFor(action);
    final changed = binding != standard;
    final recording = _recording == action;
    final swap = recording ? _swap : null;
    void reset() => unawaited(_applyShortcuts({action: standard}));
    final panelOff =
        action == ShortcutAction.openMenuBarPanel &&
        !widget.layoutPrefs.keepRunningInBackground;
    final alias = action == ShortcutAction.findNotes
        ? widget.shortcuts.findNotesAlias
        : null;
    return _Setting(
      'shortcut-row-${action.name}',
      _shortcutLabel(action),
      subtitle: action.description,
      keywords: [
        'shortcut',
        'hotkey',
        'keyboard',
        if (action == ShortcutAction.zoomIn ||
            action == ShortcutAction.zoomOut ||
            action == ShortcutAction.resetZoom)
          'text size',
        ?binding?.keycapLabel,
        ...?binding?.modifierWords,
        ?alias?.keycapLabel,
      ],
      value: binding?.keycapLabel ?? _notSet,
      reset: changed ? reset : null,
      row: _ShortcutRow(
        action: action,
        label: _shortcutLabel(action),
        binding: swap?.binding ?? binding,
        recording: recording,
        changed: changed,
        onReset: reset,
        onPressed: panelOff
            ? null
            : () => recording ? _stopRecording() : _startRecording(action),
        notice: panelOff
            ? 'Needs Keep running in the menu bar'
            : !(widget.desktopIntegration?.isTaken(action) ?? false)
            ? null
            : AppPlatform.isLinux
            ? 'Taken by your desktop or another app.'
            : 'Taken by another app. The panel still opens from the menu bar '
                  'icon.',
        onKey: _onRecordingKey,
        focusNode: _recordingFocus,
        swap: swap == null
            ? null
            : (
                keys: swap.binding.keycapLabel,
                holder: _shortcutLabel(swap.holder),
                given: binding?.keycapLabel,
              ),
        error: recording ? _recordError : null,
      ),
    );
  }

  List<Widget> _shortcutsPane() {
    final groups = _shortcutGroups();
    final changed = _changedShortcuts;
    return [
      _ShortcutFilter(
        controller: _shortcutFilter,
        focusNode: _shortcutFilterFocus,
        pressing: _pressingKeys,
        onPressKeys: () {
          _update(() => _pressingKeys = !_pressingKeys);
          if (_pressingKeys) _shortcutFilterFocus.requestFocus();
        },
        onKey: _onPressKeys,
      ),
      SizedBox(height: SettingsMetrics.groupGap - 4),
      if (groups.isEmpty)
        SettingsNote(
          'No shortcut is called or set to “${_shortcutFilter.text}”.',
        )
      else
        ..._fromGroups(groups),
      if (_shortcutError case final error?)
        SettingsNote(
          error,
          key: const ValueKey('shortcut-error'),
          color: context.palette.dangerText,
        ),
      if (groups.isNotEmpty)
        const SettingsNote(
          'Click a shortcut to change it. A changed one shows a reset button '
          'beside it.',
        ),
      SizedBox(height: SettingsMetrics.groupGap),
      Padding(
        padding: EdgeInsets.only(left: SettingsMetrics.inset),
        child: Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 12,
          runSpacing: 8,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Text(
                changed == 0
                    ? 'Every shortcut is as it came'
                    : '${_count(changed, 'shortcut')} changed',
                style: chromeStyle(
                  size: SettingsMetrics.noteSize,
                  line: SettingsMetrics.noteLine,
                  weight: AppWeight.regular,
                  color: context.palette.textTertiary,
                ),
              ),
            ),
            SettingsRowButton(
              key: const ValueKey('restore-shortcut-defaults'),
              label: 'Restore all shortcuts…',
              onPressed: changed == 0
                  ? null
                  : () => unawaited(_restoreShortcutDefaults()),
            ),
          ],
        ),
      ),
    ];
  }
}

/// The keys, by what they act on.
enum _ShortcutGroup {
  fromAnywhere('From anywhere'),
  notesAndSearch('Notes and search'),
  tabsAndPanes('Tabs and panes'),
  window('Window'),
  writing('Writing'),
  formatting('Formatting');

  const _ShortcutGroup(this.title);

  final String title;
}

extension on ShortcutAction {
  /// Exhaustive on purpose: a new action does not compile until it has been
  /// given a place here.
  _ShortcutGroup get group => switch (this) {
    ShortcutAction.openApp ||
    ShortcutAction.newNoteAnywhere ||
    ShortcutAction.openMenuBarPanel => _ShortcutGroup.fromAnywhere,
    ShortcutAction.newNote ||
    ShortcutAction.findNotes ||
    ShortcutAction.findInNote ||
    ShortcutAction.newTask ||
    ShortcutAction.newDrawing ||
    ShortcutAction.deleteNote ||
    ShortcutAction.printNote ||
    ShortcutAction.exportNote ||
    ShortcutAction.toggleKapyAi ||
    ShortcutAction.newKapyChat ||
    ShortcutAction.importNotes => _ShortcutGroup.notesAndSearch,
    ShortcutAction.goBack ||
    ShortcutAction.goForward ||
    ShortcutAction.newNoteInNewTab ||
    ShortcutAction.nextTab ||
    ShortcutAction.previousTab ||
    ShortcutAction.closeTab ||
    ShortcutAction.reopenTab ||
    ShortcutAction.splitEditor ||
    ShortcutAction.focusFirstPane ||
    ShortcutAction.focusSecondPane ||
    ShortcutAction.focusThirdPane => _ShortcutGroup.tabsAndPanes,
    ShortcutAction.showNotes ||
    ShortcutAction.showNotebooks ||
    ShortcutAction.showTasks ||
    ShortcutAction.showCalendar ||
    ShortcutAction.showDrawings ||
    ShortcutAction.showShared ||
    ShortcutAction.showArchive ||
    ShortcutAction.toggleSidebar ||
    ShortcutAction.justTheNote ||
    ShortcutAction.toggleHiddenFolder ||
    ShortcutAction.toggleResults ||
    ShortcutAction.toggleAlwaysOnTop ||
    ShortcutAction.openSettings ||
    ShortcutAction.zoomIn ||
    ShortcutAction.zoomOut ||
    ShortcutAction.resetZoom => _ShortcutGroup.window,
    ShortcutAction.pasteAsPlainText ||
    ShortcutAction.openCamera ||
    ShortcutAction.insertImage ||
    ShortcutAction.insertVideo ||
    ShortcutAction.insertFile ||
    ShortcutAction.recordVoiceNote => _ShortcutGroup.writing,
    ShortcutAction.cycleTextStyle ||
    ShortcutAction.formatBold ||
    ShortcutAction.formatItalic ||
    ShortcutAction.formatStrikethrough ||
    ShortcutAction.formatCode ||
    ShortcutAction.formatLink ||
    ShortcutAction.formatBullets ||
    ShortcutAction.formatChecklist => _ShortcutGroup.formatting,
  };
}

/// Keys, as a key cap.
class _Keycap extends StatelessWidget {
  const _Keycap(this.keys, {this.recording = false});

  final String keys;

  /// Listening for new keys: the orange ring that says so, and esc.
  final bool recording;

  static const _modifiers = {'⌃', '⌥', '⇧', '⌘', '⇪', 'fn'};

  /// A chord as its keys, one cap each: "⌥⇧⌘L" on a Mac, "Ctrl+Alt+L"
  /// elsewhere.
  static List<String> capsOf(String keys) {
    if (keys.length > 1 && keys.contains('+')) {
      final plus = keys.endsWith('++');
      final parts = (plus ? keys.substring(0, keys.length - 2) : keys)
          .split('+')
          .where((part) => part.isNotEmpty)
          .toList();
      return [...parts, if (plus) '+'];
    }
    final caps = <String>[];
    var rest = keys;
    while (rest.isNotEmpty && _modifiers.contains(rest[0])) {
      caps.add(rest[0]);
      rest = rest.substring(1);
    }
    if (rest.isNotEmpty) caps.add(rest);
    return caps;
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final text = chromeStyle(
      size: 11.5,
      line: 14,
      weight: AppWeight.regular,
      color: palette.textSecondary,
      tabular: true,
    );
    if (recording) {
      return Container(
        height: 24,
        padding: const EdgeInsets.symmetric(horizontal: 9),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: palette.accent, width: 1.5),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              keys.isEmpty ? 'Press new keys' : keys,
              maxLines: 1,
              style: chromeStyle(
                size: 13,
                line: 16,
                weight: AppWeight.medium,
                color: palette.textPrimary,
              ),
            ),
            const SizedBox(width: 8),
            Text('esc', style: text.copyWith(color: palette.textTertiary)),
          ],
        ),
      );
    }
    if (keys.isEmpty) {
      return Text(
        _notSet,
        style: chromeStyle(
          size: SettingsMetrics.titleSize,
          line: SettingsMetrics.titleLine,
          weight: AppWeight.regular,
          color: palette.textTertiary,
        ),
      );
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final cap in capsOf(keys)) ...[
          if (cap != capsOf(keys).first) const SizedBox(width: 3),
          Container(
            height: 20,
            constraints: const BoxConstraints(minWidth: 20),
            padding: const EdgeInsets.symmetric(horizontal: 5),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: palette.controlBackground,
              borderRadius: BorderRadius.circular(4),
            ),
            child: Text(cap, maxLines: 1, softWrap: false, style: text),
          ),
        ],
      ],
    );
  }
}

/// The shortcuts pane's own search: a name, or — after Press keys — the keys
/// somebody remembers.
class _ShortcutFilter extends StatelessWidget {
  const _ShortcutFilter({
    required this.controller,
    required this.focusNode,
    required this.pressing,
    required this.onPressKeys,
    required this.onKey,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final bool pressing;
  final VoidCallback onPressKeys;
  final FocusOnKeyEventCallback onKey;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final text = chromeStyle(
      size: 13,
      line: 16,
      weight: AppWeight.regular,
      color: palette.textPrimary,
    );
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: onKey,
      child: SizedBox(
        height: 30,
        child: TextField(
          key: const ValueKey('shortcut-filter'),
          contextMenuBuilder: kapyTextFieldMenu,
          controller: controller,
          focusNode: focusNode,
          readOnly: pressing,
          autocorrect: false,
          enableSuggestions: false,
          style: text,
          cursorHeight: 14,
          decoration: kapyFieldDecoration(
            context,
            hintText: pressing ? 'Press the keys…' : 'Search shortcuts',
            hintStyle: text.copyWith(color: palette.textTertiary),
            fillColor: palette.cardBackground,
            borderColor: pressing ? palette.accent : Colors.transparent,
            borderWidth: pressing ? 1.5 : 0,
            radius: 7,
            caretFocus: true,
            prefixIcon: Padding(
              padding: const EdgeInsets.only(left: 10, right: 7),
              child: Center(
                widthFactor: 1,
                heightFactor: 1,
                child: KapyIcon(
                  KapyIcons.searchRounded,
                  size: 13,
                  color: palette.textTertiary,
                ),
              ),
            ),
            prefixIconConstraints: const BoxConstraints(minHeight: 28),
            suffixIcon: Padding(
              padding: const EdgeInsets.only(right: 3),
              child: TextButton(
                key: const ValueKey('shortcut-press-keys'),
                onPressed: onPressKeys,
                style: TextButton.styleFrom(
                  minimumSize: const Size(0, 24),
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  backgroundColor: pressing
                      ? palette.accentFill
                      : palette.controlBackground,
                  foregroundColor: pressing
                      ? palette.onAccent
                      : palette.textPrimary,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(5),
                  ),
                ),
                child: Text(
                  'Press keys',
                  style: text.copyWith(
                    color: pressing ? palette.onAccent : palette.textPrimary,
                  ),
                ),
              ),
            ),
            suffixIconConstraints: const BoxConstraints(minHeight: 30),
            contentPadding: const EdgeInsets.only(right: 10, top: 7, bottom: 7),
          ),
        ),
      ),
    );
  }
}

/// One shortcut: its name, and its keys, which listen for new ones when
/// clicked. A clash is settled right here, in a line under the row.
class _ShortcutRow extends StatelessWidget {
  const _ShortcutRow({
    required this.action,
    required this.label,
    required this.binding,
    required this.recording,
    required this.changed,
    required this.onReset,
    required this.onPressed,
    required this.onKey,
    required this.focusNode,
    required this.swap,
    required this.error,
    this.notice,
  });

  final ShortcutAction action;
  final String label;

  /// Null where the user has cleared it. The row stays, because it is also
  /// how the shortcut is given back.
  final ShortcutBinding? binding;
  final bool recording;
  final bool changed;
  final VoidCallback onReset;

  /// Null while the shortcut cannot be used, which dims its keys.
  final VoidCallback? onPressed;
  final FocusOnKeyEventCallback onKey;
  final FocusNode focusNode;

  /// The keys pressed, who has them now, and what that one would get.
  final ({String keys, String holder, String? given})? swap;
  final String? error;

  /// Why the shortcut is not answering, under the row while not recording.
  final String? notice;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final swap = this.swap;
    final note = chromeStyle(
      size: 12,
      line: 16,
      weight: AppWeight.regular,
      color: palette.textTertiary,
    );
    final keys = Semantics(
      button: true,
      label: 'Change $label shortcut',
      child: InkWell(
        key: ValueKey('shortcut-${action.name}'),
        onTap: onPressed,
        borderRadius: BorderRadius.circular(AppRadii.control),
        child: Opacity(
          opacity: onPressed == null ? 0.45 : 1,
          child: _Keycap(
            recording ? '' : binding?.keycapLabel ?? '',
            recording: recording,
          ),
        ),
      ),
    );
    return Container(
      constraints: BoxConstraints(minHeight: SettingsMetrics.minRowHeight),
      padding: EdgeInsets.symmetric(
        horizontal: SettingsMetrics.inset,
        vertical: recording || notice != null ? 7 : 0,
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LayoutBuilder(
            builder: (context, box) => Row(
              children: [
                Expanded(child: SettingsRowCopy(title: label)),
                if (changed && !recording) ...[
                  SettingsResetButton(onPressed: onReset),
                  const SizedBox(width: 4),
                ],
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: math.max(0, box.maxWidth - 40),
                  ),
                  child: recording
                      ? Focus(
                          focusNode: focusNode,
                          onKeyEvent: onKey,
                          child: keys,
                        )
                      : keys,
                ),
              ],
            ),
          ),
          if (notice case final notice? when !recording) ...[
            const SizedBox(height: 4),
            Text(
              notice,
              key: ValueKey('shortcut-note-${action.name}'),
              style: note,
            ),
          ],
          if (recording) ...[
            const SizedBox(height: 6),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (swap != null || error != null) ...[
                  Padding(
                    padding: const EdgeInsets.only(top: 1, right: 8),
                    child: KapyIcon(
                      KapyIcons.warningRounded,
                      size: 14,
                      color: palette.clay,
                    ),
                  ),
                ],
                Expanded(
                  child: swap == null
                      ? Text(
                          error ??
                              'Press the new keys. ⌫ takes it away, esc keeps '
                                  'it as it was.',
                          key: const ValueKey('shortcut-recording-note'),
                          style: note,
                        )
                      : Text.rich(
                          key: const ValueKey('shortcut-swap-note'),
                          TextSpan(
                            children: [
                              TextSpan(text: '${swap.keys} is already '),
                              TextSpan(
                                text: swap.holder,
                                style: TextStyle(color: palette.textPrimary),
                              ),
                              TextSpan(
                                text: swap.given == null
                                    ? '. ↵ swaps them, so ${swap.holder} has no '
                                          'keys. esc keeps both as they were.'
                                    : '. ↵ swaps them, so ${swap.holder} gets '
                                          '${swap.given}. esc keeps both as '
                                          'they were.',
                              ),
                            ],
                          ),
                          style: note,
                        ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
