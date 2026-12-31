part of '../settings_dialog.dart';

extension _KapyAiSection on _SettingsDialogState {
  /// Kapy AI, only where the build carries it.
  KapyAi? get _kapyAi => kapyAiAvailable ? widget.kapyAi : null;

  /// What Search is called: it also asks Kapy AI while that is on.
  String _shortcutLabel(ShortcutAction action) =>
      action == ShortcutAction.findNotes && (_kapyAi?.enabled ?? false)
      ? 'Search or ask Kapy'
      : action.label;

  List<_Group> _kapyAiGroups() {
    final ai = _kapyAi;
    if (ai == null) return const [];
    final device = kapyThisDevice;
    final keys = AppPlatform.isDesktop
        ? widget.shortcuts.bindingFor(ShortcutAction.toggleKapyAi)?.keycapLabel
        : null;
    final deviceShown =
        ai.device.model != null &&
        ai.device.status != DeviceModelStatus.unavailable;
    final accounts = [...ai.accounts]
      ..sort((a, b) => a.kind.index.compareTo(b.kind.index));
    // Codex and Claude Code, where this copy can run them: not on a phone,
    // in the snap or on Windows (KapyAiController._toolPlatform).
    final apps = accounts.any(
      (account) => account.kind != KapyAccountKind.openRouter,
    );
    final memories = ai.memories;
    return [
      _Group(
        null,
        [
          _toggle(
            'kapy-ai-toggle',
            'Kapy AI',
            'Answers from your notes in a panel beside the page',
            value: ai.enabled,
            onChanged: (value) => ai.enabled = value,
            keys: keys,
            keywords: [
              'ai',
              'assistant',
              'ask',
              'chat',
              'questions',
              'answers',
            ],
          ),
          _Setting(
            'kapy-ai-default-model',
            'Answers come from',
            about: ai.isPro
                ? 'Used for new chats. Each chat can switch in the panel'
                : 'Kapy AI Cloud is part of Pro',
            keywords: [
              'Default model',
              'model',
              'online',
              'cloud',
              'on this device',
              'new chats',
            ],
            value: kapyDefaultModelLabel(ai.defaultModel),
            control: KapyDefaultModelButton(kapyAi: ai),
          ),
          if (ai.isPro && kapyAiResearch)
            _toggle(
              'kapy-ai-web-search',
              'Search the web',
              _webSearchLine,
              subtitle: _webSearchLine,
              value: ai.webSearch,
              onChanged: (value) => ai.webSearch = value,
              keywords: ['web', 'internet', 'online', 'search', 'sources'],
            ),
          if (!ai.isPro)
            _Setting(
              'kapy-ai-see-plans',
              'Kapy AI Cloud comes with Pro',
              keywords: ['Pro', 'plans', 'upgrade', 'subscribe', 'cloud'],
              control: SettingsRowButton(
                key: const ValueKey('kapy-ai-see-plans-button'),
                label: 'See plans',
                prominent: true,
                onPressed: _showPlan,
              ),
            ),
        ],
        note: switch (ai.device.status) {
          _ when ai.device.note != null => ai.device.note,
          DeviceModelStatus.unavailable =>
            'No model on $device. Kapy AI Cloud on Pro still answers, and so '
                'does ${apps ? 'an app or account' : 'an account'} you add.',
          _ when ai.isPro =>
            'Kapy AI Cloud is quickest, and Kapy keeps nothing of what it sends to answer you.',
          _ =>
            '${_capital(device)} answers offline. Kapy AI Cloud is quicker '
                'for bigger questions.',
        },
      ),
      if (deviceShown)
        _Group(null, [
          _Setting(
            'kapy-ai-device-model',
            'Use Kapy AI without the internet',
            about: kapyDeviceModelLine(ai.device),
            keywords: [
              'On-device model',
              'apple intelligence',
              'offline',
              'local',
              'download',
            ],
            row: SettingsRow(
              title: 'Use Kapy AI without the internet',
              subtitle: kapyDeviceModelLine(ai.device),
              trailing: kapyDeviceModelControl(ai),
            ),
          ),
        ], note: 'Answers stay on $device.'),
      if (talkInBuild && ai.talkOffered) _voiceGroup(ai),
      if (memories != null) _memoryGroup(memories),
      _Group(
        AppPlatform.isMobile
            ? 'Accounts and apps'
            : apps
            ? 'Answer with an app you already use'
            : 'Answer with an account you already use',
        [
          for (final account in accounts)
            _Setting(
              kapyAccountRowId(account.kind),
              kapyAccountTitle(account.kind),
              about: kapyAccountLine(account),
              keywords: switch (account.kind) {
                KapyAccountKind.codex => ['openai', 'gpt', 'codex cli'],
                KapyAccountKind.claudeCode => ['anthropic', 'claude'],
                KapyAccountKind.openRouter => [
                  'Your key',
                  'Your own key',
                  'api key',
                  'key',
                  'gemini',
                ],
              },
              row: KapyAccountRow(kapyAi: ai, account: account),
            ),
          if (AppPlatform.isMobile)
            const _Setting(
              'kapy-ai-connected-apps',
              'Connected apps',
              about: 'On your computer',
              keywords: ['assistants', 'mcp', 'claude code', 'codex', 'cursor'],
              control: SettingsValue('On your computer', chevron: false),
            ),
        ],
        note: AppPlatform.isMobile
            ? 'Use an AI account you already pay for. Apps like Claude Code '
                  'connect on your Mac or PC.'
            : apps
            ? 'Kapy AI can answer through apps on $device, or with an AI '
                  'account you already pay for.'
            : 'Kapy AI can answer with an AI account you already pay for.',
      ),
      _Group(null, [
        _Setting(
          'kapy-ai-clear-history',
          'Clear chat history…',
          about: ai.chatsSync
              ? 'Deletes every Kapy AI chat on all your devices'
              : 'Deletes every Kapy AI chat on $device',
          keywords: ['delete chats', 'history', 'conversations'],
          destructive: true,
          onTap: () => unawaited(_clearKapyHistory(ai)),
        ),
        if (memories != null)
          _Setting(
            'kapy-ai-forget-all',
            'Forget what Kapy AI remembers…',
            about: 'Deletes everything Kapy AI remembers, ${_where(memories)}',
            keywords: [
              'Forget everything',
              'forget',
              'delete memories',
              'clear memory',
            ],
            destructive: true,
            onTap: memories.all.isEmpty
                ? null
                : () => unawaited(_forgetEverything(memories)),
          ),
      ], note: 'Each asks first and says what goes.'),
    ];
  }

  static const _webSearchLine =
      'When a question needs it. Only a few search words go to the web '
      'search; your notes never do.';

  static String _capital(String text) =>
      '${text[0].toUpperCase()}${text.substring(1)}';

  String _where(KapyMemories memories) =>
      memories.syncing ? 'on all your devices' : 'on $kapyThisDevice';

  /// The voice a call uses. Names only: nothing about where the voice comes from.
  _Group _voiceGroup(KapyAi ai) => _Group(null, [
    _Setting(
      'kapy-ai-voice',
      'Kapy AI voice',
      keywords: talkVoices,
      value: ai.talkVoice,
      onTap: () => unawaited(_pickTalkVoice(ai)),
      control: SettingsValue(
        ai.talkVoice,
        key: const ValueKey('kapy-ai-voice'),
      ),
    ),
    _Setting(
      'kapy-ai-sensitivity',
      'Mic sensitivity',
      keywords: const ['microphone', 'noise', 'calls', 'hearing'],
      value: ai.talkSensitivity.label,
      onTap: () async {
        final choice = await pickCallSensitivity(context, ai.talkSensitivity);
        if (mounted && choice != null) ai.talkSensitivity = choice;
      },
      control: SettingsValue(ai.talkSensitivity.label),
    ),
  ]);

  Future<void> _pickTalkVoice(KapyAi ai) async {
    final chosen = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Kapy AI voice'),
        children: [
          for (final name in talkVoices)
            SimpleDialogOption(
              key: ValueKey('kapy-ai-voice-$name'),
              onPressed: () => Navigator.of(context).pop(name),
              child: Text(name),
            ),
        ],
      ),
    );
    if (chosen == null || !mounted) return;
    ai.talkVoice = chosen;
  }

  /// What Kapy AI remembers: the switch and the list.
  _Group _memoryGroup(KapyMemories memories) {
    final count = memories.all.length;
    return _Group(
      'Memory',
      [
        _toggle(
          'kapy-ai-memory-toggle',
          'Remember what matters',
          'Remembers what you tell Kapy AI, like your name or how you like '
              'answers',
          value: memories.on,
          onChanged: (value) => memories.on = value,
          keywords: ['Memory', 'remember', 'memories', 'forget', 'personal'],
        ),
        _Setting(
          'kapy-ai-memories',
          'What Kapy AI remembers',
          about: count == 0
              ? 'Nothing yet'
              : '${count == 1 ? '1 thing' : '$count things'}, kept '
                    '${_where(memories)}',
          keywords: ['memories', 'remembered', 'see all', 'edit', 'delete'],
          value: count == 0 ? 'None' : '$count',
          onTap: () => unawaited(showKapyMemories(context, memories)),
          control: SettingsValue(
            count == 0 ? 'None' : '$count',
            key: const ValueKey('kapy-ai-memories-open'),
          ),
        ),
      ],
      note:
          'Short facts you tell it, used in later chats. Kept ${_where(memories)}.',
    );
  }

  Future<void> _forgetEverything(KapyMemories memories) async {
    final forget = await showSettingsConfirm(
      context,
      title: 'Forget what Kapy AI remembers?',
      body:
          'Kapy AI forgets everything it remembers, ${_where(memories)}. '
          'This can’t be undone.',
      action: 'Forget',
      actionKey: const ValueKey('kapy-ai-forget-all-confirm'),
    );
    if (forget) memories.forgetAll();
  }

  /// Asks once: where chats sync this reaches every device.
  Future<void> _clearKapyHistory(KapyAi ai) async {
    final clear = await showSettingsConfirm(
      context,
      title: 'Clear chat history?',
      body: [
        ai.chatsSync
            ? 'Every Kapy AI chat is deleted on all your devices.'
            : 'Every Kapy AI chat on $kapyThisDevice is deleted.',
        if (ai.hasRecaps) 'This also deletes your recaps.',
        'This can’t be undone.',
      ].join(' '),
      action: 'Clear',
      actionKey: const ValueKey('kapy-ai-clear-confirm'),
    );
    if (clear) await ai.clearHistory();
  }
}
