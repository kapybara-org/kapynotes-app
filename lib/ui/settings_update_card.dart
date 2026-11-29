import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/platform.dart';
import '../core/theme.dart';
import '../core/toast.dart';
import '../data/layout_prefs.dart';
import '../data/update_checker.dart';
import 'compact_icon_button.dart';
import 'control_surface.dart';

final Uri _changelogPage = Uri.parse('https://kapynotes.com/changelog');

/// Opens the changelog page itself.
Future<void> openChangelogPage(BuildContext context) async {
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

/// Closes the "What's new" notice without opening it.
class _HideWhatsNewButton extends StatelessWidget {
  const _HideWhatsNewButton({required this.onPressed});

  final VoidCallback onPressed;

  static const String label = "Hide what's new";

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return CompactIconButton(
      key: const ValueKey('settings-whats-new-hide'),
      icon: KapyIcon(
        KapyIcons.closeRounded,
        size: AppPlatform.hasPointer ? 14 : 16,
        color: palette.textTertiary,
      ),
      tooltip: label,
      semanticLabel: label,
      foregroundColor: palette.textTertiary,
      onPressed: onPressed,
    );
  }
}

/// The one card at the foot of the Settings rail.
///
/// When an update is downloaded and checked it says so and restarts into it.
/// Otherwise it says what the running version brought, in the first few lines
/// of its changelog entry, and links to the rest. Phones update through their
/// store, so there it only ever says what is new.
class SettingsUpdateCard extends StatefulWidget {
  const SettingsUpdateCard({
    super.key,
    required this.updates,
    required this.layoutPrefs,
    this.maxHeight = double.infinity,
  });

  final UpdateChecker updates;
  final LayoutPrefs layoutPrefs;

  /// The room the rail has left for it once every category is in view.
  final double maxHeight;

  @override
  State<SettingsUpdateCard> createState() => _SettingsUpdateCardState();
}

class _SettingsUpdateCardState extends State<SettingsUpdateCard> {
  /// How many of the entry's highlights the card shows at most, each one
  /// whole: enough to say what changed while the rail stays a rail. The
  /// changelog link has the rest.
  static const int _lines = 2;

  late final Listenable _listenable = Listenable.merge([
    widget.updates,
    widget.updates.history,
    widget.layoutPrefs,
  ]);

  @override
  void initState() {
    super.initState();
    _listenable.addListener(_changed);
    // After the first build: the changelog pane below starts the same load
    // while it builds, and its notification must not land mid-build here.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(widget.updates.history.load().then((_) => _changed()));
    });
  }

  @override
  void dispose() {
    _listenable.removeListener(_changed);
    super.dispose();
  }

  /// Notified while another widget is building, which a rebuild cannot wait
  /// out, so it waits for the frame to end instead.
  void _changed() {
    if (!mounted) return;
    if (SchedulerBinding.instance.schedulerPhase !=
        SchedulerPhase.persistentCallbacks) {
      setState(() {});
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() {});
    });
  }

  /// The card's padding. The close button's own box fills the top right
  /// corner, so its cross lines up with the words' right edge, [_textEnd] in
  /// from the padding, and the words line up with the rail's icons.
  static const EdgeInsets _padding = EdgeInsets.fromLTRB(8, 6, 4, 10);
  static const double _textEnd = 4;
  static const double _lineHeight = 16;

  @override
  Widget build(BuildContext context) {
    final updates = widget.updates;
    final staged = AppPlatform.isMobile ? null : updates.staged;
    final version = updates.currentVersion;
    if (staged == null &&
        (version.isEmpty || !widget.layoutPrefs.showWhatsNew(version))) {
      return const SizedBox.shrink();
    }
    return LayoutBuilder(
      builder: (context, constraints) => _fitted(
        context,
        constraints.maxWidth - _padding.horizontal - _textEnd,
      ),
    );
  }

  /// How big [text] sets in [style] across [width]: a line that wraps in a
  /// narrow rail counts at its real height, not as one line.
  static Size _textSize(
    BuildContext context,
    String text,
    TextStyle style,
    double width,
  ) {
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: DefaultTextStyle.of(context).style.merge(style),
      ),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    )..layout(maxWidth: math.max(0, width));
    final size = painter.size;
    painter.dispose();
    return size;
  }

  /// The card for [inner], the width its words have.
  Widget _fitted(BuildContext context, double inner) {
    final updates = widget.updates;
    final palette = context.palette;
    final staged = AppPlatform.isMobile ? null : updates.staged;
    final version = updates.currentVersion;

    final title = chromeStyle(
      size: 13,
      line: 18,
      weight: AppWeight.regular,
      color: palette.textPrimary,
    );
    final body = chromeStyle(
      size: 12,
      line: _lineHeight,
      weight: AppWeight.regular,
      color: palette.textDescription,
    );
    Widget card(Widget child, {EdgeInsets padding = _padding}) =>
        KapyControlSurface(
          key: const ValueKey('settings-update-card'),
          radius: AppRadii.group,
          padding: padding,
          color: palette.cardBackground,
          borderColor: Colors.transparent,
          child: child,
        );
    final room = widget.maxHeight;

    if (staged != null) {
      final error = updates.downloadError;
      final heading = _textSize(
        context,
        'Restart to update to ${staged.version}',
        title,
        inner,
      ).height;
      final fullHeight =
          _padding.vertical +
          3 +
          heading +
          (error == null ? 0 : 4 + 2 * _lineHeight) +
          10 +
          30;
      final compact = fullHeight > room;
      if (compact && 38 > room) return const SizedBox.shrink();
      final restart = TextButton(
        key: const ValueKey('settings-update-restart'),
        onPressed: updates.isInstalling
            ? null
            : () => unawaited(updates.installAndRestart()),
        style: TextButton.styleFrom(
          minimumSize: const Size(0, 30),
          backgroundColor: palette.selectedBackground,
          foregroundColor: palette.textPrimary,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadii.control),
          ),
        ),
        child: Text(
          updates.isInstalling
              ? 'Restarting…'
              : compact
              ? 'Restart to update to ${staged.version}'
              : 'Restart',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: chromeStyle(
            size: 12,
            line: _lineHeight,
            weight: AppWeight.regular,
            color: palette.textPrimary,
          ),
        ),
      );
      if (compact) return card(restart, padding: const EdgeInsets.all(4));
      return card(
        Padding(
          padding: const EdgeInsets.only(top: 3, right: _textEnd),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Restart to update to ${staged.version}', style: title),
              if (error != null) ...[
                const SizedBox(height: 4),
                Text(
                  error,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: body,
                ),
              ],
              const SizedBox(height: 10),
              restart,
            ],
          ),
        ),
      );
    }

    // "What's new" and the version share a line while they fit beside the
    // close button, and the version drops under it rather than either being
    // cut when they do not.
    final number = chromeStyle(
      size: 12,
      line: 18,
      weight: AppWeight.regular,
      color: palette.textTertiary,
      tabular: true,
    );
    final closeExtent = AppControlMetrics.iconButtonExtent;
    final headingWidth = inner + _textEnd - closeExtent;
    final whatsNew = _textSize(context, "What's new", title, headingWidth);
    final versionSize = _textSize(context, version, number, headingWidth);
    final oneLine = whatsNew.width + 6 + versionSize.width <= headingWidth;
    final heading = math.max(
      closeExtent,
      oneLine
          ? math.max(whatsNew.height, versionSize.height)
          : whatsNew.height + versionSize.height,
    );

    // Each line whole or not at all: as many of the release's highlights as
    // the rail has room for, never one cut off partway.
    final notes = <String>[];
    var height =
        _padding.vertical +
        heading +
        8 +
        _textSize(context, 'Full changelog', body, double.infinity).height;
    if (height > room) return const SizedBox.shrink();
    for (final line in [
      for (final release in updates.history.releases)
        if (release.version == version) ...release.updateHighlights,
    ].take(_lines)) {
      final next = height + 6 + _textSize(context, line, body, inner).height;
      if (next > room) break;
      height = next;
      notes.add(line);
    }
    return card(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Semantics(
                  label: "What's new in $version",
                  excludeSemantics: true,
                  child: Wrap(
                    spacing: 6,
                    children: [
                      Text("What's new", style: title),
                      Text(version, style: number),
                    ],
                  ),
                ),
              ),
              _HideWhatsNewButton(
                onPressed: () => widget.layoutPrefs.dismissWhatsNew(version),
              ),
            ],
          ),
          for (final line in notes) ...[
            const SizedBox(height: 6),
            Padding(
              padding: const EdgeInsets.only(right: _textEnd),
              child: Text(line, style: body),
            ),
          ],
          const SizedBox(height: 8),
          InkWell(
            key: const ValueKey('settings-update-changelog'),
            onTap: () => unawaited(openChangelogPage(context)),
            borderRadius: BorderRadius.circular(6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    'Full changelog',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: body.copyWith(
                      color: Theme.of(context).colorScheme.primary,
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                KapyIcon(
                  KapyIcons.openExternalRounded,
                  size: 12,
                  color: palette.textTertiary,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
