part of '../settings_dialog.dart';

extension _KapyAiSection on _SettingsDialogState {
  /// Kapy AI, only where the build carries it.
  KapyAi? get _kapyAi => kapyAiAvailable ? widget.kapyAi : null;

  /// What Search is called: it also asks Kapy AI while that is on.
  String _shortcutLabel(ShortcutAction action) =>
      action == ShortcutAction.findNotes && (_kapyAi?.enabled ?? false)
      ? 'Search or Ask Kapy AI'
      : action.label;

  List<_Group> _kapyAiGroups() {
    final ai = _kapyAi;
    if (ai == null) return const [];
    final word = kapyDeviceWord;
    final keys = widget.shortcuts
        .bindingFor(ShortcutAction.toggleKapyAi)
        ?.keycapLabel;
    final deviceLine = kapyDeviceModelLine(ai.device);
    // What Kapy AI does, which stays true even when nothing on this device can
    // answer: the note then says what would make it work.
    final blurb = [
      'Answers from your notes in a panel beside the page',
      if (keys != null && AppPlatform.isDesktop) '$keys opens it',
    ].join('. ');
    final accounts = [...ai.accounts]
      ..sort((a, b) => a.kind.index.compareTo(b.kind.index));
    return [
      _Group('Kapy AI', [
        _toggle(
          'kapy-ai-toggle',
          'Kapy AI',
          switch (ai.device.note) {
            final note? => '$blurb. $note',
            null when ai.device.status == DeviceModelStatus.unavailable =>
              'No model on this device. Kapy AI Cloud on Pro still answers, '
                  'and so does a key you add',
            null => blurb,
          },
          value: ai.enabled,
          onChanged: (value) => ai.enabled = value,
          byDefault: true,
          keywords: ['ai', 'assistant', 'ask', 'chat', 'questions', 'answers'],
        ),
        _Setting(
          'kapy-ai-default-model',
          'Default model',
          subtitle: ai.isPro
              ? 'Used for new chats. Each chat can switch in the panel'
              : 'Kapy AI Cloud is part of Pro',
          keywords: ['model', 'cloud', 'on this device', 'new chats'],
          value: kapyDefaultModelLabel(ai.defaultModel),
          control: KapyDefaultModelButton(kapyAi: ai),
        ),
        if (deviceLine != null)
          _Setting(
            'kapy-ai-device-model',
            'On-device model',
            subtitle: deviceLine,
            keywords: [
              'gemma',
              'apple intelligence',
              'offline',
              'local',
              'download',
            ],
            control: kapyDeviceModelControl(ai),
          ),
        _Setting(
          'kapy-ai-clear-history',
          'Clear chat history',
          subtitle: ai.chatsSync
              ? 'Deletes every Kapy AI chat on all your devices'
              : 'Deletes every Kapy AI chat on this $word',
          keywords: ['delete chats', 'history', 'conversations'],
          control: SettingsRowButton(
            key: const ValueKey('kapy-ai-clear'),
            label: 'Clear…',
            destructive: true,
            onPressed: () => unawaited(_clearKapyHistory(ai)),
          ),
        ),
      ]),
      if (ai.memories case final memories?) _memoryGroup(ai, memories),
      if (accounts.isNotEmpty)
        _Group(
          'Your accounts',
          [
            for (final account in accounts)
              _Setting(
                kapyAccountRowId(account.kind),
                kapyAccountName(account.kind),
                subtitle: kapyAccountLine(account),
                keywords: switch (account.kind) {
                  KapyAccountKind.codex => ['openai', 'gpt', 'codex cli'],
                  KapyAccountKind.claudeCode => ['anthropic', 'claude'],
                  KapyAccountKind.openRouter => ['api key', 'key', 'gemini'],
                },
                row: KapyAccountRow(kapyAi: ai, account: account),
              ),
          ],
          note:
              'Models from a plan or key you already have. Hidden notes never '
              'go to them',
        ),
    ];
  }

  /// What Kapy AI remembers: the switch, the list, and Forget everything.
  _Group _memoryGroup(KapyAi ai, KapyMemories memories) {
    final count = memories.all.length;
    final where = memories.syncing
        ? 'on all your devices'
        : 'on this $kapyDeviceWord';
    return _Group('Memory', [
      _toggle(
        'kapy-ai-memory-toggle',
        'Memory',
        'Remembers what you tell Kapy AI, like your name or how you like '
            'answers',
        value: memories.on,
        onChanged: (value) => memories.on = value,
        byDefault: true,
        keywords: ['remember', 'memory', 'memories', 'forget', 'personal'],
      ),
      _Setting(
        'kapy-ai-memories',
        'What Kapy AI remembers',
        subtitle: count == 0
            ? 'Nothing yet'
            : '${count == 1 ? '1 thing' : '$count things'}, kept $where',
        keywords: ['memories', 'remembered', 'edit', 'delete'],
        control: SettingsRowButton(
          key: const ValueKey('kapy-ai-memories-open'),
          label: 'See all',
          onPressed: () => unawaited(showKapyMemories(context, memories)),
        ),
      ),
      _Setting(
        'kapy-ai-forget-all',
        'Forget everything',
        subtitle: 'Deletes everything Kapy AI remembers, $where',
        keywords: ['forget', 'delete memories', 'clear memory'],
        control: SettingsRowButton(
          key: const ValueKey('kapy-ai-forget-all-button'),
          label: 'Forget…',
          destructive: true,
          onPressed: count == 0
              ? null
              : () => unawaited(_forgetEverything(memories, where)),
        ),
      ),
    ]);
  }

  Future<void> _forgetEverything(KapyMemories memories, String where) async {
    final forget = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Forget everything?'),
        content: Text(
          'Kapy AI forgets everything it remembers, $where. '
          'This can’t be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const ValueKey('kapy-ai-forget-all-confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            style: KapyTheme.destructiveButton(context),
            child: const Text('Forget'),
          ),
        ],
      ),
    );
    if (forget == true) memories.forgetAll();
  }

  /// Asks once: where chats sync this reaches every device.
  Future<void> _clearKapyHistory(KapyAi ai) async {
    final clear = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Clear chat history?'),
        content: Text(
          [
            ai.chatsSync
                ? 'Every Kapy AI chat is deleted on all your devices.'
                : 'Every Kapy AI chat on this $kapyDeviceWord is deleted.',
            if (ai.hasRecaps) 'This also deletes your recaps.',
            'This can’t be undone.',
          ].join(' '),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const ValueKey('kapy-ai-clear-confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            style: KapyTheme.destructiveButton(context),
            child: const Text('Clear'),
          ),
        ],
      ),
    );
    if (clear == true) await ai.clearHistory();
  }
}
