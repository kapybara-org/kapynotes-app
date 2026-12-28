import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/semantics.dart'
    show CustomSemanticsAction, SemanticsService;
import 'package:flutter/services.dart'
    show HardwareKeyboard, KeyDownEvent, KeyEvent, LogicalKeyboardKey;
import 'package:material_ui/material_ui.dart';

import '../core/escape_key.dart';
import '../core/platform.dart';
import '../core/theme.dart';
import '../data/folders.dart' show NotebookLook;
import 'chrome_capsule.dart';
import 'context_menu.dart';
import 'glass_motion.dart';
import 'editor_panes.dart' show NoteDragData, NoteDragFeedback;
import 'notebook_cover.dart' show NotebookMark;

/// Whether the click under way asks for a tab behind the one in front:
/// ⌘-click on a Mac and Ctrl-click elsewhere, as a browser opens a link.
bool clickOpensTabBehind() {
  final keyboard = HardwareKeyboard.instance;
  return AppPlatform.isMacOS
      ? keyboard.isMetaPressed
      : keyboard.isControlPressed;
}

/// What a tab opens on a right-click, the menu key or Shift+F10 for a note of
/// its own: that note's own menu, the one its row in the notes list has, with
/// the tab's own lines in [own] under it, keyed by [ownKey]. [openToSide] is
/// Open to the side, where the tab has it. It answers which of [own] was
/// picked, and does what the note's own lines name itself.
typedef TabNoteMenu =
    Future<String?> Function(
      BuildContext context,
      NoteTab tab,
      Offset at,
      List<List<KapyMenuAction>> own,
      String Function(String value) ownKey,
      VoidCallback? openToSide,
    );

/// One open note on the tab row.
@immutable
class NoteTab {
  const NoteTab({
    required this.id,
    required this.title,
    required this.icon,
    this.cover,
    this.pinned,
    this.listedUnder,
    this.noteId,
    this.fileable = false,
  });

  final String id;
  final String title;

  /// The rail's icon for where the note lives: Notes, Drawings or Shared.
  final KapyIconData icon;

  /// The cover of the notebook the tab shows, or its note is in, shown in
  /// [icon]'s place (KAP-1008).
  final NotebookLook? cover;

  /// Whether one of a day's tabs is pinned, which puts a pin in its icon's
  /// place. Null for a tab that isn't one of a day's, which has no pin.
  final bool? pinned;

  /// Where the list shows the tab's note, where that isn't under the day
  /// whose row holds it, muted after the title: "Fri 4" or [pinnedPlace].
  final String? listedUnder;

  /// [listedUnder] for a note the list keeps under Pinned, which a tab short
  /// of room shows as a pin.
  static const pinnedPlace = 'Pinned';

  /// The note the tab holds on its own, which dragging the tab to the editor
  /// opens in a pane. Null for a folder, or notes side by side in one tab.
  final String? noteId;

  /// Whether a folder files the tab's note when the tab is let go on it, as
  /// Move to folder… does. Only a tab with a note of its own can be.
  final bool fileable;
}

/// The page header's second row: the open notes, one tab each, and + after
/// them for a new note in a new tab.
///
/// A tab is never squeezed. Its title shows in full up to [maxLabelWidth],
/// and a tab that does not fit folds into "N more", the least recently used
/// first and a pinned one of a day's last, so the row never scrolls and never
/// shrinks a tab to nothing. The active tab never folds, and + always has
/// room.
///
/// A tab drags along the row, a mark showing where it lands, or moves a place
/// with Shift and ⌘ (Ctrl elsewhere) and the arrow keys while it has the
/// keyboard, or with a screen reader's Move tab left and Move tab right.
/// A pinned tab stays among the pinned and any other among the rest: a drop
/// across that line lands at the end of its own side. Taken off the row and
/// let go on a folder, a tab files its note there and stays where it is.
/// A folded tab moves only once it is back on the row.
class NoteTabRow extends StatefulWidget {
  const NoteTabRow({
    super.key,
    required this.tabs,
    required this.activeId,
    required this.recentIds,
    required this.onSelect,
    required this.onClose,
    required this.onCloseOthers,
    this.onPin,
    this.onMove,
    this.onOpenToSide,
    this.noteMenu,
    this.closeShortcut,
    this.onNew,
    this.newShortcut,
  });

  /// The widest a title gets before it is cut short.
  static const double maxLabelWidth = 160;

  /// The narrowest the tabs of a folded row go: the open note's icon, the
  /// count and ⌄, with the title cut to nothing.
  static const double foldedMinWidth = 4 + 8 + 14 + 6 + 6 + 18 + 6 + 14 + 6 + 4;

  /// How much of the open note's title a folded row keeps before the right
  /// end gives up any more, as "Today" or "Lisbo…".
  static const double foldedTitle = 40;

  /// The room the row keeps for its tabs as the right end gives way:
  /// folded, the open note's icon, [foldedTitle] of its title, the count
  /// and ⌄; else the open tab with a [title] that wide, "+N" while [others]
  /// are open, and +.
  static double leastWidth({
    required bool folded,
    double title = minLabelWidth,
    bool others = false,
  }) => folded
      ? foldedMinWidth + foldedTitle
      : 2 * _inset +
            _TabChip.widthFor(title) +
            (others ? _gap + _MoreButton.widthFor(_countWidth) : 0) +
            _newGap +
            CapsuleButton.width;

  /// About as wide as "+N" is for a count under ten.
  static const double _countWidth = 24;

  /// The narrowest the other tabs' titles shorten to before they fold into
  /// "+N", as "Launch…".
  static const double minLabelWidth = 48;

  /// The capsule's padding at each end.
  static const double _inset = 4;
  static const double _gap = 2;

  /// The hairline before + and the room either side of it.
  static const double _newGap = 5;

  final List<NoteTab> tabs;
  final String? activeId;

  /// The ids of [tabs], most recently used first: the order they keep their
  /// place on the row in.
  final List<String> recentIds;
  final ValueChanged<String> onSelect;
  final ValueChanged<String> onClose;
  final ValueChanged<String> onCloseOthers;

  /// Pins one of a day's tabs, or with pin false unpins it.
  final void Function(String id, {required bool pin})? onPin;

  /// Moves a tab: [to] is the place the tab [id] takes in [tabs] once it has
  /// left its own, and returns whether the tab moved. Null leaves the tabs
  /// where they are.
  final bool Function(String id, int to)? onMove;

  /// Opens the note of the tab [id] beside the note in front, in a pane of
  /// its own, as Alt with a click or Enter does. Offered for the tabs that
  /// hold a note of their own but the one in front. Null leaves it out.
  final ValueChanged<String>? onOpenToSide;

  /// The menu a tab with a note of its own opens: the note's, then the tab's.
  /// Null leaves the tab's own lines alone in its menu.
  final TabNoteMenu? noteMenu;

  /// The keys that close the active tab, as a keycap prints them.
  final String? closeShortcut;

  /// + : a new note in a new tab at the end of the row. Null shows no +.
  final VoidCallback? onNew;

  /// The keys that do what + does, as a keycap prints them.
  final String? newShortcut;

  static TextStyle _labelStyle(Color color, {bool open = false}) =>
      TextRole.secondary.inColor(
        color,
        weight: open ? AppWeight.medium : AppWeight.regular,
        touch: false,
      );

  /// The muted " · Fri 4" or " · Pinned" after the title of a tab whose
  /// note the list shows elsewhere than under the day.
  static String? _listedText(NoteTab tab) => switch (tab.listedUnder) {
    final place? => ' · $place',
    null => null,
  };

  static TextStyle _moreStyle(Color color) => TextRole.secondary.inColor(
    color,
    weight: AppWeight.medium,
    tabular: true,
    touch: false,
  );

  @override
  State<NoteTabRow> createState() => _NoteTabRowState();
}

/// A tab being dragged: along the row, or as the note it holds to the editor,
/// where it opens beside a pane, never in one's place, or to a folder, which
/// files it. A tab with no note of its own carries none, so no pane or folder
/// takes it.
class _TabDrag extends NoteDragData {
  _TabDrag(this.tab)
    : super(
        noteId: tab.noteId ?? '',
        title: tab.title,
        beside: true,
        fileable: [if (tab.fileable && tab.noteId != null) tab.noteId!],
      );

  final NoteTab tab;
}

class _OpenToSideIntent extends Intent {
  const _OpenToSideIntent();
}

class _ShowMenuIntent extends Intent {
  const _ShowMenuIntent();
}

class _MoveTabIntent extends Intent {
  const _MoveTabIntent(this.by);

  final int by;
}

class _NoteTabRowState extends State<NoteTabRow> {
  /// Where the drop mark sits, from the row's left edge: the place the tab
  /// being dragged would land. Null while none is dragged, or where it would
  /// stay put.
  double? _mark;

  /// Whether a tab is being dragged: no other tab lights up under the
  /// pointer, so the mark alone shows where it would land.
  bool _dragging = false;

  /// The tab being dragged: the open one carries its own chip, faded with
  /// it, rather than the lens.
  String? _held;

  /// Where in the tab the pointer took hold of it, and where the pointer is
  /// now: the copy and the place it would take both follow from them.
  Offset _grab = Offset.zero;
  final ValueNotifier<Offset> _pointer = ValueNotifier(Offset.zero);

  /// Where the open tab's glass is on its way, and how lively it is: the
  /// tabs it passes over swell under it.
  final _lens = ValueNotifier<_Lens>((centre: 0, live: 0));

  @override
  void dispose() {
    _lens.dispose();
    _pointer.dispose();
    super.dispose();
  }

  Rect _bounds() {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return Rect.zero;
    return box.localToGlobal(Offset.zero) & box.size;
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final tabs = widget.tabs;
    Widget foldedRow() {
      final activeId = widget.activeId;
      return Align(
        alignment: Alignment.centerLeft,
        widthFactor: 1,
        heightFactor: 1,
        child: FadesUnder(
          child: _FoldedTabs(
            open: tabs.firstWhere(
              (tab) => tab.id == activeId,
              orElse: () => tabs.first,
            ),
            tabs: tabs,
            onSelect: widget.onSelect,
            onClose: widget.onClose,
            onCloseOthers: activeId == null
                ? null
                : () => widget.onCloseOthers(activeId),
          ),
        ),
      );
    }

    if (RowFold.of(context) && tabs.isNotEmpty) return foldedRow();
    final base = DefaultTextStyle.of(context).style;
    final scaler = MediaQuery.textScalerOf(context);

    double textWidth(String text, TextStyle style) {
      final painter = TextPainter(
        text: TextSpan(text: text, style: base.merge(style)),
        textDirection: TextDirection.ltr,
        textScaler: scaler,
        maxLines: 1,
      )..layout();
      final width = painter.width;
      painter.dispose();
      return width;
    }

    final labelStyle = NoteTabRow._labelStyle(palette.textPrimary);
    final openStyle = NoteTabRow._labelStyle(palette.textPrimary, open: true);
    final titles = {
      for (final tab in tabs)
        tab.id: textWidth(
          tab.title,
          tab.id == widget.activeId ? openStyle : labelStyle,
        ),
    };
    final days = {
      for (final tab in tabs)
        if (NoteTabRow._listedText(tab) case final day?)
          tab.id: textWidth(day, labelStyle),
    };
    final onNew = widget.onNew;
    final onMove = widget.onMove;

    return LayoutBuilder(
      builder: (context, constraints) {
        // The other tabs' titles shorten to [cap] before any of them folds,
        // and the open tab's to [openCap] only once it is alone with no room.
        var cap = NoteTabRow.maxLabelWidth;
        var openCap = NoteTabRow.maxLabelWidth;
        double labelOf(NoteTab tab, {required bool short}) =>
            titles[tab.id]!
                .clamp(0.0, tab.id == widget.activeId ? openCap : cap)
                .toDouble() +
            (short && tab.listedUnder == NoteTab.pinnedPlace
                ? _PinnedMark.width
                : days[tab.id] ?? 0);
        final room =
            constraints.maxWidth -
            2 * NoteTabRow._inset -
            (onNew == null ? 0 : NoteTabRow._newGap + CapsuleButton.width);
        double usedBy(List<NoteTab> shown, {required bool short}) =>
            shown.fold(
              0.0,
              (sum, tab) => sum + _TabChip.widthFor(labelOf(tab, short: short)),
            ) +
            NoteTabRow._gap * (shown.length - 1);
        // Short of room, "· Pinned" gives its width back as a pin, before
        // any tab folds away.
        final short = usedBy(tabs, short: false) > room;
        double label(NoteTab tab) => labelOf(tab, short: short);
        double used(List<NoteTab> shown) => usedBy(shown, short: short);

        final shown = [...tabs];
        while (used(shown) > room && cap > NoteTabRow.minLabelWidth) {
          cap = math.max(NoteTabRow.minLabelWidth, cap - 8);
        }
        if (used(shown) > room) {
          final more =
              NoteTabRow._gap +
              _MoreButton.widthFor(
                textWidth(
                  '+${tabs.length}',
                  NoteTabRow._moreStyle(palette.textSecondary),
                ),
              );
          final pinned = {
            for (final tab in tabs)
              if (tab.pinned == true) tab.id,
          };
          for (final id in [
            ...widget.recentIds.reversed.where((id) => !pinned.contains(id)),
            ...widget.recentIds.reversed.where(pinned.contains),
          ]) {
            if (shown.length == 1 || used(shown) + more <= room) break;
            if (id != widget.activeId) {
              shown.removeWhere((tab) => tab.id == id);
            }
          }
        }
        final folded = [
          for (final tab in tabs)
            if (!shown.contains(tab)) tab,
        ];
        // Narrower still, the open tab's title gives way, then "+N".
        double moreWidth() => folded.isEmpty
            ? 0
            : NoteTabRow._gap +
                  _MoreButton.widthFor(
                    textWidth(
                      '+${folded.length}',
                      NoteTabRow._moreStyle(palette.textSecondary),
                    ),
                  );
        // Short even of "Launch…" and the count, the row folds as a
        // scrolled one does: the open note's name, the count and ⌄.
        final over = used(shown) + moreWidth() - room;
        if (over > 0 && shown.length == 1) {
          final whole = titles[shown.single.id]!;
          openCap = math.max(
            math.min(whole, NoteTabRow.minLabelWidth),
            math.min(whole, openCap) - over,
          );
          if (used(shown) + moreWidth() > room) return foldedRow();
        }
        double chip(NoteTab tab) => _TabChip.widthFor(label(tab));

        // Pinned tabs come first, and a tab stays among its own.
        int rank(NoteTab tab) => tab.pinned == true ? 0 : 1;

        // The places [tab] may take among the tabs shown without it: place 0
        // is before the first of them and place n after the nth.
        ({List<NoteTab> others, int at, int low, int high}) placeOf(
          NoteTab tab,
        ) {
          final others = [
            for (final other in shown)
              if (other != tab) other,
          ];
          final next = others.indexWhere((other) => rank(other) > rank(tab));
          return (
            others: others,
            at: shown.indexOf(tab),
            low: others.lastIndexWhere((other) => rank(other) < rank(tab)) + 1,
            high: next < 0 ? others.length : next,
          );
        }

        bool moveTo(NoteTab tab, int place) {
          final (:others, :at, :low, :high) = placeOf(tab);
          final to = place.clamp(low, high);
          if (onMove == null || at < 0 || to == at) return false;
          final rest = [
            for (final other in tabs)
              if (other != tab) other,
          ];
          return onMove(
            tab.id,
            to == 0
                ? rest.indexOf(others.first)
                : rest.indexOf(others[to - 1]) + 1,
          );
        }

        void moveBy(NoteTab tab, int by) {
          final at = shown.indexOf(tab);
          if (!moveTo(tab, at + by)) return;
          unawaited(
            SemanticsService.sendAnnouncement(
              View.of(context),
              'Moved to ${at + by + 1} of ${shown.length}',
              TextDirection.ltr,
            ),
          );
        }

        double leftOf(NoteTab tab) {
          var left = NoteTabRow._inset;
          for (final other in shown) {
            if (other == tab) break;
            left += chip(other) + NoteTabRow._gap;
          }
          return left;
        }

        // The tab being dragged as the row shows it now, found by its id: the
        // page builds its tabs anew whenever it rebuilds, a drag or not.
        NoteTab? held(DragTargetDetails<_TabDrag> details) {
          for (final tab in shown) {
            if (tab.id == details.data.tab.id) return tab;
          }
          return null;
        }

        // The place the tab being dragged would take: after as many of the
        // other tabs as have their middle before its own. Null where it
        // would stay put.
        int? placeAt(DragTargetDetails<_TabDrag> details) {
          final tab = held(details);
          if (tab == null) return null;
          final (:others, :at, :low, :high) = placeOf(tab);
          final box = this.context.findRenderObject() as RenderBox;
          final middle =
              box.globalToLocal(details.offset).dx - _grab.dx + chip(tab) / 2;
          final place = others
              .where((other) => leftOf(other) + chip(other) / 2 < middle)
              .length
              .clamp(low, high);
          return place == at ? null : place;
        }

        // Where the mark goes: in the middle of the gap before the tab the
        // dragged one would take the place of, or after the last, in the
        // middle of the gap to "N more" or +, whichever follows.
        double? markAt(DragTargetDetails<_TabDrag> details) {
          final place = placeAt(details);
          if (place == null) return null;
          final others = placeOf(held(details)!).others;
          return place < others.length
              ? leftOf(others[place]) - NoteTabRow._gap / 2
              : leftOf(others.last) +
                    chip(others.last) +
                    (folded.isNotEmpty || onNew == null
                            ? NoteTabRow._gap
                            : NoteTabRow._newGap) /
                        2;
        }

        return Semantics(
          container: true,
          explicitChildNodes: true,
          label: 'Open notes',
          // The whole room takes a drop, so a tab let go past the capsule's
          // end still lands last.
          child: DragTarget<_TabDrag>(
            onMove: (details) {
              final mark = markAt(details);
              if (mark != _mark) setState(() => _mark = mark);
            },
            onLeave: (_) => setState(() => _mark = null),
            onAcceptWithDetails: (details) {
              setState(() => _mark = null);
              final tab = held(details);
              if (tab == null) return;
              if (placeAt(details) case final place?) {
                moveTo(tab, place);
              } else {
                widget.onSelect(tab.id);
              }
            },
            builder: (context, _, _) => SizedBox(
              width: constraints.hasBoundedWidth ? constraints.maxWidth : null,
              child: Align(
                alignment: Alignment.centerLeft,
                widthFactor: constraints.hasBoundedWidth ? null : 1,
                heightFactor: 1,
                // Narrower than even an open tab with no title, it is cut
                // off rather than scaled.
                child: UnconstrainedBox(
                  alignment: Alignment.centerLeft,
                  constrainedAxis: Axis.vertical,
                  clipBehavior: Clip.hardEdge,
                  child: FadesUnder(
                    child: ChromeCapsule(
                      padding: EdgeInsets.zero,
                      anchor: Alignment.centerLeft,
                      room: constraints.hasBoundedWidth
                          ? constraints.maxWidth
                          : null,
                      child: Stack(
                        children: [
                          if (shown.indexWhere(
                                (tab) => tab.id == widget.activeId,
                              )
                              case final at
                              when at >= 0 &&
                                  !(_dragging && _held == widget.activeId))
                            Positioned.fill(
                              child: _TabLens(
                                lens: _lens,
                                left:
                                    NoteTabRow._inset +
                                    [
                                      for (final tab in shown.take(at))
                                        chip(tab) + NoteTabRow._gap,
                                    ].fold(0.0, (sum, width) => sum + width),
                                width: chip(shown[at]),
                              ),
                            ),
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: NoteTabRow._inset,
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                for (final (index, tab) in shown.indexed) ...[
                                  if (index > 0)
                                    const SizedBox(width: NoteTabRow._gap),
                                  _Magnified(
                                    lens: _lens,
                                    centre: leftOf(tab) + chip(tab) / 2,
                                    width: chip(tab),
                                    child: _TabChip(
                                      key: ValueKey('note-tab-${tab.id}'),
                                      tab: tab,
                                      labelWidth: label(tab),
                                      short: short,
                                      cut:
                                          titles[tab.id]! >
                                          NoteTabRow.maxLabelWidth,
                                      active: tab.id == widget.activeId,
                                      onSelect: () => widget.onSelect(tab.id),
                                      onClose: () => widget.onClose(tab.id),
                                      onCloseOthers: () =>
                                          widget.onCloseOthers(tab.id),
                                      closeShortcut: tab.id == widget.activeId
                                          ? widget.closeShortcut
                                          : null,
                                      onPin: switch ((
                                        tab.pinned,
                                        widget.onPin,
                                      )) {
                                        (final pinned?, final onPin?) =>
                                          () => onPin(tab.id, pin: !pinned),
                                        _ => null,
                                      },
                                      onOpenToSide:
                                          tab.noteId != null &&
                                              tab.id != widget.activeId &&
                                              widget.onOpenToSide != null
                                          ? () => widget.onOpenToSide!(tab.id)
                                          : null,
                                      noteMenu: widget.noteMenu,
                                      drag: onMove == null
                                          ? null
                                          : _TabDrag(tab),
                                      dragging: _dragging,
                                      dragBounds: _bounds,
                                      pointer: _pointer,
                                      onDragStart: (grab, pointer) =>
                                          setState(() {
                                            _grab = grab;
                                            _pointer.value = pointer;
                                            _dragging = true;
                                            _held = tab.id;
                                          }),
                                      onDragEnd: () => setState(() {
                                        _dragging = false;
                                        _held = null;
                                        _mark = null;
                                      }),
                                      onMoveLeft:
                                          onMove != null &&
                                              index > placeOf(tab).low
                                          ? () => moveBy(tab, -1)
                                          : null,
                                      onMoveRight:
                                          onMove != null &&
                                              index < placeOf(tab).high
                                          ? () => moveBy(tab, 1)
                                          : null,
                                    ),
                                  ),
                                ],
                                if (folded.isNotEmpty) ...[
                                  const SizedBox(width: NoteTabRow._gap),
                                  Center(
                                    child: _MoreButton(
                                      folded: folded,
                                      onSelect: widget.onSelect,
                                      onClose: widget.onClose,
                                      onCloseOthers: switch (widget.activeId) {
                                        final id? => () => widget.onCloseOthers(
                                          id,
                                        ),
                                        null => null,
                                      },
                                    ),
                                  ),
                                ],
                                if (onNew != null) ...[
                                  const Center(child: CapsuleDivider()),
                                  Center(
                                    child: CapsuleButton(
                                      key: const ValueKey('note-tabs-new'),
                                      tooltip: [
                                        _newTabLabel,
                                        ?widget.newShortcut,
                                      ].join('  '),
                                      icon: KapyIcons.addRounded,
                                      onPressed: onNew,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                          if (_mark case final mark?)
                            Positioned(
                              key: const ValueKey('tab-drop-mark'),
                              left: mark - 1,
                              top: 0,
                              bottom: 0,
                              width: 2,
                              child: Center(
                                child: Container(
                                  height: 18,
                                  decoration: BoxDecoration(
                                    color: palette.selectedBorder,
                                    borderRadius: BorderRadius.circular(1),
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
        );
      },
    );
  }
}

/// A tab: the note's icon, its title, and an × that is always there.
class _TabChip extends StatefulWidget {
  const _TabChip({
    super.key,
    required this.tab,
    required this.labelWidth,
    required this.short,
    required this.cut,
    required this.active,
    required this.onSelect,
    required this.onClose,
    required this.onCloseOthers,
    required this.closeShortcut,
    required this.onPin,
    required this.onOpenToSide,
    required this.noteMenu,
    required this.drag,
    required this.dragging,
    required this.dragBounds,
    required this.pointer,
    required this.onDragStart,
    required this.onDragEnd,
    required this.onMoveLeft,
    required this.onMoveRight,
  });

  final NoteTab tab;
  final double labelWidth;

  /// Whether the row is short of room, so "· Pinned" is a pin.
  final bool short;

  /// Whether the title is longer than the tab shows.
  final bool cut;
  final bool active;
  final VoidCallback onSelect;
  final VoidCallback onClose;
  final VoidCallback onCloseOthers;
  final String? closeShortcut;

  /// Pins the tab, or unpins a pinned one. Null where it has no pin.
  final VoidCallback? onPin;

  /// Opens the tab's note beside the one in front. Null where it has none.
  final VoidCallback? onOpenToSide;
  final TabNoteMenu? noteMenu;

  /// What the tab carries while it is dragged. Null where tabs don't move.
  final _TabDrag? drag;

  /// Whether a tab of the row is being dragged, this one or another.
  final bool dragging;

  /// Where the row is on screen, which the copy being dragged stays inside.
  final Rect Function() dragBounds;

  /// Where the pointer is while the tab is dragged.
  final ValueNotifier<Offset> pointer;

  /// A drag began: where in the tab the pointer took hold, and where it is.
  final void Function(Offset grab, Offset pointer) onDragStart;

  /// A drag of the tab ended, wherever it was let go.
  final VoidCallback onDragEnd;

  /// A place along the row, for the arrow keys and a screen reader. Null
  /// where the tab can go no further that way.
  final VoidCallback? onMoveLeft;
  final VoidCallback? onMoveRight;

  /// 10 · icon 14 · 6 · the label · the × in its 24 · 4, so the × sits 6
  /// after the label and 10 in from the edge, as 1Q0K-0 draws a tab.
  static double widthFor(double labelWidth) => labelWidth + 58;

  /// How tall the active tab's chip is, in the middle of the row.
  static double get chipHeight => ChromeCapsule.inner;

  @override
  State<_TabChip> createState() => _TabChipState();
}

class _TabChipState extends State<_TabChip> {
  bool _closeHovered = false;
  bool _hovered = false;

  /// The tab's own lines: pinning it, and closing it and the others.
  List<List<KapyMenuAction>> get _ownLines => [
    [
      if (widget.onPin != null)
        KapyMenuAction(
          value: 'tab-pin',
          label: widget.tab.pinned == true
              ? 'Keep tab on this day only'
              : 'Keep tab on every day',
          icon: KapyIcons.pinOutlined,
        ),
      KapyMenuAction(
        value: 'tab-close',
        label: 'Close tab',
        icon: KapyIcons.closeRounded,
        hint: widget.closeShortcut,
      ),
      const KapyMenuAction(
        value: 'tab-others',
        label: 'Close other tabs',
        icon: KapyIcons.closeRounded,
      ),
    ],
  ];

  static String _ownKey(String value) => 'tab-menu-${value.substring(4)}';

  /// A tab with a note of its own opens that note's menu with the tab's lines
  /// under it; any other tab opens its own lines alone.
  Future<void> _showMenu(Offset position) async {
    final noteMenu = widget.noteMenu;
    final String? choice;
    if (noteMenu != null && widget.tab.noteId != null) {
      choice = await noteMenu(
        context,
        widget.tab,
        position,
        _ownLines,
        _ownKey,
        widget.onOpenToSide,
      );
    } else {
      choice = await showKapyContextMenu<String>(
        context: context,
        globalPosition: position,
        items: [
          for (final action in _ownLines.expand((group) => group))
            PopupMenuItem(
              key: ValueKey(_ownKey(action.value)),
              value: action.value,
              height: AppControlMetrics.menuRow(),
              child: KapyMenuActionRow(action, touch: false),
            ),
        ],
      );
    }
    switch (choice) {
      case 'tab-close':
        widget.onClose();
      case 'tab-others':
        widget.onCloseOthers();
      case 'tab-pin':
        widget.onPin?.call();
    }
  }

  /// The menu from the keyboard, under the tab where a click would be.
  void _showMenuAtTab() {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null) return;
    unawaited(_showMenu(box.localToGlobal(Offset(16, box.size.height))));
  }

  Offset _grab = Offset.zero;

  /// Picks the tab, or with Alt held opens its note to the side, as a click
  /// or Enter on a note in the list does.
  void _select() {
    if (widget.onOpenToSide case final side?
        when HardwareKeyboard.instance.isAltPressed) {
      return side();
    }
    widget.onSelect();
  }

  /// [face] as something to drag, the tab left faint where it was. Over the
  /// row a quiet copy of the tab hangs under it, following the pointer along
  /// the row; over the editor, a card with its title follows the pointer as
  /// a note dragged from the list does.
  Widget _lifted(Widget Function({required bool held}) face) {
    final drag = widget.drag;
    if (drag == null) return face(held: false);
    return _TabDraggable(
      data: drag,
      // The panes read the pointer, so the pointer is the anchor.
      dragAnchorStrategy: (draggable, context, position) {
        final box = context.findRenderObject() as RenderBox;
        _grab = box.globalToLocal(position);
        widget.onDragStart(_grab, position);
        return Offset.zero;
      },
      maxSimultaneousDrags: 1,
      onDragUpdate: (details) => widget.pointer.value = details.globalPosition,
      // These come even once the tab is gone, as when a pane takes its note.
      onDragCompleted: widget.onDragEnd,
      onDraggableCanceled: (_, _) => widget.onDragEnd(),
      childWhenDragging: Opacity(opacity: 0.4, child: face(held: true)),
      feedback: ValueListenableBuilder<Offset>(
        valueListenable: widget.pointer,
        builder: (context, pointer, _) {
          final bounds = widget.dragBounds();
          if (!bounds.contains(pointer)) {
            return NoteDragFeedback(title: widget.tab.title);
          }
          final palette = context.palette;
          final width = _TabChip.widthFor(widget.labelWidth);
          final left = (pointer.dx - _grab.dx).clamp(
            bounds.left,
            math.max(bounds.left, bounds.right - width),
          );
          // Hangs under the row, so the mark in the row's gap stays in view.
          return Transform.translate(
            offset: Offset(
              left - pointer.dx,
              bounds.top +
                  (bounds.height - _TabChip.chipHeight) / 2 +
                  24 -
                  pointer.dy,
            ),
            child: Material(
              type: MaterialType.transparency,
              child: Container(
                width: width,
                height: _TabChip.chipHeight,
                padding: const EdgeInsets.only(left: 10),
                decoration: BoxDecoration(
                  color: palette.controlBackground,
                  border: Border.all(
                    color: palette.controlBorder,
                    width: AppHairline.of(context),
                  ),
                  borderRadius: BorderRadius.circular(_TabChip.chipHeight / 2),
                ),
                child: Row(
                  children: [
                    _TabMark(widget.tab, color: palette.textSecondary),
                    const SizedBox(width: 6),
                    SizedBox(
                      width: widget.labelWidth,
                      child: _withDay(
                        Text(
                          widget.tab.title,
                          maxLines: 1,
                          softWrap: false,
                          overflow: TextOverflow.ellipsis,
                          style: NoteTabRow._labelStyle(palette.textPrimary),
                        ),
                        palette,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
      child: face(held: false),
    );
  }

  /// [title], then the muted day of a tab holding another day's note, or a
  /// pin for a pinned one's where the row is short of room.
  Widget _withDay(Widget title, CalcPalette palette) =>
      switch (NoteTabRow._listedText(widget.tab)) {
        _ when widget.short && widget.tab.listedUnder == NoteTab.pinnedPlace =>
          Row(
            children: [
              Flexible(child: title),
              _PinnedMark(key: ValueKey('tab-pinned-${widget.tab.id}')),
            ],
          ),
        final day? => Row(
          children: [
            Flexible(child: title),
            Text(
              day,
              key: ValueKey('tab-day-${widget.tab.id}'),
              maxLines: 1,
              softWrap: false,
              style: NoteTabRow._labelStyle(palette.textTertiary),
            ),
          ],
        ),
        null => title,
      };

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final active = widget.active;
    final hovered = _hovered && !widget.dragging;
    final lit = active || hovered;
    final title = Text(
      widget.tab.title,
      maxLines: 1,
      softWrap: false,
      overflow: TextOverflow.ellipsis,
      style: NoteTabRow._labelStyle(
        lit ? palette.textPrimary : palette.textSecondary,
        open: active,
      ),
    );
    return Semantics(
      button: true,
      selected: active,
      label: [widget.tab.title, ?widget.tab.listedUnder].join(', '),
      excludeSemantics: true,
      onTap: widget.onSelect,
      customSemanticsActions: {
        CustomSemanticsAction(
          label: widget.tab.pinned == true
              ? 'Keep tab on this day only'
              : 'Keep tab on every day',
        ): ?widget.onPin,
        const CustomSemanticsAction(label: 'Open to the side'):
            ?widget.onOpenToSide,
        const CustomSemanticsAction(label: 'Move tab left'): ?widget.onMoveLeft,
        const CustomSemanticsAction(label: 'Move tab right'):
            ?widget.onMoveRight,
        const CustomSemanticsAction(label: 'Close tab'): widget.onClose,
      },
      child: FocusableActionDetector(
        shortcuts: {
          for (final (key, by) in [
            (LogicalKeyboardKey.arrowLeft, -1),
            (LogicalKeyboardKey.arrowRight, 1),
          ])
            SingleActivator(
              key,
              shift: true,
              meta: AppPlatform.isMacOS,
              control: !AppPlatform.isMacOS,
            ): _MoveTabIntent(
              by,
            ),
          const SingleActivator(LogicalKeyboardKey.enter, alt: true):
              const _OpenToSideIntent(),
          const SingleActivator(LogicalKeyboardKey.contextMenu):
              const _ShowMenuIntent(),
          const SingleActivator(LogicalKeyboardKey.f10, shift: true):
              const _ShowMenuIntent(),
        },
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) => _select(),
          ),
          _OpenToSideIntent: CallbackAction<_OpenToSideIntent>(
            onInvoke: (_) => widget.onOpenToSide?.call(),
          ),
          _ShowMenuIntent: CallbackAction<_ShowMenuIntent>(
            onInvoke: (_) {
              _showMenuAtTab();
              return null;
            },
          ),
          _MoveTabIntent: CallbackAction<_MoveTabIntent>(
            onInvoke: (intent) => intent.by < 0
                ? widget.onMoveLeft?.call()
                : widget.onMoveRight?.call(),
          ),
        },
        child: Listener(
          // A middle click closes a tab, as it does in a browser.
          onPointerDown: (event) {
            if (event.buttons == kMiddleMouseButton) widget.onClose();
          },
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _select,
            onSecondaryTapUp: (details) =>
                unawaited(_showMenu(details.globalPosition)),
            child: MouseRegion(
              cursor: SystemMouseCursors.click,
              onEnter: (_) => setState(() => _hovered = true),
              onExit: (_) => setState(() => _hovered = false),
              child: _lifted(
                ({required held}) => SizedBox(
                  width: _TabChip.widthFor(widget.labelWidth),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      // The open tab's chip is the row's lens (_TabLens),
                      // but for the open tab held in a drag, which keeps
                      // its own, faded with it.
                      if (hovered && !active || held && active)
                        Center(
                          child: Container(
                            height: _TabChip.chipHeight,
                            decoration: ChromeCapsule.innerFill(
                              context,
                              selected: active,
                              hovered: hovered,
                            ),
                          ),
                        ),
                      Padding(
                        padding: const EdgeInsets.only(left: 10, right: 4),
                        child: Row(
                          children: [
                            _TabMark(
                              widget.tab,
                              color: active
                                  ? palette.textPrimary
                                  : hovered
                                  ? palette.textSecondary
                                  : palette.textTertiary,
                            ),
                            const SizedBox(width: 6),
                            SizedBox(
                              width: widget.labelWidth,
                              child: _withDay(
                                widget.cut
                                    ? Tooltip(
                                        message: widget.tab.title,
                                        child: title,
                                      )
                                    : title,
                                palette,
                              ),
                            ),
                            Tooltip(
                              message: [
                                'Close tab',
                                ?widget.closeShortcut,
                              ].join('  '),
                              child: MouseRegion(
                                onEnter: (_) =>
                                    setState(() => _closeHovered = true),
                                onExit: (_) =>
                                    setState(() => _closeHovered = false),
                                child: GestureDetector(
                                  key: ValueKey('close-tab-${widget.tab.id}'),
                                  behavior: HitTestBehavior.opaque,
                                  onTap: widget.onClose,
                                  child: SizedBox.square(
                                    dimension: 24,
                                    child: Center(
                                      child: Container(
                                        width: 20,
                                        height: 20,
                                        alignment: Alignment.center,
                                        decoration: BoxDecoration(
                                          color:
                                              _closeHovered && !widget.dragging
                                              ? palette.hoverWash
                                              : null,
                                          shape: BoxShape.circle,
                                        ),
                                        child: KapyIcon(
                                          KapyIcons.closeRounded,
                                          size: 12,
                                          color: active
                                              ? palette.textSecondary
                                              : palette.textTertiary,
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

const String _newTabLabel = 'New note in a new tab';

/// The open tab's chip, one lens for the row: it travels to a tab newly
/// opened on two springs, its leading edge on the stiffer one, so it
/// stretches the way it goes and squashes a touch as it does, then settles
/// (glass-motion.md). With less motion it fades from the old tab into the
/// new.
typedef _Lens = ({double centre, double live});

/// The open tab's glass, travelling between tabs on its two edges' springs:
/// the edge ahead leads and the one behind trails, which stretches it, and
/// it tells [lens] where it is so the tabs under it swell while it moves.
class _TabLens extends StatefulWidget {
  const _TabLens({required this.lens, required this.left, required this.width});

  final ValueNotifier<_Lens> lens;
  final double left;
  final double width;

  @override
  State<_TabLens> createState() => _TabLensState();
}

class _TabLensState extends State<_TabLens>
    with SingleTickerProviderStateMixin {
  late var _left = GlassSpring(
    GlassMotion.lead,
    value: widget.left,
    epsilon: 0.05,
  );
  late var _right = GlassSpring(
    GlassMotion.lead,
    value: widget.left + widget.width,
    epsilon: 0.05,
  );

  /// How lively the glass is, from its speed: 1 at three tabs a second.
  final _live = GlassSpring((stiffness: 200.0, damping: 28.0));

  /// Reduce Motion's fade: the tab it leaves, and how far it has come.
  ({double left, double right})? _leaving;
  double _fade = 1;

  late final _ticker = GlassSpringTicker(this, (seconds) {
    if (_fade < 1) {
      _fade = math.min(
        1,
        _fade + seconds / (GlassMotion.fade.inMicroseconds / 1e6),
      );
    }
    final speed = (_left.velocity + _right.velocity).abs() / 2;
    _live
      ..target = (speed / (3 * widget.width)).clamp(0.0, 1.0)
      ..step(seconds);
    widget.lens.value = (
      centre: (_left.value + _right.value) / 2,
      live: _live.value.clamp(0.0, 1.0),
    );
    setState(() {});
  })..keepAwake = () => _fade < 1 || !_live.settled || _live.target > 0;

  static GlassSpring _on(
    ({double stiffness, double damping}) spring,
    GlassSpring from,
    double to,
  ) => GlassSpring(spring, value: from.value, epsilon: 0.05)
    ..velocity = from.velocity
    ..target = to;

  @override
  void didUpdateWidget(_TabLens oldWidget) {
    super.didUpdateWidget(oldWidget);
    final left = widget.left;
    final right = widget.left + widget.width;
    if (left == _left.target && right == _right.target) return;
    if (_settling) {
      _left.snap(left);
      _right.snap(right);
      return;
    }
    if (GlassMotion.still(context)) {
      _leaving = (left: _left.value, right: _right.value);
      _fade = 0;
      _left.snap(left);
      _right.snap(right);
    } else {
      final rightwards = left > _left.target;
      _left = _on(
        rightwards ? GlassMotion.trail : GlassMotion.lead,
        _left,
        left,
      );
      _right = _on(
        rightwards ? GlassMotion.lead : GlassMotion.trail,
        _right,
        right,
      );
    }
    _ticker
      ..springs.setAll(0, [_left, _right])
      ..wake();
  }

  /// Whether the row has just come: the glass takes its place at once.
  bool _settling = true;

  @override
  void initState() {
    super.initState();
    GlassMotion.afterFirstFrames(() => _settling = false);
    _ticker.springs.addAll([_left, _right]);
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final fill = ChromeCapsule.innerFill(
      context,
      selected: true,
      hovered: false,
    )!;
    Widget chip(double left, double right, double opacity, {Key? key}) {
      // At least 0.8 of a tab wide, and squashed by up to a tenth as it
      // stretches past one.
      final width = widget.width;
      final across = math.max(right - left, 0.8 * width);
      final stretch = (across / width - 1).clamp(0.0, 1.0);
      final height = _TabChip.chipHeight * (1 - 0.1 * stretch);
      Widget glass = Container(
        key: key,
        width: across,
        height: height,
        decoration: fill.copyWith(
          borderRadius: BorderRadius.circular(height / 2),
        ),
      );
      if (opacity < 1) glass = Opacity(opacity: opacity, child: glass);
      return Positioned(
        left: (left + right - across) / 2,
        top: 0,
        bottom: 0,
        child: Center(child: glass),
      );
    }

    final leaving = _fade < 1 ? _leaving : null;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        if (leaving != null) chip(leaving.left, leaving.right, 1 - _fade),
        chip(
          _left.value,
          _right.value,
          leaving == null ? 1 : _fade,
          key: const ValueKey('note-tab-lens'),
        ),
      ],
    );
  }
}

/// "+N ⌄": the tabs the row has no room for, as a menu with an × on each,
/// and Close other tabs at its end.
class _MoreButton extends StatelessWidget {
  const _MoreButton({
    required this.folded,
    required this.onSelect,
    required this.onClose,
    required this.onCloseOthers,
  });

  final List<NoteTab> folded;
  final ValueChanged<String> onSelect;
  final ValueChanged<String> onClose;
  final VoidCallback? onCloseOthers;

  /// 8 · "+N" · 2 · chevron 14 · 6.
  static double widthFor(double textWidth) => textWidth + 30;

  Future<void> _show(BuildContext context) => _showTabList(
    context,
    folded,
    onSelect: onSelect,
    onClose: onClose,
    onCloseOthers: onCloseOthers,
  );

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final count = folded.length;
    return Semantics(
      button: true,
      label: '$count more ${count == 1 ? 'tab' : 'tabs'}',
      excludeSemantics: true,
      onTap: () => unawaited(_show(context)),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          key: const ValueKey('note-tabs-more'),
          onTap: () => unawaited(_show(context)),
          borderRadius: BorderRadius.circular(ChromeCapsule.inner / 2),
          hoverColor: palette.hoverWash,
          child: Container(
            height: ChromeCapsule.inner,
            padding: const EdgeInsets.only(left: 8, right: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '+$count',
                  maxLines: 1,
                  style: NoteTabRow._moreStyle(palette.textSecondary),
                ),
                const SizedBox(width: 2),
                KapyIcon(
                  KapyIcons.chevronDownRounded,
                  size: 14,
                  color: palette.textSecondary,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A folded tab in the "+N ⌄" menu: its icon, its title and its ×.
class _FoldedTabRow extends StatelessWidget {
  const _FoldedTabRow({required this.tab});

  final NoteTab tab;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Row(
      children: [
        _TabMark(
          tab,
          size: AppControlMetrics.iconControl,
          color: palette.textSecondary,
          pin: false,
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Row(
            children: [
              Flexible(
                child: Text(
                  tab.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: AppTypeScale.control,
                    color: palette.textPrimary,
                  ),
                ),
              ),
              if (NoteTabRow._listedText(tab) case final day?)
                Text(
                  day,
                  maxLines: 1,
                  softWrap: false,
                  style: TextStyle(
                    fontSize: AppTypeScale.control,
                    color: palette.textTertiary,
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(width: 10),
        Tooltip(
          message: 'Close tab',
          child: GestureDetector(
            key: ValueKey('close-more-tab-${tab.id}'),
            behavior: HitTestBehavior.opaque,
            onTap: () => Navigator.of(context).pop('close:${tab.id}'),
            child: SizedBox.square(
              dimension: 20,
              child: Center(
                child: KapyIcon(
                  KapyIcons.closeRounded,
                  size: 12,
                  color: palette.textTertiary,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _TabDraggable extends Draggable<_TabDrag> {
  const _TabDraggable({
    super.data,
    super.dragAnchorStrategy,
    super.maxSimultaneousDrags,
    super.onDragUpdate,
    super.onDragCompleted,
    super.onDraggableCanceled,
    super.childWhenDragging,
    required super.feedback,
    required super.child,
  });

  @override
  MultiDragGestureRecognizer createRecognizer(
    GestureMultiDragStartCallback onStart,
  ) =>
      _TabDragRecognizer(allowedButtonsFilter: allowedButtonsFilter)
        ..onStart = (position) {
          final drag = onStart(position);
          return drag == null ? null : _EscapableDrag(drag);
        };
}

/// A drag that Escape puts down, leaving the tab where it was: the drop goes
/// nowhere, and the pointer moves and the release that follow do nothing.
class _EscapableDrag implements Drag {
  _EscapableDrag(this._drag) {
    EscapeKey.takeFirst(_onKey);
  }

  final Drag _drag;
  bool _over = false;

  KeyEventResult _onKey(KeyEvent event) {
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.escape) {
      return KeyEventResult.ignored;
    }
    cancel();
    return KeyEventResult.handled;
  }

  @override
  void update(DragUpdateDetails details) {
    if (!_over) _drag.update(details);
  }

  @override
  void end(DragEndDetails details) {
    if (_over) return;
    _over = true;
    EscapeKey.release(_onKey);
    _drag.end(details);
  }

  @override
  void cancel() {
    if (_over) return;
    _over = true;
    EscapeKey.release(_onKey);
    _drag.cancel();
  }
}

/// Starts a drag once the pointer has moved past the slop in any direction,
/// so a click that doesn't move still picks the tab.
class _TabDragRecognizer extends MultiDragGestureRecognizer {
  _TabDragRecognizer({super.allowedButtonsFilter}) : super(debugOwner: null);

  @override
  MultiDragPointerState createNewPointerState(PointerDownEvent event) =>
      _TabDragPointerState(event.position, event.kind, gestureSettings);

  @override
  String get debugDescription => 'tab drag';
}

class _TabDragPointerState extends MultiDragPointerState {
  _TabDragPointerState(super.initialPosition, super.kind, super.settings);

  @override
  void checkForResolutionAfterMove() {
    if (pendingDelta!.distance > computeHitSlop(kind, gestureSettings)) {
      resolve(GestureDisposition.accepted);
    }
  }

  @override
  void accepted(GestureMultiDragStartCallback starter) =>
      starter(initialPosition);
}

/// The tabs listed under [context]'s button, [tabs] first, then "Close
/// other tabs".
Future<void> _showTabList(
  BuildContext context,
  List<NoteTab> tabs, {
  required ValueChanged<String> onSelect,
  required ValueChanged<String> onClose,
  required VoidCallback? onCloseOthers,
}) async {
  final box = context.findRenderObject() as RenderBox?;
  if (box == null) return;
  final choice = await showKapyContextMenu<String>(
    context: context,
    globalPosition: box.localToGlobal(Offset(0, box.size.height + 4)),
    items: [
      for (final tab in tabs)
        PopupMenuItem(
          key: ValueKey('more-tab-${tab.id}'),
          value: 'open:${tab.id}',
          height: AppControlMetrics.menuRow(),
          child: _FoldedTabRow(tab: tab),
        ),
      const PopupMenuDivider(height: 9),
      PopupMenuItem(
        key: const ValueKey('more-tab-close-others'),
        value: 'others',
        enabled: onCloseOthers != null,
        height: AppControlMetrics.menuRow(),
        child: KapyMenuActionRow(
          KapyMenuAction(
            value: 'others',
            label: 'Close other tabs',
            icon: KapyIcons.closeRounded,
            enabled: onCloseOthers != null,
          ),
          touch: false,
        ),
      ),
    ],
  );
  if (choice == null) return;
  final id = choice.substring(choice.indexOf(':') + 1);
  if (choice == 'others') {
    onCloseOthers?.call();
  } else if (choice.startsWith('open:')) {
    onSelect(id);
  } else if (choice.startsWith('close:')) {
    onClose(id);
  }
}

/// The tabs of a folded row (Final M1, Scrolled): the open note, the count
/// of open tabs, and ⌄, which lists them all.
class _FoldedTabs extends StatelessWidget {
  const _FoldedTabs({
    required this.open,
    required this.tabs,
    required this.onSelect,
    required this.onClose,
    required this.onCloseOthers,
  });

  final NoteTab open;
  final List<NoteTab> tabs;
  final ValueChanged<String> onSelect;
  final ValueChanged<String> onClose;
  final VoidCallback? onCloseOthers;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final count = tabs.length;
    void show(BuildContext button) => unawaited(
      _showTabList(
        button,
        tabs,
        onSelect: onSelect,
        onClose: onClose,
        onCloseOthers: onCloseOthers,
      ),
    );
    return ChromeCapsule(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Builder(
        builder: (button) => Semantics(
          button: true,
          label: '${open.title}, $count open ${count == 1 ? 'tab' : 'tabs'}',
          excludeSemantics: true,
          onTap: () => show(button),
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              key: const ValueKey('note-tabs-folded'),
              onTap: () => show(button),
              borderRadius: BorderRadius.circular(ChromeCapsule.inner / 2),
              hoverColor: palette.hoverWash,
              child: Container(
                height: ChromeCapsule.inner,
                padding: const EdgeInsets.only(left: 8, right: 6),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    KapyIcon(open.icon, size: 14, color: palette.textPrimary),
                    const SizedBox(width: 6),
                    // Short of room, the title gives way before the count.
                    Flexible(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(
                          maxWidth: NoteTabRow.maxLabelWidth,
                        ),
                        child: Text(
                          open.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextRole.control.style(
                            palette,
                            weight: AppWeight.medium,
                            touch: false,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Container(
                      height: 18,
                      constraints: const BoxConstraints(minWidth: 18),
                      padding: const EdgeInsets.symmetric(horizontal: 5),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: palette.controlBackground,
                        borderRadius: BorderRadius.circular(9),
                      ),
                      child: Text(
                        '$count',
                        style: TextRole.label.inColor(
                          palette.textSecondary,
                          weight: AppWeight.medium,
                          tabular: true,
                          touch: false,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    KapyIcon(
                      KapyIcons.chevronDownRounded,
                      size: 14,
                      color: palette.textSecondary,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// "Pinned" after a tab's title as a small pin, where the row is short of
/// room.
class _PinnedMark extends StatelessWidget {
  const _PinnedMark({super.key});

  /// Its gap after the title and the pin.
  static const double width = 4 + 12;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: NoteTab.pinnedPlace,
    child: Padding(
      padding: const EdgeInsets.only(left: 4),
      child: KapyIcon(
        KapyIcons.pinOutlined,
        size: 12,
        color: context.palette.textTertiary,
      ),
    ),
  );
}

/// A tab swelling as the open tab's glass passes over it: by up to 0.12 at
/// its middle while the glass moves fast, and not at all at rest.
class _Magnified extends StatelessWidget {
  const _Magnified({
    required this.lens,
    required this.centre,
    required this.width,
    required this.child,
  });

  final ValueNotifier<_Lens> lens;
  final double centre;
  final double width;
  final Widget child;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<_Lens>(
    valueListenable: lens,
    child: child,
    builder: (context, lens, child) {
      final near = (1 - (lens.centre - centre).abs() / width).clamp(0.0, 1.0);
      return Transform.scale(scale: 1 + 0.12 * near * lens.live, child: child);
    },
  );
}

/// A tab's mark: a pin on a day's pinned tab, else its notebook's cover, or
/// the rail's icon for where its note lives.
class _TabMark extends StatelessWidget {
  const _TabMark(
    this.tab, {
    required this.color,
    this.size = 14,
    this.pin = true,
  });

  final NoteTab tab;
  final Color color;
  final double size;
  final bool pin;

  @override
  Widget build(BuildContext context) => switch (tab.cover) {
    _ when pin && tab.pinned == true => KapyIcon(
      KapyIcons.pinOutlined,
      size: size,
      color: color,
    ),
    final cover? => SizedBox.square(
      dimension: size,
      child: Center(
        child: NotebookMark(key: const ValueKey('tab-cover'), look: cover),
      ),
    ),
    null => KapyIcon(tab.icon, size: size, color: color),
  };
}
