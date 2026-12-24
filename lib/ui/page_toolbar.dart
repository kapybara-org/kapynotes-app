import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart' show kMiddleMouseButton;
import 'package:material_ui/material_ui.dart';

import '../core/platform.dart';
import '../core/theme.dart';
import '../data/update_checker.dart';
import '../sync/presence.dart';
import '../sync/spaces.dart';
import 'compact_icon_button.dart';
import 'context_menu.dart';
import 'day_strip.dart' show PlaceDays;
import 'kapy_ai/kapy_ai_panel.dart' show KapyAiDock;
import 'member_avatars.dart';
import 'note_tabs.dart' show clickOpensTabBehind;
import 'save_status.dart';
import 'toolbar.dart' show DottedIcon, UpdateRestartButton;
import 'unloaded_pictures_status.dart';
import 'window_drag_area.dart';

/// One level of a page's path: a folder, which opens from the path, or a
/// name such as a drawing's.
typedef PagePlace = ({String name, String? folderId});

/// Where a page is: its place on the rail, such as My notes, then the folders
/// down to the open note's, or a drawing's or a day's name.
class PagePath {
  const PagePath({
    required this.icon,
    required this.root,
    this.levels = const [],
  });

  final KapyIconData icon;
  final String root;

  /// Outermost first. The last is where the page is.
  final List<PagePlace> levels;

  /// The whole path in words, as hovering it shows it.
  String get spoken =>
      [root, for (final level in levels) level.name].join(' › ');
}

TextStyle _chrome(double size, double line, FontWeight weight, Color color) =>
    chromeStyle(
      size: size,
      line: line,
      weight: AppWeight.axisOf(weight),
      color: color,
    );

/// The band across the top of the page, on one line: the month at the top
/// left of a page with days, its week centred on the page, and what can be
/// done there on the right, ending with Kapy AI and More, Share first in it. A page with no
/// days has its path at the top left instead.
///
/// While the notes list is hidden it leads with the way back to the list.
/// Its empty stretches drag the window.
class PageToolbar extends StatelessWidget {
  const PageToolbar({
    super.key,
    this.path,
    this.crumb,
    this.days,
    required this.listVisible,
    required this.onShowList,
    this.showListShortcut,
    this.listNoticeWaiting = false,
    this.create,
    this.underList = false,
    this.onOpenFolder,
    this.noteOpen = false,
    this.save,
    this.unloadedPictures = 0,
    this.onShowUnloadedPicture,
    this.members = const [],
    this.present = const [],
    this.currentUserId = '',
    this.onShare,
    this.calculations,
    this.assistant,
    this.moreActions = const [],
    this.onMore,
    this.onSubmenu,
    this.updates,
    this.actions,
  }) : assert(path != null || crumb != null || days != null);

  /// Where a page with no days is, at the top left.
  final PagePath? path;

  /// Drawn at the top left in place of the path, as Tasks' Today and its
  /// date.
  final Widget? crumb;

  /// The page's days, which put their month at the top left and their week
  /// in the middle through the place they are given. With compact, one
  /// button for the day stands in the month's place and the week gives way.
  /// Null on a page that has no days, which shows its [path] instead.
  final Widget Function(bool compact, PlaceDays place)? days;

  /// Shows a folder from the path in this tab, or with behind in a new tab
  /// behind it.
  final void Function(String folderId, {required bool behind})? onOpenFolder;

  final bool listVisible;
  final VoidCallback onShowList;
  final String? showListShortcut;

  /// Whether a notice waits at the top of the hidden list, such as the one
  /// before a Pro trial ends: the way back to the list wears a dot.
  final bool listNoticeWaiting;

  /// The list's New, as a + beside the way back to the list while the list
  /// and its New are hidden: [label] is what a screen reader hears. Left out
  /// while Kapy AI's panel is open beside the page, as D10 draws the bar.
  final ({String label, String tooltip, VoidCallback onPressed})? create;

  /// Whether the list lies open over the page. The band keeps its hairline:
  /// the list's bar draws none, so it is the one line under the bar.
  final bool underList;

  /// Whether there is a note on the page for the save status to speak for.
  final bool noteOpen;

  /// "Saving…" and "Saved" as the person writes, and whatever keeps the note
  /// from syncing for as long as it does. Says nothing at rest.
  final SaveState? save;

  /// How many of the open note's pictures didn't load. While there are any,
  /// the bar counts them in place of the save status, and pressing the count calls
  /// [onShowUnloadedPicture].
  final int unloadedPictures;
  final VoidCallback? onShowUnloadedPicture;

  final List<SpaceMember> members;
  final List<Collaborator> present;
  final String currentUserId;

  /// Opens the note's sharing from the avatars of the people it is shared
  /// with. Share itself is the first of More's actions.
  final VoidCallback? onShare;

  /// The open note's calculations switch, before Kapy AI, while the note has
  /// a calculation (KAP-601).
  final Widget? calculations;

  /// Kapy AI's button, before More. It hides while Kapy AI is off.
  final Widget? assistant;

  /// Everything else the page offers, under More at the bar's far end. A
  /// page with no onMore has nothing to put there and shows no More at all.
  final List<KapyMenuAction> moreActions;
  final void Function(String value, MenuSpot at)? onMore;

  /// Opens the list of a More line that has one, such as Move to…, beside
  /// More's menu while it stays open, and says whether the menu closes.
  final Future<bool> Function(String value, MenuSpot beside)? onSubmenu;

  /// Offers the update button once a release has downloaded. Null where
  /// the app does not update itself.
  final UpdateChecker? updates;

  /// A page that is not a note puts its own actions where a note's save
  /// status goes.
  final List<Widget>? actions;

  /// The band is 52 tall, so it lines up with the list's bar beside it.
  static const double height = 52;

  /// The top left's slot and the actions', each from its edge of the page
  /// with its inset: the week sits centred between them, 12 clear of each.
  static const double slot = 208;

  /// Where the top left's words start, and where the actions end.
  static const double _start = 18;
  static const double _monthStart = 22;
  static const double _end = 10;

  /// Narrower than this, a path with levels to fold keeps its icon, a fold
  /// and its last level, and the days give way to one button for the day. A
  /// path of one level, such as Drawings › a drawing, has nothing to fold,
  /// so it stays whole down to [_savedWidth].
  static const double _fullWidth = 720;

  /// Narrower than this, the save status moves to the note's date line and the path
  /// keeps only its last level.
  static const double _savedWidth = 560;

  /// The count of pictures that didn't load stands in for the save status and is up to
  /// 125 wider, so it gives way that much sooner.
  static const double _unloadedPicturesWidth = _savedWidth + 125;

  /// Whether a page [width] wide has room in the bar for the save status, or
  /// for the count of [unloadedPictures] that stands in for it. Where it
  /// hasn't, the status goes on the note's date line instead.
  ///
  /// With [withNew], the + beside the way back to the list takes its room
  /// first.
  static bool savedFits(
    double width, {
    required int unloadedPictures,
    bool withNew = false,
  }) =>
      width - (withNew ? _newRoom : 0) >=
      (unloadedPictures > 0 ? _unloadedPicturesWidth : _savedWidth);

  /// What the + beside the way back to the list takes from the band: its
  /// button and the 4 before it.
  static double get _newRoom => buttonExtent + 4;

  /// The bar's icon buttons, Kapy AI's among them: 28 beside a pointer,
  /// 4 apart, as Refine D v2 draws them.
  static double get buttonExtent =>
      AppPlatform.hasPointer ? 28.0 : AppControlMetrics.iconButtonExtent;
  static const double buttonRadius = 6;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final extent = buttonExtent;
    final showListShortcut = this.showListShortcut;
    final days = this.days;
    final create = listVisible || underList || KapyAiDock.isOpenBeside(context)
        ? null
        : this.create;
    return Container(
      key: const ValueKey('page-toolbar'),
      height: AppControlMetrics.scaleBar(context, height),
      color: palette.isGlass ? palette.paperColor : null,
      foregroundDecoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(
            color: palette.railBorder,
            width: AppHairline.of(context),
          ),
        ),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          final room = width - (create == null ? 0 : _newRoom);
          // The month's button starts 8 before its words, which are 22 in
          // as 2KEM-0 draws them (E18), and the way back to the list sits
          // 8 in.
          Widget band(Widget lead, [Widget? week]) => CustomMultiChildLayout(
            delegate: _Band(
              start: !listVisible
                  ? 8
                  : days == null
                  ? _start
                  : _monthStart - 8,
            ),
            children: [
              LayoutId(
                id: _Slot.lead,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (!listVisible) ...[
                      CompactIconButton(
                        key: const ValueKey('page-show-list'),
                        tooltip: ['Show notes', ?showListShortcut].join('  '),
                        extent: extent,
                        radius: buttonRadius,
                        onPressed: onShowList,
                        icon: DottedIcon(
                          KapyIcons.menuOpenRounded,
                          size: 16,
                          dotKey: listNoticeWaiting
                              ? const ValueKey('page-show-list-dot')
                              : null,
                        ),
                      ),
                      if (create != null) ...[
                        const SizedBox(width: 4),
                        CompactIconButton(
                          key: const ValueKey('page-new'),
                          tooltip: create.tooltip,
                          semanticLabel: create.label,
                          extent: extent,
                          radius: buttonRadius,
                          onPressed: create.onPressed,
                          icon: KapyIcon(
                            KapyIcons.addRounded,
                            size: 16,
                            color: palette.accentText,
                          ),
                        ),
                      ],
                      const SizedBox(width: 8),
                    ],
                    Flexible(child: lead),
                  ],
                ),
              ),
              if (week != null) LayoutId(id: _Slot.week, child: week),
              LayoutId(
                id: _Slot.actions,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: _actions(room, extent),
                ),
              ),
            ],
          );
          return Stack(
            fit: StackFit.expand,
            children: [
              const Positioned.fill(
                child: WindowDragArea(child: SizedBox.expand()),
              ),
              if (days != null)
                days(room < _fullWidth, band)
              else if (crumb case final crumb?)
                band(crumb)
              else
                band(
                  _Path(
                    path: path!,
                    form: room < _savedWidth
                        ? _PathForm.last
                        : room >= _fullWidth || path!.levels.length <= 1
                        ? _PathForm.full
                        : _PathForm.short,
                    onOpenFolder: onOpenFolder,
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  /// The save status, then the collaborators, giving way first, the
  /// calculations switch, Kapy AI behind its hairline, and More last. The
  /// save status keeps its width while its words come and go, so it goes
  /// before the collaborators, and its empty room never opens between them
  /// and the buttons.
  List<Widget> _actions(double width, double extent) {
    final updates = this.updates;
    final actions = this.actions;
    final onMore = this.onMore;
    final calculations = this.calculations;
    final assistant = this.assistant;
    final save = this.save;
    return [
      if (actions == null &&
          noteOpen &&
          savedFits(width, unloadedPictures: unloadedPictures)) ...[
        if (unloadedPictures > 0)
          UnloadedPicturesStatus(
            count: unloadedPictures,
            onPressed: onShowUnloadedPicture,
          )
        else if (save != null)
          _Saved(save),
      ],
      if (actions == null && members.any((m) => m.userId != currentUserId))
        Flexible(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: width / 3),
            child: Padding(
              padding: const EdgeInsets.only(right: 8),
              child: MemberAvatars(
                members: members,
                present: present,
                currentUserId: currentUserId,
                onPressed: onShare,
              ),
            ),
          ),
        ),
      if (updates != null)
        UpdateRestartButton(
          updates: updates,
          extent: extent,
          radius: buttonRadius,
          gap: 4,
        ),
      ...?actions,
      if (calculations != null) ...[calculations, const SizedBox(width: 4)],
      ?assistant,
      if (onMore != null) ...[
        if (assistant != null || calculations != null)
          const SizedBox(width: 4)
        else if (actions?.isNotEmpty ?? false)
          const SizedBox(width: 8),
        Builder(
          builder: (buttonContext) => CompactIconButton(
            key: const ValueKey('page-more'),
            tooltip: 'More',
            extent: extent,
            radius: buttonRadius,
            onPressed: moreActions.isEmpty
                ? null
                : () => _showMore(buttonContext, onMore),
            icon: const KapyIcon(KapyIcons.moreVerticalRounded, size: 16),
          ),
        ),
      ],
    ];
  }

  /// Opens under More, its right edge on the button's. A choice that opens
  /// a list of its own opens it there too.
  void _showMore(
    BuildContext context,
    void Function(String value, MenuSpot at) onMore,
  ) {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null) return;
    final at = box.localToGlobal(Offset(box.size.width, box.size.height + 4));
    var spot = spotAt(at);
    unawaited(
      showKapyContextMenu<String>(
        context: context,
        globalPosition: at,
        onClosed: (placed) => spot = placed,
        submenus: submenusOf(moreActions),
        onSubmenu: onSubmenu,
        items: [
          for (final action in moreActions)
            PopupMenuItem(
              key: ValueKey('page-more-${action.value}'),
              value: action.value,
              enabled: action.enabled,
              // A touch screen gives each action a 44 pt target.
              height: AppPlatform.hasPointer ? 36 : 44,
              child: KapyMenuActionRow(action, touch: false),
            ),
        ],
      ).then((choice) {
        if (choice != null) onMore(choice, spot);
      }),
    );
  }
}

enum _Slot { lead, week, actions }

/// The band's one line, every part centred down it: the lead from [start],
/// the actions ending [PageToolbar._end] from the right, and the week
/// centred on the page between two equal slots, each [PageToolbar.slot] or
/// as wide as the lead or the actions need, with 12 clear of each.
class _Band extends MultiChildLayoutDelegate {
  _Band({required this.start});

  final double start;

  static const double _clear = 12;

  @override
  void performLayout(Size size) {
    double middle(Size child) => (size.height - child.height) / 2;
    final end = size.width - PageToolbar._end;
    final actions = layoutChild(
      _Slot.actions,
      BoxConstraints.loose(Size(math.max(0, end - start), size.height)),
    );
    positionChild(_Slot.actions, Offset(end - actions.width, middle(actions)));
    final lead = layoutChild(
      _Slot.lead,
      BoxConstraints.loose(
        Size(math.max(0, end - actions.width - 16 - start), size.height),
      ),
    );
    positionChild(_Slot.lead, Offset(start, middle(lead)));
    if (!hasChild(_Slot.week)) return;
    final slot = math.max(
      PageToolbar.slot,
      math.max(start + lead.width, size.width - end + actions.width),
    );
    final week = layoutChild(
      _Slot.week,
      BoxConstraints.loose(
        Size(math.max(0, size.width - 2 * (slot + _clear)), size.height),
      ),
    );
    positionChild(
      _Slot.week,
      Offset((size.width - week.width) / 2, middle(week)),
    );
  }

  @override
  bool shouldRelayout(_Band oldDelegate) => oldDelegate.start != start;
}

/// A note's folders in a light line above its title, outermost first, on a
/// page whose top left has its days: "Work › Clients › Acme". They open as
/// the path's do, and a deep one folds its middle into "…".
class NotePathLine extends StatelessWidget {
  const NotePathLine({super.key, required this.folders, this.onOpenFolder});

  final List<PagePlace> folders;
  final void Function(String folderId, {required bool behind})? onOpenFolder;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: EditorMetrics.pathRow,
    child: _Path(
      path: PagePath(icon: KapyIcons.folderOutlined, root: '', levels: folders),
      form: _PathForm.line,
      onOpenFolder: onOpenFolder,
    ),
  );
}

/// How much of the path shows: in the bar, as much as the page's width
/// leaves room for, and above a note's title, its folders.
enum _PathForm {
  /// The root and the last two levels, with anything between folded.
  full,

  /// The root's icon, everything but the last level folded, then the last.
  short,

  /// The last level alone, after its icon.
  last,

  /// The folders alone, quiet and with no icon, in the line above a note's
  /// title: up to three, or the first and the last two with those between
  /// folded.
  line,
}

/// The page's path, on one line that never wraps: in the bar the root's icon
/// and name, then each level after a chevron, and above a note's title its
/// folders alone. Folders open from it.
class _Path extends StatefulWidget {
  const _Path({required this.path, required this.form, this.onOpenFolder});

  final PagePath path;
  final _PathForm form;
  final void Function(String folderId, {required bool behind})? onOpenFolder;

  @override
  State<_Path> createState() => _PathState();
}

class _PathState extends State<_Path> {
  /// Whether the folded levels' menu is open, which turns "…" tonal.
  bool _folding = false;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final path = widget.path;
    final levels = path.levels;
    final form = widget.form;
    final light = form == _PathForm.line;
    final keyName = light ? 'note-path' : 'page-path';
    final cap = form == _PathForm.full || light ? 200.0 : 160.0;
    // In the bar the levels before the page are 12 / 16 in the tertiary
    // grey and the page 13 / 18 in the primary (1UHJ-0, D4). Above a note's
    // title the folders are 12 / 14 in the secondary grey beside a pointer
    // (E7) and 13 / 16 in the tertiary on a phone (N10).
    final pointer = AppPlatform.hasPointer;
    final above = !light
        ? _chrome(12, 16, FontWeight.w400, palette.textTertiary)
        : pointer
        ? _chrome(12, 14, FontWeight.w400, palette.textSecondary)
        : _chrome(13, 16, FontWeight.w400, palette.textTertiary);
    final here = _chrome(13, 18, FontWeight.w400, palette.textPrimary);
    final last = levels.lastOrNull;
    final base = DefaultTextStyle.of(context).style;
    final painter = TextPainter(
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    );
    var long = false;
    var fixed = 20.0;
    var line = 0.0;

    Widget icon(KapyIconData data) =>
        KapyIcon(data, size: 14, color: palette.textTertiary);
    Widget chevron() {
      fixed += 24;
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6),
        child: KapyIcon(
          KapyIcons.chevronRightRounded,
          size: light && pointer ? 11 : 12,
          color: light && pointer ? palette.textDivider : palette.textTertiary,
        ),
      );
    }

    // Each name's share of a tight line is its width, so the line shrinks
    // evenly and a short name is never cut to make room for a long one.
    Widget level(String name, TextStyle style, [String? folderId]) {
      painter
        ..text = TextSpan(text: name, style: base.merge(style))
        ..layout();
      long |= painter.width > cap;
      final width = math.min(painter.width, cap);
      line += width;
      return Flexible(
        flex: math.max(1, width.ceil()),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: cap),
          child: _Level(
            name: name,
            style: style,
            folderId: folderId,
            keyName: keyName,
            onOpen: widget.onOpenFolder,
          ),
        ),
      );
    }

    Widget fold(Iterable<PagePlace> hidden) {
      fixed += 24;
      return _fold(hidden.toList(), keyName: keyName, light: light);
    }

    final children = switch (form) {
      _PathForm.last => [
        icon(last?.folderId == null ? path.icon : KapyIcons.folderOutlined),
        const SizedBox(width: 6),
        if (last != null)
          level(last.name, here, last.folderId)
        else
          level(path.root, here),
      ],
      _PathForm.short => [
        icon(path.icon),
        const SizedBox(width: 6),
        if (levels.length > 1) ...[
          fold(levels.take(levels.length - 1)),
          chevron(),
        ],
        if (last != null)
          level(last.name, here, last.folderId)
        else
          level(path.root, here),
      ],
      _PathForm.full => [
        icon(path.icon),
        const SizedBox(width: 6),
        level(path.root, levels.isEmpty ? here : above),
        if (levels.length > 2) ...[
          chevron(),
          fold(levels.take(levels.length - 2)),
        ],
        for (final place in levels.skip(math.max(0, levels.length - 2))) ...[
          chevron(),
          level(place.name, place == last ? here : above, place.folderId),
        ],
      ],
      _PathForm.line => [
        for (final (index, place) in levels.indexed)
          if (levels.length <= 3 || index == 0) ...[
            if (index > 0) chevron(),
            level(place.name, above, place.folderId),
          ] else if (index >= levels.length - 2) ...[
            if (index == levels.length - 2) ...[
              chevron(),
              fold(levels.sublist(1, index)),
            ],
            chevron(),
            level(place.name, above, place.folderId),
          ],
      ],
    };
    painter.dispose();
    final row = Row(
      key: ValueKey(keyName),
      mainAxisSize: MainAxisSize.min,
      children: children,
    );
    final hidden =
        long ||
        levels.length >
            switch (form) {
              _PathForm.full => 2,
              _PathForm.line => 3,
              _ => 0,
            };
    final spoken = light
        ? [for (final level in levels) level.name].join(' › ')
        : path.spoken;
    // Too narrow to read even one name, it steps aside rather than overflow.
    return LayoutBuilder(
      builder: (context, constraints) => constraints.maxWidth < fixed + 24
          ? const SizedBox.shrink()
          : hidden || fixed + line > constraints.maxWidth
          ? Tooltip(message: spoken, child: row)
          : row,
    );
  }

  /// "…" for the levels the path leaves out, opening them as a menu; in the
  /// light line, as tall as the line.
  Widget _fold(
    List<PagePlace> hidden, {
    required String keyName,
    required bool light,
  }) {
    final palette = context.palette;
    final height = light ? 16.0 : 24.0;
    return Builder(
      builder: (buttonContext) => TextButton(
        key: ValueKey('$keyName-fold'),
        onPressed: () => _showFold(buttonContext, hidden, keyName: keyName),
        style: TextButton.styleFrom(
          minimumSize: Size(0, height),
          fixedSize: Size.fromHeight(height),
          padding: const EdgeInsets.symmetric(horizontal: 6),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          visualDensity: VisualDensity.compact,
          backgroundColor: _folding
              ? palette.tonalBackground
              : palette.controlBackground,
          foregroundColor: _folding
              ? palette.tonalForeground
              : palette.textSecondary,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(6),
            side: _folding
                ? BorderSide.none
                : BorderSide(color: palette.controlBorder),
          ),
          textStyle: light
              ? _chrome(12, 16, FontWeight.w400, palette.textSecondary)
              : _chrome(13, 16, FontWeight.w400, palette.textSecondary),
        ),
        child: const Text('…', semanticsLabel: 'Folders in between'),
      ),
    );
  }

  /// Lists [hidden] 8 under "…", each a level further in, and opens the one
  /// picked as a click on the path would.
  Future<void> _showFold(
    BuildContext context,
    List<PagePlace> hidden, {
    required String keyName,
  }) async {
    final box = context.findRenderObject() as RenderBox?;
    final onOpen = widget.onOpenFolder;
    if (box == null || onOpen == null) return;
    final palette = context.palette;
    setState(() => _folding = true);
    final choice = await showKapyContextMenu<String>(
      context: context,
      globalPosition: box.localToGlobal(Offset(0, box.size.height + 8)),
      items: [
        for (final (depth, place) in hidden.indexed)
          if (place.folderId case final folderId?)
            PopupMenuItem(
              key: ValueKey('$keyName-$folderId'),
              value: folderId,
              height: 32,
              child: Padding(
                padding: EdgeInsets.only(left: 12.0 * depth),
                child: Row(
                  children: [
                    KapyIcon(
                      KapyIcons.folderOutlined,
                      size: 16,
                      color: palette.textSecondary,
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        place.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: _chrome(
                          13,
                          16,
                          FontWeight.w400,
                          palette.textPrimary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
      ],
    );
    if (!mounted) return;
    setState(() => _folding = false);
    if (choice != null) onOpen(choice, behind: clickOpensTabBehind());
  }
}

/// One name on the path. A folder's opens it: in this tab on a click, or in
/// a tab behind on ⌘-click (Ctrl-click elsewhere) or a middle click.
class _Level extends StatelessWidget {
  const _Level({
    required this.name,
    required this.style,
    required this.keyName,
    this.folderId,
    this.onOpen,
  });

  final String name;
  final TextStyle style;

  /// What the path's keys start with: page-path in the bar, note-path in
  /// the line above a note's title.
  final String keyName;
  final String? folderId;
  final void Function(String folderId, {required bool behind})? onOpen;

  @override
  Widget build(BuildContext context) {
    final text = Text(
      name,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: style,
    );
    final folderId = this.folderId;
    final onOpen = this.onOpen;
    if (folderId == null || onOpen == null) return text;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: Listener(
        onPointerDown: (event) {
          if (event.buttons == kMiddleMouseButton) {
            onOpen(folderId, behind: true);
          }
        },
        child: GestureDetector(
          key: ValueKey('$keyName-open-$folderId'),
          behavior: HitTestBehavior.opaque,
          onTap: () => onOpen(folderId, behind: clickOpensTabBehind()),
          child: Semantics(button: true, child: text),
        ),
      ),
    );
  }
}

/// The save status in the bar, 12 before the collaborators, Kapy AI or More,
/// so the tonal box Kapy AI takes while its panel is open, or on hover, never
/// crowds the words. The slot is always the widest notice, so Saving and
/// Saved coming and going never move the week or the avatars. The words sit
/// on the right of that slot, which keeps them 12 before what follows.
class _Saved extends StatelessWidget {
  const _Saved(this.save);

  final SaveState save;

  @override
  Widget build(BuildContext context) {
    final style = _chrome(
      12,
      16,
      FontWeight.w400,
      context.palette.textTertiary,
    );
    final slot = SaveStatusLabel.slotWidth(
      style,
      MediaQuery.textScalerOf(context),
    );
    return Padding(
      padding: const EdgeInsets.only(right: 12),
      child: ListenableBuilder(
        listenable: save.status,
        builder: (context, _) {
          final notice = SaveStatusLabel.noticeOf(save);
          return SizedBox(
            key: notice == null ? null : const ValueKey('page-saved'),
            width: slot,
            child: notice == null
                ? null
                : Align(
                    alignment: Alignment.centerRight,
                    child: SaveStatusLabel(save, style: style),
                  ),
          );
        },
      ),
    );
  }
}

/// Back to the list a page came from: "← Tasks" on iOS, and on Android
/// Material's arrow alone, as the system back gesture names nothing either.
class PageBackButton extends StatelessWidget {
  const PageBackButton({super.key, required this.to, required this.onPressed});

  final String to;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    if (AppPlatform.isAndroid) {
      return IconButton(
        key: const ValueKey('page-back'),
        tooltip: 'Back',
        onPressed: onPressed,
        color: palette.textPrimary,
        icon: KapyIcon(KapyIcons.arrowBackRounded, size: 18),
      );
    }
    return Semantics(
      button: true,
      label: 'Back to $to',
      excludeSemantics: true,
      onTap: onPressed,
      child: TextButton(
        key: const ValueKey('page-back'),
        onPressed: onPressed,
        style: TextButton.styleFrom(
          minimumSize: const Size(44, 44),
          padding: const EdgeInsets.only(right: 8),
          foregroundColor: palette.textPrimary,
          splashFactory: NoSplash.splashFactory,
          overlayColor: Colors.transparent,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            KapyIcon(
              KapyIcons.arrowBackRounded,
              size: 18,
              color: palette.textPrimary,
            ),
            const SizedBox(width: 8),
            Text(
              to,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: AppTypeScale.body,
                fontWeight: AppWeight.font(AppWeight.regular),
                fontVariations: AppWeight.wght(AppWeight.regular),
                color: palette.textPrimary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
