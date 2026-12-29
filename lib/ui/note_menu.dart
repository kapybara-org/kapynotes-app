import 'package:material_ui/material_ui.dart';

import '../core/platform.dart';
import '../core/theme.dart';
import '../data/folders.dart';
import '../data/shortcut_prefs.dart';
import 'context_menu.dart';
import 'folders_ui.dart';
import 'sidebar.dart'
    show
        archiveIcon,
        deleteIcon,
        hiddenIcon,
        restoreIcon,
        trashIcon,
        unhideIcon;
import 'tag_ui.dart';

/// What a note's own menu can do to it. A line is offered only where its
/// action is given, so each place that lists notes says what it allows and
/// the menu is drawn the same everywhere: the notes list, and Tasks' notes.
class NoteMenuActions {
  const NoteMenuActions({
    this.onSelect,
    this.onOpenInNewTab,
    this.onOpenToSide,
    this.onTogglePin,
    this.pinned = false,
    this.folders,
    this.onShare,
    this.onSaveAsFile,
    this.onHide,
    this.onRestore,
    this.onPutBack,
    this.onUnhide,
    this.onArchive,
    this.archiveShortcut,
    this.onDelete,
    this.deleteLabel = 'Delete note…',
    this.deleteCannotUndo = false,
  });

  /// Select: starts picking with this note alone, the toolbar for picked
  /// notes over the list, as a ⌘- or Ctrl-click on a row starts it on a
  /// desktop (KAP-902).
  final VoidCallback? onSelect;
  final VoidCallback? onOpenInNewTab;
  final VoidCallback? onOpenToSide;
  final VoidCallback? onTogglePin;
  final bool pinned;

  /// Where Move to folder… files the note; null leaves it out.
  final FolderStore? folders;

  /// Opens Share for the note: people, the link, and every other way out,
  /// saving it as a file among them.
  final VoidCallback? onShare;

  /// Asks which format and saves the note in it, for a note Share isn't
  /// offered for: archived, hidden or in the trash. Left out wherever
  /// [onShare] is there, whose sheet saves it as a file too.
  final VoidCallback? onSaveAsFile;
  final VoidCallback? onHide;
  final VoidCallback? onRestore;
  final VoidCallback? onPutBack;
  final VoidCallback? onUnhide;
  final VoidCallback? onArchive;
  final ShortcutBinding? archiveShortcut;
  final VoidCallback? onDelete;
  final String deleteLabel;

  /// Whether the delete is one there is no coming back from here: the note
  /// is already in Recently deleted, or it is somebody else's.
  final bool deleteCannotUndo;
}

/// A note's own menu, in its groups: the ways to open it, then what files
/// and shares it, then the ways out of the list.
List<List<KapyMenuAction>> noteMenuGroups(
  BuildContext context,
  NoteMenuActions actions,
) {
  // Named only where there is a keyboard to press it on: this same menu
  // opens on a long press on a phone, and a chord nobody there can type is
  // a line of noise beside the thing they came to tap.
  final archiveShortcut = AppPlatform.hasPointer
      ? actions.archiveShortcut
      : null;
  return [
    [
      if (actions.onSelect != null)
        KapyMenuAction(
          value: 'select',
          label: 'Select',
          icon: KapyIcons.checklistRounded,
          hint: AppPlatform.hasPointer
              ? AppPlatform.isMacOS
                    ? '⌘ click'
                    : 'Ctrl+Click'
              : null,
        ),
      if (actions.onOpenInNewTab != null)
        KapyMenuAction(
          value: 'open-tab',
          label: 'Open in new tab',
          icon: KapyIcons.openExternalRounded,
          hint: AppPlatform.hasPointer
              ? AppPlatform.isMacOS
                    ? '⌘↵'
                    : 'Ctrl+Enter'
              : null,
        ),
      if (actions.onOpenToSide != null)
        KapyMenuAction(
          value: 'open-side',
          label: 'Open to the side',
          icon: KapyIcons.viewColumnOutlined,
          hint: AppPlatform.hasPointer
              ? AppPlatform.isMacOS
                    ? '⌥ click'
                    : 'Alt+Click'
              : null,
        ),
    ],
    [
      if (actions.onTogglePin != null)
        KapyMenuAction(
          value: 'pin',
          label: actions.pinned ? 'Unpin note' : 'Pin note',
          icon: KapyIcons.pinOutlined,
        ),
      if (TagShelf.maybeOf(context) != null)
        const KapyMenuAction(
          value: 'tags',
          label: 'Tags…',
          icon: KapyIcons.tagRounded,
          submenu: true,
        ),
      if (actions.folders != null)
        const KapyMenuAction(
          value: 'folder',
          label: 'Move to notebook…',
          icon: KapyIcons.folderMoveOutlined,
          submenu: true,
        ),
      if (actions.onShare != null)
        const KapyMenuAction(
          value: 'share',
          label: 'Share',
          icon: KapyIcons.shareRounded,
        )
      else if (actions.onSaveAsFile != null)
        const KapyMenuAction(
          value: 'export',
          label: 'Save as a file',
          icon: KapyIcons.exportOutlined,
        ),
      if (actions.onHide != null)
        const KapyMenuAction(
          value: 'hide',
          label: 'Move to Hidden Notes',
          icon: hiddenIcon,
        ),
      if (actions.onRestore != null)
        const KapyMenuAction(
          value: 'restore',
          label: 'Restore note',
          icon: restoreIcon,
        ),
      if (actions.onPutBack != null)
        const KapyMenuAction(
          value: 'put-back',
          label: 'Put back',
          icon: restoreIcon,
        ),
      if (actions.onUnhide != null)
        const KapyMenuAction(
          value: 'unhide',
          label: 'Move to Notes',
          icon: unhideIcon,
        ),
    ],
    // The ways out of the list end the menu, the one that keeps the note
    // before the one that does not, and only deleting is in the warning
    // colour. The shortcut is named on whichever of them it does: archiving
    // in the list, deleting where the note is already archived or hidden.
    [
      if (actions.onArchive != null)
        KapyMenuAction(
          value: 'archive',
          label: 'Archive note',
          icon: archiveIcon,
          hint: archiveShortcut?.keycapLabel,
        ),
      if (actions.onDelete != null)
        KapyMenuAction(
          value: 'delete',
          label: actions.deleteLabel,
          icon: actions.deleteCannotUndo ? deleteIcon : trashIcon,
          hint: actions.onArchive == null ? archiveShortcut?.keycapLabel : null,
          destructive: true,
        ),
    ],
  ];
}

/// Does what a line of [noteMenuGroups] names to the note [noteId]. [at] is
/// where a list a line opens, Tags or folders, goes, or with [beside] the
/// menu it opens beside, still open. Says whether that menu closes after,
/// as [showKapyContextMenu]'s onSubmenu asks.
Future<bool> runNoteMenuChoice(
  BuildContext context,
  String? choice, {
  required String noteId,
  required NoteMenuActions actions,
  required MenuSpot Function() at,
  bool beside = false,
}) async {
  switch (choice) {
    case 'select':
      actions.onSelect?.call();
    case 'open-tab':
      actions.onOpenInNewTab?.call();
    case 'open-side':
      actions.onOpenToSide?.call();
    case 'pin':
      actions.onTogglePin?.call();
    case 'share':
      actions.onShare?.call();
    case 'export':
      actions.onSaveAsFile?.call();
    case 'hide':
      actions.onHide?.call();
    case 'restore':
      actions.onRestore?.call();
    case 'put-back':
      actions.onPutBack?.call();
    case 'unhide':
      actions.onUnhide?.call();
    case 'archive':
      actions.onArchive?.call();
    case 'delete':
      actions.onDelete?.call();
    case 'tags' when context.mounted:
      return showTagPickerAt(context, at(), [noteId], beside: beside);
    case 'folder' when context.mounted:
      if (actions.folders case final folders?) {
        return moveNotesToFolder(context, at(), folders, [
          noteId,
        ], beside: beside);
      }
  }
  return true;
}
