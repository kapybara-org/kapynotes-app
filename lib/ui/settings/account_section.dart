part of '../settings_dialog.dart';

/// Account & sync's page one level in: password, passphrase, recovery key
/// and signing out other devices.
const _securityPage = 'security';

extension _AccountSection on _SettingsDialogState {
  List<Widget> _accountPane() => [
    SyncPane(
      account: widget.account!,
      wasSignedIn: widget.layoutPrefs.wasSignedIn,
      middle: [
        PlanGroup(account: widget.account!, cloudAccess: widget.cloudAccess),
      ],
    ),
  ];

  ({String title, List<Widget> children})? _accountSubpage(String page) => null;

  List<_Group> _accountSubpageGroups(String page) => const [];

  List<Widget> _sharingPane() => [
    SharingSection(
      account: widget.account!,
      notes: widget.notes,
      displayTime: widget.layoutPrefs.displayTime,
      start: widget.section == SettingsSection.sharing
          ? widget.sharingStart
          : null,
      onOpenNote: widget.onOpenNote == null ? null : _openNote,
      onShowPlan: _showPlan,
    ),
  ];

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
      if (sharing.teams.any(
        (space) => space.isOwner && space.invites.isNotEmpty,
      ))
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
    return switch (account.state) {
      AccountState.ready => [
        entry(
          'Your name and picture',
          target: 'profile-card',
          keywords: ['profile', 'display name', 'photo', 'avatar', 'email'],
        ),
        entry(
          'Password',
          target: 'password-row',
          page: _securityPage,
          group: 'Sign-in and security',
          keywords: ['sign in', 'log in', 'login'],
        ),
        entry(
          'Passphrase',
          target: 'passphrase-row',
          page: _securityPage,
          group: 'Sign-in and security',
          keywords: ['encryption', 'change passphrase', 'unlock', 'key'],
        ),
        entry(
          'Recovery key',
          target: 'recovery-key-row',
          page: _securityPage,
          group: 'Sign-in and security',
          keywords: ['recovery', 'lost passphrase', 'backup key'],
        ),
        entry(
          'Sign out other devices',
          target: 'sign-out-others-row',
          page: _securityPage,
          group: 'Sign-in and security',
          keywords: ['other devices', 'sessions', 'log out everywhere'],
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
        entry(
          'Online speech to text',
          target: 'plan-transcription-usage',
          group: 'Plan',
          keywords: ['cloud transcription', 'minutes', 'usage', 'allowance'],
        ),
        entry(
          'Online summaries',
          target: 'plan-summary-usage',
          group: 'Plan',
          keywords: ['cloud summaries', 'summaries', 'usage', 'allowance'],
        ),
        entry(
          'Storage',
          target: 'plan-storage-usage',
          group: 'Plan',
          keywords: ['space', 'attachments', 'usage', 'quota', 'limit'],
        ),
        entry(
          'Sign out',
          target: 'sign-out-row',
          group: 'Sign out or delete',
          keywords: ['log out', 'logout', 'account'],
        ),
        entry(
          'Delete account',
          target: 'delete-account',
          group: 'Sign out or delete',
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
