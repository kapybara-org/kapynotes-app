import 'dart:async';
import 'dart:convert';
import 'dart:io' show Directory, File, Platform;
import 'dart:math';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:file_selector/file_selector.dart' show XFile;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show TextRange;
import 'package:flutter/widgets.dart' show StringCharacters;
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../audio/audio_decode.dart';
import '../audio/in_app_sound.dart';
import '../billing/billing.dart';
import '../core/haptics.dart';
import '../core/keyring.dart';
import '../core/platform.dart';
import '../data/local_store.dart';
import '../calc/engine.dart';
import '../data/note.dart';
import '../data/shown_results.dart';
import '../data/note_attachment.dart';
import '../data/note_format.dart' show NoteFormatRange;
import '../data/notes_store.dart';
import '../files/file_opener.dart'
    show FileHandoffOutcome, canOpenAttachmentFiles, openAttachmentFile;
import '../mcp/mcp_library.dart';
import '../notify/day_check_in.dart';
import '../recaps/recap_lines.dart' show recapTitle;
import '../recaps/recap_period.dart';
import '../recaps/recap_record.dart' show recapChatOf;
import '../recaps/recap_story.dart';
import '../speech/languages.dart';
import '../speech/live_translation.dart';
import '../speech/transcriber.dart';
import '../sync/config.dart';
import '../sync/key_store.dart';
import '../sync/sync_api.dart' show appHeader, protocolHeader, protocolVersion;
import '../ui/editor/change_wash.dart';
import 'answer_calc.dart';
import 'answer_engine.dart';
import 'answer_handles.dart';
import 'answer_markdown.dart';
import 'asked_span.dart';
import 'cloud_client.dart';
import 'device_model.dart';
import 'kapy_ai.dart';
import 'meeting_brief.dart';
import 'kapy_ai_store.dart';
import 'kapy_attachment.dart';
import 'kapy_chat_book.dart';
import 'kapy_memory.dart';
import 'kapy_pages.dart';
import 'local_tools.dart';
import 'media_native.dart';
import 'lookups.dart';
import 'memory_words.dart';
import 'kapy_actions.dart';
import 'kapy_facts.dart';
import 'note_actions.dart';
import 'note_media.dart';
import 'open_router.dart';
import 'period_scope.dart';
import 'post_text.dart';
import 'posts.dart';
import 'recording_context.dart';
import 'recording_translation.dart';
import 'retrieval.dart';
import 'talk/kapy_talk.dart';
import 'talk/talk_audio.dart';
import 'talk/talk_hearing.dart';
import 'talk/talk_protocol.dart';
import 'talk/talk_socket.dart'
    show TalkConnector, WebSocketTalkConnection, appVersion;
import 'task_note.dart';
import 'task_note_media.dart';
import 'tool_helper.dart';

/// Kapy AI's engine: chats, models, accounts, and the answer to each
/// question, with every state that can hold one up.
///
/// Built once, beside the voice summaries it shares a model with:
///
/// ```dart
/// KapyAiController(
///   store: widget.store,
///   notes: widget.notes,
///   device: PlatformDeviceModel(
///     apple: AppleSummarizer(),
///     gemma: _gemma!,
///     models: _localModels!,
///   ),
///   billing: widget.account?.billing,
///   token: () => widget.account?.token,
/// )
/// ```
///
/// Everything else has a default: the API at [kApiBaseUrl], the keychain
/// for the OpenRouter key, the Codex and Claude Code programs on this
/// computer, the process environment (where [appSandboxVariable] says the
/// app is sandboxed), and the macOS helper that runs both tools for a
/// sandboxed app, which offers them only when that helper answers. Tests
/// pass their own.
///
/// Nothing happens at construction: no disk scan, no keychain read, no
/// network, no program run. The first read of [device], [accounts] or
/// [cloudUsage], or the first question, starts that, so a build or a person
/// that never opens the panel pays nothing for it.
///
/// Hidden notes never reach a model: [retrieve] skips them, and
/// [readableNotes] checks every note again on its way out.
class KapyAiController extends KapyAi {
  KapyAiController({
    required LocalStore store,
    required NotesStore notes,
    required DeviceModel device,
    LiveTranslationEngine? translator,
    Billing? billing,
    KapyChatBook? chats,
    KapyMemories? memories,
    String? Function()? token,
    http.Client? client,
    SecureStore? secrets,
    LocalTool? codex,
    LocalTool? claudeCode,
    Uri? apiBaseUrl,
    DateTime Function()? now,
    Map<String, String>? environment,
    ToolHelper? toolHelper,
    NoteMediaReader? media,
    KapyAttachmentStore? attachments,
    Transcriber? Function()? transcriber,
    Transcriber? Function()? cloudAudio,
    McpLibrary? library,
    bool Function()? markdownNote,
    CalcEngine? Function()? calculator,
    String Function()? deviceId,
    String? Function()? talkLanguage,
    int Function()? firstWeekday,
  }) : _store = KapyAiStore(store),
       _firstWeekday = firstWeekday ?? (() => DateTime.monday),
       _deviceId = deviceId ?? (() => ''),
       _talkLanguage = talkLanguage ?? (() => null),
       _apiBaseUrl = apiBaseUrl ?? Uri.parse(kApiBaseUrl),
       _attachments = attachments ?? KapyAttachmentStore(),
       _library = library,
       _calculator = calculator,
       _markdownNote = markdownNote ?? (() => true),
       _book =
           chats ?? KapyChatBook(store, ready: () => notes.isLoaded, now: now),
       _memories = memories ?? KapyMemories(store, now: now),
       _notes = notes,
       _device = device,
       _translator = translator,
       _billing = billing,
       _token = token ?? (() => null),
       _now = now ?? DateTime.now,
       _sandboxed = (environment ?? Platform.environment).containsKey(
         appSandboxVariable,
       ),
       _toolHelper = toolHelper ?? MacToolHelper() {
    _media =
        media ??
        NoteMediaReader(
          blobs: notes.blobs,
          native: const PlatformMediaNative(),
          cache: () async => Directory(
            '${(await getApplicationSupportDirectory()).path}/ai-media',
          ),
          transcriber: transcriber,
          cloudAudio: cloudAudio,
          attachments: _attachments.blobs,
        );
    final helper = _sandboxed ? _toolHelper : null;
    _codex = codex ?? CodexCli(helper: helper);
    _claudeCode = claudeCode ?? ClaudeCodeCli(helper: helper);
    final web = _web = client ?? http.Client();
    _cloud = KapyCloudClient(baseUrl: _apiBaseUrl, token: _token, client: web);
    _openRouter = OpenRouterAccount(
      secrets: secrets ?? defaultSecureStore(),
      client: web,
    );
    _wasPro = isPro;
    _wasSignedIn = _signedIn;
    _wasOffer = newAccountTrialDays;
    _device.addListener(_onDevice);
    _notes.addListener(_onNotes);
    _billing?.addListener(_onBilling);
    _book.addListener(_notify);
    _memories.addListener(_notify);
    inAppSound.playing.addListener(_onPlaying);
    inAppSound.recording.addListener(_onRecording);
    unawaited(_memories.load());
  }

  final KapyAiStore _store;
  final Uri _apiBaseUrl;

  /// This device, as the server knows it, so a talk on another device is
  /// told apart from this one opening again.
  final String Function() _deviceId;

  /// What the person speaks, as voice notes are set to, for the listener.
  final String? Function() _talkLanguage;

  /// The day weeks start on, for "this week" and "last week".
  final int Function() _firstWeekday;

  /// Reads the pictures, videos and files of the notes a question reads.
  late final NoteMediaReader _media;

  /// The files attached to questions, kept on this device.
  final KapyAttachmentStore _attachments;

  /// What the composers hold for the next question, by hash, so a sweep
  /// leaves them.
  final Set<String> _drafted = {};
  final KapyChatBook _book;
  final KapyMemories _memories;
  final NotesStore _notes;
  final DeviceModel _device;

  /// The device's own translator, where it has one. Translate to… goes to
  /// it first, so a pair it has never leaves the device.
  final LiveTranslationEngine? _translator;
  final Billing? _billing;
  final String? Function() _token;
  final DateTime Function() _now;
  final bool _sandboxed;
  final ToolHelper _toolHelper;

  /// What changes notes for an answer. Without it, a question that asks
  /// for a change gets words, as every question did before.
  final McpLibrary? _library;

  /// The calculator the notes show their results with, so a question reads
  /// them too.
  final CalcEngine? Function()? _calculator;
  final bool Function() _markdownNote;

  /// A sandboxed macOS app's helper answered: Codex and Claude Code run
  /// through it.
  bool _helperReady = false;
  late final LocalTool _codex;
  late final LocalTool _claudeCode;
  late final KapyCloudClient _cloud;
  late final http.Client _web;
  late final OpenRouterAccount _openRouter;

  Future<void>? _started;
  String? _currentId;

  /// Picked with no chat open: the model the next new chat starts with.
  KapyModel? _next;
  KapyPending? _pending;
  bool _answering = false;
  KapyTranslationDraft? _draft;

  /// The parts of a translation that came back before another failed, by
  /// the question they answer, what made them and what each part sent, so
  /// Try again asks only for the rest.
  ({String question, KapyModel using, List<String> sent, List<String> done})?
  _translated;

  /// The question the device's translator couldn't translate after all, so
  /// it and its Try again go to the cloud.
  String? _declinedOnDevice;

  /// The note open beside the held question, kept for Try again.
  String? _heldOnScreen;

  /// The latest answer being written again, after it, as another version
  /// of it, until one is written.
  String? _again;

  /// This session's questions that ask to change a draft, by question id:
  /// the draft's id, so Try again sends it again too.
  final _draftAsks = <String, String>{};

  /// Of those, the ones that change a version other than the latest, by
  /// question id: the answer holding that version.
  final _draftVersionAsks = <String, String>{};

  /// This session's questions that ask for a post (KAP-1079), by question
  /// id, so Try again writes it again as one.
  final _postAsks = <String, _PostAsk>{};

  /// A post asked for, for the window to show its chat, and one written,
  /// for the panel to open its draft: each taken once.
  ({String chatId})? _postAsked;
  ({String chatId, String draftId})? _postWritten;

  /// This session's Undo for each answer that changed the notes, and the
  /// suggestions held for the person's Apply, by answer id.
  final _undos = <String, McpUndo>{};
  final _suggestions = <String, _Suggestion>{};

  /// The question held at the notice before the first search.
  String? _askedFirst;

  /// The question to answer without searching the web, chosen at the notice.
  String? _withoutSearch;

  /// The question to search the web for, with the words agreed to at the
  /// notice.
  ({String id, List<String> words, String? agreed})? _searchFor;

  /// Each search for the answer on its way.
  List<KapySearchLine> _searching = const [];

  /// What Kapy AI Cloud is looking up on this device for the answer under
  /// way, as the person reads it, until the answer starts.
  String? _looking;

  /// Seen moving since the download ask, so a download that has not begun
  /// yet is not mistaken for one that failed.
  bool _downloadMoved = false;

  final Map<KapyAccountKind, LocalToolCheck> _checks = {};
  late bool _wasPro;
  late bool _wasSignedIn;
  int? _wasOffer;
  bool _disposed = false;

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  /// Everything the panel needs and the constructor must not do, once.
  Future<void> _ready() => _started ??= _start();

  @override
  Future<void> ready() => _ready();

  Future<void> _start() async {
    try {
      await KeyringStatus.probe();
      await Future.wait([_device.refresh(), _openRouter.load()]);
    } catch (error) {
      debugPrint(
        'KapyNotes: Kapy AI could not look at its models: ${error.runtimeType}',
      );
    }
    unawaited(_refreshUsage());
    unawaited(_media.warm());
    unawaited(_sweepAttachments());
    if (_sandboxed && AppPlatform.isMacOS) {
      _helperReady = await _toolHelper.available();
    }
    for (final tool in [_codex, _claudeCode]) {
      if (_toolPlatform(tool.kind)) unawaited(_check(tool));
    }
    _notify();
  }

  // -------------------------------------------------------------------------
  // Settings and models

  @override
  bool get enabled => _store.enabled;

  @override
  set enabled(bool value) {
    if (value == enabled) return;
    _store.enabled = value;
    // Nothing of Kapy AI is left on screen to end a call from.
    if (!value) hangUp();
    _notify();
  }

  @override
  bool get webSearch => _store.webSearch;

  @override
  set webSearch(bool value) {
    if (value == webSearch) return;
    _store.webSearch = value;
    _notify();
  }

  @override
  List<KapySearchLine> get searching => _searching;

  @override
  String? get looking => _looking;

  /// Pro or its trial. Unknown counts as Free here, unlike voice: Kapy AI
  /// Cloud refuses Free anyway, and a default that falls back for a moment
  /// at launch costs nothing, since the stored choice is never rewritten.
  @override
  bool get isPro => _billing?.hasPro ?? false;

  bool get _signedIn => _token() != null;

  void _onBilling() {
    final offer = newAccountTrialDays;
    if (isPro == _wasPro && _signedIn == _wasSignedIn) {
      if (offer == _wasOffer) return;
      _wasOffer = offer;
      return _notify();
    }
    _wasOffer = offer;
    if (isPro != _wasPro && _started != null) unawaited(_refreshUsage());
    if (_signedIn != _wasSignedIn) {
      // Another account may come next: it is asked about afresh, and the
      // call this one was paying for ends.
      if (!_signedIn) {
        _store.setTalkOffered(false, null);
        hangUp();
      }
      unawaited(_askTalk());
    }
    _wasPro = isPro;
    _wasSignedIn = _signedIn;
    // Signed in or upgraded from the card: the held question goes ahead, or
    // the card asks only for what is still missing.
    if (_pending is KapyCloudLocked) {
      _pending = null;
      unawaited(_answer());
    }
    _notify();
  }

  Future<void> _refreshUsage() async {
    if (!isPro) return;
    try {
      await _cloud.fetchUsage();
      _notify();
    } on AnswerFailure {
      // The row reads without a count until the server answers.
    }
  }

  // -------------------------------------------------------------------------
  // Whether this account may talk

  /// How long the server's word on talking holds before the app, coming
  /// back to the front, asks again: so Talk shows within hours of talking
  /// being switched on.
  static const Duration talkRecheck = Duration(hours: 3);

  @override
  bool get talkOffered => _signedIn && _store.talkOffered;

  @override
  String get talkVoice => _store.talkVoice;

  @override
  TalkSensitivity get talkSensitivity => _store.talkSensitivity;

  @override
  set talkSensitivity(TalkSensitivity value) {
    if (value == talkSensitivity) return;
    _store.talkSensitivity = value;
    _talk?.setSensitivity(value);
    notifyListeners();
  }

  @override
  set talkVoice(String value) {
    if (value == _store.talkVoice) return;
    _store.talkVoice = value;
    notifyListeners();
  }

  @override
  void checkTalk() {
    final asked = _store.talkAskedAt;
    if (asked != null && _now().difference(asked).abs() < talkRecheck) return;
    unawaited(_askTalk());
  }

  bool _askingTalk = false;
  bool _askTalkAgain = false;

  /// `GET /voice/usage`: 404 is talking off for this account; any other
  /// answer from the server (talk time, sign in, Pro needed) means it is on.
  /// Offline or a server error leaves what it last said.
  Future<void> _askTalk() async {
    final token = _token();
    if (token == null) return;
    if (_askingTalk) {
      _askTalkAgain = true;
      return;
    }
    _askingTalk = true;
    try {
      final version = await appVersion();
      final response = await _web
          .get(
            _apiBaseUrl.resolve(talkUsagePath),
            headers: {
              'authorization': 'Bearer $token',
              protocolHeader: '$protocolVersion',
              appHeader: ?version,
            },
          )
          .timeout(const Duration(seconds: 20));
      final status = response.statusCode;
      // An answer about an account no longer signed in is no answer.
      if (status >= 500 || _disposed || _token() != token) return;
      final offered = status != 404;
      final changed = offered != _store.talkOffered;
      _store.setTalkOffered(offered, _now());
      if (changed) _notify();
    } on Object {
      // Offline: Talk stays as it was.
    } finally {
      _askingTalk = false;
      if (_askTalkAgain && !_disposed) {
        _askTalkAgain = false;
        unawaited(_askTalk());
      }
    }
  }

  /// The device's model, when it has one it could ever run.
  KapyModel? get _deviceModel =>
      _device.state.status == DeviceModelStatus.unavailable
      ? null
      : _device.state.model;

  @override
  KapyModel get defaultModel {
    final stored = _store.defaultModel;
    if (stored != null && _usable(stored)) return stored;
    // Whatever someone picked stays their pick. Kapy AI says why it cannot
    // answer and offers what else could, rather than switching for them.
    if (stored != null) return _sameChoice(stored) ?? stored;
    return isPro ? KapyModel.cloud : _fallback;
  }

  @override
  set defaultModel(KapyModel model) {
    _store.defaultModel = model;
    _notify();
  }

  /// Whether [model] can be picked here and now. Own accounts count while
  /// they are offered: one that has since signed out says so when asked,
  /// rather than the chat quietly moving to another model. A signed-in tool
  /// that no longer lists the model, because its catalogue changed or the
  /// model now brings a tool of its own, does not count.
  /// Whether [model] can answer for this person right now.
  bool _usable(KapyModel model) => switch (model.kind) {
    KapyModelKind.cloud => isPro,
    // A device model counts only when it can actually answer: the device may
    // be reporting that nothing here can run, in [DeviceModelState.note].
    KapyModelKind.device => model == _deviceModel && _device.state.note == null,
    KapyModelKind.codex => _toolModelUsable(KapyAccountKind.codex, model),
    KapyModelKind.claudeCode => _toolModelUsable(
      KapyAccountKind.claudeCode,
      model,
    ),
    // A key is checked when it is used: a rejected one comes back as an
    // account error, which is the card that offers the alternatives.
    KapyModelKind.openRouter => true,
  };

  bool _toolModelUsable(KapyAccountKind kind, KapyModel model) {
    if (!_offered(kind)) return false;
    final check = _checks[kind];
    return check?.status != KapyAccountStatus.connected ||
        check!.models.contains(model);
  }

  /// What answers when the chosen model cannot: the device's own, then
  /// Kapy AI Cloud on Pro, then the first account model there is.
  KapyModel get _fallback {
    final device = _deviceModel;
    if (device != null) return device;
    if (isPro) return KapyModel.cloud;
    for (final account in accounts) {
      if (account.enabled && account.models.isNotEmpty) {
        return account.models.first;
      }
    }
    return KapyModel.cloud;
  }

  @override
  KapyModel get model {
    final chosen = current?.model ?? _next ?? defaultModel;
    if (_usable(chosen)) return chosen;
    // A chat's own model is the person's choice too, so it is never swapped for
    // another one: the pending state says why it cannot answer instead.
    return _sameChoice(chosen) ?? chosen;
  }

  /// What answers for [chosen] when it can no longer be picked, if that is
  /// the same choice to a person rather than a different model: the device's
  /// model in place of another device model, and Codex's one offered model in
  /// place of one Codex no longer lists, since a person only ever sees Codex.
  KapyModel? _sameChoice(KapyModel chosen) {
    final same = switch (chosen.kind) {
      KapyModelKind.device => _deviceModel,
      KapyModelKind.codex => _checks[KapyAccountKind.codex]?.models.firstOrNull,
      _ => null,
    };
    return same != null && _usable(same) ? same : null;
  }

  @override
  void pickModel(KapyModel model) {
    final chat = current;
    if (chat == null) {
      _next = model;
    } else {
      _replace(_edit(chat, model: model));
    }
    _notify();
  }

  @override
  DeviceModelState get device {
    unawaited(_ready());
    return _device.state;
  }

  @override
  void downloadDeviceModel() => _device.download();

  @override
  Future<bool> deviceDownloadOnMobileData() => _device.onMobileData();

  @override
  void downloadDeviceModelOnWifi() {
    _device.downloadOnWifi();
    dismissPending();
  }

  @override
  void cancelDeviceDownload() => _device.cancel();

  @override
  Future<void> removeDeviceModel() => _device.remove();

  void _onDevice() {
    if (_pending is KapyDownloading) {
      final state = _device.state;
      switch (state.status) {
        case DeviceModelStatus.downloading:
          _downloadMoved = true;
          _pending = KapyDownloading(
            received: state.receivedBytes,
            total: state.totalBytes,
          );
        case DeviceModelStatus.ready || DeviceModelStatus.builtIn:
          _pending = null;
          unawaited(_answer());
        case DeviceModelStatus.notDownloaded when _downloadMoved:
          _pending = KapyFailed(
            "Couldn't download ${state.model?.label ?? 'the model'}. "
            'Try again.',
          );
        default:
          break;
      }
    }
    _notify();
  }

  @override
  CloudUsage? get cloudUsage {
    unawaited(_ready());
    return isPro ? _cloud.usage : null;
  }

  @override
  bool get onTrial => _billing?.trialRunning ?? false;

  @override
  int? get newAccountTrialDays => _billing?.newAccountTrialDays;

  @override
  KapyPending? recapHold(KapyModel model) {
    unawaited(_ready());
    return switch (_holdFor(model, cloudOnly: true)) {
      KapyCloudConsent() || KapyAccountConsent() => null,
      final held => held,
    };
  }

  @override
  AnswerEngine recapEngine(KapyModel model) => _engineFor(model);

  // -------------------------------------------------------------------------
  // Accounts

  @override
  List<KapyAccountState> get accounts {
    unawaited(_ready());
    return [
      for (final kind in [KapyAccountKind.codex, KapyAccountKind.claudeCode])
        if (_toolPlatform(kind)) _toolState(kind),
      _openRouter.state,
    ];
  }

  static bool _isTool(KapyAccountKind kind) =>
      kind == KapyAccountKind.codex || kind == KapyAccountKind.claudeCode;

  /// Codex and Claude Code: on a desktop, while their const is on, where
  /// the app is not sandboxed or its helper answered (a sandboxed app cannot
  /// run them itself; the Mac App Store build has no helper, so it never
  /// offers them).
  ///
  /// Not on Windows either, until a canary and a check that a timeout kills
  /// the whole process tree have passed on a Windows machine. The shim code
  /// in local_tools.dart stays for the day one does. Nor in the snap, whose
  /// confinement lets it run no program from outside the snap.
  bool _toolPlatform(KapyAccountKind kind) =>
      AppPlatform.isDesktop &&
      !AppPlatform.isWindows &&
      !AppPlatform.isSnap &&
      (!_sandboxed || _helperReady) &&
      switch (kind) {
        KapyAccountKind.codex => codexAvailable,
        KapyAccountKind.claudeCode => claudeCodeAvailable,
        KapyAccountKind.openRouter => false,
      };

  /// Offered on this platform and allowed by its switch.
  bool _offered(KapyAccountKind kind) =>
      !_isTool(kind) || (_toolPlatform(kind) && _store.isToolAllowed(kind));

  KapyAccountState _toolState(KapyAccountKind kind) {
    final check = _checks[kind];
    final allowed = _store.isToolAllowed(kind);
    final status = check?.status ?? KapyAccountStatus.notConnected;
    return KapyAccountState(
      kind: kind,
      status: status,
      models: allowed && status == KapyAccountStatus.connected
          ? check!.models
          : const [],
      enabled: allowed,
      trouble: check?.trouble,
    );
  }

  Future<void> _check(LocalTool tool) async {
    _checks[tool.kind] = await tool.check();
    _notify();
  }

  @override
  Future<void> checkCodex() => _check(_codex);

  @override
  void allowCodex(bool allowed) => _allow(KapyAccountKind.codex, allowed);

  @override
  Future<void> checkClaudeCode() => _check(_claudeCode);

  @override
  void allowClaudeCode(bool allowed) =>
      _allow(KapyAccountKind.claudeCode, allowed);

  void _allow(KapyAccountKind tool, bool allowed) {
    _store.allowTool(tool, allowed);
    _notify();
  }

  @override
  Future<bool> saveOpenRouterKey(String key) async {
    final saved = await _openRouter.save(key);
    _notify();
    return saved;
  }

  @override
  Future<void> removeOpenRouterKey() async {
    await _openRouter.remove();
    _notify();
  }

  // -------------------------------------------------------------------------
  // Chats

  /// The chats, without the recaps the book holds beside them.
  List<KapyChat> get _all => [
    for (final chat in _book.chats)
      if (chat.recap == null) chat,
  ];

  @override
  List<KapyChat> get chats => _all;

  @override
  bool get chatsSync => _book.syncing;

  @override
  bool get hasRecaps => _book.chats.any((chat) => chat.recap != null);

  @override
  KapyChat? get current {
    for (final chat in _all) {
      if (chat.id == _currentId) return chat;
    }
    return null;
  }

  @override
  void forgetMediaWords() => _media.forget();

  @override
  void newChat() {
    _currentId = null;
    _next = null;
    _pending = null;
    _again = null;
    _notify();
  }

  @override
  void openChat(String id) {
    if (!_all.any((chat) => chat.id == id)) return;
    _currentId = id;
    _pending = null;
    _again = null;
    _notify();
  }

  @override
  void renameChat(String id, String title) {
    final name = _oneLine(title);
    final chat = _chat(id);
    if (name.isEmpty || chat == null || chat.title == name) return;
    _replace(_edit(chat, title: name));
    _notify();
  }

  @override
  void deleteChat(String id) {
    if (_chat(id) == null) return;
    if (_currentId == id) {
      _currentId = null;
      _pending = null;
    }
    _book.delete(id);
    unawaited(_sweepAttachments());
  }

  @override
  Future<void> clearHistory() async {
    await _book.pull();
    _currentId = null;
    _pending = null;
    _book.clear();
    await _sweepAttachments();
  }

  KapyChat? _chat(String id) => _book.chat(id);

  /// Puts [chat] in place of the one with its id, at the top: every edit
  /// moves [KapyChat.updatedAt], and the list is newest first.
  void _replace(KapyChat chat) => _book.put(chat);

  KapyChat _edit(
    KapyChat chat, {
    String? title,
    KapyModel? model,
    List<KapyMessage>? messages,
  }) {
    final at = _now();
    return KapyChat(
      id: chat.id,
      title: title ?? chat.title,
      createdAt: chat.createdAt,
      updatedAt: at,
      model: model ?? chat.model,
      messages: messages ?? chat.messages,
      titleAt: title == null ? chat.titleAt : at,
      modelAt: model == null ? chat.modelAt : at,
      recording: chat.recording,
      recap: chat.recap,
      scope: chat.scope,
      talk: chat.talk,
    );
  }

  /// A chat is named by its first question on one line, cut after its last
  /// whole word that fits, or within the word when one word alone runs past
  /// the limit, and never inside a character.
  static String _titleFor(String question) {
    final shown = _oneLine(question).characters.toList();
    if (shown.length <= _titleLimit) return shown.join();
    var cut = _titleLimit;
    if (shown[cut] != ' ') {
      final space = shown.sublist(0, cut).lastIndexOf(' ');
      if (space >= _titleLimit ~/ 2) cut = space;
    }
    final head = shown.take(cut).join().trimRight();
    return '${head.replaceFirst(RegExp(r'[\s,;:–—-]+$'), '')}…';
  }

  static const int _titleLimit = 60;

  static String _oneLine(String text) =>
      text.replaceAll(RegExp(r'\s+'), ' ').trim();

  // -------------------------------------------------------------------------
  // Asking

  @override
  bool get answering => _answering;

  @override
  KapyPending? get pending => _pending;

  @override
  KapyTranslationDraft? get draft => _draft;

  @override
  Future<void> ask(
    String question, {
    String? onScreen,
    KapyRecordingRef? recording,
    RecapPeriod? period,
    List<KapyMention> mentions = const [],
    List<KapyAttachment> attached = const [],
  }) {
    // A post asked for in words is Make a post, from the notes it is about.
    if (recording == null && period == null && attached.isEmpty) {
      if (askedForPost(question) case final asked?) {
        if (_postNotesFor(question, onScreen: onScreen, mentions: mentions)
            case final from?) {
          return _askPost(
            from.notes,
            asked.network ?? postNetwork,
            question: question,
            title: from.title,
            announce: false,
          );
        }
      }
    }
    return _ask(
      question,
      onScreen: onScreen,
      recording: recording,
      period: period,
      mentions: mentions,
      attached: attached,
    );
  }

  Future<void> _ask(
    String question, {
    String? onScreen,
    KapyRecordingRef? recording,
    RecapPeriod? period,
    List<KapyMention> mentions = const [],
    List<KapyAttachment> attached = const [],
    String? draft,
    String? draftVersion,
    _PostAsk? post,
    bool announcePost = false,
  }) async {
    final text = question.trim();
    final files = attached.take(KapyAttachment.perQuestion).toList();
    if ((text.isEmpty && files.isEmpty) || _answering) return;
    for (final file in files) {
      _drafted.removeAll(file.hashes);
    }
    if (!_memories.loaded) await _memories.load();
    final asked = KapyMessage(
      id: NotesStore.newId(),
      role: KapyRole.user,
      text: text.length > AnswerRequest.maxQuestionChars
          ? text.substring(0, AnswerRequest.maxQuestionChars)
          : text,
      at: _now(),
      mentions: recording == null && period == null
          ? mentions.take(KapyMention.perQuestion).toList()
          : const [],
      attached: files,
    );
    if (draft != null) _draftAsks[asked.id] = draft;
    if (draftVersion != null) _draftVersionAsks[asked.id] = draftVersion;
    if (post != null) _postAsks[asked.id] = post;
    final chat = recording != null
        ? (current?.recording == recording ? current : null)
        : (current?.scope == period ? current : null);
    if (chat == null) {
      final at = _now();
      final translation = recording == null
          ? null
          : parseTranslationRequest(asked.text);
      final created = KapyChat(
        id: NotesStore.newId(),
        title: translation != null
            ? translationTitle(translation.scope, translation.language)
            : asked.text.isEmpty
            ? _titleFor(files.first.name)
            : _titleFor(asked.text),
        createdAt: at,
        updatedAt: at,
        model: model,
        messages: [asked],
        recording: recording,
        scope: recording == null ? period : null,
      );
      _currentId = created.id;
      _next = null;
      _replace(created);
    } else {
      _replace(_edit(chat, messages: [...chat.messages, asked]));
    }
    _heldOnScreen = onScreen;
    _pending = null;
    _again = null;
    if (post != null && announcePost) _postAsked = (chatId: current!.id);
    final said =
        (recording != null && parseTranslationRequest(asked.text) != null) ||
            files.isNotEmpty ||
            draft != null ||
            post != null
        ? null
        : _rememberFrom(asked);
    if (said != null) {
      _replace(
        _edit(
          current!,
          messages: [
            ...current!.messages,
            KapyMessage(
              id: NotesStore.newId(),
              role: KapyRole.assistant,
              text: said,
              at: _now(),
            ),
          ],
        ),
      );
      _notify();
      return;
    }
    _notify();
    await _answer();
  }

  // -------------------------------------------------------------------------
  // Attachments

  @override
  Future<KapyAttachBatch> attachFiles(
    List<XFile> files, {
    int room = KapyAttachment.perQuestion,
  }) => _drafting(
    _attachments.addFiles(
      files,
      room: room,
      maxBytes: kapyAttachmentMaxBytes(pro: isPro),
    ),
  );

  @override
  Future<KapyAttachBatch> attachPicture(
    Uint8List bytes, {
    String name = 'Pasted picture.png',
  }) => _drafting(
    _attachments.addPicture(
      bytes,
      name: name,
      maxBytes: kapyAttachmentMaxBytes(pro: isPro),
    ),
  );

  Future<KapyAttachBatch> _drafting(Future<KapyAttachBatch> adding) async {
    final batch = await adding;
    for (final file in batch.attached) {
      _drafted.addAll(file.hashes);
    }
    return batch;
  }

  @override
  void letGo(KapyAttachment attachment) =>
      _drafted.removeAll(attachment.hashes);

  @override
  void holdAgain(KapyAttachment attachment) =>
      _drafted.addAll(attachment.hashes);

  @override
  Future<File?> attachmentFile(KapyAttachment attachment) =>
      _attachments.fileFor(attachment);

  @override
  Future<bool> openAttachment(KapyAttachment attachment) async {
    if (!canOpenAttachmentFiles) return false;
    final ref = attachment.toNoteRef(key: Uint8List(32));
    final outcome = await openAttachmentFile(
      ref is NoteFileRef
          ? ref
          : NoteFileRef(
              offset: 0,
              hash: attachment.hash,
              key: ref.key,
              mime: attachment.mime,
              bytes: attachment.bytes,
              name: attachment.name,
            ),
      store: _attachments.blobs,
    );
    return outcome == FileHandoffOutcome.done;
  }

  @override
  Future<List<NoteAttachmentRef>> noteMedia(List<KapyAttachment> attached) =>
      noteMediaOf(
        attached,
        from: _attachments.blobs,
        to: _notes.blobs,
        decoder: const AudioDecoder(),
      );

  /// Deletes the attached files no chat or composer holds any more, and the
  /// words made from them, once the chats have been read.
  Future<void> _sweepAttachments() async {
    if (!_notes.isLoaded) return;
    final live = {
      ..._drafted,
      for (final chat in _book.chats)
        for (final message in chat.messages)
          for (final file in message.attached) ...file.hashes,
    };
    try {
      final before = await _attachments.blobs.stored();
      await _attachments.sweep(live);
      final after = await _attachments.blobs.stored();
      await _media.forgetWords(before.difference(after));
    } catch (error) {
      debugPrint(
        'KapyNotes: Kapy AI could not tidy its attachments: '
        '${error.runtimeType}',
      );
    }
  }

  // -------------------------------------------------------------------------
  // Memory

  @override
  KapyMemories get memories => _memories;

  /// This session's line under each message that remembered or forgot
  /// something, with what Undo takes back, by message id.
  final _memoryNotes =
      <
        String,
        ({KapyMemoryNote note, List<KapyMemory> saved, List<KapyMemory> gone})
      >{};

  @override
  KapyMemoryNote? memoryNote(String messageId) => _memoryNotes[messageId]?.note;

  @override
  void undoMemory(String messageId) {
    final done = _memoryNotes[messageId];
    if (done == null || done.note.undone) return;
    _memoryNotes[messageId] = (
      note: done.note.undo,
      saved: const [],
      gone: const [],
    );
    _memories
      ..forget([for (final memory in done.saved) memory.id])
      ..bringBack(done.gone);
    _notify();
  }

  /// Remembers and forgets what [asked] says to, and while memory is on,
  /// what it says that lasts. Returns the reply when that was all it said,
  /// so no model is asked, or null when the question is still to answer.
  String? _rememberFrom(KapyMessage asked) {
    final ask = parseMemoryAsk(asked.text);
    final saved = <KapyMemory>[];
    final gone = <KapyMemory>[];
    var known = false;
    var noticed = false;
    if (_memories.on) {
      final told = ask?.remember ?? const <String>[];
      for (final (index, fact) in [
        ...told,
        ...noticeMemories(ask?.rest ?? asked.text).where(keptByItself),
      ].indexed) {
        final save = _memories.remember(fact);
        if (save.saved case final memory?) {
          saved.add(memory);
          noticed = noticed || index >= told.length;
        }
        gone.addAll(save.replaced);
        known = known || save.saved == null;
      }
    }
    if (ask != null) {
      final forgetting = ask.forgetAll
          ? _memories.all
          : {
              for (final about in ask.forget)
                ...forgetMatches(_memories.all, about),
            }.toList();
      _memories.forget([for (final memory in forgetting) memory.id]);
      gone.addAll(forgetting);
    }
    if (saved.isNotEmpty || gone.isNotEmpty) {
      final forgot = {
        for (final memory in gone) memory.text.v,
      }.difference({for (final memory in saved) memory.text.v});
      _memoryNotes[asked.id] = (
        note: KapyMemoryNote(
          remembered: [for (final memory in saved) memory.text.v],
          forgot: saved.isEmpty ? forgot.toList() : const [],
          firstNoticed: noticed && _firstNotice(),
        ),
        saved: saved,
        gone: gone,
      );
    }
    if (ask == null || ask.rest.isNotEmpty) return null;
    if (ask.remember.isNotEmpty && !_memories.on) {
      return 'Memory is off, so I can’t remember that. You can turn it on '
          'in Settings, under Kapy AI.';
    }
    if (saved.isNotEmpty) return 'Got it. I’ll remember that.';
    if (ask.forgetAll && gone.isNotEmpty) {
      return 'Done. I’ve forgotten everything you asked me to remember.';
    }
    if (gone.length == 1) return 'Done. I’ve forgotten that.';
    if (gone.isNotEmpty) {
      return 'Done. I’ve forgotten those ${gone.length} things.';
    }
    if (known) return 'I already remember that.';
    return 'I don’t have anything like that remembered.';
  }

  /// The chats a lookup may search for the question in [chatId]: every other
  /// one, except those that read a note Kapy AI may not read now (Hidden,
  /// with Hidden Notes closed, or deleted).
  List<KapyChat> _earlierChats(String chatId) {
    final unread = {
      for (final note in _notes.allNotes)
        if ((note.isHidden && !_hiddenOpen) || note.isTrashed) note.id,
    };
    return [
      for (final chat in _book.chats)
        if (chat.id != chatId &&
            !chat.messages.any(
              (message) =>
                  message.read.any((ref) => unread.contains(ref.noteId)),
            ))
          chat,
    ];
  }

  /// Whether this is the first time on this device that Kapy AI kept
  /// something it wasn't told to remember; from now on it isn't.
  bool _firstNotice() {
    if (_store.memoryNoticed) return false;
    _store.memoryNoticed = true;
    return true;
  }

  /// Keeps [fact], what Kapy AI Cloud's check found in [asked] that lasts,
  /// with its line under [asked] and Undo, while memory is on.
  void _keepNoticed(KapyMessage asked, String fact) {
    final text = fact.endsWith('.') ? fact.substring(0, fact.length - 1) : fact;
    if (!_memories.on || text.isEmpty || !keptByItself(text)) return;
    final save = _memories.remember(text);
    final memory = save.saved;
    if (memory == null) return;
    final before = _memoryNotes[asked.id];
    _memoryNotes[asked.id] = (
      note: KapyMemoryNote(
        remembered: [...?before?.note.remembered, memory.text.v],
        forgot: before?.note.forgot ?? const [],
        firstNoticed: (before?.note.firstNoticed ?? false) || _firstNotice(),
      ),
      saved: [...?before?.saved, memory],
      gone: [...?before?.gone, ...save.replaced],
    );
  }

  /// What the person asked Kapy AI to remember that goes with [question],
  /// while memory is on.
  List<String> _memoriesFor(String question) => !_memories.on
      ? const []
      : [
          for (final memory in pickMemories(_memories.all, question))
            memory.text.v,
        ];

  @override
  bool canTryAgain(KapyChat chat, KapyMessage answer) =>
      !_answering &&
      _pending == null &&
      chat.id == _currentId &&
      chat.recording == null &&
      chat.recap == null &&
      answer.role == KapyRole.assistant &&
      answer.act == null &&
      answer.model != null &&
      chat.messages.length > 1 &&
      chat.messages.last.id == answer.id;

  @override
  Future<void> tryAgain({KapyModel? model}) async {
    final chat = current;
    final last = chat?.messages.lastOrNull;
    if (chat == null || last == null || !canTryAgain(chat, last)) return;
    if (model != null) pickModel(model);
    _again = last.id;
    await _answer();
  }

  @override
  bool canSaveAsNote(KapyMessage answer) =>
      _library != null &&
      answer.role == KapyRole.assistant &&
      answer.act == null &&
      answer.shown.trim().isNotEmpty;

  @override
  ({String? noteId, String? refused}) saveAsNote(
    KapyChat chat,
    KapyMessage answer,
  ) {
    final library = _library;
    if (library == null || !canSaveAsNote(answer)) {
      return (noteId: null, refused: null);
    }
    final at = chat.messages.indexWhere((message) => message.id == answer.id);
    final asked = [
      for (final message in chat.messages.take(max(0, at)))
        if (message.role == KapyRole.user) message.text,
    ].lastOrNull;
    final made = noteTextOf(
      keepLinks(
        AnswerHandles.words(answer.shown),
        linksIn(linkSources(chat, answer)),
      ),
      markdownNote: _markdownNote(),
    );
    if (made.text.length > McpLibrary.maxNoteText) {
      return (noteId: null, refused: 'This answer is too long for a note.');
    }
    try {
      final note = library.create(
        title: noteTitleOf(asked ?? chat.title),
        body: made.text,
        formats: made.formats,
      );
      return (noteId: note.id, refused: null);
    } on McpRefusal catch (refusal) {
      return (noteId: null, refused: refusal.message);
    }
  }

  @override
  Future<void> askAboutDraft(
    KapyChat chat,
    String draftId,
    String words, {
    String? version,
  }) async {
    final open = _chat(chat.id);
    final versions = open == null
        ? const <KapyDraft>[]
        : draftVersions(open.messages, draftId);
    final base =
        versions.where((draft) => draft.messageId == version).lastOrNull ??
        versions.lastOrNull;
    if (open == null || _answering || words.trim().isEmpty || base == null) {
      return;
    }
    if (_currentId != open.id) openChat(open.id);
    // A post changed by asking stays a post for the network of the version
    // it changes, from the same day.
    final source = postSourceOf(open.messages, draftId);
    final post = base.network == null || source.isEmpty
        ? null
        : (
            network: base.network!,
            noteIds: source,
            title: base.title,
            draftId: draftId,
          );
    await _ask(
      words,
      recording: open.recording,
      period: open.scope,
      mentions: post == null ? const [] : source.map(_postMention).toList(),
      draft: draftId,
      draftVersion: base.messageId == versions.last.messageId
          ? null
          : base.messageId,
      post: post,
    );
  }

  // -------------------------------------------------------------------------
  // Posts from a day (KAP-1079)

  @override
  PostNetwork get postNetwork => _store.postNetwork ?? PostNetwork.linkedin;

  @override
  bool get postsMade => _store.postNetwork != null;

  @override
  bool canMakePost(String noteId) {
    final note = _notes.byId(noteId);
    return enabled &&
        _library != null &&
        note != null &&
        _postable(note) &&
        !note.isArchived &&
        (isDayEntry(note)
            ? hasDayWords(note)
            : _wordCount(note.body) >= postNoteWords);
  }

  /// Whether a post may be made from [note]: never a hidden or deleted one,
  /// Hidden Notes open or not.
  static bool _postable(Note note) => !note.isHidden && !note.isTrashed;

  static int _wordCount(String text) =>
      RegExp(r'[\p{L}\p{N}]+', unicode: true).allMatches(text).length;

  @override
  Future<void> makePost(String noteId, {PostNetwork? network}) async {
    final note = _notes.byId(noteId);
    if (note == null || !canMakePost(noteId) || _answering) return;
    newChat();
    final day = isDayEntry(note);
    await _askPost(
      [note],
      network ?? postNetwork,
      question: day ? postQuestion : postNoteQuestion,
      title: day ? null : postNoteTitle(note.name),
    );
  }

  /// The notes a post asked for in [question] is made from, and its draft's
  /// title: the notes tagged, else the day's My day when it asks for a post
  /// from the day, else the notes Kapy AI finds for it, the open note when
  /// it points there, or the days it names. Null when none may be posted
  /// from, so the question is answered as any other.
  ({List<Note> notes, String title})? _postNotesFor(
    String question, {
    String? onScreen,
    List<KapyMention> mentions = const [],
  }) {
    final library = _library;
    if (!enabled || library == null) return null;
    final picked = [
      for (final mention in mentions)
        ...switch (mention.kind) {
          KapyMentionKind.note => [mention.id],
          _ => mention.noteIds,
        },
    ];
    if (picked.isEmpty && asksForPostFromDay(question)) {
      final day = dayEntryOf(_notes.allNotes, _now(), library.dayOf);
      if (day != null && canMakePost(day.id)) {
        return (notes: [day], title: postDraftTitle(library.dayOf(day)));
      }
    }
    final span = picked.isEmpty
        ? askedSpan(question, _now(), firstWeekday: _firstWeekday())
        : null;
    final found = retrieve(
      store: _notes,
      question: question,
      budget: _budgetFor(model),
      onScreen: onScreen,
      span: span,
      dayOf: library.dayOf,
      mentioned: picked,
    );
    final ids = found.about != null && picked.isEmpty
        ? [found.about!]
        : [
            for (final note in found.notes)
              if (note.id.isNotEmpty &&
                  note.parts.isEmpty &&
                  note.listed.isEmpty)
                note.id,
          ];
    final notes = [
      for (final id in ids.toSet())
        if (_notes.byId(id) case final note?
            when _postable(note) && note.body.trim().isNotEmpty)
          note,
    ].take(KapyMention.perQuestion).toList();
    if (notes.isEmpty) return null;
    final only = notes.length == 1 ? notes.single : null;
    return (
      notes: notes,
      title: only != null && isDayEntry(only)
          ? postDraftTitle(library.dayOf(only))
          : postNoteTitle(only?.name ?? span?.label ?? notes.first.name),
    );
  }

  /// The notes [ids], a post's, while a post may still be made from each.
  List<Note>? _postNotes(List<String> ids) {
    final notes = [
      for (final id in ids)
        if (_readable(id) case final note? when _postable(note)) note,
    ];
    return ids.isEmpty || notes.length != ids.length ? null : notes;
  }

  /// What [notes], a post's, say together, for the check of its sentences.
  static String _postText(List<Note> notes) =>
      notes.map((note) => note.body).join('\n\n');

  @override
  Future<void> writePostFor(
    KapyChat chat,
    String draftId,
    PostNetwork network,
  ) async {
    final open = _chat(chat.id);
    final notes = open == null
        ? null
        : _postNotes(postSourceOf(open.messages, draftId));
    final latest = open == null ? null : latestDraft(open.messages, draftId);
    if (open == null ||
        notes == null ||
        latest == null ||
        !enabled ||
        _answering ||
        postVersion(open.messages, draftId, network) != null) {
      return;
    }
    if (_currentId != open.id) openChat(open.id);
    await _askPost(
      notes,
      network,
      question: postNetworkQuestion(network),
      title: latest.title,
      draftId: draftId,
      announce: false,
    );
  }

  @override
  Future<void> makeAnotherPost(
    KapyChat chat,
    String draftId,
    String label,
  ) async {
    final open = _chat(chat.id);
    final notes = open == null
        ? null
        : _postNotes(postSourceOf(open.messages, draftId));
    final latest = open == null ? null : latestDraft(open.messages, draftId);
    if (open == null ||
        notes == null ||
        latest == null ||
        !enabled ||
        _answering ||
        !tracesTo(label, _postText(notes))) {
      return;
    }
    if (_currentId != open.id) openChat(open.id);
    final day = notes.length == 1 && isDayEntry(notes.single);
    await _askPost(
      notes,
      latest.network ?? postNetwork,
      question: postStoryQuestion(label, day: day),
      title: day ? null : latest.title,
      announce: false,
    );
  }

  @override
  List<String> postSources(KapyChat chat, String draftId) {
    final ids = postSourceOf(chat.messages, draftId);
    return _postNotes(ids) == null ? const [] : ids;
  }

  @override
  bool postFromDay(KapyChat chat, String draftId) =>
      switch (_postNotes(postSourceOf(chat.messages, draftId))) {
        [final note] => isDayEntry(note),
        _ => false,
      };

  @override
  String? postNoteText(KapyChat chat, String draftId) {
    final notes = _postNotes(postSourceOf(chat.messages, draftId));
    return notes == null ? null : _postText(notes);
  }

  @override
  ({String chatId})? takePostAsked() {
    final asked = _postAsked;
    _postAsked = null;
    return asked;
  }

  @override
  ({String chatId, String draftId})? takePostWritten() {
    final written = _postWritten;
    _postWritten = null;
    return written;
  }

  KapyMention _postMention(String noteId) => KapyMention(
    kind: KapyMentionKind.note,
    id: noteId,
    label: _notes.byId(noteId)?.title ?? Note.dayEntryTitle,
    noteIds: [noteId],
  );

  /// Asks for a post for [network] from [notes] on the current chat: the
  /// next version of [draftId], or a new draft titled [title], or by the
  /// day of a day's My day. [announce] has the window show the chat.
  Future<void> _askPost(
    List<Note> notes,
    PostNetwork network, {
    required String question,
    String? title,
    String? draftId,
    bool announce = true,
  }) {
    _store.postNetwork = network;
    final first = notes.first;
    return _ask(
      question,
      mentions: [for (final note in notes) _postMention(note.id)],
      post: (
        network: network,
        noteIds: [for (final note in notes) note.id],
        title:
            title ?? postDraftTitle(_library?.dayOf(first) ?? first.createdAt),
        draftId: draftId,
      ),
      announcePost: announce,
    );
  }

  /// [said], a post's answer, with each sentence its note doesn't hold
  /// ([claimsNotInNote], against the note and what the person [asked])
  /// written again once by [using] ([reaskQuestion]), where that holds.
  /// Kapy AI Cloud is asked again only once its server lets the re-ask of a
  /// post through without a credit ([postReaskOnCloud]); otherwise, and
  /// whatever fails, the sentence stays for the draft to mark.
  Future<String> _checkedPost(
    String said,
    _PostAsk post,
    KapyModel using,
    String asked,
  ) async {
    final notes = _postNotes(post.noteIds);
    final page = draftBeingWritten(said);
    if (notes == null || page == null) return said;
    final text = '${_postText(notes)}\n\n$asked';
    final flagged = claimsNotInNote(page.text, text);
    if (flagged.isEmpty) return said;
    if (using.kind == KapyModelKind.cloud && !postReaskOnCloud) return said;
    try {
      final rewritten = await _engineFor(using).answer(
        using,
        AnswerRequest(
          question: reaskQuestion(
            notes.length == 1 ? notes.single.title : post.title,
            [
              for (final sentence in flagged)
                page.text.substring(sentence.start, sentence.end),
            ],
          ),
          notes: [
            for (final note in notes)
              ReadNote(
                id: '',
                title: note.title,
                text: note.body,
                edited: note.updatedAt,
              ),
          ],
          today: _now(),
          ownInstructions: reaskInstructions,
        ),
      );
      final fixed = inTheirCase(
        withRewrites(page.text, flagged, rewritten, text),
        noteCase(_postText(notes)),
      );
      return fixed == page.text ? said : said.replaceFirst(page.text, fixed);
    } catch (error) {
      debugPrint(
        'KapyNotes: a post\'s sentence could not be asked again: '
        '${error.runtimeType}',
      );
      return said;
    }
  }

  @override
  bool saveDraftEdit(KapyChat chat, String draftId, String text) {
    final open = _chat(chat.id);
    final draft = open == null ? null : latestDraft(open.messages, draftId);
    if (open == null ||
        draft == null ||
        _answering ||
        text.trim().isEmpty ||
        text.trim() == draft.text.trim()) {
      return false;
    }
    final at = _now();
    _replace(
      _edit(
        open,
        messages: [
          ...open.messages,
          KapyMessage(
            id: NotesStore.newId(),
            role: KapyRole.user,
            text: draftEditedQuestion(draft.title),
            at: at,
          ),
          KapyMessage(
            id: NotesStore.newId(),
            role: KapyRole.assistant,
            text: editedDraft(draft, text, calculator: _calculator?.call()),
            at: at,
          ),
        ],
      ),
    );
    return true;
  }

  @override
  bool get canKeepDrafts => _library != null;

  @override
  KapyDraftKept saveDraftAsNote(
    KapyChat chat,
    String draftId,
    String messageId,
  ) {
    final library = _library;
    final kept = _keptDraft(chat, draftId, messageId);
    if (library == null || kept == null) {
      return (noteId: null, refused: null, undo: null);
    }
    final (:draft, :made) = kept;
    if (made.text.length > McpLibrary.maxNoteText) {
      return (noteId: null, refused: _draftTooLongForNote, undo: null);
    }
    try {
      final note = library.create(
        title: noteTitleOf(draft.title.isEmpty ? chat.title : draft.title),
        body: made.text,
        formats: made.formats,
      );
      return (
        noteId: note.id,
        refused: null,
        undo: _undoing(library.createdUndo(note)),
      );
    } on McpRefusal catch (refusal) {
      return (noteId: null, refused: refusal.message, undo: null);
    }
  }

  @override
  KapyDraftKept addDraftToNote(
    KapyChat chat,
    String draftId,
    String messageId,
    String noteId,
  ) {
    final library = _library;
    final kept = _keptDraft(chat, draftId, messageId);
    if (library == null || kept == null) {
      return (noteId: null, refused: null, undo: null);
    }
    final made = kept.made;
    if (made.text.trim().isEmpty) {
      return (noteId: null, refused: null, undo: null);
    }
    try {
      final written = library.edit(noteId, [
        McpInsert(text: made.text, formats: made.formats),
      ], maxText: draftMaxChars);
      ChangeWash.show(written.note.id, written.note.body, [
        for (final range in written.changed)
          TextRange(start: range.start, end: range.end),
      ]);
      return (
        noteId: noteId,
        refused: null,
        undo: switch (written.undo) {
          final undo? => _undoing(undo),
          null => null,
        },
      );
    } on McpRefusal catch (refusal) {
      return (noteId: null, refused: refusal.message, undo: null);
    }
  }

  /// The version of [draftId] in [chat]'s answer [messageId], as this
  /// device holds it, and its words as a note keeps them: each picture and
  /// note link as its words, and no link the notes it read lack.
  ({KapyDraft draft, ({String text, List<NoteFormatRange> formats}) made})?
  _keptDraft(KapyChat chat, String draftId, String messageId) {
    final open = _chat(chat.id);
    if (open == null) return null;
    final answer = open.messages
        .where((message) => message.id == messageId)
        .firstOrNull;
    final draft = answer == null
        ? null
        : draftsIn([answer]).where((draft) => draft.id == draftId).firstOrNull;
    if (answer == null || draft == null) return null;
    return (
      draft: draft,
      made: noteTextOf(
        keepLinks(
          AnswerHandles.words(draft.text),
          linksIn(linkSources(open, answer)),
        ),
        markdownNote: _markdownNote(),
      ),
    );
  }

  /// [undo] as a draft kept in a note takes it back: false, and nothing
  /// done, once what it put there has changed.
  bool Function() _undoing(McpUndo undo) => () {
    if (!undo.possible()) return false;
    undo.run();
    return true;
  };

  /// [linkSources] and [readWhole] by answer id, until a note changes.
  final _linkSources = <String, String>{};
  final _readWhole = <String, bool>{};

  void _onNotes() {
    _linkSources.clear();
    _readWhole.clear();
    _periodReads.clear();
    _answerPictures.clear();
  }

  /// [noteId]'s note while Kapy AI may read it, as [readableNotes] has it:
  /// not deleted, and not hidden while Hidden Notes is locked.
  Note? _readable(String noteId) {
    final note = _notes.byId(noteId);
    return note == null || note.isTrashed || (note.isHidden && !_hiddenOpen)
        ? null
        : note;
  }

  @override
  String? linkedNote(String noteId) => _readable(noteId)?.name;

  /// [answerPicture]'s pictures by handle, until a note changes.
  final _answerPictures = <String, Future<Uint8List?>>{};

  @override
  Future<Uint8List?>? answerPicture(String handle) {
    final kept = AnswerKept.parse(handle);
    if (kept == null || kept.link) return null;
    Future<Uint8List?> read(Future<Uint8List?> Function() bytes) =>
        _answerPictures[handle] ??= bytes().catchError((Object _) => null);
    final noteId = kept.noteId;
    final hash = kept.hash;
    if (noteId == null) {
      final attached = _all.any(
        (chat) => chat.messages.any(
          (message) => message.attached.any(
            (file) =>
                file.hash == hash && file.kind == KapyAttachmentKind.picture,
          ),
        ),
      );
      return attached && hash != null
          ? read(() => _attachments.blobs.read(hash))
          : null;
    }
    final note = _readable(noteId);
    if (note == null) return null;
    if (kept.drawing) {
      final drawing = note.drawing;
      return drawing == null || drawing.isEmpty
          ? null
          : read(() => drawingPicture(drawing.elements));
    }
    for (final ref in note.attachments) {
      if (ref is NoteImageRef &&
          ref.hash == hash &&
          ref.src == null &&
          !ref.isPreparing) {
        return read(() async {
          final bytes = await _notes.blobs.read(ref.hash);
          return bytes == null
              ? null
              : shrinkPicture(bytes, NoteMediaCaps.pictureSide);
        });
      }
    }
    return null;
  }

  @override
  AnswerMediaShown? answerMedia(String handle) {
    final kept = AnswerKept.parse(handle);
    if (kept == null || kept.link || kept.drawing) return null;
    final hash = kept.hash!;
    final noteId = kept.noteId;
    if (noteId == null) {
      for (final chat in _all) {
        for (final message in chat.messages) {
          for (final file in message.attached) {
            if (file.hash == hash && file.kind != KapyAttachmentKind.picture) {
              return AnswerAttachedMedia(file);
            }
          }
        }
      }
      return null;
    }
    final note = _readable(noteId);
    if (note == null) return null;
    for (final ref in note.attachments) {
      if (ref.hash != hash) continue;
      return switch (ref) {
        NoteVideoRef() || NoteVoiceRef() || NoteFileRef()
            when !isShrinkingHash(ref.hash) =>
          AnswerNoteMedia(noteId: noteId, noteTitle: note.name, ref: ref),
        _ => null,
      };
    }
    return null;
  }

  @override
  ({Map<int, LineResult> lines, LineResult? total})? answerCalc(
    AnswerCalc calc,
  ) {
    final engine = _calculator?.call();
    return engine == null ? null : answerCalcResults(calc, engine);
  }

  KapyPeriodReader? _periods;

  /// Each meeting answer's links, by answer, for this run of the app only.
  final _meetingLinks = <String, List<KapyLink>>{};

  @override
  List<KapyLink>? linksOf(KapyMessage answer) => _meetingLinks[answer.id];

  /// What each period held when last read, until a note, a tag or a folder
  /// changes.
  final _periodReads = <RecapPeriod, KapyPeriodRead?>{};

  @override
  KapyHost? get host => _host;
  KapyHost? _host;

  @override
  set host(KapyHost? host) => _host = host;

  /// Whether Hidden Notes is open, so Kapy AI may read what is in it.
  bool get _hiddenOpen => _host?.hiddenOpen ?? false;

  /// A step on a note that has gone behind locked Hidden Notes since the
  /// answer made it ready does nothing.
  @override
  void takeStep(KapyStep step) {
    final note = _notes.byId(step.id);
    if (note != null && note.isHidden && !_hiddenOpen) return;
    super.takeStep(step);
  }

  @override
  KapyPeriodReader? get periods => _periods;

  @override
  set periods(KapyPeriodReader? reader) {
    _periods = reader;
    _periodReads.clear();
    _notify();
  }

  @override
  KapyPeriodRead? readPeriod(RecapPeriod period) =>
      _periodReads.putIfAbsent(period, () => _periods?.call(period));

  @override
  void periodsChanged() {
    _periodReads.clear();
    _notify();
  }

  @override
  bool readWhole(KapyChat chat, KapyMessage answer) =>
      _readWhole[answer.id] ??= () {
        if (answer.readTo != null) return false;
        final link = chat.recording;
        final model = answer.model;
        final voice = link == null ? null : _recording(link);
        if (voice == null || model == null) return false;
        return readRecording(voice.note, voice.ref, _budgetFor(model)).readTo ==
            null;
      }();

  @override
  String noteText(String noteId) => _notes.byId(noteId)?.body ?? '';

  @override
  String linkSources(KapyChat chat, KapyMessage answer) =>
      _linkSources[answer.id] ??= () {
        final at = chat.messages.indexWhere(
          (message) => message.id == answer.id,
        );
        final read = {for (final ref in answer.read) ref.noteId};
        final asked = [
          for (final message in chat.messages.take(max(0, at)))
            if (message.role == KapyRole.user) message.text,
        ].lastOrNull;
        return [
          ?asked,
          for (final note in _notes.allNotes)
            if (read.contains(note.id) && !note.isHidden && !note.isTrashed)
              note.body,
          ...answer.pages,
        ].join('\n');
      }();

  @override
  Map<String, String> mediaLines(KapyMessage answer) => {
    for (final ref in answer.read)
      if (ref.media case final media?)
        ref.noteId: kapyMediaLine(media, {
          if (_notes.byId(ref.noteId) case final note?
              when !note.isHidden && !note.isTrashed)
            for (final file in note.attachments.whereType<NoteFileRef>())
              KapyMediaRead.fileKey(file.hash): file.name,
        }),
  };

  /// Answers the current chat's last question, if nothing holds it up.
  Future<void> _answer() async {
    await _ready();
    final chat = current;
    if (_answering || chat == null || chat.messages.isEmpty) return;
    // An answer cut off partway is answered again after it, since a message
    // is never taken back from the other devices.
    final last = chat.messages.last;
    final question = last.end == KapyEnd.cut || last.id == _again
        ? chat.messages.lastWhere(
            (message) => message.role == KapyRole.user,
            orElse: () => last,
          )
        : last;
    if (question.role != KapyRole.user) return;

    final recording = chat.recording;
    final voice = recording == null ? null : _recording(recording);
    if (recording != null && voice == null) {
      _pending = KapyFailed(_refusal(recording), retry: false);
      _notify();
      return;
    }
    if (chat.scope case final scope?
        when recording == null && _periods == null) {
      _pending = KapyFailed(_unread(scope), retry: false);
      _notify();
      return;
    }

    // A translation goes to the device's own translator first, which needs
    // no plan, account or consent. When it can't, a translation is long
    // work that a device's model does poorly, so it is made in the cloud:
    // Kapy AI Cloud, or the person's own account.
    final translation = recording == null || _draftAsks[question.id] != null
        ? null
        : parseTranslationRequest(question.text);
    final pair = translation == null || _declinedOnDevice == question.id
        ? null
        : _devicePair(voice!.ref, translation.language);
    final cloudOnly = translation != null;
    final using = pair != null
        ? KapyModel.translator
        : cloudOnly && model.kind == KapyModelKind.device
        ? KapyModel.cloud
        : model;
    final held = pair != null
        ? null
        : _holdFor(using, recording: recording != null, cloudOnly: cloudOnly);
    if (held != null) {
      _pending = held;
      _downloadMoved = false;
      _notify();
      return;
    }
    _answering = true;
    _pending = null;
    _notify();
    KapyPending? failed;
    try {
      if (translation != null) {
        await _translate(chat, voice!, question, translation, using, pair);
      } else {
        await _reply(chat, question, voice, using);
      }
    } on _DeviceDeclined {
      _declinedOnDevice = question.id;
    } on _Stopped {
      // Stopped before a word was written: nothing to keep, nothing wrong.
    } on AnswerOffline {
      failed = KapyOffline(
        fallback: cloudOnly ? null : _otherDeviceModel(using),
      );
    } on AnswerUnreachable {
      failed = KapyUnreachable(
        model: using,
        fallbacks: _alternativesTo(using, device: !cloudOnly),
      );
    } on AnswerLimitReached catch (limit) {
      failed = KapyLimitReached(
        resetsAt: limit.usage.resetsAt,
        fallback: cloudOnly ? null : _otherDeviceModel(using),
      );
    } on AnswerAccountRejected catch (rejected) {
      final account = rejected.account;
      if (_isTool(account)) {
        if (rejected.trouble case final trouble?) {
          _checks[account] = (
            status: KapyAccountStatus.error,
            trouble: trouble,
            models: const <KapyModel>[],
          );
        } else {
          unawaited(
            _check(account == KapyAccountKind.codex ? _codex : _claudeCode),
          );
        }
      }
      failed = KapyAccountError(
        account: account,
        model: using,
        fallbacks: _alternativesTo(using, device: !cloudOnly),
      );
    } on AnswerSignInNeeded {
      failed = _cloudLocked(using, signIn: true, device: !cloudOnly);
    } on AnswerProNeeded {
      failed = _cloudLocked(using, upgrade: true, device: !cloudOnly);
    } on AnswerSearchAsk catch (ask) {
      _askedFirst = question.id;
      failed = KapyWebSearchAsk(
        ask.words,
        fromNotes: ask.fromNotes,
        agreed: ask.agreed,
        change: ask.change,
        first: !_store.webSearchAgreed,
      );
    } on AnswerFailed catch (failure) {
      failed = KapyFailed(
        failure.message,
        fallbacks: _alternativesTo(using, device: !cloudOnly),
        retry: failure.retry,
      );
    } catch (error) {
      debugPrint('KapyNotes: Kapy AI could not answer: ${error.runtimeType}');
      failed = const KapyFailed('Something went wrong. Try again.');
    } finally {
      _answering = false;
      _working = null;
      _draft = null;
      _searching = const [];
      _looking = null;
      _cloud.onSearch = null;
      _cloud.onLookup = null;
    }
    // The device's translator couldn't after all: the cloud makes it.
    if (_declinedOnDevice == question.id && pair != null) return _answer();
    if (failed == null && _again == last.id) _again = null;
    if (_currentId == chat.id) _pending = failed;
    _notify();
  }

  /// Answers [question], the last of [chat], with [using]: from the notes
  /// that match it, or from [voice] when the chat is about a recording.
  Future<void> _reply(
    KapyChat chat,
    KapyMessage question,
    ({Note note, NoteVoiceRef ref})? voice,
    KapyModel using,
  ) async {
    final post = _postAsks[question.id];
    final memories = post != null
        ? const <String>[]
        : _memoriesFor(question.text);
    final hidden = {
      for (final note in _notes.allNotes)
        if ((note.isHidden && !_hiddenOpen) || note.isTrashed) note.id,
    };
    final before = chat.messages.sublist(0, chat.messages.indexOf(question));
    final cut = before.indexWhere(
      (message) => message.read.any((ref) => hidden.contains(ref.noteId)),
    );
    final readable = cut < 0 ? before : before.sublist(0, cut);
    final earlier = _latestVersions(readable);
    final onDevice = using.kind == KapyModelKind.device;
    final history = AnswerRequest.historyOf(
      earlier,
      onDevice ? AnswerRequest.maxDeviceHistory : AnswerRequest.maxHistory,
    );
    final whole = {
      for (final message
          in history.reversed
              .where((message) => message.role == KapyRole.assistant)
              .take(2))
        message.id,
    };
    final draftId = _draftAsks[question.id];
    final draftVersion = _draftVersionAsks[question.id];
    final draft = draftId == null
        ? null
        : draftVersions(
                readable,
                draftId,
              ).where((one) => one.messageId == draftVersion).lastOrNull ??
              latestDraft(readable, draftId);
    if (draftId != null && draft == null) {
      throw const AnswerFailed(_draftUnread, retry: false);
    }
    // A post reads its own notes alone, and only while Kapy AI may.
    if (post != null && _postNotes(post.noteIds) == null) {
      throw const AnswerFailed(_postUnread, retry: false);
    }
    if (draft != null &&
        onDevice &&
        draft.text.length > _budgetFor(using).chars ~/ 2) {
      throw const AnswerFailed(_draftTooLong, retry: false);
    }
    final picks = onDevice || post != null
        ? const <KapyMessage>[]
        : earlierPicks(earlier, history, question.text);
    final everything = _readsEverything(using);
    final lately = everything && asksAboutLately(question.text);
    final span = voice == null && chat.scope == null && post == null
        ? askedSpan(question.text, _now(), firstWeekday: _firstWeekday())
        : null;
    var facts = post != null
        ? null
        : await _factsFor(
            question,
            voice: voice,
            chat: chat,
            lately: lately,
            span: span,
          );
    final meeting = voice == null && chat.scope == null && post == null
        ? meetings?.call(question.text)
        : null;
    RetrievalBudget budgetBeside(String? facts) {
      var budget = memories.isEmpty
          ? _budgetFor(using)
          : _budgetFor(
              using,
            ).less(notes: 1, chars: memoriesNote(memories).length);
      if (facts != null) budget = budget.less(notes: 1, chars: facts.length);
      if (meeting != null) {
        budget = budget.less(notes: 1, chars: meeting.text.length);
      }
      if (draft != null) {
        budget = budget.less(
          notes: 1,
          chars: min(draft.text.length, draftNoteChars),
        );
      }
      if (picks.isNotEmpty) {
        budget = budget.less(
          notes: 1,
          chars: earlierNote(picks, AnswerHandles.words).length,
        );
      }
      return budget;
    }

    // The question's own files are read first, so the notes leave them a
    // note each and half the words.
    final files = question.attached;
    RetrievalBudget besideFiles(RetrievalBudget whole) => files.isEmpty
        ? whole
        : whole.less(
            notes: files.length,
            chars: min(whole.chars ~/ 2, files.length * whole.charsPerNote),
          );
    var budget = budgetBeside(facts);
    final heard = voice == null
        ? null
        : readRecording(voice.note, voice.ref, besideFiles(budget));
    final period = voice == null ? chat.scope : null;
    final gathered = period == null ? null : _periods?.call(period);
    if (period != null && gathered == null) {
      throw AnswerFailed(_unread(period), retry: false);
    }
    // A change quotes the note's own words back, so it reads them as they are
    // written, without the results beside them.
    final changes =
        draftId == null &&
        post == null &&
        _library != null &&
        voice == null &&
        period == null &&
        asksForChange(question.text);
    // Kapy AI Cloud may look things up on this device for a question of its
    // own: not about a recording, a period, a meeting or files, nor a change.
    final looks =
        using.kind == KapyModelKind.cloud &&
        post == null &&
        _library != null &&
        voice == null &&
        period == null &&
        meeting == null &&
        files.isEmpty &&
        !changes;
    // Once the server says it does, the latest notes are left for the model
    // to ask for when nothing matches well.
    final latestByModel = looks && (_cloud.usage?.lookups ?? false);
    // A question the app's own facts answer, such as how many notes there
    // are, reads only the notes that match it.
    final wide = everything && (lately || facts == null);
    Retrieval search({bool latest = false}) => heard == null
        ? retrieve(
            store: _notes,
            question: draft == null
                ? question.text
                : '${draft.title}\n${question.text}',
            // Files asked about are what the question is about, unless it
            // asks to put them in a note.
            onScreen: period == null && (files.isEmpty || changes)
                ? _heldOnScreen
                : null,
            change: changes,
            span: span,
            dayOf: _library?.dayOf,
            hidden: _hiddenOpen,
            everything: wide,
            withLatest: latest || !latestByModel,
            mentioned: period == null
                ? [
                    for (final mention in question.mentions)
                      ...switch (mention.kind) {
                        KapyMentionKind.note => [mention.id],
                        _ => mention.noteIds,
                      },
                    ...?meeting?.noteIds,
                  ]
                : const [],
            budget: besideFiles(budget),
            mediaWords: _media.wordsFor,
            results: changes ? null : _shownResults,
            scope: gathered == null
                ? null
                : RetrievalScope(
                    notes: gathered.sent(_notes, today: _now()),
                    total: gathered.notes,
                    overview: _overview(gathered),
                  ),
          )
        : Retrieval(notes: heard.parts, matching: 0);
    var retrieval = search();
    // Matches that were weak or none read the recent notes, and with them
    // the last week's days and the open tasks.
    if (retrieval.recent && !lately && post == null) {
      final more = await _factsFor(
        question,
        voice: voice,
        chat: chat,
        lately: true,
        span: span,
      );
      if (more != facts) {
        facts = more;
        budget = budgetBeside(facts);
        retrieval = search();
      }
    }
    // A question about one note, or a change to it, reads that note rather
    // than what the app knows of all of them.
    if (retrieval.about != null && facts != null) {
      facts = null;
      budget = budgetBeside(null);
      retrieval = search();
    }
    final rich = !changes && using.kind != KapyModelKind.device;
    AnswerHandles? handles;
    // A period's tasks and its recap go as notes of no note of their own,
    // made from what the period holds this moment.
    Future<(ReadNote?, GatheredMedia)> readOf(Retrieval retrieval) async {
      handles = rich ? AnswerHandles() : null;
      final readable = readableNotes(
        _notes,
        retrieval.notes,
        hidden: _hiddenOpen,
      ).toSet();
      final read = [
        for (final note in retrieval.notes)
          if (readable.contains(note) || (gathered != null && note.id.isEmpty))
            note,
      ];
      final held = voice == null && period == null && retrieval.about != null
          ? read.where((note) => note.id == retrieval.about).firstOrNull
          : null;
      final media = _stillReadable(
        voice != null && files.isEmpty
            ? GatheredMedia(
                notes: read,
                images: const [],
                leftOut: const [],
                read: const {},
              )
            : await _media.gather(
                notes: read,
                store: _notes,
                budget: budget,
                pictures: _seesPictures(using),
                wordsOnly: retrieval.latestIds,
                attached: files,
                attachedAt: question.at,
                handles: handles,
              ),
        keepUnnamed: gathered != null || files.isNotEmpty,
      );
      return (held, media);
    }

    var (held, media) = await readOf(retrieval);
    // A question with pictures is never offered lookups, so the latest notes
    // left for the model to ask for go after all.
    if (latestByModel && media.images.isNotEmpty && retrieval.recent) {
      retrieval = search(latest: true);
      (held, media) = await readOf(retrieval);
    }
    final lookups = looks && media.images.isEmpty
        ? KapyLookups(
            library: _library,
            chats: () => _earlierChats(chat.id),
            now: _now,
            engine: () => _calculator?.call(),
          )
        : null;
    final given = handles?..lookups = lookups;
    final sent = {
      for (final note in media.notes)
        if (note.id.isNotEmpty) note.id,
    };
    for (final id in sent) {
      given?.refOf(id);
    }
    final heldNote = held;
    final about =
        heldNote != null && media.notes.any((note) => note.id == heldNote.id)
        ? heldNote
        : null;
    var looked = media.read;
    final unpicked =
        retrieval.leftOver +
        question.mentions.fold(0, (sum, mention) => sum + mention.beyond);
    final unread = [
      if (retrieval.span case final span? when retrieval.byTitle > 0)
        'There are ${retrieval.matching} notes from ${span.label}, more than '
            'Kapy AI reads at once. It read '
            '${retrieval.matching - retrieval.byTitle} in full and the rest '
            'by title.',
      if (memories.isEmpty && files.isEmpty)
        ?_lookedFor(question.text, retrieval),
      for (final title in retrieval.partly) 'Read the first part of “$title”.',
      if (unpicked == 1)
        'Left out 1 note you picked. Kapy AI reads up to '
            '${budget.notes} at once.'
      else if (unpicked > 1)
        'Left out $unpicked notes you picked. Kapy AI reads up '
            'to ${budget.notes} at once.',
      ...media.leftOut,
    ].take(NoteMediaCaps.leftOut).toList();
    var leftOut = unread;
    // A question that asks for a change gets one, to the open note or as a
    // new note. The device's model only adds; only Kapy AI Cloud and the
    // person's own account look things up.
    var act = changes
        ? (
            target: about == null
                ? null
                : media.notes.indexWhere((note) => note.id == about.id),
            markdownNote: _markdownNote(),
            actions: using.kind == KapyModelKind.device
                ? const <KapyActionSpec>[]
                : kapyActionSpecs(
                    settings: _library.settings,
                    host: _host != null,
                  ),
          )
        : null;
    void notLookedUp(String line) =>
        leftOut = [line, ...leftOut].take(NoteMediaCaps.leftOut).toList();
    if (using.kind == KapyModelKind.device && asksForAppAction(question.text)) {
      notLookedUp(_deviceCannot);
    }
    if (act != null &&
        using.kind == KapyModelKind.device &&
        question.attached.isNotEmpty) {
      notLookedUp(_deviceKeepsNoFiles);
    }
    if (!kapyAiResearch && act != null && asksForResearch(question.text)) {
      notLookedUp(_knownOnly);
    }
    final webSearch = post != null ? null : _webSearchFor(question, using);
    final agreed =
        webSearch == KapyWebSearch.on && _searchFor?.id == question.id
        ? _searchFor
        : null;
    final searchFor = agreed?.words ?? const <String>[];
    if (act != null) {
      _working = 'Writing it into the note…';
      _searching = [for (final words in searchFor) (words: words, done: false)];
      _notify();
    }
    if (lookups != null) {
      _cloud.onLookup = (line) {
        _looking = line;
        _notify();
      };
    }
    if (act == null && webSearch != null) {
      _cloud.onSearch = (words) {
        _searching = [
          for (final line in _searching) (words: line.words, done: true),
          for (final next in words) (words: next, done: false),
        ];
        _notify();
      };
    }
    final asked = files.isEmpty
        ? question.text
        : kapyAboutQuestion(
            kapyAttachedLine(files.length),
            question.text.isEmpty
                ? kapyAttachedAsk(files.length)
                : question.text,
          );
    String forModel(String text) => AnswerHandles.forModel(
      text,
      handles: given,
      notes: sent,
      kindOf: _kindOf,
    );
    AnswerRequest request() => AnswerRequest(
      question: period != null
          ? kapyPeriodQuestion(period, asked)
          : about != null
          ? kapyAboutQuestion(kapyNoteLine(about.title), asked)
          : meeting != null
          ? kapyAboutQuestion(meeting.about, asked)
          : asked,
      notes: [
        ...media.notes,
        if (facts != null)
          ReadNote(id: '', title: kapyFactsTitle, text: facts, edited: _now()),
        if (meeting != null)
          ReadNote(
            id: '',
            title: kapyMeetingTitle,
            text: meeting.text,
            edited: _now(),
          ),
        if (draft != null)
          ReadNote(
            id: '',
            title: '$draftNotePrefix${draft.title}',
            text: () {
              final text = forModel(draft.text);
              return text.length <= draftNoteChars
                  ? text
                  : text.substring(0, draftNoteChars);
            }(),
            edited: _now(),
          ),
        if (picks.isNotEmpty)
          ReadNote(
            id: '',
            title: earlierTitle,
            text: earlierNote(picks, forModel),
            edited: _now(),
          ),
      ],
      images: media.images,
      leftOut: unread,
      history: [
        for (final message in history)
          _clipped(
            message,
            draftsForModel(
              forModel(message.text),
              whole:
                  message.role == KapyRole.user || whole.contains(message.id),
            ),
          ),
      ],
      today: _now(),
      act: act,
      memories: memories,
      webSearch: webSearch,
      searchFor: searchFor,
      searchAgreed: agreed?.agreed,
      lookups: lookups,
      handles: given,
      changesDraft: draft != null,
      post: post?.network,
      rememberCheck:
          post == null &&
          using.kind == KapyModelKind.cloud &&
          act == null &&
          media.images.isEmpty &&
          _memories.on &&
          _memoryNotes[question.id] == null &&
          saysAboutThemself(question.text),
    );
    String text;
    KapyEnd? end;
    Object? failure;
    final engine = _engineFor(using);
    // Kapy AI Cloud's server writes a post as theirs itself: no dash as a
    // pause, capitals as their notes have them.
    final theirs =
        post != null && act == null && using.kind != KapyModelKind.cloud
        ? _postNotes(post.noteIds)?.map((note) => note.body).join('\n')
        : null;
    if (act == null && engine is StreamingAnswerEngine) {
      final pieces = engine.stream(using, request());
      (text, end, failure) = await _written(
        chat.id,
        theirs == null ? pieces : streamAsTheirs(pieces, theirs),
      );
    } else {
      text = await engine.answer(using, request());
      if (theirs != null) text = asTheirs(text, theirs);
      Haptics.answerStarted();
    }
    final cloud = using.kind == KapyModelKind.cloud;
    final searched = cloud && kapyAiResearch ? _cloud.web : null;
    final id = NotesStore.newId();
    var said = given?.kept(text) ?? text;
    if (post != null && act == null) {
      said = await _checkedPost(
        said,
        post,
        using,
        [
          if (post.draftId case final draft?) postAskedOf(chat.messages, draft),
          question.text,
        ].join('\n'),
      );
    }
    KapyAct? changed;
    if (act != null) {
      final reply = parseActReply(text);
      if (reply == null) {
        throw const AnswerFailed(
          "Kapy AI couldn't make that change. Try again.",
        );
      }
      said = reply.reply;
      if (reply.doesSomething) {
        // Actions keep to the notes the person picked, when they picked any.
        final attached = question.mentions.isNotEmpty;
        final offered = {for (final action in act.actions) action.name};
        final made = await _make(id, (
          reply: question.attached.isEmpty || !offered.contains(taskNoteAction)
              ? reply
              : withFilesOnTop(
                  reply,
                  question: question.text,
                  targetId: about?.id,
                ),
          question: question.text,
          targetId: about?.id,
          markdownNote: act.markdownNote,
          rewrites: using.kind != KapyModelKind.device,
          searched:
              searched?.status == KapyWebStatus.searched &&
              (searched!.sources.isNotEmpty || reply.sources.isNotEmpty),
          offered: offered,
          asked: _now(),
          files: [for (final file in question.attached) file.name],
          media: () => noteMediaOf(
            question.attached,
            from: _attachments.blobs,
            to: _notes.blobs,
            decoder: const AudioDecoder(),
          ),
          within: attached
              ? {
                  for (final note in media.notes)
                    if (note.id.isNotEmpty) note.id,
                }
              : null,
          talk: false,
        ));
        said = made.refused ?? reply.reply;
        changed = made.act;
      }
    }
    // Chose at the notice to go without: the answer doesn't say it's off.
    final web = switch (searched) {
      null => null,
      KapyWeb(status: KapyWebStatus.off) when question.id == _withoutSearch =>
        null,
      _ => searched,
    };
    if (cloud && media.images.isNotEmpty && !_cloud.sawPictures) {
      looked = {
        for (final MapEntry(:key, :value) in looked.entries)
          if (KapyMediaRead(videos: value.videos, files: value.files)
              case final words when !words.isEmpty)
            key: words,
      };
      leftOut = [
        "Left out the pictures. Kapy AI Cloud couldn't look at them just now.",
        ...leftOut,
      ].take(NoteMediaCaps.leftOut).toList();
    }
    if (meeting != null) _meetingLinks[id] = meeting.links;
    final notesRead = [
      for (final note in {
        for (final note in media.notes)
          for (final one in note.parts.isEmpty ? [note] : note.parts)
            if (one.id.isNotEmpty) one.id: one,
      }.values)
        KapyNoteRef(
          noteId: note.id,
          title: note.title,
          edited: note.edited,
          media: looked[note.id],
        ),
      for (final note in lookups?.read.values ?? const <Note>[])
        if (!media.notes.any((read) => read.id == note.id))
          KapyNoteRef(
            noteId: note.id,
            title: note.title,
            edited: note.updatedAt,
          ),
    ];
    final lookedUp = lookups?.read.isNotEmpty ?? false;
    final now = _chat(chat.id);
    if (now != null) {
      _replace(
        _edit(
          now,
          messages: [
            ...now.messages,
            KapyMessage(
              id: id,
              role: KapyRole.assistant,
              text: act == null
                  ? keptDrafts(
                      said,
                      earlier: now.messages,
                      changing: draft?.id,
                      post: post == null
                          ? null
                          : (
                              network: post.network,
                              title: post.title,
                              draftId: post.draftId,
                            ),
                      calculator: _calculator?.call(),
                    )
                  : said,
              at: _now(),
              read: notesRead,
              // An app from before [KapyMessage.looked] then says "Read the
              // 8 matching notes", not that they were asked about.
              matching: lookedUp ? notesRead.length : retrieval.matching,
              latest: retrieval.latest,
              looked: lookedUp,
              model: using,
              readTo: heard?.readTo,
              leftOut: leftOut,
              credits: cloud ? _cloud.credits : null,
              act: changed,
              web: web,
              end: end,
            ),
          ],
        ),
      );
    }
    // A post written opens its draft, and Try again writes the next
    // version of the same draft.
    if (post != null) {
      final kept = _chat(chat.id)?.messages.lastOrNull;
      final written = kept?.id == id
          ? draftsIn([kept!]).where((one) => one.network != null).firstOrNull
          : null;
      if (written != null) {
        _postAsks[question.id] = (
          network: post.network,
          noteIds: post.noteIds,
          title: post.title,
          draftId: written.id,
        );
        if (post.draftId == null) {
          _postWritten = (chatId: chat.id, draftId: written.id);
        }
      }
    }
    final noticed = cloud ? _cloud.remembered?.fact : null;
    if (noticed != null) _keepNoticed(question, noticed);
    if (cloud && end != null) unawaited(_refreshUsage());
    if (failure != null) throw failure;
  }

  /// Reads [pieces], the answer for [chatId] as it is written, into
  /// [streamed] for the panel to show, until it ends, the person stops it,
  /// or it fails. An answer that failed with nothing written yet fails as a
  /// whole; one that failed partway is kept, cut off, with why, for the panel
  /// to offer Try again.
  Future<(String, KapyEnd?, Object?)> _written(
    String chatId,
    Stream<String> pieces,
  ) {
    final said = StringBuffer();
    var begun = false;
    final done = Completer<(String, KapyEnd?, Object?)>();
    _streamed = (chatId: chatId, text: '');
    late final StreamSubscription<String> listening;
    void finish(KapyEnd? end, [Object? error, StackTrace? stack]) {
      if (done.isCompleted) return;
      _stop = null;
      _streamed = null;
      _soon?.cancel();
      _soon = null;
      final text = said.toString().trim();
      // Anything written before the notice to search first is no answer.
      if (text.isEmpty || error is AnswerSearchAsk) {
        done.completeError(
          error ?? const AnswerFailed("Kapy AI couldn't answer. Try again."),
          stack,
        );
      } else {
        done.complete((text, end, error));
      }
    }

    listening = pieces.listen(
      (piece) {
        _looking = null;
        if (_searching.any((line) => !line.done)) {
          _searching = [
            for (final line in _searching) (words: line.words, done: true),
          ];
        }
        if (!begun && piece.trim().isNotEmpty) {
          begun = true;
          Haptics.answerStarted();
        }
        said.write(piece);
        _streamed = (chatId: chatId, text: said.toString().trimLeft());
        _soon ??= Timer(_frame, () {
          _soon = null;
          _notify();
        });
      },
      onError: (Object error, StackTrace stack) {
        unawaited(listening.cancel());
        finish(KapyEnd.cut, error, stack);
      },
      onDone: () => finish(null),
      cancelOnError: true,
    );
    _stop = () {
      unawaited(listening.cancel());
      if (said.toString().trim().isEmpty) {
        finish(KapyEnd.stopped, const _Stopped());
      } else {
        finish(KapyEnd.stopped);
      }
    };
    return done.future;
  }

  /// How often the panel is told the answer grew: no more than a screen can
  /// show, so a fast model doesn't rebuild it for every word.
  static const Duration _frame = Duration(milliseconds: 32);

  ({String chatId, String text})? _streamed;
  VoidCallback? _stop;
  Timer? _soon;

  @override
  ({String chatId, String text})? get streamed => _streamed;

  @override
  void stopAnswer() => _stop?.call();

  /// Makes [suggestion], the change answer [id] asks for, unless it is held
  /// for the person's Apply, which sets [confirmed]. Returns what to record
  /// on the answer, or why it couldn't be made.
  /// Makes what [suggestion] asks: its changes to notes, as one step, and
  /// then its actions, each on its own, with one Undo for everything. The
  /// whole of it waits as a suggestion when the changes do.
  ///
  /// Made at once when there are no actions to take, so a suggestion with
  /// only changes is applied the moment Apply is pressed.
  FutureOr<_Made> _make(
    String id,
    _Suggestion suggestion, {
    bool confirmed = false,
  }) {
    final reply = suggestion.reply;
    final outcome = reply.changesSomething
        ? applyActReply(
            _library!,
            reply,
            question: suggestion.question,
            targetId: suggestion.targetId,
            markdownNote: suggestion.markdownNote,
            sources: reply.sources,
            rewrites: suggestion.rewrites,
            confirmed: confirmed,
          )
        : null;
    final hold = suggestion.searched;
    if (outcome case ActHeld(:final reason, :final lines)) {
      _suggestions[id] = suggestion;
      return (
        act: KapyAct(
          status: KapyActStatus.suggested,
          removesMost: reason == ActHold.removesMost,
          noteId: suggestion.targetId,
          lines: lines,
          sources: [...reply.sources],
        ),
        refused: null,
      );
    }
    _suggestions.remove(id);
    if (reply.actions.isEmpty) {
      return _made(id, reply, outcome, const KapyActionsDone(), hold: hold);
    }
    return takeKapyActions(
      reply.actions,
      library: _library!,
      offered: suggestion.offered,
      host: _host,
      within: suggestion.within,
      asked: (
        question: suggestion.question,
        now: suggestion.asked,
        markdownNote: suggestion.markdownNote,
        files: suggestion.files,
        media: suggestion.media,
        timeTask: _host?.timeTask,
        dayTask: _host?.dayTask,
        talk: suggestion.talk,
      ),
    ).then((taken) => _made(id, reply, outcome, taken, hold: hold));
  }

  /// What [outcome], the changes to notes, and [taken], the actions, came
  /// to together, with one Undo for both. With [hold], what was written
  /// from a search stays marked in the note while its card is on screen.
  _Made _made(
    String id,
    ActReply reply,
    ActOutcome? outcome,
    KapyActionsDone taken, {
    bool hold = false,
  }) {
    final refused = switch (outcome) {
      ActRefused(:final message) => message,
      _ => null,
    };
    final applied = outcome is ActApplied ? outcome : null;
    if (applied == null && taken.isEmpty) return (act: null, refused: refused);
    final undo = McpLibrary.both([applied?.undo, taken.undo]);
    if (undo != null) _undos[id] = undo;
    if (applied?.written case final written?) {
      ChangeWash.show(written.note.id, written.note.body, [
        for (final range in written.changed)
          TextRange(start: range.start, end: range.end),
      ], hold: hold);
    }
    return (
      act: KapyAct(
        status: KapyActStatus.applied,
        added: applied?.counts.added ?? 0,
        changed: applied?.counts.changed ?? 0,
        removed: applied?.counts.removed ?? 0,
        tasks: applied?.counts.tasks ?? 0,
        noteId: applied?.written?.note.id,
        newNoteId: applied?.created?.id,
        taskNoteId: taken.made?.note.id,
        task: taken.made?.task,
        lines: applied?.lines ?? const [],
        sources: [...reply.sources],
        done: taken.done,
        steps: taken.steps,
        refused: [?refused, ...taken.refused],
      ),
      refused: null,
    );
  }

  /// Said under an answer from the device's model when the question asks
  /// the app to do something it can't do there.
  static const _deviceCannot =
      'Kapy AI on this device can add to notes and answer questions. To '
      'change settings or organise notes, pick Kapy AI Cloud.';

  /// What the app knows of the person's own notes and setup that [question]
  /// asks about, with nothing attached: none for a recording's or a
  /// period's chat, or for one about notes the person picked.
  ///
  /// A question about what the person has been doing lately ([lately]) also
  /// gets the last week's days and the open tasks, unless it names days of
  /// its own ([span]), whose notes it reads instead.
  Future<String?> _factsFor(
    KapyMessage question, {
    required Object? voice,
    required KapyChat chat,
    required bool lately,
    required AskedSpan? span,
  }) async {
    final library = _library;
    if (library == null ||
        voice != null ||
        chat.scope != null ||
        question.mentions.isNotEmpty) {
      return null;
    }
    final topics = {
      ...kapyFactTopics(question.text),
      if (lately) ...{KapyFactTopic.day, KapyFactTopic.tasks},
    };
    // The notes of the days a question names are read themselves.
    if (span != null) topics.remove(KapyFactTopic.day);
    if (topics.isEmpty) return null;
    return kapyFacts(
      topics: topics,
      question: question.text,
      library: library,
      today: _now(),
      streak: _notes.streak.days,
      hiddenOpen: _hiddenOpen,
      lately: lately,
      account: topics.contains(KapyFactTopic.account)
          ? await _host?.accountFacts() ?? const []
          : const [],
    );
  }

  /// Said under a change from the device's model to a question with files
  /// attached, which only the other ways can put in a note.
  static const _deviceKeepsNoFiles =
      'Kapy AI on this device can’t put attached files in a note. Pick Kapy '
      'AI Cloud to make a note from them.';

  /// Said for a question to change a draft too long for this device's
  /// model to read and write again whole.
  static const _draftTooLong =
      'This draft is too long to change with Kapy AI on this device. Pick '
      'Kapy AI Cloud to change it.';

  /// Said when a draft is too long to keep as a note.
  static const _draftTooLongForNote = 'This draft is too long for a note.';

  /// Said for a question to change a post that came from a note Kapy AI
  /// may no longer read.
  static const _postUnread =
      'Kapy AI can no longer read the note this post came from.';

  static const _draftUnread =
      'Kapy AI can’t read this draft now, since it came from a note in '
      'Hidden Notes or Recently deleted.';

  /// Said under a change that was asked to look something up while
  /// searching the web is held back.
  static const _knownOnly =
      'Nothing was looked up online. This comes from what Kapy AI already '
      'knows.';

  /// What [question], answered with [using], may do about the web: only
  /// Kapy AI Cloud searches, once this device agreed to the notice, and
  /// never with the Settings switch off or after Answer without searching.
  /// Nothing at all while [kapyAiResearch] holds searching back.
  KapyWebSearch? _webSearchFor(KapyMessage question, KapyModel using) {
    if (!kapyAiResearch || using.kind != KapyModelKind.cloud) return null;
    if (!_store.webSearch || question.id == _withoutSearch) {
      return KapyWebSearch.off;
    }
    return _store.webSearchAgreed ? KapyWebSearch.on : KapyWebSearch.ask;
  }

  @override
  Future<void> answerWithoutSearching() async {
    if (_pending is! KapyWebSearchAsk) return;
    _withoutSearch = _askedFirst;
    await _answer();
  }

  /// Puts [act] on the answer with [id], wherever its chat is.
  /// A talk's answer cut in on once whole keeps only what was heard of it,
  /// trailing off; what it made stays made, with its card and Undo.
  void _talkHeardOnly(String id, String heard) {
    for (final chat in _book.chats) {
      final at = chat.messages.indexWhere((message) => message.id == id);
      if (at < 0) continue;
      _replace(
        _edit(
          chat,
          messages: [...chat.messages]
            ..[at] = chat.messages[at].withText(trailedOff(heard)),
        ),
      );
      return;
    }
  }

  void _record(String id, KapyAct act) {
    for (final chat in _book.chats) {
      final at = chat.messages.indexWhere((message) => message.id == id);
      if (at < 0) continue;
      _replace(
        _edit(
          chat,
          messages: [...chat.messages]..[at] = chat.messages[at].withAct(act),
        ),
      );
      return;
    }
  }

  @override
  String? get working => _working;
  String? _working;

  @override
  void markTask(KapyMessage answer) {
    final id = answer.act?.taskNoteId;
    final task = answer.act?.task;
    final note = id == null ? null : _notes.byId(id);
    if (task == null || note == null || note.isTrashed) return;
    if (note.isHidden && !_hiddenOpen) return;
    final title = note.body.indexOf('\n');
    final at = title < 0 ? -1 : note.body.indexOf(task.text, title + 1);
    if (at < 0) return;
    ChangeWash.show(note.id, note.body, [
      TextRange(start: at, end: at + task.text.length),
    ]);
  }

  @override
  bool canUndo(KapyMessage answer) =>
      answer.act?.status == KapyActStatus.applied &&
      _undos.containsKey(answer.id);

  @override
  void undo(KapyMessage answer) {
    final undo = _undos.remove(answer.id);
    final act = answer.act;
    if (undo == null || act == null) return;
    if (!undo.possible()) {
      _pending = const KapyFailed(
        'This can’t be undone here any more, because those lines have '
        'changed since.',
        retry: false,
      );
      _notify();
      return;
    }
    undo.run();
    _record(answer.id, act.copyWith(status: KapyActStatus.undone));
  }

  @override
  bool canApply(KapyMessage answer) =>
      answer.act?.status == KapyActStatus.suggested &&
      _suggestions.containsKey(answer.id);

  @override
  void applySuggestion(KapyMessage answer) =>
      unawaited(_applySuggestion(answer));

  Future<void> _applySuggestion(KapyMessage answer) async {
    final suggestion = _suggestions[answer.id];
    if (suggestion == null || _library == null) return;
    final making = _make(answer.id, suggestion, confirmed: true);
    final made = making is _Made ? making : await making;
    if (made.act case final act?) {
      _record(answer.id, act);
      return;
    }
    _suggestions.remove(answer.id);
    _record(answer.id, answer.act!.copyWith(status: KapyActStatus.dismissed));
    _pending = KapyFailed(made.refused!, retry: false);
    _notify();
  }

  @override
  void dismissSuggestion(KapyMessage answer) {
    final act = answer.act;
    if (act == null || _suggestions.remove(answer.id) == null) return;
    _record(answer.id, act.copyWith(status: KapyActStatus.dismissed));
  }

  /// Translates [voice] as [asked] says, a part at a time with [using], or
  /// with the device's translator for [pair], and adds the parts to [chat],
  /// each an answer of its own so that every one fits a synced record, once
  /// all of them are in. A translation that stops partway is never kept: the
  /// parts that came back wait for Try again, which asks only for the rest.
  Future<void> _translate(
    KapyChat chat,
    ({Note note, NoteVoiceRef ref}) voice,
    KapyMessage question,
    ({TranslateScope scope, Language language}) asked,
    KapyModel using,
    ({String from, String to})? pair,
  ) async {
    final sent = translationParts(voice.ref, asked.scope);
    if (sent.isEmpty) {
      throw AnswerFailed(switch (asked.scope) {
        TranslateScope.summary => 'This recording has no summary to translate.',
        TranslateScope.transcript =>
          "This recording's transcript has no words to translate.",
      }, retry: false);
    }
    final kept = _translated;
    final done =
        kept != null &&
            kept.question == question.id &&
            kept.using == using &&
            listEquals(kept.sent, sent)
        ? kept.done
        : <String>[];
    _translated = (question: question.id, using: using, sent: sent, done: done);
    final title = _recordingTitle(voice);
    for (var i = done.length; i < sent.length; i++) {
      _draft = KapyTranslationDraft(
        text: stitchTranslation(done),
        done: i,
        parts: sent.length,
      );
      _notify();
      final notes = readableNotes(_notes, [
        ReadNote(
          id: voice.note.id,
          title: title.length > 180 ? title.substring(0, 180) : title,
          text: sent[i],
          edited: voice.note.updatedAt,
        ),
      ]);
      if (notes.isEmpty) {
        throw AnswerFailed(_refusal(chat.recording!), retry: false);
      }
      if (pair != null) {
        final part = await _translatedOnDevice(pair, sent[i], voice.ref);
        if (part == null) throw const _DeviceDeclined();
        done.add(part);
        continue;
      }
      final reply = await _engineFor(using).answer(
        using,
        AnswerRequest(
          question: translationQuestion(
            asked.scope,
            asked.language,
            part: i + 1,
            parts: sent.length,
          ),
          notes: notes,
          today: _now(),
        ),
      );
      final part = translatedPart(sent[i], reply);
      if (part == null) {
        throw const AnswerFailed(
          "Part of the translation didn't come back whole. Try again.",
        );
      }
      done.add(part);
    }
    _translated = null;
    final now = _chat(chat.id);
    if (now == null) return;
    _replace(
      _edit(
        now,
        messages: [
          ...now.messages,
          ..._translationAnswers(voice, done, using, _now()),
        ],
      ),
    );
  }

  /// [done]'s parts as the answers a translation of [voice] keeps, made by
  /// [using], from [at] on.
  List<KapyMessage> _translationAnswers(
    ({Note note, NoteVoiceRef ref}) voice,
    List<String> done,
    KapyModel using,
    DateTime at,
  ) {
    final read = KapyNoteRef(
      noteId: voice.note.id,
      title: _recordingTitle(voice),
      edited: voice.note.updatedAt,
    );
    return [
      // A millisecond apart, so every device puts them in this order.
      for (final (index, text) in done.indexed)
        KapyMessage(
          id: NotesStore.newId(),
          role: KapyRole.assistant,
          text: text,
          at: at.add(Duration(milliseconds: index)),
          read: [read],
          model: using,
        ),
    ];
  }

  static String _recordingTitle(({Note note, NoteVoiceRef ref}) voice) {
    final named = voice.ref.summary?.title.trim() ?? '';
    return named.isEmpty ? voice.note.title : named;
  }

  /// The base languages the device's translator is asked to translate
  /// [ref] into [language] with, from its transcript's language. Null when
  /// there's no translator here, or nothing to translate between.
  ({String from, String to})? _devicePair(NoteVoiceRef ref, Language language) {
    final heard = languageNamed(ref.transcript?.lang ?? '');
    if (_translator == null || heard == null || heard.base == language.base) {
      return null;
    }
    return (from: heard.base, to: language.base);
  }

  /// [part] of [ref] translated by the device's translator for [pair], or
  /// null when it couldn't, or what came back isn't whole.
  Future<String?> _translatedOnDevice(
    ({String from, String to}) pair,
    String part,
    NoteVoiceRef ref,
  ) async {
    final text = await translateLines(
      part,
      ref,
      (words) => _translator!.translate(pair.from, pair.to, words),
    );
    return text == null ? null : translatedPart(part, text);
  }

  /// Saves the transcript of the recording [hash] in the note [noteId]
  /// translated into [to], an ISO 639-1 code, by the device's translator:
  /// the same chat Translate to… keeps, under Earlier and never opened.
  /// Nothing happens while Kapy AI is off, when the recording already has
  /// that translation, or when the device can't translate it.
  Future<void> keepTranscriptTranslation(
    String noteId,
    String hash,
    String to,
  ) async {
    final language = languageNamed(to);
    final link = KapyRecordingRef(noteId: noteId, hash: hash);
    final voice = _recording(link);
    if (!enabled ||
        language == null ||
        voice == null ||
        _hasTranslation(link, language)) {
      return;
    }
    final pair = _devicePair(voice.ref, language);
    final sent = translationParts(voice.ref, TranslateScope.transcript);
    if (pair == null || sent.isEmpty) return;
    final done = <String>[];
    for (final part in sent) {
      final translated = await _translatedOnDevice(pair, part, voice.ref);
      if (translated == null) return;
      done.add(translated);
    }
    // Asked for in the meantime, or hidden: nothing is added.
    if (_recording(link) == null || _hasTranslation(link, language)) return;
    final at = _now();
    _replace(
      KapyChat(
        id: NotesStore.newId(),
        title: translationTitle(TranslateScope.transcript, language),
        createdAt: at,
        updatedAt: at,
        model: defaultModel,
        messages: [
          KapyMessage(
            id: NotesStore.newId(),
            role: KapyRole.user,
            text: translationRequest(TranslateScope.transcript, language),
            at: at,
          ),
          ..._translationAnswers(
            voice,
            done,
            KapyModel.translator,
            at.add(const Duration(milliseconds: 1)),
          ),
        ],
        recording: link,
      ),
    );
  }

  /// Whether a chat about [link] asks for its transcript in [language].
  bool _hasTranslation(KapyRecordingRef link, Language language) {
    final asked = translationRequest(TranslateScope.transcript, language);
    return _all.any(
      (chat) =>
          chat.recording == link &&
          chat.messages.any(
            (message) => message.role == KapyRole.user && message.text == asked,
          ),
    );
  }

  /// The note and recording [link] names, when Kapy AI may read it: the
  /// note is there and not hidden, and the recording has a transcript.
  ({Note note, NoteVoiceRef ref})? _recording(KapyRecordingRef link) {
    for (final note in _notes.allNotes) {
      if (note.id != link.noteId || note.isHidden || note.isTrashed) continue;
      for (final ref in note.attachments) {
        if (ref is NoteVoiceRef &&
            ref.hash == link.hash &&
            (ref.transcript?.segments.isNotEmpty ?? false)) {
          return (note: note, ref: ref);
        }
      }
    }
    return null;
  }

  /// The recap of [read]'s period as one note, once it is made: its words
  /// as they read when it opens, so a line from a note hidden since is left
  /// out ([RecapStory.read]). Null while there is none, or nothing of it is
  /// left.
  ReadNote? _overview(KapyPeriodRead read) {
    final chat = recapChatOf(_book.chats, read.period);
    final story = chat == null ? null : RecapStory.read(chat, read.material);
    if (story == null || story.lines.text.isEmpty) return null;
    return ReadNote(
      id: '',
      title: recapTitle(read.period),
      text: story.lines.text,
      edited: story.record.madeAt,
    );
  }

  /// Why a chat about [period] cannot be answered here.
  String _unread(RecapPeriod period) =>
      'Kapy AI can’t read ${period.label} here. Remove it to ask about all '
      'your notes.';

  /// What the calculator shows beside each line of [note], by line from 0:
  /// what the person reads there, so a total is read as the note shows it.
  /// A line still waiting on exchange rates shows nothing, and so says
  /// nothing.
  Map<int, String> _shownResults(Note note) {
    final calculator = _calculator?.call();
    if (calculator == null) return const {};
    return {
      for (final MapEntry(key: line, value: result) in shownResults(
        note,
        noteAnalysis(note, markdown: _markdownNote()),
        engine: calculator,
        calculationsHidden: _notes.calculationsHidden(note.id),
      ).entries)
        line: result.text,
    };
  }

  /// Why [_recording] found nothing to read for [link].
  String _refusal(KapyRecordingRef link) {
    final note = _notes.byId(link.noteId);
    if (note?.isHidden ?? false) {
      return "Kapy AI doesn't read voice notes in Hidden Notes.";
    }
    if (note?.isTrashed ?? false) {
      return "Kapy AI doesn't read notes in Recently deleted.";
    }
    return 'This recording has no transcript to read.';
  }

  /// [media] with the notes hidden or deleted while it was gathered taken
  /// out, and their pictures with them: a video written out can take
  /// minutes, and nothing of a hidden note may reach a model. A note of no
  /// note of its own, a period's tasks or recap, stays when [keepUnnamed].
  GatheredMedia _stillReadable(
    GatheredMedia media, {
    required bool keepUnnamed,
  }) {
    final readable = readableNotes(
      _notes,
      media.notes,
      hidden: _hiddenOpen,
    ).toSet();
    final kept = [
      for (final (index, note) in media.notes.indexed)
        if (readable.contains(note) || (keepUnnamed && note.id.isEmpty)) index,
    ];
    if (kept.length == media.notes.length) return media;
    return GatheredMedia(
      notes: [for (final index in kept) media.notes[index]],
      images: [
        for (final image in media.images)
          if (kept.indexOf(image.note) case final at when at >= 0)
            AnswerImage(note: at, kind: image.kind, jpeg: image.jpeg),
      ],
      leftOut: media.leftOut,
      read: {
        for (final note in kept.map((index) => media.notes[index]))
          note.id: ?media.read[note.id],
      },
    );
  }

  /// Whether [model] is sent a question's pictures: Kapy AI Cloud, and the
  /// person's own key for a model that sees them. The device's model, Codex
  /// and Claude Code read words alone.
  /// Whether, with nothing tagged, [model] reads from all the person's
  /// notes: every model but the coding apps on this computer, which keep
  /// reading only the notes that match.
  bool _readsEverything(KapyModel model) => switch (model.kind) {
    KapyModelKind.codex || KapyModelKind.claudeCode => false,
    _ => true,
  };

  bool _seesPictures(KapyModel model) => switch (model.kind) {
    KapyModelKind.cloud => true,
    KapyModelKind.openRouter => _openRouter.seesPictures(model),
    KapyModelKind.device ||
    KapyModelKind.codex ||
    KapyModelKind.claudeCode => false,
  };

  /// What [model] reads of the notes, or of a recording.
  RetrievalBudget _budgetFor(KapyModel model) =>
      model.kind == KapyModelKind.device
      ? RetrievalBudget.device(_device.noteChars)
      : RetrievalBudget.cloud;

  /// What has to happen before [model] may answer, or null when nothing.
  /// [recording] when the question is about one, and [cloudOnly] when it
  /// can't be answered on this device, which no card then offers.
  KapyPending? _holdFor(
    KapyModel model, {
    bool recording = false,
    bool cloudOnly = false,
  }) {
    final blocked = _device.state.note;
    // Nothing on this device can answer and the person is not on Pro: the
    // note says more than "part of Pro" would, so it goes first.
    if (blocked != null &&
        !cloudOnly &&
        !isPro &&
        model.kind != KapyModelKind.codex &&
        model.kind != KapyModelKind.claudeCode &&
        model.kind != KapyModelKind.openRouter) {
      return KapyFailed(blocked, fallbacks: _alternativesTo(model));
    }
    final account = _accountOf(model.kind);
    if (account != null) {
      // A choice that cannot answer right now says so, rather than asking
      // consent for a send that would fail. The card offers what would work.
      if (!_usable(model)) {
        return KapyAccountError(
          account: account,
          model: model,
          fallbacks: _alternativesTo(model, device: !cloudOnly),
        );
      }
      return _store.hasAccountConsent(account)
          ? null
          : KapyAccountConsent(account);
    }
    if (model.kind == KapyModelKind.cloud) {
      if (!isPro) return _cloudLocked(model, device: !cloudOnly);
      if (_store.cloudConsent || (recording && _store.recordingCloudConsent)) {
        return null;
      }
      return KapyCloudConsent(recording: recording, device: !cloudOnly);
    }
    final state = _device.state;
    return switch (state.status) {
      DeviceModelStatus.builtIn || DeviceModelStatus.ready => null,
      DeviceModelStatus.notDownloaded => KapyDownloadAsk(state.totalBytes),
      DeviceModelStatus.downloading => KapyDownloading(
        received: state.receivedBytes,
        total: state.totalBytes,
      ),
      DeviceModelStatus.needsSystemFeature => KapyFailed(
        state.note ?? PlatformDeviceModel.appleOffNoRoom,
        fallbacks: _alternativesTo(model),
      ),
      DeviceModelStatus.unavailable => KapyFailed(
        "This device can't run an on-device model.",
        fallbacks: _alternativesTo(model),
      ),
    };
  }

  @override
  KapyCloudLocked? get lockedUpFront =>
      model.kind == KapyModelKind.cloud && !isPro ? _cloudLocked(model) : null;

  /// Kapy AI Cloud refused [model]'s question: [signIn] when the server said
  /// the session ended, [upgrade] when it said there's no Pro, and either
  /// whenever this device already knows it. [device] offers the device's
  /// model among the ways out.
  KapyCloudLocked _cloudLocked(
    KapyModel model, {
    bool signIn = false,
    bool upgrade = false,
    bool device = true,
  }) => KapyCloudLocked(
    signIn: signIn || !_signedIn,
    upgrade: upgrade || !isPro,
    fallbacks: _alternativesTo(model, device: device),
  );

  /// What could answer instead of [using], as choices for the person to make,
  /// the device's model among them when [device]. Never applied on their
  /// behalf: each still asks for its own consent.
  List<KapyModel> _alternativesTo(KapyModel using, {bool device = true}) {
    final out = <KapyModel>[];
    final local = device ? _deviceModel : null;
    if (local != null && local != using && _usable(local)) out.add(local);
    if (isPro && using.kind != KapyModelKind.cloud) out.add(KapyModel.cloud);
    for (final account in accounts) {
      if (!account.enabled) continue;
      for (final model in account.models) {
        if (model != using && _usable(model)) out.add(model);
      }
    }
    return out;
  }

  static KapyAccountKind? _accountOf(KapyModelKind kind) => switch (kind) {
    KapyModelKind.codex => KapyAccountKind.codex,
    KapyModelKind.claudeCode => KapyAccountKind.claudeCode,
    KapyModelKind.openRouter => KapyAccountKind.openRouter,
    KapyModelKind.device || KapyModelKind.cloud => null,
  };

  AnswerEngine _engineFor(KapyModel model) => switch (model.kind) {
    KapyModelKind.device => _device,
    KapyModelKind.cloud => _cloud,
    KapyModelKind.codex => _codex,
    KapyModelKind.claudeCode => _claudeCode,
    KapyModelKind.openRouter => _openRouter,
  };

  /// The device's model as the way out of a state, unless it is the model
  /// that is stuck.
  KapyModel? _otherDeviceModel(KapyModel using) {
    final device = _deviceModel;
    return device == using ? null : device;
  }

  /// When no note held the question's words or anything they mean: what
  /// the search looked for, as the question wrote it, and @ to pick notes
  /// instead. When the latest notes were read in their place, that they
  /// were, or nothing when the question named nothing to look for.
  String? _lookedFor(String question, Retrieval retrieval) {
    final words = retrieval.lookedFor;
    if (words == null) return null;
    final named = [
      for (final word in words)
        if (!_vagueWords.contains(word))
          '“${RegExp(RegExp.escape(word), caseSensitive: false).firstMatch(question)?[0] ?? word}”',
    ].take(3).toList();
    if (retrieval.latest > 0) {
      final latest = retrieval.latest == 1
          ? 'your latest note'
          : 'your latest notes';
      return switch (named) {
        [] => null,
        [final one] =>
          'No note mentions $one, so Kapy AI read $latest. Type @ to pick '
              'others.',
        [...final rest, final last] =>
          'No note mentions ${rest.join(', ')} or $last, so Kapy AI read '
              '$latest. Type @ to pick others.',
      };
    }
    final looked = switch (named) {
      [] => 'Kapy AI couldn’t tell which notes you mean',
      [final one] => 'No note mentions $one',
      [...final rest, final last] =>
        'No note mentions ${rest.join(', ')} or $last',
    };
    return '$looked. Type @ to pick the notes to ask about.';
  }

  /// Words a question asks with that no note is about.
  static const _vagueWords = {
    'much',
    'many',
    'far',
    'way',
    'lot',
    'lots',
    'stuff',
    'info',
    'information',
    'details',
    'anything',
    'everything',
  };

  /// [messages] with each answer that was written again left out, so the
  /// chat so far reads as the person sees it: each question, and the last
  /// version of its answer.
  static List<KapyMessage> _latestVersions(List<KapyMessage> messages) => [
    for (final (i, message) in messages.indexed)
      if (message.role == KapyRole.user ||
          i == messages.length - 1 ||
          messages[i + 1].role == KapyRole.user)
        message,
  ];

  /// [message] as it goes to a model, its words [text] (as
  /// [AnswerHandles.forModel] made them), cut to
  /// [AnswerRequest.maxHistoryChars].
  static KapyMessage _clipped(KapyMessage message, String text) =>
      text.isEmpty && message.attached.isNotEmpty
      ? KapyMessage(
          id: message.id,
          role: message.role,
          text: kapyAttachedAsk(message.attached.length),
          at: message.at,
          web: message.web,
        )
      : text == message.text && text.length <= AnswerRequest.maxHistoryChars
      ? message
      : KapyMessage(
          id: message.id,
          role: message.role,
          text: text.length <= AnswerRequest.maxHistoryChars
              ? text
              : text.substring(0, AnswerRequest.maxHistoryChars),
          at: message.at,
          web: message.web,
        );

  /// What the attachment [hash] of the note [noteId] is, for an earlier
  /// answer's picture told as words.
  AnswerMediaKind? _kindOf(String noteId, String hash) {
    for (final ref in _notes.byId(noteId)?.attachments ?? const []) {
      if (ref.hash == hash) return AnswerMediaKind.ofNote(ref);
    }
    return null;
  }

  @override
  Future<void> proceed() async {
    switch (_pending) {
      case KapyCloudConsent(:final recording):
        if (recording) {
          _store.recordingCloudConsent = true;
        } else {
          _store.cloudConsent = true;
        }
        await _answer();
      case KapyAccountConsent(:final account):
        _store.giveAccountConsent(account);
        await _answer();
      case KapyWebSearchAsk(:final words, :final agreed):
        _store.webSearchAgreed = true;
        if (_askedFirst case final id?) {
          _searchFor = (id: id, words: words, agreed: agreed);
        }
        await _answer();
      case KapyDownloadAsk():
        _downloadMoved = false;
        _device.download();
        final state = _device.state;
        _pending = KapyDownloading(
          received: state.receivedBytes,
          total: state.totalBytes,
        );
        _notify();
      case KapyLimitReached(:final fallback?):
        await answerWith(fallback);
      case KapyAccountError(:final account) when _isTool(account):
        await _check(account == KapyAccountKind.codex ? _codex : _claudeCode);
        if (_checks[account]?.status == KapyAccountStatus.connected) {
          await _answer();
        }
      case KapyAccountError() ||
          KapyOffline() ||
          KapyUnreachable() ||
          KapyFailed():
        await _answer();
      case KapyDownloading() || KapyLimitReached() || KapyCloudLocked() || null:
        return;
    }
  }

  @override
  Future<void> answerWith(KapyModel model) async {
    pickModel(model);
    final chat = current;
    if (!_answering &&
        _pending == null &&
        chat != null &&
        chat.messages.length > 1 &&
        chat.messages.last.role == KapyRole.assistant) {
      _again = chat.messages.last.id;
    }
    _pending = null;
    await _answer();
  }

  @override
  void dismissPending() {
    if (_pending is KapyDownloading) _device.cancel();
    _pending = null;
    _notify();
  }

  KapyTalk? _talk;
  _KapyTalkHost? _talkHost;

  @override
  KapyTalk? get talk => _talk;

  @override
  String? get talkNoteId => _talkHost?.noteId;

  /// Starts a talk with Kapy AI, about the note [noteId] when the person is
  /// in one, through [audio]. A talk still going on ends first.
  @override
  KapyTalk startTalk(
    TalkAudio audio, {
    String? noteId,
    TalkConnector? connect,
    TalkOpening opening = TalkOpening.ask,
  }) {
    unawaited(_talk?.end());
    _talk?.removeListener(_onTalk);
    final day = opening == TalkOpening.day;
    final notes = _talkHost = day ? null : _KapyTalkHost(this, noteId);
    final TalkHost host = notes ?? _DayTalkHost(this);
    final talk = _talk = KapyTalk(
      connect:
          connect ??
          () => WebSocketTalkConnection.open(
            baseUrl: _apiBaseUrl,
            token: _token(),
            deviceId: _deviceId(),
          ),
      audio: audio,
      host: host,
      speed: _store.talkSpeed,
      onSpeed: (speed) => _store.talkSpeed = speed,
      voice: _store.talkVoice,
      sensitivity: talkSensitivity,
      // Wi-Fi to mobile data and back, on a phone: the talk rejoins over
      // the new network at once rather than waiting to notice the old one is
      // gone. A computer notices within seconds anyway.
      networkChanges: connect == null && AppPlatform.isMobile
          ? _networkChanges()
          : null,
      opening: opening,
    )..addListener(_onTalk);
    notes?.talk = talk;
    talk
      ..holdOff(inAppSound.playing.value)
      ..giveWay(inAppSound.recording.value);
    unawaited(talk.start());
    _onTalk();
    return talk;
  }

  void _onTalk() {
    inAppSound.callOn = inCall;
    _notify();
  }

  /// A recording or a video plays aloud, or stopped.
  void _onPlaying() => _talk?.holdOff(inAppSound.playing.value);

  /// The app records, or stopped.
  void _onRecording() => _talk?.giveWay(inAppSound.recording.value);

  /// Each time the phone moves to another network than the one it was on
  /// when the talk began: Wi-Fi to mobile data, or back.
  static Stream<void> _networkChanges() async* {
    final connectivity = Connectivity();
    String key(List<ConnectivityResult> results) =>
        (results.map((r) => r.name).toList()..sort()).join(',');
    var last = key(await connectivity.checkConnectivity());
    await for (final results in connectivity.onConnectivityChanged) {
      final now = key(results);
      if (now == last) continue;
      last = now;
      yield null;
    }
  }

  /// Puts the talk away, ending it if it still goes on, and opens its chat,
  /// which holds what was said, when anything was.
  @override
  void closeTalk() {
    if (hangUp() case final chatId?) openChat(chatId);
  }

  @override
  String? hangUp() {
    final talk = _talk;
    if (talk == null) return null;
    _talk = null;
    talk.removeListener(_onTalk);
    unawaited(talk.end());
    final chatId = _talkHost?.chatId;
    _talkHost = null;
    _onTalk();
    return chatId;
  }

  @override
  void openTalkChat() {
    if (_talkHost?.chatId case final chatId?) {
      openChat(chatId);
    } else {
      newChat();
    }
  }

  /// What a talk reads for its next turn: the open note first, then the
  /// notes that fit what the person has said so far, or the latest ones, as
  /// Kapy AI Cloud reads them for a typed question.
  Map<String, Object?> _talkContext(String heard, String? noteId) {
    const budget = RetrievalBudget.cloud;
    final open = noteId == null
        ? const <ReadNote>[]
        : retrieve(
            store: _notes,
            question: '',
            mentioned: [noteId],
            budget: budget,
            hidden: _hiddenOpen,
          ).notes;
    final found = retrieve(
      store: _notes,
      question: heard,
      budget: budget,
      hidden: _hiddenOpen,
      everything: true,
    ).notes;
    final notes = <ReadNote>[];
    var chars = 0;
    for (final note in readableNotes(_notes, [
      ...open,
      ...found.where((note) => note.id != noteId),
    ], hidden: _hiddenOpen)) {
      if (notes.length == budget.notes) break;
      if (chars + note.text.length > budget.chars) continue;
      chars += note.text.length;
      notes.add(note);
    }
    final hidden = {
      for (final note in _notes.allNotes)
        if (note.isHidden) note.id,
    };
    return {
      'notes': [
        for (final note in notes)
          {
            'title': note.title,
            'text': note.text,
            'edited': note.edited.toUtc().toIso8601String(),
            if (hidden.contains(note.id)) 'hidden': true,
          },
      ],
      'target': open.isNotEmpty && notes.isNotEmpty && notes.first.id == noteId
          ? 0
          : null,
      'markdownNote': _markdownNote(),
      'actions': [
        for (final action in kapyActionSpecs(
          settings: _library?.settings,
          host: _host != null,
        ))
          {'name': action.name, 'about': action.about},
      ],
      'today': _talkToday(),
    };
  }

  /// Today on this device, as a talk's context says it.
  String _talkToday() {
    final today = _now();
    String two(int value) => value.toString().padLeft(2, '0');
    return '${today.year}-${two(today.month)}-${two(today.day)}';
  }

  /// Makes what a talk's answer asks, as a typed answer's are made, and
  /// keeps the question and the answer in the talk's chat.
  Future<String?> _talkAnswered(
    String question,
    TalkDone done,
    _KapyTalkHost host,
  ) async {
    final noteId = host.noteId;
    final now = _now();
    final asked = KapyMessage(
      id: NotesStore.newId(),
      role: KapyRole.user,
      text: question,
      at: now,
    );
    final id = NotesStore.newId();
    var said = done.cut ? trailedOff(done.reply) : done.reply;
    KapyAct? changed;
    final reply = parseActReply(
      jsonEncode({
        'reply': done.reply,
        'changes': [
          for (final change in done.changes)
            {'op': change.op, 'quote': change.quote, 'text': change.text},
        ],
        'newNote': done.newNote == null
            ? null
            : {'title': done.newNote!.title, 'body': done.newNote!.body},
        'actions': [
          for (final action in done.actions)
            {'do': action.name, 'input': action.input},
        ],
      }),
    );
    final library = _library;
    if (!done.cut && reply != null && reply.doesSomething && library != null) {
      final made = await _make(id, (
        reply: reply,
        question: question,
        targetId: noteId,
        markdownNote: _markdownNote(),
        rewrites: true,
        searched: false,
        offered: {
          for (final action in kapyActionSpecs(
            settings: library.settings,
            host: _host != null,
          ))
            action.name,
        },
        asked: now,
        files: const [],
        media: () async => const [],
        within: null,
        talk: true,
      ));
      said = made.refused ?? done.reply;
      changed = made.act;
    }
    final answer = KapyMessage(
      id: id,
      role: KapyRole.assistant,
      text: said,
      at: _now(),
      model: KapyModel.cloud,
      credits: 0,
      act: changed,
    );
    final chat = host.chatId == null ? null : _chat(host.chatId!);
    if (chat == null) {
      final created = KapyChat(
        id: NotesStore.newId(),
        title: _titleFor(question),
        createdAt: now,
        updatedAt: now,
        model: KapyModel.cloud,
        messages: [asked, answer],
        talk: host.began ?? now,
      );
      host.chatId = created.id;
      _replace(created);
    } else {
      _replace(_edit(chat, messages: [...chat.messages, asked, answer]));
    }
    return id;
  }

  @override
  void dispose() {
    inAppSound.playing.removeListener(_onPlaying);
    inAppSound.recording.removeListener(_onRecording);
    if (inCall) inAppSound.callOn = false;
    unawaited(_talk?.end());
    _talk?.removeListener(_onTalk);
    _stop?.call();
    _disposed = true;
    _device.removeListener(_onDevice);
    _notes.removeListener(_onNotes);
    _billing?.removeListener(_onBilling);
    _book.removeListener(_notify);
    _memories.removeListener(_notify);
    super.dispose();
  }
}

/// A change an answer asks for, with what applying it needs.
typedef _Made = ({KapyAct? act, String? refused});

typedef _Suggestion = ({
  ActReply reply,
  String question,
  String? targetId,
  bool markdownNote,
  bool rewrites,
  bool searched,
  Set<String> offered,
  DateTime asked,
  List<String> files,
  Future<List<NoteAttachmentRef>> Function() media,
  Set<String>? within,
  bool talk,
});

/// The person stopped an answer before it said anything.
/// A question that asks for a post: the network, the day's note, the
/// draft's title, and the draft it writes the next version of, or null for
/// a new one.
typedef _PostAsk = ({
  PostNetwork network,
  List<String> noteIds,
  String title,
  String? draftId,
});

class _Stopped implements Exception {
  const _Stopped();
}

/// The device's translator couldn't make a translation it said it could.
class _DeviceDeclined implements Exception {
  const _DeviceDeclined();
}

/// The day's call's side of a talk: it reads no notes and makes nothing.
/// What the person says stays on the talk, for the app to keep in their own
/// words.
class _DayTalkHost implements TalkHost {
  _DayTalkHost(this._ai);

  final KapyAiController _ai;

  @override
  String? get lang => _ai._talkLanguage();

  @override
  Map<String, Object?> context(String heard) => {
    'notes': const <Object?>[],
    'target': null,
    'markdownNote': _ai._markdownNote(),
    'actions': const <Object?>[],
    'today': _ai._talkToday(),
  };

  @override
  Future<String?> answered(String question, TalkDone done) async => null;

  @override
  Future<void> heardOnly(String answerId, String heard) async {}
}

/// Kapy AI's side of a talk: what it reads, and what its answers make.
class _KapyTalkHost implements TalkHost {
  _KapyTalkHost(this._ai, this.noteId);

  final KapyAiController _ai;
  final String? noteId;

  /// The chat that keeps the talk's words, once there are any.
  String? chatId;

  /// The talk this is the side of.
  KapyTalk? talk;

  /// When the talk began, once it has.
  DateTime? get began => talk?.began;

  @override
  String? get lang => _ai._talkLanguage();

  @override
  Map<String, Object?> context(String heard) => _ai._talkContext(heard, noteId);

  @override
  Future<String?> answered(String question, TalkDone done) =>
      _ai._talkAnswered(question, done, this);

  @override
  Future<void> heardOnly(String answerId, String heard) async =>
      _ai._talkHeardOnly(answerId, heard);
}
