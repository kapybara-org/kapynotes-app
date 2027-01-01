part of '../settings_dialog.dart';

/// The sidebar: search, the account head, and the sections under their
/// group names.
class _SettingsSidebar extends StatelessWidget {
  const _SettingsSidebar({
    required this.search,
    required this.account,
    required this.wasSignedIn,
    required this.sections,
    required this.selected,
    required this.matched,
    required this.counts,
    required this.onSelect,
    required this.onContact,
    this.body,
    this.footer,
  });

  final Widget search;
  final Account? account;
  final bool wasSignedIn;
  final List<SettingsSection> sections;

  /// Null while search results are showing.
  final SettingsSection? selected;

  /// The sections a search found something in, or null while not searching.
  final Set<SettingsSection>? matched;

  /// What needs the person in each section; see [SettingsSectionMark].
  final Map<SettingsSection, int> counts;
  final ValueChanged<SettingsSection> onSelect;

  /// Opens the letter. Always there, signed in or out. Hidden only while
  /// search results take the scroll's place.
  final VoidCallback onContact;

  /// In place of the account and the sections: search results, when the
  /// dialog is too narrow to show them beside the sidebar.
  final Widget? body;

  /// Under the sections: the "What's new" card after an update.
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    final account = this.account;
    final shown = [
      for (final group in settingsGroups)
        (
          group: group,
          sections: [
            for (final section in group.sections)
              if (sections.contains(section)) section,
          ],
        ),
    ].where((group) => group.sections.isNotEmpty).toList();
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          search,
          const SizedBox(height: 12),
          Expanded(
            child:
                body ??
                SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (account != null &&
                          sections.contains(SettingsSection.account)) ...[
                        _SidebarAccountHead(
                          account: account,
                          wasSignedIn: wasSignedIn,
                          selected: selected == SettingsSection.account,
                          dimmed:
                              matched != null &&
                              !matched!.contains(SettingsSection.account),
                          onTap: () => onSelect(SettingsSection.account),
                        ),
                        const SizedBox(height: 14),
                      ],
                      for (final group in shown) ...[
                        if (group != shown.first) const SizedBox(height: 14),
                        if (settingsGroupLabel(group.group, group.sections)
                            case final label?)
                          _SidebarGroupLabel(label),
                        for (final section in group.sections) ...[
                          if (section != group.sections.first)
                            const SizedBox(height: 1),
                          _SidebarRow(
                            key: ValueKey('settings-section-${section.name}'),
                            section: section,
                            selected: section == selected,
                            dimmed:
                                matched != null && !matched!.contains(section),
                            count: counts[section] ?? 0,
                            onTap: () => onSelect(section),
                          ),
                        ],
                      ],
                      const SizedBox(height: 14),
                      _ContactSidebarRow(onTap: onContact),
                    ],
                  ),
                ),
          ),
          if (footer case final footer?) ...[
            const SizedBox(height: 10),
            footer,
          ],
        ],
      ),
    );
  }
}

/// The foot of the sidebar once the app has updated: the version it is now,
/// a way to its notes in About, and a × that hides it until the next one.
class _WhatsNewCard extends StatelessWidget {
  const _WhatsNewCard({
    required this.version,
    required this.onOpen,
    required this.onHide,
  });

  final String version;
  final VoidCallback onOpen;
  final VoidCallback onHide;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Material(
      key: const ValueKey('settings-whats-new'),
      color: palette.cardBackground,
      borderRadius: BorderRadius.circular(AppRadii.group),
      child: InkWell(
        key: const ValueKey('settings-whats-new-open'),
        onTap: onOpen,
        borderRadius: BorderRadius.circular(AppRadii.group),
        hoverColor: palette.hoverWash,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 8, 4, 9),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Semantics(
                  button: true,
                  label: "What's new in $version",
                  excludeSemantics: true,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        "What's new in $version",
                        style: TextRole.control.style(
                          palette,
                          tabular: true,
                          touch: false,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'See the release notes',
                        style: chromeStyle(
                          size: 12,
                          line: 15,
                          weight: AppWeight.regular,
                          color: palette.accentText,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              IconButton(
                key: const ValueKey('settings-whats-new-hide'),
                tooltip: "Hide what's new",
                onPressed: onHide,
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
            ],
          ),
        ),
      ),
    );
  }
}

/// Who is signed in, at the top of the sidebar: their picture, their name,
/// and their plan and sync in a line. It opens Account & sync.
class _SidebarAccountHead extends StatelessWidget {
  const _SidebarAccountHead({
    required this.account,
    required this.wasSignedIn,
    required this.selected,
    required this.dimmed,
    required this.onTap,
  });

  final Account account;
  final bool wasSignedIn;
  final bool selected;
  final bool dimmed;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return ListenableBuilder(
      listenable: Listenable.merge([account, ?account.billing]),
      builder: (context, _) {
        final (title, line) = accountHeadWords(account, wasSignedIn);
        final user = account.user;
        final signedIn = account.state == AccountState.ready && user != null;
        final face = signedIn
            ? CrownedFace(
                extent: 32,
                pro: ownsPro(account),
                child: ProfileAvatar(
                  name: user.displayName,
                  image: user.image,
                  extent: 32,
                ),
              )
            : const SignedOutFace(extent: 32);
        return Semantics(
          button: true,
          selected: selected,
          child: Material(
            key: const ValueKey('settings-section-account'),
            color: selected ? palette.selectedBackground : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
            child: InkWell(
              onTap: onTap,
              borderRadius: BorderRadius.circular(8),
              hoverColor: palette.hoverWash,
              child: Padding(
                padding: const EdgeInsets.all(6),
                child: Opacity(
                  opacity: dimmed ? 0.4 : 1,
                  child: Row(
                    children: [
                      face,
                      const SizedBox(width: 9),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextRole.control.style(
                                palette,
                                weight: AppWeight.medium,
                                touch: false,
                              ),
                            ),
                            const SizedBox(height: 1),
                            Text.rich(
                              _planWords(
                                context,
                                line,
                                chromeStyle(
                                  size: 12,
                                  line: 15,
                                  weight: AppWeight.regular,
                                  color: palette.textSecondary,
                                ),
                              ),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// The account line, with Pro in gold while the account has it.
TextSpan _planWords(BuildContext context, String line, TextStyle style) =>
    line.contains('Pro · ')
    ? proInGold(context, line, style)
    : TextSpan(text: line, style: style);

/// What the account head and the phone's account card say: a name and its
/// plan and sync, or how far signing in has got.
(String, String) accountHeadWords(Account account, bool wasSignedIn) {
  final user = account.user;
  final label = SettingsSection.account.label;
  if (account.state == AccountState.ready && user != null) {
    final billing = account.billing;
    final plan = billing?.entitlements;
    // The plan as the Account page's chip says it; paused only when the
    // account's own notes really are held back for want of Pro.
    final sync = billing?.deviceWaiting ?? false
        ? 'Not syncing yet'
        : account.sync?.personalNeedsPro ?? false
        ? 'Sync paused'
        : 'Synced';
    return (
      user.displayName,
      switch (plan) {
        null => sync,
        _ when billing?.trialRunning ?? false => 'Pro trial · $sync',
        final plan when plan.isPro => 'Pro · $sync',
        _ => 'Free · $sync',
      },
    );
  }
  return switch (account.state) {
    AccountState.signedOut => (
      "You're not signed in",
      wasSignedIn || account.signedOutReason != null
          ? 'New changes are only on this device'
          : 'Notes are only on this device',
    ),
    AccountState.restoring => (label, 'Checking your account'),
    AccountState.needsProfile => (label, 'Choose the name people will see'),
    AccountState.needsPassphrase => (
      label,
      'Save your passphrase to start syncing',
    ),
    AccountState.locked => (label, 'Unlock to read these notes here'),
    AccountState.keysChanged => (label, 'Waiting for your new passphrase'),
    AccountState.needsAccountDecision => (
      label,
      'Choose what happens to local notes',
    ),
    AccountState.ready => (label, 'Signed in'),
  };
}

/// A group's name over its sections in the sidebar, quiet and in sentence
/// case.
class _SidebarGroupLabel extends StatelessWidget {
  const _SidebarGroupLabel(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    // Larger text: the name wraps whole rather than stopping at "…", and
    // keeps "Kapy AI" together.
    final whole = textEnlarged(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 0, 8, 4),
      child: Text(
        whole ? label.replaceAll('Kapy AI', 'Kapy\u00A0AI') : label,
        maxLines: whole ? null : 1,
        overflow: whole ? null : TextOverflow.ellipsis,
        style: TextRole.meta.style(context.palette, touch: false),
      ),
    );
  }
}

/// One section in the sidebar: its icon, its name, and a count at the end.
/// Contact us, under the sections. Not a section: it opens the letter.
class _ContactSidebarRow extends StatelessWidget {
  const _ContactSidebarRow({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final whole = textEnlarged(context);
    return Semantics(
      button: true,
      label: 'Contact us',
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(6),
        child: InkWell(
          key: const ValueKey('settings-contact-us'),
          onTap: onTap,
          borderRadius: BorderRadius.circular(6),
          hoverColor: palette.hoverWash,
          child: Container(
            height: whole ? null : 28,
            constraints: whole ? const BoxConstraints(minHeight: 28) : null,
            padding: EdgeInsets.symmetric(
              horizontal: 8,
              vertical: whole ? 3 : 0,
            ),
            child: Row(
              children: [
                SizedBox.square(
                  dimension: 16,
                  child: Center(
                    child: KapyIcon(
                      KapyIcons.mailOutlined,
                      size: 16,
                      color: palette.textSecondary,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Contact us',
                    maxLines: whole ? null : 1,
                    overflow: whole ? null : TextOverflow.ellipsis,
                    style: TextRole.control.inColor(
                      palette.textPrimary,
                      touch: false,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SidebarRow extends StatelessWidget {
  const _SidebarRow({
    super.key,
    required this.section,
    required this.selected,
    required this.dimmed,
    required this.count,
    required this.onTap,
  });

  final SettingsSection section;
  final bool selected;

  /// A search found nothing here: its icon and name dim, and the row still
  /// opens.
  final bool dimmed;
  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    // Larger text: the row grows to hold its name, which wraps whole.
    final whole = textEnlarged(context);
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: selected ? palette.selectedBackground : Colors.transparent,
        borderRadius: BorderRadius.circular(6),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(6),
          hoverColor: palette.hoverWash,
          child: Container(
            height: whole ? null : 28,
            constraints: whole ? const BoxConstraints(minHeight: 28) : null,
            padding: EdgeInsets.symmetric(
              horizontal: 8,
              vertical: whole ? 3 : 0,
            ),
            child: Row(
              children: [
                SettingsIcon(section, selected: selected, dimmed: dimmed),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    section.label,
                    maxLines: whole ? null : 1,
                    overflow: whole ? null : TextOverflow.ellipsis,
                    style: TextRole.control.inColor(
                      dimmed ? palette.textTertiary : palette.textPrimary,
                      weight: selected ? AppWeight.medium : AppWeight.regular,
                      touch: false,
                    ),
                  ),
                ),
                if (count > 0) ...[
                  const SizedBox(width: 6),
                  SettingsSectionMark(section: section, count: count),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// What the list shows beside a section when something in it needs the
/// person, in the same place on every shape: invitations as a red count,
/// General's suggestions as a quiet count, and anything else as a dot. Each
/// row it counts wears [SettingsAttentionDot], and both go once it's done.
class SettingsSectionMark extends StatelessWidget {
  const SettingsSectionMark({
    super.key,
    required this.section,
    required this.count,
  });

  final SettingsSection section;
  final int count;

  @override
  Widget build(BuildContext context) => switch (section) {
    SettingsSection.sharing => _CountBadge(count),
    SettingsSection.general => Text(
      '$count',
      key: const ValueKey('settings-section-count'),
      style: chromeStyle(
        size: AppPlatform.hasPointer ? 12 : SettingsMetrics.titleSize,
        line: 16,
        weight: AppWeight.regular,
        color: context.palette.textTertiary,
        tabular: true,
      ),
    ),
    _ => const SettingsAttentionDot(),
  };
}

/// A red count: invitations waiting for an answer.
class _CountBadge extends StatelessWidget {
  const _CountBadge(this.count);

  final int count;

  static const _red = Color(0xFFC93B36);

  @override
  Widget build(BuildContext context) {
    final touch = !AppPlatform.hasPointer;
    return Container(
      height: touch ? 22 : 16,
      constraints: BoxConstraints(minWidth: touch ? 22 : 16),
      padding: EdgeInsets.symmetric(horizontal: touch ? 7 : 6),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: _red,
        borderRadius: BorderRadius.circular(AppRadii.pill),
      ),
      child: Text(
        '$count',
        style: chromeStyle(
          size: touch ? 14 : 11,
          line: touch ? 22 : 16,
          weight: AppWeight.medium,
          color: Colors.white,
          tabular: true,
        ),
      ),
    );
  }
}

/// Over the pane: ‹ and › through what was visited, the pane's name, and
/// the round close. Esc closes too.
class _SettingsToolbar extends StatelessWidget {
  const _SettingsToolbar({
    required this.title,
    required this.onBack,
    required this.onForward,
    this.back = true,
    this.forward = true,
  });

  final String title;
  final VoidCallback? onBack;
  final VoidCallback? onForward;

  /// Whether ‹ shows. The narrow dialog's sections have nothing above them.
  final bool back;

  /// Whether › shows. The narrow dialog only ever goes back up.
  final bool forward;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    Widget step(KapyIconData glyph, String tip, Key key, VoidCallback? onTap) =>
        Tooltip(
          message: tip,
          child: Opacity(
            opacity: onTap == null ? 0.35 : 1,
            child: Material(
              type: MaterialType.transparency,
              child: InkWell(
                key: key,
                onTap: onTap,
                borderRadius: BorderRadius.circular(6),
                hoverColor: palette.hoverWash,
                child: SizedBox.square(
                  dimension: 26,
                  child: Center(
                    child: KapyIcon(
                      glyph,
                      size: 16,
                      color: palette.textPrimary,
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
    return Container(
      height: 52,
      padding: const EdgeInsets.only(left: 16, right: 14),
      child: Row(
        children: [
          if (back)
            step(
              KapyIcons.chevronLeftRounded,
              'Back',
              const ValueKey('settings-back'),
              onBack,
            ),
          if (forward) ...[
            const SizedBox(width: 4),
            step(
              KapyIcons.chevronRightRounded,
              'Forward',
              const ValueKey('settings-forward'),
              onForward,
            ),
          ],
          if (back || forward) const SizedBox(width: 12),
          Expanded(
            child: Text(
              title,
              key: const ValueKey('settings-pane-title'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: chromeStyle(
                size: 16,
                line: 22,
                weight: AppWeight.semibold,
                color: palette.textPrimary,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Tooltip(
            message: 'Close',
            child: Material(
              key: const ValueKey('settings-done'),
              color: palette.controlBackground,
              shape: const CircleBorder(),
              child: InkWell(
                onTap: () => Navigator.of(context).pop(),
                customBorder: const CircleBorder(),
                child: SizedBox.square(
                  dimension: 24,
                  child: Center(
                    child: Semantics(
                      label: 'Close',
                      child: KapyIcon(
                        KapyIcons.closeRounded,
                        size: 12,
                        color: palette.textSecondary,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The account at the head of the phone's list: the face and name of whoever
/// is signed in, with their plan and sync, or how far signing in has got.
/// Signed out, it says the notes are only on this phone and offers Sign in,
/// which drops under the words at large text. It is the list's one Sign in,
/// so off an iPhone or iPad it also says what signing in keeps, as Account
/// & sync does.
class _PhoneAccountCard extends StatelessWidget {
  const _PhoneAccountCard({
    super.key,
    required this.account,
    required this.wasSignedIn,
    required this.onTap,
  });

  final Account account;
  final bool wasSignedIn;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return ListenableBuilder(
      listenable: Listenable.merge([account, ?account.billing]),
      builder: (context, _) {
        final (title, words) = accountHeadWords(account, wasSignedIn);
        final user = account.user;
        final signedIn = account.state == AccountState.ready && user != null;
        final signedOut = account.state == AccountState.signedOut;
        final line = signedIn && !AppPlatform.isAndroid
            ? '${SettingsSection.account.label} · $words'
            : (signedOut && !AppPlatform.isIOS
                      ? signedOutLine(
                          wasSignedIn:
                              wasSignedIn || account.signedOutReason != null,
                        )
                      : words)
                  .replaceFirst('this device', 'this $thisPhoneWord');
        final stacked = MediaQuery.textScalerOf(context).scale(10) > 15;
        final signIn = signedOut ? _SignInPill(onTap: onTap) : null;
        final text = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(title, style: TextRole.title.style(palette, touch: true)),
            const SizedBox(height: 1),
            Text.rich(
              _planWords(
                context,
                line,
                chromeStyle(
                  size: 14,
                  line: 19,
                  weight: AppWeight.regular,
                  color: palette.textTertiary,
                ),
              ),
            ),
            if (signIn != null && stacked) ...[
              const SizedBox(height: 10),
              signIn,
            ],
          ],
        );
        return Semantics(
          button: true,
          label: signIn == null ? null : '$title. $line. Sign in',
          excludeSemantics: signIn != null,
          onTap: signIn == null ? null : onTap,
          child: SettingsGroup(
            children: [
              InkWell(
                onTap: onTap,
                child: Container(
                  constraints: const BoxConstraints(minHeight: 80),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 9,
                  ),
                  child: Row(
                    children: [
                      if (signedIn)
                        CrownedFace(
                          extent: 56,
                          pro: ownsPro(account),
                          child: ProfileAvatar(
                            name: user.displayName,
                            image: user.image,
                            extent: 56,
                          ),
                        )
                      else
                        const SignedOutFace(extent: 56),
                      const SizedBox(width: 12),
                      Expanded(child: text),
                      if (signIn == null || !stacked) ...[
                        const SizedBox(width: 12),
                        signIn ??
                            KapyIcon(
                              KapyIcons.chevronRightRounded,
                              size: SettingsMetrics.chevronSize,
                              color: palette.textTertiary,
                            ),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Sign in, as the filled pill the signed-out account head ends with.
class _SignInPill extends StatelessWidget {
  const _SignInPill({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Material(
      key: const ValueKey('account-row-sign-in'),
      color: palette.accentFill,
      shape: const StadiumBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
          child: Text(
            'Sign in',
            style: chromeStyle(
              size: 14,
              line: 20,
              weight: AppWeight.medium,
              color: palette.onAccent,
            ),
          ),
        ),
      ),
    );
  }
}

/// One section on the phone's list: its icon and name, what it is set to or
/// what waits in it, and the chevron. Android adds the summary under it, and
/// at large text what it is set to goes under the name too.
/// Contact us on the phone's list, above the version.
class _PhoneContactRow extends StatelessWidget {
  const _PhoneContactRow({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final extent = AppPlatform.isAndroid ? 24.0 : 28.0;
    return SettingsRow(
      key: const ValueKey('settings-contact-us'),
      title: 'Contact us',
      leading: SizedBox.square(
        dimension: extent,
        child: Center(
          child: KapyIcon(
            KapyIcons.mailOutlined,
            size: 20,
            color: palette.textSecondary,
          ),
        ),
      ),
      onTap: onTap,
      trailing: AppPlatform.isAndroid
          ? null
          : KapyIcon(
              KapyIcons.chevronRightRounded,
              size: SettingsMetrics.chevronSize,
              color: palette.textTertiary,
            ),
    );
  }
}

class _PhoneSectionRow extends StatelessWidget {
  const _PhoneSectionRow({
    super.key,
    required this.section,
    required this.onTap,
    this.value,
    this.count = 0,
  });

  final SettingsSection section;
  final VoidCallback onTap;
  final String? value;

  /// What needs the person in it; see [SettingsSectionMark].
  final int count;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    if (AppPlatform.isAndroid) {
      return SettingsRow(
        title: section.label,
        subtitle: this.value ?? section.summary,
        leading: SettingsIcon(section, size: 20, extent: 24),
        onTap: onTap,
        trailing: count > 0
            ? SettingsSectionMark(section: section, count: count)
            : null,
      );
    }
    // From 1.5× text the value goes under the name, so neither breaks.
    final large = MediaQuery.textScalerOf(context).scale(10) > 15;
    final value = large ? null : this.value;
    return SettingsRow(
      title: section.label,
      subtitle: large ? this.value : null,
      leading: SettingsIcon(section, size: 20, extent: 28),
      onTap: onTap,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (count > 0) ...[
            SettingsSectionMark(section: section, count: count),
            const SizedBox(width: 10),
          ],
          if (value != null)
            SettingsValue(value)
          else
            KapyIcon(
              KapyIcons.chevronRightRounded,
              size: SettingsMetrics.chevronSize,
              color: palette.textTertiary,
            ),
        ],
      ),
    );
  }
}

/// One screen of the sheet. The list of sections has a large title under
/// Done; a section or a page one level in has a round back button and its
/// name in the middle.
class _SheetPage extends StatelessWidget {
  const _SheetPage({
    required this.title,
    required this.bottomInset,
    required this.children,
    this.large = false,
    this.flashTarget,
    this.flash,
  });

  final String title;
  final bool large;

  /// The home indicator, which the sheet reaches under but nothing scrolls
  /// beneath.
  final double bottomInset;
  final List<Widget> children;

  /// The row a search result led to, lit over the page.
  final ValueListenable<RenderBox?>? flashTarget;
  final Animation<double>? flash;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final dark = palette.brightness == Brightness.dark;
    final pillColor = dark ? palette.hover : palette.cardBackground;
    final pillShadow = [
      if (!dark)
        const BoxShadow(
          color: Color(0x14000000),
          offset: Offset(0, 1),
          blurRadius: 4,
        ),
      BoxShadow(
        color: dark ? const Color(0x1AFFFFFF) : const Color(0x0F000000),
        spreadRadius: 0.5,
      ),
    ];
    final barText = TextRole.title.style(palette, touch: true);
    Widget pill({
      required Widget child,
      required VoidCallback onTap,
      Key? key,
      String? label,
      bool round = false,
    }) => Semantics(
      button: true,
      label: label,
      child: Container(
        height: 44,
        width: round ? 44 : null,
        decoration: BoxDecoration(
          color: pillColor,
          borderRadius: BorderRadius.circular(22),
          boxShadow: pillShadow,
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            key: key,
            onTap: onTap,
            customBorder: const StadiumBorder(),
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: round ? 0 : 16),
              child: Center(widthFactor: 1, child: child),
            ),
          ),
        ),
      ),
    );
    final done = pill(
      key: const ValueKey('settings-sheet-done'),
      onTap: () => Navigator.of(context, rootNavigator: true).pop(),
      child: Text('Done', style: barText),
    );
    if (AppPlatform.isAndroid) {
      return _androidPage(context);
    }
    final bar = SizedBox(
      height: 44,
      child: large
          ? Align(alignment: Alignment.centerRight, child: done)
          : Stack(
              alignment: Alignment.center,
              children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: pill(
                    key: const ValueKey('settings-sheet-back'),
                    label: 'Back',
                    round: true,
                    onTap: () => Navigator.of(context).maybePop(),
                    child: KapyIcon(
                      KapyIcons.chevronLeftRounded,
                      size: 22,
                      color: palette.textPrimary,
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 64),
                  child: MediaQuery.withClampedTextScaling(
                    maxScaleFactor: 1.3,
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: barText,
                    ),
                  ),
                ),
              ],
            ),
    );
    // Opaque, because these pages slide over one another.
    return ColoredBox(
      color: palette.sidebarBackground,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(16, 4, 16, large ? 0 : 12),
            child: bar,
          ),
          if (large)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 6, 20, 12),
              child: MediaQuery.withClampedTextScaling(
                maxScaleFactor: 1.3,
                child: Text(
                  title,
                  style: chromeStyle(
                    size: 34,
                    line: 41,
                    weight: 700,
                    color: palette.textPrimary,
                  ),
                ),
              ),
            ),
          Expanded(
            child: _withFlash(
              SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(16, 0, 16, 24 + bottomInset),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: children,
                ),
              ),
              flashTarget,
              flash,
            ),
          ),
        ],
      ),
    );
  }

  /// Android's page: the list's title large at the left with nothing over
  /// it, and a page's back arrow over its large title, as p11 and p12 draw.
  Widget _androidPage(BuildContext context) {
    final palette = context.palette;
    return ColoredBox(
      color: palette.sidebarBackground,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!large)
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 4, 8, 0),
              child: Align(
                alignment: Alignment.centerLeft,
                child: IconButton(
                  key: const ValueKey('settings-sheet-back'),
                  tooltip: 'Back',
                  onPressed: () => Navigator.of(context).maybePop(),
                  icon: KapyIcon(
                    KapyIcons.arrowBackRounded,
                    size: 24,
                    color: palette.textPrimary,
                  ),
                ),
              ),
            ),
          Padding(
            padding: EdgeInsets.fromLTRB(24, large ? 28 : 12, 24, 16),
            child: MediaQuery.withClampedTextScaling(
              maxScaleFactor: 1.3,
              child: Text(
                title,
                style: chromeStyle(
                  size: 30,
                  line: 38,
                  weight: AppWeight.regular,
                  color: palette.textPrimary,
                ),
              ),
            ),
          ),
          Expanded(
            child: _withFlash(
              SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(16, 0, 16, 24 + bottomInset),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: children,
                ),
              ),
              flashTarget,
              flash,
            ),
          ),
        ],
      ),
    );
  }
}

/// The scrolling half of the dialog, whichever layout is in use.
class _ScrollingPane extends StatelessWidget {
  const _ScrollingPane({
    super.key,
    required this.controller,
    required this.children,
    this.flashTarget,
    this.flash,
  });

  final ScrollController controller;
  final List<Widget> children;

  /// The row a search result led to, lit over the pane. See
  /// [SettingsFlashLayer].
  final ValueListenable<RenderBox?>? flashTarget;
  final Animation<double>? flash;

  @override
  Widget build(BuildContext context) {
    final pane = Scrollbar(
      controller: controller,
      thumbVisibility: AppPlatform.hasPointer,
      thickness: 3,
      radius: const Radius.circular(AppRadii.pill),
      child: SingleChildScrollView(
        controller: controller,
        padding: const EdgeInsets.fromLTRB(28, 4, 28, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        ),
      ),
    );
    return _withFlash(pane, flashTarget, flash);
  }
}

/// The foot of the search results: the keys that work in them.
class _SearchHints extends StatelessWidget {
  const _SearchHints();

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    Widget hint(String keys, String what) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _Keycap(keys),
        const SizedBox(width: 6),
        Text(
          what,
          maxLines: 1,
          style: TextRole.meta.style(palette, touch: false),
        ),
      ],
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(40, 0, 40, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'Search knows other words for things: dark mode, font, startup, '
            'language, shortcut, backup.',
            style: TextRole.meta.style(palette, touch: false),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 16,
            runSpacing: 6,
            children: [
              hint('↵', 'Go to setting'),
              hint('↑↓', 'Move'),
              hint('esc', 'Clear'),
            ],
          ),
        ],
      ),
    );
  }
}

/// [child] with the search's light laid over it, where there is one.
Widget _withFlash(
  Widget child,
  ValueListenable<RenderBox?>? target,
  Animation<double>? progress,
) {
  if (target == null || progress == null) return child;
  return Stack(
    children: [
      Positioned.fill(child: child),
      Positioned.fill(
        child: IgnorePointer(
          child: SettingsFlashLayer(target: target, progress: progress),
        ),
      ),
    ],
  );
}
