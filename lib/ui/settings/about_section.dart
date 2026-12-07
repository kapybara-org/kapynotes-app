part of '../settings_dialog.dart';

/// About's page one level in: every release.
const _earlierPage = 'earlier';

extension _AboutSection on _SettingsDialogState {
  List<Widget> _aboutPane() {
    final updates = widget.updates;
    if (updates == null) {
      return [_StoreAboutPane(updates: widget.storeUpdates!)];
    }
    return [
      _AboutHeader(key: const ValueKey('app-version'), updates: updates),
      SizedBox(height: SettingsMetrics.groupGap),
      ..._fromGroups(_aboutGroups()),
      SizedBox(height: SettingsMetrics.groupGap),
      _ReleaseNotes(
        key: const ValueKey('changelog'),
        updates: updates,
        onEarlier: () => _openSubpage(_earlierPage),
      ),
    ];
  }

  /// Every release, one level into About.
  ({String title, List<Widget> children})? _aboutSubpage(String page) {
    final updates = widget.updates;
    if (page != _earlierPage || updates == null) return null;
    return (
      title: 'Earlier versions',
      children: [_ChangelogGroup(updates: updates)],
    );
  }

  List<_Group> _aboutGroups() {
    final updates = widget.updates;
    if (updates == null) return const [];
    return [
      _Group(null, [
        if (!AppPlatform.isFlatpak)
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

  /// When the update actually happens, which is not the same on the two
  /// platforms: Sparkle installs a downloaded release whenever the app quits,
  /// and the Windows installer only runs when asked.
  static String _updatesNote(UpdateChecker updates) {
    if (AppPlatform.isFlatpak) {
      return 'Flatpak keeps Kapy Notes up to date, through your software '
          'center or flatpak update.';
    }
    if (AppPlatform.isLinux) {
      return 'Checks for updates daily. Download opens the new version in '
          'your browser, to install the same way as this one.';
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

/// The only place the update state is spelled out: what the daily check
/// found, how far the download has got, and the button for whatever is next
/// — a check, a download, or the restart that installs it.
class _UpdateRow extends StatelessWidget {
  const _UpdateRow({required this.updates});

  final UpdateChecker updates;

  /// A check that has never reached the manifest may not claim anything, so
  /// the untouched state offers the check instead of asserting a verdict.
  String _title() {
    final staged = updates.staged;
    if (staged != null) return 'Version ${staged.version} is ready';
    final available = updates.available;
    if (available != null) {
      return updates.isDownloading
          ? 'Downloading version ${available.version}'
          : 'Version ${available.version} available';
    }
    if (updates.isChecking) return 'Checking for updates';
    return updates.lastChecked == null ? 'Check for updates' : 'Up to date';
  }

  String _subtitle() {
    if (updates.isInstalling) return 'Restarting…';
    final current = updates.currentVersion;
    final installed = current.isEmpty ? '' : ' · Current $current';
    // The version row above already names the build that is running, and the
    // button beside this one is long enough to squeeze it out.
    if (updates.staged != null) {
      return updates.downloadError ?? 'Ready to install';
    }
    if (updates.available != null) {
      if (updates.isDownloading) {
        final progress = updates.downloadProgress;
        return progress == null
            ? 'In the background$installed'
            : '${(progress * 100).floor()}%$installed';
      }
      final error = updates.downloadError;
      if (error != null) return error;
      return current.isEmpty ? 'Not downloaded yet' : 'Current $current';
    }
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
      if (AppPlatform.isLinux) {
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
      final busy =
          updates.isChecking || updates.isDownloading || updates.isInstalling;
      final label = ready
          ? 'Update and restart'
          : available != null
          ? 'Download'
          : 'Check';
      final line = ready && updates.downloadError == null ? null : _subtitle();
      return SettingsRow(
        title: _title(),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (line != null) ...[
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 220),
                child: Text(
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
                ),
              ),
              const SizedBox(width: 10),
            ],
            SettingsRowButton(
              key: const ValueKey('update-action'),
              label: label,
              prominent: ready || available != null,
              onPressed: busy ? null : () => unawaited(_runAction(context)),
            ),
          ],
        ),
      );
    },
  );
}

/// About's header: the app's icon and name, and the version that is running.
class _AboutHeader extends StatelessWidget {
  const _AboutHeader({super.key, required this.updates});

  final UpdateChecker updates;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return ListenableBuilder(
      listenable: updates,
      builder: (context, _) {
        final version = updates.currentVersion;
        final build = updates.currentBuild;
        final upToDate = updates.lastChecked != null && !updates.hasUpdate;
        final line = [
          if (version.isEmpty)
            'Reading the installed version'
          else
            'Version $version${build.isEmpty ? '' : ' ($build)'}',
          if (upToDate) 'Up to date',
        ].join(' · ');
        return Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Column(
            children: [
              const AppLogo(size: 56, excludeFromSemantics: true),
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
              const SizedBox(height: 2),
              Text(
                line,
                style: chromeStyle(
                  size: 12,
                  line: 16,
                  weight: AppWeight.regular,
                  color: palette.textTertiary,
                  tabular: true,
                ),
              ),
            ],
          ),
        );
      },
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
                trailing: SettingsGlyphIcon(
                  SettingsGlyph.drill,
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
  const _ChangelogGroup({required this.updates});

  final UpdateChecker updates;

  @override
  State<_ChangelogGroup> createState() => _ChangelogGroupState();
}

class _ChangelogGroupState extends State<_ChangelogGroup> {
  /// Both, because the list marks the running build: the version comes from
  /// the checker and the releases from its history.
  late final Listenable _listenable = Listenable.merge([
    widget.updates,
    widget.updates.history,
  ]);

  /// The versions whose notes are open.
  final Set<String> _open = {};

  @override
  void initState() {
    super.initState();
    unawaited(widget.updates.history.load());
  }

  void _toggle(ReleaseNote release) => setState(() {
    if (!_open.remove(release.version)) _open.add(release.version);
  });

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _listenable,
    builder: (context, _) {
      final history = widget.updates.history;
      return SettingsGroup(
        children: [
          if (history.releases.isEmpty)
            _ChangelogStatusRow(history: history)
          else
            for (final release in history.releases)
              _ReleaseRow(
                release: release,
                installed: release.version == widget.updates.currentVersion,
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
                      subtitle: _day(release.date),
                    ),
                  ),
                  if (installed) ...[
                    const SizedBox(width: 10),
                    Text(
                      'Installed',
                      style: TextStyle(
                        fontSize: SettingsMetrics.subtitleSize,
                        color: palette.textTertiary,
                      ),
                    ),
                  ],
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
  const _StoreAboutPane({required this.updates});

  final StoreUpdates updates;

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
  bool _installedOpen = false;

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
      final installed = updates.installedNote;
      final Widget? card;
      if (offer != null) {
        final note = updates.noteFor(offer);
        final named = note?.version ?? offer.version;
        card = _StoreReleaseCard(
          key: const ValueKey('changelog'),
          title: named.isEmpty
              ? 'A new version is out'
              : 'Version $named is out',
          subtitle: _ReleaseRow._day(note?.date ?? offer.released),
          note: note,
          storeNotes: offer.notes,
          // Its words wrap rather than overflow at the largest text sizes,
          // where a tonal button's single line would not fit.
          action: TextButton(
            key: const ValueKey('store-update-open'),
            onPressed: () => unawaited(actOnStoreUpdate(context, updates)),
            style: TextButton.styleFrom(
              minimumSize: const Size.fromHeight(44),
              backgroundColor: palette.tonalBackground,
              foregroundColor: palette.accentText,
              textStyle: chromeStyle(
                size: 15,
                line: 20,
                weight: AppWeight.regular,
                color: palette.accentText,
              ),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppRadii.control),
              ),
            ),
            child: Text(
              updates.downloaded
                  ? 'Restart to update'
                  : AppPlatform.isIOS
                  ? 'Update on the App Store'
                  : 'Update on Google Play',
              textAlign: TextAlign.center,
            ),
          ),
        );
      } else if (version.isNotEmpty) {
        // The store's notes stand in for the changelog's only for the version
        // it sells, which is this one when it has nothing newer.
        final latest = updates.latest;
        final sold = latest?.version == version ? latest : null;
        final subtitle = [
          ?_ReleaseRow._day(installed?.date ?? sold?.released ?? ''),
          if (updates.isLatest) 'You have the latest version',
        ];
        card = _StoreReleaseCard(
          key: const ValueKey('changelog'),
          title: 'Version $version',
          subtitle: subtitle.isEmpty ? null : subtitle.join(' · '),
          note: installed,
          storeNotes: sold?.notes ?? '',
        );
      } else {
        card = null;
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 4),
          if (card != null) ...[
            card,
            SizedBox(height: SettingsMetrics.groupGap),
          ],
          SettingsGroup(
            children: [
              if (offer != null && installed != null)
                _ReleaseRow(
                  release: installed,
                  installed: true,
                  compact: false,
                  open: _installedOpen,
                  onToggle: () =>
                      setState(() => _installedOpen = !_installedOpen),
                )
              else if (offer != null && version.isNotEmpty)
                SettingsRow(
                  title: version,
                  trailing: Text(
                    'Installed',
                    style: TextStyle(
                      fontSize: SettingsMetrics.subtitleSize,
                      color: palette.textTertiary,
                    ),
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

/// One release on About & updates: its version and day, what it brought,
/// the rest of its changes a tap away, and [action] under it all.
class _StoreReleaseCard extends StatefulWidget {
  const _StoreReleaseCard({
    super.key,
    required this.title,
    this.subtitle,
    this.note,
    this.storeNotes = '',
    this.action,
  });

  final String title;
  final String? subtitle;

  /// The changelog's entry for the release, once it has one.
  final ReleaseNote? note;

  /// What the store said the release brought, for when [note] is missing.
  final String storeNotes;

  final Widget? action;

  @override
  State<_StoreReleaseCard> createState() => _StoreReleaseCardState();
}

class _StoreReleaseCardState extends State<_StoreReleaseCard> {
  bool _allOpen = false;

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
    final note = widget.note;
    final summary = note?.summary ?? '';
    final lines = note?.updateHighlights ?? _storeLines(widget.storeNotes);
    // Highlights stand in for the changes. Without them the lines above are
    // the changes, and there is nothing more to open.
    final rest = note != null && note.highlights.isNotEmpty
        ? note.changes
        : const <String>[];
    final body = TextStyle(
      fontSize: SettingsMetrics.subtitleSize,
      height: 19 / 13,
      color: palette.textSecondary,
    );
    Widget bullets(List<String> lines) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final line in lines)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('•', style: body),
                const SizedBox(width: 7),
                Expanded(child: Text(line, style: body)),
              ],
            ),
          ),
      ],
    );
    final sections = <Widget>[
      Padding(
        padding: EdgeInsets.symmetric(horizontal: SettingsMetrics.inset),
        child: SettingsRowCopy(
          title: widget.title,
          subtitle: widget.subtitle,
          subtitleColor: palette.textTertiary,
        ),
      ),
      if (summary.isNotEmpty || lines.isNotEmpty)
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (summary.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(
                    summary,
                    style: TextStyle(
                      fontSize: 14,
                      height: 20 / 14,
                      color: palette.textPrimary,
                    ),
                  ),
                ),
              bullets(lines),
            ],
          ),
        ),
      if (rest.isNotEmpty)
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              button: true,
              expanded: _allOpen,
              child: InkWell(
                key: const ValueKey('store-release-all-changes'),
                onTap: () => setState(() => _allOpen = !_allOpen),
                child: Container(
                  constraints: const BoxConstraints(minHeight: 48),
                  padding: EdgeInsets.symmetric(
                    horizontal: SettingsMetrics.inset,
                  ),
                  child: Row(
                    children: [
                      const Expanded(
                        child: SettingsRowCopy(title: 'All changes'),
                      ),
                      AnimatedRotation(
                        duration: const Duration(milliseconds: 140),
                        curve: Curves.easeOutCubic,
                        turns: _allOpen ? 0.5 : 0,
                        child: KapyIcon(
                          KapyIcons.chevronDownRounded,
                          size: 14,
                          color: palette.textTertiary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            if (_allOpen)
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 0, 14, 6),
                child: bullets(rest),
              ),
          ],
        ),
    ];
    final action = widget.action;
    if (action != null) {
      sections.last = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          sections.last,
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 2, 14, 14),
            child: action,
          ),
        ],
      );
    }
    return SettingsGroup(children: sections);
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
      trailing: SettingsGlyphIcon(
        SettingsGlyph.external,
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
