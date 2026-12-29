part of '../settings_dialog.dart';

/// Account & sync's page one level in: the ways to sign in, password,
/// passphrase, recovery key and signing out other devices.
const _securityPage = 'security';

extension _AccountSection on _SettingsDialogState {
  List<Widget> _accountPane() => [
    SyncPane(
      account: widget.account!,
      wasSignedIn: widget.layoutPrefs.wasSignedIn,
      middle: [
        PlanGroup(account: widget.account!, cloudAccess: widget.cloudAccess),
        AddOnsGroup(account: widget.account!),
      ],
      onSecurity: () => _openSubpage(_securityPage),
      onLinkDevice: () => widget.asSheet
          ? _openSheetSection(SettingsSection.linkDevice)
          : _showSection(SettingsSection.linkDevice),
    ),
  ];

  ({String title, List<Widget> children})? _accountSubpage(String page) {
    if (page != _securityPage) return null;
    final account = widget.account!;
    return (
      title: 'Sign-in and security',
      children: [
        ListenableBuilder(
          listenable: account,
          builder: (context, _) {
            // Signed out or locked from elsewhere: the page has nothing left.
            if (account.state != AccountState.ready) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted && _subpage == _securityPage) _closeSubpage();
              });
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: _fromGroups(_accountSubpageGroups(page)),
            );
          },
        ),
      ],
    );
  }

  /// Sign-in and security's groups, which search reads too.
  List<_Group> _accountSubpageGroups(String page) {
    final account = widget.account;
    if (page != _securityPage ||
        account == null ||
        account.state != AccountState.ready) {
      return const [];
    }
    final readsAnytime = McpScope.maybeOf(context)?.readsAnytime ?? false;
    return [
      _Group('Ways to sign in', [
        _Setting(
          'email-code-row',
          'Email code',
          about: 'A code we email you',
          keywords: const ['sign in', 'log in', 'one-time code', 'email'],
          row: EmailCodeRow(account: account),
        ),
        for (final provider in providerWays(account))
          _Setting(
            '${provider.name}-way-row',
            provider.label,
            about: 'Sign in with your ${provider.label} account',
            keywords: [
              'sign in with ${provider.label}',
              'continue with ${provider.label}',
              'add ${provider.label}',
              'remove ${provider.label}',
              'log in',
            ],
            row: ProviderWayRow(account: account, provider: provider),
          ),
      ]),
      _Group(null, [
        _Setting(
          'password-row',
          'Password',
          about: 'For signing in without an emailed code',
          keywords: const ['sign in', 'log in', 'login', 'change password'],
          row: PasswordRow(account: account),
        ),
      ], note: passwordNote(account.hasPassword)),
      _Group(null, [
        _Setting(
          'passphrase-row',
          'Passphrase',
          about:
              'Locks your notes so only you can read them'
              '${readsAnytime ? readAnytimeException : ''}',
          keywords: const ['encryption', 'change passphrase', 'unlock', 'key'],
          row: PassphraseRow(account: account),
        ),
        _Setting(
          'recovery-key-row',
          'Recovery key',
          about: 'Gets you back in if you forget the passphrase',
          keywords: const ['recovery', 'lost passphrase', 'backup key'],
          row: RecoveryKeyRow(account: account),
        ),
      ], note: encryptionNote(account, readsAnytime: readsAnytime)),
      if (account.canRestore)
        _Group(null, [
          _Setting(
            'restore-row',
            'Notes from before the reset',
            about: 'Brings back what the old passphrase locked',
            keywords: const ['restore', 'reset', 'old passphrase'],
            row: RestoreRow(account: account),
          ),
        ], note: restoreNote(account)),
      _Group(null, [
        _Setting(
          'sign-out-others-row',
          'Sign out other devices',
          about: 'Every device but this one signs out',
          keywords: const ['other devices', 'sessions', 'log out everywhere'],
          row: SignOutOthersRow(account: account),
        ),
      ], note: 'Every device but this one signs out.'),
    ];
  }

  List<Widget> _sharingPane() => [_sharing(null)];

  Widget _sharing(String? page) => SharingSection(
    account: widget.account!,
    notes: widget.notes,
    displayTime: widget.layoutPrefs.displayTime,
    page: page,
    start: page == null && widget.section == SettingsSection.sharing
        ? _sharingStart
        : null,
    onStarted: () => _sharingStart = null,
    onOpen: _openSubpage,
    onBack: _closeSubpage,
    onOpenNote: widget.onOpenNote == null ? null : _openNote,
    onShareNote: widget.onShareNote == null ? null : _shareNote,
    onShowPlan: _showPlan,
  );

  ({String title, List<Widget> children})? _sharingSubpage(String page) {
    final title = SharingPages.title(widget.account?.sharing, page);
    if (title == null) return null;
    return (title: title, children: [_sharing(page)]);
  }

  /// Sharing's rows are there only once the account can share; until then
  /// the category itself is the place, and it says what is missing.
  List<SettingsSearchEntry<SettingsSection>> _sharingSearchEntries(
    Account account,
  ) {
    const section = SettingsSection.sharing;
    final sharing = account.sharing;
    if (sharing == null) return const [];
    SettingsSearchEntry<SettingsSection> entry(
      String title,
      String target,
      List<String> keywords,
    ) => SettingsSearchEntry(
      section: section,
      sectionLabel: section.label,
      title: title,
      icon: section.icon,
      target: target,
      keywords: keywords,
    );
    return [
      if (sharing.invites.isNotEmpty)
        entry('Invitations waiting for you', 'sharing-invites', const [
          'accept',
          'decline',
          'invited',
        ]),
      entry('People you share with', 'sharing-people', const [
        'share',
        'collaborate',
        'shared notes',
        'access',
        'stop sharing',
      ]),
      entry('Share with someone', 'share-with-someone', const [
        'invite',
        'add person',
        'email',
      ]),
      entry('Invitations you sent', 'sharing-sent', const [
        'pending',
        'cancel invitation',
        'invite link',
      ]),
      entry('Join with a link or code', 'join-row', const [
        'invite',
        'invitation',
        'link',
        'code',
        'join',
      ]),
      entry('Blocked people', 'blocked-people', const ['unblock', 'block']),
    ];
  }

  /// The account's rows change with where the account stands, so its
  /// entries do too: a signed-out account has a form, not a Sign out button.
  List<SettingsSearchEntry<SettingsSection>> _accountSearchEntries(
    Account account,
  ) {
    const section = SettingsSection.account;
    SettingsSearchEntry<SettingsSection> entry(
      String title, {
      String? target,
      String? page,
      String? group,
      List<String> keywords = const [],
    }) => SettingsSearchEntry(
      section: section,
      sectionLabel: section.label,
      title: title,
      icon: section.icon,
      target: target,
      page: page,
      group: group,
      keywords: keywords,
    );
    // The usage rows are offered only where PlanGroup draws them.
    final billing = account.billing;
    final plan = billing?.entitlements;
    final pro =
        plan != null &&
        (plan.isPro ||
            ((billing?.trialRunning ?? false) &&
                billing?.trialDaysLeft != null));
    final cloud = widget.cloudAccess;
    return switch (account.state) {
      AccountState.ready => [
        entry(
          'Your name and picture',
          target: 'profile-card',
          keywords: ['profile', 'display name', 'photo', 'avatar', 'email'],
        ),
        entry(
          'Sign-in and security',
          target: 'sign-in-security',
          keywords: [
            'security',
            'password',
            'passphrase',
            'recovery key',
            'google',
            'apple',
            'ways to sign in',
          ],
        ),
        if (plan != null)
          entry(
            'Add-ons',
            target: 'add-ons',
            group: 'Add-ons',
            keywords: ['storage', 'minutes', 'speech to text', 'buy', 'packs'],
          ),
        entry(
          'Devices',
          target: 'devices',
          group: 'Devices',
          keywords: ['devices', 'computers', 'phones', 'last seen', 'sessions'],
        ),
        entry(
          'Sync',
          target: 'sync-status',
          keywords: ['sync now', 'status', 'devices', 'cloud'],
        ),
        entry(
          'Plan',
          target: 'plan-current',
          group: 'Plan',
          keywords: ['pro', 'free', 'trial', 'subscription', 'upgrade'],
        ),
        if (pro && (cloud?.cloudTranscriptionAllowed ?? true))
          entry(
            'Online speech to text',
            target: 'plan-transcription-usage',
            group: 'Plan',
            keywords: ['cloud transcription', 'minutes', 'usage', 'allowance'],
          ),
        if (pro && (cloud?.cloudSummariesAllowed ?? true))
          entry(
            'Online summaries',
            target: 'plan-summary-usage',
            group: 'Plan',
            keywords: ['cloud summaries', 'summaries', 'usage', 'allowance'],
          ),
        if (plan != null)
          entry(
            'Storage',
            target: 'plan-storage-usage',
            group: 'Plan',
            keywords: ['space', 'attachments', 'usage', 'quota', 'limit'],
          ),
        entry(
          'Sign out',
          target: 'sign-out-row',
          keywords: ['log out', 'logout', 'account'],
        ),
        entry(
          'Delete account',
          target: 'delete-account',
          keywords: ['remove account', 'close account', 'erase'],
        ),
      ],
      // The form that signs in is the whole pane, so the pane is the place.
      AccountState.signedOut => [
        entry(
          'Sign in',
          keywords: ['log in', 'login', 'create account', 'sign up', 'sync'],
        ),
      ],
      _ => [
        entry('Account', keywords: ['passphrase', 'unlock', 'profile', 'sync']),
      ],
    };
  }
}
