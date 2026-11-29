import 'package:material_ui/material_ui.dart';

import '../../core/platform.dart';
import '../../core/theme.dart';
import '../context_menu.dart';

/// The right-click menu of a plain text field (search, rename, settings and
/// the rest): hand it to the field as its `contextMenuBuilder`, so the stock
/// menu never slides over the pointer near the window's edge. A phone keeps
/// the stock menu, which on an iPhone is the system's own edit menu.
Widget kapyTextFieldMenu(BuildContext context, EditableTextState state) {
  if (!AppPlatform.hasPointer && SystemContextMenu.isSupportedByField(state)) {
    return SystemContextMenu.editableText(editableTextState: state);
  }
  return NoteEditorContextMenu(
    anchors: state.contextMenuAnchors,
    buttonItems: state.contextMenuButtonItems,
  );
}

/// The editor's ordinary Cut, Copy, Paste and custom actions.
///
/// Touch keeps the platform toolbar people already know. Pointer platforms
/// use the same quiet surface as the rest of Kapy Notes instead of dropping a
/// second visual language into the editor.
class NoteEditorContextMenu extends StatelessWidget {
  const NoteEditorContextMenu({
    super.key,
    required this.anchors,
    required this.buttonItems,
  });

  final TextSelectionToolbarAnchors anchors;
  final List<ContextMenuButtonItem> buttonItems;

  @override
  Widget build(BuildContext context) {
    final visibleItems = [
      for (final item in buttonItems)
        if (AdaptiveTextSelectionToolbar.getButtonLabel(
          context,
          item,
        ).isNotEmpty)
          item,
    ];
    if (visibleItems.isEmpty) return const SizedBox.shrink();

    // The native touch toolbar remains the most familiar and compact way to
    // edit text around selection handles and the on-screen keyboard.
    if (!AppPlatform.hasPointer) {
      return AdaptiveTextSelectionToolbar.buttonItems(
        anchors: anchors,
        buttonItems: visibleItems,
      );
    }

    return CustomSingleChildLayout(
      delegate: KapyMenuLayout(
        position: anchors.primaryAnchor,
        mediaPadding: MediaQuery.paddingOf(context),
      ),
      child: RepaintBoundary(
        key: const ValueKey('editor-context-menu'),
        child: KapyContextMenuSurface(
          child: SingleChildScrollView(
            child: ListBody(
              children: [
                for (final item in visibleItems)
                  _EditorContextMenuButton(item: item),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _EditorContextMenuButton extends StatelessWidget {
  const _EditorContextMenuButton({required this.item});

  final ContextMenuButtonItem item;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final label = AdaptiveTextSelectionToolbar.getButtonLabel(context, item);
    final enabled = item.onPressed != null;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        key: ValueKey('editor-context-action-$label'),
        onTap: !enabled
            ? null
            : () {
                ContextMenuController.removeAny();
                item.onPressed!();
              },
        hoverColor: palette.menuHighlight,
        splashColor: Colors.transparent,
        highlightColor: Colors.transparent,
        child: Container(
          height: 32,
          alignment: AlignmentDirectional.centerStart,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: enabled ? palette.textPrimary : palette.textTertiary,
              fontSize: AppTypeScale.control,
              fontWeight: AppWeight.font(AppWeight.regular),
              fontVariations: AppWeight.wght(AppWeight.regular),
            ),
          ),
        ),
      ),
    );
  }
}
