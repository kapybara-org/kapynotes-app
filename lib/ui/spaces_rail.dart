import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/rendering.dart'
    show RenderRepaintBoundary, ScrollDirection;
import 'package:material_ui/material_ui.dart';

import '../billing/billing.dart';
import '../core/platform.dart';
import '../core/theme.dart';
import '../core/toast.dart';
import '../core/window_chrome.dart';
import '../data/shortcut_prefs.dart';
import '../data/update_checker.dart';
import '../data/writing_streak.dart';
import '../sync/auth_api.dart';
import '../sync/sync_service.dart';
import 'context_menu.dart';
import 'floating_glass.dart';
import 'focus_ring.dart';
import 'installed_version.dart';
import 'phone_home_header.dart' show PhoneTitleBar;
import 'pro_crown.dart';
import 'profile_avatar.dart';
import 'sidebar.dart' show SidebarSearchField;
import 'window_drag_area.dart';

/// What the notes list beside the spaces rail can show.
enum LibrarySpace {
  notes,
  tasks,
  calendar,
  drawings,
  shared;

  /// The space's name over the list while it shows the space: the rail's
  /// own word for it, except that the person's notes are "My notes".
  String get title => switch (this) {
    LibrarySpace.notes => 'My notes',
    LibrarySpace.tasks => 'Tasks',
    LibrarySpace.calendar => 'Calendar',
    LibrarySpace.drawings => 'Drawings',
    LibrarySpace.shared => 'Shared',
  };
}

/// The column down the window's left edge: the spaces the notes list can
/// show, and at its foot the writing streak, settings and the account.
///
/// It holds what the list used to carry around its notes: the My Notes and
/// Shared with Me tabs, the way into settings, and the streak from the
/// heading over the list. Each still does what it did there. Hidden Notes and
/// the archive are not places of their own: they are the first group of the
/// notes filter.
///
/// On macOS it starts under the traffic lights, keeping their strip clear and
/// letting the window be dragged by it. Windows draws its controls in a title
/// bar of its own, so there the rail starts at the top.
class SpacesRail extends StatelessWidget {
  const SpacesRail({
    super.key,
    required this.space,
    required this.onSelected,
    required this.onSettingsPressed,
    this.invitations,
    this.tasks = false,
    this.calendar = false,
    this.streak,
    this.settingsShortcut,
    this.updates,
    this.onAccountPressed,
    this.user,
    this.billing,
    this.syncStatus,
    this.signedOut,
  });

  /// The space the list is showing.
  final LibrarySpace space;
  final ValueChanged<LibrarySpace> onSelected;
  final VoidCallback onSettingsPressed;

  /// How many invitations are waiting under Shared, counted on its badge.
  ///
  /// Null leaves Shared off the rail. Until an account is unlocked there are
  /// no other people's notes to show, as the tabs this replaces had nothing
  /// for their second half.
  final int? invitations;

  /// Whether Tasks is on the rail: a build with no task index has none. It
  /// carries no count, as D01 draws it; only Shared has a badge.
  final bool tasks;

  /// Whether Calendar is on the rail, after Tasks: on a computer, which
  /// reads calendars.
  final bool calendar;

  /// The run of days something has been written. Left out while there is no
  /// run to show: a zero would be a reproach rather than a record.
  final WritingStreak? streak;

  final ShortcutBinding? settingsShortcut;

  /// Puts a dot on settings while a release waits to be looked at. Null where
  /// an app store owns updates.
  final UpdateChecker? updates;

  /// Opens Account & sync. Null leaves the account off the rail, as a build
  /// with no sync server has no account to show.
  final VoidCallback? onAccountPressed;

  /// Who is signed in, for the avatar. Null while nobody is.
  final AccountUser? user;

  /// The account's plan, for Pro's crown on the face.
  final Billing? billing;

  /// How sync is doing, for the avatar's tooltip and the dot it carries
  /// while sync needs a look. Null while nothing syncs: signed out, or not
  /// unlocked yet.
  final SyncStatus? syncStatus;

  /// What the avatar says while nobody is signed in, or null.
  final String? signedOut;

  static const double width = 76;

  /// The strip macOS draws the traffic lights in. As tall as the bar over the
  /// notes list, so the two read as one title bar across the window.
  static const double titleBarHeight = 52;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final invitations = this.invitations;
    final streak = this.streak;
    final onAccountPressed = this.onAccountPressed;

    Widget destination(
      LibrarySpace destination, {
      required KapyIconData icon,
      required String label,
      String? semanticLabel,
      int badge = 0,
    }) => _RailItem(
      key: ValueKey('rail-${destination.name}'),
      icon: icon,
      label: label,
      selected: destination == space,
      onPressed: () => onSelected(destination),
      semanticLabel: semanticLabel,
      badge: badge,
    );

    return FocusTraversalGroup(
      child: Material(
        type: MaterialType.transparency,
        child: Container(
          width: width + MediaQuery.paddingOf(context).left,
          decoration: BoxDecoration(
            color: palette.railBackground,
            border: Border(
              right: BorderSide(
                color: palette.paneEdge,
                width: AppHairline.of(context),
              ),
            ),
          ),
          child: SafeArea(
            right: false,
            child: Column(
              children: [
                if (WindowChrome.overlaysContent)
                  const WindowDragArea(
                    child: SizedBox(
                      width: double.infinity,
                      height: titleBarHeight,
                    ),
                  ),
                // The spaces scroll rather than overflow in the shortest window,
                // and the room under them drags the window.
                Expanded(
                  child: ScrollConfiguration(
                    behavior: ScrollConfiguration.of(
                      context,
                    ).copyWith(scrollbars: false),
                    child: CustomScrollView(
                      slivers: [
                        SliverToBoxAdapter(
                          child: Column(
                            children: [
                              const SizedBox(height: 8),
                              destination(
                                LibrarySpace.notes,
                                icon: KapyIcons.noteOutlined,
                                label: 'Notes',
                              ),
                              if (tasks) ...[
                                const SizedBox(height: 8),
                                destination(
                                  LibrarySpace.tasks,
                                  icon: KapyIcons.checklistRounded,
                                  label: 'Tasks',
                                ),
                              ],
                              if (calendar) ...[
                                const SizedBox(height: 8),
                                destination(
                                  LibrarySpace.calendar,
                                  icon: KapyIcons.calendarDateOutlined,
                                  label: 'Calendar',
                                ),
                              ],
                              const SizedBox(height: 8),
                              destination(
                                LibrarySpace.drawings,
                                icon: KapyIcons.drawingsOutlined,
                                label: 'Drawings',
                              ),
                              if (invitations != null) ...[
                                const SizedBox(height: 8),
                                destination(
                                  LibrarySpace.shared,
                                  icon: KapyIcons.groupOutlined,
                                  label: 'Shared',
                                  semanticLabel: switch (invitations) {
                                    0 => 'Shared with me',
                                    1 => 'Shared with me, 1 invitation',
                                    _ =>
                                      'Shared with me, $invitations invitations',
                                  },
                                  badge: invitations,
                                ),
                              ],
                            ],
                          ),
                        ),
                        const SliverFillRemaining(
                          hasScrollBody: false,
                          child: WindowDragArea(child: SizedBox.expand()),
                        ),
                      ],
                    ),
                  ),
                ),
                if (streak != null && streak.days > 0) ...[
                  StreakMark(
                    key: const ValueKey('rail-streak'),
                    streak: streak,
                  ),
                  const SizedBox(height: 10.5),
                ],
                _RailSettings(
                  onPressed: onSettingsPressed,
                  shortcut: settingsShortcut,
                  updates: updates,
                ),
                if (onAccountPressed != null) ...[
                  const SizedBox(height: 11),
                  AccountAvatar(
                    key: const ValueKey('rail-account'),
                    onPressed: onAccountPressed,
                    extent: AccountAvatar.railExtent,
                    user: user,
                    billing: billing,
                    signedOut: signedOut,
                    syncStatus: syncStatus,
                  ),
                ],
                const SizedBox(height: 20),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The words on the rail: a space's name under its icon, and the streak's
/// run of days under its flame. 11 on a Mac, a floor above that elsewhere.
TextStyle _railLabel(Color color, {double weight = AppWeight.regular}) =>
    chromeStyle(
      size: 11.5,
      line: 14,
      weight: weight,
      color: color,
      tabular: true,
    );

/// One space on the rail: an icon on a tile with its name under it, the tile
/// in sage while the list shows the space.
class _RailItem extends StatefulWidget {
  const _RailItem({
    super.key,
    required this.icon,
    required this.label,
    required this.selected,
    required this.onPressed,
    this.semanticLabel,
    this.badge = 0,
    this.dot = false,
    this.touch = false,
  });

  final KapyIconData icon;
  final String label;
  final bool selected;
  final VoidCallback onPressed;
  final String? semanticLabel;

  /// A count on the tile's corner, drawn while it is above zero.
  final int badge;

  /// The phone bar's red dot on the icon's corner, for something waiting.
  final bool dot;

  /// On a touch screen's rail, the open space's name is set in 500.
  final bool touch;

  @override
  State<_RailItem> createState() => _RailItemState();
}

class _RailItemState extends State<_RailItem> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final selected = widget.selected;
    final lit = _hovered;
    // The tile marks where the pointer is; the ink marks what is open.
    final ink = selected ? palette.textPrimary : palette.textSecondary;

    final tile = AnimatedContainer(
      duration: const Duration(milliseconds: 120),
      curve: Curves.easeOutCubic,
      width: 60,
      height: 60,
      decoration: BoxDecoration(
        color: selected
            ? palette.selectedBackground
            : lit
            ? palette.windowHover
            : null,
        borderRadius: BorderRadius.circular(AppRadii.surface),
      ),
      child: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.center,
        children: [
          Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  KapyIcon(widget.icon, size: 22, color: ink),
                  if (widget.dot)
                    Positioned(
                      top: -1,
                      right: -2,
                      child: Container(
                        key: const ValueKey('touch-rail-folders-dot'),
                        width: 6,
                        height: 6,
                        decoration: const BoxDecoration(
                          color: waitingMarker,
                          shape: BoxShape.circle,
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 5),
              Text(
                widget.label,
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.fade,
                style: _railLabel(
                  ink,
                  weight: widget.touch && selected
                      ? AppWeight.medium
                      : AppWeight.regular,
                ),
              ),
            ],
          ),
          if (widget.badge > 0)
            Positioned(
              top: 0,
              left: 34,
              child: _Badge(
                key: ValueKey(
                  '${(widget.key! as ValueKey<String>).value}-badge',
                ),
                count: widget.badge,
              ),
            ),
        ],
      ),
    );

    return Semantics(
      container: true,
      button: true,
      selected: selected,
      label: widget.semanticLabel ?? widget.label,
      child: InkWell(
        onTap: widget.onPressed,
        onHover: (value) => setState(() => _hovered = value),
        mouseCursor: SystemMouseCursors.click,
        overlayColor: const WidgetStatePropertyAll(Colors.transparent),
        splashFactory: NoSplash.splashFactory,
        child: ExcludeSemantics(
          child: SizedBox(
            width: SpacesRail.width,
            child: Center(
              child: FocusRingTarget(radius: AppRadii.control, child: tile),
            ),
          ),
        ),
      ),
    );
  }
}

/// A count on a space's corner: invitations waiting under Shared.
class _Badge extends StatelessWidget {
  const _Badge({super.key, required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 18,
      constraints: const BoxConstraints(minWidth: 18),
      padding: const EdgeInsets.symmetric(horizontal: 5),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: waitingMarker,
        borderRadius: BorderRadius.circular(AppRadii.pill),
        boxShadow: [
          BoxShadow(color: context.palette.railBackground, spreadRadius: 2),
        ],
      ),
      child: Text(
        count > 99 ? '99+' : '$count',
        textScaler: TextScaler.noScaling,
        style: chromeStyle(
          size: 11,
          line: 18,
          weight: AppWeight.semibold,
          color: const Color(0xFFFFFFFF),
          tabular: true,
        ),
      ),
    );
  }
}

/// The writing streak: a red flame and how many days in a row, flaring for a
/// moment once today has been written in. Over its count on the rail, beside
/// it on a phone's Home. A click or a tap opens its [StreakCard]; on a
/// desktop, hovering names it.
class StreakMark extends StatelessWidget {
  const StreakMark({
    super.key,
    required this.streak,
    this.inline = false,
    this.short = false,
  });

  final WritingStreak streak;

  /// A phone's Home header: the flame before the count, at the header's size.
  final bool inline;

  /// The count without its word, where the header has no room for it.
  final bool short;

  /// The inline mark's flame, the room after it, and its words' style.
  static const double inlineIcon = 14;
  static const double inlineGap = 4;
  static TextStyle inlineStyle(Color color) => chromeStyle(
    size: 13,
    line: 16,
    weight: AppWeight.regular,
    color: color,
    tabular: true,
  );

  /// What the mark says after its flame.
  static String words(WritingStreak streak, {bool short = false}) {
    final days = streak.days;
    return short
        ? '$days'
        : days == 1
        ? '1 day'
        : '$days days';
  }

  /// What the tooltip says, and so what a screen reader hears.
  static String describe(WritingStreak streak) => streak.wroteToday
      ? '${streak.days}-day writing streak'
      : 'Write today to keep your ${streak.days}-day streak';

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final lit = streak.wroteToday ? 1.0 : 0.0;
    final still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;

    final mark = ExcludeSemantics(
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: lit, end: lit),
        duration: still ? Duration.zero : const Duration(milliseconds: 600),
        curve: Curves.easeOutCubic,
        builder: (context, t, _) {
          final ink = palette.textTertiary;
          final flame = Transform.scale(
            scale: streak.wroteToday ? 1 + 0.3 * math.sin(math.pi * t) : 1,
            alignment: Alignment.bottomCenter,
            child: KapyIcon(
              KapyIcons.fireOutlined,
              size: inline ? inlineIcon : 16,
              color: Theme.of(context).colorScheme.error,
            ),
          );
          final label = Text(
            words(streak, short: short),
            maxLines: 1,
            softWrap: false,
            style: inline
                ? inlineStyle(ink)
                : chromeStyle(
                    size: 11,
                    line: 12.5,
                    weight: AppWeight.regular,
                    color: ink,
                    tabular: true,
                  ),
          );
          return inline
              ? Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: inlineGap,
                  children: [flame, label],
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [flame, const SizedBox(height: 3), label],
                );
        },
      ),
    );
    return Semantics(
      container: true,
      button: true,
      label: describe(streak),
      excludeSemantics: true,
      onTap: () => unawaited(showStreakCard(context, streak)),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => unawaited(showStreakCard(context, streak)),
          child: AppPlatform.hasPointer
              ? Tooltip(message: describe(streak), child: mark)
              : mark,
        ),
      ),
    );
  }
}

/// Opens the [StreakCard] for [streak] beside the flame that [context] holds,
/// or under it where there is no room beside it.
Future<void> showStreakCard(BuildContext context, WritingStreak streak) {
  final box = context.findRenderObject() as RenderBox?;
  if (box == null || !box.hasSize) return Future.value();
  final anchor = box.localToGlobal(Offset.zero) & box.size;
  return showKapyPopover<void>(
    context: context,
    barrierLabel: 'Close the streak',
    pageBuilder: (context, _, _) => CustomSingleChildLayout(
      delegate: _BesideAnchor(anchor),
      child: StreakCard(streak: streak, today: DateTime.now()),
    ),
  );
}

/// Lays a card out right of [anchor] where it fits, else under it with
/// their right edges level, always inside the window.
class _BesideAnchor extends SingleChildLayoutDelegate {
  const _BesideAnchor(this.anchor);

  final Rect anchor;

  static const double _gap = 8;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      constraints.loosen();

  @override
  Offset getPositionForChild(Size size, Size child) {
    final beside = anchor.right + _gap + child.width <= size.width - _gap;
    final at = beside
        ? Offset(anchor.right + _gap, anchor.center.dy - child.height / 2)
        : Offset(anchor.right - child.width, anchor.bottom + _gap);
    return Offset(
      at.dx.clamp(_gap, math.max(_gap, size.width - child.width - _gap)),
      at.dy.clamp(_gap, math.max(_gap, size.height - child.height - _gap)),
    );
  }

  @override
  bool shouldRelayout(_BesideAnchor old) => old.anchor != anchor;
}

/// The streak in plain words, and the last 7 days, those written on filled
/// and today ringed.
class StreakCard extends StatelessWidget {
  const StreakCard({super.key, required this.streak, required this.today});

  final WritingStreak streak;
  final DateTime today;

  /// The headline: "5 days in a row".
  static String headline(WritingStreak streak) =>
      streak.days == 1 ? '1 day so far' : '${streak.days} days in a row';

  /// The line under it: whether today is in yet.
  static String line(WritingStreak streak) => streak.wroteToday
      ? 'You wrote today.'
      : 'Write something today to keep it going.';

  static const _initials = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];
  static const _names = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final flame = Theme.of(context).colorScheme.error;
    final week = streak.lastSeven;
    final days = [
      for (var back = 6; back >= 0; back--)
        DateTime(today.year, today.month, today.day - back),
    ];
    final wrote = [
      for (final (index, day) in days.indexed)
        if (week[index]) _names[day.weekday - 1],
    ];
    return Material(
      type: MaterialType.transparency,
      child: Container(
        key: const ValueKey('streak-card'),
        padding: const EdgeInsets.fromLTRB(14, 14, 14, 16),
        decoration: BoxDecoration(
          color: palette.menuBackground,
          border: Border.fromBorderSide(palette.menuEdge),
          borderRadius: BorderRadius.circular(AppRadii.surface),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 28,
                  height: 28,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: flame.withValues(alpha: 0.14),
                    shape: BoxShape.circle,
                  ),
                  child: KapyIcon(
                    KapyIcons.fireOutlined,
                    size: 15,
                    color: flame,
                  ),
                ),
                const SizedBox(width: 10),
                Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      headline(streak),
                      style: chromeStyle(
                        size: 14,
                        line: 18,
                        weight: AppWeight.semibold,
                        color: palette.textPrimary,
                      ),
                    ),
                    Text(
                      line(streak),
                      style: chromeStyle(
                        size: 12,
                        line: 16,
                        weight: AppWeight.regular,
                        color: palette.textSecondary,
                      ),
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 14),
            Semantics(
              label: wrote.isEmpty
                  ? 'Nothing written in the last 7 days'
                  : 'Written on ${wrote.join(', ')} of the last 7 days',
              child: ExcludeSemantics(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 6,
                  children: [
                    for (final (index, day) in days.indexed)
                      Column(
                        key: ValueKey('streak-day-$index'),
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            _initials[day.weekday - 1],
                            style: chromeStyle(
                              size: 11,
                              line: 14,
                              weight: AppWeight.regular,
                              color: palette.textTertiary,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Container(
                            width: 24,
                            height: 24,
                            decoration: BoxDecoration(
                              color: week[index]
                                  ? flame
                                  : palette.controlBackground,
                              borderRadius: BorderRadius.circular(6),
                              border: index == 6 && !week[index]
                                  ? Border.all(color: flame, width: 1.5)
                                  : null,
                            ),
                          ),
                        ],
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The way into settings, with a dot while a release waits to be looked at.
class _RailSettings extends StatelessWidget {
  const _RailSettings({required this.onPressed, this.shortcut, this.updates});

  final VoidCallback onPressed;
  final ShortcutBinding? shortcut;
  final UpdateChecker? updates;

  @override
  Widget build(BuildContext context) {
    final shortcut = this.shortcut;
    return InstalledVersion(
      updates: updates,
      builder: (context, version, updateWaiting) {
        final palette = context.palette;
        final name = shortcut == null
            ? 'Settings'
            : 'Settings · ${shortcut.keycapLabel}';
        final detail = [
          if (version.isNotEmpty) 'v$version',
          if (updateWaiting) 'Update available',
        ].join(' · ');
        return Tooltip(
          message: detail.isEmpty ? name : '$name\n$detail',
          child: Semantics(
            container: true,
            button: true,
            // The dot is the one part of this a screen reader cannot see.
            label: updateWaiting ? 'Settings, update available' : 'Settings',
            child: _RailButton(
              key: const ValueKey('rail-settings'),
              onPressed: onPressed,
              child: Stack(
                clipBehavior: Clip.none,
                alignment: Alignment.center,
                children: [
                  KapyIcon(
                    KapyIcons.settingsGearOutlined,
                    size: 18,
                    color: palette.textSecondary,
                  ),
                  if (updateWaiting)
                    Positioned(
                      top: 4,
                      right: 4,
                      child: _Dot(
                        key: const ValueKey('rail-update-badge'),
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Who is signed in, with a dot while sync needs a look: the rail's way to
/// Account & sync, and a phone Home's way to Settings.
class AccountAvatar extends StatelessWidget {
  const AccountAvatar({
    super.key,
    required this.onPressed,
    this.label = 'Account & sync',
    this.user,
    this.billing,
    this.syncStatus,
    this.signedOut,
    this.extent = phoneExtent,
    double? target,
  }) : target = target ?? extent;

  final VoidCallback onPressed;

  /// The circle: [railExtent] at the rail's foot, [phoneExtent] on a phone.
  final double extent;

  /// The square a tap lands in, the circle at its centre: 44 on a phone,
  /// where every target is.
  final double target;

  /// What a tap opens, for a screen reader, and the tooltip while nobody is
  /// signed in.
  final String label;
  final AccountUser? user;
  final SyncStatus? syncStatus;

  /// The account's plan, for Pro's crown on the face.
  final Billing? billing;

  /// What to say while nobody is signed in to a build that has accounts, or
  /// null while someone is: [signedOutLabel], or [signedOutAgainLabel] on a
  /// device that was signed in before. The circle is then a person's outline
  /// with a cloud struck through at its foot.
  final String? signedOut;

  static const String signedOutLabel =
      'Not signed in. Notes are only on this device.';
  static const String signedOutAgainLabel =
      'Not signed in. New changes are only on this device.';

  static const double railExtent = 28;
  static const double phoneExtent = 32;

  String? get _status => switch (syncStatus) {
    null => null,
    SyncStatus.idle => 'Synced',
    SyncStatus.syncing => 'Syncing…',
    SyncStatus.offline => 'Offline. Will retry',
    SyncStatus.unreachable => 'Can’t reach sync. Will retry',
    SyncStatus.signedOut => 'Checking your sign-in. Will retry',
    SyncStatus.locked => 'Locked',
    SyncStatus.outdated => 'Sync needs a newer version',
    SyncStatus.keysChanged => 'Waiting for your new passphrase',
    SyncStatus.failed => 'Sync failed',
  };

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final user = this.user;
    final name = user == null
        ? ''
        : user.name.isNotEmpty
        ? user.name
        : user.email;
    final status = _status;
    // Nothing while notes are going where they should, grey while sync
    // waits on the network or a new passphrase, and the theme's error once
    // it needs the reader.
    final dot = switch (syncStatus) {
      null || SyncStatus.idle || SyncStatus.syncing => null,
      SyncStatus.offline ||
      SyncStatus.unreachable ||
      SyncStatus.keysChanged => palette.textTertiary,
      _ => Theme.of(context).colorScheme.error,
    };
    final letter = (extent * 0.43).roundToDouble();
    final photo = user?.image;

    final Widget face;
    final signedOut = this.signedOut;
    if (signedOut != null) {
      face = SignedOutFace(
        key: const ValueKey('account-signed-out'),
        extent: extent,
      );
    } else if (user != null &&
        photo != null &&
        photo.startsWith('data:image/')) {
      face = ProfileAvatar(name: name, extent: extent, image: photo);
    } else {
      face = Container(
        width: extent,
        height: extent,
        alignment: Alignment.center,
        decoration: const BoxDecoration(
          shape: BoxShape.circle,
        ).copyWith(color: palette.controlBackground),
        child: user == null
            ? KapyIcon(
                KapyIcons.accountCircleOutlined,
                size: 18,
                color: palette.textTertiary,
              )
            : Text(
                avatarInitial(name),
                textScaler: TextScaler.noScaling,
                style: chromeStyle(
                  size: letter,
                  line: letter + 2,
                  weight: AppWeight.regular,
                  color: palette.textPrimary,
                  letterSpacing: 0,
                ),
              ),
      );
    }
    final said = signedOut == null ? label : '$label. $signedOut';

    return Tooltip(
      message: signedOut ?? [name.isEmpty ? label : name, ?status].join('\n'),
      child: Semantics(
        container: true,
        button: true,
        label: [said, ?status].join(', '),
        child: InkWell(
          onTap: onPressed,
          customBorder: const CircleBorder(),
          mouseCursor: SystemMouseCursors.click,
          splashFactory: NoSplash.splashFactory,
          child: ExcludeSemantics(
            child: SizedBox.square(
              dimension: target,
              child: Center(
                child: SizedBox.square(
                  key: const ValueKey('account-circle'),
                  dimension: extent,
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      switch (billing) {
                        final billing? when signedOut == null && user != null =>
                          ListenableBuilder(
                            listenable: billing,
                            builder: (context, _) => CrownedFace(
                              extent: extent,
                              pro: billing.entitlements?.isPro ?? false,
                              child: face,
                            ),
                          ),
                        _ => face,
                      },
                      if (dot != null)
                        Positioned(
                          right: -1,
                          bottom: -1,
                          child: _Dot(
                            key: const ValueKey('rail-sync-dot'),
                            color: dot,
                            diameter: 10,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The account's circle while nobody is signed in: an outline of a person,
/// and on the circle's edge at half past four a small cloud struck through,
/// in a notch cut from the circle so it reads on any background. Shape tells
/// it, not colour.
class SignedOutFace extends StatelessWidget {
  const SignedOutFace({super.key, required this.extent});

  final double extent;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final badge = (extent * 0.34).roundToDouble();
    final centre = extent / 2 * (1 + math.sqrt1_2);
    return SizedBox.square(
      dimension: extent,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          ClipPath(
            clipper: _Notch(centre: centre, radius: badge / 2 + 1.5),
            child: Container(
              width: extent,
              height: extent,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: palette.controlBackground,
              ),
              child: KapyIcon(
                KapyIcons.personOutlined,
                size: (extent * 0.53).roundToDouble(),
                color: palette.textSecondary,
              ),
            ),
          ),
          Positioned(
            left: centre - badge / 2,
            top: centre - badge / 2,
            child: KapyIcon(
              KapyIcons.cloudOffRounded,
              size: badge,
              color: palette.textSecondary,
            ),
          ),
        ],
      ),
    );
  }
}

/// The circle less a round bite of [radius] at ([centre], [centre]).
class _Notch extends CustomClipper<Path> {
  const _Notch({required this.centre, required this.radius});

  final double centre;
  final double radius;

  @override
  Path getClip(Size size) => Path.combine(
    PathOperation.difference,
    Path()..addOval(Offset.zero & size),
    Path()..addOval(
      Rect.fromCircle(center: Offset(centre, centre), radius: radius),
    ),
  );

  @override
  bool shouldReclip(_Notch old) => old.centre != centre || old.radius != radius;
}

/// A round control at the rail's foot: the glyph alone until it is hovered.
class _RailButton extends StatelessWidget {
  const _RailButton({super.key, required this.onPressed, required this.child});

  final VoidCallback onPressed;
  final Widget child;

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onPressed,
    borderRadius: BorderRadius.circular(AppRadii.control),
    hoverColor: context.palette.hoverWash,
    highlightColor: Colors.transparent,
    splashFactory: NoSplash.splashFactory,
    mouseCursor: SystemMouseCursors.click,
    child: ExcludeSemantics(
      child: SizedBox.square(dimension: 32, child: child),
    ),
  );
}

/// A small mark on a control's corner, ringed in the rail's colour so it
/// reads as set into the control rather than laid over it.
class _Dot extends StatelessWidget {
  const _Dot({super.key, required this.color, this.diameter = 9});

  final Color color;
  final double diameter;

  @override
  Widget build(BuildContext context) => Container(
    width: diameter,
    height: diameter,
    decoration: BoxDecoration(
      color: color,
      shape: BoxShape.circle,
      border: Border.all(color: context.palette.railBackground, width: 2),
    ),
  );
}

/// Where the regular layout's rail goes: the phone bar's tabs, and Tasks,
/// which a phone reaches from Home's header.
enum TouchSpace { notes, folders, kapyAi, tasks, calendar }

/// The rail of the regular layout, where a touch screen has room for the
/// list beside the note (Duo, p-E-0): the + at its top, then Notes, Folders,
/// Kapy AI, Tasks and Calendar, the places the phone's bar goes, and at its
/// foot the writing streak and S, which opens Settings. Folded, the same places are
/// on the phone's bar.
class TouchRail extends StatelessWidget {
  const TouchRail({
    super.key,
    required this.space,
    required this.onSelected,
    required this.onCreate,
    required this.onSettings,
    this.showKapyAi = true,
    this.tasks = true,
    this.foldersDot = false,
    this.streak,
    this.user,
    this.billing,
    this.signedOut,
  });

  /// The place open, or null while none of the rail's is.
  final TouchSpace? space;
  final ValueChanged<TouchSpace> onSelected;
  final VoidCallback onCreate;
  final VoidCallback onSettings;

  /// Kapy AI's place, only while it can be asked.
  final bool showKapyAi;

  /// Tasks' place, for a build with Tasks.
  final bool tasks;

  /// Something waits in Shared, which is in Folders.
  final bool foldersDot;
  final WritingStreak? streak;
  final AccountUser? user;

  /// The account's plan, for Pro's crown on the face.
  final Billing? billing;

  /// What S says while nobody is signed in, or null.
  final String? signedOut;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final streak = this.streak;
    Widget destination(
      TouchSpace to,
      KapyIconData icon,
      String label, {
      bool dot = false,
    }) => Padding(
      padding: const EdgeInsets.only(top: 8),
      child: _RailItem(
        key: ValueKey('touch-rail-${to.name}'),
        icon: icon,
        label: label,
        selected: to == space,
        onPressed: () => onSelected(to),
        semanticLabel: dot ? '$label, new in Shared' : null,
        dot: dot,
        touch: true,
      ),
    );
    return FocusTraversalGroup(
      child: Material(
        type: MaterialType.transparency,
        child: Container(
          width: SpacesRail.width + MediaQuery.paddingOf(context).left,
          decoration: BoxDecoration(
            color: palette.railBackground,
            border: Border(
              right: BorderSide(
                color: palette.paneEdge,
                width: AppHairline.of(context),
              ),
            ),
          ),
          child: SafeArea(
            right: false,
            child: Column(
              children: [
                // The places scroll rather than overflow on a phone on its
                // side, the shortest window the rail is drawn in.
                Expanded(
                  child: ScrollConfiguration(
                    behavior: ScrollConfiguration.of(
                      context,
                    ).copyWith(scrollbars: false),
                    child: SingleChildScrollView(
                      child: Column(
                        children: [
                          const SizedBox(height: 12),
                          ToastClearance(
                            child: _PlusButton(
                              key: const ValueKey('touch-rail-new'),
                              label: 'New',
                              extent: 48,
                              iconSize: 24,
                              onPressed: onCreate,
                            ),
                          ),
                          const SizedBox(height: 8),
                          destination(
                            TouchSpace.notes,
                            KapyIcons.noteOutlined,
                            'Notes',
                          ),
                          destination(
                            TouchSpace.folders,
                            KapyIcons.folderOutlined,
                            'Folders',
                            dot: foldersDot,
                          ),
                          if (showKapyAi)
                            destination(
                              TouchSpace.kapyAi,
                              KapyIcons.sparklesOutlined,
                              'Kapy AI',
                            ),
                          if (tasks)
                            destination(
                              TouchSpace.tasks,
                              KapyIcons.checklistRounded,
                              'Tasks',
                            ),
                          destination(
                            TouchSpace.calendar,
                            KapyIcons.calendarDateOutlined,
                            'Calendar',
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                if (streak != null && streak.days > 0)
                  StreakMark(
                    key: const ValueKey('touch-rail-streak'),
                    streak: streak,
                  ),
                const SizedBox(height: 8),
                AccountAvatar(
                  key: const ValueKey('touch-rail-account'),
                  label: 'Settings',
                  target: 44,
                  user: user,
                  billing: billing,
                  signedOut: signedOut,
                  onPressed: onSettings,
                ),
                const SizedBox(height: 8),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The tabs along a phone's bar (M01, P01): Notes, under its Notes and
/// Folders headings, with Drawings and Shared as pages of Folders; Tasks;
/// Calendar; and Kapy AI.
enum PhoneTab { notes, tasks, calendar, kapyAi }

/// A phone's way around: Notes, Tasks, Calendar and Kapy AI along the
/// bottom, and the
/// + on its own beside them. A tap or a hold on the + opens [createActions],
/// the desktop's New, unless [onTapPlus] gives a tap its own. Both phones
/// float the same capsule over [child] (Liquid Glass P1), glass on iOS 26
/// and later and solid elsewhere, Android's just clear of its own
/// navigation. Scrolling down shrinks it to the open tab and a smaller +;
/// scrolling up, or a tap on it, brings it back.
class PhoneSpaces extends StatefulWidget {
  const PhoneSpaces({
    super.key,
    required this.tab,
    required this.onSelected,
    required this.createActions,
    required this.onCreateAction,
    required this.child,
    this.showTasks = true,
    this.showKapyAi = true,
    this.notesDot = false,
    this.onTapPlus,
    this.plusLabel = 'New',
  });

  final PhoneTab tab;
  final ValueChanged<PhoneTab> onSelected;

  final List<KapyMenuAction> createActions;
  final ValueChanged<String> onCreateAction;
  final Widget child;

  /// Whether the build carries Tasks and Kapy AI, for their tabs.
  final bool showTasks;
  final bool showKapyAi;

  /// Whether something waits in Shared, under Notes' Folders heading: a clay
  /// dot on Notes' icon, for a tab other than Notes to show it.
  final bool notesDot;

  /// What a tap on the + does instead of opening New, such as Tasks adding a
  /// task, under [plusLabel]; a hold still opens New.
  final VoidCallback? onTapPlus;
  final String plusLabel;

  static const double _barHeight = 62;
  static const double _barLift = 22;
  static const double _plusExtent = 62;
  static const double _plusGap = 19;

  /// Shrunk on scroll: a 64 by 48 capsule round the open tab and a 48 +,
  /// both 4 higher than the full bar's foot.
  static const double _shrunkHeight = 48;
  static const double _shrunkWidth = 64;
  static const double _shrunkRise = 4;

  /// From the bottom of the screen to the bar: P1's 22 on an iPhone, over
  /// its home indicator, and on Android 8 above the system's navigation,
  /// whether three buttons or the gesture handle, but never lower than 22.
  static double _lift(BuildContext context) => AppPlatform.isAndroid
      ? math.max(_barLift, MediaQuery.viewPaddingOf(context).bottom + 8)
      : _barLift;

  /// From the screen's edge to the bar or the +: P1's 16, or 12 past a
  /// side the system keeps for itself, such as the folded iPhone Duo's
  /// status column, so neither reaches into it.
  static double _sideMargin(double inset) => inset > 0 ? inset + 12 : 16;

  @override
  State<PhoneSpaces> createState() => _PhoneSpacesState();
}

class _PhoneSpacesState extends State<PhoneSpaces>
    with TickerProviderStateMixin {
  final _bar = GlobalKey();
  final _page = GlobalKey();

  /// The tab left, as it was last drawn, fading out over the one chosen
  /// below its header and search well. Those are the same frame on every
  /// tab, so their words change at once rather than showing both tabs' at
  /// half strength, and only the page under them crossfades (KAP-462).
  ui.Image? _leaving;
  late final _fade =
      AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 150),
      )..addStatusListener((status) {
        if (status == AnimationStatus.completed) _dropLeaving();
      });

  /// How far the bar has shrunk, from 0, full, to 1, the open tab alone.
  late final _shrink = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 250),
  );
  late final _shrunk = CurvedAnimation(
    parent: _shrink,
    curve: Curves.easeOutCubic,
    reverseCurve: Curves.easeInCubic,
  );

  @override
  void didUpdateWidget(PhoneSpaces oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.tab != oldWidget.tab) _setShrunk(false);
  }

  @override
  void dispose() {
    _fade.dispose();
    _shrunk.dispose();
    _shrink.dispose();
    _leaving?.dispose();
    super.dispose();
  }

  void _setShrunk(bool shrunk) {
    if (MediaQuery.disableAnimationsOf(context)) {
      _shrink.value = shrunk ? 1 : 0;
    } else if (shrunk) {
      _shrink.forward();
    } else {
      _shrink.reverse();
    }
  }

  /// A person scrolling a page down shrinks the bar, and scrolling up brings
  /// it back. Sideways rows, such as Pinned, leave it as it is, and so do a
  /// sheet or menu over the page and a screen reader, which reads every tab
  /// where it stands.
  bool _onScroll(UserScrollNotification notification) {
    final from = notification.context;
    if (notification.metrics.axis != Axis.vertical ||
        MediaQuery.accessibleNavigationOf(context) ||
        (from != null && ModalRoute.of(from) is PopupRoute)) {
      return false;
    }
    switch (notification.direction) {
      case ScrollDirection.reverse:
        _setShrunk(true);
      case ScrollDirection.forward:
        _setShrunk(false);
      case ScrollDirection.idle:
        break;
    }
    return false;
  }

  void _dropLeaving() {
    final leaving = _leaving;
    if (leaving == null) return;
    setState(() => _leaving = null);
    leaving.dispose();
  }

  void _select(PhoneTab tab) {
    if (tab != widget.tab && !MediaQuery.disableAnimationsOf(context)) {
      final page = _page.currentContext?.findRenderObject();
      // Taken between frames, so the page is as it was last drawn; a debug
      // build skips the fade on the rare tap that lands mid-repaint.
      if (page is RenderRepaintBoundary &&
          !(kDebugMode && page.debugNeedsPaint)) {
        final leaving = page.toImageSync(
          pixelRatio: View.of(context).devicePixelRatio,
        );
        _leaving?.dispose();
        setState(() => _leaving = leaving);
        _fade.forward(from: 0);
      }
    }
    _setShrunk(false);
    widget.onSelected(tab);
  }

  @override
  Widget build(BuildContext context) {
    final items = <({PhoneTab to, KapyIconData icon, String label})>[
      (to: PhoneTab.notes, icon: KapyIcons.noteOutlined, label: 'Notes'),
      if (widget.showTasks)
        (to: PhoneTab.tasks, icon: KapyIcons.checklistRounded, label: 'Tasks'),
      // Always there: a person's own tasks and notes fill it before any
      // calendar is connected.
      (
        to: PhoneTab.calendar,
        icon: KapyIcons.calendarDateOutlined,
        label: 'Calendar',
      ),
      if (widget.showKapyAi)
        (
          to: PhoneTab.kapyAi,
          icon: KapyIcons.sparklesOutlined,
          label: 'Kapy AI',
        ),
    ];
    final look = GlassLook.of(context);
    final padding = MediaQuery.paddingOf(context);
    return BackdropGroup(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        extendBody: true,
        body: Stack(
          fit: StackFit.expand,
          children: [
            NotificationListener<UserScrollNotification>(
              onNotification: _onScroll,
              child: RepaintBoundary(key: _page, child: widget.child),
            ),
            if (_leaving case final leaving?)
              IgnorePointer(
                child: ClipRect(
                  clipper: _Below(
                    MediaQuery.paddingOf(context).top +
                        PhoneTitleBar.height +
                        SidebarSearchField.phoneExtent(
                          MediaQuery.textScalerOf(context),
                        ),
                  ),
                  child: FadeTransition(
                    opacity: ReverseAnimation(_fade),
                    child: RawImage(
                      image: leaving,
                      scale: View.of(context).devicePixelRatio,
                      fit: BoxFit.fill,
                    ),
                  ),
                ),
              ),
          ],
        ),
        bottomNavigationBar: Padding(
          padding: EdgeInsets.fromLTRB(
            PhoneSpaces._sideMargin(padding.left),
            0,
            PhoneSpaces._sideMargin(padding.right),
            PhoneSpaces._lift(context),
          ),
          child: SizedBox(
            height: PhoneSpaces._barHeight,
            child: LayoutBuilder(
              builder: (context, constraints) => AnimatedBuilder(
                animation: _shrunk,
                builder: (context, _) => _buildBar(
                  look,
                  items,
                  constraints.maxWidth -
                      PhoneSpaces._plusExtent -
                      PhoneSpaces._plusGap,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// The bar and its + at [_shrunk]'s point between full, [full] wide, and
  /// shrunk to the open tab.
  Widget _buildBar(
    GlassLook look,
    List<({PhoneTab to, KapyIconData icon, String label})> items,
    double full,
  ) {
    final t = _shrunk.value;
    double between(double a, double b) => a + (b - a) * t;
    final height = between(PhoneSpaces._barHeight, PhoneSpaces._shrunkHeight);
    final rise = PhoneSpaces._shrunkRise * t;
    final open = items.firstWhere(
      (item) => item.to == widget.tab,
      orElse: () => items.first,
    );
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned(
          key: _bar,
          left: 0,
          bottom: rise,
          width: between(full, PhoneSpaces._shrunkWidth),
          height: height,
          child: RepaintBoundary(
            child: FloatingGlass(
              key: const ValueKey('phone-bar'),
              role: GlassRole.bar,
              look: look,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (t < 1)
                    IgnorePointer(
                      ignoring: t > 0,
                      child: Opacity(
                        opacity: (1 - 2 * t).clamp(0, 1),
                        child: OverflowBox(
                          alignment: Alignment.centerLeft,
                          minWidth: full,
                          maxWidth: full,
                          minHeight: PhoneSpaces._barHeight,
                          maxHeight: PhoneSpaces._barHeight,
                          child: Padding(
                            padding: const EdgeInsets.all(4),
                            child: Row(
                              spacing: 2,
                              children: [
                                for (final item in items)
                                  Expanded(
                                    child: _BarItem(
                                      key: ValueKey('bar-${item.to.name}'),
                                      look: look,
                                      icon: item.icon,
                                      label: item.label,
                                      selected: item.to == widget.tab,
                                      dot:
                                          item.to == PhoneTab.notes &&
                                          widget.notesDot,
                                      onPressed: () => _select(item.to),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  if (t > 0)
                    Opacity(
                      opacity: (2 * t - 1).clamp(0, 1),
                      child: Semantics(
                        container: true,
                        button: true,
                        label: 'Show tabs',
                        onTap: () => _setShrunk(false),
                        excludeSemantics: true,
                        child: GestureDetector(
                          key: const ValueKey('phone-bar-shrunk'),
                          behavior: HitTestBehavior.opaque,
                          onTap: () => _setShrunk(false),
                          child: Center(
                            child: SizedBox(
                              width: 54,
                              height: 40,
                              child: FloatingGlass(
                                role: GlassRole.selected,
                                look: look,
                                child: Center(
                                  child: KapyIcon(
                                    open.icon,
                                    size: 20,
                                    color: context.palette.textPrimary,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
        Positioned(
          right: 0,
          bottom: rise,
          width: height,
          height: height,
          // The + reaches as high as anything here, so toasts keep above it.
          child: ToastClearance(
            child: Builder(
              builder: (context) => _PlusButton(
                key: const ValueKey('phone-new'),
                label: widget.plusLabel,
                look: look,
                extent: height,
                iconSize: between(26, 22),
                onPressed: widget.onTapPlus ?? () => _showCreateMenu(context),
                onLongPress: () => _showCreateMenu(context),
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// New's menu (M05): the page dims behind it, all but the bar, and
  /// the + turns into a × that closes it, as a tap anywhere else does.
  void _showCreateMenu(BuildContext context) {
    final plus = _globalRect(context);
    final bar = _bar.currentContext;
    if (plus == null || bar == null || widget.createActions.isEmpty) return;
    unawaited(
      Navigator.of(context, rootNavigator: true)
          .push(
            _CreateMenuRoute(
              actions: widget.createActions,
              plus: plus,
              bar: _globalRect(bar)!,
            ),
          )
          .then((choice) {
            if (choice != null) widget.onCreateAction(choice);
          }),
    );
  }

  static Rect? _globalRect(BuildContext context) {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null) return null;
    return box.localToGlobal(Offset.zero) & box.size;
  }
}

/// What lies below [top]: the page under a tab's header and search well.
class _Below extends CustomClipper<Rect> {
  const _Below(this.top);

  final double top;

  @override
  Rect getClip(Size size) => Rect.fromLTRB(0, top, size.width, size.height);

  @override
  bool shouldReclip(_Below oldClipper) => oldClipper.top != top;
}

/// One of the bar's destinations: its icon over its name in a 54 pt
/// capsule, on a lighter capsule of its own while it is the one on screen,
/// and a 6 pt clay dot on the icon's corner while something new waits there.
class _BarItem extends StatelessWidget {
  const _BarItem({
    super.key,
    required this.look,
    required this.icon,
    required this.label,
    required this.selected,
    required this.onPressed,
    this.dot = false,
  });

  final GlassLook look;
  final KapyIconData icon;
  final String label;
  final bool selected;
  final VoidCallback onPressed;
  final bool dot;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final ink = selected || look == GlassLook.outlined
        ? palette.textPrimary
        : palette.textSecondary;
    final weight = selected ? AppWeight.semibold : AppWeight.medium;
    final face = Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Stack(
          clipBehavior: Clip.none,
          children: [
            KapyIcon(icon, size: 21, color: ink),
            if (dot)
              Positioned(
                top: -1,
                right: -2,
                child: Container(
                  key: const ValueKey('bar-notes-dot'),
                  width: 6,
                  height: 6,
                  decoration: const BoxDecoration(
                    color: waitingMarker,
                    shape: BoxShape.circle,
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 2),
        Text(
          label,
          maxLines: 1,
          softWrap: false,
          overflow: TextOverflow.fade,
          // The capsule is a fixed 54 pt, as iOS's tab bar is, and keeps
          // its labels near their size for the same reason: past this they
          // no longer fit under the icon.
          textScaler: MediaQuery.textScalerOf(
            context,
          ).clamp(maxScaleFactor: 1.3),
          style: TextStyle(
            fontSize: 10,
            height: 12 / 10,
            fontWeight: AppWeight.font(weight),
            fontVariations: AppWeight.wght(weight, size: 10),
            color: ink,
          ),
        ),
      ],
    );
    return Semantics(
      container: true,
      button: true,
      selected: selected,
      label: dot ? '$label, new in Shared' : label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onPressed,
        child: ExcludeSemantics(
          child: SizedBox(
            height: 54,
            child: selected
                ? FloatingGlass(
                    key: const ValueKey('bar-open'),
                    role: GlassRole.selected,
                    look: look,
                    child: face,
                  )
                : face,
          ),
        ),
      ),
    );
  }
}

/// The phone's one main action: a round + in the accent, or the × that
/// closes New's menu while it is open. The phone's bar floats it as glass
/// or solid, as [look] says; the regular layout's rail keeps it flat.
class _PlusButton extends StatelessWidget {
  const _PlusButton({
    super.key,
    required this.label,
    this.look,
    this.icon = KapyIcons.addRounded,
    this.extent = PhoneSpaces._plusExtent,
    this.iconSize = 26,
    required this.onPressed,
    this.onLongPress,
  });

  final String label;

  /// How the phone's bar floats it; null on the rail.
  final GlassLook? look;
  final KapyIconData icon;
  final double extent;
  final double iconSize;
  final VoidCallback onPressed;

  /// What a hold does, where it differs from a tap.
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final face = InkWell(
      onTap: onPressed,
      onLongPress: onLongPress ?? onPressed,
      customBorder: const CircleBorder(),
      splashFactory: NoSplash.splashFactory,
      child: SizedBox.square(
        dimension: extent,
        child: Center(
          child: KapyIcon(icon, size: iconSize, color: palette.onAccent),
        ),
      ),
    );
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      onTap: onPressed,
      onLongPress: onLongPress,
      child: switch (look) {
        final look? => FloatingGlass(
          role: GlassRole.accent,
          look: look,
          child: Material(type: MaterialType.transparency, child: face),
        ),
        null => Material(
          color: palette.accentFill,
          shape: const CircleBorder(),
          clipBehavior: Clip.antiAlias,
          child: face,
        ),
      },
    );
  }
}

/// New's menu over a phone (M05): a card of what the + makes above it, the
/// page dimmed behind all but the bar, and a × over the + that closes it.
class _CreateMenuRoute extends PopupRoute<String> {
  _CreateMenuRoute({
    required this.actions,
    required this.plus,
    required this.bar,
  });

  final List<KapyMenuAction> actions;

  /// Where the + and the bar are on screen.
  final Rect plus;
  final Rect bar;

  @override
  Color? get barrierColor => null;

  @override
  bool get barrierDismissible => true;

  @override
  String get barrierLabel => 'Close';

  @override
  Duration get transitionDuration => const Duration(milliseconds: 150);

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => FadeTransition(opacity: animation, child: child);

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    final palette = context.palette;
    final screen = MediaQuery.sizeOf(context);
    void close() => Navigator.of(context).pop();
    return Stack(
      children: [
        Positioned.fill(
          child: ExcludeSemantics(
            child: GestureDetector(
              key: const ValueKey('phone-new-dim'),
              behavior: HitTestBehavior.opaque,
              onTap: close,
              child: CustomPaint(
                painter: _DimPainter(
                  color: palette.scrim,
                  hole: RRect.fromRectAndRadius(
                    bar,
                    Radius.circular(bar.height / 2),
                  ),
                ),
              ),
            ),
          ),
        ),
        Positioned(
          right: screen.width - plus.right,
          bottom: screen.height - plus.top + 12,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minWidth: 200,
              maxWidth: math.max(200, plus.right - 16),
            ),
            child: IntrinsicWidth(
              child: Material(
                key: const ValueKey('phone-new-menu'),
                color: palette.menuBackground,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppRadii.surface),
                  side: palette.menuEdge,
                ),
                child: Padding(
                  padding: const EdgeInsets.all(4),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final action in actions)
                        Semantics(
                          button: true,
                          enabled: action.enabled,
                          label: action.label,
                          excludeSemantics: true,
                          onTap: action.enabled
                              ? () => Navigator.of(context).pop(action.value)
                              : null,
                          child: InkWell(
                            key: ValueKey('phone-new-${action.value}'),
                            borderRadius: BorderRadius.circular(
                              AppRadii.control,
                            ),
                            onTap: action.enabled
                                ? () => Navigator.of(context).pop(action.value)
                                : null,
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(minHeight: 44),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 4,
                                ),
                                child: Row(
                                  spacing: 10,
                                  children: [
                                    KapyIcon(
                                      action.icon,
                                      size: 18,
                                      color: palette.textSecondary,
                                    ),
                                    Expanded(
                                      child: Text(
                                        action.label,
                                        style: TextStyle(
                                          fontSize: 15,
                                          height: 20 / 15,
                                          color: palette.textPrimary,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
        Positioned.fromRect(
          rect: plus,
          child: _PlusButton(
            key: const ValueKey('phone-new-close'),
            label: 'Close',
            look: GlassLook.of(context),
            icon: KapyIcons.closeRounded,
            extent: plus.width,
            iconSize: plus.width > 55 ? 26 : 22,
            onPressed: close,
          ),
        ),
      ],
    );
  }
}

/// The dim behind New's menu, all but the bar, which stays as it was.
class _DimPainter extends CustomPainter {
  const _DimPainter({required this.color, required this.hole});

  final Color color;
  final RRect hole;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawPath(
      Path.combine(
        PathOperation.difference,
        Path()..addRect(Offset.zero & size),
        Path()..addRRect(hole),
      ),
      Paint()..color = color,
    );
  }

  @override
  bool shouldRepaint(_DimPainter old) => old.color != color || old.hole != hole;
}
