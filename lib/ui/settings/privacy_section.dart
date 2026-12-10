part of '../settings_dialog.dart';

extension _PrivacySection on _SettingsDialogState {
  /// Asks where each permission stands. Reading never prompts.
  void _readPermissions() {
    unawaited(
      const Permissions().read().then((states) {
        if (mounted) _update(() => _permissions = states);
      }),
    );
  }

  Future<void> _openPermission(AppPermission permission) async {
    final opened = await const Permissions().openSettings(permission);
    if (opened || !mounted) return;
    Toast.show(
      context,
      'Could not open $_openSystemSettingsLabel',
      icon: KapyIcons.errorOutlined,
      isError: true,
    );
  }

  List<_Group> _privacyGroups() {
    final prefs = widget.layoutPrefs;
    final hiddenKeys = _keys(ShortcutAction.toggleHiddenFolder);
    final permissions = Permissions.onThisPlatform;
    final signedIn = widget.account?.speech != null;
    final consent = _speechConsent;
    final consented = consent?.isAccepted ?? false;
    final device = AppPlatform.isWindows ? 'this PC' : 'this $kapyDeviceWord';
    return [
      if (permissions.isNotEmpty)
        _Group(
          'Permissions',
          [
            for (final permission in permissions)
              _permissionSetting(permission, _permissions[permission]),
          ],
          note: AppPlatform.isIOS
              ? 'iOS asks the first time a feature needs one. Change them in '
                    'the Settings app.'
              : AppPlatform.isAndroid
              ? 'Android asks the first time a feature needs one. Change them '
                    'in Settings.'
              : 'macOS asks the first time a feature needs one. Change them '
                    'in System Settings.',
        ),
      if (AppPlatform.isDesktop || _usesPin)
        _Group(
          'Hidden Notes',
          [
            if (AppPlatform.isDesktop)
              _toggle(
                'hidden-notes-sidebar-toggle',
                'Show Hidden in the notes filter',
                hiddenKeys.isEmpty
                    ? 'Hidden stays out of the notes filter while this is off'
                    : '$hiddenKeys opens Hidden either way',
                value: prefs.hiddenFolderVisible,
                onChanged: (value) => prefs.hiddenFolderVisible = value,
                byDefault: true,
                keys: hiddenKeys,
                keywords: [
                  'hidden',
                  'private',
                  'protected',
                  'folder',
                  'filter',
                ],
              ),
            if (_usesPin)
              _Setting(
                'change-pin',
                'PIN',
                about: 'The PIN that unlocks Hidden Notes on this computer',
                keywords: ['change pin', 'hidden', 'lock', 'passcode'],
                control: SettingsRowButton(
                  key: const ValueKey('change-pin-button'),
                  label: 'Change PIN…',
                  onPressed: () => unawaited(_changePin()),
                ),
              ),
          ],
          note:
              'Hidden notes stay behind your PIN and never reach an assistant.',
        ),
      _Group(
        'Backup',
        [
          _Setting(
            'export-notes',
            'Export all notes',
            about: 'Every note as a text file in one zip',
            keywords: ['backup', 'download', 'save', 'zip', 'markdown'],
            control: SettingsRowButton(
              key: const ValueKey('export-notes-button'),
              label: 'Export…',
              onPressed: () => unawaited(_exportNotes()),
            ),
          ),
          if (widget.onImportNotes case final importNotes?)
            _Setting(
              'import-notes',
              'Import notes',
              about: AppPlatform.isMacOS || AppPlatform.isIOS
                  ? 'From Evernote, Apple Notes, Google Keep and more'
                  : 'From Evernote, Google Keep and more',
              keywords: [
                'restore',
                'zip',
                'markdown',
                'evernote',
                'google keep',
                'todoist',
                'ticktick',
                'apple notes',
                'obsidian',
                'bear',
                'notion',
              ],
              control: SettingsRowButton(
                key: const ValueKey('import-notes-button'),
                label: 'Import…',
                onPressed: importNotes,
              ),
            ),
        ],
        note: [
          'Export saves every note as a text file in one zip. It isn’t '
              'locked, so keep it somewhere safe.',
          if (widget.onImportNotes != null)
            AppPlatform.isMacOS || AppPlatform.isIOS
                ? 'Import from Evernote, Apple Notes, Google Keep and more.'
                : 'Import from Evernote, Google Keep and more.',
        ].join(' '),
      ),
      _Group(
        'What leaves $kapyThisDevice',
        [
          _toggle(
            'share-usage-counts',
            'Share anonymous usage counts',
            'A daily count, with nothing about you or your notes',
            value: prefs.shareUsageCounts,
            onChanged: (value) => prefs.shareUsageCounts = value,
            byDefault: true,
            keywords: const [
              'analytics',
              'statistics',
              'telemetry',
              'tracking',
              'usage data',
            ],
          ),
        ],
        after: [
          SettingsNote(
            'One number a day with the kind of device and app version, never '
            'your notes.',
            link: 'What’s sent, on kapynotes.com',
            linkKey: const ValueKey('usage-counts-details'),
            onLink: () => unawaited(_openUsageDetails()),
          ),
        ],
      ),
      if (signedIn && widget.voicePrefs != null)
        _Group(
          null,
          [
            _Setting(
              'online-voice-processing',
              'Online voice processing',
              about: 'Turns recordings into text and makes summaries online',
              keywords: const [
                'cloud transcription',
                'consent',
                'withdraw',
                'speech to text',
              ],
              value: consented ? 'On' : 'Off',
              control: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (consented && consent?.acceptedAt != null) ...[
                    Text(
                      'On since ${SidebarTimestamp.formatDay(consent!.acceptedAt!.toLocal())}',
                      style: chromeStyle(
                        size: SettingsMetrics.titleSize,
                        line: SettingsMetrics.titleLine,
                        weight: AppWeight.regular,
                        color: context.palette.textTertiary,
                      ),
                    ),
                    const SizedBox(width: 12),
                  ],
                  SettingsRowButton(
                    key: ValueKey(
                      consented
                          ? 'voice-transcription-off'
                          : 'voice-transcription-on',
                    ),
                    label: consented ? 'Turn off…' : 'Turn on',
                    onPressed: _speechBusy
                        ? null
                        : () => unawaited(
                            consented
                                ? _setTranscription(false)
                                : _selectCloudTranscription(widget.voicePrefs!),
                          ),
                  ),
                ],
              ),
            ),
          ],
          note:
              'Online voice processing turns recordings into text and makes '
              'summaries, then deletes them there. Turning it off makes Voice '
              'notes work on $device.',
          after: [
            if (_speechError case final error?)
              SettingsNote(error, color: Theme.of(context).colorScheme.error),
          ],
        ),
    ];
  }

  _Setting _permissionSetting(
    AppPermission permission,
    PermissionState? state,
  ) {
    final title = switch (permission) {
      AppPermission.microphone => 'Microphone',
      AppPermission.speechRecognition => 'Speech recognition',
      AppPermission.camera => 'Camera',
      AppPermission.reminders => 'Reminders',
      AppPermission.calendars => 'Calendars',
      AppPermission.appleNotes => 'Apple Notes, for importing',
    };
    final words = switch (state) {
      PermissionState.allowed => 'Allowed',
      PermissionState.denied => 'Not allowed',
      PermissionState.restricted => 'Turned off on this device',
      PermissionState.notAsked => 'Not asked yet',
      null => '',
    };
    final off =
        state == PermissionState.denied || state == PermissionState.restricted;
    return _Setting(
      'permission-${permission.name}',
      title,
      about: words,
      keywords: const ['permission', 'allow', 'access', 'privacy'],
      value: words,
      control: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (state != null) _PermissionStatus(state: state, words: words),
          if (off) ...[
            const SizedBox(width: 12),
            SettingsRowButton(
              key: ValueKey('permission-${permission.name}-open'),
              label: _openSystemSettingsLabel,
              onPressed: () => unawaited(_openPermission(permission)),
            ),
          ],
        ],
      ),
    );
  }
}

/// Where a permission stands: a dot and a word.
class _PermissionStatus extends StatelessWidget {
  const _PermissionStatus({required this.state, required this.words});

  final PermissionState state;
  final String words;

  static const _allowed = Color(0xFF4FA866);
  static const _refused = Color(0xFFD8473F);

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final dot = switch (state) {
      PermissionState.allowed => _allowed,
      PermissionState.denied => _refused,
      _ => palette.textTertiary,
    };
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        DecoratedBox(
          decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
          child: const SizedBox.square(dimension: 7),
        ),
        const SizedBox(width: 7),
        Text(
          words,
          style: chromeStyle(
            size: SettingsMetrics.titleSize,
            line: SettingsMetrics.titleLine,
            weight: AppWeight.regular,
            color: palette.textTertiary,
          ),
        ),
      ],
    );
  }
}
