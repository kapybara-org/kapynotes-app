import 'dart:async';
import 'dart:io' show Directory, File;
import 'dart:ui' show AppExitResponse, PlatformDispatcher;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import 'ai/answer_engine.dart';
import 'ai/device_model.dart';
import 'ai/kapy_ai.dart';
import 'ai/kapy_ai_controller.dart';
import 'ai/kapy_chat_book.dart';
import 'ai/kapy_memory.dart';
import 'ai/note_media.dart';
import 'billing/note_limit.dart';
import 'calendar/calendar_model.dart';
import 'calendar/calendar_region.dart';
import 'calendar/calendar_source.dart';
import 'calendar/calendar_times.dart';
import 'calendar/meeting_notes.dart';
import 'calendar/upcoming_meetings.dart';
import 'core/app_zoom.dart';
import 'core/keyring.dart';
import 'core/platform.dart';
import 'core/popup_keyboard.dart';
import 'core/region_time.dart';
import 'core/phone_keyboard.dart';
import 'core/appearance.dart';
import 'core/desktop_integration.dart';
import 'core/one_copy.dart';
import 'audio/noise_background.dart';
import 'audio/noise_removal.dart';
import 'audio/noise_removals.dart';
import 'audio/recording_file.dart';
import 'audio/voice_player.dart';
import 'data/voice_prefs.dart';
import 'meetings/call_sense.dart';
import 'meetings/linux_meeting_audio.dart';
import 'meetings/linux_sleep.dart';
import 'meetings/meeting_audio.dart';
import 'meetings/meeting_control.dart';
import 'meetings/meeting_folder.dart';
import 'meetings/meeting_language.dart';
import 'meetings/meeting_notes.dart';
import 'meetings/meeting_placement.dart';
import 'meetings/meeting_outline.dart';
import 'sync/device_name.dart';
import 'meetings/meeting_prefs.dart';
import 'meetings/meeting_recorder.dart';
import 'meetings/meeting_rules.dart';
import 'meetings/meeting_timeline.dart';
import 'meetings/platform_meeting_audio.dart';
import 'core/meeting_control_panel.dart';
import 'ui/meeting_control.dart';
import 'ui/meeting_commands.dart';
import 'ui/meeting_notification.dart';
import 'speech/apple_summarizer.dart';
import 'speech/apple_transcriber.dart';
import 'speech/cloud_access.dart';
import 'speech/cloud_summarizer.dart';
import 'speech/cloud_transcriber.dart';
import 'speech/gemma_summarizer.dart';
import 'speech/runtime_pack.dart';
import 'speech/sherpa_transcriber.dart';
import 'speech/speech_api.dart' show speechConsentVersion;
import 'speech/transcriber.dart';
import 'speech/local_model_store.dart';
import 'speech/local_models.dart';
import 'speech/summarizer.dart';
import 'speech/transcription_queue.dart';
import 'audio/voice_recording_controller.dart';
import 'core/quick_capture.dart';
import 'core/deep_links.dart';
import 'core/system_contrast.dart';
import 'core/system_transparency.dart';
import 'core/theme.dart';
import 'core/toast.dart';
import 'core/window_material.dart';
import 'data/auto_titles.dart';
import 'data/engine_provider.dart';
import 'data/folders.dart';
import 'data/note_days.dart';
import 'ui/drawn_window_buttons.dart';
import 'ui/note_day_scope.dart';
import 'ui/reminders/reminder_scope.dart';
import 'data/layout_prefs.dart';
import 'data/local_store.dart';
import 'data/tags.dart';
import 'data/task_library.dart';
import 'data/note.dart';
import 'data/task_index.dart';
import 'data/task_lines.dart';
import 'data/note_attachment.dart';
import 'data/notes_store.dart';
import 'data/onboarding.dart';
import 'ui/onboarding/onboarding_flow.dart';
import 'data/rates.dart';
import 'data/shortcut_prefs.dart';
import 'data/store_rating.dart';
import 'data/store_updates.dart';
import 'data/update_checker.dart';
import 'data/usage_counts.dart';
import 'images/image_picker.dart';
import 'ai/talk/platform_talk_audio.dart' show platformTalks;
import 'notify/app_reminders.dart' show launchTap, launchTapSoon;
import 'notify/day_call.dart' show dayCallOffered;
import 'notify/day_check_in.dart';
import 'notify/reminder.dart';
import 'notify/reminder_scheduler.dart';
import 'pages/note_pages.dart' show pagesOffLine;
import 'mcp/mcp_library.dart';
import 'mcp/mcp_settings.dart';
import 'mcp/mcp_service.dart';
import 'sync/account.dart';
import 'sync/key_store.dart';
import 'sync/sync_service.dart' show SyncStatus;
import 'ui/app_logo.dart';
import 'ui/focus_reveal.dart';
import 'ui/focus_ring.dart';
import 'ui/home_page.dart';
import 'ui/kapy_ai/kapy_call_layer.dart';
import 'ui/hidden_notes_gate.dart';
import 'ui/join/join_link_listener.dart';
import 'ui/join/joining_ui.dart';
import 'ui/sharing_notice_listener.dart';
import 'ui/store_rating_scope.dart';
import 'ui/instant_capture.dart';
import 'ui/calendars_pane.dart';
import 'ui/mcp_pane.dart';
import 'ui/menu_bar_panel.dart';
import 'ui/tasks/tasks_controller.dart';
import 'ui/notes_grouping.dart' show firstWeekday;
import 'recaps/recap_maker.dart';
import 'data/task_board.dart';
import 'speech/live_translation.dart';
import 'audio/dictation.dart';
import 'audio/live_text.dart';

/// Flutter's own actions, with a finger outside a text field putting a
/// phone's keyboard away.
final _appActions = <Type, Action<Intent>>{
  ...WidgetsApp.defaultActions,
  ...touchUnfocusActions,
};

/// Root widget. Owns the app-wide singletons and the macOS menu bar.
class KapyNotesApp extends StatefulWidget {
  const KapyNotesApp({
    super.key,
    required this.store,
    required this.notes,
    required this.rates,
    required this.prefs,
    required this.shortcuts,
    this.updates,
    this.storeUpdates,
    this.desktopIntegration,
    this.account,
    this.tasks,
    this.tags,
    this.folders,
    this.days,
    this.chats,
    this.reminders,
    this.launchTap,
    this.memories,
    this.recording,
    this.player,
    this.kapyAi,
    this.titleModel,
    this.imageAcquirer,
    this.phoneCameraAcquirer,
    this.lostImageRetriever,
    this.hiddenNotesGate,
    this.deepLinks,
    this.usage,
    this.calendars,
    this.calendarTimes,
    this.meetingAudio,
  });

  final LocalStore store;
  final NotesStore notes;
  final RatesRepository rates;
  final LayoutPrefs prefs;
  final ShortcutPrefs shortcuts;

  /// Null off macOS and Windows, where the app cannot update itself.
  final UpdateChecker? updates;

  /// What the App Store or Google Play offers, for a test to hand over. Left
  /// out, a phone makes its own; a computer has [updates] instead.
  final StoreUpdates? storeUpdates;
  final DesktopIntegration? desktopIntegration;

  /// Null when the build has no server to sync with.
  final Account? account;

  /// The anonymous daily usage count. Null wherever this build may not send
  /// one (UsageCounts.allowedInThisBuild), tests included.
  final UsageCounts? usage;

  /// Every checklist line as a task, for Tasks; null leaves Tasks out.
  final TaskLibrary? tasks;

  /// The person's tags and which notes carry them.
  final TagStore? tags;

  /// The person's folders and the notes filed in them.
  final FolderStore? folders;

  /// The day each note was given, where one was given; null leaves days out.
  final NoteDayStore? days;

  /// The order a person put each day's notes in as tabs on a phone, and the
  /// tabs they pinned; null leaves the order out.

  /// Kapy AI's chats, which the account syncs; Kapy AI keeps its own where
  /// this is left out.
  final KapyChatBook? chats;

  /// Reminders on notes and tasks; null leaves them out. Started in `main()`,
  /// where no test runs.
  final ReminderScheduler? reminders;

  /// The reminder tap that started the app, where it was read before the
  /// app was built, as a desktop's `main()` reads it with the notes. Where
  /// the notes are read here, the tap is read beside them.
  final ReminderTap? launchTap;

  /// What Kapy AI remembers, which the account syncs; Kapy AI keeps its own
  /// where this is null.
  final KapyMemories? memories;

  /// Owns the microphone. Injectable so a test can hand over a recorder with
  /// no microphone behind it — the real one starts a one-second ticker that
  /// `pumpAndSettle` would wait on forever.
  final VoiceRecordingController? recording;

  /// Plays recordings back, for a test to hand over one with no sound
  /// engine behind it. Left out, the app makes its own.
  final VoicePlayer? player;

  /// Kapy AI, for a test to hand over. Left out, a build that carries it
  /// makes its own.
  final KapyAi? kapyAi;

  /// What names new notes, for a test to hand over. Left out, the model
  /// this platform has.
  final TitleModel? titleModel;

  /// Native image boundaries, injectable for launch and recovery tests.
  final ImageFileAcquirer? imageAcquirer;
  final MediaFileAcquirer? phoneCameraAcquirer;
  final LostImageRetriever? lostImageRetriever;

  /// Injectable so UI tests can cross the authentication boundary without a
  /// native credential prompt.
  final HiddenNotesGate? hiddenNotesGate;

  /// Links that opened the app. Built in `main()` rather than here: with no
  /// native side, as in every widget test, cancelling a subscription to the
  /// platform's stream never completes, so a test that built one would hang.
  final DeepLinks? deepLinks;

  /// The calendars, which the meeting reminder shares. Left out, as in
  /// a test, the app makes its own, which reads nothing until something
  /// shows them.
  final CalendarSource? calendars;

  /// The times tasks and notes keep, for a test to hand over. Left out, the
  /// ones this build keeps.
  final CalendarTimes? calendarTimes;

  /// What the computer says of calls and records them with, for a test to
  /// hand over. Left out, the computer's own on a Mac or Windows; nothing
  /// elsewhere.
  final PlatformMeetingAudio? meetingAudio;

  @override
  State<KapyNotesApp> createState() => _KapyNotesAppState();
}

class _KapyNotesAppState extends State<KapyNotesApp>
    with WidgetsBindingObserver {
  static const _rateRefreshDelay = Duration(seconds: 2);

  /// Behind the rate refresh on purpose: whatever else is happening after the
  /// first frame, transcription is the least urgent of it.
  static const _transcriptionDrainDelay = Duration(seconds: 3);
  // Behind the rate refresh: neither is urgent, and launch belongs to the
  // first frame rather than to two background fetches racing it.
  static const _updateCheckDelay = Duration(seconds: 5);

  /// The temp-directory sweep is disk work nobody is waiting on; last of all.
  static const _tempSweepDelay = Duration(seconds: 6);

  /// Recently deleted is checked after that, and then once a day.
  static const _trashCheckDelay = Duration(seconds: 7);

  final TextEditingController _launchController = TextEditingController();
  final MobilePopupKeyboardObserver _popupKeyboardObserver =
      MobilePopupKeyboardObserver();

  /// Owns the microphone, and lives here rather than on the page below so a
  /// recording survives the page rebuilding — and so every lifecycle hook in
  /// this class can end one before the app goes away.
  late final VoiceRecordingController _recording =
      widget.recording ?? VoiceRecordingController();

  /// The menu bar panel's Tasks, over the same library the Tasks page reads.
  /// Only where there is a panel: macOS, with the desktop integration.
  late final TasksController? _panelTasks = switch ((
    widget.desktopIntegration,
    widget.tasks,
  )) {
    (_?, final tasks?) when AppPlatform.isMacOS => TasksController(
      notes: widget.notes,
      library: tasks,
      canEdit: _panelCanEdit,
      now: widget.notes.now,
    ),
    _ => null,
  };

  bool _panelCanEdit(Note note) => panelCanEdit(
    note,
    limit: widget.account?.noteLimit,
    canEditShared: widget.account?.sharing?.canEdit,
  );

  /// One player for the whole app: starting a second recording stops the
  /// first, and a phone never holds two claims on its audio session.
  ///
  /// The account is read at every press rather than once here: it signs in
  /// and out while the player lives on, and a recording made on another device
  /// needs one to come down.
  ///
  /// A recording whose noise was removed here plays its clean copy instead.
  late final VoicePlayer _player =
      widget.player ??
      VoicePlayer(
        files: (hash) async =>
            await _noise?.playable(hash) ?? await _openRecording(hash),
      );

  /// A recording as Remove noise shows it outside the app: named as its card
  /// names it, and opened from there in its note. A recording in no note on
  /// the open lists, a hidden note's among them, goes by "Voice note" and
  /// opens nothing, so nothing of a hidden note shows on a locked phone.
  NoiseRecording _describeRecording(String hash) {
    for (final note in widget.notes.notes) {
      for (final ref in note.attachments) {
        if (ref is! NoteVoiceRef || ref.hash != hash) continue;
        final title = ref.summary?.title.trim() ?? '';
        return (name: title.isEmpty ? 'Voice note' : title, noteId: note.id);
      }
    }
    return (name: 'Voice note', noteId: null);
  }

  Future<File?> _openRecording(String hash) => openRecording(
    hash,
    blobs: widget.notes.blobs,
    fetch: widget.account?.imageFetch,
  );

  /// Remove noise. Null where this build carries no cleaner.
  NoiseRemovals? _noise;

  /// Turns recordings into words, across launches. Its file is only touched
  /// once something has been recorded, so a device that never records pays a
  /// single `File.exists` for it at startup and nothing else.
  TranscriptionQueue? _transcriptions;
  VoicePrefs? _voicePrefs;

  /// The person's choices about meetings, and what the computer says of
  /// calls: only on a Mac and on Windows, the computers that record meetings
  /// so far.
  MeetingPrefs? _meetingPrefs;

  /// Lets the sound go on its day while the app stays open.
  Timer? _soundSweep;
  MeetingAudio? _meetingAudio;
  StreamSubscription<CallChange>? _meetingCalls;
  CallSense? _meetingSense;

  /// Recording meetings, with the live control that shows it: only where
  /// the control can be shown, since nothing asks or records unseen.
  MeetingRecorder? _meetingRecorder;
  MeetingControl? _meetingControl;
  MeetingControlPanel? _meetingPanel;
  MeetingNotification? _meetingNotification;

  /// Writes each kept recording up into its meeting's note.
  MeetingNotes? _meetingNotes;

  /// What this computer is called, said in a meeting's note where its sound
  /// is kept.
  String _meetingDevice = '';

  /// The calendar's meeting the recording under way is of, as the live
  /// control last found it.
  CalendarEvent? _recordedMeeting;
  final _meetingLineEdits = StreamController<void>.broadcast();
  final _meetingNotesToRead = StreamController<String>.broadcast();
  final _meetingNotesToShare = StreamController<String>.broadcast();

  /// Kapy AI, built only in builds that carry it. Held here for the reason
  /// [_localModels] is: closing the panel must not drop a chat mid-answer.
  KapyAi? _kapyAi;

  /// Recaps, made with [_kapyAi]. Held here for the same reason: a recap
  /// carries on after its drawer closes, and its notes listener takes a
  /// hidden or deleted note's words out of recaps already made.
  RecapMaker? _recaps;

  /// The [DateTime.weekday] weeks start on where the app is used, read from
  /// the app's localizations as it builds.
  int _weekStart = DateTime.sunday;
  late final TitleModel? _titleModel =
      widget.titleModel ?? platformTitleModel();
  late final StoreUpdates? _storeUpdates =
      widget.storeUpdates ??
      (AppPlatform.isMobile ? StoreUpdates(widget.store) : null);

  /// The store's own rating request, after a good moment, on a phone only.
  late final StoreRating? _storeRating = AppPlatform.isMobile
      ? StoreRating(widget.store, calm: _calmForRating)
      : null;

  /// The navigator everything over the app opens on: Settings, sheets and
  /// dialogs, for whether the screen is calm enough for [_storeRating].
  final GlobalKey<NavigatorState> _navigator = GlobalKey();
  final _callNavigation = KapyCallNavigation();

  bool _calmForRating() =>
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed &&
      !_recording.isRecording &&
      screenIsCalm(_navigator.currentState);

  void _countWritingDays() =>
      _storeRating?.writingDays(widget.notes.writingDays);

  /// The MCP server and its settings, on the Mac and Windows only: the
  /// computers an assistant runs on, and where the app can listen locally.
  McpService? _mcp;

  /// The person's calendars. Built here and read only once Settings or a
  /// calendar view opens it.
  late final CalendarSource _calendars =
      widget.calendars ?? CalendarSource.forThisDevice(widget.store);

  /// The speech models on this device. Held here rather than in the settings
  /// dialog so that closing settings does not abandon a download of two
  /// thirds of a gigabyte. Costs an allocation at launch and no disk at all
  /// until the voice pane asks it to look.
  LocalModelStore? _localModels;

  /// Where summaries are written, cloud or device. Built once and read
  /// through, so changing the setting takes effect on the next recording
  /// rather than on the next launch.
  Summarizer? _summarizer;

  /// Just the device half, which settings shows on its own so it can say why
  /// it is or is not available on this machine.
  DeviceSummarizer? _deviceSummarizer;

  /// Where recordings become words, cloud or device. The twin of
  /// [_summarizer], built and read the same way.
  Transcriber? _transcriber;

  /// Just the device half, for the same reason [_deviceSummarizer] is kept:
  /// settings has to say whether this machine can do it, and why not.
  DeviceTranscriber? _deviceTranscriber;

  /// Whether this computer can write meetings down in the language chosen
  /// in Settings › Voice, with the device half held to another.
  MeetingLanguage? _meetingLanguage;

  /// Online speech to text, which Settings routes voice notes to and Kapy AI
  /// writes an attached audio file out with while Settings has it on.
  CloudTranscriber? _cloudTranscriber;

  /// Which of the two engines the plan lets each saved choice use. Read by
  /// both routers and the queue, so the free plan runs here without the
  /// setting itself ever changing.
  CloudAccess? _cloudAccess;

  /// Held separately from [_deviceSummarizer] because it is the one that owns
  /// memory: it has to be told when the app goes away.
  GemmaSummarizer? _gemma;
  EngineProvider? _engines;

  /// How assistants read and change notes: the ones connected to this
  /// computer, and Kapy AI. The calculator is there once the notes are.
  late final McpLibrary _library = McpLibrary(
    notes: widget.notes,
    engine: () => _engines!.engine,
    markdown: () => widget.prefs.markdownEnabled,
    tags: widget.tags,
    folders: widget.folders,
    days: widget.days,
    settings: _settings,
    sharedWithMe: _sharedWithMe,
    canCreate: () => widget.account?.noteLimit?.canCreate ?? true,
    isLocked: (note) => widget.account?.noteLimit?.isLocked(note) ?? false,
    taskEntry: _taskEntryAt,
    saveTaskEntry: widget.tasks == null ? null : _saveTaskEntry,
    catchUpTasks: _catchUpTasks,
    pageOffLine: _pageOffLine,
    pageOffUnsaid: (note) => widget.account?.pages?.takeSaidHere(note.id),
  );

  /// The settings Kapy AI and connected apps read and change.
  late final McpSettings _settings = McpSettings(
    prefs: widget.prefs,
    voice: () => _voicePrefs,
    shortcuts: widget.shortcuts,
  );

  /// What an assistant's hide or delete of [note] adds when its page goes
  /// off with it, said there and so not again by the safety net.
  String? _pageOffLine(Note note) {
    final pages = widget.account?.pages;
    if (pages?.pageOf(note.id) == null) return null;
    pages!.saidHere(note.id);
    return pagesOffLine(
      notes: 1,
      pages: 1,
      offline: widget.account?.sharing?.isOffline ?? false,
    );
  }

  /// Whether [note] is someone else's, shared with the person.
  bool _sharedWithMe(Note note) {
    if (!note.isShared) return false;
    final sharing = widget.account?.sharing;
    if (sharing == null) return true;
    final space = sharing.spaceOf(note);
    return space == null || space.ownerId != sharing.userId;
  }

  /// The same library for assistants connected to Kapy Notes, which also
  /// change shared notes the person may change, read files and pictures,
  /// and hide notes once Hidden Notes is set up here.
  late final McpLibrary _mcpLibrary = McpLibrary(
    notes: widget.notes,
    engine: () => _engines!.engine,
    markdown: () => widget.prefs.markdownEnabled,
    tags: widget.tags,
    folders: widget.folders,
    days: widget.days,
    media: AssistantMedia(blobs: widget.notes.blobs),
    settings: _settings,
    sharedWithMe: _sharedWithMe,
    canEditShared: (note) => widget.account?.sharing?.canEdit(note) ?? false,
    sharedBy: (note) {
      final space = widget.account?.sharing?.spaceOf(note);
      if (space == null) return null;
      return space.shortNameOf(space.ownerId);
    },
    canCreate: () => widget.account?.noteLimit?.canCreate ?? true,
    isLocked: (note) => widget.account?.noteLimit?.isLocked(note) ?? false,
    hiddenReady: () => _hiddenNotesGate.isConfigured(),
    displayTime: widget.prefs.displayTime,
    taskEntry: _taskEntryAt,
    saveTaskEntry: widget.tasks == null ? null : _saveTaskEntry,
    catchUpTasks: _catchUpTasks,
    pageOffLine: _pageOffLine,
    pageOffUnsaid: (note) => widget.account?.pages?.takeSaidHere(note.id),
  );

  TaskEntry? _taskEntryAt(Note note, TaskLine line) =>
      widget.tasks?.entryAt(note, line);
  void _saveTaskEntry(TaskEntry entry) => widget.tasks?.index.update(entry);
  Future<void> _catchUpTasks() async => widget.tasks?.reconcileNow();
  Future<void>? _hydration;
  Timer? _rateRefreshTimer;
  Timer? _updateCheckTimer;
  Timer? _transcriptionTimer;
  Timer? _tempSweepTimer;
  Timer? _trashCheckTimer;
  DateTime? _trashCheckedAt;
  bool _ready = false;

  /// The welcome note, on the launch that seeded it. Null every other time.
  String? _welcomeNoteId;

  /// Which widget, if any, this launch came through. Kept because the page
  /// below acts on it after its first frame — Dictate and Capture each have
  /// something to do in the note once the note is on screen.
  LaunchIntent _launchIntent = LaunchIntent.open;

  /// Whether a share started the app, which opens Kapy AI rather than a
  /// note: its first frame has no field to type in.
  final bool _launchedForShare = QuickCapture.startedForShare;

  /// Whether this launch arrived with the person already writing, which
  /// keeps the first-run steps for the next one.
  bool _launchedWriting = false;

  /// Whether the window has a blurred desktop behind the Flutter view. The
  /// transparency setting asks for one; this is whether it got it. Until it
  /// has, and wherever it cannot, the surfaces keep their opaque paint, since
  /// tints over an unblurred window show black through every gap.
  bool _glassBehindWindow = false;

  /// Whether macOS or Android asks for more contrast, where Flutter's own
  /// accessibility features cannot say.
  final SystemContrast _systemContrast = SystemContrast();

  /// Whether iOS asks for Reduce Transparency, which turns glass solid.
  final SystemTransparency _systemTransparency = SystemTransparency();

  /// Reads the clock on each whole minute while At night is on.
  Timer? _nightTimer;

  /// Whether the clock was last read inside the night.
  bool _atNight = false;
  late final HiddenNotesGate _hiddenNotesGate;

  @override
  void initState() {
    super.initState();
    _hiddenNotesGate = widget.hiddenNotesGate ?? DefaultHiddenNotesGate();
    WidgetsBinding.instance.addObserver(this);
    widget.prefs.transparencyListenable.addListener(_applyWindowMaterial);
    widget.prefs.transparencyAmountListenable.addListener(_applyWindowMaterial);
    _applyWindowMaterial();
    widget.prefs.nightThemeListenable.addListener(_followNight);
    _followNight();
    unawaited(_systemTransparency.start());
    unawaited(_systemContrast.start());
    RegionTime.current.addListener(_redrawTimes);
    unawaited(RegionTime.refresh());
    widget.reminders?.taps.addListener(_openReminderTap);
    // Quitting from the tray never passes through the platform's exit
    // request, so the flush that request would have triggered has to be
    // handed over explicitly. This state owns the store; nothing below it
    // does.
    widget.desktopIntegration?.onBeforeQuit = _finishRecordingThenFlush;
    widget.updates?.onBeforeQuitForUpdate = widget.desktopIntegration?.quit;
    // Hiding to the tray must not leave the microphone open: an app with no
    // window on screen that is still recording is the worst thing this feature
    // could do.
    widget.desktopIntegration?.onBeforeClose =
        _recording.finishRecordingAndFlush;
    // Where the window went, the first time × puts it away (KAP-1049).
    widget.desktopIntegration?.onFirstClosedToTray = () async {
      final (title, body) = closedToTrayWords;
      await widget.reminders?.host.show(
        id: closedToTrayNoteId,
        title: title,
        body: body,
        payload: '',
      );
    };
    _recording.onFlush = _flushAfterHydration;
    _voicePrefs = VoicePrefs(widget.store);
    widget.notes.cleanCopies.onSweep = _voicePrefs!.keepNoiseOff;
    final MeetingAudio? meetingAudio =
        widget.meetingAudio ??
        (AppPlatform.isDesktop && !AppPlatform.isFlutterTest
            ? (AppPlatform.isLinux
                  ? LinuxMeetingAudio(
                      microphoneAllowed: () async =>
                          !AppPlatform.isSnap ||
                          await AppPlatform.snapConnected('audio-record'),
                      sleep: LogindSleep(
                        hears: () async =>
                            !AppPlatform.isSnap ||
                            await AppPlatform.snapConnected(
                              'login-session-observe',
                            ),
                      ),
                    )
                  : PlatformMeetingAudio())
            : null);
    if (meetingAudio != null) {
      final prefs = _meetingPrefs = MeetingPrefs(widget.store);
      final audio = _meetingAudio = meetingAudio;
      unawaited(_startMeetings(prefs, audio));
    }
    // Only where the OS has its own engines. Nothing behind it is created
    // until live translation is turned on in Settings.
    if (PlatformLiveTranslation.isPossibleHere) {
      _recording.live ??= LiveTranslationLauncher(
        engine: PlatformLiveTranslation(),
        prefs: _voicePrefs!,
      );
    }
    if (NoiseRemover.isPossibleHere) {
      _noise = NoiseRemovals(
        models: LocalModelStore(catalogue: const [noiseRemovalModel]),
        prefs: _voicePrefs!,
        copies: widget.notes.cleanCopies,
        originals: _openRecording,
        switched: (hash) => unawaited(_player.reopen(hash)),
        background: AppPlatform.isMobile && !AppPlatform.isFlutterTest
            ? NoiseBackground(describe: _describeRecording)
            : null,
      );
    }
    // Each model is offered only where this build carries something that
    // reads it: Parakeet where the platform has no recogniser of its own,
    // Gemma everywhere but iOS. On Android neither runtime is in the app;
    // Play delivers them on the first download, through the pack.
    _localModels = LocalModelStore(
      catalogue: [
        if (SherpaTranscriber.isPossibleHere) ...localSpeechModels,
        if (GemmaSummarizer.isPossibleHere) ...localSummaryModels,
      ],
      runtime: PlayRuntimePack.isPossibleHere
          ? PlayRuntimePack()
          : const BundledRuntimePack(),
    );
    // Apple's model first because it is free and already on the machine;
    // the downloaded one answers for every device Apple does not cover.
    _gemma = GemmaSummarizer(models: _localModels!);
    final apple = AppleSummarizer();
    _deviceSummarizer = DeviceSummarizer([apple, _gemma!]);
    // Kapy AI answers with the same two models, through the same objects, so
    // the weights are in memory once whichever feature asked for them.
    KapyAiController? kapyAi;
    if (widget.kapyAi != null) {
      _kapyAi = widget.kapyAi;
    } else if (kapyAiAvailable) {
      _kapyAi = kapyAi = KapyAiController(
        store: widget.store,
        notes: widget.notes,
        device: PlatformDeviceModel(
          apple: apple,
          gemma: _gemma!,
          models: _localModels!,
        ),
        translator: _recording.live?.engine,
        billing: widget.account?.billing,
        chats: widget.chats,
        memories: widget.memories,
        token: () => widget.account?.token,
        transcriber: () => _deviceTranscriber,
        cloudAudio: _cloudAudio,
        library: _library,
        markdownNote: () => widget.prefs.markdownEnabled,
        calculator: () => _engines?.engine,
        deviceId: () => widget.account?.deviceId ?? '',
        talkLanguage: () => _voicePrefs?.language,
        firstWeekday: () => _weekStart,
      );
    }
    _kapyAi?.addListener(_offerDayCall);
    widget.account?.billing?.addListener(_offerDayCall);
    final ai = _kapyAi;
    final chats = widget.chats;
    final tags = widget.tags;
    final folders = widget.folders;
    if (ai != null && chats != null && tags != null && folders != null) {
      final days = widget.days;
      _recaps = RecapMaker(
        notes: widget.notes,
        chats: chats,
        ai: ai,
        tags: tags,
        local: widget.store,
        tasks: _recapTasks,
        folders: () => folders.tree,
        displayTime: widget.prefs.displayTime,
        timeZone: () => widget.prefs.timeZoneId ?? DateTime.now().timeZoneName,
        firstWeekday: () => _weekStart,
        ownDay: days == null ? null : (note) => days.dayOf(note.id),
      );
    }
    _summarizer = RoutingSummarizer(
      engineOf: () => _cloudAccess?.summaries.engine ?? SummaryEngine.cloud,
      cloud: CloudSummarizer(() => widget.account?.speech),
      device: _deviceSummarizer!,
    );
    // Apple's recogniser first, for the same reason and not the same one: it
    // is already on the machine, and unlike the summariser it does not need
    // Apple Intelligence, so it answers for far more devices than that one
    // does. Parakeet covers Windows, Android, and everything too old for it.
    _deviceTranscriber = DeviceTranscriber([
      AppleTranscriber(language: () => _voicePrefs?.language),
      SherpaTranscriber(
        models: _localModels!,
        language: () => _voicePrefs?.language,
      ),
    ]);
    final models = _localModels!;
    _meetingLanguage = MeetingLanguage(
      chosen: () => _voicePrefs?.language,
      transcriberIn: (language) => DeviceTranscriber([
        AppleTranscriber(language: () => language),
        SherpaTranscriber(models: models, language: () => language),
      ]),
      own: () => PlatformDispatcher.instance.locale.languageCode,
    );
    _cloudAccess = CloudAccess(
      prefs: _voicePrefs!,
      device: _deviceTranscriber!,
      billing: widget.account?.billing,
    );
    _transcriber = RoutingTranscriber(
      engineOf: () =>
          _cloudAccess?.transcription.engine ?? TranscriptEngine.cloud,
      cloud: _cloudTranscriber = CloudTranscriber(() => widget.account?.speech),
      device: _deviceTranscriber!,
    );
    _transcriptions = TranscriptionQueue(
      store: LocalStore(fileName: 'attachments-queue.json'),
      notes: widget.notes,
      blobs: widget.notes.blobs,
      prefs: _voicePrefs!,
      cloudAccess: _cloudAccess,
      api: () => widget.account?.speech,
      summarizer: () => _summarizer,
      transcriber: () => _transcriber,
      keepTranslation: kapyAi?.keepTranscriptTranslation,
      onSummarized: () => _storeRating?.summaryFinished(),
    );
    if (widget.notes.isLoaded) {
      _openOnLaunchTap(widget.launchTap);
      _activateLoadedApp(
        intent: _launchedForShare ? LaunchIntent.share : LaunchIntent.open,
      );
    } else {
      _hydration = _hydrateInBackground();
    }
  }

  /// Online speech to text for an audio file attached to a Kapy AI question,
  /// only while Settings has it on and the plan allows it, and the person
  /// hasn't turned down sending recordings: it counts toward that month's
  /// minutes as a voice note does. Null otherwise, which reads it here.
  Transcriber? _cloudAudio() {
    final access = _cloudAccess;
    final prefs = _voicePrefs;
    if (access == null || prefs == null) return null;
    if (access.transcription.engine != TranscriptEngine.cloud) return null;
    if (prefs.transcriptionDeclinedVersion == speechConsentVersion) return null;
    return _cloudTranscriber;
  }

  /// The tasks as Tasks reads them, for the recap of a period.
  TaskBoard _recapTasks() {
    final tasks = widget.tasks;
    return TaskBoard.read(
      entries: tasks?.index.entries ?? const [],
      notes: widget.notes.notes,
      docOf: (id) =>
          tasks != null && tasks.isLoaded ? tasks.docs.get(id)?.doc : null,
    );
  }

  /// The account's data was removed from this device: what the app holds
  /// for it in memory goes as well.
  Future<void> _forgetRemovedAccount() async {
    // The meetings folder is gone: a recording under way goes with it.
    await _meetingRecorder?.stopAndDelete();
    _meetingNotes?.forgetEverything();
    _kapyAi
      ?..newChat()
      ..forgetMediaWords();
    _mcp?.forgetAccount();
    _calendars.forgetAccounts();
    PaintingBinding.instance.imageCache
      ..clear()
      ..clearLiveImages();
  }

  Future<void> _hydrateInBackground() async {
    // Asked before storage is read and collected once it has been. The
    // platform knows the answer before Dart starts, so overlapping the two
    // costs the launch nothing — and the await below is the last one, which
    // keeps the draft handover under it synchronous. A tap that arrives
    // while the notes are still loading is kept until the page is up.
    QuickCapture.ensureListening();
    final launch = QuickCapture.launchIntent();
    // A reminder tapped with the app closed opens its note first. The
    // platform has said by the time the notes are read; it is not waited on
    // for long when it has not.
    final reminders = widget.reminders;
    final tapped = reminders == null ? null : launchTap(reminders, widget.days);
    await widget.notes.load();
    final tap = tapped == null ? null : await launchTapSoon(tapped);
    final intent = await launch;
    if (!mounted) return;
    _openOnLaunchTap(tap);

    widget.prefs.load();
    widget.shortcuts.load();
    _activateLoadedApp(capturedText: _launchController.text, intent: intent);
    setState(() {});

    // Once a launch, after the notes are on screen and never before them: the
    // sweep needs the complete set of live notes to be safe, and it is disk
    // work nobody is waiting on. Images are deleted by deleting the character
    // that holds them, which can happen through an edit, an undo, a sync or a
    // note being thrown away — so no edit path counts references, and this
    // answers the question in one place instead.
    unawaited(widget.notes.sweepBlobs());
  }

  /// The note the first page opens on, for a reminder tapped with the app
  /// closed: a note's own note, or the entry of the day the question asked
  /// about, made now when it has none, so the page never shows another note
  /// first. The question's tap stays waiting, for the page to put the cursor
  /// in it. Null opens the note the app would.
  String? _launchNoteId;

  void _openOnLaunchTap(ReminderTap? tap) {
    if (tap == null || tap != widget.reminders?.taps.pending) return;
    switch (tap.kind) {
      case ReminderKind.note:
        if (widget.notes.byId(tap.noteId) == null) return;
        widget.reminders?.taps.take();
        _launchNoteId = tap.noteId;
      case ReminderKind.checkIn:
        final checkIn = DayCheckIn(
          prefs: widget.prefs.checkIn,
          notes: widget.notes,
          days: widget.days,
        );
        final day = checkIn.askedDay(dayOfKey(tap.recordId));
        _launchNoteId =
            checkIn.entryOf(day)?.id ??
            (widget.account?.noteLimit?.canCreate ?? true
                ? checkIn.makeEntry(day).id
                : null);
      case ReminderKind.task || ReminderKind.meeting:
        return;
    }
  }

  /// Keeps whether the day's question offers a call (see [dayCallOffered])
  /// up to date, once what this device keeps has been read.
  void _offerDayCall() {
    if (!_ready) return;
    final ai = _kapyAi;
    widget.prefs.checkIn.callOffered = dayCallOffered(
      kapyAiOn: ai?.enabled ?? false,
      talkOffered: ai?.talkOffered ?? false,
      deviceTalks: platformTalks,
      talkTimeLeft: widget.account?.billing?.entitlements?.talkTime?.left,
    );
  }

  void _activateLoadedApp({
    String capturedText = '',
    LaunchIntent intent = LaunchIntent.open,
  }) {
    if (_ready) return;
    _voicePrefs?.load();
    // A new install opens on a note that teaches itself rather than on a blank
    // page. Seeded ahead of the capture below so that a launch which arrives
    // with text still puts that text on screen, with the welcome underneath it
    // in the list rather than in its way.
    _welcomeNoteId = Onboarding(widget.store).seedWelcomeNote(widget.notes)?.id;
    _launchIntent = intent;
    _launchedWriting =
        capturedText.isNotEmpty ||
        (intent != LaunchIntent.open && intent != LaunchIntent.share);
    final openingId = widget.prefs.resolveOpeningNoteId(
      widget.notes.notes.map((note) => note.id),
    );
    final openingNote = widget.notes.byId(openingId);
    if (capturedText.isNotEmpty || intent.continuesLastNote) {
      // The text snapshot and tree switch are synchronous. No platform text
      // event can land between capturing the draft and mounting its note.
      //
      // Which note that is depends on how the app was opened: every widget
      // action carries on the last one, and everything else starts a new one
      // exactly as it always has.
      final welcomeOnly = Onboarding.holdsOnlyWelcome(widget.notes);
      final filed = QuickCapture.file(
        widget.notes,
        capturedText,
        intent,
        target: openingNote,
      );
      if (welcomeOnly) widget.prefs.lastOpenedNoteId = filed.id;
    } else if (_welcomeNoteId == null &&
        AppPlatform.isMobile &&
        widget.notes.isEmpty &&
        !intent.skipsBlankNote) {
      // HomePage can create this after its first frame, but doing it before the
      // handoff avoids flashing an empty state and reconnecting the keyboard.
      widget.notes.create(body: Note.blankBody, authored: false);
    }
    widget.rates.loadCache();
    _engines = EngineProvider(widget.rates, widget.prefs, widget.notes.now);
    // Every platform, for assistants on the web: a phone answers them while
    // Kapy Notes is on screen, and makes the changes that waited for it.
    if (!AppPlatform.isFlutterTest) {
      final mcp = _mcp = McpService(
        store: widget.store,
        secrets: defaultSecureStore(),
        library: _mcpLibrary,
        web: () => widget.account?.mcpWeb,
        caughtUpAt: () => switch (widget.account?.sync) {
          final sync? when sync.status == SyncStatus.idle => sync.lastSyncedAt,
          _ => null,
        },
      );
      widget.account?.addListener(mcp.accountChanged);
    }
    widget.account
      ?..onRemovingData = (() => _kapyAi?.hangUp())
      ..onDataRemoved = _forgetRemovedAccount;
    _ready = true;
    _offerDayCall();
    _noise?.resumePending();
    // Behind the editor's first two frames, never in front of them: the
    // editor asks for focus after its first, so the second is the one with
    // the caret in it and the keyboard on its way, which is all a tap on a
    // widget is waiting for. The update cache is a map read plus a platform
    // call for the installed version; restoring the account reads the
    // platform keystore and asks the server who we are; the task index reads
    // every task document and reconciles every note with a checklist.
    // Nothing on screen at that moment needs any of it, and every platform
    // message and every slice of work before those frames is one they wait
    // behind.
    final binding = WidgetsBinding.instance;
    binding.addPostFrameCallback((_) {
      if (!mounted) return;
      binding.addPostFrameCallback((_) {
        if (!mounted) return;
        widget.updates?.loadCache();
        final account = widget.account;
        account?.planTerms?.loadCache();
        // Before any keystore read: one question, then the session and the
        // assistant connections. A missing keyring is known by then, so those
        // reads do not each log the same failure.
        unawaited(() async {
          await KeyringStatus.probe();
          if (!mounted) return;
          unawaited(_mcp?.load());
          unawaited(account?.restore());
        }());
        unawaited(widget.tasks?.load());
        // A recording the last run was ended in the middle of, by a swipe
        // from the app switcher or by the system, goes into its note now.
        if (!AppPlatform.isFlutterTest) {
          unawaited(_recording.recoverInterrupted());
        }
        _scheduleBackgroundFetches();
        _openReminderTap();
        _countUsage();
        if (_storeRating case final rating?) {
          rating.foreground();
          _countWritingDays();
          widget.notes.addListener(_countWritingDays);
        }
      });
      binding.ensureVisualUpdate();
    });
  }

  /// Opens a tapped reminder in a desktop's window: its note, or Tasks with
  /// the task's Details. The window's actions are the home page's, set a
  /// frame after it mounts, so a tap that came first waits a few frames for
  /// them. The note of a tap that started the app is its first page's (see
  /// [_openOnLaunchTap]); a phone's page opens the rest itself.
  void _openReminderTap([int frames = 0]) {
    final integration = widget.desktopIntegration;
    final taps = widget.reminders?.taps;
    if (!mounted || !_ready || integration == null || taps == null) return;
    if (taps.pending == null) return;
    if (integration.window == null) {
      if (frames >= 30) return;
      final binding = WidgetsBinding.instance;
      binding.addPostFrameCallback((_) => _openReminderTap(frames + 1));
      binding.ensureVisualUpdate();
      return;
    }
    final tap = taps.take()!;
    unawaited(
      integration.openInWindow((window) {
        switch (tap.kind) {
          case ReminderKind.note:
            window.openNote(tap.noteId);
          case ReminderKind.task:
            window.openTask(tap.recordId);
          case ReminderKind.meeting:
            window.openMeeting(tap.recordId);
          case ReminderKind.checkIn:
            window.openDayEntry(dayOfKey(tap.recordId));
        }
      }),
    );
  }

  /// The day's usage count goes when the app is in front, never when it was
  /// started behind other windows or at login, and never before the store
  /// has loaded.
  void _countUsage() {
    if (!_ready) return;
    final state = WidgetsBinding.instance.lifecycleState;
    if (state != null && state != AppLifecycleState.resumed) return;
    unawaited(widget.usage?.cameForward() ?? Future<void>.value());
  }

  void _scheduleBackgroundFetches() {
    if (!_ready || AppPlatform.isFlutterTest) return;
    _rateRefreshTimer?.cancel();
    _rateRefreshTimer = Timer(
      _rateRefreshDelay,
      () => unawaited(widget.rates.refreshIfStale()),
    );

    // Behind the rate refresh, and only ever after the first frame. Starts
    // with a `File.exists` on the queue file and does nothing more on a device
    // that has never recorded.
    _transcriptionTimer?.cancel();
    _transcriptionTimer = Timer(_transcriptionDrainDelay, () async {
      final queue = _transcriptions;
      if (queue == null) return;
      await queue.open();
      unawaited(queue.drain());
    });

    // Stray recordings no marker claims: unrecoverable, and nothing else will
    // ever clean them up. A walk of the whole temp directory, so it waits its
    // turn behind the frames that matter.
    _tempSweepTimer?.cancel();
    _tempSweepTimer = Timer(_tempSweepDelay, () {
      unawaited(VoiceRecordingController.sweepTempFiles());
      unawaited(DictationController.sweep());
    });

    // A phone wakes no timers while it is away, so a resume a day or more
    // after the last check of Recently deleted is the time for the next.
    final checked = _trashCheckedAt;
    if (checked == null ||
        DateTime.now().difference(checked) >= const Duration(days: 1)) {
      _trashCheckTimer?.cancel();
      _trashCheckTimer = Timer(
        _trashCheckDelay,
        () => unawaited(_emptyExpiredTrash()),
      );
    }

    final updates = widget.updates;
    final storeUpdates = _storeUpdates;
    if (updates == null && storeUpdates == null) return;
    _updateCheckTimer?.cancel();
    // Each rate-limited to once a day inside, so firing this on every resume
    // costs nothing but keeps a long-lived window, or a phone's Home, current.
    _updateCheckTimer = Timer(_updateCheckDelay, () {
      unawaited(updates?.checkIfDue());
      unawaited(storeUpdates?.check());
    });
  }

  /// Deletes for good the notes whose time in Recently deleted is up, and
  /// checks again a day later. A synced device first waits for a sync pass
  /// to finish, so a note put back on another device is never deleted from
  /// this one's older copy; when the pass does not finish, the notes wait
  /// for the next check.
  Future<void> _emptyExpiredTrash() async {
    _trashCheckedAt = DateTime.now();
    _trashCheckTimer?.cancel();
    _trashCheckTimer = Timer(
      const Duration(days: 1),
      () => unawaited(_emptyExpiredTrash()),
    );
    final sync = widget.account?.sync;
    if (sync != null) {
      final asked = DateTime.now();
      await sync.syncNow();
      final synced = sync.lastSyncedAt;
      if (synced == null || synced.isBefore(asked)) return;
    }
    if (!mounted || widget.notes.emptyExpiredTrash() == 0) return;
    unawaited(widget.notes.sweepBlobs());
  }

  /// Ends any recording, then flushes. The order matters: the recording has
  /// to become a ref in a note *before* the note is written to disk.
  /// Watches for calls. Where the live control can be shown, asks about
  /// them and records as Settings › Meetings says; elsewhere a call only
  /// adds its app there. Watching asks for no permission.
  Future<void> _startMeetings(MeetingPrefs prefs, MeetingAudio audio) async {
    if (audio is LinuxMeetingAudio) {
      final notices = await audio.noticesCalls();
      if (!mounted) return;
      prefs.noticesCalls = notices;
    }
    final surface = await meetingSurface(
      panel: MeetingControlPanel.supported,
      notifications: _linuxNotifications(),
    );
    if (!mounted) return;
    prefs.controlIsNotification = surface == MeetingSurface.notification;
    if (surface == MeetingSurface.none) {
      if (!mounted) return;
      final sense = _meetingSense = CallSense();
      _meetingCalls = audio.calls.listen(sense.add);
      sense.calls.listen((change) {
        if (change is CallStarted) {
          prefs.sawApp(change.app.bundleId, change.app.name, DateTime.now());
        }
      });
      return;
    }
    if (!mounted) return;
    final rule = meetingRule(
      prefs,
      readMeetings: _calendars.readMeetings,
      calendarConnected: _calendars.anyConnected,
    );
    final notifications = _linuxNotifications();
    final recorder = _meetingRecorder = MeetingRecorder(
      audio: audio,
      folders: _meetingsFolder,
      // Where a notification is the control, a call is let be while the
      // desktop has this app's notifications switched off: nothing would
      // show a question, or a recording that started by itself.
      rule: surface == MeetingSurface.notification && notifications != null
          ? (call) async =>
                await notifications.allowed() ? rule(call) : MeetingStart.never
          : rule,
      stopWithCall: () => prefs.stopWhenCallEnds,
      callOnCalendar: () async {
        final now = DateTime.now();
        final events = await _calendars.readMeetings(
          now.subtract(const Duration(hours: 12)),
          now.add(meetingEarly),
        );
        return meetingOn(events, now)?.videoLink != null;
      },
    );
    final control = _meetingControl = MeetingControl(
      recorder: recorder,
      prefs: prefs,
      copy: (text) => Clipboard.setData(ClipboardData(text: text)),
      microphoneSettings: microphoneSettingsUrl() != null,
      microphoneRefused: switch (audio) {
        PlatformMeetingAudio() => audio.microphoneRefused,
        _ => null,
      },
      languageGap: () async => await _meetingLanguage?.gap(),
      writesNothing: () async =>
          await _meetingLanguage?.writesNothing() ?? false,
      meetingNow: () async {
        final now = DateTime.now();
        return meetingOn(
          await _calendars.readMeetings(
            now.subtract(const Duration(hours: 12)),
            now.add(meetingEarly),
          ),
          now,
        );
      },
    );
    control.hasRoom = recorder.hasRoom = _meetingHasRoom;
    setState(() {
      if (surface == MeetingSurface.panel) {
        _meetingPanel = MeetingControlPanel(control: control, prefs: prefs);
      } else {
        _meetingNotification = MeetingNotification(
          control: control,
          notifications: _linuxNotifications()!,
          openNote: _openMeetingNote,
          shareNote: _shareMeetingNote,
          activate: (token) => const MethodChannel(
            'kapynotes/meeting_control',
          ).invokeMethod<void>('activationToken', token),
        );
      }
    });
    _meetingDevice = await thisDeviceName() ?? '';
    if (!mounted) return;
    final writer = _meetingNotes = MeetingNotes(
      store: LocalStore(fileName: 'meeting-notes.json'),
      notes: widget.notes,
      transcriber: () => _deviceTranscriber,
      ai: _meetingAi,
      device: () => _meetingDevice,
      folders: _meetingsFolder,
      language: _meetingLanguage,
      keepSound: () => prefs.keepSound,
    );
    control.addListener(
      () => _recordedMeeting = switch (control.face) {
        ControlStarted(:final meeting?) ||
        ControlLive(:final meeting?) => meeting,
        _ => _recordedMeeting,
      },
    );
    writer
      ..placer = _placeMeeting
      ..onNews = _onMeetingNews;
    widget.notes.sweepMeetings = writer.sweep;
    widget.desktopIntegration?.summonInstead = _openReadyMeeting;
    widget.desktopIntegration?.showRecording(
      recorder,
      record: () => unawaited(recordMeetingByHand(control)),
      offTheRecord: () => unawaited(offTheRecordByHand(control)),
      stop: () => unawaited(control.stop()),
    );
    recorder.addListener(() => _onMeetingRecorder(recorder, writer));
    _localModels?.addListener(() => unawaited(writer.drain()));
    _voicePrefs?.addListener(() {
      unawaited(writer.drain());
      control.recheckLanguage();
    });
    // A note waiting to be written down says until when its sound is kept,
    // and a shorter keep takes the sound it no longer keeps at once.
    var keep = prefs.keepSound;
    prefs.addListener(() {
      if (prefs.keepSound == keep) return;
      keep = prefs.keepSound;
      unawaited(_sweepMeetingSound().then((_) => writer.drain()));
    });
    _followMeetingLimit();
    widget.account?.addListener(_followMeetingLimit);
    setState(() {});
    await recorder.init();
    if (!mounted) return;
    for (final tracks in await recorder.recover()) {
      unawaited(
        writer.add(
          tracks,
          _meetingAbout(tracks.startedAt, null),
          announce: false,
        ),
      );
    }
    if (!mounted) return;
    // What a note says is still being written is picked up once the notes
    // are read.
    unawaited(Future(() => _hydration).then((_) => writer.placerReady()));
    await _sweepMeetingSound();
    // A computer left running for days still lets the sound go on its day.
    _soundSweep?.cancel();
    _soundSweep = Timer.periodic(
      const Duration(hours: 1),
      (_) => unawaited(_sweepMeetingSound()),
    );
    // The launch's sweep may have run before there was a writer to ask.
    final hydration = _hydration;
    if (hydration != null) await hydration;
    if (!mounted) return;
    // A recording a crash left with no note, as the app went in the moment
    // after it ended, gets its note now rather than being swept: its
    // meeting's, when one was on the calendar as it started.
    unawaited(
      writer.placeUnplaced(
        about: _meetingAbout,
        meetingAt: (startedAt) async => meetingOn(
          await _calendars.readMeetings(
            startedAt.subtract(const Duration(hours: 12)),
            startedAt.add(meetingEarly),
          ),
          startedAt,
        ),
      ),
    );
    await widget.notes.sweepMeetingFolders();
  }

  /// GNOME on Wayland's stand-in for the control's window, reached once.
  DesktopNotifications? _linuxNotifications() {
    if (!AppPlatform.isLinux) return null;
    try {
      return _notifications ??= DbusNotifications();
    } catch (_) {
      return null;
    }
  }

  DesktopNotifications? _notifications;

  /// A recording that was kept goes to its meeting's note; one split goes
  /// on being the same meeting's.
  void _onMeetingRecorder(MeetingRecorder recorder, MeetingNotes writer) {
    final state = recorder.value;
    if (state is! Ended) return;
    final event = _recordedMeeting;
    if (state.reason != EndReason.split) _recordedMeeting = null;
    final tracks = state.tracks;
    if (tracks == null) return;
    unawaited(
      writer.add(tracks, _meetingAbout(tracks.startedAt, event), event: event),
    );
  }

  /// Puts a kept meeting recording into its note: [event]'s, made now on
  /// its day and linked to it when it has none, or for a call no meeting
  /// was on, a note of its own. Here rather than in the window, so the note
  /// is made the moment the recording ends whatever the window is doing; a
  /// note open in the window's editor takes it there. Opens nothing: the
  /// person may be in another note, and the meeting's note says what it
  /// holds once they look.
  Future<String?> _placeMeeting(
    NoteMeetingRef ref,
    MeetingAbout about,
    CalendarEvent? event,
  ) async {
    final notes = widget.notes;
    final days = widget.days;
    var noteId = event == null ? null : _meetingNoteOf(event);
    final note = noteId == null ? null : notes.byId(noteId);
    if (note == null || !_canWriteMeetingInto(note) || note.isDrawing) {
      // Kept, and placed once there's room: [_meetingRoomChanged].
      if (!(_meetingLimit?.canCreate ?? true)) return null;
      final made = notes.create(
        body: event == null
            ? '${about.title}\n'
            : meetingNoteBody(
                event,
                details: _calendars.prefs.meetingDetails,
                region:
                    CalendarRegion.debugOverride ??
                    CalendarRegion(
                      firstWeekday: _weekStart,
                      use24Hour: RegionTime.clock24,
                    ),
              ),
        authored: false,
      );
      noteId = made.id;
      if (event != null) {
        days?.setDay(made.id, meetingDay(event));
        if (meetingCopyOf(event) case final link?) {
          days?.setMeeting(made.id, link);
        }
      }
    }
    if (_meetingNotes?.intoEditor?.call(noteId!, ref) ?? false) return noteId;
    final current = notes.byId(noteId!);
    if (current == null) return null;
    final placed = placeMeetingInBody(
      body: current.body,
      existing: current.attachments,
      ref: ref,
      formats: current.formats,
    );
    notes.updateDocument(
      noteId,
      placed.body,
      placed.formats,
      placed.attachments,
    );
    return noteId;
  }

  /// What the live control says as a recording that just ended is
  /// written up: nothing about a note the person has in front of them, or
  /// keeps in Hidden Notes.
  void _onMeetingNews(MeetingNoteNews news) {
    final control = _meetingControl;
    if (control == null) return;
    final note = widget.notes.byId(news.noteId);
    final quiet =
        note == null ||
        note.isHidden ||
        (_meetingNotes?.inFront?.call(news.noteId) ?? false);
    switch (news) {
      case MeetingNoteWriting(:final about, :final left, :final notes):
        if (!quiet) control.writing(about.title, left, notes: notes);
      case MeetingNoteSettled(:final noteId, :final about, :final ref):
        control.ready(
          quiet
              ? null
              : NotesReady(
                  noteId: noteId,
                  title: about.title,
                  length: Duration(milliseconds: meetingSoundMs(ref)),
                  todos: ref.outline?.todos.length ?? 0,
                  holds: ref.outline != null
                      ? NotesHold.notes
                      : ref.transcript != null
                      ? NotesHold.words
                      : NotesHold.recording,
                ),
        );
    }
  }

  /// Brings the window forward with [noteId] in it, from the menu bar icon
  /// alone too, there to be read.
  void _openMeetingNote(String noteId) {
    final integration = widget.desktopIntegration;
    if (integration == null) return;
    unawaited(integration.openInWindow((_) => _meetingNotesToRead.add(noteId)));
  }

  /// Brings the window forward with [noteId] in it and its Share open:
  /// Notes are ready's Share.
  void _shareMeetingNote(String noteId) {
    final integration = widget.desktopIntegration;
    if (integration == null) return;
    unawaited(
      integration.openInWindow((_) => _meetingNotesToShare.add(noteId)),
    );
  }

  /// The summon shortcut while Notes are ready shows: its Open, so it can
  /// be reached without a mouse.
  bool _openReadyMeeting() {
    final control = _meetingControl;
    if (control?.face case ControlReady(:final notes)) {
      control!.closeReady();
      _openMeetingNote(notes.noteId);
      return true;
    }
    return false;
  }

  /// [event]'s note, while the notes have days to find it by.
  String? _meetingNoteOf(CalendarEvent event) => switch (widget.days) {
    final days? => meetingNoteOf(event, days, widget.notes.byId),
    null => null,
  };

  /// Whether a recording may go into [note]: one this account can change,
  /// not deleted, and not locked by the free note limit.
  bool _canWriteMeetingInto(Note note) =>
      (!note.isShared || (widget.account?.sharing?.canEdit(note) ?? false)) &&
      !note.isTrashed &&
      !(_meetingLimit?.isLocked(note) ?? false);

  /// Whether what would be recorded now can have a note: a new one, or the
  /// note of the meeting on now.
  Future<bool> _meetingHasRoom() async {
    if (_meetingLimit?.canCreate ?? true) return true;
    final event = await _meetingControl?.meetingNow?.call();
    return event != null && _meetingNoteOf(event) != null;
  }

  /// The free note limit a recording's note waits on, followed across
  /// sign-ins.
  NoteLimit? _meetingLimit;

  void _followMeetingLimit() {
    final limit = widget.account?.noteLimit;
    if (identical(limit, _meetingLimit)) return;
    _meetingLimit?.removeListener(_meetingRoomChanged);
    _meetingLimit = limit?..addListener(_meetingRoomChanged);
    _meetingRoomChanged();
  }

  /// Room for a note again, or Pro: a recording that waited gets its note.
  void _meetingRoomChanged() {
    if (_meetingLimit?.canCreate ?? true) {
      unawaited(_meetingNotes?.placerReady());
    }
  }

  /// What a recording is of: [event], or a meeting at [startedAt].
  MeetingAbout _meetingAbout(DateTime startedAt, CalendarEvent? event) {
    final title = event?.title.trim() ?? '';
    return MeetingAbout(
      title: title.isNotEmpty
          ? title
          : 'Meeting at ${clockTime(widget.prefs.displayTime(startedAt))}',
      startedAt: startedAt,
      people: [
        for (final person in event?.attendees ?? const <CalendarPerson>[])
          if (!person.self && (person.name?.trim() ?? '').isNotEmpty)
            person.name!.trim(),
      ],
    );
  }

  /// The Kapy AI a meeting's summary is written with: the one the person
  /// uses, while it can answer.
  Future<({AnswerEngine engine, KapyModel model})?> _meetingAi() async {
    final ai = _kapyAi;
    if (ai == null) return null;
    await ai.ready();
    final model = ai.defaultModel;
    if (ai.recapHold(model) != null) return null;
    final engine = ai.recapEngine(model);
    return engine == null ? null : (engine: engine, model: model);
  }

  /// Deletes the sound Settings › Meetings › Keep the sound no longer keeps,
  /// and lets a note that waited for it say so.
  Future<void> _sweepMeetingSound() async {
    final prefs = _meetingPrefs;
    if (prefs == null) return;
    try {
      final swept = await MeetingFolder.sweepSound(
        await _meetingsFolder(),
        prefs.keepSound,
        now: DateTime.now(),
      );
      if (swept > 0 && mounted) unawaited(_meetingNotes?.drain());
    } catch (error) {
      debugPrint('KapyNotes: meeting sound not swept: ${error.runtimeType}');
    }
  }

  static Future<Directory> _meetingsFolder() async =>
      Directory('${(await getApplicationSupportDirectory()).path}/meetings');

  void _editMeetingLine() {
    final integration = widget.desktopIntegration;
    if (integration == null) return _meetingLineEdits.add(null);
    unawaited(integration.openInWindow((_) => _meetingLineEdits.add(null)));
  }

  static void _openMicrophoneSettings() {
    final settings = microphoneSettingsUrl();
    if (settings == null) return;
    unawaited(launchUrl(settings, mode: LaunchMode.externalApplication));
  }

  void _openSpeechLanguage() {
    final integration = widget.desktopIntegration;
    if (integration == null) return;
    unawaited(
      integration.openInWindow((window) => window.openSpeechLanguage()),
    );
  }

  void _openMeetingNotes(CalendarEvent meeting) {
    final id = meetingReminderId(meeting);
    final integration = widget.desktopIntegration;
    if (id == null || integration == null) return;
    unawaited(integration.openInWindow((window) => window.openMeeting(id)));
  }

  Future<void> _finishRecordingThenFlush() async {
    await _meetingRecorder?.stop();
    await _meetingNotes?.flush();
    await _recording.finishRecordingAndFlush();
    await _flushAfterHydration();
  }

  Future<void> _flushAfterHydration() async {
    final hydration = _hydration;
    if (hydration != null) await hydration;
    await widget.store.flush();
    // The merge state beside the notes. Left on its timer, a quit straight
    // after typing kept the note's words on disk and not the document's, and
    // the next launch numbered its edits with numbers the server already had.
    await widget.account?.sync?.flush();
    // The cursors go into the store only once their records are written,
    // which that flush has just done, so the store is written again.
    await widget.store.flush();
  }

  /// Tells the window which material to put behind the Flutter view, and
  /// records whether it did. The request and its answer straddle a platform
  /// call, so a toggle that flips twice in flight settles on the last answer
  /// that still matches the setting.
  Future<void> _applyWindowMaterial() async {
    final wanted = widget.prefs.transparencyEnabled;
    final amount = widget.prefs.transparencyAmount;
    // Asked either way: taking the glass away is as much a request as putting
    // it there, and a window left blurred under opaque paint wastes the
    // compositor's time for nothing anyone can see.
    final on = await WindowMaterial.setGlass(wanted, amount: amount) && wanted;
    if (!mounted || wanted != widget.prefs.transparencyEnabled) return;
    if (on != _glassBehindWindow) setState(() => _glassBehindWindow = on);
  }

  /// Reads the clock on every whole minute while At night is on, and
  /// rebuilds the window when the night begins or ends. One long timer would
  /// run late after a sleep, a clock or time zone change, or a spring-forward
  /// night, and Flutter reports none of those on the desktop.
  void _followNight() {
    _nightTimer?.cancel();
    final night = widget.prefs.nightTheme;
    final now = widget.notes.now();
    final atNight = night.activeAt(now);
    if (atNight != _atNight) setState(() => _atNight = atNight);
    if (!night.enabled) return;
    _nightTimer = Timer(
      const Duration(minutes: 1) -
          Duration(
            seconds: now.second,
            milliseconds: now.millisecond,
            microseconds: now.microsecond,
          ),
      _followNight,
    );
  }

  @override
  void didChangeAccessibilityFeatures() => setState(() {});

  /// Whether the system asks for more contrast: Flutter's own report, or the
  /// platform's where Flutter has none.
  bool get _systemAsksForContrast =>
      _systemContrast.value ||
      WidgetsBinding
          .instance
          .platformDispatcher
          .accessibilityFeatures
          .highContrast;

  /// The themes a window wears now. Increase contrast follows the system
  /// until the switch in Settings says otherwise. Its mode is the one text
  /// weighs itself for, at the density of the screen at [ratio]: see
  /// [AppWeight.drawn].
  WindowLook _look({bool transparency = false, double? ratio}) {
    final prefs = widget.prefs;
    final look = KapyTheme.window(
      mode: prefs.appearance,
      theme: prefs.theme,
      night: prefs.nightTheme,
      wallClock: widget.notes.now(),
      increaseContrast: prefs.increaseContrast ?? _systemAsksForContrast,
      transparency: transparency && prefs.transparencyEnabled,
      amount: prefs.transparencyAmount,
      ratio: ratio,
    );
    AppWeight.mode = look.mode;
    return look;
  }

  /// The pixel density text was last weighed for. A window moved between a
  /// Retina screen and a standard one rebuilds, so [AppWeight.drawn] weighs
  /// its text again.
  double? _pixelRatio =
      WidgetsBinding.instance.platformDispatcher.implicitView?.devicePixelRatio;

  @override
  void didChangeMetrics() {
    final ratio = WidgetsBinding
        .instance
        .platformDispatcher
        .implicitView
        ?.devicePixelRatio;
    if (ratio != _pixelRatio) setState(() => _pixelRatio = ratio);
  }

  @override
  void dispose() {
    _soundSweep?.cancel();
    AppWeight.mode = ThemeMode.system;
    WidgetsBinding.instance.removeObserver(this);
    RegionTime.current.removeListener(_redrawTimes);
    widget.reminders?.taps.removeListener(_openReminderTap);
    _kapyAi?.removeListener(_offerDayCall);
    _callNavigation.dispose();
    widget.account?.billing?.removeListener(_offerDayCall);
    widget.prefs.transparencyListenable.removeListener(_applyWindowMaterial);
    widget.prefs.transparencyAmountListenable.removeListener(
      _applyWindowMaterial,
    );
    widget.prefs.nightThemeListenable.removeListener(_followNight);
    _nightTimer?.cancel();
    _systemContrast.dispose();
    _systemTransparency.dispose();
    widget.updates?.onBeforeQuitForUpdate = null;
    _rateRefreshTimer?.cancel();
    _updateCheckTimer?.cancel();
    _transcriptionTimer?.cancel();
    _tempSweepTimer?.cancel();
    _trashCheckTimer?.cancel();
    _transcriptions?.dispose();
    _cloudAccess?.dispose();
    widget.notes.cleanCopies.onSweep = null;
    _voicePrefs?.dispose();
    unawaited(_meetingCalls?.cancel());
    widget.account?.removeListener(_followMeetingLimit);
    if (widget.desktopIntegration?.summonInstead == _openReadyMeeting) {
      widget.desktopIntegration?.summonInstead = null;
    }
    _meetingLimit?.removeListener(_meetingRoomChanged);
    _meetingSense?.dispose();
    _meetingPanel?.dispose();
    _meetingNotification?.dispose();
    if (_meetingNotes != null) widget.notes.sweepMeetings = null;
    _meetingNotes?.dispose();
    _meetingControl?.dispose();
    _meetingRecorder?.dispose();
    unawaited(_meetingLineEdits.close());
    unawaited(_meetingNotesToRead.close());
    unawaited(_meetingNotesToShare.close());
    _meetingPrefs?.dispose();
    // Not the injected one: whoever passed it in owns it.
    _recaps?.dispose();
    if (widget.kapyAi == null) _kapyAi?.dispose();
    if (widget.storeUpdates == null) _storeUpdates?.dispose();
    if (widget.calendars == null) _calendars.dispose();
    widget.notes.removeListener(_countWritingDays);
    _storeRating?.dispose();
    _localModels?.dispose();
    _noise?.dispose();
    if (_mcp case final mcp?) {
      widget.account?.removeListener(mcp.accountChanged);
      mcp.dispose();
    }
    unawaited(_gemma?.unload() ?? Future<void>.value());
    _launchController.dispose();
    // Not the injected one: whoever passed it in owns it.
    if (widget.recording == null) _recording.dispose();
    if (widget.player == null) _player.dispose();
    _engines?.dispose();
    widget.rates.dispose();
    widget.updates?.dispose();
    widget.desktopIntegration?.dispose();
    _panelTasks?.dispose();
    super.dispose();
  }

  @override
  void didChangeLocales(List<Locale>? locales) {
    unawaited(RegionTime.refresh());
  }

  /// Times and weeks are written by plain functions that read [RegionTime],
  /// not by widgets that listen to it, so a change of clock or week start
  /// rebuilds everything once. It happens only when a system setting changed
  /// while the app was away.
  void _redrawTimes() {
    if (!mounted) return;
    void rebuild(Element element) {
      element.markNeedsBuild();
      element.visitChildren(rebuild);
    }

    (context as Element).visitChildren(rebuild);
    setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final sync = widget.account?.sync;
    // Writes are coalesced while the app is in use; losing focus or being
    // backgrounded is the moment to make sure everything is on disk.
    if (state == AppLifecycleState.resumed) {
      _mcp?.markActive();
      if (AppPlatform.isMobile) _mcp?.setForeground(true);
      _scheduleBackgroundFetches();
      // The week start or the clock may have been changed in the system's
      // settings while the app was away.
      unawaited(RegionTime.refresh());
      _countUsage();
      if (_ready) _storeRating?.foreground();
      // A suspended phone fires no timers, so the night may have begun or
      // ended while nothing was running to notice.
      _followNight();
      sync?.resume();
      // Coming back is the likeliest moment for another device to have moved
      // on without us.
      unawaited(sync?.syncNow() ?? Future<void>.value());
      // And for the zone, the clock or Android's alarm access to have
      // changed while the system held the reminders.
      unawaited(widget.reminders?.refresh() ?? Future<void>.value());
      // And for a trial to have ended while nothing here was running to
      // notice: a suspended phone does not fire timers.
      unawaited(
        widget.account?.billing?.refreshIfStale() ?? Future<void>.value(),
      );
    } else {
      // Leaving the foreground or closing gives up Undo on a delete or a
      // removal still held for it: it goes now, while the app can still save
      // and send it.
      if (state == AppLifecycleState.hidden ||
          state == AppLifecycleState.paused ||
          state == AppLifecycleState.detached) {
        Toast.giveUpUndo();
        _storeRating?.background();
        unawaited(
          widget.account?.sharing?.sendHeldRemovalsQuietly() ??
              Future<void>.value(),
        );
      }
      // Deliberately not on `inactive` or `hidden`. On desktop those mean a
      // window that lost focus or was minimised, and an open window quietly
      // going stale is the whole reason the socket stays open. Only a
      // real backgrounding is worth closing a socket for — and there the OS
      // is about to close it anyway.
      if (state == AppLifecycleState.paused ||
          state == AppLifecycleState.detached) {
        sync?.pause();
        if (AppPlatform.isMobile) _mcp?.setForeground(false);
        // A backgrounded app holding a billion parameters resident is the
        // first thing a phone kills. Give them back; the next summary reloads
        // in a couple of seconds.
        unawaited(_gemma?.unload() ?? Future<void>.value());
        // A phone carries a recording on in the background, under its
        // notification or Live Activity, and only the app going away ends
        // it there.
        if (AppPlatform.isMobile && state == AppLifecycleState.detached) {
          unawaited(_finishRecordingThenFlush());
          return;
        }
      }
      unawaited(_flushAfterHydration());
    }
  }

  @override
  Future<AppExitResponse> didRequestAppExit() async {
    // Where a Mac's Quit, the Dock's, logging out and an update's restart
    // arrive: a second copy opened from now on waits for this one to go.
    unawaited(OneCopy.quitting());
    await _finishRecordingThenFlush();
    return AppExitResponse.exit;
  }

  @override
  Widget build(BuildContext context) {
    if (!_ready) {
      return InstantCaptureApp(
        controller: _launchController,
        typing: !_launchedForShare,
      );
    }

    final integration = widget.desktopIntegration;
    final panelTasks = _panelTasks;
    final looks = [
      widget.prefs.appearanceListenable,
      widget.prefs.themeListenable,
      widget.prefs.nightThemeListenable,
      widget.prefs.increaseContrastListenable,
      _systemContrast,
    ];
    final app = ListenableBuilder(
      listenable: Listenable.merge([
        ...looks,
        widget.prefs.transparencyListenable,
        widget.prefs.transparencyAmountListenable,
        widget.prefs.appTextSizeListenable,
        widget.prefs.zoomListenable,
      ]),
      builder: (context, _) {
        final look = _look(transparency: true);
        return MaterialApp(
          title: AppWordmark.name,
          debugShowCheckedModeBanner: false,
          navigatorKey: _navigator,
          navigatorObservers: [
            _popupKeyboardObserver,
            if (AppPlatform.isMobile) _callNavigation,
          ],
          actions: _appActions,
          theme: look.light,
          darkTheme: look.dark,
          themeMode: look.mode,
          // The glass palette only applies once the window has a blurred
          // desktop behind it, and not while an accessibility mode asks for
          // solid surfaces. High Contrast is an explicit request for stronger
          // separation: keep the saved choice, but put the opaque paint back
          // for as long as the mode is on. macOS' own Reduce Transparency
          // already flattens the material behind the window; this covers the
          // Flutter side of it. Either way it costs a single palette copy
          // rather than a rebuilt ColorScheme on every frame.
          builder: (context, child) {
            _weekStart = firstWeekday(context);
            final asks = _systemAsksForContrast;
            final solid = !_glassBehindWindow || asks;
            Widget result = TitleBarBrightness(
              child: FocusRing(
                child: FocusReveal(
                  child: DrawnWindowButtons(
                    child: AppPlatform.isMobile && _kapyAi != null
                        ? KapyCallLayer(
                            navigation: _callNavigation,
                            ai: _kapyAi!,
                            child: child ?? const SizedBox.shrink(),
                          )
                        : child ?? const SizedBox.shrink(),
                  ),
                ),
              ),
            );
            if (widget.prefs.transparencyEnabled && solid) {
              final theme = Theme.of(context);
              final palette = theme.extension<CalcPalette>()!;
              result = Theme(
                data: theme.copyWith(extensions: [palette.opaque]),
                child: result,
              );
            }

            result = SystemTransparencyScope(
              notifier: _systemTransparency,
              child: result,
            );
            result = JoiningScope(account: widget.account, child: result);
            if (widget.reminders case final reminders?) {
              result = ReminderScope(
                reminders: reminders,
                syncOn: () => widget.account?.user != null,
                keepsRunning: () => widget.prefs.keepRunningInBackground,
                openKeepRunning: switch (widget.desktopIntegration) {
                  null => null,
                  final integration =>
                    () => integration.window?.openKeepRunning(),
                },
                child: result,
              );
            }
            result = StoreRatingScope(rating: _storeRating, child: result);
            final noise = _noise;
            if (noise != null) {
              result = NoiseRemovalScope(notifier: noise, child: result);
            }

            final media = zoomedMediaQuery(
              MediaQuery.of(context),
              View.of(context),
            );
            // A keyboard below nothing, or taller than the window, as a busy
            // iOS reports for a frame (KAP-994), is no keyboard: the pages
            // keep their height through it.
            final keyboard = media.viewInsets.bottom;
            final noKeyboard = keyboard < 0 || keyboard > media.size.height;
            return MediaQuery(
              data: media.copyWith(
                textScaler: widget.prefs.appTextSize.applyTo(media.textScaler),
                highContrast: asks,
                viewInsets: noKeyboard
                    ? media.viewInsets.copyWith(bottom: 0)
                    : null,
                padding: noKeyboard
                    ? media.padding.copyWith(bottom: media.viewPadding.bottom)
                    : null,
              ),
              child: result,
            );
          },
          // Prose autocorrection has no place in a calculator, and the app is
          // plain-text only, so the default Material scroll behaviour is enough.
          // Under the Navigator, so that it can open a dialog; above the home
          // screen, so that a link is acted on wherever the person is.
          home: JoinLinkListener(
            links: widget.deepLinks,
            account: widget.account,
            child: SharingNoticeListener(
              account: widget.account,
              child: withNoteDays(
                widget.days,
                FirstRunSteps(
                  store: widget.store,
                  prefs: widget.prefs,
                  notes: widget.notes,
                  folders: widget.folders,
                  tags: widget.tags,
                  tasks: widget.tasks,
                  account: widget.account,
                  kapyAi: _kapyAi,
                  integration: widget.desktopIntegration,
                  held: _launchedWriting,
                  child: HomePage(
                    callNavigation: AppPlatform.isMobile
                        ? _callNavigation
                        : null,
                    notes: widget.notes,
                    engines: _engines!,
                    rates: widget.rates,
                    prefs: widget.prefs,
                    shortcuts: widget.shortcuts,
                    updates: widget.updates,
                    desktopIntegration: widget.desktopIntegration,
                    account: widget.account,
                    tasks: widget.tasks,
                    tags: widget.tags,
                    folders: widget.folders,
                    days: widget.days,
                    reminderTaps: widget.desktopIntegration == null
                        ? widget.reminders?.taps
                        : null,
                    deepLinks: widget.deepLinks,
                    openingNoteId: _launchNoteId,
                    store: widget.store,
                    welcomeNoteId: _welcomeNoteId,
                    launchIntent: _launchIntent,
                    recording: _recording,
                    player: _player,
                    transcriptions: _transcriptions,
                    voicePrefs: _voicePrefs,
                    meetingPrefs: _meetingPrefs,
                    meetingAppIcon: switch (_meetingAudio) {
                      final PlatformMeetingAudio audio => audio.appIcon,
                      _ => null,
                    },
                    meetingLineEdits: _meetingLineEdits.stream,
                    meetingNotesToRead: _meetingNotesToRead.stream,
                    meetingNotesToShare: _meetingNotesToShare.stream,
                    addLinks: widget.deepLinks,
                    meetingControl: _meetingControl,
                    meetingNotes: _meetingNotes,
                    meetingKeptDays: () => _meetingPrefs?.keepSound?.inDays,
                    cloudAccess: _cloudAccess,
                    localModels: _localModels,
                    deviceSummarizer: _deviceSummarizer,
                    deviceTranscriber: _deviceTranscriber,
                    liveTranslation: _recording.live,
                    summarizer: _summarizer,
                    transcriber: _transcriber,
                    imageAcquirer: widget.imageAcquirer,
                    phoneCameraAcquirer: widget.phoneCameraAcquirer,
                    lostImageRetriever: widget.lostImageRetriever,
                    hiddenNotesGate: _hiddenNotesGate,
                    kapyAi: _kapyAi,
                    recaps: _recaps,
                    titleModel: _titleModel,
                    storeUpdates: _storeUpdates,
                    calendarTimes: widget.calendarTimes,
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
    final mcp = _mcp;
    final withCalendars = CalendarScope(source: _calendars, child: app);
    final withMcp = mcp == null
        ? withCalendars
        : McpScope(service: mcp, child: withCalendars);
    final meetingPanel = _meetingPanel;
    final meetingControl = _meetingControl;
    final meetingRecorder = _meetingRecorder;
    // Always anchored, with no view until there is a control: a tree that
    // changed shape when it came would build the app again from the top,
    // and the home page would keep what it was first handed.
    final scoped = ViewAnchor(
      view:
          meetingPanel == null ||
              meetingControl == null ||
              meetingRecorder == null
          ? null
          : MeetingControlView(
              panel: meetingPanel,
              control: meetingControl,
              level: meetingRecorder.level,
              onEditLine: _editMeetingLine,
              onOpenNotes: _openMeetingNotes,
              onMicrophoneSettings: _openMicrophoneSettings,
              onLanguageSettings: _openSpeechLanguage,
              onOpenNote: _openMeetingNote,
              onShareNote: _shareMeetingNote,
              increaseContrast: () =>
                  widget.prefs.increaseContrast ?? _systemAsksForContrast,
              contrastChanges: Listenable.merge([
                widget.prefs.increaseContrastListenable,
                _systemContrast,
              ]),
            ),
      child: withMcp,
    );
    if (integration == null || panelTasks == null) return scoped;
    return ViewAnchor(
      view: MenuBarPanelView(
        controller: integration.panel,
        look: _look,
        lookChanges: Listenable.merge(looks),
        panel: (context) => MenuBarPanel(
          controller: integration.panel,
          notes: widget.notes,
          tasks: panelTasks,
          prefs: widget.prefs,
          shortcuts: widget.shortcuts,
          canEdit: _panelCanEdit,
          inWindow: integration.openInWindow,
          isTaken: integration.isTaken,
          noteLimit: widget.account?.noteLimit,
          recording: _recording,
          meetings: integration.meetings,
          now: widget.notes.now,
        ),
      ),
      child: scoped,
    );
  }
}
