import 'dart:async';
import 'dart:convert' show utf8;
import 'dart:io' show Directory, File, FileSystemException, Platform;
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:clock/clock.dart';
import 'package:file_selector/file_selector.dart' show XFile;
import 'package:flutter/foundation.dart' show ValueListenable, setEquals;
import 'package:flutter/gestures.dart' show GestureBinding;
import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:flutter/scheduler.dart' show SchedulerBinding, SchedulerPhase;
import 'package:flutter/services.dart'
    show
        Clipboard,
        ClipboardData,
        HardwareKeyboard,
        KeyDownEvent,
        KeyEvent,
        KeyUpEvent,
        LogicalKeyboardKey,
        SystemUiOverlayStyle;
import 'package:material_ui/material_ui.dart';

import '../ai/note_media.dart' show drawingPicture;
import '../pages/page_builder.dart';
import '../pages/page_document.dart' show PageKind;
import '../pages/note_pages.dart'
    show LivePage, NotePages, PageOffReason, pagesOffLine;
import '../audio/noise_removals.dart';
import '../calendar/calendar_agenda.dart';
import '../calendar/calendar_model.dart';
import '../calendar/calendar_region.dart';
import '../calendar/calendar_source.dart';
import '../calendar/calendar_times.dart';
import '../calendar/meeting_notes.dart';
import '../calendar/upcoming_meetings.dart';
import '../ai/page_suggestions.dart';
import '../ai/meeting_brief.dart';
import '../audio/voice_player.dart';
import '../audio/dictation.dart';
import '../audio/linux_voice_recorder.dart';
import '../audio/microphone_settings.dart';
import '../audio/voice_recorder.dart';
import '../audio/voice_recording_controller.dart';
import '../speech/cloud_transcriber.dart';
import '../billing/note_limit.dart';
import '../billing/trial_notice.dart';
import '../calc/engine.dart' show LineResult;
import '../crdt/text_diff.dart';
import '../data/voice_prefs.dart';
import '../meetings/meeting_prefs.dart';
import '../meetings/meeting_audio.dart' show MeetingAudioException;
import '../meetings/meeting_control.dart';
import '../meetings/meeting_recorder.dart' show InProgress, OffTheRecord;
import '../meetings/meeting_notes.dart';
import '../meetings/meeting_player.dart';
import '../meetings/meeting_placement.dart'
    show meetingTodoAt, meetingTodoWords;
import '../audio/linux_voice_player.dart';
import 'add_todos_ask.dart';
import 'meeting_commands.dart';
import 'meetings/meeting_block.dart';
import 'meetings/meeting_transcript.dart';
import '../export/note_export.dart';
import '../export/note_text.dart' show renderNoteShareText;
import '../speech/cloud_access.dart';
import '../speech/local_model_store.dart';
import '../speech/summarizer.dart';
import '../speech/transcriber.dart';
import '../speech/transcription_queue.dart';
import '../core/add_link.dart';
import '../core/app_zoom.dart';
import '../core/deep_links.dart';
import '../core/desktop_integration.dart';
import '../core/escape_key.dart';
import '../core/haptics.dart';
import '../core/mobile_data.dart';
import '../core/platform.dart';
import '../core/quick_capture.dart';
import '../core/share_inbox.dart';
import '../core/status_bar.dart';
import '../core/system_questions.dart';
import '../core/theme.dart';
import '../core/toast.dart';
import '../core/type_ahead.dart';
import '../data/engine_provider.dart';
import '../data/attachment_limits.dart';
import '../data/time_zones.dart';
import '../data/blob_store.dart' show BlobStore;
import '../data/auto_titles.dart';
import '../data/daily_separator.dart';
import '../data/editor_workspace.dart';
import '../data/folders.dart';
import '../data/note_days.dart';
import '../notify/check_in_offer.dart';
import '../notify/day_check_in.dart';
import '../notify/day_call.dart';
import '../notify/reminder.dart'
    show ReminderAction, ReminderKind, ReminderTaps;
import '../data/layout_prefs.dart';
import '../data/local_store.dart';
import '../data/tags.dart';
import '../data/task_board.dart';
import '../data/task_library.dart';
import '../data/note.dart';
import '../data/note_drawing.dart';
import '../files/file_picker.dart';
import '../data/note_attachment.dart';
import '../data/note_format.dart';
import '../paste/shared_text.dart';
import '../mcp/mcp_library.dart' show McpRefusal;
import '../data/notes_store.dart';
import '../data/shown_results.dart';
import '../data/onboarding.dart';
import '../data/focus_tip.dart';
import '../data/kapy_peek_day.dart';
import 'editor/voice_chip.dart';
import 'editor/media_append.dart';
import 'editor/voice_insertion.dart';
import 'note_export_sheet.dart';
import 'voice_note_ask.dart';
import 'voice_note_dialog.dart';
import '../speech/speech_api.dart';
import '../speech/speech_errors.dart';
import 'voice_consent_sheet.dart';
import '../ai/answer_markdown.dart' show answerPlainText;
import '../ai/kapy_actions.dart';
import '../ai/kapy_ai.dart';
import '../ai/kapy_attachment.dart' show kapyAttachmentMaxBytes;
import '../ai/period_scope.dart';
import '../ai/talk/call_feedback.dart';
import '../ai/talk/kapy_talk.dart' show TalkOpening, TalkStop;
import '../ai/talk/platform_talk_audio.dart';
import '../ai/recording_translation.dart' show RecentLanguages;
import '../recaps/recap_maker.dart';
import '../recaps/recap_period.dart';
import '../recaps/recap_timeline.dart' show RecapFolds;
import '../core/file_export.dart' show FileExportOutcome;
import '../core/text_file_export.dart';
import '../core/mac_menu_bar.dart';
import '../core/window_chrome.dart';
import 'recaps/recap_drawer.dart';
import 'recaps/recap_rail.dart';
import '../sync/aead.dart';
import '../sync/sync_api.dart';
import '../sync/account.dart';
import '../sync/contact.dart';
import '../sync/key_bundle.dart';
import 'account/device_places.dart';
import 'account/encryption_pane.dart';
import '../sync/presence.dart';
import '../sync/spaces.dart';
import '../data/rates.dart';
import 'share_dialog.dart';
import 'shared_sign.dart';
import '../data/shortcut_prefs.dart';
import '../data/store_updates.dart';
import '../data/task_folds.dart';
import '../data/task_index.dart' show TaskTime, wordsDigest;
import '../data/update_checker.dart';
import '../data/writing_streak.dart';
import '../images/camera_capture.dart';
import '../images/desktop_camera.dart';
import '../images/image_picker.dart';
import '../print/print_note.dart';
import '../video/video_picker.dart';
import '../video/video_shrink.dart';
import 'desktop_camera_window.dart';
import 'editor/full_screen_media.dart';
import 'editor/note_editor.dart';
import 'editor/note_field.dart' show NoteFieldState, ScrollSpot;
import 'editor/note_header.dart' show DateLineSaved, NoteFolders;
import 'editor/image_insertion.dart';
import 'editor/slash_commands.dart';
import 'editor_panes.dart';
import 'back_entry.dart';
import 'back_forward.dart';
import 'billing/note_limit_dialog.dart';
import 'billing/pro_sheet.dart';
import 'billing/talk_time_sheet.dart';
import 'billing/trial_notice_row.dart';
import 'command_menu.dart';
import 'compact_icon_button.dart';
import 'empty_state.dart';
import 'folders_ui.dart'
    show
        fileNotes,
        folderRefusalText,
        moveNotesToFolder,
        runFolderAction,
        showAddNotesSheet;
import 'context_menu.dart';
import 'note_menu.dart';
import 'day_call_capsule.dart';
import 'day_strip.dart';
import 'editor/phone_format_bar.dart' show PhoneFormatBar;
import 'phone_tab_row.dart';
import 'hidden_notes_gate.dart';
import 'kapy_ai/kapy_ai_mentions.dart' show KapyMentionPlace;
import 'kapy_ai/kapy_ai_attach.dart' show kapyAttachFiles;
import 'kapy_ai/kapy_ai_media.dart';
import 'kapy_ai/kapy_ai_panel.dart';
import 'kapy_ai/kapy_ai_post.dart' show MakePostChip;
import 'kapy_ai/kapy_ai_talk.dart';
import 'kapy_ai/call_sheet.dart';
import 'kapy_ai/kapy_call_strip.dart';
import 'kapy_ai/kapy_call_layer.dart';
import 'kapy_ai/kapy_ask_bar.dart';
import 'kapy_ai/kapy_ai_quick.dart';
import 'kapy_ai/kapy_ai_settings.dart';
import 'note_hover_preview.dart';
import 'note_picks.dart';
import 'note_tabs.dart';
import 'notes_grouping.dart';
import 'check_in/check_in_offer_row.dart';
import 'reminders/reminder_notices.dart' show ReminderIcons;
import 'reminders/reminder_scope.dart';
import 'reminders/when_route.dart'
    show addChosen, editNoteTime, globalRectOf, noteTimeAction;
import 'notes_list.dart';
import 'onboarding/onboarding_flow.dart';
import 'page_pane.dart';
import 'page_toolbar.dart';
import 'meeting_note_record.dart' show MeetingPageRow, recordsMeeting;
import 'page_turn.dart';
import 'save_status.dart';
import 'phone_folder_tiles.dart';
import 'phone_home_header.dart';
import 'phone_note_header.dart';
import 'note_day_scope.dart' show withNoteDays;
import 'tasks/repeat_actions.dart';
import 'tasks/task_marks.dart';
import 'tasks/task_menu.dart';
import 'tasks/task_place.dart';
import 'tasks/task_sheet.dart';
import 'tasks/task_note_panel.dart';
import 'tasks/tasks_controller.dart';
import 'tasks/tasks_screen.dart';
import 'tasks/tasks_sidebar.dart';
import 'sidebar.dart';
import 'sidebar_timestamp.dart';
import 'trashed_note_bar.dart';
import 'settings_dialog.dart';
import 'contact_form.dart';
import 'side_panel.dart';
import 'calendars_pane.dart' show CalendarScope;
import 'caption_buttons.dart';
import 'chrome_capsule.dart' show RowFold;
import 'calendar/calendar_memory.dart';
import 'calendar/calendar_page.dart';
import 'calendar/calendar_panel.dart';
import 'calendar/calendar_parts.dart';
import 'calendar/calendar_sidebar.dart';
import 'calendar/calendar_when.dart';
import 'calendar/meeting_line.dart';
import 'kapy_ai/kapy_ai_links.dart';
import 'calendar/phone_calendar.dart';
import 'store_update_notice.dart';
import 'storage_full_sheet.dart';
import 'settings/sharing_section.dart' show SharingStart;
import 'tag_colours.dart';
import 'tag_ui.dart';
import 'notebook_actions.dart';
import 'notebook_cover.dart' show NotebookCard, NotebookCover, lookOf, nextLook;
import 'notebook_page.dart';
import 'notebook_tree.dart';
import 'notebooks_sidebar.dart';
import 'touch_sheet.dart';
import 'regular_width.dart';
import 'spaces_rail.dart';
import 'focus_mode.dart';
import 'split_view.dart';
import 'import/import_drop_target.dart';
import 'import/import_notes.dart';
import '../import/import_model.dart' show ImportInput;
import 'draw/drawing_canvas.dart';
import '../audio/live_text.dart';
import 'tonal_button.dart';

/// The narrowest desktop layout that holds the notes list beside the page.
/// Narrower, the window keeps the rail and the page and opens the list over
/// the page. Which layout a window has is [windowLayoutOf]'s to say.
const double kTwoPaneBreakpoint = 720;

/// The height a page needs above a software keyboard to keep its toolbar, its
/// margins and the editor's top and bottom padding. A phone on its side has
/// less, and gives them up while the keyboard is up so the lines being typed
/// stay in sight; a tablet has more. Measured from the top of the window, so
/// hiding the status bar for the room does not change the answer.
const double kCrampedPageHeight = 240;

/// Whether a window of [size], [keyboardInset] of it under the keyboard,
/// leaves a cramped page; see [kCrampedPageHeight].
bool isCrampedPage(Size size, double keyboardInset) =>
    keyboardInset > 0 && size.height - keyboardInset < kCrampedPageHeight;

/// Opens Kapy AI about [period], as the recap drawer's Ask Kapy AI does: a
/// sheet over Home on a phone, and the panel beside the note on a desktop.
/// It goes back to the chat about [period] on screen, or starts one.
///
/// [context] must be under Home, such as the row the drawer was opened from,
/// rather than a route over it. False where nothing opened: no Home above
/// it, Kapy AI off or not in this build, or [period] can't be read here.
bool openKapyAiForPeriod(BuildContext context, RecapPeriod period) =>
    context.findAncestorStateOfType<_HomePageState>()?._askAbout(period) ??
    false;

/// What the toast says as notes go: [deleted] of the reader's own, which
/// go to Recently deleted, and [removed] that somebody else shares, which
/// only leave the reader's notes.
String forgottenMessage({required int deleted, required int removed}) {
  if (deleted == 0) return 'Removed from your notes';
  final gone = deleted == 1
      ? 'Moved to Recently deleted'
      : 'Moved $deleted notes to Recently deleted';
  return removed == 0 ? gone : '$gone, and $removed removed from your notes';
}

class HomePage extends StatefulWidget {
  const HomePage({
    super.key,
    required this.notes,
    required this.engines,
    required this.rates,
    required this.prefs,
    required this.shortcuts,
    this.updates,
    this.desktopIntegration,
    this.account,
    this.tasks,
    this.tags,
    this.folders,
    this.days,
    this.reminderTaps,
    this.addLinks,
    this.deepLinks,
    this.openingNoteId,
    required this.store,
    this.welcomeNoteId,
    this.launchIntent = LaunchIntent.open,
    this.recording,
    this.player,
    this.transcriptions,
    this.voicePrefs,
    this.meetingPrefs,
    this.meetingAppIcon,
    this.meetingLineEdits,
    this.meetingNotesToRead,
    this.meetingNotesToShare,
    this.meetingControl,
    this.meetingNotes,
    this.meetingKeptDays,
    this.cloudAccess,
    this.localModels,
    this.deviceSummarizer,
    this.summarizer,
    this.deviceTranscriber,
    this.liveTranslation,
    this.transcriber,
    this.imageAcquirer,
    this.phoneCameraAcquirer,
    this.videoShrinker,
    this.lostImageRetriever,
    required this.hiddenNotesGate,
    this.kapyAi,
    this.callNavigation,
    this.recaps,
    this.titleModel,
    this.storeUpdates,
    this.calendarTimes,
  });

  final NotesStore notes;
  final EngineProvider engines;
  final RatesRepository rates;
  final LayoutPrefs prefs;
  final ShortcutPrefs shortcuts;
  final UpdateChecker? updates;
  final DesktopIntegration? desktopIntegration;
  final Account? account;

  /// Every checklist line as a task, for Tasks. Null leaves Tasks out.
  final TaskLibrary? tasks;

  /// The person's tags and which notes carry them.
  final TagStore? tags;

  /// The person's folders and the notes filed in them.
  final FolderStore? folders;

  /// The day each note was given, where one was given. Null leaves days out,
  /// as in a build that has no folders either.
  final NoteDayStore? days;

  /// Taps on reminders, for a phone's page to open: its note, or Tasks with
  /// the task's Details. Null on a desktop, whose window opens them.
  final ReminderTaps? reminderTaps;

  /// Links that opened the app, for the to-dos a shared page hands over
  /// with Add to my to-dos. Null in tests that don't need them.
  final DeepLinks? addLinks;

  /// Links that open the app: the places in it they lead to (`kapynotes://
  /// notebooks`) are opened here, once nothing is left over the page.
  final DeepLinks? deepLinks;

  /// The note this launch opens on, ahead of the one it would: a reminder's,
  /// tapped with the app closed, on its own day and, on a phone, over the
  /// list.
  final String? openingNoteId;

  /// The times tasks and notes keep, for the calendar. Left out, the ones
  /// this build keeps; a test hands over its own.
  final CalendarTimes? calendarTimes;

  /// The order a person put each day's notes in as a phone's tabs, and the
  /// tabs they pinned. Null keeps every day in the order its notes came.
  final LocalStore store;

  /// The welcome note seeded by this launch, if this launch seeded one.
  final String? welcomeNoteId;

  /// Which widget this launch came through, if it came through one.
  ///
  /// The note it opens onto has already been chosen by the time this page is
  /// built — see [QuickCapture.file]. What is left is the rest of the action:
  /// Capture opens the camera, Dictate starts recording, Write is already
  /// done by being here.
  final LaunchIntent launchIntent;

  /// Owns the microphone. Created above this page so a recording survives the
  /// page being rebuilt, and so the app's lifecycle hooks can end one.
  final VoiceRecordingController? recording;

  /// Plays recordings back. One for the whole app.
  final VoicePlayer? player;

  /// What is still to be transcribed, and what each chip should say.
  final TranscriptionQueue? transcriptions;

  final VoicePrefs? voicePrefs;

  /// The person's choices about meetings, on a computer that records them.
  final MeetingPrefs? meetingPrefs;

  /// An app's own icon by its id, for Settings › Meetings.
  final Future<Uint8List?> Function(String appId)? meetingAppIcon;

  /// Each event asks for Settings › Meetings at the chat line: Edit the line
  /// on the live control.
  final Stream<void>? meetingLineEdits;

  /// Each event is a meeting note to open from its title, there to be read:
  /// Open on Notes are ready.
  final Stream<String>? meetingNotesToRead;

  /// Each event is a meeting note to open with its Share: Share on Notes
  /// are ready.
  final Stream<String>? meetingNotesToShare;

  /// The meeting recording the live control shows, on a computer that
  /// records meetings: a meeting note offers Record beside its meeting.
  final MeetingControl? meetingControl;

  /// Writes up each kept meeting recording into the meeting's note, on a
  /// computer that records meetings.
  final MeetingNotes? meetingNotes;

  /// How many days this computer keeps a meeting's sound, null for always.
  final int? Function()? meetingKeptDays;
  final CloudAccess? cloudAccess;

  /// The speech models this device has downloaded, for the voice pane of
  /// settings to show and add to.
  final LocalModelStore? localModels;

  /// The device half of summarising, for the voice pane to offer and to
  /// explain when this machine cannot do it.
  final Summarizer? deviceSummarizer;

  /// Where a summary or a rewrite actually goes, cloud or device, following
  /// the preference at the moment it is asked for. The settings pane wants
  /// [deviceSummarizer] instead, because it asks a different question: what
  /// this machine *could* do.
  final Summarizer? summarizer;

  /// The device half of transcribing, for the voice pane to offer and to
  /// explain when this machine cannot do it.
  final Transcriber? deviceTranscriber;

  /// Live translation, where this device can do it; for Settings.
  final LiveTranslationLauncher? liveTranslation;

  /// Where a recording actually goes to become words. The twin of
  /// [summarizer], and it is the queue rather than this page that uses it —
  /// held here only to hand on to settings.
  final Transcriber? transcriber;

  /// Injectable media boundaries keep launch tests independent of a physical
  /// camera and let the real page remember which note owns an interrupted
  /// Android photo-library result.
  final ImageFileAcquirer? imageAcquirer;
  final MediaFileAcquirer? phoneCameraAcquirer;
  final VideoShrinker? videoShrinker;
  final LostImageRetriever? lostImageRetriever;
  final HiddenNotesGate hiddenNotesGate;

  /// Kapy AI: its panel, its button beside the pin, and ⌘J. Null, or the
  /// feature not built in, leaves all three out.
  final KapyAi? kapyAi;
  final KapyCallNavigation? callNavigation;

  /// Recaps, made with [kapyAi] and kept as long as the app runs, so one
  /// carries on after its drawer closes. Null leaves every recap icon out.
  final RecapMaker? recaps;

  /// The model on this device that names new notes. Null names none.
  final TitleModel? titleModel;

  /// What the App Store or Google Play offers, for Settings › About &
  /// updates on a phone. Null on a computer, which has [updates].
  final StoreUpdates? storeUpdates;

  /// How soon after a computer's window gets the focus back a key or pointer
  /// press counts as having come with it, as the click that brought it
  /// forward does.
  static const pressWithFocus = Duration(milliseconds: 400);

  @override
  State<HomePage> createState() => _HomePageState();
}

/// How long from [now], a reading of the clock where notes keep their time,
/// until the next day starts there, and a second more. Worked out on the
/// wall clock alone, as [now] may be in a zone other than the device's.
@visibleForTesting
Duration untilNextDay(DateTime now) =>
    DateTime.utc(now.year, now.month, now.day + 1).difference(
      DateTime.utc(
        now.year,
        now.month,
        now.day,
        now.hour,
        now.minute,
        now.second,
        now.millisecond,
        now.microsecond,
      ),
    ) +
    const Duration(seconds: 1);

class _HomePageState extends State<HomePage> with WidgetsBindingObserver {
  StreamSubscription<void>? _meetingLineEdits;
  StreamSubscription<String>? _meetingNotesToRead;
  StreamSubscription<String>? _meetingNotesToShare;
  static const String _pendingImageNoteKey = 'pendingImageNote.v1';

  final FocusScopeNode _desktopShortcutFocus = FocusScopeNode(
    debugLabel: 'desktop-shortcuts',
  );
  GlobalKey<NoteEditorState> _phoneEditorKey = GlobalKey<NoteEditorState>();
  GlobalKey<NoteEditorState> _archiveEditorKey = GlobalKey<NoteEditorState>();

  /// One key per note on screen in the panes, rather than one per pane, so a
  /// note keeps its caret, scroll and undo while its pane moves or swaps. A
  /// note that leaves the screen loses its key, and comes back fresh.
  final Map<String, GlobalKey<NoteEditorState>> _paneEditorKeys = {};
  late final EditorWorkspace _workspace;

  /// The smaller copies of long videos, on a phone. Here rather than in the
  /// editor, so a copy finished after its note was closed still lands in it.
  late final VideoShrinkQueue? _videoShrinks = AppPlatform.isMobile
      ? VideoShrinkQueue(
          shrinker: widget.videoShrinker ?? PlatformVideoShrinker(),
          publish: _publishSmallerCopy,
        )
      : null;

  String? _selectedId;

  /// The search the ⌘K menu carries into Archive. Only Archive is narrowed by
  /// it, and leaving Archive drops it.
  String _archiveQuery = '';

  /// Which half of the library the sidebar lists. Not remembered across
  /// launches: the app opens on the tab of the note it opens on, and on the
  /// person's own notes when there is none.
  SidebarTab _sidebarTab = SidebarTab.mine;

  /// The notebook whose Add notes… from a menu waits for its page to open
  /// Add notes ([NotebookPage.askedToAdd]).
  String? _addNotesAsked;

  /// Whether the list beside the rail shows only drawings. Like a tab, a way
  /// of looking at the list rather than a choice of note, and only in the
  /// wide window: the compact list has no rail to leave it by.
  bool _drawingsOnly = false;

  /// The kinds of media the list beside the rail is narrowed to. Not kept
  /// across launches, so a filter left on cannot pass for missing notes.
  Set<NoteMedia> _mediaFilter = NoteMedia.values.toSet();

  /// The tags that list is narrowed to, kept the same way.
  TagFilter _tagFilter = const TagFilter();

  /// How far back that list reaches, kept the same way.
  NotesWhen _when = NotesWhen.anyTime;

  /// Whether that list shows only the pinned notes, from View all under
  /// the pinned tiles or cards. Every launch starts on all of them, as the
  /// list's other filters do.
  bool _pinnedOnly = false;

  /// The notes whose editor found a calculation, answered or hidden, which
  /// are the only ones that offer to hide or show them (KAP-601).
  final Set<String> _calculating = {};

  bool get _showingPinnedOnly =>
      _pinnedOnly && !_specialMode && widget.notes.pinnedNoteIds.isNotEmpty;

  bool _openSessionScheduled = false;

  /// The meeting note Open brought forward to be read: coming back to the
  /// app leaves it as it is, with no caret put in it, until it takes the
  /// keyboard or another note is opened.
  String? _readingNoteId;

  /// Whether a phone shows the note's page over the list. A launch opens the
  /// note the opening-note setting chooses, ready to type, with the list
  /// under it, unless the app was left from the list with no note of its own
  /// chosen to open, so Back from Home never brings the last note back; back
  /// shows the list.
  late bool _pageOpen =
      widget.prefs.phoneNoteOpen || widget.prefs.defaultNoteId != null;

  bool get _phonePageOpen => _pageOpen;

  set _phonePageOpen(bool open) {
    _pageOpen = open;
    widget.prefs.phoneNoteOpen = open;
    if (!open && _signedOutHintWaiting) {
      _signedOutHintWaiting = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _hintSignedOut();
      });
    }
    if (!open && _drawingMadeFrom != null) {
      final folders = _drawingMadeFrom!;
      _drawingMadeFrom = null;
      _setDrawingsOnly(false);
      _foldersHeading = folders;
    }
  }

  /// Whether a phone's Notes was on its Folders heading when a drawing was
  /// made there, so Back from the drawing is that list again rather than
  /// Drawings; null when no drawing made outside Drawings is open.
  bool? _drawingMadeFrom;

  /// The notes as [_reconcileSelection] last saw them, to tell what the note
  /// it had open was once it has gone.
  List<Note> _notesSeen = const [];

  /// The phone bar's tab on screen.
  PhoneTab _phoneTab = PhoneTab.notes;

  /// Whether Notes' tab is on its Folders heading rather than Notes. It opens
  /// on the heading it was last on, after a restart too.
  late bool _foldersHeadingShown = widget.prefs.phoneFoldersHeading;
  bool get _foldersHeading => _foldersHeadingShown;
  set _foldersHeading(bool folders) {
    _foldersHeadingShown = folders;
    widget.prefs.phoneFoldersHeading = folders;
  }

  /// Whether a phone shows Notes' tab on its Folders heading.
  bool get _onFolders => _phoneTab == PhoneTab.notes && _foldersHeading;

  /// The folder whose notes a phone's Folders shows, or null for the tree.
  String? _phoneFolder;

  /// Where a phone's notebook page was opened from, while it is open one
  /// level in over it: All notes, Shared, Drawings or the notebook the
  /// sidebar picked, which takes Notes' place under it (KAP-1046). Null
  /// while what the sidebar picked is itself on screen.
  _PhonePlace? _phoneUnder;

  /// The notebooks opened one inside another from [_phoneUnder]'s page,
  /// under the one on screen, which its ← goes back through.
  List<String> _phoneTrail = const [];

  /// The space Notes' tab showed when Tasks opened, which it comes back to.
  LibrarySpace _spaceBeforeTasks = LibrarySpace.notes;

  /// Bumped by New folder, beside a phone's Search folders or under the
  /// desktop's search field, for the tree to name a new folder.
  final _newFolder = ValueNotifier(0);

  final GlobalKey<NavigatorState> _phoneNavigator = GlobalKey();

  /// The notebooks sidebar a phone's ☰ opens (KAP-1004).
  final _sidebar = NotebooksSidebarController();

  /// A notebook being named in the sidebar, from its menu.
  SidebarNaming? _sidebarNaming;

  /// A notebook being named in a computer's tree: a new one, or a new name.
  SidebarNaming? _treeNaming;

  /// A notebook being named on its page, from its menu, and a new one's
  /// cover.
  SidebarNaming? _pageNaming;
  NotebookLook? _pageLook;

  /// Phone Tasks' scroll, which a second tap on its tab takes to the top.
  final _tasksScroll = ScrollController();

  /// Whether the notes list is open over the page, in a desktop window too
  /// narrow to hold it beside the page. See [_setListShown].
  bool _listOverlaid = false;

  /// While only the note shows, the rail with the list brought back over the
  /// note from the window's left edge, and the row from its top.
  final _railReveal = EdgeReveal();
  final _rowReveal = EdgeReveal();

  /// What [LayoutPrefs.focusMode] said when the window last looked, so a
  /// change from anywhere lays the window out again.
  late bool _focusModeWas;

  bool _settingsOpen = false;

  /// Whether Import is showing, so a second drop doesn't open another.
  bool _importOpen = false;
  bool _archiveMode = false;
  bool _hiddenMode = false;

  bool _trashMode = false;
  bool _hiddenAuthBusy = false;
  int _hiddenSystemUiDepth = 0;
  bool _voiceActionBusy = false;

  /// The note [_startVoiceRecording] made because none was open, and the tab
  /// in front it was made from, while its recording may still end with
  /// nothing in it.
  _MadeToRecordInto? _madeToRecordInto;
  int _selectionRequest = 0;

  /// The note on screen when the arrows began walking the list, which ⌘↵
  /// puts back. Null once anything else takes over.
  String? _listWalkStart;

  /// Whether the next step of a walk through the list starts it, so the walk
  /// opens a tab of its own rather than taking over the last walk's.
  bool _walkBegins = false;

  /// True for a selection frame that only previews a note. The new editor is
  /// prepared at its normal caret but cannot steal focus from either sidebar
  /// scrubbing or an active Ctrl/Cmd switch session, nor from a day of the
  /// page's week picked from the keyboard. See [_holdEditorAutofocus].
  bool _selectionAutofocusSuppressed = false;

  /// The notes picked to act on together. Let go of on the way into or out
  /// of the archive or Hidden Notes: a selection is about the list it was
  /// made in.
  final NotePicks _picks = NotePicks();

  bool get _specialMode => _archiveMode || _hiddenMode || _trashMode;

  /// The notes the list holds before the filter narrows them: Recently
  /// deleted, Archive, Hidden with its own deleted notes, or the person's.
  List<Note> get _collection => _trashMode
      ? widget.notes.trashedNotes
      : _archiveMode
      ? widget.notes.archivedNotes
      : _hiddenMode
      ? [...widget.notes.hiddenNotes, ...widget.notes.hiddenTrashedNotes]
      : widget.notes.notes;

  /// A mobile overlay owns the screen while it is open. Editors can rebuild
  /// underneath one when a folder changes, but must not reclaim focus and
  /// raise the software keyboard behind it.
  bool get _editorFocusSuppressed => AppPlatform.isMobile && _settingsOpen;

  /// Everything the toolbar draws itself from: the pin's state comes from
  /// [LayoutPrefs], and the chord its tooltip names from [ShortcutPrefs].
  /// Listening to only the first left the tooltip quoting a shortcut the user
  /// had already changed.
  ///
  /// Merged once rather than per build, so the subscription is not torn down
  /// and rebuilt on every frame. Both outlive this page — the app root makes
  /// them before it makes a window — so neither is ever swapped underneath it.
  late final Listenable _shortcutSources = Listenable.merge([
    widget.shortcuts,
    widget.prefs,
  ]);

  late final Listenable _toolbarSources = Listenable.merge([
    widget.prefs,
    widget.shortcuts,
    ?widget.voicePrefs,
    // The sidebar groups shared notes by space once the account is unlocked,
    // and that is a fact of the account, not of the notes.
    ?widget.account,
    ?widget.tasks,
    ?widget.days,
    _calendarTimes,
    // A card works its sum out with the calculator, which is rebuilt when the
    // exchange rates land: without it a card kept "412" for "412.00 EUR".
    widget.engines,
  ]);

  /// Whether the window was kept on top when last looked, and whether the
  /// change under way is one Settings' switch or More's line makes, which
  /// say what they do as they are chosen: see [_onTopChanged].
  late bool _onTopWas;
  bool _onTopQuiet = false;

  /// "Saving…" and "Saved" as the person writes, for the page's bar.
  late final SaveStatus _saveStatus = SaveStatus(widget.notes.writes);

  /// Tasks, while the rail has it open.
  bool _tasksMode = false;

  /// The Calendar page, while the rail has it open.
  bool _calendarMode = false;

  /// What this window keeps of the calendar: the panel, and the page's day
  /// and divider.
  late final CalendarMemory _calendarMemory = CalendarMemory(
    now: widget.notes.now,
  );

  late final CalendarTimes _calendarTimes =
      widget.calendarTimes ??
      KeptCalendarTimes(widget.days, tasks: _taskController);

  /// The note that was open when a space it is not in was chosen, and the
  /// item that space opened in its place. Choosing a space that holds the
  /// note again, with that item still the one open, puts the note back.
  String? _noteBeforeSpace;
  String? _openedBySpace;
  TaskFilter _taskFilter = const TaskFilter.all();

  /// The steps the page takes, which its tab row's steps slide too.
  final BackForwardSteps _pageSteps = BackForwardSteps();

  /// The steps Tasks takes, from its filter list or its page.
  final BackForwardSteps _taskSteps = BackForwardSteps();

  /// The folders a Back over the list stepped up out of, the nearest last,
  /// for Forward to step back down into.
  final List<String> _foldersSteppedOut = [];
  final FocusNode _taskAddFocus = FocusNode(debugLabel: 'Add a task');

  /// The add field under a note's Tasks sheet, apart from the Tasks tab's
  /// own, which stays built under the note.
  final FocusNode _sheetTaskAddFocus = FocusNode(
    debugLabel: 'Add a task, in the Tasks sheet',
  );

  /// The words in Tasks' add row, kept here so a half-typed task is still
  /// there when Tasks opens again.
  final _taskWords = TextEditingController();
  final GlobalKey<TasksScreenState> _tasksPage = GlobalKey();

  /// Quick find's words, kept while a phone's page holds a note it opened, so
  /// Back from that note opens Quick find again with them.
  final _findWords = TextEditingController();

  /// Whether Back from the phone's page opens Quick find again, and whether
  /// it came from the list's search field.
  ({bool field})? _findOnBack;

  /// The words Back from the phone's page opens the ask bar's box again
  /// with, after a note it found (KAP-488), or null.
  String? _askOnBack;

  /// The key of the page on top of a phone's notes: the same whichever tab
  /// it shows, so a tab opens its note in place.
  static const LocalKey _phoneTopPage = ValueKey('phone-note-page');

  /// The page's days, keyed so they keep their place in the week wherever
  /// the bar is built.
  final _dayStrip = GlobalKey();

  /// The bar at the page's foot, which Quick find grows out of.
  final _pageBar = GlobalKey();
  late final TasksController? _taskController = switch (widget.tasks) {
    final tasks? => TasksController(
      notes: widget.notes,
      library: tasks,
      canEdit: _canEditNote,
      now: widget.notes.now,
    ),
    null => null,
  };

  /// The times, or days with no hour, a note's open tasks have, for its
  /// editor to draw after their words.
  late final NoteTaskTimes? _noteTaskTimes = switch (_taskController) {
    final tasks? => (
      changes: tasks,
      of: (noteId) => {
        for (final item in tasks.read().open)
          if (item.entry.due case final due? when item.note.id == noteId)
            wordsDigest(item.words): due,
      },
    ),
    null => null,
  };

  /// Which of a note's open tasks repeat, for its editor's marks, and the
  /// one tick a repeating line's box takes there.
  late final NoteTaskRepeats? _noteTaskRepeats = switch (_taskController) {
    final tasks? => (
      of: (noteId) => {
        for (final item in tasks.read().open)
          if (item.note.id == noteId && item.entry.repeating != null)
            wordsDigest(item.words),
      },
      tick: (context, noteId, digest) {
        final item = tasks
            .read()
            .open
            .where(
              (item) =>
                  item.note.id == noteId &&
                  item.entry.repeating != null &&
                  wordsDigest(item.words) == digest,
            )
            .firstOrNull;
        if (item == null) return false;
        unawaited(tickTask(context, tasks, item, done: true));
        return true;
      },
    ),
    null => null,
  };

  /// Whether "How Tasks works" was put away, on this device. Null until
  /// read, so the card never flashes.
  TaskFolds? _taskFolds;

  Future<void> _loadTaskFolds() async {
    final folds = await TaskFolds.open();
    if (mounted) setState(() => _taskFolds = folds);
  }

  /// The welcome note while it is still exactly as it was written.
  ///
  /// Not persisted, and cleared the moment the reader types into it: from then
  /// on it is one of their notes and behaves like one.
  String? _untouchedWelcomeId;

  /// Notes made by "new note" on this device since the app started.
  ///
  /// One still blank when the reader moves on was never written, so it is
  /// deleted rather than left in the list — see [_discardAbandonedBlanks].
  /// Only these: a blank note that came from another device, or one the
  /// reader emptied by hand, may be somebody's on purpose.
  final Set<String> _freshNoteIds = {};
  bool _discardScheduled = false;

  @override
  void initState() {
    super.initState();
    QuickCapture.listen((token) {
      if (!mounted || token == null) return;
      unawaited(_runWidgetActions(QuickCapture.launchIntent(token: token)));
    });
    WidgetsBinding.instance.addObserver(this);
    _layoutWas = _windowLayout;
    _meetingLineEdits = widget.meetingLineEdits?.listen(
      (_) => _showSettings(
        section: SettingsSection.meetings,
        reveal: 'meeting-edit-line',
      ),
    );
    _meetingNotesToRead = widget.meetingNotesToRead?.listen(_readMeetingNote);
    _meetingNotesToShare = widget.meetingNotesToShare?.listen(_openWithShare);
    FullScreenMedia.changes.addListener(_onFullScreenMedia);
    FocusManager.instance.addListener(_syncStatusBar);
    FocusManager.instance.addListener(_endReading);
    _wireMeetings();
    NoteDraggable.carrying.addListener(_onCarrying);
    CalendarDraggable.carrying.addListener(_onCalendarCarrying);
    if (_taskController != null) unawaited(_loadTaskFolds());
    _kapyAiWasOn = _kapyAiOn;
    _kapyAi?.addListener(_onKapyAi);
    _kapyAi?.checkTalk();
    unawaited(_callFeedback.retry());
    if (_kapyAi != null) unawaited(_shares.tellKapyAi(on: _kapyAiOn));
    _kapyPanel.addListener(_onKapyPanel);
    widget.callNavigation?.attach(
      panel: _kapyPanel,
      onShow: _showCall,
      onEnd: _endCall,
    );
    _shares.arrivals.addListener(_onShareArrived);
    _shares.openings.addListener(_onShareOpening);
    _calendarMemory.addListener(_onCalendarPanel);
    WindowChrome.fullScreen.addListener(_onFullScreen);
    _kapyAi?.periods = _readPeriod;
    _kapyAi?.meetings = _meetingBrief;
    _kapyAi?.host = _kapyHost;
    if (widget.titleModel case final model?) {
      _namer = NoteNamer(
        notes: widget.notes,
        prefs: widget.prefs,
        model: model,
        mayName: _mayNameNote,
      );
    }
    _untouchedWelcomeId = widget.welcomeNoteId;
    final ids = _rowNoteIds;
    _workspace = EditorWorkspace(widget.store);
    final saved = _workspace.load(availableNoteIds: ids);
    _workspace.dropPickedOffDay(widget.notes.pinnedNoteIds.contains);
    // The first launch of a day shows today; a launch later the same day comes
    // back to the day it was left on. The note Settings opens on, where one
    // is set, comes forward on its own day, as a note opened from the list
    // does; and with nothing saved yet, the note last opened or edited.
    if (_workspace.startDay(WritingStreak.dayOf(_todayShown)) ||
        _workspace.shownDay == null) {
      _showRowOf(_todayShown, picked: true);
    }
    final opening = widget.prefs.resolveOpeningNoteId(ids);
    final tapped = widget.openingNoteId;
    final launch = tapped != null && ids.contains(tapped)
        ? tapped
        : widget.prefs.defaultNoteId ??
              (saved ? null : opening ?? widget.notes.lastEditedNote?.id);
    if (launch != null && ids.contains(launch)) {
      _showDayOf(launch);
      _workspace.open(launch);
      if (launch == tapped) _phonePageOpen = true;
    }
    _watchMidnight();
    _zoneLook = Timer.periodic(
      const Duration(minutes: 1),
      (_) => _lookAtZone(),
    );
    _selectedId = _workspace.selectedNoteId;
    _phoneDayPage = _selectedId == null;
    // Opens on the tab that lists the note it opens on.
    _showTabOf(_selectedId);
    widget.notes.addListener(_onNotesChanged);
    _meetingTranscript.addListener(_onVisit);
    _voicePanel.addListener(_onVisit);
    _onTopWas = widget.prefs.alwaysOnTop;
    widget.prefs.addListener(_onTopChanged);
    _focusModeWas = widget.prefs.focusMode;
    widget.prefs.addListener(_focusModeChanged);
    if (AppPlatform.isDesktop) {
      _lastTouch = widget.notes.now();
      _watchingTouch = true;
      HardwareKeyboard.instance.addHandler(_touchedByKey);
      GestureBinding.instance.pointerRouter.addGlobalRoute(_touchedByPointer);
      _focusTip.countSession();
      EscapeKey.takeLast(_escapeFocusMode);
      HardwareKeyboard.instance.addHandler(_watchWriting);
      Toast.up.addListener(_toastCame);
    }
    for (final reveal in [_railReveal, _rowReveal]) {
      reveal
        ..holds = _somethingOver
        ..addListener(_revealChanged);
    }
    widget.tags?.addListener(_onTopicsChanged);
    widget.folders?.addListener(_onTopicsChanged);
    if (widget.folders case final folders?) {
      folders.addListener(_onFoldersChanged);
      unawaited(
        folders.load().then((_) {
          _foldersRead = true;
          _onFoldersChanged();
        }),
      );
    }
    _picks.addListener(_onPicksChanged);
    widget.account?.noteLimit?.addListener(_onNoteLimitChanged);
    if (widget.account case final account? when account.billing != null) {
      _trialNotice = TrialNotice(
        account: account,
        store: widget.store,
        calm: _calmForTrialNotice,
      )..addListener(_onTrialNotice);
    }
    _checkInOffer = CheckInOffer(
      prefs: widget.prefs.checkIn,
      calm: _calmForCheckInOffer,
    )..addListener(_onTrialNotice);
    HardwareKeyboard.instance.addHandler(_noteKey);
    if (widget.account case final account?) {
      _placesWatch = DevicePlacesWatch(
        account: account,
        contextOf: () => mounted ? context : null,
      )..start();
      _deviceWaiting = account.billing?.deviceWaiting ?? false;
      account.billing?.addListener(_onDeviceWaiting);
    }
    widget.account?.addListener(_offerRecoveryKey);
    widget.account?.addListener(_tellStorageFull);
    widget.account?.addListener(_rememberSignedIn);
    widget.account?.addListener(_followPages);
    _followPages();
    _rememberSignedIn();
    // The system-wide new-note shortcut has already raised the window by the
    // time this runs; the note itself is this page's to make.
    widget.desktopIntegration?.onNewNoteRequested = _createNote;
    widget.desktopIntegration?.onOpenRequested = _returnToWindow;
    widget.desktopIntegration?.window = (
      openNote: _openTaskNote,
      openNewNote: _openNewNote,
      openTasks: () => _showSpace(LibrarySpace.tasks),
      openTask: _openTask,
      openMeeting: _openMeeting,
      openDayEntry: _openDayEntry,
      showMeeting: _showMeeting,
      find: () => unawaited(_openCommandMenu()),
      newTask: _newTask,
      openSettings: _showSettings,
      openSpeechLanguage: () => _showSettings(
        section: SettingsSection.voice,
        reveal: 'voice-language-row',
      ),
      openKeepRunning: () => _showSettings(
        section: SettingsSection.general,
        reveal: 'keep-running-toggle',
      ),
      openMenuBarSettings: () => _showSettings(
        section: SettingsSection.calendars,
        reveal: 'calendars-menu-bar',
      ),
      explainNoteLimit: () => unawaited(_explainNoteLimit(creating: true)),
    );
    // The controller owns the microphone but knows nothing about notes or
    // editors; this is where a finished recording becomes a ref in one.
    widget.recording?.onFinished = _deliverRecording;
    widget.recording?.addListener(_onRecordingChanged);
    widget.reminderTaps?.addListener(_openReminderTap);
    widget.addLinks?.addListener(_addLinkArrived);
    widget.deepLinks?.addListener(_onLinkedPlace);
    // A link can be waiting from before the page was built: the one the app
    // was opened with.
    _onLinkedPlace();
    _reconcileSelection();
    // Keep timers and mascot work behind the first editable frame.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(NotebookCover.ready(context));
      final selected = _selectedId;
      if (selected != null) widget.prefs.lastOpenedNoteId = selected;
      // After the frame, because both paths act on the editor that frame just
      // built. A recovered Android library result wins over replaying the
      // widget's Capture intent, so process recreation cannot open a second
      // camera over the picture the user just chose.
      unawaited(_runInitialImageAndWidgetActions());
      _openReminderTap();
      _addLinkArrived();
      unawaited(_takeShares(sweep: true));
    });
  }

  @override
  void didUpdateWidget(HomePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.meetingNotes != widget.meetingNotes ||
        oldWidget.meetingControl != widget.meetingControl) {
      _unwireMeetings(oldWidget);
      _wireMeetings();
    }
  }

  @override
  void dispose() {
    QuickCapture.stopListening();
    _placesWatch?.stop();
    widget.account?.billing?.removeListener(_onDeviceWaiting);
    NoteDraggable.carrying.removeListener(_onCarrying);
    CalendarDraggable.carrying.removeListener(_onCalendarCarrying);
    widget.reminderTaps?.removeListener(_openReminderTap);
    widget.addLinks?.removeListener(_addLinkArrived);
    unawaited(_meetingLineEdits?.cancel());
    unawaited(_meetingNotesToRead?.cancel());
    unawaited(_meetingNotesToShare?.cancel());
    unawaited(_wentOff?.cancel());
    _unwireMeetings(widget);
    _meetingTranscript.dispose();
    _meetingLineSight.dispose();
    _voicePanel.dispose();
    if (_visitEscapes) EscapeKey.releaseLast(_escapeVisit);
    widget.deepLinks?.removeListener(_onLinkedPlace);
    _tasksScroll.dispose();
    _writingBack?.cancel();
    widget.account?.sync?.leaveNote(_selectedId);
    _namer?.dispose();
    _saveStatus.dispose();
    FocusManager.instance.removeListener(_syncStatusBar);
    FocusManager.instance.removeListener(_endReading);
    WindowChrome.fullScreen.removeListener(_onFullScreen);
    if (_statusBarHidden) unawaited(StatusBar.setHidden(false));
    WidgetsBinding.instance.removeObserver(this);
    FullScreenMedia.changes.removeListener(_onFullScreenMedia);
    widget.notes.removeListener(_onNotesChanged);
    widget.prefs.removeListener(_onTopChanged);
    widget.prefs.removeListener(_focusModeChanged);
    EscapeKey.releaseLast(_escapeFocusMode);
    HardwareKeyboard.instance.removeHandler(_watchWriting);
    if (_watchingTouch) {
      HardwareKeyboard.instance.removeHandler(_touchedByKey);
      GestureBinding.instance.pointerRouter.removeGlobalRoute(
        _touchedByPointer,
      );
    }
    Toast.up.removeListener(_toastCame);
    _focusTipWait?.cancel();
    _pressWithFocus?.cancel();
    _railReveal.dispose();
    _rowReveal.dispose();
    widget.folders?.removeListener(_onFoldersChanged);
    widget.tags?.removeListener(_onTopicsChanged);
    widget.folders?.removeListener(_onTopicsChanged);
    widget.account?.noteLimit?.removeListener(_onNoteLimitChanged);
    HardwareKeyboard.instance.removeHandler(_noteKey);
    _trialNotice?.dispose();
    _checkInOffer?.dispose();
    _dayCall?.dispose();
    widget.account?.removeListener(_offerRecoveryKey);
    widget.account?.removeListener(_rememberSignedIn);
    widget.account?.removeListener(_tellStorageFull);
    widget.account?.removeListener(_followPages);
    widget.desktopIntegration?.onNewNoteRequested = null;
    widget.desktopIntegration?.onOpenRequested = null;
    widget.desktopIntegration?.window = null;
    _midnight?.cancel();
    _zoneLook?.cancel();
    _desktopShortcutFocus.dispose();
    _newFolder.dispose();
    _sidebar.dispose();
    _kapyAi?.removeListener(_onKapyAi);
    if (_kapyAi?.periods == _readPeriod) _kapyAi?.periods = null;
    if (_kapyAi?.meetings == _meetingBrief) _kapyAi?.meetings = null;
    if (_kapyAi?.host == _kapyHost) _kapyAi?.host = null;
    _kapyPanel.removeListener(_onKapyPanel);
    widget.callNavigation?.detach();
    widget.meetingControl?.pageCovered.value = false;
    _shares.arrivals.removeListener(_onShareArrived);
    _shares.openings.removeListener(_onShareOpening);
    _shareWait?.cancel();
    _shareCopying?.cancel();
    _shareCoverEntry?.remove();
    _calendarMemory.removeListener(_onCalendarPanel);
    _kapyPanel.dispose();
    _barAsides.dispose();
    _calendarMemory.dispose();
    if (widget.calendarTimes == null) {
      (_calendarTimes as KeptCalendarTimes).dispose();
    }
    _dictation?.dispose();
    _taskNotePanel.dispose();
    _recapFolds.dispose();
    _pageSteps.dispose();
    _taskSteps.dispose();
    _taskAddFocus.dispose();
    _sheetTaskAddFocus.dispose();
    _taskWords.dispose();
    _findWords.dispose();
    _taskController?.dispose();
    _picks.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _syncStatusBar();
    if (_hiddenMode &&
        _hiddenSystemUiDepth == 0 &&
        state != AppLifecycleState.resumed) {
      _leaveHiddenNotes();
    }
    if (state == AppLifecycleState.resumed) {
      _kapyAi?.checkTalk();
      unawaited(_callFeedback.retry());
      _kapyAi?.talk?.cameBack();
      if (AppPlatform.isDesktop) {
        _windowBack();
      } else {
        _beginOpenSession();
        _startNewDay();
      }
      _watchMidnight();
      // A widget tapped while the app was already running. The platform has
      // been holding that fact since the intent or the URL arrived, and gives
      // it up once, to whoever asks first — so asking on every resume costs
      // an ordinary resume one unanswered question and nothing else.
      unawaited(_runWidgetActions(QuickCapture.launchIntent()));
      unawaited(_takeShares());
    } else {
      _namer?.left(_selectedId);
    }
  }

  @override
  void didChangeMetrics() {
    _syncStatusBar();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _coverPage();
    });
    _releaseHeldLayout();
    final layout = _windowLayout;
    if (mounted && layout != _layoutWas) {
      final was = _layoutWas;
      _layoutWas = layout;
      _layoutChanged(was, layout);
    }
    // A list opened over the page stays open as the window widens, beside the
    // page now that there is room for it.
    if (mounted && _listOverlaid && _listFits) {
      setState(() => _listOverlaid = false);
      if (!widget.prefs.sidebarVisible) widget.prefs.toggleSidebar();
    }
    // A phone shows only the focused pane's note. An empty pane has none, so
    // focus a pane that does rather than show nothing at all.
    if (mounted &&
        !_ownPage &&
        _touchLayout &&
        _workspace.selectedNoteId == null) {
      final filled = _workspace.panes.indexWhere((pane) => pane.noteId != null);
      final previous = _selectedId;
      if (filled >= 0 && _workspace.activate(filled)) {
        setState(() => _adoptWorkspaceSelection(previous));
      }
    }
  }

  /// The layout the window had when its metrics last changed.
  late WindowLayout _layoutWas;

  /// What a foldable keeps as it opens and folds, every part being the same
  /// one (Duo, p-E-0, unfold a to d). Opened, the list is shown beside the
  /// note; the note keeps its editor and caret, and the keyboard comes up
  /// only if it was up; and Kapy AI's chat moves from its sheet to the panel.
  /// Folded, a note being typed in stays on screen with its keyboard, and the
  /// panel's chat goes back to a sheet. A sheet such as Settings stays open
  /// on the same page, centred or at the foot by the width it has.
  void _layoutChanged(WindowLayout was, WindowLayout now) {
    final writing = _phoneEditorKey.currentState?.writing ?? false;
    final asking = _kapyPanel.composerFocus.hasFocus;
    _folding = true;
    WidgetsBinding.instance.addPostFrameCallback((_) => _folding = false);
    if (writing) _keepWriting();
    if (asking) _keepAsking();
    if (now == WindowLayout.regular) {
      _liftKapySheet();
      setState(() => _regularListShown = true);
      return;
    }
    if (was != WindowLayout.regular || now != WindowLayout.phone) return;
    if (writing && !_phonePageOpen) setState(() => _phonePageOpen = true);
    final ai = _kapyAiOn ? _kapyAi : null;
    if (ai == null || !_kapyPanel.isOpen) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _kapySheet != null || !_kapyPanel.isOpen) return;
      if (_windowLayout != WindowLayout.phone) return;
      _showKapySheet(ai, rest: _kapyPanel.onScreen != null);
    });
  }

  /// Gives the caret back to the note being typed in when a fold lets it go.
  /// On a Duo the app moves to the other screen, and the keyboard's
  /// connection can close on the way, which takes the caret out of the note
  /// a moment after the frame that changed the layout.
  void _keepWriting() {
    void back() {
      final editor = _phoneEditorKey.currentState;
      if (mounted && editor != null && !editor.writing) editor.focusHere();
    }

    WidgetsBinding.instance.addPostFrameCallback((_) => back());
    _writingBack?.cancel();
    _writingBack = Timer(const Duration(milliseconds: 600), back);
  }

  Timer? _writingBack;

  /// Gives the keyboard back to Kapy AI's composer when a fold moves a
  /// question being typed from the sheet to the panel or back. The sheet
  /// going hands focus back to the note under it, and the sheet coming is
  /// shown a frame after the fold.
  void _keepAsking() {
    void back() {
      if (mounted && _kapyPanel.isOpen) _kapyPanel.composerFocus.requestFocus();
    }

    WidgetsBinding.instance.addPostFrameCallback(
      (_) => WidgetsBinding.instance.addPostFrameCallback((_) => back()),
    );
  }

  /// Whether this frame is a fold's or an unfold's, whose pages come and go
  /// on the phone's navigator at once: the note's page in particular, whose
  /// editor is the one beside the list and must not slide away as a copy.
  bool _folding = false;

  /// Today, as the list and the week show it.
  DateTime get _todayShown =>
      dayShown(widget.notes.now(), widget.prefs.displayTime);

  /// The day whose tabs are on screen, which the week lights.
  DateTime get _shownDate {
    final day = _workspace.shownDay;
    if (day == null) return _todayShown;
    final at = DateTime.utc(1970).add(Duration(days: day));
    return DateTime(at.year, at.month, at.day);
  }

  /// Puts [day]'s tabs on screen as they were left. A day [picked], in the
  /// week, its month or on launch, opens its notes, earliest started first
  /// and the one edited last in front, on its first visit or with no tab of
  /// its own left; with none, its own page. A note's day, shown for the
  /// note, opens no other note and leaves behind the tabs only a pick
  /// opened. The list stops marking a day picked before. Returns whether
  /// anything moved.
  bool _showRowOf(DateTime day, {bool picked = false}) {
    List<Note>? onDay;
    List<Note> notes() => onDay ??= _listedOn(day);
    final moved = _workspace.showDay(
      WritingStreak.dayOf(day),
      notes: picked ? () => [for (final note in notes()) note.id] : null,
      front: () => notes()
          .fold<Note?>(
            null,
            (last, note) =>
                last == null || note.updatedAt.isAfter(last.updatedAt)
                ? note
                : last,
          )
          ?.id,
    );
    if (moved && _pickedDay != day) _pickedDay = null;
    if (picked) {
      _dayChosen = day;
    } else if (moved && _dayChosen != day) {
      _dayChosen = null;
    }
    return moved;
  }

  /// Shows the tabs of the day [id] sits under in the list, for it to open
  /// there alone: the day's other notes stay shut, and tabs only the day's
  /// pick opened stay behind. Nothing moves where it is open on the day
  /// shown already or an empty pane in front waits for it.
  void _showDayOf(String id) {
    final note = widget.notes.byId(id);
    if (note == null || _workspace.tabOf(id) >= 0) return;
    if (_workspace.frontTab != null && _workspace.selectedNoteId == null) {
      return;
    }
    _showRowOf(_dayOfNote(note));
  }

  /// Gives [id], a note just made, the day shown, where that isn't today: it
  /// is written on the day picked. On a computer only a day the person
  /// picked, in the week or its month ([_dayChosen]): a day shown because a
  /// note of it was opened is no pick, and the note is today's.
  void _writeOnShownDay(String id) {
    if (widget.days == null) return;
    final day = _shownDate;
    if (day != _todayShown && (!AppPlatform.isDesktop || day == _dayChosen)) {
      widget.days?.startOn(id, day);
    }
  }

  /// Coming back to the app on a day after the one it last started on does
  /// what a launch does: today's notes, or today's own page, come on screen,
  /// and yesterday's tabs stay in yesterday's row. The note Settings opens on
  /// comes forward as it does on launch, and pinned tabs stay first. Nothing
  /// moves while a recording runs, which holds the switch for the next time
  /// the app comes back, or on a page that shows no tabs; and nobody who
  /// stays in the app across midnight is moved, since only coming back
  /// starts the day. On a computer, coming back is from out of sight, or to
  /// a window nobody touched for an hour, never a plain switch from another
  /// app ([_windowBack]).
  ///
  /// A phone never puts away a note left on screen: the day waits for Back
  /// or a new note ([_startHeldDay]). With no note on screen it comes back
  /// to the list, not to an empty page.
  void _startNewDay({bool held = false}) {
    final today = _todayShown;
    final day = WritingStreak.dayOf(today);
    if (_ownPage ||
        (widget.recording?.isRecording ?? false) ||
        !_workspace.startsNewDay(day)) {
      return;
    }
    if (!held &&
        _onPhone &&
        _phonePageOpen &&
        _shownNote(_selectedId) != null) {
      _newDayHeld = true;
      return;
    }
    _newDayHeld = false;
    final toList = !held && _onPhone;
    _changeTabs(_workspace.openNoteIds, () {
      _workspace.startDay(day);
      var moved = _showRowOf(today, picked: true);
      _phoneDayPage = _workspace.selectedNoteId == null;
      final launch = widget.prefs.defaultNoteId;
      if (launch != null && _rowNoteIds.contains(launch)) {
        _showDayOf(launch);
        moved = _workspace.open(launch) || moved;
      }
      return moved;
    }, focus: false);
    if (toList) _closePhonePage();
  }

  /// Whether a phone's new day waits for the note left on screen to go.
  bool _newDayHeld = false;

  /// Starts the day a phone held for the note on screen, as Back takes the
  /// note away or a new note is made, which then goes on today.
  void _startHeldDay() {
    if (_newDayHeld) _startNewDay(held: true);
  }

  /// Rebuilds at midnight, which is when the week's today moves on. The
  /// notes on screen stay where they are.
  Timer? _midnight;

  void _watchMidnight() {
    _midnight?.cancel();
    _midnight = Timer(
      untilNextDay(widget.prefs.displayTime(widget.notes.now())),
      () {
        if (!mounted) return;
        setState(() {});
        _watchMidnight();
      },
    );
  }

  /// The device's time zone as last seen, looked at each minute, so the
  /// times beside notes and the coming midnight follow a change of zone
  /// without a restart.
  String _zoneSeen = AppTimeZones.deviceZone();
  Timer? _zoneLook;

  void _lookAtZone() {
    final zone = AppTimeZones.deviceZone();
    if (zone == _zoneSeen || !mounted) return;
    _zoneSeen = zone;
    setState(() {});
    _watchMidnight();
  }

  /// On a computer: the last key or pointer press in the window, on the
  /// notes' clock, and how many there have been, while [_watchingTouch].
  bool _watchingTouch = false;
  DateTime _lastTouch = DateTime.fromMillisecondsSinceEpoch(0);
  int _touches = 0;
  Timer? _pressWithFocus;

  /// How long a computer's window must go untouched before getting the
  /// focus back counts as coming back to it, which may start a new day.
  static const untouchedForNewDay = Duration(hours: 1);

  bool _touchedByKey(KeyEvent event) {
    if (event is KeyDownEvent) _touched();
    return false;
  }

  void _touchedByPointer(PointerEvent event) {
    if (event is PointerDownEvent) _touched();
  }

  void _touched() {
    _lastTouch = widget.notes.now();
    _touches++;
  }

  /// A computer's window became the one in front, from another app or from
  /// behind other windows: nothing in it moves, unless it went untouched for
  /// an hour, when a new day may start as it would on coming back. Coming
  /// back from out of sight is [_returnToWindow]'s, which the window manager
  /// reports. A press that comes with the focus, as a click into the window
  /// does, lands on what the person saw, so the tabs stay as they are.
  void _windowBack() {
    final untouched = widget.notes.now().difference(_lastTouch);
    if (untouched < untouchedForNewDay) return;
    final touches = _touches;
    _pressWithFocus?.cancel();
    _pressWithFocus = Timer(HomePage.pressWithFocus, () {
      if (mounted && _touches == touches) _startNewDay();
    });
  }

  /// Coming back to a computer's window from out of sight: from minimised
  /// or hidden, or called up by the shortcut or the tray. On a later day
  /// today's tabs come up, as on a launch. Whatever had the keyboard keeps
  /// it; the note in front takes it only when nothing had it, with its caret
  /// where it was. Nothing is appended and nothing scrolls to the end: that
  /// is a launch's, which still opens ready to type.
  void _returnToWindow() {
    _pressWithFocus?.cancel();
    _startNewDay();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final focus = FocusManager.instance.primaryFocus;
      if (focus != null && focus is! FocusScopeNode) return;
      if (_selectedId != null && _selectedId == _untouchedWelcomeId) return;
      if (_selectedId != null && _selectedId == _readingNoteId) return;
      if (!_readyToTypeOnOpen ||
          _readingDay ||
          _editorFocusSuppressed ||
          ModalRoute.of(context)?.isCurrent == false) {
        return;
      }
      _selectedEditor?.focusHere();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _beginOpenSession() {
    _afterRecordingLeaves(const {}, () {
      // A welcome note nobody has typed into yet is there to be read.
      // Appending a dated line to it and dropping the cursor underneath is
      // the opposite of that, and on a phone it would raise a keyboard over
      // the half that explains itself.
      if (_selectedId != null && _selectedId == _untouchedWelcomeId) return;
      if (_selectedId != null && _selectedId == _readingNoteId) return;
      if (!_readyToTypeOnOpen ||
          _readingDay ||
          _editorFocusSuppressed ||
          _openSessionScheduled) {
        return;
      }
      _openSessionScheduled = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _openSessionScheduled = false;
        if (!mounted ||
            _readingDay ||
            _editorFocusSuppressed ||
            ModalRoute.of(context)?.isCurrent == false) {
          return;
        }
        // Coming back to the app on the same day is coming back to the middle
        // of something. Take the focus, and leave the caret where it is.
        final id = _selectedId;
        if (id != null && id == _readingNoteId) return;
        if (id != null && widget.prefs.caretIn(id) != null) {
          _selectedEditor?.focusHere();
          return;
        }
        _selectedEditor?.beginAppendSession();
      });
      // An idle app draws no frame of its own to run that in.
      WidgetsBinding.instance.ensureVisualUpdate();
    });
  }

  /// The half of a widget tap that is not the note it opened.
  ///
  /// The note is already chosen and on screen: Write wanted nothing more than
  /// that. Capture and Dictate are each one thing done *in* that note, and on
  /// a tap that arrives while the app is already open that note is simply the
  /// one being read — the same note the widget would have opened.
  Future<void> _runWidgetAction(LaunchIntent intent) async {
    if (!mounted ||
        intent == LaunchIntent.open ||
        intent == LaunchIntent.share) {
      return;
    }
    if (intent == LaunchIntent.recording) {
      return _showNoteFromOutside(widget.recording?.session?.noteId);
    }
    if (intent == LaunchIntent.noiseRemoved) {
      return _showNoteFromOutside(QuickCapture.takeNoiseNote());
    }
    final uncovered = await _uncoverPage();
    if (!mounted) return;
    if (!uncovered) {
      // What stays over the page keeps the person on it. An action would
      // only run out of sight behind it, so it says to tap again once it is
      // done; Write puts the note behind it, and leaves the keyboard where
      // it is.
      if (intent.againName case final name?) {
        Toast.show(context, 'Finish this first, then tap $name again');
        return;
      }
      if (_selectedId == null) {
        if (_noteToCarryOn() case final last?) {
          _select(last.id, focusEditor: false);
        }
      }
      _showPageFromOutside();
      return;
    }
    if (intent.skipsBlankNote) {
      await _runShortcut(intent);
      return;
    }
    if (Onboarding.holdsOnlyWelcome(widget.notes)) {
      _createNoteNow();
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
    } else if (_selectedId == null) {
      // A new day opens on its own page, with no note in front, until
      // something is written on it. The tap carries on the last note all the
      // same, as it does on any other day.
      _openLastNote();
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
    }
    _showPageFromOutside();
    switch (intent) {
      case LaunchIntent.continueWriting:
        if (_onPhone) _writeAtEndOfSelected();
      case LaunchIntent.open:
      case LaunchIntent.recording:
      case LaunchIntent.noiseRemoved:
      case LaunchIntent.share:
      case LaunchIntent.call:
      case LaunchIntent.newNote:
      case LaunchIntent.newVoiceNote:
      case LaunchIntent.newTask:
      case LaunchIntent.takePhoto:
        return;
      case LaunchIntent.capture:
        await _takePhotoOrVideo();
      case LaunchIntent.dictate:
        await _startVoiceRecording();
    }
  }

  /// A shortcut that does not carry on the last note: a new note, a task, a
  /// photo, or a talk. The page is already uncovered.
  Future<void> _runShortcut(LaunchIntent intent) async {
    switch (intent) {
      case LaunchIntent.call:
        await _startCallFromShortcut();
      case LaunchIntent.newNote:
        _createNote();
      case LaunchIntent.newVoiceNote:
        if (!_createNote()) return;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) unawaited(_startVoiceRecording());
        });
      case LaunchIntent.newTask:
        if (_taskController == null) {
          Toast.show(context, 'Tasks aren’t here');
          return;
        }
        _newTask();
      case LaunchIntent.takePhoto:
        if (!_createNote()) return;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) unawaited(_takePhotoOrVideo());
        });
      case LaunchIntent.open:
      case LaunchIntent.continueWriting:
      case LaunchIntent.dictate:
      case LaunchIntent.capture:
      case LaunchIntent.recording:
      case LaunchIntent.noiseRemoved:
      case LaunchIntent.share:
        return;
    }
  }

  /// Call Kapy from a widget, a shortcut or a tile. Waits until who is signed
  /// in is known, then starts the talk the Call button would, or says what
  /// that button would say when it is not there.
  Future<void> _startCallFromShortcut() async {
    await _accountRead();
    if (!mounted) return;
    final ai = _kapyAi;
    if (_signedOut ||
        ai == null ||
        !ai.enabled ||
        !platformTalks ||
        !ai.talkOffered) {
      Toast.show(
        context,
        _signedOut ? 'Sign in to talk with Kapy' : 'Talking isn’t ready yet',
      );
      return;
    }
    await _startTalk(ai, _kapyNoteOnScreen);
  }

  /// Takes away Settings, or any sheet or dialog left open over the page when
  /// the app went behind: a widget tap is for the note, and one left on top
  /// would keep Write from it and record Dictate out of sight. Returns
  /// whether the page is uncovered.
  ///
  /// It stops at anything the person could not close themselves, as the
  /// first-run steps and the recovery key's dialogs are built, and at
  /// anything they are typing in, which closing would throw away.
  Future<bool> _uncoverPage() async => await _routeLeftOverPage() == null;

  /// Whether [route] was built not to be closed from outside, or holds the
  /// text field being typed in, with something typed.
  bool _staysOverPage(Route<dynamic> route) {
    if (route.popDisposition == RoutePopDisposition.doNotPop &&
        route.settings.name != settingsRouteName) {
      return true;
    }
    if (route is PopupRoute && !route.barrierDismissible) return true;
    final focused = FocusManager.instance.primaryFocus?.context;
    if (focused == null || !focused.mounted) return false;
    if (ModalRoute.of(focused) != route) return false;
    final field =
        focused is StatefulElement && focused.state is EditableTextState
        ? focused.state as EditableTextState
        : focused.findAncestorStateOfType<EditableTextState>();
    return field != null && field.textEditingValue.text.isNotEmpty;
  }

  /// The note a widget tap carries on, or null when it starts one.
  Note? _noteToCarryOn() {
    final ids = widget.notes.notes.map((note) => note.id);
    return QuickCapture.continuing(
      widget.notes,
      target: widget.notes.byId(widget.prefs.resolveOpeningNoteId(ids)),
    );
  }

  /// The note a widget tap carries on, opened, or a new one where there is
  /// none to carry on.
  void _openLastNote() {
    if (_noteToCarryOn() case final last?) {
      _select(last.id, focusEditor: false);
    } else {
      _createNoteNow();
    }
  }

  /// Write's half of a widget tap on a phone, whose page may open with the
  /// keyboard down: a new session at the end of the note on screen.
  void _writeAtEndOfSelected() {
    if (_editorFocusSuppressed) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_editorFocusSuppressed) {
        _selectedEditor?.beginAppendSession();
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  /// A tap on a notification or the Live Activity: the note being recorded
  /// into, or the one whose noise was removed, on screen. Never a hidden note
  /// from outside Hidden Notes, which only their own gate opens; the app
  /// simply comes back as it was.
  void _showNoteFromOutside(String? id) {
    _listReveal = id;
    final note = id == null ? null : widget.notes.byId(id);
    if (id == null ||
        note == null ||
        note.isTrashed ||
        (note.isHidden && !_hiddenMode)) {
      return;
    }
    if (id != _selectedId) _select(id, focusEditor: false);
    _showPageFromOutside();
  }

  /// Shows the note open on its page, as a widget or a recording's
  /// notification opens it from outside the lists. On a phone that page is
  /// over Home, which Back goes to, unless only the list on screen holds the
  /// note, as Hidden Notes holds a hidden one.
  void _showPageFromOutside() {
    if (_touchLayout &&
        _phoneLevel != null &&
        _asPhoneRoot(() => _shownNote(_selectedId)) != null) {
      _showSpace(LibrarySpace.notes);
    }
    if (!_phonePageOpen) setState(() => _phonePageOpen = true);
  }

  /// Runs the action [intent] names, then one whose answer missed the
  /// launch's deadline, once that answer arrives.
  Future<void> _runWidgetActions(Future<LaunchIntent> intent) async {
    await _runWidgetAction(await intent);
    await _runWidgetAction(await QuickCapture.lateIntent());
  }

  Future<void> _runInitialImageAndWidgetActions() async {
    final interruptedSelection = await _recoverInterruptedImageSelection();
    if (!mounted || interruptedSelection) return;
    await _runWidgetActions(Future.value(widget.launchIntent));
  }

  ShareInbox get _shares => ShareInbox.instance;

  /// Whether shares are being taken now, so that a launch, a resume and the
  /// platform's word that one arrived take each share once between them.
  bool _takingShares = false;

  /// Whether a share arrived, or the app came back, while shares were being
  /// looked for: the look under way may have listed the inbox before that
  /// share was whole in it, so it looks once more before it ends.
  bool _lookForSharesAgain = false;

  /// Whether a share that started the app still hides the page on a phone,
  /// under Kapy AI's colour, until Kapy AI comes up over it at once: the
  /// person goes from the app they shared from to Kapy AI, with no note or
  /// list between.
  late bool _shareCover = widget.launchIntent == LaunchIntent.share;

  /// How long the cover waits for a share that started the app, which
  /// Android may still be copying as Dart starts, before the page shows.
  static const _shareCopyWait = Duration(seconds: 3);
  Timer? _shareCopying;

  /// Takes the cover away, as Kapy AI comes up or once nothing will.
  void _uncoverShare() {
    _shareCopying?.cancel();
    _shareCoverEntry?.remove();
    _shareCoverEntry = null;
    if (!_shareCover) return;
    _shareCover = false;
    if (mounted) setState(() {});
  }

  /// Looks again for a page to put a share on, while something the person
  /// must finish first is over it.
  Timer? _shareWait;

  /// The Share extension's Ask Kapy or Add to Notes bringing the app back to
  /// the front: the page is covered, as for a share that started the app,
  /// until Kapy AI or the note picker comes up over it, so no note and no
  /// keyboard show before them. Should nothing come, the page shows after
  /// as long as a share that started the app is waited for.
  ///
  /// The page isn't in the Stack a share that started the app builds it in,
  /// so the cover goes over it in the navigator's overlay instead, which
  /// keeps it on top of every route: Kapy AI and the picker take it away
  /// in the same frame they come up.
  void _onShareOpening() {
    if (!mounted || _shareCover || _windowLayout != WindowLayout.phone) return;
    final overlay = Navigator.of(context).overlay;
    if (overlay == null) return;
    _shareCover = true;
    final entry = OverlayEntry(
      builder: (context) => ColoredBox(
        key: const ValueKey('share-cover'),
        color: context.palette.sidebarBackground,
      ),
    );
    _shareCoverEntry = entry;
    overlay.insert(entry);
    _shareCopying?.cancel();
    _shareCopying = Timer(_shareCopyWait, _uncoverShare);
  }

  /// The cover [_onShareOpening] put over the page, while it is there.
  OverlayEntry? _shareCoverEntry;

  /// A share that came in while the app is in front. One that comes in
  /// while Kapy Notes runs behind another app, as Android passes a share on
  /// or the Share extension leaves one, waits for the app to come back:
  /// opened before then, Kapy AI's field would get the caret but never the
  /// keyboard, and it would close what the person left open.
  void _onShareArrived() {
    final state = WidgetsBinding.instance.lifecycleState;
    if (state != null && state != AppLifecycleState.resumed) return;
    unawaited(_takeShares());
  }

  /// Takes the photos, videos and audio other apps shared and opens Kapy AI
  /// on a new question with them, once nothing the person must finish
  /// first, as the first-run steps or a dialog with something typed, is
  /// over the page. Until then they wait, and are looked for each second.
  /// [sweep], on a launch, clears away shares kept too long.
  Future<void> _takeShares({bool sweep = false}) async {
    if (!mounted) return;
    if (_takingShares) {
      _lookForSharesAgain = true;
      return;
    }
    _takingShares = true;
    var settled = false;
    try {
      if (sweep) await _shares.sweep();
      do {
        _lookForSharesAgain = false;
        while (mounted && await _shares.hasWaiting) {
          if (!mounted) return;
          if (!await _readyForShare()) {
            settled = true;
            _waitToTakeShares();
            return;
          }
          final batch = await _shares.take();
          if (batch == null) return;
          if (!mounted) return;
          settled = true;
          try {
            await _receiveShared(batch.items);
          } finally {
            await batch.done();
          }
        }
      } while (_lookForSharesAgain && mounted);
    } finally {
      _takingShares = false;
      // Nothing yet from a share that started the app: Android may still be
      // copying it, and its arrival takes the cover away with Kapy AI.
      if (settled || !_shareCover || !mounted) {
        _uncoverShare();
      } else {
        _shareCopying ??= Timer(_shareCopyWait, _uncoverShare);
      }
    }
  }

  void _waitToTakeShares() {
    _shareWait?.cancel();
    final state = WidgetsBinding.instance.lifecycleState;
    if (state != null && state != AppLifecycleState.resumed) return;
    _shareWait = Timer(const Duration(seconds: 1), () {
      if (mounted) unawaited(_takeShares());
    });
  }

  /// Whether a share can be put on screen: Kapy AI's sheet is already up,
  /// or the page is uncovered as a widget tap uncovers it.
  Future<bool> _readyForShare() async {
    if (_kapySheet?.isCurrent ?? false) return true;
    return _uncoverPage();
  }

  /// What other apps shared, on a new question in Kapy AI, or, chosen with
  /// Add to Notes or with Kapy AI switched off, into the note the person
  /// picks, with any words written for Kapy AI above the files. Text and
  /// links go to Kapy AI as a file of their words, and into a note as the
  /// person's own words, read as a paste is. Builds made without Kapy AI
  /// take nothing.
  Future<void> _receiveShared(SharedItems items) async {
    final ai = _kapyAi;
    if (ai == null) return;
    final shared = await readSharedWords(
      items.texts,
      markdown: widget.prefs.markdownEnabled,
    );
    if (!mounted) return;
    final words = items.words;
    if (shared == null &&
        items.files.isEmpty &&
        words == null &&
        items.over == 0 &&
        items.unread == 0 &&
        items.tooBig.isEmpty) {
      _uncoverShare();
      Toast.show(context, 'Couldn’t add what you shared', isError: true);
      return;
    }
    final toNote = !ai.enabled || items.toNote;
    final nothing = items.files.isEmpty && shared == null;
    if (toNote || (nothing && words == null)) {
      // A share that started the app stays covered until the picker is up
      // over the page.
      if (nothing) _uncoverShare();
      // Words with nothing to go with them aren't lost either: they are
      // copied, for the person to paste.
      final copied = nothing && words != null;
      if (copied) await Clipboard.setData(ClipboardData(text: words));
      if (!mounted) return;
      _sayWhatShareLeft(
        ai,
        items,
        over: items.over,
        question: !toNote,
        copied: copied,
        cut: shared?.cut ?? false,
      );
      if (!nothing) {
        await _addSharedToNote(items.files, words: words, shared: shared);
      }
      return;
    }
    final written = shared == null ? null : await _sharedWordsFile(shared);
    if (!mounted) return;
    final files = [?written, ...items.files];
    try {
      await _openKapyAiWithFiles(files, words: items.words);
    } finally {
      if (written != null) unawaited(_deleteSharedWordsFile(written));
    }
    if (!mounted) return;
    final past = files.length - KapyAttachment.perQuestion;
    _sayWhatShareLeft(
      ai,
      items,
      over: items.over + (past > 0 ? past : 0),
      cut: shared?.cut ?? false,
    );
  }

  /// Words other apps shared, by the hash of the file of them handed to
  /// Kapy AI: Add to a note and New note put these words in a note, as Add
  /// to Notes does, rather than the file. The latest few are kept.
  final Map<String, SharedWords> _sharedWords = {};

  /// [shared] as a file for Kapy AI's composer, named for them, which it
  /// reads by its text, as any text file attached. Nothing is sent until
  /// the person asks.
  Future<XFile?> _sharedWordsFile(SharedWords shared) async {
    final bytes = Uint8List.fromList(utf8.encode(shared.words));
    try {
      final dir = await Directory.systemTemp.createTemp('kapy-shared-');
      final name = sanitizeFileName('${shared.name.replaceAll('/', '-')}.txt');
      final file = File('${dir.path}${Platform.pathSeparator}$name');
      await file.writeAsBytes(bytes, flush: true);
      _sharedWords.remove(BlobStore.hashOf(bytes));
      _sharedWords[BlobStore.hashOf(bytes)] = shared;
      while (_sharedWords.length > KapyAttachment.perQuestion) {
        _sharedWords.remove(_sharedWords.keys.first);
      }
      return XFile(file.path, mimeType: 'text/plain', name: name);
    } on FileSystemException catch (error) {
      debugPrint(
        'KapyNotes: shared words could not be kept: ${error.osError?.errorCode}',
      );
      return null;
    }
  }

  Future<void> _deleteSharedWordsFile(XFile file) async {
    try {
      await File(file.path).parent.delete(recursive: true);
    } on FileSystemException {
      // The system clears its temporary folder in time.
    }
  }

  /// Says which of what was shared didn't come in, [over] of it past what
  /// one [question] (or one share) takes.
  void _sayWhatShareLeft(
    KapyAi ai,
    SharedItems items, {
    required int over,
    bool question = true,
    bool copied = false,
    bool cut = false,
  }) {
    final left = over == 1 ? '1 was' : '$over were';
    final refusals = [
      if (over > 0)
        question
            ? 'A question takes up to ${KapyAttachment.perQuestion} files, so '
                  '$left left out.'
            : 'Up to ${KapyAttachment.perQuestion} files can be shared at '
                  'once, so $left left out.',
      if (items.tooBig.isNotEmpty)
        '“${_clipShared(items.tooBig.first)}” is too big. Files can be up to '
            '${kapyAttachmentMaxBytes(pro: ai.isPro) ~/ (1024 * 1024)} MB.',
      if (items.unread > 0)
        items.unread == 1
            ? '1 file couldn’t be read.'
            : '${items.unread} files couldn’t be read.',
      if (items.unreadText) 'The text couldn’t be read.',
      if (cut) 'The text was too long, so only its start was kept.',
      if (copied) 'What you wrote is copied.',
    ];
    if (refusals.isEmpty) return;
    Toast.show(
      context,
      refusals.take(2).join(' '),
      icon: KapyIcons.attachFileRounded,
    );
  }

  /// The results key: hides or shows every result. Hidden, nothing on the
  /// page says where they went, so a toast does, with the way back. Shown
  /// again by the key, the toast's offer is done, and goes.
  void _toggleResults() {
    widget.prefs.toggleResults();
    if (widget.prefs.resultsVisible) return Toast.withdraw(_showResults);
    Toast.show(
      context,
      'Results hidden',
      action: 'Show',
      onAction: _showResults,
    );
  }

  void _showResults() => widget.prefs.resultsVisible = true;

  /// With Kapy AI switched off, what was shared goes into a note, as the
  /// quick option Add to a note puts it, with the words [shared] before
  /// the files.
  Future<void> _addSharedToNote(
    List<XFile> files, {
    String? words,
    SharedWords? shared,
  }) => kapyShareToNote(
    context,
    kapyAi: _kapyAi!,
    files: files,
    withWords: shared != null,
    source: _kapyNoteSource,
    put: (files, {into}) =>
        _putKapyFiles(files, into: into, words: words, shared: [?shared]),
    onOpen: _openKapySource,
    onPicking: _uncoverShare,
  );

  static String _clipShared(String name) =>
      name.length <= 40 ? name : '${name.substring(0, 39)}…';

  Future<List<XFile>> _acquireImages(
    BuildContext context,
    String noteId,
  ) async {
    final protectsHiddenSession =
        _hiddenMode && (widget.notes.byId(noteId)?.isHidden ?? false);
    if (protectsHiddenSession) _hiddenSystemUiDepth++;
    try {
      final override = widget.imageAcquirer;
      if (override != null) return await override(context);
      if (!AppPlatform.isAndroid) return await pickNoteImages();
      return await _pickImagesOnAndroid(noteId, pickExistingImageFiles);
    } finally {
      if (protectsHiddenSession) _hiddenSystemUiDepth--;
    }
  }

  /// The phone library with photos and videos together, for the attach
  /// sheet's Photos row.
  Future<List<XFile>> _acquireMedia(String noteId) async {
    final protectsHiddenSession =
        _hiddenMode && (widget.notes.byId(noteId)?.isHidden ?? false);
    if (protectsHiddenSession) _hiddenSystemUiDepth++;
    try {
      if (!AppPlatform.isAndroid) return await pickExistingMedia();
      return await _pickImagesOnAndroid(noteId, pickExistingMedia);
    } finally {
      if (protectsHiddenSession) _hiddenSystemUiDepth--;
    }
  }

  Future<List<XFile>> _acquireVideos(String noteId) async {
    final protectsHiddenSession =
        _hiddenMode && (widget.notes.byId(noteId)?.isHidden ?? false);
    if (protectsHiddenSession) _hiddenSystemUiDepth++;
    try {
      return await acquireNoteVideos();
    } finally {
      if (protectsHiddenSession) _hiddenSystemUiDepth--;
    }
  }

  /// The camera, for the note on screen. What it keeps goes in where the
  /// caret is; closing it keeps nothing, and a note left blank goes as any
  /// does.
  Future<void> _takePhotoOrVideo() async {
    final id = _selectedId;
    final note = id == null ? null : widget.notes.byId(id);
    if (note == null || !_canWriteNote(note)) return;
    final files = await _openCamera(context, note.id);
    if (files.isEmpty || !mounted || _selectedId != id) return;
    await _selectedEditor?.insertDroppedMedia(files);
  }

  /// The camera over [noteId], opened in the mode last used. Returns what the
  /// person kept, or nothing when it was closed.
  Future<List<XFile>> _openCamera(BuildContext context, String noteId) async {
    final note = widget.notes.byId(noteId);
    if (note == null) return const [];
    // Photos leaves the app for the system library, as the pickers do.
    final protectsHiddenSession = _hiddenMode && note.isHidden;
    if (protectsHiddenSession) _hiddenSystemUiDepth++;
    try {
      final override = widget.phoneCameraAcquirer;
      if (override != null) return await override(context);
      return await showNoteCamera(
        context,
        chooseFromLibrary: pickExistingMedia,
        attachmentMaxBytes: _videoAttachmentMaxBytes(note),
        startInVideo: widget.prefs.cameraVideo,
        onVideoChosen: (video) => widget.prefs.cameraVideo = video,
      );
    } finally {
      if (protectsHiddenSession) _hiddenSystemUiDepth--;
    }
  }

  /// The camera window on a Mac or PC. Its first use asks for the camera and
  /// the microphone, and it can send the person to the system's settings or
  /// to a file dialog, so a hidden note's session outlasts the whole window,
  /// as it does the phone camera.
  Future<List<XFile>> _openDesktopCamera(
    BuildContext context,
    Note note,
  ) async {
    final camera = desktopCameraForThisComputer();
    if (camera == null) return const [];
    final protectsHiddenSession =
        _hiddenMode && (widget.notes.byId(note.id)?.isHidden ?? false);
    if (protectsHiddenSession) _hiddenSystemUiDepth++;
    try {
      return await showDesktopCamera(
        context,
        camera: camera,
        attachmentMaxBytes: _videoAttachmentMaxBytes(note),
        chooseFiles: chooseCameraFiles,
        startInVideo: widget.prefs.cameraVideo,
        onVideoChosen: (video) => widget.prefs.cameraVideo = video,
        cameraId: widget.prefs.cameraDevice,
        onCameraChosen: (id) => widget.prefs.cameraDevice = id,
      );
    } finally {
      if (protectsHiddenSession) _hiddenSystemUiDepth--;
    }
  }

  /// The file picker, which leaves the app as the photo pickers do: a hidden
  /// note's session outlasts it, or the picked files would land nowhere.
  Future<List<XFile>> _acquireFiles(String noteId) async {
    final protectsHiddenSession =
        _hiddenMode && (widget.notes.byId(noteId)?.isHidden ?? false);
    if (protectsHiddenSession) _hiddenSystemUiDepth++;
    try {
      return await acquireAttachmentFiles();
    } finally {
      if (protectsHiddenSession) _hiddenSystemUiDepth--;
    }
  }

  /// Remembers the target note only for the moment Android leaves Flutter for
  /// the system photo picker. This durable marker is needed where the
  /// operating system may reclaim the Activity while another one is open.
  Future<List<XFile>> _pickImagesOnAndroid(
    String noteId,
    Future<List<XFile>> Function() pick,
  ) async {
    widget.store.put(_pendingImageNoteKey, noteId);
    await widget.store.flush();
    try {
      return await pick();
    } finally {
      widget.store.put(_pendingImageNoteKey, null);
      unawaited(widget.store.flush());
    }
  }

  /// Returns true when a prior image flow was found, even if it ended without
  /// a usable file. The caller uses that to avoid replaying an old Capture
  /// launch intent after Android reconstructed the activity.
  Future<bool> _recoverInterruptedImageSelection() async {
    if (!AppPlatform.isAndroid) return false;
    final targetId = widget.store.read<String>(_pendingImageNoteKey);
    if (targetId == null) return false;

    final recovery =
        await (widget.lostImageRetriever ?? recoverLostImageFiles)();
    widget.store.put(_pendingImageNoteKey, null);
    unawaited(widget.store.flush());
    if (!mounted) return true;

    if (recovery.files.isEmpty) {
      if (recovery.error != null) {
        Toast.show(
          context,
          'Could not recover the selected photo',
          icon: KapyIcons.errorOutlined,
        );
      }
      return true;
    }

    final note = widget.notes.byId(targetId);
    if (!_canWriteNote(note)) {
      Toast.show(
        context,
        'The note for that photo is no longer available',
        icon: KapyIcons.errorOutlined,
      );
      return true;
    }

    final progress = Toast.showProgress(
      context,
      recovery.files.length == 1
          ? 'Recovering photo…'
          : 'Recovering ${recovery.files.length} photos…',
    );
    try {
      final batch = await ingestFiles(
        recovery.files,
        store: widget.notes.blobs,
      );
      if (!mounted) {
        progress.dismiss();
        return true;
      }
      if (batch.images.isEmpty) {
        final first = batch.rejections.firstOrNull;
        progress.error(
          first == null
              ? 'Could not recover that photo'
              : '${first.name} ${describeRejection(first.reason)}',
        );
        return true;
      }

      final current = widget.notes.byId(targetId);
      if (!_canWriteNote(current)) {
        progress.error('The note for that photo is no longer available');
        return true;
      }
      final body = _bodyForEndAttachment(current!);
      final insertion = insertImagesIntoBody(
        body: body,
        existing: current.attachments,
        caret: body.length,
        incoming: batch.images,
      );
      final mayReveal = _mayRevealInCurrentCollection(current);
      if (_selectedId != targetId && mayReveal) {
        setState(() => _setSelectedId(targetId));
        widget.prefs.lastOpenedNoteId = targetId;
      }
      widget.notes.updateDocument(
        targetId,
        insertion.body,
        current.formats,
        insertion.attachments,
      );
      final added = batch.images.length;
      final rejected = batch.rejections.length;
      if (rejected > 0) {
        progress.success(
          'Recovered $added ${added == 1 ? 'photo' : 'photos'}; '
          '$rejected could not be added',
          icon: KapyIcons.warningRounded,
        );
      } else {
        progress.success(
          current.isHidden && !mayReveal
              ? added == 1
                    ? 'Photo added to Hidden Notes'
                    : '$added photos added to Hidden Notes'
              : added == 1
              ? 'Photo added'
              : '$added photos added',
        );
      }
    } catch (error, stack) {
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stack,
          library: 'Kapy Notes image recovery',
        ),
      );
      if (mounted) {
        progress.error('Could not recover the selected photo');
      } else {
        progress.dismiss();
      }
    }
    return true;
  }

  /// Starts recording into the selected note, or stops one already running.
  /// With no note open, as on a folder's tab, it records into a new note
  /// made where New note puts one, which goes again if nothing reaches it.
  ///
  /// The single place every entry point lands: the widget's Dictate tap, the
  /// toolbar mic, the footer button, the shortcut and the context menu.
  Future<void> _startVoiceRecording({String? noteId}) async {
    if (_voiceActionBusy) return;
    final recording = widget.recording;
    if (recording == null) return;
    final id = noteId ?? _selectedId;
    final stopping = recording.isRecording;
    if (id == null) {
      if (stopping) return;
      if (!(_noteLimit?.canCreate ?? true)) {
        unawaited(_explainNoteLimit(creating: true));
        return;
      }
    } else if (!stopping && !_canWriteNote(widget.notes.byId(id))) {
      return;
    }
    // A drawing has nowhere to show a recording, or play it, or let it go:
    // one delivered into it would only become part of its title.
    if (!stopping && (widget.notes.byId(id)?.isDrawing ?? false)) {
      Toast.show(
        context,
        'Voice notes go in a written note, not a drawing',
        isError: true,
      );
      return;
    }
    setState(() => _voiceActionBusy = true);
    final progress = Toast.showProgress(
      context,
      stopping ? 'Saving voice note…' : 'Starting recording…',
    );
    _MadeToRecordInto? made;
    try {
      if (stopping) {
        final madeEarlier = _madeToRecordInto;
        _madeToRecordInto = null;
        final into = recording.session?.noteId;
        final silent = await recording.finishRecordingAndFlush(
          discardSilent: true,
        );
        if (silent && madeEarlier != null && madeEarlier.noteId == into) {
          _dropMade(madeEarlier);
        }
        if (!mounted) {
          progress.dismiss();
        } else if (silent) {
          progress.error('Nothing saved: the microphone was silent');
        } else if (recording.leftUnread) {
          progress.error(VoiceRecordingController.leftUnreadSentence);
        } else {
          progress.success('Recording stopped');
        }
        return;
      }
      if (!await recording.hasMicrophone()) {
        if (mounted) {
          progress.error('No microphone found');
        } else {
          progress.dismiss();
        }
        return;
      }
      _madeToRecordInto = null;
      if (id == null) {
        if (mounted) made = _newNoteToRecordInto();
        if (made == null) {
          progress.dismiss();
          return;
        }
        _madeToRecordInto = made;
      }
      final started = await recording.start(noteId: id ?? made!.noteId);
      if (!mounted) {
        progress.dismiss();
        return;
      }
      if (started && recording.isRecording && AppPlatform.isMobile) {
        progress.success('Recording started');
      } else if (started) {
        // Discarded before it had started, or on a computer, whose
        // recording bar says Recording where the notice would cover it:
        // nothing to say.
        progress.dismiss();
      } else {
        // Linux asks no permission, so there a refusal is a capture that
        // never started: no sound server, or nothing to record from. The
        // snap's microphone is switched off until it is connected.
        progress.error(
          AppPlatform.isSnap
              ? snapMicrophoneOff
              : AppPlatform.isLinux
              ? 'Could not open a microphone'
              : 'Kapy Notes needs microphone access to record',
        );
      }
    } catch (error) {
      if (mounted) {
        progress.error(
          stopping
              ? 'Could not save the voice note'
              : 'Could not start recording',
        );
      } else {
        progress.dismiss();
      }
    } finally {
      if (made != null && recording.session?.noteId != made.noteId) {
        if (_madeToRecordInto == made) _madeToRecordInto = null;
        _dropMade(made);
      }
      if (mounted) setState(() => _voiceActionBusy = false);
    }
  }

  /// Throws the running recording away, from Discard on its bar, and with it
  /// the note [_startVoiceRecording] made for it while nothing reached that.
  Future<void> _discardVoiceRecording() async {
    final recording = widget.recording;
    if (recording == null) return;
    final made = _madeToRecordInto;
    final madeForIt = made != null && made.noteId == recording.session?.noteId;
    if (madeForIt) _madeToRecordInto = null;
    await recording.cancel();
    if (madeForIt) _dropMade(made);
  }

  /// A new note to record into, made where New note makes one, or null when
  /// none could be.
  _MadeToRecordInto? _newNoteToRecordInto() {
    final from = _ownPage || _touchLayout ? null : _workspace.frontTab?.id;
    String? made;
    _createNoteNow(onMade: (id) => made = id);
    final noteId = made;
    if (noteId == null) return null;
    return (noteId: noteId, tabId: from == null ? null : '$from');
  }

  /// Deletes [made] again while it holds nothing, and puts the tab it was
  /// made from back in front.
  void _dropMade(_MadeToRecordInto made) {
    if (!_isUnwrittenNote(made.noteId)) return;
    widget.notes.deleteAll([made.noteId]);
    final tabId = made.tabId;
    if (mounted && tabId != null) _activateTab(tabId);
  }

  /// Delivers a finished recording into the note it was started in.
  ///
  /// Two paths, because the note may no longer be the one on screen: if its
  /// editor is mounted the ref goes in at the caret, and if it is not it is
  /// appended to the stored note directly. Both end with the same ref in the
  /// same note; only the caret differs.
  Future<void> _deliverRecording(
    VoiceRecordingResult result,
    String noteId,
  ) async {
    if (!_canWriteNote(widget.notes.byId(noteId))) return;
    // Switched to a drawing while recording, or taken for one elsewhere: the
    // recording goes into a note of its own rather than into a title.
    if (widget.notes.byId(noteId)?.isDrawing ?? false) {
      noteId = widget.notes.create(body: Note.blankBody, authored: false).id;
    }
    final blobs = widget.notes.blobs;
    final hash = await blobs.adoptFile(
      result.file,
      extension: NoteVoiceRef.voiceExtension,
    );
    final bytes = await result.file.exists()
        ? await result.file.length()
        : (await blobs.fileFor(hash))?.lengthSync() ?? 0;

    final ref = NoteVoiceRef(
      offset: 0,
      hash: hash,
      key: randomKey(),
      bytes: bytes,
      durationMs: result.duration.inMilliseconds,
      peaks: result.peaks,
    );

    // Any pane showing the note takes it at its caret, focused or not. Only a
    // note that is off the screen is appended to directly.
    final editor = _mountedEditorFor(noteId);
    if (editor != null) {
      editor.insertVoice(ref);
    } else {
      final note = widget.notes.byId(noteId);
      if (note == null) return;
      final placed = appendVoiceToBody(
        body: _bodyForEndAttachment(note),
        existing: note.attachments,
        incoming: ref,
      );
      widget.notes.updateDocument(
        noteId,
        placed.body,
        note.formats,
        placed.attachments,
      );
    }

    // Queued whatever happens next. A signed-out user, one who has not agreed,
    // and one with no connection all end up with the same entry, and the queue
    // works out which of those it is when it next drains.
    widget.transcriptions?.enqueue(noteId, hash);
    unawaited(_drainTranscriptions());
    if (mounted) NoiseRemovalScope.read(context)?.recorded(hash);
  }

  /// [body] with [words], when there are any, on a line of their own at
  /// its end.
  static String _withWords(String body, String? words) {
    final said = words?.trim() ?? '';
    if (said.isEmpty) return body;
    return body.isEmpty || body.endsWith('\n') ? '$body$said' : '$body\n$said';
  }

  String _bodyForEndAttachment(Note note) {
    final now = DateTime.now();
    if (!widget.prefs.dailySeparatorsEnabled ||
        DailySeparator.isSameDay(
          note.updatedAt,
          now,
          displayTime: widget.prefs.displayTime,
        )) {
      return note.body;
    }
    return DailySeparator.append(
      note.body,
      now,
      displayTime: widget.prefs.displayTime,
    );
  }

  bool _mayRevealInCurrentCollection(Note note) {
    if (note.isHidden) return _hiddenMode;
    if (note.isTrashed) return _trashMode;
    if (note.isArchived) return _archiveMode;
    return !_specialMode;
  }

  /// Drains the queue, offering the consent sheet the first time the server
  /// asks for it.
  Future<void> _drainTranscriptions() async {
    final queue = widget.transcriptions;
    if (queue == null) return;
    await queue.drain();
    if (!mounted || !queue.needsConsent) return;

    final prefs = widget.voicePrefs;
    // Asked once per version. Someone who said no is not asked again until the
    // wording changes, because then it is a different question.
    if (prefs != null && !prefs.shouldOfferConsent(speechConsentVersion)) {
      return;
    }

    final accepted = await showSpeechConsentSheet(context);
    if (!accepted) {
      prefs?.transcriptionDeclinedVersion = speechConsentVersion;
      return;
    }
    try {
      await widget.account?.speech?.acceptConsent(speechConsentVersion);
      prefs?.transcriptionDeclinedVersion = null;
      queue.needsConsent = false;
      for (final entry in queue.entries) {
        queue.retry(entry.noteId, entry.hash);
      }
      await queue.drain();
    } catch (error) {
      if (!mounted) return;
      Toast.show(context, describeSpeechError(error));
    }
  }

  VoiceChipState _voiceStateFor(NoteVoiceRef ref) =>
      widget.transcriptions?.stateFor(ref) ?? VoiceChipState.idle;

  /// Retries the recording that led into Voice Settings once an engine is
  /// selected. This bypasses the consent prompt in [_drainTranscriptions]:
  /// the cloud row has just collected it, and local transcription needs none.
  void _resumeTranscriptionsFromSettings() {
    final queue = widget.transcriptions;
    if (queue == null) return;
    queue.needsConsent = false;
    for (final entry in queue.entries) {
      queue.retry(entry.noteId, entry.hash);
    }
    unawaited(queue.drain());
  }

  /// A recording's chip in [noteId], pressed: on a computer its panel
  /// beside the note, and on a phone or a tablet its sheet.
  Future<void> _openVoiceNote(String noteId, NoteVoiceRef ref) async {
    final state = _voiceStateFor(ref);
    // Two states are not about this recording at all: they are about the
    // account and the consent behind every recording. A dialog explaining
    // that, with a button that opens settings, is one screen too many.
    if (ref.transcript == null &&
        (state == VoiceChipState.needsAccount ||
            state == VoiceChipState.needsConsent)) {
      _showSettings(section: SettingsSection.voice);
      return;
    }
    final at = (noteId: noteId, hash: ref.hash, nth: _nthOf(noteId, ref));
    if (!AppPlatform.isMobile) return _showVoicePanel(at);
    await openVoiceNoteSheet(
      context,
      ref: ref,
      state: state,
      player: widget.player,
      recordedAt: widget.notes.byId(noteId)?.createdAt,
      actions: _voiceActions(at, ref),
    );
  }

  /// Which of the recordings in [noteId] with [ref]'s hash [ref] is, from
  /// the top: a recording pasted twice is two chips with one sound.
  int _nthOf(String noteId, NoteVoiceRef ref) {
    final same = [
      for (final other
          in _mountedEditorFor(noteId)?.attachments ??
              widget.notes.byId(noteId)?.attachments ??
              const <NoteAttachmentRef>[])
        if (other is NoteVoiceRef && other.hash == ref.hash) other.offset,
    ];
    return math.max(0, same.indexOf(ref.offset));
  }

  /// The recording [at] names among [refs], or null when it isn't there.
  static NoteVoiceRef? _voiceIn(Iterable<NoteAttachmentRef> refs, _VoiceAt at) {
    final same = [
      for (final ref in refs)
        if (ref is NoteVoiceRef && ref.hash == at.hash) ref,
    ];
    return same.isEmpty ? null : same[math.min(at.nth, same.length - 1)];
  }

  /// The recording [at] names as its note has it now, or null once it or
  /// the note is gone.
  NoteVoiceRef? _voiceRefAt(_VoiceAt at) =>
      switch (widget.notes.byId(at.noteId)?.attachments) {
        final refs? => _voiceIn(refs, at),
        null => null,
      };

  /// Does [act] to the recording [at] names in its own note's editor, where
  /// it is at that moment: the note may have been typed in, or left for
  /// another tab or pane, since the recording was opened. A note no longer
  /// on screen comes back first, so the change is seen.
  void _inVoiceNote(
    _VoiceAt at,
    void Function(NoteEditorState editor, NoteVoiceRef ref) act,
  ) {
    void run() {
      final editor = _mountedEditorFor(at.noteId);
      if (editor == null) return;
      if (_voiceIn(editor.attachments, at) case final ref?) act(editor, ref);
    }

    if (_mountedEditorFor(at.noteId) != null) return run();
    // On a phone, a recording from Kapy AI's answer is in a note under its
    // sheet: the sheet goes first, so the note opens where it is seen.
    if (_kapySheet case final sheet? when sheet.isActive) {
      sheet.navigator?.removeRoute(sheet);
    }
    _openFromPanel(at.noteId);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) run();
    });
  }

  /// What can be done with the recording [at] names, which is [ref] now.
  VoiceNoteActions _voiceActions(_VoiceAt at, NoteVoiceRef ref) {
    final noteId = at.noteId;
    final note = widget.notes.byId(noteId);
    final canEdit = _canWriteNote(note);
    final ai = _kapyAiOn ? _kapyAi : null;
    return VoiceNoteActions(
      onInsert: canEdit
          ? (text) => _inVoiceNote(
              at,
              (editor, ref) =>
                  editor.insertPlainLines(text, afterOffset: ref.offset),
            )
          : null,
      onDelete: canEdit
          ? () => _inVoiceNote(
              at,
              (editor, ref) => editor.removeAttachment(ref.offset),
            )
          : null,
      onRetry: () {
        widget.transcriptions?.retry(noteId, ref.hash);
        unawaited(_drainTranscriptions());
      },
      onTranscribeAgain: () {
        // A deliberate second transcription: a new intent, which the
        // server bills for, rather than a free retry of the first.
        widget.transcriptions?.enqueue(noteId, ref.hash, fresh: true);
        unawaited(_drainTranscriptions());
      },
      onTurnOnTranscription: () =>
          _showSettings(section: SettingsSection.voice),
      onRegenerateSummary: ref.transcript == null
          ? null
          : () {
              widget.transcriptions?.summarizeAgain(noteId, ref.hash);
              unawaited(_drainTranscriptions());
            },
      onChanged: !canEdit
          ? null
          : (next) => widget.notes.updateAttachment(
              noteId,
              ref.hash,
              (_) => next,
              // A speaker's name and a post written here are the note's
              // now, and every other device should have them.
              touch: true,
            ),
      onRewrite: widget.summarizer == null || ref.transcript == null
          ? null
          : (instruction, {post}) => widget.summarizer!.rewrite(
              text: ref.transcript!.text,
              lang: ref.transcript!.lang,
              instruction: instruction,
              jobId: ref.transcript!.jobId,
              post: post,
            ),
      summaryInstruction: widget.voicePrefs?.effectiveSummaryInstruction,
      onSaveSummaryInstruction: widget.voicePrefs == null
          ? null
          : (instruction) =>
                widget.voicePrefs!.summaryInstruction = instruction,
      failureReason: _failureReasonFor(ref),
      ask: ai == null || note == null
          ? null
          : VoiceAskActions(
              kapyAi: ai,
              noteId: note.id,
              hidden: note.isHidden,
              onManageAccounts: () => _manageKapyAccounts(ai),
              onSignIn: _kapySignIn,
              onUpgrade: _kapyUpgrade,
              recents: RecentLanguages(widget.store),
              dictation: _dictation,
            ),
    );
  }

  /// The recording open in the panel beside the note, while one is.
  final ValueNotifier<_VoiceAt?> _voicePanel = ValueNotifier(null);

  /// Opens what a recording's or a meeting's words took the place of on the
  /// right once they close: Kapy AI or the calendar. Looking at either is a
  /// short visit, and going from one to the other is still the same visit.
  VoidCallback? _visitBack;

  /// Whether Escape is waiting to close the words on the right.
  bool _visitEscapes = false;

  /// Whether a recording's or a meeting's words are open on the right.
  bool get _visiting =>
      _voicePanel.value != null || _meetingTranscript.value != null;

  /// Whether they stand aside while Tasks or Calendar has the page, as the
  /// calendar's panel does, to come back with the notes.
  bool get _visitAside => _tasksMode || _calendarMode;

  /// Takes the right side for a recording's or a meeting's words: Kapy AI or
  /// the calendar goes, to come back once they close.
  void _startVisit() {
    if (!_visiting) _visitBack = _sidePanelBack();
    _kapyPanel.close();
    _calendarMemory.setPanelOpen(false);
  }

  /// One thing on the right at a time: the recording takes the place of
  /// what is there, and pressing the same chip again puts it away.
  void _showVoicePanel(_VoiceAt at) {
    if (_voicePanel.value == at) return _closeVisit();
    _startVisit();
    _meetingTranscript.value = null;
    _voicePanel.value = at;
  }

  /// Reopens Kapy AI or the calendar, whichever is open on the right now, or
  /// null for neither.
  VoidCallback? _sidePanelBack() {
    if (_kapyPanel.isOpen) {
      final period = _kapyPanel.period;
      final callAside = _kapyPanel.callAside;
      return () => _kapyPanel.open(
        noteId: _kapyNoteOnScreen,
        period: period,
        callAside: callAside,
      );
    }
    if (_calendarMemory.panelOpen) {
      return () => _calendarMemory.setPanelOpen(true);
    }
    return null;
  }

  /// ✕, Back to note, Escape, or what they show gone: the words on the
  /// right close and what they stood in for comes back.
  void _closeVisit() {
    if (!_visiting) return;
    final back = _visitBack;
    _visitBack = null;
    _voicePanel.value = null;
    _meetingTranscript.value = null;
    back?.call();
  }

  /// Kapy AI or the calendar opened in their place, for good.
  void _dropVisit() {
    _visitBack = null;
    _voicePanel.value = null;
    _meetingTranscript.value = null;
  }

  void _onVisit() {
    final open = _visiting;
    if (open == _visitEscapes) return;
    _visitEscapes = open;
    if (open) {
      EscapeKey.takeLast(_escapeVisit);
    } else {
      EscapeKey.releaseLast(_escapeVisit);
    }
  }

  /// Escape that nothing nearer used, from the note too, closes them.
  bool _escapeVisit() {
    if (!mounted || !_visiting || _visitAside || _somethingOver()) {
      return false;
    }
    _closeVisit();
    return true;
  }

  /// Follows the notes: a recording or a meeting deleted, here or on another
  /// device, or its note gone, takes its panel with it, and so does one in
  /// Hidden Notes once they lock: what they hold never stays on screen.
  void _followVisit() {
    if (_voicePanel.value case final at?
        when _voiceRefAt(at) == null || _lockedAway(at.noteId)) {
      _closeVisit();
    }
    if (_meetingTranscript.value case final at?
        when _meetingRefAt(at) == null || _lockedAway(at.noteId)) {
      _closeVisit();
    }
  }

  /// Whether [noteId] is in Hidden Notes while they are locked.
  bool _lockedAway(String noteId) =>
      !_hiddenMode && (widget.notes.byId(noteId)?.isHidden ?? false);

  /// [page] with [panel] on the right, as Kapy AI's is: beside the page
  /// while it leaves the page as wide as Kapy AI's panel, over the whole
  /// page below that, with Back to note. Beside, its edge drags, to a width
  /// kept for both the recording's and the meeting's, and it never takes the
  /// page below that width. It stands aside while Tasks or Calendar has the
  /// page.
  Widget _wordsDock(
    Widget page, {
    required Widget? panel,
    required Key overlayKey,
    required String resizeLabel,
  }) => LayoutBuilder(
    builder: (context, box) {
      final beside = box.maxWidth >= kapyAiTakesPageBelow;
      final most = math.max(
        LayoutPrefs.minTranscriptPanelWidth,
        math.min(
          LayoutPrefs.maxTranscriptPanelWidth,
          box.maxWidth - kapyAiPanelWidth,
        ),
      );
      return SidePanelDock(
        beside: beside,
        width: beside
            ? math.min(widget.prefs.transcriptPanelWidth, most)
            : double.infinity,
        minWidth: LayoutPrefs.minTranscriptPanelWidth,
        maxWidth: most,
        onWidthChanged: (width) => widget.prefs.transcriptPanelWidth = width,
        resizeLabel: resizeLabel,
        overlayKey: overlayKey,
        panel: _visitAside ? null : panel,
        child: page,
      );
    },
  );

  /// The page with the recording's panel beside it: see [_wordsDock].
  Widget _withVoicePanel(Widget page) => ListenableBuilder(
    listenable: Listenable.merge([_voicePanel, widget.prefs]),
    builder: (context, _) => _wordsDock(
      page,
      panel: switch (_voicePanel.value) {
        final at? => _voicePanelOf(at),
        null => null,
      },
      overlayKey: const ValueKey('voice-panel-overlay'),
      resizeLabel: 'Resize recording',
    ),
  );

  /// The recording [at] names, kept up to date with its note and its
  /// transcription.
  Widget _voicePanelOf(_VoiceAt at) => ListenableBuilder(
    listenable: Listenable.merge([widget.notes, ?widget.transcriptions]),
    builder: (context, _) {
      final ref = _voiceRefAt(at);
      if (ref == null) return const SizedBox.shrink();
      return VoiceNoteView(
        key: ValueKey('voice-panel-${at.noteId}-${at.hash}-${at.nth}'),
        ref: ref,
        state: _voiceStateFor(ref),
        player: widget.player,
        recordedAt: widget.notes.byId(at.noteId)?.createdAt,
        actions: _voiceActions(at, ref),
        onClose: _closeVisit,
      );
    },
  );

  /// The caption under "Couldn't transcribe", when there is one to give.
  String? _failureReasonFor(NoteVoiceRef ref) {
    final entry = widget.transcriptions?.entries
        .where((e) => e.hash == ref.hash)
        .firstOrNull;
    final code = entry?.lastError;
    if (code == null) return null;
    return describeSpeechError(
      SyncRefusedException(400, code, {'lang': entry?.lang}),
    );
  }

  /// The editor the user is actually looking at. Split panes keep every
  /// editor mounted; the focused pane's is the one global actions such as Add
  /// Image and Record address.
  NoteEditorState? get _selectedEditor {
    final id = _selectedId;
    return id == null ? null : _mountedEditorFor(id);
  }

  /// The editor showing [noteId], wherever on screen it is, or null.
  NoteEditorState? _mountedEditorFor(String noteId) {
    if (_touchLayout) {
      return _selectedId == noteId ? _phoneEditorKey.currentState : null;
    }
    if (_ownPage) {
      return _selectedId == noteId ? _archiveEditorKey.currentState : null;
    }
    return _paneEditorKeys[noteId]?.currentState;
  }

  GlobalKey<NoteEditorState> _paneEditorKey(String noteId) =>
      _paneEditorKeys.putIfAbsent(noteId, () => GlobalKey<NoteEditorState>());

  /// The recording bar is part of the footer, so its state is this page's to
  /// rebuild on.
  void _onRecordingChanged() {
    if (mounted) setState(() {});
  }

  void _onNotesChanged() {
    _followVisit();
    if (widget.days case final days?) {
      for (final id in days.unwrittenIds.toList()) {
        final note = widget.notes.byId(id);
        if (note != null && note.isEmpty && note.attachments.isEmpty) continue;
        if (!days.settle(id, write: note != null) && mounted) {
          Toast.show(
            context,
            'This note stays on today. $_dayCap',
            isError: true,
          );
        }
      }
    }
    final previous = _selectedId;
    widget.prefs.retainRecentlyOpenedNoteIds(
      widget.notes.allNotes.map((note) => note.id),
    );
    _reconcileSelection();
    final selected = _selectedId;
    if (selected != null && selected != previous) {
      widget.prefs.lastOpenedNoteId = selected;
    }
    if (mounted) setState(() {});
  }

  /// Whether [HomePage.folders] has read what this device holds, so that a
  /// folder it doesn't hold was deleted.
  bool _foldersRead = false;

  /// A folder made, renamed, filed into or deleted, here or on another
  /// device. A deleted folder's tab closes, once the folders are read.
  void _onFoldersChanged() {
    if (!mounted) return;
    final tree = widget.folders!.tree;
    if (_foldersRead &&
        _workspace.reconcileFolders(
          (id) => isNotebooksPage(id) || tree.byId(id) != null,
        )) {
      _reconcileSelection();
    }
    setState(() {});
  }

  /// Keeps the selection pointing at a note that still exists.
  void _reconcileSelection() {
    final available = _collection;
    if (_ownPage) {
      if (available.any((note) => note.id == _selectedId)) return;
      _setSelectedId(_specialMode ? available.firstOrNull?.id : null);
      return;
    }

    final previous = _selectedId;
    final seen = _notesSeen;
    _notesSeen = widget.notes.allNotes;
    final gone = widget.notes.byId(previous) == null
        ? seen.where((note) => note.id == previous).firstOrNull
        : null;
    // Leaving a note shared with you, with no copy kept, takes its page back
    // to the list, as archiving, hiding and deleting do. A copy kept stays
    // on the page in its place.
    if (_touchLayout &&
        gone?.spaceId != null &&
        widget.account?.sharing?.spaceById(gone!.spaceId)?.isOwner != true &&
        !widget.notes.notes.any(
          (note) => !note.isShared && note.createdAt == gone!.createdAt,
        )) {
      _phonePageOpen = false;
      _findOnBack = null;
      _askOnBack = null;
    }
    for (final id in _workspace.tabbedNoteIds) {
      if (widget.notes.byId(id) != null) continue;
      final left = seen.where((note) => note.id == id).firstOrNull;
      if (left == null || left.spaceId == null) continue;
      final copy = widget.notes.notes
          .where((note) => !note.isShared && note.createdAt == left.createdAt)
          .firstOrNull;
      if (copy != null) _workspace.replace(id, copy.id);
    }
    _workspace.reconcile(_rowNoteIds);
    _adoptWorkspaceSelection(
      previous,
      keepList: _touchLayout && !_phonePageOpen,
    );
    final parked = widget.notes.byId(_noteBeforeSpace);
    if (parked == null ||
        parked.isHidden ||
        parked.isArchived ||
        parked.isTrashed) {
      _noteBeforeSpace = _openedBySpace = null;
    }
  }

  /// The layout the window has (see [windowLayoutOf]), or the one held under
  /// a full-screen photo or video. Read from the window because selection is
  /// also reconciled, and the list shown, outside build.
  WindowLayout get _windowLayout => _heldLayout ?? _layoutOfWindow;

  WindowLayout get _layoutOfWindow {
    final view = WidgetsBinding.instance.platformDispatcher.views.first;
    return windowLayoutOf(zoomedSizeOf(view), view.displayFeatures);
  }

  Size get _windowPixels =>
      WidgetsBinding.instance.platformDispatcher.views.first.physicalSize;

  /// The layout kept under a full-screen photo or video on a phone or
  /// tablet, and the window's size and insets with it, while the phone turns
  /// with it. So the note under it is the same page, laid out as it was, at
  /// the same place, when it closes: built again for the turned window, or
  /// only laid out at its width, the note would come back somewhere else.
  /// Held only while the window is its size then or that size turned, and
  /// after it closes only until a phone stands upright again: a window that
  /// unfolds or is resized under it, or a tablet left turned, is laid out
  /// at its own size at once.
  WindowLayout? _heldLayout;
  MediaQueryData? _heldWindow;
  Size? _heldPixels;

  void _onFullScreenMedia() {
    if (!mounted || !AppPlatform.isMobile) return;
    if (FullScreenMedia.isOpen) {
      if (_heldLayout != null) return;
      _heldLayout = _layoutOfWindow;
      _heldWindow = MediaQuery.of(context);
      _heldPixels = _windowPixels;
    } else {
      _releaseHeldLayout();
    }
  }

  void _releaseHeldLayout() {
    final held = _heldLayout;
    final pixels = _heldPixels;
    if (held == null || pixels == null) return;
    final now = _windowPixels;
    final turned = now == pixels.flipped && now != pixels;
    if (FullScreenMedia.isOpen
        ? now == pixels || turned
        : turned && _layoutOfWindow != held) {
      return;
    }
    _heldLayout = _heldWindow = _heldPixels = null;
    if (!mounted) return;
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() {});
      });
    } else {
      setState(() {});
    }
  }

  /// The phone's layout or the regular one, both showing one note at a time
  /// with no tabs or panes. A desktop window, and a tablet's, keep the rail
  /// and the page.
  bool get _touchLayout => _windowLayout != WindowLayout.desktop;

  /// Whether the window holds the notes list beside the page: always in the
  /// regular layout, and in the desktop one from [kTwoPaneBreakpoint].
  bool get _listFits => switch (_windowLayout) {
    WindowLayout.phone => false,
    WindowLayout.regular => true,
    WindowLayout.desktop =>
      !_focusMode &&
          zoomedSizeOf(
                WidgetsBinding.instance.platformDispatcher.views.first,
              ).width >=
              kTwoPaneBreakpoint,
  };

  /// Whether the window is in Focus mode, showing just the note: the rail,
  /// the notes list and the row over the note put away, each a movement of
  /// the pointer away. A desktop window only. The list opens over the note
  /// then, as in a window too narrow for it beside the page.
  bool get _focusMode =>
      AppPlatform.isDesktop && !_touchLayout && widget.prefs.focusMode;

  /// Whether the row over the page goes with the rest while only the note
  /// shows. Tasks, Calendar and Drawings keep theirs, which is part of the
  /// page.
  bool get _rowHides =>
      _focusMode &&
      switch (_space) {
        LibrarySpace.tasks ||
        LibrarySpace.calendar ||
        LibrarySpace.drawings => false,
        LibrarySpace.notes || LibrarySpace.shared => true,
      };

  /// Whether a menu, a dialog or anything else is open over the window,
  /// which keeps what was brought back over the note where it is.
  bool _somethingOver() => !(ModalRoute.of(context)?.isCurrent ?? true);

  void _focusModeChanged() {
    final on = widget.prefs.focusMode;
    if (on == _focusModeWas || !mounted) return;
    _focusModeWas = on;
    _railReveal.hide();
    _rowReveal.hide();
    setState(() {
      _listOverlaid = false;
      if (on) _focusTipShown = false;
    });
  }

  void _revealChanged() {
    if (!mounted) return;
    setState(() {});
    _placeWindowButtons();
  }

  /// The Mac's own buttons sit where the rail's pane and the row meet: they
  /// go with the row while only the note shows, and come back with the row
  /// or the rail.
  void _placeWindowButtons() => WindowChrome.showButtons(
    !_rowHides || _rowReveal.shown || _railReveal.shown || _listOverlaid,
  );

  /// Puts away everything but the note, or brings back all of it as it was,
  /// the notes list included. The first two times it says how to come back,
  /// unless the tip already said what Focus mode is: one of the two, never
  /// both (KAP-1049).
  void _toggleFocusMode() {
    if (!AppPlatform.isDesktop || _touchLayout) return;
    final on = !widget.prefs.focusMode;
    widget.prefs.focusMode = on;
    _placeWindowButtons();
    _focusSelectedEditorHere();
    if (!on) return Toast.withdraw(_endFocusMode);
    if (widget.prefs.focusModeHints >= 2 || _focusTip.shown || !mounted) {
      return;
    }
    widget.prefs.countFocusModeHint();
    Toast.show(
      context,
      'Focus mode is on. Esc turns it off',
      icon: KapyIcons.fullScreenRounded,
      action: 'Undo',
      onAction: _endFocusMode,
    );
  }

  void _endFocusMode() {
    if (widget.prefs.focusMode) _toggleFocusMode();
  }

  /// Escape that nothing else used turns Focus mode off, as its keys do:
  /// whatever is open, the notes list over the note included, closes first.
  bool _escapeFocusMode() {
    if (!mounted || !_focusMode || _somethingOver()) return false;
    _toggleFocusMode();
    return true;
  }

  /// Focus mode's one tip (KAP-1032): whether it is still due on this
  /// device, and whether it is on screen at the page's foot.
  late final FocusTipOffer _focusTip = FocusTipOffer(
    widget.store,
    used: () => widget.prefs.focusMode || widget.prefs.focusModeHints > 0,
  );
  bool _focusTipShown = false;

  /// Kapy's one peek from the caret a day, and its one look-in from the
  /// page's corner, each shared by every tab and pane.
  late final KapyPeekDay _kapyPeekDay = KapyPeekDay.cursor(
    widget.store,
    today: () => WritingStreak.dayOf(_todayShown),
  );
  late final KapyPeekDay _kapyPagePeekDay = KapyPeekDay.page(
    widget.store,
    today: () => WritingStreak.dayOf(_todayShown),
  );

  /// Waits for the moment to show the tip.
  Timer? _focusTipWait;

  /// The note being written in, how long somebody has been writing in it,
  /// and when they last typed anything anywhere.
  String? _writingIn;
  Duration _written = Duration.zero;
  DateTime? _typedAt;

  /// Counts a stretch of writing in one note, and waits for its pause to
  /// offer the tip once the stretch is long enough. Shortcuts and keys that
  /// type nothing aren't writing.
  bool _watchWriting(KeyEvent event) {
    if (event is KeyUpEvent || event.character == null) return false;
    final keyboard = HardwareKeyboard.instance;
    if (keyboard.isMetaPressed || keyboard.isControlPressed) return false;
    final now = clock.now();
    final typed = _typedAt;
    _typedAt = now;
    final inNote =
        FocusManager.instance.primaryFocus?.context
            ?.findAncestorStateOfType<NoteFieldState>() !=
        null;
    if (!inNote) return false;
    if (_writingIn != _selectedId ||
        typed == null ||
        now.difference(typed) > FocusTipOffer.writingGap) {
      _writingIn = _selectedId;
      _written = Duration.zero;
    } else {
      _written += now.difference(typed);
    }
    if (_written >= FocusTipOffer.writingStretch &&
        !_focusTipShown &&
        _focusTip.due) {
      _focusTipWait?.cancel();
      _focusTipWait = Timer(
        FocusTipOffer.pause,
        () => _offerFocusTip(FocusTipMoment.writingPaused),
      );
    }
    return false;
  }

  /// Shows the tip at [moment] if it is still due and the moment is calm,
  /// or looks again a little later, for up to a minute.
  void _offerFocusTip(FocusTipMoment moment, [int tries = 0]) {
    _focusTipWait?.cancel();
    if (!mounted || _focusTipShown || !_focusTip.due) return;
    if (!_calmForFocusTip(moment)) {
      if (tries < 30) {
        _focusTipWait = Timer(
          const Duration(seconds: 2),
          () => _offerFocusTip(moment, tries + 1),
        );
      }
      return;
    }
    _focusTip.markShown();
    setState(() => _focusTipShown = true);
  }

  /// Nothing in the way of the tip: a desktop window past its first-run
  /// steps, in front, on a note, with nothing open over it, nothing
  /// recording, no toast or other notice showing, and nobody typing just
  /// now. After the list was hidden, the list still hidden.
  bool _calmForFocusTip(FocusTipMoment moment) {
    if (!AppPlatform.isDesktop || _touchLayout || _focusMode) return false;
    if (Onboarding(widget.store).setupDue) return false;
    final life = WidgetsBinding.instance.lifecycleState;
    if (life != null && life != AppLifecycleState.resumed) return false;
    if (ModalRoute.of(context)?.isCurrent == false || BackEntry.anyOpen) {
      return false;
    }
    if (widget.recording?.isRecording ?? false) return false;
    if (_trialNotice?.showing != null || (_trialNotice?.waiting ?? false)) {
      return false;
    }
    if (_checkInOffer?.showing ?? false) return false;
    if (Toast.up.value) return false;
    if (widget.updates case final updates?
        when updates.hasUpdate || updates.isReadyToInstall) {
      return false;
    }
    if (_listOverlaid) return false;
    if (moment == FocusTipMoment.listHidden && _listShown) return false;
    final typed = _typedAt;
    final quiet = switch (moment) {
      FocusTipMoment.listHidden => const Duration(seconds: 2),
      FocusTipMoment.writingPaused => FocusTipOffer.pause,
    };
    if (typed != null && clock.now().difference(typed) < quiet) {
      return false;
    }
    return _shownNote(_selectedId) != null &&
        (_space == LibrarySpace.notes || _space == LibrarySpace.shared);
  }

  void _closeFocusTip() {
    if (_focusTipShown && mounted) setState(() => _focusTipShown = false);
  }

  /// A toast takes the tip's place rather than standing over it.
  void _toastCame() {
    if (!Toast.up.value || !_focusTipShown) return;
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _closeFocusTip());
    } else {
      _closeFocusTip();
    }
  }

  /// Focus mode as More offers it beside Keep on top, ticked while on.
  KapyMenuAction? get _focusModeAction => !AppPlatform.isDesktop || _touchLayout
      ? null
      : KapyMenuAction(
          value: 'focus-mode',
          label: 'Focus mode',
          icon: KapyIcons.fullScreenRounded,
          hint: widget.shortcuts.hintFor(ShortcutAction.focusMode)?.keycapLabel,
          checked: widget.prefs.focusMode,
        );

  /// Whether the regular layout shows its list. Shown on every launch and
  /// every unfold; only the note's list button hides it.
  bool _regularListShown = true;

  /// Whether the notes list is on screen, beside the page or over it.
  bool get _listShown => switch (_windowLayout) {
    WindowLayout.regular => _regularListShown,
    _ => _listFits ? widget.prefs.sidebarVisible : _listOverlaid,
  };

  /// Shows or hides the notes list in the wide layout. Every control that does
  /// either comes through here: the shortcut, the toolbar's button, the list's
  /// own hide button and divider, a sideways swipe, and an empty pane.
  ///
  /// Where the window has room, the list stands beside the page and the
  /// choice is [LayoutPrefs.sidebarVisible], which the settings switch shows.
  /// Where it has not, the list opens over the page and takes the keyboard
  /// from the note, so nothing typed lands in the note it covers, and
  /// closing it gives the keyboard back to the note.
  void _setListShown(bool shown) {
    if (_windowLayout == WindowLayout.regular) {
      if (shown != _regularListShown) {
        setState(() => _regularListShown = shown);
      }
      return;
    }
    if (_listFits) {
      if (widget.prefs.sidebarVisible == shown) return;
      widget.prefs.toggleSidebar();
      if (shown) {
        _closeFocusTip();
      } else {
        // Once the list has gone, and whatever else the person meant to do
        // straight after.
        _focusTipWait?.cancel();
        _focusTipWait = Timer(
          const Duration(milliseconds: 1500),
          () => _offerFocusTip(FocusTipMoment.listHidden),
        );
      }
      return;
    }
    _railReveal.hide();
    if (shown == _listOverlaid) return;
    setState(() => _listOverlaid = shown);
    _placeWindowButtons();
    if (!shown) _focusSelectedEditorHere();
  }

  void _toggleList() => _setListShown(!_listShown);

  /// Puts away a list open over the page once a note is chosen from it. A
  /// list beside the page stays where it is.
  void _dismissListOverlay() {
    if (_listOverlaid) _setListShown(false);
  }

  void _setSelectedId(String? id, {bool selectionPreview = false}) {
    if (!selectionPreview) _listWalkStart = null;
    final previous = _selectedId;
    final wasOwnPage = _ownPage;
    if (!selectionPreview) _showTabOf(id);
    if (wasOwnPage && !_ownPage) _workspace.reconcile(_rowNoteIds);
    if (_ownPage) {
      if (previous != id) {
        _archiveEditorKey = GlobalKey<NoteEditorState>();
        _phoneEditorKey = _phoneEditorFor(id);
        _leaveSeen(previous, id);
        widget.account?.sync?.leaveNote(previous);
        _namer?.left(previous);
        _scheduleDiscardAbandonedBlanks();
      }
      _selectedId = id;
      return;
    }

    if (id == null) {
      _workspace.reconcile(const <String>[], persist: true);
    } else if (selectionPreview) {
      _showDayOf(id);
      _workspace.walk(id, begins: _walkBegins);
      _walkBegins = false;
    } else {
      _showDayOf(id);
      _workspace.open(id);
    }
    _adoptWorkspaceSelection(previous, selectionPreview: selectionPreview);
  }

  /// Clears the note being left of any change from elsewhere, which it has
  /// shown while it was open, and lets go of the list's reveal unless [next]
  /// is the note it was asked for, so asking for that note again reveals it.
  void _leaveSeen(String? id, String? next) {
    if (id != null) widget.notes.markSeen(id);
    if (next != _listReveal) _listReveal = null;
  }

  /// Takes up whatever the panes now have focused, after any change to them,
  /// and lets go of the editors of notes no longer on screen. With [keepList]
  /// the list on screen stays as it is rather than following the selection.
  void _adoptWorkspaceSelection(
    String? previous, {
    bool selectionPreview = false,
    bool keepList = false,
  }) {
    final next = _workspace.selectedNoteId;
    if (next != null) _phoneDayPage = false;
    if (previous != next) {
      _leaveSeen(previous, next);
      widget.account?.sync?.leaveNote(previous);
      _namer?.left(previous);
      _phoneEditorKey = _phoneEditorFor(next);
      if (!keepList) _showTabOf(next);
    }
    _selectedId = next;
    final open = _workspace.openNoteIds;
    _paneEditorKeys.removeWhere((id, _) => !open.contains(id));
    final held = _workspace.heldNoteIds;
    _scrolled.removeWhere((id, _) => !held.contains(id) && id != next);
    if (!selectionPreview) _scheduleDiscardAbandonedBlanks();
  }

  /// Runs [_discardAbandonedBlanks] once the change under way has settled.
  ///
  /// Selection moves inside `setState` and in the middle of pane changes, so
  /// the delete waits for a microtask rather than rebuilding the list under
  /// the code that is still rearranging it.
  void _scheduleDiscardAbandonedBlanks() {
    if (_freshNoteIds.isEmpty || _discardScheduled) return;
    _discardScheduled = true;
    scheduleMicrotask(() {
      _discardScheduled = false;
      if (mounted) _discardAbandonedBlanks();
    });
  }

  /// Deletes the new notes the reader left without writing anything.
  ///
  /// A note still open, on screen or in a tab behind, is still being looked
  /// at. A note that got any
  /// writing, picture or recording is a real note from then on, and stops
  /// being a candidate even if later emptied.
  void _discardAbandonedBlanks() {
    final open = _workspace.heldNoteIds;
    final abandoned = <String>[];
    for (final id in _freshNoteIds.toList()) {
      if (id == _selectedId || open.contains(id) || id == _recordingIntoId) {
        continue;
      }
      if (_isUnwrittenNote(id)) abandoned.add(id);
      _freshNoteIds.remove(id);
      _dayEntryIds.remove(id);
    }
    if (abandoned.isEmpty) return;
    // Plain [NotesStore.deleteAll], not [_forget]: none of these is on screen,
    // so the selection stays put, and a blank note owns no attachments to
    // sweep.
    widget.notes.deleteAll(abandoned);
  }

  /// Whether [id] is a new note nobody has written in, which
  /// [_discardAbandonedBlanks] deletes once nothing shows it. A day's entry
  /// the question made holding only its name is one too; a note somebody
  /// named "My day" themselves is theirs.
  bool _isUnwrittenNote(String id) {
    if (!_freshNoteIds.contains(id)) return false;
    final note = widget.notes.byId(id);
    // Filed away on purpose is not abandoned.
    return note != null &&
        !note.isShared &&
        !note.isArchived &&
        !note.isTrashed &&
        (note.isEmpty ||
            note.isUntouchedDayEntry ||
            (_dayEntryIds.contains(id) &&
                isDayEntry(note) &&
                !hasDayWords(note))) &&
        note.attachments.isEmpty;
  }

  /// The day's entries the question made on this page, for
  /// [_isUnwrittenNote].
  final Set<String> _dayEntryIds = {};

  /// Whether closing [tab] deletes every note it holds, as
  /// [_discardAbandonedBlanks] does with new notes nobody wrote in, which
  /// leaves nothing to reopen.
  bool _goesWhenClosed(EditorTab tab) =>
      tab.folderId == null &&
      tab.noteIds.isNotEmpty &&
      tab.noteIds.every((id) => _isUnwrittenNote(id) && id != _recordingIntoId);

  String? get _recordingIntoId => widget.recording?.isRecording ?? false
      ? widget.recording?.session?.noteId
      : null;

  /// Drawings on or off. A phone's Drawings is a page of Notes' Folders
  /// heading, so the heading follows: Folders into Drawings, and Notes out
  /// of it.
  void _setDrawingsOnly(bool on) {
    if (on == _drawingsOnly) return;
    _drawingsOnly = on;
    _showNotesTab(folders: on);
  }

  /// Tasks off screen for a list of notes, and a phone's Tasks tab with it.
  void _leaveTasks() {
    _tasksMode = false;
    _calendarMode = false;
    if (_phoneTab == PhoneTab.tasks) _phoneTab = PhoneTab.notes;
  }

  /// A phone on Notes' tab, on its Folders heading with [folders], unless
  /// Tasks is on screen, which keeps its tab.
  void _showNotesTab({required bool folders}) {
    if (_tasksMode) {
      _phoneTab = PhoneTab.tasks;
      return;
    }
    _phoneTab = PhoneTab.notes;
    _foldersHeading = folders;
  }

  /// Lists the tab [id] is in, when a note is opened from somewhere other
  /// than the list: a link, a pane, the note put back after the archive. A
  /// row the reader clicked is in the tab on screen already, a note of their
  /// own they share is in both, and the reader switching tabs moves no
  /// selection, so none of these is overruled. Beside the rail a drawing
  /// takes the list to Drawings, and a note takes it back to Notes, in the
  /// archive and Hidden Notes too.
  void _showTabOf(String? id) {
    if (id == null) return;
    final note = widget.notes.byId(id);
    if (note == null) return;
    if (!_listsKind(note)) _setDrawingsOnly(!_drawingsOnly);
    if (_specialMode || _drawingsOnly) return;
    final sharing = widget.account?.sharing;
    if (sharing != null && !sidebarTabLists(_sidebarTab, note, sharing)) {
      _sidebarTab = sidebarTabOf(note, sharing);
      // A phone's Shared is a page of Folders, as Drawings is.
      _showNotesTab(folders: _sidebarTab == SidebarTab.shared);
    }
  }

  /// Runs [change] at once, unless it would take the note being recorded into
  /// off the screen: one of [leaving]. That recording is delivered first,
  /// while the editor holding its note is still there to take it at the
  /// caret.
  void _afterRecordingLeaves(Set<String> leaving, VoidCallback change) {
    final recording = widget.recording;
    if (recording != null &&
        recording.isRecording &&
        leaving.contains(recording.session?.noteId)) {
      unawaited(
        recording.finishRecordingAndFlush().then((_) {
          if (mounted) change();
        }),
      );
      return;
    }
    change();
  }

  void _select(
    String id, {
    bool focusEditor = true,
    bool selectionPreview = false,
    bool toRead = false,
  }) {
    final request = ++_selectionRequest;
    if (!selectionPreview) _listWalkStart = null;
    _afterRecordingLeaves(_leavingFor(id), () {
      if (!mounted || request != _selectionRequest) return;
      _selectNow(
        id,
        focusEditor: focusEditor,
        selectionPreview: selectionPreview,
        toRead: toRead,
      );
    });
  }

  /// A press on a row. Beside the page the keyboard stays in the list, for
  /// the arrows to walk on from there; over the page the note opens and the
  /// list goes.
  void _selectFromSidebar(String id) {
    if (widget.notes.pinnedNoteIds.contains(id)) _listReveal = id;
    if (_railReveal.shown) {
      _railReveal.hide();
      _select(id);
      return;
    }
    if (!_listOverlaid) {
      _select(id, focusEditor: false);
      return;
    }
    _dismissListOverlay();
    _select(id);
  }

  void _previewFromSidebar(String id) {
    if (_listWalkStart == null) {
      _listWalkStart = _selectedId;
      _walkBegins = true;
    }
    _select(id, focusEditor: false, selectionPreview: true);
  }

  /// The notes on screen that showing [id] would take off it: every one in
  /// front, as [id]'s tab comes forward, but none where [id] is already on
  /// screen or fills the empty pane in front. A folder, with a null [id],
  /// takes the place of every one.
  Set<String> _leavingFor(String? id) {
    if (id == null) return _workspace.openNoteIds;
    if (id == _selectedId) return const {};
    if (_touchLayout || _ownPage) return {?_selectedId};
    if (_workspace.paneOf(id) >= 0 || _workspace.selectedNoteId == null) {
      return const {};
    }
    return _workspace.openNoteIds;
  }

  void _selectNow(
    String id, {
    required bool focusEditor,
    bool selectionPreview = false,
    bool toRead = false,
  }) {
    if (!focusEditor) _holdEditorAutofocus();
    final paneBefore = _workspace.activePane;
    if (!selectionPreview) _readingDay = toRead && _onPhone;
    if (id != _typeAsked) _typeAsked = null;
    if (id != _readingNoteId) _readingNoteId = null;
    setState(() {
      _setSelectedId(id, selectionPreview: selectionPreview);
      if (!selectionPreview) _phonePageOpen = true;
    });
    if (!selectionPreview) {
      widget.prefs.lastOpenedNoteId = id;
    }
    // Already open in another pane, whose editor is not rebuilt, so it will
    // not take the keyboard by itself.
    if (focusEditor && !_ownPage && _workspace.activePane != paneBefore) {
      _focusSelectedEditorHere();
    }
  }

  /// Keeps the editors that the next frame builds from taking the keyboard.
  void _holdEditorAutofocus() {
    _selectionAutofocusSuppressed = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _selectionAutofocusSuppressed = false;
    });
  }

  void _openNoteToSide(String id) {
    if (_touchLayout || _ownPage) return;
    _dismissListOverlay();
    _afterRecordingLeaves({
      ?_workspace.displacedByOpenToSide(id),
    }, () => _openNoteToSideNow(id));
  }

  void _openNoteToSideNow(String id) {
    final previous = _selectedId;
    setState(() {
      _workspace.openToSide(id);
      _adoptWorkspaceSelection(previous);
    });
    _afterPaneChange();
  }

  /// Opens an empty pane beside the focused note, for the next note chosen.
  /// The note's editor lets go of the keyboard first: More hands it back to
  /// that editor as it closes, which would focus the note's pane again.
  void _splitEditor() {
    if (_touchLayout || _ownPage || !_workspace.canSplit) return;
    final previous = _selectedId;
    _selectedEditor?.releaseKeyboard();
    setState(() {
      _workspace.split();
      _adoptWorkspaceSelection(previous);
    });
    // Nothing to focus yet: the empty pane takes the keyboard itself.
    _afterPaneChange(focus: false);
  }

  /// What every change to the panes ends on. The focused note is remembered
  /// for the next launch and, unless [focus] is false, given the keyboard.
  void _afterPaneChange({bool focus = true}) {
    final id = _selectedId;
    if (id != null) widget.prefs.lastOpenedNoteId = id;
    if (focus && !_onPhone) _focusSelectedEditorHere();
  }

  void _activatePane(int index) {
    if (_ownPage || _touchLayout) return;
    final previous = _selectedId;
    if (!_workspace.activate(index)) return;
    setState(() => _adoptWorkspaceSelection(previous));
    _afterPaneChange(focus: false);
  }

  /// Focuses the pane at [index] and puts the keyboard in its note: the
  /// pane's number shortcut, and a click on its title.
  void _focusPane(int index) {
    if (_ownPage || _touchLayout) return;
    if (index >= _workspace.paneCount) return;
    _activatePane(index);
    _focusSelectedEditorHere();
  }

  /// Closes a pane. The note in it stays exactly where it is in the list.
  void _closePane(int index) {
    if (_ownPage || _touchLayout) return;
    if (index >= _workspace.paneCount) return;
    final pane = _workspace.panes[index];
    _afterRecordingLeaves({?pane.noteId}, () {
      final previous = _selectedId;
      final at = _workspace.panes.indexWhere((open) => open.id == pane.id);
      if (!_workspace.close(at)) return;
      setState(() => _adoptWorkspaceSelection(previous));
      _afterPaneChange();
    });
  }

  PaneDropPlan? _planDrop(NoteDragData data, int index, PaneDropZone zone) {
    if (_ownPage ||
        data.notes.length > 1 ||
        widget.notes.byId(data.noteId) == null) {
      return null;
    }
    final plan = _workspace.planDrop(data.noteId, index, zone);
    // With three panes open there is no room beside one.
    if (data.beside && plan?.zone == PaneDropZone.center) return null;
    return plan;
  }

  void _dropNote(NoteDragData data, int index, PaneDropZone zone) {
    final plan = _planDrop(data, index, zone);
    if (plan == null) return;
    final target = _workspace.panes[index];
    _afterRecordingLeaves(
      {if (plan.action == PaneDropAction.replace) ?target.noteId},
      () {
        final previous = _selectedId;
        final at = _workspace.panes.indexWhere((pane) => pane.id == target.id);
        if (!_workspace.drop(data.noteId, at, zone)) return;
        setState(() => _adoptWorkspaceSelection(previous));
        _afterPaneChange();
      },
    );
  }

  /// Where the tab with [tabId] is on the row, or -1.
  int _tabIndex(String tabId) =>
      _workspace.tabs.indexWhere((tab) => '${tab.id}' == tabId);

  /// Changes the tabs once any recording into a note [leaving] the screen is
  /// delivered, then takes up the note in front. [change] finds its tab again
  /// by id, since delivering a recording can take a moment.
  void _changeTabs(
    Set<String> leaving,
    bool Function() change, {
    bool focus = true,
  }) {
    if (_ownPage) return;
    _listWalkStart = null;
    if (_onPhone) {
      _readingDay = true;
      _typeAsked = null;
    }
    _afterRecordingLeaves(leaving, () {
      if (!mounted) return;
      final previous = _selectedId;
      if (!change()) return;
      setState(() => _adoptWorkspaceSelection(previous));
      _afterPaneChange(focus: focus);
    });
  }

  void _activateTab(String tabId) {
    final index = _tabIndex(tabId);
    if (index < 0) return;
    _changeTabs(
      index == _workspace.frontTabIndex ? const {} : _workspace.openNoteIds,
      () => _workspace.activateTab(_tabIndex(tabId)),
    );
  }

  /// Next tab and Previous tab: the open tab beside the one in front, in the
  /// row's order, and from either end round to the other. Only the open tabs:
  /// no other note is reached, and with one tab nothing moves.
  void _cycleTab(int delta) {
    final tabs = _workspace.tabs;
    if (_ownPage || _touchLayout || tabs.length < 2) return;
    _activateTab(
      '${tabs[(_workspace.frontTabIndex + delta) % tabs.length].id}',
    );
  }

  /// Closes a tab, and offers it back for a moment. Its notes stay exactly
  /// where they are in the list.
  void _closeTab(String tabId) {
    final index = _tabIndex(tabId);
    if (index < 0) return;
    final tab = _workspace.tabs[index];
    final title = switch (tab.folderId) {
      final folderId? => widget.folders?.tree.byId(folderId)?.name,
      null => widget.notes.byId(tab.noteId)?.name,
    };
    _changeTabs(
      index == _workspace.frontTabIndex ? _workspace.openNoteIds : const {},
      () {
        final at = _tabIndex(tabId);
        final goes = at >= 0 && _goesWhenClosed(_workspace.tabs[at]);
        if (!_workspace.closeTab(at, remember: !goes)) return false;
        if (!goes) {
          Toast.show(
            context,
            title == null ? 'Closed the tab' : 'Closed “$title”',
            icon: KapyIcons.closeRounded,
            action: 'Reopen',
            onAction: _reopenTab,
          );
        }
        return true;
      },
      // On a phone the keyboard stays down: the tab beside it is to read.
      focus: !_touchLayout,
    );
  }

  void _closeOtherTabs(String tabId) {
    final index = _tabIndex(tabId);
    if (index < 0) return;
    _changeTabs(
      index == _workspace.frontTabIndex ? const {} : _workspace.openNoteIds,
      () {
        final at = _tabIndex(tabId);
        if (at < 0) return false;
        _workspace.closeOthers(at);
        return true;
      },
    );
  }

  /// Moves a tab along the row to place [to], counted once it has left its
  /// own. Returns whether it moved.
  bool _moveTab(String tabId, int to) {
    var moved = false;
    setState(() => moved = _workspace.moveTab(_tabIndex(tabId), to));
    return moved;
  }

  /// Moves the note of the tab with [tabId], one it holds alone, beside the
  /// note in front, as Open to the side in the list does for a note.
  void _openTabToSide(String tabId) {
    final index = _tabIndex(tabId);
    if (index < 0) return;
    if (_workspace.tabs[index].noteIds case [final id]) _openNoteToSide(id);
  }

  /// Opens the tab closed last again, in front and in its place on the row,
  /// and takes down the toast that offered it back.
  void _reopenTab() {
    if (!_workspace.canReopen) return;
    Toast.withdraw(_reopenTab);
    _changeTabs(_workspace.openNoteIds, _workspace.reopen);
  }

  void _goBack() {
    if (!_workspace.canGoBack) return;
    _changeTabs(_leavingFor(_workspace.backNoteId), _workspace.back);
  }

  void _goForward() {
    if (!_workspace.canGoForward) return;
    _changeTabs(_leavingFor(_workspace.forwardNoteId), _workspace.forward);
  }

  /// A swipe or the mouse's Back and Forward over the page, and wherever no
  /// closer place takes them: through the notes shown, as Go back and Go
  /// forward do.
  bool _stepNotesShown(BackForwardStep step) {
    final back = step == BackForwardStep.back;
    if (!(back ? _workspace.canGoBack : _workspace.canGoForward)) return false;
    back ? _goBack() : _goForward();
    return true;
  }

  /// A step over the tab row: to the tab beside the one in front.
  bool _stepTabs(BackForwardStep step) {
    final next =
        _workspace.frontTabIndex + (step == BackForwardStep.back ? -1 : 1);
    if (next < 0 || next >= _workspace.tabs.length) return false;
    _activateTab('${_workspace.tabs[next].id}');
    return true;
  }

  /// A step over the list beside the page, where Notes and Folders are two
  /// tabs and the folder in front is a level of Folders. Back goes up out of
  /// the folder, then to Notes; Forward goes to Folders, then back down the
  /// way Back came up. The list stays open, over the page or beside it, and
  /// slides when it turns; a step between folders slides the page. A list
  /// with no Folders, such as Drawings', steps as the page does.
  bool _stepList(BackForwardStep step) {
    final tree = widget.folders?.tree;
    if (tree == null || !_offersFolders) {
      if (_stepNotesShown(step)) _pageSteps.took(step);
      return false;
    }
    final inFront = switch (_folderInFront) {
      final id? => tree.byId(id),
      null => null,
    };
    void show(String folderId) => _changeTabs(
      _workspace.openNoteIds,
      () => _workspace.openFolder(folderId),
      focus: false,
    );
    if (step == BackForwardStep.back) {
      if (!_foldersShown) return false;
      if (inFront?.parentId case final parentId?) {
        _foldersSteppedOut.add(inFront!.id);
        show(parentId);
        _pageSteps.took(step);
        return false;
      }
      widget.prefs.foldersShown = false;
      return true;
    }
    if (!_foldersShown) {
      widget.prefs.foldersShown = true;
      return true;
    }
    final into = _foldersSteppedOut.isEmpty
        ? null
        : tree.byId(_foldersSteppedOut.removeLast());
    if (into == null || inFront == null || into.parentId != inFront.id) {
      _foldersSteppedOut.clear();
      return false;
    }
    show(into.id);
    _pageSteps.took(step);
    return false;
  }

  /// A step over Tasks, its filter list or its page: to the filter beside the
  /// one shown, in the list's order.
  bool _stepTasks(BackForwardStep step) {
    final controller = _taskController;
    if (controller == null) return false;
    final choices = taskFilterChoices(
      board: controller.read(),
      today: _todayTasks(controller),
      labelOf: _taskNoteLabel,
    );
    final at = choices.indexWhere((choice) => choice.filter == _taskFilter);
    final next = at + (step == BackForwardStep.back ? -1 : 1);
    if (at < 0 || next < 0 || next >= choices.length) return false;
    setState(() => _taskFilter = choices[next].filter);
    return true;
  }

  /// What ⌘W closes: the focused pane while the tab is split, else the tab,
  /// the last one included. Unbound with no tab open, so
  /// the chord never leaves an empty page the reader did not mean to.
  VoidCallback? get _closeShortcutAction {
    if (_ownPage || _touchLayout) return null;
    if (_workspace.isSplit) return () => _closePane(_workspace.activePane);
    final front = _workspace.frontTab;
    if (front == null) return null;
    return () => _closeTab('${front.id}');
  }

  /// Opens each of [ids] in a tab of its own right after the one in front,
  /// in their order, and leaves the screen as it is.
  void _openInNewTabs(List<String> ids) {
    if (_ownPage || _touchLayout) return;
    final previous = _selectedId;
    var opened = false;
    for (final id in ids.reversed) {
      opened = _workspace.openInNewTab(id) || opened;
    }
    if (!opened) return;
    setState(() => _adoptWorkspaceSelection(previous));
  }

  /// Settings › About's Replay intro, once settings has closed: plays the
  /// first-run steps again over the notes, leaving what they set up as it is.
  void _replayIntro() {
    unawaited(
      showOnboarding(
        context,
        prefs: widget.prefs,
        account: widget.account,
        kapyAi: _kapyAi,
        integration: widget.desktopIntegration,
        replay: true,
        onImport: (context) => showImportNotes(
          context,
          notes: widget.notes,
          folders: widget.folders,
          tags: widget.tags,
          tasks: widget.tasks,
          account: widget.account,
          signIn: _signInForPro,
        ),
      ),
    );
  }

  /// Opens Import over whatever is showing; [dropped] are files dropped on
  /// the window. Show notes closes Import and Settings and opens the folder
  /// the import went into.
  void _importNotes({List<ImportInput> dropped = const []}) {
    if (_importOpen) return;
    _importOpen = true;
    unawaited(
      showImportNotes(
        context,
        notes: widget.notes,
        folders: widget.folders,
        tags: widget.tags,
        tasks: widget.tasks,
        account: widget.account,
        dropped: dropped,
        signIn: _signInForPro,
        onShowFolder: (folderId) {
          if (!mounted) return;
          Navigator.of(context).popUntil((route) => route.isFirst);
          _openFolder(folderId, behind: false);
        },
      ).whenComplete(() => _importOpen = false),
    );
  }

  /// Shows [folderId] in its tab, or with [behind] in a new tab behind the
  /// one in front, the way a note opens from the list.
  void _openFolder(String folderId, {required bool behind}) {
    if (behind) {
      final previous = _selectedId;
      if (!_workspace.openFolderInNewTab(folderId)) return;
      setState(() => _adoptWorkspaceSelection(previous));
      return;
    }
    _dismissListOverlay();
    _changeTabs(
      _workspace.openNoteIds,
      () => _workspace.openFolder(folderId),
      focus: false,
    );
  }

  /// The notebooks' tree beside the page on a computer, under [windowBar].
  Widget _notebookTree({required Widget windowBar}) {
    final front = _folderInFront;
    return ListenableBuilder(
      listenable: widget.notes,
      builder: (context, _) => NotebookTree(
        key: _notebookTreeKey,
        store: widget.folders!,
        notes: _folderNotes,
        open: widget.prefs.openFolders,
        onFold: widget.prefs.setFolderOpen,
        header: windowBar,
        selected: front != null && !isNotebooksPage(front) ? front : null,
        looseSelected: front == looseNotesPageId,
        onOpen: (folderId, {required newTab}) =>
            _openFolder(folderId, behind: newTab),
        onOpenLoose: () => _openFolder(looseNotesPageId, behind: false),
        onMenu: (context, folder, at) =>
            unawaited(_desktopNotebookMenu(context, folder, at)),
        onNewInside: (folderId) =>
            _nameInTree(SidebarNaming.create(parentId: folderId)),
        onRename: (folderId) =>
            _nameInTree(SidebarNaming.rename(folderId: folderId)),
        onFindNew: _makeFoundNotebook,
        onFile: (noteIds, folderId) => fileNotes(
          context,
          widget.folders!,
          noteIds,
          folderId,
          takingOut: true,
        ),
        onPlace: _placeNotebook,
        undoPlace: _undoPlace,
        naming: _treeNaming,
        onNamed: _namedInTree,
      ),
    );
  }

  final _notebookTreeKey = GlobalKey<NotebookTreeState>();

  /// Takes the last notebook moved in the tree back, while its toast shows.
  VoidCallback? _undoPlace;

  /// Puts a notebook at [index] among [parentId]'s, and says so with an
  /// Undo: "Moved “Work” into “Home”", "… to the top level", or, beside the
  /// same ones, "Moved “Work”". Null when it was already there.
  String? _placeNotebook(String folderId, String? parentId, int index) {
    final store = widget.folders;
    final folder = store?.tree.byId(folderId);
    if (store == null || folder == null) return null;
    final tree = store.tree;
    final from = folder.parentId;
    final at = tree.childrenOf(from).indexWhere((each) => each.id == folderId);
    if (from == parentId && at == index) return null;
    final refusal = store.place(folderId, parentId: parentId, index: index);
    if (refusal != null) {
      Toast.show(context, folderRefusalText(refusal), isError: true);
      return null;
    }
    final name = '“${folder.name}”';
    final said = switch (parentId) {
      _ when parentId == from => 'Moved $name',
      null => 'Moved $name to the top level',
      final id => 'Moved $name into “${tree.byId(id)?.name}”',
    };
    late final VoidCallback undo;
    undo = () {
      if (identical(_undoPlace, undo)) setState(() => _undoPlace = null);
      store.place(folderId, parentId: from, index: at);
    };
    setState(() => _undoPlace = undo);
    Toast.show(
      context,
      said,
      action: 'Undo',
      onAction: undo,
      onGone: () {
        if (mounted && identical(_undoPlace, undo)) {
          setState(() => _undoPlace = null);
        }
      },
    );
    return said;
  }

  /// Names a notebook in the tree, which shows for it: inside a notebook,
  /// unfolded for it, or a new name in its row. Keys typed straight after
  /// asking go into the field once it is built (KAP-761).
  void _nameInTree(SidebarNaming asked) {
    // A naming of its own each time, so its field and what is typed in it
    // start afresh, even where the same one was asked for before.
    final naming = switch (asked.folderId) {
      final folderId? => SidebarNaming.rename(folderId: folderId),
      null => SidebarNaming.create(parentId: asked.parentId),
    };
    final tree = widget.folders!.tree;
    if (naming.parentId case final parentId?) {
      for (final above in tree.pathOf(parentId)) {
        widget.prefs.setFolderOpen(above.id, true);
      }
    }
    if (naming.folderId case final folderId?) {
      for (final above in tree.pathOf(folderId)) {
        if (above.id != folderId) widget.prefs.setFolderOpen(above.id, true);
      }
    }
    TypeAhead.hold(ready: NotebookTree.namingHasKeyboard);
    if (!_notebooksTree) _showNotebooks();
    setState(() => _treeNaming = naming);
  }

  /// The tree's naming ends with [name], or with null for Esc, which makes
  /// nothing and keeps the old name. An empty name does the same. A name
  /// that won't do keeps the field open, saying why, until a click away
  /// ([leaving]) leaves it as it was.
  FolderRefusal? _namedInTree(String? name, {required bool leaving}) {
    final naming = _treeNaming;
    final store = widget.folders;
    if (naming == null || store == null) return null;
    final trimmed = name?.trim() ?? '';
    FolderRefusal? refusal;
    if (trimmed.isNotEmpty) {
      if (naming.creating) {
        final parentId = switch (naming.parentId) {
          final id? when store.tree.byId(id) != null => id,
          _ => null,
        };
        refusal = store.checkCreate(trimmed, parentId: parentId);
        if (refusal == null) {
          final made = store.create(trimmed, parentId: parentId);
          if (made != null) {
            store.setLook(made.id, nextLook(store.tree));
            final into = switch (parentId) {
              final id? => ' in “${store.tree.byId(id)?.name}”',
              null => '',
            };
            Toast.show(
              context,
              'Made “${made.name}”$into',
              action: 'Undo',
              onAction: () => store.delete(made.id),
            );
          }
        }
      } else {
        final folderId = naming.folderId!;
        final before = store.tree.byId(folderId)?.name;
        refusal = store.rename(folderId, trimmed);
        if (refusal == null && before != null && before != trimmed) {
          Toast.show(
            context,
            'Renamed to “$trimmed”',
            action: 'Undo',
            onAction: () => store.rename(folderId, before),
          );
        }
      }
    }
    if (refusal != null && !leaving) return refusal;
    setState(() => _treeNaming = null);
    if (naming.folderId case final folderId?) {
      _notebookTreeKey.currentState?.focusRow(folderId);
    }
    return null;
  }

  /// "New notebook “…”" from Find: made at the top and opened.
  void _makeFoundNotebook(String name) {
    final store = widget.folders;
    if (store == null) return;
    saveNotebookName(
      context,
      store,
      const SidebarNaming.create(parentId: null),
      name,
    );
    final made = [
      for (final folder in store.tree.top)
        if (folder.name.toLowerCase() == name.trim().toLowerCase()) folder,
    ].firstOrNull;
    if (made == null) return;
    _openFolder(made.id, behind: false);
    _notebookTreeKey.currentState?.focusRow(made.id);
  }

  /// A notebook's one menu on a computer, at [at], and what it picks.
  Future<void> _desktopNotebookMenu(
    BuildContext from,
    Folder folder,
    Offset at,
  ) async {
    final action = await showDesktopNotebookMenu(
      from,
      at,
      folder,
      onSubmenu: (action, beside) => _runFolderAction(action, folder, beside),
    );
    if (action == null || !mounted) return;
    _runDesktopNotebookAction(action, folder);
  }

  /// Does what a notebook's one menu names, from its row, card, cover or
  /// page, or from More while it is in front. Change cover… and Move to…
  /// run beside the menu they came from instead.
  void _runDesktopNotebookAction(String action, Folder folder) {
    final store = widget.folders!;
    switch (action) {
      case 'open':
        _openFolder(folder.id, behind: false);
      case 'tab':
        _openFolder(folder.id, behind: true);
      case 'inside':
        _nameInTree(SidebarNaming.create(parentId: folder.id));
      case 'rename':
        _nameInTree(SidebarNaming.rename(folderId: folder.id));
      case 'pin':
        togglePinnedNotebook(
          context,
          store,
          folder,
          pinsBefore:
              widget.notes.pinnedNoteIds.length + store.tree.pinned.length,
        );
      case 'add':
        widget.prefs.addNotesShown = true;
        setState(() => _addNotesAsked = folder.id);
        if (_notebookInFront != folder.id) {
          _openFolder(folder.id, behind: false);
        }
      case 'delete':
        unawaited(deleteNotebook(context, store, _folderNotes, folder));
    }
  }

  /// ⌘↵ in the list: the note the arrows walked to keeps its tab, and the
  /// tab the walk began on comes forward again.
  void _openSelectedInNewTab() {
    final id = _selectedId;
    final start = _listWalkStart;
    if (id == null ||
        start == null ||
        start == id ||
        _touchLayout ||
        widget.notes.byId(start) == null) {
      return;
    }
    _changeTabs({id}, () => _workspace.open(start), focus: false);
  }

  /// The day a note was given, where it has one: for a note just made on
  /// another day than today, the day it was started from, until its first
  /// words write it.
  DateTime? _ownDayOf(Note note) => widget.days?.shownDayOf(note.id);

  /// A later day picked in the week and its notes, which wait off the list
  /// until their day and so show over the whole list while the day stays
  /// picked. A pinned one is under Pinned already, and grouped by tag or by
  /// title the list keeps them in their groups.
  ({DateTime day, List<Note> notes})? get _pickedLater {
    final day = _pickedDay;
    if (day == null ||
        _specialMode ||
        widget.prefs.notesGrouping != NotesGrouping.byDate ||
        _when != NotesWhen.anyTime ||
        filtersNarrowed(show: _show, media: _mediaFilter, tags: _tagFilter)) {
      return null;
    }
    final today = dayShown(widget.notes.now(), widget.prefs.displayTime);
    if (!waitsForLaterDay(day, today)) return null;
    return (
      day: day,
      notes: [
        for (final note in _visibleNotes)
          if (!_apart(note) && _ownDayOf(note) == day) note,
      ],
    );
  }

  /// The day [note] sits on: the one it was started from, its own, or the
  /// day it was last edited.
  DateTime _dayOfNote(Note note) =>
      noteDay(note, widget.prefs.displayTime, ownDay: _ownDayOf(note));

  /// The day picked in the page's week, which the list marks, with its
  /// notes. Null while none is.
  DateTime? _pickedDay;

  /// The day the person last picked in the week or its month, the one shown
  /// already included, until another day is shown. Null while the day shown
  /// came with a note opened from it, or is today.
  DateTime? _dayChosen;

  /// The note a tablet's list opens its folded month and year for: one
  /// opened from search, a link, a task or Pinned. A note opened any other
  /// way, and any note on a computer, leaves them folded, the card holding
  /// its day outlined (KAP-1049).
  String? _listReveal;

  /// The note of [_pickedDay] the list scrolls to once the day is picked.
  String? _pickedDayReveal;

  /// A day picked in the page's week or its month: its tabs come on screen
  /// ([_showRowOf]), and the list marks it and its notes and scrolls to them.
  /// Picking the day shown already changes nothing while it has tabs of its
  /// own; with none, its notes open.
  void _pickDay(DateTime day, List<Note> notes) {
    _dayChosen = day;
    if (day == _shownDate && _dayHasTabs) return;
    setState(() {
      _leavePinned();
      _pickedDay = day;
      _pickedDayReveal = notes.firstOrNull?.id;
    });
    _holdEditorAutofocus();
    _changeTabs(
      _workspace.openNoteIds,
      () => _showRowOf(day, picked: true),
      focus: false,
    );
  }

  /// Whether the day shown has tabs of its own, besides the pinned ones.
  bool get _dayHasTabs => _workspace.tabs.any((tab) => !tab.pinned);

  /// Takes a desktop's list from Pinned back to All notes, to show what
  /// Pinned leaves out: a note just made, or a day picked.
  void _leavePinned() {
    if (!_pinnedApart) _pinnedOnly = false;
  }

  /// Why a note can't be given a day, once 20,000 notes have one.
  static const _dayCap =
      '20,000 notes already have a day, the most Kapy Notes keeps.';

  /// + on the tab row: a new note in a new tab right after the one in front,
  /// with its title picked to type over, as New note starts one. It goes into
  /// the folder in front as New note's does.
  void _newNoteInNewTab() {
    if (!(_noteLimit?.canCreate ?? true)) {
      unawaited(_explainNoteLimit(creating: true));
      return;
    }
    _startHeldDay();
    final folderId = _notebookInFront;
    _keepTypingForMade();
    _leavePinned();
    _changeTabs(_workspace.openNoteIds, () {
      final note = widget.notes.create(
        body: Note.blankBody,
        authored: false,
        hidden: _hiddenMode,
      );
      _freshNoteIds.add(note.id);
      _writeOnShownDay(note.id);
      if (folderId != null) {
        if (widget.folders?.file([note.id], folderId) case final refusal?) {
          Toast.show(context, folderRefusalText(refusal), isError: true);
        }
      }
      _keepTypingForMade(note.id);
      if (!_workspace.openInNewTab(note.id, front: true)) {
        TypeAhead.letGo();
        return false;
      }
      _focusSelectedEditorAtEnd();
      return true;
    }, focus: false);
    _hintSignedOut();
  }

  /// Gives the note whose page is open another day, or none at all.
  Future<void> _moveToAnotherDay(Note note) async {
    final days = widget.days;
    if (days == null) return;
    final displayTime = widget.prefs.displayTime;
    final today = dayShown(widget.notes.now(), displayTime);
    final picked = await showDayPicker(
      context,
      today: today,
      filled: days.shownDayOf(note.id) ?? noteDay(note, displayTime),
      firstWeekday: firstWeekday(context),
      sheet: _touchLayout,
    );
    if (picked == null || !mounted) return;
    if (days.setDay(note.id, picked) == false) {
      Toast.show(context, "Couldn't move this note. $_dayCap", isError: true);
      return;
    }
    // The note goes to its new day's tabs, and the page goes with it.
    if (_workspace.tabOf(note.id) < 0) return;
    _changeTabs(const {}, () {
      _showRowOf(picked);
      _workspace.open(note.id);
      return true;
    }, focus: false);
  }

  /// Remind me…, Change reminder… or Change time…, opening When for [note].
  KapyMenuAction _whenAction(Note note) => KapyMenuAction(
    value: 'when',
    label: noteTimeAction(widget.days?.timeOf(note.id)),
    icon: ReminderIcons.bell,
  );

  /// When for [note], from its menu: on a desktop under the page's top
  /// right, as D1 has it.
  Future<void> _editNoteTime(Note note) async {
    final days = widget.days;
    if (days == null) return;
    final strip = _dayStrip.currentContext;
    final bar = strip == null ? null : globalRectOf(strip);
    await editNoteTime(
      context,
      days: days,
      noteId: note.id,
      noteName: note.name,
      noteDay:
          days.shownDayOf(note.id) ?? noteDay(note, widget.prefs.displayTime),
      anchor: bar == null ? null : Rect.fromLTWH(bar.right, bar.bottom, 0, 0),
      now: widget.notes.now,
    );
  }

  /// Shows a note just made in a tab of its own right after the one in front,
  /// and the tab it was made from stays open as it was. Hidden Notes,
  /// Archive and Recently deleted show no tabs, so there it takes the place
  /// of the note on screen.
  void _showMade(String id) {
    if (_ownPage) return _setSelectedId(id);
    final previous = _selectedId;
    _listWalkStart = null;
    _workspace.openInNewTab(id, front: true);
    _adoptWorkspaceSelection(previous);
  }

  /// Starts a new note, unless the one already open is a new note.
  ///
  /// Returns whether anything was actually created, which is what the swipe
  /// cue needs in order not to announce a note that does not exist.
  /// [onMade] is told the note the page opens on, made or reused, and never
  /// called when none is, as at the note limit.
  bool _createNote({
    bool drawing = false,
    String body = '',
    bool titled = true,
    ValueChanged<String>? onMade,
  }) {
    final recording = widget.recording;
    if (recording != null && recording.isRecording) {
      if (!drawing) _keepTypingForMade();
      unawaited(
        recording.finishRecordingAndFlush().then((_) {
          if (mounted) {
            _createNoteNow(
              drawing: drawing,
              body: body,
              titled: titled,
              onMade: onMade,
            );
          }
        }),
      );
      // The recording is about to land in the note that is open, so that note
      // will not be blank by the time this runs and a new one will follow.
      return true;
    }
    return _createNoteNow(
      drawing: drawing,
      body: body,
      titled: titled,
      onMade: onMade,
    );
  }

  /// What New makes in the space on screen: a drawing in Drawings, a note
  /// everywhere else.
  bool _createInSpace() {
    if (_calendarMode) {
      _showSpace(LibrarySpace.notes);
      return _createNote();
    }
    if (!_tasksMode) return _createNote(drawing: _drawingsOnly);
    _taskAddFocus.requestFocus();
    return true;
  }

  /// A note's name on a task's mark, with its space's name after it when
  /// that name exists. Shared by the Tasks list, the phone home, and ⌘K.
  String _taskNoteLabel(Note note) =>
      taskNoteLabel(note, widget.account?.sharing?.spaceById(note.spaceId));

  /// Today's open tasks: every open one but those whose note waits for a
  /// later day, as the Tasks page lists them and its counts count them.
  List<TaskItem> _todayTasks(TasksController tasks) {
    tasks.waits = taskWaitsToday(context, tasks, widget.prefs.displayTime);
    return tasks.openIn(null);
  }

  /// Opens a task's note where it lives, leaving Tasks.
  void _openTaskNote(String id, {bool focusEditor = true}) {
    _listReveal = id;
    final note = widget.notes.byId(id);
    final sharing = widget.account?.sharing;
    if (note == null) return;
    // A phone opens it over the list it was asked from, Tasks included, so
    // Back comes back to that list as it was left.
    if (_onPhone) _typeAsked = id;
    if (_touchLayout && _shownNote(id) != null) {
      return _openFromPage(id, focusEditor: focusEditor);
    }
    // A computer's list keeps its filter, Pinned and When for a note the
    // space on screen already holds (KAP-1049).
    if (AppPlatform.isDesktop &&
        !_tasksMode &&
        !_calendarMode &&
        !_specialMode &&
        _shownNote(id) != null) {
      return _select(id, focusEditor: focusEditor);
    }
    _showSpace(
      sharing != null && sidebarTabOf(note, sharing) == SidebarTab.shared
          ? LibrarySpace.shared
          : LibrarySpace.notes,
    );
    _select(id, focusEditor: focusEditor);
  }

  /// A meeting note opened after its call, when people come to read it: from
  /// its title, with no caret put in it. Every other way in opens a note as
  /// [_openTaskNote] does.
  void _readMeetingNote(String id) {
    if (widget.notes.byId(id) == null) return;
    _scrolled.remove(id);
    _readingNoteId = id;
    _openTaskNote(id, focusEditor: false);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _mountedEditorFor(id)?.showFromTop();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  /// Opens [id] there to be read, then its Share over it.
  void _openWithShare(String id) {
    if (widget.notes.byId(id) == null) return;
    _readMeetingNote(id);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _shareNote(id);
    });
  }

  void _endReading() {
    final id = _readingNoteId;
    if (id != null && (_mountedEditorFor(id)?.hasKeyboard ?? false)) {
      _readingNoteId = null;
    }
  }

  /// On a computer, opens [id] with its caret at [at], brought to the middle
  /// of the note: where Quick find found its words, or a task's line.
  void _openNoteAt(String id, int at) {
    widget.prefs.rememberCaret(id, at);
    _scrolled.remove(id);
    _openTaskNote(id);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _selectedId == id) _mountedEditorFor(id)?.showCaretAt(at);
    });
  }

  /// Opens [id] from the Calendar or Tasks where it was last left, its caret
  /// there even on a later day, rather than at its end.
  void _openWhereLeft(String id, void Function(String id) open) {
    if (widget.prefs.lastCaretIn(id) case final at?) {
      widget.prefs.rememberCaret(id, at);
    }
    open(id);
  }

  /// Opens Tasks with [taskId]'s Details, as a tapped reminder asks.
  void _openTask(String taskId) {
    if (_onPhone) {
      _showHome(tasks: true);
    } else {
      _showSpace(LibrarySpace.tasks);
    }
    _taskController?.requestSheet(taskId);
  }

  /// A tapped meeting reminder ("Tap to take notes"): the meeting's
  /// note, made now or opened if it has one. The meeting is looked for in
  /// what the calendar holds, then, while the switch is on, by reading the
  /// one minute it starts in. One no longer there opens its day in Calendar.
  void _openMeeting(String meetingId) {
    final source = _calendars;
    final meeting = meetingOfReminder(meetingId);
    if (source == null || meeting == null) return;
    final start = meeting.start;
    final end = start.add(const Duration(minutes: 1));
    CalendarEvent? named(List<CalendarEvent> events) => events
        .where((event) => eventMeetingKeys(event).contains(meeting.key))
        .firstOrNull;
    void open(CalendarEvent? event) {
      if (!mounted) return;
      if (event != null) return _meetingNote(event);
      _openCalendarAt(calendarDate(start));
    }

    final held = named(source.eventsBetween(start, end));
    if (held != null || !source.prefs.meetingReminders) return open(held);
    unawaited(
      source
          .readMeetings(start, end)
          .then((events) => open(named(events)), onError: (_) => open(null)),
    );
  }

  bool _askingToAdd = false;

  void _addLinkArrived() => unawaited(_offerTodos());

  /// To-dos a shared page's link handed over, once the page is up: shown
  /// first, and added only with Add, as a new note Tasks reads.
  Future<void> _offerTodos() async {
    final links = widget.addLinks;
    if (_askingToAdd || !mounted || links?.pendingAdd == null) return;
    switch (links!.takeAdd()) {
      case null:
        return;
      case AddLinkEmpty():
        Toast.show(context, 'This link doesn’t hold any to-dos.');
      case AddLinkTodos(:final todos):
        _askingToAdd = true;
        try {
          if (await askToAddTodos(context, todos) && mounted) {
            await _addTodos(todos);
          }
        } finally {
          _askingToAdd = false;
        }
        // Another may have arrived while that one was asking.
        if (mounted) unawaited(_offerTodos());
    }
  }

  /// Writes [todos] as a new note's checklist, with their days.
  Future<void> _addTodos(AddTodos todos) async {
    if (!(_noteLimit?.canCreate ?? true)) {
      await _explainNoteLimit(creating: true);
      return;
    }
    final note = widget.notes.create(
      body: addTodosNoteBody(todos, markdown: widget.prefs.markdownEnabled),
      authored: false,
    );
    await _taskController?.dayTasksInOrder(note.id, [
      for (final item in todos.items) item.due,
    ]);
    if (mounted) Toast.show(context, 'Added to Tasks');
  }

  void _onLinkedPlace() {
    if (mounted && widget.deepLinks?.place != null) {
      unawaited(_openLinkedPlace());
    }
  }

  bool _openingLinkedPlace = false;

  /// The place a link leads to, opened as the person would open it: Settings
  /// or a sheet over the page goes, as for a widget's tap, but the first-run
  /// steps and anything being typed in stay, and the link waits behind them
  /// until they close.
  Future<void> _openLinkedPlace() async {
    if (_openingLinkedPlace) return;
    _openingLinkedPlace = true;
    try {
      // After the frame, so the first-run steps a first start opens are up.
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
      if (await _routeLeftOverPage() case final left?) {
        unawaited(left.popped.then((_) => _onLinkedPlace()));
        return;
      }
      if (!mounted) return;
      switch (widget.deepLinks?.takePlace()) {
        case AppPlace.notebooks:
          _showNotebooksFromLink();
        case null:
          return;
      }
    } finally {
      _openingLinkedPlace = false;
    }
  }

  /// Closes what is over the page that the person could close themselves
  /// (see [_uncoverPage]), and returns what is left over it, or null. The
  /// page is the app's first route; found by that rather than by its
  /// [ModalRoute], whose every change would otherwise build the page again.
  Future<Route<dynamic>?> _routeLeftOverPage() async {
    Route<dynamic>? left;
    var closed = false;
    Navigator.of(context).popUntil((route) {
      if (route.isFirst) return true;
      if (_staysOverPage(route)) {
        left = route;
        return true;
      }
      closed = true;
      return false;
    });
    if (closed) await WidgetsBinding.instance.endOfFrame;
    return left;
  }

  /// Notebooks from `kapynotes://notebooks`: the rail's Notebooks on a
  /// tablet, and on a phone the sidebar ☰ opens, over Notes unless a note or
  /// a list is open, which stays as it is under it.
  void _showNotebooksFromLink() {
    if (widget.folders == null) return;
    if (_notebooksOnRail) return _showNotebooks();
    final open = _sidebarMenu;
    if (open == null) return;
    if (!_phonePageShown && _phoneLevelPage == null) {
      if (_phoneTab != PhoneTab.notes) _selectPhoneTab(PhoneTab.notes);
    }
    open();
  }

  /// A phone's tapped reminder, once the page is up: its note, Tasks with
  /// the task's Details, or its meeting's note.
  void _openReminderTap() {
    final tap = mounted ? widget.reminderTaps?.take() : null;
    if (tap == null) return;
    switch (tap.kind) {
      case ReminderKind.note:
        _openTaskNote(tap.noteId);
      case ReminderKind.task:
        _openTask(tap.recordId);
      case ReminderKind.meeting:
        _openMeeting(tap.recordId);
      case ReminderKind.checkIn:
        if (tap.action == ReminderAction.call) {
          unawaited(_startDayCall(dayOfKey(tap.recordId)));
        } else {
          _openDayEntry(dayOfKey(tap.recordId));
          // A plain tap offers the call over the entry; Write doesn't.
          if (tap.action == null) _dayCallOfferedOn = _selectedId;
        }
    }
  }

  /// The day's entry a plain tap on the question opened, which offers Call
  /// Kapy over it until a word is written in it: see [_offersDayCall].
  String? _dayCallOfferedOn;

  /// Whether [note] shows Call Kapy over it: the entry a plain tap on the
  /// question opened, still without words, while a call is offered.
  bool _offersDayCall(Note note) =>
      _dayCallOfferedOn == note.id &&
      !hasDayWords(note) &&
      _kapyAiOn &&
      widget.prefs.checkIn.callOffered;

  /// [page] with Call Kapy over its foot while [_offersDayCall], [bottom]
  /// above the page's foot; [page] alone otherwise.
  Widget _withDayCall(Note note, Widget page, {required double bottom}) =>
      Stack(
        fit: StackFit.expand,
        children: [
          page,
          Positioned(
            left: 0,
            right: 0,
            bottom: bottom,
            child: ListenableBuilder(
              listenable: widget.notes,
              builder: (context, _) {
                final now = widget.notes.byId(note.id);
                if (now == null || !_offersDayCall(now)) {
                  return const SizedBox.shrink();
                }
                return Center(
                  child: DayCallCapsule(
                    onCall: () {
                      _dayCallOfferedOn = null;
                      unawaited(
                        _startDayCall(widget.days?.shownDayOf(note.id)),
                      );
                    },
                  ),
                );
              },
            ),
          ),
        ],
      );

  /// The latest call from the day's question. Each keeper lets go once its
  /// call stops and what the person said is in the day's entry, also when a
  /// new call takes its place.
  DayCallKeeper? _dayCall;

  /// The day the last call from the question asked about, for its Call
  /// again and Write instead.
  DateTime? _dayCallDay;

  /// The day's question answered with Call Kapy: a call that opens with
  /// Kapy asking how the day was, reads no notes and makes nothing, and
  /// leaves the person's own words in the entry of the [day] it asked about.
  /// Where this device can't talk with Kapy at all, the entry opens to
  /// write instead; on Free, what Pro brings; the first time, what the call
  /// does. Otherwise it ends in a call, or in the call's own sentence on
  /// what's missing (talking switched off, no talk time, no connection, no
  /// microphone) with Write instead beside it.
  Future<void> _startDayCall([DateTime? day]) async {
    if (!mounted) return;
    final ai = _kapyAi;
    if (ai == null || !ai.enabled || !platformTalks) {
      return _openDayEntry(day);
    }
    // Pressed on the question with the app closed: who is signed in, and
    // with it Pro and the note limit, is known only once the account has
    // been read.
    await _accountRead();
    if (!mounted) return;
    if (ai.inCall) return _showCall();
    if (recordingHoldsTalk(context)) return;
    final checkIn = DayCheckIn(
      prefs: widget.prefs.checkIn,
      notes: widget.notes,
      days: widget.days,
    );
    final asked = checkIn.askedDay(day);
    if (checkIn.entryOf(asked) == null && !(_noteLimit?.canCreate ?? true)) {
      unawaited(_explainNoteLimit(creating: true));
      return;
    }
    if (!ai.isPro) {
      final proSeconds =
          widget.account?.billing?.entitlements?.talkTime?.proSeconds ?? 0;
      if (await showKapyTalkPro(context, proSeconds: proSeconds) && mounted) {
        await _kapyUpgrade?.call();
      }
      return;
    }
    final prefs = widget.prefs.checkIn;
    if (!prefs.callIntroShown) {
      if (!await showKapyTalkIntro(context, day: true) || !mounted) return;
      prefs.markCallIntroShown();
    }
    final audio = platformTalkAudio();
    if (audio == null) return;
    _dayCallDay = asked;
    final talk = ai.startTalk(audio, opening: TalkOpening.day);
    if (talk == null) return;
    _dayCall = DayCallKeeper(
      talk: talk,
      day: asked,
      checkIn: checkIn,
      notes: widget.notes,
      onKept: _dayCallKept,
    );
    _kapyPanel.open();
    if (_windowLayout == WindowLayout.phone && _kapySheet == null) {
      FocusManager.instance.primaryFocus?.unfocus();
      _showKapySheet(ai, rest: false);
    }
  }

  /// Once the account the last run left behind has been read, at once when
  /// it already has.
  Future<void> _accountRead() async {
    final account = widget.account;
    if (account == null || account.state != AccountState.restoring) return;
    final read = Completer<void>();
    void changed() {
      if (account.state != AccountState.restoring && !read.isCompleted) {
        read.complete();
      }
    }

    account.addListener(changed);
    try {
      await read.future;
    } finally {
      account.removeListener(changed);
    }
  }

  /// A call's words went into the day's entry: a toast with Open, unless
  /// the entry is already in front of the person.
  void _dayCallKept(DayCallKept kept) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _selectedId == kept.noteId) return;
      Toast.show(
        context,
        'Added to My day',
        action: 'Open',
        onAction: () {
          if (!mounted || widget.notes.byId(kept.noteId) == null) return;
          _openTaskNote(kept.noteId);
          _focusSelectedEditorAtEnd();
        },
      );
    });
  }

  /// The day's question, tapped or answered with Write: the entry of the
  /// [day] it asked about (today when it doesn't say, as from the menu bar)
  /// with the cursor at its end, or a new one under its name, which goes
  /// again if it's left with nothing written. A new one is made in no
  /// notebook, never hidden, and on that day whatever day is on screen.
  void _openDayEntry([DateTime? day]) {
    if (!mounted) return;
    final checkIn = DayCheckIn(
      prefs: widget.prefs.checkIn,
      notes: widget.notes,
      days: widget.days,
    );
    final asked = checkIn.askedDay(day);
    if (checkIn.entryOf(asked) case final entry?) {
      // One a launch made for the tap (see [HomePage.openingNoteId]) goes
      // again unwritten, as one made here does.
      if (entry.isUntouchedDayEntry) {
        _freshNoteIds.add(entry.id);
        _dayEntryIds.add(entry.id);
      }
      _openTaskNote(entry.id);
      _focusSelectedEditorAtEnd();
      return;
    }
    if (!(_noteLimit?.canCreate ?? true)) {
      unawaited(_explainNoteLimit(creating: true));
      return;
    }
    final note = checkIn.makeEntry(asked);
    _freshNoteIds.add(note.id);
    _dayEntryIds.add(note.id);
    final wasHidden = _hiddenMode;
    setState(() {
      _archiveQuery = '';
      _archiveMode = false;
      _trashMode = false;
      _leaveTasks();
      _hiddenMode = false;
      _sidebarTab = SidebarTab.mine;
      _leavePinned();
      _setDrawingsOnly(false);
      _listOverlaid = false;
      _showSpace(LibrarySpace.notes);
      _showMade(note.id);
      _phonePageOpen = true;
    });
    if (wasHidden) _putHiddenAway();
    widget.prefs.lastOpenedNoteId = note.id;
    _focusSelectedEditorAtEnd();
  }

  /// Opens a note made outside the page, as the menu bar panel's capture field
  /// makes one, in a tab of its own.
  void _openNewNote(String id) {
    if (widget.notes.byId(id) == null) return;
    _showSpace(LibrarySpace.notes);
    setState(() => _showMade(id));
  }

  /// [body] is the note's first words, from the ⌘K menu's field. A note made
  /// while a folder's tab is in front, or a phone shows a folder, goes into
  /// that folder. One that isn't [titled] starts as an empty page rather than
  /// under "New Note", as a day tapped on a phone's week opens it (M11).
  bool _createNoteNow({
    bool drawing = false,
    String body = '',
    bool titled = true,
    ValueChanged<String>? onMade,
  }) {
    _startHeldDay();
    final creatingHidden = _hiddenMode;
    final folderId = drawing ? null : _notebookInFront ?? _phoneFolderShown?.id;
    final madeFrom =
        drawing &&
            _windowLayout == WindowLayout.phone &&
            !_drawingsOnly &&
            !_tasksMode &&
            !_calendarMode
        ? _foldersHeading
        : null;
    final blank = drawing || body.isNotEmpty ? null : _blankNoteAlreadyOpen();
    if (blank == null && !(_noteLimit?.canCreate ?? true)) {
      TypeAhead.letGo();
      unawaited(_explainNoteLimit(creating: true));
      return false;
    }
    final note =
        blank ??
        widget.notes.create(
          body: drawing || body.isNotEmpty || !titled ? body : Note.blankBody,
          authored: body.isNotEmpty,
          hidden: creatingHidden,
          drawing: drawing,
        );
    if (blank == null) {
      _freshNoteIds.add(note.id);
    } else if (titled) {
      widget.notes.startAsNew(blank.id);
    } else {
      widget.notes.startAsEmpty(blank.id);
    }
    if (!drawing && !creatingHidden) _writeOnShownDay(note.id);
    if (!drawing) _keepTypingForMade(note.id);
    onMade?.call(note.id);
    if (folderId != null) {
      if (widget.folders?.file([note.id], folderId) case final refusal?) {
        Toast.show(context, folderRefusalText(refusal), isError: true);
      }
    }
    final leavesHidden = _hiddenMode && !creatingHidden;
    setState(() {
      _archiveQuery = '';
      _archiveMode = false;
      _trashMode = false;
      _leaveTasks();
      if (!creatingHidden) _hiddenMode = false;
      // A new note is the person's own, so it is listed where they can see
      // it being written.
      _sidebarTab = SidebarTab.mine;
      _leavePinned();
      _setDrawingsOnly(drawing);
      // And it is written on the page, so a list open over the page goes.
      _listOverlaid = false;
      _showMade(note.id);
      _phonePageOpen = true;
      _drawingMadeFrom = madeFrom;
    });
    if (leavesHidden) _putHiddenAway();
    widget.prefs.lastOpenedNoteId = note.id;
    if (!drawing) _focusSelectedEditorAtEnd();
    if (blank == null) _hintSignedOut();
    return blank == null;
  }

  /// Once on an install, when the third note is made while nobody is signed
  /// in to a build with accounts: a toast that the notes are only on this
  /// device, with Sign in. Gone, by its time or its action, it never returns.
  /// On a phone it waits until the page is put away and the list is back,
  /// never coming up over the note.
  void _hintSignedOut() {
    if (!_signedOut ||
        _wasSignedIn ||
        widget.prefs.signedOutHintShown ||
        widget.notes.notes.length < signedOutHintNotes) {
      return;
    }
    if (_windowLayout == WindowLayout.phone && _phonePageOpen) {
      _signedOutHintWaiting = true;
      return;
    }
    widget.prefs.markSignedOutHintShown();
    Toast.show(
      context,
      // Held to "this device", so a narrow phone breaks it into two
      // full lines rather than leaving a word alone on the second.
      'Your notes are only on this\u00A0device.',
      action: 'Sign in',
      onAction: () => _showSettings(section: SettingsSection.account),
    );
  }

  /// The notes out as a page when the list and the open note last showed
  /// their signs.
  Set<String> _paged = const {};

  /// The titles of the notes out as a page, as last seen: a note deleted on
  /// another device has none left to say which page went off.
  final _pagedTitles = <String, String>{};

  NotePages? _pagesWatched;
  StreamSubscription<List<(String, PageOffReason)>>? _wentOff;

  /// A page made or switched off shows, or takes away, its note's sign.
  void _followPages() {
    final pages = widget.account?.pages;
    if (!identical(pages, _pagesWatched)) {
      unawaited(_wentOff?.cancel());
      _pagesWatched = pages;
      _wentOff = pages?.wentOff.listen(_saySwitchedOff);
    }
    final all = pages?.all ?? const <LivePage>[];
    for (final page in all) {
      final note = widget.notes.byId(page.noteId);
      if (note != null) _pagedTitles[page.noteId] = note.name;
    }
    final paged = {for (final page in all) page.noteId};
    if (setEquals(paged, _paged)) return;
    setState(() => _paged = paged);
  }

  /// Pages a change from another device switched off, said once.
  void _saySwitchedOff(List<(String, PageOffReason)> went) {
    var told = false;
    for (final (noteId, reason) in went) {
      final title = _pagedTitles.remove(noteId);
      final said = _pagesWatched?.takeSaidHere(noteId) ?? false;
      if (said || told || title == null || !mounted) continue;
      told = true;
      final because = switch (reason) {
        PageOffReason.hidden => 'is hidden',
        PageOffReason.trashed => 'is in the trash',
        PageOffReason.deleted => 'was deleted',
      };
      Toast.show(
        context,
        'The page of “$title” is off, because the note $because.',
      );
    }
  }

  /// What of [note] is out, for its sign in the list and under its title.
  SharedSign? _sharedSignOf(Note note) => SharedSign.of(
    note,
    sharing: widget.account?.sharing,
    pages: widget.account?.pages,
  );

  /// A device that has been signed in had its notes in the account too, so
  /// the hint that they are only on this device is never for it, and signed
  /// out it asks to sign in again.
  void _rememberSignedIn() {
    if (widget.account?.state == AccountState.ready) {
      widget.prefs.markWasSignedIn();
    }
  }

  /// How many notes the signed-out hint waits for.
  static const int signedOutHintNotes = 3;

  /// Whether the signed-out hint is due once a phone's page is put away.
  bool _signedOutHintWaiting = false;

  /// The note already on screen, when asking for a new one would only produce
  /// a second one exactly like it.
  ///
  /// An empty note *is* the new note — making another leaves a blank behind on
  /// every device, and the reader has to work out which of the two they are
  /// in. So the caret goes back into this one instead, and the list stops
  /// filling up with notes nobody wrote.
  ///
  /// Three notes are never reused however blank they are. An archived one is
  /// not in the list a new note appears in. A shared one belongs to a space:
  /// "new note" means one of your own, not another empty line in somebody
  /// else's. And a note holding a picture or a recording is not empty, whatever
  /// its text says — [Note.isEmpty] only reads the body.
  Note? _blankNoteAlreadyOpen() {
    if (_archiveMode || _trashMode) return null;
    final note = widget.notes.byId(_selectedId);
    return note != null && _isBlankPage(note) ? note : null;
  }

  /// Whether [note] is still a blank page, which a new note may as well be.
  /// See [_blankNoteAlreadyOpen].
  bool _isBlankPage(Note note) {
    if (note.isArchived || note.isShared || note.isTrashed) return false;
    if (note.isHidden != _hiddenMode) return false;
    if (!note.isEmpty || note.attachments.isNotEmpty) return false;
    // A blank canvas was chosen as one: "new note" means a page to write on.
    if (note.isDrawing) return false;
    // Nobody can type into it, so it is not the new note either.
    return !_limitHolds(note);
  }

  /// Prints the open note, or null when no note is open.
  VoidCallback? get _printOpenNote {
    final note = _shownNote(_selectedId);
    return note == null ? null : () => unawaited(_printNote(note));
  }

  Future<void> _printNote(Note note) async {
    final blobs = widget.notes.blobs;
    final fetch = widget.account?.imageFetch;
    final printed = await printNote(
      note,
      markdown: widget.prefs.markdownEnabled,
      showResults: widget.prefs.resultsVisible,
      calculationsHidden: widget.notes.calculationsHidden(note.id),
      engine: widget.engines.engine,
      writingFont: widget.prefs.writingFont,
      day: _ownDayOf(note),
      imageBytes: (hash) async =>
          await blobs.read(hash) ?? await fetch?.call(hash),
    );
    if (printed || !mounted) return;
    Toast.show(
      context,
      "This device can't print",
      icon: KapyIcons.errorOutlined,
    );
  }

  /// Exports the open note, or null when no note is open.
  VoidCallback? get _exportOpenNote {
    final note = _shownNote(_selectedId);
    return note == null ? null : () => unawaited(_exportNote(note));
  }

  /// Asks which format, then exports [note] in it. Only what this device
  /// holds goes in: a picture that isn't here says so instead.
  void _saveAsFileById(String id) {
    if (widget.notes.byId(id) case final note?) unawaited(_exportNote(note));
  }

  Future<void> _exportNote(Note note) async {
    final choice = await showNoteExportChooser(context);
    if (choice == null || !mounted) return;
    await runNoteExport(context, choice, _exportRequest(note));
  }

  /// [note] as it reads on screen, for a file or for Share's text.
  NoteExportRequest _exportRequest(Note note) => NoteExportRequest(
    note: note,
    markdown: widget.prefs.markdownEnabled,
    showResults: widget.prefs.resultsVisible,
    calculationsHidden: widget.notes.calculationsHidden(note.id),
    engine: widget.engines.engine,
    writingFont: widget.prefs.writingFont,
    day: _ownDayOf(note),
    bytesOf: widget.notes.blobs.read,
  );

  /// What the archive shortcut does to the note that is open.
  ///
  /// The rule the notes list follows too: the key does what that note's own
  /// glyph does. In the list it files the note away; in the archive and
  /// Hidden, where there is nothing left to file, it deletes; and in
  /// Recently deleted it deletes for good, behind the question that always
  /// asks. Null where no note is open, or where a shared one is not this
  /// reader's to change.
  VoidCallback? get _removeOpenNote {
    final id = _selectedId;
    if (id == null || !_canEditNote(_shownNote(id))) return null;
    return _specialMode
        ? () => unawaited(_deleteNote(id))
        : () => _archiveNote(id);
  }

  void _archiveNote(String id) => _archiveNotes([id]);

  /// Files notes away: one from its row or the keyboard, or every picked one
  /// the reader may change, in one go.
  void _archiveNotes(List<String> ids) {
    final going = [
      for (final id in ids)
        if (_canEditNote(widget.notes.byId(id))) id,
    ];
    if (going.isEmpty) return;
    _letGo(going, pageGoes: false);
    final archivingSelected = going.contains(_selectedId);
    final reopen = archivingSelected ? _selectedId : null;
    final place = reopen == null ? null : _workspace.placeOf(reopen);
    final title = _touchLayout && going.length == 1
        ? widget.notes.byId(going.single)?.title.trim()
        : null;
    final archived = widget.notes.archiveAll(going);
    _picks.clear();
    if (archivingSelected) _afterOpenNoteLeft();
    final inItsPlace = _selectedId;
    Toast.show(
      context,
      switch (title) {
        null when going.length == 1 => 'Moved to Archive',
        null => 'Moved ${going.length} notes to Archive',
        '' => 'Archived',
        _ => 'Archived “$title”',
      },
      icon: archiveIcon,
      action: 'Undo',
      onAction: () {
        widget.notes.undoArchive(archived);
        _reopenInItsPlace(reopen, place, inItsPlace);
      },
      secondAction: _touchLayout ? null : 'View',
      onSecondAction: () => _viewArchived(going.first),
    );
  }

  /// What a toast adds when hiding or deleting [ids] takes pages off with
  /// them, or null when none had one.
  String? _pagesOffLine(Iterable<String> ids) {
    final pages = widget.account?.pages;
    if (pages == null) return null;
    final all = ids.toList();
    return pagesOffLine(
      notes: all.length,
      pages: all.where((id) => pages.pageOf(id) != null).length,
      offline: widget.account?.sharing?.isOffline ?? false,
    );
  }

  /// Forgets what the page kept for notes that are leaving the list. A note
  /// hidden, put in the trash or deleted takes its page with it ([pageGoes]);
  /// one archived keeps it.
  void _letGo(Iterable<String> ids, {bool pageGoes = true}) {
    final pages = widget.account?.pages;
    for (final id in ids) {
      if (pageGoes) pages?.saidHere(id);
      if (id == _untouchedWelcomeId) _untouchedWelcomeId = null;
    }
  }

  /// What follows the open note leaving the list, archived, hidden or
  /// deleted: its tab closed as × would close it, and the tab beside it is
  /// in front, with the keyboard on a desktop. Nothing else opens, so with no
  /// tab left a desktop shows its empty page and a phone goes back to the
  /// list.
  void _afterOpenNoteLeft() {
    widget.prefs.lastOpenedNoteId = _selectedId;
    if (_selectedId == null) {
      if (_touchLayout) _closePhonePage();
      return;
    }
    if (!_touchLayout) _focusSelectedEditorHere();
  }

  void _restoreNote(String id) => _restoreNotes([id]);

  /// Returns archived notes to the list, one or every picked one.
  void _restoreNotes(List<String> ids) {
    final going = [
      for (final id in ids)
        if (_canEditNote(widget.notes.byId(id))) id,
    ];
    if (going.isEmpty) return;
    final index = _visibleNotes.indexWhere((note) => note.id == _selectedId);
    widget.notes.restoreAll(going);
    _picks.clear();
    Toast.show(
      context,
      going.length == 1 ? 'Note restored' : '${going.length} notes restored',
      icon: restoreIcon,
    );
    if (going.contains(_selectedId)) _openNearby(index);
  }

  void _putBackNote(String id) => _putBackNotes([id]);

  /// Takes notes out of Recently deleted, back where they were: one from its
  /// row or its page, or every picked one.
  void _putBackNotes(List<String> ids) {
    final going = [
      for (final id in ids)
        if (widget.notes.byId(id) case final note?
            when note.isTrashed && _canEditNote(note))
          note,
    ];
    if (going.isEmpty) return;
    final index = _visibleNotes.indexWhere((note) => note.id == _selectedId);
    widget.notes.putBackAll([for (final note in going) note.id]);
    _picks.clear();
    final note = widget.notes.byId(going.first.id);
    Toast.show(
      context,
      going.length > 1
          ? 'Put back ${going.length} notes'
          : note?.isArchived ?? false
          ? 'Put back in Archive'
          : note?.isHidden ?? false
          ? 'Put back in Hidden Notes'
          : 'Put back in Notes',
      icon: restoreIcon,
    );
    if (going.any((note) => note.id == _selectedId)) _openNearby(index);
  }

  /// Opens the note now at [index] of the list on screen, or the last one,
  /// once the open note has gone from the archive or Hidden Notes.
  void _openNearby(int index) {
    final remaining = _visibleNotes;
    final next = remaining.isEmpty
        ? null
        : remaining[index.clamp(0, remaining.length - 1)].id;
    setState(() => _setSelectedId(next));
    widget.prefs.lastOpenedNoteId = next;
  }

  Future<void> _hideNote(String id) => _hideNotes([id]);

  /// Moves the reader's own notes behind Hidden Notes, one or every picked
  /// one, once Hidden Notes is set up.
  Future<void> _hideNotes(List<String> ids) async {
    bool hides(Note? note) =>
        note != null &&
        !note.isArchived &&
        !note.isHidden &&
        !note.isShared &&
        !note.isTrashed;
    if (!ids.any((id) => hides(widget.notes.byId(id)))) return;
    if (_hiddenAuthBusy) return;
    setState(() => _hiddenAuthBusy = true);
    final configured = await widget.hiddenNotesGate.ensureConfigured(context);
    if (!mounted) return;
    setState(() => _hiddenAuthBusy = false);
    if (!configured) return;

    final going = [
      for (final id in ids)
        if (hides(widget.notes.byId(id))) id,
    ];
    if (going.isEmpty) return;
    _letGo(going);
    final hidingSelected = going.contains(_selectedId);
    final pagesOff = _pagesOffLine(going);
    widget.notes.hideAll(going);
    _picks.clear();
    final shortcut = widget.shortcuts
        .hintFor(ShortcutAction.toggleHiddenFolder)
        ?.keycapLabel;
    final them = going.length == 1 ? 'it' : 'them';
    final discovery = AppPlatform.hasPointer && shortcut != null
        ? 'Press $shortcut to find $them.'
        : widget.prefs.hiddenFolderVisible
        ? 'Choose Hidden in the notes filter to find $them.'
        : 'Show it from Settings to find $them.';
    Toast.show(
      context,
      '${going.length == 1 ? 'Moved to Hidden Notes' : 'Moved ${going.length} notes to Hidden Notes'}'
      '. ${pagesOff ?? discovery}',
      icon: hiddenIcon,
    );
    if (hidingSelected) _afterOpenNoteLeft();
  }

  void _unhideNote(String id) => _unhideNotes([id]);

  /// Returns hidden notes to the ordinary list, one or every picked one.
  void _unhideNotes(List<String> ids) {
    final going = [
      for (final id in ids)
        if (widget.notes.byId(id)?.isHidden ?? false) id,
    ];
    if (going.isEmpty) return;
    final index = _visibleNotes.indexWhere((note) => note.id == _selectedId);
    widget.notes.unhideAll(going);
    _picks.clear();
    Toast.show(
      context,
      going.length == 1
          ? 'Moved to Notes'
          : 'Moved ${going.length} notes to Notes',
      icon: unhideIcon,
    );
    if (going.contains(_selectedId)) _openNearby(index);
  }

  void _togglePinnedNote(String id) =>
      _pinNotes([id], pinned: !widget.notes.isPinned(id));

  /// Pins notes, or unpins them: one from its row, or every picked one.
  void _pinNotes(List<String> ids, {required bool pinned}) {
    final changed = widget.notes.pinAll(ids, pinned: pinned);
    if (changed == 0) return;
    _picks.clear();
    final count = changed == 1 ? 'Note' : '$changed notes';
    Toast.show(
      context,
      pinned ? '$count pinned' : '$count unpinned',
      icon: KapyIcons.pinOutlined,
    );
  }

  /// Does what was chosen for the picked notes, to the ones the list says
  /// it applies to.
  void _actOnPicked(PickedAction action, List<String> ids) {
    switch (action) {
      case PickedAction.openTabs:
        _openInNewTabs(ids);
        _picks.clear();
      case PickedAction.pin || PickedAction.unpin:
        _pinNotes(ids, pinned: action == PickedAction.pin);
      case PickedAction.hide:
        unawaited(_hideNotes(ids));
      case PickedAction.unhide:
        _unhideNotes(ids);
      case PickedAction.archive:
        _archiveNotes(ids);
      case PickedAction.restore:
        _restoreNotes(ids);
      case PickedAction.putBack:
        _putBackNotes(ids);
      case PickedAction.delete:
        unawaited(_deletePicked(ids));
      case PickedAction.deleteNow:
        unawaited(_deleteNow(ids));
    }
  }

  void _onPicksChanged() {
    if (mounted) setState(() {});
  }

  /// Deletes one note: see [_forget]. One of the reader's own goes to
  /// Recently deleted on every device it syncs to, and one already there
  /// goes for good, behind [_deleteNow]'s question. A note somebody else
  /// shares with this account only leaves its own notes. A question goes
  /// first while the person wants one ([LayoutPrefs.askBeforeDeleting]),
  /// offering not to be asked again, and always for a note shared with
  /// others and for Kapy AI's step ([ask]). Otherwise Undo is the way back.
  Future<void> _deleteNote(String id, {bool ask = false}) async {
    final note = widget.notes.byId(id);
    if (note == null || !_canRemoveNote(note)) return;
    final owner = _sharedBy(note);
    if (note.isTrashed && owner == null) return _deleteNow([id]);
    final always = ask || _sharedWithOthers(note);
    if (always || widget.prefs.askBeforeDeleting) {
      final title = note.name.trim();
      final name = title.isEmpty ? 'this note' : '"$title"';
      final confirmed = await _confirmDelete(
        title: owner == null ? 'Delete note?' : 'Remove from your notes?',
        body: owner == null
            ? 'Moves $name to Recently deleted. You can put it back for 30 '
                  'days.'
            : 'Removes $name from your notes, and from your other devices '
                  'once they are up to date. $owner and '
                  "everyone it's shared with keep it.",
        action: owner == null ? 'Delete' : 'Remove',
        canStopAsking: !always,
      );
      if (!confirmed || !mounted) return;
    }
    _forget([id]);
  }

  /// Whether deleting [note] asks first, as [_deleteNote] does when no
  /// step of Kapy AI's asked for it, so its menu item ends in an ellipsis.
  bool _asksToDelete(Note note) =>
      widget.prefs.askBeforeDeleting || _sharedWithOthers(note);

  /// Whether [note] is in a space shared with other people, theirs or this
  /// account's: deleting it asks first, whatever Settings says.
  bool _sharedWithOthers(Note note) =>
      widget.account?.sharing?.spaceOf(note)?.isTeam ?? false;

  /// Who owns [note]'s shared space, when that is somebody else. Only they
  /// delete it for everyone; here it only leaves this account's notes.
  String? _sharedBy(Note? note) {
    final space = note == null ? null : widget.account?.sharing?.spaceOf(note);
    if (space == null || !space.isTeam || space.isOwner) return null;
    return space.shortNameOf(space.ownerId);
  }

  /// What deleting [ids] does, said before it happens.
  String _deleteBody(List<String> ids) {
    final theirs = ids
        .where((id) => _sharedBy(widget.notes.byId(id)) != null)
        .length;
    const shared =
        'Notes shared with you are removed from your notes, and from your '
        'other devices once they are up to date. Their owners keep them.';
    if (theirs == 0) {
      return 'Moves ${_noteCount(ids.length).toLowerCase()} to Recently '
          'deleted. You can put ${ids.length == 1 ? 'it' : 'them'} back for '
          '30 days.';
    }
    if (theirs == ids.length) return shared;
    return 'Moves your own notes to Recently deleted, where you can put them '
        'back for 30 days. $shared';
  }

  /// Deletes everything in the archive.
  Future<void> _deleteAllArchived() async {
    final ids = widget.notes.archivedNotes
        .where((note) => _canEditNote(note))
        .map((note) => note.id)
        .toList();
    if (ids.isEmpty) return;
    final removed = _sharedByOthers(ids);
    final confirmed = await _confirmDelete(
      title: 'Delete all archived notes?',
      body: _deleteBody(ids),
      action: removed == ids.length ? 'Remove all' : 'Delete all',
    );
    if (!confirmed || !mounted) return;
    _forget(ids);
  }

  /// Deletes picked notes. One goes as its row's Delete does; several ask,
  /// with how many, except on a computer when none of them is shared with
  /// others and the person doesn't want to be asked: those go with Undo.
  Future<void> _deletePicked(List<String> picked) async {
    if (picked.length == 1) return _deleteNote(picked.single);
    final ids = picked
        .where((id) => _canRemoveNote(widget.notes.byId(id)))
        .toList();
    if (ids.isEmpty) return;
    final shared = ids.any(
      (id) => switch (widget.notes.byId(id)) {
        final note? => _sharedWithOthers(note),
        null => false,
      },
    );
    if (AppPlatform.isDesktop && !shared && !widget.prefs.askBeforeDeleting) {
      _forget(ids);
      _picks.clear();
      return;
    }
    final removed = _sharedByOthers(ids);
    final theirs = removed == ids.length;
    final confirmed = await _confirmDelete(
      title: theirs
          ? 'Remove from your notes?'
          : ids.length == 1
          ? 'Delete note?'
          : 'Delete ${ids.length} notes?',
      body: _deleteBody(ids),
      action: theirs ? 'Remove' : 'Delete',
    );
    if (!confirmed || !mounted) return;
    _forget(ids);
    _picks.clear();
  }

  /// Deletes notes in Recently deleted for good: one from its row or page,
  /// every picked one, or, [emptying], all of them. It always asks first.
  Future<void> _deleteNow(List<String> ids, {bool emptying = false}) async {
    final going = _goingNow(ids, emptying: emptying);
    if (going.isEmpty) return;
    final own = [
      for (final note in going)
        if (_sharedBy(note) == null) note,
    ];
    const shared =
        'Notes shared with you are only removed from your notes. Their '
        'owners keep them.';
    final title = own.firstOrNull?.title.trim() ?? '';
    final confirmed = await _confirmDelete(
      title: own.isEmpty
          ? 'Remove from your notes?'
          : own.length == 1
          ? 'Delete note for good?'
          : 'Delete ${own.length} notes for good?',
      body: own.isEmpty
          ? shared
          : [
              own.length == 1
                  ? 'Deletes ${title.isEmpty ? 'this note' : '"$title"'} from '
                        'every synced device, with its pictures and '
                        'recordings.'
                  : 'Deletes them from every synced device, with their '
                        'pictures and recordings.',
              if (own.length < going.length) shared,
            ].join(' '),
      action: 'Delete',
    );
    if (!confirmed || !mounted) return;
    _forget([for (final note in going) note.id]);
    _picks.clear();
  }

  /// Which of [ids] Delete now takes: the reader's own deleted notes and,
  /// [emptying], the ones an owner deleted from a space shared with the
  /// reader, which only leave the reader's notes.
  List<Note> _goingNow(Iterable<String> ids, {required bool emptying}) => [
    for (final id in ids)
      if (widget.notes.byId(id) case final note?
          when note.isTrashed &&
              (_sharedBy(note) == null
                  ? _canEditNote(note)
                  : emptying && _canRemoveNote(note)))
        note,
  ];

  /// What Empty takes out of Recently deleted. Empty is off while it is
  /// nothing.
  List<String> get _emptiable => [
    for (final note in _goingNow(
      widget.notes.trashedNotes.map((note) => note.id),
      emptying: true,
    ))
      note.id,
  ];

  /// Empties Recently deleted.
  Future<void> _emptyTrash() => _deleteNow(_emptiable, emptying: true);

  /// How many of [ids] somebody else shares with this account.
  int _sharedByOthers(List<String> ids) =>
      ids.where((id) => _sharedBy(widget.notes.byId(id)) != null).length;

  /// The part every delete shares: take the notes out of every list, drop
  /// whatever the selection and the editor were holding onto, and say so,
  /// with Undo. The reader's own notes go to Recently deleted. Ones already
  /// there, and ones somebody else shares, go for good once the toast does,
  /// with the pictures and recordings nothing else refers to; until then
  /// nothing of them has changed. Undo puts them all back as they were, the
  /// open one open again on a desktop's page, and the app being killed
  /// keeps them. Leaving the app ends the toast as its time running out
  /// would: see [Toast.giveUpUndo].
  void _forget(List<String> ids) {
    final removing = ids.toSet();
    final removed = _sharedByOthers(ids);
    final forGood = {
      for (final id in ids)
        if (widget.notes.byId(id) case final note?
            when note.isTrashed || _sharedBy(note) != null)
          id,
    };
    final trashing = [
      for (final id in ids)
        if (!forGood.contains(id)) id,
    ];
    final pagesOff = _pagesOffLine(trashing);
    _letGo(removing);
    final losingSelected = removing.contains(_selectedId);
    final reopen = losingSelected ? _selectedId : null;
    final place = reopen == null ? null : _workspace.placeOf(reopen);
    final notes = widget.notes..holdDelete(forGood);
    final trashed = notes.trashAll(trashing);
    _picks.drop(removing);
    setState(() {
      if (losingSelected && _ownPage) {
        _setSelectedId(_visibleNotes.firstOrNull?.id);
      }
    });
    if (losingSelected && _ownPage) {
      widget.prefs.lastOpenedNoteId = _selectedId;
    } else if (losingSelected) {
      _afterOpenNoteLeft();
    }
    final inItsPlace = _selectedId;
    final emptied = forGood.length - removed;
    final gone = emptied == 1 ? 'Note deleted' : '$emptied notes deleted';
    final said = emptied == 0
        ? forgottenMessage(deleted: trashing.length, removed: removed)
        : removed == 0
        ? gone
        : '$gone, and $removed removed from your notes';
    Toast.show(
      context,
      pagesOff == null ? said : '$said. $pagesOff',
      icon: trashing.isEmpty ? deleteIcon : trashIcon,
      action: 'Undo',
      onAction: () {
        notes
          ..undoDelete(forGood)
          ..undoTrash(trashed);
        _reopenInItsPlace(reopen, place, inItsPlace);
      },
      onGone: () {
        if (forGood.isEmpty) return;
        notes.deleteAll(forGood);
        // The notes are gone, so their attachments have no owner. See
        // [NotesStore.sweepBlobs] for why this is the only place that counts.
        unawaited(notes.sweepBlobs());
      },
    );
  }

  /// Opens [reopen] again where it was, at [place] among the tabs, once an
  /// Undo has brought it back: unless something else has been opened since
  /// [inItsPlace] took its place.
  void _reopenInItsPlace(
    String? reopen,
    EditorPlace? place,
    String? inItsPlace,
  ) {
    if (reopen == null || !mounted || _selectedId != inItsPlace) return;
    setState(() {
      if (_ownPage) return _setSelectedId(reopen);
      final previous = _selectedId;
      if (place == null) {
        _workspace.open(reopen);
      } else {
        _workspace.restore(reopen, place);
      }
      _adoptWorkspaceSelection(
        previous,
        keepList: _touchLayout && !_phonePageOpen,
      );
    });
    widget.prefs.lastOpenedNoteId = reopen;
  }

  static String _noteCount(int count) =>
      count == 1 ? 'This note' : 'These $count notes';

  /// One question, asked the same way every time, with the destructive answer
  /// marked as one.
  ///
  /// [canStopAsking] adds "Don’t ask again", for one note at a time only.
  /// Ticked, it counts once the answer is yes; deleting several notes at once
  /// always asks.
  Future<bool> _confirmDelete({
    required String title,
    required String body,
    required String action,
    bool canStopAsking = false,
    ValueListenable<bool>? stillAsked,
  }) async {
    var stopAsking = false;
    final answer = await showDialog<bool>(
      context: context,
      builder: (context) => _ClosesWhenMoot(
        stillAsked: stillAsked,
        child: AlertDialog(
          title: Text(title),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 380),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  body,
                  style: TextStyle(
                    fontSize: AppTypeScale.control,
                    color: context.palette.textPrimary,
                    height: 1.4,
                  ),
                ),
                if (canStopAsking) ...[
                  const SizedBox(height: 10),
                  StatefulBuilder(
                    builder: (context, setState) => CheckboxListTile(
                      key: const ValueKey('delete-stop-asking'),
                      value: stopAsking,
                      onChanged: (value) =>
                          setState(() => stopAsking = value ?? false),
                      controlAffinity: ListTileControlAffinity.leading,
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      title: Text(
                        'Don’t ask again',
                        style: TextStyle(
                          fontSize: AppTypeScale.control,
                          color: context.palette.textPrimary,
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            QuietTextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              key: const ValueKey('confirm-delete'),
              onPressed: () => Navigator.of(context).pop(true),
              style: KapyTheme.destructiveButton(context),
              child: Text(action),
            ),
          ],
        ),
      ),
    );
    final confirmed = answer ?? false;
    if (confirmed && stopAsking) widget.prefs.askBeforeDeleting = false;
    return confirmed;
  }

  void _toggleArchive() => _toggleShown(NotesShow.archive);

  /// Opens Archive or Recently deleted on its first note, or leaves it for
  /// the notes.
  void _toggleShown(NotesShow show) {
    _picks.clear();
    final wasHidden = _hiddenMode;
    setState(() {
      final entering = _show != show;
      _archiveMode = entering && show == NotesShow.archive;
      _trashMode = entering && show == NotesShow.trash;
      _hiddenMode = false;
      _archiveQuery = '';
      if (entering) {
        _setSelectedId(_narrowed(_collection).firstOrNull?.id);
      } else {
        _backFromShown(_selectedId);
      }
    });
    if (wasHidden) _putHiddenAway();
    widget.prefs.lastOpenedNoteId = _selectedId;
  }

  /// Back from Archive, Hidden Notes or Recently deleted: in Drawings to its
  /// own page with nothing open, and elsewhere to the day's tabs as they were.
  void _backFromShown(String? previous) {
    if (_drawingsOnly) return _setSelectedId(null);
    _workspace.reconcile(_rowNoteIds);
    _adoptWorkspaceSelection(previous);
  }

  /// The archive toast's View: Notes with Archive chosen, on the note that
  /// was just filed there.
  void _viewArchived(String id) {
    if (!mounted || !(widget.notes.byId(id)?.isArchived ?? false)) return;
    _showSpace(LibrarySpace.notes);
    _toggleArchive();
    setState(() => _setSelectedId(id));
    widget.prefs.lastOpenedNoteId = id;
  }

  Future<void> _toggleHiddenNotes() async {
    if (_hiddenMode) {
      _leaveHiddenNotes();
      return;
    }
    if (_hiddenAuthBusy) return;
    setState(() => _hiddenAuthBusy = true);
    final unlocked = await widget.hiddenNotesGate.unlock(context);
    if (!mounted) return;
    setState(() => _hiddenAuthBusy = false);
    if (!unlocked) return;

    _picks.clear();
    setState(() {
      _archiveMode = false;
      _trashMode = false;
      _hiddenMode = true;
      _archiveQuery = '';
      _setSelectedId(_narrowed(widget.notes.hiddenNotes).firstOrNull?.id);
    });
    widget.prefs.lastOpenedNoteId = _selectedId;
  }

  /// Leaves Hidden Notes, as the app goes to the background too, which locks
  /// them: a hidden note's photo or video open full screen over the app goes
  /// with them.
  void _leaveHiddenNotes() {
    if (!_hiddenMode || !mounted) return;
    FullScreenMedia.closeAll();
    final previous = _selectedId;
    _picks.clear();
    setState(() {
      _hiddenMode = false;
      _archiveQuery = '';
      _backFromShown(previous);
    });
    _putHiddenAway();
    widget.prefs.lastOpenedNoteId = _selectedId;
  }

  /// What Hidden Notes hold goes with them once they lock, whichever way
  /// they were left: a panel beside a hidden note, its recording still
  /// playing, and, while a talk is open, what that talk read.
  void _putHiddenAway() {
    _followVisit();
    _hushHidden();
    _kapyAi?.talk?.hiddenClosed();
  }

  /// Stops a recording from Hidden Notes as they lock, playing or on its
  /// way: its note and its panel close then, and what it says must not go
  /// on aloud either.
  void _hushHidden() {
    final player = widget.player;
    if (player == null) return;
    final hidden = {
      for (final note in widget.notes.hiddenNotes)
        for (final ref in note.attachments)
          if (ref is NoteVoiceRef) ref.hash,
    };
    if (hidden.contains(player.activeHash) || hidden.any(player.isOpening)) {
      unawaited(player.stop());
    }
  }

  /// The Hidden Notes shortcut: Notes with Hidden chosen, behind its gate,
  /// whether or not the filter lists Hidden; or, from Hidden, back out.
  Future<void> _toggleHiddenFromShortcut() async {
    if (_hiddenMode) return _leaveHiddenNotes();
    await _toggleHiddenNotes();
    if (!mounted || !_hiddenMode) return;
    setState(() {
      _leaveTasks();
      _setDrawingsOnly(false);
      _sidebarTab = SidebarTab.mine;
    });
  }

  /// Chooses which notes the list shows, from the notes filter.
  void _setShow(NotesShow show) {
    _pinnedOnly = false;
    switch (show) {
      case NotesShow.all:
        if (_archiveMode) _toggleArchive();
        if (_trashMode) _toggleShown(NotesShow.trash);
        if (_hiddenMode) _leaveHiddenNotes();
      case NotesShow.archive:
        if (!_archiveMode) _toggleArchive();
      case NotesShow.trash:
        if (!_trashMode) _toggleShown(NotesShow.trash);
      case NotesShow.hidden:
        if (!_hiddenMode) unawaited(_toggleHiddenNotes());
    }
  }

  /// The filter's ✕: All notes, every kind of media ticked. Hidden locks
  /// again on the way out.
  void _clearFilter() {
    _setShow(NotesShow.all);
    _clearNarrowing();
  }

  /// Drops what narrows the list and keeps which notes it shows: a phone's
  /// Archive, Hidden Notes and Recently deleted stay where they are.
  void _clearNarrowing() => setState(() {
    _mediaFilter = NoteMedia.values.toSet();
    _tagFilter = const TagFilter();
    _when = NotesWhen.anyTime;
  });

  void _setWhen(NotesWhen when) => setState(() => _when = when);

  /// The tags the lists offer, in the person's order, each with how many
  /// notes carry it: the archived ones in Archive, and otherwise the rest,
  /// with Hidden's only while Hidden is open. While it is locked no Hidden
  /// note counts and a tag found only on Hidden notes is left out, so
  /// neither gives Hidden away.
  List<TagEntry> _listedTags() {
    final store = widget.tags;
    if (store == null) return const [];
    final notes = widget.notes;
    final counted = _countedNoteIds();
    final open = {
      ...counted,
      for (final note in [...notes.notes, ...notes.archivedNotes]) note.id,
    };
    final counts = <String, int>{};
    final seen = <String>{};
    final shown = <String>{};
    for (final noteId in store.noteIds) {
      for (final tag in store.tagsOf(noteId)) {
        seen.add(tag.id);
        if (open.contains(noteId)) shown.add(tag.id);
        if (counted.contains(noteId)) {
          counts.update(tag.id, (n) => n + 1, ifAbsent: () => 1);
        }
      }
    }
    return [
      for (final tag in store.tags)
        if (!seen.contains(tag.id) || shown.contains(tag.id))
          (tag: tag, count: counts[tag.id] ?? 0),
    ];
  }

  /// The notes a tag's count counts: the archived ones in Archive, the
  /// deleted ones in Recently deleted, and otherwise the rest, with Hidden's
  /// only while Hidden is open.
  Set<String> _countedNoteIds() {
    final listed = _listsAsNote;
    return {
      for (final note
          in _archiveMode || _trashMode
              ? _collection
              : [
                  ...widget.notes.notes,
                  if (_hiddenMode) ...widget.notes.hiddenNotes,
                ])
        if (_listsKind(note) && listed(note)) note.id,
    };
  }

  /// How many of those carry no tag, for No tag.
  int _untaggedCount() => _countedNoteIds()
      .where((noteId) => widget.tags!.tagsOf(noteId).isEmpty)
      .length;

  /// The tag filter as far as the listed tags go.
  TagFilter get _tagsNarrowed =>
      _tagFilter.within([for (final entry in _listedTags()) entry.tag.id]);

  /// A chip's tap: the list, narrowed to that tag alone.
  void _filterToTag(String tagId) {
    setState(() => _tagFilter = TagFilter(ids: {tagId}));
    if (!_listShown) _setListShown(true);
  }

  /// The person's tags around [child], or null where there are none.
  TagShelf? _tagShelf(Widget child) {
    final store = widget.tags;
    if (store == null) return null;
    return TagShelf(
      store: store,
      listed: _listedTags,
      untagged: _untaggedCount,
      isShared: (noteId) => widget.notes.byId(noteId)?.isShared ?? false,
      onFilter: _filterToTag,
      child: child,
    );
  }

  /// Inside the tags' shelf, for Tags… from the Mac's Note menu.
  final _underTags = GlobalKey();

  Widget _withTags(Widget child) {
    final store = widget.tags;
    if (store == null) return child;
    return ListenableBuilder(
      listenable: store,
      child: child,
      builder: (context, child) => TagShelf(
        store: store,
        listed: _listedTags,
        untagged: _untaggedCount,
        isShared: (noteId) => widget.notes.byId(noteId)?.isShared ?? false,
        onFilter: _filterToTag,
        child: TagMarks(
          marksOf: (noteId) => [
            for (final tag in store.tagsOf(noteId)) tagMarkOf(tag),
          ],
          child: KeyedSubtree(key: _underTags, child: child!),
        ),
      ),
    );
  }

  /// Whether opening [note] should place the cursor at its end and raise the
  /// keyboard.
  ///
  /// True of every note but an untouched welcome note, which is there to be
  /// read: jumping to the bottom of it and covering the rest with a keyboard
  /// would show a first-time reader the one part that says nothing.
  bool _readyToTypeIn(Note note) =>
      _canWriteNote(note) &&
      !_editorFocusSuppressed &&
      (_readyToTypeOnOpen || note.id == _typeAsked) &&
      note.id != _untouchedWelcomeId;

  /// Whether a note opened takes the cursor where it was left: Settings'
  /// switch, off by default on a phone or tablet.
  bool get _readyToTypeOnOpen =>
      widget.prefs.readyToTypeOnOpenFor(touch: AppPlatform.isMobile);

  /// Whether the app is on a phone, in any of its layouts.
  bool get _onPhone {
    final view = WidgetsBinding.instance.platformDispatcher.views.first;
    return phoneWindowOf(zoomedSizeOf(view), view.displayFeatures);
  }

  /// Whether a phone's page came from a day or a tab picked, which shows the
  /// day with the keyboard down whatever [_readyToTypeOnOpen] says. A note
  /// opened from a list, or made, ends it.
  bool _readingDay = false;

  /// The note a phone opens to type in whatever [_readyToTypeOnOpen] says,
  /// at the caret it was asked to: a task's, from Open in note.
  String? _typeAsked;

  /// Where opening [note] should put the caret, or null to start a fresh
  /// session at the end of it.
  ///
  /// Only when the note would have been focused at all: a caret restored into
  /// an editor nobody is typing in is a caret nobody can see, and the "Ready
  /// to type on open" switch is the one that decides that.
  int? _resumeCaretIn(Note note) =>
      _readyToTypeIn(note) ? widget.prefs.caretIn(note.id) : null;

  /// Where each note was scrolled to when it was last open, for as long as
  /// a note is open: a tab or a day switched back to shows its note there,
  /// not at the caret. A tab closing or a phone's note page closing lets its
  /// note's place go, so a note opened again from the list is at its caret,
  /// as it was.
  final Map<String, ScrollSpot> _scrolled = {};

  bool _canEditNote(Note? note) {
    if (note == null) return false;
    if (!note.isShared) return true;
    return widget.account?.sharing?.canEdit(note) ?? false;
  }

  /// Whether [note] may leave this account's notes: what it may change, and
  /// a note somebody else shares with it, view-only too.
  bool _canRemoveNote(Note? note) {
    if (note == null) return false;
    if (!note.isShared) return true;
    return widget.account?.sharing?.mayRemove(note) ?? false;
  }

  int _videoAttachmentMaxBytes(Note note) {
    final account = widget.account;
    final space = account?.sharing?.spaceById(note.spaceId);
    // The account entitlement is freshest for a space this user owns, notably
    // immediately after an in-app upgrade. For somebody else's space, their
    // owner-paid limit comes only from the space response.
    return resolveAttachmentMaxBytes(
      accountUserId: account?.user?.id,
      spaceOwnerId: space?.ownerId,
      accountMaxBytes: account?.billing?.entitlements?.attachmentMaxBytes,
      spaceMaxBytes: space?.attachmentMaxBytes,
    );
  }

  NoteLimit? get _noteLimit => widget.account?.noteLimit;

  /// Whether [note]'s content may change: [_canEditNote], and not held
  /// read-only by the note limit. Archiving, restoring and deleting ask only
  /// [_canEditNote] — deleting is the way back under the limit, so a note the
  /// limit holds must never lose it.
  bool _canWriteNote(Note? note) =>
      _canEditNote(note) && !note!.isTrashed && !_limitHolds(note);

  /// [page] under the bar a note in Recently deleted opens with.
  Widget _withTrashBar(Note note, Widget page) {
    if (!note.isTrashed) return page;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TrashedNoteBar(
          phone: _touchLayout,
          onPutBack: _canEditNote(note) ? () => _putBackNote(note.id) : null,
        ),
        Expanded(child: page),
      ],
    );
  }

  bool _limitHolds(Note note) => _noteLimit?.isLocked(note) ?? false;

  /// The notice before a Pro trial ends, at the top of the notes list; null
  /// in a build without accounts. See [TrialNotice].
  TrialNotice? _trialNotice;

  /// Whether the list on screen has the notice's place in it, as last built.
  bool _trialNoticeSlotShown = false;

  /// When a key was last pressed, for a computer's calm: its editor keeps
  /// the focus all along, so a focused field says nothing about typing.
  DateTime? _lastKeyAt;

  bool _noteKey(KeyEvent event) {
    _lastKeyAt = DateTime.now();
    return false;
  }

  void _onTrialNotice() {
    if (mounted) setState(() {});
  }

  /// Nothing in the way of the notice coming up: the app in front, nothing
  /// recorded, none of the system's questions just now, nothing over the
  /// page, no keyboard up, nothing being typed, and the list it sits in on
  /// screen.
  bool _calmForTrialNotice() {
    if (!mounted || !_trialNoticeSlotShown) return false;
    final listOnScreen = switch (_windowLayout) {
      WindowLayout.phone => !_phonePageOpen,
      _ => _listShown,
    };
    if (!listOnScreen) return false;
    // Null before the platform has said, which a desktop may never do.
    final life = WidgetsBinding.instance.lifecycleState;
    if (life != null && life != AppLifecycleState.resumed) return false;
    if (widget.recording?.isRecording ?? false) return false;
    if (SystemQuestions.recent) return false;
    if (ModalRoute.of(context)?.isCurrent == false || BackEntry.anyOpen) {
      return false;
    }
    for (final view in WidgetsBinding.instance.platformDispatcher.views) {
      if (view.viewInsets.bottom > 0) return false;
    }
    if (AppPlatform.isDesktop) {
      final key = _lastKeyAt;
      return key == null ||
          DateTime.now().difference(key) >= const Duration(seconds: 5);
    }
    final focus = FocusManager.instance.primaryFocus?.context;
    return focus == null ||
        (focus.widget is! EditableText &&
            focus.findAncestorWidgetOfExactType<EditableText>() == null);
  }

  /// The offer of the day's question to somebody who had the app before
  /// it, in the trial notice's place. See [CheckInOffer].
  CheckInOffer? _checkInOffer;

  /// The trial notice's calm, with no other notice in the list's place or
  /// beside it, and reminders on this device to ask with.
  bool _calmForCheckInOffer() =>
      _calmForTrialNotice() &&
      _trialNotice?.showing == null &&
      !(widget.storeUpdates?.noticeShown ?? false) &&
      !_deviceWaiting &&
      ReminderScope.maybeOf(context) != null;

  void _askEachDayFromOffer() {
    final offer = _checkInOffer;
    final reminders = ReminderScope.maybeOf(context)?.reminders;
    if (offer == null || reminders == null) return;
    unawaited(
      askEachDayFromOffer(
        context,
        offer: offer,
        prefs: widget.prefs.checkIn,
        reminders: reminders,
      ),
    );
  }

  /// The page that sells Pro, with what somebody came for first, and back.
  /// The future ends when the page closes.
  Future<void> _seePro([ProFocus focus = ProFocus.notes]) async {
    final billing = widget.account?.billing;
    if (billing == null) return;
    await showProSheet(
      context,
      billing: billing,
      signIn: _signInForPro,
      focus: focus,
    );
  }

  /// Follows this device's place: the choice after signing in on a phone,
  /// and "This iPhone syncs now" once it has one.
  DevicePlacesWatch? _placesWatch;

  /// Whether this device waits for a place, for the notes list's line.
  bool _deviceWaiting = false;

  void _onDeviceWaiting() {
    final now = widget.account?.billing?.deviceWaiting ?? false;
    if (now != _deviceWaiting && mounted) setState(() => _deviceWaiting = now);
  }

  /// The notes list's line while this device waits for a place: on a phone
  /// it opens the choice, beside a pointer Account & sync, where the choice
  /// and the card are.
  Widget? _waitingLine() {
    final account = widget.account;
    final billing = account?.billing;
    if (account == null || billing == null || !_deviceWaiting) return null;
    return WaitingLine(
      billing: billing,
      onOpen: AppPlatform.isDesktop
          ? () => _showSettings(section: SettingsSection.account)
          : () => unawaited(showDeviceChoice(context, account: account)),
    );
  }

  /// The trial notice in a list's place for it; on a phone's Home the
  /// update notice whenever the trial's isn't showing; and the offer of the
  /// day's question when neither is.
  Widget? _listNotice({StoreUpdates? updates}) {
    _trialNoticeSlotShown = true;
    final notice = _trialNotice;
    final offer = _checkInOffer;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      notice?.look();
      offer?.look();
    });
    return ListenableBuilder(
      listenable: Listenable.merge([notice, offer, updates]),
      builder: (context, _) {
        if (notice != null && notice.showing != null) {
          return TrialNoticeRow(notice: notice, onSeePro: _seePro);
        }
        if (offer != null && offer.showing) {
          return CheckInOfferRow(offer: offer, onAsk: _askEachDayFromOffer);
        }
        if (updates != null) return StoreUpdateRow(updates: updates);
        if (notice != null) {
          return TrialNoticeRow(notice: notice, onSeePro: _seePro);
        }
        return const SizedBox(width: double.infinity);
      },
    );
  }

  /// Says why the note limit stopped something, and goes where the answer
  /// points: the Pro sheet, or the account pane to sign in first.
  Future<void> _explainNoteLimit({required bool creating}) async {
    final limit = _noteLimit?.limit;
    if (limit == null) return;
    final billing = widget.account?.billing;
    final wantsPro = await showNoteLimitDialog(
      context,
      limit: limit,
      creating: creating,
      canBuy: billing?.canPurchase ?? false,
      trialDays: billing?.newAccountTrialDays,
    );
    if (!mounted || !wantsPro || billing == null) return;
    unawaited(_seePro());
  }

  final DateTime _openedAt = DateTime.now();

  /// The one quiet suggestion for an account from before recovery keys: a
  /// toast, once, never in the first minute and never while somebody is
  /// typing. If the moment does not come, the next change of state tries
  /// again; Settings → Sync keeps the row until a key exists.
  void _offerRecoveryKey() {
    final account = widget.account;
    if (!mounted || account == null || !account.offersRecoveryNudge) return;
    if (DateTime.now().difference(_openedAt) < const Duration(minutes: 1)) {
      return;
    }
    final focus = FocusManager.instance.primaryFocus?.context;
    if (focus?.findAncestorWidgetOfExactType<EditableText>() != null) return;
    if (ModalRoute.of(context)?.isCurrent == false) return;
    account.recoveryNudgeShown();
    Toast.show(
      context,
      'Save a recovery key, so a forgotten passphrase never locks you out.',
      action: 'Set up',
      onAction: () =>
          showKeyChangeDialog(context, account, KeyProofAction.recoveryKey),
    );
  }

  /// Something just added can't sync because the account is full: said once,
  /// over whatever is on screen unless a sheet or dialog is already up, in
  /// which case the next change of state tries again.
  void _tellStorageFull() {
    final account = widget.account;
    final refused = account?.storageFull;
    if (!mounted || account == null || refused == null) return;
    if (ModalRoute.of(context)?.isCurrent == false) return;
    account.storageFullShown();
    unawaited(_showStorageFull(refused));
  }

  Future<void> _showStorageFull(NoteAttachmentRef refused) async {
    final see = await showStorageFullSheet(context, refused);
    if (!see || !mounted) return;
    _showSettings(
      section: SettingsSection.account,
      reveal: 'plan-storage-usage',
    );
  }

  void _onNoteLimitChanged() {
    if (mounted) setState(() {});
  }

  void _updateDocument(
    String id,
    String body,
    List<NoteFormatRange> formats,
    List<NoteAttachmentRef> attachments,
    TextEdit? edit,
  ) {
    if (!_canWriteNote(widget.notes.byId(id))) return;
    widget.account?.sync?.reportTyping(id);
    // Typed in, so it is theirs now. Assigned rather than set: the editor
    // holding the cursor is already mounted, and nothing on screen changes
    // until it is next built.
    if (id == _untouchedWelcomeId) _untouchedWelcomeId = null;
    final before = widget.notes.byId(id);
    widget.notes.updateDocument(id, body, formats, attachments, edit);
    _saveStatus.edited();
    _namer?.typed(id);
    if (before != null && !AppPlatform.isDesktop) _followToToday(before);
  }

  /// On a tablet, the page follows a note on an earlier day's page that an
  /// edit has just moved to today: today's tabs come on screen with its tab
  /// in front, and the editor, the same one, keeps its caret and focus. The
  /// day left keeps its other tabs, and a note that has a day of its own
  /// stays on it. A computer keeps the page as it is ([_holdingOpenNote]).
  void _followToToday(Note before) {
    final id = before.id;
    final after = widget.notes.byId(id);
    final today = _todayShown;
    if (after == null ||
        _ownPage ||
        id != _selectedId ||
        _shownDate == today ||
        _dayOfNote(before) == today ||
        _dayOfNote(after) != today) {
      return;
    }
    final previous = _selectedId;
    final moved = _showRowOf(today);
    if (!(_workspace.open(id) || moved)) return;
    setState(() => _adoptWorkspaceSelection(previous));
  }

  NoteNamer? _namer;

  /// Whether the namer may give [note] a title: this device may write it,
  /// nobody else is in it, and the person is not in its title themselves.
  bool _mayNameNote(Note note) =>
      _canWriteNote(note) &&
      !(_mountedEditorFor(note.id)?.selectionInTitle ?? false) &&
      (!note.isShared ||
          (widget.account?.sync?.caretsFor(note.id).isEmpty ?? true));

  /// The note as the store holds it this instant. An editor reads it on
  /// every edit: another device's words reach the store before the page has
  /// rebuilt around them, and an edit written without them would delete them.
  StoredNoteDocument? _storedDocument(String id) {
    final note = widget.notes.byId(id);
    return note == null
        ? null
        : (
            body: note.body,
            formats: note.formats,
            attachments: note.attachments,
          );
  }

  void _publishPreparedImage(
    String noteId,
    NoteImageRef staged,
    NoteImageRef prepared,
  ) {
    widget.notes.updateAttachment(
      noteId,
      staged.hash,
      (current) => current is NoteImageRef
          ? prepared.copyWith(
              offset: current.offset,
              widthFactor: current.widthFactor,
            )
          : current,
      key: staged.key,
      touch: true,
    );
  }

  void _publishSmallerCopy(
    String noteId,
    NoteVideoRef placeholder,
    NoteVideoRef ready,
  ) {
    widget.notes.updateAttachment(
      noteId,
      placeholder.hash,
      (current) => current is NoteVideoRef
          ? ready.copyWith(
              offset: current.offset,
              widthFactor: current.widthFactor,
            )
          : current,
      key: placeholder.key,
      touch: true,
    );
  }

  /// Where this device's caret is in a shared note, for the people in it.
  /// A personal note has nobody to tell, and costs nothing here.
  void _reportPresence(
    String id,
    TextSelection selection,
    String text, {
    required bool edited,
  }) {
    final sync = widget.account?.sync;
    if (sync == null || !(widget.notes.byId(id)?.isShared ?? false)) return;
    if (!selection.isValid) {
      sync.reportPresence(id, edited: edited);
      return;
    }
    sync.reportPresence(
      id,
      base: selection.baseOffset,
      extent: selection.extentOffset,
      text: text,
      edited: edited,
    );
  }

  /// The pin's toggle, or null where there is no window to float.
  ///
  /// Desktop always, mobile never — and deliberately not conditioned on
  /// window width. A narrow desktop window still has a window; hiding the
  /// control there was the bug this replaced, and a rule stated once cannot
  /// drift between the two toolbars that read it.
  VoidCallback? get _pinToggle =>
      AppPlatform.isDesktop ? widget.prefs.toggleAlwaysOnTop : null;

  /// Null once the pin's shortcut is cleared, which drops the chord from
  /// More rather than leaving it promising a key that does nothing.
  String? get _pinShortcut =>
      widget.shortcuts.hintFor(ShortcutAction.toggleAlwaysOnTop)?.keycapLabel;

  /// Says so when the window starts staying on top of other apps by its keys
  /// or an assistant, or any way but Settings and More, which otherwise
  /// leave nothing but the rail's mark to show it.
  void _onTopChanged() {
    final on = widget.prefs.alwaysOnTop;
    if (on == _onTopWas) return;
    _onTopWas = on;
    if (!on) return Toast.withdraw(_stopKeepingOnTop);
    if (_onTopQuiet || _pinToggle == null || !mounted) return;
    Toast.show(
      context,
      'This window now stays on top of other apps',
      icon: KapyIcons.layersRounded,
      action: 'Undo',
      onAction: _stopKeepingOnTop,
    );
  }

  void _stopKeepingOnTop() => widget.prefs.alwaysOnTop = false;

  /// Keep on top from a line that says what it does as it is chosen, More's
  /// or the Mac's Window menu, so with no toast.
  void _keepOnTopQuietly() {
    _onTopQuiet = true;
    _pinToggle?.call();
    _onTopQuiet = false;
  }

  /// Keep on top as More offers it on the note's page and a folder's.
  KapyMenuAction? get _onTopAction => _pinToggle == null
      ? null
      : KapyMenuAction(
          value: 'on-top',
          label: widget.prefs.alwaysOnTop
              ? 'Stop keeping on top'
              : 'Keep on top',
          icon: KapyIcons.layersRounded,
          hint: _pinShortcut,
        );

  /// The editable chord shown on the notes-list button in both layouts.
  String? get _sidebarShortcut =>
      widget.shortcuts.hintFor(ShortcutAction.toggleSidebar)?.keycapLabel;

  /// What the button leading a page's row does: shows the notes list, or
  /// while only the note shows, brings back everything.
  VoidCallback get _rowListAction =>
      _focusMode ? _toggleFocusMode : _toggleList;
  String get _rowListLabel => _focusMode
      ? 'Show everything'
      : WindowChrome.rowAcross && _listShown
      ? hideListWords
      : showListWords;
  String? get _rowListShortcut => _focusMode
      ? widget.shortcuts.hintFor(ShortcutAction.focusMode)?.keycapLabel
      : _sidebarShortcut;

  /// A page's row, starting past a Mac's own window buttons, which are in
  /// the menu bar in full screen. On Windows and Linux, which have no
  /// buttons there, its first capsule stands at the cards' edge instead
  /// ([RowAtWindowEdge]).
  Widget _clearOfWindowButtons(Widget row) => Padding(
    padding: EdgeInsets.only(left: _pastWindowButtons),
    child: RowAtWindowEdge(child: row),
  );

  /// How far [_clearOfWindowButtons] moves a page's row in: the same in
  /// every state, the row running across the whole window.
  double get _pastWindowButtons => PageToolbar.lead;

  /// Shares whatever note is open, for Share in the page's More and the
  /// avatars of the people it is shared with. Null with nothing selected,
  /// which greys Share.
  VoidCallback? get _shareSelected {
    final id = _selectedId;
    return id == null || _specialMode || _shownNote(id) == null
        ? null
        : () => _shareNote(id);
  }

  /// Everyone the open note is shared with, for the avatars in the title bar.
  /// Empty on a personal note, and while the account is still locked: there is
  /// no roster to read until the keyring is open.
  List<SpaceMember> get _selectedMembers {
    final note = _shownNote(_selectedId);
    final sharing = widget.account?.sharing;
    if (note == null || !note.isShared || sharing == null) return const [];
    return sharing.spaceById(note.spaceId)?.members ?? const [];
  }

  /// Switches the sidebar between the person's own notes and other people's.
  /// The open note stays open: a tab is a way of looking at the list, not a
  /// choice of note.
  void _setSidebarTab(SidebarTab tab) {
    if (tab == _sidebarTab) return;
    _picks.clear();
    setState(() => _sidebarTab = tab);
  }

  /// Opens a person's page in Settings → Sharing from a heading in Shared.
  void _openPerson(String email) => _showSettings(
    section: SettingsSection.sharing,
    sharing: SharingStart.person(email),
  );

  /// Opens Settings → Sharing on Share with someone, from the empty Shared
  /// list.
  void _startSharing() => _showSettings(
    section: SettingsSection.sharing,
    sharing: const SharingStart.picking(),
  );

  /// Whoever else has the open note up right now.
  List<Collaborator> get _selectedPresence {
    final id = _selectedId;
    final sync = widget.account?.sync;
    if (id == null || sync == null || _shownNote(id) == null) return const [];
    return sync.collaboratorsIn(id);
  }

  /// Opens Share for a note. Before the account is unlocked there is no key
  /// to share with, so the sheet offers Sign in in place of the people and
  /// the link, which opens Account & sync on whatever step is missing and
  /// says that step is why it opened; copying and saving work all the same.
  void _shareNote(String id) {
    final note = widget.notes.byId(id);
    final account = widget.account;
    if (note == null || note.isHidden || note.isArchived) return;
    final myDay = isDayEntry(note);
    final day = _ownDayOf(note) ?? note.createdAt.toLocal();
    unawaited(
      showShareDialog(
        context,
        note: note,
        sharing: account?.sharing,
        billing: account?.billing,
        pages: account?.pages,
        out: _shareOut(note),
        myDay: myDay,
        subtitle: myDay ? '${Note.dayEntryTitle} · ${shortDate(day)}' : null,
        // A build with no sync at all has nobody to sign in as.
        onSignIn: account == null
            ? null
            : () => _showSettings(
                section: SettingsSection.account,
                notice: _stepBeforeSharing(account.state),
              ),
      ),
    );
  }

  /// Every way [note] leaves the app from Share besides people and the link.
  ShareOut _shareOut(Note note) {
    final ai = _kapyAi;
    final post = ai != null && _canMakePost(note);
    return ShareOut(
      text: () async => renderNoteShareText(_exportRequest(note).read()),
      saveAsFile: () => _exportNote(note),
      makePost: post ? () => unawaited(ai.makePost(note.id)) : null,
      postSpendsCredit: post && _postSpendsCredit(ai),
      page: _sharePage(note),
    );
  }

  /// [note] as a page: a meeting's chosen parts when it has its notes, or
  /// the note itself; with a meeting's guests to fill in.
  SharePage _sharePage(Note note) {
    NoteMeetingRef? recordOf(Note note) => note.attachments
        .whereType<NoteMeetingRef>()
        .where((ref) => ref.outline != null)
        .firstOrNull;
    final record = recordOf(note);
    final meeting = widget.days?.meetingOf(note.id);
    final (guests, declined, cut) = _guestsOf(meeting);
    return SharePage(
      kind: record == null ? PageKind.note : PageKind.meeting,
      leftOut: record == null
          ? PageLeftOut.of(_exportRequest(note).read())
          : PageLeftOut.none,
      guests: record == null ? const [] : guests,
      declined: record == null ? const [] : declined,
      guestsCut: record != null && cut,
      stillWriting: () => (widget.notes.byId(note.id) ?? note).attachments
          .whereType<NoteMeetingRef>()
          .any(
            (ref) => switch (ref.stage) {
              MeetingNoteStage.words ||
              MeetingNoteStage.outline ||
              MeetingNoteStage.needsSpeech => true,
              _ => false,
            },
          ),
      draft: (parts) => ({required id, required update}) {
        final now = widget.notes.byId(note.id) ?? note;
        final ref = recordOf(now);
        return buildPageDraft(
          print: _exportRequest(now).read(),
          id: id,
          update: update,
          sender: switch (widget.account?.user?.name.trim()) {
            final String name when name.isNotEmpty => name,
            _ => null,
          },
          now: DateTime.now().toUtc(),
          bytesOf: widget.notes.blobs.read,
          drawing: () async => switch (now.drawing) {
            final drawing? when !drawing.isEmpty => drawingPicture(
              drawing.elements,
            ),
            _ => null,
          },
          meeting: ref == null
              ? null
              : MeetingPageSource(
                  record: ref,
                  event: widget.days?.meetingOf(note.id),
                  parts: parts ?? const MeetingParts(),
                ),
          taskDone: (taskId) =>
              widget.tasks?.index.byId(taskId)?.doneAt.v != null,
        );
      },
    );
  }

  /// A meeting's guests for Share: from its event where this device holds
  /// it, without this account, rooms, or those who said no, who come back
  /// as suggestions; otherwise the people the note kept, and whether it may
  /// have kept fewer than there were.
  (List<ShareGuest>, List<ShareGuest>, bool) _guestsOf(NoteMeeting? meeting) {
    if (meeting == null) return (const [], const [], false);
    final key = meetingKey(meeting);
    final event = _calendars
        ?.eventsBetween(
          DateTime.fromMillisecondsSinceEpoch(meeting.start, isUtc: true),
          DateTime.fromMillisecondsSinceEpoch(meeting.end, isUtc: true),
        )
        .where((event) => eventMeetingKeys(event).contains(key))
        .firstOrNull;
    if (event != null) {
      final people = [
        for (final person in event.attendees)
          if (!person.self &&
              !person.room &&
              (person.email?.trim() ?? '').isNotEmpty)
            person,
      ];
      ShareGuest guest(CalendarPerson person) =>
          ShareGuest(email: person.email!.trim(), name: person.name);
      return (
        [
          for (final person in people)
            if (person.response != CalendarResponse.declined) guest(person),
        ],
        [
          for (final person in people)
            if (person.response == CalendarResponse.declined) guest(person),
        ],
        false,
      );
    }
    return (
      [
        for (final person in meeting.people)
          if (person.email.trim().isNotEmpty)
            ShareGuest(email: person.email.trim(), name: person.name),
      ],
      const <ShareGuest>[],
      meeting.people.length >= meetingPeopleMax,
    );
  }

  /// What stands between this account and sharing, as the step Account & sync
  /// is about to show.
  static String _stepBeforeSharing(AccountState state) => switch (state) {
    AccountState.needsProfile => 'Choose your name first to share this note',
    AccountState.needsPassphrase =>
      'Choose a passphrase first to share this note',
    AccountState.locked ||
    AccountState.keysChanged => 'Unlock first to share this note',
    AccountState.needsAccountDecision =>
      'Finish signing in first to share this note',
    AccountState.restoring ||
    AccountState.signedOut ||
    AccountState.ready => 'Sign in first to share this note',
  };

  /// Whether Kapy AI's panel is open, and the note it was opened from.
  final _kapyPanel = KapyAiPanelController();

  /// A list's note beside Tasks.
  late final _taskNotePanel = TaskNotePanelController(widget.prefs);

  /// The phone's Kapy AI page, whose header's New chat starts a new chat.

  /// Which of the timeline's cards are open, for as long as the app runs.
  final _recapFolds = RecapFolds();

  /// Kapy AI, only where the build carries it.
  KapyAi? get _kapyAi => kapyAiAvailable ? widget.kapyAi : null;

  /// The mic in every Kapy AI composer (KAP-924): the voice-note recorder
  /// and speech to text, with the cloud only where cloud transcription is
  /// already on.
  late final DictationController? _dictation = _kapyAi == null
      ? null
      : DictationController(
          recorder: () =>
              AppPlatform.isLinux ? LinuxVoiceRecorder() : VoiceRecorder(),
          live: widget.liveTranslation?.engine,
          language: () =>
              widget.liveTranslation?.from ??
              widget.voicePrefs?.language ??
              WidgetsBinding.instance.platformDispatcher.locale.languageCode
                  .toLowerCase(),
          device: widget.deviceTranscriber,
          cloud: CloudTranscriber(() => widget.account?.speech),
          cloudAllowed: _cloudDictation,
          cloudLanguage: () => widget.voicePrefs?.language,
          recordingOn: () => widget.recording?.isRecording ?? false,
          models: widget.localModels,
          prefs: widget.voicePrefs,
        );

  /// Whether dictation may use the cloud: only for a person who has cloud
  /// transcription on, as Settings › Voice notes says it, signed in, under
  /// the consent they already gave. Dictation never asks for it.
  Future<bool> _cloudDictation() async {
    final speech = widget.account?.speech;
    if (speech == null) return false;
    final engine =
        widget.cloudAccess?.transcription.engine ??
        widget.voicePrefs?.transcriptEngine;
    if (engine != TranscriptEngine.cloud) return false;
    try {
      return (await speech.consent()).isAccepted;
    } catch (_) {
      return false;
    }
  }

  /// Where Kapy AI's actions reach this page.
  late final KapyHost _kapyHost = _HomeKapyHost(this);

  /// A note's name for the panel, as its header and tab say it (KAP-902), or
  /// null for one it may not name: gone, or hidden, since Hidden notes never
  /// reach Kapy AI.
  ({String title, bool archived})? _kapyNoteOf(String id) {
    final note = widget.notes.byId(id);
    return note == null || note.isHidden || note.isTrashed
        ? null
        : (title: note.name, archived: note.isArchived);
  }

  /// The note on screen, which Kapy AI knows is open: none on the Tasks list,
  /// in Kapy AI's large view in place of a tablet's note, on a phone's list
  /// with no note open, or for a note Kapy AI may not read. A note open
  /// beside the Tasks list will count once that panel arrives.
  String? get _kapyNoteOnScreen {
    if (_tasksMode || _calendarMode || _regularLarge) {
      return null;
    }
    if (_windowLayout == WindowLayout.phone && !_phonePageOpen) return null;
    final id = _shownNote(_selectedId)?.id;
    return id != null && _kapyNoteOf(id) != null ? id : null;
  }

  /// Opens a note an answer read: see [_openFromPanel]. A hidden note opens
  /// only while Hidden Notes is open, from its list, and never otherwise.
  void _openKapySource(String id) {
    final note = widget.notes.byId(id);
    if (note == null || note.isTrashed) return;
    if (note.isHidden) {
      if (_hiddenMode) _openFromPage(id);
      return;
    }
    if (_kapyNoteOf(id) == null) return;
    _openFromPanel(id);
  }

  /// Opens a note from a panel on the right where it lives, so its page is
  /// never empty: in Archive, Shared or Drawings when the list on screen
  /// doesn't hold it, as a task's note opens in Shared. The note already
  /// open beside the panel takes the keyboard from it instead.
  void _openFromPanel(String id) {
    final note = widget.notes.byId(id);
    if (note == null) return;
    if (!_touchLayout && id == _selectedId && _shownNote(id) != null) {
      return _focusSelectedEditorHere();
    }
    if (_shownNote(id) == null) {
      final sharing = widget.account?.sharing;
      _showSpace(
        note.isDrawing && !note.hasTextBesideDrawing
            ? LibrarySpace.drawings
            : sharing != null &&
                  sidebarTabOf(note, sharing) == SidebarTab.shared
            ? LibrarySpace.shared
            : LibrarySpace.notes,
      );
      if (note.isArchived) _setShow(NotesShow.archive);
    }
    _openFromPage(id);
  }

  /// The button beside the pin and ⌘J: the panel beside the page, or the
  /// sheet on a phone. Opened from a note, it carries that note's chip.
  void _toggleKapyAi() {
    if (_windowLayout != WindowLayout.phone && _kapyPanel.isOpen) {
      _kapyPanel.close();
      return;
    }
    _openKapyAi(fromNote: true);
  }

  /// ⌘J: Kapy AI's field, ready to type in, from anywhere outside it, and
  /// the panel closed from inside it. A press with the panel open beside the
  /// note closed it, so the question typed next went into the note.
  void _kapyAiByKey() {
    if (_windowLayout == WindowLayout.phone ||
        !_kapyPanel.isOpen ||
        _kapyPanel.composerFocus.context == null ||
        _kapyPanel.composerFocus.hasFocus) {
      return _toggleKapyAi();
    }
    _keepTypingForComposer();
    _kapyPanel.composerFocus.requestFocus();
  }

  /// ⌥⌘J, Alt+J elsewhere, and the menu's Large View: Kapy AI large, opened
  /// from the note on screen or made large from the panel, and back to the
  /// panel from the large view. A phone has no large view, and its sheet
  /// toggles as ⌘J does.
  void _toggleKapyAiLarge() {
    final ai = _kapyAi;
    if (ai == null || !ai.enabled) return;
    if (_windowLayout == WindowLayout.phone) return _toggleKapyAi();
    if (_kapyPanel.isLarge) return _kapyPanel.leaveLarge();
    if (!_kapyAiLargeFits) {
      if (!_kapyPanel.isOpen) _openKapyAi(fromNote: true);
      return;
    }
    if (_kapyPanel.isOpen) {
      _kapyPanel.enlarge();
    } else {
      _openKapyAi(fromNote: true, large: true);
    }
    if (_windowLayout == WindowLayout.regular) return;
    _keepTypingForComposer();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _kapyPanel.isLarge) {
        _kapyPanel.composerFocus.requestFocus();
      }
    });
  }

  /// Whether the large view is drawn here: always on a tablet, where it
  /// takes the list's and the note's place; on a computer, while the
  /// window is wide enough for its sheet. A narrower one keeps the panel.
  bool get _kapyAiLargeFits =>
      _windowLayout == WindowLayout.regular || kapyAiLargeFits(context);

  /// ⇧⌘J: a new chat from the note on screen, the panel or sheet open and
  /// its field ready to type in.
  void _newKapyChat() {
    final ai = _kapyAi;
    if (ai == null || !ai.enabled) return;
    ai.newChat();
    _kapyPanel.newQuestion(byHand: true);
    _openKapyAi(fromNote: true, typing: true);
    if (_windowLayout == WindowLayout.phone) return;
    _keepTypingForComposer();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _kapyPanel.isOpen) _kapyPanel.composerFocus.requestFocus();
    });
  }

  /// Whether Kapy AI is there to be asked: in this build, and switched on.
  bool get _kapyAiOn => _kapyAi?.enabled ?? false;

  bool _kapyAiWasOn = false;

  late final _callFeedback = CallFeedback(
    widget.store,
    userId: () => mounted ? widget.account?.user?.id : null,
    token: () => mounted ? widget.account?.token : null,
  );

  /// The search fields' words follow the Settings switch, so they are drawn
  /// again when it changes.
  void _onKapyAi() {
    final owner = _callFeedback.ended(_kapyAi?.talk);
    if (owner != null) {
      Toast.hold(true);
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        final CallReport? report;
        try {
          if (!mounted ||
              _kapyAi?.inCall == true ||
              widget.account?.user?.id != owner) {
            return;
          }
          report = await showCallFeedback(
            context,
            feedback: _callFeedback,
            openReview: widget.storeUpdates?.openReviewPage,
          );
        } finally {
          Toast.hold(false);
        }
        if (mounted && report != null && widget.account?.user?.id == owner) {
          await _callFeedback.save(owner, report);
        }
      });
      WidgetsBinding.instance.ensureVisualUpdate();
    }
    _onCallStopped();
    _coverPage();
    // Make a post asked from anywhere, My day's chip or the Share sheet's
    // More, shows its chat, where the draft opens once written.
    if (_kapyAi?.takePostAsked() != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (_kapySheet != null || (_kapyPanel.isOpen && !_onPhone)) {
          _kapyPanel
            ..closeDraft()
            ..setCallAside(true);
          return;
        }
        _openKapyAi(aboutNote: false);
      });
    }
    if (_kapyAiOn == _kapyAiWasOn) return;
    unawaited(_shares.tellKapyAi(on: _kapyAiOn));
    setState(() => _kapyAiWasOn = _kapyAiOn);
  }

  /// What a phone's search field reads: Drawings' names what it finds, and
  /// the rest offer to ask Kapy AI only while it can be asked.
  String get _searchPlaceholder => _kapyAiOn && _space != LibrarySpace.drawings
      ? 'Search or ask Kapy AI'
      : _space == LibrarySpace.drawings
      ? 'Search drawings'
      : 'Search';

  /// What [period] holds for a chat about it, read as its recap reads it:
  /// the notes by the day the list shows them on, the tasks and the tags.
  KapyPeriodRead? _readPeriod(RecapPeriod period) {
    final tags = widget.tags;
    final folders = widget.folders;
    if (tags == null || folders == null) return null;
    return KapyPeriodRead.gather(
      period,
      store: widget.notes,
      tasks: _taskBoard,
      tags: tags,
      folders: folders.tree,
      displayTime: widget.prefs.displayTime,
      ownDay: widget.days == null ? null : _ownDayOf,
    );
  }

  /// The tasks as Tasks reads them, or none where this build has no Tasks.
  TaskBoard get _taskBoard =>
      _taskController?.read() ??
      TaskBoard.read(entries: const [], notes: const [], docOf: (_) => null);

  /// Home's list on the timeline's rail, where [home] says the list is
  /// Home's by date and nothing narrows it: a search, a filter or When.
  /// Its recap icons are there only while Kapy AI is on to make recaps.
  SidebarTimeline? _timeline({required bool home}) {
    if (!home ||
        _archiveQuery.trim().isNotEmpty ||
        _when != NotesWhen.anyTime ||
        filtersNarrowed(show: _show, media: _mediaFilter, tags: _tagFilter)) {
      return null;
    }
    final recaps = widget.recaps;
    return SidebarTimeline(
      notes: _holdingOpenNote(widget.notes.notes),
      tasks: _taskBoard,
      firstWeekday: firstWeekday(context),
      folds: _recapFolds,
      reveal: _touchLayout
          ? _selectedId
          : AppPlatform.isDesktop
          ? null
          : _listReveal,
      recaps: recaps != null && _kapyAiOn
          ? (maker: recaps, hooks: _recapHooks)
          : null,
    );
  }

  /// What the recap drawer and the story viewer do, through the app's own
  /// actions: Kapy AI about the period, a new note, saving a card as an image,
  /// and Kapy AI's own ways out of its limits.
  RecapDrawerHooks get _recapHooks => RecapDrawerHooks(
    // The drawer has closed itself by now, so the chat opens over Home.
    onAsk: _askAbout,
    saveAsNote: (note) => _createNote(body: note.body),
    shareImage: (png, name, title) => showSharePictureSheet(
      context,
      png: png,
      name: name,
      subtitle: title,
      savePicture: () async {
        final outcome = await TextFileExport.savePng(
          png: png,
          suggestedName: name,
        );
        if (outcome == FileExportOutcome.failed && mounted) {
          Toast.show(context, "Couldn't save the image", isError: true);
        }
      },
    ),
    onManageAccounts: () => _manageKapyAccounts(_kapyAi!),
    onSignIn: _kapySignIn,
    onUpgrade: _upgradeFor(ProFocus.recaps),
  );

  /// A tag or a folder changed, so a period's main topic may be another now.
  void _onTopicsChanged() => _kapyAi?.periodsChanged();

  /// [openKapyAiForPeriod].
  bool _askAbout(RecapPeriod period) {
    final ai = _kapyAi;
    if (ai == null || !ai.enabled || ai.readPeriod(period) == null) {
      return false;
    }
    // A phone opens the ask bar's box over the recap, with the period
    // chosen (KAP-1000 B9).
    if (_windowLayout == WindowLayout.phone) {
      final label = !period.isOngoing(widget.notes.now())
          ? period.label
          : period.kind == RecapKind.day
          ? 'Today'
          : 'This ${period.kind.name}';
      unawaited(_openAskBox(period: (period: period, label: label)));
      return true;
    }
    if (ai.current?.scope != period) {
      // A question of its own, unless one about the period is being written.
      _kapyPanel.setUnsentAside(keeping: period);
      ai.newChat();
    }
    _openKapyAi(period: period);
    return true;
  }

  /// Opens the panel, or the phone's sheet, beside the note on screen, which
  /// it knows is open. With [question] it first starts a new chat and asks
  /// it there, which is how ⌘K's Ask row and its Tab reach Kapy AI. On a
  /// phone, the note's own button ([fromNote]) has the sheet rest over the
  /// note; everything else opens it at full height. [typing] opens it with
  /// its field ready to type in, keyboard up, as the bar's New chat does.
  /// With [aboutNote] false the chat is about no note, whichever is open
  /// behind: the Kapy AI tab's + is not a note's own button. With [period]
  /// it is about that period instead, and opens at full height.
  void _openKapyAi({
    String? question,
    bool fromNote = false,
    bool typing = false,
    bool aboutNote = true,
    RecapPeriod? period,
    bool large = false,
  }) {
    final ai = _kapyAi;
    if (ai == null || !ai.enabled) return;
    final noteId = aboutNote && period == null ? _kapyNoteOnScreen : null;
    final draft = question != null && ai.answering ? question : null;
    // Opened to ask or to write, a call going on leaves the chat its place.
    final callAside =
        question != null || typing || period != null || !aboutNote && !large;
    if (question != null && draft == null) {
      ai.newChat();
      unawaited(ai.ask(question, onScreen: noteId));
    }
    if (_windowLayout != WindowLayout.phone) {
      if (!_kapyPanel.isOpen && _windowLayout != WindowLayout.regular) {
        _keepTypingForComposer();
      }
      _kapyPanel.open(
        noteId: noteId,
        period: period,
        draft: draft,
        large: large,
        callAside: callAside,
      );
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    _kapyPanel.open(
      noteId: noteId,
      period: period,
      draft: draft,
      callAside: callAside,
    );
    _showKapySheet(ai, rest: fromNote && noteId != null, typing: typing);
  }

  /// Make a post, under the words of a day's My day note (KAP-1079): never
  /// on a meeting's note or a hidden one, nor while Kapy AI is off. Until
  /// the first post it says what one costs on Kapy AI Cloud. Any other note
  /// offers it in Share's More and among Kapy AI's suggestions.
  Widget? _makePostChip(Note note, {required bool touch}) {
    final ai = _kapyAi;
    if (ai == null || !isDayEntry(note) || !_canMakePost(note)) return null;
    return ListenableBuilder(
      listenable: ai,
      builder: (context, _) => MakePostChip(
        touch: touch,
        credit: _postSpendsCredit(ai),
        onPressed: ai.answering ? null : () => unawaited(ai.makePost(note.id)),
      ),
    );
  }

  /// Whether [note] offers Make a post, from My day's chip, Share or Kapy
  /// AI's suggestions: a day's My day with words, or a note with enough of
  /// them, never a meeting's or a hidden one, nor while Kapy AI is off.
  bool _canMakePost(Note note) {
    final ai = _kapyAi;
    return ai != null &&
        ai.enabled &&
        !note.isHidden &&
        !_meetingWritten(note) &&
        widget.days?.meetingOf(note.id) == null &&
        ai.canMakePost(note.id);
  }

  /// Until the first post, what one costs on Kapy AI Cloud is said.
  static bool _postSpendsCredit(KapyAi ai) =>
      !ai.postsMade && ai.defaultModel.kind == KapyModelKind.cloud;

  /// Keeps what is typed as Kapy AI opens for its field, which takes the
  /// keyboard a frame or more later: before then it would land in the note,
  /// and a question typed at once be split between the two (KAP-764).
  void _keepTypingForComposer() =>
      TypeAhead.hold(ready: () => _kapyPanel.composerFocus.hasPrimaryFocus);

  /// Kapy AI on a new question about no note, not even the one on screen,
  /// with only [files] in its composer and [words], when given, typed there.
  /// What was unsent there before waits with its chat.
  Future<void> _openKapyAiWithFiles(List<XFile> files, {String? words}) async {
    final ai = _kapyAi;
    if (ai == null || !ai.enabled) return;
    _kapyPanel.setUnsentAside();
    ai.newChat();
    // With the caret in Kapy AI's field and the keyboard up, which stays
    // while the files are added, for words to go with them at once. A sheet
    // already up gives way, at once, to one at full height: resting over a
    // note it would leave the files below the keyboard.
    _liftKapySheet();
    _openKapyAi(aboutNote: false, typing: true);
    _uncoverShare();
    // Opened on the note on screen set aside, so the panel, following that
    // note, leaves it out: what was shared is what the question is about.
    _kapyPanel
      ..open(noteId: _kapyNoteOnScreen, draft: words, callAside: true)
      ..setAside();
    await kapyAttachFiles(context, ai, _kapyPanel.attachments, files);
  }

  /// Kapy AI's sheet over a phone, while it is up. It is the only place
  /// Kapy AI is drawn then: a fold that opens the window takes it away, with
  /// its chat still open, for the panel to show (see [_layoutChanged]).
  ModalBottomSheetRoute<void>? get _kapySheet => _kapyPanel.sheet;

  void _showKapySheet(KapyAi ai, {required bool rest, bool typing = false}) {
    final sheet = showKapyAiSheet(
      context,
      rest: rest,
      typing: typing,
      slide: !_shareCover,
      panel: (close, expand, compact) => _kapyAiPanel(
        ai,
        onClose: close,
        compact: compact,
        inSheet: true,
        onExpand: expand,
        onOpenNote: (id) {
          close();
          _openKapySource(id);
        },
      ),
    );
    _kapyPanel.sheet = sheet;
    if (_kapyUnread) setState(() => _kapyUnread = false);
    unawaited(
      sheet.popped.whenComplete(() {
        if (_kapySheet != sheet) return;
        _kapyPanel.sheet = null;
        _kapyPanel.close();
        // Put away while the answer is still being written, it leaves a dot
        // on the ask bar until it is opened again.
        if (mounted && ai.answering && _touchLayout) {
          setState(() => _kapyUnread = true);
        }
      }),
    );
  }

  /// Takes Kapy AI's sheet away at once, with no slide, leaving its chat
  /// open for the panel.
  void _liftKapySheet() {
    final sheet = _kapySheet;
    if (sheet == null) return;
    _kapyPanel.sheet = null;
    if (sheet.isActive) sheet.navigator?.removeRoute(sheet);
  }

  Widget _kapyAiPanel(
    KapyAi ai, {
    required VoidCallback onClose,
    required ValueChanged<String> onOpenNote,
    bool compact = false,
    bool inSheet = false,
    VoidCallback? onExpand,
  }) {
    // Built with the page, so it knows the note on screen whenever a tab, a
    // day or a note opened from anywhere changes it.
    _kapyPanel.follow(_kapyNoteOnScreen, quietly: true);
    return _withKapyLinks(
      _withAnswerMedia(
        ai,
        KapyAiPanel(
          kapyAi: ai,
          compact: compact,
          inSheet: inSheet,
          largeShortcut: widget.shortcuts
              .hintFor(ShortcutAction.kapyAiLargeView)
              ?.keycapLabel,
          onExpand: onExpand,
          controller: _kapyPanel,
          noteOf: _kapyNoteOf,
          onOpenNote: onOpenNote,
          onManageAccounts: () => _manageKapyAccounts(ai),
          onSignIn: _kapySignIn,
          onUpgrade: _kapyUpgrade,
          onAddToNote: _kapyAddToNote,
          addToNoteTitle: widget.notes.byId(_selectedId ?? '')?.title,
          onFilesToNote: _kapyFilesToNote,
          onClose: onClose,
          now: widget.notes.now,
          mentionPlace: _kapyMentionPlace,
          dictation: _dictation,
          onTalk: platformTalks && ai.talkOffered
              ? (noteId) => _startTalk(ai, noteId)
              : null,
          onTalkEnded: inSheet || compact
              ? ({required saved}) => _talkEnded(ai, onClose, saved: saved)
              : null,
          onDayCall: () => unawaited(_startDayCall(_dayCallDay)),
          onDayWrite: () => _openDayEntry(_dayCallDay),
          addTalkTime: () => addTalkTimeFrom(context, widget.account?.billing),
          talkTimeChanges: widget.account?.billing,
          offersPost: (noteId) => switch (widget.notes.byId(noteId)) {
            final note? => _canMakePost(note),
            null => false,
          },
        ),
      ),
    );
  }

  /// [child] with answers showing the person's own videos, recordings and
  /// files as their notes do.
  Widget _withAnswerMedia(KapyAi ai, Widget child) => KapyAnswerMediaScope(
    kapyAi: ai,
    store: widget.notes.blobs,
    fetch: widget.account?.imageFetch,
    player: widget.player,
    voiceStateFor: _voiceStateFor,
    onOpenVoice: _openVoiceNote,
    child: child,
  );

  /// Starts a talk with Kapy about [noteId], or all the notes: on Free,
  /// what Pro brings instead, and the first time, what talking does. The
  /// talk takes Kapy AI's place, beside the page or in a phone's sheet.
  Future<void> _startTalk(KapyAi ai, String? noteId) async {
    if (!ai.enabled) return;
    // Only End ends a call: a second one is the one going on.
    if (ai.inCall) return _showCall();
    if (recordingHoldsTalk(context)) return;
    if (!ai.isPro) {
      final proSeconds =
          widget.account?.billing?.entitlements?.talkTime?.proSeconds ?? 0;
      if (await showKapyTalkPro(context, proSeconds: proSeconds) && mounted) {
        await _kapyUpgrade?.call();
      }
      return;
    }
    if (!widget.prefs.talkIntroShown) {
      if (!await showKapyTalkIntro(context) || !mounted) return;
      widget.prefs.markTalkIntroShown();
    }
    final audio = platformTalkAudio();
    if (audio == null) return;
    ai.startTalk(audio, noteId: noteId);
    _kapyPanel.open(noteId: noteId);
    if (_windowLayout == WindowLayout.phone && _kapySheet == null) {
      FocusManager.instance.primaryFocus?.unfocus();
      _showKapySheet(ai, rest: noteId != null && noteId == _kapyNoteOnScreen);
    }
  }

  /// End on a phone's talk folds the sheet back into the bar, and a toast
  /// points to the chat that keeps what was said (V4).
  void _talkEnded(KapyAi ai, VoidCallback close, {required bool saved}) {
    close();
    if (!saved || !mounted) return;
    Toast.show(
      context,
      'Talk saved in Chats',
      action: 'Open',
      onAction: () {
        if (!mounted || !ai.enabled) return;
        _kapyPanel.open();
        _showKapySheet(ai, rest: false);
      },
    );
  }

  /// Whether Kapy AI's Add to a note may put files into [note]: one the
  /// person can change, with text, that isn't hidden, archived or deleted.
  bool _takesKapyFiles(Note? note) =>
      _canWriteNote(note) &&
      !note!.isHidden &&
      !note.isArchived &&
      !note.isDrawing;

  /// What Add to a note offers: today's notes, then every other note it may
  /// add to, both latest changed first, and a search over them all.
  KapyNoteSource _kapyNoteSource() {
    final today = _todayShown;
    final notes = [
      for (final note in widget.notes.allNotes)
        if (_takesKapyFiles(note)) note,
    ]..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return (
      today: [
        for (final note in notes)
          if (_dayOfNote(note) == today) note,
      ],
      latest: notes,
      search: (query) => [
        for (final note in widget.notes.search(query))
          if (_takesKapyFiles(note)) note,
      ],
      now: widget.notes.now(),
    );
  }

  /// Kapy AI's Add to a note and New note: the files waiting in a composer
  /// into the note the person picks, or a new one for today.
  Future<KapyFilesPut?> _kapyFilesToNote(
    BuildContext context,
    List<KapyAttachment> files, {
    required bool newNote,
  }) async {
    String? into;
    if (!newNote) {
      final pick = await showKapyNotePicker(context, source: _kapyNoteSource());
      if (pick == null || !mounted) return null;
      into = pick.noteId;
    }
    return _putKapyFiles(files, into: into);
  }

  /// [files] at the end of [into]'s note, as if attached there, or in a new
  /// note for today when [into] is null, after [words] and the words
  /// [shared] from other apps. A file of shared words handed to Kapy AI
  /// goes in as its words. Null when nothing went in, having said why.
  Future<KapyFilesPut?> _putKapyFiles(
    List<KapyAttachment> files, {
    String? into,
    String? words,
    List<SharedWords> shared = const [],
  }) async {
    final ai = _kapyAi;
    final said = SharedWords.join([
      ...shared,
      for (final file in files) ?_sharedWords[file.hash],
    ]);
    files = [
      for (final file in files)
        if (!_sharedWords.containsKey(file.hash)) file,
    ];
    if (ai == null || (files.isEmpty && said == null)) return null;
    if (into == null && !(_noteLimit?.canCreate ?? true)) {
      unawaited(_explainNoteLimit(creating: true));
      return null;
    }
    var media = const <NoteAttachmentRef>[];
    if (files.isNotEmpty) {
      try {
        media = await ai.noteMedia(files);
      } on McpRefusal catch (refusal) {
        if (mounted) Toast.show(context, refusal.message, isError: true);
        return null;
      } catch (error) {
        debugPrint(
          'KapyNotes: Kapy AI could not copy files into a note: '
          '${error.runtimeType}',
        );
      }
      if (!mounted) return null;
      if (media.isEmpty) {
        Toast.show(
          context,
          files.length == 1
              ? 'Couldn’t add that file. Try again.'
              : 'Couldn’t add those files. Try again.',
          isError: true,
        );
        // The words still go in, without the files.
        if (said == null) return null;
        files = const [];
      }
    }
    if (into == null) {
      return _newKapyNote(files, media, words: words, shared: said);
    }
    final before = widget.notes.byId(into);
    if (!_takesKapyFiles(before)) {
      Toast.show(context, 'That note can’t be changed now', isError: true);
      return null;
    }
    final note = before!;
    final placed = appendMediaToBody(
      body: _withWords(
        _withWords(_bodyForEndAttachment(note), words),
        said?.words,
      ),
      existing: note.attachments,
      media: media,
    );
    widget.notes.updateDocument(
      into,
      placed.body,
      note.formats,
      placed.attachments,
    );
    var kept = 0;
    while (kept < note.body.length &&
        kept < placed.body.length &&
        note.body.codeUnitAt(kept) == placed.body.codeUnitAt(kept)) {
      kept++;
    }
    final added = placed.body.substring(kept);
    final replaced = note.body.substring(kept);
    return KapyFilesPut(
      noteId: into,
      title: note.title,
      made: false,
      undo: () => _takeKapyFilesOut(into, added, replaced, media.length),
    );
  }

  /// A new note for today holding [media], named for what [files] are, or
  /// holding the words [shared] from other apps first, named as they are.
  KapyFilesPut _newKapyNote(
    List<KapyAttachment> files,
    List<NoteAttachmentRef> media, {
    String? words,
    SharedWords? shared,
  }) {
    if (shared != null) {
      return _newSharedNote(media, shared: shared, words: words);
    }
    final title = switch (kapyQuickKindOf(files)) {
      KapyQuickKind.photo => files.length == 1 ? 'Photo' : 'Photos',
      KapyQuickKind.video => files.length == 1 ? 'Video' : 'Videos',
      KapyQuickKind.recording => files.length == 1 ? 'Recording' : 'Recordings',
      KapyQuickKind.file when files.length == 1 => switch (files.single.name) {
        final name when name.lastIndexOf('.') > 0 => name.substring(
          0,
          name.lastIndexOf('.'),
        ),
        final name => name,
      },
      KapyQuickKind.file || KapyQuickKind.several => 'Files',
    };
    final note = widget.notes.create(body: title, authored: false);
    final placed = appendMediaToBody(
      body: _withWords(title, words),
      existing: const [],
      media: media,
    );
    widget.notes.updateDocument(
      note.id,
      placed.body,
      const [],
      placed.attachments,
    );
    return KapyFilesPut(
      noteId: note.id,
      title: title,
      made: true,
      undo: () {
        final now = widget.notes.byId(note.id);
        if (now == null) return true;
        if (now.body != placed.body ||
            now.attachments.length != placed.attachments.length) {
          return false;
        }
        widget.notes.delete(note.id);
        return true;
      },
    );
  }

  /// A new note for today holding the words [shared], as one they were
  /// pasted into would, then [words] and [media].
  KapyFilesPut _newSharedNote(
    List<NoteAttachmentRef> media, {
    required SharedWords shared,
    String? words,
  }) {
    final placed = appendMediaToBody(
      body: _withWords(shared.newNote, words),
      existing: const [],
      media: media,
    );
    final note = widget.notes.create(body: placed.body);
    widget.notes.updateDocument(
      note.id,
      placed.body,
      const [],
      placed.attachments,
    );
    return KapyFilesPut(
      noteId: note.id,
      title: shared.name,
      made: true,
      undo: () {
        final now = widget.notes.byId(note.id);
        if (now == null) return true;
        if (now.body != placed.body ||
            now.attachments.length != placed.attachments.length) {
          return false;
        }
        widget.notes.delete(note.id);
        return true;
      },
    );
  }

  /// Undo for files put at the end of [id]'s note: [added], the text that
  /// went in with them, comes off again with its [count] files, and
  /// [replaced], what it took the place of, comes back, while the note still
  /// ends with it. False when it doesn't.
  bool _takeKapyFilesOut(String id, String added, String replaced, int count) {
    final note = widget.notes.byId(id);
    if (!_takesKapyFiles(note) || !note!.body.endsWith(added)) return false;
    final start = note.body.length - added.length;
    final tail = [
      for (final ref in note.attachments)
        if (ref.offset >= start) ref,
    ];
    if (tail.length != count) return false;
    final body = note.body.substring(0, start) + replaced;
    widget.notes.updateDocument(
      id,
      body,
      normalizeNoteFormats(note.formats, body.length),
      [
        for (final ref in note.attachments)
          if (ref.offset < start) ref,
      ],
    );
    return true;
  }

  /// Where the person is, for what Kapy AI's @ and Add offer: every note it
  /// may read, theirs and those shared with them, newest first, the note on
  /// screen, the open tabs, the notes opened lately, the folders and each
  /// day's notes as the list shows them.
  KapyMentionPlace _kapyMentionPlace() {
    final tree = widget.folders?.tree;
    final notes = [
      for (final note in widget.notes.allNotes)
        if (_kapyNoteOf(note.id) != null) note,
    ]..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return KapyMentionPlace(
      notes: notes,
      today: _todayShown,
      notesOnDay: (day) => [
        for (final note in _notesOn(day))
          if (_kapyNoteOf(note.id) != null) note,
      ],
      onScreen: _kapyNoteOnScreen,
      open: [
        for (final tab in _workspace.tabs)
          if (tab.folderId == null) ...tab.noteIds,
      ],
      recent: widget.prefs.recentlyOpenedNoteIds,
      folders: tree == null ? const [] : tree.folders.toList(),
      notesInFolder: tree == null
          ? null
          : (id) => tree.notesIn(notes, id, deep: true),
    );
  }

  /// Adds an answer to the note that is open, at the caret or at its end:
  /// as written in a note in Markdown, tables and all, and as plain lines
  /// in one that is not. Null while no note that can take it is on screen,
  /// and false when its page went before the answer could land.
  bool Function(String answer)? get _kapyAddToNote {
    final note = widget.notes.byId(_selectedId ?? '');
    if (note == null || !_canWriteNote(note) || _tasksMode || _calendarMode) {
      return null;
    }
    return (answer) {
      final editor = _selectedEditor;
      if (editor == null) return false;
      editor.insertPlainLines(
        widget.prefs.markdownEnabled ? answer : answerPlainText(answer),
      );
      return true;
    };
  }

  /// Settings › Kapy AI, at the accounts Kapy AI can answer with.
  void _manageKapyAccounts(KapyAi ai) => _showSettings(
    section: SettingsSection.kapyAi,
    reveal: ai.accounts.isEmpty
        ? 'kapy-ai-toggle'
        : kapyAccountRowId(ai.accounts.first.kind),
  );

  VoidCallback? get _kapySignIn => widget.account == null
      ? null
      : () => _showSettings(section: SettingsSection.account);

  /// The page that sells Pro, from Kapy AI, with Kapy AI first; the future
  /// ends when it closes.
  Future<void> Function()? get _kapyUpgrade => _upgradeFor(ProFocus.kapyAi);

  Future<void> Function()? _upgradeFor(ProFocus focus) =>
      widget.account?.billing == null ? null : () => _seePro(focus);

  /// The page with Kapy AI's panel beside it or over it, while it is open.
  /// Over it, the panel steps aside for a note it opens, as a phone's sheet
  /// does.
  Widget _withKapyAi(Widget body) {
    final page = _withVoicePanel(
      _withMeetingTranscript(_withCalendarPanel(body)),
    );
    final ai = _kapyAi;
    if (ai == null) return page;
    return KapyAiDock(
      kapyAi: ai,
      controller: _kapyPanel,
      panel: _kapyAiPanel(
        ai,
        onClose: _kapyPanel.close,
        onOpenNote: _openKapySource,
      ),
      child: page,
    );
  }

  /// [page] with the bar at its foot, "Search or ask Kapy ⌘K", which opens
  /// ⌘K (KAP-1008, step 4). Drawings has none, so the canvas keeps its foot
  /// free, and nor does Focus mode, which puts it away with the rail and
  /// the list, or a page too short or, beside a panel, too narrow to spare
  /// the room. While Kapy AI's panel is open the bar is its composer
  /// at the panel's foot instead, so there is one place to ask. The page
  /// keeps its place in the tree
  /// whether the bar shows or not, so nothing on it starts over.
  Widget _withPageBar(Widget page, {required bool cramped}) {
    return LayoutBuilder(
      builder: (context, box) => ListenableBuilder(
        listenable: Listenable.merge([_kapyPanel, _barAsides]),
        builder: (context, _) {
          final aside = _barAsides.width;
          final start = PageStart.of(context);
          final shown =
              _space != LibrarySpace.drawings &&
              !_focusMode &&
              !cramped &&
              !_kapyPanel.isOpen &&
              box.maxWidth - start - aside >= KapyPageBar.leastWidth;
          final suggestions = shown
              ? _barSuggestions
              : const <KapyPageSuggestion>[];
          return Stack(
            children: [
              Positioned.fill(
                child: KapyBarScope(
                  asides: _barAsides,
                  child: KapyBarRoom(
                    room: shown
                        ? KapyPageBar.roomOf(context) +
                              (suggestions.isEmpty
                                  ? 0
                                  : KapyBarSuggestions.roomOf(context))
                        : 0,
                    child: page,
                  ),
                ),
              ),
              if (shown)
                Positioned(
                  left: start,
                  right: aside,
                  bottom: 0,
                  child: KapyBarEdge(grounds: _barAsides),
                ),
              if (shown)
                Positioned(
                  left: start + KapyPageBar.margin,
                  right: KapyPageBar.margin + aside,
                  bottom:
                      KapyPageBar.margin + MediaQuery.paddingOf(context).bottom,
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(
                        maxWidth: KapyPageBar.maxWidth,
                      ),
                      child: ToastClearance(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          spacing: KapyBarSuggestions.gap,
                          children: [
                            if (suggestions.isNotEmpty)
                              KapyBarSuggestions(
                                suggestions: suggestions,
                                onPick: (suggestion) =>
                                    _openKapyAi(question: suggestion.text),
                              ),
                            KapyPageBar(
                              key: _pageBar,
                              asks: _kapyAiOn,
                              shortcut: AppPlatform.hasPointer
                                  ? widget.shortcuts
                                        .hintFor(ShortcutAction.findNotes)
                                        ?.keycapLabel
                                  : null,
                              onOpen: () => unawaited(_openCommandMenu()),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  /// What the bar offers to ask above itself: on a meeting's note once what
  /// was said is written down, while Kapy AI can answer and may read that
  /// note, so never on a Hidden one. Only a chip pressed is asked.
  List<KapyPageSuggestion> get _barSuggestions {
    final ai = _kapyAi;
    final id = _kapyNoteOnScreen;
    if (!_kapyAiOn || ai == null || id == null) return const [];
    final note = widget.notes.byId(id);
    return note != null && _meetingWritten(note) && kapyAnyoneAnswers(ai)
        ? kapyMeetingSuggestions(person: _meetingPerson(id))
        : const [];
  }

  /// Whether [note] holds a meeting's recording with what was said written
  /// down.
  static bool _meetingWritten(Note note) => note.attachments.any(
    (ref) =>
        ref is NoteMeetingRef && (ref.transcript?.segments.isNotEmpty ?? false),
  );

  /// The first person a meeting's note names, by first name, for what is
  /// suggested about it.
  String? _meetingPerson(String noteId) => widget.days
      ?.meetingOf(noteId)
      ?.people
      .map((person) => person.name.trim().split(' ').first)
      .where((name) => name.isNotEmpty)
      .firstOrNull;

  /// What stands at the page's right over its foot, such as a notebook's
  /// Add notes, which the bar keeps left of.
  final _barAsides = KapyBarAsides();

  /// The person's calendars; null where the app was built without them.
  CalendarSource? get _calendars => CalendarScope.peek(context);

  /// Kapy AI, the calendar and a recording's or a meeting's words share the
  /// right side: opening one closes the others. A call with Kapy goes on in
  /// its strip ([KapyCallRow]) when Kapy AI is put away; one that stopped by
  /// itself goes with it.
  void _onKapyPanel() {
    _coverPage();
    if (_kapyPanel.isOpen) {
      _calendarMemory.setPanelOpen(false);
      _dropVisit();
    } else if (_kapyAi case final ai? when ai.talk != null && !ai.inCall) {
      ai.closeTalk();
    }
  }

  /// A call that stopped by itself in its strip, as talk time used up does:
  /// the strip goes, and a toast says why. A goodbye with a saved chat
  /// points there, the same way End does.
  void _onCallStopped() {
    if (!(widget.callNavigation?.showsPill ??
        (!_kapyPanel.isOpen || _kapyPanel.callAside))) {
      return;
    }
    final ai = _kapyAi;
    final talk = ai?.talk;
    final stop = talk?.stopped;
    if (ai == null || talk == null || stop == null) return;
    scheduleMicrotask(() {
      if (!mounted || ai.talk != talk) return;
      final day = talk.opening == TalkOpening.day;
      final said = talk.lines.any((line) => !line.kapy);
      final problem = day
          ? dayCallProblem(stop, talk.usage, said: said)
          : kapyTalkProblem(stop, talk.usage);
      final chatId = ai.hangUp();
      final saved = !day && stop == TalkStop.ended && chatId != null;
      if (problem == null && !saved) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _callToast(problem?.title ?? 'Talk saved in Chats', ai, chatId);
      });
      WidgetsBinding.instance.ensureVisualUpdate();
    });
  }

  void _callToast(String words, KapyAi ai, String? chatId) => Toast.show(
    context,
    words,
    action: chatId == null ? null : 'Open',
    onAction: chatId == null
        ? null
        : () {
            if (!mounted || !ai.enabled) return;
            ai.openChat(chatId);
            _openKapyAi();
          },
  );

  /// The call's own view again, from its strip.
  void _showCall() {
    final ai = _kapyAi;
    if (ai == null || !ai.inCall) return;
    if (_kapySheet?.isCurrent == true) {
      _kapyPanel.setCallAside(false);
      return;
    }
    if (_kapySheet != null) _liftKapySheet();
    _kapyPanel.open(noteId: _kapyNoteOnScreen);
    if (_windowLayout == WindowLayout.phone ||
        (AppPlatform.isMobile && _somethingOver())) {
      FocusManager.instance.primaryFocus?.unfocus();
      _showKapySheet(ai, rest: false);
    }
  }

  /// End on the call's strip: the page stays, and a toast points to the
  /// chat that keeps what was said.
  void _endCall() {
    final ai = _kapyAi;
    final chatId = ai?.hangUp();
    if (ai != null && chatId != null) {
      _callToast('Talk saved in Chats', ai, chatId);
    }
  }

  /// The call's strip at the top of the page: see [KapyCallRow].
  Widget _callRow() => KapyCallRow(
    kapyAi: _kapyAi,
    panel: _kapyPanel,
    onShow: _showCall,
    onEnd: _endCall,
  );

  /// The window's buttons leave the page's row in full screen and come
  /// back with the window.
  void _onFullScreen() => setState(() {});

  void _onCalendarPanel() {
    if (!_calendarMemory.panelOpen) return;
    if (_kapyPanel.isOpen) _kapyPanel.close();
    _dropVisit();
  }

  /// The person's own tasks and notes by day, for the panel and the page.
  CalendarAgenda _calendarAgenda() {
    final board = _taskController?.read();
    return CalendarAgenda(
      open: board?.open ?? const [],
      done: board?.done ?? const [],
      notes: widget.notes.notes,
      dayOf: _dayOfNote,
      dayOfInstant: (at) => dayShown(at, widget.prefs.displayTime),
      times: _calendarTimes,
      meetingOf: widget.days?.meetingOf,
    );
  }

  CalendarActions get _calendarActions => CalendarActions(
    openNote: _openCalendarNote,
    openTask: _openCalendarTask,
    openInCalendar: _openCalendarAt,
    setDone: (task, done) {
      if (!_canEditNote(task.note)) return;
      final tasks = _taskController;
      if (tasks == null || task.ahead || task.tick && done) return;
      done ? Haptics.ticked() : Haptics.unticked();
      if (task.tick) {
        if (!done) tasks.untickLatest(task.item, task.placedDay!);
        return;
      }
      unawaited(tickTask(context, tasks, task.item, done: done));
    },
    connect: () => _showSettings(section: SettingsSection.calendars),
    meetingNote: _meetingNote,
    meetingNoteOf: _meetingNoteOf,
    earlierNoteOf: _earlierNoteOf,
    meetingPrefs: widget.meetingControl == null ? null : widget.meetingPrefs,
    taskPane: _calendarTaskPane,
    taskSheet: _calendarTaskSheet,
    taskMenu: _calendarTaskMenu,
    taskOnDay: (context, task, day) {
      final tasks = _taskController;
      if (tasks == null || task.kind != AgendaTaskKind.live) return;
      putTaskOnDay(context, tasks, task.item, day);
    },
    when: calendarWhen(
      times: _calendarTimes,
      now: widget.notes.now,
      add: (choice) => addChosen(
        choice,
        tasks: _taskController,
        notes: widget.notes,
        days: widget.days,
        canCreateNote: () => _noteLimit?.canCreate ?? true,
      ),
      noteLimit: () => unawaited(_explainNoteLimit(creating: true)),
    ),
  );

  /// A task in the Calendar's pane (KAP-1031): the Tasks page's own
  /// editor, under the way back to its day.
  Widget _calendarTaskPane(AgendaTask task, TaskEditorBack back) {
    final tasks = _taskController;
    if (tasks == null) return const SizedBox.shrink();
    final item = tasks.read().byId(task.item.id) ?? task.item;
    return TaskEditor(
      key: ValueKey(item.id),
      item: item,
      tasks: tasks,
      images: widget.notes.blobs,
      back: back,
      onRenamed: _followCalendarTask,
      actions: _calendarTaskActions(
        tasks,
        item,
        close: back.onBack,
        follow: _followCalendarTask,
      ),
    );
  }

  /// A task from a phone's Calendar: the Tasks page's own sheet.
  void _calendarTaskSheet(BuildContext context, AgendaTask task) {
    final tasks = _taskController;
    if (tasks == null) return;
    unawaited(
      showTaskSheet(
        context,
        tasks: tasks,
        item: tasks.read().byId(task.item.id) ?? task.item,
        images: widget.notes.blobs,
        actionsFor: (current, {required close, required follow}) =>
            _calendarTaskActions(tasks, current, close: close, follow: follow),
      ),
    );
  }

  /// The Calendar's task keeps its pane once moving it or new words give
  /// it a new id.
  void _followCalendarTask(String id) {
    final memory = _calendarMemory;
    if (memory.pagePick is TaskPick) memory.pickOnPage(TaskPick(id));
    if (memory.panelPick is TaskPick) memory.pickInPanel(TaskPick(id));
  }

  /// What the Calendar's task pane and sheet do beyond their own fields:
  /// the Tasks page's, with the task's menu under ⋯.
  TaskActions _calendarTaskActions(
    TasksController tasks,
    TaskItem item, {
    required VoidCallback close,
    required ValueChanged<String> follow,
  }) {
    final open = !item.line.done;
    return TaskActions(
      onDone: close,
      onOpenNote: () {
        close();
        _showTaskInNote(item);
      },
      onRemove: () {
        close();
        unawaited(deleteTask(context, tasks, item));
      },
      onMove: tasks.canMove(item)
          ? (anchor) => unawaited(
              moveTaskToNote(anchor, tasks, item, labelOf: _taskNoteLabel).then(
                (id) {
                  if (id != null) follow(id);
                },
              ),
            )
          : null,
      onDoNow: open && !item.doNow ? () => tasks.makeDoNow(item) : null,
      onMoveToEnd: open && tasks.canEdit(item.note)
          ? () => tasks.moveToEnd(item)
          : null,
      onMenu: (button) {
        final box = button.findRenderObject() as RenderBox?;
        _showCalendarTaskMenu(
          button,
          tasks.read().byId(item.id) ?? item,
          box?.localToGlobal(box.size.bottomLeft(Offset.zero)) ?? Offset.zero,
        );
      },
    );
  }

  /// A task's menu from the Calendar, at [at]: a block's, a row's or a
  /// line's right-click or long press, which [open] answers with Open task.
  void _calendarTaskMenu(
    BuildContext context,
    AgendaTask task,
    Offset at, {
    VoidCallback? open,
  }) {
    final tasks = _taskController;
    if (tasks == null) return;
    final item = tasks.read().byId(task.item.id) ?? task.item;
    _showCalendarTaskMenu(
      context,
      item,
      at,
      open: open,
      done: task.done,
      onTick: task.ahead || !tasks.canEdit(item.note)
          ? null
          : () => _calendarActions.setDone(task, !task.done),
    );
  }

  void _showCalendarTaskMenu(
    BuildContext context,
    TaskItem item,
    Offset at, {
    VoidCallback? open,
    bool? done,
    VoidCallback? onTick,
  }) {
    final tasks = _taskController;
    if (tasks == null) return;
    final phone = _touchLayout;
    unawaited(
      showTaskMenu(
        context,
        at,
        item,
        taskMenu(
          context,
          tasks: tasks,
          item: item,
          place: TaskMenuPlace(
            phone: phone,
            done: done,
            onTick: onTick,
            openTask: open,
            showNote: () => _showTaskInNote(item),
            openInNotes: () => _touchLayout
                ? _openCalendarNote(item.note.id)
                : _openNoteAt(item.note.id, item.line.end),
            openInTasks: () => _openCalendarTask(item.id),
          ),
        ),
        phone: phone,
      ),
    );
  }

  /// Show note (a phone's Open note): the task's note, at its line.
  void _showTaskInNote(TaskItem item) {
    widget.prefs.rememberCaret(item.note.id, item.line.end);
    _openTaskNote(item.note.id);
  }

  /// The note made from [event], this occurrence of it, if one is left.
  String? _meetingNoteOf(CalendarEvent event) => switch (widget.days) {
    final days? => meetingNoteOf(event, days, widget.notes.byId),
    null => null,
  };

  /// The last note with any of [event]'s people, while Settings links them.
  String? _earlierNoteOf(CalendarEvent event) {
    final days = widget.days;
    if (days == null || !(_calendars?.prefs.linkEarlierNotes ?? false)) {
      return null;
    }
    return earlierNoteWithSamePeople(event, days, widget.notes.byId);
  }

  /// Meeting note (F10, P04): a new note titled after [event], on its day,
  /// linked to it, starting with its time and people while Settings says
  /// so. It opens in a tab on a computer and as the page on a phone. Once
  /// this occurrence has one, that note opens instead.
  void _meetingNote(CalendarEvent event) {
    if (_meetingNoteOf(event) case final made?) {
      return _openCalendarNote(made);
    }
    final days = widget.days;
    final body = meetingNoteBody(
      event,
      details: _calendars?.prefs.meetingDetails ?? false,
      region: CalendarRegion.of(context),
    );
    final link = meetingCopyOf(event);
    final day = meetingDay(event);
    if (_calendarMode) _showSpace(LibrarySpace.notes);
    if (_touchLayout && _phoneTab == PhoneTab.calendar) {
      _selectPhoneTab(PhoneTab.notes);
    }
    _createNote(
      body: body,
      onMade: (id) {
        days?.setDay(id, day);
        if (link != null) days?.setMeeting(id, link);
      },
    );
  }

  /// [child] with meeting notes' lines leading to their meetings, in a
  /// build that has calendars.
  Widget _withMeetingLines(Widget child) => MeetingNoteScope(
    openTranscript: _openMeetingTranscript,
    addTodos: _addMeetingTodos,
    taskIn: _taskController == null ? null : _meetingTaskIn,
    taskExists: _taskController == null ? null : _meetingTaskExists,
    thisDevice: () => widget.meetingNotes?.device() ?? '',
    displayTime: widget.prefs.displayTime,
    setUpSpeech: widget.meetingNotes == null
        ? null
        : () => _showSettings(section: SettingsSection.voice),
    chooseLanguage: widget.meetingNotes == null
        ? null
        : () => _showSettings(
            section: SettingsSection.voice,
            reveal: 'voice-language-row',
          ),
    languageGap: widget.meetingNotes?.language?.gap,
    writeAgain: widget.meetingNotes?.writeAgain,
    hasSound: widget.meetingNotes?.hasSound,
    child: _calendars == null
        ? child
        : MeetingLineScope(
            open: _openNoteMeeting,
            colorOf: _meetingColor,
            recording: widget.meetingControl,
            sight: _meetingLineSight,
            child: _withKapyLinks(child),
          ),
  );

  /// [child] with a meeting answer's names opening what they name.
  Widget _withKapyLinks(Widget child) => _calendars == null
      ? child
      : KapyLinkScope(
          open: _openKapyLink,
          meetingNote: _kapyMeetingNote,
          hasMeetingNote: _kapyHasMeetingNote,
          child: child,
        );

  /// The meeting a Kapy AI link names, while the calendar still holds it.
  CalendarEvent? _linkedMeeting(KapyLink link) {
    final source = _calendars;
    if (source == null) return null;
    final window = source.window;
    return source
        .eventsBetween(window.start, window.end)
        .where((event) => event.answersTo(link.id))
        .firstOrNull;
  }

  /// A name in a meeting answer: a meeting opens its Details, a note opens
  /// beside it, a task opens in Tasks.
  void _openKapyLink(KapyLink link) {
    switch (link.kind) {
      case KapyLinkKind.meeting:
        final event = _linkedMeeting(link);
        if (event == null) return;
        if (_touchLayout) {
          unawaited(
            showCalendarDetails(
              context,
              pick: MeetingPick(event),
              agenda: _calendarAgenda(),
              events: [event],
              source: _calendars,
              actions: _calendarActions,
              now: widget.notes.now,
            ),
          );
        } else {
          _calendarMemory
            ..setPanelOpen(true)
            ..pickInPanel(MeetingPick(event));
        }
      case KapyLinkKind.note:
        _openKapySource(link.id);
      case KapyLinkKind.task:
        _openCalendarTask(link.id);
    }
  }

  void _kapyMeetingNote(KapyLink link) {
    if (_linkedMeeting(link) case final event?) _meetingNote(event);
  }

  bool _kapyHasMeetingNote(KapyLink link) => switch (_linkedMeeting(link)) {
    final event? => _meetingNoteOf(event) != null,
    null => false,
  };

  /// "Get me ready" (F11): the meeting a question asks about, today's or
  /// tomorrow's among what the calendar already holds, with the last note
  /// with any of the same people and what's still open in it. A question
  /// about a part of today or tomorrow, "What's on this afternoon?", reads
  /// every event then instead (KAP-1000). Reads no
  /// calendar: only what a calendar view read before. The last note is read
  /// even with "Link earlier notes" off, which only turns off the link
  /// Details shows.
  KapyMeetingBrief? _meetingBrief(String question) {
    final source = _calendars;
    if (source == null) return null;
    final now = widget.notes.now();
    final today = DateTime(now.year, now.month, now.day);
    final events = source.eventsBetween(
      today,
      DateTime(today.year, today.month, today.day + 2),
    );
    final event = askedMeeting(question, events, now: now);
    if (event == null) {
      // "What's on this afternoon?": the whole part of the day it names,
      // once the calendar has been read, so an unread one is never told as
      // an empty afternoon.
      final part = askedDayPart(question, now: now);
      if (part == null || !source.eventsRead) return null;
      return KapyMeetingBrief(
        text: dayBriefText(
          events,
          from: part.from,
          to: part.to,
          label: part.label,
          now: now,
          region: CalendarRegion.of(context),
          placeOf: eventPlace,
        ),
        about: kapyDayLine,
        links: [
          for (final event in events)
            if (!event.allDay &&
                !event.cancelled &&
                event.overlaps(part.from, part.to))
              KapyLink(KapyLinkKind.meeting, event.key, event.title.trim()),
        ],
      );
    }
    final days = widget.days;
    final earlierId = days == null
        ? null
        : earlierNoteWithSamePeople(event, days, widget.notes.byId);
    final ownId = _meetingNoteOf(event);
    final agenda = _calendarAgenda();
    final own = ownId == null ? null : agenda.note(ownId);
    final earlier = earlierId == null ? null : agenda.note(earlierId);
    final open = earlier == null
        ? const <AgendaTask>[]
        : agenda.openTasksIn(earlier.note.id);
    return KapyMeetingBrief(
      text: meetingBriefText(
        event,
        now: now,
        region: CalendarRegion.of(context),
        place: eventPlace(event),
        own: own?.note.title,
        earlier: earlier == null
            ? null
            : (title: earlier.note.title, day: earlier.day),
        open: [
          for (final task in open)
            (
              words: task.words,
              time: switch (task.time) {
                final time? => calendarTimeStart(time),
                null => null,
              },
            ),
        ],
      ),
      noteIds: [?own?.note.id, ?earlier?.note.id],
      links: [
        KapyLink(KapyLinkKind.meeting, event.key, event.title.trim()),
        if (own != null)
          KapyLink(KapyLinkKind.note, own.note.id, own.note.title),
        if (earlier != null)
          KapyLink(KapyLinkKind.note, earlier.note.id, earlier.note.title),
        for (final task in open)
          KapyLink(KapyLinkKind.task, task.id, task.words),
      ],
    );
  }

  Color _meetingColor(NoteMeeting meeting) =>
      eventColor(_calendars, meetingEventOf(meeting, _calendars));

  /// A note's meeting line: the meeting's Details, in the panel on a
  /// computer and as a sheet on a phone, from the calendar where this device
  /// has it and from the note's copy where it doesn't.
  /// Hands the meeting recorder what only the window knows: how to say
  /// there is no room for a note, and the editor a note may be open in.
  void _wireMeetings() {
    if (widget.meetingNotes case final writer?) {
      writer
        ..noRoom = _explainMeetingLimit
        ..intoEditor = _meetingIntoEditor
        ..inFront = _meetingInFront;
    }
    if (widget.meetingControl case final control?) {
      control.noRoom = _explainMeetingLimit;
    }
  }

  void _unwireMeetings(HomePage old) {
    if (old.meetingNotes case final writer?
        when writer.intoEditor == _meetingIntoEditor) {
      writer
        ..noRoom = null
        ..intoEditor = null
        ..inFront = null;
    }
    if (old.meetingControl case final control?
        when control.noRoom == _explainMeetingLimit) {
      control.noRoom = null;
    }
  }

  void _explainMeetingLimit() => unawaited(_explainNoteLimit(creating: true));

  /// Whether [noteId] is open here while this window is the one in front.
  bool _meetingInFront(String noteId) =>
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed &&
      _mountedEditorFor(noteId) != null;

  /// Puts a meeting's recording into [noteId]'s editor while it is open in
  /// one, where the person may be typing; false when it isn't.
  bool _meetingIntoEditor(String noteId, NoteMeetingRef ref) {
    final editor = _mountedEditorFor(noteId);
    if (editor == null) return false;
    editor.insertMeeting(ref);
    return true;
  }

  /// The meeting whose words the Transcript panel shows, and where.
  final ValueNotifier<({String noteId, String hash, int? atMs})?>
  _meetingTranscript = ValueNotifier(null);

  void _openMeetingTranscript(String noteId, NoteMeetingRef ref, {int? atMs}) {
    if (_touchLayout) {
      unawaited(
        showModalBottomSheet<void>(
          context: context,
          isScrollControlled: true,
          useSafeArea: true,
          builder: (context) => FractionallySizedBox(
            heightFactor: 0.85,
            child: _meetingTranscriptOf((
              noteId: noteId,
              hash: ref.hash,
              atMs: atMs,
            ), onClose: () => Navigator.of(context).pop()),
          ),
        ),
      );
      return;
    }
    _startVisit();
    _voicePanel.value = null;
    _meetingTranscript.value = (noteId: noteId, hash: ref.hash, atMs: atMs);
  }

  /// The meeting [at] names as its note has it now, or null once it or the
  /// note is gone.
  NoteMeetingRef? _meetingRefAt(({String noteId, String hash, int? atMs}) at) =>
      widget.notes
          .byId(at.noteId)
          ?.attachments
          .whereType<NoteMeetingRef>()
          .where((ref) => ref.hash == at.hash)
          .firstOrNull;

  /// The words of the meeting [at] names, kept up to date as they are
  /// written; nothing once the note or its recording is gone.
  Widget _meetingTranscriptOf(
    ({String noteId, String hash, int? atMs}) at, {
    required VoidCallback onClose,
  }) => ListenableBuilder(
    listenable: widget.notes,
    builder: (context, _) {
      final ref = _meetingRefAt(at);
      if (ref == null) return const SizedBox.shrink();
      final writer = widget.meetingNotes;
      return MeetingTranscript(
        key: ValueKey('meeting-transcript-${at.hash}'),
        ref: ref,
        atMs: at.atMs,
        thisDevice: writer?.device() ?? '',
        sound: (ref) async => writer?.soundOf(ref),
        player: () => MeetingPlayer(
          backend: () => AppPlatform.isLinux
              ? LinuxVoicePlayerBackend()
              : JustAudioBackend(),
        ),
        keptDays: widget.meetingKeptDays?.call(),
        displayTime: widget.prefs.displayTime,
        onClose: onClose,
      );
    },
  );

  /// The page with the Transcript panel beside it, while a meeting's words
  /// are open: see [_wordsDock].
  Widget _withMeetingTranscript(Widget page) => ListenableBuilder(
    listenable: Listenable.merge([_meetingTranscript, widget.prefs]),
    builder: (context, _) => _wordsDock(
      page,
      panel: switch (_meetingTranscript.value) {
        final at? when !_touchLayout => _meetingTranscriptOf(
          at,
          onClose: _closeVisit,
        ),
        _ => null,
      },
      overlayKey: const ValueKey('meeting-transcript-overlay'),
      resizeLabel: 'Resize transcript',
    ),
  );

  bool _meetingTaskIn(String noteId, String taskId) =>
      _taskController?.index.byId(taskId)?.noteId == noteId;

  /// Whether [taskId] is still a task: true too while Tasks hasn't read
  /// its records, so nothing is offered again before it can tell.
  bool _meetingTaskExists(String taskId) {
    final tasks = _taskController;
    if (tasks == null || !tasks.library.isLoaded) return true;
    return tasks.index.byId(taskId) != null;
  }

  /// Where the next to-do of the meeting [hash] goes in [noteId] as a line
  /// of its own, or null once the note or the meeting is gone.
  int? _meetingTodoAt(String noteId, String hash) {
    final note = widget.notes.byId(noteId);
    final ref = note?.attachments
        .whereType<NoteMeetingRef>()
        .where((ref) => ref.hash == hash)
        .firstOrNull;
    if (note == null || ref == null) return null;
    return meetingTodoAt(
      note.body,
      ref.offset,
      ours: {
        for (final todo in ref.outline?.todos ?? const <MeetingTodo>[])
          if (todo.task != null) meetingTodoWords(todo),
      },
    );
  }

  /// Adds the to-dos at [indices] of [ref] to Tasks, each on its day, as
  /// checkbox lines of the meeting's own note under its block, and marks
  /// them added there. A note this person can't change, or one whose lines
  /// Tasks leaves out (archived, hidden), has them go to the note for tasks
  /// with no note instead, as before. Undo takes the lines back out, and
  /// that note too when these made it.
  Future<void> _addMeetingTodos(
    String noteId,
    NoteMeetingRef ref,
    List<int> indices,
  ) async {
    final tasks = _taskController;
    final outline = ref.outline;
    if (tasks == null || outline == null) return;
    final note = widget.notes.byId(noteId);
    final here = note != null && tasks.canEdit(note) && TaskBoard.counts(note);
    final added = <int, String>{};
    final homeBefore = here ? null : tasks.read().home?.id;
    var gapped = false;
    for (final index in indices) {
      if (index < 0 || index >= outline.todos.length) continue;
      final todo = outline.todos[index];
      if (todo.task case final task? when _meetingTaskExists(task)) continue;
      final at = here ? _meetingTodoAt(noteId, ref.hash) : null;
      if (here && at == null) break;
      if (at != null && !gapped) {
        final body = widget.notes.byId(noteId)!.body;
        final end = body.indexOf('\n', at);
        gapped = body
            .substring(at, end < 0 ? body.length : end)
            .trim()
            .isNotEmpty;
      }
      final due = todo.due == null ? null : DateTime.tryParse(todo.due!);
      final id = await tasks.add(
        meetingTodoWords(todo),
        noteId: here ? noteId : null,
        at: at,
        time: due == null
            ? null
            : TaskTime(
                DateTime(due.year, due.month, due.day),
                9 * 60,
                alert: false,
              ),
      );
      if (id != null) added[index] = id;
    }
    if (added.isEmpty) return;
    widget.notes.updateAttachment(noteId, ref.hash, (current) {
      if (current is! NoteMeetingRef) return current;
      final now = current.outline;
      if (now == null) return current;
      return current.copyWith(
        outline: now.withTodos([
          for (var i = 0; i < now.todos.length; i++)
            if (added[i] case final id?)
              now.todos[i].added(id)
            else
              now.todos[i],
        ]),
      );
    }, touch: true);
    if (!mounted) return;
    Future<void> undo() async {
      final ids = added.values.toSet();
      widget.notes.updateAttachment(noteId, ref.hash, (current) {
        if (current is! NoteMeetingRef) return current;
        final now = current.outline;
        if (now == null) return current;
        return current.copyWith(
          outline: now.withTodos([
            for (final todo in now.todos)
              if (ids.contains(todo.task))
                MeetingTodo(todo.t, who: todo.who, due: todo.due)
              else
                todo,
          ]),
        );
      }, touch: true);
      for (final id in ids) {
        if (tasks.read().byId(id) case final item?) await tasks.remove(item);
      }
      if (gapped) {
        if (_meetingTodoAt(noteId, ref.hash) case final at?) {
          tasks.removeEmptyLine(noteId, at);
        }
      }
      // The note for tasks with no note goes again if these made it and
      // nothing else came to it.
      if (!here && homeBefore == null) {
        if (tasks.read().home case final home?
            when home.body.trim() == TaskBoard.homeTitle) {
          widget.notes.delete(home.id);
        }
      }
    }

    Toast.show(
      context,
      added.length == 1 ? 'Added to Tasks' : 'Added ${added.length} to Tasks',
      action: 'Undo',
      onAction: () => unawaited(undo()),
    );
  }

  void _openNoteMeeting(String noteId, NoteMeeting meeting) {
    final source = _calendars;
    final event = meetingEventOf(meeting, source);
    if (_touchLayout) {
      unawaited(
        showCalendarDetails(
          context,
          pick: MeetingPick(event),
          agenda: _calendarAgenda(),
          events: [event],
          source: source,
          actions: _calendarActions,
          now: widget.notes.now,
        ),
      );
      return;
    }
    _calendarMemory
      ..setPanelOpen(true)
      ..pickInPanel(MeetingPick(event));
  }

  /// A note from the calendar, in Notes: from the page, where it lives; from
  /// the panel, beside it, leaving the list as it is.
  void _openCalendarNote(String id) {
    if (_touchLayout) return _openTaskNote(id);
    _openWhereLeft(id, _calendarMode ? _openTaskNote : _openKapySource);
  }

  /// A task from the calendar, in Tasks, with its Details.
  void _openCalendarTask(String id) {
    final tasks = _taskController;
    if (tasks == null) return;
    tasks.requestSheet(id);
    _showSpace(LibrarySpace.tasks);
  }

  /// The Calendar page at [day], in Day; on a touch screen, the Calendar
  /// tab at [day].
  void _openCalendarAt(DateTime day) {
    _calendarMemory.showDay(day, inDay: true);
    _showSpace(LibrarySpace.calendar);
  }

  /// A touch screen's Calendar tab, over whatever page was up.
  void _showPhoneCalendar() {
    FocusManager.instance.primaryFocus?.unfocus();
    if (_phonePageOpen) _closePhonePage();
    _leaveFolderPages();
    if (_tasksMode) _showHome(tasks: false);
    if (_phoneTab != PhoneTab.calendar) _selectPhoneTab(PhoneTab.calendar);
  }

  /// The page with the calendar's panel beside it, or over it in a narrow
  /// window, while it is open beside a note.
  Widget _withCalendarPanel(Widget page) => ListenableBuilder(
    listenable: _calendarMemory,
    builder: (context, _) {
      final calendars = _calendars;
      final open =
          _calendarMemory.panelOpen &&
          !_calendarMode &&
          !_tasksMode &&
          calendars != null;
      final beside = MediaQuery.sizeOf(context).width >= kapyAiOverlayBelow;
      return SidePanelDock(
        beside: beside,
        width: calendarPanelWidth,
        overlayKey: const ValueKey('calendar-panel-overlay'),
        onDismiss: beside ? null : () => _calendarMemory.setPanelOpen(false),
        panel: open
            ? CalendarPanel(
                window: _calendarMemory,
                source: calendars,
                agenda: _calendarAgenda(),
                day: _shownDate,
                actions: _calendarActions,
                now: widget.notes.now,
              )
            : null,
        child: page,
      );
    },
  );

  /// The Sparkles button for a toolbar, or null where Kapy AI is not built.
  /// In the page's bar it is the bar's control with a 16 icon, before More.
  Widget? _kapyAiButton({
    required double extent,
    double gap = 0,
    bool pageBar = false,
    bool showsOpen = true,
  }) {
    final ai = _kapyAi;
    if (ai == null) return null;
    return KapyAiToolbarButton(
      kapyAi: ai,
      controller: _kapyPanel,
      onPressed: _toggleKapyAi,
      shortcut: widget.shortcuts
          .hintFor(ShortcutAction.toggleKapyAi)
          ?.keycapLabel,
      extent: extent,
      radius: pageBar ? PageToolbar.buttonRadius : 10,
      iconSize: 17,
      trailingGap: gap,
      showsOpen: showsOpen,
    );
  }

  /// [notice] is said as a toast once settings is on screen, for whatever
  /// sent the person there rather than their own tap on the gear. [reveal]
  /// is the row it opens scrolled to, and [sharing] where Sharing opens.
  void _showSettings({
    SettingsSection? section,
    String? notice,
    String? reveal,
    String? page,
    SharingStart? sharing,
  }) {
    if (_settingsOpen) return;
    unawaited(_openSettings(section, notice, reveal, sharing, page));
  }

  /// Settings › Account for the Pro sheet's sign-in, resolving once it is
  /// closed: by the person, or by itself once they are signed in. Opens over
  /// a settings already open beneath an Import, which is where that sheet
  /// can be.
  Future<void> _signInForPro() => _openSettings(
    SettingsSection.account,
    null,
    null,
    null,
    null,
    closesOnceSignedIn: true,
  );

  Future<void> _openSettings(
    SettingsSection? section,
    String? notice,
    String? reveal,
    SharingStart? sharing,
    String? page, {
    bool closesOnceSignedIn = false,
  }) async {
    final nested = _settingsOpen;
    if (AppPlatform.isMobile && !nested) {
      FocusManager.instance.primaryFocus?.unfocus();
      setState(() => _settingsOpen = true);
    }
    var replayIntro = false;
    final quiet = _onTopQuiet;
    _onTopQuiet = true;
    final covered = _settingsCover;
    _settingsCover = true;
    _coverPage();
    try {
      await showSettings(
        context,
        section: section,
        notice: notice,
        reveal: reveal,
        page: page,
        sharingStart: sharing,
        kapyAi: _kapyAi,
        namer: _namer,
        account: widget.account,
        notes: widget.notes,
        layoutPrefs: widget.prefs,
        shortcuts: widget.shortcuts,
        rates: widget.rates,
        updates: widget.updates,
        storeUpdates: widget.storeUpdates,
        desktopIntegration: widget.desktopIntegration,
        voicePrefs: widget.voicePrefs,
        player: widget.player,
        meetingPrefs: widget.meetingPrefs,
        meetingAppIcon: widget.meetingAppIcon,
        localModels: widget.localModels,
        deviceSummarizer: widget.deviceSummarizer,
        deviceTranscriber: widget.deviceTranscriber,
        liveTranslation: widget.liveTranslation,
        onTranscriptionReady: _resumeTranscriptionsFromSettings,
        cloudAccess: widget.cloudAccess,
        hiddenNotes: widget.hiddenNotesGate,
        tags: widget.tags,
        listedTags: _listedTags,
        onOpenNote: _select,
        onShareNote: _openWithShare,
        onImportNotes: _importNotes,
        onReplayIntro: () => replayIntro = true,
        closesOnceSignedIn: closesOnceSignedIn,
      );
    } finally {
      _onTopQuiet = quiet;
      _settingsCover = covered;
      if (mounted) _coverPage();
      if (!nested && mounted && _settingsOpen) {
        setState(() => _settingsOpen = false);
      }
    }
    if (replayIntro && mounted) _replayIntro();
  }

  /// Settings is open over the page, on any computer or phone.
  bool _settingsCover = false;

  /// Tells the live control whether something as large as the page covers
  /// it, and the recording there with it: Settings, or Kapy AI's large
  /// sheet on a computer, drawn only while the window is wide enough for
  /// it. See [MeetingControl.pageCovered].
  void _coverPage() => widget.meetingControl?.pageCovered.value =
      _settingsCover ||
      (!AppPlatform.isMobile &&
          _kapyAiOn &&
          _kapyPanel.isOpen &&
          _kapyPanel.isLarge &&
          kapyAiLargeFits(context));

  void _focusSelectedEditorAtEnd() {
    // Not into a welcome note nobody has typed into — including on the way
    // out of the notes drawer, which is how settings is reached on a phone
    // and would otherwise answer "open the welcome note" with a keyboard over
    // the bottom half of it.
    if (_editorFocusSuppressed ||
        (_selectedId != null && _selectedId == _untouchedWelcomeId)) {
      TypeAhead.letGo();
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _editorFocusSuppressed) return;
      _selectedEditor?.focusAtEnd();
      if (_typingInto == _selectedId && !_typingShown) {
        _typingShown = true;
        if (_typingReachesMade()) TypeAhead.letGo();
      }
    });
  }

  /// What [note] shows beside its lines, for its hover card: what the
  /// editor shows there, nothing where results are off.
  Map<int, LineResult> _previewResults(Note note) {
    if (!widget.prefs.resultsVisible) return const {};
    return shownResults(
      note,
      noteAnalysis(note, markdown: widget.prefs.markdownEnabled),
      engine: widget.engines.engine,
      calculationsHidden: widget.notes.calculationsHidden(note.id),
    );
  }

  /// The note being made, whose title what is typed meanwhile is kept for.
  String? _typingInto;

  /// Whether [_typingInto] has been shown as made, its caret put in its
  /// title. Till then its editor may have the keyboard and still hold what
  /// it held: New note starts over the blank note already being typed in.
  bool _typingShown = false;

  /// Keeps what is typed from New note on for the title of the note it
  /// makes, [made] once there is one, until that title has the keyboard
  /// (KAP-737): no frame count or focus moving elsewhere first lets them go
  /// astray, nor a recording that is written out before the note is made,
  /// nor a blank note made new again before its editor shows it (KAP-761).
  void _keepTypingForMade([String? made]) {
    if (_editorFocusSuppressed) return;
    _typingInto = made;
    _typingShown = false;
    TypeAhead.hold(ready: _typingReachesMade);
  }

  bool _typingReachesMade() => switch (_typingInto) {
    final id? when _typingShown => _mountedEditorFor(id)?.hasKeyboard ?? false,
    _ => false,
  };

  /// Right Arrow comes after the sidebar's selection frame, so its editor is
  /// already mounted and can take the caret immediately. Unlike the deferred
  /// helper above, this does not depend on another frame being scheduled.
  void _enterSelectedEditorFromSidebar() {
    _dismissListOverlay();
    if (_editorFocusSuppressed ||
        (_selectedId != null && _selectedId == _untouchedWelcomeId)) {
      return;
    }
    final id = _selectedId;
    if (id != null) {
      _listWalkStart = null;
      widget.prefs.lastOpenedNoteId = id;
    }
    _selectedEditor?.focusHere();
  }

  void _focusSelectedEditorHere() {
    if (_editorFocusSuppressed ||
        (_selectedId != null && _selectedId == _untouchedWelcomeId)) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_editorFocusSuppressed) _selectedEditor?.focusHere();
    });
  }

  /// Whether Hidden is listed in the notes filter and in Go to: while the
  /// setting that shows it is on and something is in it, and while it is
  /// open.
  bool get _hiddenReachable =>
      _hiddenMode ||
      (widget.prefs.hiddenFolderVisible && widget.notes.hiddenNotes.isNotEmpty);

  /// The View menu, for the list beside the rail: what it shows, how it
  /// groups the notes, and List or Grid. A phone's filter row has the filter
  /// and the tags instead, and the archive, Hidden Notes and the pinned list
  /// keep their own order, so they have no Group by. On a folder's page it
  /// leaves out Archive and Hidden, whose notes are in no folder.
  Widget _notesControls(
    LibrarySpace space, {
    bool phone = false,
    bool onFolder = false,
    bool sort = true,
  }) => NotesListControls(
    show: _show,
    offersShow: !onFolder && space != LibrarySpace.shared,
    onShowChanged: _setShow,
    hiddenListed: _hiddenReachable,
    hiddenShortcut: widget.shortcuts
        .hintFor(ShortcutAction.toggleHiddenFolder)
        ?.keycapLabel,
    archivedCount: _narrowed(widget.notes.archivedNotes).length,
    trashedCount: _narrowed(widget.notes.trashedNotes).length,
    media: space == LibrarySpace.drawings ? null : _mediaFilter,
    onMediaChanged: (media) => setState(() => _mediaFilter = media),
    tags: widget.tags == null ? null : _tagsNarrowed,
    onTagsChanged: (tags) => setState(() => _tagFilter = tags),
    when: _when,
    onWhenChanged: _setWhen,
    today: dayShown(widget.notes.now(), widget.prefs.displayTime),
    grouping: sort ? widget.prefs.notesGrouping : null,
    onGroupingChanged: sort
        ? (grouping) => widget.prefs.notesGrouping = grouping
        : null,
    previews: widget.prefs.notesPreviews,
    onPreviewsChanged:
        phone ||
            onFolder ||
            space == LibrarySpace.drawings ||
            space == LibrarySpace.shared
        ? null
        : (shown) => widget.prefs.notesPreviews = shown,
    phone: phone,
  );

  Widget? _notesFilterChip(LibrarySpace space, {bool page = false}) {
    final show = page ? NotesShow.all : _show;
    final media = space == LibrarySpace.drawings ? null : _mediaFilter;
    final tags = widget.tags == null ? null : _tagsNarrowed;
    if (!NotesFilterChip.shows(
      show: show,
      media: media,
      tags: tags,
      when: _when,
    )) {
      return null;
    }
    return NotesFilterChip(
      show: show,
      media: media,
      tags: tags,
      when: _when,
      onClear: page ? _clearNarrowing : _clearFilter,
    );
  }

  /// Whether the page has days, so a day stands in the toolbar row: Notes,
  /// or a notebook in front.
  bool get _pageDated =>
      _notebookInFront != null ||
      (_space == LibrarySpace.notes && !_specialMode);

  /// The page's day in the toolbar row, on a page with days: Notes, or a
  /// notebook in front. Null on a page that has none.
  Widget? _pageDate() {
    if (!_pageDated) return null;
    final folderId = _notebookInFront;
    final displayTime = widget.prefs.displayTime;
    return DayNavigator(
      key: _dayStrip,
      today: dayShown(widget.notes.now(), displayTime),
      picked: _shownDate,
      onPick: _pickDay,
      notes: folderId == null
          ? _listedOnDays
          : widget.folders!.tree.notesIn(
              _filtered(_folderNotes, anyTime: true),
              folderId,
              deep: true,
            ),
      displayTime: displayTime,
      firstWeekday: firstWeekday(context),
      ownDay: widget.days == null ? null : _ownDayOf,
    );
  }

  /// Where the bar at the page's foot stands on screen, for Quick find to
  /// grow out of; null while there is none.
  Rect? _pageBarRect() {
    final bar = _pageBar.currentContext?.findRenderObject();
    return bar is RenderBox && bar.attached && bar.hasSize
        ? bar.localToGlobal(Offset.zero) & bar.size
        : null;
  }

  /// Opens the ⌘K menu over whatever is on screen, and does what was chosen.
  /// From a list's own search field ([field]), Drawings' searches drawings
  /// alone.
  Future<void> _openCommandMenu({
    bool field = false,
    bool again = false,
  }) async {
    TypeAhead.hold();
    final shown = _tasksMode || _calendarMode ? null : _shownNote(_selectedId);
    final days = widget.days;
    final timed =
        shown != null && days != null && !shown.isTrashed && _canEditNote(shown)
        ? shown
        : null;
    _findOnBack = null;
    if (!again) _findWords.clear();
    final choice = await showCommandMenu(
      context,
      notes: widget.notes,
      shortcuts: widget.shortcuts,
      space: _space,
      destinations: [
        LibrarySpace.notes,
        if (_taskController != null) LibrarySpace.tasks,
        if (_calendars != null) LibrarySpace.calendar,
        LibrarySpace.drawings,
        if (widget.account?.sharing != null) LibrarySpace.shared,
      ],
      recentIds: widget.prefs.recentlyOpenedNoteIds,
      displayTime: widget.prefs.displayTime,
      taskLabel: _taskNoteLabel,
      tasks: _taskController?.read(),
      meetings: _foundMeetings(),
      folders: widget.folders?.tree,
      canMakeNotebook: _canMakeNotebook,
      showHidden: _hiddenReachable,
      hiddenUnlocked: _hiddenMode,
      askKapyAi: _kapyAiOn,
      tags: _tagShelf(const SizedBox.shrink()),
      marksOf: widget.tags == null
          ? null
          : (noteId) => [
              for (final tag in widget.tags!.tagsOf(noteId)) tagMarkOf(tag),
            ],
      tagNote: shown,
      fileNote: shown != null && _canMoveToFolder(shown) ? shown : null,
      timeNote: timed == null
          ? null
          : (note: timed, action: noteTimeAction(days!.timeOf(timed.id))),
      focusMode: AppPlatform.isDesktop && !_touchLayout
          ? widget.prefs.focusMode
          : null,
      recording: widget.meetingControl?.recorder,
      phone: _touchLayout,
      drawings: field && _space == LibrarySpace.drawings,
      field: _touchLayout ? _findWords : null,
      onSetTaskDone: _taskController?.setDone,
      settingsIndex: _settingsIndexHost,
      from: _pageBarRect(),
    );
    if (choice is OpenNoteChoice &&
        _windowLayout == WindowLayout.phone &&
        !_phonePageShown) {
      _findOnBack = (field: field);
    }
    if (!mounted || choice == null) return;
    _doCommandChoice(choice);
  }

  /// The invisible Settings that lend Quick find their search index.
  Widget _settingsIndexHost(ValueChanged<SettingsIndex> lend) => SettingsDialog(
    onIndex: lend,
    kapyAi: _kapyAi,
    namer: _namer,
    account: widget.account,
    notes: widget.notes,
    layoutPrefs: widget.prefs,
    shortcuts: widget.shortcuts,
    rates: widget.rates,
    updates: widget.updates,
    storeUpdates: widget.storeUpdates,
    desktopIntegration: widget.desktopIntegration,
    voicePrefs: widget.voicePrefs,
    meetingPrefs: widget.meetingPrefs,
    meetingAppIcon: widget.meetingAppIcon,
    localModels: widget.localModels,
    deviceSummarizer: widget.deviceSummarizer,
    deviceTranscriber: widget.deviceTranscriber,
    liveTranslation: widget.liveTranslation,
    cloudAccess: widget.cloudAccess,
    hiddenNotes: widget.hiddenNotesGate,
  );

  /// Whether a typed name can become a notebook, the same check Move uses.
  /// Null where there are no notebooks, so Quick find offers nothing.
  bool Function(String name)? get _canMakeNotebook {
    final folders = widget.folders;
    if (folders == null) return null;
    return (name) => folders.checkCreate(name) == null;
  }

  /// Carries out what ⌘K, or the ask bar's box, chose.
  void _doCommandChoice(CommandChoice choice) {
    _dismissListOverlay();
    switch (choice) {
      case OpenNoteChoice(:final note, :final at):
        if (note.isHidden) {
          _select(note.id);
        } else if (note.isDrawing) {
          if (_shownNote(note.id) == null) _showSpace(LibrarySpace.drawings);
          _select(note.id);
        } else if (at != null && AppPlatform.isDesktop) {
          _openNoteAt(note.id, at);
        } else {
          _openTaskNote(note.id);
        }
      case NoteTimeChoice(:final note):
        unawaited(_editNoteTime(note));
      case FocusModeChoice():
        _toggleFocusMode();
      case RecordMeetingChoice():
        if (widget.meetingControl case final control?) {
          unawaited(recordMeetingByHand(control));
        }
      case OffTheRecordChoice():
        if (widget.meetingControl case final control?) {
          unawaited(offTheRecordByHand(control));
        }
      case StopRecordingChoice():
        unawaited(widget.meetingControl?.stop());
      case OpenFolderChoice(:final folderId)
          when _touchLayout && _windowLayout != WindowLayout.regular:
        _openNotebookFromPage(folderId);
      case OpenFolderChoice(:final folderId) when _touchLayout:
        _showFolders();
        setState(() => _phoneFolder = folderId);
      case OpenFolderChoice(:final folderId):
        _showNotes(NotesShow.all);
        _openFolder(folderId, behind: false);
      case NewNotebookChoice(:final name):
        final made = widget.folders?.create(name);
        if (made != null) _doCommandChoice(OpenFolderChoice(made.id));
      case MoveToFolderChoice(:final note):
        final window = MediaQuery.sizeOf(context);
        unawaited(
          moveNotesToFolder(
            context,
            spotAt(
              Offset(
                (window.width - TagPopover.defaultWidth) / 2,
                commandMenuTop(window),
              ),
            ),
            widget.folders!,
            [note.id],
          ),
        );
      case OpenMeetingChoice(:final event):
        _showMeeting(event);
      case OpenTaskChoice(:final task):
        _showSpace(LibrarySpace.tasks);
        setState(() => _taskFilter = TaskFilter.note(task.note.id));
      case NewNoteChoice(:final text):
        _createNote(body: text);
      case FindTasksChoice(:final text):
        _showSpace(LibrarySpace.tasks);
        _taskController?.requestFind(text);
      case NewTaskChoice(:final text):
        _newTask(text);
      case NewDrawingChoice():
        _createNote(drawing: true);
      case GoToChoice(:final space):
        _showSpace(space);
      case ShowNotesChoice(:final show):
        _showNotes(show);
      case FilterTagChoice(:final tagId):
        if (_space != LibrarySpace.notes && _space != LibrarySpace.drawings) {
          _showSpace(LibrarySpace.notes);
        }
        final filter = _tagsNarrowed;
        setState(
          () => _tagFilter = filter.copyWith(ids: {...filter.ids, tagId}),
        );
        if (!_listShown) _setListShown(true);
      case OpenSettingsChoice():
        _showSettings();
      case RevealSettingChoice(:final section, :final reveal, :final page):
        if (reveal == contactUsTarget) {
          unawaited(showContactForm(context, account: widget.account));
        } else {
          _showSettings(section: section, reveal: reveal, page: page);
        }
      case SearchArchiveChoice(:final query):
        // Archive holds notes no notebook does, so a phone finds there from
        // Notes rather than from the notebook it was asked in.
        if (_windowLayout == WindowLayout.phone) _leaveNotebooks();
        _showNotes(NotesShow.archive);
        setState(() => _archiveQuery = query);
      case AskKapyAiChoice(:final text):
        _openKapyAi(question: text);
    }
  }

  /// The meetings Quick find can find: only those the calendar already
  /// holds from a view opened before, or null with none, which leaves
  /// meetings out of Quick find. Opening it reads nothing.
  List<FoundMeeting>? _foundMeetings() {
    final source = _calendars;
    if (source == null) return null;
    final window = source.window;
    final found = [
      for (final event in source.eventsBetween(window.start, window.end))
        (event: event, color: eventColor(source, event)),
    ];
    return found.isEmpty ? null : found;
  }

  /// A meeting found in Quick find: its day on the Calendar page with its
  /// Details (V08), or on a phone the Calendar tab at its day with the
  /// Details sheet (P04).
  void _showMeeting(CalendarEvent event) {
    final day = meetingDay(event);
    if (!_touchLayout) {
      _calendarMemory.showDay(day, inDay: true, pick: MeetingPick(event));
      _showSpace(LibrarySpace.calendar);
      return;
    }
    _openCalendarAt(day);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(
        showCalendarDetails(
          context,
          pick: MeetingPick(event),
          agenda: _calendarAgenda(),
          events: [event],
          source: _calendars,
          actions: _calendarActions,
          now: widget.notes.now,
        ),
      );
    });
  }

  /// Opens Tasks to add [text] to the end of the list, or, with no text, on
  /// its add row.
  void _newTask([String text = '']) {
    final tasks = _taskController;
    if (tasks == null) return;
    _showSpace(LibrarySpace.tasks);
    if (text.isNotEmpty) {
      unawaited(
        tasks.add(text).then((id) {
          if (id != null) tasks.noteAdded(id);
        }),
      );
      return;
    }
    TypeAhead.hold(ready: () => _taskAddFocus.hasPrimaryFocus);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _taskAddFocus.requestFocus();
    });
  }

  /// Whether the list holds [note]: Drawings holds the drawings, with its
  /// archive and Hidden Notes, and every other list holds the notes, and a
  /// drawing that a sync race left words beside, for those words.
  bool _listsKind(Note note) => _drawingsOnly
      ? note.isDrawing
      : !note.isDrawing || note.hasTextBesideDrawing;

  /// Narrows [notes] to the space the list is showing, and everything that
  /// walks the list (the arrow keys, the note after an archived one) walks
  /// what is on screen. The ordinary list is also split by whose the notes
  /// are once there is an account to have shared anything with.
  List<Note> _narrowed(List<Note> notes) {
    final sharing = _drawingsOnly || _specialMode
        ? null
        : widget.account?.sharing;
    return [
      for (final note in notes)
        if (_listsKind(note) &&
            (sharing == null || sidebarTabLists(_sidebarTab, note, sharing)))
          note,
    ];
  }

  /// The space the rail shows as open.
  LibrarySpace get _space => _calendarMode
      ? LibrarySpace.calendar
      : _tasksMode
      ? LibrarySpace.tasks
      : _drawingsOnly
      ? LibrarySpace.drawings
      : widget.account?.sharing != null && _sidebarTab == SidebarTab.shared
      ? LibrarySpace.shared
      : LibrarySpace.notes;

  /// Which notes the filter shows.
  NotesShow get _show => _archiveMode
      ? NotesShow.archive
      : _trashMode
      ? NotesShow.trash
      : _hiddenMode
      ? NotesShow.hidden
      : NotesShow.all;

  /// What the list is called over it and in the editor's toolbar: the space,
  /// or Hidden or Archive while the filter has one chosen.
  String get _listTitle => _specialMode ? _show.label : _space.title;

  /// [notes] narrowed to the space, to the tags and media the filter has
  /// ticked, and unless [anyTime] to When's days. Drawings has no media
  /// filter: every item in it is a drawing.
  List<Note> _filtered(List<Note> notes, {bool anyTime = false}) {
    final tags = widget.tags;
    final byTag = tags == null ? const TagFilter() : _tagsNarrowed;
    final byMedia =
        !_drawingsOnly && _mediaFilter.length < NoteMedia.values.length;
    final displayTime = widget.prefs.displayTime;
    final span = anyTime
        ? null
        : _when.span(
            today: dayShown(widget.notes.now(), displayTime),
            firstWeekday: firstWeekday(context),
          );
    final listed = _listsAsNote;
    return [
      for (final note in _narrowed(notes))
        if (listed(note) &&
            (span == null ||
                span.covers(
                  noteDay(note, displayTime, ownDay: _ownDayOf(note)),
                )) &&
            (!byMedia || NoteMedia.shows(note, _mediaFilter)) &&
            (!byTag.narrowed ||
                byTag.matches([
                  for (final tag in tags!.tagsOf(note.id)) tag.id,
                ])))
          note,
    ];
  }

  /// How many notes the list shows as the filter narrows it, for the bar
  /// over the list, whatever the search has narrowed the list to. By day,
  /// Notes leaves out a note for a later day until its day, and so does
  /// Drawings beside the rail. A [phone] lists every drawing under Recent, so
  /// its Drawings counts them all.
  int _matchingCount({required bool phone}) {
    final notes = _filtered(_collection);
    return (_space == LibrarySpace.notes ||
                (_space == LibrarySpace.drawings && !phone)) &&
            widget.prefs.notesGrouping == NotesGrouping.byDate
        ? _listedByDay(notes).length
        : notes.length;
  }

  /// A space from its shortcut. Tasks opens on its add row, ready to type
  /// in, as a new task does (KAP-761).
  void _showSpaceByKey(LibrarySpace space) =>
      space == LibrarySpace.tasks ? _newTask() : _showSpaceFromRail(space);

  /// A space from the rail or its key. Notes takes the sidebar from the
  /// notebooks' tree back to the notes list.
  void _showSpaceFromRail(LibrarySpace space) {
    if (space == LibrarySpace.notes && _notebooksOnRail) {
      widget.prefs.foldersShown = false;
    }
    _showSpace(space);
  }

  /// Whether Notebooks is on the rail of a computer or a tablet, under
  /// Notes: where there are notebooks.
  bool get _notebooksOnRail => widget.folders != null && !_touchLayout;

  /// Notebooks, from the rail or ⌥⌘7: the sidebar becomes the notebooks'
  /// tree, over My notes with nothing narrowed, and shows if it was put
  /// away.
  void _showNotebooks() {
    if (_space != LibrarySpace.notes || _specialMode || _showingPinnedOnly) {
      _showSpace(LibrarySpace.notes);
    }
    widget.prefs.foldersShown = true;
    if (!_listShown) _setListShown(true);
  }

  /// Whether the sidebar beside the page is the notebooks' tree.
  bool get _notebooksTree => _notebooksOnRail && _foldersShown;

  /// Whether the tree sprang open under a drag, which puts the list back
  /// once the drag ends, dropped or called off.
  bool _sprang = false;

  void _springNotebooks() {
    if (_notebooksTree && _listShown) return;
    _sprang = !_notebooksTree;
    _showNotebooks();
  }

  void _onCarrying() {
    if (NoteDraggable.carrying.value != null || !_sprang) return;
    _sprang = false;
    if (mounted && _notebooksTree) widget.prefs.foldersShown = false;
  }

  /// A task picked up from To plan in the Calendar's list lying over the
  /// page: the list steps aside, so it can be dropped on an hour or a day
  /// of the page under it.
  void _onCalendarCarrying() {
    if (CalendarDraggable.carrying.value == null) return;
    if (mounted && _calendarMode && _listOverlaid) _setListShown(false);
  }

  /// Opens [space] from the rail with nothing narrowed, the way the tabs it
  /// replaces did. Choosing the space already open is how the list goes back
  /// to All notes, as the filter's ✕ does.
  void _showSpace(LibrarySpace space) {
    if (space == LibrarySpace.calendar && _touchLayout) {
      return _showPhoneCalendar();
    }
    _railReveal.hide();
    _pinnedOnly = false;
    _clearFilter();
    _picks.clear();
    if (space == LibrarySpace.notes) {
      _foldersHeading = false;
      _forgetPhoneLevels();
    }
    _openSpace(space);
  }

  /// Takes a phone between Notes' tab and Tasks'. Unlike [_showSpace] it
  /// leaves the Notes list as it was, on its heading, its filter, Pinned and
  /// picks waiting for the way back; the bar is how the list goes back to
  /// All notes.
  void _showHome({required bool tasks}) {
    if (tasks == _tasksMode) return;
    if (tasks) return _openSpace(LibrarySpace.tasks);
    final back = _spaceBeforeTasks;
    _openSpace(
      _windowLayout == WindowLayout.phone &&
              (back == LibrarySpace.shared || back == LibrarySpace.drawings)
          ? back
          : LibrarySpace.notes,
    );
  }

  /// ☰ on a phone, which opens the sidebar; the regular layout has the
  /// notebooks on its rail instead.
  VoidCallback? get _sidebarMenu =>
      _windowLayout == WindowLayout.regular ? null : _sidebar.open;

  /// Whether the sidebar shows its notebooks as a grid of covers.
  bool get _notebooksGrid => widget.prefs.notebooksGrid;

  /// The sidebar's contents, as things stand: where you are tinted.
  Widget _sidebarPanel() {
    final folders = widget.folders;
    final here = _phoneTab != PhoneTab.notes
        ? (place: null, notebookId: null)
        : _drawingsOnly
        ? (place: SidebarPlace.drawings, notebookId: null)
        : _sharedPage
        ? (place: SidebarPlace.shared, notebookId: null)
        : _phoneFolderShown != null
        ? (place: null, notebookId: _phoneFolderShown!.id)
        : _specialMode || _showingPinnedOnly
        ? (place: null, notebookId: null)
        : (place: SidebarPlace.allNotes, notebookId: null);
    return ListenableBuilder(
      listenable: Listenable.merge([widget.prefs, widget.notes]),
      builder: (context, _) => NotebooksSidebar(
        store: folders,
        notes: _folderNotes,
        here: here,
        grid: _notebooksGrid,
        onGrid: (grid) => widget.prefs.notebooksGrid = grid,
        open: widget.prefs.openFolders,
        onFold: widget.prefs.setFolderOpen,
        shared: widget.account?.sharing != null,
        sharedDot: _invitationsWaiting > 0,
        onPlace: _openSidebarPlace,
        onNotebook: _openNotebook,
        onClose: _sidebar.close,
        onHold: (folder, from) =>
            unawaited(_notebookMenu(folder, from, hold: true)),
        naming: _sidebarNaming,
        onNamed: () => setState(() => _sidebarNaming = null),
        onFileNote: folders == null ? null : _fileCarriedNote,
      ),
    );
  }

  /// The pinned notebooks as tiles leading a computer's pins (KAP-1008).
  List<Widget> _notebookPins() {
    final store = widget.folders;
    if (store == null || _touchLayout) return const [];
    final tree = store.tree;
    final pinned = tree.pinned;
    return [
      for (final folder in pinned)
        NotebookPinTile(
          key: ValueKey('notebook-pin-tile-${folder.id}'),
          tree: tree,
          folder: folder,
          selected: _notebookInFront == folder.id,
          within:
              pinned.any(
                (other) => other.id != folder.id && other.name == folder.name,
              )
              ? switch (folder.parentId) {
                  final parentId? => tree.byId(parentId)?.name,
                  null => null,
                }
              : null,
          onOpen: ({required behind}) => _openFolder(folder.id, behind: behind),
          onMenu: (from, at) =>
              unawaited(_desktopNotebookMenu(from, folder, at)),
          onDrop: (noteIds) => fileNotes(context, store, noteIds, folder.id),
        ),
    ];
  }

  /// Cards for [folders], each opening its page and offering its menu on a
  /// hold: Home's pinned notebooks, or those inside the one open.
  List<Widget> _notebookCards(List<Folder> folders, {required String key}) {
    final tree = widget.folders?.tree;
    if (tree == null) return const [];
    return [
      for (final folder in folders)
        NotebookCard(
          key: ValueKey('$key-notebook-${folder.id}'),
          folder: folder,
          count: tree.countIn(_folderNotes, folder.id),
          inside: tree.childrenOf(folder.id).isNotEmpty,
          onPressed: () => _openNotebookFromPage(folder.id),
          onHold: (from) => unawaited(_notebookMenu(folder, from, hold: true)),
        ),
    ];
  }

  /// A note carried onto a notebook in the sidebar goes in it, and the
  /// sidebar closes behind it.
  void _fileCarriedNote(String noteId, String folderId) {
    final store = widget.folders;
    if (store == null) return;
    final folder = store.tree.byId(folderId);
    if (folder == null) return;
    if (store.tree.folderOf(noteId) == folderId) {
      Toast.show(context, 'Already in ${folder.name}');
    } else {
      fileNotes(context, store, [noteId], folderId);
    }
    Future<void>.delayed(const Duration(milliseconds: 450), () {
      if (mounted) _sidebar.close();
    });
  }

  /// A notebook's menu: from a hold on it in the sidebar, under it, or from
  /// its page's ···, under that.
  Future<void> _notebookMenu(
    Folder folder,
    Rect from, {
    required bool hold,
  }) async {
    final at = hold
        ? Offset(from.left + 48, from.bottom)
        : Offset(from.right, from.bottom + 4);
    final action = await showNotebookMenu(context, at, folder, hold: hold);
    if (action == null || !mounted) return;
    _runNotebookAction(action, folder);
  }

  /// Does one of [notebookActions] to [folder]. A notebook is named where
  /// it shows: in the sidebar while that is open and holds it, and
  /// otherwise on its page, in its title or among its own notebooks.
  void _runNotebookAction(String action, Folder folder) {
    final store = widget.folders!;
    final inSidebar = _sidebar.isOpen;
    switch (action) {
      case 'open' when inSidebar:
        _openNotebook(folder.id);
      case 'open':
        _openNotebookFromPage(folder.id);
      case 'inside':
        if (inSidebar && !_notebooksGrid) {
          _nameInSidebar(SidebarNaming.create(parentId: folder.id));
        } else {
          _nameOnPage(folder, SidebarNaming.create(parentId: folder.id));
        }
      case 'rename':
        if (inSidebar && (!_notebooksGrid || folder.parentId == null)) {
          _nameInSidebar(SidebarNaming.rename(folderId: folder.id));
        } else {
          _nameOnPage(folder, SidebarNaming.rename(folderId: folder.id));
        }
      case 'cover':
        unawaited(showCoverSheet(context, store, folder.id));
      case 'move':
        unawaited(
          showMoveNotebookSheet(
            context,
            store,
            folder.id,
            onMoved: (parentId) => widget.prefs.setFolderOpen(parentId, true),
          ),
        );
      case 'pin':
        togglePinnedNotebook(
          context,
          store,
          folder,
          pinsBefore:
              widget.notes.pinnedNoteIds.length + store.tree.pinned.length,
        );
      case 'add':
        unawaited(_openAddNotes(folder));
      case 'delete':
        unawaited(
          deleteNotebook(
            context,
            store,
            _folderNotes,
            folder,
            onDeleted: () => _leaveDeleted(folder),
          ),
        );
    }
  }

  void _nameInSidebar(SidebarNaming naming) {
    if (naming.parentId case final parentId?) {
      widget.prefs.setFolderOpen(parentId, true);
    }
    setState(() => _sidebarNaming = naming);
    _sidebar.open();
  }

  /// Names on [folder]'s page, opening it first if another is open.
  void _nameOnPage(Folder folder, SidebarNaming naming) {
    if (_phoneFolderShown?.id != folder.id) {
      _sidebar.isOpen
          ? _openNotebook(folder.id)
          : _openNotebookFromPage(folder.id);
    }
    _sidebar.close();
    setState(() {
      _pageNaming = naming;
      _pageLook = naming.creating ? nextLook(widget.folders!.tree) : null;
    });
  }

  /// The page's naming ends with [name]: saved, or nothing if empty.
  void _namedOnPage(String name) {
    if (!mounted) return;
    final naming = _pageNaming;
    final store = widget.folders;
    final look = _pageLook;
    setState(() {
      _pageNaming = null;
      _pageLook = null;
    });
    if (naming == null || store == null) return;
    saveNotebookName(context, store, naming, name, look: look);
  }

  /// [folder] deleted while its page is open: the page goes up to the
  /// notebook it sat in, or to Notes. What was inside it moves up with it.
  void _leaveDeleted(Folder folder) {
    if (_phoneFolder != folder.id) return;
    // The store has let it go by now, so the page it was opened from,
    // rather than whether it still shows, says it was one level in.
    if (_windowLayout == WindowLayout.phone && _phoneUnder != null) {
      return _leaveNotebooksLevel();
    }
    if (widget.folders!.tree.byId(folder.parentId ?? '') != null) {
      return setState(() => _phoneFolder = folder.parentId);
    }
    _leaveNotebooks();
  }

  /// A place from the sidebar, which closes as it opens.
  void _openSidebarPlace(SidebarPlace place) {
    _sidebar.close();
    switch (place) {
      case SidebarPlace.allNotes:
        _leaveNotebooks();
        if (_phoneTab != PhoneTab.notes || _tasksMode) {
          _selectPhoneTab(PhoneTab.notes);
        }
        _showSpace(LibrarySpace.notes);
      case SidebarPlace.shared:
        _closePhonePage();
        _showSpace(LibrarySpace.shared);
        setState(() => _phoneFolder = null);
      case SidebarPlace.drawings:
        _closePhonePage();
        _showSpace(LibrarySpace.drawings);
        setState(() => _phoneFolder = null);
    }
  }

  /// A notebook from the sidebar: its page, on Notes' tab, and the sidebar
  /// closed. On a phone it takes Notes' place, with ☰ (KAP-1046).
  void _openNotebook(String folderId) {
    _sidebar.close();
    _closePhonePage();
    _forgetPhoneLevels();
    if (_drawingsOnly || _sharedPage || _specialMode) {
      _showSpace(LibrarySpace.notes);
    }
    setState(() {
      _phoneTab = PhoneTab.notes;
      _tasksMode = false;
      _pinnedOnly = false;
      _foldersHeading = true;
      _phoneFolder = folderId;
    });
  }

  /// A notebook opened from a page rather than the sidebar: from its card
  /// on Notes or on the page of the notebook it sits in, or from a search.
  /// On a phone it opens one level in, with ←, over the page it was opened
  /// from, which ← goes back to (KAP-1046).
  void _openNotebookFromPage(String folderId) {
    if (_windowLayout != WindowLayout.phone) return _openNotebook(folderId);
    _closePhonePage();
    final _PhonePlace under;
    final List<String> trail;
    if (_phoneOverPlace) {
      final shown = _phoneFolder!;
      if (shown == folderId) return;
      under = _phoneUnder!;
      trail = [..._phoneTrail, shown];
    } else {
      under = _phonePlaceHere;
      if (under.space == LibrarySpace.notes && under.folder == folderId) return;
      trail = const [];
    }
    if (_drawingsOnly || _sharedPage || _specialMode) {
      _showSpace(LibrarySpace.notes);
    }
    _phoneUnder = under;
    _phoneTrail = trail;
    setState(() {
      _phoneTab = PhoneTab.notes;
      _tasksMode = false;
      _pinnedOnly = false;
      _foldersHeading = true;
      _phoneFolder = folderId;
    });
  }

  /// The place a phone's Notes tab shows while nothing is open over it.
  _PhonePlace get _phonePlaceHere => _drawingsOnly
      ? (space: LibrarySpace.drawings, folder: null)
      : _sharedPage
      ? (space: LibrarySpace.shared, folder: null)
      : (space: LibrarySpace.notes, folder: _phoneFolderShown?.id);

  /// Whether a phone's notebook page is open one level in, over the place
  /// it was opened from (see [_phoneUnder]).
  bool get _phoneOverPlace =>
      _windowLayout == WindowLayout.phone &&
      _phoneUnder != null &&
      _foldersHeading &&
      !_drawingsOnly &&
      !_sharedPage &&
      widget.folders?.tree.byId(_phoneFolder ?? '') != null;

  void _forgetPhoneLevels() {
    _phoneUnder = null;
    _phoneTrail = const [];
  }

  /// Back from a notebook opened one level in: on a phone to the notebook
  /// it was opened from, else to the place under it; in the regular layout
  /// to the tree.
  void _leaveNotebooksLevel() {
    if (_windowLayout == WindowLayout.regular) return _showFolders();
    final tree = widget.folders?.tree;
    while (_phoneTrail.isNotEmpty) {
      final id = _phoneTrail.last;
      _phoneTrail = _phoneTrail.sublist(0, _phoneTrail.length - 1);
      if (tree?.byId(id) != null) return setState(() => _phoneFolder = id);
    }
    final under = _phoneUnder;
    _phoneUnder = null;
    switch (under) {
      case (space: LibrarySpace.notes, :final folder?)
          when tree?.byId(folder) != null:
        setState(() => _phoneFolder = folder);
      case (space: LibrarySpace.shared || LibrarySpace.drawings, folder: _):
        _openSpace(under.space);
        setState(() => _phoneFolder = null);
      case _:
        _leaveNotebooks();
    }
  }

  /// A phone's All notes, from a notebook however deep, Drawings or Shared.
  void _leaveNotebooks() {
    _forgetPhoneLevels();
    if (_drawingsOnly || _sharedPage) _showSpace(LibrarySpace.notes);
    setState(() {
      _foldersHeading = false;
      _phoneFolder = null;
    });
  }

  /// Whether a phone's Notes tab shows a place the sidebar picked other than
  /// All notes, which Android's Back and a tap on Notes leave for it.
  bool get _phoneAwayFromAllNotes =>
      _windowLayout == WindowLayout.phone &&
      (_drawingsOnly || _sharedPage || _phoneFolderShown != null);

  /// A phone's Folders heading with its tree, from Drawings, Shared or a
  /// folder's notes, or from another tab.
  void _showFolders() {
    if (_windowLayout != WindowLayout.regular) return _leaveNotebooks();
    if (_drawingsOnly || _sharedPage) _showSpace(LibrarySpace.notes);
    setState(() {
      _phoneTab = PhoneTab.notes;
      _foldersHeading = true;
      _phoneFolder = null;
      _tasksMode = false;
    });
  }

  /// Notes' tab on its Notes or Folders heading, as the header's titles, a
  /// sideways turn and the regular layout's rail choose it.
  void _showHeading({required bool folders}) {
    if (_onFolders == folders && _phoneTab == PhoneTab.notes) return;
    _leaveFolderPages();
    if (_phoneTab != PhoneTab.notes) _selectPhoneTab(PhoneTab.notes);
    setState(() => _foldersHeading = folders);
  }

  /// Drawings and Shared are pages of the regular layout's Folders heading,
  /// so another tab leaves them for the tree, as Notes' own tap there does.
  /// On a phone they take Notes' place, which comes back as it was left.
  void _leaveFolderPages() {
    if (_windowLayout != WindowLayout.regular) return;
    if (!_drawingsOnly && !_sharedPage) return;
    _showSpace(LibrarySpace.notes);
    _foldersHeading = true;
  }

  /// A tap on the phone's bar. A tab tapped again starts its page over: Notes
  /// goes back to All notes, or on its Folders heading to the tree, Tasks to
  /// its first page and the top, and Calendar to today. Notes comes back on
  /// the heading it was left on.
  void _selectPhoneTab(PhoneTab tab) {
    final again = tab == _phoneTab;
    if (!again) _leaveFolderPages();
    switch (tab) {
      case PhoneTab.notes when again && _foldersHeading:
        _showFolders();
      case PhoneTab.notes when again:
        _showSpace(LibrarySpace.notes);
      case PhoneTab.tasks when again:
        _showTasksStart();
      case PhoneTab.calendar when again:
        _calendarMemory.showToday();
      case PhoneTab.tasks:
        _showHome(tasks: true);
      case PhoneTab.notes when _tasksMode:
        _showHome(tasks: false);
      case _:
        setState(() {
          _phoneTab = tab;
          _tasksMode = false;
        });
    }
  }

  /// Tasks scrolled to the top.
  void _showTasksStart() {
    if (!_tasksScroll.hasClients) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      _tasksScroll.jumpTo(0);
    } else {
      unawaited(
        _tasksScroll.animateTo(
          0,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOutCubic,
        ),
      );
    }
  }

  /// What opening [space] sets up, whether or not the list was reset.
  void _openSpace(LibrarySpace space) {
    setState(() {
      final previous = _selectedId;
      final before = _space;
      final wasOwnPage = _ownPage;
      _phonePageOpen = false;
      _findOnBack = null;
      _askOnBack = null;
      if (space == LibrarySpace.tasks && !_tasksMode) {
        _spaceBeforeTasks = before;
      }
      if (space == LibrarySpace.drawings || space == LibrarySpace.shared) {
        _forgetPhoneLevels();
      }
      // A phone's Tasks has its own tab, and Drawings and Shared are pages
      // of Notes' Folders heading. Notes keeps the heading it was on.
      _phoneTab = space == LibrarySpace.tasks ? PhoneTab.tasks : PhoneTab.notes;
      if (space == LibrarySpace.drawings || space == LibrarySpace.shared) {
        _foldersHeading = true;
      }
      _tasksMode = space == LibrarySpace.tasks;
      _calendarMode = space == LibrarySpace.calendar;
      _drawingsOnly = space == LibrarySpace.drawings;
      _sidebarTab = space == LibrarySpace.shared
          ? SidebarTab.shared
          : SidebarTab.mine;
      if (_specialMode) return;
      if (_ownPage) {
        if (_space != before) _setSelectedId(null);
        return;
      }
      if (wasOwnPage) {
        _workspace.reconcile(_rowNoteIds);
        _adoptWorkspaceSelection(previous, keepList: true);
      }
      if (_tasksMode || _calendarMode || _touchLayout) return;
      final open = widget.notes.byId(_selectedId);
      final parked = widget.notes.byId(_noteBeforeSpace);
      if (parked != null && _selectedId == _openedBySpace && _inSpace(parked)) {
        _noteBeforeSpace = _openedBySpace = null;
        _setSelectedId(parked.id);
        return;
      }
      if (open == null || _inSpace(open)) return;
      _noteBeforeSpace = open.id;
      _openedBySpace = null;
      final first = _visibleNotes.firstOrNull;
      if (first == null) return;
      _openedBySpace = first.id;
      _setSelectedId(first.id);
    });
  }

  /// The notes a day's row may hold: the person's notes, and never a
  /// drawing, which opens on Drawings' own page.
  List<String> get _rowNoteIds => [
    for (final note in widget.notes.notes)
      if (!note.isDrawing || note.hasTextBesideDrawing) note.id,
  ];

  /// Whether [note] belongs to the space on screen, so the page only ever
  /// holds an item of the section the list is showing. The note a space
  /// does not hold stays open underneath, and comes back with its space.
  bool _inSpace(Note note) =>
      _mayRevealInCurrentCollection(note) &&
      (_tasksMode ||
          _calendarMode ||
          _specialMode ||
          _narrowed([note]).isNotEmpty);

  /// The note on the page, or null where there is none or it is in another
  /// space.
  Note? _shownNote(String? id) {
    final note = widget.notes.byId(id);
    return note != null && _inSpace(note) ? note : null;
  }

  /// My notes with the filter on [show], as Go to and its key open Hidden
  /// and Archive.
  void _showNotes(NotesShow show) {
    if (_space != LibrarySpace.notes) _showSpace(LibrarySpace.notes);
    _setShow(show);
  }

  /// Whether the list beside the rail offers the Notes | Folders switch:
  /// in My notes' ordinary list, so not in Drawings, Shared, Archive or
  /// Hidden Notes.
  bool get _offersFolders =>
      widget.folders != null && _space == LibrarySpace.notes && !_specialMode;

  /// Whether the list beside the rail shows the folder tree.
  bool get _foldersShown => _offersFolders && widget.prefs.foldersShown;

  /// The folder the tab in front shows, where it shows one.
  /// The notebook the tab in front shows, where it shows one rather than
  /// one of the pages that are no one notebook.
  String? get _notebookInFront => switch (_folderInFront) {
    final id? when !isNotebooksPage(id) => id,
    _ => null,
  };

  String? get _folderInFront =>
      _ownPage || _touchLayout || widget.folders == null
      ? null
      : _workspace.frontTab?.folderId;

  /// Whether Move to folder… files [note] from ⌘K or the page's More, as it
  /// does from the note's row: one of the person's own, beside the folders.
  bool _canMoveToFolder(Note note) =>
      widget.folders != null &&
      !_specialMode &&
      !_touchLayout &&
      _canFile(note) &&
      _listsAsNote(note);

  /// Whether folders hold [note]: one of the person's own notes, and not a
  /// drawing.
  bool _canFile(Note note) {
    final sharing = widget.account?.sharing;
    return !note.isDrawing &&
        (sharing == null || sidebarTabOf(note, sharing) == SidebarTab.mine);
  }

  /// The notes the folder tree files: the person's own, unfiltered. A
  /// drawing, an archived or Hidden note, a note shared with them and the
  /// note new tasks go into never show in a folder, so no count gives one
  /// away.
  List<Note> get _folderNotes {
    final listed = _listsAsNote;
    return [
      for (final note in widget.notes.notes)
        if (_canFile(note) && listed(note)) note,
    ];
  }

  /// [TaskBoard.listsAsNote] for the person's notes, while there is a Tasks
  /// page to show the note new tasks go into.
  bool Function(Note note) get _listsAsNote => _taskController == null
      ? (_) => true
      : TaskBoard.listsAsNote(widget.notes.notes);

  List<Note> get _visibleNotes {
    final notes = _holdingOpenNote(
      _filtered(
        _archiveMode
            ? widget.notes.searchArchived(_archiveQuery)
            : _specialMode
            ? _collection
            : widget.notes.search(''),
      ),
      pinnedFirst: !_archiveMode && !_specialMode,
    );
    if (!_showingPinnedOnly) return notes;
    final pinned = widget.notes.pinnedNoteIds;
    return [
      for (final note in notes)
        if (pinned.contains(note.id)) note,
    ];
  }

  /// On a computer, the note open and the last change it had when it was
  /// opened.
  String? _heldId;
  DateTime? _heldAt;

  /// On a computer, the open note keeps the place in [notes], newest first
  /// and with the pinned ones first where [pinnedFirst], it had when it was
  /// opened: an edit, here or from another device, moves it to the top of
  /// Today, or of its day, only once another note is opened. The page's day
  /// and tabs stay as they are, the note's tab with them.
  List<Note> _holdingOpenNote(List<Note> notes, {bool pinnedFirst = false}) {
    final id = _selectedId;
    if (!AppPlatform.isDesktop || id == null) {
      _heldId = null;
      return notes;
    }
    if (_heldId != id) {
      _heldId = id;
      _heldAt = widget.notes.byId(id)?.updatedAt;
    }
    final at = _heldAt;
    final index = notes.indexWhere((note) => note.id == id);
    if (at == null || index < 0 || !notes[index].updatedAt.isAfter(at)) {
      return notes;
    }
    final held = notes[index].copyWith(updatedAt: at);
    final rest = [...notes]..removeAt(index);
    bool pinned(Note note) => pinnedFirst && widget.notes.isPinned(note.id);
    final heldPinned = pinned(held);
    var place = rest.length;
    for (var i = 0; i < rest.length; i++) {
      final other = rest[i];
      final otherPinned = pinned(other);
      if ((heldPinned && !otherPinned) ||
          (heldPinned == otherPinned && other.updatedAt.isBefore(at))) {
        place = i;
        break;
      }
    }
    return [...rest.take(place), held, ...rest.skip(place)];
  }

  @override
  Widget build(BuildContext context) {
    // Keep LayoutBuilder as the first render object: the app's whole-window
    // golden harness captures this boundary directly.
    return LayoutBuilder(
      builder: (context, constraints) {
        // Built again below wherever a list has the trial notice's place.
        _trialNoticeSlotShown = false;
        Widget page = _withMeetingLines(
          _withTags(switch (_windowLayout) {
            WindowLayout.phone => _buildPhone(context),
            WindowLayout.regular => _buildRegular(context),
            WindowLayout.desktop => _buildWide(context),
          }),
        );
        if (widget.account?.billing != null) {
          page = SyncPausedAction(onPressed: _seePro, child: page);
        }
        // In a Stack for the whole of a launch a share started, so that the
        // page under the cover is the same page once it goes.
        if (widget.launchIntent == LaunchIntent.share) {
          page = Stack(
            fit: StackFit.expand,
            children: [
              page,
              if (_shareCover && _windowLayout == WindowLayout.phone)
                ColoredBox(
                  key: const ValueKey('share-cover'),
                  color: context.palette.sidebarBackground,
                ),
            ],
          );
        }
        // Over the open note, and wherever no closer place takes them, a
        // swipe and the mouse's Back and Forward walk the notes shown.
        final content = ImportDropTarget(
          onFiles: (inputs) => _importNotes(dropped: inputs),
          child: BackForwardArea(
            steps: _pageSteps,
            onStep: _stepNotesShown,
            child: page,
          ),
        );

        if (!AppPlatform.isDesktop) {
          return _HeldWindow(held: _heldWindow, child: content);
        }
        return ListenableBuilder(
          listenable: _shortcutSources,
          builder: (context, _) => _DesktopShortcuts(
            focusNode: _desktopShortcutFocus,
            shortcuts: widget.shortcuts,
            onNewNote: _createInSpace,
            onCompleteTask: _tasksMode
                ? () => _tasksPage.currentState?.completeDoNow()
                : null,
            onKeepChoice: _tasksMode
                ? () => _tasksPage.currentState?.keepChoice() ?? false
                : null,
            onTakeNext: _tasksMode
                ? () => _tasksPage.currentState?.takeNext() ?? false
                : null,
            onStartEarly: _tasksMode
                ? () => _tasksPage.currentState?.startEarly() ?? false
                : null,
            onStopReview: _tasksMode
                ? () => _tasksPage.currentState?.stopReview() ?? false
                : null,
            onSearch: _openCommandMenu,
            onFindInNote: _tasksMode
                ? () => _tasksPage.currentState?.openFind()
                : _calendarMode
                ? null
                : () => _selectedEditor?.openFind(),
            onNewTask: _taskController == null ? null : _newTask,
            onNewDrawing: () => _createNote(drawing: true),
            onShowSpace: _showSpaceByKey,
            onShowNotebooks: _notebooksOnRail ? _showNotebooks : null,
            onShowArchive: () => _showNotes(NotesShow.archive),
            showsTasks: _taskController != null,
            showsCalendar: _calendars != null,
            showsShared: widget.account?.sharing != null,
            onNewNoteInNewTab: _ownPage || _touchLayout
                ? null
                : _newNoteInNewTab,
            onNextTab: () => _cycleTab(1),
            onPreviousTab: () => _cycleTab(-1),
            onSplitEditor: _ownPage || !_workspace.canSplit
                ? null
                : _splitEditor,
            onCloseTab: _closeShortcutAction,
            onReopenTab: _ownPage ? null : _reopenTab,
            onGoBack: _ownPage ? null : _goBack,
            onGoForward: _ownPage ? null : _goForward,
            onFocusPane: [
              for (var index = 0; index < EditorWorkspace.maxPanes; index++)
                _ownPage || index >= _workspace.paneCount
                    ? null
                    : () => _focusPane(index),
            ],
            onOpenSettings: _showSettings,
            onImportNotes: _importNotes,
            onZoomIn: widget.prefs.zoomIn,
            onZoomOut: widget.prefs.zoomOut,
            onResetZoom: widget.prefs.resetZoom,
            onInsertImage: () => unawaited(
              _selectedEditor?.pickAndInsertImages() ?? Future<void>.value(),
            ),
            onRecordVoice: () => unawaited(_startVoiceRecording()),
            onToggleSidebar: _toggleList,
            onFocusMode: _touchLayout ? null : _toggleFocusMode,
            onToggleHiddenFolder: () => unawaited(_toggleHiddenFromShortcut()),
            onToggleResults: _toggleResults,
            onToggleAlwaysOnTop: AppPlatform.isDesktop
                ? widget.prefs.toggleAlwaysOnTop
                : null,
            onDeleteNote: _removeOpenNote,
            onPrintNote: _printCommand,
            onExportNote: _exportCommand,
            onToggleKapyAi: _kapyAi == null ? null : _kapyAiByKey,
            onNewKapyChat: _kapyAi == null ? null : _newKapyChat,
            onKapyAiLargeView: _kapyAi == null ? null : _toggleKapyAiLarge,
            child: AppPlatform.isMacOS
                ? ListenableBuilder(
                    listenable: _menuBarListenable,
                    builder: (context, child) => MacMenuBar(
                      shortcuts: widget.shortcuts,
                      menus: _macMenus(),
                      child: child!,
                    ),
                    child: content,
                  )
                : content,
          ),
        );
      },
    );
  }

  Widget _buildWide(BuildContext context) {
    final selected = _shownNote(_selectedId);
    // A tablet reaches this layout too, and it has no Scaffold to resize
    // around the software keyboard. Desktop reports zero here.
    final keyboardInset = MediaQuery.viewInsetsOf(context).bottom;
    // A phone on its side with the keyboard up has no room to spare: the page
    // gives up its bar for the lines being typed.
    final cramped = isCrampedPage(MediaQuery.sizeOf(context), keyboardInset);
    // The desktop layout is its own chrome rather than a Scaffold, but text
    // fields, menus and ink still need a Material ancestor. It is the canvas
    // the rail, the notes list and the page stand on, and transparent in glass
    // mode so the window's blurred desktop is what shows through the thinned
    // surfaces: a window with no material behind it shows black through any
    // gap.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _placeWindowButtons();
    });
    // The calculations switch and Kapy AI beside the calendar and More.
    final rowTools = [
      _folderInFront == null &&
          selected != null &&
          _calculationsAction(selected, phone: false) != null,
      _kapyAi != null,
    ].where((shown) => shown).length;
    final ToolbarLayout hiddenRow = (
      tabs: !_ownPage && _workspace.tabs.isNotEmpty,
      otherTabs: _workspace.tabs.length > 1,
      tools: rowTools,
      listVisible: false,
      underList: false,
      offersNew: true,
      dated: _pageDated,
      lead: _pastWindowButtons,
    );
    return Material(
      color: context.palette.isGlass
          ? Colors.transparent
          : context.palette.paperColor,
      child: RevealEdges(
        rail: _focusMode && !_listOverlaid ? _railReveal : null,
        row: _rowHides && !_listOverlaid ? _rowReveal : null,
        rowExtent: PageToolbar.extentOf(
          context,
          width: MediaQuery.sizeOf(context).width,
          toolbar: hiddenRow,
        ),
        child: Stack(
          children: [
            Positioned.fill(
              child: Padding(
                padding: EdgeInsets.only(bottom: keyboardInset),
                child: ListenableBuilder(
                  listenable: _toolbarSources,
                  builder: (context, _) {
                    final space = _space;
                    final listFits = _listFits;
                    final listShown = _listShown;
                    final pageDate = _pageDate();
                    final notebook = switch (_notebookInFront) {
                      final id? => widget.folders?.tree.byId(id),
                      null => null,
                    };
                    final moreActions = notebook == null
                        ? _pageActions(selected)
                        : [
                            ?_focusModeAction,
                            ?_onTopAction,
                            for (final group in desktopNotebookActions(
                              pinned: notebook.pinned,
                              inside: notebook.depth < folderDepthMax,
                            ))
                              ...group,
                          ];
                    final unloaded = [
                      for (final ref in selected?.attachments ?? const [])
                        if (ref case NoteImageRef(src: _?, isPreparing: false))
                          ref,
                    ];
                    final taskBoard = _taskController?.read();
                    final taskToday = switch (_taskController) {
                      final controller? => _todayTasks(controller),
                      null => const <TaskItem>[],
                    };
                    final tasks = _tasksMode ? _taskController : null;
                    final agenda = _calendarMode ? _calendarAgenda() : null;
                    final createNoun = tasks != null && taskBoard != null
                        ? 'task'
                        : space == LibrarySpace.drawings
                        ? 'drawing'
                        : 'note';
                    final newNoteShortcut = widget.shortcuts.hintFor(
                      ShortcutAction.newNote,
                    );
                    // With a notebook in front, New names it, as the note
                    // goes in it.
                    final create = (
                      label: 'New $createNoun',
                      tooltip: SidebarWindowBar.newTooltip(
                        notebook == null
                            ? createNoun
                            : '$createNoun in ${notebook.name}',
                        newNoteShortcut,
                      ),
                      onPressed: _createInSpace,
                    );
                    final ToolbarLayout toolbarLayout = (
                      tabs: !_ownPage && _workspace.tabs.isNotEmpty,
                      otherTabs: _workspace.tabs.length > 1,
                      tools: rowTools,
                      listVisible: listFits && listShown,
                      underList: !listFits && listShown,
                      offersNew: true,
                      dated: pageDate != null,
                      lead: _pastWindowButtons,
                    );
                    final assistant = _kapyAiButton(
                      extent: PageToolbar.buttonExtent,
                      pageBar: true,
                    );
                    // Pinned from View all is a list of its own under its own
                    // title.
                    final pinnedPage = _showingPinnedOnly;
                    Sidebar sidebar(double width) => Sidebar(
                      width: width,
                      textScaler: MediaQuery.textScalerOf(context),
                      notes: _foldersShown ? _folderNotes : _visibleNotes,
                      pinnedNoteIds: widget.notes.pinnedNoteIds,
                      lockedNoteIds: _noteLimit?.lockedIds ?? const {},
                      selectedId: _selectedId,
                      query: _archiveQuery,
                      displayTime: widget.prefs.displayTime,
                      onSearch: () => unawaited(_openCommandMenu(field: true)),
                      onClearQuery: () => setState(() => _archiveQuery = ''),
                      onSelect: AppPlatform.isDesktop
                          ? _selectFromSidebar
                          : _select,
                      onMoveSelect: AppPlatform.isDesktop
                          ? _previewFromSidebar
                          : null,
                      onEnterSelected: AppPlatform.isDesktop
                          ? _enterSelectedEditorFromSidebar
                          : null,
                      onOpenToSide: _ownPage ? null : _openNoteToSide,
                      onOpenInNewTab: _ownPage
                          ? null
                          : (id) => _openInNewTabs([id]),
                      onOpenSelectedInNewTab: _ownPage
                          ? null
                          : _openSelectedInNewTab,
                      tabbedIds: _ownPage ? const {} : _workspace.tabbedNoteIds,
                      openElsewhereIds: _ownPage
                          ? const {}
                          : _workspace.openNoteIds.difference({?_selectedId}),
                      onArchive: _archiveNote,
                      onRestore: _restoreNote,
                      onPutBack: _putBackNote,
                      onHide: (id) => unawaited(_hideNote(id)),
                      onUnhide: _unhideNote,
                      onTogglePin: _specialMode ? null : _togglePinnedNote,
                      notice: _specialMode ? null : _listNotice(),
                      waitingLine: _specialMode ? null : _waitingLine(),
                      archiveMode: _archiveMode,
                      hiddenMode: _hiddenMode,
                      trashMode: _trashMode,
                      onDelete: _deleteNote,
                      asksBeforeDeleting: _asksToDelete,
                      onDeleteAll: !_trashMode
                          ? () => unawaited(_deleteAllArchived())
                          : _emptiable.isEmpty
                          ? null
                          : () => unawaited(_emptyTrash()),
                      picks: _picks,
                      onPicked: _actOnPicked,
                      onShare: _shareNote,
                      onSaveAsFile: _saveAsFileById,
                      sharing: widget.account?.sharing,
                      pages: widget.account?.pages,
                      collaborators:
                          widget.account?.sync?.collaboratorsByNote ?? const {},
                      onOpenPerson: widget.account?.sharing == null
                          ? null
                          : _openPerson,
                      // Beside the page, the page's own Share with someone leads.
                      onStartSharing:
                          widget.account?.sharing == null || listFits
                          ? null
                          : _startSharing,
                      tab: _sidebarTab,
                      onTabChanged: _setSidebarTab,
                      archiveShortcut: widget.shortcuts.hintFor(
                        ShortcutAction.deleteNote,
                      ),
                      drawings: space == LibrarySpace.drawings,
                      // Beside the page, the page's own New drawing leads.
                      onNewDrawing: listFits
                          ? null
                          : () => _createNote(drawing: true),
                      engine: widget.engines.engine,
                      now: widget.notes.now,
                      filterChip: _notesFilterChip(
                        space,
                        page: AppPlatform.isMobile,
                      ),
                      controls: AppPlatform.isMobile && !_foldersShown
                          ? _notesControls(space, phone: true)
                          : null,
                      grouping: widget.prefs.notesGrouping,
                      previews: widget.prefs.notesPreviews,
                      ownDay: widget.days == null ? null : _ownDayOf,
                      timeline: _timeline(
                        home:
                            space == LibrarySpace.notes &&
                            _sidebarTab == SidebarTab.mine &&
                            !_foldersShown &&
                            !_specialMode &&
                            !_showingPinnedOnly &&
                            widget.prefs.notesGrouping == NotesGrouping.byDate,
                      ),
                      ofPickedDay: switch (_pickedDay) {
                        null => null,
                        final day => (note) => _dayOfNote(note) == day,
                      },
                      openDay: pageDate == null ? null : _shownDate,
                      // The note open has its changes on screen already.
                      changedElsewhere: (id) =>
                          id != _selectedId &&
                          widget.notes.changedElsewhere(id),
                      pickedLater: _pickedLater,
                      revealId: _pickedDayReveal,
                      when: _when,
                      onWhenChanged: _setWhen,
                      folders: switch (widget.folders) {
                        final store? => (
                          store: store,
                          // The notebooks' tree takes the list's place.
                          shown: false,
                          open: widget.prefs.openFolders,
                          onOpen: widget.prefs.setFolderOpen,
                          inFront: _folderInFront,
                          onTab: _openFolder,
                          newFolder: null,
                        ),
                        null => null,
                      },
                      pinnedOnly: _showingPinnedOnly,
                      onPinnedOnlyChanged: (value) =>
                          setState(() => _pinnedOnly = value),
                      pinnedInDays: !_pinnedApart,
                      // A tablet's finger files a note by holding it.
                      holdsToDrag:
                          !AppPlatform.hasPointer && widget.folders != null,
                      notebookPins:
                          space == LibrarySpace.notes &&
                              _sidebarTab == SidebarTab.mine &&
                              !_foldersShown &&
                              !_specialMode
                          ? _notebookPins()
                          : const [],
                      windowBar: SidebarWindowBar(
                        title: pinnedPage ? 'Pinned' : _listTitle,
                        count: pinnedPage
                            ? _visibleNotes.length
                            : _matchingCount(phone: false),
                        onBack: pinnedPage
                            ? () => setState(() => _pinnedOnly = false)
                            : null,
                        noun: createNoun,
                        onCreate: _createInSpace,
                        newNoteShortcut: newNoteShortcut,
                        onHide: () => _setListShown(false),
                        hideShortcut: widget.shortcuts.hintFor(
                          ShortcutAction.toggleSidebar,
                        ),
                        view: _foldersShown
                            ? null
                            : _notesControls(
                                space,
                                sort: !_specialMode && !_showingPinnedOnly,
                              ),
                      ),
                    );
                    final rowHeight = AppControlMetrics.scaleBar(
                      context,
                      PageToolbar.height,
                    );
                    WidgetsBinding.instance.addPostFrameCallback(
                      (_) => WindowChrome.placeButtons(rowHeight / 2),
                    );
                    return CalendarKeys(
                      memory: _calendarMemory,
                      enabled: _calendarMode,
                      child: SplitView(
                        rowHeight: WindowChrome.rowAcross ? rowHeight : null,
                        rail: SpacesRail(
                          space: space,
                          onSelected: _showSpaceFromRail,
                          onNotebooks: _notebooksOnRail ? _showNotebooks : null,
                          onNotebooksHeld: _springNotebooks,
                          notebooksShown: _foldersShown,
                          notebooksShortcut: widget.shortcuts.hintFor(
                            ShortcutAction.showNotebooks,
                          ),
                          invitations: widget.account?.sharing?.invites.length,
                          tasks: taskBoard != null,
                          calendar: _calendars != null,
                          streak: widget.notes.streak,
                          onSettingsPressed: _showSettings,
                          settingsShortcut: widget.shortcuts.hintFor(
                            ShortcutAction.openSettings,
                          ),
                          updates: widget.updates,
                          onAccountPressed: widget.account == null
                              ? null
                              : () => _showSettings(
                                  section: SettingsSection.account,
                                ),
                          user: widget.account?.user,
                          billing: widget.account?.billing,
                          syncStatus: widget.account?.syncStatus,
                          signedOut: _signedOutWords,
                          onStopKeepingOnTop:
                              _pinToggle != null && widget.prefs.alwaysOnTop
                              ? _stopKeepingOnTop
                              : null,
                          onTopShortcut: widget.shortcuts.hintFor(
                            ShortcutAction.toggleAlwaysOnTop,
                          ),
                          spaceShortcuts: {
                            for (final (space, action) in const [
                              (LibrarySpace.notes, ShortcutAction.showNotes),
                              (LibrarySpace.tasks, ShortcutAction.showTasks),
                              (
                                LibrarySpace.calendar,
                                ShortcutAction.showCalendar,
                              ),
                              (
                                LibrarySpace.drawings,
                                ShortcutAction.showDrawings,
                              ),
                              (LibrarySpace.shared, ShortcutAction.showShared),
                            ])
                              space: ?widget.shortcuts.hintFor(action),
                          },
                        ),
                        railWidth:
                            SpacesRail.width +
                            MediaQuery.paddingOf(context).left,
                        sidebarVisible: listShown,
                        overlay: !listFits,
                        railHidden: _focusMode,
                        reveal: _focusMode ? _railReveal : null,
                        onRevealGone: _focusSelectedEditorHere,
                        sidebarWidth: widget.prefs.sidebarWidth,
                        minSidebarWidth: LayoutPrefs.minSidebarWidth,
                        maxSidebarWidth: LayoutPrefs.maxSidebarWidth,
                        onWidthChanged: (value) =>
                            widget.prefs.sidebarWidth = value,
                        onHide: () => _setListShown(false),
                        sidebar: agenda != null
                            ? CalendarSidebar(
                                memory: _calendarMemory,
                                source: _calendars,
                                agenda: agenda,
                                actions: _calendarActions,
                                now: widget.notes.now,
                                tasks: switch (_taskController) {
                                  final controller? => CalendarSidebarTasks(
                                    controller: controller,
                                    today: taskToday,
                                    labelOf: _taskNoteLabel,
                                    folds: _taskFolds,
                                    onNoteMenu: _showTaskNoteMenu,
                                  ),
                                  null => null,
                                },
                                windowBar: SidebarWindowBar(
                                  title: LibrarySpace.calendar.title,
                                  count: agenda.toPlan(_todayShown).length,
                                  noun: 'task',
                                  countLabel: 'to plan',
                                  onHide: () => _setListShown(false),
                                  hideShortcut: widget.shortcuts.hintFor(
                                    ShortcutAction.toggleSidebar,
                                  ),
                                ),
                              )
                            : tasks != null && taskBoard != null
                            ? BackForwardArea(
                                steps: _taskSteps,
                                onStep: _stepTasks,
                                child: TasksSidebar(
                                  board: taskBoard,
                                  today: taskToday,
                                  filter: _taskFilter,
                                  onFilter: (filter) =>
                                      setState(() => _taskFilter = filter),
                                  labelOf: _taskNoteLabel,
                                  onNoteMenu: _showTaskNoteMenu,
                                  onGotIt: switch (_taskFolds) {
                                    final folds? when !folds.howSeen =>
                                      () => setState(folds.markHowSeen),
                                    _ => null,
                                  },
                                  windowBar: SidebarWindowBar(
                                    title: space.title,
                                    count: taskToday.length,
                                    countLabel: 'open',
                                    noun: createNoun,
                                    onCreate: _createInSpace,
                                    newNoteShortcut: newNoteShortcut,
                                    onHide: () => _setListShown(false),
                                    hideShortcut: widget.shortcuts.hintFor(
                                      ShortcutAction.toggleSidebar,
                                    ),
                                  ),
                                ),
                              )
                            : BackForwardArea(
                                onStep: _stepList,
                                child: _notebooksTree
                                    ? _notebookTree(
                                        windowBar: SidebarWindowBar(
                                          title: 'Notebooks',
                                          onTitle: ({required behind}) =>
                                              _openFolder(
                                                notebooksPageId,
                                                behind: behind,
                                              ),
                                          count: widget
                                              .folders!
                                              .tree
                                              .folders
                                              .length,
                                          noun: 'notebook',
                                          onNewNotebook: () => _nameInTree(
                                            const SidebarNaming.create(
                                              parentId: null,
                                            ),
                                          ),
                                          onCreate: _createInSpace,
                                          createTooltip: switch (widget
                                              .folders!
                                              .tree
                                              .byId(_notebookInFront ?? '')) {
                                            final folder? =>
                                              SidebarWindowBar.newTooltip(
                                                'note in ${folder.name}',
                                                newNoteShortcut,
                                              ),
                                            null => SidebarWindowBar.newTooltip(
                                              'note',
                                              newNoteShortcut,
                                            ),
                                          },
                                          newNoteShortcut: newNoteShortcut,
                                          onHide: () => _setListShown(false),
                                          hideShortcut: widget.shortcuts
                                              .hintFor(
                                                ShortcutAction.toggleSidebar,
                                              ),
                                        ),
                                      )
                                    : LayoutBuilder(
                                        builder: (_, box) => NotePreview(
                                          images: widget.notes.blobs,
                                          results: _previewResults,
                                          child: sidebar(box.maxWidth),
                                        ),
                                      ),
                              ),
                        // No bottom inset here: on a tablet the note's footer
                        // holds its own controls above the home indicator, and
                        // the empty state does the same with its paper.
                        body: SafeArea(
                          left: false,
                          bottom: false,
                          child: _withKapyAi(
                            _withPageBar(
                              PagePane(
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    if (agenda != null) ...[
                                      if (!cramped)
                                        // The title's room follows its day
                                        // and view, and Week's days the
                                        // page's width.
                                        LayoutBuilder(
                                          builder: (context, box) {
                                            calendarFitWeek(
                                              context,
                                              _calendarMemory,
                                              box.maxWidth,
                                            );
                                            return ListenableBuilder(
                                              listenable: _calendarMemory,
                                              builder: (context, _) => _clearOfWindowButtons(
                                                PageToolbar(
                                                  crumb: CalendarPageTitle(
                                                    memory: _calendarMemory,
                                                  ),
                                                  listVisible:
                                                      listFits && listShown,
                                                  underList:
                                                      !listFits && listShown,
                                                  onShowList: _rowListAction,
                                                  showListShortcut:
                                                      _rowListShortcut,
                                                  showListLabel: _rowListLabel,
                                                  actions: [
                                                    CalendarViewControls(
                                                      memory: _calendarMemory,
                                                    ),
                                                  ],
                                                  actionsInMore: () =>
                                                      CalendarViewControls.linesInMore(
                                                        _calendarMemory,
                                                      ),
                                                  assistant: _kapyAiButton(
                                                    extent: PageToolbar
                                                        .buttonExtent,
                                                    pageBar: true,
                                                  ),
                                                  moreActions: const [
                                                    KapyMenuAction(
                                                      value:
                                                          'calendar-settings',
                                                      label:
                                                          'Calendar settings',
                                                      icon: KapyIcons
                                                          .settingsGearOutlined,
                                                    ),
                                                  ],
                                                  onMore: (value, _) {
                                                    if (CalendarViewControls.chooseInMore(
                                                      _calendarMemory,
                                                      value,
                                                    )) {
                                                      return;
                                                    }
                                                    _showSettings(
                                                      section: SettingsSection
                                                          .calendars,
                                                    );
                                                  },
                                                  updates: widget.updates,
                                                ),
                                              ),
                                            );
                                          },
                                        ),
                                      _callRow(),
                                      _meetingPageRow(),
                                      Expanded(
                                        child: PastPane(
                                          child: CalendarPageBody(
                                            memory: _calendarMemory,
                                            source: _calendars,
                                            agenda: agenda,
                                            times: _calendarTimes,
                                            actions: _calendarActions,
                                            now: widget.notes.now,
                                          ),
                                        ),
                                      ),
                                    ] else if (tasks != null)
                                      _buildTasksPage(
                                        tasks,
                                        listVisible: listFits && listShown,
                                        underList: !listFits && listShown,
                                        create: create,
                                      )
                                    else
                                      Expanded(
                                        child: RowFold(
                                          page: (selected?.id, _folderInFront),
                                          // The row's glass reads the page under
                                          // it once for every capsule.
                                          child: BackdropGroup(
                                            child: _MeetingRowAbove(
                                              control: widget.meetingControl,
                                              ownInFront: _meetingOwnInFront,
                                              kapyAi: _kapyAi,
                                              kapyPanel: _kapyPanel,
                                              callRow: _callRow(),
                                              lineSight: _meetingLineSight,
                                              toolbar: cramped || _rowHides
                                                  ? null
                                                  : toolbarLayout,
                                              child: Stack(
                                                children: [
                                                  Positioned.fill(
                                                    child: RowInset.under(
                                                      cramped
                                                          ? null
                                                          : toolbarLayout,
                                                      focus: _rowHides,
                                                      child: PastPane(
                                                        child: BackForwardSlide(
                                                          child: LayoutBuilder(
                                                            builder: (context, page) => DateLineSaved(
                                                              save:
                                                                  selected ==
                                                                          null ||
                                                                      _folderInFront !=
                                                                          null
                                                                  ? null
                                                                  : _save,
                                                              child: switch (widget
                                                                  .folders) {
                                                                final folders? =>
                                                                  NoteFolders(
                                                                    tree: folders
                                                                        .tree,
                                                                    onOpenFolder:
                                                                        _openFolder,
                                                                    child: _buildWideWorkspace(
                                                                      sidebar(
                                                                        widget
                                                                            .prefs
                                                                            .sidebarWidth,
                                                                      ),
                                                                      cramped:
                                                                          cramped,
                                                                    ),
                                                                  ),
                                                                _ =>
                                                                  _buildWideWorkspace(
                                                                    sidebar(
                                                                      widget
                                                                          .prefs
                                                                          .sidebarWidth,
                                                                    ),
                                                                    cramped:
                                                                        cramped,
                                                                  ),
                                                              },
                                                            ),
                                                          ),
                                                        ),
                                                      ),
                                                    ),
                                                  ),
                                                  if (!cramped)
                                                    Positioned(
                                                      left: 0,
                                                      top: 0,
                                                      right: 0,
                                                      child: HidingPart(
                                                        hides: _rowHides,
                                                        reveal: _rowReveal,
                                                        child: Stack(
                                                          clipBehavior:
                                                              Clip.none,
                                                          children: [
                                                            Positioned(
                                                              left: 0,
                                                              top: 0,
                                                              right: 0,
                                                              child: RowEdge(
                                                                toolbar:
                                                                    toolbarLayout,
                                                              ),
                                                            ),
                                                            _clearOfWindowButtons(
                                                              PageToolbar(
                                                                tabs:
                                                                    _ownPage ||
                                                                        _workspace
                                                                            .tabs
                                                                            .isEmpty
                                                                    ? null
                                                                    : BackForwardArea(
                                                                        steps:
                                                                            _pageSteps,
                                                                        onStep:
                                                                            _stepTabs,
                                                                        child:
                                                                            _buildTabRow(),
                                                                      ),
                                                                openTabs:
                                                                    _workspace
                                                                        .tabs
                                                                        .length,
                                                                path: _pagePath(
                                                                  selected,
                                                                ),
                                                                date: pageDate,
                                                                onOpenFolder:
                                                                    widget.folders ==
                                                                        null
                                                                    ? null
                                                                    : _openFolder,
                                                                listVisible:
                                                                    listFits &&
                                                                    listShown,
                                                                underList:
                                                                    !listFits &&
                                                                    listShown,
                                                                onShowList:
                                                                    _rowListAction,
                                                                showListShortcut:
                                                                    _rowListShortcut,
                                                                showListLabel:
                                                                    _rowListLabel,
                                                                listNoticeWaiting:
                                                                    _trialNotice
                                                                        ?.waiting ??
                                                                    false,
                                                                create: create,
                                                                unloadedPictures:
                                                                    unloaded
                                                                        .length,
                                                                onShowUnloadedPicture:
                                                                    unloaded
                                                                        .isEmpty
                                                                    ? null
                                                                    : () => _selectedEditor?.showAttachment(
                                                                        unloaded
                                                                            .first
                                                                            .offset,
                                                                      ),
                                                                members:
                                                                    _selectedMembers,
                                                                present:
                                                                    _selectedPresence,
                                                                currentUserId:
                                                                    widget
                                                                        .account
                                                                        ?.sharing
                                                                        ?.userId ??
                                                                    '',
                                                                onShare:
                                                                    _shareSelected,
                                                                calculations:
                                                                    _folderInFront ==
                                                                        null
                                                                    ? _calculationsButton(
                                                                        selected,
                                                                        extent:
                                                                            PageToolbar.buttonExtent,
                                                                        radius:
                                                                            PageToolbar.buttonRadius,
                                                                        iconSize:
                                                                            17,
                                                                      )
                                                                    : null,
                                                                calendar:
                                                                    _calendars ==
                                                                        null
                                                                    ? null
                                                                    : CalendarPanelButton(
                                                                        window:
                                                                            _calendarMemory,
                                                                        extent:
                                                                            PageToolbar.buttonExtent,
                                                                        radius:
                                                                            PageToolbar.buttonRadius,
                                                                      ),
                                                                assistant:
                                                                    assistant,
                                                                actions:
                                                                    _folderInFront ==
                                                                        null
                                                                    ? null
                                                                    : const [],
                                                                moreActions:
                                                                    moreActions,
                                                                assistantInMore: () => KapyMenuAction(
                                                                  value:
                                                                      'kapy-ai',
                                                                  label:
                                                                      _kapyPanel
                                                                          .isOpen
                                                                      ? 'Close Kapy AI'
                                                                      : 'Ask Kapy AI',
                                                                  icon: KapyIcons
                                                                      .sparklesOutlined,
                                                                  hint: widget
                                                                      .shortcuts
                                                                      .hintFor(
                                                                        ShortcutAction
                                                                            .toggleKapyAi,
                                                                      )
                                                                      ?.keycapLabel,
                                                                ),
                                                                calendarInMore: () => KapyMenuAction(
                                                                  value:
                                                                      'show-calendar',
                                                                  label:
                                                                      _calendarMemory
                                                                          .panelOpen
                                                                      ? 'Close calendar'
                                                                      : 'Show calendar',
                                                                  icon: KapyIcons
                                                                      .calendarDateOutlined,
                                                                ),
                                                                calculationsInMore:
                                                                    true,
                                                                onMore:
                                                                    moreActions
                                                                        .isEmpty
                                                                    ? null
                                                                    : (
                                                                        action,
                                                                        at,
                                                                      ) => _runPageAction(
                                                                        action,
                                                                        selected,
                                                                        at,
                                                                      ),
                                                                onSubmenu:
                                                                    (
                                                                      action,
                                                                      beside,
                                                                    ) => _openPageSubmenu(
                                                                      action,
                                                                      selected,
                                                                      beside,
                                                                    ),
                                                                updates: widget
                                                                    .updates,
                                                              ),
                                                            ),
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
                                  ],
                                ),
                              ),
                              cramped: cramped,
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
            if (WindowChrome.drawsCaption)
              Positioned(
                top: 0,
                right: 0,
                child: HidingPart(
                  hides: _rowHides,
                  reveal: _rowReveal,
                  child: const CaptionButtons(),
                ),
              ),
            if (_focusTipShown)
              ToastPlace(
                child: FocusTip(
                  keys: widget.shortcuts
                      .hintFor(ShortcutAction.focusMode)
                      ?.keycapLabel,
                  onTurnOn: () {
                    _closeFocusTip();
                    if (!widget.prefs.focusMode) _toggleFocusMode();
                  },
                  onClose: _closeFocusTip,
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// Where a page with no days is, for its bar: the list's place, then the
  /// open note's folders, or a drawing's name. Archived and Hidden notes are
  /// in no folder.
  PagePath _pagePath(Note? note) {
    final tree = widget.folders?.tree;
    final folderId = note == null || _specialMode || !_canFile(note)
        ? null
        : tree?.folderOf(note.id);
    return PagePath(
      icon: _archiveMode
          ? archiveIcon
          : _trashMode
          ? trashIcon
          : _hiddenMode
          ? hiddenIcon
          : switch (_space) {
              LibrarySpace.notes => KapyIcons.noteOutlined,
              LibrarySpace.tasks => KapyIcons.tasksOutlined,
              LibrarySpace.calendar => KapyIcons.calendarDateOutlined,
              LibrarySpace.drawings => KapyIcons.penRounded,
              LibrarySpace.shared => KapyIcons.groupOutlined,
            },
      root: _listTitle,
      levels: [
        if (tree != null && folderId != null)
          for (final folder in tree.pathOf(folderId))
            (name: folder.name, folderId: folder.id),
        if (note != null && note.isDrawing) (name: note.title, folderId: null),
      ],
    );
  }

  /// The open note's save status and whatever keeps it from syncing.
  SaveState get _save {
    final account = widget.account;
    return (
      status: _saveStatus,
      problem: account == null
          ? null
          : syncProblem(
              account.syncStatus,
              paused: account.sync?.personalNeedsPro ?? false,
              waitingForPlace: _deviceWaiting,
              canAddThisDevice: switch (account.billing) {
                final billing? => devicePlaceWords(billing)?.addLabel != null,
                null => false,
              },
              signInAgain:
                  account.state == AccountState.signedOut &&
                  account.signedOutReason != null,
            ),
      onlyHere: _signedOut,
    );
  }

  /// What the page's More menu offers: Share, greyed with no note open, then
  /// the window's own actions, then the open note's, in the order and on the
  /// terms of that note's menu in the list.
  List<KapyMenuAction> _pageActions(Note? note) {
    final splitBlocker = _ownPage
        ? null
        : _workspace.paneCount >= EditorWorkspace.maxPanes
        ? 'Up to three notes side by side'
        : _selectedId == null
        ? 'Choose a note for this pane first'
        : null;
    final canSplit = !_ownPage && _workspace.canSplit;
    final mayEdit = note != null && _canEditNote(note);
    final trashed = note?.isTrashed ?? false;
    final removeShortcut = widget.shortcuts
        .hintFor(ShortcutAction.deleteNote)
        ?.keycapLabel;
    final pinned = note != null && widget.notes.isPinned(note.id);
    return [
      if (!_specialMode)
        KapyMenuAction(
          value: 'share',
          label: 'Share',
          icon: KapyIcons.shareRounded,
          enabled: _shareSelected != null,
        ),
      KapyMenuAction(
        value: 'print',
        label: 'Print…',
        icon: KapyIcons.printerOutlined,
        hint: widget.shortcuts.hintFor(ShortcutAction.printNote)?.keycapLabel,
        enabled: note != null,
      ),
      if (_specialMode)
        KapyMenuAction(
          value: 'export',
          label: 'Save as a file',
          icon: KapyIcons.exportOutlined,
          hint: widget.shortcuts
              .hintFor(ShortcutAction.exportNote)
              ?.keycapLabel,
          enabled: note != null,
        ),
      KapyMenuAction(
        value: 'split',
        label: canSplit ? 'Split view' : splitBlocker ?? 'Split view',
        icon: KapyIcons.viewColumnOutlined,
        hint: canSplit
            ? widget.shortcuts.hintFor(ShortcutAction.splitEditor)?.keycapLabel
            : null,
        enabled: canSplit,
      ),
      ?_focusModeAction,
      ?_onTopAction,
      ?_calculationsAction(note, phone: false),
      if (note != null && !_specialMode)
        KapyMenuAction(
          value: 'pin',
          label: pinned ? 'Unpin note' : 'Pin note',
          icon: KapyIcons.pinOutlined,
        ),
      if (note != null && _canMoveToFolder(note))
        const KapyMenuAction(
          value: 'folder',
          label: 'Move to notebook…',
          icon: KapyIcons.folderMoveOutlined,
          submenu: true,
        ),
      if (mayEdit && !trashed && widget.days != null) ...[
        const KapyMenuAction(
          value: 'day',
          label: 'Move to another day',
          icon: KapyIcons.calendarOutlined,
        ),
        if (widget.days!.dayOf(note.id) != null)
          const KapyMenuAction(
            value: 'undate',
            label: 'Remove day',
            icon: KapyIcons.calendarRemoveOutlined,
          ),
        _whenAction(note),
      ],
      if (mayEdit && !_specialMode && !note.isShared)
        const KapyMenuAction(
          value: 'hide',
          label: 'Move to Hidden Notes',
          icon: hiddenIcon,
        ),
      if (mayEdit && _archiveMode)
        const KapyMenuAction(
          value: 'restore',
          label: 'Restore note',
          icon: restoreIcon,
        ),
      if (mayEdit && _hiddenMode && !trashed)
        const KapyMenuAction(
          value: 'unhide',
          label: 'Move to Notes',
          icon: unhideIcon,
        ),
      if (!mayEdit && note != null && _sharedBy(note) != null)
        KapyMenuAction(
          value: 'delete',
          label: _asksToDelete(note) ? 'Remove note…' : 'Remove note',
          icon: deleteIcon,
          destructive: true,
        ),
      if (mayEdit && trashed) ...[
        const KapyMenuAction(
          value: 'put-back',
          label: 'Put back',
          icon: restoreIcon,
        ),
        KapyMenuAction(
          value: 'delete',
          label: _sharedBy(note) == null ? 'Delete now…' : 'Remove note…',
          icon: deleteIcon,
          hint: removeShortcut,
          destructive: true,
        ),
      ] else if (mayEdit)
        KapyMenuAction(
          value: _specialMode ? 'delete' : 'archive',
          label: !_specialMode
              ? 'Archive note'
              : _asksToDelete(note)
              ? 'Delete note…'
              : 'Delete note',
          icon: _specialMode ? trashIcon : archiveIcon,
          hint: removeShortcut,
          destructive: _specialMode,
        ),
    ];
  }

  /// Print… and Save as a file for the note in front, from their keys and the Mac's
  /// File menu: none on Tasks or the calendar.
  VoidCallback? get _printCommand =>
      _tasksMode || _calendarMode ? null : _printOpenNote;
  VoidCallback? get _exportCommand =>
      _tasksMode || _calendarMode ? null : _exportOpenNote;

  /// What the Mac's menu bar reads besides the page's own state: the open
  /// note and its tags, and the calendar's and Kapy AI's panels.
  late final Listenable _menuBarSources = Listenable.merge([
    _toolbarSources,
    widget.notes,
    _calendarMemory,
    _kapyPanel,
  ]);

  /// [_menuBarSources] and the meeting control, which the page is handed
  /// once there is one: a recording changes the Note menu's last group.
  Listenable get _menuBarListenable {
    final control = widget.meetingControl;
    if (_menuBarListening == null || _menuBarControl != control) {
      _menuBarControl = control;
      _menuBarListening = Listenable.merge([_menuBarSources, ?control]);
    }
    return _menuBarListening!;
  }

  Listenable? _menuBarListening;
  MeetingControl? _menuBarControl;

  /// The Mac's menu bar (KAP-1035): every command the page's bar and its
  /// More offer, in the menus a Mac person looks in, by the app's own names
  /// and with the keys Settings gives them. What is switched off is left
  /// out, and what can't be done now is greyed.
  Map<MacMenuName, List<List<MacMenuItem>>> _macMenus() {
    final notesPage = !_tasksMode && !_calendarMode;
    final note = notesPage && _notebookInFront == null
        ? _shownNote(_selectedId)
        : null;
    final calculations = note == null
        ? null
        : _calculationsAction(note, phone: false);
    return {
      MacMenuName.file: [
        [
          MacMenuItem(
            'newNote',
            'New Note',
            keys: ShortcutAction.newNote,
            onChoose: _createInSpace,
          ),
          MacMenuItem(
            'newDrawing',
            'New Drawing',
            keys: ShortcutAction.newDrawing,
            onChoose: () => _createNote(drawing: true),
          ),
        ],
        [
          MacMenuItem(
            'closeTab',
            'Close Tab',
            keys: ShortcutAction.closeTab,
            onChoose: _closeShortcutAction,
          ),
          MacMenuItem(
            'reopenTab',
            'Reopen Closed Tab',
            keys: ShortcutAction.reopenTab,
            onChoose: _ownPage ? null : _reopenTab,
          ),
        ],
        [
          MacMenuItem(
            'importNotes',
            'Import…',
            keys: ShortcutAction.importNotes,
            onChoose: _importNotes,
          ),
        ],
        [
          MacMenuItem(
            'share',
            'Share…',
            onChoose: notesPage ? _shareSelected : null,
          ),
          MacMenuItem(
            'exportNote',
            'Save as a File…',
            keys: ShortcutAction.exportNote,
            onChoose: _exportCommand,
          ),
          MacMenuItem(
            'printNote',
            'Print…',
            keys: ShortcutAction.printNote,
            onChoose: _printCommand,
          ),
        ],
      ],
      MacMenuName.view: [
        [
          MacMenuItem(
            'toggleSidebar',
            _listShown ? 'Hide Notes List' : 'Show Notes List',
            keys: ShortcutAction.toggleSidebar,
            onChoose: _toggleList,
          ),
          if (_calendars != null)
            MacMenuItem(
              'calendarPanel',
              _calendarMemory.panelOpen && notesPage
                  ? 'Hide Calendar'
                  : 'Show Calendar',
              onChoose: notesPage ? _calendarMemory.togglePanel : null,
            ),
          if (_kapyAi != null)
            MacMenuItem(
              'toggleKapyAi',
              _kapyPanel.isOpen ? 'Hide Kapy AI' : 'Show Kapy AI',
              keys: ShortcutAction.toggleKapyAi,
              onChoose: _toggleKapyAi,
            ),
          if (_kapyAi != null)
            MacMenuItem(
              'kapyAiLargeView',
              'Large View',
              keys: ShortcutAction.kapyAiLargeView,
              onChoose: _toggleKapyAiLarge,
              checked: _kapyPanel.isLarge && _kapyAiLargeFits,
            ),
        ],
        [
          MacMenuItem(
            'splitEditor',
            'Split View',
            keys: ShortcutAction.splitEditor,
            onChoose: _ownPage || !_workspace.canSplit ? null : _splitEditor,
          ),
          MacMenuItem(
            'focusMode',
            'Focus Mode',
            keys: ShortcutAction.focusMode,
            onChoose: _touchLayout ? null : _toggleFocusMode,
            checked: widget.prefs.focusMode,
          ),
        ],
        [
          if (widget.prefs.resultsVisible)
            MacMenuItem(
              'calculations',
              macMenuTitle(calculations?.label ?? 'Hide results'),
              onChoose: calculations == null
                  ? null
                  : () => _toggleCalculations(note!.id),
            ),
        ],
      ],
      MacMenuName.note: _noteMenuBar(note),
      MacMenuName.window: [
        [
          MacMenuItem(
            'toggleAlwaysOnTop',
            'Keep on Top',
            keys: ShortcutAction.toggleAlwaysOnTop,
            onChoose: _pinToggle == null ? null : _keepOnTopQuietly,
            checked: widget.prefs.alwaysOnTop,
          ),
        ],
      ],
    };
  }

  /// The Mac's Note menu: what the open note's More offers it, and Tags…
  /// as its row does, in the groups of a note's menu. With no note open,
  /// the lines a note would have, greyed.
  List<List<MacMenuItem>> _noteMenuBar(Note? note) {
    const groups = [
      {'pin', 'tags', 'folder'},
      {'day', 'undate', 'when'},
      {'hide', 'restore', 'unhide', 'put-back'},
      {'archive', 'delete'},
    ];
    final tags =
        widget.tags != null &&
        !_specialMode &&
        (note == null || _canEditNote(note));
    final actions = note == null
        ? [
            const KapyMenuAction(value: 'pin', label: 'Pin note'),
            if (widget.folders != null)
              const KapyMenuAction(value: 'folder', label: 'Move to notebook…'),
            if (widget.days != null)
              const KapyMenuAction(value: 'day', label: 'Move to another day'),
            const KapyMenuAction(value: 'hide', label: 'Move to Hidden Notes'),
            const KapyMenuAction(value: 'archive', label: 'Archive note'),
          ]
        : _pageActions(note);
    return [
      for (final group in groups)
        [
          for (final action in actions) ...[
            if (group.contains(action.value))
              MacMenuItem(
                action.value,
                // The day's chooser asks before it moves the note, which
                // a Mac's menus mark with an ellipsis.
                [
                  macMenuTitle(action.label),
                  if (action.value == 'day') '…',
                ].join(),
                keys: switch (action.value) {
                  'archive' => ShortcutAction.deleteNote,
                  'delete' when action.hint != null =>
                    ShortcutAction.deleteNote,
                  _ => null,
                },
                onChoose: note == null
                    ? null
                    : () => _runPageAction(action.value, note, _menuBarSpot),
              ),
            if (action.value == 'pin' && tags && group.contains('tags'))
              MacMenuItem(
                'tags',
                'Tags…',
                onChoose: note == null
                    ? null
                    : () => _runPageAction('tags', note, _menuBarSpot),
              ),
          ],
        ],
      if (widget.meetingControl case final control?) _recordingMenuBar(control),
    ];
  }

  /// The Note menu's recording group, while meeting notes are on: the
  /// live control's commands, without keys. Record Meeting starts one now;
  /// the rest act on the recording under way and are greyed without one.
  List<MacMenuItem> _recordingMenuBar(MeetingControl control) {
    final state = control.recorder.value;
    final recording = state is InProgress;
    return [
      MacMenuItem(
        'recordMeeting',
        'Record Meeting',
        onChoose: recording
            ? null
            : () => unawaited(recordMeetingByHand(control)),
      ),
      MacMenuItem(
        'offTheRecord',
        'Off the Record',
        onChoose: !recording
            ? null
            : state is OffTheRecord
            ? () => unawaited(control.resume())
            : () => unawaited(control.offTheRecord()),
        checked: state is OffTheRecord,
      ),
      MacMenuItem(
        'stopRecording',
        'Stop Recording',
        onChoose: recording ? () => unawaited(control.stop()) : null,
      ),
      MacMenuItem(
        'splitRecording',
        'Split Here',
        onChoose: recording
            ? () => unawaited(_splitFromMenuBar(control))
            : null,
      ),
      MacMenuItem(
        'copyChatLine',
        'Copy a Line for the Chat',
        onChoose: recording ? () => unawaited(control.copyLine()) : null,
      ),
      MacMenuItem(
        'stopAndDeleteRecording',
        'Stop and Delete…',
        onChoose: recording
            ? () => unawaited(_stopAndDeleteFromMenuBar(control))
            : null,
      ),
    ];
  }

  /// Split Here from the menu bar: a recording that can't go on says so on
  /// the control, as it does from the control's own menu.
  Future<void> _splitFromMenuBar(MeetingControl control) async {
    try {
      await control.split();
    } on MeetingAudioException {
      return;
    }
  }

  /// Stop and Delete… asks first: a menu is chosen in passing more easily
  /// than the control's own button is pressed. It asks about the recording
  /// under way and deletes only that one: once it has ended the question
  /// closes by itself, and one started since stays.
  Future<void> _stopAndDeleteFromMenuBar(MeetingControl control) async {
    final recorder = control.recorder;
    DateTime? startedAt() => switch (recorder.value) {
      InProgress(:final startedAt) => startedAt,
      _ => null,
    };
    final asked = startedAt();
    if (asked == null) return;
    final stillAsked = ValueNotifier(true);
    void check() => stillAsked.value = startedAt() == asked;
    recorder.addListener(check);
    try {
      final sure = await _confirmDelete(
        title: 'Stop and delete this recording?',
        body:
            'Recording stops, and what was recorded so far is deleted. No '
            'notes are written from it, and your own notes stay.',
        action: 'Stop and delete',
        stillAsked: stillAsked,
      );
      if (sure && mounted && startedAt() == asked) {
        await control.stopAndDelete();
      }
    } finally {
      recorder.removeListener(check);
      stillAsked.dispose();
    }
  }

  /// Where a list the menu bar opens goes, as one from ⌘K does: across the
  /// window's middle, under its top.
  MenuSpot get _menuBarSpot {
    final window = MediaQuery.sizeOf(context);
    return spotAt(
      Offset(
        (window.width - TagPopover.defaultWidth) / 2,
        commandMenuTop(window),
      ),
    );
  }

  /// A phone note's More menu, in M09's groups: its day, then what files and
  /// shares it, then Hidden Notes, then the ways out of the list.
  KapyMenu _phoneMenu(Note note) {
    final mayEdit = _canEditNote(note);
    final trashed = note.isTrashed;
    final theirs = _sharedBy(note) != null;
    final days = widget.days;
    return (
      heading: null,
      groups: [
        [
          if (mayEdit && !trashed && days != null) ...[
            const KapyMenuAction(
              value: 'day',
              label: 'Move to another day',
              icon: KapyIcons.calendarOutlined,
            ),
            if (days.dayOf(note.id) != null)
              const KapyMenuAction(
                value: 'undate',
                label: 'Remove day',
                icon: KapyIcons.calendarRemoveOutlined,
              ),
            _whenAction(note),
          ],
        ],
        [
          if (_windowLayout == WindowLayout.phone && _noteDays)
            KapyMenuAction(
              value: 'week',
              label: widget.prefs.phoneWeekShown ? 'Hide week' : 'Show week',
              icon: KapyIcons.calendarDateOutlined,
            ),
          ?_calculationsAction(note, phone: true),
          if (!_specialMode)
            KapyMenuAction(
              value: 'pin',
              label: widget.notes.isPinned(note.id) ? 'Unpin note' : 'Pin note',
              icon: KapyIcons.pinOutlined,
            ),
          if (!_specialMode)
            const KapyMenuAction(
              value: 'share',
              label: 'Share',
              icon: KapyIcons.shareRounded,
            ),
          const KapyMenuAction(
            value: 'print',
            label: 'Print',
            icon: KapyIcons.printerOutlined,
          ),
          if (_specialMode)
            const KapyMenuAction(
              value: 'export',
              label: 'Save as a file',
              icon: KapyIcons.exportOutlined,
            ),
          if (widget.folders != null &&
              !_specialMode &&
              _canFile(note) &&
              _listsAsNote(note))
            const KapyMenuAction(
              value: 'folder',
              label: 'Move to notebook…',
              icon: KapyIcons.folderMoveOutlined,
            ),
          if (mayEdit && !_specialMode && widget.tags != null)
            const KapyMenuAction(
              value: 'tags',
              label: 'Tags…',
              icon: KapyIcons.tagRounded,
            ),
        ],
        [
          if (mayEdit && !_specialMode && !note.isShared)
            const KapyMenuAction(
              value: 'hide',
              label: 'Move to Hidden Notes',
              icon: hiddenIcon,
            ),
          if (mayEdit && _archiveMode)
            const KapyMenuAction(
              value: 'restore',
              label: 'Restore note',
              icon: restoreIcon,
            ),
          if (mayEdit && _hiddenMode && !trashed)
            const KapyMenuAction(
              value: 'unhide',
              label: 'Move to Notes',
              icon: unhideIcon,
            ),
          if (mayEdit && trashed)
            const KapyMenuAction(
              value: 'put-back',
              label: 'Put back',
              icon: restoreIcon,
            ),
        ],
        [
          if (mayEdit && !_specialMode)
            const KapyMenuAction(
              value: 'archive',
              label: 'Archive note',
              icon: archiveIcon,
            ),
          if (_canRemoveNote(note))
            KapyMenuAction(
              value: 'delete',
              label: theirs
                  ? ['Remove note', if (_asksToDelete(note)) '…'].join()
                  : trashed
                  ? 'Delete now…'
                  : ['Delete note', if (_asksToDelete(note)) '…'].join(),
              icon: trashed || theirs ? deleteIcon : trashIcon,
              destructive: true,
            ),
        ],
      ],
    );
  }

  /// Hide results or Show results, for a note that has one while
  /// its page shows answers at all: a phone always does, a desktop unless
  /// they are off for the whole app.
  KapyMenuAction? _calculationsAction(Note? note, {required bool phone}) {
    if (note == null ||
        !(phone || widget.prefs.resultsVisible) ||
        !_calculating.contains(note.id)) {
      return null;
    }
    final hidden = widget.notes.calculationsHidden(note.id);
    return KapyMenuAction(
      value: 'calculations',
      label: switch ((hidden, AppPlatform.isDesktop)) {
        (true, true) => 'Show results',
        (false, true) => 'Hide results',
        (true, false) => 'Show calculations',
        (false, false) => 'Hide calculations',
      },
      icon: KapyIcons.calculatorOutlined,
    );
  }

  /// The note's calculations switch for a bar: the calculator, quieter while
  /// they are hidden, and a tooltip for what a press does.
  Widget? _calculationsButton(
    Note? note, {
    required double extent,
    required double radius,
    required double iconSize,
  }) {
    final action = _calculationsAction(note, phone: false);
    if (note == null || action == null) return null;
    final hidden = widget.notes.calculationsHidden(note.id);
    return CompactIconButton(
      key: const ValueKey('note-calculations'),
      tooltip: action.label,
      extent: extent,
      radius: radius,
      onPressed: () => _toggleCalculations(note.id),
      foregroundColor: hidden ? context.palette.textTertiary : null,
      icon: KapyIcon(KapyIcons.calculatorOutlined, size: iconSize),
    );
  }

  void _sayCalculates(String id, bool calculates) {
    if (calculates == _calculating.contains(id)) return;
    setState(() => calculates ? _calculating.add(id) : _calculating.remove(id));
  }

  void _toggleCalculations(String id) => setState(
    () => widget.notes.setCalculationsHidden(
      id,
      hidden: !widget.notes.calculationsHidden(id),
    ),
  );

  /// Does what the page's More menu names: the window's own actions, then
  /// the folder's in front or the open note's. [at] is where a list or a
  /// field it opens goes.
  void _runPageAction(String action, Note? note, MenuSpot at) {
    switch (action) {
      case 'split':
        _splitEditor();
      case 'on-top':
        _keepOnTopQuietly();
      case 'focus-mode':
        _toggleFocusMode();
      case 'show-calendar':
        _calendarMemory.togglePanel();
      case 'kapy-ai':
        _toggleKapyAi();
      case 'week':
        setState(
          () => widget.prefs.phoneWeekShown = !widget.prefs.phoneWeekShown,
        );
    }
    if (_notebookInFront case final folderId?) {
      if (widget.folders!.tree.byId(folderId) case final folder?) {
        _runDesktopNotebookAction(action, folder);
      }
      return;
    }
    if (note == null) return;
    switch (action) {
      case 'calculations':
        _toggleCalculations(note.id);
      case 'day':
        unawaited(_moveToAnotherDay(note));
      case 'undate':
        widget.days?.clearDay(note.id);
      case 'when':
        unawaited(_editNoteTime(note));
      case 'pin':
        _togglePinnedNote(note.id);
      case 'share':
        _shareNote(note.id);
      case 'print':
        unawaited(_printNote(note));
      case 'export':
        unawaited(_exportNote(note));
      case 'folder':
        unawaited(moveNotesToFolder(context, at, widget.folders!, [note.id]));
      case 'tags':
        if (_phoneNavigator.currentContext ?? _underTags.currentContext
            case final page?) {
          unawaited(showTagPickerAt(page, at, [note.id]));
        }
      case 'hide':
        unawaited(_hideNote(note.id));
      case 'restore':
        _restoreNote(note.id);
      case 'put-back':
        _putBackNote(note.id);
      case 'unhide':
        _unhideNote(note.id);
      case 'archive':
        _archiveNote(note.id);
      case 'delete':
        unawaited(_deleteNote(note.id));
    }
  }

  /// Opens the list of a More line that has one beside More's menu: Move
  /// to… for the folder in front, or Move to folder… for the open note.
  /// Says whether the menu closes after.
  Future<bool> _openPageSubmenu(String action, Note? note, MenuSpot beside) {
    if (_notebookInFront case final folderId?) {
      if (widget.folders!.tree.byId(folderId) case final folder?) {
        return _runFolderAction(action, folder, beside);
      }
    } else if (note != null && action == 'folder') {
      return moveNotesToFolder(context, beside, widget.folders!, [
        note.id,
      ], beside: true);
    }
    return Future.value(true);
  }

  void _openTasksDone() =>
      setState(() => _taskFilter = const TaskFilter.done());

  /// What a note in Tasks offers on a right-click or a long press: show it
  /// beside the list or open it in Notes, add a task to it, then the note's own
  /// menu, the one its row in the notes list has.
  Future<void> _showTaskNoteMenu(
    BuildContext context,
    Note note,
    Offset at,
  ) async {
    final touch = AppPlatform.isMobile;
    final choice = await _showNoteMenu(
      context,
      note,
      at,
      before: [
        [
          if (!touch)
            const KapyMenuAction(
              value: 'open-note',
              label: 'Show note',
              icon: KapyIcons.sidebarRightOutlined,
            ),
          KapyMenuAction(
            value: 'open-in-notes',
            label: touch ? 'Open note' : 'Open in Notes',
            icon: KapyIcons.openExternalRounded,
          ),
          if (_canEditNote(note))
            const KapyMenuAction(
              value: 'add-task',
              label: 'Add a task',
              icon: KapyIcons.addRounded,
            ),
        ],
      ],
      ownKey: (value) => '$value-note-${note.id}',
      title: _taskNoteLabel(note),
    );
    if (!mounted) return;
    switch (choice) {
      case 'open-note':
        setState(() => _taskFilter = TaskFilter.note(note.id));
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => _tasksPage.currentState?.showNote(),
        );
      case 'open-in-notes':
        _openTaskNote(note.id);
      case 'add-task':
        setState(() => _taskFilter = TaskFilter.note(note.id));
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => _taskAddFocus.requestFocus(),
        );
    }
  }

  /// A note's own menu at [at], the one its row in the notes list has, as a
  /// sheet on a phone. The lines of [before] come over it and of [after]
  /// under it, each group on its own and keyed by [ownKey]. It does what a
  /// line of the note's own does, and answers which line of [before] or
  /// [after] was picked, for the caller to do. [openToSide] is Open to the
  /// side, where the note is somewhere it can be opened beside the one in
  /// front.
  Future<String?> _showNoteMenu(
    BuildContext context,
    Note note,
    Offset at, {
    List<List<KapyMenuAction>> before = const [],
    List<List<KapyMenuAction>> after = const [],
    required String Function(String value) ownKey,
    String? title,
    VoidCallback? openToSide,
  }) async {
    final actions = _noteMenuActions(note, openToSide: openToSide);
    final own = {
      for (final group in [...before, ...after])
        for (final line in group) line.value,
    };
    final KapyMenu menu = (
      heading: null,
      groups: [...before, ...noteMenuGroups(context, actions), ...after],
    );
    String key(String value) =>
        own.contains(value) ? ownKey(value) : '$value-note-${note.id}';
    var spot = spotAt(at);
    final choice = AppPlatform.isMobile
        ? await showKapyMenuSheet(
            context,
            menu,
            title: title ?? note.name,
            key: key,
            useRootNavigator: true,
          )
        : await showKapyContextMenu<String>(
            context: context,
            globalPosition: at,
            items: kapyMenuItems(menu, key: key),
            onClosed: (placed) => spot = placed,
            minWidth: KapyContextMenuSurface.rowMenuWidth,
            submenus: submenusOf(menu.groups.expand((group) => group)),
            onSubmenu: (choice, beside) => runNoteMenuChoice(
              context,
              choice,
              noteId: note.id,
              actions: actions,
              at: () => beside,
              beside: true,
            ),
          );
    if (!mounted || choice == null) return null;
    if (own.contains(choice)) return choice;
    if (!context.mounted) return null;
    await runNoteMenuChoice(
      context,
      choice,
      noteId: note.id,
      actions: actions,
      at: () => spot,
    );
    return null;
  }

  /// A note's own menu in Tasks and on its tab, on the terms its row in the
  /// notes list offers it.
  NoteMenuActions _noteMenuActions(Note note, {VoidCallback? openToSide}) {
    final mayEdit = _canEditNote(note);
    final theirs = _sharedBy(note) != null;
    return NoteMenuActions(
      onOpenToSide: openToSide,
      onTogglePin: () => _togglePinnedNote(note.id),
      pinned: widget.notes.isPinned(note.id),
      folders: _canMoveToFolder(note) ? widget.folders : null,
      onShare: note.isHidden || note.isArchived
          ? null
          : () => _shareNote(note.id),
      onSaveAsFile: () => unawaited(_exportNote(note)),
      onHide: mayEdit && !note.isShared
          ? () => unawaited(_hideNote(note.id))
          : null,
      onArchive: mayEdit ? () => _archiveNote(note.id) : null,
      archiveShortcut: widget.shortcuts.hintFor(ShortcutAction.deleteNote),
      onDelete: _canRemoveNote(note)
          ? () => unawaited(_deleteNote(note.id))
          : null,
      deleteLabel: [
        theirs ? 'Remove note' : 'Delete note',
        if (_asksToDelete(note)) '…',
      ].join(),
      deleteCannotUndo: theirs,
    );
  }

  /// Tasks on the page: Today and its date, how much is done and Choose
  /// again over Today, or the breadcrumb over the Done view.
  Widget _buildTasksPage(
    TasksController tasks, {
    required bool listVisible,
    required bool underList,
    required ({String label, String tooltip, VoidCallback onPressed}) create,
  }) {
    final filter = _taskFilter;
    final note = filter.noteId == null
        ? null
        : widget.notes.byId(filter.noteId);
    final home = note != null && tasks.read().home?.id == note.id;
    return Expanded(
      child: BackForwardArea(
        steps: _taskSteps,
        onStep: _stepTasks,
        child: TasksScreen(
          onShowInCalendar: _calendars == null ? null : _openCalendarAt,
          key: _tasksPage,
          prefs: widget.prefs,
          controller: tasks,
          filter: filter,
          addFocus: _taskAddFocus,
          words: _taskWords,
          labelOf: _taskNoteLabel,
          onOpenNote: (id) => _openWhereLeft(id, _openTaskNote),
          onOpenTask: (item) => _openNoteAt(item.note.id, item.line.end),
          onOpenDone: _openTasksDone,
          images: widget.notes.blobs,
          displayTime: widget.prefs.displayTime,
          newTaskShortcut: widget.shortcuts
              .hintFor(ShortcutAction.newNote)
              ?.keycapLabel,
          notePanel: _taskNotePanel,
          noteEditor: (note, key) =>
              _buildEditor(note, key: key, active: false, cramped: true),
          onNoteShown: _kapyPanel.close,
          toolbar: _withMeetingRowUnder(
            _clearOfWindowButtons(
              PageToolbar(
                path: filter.done
                    ? PagePath(
                        icon: KapyIcons.tasksOutlined,
                        root: LibrarySpace.tasks.title,
                        levels: const [(name: 'Done', folderId: null)],
                      )
                    : null,
                crumb: filter.done
                    ? null
                    : TasksTodayCrumb(
                        title: note == null || home
                            ? 'Today'
                            : _taskNoteLabel(note),
                        ofNote: note != null && !home,
                        now: tasks.now(),
                      ),
                listVisible: listVisible,
                underList: underList,
                onShowList: _rowListAction,
                showListShortcut: _rowListShortcut,
                showListLabel: _rowListLabel,
                create: create,
                updates: widget.updates,
                actions: [
                  if (!filter.done)
                    TasksBandActions(
                      controller: tasks,
                      filter: filter,
                      onChooseAgain: () =>
                          _tasksPage.currentState?.chooseAgain(),
                      onFind: () => _tasksPage.currentState?.openFind(),
                    ),
                  const TaskNoteToggle(),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// [toolbar] with the call and the recording under it, while one goes on:
  /// see [KapyCallRow] and [MeetingPageRow].
  Widget _withMeetingRowUnder(Widget toolbar) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [toolbar, _callRow(), _meetingPageRow()],
  );

  /// The recording at the top of the page: see [MeetingPageRow].
  Widget _meetingPageRow() => MeetingPageRow(
    control: widget.meetingControl,
    ownInFront: _meetingOwnInFront,
    lineSight: _meetingLineSight,
  );

  /// Whether the note in front has scrolled its meeting line out of sight.
  final _meetingLineSight = MeetingLineSight();

  /// Whether the note in front is the meeting's being recorded, which shows
  /// the recording under its meeting line while that line is in sight.
  bool _meetingOwnInFront() {
    final control = widget.meetingControl;
    if (control == null ||
        _calendars == null ||
        _tasksMode ||
        _calendarMode ||
        _folderInFront != null) {
      return false;
    }
    final note = _shownNote(_selectedId);
    final meeting = note == null ? null : widget.days?.meetingOf(note.id);
    return meeting != null &&
        recordsMeeting(control, meeting) &&
        !_meetingLineSight.off;
  }

  /// The open tabs, under the toolbar whenever one is open.
  Widget _buildTabRow() {
    final front = _workspace.frontTab;
    return NoteTabRow(
      tabs: [
        for (final tab in _workspace.tabs)
          if (tab.folderId case final folderId?) ...[
            if (widget.folders != null && isNotebooksPage(folderId))
              NoteTab(
                id: '${tab.id}',
                title: folderId == looseNotesPageId
                    ? 'Not in a notebook'
                    : 'Notebooks',
                icon: folderId == looseNotesPageId
                    ? KapyIcons.noteOutlined
                    : KapyIcons.notebooksRail,
                pinned: tab.pinned,
              )
            else if (widget.folders?.tree.byId(folderId) case final folder?)
              NoteTab(
                id: '${tab.id}',
                title: folder.name,
                icon: KapyIcons.folderOutlined,
                cover: lookOf(folder),
                pinned: tab.pinned,
              ),
          ] else if (widget.notes.byId(tab.noteId) case final note?)
            NoteTab(
              id: '${tab.id}',
              title: note.name,
              icon: _tabIcon(note),
              cover: _coverOf(note),
              pinned: tab.pinned,
              listedUnder: _listedUnder(note, pinned: tab.pinned),
              noteId: tab.noteIds.length == 1 ? note.id : null,
              fileable: tab.noteIds.length == 1 && _canMoveToFolder(note),
            ),
      ],
      activeId: front == null ? null : '${front.id}',
      recentIds: [for (final tab in _workspace.recentTabs) '${tab.id}'],
      onSelect: _activateTab,
      onClose: _closeTab,
      onCloseOthers: _closeOtherTabs,
      onMove: _moveTab,
      onOpenToSide: _openTabToSide,
      noteMenu: (context, tab, at, own, ownKey, openToSide) {
        final note = widget.notes.byId(tab.noteId);
        return note == null
            ? Future.value()
            : _showNoteMenu(
                context,
                note,
                at,
                after: own,
                ownKey: ownKey,
                openToSide: openToSide,
              );
      },
      onNew: _newNoteInNewTab,
      newShortcut: widget.shortcuts
          .hintFor(ShortcutAction.newNoteInNewTab)
          ?.keycapLabel,
      onPin: _pinTab,
      // While the tab is split, the chord closes its focused pane first.
      closeShortcut: _workspace.isSplit
          ? null
          : widget.shortcuts.hintFor(ShortcutAction.closeTab)?.keycapLabel,
    );
  }

  /// Keep tab on every day, or with [pin] false Keep tab on this day only,
  /// on the tab with [tabId].
  void _pinTab(String tabId, {required bool pin}) {
    if (_workspace.pin(_tabIndex(tabId), pin: pin)) setState(() {});
  }

  /// The cover of the notebook [note] is in, for its tab's mark: null for a
  /// note in none, or one notebooks don't hold.
  NotebookLook? _coverOf(Note note) {
    final tree = widget.folders?.tree;
    if (tree == null ||
        note.isTrashed ||
        note.isArchived ||
        note.isHidden ||
        !_canFile(note)) {
      return null;
    }
    return switch (tree.folderOf(note.id)) {
      final id? => switch (tree.byId(id)) {
        final folder? => lookOf(folder),
        null => null,
      },
      null => null,
    };
  }

  /// The rail's icon for where a tab's note lives.
  static KapyIconData _tabIcon(Note note) => note.isDrawing
      ? KapyIcons.penRounded
      : note.isShared
      ? KapyIcons.groupOutlined
      : KapyIcons.noteOutlined;

  /// The page under the toolbar row: one note's words scroll under it, and
  /// anything else stands below it.
  Widget _buildWideWorkspace(Sidebar sidebar, {required bool cramped}) {
    Widget below(Widget page) =>
        Builder(builder: (context) => RowInset.below(context, page));
    if (_ownPage) {
      final selected = widget.notes.byId(_selectedId);
      return below(
        selected == null
            ? _emptyPage()
            : _withTrashBar(
                selected,
                _buildEditor(
                  selected,
                  key: _archiveEditorKey,
                  active: true,
                  cramped: cramped,
                ),
              ),
      );
    }
    if (_folderInFront case final folderId?) {
      final folders = widget.folders!;
      if (folderId == looseNotesPageId) {
        return below(
          LooseNotesPage(
            key: const ValueKey('notebook-page-loose'),
            tree: folders.tree,
            notes: _filtered(_folderNotes),
            group: _groupForPage,
            noteTile: sidebar.noteTile,
          ),
        );
      }
      if (folderId == notebooksPageId) {
        return below(
          NotebooksRootPage(
            key: const ValueKey('notebook-page-root'),
            tree: folders.tree,
            notes: _folderNotes,
            onOpen: _openFolder,
            onMenu: (from, folder, at) =>
                unawaited(_desktopNotebookMenu(from, folder, at)),
            onNewTop: () =>
                _nameInTree(const SidebarNaming.create(parentId: null)),
            onFile: (noteIds, into) =>
                fileNotes(context, folders, noteIds, into),
          ),
        );
      }
      return below(_buildFolderPage(folderId, sidebar));
    }
    final panes = _workspace.panes;
    if (panes.isEmpty) return below(_emptyPage());
    if (!_workspace.isSplit) {
      final note = _shownNote(panes.single.noteId);
      final page = _buildPane(0, cramped: cramped);
      return note == null || note.isDrawing ? below(page) : page;
    }

    return below(
      PaneSplitView(
        weights: _workspace.weights,
        onWeightsChanged: (weights) =>
            setState(() => _workspace.weights = weights),
        onEqualize: () => setState(_workspace.equalizeWeights),
        children: [
          for (var index = 0; index < panes.length; index++)
            _buildPane(index, cramped: cramped),
        ],
      ),
    );
  }

  /// [notes] under the notes list's headings, for a page about notebooks,
  /// with [context] the page's own, where the notes' tags are known.
  List<NoteGroup> _groupForPage(BuildContext context, List<Note> notes) {
    final displayTime = widget.prefs.displayTime;
    return groupNotes(
      notes,
      widget.prefs.notesGrouping,
      today: dayShown(widget.notes.now(), displayTime),
      displayTime: displayTime,
      firstTag: (note) => TagMarks.of(context, note.id).firstOrNull?.name,
      ownDay: widget.days == null ? null : _ownDayOf,
    );
  }

  /// The notebook the tab in front shows: what is in it, filtered and
  /// grouped as the notes list is, with the list's own rows.
  Widget _buildFolderPage(String folderId, Sidebar sidebar) {
    final folders = widget.folders!;
    final filed = _folderNotes;
    return NotebookPage(
      key: ValueKey('notebook-page-$folderId'),
      tree: folders.tree,
      folderId: folderId,
      filed: filed,
      notes: _filtered(filed),
      filterChip: _notesFilterChip(
        LibrarySpace.notes,
        page: AppPlatform.isMobile,
      ),
      view: _notesControls(LibrarySpace.notes, onFolder: true),
      pullFilters: AppPlatform.isMobile
          ? _notesControls(LibrarySpace.notes, phone: true, onFolder: true)
          : null,
      group: _groupForPage,
      noteTile: sidebar.noteTile,
      onOpen: _openFolder,
      onOpenRoot: ({required behind}) =>
          _openFolder(notebooksPageId, behind: behind),
      onMenu: (from, folder, at) =>
          unawaited(_desktopNotebookMenu(from, folder, at)),
      onNewInside: (parentId) =>
          _nameInTree(SidebarNaming.create(parentId: parentId)),
      onFile: (noteIds, into, {adding = false}) =>
          fileNotes(context, folders, noteIds, into, adding: adding),
      addNotes: widget.prefs.addNotesShown,
      onAddNotes: (shown) => widget.prefs.addNotesShown = shown,
      askedToAdd: _addNotesAsked == folderId,
      onAskSeen: () {
        if (mounted && _addNotesAsked != null) {
          setState(() => _addNotesAsked = null);
        }
      },
      dateOf: _changedOn,
    );
  }

  /// When [note] last changed, as the notes list says it, which Add notes
  /// gives with its title.
  /// When a note in Add notes was last changed: the time today, the
  /// weekday and the day within the week ("Tue 18"), then the date.
  String _changedOn(Note note) {
    final displayTime = widget.prefs.displayTime;
    final day = dayShown(note.updatedAt, displayTime);
    final today = dayShown(widget.notes.now(), displayTime);
    final days = DateTime.utc(
      today.year,
      today.month,
      today.day,
    ).difference(DateTime.utc(day.year, day.month, day.day)).inDays;
    return days == 0
        ? SidebarTimestamp.clock(displayTime(note.updatedAt))
        : days > 0 && days < 7
        ? SidebarTimestamp.weekdayAndDay(day)
        : SidebarTimestamp.briefDay(day, today: today);
  }

  /// Does a folder's action from its card or, while it is in front, from the
  /// page's More. [at] is where a list or a field it opens goes. Says
  /// whether the menu closes after, as [runFolderAction] does.
  Future<bool> _runFolderAction(String action, Folder folder, MenuSpot at) =>
      runFolderAction(
        context,
        action,
        at,
        store: widget.folders!,
        notes: _folderNotes,
        folder: folder,
      );

  Widget _buildPane(int index, {required bool cramped}) {
    final pane = _workspace.panes[index];
    final note = _shownNote(pane.noteId);
    final active = _workspace.activePane == index;
    final split = _workspace.isSplit;

    final Widget body;
    if (note != null) {
      body = _withDayCall(
        note,
        _buildEditor(
          note,
          key: _paneEditorKey(note.id),
          active: active,
          cramped: cramped,
          onFocus: () => _activatePane(index),
        ),
        bottom: MediaQuery.paddingOf(context).bottom + 20,
      );
    } else if (split) {
      body = EmptyPane(
        active: active,
        onCreate: _createInSpace,
        onShowNotes: _listShown ? null : () => _setListShown(true),
      );
    } else {
      body = _emptyPage();
    }

    return EditorPaneFrame(
      key: ValueKey('editor-pane-${pane.id}'),
      index: index,
      paneCount: _workspace.paneCount,
      active: active,
      title: note?.name,
      shared: note?.isShared ?? false,
      dragData: note == null
          ? null
          : NoteDragData(noteId: note.id, title: note.name),
      onActivate: () => _activatePane(index),
      onTitlePressed: () => _focusPane(index),
      onClose: split ? () => _closePane(index) : null,
      closeShortcut: widget.shortcuts
          .hintFor(ShortcutAction.closeTab)
          ?.keycapLabel,
      planDrop: (data, zone) => _planDrop(data, index, zone),
      onDrop: (data, zone) => _dropNote(data, index, zone),
      child: body,
    );
  }

  /// A phone: the space's list over the bar and the +, and a note's page
  /// pushed over the list while it is open. Back, from the page's own button,
  /// iOS's edge swipe or Android's predictive back, pops the page.
  Widget _buildPhone(BuildContext context) {
    final selected = _shownNote(_selectedId);
    final level = _phoneLevelPage;
    // Every level is a page, so Back, from the page's own button, Android's
    // gesture or iOS's edge swipe, which follows the finger, goes up one: a
    // note to the list it was opened from, never to another note, and a list
    // opened from its tab's own page (Pinned, Archive, Hidden, Drawings,
    // Shared, a folder) to that page. There, what the page has open goes next
    // (see [_phoneRootBack]), and only then does the app itself leave.
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: Theme.of(context).brightness == Brightness.dark
          ? SystemUiOverlayStyle.light
          : SystemUiOverlayStyle.dark,
      child: ToastClearanceScope(
        child: NotebooksSidebarHost(
          controller: _sidebar,
          // An iPhone's tabs open it from their left edge too; a page over
          // them goes back from there instead.
          edgePull:
              Theme.of(context).platform == TargetPlatform.iOS &&
              level == null &&
              !_phonePageShown,
          panel: (context) => _sidebarPanel(),
          child: NavigatorPopHandler(
            onPopWithResult: (_) {
              // Back closes the sidebar first, through its own entry.
              if (_sidebar.isOpen) return;
              if (_phoneNavigator.currentState case final pages?) {
                unawaited(pages.maybePop());
              }
            },
            child: Navigator(
              key: _phoneNavigator,
              pages: [
                MaterialPage(
                  key: _phoneListPage,
                  child: _phoneList(root: true),
                ),
                if (level != null)
                  MaterialPage(key: level, child: _phoneList()),
                if (_phonePageShown)
                  MaterialPage(
                    key: _phoneTopPage,
                    child: _phonePage(selected, _phoneEditorKey),
                  ),
              ],
              onDidRemovePage: _popLevel,
              transitionDelegate: _folding
                  ? const _AtOnce()
                  : const DefaultTransitionDelegate<void>(),
            ),
          ),
        ),
      ),
    );
  }

  /// The regular layout, where a touch screen has room for the list beside
  /// the note (Duo, p-E-0): the rail, the list column and the note. Each
  /// part is the phone's own, the list on the phone's navigator and the note
  /// on its editor, so what a fold keeps is the very same widget. Kapy AI
  /// takes the list column's place beside the note, or made large, from the
  /// rail or its Large view, the list's and the note's, with its chats in a
  /// column of its own.
  Widget _buildRegular(BuildContext context) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: Theme.of(context).brightness == Brightness.dark
          ? SystemUiOverlayStyle.light
          : SystemUiOverlayStyle.dark,
      child: ListenableBuilder(
        listenable: _kapyPanel,
        builder: (context, _) {
          final palette = context.palette;
          final ai = _kapyAiOn ? _kapyAi : null;
          final large = _regularLarge;
          final chat = ai != null && _kapyPanel.isOpen && _kapySheet == null
              ? KeyedSubtree(
                  key: _regularKapyAi,
                  child: SafeArea(
                    minimum: EdgeInsets.only(
                      bottom: MediaQuery.viewInsetsOf(context).bottom,
                    ),
                    child: _kapyAiPanel(
                      ai,
                      onClose: _kapyPanel.close,
                      onOpenNote: (id) {
                        if (large) _selectTouchSpace(TouchSpace.notes);
                        _openKapySource(id);
                      },
                    ),
                  ),
                )
              : null;
          final selected = _shownNote(_selectedId);
          final column = large
              ? null
              : chat ??
                    (_regularListShown
                        ? NavigatorPopHandler(
                            onPopWithResult: (_) {
                              if (_phoneNavigator.currentState
                                  case final pages?) {
                                unawaited(pages.maybePop());
                              }
                            },
                            child: Navigator(
                              key: _phoneNavigator,
                              pages: [
                                MaterialPage(
                                  key: _phoneListPage,
                                  child: _phoneList(root: true),
                                ),
                                if (_phoneLevelPage case final level?)
                                  MaterialPage(key: level, child: _phoneList()),
                              ],
                              onDidRemovePage: _popLevel,
                              transitionDelegate: _folding
                                  ? const _AtOnce()
                                  : const DefaultTransitionDelegate<void>(),
                            ),
                          )
                        : null);
          final main = large
              ? chat ?? ColoredBox(color: palette.sidebarColor)
              : selected == null && !_noteDays
              ? ColoredBox(
                  color: palette.sidebarColor,
                  child: SafeArea(child: _emptyPage()),
                )
              : _phonePageBody(selected, _phoneEditorKey);
          return ToastClearanceScope(
            child: Material(
              color: palette.sidebarColor,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ListenableBuilder(
                    listenable: _toolbarSources,
                    builder: (context, _) => TouchRail(
                      space: _touchSpace,
                      onSelected: _selectTouchSpace,
                      onCreate: _createFromRail,
                      onSettings: _showSettings,
                      showKapyAi: _kapyAiOn,
                      tasks: _taskController != null,
                      foldersDot: _invitationsWaiting > 0,
                      streak: widget.notes.streak,
                      user: widget.account?.user,
                      billing: widget.account?.billing,
                      signedOut: _signedOutWords,
                    ),
                  ),
                  // The rail holds the left edge's inset, and the note the
                  // right's.
                  MediaQuery.removePadding(
                    context: context,
                    removeLeft: true,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (column != null)
                          DecoratedBox(
                            position: DecorationPosition.foreground,
                            decoration: BoxDecoration(
                              border: Border(
                                right: BorderSide(
                                  color: palette.paneEdge,
                                  width: AppHairline.of(context),
                                ),
                              ),
                            ),
                            child: SizedBox(
                              width: _regularListWidth(context),
                              child: MediaQuery.removePadding(
                                context: context,
                                removeRight: true,
                                child: column,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: MediaQuery.removePadding(
                      context: context,
                      removeLeft: true,
                      child: main,
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  /// The regular layout's list column: 300 where the window is wide, as the
  /// Duo held sideways is, and 260 where it is narrower, as upright.
  double _regularListWidth(BuildContext context) =>
      _regularSideways(context) ? 300 : 260;

  /// The regular layout in a window as wide as the Duo held sideways, where
  /// the note's words stand 32 in from the pane's edges rather than 20.
  bool _regularSideways(BuildContext context) =>
      _windowLayout == WindowLayout.regular &&
      MediaQuery.sizeOf(context).width >= 840;

  /// Kapy AI's panel in the regular layout, one widget wherever it stands,
  /// so moving from beside the note to the large view keeps what it shows.
  final _regularKapyAi = GlobalKey();

  /// The rail's place open: the phone's tab, with Notes' Folders heading as
  /// a place of its own.
  TouchSpace get _touchSpace => _regularLarge
      ? TouchSpace.kapyAi
      : switch (_phoneTab) {
          PhoneTab.tasks => TouchSpace.tasks,
          PhoneTab.calendar => TouchSpace.calendar,
          PhoneTab.notes when _foldersHeading => TouchSpace.folders,
          PhoneTab.notes => TouchSpace.notes,
        };

  /// Whether the regular layout shows Kapy AI's large view, the rail's Kapy
  /// AI, in place of the list and the note.
  bool get _regularLarge =>
      _windowLayout == WindowLayout.regular && _kapyAiOn && _kapyPanel.isLarge;

  /// A place picked on the rail, as the phone's bar picks its tabs. Kapy AI
  /// is its large view, with the chat already open beside a note if there is
  /// one; leaving it puts the chat away.
  void _selectTouchSpace(TouchSpace space) {
    final again = space == _touchSpace;
    if (space != TouchSpace.kapyAi && _regularLarge) _kapyPanel.close();
    switch (space) {
      case TouchSpace.notes || TouchSpace.folders when again:
        _selectPhoneTab(PhoneTab.notes);
      case TouchSpace.notes || TouchSpace.folders:
        _showHeading(folders: space == TouchSpace.folders);
      case TouchSpace.kapyAi when _kapyPanel.isOpen:
        _kapyPanel.enlarge();
      case TouchSpace.kapyAi:
        _openKapyAi(aboutNote: false, large: true);
      case TouchSpace.tasks:
        _showHome(tasks: true);
      case TouchSpace.calendar:
        _selectPhoneTab(PhoneTab.calendar);
    }
  }

  /// The rail's +: what the phone's makes, the note or task its place makes
  /// first.
  void _createFromRail() => _createFromPhone(_tasksMode ? 'task' : 'note');

  /// Whether this page has hidden Android's status bar; see [_syncStatusBar].
  bool _statusBarHidden = false;

  /// Hides Android's status bar while the keyboard leaves a phone on its side
  /// a cramped page to write in, and shows it again as soon as that stops:
  /// the keyboard closes, the phone turns upright, the caret leaves the note,
  /// or the app leaves the foreground. iPhones hide it in landscape on their
  /// own.
  void _syncStatusBar() {
    if (!AppPlatform.isAndroid || !mounted) return;
    final view = View.of(context);
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    final hide =
        (lifecycle == null || lifecycle == AppLifecycleState.resumed) &&
        isCrampedPage(
          view.physicalSize / view.devicePixelRatio,
          view.viewInsets.bottom / view.devicePixelRatio,
        ) &&
        (_phoneEditorKey.currentState?.writing ??
            _selectedEditor?.writing ??
            false);
    if (hide == _statusBarHidden) return;
    _statusBarHidden = hide;
    unawaited(StatusBar.setHidden(hide));
  }

  static const _phoneListPage = ValueKey('phone-list');

  /// Whether Home's list is narrowed by a tag, a kind of note or a time,
  /// which Android's Back clears before it leaves the app.
  bool get _homeNarrowed =>
      _when != NotesWhen.anyTime ||
      filtersNarrowed(show: _show, media: _mediaFilter, tags: _tagsNarrowed);

  /// Whether a phone's page is up, over the list: a note's, or the day's own
  /// page where a day with no tab in front was picked.
  bool get _phonePageShown =>
      _phonePageOpen &&
      (_shownNote(_selectedId) != null || _phoneDayPage && _noteDays);

  /// Whether a phone shows the day's own page while no note is open: after
  /// a day is picked or the app opens on one with no tab in front. A page
  /// left with no note otherwise goes back to the list, as closing its last
  /// tab or deleting its note does.
  bool _phoneDayPage = false;

  /// Back from the page to the list it was pushed over.
  void _closePhonePage() {
    if (!_phonePageOpen) return;
    FocusManager.instance.primaryFocus?.unfocus();
    _scrolled.clear();
    setState(() => _phonePageOpen = false);
    _startHeldDay();
    _scheduleDiscardAbandonedBlanks();
    final find = _findOnBack;
    _findOnBack = null;
    final ask = _askOnBack;
    _askOnBack = null;
    if (ask != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_openAskBox(words: ask));
      });
    }
    if (find == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(_openCommandMenu(field: find.field, again: true));
      }
    });
  }

  /// The list a phone opens from its tab's own page, on a page of its own
  /// over it, or null on that page. Tasks and Kapy AI open none: a list left
  /// under Tasks comes back with Notes.
  _PhoneLevel? get _phoneLevel {
    if (_tasksMode) return null;
    if (_hiddenMode) return _PhoneLevel.hidden;
    if (_archiveMode) return _PhoneLevel.archive;
    if (_trashMode) return _PhoneLevel.trash;
    if (_phoneTab != PhoneTab.notes) return null;
    final regular = _windowLayout == WindowLayout.regular;
    // On a phone Drawings, Shared and a notebook from the sidebar take
    // Notes' place; only a notebook opened from a page is a level over it.
    return switch (_foldersHeading) {
      false when _showingPinnedOnly => _PhoneLevel.pinned,
      true when regular && _drawingsOnly => _PhoneLevel.drawings,
      true when regular && _sharedPage => _PhoneLevel.shared,
      true when _phoneOverPlace && _phoneFolderShown != null =>
        _PhoneLevel.folder,
      _ => null,
    };
  }

  /// The key of [_phoneLevel]'s page. A folder's names the folder, so
  /// another folder is another page.
  ValueKey<Object>? get _phoneLevelPage => switch (_phoneLevel) {
    null => null,
    final level => ValueKey((level, _phoneFolderShown?.id)),
  };

  /// The page Back took off the phone's navigator: the note goes back to its
  /// list, and a level to its tab's own page. A page the state let go of
  /// first, as opening a tab, a space or another note does, changes nothing
  /// more.
  void _popLevel(Page<Object?> page) {
    if (page.key == _phoneTopPage) return _closePhonePage();
    if (page.key != _phoneLevelPage) return;
    switch (_phoneLevel) {
      case _PhoneLevel.pinned:
        setState(() => _pinnedOnly = false);
      case _PhoneLevel.archive || _PhoneLevel.hidden || _PhoneLevel.trash:
        _setShow(NotesShow.all);
      case _:
        _leaveNotebooksLevel();
    }
  }

  /// Back on the phone's tab's own page, where the picks, another tab, the
  /// Folders heading and a filter are in the page rather than pages of their
  /// own: Tasks returns to Notes, and the picks let
  /// go, though not in the rail's Kapy AI, which doesn't show them;
  /// then another tab returns to Notes, the regular layout's Folders to the
  /// Notes heading, and Notes clears its filter.
  bool get _phoneRootHolds =>
      _tasksMode ||
      (_picks.on && !_regularLarge) ||
      _phoneTab != PhoneTab.notes ||
      (_foldersHeading && _windowLayout == WindowLayout.regular) ||
      _phoneAwayFromAllNotes ||
      _homeNarrowed;

  void _phoneRootBack() {
    if (_tasksMode) {
      _showHome(tasks: false);
    } else if (_picks.on && !_regularLarge) {
      _picks.clear();
    } else if (_phoneTab != PhoneTab.notes) {
      setState(() => _phoneTab = PhoneTab.notes);
    } else if (_foldersHeading && _windowLayout == WindowLayout.regular) {
      setState(() => _foldersHeading = false);
    } else if (_phoneAwayFromAllNotes) {
      _leaveNotebooks();
    } else {
      _showSpace(LibrarySpace.notes);
    }
  }

  /// Draws [build] as the phone's tab's own page has the list under the
  /// level opened from it: nothing pinned-only, archived, hidden, drawn,
  /// shared or, outside the regular layout, in a folder. The fields are back
  /// before it returns, so only what it builds sees the change; Back to that
  /// page makes it for good (see [_popLevel]).
  T _asPhoneRoot<T>(T Function() build) {
    final pinned = _pinnedOnly;
    final archive = _archiveMode;
    final hidden = _hiddenMode;
    final trash = _trashMode;
    final drawings = _drawingsOnly;
    final tab = _sidebarTab;
    final folder = _phoneFolder;
    final heading = _foldersHeadingShown;
    final under = _phoneOverPlace ? _phoneUnder : null;
    _pinnedOnly = _archiveMode = _hiddenMode = _trashMode = false;
    if (_windowLayout == WindowLayout.regular) {
      // The regular layout's Folders keeps its chosen folder on its own
      // page, under the tree, rather than on a level over it.
      _drawingsOnly = false;
      _sidebarTab = SidebarTab.mine;
    } else {
      // A phone's tab shows the place the sidebar picked: All notes,
      // Shared, Drawings or a notebook, under what was opened from it, and
      // under Tasks as Tasks found it (KAP-1046).
      final space =
          under?.space ??
          (_tasksMode ? _spaceBeforeTasks : null) ??
          (_drawingsOnly
              ? LibrarySpace.drawings
              : _sidebarTab == SidebarTab.shared
              ? LibrarySpace.shared
              : LibrarySpace.notes);
      _drawingsOnly = space == LibrarySpace.drawings;
      _sidebarTab = space == LibrarySpace.shared
          ? SidebarTab.shared
          : SidebarTab.mine;
      if (under != null) _phoneFolder = under.folder;
      _foldersHeadingShown =
          _drawingsOnly ||
          _sharedPage ||
          (heading || under != null) &&
              space == LibrarySpace.notes &&
              widget.folders?.tree.byId(_phoneFolder ?? '') != null;
    }
    try {
      return build();
    } finally {
      _foldersHeadingShown = heading;
      _pinnedOnly = pinned;
      _archiveMode = archive;
      _hiddenMode = hidden;
      _trashMode = trash;
      _drawingsOnly = drawings;
      _sidebarTab = tab;
      _phoneFolder = folder;
    }
  }

  /// Opens [id] from the note on a phone's page, on a page of its own in
  /// that note's place: a phone's notes sit one level over their list, so
  /// Back from it still goes to the list, never to the note it replaced.
  void _openFromPage(String id, {bool focusEditor = true}) =>
      _select(id, focusEditor: focusEditor);

  /// The editor for [id] on a phone's page: the one a day's turn drew it
  /// with, else a new one.
  GlobalKey<NoteEditorState> _phoneEditorFor(String? id) {
    final turned = _phoneTurnEditors[id];
    _phoneTurnEditors.clear();
    return turned ?? GlobalKey<NoteEditorState>();
  }

  /// A phone's list: its tab's own page, or with [root] false the page of
  /// the level opened from it (see [_phoneLevel]). On the tab's page, what
  /// it has open goes back first; on a level's, its picks.
  Widget _phoneList({bool root = false}) {
    final palette = context.palette;
    return ListenableBuilder(
      listenable: _picks,
      builder: (context, child) => PopScope(
        canPop: root ? !_phoneRootHolds : !_picks.on && _phoneTrail.isEmpty,
        onPopInvokedWithResult: (didPop, _) {
          if (didPop || BackEntry.anyOpen) return;
          if (root) {
            _phoneRootBack();
          } else if (!_picks.on) {
            _leaveNotebooksLevel();
          } else {
            _picks.clear();
          }
        },
        child: child!,
      ),
      child: ColoredBox(
        color: palette.isGlass ? Colors.transparent : palette.sidebarColor,
        child: ListenableBuilder(
          listenable: _toolbarSources,
          builder: (context, _) => root
              ? _asPhoneRoot(() => _phoneListBody(root: true))
              : _phoneListBody(root: false),
        ),
      ),
    );
  }

  /// A phone's list: on the tab's own page, with [root], each tab's page,
  /// turned between by the bar and by a sideways swipe; else the level
  /// opened from Notes, which goes back from a drag right, as its left edge
  /// does.
  Widget _phoneListBody({required bool root}) {
    final regular = _windowLayout == WindowLayout.regular;
    if (!root) {
      final level = SafeArea(
        bottom: false,
        child: PageTurn(
          onBack: () => unawaited(_phoneNavigator.currentState?.maybePop()),
          child: _phoneNotesTab(root: false),
        ),
      );
      return regular ? level : _phoneSpaces(page: (_, _) => level);
    }
    final tasks = _taskController;
    // Built as the tab's own page whenever it is built: the pages a swipe
    // brings in are built as they show, under a level opened since too.
    Widget pageOf(PhoneTab tab) => _asPhoneRoot(
      () => _asPhoneTab(
        tab,
        () => switch (tab) {
          PhoneTab.tasks when tasks != null => _phoneTasksPage(tasks),
          PhoneTab.calendar => _phoneCalendarPage(),
          _ => _phoneNotesTab(root: true),
        },
      ),
    );
    if (regular) {
      // The rail chooses the tab; Notes stays built under the others, out of
      // sight, so it comes back as it was left.
      final open = switch (_phoneTab) {
        PhoneTab.tasks when tasks != null => PhoneTab.tasks,
        PhoneTab.calendar => PhoneTab.calendar,
        _ => PhoneTab.notes,
      };
      return SafeArea(
        bottom: false,
        child: Stack(
          fit: StackFit.expand,
          children: [
            Visibility(
              visible: open == PhoneTab.notes,
              maintainState: true,
              child: pageOf(PhoneTab.notes),
            ),
            if (open != PhoneTab.notes) pageOf(open),
          ],
        ),
      );
    }
    return _phoneSpaces(
      page: (_, tab) => SafeArea(bottom: false, child: pageOf(tab)),
      canSwipe: (_) => _phoneSwipes,
      // A swipe right on Notes opens the sidebar: on an iPhone anywhere,
      // on Android from inside the system's back edge, as every turn does.
      pullBefore: _sidebar,
    );
  }

  /// Whether the ask bar's box is up, so a second tap doesn't open another.
  bool _askOpen = false;

  /// Words typed into the ask box and not sent, which it opens with again
  /// while it asks about the same note, period, or nothing in particular.
  ({String about, String words})? _askDraft;

  /// Whether an answer was put away before it was read: the ask bar carries
  /// a dot, and a tap on it brings the answer back.
  bool _kapyUnread = false;

  /// A tap on the ask bar: the answer waiting under its dot, or the box.
  void _tapAskBar() {
    final ai = _kapyAiOn ? _kapyAi : null;
    if (_kapyUnread && ai != null) {
      _kapyPanel.open(period: ai.current?.scope, callAside: true);
      _showKapySheet(ai, rest: false);
      return;
    }
    if (_kapyUnread) setState(() => _kapyUnread = false);
    unawaited(_openAskBox());
  }

  /// The ask bar's box over the tab on screen (KAP-1000): what the tab
  /// suggests, what typing finds, and asking. What it was closed with is
  /// carried out once it and the keyboard have gone, so the answer, Chats or
  /// the filters never open under it. [listen] opens it with the mic on.
  Future<void> _openAskBox({
    bool listen = false,
    Note? note,
    KapyAskPeriod? period,
    String words = '',
  }) async {
    if (_askOpen) return;
    _askOpen = true;
    _askOnBack = null;
    final about = note?.id ?? period?.label ?? '';
    // Words a found note's Back brings back are that search's, there once.
    final carried = words.isNotEmpty;
    final draft = _askDraft;
    if (!carried && draft != null && draft.about == about) {
      words = draft.words;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    final ai = _kapyAiOn ? _kapyAi : null;
    final person = note == null ? null : _meetingPerson(note.id);
    final page = switch (_phoneTab) {
      PhoneTab.tasks => KapyPage.tasks,
      PhoneTab.calendar => KapyPage.calendar,
      PhoneTab.notes => KapyPage.notes,
    };
    final KapyAskOutcome? outcome;
    try {
      outcome = await showKapyAskBox(
        context,
        mentionPlace: _kapyMentionPlace,
        kapyAi: ai,
        suggestions: ai == null || period != null || !kapyAnyoneAnswers(ai)
            ? const []
            : note != null && _meetingWritten(note)
            ? kapyMeetingSuggestions(person: person)
            : note != null
            ? kapyNoteSuggestions(person: person, post: _canMakePost(note))
            : kapyPageSuggestions(page, _pageFacts(ai)),
        taskFilter:
            note == null &&
            period == null &&
            _phoneTab == PhoneTab.tasks &&
            _taskController != null,
        dictation: _dictation,
        listen: listen,
        note: note == null ? null : (id: note.id, title: note.name),
        period: period,
        words: words,
        isOffline: MobileData().offlineNow,
        onManageAccounts: ai == null ? null : () => _manageKapyAccounts(ai),
        onUpgrade: _kapyUpgrade,
        onFilesToNote: _kapyFilesToNote,
        onOpenNote: _openKapySource,
        onWordsLeft: (left) => _askDraft = carried || left.trim().isEmpty
            ? null
            : (about: about, words: left),
        matches: _askMatches,
        talks: platformTalks && (ai?.talkOffered ?? false),
      );
    } finally {
      _askOpen = false;
    }
    if (!mounted || outcome == null) return;
    switch (outcome) {
      case KapyAskQuestion():
        _askFromBar(outcome);
      case KapyAskChats():
        _openKapyChats();
      case KapyAskTalk(:final noteId):
        final ai = _kapyAi;
        if (ai != null) unawaited(_startTalk(ai, noteId));
      case KapyAskTaskFilter():
        _tasksPage.currentState?.openFilters();
      case KapyAskPicked(:final CommandChoice choice, :final typed):
        // A note it found: Back from that note opens the box again with
        // what was typed, as Quick find did (KAP-488).
        if (choice is OpenNoteChoice &&
            _windowLayout == WindowLayout.phone &&
            !_phonePageShown) {
          _askOnBack = typed;
        }
        _doCommandChoice(choice);
      case KapyAskPicked():
        break;
    }
  }

  /// What typing in the box finds: Quick find's matches, listed nearest the
  /// box last, with Ask Kapy at the end.
  Widget _askMatches(
    BuildContext context,
    TextEditingController field,
    KapyAskMatches matches,
    ValueChanged<Object> pick,
  ) {
    final menu = CommandMenu(
      notes: widget.notes,
      shortcuts: widget.shortcuts,
      space: _space,
      destinations: [
        LibrarySpace.notes,
        if (_taskController != null) LibrarySpace.tasks,
        if (_calendars != null) LibrarySpace.calendar,
        LibrarySpace.drawings,
        if (widget.account?.sharing != null) LibrarySpace.shared,
      ],
      recentIds: widget.prefs.recentlyOpenedNoteIds,
      displayTime: widget.prefs.displayTime,
      taskLabel: _taskNoteLabel,
      tasks: _taskController?.read(),
      meetings: _foundMeetings(),
      folders: widget.folders?.tree,
      canMakeNotebook: _canMakeNotebook,
      showHidden: _hiddenReachable,
      hiddenUnlocked: _hiddenMode,
      askKapyAi: _kapyAiOn,
      settingsIndex: _settingsIndexHost,
      phone: true,
      field: field,
      onSetTaskDone: _taskController?.setDone,
      box: matches,
      onChosen: pick,
    );
    final tags = widget.tags;
    if (tags == null) return menu;
    return TagMarks(
      marksOf: (noteId) => [
        for (final tag in tags.tagsOf(noteId)) tagMarkOf(tag),
      ],
      child: menu,
    );
  }

  /// A question from the bar: a new chat, its answer rising over the page
  /// in Kapy AI's sheet. Asked while another is being answered, it waits in
  /// the sheet's field instead, with its files, by itself. Asked beside a note,
  /// the sheet rests over the note, as the note's own button had it. A
  /// suggestion about a note ([KapyAskQuestion.pick]) reads that note, as one
  /// picked with @ does.
  void _askFromBar(KapyAskQuestion question) {
    final ai = _kapyAi;
    if (ai == null || !ai.enabled) return;
    final noteId = question.period == null ? question.onScreen : null;
    final pick = question.period == null ? question.pick : null;
    final picked = pick == null ? null : _kapyNoteOf(pick);
    final mentions = [
      if (question.period == null) ...question.mentions,
      if (picked != null)
        KapyMention(kind: KapyMentionKind.note, id: pick!, label: picked.title),
    ];
    if (ai.answering) {
      _kapyPanel.setUnsentAside(chatId: ai.current?.id);
      _kapyPanel.attachments.restore(ai, question.attached);
      mentions.forEach(_kapyPanel.mention);
      _kapyPanel.open(
        noteId: noteId,
        period: question.period,
        draft: question.text,
      );
    } else {
      ai.newChat();
      unawaited(
        ai.ask(
          question.text,
          onScreen: noteId,
          period: question.period,
          mentions: mentions,
          attached: question.attached,
        ),
      );
      _kapyPanel.open(noteId: noteId, period: question.period, callAside: true);
    }
    _showKapySheet(ai, rest: noteId != null && noteId == _kapyNoteOnScreen);
  }

  /// Chats from the bar: Kapy AI's sheet on its chats.
  void _openKapyChats() {
    final ai = _kapyAi;
    if (ai == null || !ai.enabled) return;
    _kapyPanel.open(chats: true);
    _showKapySheet(ai, rest: false);
  }

  /// What the tab on screen holds, for what the bar suggests, read from what
  /// this phone already has: nothing is sent until a suggestion is tapped.
  KapyPageFacts _pageFacts(KapyAi ai) {
    final now = widget.notes.now();
    final today = dayShown(now, widget.prefs.displayTime);
    final weekday = firstWeekday(context);
    RecapPeriod period(DateTime day, RecapKind kind) =>
        RecapPeriod.containing(day, kind, firstWeekday: weekday);
    final yesterday = period(
      DateTime(today.year, today.month, today.day - 1),
      RecapKind.day,
    );
    final week = period(today, RecapKind.week);
    switch (_phoneTab) {
      case PhoneTab.notes:
        final written = [
          for (final note in _phoneHomeNotes)
            if (!note.isDrawing && _dayOfNote(note) == today) note,
        ]..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
        final last = written.firstOrNull;
        return KapyPageFacts(
          now: now,
          yesterday: (ai.readPeriod(yesterday)?.notes ?? 0) > 0
              ? yesterday
              : null,
          lastNoteToday: last == null ? null : (id: last.id, title: last.name),
          week: (ai.readPeriod(week)?.notes ?? 0) > 0 ? week : null,
        );
      case PhoneTab.tasks:
        final tasks = _taskController;
        final open = tasks == null ? const <TaskItem>[] : _todayTasks(tasks);
        final byNote = <String, int>{};
        for (final task in open) {
          byNote[task.note.id] = (byNote[task.note.id] ?? 0) + 1;
        }
        final busiest = byNote.entries.fold<MapEntry<String, int>?>(
          null,
          (most, entry) =>
              most == null || entry.value > most.value ? entry : most,
        );
        final busiestNote = busiest == null
            ? null
            : widget.notes.byId(busiest.key);
        return KapyPageFacts(
          now: now,
          openTasksToday: open.length,
          busiestNote: busiestNote == null
              ? null
              : (id: busiestNote.id, title: busiestNote.name),
          doneThisWeek: (ai.readPeriod(week)?.digest.counts.tasksDone ?? 0) > 0
              ? week
              : null,
        );
      case PhoneTab.calendar:
        final source = _calendars;
        final events = source == null
            ? const <CalendarEvent>[]
            : source.eventsBetween(
                today,
                DateTime(today.year, today.month, today.day + 2),
              );
        final next = events
            .where((event) => !event.allDay && event.end.isAfter(now))
            .firstOrNull;
        final person = next == null
            ? null
            : [?next.organizer, ...next.attendees]
                  .where((person) => !person.self)
                  .map((person) => person.name?.trim().split(' ').first)
                  .whereType<String>()
                  .where((name) => name.isNotEmpty)
                  .firstOrNull;
        final days = widget.days;
        final earlierId = next == null || days == null
            ? null
            : earlierNoteWithSamePeople(next, days, widget.notes.byId);
        final earlier = earlierId == null ? null : widget.notes.byId(earlierId);
        final tomorrow = DateTime(today.year, today.month, today.day + 1);
        final laterToday =
            events.any(
              (event) =>
                  !event.allDay &&
                  event.end.isAfter(now) &&
                  event.start.isBefore(tomorrow),
            ) ||
            _calendarAgenda()
                .timedTasksOn(today)
                .any(
                  (task) => switch (task.time) {
                    final time? => calendarTimeStart(time).isAfter(now),
                    null => false,
                  },
                );
        return KapyPageFacts(
          now: now,
          nextMeeting: next?.title,
          nextPerson: person,
          lastWithPerson: earlier == null
              ? null
              : (id: earlier.id, title: earlier.name),
          laterToday: laterToday,
        );
    }
  }

  /// + on Calendar (P03): something new at the next hour of the day shown,
  /// named and given its time in When.
  void _addOnCalendar() {
    final now = widget.notes.now();
    final day = _calendarMemory.day;
    final minute = sameDay(day, now)
        ? (now.hour + 1).clamp(0, 23) * 60
        : 9 * 60;
    unawaited(_calendarActions.when(context, WhenForNew(day, minute)));
  }

  /// Whether a sideways swipe on the phone's tab turns to the tab beside:
  /// on the tab's own page, and not while notes are picked. A task opens in
  /// a sheet over the bar, which takes the swipe itself.
  bool get _phoneSwipes => !_picks.on;

  /// The phone's bar over [page], with [canSwipe] where a swipe turns tabs.
  Widget _phoneSpaces({
    required Widget Function(BuildContext context, PhoneTab tab) page,
    bool Function(Offset position)? canSwipe,
    SidePull? pullBefore,
  }) => PhoneSpaces(
    tab: _phoneTab,
    pullBefore: pullBefore,
    onSelected: _selectPhoneTab,
    showTasks: _taskController != null,
    ask: KapyAskBar(
      asks: _kapyAiOn,
      unread: _kapyUnread && _kapyAiOn,
      onOpen: _tapAskBar,
      onDictate: _dictation == null
          ? null
          : () => unawaited(_openAskBox(listen: true)),
      onCall: _kapyAiOn && platformTalks && (_kapyAi?.talkOffered ?? false)
          ? () {
              final ai = _kapyAi;
              if (ai == null) return;
              unawaited(_startTalk(ai, _kapyNoteOnScreen));
            }
          : null,
    ),
    // On Tasks a tap on the + adds a task, on Calendar it adds something
    // at a time on the day shown, and a hold opens New as anywhere else.
    onTapPlus: switch (_phoneTab) {
      PhoneTab.tasks => _newTask,
      PhoneTab.calendar => _addOnCalendar,
      _ => null,
    },
    plusLabel: switch (_phoneTab) {
      PhoneTab.tasks => 'New task',
      PhoneTab.calendar => 'Add to Calendar',
      _ => 'New',
    },
    createActions: [
      const KapyMenuAction(
        value: 'note',
        label: 'New note',
        icon: KapyIcons.noteAddRounded,
      ),
      if (_taskController != null)
        const KapyMenuAction(
          value: 'task',
          label: 'New task',
          icon: KapyIcons.tasksOutlined,
        ),
      if (widget.recording != null)
        const KapyMenuAction(
          value: 'voice',
          label: 'New voice note',
          icon: KapyIcons.micRounded,
        ),
      if (AppPlatform.isMobile)
        const KapyMenuAction(
          value: 'camera',
          label: 'New photo or video',
          icon: KapyIcons.cameraOutlined,
        ),
      const KapyMenuAction(
        value: 'drawing',
        label: 'New drawing',
        icon: KapyIcons.penRounded,
      ),
      if (_plusMakesNotebook)
        const KapyMenuAction(
          value: 'notebook',
          label: 'New notebook',
          icon: KapyIcons.folderAddOutlined,
        ),
    ],
    onCreateAction: _createFromPhone,
    page: page,
    canSwipe: canSwipe,
  );

  /// Notes' tab, on its Notes or its Folders heading, which its header's
  /// titles turn between; with [root] false, the level opened from it.
  Widget _phoneNotesTab({required bool root}) {
    // A phone's tab shows the place the sidebar picked: All notes, or
    // Drawings, Shared or a notebook in its place (see [_asPhoneRoot]), with
    // All notes kept built under it, so it comes back as it was left.
    final regular = _windowLayout == WindowLayout.regular;
    final folders = _foldersHeading;
    final notesPage = !folders || (root && !regular)
        ? _asHeading(
            folders: false,
            () => _asAllNotes(
              () => KeyedSubtree(
                key: const ValueKey('phone-notes-turn'),
                child: _phoneNotes(root: root),
              ),
            ),
          )
        : null;
    final foldersPage = folders
        ? _asHeading(
            folders: true,
            () => KeyedSubtree(
              key: const ValueKey('phone-folders-turn'),
              child: !_drawingsOnly && !_sharedPage && widget.folders == null
                  // A build without folders still has Drawings to open.
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        PhoneListTitle(
                          title: 'Notebooks',
                          trailing: _phoneAccount(),
                          handwritten: true,
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
                          child: _folderTiles(),
                        ),
                      ],
                    )
                  : _phoneNotes(root: root),
            ),
          )
        : null;
    if (!root) return (foldersPage ?? notesPage)!;
    return Stack(
      fit: StackFit.expand,
      children: [
        if (notesPage != null)
          Visibility(
            key: const ValueKey('phone-notes-heading'),
            visible: !folders,
            maintainState: true,
            child: notesPage,
          ),
        ?foldersPage,
      ],
    );
  }

  /// Calendar's tab on a phone. All of it takes a press, so a swipe across
  /// its header's gaps turns to the tab beside; the week strip keeps its
  /// own swipe.
  Widget _phoneCalendarPage() => ColoredBox(
    key: const ValueKey('phone-calendar-turn'),
    color: Colors.transparent,
    child: PhoneCalendar(
      memory: _calendarMemory,
      source: _calendars,
      agenda: _calendarAgenda(),
      actions: _calendarActions,
      now: widget.notes.now,
      account: _phoneAccount(),
      onMenu: _sidebarMenu,
      menuDot: _invitationsWaiting > 0,
    ),
  );

  /// Tasks' tab on a phone, under its header. A task opens in its sheet
  /// over the bar. All of it takes a press, so a swipe anywhere on it, the
  /// header's gaps included, turns to the tab beside.
  Widget _phoneTasksPage(TasksController tasks) => ColoredBox(
    key: const ValueKey('phone-tasks-turn'),
    color: Colors.transparent,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _phoneHomeHeader(),
        Expanded(
          child: TasksScreen(
            onShowInCalendar: _calendars == null ? null : _openCalendarAt,
            key: _tasksPage,
            phone: true,
            prefs: widget.prefs,
            scrollController: _tasksScroll,
            controller: tasks,
            filter: _taskFilter,
            onFilter: (filter) => setState(() => _taskFilter = filter),
            addFocus: _taskAddFocus,
            words: _taskWords,
            labelOf: _taskNoteLabel,
            onOpenNote: _openTaskNote,
            onOpenTask: (item) {
              widget.prefs.rememberCaret(item.note.id, item.line.end);
              _openTaskNote(item.note.id);
            },
            onNoteMenu: _showTaskNoteMenu,
            onOpenDone: _openTasksDone,
            images: widget.notes.blobs,
            displayTime: widget.prefs.displayTime,
          ),
        ),
      ],
    ),
  );

  /// Draws [build] as Notes' tab on its Notes heading, or with [folders]
  /// Folders, on screen: the Notes list kept under Folders.
  T _asHeading<T>(T Function() build, {required bool folders}) {
    final heading = _foldersHeadingShown;
    _foldersHeadingShown = folders;
    try {
      return build();
    } finally {
      _foldersHeadingShown = heading;
    }
  }

  /// Draws [build] as a phone's All notes, whatever place the sidebar
  /// picked: no Drawings, Shared or notebook.
  T _asAllNotes<T>(T Function() build) {
    final drawings = _drawingsOnly;
    final tab = _sidebarTab;
    final folder = _phoneFolder;
    _drawingsOnly = false;
    _sidebarTab = SidebarTab.mine;
    _phoneFolder = null;
    try {
      return build();
    } finally {
      _drawingsOnly = drawings;
      _sidebarTab = tab;
      _phoneFolder = folder;
    }
  }

  /// Draws [build] as the phone shows [tab] once it is open: the tab a
  /// swipe brings in beside the open one, and Notes kept under the others.
  T _asPhoneTab<T>(PhoneTab tab, T Function() build) {
    final open = _phoneTab;
    final tasks = _tasksMode;
    _phoneTab = tab;
    _tasksMode = tab == PhoneTab.tasks;
    try {
      return build();
    } finally {
      _phoneTab = open;
      _tasksMode = tasks;
    }
  }

  /// New, from the phone's +.
  void _createFromPhone(String choice) {
    switch (choice) {
      case 'note':
        _createNote();
      case 'task':
        _newTask();
      case 'voice':
        if (!_createNote()) return;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) unawaited(_startVoiceRecording());
        });
      case 'camera':
        if (!_createNote()) return;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) unawaited(_takePhotoOrVideo());
        });
      case 'drawing':
        _createNote(drawing: true);
      case 'notebook':
        _newNotebookFromPlus();
    }
  }

  /// Whether the phone's + offers New notebook: on Notes' tab, at the top,
  /// and in a notebook, inside it, while one more level can go there. Not
  /// on Tasks, Calendar, Drawings or Shared, nor in Archive, Hidden Notes
  /// or Recently deleted, whose notes no notebook holds.
  bool get _plusMakesNotebook =>
      widget.folders != null &&
      _phoneTab == PhoneTab.notes &&
      !_tasksMode &&
      !_drawingsOnly &&
      !_sharedPage &&
      !_specialMode &&
      (_phoneFolderShown?.depth ?? 0) < folderDepthMax;

  /// New notebook from the +: in a notebook, one inside it, named in place
  /// at the top of its page as its ··· has it; on Notes, one at the top,
  /// named in the sidebar as its own New notebook has it.
  void _newNotebookFromPlus() {
    if (_phoneFolderShown case final folder?) {
      return _nameOnPage(folder, SidebarNaming.create(parentId: folder.id));
    }
    _nameInSidebar(const SidebarNaming.create(parentId: null));
  }

  /// Shared on a phone: a page of Folders, reached from its tile, which its
  /// arrow goes back to.
  bool get _sharedPage => !_specialMode && _space == LibrarySpace.shared;

  /// Whether the page shows one note on its own, with no tabs: in Archive,
  /// Hidden Notes and Recently deleted, and in Drawings, whose drawings never
  /// join a day's tabs. The day's row waits as it was.
  bool get _ownPage => _specialMode || _drawingsOnly;

  /// Home on a phone: Notes' Notes heading or Tasks, rather than Folders,
  /// Drawings, Shared, Archive or Hidden.
  bool get _phoneHome =>
      (_phoneTab == PhoneTab.notes && !_foldersHeading ||
          _phoneTab == PhoneTab.tasks) &&
      !_specialMode &&
      (_space == LibrarySpace.notes || _space == LibrarySpace.tasks);

  /// A phone's Folders: the tree, or with [_phoneFolder] one folder's notes.
  /// Drawings and Shared, reached from it, are their own lists.
  bool get _phoneFolders =>
      _onFolders && !_drawingsOnly && !_sharedPage && widget.folders != null;

  /// The folder whose notes a phone's Folders shows, while it still exists.
  Folder? get _phoneFolderShown => _phoneFolders && _phoneFolder != null
      ? widget.folders!.tree.byId(_phoneFolder!)
      : null;

  /// [notes] as a list by day shows them, and so as the count over it
  /// counts them: a note for a later day stays off until its day, though on
  /// a phone a pinned one stays with Pinned. Archived and Hidden Notes list
  /// them all.
  List<Note> _listedByDay(List<Note> notes) {
    if (_specialMode || widget.days == null) return notes;
    final today = dayShown(widget.notes.now(), widget.prefs.displayTime);
    return [
      for (final note in notes)
        if (_apart(note) || !waitsForLaterDay(_ownDayOf(note), today)) note,
    ];
  }

  /// The notes a phone lists under Home's header, which counts them.
  List<Note> get _phoneHomeNotes => _space == LibrarySpace.notes
      ? _listedByDay(_visibleNotes)
      : _visibleNotes;

  /// The header of Notes' tab and of Tasks', with ☰ on a phone.
  Widget _phoneHomeHeader() => PhoneHomeHeader(
    single: _windowLayout == WindowLayout.regular,
    heading: _tasksMode ? PhoneHeading.tasks : PhoneHeading.notes,
    notesCount: _phoneHomeNotes.length,
    tasksCount: switch (_taskController) {
      final tasks? => _todayTasks(tasks).length,
      null => 0,
    },
    onMenu: _sidebarMenu,
    menuDot: _invitationsWaiting > 0,
    streak: widget.notes.streak,
    user: widget.account?.user,
    billing: widget.account?.billing,
    signedOut: _signedOutWords,
    onSettings: _showSettings,
  );

  /// S, which opens Settings, where a phone's title row ends. The regular
  /// layout has it on the rail instead.
  Widget? _phoneAccount() => _windowLayout == WindowLayout.regular
      ? null
      : AccountAvatar(
          key: const ValueKey('phone-account'),
          label: 'Settings',
          target: PhoneTitleBar.avatarTarget,
          user: widget.account?.user,
          billing: widget.account?.billing,
          signedOut: _signedOutWords,
          onPressed: _showSettings,
        );

  /// Nobody is signed in to this build's accounts, which S shows.
  bool get _signedOut => widget.account?.state == AccountState.signedOut;

  /// This device was signed in before: signed out by the person or by the
  /// server, its notes are in the account too.
  bool get _wasSignedIn =>
      widget.prefs.wasSignedIn || widget.account?.signedOutReason != null;

  /// What S says while nobody is signed in, or null while someone is.
  String? get _signedOutWords => !_signedOut
      ? null
      : _wasSignedIn
      ? AccountAvatar.signedOutAgainLabel
      : AccountAvatar.signedOutLabel;

  /// The phone's list for Notes, Drawings, Shared and Folders: the list
  /// beside the rail, drawn for a phone under Home's header or the page's
  /// large title. Folders shows the tree under its Drawings and Shared tiles
  /// (M02), and a folder from it its notes.
  Widget _phoneNotes({required bool root}) {
    final folders = _phoneFolders;
    final folder = _phoneFolderShown;
    final regular = _windowLayout == WindowLayout.regular;
    final tree = folders && (folder == null || regular);
    final inFolder = folder == null
        ? null
        : _filtered(
            widget.folders!.tree.notesIn(_folderNotes, folder.id, deep: true),
          );
    final notes = tree ? _folderNotes : inFolder ?? _phoneHomeNotes;
    final page = (folder != null && !tree) || _drawingsOnly || _sharedPage;
    final pinnedPage = !folders && _showingPinnedOnly;
    final bar = _windowLayout == WindowLayout.phone;
    final filterable = !tree || folder != null;
    return Sidebar(
      key: _sharedPage
          ? const ValueKey('shared-page')
          : pinnedPage
          ? const ValueKey('pinned-page')
          : tree
          ? const ValueKey('phone-folders')
          : folder != null
          ? ValueKey('phone-folder-${folder.id}')
          : null,
      phone: true,
      ownDay: widget.days == null ? null : _ownDayOf,
      timeline: _timeline(
        home:
            _phoneHome &&
            !page &&
            !tree &&
            !pinnedPage &&
            _sidebarTab == SidebarTab.mine,
      ),
      // The Pinned page from View all is titled in the hand, as Refine D sets
      // a list's title, and its arrow goes back to Home.
      windowBar: pinnedPage
          ? PhoneListTitle(
              handwritten: true,
              title: 'Pinned',
              count: notes.length,
              onBack: () => setState(() => _pinnedOnly = false),
              trailing: _phoneAccount(),
            )
          : _phoneHome
          ? _phoneHomeHeader()
          : tree
          ? PhoneListTitle(
              title: 'Notebooks',
              trailing: _phoneAccount(),
              handwritten: true,
            )
          : PhoneListTitle(
              title: folder?.name ?? _listTitle,
              // Shared and Drawings take Notes' place on a phone, so they
              // are titled in the hand as the tabs' own pages are.
              handwritten: !regular && (_drawingsOnly || _sharedPage),
              count: folder != null
                  ? _listedByDay(notes).length
                  : _matchingCount(phone: true),
              onBack: page && (regular || !root) ? _leaveNotebooksLevel : null,
              onMore: folder != null && page && !regular
                  ? (from) =>
                        unawaited(_notebookMenu(folder, from, hold: false))
                  : null,
              onRenamed:
                  folder != null && page && _pageNaming?.folderId == folder.id
                  ? _namedOnPage
                  : null,
              trailing: page ? _phoneAccount() : null,
              // ☰ where the page took Notes' place, from the sidebar, and ←
              // only one level in, back to where it was opened from.
              onMenu: page && root ? _sidebarMenu : null,
              menuDot: _invitationsWaiting > 0 && !_sharedPage,
            ),
      notes: notes,
      pinnedNoteIds: widget.notes.pinnedNoteIds,
      lockedNoteIds: _noteLimit?.lockedIds ?? const {},
      selectedId: _phonePageOpen || _windowLayout == WindowLayout.regular
          ? _selectedId
          : null,
      query: _archiveQuery,
      displayTime: widget.prefs.displayTime,
      onSearch: bar
          ? () => unawaited(_openAskBox())
          : () => unawaited(_openCommandMenu(field: true)),
      onClearQuery: () => setState(() => _archiveQuery = ''),
      onSelect: _select,
      onArchive: _archiveNote,
      onRestore: _restoreNote,
      onPutBack: _putBackNote,
      onHide: (id) => unawaited(_hideNote(id)),
      onUnhide: _unhideNote,
      onTogglePin: _specialMode ? null : _togglePinnedNote,
      archiveMode: _archiveMode,
      hiddenMode: _hiddenMode,
      trashMode: _trashMode,
      onDelete: _deleteNote,
      asksBeforeDeleting: _asksToDelete,
      onDeleteAll: !_trashMode
          ? () => unawaited(_deleteAllArchived())
          : _emptiable.isEmpty
          ? null
          : () => unawaited(_emptyTrash()),
      picks: _picks,
      onPicked: _actOnPicked,
      onShare: _shareNote,
      onSaveAsFile: _saveAsFileById,
      sharing: widget.account?.sharing,
      pages: widget.account?.pages,
      onOpenPerson: widget.account?.sharing == null ? null : _openPerson,
      onStartSharing: widget.account?.sharing == null ? null : _startSharing,
      collaborators: widget.account?.sync?.collaboratorsByNote ?? const {},
      tab: _sidebarTab,
      onTabChanged: _setSidebarTab,
      searchPlaceholder: tree
          ? 'Search notebooks'
          : pinnedPage
          ? 'Search pinned notes'
          : _kapyAiOn || _space == LibrarySpace.drawings
          ? _searchPlaceholder
          : _sharedPage
          ? 'Search shared notes'
          : _taskController == null
          ? 'Search notes'
          : 'Search notes and tasks',
      drawings: _space == LibrarySpace.drawings,
      onNewDrawing: () => _createNote(drawing: true),
      engine: widget.engines.engine,
      now: widget.notes.now,
      controls: filterable ? _notesControls(_space, phone: true) : null,
      searchField: !bar,
      filterChip: filterable ? _notesFilterChip(_space, page: true) : null,
      waitingLine: _phoneHome && !page && !tree && !pinnedPage
          ? _waitingLine()
          : null,
      filtersActive: filtersNarrowed(
        show: _show,
        media: _space == LibrarySpace.drawings ? null : _mediaFilter,
        tags: _tagFilter,
      ),
      pinnedOnly: pinnedPage,
      // Only Home's Pinned has View all, which opens the whole list, as its
      // card did, with nothing narrowing it.
      onPinnedOnlyChanged: _phoneHome
          ? (value) {
              if (value) _clearFilter();
              setState(() => _pinnedOnly = value);
            }
          : null,
      pinnedNotebooks: _phoneHome && !regular && widget.folders != null
          ? _notebookCards(widget.folders!.tree.pinned, key: 'pinned')
          : const [],
      notebookCards: folder != null && page && !regular
          ? [
              ..._notebookCards(
                widget.folders!.tree.childrenOf(folder.id),
                key: 'page',
              ),
              if (_pageNaming case SidebarNaming(
                creating: true,
                :final parentId,
              ) when parentId == folder.id)
                NotebookNamingCard(
                  look: _pageLook ?? const NotebookLook('slate'),
                  onDone: _namedOnPage,
                ),
            ]
          : const [],
      liftsNotes: !regular && widget.folders != null,
      folders: tree
          ? (
              store: widget.folders!,
              shown: true,
              open: widget.prefs.openFolders,
              onOpen: widget.prefs.setFolderOpen,
              inFront: regular ? folder?.id : null,
              onTab: (folderId, {required behind}) =>
                  setState(() => _phoneFolder = folderId),
              newFolder: _newFolder,
            )
          : null,
      fileTo: tree ? null : widget.folders,
      onAddNotes: folder == null || tree
          ? null
          : () => unawaited(_openAddNotes(folder)),
      phoneTiles: tree
          ? Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
              child: _folderTiles(),
            )
          : null,
      notice: _phoneHome && !page && !tree && !pinnedPage
          ? _listNotice(updates: widget.storeUpdates)
          : null,
      folderBelow: tree && regular
          ? (
              folder: folder,
              notes: inFolder == null ? const [] : _listedByDay(inFolder),
            )
          : null,
    );
  }

  /// Add notes on a phone's folder page: a sheet of the notes in no folder,
  /// kept current while it is up, whose ticked notes go into [folder]
  /// together, with an Undo.
  Future<void> _openAddNotes(Folder folder) {
    final folders = widget.folders!;
    return showAddNotesSheet(
      context,
      folder: folder,
      changes: Listenable.merge([widget.notes, folders]),
      notes: () => folders.tree.notesIn(_folderNotes, null),
      dateOf: _changedOn,
      onAdd: (noteIds) =>
          fileNotes(context, folders, noteIds, folder.id, adding: true),
    );
  }

  /// The regular layout's tiles over its tree: Drawings and Shared, each
  /// naming its newest note and that note's day.
  Widget _folderTiles() {
    final displayTime = widget.prefs.displayTime;
    final today = dayShown(widget.notes.now(), displayTime);
    String? newest(List<Note> notes) => switch (notes.firstOrNull) {
      final note? =>
        '${note.name} · '
            '${SidebarTimestamp.briefDay(noteDay(note, displayTime), today: today)}',
      null => null,
    };
    final drawings = [
      for (final note in widget.notes.search(''))
        if (note.isDrawing) note,
    ];
    final shared = widget.account?.sharing == null
        ? null
        : [
            for (final note in widget.notes.search(''))
              if (note.isShared) note,
          ];
    return PhoneFolderTiles(
      drawings: drawings,
      newest: newest(drawings),
      onOpenDrawings: () => _showSpace(LibrarySpace.drawings),
      shared: shared,
      latest: shared == null ? null : newest(shared),
      invitations: _invitationsWaiting,
      onOpenShared: () => _showSpace(LibrarySpace.shared),
    );
  }

  /// Invitations waiting under Shared, which its tile counts beside the rail
  /// and a phone's ☰ and the sidebar's Shared mark.
  int get _invitationsWaiting => widget.account?.sharing?.invites.length ?? 0;

  /// A note's page on a phone: back, then the note's own actions, over the
  /// editor that [editor] keys.
  Widget _phonePage(Note? note, GlobalKey<NoteEditorState> editor) {
    // A stroke from a drawing's left edge draws, so its page lets go of the
    // back swipe; Back and the page's Home still leave.
    final drawing =
        note != null && _opensAsDrawing(note) && _canWriteNote(note);
    return PopScope(
      canPop: !drawing,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop || BackEntry.anyOpen || !drawing) return;
        _phoneNavigator.currentState?.pop();
      },
      child: _phonePageBody(note, editor),
    );
  }

  /// A phone note's page, which a sideways drag turns to the tab before or
  /// after it, following the finger, in the row's order. With no [note], the
  /// day's own page under the day's header.
  Widget _phonePageBody(Note? note, GlobalKey<NoteEditorState> editor) {
    if (note == null) {
      return Scaffold(
        backgroundColor: context.palette.sidebarColor,
        body: ListenableBuilder(
          listenable: _toolbarSources,
          builder: (context, _) {
            final head = _phoneNoteHeader(null);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SafeArea(bottom: false, child: head.header),
                Expanded(
                  child: _phoneNoteArea(
                    null,
                    null,
                    cramped: false,
                    end: head.end,
                  ),
                ),
              ],
            );
          },
        ),
      );
    }
    final tabs = _phoneTabs.notes;
    final at = tabs.indexWhere((tab) => tab.id == note.id);
    final before = at > 0 ? tabs[at - 1] : null;
    final after = at >= 0 && at + 1 < tabs.length ? tabs[at + 1] : null;
    return Builder(
      builder: (outer) => Scaffold(
        backgroundColor: context.palette.sidebarColor,
        body: _withNotePill(
          note,
          outer,
          ListenableBuilder(
            listenable: _toolbarSources,
            builder: (context, _) {
              // A phone on its side with the keyboard up has no room to spare:
              // the bar steps aside and the lines take its room and the
              // padding's; Back is still the phone's gesture.
              final cramped = isCrampedPage(
                MediaQuery.sizeOf(context),
                MediaQuery.viewInsetsOf(context).bottom,
              );
              final head = cramped ? null : _phoneNoteHeader(note);
              // The header turns with the note to the tab beside it, and shows
              // that note's once the turn is let go.
              return PageTurn(
                before: before == null
                    ? null
                    : (_) => _phoneTabAhead(before, cramped: cramped),
                after: after == null
                    ? null
                    : (_) => _phoneTabAhead(after, cramped: cramped),
                onTurn: (later) =>
                    _select((later ? after : before)!.id, focusEditor: false),
                onlyFromTop: true,
                top: head == null
                    ? null
                    : (_, turning) => SafeArea(
                        bottom: false,
                        child: switch (turning) {
                          null => head.header,
                          true => _phoneNoteHeader(after!).header,
                          false => _phoneNoteHeader(before!).header,
                        },
                      ),
                child: KeyedSubtree(
                  key: ObjectKey(editor),
                  child: _phoneNoteArea(
                    note,
                    editor,
                    cramped: cramped,
                    end: head?.end,
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  /// The room under a note's last line for the pill over its foot.
  static const double _notePillRoom = 72;

  /// Whether a phone's note asks Kapy from its own pill and format bar
  /// (KAP-1000, B4): while Kapy AI is on and may read the note.
  bool _asksAboutNote(Note note) =>
      _windowLayout == WindowLayout.phone &&
      _kapyAiOn &&
      _kapyNoteOf(note.id) != null;

  /// Whether the pill over a note's foot is out: it slides away as the note
  /// scrolls down and back as it scrolls up.
  final _notePillOut = ValueNotifier(true);

  /// [page] with Ask about this note over its foot, while the keyboard is
  /// down, [outer] being where the page's keyboard is read.
  Widget _withNotePill(Note note, BuildContext outer, Widget page) {
    final typing = MediaQuery.viewInsetsOf(outer).bottom > 0;
    // Call Kapy, while offered, is the page's one action until the first
    // words: over the keyboard's format bar while typing, else where the
    // pill sits, which waits until it has gone.
    page = _withDayCall(
      note,
      page,
      bottom: typing
          ? PhoneFormatBar.height + 12
          : MediaQuery.paddingOf(outer).bottom + 12,
    );
    if (!_asksAboutNote(note)) return page;
    return NotificationListener<UserScrollNotification>(
      onNotification: (notification) {
        if (notification.metrics.axis == Axis.vertical) {
          switch (notification.direction) {
            case ScrollDirection.reverse:
              _notePillOut.value = false;
            case ScrollDirection.forward:
              _notePillOut.value = true;
            case ScrollDirection.idle:
              break;
          }
        }
        return false;
      },
      child: Stack(
        fit: StackFit.expand,
        children: [
          page,
          if (!typing && !_offersDayCall(note))
            Positioned(
              left: 0,
              right: 0,
              bottom: MediaQuery.paddingOf(outer).bottom + 12,
              child: ValueListenableBuilder(
                valueListenable: _notePillOut,
                builder: (context, out, pill) => AnimatedSlide(
                  offset: Offset(0, out ? 0 : 2),
                  duration: MediaQuery.disableAnimationsOf(context)
                      ? Duration.zero
                      : const Duration(milliseconds: 250),
                  curve: Curves.easeOutCubic,
                  child: AnimatedOpacity(
                    opacity: out ? 1 : 0,
                    duration: const Duration(milliseconds: 150),
                    child: IgnorePointer(ignoring: !out, child: pill),
                  ),
                ),
                child: Center(
                  child: KapyNotePill(
                    onAsk: () => unawaited(_openAskBox(note: note)),
                    onListen: _dictation == null
                        ? null
                        : () =>
                              unawaited(_openAskBox(note: note, listen: true)),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// [note]'s page as a turn to its tab shows it while it slides in under
  /// the header, on the editor that note then keeps.
  Widget _phoneTabAhead(Note note, {required bool cramped}) {
    final editor = _phoneTurnEditors[note.id] ??= GlobalKey();
    return KeyedSubtree(
      key: ObjectKey(editor),
      child: _phoneNoteArea(
        note,
        editor,
        cramped: cramped,
        ahead: true,
        end: cramped ? null : _phoneNoteHeader(note).end,
      ),
    );
  }

  /// The editors a turn's page coming in was drawn with, by note, which the
  /// note keeps once the turn makes it the one open; see [_phoneEditorFor].
  final Map<String, GlobalKey<NoteEditorState>> _phoneTurnEditors = {};

  /// A phone note's page under its header: the header's [end], with the
  /// day's tabs, then the note, or with none the day's own page.
  Widget _phoneNoteArea(
    Note? note,
    GlobalKey<NoteEditorState>? editor, {
    required bool cramped,
    bool ahead = false,
    Widget? end,
  }) => ColoredBox(
    color: context.palette.sidebarColor,
    child: SafeArea(
      top: false,
      // The footer insets its own controls past the home indicator, as the
      // page bar does past the status bar.
      bottom: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ?end,
          Expanded(
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: _regularSideways(context) ? 12 : 0,
              ),
              child: note == null || editor == null
                  ? _emptyPage()
                  : _phoneEditor(note, editor, cramped: cramped, ahead: ahead),
            ),
          ),
        ],
      ),
    ),
  );

  /// Whether the note's header shows its day and week: in My notes, and in
  /// the regular layout under Tasks too, where the note pane keeps one shape
  /// whichever place the list column shows (p-E-0).
  bool get _noteDays =>
      !_specialMode &&
      (_space == LibrarySpace.notes ||
          _space == LibrarySpace.tasks &&
              _windowLayout == WindowLayout.regular);

  /// A phone note's header: Home, its day, Kapy AI and More, then its week
  /// and its day's tasks; and its end, which the page draws under it so it
  /// turns with the note: the open tabs (A1), then the hairline. The week is
  /// only for My notes, as on a Mac.
  ({Widget header, Widget end}) _phoneNoteHeader(Note? note) {
    final displayTime = widget.prefs.displayTime;
    final today = dayShown(widget.notes.now(), displayTime);
    final day = _shownDate;
    final hasDays = _noteDays;
    final counted = hasDays ? _listedOnDays : const <Note>[];
    final tasks = hasDays ? _phoneTasksOn(day, today) : 0;
    final tabs = _ownPage ? null : _phoneTabs;
    final end = PhoneNoteHeaderEnd(
      weekOpen: hasDays && widget.prefs.phoneWeekShown,
      tasksLine: tasks == 0
          ? null
          : PhoneNoteHeader.tasksLine(tasks, day, today),
      onTasks: tasks == 0 ? null : () => unawaited(_openPhoneTasks()),
      tabs: tabs == null || tabs.notes.isEmpty
          ? null
          : PhoneTabRow(
              notes: tabs.notes,
              pinned: tabs.pinned,
              listedUnder: {
                for (final (index, note) in tabs.notes.indexed)
                  note.id: ?_listedUnder(note, pinned: index < tabs.pinned),
              },
              open: note?.id,
              onOpen: (id) => _select(id, focusEditor: false, toRead: true),
              onClose: _closeNoteTab,
              onNew: _newNoteInNewTab,
              onList: () =>
                  unawaited(_openNotesSheet('Open tabs', tabs.notes, note?.id)),
              onPin: (id, {required pin}) {
                final index = _workspace.tabOf(id);
                if (index >= 0) {
                  _pinTab('${_workspace.tabs[index].id}', pin: pin);
                }
              },
              onMove: _movePhoneTab,
              onMenu: (context, note, at, own, ownKey) =>
                  _showNoteMenu(context, note, at, after: own, ownKey: ownKey),
            ),
    );
    final regular = _windowLayout == WindowLayout.regular;
    final header = PhoneNoteHeader(
      onBack: () => unawaited(_phoneNavigator.currentState?.maybePop()),
      onList: regular ? () => _setListShown(!_listShown) : null,
      listShown: _listShown,
      onPickDay: hasDays ? () => unawaited(_pickDayFromChip(day, today)) : null,
      day: hasDays ? day : null,
      today: today,
      weekOpen: widget.prefs.phoneWeekShown,
      week: hasDays
          ? DayStrip(
              regular: regular,
              today: today,
              picked: day,
              onPick: (day, _) => _pickPhoneDay(day),
              notes: counted,
              displayTime: displayTime,
              firstWeekday: firstWeekday(context),
              ownDay: widget.days == null ? null : _ownDayOf,
            )
          : null,
      members: _selectedMembers,
      present: _selectedPresence,
      currentUserId: widget.account?.sharing?.userId ?? '',
      onMembers: _shareSelected,
      // A phone asks about the note from the pill at its foot and the
      // format bar instead (KAP-1000).
      assistant: _windowLayout == WindowLayout.phone
          ? null
          : _kapyAiButton(
              extent: AppControlMetrics.iconButtonExtent,
              gap: 2,
              showsOpen: false,
            ),
      menu: note == null ? (heading: null, groups: const []) : _phoneMenu(note),
      onMenu: (action, at) {
        if (note != null) _runPageAction(action, note, at);
      },
    );
    return (header: header, end: end);
  }

  /// The day chip: the calendar, on [day] as the note's week has it, whose
  /// pick goes where a day picked in the week goes.
  Future<void> _pickDayFromChip(DateTime day, DateTime today) async {
    final picked = await showDayPicker(
      context,
      today: today,
      filled: day,
      firstWeekday: firstWeekday(context),
      sheet: true,
      title: 'Go to a day',
      counts: _noteCountsOn,
    );
    if (picked == null || !mounted) return;
    _pickPhoneDay(picked);
  }

  /// The open notes in their tabs' order, and how many from the front are
  /// pinned: what a phone's tab row shows.
  ({List<Note> notes, int pinned}) get _phoneTabs {
    final notes = <Note>[];
    var pinned = 0;
    for (final tab in _workspace.tabs) {
      if (tab.folderId != null) continue;
      final note = widget.notes.byId(tab.noteId);
      if (note == null) continue;
      notes.add(note);
      if (tab.pinned) pinned++;
    }
    return (notes: notes, pinned: pinned);
  }

  /// The × on a phone's open tab, and its Close tab. Closing the last tab
  /// goes back to the list.
  void _closeNoteTab(String noteId) {
    final index = _workspace.tabOf(noteId);
    if (index >= 0) _closeTab('${_workspace.tabs[index].id}');
  }

  /// A phone's tab let go of [to] places along its row.
  void _movePhoneTab(String noteId, int to) {
    final places = [
      for (final (index, tab) in _workspace.tabs.indexed)
        if (tab.folderId == null && widget.notes.byId(tab.noteId) != null)
          index,
    ];
    if (places.isEmpty) return;
    final from = _workspace.tabOf(noteId);
    if (_workspace.moveTab(from, places[to.clamp(0, places.length - 1)])) {
      setState(() {});
    }
  }

  /// A day tapped in a phone note's week: its tabs come on the page
  /// ([_showRowOf]), or with none in front, its own page with New note. The
  /// date already shown, with its tabs up, opens Calendar at that day.
  void _pickPhoneDay(DateTime day) {
    if (day == _shownDate && _dayHasTabs) return _openCalendarAt(day);
    setState(() => _phoneDayPage = true);
    _changeTabs(
      _workspace.openNoteIds,
      () => _showRowOf(day, picked: true),
      focus: false,
    );
  }

  /// The notes on [day], earliest started first, a note started on the day and
  /// still blank among them: what the day's tabs open with on its first visit.
  List<Note> _notesOn(DateTime day) =>
      [
        for (final note in _filtered(widget.notes.search(''), anyTime: true))
          if (_dayOfNote(note) == day) note,
      ]..sort((a, b) {
        final started = a.createdAt.compareTo(b.createdAt);
        return started != 0 ? started : a.id.compareTo(b.id);
      });

  /// Whether the list keeps pinned notes apart from their days: a phone's,
  /// either way up, under its Pinned cards or tiles, and Drawings under its
  /// Pinned. A desktop's notes list, and a tablet's, has each in its day as
  /// well as in its tile.
  bool get _pinnedApart => _onPhone || _drawingsOnly;

  /// Whether [note] is pinned and so, on a phone, under Pinned rather than
  /// its day.
  bool _apart(Note note) =>
      _pinnedApart && widget.notes.pinnedNoteIds.contains(note.id);

  /// The notes the list shows under their days, which the week's dots count
  /// and a day's pick opens: on a phone a pinned note sits under Pinned
  /// instead.
  List<Note> get _listedOnDays => [
    for (final note in _filtered(widget.notes.search(''), anyTime: true))
      if (!_apart(note)) note,
  ];

  /// How many notes the list shows under each of [days], as the week counts
  /// them.
  Map<DateTime, int> _noteCountsOn(Iterable<DateTime> days) {
    final counts = {for (final day in days) day: 0};
    for (final note in _filtered(widget.notes.search(''), anyTime: true)) {
      final day = _dayOfNote(note);
      if (!counts.containsKey(day) || _apart(note)) continue;
      counts[day] = counts[day]! + 1;
    }
    return counts;
  }

  /// The notes the list shows under [day], earliest started first.
  List<Note> _listedOn(DateTime day) => [
    for (final note in _notesOn(day))
      if (!_apart(note)) note,
  ];

  /// Where the list shows [note] when that isn't under the day on screen,
  /// as its tab names it beside its title: on a phone "Pinned" for a pinned
  /// note, which the list keeps under Pinned, or the day it sits on ("Fri
  /// 4"). Null for one of the day's own notes, and for a tab pinned to every
  /// day.
  String? _listedUnder(Note note, {required bool pinned}) {
    if (pinned || !_noteDays) return null;
    if (_apart(note)) return NoteTab.pinnedPlace;
    final day = _dayOfNote(note);
    return day == _shownDate
        ? null
        : SidebarTimestamp.briefDay(day, today: _todayShown);
  }

  /// [notes] in a sheet headed [title] (A4), [open] ticked; the one picked
  /// opens in its tab.
  Future<void> _openNotesSheet(
    String title,
    List<Note> notes,
    String? open,
  ) async {
    FocusManager.instance.primaryFocus?.unfocus();
    final id = await showNotesSheet(
      context,
      title: title,
      notes: notes,
      open: open,
      displayTime: widget.prefs.displayTime,
    );
    if (id != null && mounted) _select(id, focusEditor: false);
  }

  /// How many tasks the line under a phone note's week counts: on today,
  /// today's list as Tasks counts it; on a later [day], the tasks waiting for
  /// it, by their own day or their note's. An earlier day has no line, since
  /// its tasks are today's.
  int _phoneTasksOn(DateTime day, DateTime today) {
    final tasks = _taskController;
    if (tasks == null || day.isBefore(today)) return 0;
    if (day == today) return _todayTasks(tasks).length;
    return tasks
        .read()
        .open
        .where((item) => taskDay(item, widget.days) == day)
        .length;
  }

  /// The tasks sheet over a phone note (M15): Tasks' own list, with Do now
  /// first, pulled up from the bottom. It closes back to the note.
  Future<void> _openPhoneTasks() async {
    final tasks = _taskController;
    if (tasks == null) return;
    FocusManager.instance.primaryFocus?.unfocus();
    await showTouchSheet<void>(
      context,
      useSafeArea: true,
      barrierColor: Theme.of(context).drawerTheme.scrimColor,
      builder: (sheet) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.55,
        minChildSize: 0.3,
        builder: (sheet, scroll) {
          final palette = sheet.palette;
          return withNoteDays(
            widget.days,
            DecoratedBox(
              key: const ValueKey('phone-tasks-sheet'),
              decoration: BoxDecoration(
                color: palette.paperColor,
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(16),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (!inTouchCard(sheet))
                    Center(
                      child: Container(
                        width: 36,
                        height: 4,
                        margin: const EdgeInsets.only(top: 8),
                        decoration: BoxDecoration(
                          color: palette.textDivider,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 4, 6, 0),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Tasks',
                            style: chromeStyle(
                              size: AppTypeScale.body,
                              line: 22,
                              weight: AppWeight.regular,
                              color: palette.textPrimary,
                            ),
                          ),
                        ),
                        CompactIconButton(
                          key: const ValueKey('phone-tasks-sheet-close'),
                          tooltip: 'Close',
                          extent: AppControlMetrics.iconButtonExtent,
                          onPressed: () => Navigator.of(sheet).pop(),
                          icon: const KapyIcon(
                            KapyIcons.chevronDownRounded,
                            size: 18,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: TasksScreen(
                      onShowInCalendar: _calendars == null
                          ? null
                          : _openCalendarAt,
                      phone: true,
                      prefs: widget.prefs,
                      sheet: true,
                      scrollController: scroll,
                      controller: tasks,
                      filter: const TaskFilter.all(),
                      addFocus: _sheetTaskAddFocus,
                      labelOf: _taskNoteLabel,
                      displayTime: widget.prefs.displayTime,
                      images: widget.notes.blobs,
                      onOpenNote: (id) {
                        Navigator.of(sheet).pop();
                        _openTaskNote(id);
                      },
                      onOpenDone: () {
                        Navigator.of(sheet).pop();
                        _openTasksDone();
                        _showHome(tasks: true);
                      },
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _phoneEditor(
    Note note,
    GlobalKey<NoteEditorState> key, {
    required bool cramped,
    bool ahead = false,
  }) {
    if (_opensAsDrawing(note)) return _withTrashBar(note, _buildDrawing(note));
    final folders = widget.folders;
    final editor = _phoneNoteEditor(note, key, cramped: cramped, ahead: ahead);
    return _withTrashBar(
      note,
      folders == null ? editor : NoteFolders(tree: folders.tree, child: editor),
    );
  }

  Widget _phoneNoteEditor(
    Note note,
    GlobalKey<NoteEditorState> key, {
    required bool cramped,
    bool ahead = false,
  }) {
    // A page coming in with a turn neither takes the caret nor raises the
    // keyboard.
    // Beside the list, the last note waits for a tap before it takes the
    // keyboard; one opened from the list takes it as a phone's page does.
    final ready =
        !ahead &&
        !_readingDay &&
        (_phonePageOpen || _windowLayout != WindowLayout.regular) &&
        _readyToTypeIn(note);
    return ListenableBuilder(
      listenable: widget.engines,
      builder: (context, _) => ListenableBuilder(
        listenable: _toolbarSources,
        builder: (context, _) => NoteEditor(
          key: key,
          cramped: cramped,
          phone: true,
          player: widget.player,
          voiceStateFor: _voiceStateFor,
          onOpenVoiceNote: (ref) => unawaited(_openVoiceNote(note.id, ref)),
          recording: widget.recording,
          onRecordVoice: _canWriteNote(note)
              ? () => unawaited(_startVoiceRecording())
              : null,
          onDiscardRecording: () => unawaited(_discardVoiceRecording()),
          voiceActionBusy: _voiceActionBusy,
          imageAcquirer: (context) => _acquireImages(context, note.id),
          mediaAcquirer: (_) => _acquireMedia(note.id),
          phoneCameraAcquirer: (context) => _openCamera(context, note.id),
          videoAcquirer: () => _acquireVideos(note.id),
          cameraAcquirer: AppPlatform.hasDesktopCamera
              ? (context) => _openDesktopCamera(context, note)
              : null,
          fileAcquirer: () => _acquireFiles(note.id),
          videoAttachmentMaxBytes: () => _videoAttachmentMaxBytes(note),
          videoShrinks: _videoShrinks,
          onSeePro: widget.account?.billing == null ? null : _seePro,
          onImagePrepared: (staged, prepared) =>
              _publishPreparedImage(note.id, staged, prepared),
          noteId: note.id,
          initialBody: note.body,
          initialFormats: note.formats,
          keyboardLearns: !note.isHidden,
          engine: widget.engines.engine,
          highlighter: widget.engines.highlighter,
          keepResultRoom: true,
          onAskKapy: _asksAboutNote(note)
              ? () => unawaited(_openAskBox(note: note))
              : null,
          askRoom: _asksAboutNote(note) ? _notePillRoom : 0,
          underWords: _makePostChip(note, touch: true),
          resultsVisible: true,
          calculationsHidden: widget.notes.calculationsHidden(note.id),
          onCalculations: (calculates) => _sayCalculates(note.id, calculates),
          autofocus: ready,
          startAtEnd: ready,
          namedByPerson: !(_namer?.willName(note) ?? false),
          onDefaultTitleEntered: () => _namer?.personNaming(note.id),
          initialCaret: ready ? _resumeCaretIn(note) : null,
          onCaretChanged: (offset) =>
              widget.prefs.rememberCaret(note.id, offset),
          initialScroll: _scrolled[note.id],
          onScrolled: (spot) {
            if (_phonePageOpen || _windowLayout == WindowLayout.regular) {
              _scrolled[note.id] = spot;
            }
          },
          keyboardRoom: widget.prefs.keyboardRoom,
          onKeyboardRoom: widget.prefs.rememberKeyboardRoom,
          ensureKeyboardVisible:
              AppPlatform.isMobile || AppPlatform.isFlutterTest,
          lastUpdatedAt: note.updatedAt,
          idlePeekHeld: () => _kapyAi?.answering ?? false,
          cursorPeekDay: _kapyPeekDay,
          pagePeekDay: _kapyPagePeekDay,
          dailySeparatorsEnabled: widget.prefs.dailySeparatorsEnabled,
          paperStyle: widget.prefs.paperStyle,
          pageWidth: widget.prefs.pageWidth,
          displayTime: widget.prefs.displayTime,
          writingFont: widget.prefs.writingFont,
          editorTextScale: widget.prefs.editorTextScale,
          onEditorTextScaleChanged: (scale) =>
              widget.prefs.editorTextScale = scale,
          lastSlashCommand: SlashCommandType.values
              .asNameMap()[widget.prefs.lastSlashCommand],
          onSlashCommandChosen: (command) =>
              widget.prefs.lastSlashCommand = command.name,
          now: widget.notes.now,
          taskTimes: _noteTaskTimes,
          taskRepeats: _noteTaskRepeats,
          shortcuts: widget.shortcuts,
          spellCheckEnabled: widget.prefs.spellCheckEnabled,
          markdownEnabled: widget.prefs.markdownEnabled,
          onMarkdownEnabledChanged: (enabled) =>
              widget.prefs.markdownEnabled = enabled,
          initialAttachments: note.attachments,
          images: widget.notes.blobs,
          imageFetch: widget.account?.imageFetch,
          uploadProgressFor: widget.account?.uploadProgressFor,
          typing: widget.account?.sync?.typistsIn(note.id) ?? const [],
          remoteCarets: note.isShared ? widget.account?.sync : null,
          onActivity: (selection, text, {required edited}) =>
              _reportPresence(note.id, selection, text, edited: edited),
          readOnly: !_canWriteNote(note),
          readOnlyLabel: note.isTrashed
              ? null
              : _limitHolds(note)
              ? 'Read-only on Free'
              : 'View only',
          readOnlyIcon: _limitHolds(note)
              ? KapyIcons.lockRounded
              : KapyIcons.visibilityOutlined,
          onReadOnlyPressed: _limitHolds(note)
              ? () => unawaited(_explainNoteLimit(creating: false))
              : null,
          sharedSign: _sharedSignOf(note),
          onSharedSign: () => _shareNote(note.id),
          onDocumentChanged: (body, formats, attachments, edit) =>
              _updateDocument(note.id, body, formats, attachments, edit),
          storedDocument: () => _storedDocument(note.id),
          onSettingsPressed: _showSettings,
        ),
      ),
    );
  }

  Widget _buildEditor(
    Note note, {
    required GlobalKey<NoteEditorState> key,
    required bool active,
    bool cramped = false,
    VoidCallback? onFocus,
  }) {
    if (_opensAsDrawing(note)) return _buildDrawing(note, onFocus: onFocus);
    return ListenableBuilder(
      listenable: widget.engines,
      builder: (context, _) => ListenableBuilder(
        // The wide layout already listens to the account around this body.
        listenable: widget.prefs,
        builder: (context, _) => NoteEditor(
          // A key per note keeps one note's editing state from leaking into
          // the next, and lets it follow its note when the panes reorder.
          key: key,
          cramped: cramped,
          noteId: note.id,
          initialBody: note.body,
          initialFormats: note.formats,
          keyboardLearns: !note.isHidden,
          player: widget.player,
          voiceStateFor: _voiceStateFor,
          onOpenVoiceNote: (ref) => unawaited(_openVoiceNote(note.id, ref)),
          recording: widget.recording,
          onRecordVoice: _canWriteNote(note)
              ? () {
                  onFocus?.call();
                  unawaited(_startVoiceRecording(noteId: note.id));
                }
              : null,
          onDiscardRecording: () => unawaited(_discardVoiceRecording()),
          voiceActionBusy: _voiceActionBusy,
          imageAcquirer: (context) => _acquireImages(context, note.id),
          mediaAcquirer: (_) => _acquireMedia(note.id),
          phoneCameraAcquirer: (context) => _openCamera(context, note.id),
          videoAcquirer: () => _acquireVideos(note.id),
          cameraAcquirer: AppPlatform.hasDesktopCamera
              ? (context) => _openDesktopCamera(context, note)
              : null,
          fileAcquirer: () => _acquireFiles(note.id),
          videoAttachmentMaxBytes: () => _videoAttachmentMaxBytes(note),
          videoShrinks: _videoShrinks,
          onSeePro: widget.account?.billing == null ? null : _seePro,
          onImagePrepared: (staged, prepared) =>
              _publishPreparedImage(note.id, staged, prepared),
          engine: widget.engines.engine,
          highlighter: widget.engines.highlighter,
          underWords: _makePostChip(note, touch: !AppPlatform.hasPointer),
          resultsVisible: widget.prefs.resultsVisible,
          calculationsHidden: widget.notes.calculationsHidden(note.id),
          onCalculations: (calculates) => _sayCalculates(note.id, calculates),
          autofocus:
              active &&
              !_selectionAutofocusSuppressed &&
              !_readingDay &&
              _readyToTypeIn(note),
          startAtEnd: active && _readyToTypeIn(note),
          namedByPerson: !(_namer?.willName(note) ?? false),
          onDefaultTitleEntered: () => _namer?.personNaming(note.id),
          initialCaret: _resumeCaretIn(note),
          onCaretChanged: (offset) =>
              widget.prefs.rememberCaret(note.id, offset),
          initialScroll: _scrolled[note.id],
          onScrolled: (spot) => _scrolled[note.id] = spot,
          keyboardRoom: widget.prefs.keyboardRoom,
          onKeyboardRoom: widget.prefs.rememberKeyboardRoom,
          ensureKeyboardVisible:
              active &&
              (_onPhone || _readyToTypeIn(note)) &&
              (AppPlatform.isMobile || AppPlatform.isFlutterTest),
          lastUpdatedAt: note.updatedAt,
          idlePeekHeld: () => _kapyAi?.answering ?? false,
          cursorPeekDay: _kapyPeekDay,
          pagePeekDay: _kapyPagePeekDay,
          dailySeparatorsEnabled: widget.prefs.dailySeparatorsEnabled,
          paperStyle: widget.prefs.paperStyle,
          pageWidth: widget.prefs.pageWidth,
          displayTime: widget.prefs.displayTime,
          writingFont: widget.prefs.writingFont,
          editorTextScale: widget.prefs.editorTextScale,
          onEditorTextScaleChanged: (scale) =>
              widget.prefs.editorTextScale = scale,
          lastSlashCommand: SlashCommandType.values
              .asNameMap()[widget.prefs.lastSlashCommand],
          onSlashCommandChosen: (command) =>
              widget.prefs.lastSlashCommand = command.name,
          now: widget.notes.now,
          taskTimes: _noteTaskTimes,
          taskRepeats: _noteTaskRepeats,
          shortcuts: widget.shortcuts,
          spellCheckEnabled: widget.prefs.spellCheckEnabled,
          markdownEnabled: widget.prefs.markdownEnabled,
          onMarkdownEnabledChanged: (enabled) =>
              widget.prefs.markdownEnabled = enabled,
          initialAttachments: note.attachments,
          images: widget.notes.blobs,
          imageFetch: widget.account?.imageFetch,
          uploadProgressFor: widget.account?.uploadProgressFor,
          typing: widget.account?.sync?.typistsIn(note.id) ?? const [],
          remoteCarets: note.isShared ? widget.account?.sync : null,
          onFocus: onFocus,
          onActivity: (selection, text, {required edited}) {
            // Only the focused pane says where this device is. An editor that
            // is merely on screen beside it is not the one being worked in.
            if (_selectedId != note.id) return;
            _reportPresence(note.id, selection, text, edited: edited);
          },
          readOnly: !_canWriteNote(note),
          readOnlyLabel: note.isTrashed
              ? null
              : _limitHolds(note)
              ? 'Read-only on Free'
              : 'View only',
          readOnlyIcon: _limitHolds(note)
              ? KapyIcons.lockRounded
              : KapyIcons.visibilityOutlined,
          onReadOnlyPressed: _limitHolds(note)
              ? () => unawaited(_explainNoteLimit(creating: false))
              : null,
          sharedSign: _sharedSignOf(note),
          onSharedSign: () => _shareNote(note.id),
          onDocumentChanged: (body, formats, attachments, edit) =>
              _updateDocument(note.id, body, formats, attachments, edit),
          storedDocument: () => _storedDocument(note.id),
          onSettingsPressed: _showSettings,
        ),
      ),
    );
  }

  /// Whether [note] opens on the canvas. A drawing does, except from a list
  /// that holds it for the words a sync race left beside it, where it opens
  /// as those words.
  bool _opensAsDrawing(Note note) =>
      note.isDrawing && (_drawingsOnly || !note.hasTextBesideDrawing);

  /// The page with nothing open on it, which always offers the next step.
  /// In Drawings that's New drawing, with what drawings are for while there
  /// are none; while the list is hidden, Show drawings and the latest
  /// drawings to open right there, which beside the list would only repeat
  /// its cards. In My notes it is the day's own page: its name, a line on
  /// what it holds, its notes to open, New note to write on it, and Show
  /// notes on a desktop while the list is hidden.
  Widget _emptyPage() {
    final listShown = _listShown;
    if (_drawingsOnly && !_specialMode) {
      final drawings = widget.notes.notes.where((note) => note.isDrawing);
      final none = drawings.isEmpty;
      return EmptyState(
        title: none ? 'Start your first drawing' : 'No drawing open',
        detail: none
            ? 'Sketches, diagrams and wireframes live here, apart from your '
                  'notes.'
            : listShown
            ? 'Pick a drawing on the left to open it.'
            : null,
        action: EmptyAction(
          key: const ValueKey('empty-new-drawing'),
          label: 'New drawing',
          shortcut: widget.shortcuts
              .hintFor(ShortcutAction.newNote)
              ?.keycapLabel,
          onPressed: () => _createNote(drawing: true),
        ),
        showList: listShown || none
            ? null
            : EmptyAction(
                key: const ValueKey('empty-show-list'),
                label: 'Show drawings',
                icon: KapyIcons.menuOpenRounded,
                onPressed: () => _setListShown(true),
              ),
        below: listShown || none
            ? null
            : RecentDrawings(
                recent: [
                  for (final note in drawings.take(RecentDrawings.most))
                    (note: note, date: _drawingDate(note)),
                ],
                onOpen: (id) => _select(id, focusEditor: false),
              ),
      );
    }
    if (_noteDays) {
      return EmptyState.day(
        key: ValueKey('day-page-${_workspace.shownDay}'),
        day: SidebarTimestamp.fullDay(_shownDate),
        onCreate: () => _createNote(titled: false),
        notes: [for (final note in _listedOn(_shownDate)) _dayNote(note)],
        onOpen: _select,
        touch: _touchLayout,
        shortcut: widget.shortcuts.hintFor(ShortcutAction.newNote)?.keycapLabel,
        onShowList: listShown || _touchLayout
            ? null
            : () => _setListShown(true),
        paper: _touchLayout ? context.palette.sidebarColor : null,
      );
    }
    final none = _visibleNotes.isEmpty;
    final listName = _sharedPage ? 'shared notes' : 'notes';
    final showList = listShown
        ? null
        : EmptyAction(
            key: const ValueKey('empty-show-list'),
            icon: KapyIcons.menuOpenRounded,
            label: 'Show $listName',
            onPressed: () => _setListShown(true),
          );
    final startSharing = widget.account?.sharing == null ? null : _startSharing;
    if (_sharedPage && none && startSharing != null) {
      return EmptyState(
        title: 'Share notes with people',
        detail:
            'Pick notes and someone to share them with. Only the people you '
            'add, or anyone with a link you turn on, can see them.',
        action: EmptyAction(
          key: const ValueKey('empty-share'),
          icon: KapyIcons.shareRounded,
          label: 'Share with someone',
          onPressed: startSharing,
        ),
        showList: showList,
      );
    }
    // With the list hidden, the page says what its empty list would; beside
    // the list, the list says it.
    final alone = none && !listShown;
    return EmptyState(
      title: !alone
          ? 'No note open'
          : _archiveMode
          ? 'Archive is empty'
          : _trashMode
          ? 'Recently deleted is empty'
          : _hiddenMode
          ? 'Hidden is empty'
          : 'No note open',
      detail: none
          ? !alone
                ? null
                : _archiveMode
                ? 'Notes you archive wait here.'
                : _trashMode
                ? 'Deleted notes wait here for 30 days.'
                : _hiddenMode
                ? 'Notes you hide wait here.'
                : null
          : listShown
          ? 'Pick a note on the left to open it.'
          : null,
      action: _specialMode || _sharedPage
          ? null
          : EmptyAction(
              key: const ValueKey('empty-new-note'),
              label: 'New note',
              shortcut: widget.shortcuts
                  .hintFor(ShortcutAction.newNote)
                  ?.keycapLabel,
              onPressed: _createNote,
            ),
      showList: showList,
    );
  }

  /// [note] as a day's own page lists it: the time it was last edited, or
  /// where that was another day than the one shown, that day.
  DayNote _dayNote(Note note) {
    final displayTime = widget.prefs.displayTime;
    final edited = displayTime(note.updatedAt);
    final day = dayShown(note.updatedAt, displayTime);
    return (
      note: note,
      glance: NoteGlance.of(note, widget.engines.engine),
      date: day == _shownDate
          ? SidebarTimestamp.clock(edited)
          : SidebarTimestamp.briefDay(day, today: _todayShown),
      cover: _coverOf(note),
    );
  }

  /// When [note] was last drawn on, as a card in Drawings' grid says it: the
  /// time today, and the day before that.
  String _drawingDate(Note note) {
    final displayTime = widget.prefs.displayTime;
    final day = dayShown(note.updatedAt, displayTime);
    final today = dayShown(widget.notes.now(), displayTime);
    return day == today
        ? SidebarTimestamp.clock(displayTime(note.updatedAt))
        : SidebarTimestamp.briefDay(day, today: today);
  }

  Widget _buildDrawing(Note note, {VoidCallback? onFocus}) {
    final canWrite = _canWriteNote(note);
    return DrawingCanvas(
      key: ValueKey('drawing-${note.id}'),
      drawing: note.drawing ?? NoteDrawing.empty,
      title: note.body,
      edited: SidebarTimestamp.edited(
        note.updatedAt,
        now: widget.notes.now(),
        displayTime: widget.prefs.displayTime,
      ),
      readOnly: !canWrite,
      onFocus: onFocus,
      writingFont: widget.prefs.writingFont,
      onChanged: (drawing) => _updateDrawing(note.id, drawing: drawing),
      onTitleChanged: (title) => _updateDrawing(note.id, title: title),
    );
  }

  void _updateDrawing(String id, {NoteDrawing? drawing, String? title}) {
    final note = widget.notes.byId(id);
    if (note == null || !note.isDrawing || !_canWriteNote(note)) return;
    widget.account?.sync?.reportTyping(id);
    if (id == _untouchedWelcomeId) _untouchedWelcomeId = null;
    widget.notes.updateDrawing(id, drawing ?? note.drawing!, title: title);
    _saveStatus.edited();
  }
}

/// Keyboard shortcuts that a desktop user expects to just work.
class _DesktopShortcuts extends StatelessWidget {
  const _DesktopShortcuts({
    required this.child,
    required this.focusNode,
    required this.onNewNote,
    required this.onCompleteTask,
    this.onKeepChoice,
    this.onTakeNext,
    this.onStartEarly,
    this.onStopReview,
    required this.onSearch,
    required this.onFindInNote,
    required this.onNewTask,
    required this.onNewDrawing,
    required this.onShowSpace,
    this.onShowNotebooks,
    required this.onShowArchive,
    required this.showsTasks,
    required this.showsCalendar,
    required this.showsShared,
    required this.onNewNoteInNewTab,
    required this.onNextTab,
    required this.onPreviousTab,
    required this.onSplitEditor,
    required this.onCloseTab,
    required this.onReopenTab,
    required this.onGoBack,
    required this.onGoForward,
    required this.onFocusPane,
    required this.onOpenSettings,
    required this.onImportNotes,
    required this.onZoomIn,
    required this.onZoomOut,
    required this.onResetZoom,
    required this.onInsertImage,
    required this.onRecordVoice,
    required this.onToggleSidebar,
    required this.onFocusMode,
    required this.onToggleHiddenFolder,
    required this.onToggleResults,
    required this.onToggleAlwaysOnTop,
    required this.onDeleteNote,
    required this.onPrintNote,
    required this.onExportNote,
    required this.onToggleKapyAi,
    required this.onNewKapyChat,
    required this.onKapyAiLargeView,
    required this.shortcuts,
  });

  final Widget child;
  final FocusScopeNode focusNode;
  final VoidCallback onNewNote;

  /// The pair's keys, unless they belong to a field being typed in.
  KeyEventResult _pairKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent ||
        HardwareKeyboard.instance.isMetaPressed ||
        HardwareKeyboard.instance.isControlPressed ||
        HardwareKeyboard.instance.isAltPressed ||
        HardwareKeyboard.instance.isShiftPressed) {
      return KeyEventResult.ignored;
    }
    final action = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowLeft => onKeepChoice,
      LogicalKeyboardKey.arrowRight => onTakeNext,
      LogicalKeyboardKey.escape => onStopReview,
      LogicalKeyboardKey.enter ||
      LogicalKeyboardKey.numpadEnter => onStartEarly,
      _ => null,
    };
    if (action == null) return KeyEventResult.ignored;
    final focused = FocusManager.instance.primaryFocus?.context;
    if (focused != null &&
        (focused.widget is EditableText ||
            focused.findAncestorWidgetOfExactType<EditableText>() != null)) {
      return KeyEventResult.ignored;
    }
    // ↵ on a focused control is that control's own.
    if (event.logicalKey != LogicalKeyboardKey.escape &&
        focused != null &&
        Actions.maybeFind<ActivateIntent>(focused) != null) {
      return KeyEventResult.ignored;
    }
    return action() ? KeyEventResult.handled : KeyEventResult.ignored;
  }

  /// Done on Do now, while Tasks is open: ⌘↵, or Ctrl+Enter.
  final VoidCallback? onCompleteTask;

  /// The pair on Tasks: ← keeps your choice, → takes the next task, and ↵
  /// starts with your choice so far.
  final bool Function()? onKeepChoice;
  final bool Function()? onTakeNext;
  final bool Function()? onStartEarly;

  /// esc on Tasks: stops going through old tasks, which the person opened,
  /// and nothing else. It never stops choosing, which would start a task,
  /// and goes on to [EscapeLast] once nothing open takes it.
  final bool Function()? onStopReview;
  final VoidCallback onSearch;

  /// Null where no note is in front of the reader, such as on Tasks.
  final VoidCallback? onFindInNote;
  final VoidCallback? onNewTask;
  final VoidCallback onNewDrawing;

  /// Opens a section from its Go to key; Tasks and Shared only where they
  /// are on the rail.
  final ValueChanged<LibrarySpace> onShowSpace;

  /// Notebooks from its Go to key, where there are notebooks.
  final VoidCallback? onShowNotebooks;
  final VoidCallback onShowArchive;
  final bool showsTasks;
  final bool showsCalendar;
  final bool showsShared;

  /// Null where there are no tabs, such as in Archive.
  final VoidCallback? onNewNoteInNewTab;
  final VoidCallback onNextTab;
  final VoidCallback onPreviousTab;
  final VoidCallback? onSplitEditor;

  /// Null where the chord would close nothing the reader could see go.
  final VoidCallback? onCloseTab;
  final VoidCallback? onReopenTab;
  final VoidCallback? onGoBack;
  final VoidCallback? onGoForward;

  /// One per pane position, left to right; null past the panes that are open.
  final List<VoidCallback?> onFocusPane;
  final VoidCallback onOpenSettings;
  final VoidCallback onImportNotes;
  final VoidCallback onZoomIn;
  final VoidCallback onZoomOut;
  final VoidCallback onResetZoom;
  final VoidCallback onInsertImage;
  final VoidCallback onRecordVoice;
  final VoidCallback onToggleSidebar;

  /// Puts away everything but the note, or brings it back. Null where
  /// there is nothing to put away.
  final VoidCallback? onFocusMode;
  final VoidCallback onToggleHiddenFolder;
  final VoidCallback onToggleResults;
  final VoidCallback? onToggleAlwaysOnTop;
  final VoidCallback? onDeleteNote;
  final VoidCallback? onPrintNote;
  final VoidCallback? onExportNote;

  /// Null where Kapy AI is not built in, which leaves its chord unbound.
  final VoidCallback? onToggleKapyAi;
  final VoidCallback? onNewKapyChat;
  final VoidCallback? onKapyAiLargeView;
  final ShortcutPrefs shortcuts;

  /// A cleared shortcut leaves no entry behind: the action keeps whatever
  /// button it has, and the keyboard simply says nothing about it.
  Map<ShortcutActivator, VoidCallback> get _bindings => {
    ?shortcuts.bindingFor(ShortcutAction.newNote)?.activator: onNewNote,
    SingleActivator(
      LogicalKeyboardKey.enter,
      meta: AppPlatform.isMacOS,
      control: !AppPlatform.isMacOS,
    ): ?onCompleteTask,
    ?shortcuts.bindingFor(ShortcutAction.findNotes)?.activator: onSearch,
    ?shortcuts.findNotesAlias?.activator: onSearch,
    ?shortcuts.bindingFor(ShortcutAction.findInNote)?.activator: ?onFindInNote,
    ?shortcuts.bindingFor(ShortcutAction.newTask)?.activator: ?onNewTask,
    ?shortcuts.bindingFor(ShortcutAction.newDrawing)?.activator: onNewDrawing,
    ?shortcuts.bindingFor(ShortcutAction.showNotes)?.activator: () =>
        onShowSpace(LibrarySpace.notes),
    ?shortcuts.bindingFor(ShortcutAction.showNotebooks)?.activator:
        ?onShowNotebooks,
    if (showsTasks)
      ?shortcuts.bindingFor(ShortcutAction.showTasks)?.activator: () =>
          onShowSpace(LibrarySpace.tasks),
    if (showsCalendar)
      ?shortcuts.bindingFor(ShortcutAction.showCalendar)?.activator: () =>
          onShowSpace(LibrarySpace.calendar),
    ?shortcuts.bindingFor(ShortcutAction.showDrawings)?.activator: () =>
        onShowSpace(LibrarySpace.drawings),
    if (showsShared)
      ?shortcuts.bindingFor(ShortcutAction.showShared)?.activator: () =>
          onShowSpace(LibrarySpace.shared),
    ?shortcuts.bindingFor(ShortcutAction.showArchive)?.activator: onShowArchive,
    ?shortcuts.bindingFor(ShortcutAction.newNoteInNewTab)?.activator:
        ?onNewNoteInNewTab,
    ?shortcuts.bindingFor(ShortcutAction.nextTab)?.activator: onNextTab,
    ?shortcuts.bindingFor(ShortcutAction.previousTab)?.activator: onPreviousTab,
    ?shortcuts.bindingFor(ShortcutAction.splitEditor)?.activator:
        ?onSplitEditor,
    ?shortcuts.bindingFor(ShortcutAction.closeTab)?.activator: ?onCloseTab,
    ?shortcuts.bindingFor(ShortcutAction.reopenTab)?.activator: ?onReopenTab,
    ?shortcuts.bindingFor(ShortcutAction.goBack)?.activator: ?onGoBack,
    ?shortcuts.bindingFor(ShortcutAction.goForward)?.activator: ?onGoForward,
    ?shortcuts.bindingFor(ShortcutAction.focusFirstPane)?.activator:
        ?onFocusPane[0],
    ?shortcuts.bindingFor(ShortcutAction.focusSecondPane)?.activator:
        ?onFocusPane[1],
    ?shortcuts.bindingFor(ShortcutAction.focusThirdPane)?.activator:
        ?onFocusPane[2],
    ?shortcuts.bindingFor(ShortcutAction.openSettings)?.activator:
        onOpenSettings,
    ?shortcuts.bindingFor(ShortcutAction.importNotes)?.activator: onImportNotes,
    ?shortcuts.bindingFor(ShortcutAction.zoomIn)?.activator: onZoomIn,
    ?shortcuts.bindingFor(ShortcutAction.zoomOut)?.activator: onZoomOut,
    ?shortcuts.bindingFor(ShortcutAction.resetZoom)?.activator: onResetZoom,
    ?shortcuts.bindingFor(ShortcutAction.insertImage)?.activator: onInsertImage,
    ?shortcuts.bindingFor(ShortcutAction.recordVoiceNote)?.activator:
        onRecordVoice,
    ?shortcuts.bindingFor(ShortcutAction.toggleSidebar)?.activator:
        onToggleSidebar,
    ?shortcuts.bindingFor(ShortcutAction.focusMode)?.activator: ?onFocusMode,
    ?shortcuts.bindingFor(ShortcutAction.toggleHiddenFolder)?.activator:
        onToggleHiddenFolder,
    ?shortcuts.bindingFor(ShortcutAction.toggleResults)?.activator:
        onToggleResults,
    ?shortcuts.bindingFor(ShortcutAction.toggleAlwaysOnTop)?.activator:
        ?onToggleAlwaysOnTop,
    ?shortcuts.bindingFor(ShortcutAction.deleteNote)?.activator: ?onDeleteNote,
    ?shortcuts.bindingFor(ShortcutAction.printNote)?.activator: ?onPrintNote,
    ?shortcuts.bindingFor(ShortcutAction.exportNote)?.activator: ?onExportNote,
    ?shortcuts.bindingFor(ShortcutAction.toggleKapyAi)?.activator:
        ?onToggleKapyAi,
    ?shortcuts.bindingFor(ShortcutAction.newKapyChat)?.activator:
        ?onNewKapyChat,
    ?shortcuts.bindingFor(ShortcutAction.kapyAiLargeView)?.activator:
        ?onKapyAiLargeView,
    // A Mac's other next and previous tab, as Safari and Xcode have it:
    // Cmd+Shift+] and Cmd+Shift+[, which arrive as the braces they type.
    // Not when the person gave the chord to an action, since every match
    // runs.
    for (final (brace, step) in [
      (LogicalKeyboardKey.braceRight, onNextTab),
      (LogicalKeyboardKey.braceLeft, onPreviousTab),
    ])
      if (AppPlatform.isMacOS &&
          !ShortcutAction.values.any((action) {
            final binding = shortcuts.bindingFor(action);
            return binding != null &&
                binding.logicalKey == brace &&
                binding.meta &&
                binding.shift &&
                !binding.control &&
                !binding.alt;
          }))
        SingleActivator(brace, meta: true, shift: true): step,
  };

  @override
  Widget build(BuildContext context) {
    // Each waits for keys typed before it to reach the field they were
    // kept for, as ⌘N then a title then ⌘J: see [TypeAhead.inTurn]. Escape
    // that nothing in the window used comes up to [EscapeLast].
    final keys = CallbackShortcuts(
      bindings: {
        for (final MapEntry(key: activator, value: action) in _bindings.entries)
          activator: () => TypeAhead.inTurn(action),
      },
      child: FocusScope(
        node: focusNode,
        autofocus: true,
        onKeyEvent: _pairKey,
        child: child,
      ),
    );
    return EscapeLast(child: keys);
  }
}

/// A list a phone opens from its tab's own page, on a page of its own over
/// it, which Back leaves for that page.
enum _PhoneLevel { pinned, archive, hidden, trash, drawings, shared, folder }

/// A place Notes' tab shows on a phone: All notes or a notebook in it, or
/// Shared or Drawings.
typedef _PhonePlace = ({LibrarySpace space, String? folder});

/// A recording in a note: the [nth] from the top of those with [hash].
typedef _VoiceAt = ({String noteId, String hash, int nth});

/// Pages coming and going on the phone's navigator as a foldable folds or
/// opens: each is there or gone at once, with no slide.
class _AtOnce extends DefaultTransitionDelegate<void> {
  const _AtOnce();

  @override
  Iterable<RouteTransitionRecord> resolve({
    required List<RouteTransitionRecord> newPageRouteHistory,
    required Map<RouteTransitionRecord?, RouteTransitionRecord>
    locationToExitingPageRoute,
    required Map<RouteTransitionRecord?, List<RouteTransitionRecord>>
    pageRouteToPagelessRoutes,
  }) {
    for (final page in newPageRouteHistory) {
      if (page.isWaitingForEnteringDecision) page.markForAdd();
    }
    for (final page in locationToExitingPageRoute.values) {
      if (!page.isWaitingForExitingDecision) continue;
      page.markForComplete();
      for (final pageless in pageRouteToPagelessRoutes[page] ?? const []) {
        if (pageless.isWaitingForExitingDecision) pageless.markForComplete();
      }
    }
    return super.resolve(
      newPageRouteHistory: newPageRouteHistory,
      locationToExitingPageRoute: locationToExitingPageRoute,
      pageRouteToPagelessRoutes: pageRouteToPagelessRoutes,
    );
  }
}

/// Kapy AI's way into the home page: it opens notes, days, recaps and
/// Settings, and takes the steps only the person takes, after their tap,
/// each through the page's own flow and its own confirmation.
class _HomeKapyHost implements KapyHost {
  _HomeKapyHost(this._page);

  final _HomePageState _page;

  @override
  Future<bool> timeTask(String noteId, String words, TaskTime time) async {
    final tasks = _page._taskController;
    if (!_page.mounted || tasks == null) return false;
    return tasks.timeTaskIn(noteId, words, time);
  }

  @override
  Future<bool> dayTask(String noteId, String words, DateTime day) async {
    final tasks = _page._taskController;
    if (!_page.mounted || tasks == null) return false;
    return tasks.dayTaskIn(noteId, words, day);
  }

  HomePage get _widget => _page.widget;

  @override
  bool get hiddenOpen => _page.mounted && _page._hiddenMode;

  @override
  void openNote(String id) {
    if (_page.mounted) _page._openKapySource(id);
  }

  @override
  void openDay(DateTime day) {
    if (!_page.mounted) return;
    final date = DateTime(day.year, day.month, day.day);
    _page._pickDay(date, _page._listedOn(date));
  }

  @override
  void openRecap(String kind, DateTime day) {
    final maker = _widget.recaps;
    if (!_page.mounted || maker == null) return;
    final context = _page.context;
    unawaited(
      showRecapDrawer(
        context,
        RecapPeriod.containing(
          day,
          RecapKind.values.byName(kind),
          firstWeekday: firstWeekday(context),
        ),
        maker: maker,
        hooks: _page._recapHooks,
      ),
    );
  }

  @override
  void openSettings(String place, String? row) {
    if (!_page.mounted) return;
    _page._showSettings(section: settingsSectionNamed(place), reveal: row);
  }

  @override
  Future<void> take(KapyStep step) async {
    if (!_page.mounted) return;
    final id = step.id;
    switch (step.kind) {
      case KapyStepKind.deleteNote when id != null:
        await _page._deleteNote(id, ask: true);
      case KapyStepKind.hideNote when id != null:
        await _page._hideNote(id);
      case KapyStepKind.shareNote when id != null:
        _page._shareNote(id);
      case KapyStepKind.deleteFolder when id != null:
        final folders = _widget.folders;
        final folder = folders?.tree.byId(id);
        if (folders == null || folder == null) return;
        await deleteNotebook(
          _page.context,
          folders,
          _page._folderNotes,
          folder,
          ask: true,
        );
      case KapyStepKind.deleteTag when id != null:
        final store = _widget.tags;
        final entry = _page
            ._listedTags()
            .where((entry) => entry.tag.name.v == id)
            .firstOrNull;
        if (store == null || entry == null) return;
        await deleteTag(_page.context, store, entry, ask: true);
      case KapyStepKind.showHidden:
        if (!_page._hiddenMode) await _page._toggleHiddenNotes();
      case KapyStepKind.signOut:
        _page._showSettings(
          section: SettingsSection.account,
          reveal: 'sign-out-row',
        );
      case KapyStepKind.account:
        _page._showSettings(
          section: SettingsSection.account,
          reveal: switch (id) {
            'plan' => 'plan-current',
            'devices' => 'devices',
            _ => null,
          },
          page: id == 'security' ? 'security' : null,
        );
      default:
        return;
    }
  }

  @override
  Future<List<String>> accountFacts() async {
    final account = _widget.account;
    final billing = account?.billing;
    final user = account?.user;
    final usage = _page._kapyAi?.cloudUsage;
    final devices = await account?.devices();
    String ago(DateTime at) {
      final days = DateTime.now().difference(at).inDays;
      return days <= 0
          ? 'today'
          : days == 1
          ? 'yesterday'
          : '$days days ago';
    }

    return [
      if (user == null)
        'Not signed in, so nothing syncs between devices'
      else
        'Signed in as ${user.email}',
      if (billing != null)
        billing.hasPro
            ? 'Plan: Pro${billing.trialRunning ? ', on a trial with ${billing.trialDaysLeft ?? 0} days left' : ''}'
            : 'Plan: Free',
      if (usage != null)
        'Kapy AI credits: ${usage.remaining} of ${usage.limit} left, '
            'renewing ${usage.resetsAt.toLocal().toIso8601String().substring(0, 10)}',
      if (devices != null)
        'Signed-in devices: ${[for (final device in devices) '${device.name ?? 'A device'} (${device.platform ?? 'unknown'}${device.current ? ', this one' : ''}, last seen ${ago(device.lastSeenAt)})'].join('; ')}',
    ];
  }
}

/// A note made to record into, and the tab in front it was made from.
typedef _MadeToRecordInto = ({String noteId, String? tabId});

/// A question that closes by itself, as Cancel does, once what it asks
/// about is gone: [stillAsked] turned false. Without one it stays.
class _ClosesWhenMoot extends StatefulWidget {
  const _ClosesWhenMoot({required this.stillAsked, required this.child});

  final ValueListenable<bool>? stillAsked;
  final Widget child;

  @override
  State<_ClosesWhenMoot> createState() => _ClosesWhenMootState();
}

class _ClosesWhenMootState extends State<_ClosesWhenMoot> {
  bool _closed = false;

  @override
  void initState() {
    super.initState();
    widget.stillAsked?.addListener(_check);
    WidgetsBinding.instance.addPostFrameCallback((_) => _check());
  }

  @override
  void dispose() {
    widget.stillAsked?.removeListener(_check);
    super.dispose();
  }

  void _check() {
    if (_closed || !mounted || (widget.stillAsked?.value ?? true)) return;
    _closed = true;
    Navigator.of(context).pop(false);
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// The notes' page with the call with Kapy ([KapyCallRow]) and the recording
/// at its top, under the [toolbar]'s room, while one goes on that the note
/// in front doesn't show ([MeetingPageRow]): the page leaves it room under
/// the row, as it does the row, and the row's edge ([RowEdge]) reaches under
/// it. Built again only as the row comes, goes or changes height, not at each
/// second.
class _MeetingRowAbove extends StatefulWidget {
  const _MeetingRowAbove({
    required this.control,
    required this.ownInFront,
    required this.kapyAi,
    required this.kapyPanel,
    required this.callRow,
    required this.lineSight,
    required this.toolbar,
    required this.child,
  });

  final MeetingControl? control;
  final bool Function() ownInFront;
  final KapyAi? kapyAi;
  final KapyAiPanelController kapyPanel;
  final Widget callRow;
  final Listenable lineSight;

  /// The row over the page, or null where none is over it.
  final ToolbarLayout? toolbar;
  final Widget child;

  @override
  State<_MeetingRowAbove> createState() => _MeetingRowAboveState();
}

class _MeetingRowAboveState extends State<_MeetingRowAbove> {
  bool _shown = false;
  double _height = 0;

  bool get _shows =>
      KapyCallRow.shows(widget.kapyAi, widget.kapyPanel) ||
      MeetingPageRow.shows(widget.control, ownInFront: widget.ownInFront());

  @override
  void initState() {
    super.initState();
    widget.control?.addListener(_onControl);
    widget.kapyAi?.addListener(_onControl);
    widget.kapyPanel.addListener(_onControl);
    widget.lineSight.addListener(_onControl);
  }

  @override
  void didUpdateWidget(_MeetingRowAbove oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.control != widget.control) {
      oldWidget.control?.removeListener(_onControl);
      widget.control?.addListener(_onControl);
    }
    if (oldWidget.kapyAi != widget.kapyAi) {
      oldWidget.kapyAi?.removeListener(_onControl);
      widget.kapyAi?.addListener(_onControl);
    }
    if (oldWidget.lineSight != widget.lineSight) {
      oldWidget.lineSight.removeListener(_onControl);
      widget.lineSight.addListener(_onControl);
    }
  }

  @override
  void dispose() {
    widget.control?.removeListener(_onControl);
    widget.kapyAi?.removeListener(_onControl);
    widget.kapyPanel.removeListener(_onControl);
    widget.lineSight.removeListener(_onControl);
    super.dispose();
  }

  void _onControl() {
    if (_shows != _shown) setState(() {});
  }

  void _onHeight(double height) {
    if (mounted && height != _height) setState(() => _height = height);
  }

  @override
  Widget build(BuildContext context) {
    _shown = _shows;
    final toolbar = widget.toolbar;
    return LayoutBuilder(
      builder: (context, box) => Stack(
        children: [
          Positioned.fill(
            child: RowRoomBelow(
              room: _shown ? _height : 0,
              child: widget.child,
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            top: toolbar == null
                ? 0
                : PageToolbar.extentOf(
                    context,
                    width: box.maxWidth,
                    toolbar: toolbar,
                  ),
            child: ReportsHeight(
              onHeight: _onHeight,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  widget.callRow,
                  MeetingPageRow(
                    control: widget.control,
                    ownInFront: widget.ownInFront,
                    lineSight: widget.lineSight,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The home page as a full-screen photo or video over it left it: laid out
/// at the window's [held] size and insets while one is held, and at the
/// window's own otherwise. Always the same widgets, so that holding and
/// letting go keep every page under it.
class _HeldWindow extends StatelessWidget {
  const _HeldWindow({required this.held, required this.child});

  final MediaQueryData? held;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final window = MediaQuery.of(context);
    final held = this.held;
    return ClipRect(
      clipBehavior: held == null ? Clip.none : Clip.hardEdge,
      child: OverflowBox(
        alignment: Alignment.topLeft,
        minWidth: held?.size.width,
        maxWidth: held?.size.width,
        minHeight: held?.size.height,
        maxHeight: held?.size.height,
        child: MediaQuery(
          data: held == null
              ? window
              : window.copyWith(
                  size: held.size,
                  padding: held.padding,
                  viewPadding: held.viewPadding,
                  viewInsets: held.viewInsets,
                  systemGestureInsets: held.systemGestureInsets,
                  displayFeatures: held.displayFeatures,
                ),
          child: child,
        ),
      ),
    );
  }
}
