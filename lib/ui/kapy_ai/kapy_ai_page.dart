import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../ai/kapy_ai.dart';
import '../../audio/dictation.dart';
import '../../core/theme.dart';
import '../dictation_button.dart';
import '../editor/editor_context_menu.dart';
import '../phone_home_header.dart';
import '../sidebar.dart';
import '../sidebar_timestamp.dart';
import '../tasks/task_marks.dart';
import '../touch_reach.dart';
import 'kapy_ai_attach.dart';
import 'kapy_ai_parts.dart';
import 'kapy_ai_picker.dart';
import 'kapy_ai_quick.dart';
import '../empty_state.dart';

/// Kapy AI on a phone, its own page from the bar (2MVR-0): the title with
/// New chat and the account, the search well, the past chats in a card for
/// each of Today, Yesterday, Previous 7 days and each month before, and the
/// field to ask in above the bar. A new chat, from New chat,
/// is the page itself: one handwritten line and the field (29QX-0).
///
/// It keeps no chats of its own. Opening one and asking both go through
/// [kapyAi], and then [onOpenChat] shows the conversation, so what is stored
/// and synced is exactly what the panel stores and syncs.
class KapyAiPage extends StatefulWidget {
  const KapyAiPage({
    super.key,
    required this.kapyAi,
    required this.onOpenChat,
    required this.onManageAccounts,
    required this.account,
    this.onNewChat,
    this.onUpgrade,
    this.onFilesToNote,
    this.onOpenNote,
    this.dictation,
    this.now = DateTime.now,
  });

  final KapyAi kapyAi;

  /// The field's mic; none without one.
  final DictationController? dictation;

  /// A chat was opened, or a question asked: show the conversation.
  final VoidCallback onOpenChat;

  /// The model picker's way to the person's own accounts.
  final VoidCallback onManageAccounts;

  /// The S button at the end of the title row, the same one Home shows.
  /// S, which opens Settings; null where the rail has it.
  final Widget? account;

  /// Where the conversation stands beside the chats, as in the regular
  /// layout: New chat, as an icon, starts one there, and the page is the
  /// chats alone, with the conversation's field the only one.
  final VoidCallback? onNewChat;

  /// The page that sells Pro, for Kapy AI Cloud chosen in the picker without
  /// it. Its future ends when that page has closed.
  final Future<void> Function()? onUpgrade;

  /// Puts the files waiting in the field into a note, for the quick options
  /// Add to a note and New note; null offers neither.
  final KapyFilesToNote? onFilesToNote;

  /// Opens a note the files went into.
  final ValueChanged<String>? onOpenNote;

  final DateTime Function() now;

  @override
  State<KapyAiPage> createState() => KapyAiPageState();
}

class KapyAiPageState extends State<KapyAiPage> {
  final _search = TextEditingController();
  final _searchFocus = FocusNode(debugLabel: 'kapy-ai-page-search');
  final _field = TextEditingController();
  final _fieldFocus = FocusNode(debugLabel: 'kapy-ai-page-field');

  /// The files waiting for the question asked here.
  final _attachments = KapyAttachDraft();

  /// Whether the page is a new chat, from New chat, rather than the chats.
  bool _fresh = false;
  bool _picking = false;

  KapyAi get _ai => widget.kapyAi;

  @override
  void initState() {
    super.initState();
    _search.addListener(() => setState(() {}));
    _field.addListener(() => setState(() {}));
    _attachments.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _search.dispose();
    _searchFocus.dispose();
    _field.dispose();
    _fieldFocus.dispose();
    _attachments.dispose();
    super.dispose();
  }

  /// A new chat: the page clears to its one line and the field takes the
  /// keyboard.
  void newChat() {
    _search.clear();
    setState(() {
      _fresh = true;
      _picking = false;
    });
    _fieldFocus.requestFocus();
  }

  /// Back to the chats from a new chat with nothing typed in it, as a tap
  /// on the open Kapy AI tab does; words in the field keep the page.
  void showChats() {
    if (!_fresh || _field.text.isNotEmpty || !_attachments.isEmpty) return;
    _fieldFocus.unfocus();
    setState(() {
      _fresh = false;
      _picking = false;
    });
  }

  void _open(KapyChat chat) {
    _ai.openChat(chat.id);
    widget.onOpenChat();
  }

  void _ask(String text) {
    final question = text.trim();
    if ((question.isEmpty && _attachments.files.isEmpty) ||
        _attachments.adding ||
        _ai.answering) {
      return;
    }
    _field.clear();
    unawaited(widget.dictation?.cancel(_field));
    setState(() {
      _fresh = false;
      _picking = false;
    });
    _ai.newChat();
    unawaited(_ai.ask(question, attached: _attachments.take()));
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
          builder: (context, _) {
            final beside = widget.onNewChat != null;
            final fresh = (_fresh && !beside) || _ai.chats.isEmpty;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _title(palette),
                if (!fresh) _searchField(palette),
                Expanded(
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      if (fresh) _line(palette) else _chats(palette),
                      if (_picking) ...[
                        GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => setState(() => _picking = false),
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                          child: Align(
                            alignment: Alignment.bottomCenter,
                            child: KapyAiPicker(
                              kapyAi: _ai,
                              onPick: (model) {
                                setState(() => _picking = false);
                                _ai.pickModel(model);
                              },
                              onUpgrade: switch (widget.onUpgrade) {
                                final upgrade? => () {
                                  setState(() => _picking = false);
                                  unawaited(
                                    upgradeToCloud(
                                      _ai,
                                      upgrade,
                                      _ai.pickModel,
                                      mounted: () => mounted,
                                    ),
                                  );
                                },
                                null => null,
                              },
                              onManageAccounts: () {
                                setState(() => _picking = false);
                                widget.onManageAccounts();
                              },
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (!beside) _askBox(palette),
              ],
            );
          },
        ),
      ),
    );
  }

  /// The sparkle and the handwritten title, then New chat and the account.
  Widget _title(CalcPalette palette) => PhoneTitleBar(
    // In Home's 44 tall title box, its words a quarter of the way down the
    // room that leaves them, as Notes' are, so the name sits on Notes' and
    // Folders' line.
    title: Semantics(
      header: true,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 44),
        child: Align(
          alignment: const Alignment(-1, -0.5),
          widthFactor: 1,
          heightFactor: 1,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (widget.onNewChat == null) ...[
                SizedBox(
                  width: 26,
                  height: 36,
                  child: Center(
                    child: KapyIcon(
                      KapyIcons.sparklesOutlined,
                      size: 22,
                      color: palette.textHeading,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
              ],
              Flexible(
                child: Text(
                  'Kapy AI',
                  key: const ValueKey('phone-list-title'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: handTitle(
                    size: 30,
                    line: 36,
                    color: palette.textHeading,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
    trailing: [
      if (widget.onNewChat case final onNewChat?)
        KapyAiIconButton(
          key: const ValueKey('kapy-ai-page-new-chat'),
          icon: KapyIcons.chatAddOutlined,
          tooltip: 'New chat',
          extent: 44,
          iconSize: 22,
          onPressed: onNewChat,
        )
      else
        // 36 tall as 2MVR-0 draws it, in a 44 target to a finger.
        GestureDetector(
          key: const ValueKey('kapy-ai-page-new-chat-target'),
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          onTap: newChat,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Material(
              color: palette.controlBackground,
              borderRadius: BorderRadius.circular(AppRadii.control),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                key: const ValueKey('kapy-ai-page-new-chat'),
                onTap: newChat,
                child: SizedBox(
                  height: 36,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        KapyIcon(
                          KapyIcons.messageAddOutlined,
                          size: 18,
                          color: palette.textPrimary,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          'New chat',
                          style: kapyText(15, 20, palette.textPrimary),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ?widget.account,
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
      // The well's own placeholder line, so it is the height and grey
      // Notes' and Folders' are (KAP-462).
      style: SidebarSearchField.phoneLine(palette.textPrimary),
      decoration: InputDecoration.collapsed(
        hintText: 'Search chats',
        hintStyle: SidebarSearchField.phoneLine(palette.textSecondary),
      ),
    ),
  );

  /// A new chat's one line, in the middle of the page.
  Widget _line(CalcPalette palette) => Center(
    key: const ValueKey('kapy-ai-page-new'),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 40),
      child: Text(
        _attachments.isEmpty
            ? 'Ask about anything in your notes'
            : kapyAttachedLine(_attachments),
        textAlign: TextAlign.center,
        style: widget.onNewChat == null
            ? handAccent(palette)
            : kapyText(15, 20, palette.textSecondary),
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
    final open = widget.onNewChat != null && chat.id == _ai.current?.id;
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

  /// The field to ask in, above the bar: the words, then the model and the
  /// send button (2MVR-0).
  Widget _askBox(CalcPalette palette) {
    final canSend =
        (_field.text.trim().isNotEmpty || _attachments.files.isNotEmpty) &&
        !_attachments.adding &&
        !_ai.answering;
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    final quick =
        _attachments.files.isNotEmpty &&
        !_attachments.adding &&
        _field.text.trim().isEmpty;
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 8, 16, keyboard > 0 ? keyboard + 8 : 98),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (quick)
            KapyQuickOptions(
              options: kapyQuickOptions(
                _attachments.files,
                notes: widget.onFilesToNote != null,
              ),
              canAsk: !_ai.answering,
              bottom: 8,
              onPick: (option) => unawaited(
                kapyUseQuickOption(
                  context,
                  option: option,
                  kapyAi: _ai,
                  draft: _attachments,
                  field: _field,
                  focus: _fieldFocus,
                  ask: _ask,
                  toNote: widget.onFilesToNote,
                  onOpen: (id) => widget.onOpenNote?.call(id),
                ),
              ),
            ),
          _askCard(palette, canSend),
        ],
      ),
    );
  }

  Widget _askCard(CalcPalette palette, bool canSend) =>
      // A tap anywhere on the card puts the cursor in its field.
      GestureDetector(
        key: const ValueKey('kapy-ai-page-ask'),
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onTap: _fieldFocus.requestFocus,
        child: DictationArea(
          decoration: kapyCard(palette),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 12, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                KapyAttachChips(kapyAi: _ai, draft: _attachments),
                DictationKeys(
                  dictation: widget.dictation,
                  field: _field,
                  child: TextField(
                    key: const ValueKey('kapy-ai-page-field'),
                    contextMenuBuilder: kapyTextFieldMenu,
                    controller: _field,
                    focusNode: _fieldFocus,
                    minLines: 1,
                    maxLines: 4,
                    textInputAction: TextInputAction.send,
                    onSubmitted: _ask,
                    cursorColor: palette.accent,
                    style: kapyText(15, 20, palette.textPrimary),
                    decoration: InputDecoration.collapsed(
                      hintText: 'Ask Kapy AI',
                      hintStyle: kapyText(15, 20, palette.textTertiary),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Flexible(
                              child: KapyAiModelButton(
                                kapyAi: _ai,
                                open: _picking,
                                fontSize: 13,
                                onPressed: () =>
                                    setState(() => _picking = !_picking),
                              ),
                            ),
                            const SizedBox(width: 4),
                            TouchReach(
                              reach: const EdgeInsets.all(8),
                              child: KapyAttachButton(
                                kapyAi: _ai,
                                draft: _attachments,
                                iconSize: 17,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (widget.dictation case final dictation?) ...[
                      DictationButton(
                        dictation: dictation,
                        field: _field,
                        focus: _fieldFocus,
                        round: true,
                      ),
                      const SizedBox(width: 8),
                    ],
                    Tooltip(
                      message: 'Ask',
                      child: Material(
                        color: canSend
                            ? palette.totalPillBackground
                            : palette.controlBackground,
                        shape: const CircleBorder(),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          key: const ValueKey('kapy-ai-page-send'),
                          onTap: canSend ? () => _ask(_field.text) : null,
                          child: SizedBox.square(
                            dimension: 28,
                            child: Center(
                              child: KapyIcon(
                                KapyIcons.sendRounded,
                                size: 16,
                                color: canSend
                                    ? palette.totalPillText
                                    : palette.textTertiary,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      );
}
