import 'package:material_ui/material_ui.dart';

import '../../ai/kapy_ai.dart';
import '../../core/theme.dart';
import '../editor/editor_context_menu.dart';
import '../empty_state.dart';
import '../phone_home_header.dart';
import '../sidebar.dart';
import '../sidebar_timestamp.dart';
import '../tasks/task_marks.dart';
import 'kapy_ai_parts.dart';

/// Kapy AI's chats in the regular layout's list column, from the rail, with
/// the chat open beside them in the main pane: the title with New chat, the
/// search well, and the past chats in a card for each of Today, Yesterday,
/// Previous 7 days and each month before, then whether they sync.
///
/// It keeps no chats of its own. Opening one goes through [kapyAi], and then
/// [onOpenChat] shows the conversation beside it, so what is stored and
/// synced is exactly what the panel stores and syncs.
class KapyAiChatsColumn extends StatefulWidget {
  const KapyAiChatsColumn({
    super.key,
    required this.kapyAi,
    required this.onOpenChat,
    required this.onNewChat,
    this.now = DateTime.now,
  });

  final KapyAi kapyAi;

  /// A chat was opened: show the conversation.
  final VoidCallback onOpenChat;

  /// New chat, as an icon, starts one beside the chats.
  final VoidCallback onNewChat;

  final DateTime Function() now;

  @override
  State<KapyAiChatsColumn> createState() => _KapyAiChatsColumnState();
}

class _KapyAiChatsColumnState extends State<KapyAiChatsColumn> {
  final _search = TextEditingController();
  final _searchFocus = FocusNode(debugLabel: 'kapy-ai-page-search');

  KapyAi get _ai => widget.kapyAi;

  @override
  void initState() {
    super.initState();
    _search.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _search.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  void _open(KapyChat chat) {
    _ai.openChat(chat.id);
    widget.onOpenChat();
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Material(
      key: const ValueKey('kapy-ai-page'),
      color: palette.sidebarBackground,
      child: SafeArea(
        bottom: false,
        child: ListenableBuilder(
          listenable: _ai,
          builder: (context, _) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _title(palette),
              if (_ai.chats.isNotEmpty) ...[
                _searchField(palette),
                Expanded(child: _chats(palette)),
              ] else
                Expanded(child: _line(palette)),
            ],
          ),
        ),
      ),
    );
  }

  /// The handwritten title, then New chat.
  Widget _title(CalcPalette palette) => PhoneTitleBar(
    // In Home's 44 tall title box, its words a quarter of the way down the
    // room that leaves them, as Notes' are.
    title: Semantics(
      header: true,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 44),
        child: Align(
          alignment: const Alignment(-1, -0.5),
          widthFactor: 1,
          heightFactor: 1,
          child: Text(
            'Kapy AI',
            key: const ValueKey('phone-list-title'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: handTitle(size: 30, line: 36, color: palette.textHeading),
          ),
        ),
      ),
    ),
    trailing: [
      KapyAiIconButton(
        key: const ValueKey('kapy-ai-page-new-chat'),
        icon: KapyIcons.chatAddOutlined,
        tooltip: 'New chat',
        extent: 44,
        iconSize: 22,
        onPressed: widget.onNewChat,
      ),
    ],
  );

  Widget _searchField(CalcPalette palette) => SidebarSearchField(
    phone: true,
    placeholder: 'Search chats',
    query: _search.text,
    onClear: _search.clear,
    onSearch: _searchFocus.requestFocus,
    field: TextField(
      key: const ValueKey('kapy-ai-page-search'),
      contextMenuBuilder: kapyTextFieldMenu,
      controller: _search,
      focusNode: _searchFocus,
      textInputAction: TextInputAction.search,
      onTapOutside: (_) => _searchFocus.unfocus(),
      style: SidebarSearchField.phoneLine(palette.textPrimary),
      decoration: InputDecoration.collapsed(
        hintText: 'Search chats',
        hintStyle: SidebarSearchField.phoneLine(palette.textSecondary),
      ),
    ),
  );

  /// With no chats yet, one line in the middle of the column.
  Widget _line(CalcPalette palette) => Center(
    key: const ValueKey('kapy-ai-page-new'),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 40),
      child: Text(
        'Ask about anything in your notes',
        textAlign: TextAlign.center,
        style: kapyText(15, 20, palette.textSecondary),
      ),
    ),
  );

  /// A card for each of Today, Yesterday, Previous 7 days and each month
  /// before, newest first, and under them whether the chats sync.
  Widget _chats(CalcPalette palette) {
    final now = widget.now();
    final groups = kapyChatGroups(_ai.chats, query: _search.text, now: now);
    if (groups.isEmpty) {
      return const EmptyState.list(
        key: ValueKey('kapy-ai-page-empty'),
        title: 'No chats match',
      );
    }
    final hairline = AppHairline.of(context);
    return ListView(
      key: const ValueKey('kapy-ai-page-chats'),
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
      children: [
        for (final (i, MapEntry(key: label, value: rows))
            in groups.entries.indexed) ...[
          Padding(
            padding: EdgeInsets.only(top: i == 0 ? 18 : 14, bottom: 6),
            child: Semantics(
              header: true,
              child: Text(
                label,
                style: kapyText(
                  17,
                  22,
                  palette.textHeading,
                  weight: FontWeight.w600,
                ),
              ),
            ),
          ),
          DecoratedBox(
            decoration: kapyCard(palette),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(AppRadii.card),
              child: Column(
                children: [
                  for (final chat in rows)
                    // The hairline between two rows lies along the top of
                    // the second, inside its 44.
                    DecoratedBox(
                      position: DecorationPosition.foreground,
                      decoration: BoxDecoration(
                        border: chat == rows.first
                            ? null
                            : Border(
                                top: BorderSide(
                                  color: palette.pageBorder,
                                  width: hairline,
                                ),
                              ),
                      ),
                      child: _row(palette, chat, now),
                    ),
                ],
              ),
            ),
          ),
        ],
        if (_ai.chatsSync)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(
              'Chats sync across your devices',
              style: kapyText(12, 16, palette.textTertiary),
            ),
          ),
      ],
    );
  }

  /// One line: the chat's title, and when it last changed, as a time for
  /// today and yesterday and as a day before that.
  Widget _row(CalcPalette palette, KapyChat chat, DateTime now) {
    final at = chat.updatedAt;
    final days = DateTime.utc(
      now.year,
      now.month,
      now.day,
    ).difference(DateTime.utc(at.year, at.month, at.day));
    final open = chat.id == _ai.current?.id;
    final match = kapyChatMatchLine(chat, _search.text);
    return Material(
      color: open ? palette.selectedBackground : Colors.transparent,
      child: InkWell(
        key: ValueKey('kapy-ai-page-chat-${chat.id}'),
        onTap: () => _open(chat),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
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
                        style: kapyText(
                          16,
                          22,
                          palette.textPrimary,
                          weight: FontWeight.w500,
                        ),
                      ),
                      if (match != null)
                        Text(
                          match,
                          key: ValueKey('kapy-ai-page-chat-match-${chat.id}'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: kapyText(13, 18, palette.textTertiary),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Text(
                  days.inDays <= 1
                      ? SidebarTimestamp.clock(at)
                      : SidebarTimestamp.briefDay(at, today: now),
                  maxLines: 1,
                  style: metaStyle(
                    13,
                    16,
                    open ? palette.textSecondary : palette.textTertiary,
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
}
