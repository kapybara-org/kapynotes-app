import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/platform.dart';
import '../../core/theme.dart';
import '../context_menu.dart';

/// The menu of words selected on a page that can't be edited, such as a
/// Kapy AI chat: Copy and Select all, in the same quiet menu as a field's.
Widget kapySelectionMenu(BuildContext context, SelectableRegionState state) =>
    NoteEditorContextMenu(
      anchors: state.contextMenuAnchors,
      buttonItems: state.contextMenuButtonItems,
    );

/// The right-click menu of a plain text field (search, rename, settings and
/// the rest): hand it to the field as its `contextMenuBuilder`, so the stock
/// menu never slides over the pointer near the window's edge. A phone keeps
/// the stock menu, which on an iPhone is the system's own edit menu.
///
/// Where there is a pointer, an editable field always offers Paste and Paste
/// plain text, as the editor does. The stock menu leaves Paste out until the
/// clipboard has been checked for text, and a clipboard that holds a picture,
/// or a check that fails, left it out for good.
Widget kapyTextFieldMenu(BuildContext context, EditableTextState state) {
  if (!AppPlatform.hasPointer && SystemContextMenu.isSupportedByField(state)) {
    return SystemContextMenu.editableText(editableTextState: state);
  }
  final items = state.contextMenuButtonItems;
  if (!AppPlatform.hasPointer || state.widget.readOnly) {
    return NoteEditorContextMenu(
      anchors: state.contextMenuAnchors,
      buttonItems: items,
    );
  }
  void paste() => unawaited(state.pasteText(SelectionChangedCause.toolbar));
  final others = [
    for (final item in items)
      if (item.type != ContextMenuButtonType.paste) item,
  ];
  final selectAll = others.indexWhere(
    (item) => item.type == ContextMenuButtonType.selectAll,
  );
  return NoteEditorContextMenu(
    anchors: state.contextMenuAnchors,
    buttonItems: [
      ...others.take(selectAll < 0 ? others.length : selectAll),
      ContextMenuButtonItem(
        type: ContextMenuButtonType.paste,
        onPressed: paste,
      ),
      ContextMenuButtonItem(label: 'Paste plain text', onPressed: paste),
      ...others.skip(selectAll < 0 ? others.length : selectAll),
    ],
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

    return _EscapeClosesMenu(
      child: CustomSingleChildLayout(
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
      ),
    );
  }
}

/// Closes the menu on Escape and keeps the key from everything else.
///
/// Focus stays in the field while its menu is open, so Escape would reach the
/// field's own handlers first: settings search empties itself, a rename gives
/// up, a find bar closes. The key belongs to the menu until the menu is gone.
class _EscapeClosesMenu extends StatefulWidget {
  const _EscapeClosesMenu({required this.child});

  final Widget child;

  @override
  State<_EscapeClosesMenu> createState() => _EscapeClosesMenuState();
}

class _EscapeClosesMenuState extends State<_EscapeClosesMenu> {
  @override
  void initState() {
    super.initState();
    FocusManager.instance.addEarlyKeyEventHandler(_onKey);
  }

  @override
  void dispose() {
    FocusManager.instance.removeEarlyKeyEventHandler(_onKey);
    super.dispose();
  }

  KeyEventResult _onKey(KeyEvent event) {
    if (event.logicalKey != LogicalKeyboardKey.escape) {
      return KeyEventResult.ignored;
    }
    if (event is KeyDownEvent) ContextMenuController.removeAny();
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) => widget.child;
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
              fontVariations: AppWeight.wght(
                AppWeight.regular,
                ratio: View.of(context).devicePixelRatio,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
