import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../ai/answer_handles.dart';
import '../../ai/answer_markdown.dart';
import '../../ai/follow_ups.dart';
import '../../ai/kapy_ai.dart';
import '../../ai/kapy_chat_records.dart' show chatLeftOutMax;
import '../../ai/kapy_pages.dart' show KapyDraft, draftEditedIn, draftVersions;
import '../../ai/period_scope.dart';
import '../../ai/posts.dart' show withoutAnotherPost;
import '../../core/mobile_data.dart';
import '../../core/phone_keyboard.dart';
import '../../core/platform.dart';
import '../../core/theme.dart';
import '../../core/toast.dart';
import '../../sync/device_name.dart';
import '../billing/trial_offer.dart';
import '../context_menu.dart';
import '../floating_glass.dart';
import '../editor/editor_context_menu.dart' show kapySelectionMenu;
import '../large_text.dart';
import '../kapy_cursor_peek.dart';
import '../../recaps/recap_period.dart';
import '../mobile_data_sheet.dart';
import '../settings_rows.dart' show SettingsPie;
import '../store_rating_scope.dart';
import 'kapy_ai_attach.dart' show KapyAttachedChip;
import '../billing/talk_time_format.dart';
import 'kapy_ai_change.dart';
import 'kapy_ai_draft.dart';
import 'kapy_ai_links.dart';
import 'kapy_ai_markdown.dart';
import 'kapy_ai_memory.dart';
import 'kapy_ai_mentions.dart';
import 'kapy_ai_parts.dart';
import 'kapy_ai_web.dart';

/// Kapy AI's conversation: what a new chat says, the questions and answers,
/// and the notice that holds up a question until it is dealt with.

/// The width a chat's words keep in the large view, centred in the room
/// between the chats and a draft.
const double kapyAiReadingWidth = 576;

/// A chat with nothing in it yet: Kapy, one line, three questions to start
/// from, or what stands in the way of an answer, and the promise about
/// Hidden notes.
class KapyAiEmpty extends StatelessWidget {
  const KapyAiEmpty({
    super.key,
    required this.suggestions,
    required this.onAsk,
    this.menu,
    this.notice,
    this.width,
    this.line = 'Ask about anything in your notes',
  });

  final List<String> suggestions;
  final ValueChanged<String> onAsk;

  /// The one line under Kapy.
  final String line;

  /// Why the chosen way can't answer yet, with the ways on, said before
  /// anything is asked in place of the questions to start from.
  final Widget? notice;

  /// The picker's menu while it is open over this chat.
  final GlobalKey? menu;

  /// The width it keeps, centred, where it has more.
  final double? width;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return LayoutBuilder(
      builder: (context, constraints) => SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(16, 8, 16, 12).add(
          EdgeInsets.symmetric(
            horizontal: switch (width) {
              final width? => math.max(0.0, constraints.maxWidth - width) / 2,
              null => 0.0,
            },
          ),
        ),
        // Kept to the height it is given where it can be, as the keyboard
        // over a phone leaves little: Kapy goes first, then the notice,
        // and only then does it scroll.
        child: _FitColumn(
          room: (constraints.maxHeight - 20).clamp(0, double.infinity),
          children: [
            _Drop(
              order: 0,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(8, 0, 8, 14),
                // The peeking Kapy, its head and paw only: the top of the
                // 136 × 256 pose at 72 px wide.
                child: _ClearOfMenu(
                  menu: menu,
                  child: SizedBox(
                    width: 72,
                    height: 76,
                    child: Image.asset(
                      KapyCursorPeek.assetPath,
                      fit: BoxFit.fitWidth,
                      alignment: Alignment.topCenter,
                      excludeFromSemantics: true,
                    ),
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 18),
              child: Text(
                line,
                key: const ValueKey('kapy-ai-empty-line'),
                textAlign: TextAlign.center,
                style: handAccent(palette),
              ),
            ),
            // Larger text makes the notice tall, and it is the way on, so
            // then it stays and the column scrolls.
            if (notice case final notice? when textEnlarged(context))
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: notice,
              )
            else if (notice case final notice?)
              _Drop(
                order: 1,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: notice,
                ),
              )
            else
              for (final suggestion in suggestions)
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    8,
                    suggestion == suggestions.first ? 0 : 6,
                    8,
                    0,
                  ),
                  child: KapySuggestion(
                    suggestion,
                    onTap: () => onAsk(suggestion),
                  ),
                ),
            Padding(
              padding: const EdgeInsets.only(top: 24),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 1.5),
                    child: KapyIcon(
                      KapyIcons.lockRounded,
                      size: 13,
                      color: palette.textTertiary,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      'Hidden notes are used only while unlocked',
                      style: TextRole.meta.inColor(
                        palette.textTertiary,
                        touch: false,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A column centred in [room], or as tall as its children where that is
/// more. Where they don't fit in [room], the ones a [_Drop] marks are left
/// out, lowest order first, until they do.
class _FitColumn extends MultiChildRenderObjectWidget {
  const _FitColumn({required this.room, super.children});

  final double room;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderFitColumn(room);

  @override
  void updateRenderObject(BuildContext context, _RenderFitColumn renderObject) {
    renderObject.room = room;
  }
}

/// Marks a child of [_FitColumn] that may be left out where room is short.
class _Drop extends ParentDataWidget<_FitParentData> {
  const _Drop({required this.order, required super.child});

  final int order;

  @override
  void applyParentData(RenderObject renderObject) {
    final data = renderObject.parentData! as _FitParentData;
    if (data.drop == order) return;
    data.drop = order;
    renderObject.parent?.markNeedsLayout();
  }

  @override
  Type get debugTypicalAncestorWidgetClass => _FitColumn;
}

class _FitParentData extends ContainerBoxParentData<RenderBox> {
  int? drop;
  bool shown = true;
}

class _RenderFitColumn extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _FitParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _FitParentData> {
  _RenderFitColumn(this._room);

  double _room;
  set room(double value) {
    if (value == _room) return;
    _room = value;
    markNeedsLayout();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _FitParentData) {
      child.parentData = _FitParentData();
    }
  }

  @override
  void performLayout() {
    final width = constraints.maxWidth;
    final loose = BoxConstraints(maxWidth: width);
    var total = 0.0;
    final droppable = <RenderBox>[];
    for (var child = firstChild; child != null; child = childAfter(child)) {
      final data = child.parentData! as _FitParentData;
      child.layout(loose, parentUsesSize: true);
      data.shown = true;
      total += child.size.height;
      if (data.drop != null) droppable.add(child);
    }
    int order(RenderBox child) => (child.parentData! as _FitParentData).drop!;
    droppable.sort((a, b) => order(a).compareTo(order(b)));
    for (final child in droppable) {
      if (total <= _room) break;
      (child.parentData! as _FitParentData).shown = false;
      total -= child.size.height;
    }
    size = constraints.constrain(Size(width, math.max(total, _room)));
    var y = math.max(0.0, (size.height - total) / 2);
    for (var child = firstChild; child != null; child = childAfter(child)) {
      final data = child.parentData! as _FitParentData;
      if (!data.shown) continue;
      data.offset = Offset((width - child.size.width) / 2, y);
      y += child.size.height;
    }
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    for (var child = firstChild; child != null; child = childAfter(child)) {
      final data = child.parentData! as _FitParentData;
      if (data.shown) context.paintChild(child, offset + data.offset);
    }
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    for (var child = lastChild; child != null; child = childBefore(child)) {
      final data = child.parentData! as _FitParentData;
      if (!data.shown) continue;
      final hit = result.addWithPaintOffset(
        offset: data.offset,
        position: position,
        hitTest: (result, transformed) =>
            child!.hitTest(result, position: transformed),
      );
      if (hit) return true;
    }
    return false;
  }

  @override
  void visitChildrenForSemantics(RenderObjectVisitor visitor) {
    for (var child = firstChild; child != null; child = childAfter(child)) {
      if ((child.parentData! as _FitParentData).shown) visitor(child);
    }
  }
}

/// A new chat about a period: what it reads, why a narrower question does
/// better where the period holds more than one answer reads, and three
/// questions to start from, two that fit any period and one about its main
/// topic.
class KapyAiPeriodEmpty extends StatelessWidget {
  const KapyAiPeriodEmpty({
    super.key,
    required this.period,
    required this.read,
    required this.today,
    required this.onAsk,
  });

  final RecapPeriod period;

  /// What the period holds, or null where it cannot be read.
  final KapyPeriodRead? read;
  final DateTime today;
  final ValueChanged<String> onAsk;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final read = this.read;
    final suggestions = kapyPeriodSuggestions(period, today: today, read: read);
    return SingleChildScrollView(
      key: const ValueKey('kapy-ai-period-empty'),
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Ask about ${kapyPeriodName(period, today)}',
            style: TextRole.title.inColor(
              palette.textPrimary,
              weight: AppWeight.regular,
              touch: true,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            read?.reads ??
                'Answers come only from ${period.label}. Hidden notes are '
                    'never used.',
            style: TextRole.body.inColor(palette.textSecondary, touch: false),
          ),
          if (read?.narrower case final line?) ...[
            const SizedBox(height: 6),
            Text(
              line,
              style: TextRole.meta.inColor(palette.textTertiary, touch: false),
            ),
          ],
          const SizedBox(height: 16),
          for (final suggestion in suggestions) ...[
            if (suggestion != suggestions.first) const SizedBox(height: 6),
            KapySuggestion(suggestion, onTap: () => onAsk(suggestion)),
          ],
        ],
      ),
    );
  }
}

/// While the picker's [menu] is open, Kapy is painted only when the menu's
/// top clears the whole head, so the menu never cuts it in two; the paw below
/// the chin may go under the menu. Decided as it paints, when the menu has
/// already been laid out beside it.
class _ClearOfMenu extends SingleChildRenderObjectWidget {
  const _ClearOfMenu({required this.menu, super.child});

  final GlobalKey? menu;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderClearOfMenu()..menu = menu;

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderClearOfMenu renderObject,
  ) => renderObject
    ..menu = menu
    ..markNeedsPaint();
}

class _RenderClearOfMenu extends RenderProxyBox {
  /// Ears to chin: the top 56 px of the 76.
  static const _head = 56.0;

  GlobalKey? menu;

  @override
  void paint(PaintingContext context, Offset offset) {
    final box = menu?.currentContext?.findRenderObject();
    if (box is RenderBox &&
        box.hasSize &&
        localToGlobal(const Offset(0, _head)).dy >
            box.localToGlobal(Offset.zero).dy) {
      return;
    }
    super.paint(context, offset);
  }
}

/// A question to start from, as a full-width row with the sparkle: the one way
/// every Kapy AI surface offers them. A tap asks it in a new chat. A phone's
/// page asks for a [minHeight] that is a touch target.
class KapySuggestion extends StatelessWidget {
  const KapySuggestion(
    this.text, {
    super.key,
    required this.onTap,
    this.minHeight = 34,
  });

  final String text;
  final VoidCallback onTap;
  final double minHeight;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(AppRadii.control),
      side: BorderSide(color: palette.separator),
    );
    return Semantics(
      button: true,
      label: text,
      excludeSemantics: true,
      onTap: onTap,
      child: KeepsKeyboard(
        child: Material(
          type: MaterialType.transparency,
          shape: shape,
          child: InkWell(
            customBorder: shape,
            hoverColor: palette.kapyMenu,
            onTap: onTap,
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: minHeight),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(10, 9, 12, 9),
                child: Row(
                  children: [
                    KapyIcon(
                      KapyIcons.sparklesOutlined,
                      size: 14,
                      color: palette.textSecondary,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        text,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextRole.body.inColor(
                          palette.textSubheading,
                          line: 16,
                          touch: false,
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

/// The chat: each question on the right, each answer under it, and whatever
/// holds up the last question beneath it. Anchored to the bottom, the way a
/// conversation grows.
///
/// [compact] is a phone's sheet resting over the note (M10): larger type, the
/// chat from the top, and each answer without its Copy and source line, which
/// the sheet shows at full height.
/// The note a chat names, while this device can still open it: its title,
/// and whether it is archived, so a source the list beside the page doesn't
/// show says why. Null for a note deleted or hidden since.
typedef KapyNoteOf = ({String title, bool archived})? Function(String noteId);

class KapyAiConversation extends StatefulWidget {
  const KapyAiConversation({
    super.key,
    required this.kapyAi,
    required this.chat,
    required this.noteOf,
    required this.onOpenNote,
    required this.onPickAnother,
    required this.onManageAccounts,
    required this.now,
    this.onSignIn,
    this.onUpgrade,
    this.onAddToNote,
    this.addToNoteTitle,
    this.onEditQuestion,
    this.onFollowUp,
    this.note,
    this.compact = false,
    this.large = false,
    this.onOpenDraft,
    this.shownDraft,
  });

  final bool compact;

  /// In the large view: the words keep [kapyAiReadingWidth], centred, and
  /// the notes an answer read are a row of chips.
  final bool large;

  /// Opens a draft an answer holds, from its card or the line a change by
  /// hand leaves; null leaves the cards closed.
  final KapyOpenDraft? onOpenDraft;

  /// The draft open beside the chat, whose card says so.
  final String? shownDraft;

  /// Asks a next step offered under the latest answer; null offers none.
  final ValueChanged<String>? onFollowUp;

  /// The text of the note the chat asks about, so a list's next step adds
  /// its items to that note rather than to a new one, and leaves out the
  /// lines the note already holds. Null when it asks about no note.
  final String? note;

  /// Puts a question back in the field with its picks, to change and ask
  /// again; null where there is no field to put it in.
  final void Function(
    String text,
    List<KapyMention> mentions,
    List<KapyAttachment> attached,
  )?
  onEditQuestion;

  /// Adds an answer, its Markdown as written, to the open note; null when
  /// no note is open that can take it.
  final bool Function(String answer)? onAddToNote;

  /// The title of the note [onAddToNote] writes into.
  final String? addToNoteTitle;

  final KapyAi kapyAi;
  final KapyChat chat;
  final KapyNoteOf noteOf;
  final ValueChanged<String> onOpenNote;
  final VoidCallback onPickAnother;
  final VoidCallback onManageAccounts;
  final VoidCallback? onSignIn;
  final VoidCallback? onUpgrade;
  final DateTime now;

  @override
  State<KapyAiConversation> createState() => _KapyAiConversationState();
}

class _KapyAiConversationState extends State<KapyAiConversation> {
  final _scroll = _AnchoredScrollController();
  final _lines = _ChatLines();

  /// The newest answer already in the chat, so a screen reader hears each
  /// answer once, as it lands, and not the ones a chat opens with.
  late String? _heard = _latestAnswer(widget.chat);

  static String? _latestAnswer(KapyChat chat) => [
    for (final message in chat.messages)
      if (message.role == KapyRole.assistant) message.id,
  ].lastOrNull;

  @override
  void didUpdateWidget(KapyAiConversation old) {
    super.didUpdateWidget(old);
    final latest = _latestAnswer(chat);
    if (latest == _heard) return;
    _heard = latest;
    if (old.chat.id != chat.id || latest == null) return;
    final at = chat.messages.indexWhere((message) => message.id == latest);
    final answer = chat.messages[at];
    // A draft changed by hand is the person's own, and nothing Kapy AI said.
    if (at > 0 && draftEditedIn(chat.messages[at - 1], answer) != null) return;
    unawaited(
      SemanticsService.sendAnnouncement(
        View.of(context),
        kapySpokenAnswer(answer),
        Directionality.of(context),
      ),
    );
  }

  @override
  void dispose() {
    _scroll.dispose();
    _lines.dispose();
    super.dispose();
  }

  KapyAi get kapyAi => widget.kapyAi;
  KapyChat get chat => widget.chat;
  bool get compact => widget.compact;

  @override
  Widget build(BuildContext context) {
    final pending = kapyAi.pending;
    final last = chat.messages.lastOrNull;
    final streamed = kapyAi.streamed;
    final written = streamed != null && streamed.chatId == chat.id
        ? streamed.text
        : null;
    final waiting =
        pending == null &&
        kapyAi.answering &&
        kapyAi.current?.id == chat.id &&
        (last?.role == KapyRole.user ||
            last?.end == KapyEnd.cut ||
            kapyAi.draft == null) &&
        (written?.isEmpty ?? true);
    final searching = kapyAi.answering && kapyAi.current?.id == chat.id
        ? kapyAi.searching
        : const <KapySearchLine>[];
    final scope = chat.scope;
    final total = scope == null ? null : kapyAi.readPeriod(scope)?.notes;
    final messages = chat.messages;
    final lastQuestion = [
      for (final message in messages)
        if (message.role == KapyRole.user) message.id,
    ].lastOrNull;
    final followUps =
        widget.onFollowUp == null ||
            compact ||
            last == null ||
            pending != null ||
            kapyAi.answering ||
            chat.scope != null ||
            chat.recording != null
        ? const <KapyFollowUp>[]
        : followUpsFor(last, note: widget.note);
    Widget answer(KapyMessage message, {List<Widget> actions = const []}) =>
        _Answer(
          kapyAi: kapyAi,
          message: message,
          sources: kapyAi.linkSources(chat, message),
          media: kapyAi.mediaLines(message),
          source: _source(message),
          period: scope,
          total: total,
          noteOf: widget.noteOf,
          onOpenNote: widget.onOpenNote,
          onAddToNote: widget.onAddToNote,
          addToNoteTitle: widget.addToNoteTitle,
          onSaveAsNote: (answer) => kapyAi.saveAsNote(chat, answer),
          now: widget.now,
          compact: compact,
          actions: actions,
          onOpenDraft: widget.onOpenDraft,
          shownDraft: widget.shownDraft,
          chips: widget.large,
          talked: switch (chat.talked) {
            final talked? when message.id == chat.messages.last.id =>
              'Talked · ${talkTimeLength(talked)}',
            _ => null,
          },
        );
    Widget question(KapyMessage message) => Semantics(
      container: true,
      label: 'You asked',
      child: _Question(
        message.text,
        compact: compact,
        kapyAi: kapyAi,
        mentions: message.mentions,
        attached: message.attached,
        noteOf: widget.noteOf,
        onOpenNote: widget.onOpenNote,
        last: message.id == lastQuestion,
        onEdit: widget.onEditQuestion,
      ),
    );
    // A question nothing answered, as when the card that said why was lost
    // on reopening the chat. The last one still has its answer coming, or
    // its card.
    bool unanswered(int i) => i == messages.length - 1
        ? pending == null && !kapyAi.answering
        : messages[i + 1].role == KapyRole.user;
    // A draft changed by hand: one line for its question and its answer.
    final edits = <int, KapyDraft>{
      for (final (i, message) in messages.indexed)
        if (i + 1 < messages.length)
          i: ?draftEditedIn(message, messages[i + 1]),
    };
    final children = [
      for (final (i, message) in messages.indexed)
        if (edits[i] case final draft?)
          KapyDraftEditedLine(
            key: ValueKey('kapy-ai-draft-edited-${draft.messageId}'),
            title: draft.title,
            version:
                draftVersions(
                  messages,
                  draft.id,
                ).indexWhere((one) => one.messageId == draft.messageId) +
                1,
            onOpen: switch (widget.onOpenDraft) {
              final open? => () => open(draft.id, version: draft.messageId),
              null => null,
            },
          )
        else if (message.role == KapyRole.user)
          switch (kapyAi.memoryNote(message.id)) {
            final memory? => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                question(message),
                const SizedBox(height: 4),
                SelectionContainer.disabled(
                  child: KapyMemoryLine(
                    line: memory.line,
                    hint: memory.hint,
                    onUndo: memory.undone
                        ? null
                        : () => kapyAi.undoMemory(message.id),
                  ),
                ),
              ],
            ),
            null when unanswered(i) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                question(message),
                const SizedBox(height: 4),
                const SelectionContainer.disabled(child: _NoAnswerLine()),
              ],
            ),
            null => question(message),
          }
        // Answers written again follow the first, and show as one answer
        // with its versions.
        else if (!edits.containsKey(i - 1) &&
            (i == 0 || messages[i - 1].role == KapyRole.user))
          Semantics(
            container: true,
            label: 'Kapy AI answered',
            child: _Versions(
              key: ValueKey('kapy-ai-versions-${message.id}'),
              versions: [
                for (final next
                    in messages
                        .skip(i)
                        .takeWhile((next) => next.role == KapyRole.assistant))
                  next,
              ],
              canTryAgain: (latest) => kapyAi.canTryAgain(chat, latest),
              onTryAgain: () => unawaited(kapyAi.tryAgain()),
              answer: answer,
            ),
          ),
      if (followUps.isNotEmpty)
        SelectionContainer.disabled(
          child: _FollowUps(followUps, onAsk: widget.onFollowUp!),
        ),
      if (searching.isNotEmpty && pending == null)
        SelectionContainer.disabled(
          child: KapySearchingLines(searching, compact: compact),
        ),
      if (written != null && written.isNotEmpty && pending == null)
        _Writing(
          written,
          touch: compact ? true : null,
          style: compact
              ? TextRole.body.inColor(
                  context.palette.textPrimary,
                  line: 22,
                  touch: true,
                )
              : null,
        ),
      if (pending != null)
        SelectionContainer.disabled(
          child: Semantics(
            container: true,
            liveRegion: true,
            child: KapyAiNotice(
              kapyAi: kapyAi,
              pending: pending,
              compact: compact,
              onPickAnother: widget.onPickAnother,
              onManageAccounts: widget.onManageAccounts,
              onSignIn: widget.onSignIn,
              onUpgrade: widget.onUpgrade,
            ),
          ),
        ),
      if (waiting && searching.isEmpty)
        SelectionContainer.disabled(
          child: _Thinking(kapyAi.looking ?? kapyAi.working),
        ),
    ];
    // Every word of the chat selects, and copies, as on a page: questions
    // and answers alike. What is not the chat's words (buttons, the sources
    // box, notices, the line under an answer) stays out of a selection.
    final column = SelectionArea(
      contextMenuBuilder: kapySelectionMenu,
      child: SelectionContainer(
        delegate: _lines,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final child in children) ...[
              if (child != children.first) SizedBox(height: compact ? 16 : 18),
              child,
            ],
          ],
        ),
      ),
    );
    if (!compact) {
      return Stack(
        children: [
          Positioned.fill(
            child: SingleChildScrollView(
              controller: _scroll,
              reverse: true,
              padding: widget.large
                  ? const EdgeInsets.fromLTRB(24, 8, 24, 12)
                  : const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: widget.large
                  ? Align(
                      alignment: Alignment.topCenter,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(
                          maxWidth: kapyAiReadingWidth,
                        ),
                        child: column,
                      ),
                    )
                  : column,
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 12,
            child: ListenableBuilder(
              listenable: _scroll,
              builder: (context, _) =>
                  _scroll.hasClients && _scroll.offset > _latestAfter
                  ? Center(child: _Latest(onPressed: _toLatest))
                  : const SizedBox.shrink(),
            ),
          ),
        ],
      );
    }
    const padding = EdgeInsets.fromLTRB(20, 20, 20, 12);
    return LayoutBuilder(
      builder: (context, box) => SingleChildScrollView(
        controller: _scroll,
        reverse: true,
        padding: padding,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: (box.maxHeight - padding.vertical).clamp(
              0,
              double.infinity,
            ),
          ),
          child: Align(alignment: Alignment.topCenter, child: column),
        ),
      ),
    );
  }

  /// How far up a chat is scrolled before Latest offers the way down.
  static const double _latestAfter = 120;

  void _toLatest() => unawaited(
    _scroll.animateTo(
      0,
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeOutCubic,
    ),
  );

  /// The quiet line under an answer: whether it was stopped or cut off, what
  /// wrote it, and for Kapy AI Cloud what it cost: "Kapy AI Cloud · 1
  /// credit". What is left is the composer's ring to say. The device's model and
  /// the person's own accounts cost nothing, so their line names them alone,
  /// and so does a talk's answer, which talk time paid for.
  String? _source(KapyMessage message) {
    final model = message.model;
    if (model == null) return null;
    final ended = switch (message.end) {
      KapyEnd.stopped => 'Stopped',
      KapyEnd.cut => 'Cut off',
      null => null,
    };
    final named = model.sourceLine(thisDeviceWord);
    if (model.kind != KapyModelKind.cloud) {
      return [?ended, named].join(' · ');
    }
    final credits = message.credits ?? 1;
    return [
      ?ended,
      named,
      if (credits > 0) credits == 1 ? '1 credit' : '$credits credits',
    ].join(' · ');
  }
}

/// Copies a chat's words as they read: a line to each question, paragraph
/// and list item, and what sits on one line (a bullet and its item, a
/// table's cells) on one line, a space apart.
class _ChatLines extends StaticSelectionContainerDelegate {
  @override
  SelectedContent? getSelectedContent() {
    final buffer = StringBuffer();
    Rect? last;
    var any = false;
    for (final selectable in selectables) {
      final data = selectable.getSelectedContent();
      if (data == null) continue;
      final box = MatrixUtils.transformRect(
        selectable.getTransformTo(null),
        Offset.zero & selectable.size,
      );
      if (last != null) buffer.write(box.top >= last.bottom - 1 ? '\n' : ' ');
      buffer.write(data.plainText);
      last = box;
      any = true;
    }
    return any ? SelectedContent(plainText: buffer.toString()) : null;
  }
}

/// "No answer", quiet under a question Kapy AI never replied to.
class _NoAnswerLine extends StatelessWidget {
  const _NoAnswerLine();

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.centerRight,
    child: Text(
      'No answer',
      key: const ValueKey('kapy-ai-no-answer'),
      style: TextRole.meta.inColor(context.palette.textTertiary),
    ),
  );
}

class _Question extends StatefulWidget {
  const _Question(
    this.text, {
    required this.compact,
    required this.kapyAi,
    required this.mentions,
    required this.attached,
    required this.noteOf,
    required this.onOpenNote,
    required this.last,
    required this.onEdit,
  });

  final String text;
  final bool compact;

  final KapyAi kapyAi;

  /// What was picked for it to read, shown as chips under it.
  final List<KapyMention> mentions;

  /// The files attached to it, shown as chips under it before the picks.
  final List<KapyAttachment> attached;
  final KapyNoteOf noteOf;
  final ValueChanged<String> onOpenNote;

  /// The chat's latest question, whose Copy and Edit stay in view where
  /// there's no pointer to hover with.
  final bool last;
  final void Function(
    String text,
    List<KapyMention> mentions,
    List<KapyAttachment> attached,
  )?
  onEdit;

  @override
  State<_Question> createState() => _QuestionState();
}

/// A question, and to its left, while the pointer is over it or a key has
/// reached them, Copy and Edit. They take no height, so each question keeps
/// its place above its answer.
class _QuestionState extends State<_Question> {
  bool _hovered = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final bubble = widget.text.isEmpty ? null : _bubble(context);
    final mentions = widget.mentions;
    final attached = widget.attached;
    if (mentions.isEmpty && attached.isEmpty) return bubble!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        if (bubble != null) ...[bubble, const SizedBox(height: 6)],
        Padding(
          padding: const EdgeInsets.only(left: 40),
          child: SelectionContainer.disabled(
            child: Wrap(
              alignment: WrapAlignment.end,
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final file in attached)
                  KapyAttachedChip(kapyAi: widget.kapyAi, file: file),
                for (final mention in mentions)
                  _MentionChip(
                    mention: mention,
                    noteOf: widget.noteOf,
                    onOpenNote: widget.onOpenNote,
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _bubble(BuildContext context) {
    final palette = context.palette;
    final text = widget.text;
    if (widget.compact) {
      return Padding(
        padding: const EdgeInsets.only(left: 40),
        child: Align(
          alignment: Alignment.centerRight,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: palette.hover,
              borderRadius: BorderRadius.circular(20),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Text(
                text,
                style: TextRole.body.inColor(palette.textPrimary, touch: true),
              ),
            ),
          ),
        ),
      );
    }
    final shown = _focused || (AppPlatform.hasPointer ? _hovered : widget.last);
    final edit = widget.onEdit;
    KapyAiIconButton action(
      String name,
      KapyIconData icon,
      String tooltip,
      VoidCallback onPressed,
    ) => KapyAiIconButton(
      key: ValueKey('kapy-ai-question-$name'),
      icon: icon,
      tooltip: tooltip,
      extent: 24,
      iconSize: 14,
      radius: AppRadii.control,
      color: palette.textTertiary,
      onPressed: onPressed,
    );
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          Focus(
            canRequestFocus: false,
            skipTraversal: true,
            onFocusChange: (focused) => setState(() => _focused = focused),
            child: IgnorePointer(
              ignoring: !shown,
              child: Opacity(
                opacity: shown ? 1 : 0,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    action('copy', KapyIcons.copyRounded, 'Copy', () {
                      unawaited(Clipboard.setData(ClipboardData(text: text)));
                      Toast.show(
                        context,
                        'Copied',
                        icon: KapyIcons.copyRounded,
                      );
                    }),
                    if (edit != null)
                      action(
                        'edit',
                        KapyIcons.editOutlined,
                        'Edit and ask again',
                        () => edit(text, widget.mentions, widget.attached),
                      ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(width: 4),
          Flexible(
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: kapyRaisedFill(context),
                borderRadius: BorderRadius.only(
                  topLeft: Radius.circular(AppRadii.card),
                  topRight: Radius.circular(AppRadii.card),
                  bottomLeft: Radius.circular(AppRadii.card),
                  bottomRight: Radius.circular(4),
                ),
                boxShadow: [
                  BoxShadow(color: palette.kapyCardEdge, spreadRadius: 0.5),
                ],
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                child: Text(
                  text,
                  style: TextRole.body.inColor(palette.textPrimary, line: 20),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The next steps under the latest answer, each a question asked in one
/// tap.
class _FollowUps extends StatelessWidget {
  const _FollowUps(this.followUps, {required this.onAsk});

  final List<KapyFollowUp> followUps;
  final ValueChanged<String> onAsk;

  @override
  Widget build(BuildContext context) => Wrap(
    key: const ValueKey('kapy-ai-follow-ups'),
    spacing: 6,
    runSpacing: 6,
    children: [
      for (final followUp in followUps)
        KapyAiButton(followUp.label, onPressed: () => onAsk(followUp.question)),
    ],
  );
}

class _Answer extends StatelessWidget {
  const _Answer({
    required this.kapyAi,
    required this.message,
    required this.sources,
    required this.media,
    required this.source,
    required this.period,
    required this.total,
    required this.noteOf,
    required this.onOpenNote,
    required this.onAddToNote,
    required this.addToNoteTitle,
    required this.onSaveAsNote,
    required this.now,
    required this.compact,
    this.actions = const [],
    this.talked,
    this.onOpenDraft,
    this.shownDraft,
    this.chips = false,
  });

  final KapyAi kapyAi;
  final KapyMessage message;
  final String sources;

  /// The notes it read as a row of chips, as the large view shows them.
  final bool chips;

  /// Opens the draft the answer holds, from its card.
  final KapyOpenDraft? onOpenDraft;

  /// The draft open beside the chat.
  final String? shownDraft;

  /// Under a talk's last answer, that it was a talk and how long it went.
  final String? talked;
  final bool Function(String answer)? onAddToNote;

  /// The note Add to note writes into.
  final String? addToNoteTitle;
  final ({String? noteId, String? refused}) Function(KapyMessage answer)
  onSaveAsNote;

  /// Beside Copy: Try again, and the versions' arrows.
  final List<Widget> actions;

  /// What it looked at beyond each note's words, by note id.
  final Map<String, String> media;

  /// What wrote it, and what it cost.
  final String? source;

  /// The period the chat is about, and how many notes it holds now.
  final RecapPeriod? period;
  final int? total;
  final KapyNoteOf noteOf;
  final ValueChanged<String> onOpenNote;
  final DateTime now;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final source = this.source;
    // An answer about a meeting names its meeting, notes and tasks as links
    // in place of the notes box (V10).
    final links = kapyAi.linksOf(message);
    // Stopped before any words came: only its "Stopped" line.
    final said = message.shown.trim().isNotEmpty;
    final copy = KapyAiIconButton(
      key: const ValueKey('kapy-ai-copy'),
      icon: KapyIcons.copyRounded,
      tooltip: 'Copy',
      extent: 28,
      iconSize: 15,
      radius: AppRadii.control,
      color: palette.textTertiary,
      onPressed: () {
        unawaited(
          Clipboard.setData(
            ClipboardData(text: AnswerHandles.words(message.shown)),
          ),
        );
        Toast.show(context, 'Copied', icon: KapyIcons.copyRounded);
      },
    );
    final add = message.act == null ? onAddToNote : null;
    final title = addToNoteTitle;
    final saves = kapyAi.canSaveAsNote(message);
    void added() {
      if (add!(AnswerHandles.words(message.shown))) {
        Toast.show(
          context,
          'Added to the note',
          icon: KapyIcons.noteAddRounded,
        );
      } else {
        Toast.show(
          context,
          title == null || title.isEmpty
              ? 'Open the note to add this to it'
              : 'Open “$title” to add this to it',
          icon: KapyIcons.noteAddRounded,
        );
      }
    }

    void saved() {
      final (:noteId, :refused) = onSaveAsNote(message);
      if (noteId != null) {
        Toast.show(
          context,
          'Saved as a new note',
          icon: KapyIcons.noteAddRounded,
          action: 'Open',
          onAction: () => onOpenNote(noteId),
        );
      } else if (refused != null) {
        Toast.show(context, refused, isError: true);
      }
    }

    final addToNote = !said || (add == null && !saves)
        ? null
        : Builder(
            builder: (button) => KapyAiIconButton(
              key: const ValueKey('kapy-ai-add-to-note'),
              icon: KapyIcons.noteAddRounded,
              tooltip: add == null
                  ? 'Save as a new note'
                  : saves
                  ? 'Save to a note'
                  : 'Add to note',
              extent: 28,
              iconSize: 15,
              radius: AppRadii.control,
              color: palette.textTertiary,
              onPressed: () async {
                if (add == null) return saved();
                if (!saves) return added();
                final box = button.findRenderObject()! as RenderBox;
                final choice = await showKapyContextMenu<String>(
                  context: button,
                  globalPosition: box.localToGlobal(
                    box.size.bottomLeft(Offset.zero),
                  ),
                  items: kapyMenuItems(
                    (
                      heading: null,
                      groups: [
                        [
                          KapyMenuAction(
                            value: 'add',
                            label: title == null || title.isEmpty
                                ? 'Add to this note'
                                : 'Add to “$title”',
                            icon: KapyIcons.noteAddRounded,
                          ),
                          const KapyMenuAction(
                            value: 'new',
                            label: 'Save as a new note',
                            icon: KapyIcons.noteOutlined,
                          ),
                        ],
                      ],
                    ),
                    key: (value) => 'kapy-ai-add-$value',
                    height: AppPlatform.hasPointer ? 32 : 44,
                  ),
                );
                if (!context.mounted) return;
                switch (choice) {
                  case 'add':
                    added();
                  case 'new':
                    saved();
                }
              },
            ),
          );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (said)
          KapyAiMarkdown(
            // A post's "Another post" line is a row under its draft.
            message.text.contains(' post=')
                ? withoutAnotherPost(message.shown)
                : message.shown,
            sources: sources,
            style: compact
                ? TextRole.reading.inColor(palette.textPrimary, touch: true)
                : null,
            links: links ?? const [],
            onLink: KapyLinkScope.maybeOf(context)?.open,
            noteTitle: kapyAi.linkedNote,
            onOpenNote: onOpenNote,
            picture: kapyAi.answerPicture,
            // A draft the app kept, with its id, is a card that opens it;
            // one without is what it holds, as it was before drafts.
            page: (page) => switch (page.id) {
              final id? => KapyDraftCard(
                page: page,
                shown: id == shownDraft,
                touch: compact ? true : null,
                onOpen: switch (onOpenDraft) {
                  final open? => () => open(id, version: message.id),
                  null => null,
                },
              ),
              null => null,
            },
            media: kapyAi.answerMedia,
            calc: kapyAi.answerCalc,
          ),
        if (message.act == null && KapyWebFooter.shows(kapyAi, message)) ...[
          SizedBox(height: said ? 12 : 0),
          SelectionContainer.disabled(
            child: KapyWebFooter(kapyAi: kapyAi, message: message),
          ),
        ],
        if (message.act != null) ...[
          const SizedBox(height: 10),
          SelectionContainer.disabled(
            child: KapyAiChange(
              kapyAi: kapyAi,
              message: message,
              noteOf: noteOf,
              onOpenNote: onOpenNote,
            ),
          ),
        ] else if (links != null) ...[
          const SizedBox(height: 10),
          SelectionContainer.disabled(
            child: KapyMeetingFooter(
              links: links,
              notesRead: message.read.length,
            ),
          ),
        ] else if (message.read.isNotEmpty) ...[
          const SizedBox(height: 10),
          SelectionContainer.disabled(
            child: _NotesRead(
              message: message,
              chips: chips,
              media: media,
              period: period,
              total: total,
              noteOf: noteOf,
              onOpenNote: onOpenNote,
              now: now,
            ),
          ),
        ] else if (message.leftOut.isNotEmpty) ...[
          const SizedBox(height: 6),
          SelectionContainer.disabled(
            child: Text(
              message.leftOut.take(chatLeftOutMax).join(' '),
              key: const ValueKey('kapy-ai-left-out'),
              style: TextRole.meta.inColor(palette.textTertiary, touch: false),
            ),
          ),
        ],
        if (!compact) ...[
          const SizedBox(height: 10),
          // A note's panel (2KXQ-0) leads with Copy; a period chat (Q5N-0)
          // leads with the model's icon and its line, Copy at the end.
          SelectionContainer.disabled(
            child: Row(
              children: [
                if (period == null) ...[
                  if (said) copy,
                  if (addToNote != null) ...[
                    const SizedBox(width: 2),
                    addToNote,
                  ],
                  for (final action in actions) ...[
                    const SizedBox(width: 2),
                    action,
                  ],
                ],
                if (source != null) ...[
                  if (period == null)
                    const SizedBox(width: 6)
                  else ...[
                    KapyIcon(
                      kapyModelIcon(message.model!.kind),
                      size: 12,
                      color: palette.textTertiary,
                    ),
                    const SizedBox(width: 6),
                  ],
                  Expanded(
                    child: Text(
                      source,
                      key: const ValueKey('kapy-ai-source'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextRole.meta.inColor(palette.textTertiary),
                    ),
                  ),
                ] else if (period != null)
                  const Spacer(),
                if (period != null) ...[
                  const SizedBox(width: 6),
                  ...actions,
                  ?addToNote,
                  if (said) copy,
                ],
              ],
            ),
          ),
        ],
        if (talked case final talked?) ...[
          const SizedBox(height: 8),
          SelectionContainer.disabled(
            child: Row(
              key: const ValueKey('kapy-ai-talked'),
              children: [
                KapyIcon(
                  KapyIcons.callOutlined,
                  size: 12,
                  color: palette.textTertiary,
                ),
                const SizedBox(width: 4),
                Text(
                  talked,
                  style: TextRole.meta.inColor(palette.textTertiary),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

/// An answer and the versions Try again wrote after it, shown one at a time
/// with arrows between them, the latest first. Try again sits beside the
/// latest answer of the chat.
class _Versions extends StatefulWidget {
  const _Versions({
    super.key,
    required this.versions,
    required this.canTryAgain,
    required this.onTryAgain,
    required this.answer,
  });

  final List<KapyMessage> versions;
  final bool Function(KapyMessage latest) canTryAgain;
  final VoidCallback onTryAgain;
  final Widget Function(KapyMessage message, {List<Widget> actions}) answer;

  @override
  State<_Versions> createState() => _VersionsState();
}

class _VersionsState extends State<_Versions> {
  /// The version on screen, or null for the latest.
  int? _shown;

  @override
  void didUpdateWidget(_Versions old) {
    super.didUpdateWidget(old);
    if (old.versions.length != widget.versions.length) _shown = null;
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final versions = widget.versions;
    final at = (_shown ?? versions.length - 1).clamp(0, versions.length - 1);
    KapyAiIconButton button(
      String name,
      KapyIconData icon,
      String tooltip,
      VoidCallback? onPressed,
    ) => KapyAiIconButton(
      key: ValueKey('kapy-ai-$name'),
      icon: icon,
      tooltip: tooltip,
      extent: 28,
      iconSize: 15,
      radius: AppRadii.control,
      color: palette.textTertiary,
      onPressed: onPressed,
    );
    return widget.answer(
      versions[at],
      actions: [
        if (widget.canTryAgain(versions.last))
          button(
            'try-again',
            KapyIcons.refreshRounded,
            'Try again',
            widget.onTryAgain,
          ),
        if (versions.length > 1)
          Semantics(
            container: true,
            label: 'Answer ${at + 1} of ${versions.length}',
            excludeSemantics: true,
            child: Row(
              key: const ValueKey('kapy-ai-versions'),
              mainAxisSize: MainAxisSize.min,
              children: [
                button(
                  'version-back',
                  KapyIcons.chevronLeftRounded,
                  'Earlier answer',
                  at == 0 ? null : () => setState(() => _shown = at - 1),
                ),
                Text(
                  '${at + 1}/${versions.length}',
                  style: TextRole.meta.inColor(palette.textTertiary),
                ),
                button(
                  'version-next',
                  KapyIcons.chevronRightRounded,
                  'Later answer',
                  at == versions.length - 1
                      ? null
                      : () => setState(() => _shown = at + 1),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// "Read 3 of the 7 matching notes", and the three, each opening its note.
/// In a chat about a period, it says the period too: "Read 3 of the 14 notes
/// from 17–23 Nov" where the answer could read any of them, and "Read 12 of
/// the 31 matching notes from November" where its words narrowed them. An
/// answer that searched nothing read the note it was asked about. One that
/// also read the person's recent notes says so: "Read your 8 latest notes",
/// "Read 2 matching notes and your 6 latest". Past [_readShown] notes, as a
/// month's can be, the rest wait under Show all.
class _NotesRead extends StatefulWidget {
  const _NotesRead({
    required this.message,
    required this.chips,
    required this.media,
    required this.period,
    required this.total,
    required this.noteOf,
    required this.onOpenNote,
    required this.now,
  });

  final KapyMessage message;

  /// "Read 3 notes" and a chip for each, in a row, in place of the card.
  final bool chips;
  final Map<String, String> media;
  final RecapPeriod? period;
  final int? total;
  final KapyNoteOf noteOf;
  final ValueChanged<String> onOpenNote;
  final DateTime now;

  @override
  State<_NotesRead> createState() => _NotesReadState();
}

/// The notes an answer's card lists before Show all.
const int _readShown = 6;

class _NotesReadState extends State<_NotesRead> {
  bool _all = false;

  @override
  Widget build(BuildContext context) {
    final message = widget.message;
    final media = widget.media;
    final noteOf = widget.noteOf;
    final now = widget.now;
    final palette = context.palette;
    final read = message.read.length;
    final matching = message.matching < read ? read : message.matching;
    final period = widget.period;
    final total = widget.total;
    final shown = _all || read <= _readShown + 1
        ? message.read
        : message.read.take(_readShown);
    final narrowed = period == null || (total != null && matching < total);
    final kind = narrowed ? 'matching note' : 'note';
    final from = period == null ? '' : ' from ${period.label}';
    final latest = message.latest;
    final found = read - latest;
    final heading = message.looked
        ? (read == 1 ? 'Read 1 note' : 'Read $read notes')
        : latest > 0
        ? (found <= 0
              ? (read == 1
                    ? 'Read your latest note'
                    : 'Read your $read latest notes')
              : 'Read ${found == 1 ? '1 matching note' : '$found matching notes'} '
                    '${latest == 1 ? 'and your latest note' : 'and your $latest latest'}')
        : period == null && message.matching == 0
        ? (read == 1
              ? 'Read the note you asked about'
              : 'Read the $read notes you asked about')
        : read == matching
        ? 'Read the ${matching == 1 ? 'one $kind' : '$matching ${kind}s'}$from'
        : 'Read $read of the $matching ${kind}s$from';
    if (widget.chips) {
      return _chips(heading, shown, read);
    }
    return DecoratedBox(
      decoration: kapyCard(palette),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(4, 6, 4, 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 2, 8, 4),
              child: Text(
                heading,
                style: TextRole.meta.inColor(
                  palette.textTertiary,
                  touch: false,
                ),
              ),
            ),
            for (final note in shown) ...[
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: _NoteRow(
                  // A note deleted or hidden since, here or on the device the
                  // chat synced from, is named as gone rather than opened.
                  note: noteOf(note.noteId),
                  day: kapyDay(note.edited, now),
                  onTap: () => widget.onOpenNote(note.noteId),
                  noteId: note.noteId,
                ),
              ),
              if (media[note.noteId] case final line?)
                Padding(
                  padding: const EdgeInsets.fromLTRB(30, 0, 8, 4),
                  child: Text(
                    line,
                    key: ValueKey('kapy-ai-media-${note.noteId}'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextRole.meta.inColor(
                      palette.textTertiary,
                      touch: false,
                    ),
                  ),
                ),
            ],
            if (shown.length < read)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Material(
                  type: MaterialType.transparency,
                  borderRadius: BorderRadius.circular(AppRadii.control),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    key: const ValueKey('kapy-ai-read-all'),
                    hoverColor: palette.kapyMenu,
                    onTap: () => setState(() => _all = true),
                    child: SizedBox(
                      height: 30,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        child: Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: Text(
                            'Show all $read',
                            style: TextRole.body.inColor(
                              palette.accent,
                              line: 16,
                              touch: false,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            if (message.leftOut.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 6, 8, 2),
                child: Text(
                  message.leftOut.take(chatLeftOutMax).join(' '),
                  key: const ValueKey('kapy-ai-left-out'),
                  style: TextRole.meta.inColor(
                    palette.textTertiary,
                    touch: false,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// The large view's row: the heading, then a chip for each note it read,
  /// with Show all after them, and under the row what it looked at in each
  /// note and what it left out.
  Widget _chips(String heading, Iterable<KapyNoteRef> shown, int read) {
    final palette = context.palette;
    final message = widget.message;
    final meta = TextRole.meta.inColor(palette.textTertiary, touch: false);
    return Column(
      key: const ValueKey('kapy-ai-read-chips'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 6,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Padding(
              padding: const EdgeInsets.only(right: 4),
              child: Text(
                heading,
                style: TextRole.secondary.inColor(
                  palette.textTertiary,
                  touch: false,
                ),
              ),
            ),
            for (final note in shown)
              _NoteChip(
                noteId: note.noteId,
                note: widget.noteOf(note.noteId),
                day: kapyDay(note.edited, widget.now),
                onTap: () => widget.onOpenNote(note.noteId),
              ),
            if (shown.length < read)
              Material(
                type: MaterialType.transparency,
                borderRadius: BorderRadius.circular(13),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  key: const ValueKey('kapy-ai-read-all'),
                  hoverColor: palette.kapyMenu,
                  onTap: () => setState(() => _all = true),
                  child: SizedBox(
                    height: 26,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      child: Center(
                        widthFactor: 1,
                        child: Text(
                          'Show all $read',
                          style: TextRole.secondary.inColor(
                            palette.accent,
                            touch: false,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
        for (final note in shown)
          if (widget.media[note.noteId] case final line?)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                [?widget.noteOf(note.noteId)?.title, line].join(' · '),
                key: ValueKey('kapy-ai-media-${note.noteId}'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: meta,
              ),
            ),
        if (message.leftOut.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              message.leftOut.take(chatLeftOutMax).join(' '),
              key: const ValueKey('kapy-ai-left-out'),
              style: meta,
            ),
          ),
      ],
    );
  }
}

/// A note an answer read, as a chip in the large view's row: its title, and
/// when it was edited in its tooltip. A note deleted or hidden since is
/// named as gone rather than opened.
class _NoteChip extends StatelessWidget {
  const _NoteChip({
    required this.noteId,
    required this.note,
    required this.day,
    required this.onTap,
  });

  final String noteId;
  final ({String title, bool archived})? note;
  final String day;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final title = note?.title;
    final style = TextRole.secondary.inColor(
      title == null ? palette.textTertiary : palette.textSubheading,
      touch: false,
    );
    final chip = Material(
      color: palette.sidebarBackground,
      borderRadius: BorderRadius.circular(13),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: ValueKey('kapy-ai-read-$noteId'),
        hoverColor: palette.kapyMenu,
        onTap: title == null ? null : onTap,
        child: Container(
          height: 26,
          constraints: const BoxConstraints(maxWidth: 240),
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              KapyIcon(
                KapyIcons.noteOutlined,
                size: 13,
                color: palette.textSecondary,
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  title ?? 'Note not available',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: style,
                ),
              ),
              if (note?.archived ?? false) ...[
                const SizedBox(width: 6),
                Text(
                  'Archived',
                  style: TextRole.secondary.inColor(
                    palette.textTertiary,
                    touch: false,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
    return title == null ? chip : Tooltip(message: day, child: chip);
  }
}

/// Latest, over a chat scrolled up to read: back down to its newest words.
/// Glass, as a control floating over the chat is.
class _Latest extends StatelessWidget {
  const _Latest({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return SelectionContainer.disabled(
      child: FloatingGlass(
        role: GlassRole.thick,
        look: GlassLook.of(context),
        child: Material(
          type: MaterialType.transparency,
          shape: const StadiumBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: const ValueKey('kapy-ai-latest'),
            onTap: onPressed,
            child: SizedBox(
              height: 30,
              child: Padding(
                padding: const EdgeInsets.only(left: 10, right: 12),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    KapyIcon(
                      KapyIcons.arrowDownRounded,
                      size: 14,
                      color: palette.textPrimary,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      'Latest',
                      style: TextRole.secondary.inColor(
                        palette.textPrimary,
                        touch: false,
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

/// What a sent question picked: a note opens from it; a note this device
/// can no longer open says so.
class _MentionChip extends StatelessWidget {
  const _MentionChip({
    required this.mention,
    required this.noteOf,
    required this.onOpenNote,
  });

  final KapyMention mention;
  final KapyNoteOf noteOf;
  final ValueChanged<String> onOpenNote;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final note = mention.kind == KapyMentionKind.note;
    final title = note ? noteOf(mention.id)?.title : mention.label;
    return Material(
      color: kapyRaisedFill(context),
      borderRadius: BorderRadius.circular(AppRadii.control),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: ValueKey('kapy-ai-asked-${mention.kind.name}-${mention.id}'),
        onTap: note && title != null ? () => onOpenNote(mention.id) : null,
        child: Container(
          height: 22,
          padding: const EdgeInsets.symmetric(horizontal: 7),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              KapyIcon(
                kapyMentionIcon(mention.kind),
                size: 12,
                color: palette.textSecondary,
              ),
              const SizedBox(width: 5),
              Flexible(
                child: Text(
                  title ?? 'Note not available',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextRole.meta.inColor(
                    title == null
                        ? palette.textTertiary
                        : palette.textSubheading,
                    touch: false,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _NoteRow extends StatelessWidget {
  const _NoteRow({
    required this.note,
    required this.day,
    required this.onTap,
    required this.noteId,
  });

  final ({String title, bool archived})? note;
  final String day;
  final VoidCallback onTap;
  final String noteId;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final title = note?.title;
    return Material(
      type: MaterialType.transparency,
      borderRadius: BorderRadius.circular(AppRadii.control),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: ValueKey('kapy-ai-read-$noteId'),
        hoverColor: palette.kapyMenu,
        onTap: title == null ? null : onTap,
        child: SizedBox(
          height: 30,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(
              children: [
                KapyIcon(
                  KapyIcons.noteOutlined,
                  size: 14,
                  color: palette.textSecondary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Row(
                    children: [
                      Flexible(
                        child: Text(
                          title ?? 'Note not available',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextRole.body.inColor(
                            title == null
                                ? palette.textTertiary
                                : palette.textSubheading,
                            line: 16,
                            touch: false,
                          ),
                        ),
                      ),
                      // After the title, so it isn't read with the date,
                      // which is when the note was last edited.
                      if (note?.archived ?? false) ...[
                        const SizedBox(width: 8),
                        Text(
                          'Archived',
                          style: TextRole.body.inColor(
                            palette.textTertiary,
                            line: 16,
                            touch: false,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  day,
                  style: TextRole.heading.inColor(
                    palette.textTertiary,
                    touch: false,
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

/// The answer while it is being written, let out at an even pace: a model
/// sends its words in bursts, and each burst is shown over the next few
/// frames, faster the more is waiting, so the words flow on rather than
/// jump. Whatever has not closed yet waits ([KapyAiMarkdown.streaming]).
class _Writing extends StatefulWidget {
  const _Writing(this.text, {this.style, this.touch});

  final String text;
  final TextStyle? style;

  /// The phone's sizes for a draft's card; null takes the device's.
  final bool? touch;

  @override
  State<_Writing> createState() => _WritingState();
}

class _WritingState extends State<_Writing>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker = createTicker(_tick);
  var _shown = 0;

  @override
  void initState() {
    super.initState();
    _follow();
  }

  @override
  void didUpdateWidget(_Writing old) {
    super.didUpdateWidget(old);
    if (_shown > widget.text.length) _shown = widget.text.length;
    _follow();
  }

  void _follow() {
    if (_shown < widget.text.length && !_ticker.isActive) {
      unawaited(_ticker.start());
    }
  }

  void _tick(Duration _) {
    final waiting = widget.text.length - _shown;
    if (waiting <= 0) {
      _ticker.stop();
      return;
    }
    setState(() {
      _shown += (waiting * 0.15).ceil().clamp(1, waiting);
      // Never leave half of a character that takes two code units.
      if (_shown < widget.text.length &&
          _shown > 0 &&
          widget.text.codeUnitAt(_shown - 1) >= 0xD800 &&
          widget.text.codeUnitAt(_shown - 1) <= 0xDBFF) {
        _shown += 1;
      }
    });
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: KapyAiMarkdown(
      widget.text.substring(0, _shown),
      key: const ValueKey('kapy-ai-writing'),
      sources: '',
      streaming: true,
      style: widget.style,
      // A draft streams beside the chat, or once opened: here it is a card
      // of one height, so the words before it stay where they are.
      page: (page) =>
          KapyDraftCard(page: page, writing: true, touch: widget.touch),
    ),
  );
}

/// A conversation's scroll, anchored to its end: while it is at the end it
/// stays there as the answer grows, and once the person has scrolled up to
/// read, what they are reading stays where it is.
class _AnchoredScrollController extends ScrollController {
  @override
  ScrollPosition createScrollPosition(
    ScrollPhysics physics,
    ScrollContext context,
    ScrollPosition? oldPosition,
  ) => _AnchoredPosition(
    physics: physics,
    context: context,
    oldPosition: oldPosition,
  );
}

class _AnchoredPosition extends ScrollPositionWithSingleContext {
  _AnchoredPosition({
    required super.physics,
    required super.context,
    super.oldPosition,
  });

  /// Closer to the end than this is at the end.
  static const double _atEnd = 24;

  @override
  bool applyContentDimensions(double minScrollExtent, double maxScrollExtent) {
    // The list is reversed, so the end is 0 and words added at the end move
    // everything above it up by as much as the content grew.
    if (hasContentDimensions &&
        hasPixels &&
        pixels > _atEnd &&
        maxScrollExtent != this.maxScrollExtent &&
        !isScrollingNotifier.value) {
      correctPixels(
        (pixels + maxScrollExtent - this.maxScrollExtent).clamp(
          minScrollExtent,
          maxScrollExtent,
        ),
      );
    }
    return super.applyContentDimensions(minScrollExtent, maxScrollExtent);
  }
}

/// Said while an answer is on its way and nothing of it has arrived yet.
class _Thinking extends StatelessWidget {
  const _Thinking(this.working);

  final String? working;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: Text(
      working ?? 'Reading your notes…',
      key: const ValueKey('kapy-ai-thinking'),
      style: TextRole.meta.inColor(context.palette.textTertiary, line: 18),
    ),
  );
}

/// What a screen reader says as [answer] lands: how it ended, as the line
/// under it says ("Kapy AI answered", "Kapy AI stopped", "Kapy AI was cut
/// off"), then its words as they read on screen: no marks, no list bullets
/// or numbers, a link as its words, a table's cells row by row without its
/// rule. Cut near 300 characters at a word, since the whole answer is there
/// to read on.
String kapySpokenAnswer(KapyMessage answer) {
  final opening = switch (answer.end) {
    KapyEnd.stopped => 'Kapy AI stopped',
    KapyEnd.cut => 'Kapy AI was cut off',
    null => 'Kapy AI answered',
  };
  final lines = <String>[];
  void say(List<AnswerBlock> blocks) {
    for (final block in blocks) {
      switch (block) {
        case AnswerParagraph(:final text) ||
            AnswerHeading(:final text) ||
            AnswerItem(:final text):
          lines.add(plainInline(text));
        case AnswerQuote(:final blocks):
          say(blocks);
        case AnswerCode(:final code):
          lines.add(code);
        case AnswerTable(:final header, :final rows):
          for (final row in [header, ...rows]) {
            lines.add(row.map(plainInline).join(', '));
          }
        case AnswerRule():
          break;
        case AnswerPage() ||
            AnswerChart() ||
            AnswerCalc() ||
            AnswerDiagram() ||
            AnswerPicture():
          say(answerBasicBlocks(block));
      }
    }
  }

  say(answerBlocks(answer.shown));
  final words = [
    for (final line in lines)
      if (line.trim() case final words when words.isNotEmpty)
        RegExp(r'[.!?:;…]$').hasMatch(words) ? words : '$words.',
  ].join(' ').replaceAll(RegExp(r'\s+'), ' ');
  if (words.isEmpty) return opening;
  if (words.length <= _spokenMax) return '$opening. $words';
  final cut = words.lastIndexOf(' ', _spokenMax);
  return '$opening. ${words.substring(0, cut > 0 ? cut : _spokenMax)}…';
}

const int _spokenMax = 300;

/// What holds up the last question (kapy-ai-7/8): a title, why, and the one
/// or two actions that move it on.
class KapyAiNotice extends StatelessWidget {
  const KapyAiNotice({
    super.key,
    required this.kapyAi,
    required this.pending,
    required this.onPickAnother,
    required this.onManageAccounts,
    this.onSignIn,
    this.onUpgrade,
    this.upFront = false,
    this.compact = false,
  });

  final KapyAi kapyAi;
  final KapyPending pending;

  /// In a phone's sheet, where the notice before the first search reads a
  /// size larger.
  final bool compact;

  /// Said in a new chat before anything is asked, so another way to answer
  /// is chosen for the questions to come rather than for one held up.
  final bool upFront;
  final VoidCallback onPickAnother;

  /// Settings › Kapy AI, where a key or an app of the person's own is added.
  final VoidCallback onManageAccounts;

  /// Settings › Account & sync. Null in a build with nobody to sign in as.
  final VoidCallback? onSignIn;

  /// The Pro sheet. Null where there's no plan to show.
  final VoidCallback? onUpgrade;

  @override
  Widget build(BuildContext context) {
    if (pending case final KapyWebSearchAsk ask) {
      return KapyWebSearchNotice(kapyAi: kapyAi, ask: ask, compact: compact);
    }
    final palette = context.palette;
    final ai = kapyAi;
    final device = ai.device.model;
    final word = thisDeviceWord;
    final usable = switch (ai.device.status) {
      DeviceModelStatus.unavailable ||
      DeviceModelStatus.needsSystemFeature => null,
      _ => device,
    };
    KapyAiButton use(KapyModel model, {bool quiet = false}) => KapyAiButton(
      // "On this device" is a description that cannot follow "Use"; Apple
      // Intelligence is the name the sentence above uses, and the row the
      // person would otherwise have picked from.
      model.kind == KapyModelKind.device && model.id != 'apple'
          ? 'Use this device'
          : 'Use ${model.plainLabel}',
      quiet: quiet,
      onPressed: upFront
          ? () => ai.pickModel(model)
          : () => unawaited(ai.answerWith(model)),
    );
    // "On this device" is a description, not a name to put in a sentence.
    String named(KapyModel model, {bool first = false}) =>
        model.kind == KapyModelKind.device && model.id != 'apple'
        ? '${first ? 'This' : 'this'} $word'
        : model.plainLabel;
    final pickAnother = KapyAiButton('Pick another', onPressed: onPickAnother);
    // The first two are the likeliest to work; the rest stay reachable through
    // the picker rather than crowding the card.
    List<KapyAiButton> offersIn(
      List<KapyModel> fallbacks, {
      bool alwaysPick = false,
    }) => [
      for (final other in fallbacks.take(2)) use(other),
      if (alwaysPick || fallbacks.length > 2) pickAnother,
    ];
    final goAhead = KapyAiButton(
      'Go ahead',
      filled: true,
      onPressed: () => unawaited(ai.proceed()),
    );
    final tryAgain = KapyAiButton(
      'Try again',
      onPressed: () => unawaited(ai.proceed()),
    );
    final memories = ai.memories;
    final remembered = memories != null && memories.on
        ? 'What Kapy AI remembers about you goes with your question. When '
              'you tell it something lasting about yourself, it remembers '
              'that and shows you, with Undo.'
        : null;
    final deviceName = device?.id == 'apple'
        ? 'Apple Intelligence'
        : 'the on-device model';
    final (icon, title, lines, actions) = switch (pending) {
      KapyCloudConsent(:final recording, device: final deviceToo) => (
        KapyIcons.cloudRounded,
        'Before the first answer',
        recording
            ? [
                'Kapy AI sends your question and this transcript through Kapy '
                    'cloud, where an AI service answers it. Kapy keeps '
                    'nothing, and it is never used to train AI.',
                ?remembered,
              ]
            : [
                'Kapy AI sends your question and the notes it needs, with '
                    'their pictures, videos and files, through Kapy cloud, '
                    'where an AI service answers it. To find them, it '
                    'searches your notes, to-dos and earlier chats on this '
                    'device and sends what fits, or, if nothing does, your '
                    'latest notes and a short list of the past week’s note '
                    'titles and open tasks, with the names of your notebooks '
                    'and tags. Kapy keeps nothing, and it is never used to '
                    'train AI.',
                ?remembered,
                'Questions with pictures or videos can take more than 1 '
                    'credit.',
                'Kapy AI can change the note you’re in, or one you name, '
                    'when you ask it to. You can undo each change.',
                'Hidden notes are used only while Hidden Notes is open.',
              ],
        [
          goAhead,
          if (usable != null && deviceToo)
            KapyAiButton(
              'Use this device',
              onPressed: () => unawaited(ai.answerWith(usable)),
            ),
        ],
      ),
      KapyAccountConsent(:final account) => (
        kapyAccountIcon(account),
        'Leaves this $word',
        [
          switch (account) {
            KapyAccountKind.codex =>
              'Your question and the notes it reads leave this $word through '
                  'Codex, under your ChatGPT plan. Hidden notes are used only '
                  'while Hidden Notes is open. Turn this off in Settings › '
                  'Kapy AI.',
            KapyAccountKind.claudeCode =>
              'Your question and the notes it reads leave this $word through '
                  'Claude Code. Hidden notes are used only while Hidden Notes '
                  'is open. Turn this off in Settings › Kapy AI.',
            KapyAccountKind.openRouter =>
              'Your question and the notes it reads, with their pictures and '
                  'files, leave this $word through your key. Hidden notes are '
                  'used only while Hidden Notes is open. Turn this off in '
                  'Settings › Kapy AI.',
          },
          ?remembered,
          'Kapy AI can change the note you’re in, or one you name, when you '
              'ask it to. You can undo each change.',
        ],
        [goAhead, pickAnother],
      ),
      KapyWebSearchAsk() => throw StateError('KapyWebSearchNotice draws it'),
      KapyDownloadAsk(:final totalBytes) => (
        KapyIcons.downloadRounded,
        'Download $deviceName first',
        [
          'A one-time ${kapyGigabytes(totalBytes)} GB download. Your question '
              'is answered on this $word as soon as it’s done.',
        ],
        [
          KapyAiButton(
            'Download ${kapyGigabytes(totalBytes)} GB',
            filled: true,
            onPressed: () => unawaited(
              _download(context, ai, name: deviceName, bytes: totalBytes),
            ),
          ),
          KapyAiButton('Not now', onPressed: ai.dismissPending),
        ],
      ),
      KapyDownloading() => (
        KapyIcons.downloadRounded,
        'Getting $deviceName ready',
        [
          'A one-time download. Your question is answered on this $word as '
              'soon as it’s done.',
        ],
        [
          KapyAiButton(
            'Cancel',
            onPressed: () {
              ai.cancelDeviceDownload();
              ai.dismissPending();
            },
          ),
        ],
      ),
      KapyLimitReached(:final resetsAt, :final fallback) => (
        KapyIcons.scheduleRounded,
        'No credits left until ${resetsAt.day} '
            '${kapyMonths[resetsAt.month - 1].substring(0, 3)}',
        [
          // The allowance is the account's own (a trial gets fewer than a
          // subscription), so it is read, never assumed.
          [
            if (ai.cloudUsage case CloudUsage(:final limit))
              'Kapy AI Cloud gives $limit credits a month.'
            else
              'Kapy AI Cloud’s credits for the month are used up.',
            'Until then, ${fallback == null ? 'your accounts' : '${named(fallback)} and your accounts'} '
                'still answer.',
          ].join(' '),
        ],
        [?(fallback == null ? null : use(fallback))],
      ),
      KapyOffline(:final fallback) => (
        KapyIcons.wifiOffRounded,
        'You’re offline',
        [
          [
            '${ai.model.plainLabel} needs a connection.',
            if (fallback != null)
              '${named(fallback, first: true)} answers offline.',
          ].join(' '),
        ],
        [?(fallback == null ? null : use(fallback)), tryAgain],
      ),
      KapyUnreachable(:final model, :final fallbacks) => (
        KapyIcons.cloudOffRounded,
        model.kind == KapyModelKind.openRouter
            ? 'Can’t get an answer with your key right now'
            : 'Can’t reach Kapy AI right now',
        ['It may be busy for a moment. Your question is still here.'],
        [...offersIn(fallbacks), tryAgain],
      ),
      KapyAccountError(:final account, :final fallbacks) => (
        KapyIcons.warningRounded,
        account == KapyAccountKind.openRouter
            ? 'This key was rejected'
            : '${kapyAccountName(account)} is signed out',
        [
          account == KapyAccountKind.openRouter
              ? 'Check the key in Settings.'
              : 'Sign in inside ${kapyAccountName(account)}, then check '
                    'again.',
        ],
        [
          switch (account) {
            KapyAccountKind.openRouter => KapyAiButton(
              'Open Settings',
              onPressed: onManageAccounts,
            ),
            KapyAccountKind.codex => KapyAiButton(
              'Check again',
              onPressed: () => unawaited(_checkThenAnswer(ai.checkCodex)),
            ),
            KapyAccountKind.claudeCode => KapyAiButton(
              'Check again',
              onPressed: () => unawaited(_checkThenAnswer(ai.checkClaudeCode)),
            ),
          },
          ...offersIn(fallbacks, alwaysPick: true),
        ],
      ),
      final KapyCloudLocked locked => _locked(locked, [
        for (final other in locked.fallbacks.take(1)) use(other, quiet: true),
      ]),
      KapyFailed(:final message, :final fallbacks, :final retry) => (
        KapyIcons.warningRounded,
        'Couldn’t answer',
        [message],
        [...offersIn(fallbacks, alwaysPick: !retry), if (retry) tryAgain],
      ),
    };
    final lead = switch (pending) {
      KapyCloudLocked(signIn: true) when onSignIn != null => _signedOutLine(
        ai.accounts,
        upFront: upFront,
      ),
      _ => null,
    };
    final Widget notice = DecoratedBox(
      key: const ValueKey('kapy-ai-notice'),
      decoration: BoxDecoration(
        color: palette.editorBackground,
        border: Border.all(color: palette.separator),
        borderRadius: BorderRadius.circular(AppRadii.surface),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                KapyIcon(icon, size: 15, color: palette.textSecondary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    title,
                    style: TextRole.body.inColor(palette.textPrimary, line: 16),
                  ),
                ),
              ],
            ),
            if (pending case KapyDownloading(:final received, :final total))
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Row(
                  children: [
                    SettingsPie(fraction: total == 0 ? null : received / total),
                    const SizedBox(width: 6),
                    Text(
                      '${kapyGigabytes(received)} of ${kapyGigabytes(total)} GB',
                      style: TextRole.secondary.inColor(
                        palette.textSecondary,
                        line: 18,
                      ),
                    ),
                  ],
                ),
              ),
            for (final line in lines)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  line,
                  style: TextRole.secondary.inColor(
                    palette.textSecondary,
                    line: 18,
                  ),
                ),
              ),
            if (actions.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Wrap(spacing: 8, runSpacing: 8, children: actions),
              ),
          ],
        ),
      ),
    );
    final card = switch (pending) {
      KapyCloudLocked() ||
      KapyUnreachable() ||
      KapyAccountError() ||
      KapyFailed() => HoldsRatingBack(child: notice),
      _ => notice,
    };
    if (lead == null) return card;
    final (line, connect) = lead;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          line,
          key: const ValueKey('kapy-ai-signed-out-line'),
          style: TextRole.body.inColor(palette.textPrimary, line: 21),
        ),
        if (connect)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: KapyAiButton(
                'Connect',
                key: const ValueKey('kapy-ai-connect'),
                onPressed: onManageAccounts,
              ),
            ),
          ),
        const SizedBox(height: 10),
        card,
      ],
    );
  }

  /// Said above the card when nobody is signed in, the way an answer would
  /// be, in a new chat too: the apps this platform lets the person connect,
  /// which answer without Pro, and whether it offers Connect for them. Null
  /// where it offers none, since the card says the rest. [upFront], nothing
  /// has been asked yet.
  static (String, bool)? _signedOutLine(
    List<KapyAccountState> accounts, {
    required bool upFront,
  }) {
    String named(Iterable<KapyAccountState> tools) =>
        tools.map((tool) => kapyAccountName(tool.kind)).join(' or ');
    final tools = [
      for (final account in accounts)
        if (account.kind != KapyAccountKind.openRouter) account,
    ];
    final ready = [
      for (final tool in tools)
        if (tool.enabled && tool.status == KapyAccountStatus.connected) tool,
    ];
    if (ready.isNotEmpty) {
      return (
        '${named(ready)} can answer ${upFront ? 'without Pro' : 'this now'}. '
            'Switch to '
            '${ready.length == 1 ? 'it' : 'one'} below.',
        false,
      );
    }
    if (tools.isEmpty) return null;
    return (
      '${named(tools)} can answer without Pro. Connect '
          '${tools.length == 1 ? 'it' : 'one'} to ask now.',
      true,
    );
  }

  /// Kapy AI Cloud won't answer yet: what the person can do about it, and
  /// [offers] of what answers instead. Signing in comes first, or upgrading
  /// when there is nothing to sign in to, as the one filled button. Every other
  /// way, their own AI account (which works on any plan) included, is quiet.
  (KapyIconData, String, List<String>, List<KapyAiButton>) _locked(
    KapyCloudLocked locked,
    List<KapyAiButton> offers,
  ) {
    final signIn = locked.signIn ? onSignIn : null;
    final upgrade = locked.upgrade ? onUpgrade : null;
    final trialDays = signIn != null && upgrade != null
        ? kapyAi.newAccountTrialDays
        : null;
    final (title, line) = switch ((signIn != null, upgrade != null)) {
      (true, true) => (
        'Kapy AI Cloud is part of Pro',
        'Sign in if you have Pro, or upgrade. You can also use your own AI '
            'account.',
      ),
      (false, true) => (
        'Kapy AI Cloud is part of Pro',
        'Upgrade to get answers from it. You can also use your own AI '
            'account.',
      ),
      (true, false) => (
        'Sign in to use Kapy AI Cloud',
        'You’re signed out on this $thisDeviceWord. Sign in again, or use '
            'your own AI account.',
      ),
      (false, false) => (
        'Kapy AI Cloud is part of Pro',
        'Use your own AI account to get answers here.',
      ),
    };
    return (
      KapyIcons.cloudRounded,
      title,
      [line, if (trialDays != null) newAccountTrialLine(trialDays)],
      [
        if (signIn != null)
          KapyAiButton('Sign in', filled: true, onPressed: signIn),
        if (upgrade != null)
          KapyAiButton(
            'Upgrade',
            filled: signIn == null,
            quiet: signIn != null,
            onPressed: upgrade,
          ),
        KapyAiButton(
          'Use your own account',
          quiet: true,
          onPressed: onManageAccounts,
        ),
        ...offers,
      ],
    );
  }

  /// Check again: looks for the tool once more, then answers the question
  /// it held up.
  Future<void> _checkThenAnswer(Future<void> Function() check) async {
    await check();
    await kapyAi.proceed();
  }
}

/// Downloads the device model, asking first when that would spend mobile
/// data.
Future<void> _download(
  BuildContext context,
  KapyAi ai, {
  required String name,
  required int bytes,
}) async {
  if (bytes > MobileData.askAboveBytes &&
      await ai.deviceDownloadOnMobileData()) {
    if (!context.mounted) return;
    final choice = await showMobileDataSheet(context, name: name, bytes: bytes);
    if (choice == MobileDataChoice.onWifi) ai.downloadDeviceModelOnWifi();
    if (choice != MobileDataChoice.now) return;
  }
  await ai.proceed();
}
