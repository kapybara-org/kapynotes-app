import 'dart:async';
import 'dart:ui' show PlatformDispatcher;

import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:window_manager/window_manager.dart';

import 'ai/kapy_chat_book.dart';
import 'ai/kapy_memory.dart';
import 'ai/open_router.dart';
import 'app.dart';
import 'diagnostics/crash_hooks.dart';
import 'audio/noise_removal.dart';
import 'billing/billing.dart';
import 'billing/billing_api.dart';
import 'billing/note_limit.dart';
import 'billing/plan_terms.dart';
import 'billing/purchase_store.dart';
import 'billing/revenuecat_store.dart';
import 'calendar/calendar_prefs.dart';
import 'calendar/calendar_region.dart';
import 'calendar/calendar_source.dart';
import 'calendar/next_meetings.dart';
import 'calendar/upcoming_meetings.dart';
import 'core/app_zoom.dart';
import 'core/copy_guard.dart';
import 'core/deep_links.dart';
import 'core/desktop_integration.dart';
import 'core/escape_key.dart';
import 'core/focus_hold.dart';
import 'core/font_licenses.dart';
import 'core/login_item.dart';
import 'core/platform.dart';
import 'core/quick_capture.dart';
import 'core/reader_licenses.dart';
import 'core/region_time.dart';
import 'core/startup_log.dart';
import 'core/theme.dart';
import 'core/window_material.dart';
import 'core/window_placement.dart';
import 'data/folders.dart';
import 'data/note_days.dart';
import 'data/layout_prefs.dart';
import 'data/local_store.dart';
import 'data/notes_store.dart';
import 'data/rates.dart';
import 'data/shortcut_prefs.dart';
import 'data/tags.dart';
import 'data/task_library.dart';
import 'data/update_checker.dart';
import 'data/usage_counts.dart';
import 'notify/app_reminders.dart';
import 'notify/day_check_in.dart';
import 'notify/meeting_reminders.dart';
import 'notify/reminder.dart' show ReminderTap;
import 'speech/sherpa_transcriber.dart';
import 'speech/speech_api.dart';
import 'sync/account.dart';
import 'sync/account_removal.dart';
import 'sync/auth_api.dart';
import 'sync/config.dart';
import 'sync/key_store.dart';
import 'sync/link_api.dart';
import 'sync/mcp_web_api.dart';
import 'sync/sign_in/apple_sign_in.dart';
import 'sync/sign_in/google_sign_in.dart';
import 'sync/sign_in/platform_sign_in.dart';
import 'sync/sync_api.dart';
import 'sync/sync_state.dart';
import 'ui/app_logo.dart';
import 'ui/phone_upright.dart';

Future<void> main([List<String> args = const []]) async {
  if (AppPlatform.isDesktop) {
    AppZoomBinding.ensureInitialized();
  } else {
    WidgetsFlutterBinding.ensureInitialized();
  }
  installCrashHooks();
  StartupLog.mark('main');
  QuickCapture.startedWith(args);
  registerFontLicenses();
  registerReaderLicenses();
  registerVadLicense();
  registerNoiseModelLicense();
  // After the binding has claimed the view-focus callback, so it wraps the
  // framework's handler rather than being replaced by it.
  if (AppPlatform.isMacOS) {
    holdFocusWhileInactive(WidgetsBinding.instance.platformDispatcher);
  }
  EscapeKey.install();
  // Asked first, so a phone opened on its side has turned by the first frame.
  final upright = PhoneUpright.instance.start();
  // Read beside everything below, so every Kapy mark draws on its first frame.
  final marks = BrandMark.ready();

  // Before anything reads or writes the notes: one copy at a time, and none
  // that would lose something a newer copy wrote.
  if (AppPlatform.isDesktop && !await CopyGuard.letsThisCopyOpen()) return;

  // Flutter otherwise retains up to 100 MB of decoded images globally. Note
  // previews are durable on disk and cheap to decode again, so a smaller
  // screenful-sized cache saves real RAM without changing what stays visible.
  final imageCache = PaintingBinding.instance.imageCache;
  imageCache.maximumSize = AppPlatform.isMobile ? 80 : 160;
  imageCache.maximumSizeBytes = AppPlatform.isMobile ? 24 << 20 : 48 << 20;

  final store = LocalStore(
    fileName: 'kapy-notes.json',
    afterLoad: kSyncEnabled ? AccountRemoval.finishIfOwed : null,
  );
  final notes = NotesStore(store);
  final prefs = LayoutPrefs(store);
  final shortcuts = ShortcutPrefs(store);
  final rates = RatesRepository(store);
  // The desktops only: the phones update through their stores. Linux's .deb
  // and tarball hear about a release and link to it; macOS, Windows and an
  // AppImage also install it.
  final updates = AppPlatform.isDesktop ? UpdateChecker(store) : null;

  // One object owns the session, the key and the sync loop; everything else
  // just hands it along. Constructed eagerly because it is cheap — nothing
  // here touches the keystore or the network until `restore()` runs, after
  // the first frame.
  // Hoisted out of the constructor because the api needs the device id it
  // holds. `restore()` loads it before anything can call this closure.
  final syncState = SyncState(store);
  // Whatever kSyncEnabled says: tasks work signed out, and in a build that
  // never syncs. Shares the sync state's device id only where there is sync.
  final tasks = TaskLibrary(
    notes: notes,
    store: store,
    state: kSyncEnabled ? syncState : null,
  );
  // Kept on this device the same way, and synced while signed in.
  final tags = TagStore(store);
  final folders = FolderStore(store);
  final days = NoteDayStore(store);
  // The person's calendars, read only once a calendar view or Settings opens
  // them, and by the meeting reminder while its switch is on.
  final calendars = CalendarSource.forThisDevice(store);
  // Reminders on notes, tasks and, while its switch is on, meetings, handed
  // to the system or kept by the app. Nothing touches the system until
  // start(), behind the first frame, but a desktop's read of the tap that
  // started the app, beside the notes'.
  final reminders = appReminders(
    notes: notes,
    days: days,
    tasks: tasks,
    meetings: MeetingReminders(
      source: CalendarMeetings(calendars),
      isOn: () => calendars.prefs.meetingReminders,
      lead: () => calendars.prefs.meetingLead,
      switchChanges: calendars.prefs,
      lastRead: () => calendars.prefs.meetingsRead,
      onRead: calendars.prefs.markMeetingsRead,
    ),
    checkIn: DayCheckIn(prefs: prefs.checkIn, notes: notes, days: days),
  );
  // Kapy AI's chats: on this device, and synced while signed in with Pro.
  final chats = KapyChatBook(store, ready: () => notes.isLoaded);
  // What Kapy AI remembers: on this device, and synced while signed in.
  final memories = KapyMemories(store);
  if (AppPlatform.isIOS) {
    unawaited(
      moveEntries(defaultSecureStore(), [
        ...KeyStore.entries,
        OpenRouterAccount.keyEntry,
      ]),
    );
  }
  final account = kSyncEnabled
      ? Account(
          auth: HttpAuthApi(baseUrl: Uri.parse(kApiBaseUrl)),
          syncApi: (token) => HttpSyncApi(
            baseUrl: Uri.parse(kApiBaseUrl),
            token: () async => token,
            deviceId: syncState.deviceId,
            keyGeneration: () => syncState.keyGeneration,
          ),
          keys: KeyStore(defaultSecureStore()),
          removal: AccountRemoval.forApp(store),
          notes: notes,
          state: syncState,
          store: store,
          tasks: tasks,
          tags: tags,
          folders: folders,
          days: days,
          chats: chats,
          memories: memories,
          linkApi: HttpLinkApi(
            baseUrl: Uri.parse(kApiBaseUrl),
            userAgent: linkUserAgent,
          ),
          signInFlows: PlatformSignInFlows(
            google: GoogleSignIn(clients: GoogleClients.fromEnvironment),
            apple: AppleSignIn(api: Uri.parse(kApiBaseUrl)),
          ),
        )
      : null;
  // A link that copied settings wrote them to the store; these read it again.
  account?.onSettingsCopied = () {
    prefs.load();
    shortcuts.load();
  };
  // Built here rather than inside Account so that a build with no
  // transcription in it simply never sets this, and the queue never runs.
  account?.speechApiFor = (token) =>
      HttpSpeechApi(baseUrl: Uri.parse(kApiBaseUrl), token: () async => token);
  account?.mcpWebFor = (token) => HttpMcpWebApi(
    baseUrl: Uri.parse(kApiBaseUrl),
    token: () async => token,
    deviceId: syncState.deviceId,
    keyGeneration: () => syncState.keyGeneration,
    identity: () => switch (account.sync?.keyring.identity) {
      final keys? => (private: keys.x25519Private, public: keys.x25519Public),
      null => null,
    },
  );
  if (account != null) {
    // Whichever store this build can take money through. The desktop builds
    // ship outside any store and take none, but still get the server's answer
    // about what the account has.
    final storeKey = AppPlatform.isIOS
        ? kRevenueCatAppleKey
        : AppPlatform.isAndroid
        ? kRevenueCatGoogleKey
        : '';
    // On every platform, whatever it can sell: the limits are the server's,
    // and a build that cannot take money still has to keep to them.
    final terms = PlanTerms(
      store: store,
      api: HttpPlanTermsApi(baseUrl: Uri.parse(kApiBaseUrl)),
    );
    account.billing = Billing(
      session: account,
      userId: () => account.user?.id,
      token: () => account.token,
      api: (token) => HttpBillingApi(
        baseUrl: Uri.parse(kApiBaseUrl),
        token: () async => token,
      ),
      store: switch (storeKey) {
        final key when key.isNotEmpty => RevenueCatStore(apiKey: key),
        // The desktop builds ship outside any store, and a phone build with
        // no key yet must not offer what it cannot sell.
        _ => const UnsupportedPurchaseStore(),
      },
      cache: store,
      terms: terms,
    );
    account.planTerms = terms;
    account.noteLimit = NoteLimit(notes: notes, account: account, terms: terms);
  }

  DesktopIntegration? desktopIntegration;
  ReminderTap? tapped;
  if (AppPlatform.isDesktop) {
    final launch = launchTap(reminders, days);
    // Desktop needs the saved window geometry before its native window is
    // shown, and the geometry lives in the same file as the notes. The window
    // plugin's own handshake needs nothing from that file, so the two run
    // side by side rather than one behind the other. Mobile starts Flutter
    // immediately and hydrates behind an editable first frame inside
    // KapyNotesApp.
    MainWindowScreens.install();
    await Future.wait([
      notes.load(),
      windowManager.ensureInitialized(),
      RegionTime.refresh(),
    ]);
    StartupLog.mark('notes-loaded');
    tapped = await launchTapSoon(launch);
    prefs.load();
    shortcuts.load();
    if (WidgetsBinding.instance case final AppZoomBinding binding) {
      binding.follow(prefs.zoomListenable);
    }
    // The computer opening the app as it logs in keeps it in the tray or the
    // menu bar, wherever the icon is there to bring it back (KAP-1049).
    final hidden = await LoginItem.startsInTray(
      args,
      keepRunning: prefs.keepRunningInBackground,
    );
    final platform = PlatformDispatcher.instance;
    final look = KapyTheme.window(
      mode: prefs.appearance,
      theme: prefs.theme,
      night: prefs.nightTheme,
      wallClock: notes.now(),
      increaseContrast:
          prefs.increaseContrast ?? platform.accessibilityFeatures.highContrast,
    );
    final titleBar = titleBarBrightness(look.mode, platform.platformBrightness);
    await _configureWindow(
      prefs,
      hidden: hidden,
      titleBar: titleBar,
      followsSystem: look.mode == ThemeMode.system,
      paper: switch (titleBar) {
        Brightness.dark => look.dark,
        Brightness.light => look.light,
      }.scaffoldBackgroundColor,
    );
    StartupLog.mark('show-requested');
    final integration = desktopIntegration = DesktopIntegration(
      layoutPrefs: prefs,
      startsOutOfSight: hidden,
    );
    // The meetings on now and in the next 24 hours, beside the icon, in its
    // panel and in its menu: read only while the icon is up and Settings ›
    // Calendars doesn't say Off, and only from the calendars ticked there.
    final meetings = NextMeetings(
      read: (from, to) => calendars.readMeetings(
        from,
        to,
        running: true,
        only: calendars.prefs.inMenuBar,
      ),
      choice: () => calendars.prefs.menuBarChoice,
      isOn: () =>
          integration.showsTrayIcon &&
          calendars.prefs.menuBarMeetings != MenuBarMeetings.off,
      switchChanges: Listenable.merge([calendars.prefs, integration]),
      readAgain: calendars.prefs,
      region: () => CalendarRegion(
        firstWeekday: DateTime.monday,
        use24Hour: RegionTime.clock24,
      ),
    );
    RegionTime.current.addListener(meetings.redraw);
    integration.showMeetings(meetings, calendars.prefs);
  } else {
    // One channel call, so the first frame already writes times and weeks
    // the way the phone is set.
    await RegionTime.refresh();
  }

  await upright;
  await marks;
  runApp(
    KapyNotesApp(
      store: store,
      notes: notes,
      rates: rates,
      prefs: prefs,
      shortcuts: shortcuts,
      updates: updates,
      desktopIntegration: desktopIntegration,
      account: account,
      tasks: tasks,
      tags: tags,
      folders: folders,
      days: days,
      chats: chats,
      reminders: reminders,
      launchTap: tapped,
      calendars: calendars,
      memories: memories,
      // Here, where no test runs: see KapyNotesApp.deepLinks.
      deepLinks: DeepLinks.platform(),
      usage: UsageCounts.allowedInThisBuild
          ? UsageCounts(
              store: store,
              prefs: prefs,
              api: HttpUsageCountApi(baseUrl: Uri.parse(kApiBaseUrl)),
              version: () async => (await PackageInfo.fromPlatform()).version,
            )
          : null,
    ),
  );

  // Behind the first frame rather than in front of it. The global shortcuts,
  // the tray icon, the pin and the login item are each a round trip to the
  // platform — some thirty milliseconds in a row, measured — and none of them
  // is anything the user can see at the moment the window appears. runApp
  // has already queued the frame by this line, so the replies land after it.
  if (desktopIntegration case final integration?) {
    unawaited(
      integration.initialize(shortcuts).whenComplete(() {
        StartupLog.mark('desktop-ready');
        if (integration.showsTrayIcon) StartupLog.mark('tray-icon');
      }),
    );
    unawaited(integration.meetings?.start());
  }
  unawaited(tags.load());
  unawaited(folders.load());
  unawaited(reminders.start());
}

/// What Android's time-zone receiver runs with the app closed
/// (ReminderClockReceiver.kt): the reminders handed over again in the zone
/// the phone is in now.
@pragma('vm:entry-point')
Future<void> rescheduleReminders() async {
  WidgetsFlutterBinding.ensureInitialized();
  await rescheduleSavedReminders();
}

Future<void> _configureWindow(
  LayoutPrefs prefs, {
  required Brightness titleBar,
  required bool followsSystem,
  required Color paper,
  bool hidden = false,
}) async {
  final options = WindowOptions(
    size: prefs.windowSize,
    // Linux gets it from DesktopIntegration, through its runner: the plugin's
    // own call is the one that loses 52 px of it (LinuxDesktop.setMinimumSize).
    minimumSize: AppPlatform.isLinux ? null : LayoutPrefs.minimumWindowSize,
    title: 'Kapy Notes',
    backgroundColor: Colors.transparent,
    skipTaskbar: false,
    // The toolbar row doubles as the title bar: on macOS with the traffic
    // lights inset into the sidebar's pane, on Windows with the app's own
    // window buttons at its far right (lib/ui/caption_buttons.dart). Linux
    // keeps its system title bar (WindowChrome.drawsCaption).
    titleBarStyle: AppPlatform.isLinux
        ? TitleBarStyle.normal
        : TitleBarStyle.hidden,
    windowButtonVisibility: true,
  );

  await windowManager.waitUntilReadyToShow(options);
  StartupLog.mark('window-ready');
  // Before the window is seen: the runner starts it with Windows' own light or
  // dark title bar, on white on Windows and on a light paper on Linux, and the
  // window should already wear the app's look.
  await WindowMaterial.setTitleBar(titleBar, followsSystem: followsSystem);
  await WindowMaterial.setPaper(paper);
  await placeInitialDesktopWindow(prefs);
  // Linux and Windows never showed it, and a Mac shows it only for a launch
  // that isn't at login (AppDelegate.applicationDidFinishLaunching).
  if (hidden) return;
  await windowManager.show();
  await windowManager.focus();
}
