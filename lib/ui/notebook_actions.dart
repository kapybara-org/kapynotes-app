import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/platform.dart';
import '../core/theme.dart';
import '../core/toast.dart';
import '../data/folders.dart';
import '../data/note.dart';
import 'context_menu.dart';
import 'editor/editor_context_menu.dart' show kapyTextFieldMenu;
import 'folders_ui.dart' show folderRefusalText;
import 'notebook_cover.dart';
import 'notebooks_sidebar.dart' show SidebarNaming;
import 'tag_ui.dart' show TagPopover;
import 'tonal_button.dart';
import 'touch_sheet.dart';

/// A notebook's actions on a phone, as a hold on it in the sidebar or its
/// page's ··· offers them (KAP-1004). Only a hold opens it, as its page is
/// already open; Unpin takes Pin's place once it is pinned.
List<List<KapyMenuAction>> notebookActions({
  required bool hold,
  required bool pinned,
}) => [
  [
    if (hold)
      const KapyMenuAction(
        value: 'open',
        label: 'Open',
        icon: KapyIcons.folderOutlined,
      ),
    const KapyMenuAction(
      value: 'inside',
      label: 'New notebook inside',
      icon: KapyIcons.folderAddOutlined,
    ),
    const KapyMenuAction(
      value: 'rename',
      label: 'Rename',
      icon: KapyIcons.editOutlined,
    ),
    const KapyMenuAction(
      value: 'cover',
      label: 'Change cover',
      icon: KapyIcons.paintBoardOutlined,
    ),
    const KapyMenuAction(
      value: 'move',
      label: 'Move to…',
      icon: KapyIcons.folderMoveOutlined,
    ),
    KapyMenuAction(
      value: 'pin',
      label: pinned ? 'Unpin' : 'Pin',
      icon: pinned ? KapyIcons.pinOffOutlined : KapyIcons.pinOutlined,
    ),
    const KapyMenuAction(
      value: 'add',
      label: 'Add notes',
      icon: KapyIcons.noteAddRounded,
    ),
  ],
  [
    const KapyMenuAction(
      value: 'delete',
      label: 'Delete…',
      icon: KapyIcons.deleteOutlined,
      destructive: true,
    ),
  ],
];

/// [folder]'s actions at [at], and the one picked.
Future<String?> showNotebookMenu(
  BuildContext context,
  Offset at,
  Folder folder, {
  required bool hold,
}) => showKapyContextMenu<String>(
  context: context,
  globalPosition: at,
  minWidth: 240,
  items: kapyMenuItems(
    (heading: null, groups: notebookActions(hold: hold, pinned: folder.pinned)),
    key: (value) => 'notebook-$value-${folder.id}',
    height: 44,
  ),
);

/// A notebook's one menu on a computer or a tablet (KAP-1008): on its row's
/// ⋯, a right click or a finger's hold on its row, card or pin, the menu
/// key, and its page's ⋯. Keys are named only where there is a pointer.
/// [inside] is false at the deepest level, where nothing more can go inside.
List<List<KapyMenuAction>> desktopNotebookActions({
  required bool pinned,
  required bool inside,
}) => [
  [
    const KapyMenuAction(
      value: 'open',
      label: 'Open',
      icon: KapyIcons.folderOutlined,
    ),
    KapyMenuAction(
      value: 'tab',
      label: 'Open in new tab',
      icon: KapyIcons.openExternalRounded,
      hint: AppPlatform.hasPointer
          ? AppPlatform.isMacOS
                ? '⌘↵'
                : 'Ctrl+Enter'
          : null,
    ),
  ],
  [
    if (inside)
      const KapyMenuAction(
        value: 'inside',
        label: 'New notebook inside',
        icon: KapyIcons.notebookAdd,
      ),
    KapyMenuAction(
      value: 'rename',
      label: 'Rename',
      icon: KapyIcons.editOutlined,
      hint: AppPlatform.hasPointer ? 'F2' : null,
    ),
    const KapyMenuAction(
      value: 'cover',
      label: 'Change cover…',
      icon: KapyIcons.paintBoardOutlined,
      submenu: true,
    ),
    const KapyMenuAction(
      value: 'move',
      label: 'Move to…',
      icon: KapyIcons.folderMoveOutlined,
      submenu: true,
    ),
  ],
  [
    KapyMenuAction(
      value: 'pin',
      label: pinned ? 'Unpin' : 'Pin',
      icon: pinned ? KapyIcons.pinOffOutlined : KapyIcons.pinOutlined,
    ),
    const KapyMenuAction(
      value: 'add',
      label: 'Add notes…',
      icon: KapyIcons.noteAddRounded,
    ),
  ],
  [
    const KapyMenuAction(
      value: 'delete',
      label: 'Delete',
      icon: KapyIcons.deleteOutlined,
      destructive: true,
    ),
  ],
];

/// [desktopNotebookActions] for [folder] at [at], and the one picked.
/// [onSubmenu] runs Move to… beside the open menu, which stays open under
/// it till esc comes back to it (KAP-727).
Future<String?> showDesktopNotebookMenu(
  BuildContext context,
  Offset at,
  Folder folder, {
  required Future<bool> Function(String action, MenuSpot beside) onSubmenu,
}) {
  final groups = desktopNotebookActions(
    pinned: folder.pinned,
    inside: folder.depth < folderDepthMax,
  );
  // Change cover…'s Kapy drawings, ready before it opens.
  unawaited(NotebookCover.ready(context));
  return showKapyContextMenu<String>(
    context: context,
    globalPosition: at,
    minWidth: 240,
    submenus: submenusOf(groups.expand((group) => group)),
    onSubmenu: onSubmenu,
    items: kapyMenuItems((
      heading: null,
      groups: groups,
    ), key: (value) => 'notebook-$value-${folder.id}'),
  );
}

/// Saves [name] for [naming]: a new notebook, with [look], or a new name.
/// An empty one makes nothing and keeps an old name, and one already used
/// beside it says so.
void saveNotebookName(
  BuildContext context,
  FolderStore store,
  SidebarNaming naming,
  String name, {
  NotebookLook? look,
}) {
  name = name.trim();
  if (name.isEmpty) return;
  final refusal = naming.creating
      ? store.checkCreate(name, parentId: naming.parentId)
      : store.checkRename(naming.folderId!, name);
  if (refusal == FolderRefusal.nameTaken) {
    return Toast.show(context, 'There’s already a $name here');
  }
  if (refusal != null) {
    return Toast.show(context, folderRefusalText(refusal), isError: true);
  }
  if (naming.creating) {
    final made = store.create(name, parentId: naming.parentId);
    if (made != null) store.setLook(made.id, look ?? nextLook(store.tree));
  } else {
    store.rename(naming.folderId!, name);
  }
}

/// A notebook's name being written where it shows, focused at once:
/// Return or a tap elsewhere gives [onDone] what it says, once.
class NotebookNameField extends StatefulWidget {
  const NotebookNameField({
    super.key,
    required this.initial,
    required this.style,
    required this.onDone,
    this.hintColor,
  });

  final String initial;
  final TextStyle style;
  final Color? hintColor;
  final ValueChanged<String> onDone;

  @override
  State<NotebookNameField> createState() => _NotebookNameFieldState();
}

class _NotebookNameFieldState extends State<NotebookNameField> {
  late final _name = TextEditingController(text: widget.initial)
    ..selection = TextSelection(
      baseOffset: 0,
      extentOffset: widget.initial.length,
    );
  final _focus = FocusNode();
  bool _done = false;

  @override
  void initState() {
    super.initState();
    _focus.addListener(() {
      if (!_focus.hasFocus) _finish();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focus.requestFocus();
    });
  }

  @override
  void dispose() {
    // Left without Return, as when its page goes: what it says still counts.
    if (!_done) {
      _done = true;
      final text = _name.text;
      final onDone = widget.onDone;
      WidgetsBinding.instance.addPostFrameCallback((_) => onDone(text));
    }
    _name.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _finish() {
    if (_done) return;
    _done = true;
    widget.onDone(_name.text);
  }

  @override
  Widget build(BuildContext context) => TextField(
    key: const ValueKey('page-name-field'),
    contextMenuBuilder: kapyTextFieldMenu,
    controller: _name,
    focusNode: _focus,
    maxLength: folderNameMax,
    maxLines: 1,
    textInputAction: TextInputAction.done,
    onSubmitted: (_) => _focus.unfocus(),
    onTapOutside: (_) => _focus.unfocus(),
    style: widget.style,
    cursorColor: const Color(0xFFBD5A22),
    decoration: InputDecoration.collapsed(
      hintText: 'Name',
      hintStyle: widget.style.copyWith(
        color: widget.hintColor ?? context.palette.textQuiet,
      ),
    ).copyWith(counterText: ''),
  );
}

/// A new notebook's card among a notebook's own, named in place.
class NotebookNamingCard extends StatelessWidget {
  const NotebookNamingCard({
    super.key,
    required this.look,
    required this.onDone,
  });

  final NotebookLook look;
  final ValueChanged<String> onDone;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      key: const ValueKey('page-naming'),
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
      decoration: BoxDecoration(
        color: palette.cardBackground,
        borderRadius: BorderRadius.circular(AppRadii.card),
        border: Border.all(color: palette.textPrimary, width: 1.5),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          NotebookCover(look: look, width: 30, small: true),
          const SizedBox(width: 12),
          Expanded(
            child: NotebookNameField(
              initial: '',
              onDone: onDone,
              style: chromeStyle(
                size: 16,
                line: 20,
                weight: AppWeight.medium,
                color: palette.textPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// How many pins Home's Pinned shows on a phone, notebooks first.
const int phonePinsShown = 5;

/// Pins [folder] to Notes, or unpins it, and says so. [pinsBefore] counts
/// the pins there were, notes and notebooks, so a pin past the ones Home
/// shows says where it went.
void togglePinnedNotebook(
  BuildContext context,
  FolderStore store,
  Folder folder, {
  required int pinsBefore,
}) {
  if (folder.pinned) {
    store.setPinned(folder.id, pinned: false);
    return Toast.show(context, 'Unpinned');
  }
  store.setPinned(folder.id, pinned: true);
  Toast.show(
    context,
    pinsBefore + 1 > phonePinsShown
        ? 'Pinned. Notes shows your first five pins.'
        : 'Pinned to Notes',
  );
}

/// What deleting [folder] does to what is in it, as its question says: its
/// notes and notebooks move up to the notebook it sits in, or its notes to
/// Notes and its notebooks to the top. [notes] are the ones notebooks hold.
String deleteNotebookWords(FolderTree tree, List<Note> notes, Folder folder) {
  final held = tree.notesIn(notes, folder.id).length;
  final inside = tree.childrenOf(folder.id);
  final count = inside.length;
  final nn = held == 1 ? '1 note' : '$held notes';
  final bn = count == 1 ? '1 notebook' : '$count notebooks';
  if (held == 0 && count == 0) return 'It’s empty.';
  if (tree.byId(folder.parentId ?? '') case final parent?) {
    final up = parent.name;
    if (held > 0 && count > 0) {
      return 'Its $nn and $bn move to $up, with '
          '${count == 1 ? 'the notebook’s' : 'their'} notes.';
    }
    if (held > 0) {
      return held == 1 ? 'Its note moves to $up.' : 'Its $nn move to $up.';
    }
    return count == 1
        ? '${inside.single.name} moves to $up, with its notes.'
        : 'Its $bn move to $up, with their notes.';
  }
  return [
    if (held > 0)
      held == 1 ? 'Its note moves to Notes.' : 'Its $nn move to Notes.',
    if (count > 0)
      count == 1
          ? '${inside.single.name} stays, with its notes, under Notebooks.'
          : 'Its $bn stay, with their notes, under Notebooks.',
  ].join(' ');
}

/// The toast once [folder] is deleted without a question, short enough for
/// its two lines: where what was in it is now.
String deletedNotebookWords(FolderTree tree, List<Note> notes, Folder folder) {
  final held = tree.notesIn(notes, folder.id).length;
  final count = tree.childrenOf(folder.id).length;
  final deleted = 'Deleted “${folder.name}”';
  if (held == 0 && count == 0) return deleted;
  final what = switch ((held, count)) {
    (1, 0) => 'Its note is',
    (_, 0) => 'Its $held notes are',
    (0, 1) => 'Its notebook is',
    (0, _) => 'Its $count notebooks are',
    _ => 'Its notes and notebooks are',
  };
  if (tree.byId(folder.parentId ?? '') case final parent?) {
    return '$deleted. $what in ${parent.name}.';
  }
  if (held > 0 && count > 0) {
    return '$deleted. Its notes are in Notes, its notebooks in Notebooks.';
  }
  return '$deleted. $what in ${held > 0 ? 'Notes' : 'Notebooks'}.';
}

/// Deletes [folder] and offers Undo, which puts it back with everything
/// that was in it. On a computer
/// only Kapy AI's step [ask]s first, and the toast says where its notes
/// went; elsewhere it always asks. [onDeleted] runs once it is gone.
Future<void> deleteNotebook(
  BuildContext context,
  FolderStore store,
  List<Note> notes,
  Folder folder, {
  VoidCallback? onDeleted,
  bool ask = false,
}) async {
  final words = deleteNotebookWords(store.tree, notes, folder);
  final deleted = deletedNotebookWords(store.tree, notes, folder);
  void delete({required bool asked}) {
    store.delete(folder.id);
    onDeleted?.call();
    Toast.show(
      context,
      asked ? 'Deleted “${folder.name}”' : deleted,
      action: 'Undo',
      onAction: () => store.restore(folder.id),
    );
  }

  if (!ask && AppPlatform.isDesktop) return delete(asked: false);
  await showDialog<void>(
    context: context,
    builder: (dialog) => AlertDialog(
      key: const ValueKey('notebook-delete'),
      title: Text('Delete “${folder.name}”?'),
      content: Text(words),
      actions: [
        QuietTextButton(
          onPressed: () => Navigator.of(dialog).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const ValueKey('notebook-delete-confirm'),
          style: KapyTheme.destructiveButton(dialog),
          onPressed: () {
            Navigator.of(dialog).pop();
            delete(asked: true);
          },
          child: const Text('Delete'),
        ),
      ],
    ),
  );
}

/// The sheet's frame: the grabber, [title] with [end] across from it, then
/// [children].
class _NotebookSheet extends StatelessWidget {
  const _NotebookSheet({
    required this.title,
    required this.end,
    required this.children,
  });

  final String title;
  final Widget end;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final media = MediaQuery.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: palette.surfaceBackground,
        borderRadius: inTouchCard(context)
            ? null
            : const BorderRadius.vertical(top: Radius.circular(20)),
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: media.size.height * 0.88),
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!inTouchCard(context))
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Center(
                    child: Container(
                      width: 36,
                      height: 5,
                      decoration: BoxDecoration(
                        color: palette.controlBorder,
                        borderRadius: BorderRadius.circular(3),
                      ),
                    ),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 8, 4),
                child: Row(
                  children: [
                    Expanded(
                      child: Semantics(
                        header: true,
                        child: Text(
                          title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: chromeStyle(
                            size: 20,
                            line: 25,
                            weight: AppWeight.semibold,
                            color: palette.textPrimary,
                          ),
                        ),
                      ),
                    ),
                    end,
                  ],
                ),
              ),
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.only(bottom: 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: children,
                  ),
                ),
              ),
              // A toast still showing waits under its last row, rather
              // than over its choices.
              const ToastClearance.room(),
            ],
          ),
        ),
      ),
    );
  }
}

class _SheetButton extends StatelessWidget {
  const _SheetButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.strong = false,
  });

  final String label;
  final VoidCallback onPressed;
  final bool strong;

  @override
  Widget build(BuildContext context) => TextButton(
    onPressed: onPressed,
    style: TextButton.styleFrom(minimumSize: const Size(44, 44)),
    child: Text(
      label,
      style: chromeStyle(
        size: 16,
        line: 21,
        weight: strong ? AppWeight.medium : AppWeight.regular,
        color: strong
            ? context.palette.textPrimary
            : context.palette.textSecondary,
      ),
    ),
  );
}

/// The ring round the chosen colour or picture.
Color _ring(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark
    ? const Color(0xFFF08A45)
    : const Color(0xFFBD5A22);

const Map<String, String> _colourNames = {
  'slate': 'Slate',
  'sage': 'Sage',
  'wheat': 'Wheat',
  'peach': 'Peach',
  'lilac': 'Lilac',
  'stone': 'Stone',
  'sea': 'Sea',
  'rose': 'Rose',
  'navy': 'Navy',
  'moss': 'Moss',
};

const Map<String, String> _pictureNames = {
  'dots': 'Dots',
  'grid': 'Grid',
  'stripes': 'Stripes',
  'waves': 'Waves',
  'peek': 'Kapy peeking',
  'sleeping': 'Kapy sleeping',
  'standing': 'Kapy standing',
};

/// Change cover: the cover as it will look, then its colour and its
/// picture, each set as it is tapped; Done closes it.
Future<void> showCoverSheet(
  BuildContext context,
  FolderStore store,
  String folderId,
) => showTouchSheet<void>(
  context,
  builder: (sheet) => ListenableBuilder(
    listenable: store,
    builder: (sheet, _) {
      final folder = store.tree.byId(folderId);
      if (folder == null) return const SizedBox.shrink();
      return _CoverSheet(
        key: const ValueKey('notebook-cover-sheet'),
        folder: folder,
        onLook: (look) => store.setLook(folderId, look),
      );
    },
  ),
);

class _CoverSheet extends StatelessWidget {
  const _CoverSheet({super.key, required this.folder, required this.onLook});

  final Folder folder;
  final ValueChanged<NotebookLook> onLook;

  @override
  Widget build(BuildContext context) {
    final look = lookOf(folder);
    final palette = context.palette;
    final ring = _ring(context);
    Widget section(String label) => Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 6),
      child: Semantics(
        header: true,
        child: Text(
          label,
          style: TextRole.meta.inColor(
            palette.textQuiet,
            weight: AppWeight.medium,
            line: 16,
            touch: true,
          ),
        ),
      ),
    );
    Widget picked({
      required bool on,
      required Widget child,
      required double radius,
    }) => DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius + 4),
        border: Border.all(color: on ? ring : Colors.transparent, width: 2),
      ),
      child: Padding(padding: const EdgeInsets.all(2), child: child),
    );
    Widget choice({
      required String key,
      required String label,
      required bool on,
      required VoidCallback onTap,
      required Widget child,
    }) => Semantics(
      button: true,
      selected: on,
      label: label,
      excludeSemantics: true,
      onTap: onTap,
      child: GestureDetector(
        key: ValueKey(key),
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
          child: Align(widthFactor: 1, heightFactor: 1, child: child),
        ),
      ),
    );
    final plain = look.pattern == null && look.kapy == null;
    final pictures = [
      (null, null, 'Plain'),
      for (final pattern in notebookPatterns)
        (pattern, null, _pictureNames[pattern]!),
    ];
    return _NotebookSheet(
      title: 'Cover',
      end: _SheetButton(
        key: const ValueKey('notebook-cover-done'),
        label: 'Done',
        strong: true,
        onPressed: () => Navigator.of(context).pop(),
      ),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
          child: Center(
            child: NotebookCover(
              key: const ValueKey('notebook-cover-preview'),
              look: look,
              width: 104,
              name: folder.name,
            ),
          ),
        ),
        section('Colour'),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Wrap(
            children: [
              for (final colour in notebookColours.keys)
                choice(
                  key: 'cover-colour-$colour',
                  label: _colourNames[colour]!,
                  on: look.colour == colour,
                  onTap: () => onLook(
                    NotebookLook(
                      colour,
                      pattern: look.pattern,
                      kapy: look.kapy,
                    ),
                  ),
                  child: picked(
                    on: look.colour == colour,
                    radius: 3,
                    child: NotebookCover(
                      look: NotebookLook(colour),
                      width: 24,
                      height: 30,
                      small: true,
                    ),
                  ),
                ),
            ],
          ),
        ),
        section('Picture'),
        for (final row in [
          pictures,
          [
            for (final kapy in notebookKapys)
              (null, kapy, _pictureNames[kapy]!),
          ],
        ])
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
            child: Wrap(
              spacing: 4,
              runSpacing: 4,
              children: [
                for (final (pattern, kapy, label) in row)
                  choice(
                    key: 'cover-picture-${pattern ?? kapy ?? 'plain'}',
                    label: label,
                    on: pattern == null && kapy == null
                        ? plain
                        : look.pattern == pattern && look.kapy == kapy,
                    onTap: () => onLook(
                      NotebookLook(look.colour, pattern: pattern, kapy: kapy),
                    ),
                    child: picked(
                      on: pattern == null && kapy == null
                          ? plain
                          : look.pattern == pattern && look.kapy == kapy,
                      radius: 6,
                      child: NotebookCover(
                        look: NotebookLook(
                          look.colour,
                          pattern: pattern,
                          kapy: kapy,
                        ),
                        width: 52,
                        patternStep: 9,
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

/// Change cover… on a computer (KAP-1008): beside the notebook's menu, its
/// colours, its patterns and the Kapy drawings, each set as it is clicked.
/// Done or a click outside closes both; esc comes back to the menu. A cover
/// changed says so, with Undo. Says whether the menu closes after.
Future<bool> showCoverPopover(
  BuildContext context,
  MenuSpot spot,
  FolderStore store,
  String folderId,
) async {
  final folder = store.tree.byId(folderId);
  if (folder == null) return true;
  final was = lookOf(folder);
  final done = await showKapyPopover<bool>(
    context: context,
    barrierLabel: 'Close cover',
    pageBuilder: (context, _, _) => CustomSingleChildLayout(
      delegate: PopoverAtSpot(
        spot,
        mediaPadding: MediaQuery.paddingOf(context),
        beside: true,
      ),
      child: ListenableBuilder(
        listenable: store,
        builder: (context, _) => switch (store.tree.byId(folderId)) {
          final folder? => CoverPopover(
            look: lookOf(folder),
            onLook: (look) => store.setLook(folderId, look),
            onDone: () => Navigator.of(context).pop(true),
            onBack: () => Navigator.of(context).pop(false),
          ),
          null => const SizedBox.shrink(),
        },
      ),
    ),
  );
  final now = store.tree.byId(folderId);
  if (now != null && lookOf(now) != was && context.mounted) {
    Toast.show(
      context,
      'New cover for “${now.name}”',
      action: 'Undo',
      onAction: () => store.setLook(folderId, was),
    );
  }
  return done ?? true;
}

/// The cover picker beside a computer's menu: Colour, Pattern and Kapy,
/// the one [look] wears ringed, then Done. ←→ move along a row and ↑↓
/// between rows; return or space picks.
class CoverPopover extends StatelessWidget {
  const CoverPopover({
    super.key,
    required this.look,
    required this.onLook,
    required this.onDone,
    required this.onBack,
  });

  final NotebookLook look;
  final ValueChanged<NotebookLook> onLook;
  final VoidCallback onDone;
  final VoidCallback onBack;

  static const double width = 280;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final ring = _ring(context);
    Widget label(String text) => Semantics(
      header: true,
      child: Text(text, style: TextRole.meta.style(palette, touch: false)),
    );
    Widget swatch({
      required String key,
      required String name,
      required bool on,
      required NotebookLook shows,
    }) => _CoverSwatch(
      key: ValueKey(key),
      name: name,
      on: on,
      ring: ring,
      autofocus:
          on && shows.colour == look.colour && key.startsWith('cover-colour'),
      onPick: () => onLook(shows),
      child: NotebookCover(
        look: shows,
        width: 24,
        height: 31,
        small: true,
        patternStep: 5,
      ),
    );
    final plain = look.pattern == null && look.kapy == null;
    return TagPopover(
      key: const ValueKey('notebook-cover-popover'),
      width: width,
      child: CallbackShortcuts(
        bindings: {const SingleActivator(LogicalKeyboardKey.escape): onBack},
        child: FocusTraversalGroup(
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: AppSpace.s12,
              children: [
                Text(
                  'Cover',
                  style: TextRole.title.style(palette, touch: false),
                ),
                label('Colour'),
                Wrap(
                  spacing: AppSpace.s8,
                  runSpacing: AppSpace.s8,
                  children: [
                    for (final colour in notebookColours.keys)
                      swatch(
                        key: 'cover-colour-$colour',
                        name: _colourNames[colour]!,
                        on: look.colour == colour,
                        shows: NotebookLook(
                          colour,
                          pattern: look.pattern,
                          kapy: look.kapy,
                        ),
                      ),
                  ],
                ),
                label('Pattern'),
                Wrap(
                  spacing: AppSpace.s8,
                  runSpacing: AppSpace.s8,
                  children: [
                    swatch(
                      key: 'cover-picture-plain',
                      name: 'Plain',
                      on: plain,
                      shows: NotebookLook(look.colour),
                    ),
                    for (final pattern in notebookPatterns)
                      swatch(
                        key: 'cover-picture-$pattern',
                        name: _pictureNames[pattern]!,
                        on: look.pattern == pattern,
                        shows: NotebookLook(look.colour, pattern: pattern),
                      ),
                  ],
                ),
                label('Kapy'),
                Wrap(
                  spacing: AppSpace.s8,
                  runSpacing: AppSpace.s8,
                  children: [
                    for (final kapy in notebookKapys)
                      swatch(
                        key: 'cover-picture-$kapy',
                        name: _pictureNames[kapy]!,
                        on: look.kapy == kapy,
                        shows: NotebookLook(look.colour, kapy: kapy),
                      ),
                  ],
                ),
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: TonalButton(
                    key: const ValueKey('notebook-cover-done'),
                    label: 'Done',
                    neutral: true,
                    onPressed: onDone,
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

/// One choice in [CoverPopover]: a small cover, ringed while it is the one
/// worn, and lit under the keyboard.
class _CoverSwatch extends StatefulWidget {
  const _CoverSwatch({
    super.key,
    required this.name,
    required this.on,
    required this.ring,
    required this.onPick,
    required this.child,
    this.autofocus = false,
  });

  final String name;
  final bool on;
  final Color ring;
  final VoidCallback onPick;
  final Widget child;
  final bool autofocus;

  @override
  State<_CoverSwatch> createState() => _CoverSwatchState();
}

class _CoverSwatchState extends State<_CoverSwatch> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Semantics(
      button: true,
      selected: widget.on,
      label: widget.name,
      excludeSemantics: true,
      onTap: widget.onPick,
      child: FocusableActionDetector(
        autofocus: widget.autofocus,
        mouseCursor: SystemMouseCursors.click,
        onShowFocusHighlight: (focused) => setState(() => _focused = focused),
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              widget.onPick();
              return null;
            },
          ),
        },
        child: Tooltip(
          message: widget.name,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onPick,
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(AppRadii.small + 4),
                border: Border.all(
                  color: widget.on
                      ? widget.ring
                      : _focused
                      ? palette.textTertiary
                      : Colors.transparent,
                  width: 2,
                ),
              ),
              child: Padding(
                padding: const EdgeInsets.all(2),
                child: widget.child,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Move [folderId] to…: Notebooks, at the top, then every notebook it may
/// go into, its own and those inside it left out, the one it is in ticked.
/// Past ten a field finds one. Says where it went, or why not, and
/// [onMoved] unfolds where it went.
Future<void> showMoveNotebookSheet(
  BuildContext context,
  FolderStore store,
  String folderId, {
  ValueChanged<String>? onMoved,
}) => showTouchSheet<void>(
  context,
  builder: (sheet) {
    final folder = store.tree.byId(folderId);
    if (folder == null) return const SizedBox.shrink();
    return _MoveSheet(
      key: const ValueKey('notebook-move-sheet'),
      tree: store.tree,
      folder: folder,
      onPick: (parentId) {
        Navigator.of(sheet).pop();
        final from = folder.parentId;
        if (parentId == from) return;
        final refusal = store.move(folderId, parentId: parentId);
        if (refusal != null) {
          return Toast.show(context, folderRefusalText(refusal), isError: true);
        }
        if (parentId != null) onMoved?.call(parentId);
        Toast.show(
          context,
          switch (parentId == null ? null : store.tree.byId(parentId)) {
            final parent? => 'Moved “${folder.name}” into “${parent.name}”',
            null => 'Moved “${folder.name}” to Notebooks',
          },
          action: 'Undo',
          onAction: () => store.move(folderId, parentId: from),
        );
      },
    );
  },
);

class _MoveSheet extends StatefulWidget {
  const _MoveSheet({
    super.key,
    required this.tree,
    required this.folder,
    required this.onPick,
  });

  final FolderTree tree;
  final Folder folder;
  final ValueChanged<String?> onPick;

  @override
  State<_MoveSheet> createState() => _MoveSheetState();
}

class _MoveSheetState extends State<_MoveSheet> {
  final _find = TextEditingController();

  @override
  void dispose() {
    _find.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tree = widget.tree;
    final folder = widget.folder;
    final palette = context.palette;
    final query = _find.text.trim().toLowerCase();
    final all = [
      for (final each in tree.ordered)
        if (each.id != folder.id && !tree.isWithin(each.id, folder.id)) each,
    ];
    final shown = [
      for (final each in all)
        if (query.isEmpty || each.name.toLowerCase().contains(query)) each,
    ];
    final tick = KapyIcon(
      KapyIcons.checkRounded,
      size: 18,
      color: palette.textPrimary,
    );
    Widget row({
      required String key,
      required Widget lead,
      required String name,
      required bool here,
      required VoidCallback onTap,
      double indent = 0,
      String? where,
    }) => Semantics(
      button: true,
      selected: here,
      label: [name, ?where].join(', '),
      excludeSemantics: true,
      onTap: onTap,
      child: InkWell(
        key: ValueKey(key),
        onTap: onTap,
        excludeFromSemantics: true,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Padding(
            padding: EdgeInsets.fromLTRB(16 + indent, 8, 16, 8),
            child: Row(
              children: [
                lead,
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: chromeStyle(
                          size: 16,
                          line: 21,
                          weight: AppWeight.regular,
                          color: palette.textPrimary,
                        ),
                      ),
                      if (where != null)
                        Text(
                          where,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: chromeStyle(
                            size: 12,
                            line: 15,
                            weight: AppWeight.regular,
                            color: palette.textQuiet,
                          ),
                        ),
                    ],
                  ),
                ),
                if (here) tick,
              ],
            ),
          ),
        ),
      ),
    );
    return _NotebookSheet(
      title: 'Move ${folder.name} to',
      end: _SheetButton(
        key: const ValueKey('notebook-move-cancel'),
        label: 'Cancel',
        onPressed: () => Navigator.of(context).pop(),
      ),
      children: [
        if (all.length > 10)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: TextField(
              key: const ValueKey('notebook-move-find'),
              controller: _find,
              contextMenuBuilder: kapyTextFieldMenu,
              onChanged: (_) => setState(() {}),
              textInputAction: TextInputAction.search,
              decoration: const InputDecoration(
                hintText: 'Find a notebook',
                isDense: true,
              ),
            ),
          ),
        if (query.isEmpty)
          row(
            key: 'notebook-move-top',
            lead: KapyIcon(
              KapyIcons.menuRounded,
              size: 20,
              color: palette.textSecondary,
            ),
            name: 'Notebooks',
            here: folder.parentId == null,
            onTap: () => widget.onPick(null),
          ),
        for (final each in shown)
          row(
            key: 'notebook-move-${each.id}',
            lead: NotebookCover(look: lookOf(each), width: 18, small: true),
            name: each.name,
            here: folder.parentId == each.id,
            indent: query.isEmpty ? each.depth * 22.0 : 0,
            where: query.isEmpty
                ? null
                : switch (each.parentId) {
                    final parentId? => 'In ${tree.byId(parentId)?.name}',
                    null => null,
                  },
            onTap: () => widget.onPick(each.id),
          ),
        if (query.isNotEmpty && shown.isEmpty)
          Padding(
            padding: const EdgeInsets.all(20),
            child: Text(
              'No notebook is called “${_find.text.trim()}”',
              style: TextRole.body.style(
                palette,
                color: palette.textQuiet,
                touch: true,
              ),
            ),
          ),
      ],
    );
  }
}
