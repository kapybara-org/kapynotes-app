import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../ai/kapy_ai.dart';
import '../ai/talk/talk_protocol.dart';
import '../audio/voice_player.dart';
import '../ai/kapy_memory.dart';
import '../ai/note_actions.dart' show kapyAiResearch;
import '../audio/live_text.dart';
import '../audio/noise_removals.dart';
import '../calc/format.dart';
import '../calc/unit_registry.dart';
import '../core/appearance.dart';
import '../core/desktop_integration.dart';
import '../core/device_memory.dart';
import '../core/editor_font.dart';
import '../core/haptics.dart';
import '../core/linux_desktop.dart';
import '../core/permissions.dart';
import '../core/platform.dart';
import '../core/theme.dart';
import '../core/toast.dart';
import '../data/auto_titles.dart';
import '../data/check_in_prefs.dart';
import '../data/layout_prefs.dart';
import '../data/note.dart';
import '../data/notes_store.dart';
import '../data/rates.dart';
import '../data/release_history.dart';
import '../data/shortcut_prefs.dart';
import '../data/store_updates.dart';
import '../data/tags.dart';
import '../data/time_zones.dart';
import '../data/update_checker.dart';
import '../data/voice_prefs.dart';
import '../meetings/meeting_prefs.dart';
import '../speech/cloud_access.dart';
import '../speech/device_summaries.dart';
import '../speech/live_translation.dart';
import '../speech/local_model_store.dart';
import '../speech/local_models.dart';
import '../speech/speech_api.dart';
import '../speech/summarizer.dart';
import '../speech/summary_instructions.dart';
import '../speech/transcriber.dart';
import '../sync/account.dart';
import '../sync/contact.dart';
import '../sync/config.dart';
import '../sync/device_name.dart';
import 'account/encryption_pane.dart';
import 'account/password_row.dart';
import 'account/add_ons_group.dart';
import 'account/plan_group.dart';
import 'account/sign_in_ways.dart';
import 'account/sign_out_others_row.dart';
import 'account/sync_pane.dart';
import 'app_logo.dart';
import 'back_forward.dart';
import 'billing/pro_sheet.dart';
import 'clear_of_window_buttons.dart';
import 'contact_form.dart';
import 'calendars_pane.dart';
import 'check_in/check_in_time.dart';
import 'control_surface.dart';
import 'editor/editor_context_menu.dart';
import 'export_import.dart';
import 'hidden_notes_gate.dart';
import 'kapy_ai/kapy_ai_memory.dart';
import 'kapy_ai/kapy_ai_parts.dart';
import 'kapy_ai/kapy_ai_settings.dart';
import 'large_text.dart';
import 'list_picker_dialog.dart';
import 'mcp_pane.dart';
import 'model_download.dart';
import 'notebook_paper.dart';
import 'pro_crown.dart';
import 'profile_avatar.dart';
import 'reminders/reminder_scope.dart';
import 'settings/settings_sections.dart';
import 'settings/sharing_section.dart';
import 'settings/talk_voice_cards.dart';
import 'settings_rows.dart';
import 'settings_search.dart';
import 'sheet_grabber.dart';
import 'sidebar_timestamp.dart';
import 'spaces_rail.dart' show SignedOutFace;
import 'store_update_notice.dart';
import 'tag_ui.dart';
import 'theme_cards.dart';
import 'tonal_button.dart';
import 'touch_sheet.dart';
import 'link/link_approve.dart';
import 'voice_consent_sheet.dart';
import 'kapy_ai/call_sheet.dart';
import 'voice_note_dialog.dart';

export 'settings/settings_sections.dart'
    show SettingsSection, SettingsSectionCopy, settingsSectionNamed;

part 'settings/about_section.dart';
part 'settings/account_section.dart';
part 'settings/appearance_section.dart';
part 'settings/calendars_section.dart';
part 'settings/connected_apps_section.dart';
part 'settings/general_section.dart';
part 'settings/kapy_ai_section.dart';
part 'settings/meetings_section.dart';
part 'settings/notes_section.dart';
part 'settings/phone_shortcuts_section.dart';
part 'settings/privacy_section.dart';
part 'settings/settings_pickers.dart';
part 'settings/settings_shell.dart';
part 'settings/shortcuts_section.dart';
part 'settings/voice_section.dart';

const _sheetCorners = BorderRadius.vertical(top: Radius.circular(12));
const _sheetIndexKey = ValueKey('settings-sheet-index');

/// Wide enough for the full desktop dialog, its insets, and the Windows frame.
const double _windowsSettingsWindowWidth = 1004;

/// Everything settings search can reach, read as it stands.
typedef SettingsIndex = List<SettingsSearchEntry<SettingsSection>> Function();

/// The name of the route Settings opens in. Its pages are a stack of their
/// own, so while one is open the route won't pop on a back gesture, though
/// nothing in it needs finishing.
const settingsRouteName = 'settings';

/// Opens settings in the shape the platform wants.
///
/// A pointer gets the dialog: a rail beside a pane, everything one click
/// away. A thumb gets a sheet that opens on a list of categories and pushes
/// into one at a time, because every pane stacked into one phone-width column
/// is a scroll with no map.
///
/// With [closesOnceSignedIn], settings was opened to sign in for something
/// waiting behind it, and steps aside by itself once the account is ready.
Future<void> showSettings(
  BuildContext context, {
  required LayoutPrefs layoutPrefs,
  required ShortcutPrefs shortcuts,
  required RatesRepository rates,
  required NotesStore notes,
  Account? account,
  UpdateChecker? updates,
  StoreUpdates? storeUpdates,
  DesktopIntegration? desktopIntegration,
  VoicePrefs? voicePrefs,
  VoicePlayer? player,
  MeetingPrefs? meetingPrefs,
  Future<Uint8List?> Function(String appId)? meetingAppIcon,
  LocalModelStore? localModels,
  Summarizer? deviceSummarizer,
  Transcriber? deviceTranscriber,
  LiveTranslationLauncher? liveTranslation,
  VoidCallback? onTranscriptionReady,
  CloudAccess? cloudAccess,
  HiddenNotesGate? hiddenNotes,
  TagStore? tags,
  List<TagEntry> Function()? listedTags,
  KapyAi? kapyAi,
  NoteNamer? namer,
  SettingsSection? section,
  String? reveal,
  String? page,
  String? notice,
  SharingStart? sharingStart,
  ValueChanged<String>? onOpenNote,
  ValueChanged<String>? onShareNote,
  VoidCallback? onImportNotes,
  VoidCallback? onReplayIntro,
  bool closesOnceSignedIn = false,
}) {
  SettingsDialog build({required bool asSheet}) => SettingsDialog(
    layoutPrefs: layoutPrefs,
    shortcuts: shortcuts,
    rates: rates,
    notes: notes,
    account: account,
    updates: updates,
    storeUpdates: storeUpdates,
    desktopIntegration: desktopIntegration,
    voicePrefs: voicePrefs,
    player: player,
    meetingPrefs: meetingPrefs,
    meetingAppIcon: meetingAppIcon,
    localModels: localModels,
    deviceSummarizer: deviceSummarizer,
    deviceTranscriber: deviceTranscriber,
    liveTranslation: liveTranslation,
    onTranscriptionReady: onTranscriptionReady,
    cloudAccess: cloudAccess,
    hiddenNotes: hiddenNotes,
    tags: tags,
    listedTags: listedTags,
    kapyAi: kapyAi,
    namer: namer,
    section: section,
    reveal: reveal,
    page: page,
    notice: notice,
    sharingStart: sharingStart,
    onOpenNote: onOpenNote,
    onShareNote: onShareNote,
    onImportNotes: onImportNotes,
    onReplayIntro: onReplayIntro,
    asSheet: asSheet,
  );

  Future<void> open() {
    if (!context.mounted) return Future<void>.value();
    return showSheetOrDialog<void>(
      context,
      routeSettings: const RouteSettings(name: settingsRouteName),
      builder: (asSheet) => switch (account) {
        final account? when closesOnceSignedIn => _ClosesOnceSignedIn(
          account: account,
          child: build(asSheet: asSheet),
        ),
        _ => build(asSheet: asSheet),
      },
    );
  }

  if (AppPlatform.isWindows && desktopIntegration != null) {
    return desktopIntegration.withMinimumWindowWidth(
      _windowsSettingsWindowWidth,
      open,
    );
  }
  return open();
}

/// Settings opened to sign in: closes once the account is ready, so whatever
/// sent the person here is in front again. Never from under something the
/// sign-in put on top, such as a new recovery key, which is seen to the end
/// first.
class _ClosesOnceSignedIn extends StatefulWidget {
  const _ClosesOnceSignedIn({required this.account, required this.child});

  final Account account;
  final Widget child;

  @override
  State<_ClosesOnceSignedIn> createState() => _ClosesOnceSignedInState();
}

class _ClosesOnceSignedInState extends State<_ClosesOnceSignedIn> {
  late final bool _readyAtOpen = widget.account.state == AccountState.ready;
  bool _closing = false;

  @override
  void initState() {
    super.initState();
    widget.account.addListener(_onAccount);
  }

  @override
  void dispose() {
    widget.account.removeListener(_onAccount);
    super.dispose();
  }

  void _onAccount() => setState(() {});

  @override
  Widget build(BuildContext context) {
    final route = ModalRoute.of(context);
    if (!_closing &&
        !_readyAtOpen &&
        widget.account.state == AccountState.ready &&
        (route?.isCurrent ?? false)) {
      _closing = true;
      // After the frame: whatever the sign-in shows next, it has pushed it by
      // then, and this waits behind it.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (route!.isCurrent) {
          Navigator.of(context).pop();
        } else {
          _closing = false;
        }
      });
    }
    return widget.child;
  }
}

class SettingsDialog extends StatefulWidget {
  const SettingsDialog({
    super.key,
    required this.layoutPrefs,
    required this.shortcuts,
    required this.rates,
    required this.notes,
    this.account,
    this.updates,
    this.storeUpdates,
    this.desktopIntegration,
    this.voicePrefs,
    this.player,
    this.meetingPrefs,
    this.meetingAppIcon,
    this.localModels,
    this.deviceSummarizer,
    this.deviceTranscriber,
    this.liveTranslation,
    this.onTranscriptionReady,
    this.cloudAccess,
    this.hiddenNotes,
    this.tags,
    this.listedTags,
    this.kapyAi,
    this.namer,
    this.section,
    this.reveal,
    this.page,
    this.notice,
    this.sharingStart,
    this.onOpenNote,
    this.onShareNote,
    this.onImportNotes,
    this.onReplayIntro,
    this.onIndex,
    this.asSheet = false,
  });

  final LayoutPrefs layoutPrefs;
  final ShortcutPrefs shortcuts;
  final RatesRepository rates;
  final NotesStore notes;

  /// Null when the app was built without sync wired up.
  final Account? account;
  final VoicePrefs? voicePrefs;
  final VoicePlayer? player;

  /// The person's choices about meetings, where this computer records them;
  /// null hides Meetings.
  final MeetingPrefs? meetingPrefs;

  /// An app's own icon by its id, as PNG, or null where the system has none.
  final Future<Uint8List?> Function(String appId)? meetingAppIcon;

  /// The speech and summary models this device has downloaded, or null in a
  /// build with no local models wired up at all.
  final LocalModelStore? localModels;

  /// The device half of summarising. Asked once, when this opens, for whether
  /// it could work here — never for a summary.
  final Summarizer? deviceSummarizer;

  /// The device half of transcribing, so the pane can offer it and say what
  /// is in the way when this machine cannot.
  final Transcriber? deviceTranscriber;

  /// Live translation, where the app has it. Null, or unavailable, hides the
  /// Live translation card.
  final LiveTranslationLauncher? liveTranslation;

  /// Runs queued recordings as soon as a usable transcription route is
  /// selected or cloud consent is accepted.
  final VoidCallback? onTranscriptionReady;

  /// Which engines the plan lets this device use, and the line that says
  /// why when the cloud is not one of them. Null where there is no account
  /// to have a plan.
  final CloudAccess? cloudAccess;

  /// What guards Hidden Notes: asked before an export can include them, and
  /// for the PIN a desktop unlocks them with. Null only in isolated settings
  /// tests, which then refuse an export containing them.
  final HiddenNotesGate? hiddenNotes;

  /// The tags Settings › Notes › Tags orders and changes, as the window
  /// lists them.
  final TagStore? tags;
  final List<TagEntry> Function()? listedTags;
  final UpdateChecker? updates;

  /// Whether the App Store or Google Play has a newer version, and what each
  /// version brought. A phone's [updates]: null on a computer.
  final StoreUpdates? storeUpdates;
  final DesktopIntegration? desktopIntegration;

  /// The pane to open on, when something outside sent the user here to do one
  /// thing. Null starts where settings always starts.
  final SettingsSection? section;

  /// Kapy AI's chats, models and accounts, for its two groups in Kapy AI.
  /// Null, or the feature not built in, leaves both out.
  final KapyAi? kapyAi;

  /// What names new notes, for its row in Typing and calculations. Null
  /// leaves the row out.
  final NoteNamer? namer;

  /// The row [section] opens scrolled to and lit, by its key: "Manage
  /// accounts…" in Kapy AI lands on Your accounts.
  final String? reveal;

  /// The page one level into [section] that holds [reveal], as a search
  /// result names it: Sign-in and security, or General's Advanced… sheet.
  final String? page;

  /// Where Sharing opens, when [section] is Sharing: one person's page, or
  /// Share with someone.
  final SharingStart? sharingStart;

  /// Opens a note once settings has closed, for Sharing's Open. Null leaves
  /// Open out.
  final ValueChanged<String>? onOpenNote;

  /// Opens a note with its Share once settings has closed, for a row in
  /// Pages you share. Null leaves the rows unpressable.
  final ValueChanged<String>? onShareNote;

  /// Opens Import, which needs the window's stores and folders.
  final VoidCallback? onImportNotes;

  /// Asks for the first-run steps again, to play once settings, which Replay
  /// intro closes, has gone. Null leaves Replay intro out.
  final VoidCallback? onReplayIntro;

  /// Why whatever sent the user here did so — "Sign in first to share this
  /// note" — said as a toast once this is on screen. Raised here rather than
  /// by the caller: on Windows this opens only after the window has widened,
  /// and a toast shown before it would be drawn underneath.
  final String? notice;

  /// Set by the ⌘K menu, which only borrows what settings can find. This then
  /// builds nothing and does none of the loading an open settings does, and
  /// hands over the search index, read live, so the menu finds exactly what
  /// settings search finds.
  final ValueChanged<SettingsIndex>? onIndex;

  /// Present as the phone sheet — a list of categories you push through —
  /// instead of the rail dialog. Set by [showSettings]. Both shapes are the
  /// same widget so that a new section still only has to be written once.
  final bool asSheet;

  @override
  State<SettingsDialog> createState() => _SettingsDialogState();
}

/// One setting: the row a page draws, and the entry a search finds.
///
/// Written once so the two cannot drift apart, and so whether it has moved
/// off its default, and how to put it back, is decided in one place too.
class _Setting {
  const _Setting(
    this.id,
    this.title, {
    this.subtitle,
    this.about,
    this.keywords = const [],
    this.value,
    this.reset,
    this.control,
    this.wide = false,
    this.onTap,
    this.destructive = false,
    this.row,
  });

  /// The row's key, and how a search result finds it.
  final String id;
  final String title;
  final String? subtitle;

  /// What a search result says about it, where the row itself says nothing
  /// more than its name. Defaults to [subtitle].
  final String? about;

  /// The other words people use for it: "dark mode" for Light or dark, and
  /// every name it had before.
  final List<String> keywords;

  /// What it is set to, in a word, for a search result.
  final String? value;

  /// Puts it back to its default, and so marks it as moved off it. Null
  /// while it is at its default.
  final VoidCallback? reset;
  final Widget? control;
  final bool wide;
  final VoidCallback? onTap;
  final bool destructive;

  /// A row of its own making, for the few that are more than words and a
  /// control: a switch, which flips from anywhere on it, or an update.
  final Widget? row;

  String? get description => about ?? subtitle;

  Widget build() => KeyedSubtree(
    key: ValueKey(id),
    child:
        row ??
        SettingsRow(
          title: title,
          subtitle: subtitle,
          trailing: control,
          wide: wide,
          onTap: onTap,
          destructive: destructive,
          onReset: reset,
        ),
  );
}

/// A heading, the card of settings under it, and what is said below it.
class _Group {
  const _Group(
    this.title,
    this.settings, {
    this.action,
    this.note,
    this.lead,
    this.leadSetting,
    this.after = const [],
  });

  /// Null for a card that needs no heading over it.
  final String? title;
  final List<_Setting> settings;

  /// What sits at the heading's end: New tag.
  final Widget? action;

  /// The footer: one sentence on what the group is for.
  final String? note;

  /// What sits above the card: Notes' live preview.
  final Widget? lead;
  final _Setting? leadSetting;

  /// What is said under the card besides [note]: a link, an error.
  final List<Widget> after;
}

/// The shortcut a row is recording, and — when the keys pressed already
/// belong to another — the swap waiting for Return.
typedef _ShortcutSwap = ({
  ShortcutAction action,
  ShortcutBinding binding,
  ShortcutAction holder,
});

class _SettingsDialogState extends State<SettingsDialog>
    with SingleTickerProviderStateMixin {
  /// Narrower than this, the sidebar and the pane take turns. Windows
  /// borrows enough host-window width before opening, and always keeps the
  /// section rail visible while that resize reaches Flutter.
  static const double _railBreakpoint = 560;
  static const double _dialogWidth = 940;
  static const double _dialogHeight = 860;
  static const double _sidebarWidth = 220;

  /// What this device can hear and translate into; null hides the card.
  LiveLanguages? _liveLanguages;
  ({LivePairStatus status, int? bytes})? _livePair;
  bool _liveBusy = false;
  bool _liveDenied = false;
  String? _liveNote;

  String? _shortcutError;
  String? _loginItemError;

  /// The iPhone hardware id, once the Shortcuts page has asked. Null until
  /// then, and when this is not an iPhone or the read fails.
  String? _iphoneMachine;
  bool _iphoneMachineAsked = false;
  bool _iphoneMachineDone = false;

  void _askIphoneMachine() {
    if (_iphoneMachineAsked) return;
    _iphoneMachineAsked = true;
    final override = AppPlatform.testingIphoneMachine;
    if (override != null) {
      _iphoneMachine = override.isEmpty ? null : override;
      _iphoneMachineDone = true;
      return;
    }
    if (!AppPlatform.isHostIOS) {
      _iphoneMachineDone = true;
      return;
    }
    unawaited(_readIphoneMachine());
  }

  Future<void> _readIphoneMachine() async {
    final machine = await readIphoneMachine();
    if (!mounted) return;
    setState(() {
      _iphoneMachine = machine;
      _iphoneMachineDone = true;
    });
  }

  /// Whether Notes › Tags is showing the field for a new tag.
  bool _creatingTag = false;
  SettingsSection _section = SettingsSection.general;

  /// The page one level in that the section is showing, such as Account &
  /// sync's Sign-in and security, or null for the section itself.
  String? _subpage;

  /// Where Sharing was asked to open, until it has.
  late SharingStart? _sharingStart = widget.sharingStart;

  /// Where ‹ and › go: every section and page visited, oldest first.
  final List<(SettingsSection, String?)> _history = [];
  int _historyAt = -1;

  /// Which section the sheet has pushed, or null while it is showing the
  /// list of sections. Kept apart from [_section] because the dialog always
  /// has one selected and the sheet deliberately starts with none.
  SettingsSection? _sheetSection;

  /// Whether a dialog too narrow for the sidebar beside the pane shows the
  /// sidebar, rather than [_section].
  bool _atSections = true;
  final GlobalKey<NavigatorState> _sheetNavigator = GlobalKey<NavigatorState>();
  final ScrollController _scrollController = ScrollController();

  final TextEditingController _search = TextEditingController();
  final FocusNode _searchFocus = FocusNode(debugLabel: 'settings-search');

  /// What the search field says, trimmed. Empty while not searching.
  String _query = '';

  /// The result Return opens, moved with the arrow keys.
  int _resultIndex = 0;

  /// The dialog's scrolling pane, searched for the row a result points at.
  final GlobalKey _paneKey = GlobalKey();

  /// The row a result has just led to, and the light that finds it for the
  /// eye. See [SettingsFlashLayer].
  final ValueNotifier<RenderBox?> _flashTarget = ValueNotifier<RenderBox?>(
    null,
  );
  late final AnimationController _flash = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1600),
  );

  /// The shortcuts pane's own filter: a name, or the keys somebody remembers.
  final TextEditingController _shortcutFilter = TextEditingController();
  final FocusNode _shortcutFilterFocus = FocusNode(
    debugLabel: 'shortcut-filter',
  );

  /// Where keys go while a shortcut row is listening for new ones. Asked for
  /// outright, because the search field already holds focus when settings
  /// opens and an autofocus would defer to it.
  final FocusNode _recordingFocus = FocusNode(debugLabel: 'shortcut-recording');

  /// Whether the next chord pressed fills [_shortcutFilter] rather than
  /// being typed into it.
  bool _pressingKeys = false;

  /// The shortcut a row is listening for, and a clash it is waiting to swap.
  ShortcutAction? _recording;
  _ShortcutSwap? _swap;
  String? _recordError;

  /// Where each permission stands, read as this opens and again whenever
  /// the app comes back to the front, which is when System Settings may
  /// have changed one.
  Map<AppPermission, PermissionState> _permissions = const {};
  AppLifecycleListener? _lifecycle;

  /// Whether this device unlocks Hidden Notes with a PIN of its own, which
  /// is the only case a PIN can be changed. Asked once, as this opens.
  bool _usesPin = false;

  bool get _searching => _query.isNotEmpty;

  /// The version this build is, for the foot of the sheet's list and its
  /// What's new. Empty until it has been read, and on a computer, whose
  /// updater names it instead.
  String _version = '';

  @override
  void initState() {
    super.initState();
    if (widget.onIndex case final lend?) {
      lend(_searchIndex);
      return;
    }
    _search.addListener(_onSearchChanged);
    _shortcutFilter.addListener(() => setState(() {}));
    _wasLinkable = _linkable;
    widget.account?.addListener(_onAccountState);
    if (widget.asSheet) unawaited(_readVersion());
    // The store is asked here rather than on About & updates, so the list can
    // mark that row before it is opened. At most once a day, inside.
    unawaited(widget.storeUpdates?.check());
    if (!widget.asSheet) HardwareKeyboard.instance.addHandler(_onFindKey);
    _shortcutError = widget.desktopIntegration?.registrationError;
    _loadSpeechState();
    _readPermissions();
    _lifecycle = AppLifecycleListener(onResume: _readPermissions);
    // After the frame: refreshing notifies at once, and the account's face
    // behind the dialog listens for Pro's crown.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(widget.account?.billing?.refresh());
    });
    unawaited(widget.namer?.check());
    // The only disk read this dialog does, and only in a build that offers
    // models: a handful of `stat` calls to see which are already here.
    unawaited(widget.localModels?.refresh());
    _loadDeviceSummaryState();
    _loadDeviceTranscriptState();
    _loadLiveTranslation();
    unawaited(
      DeviceMemory().total().then((bytes) {
        if (mounted && bytes != null) {
          setState(() => _deviceMemoryBytes = bytes);
        }
      }),
    );
    unawaited(
      widget.hiddenNotes?.usesPin().then((value) {
        if (mounted) setState(() => _usesPin = value);
      }),
    );
    // System Settings and the Task Manager can both drop the login item
    // without telling the app, so the switch is re-read every time this opens
    // rather than trusted from launch.
    final integration = widget.desktopIntegration;
    if (integration != null) {
      unawaited(
        integration.refreshLoginItem().then((_) {
          if (mounted) setState(() {});
        }),
      );
    }
    // The gear that opened this is badged when a release is waiting, so open
    // on the pane that badge is about rather than making it be hunted for.
    if (widget.updates?.hasUpdate ?? false) {
      _section = SettingsSection.about;
      _sheetSection = SettingsSection.about;
      _atSections = false;
    }
    // An explicit destination wins over both: whoever asked for this pane knew
    // what the user was trying to do.
    final wanted = widget.section;
    if (wanted != null && _isAvailable(wanted)) {
      _section = wanted;
      _sheetSection = wanted;
      _atSections = false;
      final page = widget.page;
      if (page == _advancedPage) {
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => unawaited(_showAdvanced()),
        );
      } else if (page != null) {
        _subpage = page;
      }
      if (widget.reveal case final reveal?) {
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => unawaited(_reveal(ValueKey<String>(reveal))),
        );
      }
    }
    _history.add((_section, _subpage));
    _historyAt = 0;
    if (!widget.asSheet && _section == SettingsSection.about) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => widget.layoutPrefs.dismissWhatsNew(
          widget.updates?.currentVersion ?? '',
        ),
      );
    }
    final notice = widget.notice;
    if (notice != null) {
      // After the first frame, so the toast goes above this, not under it.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) Toast.show(context, notice, icon: KapyIcons.infoOutlined);
      });
    }
  }

  @override
  void dispose() {
    widget.account?.removeListener(_onAccountState);
    _lifecycle?.dispose();
    if (!widget.asSheet) HardwareKeyboard.instance.removeHandler(_onFindKey);
    _search.dispose();
    _searchFocus.dispose();
    _shortcutFilter.dispose();
    _shortcutFilterFocus.dispose();
    _recordingFocus.dispose();
    _flash.dispose();
    _flashTarget.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _exportNotes() async {
    if (widget.notes.hiddenNotes.isNotEmpty) {
      final gate = widget.hiddenNotes;
      if (gate == null) {
        await showDialog<void>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Hidden Notes'),
            content: const Text(
              'Unlock Hidden Notes before exporting all notes.',
            ),
            actions: [
              FilledButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('OK'),
              ),
            ],
          ),
        );
        return;
      }
      if (!await gate.unlock(context) || !mounted) return;
    }
    if (!mounted) return;
    await runExport(context, widget.notes);
  }

  void _onSearchChanged() {
    final query = _search.text.trim();
    if (query == _query) return;
    final wasSearching = _searching;
    setState(() {
      _query = query;
      _resultIndex = 0;
    });
    // Results and a pane share the scroll; whichever takes over starts at
    // the top rather than wherever the other was left.
    if (wasSearching != _searching && _scrollController.hasClients) {
      _scrollController.jumpTo(0);
    }
  }

  /// ⌘F or Ctrl+F, from anywhere in the dialog, goes to the search field —
  /// the same chord that finds things everywhere else — and so does "/"
  /// while nothing is being typed. Only while this is the route on top, and
  /// never while a shortcut row is listening for keys of its own.
  bool _onFindKey(KeyEvent event) {
    if (event is! KeyDownEvent || _recording != null || _pressingKeys) {
      return false;
    }
    if (!mounted || !(ModalRoute.of(context)?.isCurrent ?? true)) return false;
    final keyboard = HardwareKeyboard.instance;
    final slash =
        event.logicalKey == LogicalKeyboardKey.slash &&
        !keyboard.isMetaPressed &&
        !keyboard.isControlPressed &&
        !keyboard.isAltPressed &&
        FocusManager.instance.primaryFocus?.context
                ?.findAncestorWidgetOfExactType<EditableText>() ==
            null;
    final chord =
        event.logicalKey == LogicalKeyboardKey.keyF &&
        (AppPlatform.isMacOS
            ? keyboard.isMetaPressed && !keyboard.isControlPressed
            : keyboard.isControlPressed && !keyboard.isMetaPressed) &&
        !keyboard.isAltPressed &&
        !keyboard.isShiftPressed;
    if (!slash && !chord) return false;
    _searchFocus.requestFocus();
    _search.selection = TextSelection(
      baseOffset: 0,
      extentOffset: _search.text.length,
    );
    return true;
  }

  /// A section appears only where its subject does: keys are a desktop
  /// idea, phone shortcuts are a phone's, and the apps that connect to a
  /// computer are a desktop's too, though a phone lists the assistants on
  /// the web; calendars need the app's calendars; updates need the checker
  /// or a store; the account needs a server; Kapy AI needs a build that
  /// carries it.
  bool _isAvailable(SettingsSection section) => switch (section) {
    SettingsSection.shortcuts => AppPlatform.isDesktop,
    SettingsSection.phoneShortcuts => AppPlatform.isMobile,
    SettingsSection.connectedApps =>
      AppPlatform.isDesktop ||
          context.getInheritedWidgetOfExactType<McpScope>() != null,
    SettingsSection.calendars => CalendarScope.peek(context) != null,
    SettingsSection.about =>
      widget.updates != null || widget.storeUpdates != null,
    SettingsSection.account ||
    SettingsSection.sharing => widget.account != null,
    SettingsSection.linkDevice => _linkable,
    SettingsSection.kapyAi => _kapyAi != null,
    SettingsSection.voice => widget.voicePrefs != null,
    SettingsSection.meetings => widget.meetingPrefs != null,
    SettingsSection.general ||
    SettingsSection.appearance ||
    SettingsSection.notes ||
    SettingsSection.privacy => true,
  };

  /// Link a device shows on a device that's signed in, in a build that links.
  bool get _linkable {
    final account = widget.account;
    if (account?.links == null) return false;
    final state = account!.state;
    return state != AccountState.signedOut && state != AccountState.restoring;
  }

  bool? _wasLinkable;

  /// Signing in or out adds or takes away Link a device.
  void _onAccountState() {
    final linkable = _linkable;
    if (linkable == _wasLinkable) return;
    _wasLinkable = linkable;
    if (!linkable && _section == SettingsSection.linkDevice) {
      _section = SettingsSection.general;
    }
    if (!linkable && _sheetSection == SettingsSection.linkDevice) {
      _sheetSection = null;
    }
    if (mounted) setState(() {});
  }

  List<SettingsSection> get _sections =>
      SettingsSection.values.where(_isAvailable).toList();

  /// What the device summariser could do here. Null until the answer
  /// arrives, which takes a platform call and is not worth a spinner.
  SummarizerReadiness? _deviceSummaryState;
  TranscriberReadiness? _deviceTranscriptState;

  /// This device's RAM, or null where the platform will not say. Read once,
  /// and only to decide whether a model is worth offering at all.
  int? _deviceMemoryBytes;

  SpeechConsentStatus? _speechConsent;
  bool _speechBusy = false;
  String? _speechError;

  /// Asks the server what this account agreed to.
  ///
  /// Consent lives on the server rather than in a local flag so that a second
  /// device shows the same answer, and so withdrawing it actually stops jobs
  /// rather than merely hiding a choice.

  /// setState, for the section parts, which are extensions of this state.
  void _update(VoidCallback change) => setState(change);

  // ---------------------------------------------------------------------------
  // The settings themselves

  /// A switch. [about] is what a search result says of it, since the row is
  /// one line; [keys] is the shortcut that does the same, said at its end.
  /// [byDefault] gives it ↺ while it's off its default. Leave it out for a
  /// choice about what leaves the device, so turning sharing off never looks
  /// like something to put right.
  _Setting _toggle(
    String id,
    String title,
    String? about, {
    String? subtitle,
    required bool value,
    required ValueChanged<bool>? onChanged,
    bool? byDefault,
    String? keys,
    List<String> keywords = const [],
  }) {
    final reset = byDefault != null && value != byDefault && onChanged != null
        ? () => onChanged(byDefault)
        : null;
    return _Setting(
      id,
      title,
      subtitle: subtitle,
      about: about,
      keywords: keywords,
      value: value ? 'On' : 'Off',
      reset: reset,
      row: SettingsToggleRow(
        title: title,
        subtitle: subtitle,
        value: value,
        onChanged: onChanged,
        keys: keys,
        onReset: reset,
      ),
    );
  }

  /// What puts a setting at [value] back to [byDefault], or null while it
  /// is there already.
  VoidCallback? _resetTo<T>(T value, T byDefault, ValueSetter<T> set) =>
      value == byDefault ? null : () => set(byDefault);

  /// A row whose value opens a list to pick from: a pop-up button beside a
  /// pointer, the value and a chevron on a phone, where the whole row taps.
  _Setting _picker(
    String id,
    String title, {
    required String value,
    required VoidCallback onPressed,
    String? about,
    String? subtitle,
    String? hint,
    Widget? leading,
    VoidCallback? reset,
    List<String> keywords = const [],
    Key? buttonKey,
  }) {
    final touch = !AppPlatform.hasPointer;
    return _Setting(
      id,
      title,
      subtitle: subtitle,
      about: about,
      keywords: keywords,
      value: value,
      reset: reset,
      wide: !touch,
      onTap: touch ? onPressed : null,
      control: touch
          ? SettingsValue(value, key: buttonKey)
          : SettingsMenuButton(
              key: buttonKey,
              label: value,
              hint: hint,
              leading: leading,
              onPressed: onPressed,
            ),
    );
  }

  List<_Group> _groupsFor(SettingsSection section) => switch (section) {
    SettingsSection.general => _generalGroups(),
    SettingsSection.appearance => _appearanceGroups(),
    SettingsSection.notes => _notesGroups(),
    SettingsSection.voice => _voiceGroups(),
    SettingsSection.meetings => _meetingsGroups(),
    SettingsSection.kapyAi => _kapyAiGroups(),
    SettingsSection.shortcuts => _shortcutGroups(),
    SettingsSection.phoneShortcuts => _phoneShortcutGroups(),
    SettingsSection.privacy => _privacyGroups(),
    SettingsSection.about => _aboutGroups(),
    SettingsSection.connectedApps ||
    SettingsSection.calendars ||
    SettingsSection.account ||
    SettingsSection.sharing ||
    SettingsSection.linkDevice => const [],
  };

  /// The groups a page one level in holds, by its id, for search. Only
  /// Account & sync has one that is built from settings.
  List<_Group> _subpageGroups(SettingsSection section, String page) =>
      switch (section) {
        SettingsSection.account => _accountSubpageGroups(page),
        _ => const [],
      };

  List<Widget> _fromGroups(List<_Group> groups) => [
    for (final group in groups) ...[
      if (group != groups.first) SizedBox(height: SettingsMetrics.groupGap),
      if (group.title case final title?)
        SettingsLabel(title, action: group.action),
      if (group.leadSetting?.build() ?? group.lead case final lead?) ...[
        lead,
        const SizedBox(height: 12),
      ],
      if (group.settings.isNotEmpty)
        SettingsGroup(
          children: [for (final setting in group.settings) setting.build()],
        ),
      if (group.note case final note?) SettingsNote(note),
      ...group.after,
    ],
  ];

  List<Widget> _paneFor(SettingsSection section) => switch (section) {
    SettingsSection.shortcuts => _shortcutsPane(),
    SettingsSection.connectedApps => _connectedAppsPane(),
    SettingsSection.calendars => _calendarsPane(),
    SettingsSection.account => _accountPane(),
    SettingsSection.sharing => _sharingPane(),
    SettingsSection.linkDevice => [
      LinkDevicePane(
        account: widget.account!,
        onUnlock: () => _showSection(SettingsSection.account),
      ),
    ],
    SettingsSection.about => _aboutPane(),
    _ => _fromGroups(_groupsFor(section)),
  };

  /// A page one level into [section]: its title and what it shows.
  ({String title, List<Widget> children})? _subpageFor(
    SettingsSection section,
    String page,
  ) => switch (section) {
    SettingsSection.account => _accountSubpage(page),
    SettingsSection.sharing => _sharingSubpage(page),
    SettingsSection.about => _aboutSubpage(page),
    _ => null,
  };

  Future<void> _readVersion() async {
    try {
      final info = await PackageInfo.fromPlatform();
      if (mounted) setState(() => _version = info.version);
    } catch (_) {
      // No version to name, so no line for it and no What's new.
    }
  }

  void _openSheetSection(SettingsSection section) {
    // A phone opens straight to the camera, a page of its own.
    if (section == SettingsSection.linkDevice) {
      unawaited(
        openLinkOnPhone(
          context,
          account: widget.account!,
          onUnlock: () => _openSheetSection(SettingsSection.account),
        ),
      );
      return;
    }
    // What's new is a row in About, so going there is seeing the pointer.
    if (section == SettingsSection.about) {
      widget.layoutPrefs.dismissWhatsNew(_version);
    }
    setState(() => _sheetSection = section);
  }

  /// Leaves settings for a note shared from or to this account.
  void _openNote(String id) {
    Navigator.of(context).pop();
    widget.onOpenNote?.call(id);
  }

  /// Leaves settings for a note with its Share open.
  void _shareNote(String id) {
    Navigator.of(context).pop();
    widget.onShareNote?.call(id);
  }

  /// The plan, in Account & sync, from sharing's Pro line.
  void _showPlan() {
    if (widget.asSheet) {
      _openSheetSection(SettingsSection.account);
    } else {
      _showSection(SettingsSection.account);
    }
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => unawaited(_reveal(const ValueKey<String>('plan-current'))),
    );
  }

  /// Back to the list of categories, whether that came from the button, the
  /// system back gesture, or a swipe from the edge.
  void _closeSheetSection() {
    if (_sheetSection != null) {
      setState(() {
        _sheetSection = null;
        _subpage = null;
      });
    }
  }

  /// Shows [section], or the page [subpage] one level into it, as a new
  /// step in the history ‹ and › walk.
  void _showSection(SettingsSection section, {String? subpage}) {
    if (_atSections) setState(() => _atSections = false);
    if (section == _section && subpage == _subpage) return;
    setState(() {
      _history.removeRange(_historyAt + 1, _history.length);
      _history.add((section, subpage));
      _historyAt = _history.length - 1;
      _go(section, subpage);
    });
    // A page not seen yet starts at its top, not wherever the last was.
    if (_scrollController.hasClients) _scrollController.jumpTo(0);
  }

  void _go(SettingsSection section, String? subpage) {
    if (section == SettingsSection.about) {
      widget.layoutPrefs.dismissWhatsNew(widget.updates?.currentVersion ?? '');
    }
    _section = section;
    _subpage = subpage;
    _recording = null;
    _swap = null;
  }

  /// Opens the page [id] one level into the section on show.
  void _openSubpage(String id) {
    if (widget.asSheet) {
      setState(() => _subpage = id);
    } else {
      _showSection(_section, subpage: id);
    }
  }

  /// Out of the page one level in, to its section.
  void _closeSubpage() {
    if (_subpage == null) return;
    if (widget.asSheet) {
      setState(() => _subpage = null);
    } else {
      _showSection(_section);
    }
  }

  bool get _canGoBack => _searching || _historyAt > 0;
  bool get _canGoForward => !_searching && _historyAt < _history.length - 1;

  /// ‹ and ›, a swipe, or the mouse's Back and Forward: through the
  /// sections and pages visited. Back from search results leaves the search
  /// for the page it was opened over.
  bool _stepSections(BackForwardStep step) {
    if (_searching) {
      if (step == BackForwardStep.forward) return false;
      _search.clear();
      return true;
    }
    final next = _historyAt + (step == BackForwardStep.back ? -1 : 1);
    if (next < 0 || next >= _history.length) return false;
    final (section, subpage) = _history[next];
    setState(() {
      _historyAt = next;
      _go(section, subpage);
    });
    if (_scrollController.hasClients) _scrollController.jumpTo(0);
    return true;
  }

  /// A section chosen from the sidebar while results are showing is a
  /// change of mind about searching, so the search goes with it.
  void _selectFromRail(SettingsSection section) {
    _search.clear();
    _showSection(section);
  }

  /// Where a search result goes: its category, scrolled to its row, with the
  /// row lit for a moment so the eye does not have to hunt for it again.
  ///
  /// The search goes, because the pane it led to is now the thing on screen.
  /// A phone's sheet has no search of its own: Search on Home finds settings
  /// and opens the sheet on the one it found.
  void _openContact() {
    unawaited(
      showContactForm(context, account: widget.account, version: _version),
    );
  }

  void _openResult(SettingsSearchEntry<SettingsSection> entry) {
    if (entry.elsewhere != null) return;
    if (entry.target == contactUsTarget) {
      _openContact();
      return;
    }
    _search.clear();
    // General's Advanced… is a sheet over the page rather than a page.
    if (entry.page == _advancedPage) {
      _showSection(entry.section);
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => unawaited(_showAdvanced()),
      );
      return;
    }
    if (widget.asSheet) {
      _openSheetSection(entry.section);
      setState(() => _subpage = entry.page);
    } else {
      _showSection(entry.section, subpage: entry.page);
    }
    final target = entry.target;
    if (target == null) return;
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => unawaited(_reveal(ValueKey<String>(target))),
    );
  }

  List<SettingsSearchEntry<SettingsSection>> get _results =>
      searchSettings(_searchIndex(), _query);

  void _openMarkedResult() {
    final results = _results;
    if (results.isEmpty) return;
    _openResult(results[_resultIndex.clamp(0, results.length - 1)]);
  }

  void _moveResult(int delta) {
    final count = _results.length;
    if (count == 0) return;
    setState(() => _resultIndex = (_resultIndex + delta).clamp(0, count - 1));
  }

  Future<void> _reveal(Key target) async {
    if (!mounted) return;
    final root = widget.asSheet
        ? _sheetNavigator.currentContext
        : _paneKey.currentContext;
    final row = _findKeyed(root, target);
    // A row that only some states of a pane draw — an account row while
    // signed out — leaves the category open at its top, which is the next
    // best place to have been sent.
    if (row == null) return;
    await Scrollable.ensureVisible(
      row,
      alignment: 0.2,
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
    );
    if (!mounted || !row.mounted) return;
    final box = row.renderObject;
    if (box is! RenderBox || !box.attached) return;
    _flashTarget.value = box;
    unawaited(_flash.forward(from: 0));
  }

  /// The element under [root] whose widget carries [key]: the same search a
  /// test's find.byKey does, done once, on a tap.
  static Element? _findKeyed(BuildContext? root, Key key) {
    if (root is! Element) return null;
    Element? found;
    void visit(Element element) {
      if (found != null) return;
      if (element.widget.key == key) {
        found = element;
        return;
      }
      element.visitChildElements(visit);
    }

    root.visitChildElements(visit);
    return found;
  }

  /// The search field, at the head of the dialog's rail or its single column.
  Widget _searchField({required bool autofocus}) => SettingsSearchField(
    controller: _search,
    focusNode: _searchFocus,
    autofocus: autofocus,
    onSubmitted: _openMarkedResult,
    onMove: _moveResult,
  );

  Widget _searchResults() => SettingsSearchResults<SettingsSection>(
    key: const ValueKey('settings-search-results'),
    query: _query,
    results: _results,
    marked: _resultIndex,
    onOpen: _openResult,
    iconFor: (section) => SettingsIcon(
      section,
      size: AppPlatform.hasPointer ? 16 : 20,
      extent: AppPlatform.hasPointer ? 16 : 22,
    ),
  );

  // ---------------------------------------------------------------------------
  // Shortcuts

  /// Hands [changes] to the OS first, where a system-wide chord has to be
  /// given back before the preference forgets which one it was, then keeps
  /// them. Nothing is kept unless everything is.
  Future<bool> _applyShortcuts(
    Map<ShortcutAction, ShortcutBinding?> changes,
  ) async {
    final integration = widget.desktopIntegration;
    final global = changes.keys.where((action) => action.isGlobal).toList();
    if (integration != null && global.isNotEmpty) {
      final progress = Toast.showProgress(context, 'Updating shortcut…');
      final done = <ShortcutAction>[];
      for (final action in global) {
        final error = await integration.trySystemShortcut(
          action,
          changes[action],
        );
        if (error == null) {
          done.add(action);
          continue;
        }
        for (final undo in done) {
          await integration.trySystemShortcut(
            undo,
            widget.shortcuts.bindingFor(undo),
          );
        }
        if (mounted) setState(() => _shortcutError = error);
        progress.error(error);
        return false;
      }
      progress.success('Shortcut updated');
    }
    for (final MapEntry(key: action, value: binding) in changes.entries) {
      if (binding == null) {
        widget.shortcuts.clear(action);
      } else {
        widget.shortcuts.update(action, binding);
      }
    }
    if (mounted) setState(() => _shortcutError = null);
    return true;
  }

  void _startRecording(ShortcutAction action) {
    setState(() {
      _recording = action;
      _swap = null;
      _recordError = null;
    });
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _recordingFocus.requestFocus(),
    );
  }

  void _stopRecording() => setState(() {
    _recording = null;
    _swap = null;
    _recordError = null;
  });

  /// Keys pressed while a row is listening. Escape lets go, Backspace on its
  /// own takes the shortcut away — what the same key does in macOS's own
  /// shortcut editor — and a chord that belongs to something else waits for
  /// Return to swap the two.
  KeyEventResult _onRecordingKey(FocusNode node, KeyEvent event) {
    final action = _recording;
    if (action == null) return KeyEventResult.ignored;
    if (event is! KeyDownEvent) return KeyEventResult.handled;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.escape) {
      _stopRecording();
      return KeyEventResult.handled;
    }
    final swap = _swap;
    if (swap != null &&
        (key == LogicalKeyboardKey.enter ||
            key == LogicalKeyboardKey.numpadEnter)) {
      _stopRecording();
      unawaited(
        _applyShortcuts({
          swap.holder: widget.shortcuts.bindingFor(swap.action),
          swap.action: swap.binding,
        }),
      );
      return KeyEventResult.handled;
    }
    final binding = _chordFrom(event);
    if (binding == null) return KeyEventResult.handled;
    if (!binding.hasModifier) {
      if (key == LogicalKeyboardKey.backspace ||
          key == LogicalKeyboardKey.delete) {
        _stopRecording();
        unawaited(_applyShortcuts({action: null}));
        return KeyEventResult.handled;
      }
      setState(() {
        _swap = null;
        _recordError = AppPlatform.isMacOS
            ? 'Include Command, Control, Option or Shift.'
            : AppPlatform.isLinux
            ? 'Include Ctrl, Alt, Shift or Super.'
            : 'Include Ctrl, Alt, Shift or Windows.';
      });
      return KeyEventResult.handled;
    }
    if (binding == widget.shortcuts.bindingFor(action)) {
      _stopRecording();
      return KeyEventResult.handled;
    }
    final holder = widget.shortcuts.conflictFor(action, binding);
    if (holder != null) {
      setState(() {
        _swap = (action: action, binding: binding, holder: holder);
        _recordError = null;
      });
      return KeyEventResult.handled;
    }
    _stopRecording();
    unawaited(_applyShortcuts({action: binding}));
    return KeyEventResult.handled;
  }

  /// The chord [event] makes with the modifiers held, or null for a lone
  /// modifier, which only starts one.
  static ShortcutBinding? _chordFrom(KeyEvent event) {
    if (_modifierKeys.contains(event.logicalKey)) return null;
    final keyboard = HardwareKeyboard.instance;
    return ShortcutBinding(
      logicalKey: event.logicalKey,
      physicalKey: event.physicalKey,
      meta: keyboard.isMetaPressed,
      control: keyboard.isControlPressed,
      alt: keyboard.isAltPressed,
      shift: keyboard.isShiftPressed,
    );
  }

  static final Set<LogicalKeyboardKey> _modifierKeys = {
    LogicalKeyboardKey.altLeft,
    LogicalKeyboardKey.altRight,
    LogicalKeyboardKey.controlLeft,
    LogicalKeyboardKey.controlRight,
    LogicalKeyboardKey.metaLeft,
    LogicalKeyboardKey.metaRight,
    LogicalKeyboardKey.shiftLeft,
    LogicalKeyboardKey.shiftRight,
  };

  /// "Press keys": the next chord fills the filter with its name, so the
  /// shortcut somebody half remembers finds itself.
  KeyEventResult _onPressKeys(FocusNode node, KeyEvent event) {
    if (!_pressingKeys) return KeyEventResult.ignored;
    if (event is! KeyDownEvent) return KeyEventResult.handled;
    if (event.logicalKey == LogicalKeyboardKey.escape) {
      setState(() => _pressingKeys = false);
      return KeyEventResult.handled;
    }
    final binding = _chordFrom(event);
    if (binding == null) return KeyEventResult.handled;
    setState(() => _pressingKeys = false);
    _shortcutFilter.text = binding.keycapLabel;
    return KeyEventResult.handled;
  }

  int get _changedShortcuts => ShortcutAction.values
      .where(
        (action) =>
            widget.shortcuts.bindingFor(action) !=
            ShortcutPrefs.defaultFor(action),
      )
      .length;

  Future<void> _restoreShortcutDefaults() async {
    final restore = await showSettingsConfirm(
      context,
      title: 'Restore all shortcuts?',
      body: 'Every shortcut goes back to the keys it came with.',
      action: 'Restore',
      destructive: false,
      actionKey: const ValueKey('restore-shortcuts-confirm'),
    );

    if (!restore || !mounted) return;
    final changes = {
      for (final action in ShortcutAction.values)
        if (widget.shortcuts.bindingFor(action) !=
            ShortcutPrefs.defaultFor(action))
          action: ShortcutPrefs.defaultFor(action),
    };
    if (await _applyShortcuts(changes) && mounted) {
      Toast.show(context, 'Shortcuts restored');
    }
  }

  /// Turning this on changes what the close button does, which is worth
  /// saying out loud once. The tray icon appearing is the only other notice
  /// the user gets, and it is easy to miss.
  void _setKeepRunning(bool value) {
    widget.layoutPrefs.keepRunningInBackground = value;
    if (!value) return;
    Toast.show(
      context,
      AppPlatform.isMacOS
          ? 'Kapy Notes now has a menu bar icon.'
          : 'Closing the window now keeps Kapy Notes in the tray.',
      icon: KapyIcons.checkRounded,
    );
  }

  Future<void> _setLoginItem(bool value) async {
    final integration = widget.desktopIntegration;
    if (integration == null) return;
    final progress = Toast.showProgress(
      context,
      value ? 'Adding to startup…' : 'Removing from startup…',
    );
    final error = await integration.setLoginItemEnabled(value);
    if (!mounted) {
      progress.dismiss();
      return;
    }
    setState(() => _loginItemError = error);
    if (error == null) {
      progress.success(value ? 'Opens at login' : 'Removed from startup');
    } else {
      progress.error(error);
    }
  }

  Future<void> _chooseTimeZone() async {
    final selected = await showDialog<String>(
      context: context,
      builder: (context) => _TimeZonePickerDialog(
        // Normalized here, where the table is parsed anyway to list the
        // zones: an id it does not know reads as following the device.
        selectedId: AppTimeZones.normalize(widget.layoutPrefs.timeZoneId),
      ),
    );
    if (!mounted || selected == null) return;
    widget.layoutPrefs.timeZoneId = selected.isEmpty ? null : selected;
  }

  Future<void> _chooseDefaultNote() async {
    final selected = await showDialog<String>(
      context: context,
      builder: (context) => _DefaultNotePickerDialog(
        notes: widget.notes.notes,
        selectedId: widget.layoutPrefs.defaultNoteId,
      ),
    );
    if (!mounted || selected == null) return;
    widget.layoutPrefs.defaultNoteId = selected.isEmpty ? null : selected;
  }

  Future<void> _chooseNightTheme() async {
    final prefs = widget.layoutPrefs;
    final chosen = await showDialog<AppTheme>(
      context: context,
      builder: (context) => ListPickerDialog<AppTheme>(
        title: 'Night theme',
        options: AppTheme.values,
        selected: prefs.nightTheme.theme,
        label: (theme) => theme.label,
        keyFor: (theme) => 'night-theme-${theme.name}',
        leading: (theme) => ThemeSwatch(theme, size: 11),
      ),
    );
    if (chosen == null || !mounted) return;
    prefs.nightTheme = prefs.nightTheme.copyWith(theme: chosen);
  }

  /// The hour the night starts at, or the hour it ends at. False when
  /// nothing was chosen.
  Future<bool> _chooseNightHour({required bool start}) async {
    final prefs = widget.layoutPrefs;
    final night = prefs.nightTheme;
    final chosen = await showDialog<int>(
      context: context,
      builder: (context) => ListPickerDialog<int>(
        title: start ? 'Night starts at' : 'Night ends at',
        options: [for (var hour = 0; hour < 24; hour++) hour * 60],
        selected: start ? night.from : night.to,
        label: NightTheme.clock,
        keyFor: (minute) => 'night-hour-$minute',
      ),
    );
    if (chosen == null || !mounted) return false;
    final now = prefs.nightTheme;
    prefs.nightTheme = start
        ? now.copyWith(from: chosen)
        : now.copyWith(to: chosen);
    return true;
  }

  Future<void> _changePin() async {
    final gate = widget.hiddenNotes;
    if (gate == null) return;
    if (await gate.changePin(context) && mounted) {
      Toast.show(context, 'PIN changed', icon: KapyIcons.checkRounded);
    }
  }

  Future<void> _openRates() => _openLink(widget.rates.attributionUrl);

  /// The privacy page's section on what the usage count sends.
  Future<void> _openUsageDetails() =>
      _openLink(Uri.parse(kSiteBaseUrl).resolve('privacy#usage-counts'));

  Future<void> _openLink(Uri url) async {
    var opened = false;
    try {
      opened = await launchUrl(url, mode: LaunchMode.externalApplication);
    } catch (_) {
      opened = false;
    }
    if (opened || !mounted) return;
    Toast.show(
      context,
      'Could not open ${url.host}',
      icon: KapyIcons.errorOutlined,
      isError: true,
    );
  }

  String get _defaultNoteLabel {
    final id = widget.layoutPrefs.defaultNoteId;
    final note = id == null ? null : widget.notes.byId(id);
    return note == null || note.isArchived || note.isHidden || note.isTrashed
        ? 'Last opened note'
        : note.title;
  }

  /// A shortcut as a keycap prints it, here as in the menus: ⌘⌥⇧L on a Mac,
  /// Ctrl+Alt+Shift+L elsewhere.
  String _keys(ShortcutAction action) =>
      widget.shortcuts.hintFor(action)?.keycapLabel ?? '';

  // ---------------------------------------------------------------------------
  // The search

  SettingsSearchEntry<SettingsSection> _entry(
    SettingsSection section,
    String? group,
    _Setting setting, {
    String? page,
  }) => SettingsSearchEntry(
    section: section,
    sectionLabel: section.label,
    title: setting.title,
    icon: section.icon,
    target: setting.id,
    page: page,
    group: group,
    keywords: setting.keywords,
    description: setting.description,
    value: setting.value,
  );

  /// Everything a search can reach: every row of every page, read from the
  /// same settings the pages draw, so a row can never be on screen and not
  /// findable, or findable and gone. A test opens every entry and checks its
  /// row is there.
  List<SettingsSearchEntry<SettingsSection>> _searchIndex() {
    final sections = _sections;
    final results = _keys(ShortcutAction.toggleResults);
    return [
      // The sections themselves, for somebody who types the name of one.
      for (final section in sections)
        SettingsSearchEntry(
          section: section,
          sectionLabel: section.label,
          title: section.label,
          icon: section.icon,
          keywords: section.keywords,
          description: section.summary,
        ),
      for (final section in sections)
        for (final group
            in section == SettingsSection.shortcuts
                ? _shortcutGroups(filtered: false)
                : _groupsFor(section))
          for (final setting in [?group.leadSetting, ...group.settings])
            _entry(section, group.title, setting),
      if (AppPlatform.isDesktop)
        for (final group in _advancedGroups())
          for (final setting in group.settings)
            _entry(
              SettingsSection.general,
              'Advanced',
              setting,
              page: _advancedPage,
            ),
      if (sections.contains(SettingsSection.account))
        for (final group in _subpageGroups(
          SettingsSection.account,
          _securityPage,
        ))
          for (final setting in group.settings)
            _entry(
              SettingsSection.account,
              group.title ?? 'Sign-in and security',
              setting,
              page: _securityPage,
            ),
      if (sections.contains(SettingsSection.shortcuts))
        SettingsSearchEntry(
          section: SettingsSection.shortcuts,
          sectionLabel: SettingsSection.shortcuts.label,
          title: 'Restore all shortcuts',
          icon: SettingsSection.shortcuts.icon,
          target: 'restore-shortcut-defaults',
          keywords: const ['reset', 'defaults', 'keys', 'hotkeys'],
        ),
      if (sections.contains(SettingsSection.about))
        SettingsSearchEntry(
          section: SettingsSection.about,
          sectionLabel: SettingsSection.about.label,
          title: AppPlatform.isMobile ? "What's new" : 'Release notes',
          icon: SettingsSection.about.icon,
          target: 'changelog',
          keywords: const ['changelog', 'what’s new', 'versions', 'history'],
        ),
      if (sections.contains(SettingsSection.account))
        ..._accountSearchEntries(widget.account!),
      if (sections.contains(SettingsSection.sharing))
        ..._sharingSearchEntries(widget.account!),
      if (sections.contains(SettingsSection.connectedApps))
        ...mcpSearchEntries(McpScope.maybeOf(context)),
      if (CalendarScope.peek(context) case final calendars?
          when sections.contains(SettingsSection.calendars))
        ...calendarSearchEntries(calendars),
      // Not a section. sectionLabel must not be a section's name, or the
      // search test follows it into a pane that has no such row.
      SettingsSearchEntry(
        section: SettingsSection.general,
        sectionLabel: 'Settings',
        title: 'Contact us',
        icon: KapyIcons.mailOutlined,
        target: contactUsTarget,
        keywords: const [
          'contact',
          'bug',
          'report',
          'feedback',
          'help',
          'support',
          'email',
          'write',
        ],
        description: 'Write to us',
      ),
      // Settings that live where they are used. Found here, and said where.
      SettingsSearchEntry(
        section: SettingsSection.notes,
        sectionLabel: SettingsSection.notes.label,
        title: 'Calculation results',
        icon: SettingsSection.notes.icon,
        keywords: const ['answers', 'results column', 'show results', 'hide'],
        elsewhere: results.isEmpty
            ? 'Choose keys for Toggle results in Shortcuts'
            : 'Press $results on the page',
      ),
      if (sections.contains(SettingsSection.voice))
        SettingsSearchEntry(
          section: SettingsSection.voice,
          sectionLabel: SettingsSection.voice.label,
          title: 'Playback speed',
          icon: SettingsSection.voice.icon,
          keywords: const ['speed', 'faster', 'slower', 'play', 'voice note'],
          elsewhere: 'In a voice note’s player, which remembers it',
        ),
    ];
  }

  // ---------------------------------------------------------------------------
  // Layout

  @override
  Widget build(BuildContext context) => widget.onIndex != null
      ? const SizedBox.shrink()
      : ListenableBuilder(
          listenable: Listenable.merge([
            widget.layoutPrefs,
            widget.layoutPrefs.checkIn,
            widget.shortcuts,
            ?widget.voicePrefs,
            ?widget.meetingPrefs,
            ?widget.cloudAccess,
            ?widget.localModels,
            ?widget.updates,
            ?widget.storeUpdates,
            ?_kapyAi,
            ?widget.namer,
          ]),
          builder: (context, _) =>
              widget.asSheet ? _buildSheet(context) : _buildDialog(context),
        );

  Widget _buildDialog(BuildContext context) {
    final media = MediaQuery.sizeOf(context);
    final palette = context.palette;
    final dark = palette.brightness == Brightness.dark;
    // A fixed size keeps the dialog from resizing under the pointer as
    // sections of different lengths are chosen; a small window takes all but
    // a margin of itself, less above and below, where the margin left the
    // top of the page's filled New showing over the dialog.
    final width = math.min(_dialogWidth, media.width - 40);
    final height = math.min(_dialogHeight, media.height - 32);
    final paned = width >= _railBreakpoint;
    const corners = BorderRadius.all(Radius.circular(AppRadii.surface));

    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      shadowColor: Colors.transparent,
      elevation: 0,
      child: WindowButtonsCard(
        child: Container(
          key: const ValueKey('settings-dialog-content'),
          width: width,
          height: height,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: palette.sidebarBackground,
            borderRadius: corners,
            boxShadow: AppPlatform.hasPointer
                ? palette.desk.floating
                : [
                    BoxShadow(
                      color: dark
                          ? const Color(0x1AFFFFFF)
                          : const Color(0x24000000),
                      spreadRadius: 0.5,
                    ),
                    BoxShadow(
                      color: dark
                          ? const Color(0xA6000000)
                          : const Color(0x38000000),
                      offset: const Offset(0, 30),
                      blurRadius: 70,
                    ),
                  ],
          ),
          // Line heights here are the design's, which centre a line's leading
          // the way CSS does.
          child: InkLayer(
            child: DefaultTextHeightBehavior(
              textHeightBehavior: const TextHeightBehavior(
                leadingDistribution: TextLeadingDistribution.even,
              ),
              child: paned ? _buildPaned(context) : _buildNarrow(context),
            ),
          ),
        ),
      ),
    );
  }

  /// What the toolbar names: the results, a page one level in, or the
  /// section.
  String get _paneTitle {
    if (_searching) return 'Search';
    final page = _subpage;
    if (page != null) {
      if (_subpageFor(_section, page) case final subpage?) {
        return subpage.title;
      }
    }
    return _section.label;
  }

  /// What the pane shows under the toolbar.
  List<Widget> get _paneChildren {
    if (_searching) return [_searchResults()];
    final page = _subpage;
    if (page != null) {
      if (_subpageFor(_section, page) case final subpage?) {
        return subpage.children;
      }
    }
    return _paneFor(_section);
  }

  /// Search, your account, and the sections in four runs, or [body] in
  /// place of the sections.
  Widget _sidebar({required SettingsSection? selected, Widget? body}) {
    final updates = widget.updates;
    return _SettingsSidebar(
      search: _searchField(autofocus: widget.section == null),
      account: widget.account,
      wasSignedIn: widget.layoutPrefs.wasSignedIn,
      sections: _sections,
      selected: selected,
      matched: _searching
          ? {for (final entry in _results) entry.section}
          : null,
      counts: _sectionCounts,
      onSelect: _selectFromRail,
      onContact: _openContact,
      body: body,
      footer:
          updates != null &&
              widget.layoutPrefs.showWhatsNew(updates.currentVersion)
          ? _WhatsNewCard(
              version: updates.currentVersion,
              onOpen: () => _selectFromRail(SettingsSection.about),
              onHide: () =>
                  widget.layoutPrefs.dismissWhatsNew(updates.currentVersion),
            )
          : null,
    );
  }

  /// The sidebar beside the pane, as System Settings has it: search, your
  /// account, and the sections in four runs.
  Widget _buildPaned(BuildContext context) {
    final palette = context.palette;
    return BackForwardArea(
      onStep: _stepSections,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          FocusTraversalGroup(
            child: Container(
              width: _sidebarWidth,
              decoration: BoxDecoration(
                border: Border(
                  right: BorderSide(color: palette.paneEdge, width: 0.5),
                ),
              ),
              child: _sidebar(selected: _searching ? null : _section),
            ),
          ),
          Expanded(
            child: FocusTraversalGroup(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _SettingsToolbar(
                    title: _paneTitle,
                    onBack: _canGoBack
                        ? () => _stepSections(BackForwardStep.back)
                        : null,
                    onForward: _canGoForward
                        ? () => _stepSections(BackForwardStep.forward)
                        : null,
                  ),
                  Expanded(
                    child: BackForwardSlide(
                      child: _ScrollingPane(
                        key: _paneKey,
                        controller: _scrollController,
                        flashTarget: _flashTarget,
                        flash: _flash,
                        children: _paneChildren,
                      ),
                    ),
                  ),
                  if (_searching) const _SearchHints(),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// A window too narrow for the sidebar beside the pane: the sidebar fills
  /// the dialog, a section takes its place once picked, and ‹ goes back up,
  /// from a page to its section and from a section to the sidebar.
  Widget _buildNarrow(BuildContext context) {
    final sidebar = _atSections || _searching;
    return BackForwardArea(
      onStep: _stepNarrow,
      child: FocusTraversalGroup(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _SettingsToolbar(
              title: _searching
                  ? 'Search'
                  : sidebar
                  ? 'Settings'
                  : _paneTitle,
              onBack: () => _stepNarrow(BackForwardStep.back),
              onForward: null,
              back: _searching || !sidebar,
              forward: false,
            ),
            Expanded(
              child: sidebar
                  ? _sidebar(
                      selected: null,
                      body: _searching
                          ? _ScrollingPane(
                              key: _paneKey,
                              controller: _scrollController,
                              flashTarget: _flashTarget,
                              flash: _flash,
                              children: [_searchResults()],
                            )
                          : null,
                    )
                  : BackForwardSlide(
                      child: _ScrollingPane(
                        key: _paneKey,
                        controller: _scrollController,
                        flashTarget: _flashTarget,
                        flash: _flash,
                        children: _paneChildren,
                      ),
                    ),
            ),
            if (_searching) const _SearchHints(),
          ],
        ),
      ),
    );
  }

  /// ‹, a swipe, or the mouse's Back in the narrow dialog: out of the
  /// search, up from a page to its section, or from a section to the
  /// sidebar. There is nothing ahead to go forward to.
  bool _stepNarrow(BackForwardStep step) {
    if (step == BackForwardStep.forward) return false;
    if (_searching) {
      _search.clear();
      return true;
    }
    if (_atSections) return false;
    if (_subpage != null) {
      _closeSubpage();
      return true;
    }
    setState(() => _atSections = true);
    return true;
  }

  /// What needs the person in each section, which the list marks beside
  /// it: suggestions waiting in General, an update ready in About, a key
  /// Kapy AI can no longer use, and invitations in Sharing. Each is a row
  /// that wears the same mark inside, and goes once it's done.
  Map<SettingsSection, int> get _sectionCounts => {
    SettingsSection.general: _suggestions().length,
    if (_updateNeedsYou) SettingsSection.about: 1,
    if (_kapyAi?.accounts.any(kapyAccountNeedsYou) ?? false)
      SettingsSection.kapyAi: 1,
    SettingsSection.sharing: _waitingInvites,
  };

  /// An update waiting for its download or restart, or a new version in the
  /// store not yet looked at.
  bool get _updateNeedsYou {
    final updates = widget.updates;
    return (updates != null && _updateWaitsForYou(updates)) ||
        (widget.storeUpdates?.updateUnseen ?? false);
  }

  /// Invitations waiting for an answer. None on Free, where sharing waits
  /// for Pro and the sidebar shows no count; Pro's trial counts them as Pro.
  int get _waitingInvites {
    final account = widget.account;
    if (account == null) return 0;
    final billing = account.billing;
    if (billing?.entitlements != null && !billing!.hasPro) return 0;
    return account.sharing?.invites.length ?? 0;
  }

  /// The phone shape: a sheet that opens on its sections and pushes one at
  /// a time, then a page one level in, so a screen only ever holds what its
  /// title says.
  Widget _buildSheet(BuildContext context) {
    final media = MediaQuery.of(context);
    final palette = context.palette;
    // A card fills the room its route leaves it, whatever page it is on. The
    // sheet starts 10 below the top of the status bar's room, which leaves
    // enough of the note showing to remember what this is covering. A modal
    // sheet gets no top inset of its own, so the view's is read.
    final card = inTouchCard(context);
    final statusBar = MediaQueryData.fromView(View.of(context)).padding.top;
    final topGap = math.max(statusBar - 10, 24.0);
    // Sign-in is in here, so give a keyboard the bottom of the screen rather
    // than letting it cover the field being typed into.
    final keyboard = media.viewInsets.bottom;
    final section = _sheetSection;
    final page = _subpage;
    final subpage = section == null || page == null
        ? null
        : _subpageFor(section, page);
    final bottomInset = keyboard > 0 ? 0.0 : media.padding.bottom;

    return LayoutBuilder(
      builder: (context, constraints) => SheetOverKeyboard(
        color: palette.sidebarBackground,
        child: SizedBox(
          key: const ValueKey('settings-sheet'),
          height: card
              ? constraints.maxHeight
              : media.size.height - topGap - keyboard,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: palette.sidebarBackground,
              borderRadius: _sheetCorners,
              border: card
                  ? null
                  : Border(
                      top: BorderSide(color: palette.pageBorder, width: 0.5),
                    ),
            ),
            child: ClipRRect(
              borderRadius: _sheetCorners,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SheetPill(),
                  Expanded(
                    // The pages are their own stack, so a back gesture steps
                    // out of a page before it closes the sheet.
                    child: HeroControllerScope.none(
                      child: NavigatorPopHandler(
                        onPopWithResult: (_) =>
                            _sheetNavigator.currentState?.pop(),
                        child: Navigator(
                          key: _sheetNavigator,
                          onDidRemovePage: (removed) {
                            if (removed.key == _sheetIndexKey) return;
                            if (removed.key == _sheetSubpageKey) {
                              if (_subpage != null) {
                                setState(() => _subpage = null);
                              }
                              return;
                            }
                            _closeSheetSection();
                          },
                          pages: [
                            MaterialPage<void>(
                              key: _sheetIndexKey,
                              maintainState: false,
                              child: _SheetPage(
                                title: 'Settings',
                                large: true,
                                bottomInset: bottomInset,
                                flashTarget: _searching ? null : _flashTarget,
                                flash: _searching ? null : _flash,
                                children: [
                                  _searchField(autofocus: false),
                                  SizedBox(height: SettingsMetrics.groupGap),
                                  if (_searching)
                                    _searchResults()
                                  else
                                    ..._phoneIndex(),
                                ],
                              ),
                            ),
                            if (section != null)
                              MaterialPage<void>(
                                key: ValueKey('settings-sheet-${section.name}'),
                                child: _SheetPage(
                                  title: section.label,
                                  bottomInset: bottomInset,
                                  flashTarget: _flashTarget,
                                  flash: _flash,
                                  children: _paneFor(section),
                                ),
                              ),
                            if (section != null && subpage != null)
                              MaterialPage<void>(
                                key: _sheetSubpageKey,
                                child: _SheetPage(
                                  title: subpage.title,
                                  bottomInset: bottomInset,
                                  flashTarget: _flashTarget,
                                  flash: _flash,
                                  children: subpage.children,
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
          ),
        ),
      ),
    );
  }

  static const _sheetSubpageKey = ValueKey('settings-sheet-subpage');

  /// The phone's list of sections: the account card, Link a device under
  /// it, the suggestions, the sections under their group names, and the
  /// version.
  List<Widget> _phoneIndex() {
    final sections = _sections;
    final groups = [
      for (final group in settingsGroups)
        (
          group: group,
          shown: [
            for (final section in group.sections)
              if (sections.contains(section) &&
                  section != SettingsSection.shortcuts &&
                  section != SettingsSection.linkDevice)
                section,
          ],
        ),
    ].where((group) => group.shown.isNotEmpty).toList();
    final suggestions = _suggestionsGroup(
      besideAccount: widget.account != null,
    );
    // The suggestions sit on this list itself rather than in General.
    final counts = {..._sectionCounts}..remove(SettingsSection.general);
    return [
      if (widget.account case final account?) ...[
        _PhoneAccountCard(
          key: const ValueKey('settings-section-account'),
          account: account,
          wasSignedIn: widget.layoutPrefs.wasSignedIn,
          onTap: () => _openSheetSection(SettingsSection.account),
        ),
        SizedBox(height: SettingsMetrics.groupGap),
      ],
      // Linking a new device belongs with the account it signs in to, so a
      // phone lists it straight under the account rather than at the foot.
      if (sections.contains(SettingsSection.linkDevice)) ...[
        SettingsGroup(
          children: [
            _PhoneSectionRow(
              key: const ValueKey('settings-section-linkDevice'),
              section: SettingsSection.linkDevice,
              onTap: () => _openSheetSection(SettingsSection.linkDevice),
            ),
          ],
        ),
        SizedBox(height: SettingsMetrics.groupGap),
      ],
      if (suggestions != null) ...[
        ..._fromGroups([suggestions]),
        SizedBox(height: SettingsMetrics.groupGap),
      ],
      for (final group in groups) ...[
        if (group != groups.first) SizedBox(height: SettingsMetrics.groupGap),
        if (settingsGroupLabel(group.group, group.shown) case final label?)
          SettingsLabel(label),
        SettingsGroup(
          children: [
            for (final section in group.shown)
              _PhoneSectionRow(
                key: ValueKey('settings-section-${section.name}'),
                section: section,
                value: _phoneSectionValue(section),
                count: counts[section] ?? 0,
                onTap: () => _openSheetSection(section),
              ),
          ],
        ),
      ],
      SizedBox(height: SettingsMetrics.groupGap),
      SettingsGroup(children: [_PhoneContactRow(onTap: _openContact)]),
      if (_version.isNotEmpty)
        Padding(
          key: const ValueKey('settings-sheet-version'),
          padding: const EdgeInsets.only(top: 18),
          child: Text(
            switch (widget.storeUpdates) {
              final store? when store.updateUnseen =>
                'Version $_version · Update available',
              final store? when store.isLatest =>
                'Version $_version · Up to date',
              _ => 'Version $_version',
            },
            textAlign: TextAlign.center,
            style: chromeStyle(
              size: SettingsMetrics.noteSize,
              line: SettingsMetrics.noteLine,
              weight: AppWeight.regular,
              color: context.palette.textTertiary,
            ),
          ),
        ),
    ];
  }

  /// What a section's row on the phone's list says at its end.
  String? _phoneSectionValue(SettingsSection section) => switch (section) {
    SettingsSection.appearance =>
      AppPlatform.isAndroid
          ? '${widget.layoutPrefs.appearance.label} · '
                '${widget.layoutPrefs.theme.label}'
          : widget.layoutPrefs.appearance.label,
    // A new version is the dot beside About, with the words under the list.
    SettingsSection.about =>
      !(widget.storeUpdates?.updateUnseen ?? false) &&
              widget.layoutPrefs.showWhatsNew(_version)
          ? "What's new"
          : null,
    _ => null,
  };
}
