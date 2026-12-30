import '../back_forward.dart';
import '../floating_glass.dart';

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../ai/kapy_ai.dart';
import '../../ai/period_scope.dart';
import '../../ai/posts.dart' show PostNetwork, postSuggestion;
import '../../ai/talk/kapy_talk.dart';
import '../../audio/dictation.dart';
import '../../audio/microphone_settings.dart';
import '../../core/phone_keyboard.dart';
import '../../core/platform.dart';
import '../../core/popup_keyboard.dart';
import '../../core/theme.dart';
import '../../recaps/recap_period.dart';
import '../compact_icon_button.dart';
import '../large_text.dart';
import '../context_menu.dart';
import '../dictation_button.dart';
import '../editor/change_wash.dart';
import '../editor/editor_context_menu.dart';
import '../editor_panes.dart' show NoteDragData, NoteDraggable;
import '../regular_width.dart';
import '../share_dialog.dart' show PostOpenButton;
import '../side_panel.dart';
import '../window_pane.dart';
import '../touch_reach.dart';
import '../touch_sheet.dart';
import 'kapy_ai_attach.dart';
import 'kapy_ai_chats.dart';
import 'kapy_ai_conversation.dart';
import 'kapy_ai_credits.dart';
import 'kapy_ai_draft.dart';
import 'kapy_ai_mentions.dart';
import 'kapy_ai_parts.dart';
import 'kapy_ai_picker.dart';
import 'kapy_ai_quick.dart';
import 'kapy_ai_talk.dart';
import 'kapy_call_strip.dart';

/// A question typed and not sent: its words, files and picks.
typedef _Unsent = ({
  TextEditingValue words,
  KapyAttachDraft files,
  List<KapyMention> mentions,
  RecapPeriod? period,
});

/// Whether the panel is open, which note is open beside it, and the period
/// a chat about one carries in its chip.
///
/// Kept apart from [KapyAi] because it is about this window rather than the
/// chats: closing the panel keeps the chat, and opening it from a note only
/// changes which note is open beside the next question.
class KapyAiPanelController extends ChangeNotifier {
  bool _open = false;
  String? _onScreen;
  String? _setAside;
  RecapPeriod? _period;
  String? _draft;

  bool get isOpen => _open;

  /// The note open beside the panel. Nothing tags it: a question reads it
  /// first when it is about it, and a change goes to it ([KapyAi.ask]).
  /// None while it is set aside ([setAside]).
  String? get onScreen => _onScreen == _setAside ? null : _onScreen;

  /// Leaves the note on screen out of the next questions, until another is
  /// opened: what was shared into Kapy AI is what they are about, whatever
  /// note happens to be open behind.
  void setAside() {
    if (_onScreen == null || _setAside == _onScreen) return;
    _setAside = _onScreen;
    notifyListeners();
  }

  /// The period the next question is about, which it reads instead of every
  /// note, or null for all notes.
  RecapPeriod? get period => _period;

  /// Opens beside [noteId]'s page, about [period], or from nowhere in
  /// particular. A [draft] waits in the composer, for a question asked while
  /// Kapy AI was still answering. With [chats] it opens on the chats, as
  /// Chats above a phone's ask bar does.
  void open({
    String? noteId,
    RecapPeriod? period,
    String? draft,
    bool chats = false,
    bool large = false,
    bool callAside = false,
  }) {
    _large = large || (_open && _large);
    _open = true;
    _callAside = callAside || draft != null || chats;
    _onScreen = noteId;
    _setAside = null;
    _period = period;
    _draft = draft ?? _draft;
    _chats = chats;
    notifyListeners();
  }

  bool _chats = false;
  bool _large = false;

  /// Whether a call with Kapy that goes on stands aside in its strip while
  /// the chats have the panel, rather than having it itself.
  bool get callAside => _callAside;
  bool _callAside = false;

  void setCallAside(bool aside) {
    if (_callAside == aside) return;
    _callAside = aside;
    notifyListeners();
  }

  /// Whether Kapy AI is open in its large view: over the page in a sheet the
  /// size of the window on a computer, and in place of the list and the page
  /// beside a tablet's rail, with the chats at its left and an open draft at
  /// its right.
  bool get isLarge => _open && _large;

  /// The open panel made large: its header's Large view, ⌥⌘J, the menu.
  void enlarge() {
    if (!_open || _large) return;
    _large = true;
    notifyListeners();
  }

  /// Back to the panel from the large view: ⌥⌘J, its header's button, Esc.
  void leaveLarge() {
    if (!isLarge) return;
    _large = false;
    notifyListeners();
  }

  /// Whether the panel should show the chats, once.
  bool takeChats() {
    final chats = _chats;
    _chats = false;
    return chats;
  }

  /// Follows the note on screen, null when none is: a tab, a day or a note
  /// opened from anywhere. [quietly] while the panel is being built.
  void follow(String? noteId, {bool quietly = false}) {
    if (noteId == _onScreen) return;
    _onScreen = noteId;
    _setAside = null;
    if (!quietly) notifyListeners();
  }

  /// Follows the chat on screen: a chat about a period carries its chip,
  /// in place of the note's. [quietly] while the panel is being built.
  void scopeTo(RecapPeriod? period, {bool quietly = false}) {
    if (period == _period) return;
    _period = period;
    if (!quietly) notifyListeners();
  }

  /// What is typed in the composer. The chat keeps it rather than any one
  /// panel, so a question half typed stays as the panel closes and opens
  /// again, and as it moves between a phone's sheet and the panel beside the
  /// note when a foldable folds or opens.
  final composer = TextEditingController();

  /// The composer's focus, kept here with what is typed, so a question being
  /// typed as a foldable folds or opens keeps the keyboard in the panel it
  /// moves to.
  final composerFocus = FocusNode(debugLabel: 'kapy-ai-composer');

  /// The files waiting for the next question, kept with what is typed.
  KapyAttachDraft get attachments => _attachments;
  var _attachments = KapyAttachDraft();

  /// The questions set aside to make way for another, by the chat each was
  /// written in, null for a new one, the latest last. Kept in memory only.
  final _aside = <String?, List<_Unsent>>{};

  /// The chat the composer was last on, null on a new question.
  String? _composingIn;

  /// Whether the composer made way for another question, which takes nothing
  /// back until it has been put away.
  bool _madeWay = false;

  bool get _hasUnsent =>
      composer.text.trim().isNotEmpty ||
      !_attachments.isEmpty ||
      _mentions.isNotEmpty;

  /// Leaves the composer empty, on [chatId]'s chat or on a new question, for
  /// a question of its own: something shared, a recap's Ask, or one the ask
  /// box could not ask yet. What was unsent there waits with its chat, except
  /// one already being written about [keeping] in a new question.
  void setUnsentAside({String? chatId, RecapPeriod? keeping}) {
    if (keeping == null || _composingIn != null || _period != keeping) {
      _keep(_composingIn);
    }
    _composingIn = chatId;
    _madeWay = true;
    notifyListeners();
  }

  /// The composer is on [chatId]'s chat, or on a new question with null. What
  /// was set aside from a chat comes back there. [quietly] while the panel is
  /// being built.
  void turnTo(String? chatId, {bool quietly = false}) {
    final left = _composingIn;
    if (chatId == left) return;
    _composingIn = chatId;
    if (chatId != null) {
      _madeWay = false;
      _bringBack(chatId, from: left, quietly: quietly);
    }
  }

  /// A new question opened: the panel or sheet came up on one, or New chat
  /// was pressed ([byHand]). An empty one takes back what was set aside from
  /// a new question.
  void newQuestion({bool byHand = false, bool quietly = false}) {
    turnTo(null);
    if (byHand) _madeWay = false;
    if (!_madeWay && !_hasUnsent) {
      _bringBack(null, from: null, quietly: quietly);
    }
  }

  void _keep(String? chatId) {
    if (!_hasUnsent) return;
    (_aside[chatId] ??= []).add((
      words: composer.value,
      files: _attachments,
      mentions: takeMentions(),
      period: _period,
    ));
    composer.clear();
    _attachments = KapyAttachDraft();
  }

  /// Puts what was set aside from [chatId] back in the composer, and what is
  /// there now with [from], the chat it was on.
  void _bringBack(
    String? chatId, {
    required String? from,
    required bool quietly,
  }) {
    final waiting = _aside[chatId];
    if (waiting == null || waiting.isEmpty) return;
    final unsent = waiting.removeLast();
    _keep(from);
    composer.value = unsent.words;
    _attachments = unsent.files;
    _mentions
      ..clear()
      ..addAll(unsent.mentions);
    _period = unsent.period;
    if (!quietly) notifyListeners();
  }

  /// The draft for the composer, once. It goes after anything already typed
  /// there, on a line of its own.
  String? takeDraft() {
    final draft = _draft;
    _draft = null;
    return draft;
  }

  void close() {
    if (!_open) return;
    _open = false;
    _large = false;
    _madeWay = false;
    ChangeWash.letGo();
    notifyListeners();
  }

  void toggle({String? noteId}) => _open ? close() : open(noteId: noteId);

  @override
  void dispose() {
    composer.dispose();
    composerFocus.dispose();
    _attachments.dispose();
    for (final unsent in _aside.values.expand((waiting) => waiting)) {
      unsent.files.dispose();
    }
    super.dispose();
  }

  final List<KapyMention> _mentions = [];

  /// What the next question reads: the notes, days and folders picked with
  /// @, Add or a drag. A chat about a period reads only its period, so they
  /// wait until it is left.
  List<KapyMention> get mentions => List.unmodifiable(_mentions);

  /// Adds [mention] to the next question, once, and up to
  /// [KapyMention.perQuestion].
  void mention(KapyMention mention) {
    if (_mentions.contains(mention) ||
        _mentions.length >= KapyMention.perQuestion) {
      return;
    }
    _mentions.add(mention);
    notifyListeners();
  }

  /// A picked item's ✕.
  void unmention(KapyMention mention) {
    if (_mentions.remove(mention)) notifyListeners();
  }

  /// What the question being sent reads, which the next one starts without.
  List<KapyMention> takeMentions() {
    final taken = List.of(_mentions);
    _mentions.clear();
    return taken;
  }

  /// The period chip's ✕: the next question starts a chat about all notes.
  void detachPeriod() => scopeTo(null);

  ({String chatId, String draftId})? _shownDraft;
  String? _shownVersion;

  /// The draft open from [chatId]'s chat, beside it in the large view, in
  /// its place in the panel, or over everything on a phone; null when none
  /// is, or when another chat is on screen.
  String? shownDraft(String? chatId) => switch (_shownDraft) {
    (:final draftId, chatId: final shown) when shown == chatId => draftId,
    _ => null,
  };

  /// Opens [draftId] from [chatId]'s chat at its latest version, or at the
  /// one the answer [version] holds.
  void showDraft(String chatId, String draftId, {String? version}) {
    _shownDraft = (chatId: chatId, draftId: draftId);
    _shownVersion = version;
    notifyListeners();
  }

  /// The answer holding the version the draft opened at; null for its
  /// latest.
  String? get shownVersion => _shownVersion;

  /// Back to the chat.
  void closeDraft() {
    if (_shownDraft == null) return;
    _shownDraft = null;
    _shownVersion = null;
    notifyListeners();
  }
}

/// The large view's columns (Paper a1): the chats at its left, and an open
/// draft at its right.
const double kapyAiLargeChatsWidth = 248;
const double kapyAiLargeDraftWidth = 488;

/// The least the large view's chat keeps beside an open draft; with less
/// room the draft takes the chat's place.
const double _largeChatLeast = 400;

/// The narrowest window whose sheet the large view is drawn on, on a
/// computer: its chats and a chat of [_largeChatLeast], inside its inset.
/// A narrower window keeps the panel, which there already covers the page,
/// and gives the large view back once it is wide enough again. A tablet's
/// large view takes the list's and the note's place instead, never this
/// sheet, and is always drawn.
const double kapyAiLargeLeast =
    kapyAiLargeChatsWidth + _largeChatLeast + 2 * KapyAiLargeSheet.inset;

/// Whether the window that holds [context] is wide enough for the large
/// view's sheet ([kapyAiLargeLeast]).
bool kapyAiLargeFits(BuildContext context) =>
    MediaQuery.sizeOf(context).width >= kapyAiLargeLeast;

/// Set by [KapyAiDock] over its panel while its window is too narrow for
/// the large view's sheet, so the panel stays the panel.
class _LargeHeld extends InheritedWidget {
  const _LargeHeld({required this.held, required super.child});

  final bool held;

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_LargeHeld>()?.held ?? false;

  @override
  bool updateShouldNotify(_LargeHeld old) => old.held != held;
}

/// The panel's width beside the page: a pane of 372 inside its inset from
/// the window's edge (Final M3).
const double kapyAiPanelWidth = 380;

/// Below this window width a side panel no longer fits beside a page of a
/// readable width, and lays over the page instead: the calendar's. Kapy AI's
/// stays beside the page down to [kapyAiTakesPageBelow].
const double kapyAiOverlayBelow = 1180;

/// Below this page width what the panel would leave of the page is a strip
/// narrower than the panel, so the panel takes the page's whole width, with
/// Back to note as the way back. From here up it stands beside the page,
/// which narrows for it, so the note's totals and the toolbar stay in sight.
const double kapyAiTakesPageBelow = 2 * kapyAiPanelWidth;

/// Kapy AI: the header, a chat or the chats, and the composer. The same in
/// the panel beside the page, over it in a narrow window, and on a phone's
/// sheet pulled up to full height.
///
/// Docked, it can be made large ([KapyAiPanelController.isLarge]): the chats
/// always at its left, the chat centred at a width that reads well, and an
/// open draft at its right, each control of the panel still there.
///
/// [compact] is the phone's sheet resting over the note it was opened from
/// (M10): Kapy AI and Close, what it is about, the chat, and one field that
/// asks about the note. It keeps this state, so a question asked or typed
/// there is still there when the sheet is pulled up.
class KapyAiPanel extends StatefulWidget {
  const KapyAiPanel({
    super.key,
    required this.kapyAi,
    required this.controller,
    required this.noteOf,
    required this.onOpenNote,
    required this.onManageAccounts,
    required this.onClose,
    this.onSignIn,
    this.onUpgrade,
    this.now = DateTime.now,
    this.compact = false,
    this.inSheet = false,
    this.largeShortcut,
    this.onExpand,
    this.mentionPlace,
    this.onAddToNote,
    this.addToNoteTitle,
    this.onFilesToNote,
    this.dictation,
    this.onTalk,
    this.onTalkEnded,
    this.onDayCall,
    this.onDayWrite,
    this.addTalkTime,
    this.talkTimeChanges,
    this.offersPost,
  });

  final bool compact;

  /// Starts a talk with Kapy, about the note given when there is one, from
  /// Talk in Ask's slot; null where this device can't talk.
  final ValueChanged<String?>? onTalk;

  /// A talk was ended with End, [saved] when what was said is in Chats. A
  /// phone's sheet folds away here; beside a page the panel shows the chat.
  final void Function({required bool saved})? onTalkEnded;

  /// A call from the day's question again, from its Try again or Call again.
  final VoidCallback? onDayCall;

  /// A call from the day's question put away for its entry, from its Write:
  /// the entry opens with the cursor in it.
  final VoidCallback? onDayWrite;

  /// The way to more talk time as things stand: opens the sheet that sells
  /// it, true once bought time arrived; null where talk time isn't sold to
  /// this account. Asked again whenever [talkTimeChanges] fires, so offers
  /// that load after the panel opened show their way at once.
  final Future<bool> Function()? Function()? addTalkTime;

  /// Fires when what [addTalkTime] answers may have changed.
  final Listenable? talkTimeChanges;

  /// Whether the note [noteId] offers Make a post among the suggestions:
  /// enough words, and no meeting's or hidden note.
  final bool Function(String noteId)? offersPost;

  /// The composer's mic; none without one.
  final DictationController? dictation;

  /// Where the person is, for what @ and Add offer; null offers nothing.
  final KapyMentionPlace Function()? mentionPlace;

  /// The keys of Large view and Back to the panel, for their tooltips.
  final String? largeShortcut;

  /// On a phone's sheet, pulled up to full height or resting. Docked beside
  /// or over the page, on a desktop or a tablet, it is D10's panel.
  final bool inSheet;

  /// Pulls the compact sheet up to full height, for what only it shows: the
  /// model picker a notice offers.
  final VoidCallback? onExpand;

  /// Adds an answer to the note that is open, as Markdown; null when none
  /// that can take it is.
  final bool Function(String answer)? onAddToNote;

  /// The title of the note [onAddToNote] writes into.
  final String? addToNoteTitle;

  /// Puts the files waiting in the composer into a note, for the quick
  /// options Add to a note and New note; null offers neither.
  final KapyFilesToNote? onFilesToNote;

  final KapyAi kapyAi;
  final KapyAiPanelController controller;

  /// A note's title, or null for a note this device cannot open: deleted,
  /// hidden, or never here.
  final KapyNoteOf noteOf;
  final ValueChanged<String> onOpenNote;

  /// Settings › Kapy AI at Your accounts.
  final VoidCallback onManageAccounts;

  /// Kapy AI Cloud's card: sign in, and see Pro. Upgrade's future ends when
  /// the page that sells Pro has closed.
  final VoidCallback? onSignIn;
  final Future<void> Function()? onUpgrade;
  final VoidCallback onClose;
  final DateTime Function() now;

  @override
  State<KapyAiPanel> createState() => _KapyAiPanelState();
}

class _KapyAiPanelState extends State<KapyAiPanel> {
  TextEditingController get _field => widget.controller.composer;
  FocusNode get _fieldFocus => widget.controller.composerFocus;

  /// Holds focus for a click anywhere in the panel, so its Esc reaches here
  /// rather than the note behind it. A click outside a field drops the
  /// field's focus first, so the panel takes it once that has happened. Only
  /// where there is a pointer: on a phone or tablet, taking focus from the
  /// note drops its keyboard.
  final _panelFocus = FocusNode(
    debugLabel: 'kapy-ai-panel',
    skipTraversal: true,
  );
  final _menu = GlobalKey();
  bool _chats = false;
  bool _picking = false;

  /// In the large view, the open chat's title as a field while it is
  /// renamed, and its question while it is deleted.
  final _title = TextEditingController();
  bool _renaming = false;
  bool _deleting = false;

  /// The @ being typed: where it sits in the field, null when none is, and
  /// the one Esc closed, which stays closed.
  int? _at;
  int? _dismissed;
  int _highlighted = 0;
  List<KapyMentionOffer> _offers = const [];

  KapyAi get _ai => widget.kapyAi;

  /// Whether it is the large view: docked, made large, and in a window
  /// wide enough for it.
  bool get _large =>
      widget.controller.isLarge &&
      !widget.inSheet &&
      !widget.compact &&
      !_LargeHeld.of(context);

  /// The chats opened before and after the one on screen in the large view,
  /// for the back and forward gestures, most recent last.
  final _earlier = <String>[];
  final _later = <String>[];
  bool _stepping = false;

  /// Whether the answer being written was asked from an open draft, to
  /// change it: it streams in there, and a notice that holds it up shows
  /// in the chat.
  bool _askedFromDraft = false;

  /// Whether that answer has started: the question shows in the chat a
  /// moment before it does, or before a notice holds it up.
  bool _draftAnswerStarted = false;

  /// The draft open from the chat on screen.
  String? get _shownDraft => widget.controller.shownDraft(_ai.current?.id);

  /// The note Save as a note's Add to goes into: the one open beside, while
  /// it can take it.
  KapyDraftNoteBeside? get _draftNote {
    final id = _noteId;
    if (id == null || widget.onAddToNote == null) return null;
    final note = widget.noteOf(id);
    return note == null ? null : (id: id, title: note.title);
  }

  /// Opens a draft the chat holds: in the chat's place beside a note, and
  /// over everything on a phone, until its Chat goes back.
  void _openDraft(String draftId, {String? version}) {
    final chat = _ai.current;
    if (chat == null) return;
    if (!widget.inSheet && !widget.compact) {
      widget.controller.showDraft(chat.id, draftId, version: version);
      return;
    }
    unawaited(
      showKapyDraftScreen(
        context,
        kapyAi: _ai,
        chatId: chat.id,
        draftId: draftId,
        version: version,
        noteBeside: _draftNote,
        share: _postOut,
        now: widget.now,
        onOpenNote: widget.onOpenNote,
      ),
    );
  }

  /// The version the draft beside the field has on screen.
  final _draftShown = KapyDraftShown();

  /// A post's way out, from the one Share: its main button, beside Copy.
  Widget _postOut(BuildContext context, String text, PostNetwork network) =>
      PostOpenButton(network: network, text: text, phone: AppPlatform.isMobile);

  /// The chat on screen when last looked, so the chip follows another.
  String? _chatId;

  @override
  void initState() {
    super.initState();
    final chat = _ai.current;
    if (chat == null) {
      widget.controller.newQuestion(quietly: true);
    } else {
      widget.controller.turnTo(chat.id, quietly: true);
    }
    _takeDraft();
    _field.addListener(_typed);
    widget.controller.addListener(_takeDraft);
    _chatId = chat?.id;
    // Opened onto a chat about a period from nowhere in particular, the chip
    // is that period's: a question there is about it.
    final controller = widget.controller;
    if (chat != null &&
        controller.onScreen == null &&
        controller.period == null) {
      controller.scopeTo(chat.scope, quietly: true);
    }
    _ai.addListener(_followChat);
    // Asked for rather than autofocused, which yields to whatever already
    // holds focus, and beside a note that is its editor. Esc and typing both
    // need the field. The sheet resting over a note waits for a tap
    // instead, so the keyboard does not cover the note before anyone asks,
    // and so does the panel in the regular layout, beside the note or the
    // chats.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || widget.compact) return;
      if (windowLayout(context) == WindowLayout.regular) return;
      _fieldFocus.requestFocus();
    });
  }

  @override
  void dispose() {
    _ai.removeListener(_followChat);
    widget.controller.removeListener(_takeDraft);
    _field.removeListener(_typed);
    _panelFocus.dispose();
    _title.dispose();
    super.dispose();
  }

  void _typed() => setState(_findMention);

  /// Opens what @ offers while an @ that starts a word sits before the
  /// caret, mid-sentence too, and narrows it to what follows.
  void _findMention() {
    final place = widget.mentionPlace;
    final value = _field.value;
    final caret = value.selection;
    int? at;
    var query = '';
    if (place != null &&
        widget.controller.period == null &&
        caret.isValid &&
        caret.isCollapsed) {
      final before = value.text.substring(0, caret.baseOffset);
      final i = before.lastIndexOf('@');
      if (i >= 0 && (i == 0 || before[i - 1].trim().isEmpty)) {
        query = before.substring(i + 1);
        if (query.length <= 40 &&
            !query.contains('\n') &&
            !query.startsWith(' ')) {
          at = i;
        }
      }
    }
    if (at == null) _dismissed = null;
    if (at != null && at == _dismissed) at = null;
    if (at != _at) _highlighted = 0;
    _at = at;
    if (at == null) {
      _offers = const [];
      return;
    }
    _offers = _offersFor(query, place!());
    if (_offers.isEmpty && query.endsWith(' ')) _at = null;
    _highlighted = _offers.isEmpty
        ? 0
        : _highlighted.clamp(0, _offers.length - 1);
  }

  List<KapyMentionOffer> _offersFor(String query, KapyMentionPlace place) {
    final controller = widget.controller;
    if (controller.mentions.length >= KapyMention.perQuestion) {
      return const [];
    }
    return kapyMentionOffers(query, place, taken: {...controller.mentions});
  }

  /// A pick from @ takes the place of what was typed, so the question still
  /// reads as a sentence.
  void _pickMention(KapyMention mention) {
    widget.controller.mention(mention);
    final at = _at;
    if (at != null) {
      final value = _field.value;
      final end = value.selection.baseOffset;
      final named = '${mention.label} ';
      _field.value = TextEditingValue(
        text: value.text.replaceRange(at, end, named),
        selection: TextSelection.collapsed(offset: at + named.length),
      );
    }
    _fieldFocus.requestFocus();
  }

  /// Add: on a phone, a sheet over the same offers; elsewhere, an @ at the
  /// caret, which opens them above the field.
  Future<void> _add() async {
    final place = widget.mentionPlace;
    if (place == null) return;
    if (widget.inSheet || widget.compact) {
      final picked = await showKapyMentionSheet(
        context,
        (query) => _offersFor(query, place()),
      );
      if (picked != null && mounted) widget.controller.mention(picked);
      return;
    }
    final value = _field.value;
    final caret = value.selection.isValid
        ? value.selection.baseOffset
        : value.text.length;
    final before = value.text.substring(0, caret);
    final at = before.isEmpty || before.endsWith(' ') || before.endsWith('\n')
        ? '@'
        : ' @';
    _field.value = TextEditingValue(
      text: value.text.replaceRange(caret, caret, at),
      selection: TextSelection.collapsed(offset: caret + at.length),
    );
    _fieldFocus.requestFocus();
  }

  /// Another chat on screen, from the chats or a question that started one,
  /// carries its own chip.
  void _followChat() {
    // A post just written opens its draft (KAP-1079).
    if (!_ai.answering) {
      if (_ai.takePostWritten() case final written?
          when written.chatId == _ai.current?.id) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _ai.current?.id == written.chatId) {
            _openDraft(written.draftId);
          }
        });
      }
    }
    if (_askedFromDraft) {
      // A notice that holds up a change asked for shows in the chat.
      if (_ai.pending != null) {
        _askedFromDraft = _draftAnswerStarted = false;
        widget.controller.closeDraft();
      } else if (_ai.answering) {
        _draftAnswerStarted = true;
      } else if (_draftAnswerStarted) {
        _askedFromDraft = _draftAnswerStarted = false;
      }
    }
    final chat = _ai.current;
    widget.controller.turnTo(chat?.id);
    if (chat?.id != _chatId && (_renaming || _deleting)) {
      setState(() => _renaming = _deleting = false);
    }
    if (chat == null || chat.id == _chatId) return;
    if (_large && !_stepping && _chatId != null) {
      _earlier.add(_chatId!);
      _later.clear();
    }
    _chatId = chat.id;
    widget.controller.scopeTo(chat.scope);
  }

  void _takeDraft() {
    if (widget.controller.takeChats() && !_chats) {
      setState(() => _chats = true);
    }
    final draft = widget.controller.takeDraft();
    if (draft == null) return;
    final typed = _field.text.trimRight();
    final text = typed.trim().isEmpty ? draft : '$typed\n$draft';
    _field.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }

  /// Asks [text]. A question from the field empties it; a next step tapped
  /// under an answer ([keepField]) leaves what the person was typing.
  void _ask(String text, {bool keepField = false}) {
    final question = text.trim();
    final draft = widget.controller.attachments;
    final files = keepField ? const <KapyAttachment>[] : draft.files;
    if ((question.isEmpty && files.isEmpty) || draft.adding || _ai.answering) {
      return;
    }
    if (!keepField) {
      _field.clear();
      unawaited(widget.dictation?.cancel(_field));
    }
    setState(() {
      _chats = false;
      _picking = false;
    });
    final period = widget.controller.period;
    // Beside an open draft a question goes with the draft, and may change
    // it. One with files or picks asks as any question does.
    final chat = _ai.current;
    final drafting = keepField ? null : _shownDraft;
    if (chat != null &&
        drafting != null &&
        files.isEmpty &&
        (period != null || widget.controller.mentions.isEmpty)) {
      _askedFromDraft = true;
      _draftAnswerStarted = false;
      unawaited(
        _ai.askAboutDraft(
          chat,
          drafting,
          question,
          version: _draftShown.version,
        ),
      );
      return;
    }
    unawaited(
      _ai.ask(
        question,
        onScreen: period == null ? widget.controller.onScreen : null,
        period: period,
        mentions: period == null ? widget.controller.takeMentions() : const [],
        attached: keepField ? const [] : draft.take(),
      ),
    );
  }

  /// A pick with a question held up answers it with the new model; without
  /// one it only changes what the chat answers with next.
  void _pick(KapyModel model) {
    setState(() => _picking = false);
    if (_ai.pending != null) {
      unawaited(_ai.answerWith(model));
    } else {
      _ai.pickModel(model);
    }
  }

  /// Kapy AI Cloud chosen in the picker without Pro.
  VoidCallback? get _upgradeToCloud => switch (widget.onUpgrade) {
    final upgrade? => () {
      setState(() => _picking = false);
      unawaited(upgradeToCloud(_ai, upgrade, _pick, mounted: () => mounted));
    },
    null => null,
  };

  void _newChat() {
    _ai.newChat();
    if (_ai.inCall) widget.controller.setCallAside(true);
    widget.controller.newQuestion(byHand: true);
    setState(() {
      _chats = false;
      _picking = false;
    });
    _fieldFocus.requestFocus();
  }

  /// Opens a note the answer names. Where the pane covers the page, it
  /// goes first, so the note is in sight.
  void _openNote(String id) {
    if (SidePanelDock.floats(context)) widget.onClose();
    widget.onOpenNote(id);
  }

  /// Esc closes what is on top first: the picker, then an answer being
  /// written, which it stops as Stop does, then an open draft, then the
  /// large view back to the panel, then the panel. While an input method is
  /// composing in the field, Esc is the input method's.
  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.escape) {
      return KeyEventResult.ignored;
    }
    if (_field.value.isComposingRangeValid) {
      return KeyEventResult.skipRemainingHandlers;
    }
    if (_renaming || _deleting) {
      setState(() => _renaming = _deleting = false);
    } else if (_picking) {
      setState(() => _picking = false);
    } else if (_ai.answering) {
      _ai.stopAnswer();
    } else if (_shownDraft != null && !widget.inSheet && !widget.compact) {
      widget.controller.closeDraft();
    } else if (_large) {
      widget.controller.leaveLarge();
    } else {
      widget.onClose();
    }
    return KeyEventResult.handled;
  }

  /// ↵ asks, ⇧↵ starts a new line. On an empty field with the Cloud notice
  /// up, ↵ is its Go ahead, and ↑ takes the last question back.
  KeyEventResult _onFieldKey(FocusNode node, KeyEvent event) {
    if (_at != null && event is! KeyUpEvent) {
      final key = event.logicalKey;
      final count = _offers.length;
      if (count > 0 && key == LogicalKeyboardKey.arrowDown) {
        setState(() => _highlighted = (_highlighted + 1) % count);
        return KeyEventResult.handled;
      }
      if (count > 0 && key == LogicalKeyboardKey.arrowUp) {
        setState(() => _highlighted = (_highlighted - 1 + count) % count);
        return KeyEventResult.handled;
      }
      if (event is KeyDownEvent &&
          count > 0 &&
          (key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.tab) &&
          !HardwareKeyboard.instance.isShiftPressed) {
        _pickMention(_offers[_highlighted].mention);
        return KeyEventResult.handled;
      }
      if (event is KeyDownEvent && key == LogicalKeyboardKey.escape) {
        setState(() {
          _dismissed = _at;
          _at = null;
        });
        return KeyEventResult.handled;
      }
    }
    if (kapyIsPaste(event)) {
      unawaited(_paste());
      return KeyEventResult.handled;
    }
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    // ↑ in an empty field takes the last question back, to change it.
    if (event.logicalKey == LogicalKeyboardKey.arrowUp &&
        _field.text.isEmpty &&
        !_ai.answering) {
      final asked = [
        for (final message in _ai.current?.messages ?? const <KapyMessage>[])
          if (message.role == KapyRole.user) message,
      ].lastOrNull;
      if (asked == null) return KeyEventResult.ignored;
      _edit(asked.text, asked.mentions, asked.attached);
      return KeyEventResult.handled;
    }
    if (event.logicalKey != LogicalKeyboardKey.enter ||
        HardwareKeyboard.instance.isShiftPressed) {
      return KeyEventResult.ignored;
    }
    if (defaultTargetPlatform == TargetPlatform.linux) {
      unawaited(_askOnceTyped());
    } else {
      _askTyped();
    }
    return KeyEventResult.handled;
  }

  /// The clipboard's files or picture wait for the next question; its words
  /// paste as words.
  Future<void> _paste() async {
    final attached = await kapyAttachPaste(
      context,
      _ai,
      widget.controller.attachments,
    );
    if (!attached && mounted) await kapyPasteWords(_field);
  }

  /// On Linux the letter typed just before ↵ reaches the field only once the
  /// engine has heard back about that letter's key, which ↵ can overtake. A
  /// round trip to the engine comes back after it, so ↵ waits for one and
  /// asks the whole question.
  Future<void> _askOnceTyped() async {
    try {
      await SystemChannels.keyboard.invokeMethod<void>('getKeyboardState');
    } on MissingPluginException {
      // No engine to wait for.
    }
    if (mounted) _askTyped();
  }

  void _askTyped() {
    if (_field.text.trim().isEmpty &&
        widget.controller.attachments.isEmpty &&
        _ai.pending is KapyCloudConsent) {
      unawaited(_ai.proceed());
    } else {
      _ask(_field.text);
    }
  }

  @override
  Widget build(BuildContext context) => TapRegion(
    onTapInside: (_) {
      if (!AppPlatform.hasPointer) return;
      FocusManager.instance.applyFocusChangesIfNeeded();
      if (!_panelFocus.hasFocus) _panelFocus.requestFocus();
    },
    child: Focus(
      focusNode: _panelFocus,
      onKeyEvent: _onKey,
      child: BackForwardArea(
        onStep: _stepChats,
        child: KapyAttachDrop(
          kapyAi: _ai,
          draft: widget.controller.attachments,
          enabled: !widget.compact && !widget.inSheet,
          child: _dropsNotes(
            Material(
              key: const ValueKey('kapy-ai-panel'),
              type: MaterialType.transparency,
              child: ListenableBuilder(
                listenable: Listenable.merge([
                  _ai,
                  widget.controller,
                  widget.controller.attachments,
                ]),
                builder: (context, _) {
                  if (_large) return _largeView();
                  if (_talkShown case final talk?) return _talking(talk);
                  final noteId = _noteId;
                  if (widget.compact && noteId != null) return _compact(noteId);
                  final docked = !widget.inSheet;
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _header(),
                      _callStrip(),
                      Expanded(
                        child: Padding(
                          // Docked, everything under the header stops 12 short
                          // of the panel's right and bottom edges, as D10 does.
                          padding: EdgeInsets.only(
                            right: docked ? 12 : 0,
                            bottom: docked ? 12 : 0,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Expanded(
                                child: Stack(
                                  fit: StackFit.expand,
                                  children: [
                                    BackForwardSlide(
                                      child: _chats
                                          ? KapyAiChats(
                                              kapyAi: _ai,
                                              now: widget.now(),
                                              onOpened: () => setState(
                                                () => _chats = false,
                                              ),
                                            )
                                          : _body(),
                                    ),
                                    // The chat fades out under the header
                                    // rather than meeting a line (Liquid
                                    // Glass's scroll edge).
                                    if (docked)
                                      const Positioned(
                                        top: 0,
                                        left: 0,
                                        right: 0,
                                        child: _HeaderEdge(),
                                      ),
                                    if (_picking) ...[
                                      // Closes the picker and leaves the keyboard up.
                                      KeepsKeyboard(
                                        child: GestureDetector(
                                          behavior: HitTestBehavior.opaque,
                                          onTap: () =>
                                              setState(() => _picking = false),
                                        ),
                                      ),
                                      Padding(
                                        padding: const EdgeInsets.fromLTRB(
                                          12,
                                          8,
                                          12,
                                          6,
                                        ),
                                        child: Align(
                                          alignment: Alignment.bottomCenter,
                                          child: KapyAiPicker(
                                            key: _menu,
                                            kapyAi: _ai,
                                            onPick: _pick,
                                            onUpgrade: _upgradeToCloud,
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
                              if (!_chats) _composer(),
                            ],
                          ),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    ),
  );

  /// The talk that has the panel: none while it stands aside.
  KapyTalk? get _talkShown => widget.controller.callAside ? null : _ai.talk;

  /// The call's strip over the chats, while it stands aside for them.
  Widget _callStrip() => ListenableBuilder(
    listenable: _ai,
    builder: (context, _) => switch (_ai.talk) {
      final talk? when _ai.inCall && widget.controller.callAside =>
        KapyCallStrip(
          talk: talk,
          onShow: () => widget.controller.setCallAside(false),
          onEnd: _ai.hangUp,
        ),
      _ => const SizedBox.shrink(),
    },
  );

  /// A talk in the panel's place (V2, V6): beside a page under the panel's
  /// header, on a phone's sheet on its own.
  Widget _talking(KapyTalk talk) {
    final noteId = _ai.talkNoteId;
    final sheet = widget.inSheet || widget.compact;
    final view = ListenableBuilder(
      listenable: widget.talkTimeChanges ?? const _Never(),
      builder: (context, _) => _talkView(talk, noteId, sheet: sheet),
    );
    if (sheet) return view;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _header(),
        Expanded(child: view),
      ],
    );
  }

  Widget _talkView(KapyTalk talk, String? noteId, {required bool sheet}) =>
      KapyTalkView(
        kapyAi: _ai,
        talk: talk,
        about: noteId == null ? null : widget.noteOf(noteId)?.title,
        noteOf: widget.noteOf,
        onOpenNote: _openNote,
        onType: () {
          if (talk.opening == TalkOpening.day) {
            _ai.closeTalk();
            widget.onTalkEnded?.call(saved: false);
            widget.onDayWrite?.call();
            return;
          }
          if (talk.stopped == null) {
            // Only End ends a call: it goes on in its strip, the mic off.
            talk.mute(true);
            _ai.openTalkChat();
            widget.controller.setCallAside(true);
          } else {
            _ai.closeTalk();
          }
          _fieldFocus.requestFocus();
        },
        onEnd: () {
          final saved = talk.lines.any((line) => line.answerId != null);
          _ai.closeTalk();
          widget.onTalkEnded?.call(saved: saved);
        },
        onWayOn: (way) => talk.opening == TalkOpening.day
            ? _dayCallWayOn(way)
            : _talkWayOn(way, noteId),
        header: sheet,
        canAddTime: widget.addTalkTime?.call() != null,
      );

  void _dayCallWayOn(KapyTalkWayOn way) {
    switch (way) {
      case KapyTalkWayOn.again || KapyTalkWayOn.newTalk:
        widget.onDayCall?.call();
      case KapyTalkWayOn.addTime:
        unawaited(() async {
          final added = await widget.addTalkTime?.call()?.call() ?? false;
          if (added && mounted) widget.onDayCall?.call();
        }());
      case KapyTalkWayOn.settings || KapyTalkWayOn.pro || KapyTalkWayOn.signIn:
        _talkWayOn(way, null);
    }
  }

  /// The large view (KAP-1068, Paper a1): the chats always at the left, the
  /// chat centred at [kapyAiReadingWidth] under its own header, and an open
  /// draft at the right. Where the room left beside the chats can't hold
  /// both, the draft takes the chat's place, as it does in the panel.
  Widget _largeView() {
    final palette = context.palette;
    final chat = _ai.current;
    final draftId = chat == null ? null : _shownDraft;
    final talk = _talkShown;
    return LayoutBuilder(
      builder: (context, box) {
        final chats = math.min(kapyAiLargeChatsWidth, box.maxWidth * 0.32);
        final beside =
            chat != null &&
            draftId != null &&
            talk == null &&
            box.maxWidth - chats - kapyAiLargeDraftWidth >= _largeChatLeast;
        return Row(
          key: const ValueKey('kapy-ai-large'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(width: chats, child: _largeChats()),
            Expanded(
              child: ColoredBox(
                color: palette.editorBackground,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _largeHeader(),
                    _callStrip(),
                    if (talk != null)
                      Expanded(
                        child: ListenableBuilder(
                          listenable: widget.talkTimeChanges ?? const _Never(),
                          builder: (context, _) =>
                              _talkView(talk, _ai.talkNoteId, sheet: false),
                        ),
                      )
                    else ...[
                      Expanded(child: _largeChat(draftBeside: beside)),
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: Align(
                          alignment: Alignment.topCenter,
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(
                              maxWidth: kapyAiReadingWidth + 16,
                            ),
                            child: _composer(),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            if (beside)
              DecoratedBox(
                key: const ValueKey('kapy-ai-large-draft'),
                position: DecorationPosition.foreground,
                decoration: BoxDecoration(
                  border: Border(
                    left: BorderSide(
                      color: palette.separator,
                      width: AppHairline.of(context),
                    ),
                  ),
                ),
                child: SizedBox(
                  width: kapyAiLargeDraftWidth,
                  child: _draftView(chat, draftId),
                ),
              ),
          ],
        );
      },
    );
  }

  /// The large view's round buttons: 30 beside a pointer (Paper a1), and a
  /// finger's 44 on a tablet.
  double get _largeButton => AppPlatform.hasPointer ? 30 : 44;

  /// The large view's left column: Kapy AI and New chat, then the chats
  /// with everything they do in the panel.
  Widget _largeChats() {
    final palette = context.palette;
    return ColoredBox(
      key: const ValueKey('kapy-ai-large-chats'),
      color: palette.sidebarBackground,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: 56,
            child: Padding(
              padding: const EdgeInsets.only(left: 18, right: 12),
              child: Row(
                children: [
                  KapyIcon(
                    KapyIcons.sparklesOutlined,
                    key: const ValueKey('kapy-ai-mark'),
                    size: 18,
                    color: palette.textPrimary,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Semantics(
                      header: true,
                      child: Text(
                        'Kapy AI',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: handTitle(
                          size: 18,
                          line: 24,
                          color: palette.textPrimary,
                        ),
                      ),
                    ),
                  ),
                  // It puts the caret straight back in the field.
                  KeepsKeyboard(
                    child: KapyAiIconButton(
                      key: const ValueKey('kapy-ai-new-chat'),
                      icon: KapyIcons.editOutlined,
                      tooltip: 'New chat',
                      extent: _largeButton,
                      radius: _largeButton / 2,
                      onPressed: _newChat,
                    ),
                  ),
                ],
              ),
            ),
          ),
          Expanded(
            child: KapyAiChats(
              kapyAi: _ai,
              now: widget.now(),
              onOpened: () {
                if (_ai.inCall) widget.controller.setCallAside(true);
                setState(() => _picking = false);
              },
            ),
          ),
        ],
      ),
    );
  }

  /// The large view's chat, under its header's soft edge, with the picker
  /// over it while it is open.
  Widget _largeChat({required bool draftBeside}) {
    final palette = context.palette;
    return Stack(
      fit: StackFit.expand,
      children: [
        _body(draftBeside: draftBeside),
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: _HeaderEdge(color: palette.editorBackground),
        ),
        if (_picking) ...[
          KeepsKeyboard(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => setState(() => _picking = false),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
            child: Align(
              alignment: Alignment.bottomCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: kapyAiReadingWidth),
                child: KapyAiPicker(
                  key: _menu,
                  kapyAi: _ai,
                  onPick: _pick,
                  onUpgrade: _upgradeToCloud,
                  onManageAccounts: () {
                    setState(() => _picking = false);
                    widget.onManageAccounts();
                  },
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }

  /// The large view's header (Paper a42): the chat's title, then Back to the
  /// panel and More (Rename, Delete) together, then the way out of Kapy AI.
  /// Rename and Delete are done in the title's place.
  Widget _largeHeader() {
    final palette = context.palette;
    final chat = _ai.current;
    Widget button(
      String key,
      KapyIconData icon,
      String tooltip,
      VoidCallback onPressed,
    ) => KapyAiIconButton(
      key: ValueKey(key),
      icon: icon,
      tooltip: tooltip,
      extent: _largeButton,
      radius: _largeButton / 2,
      iconSize: 16,
      onPressed: onPressed,
    );
    return Container(
      key: const ValueKey('kapy-ai-large-header'),
      height: 56,
      color: palette.editorBackground,
      padding: const EdgeInsetsDirectional.only(start: 20, end: 12),
      child: Row(
        children: [
          Expanded(
            child: _chatTitle(
              chat,
              TextRole.body.inColor(
                palette.textPrimary,
                weight: AppWeight.medium,
                line: 18,
              ),
            ),
          ),
          if (!_renaming && !_deleting) ...[
            const SizedBox(width: 8),
            DecoratedBox(
              decoration: BoxDecoration(
                color: palette.sidebarBackground,
                borderRadius: BorderRadius.circular(_largeButton / 2),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    button(
                      'kapy-ai-panel-view',
                      KapyIcons.panelViewRounded,
                      ['Back to the panel', ?widget.largeShortcut].join('  '),
                      widget.controller.leaveLarge,
                    ),
                    if (chat != null)
                      Builder(
                        builder: (context) => button(
                          'kapy-ai-chat-more',
                          KapyIcons.moreHorizontalRounded,
                          'More',
                          () => unawaited(_chatMenu(context, chat)),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 8),
          ],
          button(
            'kapy-ai-close',
            KapyIcons.closeRounded,
            'Close',
            widget.onClose,
          ),
        ],
      ),
    );
  }

  /// The open chat's title, or a field while it is renamed, or its Delete
  /// asked while it is deleted. Esc keeps the old name.
  Widget _chatTitle(KapyChat? chat, TextStyle style) {
    final palette = context.palette;
    return switch ((chat, _renaming, _deleting)) {
      (final chat?, true, _) => Focus(
        onKeyEvent: (node, event) {
          if (event is KeyDownEvent &&
              event.logicalKey == LogicalKeyboardKey.escape) {
            setState(() => _renaming = false);
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: TextField(
          key: const ValueKey('kapy-ai-chat-title-field'),
          controller: _title,
          autofocus: true,
          style: style,
          cursorColor: palette.accent,
          textInputAction: TextInputAction.done,
          contextMenuBuilder: kapyTextFieldMenu,
          decoration: const InputDecoration.collapsed(hintText: 'Chat name'),
          onSubmitted: (_) => _rename(chat),
          onTapOutside: (_) => _rename(chat),
        ),
      ),
      (final chat?, _, true) => Row(
        children: [
          Expanded(
            child: Text(
              'Delete this chat? This can’t be undone.',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextRole.body.inColor(palette.textSubheading),
            ),
          ),
          KapyAiButton(
            'Delete',
            key: const ValueKey('kapy-ai-chat-delete'),
            destructive: true,
            onPressed: () {
              setState(() => _deleting = false);
              _ai.deleteChat(chat.id);
            },
          ),
          const SizedBox(width: 8),
          KapyAiButton(
            'Cancel',
            onPressed: () => setState(() => _deleting = false),
          ),
          const SizedBox(width: 8),
        ],
      ),
      _ => Semantics(
        header: true,
        child: Text(
          chat?.title ?? 'New chat',
          key: const ValueKey('kapy-ai-chat-title'),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: style,
        ),
      ),
    };
  }

  void _talkWayOn(KapyTalkWayOn way, String? noteId) {
    switch (way) {
      case KapyTalkWayOn.again || KapyTalkWayOn.newTalk:
        widget.onTalk?.call(noteId);
      case KapyTalkWayOn.settings:
        unawaited(openMicrophoneSettings());
      case KapyTalkWayOn.pro:
        _ai.closeTalk();
        unawaited(widget.onUpgrade?.call());
      case KapyTalkWayOn.signIn:
        _ai.closeTalk();
        widget.onSignIn?.call();
      case KapyTalkWayOn.addTime:
        unawaited(_addTalkTime(noteId));
    }
  }

  /// Once bought time arrives, talks again as Try again does.
  Future<void> _addTalkTime(String? noteId) async {
    final added = await widget.addTalkTime?.call()?.call() ?? false;
    if (added && mounted) widget.onTalk?.call(noteId);
  }

  /// Talk where Ask is while nothing is typed or attached, or null for Ask.
  Widget? _talkSlot({required bool round, String? noteId}) {
    final talk = widget.onTalk;
    final draft = widget.controller.attachments;
    if (talk == null ||
        _ai.streamed != null ||
        _field.text.trim().isNotEmpty ||
        draft.files.isNotEmpty ||
        draft.adding) {
      return null;
    }
    return KapyTalkButton(
      round: round,
      onPressed: _ai.answering ? null : () => talk(noteId),
    );
  }

  /// A swipe or the mouse's Back and Forward over the panel: back from the
  /// chat to the chats, and forward to the chat again. In the large view,
  /// where the chats are always in sight, they move between the chats
  /// opened, as a browser's do between pages.
  bool _stepChats(BackForwardStep step) {
    if (_large) return _stepLarge(step == BackForwardStep.back);
    final chats = step == BackForwardStep.back;
    if (chats && !_chats && _shownDraft != null) {
      widget.controller.closeDraft();
      return true;
    }
    if (chats == _chats) return false;
    setState(() {
      _chats = chats;
      _picking = false;
    });
    return true;
  }

  bool _stepLarge(bool back) {
    if (back && _shownDraft != null) {
      widget.controller.closeDraft();
      return true;
    }
    final from = back ? _earlier : _later;
    final to = back ? _later : _earlier;
    while (from.isNotEmpty) {
      final id = from.removeLast();
      if (id == _ai.current?.id || !_ai.chats.any((chat) => chat.id == id)) {
        continue;
      }
      if (_ai.current?.id case final current?) to.add(current);
      _stepping = true;
      try {
        _ai.openChat(id);
      } finally {
        _stepping = false;
      }
      setState(() => _picking = false);
      return true;
    }
    return false;
  }

  /// The sheet resting over the note (M10).
  Widget _compact(String noteId) {
    final palette = context.palette;
    final chat = _ai.current;
    // Larger text: the bar grows, and its title wraps rather than stopping
    // at "…".
    final grows = textEnlarged(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AtLeastHeight(
          height: 48,
          child: Padding(
            padding: const EdgeInsets.only(left: 20, right: 8),
            child: Row(
              children: [
                KapyIcon(
                  KapyIcons.sparklesOutlined,
                  size: 18,
                  color: palette.textPrimary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: grows
                      ? WholeWordText(
                          'Kapy AI',
                          style: surfaceTitleStyle(palette),
                        )
                      : Text(
                          'Kapy AI',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: surfaceTitleStyle(palette),
                        ),
                ),
                InkWell(
                  key: const ValueKey('kapy-ai-close'),
                  borderRadius: BorderRadius.circular(AppRadii.control),
                  onTap: widget.onClose,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(
                      minWidth: 44,
                      minHeight: 44,
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: Center(
                        widthFactor: 1,
                        child: Text(
                          'Close',
                          style: TextRole.body.inColor(
                            palette.textSecondary,
                            touch: true,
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
        _callStrip(),
        Expanded(
          child: chat == null || chat.messages.isEmpty
              ? const SizedBox.shrink()
              : KapyAiConversation(
                  kapyAi: _ai,
                  chat: chat,
                  noteOf: widget.noteOf,
                  onOpenNote: _openNote,
                  onPickAnother: () {
                    setState(() => _picking = true);
                    widget.onExpand?.call();
                  },
                  onManageAccounts: widget.onManageAccounts,
                  onSignIn: widget.onSignIn,
                  onUpgrade: widget.onUpgrade,
                  onAddToNote: widget.onAddToNote,
                  addToNoteTitle: widget.addToNoteTitle,
                  now: widget.now(),
                  compact: true,
                  onOpenDraft: _openDraft,
                ),
        ),
        _compactComposer(),
      ],
    );
  }

  /// One field that asks about the note, 36 above the screen's edge, or just
  /// above the keyboard while it is up.
  /// Stop, where Ask is while an answer is being written: it ends the
  /// answer and keeps what it says so far.
  Widget _stopButton({
    required Color fill,
    required Color ink,
    required ShapeBorder shape,
  }) => Tooltip(
    message: 'Stop',
    child: Material(
      color: fill,
      shape: shape,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: const ValueKey('kapy-ai-stop'),
        onTap: _ai.stopAnswer,
        child: SizedBox.square(
          dimension: 28,
          child: Center(
            child: KapyIcon(KapyIcons.stopRounded, size: 14, color: ink),
          ),
        ),
      ),
    ),
  );

  Widget _reach(EdgeInsets reach, Widget child) =>
      AppPlatform.hasPointer ? child : TouchReach(reach: reach, child: child);

  Widget _compactComposer() {
    final palette = context.palette;
    final draft = widget.controller.attachments;
    final canSend =
        (_field.text.trim().isNotEmpty || draft.files.isNotEmpty) &&
        !draft.adding &&
        !_ai.answering;
    final keyboard = MediaQuery.viewInsetsOf(context).bottom > 0;
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 8, 16, keyboard ? 8 : 36),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ?_mentionOffers(),
          ?_quickOptions(),
          if (widget.controller.period == null &&
              widget.controller.mentions.isNotEmpty) ...[
            Wrap(spacing: 6, runSpacing: 6, children: _pickedChips()),
            const SizedBox(height: 6),
          ],
          KapyAttachChips(kapyAi: _ai, draft: draft, bottom: 6),
          KeepsKeyboard(
            child: Container(
              constraints: const BoxConstraints(minHeight: 44),
              padding: const EdgeInsets.only(left: 14, right: 8),
              decoration: BoxDecoration(
                color: palette.cardBackground,
                borderRadius: BorderRadius.circular(AppRadii.control),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Focus(
                        onKeyEvent: _onFieldKey,
                        child: DictationKeys(
                          dictation: widget.dictation,
                          field: _field,
                          child: TextField(
                            key: const ValueKey('kapy-ai-field'),
                            contextMenuBuilder: kapyTextFieldMenu,
                            controller: _field,
                            focusNode: _fieldFocus,
                            minLines: 1,
                            maxLines: 4,
                            keyboardType: TextInputType.multiline,
                            cursorColor: palette.accent,
                            style: TextRole.body.inColor(
                              palette.textPrimary,
                              touch: true,
                            ),
                            decoration: InputDecoration.collapsed(
                              hintText: kapyAiHintBesideNote,
                              hintStyle: TextRole.body.inColor(
                                palette.textTertiary,
                                touch: true,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  _reach(
                    const EdgeInsets.all(8),
                    KapyAttachButton(kapyAi: _ai, draft: draft, iconSize: 17),
                  ),
                  const SizedBox(width: 8),
                  if (widget.dictation case final dictation?) ...[
                    DictationButton(
                      dictation: dictation,
                      field: _field,
                      focus: _fieldFocus,
                      round: true,
                    ),
                    const SizedBox(width: 8),
                  ],
                  if (_ai.streamed != null)
                    _stopButton(
                      fill: palette.hover,
                      ink: palette.textPrimary,
                      shape: const CircleBorder(),
                    )
                  else if (_talkSlot(round: true, noteId: _noteId)
                      case final talk?)
                    talk
                  else
                    Tooltip(
                      message: 'Ask',
                      child: Material(
                        color: palette.hover,
                        shape: const CircleBorder(),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          key: const ValueKey('kapy-ai-send'),
                          onTap: canSend ? () => _ask(_field.text) : null,
                          child: SizedBox.square(
                            dimension: 28,
                            child: Center(
                              child: KapyIcon(
                                KapyIcons.sendRounded,
                                size: 16,
                                color: canSend
                                    ? palette.textPrimary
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
        ],
      ),
    );
  }

  /// The large view's More (34S4-0): Rename and Delete, each done in the
  /// header.
  Future<void> _chatMenu(BuildContext button, KapyChat chat) async {
    final box = button.findRenderObject() as RenderBox?;
    if (box == null) return;
    final choice = await showKapyContextMenu<String>(
      context: button,
      globalPosition: box.localToGlobal(
        Offset(box.size.width, box.size.height + 4),
      ),
      items: kapyMenuItems(
        (
          heading: null,
          groups: [
            [
              const KapyMenuAction(
                value: 'rename',
                label: 'Rename',
                icon: KapyIcons.editOutlined,
              ),
              const KapyMenuAction(
                value: 'delete',
                label: 'Delete',
                icon: KapyIcons.deleteOutlined,
                destructive: true,
              ),
            ],
          ],
        ),
        key: (value) => 'kapy-ai-chat-$value',
        height: AppPlatform.hasPointer ? 32 : 44,
      ),
    );
    if (!mounted || choice == null) return;
    if (choice == 'rename') {
      _title.value = TextEditingValue(
        text: chat.title,
        selection: TextSelection(
          baseOffset: 0,
          extentOffset: chat.title.length,
        ),
      );
    }
    setState(() {
      _renaming = choice == 'rename';
      _deleting = choice == 'delete';
    });
  }

  void _rename(KapyChat chat) {
    if (!_renaming) return;
    final title = _title.text.trim();
    if (title.isNotEmpty && title != chat.title) _ai.renameChat(chat.id, title);
    setState(() => _renaming = false);
  }

  /// D10's header where the panel is docked. A phone's full-height sheet has
  /// no board of its own, so it keeps the hand-lettered title and the clock.
  /// Docked, the chats' icon follows what the chip asks about: a note with a
  /// clock beside a note (2KXO-0), a clock for a period (Q5N-0), and Large
  /// view sits before the way out (KAP-1068).
  Widget _header() {
    final palette = context.palette;
    final docked = !widget.inSheet;
    final period = widget.controller.period != null;
    // Over the whole page of a narrow window it leads with the way back to
    // the note, in place of the ×.
    final back = docked && SidePanelDock.fills(context);
    const button = (extent: 28.0, radius: 6.0);
    final height = docked ? 52.0 : 56.0;
    // Larger text: the bar grows to hold its title.
    final grows = textEnlarged(context);
    return AtLeastHeight(
      height: height,
      child: Padding(
        padding: EdgeInsets.only(left: back ? 10 : 16, right: docked ? 10 : 4),
        child: Row(
          children: [
            if (back) ...[
              KapyAiIconButton(
                key: const ValueKey('kapy-ai-close'),
                icon: KapyIcons.arrowBackRounded,
                tooltip: 'Back to note',
                extent: button.extent,
                radius: button.radius,
                onPressed: widget.onClose,
              ),
              const SizedBox(width: 6),
            ],
            // The pane says whose it is with the toolbar button's mark.
            if (docked) ...[
              KapyIcon(
                KapyIcons.sparklesOutlined,
                key: const ValueKey('kapy-ai-mark'),
                size: 18,
                color: palette.textPrimary,
              ),
              const SizedBox(width: 8),
            ],
            Expanded(
              child: grows
                  ? WholeWordText(
                      _chats ? 'Chats' : 'Kapy AI',
                      style: docked
                          ? handTitle(
                              size: 17,
                              line: 22,
                              color: palette.textPrimary,
                            )
                          : surfaceTitleStyle(palette),
                    )
                  : Text(
                      _chats ? 'Chats' : 'Kapy AI',
                      maxLines: 1,
                      style: docked
                          ? handTitle(
                              size: 17,
                              line: 22,
                              color: palette.textPrimary,
                            )
                          : surfaceTitleStyle(palette),
                    ),
            ),
            KapyAiIconButton(
              key: const ValueKey('kapy-ai-chats'),
              icon: docked && !period
                  ? KapyIcons.chatHistoryOutlined
                  : KapyIcons.scheduleRounded,
              tooltip: 'Chats',
              extent: docked ? button.extent : 32,
              radius: docked ? button.radius : 10,
              selected: _chats,
              onPressed: () {
                if (_ai.inCall) widget.controller.setCallAside(true);
                setState(() {
                  _chats = !_chats;
                  _picking = false;
                });
              },
            ),
            const SizedBox(width: 2),
            // It puts the caret straight back in the field.
            KeepsKeyboard(
              child: KapyAiIconButton(
                key: const ValueKey('kapy-ai-new-chat'),
                icon: KapyIcons.chatAddOutlined,
                tooltip: 'New chat',
                extent: docked ? button.extent : 32,
                radius: docked ? button.radius : 10,
                onPressed: _newChat,
              ),
            ),
            const SizedBox(width: 2),
            if (docked && !_LargeHeld.of(context)) ...[
              KapyAiIconButton(
                key: const ValueKey('kapy-ai-large-view'),
                icon: KapyIcons.largeViewRounded,
                tooltip: ['Large view', ?widget.largeShortcut].join('  '),
                extent: button.extent,
                radius: button.radius,
                iconSize: 16,
                onPressed: widget.controller.enlarge,
              ),
              const SizedBox(width: 2),
            ],
            if (!docked && period)
              // A period's chat from the Recaps drawer closes with an ×
              // in a circle (PKW-0).
              Padding(
                padding: const EdgeInsets.only(left: 4, right: 12),
                child: DecoratedBox(
                  decoration: ShapeDecoration(
                    color: palette.controlBackground,
                    shape: const CircleBorder(),
                  ),
                  child: KapyAiIconButton(
                    key: const ValueKey('kapy-ai-close'),
                    icon: KapyIcons.closeRounded,
                    tooltip: 'Close',
                    iconSize: 16,
                    radius: 16,
                    onPressed: widget.onClose,
                  ),
                ),
              )
            else if (!back)
              KapyAiIconButton(
                key: const ValueKey('kapy-ai-close'),
                icon: KapyIcons.closeRounded,
                tooltip: 'Close',
                extent: docked ? button.extent : 32,
                radius: docked ? button.radius : 10,
                onPressed: widget.onClose,
              ),
          ],
        ),
      ),
    );
  }

  /// The chat, what a new one says, or an open draft in the chat's place.
  /// [draftBeside] while the large view shows the open draft at its right,
  /// whose card in the chat then says so.
  Widget _body({bool draftBeside = false}) {
    final chat = _ai.current;
    final period = widget.controller.period;
    // Beside a note, an open draft takes the chat's place, with Chat as the
    // way back; on a phone it opens over everything instead.
    if (chat != null && !widget.inSheet && !widget.compact && !draftBeside) {
      if (_shownDraft case final draftId?) return _draftView(chat, draftId);
    }
    if (period != null && (chat == null || chat.scope != period)) {
      return KapyAiPeriodEmpty(
        period: period,
        read: _ai.readPeriod(period),
        today: widget.now(),
        onAsk: _ask,
      );
    }
    if (chat == null || chat.messages.isEmpty) {
      final noteId = _noteId;
      final locked = _ai.lockedUpFront;
      final attached = widget.controller.attachments;
      return KapyAiEmpty(
        line: attached.isEmpty
            ? 'Ask about anything in your notes'
            : kapyAttachedLine(attached),
        menu: _picking ? _menu : null,
        // Over a whole narrow page it reads as it does in the pane.
        width: widget.inSheet
            ? null
            : _large
            ? kapyAiReadingWidth
            : kapyAiPanelWidth - WindowPane.inset,
        notice: locked == null
            ? null
            : KapyAiNotice(
                kapyAi: _ai,
                pending: locked,
                upFront: true,
                onPickAnother: () => setState(() => _picking = true),
                onManageAccounts: widget.onManageAccounts,
                onSignIn: widget.onSignIn,
                onUpgrade: widget.onUpgrade,
              ),
        // With files attached, the questions to start from, which are about
        // the notes, step aside, typed or not.
        suggestions: !attached.isEmpty
            ? const []
            : noteId == null
            ? kapyAiExamples
            : [
                'Summarise this note',
                'What’s still open here?',
                ?_ai.suggestionFor(noteId),
                if (widget.offersPost?.call(noteId) ?? false) postSuggestion,
              ],
        onAsk: _ask,
      );
    }
    return KapyAiConversation(
      kapyAi: _ai,
      chat: chat,
      noteOf: widget.noteOf,
      onOpenNote: _openNote,
      onPickAnother: () => setState(() => _picking = true),
      onManageAccounts: widget.onManageAccounts,
      onSignIn: widget.onSignIn,
      onUpgrade: widget.onUpgrade,
      onAddToNote: widget.onAddToNote,
      addToNoteTitle: widget.addToNoteTitle,
      onEditQuestion: _edit,
      onFollowUp: (question) => _ask(question, keepField: true),
      onOpenDraft: _openDraft,
      large: _large,
      shownDraft: draftBeside ? _shownDraft : null,
      note: switch (_noteId) {
        final noteId? => _ai.noteText(noteId),
        null => null,
      },
      now: widget.now(),
    );
  }

  /// The draft open from [chat]: in the chat's place in the panel, with Chat
  /// as the way back, and in the large view beside the chat, or in its place
  /// where there is no room beside it, with × as the way back.
  Widget _draftView(KapyChat chat, String draftId) {
    final version = widget.controller.shownVersion;
    return KapyDraftView(
      key: ValueKey('kapy-ai-draft-$draftId-$version'),
      kapyAi: _ai,
      chatId: chat.id,
      draftId: draftId,
      version: version,
      layout: _large ? KapyDraftLayout.beside : KapyDraftLayout.panel,
      changing: _askedFromDraft && _ai.answering,
      noteBeside: _draftNote,
      share: _postOut,
      shown: _draftShown,
      now: widget.now,
      onClose: widget.controller.closeDraft,
      onOpenNote: _openNote,
    );
  }

  /// Puts [question] in the field, in place of anything typed, to change
  /// and ask again, with what it picked with @, Add or a drag.
  void _edit(
    String question,
    List<KapyMention> mentions,
    List<KapyAttachment> attached,
  ) {
    final controller = widget.controller;
    controller.takeMentions();
    mentions.forEach(controller.mention);
    controller.attachments.restore(_ai, attached);
    _field.value = TextEditingValue(
      text: question,
      selection: TextSelection.collapsed(offset: question.length),
    );
    _fieldFocus.requestFocus();
  }

  /// The note open beside the panel, while this device can still open it
  /// and the chat is about no period.
  String? get _noteId {
    final id = widget.controller.onScreen;
    return id != null &&
            widget.controller.period == null &&
            widget.noteOf(id) != null
        ? id
        : null;
  }

  /// The picks, each with its ✕.
  List<Widget> _pickedChips() => [
    for (final mention in widget.controller.mentions)
      _ScopeChip(
        key: ValueKey('kapy-ai-picked-${mention.kind.name}-${mention.id}'),
        removeKey: ValueKey(
          'kapy-ai-picked-${mention.kind.name}-${mention.id}-remove',
        ),
        icon: kapyMentionIcon(mention.kind),
        label: _mentionName(mention),
        removeTip: 'Remove',
        onRemove: () => widget.controller.unmention(mention),
      ),
  ];

  /// Beside or over the page, a note dragged from the list or a tab adds it
  /// to the next question.
  Widget _dropsNotes(Widget panel) {
    if (widget.inSheet || widget.compact || widget.mentionPlace == null) {
      return panel;
    }
    return DragTarget<NoteDragData>(
      onWillAcceptWithDetails: (details) =>
          widget.controller.period == null &&
          widget.noteOf(details.data.noteId) != null,
      onAcceptWithDetails: (details) {
        final id = details.data.noteId;
        if (!NoteDraggable.landing) return;
        widget.controller.mention(
          KapyMention(
            kind: KapyMentionKind.note,
            id: id,
            label: widget.noteOf(id)!.title,
          ),
        );
      },
      builder: (context, candidates, _) => DecoratedBox(
        key: const ValueKey('kapy-ai-drop'),
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          border: candidates.isEmpty
              ? null
              : Border.all(color: context.palette.accent, width: 2),
        ),
        child: panel,
      ),
    );
  }

  /// A picked note by its title now, as it may have been renamed; a day or
  /// folder by its name when picked.
  String _mentionName(KapyMention mention) =>
      mention.kind == KapyMentionKind.note
      ? widget.noteOf(mention.id)?.title ?? mention.label
      : mention.label;

  /// What @ offers, over the composer and so above a phone's keyboard.
  Widget? _mentionOffers() {
    if (_at == null) return null;
    final full = widget.controller.mentions.length >= KapyMention.perQuestion;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: DecoratedBox(
        decoration: kapyCard(context.palette),
        child: Padding(
          padding: const EdgeInsets.all(4),
          child: KapyMentionList(
            offers: _offers,
            highlighted: _highlighted,
            empty: full
                ? 'A question reads up to ${KapyMention.perQuestion} picks'
                : null,
            onPick: _pickMention,
          ),
        ),
      ),
    );
  }

  /// The quick options for the files waiting in the composer, while
  /// nothing is typed and @ offers nothing.
  bool get _offersQuick {
    final draft = widget.controller.attachments;
    return _at == null &&
        !draft.adding &&
        draft.files.isNotEmpty &&
        _field.text.trim().isEmpty;
  }

  Widget? _quickOptions() {
    if (!_offersQuick) return null;
    final draft = widget.controller.attachments;
    return KapyQuickOptions(
      options: kapyQuickOptions(
        draft.files,
        notes: widget.onFilesToNote != null,
      ),
      canAsk: !_ai.answering,
      onPick: (option) => unawaited(
        kapyUseQuickOption(
          context,
          option: option,
          kapyAi: _ai,
          draft: draft,
          field: _field,
          focus: _fieldFocus,
          ask: _ask,
          toNote: widget.onFilesToNote,
          onOpen: (id) => mounted ? _openNote(id) : widget.onOpenNote(id),
        ),
      ),
    );
  }

  /// The composer's card: in the pane, thick glass inset 8 from its edges
  /// (Final M3); in the phone's sheet, a card.
  Widget _composerShell({required bool docked, required Widget child}) => docked
      ? FloatingGlass(
          key: _composerCard,
          role: GlassRole.thick,
          look: GlassLook.of(context),
          radius: _composerRadius,
          child: child,
        )
      : DecoratedBox(
          key: _composerCard,
          decoration: kapyCard(context.palette),
          child: child,
        );

  static const _composerCard = ValueKey('kapy-ai-composer-card');

  /// The composer's corners in the pane: the pane's 18, 8 out, less the 8,
  /// so the two share a centre.
  static const double _composerRadius = WindowPane.radius - WindowPane.inset;

  Widget _composer() {
    final palette = context.palette;
    final period = widget.controller.period;
    final noteId = period == null ? _noteId : null;
    final draft = widget.controller.attachments;
    final typed = _field.text.trim().isNotEmpty;
    final canSend =
        (typed || draft.files.isNotEmpty) && !draft.adding && !_ai.answering;
    final line = typed && _ai.answering ? 'Kapy AI is still answering' : null;
    final hint = switch (period) {
      _ when _shownDraft != null && !_chats => kapyAiHintBesideDraft,
      null when noteId != null => kapyAiHintBesideNote,
      null => 'Ask Kapy AI…',
      _ when _ai.current?.scope == period => 'Ask a follow-up…',
      _ => 'Ask about ${kapyPeriodName(period, widget.now())}…',
    };
    final usage = _ai.model.kind == KapyModelKind.cloud ? _ai.cloudUsage : null;
    final adds = widget.mentionPlace != null && period == null;
    final mentions = period == null
        ? widget.controller.mentions
        : const <KapyMention>[];
    final docked = !widget.inSheet;
    return Padding(
      padding: docked
          ? const EdgeInsets.fromLTRB(8, 4, 8, 8)
          : const EdgeInsets.fromLTRB(12, 4, 12, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ?_mentionOffers(),
          ?_quickOptions(),
          KeepsKeyboard(
            child: DictationArea(
              decoration: const BoxDecoration(),
              child: _composerShell(
                docked: docked,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 10, 0, 0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (period != null) ...[
                              _ScopeChip(
                                key: const ValueKey('kapy-ai-period-chip'),
                                removeKey: const ValueKey(
                                  'kapy-ai-period-chip-remove',
                                ),
                                icon: KapyIcons.calendarOutlined,
                                label: period.label,
                                onRemove: widget.controller.detachPeriod,
                              ),
                              const SizedBox(height: 8),
                            ] else if (mentions.isNotEmpty) ...[
                              Wrap(
                                spacing: 6,
                                runSpacing: 6,
                                children: _pickedChips(),
                              ),
                              const SizedBox(height: 8),
                            ],
                            KapyAttachChips(kapyAi: _ai, draft: draft),
                            Focus(
                              onKeyEvent: _onFieldKey,
                              child: DictationKeys(
                                dictation: widget.dictation,
                                field: _field,
                                child: TextField(
                                  key: const ValueKey('kapy-ai-field'),
                                  contextMenuBuilder: kapyTextFieldMenu,
                                  controller: _field,
                                  focusNode: _fieldFocus,
                                  minLines: 1,
                                  maxLines: 6,
                                  keyboardType: TextInputType.multiline,
                                  cursorColor: palette.accent,
                                  style: TextRole.body.inColor(
                                    palette.textPrimary,
                                    line: 20,
                                  ),
                                  decoration: InputDecoration.collapsed(
                                    hintText: hint,
                                    hintStyle: TextRole.body.inColor(
                                      palette.textTertiary,
                                      line: 20,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      SizedBox(
                        height: 44,
                        child: LayoutBuilder(
                          builder: (context, row) => Row(
                            children: [
                              // The buttons beside it keep their room on the
                              // narrowest panel, and the model's name gives way.
                              _reach(
                                const EdgeInsets.symmetric(vertical: 9),
                                ConstrainedBox(
                                  constraints: BoxConstraints(
                                    maxWidth: math.max(
                                      0,
                                      row.maxWidth -
                                          (adds ? 72 : 32) -
                                          _sendRoom -
                                          (widget.dictation == null
                                              ? 0
                                              : _micRoom),
                                    ),
                                  ),
                                  child: KapyAiModelButton(
                                    kapyAi: _ai,
                                    open: _picking,
                                    onPressed: () =>
                                        setState(() => _picking = !_picking),
                                  ),
                                ),
                              ),
                              if (adds) ...[
                                const SizedBox(width: 4),
                                _reach(
                                  const EdgeInsets.fromLTRB(4, 8, 12, 8),
                                  CompactIconButton(
                                    key: const ValueKey('kapy-ai-add'),
                                    extent: 28,
                                    tapTargetSize:
                                        MaterialTapTargetSize.shrinkWrap,
                                    icon: KapyIcon(
                                      KapyIcons.addRounded,
                                      size: 15,
                                      color: palette.textSecondary,
                                    ),
                                    tooltip: 'Add a note, day or notebook',
                                    onPressed: () => unawaited(_add()),
                                  ),
                                ),
                                // The paperclip starts where Add's reach ends.
                                const SizedBox(width: 12),
                                _reach(
                                  const EdgeInsets.fromLTRB(0, 8, 16, 8),
                                  KapyAttachButton(kapyAi: _ai, draft: draft),
                                ),
                              ] else ...[
                                const SizedBox(width: 4),
                                _reach(
                                  const EdgeInsets.fromLTRB(4, 8, 12, 8),
                                  KapyAttachButton(kapyAi: _ai, draft: draft),
                                ),
                              ],
                              Expanded(
                                child: usage == null
                                    ? const SizedBox.shrink()
                                    : SizedBox(
                                        height: 44,
                                        child: Row(
                                          mainAxisAlignment:
                                              MainAxisAlignment.end,
                                          children: [
                                            if (usage.remaining > 0)
                                              Flexible(
                                                child: _WholeOrNone(
                                                  text: 'From 1 credit',
                                                  textKey: const ValueKey(
                                                    'kapy-ai-credits',
                                                  ),
                                                  lead: 12,
                                                  style: TextRole.meta.inColor(
                                                    palette.textTertiary,
                                                  ),
                                                ),
                                              ),
                                            _reach(
                                              const EdgeInsets.fromLTRB(
                                                16,
                                                8,
                                                -8,
                                                8,
                                              ),
                                              KapyAiCredits(
                                                remaining: usage.remaining,
                                                limit: usage.limit,
                                                resetsAt: usage.resetsAt,
                                                onPlan: widget.onUpgrade,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                              ),
                              if (widget.dictation case final dictation?)
                                _reach(
                                  const EdgeInsets.fromLTRB(8, 8, 2, 8),
                                  DictationButton(
                                    dictation: dictation,
                                    field: _field,
                                    focus: _fieldFocus,
                                  ),
                                ),
                              if (widget.dictation != null)
                                const SizedBox(width: 8),
                              _reach(
                                const EdgeInsets.all(8),
                                _ai.streamed != null
                                    ? _stopButton(
                                        fill: palette.totalPillBackground,
                                        ink: palette.totalPillText,
                                        shape: RoundedRectangleBorder(
                                          borderRadius: BorderRadius.circular(
                                            AppRadii.control,
                                          ),
                                        ),
                                      )
                                    : _talkSlot(round: false, noteId: noteId) ??
                                          Tooltip(
                                            message: 'Ask',
                                            child: Material(
                                              color: canSend
                                                  ? palette.totalPillBackground
                                                  : palette.controlBackground,
                                              borderRadius:
                                                  BorderRadius.circular(
                                                    AppRadii.control,
                                                  ),
                                              clipBehavior: Clip.antiAlias,
                                              child: InkWell(
                                                key: const ValueKey(
                                                  'kapy-ai-send',
                                                ),
                                                onTap: canSend
                                                    ? () => _ask(_field.text)
                                                    : null,
                                                child: SizedBox.square(
                                                  dimension: 28,
                                                  child: Center(
                                                    child: KapyIcon(
                                                      KapyIcons.sendRounded,
                                                      size: 16,
                                                      color: canSend
                                                          ? palette
                                                                .totalPillText
                                                          : palette
                                                                .textTertiary,
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),
                              ),
                              const SizedBox(width: 8),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (line != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                line,
                textAlign: TextAlign.center,
                style: TextRole.meta.inColor(palette.textTertiary),
              ),
            ),
        ],
      ),
    );
  }
}

/// The composer row's room for Ask, or Stop, and the space after it.
const double _sendRoom = 28 + 8;

/// The composer row's room for the mic and the space after it.
const double _micRoom = 28 + 8;

/// What the next question reads, a note picked with @ or "17–23 Nov", and
/// its ✕.
class _ScopeChip extends StatelessWidget {
  const _ScopeChip({
    required super.key,
    required this.removeKey,
    required this.icon,
    required this.label,
    required this.onRemove,
    this.removeTip = 'Search all notes',
  });

  final String removeTip;
  final Key removeKey;
  final KapyIconData icon;
  final String label;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      height: 24,
      padding: const EdgeInsets.only(left: 7, right: 3),
      decoration: BoxDecoration(
        color: palette.controlBackground,
        borderRadius: BorderRadius.circular(AppRadii.control),
      ),
      child: InkLayer(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            KapyIcon(icon, size: 13, color: palette.textSecondary),
            const SizedBox(width: 5),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextRole.secondary.inColor(
                  palette.textSubheading,
                  touch: false,
                ),
              ),
            ),
            const SizedBox(width: 3),
            Tooltip(
              message: removeTip,
              child: InkWell(
                key: removeKey,
                borderRadius: BorderRadius.circular(AppRadii.small),
                onTap: onRemove,
                child: Padding(
                  padding: const EdgeInsets.all(2),
                  child: KapyIcon(
                    KapyIcons.closeRounded,
                    size: 12,
                    color: palette.textTertiary,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Places [panel] beside [child], the page, while it is open: in a column of
/// its own on a wide window, over the page's right edge on a narrow one, and
/// over the whole page on a narrower one still. Made large, the panel is a
/// sheet the size of the window over a dimmed app instead, the same panel
/// moved, so nothing in it starts over.
class KapyAiDock extends StatefulWidget {
  const KapyAiDock({
    super.key,
    required this.kapyAi,
    required this.controller,
    required this.panel,
    required this.child,
  });

  /// Turned off in Settings while open, the panel goes too.
  final KapyAi kapyAi;
  final KapyAiPanelController controller;
  final Widget panel;
  final Widget child;

  /// Whether the panel is open beside or over the page that [context] is
  /// in. Its bar then leaves out the list's New, as D10 draws it.
  static bool isOpenBeside(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_PanelOpen>() != null;

  @override
  State<KapyAiDock> createState() => _KapyAiDockState();
}

class _KapyAiDockState extends State<KapyAiDock> {
  final _panel = GlobalKey(debugLabel: 'kapy-ai-panel-placed');

  /// The portal to the sheet over the window, moved and not made anew when
  /// the window crosses [kapyAiTakesPageBelow] and the pane moves from
  /// beside the page to over it: a portal made anew stays hidden, and the
  /// large view with it.
  final _portal = GlobalKey(debugLabel: 'kapy-ai-large-portal');
  final _sheet = OverlayPortalController();
  bool _large = false;

  @override
  void initState() {
    super.initState();
    _sheet.show();
    widget.controller.addListener(_raise);
  }

  @override
  void didUpdateWidget(KapyAiDock old) {
    super.didUpdateWidget(old);
    if (old.controller == widget.controller) return;
    old.controller.removeListener(_raise);
    widget.controller.addListener(_raise);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_raise);
    super.dispose();
  }

  /// Made large, the sheet goes over whatever was put over the window
  /// before it.
  void _raise() {
    final large = widget.controller.isLarge;
    if (large && !_large) _sheet.show();
    _large = large;
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([widget.controller, widget.kapyAi]),
    builder: (context, _) {
      final open = widget.controller.isOpen && widget.kapyAi.enabled;
      final fits = kapyAiLargeFits(context);
      final large = open && widget.controller.isLarge && fits;
      final panel = KeyedSubtree(
        key: _panel,
        child: _LargeHeld(held: !fits, child: widget.panel),
      );
      // Made large, the pane keeps its place beside the page, empty under
      // the dimmed app, so going back to it moves nothing; the panel lies on
      // the sheet over the window meanwhile.
      final placed = OverlayPortal(
        key: _portal,
        controller: _sheet,
        overlayLocation: OverlayChildLocation.rootOverlay,
        overlayChildBuilder: (context) => large
            ? KapyAiLargeSheet(
                onLeave: widget.controller.leaveLarge,
                child: panel,
              )
            : const SizedBox.shrink(),
        child: large ? const SizedBox.expand() : panel,
      );
      // Beside the page, which narrows for it, wherever it leaves the page
      // as wide as itself; over the whole page where it would not.
      return LayoutBuilder(
        builder: (context, box) => SidePanelDock(
          beside: box.maxWidth >= kapyAiTakesPageBelow,
          width: box.maxWidth >= kapyAiTakesPageBelow
              ? kapyAiPanelWidth
              : double.infinity,
          overlayKey: const ValueKey('kapy-ai-overlay'),
          paneHidden: large,
          panel: open ? placed : null,
          child: open ? _PanelOpen(child: widget.child) : widget.child,
        ),
      );
    },
  );
}

/// The large view on a computer (Paper a1): the app dimmed, and over it a
/// sheet the size of the window, 24 in from its edges, with the corners of
/// a window. A click on the dimmed app goes back to the panel, as Esc does.
class KapyAiLargeSheet extends StatelessWidget {
  const KapyAiLargeSheet({
    super.key,
    required this.onLeave,
    required this.child,
  });

  final VoidCallback onLeave;
  final Widget child;

  /// How far in from the window's edges the sheet stands.
  static const double inset = 24;

  static const double radius = 18;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Stack(
      key: const ValueKey('kapy-ai-large-sheet'),
      fit: StackFit.expand,
      children: [
        GestureDetector(
          key: const ValueKey('kapy-ai-large-dim'),
          behavior: HitTestBehavior.opaque,
          onTap: onLeave,
          child: const ColoredBox(color: Color(0x47000000)),
        ),
        SafeArea(
          minimum: const EdgeInsets.all(inset),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: palette.editorBackground,
              borderRadius: BorderRadius.circular(radius),
              boxShadow: const [
                BoxShadow(color: Color(0x1F000000), spreadRadius: 0.5),
                BoxShadow(
                  color: Color(0x29000000),
                  offset: Offset(0, 24),
                  blurRadius: 64,
                ),
              ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(radius),
              child: child,
            ),
          ),
        ),
      ],
    );
  }
}

class _PanelOpen extends InheritedWidget {
  const _PanelOpen({required super.child});

  @override
  bool updateShouldNotify(_PanelOpen oldWidget) => false;
}

/// The Sparkles button beside the pin: toggles the panel, and stays tonal
/// while it is open. Draws nothing while Kapy AI is off in Settings.
class KapyAiToolbarButton extends StatelessWidget {
  const KapyAiToolbarButton({
    super.key,
    required this.kapyAi,
    required this.controller,
    required this.onPressed,
    this.shortcut,
    this.extent = 32,
    this.radius = 10,
    this.iconSize = 17,
    this.trailingGap = 6,
    this.showsOpen = true,
  });

  final KapyAi kapyAi;
  final KapyAiPanelController controller;
  final VoidCallback onPressed;
  final String? shortcut;
  final double extent;
  final double radius;
  final double iconSize;

  /// The space before the next action, kept inside so a hidden button takes
  /// its gap with it.
  final double trailingGap;

  /// Whether it turns tonal while the panel is open. A phone's sheet covers
  /// the note instead, and its button stays a bare icon (M10).
  final bool showsOpen;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([kapyAi, controller]),
    builder: (context, _) {
      if (!kapyAi.enabled) return const SizedBox.shrink();
      final palette = context.palette;
      final open = showsOpen && controller.isOpen;
      final button = KapyAiIconButton(
        key: const ValueKey('page-kapy-ai'),
        icon: KapyIcons.sparklesOutlined,
        tooltip: [open ? 'Close Kapy AI' : 'Ask Kapy AI', ?shortcut].join('  '),
        extent: extent,
        radius: radius,
        iconSize: iconSize,
        selected: open,
        selectedBackground: palette.tonalBackground,
        color: open ? palette.tonalForeground : null,
        onPressed: onPressed,
      );
      return Padding(
        padding: EdgeInsets.only(right: trailingGap),
        child: button,
      );
    },
  );
}

/// Where a phone's sheet rests over the note it was opened from, as a share
/// of the screen above the keyboard: with the keyboard down its top is at
/// 42.3%, so the note's header and title stay in view (M10).
const double kapyAiSheetRest = 0.577;

/// From this share of the screen up, the sheet is the full panel.
const double _kapyAiSheetFull = 0.8;

/// Kapy AI on a phone: a sheet over the page. From a note ([rest]) it rests
/// at [kapyAiSheetRest] in its compact layout, and otherwise opens at full
/// height. Pulled up it is the full panel, and pulled down past its rest, a
/// tap on the scrim, or Close puts it away. [panel] is built for the sheet's
/// layout of the moment, with what puts the sheet away and what pulls it up.
/// [typing] lets its field keep the keyboard it asks for as it opens, and
/// with [slide] off it is up at once, as over a share that started the app.
/// The
/// route comes back, so the sheet can be taken away at once, with no slide,
/// when the window grows into the regular layout and the panel takes its
/// place.
ModalBottomSheetRoute<void> showKapyAiSheet(
  BuildContext context, {
  required bool rest,
  bool typing = false,
  bool slide = true,
  required Widget Function(
    VoidCallback close,
    VoidCallback expand,
    bool compact,
  )
  panel,
}) {
  final palette = context.palette;
  final statusBar = MediaQuery.paddingOf(context).top;
  final navigator = Navigator.of(context);
  final localizations = MaterialLocalizations.of(context);
  final route = ModalBottomSheetRoute<void>(
    builder: (_) =>
        _KapyAiSheet(rest: rest, statusBar: statusBar, panel: panel),
    capturedThemes: InheritedTheme.capture(
      from: context,
      to: navigator.context,
    ),
    isScrollControlled: true,
    enableDrag: false,
    settings: typing ? const TypingPopupSettings() : null,
    sheetAnimationStyle: slide
        ? null
        : const AnimationStyle(duration: Duration.zero),
    backgroundColor: Colors.transparent,
    elevation: 0,
    modalBarrierColor: palette.scrim,
    barrierLabel: localizations.scrimLabel,
    barrierOnTapHint: localizations.scrimOnTapHint(
      localizations.bottomSheetLabel,
    ),
  );
  unawaited(navigator.push(route));
  return route;
}

class _KapyAiSheet extends StatefulWidget {
  const _KapyAiSheet({
    required this.rest,
    required this.statusBar,
    required this.panel,
  });

  final bool rest;
  final double statusBar;
  final Widget Function(VoidCallback close, VoidCallback expand, bool compact)
  panel;

  @override
  State<_KapyAiSheet> createState() => _KapyAiSheetState();
}

class _KapyAiSheetState extends State<_KapyAiSheet> {
  final _sheet = DraggableScrollableController();

  /// Where the person has the sheet, as a share of the space above the
  /// keyboard. Only a drag, a snap or Pick another moves it; the keyboard
  /// moves the space it is measured in instead.
  late double _size = widget.rest ? kapyAiSheetRest : 1;

  @override
  void initState() {
    super.initState();
    _sheet.addListener(_resized);
  }

  @override
  void dispose() {
    _sheet.dispose();
    _cover(0);
    super.dispose();
  }

  void _resized() {
    final wasCompact = _size < _kapyAiSheetFull;
    _size = _sheet.size;
    if (wasCompact != _size < _kapyAiSheetFull) setState(() {});
  }

  /// Tells the note behind how much of the screen's bottom the sheet covers
  /// at its rest, for it to keep what Kapy AI changed above the sheet.
  void _cover(double height) => WidgetsBinding.instance.addPostFrameCallback(
    (_) => ChangeWash.sheetCover.value = height,
  );

  void _expand() {
    if (!_sheet.isAttached) return;
    unawaited(
      _sheet.animateTo(
        1,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOutCubic,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final keyboard = media.viewInsets.bottom;
    final above = media.size.height - keyboard;
    final compact = _size < _kapyAiSheetFull;
    _cover(keyboard + above * kapyAiSheetRest);
    // The sheet lives in the space above the keyboard, so its rest and full
    // height are shares of that space and the field always sits just above
    // the keyboard; with the keyboard down, that is the whole screen.
    return SheetOverKeyboard(
      color: context.palette.sidebarBackground,
      child: DraggableScrollableSheet(
        controller: _sheet,
        expand: false,
        snap: true,
        snapSizes: const [kapyAiSheetRest],
        minChildSize: 0,
        initialChildSize: _size,
        builder: (context, scroll) => LayoutBuilder(
          builder: (context, box) {
            final palette = context.palette;
            final height = math.max(box.maxHeight, above * kapyAiSheetRest);
            final under = math.max(
              0.0,
              widget.statusBar - (above - box.maxHeight),
            );
            return ClipRRect(
              key: const ValueKey('kapy-ai-sheet'),
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(AppRadii.surface),
              ),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: palette.sidebarBackground,
                  border: Border(
                    top: BorderSide(color: palette.textPrimary.withAlpha(0x14)),
                  ),
                ),
                child: CustomScrollView(
                  controller: scroll,
                  slivers: [
                    SliverFillRemaining(
                      // Pulled below its rest on the way out, the sheet
                      // keeps its rest layout and slides away clipped.
                      child: OverflowBox(
                        alignment: Alignment.topCenter,
                        minHeight: height,
                        maxHeight: height,
                        child: Padding(
                          padding: EdgeInsets.only(
                            top: under,
                            bottom: compact || keyboard > 0
                                ? 0
                                : media.padding.bottom,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Padding(
                                padding: const EdgeInsets.only(top: 8),
                                child: Center(
                                  child: Container(
                                    key: const ValueKey('kapy-ai-grabber'),
                                    width: 36,
                                    height: 5,
                                    decoration: BoxDecoration(
                                      color: palette.textPrimary.withAlpha(
                                        0x33,
                                      ),
                                      borderRadius: BorderRadius.circular(3),
                                    ),
                                  ),
                                ),
                              ),
                              Expanded(
                                child: widget.panel(
                                  () => Navigator.of(context).pop(),
                                  _expand,
                                  compact,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

/// [text] after [lead] of room when it fits whole on one line, and nothing
/// when it doesn't: a cost cut short tells the reader nothing, and the
/// credits beside it say the rest.
class _WholeOrNone extends StatelessWidget {
  const _WholeOrNone({
    required this.text,
    required this.textKey,
    required this.lead,
    required this.style,
  });

  final String text;
  final Key textKey;
  final double lead;
  final TextStyle style;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final painter = TextPainter(
        text: TextSpan(text: text, style: style),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
        maxLines: 1,
      )..layout();
      final width = painter.width;
      painter.dispose();
      if (lead + width > constraints.maxWidth) return const SizedBox.shrink();
      return Padding(
        padding: EdgeInsets.only(left: lead),
        child: Text(text, key: textKey, maxLines: 1, style: style),
      );
    },
  );
}

/// A [Listenable] that never fires, for a panel told of no changes.
class _Never implements Listenable {
  const _Never();

  @override
  void addListener(VoidCallback listener) {}

  @override
  void removeListener(VoidCallback listener) {}
}

/// The pane's colour under Kapy AI's header, fading to nothing over the top
/// of the chat, so what scrolls up passes softly under the header.
class _HeaderEdge extends StatelessWidget {
  const _HeaderEdge({this.color});

  static const double height = 12;

  /// What lies under the header; the pane's colour unless given.
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final pane = color ?? context.palette.sidebarColor;
    return IgnorePointer(
      child: Container(
        key: const ValueKey('kapy-ai-header-edge'),
        height: height,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [pane, pane.withMultipliedAlpha(0)],
          ),
        ),
      ),
    );
  }
}
