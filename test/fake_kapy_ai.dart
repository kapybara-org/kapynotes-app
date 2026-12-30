import 'dart:async';
import 'dart:io' show File;

import 'package:file_selector/file_selector.dart' show XFile;
import 'package:flutter/foundation.dart' show Uint8List;
import 'package:kapy_notes/ai/answer_calc.dart';
import 'package:kapy_notes/ai/answer_handles.dart' show AnswerMediaShown;
import 'package:kapy_notes/ai/answer_markdown.dart' show AnswerCalc;
import 'package:kapy_notes/ai/kapy_actions.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/ai/kapy_memory.dart';
import 'package:kapy_notes/ai/kapy_pages.dart';
import 'package:kapy_notes/ai/meeting_brief.dart';
import 'package:kapy_notes/ai/posts.dart';
import 'package:kapy_notes/ai/talk/kapy_talk.dart';
import 'package:kapy_notes/calc/engine.dart';
import 'package:kapy_notes/data/note_attachment.dart';
import 'package:kapy_notes/mcp/mcp_library.dart' show McpRefusal;
import 'package:kapy_notes/recaps/recap_period.dart';

/// Kapy AI with nothing behind it: every state the UI can be in is a field a
/// test sets, and every member the UI can call is written down in [calls].
///
/// A question is never answered on its own. A test that wants one hands it
/// over with [set], so the moment between asking and answering is there to
/// look at.
class FakeKapyAi extends KapyAi {
  FakeKapyAi({
    bool pro = false,
    this.chatList = const [],
    this.deviceState = const DeviceModelState(
      status: DeviceModelStatus.builtIn,
      model: appleIntelligence,
    ),
    this.accountList = const [],
    this.usage,
  }) : _pro = pro,
       _model = deviceState.model ?? KapyModel.cloud,
       _default = deviceState.model ?? KapyModel.cloud;

  /// What [linkedNote] answers: no note at all unless a test says.
  String? Function(String noteId)? linkedNoteOf;

  @override
  String? linkedNote(String noteId) => linkedNoteOf?.call(noteId);

  /// What [answerMedia] shows for a handle in an answer: nothing, so a
  /// video, recording or file is its words, unless a test says.
  AnswerMediaShown? Function(String handle)? mediaFor;

  @override
  AnswerMediaShown? answerMedia(String handle) => mediaFor?.call(handle);

  /// The calculator a sum in an answer is worked out with: none, so a sum
  /// is its lines, unless a test gives one.
  CalcEngine? calculator;

  @override
  ({Map<int, LineResult> lines, LineResult? total})? answerCalc(
    AnswerCalc calc,
  ) => switch (calculator) {
    final engine? => answerCalcResults(calc, engine),
    null => null,
  };

  static const appleIntelligence = KapyModel(
    kind: KapyModelKind.device,
    id: 'apple',
    label: 'Apple Intelligence',
  );
  static const gemma = KapyModel(
    kind: KapyModelKind.device,
    id: 'gemma',
    label: 'Gemma',
  );
  static const gpt = KapyModel(
    kind: KapyModelKind.codex,
    id: 'gpt-5.5',
    label: 'GPT-5.5',
  );
  static const sonnet = KapyModel(
    kind: KapyModelKind.claudeCode,
    id: 'sonnet',
    label: 'Claude Sonnet 5.5',
  );
  static const gemini = KapyModel(
    kind: KapyModelKind.openRouter,
    id: 'google/gemini-3.8-flash',
    label: 'Gemini 3.8 Flash',
  );

  /// Everything the UI called, in order, as "name" or "name:argument".
  final List<String> calls = [];

  /// The talk the UI shows, and the note it is about.
  KapyTalk? talkShown;
  String? talkAbout;

  @override
  KapyTalk? get talk => talkShown;

  /// Whether the server lets this account talk; the Talk button shows only
  /// then.
  bool talkShows = true;

  @override
  bool get talkOffered => talkShows;

  /// How many times the window asked whether this account may talk.
  int talkChecks = 0;

  @override
  void checkTalk() => talkChecks++;

  @override
  String? get talkNoteId => talkAbout;

  @override
  void closeTalk() {
    calls.add('closeTalk');
    unawaited(talkShown?.end());
    talkShown = null;
    notifyListeners();
  }

  /// The chat [hangUp] says keeps the talk's words.
  String? talkChat;

  @override
  String? hangUp() {
    calls.add('hangUp');
    unawaited(talkShown?.end());
    talkShown = null;
    notifyListeners();
    return talkChat;
  }

  @override
  void openTalkChat() => calls.add('openTalkChat');

  /// The links each answer about a meeting may name, by answer id.
  final Map<String, List<KapyLink>> links = {};

  @override
  List<KapyLink>? linksOf(KapyMessage answer) => links[answer.id];

  bool _enabled = true;
  bool _pro;
  KapyModel _model;
  KapyModel _default;
  KapyChat? _current;
  bool _answering = false;
  KapyPending? _pending;
  KapyTranslationDraft? _draft;

  /// The answer being written, as [streamed] says it.
  ({String chatId, String text})? writing;

  @override
  ({String chatId, String text})? get streamed => writing;

  @override
  void stopAnswer() => calls.add('stopAnswer');

  List<KapyChat> chatList;
  DeviceModelState deviceState;
  List<KapyAccountState> accountList;
  CloudUsage? usage;

  /// What [saveOpenRouterKey] answers with.
  bool keyAccepted = true;

  /// What the key field handed over, so a test can check it went nowhere else.
  String? lastKey;

  /// A note's suggestion, for the empty state.
  final Map<String, String> suggestions = {};

  /// What [mediaLines] says under each note an answer read.
  final Map<String, String> media = {};

  @override
  Map<String, String> mediaLines(KapyMessage answer) => media;

  /// The answers whose change Undo can take back, and whose suggestion
  /// Apply can still make.
  final Set<String> undoable = {};
  final Set<String> applicable = {};

  @override
  bool canUndo(KapyMessage answer) => undoable.contains(answer.id);

  @override
  void undo(KapyMessage answer) => calls.add('undo:${answer.id}');

  @override
  void markTask(KapyMessage answer) => calls.add('markTask:${answer.id}');

  @override
  void takeStep(KapyStep step) => calls.add('step:${step.kind.name}');

  @override
  bool canApply(KapyMessage answer) => applicable.contains(answer.id);

  /// Answers New note can keep, and what keeping one gives.
  final Set<String> savable = {};
  ({String? noteId, String? refused}) saved = (noteId: 'made', refused: null);

  @override
  bool canSaveAsNote(KapyMessage answer) => savable.contains(answer.id);

  @override
  ({String? noteId, String? refused}) saveAsNote(
    KapyChat chat,
    KapyMessage answer,
  ) {
    calls.add('saveAsNote:${answer.id}');
    return saved;
  }

  /// Whether [saveDraftEdit] keeps an edit, as the engine does: a question
  /// saying so and an answer holding the whole draft.
  bool draftEdits = true;

  @override
  Future<void> askAboutDraft(
    KapyChat chat,
    String draftId,
    String words, {
    String? version,
  }) async => calls.add(
    'askAboutDraft:${chat.id}:$draftId:$words'
    '${version == null ? '' : ':$version'}',
  );

  /// Posts (KAP-1079): the network the next is written for, whether one
  /// was asked for before, the notes Make a post starts from, and the
  /// words of the note each post draft came from.
  PostNetwork network = PostNetwork.linkedin;
  bool madePosts = false;
  Set<String> postNotes = {};
  Map<String, String> postNotesText = {};

  @override
  PostNetwork get postNetwork => network;

  @override
  bool get postsMade => madePosts;

  @override
  bool canMakePost(String noteId) => postNotes.contains(noteId);

  @override
  Future<void> makePost(String noteId, {PostNetwork? network}) async =>
      calls.add('makePost:$noteId${network == null ? '' : ':${network.wire}'}');

  @override
  Future<void> writePostFor(
    KapyChat chat,
    String draftId,
    PostNetwork network,
  ) async {
    calls.add('writePostFor:${chat.id}:$draftId:${network.wire}');
    this.network = network;
  }

  @override
  Future<void> makeAnotherPost(
    KapyChat chat,
    String draftId,
    String label,
  ) async => calls.add('makeAnotherPost:${chat.id}:$draftId:$label');

  @override
  List<String> postSources(KapyChat chat, String draftId) =>
      postNotesText.containsKey(draftId) ? const ['day'] : const [];

  /// Whether a post with [postNotesText] came from a day's My day.
  bool postsFromDay = true;

  @override
  bool postFromDay(KapyChat chat, String draftId) =>
      postsFromDay && postNotesText.containsKey(draftId);

  @override
  String? postNoteText(KapyChat chat, String draftId) => postNotesText[draftId];

  @override
  bool saveDraftEdit(KapyChat chat, String draftId, String text) {
    calls.add('saveDraftEdit:${chat.id}:$draftId:$text');
    final draft = latestDraft(chat.messages, draftId);
    if (!draftEdits || draft == null) return false;
    final at = DateTime(2026, 11, 17, 12, 30);
    final count = chat.messages.length;
    _current = KapyChat(
      id: chat.id,
      title: chat.title,
      createdAt: chat.createdAt,
      updatedAt: at,
      model: chat.model,
      messages: [
        ...chat.messages,
        KapyMessage(
          id: 'edit-q$count',
          role: KapyRole.user,
          text: draftEditedQuestion(draft.title),
          at: at,
        ),
        KapyMessage(
          id: 'edit-a$count',
          role: KapyRole.assistant,
          text: editedDraft(draft, text),
          at: at,
        ),
      ],
    );
    notifyListeners();
    return true;
  }

  /// Whether a draft can be kept in a note, what keeping one gives, and
  /// what its Undo says, with how many times it was asked.
  bool keepsDrafts = true;
  ({String? noteId, String? refused}) draftKept = (
    noteId: 'kept',
    refused: null,
  );
  bool draftUndoWorks = true;
  int draftUndos = 0;

  @override
  bool get canKeepDrafts => keepsDrafts;

  KapyDraftKept _kept() => (
    noteId: draftKept.noteId,
    refused: draftKept.refused,
    undo: draftKept.noteId == null
        ? null
        : () {
            draftUndos++;
            return draftUndoWorks;
          },
  );

  @override
  KapyDraftKept saveDraftAsNote(
    KapyChat chat,
    String draftId,
    String messageId,
  ) {
    calls.add('saveDraftAsNote:$draftId:$messageId');
    return _kept();
  }

  @override
  KapyDraftKept addDraftToNote(
    KapyChat chat,
    String draftId,
    String messageId,
    String noteId,
  ) {
    calls.add('addDraftToNote:$draftId:$messageId:$noteId');
    return _kept();
  }

  /// Answers that offer Try again.
  final Set<String> retryable = {};

  @override
  bool canTryAgain(KapyChat chat, KapyMessage answer) =>
      retryable.contains(answer.id);

  @override
  Future<void> tryAgain({KapyModel? model}) async =>
      calls.add('tryAgain${model == null ? '' : ':${model.id}'}');

  @override
  void applySuggestion(KapyMessage answer) => calls.add('apply:${answer.id}');

  @override
  Future<void> answerWithoutSearching() async =>
      calls.add('answerWithoutSearching');

  /// Each search of the answer on its way, as [searching] says it.
  List<KapySearchLine> searchLines = const [];

  @override
  List<KapySearchLine> get searching => searchLines;

  /// What the answer on its way is looking up, as [looking] says it.
  String? lookingLine;

  @override
  String? get looking => lookingLine;

  bool _webSearch = true;

  @override
  bool get webSearch => _webSearch;

  @override
  set webSearch(bool value) {
    calls.add('webSearch:$value');
    _webSearch = value;
    notifyListeners();
  }

  @override
  void dismissSuggestion(KapyMessage answer) =>
      calls.add('dismiss:${answer.id}');

  set pro(bool value) {
    _pro = value;
    notifyListeners();
  }

  /// Puts the fake in a state and tells whoever is listening.
  void set({
    List<KapyChat>? chats,
    KapyChat? current,
    bool clearCurrent = false,
    DeviceModelState? device,
    List<KapyAccountState>? accounts,
    CloudUsage? cloudUsage,
    KapyPending? pending,
    bool clearPending = false,
    bool? answering,
    KapyModel? model,
    KapyTranslationDraft? draft,
    bool clearDraft = false,
  }) {
    if (chats != null) chatList = chats;
    if (current != null) _current = current;
    if (clearCurrent) _current = null;
    if (device != null) deviceState = device;
    if (accounts != null) accountList = accounts;
    if (cloudUsage != null) usage = cloudUsage;
    if (pending != null) _pending = pending;
    if (clearPending) _pending = null;
    if (answering != null) _answering = answering;
    if (model != null) _model = model;
    if (draft != null) _draft = draft;
    if (clearDraft) _draft = null;
    notifyListeners();
  }

  @override
  bool get enabled => _enabled;
  @override
  set enabled(bool value) {
    calls.add('enabled:$value');
    _enabled = value;
    notifyListeners();
  }

  @override
  bool get isPro => _pro;

  /// The days of Pro a new account starts with, for somebody signed out;
  /// none unless a test sets it.
  int? trialOffer;

  @override
  int? get newAccountTrialDays => trialOffer;

  /// Set to say Pro's chats are not syncing (signed out, sync off): left
  /// null, they sync whenever the account is Pro.
  bool? syncing;

  @override
  bool get chatsSync => syncing ?? _pro;

  /// What Kapy AI remembers, for Settings; none unless a test sets it. Its
  /// changes are told on, as the controller tells them.
  set memoryStore(KapyMemories? value) {
    _memoryStore?.removeListener(notifyListeners);
    _memoryStore = value?..addListener(notifyListeners);
  }

  KapyMemories? _memoryStore;

  @override
  KapyMemories? get memories => _memoryStore;

  /// The Remembered line under each message, by message id.
  final Map<String, KapyMemoryNote> memoryNotes = {};

  @override
  KapyMemoryNote? memoryNote(String messageId) => memoryNotes[messageId];

  @override
  void undoMemory(String messageId) {
    calls.add('undoMemory:$messageId');
    if (memoryNotes[messageId] case final note?) {
      memoryNotes[messageId] = note.undo;
    }
    notifyListeners();
  }

  /// Set to say the book holds a recap.
  bool recaps = false;

  @override
  bool get hasRecaps => recaps;

  @override
  KapyModel get defaultModel => _default;
  @override
  set defaultModel(KapyModel model) {
    calls.add('defaultModel:${model.id}');
    _default = model;
    notifyListeners();
  }

  @override
  DeviceModelState get device => deviceState;
  @override
  void downloadDeviceModel() => calls.add('downloadDeviceModel');
  bool onMobileData = false;
  @override
  Future<bool> deviceDownloadOnMobileData() async => onMobileData;
  @override
  void downloadDeviceModelOnWifi() => calls.add('downloadDeviceModelOnWifi');
  @override
  void cancelDeviceDownload() => calls.add('cancelDeviceDownload');
  @override
  Future<void> removeDeviceModel() async => calls.add('removeDeviceModel');

  @override
  CloudUsage? get cloudUsage => usage;

  @override
  List<KapyAccountState> get accounts => accountList;

  @override
  List<KapyChat> get chats => chatList;
  @override
  KapyChat? get current => _current;

  @override
  KapyModel get model => _model;
  @override
  void pickModel(KapyModel model) {
    calls.add('pickModel:${model.id}');
    _model = model;
    notifyListeners();
  }

  @override
  void newChat() {
    calls.add('newChat');
    _current = null;
    notifyListeners();
  }

  @override
  void openChat(String id) {
    calls.add('openChat:$id');
    _current = chatList.firstWhere((chat) => chat.id == id);
    notifyListeners();
  }

  @override
  void renameChat(String id, String title) {
    calls.add('renameChat:$id:$title');
  }

  @override
  void deleteChat(String id) {
    calls.add('deleteChat:$id');
    chatList = [
      for (final chat in chatList)
        if (chat.id != id) chat,
    ];
    notifyListeners();
  }

  @override
  Future<void> clearHistory() async {
    calls.add('clearHistory');
    chatList = const [];
    _current = null;
    notifyListeners();
  }

  /// What each question picked besides "This note".
  final List<List<KapyMention>> askedMentions = [];

  /// What each question carried attached.
  final List<List<KapyAttachment>> askedAttached = [];

  /// What [attachFiles] and [attachPicture] hand back, in turn.
  final List<KapyAttachBatch> attachBatches = [];

  /// The attachments let go of before they were sent.
  final List<KapyAttachment> letGoOf = [];

  @override
  Future<KapyAttachBatch> attachFiles(
    List<XFile> files, {
    int room = KapyAttachment.perQuestion,
  }) async {
    calls.add('attachFiles:${files.map((file) => file.name).join(',')}:$room');
    return attachBatches.isEmpty
        ? const KapyAttachBatch()
        : attachBatches.removeAt(0);
  }

  @override
  Future<KapyAttachBatch> attachPicture(
    Uint8List bytes, {
    String name = 'Pasted picture.png',
  }) async {
    calls.add('attachPicture:${bytes.length}');
    return attachBatches.isEmpty
        ? const KapyAttachBatch()
        : attachBatches.removeAt(0);
  }

  @override
  void letGo(KapyAttachment attachment) => letGoOf.add(attachment);

  /// The attachments put back in the composer to ask again.
  final List<KapyAttachment> heldAgain = [];

  @override
  void holdAgain(KapyAttachment attachment) => heldAgain.add(attachment);

  /// The files [attachmentFile] hands back, by hash.
  final Map<String, File> attachmentFiles = {};

  @override
  Future<File?> attachmentFile(KapyAttachment attachment) async =>
      attachmentFiles[attachment.hash];

  /// What [noteMedia] refuses with, when set.
  String? noteMediaRefusal;

  @override
  Future<List<NoteAttachmentRef>> noteMedia(
    List<KapyAttachment> attached,
  ) async {
    calls.add('noteMedia:${attached.map((file) => file.name).join(',')}');
    if (noteMediaRefusal case final refusal?) throw McpRefusal(refusal);
    return [for (final file in attached) file.toNoteRef(key: Uint8List(32))];
  }

  @override
  Future<void> ask(
    String question, {
    String? onScreen,
    KapyRecordingRef? recording,
    RecapPeriod? period,
    List<KapyMention> mentions = const [],
    List<KapyAttachment> attached = const [],
  }) async {
    askedMentions.add(mentions);
    askedAttached.add(attached);
    calls.add(switch ((recording, period)) {
      (final recording?, _) => 'askRecording:$question:${recording.hash}',
      (_, final period?) => 'askPeriod:$question:${period.label}',
      _ => 'ask:$question:${onScreen ?? ''}',
    });
    if (recording != null) {
      // As the engine does: a question about a recording goes on its chat,
      // or starts one.
      final at = DateTime(2026, 11, 19, 10, 42);
      final chat = _current?.recording == recording
          ? _current!
          : KapyChat(
              id: 'recording-chat-${chatList.length + 1}',
              title: question,
              createdAt: at,
              updatedAt: at,
              model: _model,
              recording: recording,
            );
      _current = KapyChat(
        id: chat.id,
        title: chat.title,
        createdAt: chat.createdAt,
        updatedAt: at,
        model: chat.model,
        recording: recording,
        messages: [
          ...chat.messages,
          KapyMessage(
            id: 'q${chat.messages.length}',
            role: KapyRole.user,
            text: question,
            at: at,
          ),
        ],
      );
      chatList = [_current!, ...chatList.where((c) => c.id != chat.id)];
    }
    _answering = true;
    notifyListeners();
  }

  @override
  String? suggestionFor(String noteId) => suggestions[noteId];

  @override
  void periodsChanged() {
    calls.add('periodsChanged');
    super.periodsChanged();
  }

  @override
  bool get answering => _answering;
  @override
  KapyPending? get pending => _pending;
  @override
  KapyTranslationDraft? get draft => _draft;

  @override
  Future<void> proceed() async {
    calls.add('proceed');
    _pending = null;
    notifyListeners();
  }

  @override
  Future<void> answerWith(KapyModel model) async {
    calls.add('answerWith:${model.id}');
    _pending = null;
    notifyListeners();
  }

  @override
  void dismissPending() {
    calls.add('dismissPending');
    _pending = null;
    notifyListeners();
  }

  @override
  Future<bool> saveOpenRouterKey(String key) async {
    calls.add('saveOpenRouterKey');
    lastKey = key;
    return keyAccepted;
  }

  @override
  Future<void> removeOpenRouterKey() async => calls.add('removeOpenRouterKey');

  @override
  Future<void> checkCodex() async => calls.add('checkCodex');
  @override
  void allowCodex(bool allowed) => calls.add('allowCodex:$allowed');

  @override
  Future<void> checkClaudeCode() async => calls.add('checkClaudeCode');
  @override
  void allowClaudeCode(bool allowed) => calls.add('allowClaudeCode:$allowed');
}
