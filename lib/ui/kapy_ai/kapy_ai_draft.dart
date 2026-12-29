import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../ai/answer_handles.dart';
import '../../ai/answer_markdown.dart';
import '../../ai/kapy_ai.dart';
import '../../ai/kapy_pages.dart';
import '../../ai/posts.dart';
import '../../core/platform.dart';
import '../../core/region_time.dart';
import '../../core/theme.dart';
import '../../core/toast.dart';
import '../context_menu.dart';
import '../editor/editor_context_menu.dart'
    show kapySelectionMenu, kapyTextFieldMenu;
import '../floating_glass.dart';
import 'kapy_ai_links.dart';
import 'kapy_ai_markdown.dart';
import 'kapy_ai_parts.dart';
import 'kapy_ai_post.dart';

/// Drafts: what Kapy AI writes for the person to keep, a ":::page" in an
/// answer. In the chat it is a card of one fixed height; opened, it is the
/// draft drawn as a note, beside the chat in the large view, in the chat's
/// place in the panel, and over everything on a phone, with its versions,
/// Copy, Save as a note and the person's own changes.

/// The composer's hint while a draft is open beside or in place of the
/// chat: a question goes with the draft, and may change it.
const String kapyAiHintBesideDraft = 'Ask, or change this draft';

/// The hint of the field under a draft open over everything on a phone.
const String kapyAiHintOnDraft = 'Ask to change this draft';

/// Where a draft is open.
enum KapyDraftLayout {
  /// Beside the chat in the large view: its versions lead the header, and
  /// × closes it.
  beside,

  /// In the chat's place in the panel beside a note: "Chat" leads the
  /// header back to the chat, and the versions sit under the title.
  panel,

  /// Over everything on a phone, with a field of its own that asks to
  /// change it.
  screen,
}

/// Opens a draft of the chat on screen at its latest version, or at the
/// one the answer [version] holds.
typedef KapyOpenDraft = void Function(String draftId, {String? version});

/// The icon a draft's card shows for what it is.
KapyIconData kapyDraftIcon(KapyDraftKind kind) => switch (kind) {
  KapyDraftKind.document => KapyIcons.editNoteRounded,
  KapyDraftKind.checklist => KapyIcons.checklistRounded,
  KapyDraftKind.table => KapyIcons.tableRounded,
  KapyDraftKind.code => KapyIcons.codeRounded,
};

/// "Writing the draft · 9 lines so far".
String kapyDraftWriting(int lines) =>
    'Writing the draft · ${lines == 1 ? '1 line' : '$lines lines'} so far';

/// A draft's card in the chat: its icon, its title, and what it holds,
/// "Draft · 8 to-dos and a table"; while it is written, "Writing the draft ·
/// 9 lines so far". One height whatever it holds, so nothing under or above
/// it moves as the draft streams or once it is done; only larger text makes
/// it taller, for its two lines. [shown] while the draft is open beside the
/// chat, which the card then says in place of its arrow.
class KapyDraftCard extends StatelessWidget {
  const KapyDraftCard({
    super.key,
    required this.page,
    this.writing = false,
    this.shown = false,
    this.onOpen,
    this.touch,
  });

  final AnswerPage page;
  final bool writing;
  final bool shown;
  final VoidCallback? onOpen;

  /// The phone's sizes, whatever the device; null takes the device's.
  final bool? touch;

  /// The card's height beside a pointer, and on a phone, at the text's
  /// usual size.
  static const double height = 60;
  static const double touchHeight = 62;

  /// The card's height at the text size of [context]: its two lines, as
  /// tall as the text makes them, and the room around them.
  static double heightOf(BuildContext context, {required bool phone}) {
    final scaler = MediaQuery.textScalerOf(context);
    double line(double size, double line) => scaler.scale(size) * line / size;
    final words = phone
        ? line(15, 20) + 2 + line(13, 16)
        : line(14, 18) + 2 + line(12, 16);
    return math.max(phone ? touchHeight : height, 24 + words);
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final phone = touch ?? !AppPlatform.hasPointer;
    final title = page.title.isEmpty ? 'Draft' : plainInline(page.title);
    final line = writing
        ? kapyDraftWriting(draftLineCount(page.blocks))
        : 'Draft · ${draftSize(page.blocks)}';
    final icon = phone ? 38.0 : 36.0;
    final open = onOpen != null && !writing && !shown;
    final card = SizedBox(
      key: ValueKey(
        writing ? 'kapy-ai-draft-writing' : 'kapy-ai-draft-card-${page.id}',
      ),
      height: heightOf(context, phone: phone),
      child: Material(
        color: shown ? palette.controlBackground : palette.cardBackground,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.card),
          side: BorderSide(
            color: shown ? palette.separator : palette.kapyCardEdge,
            width: shown ? 1.5 : 1,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: open ? onOpen : null,
          hoverColor: palette.kapyMenu,
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: phone ? 12 : 14),
            child: Row(
              children: [
                Container(
                  width: icon,
                  height: icon,
                  decoration: BoxDecoration(
                    color: shown
                        ? palette.editorBackground
                        : palette.sidebarBackground,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Center(
                    child: KapyIcon(
                      writing
                          ? KapyIcons.noteOutlined
                          : kapyDraftIcon(draftKind(page.blocks)),
                      size: 18,
                      color: palette.textPrimary,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        key: const ValueKey('kapy-ai-draft-card-title'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: kapyText(
                          phone ? 15 : 14,
                          phone ? 20 : 18,
                          palette.textPrimary,
                          weight: FontWeight.w500,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        line,
                        key: const ValueKey('kapy-ai-draft-card-line'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: kapyText(
                          phone ? 13 : 12,
                          16,
                          palette.textTertiary,
                        ),
                      ),
                    ],
                  ),
                ),
                if (shown) ...[
                  const SizedBox(width: 12),
                  Text(
                    'Shown on the right',
                    style: kapyText(12, 16, palette.textTertiary),
                  ),
                ] else if (open) ...[
                  const SizedBox(width: 8),
                  KapyIcon(
                    KapyIcons.chevronRightRounded,
                    size: phone ? 16 : 14,
                    color: palette.textTertiary,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
    return SelectionContainer.disabled(
      child: Semantics(
        container: true,
        button: open,
        label: '$title. $line',
        excludeSemantics: true,
        child: card,
      ),
    );
  }
}

/// "You changed Packing list · version 3": a draft the person changed by
/// hand, one line in the chat where a question and its answer would be. It
/// opens that version.
class KapyDraftEditedLine extends StatelessWidget {
  const KapyDraftEditedLine({
    super.key,
    required this.title,
    required this.version,
    this.onOpen,
  });

  final String title;
  final int version;
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final words = 'You changed ${plainInline(title)} · version $version';
    return SelectionContainer.disabled(
      child: Align(
        alignment: AlignmentDirectional.centerStart,
        child: Semantics(
          button: onOpen != null,
          label: words,
          excludeSemantics: true,
          child: InkWell(
            borderRadius: BorderRadius.circular(AppRadii.control),
            onTap: onOpen,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  KapyIcon(
                    KapyIcons.editOutlined,
                    size: 13,
                    color: palette.textTertiary,
                  ),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      words,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextRole.meta.inColor(palette.textTertiary),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The note a draft can go into from Save as a note: the one open beside
/// Kapy AI.
typedef KapyDraftNoteBeside = ({String id, String title});

/// A draft open: its header, then the draft drawn as a note, its title,
/// when it last changed, and what it holds, which the person may change in
/// place. Its versions are the answers of the chat that carry it, in order
/// ([draftVersions]); one written by hand or asked for is the next.
///
/// It reads the chat [chatId] from [kapyAi] as it changes, so a version
/// asked for streams in here, behind the chat's fixed card. Every word of
/// it follows the chat's rules for Hidden Notes: a link to a hidden note is
/// its words while Hidden Notes is locked, and Copy and Save as a note keep
/// words only, as they do for an answer.
class KapyDraftView extends StatefulWidget {
  const KapyDraftView({
    super.key,
    required this.kapyAi,
    required this.chatId,
    required this.draftId,
    required this.layout,
    required this.onClose,
    required this.onOpenNote,
    this.noteBeside,
    this.version,
    this.changing = false,
    this.share,
    this.shown,
    this.now = DateTime.now,
  });

  final KapyAi kapyAi;
  final String chatId;
  final String draftId;
  final KapyDraftLayout layout;

  /// Back to the chat: Close beside it, Chat in the panel or on a phone.
  final VoidCallback onClose;
  final ValueChanged<String> onOpenNote;

  /// Where Add to goes; null while no note that can take it is open.
  final KapyDraftNoteBeside? noteBeside;

  /// The answer holding the version to open at; null for the latest.
  final String? version;

  /// Whether the answer being written was asked to change this draft, so
  /// it streams in here.
  final bool changing;

  /// The slot for the one Share's way out of a post (one-share.md, in
  /// lib/ui/share_dialog.dart): its main button for the network, handed
  /// [text], what Copy copies. Only a post fills it; null draws none, and
  /// any other draft has no Share of its own.
  final Widget Function(BuildContext context, String text, PostNetwork network)?
  share;

  /// Where the version on screen is kept for the field beside the draft,
  /// so a question asked there changes the version being looked at.
  final KapyDraftShown? shown;

  final DateTime Function() now;

  @override
  State<KapyDraftView> createState() => _KapyDraftViewState();
}

/// The version a [KapyDraftView] has on screen, as the answer holding it;
/// null for the latest.
class KapyDraftShown {
  String? version;
}

class _KapyDraftViewState extends State<KapyDraftView> {
  /// The answer holding the version on screen; null for the latest. It is
  /// what [KapyDraftView.shown] holds, for a question asked beside it.
  late String? _shownVersion = widget.version;
  String? get _shown => _shownVersion;
  set _shown(String? version) {
    _shownVersion = version;
    widget.shown?.version = version;
  }

  /// How many versions there were when last drawn: a new one shows itself.
  int? _count;

  bool _editing = false;
  final _edit = TextEditingController();
  final _editFocus = FocusNode(debugLabel: 'kapy-ai-draft-edit');

  /// What a phone's own field asks, and whether it asked the answer being
  /// written.
  final _ask = TextEditingController();
  bool _asked = false;

  /// Whether that answer has started: the question shows in the chat a
  /// moment before it does, or before a notice holds it up.
  bool _askedStarted = false;

  KapyAi get _ai => widget.kapyAi;
  bool get _beside => widget.layout == KapyDraftLayout.beside;
  bool get _phone => widget.layout == KapyDraftLayout.screen;

  @override
  void initState() {
    super.initState();
    _ask.addListener(_typed);
    _edit.addListener(_typed);
    _ai.addListener(_followAsked);
    widget.shown?.version = _shown;
  }

  @override
  void didUpdateWidget(KapyDraftView old) {
    super.didUpdateWidget(old);
    if (old.draftId != widget.draftId) {
      _shown = widget.version;
      _count = null;
      _editing = false;
    }
  }

  @override
  void dispose() {
    _ai.removeListener(_followAsked);
    _edit.dispose();
    _editFocus.dispose();
    _ask.dispose();
    super.dispose();
  }

  void _typed() => setState(() {});

  /// Follows a change asked from a phone's own field until its answer is
  /// written. Held up by a notice, such as no credits left or no
  /// connection, it goes back to the chat, where the notice shows.
  void _followAsked() {
    if (!_asked) return;
    if (_ai.pending != null) {
      _asked = _askedStarted = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onClose();
      });
    } else if (_ai.answering) {
      _askedStarted = true;
    } else if (_askedStarted) {
      _asked = _askedStarted = false;
      _writingFor = null;
    }
  }

  KapyChat? get _chat {
    final current = _ai.current;
    if (current?.id == widget.chatId) return current;
    return _ai.chats.where((chat) => chat.id == widget.chatId).firstOrNull;
  }

  /// The draft as it is being written again, while it is: asked to change
  /// it, or a draft of the same title.
  ({String title, String text})? _writing(KapyDraft? latest) {
    final streamed = _ai.streamed;
    if (!_ai.answering ||
        streamed == null ||
        streamed.chatId != widget.chatId) {
      return null;
    }
    final page = draftBeingWritten(streamed.text);
    if (page == null) return null;
    String key(String title) =>
        plainInline(title).toLowerCase().replaceAll(RegExp(r'\s+'), ' ').trim();
    final same =
        latest != null &&
        key(page.title).isNotEmpty &&
        key(page.title) == key(latest.title);
    return widget.changing || _asked || same ? page : null;
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _ai,
    builder: (context, _) {
      final chat = _chat;
      final versions = chat == null
          ? const <KapyDraft>[]
          : draftVersions(chat.messages, widget.draftId);
      if (_count != null && versions.length != _count) _shown = null;
      _count = versions.length;
      final writing = _editing ? null : _writing(versions.lastOrNull);
      if (chat == null || (versions.isEmpty && writing == null)) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) widget.onClose();
        });
        return const SizedBox.shrink();
      }
      final at = versions.indexWhere((draft) => draft.messageId == _shown);
      final index = at < 0 ? versions.length - 1 : at;
      final draft = versions.isEmpty ? null : versions[index];
      final message = draft == null
          ? null
          : chat.messages.firstWhere((m) => m.id == draft.messageId);
      // In the panel it lies on the panel, where the chat was; beside the
      // chat and on a phone it is a page of its own.
      final view = Material(
        key: const ValueKey('kapy-ai-draft'),
        type: widget.layout == KapyDraftLayout.panel
            ? MaterialType.transparency
            : MaterialType.canvas,
        color: widget.layout == KapyDraftLayout.panel
            ? null
            : context.palette.editorBackground,
        child: Focus(
          onKeyEvent: _onKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _header(chat, versions, index, draft, writing: writing != null),
              Expanded(
                child: _body(
                  chat,
                  versions,
                  index,
                  draft,
                  message,
                  writing: writing,
                ),
              ),
              if (_phone && !_editing) _phoneField(chat),
            ],
          ),
        ),
      );
      if (!_phone) return view;
      // On a phone the system's back, a swipe or Android's button, leaves a
      // change by hand first, as Cancel does, and then the draft.
      return PopScope(
        canPop: !_editing,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && _editing) setState(() => _editing = false);
        },
        child: view,
      );
    },
  );

  /// Esc leaves a change by hand without keeping it, and on a phone's
  /// screen goes back to the chat. Beside the chat or in its place, the
  /// panel's Esc closes the draft.
  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.escape) {
      return KeyEventResult.ignored;
    }
    if (_editing) {
      setState(() => _editing = false);
      return KeyEventResult.handled;
    }
    if (_phone) {
      widget.onClose();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  String _changed(KapyMessage message) {
    final at = message.at.toLocal();
    final now = widget.now();
    return DateUtils.isSameDay(at, now) ? clockTime(at) : kapyDay(at, now);
  }

  double get _iconExtent => _phone ? 40 : 30;
  double get _iconSize => _phone ? 19 : 16;

  Widget _header(
    KapyChat chat,
    List<KapyDraft> versions,
    int index,
    KapyDraft? draft, {
    required bool writing,
  }) {
    final palette = context.palette;
    if (_editing) {
      final typed = _edit.text.trim();
      final changed = typed.isNotEmpty && typed != draft?.text.trim();
      return _bar(
        SizedBox(
          key: const ValueKey('kapy-ai-draft-header'),
          height: _beside ? 56 : 48,
          child: Padding(
            padding: EdgeInsets.only(left: _beside ? 20 : 12, right: 12),
            child: Row(
              children: [
                KapyAiButton(
                  'Cancel',
                  key: const ValueKey('kapy-ai-draft-edit-cancel'),
                  quiet: true,
                  onPressed: () => setState(() => _editing = false),
                ),
                const Spacer(),
                KapyAiButton(
                  'Save',
                  key: const ValueKey('kapy-ai-draft-edit-save'),
                  filled: true,
                  onPressed: changed && !_ai.answering
                      ? () => _saveEdit(chat)
                      : null,
                ),
              ],
            ),
          ),
        ),
      );
    }
    final idle = !writing && draft != null;
    final text = draft == null ? '' : AnswerHandles.words(draft.text);
    final network = draft?.network;
    final share = network == null ? null : widget.share;
    final copyIsMain =
        share != null &&
        network == PostNetwork.instagram &&
        !AppPlatform.isMobile;
    final actions = <Widget>[
      if (share != null && idle) ...[
        share(context, text, network!),
        const SizedBox(width: 4),
      ],
      if (!copyIsMain)
        KapyAiIconButton(
          key: const ValueKey('kapy-ai-draft-copy'),
          icon: KapyIcons.copyRounded,
          tooltip: 'Copy',
          extent: _iconExtent,
          iconSize: _iconSize,
          radius: _iconExtent / 2,
          onPressed: idle
              ? () {
                  unawaited(Clipboard.setData(ClipboardData(text: text)));
                  Toast.show(context, 'Copied', icon: KapyIcons.copyRounded);
                }
              : null,
        ),
      KapyAiIconButton(
        key: const ValueKey('kapy-ai-draft-edit'),
        icon: KapyIcons.editOutlined,
        tooltip: 'Change it yourself',
        extent: _iconExtent,
        iconSize: _iconSize,
        radius: _iconExtent / 2,
        onPressed: idle && !_ai.answering ? () => _startEditing(draft) : null,
      ),
      if (share != null)
        Builder(
          builder: (button) => KapyAiIconButton(
            key: const ValueKey('kapy-ai-draft-more'),
            icon: KapyIcons.moreHorizontalRounded,
            tooltip: 'More',
            extent: _iconExtent,
            iconSize: _iconSize,
            radius: _iconExtent / 2,
            onPressed: idle && _ai.canKeepDrafts
                ? () => unawaited(_save(button, chat, draft, post: true))
                : null,
          ),
        )
      else ...[
        const SizedBox(width: 4),
        _SaveButton(
          big: _phone,
          onPressed: idle && _ai.canKeepDrafts
              ? (button) => unawaited(_save(button, chat, draft))
              : null,
        ),
      ],
    ];
    if (_beside) {
      return SizedBox(
        key: const ValueKey('kapy-ai-draft-header'),
        height: 56,
        child: Padding(
          padding: const EdgeInsets.only(left: 20, right: 12),
          child: Row(
            children: [
              _versions(versions, index, writing: writing),
              const Spacer(),
              ...actions,
              const SizedBox(width: 6),
              KapyAiIconButton(
                key: const ValueKey('kapy-ai-draft-close'),
                icon: KapyIcons.closeRounded,
                tooltip: 'Close the draft',
                extent: 30,
                iconSize: 16,
                radius: 15,
                onPressed: widget.onClose,
              ),
            ],
          ),
        ),
      );
    }
    return _bar(
      SizedBox(
        key: const ValueKey('kapy-ai-draft-header'),
        height: 48,
        child: Padding(
          padding: const EdgeInsets.only(left: 8, right: 12),
          child: Row(
            children: [
              Expanded(
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: Semantics(
                    button: true,
                    label: 'Back to the chat',
                    excludeSemantics: true,
                    child: InkWell(
                      key: const ValueKey('kapy-ai-draft-back'),
                      borderRadius: BorderRadius.circular(AppRadii.control),
                      onTap: widget.onClose,
                      child: SizedBox(
                        height: 40,
                        child: Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              KapyIcon(
                                KapyIcons.chevronLeftRounded,
                                size: 20,
                                color: palette.textPrimary,
                              ),
                              const SizedBox(width: 2),
                              Flexible(
                                child: Text(
                                  'Chat',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: kapyText(
                                    _phone ? 16 : 14,
                                    20,
                                    palette.textPrimary,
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
              ),
              ...actions,
            ],
          ),
        ),
      ),
    );
  }

  /// The header in the panel and on a phone, whose words grow with the
  /// person's text size only so far, as the phone's note header does, so
  /// Chat and Save as a note keep to one row.
  Widget _bar(Widget header) => _beside
      ? header
      : MediaQuery.withClampedTextScaling(maxScaleFactor: 1.3, child: header);

  void _startEditing(KapyDraft draft) {
    _edit.value = TextEditingValue(
      text: draft.text,
      selection: TextSelection.collapsed(offset: draft.text.length),
    );
    setState(() => _editing = true);
    _editFocus.requestFocus();
  }

  /// ‹ Version 3 of 3 ›.
  Widget _versions(
    List<KapyDraft> versions,
    int index, {
    required bool writing,
  }) {
    final palette = context.palette;
    final count = versions.length;
    final big = _phone;
    final words = writing
        ? 'Version ${count + 1} of ${count + 1}'
        : 'Version ${index + 1} of $count';
    Widget arrow(String name, KapyIconData icon, String tip, int? to) =>
        KapyAiIconButton(
          key: ValueKey('kapy-ai-draft-$name'),
          icon: icon,
          tooltip: tip,
          extent: big ? 28 : 24,
          iconSize: big ? 15 : 14,
          radius: 12,
          color: palette.textSecondary,
          onPressed: writing || _editing || to == null
              ? null
              : () => setState(() => _shown = versions[to].messageId),
        );
    return Semantics(
      container: true,
      label: words,
      child: Container(
        key: const ValueKey('kapy-ai-draft-versions'),
        height: big ? 32 : 30,
        padding: const EdgeInsets.symmetric(horizontal: 3),
        decoration: BoxDecoration(
          color: palette.sidebarBackground,
          borderRadius: BorderRadius.circular(big ? 16 : 15),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            arrow(
              'version-back',
              KapyIcons.chevronLeftRounded,
              'Earlier version',
              index > 0 ? index - 1 : null,
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: ExcludeSemantics(
                child: Text(
                  words,
                  key: const ValueKey('kapy-ai-draft-version'),
                  style: kapyText(13, 16, palette.textSecondary).copyWith(
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ),
            arrow(
              'version-next',
              KapyIcons.chevronRightRounded,
              'Later version',
              !writing && index < count - 1 ? index + 1 : null,
            ),
          ],
        ),
      ),
    );
  }

  Widget _body(
    KapyChat chat,
    List<KapyDraft> versions,
    int index,
    KapyDraft? draft,
    KapyMessage? message, {
    required ({String title, String text})? writing,
  }) {
    final palette = context.palette;
    final title = writing?.title ?? draft?.title ?? '';
    final meta = writing != null
        ? kapyDraftWriting(
            draftLineCount(answerBlocks(writing.text, streaming: true)),
          )
        : [
            'Draft',
            'changed ${_changed(message!)}',
            if (_beside) 'in this chat',
          ].join(' · ');
    final metaText = Text(
      meta,
      key: const ValueKey('kapy-ai-draft-meta'),
      style: kapyText(13, 18, palette.textTertiary),
    );
    final reading = TextRole.reading.inColor(
      palette.textPrimary,
      touch: _phone ? true : null,
    );
    final Widget content;
    if (_editing) {
      content = TextField(
        key: const ValueKey('kapy-ai-draft-edit-field'),
        controller: _edit,
        focusNode: _editFocus,
        contextMenuBuilder: kapyTextFieldMenu,
        maxLines: null,
        keyboardType: TextInputType.multiline,
        cursorColor: palette.accent,
        style: reading,
        decoration: const InputDecoration.collapsed(hintText: null),
      );
    } else if (writing != null) {
      content = KapyAiMarkdown(
        writing.text,
        key: const ValueKey('kapy-ai-draft-writing-text'),
        sources: '',
        streaming: true,
        style: reading,
      );
    } else if (draft!.network != null) {
      // A post is words that go out as the person's: plain, with what its
      // note doesn't hold marked.
      content = KapyPostText(
        draft.text,
        key: ValueKey('kapy-ai-draft-text-${draft.messageId}'),
        style: reading,
        note: draft.edited ? null : _ai.postNoteText(chat, widget.draftId),
        asked: postAskedOf(chat.messages, widget.draftId),
      );
    } else {
      content = KapyAiMarkdown(
        draft.text,
        key: ValueKey('kapy-ai-draft-text-${draft.messageId}'),
        sources: _ai.linkSources(chat, message!),
        style: reading,
        onLink: KapyLinkScope.maybeOf(context)?.open,
        noteTitle: _ai.linkedNote,
        onOpenNote: widget.onOpenNote,
        picture: _ai.answerPicture,
      );
    }
    final column = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (title.isNotEmpty)
          Semantics(
            header: true,
            child: Text(
              plainInline(title),
              key: const ValueKey('kapy-ai-draft-title'),
              style: kapyText(
                28,
                34,
                palette.textHeading,
                weight: FontWeight.w600,
              ).copyWith(letterSpacing: -0.28),
            ),
          ),
        Padding(
          padding: EdgeInsets.only(
            top: _beside ? 6 : 8,
            bottom: _beside ? 14 : 14,
          ),
          child: _beside
              ? metaText
              : Row(
                  children: [
                    Expanded(child: metaText),
                    const SizedBox(width: 8),
                    _versions(versions, index, writing: writing != null),
                  ],
                ),
        ),
        if (_postOf(versions) case final network?) ...[
          Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: PostNetworkChoice(
              chosen: writing != null ? _writingFor ?? network : network,
              written: {for (final version in versions) ?version.network},
              touch: _phone,
              onPick: writing != null || _editing || _ai.answering
                  ? null
                  : (picked) => _pickNetwork(chat, versions, picked),
            ),
          ),
        ],
        content,
        if (!_editing && writing == null && draft?.network != null)
          ..._postFoot(chat, draft!, message!),
      ],
    );
    // Changed by hand on a phone there is no field under it, so its words
    // end above the screen's foot.
    final foot =
        _phone && _editing && MediaQuery.viewInsetsOf(context).bottom == 0
        ? MediaQuery.paddingOf(context).bottom
        : 0.0;
    return SingleChildScrollView(
      key: const ValueKey('kapy-ai-draft-scroll'),
      padding: _beside
          ? const EdgeInsets.fromLTRB(36, 18, 36, 24)
          : EdgeInsets.fromLTRB(22, 14, 22, 24 + foot),
      child: _editing
          ? column
          : SelectionArea(contextMenuBuilder: kapySelectionMenu, child: column),
    );
  }

  /// The network the version on screen is written for, while the draft is
  /// a post.
  PostNetwork? _postOf(List<KapyDraft> versions) {
    if (versions.isEmpty || versions.first.network == null) return null;
    final at = versions.indexWhere((draft) => draft.messageId == _shown);
    return versions[at < 0 ? versions.length - 1 : at].network ??
        versions.lastWhere((draft) => draft.network != null).network;
  }

  /// The network a version being written is for, picked here.
  PostNetwork? _writingFor;

  /// A network already written shows its version again, free; another
  /// writes the next version for it, counted as any question is.
  void _pickNetwork(
    KapyChat chat,
    List<KapyDraft> versions,
    PostNetwork network,
  ) {
    final written = versions
        .where((draft) => draft.network == network)
        .lastOrNull;
    if (written != null) {
      setState(() => _shown = written.messageId);
      return;
    }
    setState(() {
      _asked = true;
      _askedStarted = false;
      _writingFor = network;
    });
    unawaited(_ai.writePostFor(chat, widget.draftId, network));
  }

  /// Under a post: how long it is, and the quiet row that offers another
  /// post from the same day when the answer named one and every word of it
  /// is the note's.
  List<Widget> _postFoot(KapyChat chat, KapyDraft draft, KapyMessage message) {
    final palette = context.palette;
    final network = draft.network!;
    final words = postWordsOf(AnswerHandles.words(draft.text));
    final count = words.runes.length;
    final size = network == PostNetwork.x || network == PostNetwork.threads
        ? '$count of ${network.limit} characters'
        : draftSize(answerBlocks(draft.text));
    final note = _ai.postNoteText(chat, widget.draftId);
    final label = anotherPostIn(message.text);
    final another = label != null && note != null && tracesTo(label, note)
        ? label
        : null;
    final line = widget.share != null && !AppPlatform.isMobile
        ? postOpenLine(network)
        : null;
    return [
      const SizedBox(height: 14),
      Text(
        size,
        key: const ValueKey('post-size'),
        style: kapyText(12, 16, palette.textTertiary),
      ),
      if (line != null) ...[
        const SizedBox(height: 6),
        Text(
          line,
          key: const ValueKey('post-open-line'),
          style: kapyText(12, 16, palette.textTertiary),
        ),
      ],
      if (another != null) ...[
        const SizedBox(height: 10),
        AnotherPostRow(
          label: another,
          from: _ai.postFromDay(chat, widget.draftId)
              ? 'this day'
              : _ai.postSources(chat, widget.draftId).length > 1
              ? 'these notes'
              : 'this note',
          credit: chat.model.kind == KapyModelKind.cloud,
          onTap: _ai.answering
              ? null
              : () => unawaited(
                  _ai.makeAnotherPost(chat, widget.draftId, another),
                ),
        ),
      ],
    ];
  }

  void _saveEdit(KapyChat chat) {
    if (!_ai.saveDraftEdit(chat, widget.draftId, _edit.text)) return;
    setState(() {
      _editing = false;
      _shown = null;
    });
  }

  Future<void> _save(
    BuildContext button,
    KapyChat chat,
    KapyDraft draft, {
    bool post = false,
  }) async {
    final beside = widget.noteBeside;
    final box = button.findRenderObject()! as RenderBox;
    final choice = await showKapyContextMenu<String>(
      context: button,
      globalPosition: box.localToGlobal(box.size.bottomLeft(Offset.zero)),
      items: kapyMenuItems(
        (
          heading: null,
          groups: [
            [
              KapyMenuAction(
                value: 'new',
                label: post ? 'Save as a note' : 'New note',
                icon: KapyIcons.noteOutlined,
              ),
              if (beside != null)
                KapyMenuAction(
                  value: 'add',
                  label: 'Add to “${beside.title}”',
                  icon: KapyIcons.noteAddRounded,
                ),
            ],
          ],
        ),
        key: (value) => 'kapy-ai-draft-save-$value',
        height: AppPlatform.hasPointer ? 32 : 44,
      ),
    );
    if (!mounted || choice == null) return;
    final adding = choice == 'add' && beside != null;
    final (:noteId, :refused, :undo) = adding
        ? _ai.addDraftToNote(chat, draft.id, draft.messageId, beside.id)
        : _ai.saveDraftAsNote(chat, draft.id, draft.messageId);
    if (refused != null) {
      Toast.show(context, refused, isError: true);
      return;
    }
    if (noteId == null) return;
    // Undo may come after the draft has closed.
    final overlay = Overlay.of(context, rootOverlay: true);
    void undone() {
      if (undo == null || undo()) return;
      Toast.showOn(
        overlay,
        'This can’t be undone here any more, because the note has changed '
        'since.',
        isError: true,
      );
    }

    if (adding) {
      Toast.show(
        context,
        'Added to “${beside.title}”',
        icon: KapyIcons.noteAddRounded,
        action: undo == null ? null : 'Undo',
        onAction: undo == null ? null : undone,
      );
    } else {
      Toast.show(
        context,
        'Saved as a new note',
        icon: KapyIcons.noteAddRounded,
        action: 'Open',
        onAction: () => widget.onOpenNote(noteId),
        secondAction: undo == null ? null : 'Undo',
        onSecondAction: undo == null ? null : undone,
      );
    }
  }

  /// A phone's own field under the draft, floating over its foot: what it
  /// asks goes with the draft, and changes it. It sits just above the
  /// keyboard while that is up, and otherwise clear of the system's bar.
  Widget _phoneField(KapyChat chat) {
    final palette = context.palette;
    final canSend = _ask.text.trim().isNotEmpty && !_ai.answering;
    final keyboard = MediaQuery.viewInsetsOf(context).bottom > 0;
    final foot = math.max(30.0, MediaQuery.paddingOf(context).bottom);
    return Padding(
      padding: EdgeInsets.fromLTRB(10, 8, 10, keyboard ? 8 : foot),
      child: FloatingGlass(
        key: const ValueKey('kapy-ai-draft-field-card'),
        role: GlassRole.thick,
        look: GlassLook.of(context),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 56),
          child: Padding(
            padding: const EdgeInsets.only(left: 18, right: 10),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    key: const ValueKey('kapy-ai-draft-field'),
                    controller: _ask,
                    contextMenuBuilder: kapyTextFieldMenu,
                    minLines: 1,
                    maxLines: 3,
                    cursorColor: palette.accent,
                    textInputAction: TextInputAction.send,
                    onSubmitted: (_) => _send(chat),
                    style: TextRole.body.inColor(
                      palette.textPrimary,
                      touch: true,
                    ),
                    decoration: InputDecoration.collapsed(
                      hintText: kapyAiHintOnDraft,
                      hintStyle: TextRole.body.inColor(
                        palette.textTertiary,
                        touch: true,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Tooltip(
                  message: 'Ask',
                  child: Material(
                    color: canSend
                        ? palette.totalPillBackground
                        : palette.controlBackground,
                    shape: const CircleBorder(),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      key: const ValueKey('kapy-ai-draft-send'),
                      onTap: canSend ? () => _send(chat) : null,
                      child: SizedBox.square(
                        dimension: 36,
                        child: Center(
                          child: KapyIcon(
                            KapyIcons.sendRounded,
                            size: 17,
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
          ),
        ),
      ),
    );
  }

  void _send(KapyChat chat) {
    final words = _ask.text.trim();
    if (words.isEmpty || _ai.answering) return;
    _ask.clear();
    setState(() {
      _asked = true;
      _askedStarted = false;
    });
    unawaited(_ai.askAboutDraft(chat, widget.draftId, words, version: _shown));
  }
}

/// Save as a note ⌄: New note, or Add to the note open beside.
class _SaveButton extends StatelessWidget {
  const _SaveButton({required this.big, required this.onPressed});

  final bool big;
  final void Function(BuildContext button)? onPressed;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final ink = onPressed == null ? palette.textTertiary : palette.textPrimary;
    final height = big ? 36.0 : 30.0;
    return Builder(
      builder: (button) => Material(
        color: palette.controlBackground,
        borderRadius: BorderRadius.circular(height / 2),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: const ValueKey('kapy-ai-draft-save'),
          onTap: switch (onPressed) {
            final pressed? => () => pressed(button),
            null => null,
          },
          child: SizedBox(
            height: height,
            child: Padding(
              padding: EdgeInsets.only(
                left: big ? 14 : 12,
                right: big ? 12 : 10,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'Save as a note',
                    style: kapyText(
                      big ? 15 : 13,
                      big ? 18 : 16,
                      ink,
                      weight: FontWeight.w500,
                    ),
                  ),
                  const SizedBox(width: 6),
                  KapyIcon(
                    KapyIcons.chevronDownRounded,
                    size: big ? 13 : 12,
                    color: palette.textSecondary,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Opens a draft over everything on a phone: the draft, and a field that
/// asks to change it, which stays above the keyboard while the draft
/// scrolls. The chat stays as it was under it, scrolled where it was, for
/// Chat and the system's back to go back to. The future ends when it
/// closes.
Future<void> showKapyDraftScreen(
  BuildContext context, {
  required KapyAi kapyAi,
  required String chatId,
  required String draftId,
  required ValueChanged<String> onOpenNote,
  String? version,
  KapyDraftNoteBeside? noteBeside,
  Widget Function(BuildContext context, String text, PostNetwork network)?
  share,
  DateTime Function() now = DateTime.now,
}) {
  final navigator = Navigator.of(context, rootNavigator: true);
  late final MaterialPageRoute<void> route;
  // Whatever lies over the draft, such as Save as a note's menu, goes with
  // it. Once the draft has gone, as before a toast's Open, nothing does.
  void close() {
    if (!route.isActive) return;
    navigator
      ..popUntil((other) => other == route)
      ..pop();
  }

  route = MaterialPageRoute<void>(
    builder: (context) => Scaffold(
      key: const ValueKey('kapy-ai-draft-screen'),
      backgroundColor: context.palette.editorBackground,
      // The draft makes room for the keyboard itself, so its field knows
      // the keyboard is up.
      resizeToAvoidBottomInset: false,
      body: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: SafeArea(
          bottom: false,
          child: KapyDraftView(
            kapyAi: kapyAi,
            chatId: chatId,
            draftId: draftId,
            version: version,
            layout: KapyDraftLayout.screen,
            noteBeside: noteBeside,
            share: share,
            now: now,
            onClose: close,
            onOpenNote: (id) {
              close();
              onOpenNote(id);
            },
          ),
        ),
      ),
    ),
  );
  return navigator.push(route);
}
