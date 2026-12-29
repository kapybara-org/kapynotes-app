import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../ai/kapy_ai.dart';
import '../../ai/kapy_pages.dart' show holdsDraft;
import '../../core/haptics.dart';
import '../../core/platform.dart';
import '../../core/theme.dart';
import '../../sync/device_name.dart';
import '../context_menu.dart';
import '../editor/editor_context_menu.dart';
import '../billing/talk_time_format.dart';
import 'kapy_ai_parts.dart';
import '../empty_state.dart';

/// The chats (kapy-ai-3/4): a search, then every chat newest first under
/// Today, Yesterday, Previous 7 days and each month before that.
///
/// Rename edits the row in place, ↵ keeping the new name and Esc the old.
/// Delete asks once, in the row. Both show on the row under the pointer, so
/// a row stays a line of text until then, and a right-click offers them too,
/// as a right-click on a tab or a note does. A chat that holds a draft
/// carries a small mark at its row's end.
class KapyAiChats extends StatefulWidget {
  const KapyAiChats({
    super.key,
    required this.kapyAi,
    required this.now,
    required this.onOpened,
  });

  final KapyAi kapyAi;
  final DateTime now;

  /// After a chat is opened, so the panel can go back to the conversation.
  final VoidCallback onOpened;

  @override
  State<KapyAiChats> createState() => _KapyAiChatsState();
}

class _KapyAiChatsState extends State<KapyAiChats> {
  final _search = TextEditingController();
  final _rename = TextEditingController();

  /// The chat under the pointer, or the one a long press singled out where
  /// there is no pointer to hover with.
  String? _active;
  String? _renaming;
  String? _deleting;

  @override
  void initState() {
    super.initState();
    _search.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _search.dispose();
    _rename.dispose();
    super.dispose();
  }

  void _startRename(KapyChat chat) {
    _rename.text = chat.title;
    _rename.selection = TextSelection(
      baseOffset: 0,
      extentOffset: chat.title.length,
    );
    setState(() {
      _renaming = chat.id;
      _deleting = null;
    });
  }

  void _saveRename(KapyChat chat) {
    final title = _rename.text.trim();
    if (title.isNotEmpty && title != chat.title) {
      widget.kapyAi.renameChat(chat.id, title);
    }
    setState(() => _renaming = null);
  }

  void _open(KapyChat chat) {
    widget.kapyAi.openChat(chat.id);
    widget.onOpened();
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final groups = kapyChatGroups(
      widget.kapyAi.chats,
      query: _search.text,
      now: widget.now,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
          child: KapyAiSearchField(
            fieldKey: const ValueKey('kapy-ai-chat-search'),
            hint: 'Search chats',
            controller: _search,
          ),
        ),
        Expanded(
          child: groups.isEmpty
              ? EmptyState.list(
                  key: const ValueKey('kapy-ai-chats-empty'),
                  title: _search.text.trim().isEmpty
                      ? 'No chats yet'
                      : 'No chats match',
                  detail: _search.text.trim().isEmpty
                      ? 'Your questions and answers show up here.'
                      : null,
                )
              : ListView(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                  children: [
                    for (final MapEntry(key: label, value: rows)
                        in groups.entries)
                      Padding(
                        padding: const EdgeInsets.only(top: 10),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Padding(
                              padding: const EdgeInsets.fromLTRB(10, 6, 10, 4),
                              child: Text(
                                label,
                                style: TextRole.secondary.inColor(
                                  palette.textSecondary,
                                  touch: false,
                                ),
                              ),
                            ),
                            for (final chat in rows)
                              Padding(
                                padding: const EdgeInsets.only(top: 2),
                                child: _row(chat),
                              ),
                          ],
                        ),
                      ),
                  ],
                ),
        ),
        Padding(
          padding: const EdgeInsets.only(top: 8, bottom: 14),
          child: Text(
            widget.kapyAi.chatsSync
                ? 'Chats sync across your devices'
                : widget.kapyAi.isPro
                ? 'Kept on this $thisDeviceWord. Sign in to sync them'
                : 'Kept on this $thisDeviceWord. Pro syncs them',
            textAlign: TextAlign.center,
            style: TextRole.meta.inColor(palette.textTertiary),
          ),
        ),
      ],
    );
  }

  Future<void> _showMenu(KapyChat chat, Offset position) async {
    final choice = await showKapyContextMenu<String>(
      context: context,
      globalPosition: position,
      items: [
        for (final action in const [
          KapyMenuAction(
            value: 'rename',
            label: 'Rename',
            icon: KapyIcons.chatEditOutlined,
          ),
          KapyMenuAction(
            value: 'delete',
            label: 'Delete',
            icon: KapyIcons.deleteOutlined,
            destructive: true,
          ),
        ])
          PopupMenuItem(
            key: ValueKey('kapy-ai-chat-menu-${action.value}'),
            value: action.value,
            height: 32,
            child: KapyMenuActionRow(action, touch: false),
          ),
      ],
    );
    if (!mounted) return;
    switch (choice) {
      case 'rename':
        _startRename(chat);
      case 'delete':
        setState(() {
          _deleting = chat.id;
          _renaming = null;
        });
    }
  }

  Widget _row(KapyChat chat) {
    if (chat.id == _renaming) return _renameRow(chat);
    if (chat.id == _deleting) return _deleteRow(chat);
    final palette = context.palette;
    final open = widget.kapyAi.current?.id == chat.id;
    final active = chat.id == _active;
    final match = kapyChatMatchLine(chat, _search.text);
    final row = MouseRegion(
      onEnter: (_) => setState(() => _active = chat.id),
      onExit: (_) {
        if (_active == chat.id) setState(() => _active = null);
      },
      child: Material(
        color: open
            ? palette.kapyHighlight
            : active
            ? palette.kapyMenu
            : Colors.transparent,
        borderRadius: BorderRadius.circular(AppRadii.control),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: ValueKey('kapy-ai-chat-${chat.id}'),
          hoverColor: Colors.transparent,
          onTap: () => _open(chat),
          onSecondaryTapUp: (details) =>
              unawaited(_showMenu(chat, details.globalPosition)),
          enableFeedback: false,
          onLongPress: AppPlatform.hasPointer
              ? null
              : () {
                  Haptics.held();
                  setState(() => _active = chat.id);
                },
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 32),
            child: Padding(
              padding: EdgeInsets.only(
                left: 10,
                right: 4,
                top: match == null && chat.talk == null ? 0 : 6,
                bottom: match == null && chat.talk == null ? 0 : 6,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          chat.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextRole.body.inColor(
                            open ? palette.textPrimary : palette.textSubheading,
                            weight: AppWeight.medium,
                            line: 16,
                            touch: false,
                          ),
                        ),
                        if (match != null)
                          Text(
                            match,
                            key: ValueKey('kapy-ai-chat-match-${chat.id}'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextRole.meta.inColor(
                              palette.textTertiary,
                              touch: false,
                            ),
                          )
                        else if (chat.talked case final talked?)
                          Row(
                            key: ValueKey('kapy-ai-chat-talk-${chat.id}'),
                            children: [
                              KapyIcon(
                                KapyIcons.callOutlined,
                                size: 11,
                                color: palette.textTertiary,
                              ),
                              const SizedBox(width: 4),
                              Flexible(
                                child: Text(
                                  'Talk · ${talkTimeLength(talked)}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextRole.meta.inColor(
                                    palette.textTertiary,
                                    touch: false,
                                  ),
                                ),
                              ),
                            ],
                          ),
                      ],
                    ),
                  ),
                  if (!active && holdsDraft(chat)) ...[
                    const SizedBox(width: 8),
                    KapyIcon(
                      KapyIcons.editNoteRounded,
                      key: ValueKey('kapy-ai-chat-draft-${chat.id}'),
                      size: 14,
                      color: palette.textTertiary,
                      semanticLabel: 'Has a draft',
                    ),
                    const SizedBox(width: 4),
                  ],
                  if (active) ...[
                    KapyAiIconButton(
                      key: ValueKey('kapy-ai-rename-${chat.id}'),
                      icon: KapyIcons.chatEditOutlined,
                      tooltip: 'Rename',
                      extent: 26,
                      iconSize: 14,
                      radius: 7,
                      onPressed: () => _startRename(chat),
                    ),
                    KapyAiIconButton(
                      key: ValueKey('kapy-ai-delete-${chat.id}'),
                      icon: KapyIcons.deleteOutlined,
                      tooltip: 'Delete',
                      extent: 26,
                      iconSize: 14,
                      radius: 7,
                      onPressed: () => setState(() {
                        _deleting = chat.id;
                        _renaming = null;
                      }),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
    if (AppPlatform.hasPointer) return row;
    // To a finger, a swipe left shows Rename and Delete as a long press
    // does, and a swipe right puts them away (KAP-1000 B9).
    return GestureDetector(
      key: ValueKey('kapy-ai-chat-swipe-${chat.id}'),
      onHorizontalDragEnd: (details) {
        final velocity = details.primaryVelocity ?? 0;
        if (velocity < -150) {
          setState(() => _active = chat.id);
        } else if (velocity > 150 && active) {
          setState(() => _active = null);
        }
      },
      child: row,
    );
  }

  Widget _renameRow(KapyChat chat) {
    final palette = context.palette;
    return Container(
      height: 32,
      padding: const EdgeInsets.only(left: 9, right: 4),
      decoration: BoxDecoration(
        color: palette.editorBackground,
        border: Border.fromBorderSide(palette.focusEdge),
        borderRadius: BorderRadius.circular(AppRadii.control),
      ),
      child: Row(
        children: [
          Expanded(
            child: Focus(
              // Esc keeps the old name and stops there: the panel would
              // otherwise take the same key as "close".
              onKeyEvent: (node, event) {
                if (event is KeyDownEvent &&
                    event.logicalKey == LogicalKeyboardKey.escape) {
                  setState(() => _renaming = null);
                  return KeyEventResult.handled;
                }
                return KeyEventResult.ignored;
              },
              child: TextField(
                key: const ValueKey('kapy-ai-rename-field'),
                contextMenuBuilder: kapyTextFieldMenu,
                controller: _rename,
                autofocus: true,
                maxLines: 1,
                cursorColor: palette.accent,
                style: TextRole.body.inColor(
                  palette.textPrimary,
                  line: 16,
                  touch: false,
                ),
                decoration: const InputDecoration.collapsed(hintText: null),
                onSubmitted: (_) => _saveRename(chat),
              ),
            ),
          ),
          KapyAiIconButton(
            icon: KapyIcons.checkRounded,
            tooltip: 'Save',
            extent: 26,
            iconSize: 14,
            radius: 7,
            color: palette.accentText,
            onPressed: () => _saveRename(chat),
          ),
        ],
      ),
    );
  }

  Widget _deleteRow(KapyChat chat) {
    final palette = context.palette;
    return Container(
      key: ValueKey('kapy-ai-delete-confirm-${chat.id}'),
      padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
      decoration: BoxDecoration(
        color: palette.editorBackground,
        border: Border.all(color: palette.separator),
        borderRadius: BorderRadius.circular(AppRadii.control),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Delete “${chat.title}”? This can’t be undone.',
            style: TextRole.secondary.inColor(palette.textSubheading, line: 18),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              KapyAiButton(
                'Delete',
                destructive: true,
                onPressed: () {
                  widget.kapyAi.deleteChat(chat.id);
                  setState(() => _deleting = null);
                },
              ),
              const SizedBox(width: 8),
              KapyAiButton(
                'Cancel',
                onPressed: () => setState(() => _deleting = null),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Kapy AI's search: the chats' and the one Add opens on a phone.
class KapyAiSearchField extends StatelessWidget {
  const KapyAiSearchField({
    super.key,
    required this.fieldKey,
    required this.hint,
    this.controller,
    this.onChanged,
    this.autofocus = false,
  });

  final Key fieldKey;
  final String hint;
  final TextEditingController? controller;
  final ValueChanged<String>? onChanged;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      height: 32,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: palette.editorBackground,
        border: Border.all(color: palette.separator),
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
              key: fieldKey,
              contextMenuBuilder: kapyTextFieldMenu,
              controller: controller,
              onChanged: onChanged,
              autofocus: autofocus,
              maxLines: 1,
              style: TextRole.body.inColor(
                palette.textPrimary,
                line: 16,
                touch: false,
              ),
              decoration: InputDecoration.collapsed(
                hintText: hint,
                hintStyle: TextRole.body.inColor(
                  palette.textTertiary,
                  line: 16,
                  touch: false,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
