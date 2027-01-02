import 'dart:math' as math;

import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:material_ui/material_ui.dart';

import '../core/haptics.dart';
import '../core/platform.dart';
import '../core/theme.dart';
import '../core/toast.dart' show ToastClearance;
import '../data/folders.dart';
import '../data/note.dart';
import 'compact_icon_button.dart';
import 'folders_ui.dart' show AddNotesPanel, AskedAddNotes;
import 'kapy_ai/kapy_ask_bar.dart' show KapyBarAside, KapyBarRoom;
import 'note_tabs.dart' show clickOpensTabBehind;
import 'notebook_cover.dart';
import 'notebook_tree.dart' show NoteFileDrop, NotebookRowMenu, notebookCounts;
import 'notes_grouping.dart' show NoteGroup;
import 'notes_list.dart' show NotesFilterChip, NotesGroupHeading;
import 'phone_note_filters.dart';
import 'tonal_button.dart';

/// What the pages about notebooks share: the 680 column, as wide as a
/// note's, the title as far under the row as a note's headline
/// ([EditorMetrics.headRoom]), and the title and meta lines.
abstract final class NotebookPageLayout {
  static const double width = 680;

  static TextStyle titleStyle(CalcPalette palette) =>
      TextRole.pageTitle.style(palette);

  static TextStyle metaStyle(CalcPalette palette) =>
      TextRole.meta.style(palette);

  static TextStyle headingStyle(CalcPalette palette) =>
      TextRole.meta.style(palette);

  /// Below this a page keeps the narrower margins of a touch screen, so the
  /// smallest window still has room for a title line.
  static const double _wideEdgeLeast = 480;

  /// [rows], then [notes] under their headings, each by [noteTile], in the
  /// column, centred in what the page has. Only the rows in sight are made,
  /// so a notebook of a thousand notes opens and redraws within a frame.
  ///
  /// With [pathFirst] the rows open with a path line, which takes the top of
  /// the room above the title, as a filed note's folders do.
  static Widget column({
    required Key key,
    required List<Widget> rows,
    bool pathFirst = false,
    List<NoteGroup> notes = const [],
    Widget Function(Note note, {bool clockOnly})? noteTile,
  }) {
    final below = <Widget Function()>[
      for (final each in notes) ...[
        () => Padding(
          padding: const EdgeInsets.only(top: AppSpace.s16),
          child: NotesGroupHeading(
            key: ValueKey('notebook-group-${each.label}'),
            label: each.label,
            firstNoteId: each.notes.firstOrNull?.id,
            detail: each.detail,
          ),
        ),
        for (final note in each.notes)
          () => noteTile!(note, clockOnly: each.day != null),
      ],
    ];
    return LayoutBuilder(
      builder: (context, constraints) {
        final edge =
            AppPlatform.hasPointer && constraints.maxWidth >= _wideEdgeLeast
            ? AppSpace.s40
            : AppSpace.s24;
        final column = (constraints.maxWidth - 2 * edge).clamp(0.0, width);
        final side = (constraints.maxWidth - column) / 2;
        return ListView.builder(
          key: key,
          padding: EdgeInsets.fromLTRB(
            side,
            EditorMetrics.headRoom(MediaQuery.sizeOf(context)) -
                (pathFirst ? EditorMetrics.pathRow + EditorMetrics.pathGap : 0),
            side,
            math.max(120, KapyBarRoom.of(context)),
          ),
          itemCount: rows.length + below.length,
          itemBuilder: (context, index) =>
              index < rows.length ? rows[index] : below[index - rows.length](),
        );
      },
    );
  }
}

/// "Not in a notebook" in the tab in front, on a computer (KAP-1008): the
/// notes no notebook holds, by time.
class LooseNotesPage extends StatelessWidget {
  const LooseNotesPage({
    super.key,
    required this.tree,
    required this.notes,
    required this.group,
    required this.noteTile,
  });

  final FolderTree tree;

  /// The notes notebooks may hold, as the notes list's filter narrows them.
  final List<Note> notes;

  /// [notes] under the notes list's headings, by day unless it is set
  /// otherwise.
  final List<NoteGroup> Function(BuildContext context, List<Note> notes) group;

  /// A note's row, giving only its time under a heading that names its day
  /// ([clockOnly]).
  final Widget Function(Note note, {bool clockOnly}) noteTile;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final own = tree.notesIn(notes, null);
    final count = own.length;
    return NotebookPageLayout.column(
      key: const ValueKey('notebook-page'),
      rows: [
        Row(
          children: [
            SizedBox(
              width: 36,
              height: 46,
              child: Center(
                child: KapyIcon(
                  KapyIcons.noteOutlined,
                  size: 24,
                  color: palette.textSecondary,
                ),
              ),
            ),
            const SizedBox(width: AppSpace.s16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Semantics(
                    header: true,
                    child: Text(
                      'Not in a notebook',
                      key: const ValueKey('notebook-page-title'),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: NotebookPageLayout.titleStyle(palette),
                    ),
                  ),
                  const SizedBox(height: AppSpace.s4),
                  Text(
                    count == 1 ? '1 note' : '$count notes',
                    key: const ValueKey('notebook-page-meta'),
                    style: NotebookPageLayout.metaStyle(palette),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpace.s16),
      ],
      notes: group(context, own),
      noteTile: noteTile,
    );
  }
}

/// A notebook open in a tab on a computer (KAP-1008): its path from
/// "Notebooks", its cover, its name, "10 notes · 2 notebooks inside", the
/// notes list's filter and View, Add notes and ⋯; then the notebooks inside
/// as cards, with a New notebook card; then every note inside it at any
/// depth, as one list by time, as 1.36's folder page had it. The count takes
/// in what is listed, so by day it leaves out a note given a later day until
/// its day. Notes dropped on the page are filed in
/// the notebook, and on a card in that card's notebook. Add notes stands at
/// its right until its × puts it away for the page's own Add notes to bring
/// back; where the page is too narrow for both, it opens only when asked,
/// over the page's right edge (KAP-646, KAP-726).
class NotebookPage extends StatelessWidget {
  const NotebookPage({
    super.key,
    required this.tree,
    required this.folderId,
    required this.filed,
    required this.notes,
    required this.filterChip,
    required this.view,
    this.pullFilters,
    required this.group,
    required this.noteTile,
    required this.onOpen,
    required this.onOpenRoot,
    required this.onMenu,
    required this.onNewInside,
    required this.onFile,
    required this.addNotes,
    required this.onAddNotes,
    this.askedToAdd = false,
    this.onAskSeen,
    required this.dateOf,
  });

  final FolderTree tree;
  final String folderId;

  /// The notes notebooks hold, before any filter: whether this one holds
  /// any, and the ones in no notebook, which Add notes offers.
  final List<Note> filed;

  /// The notes a notebook may hold, as the notes list's filter narrows them.
  final List<Note> notes;

  /// What narrows the notes, as the notes list's chip says it; null while
  /// nothing does.
  final Widget? filterChip;

  /// The notes list's View menu.
  final Widget view;
  final Widget? pullFilters;

  /// [notes] under the notes list's headings, with [context] the page's
  /// own, where the notes' tags are known.
  final List<NoteGroup> Function(BuildContext context, List<Note> notes) group;

  /// A note's row, giving only its time under a heading that names its day
  /// ([clockOnly]), and for a note from a notebook further in, that
  /// notebook's name or, where two inside share it, its path from here
  /// ([inside]).
  final Widget Function(Note note, {bool clockOnly, String? inside}) noteTile;

  /// Shows a notebook in this tab, or with [behind] in a new tab behind it.
  final void Function(String folderId, {required bool behind}) onOpen;

  /// Shows "Notebooks", the root page of covers.
  final void Function({required bool behind}) onOpenRoot;

  /// A notebook's one menu: this one's from ⋯, or a card's.
  final NotebookRowMenu onMenu;

  /// The New notebook card: one named in place inside this one.
  final ValueChanged<String> onNewInside;

  /// Files notes in a notebook: this one, or a card's, [adding] when Add
  /// notes does it.
  final void Function(List<String> noteIds, String folderId, {bool adding})
  onFile;

  /// Whether Add notes is open beside the page: what its × and the page's
  /// Add notes set.
  final bool addNotes;
  final ValueChanged<bool> onAddNotes;

  /// Whether Add notes… from a menu asks for Add notes, which a page too
  /// narrow to keep it beside the notes opens over them
  /// ([AskedAddNotes.ask]).
  final bool askedToAdd;
  final VoidCallback? onAskSeen;

  /// When a note in Add notes was last changed, as the notes list says it.
  final String Function(Note note) dateOf;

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
    Widget page(bool adding, ValueChanged<bool> onAdding) => NoteFileDrop(
      tree: tree,
      folderId: folderId,
      deep: true,
      onDrop: (noteIds) => onFile(noteIds, folderId),
      builder: (context, over) => Stack(
        fit: StackFit.expand,
        children: [
          _page(context, folder, adding, onAdding),
          if (over)
            IgnorePointer(
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: DecoratedBox(
                  key: const ValueKey('notebook-page-drop'),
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
    Widget panel(ValueChanged<bool> onAdding) => AddNotesPanel(
      key: const ValueKey('add-notes'),
      folder: folder,
      notes: loose,
      dateOf: dateOf,
      onAdd: (noteIds) => onFile(noteIds, folderId, adding: true),
      onClose: () => onAdding(false),
    );
    return AskedAddNotes(
      key: ValueKey(folderId),
      ask: askedToAdd,
      onAskSeen: onAskSeen,
      builder: (asked, onAsked) => LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth >= _panelWidth + _pageLeast) {
            asked.seenBeside(addNotes);
            if (!addNotes) return page(false, onAddNotes);
            return Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: page(true, onAddNotes)),
                KapyBarAside(
                  width: _panelWidth,
                  child: ToastClearance.beside(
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
                ),
              ],
            );
          }
          final radius = BorderRadius.circular(AppRadii.surface);
          final adding = asked.adding;
          void onAdding(bool shown) {
            onAsked(shown);
            onAddNotes(shown);
          }

          return Stack(
            fit: StackFit.expand,
            children: [
              page(adding, onAdding),
              if (adding)
                Positioned(
                  top: 12,
                  right: 12,
                  bottom: 12,
                  width: math.min(_panelWidth, constraints.maxWidth - 24),
                  child: KapyBarAside(
                    width:
                        math.min(_panelWidth, constraints.maxWidth - 24) + 12,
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
                ),
            ],
          );
        },
      ),
    );
  }

  Widget _page(
    BuildContext context,
    Folder folder,
    bool adding,
    ValueChanged<bool> onAdding,
  ) {
    final palette = context.palette;
    final inside = tree.childrenOf(folderId);
    final everything = group(
      context,
      tree.notesIn(notes, folderId, deep: true),
    );
    final listed = [for (final each in everything) ...each.notes];
    // Empty only while nothing is inside at any depth: a note waiting for a
    // later day is still there, so it is never called empty.
    final empty =
        listed.isEmpty && tree.notesIn(filed, folderId, deep: true).isEmpty;
    final names = _insideNames(folderId);
    final counts = <String, int>{};
    for (final note in listed) {
      for (
        String? at = tree.folderOf(note.id);
        at != null && at != folderId;
        at = tree.byId(at)?.parentId
      ) {
        counts.update(at, (count) => count + 1, ifAbsent: () => 1);
      }
    }
    final count = listed.length;
    final meta = [
      count == 1 ? '1 note' : '$count notes',
      if (inside.isNotEmpty)
        '${inside.length == 1 ? '1 notebook' : '${inside.length} notebooks'} '
            'inside',
    ].join(' · ');
    final list = NotebookPageLayout.column(
      key: const ValueKey('notebook-page'),
      pathFirst: true,
      rows: [
        _Crumbs(
          tree: tree,
          folder: folder,
          onOpen: onOpen,
          onOpenRoot: onOpenRoot,
        ),
        SizedBox(height: EditorMetrics.pathGap),
        LayoutBuilder(
          builder: (context, constraints) => _header(
            context,
            folder,
            meta,
            constraints.maxWidth,
            adding,
            onAdding,
          ),
        ),
        const SizedBox(height: AppSpace.s32),
        Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpace.s8,
            0,
            AppSpace.s8,
            AppSpace.s8,
          ),
          child: Text(
            'Notebooks',
            style: NotebookPageLayout.headingStyle(palette),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpace.s8),
          child: Wrap(
            spacing: AppSpace.s12,
            runSpacing: AppSpace.s12,
            children: [
              for (final each in inside)
                NoteFileDrop(
                  key: ValueKey(('notebook-card-drop', each.id)),
                  tree: tree,
                  folderId: each.id,
                  onDrop: (noteIds) => onFile(noteIds, each.id),
                  builder: (_, over) => _NotebookCard(
                    key: ValueKey('notebook-card-${each.id}'),
                    folder: each,
                    count: counts[each.id] ?? 0,
                    dropping: over,
                    onOpen: ({required behind}) =>
                        onOpen(each.id, behind: behind),
                    onMenu: (context, at) => onMenu(context, each, at),
                  ),
                ),
              _NewNotebookCard(onPressed: () => onNewInside(folderId)),
            ],
          ),
        ),
        const SizedBox(height: AppSpace.s16),
        if (empty)
          Padding(
            key: const ValueKey('notebook-page-empty'),
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpace.s8,
              vertical: AppSpace.s32,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Nothing here yet',
                  style: handTitle(
                    size: 22,
                    line: 28,
                    color: palette.textSecondary,
                  ),
                ),
                const SizedBox(height: AppSpace.s4),
                Text(
                  'Drag notes onto ${folder.name} in the sidebar, or press + '
                  'to write one here.',
                  style: TextRole.body.inColor(
                    palette.textTertiary,
                    touch: false,
                  ),
                ),
              ],
            ),
          ),
      ],
      notes: empty ? const [] : everything,
      noteTile: (note, {clockOnly = false}) => noteTile(
        note,
        clockOnly: clockOnly,
        inside: switch (tree.folderOf(note.id)) {
          final at? when at != folderId => names[at],
          _ => null,
        },
      ),
    );
    final controls = pullFilters;
    if (controls == null) return list;
    return PhoneNoteFilters(
      titleButton: false,
      selection: filterChip,
      builder: (filters) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          filters.reveal(controls),
          Expanded(child: list),
        ],
      ),
    );
  }

  /// What a row says of each notebook inside [folderId], at any depth: its
  /// name, or its path from here where another inside, or this one, has the
  /// same name.
  Map<String, String> _insideNames(String folderId) {
    final inside = <Folder>[];
    void add(Folder folder) {
      inside.add(folder);
      tree.childrenOf(folder.id).forEach(add);
    }

    tree.childrenOf(folderId).forEach(add);
    String key(Folder folder) => folder.name.trim().toLowerCase();
    final named = <String, int>{key(tree.byId(folderId)!): 1};
    for (final folder in inside) {
      named.update(key(folder), (count) => count + 1, ifAbsent: () => 1);
    }
    return {
      for (final folder in inside)
        folder.id: named[key(folder)] == 1
            ? folder.name
            : tree
                  .pathOf(folder.id)
                  .skipWhile((each) => each.id != folderId)
                  .skip(1)
                  .map((each) => each.name)
                  .join(' › '),
    };
  }

  /// The cover and the gap after it, the View icon, which keeps its width
  /// however narrow the page is, and ⋯ with the gap before it.
  static const double _leadWidth = 36 + AppSpace.s16;
  static const double _viewWidth = 28;
  static const double _moreWidth = AppSpace.s4 + 28;

  /// The most of the title's line the filter's chip and the View icon take.
  static const double _controlsWidth = 240;

  /// The notebook's title line. The name keeps the room it needs on one
  /// line: Add notes is an icon with its label in a tooltip where the name
  /// and the labelled button would not both fit, and a name longer still
  /// takes a second line, then ends in an ellipsis. What is left of the line
  /// goes to the filter's chip, which gives way first.
  Widget _header(
    BuildContext context,
    Folder folder,
    String meta,
    double width,
    bool adding,
    ValueChanged<bool> onAdding,
  ) {
    final palette = context.palette;
    final style = NotebookPageLayout.titleStyle(palette);
    final name = TextPainter(
      text: TextSpan(text: folder.name, style: style),
      textScaler: MediaQuery.textScalerOf(context),
      textDirection: Directionality.of(context),
      maxLines: 1,
    )..layout();
    final nameWidth = name.width.ceilToDouble();
    name.dispose();
    final full = TonalButton.widthOf(context, 'Add notes');
    final filterChip = pullFilters == null ? this.filterChip : null;
    final controlsLeast =
        _viewWidth +
        (filterChip == null ? 0 : AppSpace.s8 + NotesFilterChip.least);
    final labelled =
        _leadWidth +
            nameWidth +
            AppSpace.s12 +
            controlsLeast +
            (adding ? 0 : AppSpace.s8 + full) +
            _moreWidth <=
        width;
    final addWidth = labelled ? full : AppControlMetrics.tonalButtonHeight;
    final controlsWidth =
        (width -
                _leadWidth -
                nameWidth -
                AppSpace.s12 -
                (adding ? 0 : AppSpace.s8 + addWidth) -
                _moreWidth)
            .clamp(controlsLeast, _controlsWidth);
    return Row(
      children: [
        NotebookMark(look: lookOf(folder), width: 36),
        const SizedBox(width: AppSpace.s16),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Semantics(
                header: true,
                child: Text(
                  folder.name,
                  key: const ValueKey('notebook-page-title'),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: style,
                ),
              ),
              const SizedBox(height: AppSpace.s4),
              Text(
                meta,
                key: const ValueKey('notebook-page-meta'),
                style: NotebookPageLayout.metaStyle(palette),
              ),
            ],
          ),
        ),
        const SizedBox(width: AppSpace.s12),
        ConstrainedBox(
          constraints: BoxConstraints(maxWidth: controlsWidth),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: AppSpace.s8,
            children: [
              if (filterChip case final chip?) Flexible(child: chip),
              view,
            ],
          ),
        ),
        if (!adding) ...[
          const SizedBox(width: AppSpace.s8),
          TonalButton(
            key: const ValueKey('notebook-page-add-notes'),
            icon: KapyIcons.noteAddRounded,
            label: labelled ? 'Add notes' : null,
            tooltip: labelled ? null : 'Add notes',
            onPressed: () => onAdding(true),
          ),
        ],
        const SizedBox(width: AppSpace.s4),
        Builder(
          builder: (button) => CompactIconButton(
            key: const ValueKey('notebook-page-more'),
            tooltip: 'Notebook actions',
            semanticLabel: 'Notebook actions',
            extent: 28,
            radius: AppRadii.control,
            foregroundColor: palette.textSecondary,
            onPressed: () {
              final box = button.findRenderObject()! as RenderBox;
              onMenu(
                button,
                folder,
                box.localToGlobal(Offset(0, box.size.height + 4)),
              );
            },
            icon: const KapyIcon(KapyIcons.moreHorizontalRounded, size: 16),
          ),
        ),
      ],
    );
  }
}

/// The way to a notebook: "Notebooks", then each notebook above it, each a
/// link, ⌘-click opening it behind.
class _Crumbs extends StatelessWidget {
  const _Crumbs({
    required this.tree,
    required this.folder,
    required this.onOpen,
    required this.onOpenRoot,
  });

  final FolderTree tree;
  final Folder folder;
  final void Function(String folderId, {required bool behind}) onOpen;
  final void Function({required bool behind}) onOpenRoot;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final above = [
      for (final each in tree.pathOf(folder.id))
        if (each.id != folder.id) each,
    ];
    Widget arrow() => KapyIcon(
      KapyIcons.chevronRightRounded,
      size: 14,
      color: palette.textTertiary,
    );
    return Wrap(
      key: const ValueKey('notebook-page-path'),
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: AppSpace.s4,
      children: [
        _Crumb(
          key: const ValueKey('notebook-crumb-root'),
          label: 'Notebooks',
          onOpen: onOpenRoot,
        ),
        for (final each in above) ...[
          arrow(),
          _Crumb(
            key: ValueKey('notebook-crumb-${each.id}'),
            label: each.name,
            onOpen: ({required behind}) => onOpen(each.id, behind: behind),
          ),
        ],
      ],
    );
  }
}

class _Crumb extends StatefulWidget {
  const _Crumb({super.key, required this.label, required this.onOpen});

  final String label;
  final void Function({required bool behind}) onOpen;

  @override
  State<_Crumb> createState() => _CrumbState();
}

class _CrumbState extends State<_Crumb> {
  bool _hovering = false;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Semantics(
      link: true,
      label: widget.label,
      excludeSemantics: true,
      onTap: () => widget.onOpen(behind: false),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovering = true),
        onExit: (_) => setState(() => _hovering = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => widget.onOpen(behind: clickOpensTabBehind()),
          onTertiaryTapUp: (_) => widget.onOpen(behind: true),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 2),
            decoration: BoxDecoration(
              color: _hovering ? palette.desk.hover : null,
              borderRadius: BorderRadius.circular(AppRadii.mini),
            ),
            child: Text(
              widget.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextRole.secondary.inColor(
                _hovering ? palette.textPrimary : palette.textSecondary,
                touch: false,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Where a card or a cover is clicked: in this tab, or behind with ⌘ or the
/// middle button; a right click asks for its menu.
class _OpenArea extends StatelessWidget {
  const _OpenArea({
    required this.label,
    required this.onOpen,
    required this.onMenu,
    required this.child,
  });

  final String label;
  final void Function({required bool behind}) onOpen;
  final void Function(BuildContext context, Offset at)? onMenu;
  final Widget child;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: label,
    excludeSemantics: true,
    onTap: () => onOpen(behind: false),
    child: MouseRegion(
      cursor: SystemMouseCursors.click,
      child: Listener(
        onPointerDown: (event) {
          if (event.buttons == kSecondaryButton) {
            onMenu?.call(context, event.position);
          }
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => onOpen(behind: clickOpensTabBehind()),
          onTertiaryTapUp: (_) => onOpen(behind: true),
          // A finger's hold is its right click.
          onLongPressStart: onMenu == null
              ? null
              : (details) {
                  Haptics.held();
                  onMenu!(context, details.globalPosition);
                },
          child: child,
        ),
      ),
    ),
  );
}

/// A notebook inside the one open, as a 200 by 48 card: its cover, its name
/// and its count.
class _NotebookCard extends StatefulWidget {
  const _NotebookCard({
    super.key,
    required this.folder,
    required this.count,
    required this.dropping,
    required this.onOpen,
    required this.onMenu,
  });

  final Folder folder;
  final int count;
  final bool dropping;
  final void Function({required bool behind}) onOpen;
  final void Function(BuildContext context, Offset at) onMenu;

  static const double width = 200;
  static const double height = 48;

  @override
  State<_NotebookCard> createState() => _NotebookCardState();
}

class _NotebookCardState extends State<_NotebookCard> {
  bool _hovering = false;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final count = widget.count;
    final folder = widget.folder;
    return MouseRegion(
      onEnter: (_) => setState(() => _hovering = true),
      onExit: (_) => setState(() => _hovering = false),
      child: _OpenArea(
        label: '${folder.name}, ${count == 1 ? '1 note' : '$count notes'}',
        onOpen: widget.onOpen,
        onMenu: widget.onMenu,
        child: Container(
          width: _NotebookCard.width,
          height: AppControlMetrics.scaleBar(context, _NotebookCard.height),
          padding: const EdgeInsets.symmetric(horizontal: AppSpace.s12),
          decoration: BoxDecoration(
            color: widget.dropping
                ? Theme.of(context).colorScheme.primaryContainer
                : _hovering
                ? palette.desk.hover
                : palette.desk.side,
            border: widget.dropping ? Border.all(color: palette.accent) : null,
            borderRadius: BorderRadius.circular(AppRadii.card),
          ),
          child: Row(
            children: [
              NotebookMark(look: lookOf(folder), width: 24),
              const SizedBox(width: AppSpace.s12),
              Expanded(
                child: Text(
                  folder.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: chromeStyle(
                    size: AppTypeScale.row,
                    line: 18,
                    weight: AppWeight.medium,
                    color: palette.textPrimary,
                  ),
                ),
              ),
              const SizedBox(width: AppSpace.s8),
              Text('$count', style: NotebookPageLayout.metaStyle(palette)),
            ],
          ),
        ),
      ),
    );
  }
}

/// The last card: a notebook named in place inside the one open.
class _NewNotebookCard extends StatelessWidget {
  const _NewNotebookCard({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return _OpenArea(
      label: 'New notebook',
      onOpen: ({required behind}) => onPressed(),
      onMenu: null,
      child: Container(
        key: const ValueKey('notebook-card-new'),
        constraints: BoxConstraints(
          minWidth: _NotebookCard.width,
          minHeight: AppControlMetrics.scaleBar(context, _NotebookCard.height),
        ),
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpace.s12,
          vertical: AppSpace.s4,
        ),
        decoration: BoxDecoration(
          border: Border.all(color: palette.desk.line),
          borderRadius: BorderRadius.circular(AppRadii.card),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 24,
              child: KapyIcon(
                KapyIcons.addRounded,
                size: 16,
                color: palette.textSecondary,
              ),
            ),
            const SizedBox(width: AppSpace.s12),
            Flexible(
              child: Text(
                'New notebook',
                style: chromeStyle(
                  size: AppTypeScale.row,
                  line: 18,
                  weight: AppWeight.regular,
                  color: palette.textSecondary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A cover's name and its count. The name takes the cover's full width, so
/// the first line fills before it breaks. The count stays beside the name
/// only when the name fits on one line next to it; otherwise it sits on the
/// last line, which is the only line it shortens. The full name is in a
/// tooltip whenever either line is cut: two lines at the cover's width, or
/// the last line shortened by the count.
class _CoverCaption extends StatelessWidget {
  const _CoverCaption({
    required this.name,
    required this.count,
    required this.nameStyle,
    required this.countStyle,
  });

  final String name;
  final String count;
  final TextStyle nameStyle;
  final TextStyle countStyle;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final width = box.maxWidth;
        final scaler = MediaQuery.textScalerOf(context);
        final cut =
            _coverNameCut(name, nameStyle, width, scaler) ||
            _coverLastLineCut(
              name,
              nameStyle,
              count,
              countStyle,
              width,
              scaler,
            );
        final caption =
            _coverNameFitsBeside(
              name,
              nameStyle,
              count,
              countStyle,
              width,
              scaler,
            )
            ? Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: _coverLine(name, nameStyle)),
                  const SizedBox(width: AppSpace.s8),
                  Text(count, style: countStyle),
                ],
              )
            : _coverSplit(name, nameStyle, count, countStyle, width, scaler);
        if (!cut) return caption;
        return Tooltip(message: name, child: caption);
      },
    );
  }
}

Widget _coverLine(String text, TextStyle style, {bool cut = false}) => Text(
  text,
  maxLines: 1,
  overflow: cut ? TextOverflow.ellipsis : TextOverflow.clip,
  style: style,
);

/// The name on two lines at the cover's width, the count on the last.
Widget _coverSplit(
  String name,
  TextStyle nameStyle,
  String count,
  TextStyle countStyle,
  double width,
  TextScaler scaler,
) {
  final end = _coverFirstLineEnd(name, nameStyle, width, scaler);
  final first = name.substring(0, end).trimRight();
  final rest = name.substring(end).trimLeft();
  return Column(
    key: const ValueKey('notebook-cover-caption'),
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _coverLine(first, nameStyle),
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: _coverLine(rest, nameStyle, cut: true)),
          const SizedBox(width: AppSpace.s8),
          Text(count, style: countStyle),
        ],
      ),
    ],
  );
}

bool _coverNameFitsBeside(
  String name,
  TextStyle nameStyle,
  String count,
  TextStyle countStyle,
  double width,
  TextScaler scaler,
) {
  if (width <= 0 || !width.isFinite) return true;
  return _coverTextWidth(name, nameStyle, scaler) +
          AppSpace.s8 +
          _coverTextWidth(count, countStyle, scaler) <=
      width + 0.5;
}

double _coverTextWidth(String text, TextStyle style, TextScaler scaler) {
  final painter = TextPainter(
    text: TextSpan(text: text, style: style),
    textDirection: TextDirection.ltr,
    textScaler: scaler,
    maxLines: 1,
  )..layout();
  final width = painter.width;
  painter.dispose();
  return width;
}

/// Where the first line ends when the name is laid out at [width], the
/// cover's own, not the width left beside the count.
int _coverFirstLineEnd(
  String name,
  TextStyle style,
  double width,
  TextScaler scaler,
) {
  if (name.isEmpty || width <= 0 || !width.isFinite) return name.length;
  final painter = TextPainter(
    text: TextSpan(text: name, style: style),
    textDirection: TextDirection.ltr,
    textScaler: scaler,
    maxLines: 2,
  )..layout(maxWidth: width);
  final end = painter.getLineBoundary(const TextPosition(offset: 0)).end;
  painter.dispose();
  return end.clamp(0, name.length);
}

bool _coverNameCut(
  String name,
  TextStyle style,
  double maxWidth,
  TextScaler scaler,
) {
  if (maxWidth <= 0 || !maxWidth.isFinite) return false;
  final painter = TextPainter(
    text: TextSpan(text: name, style: style),
    textDirection: TextDirection.ltr,
    textScaler: scaler,
    maxLines: 2,
  )..layout(maxWidth: maxWidth);
  final cut = painter.didExceedMaxLines;
  painter.dispose();
  return cut;
}

/// Whether the last line, shortened by the count, still cuts the name.
/// A name that fits on one line beside the count has no shortened line.
bool _coverLastLineCut(
  String name,
  TextStyle nameStyle,
  String count,
  TextStyle countStyle,
  double width,
  TextScaler scaler,
) {
  if (_coverNameFitsBeside(name, nameStyle, count, countStyle, width, scaler)) {
    return false;
  }
  final end = _coverFirstLineEnd(name, nameStyle, width, scaler);
  final first = name.substring(0, end).trimRight();
  final rest = name.substring(end).trimLeft();
  final lineWidth =
      width - AppSpace.s8 - _coverTextWidth(count, countStyle, scaler);
  return _coverLineCut(first, nameStyle, width, scaler) ||
      _coverLineCut(rest, nameStyle, lineWidth, scaler);
}

bool _coverLineCut(
  String text,
  TextStyle style,
  double maxWidth,
  TextScaler scaler,
) {
  if (text.isEmpty || maxWidth <= 0 || !maxWidth.isFinite) return false;
  final painter = TextPainter(
    text: TextSpan(text: text, style: style),
    textDirection: TextDirection.ltr,
    textScaler: scaler,
    maxLines: 1,
  )..layout(maxWidth: maxWidth);
  final cut = painter.didExceedMaxLines;
  painter.dispose();
  return cut;
}

/// "Notebooks" in a tab on a computer (KAP-1008): the top notebooks as a
/// grid of covers, each with its name and its count, then a New notebook
/// tile; as the phone's grid view, while the sidebar stays the list.
class NotebooksRootPage extends StatelessWidget {
  const NotebooksRootPage({
    super.key,
    required this.tree,
    required this.notes,
    required this.onOpen,
    required this.onMenu,
    required this.onNewTop,
    required this.onFile,
  });

  final FolderTree tree;

  /// The notes notebooks may hold, which the counts count.
  final List<Note> notes;
  final void Function(String folderId, {required bool behind}) onOpen;
  final NotebookRowMenu onMenu;
  final VoidCallback onNewTop;
  final void Function(List<String> noteIds, String folderId) onFile;

  static const double cover = 120;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final counts = notebookCounts(tree, notes);
    final total = tree.folders.length;
    final held = notes.where((note) => !note.isDrawing).length - counts.loose;
    final nameStyle = chromeStyle(
      size: AppTypeScale.row,
      line: 18,
      weight: AppWeight.medium,
      color: palette.textPrimary,
    );
    return NotebookPageLayout.column(
      key: const ValueKey('notebooks-page'),
      rows: [
        Semantics(
          header: true,
          child: Text(
            'Notebooks',
            key: const ValueKey('notebook-page-title'),
            style: NotebookPageLayout.titleStyle(palette),
          ),
        ),
        const SizedBox(height: AppSpace.s4),
        Text(
          '${total == 1 ? '1 notebook' : '$total notebooks'} · '
          '${held == 1 ? '1 note' : '$held notes'}',
          key: const ValueKey('notebook-page-meta'),
          style: NotebookPageLayout.metaStyle(palette),
        ),
        const SizedBox(height: AppSpace.s32),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpace.s8),
          child: Wrap(
            spacing: AppSpace.s24,
            runSpacing: AppSpace.s24,
            children: [
              for (final each in tree.childrenOf(null))
                NoteFileDrop(
                  key: ValueKey(('notebook-cover-drop', each.id)),
                  tree: tree,
                  folderId: each.id,
                  onDrop: (noteIds) => onFile(noteIds, each.id),
                  builder: (_, over) {
                    final count = counts.deep[each.id] ?? 0;
                    return SizedBox(
                      key: ValueKey('notebook-cover-${each.id}'),
                      width: cover,
                      child: _OpenArea(
                        label:
                            '${each.name}, '
                            '${count == 1 ? '1 note' : '$count notes'}',
                        onOpen: ({required behind}) =>
                            onOpen(each.id, behind: behind),
                        onMenu: (context, at) => onMenu(context, each, at),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            DecoratedBox(
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(
                                  AppRadii.card,
                                ),
                                boxShadow: [
                                  if (over)
                                    BoxShadow(
                                      color: palette.accent,
                                      spreadRadius: 2,
                                    ),
                                ],
                              ),
                              child: NotebookMark(
                                look: lookOf(each),
                                width: cover,
                                height: cover,
                              ),
                            ),
                            const SizedBox(height: AppSpace.s8),
                            _CoverCaption(
                              name: each.name,
                              count: '$count',
                              nameStyle: nameStyle,
                              countStyle: NotebookPageLayout.metaStyle(palette),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              SizedBox(
                width: cover,
                child: _OpenArea(
                  label: 'New notebook',
                  onOpen: ({required behind}) => onNewTop(),
                  onMenu: null,
                  child: Column(
                    key: const ValueKey('notebook-cover-new'),
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Container(
                        height: cover,
                        decoration: BoxDecoration(
                          border: Border.all(color: palette.desk.line),
                          borderRadius: BorderRadius.circular(AppRadii.card),
                        ),
                        child: Center(
                          child: KapyIcon(
                            KapyIcons.addRounded,
                            size: 18,
                            color: palette.textSecondary,
                          ),
                        ),
                      ),
                      const SizedBox(height: AppSpace.s8),
                      Text(
                        'New notebook',
                        style: chromeStyle(
                          size: AppTypeScale.row,
                          line: 18,
                          weight: AppWeight.regular,
                          color: palette.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
