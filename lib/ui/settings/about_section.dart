part of '../settings_dialog.dart';

/// About's page one level in: every release.
const _earlierPage = 'earlier';

extension _AboutSection on _SettingsDialogState {
  List<Widget> _aboutPane() {
    final updates = widget.updates;
    if (updates == null) {
      return [
        _StoreAboutPane(
          updates: widget.storeUpdates!,
          onEarlier: () => _openSubpage(_earlierPage),
        ),
        if (_rateGroup() case final rate?) ...[
          SizedBox(height: SettingsMetrics.groupGap),
          ..._fromGroups([rate]),
        ],
        if (_replayIntroGroup() case final replay?) ...[
          SizedBox(height: SettingsMetrics.groupGap),
          ..._fromGroups([replay]),
        ],
      ];
    }
    return [
      _AboutHeader(key: const ValueKey('app-version'), updates: updates),
      SizedBox(height: SettingsMetrics.groupGap),
      ..._fromGroups(_updateGroups(updates)),
      SizedBox(height: SettingsMetrics.groupGap),
      _ReleaseNotes(
        key: const ValueKey('changelog'),
        updates: updates,
        onEarlier: () => _openSubpage(_earlierPage),
      ),
      if (_replayIntroGroup() case final replay?) ...[
        SizedBox(height: SettingsMetrics.groupGap),
        ..._fromGroups([replay]),
      ],
    ];
  }

  /// Every release, one level into About.
  ({String title, List<Widget> children})? _aboutSubpage(String page) {
    if (page != _earlierPage) return null;
    final Widget group;
    if (widget.updates case final updates?) {
      group = _ChangelogGroup(
        history: updates.history,
        listenable: updates,
        installed: () => updates.currentVersion,
      );
    } else if (widget.storeUpdates case final updates?) {
      group = _ChangelogGroup(
        history: updates.history,
        listenable: updates,
        installed: () => updates.installedVersion,
      );
    } else {
      return null;
    }
    return (title: 'Earlier versions', children: [group]);
  }

  /// Replay intro, which plays the first-run steps again over the app.
  _Group? _replayIntroGroup() {
    final replay = widget.onReplayIntro;
    if (replay == null) return null;
    return _Group(null, [
      _Setting(
        'replay-intro',
        'Replay intro',
        keywords: ['intro', 'welcome', 'onboarding', 'tour', 'get started'],
        onTap: () {
          replay();
          Navigator.of(context).pop();
        },
        control: KapyIcon(
          KapyIcons.chevronRightRounded,
          size: SettingsMetrics.chevronSize,
          color: context.palette.textTertiary,
        ),
      ),
    ]);
  }

  /// Rate Kapy Notes, on a phone: the store's own page for Kapy Notes,
  /// where a rating or review is written. A link to the page, never the
  /// store's in-app request, which Google Play asks no button to call.
  _Group? _rateGroup() {
    final updates = widget.storeUpdates;
    if (updates == null || widget.updates != null) return null;
    final store = AppPlatform.isIOS ? 'the App Store' : 'Google Play';
    return _Group(null, [
      _Setting(
        'rate-app',
        'Rate Kapy Notes',
        about: 'Opens Kapy Notes on $store',
        keywords: ['rate', 'rating', 'review', 'stars', 'store', 'feedback'],
        onTap: () => unawaited(() async {
          if (await updates.openReviewPage() || !mounted) return;
          Toast.show(
            context,
            'Could not open $store',
            icon: KapyIcons.errorOutlined,
            isError: true,
          );
        }()),
        control: KapyIcon(
          KapyIcons.openExternalRounded,
          size: SettingsMetrics.chevronSize,
          color: context.palette.textTertiary,
        ),
      ),
    ]);
  }

  List<_Group> _aboutGroups() => [
    if (widget.updates case final updates?) ..._updateGroups(updates),
    ?_rateGroup(),
    ?_replayIntroGroup(),
  ];

  List<_Group> _updateGroups(UpdateChecker updates) {
    return [
      _Group(null, [
        if (!AppPlatform.isUpdatedByStore)
          _Setting(
            'update-row',
            'Check for updates',
            keywords: ['update', 'upgrade', 'new version', 'version'],
            row: _UpdateRow(updates: updates),
          ),
        if (AppPlatform.hasAutoUpdate)
          _toggle(
            'update-auto-download',
            'Download updates automatically',
            'So updating takes one click',
            value: updates.autoDownload,
            onChanged: (value) => updates.autoDownload = value,
            byDefault: true,
            keywords: ['auto update', 'automatic', 'background', 'restart'],
          ),
      ], note: _updatesNote(updates)),
    ];
  }

  /// When the update actually happens, which is not the same everywhere:
  /// Sparkle installs a downloaded release whenever the app quits, the
  /// Windows installer and a new AppImage only when asked, a .deb with its
  /// apt source by the system's updates, and Linux's other packages by hand,
  /// as is an AppImage release with nothing for this computer's processor.
  static String _updatesNote(UpdateChecker updates) {
    if (AppPlatform.isFlatpak) {
      return 'Flatpak keeps Kapy Notes up to date, through your software '
          'center or flatpak update.';
    }
    if (AppPlatform.isMicrosoftStore) {
      return 'The Microsoft Store keeps Kapy Notes up to date.';
    }
    if (AppPlatform.isUpdatedByApt) {
      return "Your system's software updates keep Kapy Notes up to date, "
          'along with your other apps.';
    }
    if (AppPlatform.isLinux && !AppPlatform.hasAutoUpdate) {
      return 'Checks for updates daily. Download opens the new version in '
          'your browser, to install the same way as this one.';
    }
    if (updates.hasNoPackage) {
      return "This version can't update this AppImage by itself. Download "
          'opens it in your browser, to install the same way as this one.';
    }
    if (!updates.autoDownload) {
      return 'Checks for updates daily. Nothing downloads until you choose '
          'Download.';
    }
    if (updates.staged != null) {
      return 'New versions download in the background and wait for you to '
          'restart.';
    }
    return AppPlatform.isMacOS
        ? 'Checks for updates daily and downloads them in the background. A '
              'downloaded update installs when you restart or quit.'
        : 'Checks for updates daily and downloads them in the background. A '
              'downloaded update installs when you choose Update and restart.';
  }
}

/// Whether the update row has a step only the person can take: download a
/// new version, try a failed download again, or restart into one that's
/// ready. Not while it downloads, checks or restarts on its own.
bool _updateWaitsForYou(UpdateChecker updates) =>
    !updates.isDownloading &&
    !updates.isInstalling &&
    (updates.staged != null || updates.available != null);

/// The only place the update state is spelled out: what the daily check
/// found, how far the download has got, and the button for whatever is next
/// — a check, a download, or the restart that installs it.
class _UpdateRow extends StatelessWidget {
  const _UpdateRow({required this.updates});

  final UpdateChecker updates;

  /// A check that has never reached the manifest may not claim anything, so
  /// the untouched state offers the check instead of asserting a verdict.
  ///
  /// A download or a restart in progress comes first, ahead of a release that
  /// is already on disk: the row says what is happening now.
  String _title() {
    if (updates.isInstalling) return 'Restarting to update';
    final available = updates.available;
    if (updates.isDownloading) {
      return available == null
          ? 'Downloading the update'
          : 'Downloading version ${available.version}';
    }
    final staged = updates.staged;
    if (staged != null) return 'Version ${staged.version} is ready';
    if (available != null) return 'Version ${available.version} available';
    if (updates.isChecking) return 'Checking for updates';
    return updates.lastChecked == null ? 'Check for updates' : 'Up to date';
  }

  /// Null when the title and the button already say it all.
  String? _subtitle() {
    if (updates.isInstalling) return null;
    final current = updates.currentVersion;
    final installed = current.isEmpty ? '' : ' · Current $current';
    if (updates.isDownloading) {
      final progress = updates.downloadProgress;
      return progress == null
          ? 'In the background$installed'
          : '${(progress * 100).floor()}%$installed';
    }
    // The version row above already names the build that is running, and the
    // button beside this one is long enough to squeeze it out.
    if (updates.staged != null) return updates.downloadError;
    if (updates.available != null) {
      return updates.downloadError ??
          (current.isEmpty ? 'Not downloaded yet' : 'Current $current');
    }
    if (updates.isChecking) return null;
    final checked = updates.lastChecked;
    if (checked == null) return 'Checks once a day';
    return 'Checked ${_relativeDay(checked)}';
  }

  /// Deliberately coarse. The exact minute of a background check is noise,
  /// and a stale clock reading "3 minutes ago" invites more doubt than trust.
  static String _relativeDay(DateTime checked) {
    final days = DateTime.now().difference(checked).inDays;
    return switch (days) {
      <= 0 => 'today',
      1 => 'yesterday',
      _ => '$days days ago',
    };
  }

  Future<void> _openLink(BuildContext context, String raw) async {
    final url = Uri.tryParse(raw);
    if (url == null || raw.isEmpty) return;
    var opened = false;
    try {
      opened = await launchUrl(url, mode: LaunchMode.externalApplication);
    } catch (_) {
      opened = false;
    }
    if (opened || !context.mounted) return;
    Toast.show(
      context,
      'Could not open ${url.host}',
      icon: KapyIcons.errorOutlined,
      isError: true,
    );
  }

  /// The row reports a download and a restart itself, so only the check —
  /// the one action whose whole result is a verdict — gets a toast.
  Future<void> _runAction(BuildContext context) async {
    if (updates.staged != null) {
      await updates.installAndRestart();
      return;
    }
    if (updates.available case final available?) {
      if (AppPlatform.isLinux &&
          (!AppPlatform.hasAutoUpdate || updates.hasNoPackage)) {
        await _openLink(context, available.downloadPage);
        return;
      }
      await updates.download();
      return;
    }
    final progress = Toast.showProgress(context, 'Checking for updates…');
    final succeeded = await updates.check();
    if (!context.mounted) {
      progress.dismiss();
      return;
    }
    if (!succeeded) {
      progress.error('Could not check for updates');
      return;
    }
    progress.success(
      updates.hasUpdate ? 'Update available' : 'Kapy Notes is up to date',
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: updates,
    builder: (context, _) {
      final available = updates.available;
      final ready = updates.staged != null;
      final line = _subtitle();
      // While something is happening the row says so and offers nothing: a
      // button for the very thing under way would only be pressed twice.
      final working =
          updates.isInstalling ||
          updates.isDownloading ||
          (updates.isChecking && !ready && available == null);
      final label = ready
          ? 'Update and restart'
          : available != null
          ? 'Download'
          : 'Check';
      return SettingsRow(
        title: _title(),
        wide: true,
        attention: _updateWaitsForYou(updates),
        // Beside the words the status takes at most 220; under them, where
        // the row bounds it, whatever the button leaves.
        trailing: LayoutBuilder(
          builder: (context, constraints) {
            final status = line == null
                ? null
                : Text(
                    line,
                    key: const ValueKey('update-status'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: chromeStyle(
                      size: SettingsMetrics.subtitleSize,
                      line: SettingsMetrics.subtitleLine,
                      weight: AppWeight.regular,
                      color: context.palette.textTertiary,
                      tabular: true,
                    ),
                  );
            return Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (status != null) ...[
                  if (constraints.hasBoundedWidth)
                    Flexible(child: status)
                  else
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 220),
                      child: status,
                    ),
                  const SizedBox(width: 10),
                ],
                if (!working)
                  SettingsRowButton(
                    key: const ValueKey('update-action'),
                    label: label,
                    prominent: ready || available != null,
                    onPressed: () => unawaited(_runAction(context)),
                  ),
              ],
            );
          },
        ),
      );
    },
  );
}

/// About's header on a desktop: the version the checker reads, and whether
/// it is the latest.
class _AboutHeader extends StatelessWidget {
  const _AboutHeader({super.key, required this.updates});

  final UpdateChecker updates;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: updates,
    builder: (context, _) {
      final version = updates.currentVersion;
      final upToDate = updates.lastChecked != null && !updates.hasUpdate;
      return _AboutTitle(
        line: [
          if (version.isEmpty)
            'Reading the installed version'
          else
            _versionLine(version, updates.currentBuild),
          if (upToDate) 'Up to date',
        ].join(' · '),
      );
    },
  );
}

String _versionLine(String version, String build) =>
    'Version $version${build.isEmpty ? '' : ' ($build)'}';

/// The app's icon and name over [line], which says what version is running.
class _AboutTitle extends StatelessWidget {
  const _AboutTitle({super.key, required this.line});

  final String line;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        children: [
          const AppLogo(size: AppLogo.aboutSize, excludeFromSemantics: true),
          const SizedBox(height: 14),
          Text(
            'Kapy Notes',
            style: chromeStyle(
              size: 18,
              line: 24,
              weight: AppWeight.semibold,
              color: palette.textPrimary,
            ),
          ),
          if (line.isNotEmpty) ...[
            const SizedBox(height: 2),
            Text(
              line,
              textAlign: TextAlign.center,
              style: chromeStyle(
                size: 12,
                line: 16,
                weight: AppWeight.regular,
                color: palette.textTertiary,
                tabular: true,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// What the ready version brings, or what the running one brought: its
/// summary and changes, then Earlier versions and the changelog online.
class _ReleaseNotes extends StatefulWidget {
  const _ReleaseNotes({
    super.key,
    required this.updates,
    required this.onEarlier,
  });

  final UpdateChecker updates;
  final VoidCallback onEarlier;

  @override
  State<_ReleaseNotes> createState() => _ReleaseNotesState();
}

class _ReleaseNotesState extends State<_ReleaseNotes> {
  late final Listenable _listenable = Listenable.merge([
    widget.updates,
    widget.updates.history,
  ]);
  String? _requested;

  @override
  void initState() {
    super.initState();
    widget.updates.addListener(_load);
    _load();
  }

  /// Asks for the release on show: the ready one by its version, or the
  /// whole history, whose newest entry is the running build's.
  void _load() {
    final version = widget.updates.available?.version ?? '';
    if (_requested == version) return;
    _requested = version;
    final history = widget.updates.history;
    unawaited(
      version.isEmpty ? history.load() : history.loadForVersion(version),
    );
  }

  @override
  void dispose() {
    widget.updates.removeListener(_load);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _listenable,
    builder: (context, _) {
      final palette = context.palette;
      final updates = widget.updates;
      final history = updates.history;
      final pending = updates.available?.version;
      final wanted = pending ?? updates.currentVersion;
      final release =
          history.releases.where((r) => r.version == wanted).firstOrNull ??
          (pending == null ? history.releases.firstOrNull : null);
      final changes = release == null
          ? const <String>[]
          : pending != null
          ? release.updateHighlights
          : release.changes;
      final body = chromeStyle(
        size: SettingsMetrics.titleSize,
        line: SettingsMetrics.titleLine + 1,
        weight: AppWeight.regular,
        color: palette.textSecondary,
      );
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SettingsLabel(
            release == null
                ? (pending != null ? "What's new" : 'Release notes')
                : pending != null
                ? "What's new in ${release.version}"
                : 'Release notes · ${release.version}',
          ),
          SettingsGroup(
            children: [
              if (release == null)
                _ChangelogStatusRow(history: history)
              else
                Padding(
                  key: ValueKey('release-notes-${release.version}'),
                  padding: EdgeInsets.fromLTRB(
                    SettingsMetrics.inset,
                    12,
                    SettingsMetrics.inset,
                    10,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (release.summary.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Text(
                            release.summary,
                            style: body.copyWith(color: palette.textPrimary),
                          ),
                        ),
                      for (final change in changes)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 4),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              SizedBox(
                                width: 12,
                                child: Text('•', style: body),
                              ),
                              Expanded(child: Text(change, style: body)),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              SettingsRow(
                key: const ValueKey('earlier-versions'),
                title: 'Earlier versions',
                onTap: widget.onEarlier,
                trailing: KapyIcon(
                  KapyIcons.chevronRightRounded,
                  size: SettingsMetrics.chevronSize,
                  color: palette.textTertiary,
                ),
              ),
              const _ChangelogLinkRow(),
            ],
          ),
        ],
      );
    },
  );
}

/// Every release, newest first, each opening to the notes it shipped with.
///
/// Read from the site rather than built in: see [ReleaseHistory].
class _ChangelogGroup extends StatefulWidget {
  const _ChangelogGroup({
    required this.history,
    required this.listenable,
    required this.installed,
  });

  final ReleaseHistory history;

  /// What tells the list the running version has been read.
  final Listenable listenable;
  final ValueGetter<String> installed;

  @override
  State<_ChangelogGroup> createState() => _ChangelogGroupState();
}

class _ChangelogGroupState extends State<_ChangelogGroup> {
  /// Both, because the list marks the running build: the version comes from
  /// the checker and the releases from its history.
  late final Listenable _listenable = Listenable.merge([
    widget.listenable,
    widget.history,
  ]);

  /// The versions whose notes are open.
  final Set<String> _open = {};

  @override
  void initState() {
    super.initState();
    unawaited(widget.history.load());
  }

  void _toggle(ReleaseNote release) => setState(() {
    if (!_open.remove(release.version)) _open.add(release.version);
  });

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _listenable,
    builder: (context, _) {
      final history = widget.history;
      return SettingsGroup(
        children: [
          if (history.releases.isEmpty)
            _ChangelogStatusRow(history: history)
          else
            for (final release in history.releases)
              _ReleaseRow(
                release: release,
                installed: release.version == widget.installed(),
                compact: false,
                open: _open.contains(release.version),
                onToggle: () => _toggle(release),
              ),
          const _ChangelogLinkRow(),
        ],
      );
    },
  );
}

/// What the pane says while it has no releases to show: that it is reading
/// them, or that it could not.
class _ChangelogStatusRow extends StatelessWidget {
  const _ChangelogStatusRow({required this.history});

  final ReleaseHistory history;

  @override
  Widget build(BuildContext context) => SettingsRow(
    title: history.hasFailed
        ? 'Could not read the changelog'
        : 'Reading the release notes',
    subtitle: history.hasFailed
        ? 'Could not reach kapynotes.com'
        : 'Updated daily from kapynotes.com',
    trailing: history.isLoading
        ? null
        : SettingsRowButton(
            key: const ValueKey('changelog-retry'),
            label: 'Try again',
            onPressed: () => unawaited(history.refresh()),
          ),
  );
}

/// One release: its version and the day it published, over the notes it
/// shipped with once the row is opened.
class _ReleaseRow extends StatelessWidget {
  const _ReleaseRow({
    required this.release,
    required this.installed,
    required this.compact,
    required this.open,
    required this.onToggle,
  });

  final ReleaseNote release;

  /// Whether this is the build that is running, which is the one thing this
  /// list can say that the website's copy of it cannot.
  final bool installed;

  /// Update prompts use the concise highlights. Browsing history keeps every
  /// detail, so shortening the prompt never removes the full release notes.
  final bool compact;

  final bool open;
  final VoidCallback onToggle;

  /// A change's bullet and the space after it, which is also how far the
  /// lead sentence is set in, so the two start on one edge.
  static const double _bulletWidth = 12;

  /// The day, as the rest of the app writes one. Borrowed from the note list
  /// rather than counting out a ninth table of month names; a date the
  /// changelog wrote in some other shape is simply left out.
  static String? _day(String date) {
    final parsed = DateTime.tryParse(date);
    return parsed == null ? null : SidebarTimestamp.formatDay(parsed.toLocal());
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final changes = compact ? release.updateHighlights : release.changes;
    final body = TextStyle(
      fontSize: SettingsMetrics.subtitleSize,
      height: 1.45,
      color: palette.textSecondary,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          button: true,
          expanded: open,
          child: InkWell(
            key: ValueKey('release-${release.version}'),
            onTap: onToggle,
            child: Container(
              constraints: BoxConstraints(
                minHeight: SettingsMetrics.describedRowHeight,
              ),
              padding: EdgeInsets.symmetric(horizontal: SettingsMetrics.inset),
              child: Row(
                children: [
                  SizedBox(
                    width: SettingsMetrics.chevronSize,
                    child: AnimatedRotation(
                      duration: const Duration(milliseconds: 140),
                      curve: Curves.easeOutCubic,
                      turns: open ? 0.25 : 0,
                      child: KapyIcon(
                        KapyIcons.chevronRightRounded,
                        size: SettingsMetrics.chevronSize,
                        color: palette.textTertiary,
                      ),
                    ),
                  ),
                  SizedBox(width: SettingsMetrics.gap),
                  Expanded(
                    child: SettingsRowCopy(
                      title: release.version,
                      subtitle: [
                        ?_day(release.date),
                        if (installed) 'Installed',
                      ].join(' · '),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        if (open)
          Padding(
            padding: EdgeInsets.only(
              left: SettingsMetrics.chevronSize + SettingsMetrics.gap,
              right: SettingsMetrics.inset,
              bottom: 12,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // The lead starts with the version above it and the words of
                // each change, so the bullets hang to their left.
                if (release.summary.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(
                      left: _bulletWidth,
                      bottom: 8,
                    ),
                    child: Text(
                      release.summary,
                      style: body.copyWith(color: palette.textPrimary),
                    ),
                  ),
                for (final change in changes)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(
                          width: _bulletWidth,
                          child: Text('•', style: body),
                        ),
                        Expanded(child: Text(change, style: body)),
                      ],
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}

/// About & updates on a phone: the version it runs and what that brought,
/// or, once the App Store or Google Play itself offers a newer one, that
/// version, what it brings and the way to the store. Only the store's own
/// answer says there is one: see [StoreUpdates].
class _StoreAboutPane extends StatefulWidget {
  const _StoreAboutPane({required this.updates, required this.onEarlier});

  final StoreUpdates updates;
  final VoidCallback onEarlier;

  @override
  State<_StoreAboutPane> createState() => _StoreAboutPaneState();
}

class _StoreAboutPaneState extends State<_StoreAboutPane> {
  late final Listenable _listenable = Listenable.merge([
    widget.updates,
    widget.updates.history,
  ]);

  /// The release the changelog was last read for, so that a store answer
  /// arriving while this is open reads the entry it names.
  String? _readFor;

  /// Whether the update was new when it came on screen. Seeing it clears
  /// the list's dot at once, and its card keeps the dot while it's open, so
  /// the person still sees which row the dot was for.
  bool _arrivedUnseen = false;

  @override
  void initState() {
    super.initState();
    widget.updates.addListener(_changed);
    _changed();
  }

  @override
  void dispose() {
    widget.updates.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    final updates = widget.updates;
    final name = updates.update?.name ?? '';
    if (name != _readFor) {
      _readFor = name;
      unawaited(updates.loadNotes());
    }
    // An update on screen has been seen. After the frame, because the list
    // under this page rebuilds to drop its mark.
    if (updates.updateUnseen) {
      _arrivedUnseen = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.updates.markSeen();
      });
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _listenable,
    builder: (context, _) {
      final palette = context.palette;
      final updates = widget.updates;
      final offer = updates.update;
      final version = updates.installedVersion;
      final Widget? card;
      if (offer != null) {
        final note = updates.noteFor(offer);
        final named = note?.version ?? offer.version;
        card = _StoreReleaseCard(
          key: const ValueKey('changelog'),
          title: named.isEmpty
              ? 'A new version is out'
              : 'Version $named is out',
          day: note?.date ?? offer.released,
          attention: _arrivedUnseen,
          note: note,
          storeNotes: offer.notes,
          // Its words wrap rather than overflow at the largest text sizes.
          action: TextButton(
            key: const ValueKey('store-update-open'),
            onPressed: () => unawaited(actOnStoreUpdate(context, updates)),
            style: TextButton.styleFrom(
              minimumSize: const Size.fromHeight(44),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              backgroundColor: palette.accentFill,
              foregroundColor: palette.onAccent,
              shape: const StadiumBorder(),
            ),
            child: Text(
              updates.downloaded
                  ? 'Restart to update'
                  : AppPlatform.isIOS
                  ? 'Update on the App Store'
                  : 'Update on Google Play',
              textAlign: TextAlign.center,
              style: chromeStyle(
                size: 15,
                line: 20,
                weight: AppWeight.semibold,
                color: palette.onAccent,
              ),
            ),
          ),
        );
      } else if (version.isNotEmpty) {
        // The store's notes stand in for the changelog's only for the version
        // it sells, which is this one when it has nothing newer.
        final latest = updates.latest;
        final sold = latest?.version == version ? latest : null;
        final installed = updates.installedNote;
        card = _StoreReleaseCard(
          key: const ValueKey('changelog'),
          title: "What's new in $version",
          day: installed?.date ?? sold?.released ?? '',
          latest: updates.isLatest,
          note: installed,
          storeNotes: sold?.notes ?? '',
        );
      } else {
        card = null;
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _AboutTitle(
            key: const ValueKey('app-version'),
            line: version.isEmpty
                ? ''
                : _versionLine(version, updates.installedBuild),
          ),
          SizedBox(height: SettingsMetrics.groupGap),
          if (card != null) ...[
            card,
            SizedBox(height: SettingsMetrics.groupGap),
          ],
          SettingsGroup(
            children: [
              SettingsRow(
                key: const ValueKey('earlier-versions'),
                title: 'Earlier versions',
                onTap: widget.onEarlier,
                trailing: KapyIcon(
                  KapyIcons.chevronRightRounded,
                  size: SettingsMetrics.chevronSize,
                  color: palette.textTertiary,
                ),
              ),
              const _ChangelogLinkRow(),
            ],
          ),
        ],
      );
    },
  );
}

/// One release on a phone's About: its version and day, what it brought,
/// and [action] under it all.
class _StoreReleaseCard extends StatelessWidget {
  const _StoreReleaseCard({
    super.key,
    required this.title,
    required this.day,
    this.attention = false,
    this.latest = false,
    this.note,
    this.storeNotes = '',
    this.action,
  });

  final String title;
  final String day;

  /// Whether this is the row About's dot in the list points to.
  final bool attention;

  /// Whether the store has nothing newer, which the day's line then says.
  final bool latest;

  /// The changelog's entry for the release, once it has one.
  final ReleaseNote? note;

  /// What the store said the release brought, for when [note] is missing.
  final String storeNotes;

  final Widget? action;

  /// A line that only names the release, as the App Store's notes open, says
  /// nothing the title above them does not.
  static final _heading = RegExp(
    r'^Kapy Notes v?\d+(\.\d+)*$',
    caseSensitive: false,
  );
  static final _marker = RegExp(r'^[-•*]\s*');

  static List<String> _storeLines(String notes) => [
    for (final line in notes.split('\n'))
      if (line.trim() case final text
          when text.isNotEmpty && !_heading.hasMatch(text))
        text.replaceFirst(_marker, ''),
  ];

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final lines = note?.updateHighlights ?? _storeLines(storeNotes);
    final released = _ReleaseRow._day(day);
    final subtitle = [
      if (released != null) 'Released $released',
      if (latest) 'You have the latest version',
    ].join(' · ');
    final body = chromeStyle(
      size: SettingsMetrics.subtitleSize,
      line: SettingsMetrics.subtitleLine,
      weight: AppWeight.regular,
      color: palette.textSecondary,
    );
    final action = this.action;
    return SettingsGroup(
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(
            SettingsMetrics.inset,
            12,
            SettingsMetrics.inset,
            14,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Flexible(
                    child: Text(
                      title,
                      style: chromeStyle(
                        size: SettingsMetrics.titleSize,
                        line: SettingsMetrics.titleLine,
                        weight: AppWeight.semibold,
                        color: palette.textPrimary,
                      ),
                    ),
                  ),
                  if (attention) ...[
                    const SizedBox(width: 7),
                    const SettingsAttentionDot(),
                  ],
                ],
              ),
              if (subtitle.isNotEmpty)
                Text(
                  subtitle,
                  style: body.copyWith(color: palette.textTertiary),
                ),
              if (lines.isNotEmpty) const SizedBox(height: 10),
              for (final line in lines)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(width: 12, child: Text('•', style: body)),
                      Expanded(child: Text(line, style: body)),
                    ],
                  ),
                ),
              if (action != null) ...[const SizedBox(height: 10), action],
            ],
          ),
        ),
      ],
    );
  }
}

/// Opens the changelog page itself.
class _ChangelogLinkRow extends StatelessWidget {
  const _ChangelogLinkRow();

  @override
  Widget build(BuildContext context) => Semantics(
    link: true,
    child: SettingsRow(
      key: const ValueKey('changelog-page'),
      title: 'Changelog on kapynotes.com',
      onTap: () => unawaited(_openChangelogPage(context)),
      trailing: KapyIcon(
        KapyIcons.openExternalRounded,
        size: SettingsMetrics.chevronSize,
        color: context.palette.textTertiary,
      ),
    ),
  );
}

final Uri _changelogPage = Uri.parse('https://kapynotes.com/changelog');

/// Opens the changelog on kapynotes.com.
Future<void> _openChangelogPage(BuildContext context) async {
  var opened = false;
  try {
    opened = await launchUrl(
      _changelogPage,
      mode: LaunchMode.externalApplication,
    );
  } catch (_) {
    opened = false;
  }
  if (opened || !context.mounted) return;
  Toast.show(
    context,
    'Could not open ${_changelogPage.host}',
    icon: KapyIcons.errorOutlined,
    isError: true,
  );
}
