import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';
import '../core/toast.dart';
import '../data/folders.dart';
import '../data/note.dart';
import 'compact_icon_button.dart';
import 'context_menu.dart';
import 'editor/editor_context_menu.dart';
import 'editor_panes.dart' show NoteDragData, NoteDraggable;
import 'note_tabs.dart' show clickOpensTabBehind;
import 'notes_grouping.dart' show NoteGroup;
import 'notes_list.dart' show NotesFilterChip, NotesGroupHeading, PickBox;
import 'notes_list.dart' show NoteListRowFace, PhoneCardFace;
import 'sidebar.dart' show PhoneDayHeading;
import 'tag_ui.dart' show TagPopover, notesCount;
import 'tonal_button.dart';
import 'touch_sheet.dart';
import 'empty_state.dart';

TextStyle _chrome(
  double size,
  double line,
  FontWeight weight,
  Color color, {
  double? axis,
}) => chromeStyle(
  size: size,
  line: line,
  weight: axis ?? AppWeight.axisOf(weight),
  color: color,
);

/// Where a tree row at [depth] starts: 8 in beside the rail, at a phone's
/// card edge, then 16 more a level, or 24 on a phone (1ZG9-0).
double _indent(int depth, {bool phone = false}) =>
    phone ? (depth - 1) * 24.0 : 8 + (depth - 1) * 16.0;

/// The room a tree row keeps before its icon for the chevron that opens a
/// folder, its gap included: on a phone the chevron's own target, 49 wide so
/// the icon sits 49 in and the glyph's middle 27 in, as 1ZG9-0 measures;
/// 12 and 8 beside the rail. A folder with nothing in it, a note and the
/// naming field keep it too, so every icon at one depth lines up.
double _chevronSlot(bool phone) => phone ? 49 : 12 + 8;

/// A phone tree row's least height, a finger's, and the room over and under
/// its words, which make one line of them 48 tall.
const _phoneRowHeight = 48.0;
const _phoneRowPad = 13.0;

/// A phone tree row's names and titles: the touch row type, regular.
TextStyle _phoneTitle(CalcPalette palette) =>
    _chrome(AppTypeScale.row, 22, FontWeight.w400, palette.textPrimary);

/// A phone tree row's count or date: quiet, with figures of one width.
TextStyle _phoneMeta(CalcPalette palette) => chromeStyle(
  size: 13,
  line: 16,
  weight: AppWeight.regular,
  color: palette.textQuiet,
  tabular: true,
);

/// The first line of a phone tree row's words, as tall as the reader's text
/// size draws it, which the row's icon, chevron, count and date sit beside.
double _phoneFirstLine(BuildContext context) =>
    MediaQuery.textScalerOf(context).scale(AppTypeScale.row) *
    22 /
    AppTypeScale.row;

/// How many lines a phone tree row's name or title takes before it ends in
/// "…": one, as the Notes list's rows, and two at a large text size.
int _phoneTitleLines(BuildContext context) =>
    PhoneCardFace.largeText(context) ? 2 : 1;

/// [child] centred on a phone tree row's first line, [line] tall.
Widget _onLine(double line, Widget child) => SizedBox(
  height: line,
  child: Center(child: child),
);

/// What a refused folder action says.
String folderRefusalText(FolderRefusal refusal) => switch (refusal) {
  FolderRefusal.emptyName => 'Give the folder a name',
  FolderRefusal.longName => 'Use up to $folderNameMax characters',
  FolderRefusal.nameTaken => 'A folder here already has that name',
  FolderRefusal.tooDeep => 'Folders go at most $folderDepthMax levels deep',
  FolderRefusal.intoItself => 'A folder can’t go inside itself',
  FolderRefusal.gone => 'That folder was deleted',
  FolderRefusal.full =>
    'Folders are full. Take some notes out of folders to file more.',
};

/// One line of the folder tree.
sealed class FolderTreeLine {
  const FolderTreeLine();
}

/// A folder, with how many notes are inside it at any depth.
final class FolderLine extends FolderTreeLine {
  const FolderLine(
    this.folder, {
    required this.count,
    required this.open,
    required this.empty,
  });

  final Folder folder;
  final int count;
  final bool open;

  /// Whether it holds no folder and no note, so there is nothing to open.
  final bool empty;
}

/// A note inside an open folder, a level deeper than its folder.
final class NoteLine extends FolderTreeLine {
  const NoteLine(this.note, {required this.depth});

  final Note note;
  final int depth;
}

/// The Folders tab's lines in the order it shows them: the folders by name,
/// and inside each open one its own folders, then its notes in [notes]'
/// order. A note in no folder isn't listed: Add notes, on a folder's page,
/// offers it. A folder's count takes in its folders' notes too, and drawings
/// are never listed or counted. Without [withNotes], only the folders are
/// listed, and a folder with none inside has nothing to open.
List<FolderTreeLine> folderLines(
  FolderTree tree,
  Iterable<Note> notes,
  Set<String> open, {
  bool withNotes = true,
}) {
  final inside = <String, List<Note>>{};
  final counts = <String, int>{};
  for (final note in notes) {
    final folderId = tree.folderOf(note.id);
    if (note.isDrawing || folderId == null) continue;
    (inside[folderId] ??= []).add(note);
    String? at = folderId;
    while (at != null) {
      counts.update(at, (count) => count + 1, ifAbsent: () => 1);
      at = tree.byId(at)?.parentId;
    }
  }
  final lines = <FolderTreeLine>[];
  void add(Folder folder) {
    final folders = tree.childrenOf(folder.id);
    final notes = inside[folder.id] ?? const <Note>[];
    final shown = open.contains(folder.id);
    lines.add(
      FolderLine(
        folder,
        count: counts[folder.id] ?? 0,
        open: shown,
        empty: folders.isEmpty && (notes.isEmpty || !withNotes),
      ),
    );
    if (!shown) return;
    folders.forEach(add);
    if (!withNotes) return;
    for (final note in notes) {
      lines.add(NoteLine(note, depth: folder.depth + 1));
    }
  }

  tree.top.forEach(add);
  return lines;
}

/// The Notes | Folders switch at the foot of the Notes list beside the rail.
/// A note dragged from the notes and held over Folders turns the list to the
/// folders, to be dropped on one.
class NotesFoldersSwitch extends StatefulWidget {
  const NotesFoldersSwitch({
    super.key,
    required this.folders,
    required this.onChanged,
  });

  final bool folders;
  final ValueChanged<bool> onChanged;

  @override
  State<NotesFoldersSwitch> createState() => _NotesFoldersSwitchState();
}

class _NotesFoldersSwitchState extends State<NotesFoldersSwitch> {
  bool? _hovered;

  @override
  Widget build(BuildContext context) {
    final folders = widget.folders;
    final onChanged = widget.onChanged;
    final palette = context.palette;
    final dark = palette.brightness == Brightness.dark;
    Widget segment(bool forFolders) {
      final on = forFolders == folders;
      final colour = on || forFolders == _hovered
          ? palette.textPrimary
          : palette.textSecondary;
      final face = Semantics(
        button: true,
        selected: on,
        child: MouseRegion(
          cursor: on ? MouseCursor.defer : SystemMouseCursors.click,
          child: FocusableActionDetector(
            enabled: !on,
            onShowHoverHighlight: (hovering) =>
                setState(() => _hovered = hovering ? forFolders : null),
            actions: {
              ActivateIntent: CallbackAction<ActivateIntent>(
                onInvoke: (_) => onChanged(forFolders),
              ),
            },
            child: GestureDetector(
              key: ValueKey(
                forFolders ? 'notes-switch-folders' : 'notes-switch-notes',
              ),
              behavior: HitTestBehavior.opaque,
              onTap: on ? null : () => onChanged(forFolders),
              child: Container(
                decoration: on
                    ? BoxDecoration(
                        color: dark
                            ? palette.selectedBackground
                            : palette.segmentSelected,
                        borderRadius: BorderRadius.circular(AppRadii.control),
                        boxShadow: dark
                            ? null
                            : [
                                BoxShadow(
                                  color: palette.separator,
                                  spreadRadius: 0.5,
                                ),
                                const BoxShadow(
                                  color: Color(0x0F000000),
                                  offset: Offset(0, 1),
                                  blurRadius: 2,
                                ),
                              ],
                      )
                    : null,
                alignment: Alignment.center,
                // The icon gives way first in a narrow list or at a large
                // text size, then the word ends in an ellipsis.
                child: LayoutBuilder(
                  builder: (context, box) {
                    final label = forFolders ? 'Folders' : 'Notes';
                    final style = _chrome(13, 15, FontWeight.w400, colour);
                    final words = TextPainter(
                      text: TextSpan(text: label, style: style),
                      textScaler: MediaQuery.textScalerOf(context),
                      textDirection: Directionality.of(context),
                      maxLines: 1,
                    )..layout();
                    final roomy = box.maxWidth >= words.width + 14 + 7;
                    words.dispose();
                    return Row(
                      mainAxisSize: MainAxisSize.min,
                      spacing: 7,
                      children: [
                        if (roomy)
                          KapyIcon(
                            forFolders
                                ? KapyIcons.folderOutlined
                                : KapyIcons.noteOutlined,
                            size: 14,
                            color: colour,
                          ),
                        Flexible(
                          child: Text(
                            label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: style,
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      );
      return Expanded(
        child: forFolders && !on
            ? _DragHold(onHeld: () => onChanged(true), child: face)
            : face,
      );
    }

    // A sunken track, the card's colour in dark and the track's in light,
    // with the chosen side raised in it.
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 17, 16),
      child: Container(
        key: const ValueKey('notes-folders-switch'),
        height: AppControlMetrics.scaleBar(context, 32),
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          color: dark ? palette.cardBackground : palette.trackBackground,
          borderRadius: BorderRadius.circular(9),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [segment(false), segment(true)],
        ),
      ),
    );
  }
}

/// The Folders tab beside the rail: the folder tree with the notes of each
/// open folder, a new folder named at its top, and notes dropped on a folder
/// filed in it. A phone's (M02) lists the notes in no folder after the tree,
/// headed as Home heads a day.
class FoldersTab extends StatefulWidget {
  const FoldersTab({
    super.key,
    required this.store,
    required this.notes,
    required this.open,
    required this.onOpen,
    required this.noteRow,
    this.inFront,
    this.onTab,
    this.header,
    this.phone = false,
    this.newFolder,
    this.onMade,
    this.below,
  });

  final FolderStore store;

  /// In the regular layout, the folder chosen in the tree, whose notes stand
  /// under it as a card of [below.row]s under its name, so the tree, the
  /// folder and the note are on screen together with no step back (p-E-0).
  /// The tree then lists folders alone, and with no folder chosen yet
  /// nothing stands under it.
  final ({Folder? folder, List<Note> notes, Widget Function(Note note) row})?
  below;

  /// What a phone's Folders puts over the tree: its Drawings and Shared
  /// tiles.
  final Widget? header;

  /// A phone's Folders (M02): rows a finger's height, and a long press for a
  /// folder's actions.
  final bool phone;

  /// Notifies when a new folder is wanted at the top of the tree, from New
  /// folder by the search field.
  final Listenable? newFolder;

  /// A folder just named in the tree, which the window shows in the tab in
  /// front with Add notes beside it.
  final ValueChanged<String>? onMade;

  /// The notes it files: the person's own, before any filter narrows them.
  final List<Note> notes;

  /// The folders shown open.
  final Set<String> open;
  final void Function(String folderId, bool open) onOpen;

  /// A note's row in an open folder, its icon [inset] in.
  final Widget Function(Note note, double inset) noteRow;

  /// The folder the tab in front shows, which the tree marks.
  final String? inFront;

  /// Shows a folder in the tab in front, or with [behind] in a new tab behind
  /// it. Null without tabs, where a click opens a folder in the tree.
  final void Function(String folderId, {required bool behind})? onTab;

  @override
  State<FoldersTab> createState() => _FoldersTabState();
}

class _FoldersTabState extends State<FoldersTab> {
  /// The folder whose name is a field.
  String? _renaming;

  /// Whether a new folder is being named, in [_namingIn], null being the top.
  bool _naming = false;
  String? _namingIn;

  final _typedAhead = _TypedAhead();

  /// The name being typed, kept here rather than in its field so a field
  /// built afresh while it is typed, as a list that shifts under it builds
  /// one, goes on from it (KAP-645).
  TextEditingController? _draft;

  /// Starts a name from [initial], all of it chosen, and catches what is
  /// typed until its field has the keyboard.
  void _startDraft([String initial = '']) {
    _dropDraft();
    _draft = TextEditingController(text: initial)
      ..selection = TextSelection(baseOffset: 0, extentOffset: initial.length);
    _typedAhead.start();
  }

  /// Lets the name go, once its field has gone with it.
  void _dropDraft() {
    final draft = _draft;
    _draft = null;
    if (draft != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => draft.dispose());
    }
  }

  FolderStore get _store => widget.store;

  @override
  void initState() {
    super.initState();
    widget.newFolder?.addListener(_newFolder);
  }

  @override
  void didUpdateWidget(FoldersTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.newFolder == widget.newFolder) return;
    oldWidget.newFolder?.removeListener(_newFolder);
    widget.newFolder?.addListener(_newFolder);
  }

  @override
  void dispose() {
    widget.newFolder?.removeListener(_newFolder);
    _typedAhead.stop();
    _dropDraft();
    super.dispose();
  }

  void _stopNaming() => setState(() {
    _typedAhead.stop();
    _dropDraft();
    _renaming = null;
    _naming = false;
    _namingIn = null;
  });

  void _newFolder([String? parentId]) {
    if (parentId != null) widget.onOpen(parentId, true);
    _startDraft();
    setState(() {
      _renaming = null;
      _naming = true;
      _namingIn = parentId;
    });
  }

  FolderRefusal? _submit(String name) {
    final renaming = _renaming;
    final refusal = renaming != null
        ? _store.rename(renaming, name)
        : _store.checkCreate(name, parentId: _namingIn);
    if (refusal != null) return refusal;
    final made = renaming == null
        ? _store.create(name, parentId: _namingIn)
        : null;
    _stopNaming();
    if (made != null) widget.onMade?.call(made.id);
    return null;
  }

  Future<void> _showMenu(Offset position, Folder folder) async {
    var spot = spotAt(position);
    final choice = await showFolderMenu(
      context,
      position,
      folder,
      onClosed: (placed) => spot = placed,
      onSubmenu: (action, beside) => runFolderAction(
        context,
        action,
        beside,
        store: _store,
        notes: widget.notes,
        folder: folder,
      ),
    );
    if (!mounted) return;
    switch (choice) {
      case 'rename':
        _startDraft(folder.name);
        setState(() {
          _naming = false;
          _renaming = folder.id;
        });
      case 'new':
        _newFolder(folder.id);
      case final action?:
        await runFolderAction(
          context,
          action,
          spot,
          store: _store,
          notes: widget.notes,
          folder: folder,
        );
    }
  }

  @override
  Widget build(BuildContext context) =>
      ListenableBuilder(listenable: _store, builder: (context, _) => _list());

  Widget _list() {
    final tree = folderLines(
      _store.tree,
      widget.notes,
      widget.open,
      withNotes: widget.below == null,
    );
    final rows = <WidgetBuilder>[];
    final card = <WidgetBuilder>[];
    void add(WidgetBuilder build, {double gap = 2}) {
      if (widget.phone) return card.add(build);
      if (rows.isNotEmpty) rows.add((_) => SizedBox(height: gap));
      rows.add(
        (context) => Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: build(context),
        ),
      );
    }

    double inset(int depth) =>
        _indent(depth, phone: widget.phone) + _chevronSlot(widget.phone);

    if (widget.header case final header?) rows.add((_) => header);
    Widget field(int depth) => _FolderNameField(
      key: ValueKey(('folder-name', _typedAhead.asked)),
      inset: inset(depth),
      draft: _draft,
      typedAhead: _typedAhead,
      onSubmit: _submit,
      onCancel: _stopNaming,
    );

    // A new folder is named at the top, under the button that asked.
    final namingTop = _naming && _namingIn == null;
    if (tree.isEmpty && !namingTop) {
      const empty = EmptyState.list(
        title: 'No folders yet',
        detail: 'Make a folder, then pick the notes that go in it.',
      );
      if (!widget.phone) return empty;
      rows.add((_) => empty);
    }
    if (namingTop) add((_) => field(1));
    for (final line in tree) {
      switch (line) {
        case FolderLine(:final folder):
          Widget row({bool dropping = false}) => _FolderRow(
            key: ValueKey('folder-${folder.id}'),
            phone: widget.phone,
            line: line,
            selected: folder.id == widget.inFront,
            dropping: dropping,
            onToggle: () => widget.onOpen(folder.id, !line.open),
            onTab: switch (widget.onTab) {
              final onTab? => ({required behind}) {
                if (!behind && !line.open && !line.empty) {
                  widget.onOpen(folder.id, true);
                }
                onTab(folder.id, behind: behind);
              },
              null => null,
            },
            onMenu: (position) => unawaited(_showMenu(position, folder)),
          );
          add(
            (_) => folder.id == _renaming
                ? field(folder.depth)
                : widget.phone
                ? row()
                : _FolderDrop(
                    tree: _store.tree,
                    folderId: folder.id,
                    onDrop: (noteIds) =>
                        fileNotes(context, _store, noteIds, folder.id),
                    builder: (_, over) => row(dropping: over),
                  ),
          );
          if (_naming && _namingIn == folder.id) {
            add((_) => field(folder.depth + 1));
          }
        case NoteLine(:final note, :final depth):
          add((_) => widget.noteRow(note, inset(depth)));
      }
    }
    for (final (index, build) in card.indexed) {
      rows.add(
        (context) => _CardSlice(
          first: index == 0,
          last: index == card.length - 1,
          child: build(context),
        ),
      );
    }
    if (widget.below case (folder: final folder?, :final notes, :final row)) {
      rows.add(
        (_) => Padding(
          key: const ValueKey('folders-below-heading'),
          padding: const EdgeInsets.fromLTRB(20, 22, 20, 12),
          child: PhoneDayHeading(
            lead: folder.name,
            date: notesCount(notes.length),
          ),
        ),
      );
      for (final (index, note) in notes.indexed) {
        rows.add(
          (context) => _CardSlice(
            first: index == 0,
            last: index == notes.length - 1,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (index > 0)
                  Divider(
                    height: AppHairline.of(context),
                    thickness: AppHairline.of(context),
                    indent: NoteListRowFace.textStart,
                    color: context.palette.pageBorder,
                  ),
                row(note),
              ],
            ),
          ),
        );
      }
    }
    return ListView.builder(
      key: const ValueKey('folders-tab'),
      padding: const EdgeInsets.only(top: 4, bottom: 40),
      itemCount: rows.length,
      itemBuilder: (context, index) => rows[index](context),
    );
  }
}

/// A folder in the tree: the chevron that opens it, its icon and name, and
/// how many notes are inside, which gives way to its actions under the
/// pointer. Right-click opens the same actions. With tabs, a click shows the
/// folder in the tab in front, and ⌘-click (Ctrl-click off a Mac) or a
/// middle click in a tab behind it; without them, a click opens it here.
class _FolderRow extends StatefulWidget {
  const _FolderRow({
    super.key,
    required this.phone,
    required this.line,
    required this.selected,
    required this.onToggle,
    required this.onTab,
    required this.onMenu,
    this.dropping = false,
  });

  final bool phone;
  final FolderLine line;

  /// Whether the tab in front shows it.
  final bool selected;

  /// Whether notes dragged over it would be filed in it if let go.
  final bool dropping;
  final VoidCallback onToggle;
  final void Function({required bool behind})? onTab;
  final ValueChanged<Offset> onMenu;

  @override
  State<_FolderRow> createState() => _FolderRowState();
}

class _FolderRowState extends State<_FolderRow> {
  bool _hovering = false;

  @override
  Widget build(BuildContext context) =>
      widget.phone ? _phoneRow(context) : _desktopRow(context);

  /// Opens or closes the folder, and on a phone tells VoiceOver and TalkBack
  /// which it did.
  void _toggle() {
    final line = widget.line;
    widget.onToggle();
    if (!widget.phone) return;
    unawaited(
      SemanticsService.sendAnnouncement(
        View.of(context),
        '${line.folder.name}, ${line.open ? 'collapsed' : 'expanded'}',
        Directionality.of(context),
      ),
    );
  }

  /// A phone's row, 1ZG9-0's: the chevron's own target from the row's start
  /// to just short of the folder icon, then the icon, the name, on two lines
  /// at a large text size, and the quiet count, the whole row a finger's height or more.
  /// A tap opens the folder, and a long press its actions. A screen reader
  /// reads it as "Work, folder, 3 notes, expanded", then its chevron.
  Widget _phoneRow(BuildContext context) {
    final palette = context.palette;
    final line = widget.line;
    final folder = line.folder;
    final onTab = widget.onTab;
    final indent = _indent(folder.depth, phone: true);
    final first = _phoneFirstLine(context);
    final VoidCallback? onTap = onTab != null
        ? () => onTab(behind: false)
        : line.empty
        ? null
        : _toggle;
    Offset middle() {
      final box = context.findRenderObject() as RenderBox?;
      return box == null
          ? Offset.zero
          : box.localToGlobal(box.size.center(Offset.zero));
    }

    return Semantics(
      container: true,
      explicitChildNodes: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onTap: onTap,
        onSecondaryTapUp: (details) => widget.onMenu(details.globalPosition),
        onLongPressStart: (details) => widget.onMenu(details.globalPosition),
        child: Container(
          constraints: const BoxConstraints(minHeight: _phoneRowHeight),
          decoration: BoxDecoration(
            color: widget.dropping || widget.selected
                ? palette.selectedBackground
                : null,
            borderRadius: BorderRadius.circular(AppRadii.control),
          ),
          child: Stack(
            children: [
              Semantics(
                sortKey: const OrdinalSortKey(0),
                button: true,
                selected: widget.selected,
                label: [
                  folder.name,
                  'folder',
                  if (line.count > 0) notesCount(line.count),
                  if (!line.empty) line.open ? 'expanded' : 'collapsed',
                ].join(', '),
                onTap: onTap,
                onLongPress: () => widget.onMenu(middle()),
                child: ExcludeSemantics(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(
                      indent + _chevronSlot(true),
                      _phoneRowPad,
                      16,
                      _phoneRowPad,
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _onLine(
                          first,
                          KapyIcon(
                            KapyIcons.folderOutlined,
                            size: 20,
                            color: palette.textSecondary,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            folder.name,
                            maxLines: _phoneTitleLines(context),
                            overflow: TextOverflow.ellipsis,
                            style: _phoneTitle(palette),
                          ),
                        ),
                        if (line.count > 0) ...[
                          const SizedBox(width: 12),
                          _onLine(
                            first,
                            Text('${line.count}', style: _phoneMeta(palette)),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
              if (!line.empty)
                Positioned(
                  left: indent,
                  top: 0,
                  bottom: 0,
                  width: _chevronSlot(true),
                  child: Semantics(
                    sortKey: const OrdinalSortKey(1),
                    button: true,
                    expanded: line.open,
                    label: line.open
                        ? 'Hide what is in ${folder.name}'
                        : 'Show what is in ${folder.name}',
                    onTap: _toggle,
                    child: GestureDetector(
                      key: ValueKey('folder-chevron-${folder.id}'),
                      behavior: HitTestBehavior.opaque,
                      excludeFromSemantics: true,
                      onTap: _toggle,
                      child: Padding(
                        padding: const EdgeInsets.only(
                          left: 21,
                          top: _phoneRowPad,
                        ),
                        child: Align(
                          alignment: Alignment.topLeft,
                          child: _onLine(
                            first,
                            ExcludeSemantics(
                              child: KapyIcon(
                                line.open
                                    ? KapyIcons.chevronDownRounded
                                    : KapyIcons.chevronRightRounded,
                                size: 12,
                                color: palette.textTertiary,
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
    );
  }

  Widget _desktopRow(BuildContext context) {
    final palette = context.palette;
    final line = widget.line;
    final folder = line.folder;
    final onTab = widget.onTab;
    final selected = widget.selected;
    final dropping = widget.dropping;
    // While notes are carried, a row answers the drag rather than the pointer.
    final hovering = _hovering && NoteDraggable.carrying.value == null;
    final chevron = SizedBox(
      width: _chevronSlot(false),
      height: double.infinity,
      child: line.empty
          ? null
          : Align(
              alignment: Alignment.centerLeft,
              child: KapyIcon(
                line.open
                    ? KapyIcons.chevronDownRounded
                    : KapyIcons.chevronRightRounded,
                size: 12,
                color: palette.textTertiary,
              ),
            ),
    );
    return MouseRegion(
      cursor: line.empty && onTab == null
          ? MouseCursor.defer
          : SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovering = true),
      onExit: (_) => setState(() => _hovering = false),
      child: Semantics(
        button: onTab != null || !line.empty,
        selected: selected,
        expanded: line.empty ? null : line.open,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTab != null
              ? () => onTab(behind: clickOpensTabBehind())
              : line.empty
              ? null
              : _toggle,
          onTertiaryTapUp: onTab == null ? null : (_) => onTab(behind: true),
          onSecondaryTapUp: (details) => widget.onMenu(details.globalPosition),
          child: Container(
            height: AppControlMetrics.scaleBar(context, 32),
            padding: EdgeInsets.only(
              left: _indent(folder.depth),
              right: hovering ? 4 : 8,
            ),
            decoration: BoxDecoration(
              color: dropping || selected
                  ? palette.selectedBackground
                  : hovering
                  ? palette.windowHover
                  : null,
              borderRadius: BorderRadius.circular(AppRadii.control),
            ),
            child: Row(
              children: [
                if (onTab == null || line.empty)
                  chevron
                else
                  Semantics(
                    button: true,
                    label: line.open
                        ? 'Hide what is in ${folder.name}'
                        : 'Show what is in ${folder.name}',
                    child: GestureDetector(
                      key: ValueKey('folder-chevron-${folder.id}'),
                      behavior: HitTestBehavior.opaque,
                      onTap: _toggle,
                      child: chevron,
                    ),
                  ),
                KapyIcon(
                  KapyIcons.folderOutlined,
                  size: 16,
                  color: palette.textSecondary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    folder.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: _chrome(
                      13,
                      16,
                      FontWeight.w400,
                      palette.textPrimary,
                      axis: AppWeight.regular,
                    ),
                  ),
                ),
                if (hovering)
                  Builder(
                    builder: (button) => CompactIconButton(
                      key: ValueKey('folder-actions-${folder.id}'),
                      tooltip: 'Folder actions',
                      foregroundColor: palette.textTertiary,
                      onPressed: () {
                        final box = button.findRenderObject() as RenderBox?;
                        widget.onMenu(
                          box == null
                              ? Offset.zero
                              : box.localToGlobal(
                                  box.size.bottomRight(Offset.zero),
                                ),
                        );
                      },
                      icon: KapyIcon(
                        KapyIcons.moreVerticalRounded,
                        size: AppControlMetrics.iconAdornment,
                      ),
                    ),
                  )
                else if (line.count > 0) ...[
                  const SizedBox(width: 8),
                  Semantics(
                    label: notesCount(line.count),
                    child: ExcludeSemantics(
                      child: Text(
                        '${line.count}',
                        style:
                            _chrome(
                              12,
                              16,
                              FontWeight.w400,
                              palette.textQuiet,
                            ).copyWith(
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A phone's folder list is one card, built a row at a time so a long tree
/// stays lazy: the first row rounds its top and the last its foot.
class _CardSlice extends StatelessWidget {
  const _CardSlice({
    required this.first,
    required this.last,
    required this.child,
  });

  final bool first;
  final bool last;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final corners = BorderRadius.vertical(
      top: Radius.circular(first ? AppRadii.phoneList : 0),
      bottom: Radius.circular(last ? AppRadii.phoneList : 0),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: CustomPaint(
        painter: _SliceFill(
          colour: context.palette.cardBackground,
          corners: corners,
          bleed: !last,
        ),
        child: ClipRRect(borderRadius: corners, child: child),
      ),
    );
  }
}

/// A [_CardSlice]'s fill. One that isn't the last runs a pixel on under the
/// slice after it, so rows that end part-way through a pixel, as they do at
/// a large text size, leave no faint line between them.
class _SliceFill extends CustomPainter {
  const _SliceFill({
    required this.colour,
    required this.corners,
    required this.bleed,
  });

  final Color colour;
  final BorderRadius corners;
  final bool bleed;

  @override
  void paint(Canvas canvas, Size size) => canvas.drawRRect(
    corners.toRRect(
      Offset.zero & Size(size.width, size.height + (bleed ? 1 : 0)),
    ),
    Paint()..color = colour,
  );

  @override
  bool shouldRepaint(_SliceFill old) =>
      old.colour != colour || old.corners != corners || old.bleed != bleed;
}

/// New folder, under the search field while the list shows the folders: as
/// wide as the list, and in the same place however many folders there are.
class NewFolderButton extends StatelessWidget {
  const NewFolderButton({super.key, required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final radius = BorderRadius.circular(AppRadii.control);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Material(
        color: palette.cardBackground,
        shape: RoundedRectangleBorder(borderRadius: radius),
        child: InkWell(
          key: const ValueKey('folders-new'),
          borderRadius: radius,
          hoverColor: palette.hoverWash,
          onTap: onPressed,
          child: SizedBox(
            height: AppControlMetrics.scaleBar(context, 32),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                KapyIcon(
                  KapyIcons.folderAddOutlined,
                  size: 16,
                  color: palette.accentText,
                ),
                const SizedBox(width: 8),
                Text(
                  'New folder',
                  style: _chrome(
                    13,
                    18,
                    FontWeight.w400,
                    palette.textSecondary,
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

/// What is typed between asking for a folder's name field and the field
/// having the keyboard: a frame at least, and many on a busy machine, when
/// those keys would otherwise go nowhere (KAP-645). The field starts from
/// them, and an Enter among them keeps the name.
class _TypedAhead {
  String _typed = '';
  bool _enter = false;
  bool _catching = false;
  bool _built = false;

  /// Counts the fields asked for, so that each is built afresh and takes
  /// what was typed for it, even where one stood already.
  int asked = 0;

  /// Catches keys until the field has the keyboard. A field the next frame
  /// doesn't build, as one at the top of a list scrolled away from it,
  /// would never take them, so then it stops there.
  void start() {
    stop();
    asked++;
    _catching = true;
    _built = false;
    HardwareKeyboard.instance.addHandler(_key);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_built) stop();
    });
  }

  /// Told by the field as it is built: keys go on being caught for it until
  /// it [take]s them.
  void built() => _built = true;

  void stop() {
    if (_catching) HardwareKeyboard.instance.removeHandler(_key);
    _catching = false;
    _typed = '';
    _enter = false;
  }

  ({String text, bool enter}) take() {
    final taken = (text: _typed, enter: _enter);
    stop();
    return taken;
  }

  bool _key(KeyEvent event) {
    final keys = HardwareKeyboard.instance;
    if (event is KeyUpEvent ||
        _enter ||
        keys.isControlPressed ||
        keys.isMetaPressed ||
        keys.isAltPressed) {
      return false;
    }
    switch (event.logicalKey) {
      case LogicalKeyboardKey.enter || LogicalKeyboardKey.numpadEnter:
        _enter = true;
        return true;
      case LogicalKeyboardKey.backspace when _typed.isNotEmpty:
        _typed = _typed.characters.skipLast(1).toString();
        return true;
    }
    final character = event.character;
    if (character == null ||
        character.runes.any((rune) => rune < 0x20 || rune == 0x7f)) {
      return false;
    }
    _typed += character;
    return true;
  }
}

/// A folder's name as a field, in place of its row or of New folder: ↵
/// keeps it, esc or a click elsewhere leaves it, and a refused name says why
/// under it.
class _FolderNameField extends StatefulWidget {
  const _FolderNameField({
    super.key,
    required this.inset,
    this.initial = '',
    this.draft,
    this.typedAhead,
    required this.onSubmit,
    required this.onCancel,
  });

  /// How far in its folder icon sits: at the tree's indent for its depth
  /// there, or near the edge where it floats.
  final double inset;
  final String initial;

  /// The name, where it outlives the field; else the field holds its own,
  /// from [initial].
  final TextEditingController? draft;

  /// What was typed before the field had the keyboard, taken as it gets it
  /// and started from.
  final _TypedAhead? typedAhead;
  final FolderRefusal? Function(String name) onSubmit;
  final VoidCallback onCancel;

  @override
  State<_FolderNameField> createState() => _FolderNameFieldState();
}

class _FolderNameFieldState extends State<_FolderNameField> {
  late final _name =
      widget.draft ??
      (TextEditingController(text: widget.initial)
        ..selection = TextSelection(
          baseOffset: 0,
          extentOffset: widget.initial.length,
        ));
  final _focus = FocusNode();
  FolderRefusal? _refusal;
  bool _took = false;

  /// The field takes the keyboard once it is built, wherever it was: a menu
  /// that opened it hands the keyboard back to what it was opened from as it
  /// closes, and autofocus gives way to that. What was typed till then is
  /// taken once it has the keyboard, or a frame after it asked for it where
  /// something kept it.
  @override
  void initState() {
    super.initState();
    widget.typedAhead?.built();
    _focus.addListener(() {
      if (_focus.hasFocus) _takeTyped();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _focus.requestFocus();
      WidgetsBinding.instance
        ..addPostFrameCallback((_) {
          if (mounted) _takeTyped();
        })
        ..scheduleFrame();
    });
  }

  void _takeTyped() {
    if (_took) return;
    _took = true;
    final (:text, :enter) =
        widget.typedAhead?.take() ?? (text: '', enter: false);
    if (text.isNotEmpty) {
      final kept = text.characters.take(folderNameMax).toString();
      _name.value = TextEditingValue(
        text: kept,
        selection: TextSelection.collapsed(offset: kept.length),
      );
    }
    if (enter) _submit(_name.text);
  }

  void _submit(String name) {
    final refusal = widget.onSubmit(name);
    if (refusal != null) setState(() => _refusal = refusal);
  }

  @override
  void dispose() {
    if (widget.draft == null) _name.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final error = Theme.of(context).colorScheme.error;
    final refusal = _refusal;
    final start = widget.inset;
    return TapRegion(
      onTapOutside: (_) => widget.onCancel(),
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): widget.onCancel,
        },
        child: Material(
          type: MaterialType.transparency,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                height: AppControlMetrics.scaleBar(context, 32),
                padding: EdgeInsets.only(left: start, right: 8),
                decoration: BoxDecoration(
                  color: palette.wellBackground,
                  border: Border.fromBorderSide(
                    refusal == null
                        ? palette.focusEdge
                        : BorderSide(color: error),
                  ),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  children: [
                    KapyIcon(
                      KapyIcons.folderOutlined,
                      size: 16,
                      color: palette.textSecondary,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        key: const ValueKey('folder-name-field'),
                        contextMenuBuilder: kapyTextFieldMenu,
                        controller: _name,
                        focusNode: _focus,
                        autofocus: true,
                        inputFormatters: [
                          LengthLimitingTextInputFormatter(folderNameMax),
                        ],
                        onChanged: (_) {
                          if (_refusal != null) setState(() => _refusal = null);
                        },
                        onEditingComplete: () {},
                        onSubmitted: _submit,
                        style: _chrome(
                          13,
                          16,
                          FontWeight.w400,
                          palette.textPrimary,
                        ),
                        decoration: InputDecoration.collapsed(
                          hintText: 'Folder name',
                          hintStyle: _chrome(
                            13,
                            16,
                            FontWeight.w400,
                            palette.textTertiary,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              if (refusal != null)
                Padding(
                  padding: EdgeInsets.fromLTRB(start, 4, 8, 2),
                  child: Text(
                    folderRefusalText(refusal),
                    key: const ValueKey('folder-name-refused'),
                    style: _chrome(12, 16, FontWeight.w400, error),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A note inside an open folder: its icon [inset] in, as its folder's own
/// folders', and its title on a 32 row. The open note's row is raised, with
/// a firmer title.
class TreeNoteFace extends StatelessWidget {
  const TreeNoteFace({
    super.key,
    required this.note,
    required this.inset,
    required this.selected,
    required this.hovering,
    this.ringed = false,
  });

  final Note note;
  final double inset;
  final bool selected;
  final bool hovering;
  final bool ringed;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final colour = selected ? palette.textPrimary : palette.textSecondary;
    return Container(
      height: AppControlMetrics.scaleBar(context, 32),
      padding: EdgeInsets.only(left: inset, right: 8),
      decoration: BoxDecoration(
        color: selected
            ? palette.selectedBackground
            : hovering
            ? palette.windowHover
            : null,
        borderRadius: BorderRadius.circular(8),
      ),
      foregroundDecoration: ringed
          ? BoxDecoration(
              border: Border.all(color: palette.selectedBorder),
              borderRadius: BorderRadius.circular(8),
            )
          : null,
      child: Row(
        children: [
          KapyIcon(KapyIcons.noteOutlined, size: 16, color: colour),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              note.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: _chrome(
                13,
                16,
                FontWeight.w400,
                colour,
                axis: selected ? AppWeight.regular : AppWeight.regular,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A note inside an open folder on a phone, 1ZG9-0's note row: a tree step
/// under its folder, its 20 pt icon where a folder inside would put its own
/// and its title where that folder's name would start, in the folder names'
/// type, and the day it changed in the counts' quiet column. The whole row,
/// a finger's height or more, is the target. At a large text size the title
/// takes up to two lines and the day goes under it.
class PhoneTreeNoteFace extends StatelessWidget {
  const PhoneTreeNoteFace({
    super.key,
    required this.note,
    required this.inset,
    required this.date,
    required this.selected,
  });

  final Note note;
  final double inset;
  final String date;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final first = _phoneFirstLine(context);
    final below = PhoneCardFace.largeText(context);
    final day = Text(date, maxLines: 1, style: _phoneMeta(palette));
    return Container(
      constraints: const BoxConstraints(minHeight: _phoneRowHeight),
      padding: EdgeInsets.fromLTRB(inset, _phoneRowPad, 16, _phoneRowPad),
      decoration: BoxDecoration(
        color: selected ? palette.selectedBackground : null,
        borderRadius: BorderRadius.circular(AppRadii.control),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _onLine(
            first,
            ExcludeSemantics(
              child: KapyIcon(
                KapyIcons.noteOutlined,
                size: 20,
                color: palette.textSecondary,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  note.title,
                  maxLines: _phoneTitleLines(context),
                  overflow: TextOverflow.ellipsis,
                  style: _phoneTitle(palette),
                ),
                if (below) ...[const SizedBox(height: 2), day],
              ],
            ),
          ),
          if (!below) ...[const SizedBox(width: 12), _onLine(first, day)],
        ],
      ),
    );
  }
}

/// Move to folder… on a note's menu, or on the picked notes': opens the
/// folder list from [spot], or with [beside] beside the menu still open
/// there, and files them where it picks, as [fileNotes] does. Says whether
/// that menu closes: not when esc came back to it.
Future<bool> moveNotesToFolder(
  BuildContext context,
  MenuSpot spot,
  FolderStore store,
  List<String> noteIds, {
  bool beside = false,
}) async {
  final picked = await _pickFolderAt(
    context,
    spot,
    store: store,
    current: {for (final id in noteIds) store.tree.folderOf(id)},
    check: (folderId) => store.checkFile(noteIds, folderId),
    beside: beside,
  );
  if (picked == null) return true;
  if (!picked.picked) return false;
  // A row the picker came from can be gone by now, as a folder made in it
  // reshuffles the tree; the notes go where they were sent all the same.
  if (!context.mounted) {
    store.file(noteIds, picked.folderId);
    return true;
  }
  fileNotes(context, store, noteIds, picked.folderId);
  return true;
}

/// Files [noteIds] in [folderId], null being My notes, and says where, with
/// an Undo that puts each back where it was: added, when Add notes did it,
/// and moved otherwise.
void fileNotes(
  BuildContext context,
  FolderStore store,
  List<String> noteIds,
  String? folderId, {
  bool adding = false,
}) {
  final from = {for (final id in noteIds) id: store.tree.folderOf(id)};
  final moving = [
    for (final id in noteIds)
      if (from[id] != folderId) id,
  ];
  if (moving.isEmpty) return;
  final refusal = store.file(moving, folderId);
  if (refusal != null) {
    Toast.show(context, folderRefusalText(refusal), isError: true);
    return;
  }
  final place = _placeName(store.tree, folderId);
  final verb = adding ? 'Added' : 'Moved';
  Toast.show(
    context,
    moving.length == 1
        ? '$verb to $place'
        : '$verb ${moving.length} notes to $place',
    action: 'Undo',
    onAction: () {
      final refusals = [
        for (final folderId in {for (final id in moving) from[id]})
          ?store.file([
            for (final id in moving)
              if (from[id] == folderId) id,
          ], folderId),
      ];
      if (refusals.isNotEmpty && context.mounted) {
        Toast.show(context, folderRefusalText(refusals.first), isError: true);
      }
    },
  );
}

/// A folder's actions, Delete apart from the rest: on its row in the tree
/// and on the page's More while it is in front. Its card on a folder's page
/// leaves out New folder inside, as a folder made there wouldn't show.
List<List<KapyMenuAction>> folderActions({bool newInside = true}) => [
  [
    const KapyMenuAction(
      value: 'rename',
      label: 'Rename',
      icon: KapyIcons.editOutlined,
    ),
    if (newInside)
      const KapyMenuAction(
        value: 'new',
        label: 'New folder inside',
        icon: KapyIcons.folderAddOutlined,
      ),
    const KapyMenuAction(
      value: 'move',
      label: 'Move to…',
      icon: KapyIcons.folderMoveOutlined,
      submenu: true,
    ),
  ],
  [
    const KapyMenuAction(
      value: 'delete',
      label: 'Delete folder…',
      icon: KapyIcons.deleteOutlined,
      destructive: true,
    ),
  ],
];

/// [folder]'s menu at [position], and the action picked from it. [onClosed]
/// is told where the menu sat, for the list or the field its action opens,
/// and [onSubmenu] runs Move to… beside the open menu, as [runFolderAction]
/// does.
Future<String?> showFolderMenu(
  BuildContext context,
  Offset position,
  Folder folder, {
  bool newInside = true,
  ValueSetter<MenuSpot>? onClosed,
  required Future<bool> Function(String action, MenuSpot beside) onSubmenu,
}) {
  final groups = folderActions(newInside: newInside);
  return showKapyContextMenu<String>(
    context: context,
    globalPosition: position,
    onClosed: onClosed,
    submenus: submenusOf(groups.expand((group) => group)),
    onSubmenu: onSubmenu,
    items: kapyMenuItems((
      heading: null,
      groups: groups,
    ), key: (value) => '$value-folder-${folder.id}'),
  );
}

/// Does [action], one of [folderActions], to [folder] from a menu that sat
/// at [spot]. Rename and New folder inside take the name in a field there,
/// and Move to… opens the folder list beside the menu. [notes] are the ones
/// folders hold, which Delete counts. Says whether the menu closes after,
/// as [showKapyContextMenu]'s onSubmenu asks: not when esc in Move to…'s
/// list came back to it.
Future<bool> runFolderAction(
  BuildContext context,
  String action,
  MenuSpot spot, {
  required FolderStore store,
  required List<Note> notes,
  required Folder folder,
}) async {
  switch (action) {
    case 'rename':
      await _nameFolderAt(
        context,
        spot,
        initial: folder.name,
        submit: (name) => store.rename(folder.id, name),
      );
    case 'new':
      await _nameFolderAt(
        context,
        spot,
        submit: (name) {
          final refusal = store.checkCreate(name, parentId: folder.id);
          if (refusal == null) store.create(name, parentId: folder.id);
          return refusal;
        },
      );
    case 'move':
      return _moveFolder(context, spot, store, folder);
    case 'delete':
      await _deleteFolder(context, store, notes, folder);
  }
  return true;
}

/// A field from [spot] that names a folder, starting from [initial]. ↵
/// hands the name to [submit] and closes, unless [submit] says why not; esc
/// or a click outside closes it.
Future<void> _nameFolderAt(
  BuildContext context,
  MenuSpot spot, {
  String initial = '',
  required FolderRefusal? Function(String name) submit,
}) => showKapyPopover<void>(
  context: context,
  barrierDismissible: false,
  barrierLabel: 'Close',
  pageBuilder: (context, _, _) => CustomSingleChildLayout(
    delegate: PopoverAtSpot(spot, mediaPadding: MediaQuery.paddingOf(context)),
    child: TagPopover(
      key: const ValueKey('folder-name-popover'),
      child: _FolderNameField(
        inset: 9,
        initial: initial,
        onSubmit: (name) {
          final refusal = submit(name);
          if (refusal == null) Navigator.of(context).pop();
          return refusal;
        },
        onCancel: () => Navigator.of(context).pop(),
      ),
    ),
  ),
);

/// Asks once, deletes, and offers Undo, which puts the folder back with
/// whatever is still in it. Nothing in it is deleted: it moves up a level.
Future<void> _deleteFolder(
  BuildContext context,
  FolderStore store,
  List<Note> notes,
  Folder folder,
) {
  final tree = store.tree;
  final held = tree.notesIn(notes, folder.id).length;
  final folders = tree.childrenOf(folder.id).length;
  final into = _placeName(tree, folder.parentId);
  final what = _contents(held, folders);
  final content = switch ((held, folders)) {
    (0, 0) => 'It’s empty.',
    (1, 0) => 'Its note moves to $into.',
    (0, 1) => 'Its folder moves to $into.',
    _ => 'Its ${what.join(' and ')} move to $into.',
  };
  return showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text('Delete “${folder.name}”?'),
      content: Text(content),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const ValueKey('folder-delete-confirm'),
          style: KapyTheme.destructiveButton(context),
          onPressed: () {
            store.delete(folder.id);
            Toast.show(
              context,
              'Deleted “${folder.name}”',
              action: 'Undo',
              onAction: () => store.restore(folder.id),
            );
            Navigator.of(context).pop();
          },
          child: const Text('Delete'),
        ),
      ],
    ),
  );
}

/// Move to… on a folder's menu: opens the folder list beside the menu,
/// moves the folder with everything in it, and says where, with an Undo
/// that puts it back. Says whether the menu closes: not when esc came back
/// to it.
Future<bool> _moveFolder(
  BuildContext context,
  MenuSpot spot,
  FolderStore store,
  Folder folder,
) async {
  final from = folder.parentId;
  final picked = await _pickFolderAt(
    context,
    spot,
    store: store,
    current: {from},
    moving: folder.id,
    check: (parentId) => store.checkMove(folder.id, parentId: parentId),
    beside: true,
  );
  if (picked == null) return true;
  if (!picked.picked) return false;
  if (picked.folderId == from) return true;
  final refusal = store.move(folder.id, parentId: picked.folderId);
  if (!context.mounted) return true;
  if (refusal != null) {
    Toast.show(context, folderRefusalText(refusal), isError: true);
    return true;
  }
  Toast.show(
    context,
    'Moved “${folder.name}” to ${_placeName(store.tree, picked.folderId)}',
    action: 'Undo',
    onAction: () => store.move(folder.id, parentId: from),
  );
  return true;
}

/// A place as the toasts and the delete question name it: a folder's name
/// in quotes, or My notes.
String _placeName(FolderTree tree, String? folderId) =>
    switch (folderId == null ? null : tree.byId(folderId)) {
      final folder? => '“${folder.name}”',
      null => 'My notes',
    };

/// Opens the folder list from [spot] and returns the place picked: a
/// folder's id, or null for My notes. With [beside], it opens beside the
/// menu at [spot], as a submenu does, rather than in its place. Esc returns
/// nothing picked, to go back to that menu, and a click outside returns
/// nothing at all.
Future<({String? folderId, bool picked})?> _pickFolderAt(
  BuildContext context,
  MenuSpot spot, {
  required FolderStore store,
  required Set<String?> current,
  String? moving,
  required FolderRefusal? Function(String? folderId) check,
  bool beside = false,
}) => showKapyPopover<({String? folderId, bool picked})>(
  context: context,
  barrierLabel: 'Close folders',
  pageBuilder: (context, _, _) => CustomSingleChildLayout(
    delegate: PopoverAtSpot(
      spot,
      mediaPadding: MediaQuery.paddingOf(context),
      beside: beside,
    ),
    child: _FolderPicker(
      store: store,
      current: current,
      moving: moving,
      check: check,
      onPicked: (folderId) =>
          Navigator.of(context).pop((folderId: folderId, picked: true)),
      onClose: () => Navigator.of(context).pop((folderId: null, picked: false)),
    ),
  ),
);

/// A place in the folder list: a folder, or My notes for none.
class _Place {
  const _Place(this.folder, {this.enabled = true});

  final Folder? folder;
  final bool enabled;
}

/// One field that finds a folder, over My notes and every folder with the
/// place the note or folder is in now ticked. ↵ picks, ↑↓ move, esc closes.
/// A folder being moved can't go into itself or its own folders, which are
/// greyed out; a note can also go into a new folder named in the field.
class _FolderPicker extends StatefulWidget {
  const _FolderPicker({
    required this.store,
    required this.current,
    this.moving,
    required this.check,
    required this.onPicked,
    required this.onClose,
  });

  final FolderStore store;

  /// Where the notes or the folder are now, null being My notes. Each is
  /// ticked, and picking the one place they all are closes the list.
  final Set<String?> current;

  /// The folder being moved, or null when a note is being filed.
  final String? moving;

  /// Why a place can't be picked, which the list says instead of closing.
  final FolderRefusal? Function(String? folderId) check;
  final ValueChanged<String?> onPicked;
  final VoidCallback onClose;

  @override
  State<_FolderPicker> createState() => _FolderPickerState();
}

class _FolderPickerState extends State<_FolderPicker> {
  static const double _rowHeight = 30;

  final _query = TextEditingController();
  final _scroll = ScrollController();
  int _at = 0;
  FolderRefusal? _refusal;

  @override
  void dispose() {
    _query.dispose();
    _scroll.dispose();
    super.dispose();
  }

  /// Scrolls the list just far enough to show the row at [index], as ↑↓
  /// reach past either end of what shows.
  void _reveal(int index) {
    if (!_scroll.hasClients) return;
    final position = _scroll.position;
    final top = index * _rowHeight;
    final bottom = top + _rowHeight - position.viewportDimension;
    if (position.pixels > top) {
      position.jumpTo(top);
    } else if (position.pixels < bottom) {
      position.jumpTo(bottom);
    }
  }

  /// My notes and every folder in the tree's order, or those whose names
  /// hold what's typed.
  List<_Place> _places() {
    final tree = widget.store.tree;
    final moving = widget.moving;
    final query = _query.text.trim().toLowerCase();
    final places = <_Place>[
      if (query.isEmpty || 'my notes'.contains(query)) const _Place(null),
    ];
    void add(Folder folder) {
      if (query.isEmpty || folder.name.toLowerCase().contains(query)) {
        places.add(
          _Place(
            folder,
            enabled: moving == null || !tree.isWithin(folder.id, moving),
          ),
        );
      }
      tree.childrenOf(folder.id).forEach(add);
    }

    tree.top.forEach(add);
    return places;
  }

  /// The name typed, as a new folder at the top, while filing a note and
  /// while no folder there has that name.
  String? _newName() {
    final name = _query.text.trim();
    if (widget.moving != null || name.isEmpty) return null;
    return widget.store.checkCreate(name) == FolderRefusal.nameTaken
        ? null
        : name;
  }

  void _pick(String? folderId) {
    final here =
        widget.current.length == 1 && widget.current.contains(folderId);
    final refusal = here ? null : widget.check(folderId);
    if (refusal != null) {
      setState(() => _refusal = refusal);
      return;
    }
    widget.onPicked(folderId);
  }

  void _create(String name) {
    final refusal = widget.store.checkCreate(name);
    if (refusal != null) {
      setState(() => _refusal = refusal);
      return;
    }
    if (widget.store.create(name) case final folder?) _pick(folder.id);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.store,
    builder: (context, _) {
      final palette = context.palette;
      final tree = widget.store.tree;
      final searching = _query.text.trim().isNotEmpty;
      final places = _places();
      final created = _newName();
      final count = places.length + (created == null ? 0 : 1);
      final at = count == 0 ? -1 : _at.clamp(0, count - 1);
      bool enabled(int index) =>
          index >= places.length || places[index].enabled;
      void choose(int index) => index < places.length
          ? _pick(places[index].folder?.id)
          : _create(created!);
      void move(int delta) {
        for (var step = 1; step <= count; step++) {
          final index = (at + delta * step) % count;
          if (enabled(index)) {
            setState(() => _at = index);
            _reveal(index);
            return;
          }
        }
      }

      Widget row(
        int index, {
        required Key key,
        required KapyIconData icon,
        required String label,
        String? detail,
        int depth = 1,
        bool ticked = false,
      }) {
        final on = enabled(index);
        return MouseRegion(
          cursor: on ? SystemMouseCursors.click : MouseCursor.defer,
          onEnter: on ? (_) => setState(() => _at = index) : null,
          child: GestureDetector(
            key: key,
            behavior: HitTestBehavior.opaque,
            onTap: on ? () => choose(index) : null,
            child: Container(
              height: _rowHeight,
              padding: EdgeInsets.only(left: 8 + (depth - 1) * 12.0, right: 8),
              decoration: BoxDecoration(
                color: index == at && on ? palette.menuHighlight : null,
                borderRadius: BorderRadius.circular(AppRadii.control),
              ),
              child: Row(
                children: [
                  KapyIcon(
                    icon,
                    size: 16,
                    color: on ? palette.textSecondary : palette.textMuted,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text.rich(
                      TextSpan(
                        text: label,
                        children: [
                          if (detail != null)
                            TextSpan(
                              text: '  $detail',
                              style: TextStyle(color: palette.textTertiary),
                            ),
                        ],
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: _chrome(
                        13,
                        16,
                        FontWeight.w400,
                        on ? palette.textPrimary : palette.textMuted,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 14,
                    child: ticked
                        ? KapyIcon(
                            KapyIcons.checkRounded,
                            size: 14,
                            color: Theme.of(context).colorScheme.primary,
                          )
                        : null,
                  ),
                ],
              ),
            ),
          ),
        );
      }

      final rows = <Widget>[
        for (final (index, place) in places.indexed)
          switch (place.folder) {
            null => row(
              index,
              key: const ValueKey('folder-pick-top'),
              icon: KapyIcons.noteOutlined,
              label: 'My notes',
              ticked: widget.current.contains(null),
            ),
            final folder => row(
              index,
              key: ValueKey('folder-pick-${folder.id}'),
              icon: KapyIcons.folderOutlined,
              label: folder.name,
              depth: searching ? 1 : folder.depth + 1,
              detail: switch (folder.parentId) {
                final parentId? when searching => [
                  for (final each in tree.pathOf(parentId)) each.name,
                ].join(' › '),
                _ => null,
              },
              ticked: widget.current.contains(folder.id),
            ),
          },
        if (created != null)
          row(
            places.length,
            key: const ValueKey('folder-pick-new'),
            icon: KapyIcons.folderAddOutlined,
            label: 'New folder “$created”',
          ),
      ];
      final refusal = _refusal;
      return TagPopover(
        key: const ValueKey('folder-picker'),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            CallbackShortcuts(
              bindings: {
                const SingleActivator(LogicalKeyboardKey.arrowDown): () =>
                    move(1),
                const SingleActivator(LogicalKeyboardKey.arrowUp): () =>
                    move(-1),
                const SingleActivator(LogicalKeyboardKey.enter): () {
                  if (at >= 0 && enabled(at)) choose(at);
                },
                const SingleActivator(LogicalKeyboardKey.escape):
                    widget.onClose,
              },
              child: Container(
                height: 32,
                margin: const EdgeInsets.only(bottom: 4),
                padding: const EdgeInsets.symmetric(horizontal: 9),
                decoration: BoxDecoration(
                  color: palette.wellBackground,
                  border: Border.fromBorderSide(palette.focusEdge),
                  borderRadius: BorderRadius.circular(AppRadii.control),
                ),
                child: Row(
                  children: [
                    KapyIcon(
                      KapyIcons.searchRounded,
                      size: 14,
                      color: palette.textTertiary,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        key: const ValueKey('folder-picker-field'),
                        contextMenuBuilder: kapyTextFieldMenu,
                        controller: _query,
                        autofocus: true,
                        inputFormatters: [
                          LengthLimitingTextInputFormatter(folderNameMax),
                        ],
                        onChanged: (_) {
                          setState(() {
                            _at = 0;
                            _refusal = null;
                          });
                          _reveal(0);
                        },
                        style: _chrome(
                          13,
                          16,
                          FontWeight.w400,
                          palette.textPrimary,
                        ),
                        decoration: InputDecoration.collapsed(
                          hintText: widget.moving == null
                              ? 'Find or create a folder'
                              : 'Find a folder',
                          hintStyle: _chrome(
                            13,
                            16,
                            FontWeight.w400,
                            palette.textTertiary,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Flexible(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: _rowHeight * 9),
                child: ListView(
                  controller: _scroll,
                  shrinkWrap: true,
                  padding: EdgeInsets.zero,
                  children: rows,
                ),
              ),
            ),
            if (refusal != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 6, 8, 2),
                child: Text(
                  folderRefusalText(refusal),
                  key: const ValueKey('folder-picker-problem'),
                  style: _chrome(
                    12,
                    16,
                    FontWeight.w400,
                    Theme.of(context).colorScheme.error,
                  ),
                ),
              ),
          ],
        ),
      );
    },
  );
}

/// What a folder holds, as "6 notes" and "1 folder", leaving out a kind it
/// has none of.
List<String> _contents(int notes, int folders) => [
  if (notes > 0) notesCount(notes),
  if (folders > 0) folders == 1 ? '1 folder' : '$folders folders',
];

/// What a folder's page holds and where the folder sits: "6 notes and 1
/// folder, in Work". An [empty] folder's says only where it sits, and at the
/// top nothing, as the page itself says it is empty.
String? _holds(int notes, int folders, String? place, {required bool empty}) {
  if (empty) return place == null ? null : 'In $place';
  final what = _contents(notes, folders);
  return '${what.isEmpty ? 'No notes' : what.join(' and ')}, '
      'in ${place ?? 'My notes'}';
}

/// Whether Add notes is open over a folder's page too narrow to keep it
/// beside the notes: only once the page's own Add notes asks for it, until
/// its × puts it away, so a folder, a new one too, opens to its heading and
/// its notes there rather than under a card that covers them (KAP-646,
/// KAP-726). Add notes open beside a page that then narrows stays open over
/// it, as [seenBeside] records.
class _AskedAddNotes extends StatefulWidget {
  const _AskedAddNotes({super.key, required this.builder});

  final Widget Function(_AskedAddNotesState asked, ValueChanged<bool> onAdding)
  builder;

  @override
  State<_AskedAddNotes> createState() => _AskedAddNotesState();
}

class _AskedAddNotesState extends State<_AskedAddNotes> {
  bool _adding = false;

  /// Whether Add notes is open over the page.
  bool get adding => _adding;

  /// Add notes as the page last laid it out beside the notes, which it
  /// keeps over the page should the page narrow. It changes nothing on
  /// screen until then, so it sets no state.
  void seenBeside(bool open) => _adding = open;

  @override
  Widget build(BuildContext context) =>
      widget.builder(this, (adding) => setState(() => _adding = adding));
}

/// A folder open in a tab: its name, what it holds and where it sits, the
/// notes list's filter and view switch, the folders in it as cards, then its
/// notes by day, those in its folders included. Notes dropped on the page
/// are filed in the folder, and on a card in that card's folder. Add notes
/// stands at its right until its × puts it away for the page's own Add notes
/// to bring back. Where the page is too narrow for both, it opens only when
/// the page's Add notes asks for it, and then goes over the page's right
/// edge.
class FolderPage extends StatelessWidget {
  const FolderPage({
    super.key,
    required this.tree,
    required this.folderId,
    required this.filed,
    required this.notes,
    required this.filterChip,
    required this.view,
    required this.group,
    required this.noteTile,
    required this.onTab,
    required this.onMenu,
    required this.onFile,
    required this.addNotes,
    required this.onAddNotes,
    required this.dateOf,
  });

  final FolderTree tree;
  final String folderId;

  /// The notes folders hold, before any filter: whether this one holds any,
  /// and the ones in no folder, which Add notes offers.
  final List<Note> filed;

  /// The notes a folder may hold, as the notes list's filter narrows them.
  final List<Note> notes;

  /// What narrows the notes, as the notes list's chip says it; null while
  /// nothing does.
  final Widget? filterChip;

  /// The notes list's View menu.
  final Widget view;

  /// [notes] in the notes list's groups: by day, unless it is set otherwise,
  /// with [context] the page's own, where the notes' tags are known. The page
  /// counts only what they list, so by day it leaves out a note given a later
  /// day until its day.
  final List<NoteGroup> Function(BuildContext context, List<Note> notes) group;

  /// A note's card, or its row in the list view, giving only its time under
  /// a heading that names its day ([clockOnly]).
  final Widget Function(Note note, {bool clockOnly}) noteTile;

  /// Shows a folder in this tab, or with [behind] in a new tab behind it.
  final void Function(String folderId, {required bool behind}) onTab;

  /// A folder card's menu, asked for at [position].
  final void Function(Folder folder, Offset position) onMenu;

  /// Files notes in a folder: this one, or a card's, [adding] when Add notes
  /// does it.
  final void Function(List<String> noteIds, String folderId, {bool adding})
  onFile;

  /// Whether Add notes is open beside the page: what its × and the page's
  /// Add notes set.
  final bool addNotes;
  final ValueChanged<bool> onAddNotes;

  /// When a note in Add notes was last changed, as the notes list says it.
  final String Function(Note note) dateOf;

  static const double _cardWidth = 224;
  static const double _gap = 12;
  static const double _edge = 40;

  /// The folder's icon and its gap to the name, and the View icon, which
  /// keeps its width however narrow the page is.
  static const double _iconWidth = 24 + 12;
  static const double _viewWidth = 28;

  /// The most of the title's line the filter's chip and the View icon take.
  static const double _controlsWidth = 320;

  /// Add notes' width, and the least the page keeps beside it before Add
  /// notes goes over the page's edge instead.
  static const double _panelWidth = 320;
  static const double _pageLeast = 360;

  @override
  Widget build(BuildContext context) {
    final folder = tree.byId(folderId);
    if (folder == null) return const SizedBox.shrink();
    final palette = context.palette;
    final loose = tree.notesIn(filed, null);
    Widget page(bool adding, ValueChanged<bool> onAdding) => _FolderDrop(
      tree: tree,
      folderId: folderId,
      deep: true,
      onDrop: (noteIds) => onFile(noteIds, folderId),
      builder: (context, over) => Stack(
        fit: StackFit.expand,
        children: [
          _page(context, folder, loose, adding, onAdding),
          if (over)
            IgnorePointer(
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: DecoratedBox(
                  key: const ValueKey('folder-page-drop'),
                  decoration: BoxDecoration(
                    color: palette.tonalBackground.withValues(alpha: 0.2),
                    border: Border.all(color: palette.selectedBorder, width: 2),
                    borderRadius: BorderRadius.circular(AppRadii.surface),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
    Widget panel(ValueChanged<bool> onAdding) => _AddNotesPanel(
      key: const ValueKey('add-notes'),
      folder: folder,
      notes: loose,
      dateOf: dateOf,
      onAdd: (noteIds) => onFile(noteIds, folderId, adding: true),
      onClose: () => onAdding(false),
    );
    return _AskedAddNotes(
      key: ValueKey(folderId),
      builder: (asked, onAsked) => LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth >= _panelWidth + _pageLeast) {
            asked.seenBeside(addNotes);
            if (!addNotes) return page(false, onAddNotes);
            return Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: page(true, onAddNotes)),
                ToastClearance.beside(
                  child: Container(
                    width: _panelWidth,
                    decoration: BoxDecoration(
                      color: palette.surfaceBackground,
                      border: Border(
                        left: BorderSide(color: palette.separator),
                      ),
                    ),
                    child: InkLayer(child: panel(onAddNotes)),
                  ),
                ),
              ],
            );
          }
          final radius = BorderRadius.circular(AppRadii.surface);
          Widget over(bool adding, ValueChanged<bool> onAdding) => Stack(
            fit: StackFit.expand,
            children: [
              page(adding, onAdding),
              if (adding)
                Positioned(
                  top: 12,
                  right: 12,
                  bottom: 12,
                  width: math.min(_panelWidth, constraints.maxWidth - 24),
                  child: ToastClearance.beside(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: palette.wellBackground,
                        border: Border.all(color: palette.separator),
                        borderRadius: radius,
                        boxShadow: [
                          BoxShadow(
                            color: palette.shadowAt(0x99),
                            offset: const Offset(0, 24),
                            blurRadius: 48,
                            spreadRadius: -16,
                          ),
                          BoxShadow(
                            color: palette.shadowAt(0x59),
                            offset: const Offset(0, 2),
                            blurRadius: 8,
                          ),
                        ],
                      ),
                      child: InkLayer(
                        child: ClipRRect(
                          borderRadius: radius,
                          child: panel(onAdding),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          );
          return over(asked.adding, (shown) {
            onAsked(shown);
            onAddNotes(shown);
          });
        },
      ),
    );
  }

  /// The folder's title line. The title keeps the room its name needs: Add
  /// notes is an icon with its label in a tooltip where the name and the
  /// labelled button would not both fit, and the name ends in an ellipsis
  /// only where it still does not fit beside the icon. What is left of the
  /// line goes to the filter's chip, which gives way first.
  Widget _header(
    BuildContext context,
    Folder folder,
    double width,
    bool adding,
    ValueChanged<bool> onAdding,
  ) {
    final palette = context.palette;
    final style = TextStyle(
      fontFamily: AppFonts.ui,
      fontSize: 30,
      height: 38 / 30,
      leadingDistribution: TextLeadingDistribution.even,
      color: palette.textPrimary,
    );
    final name = TextPainter(
      text: TextSpan(text: folder.name, style: style),
      textScaler: MediaQuery.textScalerOf(context),
      textDirection: Directionality.of(context),
      maxLines: 1,
    )..layout();
    final nameWidth = name.width.ceilToDouble();
    name.dispose();
    final full = TonalButton.widthOf(context, 'Add notes');
    final controlsLeast =
        _viewWidth + (filterChip == null ? 0 : 8 + NotesFilterChip.least);
    final labelled =
        _iconWidth + nameWidth + 12 + controlsLeast + 12 + full <= width;
    final addWidth = labelled ? full : AppControlMetrics.tonalButtonHeight;
    final controlsWidth =
        (width - _iconWidth - nameWidth - 12 - (adding ? 0 : 12 + addWidth))
            .clamp(controlsLeast, _controlsWidth);
    return Row(
      children: [
        KapyIcon(
          KapyIcons.folderOutlined,
          size: 24,
          color: palette.textSecondary,
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Semantics(
            header: true,
            child: Text(
              folder.name,
              key: const ValueKey('folder-page-title'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: style,
            ),
          ),
        ),
        const SizedBox(width: 12),
        ConstrainedBox(
          constraints: BoxConstraints(maxWidth: controlsWidth),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 8,
            children: [
              if (filterChip case final chip?) Flexible(child: chip),
              view,
            ],
          ),
        ),
        if (!adding) ...[
          const SizedBox(width: 12),
          TonalButton(
            key: const ValueKey('folder-page-add-notes'),
            icon: KapyIcons.noteAddRounded,
            label: labelled ? 'Add notes' : null,
            tooltip: labelled ? null : 'Add notes',
            onPressed: () => onAdding(true),
          ),
        ],
      ],
    );
  }

  Widget _page(
    BuildContext context,
    Folder folder,
    List<Note> loose,
    bool adding,
    ValueChanged<bool> onAdding,
  ) {
    final palette = context.palette;
    final folders = tree.childrenOf(folderId);
    final groups = group(context, tree.notesIn(notes, folderId, deep: true));
    final listed = [for (final each in groups) ...each.notes];
    final empty =
        folders.isEmpty && tree.notesIn(filed, folderId, deep: true).isEmpty;
    final inside = <String, int>{};
    for (final note in listed) {
      for (
        String? at = tree.folderOf(note.id);
        at != null && at != folderId;
        at = tree.byId(at)?.parentId
      ) {
        inside.update(at, (count) => count + 1, ifAbsent: () => 1);
      }
    }
    final place = switch (folder.parentId) {
      final parentId? => tree.byId(parentId)?.name,
      null => null,
    };
    final holds = _holds(listed.length, folders.length, place, empty: empty);
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth - 2 * _edge;
        final across = math.max(
          1,
          ((width + _gap) / (_cardWidth + _gap)).floor(),
        );
        final rows = <WidgetBuilder>[];
        void gap(double height) => rows.add((_) => SizedBox(height: height));

        void grid(int count, double height, Widget Function(int index) tile) {
          for (var start = 0; start < count; start += across) {
            if (start > 0) gap(_gap);
            final end = math.min(start + across, count);
            rows.add(
              (context) => SizedBox(
                height: AppControlMetrics.scaleBar(context, height),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var index = start; index < end; index++) ...[
                      if (index > start) const SizedBox(width: _gap),
                      SizedBox(width: _cardWidth, child: tile(index)),
                    ],
                  ],
                ),
              ),
            );
          }
        }

        rows.add(
          (context) => _header(context, folder, width, adding, onAdding),
        );
        if (holds != null) {
          gap(6);
          rows.add(
            (_) => Text(
              holds,
              key: const ValueKey('folder-page-holds'),
              style: _chrome(13, 18, FontWeight.w400, palette.textTertiary),
            ),
          );
        }
        if (empty) {
          gap(36);
          rows.add(
            (_) => Text(
              'Nothing in this folder yet.',
              key: const ValueKey('folder-page-empty'),
              style: _chrome(14, 20, FontWeight.w400, palette.textSecondary),
            ),
          );
          gap(4);
          rows.add(
            (_) => Text(
              loose.isEmpty
                  ? 'Drag notes here from another folder.'
                  : adding
                  ? 'Tick notes on the right and add them, or drag notes here.'
                  : 'Use Add notes, or drag notes here.',
              style: _chrome(13, 18, FontWeight.w400, palette.textTertiary),
            ),
          );
        }
        if (folders.isNotEmpty) {
          gap(22);
          grid(folders.length, 52, (index) {
            final inner = folders[index];
            return _FolderDrop(
              tree: tree,
              folderId: inner.id,
              onDrop: (noteIds) => onFile(noteIds, inner.id),
              builder: (_, over) => _FolderCard(
                key: ValueKey('folder-card-${inner.id}'),
                folder: inner,
                count: inside[inner.id] ?? 0,
                dropping: over,
                onTab: ({required behind}) => onTab(inner.id, behind: behind),
                onMenu: (position) => onMenu(inner, position),
              ),
            );
          });
        }
        for (final each in groups) {
          gap(24);
          rows.add(
            (_) => NotesGroupHeading(
              key: ValueKey('folder-group-${each.label}'),
              label: each.label,
              detail: each.detail,
            ),
          );
          gap(8);
          for (final (at, note) in each.notes.indexed) {
            if (at > 0) gap(2);
            rows.add(
              (_) => Align(
                alignment: Alignment.centerLeft,
                child: ConstrainedBox(
                  // As wide as three cards.
                  constraints: const BoxConstraints(
                    maxWidth: 3 * _cardWidth + 2 * _gap,
                  ),
                  child: noteTile(note, clockOnly: each.day != null),
                ),
              ),
            );
          }
        }
        return ListView.builder(
          padding: const EdgeInsets.fromLTRB(_edge, 26, _edge, 40),
          itemCount: rows.length,
          itemBuilder: (context, index) => rows[index](context),
        );
      },
    );
  }
}

/// Files the notes dropped on what [builder] builds in [folderId], and says
/// while a drag that would file any of them there is over it: one carrying
/// notes a folder takes, not all of them in [folderId] already.
class _FolderDrop extends StatelessWidget {
  const _FolderDrop({
    required this.tree,
    required this.folderId,
    required this.onDrop,
    required this.builder,
    this.deep = false,
  });

  final FolderTree tree;
  final String folderId;
  final ValueChanged<List<String>> onDrop;
  final Widget Function(BuildContext context, bool over) builder;

  /// Whether a note anywhere inside the folder stays where it is. A folder's
  /// page lists the notes in its folders too, so there a card let go where
  /// it is listed moves nothing; a folder's row or card still takes a note
  /// up out of a folder inside it.
  final bool deep;

  /// Whether letting go of [noteId] here files it somewhere new.
  bool _moves(String noteId) => switch (tree.folderOf(noteId)) {
    final at? when deep => !tree.isWithin(at, folderId),
    final at => at != folderId,
  };

  @override
  Widget build(BuildContext context) => DragTarget<NoteDragData>(
    onWillAcceptWithDetails: (details) => details.data.fileable.any(_moves),
    onAcceptWithDetails: (details) => onDrop([
      for (final id in details.data.fileable)
        if (_moves(id)) id,
    ]),
    builder: (context, over, _) => builder(context, over.isNotEmpty),
  );
}

/// Calls [onHeld] once a dragged note has been held over [child] a moment.
class _DragHold extends StatefulWidget {
  const _DragHold({required this.onHeld, required this.child});

  final VoidCallback onHeld;
  final Widget child;

  @override
  State<_DragHold> createState() => _DragHoldState();
}

class _DragHoldState extends State<_DragHold> {
  Timer? _hold;

  void _letGo() {
    _hold?.cancel();
    _hold = null;
  }

  @override
  void dispose() {
    _letGo();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => DragTarget<NoteDragData>(
    onWillAcceptWithDetails: (_) {
      _hold ??= Timer(const Duration(milliseconds: 500), () {
        _hold = null;
        widget.onHeld();
      });
      return false;
    },
    onLeave: (_) => _letGo(),
    builder: (context, _, _) => widget.child,
  );
}

/// Add notes over a phone's folder page, a sheet from the foot of the
/// screen: the notes in no folder, which [changes] keeps current, ticked and
/// added to [folder] together. Add puts the sheet away, then [onAdd] files
/// them and says so.
Future<void> showAddNotesSheet(
  BuildContext context, {
  required Folder folder,
  required Listenable changes,
  required List<Note> Function() notes,
  required String Function(Note note) dateOf,
  required ValueChanged<List<String>> onAdd,
}) => showTouchSheet<void>(
  context,
  builder: (sheet) => _AddNotesSheet(
    child: ListenableBuilder(
      listenable: changes,
      builder: (sheet, _) => _AddNotesPanel(
        key: const ValueKey('add-notes'),
        folder: folder,
        notes: notes(),
        dateOf: dateOf,
        phone: true,
        onAdd: (noteIds) {
          Navigator.pop(sheet);
          onAdd(noteIds);
        },
      ),
    ),
  ),
);

/// The surface of Add notes on a phone: 572 of the board's 780, with 20
/// rounded top corners and a 34 × 4 grabber, riding up over the keyboard.
class _AddNotesSheet extends StatelessWidget {
  const _AddNotesSheet({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final media = MediaQuery.of(context);
    final card = inTouchCard(context);
    return Padding(
      padding: EdgeInsets.only(bottom: media.viewInsets.bottom),
      child: SizedBox(
        height: media.size.height * 572 / 780,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: palette.cardBackground,
            borderRadius: card
                ? null
                : const BorderRadius.vertical(top: Radius.circular(20)),
          ),
          child: Column(
            children: [
              if (!card)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: palette.controlBackground,
                      borderRadius: BorderRadius.circular(2),
                    ),
                    child: const SizedBox(width: 34, height: 4),
                  ),
                ),
              Expanded(
                child: Material(type: MaterialType.transparency, child: child),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A note's tick in Add notes on a phone: a 16 ring, or once ticked a filled
/// 20 circle of the deeper orange with a white tick.
class _AddTick extends StatelessWidget {
  const _AddTick({required this.checked});

  final bool checked;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return SizedBox(
      width: 20,
      height: 20,
      child: Align(
        alignment: Alignment.centerLeft,
        child: checked
            ? Container(
                key: const ValueKey('add-tick-on'),
                width: 20,
                height: 20,
                decoration: BoxDecoration(
                  color: palette.accentFill,
                  shape: BoxShape.circle,
                ),
                child: KapyIcon(
                  KapyIcons.checkRounded,
                  size: 14,
                  color: palette.onAccent,
                ),
              )
            : Container(
                key: const ValueKey('add-tick-off'),
                width: 16,
                height: 16,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: palette.checkboxBorder, width: 1.5),
                ),
              ),
      ),
    );
  }
}

/// Add notes beside a folder's page: the notes in no folder, newest first,
/// found by what is in them, ticked by a click, and added to the folder
/// together. A row drags as well, with the ticked ones when it is one. On a
/// phone it is a sheet over the folder's page ([showAddNotesSheet]): its
/// count and Select all sit under its title, and its rows are a finger's
/// height, a note's title in its hand face with its day after it.
class _AddNotesPanel extends StatefulWidget {
  const _AddNotesPanel({
    super.key,
    required this.folder,
    required this.notes,
    required this.dateOf,
    required this.onAdd,
    this.onClose,
    this.phone = false,
  });

  final Folder folder;

  /// The notes in no folder.
  final List<Note> notes;
  final String Function(Note note) dateOf;
  final ValueChanged<List<String>> onAdd;

  /// Its ×, beside a page. A phone's sheet goes with a swipe down instead.
  final VoidCallback? onClose;
  final bool phone;

  @override
  State<_AddNotesPanel> createState() => _AddNotesPanelState();
}

class _AddNotesPanelState extends State<_AddNotesPanel> {
  final _query = TextEditingController();
  final _ticked = <String>{};

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final phone = widget.phone;
    final notes = widget.notes;
    final query = _query.text.trim();
    final shown = [
      for (final note in notes)
        if (note.matches(query)) note,
    ];
    // A ticked note filed meanwhile, by a drag or on another device, has
    // left the list.
    final ticked = [
      for (final note in notes)
        if (_ticked.contains(note.id)) note.id,
    ];
    final count = Text(
      '${notes.length} not in a folder',
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: _chrome(
        phone ? 13 : 12,
        phone ? 18 : 16,
        FontWeight.w400,
        palette.textTertiary,
      ),
    );
    final selectAll = shown.any((note) => !_ticked.contains(note.id))
        ? InkWell(
            key: const ValueKey('add-notes-select-all'),
            borderRadius: BorderRadius.circular(AppRadii.small),
            onTap: () => setState(
              () => _ticked.addAll([for (final note in shown) note.id]),
            ),
            child: Container(
              // A phone's is a 44 pt target, its words on the count's line.
              constraints: BoxConstraints(minHeight: phone ? 44 : 0),
              alignment: phone ? Alignment.bottomCenter : null,
              padding: phone
                  ? const EdgeInsets.symmetric(horizontal: 8)
                  : const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
              child: Text(
                'Select all',
                style: _chrome(
                  phone ? 13 : 12,
                  phone ? 18 : 16,
                  FontWeight.w400,
                  palette.textSecondary,
                ),
              ),
            ),
          )
        : null;
    final title = Semantics(
      header: true,
      child: Text(
        'Add notes to ${widget.folder.name}',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: _chrome(
          phone ? 17 : 14,
          phone ? 22 : 20,
          FontWeight.w600,
          palette.textPrimary,
          axis: phone ? null : AppWeight.regular,
        ),
      ),
    );
    final onClose = widget.onClose;
    final header = phone
        ? Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 12, 0),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 44),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        title,
                        if (notes.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          count,
                        ],
                      ],
                    ),
                  ),
                  ?selectAll,
                ],
              ),
            ),
          )
        : Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 10, 0),
            child: Row(
              children: [
                Expanded(child: title),
                if (onClose != null) ...[
                  const SizedBox(width: 8),
                  CompactIconButton(
                    key: const ValueKey('add-notes-close'),
                    tooltip: 'Close',
                    extent: 28,
                    foregroundColor: palette.textTertiary,
                    onPressed: onClose,
                    icon: const KapyIcon(KapyIcons.closeRounded, size: 16),
                  ),
                ],
              ],
            ),
          );
    final list = ListView.separated(
      key: const ValueKey('add-notes-list'),
      padding: phone ? EdgeInsets.zero : const EdgeInsets.fromLTRB(8, 0, 8, 8),
      itemCount: shown.length,
      separatorBuilder: (context, _) => phone
          ? Divider(
              height: AppHairline.of(context),
              thickness: AppHairline.of(context),
              color: palette.pageBorder,
            )
          : const SizedBox(height: 2),
      itemBuilder: (context, index) => _row(context, shown[index], ticked),
    );
    // With room, the list scrolls alone under the field. Where the keyboard
    // or a large text size leaves it less than two rows, everything above
    // Add scrolls as one instead, so nothing is cut off and Add stays put.
    final twoRows = AppControlMetrics.scaleBar(context, 104);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: CustomScrollView(
            primary: false,
            slivers: [
              SliverToBoxAdapter(child: header),
              if (notes.isEmpty)
                const SliverFillRemaining(
                  hasScrollBody: false,
                  child: EmptyState.list(
                    title: 'Every note is in a folder',
                    detail: 'Notes you write outside a folder show up here.',
                  ),
                )
              else ...[
                SliverToBoxAdapter(
                  child: Padding(
                    padding: phone
                        ? const EdgeInsets.fromLTRB(20, 10, 20, 2)
                        : const EdgeInsets.fromLTRB(12, 10, 12, 0),
                    child: _field(context),
                  ),
                ),
                if (shown.isEmpty)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: EmptyState.list(
                      title: 'No notes match “$query”',
                      detail: 'Notes already in a folder aren’t listed here.',
                    ),
                  )
                else ...[
                  if (!phone)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 14, 12, 6),
                        child: Row(
                          children: [
                            Expanded(child: count),
                            ?selectAll,
                          ],
                        ),
                      ),
                    ),
                  SliverLayoutBuilder(
                    builder: (context, constraints) => SliverToBoxAdapter(
                      child: SizedBox(
                        height: math.max(
                          constraints.viewportMainAxisExtent -
                              constraints.precedingScrollExtent,
                          twoRows,
                        ),
                        child: list,
                      ),
                    ),
                  ),
                ],
              ],
            ],
          ),
        ),
        if (shown.isNotEmpty || ticked.isNotEmpty) _foot(context, ticked),
      ],
    );
  }

  Widget _field(BuildContext context) {
    final palette = context.palette;
    final phone = widget.phone;
    final words = _chrome(
      phone ? 15 : 13,
      20,
      FontWeight.w400,
      palette.textPrimary,
    );
    final field = Container(
      // A phone's grows with the text size, as its search well does, and
      // its words take a tap anywhere in its height.
      height: phone ? null : AppControlMetrics.scaleBar(context, 32),
      constraints: BoxConstraints(minHeight: phone ? 44 : 0),
      padding: phone
          ? const EdgeInsets.only(left: 12, right: 4)
          : const EdgeInsets.only(left: 10, right: 4),
      decoration: phone
          ? null
          : BoxDecoration(
              color: palette.controlBackground,
              borderRadius: BorderRadius.circular(AppRadii.control),
            ),
      child: Row(
        children: [
          KapyIcon(
            KapyIcons.searchRounded,
            size: phone ? 16 : 14,
            color: palette.textTertiary,
          ),
          SizedBox(width: phone ? 10 : 8),
          Expanded(
            child: TextField(
              key: const ValueKey('add-notes-field'),
              contextMenuBuilder: kapyTextFieldMenu,
              controller: _query,
              onChanged: (_) => setState(() {}),
              style: words,
              decoration:
                  InputDecoration.collapsed(
                    hintText: 'Find a note',
                    hintStyle: words.copyWith(color: palette.textTertiary),
                  ).copyWith(
                    contentPadding: phone
                        ? const EdgeInsets.symmetric(vertical: 12)
                        : null,
                  ),
            ),
          ),
          if (_query.text.isNotEmpty)
            CompactIconButton(
              key: const ValueKey('add-notes-field-clear'),
              tooltip: 'Clear',
              extent: phone ? 32 : 24,
              foregroundColor: palette.textTertiary,
              onPressed: () => setState(_query.clear),
              icon: KapyIcon(KapyIcons.closeRounded, size: phone ? 16 : 14),
            ),
        ],
      ),
    );
    if (!phone) return field;
    return Stack(
      children: [
        Positioned.fill(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: palette.fillControl,
                borderRadius: BorderRadius.circular(10),
              ),
            ),
          ),
        ),
        field,
      ],
    );
  }

  Widget _row(BuildContext context, Note note, List<String> ticked) {
    final palette = context.palette;
    final on = _ticked.contains(note.id);
    void tick() => setState(() {
      if (!_ticked.remove(note.id)) _ticked.add(note.id);
    });
    final date = widget.dateOf(note);
    if (widget.phone) {
      return MergeSemantics(
        child: Semantics(
          checked: on,
          child: InkWell(
            key: ValueKey('add-note-${note.id}'),
            onTap: tick,
            child: Container(
              constraints: BoxConstraints(
                minHeight:
                    AppControlMetrics.scaleBar(context, 52) -
                    AppHairline.of(context),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
              child: Row(
                children: [
                  _AddTick(checked: on),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      note.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: _chrome(
                        AppTypeScale.row,
                        22,
                        FontWeight.w400,
                        palette.textPrimary,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Text(
                    date,
                    maxLines: 1,
                    style: chromeStyle(
                      size: 13,
                      line: 16,
                      weight: AppWeight.axisOf(FontWeight.w400),
                      color: palette.textTertiary,
                      tabular: true,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }
    final radius = BorderRadius.circular(8);
    return NoteDraggable(
      data: NoteDragData(
        noteId: note.id,
        title: note.title,
        together: on && ticked.length > 1 ? ticked : const [],
        fileable: on ? ticked : [note.id],
      ),
      child: MergeSemantics(
        child: Semantics(
          checked: on,
          child: Material(
            color: on ? palette.selectedBackground : Colors.transparent,
            borderRadius: radius,
            child: InkWell(
              key: ValueKey('add-note-${note.id}'),
              borderRadius: radius,
              hoverColor: palette.hoverWash,
              onTap: tick,
              child: Container(
                height: AppControlMetrics.scaleBar(context, 48),
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Row(
                  children: [
                    PickBox(checked: on),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            note.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: _chrome(
                              13,
                              16,
                              FontWeight.w400,
                              palette.textPrimary,
                            ),
                          ),
                          Text(
                            date,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style:
                                _chrome(
                                  12,
                                  16,
                                  FontWeight.w400,
                                  palette.textTertiary,
                                ).copyWith(
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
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
    );
  }

  Widget _foot(BuildContext context, List<String> ticked) {
    final palette = context.palette;
    final phone = widget.phone;
    final media = MediaQuery.of(context);
    final radius = BorderRadius.circular(
      phone ? AppRadii.card : AppRadii.control,
    );
    final ready = ticked.isNotEmpty;
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(
          top: phone
              ? BorderSide(
                  color: palette.pageBorder,
                  width: AppHairline.of(context),
                )
              : BorderSide(color: palette.separator),
        ),
      ),
      child: Padding(
        padding: phone
            ? EdgeInsets.fromLTRB(
                20,
                10,
                20,
                media.viewInsets.bottom > 0
                    ? 10
                    : media.padding.bottom.clamp(10, 30),
              )
            : const EdgeInsets.all(12),
        child: Material(
          color: phone
              ? palette.controlBackground
              : ready
              ? palette.tonalBackground
              : palette.controlBackground,
          borderRadius: radius,
          child: InkWell(
            key: const ValueKey('add-notes-add'),
            borderRadius: radius,
            onTap: ready
                ? () {
                    setState(_ticked.clear);
                    widget.onAdd(ticked);
                  }
                : null,
            child: SizedBox(
              height: AppControlMetrics.scaleBar(context, phone ? 50 : 36),
              child: Center(
                child: Text(
                  ready ? 'Add ${notesCount(ticked.length)}' : 'Add notes',
                  style: _chrome(
                    phone ? 16 : 13,
                    phone ? 20 : 18,
                    phone ? FontWeight.w600 : FontWeight.w400,
                    !ready
                        ? palette.textTertiary
                        : phone
                        ? palette.accentText
                        : palette.tonalForeground,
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

/// A folder inside the one on the page: its icon, its name and how many of
/// the notes the page lists are inside it, at any depth. A click shows it in
/// this tab, ⌘-click (Ctrl-click off a Mac) or a middle click in a tab behind,
/// and a right click opens its menu. Notes dragged over it ring it, to be
/// filed in it if let go.
class _FolderCard extends StatefulWidget {
  const _FolderCard({
    super.key,
    required this.folder,
    required this.count,
    required this.dropping,
    required this.onTab,
    required this.onMenu,
  });

  final Folder folder;
  final int count;
  final bool dropping;
  final void Function({required bool behind}) onTab;
  final ValueChanged<Offset> onMenu;

  @override
  State<_FolderCard> createState() => _FolderCardState();
}

class _FolderCardState extends State<_FolderCard> {
  bool _hovering = false;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final count = widget.count;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovering = true),
      onExit: (_) => setState(() => _hovering = false),
      child: Semantics(
        button: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => widget.onTab(behind: clickOpensTabBehind()),
          onTertiaryTapUp: (_) => widget.onTab(behind: true),
          onSecondaryTapUp: (details) => widget.onMenu(details.globalPosition),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            decoration: BoxDecoration(
              color: widget.dropping
                  ? palette.selectedBackground
                  : _hovering
                  ? palette.hover
                  : palette.cardBackground,
              borderRadius: BorderRadius.circular(AppRadii.card),
            ),
            child: Row(
              children: [
                KapyIcon(
                  KapyIcons.folderOutlined,
                  size: 18,
                  color: palette.textSecondary,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    widget.folder.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: _chrome(
                      AppTypeScale.row,
                      19,
                      FontWeight.w400,
                      palette.textPrimary,
                    ),
                  ),
                ),
                if (count > 0) ...[
                  const SizedBox(width: 10),
                  Text(
                    notesCount(count),
                    style: _chrome(12, 16, FontWeight.w400, palette.textQuiet),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
