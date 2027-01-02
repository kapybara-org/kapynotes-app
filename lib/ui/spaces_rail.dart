import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/physics.dart' show SpringDescription, SpringSimulation;
import 'package:flutter/rendering.dart'
    show RenderRepaintBoundary, ScrollDirection;
import 'package:flutter/scheduler.dart' show Ticker;
import 'package:material_ui/material_ui.dart';

import '../billing/billing.dart';
import '../core/haptics.dart';
import '../core/platform.dart';
import '../core/theme.dart';
import '../core/toast.dart';
import '../data/shortcut_prefs.dart';
import '../data/update_checker.dart';
import '../data/writing_streak.dart';
import '../sync/auth_api.dart';
import '../sync/sync_service.dart';
import 'app_logo.dart';
import 'context_menu.dart';
import 'floating_glass.dart';
import 'focus_ring.dart';
import 'installed_version.dart';
import 'kapy_ai/kapy_call_inset.dart';
import 'notebook_tree.dart' show NoteDragHold;
import 'page_turn.dart' show SidePull, TabPages, TabSwipe, TabSwipeArea;
import 'phone_bar_edge.dart';
import 'phone_home_header.dart' show PhoneTitleBar;
import 'pro_crown.dart';
import 'profile_avatar.dart';
import 'window_drag_area.dart';
import 'window_pane.dart';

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
    this.onStopKeepingOnTop,
    this.onTopShortcut,
    this.spaceShortcuts = const {},
    this.onNotebooks,
    this.onNotebooksHeld,
    this.notebooksShown = false,
    this.notebooksShortcut,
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

  /// Set while the window is kept on top of other apps, which puts a mark
  /// over the streak that stops it. Null leaves the mark out.
  final VoidCallback? onStopKeepingOnTop;

  /// The keys that keep the window on top, named in the mark's tooltip.
  final ShortcutBinding? onTopShortcut;

  /// The keys that open each space, named after its name in the tooltip.
  final Map<LibrarySpace, ShortcutBinding> spaceShortcuts;

  /// Notebooks, under Notes: it turns the sidebar into the notebooks' tree.
  /// Null leaves it off the rail, as a build without notebooks has none.
  final VoidCallback? onNotebooks;

  /// A note held over Notebooks a moment: the tree springs open under the
  /// pointer for the drop. [onNotebooks] when null.
  final VoidCallback? onNotebooksHeld;

  /// Whether the sidebar shows the tree, which lights Notebooks rather than
  /// Notes.
  final bool notebooksShown;
  final ShortcutBinding? notebooksShortcut;

  /// The rail's width (A · Quiet rail): 36 icons with 10 either side.
  static const double width = 56;

  /// A space's square, and the gap between two.
  static const double itemExtent = 36;
  static const double itemGap = 4;

  @override
  Widget build(BuildContext context) {
    final invitations = this.invitations;
    final streak = this.streak;
    final onAccountPressed = this.onAccountPressed;
    final onStopKeepingOnTop = this.onStopKeepingOnTop;
    final onNotebooks = this.onNotebooks;
    final notebooksShown = onNotebooks != null && this.notebooksShown;
    final call = KapyCallInset.of(context);
    final besideCall =
        call != null &&
        call.extra > 0 &&
        MediaQuery.sizeOf(context).width -
                MediaQuery.paddingOf(context).horizontal >=
            KapyCallInset.maxWidth + 2 * (WindowPane.inset + width);

    Widget destination(
      LibrarySpace destination, {
      required KapyIconData icon,
      required String label,
      String? semanticLabel,
      String? waiting,
      int badge = 0,
    }) => _SpaceItem(
      key: ValueKey('rail-${destination.name}'),
      icon: icon,
      tooltip: [
        [label, ?waiting].join(' · '),
        ?spaceShortcuts[destination]?.keycapLabel,
      ].join('  '),
      selected:
          destination == space &&
          !(notebooksShown && destination == LibrarySpace.notes),
      onPressed: () => onSelected(destination),
      semanticLabel: semanticLabel ?? label,
      badge: badge,
    );

    return FocusTraversalGroup(
      child: Material(
        type: MaterialType.transparency,
        child: SizedBox(
          width: width + MediaQuery.paddingOf(context).left,
          child: SafeArea(
            top: !besideCall,
            minimum: EdgeInsets.only(top: besideCall ? call.system : 0),
            right: false,
            child: Column(
              children: [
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
                            spacing: itemGap,
                            children: [
                              // The mark on top: decoration that drags the
                              // window. The rail starts under the window's
                              // row, or its title bar, and so does the mark.
                              WindowDragArea(
                                child: SizedBox(
                                  key: const ValueKey('rail-mark'),
                                  width: double.infinity,
                                  height: 44,
                                  child: Padding(
                                    padding: const EdgeInsets.only(
                                      top: 12,
                                      bottom: 8,
                                    ),
                                    child: Center(
                                      child: KapyMark(
                                        size: 24,
                                        onDark:
                                            context.palette.brightness ==
                                            Brightness.dark,
                                        excludeFromSemantics: true,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              destination(
                                LibrarySpace.notes,
                                icon: KapyIcons.noteOutlined,
                                label: 'Notes',
                              ),
                              if (onNotebooks case final onNotebooks?)
                                NoteDragHold(
                                  onHeld: onNotebooksHeld ?? onNotebooks,
                                  label: 'Keep holding to open Notebooks',
                                  child: _SpaceItem(
                                    key: const ValueKey('rail-notebooks'),
                                    icon: KapyIcons.notebooksRail,
                                    tooltip: [
                                      'Notebooks',
                                      ?notebooksShortcut?.keycapLabel,
                                    ].join('  '),
                                    selected:
                                        notebooksShown &&
                                        space == LibrarySpace.notes,
                                    onPressed: onNotebooks,
                                    semanticLabel: 'Notebooks',
                                  ),
                                ),
                              if (tasks)
                                destination(
                                  LibrarySpace.tasks,
                                  icon: KapyIcons.checklistRounded,
                                  label: 'Tasks',
                                ),
                              if (calendar)
                                destination(
                                  LibrarySpace.calendar,
                                  icon: KapyIcons.calendarDateOutlined,
                                  label: 'Calendar',
                                ),
                              destination(
                                LibrarySpace.drawings,
                                icon: KapyIcons.drawingsOutlined,
                                label: 'Drawings',
                              ),
                              if (invitations != null)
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
                                  waiting: switch (invitations) {
                                    0 => null,
                                    1 => '1 invitation waiting',
                                    _ => '$invitations invitations waiting',
                                  },
                                  badge: invitations,
                                ),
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
                if (onStopKeepingOnTop != null) ...[
                  _RailOnTop(
                    onPressed: onStopKeepingOnTop,
                    shortcut: onTopShortcut,
                  ),
                  const SizedBox(height: itemGap),
                ],
                if (streak != null && streak.days > 0) ...[
                  StreakMark(
                    key: const ValueKey('rail-streak'),
                    streak: streak,
                  ),
                  const SizedBox(height: 8),
                ],
                _RailSettings(
                  onPressed: onSettingsPressed,
                  shortcut: settingsShortcut,
                  updates: updates,
                ),
                if (onAccountPressed != null) ...[
                  const SizedBox(height: itemGap),
                  AccountAvatar(
                    key: const ValueKey('rail-account'),
                    onPressed: onAccountPressed,
                    extent: AccountAvatar.railExtent,
                    target: itemExtent,
                    user: user,
                    billing: billing,
                    signedOut: signedOut,
                    syncStatus: syncStatus,
                  ),
                ],
                // The circle 16 from the window's foot: 6 round it in its
                // square, 2 here, and the pane's inset of 8 under the rail.
                const SizedBox(height: 2),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The words on the rail: a space's name under its icon, and the streak's
/// run of days under its flame, as [TextRole.label]. A touch rail's tile is
/// 60 wide, a board's metric, so its names keep the 11.5 they fit at.
TextStyle _railLabel(
  Color color, {
  double weight = AppWeight.regular,
  bool touch = false,
}) => touch
    ? chromeStyle(
        size: 11.5,
        line: 14,
        weight: weight,
        color: color,
        tabular: true,
      )
    : TextRole.label.inColor(color, weight: weight, tabular: true);

/// One space on the computer's rail (A · Quiet rail): an 18 icon on a 36
/// square, the square in [DeskRoles.selected] while the list shows the space
/// and [DeskRoles.hover] under the pointer. Its name and keys are the
/// tooltip, and invitations waiting are a count on its corner.
class _SpaceItem extends StatefulWidget {
  const _SpaceItem({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.selected,
    required this.onPressed,
    required this.semanticLabel,
    this.badge = 0,
  });

  final KapyIconData icon;
  final String tooltip;
  final bool selected;
  final VoidCallback onPressed;
  final String semanticLabel;

  /// A count on the square's corner, drawn while it is above zero.
  final int badge;

  @override
  State<_SpaceItem> createState() => _SpaceItemState();
}

class _SpaceItemState extends State<_SpaceItem> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final selected = widget.selected;
    final tile = AnimatedContainer(
      duration: const Duration(milliseconds: 120),
      curve: Curves.easeOutCubic,
      width: SpacesRail.itemExtent,
      height: SpacesRail.itemExtent,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: selected
            ? palette.desk.selected
            : _hovered
            ? palette.desk.hover
            : null,
        borderRadius: BorderRadius.circular(AppRadii.control),
      ),
      child: KapyIcon(
        widget.icon,
        size: 18,
        color: selected ? palette.textPrimary : palette.textSecondary,
      ),
    );
    return Semantics(
      container: true,
      button: true,
      selected: selected,
      label: widget.semanticLabel,
      child: Tooltip(
        message: widget.tooltip,
        excludeFromSemantics: true,
        child: InkWell(
          onTap: widget.onPressed,
          onHover: (value) => setState(() => _hovered = value),
          mouseCursor: SystemMouseCursors.click,
          overlayColor: const WidgetStatePropertyAll(Colors.transparent),
          splashFactory: NoSplash.splashFactory,
          child: ExcludeSemantics(
            child: SizedBox(
              width: SpacesRail.width,
              height: SpacesRail.itemExtent,
              child: Stack(
                clipBehavior: Clip.none,
                alignment: Alignment.center,
                children: [
                  FocusRingTarget(radius: AppRadii.control, child: tile),
                  if (widget.badge > 0)
                    // Its ring 2 in from the rail's edge, 4 over the square,
                    // growing inward so even 99+ keeps to the icon's top
                    // right corner.
                    Positioned(
                      top: -4,
                      right: 2,
                      child: _CountPill(
                        key: ValueKey(
                          '${(widget.key! as ValueKey<String>).value}-badge',
                        ),
                        count: widget.badge,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// How many invitations wait, on a space's corner: 16 tall, white on the
/// waiting red (5:1 in either theme), ringed in the pane's colour so it
/// reads as set into the square.
class _CountPill extends StatelessWidget {
  const _CountPill({super.key, required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 20,
      constraints: const BoxConstraints(minWidth: 20),
      // 3 inside the ring, which the container adds on its own.
      padding: const EdgeInsets.symmetric(horizontal: 3),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: waitingMarker,
        borderRadius: BorderRadius.circular(AppRadii.pill),
        border: Border.all(color: context.palette.sidebarColor, width: 2),
      ),
      child: Text(
        count > 99 ? '99+' : '$count',
        textScaler: TextScaler.noScaling,
        style: chromeStyle(
          size: 10,
          line: 16,
          weight: AppWeight.semibold,
          color: const Color(0xFFFFFFFF),
          tabular: true,
        ),
      ),
    );
  }
}

/// One place on a finger's rail: an icon on a tile with its name under it,
/// the tile in sage while it is open.
class _RailItem extends StatefulWidget {
  const _RailItem({
    super.key,
    required this.icon,
    required this.label,
    required this.selected,
    required this.onPressed,
    this.semanticLabel,
    this.dot = false,
    this.touch = false,
    this.labelScaler,
  });

  final KapyIconData icon;
  final String label;

  /// The size the name is set at, the rail's other names' too ([fitting]);
  /// null sets it at the text size.
  final TextScaler? labelScaler;

  /// The tile's width, its name's room inside it either side.
  static const double width = 60;

  /// One text size for every name in [labels]: the text size, or the
  /// largest at which the longest still fits in a tile, so that no name is
  /// set smaller than the rest.
  static TextScaler fitting(TextScaler scaler, Iterable<String> labels) {
    final style = _railLabel(
      const Color(0x00000000),
      weight: AppWeight.medium,
      touch: true,
    );
    double widest(TextScaler scaler) {
      var widest = 0.0;
      for (final label in labels) {
        final painter = TextPainter(
          text: TextSpan(text: label, style: style),
          textDirection: TextDirection.ltr,
          textScaler: scaler,
          maxLines: 1,
        )..layout();
        widest = math.max(widest, painter.width);
        painter.dispose();
      }
      return widest;
    }

    // Its letters' spacing keeps as the text shrinks, so it takes a step
    // or two to come in under the width.
    final size = style.fontSize!;
    var scaled = scaler.scale(size);
    var fitted = scaler;
    for (var step = 0; step < 4; step++) {
      final wide = widest(fitted);
      if (wide <= width) break;
      scaled *= width / wide;
      fitted = TextScaler.linear(scaled / size);
    }
    return fitted;
  }

  final bool selected;
  final VoidCallback onPressed;
  final String? semanticLabel;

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
      width: _RailItem.width,
      // At the largest text the tile grows taller rather than spill its
      // name, which keeps inside its width.
      constraints: const BoxConstraints(minHeight: 60),
      padding: const EdgeInsets.symmetric(vertical: 6),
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
            mainAxisSize: MainAxisSize.min,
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
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  widget.label,
                  maxLines: 1,
                  softWrap: false,
                  textScaler: widget.labelScaler,
                  style: _railLabel(
                    ink,
                    weight: widget.touch && selected
                        ? AppWeight.medium
                        : AppWeight.regular,
                    touch: widget.touch,
                  ),
                ),
              ),
            ],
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
            width: TouchRail.width,
            child: Center(
              child: FocusRingTarget(radius: AppRadii.control, child: tile),
            ),
          ),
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
  const StreakMark({super.key, required this.streak, this.inline = false});

  final WritingStreak streak;

  /// A phone's Home header: the flame before the bare day count, at the
  /// header's size. A screen reader still hears [describe].
  final bool inline;

  /// How far in from the rail's edges its words keep, at any text size.
  static const double railInset = 4;

  /// The inline mark's flame, the room after it, and its words' style.
  static const double inlineIcon = 14;
  static const double inlineGap = 4;
  static TextStyle inlineStyle(Color color) =>
      TextRole.control.inColor(color, tabular: true, touch: false);

  /// What the mark says after its flame.
  static String words(WritingStreak streak, {bool inline = false}) {
    final days = streak.days;
    return inline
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
            words(streak, inline: inline),
            maxLines: 1,
            softWrap: false,
            style: inline
                ? inlineStyle(ink)
                : TextRole.label.inColor(ink, tabular: true, touch: false),
          );
          return inline
              ? Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: inlineGap,
                  children: [flame, label],
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    flame,
                    const SizedBox(height: 3),
                    // At the largest text the words grow only as far as the
                    // rail is wide, 4 in from each edge.
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: railInset,
                      ),
                      child: FittedBox(fit: BoxFit.scaleDown, child: label),
                    ),
                  ],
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
      child: StreakCard(streak: streak),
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
/// and today ringed. The days are named from the day [streak] was counted
/// on, so a card opened across midnight names the days it fills.
class StreakCard extends StatelessWidget {
  const StreakCard({super.key, required this.streak});

  final WritingStreak streak;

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
    final today = streak.today ?? WritingStreak.dayOf(DateTime.now());
    final days = [
      for (var back = 6; back >= 0; back--) WritingStreak.dateOf(today - back),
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
          boxShadow: palette.menuShadow,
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
                      style: TextRole.row.style(
                        palette,
                        weight: AppWeight.semibold,
                        touch: false,
                      ),
                    ),
                    Text(
                      line(streak),
                      style: TextRole.secondary.style(palette, touch: false),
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
                            style: TextRole.label.style(palette, touch: false),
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
                        color: waitingMarker,
                        diameter: 8,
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

/// The mark the rail carries while the window is kept on top of other apps,
/// which stops it at a click.
class _RailOnTop extends StatelessWidget {
  const _RailOnTop({required this.onPressed, this.shortcut});

  final VoidCallback onPressed;
  final ShortcutBinding? shortcut;

  static const String label = 'Kept on top of other apps';

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final shortcut = this.shortcut;
    return Tooltip(
      message: shortcut == null
          ? '$label\nClick to stop'
          : '$label\nClick to stop · ${shortcut.keycapLabel}',
      child: Semantics(
        container: true,
        button: true,
        label: '$label. Stop keeping on top',
        child: _RailButton(
          key: const ValueKey('rail-on-top'),
          onPressed: onPressed,
          child: Center(
            child: Container(
              width: 24,
              height: 24,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: palette.selectedBackground,
                borderRadius: BorderRadius.circular(AppRadii.control),
              ),
              child: KapyIcon(
                KapyIcons.layersRounded,
                size: 15,
                color: palette.textPrimary,
              ),
            ),
          ),
        ),
      ),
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

  static const double railExtent = 24;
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
  Widget build(BuildContext context) => switch (billing) {
    // Listened to here, not only for the crown: a device waiting for a
    // place has the dot too.
    final billing? when signedOut == null && user != null => ListenableBuilder(
      listenable: billing,
      builder: (context, _) => _build(context),
    ),
    _ => _build(context),
  };

  Widget _build(BuildContext context) {
    final palette = context.palette;
    final user = this.user;
    final name = user == null
        ? ''
        : user.name.isNotEmpty
        ? user.name
        : user.email;
    final waiting =
        this.signedOut == null &&
        user != null &&
        (billing?.deviceWaiting ?? false);
    final status = waiting ? 'Not syncing yet' : _status;
    // Nothing while notes are going where they should, grey while sync
    // waits on the network or a new passphrase, and the theme's error once
    // it needs the reader.
    final dot = switch (syncStatus) {
      _ when waiting => palette.accent,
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
                          CrownedFace(
                            extent: extent,
                            pro: billing.entitlements?.isPro ?? false,
                            child: face,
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
                            diameter: 8,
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
    hoverColor: context.palette.desk.hover,
    highlightColor: Colors.transparent,
    splashFactory: NoSplash.splashFactory,
    mouseCursor: SystemMouseCursors.click,
    child: ExcludeSemantics(
      child: SizedBox.square(dimension: SpacesRail.itemExtent, child: child),
    ),
  );
}

/// A small mark on a control's corner, ringed in the pane's colour under the
/// rail, as Shared's count is, so it reads as set into the control rather
/// than laid over it.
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
      border: Border.all(color: context.palette.sidebarColor, width: 2),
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

  /// A finger's rail keeps its 60 tiles with their names under them.
  static const double width = 76;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final streak = this.streak;
    final labelScaler = _RailItem.fitting(MediaQuery.textScalerOf(context), [
      'Notes',
      'Notebooks',
      if (showKapyAi) 'Kapy AI',
      if (tasks) 'Tasks',
      'Calendar',
    ]);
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
        labelScaler: labelScaler,
      ),
    );
    return FocusTraversalGroup(
      child: Material(
        type: MaterialType.transparency,
        child: Container(
          width: TouchRail.width + MediaQuery.paddingOf(context).left,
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
                            'Notebooks',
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
enum PhoneTab { notes, tasks, calendar }

/// A phone's way around: Notes, Tasks and Calendar along the bottom, the +
/// on its own beside them, and over them [ask], the bar that finds and asks
/// (KAP-1000). A tap or a hold on the + opens [createActions],
/// the desktop's New, unless [onTapPlus] gives a tap its own. Both phones
/// float the same capsule over the tab's [page] (Liquid Glass P1), glass on
/// iOS 26 and later and solid elsewhere, Android's just clear of its own
/// navigation. Scrolling down shrinks it to the open tab and a smaller +, and
/// [ask] slides down between them into one row; scrolling up, or a tap on
/// it, brings it back.
///
/// A sideways swipe on a tab's own page, where [canSwipe] lets it start,
/// turns to the tab beside it in the bar's order: the pages follow the
/// finger, and the bar's selection follows the pages. Along the bar, the
/// selection follows the finger instead, as iOS 26's does, and the pages
/// turn to match.
///
/// The bar moves as liquid glass does, on every phone. The selection
/// springs from tab to tab, stretching the way it goes and magnifying the
/// tabs it passes. The bar and the + spring as they shrink and grow back,
/// drawing a neck between them as they part and meet. A press swells either
/// under the finger, and a fast fling stretches the bar a little. Glass
/// also catches the light: along its rim as the page passes under it, and
/// under a finger. At rest it is P1's bar exactly. Under reduce motion each
/// movement is a quick fade instead.
class PhoneSpaces extends StatefulWidget {
  const PhoneSpaces({
    super.key,
    required this.tab,
    required this.onSelected,
    required this.createActions,
    required this.onCreateAction,
    required this.page,
    this.canSwipe,
    this.showTasks = true,
    this.ask,
    this.onTapPlus,
    this.plusLabel = 'New',
    this.pullBefore,
  });

  final PhoneTab tab;
  final ValueChanged<PhoneTab> onSelected;

  final List<KapyMenuAction> createActions;
  final ValueChanged<String> onCreateAction;

  /// A tab's page as it shows once that tab is open: the open tab's, one
  /// beside it while a swipe brings it in, and Notes', which stays built
  /// under the others so it comes back as it was left.
  final Widget Function(BuildContext context, PhoneTab tab) page;

  /// Whether a sideways swipe that lands at this global position may turn
  /// to the tab beside, as on a tab's own page; null where none does.
  final bool Function(Offset position)? canSwipe;

  /// Whether the build carries Tasks, for its tab.
  final bool showTasks;

  /// The bar that finds and asks, over the tabs at rest and between the open
  /// tab and the + once they shrink; null for none.
  final Widget? ask;

  /// What a tap on the + does instead of opening New, such as Tasks adding a
  /// task, under [plusLabel]; a hold still opens New.
  final VoidCallback? onTapPlus;
  final String plusLabel;

  /// What a swipe right on Notes, the first tab, pulls in: the sidebar.
  final SidePull? pullBefore;

  static const double _barHeight = 62;
  static const double _barLift = 22;
  static const double _plusExtent = 62;
  static const double _plusGap = 19;

  /// The ask bar: 48 tall, 10 over the tabs at rest, and 8 from the open tab
  /// and the + once it has slid down between them.
  static const double askHeight = 48;
  static const double _askGap = 10;
  static const double _askBeside = 8;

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

  /// The shrink and the way back: a spring that passes its mark a little
  /// and settles, the + on a softer one, so it follows a beat behind.
  static final SpringDescription morph = SpringDescription.withDampingRatio(
    mass: 1,
    stiffness: 300,
    ratio: 0.78,
  );
  static final SpringDescription plusMorph = SpringDescription.withDampingRatio(
    mass: 1,
    stiffness: 220,
    ratio: 0.7,
  );

  /// How long each fade takes in place of a movement, under reduce motion,
  /// where it keeps its time rather than being cut short.
  static const Duration quickFade = Duration(milliseconds: 150);

  @override
  State<PhoneSpaces> createState() => _PhoneSpacesState();
}

typedef _BarTab = ({PhoneTab to, KapyIconData icon, String label});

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

  /// How far the bar has shrunk, from 0, full, to 1, the open tab alone,
  /// and the + with it; each springs a little past its mark.
  late final _shrink = AnimationController.unbounded(vsync: this);
  late final _plusShrink = AnimationController.unbounded(vsync: this);

  /// Under reduce motion, what the bar holds fading in once it has changed.
  late final _reveal = AnimationController(
    vsync: this,
    duration: PhoneSpaces.quickFade,
    value: 1,
    animationBehavior: AnimationBehavior.preserve,
  );

  /// Under reduce motion, the selection fading in on the tab it went to,
  /// and out of [_fadedFrom], the tab it left.
  late final _selectionFade = AnimationController(
    vsync: this,
    duration: PhoneSpaces.quickFade,
    value: 1,
    animationBehavior: AnimationBehavior.preserve,
  );
  double _fadedFrom = 0;

  /// How far a swipe has taken the pages from the open tab, in tabs,
  /// positive towards the next.
  final _travel = ValueNotifier<double>(0);

  /// A sideways drag along the bar turns the tabs, the selection following
  /// the finger a tab's [_stride] at a time.
  final _swipe = TabSwipe();
  double _stride = 1;

  /// The open tab's place along the bar: [PhoneSpaces.tab]'s, or once a
  /// swipe or a tap has chosen another, that one's, ahead of it.
  late int _open = _placeOf(widget.tab);

  /// The selection's edges, in tabs along the bar: the one it goes towards
  /// on a stiffer spring than the other, so it stretches the way it goes.
  final _from = _Spring(0, stiffness: 600, damping: 35);
  final _to = _Spring(0, stiffness: 260, damping: 25);

  /// How lively the selection is, from its speed, for the tabs it passes.
  final _lively = _Spring(0, stiffness: 200, damping: 28);

  /// A finger on the bar and on the +, and where, for their swell and glow.
  final _press = _Spring(0, stiffness: 500, damping: 27);
  final _plusPress = _Spring(0, stiffness: 500, damping: 27);
  Offset _pressAt = Offset.zero;
  Offset _plusPressAt = Offset.zero;

  /// A fast fling's stretch, and the light the page sends along the rim
  /// as it passes, from the page's speed, with [_sheenAt] following where
  /// the page has got to.
  final _stretch = _Spring(0, stiffness: 180, damping: 12);
  final _sheen = _Spring(0, stiffness: 60, damping: 15.5);
  double _sheenAt = 0;
  double _speed = 0;
  double _scrolled = 0;

  /// A tab's share of the room from one tab to the next, at the bar's
  /// width as last laid out.
  double _share = 1;

  late final Ticker _ticker = createTicker(_tick);
  Duration _lastTick = Duration.zero;
  final _moved = _Moved();

  List<_BarTab> get _tabs => [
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
  ];

  int _placeOf(PhoneTab tab) =>
      math.max(0, _tabs.indexWhere((item) => item.to == tab));

  bool get _still => MediaQuery.disableAnimationsOf(context);

  @override
  void initState() {
    super.initState();
    _from.jump(_open.toDouble());
    _to.jump(_open + _share);
    _travel.addListener(_wake);
  }

  @override
  void didUpdateWidget(PhoneSpaces oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.tab != oldWidget.tab) _setShrunk(false);
    _setOpen(_placeOf(widget.tab));
  }

  @override
  void dispose() {
    _ticker.dispose();
    _fade.dispose();
    _shrink.dispose();
    _plusShrink.dispose();
    _reveal.dispose();
    _selectionFade.dispose();
    _travel.dispose();
    _moved.dispose();
    _leaving?.dispose();
    super.dispose();
  }

  /// Steps the bar's springs, one frame at a time, until all are at rest.
  void _tick(Duration elapsed) {
    final seconds = ((elapsed - _lastTick).inMicroseconds / 1e6).clamp(
      0.0,
      0.5,
    );
    _lastTick = elapsed;
    final still = _still;
    final at = _open + _travel.value;
    // The edge on the way the selection goes leads, the other trails.
    final ahead = at == _from.value ? _from.velocity > 0 : at > _from.value;
    final (lead, trail) = ahead ? (_to, _from) : (_from, _to);
    lead.tune(600, 35);
    trail.tune(260, 25);
    _from.target = at;
    _to.target = at + _share;
    final speed = _scrolled.abs() / math.max(seconds, 1 / 240);
    _scrolled = 0;
    _speed += (speed - _speed) * 0.35;
    if (_speed < 1) _speed = 0;
    _stretch.target = ((_speed - 1500) / 4000).clamp(0.0, 1.0);
    _sheen.target = (_speed / 2500).clamp(0.0, 1.0);
    if (still) {
      _from.jump(_from.target);
      _to.jump(_to.target);
      _stretch.jump(0);
      _sheen.jump(0);
    }
    for (final spring in [_from, _to, _press, _plusPress, _stretch, _sheen]) {
      spring.step(seconds);
    }
    final pace = (_from.velocity + _to.velocity).abs() / 2;
    _lively.target = still ? 0 : (pace / 3).clamp(0.0, 1.0);
    _lively.step(seconds);
    final springs = [_from, _to, _lively, _press, _plusPress, _stretch, _sheen];
    if (_speed == 0 && springs.every((spring) => spring.resting)) {
      for (final spring in springs) {
        spring.jump(spring.target);
      }
      _ticker.stop();
    }
    _moved.tell();
  }

  /// Something moved that the bar follows: runs its springs from the next
  /// frame.
  void _wake() {
    if (_ticker.isActive) return;
    _lastTick = Duration.zero;
    unawaited(_ticker.start());
  }

  void _setOpen(int place) {
    if (place == _open) return;
    if (_still) {
      _fadedFrom = _open.toDouble();
      _selectionFade.forward(from: 0);
    }
    _open = place;
    _wake();
  }

  void _setShrunk(bool shrunk) {
    final to = shrunk ? 1.0 : 0.0;
    if (_still) {
      if (_shrink.value == to) return;
      _shrink.value = _plusShrink.value = to;
      _reveal.forward(from: 0);
      return;
    }
    _spring(_shrink, to, PhoneSpaces.morph);
    _spring(_plusShrink, to, PhoneSpaces.plusMorph);
  }

  /// Springs [controller] to [to] from where it stands, keeping its speed,
  /// and sets it there exactly once it settles.
  static void _spring(
    AnimationController controller,
    double to,
    SpringDescription spring,
  ) {
    if (controller.value == to && !controller.isAnimating) return;
    unawaited(
      controller
          .animateWith(
            SpringSimulation(spring, controller.value, to, controller.velocity),
          )
          .then((_) => controller.value = to),
    );
  }

  /// A person scrolling a page down shrinks the bar, and scrolling up brings
  /// it back. Sideways rows, such as Pinned, leave it as it is, and so do a
  /// sheet or menu over the page and a screen reader, which reads every tab
  /// where it stands.
  bool _onScroll(UserScrollNotification notification) {
    if (!_follows(notification) || MediaQuery.accessibleNavigationOf(context)) {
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

  /// The page passing under the bar, for the light it sends along the rim
  /// and the stretch of a fast fling.
  bool _onScrolled(ScrollUpdateNotification notification) {
    if (!_follows(notification) || notification.depth != 0) return false;
    final delta = notification.scrollDelta ?? 0;
    _scrolled += delta;
    _sheenAt += delta / 240;
    _wake();
    return false;
  }

  /// Whether the bar follows [notification]: the page's own scrolling up
  /// and down, not a sideways row's or a sheet's over the page.
  static bool _follows(ScrollNotification notification) {
    final from = notification.context;
    return notification.metrics.axis == Axis.vertical &&
        !(from != null && ModalRoute.of(from) is PopupRoute);
  }

  void _dropLeaving() {
    final leaving = _leaving;
    if (leaving == null) return;
    setState(() => _leaving = null);
    leaving.dispose();
  }

  void _select(PhoneTab tab) {
    if (tab != widget.tab && !_still) {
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
    _setOpen(_placeOf(tab));
    _setShrunk(false);
    widget.onSelected(tab);
  }

  /// A swipe has settled on [tab], whose page now stands where the last one
  /// stood.
  void _turned(PhoneTab tab) {
    _setOpen(_placeOf(tab));
    _setShrunk(false);
    widget.onSelected(tab);
  }

  void _pressed(_Spring spring, bool down) {
    spring.target = down ? 1 : 0;
    _wake();
  }

  @override
  Widget build(BuildContext context) {
    final items = _tabs;
    final look = GlassLook.of(context);
    final padding = MediaQuery.paddingOf(context);
    final lift = PhoneSpaces._lift(context);
    final fullHeight =
        PhoneSpaces._barHeight +
        (widget.ask == null ? 0 : PhoneSpaces.askHeight + PhoneSpaces._askGap);
    const shrunkHeight = PhoneSpaces._shrunkHeight + PhoneSpaces._shrunkRise;
    return BackdropGroup(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        extendBody: true,
        body: Stack(
          fit: StackFit.expand,
          children: [
            NotificationListener<ScrollUpdateNotification>(
              onNotification: _onScrolled,
              child: NotificationListener<UserScrollNotification>(
                onNotification: _onScroll,
                child: RepaintBoundary(
                  key: _page,
                  child: PhoneBarRoom(
                    height: fullHeight + lift,
                    child: TabPages<PhoneTab>(
                      tabs: [for (final item in items) item.to],
                      open: widget.tab,
                      kept: PhoneTab.notes,
                      builder: widget.page,
                      onTurn: _turned,
                      canStart: widget.canSwipe,
                      travel: _travel,
                      swipe: _swipe,
                      pullBefore: widget.pullBefore,
                    ),
                  ),
                ),
              ),
            ),
            if (_leaving case final leaving?)
              IgnorePointer(
                child: ClipRect(
                  clipper: _Below(
                    MediaQuery.paddingOf(context).top + PhoneTitleBar.height,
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
        bottomNavigationBar: Stack(
          clipBehavior: Clip.none,
          children: [
            AnimatedBuilder(
              animation: _shrink,
              builder: (context, edge) => Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                height:
                    PhoneBarEdge.shoulder +
                    lift +
                    fullHeight +
                    (shrunkHeight - fullHeight) * _shrink.value,
                child: edge!,
              ),
              child: PhoneBarEdge(
                ground: context.palette.sidebarColor,
                navigation: true,
              ),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(
                PhoneSpaces._sideMargin(padding.left),
                0,
                PhoneSpaces._sideMargin(padding.right),
                lift,
              ),
              child: SizedBox(
                height: fullHeight,
                child: LayoutBuilder(
                  builder: (context, constraints) => AnimatedBuilder(
                    animation: Listenable.merge([
                      _shrink,
                      _plusShrink,
                      _reveal,
                      _selectionFade,
                      _moved,
                    ]),
                    builder: (context, _) => _buildBar(
                      look,
                      items,
                      constraints.maxWidth -
                          PhoneSpaces._plusExtent -
                          PhoneSpaces._plusGap,
                      constraints.maxWidth,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// The bar and its + at their point between full, [full] wide, and
  /// shrunk to the open tab, in a row [row] wide.
  Widget _buildBar(
    GlassLook look,
    List<_BarTab> items,
    double full,
    double row,
  ) {
    final still = _still;
    final t = _shrink.value;
    final plusT = _plusShrink.value;
    double between(double a, double b, double t) => a + (b - a) * t;
    final height = between(
      PhoneSpaces._barHeight,
      PhoneSpaces._shrunkHeight,
      t,
    );
    final plusExtent = between(
      PhoneSpaces._plusExtent,
      PhoneSpaces._shrunkHeight,
      plusT,
    );
    final width = between(full, PhoneSpaces._shrunkWidth, t);
    final open = items[_open.clamp(0, items.length - 1)];
    // Each tab's room, and how much of the way to the next tab it fills.
    final tabWidth = (full - 8 - 2 * (items.length - 1)) / items.length;
    final step = tabWidth + 2;
    _stride = step;
    if (tabWidth / step != _share) {
      _share = tabWidth / step;
      if (!_ticker.isActive) _to.jump(_from.value + _share);
    }
    final reveal = Curves.easeOut.transform(_reveal.value);
    final glassy = look == GlassLook.glass;
    final swell = still ? 0.0 : 0.04 * _press.value;
    final stretch = _stretch.value;
    final light = GlassLight(
      sheen: glassy && !still ? _sheen.value : 0,
      sheenAt: 0.5 + 0.38 * math.sin(_sheenAt),
      glow: _press.value.clamp(0.0, 1.0),
      glowAt: _pressAt,
    );
    // The neck between the bar and the + while they part or meet: thick
    // while they are close and the bar's end moves fast, gone past 60 apart.
    final gap = row - plusExtent - width;
    final pull = still
        ? 0.0
        : (_shrink.velocity.abs() * (full - PhoneSpaces._shrunkWidth) / 900)
              .clamp(0.0, 1.0);
    final neck = pull * (1 - ((gap - 19) / 41).clamp(0.0, 1.0));
    final bar = FloatingGlass(
      key: const ValueKey('phone-bar'),
      role: GlassRole.bar,
      look: look,
      light: light,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (t < 1)
            IgnorePointer(
              ignoring: t > 0,
              child: Opacity(
                opacity: (1 - 2 * t).clamp(0, 1) * reveal,
                child: OverflowBox(
                  alignment: Alignment.centerLeft,
                  minWidth: full,
                  maxWidth: full,
                  minHeight: PhoneSpaces._barHeight,
                  maxHeight: PhoneSpaces._barHeight,
                  child: Padding(
                    padding: const EdgeInsets.all(4),
                    child: Stack(
                      children: [
                        ..._selection(look, step, tabWidth),
                        Row(
                          spacing: 2,
                          children: [
                            for (final (index, item) in items.indexed)
                              Expanded(
                                child: _BarItem(
                                  key: ValueKey('bar-${item.to.name}'),
                                  look: look,
                                  icon: item.icon,
                                  label: item.label,
                                  selected: index == _open,
                                  near: _near(index, step),
                                  magnify: still
                                      ? 1
                                      : 1 +
                                            0.12 *
                                                _near(index, step) *
                                                _lively.value,
                                  onPressed: () => _select(item.to),
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          if (t > 0)
            Opacity(
              opacity: (2 * t - 1).clamp(0, 1) * reveal,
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
    );
    final ask = widget.ask;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        if (ask != null)
          Positioned(
            key: const ValueKey('phone-ask-place'),
            left: between(0, width + PhoneSpaces._askBeside, t),
            right: between(0, plusExtent + PhoneSpaces._askBeside, t),
            bottom: between(
              PhoneSpaces._barHeight + PhoneSpaces._askGap,
              PhoneSpaces._shrunkRise,
              t,
            ),
            height: PhoneSpaces.askHeight,
            // Over the tabs at rest, the ask bar is the highest thing here,
            // so toasts keep above it.
            child: ToastClearance(child: ask),
          ),
        if (neck > 0.01)
          Positioned(
            key: const ValueKey('phone-bar-neck'),
            left: width - height / 2,
            bottom: PhoneSpaces._shrunkRise * t,
            width: gap + height / 2 + plusExtent / 2,
            height: height,
            child: GlassNeck(
              look: look,
              start: height,
              end: plusExtent,
              strength: neck,
            ),
          ),
        Positioned(
          key: _bar,
          left: 0,
          bottom: PhoneSpaces._shrunkRise * t,
          width: width,
          height: height,
          child: TabSwipeArea(
            swipe: _swipe,
            stride: () => _stride,
            child: Transform(
              // A press swells it round the finger; a fast fling draws it up a
              // little from its foot.
              alignment: Alignment(
                width > 0 ? (_pressAt.dx / width * 2 - 1).clamp(-1, 1) : 0,
                1,
              ),
              transform: Matrix4.diagonal3Values(
                1 + swell - 0.015 * stretch,
                1 + swell + 0.05 * stretch,
                1,
              ),
              child: Listener(
                onPointerDown: (event) {
                  _pressAt = event.localPosition;
                  _pressed(_press, true);
                },
                onPointerUp: (_) => _pressed(_press, false),
                onPointerCancel: (_) => _pressed(_press, false),
                child: RepaintBoundary(child: bar),
              ),
            ),
          ),
        ),
        Positioned(
          key: const ValueKey('phone-new-place'),
          right: 0,
          bottom: PhoneSpaces._shrunkRise * plusT,
          width: plusExtent,
          height: plusExtent,
          // The + reaches as high as anything here, so toasts keep above it.
          child: ToastClearance(
            child: Transform.scale(
              scale: still ? 1 : 1 + 0.08 * _plusPress.value,
              child: Listener(
                onPointerDown: (event) {
                  _plusPressAt = event.localPosition;
                  _pressed(_plusPress, true);
                },
                onPointerUp: (_) => _pressed(_plusPress, false),
                onPointerCancel: (_) => _pressed(_plusPress, false),
                child: Builder(
                  builder: (context) => _PlusButton(
                    key: const ValueKey('phone-new'),
                    label: widget.plusLabel,
                    look: look,
                    light: GlassLight(
                      glow: _plusPress.value.clamp(0.0, 1.0),
                      glowAt: _plusPressAt,
                    ),
                    extent: plusExtent,
                    iconSize: between(26, 22, plusT),
                    onPressed:
                        widget.onTapPlus ?? () => _showCreateMenu(context),
                    onLongPress: () {
                      Haptics.held();
                      _showCreateMenu(context);
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// How near the selection's middle is to the tab at [index], from 1, on
  /// it, to 0, a whole tab or more away.
  double _near(int index, double step) {
    final middle = (_from.value + _to.value) / 2;
    final near = 1 - (middle - index - _share / 2).abs();
    // A hair either way is the selection at rest, on a tab or off it.
    return near < 1e-3 ? 0 : (near > 1 - 1e-3 ? 1 : near);
  }

  /// The open tab's lighter capsule, [step] from one tab to the next and
  /// [tabWidth] wide at rest: stretched the way it goes and a little lower
  /// for it, and under reduce motion fading from the tab it left instead.
  List<Widget> _selection(GlassLook look, double step, double tabWidth) {
    Widget capsule(double left, double right, {double opacity = 1}) {
      final width = math.max(right - left, tabWidth * 0.8);
      final stretched = (width / tabWidth - 1).clamp(0.0, 1.0);
      final height = 54 * (1 - 0.1 * stretched);
      return Positioned(
        left: (left + right) / 2 - width / 2,
        top: (54 - height) / 2,
        width: width,
        height: height,
        child: Opacity(
          opacity: opacity,
          child: FloatingGlass(
            key: opacity == 1 ? const ValueKey('bar-open') : null,
            role: GlassRole.selected,
            look: look,
            child: const SizedBox.expand(),
          ),
        ),
      );
    }

    final fade = _selectionFade.value;
    return [
      if (fade < 1)
        capsule(
          _fadedFrom * step,
          _fadedFrom * step + tabWidth,
          opacity: 1 - fade,
        ),
      capsule(_from.value * step, _to.value * step, opacity: fade),
    ];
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
/// capsule, brighter as the selection nears it and magnified by [magnify]
/// as the selection passes.
class _BarItem extends StatelessWidget {
  const _BarItem({
    super.key,
    required this.look,
    required this.icon,
    required this.label,
    required this.selected,
    required this.near,
    required this.magnify,
    required this.onPressed,
  });

  final GlassLook look;
  final KapyIconData icon;
  final String label;
  final bool selected;

  /// How near the selection is, from 0 to 1, on it.
  final double near;
  final double magnify;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final ink = look == GlassLook.outlined
        ? palette.textPrimary
        : Color.lerp(palette.textSecondary, palette.textPrimary, near)!;
    final weight = selected ? AppWeight.semibold : AppWeight.medium;
    final face = Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        KapyIcon(icon, size: 21, color: ink),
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
      label: label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onPressed,
        child: ExcludeSemantics(
          child: SizedBox(
            height: 54,
            child: magnify == 1
                ? face
                : Transform.scale(scale: magnify, child: face),
          ),
        ),
      ),
    );
  }
}

/// A value that follows its [target] the way a spring would, stepped frame
/// by frame with the bar's own ticker.
class _Spring {
  _Spring(this.value, {required this.stiffness, required this.damping})
    : target = value;

  double value;
  double target;
  double velocity = 0;
  double stiffness;
  double damping;

  bool get resting => (value - target).abs() < 1e-3 && velocity.abs() < 1e-2;

  void tune(double stiffness, double damping) {
    this.stiffness = stiffness;
    this.damping = damping;
  }

  void jump(double to) {
    value = target = to;
    velocity = 0;
  }

  /// [seconds] further on, in steps short enough to stay steady.
  void step(double seconds) {
    if (resting) return jump(target);
    var left = seconds;
    while (left > 0) {
      final h = math.min(left, 1 / 240);
      velocity += (-stiffness * (value - target) - damping * velocity) * h;
      value += velocity * h;
      left -= h;
    }
  }
}

/// Tells the bar its springs have moved, once a frame.
class _Moved extends ChangeNotifier {
  void tell() => notifyListeners();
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
    this.light,
    required this.onPressed,
    this.onLongPress,
  });

  final String label;

  /// How the phone's bar floats it; null on the rail.
  final GlassLook? look;

  /// The light under a finger on the bar's.
  final GlassLight? light;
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
      enableFeedback: false,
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
          light: light,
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
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(AppRadii.surface),
                  boxShadow: palette.menuShadow,
                ),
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
                                  ? () =>
                                        Navigator.of(context).pop(action.value)
                                  : null,
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(
                                  minHeight: 44,
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 4,
                                  ),
                                  child: Row(
                                    spacing: 10,
                                    children: [
                                      if (action.icon case final icon?)
                                        KapyIcon(
                                          icon,
                                          size: 18,
                                          color: palette.textSecondary,
                                        ),
                                      Expanded(
                                        child: Text(
                                          action.label,
                                          style: TextRole.control.style(
                                            palette,
                                            touch: true,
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
