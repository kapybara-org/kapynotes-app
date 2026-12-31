import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart'
    show
        PointerDeviceKind,
        kLongPressTimeout,
        kMiddleMouseButton,
        kPrimaryButton,
        kSecondaryButton,
        kTouchSlop;
import 'package:flutter/semantics.dart' show SemanticsService;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/escape_key.dart';
import '../core/haptics.dart';
import '../core/platform.dart';
import '../core/theme.dart';
import '../data/folders.dart';
import '../data/note.dart';
import 'compact_icon_button.dart';
import 'editor_panes.dart'
    show NoteDragData, NoteDraggable, NoteDragFeedback, NoteDropLabel;
import 'editor/editor_context_menu.dart' show kapyTextFieldMenu;
import 'focus_ring.dart';
import 'folders_ui.dart' show folderRefusalText;
import 'notebook_cover.dart';
import 'note_tabs.dart' show clickOpensTabBehind;
import 'notebooks_sidebar.dart' show SidebarNaming;
import 'notes_list.dart' show NoteListRowFace;

/// How many of [notes] sit in each notebook, everything inside it counted,
/// and how many sit in none, in one pass over the notes: each note adds one
/// to its notebook and to every notebook above it. Drawings never count, as
/// notebooks hold notes only.
({Map<String, int> deep, int loose}) notebookCounts(
  FolderTree tree,
  Iterable<Note> notes,
) {
  final deep = <String, int>{};
  var loose = 0;
  for (final note in notes) {
    if (note.isDrawing) continue;
    final folderId = tree.folderOf(note.id);
    if (folderId == null) {
      loose++;
      continue;
    }
    for (
      var folder = tree.byId(folderId);
      folder != null;
      folder = folder.parentId == null ? null : tree.byId(folder.parentId!)
    ) {
      deep[folder.id] = (deep[folder.id] ?? 0) + 1;
    }
  }
  return (deep: deep, loose: loose);
}

/// A notebook's menu, asked for at a point in the window from [context],
/// which places it in the pane the tree is in.
typedef NotebookRowMenu =
    void Function(BuildContext context, Folder folder, Offset at);

/// The sidebar while Notebooks is open on a computer (KAP-1008): the tree
/// at full height under [header]. Each row is the notebook's cover, its
/// name, the fold arrow right after the name, and its count, which counts
/// everything inside; each level sits 16 further in, with a guide line.
/// Clicking a row opens the notebook; the arrow, or ← and →, only folds.
/// "Not in a notebook" is the last row. Past ten notebooks "Find a
/// notebook" narrows the tree at any depth, with each one's path.
class NotebookTree extends StatefulWidget {
  const NotebookTree({
    super.key,
    required this.store,
    required this.notes,
    required this.open,
    required this.onFold,
    required this.onOpen,
    required this.onOpenLoose,
    required this.onMenu,
    required this.onNewInside,
    required this.onRename,
    required this.onFindNew,
    required this.onFile,
    required this.onPlace,
    this.undoPlace,
    this.header,
    this.selected,
    this.looseSelected = false,
    this.naming,
    this.onNamed,
  });

  final FolderStore store;

  /// The notes notebooks hold, which the counts count.
  final List<Note> notes;

  /// The notebooks shown unfolded.
  final Set<String> open;
  final void Function(String folderId, bool open) onFold;

  /// Opens a notebook's page, in a tab of its own with [newTab].
  final void Function(String folderId, {required bool newTab}) onOpen;

  /// Opens "Not in a notebook".
  final VoidCallback onOpenLoose;

  /// A notebook's menu: its ⋯, a right click, or the menu key.
  final NotebookRowMenu onMenu;

  /// + on a row's hover: a notebook named in place inside it.
  final ValueChanged<String> onNewInside;

  /// F2 on a row.
  final ValueChanged<String> onRename;

  /// "New notebook “…”" when Find matches none by that name: made at the
  /// top and opened.
  final ValueChanged<String> onFindNew;

  /// Notes dropped on a notebook's row, filed in it, or on "Not in a
  /// notebook", null, taken out of every one.
  final void Function(List<String> noteIds, String? folderId) onFile;

  /// A notebook carried by the mouse, or moved by the keys, to [index]
  /// among the notebooks in [parentId] (null: the top). Gives back what it
  /// says of the move, which a screen reader hears; null when nothing moved.
  final String? Function(String folderId, String? parentId, int index) onPlace;

  /// Takes the last move back while its toast shows: ⌘Z, Ctrl+Z off a Mac.
  final VoidCallback? undoPlace;

  /// The bar over the tree.
  final Widget? header;

  /// The notebook the tab in front shows, tinted as "where you are".
  final String? selected;

  /// Whether the tab in front shows "Not in a notebook".
  final bool looseSelected;

  /// A notebook being named where it sits: a new one inside
  /// [SidebarNaming.parentId], or [SidebarNaming.folderId] renamed.
  final SidebarNaming? naming;

  /// Ends [naming] with what was typed, or null for Esc, which keeps the
  /// old name and makes nothing. Gives back why a name won't do, which the
  /// field says under it while it stays open; a click away then leaves it.
  final FolderRefusal? Function(String? name, {required bool leaving})? onNamed;

  /// Whether a notebook's name field in the tree has the keyboard, which
  /// keys typed straight after asking for one wait for (KAP-761).
  static bool namingHasKeyboard() =>
      FocusManager.instance.primaryFocus?.context
          ?.findAncestorWidgetOfExactType<_NameField>() !=
      null;

  /// Past this many notebooks, Find shows.
  static const int findPast = 10;

  /// How long a note held over a folded notebook waits before it unfolds.
  static const Duration unfoldAfter = Duration(milliseconds: 600);

  /// How far in each level sits, and the deepest level that moves further.
  static const double indent = 16;
  static const int indentLevels = 5;

  @override
  State<NotebookTree> createState() => NotebookTreeState();
}

/// The id "Not in a notebook" is focused as.
const String _looseRow = '';

/// A row of the tree as it shows: a notebook with its place among those
/// beside it and, while finding, its path; or the field a new one is named
/// in, inside [namingIn].
typedef _TreeRow = ({
  Folder? folder,
  int depth,
  int position,
  int siblings,
  String? path,
  String? namingIn,
});

class NotebookTreeState extends State<NotebookTree> {
  final _find = TextEditingController();
  final _findFocus = FocusNode(debugLabel: 'Find a notebook');
  final _treeFocus = NoRingFocusNode(debugLabel: 'Notebooks');
  final _scroll = ScrollController();
  final _rowKeys = <String, GlobalKey>{};
  String? _hovered;
  String? _focused;
  bool _keyboard = false;

  /// A notebook pressed with the mouse, carried once the pointer moves off
  /// it, and where letting go would put it. A finger holds it first
  /// ([_held]): let go there, the hold opens its menu.
  ({String id, Offset from, bool touch})? _press;

  /// Whether a finger's press has been held long enough to carry the
  /// notebook, which stops the list scrolling under it.
  bool _held = false;
  Timer? _holding;
  String? _carried;
  Offset? _carriedAt;
  _Landing? _landing;
  Timer? _unfold;
  String? _unfolding;
  bool _carryJustEnded = false;
  final _listKey = GlobalKey();

  /// What is typed in the naming field, kept while its row moves or is
  /// built again, as when a notebook above it changes on another device.
  SidebarNaming? _drafting;
  TextEditingController? _draft;

  TextEditingController _draftFor(SidebarNaming naming) {
    if (_drafting != naming || _draft == null) {
      _draft?.dispose();
      final initial = switch (naming.folderId) {
        final folderId? => widget.store.tree.byId(folderId)?.name ?? '',
        null => '',
      };
      _drafting = naming;
      _draft = TextEditingController(
        text: initial,
      )..selection = TextSelection(baseOffset: 0, extentOffset: initial.length);
    }
    return _draft!;
  }

  FolderRefusal? _named(String? name, {required bool leaving}) =>
      widget.onNamed?.call(name, leaving: leaving);

  FolderTree? _countedTree;
  List<Note>? _countedNotes;
  ({Map<String, int> deep, int loose})? _counts;

  /// The counts, worked out again only when the tree or the notes change.
  ({Map<String, int> deep, int loose}) _countsFor(FolderTree tree) {
    if (!identical(tree, _countedTree) ||
        !identical(widget.notes, _countedNotes)) {
      _countedTree = tree;
      _countedNotes = widget.notes;
      _counts = notebookCounts(tree, widget.notes);
    }
    return _counts!;
  }

  @override
  void initState() {
    super.initState();
    _treeFocus.addListener(_focusChanged);
    if (widget.naming case final naming?) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _revealNaming(naming),
      );
    }
  }

  @override
  void dispose() {
    _unfold?.cancel();
    _holding?.cancel();
    HardwareKeyboard.instance.removeHandler(_escapeCarry);
    _treeFocus.removeListener(_focusChanged);
    _draft?.dispose();
    _find.dispose();
    _findFocus.dispose();
    _treeFocus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  /// The tree shows its chosen row while it holds the keys and somebody
  /// using them brought it there, as the ring would round a button.
  void _focusChanged() => setState(() {
    if (!_treeFocus.hasFocus || !FocusRing.byKey) return;
    _keyboard = true;
    final walk = _walk(_rows(widget.store.tree));
    if (!walk.contains(_focused)) _focused = walk.firstOrNull;
  });

  @override
  void didUpdateWidget(NotebookTree oldWidget) {
    super.didUpdateWidget(oldWidget);
    final naming = widget.naming;
    if (naming != null && !identical(naming, oldWidget.naming)) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _revealNaming(naming),
      );
    }
  }

  final _namingKey = GlobalKey();

  /// Brings [naming]'s field into view, so it is built and takes the
  /// keyboard, wherever the tree was scrolled to. A row scrolled far away
  /// is not built yet, so the tree first jumps to where its rows put it.
  void _revealNaming(SidebarNaming naming, {bool jumped = false}) {
    if (!mounted || !identical(widget.naming, naming)) return;
    final row = switch (naming.folderId) {
      final folderId? => _rowKeys[folderId],
      null => _namingKey,
    };
    if (row?.currentContext case final context?) return _reveal(context);
    if (jumped || !_scroll.hasClients) return;
    final index = _rows(widget.store.tree).indexWhere(
      (row) => naming.creating
          ? row.folder == null
          : row.folder?.id == naming.folderId,
    );
    if (index < 0) return;
    final position = _scroll.position;
    position.jumpTo(
      (index * _rowHeight(context)).clamp(0, position.maxScrollExtent),
    );
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _revealNaming(naming, jumped: true),
    );
  }

  void _reveal(BuildContext context) {
    Scrollable.ensureVisible(
      context,
      alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
    );
    Scrollable.ensureVisible(
      context,
      alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart,
    );
  }

  /// Puts the keyboard on [id]'s row and brings it into view.
  void focusRow(String id) {
    setState(() {
      _focused = id;
      _keyboard = true;
    });
    _treeFocus.requestFocus();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final context = _rowKeys[id]?.currentContext;
      if (context == null || !mounted) return;
      _reveal(context);
    });
  }

  bool get _finding =>
      _find.text.trim().isNotEmpty &&
      widget.store.tree.folders.length > NotebookTree.findPast;

  String get _query => _find.text.trim();

  List<_TreeRow> _rows(FolderTree tree) {
    if (_finding) {
      final query = _query.toLowerCase();
      return [
        for (final folder in tree.ordered)
          if (folder.name.toLowerCase().contains(query))
            (
              folder: folder,
              depth: 1,
              position: 0,
              siblings: 0,
              path: [
                for (final above in tree.pathOf(folder.id))
                  if (above.id != folder.id) above.name,
              ].join(' › '),
              namingIn: null,
            ),
      ];
    }
    final naming = widget.naming;
    final namingIn = naming != null && naming.creating
        ? (switch (naming.parentId) {
            final parentId? when tree.byId(parentId) != null => parentId,
            _ => _looseRow,
          })
        : null;
    final rows = <_TreeRow>[];
    void add(String? parentId, int depth) {
      final children = tree.childrenOf(parentId);
      for (final (index, folder) in children.indexed) {
        rows.add((
          folder: folder,
          depth: depth,
          position: index + 1,
          siblings: children.length,
          path: null,
          namingIn: null,
        ));
        if (widget.open.contains(folder.id) || namingIn == folder.id) {
          add(folder.id, depth + 1);
        }
      }
      if (namingIn == (parentId ?? _looseRow)) {
        rows.add((
          folder: null,
          depth: depth,
          position: children.length + 1,
          siblings: children.length + 1,
          path: null,
          namingIn: parentId,
        ));
      }
    }

    add(null, 1);
    return rows;
  }

  /// The ids the arrows walk, in order, "Not in a notebook" last.
  List<String> _walk(List<_TreeRow> rows) => [
    for (final row in rows)
      if (row.folder case final folder?) folder.id,
    if (!_finding) _looseRow,
  ];

  bool get _mod {
    final keys = HardwareKeyboard.instance;
    return AppPlatform.isMacOS ? keys.isMetaPressed : keys.isControlPressed;
  }

  KeyEventResult _onKey(KeyEvent event, FolderTree tree) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    if (widget.naming != null) return KeyEventResult.ignored;
    final walk = _walk(_rows(tree));
    if (walk.isEmpty) return KeyEventResult.ignored;
    final found = walk.indexOf(_focused ?? walk.first);
    final at = found < 0 ? 0 : found;
    final id = walk[at];
    final key = event.logicalKey;
    final keys = HardwareKeyboard.instance;
    final arrow =
        key == LogicalKeyboardKey.arrowDown ||
        key == LogicalKeyboardKey.arrowUp ||
        key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.arrowRight;
    final moveChord = AppPlatform.isMacOS
        ? keys.isAltPressed && keys.isMetaPressed
        : keys.isAltPressed && keys.isShiftPressed && !keys.isControlPressed;
    if (arrow && moveChord && !_finding && id != _looseRow) {
      _moveByKey(tree, id, key);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyZ &&
        _mod &&
        !keys.isShiftPressed &&
        widget.undoPlace != null) {
      widget.undoPlace!();
      return KeyEventResult.handled;
    }
    if (arrow &&
        (keys.isMetaPressed || keys.isControlPressed || keys.isAltPressed)) {
      // A chord with an arrow is a shortcut, as Go back, not a step.
      return KeyEventResult.ignored;
    }
    if (key == LogicalKeyboardKey.arrowDown ||
        key == LogicalKeyboardKey.arrowUp) {
      final step = key == LogicalKeyboardKey.arrowDown ? 1 : -1;
      focusRow(walk[(at + (found < 0 ? 0 : step)).clamp(0, walk.length - 1)]);
      return KeyEventResult.handled;
    }
    final enter =
        key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter;
    if (id == _looseRow) {
      if (!enter) return KeyEventResult.ignored;
      widget.onOpenLoose();
      return KeyEventResult.handled;
    }
    final folder = tree.byId(id);
    if (folder == null) return KeyEventResult.ignored;
    final inside = tree.childrenOf(id);
    final unfolded = widget.open.contains(id);
    if (key == LogicalKeyboardKey.arrowRight && !_finding) {
      if (inside.isNotEmpty && !unfolded) {
        widget.onFold(id, true);
      } else if (inside.isNotEmpty) {
        focusRow(inside.first.id);
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft && !_finding) {
      if (inside.isNotEmpty && unfolded) {
        widget.onFold(id, false);
      } else if (folder.parentId case final parentId?) {
        focusRow(parentId);
      }
      return KeyEventResult.handled;
    }
    if (enter) {
      widget.onOpen(id, newTab: _mod);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.f2) {
      widget.onRename(id);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.contextMenu ||
        (key == LogicalKeyboardKey.f10 && keys.isShiftPressed)) {
      final box = _rowKeys[id]?.currentContext?.findRenderObject();
      if (box is RenderBox) {
        widget.onMenu(
          context,
          folder,
          box.localToGlobal(Offset(40, box.size.height)),
        );
      }
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.store,
    builder: (context, _) => _body(context, widget.store.tree),
  );

  Widget _body(BuildContext context, FolderTree tree) {
    final palette = context.palette;
    final counts = _countsFor(tree);
    final total = tree.folders.length;
    final finding = _finding;
    final rows = _rows(tree);
    final query = _query;
    final children = <Widget>[
      if (total == 0 && widget.naming == null)
        Padding(
          key: const ValueKey('notebooks-none'),
          padding: EdgeInsets.fromLTRB(
            NoteListRowFace.padding,
            AppSpace.s4,
            NoteListRowFace.padding,
            AppSpace.s4,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'No notebooks yet',
                style: NoteListRowFace.nameStyle(palette.textSecondary),
              ),
              const SizedBox(height: AppSpace.s2),
              Text(
                'A notebook keeps notes together: one for work, a trip, or '
                'anything you like.',
                style: NoteListRowFace.timeStyle(palette.textTertiary),
              ),
            ],
          ),
        ),
      for (final row in rows)
        if (row.folder case final folder?)
          widget.naming?.folderId == folder.id
              ? _row(context, tree, row, folder, counts.deep[folder.id] ?? 0)
              : NoteFileDrop(
                  key: ValueKey(('notebook-drop', folder.id)),
                  tree: tree,
                  folderId: folder.id,
                  onDrop: (noteIds) => widget.onFile(noteIds, folder.id),
                  builder: (context, over) => _unfoldsUnder(
                    tree,
                    folder.id,
                    _row(
                      context,
                      tree,
                      row,
                      folder,
                      counts.deep[folder.id] ?? 0,
                      dropping: over,
                    ),
                  ),
                )
        else
          _namingRow(context, tree, row),
      if (finding) ...[
        if (rows.isEmpty)
          Padding(
            padding: EdgeInsets.fromLTRB(
              NoteListRowFace.padding,
              AppSpace.s4,
              NoteListRowFace.padding,
              AppSpace.s4,
            ),
            child: Text(
              'No notebook called “$query”',
              style: NoteListRowFace.timeStyle(palette.textTertiary),
            ),
          ),
        if (!tree.folders.any(
          (folder) => folder.name.toLowerCase() == query.toLowerCase(),
        ))
          _plainRow(
            context,
            key: const ValueKey('notebooks-find-new'),
            icon: KapyIcons.addRounded,
            label: 'New notebook “$query”',
            lines: 2,
            hoverId: 'find-new',
            onTap: () {
              _find.clear();
              setState(() {});
              widget.onFindNew(query);
            },
          ),
      ] else ...[
        const SizedBox(height: AppSpace.s8),
        NoteFileDrop(
          key: const ValueKey(('notebook-drop', null)),
          tree: tree,
          folderId: null,
          onDrop: (noteIds) => widget.onFile(noteIds, null),
          builder: (context, over) =>
              _looseRowOf(context, counts.loose, dropping: over),
        ),
      ],
    ];
    return FocusTraversalGroup(
      child: ColoredBox(
        color: Color.alphaBlend(palette.desk.side, palette.editorBackground),
        child: InkLayer(
          child: SafeArea(
            right: false,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ?widget.header,
                if (total > NotebookTree.findPast) _findField(context, tree),
                Expanded(
                  child: Focus(
                    focusNode: _treeFocus,
                    onKeyEvent: (node, event) => _onKey(event, tree),
                    child: Semantics(
                      container: true,
                      label: 'Notebooks',
                      explicitChildNodes: true,
                      child: _carries(
                        context,
                        tree,
                        ListView(
                          key: const ValueKey('notebooks-tree'),
                          controller: _scroll,
                          // A finger carrying a notebook moves it, not the
                          // list.
                          physics: _held || _carried != null
                              ? const NeverScrollableScrollPhysics()
                              : null,
                          padding: const EdgeInsets.fromLTRB(
                            AppSpace.s8,
                            0,
                            AppSpace.s8,
                            AppSpace.s16,
                          ),
                          children: children,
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
    );
  }

  /// The rows as they show, each with its rect on screen, those built.
  List<(_TreeRow, Rect)> _shown(FolderTree tree) => [
    for (final row in _rows(tree))
      if (row.folder case final folder?)
        if (_rowKeys[folder.id]?.currentContext?.findRenderObject()
            case final RenderBox box when box.attached && box.hasSize)
          (row, box.localToGlobal(Offset.zero) & box.size),
  ];

  /// Where letting go of [_carried] at [at] would put it: inside the row
  /// under it, over that row's middle half; between rows, near an edge, at
  /// the level the pointer's x picks, from the top level at the far left
  /// to inside the row above; or nowhere, with why.
  _Landing? _landingAt(FolderTree tree, Offset at) {
    final carriedId = _carried;
    final carried = carriedId == null ? null : tree.byId(carriedId);
    if (carried == null) return null;
    final shown = _shown(tree);
    final index = shown.indexWhere(
      (each) => each.$2.top <= at.dy && at.dy < each.$2.bottom,
    );
    if (index < 0) return null;
    final (row, rect) = shown[index];
    final folder = row.folder!;
    final share = (at.dy - rect.top) / rect.height;
    bool within(Folder each) => tree.isWithin(each.id, carried.id);
    if (folder.id != carried.id && within(folder)) {
      return _Landing.refused(
        '${folder.name} is inside ${carried.name}, so ${carried.name} can’t '
        'go there',
      );
    }
    if (share >= 0.25 && share <= 0.75) {
      if (folder.id == carried.id) return null;
      final refusal = widget.store.checkMove(carried.id, parentId: folder.id);
      if (refusal != null) return _Landing.refused(folderRefusalText(refusal));
      return _Landing.inside(
        folder.id,
        tree
            .childrenOf(folder.id)
            .where((each) => each.id != carried.id)
            .length,
        'Move into ${folder.name}',
      );
    }
    final rest = [
      for (final each in shown)
        if (each.$1.folder!.id == carried.id || !within(each.$1.folder!)) each,
    ];
    final at0 = rest.indexWhere((each) => each.$1.folder!.id == folder.id);
    final above = share < 0.25 ? (at0 > 0 ? rest[at0 - 1] : null) : rest[at0];
    final below = share < 0.25
        ? rest[at0]
        : (at0 + 1 < rest.length ? rest[at0 + 1] : null);
    final lineY = share < 0.25 ? rect.top : rect.bottom;
    // Levels count from 1 at the top. The carried notebook's own row stands
    // for where it is now, so the row it is in is skipped as a parent.
    final aboveFolder = above?.$1.folder;
    final belowDepth = below?.$1.depth ?? 1;
    final most = aboveFolder == null
        ? 1
        : above!.$1.depth + (aboveFolder.id == carried.id ? 0 : 1);
    final least = math.min(belowDepth, most);
    final left = rect.left + NoteListRowFace.padding;
    final picked = ((at.dx - left) / NotebookTree.indent).floor() + 1;
    var level = picked.clamp(least, most);
    String? parentId;
    var place = 0;
    for (; level >= least; level--) {
      if (aboveFolder == null) {
        parentId = null;
        place = 0;
      } else if (level == above!.$1.depth + 1) {
        parentId = aboveFolder.id;
        place = 0;
      } else {
        final chain = tree.pathOf(aboveFolder.id);
        final sibling = chain[level - 1];
        parentId = sibling.parentId;
        final siblings = [
          for (final each in tree.childrenOf(parentId))
            if (each.id != carried.id) each.id,
        ];
        place = sibling.id == carried.id
            ? tree
                  .childrenOf(parentId)
                  .indexWhere((each) => each.id == carried.id)
            : siblings.indexOf(sibling.id) + 1;
      }
      if (widget.store.checkMove(carried.id, parentId: parentId) == null) break;
    }
    if (level < least) {
      final refusal = widget.store.checkMove(carried.id, parentId: parentId);
      return _Landing.refused(folderRefusalText(refusal!));
    }
    final box = _listKey.currentContext?.findRenderObject();
    if (box is! RenderBox) return null;
    final origin = box.localToGlobal(Offset.zero);
    return _Landing.between(
      parentId,
      place,
      line: Rect.fromLTRB(
        left +
            NotebookTree.indent *
                math.min(level - 1, NotebookTree.indentLevels) -
            origin.dx,
        lineY - origin.dy - 1,
        rect.right - NoteListRowFace.padding - origin.dx,
        lineY - origin.dy + 1,
      ),
    );
  }

  bool _escapeCarry(KeyEvent event) {
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.escape ||
        _carried == null) {
      return false;
    }
    EscapeKey.taken(event);
    _dropCarry();
    return true;
  }

  void _dropCarry() {
    HardwareKeyboard.instance.removeHandler(_escapeCarry);
    _unfold?.cancel();
    _unfold = null;
    _unfolding = null;
    _holding?.cancel();
    _holding = null;
    if (!mounted) return;
    setState(() {
      _press = null;
      _held = false;
      _carried = null;
      _carriedAt = null;
      _landing = null;
    });
  }

  void _carryMoved(FolderTree tree, PointerMoveEvent event) {
    final press = _press;
    if (press == null || event.buttons != kPrimaryButton) return;
    if (_carried == null) {
      final moved = (event.position - press.from).distance;
      if (press.touch && !_held) {
        // A finger that moves before the hold scrolls the list instead.
        if (moved > kTouchSlop) _dropCarry();
        return;
      }
      if (moved <= (press.touch ? NoteDraggable.heldStill : 4)) return;
      _carried = press.id;
      HardwareKeyboard.instance.addHandler(_escapeCarry);
    }
    final landing = _landingAt(tree, event.position);
    final unfold = switch (landing?.into) {
      final id?
          when !widget.open.contains(id) && tree.childrenOf(id).isNotEmpty =>
        id,
      _ => null,
    };
    if (unfold != _unfolding) {
      _unfold?.cancel();
      _unfolding = unfold;
      _unfold = unfold == null
          ? null
          : Timer(NotebookTree.unfoldAfter, () {
              _unfolding = null;
              if (mounted && _carried != null) widget.onFold(unfold, true);
            });
    }
    if (landing case final to? when !to.refused && !to.samePlace(_landing)) {
      Haptics.movedOver();
    }
    setState(() {
      _carriedAt = event.position;
      _landing = landing;
    });
  }

  void _carryEnded(FolderTree tree) {
    final carried = _carried;
    final landing = _landing;
    final press = _press;
    final held = _held;
    _dropCarry();
    if (carried == null) {
      // A finger held and let go in place: the notebook's menu, and no tap.
      if (press != null && held) {
        _carryJustEnded = true;
        scheduleMicrotask(() => _carryJustEnded = false);
        if (tree.byId(press.id) case final folder?) {
          widget.onMenu(context, folder, press.from);
        }
      }
      return;
    }
    // The row's tap comes once this pointer's events are through, and
    // opens nothing after a carry.
    _carryJustEnded = true;
    scheduleMicrotask(() => _carryJustEnded = false);
    if (landing == null || landing.refused) return;
    final said = widget.onPlace(carried, landing.parentId, landing.index);
    Haptics.dropped();
    if (landing.into case final into?) widget.onFold(into, true);
    if (said != null) {
      SemanticsService.sendAnnouncement(
        View.of(context),
        said,
        Directionality.of(context),
      );
      focusRow(carried);
    }
  }

  /// The tree as the mouse carries notebooks in it: a press on a row and a
  /// move takes it up, with its name and what letting go would do beside
  /// the pointer, a line where it would go between rows, and "not allowed"
  /// where it can't go. Esc puts it down where it was.
  Widget _carries(BuildContext context, FolderTree tree, Widget list) {
    final landing = _landing;
    final carried = _carried == null ? null : tree.byId(_carried!);
    final at = _carriedAt;
    return Listener(
      onPointerDown: (event) {
        // The mouse carries at once; a finger or a pen only once it has held
        // still, so that one across the tree scrolls it.
        final touch =
            event.kind == PointerDeviceKind.touch ||
            event.kind == PointerDeviceKind.stylus;
        if ((event.kind != PointerDeviceKind.mouse && !touch) ||
            event.buttons != kPrimaryButton ||
            widget.naming != null ||
            _finding) {
          return;
        }
        final row = _shown(
          tree,
        ).where((each) => each.$2.contains(event.position)).firstOrNull;
        _press = row == null
            ? null
            : (id: row.$1.folder!.id, from: event.position, touch: touch);
        _holding?.cancel();
        _holding = row == null || !touch
            ? null
            : Timer(kLongPressTimeout, () {
                if (!mounted || _press == null) return;
                Haptics.pickedUp();
                setState(() => _held = true);
              });
      },
      onPointerMove: (event) => _carryMoved(tree, event),
      onPointerUp: (_) => _carryEnded(tree),
      onPointerCancel: (_) => _dropCarry(),
      child: MouseRegion(
        cursor: carried == null
            ? MouseCursor.defer
            : landing?.refused ?? false
            ? SystemMouseCursors.forbidden
            : SystemMouseCursors.grabbing,
        child: OverlayPortal(
          controller: _carryPortal,
          overlayChildBuilder: (context) => carried == null || at == null
              ? const SizedBox.shrink()
              : Positioned(
                  left: at.dx,
                  top: at.dy,
                  child: IgnorePointer(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        NoteDragFeedback(
                          title: carried.name,
                          cover: lookOf(carried),
                        ),
                        if (landing?.said case final said?) NoteDropLabel(said),
                      ],
                    ),
                  ),
                ),
          child: Stack(
            key: _listKey,
            children: [
              list,
              if (landing?.line case final line?)
                Positioned.fromRect(
                  rect: line,
                  child: IgnorePointer(
                    child: _LevelLine(color: context.palette.accent),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  final _carryPortal = OverlayPortalController()..show();

  /// ⌥⌘ with an arrow (Alt+Shift off a Mac): ↑ ↓ trade places with the
  /// notebook beside it, → goes inside the one above, ← out one level.
  void _moveByKey(FolderTree tree, String id, LogicalKeyboardKey key) {
    final folder = tree.byId(id);
    if (folder == null) return;
    final siblings = tree.childrenOf(folder.parentId);
    final index = siblings.indexWhere((each) => each.id == id);
    final (String? parentId, int place)? to = switch (key) {
      LogicalKeyboardKey.arrowUp when index > 0 => (folder.parentId, index - 1),
      LogicalKeyboardKey.arrowDown when index < siblings.length - 1 => (
        folder.parentId,
        index + 1,
      ),
      LogicalKeyboardKey.arrowRight when index > 0 => (
        siblings[index - 1].id,
        tree.childrenOf(siblings[index - 1].id).length,
      ),
      LogicalKeyboardKey.arrowLeft when folder.parentId != null => (
        tree.byId(folder.parentId!)?.parentId,
        tree
                .childrenOf(tree.byId(folder.parentId!)?.parentId)
                .indexWhere((each) => each.id == folder.parentId) +
            1,
      ),
      _ => null,
    };
    if (to == null) return;
    final refusal = widget.store.checkMove(id, parentId: to.$1);
    if (refusal != null) {
      SemanticsService.sendAnnouncement(
        View.of(context),
        folderRefusalText(refusal),
        Directionality.of(context),
      );
      return;
    }
    final said = widget.onPlace(id, to.$1, to.$2);
    if (to.$1 case final parentId? when key == LogicalKeyboardKey.arrowRight) {
      widget.onFold(parentId, true);
    }
    if (said != null) {
      SemanticsService.sendAnnouncement(
        View.of(context),
        said,
        Directionality.of(context),
      );
    }
    focusRow(id);
  }

  Widget _findField(BuildContext context, FolderTree tree) {
    final palette = context.palette;
    void openFirst() {
      final rows = _rows(tree);
      if (rows.firstOrNull?.folder case final folder?) {
        final id = folder.id;
        _find.clear();
        setState(() {});
        widget.onOpen(id, newTab: false);
        focusRow(id);
      } else if (_query.isNotEmpty) {
        final name = _query;
        _find.clear();
        setState(() {});
        widget.onFindNew(name);
      }
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpace.s16,
        0,
        AppSpace.s16,
        AppSpace.s8,
      ),
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): () {
            if (_find.text.isEmpty) return _findFocus.unfocus();
            _find.clear();
            setState(() {});
          },
          const SingleActivator(LogicalKeyboardKey.arrowDown): () {
            if (_rows(tree).firstOrNull?.folder case final folder?) {
              focusRow(folder.id);
            }
          },
        },
        child: Container(
          height: AppControlMetrics.scaleBar(context, 28),
          padding: const EdgeInsets.symmetric(horizontal: AppSpace.s8),
          decoration: BoxDecoration(
            color: palette.desk.control,
            borderRadius: BorderRadius.circular(AppRadii.control),
          ),
          child: Row(
            children: [
              KapyIcon(
                KapyIcons.searchRounded,
                size: 14,
                color: palette.textTertiary,
              ),
              const SizedBox(width: AppSpace.s8),
              Expanded(
                child: TextField(
                  key: const ValueKey('notebooks-find'),
                  controller: _find,
                  focusNode: _findFocus,
                  contextMenuBuilder: kapyTextFieldMenu,
                  maxLines: 1,
                  textInputAction: TextInputAction.search,
                  onChanged: (_) => setState(() {}),
                  onSubmitted: (_) => openFirst(),
                  style: NoteListRowFace.nameStyle(palette.textPrimary),
                  cursorColor: palette.accent,
                  decoration: InputDecoration.collapsed(
                    hintText: 'Find a notebook',
                    hintStyle: NoteListRowFace.nameStyle(palette.textTertiary),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  double _rowHeight(BuildContext context) =>
      MediaQuery.textScalerOf(context).scale(NoteListRowFace.rowHeight);

  /// The guide lines before a row [depth] levels down, one for each level
  /// above it, up to [NotebookTree.indentLevels].
  Widget _guides(BuildContext context, int depth) {
    final line = context.palette.desk.line;
    final levels = math.max(0, math.min(depth - 1, NotebookTree.indentLevels));
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < levels; i++)
          SizedBox(
            width: NotebookTree.indent,
            child: Center(
              child: SizedBox(
                width: 1,
                height: _rowHeight(context),
                child: ColoredBox(color: line),
              ),
            ),
          ),
      ],
    );
  }

  Widget _row(
    BuildContext context,
    FolderTree tree,
    _TreeRow row,
    Folder folder,
    int count, {
    bool dropping = false,
  }) {
    final palette = context.palette;
    final desk = palette.desk;
    final id = folder.id;
    final hasInside = tree.childrenOf(id).isNotEmpty;
    final unfolded = widget.open.contains(id);
    final selected = widget.selected == id;
    final hovered = _hovered == id;
    final focused = _keyboard && _treeFocus.hasFocus && _focused == id;
    final naming = widget.naming;
    final renaming = naming != null && naming.folderId == id;
    final path = row.path;
    final flat = path != null;
    final nameStyle = NoteListRowFace.nameStyle(
      palette.textPrimary,
      open: selected,
    );
    final parent = switch (folder.parentId) {
      final parentId? => tree.byId(parentId),
      null => null,
    };
    final label = [
      folder.name,
      count == 1 ? '1 note' : '$count notes',
      if (parent != null) 'in ${parent.name}',
      if (!flat) '${row.position} of ${row.siblings}',
    ].join(', ');
    Widget name = Text(
      folder.name,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: nameStyle,
    );
    if (folder.name.runes.length > 22) {
      name = Tooltip(
        message: folder.name,
        excludeFromSemantics: true,
        child: name,
      );
    }
    final buttons = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _smallButton(
          context,
          key: ValueKey('notebook-row-new-$id'),
          icon: KapyIcons.addRounded,
          tooltip: 'New notebook inside',
          onPressed: folder.depth >= folderDepthMax
              ? null
              : () => widget.onNewInside(id),
        ),
        const SizedBox(width: AppSpace.s2),
        Builder(
          builder: (button) => _smallButton(
            context,
            key: ValueKey('notebook-row-more-$id'),
            icon: KapyIcons.moreHorizontalRounded,
            tooltip: 'Notebook actions',
            onPressed: () {
              final box = button.findRenderObject()! as RenderBox;
              widget.onMenu(
                context,
                folder,
                box.localToGlobal(Offset(0, box.size.height + 4)),
              );
            },
          ),
        ),
      ],
    );
    void open() {
      if (_carried != null || _carryJustEnded) return;
      final newTab = _mod;
      setState(() {
        _focused = id;
        _keyboard = false;
      });
      _treeFocus.requestFocus();
      if (flat) {
        _find.clear();
        setState(() {});
      }
      widget.onOpen(id, newTab: newTab);
    }

    final carried = _carried != null && tree.isWithin(id, _carried!);
    final into = _landing?.into == id;
    dropping = dropping || into;
    return Opacity(
      opacity: carried ? 0.45 : 1,
      child: Semantics(
        key: ValueKey('notebook-row-$id'),
        container: true,
        button: true,
        selected: selected,
        expanded: hasInside && !flat ? unfolded : null,
        label: label,
        onTap: () => widget.onOpen(id, newTab: false),
        child: MouseRegion(
          onEnter: (_) => setState(() => _hovered = id),
          onExit: (_) {
            if (_hovered == id) setState(() => _hovered = null);
          },
          child: Listener(
            onPointerDown: (event) {
              if (renaming) return;
              if (event.buttons == kMiddleMouseButton) {
                widget.onOpen(id, newTab: true);
              } else if (event.buttons == kSecondaryButton) {
                widget.onMenu(context, folder, event.position);
              }
            },
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              excludeFromSemantics: true,
              onTap: renaming ? null : open,
              child: Container(
                key: _rowKeys.putIfAbsent(id, GlobalKey.new),
                height: renaming ? null : _rowHeight(context),
                constraints: BoxConstraints(minHeight: _rowHeight(context)),
                padding: EdgeInsets.symmetric(
                  horizontal: NoteListRowFace.padding,
                ),
                decoration: BoxDecoration(
                  color: dropping
                      ? Theme.of(context).colorScheme.primaryContainer
                      : selected
                      ? desk.selected
                      : hovered
                      ? desk.hover
                      : null,
                  borderRadius: BorderRadius.circular(AppRadii.control),
                  border: focused
                      ? Border.all(color: palette.focusRing, width: 2)
                      : dropping
                      ? Border.all(color: palette.accent)
                      : null,
                ),
                child: Row(
                  children: [
                    if (!flat) _guides(context, row.depth),
                    SizedBox(
                      width: NoteListRowFace.markSlot,
                      child: Center(child: NotebookMark(look: lookOf(folder))),
                    ),
                    SizedBox(width: NoteListRowFace.gap),
                    Expanded(
                      child: renaming
                          ? KeyedSubtree(
                              key: ObjectKey(naming),
                              child: _NameField(
                                key: ValueKey('notebook-renaming-$id'),
                                draft: _draftFor(naming),
                                style: nameStyle,
                                onDone: _named,
                              ),
                            )
                          : Row(
                              children: [
                                Flexible(child: name),
                                if (flat && path.isNotEmpty) ...[
                                  const SizedBox(width: AppSpace.s8),
                                  Flexible(
                                    child: Text(
                                      path,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: NoteListRowFace.timeStyle(
                                        palette.textTertiary,
                                      ),
                                    ),
                                  ),
                                ],
                                if (hasInside && !flat) ...[
                                  const SizedBox(width: AppSpace.s4),
                                  _FoldArrow(
                                    key: ValueKey('notebook-fold-$id'),
                                    open: unfolded,
                                    name: folder.name,
                                    onPressed: () {
                                      setState(() => _focused = id);
                                      widget.onFold(id, !unfolded);
                                    },
                                  ),
                                ],
                              ],
                            ),
                    ),
                    SizedBox(width: NoteListRowFace.gap),
                    if ((hovered || focused) && !renaming && !flat)
                      buttons
                    else
                      ExcludeSemantics(
                        child: Text(
                          '$count',
                          key: ValueKey('notebook-count-$id'),
                          style: NoteListRowFace.timeStyle(
                            selected
                                ? palette.textSecondary
                                : palette.textTertiary,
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
    );
  }

  Widget _namingRow(BuildContext context, FolderTree tree, _TreeRow row) {
    final palette = context.palette;
    final parent = switch (row.namingIn) {
      final parentId? => tree.byId(parentId),
      null => null,
    };
    return Container(
      key: _namingKey,
      constraints: BoxConstraints(minHeight: _rowHeight(context)),
      padding: EdgeInsets.symmetric(horizontal: NoteListRowFace.padding),
      decoration: BoxDecoration(
        color: palette.desk.selected,
        borderRadius: BorderRadius.circular(AppRadii.control),
      ),
      child: Row(
        children: [
          _guides(context, row.depth),
          SizedBox(
            width: NoteListRowFace.markSlot,
            child: Center(
              child: NotebookMark(
                look: parent == null ? nextLook(tree) : lookOf(parent),
              ),
            ),
          ),
          SizedBox(width: NoteListRowFace.gap),
          Expanded(
            child: KeyedSubtree(
              key: ObjectKey(widget.naming),
              child: _NameField(
                key: const ValueKey('notebook-new-name'),
                draft: _draftFor(widget.naming!),
                style: NoteListRowFace.nameStyle(palette.textPrimary),
                onDone: _named,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _plainRow(
    BuildContext context, {
    required Key key,
    required KapyIconData icon,
    required String label,
    required VoidCallback onTap,
    required String hoverId,
    bool selected = false,
    int? count,
    bool focused = false,
    bool dropping = false,
    GlobalKey? boxKey,
    int lines = 1,
  }) {
    final palette = context.palette;
    final desk = palette.desk;
    final hovered = _hovered == hoverId;
    return Semantics(
      key: key,
      container: true,
      button: true,
      selected: selected,
      label: [
        label,
        if (count != null) count == 1 ? '1 note' : '$count notes',
      ].join(', '),
      onTap: onTap,
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = hoverId),
        onExit: (_) {
          if (_hovered == hoverId) setState(() => _hovered = null);
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          onTap: onTap,
          child: Container(
            key: boxKey,
            height: lines == 1 ? _rowHeight(context) : null,
            constraints: BoxConstraints(minHeight: _rowHeight(context)),
            padding: EdgeInsets.symmetric(
              horizontal: NoteListRowFace.padding,
              vertical: lines == 1 ? 0 : AppSpace.s4,
            ),
            decoration: BoxDecoration(
              color: dropping
                  ? Theme.of(context).colorScheme.primaryContainer
                  : selected
                  ? desk.selected
                  : hovered
                  ? desk.hover
                  : null,
              borderRadius: BorderRadius.circular(AppRadii.control),
              border: focused
                  ? Border.all(color: palette.focusRing, width: 2)
                  : dropping
                  ? Border.all(color: palette.accent)
                  : null,
            ),
            child: Row(
              children: [
                SizedBox(
                  width: NoteListRowFace.markSlot,
                  child: Center(
                    child: KapyIcon(
                      icon,
                      size: AppPlatform.hasPointer ? 16 : 18,
                      color: palette.textSecondary,
                    ),
                  ),
                ),
                SizedBox(width: NoteListRowFace.gap),
                Expanded(
                  child: Text(
                    label,
                    maxLines: lines,
                    overflow: TextOverflow.ellipsis,
                    style: NoteListRowFace.nameStyle(
                      palette.textPrimary,
                      open: selected,
                    ),
                  ),
                ),
                if (count != null) ...[
                  SizedBox(width: NoteListRowFace.gap),
                  ExcludeSemantics(
                    child: Text(
                      '$count',
                      style: NoteListRowFace.timeStyle(
                        selected ? palette.textSecondary : palette.textTertiary,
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

  /// [row], which unfolds a notebook with notebooks inside once a note has
  /// been held over it a moment, as the tree springs open under a drag.
  Widget _unfoldsUnder(FolderTree tree, String id, Widget row) =>
      widget.open.contains(id) ||
          tree.childrenOf(id).isEmpty ||
          _find.text.trim().isNotEmpty
      ? row
      : NoteDragHold(
          delay: NotebookTree.unfoldAfter,
          onHeld: () => widget.onFold(id, true),
          child: row,
        );

  Widget _looseRowOf(
    BuildContext context,
    int count, {
    bool dropping = false,
  }) => _plainRow(
    context,
    dropping: dropping,
    key: const ValueKey('notebooks-loose'),
    icon: KapyIcons.noteOutlined,
    label: 'Not in a notebook',
    count: count,
    selected: widget.looseSelected,
    focused: _keyboard && _treeFocus.hasFocus && _focused == _looseRow,
    boxKey: _rowKeys.putIfAbsent(_looseRow, GlobalKey.new),
    hoverId: _looseRow,
    onTap: () {
      setState(() {
        _focused = _looseRow;
        _keyboard = false;
      });
      _treeFocus.requestFocus();
      widget.onOpenLoose();
    },
  );

  Widget _smallButton(
    BuildContext context, {
    required Key key,
    required KapyIconData icon,
    required String tooltip,
    required VoidCallback? onPressed,
  }) => CompactIconButton(
    key: key,
    tooltip: tooltip,
    semanticLabel: tooltip,
    extent: 20,
    radius: AppRadii.small,
    foregroundColor: context.palette.textSecondary,
    onPressed: onPressed,
    icon: KapyIcon(icon, size: 14),
  );
}

/// The arrow right after a notebook's name: it folds or unfolds, and only
/// that.
class _FoldArrow extends StatelessWidget {
  const _FoldArrow({
    super.key,
    required this.open,
    required this.name,
    required this.onPressed,
  });

  final bool open;
  final String name;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: open ? 'Fold $name' : 'Unfold $name',
    excludeSemantics: true,
    onTap: onPressed,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onPressed,
      child: SizedBox.square(
        dimension: 18,
        child: Center(
          child: KapyIcon(
            open ? KapyIcons.chevronDownRounded : KapyIcons.chevronRightRounded,
            size: 14,
            color: context.palette.textTertiary,
          ),
        ),
      ),
    ),
  );
}

/// A notebook's name being written in its row, focused once it is built.
/// Return gives [onDone] what it says, and the field stays open saying why
/// if the name won't do; a click elsewhere does the same as it leaves, and
/// Esc gives null.
class _NameField extends StatefulWidget {
  const _NameField({
    super.key,
    required this.draft,
    required this.style,
    required this.onDone,
  });

  final TextEditingController draft;
  final TextStyle style;
  final FolderRefusal? Function(String? name, {required bool leaving}) onDone;

  @override
  State<_NameField> createState() => _NameFieldState();
}

class _NameFieldState extends State<_NameField> {
  final _focus = FocusNode(debugLabel: 'Notebook name');
  FolderRefusal? _refusal;
  bool _done = false;

  @override
  void initState() {
    super.initState();
    _focus.addListener(() {
      if (!_focus.hasFocus) _finish(widget.draft.text, leaving: true);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focus.requestFocus();
    });
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  void _finish(String? name, {bool leaving = false}) {
    if (_done) return;
    final refusal = widget.onDone(name, leaving: leaving);
    if (refusal == null || leaving || name == null) {
      _done = true;
      return;
    }
    setState(() => _refusal = refusal);
    _focus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final refusal = _refusal;
    final field = TapRegion(
      onTapOutside: (_) => _finish(widget.draft.text, leaving: true),
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): () => _finish(null),
        },
        child: TextField(
          key: const ValueKey('notebook-name-field'),
          controller: widget.draft,
          focusNode: _focus,
          contextMenuBuilder: kapyTextFieldMenu,
          inputFormatters: [LengthLimitingTextInputFormatter(folderNameMax)],
          maxLines: 1,
          textInputAction: TextInputAction.done,
          onChanged: (_) {
            if (_refusal != null) setState(() => _refusal = null);
          },
          onEditingComplete: () {},
          onSubmitted: _finish,
          style: widget.style,
          cursorColor: palette.accent,
          decoration: InputDecoration.collapsed(
            hintText: 'Notebook name',
            hintStyle: widget.style.copyWith(color: palette.textTertiary),
          ),
        ),
      ),
    );
    if (refusal == null) return field;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpace.s4),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          field,
          const SizedBox(height: AppSpace.s2),
          Semantics(
            liveRegion: true,
            child: Text(
              folderRefusalText(refusal),
              key: const ValueKey('notebook-name-refused'),
              style: NoteListRowFace.timeStyle(palette.dangerText),
            ),
          ),
        ],
      ),
    );
  }
}

/// Files the notes dropped on what [builder] builds in [folderId], null
/// taking them out of every notebook, and says while a drag that would file
/// any of them there is over it: one carrying notes a notebook takes, not
/// all of them there already. Under the card it says what letting go would
/// do: "Move to Lisbon", "Take out of Work", or "Already in Lisbon".
class NoteFileDrop extends StatelessWidget {
  const NoteFileDrop({
    super.key,
    required this.tree,
    required this.folderId,
    required this.onDrop,
    required this.builder,
    this.deep = false,
  });

  final FolderTree tree;
  final String? folderId;
  final ValueChanged<List<String>> onDrop;
  final Widget Function(BuildContext context, bool over) builder;

  /// Whether a note anywhere inside the notebook stays where it is, as its
  /// page counts the notes in its notebooks too; a notebook's row or card
  /// still takes a note up out of a notebook inside it.
  final bool deep;

  /// Whether letting go of [noteId] here files it somewhere new.
  bool _moves(String noteId) => switch ((tree.folderOf(noteId), folderId)) {
    (final at?, final into?) when deep => !tree.isWithin(at, into),
    (final at, final into) => at != into,
  };

  String _said(List<String> noteIds) {
    final moving = noteIds.where(_moves).toList();
    final into = folderId == null ? null : tree.byId(folderId!);
    if (into != null) {
      return moving.isEmpty
          ? 'Already in ${into.name}'
          : 'Move to ${into.name}';
    }
    if (moving.isEmpty) return 'Not in a notebook already';
    final from = {for (final id in moving) tree.folderOf(id)};
    return switch (from.length == 1 ? tree.byId(from.single ?? '') : null) {
      final folder? => 'Take out of ${folder.name}',
      null => 'Take out of their notebooks',
    };
  }

  @override
  Widget build(BuildContext context) => DragTarget<NoteDragData>(
    onWillAcceptWithDetails: (details) {
      final fileable = details.data.fileable;
      if (fileable.isEmpty || !NoteDraggable.landing) return false;
      NoteDraggable.label.value = _said(fileable);
      return fileable.any(_moves);
    },
    onLeave: (_) => NoteDraggable.label.value = null,
    onAcceptWithDetails: (details) {
      NoteDraggable.label.value = null;
      if (!NoteDraggable.landing) return;
      onDrop([
        for (final id in details.data.fileable)
          if (_moves(id)) id,
      ]);
    },
    builder: (context, over, _) => ValueListenableBuilder(
      valueListenable: NoteDraggable.carrying,
      builder: (context, _, _) =>
          builder(context, over.isNotEmpty && NoteDraggable.landing),
    ),
  );
}

/// Calls [onHeld] once a dragged note has been held over [child] for
/// [delay], saying [label] under the card meanwhile.
class NoteDragHold extends StatefulWidget {
  const NoteDragHold({
    super.key,
    required this.onHeld,
    required this.child,
    this.delay = const Duration(milliseconds: 500),
    this.label,
  });

  final VoidCallback onHeld;
  final Widget child;
  final Duration delay;
  final String? label;

  @override
  State<NoteDragHold> createState() => _NoteDragHoldState();
}

class _NoteDragHoldState extends State<NoteDragHold> {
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
      if (!NoteDraggable.landing) return false;
      if (widget.label case final label?) NoteDraggable.label.value = label;
      _hold ??= Timer(widget.delay, () {
        _hold = null;
        if (NoteDraggable.landing) widget.onHeld();
      });
      return false;
    },
    onLeave: (_) {
      _letGo();
      if (widget.label != null) NoteDraggable.label.value = null;
    },
    builder: (context, _, _) => widget.child,
  );
}

/// Where letting go of a carried notebook would put it: inside [into],
/// between rows at [line] in [parentId] at [index], or nowhere, [refused],
/// with [said] saying why.
class _Landing {
  const _Landing.inside(String this.into, this.index, String this.said)
    : parentId = into,
      line = null,
      refused = false;

  const _Landing.between(this.parentId, this.index, {required Rect this.line})
    : into = null,
      said = null,
      refused = false;

  const _Landing.refused(String this.said)
    : into = null,
      parentId = null,
      index = 0,
      line = null,
      refused = true;

  final String? into;
  final String? parentId;
  final int index;
  final Rect? line;
  final String? said;
  final bool refused;

  /// Whether letting go here would put it where [other] would.
  bool samePlace(_Landing? other) =>
      other != null &&
      other.refused == refused &&
      other.into == into &&
      other.parentId == parentId &&
      other.index == index;
}

/// The 2 px line a carried notebook would land on, with a ring at its
/// start at the level it would land on.
class _LevelLine extends StatelessWidget {
  const _LevelLine({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) => Stack(
    key: const ValueKey('notebook-level-line'),
    clipBehavior: Clip.none,
    children: [
      Positioned.fill(child: ColoredBox(color: color)),
      Positioned(
        left: -4,
        top: -3,
        child: Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: color, width: 2),
            color: context.palette.surfaceBackground,
          ),
        ),
      ),
    ],
  );
}

/// A pinned notebook as a tile among a computer's pins (KAP-1008): its
/// cover and its name on the control fill, with the notebook it is in after
/// the name where another pinned notebook has the same one. A click opens
/// its page, a right click its menu, and a note let go on it goes in.
class NotebookPinTile extends StatefulWidget {
  const NotebookPinTile({
    super.key,
    required this.tree,
    required this.folder,
    required this.selected,
    required this.onOpen,
    required this.onMenu,
    required this.onDrop,
    this.within,
  });

  final FolderTree tree;
  final Folder folder;

  /// Whether the notebook's page is in front.
  final bool selected;

  /// The name of the notebook [folder] is in, where it is needed to tell
  /// two pins apart.
  final String? within;
  final void Function({required bool behind}) onOpen;
  final void Function(BuildContext context, Offset at) onMenu;
  final ValueChanged<List<String>> onDrop;

  @override
  State<NotebookPinTile> createState() => _NotebookPinTileState();
}

class _NotebookPinTileState extends State<NotebookPinTile> {
  bool _hovering = false;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final desk = palette.desk;
    final folder = widget.folder;
    final radius = BorderRadius.circular(
      AppPlatform.hasPointer ? AppRadii.control : 10,
    );
    return NoteFileDrop(
      tree: widget.tree,
      folderId: folder.id,
      onDrop: widget.onDrop,
      builder: (context, over) => Semantics(
        button: true,
        selected: widget.selected,
        label: [folder.name, ?widget.within, 'pinned notebook'].join(', '),
        excludeSemantics: true,
        onTap: () => widget.onOpen(behind: false),
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: (_) => setState(() => _hovering = true),
          onExit: (_) => setState(() => _hovering = false),
          child: Listener(
            onPointerDown: (event) {
              if (event.buttons == kSecondaryButton) {
                widget.onMenu(context, event.position);
              }
            },
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => widget.onOpen(behind: clickOpensTabBehind()),
              onTertiaryTapUp: (_) => widget.onOpen(behind: true),
              // A finger's hold is its right click.
              onLongPressStart: (details) {
                Haptics.held();
                widget.onMenu(context, details.globalPosition);
              },
              child: Container(
                key: ValueKey('notebook-pin-${folder.id}'),
                constraints: BoxConstraints(
                  minHeight: MediaQuery.textScalerOf(
                    context,
                  ).scale(NoteListRowFace.rowHeight),
                ),
                padding: EdgeInsets.symmetric(
                  horizontal: NoteListRowFace.padding,
                ),
                alignment: AlignmentDirectional.centerStart,
                decoration: BoxDecoration(
                  color: over
                      ? Theme.of(context).colorScheme.primaryContainer
                      : widget.selected || _hovering
                      ? desk.selected
                      : desk.control,
                  border: over ? Border.all(color: palette.accent) : null,
                  borderRadius: radius,
                ),
                child: Row(
                  spacing: AppSpace.s8,
                  children: [
                    SizedBox.square(
                      dimension: NoteListRowFace.markSlot,
                      child: Center(child: NotebookMark(look: lookOf(folder))),
                    ),
                    Flexible(
                      child: Text(
                        folder.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: NoteListRowFace.nameStyle(
                          palette.textPrimary,
                          open: widget.selected,
                        ),
                      ),
                    ),
                    if (widget.within case final within?)
                      Flexible(
                        child: Text(
                          within,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: NoteListRowFace.timeStyle(
                            palette.textTertiary,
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
    );
  }
}
