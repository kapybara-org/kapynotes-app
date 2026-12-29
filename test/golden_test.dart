import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/gestures.dart'
    show PointerDeviceKind, PointerScrollEvent, kSecondaryButton;
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart'
    show LogicalKeyboardKey, MethodCall, StandardMethodCodec;
import 'package:image/image.dart' as img;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:kapy_notes/calendar/calendar_model.dart';
import 'package:kapy_notes/calendar/calendar_source.dart';
import 'package:kapy_notes/core/permissions.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/app.dart';
import 'package:kapy_notes/billing/billing.dart';
import 'package:kapy_notes/core/appearance.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/core/toast.dart';
import 'package:kapy_notes/core/window_chrome.dart';
import 'package:kapy_notes/data/auto_titles.dart';
import 'package:kapy_notes/data/folders.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/data/note_days.dart';
import 'package:kapy_notes/data/note_drawing.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/onboarding.dart';
import 'package:kapy_notes/data/rates.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/data/store_updates.dart';
import 'package:kapy_notes/data/tags.dart';
import 'package:kapy_notes/data/task_library.dart';
import 'package:kapy_notes/notify/reminder_scheduler.dart';
import 'package:kapy_notes/sync/account.dart';
import 'package:kapy_notes/sync/doc_store.dart';
import 'package:kapy_notes/sync/key_store.dart';
import 'package:kapy_notes/sync/spaces.dart';
import 'package:kapy_notes/sync/sync_state.dart';
import 'package:kapy_notes/data/note_attachment.dart';
import 'package:kapy_notes/data/update_checker.dart';
import 'package:kapy_notes/data/blob_store.dart';
import 'package:kapy_notes/images/note_image_provider.dart';
import 'package:kapy_notes/ui/page_toolbar.dart' show RowInset;
import 'package:kapy_notes/ui/calendar/calendar_panel.dart'
    show CalendarPanelButton;
import 'package:kapy_notes/ui/focus_mode.dart';
import 'package:kapy_notes/ui/phone_tab_row.dart';
import 'package:kapy_notes/ui/app_logo.dart';
import 'package:kapy_notes/ui/editor/note_editor.dart';
import 'package:kapy_notes/ui/editor/note_field.dart';
import 'package:kapy_notes/ui/reminders/when_picker.dart' show WhenFor;
import 'package:kapy_notes/ui/reminders/when_route.dart' show showWhen;
import 'package:kapy_notes/ui/note_tabs.dart' show NoteTabRow;
import 'package:kapy_notes/ui/notes_list.dart'
    show NoteListRowFace, PhoneCardFace;
import 'package:kapy_notes/ui/sidebar.dart' show NoteRow, Sidebar;
import 'package:kapy_notes/ui/spaces_rail.dart' show SpacesRail;
import 'package:kapy_notes/ui/empty_state.dart' show showListWords;
import 'package:package_info_plus/package_info_plus.dart';

import 'app_test.dart' show MemoryStore, openDayMonth, openNoteBody, pickDay;
import 'billing/billing_fakes.dart';
import 'fake_kapy_ai.dart';
import 'calendar/calendar_fakes.dart';
import 'notify/fakes.dart' show FakeHost;
import 'fake_update_installer.dart';
import 'support/hover.dart' show pixelAt;
import 'support/note_driver.dart';
import 'support/store_updates.dart';
import 'sync/fake_server.dart';
import 'test_fonts.dart';
import 'support/ask_bar.dart';

const _body = '''
Lisbon trip budget

Flights for two
flights = 412 eur
flights to usd

Hotel: 7 nights
nightly = 128 eur
nightly * 7

Food and getting around // rough guess
daily = 55 eur
daily * 7

total
total to usd''';

const _rates = <String, double>{'EUR': 0.861401, 'GBP': 0.738359};
final _goldenNow = DateTime(2026, 9, 1, 15, 38);

/// The task list's clock: [_goldenNow] unless a fixture moves it on, so the
/// tasks of notes added one after another keep that order rather than
/// tying and falling back to their random ids.
var _goldenTaskNow = _goldenNow;

/// The notes' clock: [_goldenNow] unless a fixture moves it on, so notes made
/// one after another keep that order in a day's first row rather than tying
/// and falling back to their random ids.
var _goldenNotesNow = _goldenNow;

/// Moves the notes' and notebooks' clock on by a moment, so what a fixture
/// makes or pins one after another never ties on when it changed and always
/// lists in one order.
void goldenMomentLater() =>
    _goldenNotesNow = _goldenNotesNow.add(const Duration(milliseconds: 1));
final _goldenRatesFetchedAt = DateTime(2026, 9, 2, 12);

/// Renders the whole app at a fixed size for visual review.
///
/// Goldens depend on macOS system fonts (see [loadTestFonts]); regenerate
/// them on macOS with `flutter test --update-goldens`.
late LayoutPrefs goldenPrefs;

/// The notes the image was built from, for the few images that have to change
/// the list after it is on screen.
late NotesStore goldenNotes;
late TagStore goldenTags;
late FolderStore goldenFolders;
late NoteDayStore goldenDays;

/// The task list, for the images that ask for one with `withTasks`.
late TaskLibrary goldenTasks;

/// A model on the device that is never asked, so Settings shows its row.
class _GoldenTitles implements TitleModel {
  @override
  Future<String?> unavailableReason() async => null;

  @override
  Future<String> name({required String instructions, required String prompt}) =>
      Completer<String>().future;
}

Future<void> pumpForGolden(
  WidgetTester tester, {
  required Size size,
  required Brightness brightness,
  bool withNote = true,
  bool blankNote = false,
  bool withImages = false,

  /// The picture store alone, for a picture a test puts in a note itself.
  bool withImageStore = false,
  bool withUpdates = false,
  bool updateAvailable = false,

  /// The pending release already downloaded, so the title bar offers its
  /// update button. Implies [updateAvailable].
  bool updateReady = false,
  bool firstRun = false,

  /// With [firstRun], the first-run steps open over the welcome note.
  bool onboarding = false,

  /// The account the app is given, made over its store and notes.
  Account Function(MemoryStore store, NotesStore notes)? accountFor,
  bool sidebarVisible = true,
  bool withPinnedNote = false,

  /// The window kept on top of other apps from before it opened, as a
  /// restart leaves it: the rail's mark with no toast.
  bool keptOnTop = false,

  /// A later session on this device, so Focus mode's tip is due.
  bool focusTipDue = false,

  /// Drawings in the store, the newest pinned, for the Drawings space.
  bool withDrawings = false,

  /// Tasks on the rail, read from the notes' checklist lines.
  bool withTasks = false,

  /// Notes written earlier in the week, for the page's days and their dots.
  bool withWeek = false,

  /// Eleven notes over five days, six of them pinned, for the notes list's
  /// Pinned and All notes.
  bool withPins = false,

  /// A tagged note last edited yesterday, for a phone's list of days.
  bool withYesterday = false,

  /// The days notes are given, in [goldenDays], so a note can be moved to
  /// another day.
  bool withDays = false,

  /// The notes' own days, for Tasks' Later row.
  NoteDayStore? days,

  /// M01's Today: three notes written this morning, one holding a
  /// recording, one a checklist and a tag, one words alone.
  bool withTodayRows = false,

  /// Those three with the words-alone note given two open markdown tasks,
  /// `- [ ]` as the boards' seed writes them.
  bool markdownTasks = false,

  /// Signed in to an account on Pro with two invitations waiting, so that
  /// Settings has its account, its sharing and every one of its categories.
  bool signedIn = false,

  /// How many of those invitations wait: Priya's, then Arjun's.
  int invitations = 2,

  /// With [signedIn], two of Sam's notes shared with Priya, who has joined.
  bool withSharedNotes = false,

  /// What a phone's store says, for About & updates. Left out, a phone's
  /// store says nothing.
  StoreUpdates? storeUpdates,

  /// Kapy AI, for the images that show it.
  KapyAi? kapyAi,

  /// The calendars, for Settings › Calendars.
  CalendarSource? calendars,

  /// The reminders, for a test that taps one.
  ReminderScheduler? reminders,

  /// Which build the image is of.
  ///
  /// Sizes in this app resolve from [AppPlatform.hasPointer], not from the
  /// window, so a phone-sized window on a Mac still renders every control at
  /// desktop density. Without this a "phone" golden documents a narrow desktop
  /// window and nothing about the phone.
  TargetPlatform? platform,
}) async {
  if (platform != null) {
    AppPlatform.debugTargetPlatformOverride = platform;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
  }
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  // The app fills the screen, so a shot the size of a tablet is a tablet's,
  // and names it so.
  tester.view.display.size = size;
  addTearDown(tester.view.display.reset);
  tester.platformDispatcher.platformBrightnessTestValue = brightness;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);

  final store = MemoryStore();
  // These images document the app in use rather than the moment it is
  // installed; the welcome goldens below ask for that moment by name.
  if (!firstRun) store.data[Onboarding.storeKey] = Onboarding.welcomeRevision;
  if (!onboarding) store.data[Onboarding.setupKey] = true;
  if (keptOnTop) store.data['alwaysOnTop.v1'] = true;
  if (focusTipDue) store.data['focusModeTipSessions.v1'] = 1;
  store.data['rates.v1'] = RateSnapshot(
    base: 'USD',
    date: '01 Sep 2026',
    fetchedAt: _goldenRatesFetchedAt,
    rates: _rates,
  ).toJson();

  UpdateChecker? updates;
  if (updateReady) {
    withUpdates = true;
    updateAvailable = true;
  }
  if (withUpdates) {
    // A checked, current app: the state the pane is in almost all the time,
    // and the only one whose copy does not move with the calendar.
    store.data['updates.v1'] = {
      'available': updateAvailable
          ? {
              'version': '1.2.0',
              'build': 12,
              'notesUrl': 'https://kapynotes.com/changelog/1.2.0',
            }
          : null,
      'checkedAt': DateTime.now().toIso8601String(),
    };
    // The list of releases too, and fresh, so the image is of the pane with
    // its changelog rather than of the pane failing to read one — and so the
    // golden never depends on the network.
    store.data['changelog.v1'] = {
      'fetchedAt': DateTime.now().toIso8601String(),
      'releases': [
        if (updateAvailable)
          {
            'version': '1.2.0',
            'date': '2026-09-04',
            'summary': 'A faster, calmer update for the tools you use most.',
            'highlights': [
              'Clearer controls and more readable supporting text.',
              'Faster startup and smoother note editing.',
              'A shorter update summary that is easy to scan.',
            ],
            'changes': [
              'The complete explanation remains available in release history.',
            ],
          },
        {
          'version': '1.1.0',
          'date': '2026-09-03',
          'summary': 'The first release that can update itself.',
          'changes': [
            'Kapy Notes checks for new releases once a day and offers them in '
                'the corner. Nothing downloads until you ask.',
            'Tab nests list items, and the footer buttons do it on touch.',
          ],
        },
        {
          'version': '1.0.0',
          'date': '2026-09-02',
          'summary': 'The first public build, for macOS and Windows.',
          'changes': ['A notebook that does the math.'],
        },
      ],
    };
    updates = UpdateChecker(
      store,
      client: MockClient((_) async => throw StateError('no network here')),
      packageInfo: PackageInfo(
        appName: 'Kapy Notes',
        packageName: 'com.kapybara.kapynotes',
        version: '1.1.0',
        buildNumber: '11',
      ),
      installer: updateReady
          ? (FakeUpdateInstaller()
              ..onDisk = const StagedUpdate(version: '1.2.0', build: 12))
          : null,
    );
    // Picks the download up the way a launch does. Nothing is due, so the
    // only thing this reaches is the installer's record of it.
    if (updateReady) await updates.checkIfDue();
  }

  _goldenNotesNow = _goldenNow;
  final notes = NotesStore(
    store,
    now: () => _goldenNotesNow,
    blobs: withImages || withImageStore ? _imageStore : null,
  );
  final prefs = LayoutPrefs(store);
  goldenPrefs = prefs;
  goldenNotes = notes;
  goldenTags = TagStore(store);
  await goldenTags.load();
  goldenFolders = FolderStore(store, now: () => _goldenNotesNow);
  await goldenFolders.load();
  if (withDays) {
    goldenDays = NoteDayStore(store, now: () => _goldenNow);
    await goldenDays.load();
  }
  final rates = RatesRepository(store);
  final shortcuts = ShortcutPrefs(store)..load();
  _goldenTaskNow = _goldenNow;
  final tasks = withTasks
      ? goldenTasks = TaskLibrary(
          notes: notes,
          store: store,
          storage: MemoryDocStorage(),
          now: () => _goldenTaskNow,
        )
      : null;

  if (withWeek) {
    Map<String, Object?> note(String id, String body, DateTime edited) => {
      'id': id,
      'body': body,
      'createdAt': edited.millisecondsSinceEpoch,
      'updatedAt': edited.millisecondsSinceEpoch,
    };
    store.data['notes.v1'] = [
      note(
        'standup',
        'Standup notes\nShip the week',
        DateTime(2026, 8, 31, 10, 5),
      ),
      note(
        'gym',
        'Gym plan\nLegs, then a long walk',
        DateTime(2026, 8, 31, 19, 30),
      ),
      note(
        'books',
        'Book ideas\nPiranesi, The Overstory',
        DateTime(2026, 8, 31, 22, 10),
      ),
      note(
        'pricing',
        'Pricing ideas\n1,799 INR',
        DateTime(2026, 8, 29, 16, 20),
      ),
    ];
  }
  if (withPins) {
    Map<String, Object?> note(String id, String body, DateTime edited) => {
      'id': id,
      'body': body,
      'createdAt': edited.millisecondsSinceEpoch,
      'updatedAt': edited.millisecondsSinceEpoch,
    };
    store.data['notes.v1'] = [
      note(
        'launch',
        'Launch checklist\nStore copy, press kit',
        DateTime(2026, 9, 1, 14, 20),
      ),
      note(
        'standup',
        'Standup notes\nShip the week',
        DateTime(2026, 9, 1, 10, 5),
      ),
      note(
        'groceries',
        'Groceries\nMilk, eggs, coffee',
        DateTime(2026, 9, 1, 8, 40),
      ),
      note(
        'goals',
        'Goals for September\nShip the redesign',
        DateTime(2026, 8, 31, 21, 15),
      ),
      note(
        'gym',
        'Gym plan\nLegs, then a long walk',
        DateTime(2026, 8, 31, 19, 30),
      ),
      note(
        'books',
        'Reading list\nPiranesi, The Overstory',
        DateTime(2026, 8, 31, 9, 10),
      ),
      note(
        'trip',
        'Trip to Goa\nBook the ferry',
        DateTime(2026, 8, 28, 18, 40),
      ),
      note('rent', 'Flat costs\nRent and upkeep', DateTime(2026, 8, 28, 11, 0)),
      note('ideas', 'Ideas\nA quieter dock', DateTime(2026, 8, 25, 16, 20)),
      note(
        'wifi',
        'Home Wi-Fi\nThe router is in the hall',
        DateTime(2026, 8, 25, 9, 30),
      ),
      note(
        'pricing',
        'Pricing ideas\n1,799 INR a year',
        DateTime(2026, 8, 12, 16, 20),
      ),
    ];
    store.data['pinnedNoteIds.v1'] = [
      'launch',
      'goals',
      'books',
      'trip',
      'wifi',
      'pricing',
    ];
  }
  if (withYesterday) {
    final edited = DateTime(2026, 8, 31, 18, 40).millisecondsSinceEpoch;
    store.data['notes.v1'] = [
      {
        'id': 'ferry',
        'body': 'Trip to Goa\nBook the ferry',
        'createdAt': edited,
        'updatedAt': edited,
      },
    ];
  }
  if (withTodayRows) {
    DateTime at(int hour, int minute) => DateTime(2026, 9, 1, hour, minute);
    const pages =
        'Morning pages\nThree things: the deck, the room, a walk\n'
        '${NoteAttachmentRef.placeholder}';
    store.data['notes.v1'] = [
      Note(
        id: 'pages',
        body: pages,
        attachments: [
          NoteVoiceRef(
            offset: pages.indexOf(NoteAttachmentRef.placeholder),
            hash: 'pages-voice',
            key: Uint8List(32),
            bytes: 128,
            durationMs: 200000,
          ),
        ],
        createdAt: at(9, 12),
        updatedAt: at(9, 12),
      ).toJson(),
      Note(
        id: 'arjun',
        body: 'Call with Arjun\nPricing page by Friday\n☐ Send the deck',
        createdAt: at(8, 55),
        updatedAt: at(8, 55),
      ).toJson(),
      Note(
        id: 'renewal',
        body: markdownTasks
            ? 'Renewal notes\nFor the call with Acme on Friday.\n'
                  '- [ ] Send the renewal scope\n- [ ] Read the signed contract'
            : 'Renewal notes\nFor the call with Acme on Friday.',
        createdAt: at(8, 20),
        updatedAt: at(8, 20),
      ).toJson(),
    ];
  }
  await notes.load();
  if (withYesterday) {
    goldenTags.setTags('ferry', [goldenTags.create('Trip')!.id]);
  }
  if (withTodayRows) {
    goldenTags.setTags('arjun', [goldenTags.create('Work')!.id]);
  }
  await tasks?.load();
  prefs.load();
  // These images document the app in use, where the notes list has been
  // opened at least once. A new install starts with it closed, which is what
  // the first-launch images ask for.
  if (prefs.sidebarVisible != sidebarVisible) prefs.toggleSidebar();
  if (withDrawings) _seedDrawings(notes);
  if (withNote) {
    final note = notes.create();
    if (withImages) {
      notes.updateDocument(note.id, _imageBody, const [], _imageAttachments());
    } else if (!blankNote) {
      notes.updateBody(note.id, _body);
    }
    if (withPinnedNote) {
      notes.togglePinned(note.id);
      _goldenNotesNow = _goldenNow.add(const Duration(milliseconds: 1));
      notes.create(body: 'Today\nFollow up on the launch checklist');
    }
  }
  // Publish the cached rates without going near the network.
  rates.loadCache();
  final account = signedIn
      ? await _signIn(
          tester,
          store,
          notes,
          invitations: invitations,
          sharedNotes: withSharedNotes,
        )
      : accountFor?.call(store, notes);

  await tester.pumpWidget(
    KapyNotesApp(
      store: store,
      notes: notes,
      rates: rates,
      prefs: prefs,
      shortcuts: shortcuts,
      account: account,
      updates: updates,
      storeUpdates:
          storeUpdates ??
          (AppPlatform.isMobile ? quietStoreUpdates(store) : null),
      tags: goldenTags,
      folders: goldenFolders,
      days: withDays ? goldenDays : days,
      tasks: tasks,
      kapyAi: kapyAi,
      calendars: calendars,
      reminders: reminders,
      titleModel: _GoldenTitles(),
    ),
  );
  if (withImages) {
    await _warmVisibleNoteImages(tester);
    // Existing Image states still point at the fake-zone streams evicted
    // above. Re-resolve them against the now-warm target-sized cache entries.
    unawaited(tester.binding.reassembleApplication());
    await tester.pump();
  }
  await warmAppLogo(tester);
}

/// Gives every notebook still without a cover one by its place in the
/// tree, as a cover left to a notebook's random id would change from one
/// render to the next.
void pinCovers() {
  final tree = goldenFolders.tree;
  var index = 0;
  void walk(String? parentId) {
    for (final folder in tree.childrenOf(parentId)) {
      if (folder.look == null) {
        goldenFolders.setLook(folder.id, NotebookLook.fallback(index));
      }
      index++;
      walk(folder.id);
    }
  }

  walk(null);
}

/// The mark is decoded at the size it is drawn, which is a cache entry of
/// its own: warming the asset itself leaves the first image to draw it
/// without one, and so an image that depends on which test ran before.
Future<void> warmAppLogo(WidgetTester tester) async {
  await tester.runAsync(
    () => Future.wait([
      for (final image in tester.widgetList<Image>(find.byType(Image)))
        if (image.image case ResizeImage(
          imageProvider: AssetImage(assetName: AppLogo.assetPath),
        ))
          precacheImage(image.image, tester.element(find.byWidget(image))),
    ]),
  );
  await tester.pumpAndSettle();
}

/// The final boards' Tasks (D09, M13): Lisbon trip's three, Call Arjun with
/// no note, Book the room and Send the deck, in that order; Lisbon trip in
/// green and the two work notes in mustard; and Renewal notes' two waiting
/// in [days] for Fri 4, so Later shows.
Future<void> seedBoardTasks(WidgetTester tester, NoteDayStore days) async {
  final notes = goldenNotes;
  Future<Note> add(String body) async {
    final note = notes.create(body: body);
    await tester.runAsync(goldenTasks.reconcileNow);
    _goldenTaskNow = _goldenTaskNow.add(const Duration(seconds: 1));
    return note;
  }

  final lisbon = await add(
    'Lisbon trip\n☐ Ask Ana which Sintra palace to skip\n'
    '☐ Renew passport before the trip\n☐ Book the Sintra train tickets',
  );
  await add('Tasks\n☐ Call Arjun');
  final quote = await add('Quote for the deck\n☐ Book the room');
  final call = await add('Call with Arjun\n☐ Send the deck');
  final renewal = await add(
    'Renewal notes\n☐ Renew the domain\n☐ Renew the van insurance',
  );
  final travel = goldenTags.create('Travel')!;
  goldenTags.recolour(travel.id, 'sage');
  final work = goldenTags.create('Work')!;
  goldenTags.recolour(work.id, 'mustard');
  goldenTags.setTags(lisbon.id, [travel.id]);
  goldenTags.setTags(quote.id, [work.id]);
  goldenTags.setTags(call.id, [work.id]);
  days.setDay(renewal.id, DateTime(2026, 9, 4));
  await tester.pumpAndSettle();
}

/// An empty set of note days, for [seedBoardTasks].
Future<NoteDayStore> boardDays() async {
  final days = NoteDayStore(MemoryStore(), now: () => _goldenNow);
  await days.load();
  return days;
}

/// Sam, signed in on Pro against a server of the test's own, with Priya and
/// Arjun each waiting on an answer to an invitation, or only the first
/// [invitations] of them; with [sharedNotes], two of his notes shared with
/// Priya, who has joined.
///
/// The account loads its own tags and tasks, on the real clock its sign-in
/// needs: the image's own were loaded on the test's, and a load awaited
/// across the two never finishes.
Future<Account> _signIn(
  WidgetTester tester,
  MemoryStore store,
  NotesStore notes, {
  int invitations = 2,
  bool sharedNotes = false,
}) async {
  final server = FakeServer();
  final sam = server.user('user-1')..name = 'Sam';
  for (final (index, name) in const [
    'Priya',
    'Arjun',
  ].take(invitations).indexed) {
    final owner = server.user('user-${index + 2}')..name = name;
    server.spaces['space-$name'] =
        FakeSpace(
            id: 'space-$name',
            kind: SpaceKind.team,
            name: '$name’s notes',
            ownerId: owner.id,
          )
          ..members[owner.id] = SpaceRole.owner
          ..invites['invite-$name'] = (
            email: sam.email,
            role: SpaceRole.member,
          );
  }
  final state = SyncState(store);
  final account = _SignedInAccount(
    auth: FakeAuth(id: sam.id, email: sam.email, name: sam.name),
    syncApi: (_) => FakeApi(server, device: 'device-1', userId: sam.id),
    keys: KeyStore(InMemorySecureStore()),
    notes: notes,
    state: state,
    store: store,
    tags: TagStore(store),
    tasks: TaskLibrary(
      notes: notes,
      store: store,
      state: state,
      storage: MemoryDocStorage(),
    ),
  );
  final plans = FakeBillingApi()..answer = () => entitlementsFor(pro: true);
  account.billing = Billing(
    session: account,
    userId: () => account.user?.id,
    token: () => account.token,
    api: (_) => plans,
    store: FakePurchaseStore(supported: false),
    cache: store,
  );
  addTearDown(account.dispose);
  await tester.runAsync(() async {
    await account.restore();
    await account.signIn(email: sam.email, password: 'x');
    account.firstRecoveryKeySaved(
      (await account.createPassphrase('a good passphrase'))!,
    );
    await account.billing!.refresh();
    await account.sharing!.refresh();
    if (!sharedNotes) return;
    final priya = server.user('user-2');
    // Each step a moment after the last, so the two notes never tie on
    // when they changed and always list, and open as tabs, in one order.
    void later() =>
        _goldenNotesNow = _goldenNotesNow.add(const Duration(milliseconds: 1));
    final budget = notes.create(body: 'Trip budget\nFlights, the flat, trains');
    later();
    final packing = notes.create(
      body: 'Packing list\nPassport, chargers, sandals',
    );
    await account.sync!.syncNow();
    later();
    final space = await account.sharing!.shareNoteWith(
      budget.id,
      email: priya.email,
    );
    later();
    await account.sharing!.shareNoteWith(packing.id, email: priya.email);
    server.spaces[space.id]!
      ..invites.clear()
      ..members[priya.id] = SpaceRole.member;
    await account.sharing!.refresh();
    await account.sync!.syncNow();
  });
  return account;
}

/// An account signed in before the app is pumped. The app restores the
/// account it is given off its first frames; this one has nothing left to
/// restore, and a second pass would start its sync again on the test's clock,
/// leaving a timer behind once the image is taken.
class _SignedInAccount extends Account {
  _SignedInAccount({
    required super.auth,
    required super.syncApi,
    required super.keys,
    required super.notes,
    required super.state,
    required super.store,
    required super.tasks,
    required super.tags,
  });

  bool _restored = false;

  @override
  Future<void> restore() async {
    if (_restored) return;
    _restored = true;
    await super.restore();
  }
}

/// Five drawings, the first pinned: boxes, an arrow, a scribble and a word,
/// in the swatches the colour popover offers.
void _seedDrawings(NotesStore notes) {
  const titles = [
    'Q4 goals map',
    'App wireframe',
    'Onboarding flow',
    'Living room',
    'Garden plan',
  ];
  for (final (seed, title) in titles.indexed) {
    var z = 0;
    DrawElement element(
      DrawKind kind,
      List<double> points, {
      int? color,
      double width = 3,
      String text = '',
    }) => DrawElement(
      id: '$seed-$z',
      kind: kind,
      points: points,
      z: z++,
      color: color,
      width: width,
      text: text,
    );
    final note = notes.create(drawing: true);
    notes.updateDrawing(
      note.id,
      NoteDrawing([
        element(DrawKind.rect, [40, 40, 260, 160]),
        element(DrawKind.ellipse, [320, 60, 460, 170], color: 0xFF6F8F52),
        element(DrawKind.arrow, [260, 100, 320, 110]),
        element(DrawKind.text, [60, 80], text: seed.isEven ? 'Idea' : 'Herbs'),
        element(
          DrawKind.pen,
          [
            for (var i = 0; i < 30; i++) ...[
              60.0 + i * 12,
              240 + (i % 5) * 8.0,
            ],
          ],
          color: 0xFF3F8796,
          width: 4,
        ),
        if (seed.isOdd)
          element(DrawKind.ellipse, [120, 260, 220, 330], color: 0xFFD0663B),
      ]),
      title: title,
    );
    if (seed == titles.length - 1) notes.togglePinned(note.id);
  }
}

/// Opens Drawings from the rail, and [open] from its list when given.
Future<void> _openDrawings(WidgetTester tester, {String? open}) async {
  await tester.tap(find.byKey(const ValueKey('rail-drawings')));
  await tester.pumpAndSettle();
  if (open == null) return;
  await tester.tap(find.text(open).first);
  await tester.pumpAndSettle();
}

/// Resolves the exact size-aware keys the first frame requested. File I/O only
/// advances under `runAsync` in a widget test; the real app has no fake clock.
Future<void> _warmVisibleNoteImages(WidgetTester tester) async {
  final finder = find.byWidgetPredicate(
    (widget) => widget is Image && widget.image is NoteImageProvider,
  );
  final pending = <(NoteImageProvider, ImageConfiguration)>[];
  for (var index = 0; index < finder.evaluate().length; index++) {
    final current = finder.at(index);
    final image = tester.widget<Image>(current);
    final size = image.width == null || image.height == null
        ? null
        : Size(image.width!, image.height!);
    pending.add((
      image.image as NoteImageProvider,
      createLocalImageConfiguration(tester.element(current), size: size),
    ));
  }
  await tester.runAsync(() async {
    for (final (provider, configuration) in pending) {
      // The first build starts this key in the fake-async zone. Replace that
      // pending entry, then resolve it wholly on the real event loop.
      await provider.evict(configuration: configuration);
      await _warmNoteImage(provider, configuration);
    }
  });
}

Future<void> _warmNoteImage(
  NoteImageProvider provider,
  ImageConfiguration configuration,
) {
  final completer = Completer<void>();
  final stream = provider.resolve(configuration);
  late ImageStreamListener listener;
  listener = ImageStreamListener(
    (_, _) {
      stream.removeListener(listener);
      if (!completer.isCompleted) completer.complete();
    },
    onError: (error, _) {
      stream.removeListener(listener);
      if (!completer.isCompleted) completer.completeError(error);
    },
  );
  stream.addListener(listener);
  return completer.future;
}

/// Opens settings through the affordance the current layout owns: the rail's
/// gear beside a wide window's notes list. Phones keep settings in the notes
/// drawer so the editor footer can stay focused on input.
Future<void> tapSettings(WidgetTester tester) async {
  final gear = find.byKey(const ValueKey('rail-settings'));
  if (gear.evaluate().isNotEmpty) {
    await tester.tap(gear);
    return;
  }
  final sidebar = find.byKey(const ValueKey('sidebar-settings'));
  final showNotes = find.byWidgetPredicate(
    (widget) =>
        widget is Tooltip && (widget.message ?? '').startsWith(showListWords),
  );
  if (showNotes.evaluate().isNotEmpty) {
    await tester.tap(showNotes);
    await tester.pumpAndSettle();
  }
  await tester.tap(sidebar.first);
}

/// Pictures for the image golden, written once outside any test body: real
/// file I/O inside `testWidgets` never completes.
late Directory _imageDir;
late BlobStore _imageStore;
late List<String> _imageHashes;

/// The chart in Send the deck's details, [_chart], at three times M14's
/// 200 × 96.
late String _deckHash;

/// Flat-coloured rectangles rather than photographs, so the golden is about
/// the layout — where a picture sits, how wide it is, what it does to the
/// lines around it — and not about a JPEG decoder's rounding.
Uint8List _swatch(int width, int height, img.ColorRgb8 colour) {
  final image = img.Image(width: width, height: height, numChannels: 3);
  img.fill(image, color: colour);
  img.fillRect(
    image,
    x1: 0,
    y1: height - height ~/ 4,
    x2: width,
    y2: height,
    color: img.ColorRgb8(
      (colour.r * 0.7).round(),
      (colour.g * 0.7).round(),
      (colour.b * 0.7).round(),
    ),
  );
  return Uint8List.fromList(img.encodePng(image, level: 1));
}

/// M14's chart, so the task page's golden pins the picture itself and not
/// only its place: a slate sky over darker ground, a pale sun and five bars,
/// in flat colours like the swatches.
Uint8List _chart() {
  final image = img.Image(width: 600, height: 288, numChannels: 3);
  img.fill(image, color: img.ColorRgb8(67, 78, 87));
  img.fillRect(
    image,
    x1: 0,
    y1: 156,
    x2: 600,
    y2: 288,
    color: img.ColorRgb8(46, 58, 64),
  );
  img.fillCircle(
    image,
    x: 504,
    y: 68,
    radius: 39,
    color: img.ColorRgb8(232, 226, 214),
  );
  final pale = img.ColorRgb8(196, 217, 168);
  for (final (left, top, colour) in [
    (42, 186, pale),
    (90, 156, pale),
    (138, 174, pale),
    (186, 120, img.ColorRgb8(138, 166, 118)),
    (234, 96, img.ColorRgb8(214, 122, 86)),
  ]) {
    img.fillRect(
      image,
      x1: left,
      y1: top,
      x2: left + 30,
      y2: 252,
      color: colour,
    );
  }
  return Uint8List.fromList(img.encodePng(image, level: 1));
}

/// A note that reads the way the feature is meant to: a line of writing, one
/// picture across the column, more writing, then three that became a row.
const String _imageBody =
    'Kitchen renovation\n'
    'Quote came in at 4200 eur\n'
    '\n'
    '\u{FFFC}\n'
    '\n'
    'Tiles we shortlisted\n'
    '\u{FFFC}\u{FFFC}\u{FFFC}\n'
    '\n'
    '4200 eur to usd';

List<NoteAttachmentRef> _imageAttachments() {
  final anchors = <int>[];
  for (var i = 0; i < _imageBody.length; i++) {
    if (_imageBody.codeUnitAt(i) == 0xFFFC) anchors.add(i);
  }
  const sizes = [(960, 600), (600, 600), (600, 600), (600, 600)];
  return [
    for (var i = 0; i < anchors.length; i++)
      NoteImageRef(
        offset: anchors[i],
        hash: _imageHashes[i],
        key: Uint8List(32),
        mime: 'image/png',
        width: sizes[i].$1,
        height: sizes[i].$2,
        bytes: 4096,
      ),
  ];
}

/// From an open ⋯ menu, Share, then Save as a file at its foot (inside
/// More when More holds it).
Future<void> saveAsFile(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('page-more-share')));
  await tester.pumpAndSettle();
  final more = find.byKey(const ValueKey('share-out-more'));
  if (more.evaluate().isNotEmpty) {
    await tester.tap(more);
    await tester.pumpAndSettle();
  }
  await tester.tap(find.byKey(const ValueKey('share-save-file')));
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(() async {
    await loadTestFonts();
    _imageDir = await Directory.systemTemp.createTemp('kapy-golden-images');
    _imageStore = BlobStore(directory: _imageDir);
    _imageHashes = [
      await _imageStore.put(_swatch(960, 600, img.ColorRgb8(86, 132, 196))),
      await _imageStore.put(_swatch(600, 600, img.ColorRgb8(206, 128, 92))),
      await _imageStore.put(_swatch(600, 600, img.ColorRgb8(104, 168, 128))),
      await _imageStore.put(_swatch(600, 600, img.ColorRgb8(158, 130, 198))),
    ];
    _deckHash = await _imageStore.put(_chart());
  });

  tearDownAll(() async {
    if (await _imageDir.exists()) await _imageDir.delete(recursive: true);
  });

  testWidgets('desktop dark', (tester) async {
    await pumpForGolden(
      tester,
      size: const Size(760, 520),
      brightness: Brightness.dark,
    );
    await expectLater(
      find.byType(KapyNotesApp),
      matchesGoldenFile('goldens/desktop_dark.png'),
    );
  });

  // The one click an update asks for, in the title bar once the release is
  // downloaded: a quiet icon with a dot, level with the buttons beside it.
  for (final (name, brightness, platform, size) in [
    (
      'desktop dark',
      Brightness.dark,
      TargetPlatform.macOS,
      const Size(760, 520),
    ),
    (
      'desktop light',
      Brightness.light,
      TargetPlatform.macOS,
      const Size(760, 520),
    ),
    (
      'Windows dark',
      Brightness.dark,
      TargetPlatform.windows,
      const Size(1024, 640),
    ),
    (
      'Windows light',
      Brightness.light,
      TargetPlatform.windows,
      const Size(1024, 640),
    ),
  ]) {
    testWidgets('$name, update ready to install', (tester) async {
      await pumpForGolden(
        tester,
        size: size,
        brightness: brightness,
        platform: platform,
        updateReady: true,
      );
      await expectLater(
        find.byType(KapyNotesApp),
        matchesGoldenFile(
          'goldens/${platform == TargetPlatform.windows ? 'desktop_windows' : 'desktop'}'
          '_${brightness.name}_update_ready.png',
        ),
      );
    });
  }

  // Too narrow for its button beside the tab and the actions, Update moves
  // to the top of More, with a dot on ⋮ (KAPY-35's step 4).
  // The row across the window has room for the update's own button on
  // Windows even in the smallest window; a Mac's, keeping the way to the
  // list and New on its first line, sends it into More at larger text.
  testWidgets('desktop dark, update ready, in More', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pumpForGolden(
      tester,
      size: const Size(400, 520),
      brightness: Brightness.dark,
      platform: TargetPlatform.macOS,
      updateReady: true,
    );
    expect(find.byKey(const ValueKey('page-more-update-dot')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('page-more')));
    await tester.pumpAndSettle();
    await expectLater(
      find.byType(KapyNotesApp),
      matchesGoldenFile('goldens/desktop_dark_update_in_more.png'),
    );
  });

  testWidgets('desktop dark note actions', (tester) async {
    await pumpForGolden(
      tester,
      size: const Size(760, 520),
      brightness: Brightness.dark,
    );
    final note = goldenNotes.notes.single;
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(
      location: tester.getCenter(find.byKey(ValueKey(note.id)).first),
    );
    addTearDown(mouse.removePointer);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey('note-actions-${note.id}')));
    await tester.pumpAndSettle();
    await expectLater(
      find.byType(KapyNotesApp),
      matchesGoldenFile('goldens/desktop_dark_note_actions.png'),
    );
  });

  testWidgets('desktop dark editor context menu', (tester) async {
    await pumpForGolden(
      tester,
      size: const Size(760, 520),
      brightness: Brightness.dark,
    );
    final editor = find.descendant(
      of: find.byType(NoteEditor),
      matching: noteField,
    );
    final bounds = tester.getRect(editor);
    await tester.tapAt(
      Offset(bounds.left + 36, bounds.bottom - 32),
      buttons: kSecondaryButton,
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();
    await expectLater(
      find.byType(KapyNotesApp),
      matchesGoldenFile('goldens/desktop_dark_editor_context_menu.png'),
    );
  });

  testWidgets('desktop dark pinned on top', (tester) async {
    await pumpForGolden(
      tester,
      size: const Size(760, 520),
      brightness: Brightness.dark,
      keptOnTop: true,
    );
    // The rail marks the window floating, and More offers to stop.
    await tester.tap(find.byKey(const ValueKey('page-more')));
    await tester.pumpAndSettle();
    await expectLater(
      find.byType(KapyNotesApp),
      matchesGoldenFile('goldens/desktop_dark_pinned.png'),
    );
  });

  for (final brightness in Brightness.values) {
    // Focus mode (KAP-990): the window with only the note, then the rail
    // and the list slid in over it from the left edge, then the row back
    // over it from the top. The note's words stay where they are.
    testWidgets('desktop ${brightness.name} focus mode', (tester) async {
      await pumpForGolden(
        tester,
        size: const Size(1000, 640),
        brightness: brightness,
      );
      goldenPrefs.focusMode = true;
      await tester.pumpAndSettle();
      await expectLater(
        find.byType(KapyNotesApp),
        matchesGoldenFile('goldens/desktop_${brightness.name}_focus_mode.png'),
      );

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: const Offset(600, 400));
      addTearDown(mouse.removePointer);
      await mouse.moveTo(const Offset(4, 400));
      await tester.pump(RevealEdges.rest);
      await tester.pumpAndSettle();
      await expectLater(
        find.byType(KapyNotesApp),
        matchesGoldenFile(
          'goldens/desktop_${brightness.name}_focus_mode_rail.png',
        ),
      );

      await mouse.moveTo(const Offset(700, 4));
      await tester.pump(EdgeReveal.leaveAfter);
      await tester.pumpAndSettle();
      await expectLater(
        find.byType(KapyNotesApp),
        matchesGoldenFile(
          'goldens/desktop_${brightness.name}_focus_mode_row.png',
        ),
      );
    });
  }

  for (final brightness in Brightness.values) {
    // A note scrolled so a line with its result stands wholly between the
    // row and the note's top, and lines wholly under the bar at the foot:
    // they go on under both and fade out there, rather than pop away.
    testWidgets('desktop ${brightness.name} note scrolled under the row', (
      tester,
    ) async {
      await pumpForGolden(
        tester,
        size: const Size(760, 440),
        brightness: brightness,
      );
      final note = find.byType(NoteField).first;
      final field = tester.state<NoteFieldState>(note);
      final scroll = tester.widget<NoteField>(note).scrollController;
      scroll.jumpTo(
        scroll.offset + field.lineTop(3)! + field.layout.rowHeight + 2,
      );
      await tester.pumpAndSettle();
      await expectLater(
        find.byType(KapyNotesApp),
        matchesGoldenFile(
          'goldens/desktop_${brightness.name}_note_under_the_row.png',
        ),
      );
    });
  }

  for (final brightness in Brightness.values) {
    // Focus mode's one tip (KAP-1032), under the way to the list just after
    // the list was hidden.
    testWidgets('desktop ${brightness.name} focus mode tip', (tester) async {
      await pumpForGolden(
        tester,
        size: const Size(1000, 640),
        brightness: brightness,
        focusTipDue: true,
      );
      // The notes list hidden with its keys.
      final keys = ShortcutPrefs.defaultFor(ShortcutAction.toggleSidebar)!;
      final command = keys.meta
          ? LogicalKeyboardKey.metaLeft
          : LogicalKeyboardKey.controlLeft;
      await tester.sendKeyDownEvent(command);
      await tester.sendKeyEvent(keys.logicalKey);
      await tester.sendKeyUpEvent(command);
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(find.byType(FocusTip), findsOneWidget);
      await expectLater(
        find.byType(KapyNotesApp),
        matchesGoldenFile(
          'goldens/desktop_${brightness.name}_focus_mode_tip.png',
        ),
      );
    });
  }

  for (final brightness in Brightness.values) {
    testWidgets('desktop ${brightness.name} kept on top by its keys', (
      tester,
    ) async {
      await pumpForGolden(
        tester,
        size: const Size(760, 520),
        brightness: brightness,
      );
      // As its keys or an assistant turn it on: the toast with Undo, and
      // the mark over the rail's foot.
      goldenPrefs.toggleAlwaysOnTop();
      await tester.pumpAndSettle();
      await expectLater(
        find.byType(KapyNotesApp),
        matchesGoldenFile('goldens/desktop_${brightness.name}_kept_on_top.png'),
      );
    });

    testWidgets('desktop ${brightness.name} note menu, then Save as a file', (
      tester,
    ) async {
      await pumpForGolden(
        tester,
        size: const Size(760, 520),
        brightness: brightness,
      );
      await tester.tap(find.byKey(const ValueKey('page-more')));
      await tester.pumpAndSettle();
      await expectLater(
        find.byType(KapyNotesApp),
        matchesGoldenFile('goldens/desktop_${brightness.name}_note_menu.png'),
      );
      await saveAsFile(tester);
      await expectLater(
        find.byType(KapyNotesApp),
        matchesGoldenFile(
          'goldens/desktop_${brightness.name}_export_chooser.png',
        ),
      );
    });
  }

  /// The archive with something in it, which is the only place a note can be
  /// thrown away for good. Two images: the resting state, and picking.
  Future<void> fillAndOpenArchive(WidgetTester tester) async {
    final notes = goldenNotes;
    for (final body in [
      'Old receipts\nCoffee: 12.40',
      'Trip ideas\nLisbon in April',
    ]) {
      notes.create(body: body);
    }
    await tester.pumpAndSettle();
    for (final note in [...notes.notes]) {
      notes.archive(note.id);
    }
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('notes-view')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('notes-filter-archive')));
    await tester.pumpAndSettle();
  }

  testWidgets('desktop dark archive', (tester) async {
    await pumpForGolden(
      tester,
      size: const Size(760, 520),
      brightness: Brightness.dark,
    );
    await fillAndOpenArchive(tester);
    expect(find.text('Archived Notes'), findsNothing);
    await expectLater(
      find.byType(KapyNotesApp),
      matchesGoldenFile('goldens/desktop_dark_archive.png'),
    );
  });

  testWidgets('desktop dark archive, picking notes', (tester) async {
    await pumpForGolden(
      tester,
      size: const Size(760, 520),
      brightness: Brightness.dark,
    );
    await fillAndOpenArchive(tester);
    await tester.tap(find.byKey(const ValueKey('archive-start-selecting')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('pick-all')));
    await tester.pumpAndSettle();
    await expectLater(
      find.byType(KapyNotesApp),
      matchesGoldenFile('goldens/desktop_dark_archive_selecting.png'),
    );
  });

  /// Two notes picked in the ordinary list: the bar over it, and the menu a
  /// right click opens on them.
  Future<void> pickTwo(WidgetTester tester) async {
    for (final body in [
      'Old receipts\nCoffee: 12.40',
      'Trip ideas\nLisbon in April',
    ]) {
      goldenNotes.create(body: body);
    }
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(NoteRow, 'Trip ideas'));
    await tester.pumpAndSettle();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.tap(find.widgetWithText(NoteRow, 'Old receipts'));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pumpAndSettle();
  }

  testWidgets('desktop light notes, two picked', (tester) async {
    await pumpForGolden(
      tester,
      size: const Size(760, 520),
      brightness: Brightness.light,
      platform: TargetPlatform.macOS,
    );
    await pickTwo(tester);
    await expectLater(
      find.byType(KapyNotesApp),
      matchesGoldenFile('goldens/desktop_light_notes_picked.png'),
    );
  });

  testWidgets('desktop dark notes, two picked, with their menu', (
    tester,
  ) async {
    await pumpForGolden(
      tester,
      size: const Size(760, 520),
      brightness: Brightness.dark,
      platform: TargetPlatform.macOS,
    );
    await pickTwo(tester);
    await tester.tap(
      find.widgetWithText(NoteRow, 'Old receipts'),
      buttons: kSecondaryButton,
    );
    await tester.pumpAndSettle();
    await expectLater(
      find.byType(KapyNotesApp),
      matchesGoldenFile('goldens/desktop_dark_notes_picked_menu.png'),
    );
  });

  for (final scale in [1.0, 2.0, 3.1]) {
    testWidgets("Home's Pinned card holds its lines whole at "
        '$scale× text', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await pumpForGolden(
        tester,
        size: const Size(393, 852),
        brightness: Brightness.light,
        platform: TargetPlatform.iOS,
        withPinnedNote: true,
      );
      await tester.tap(find.byKey(const ValueKey('note-back')));
      await tester.pumpAndSettle();

      final face = find.byType(PhoneCardFace);
      expect(face, findsOneWidget);
      final card = tester.getRect(face);
      for (final text in tester.widgetList<Text>(
        find.descendant(of: face, matching: find.byType(Text)),
      )) {
        expect(
          tester.getRect(find.byWidget(text)).bottom,
          lessThanOrEqualTo(card.bottom - 12 + 0.5),
          reason: text.data,
        );
      }
      expect(tester.takeException(), isNull);
    });
  }

  // Home as one surface (KAP-1008): the six pinned notes as tiles two
  // across over grey day headings and one-line rows; with Show previews on,
  // each row's first words under its name; and a seventh pin, past the
  // tiles, opening the Pinned page from View all.
  for (final brightness in Brightness.values) {
    for (final state in ['all notes', 'previews', 'pinned page']) {
      testWidgets('desktop ${brightness.name} notes list, $state', (
        tester,
      ) async {
        await pumpForGolden(
          tester,
          size: const Size(1100, 720),
          brightness: brightness,
          withNote: false,
          withPins: true,
        );
        await tester.tap(find.text('Standup notes').first);
        await tester.pumpAndSettle();
        if (state == 'previews') {
          await tester.tap(find.byKey(const ValueKey('notes-view')));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const ValueKey('notes-show-previews')));
          await tester.pumpAndSettle();
        }
        if (state == 'pinned page') {
          goldenNotes.togglePinned('standup');
          await tester.pumpAndSettle();
          await tester.tap(
            find.byKey(const ValueKey('sidebar-view-all-pinned')),
          );
          await tester.pumpAndSettle();
          expect(
            find.byKey(const ValueKey('sidebar-pinned-back')),
            findsOneWidget,
          );
        }
        await expectLater(
          find.byType(KapyNotesApp),
          matchesGoldenFile(
            'goldens/desktop_${brightness.name}_notes_'
            '${state.replaceAll(' ', '_')}.png',
          ),
        );
      });
    }
  }

  testWidgets('desktop dark narrow, results at line ends', (tester) async {
    await pumpForGolden(
      tester,
      size: const Size(600, 630),
      brightness: Brightness.dark,
    );
    await expectLater(
      find.byType(KapyNotesApp),
      matchesGoldenFile('goldens/desktop_dark_narrow_results.png'),
    );
  });

  // Plain numbers in a total in money, `rent 1200` above `total`, and the
  // dashed mark on a line the total cannot join and on the total itself.
  testWidgets('desktop dark, a money total with plain numbers', (tester) async {
    await pumpForGolden(
      tester,
      size: const Size(760, 520),
      brightness: Brightness.dark,
    );
    goldenNotes.updateBody(
      goldenNotes.notes
          .firstWhere((note) => note.title == 'Lisbon trip budget')
          .id,
      'Flat move\ndeposit = 2000 eur\nrent 1200\nfood 300\nboxes = 4 kg\ntotal',
    );
    await tester.pumpAndSettle();
    // The view snaps back up as the note shortens rather than springing back
    // over half a second, so the caret's blink is given that half second.
    await tester.pump(const Duration(milliseconds: 500));
    await expectLater(
      find.byType(KapyNotesApp),
      matchesGoldenFile('goldens/desktop_dark_money_total.png'),
    );
  });

  for (final brightness in Brightness.values) {
    // A note that opens with a code block, as a page of checklist lines
    // copied as preformatted text pastes: its date line stands above the
    // block's panel, not on its top edge (KAP-1042).
    testWidgets('desktop ${brightness.name}, a note that opens with a code '
        'block', (tester) async {
      await pumpForGolden(
        tester,
        size: const Size(760, 520),
        brightness: brightness,
      );
      goldenNotes.updateBody(
        goldenNotes.notes
            .firstWhere((note) => note.title == 'Lisbon trip budget')
            .id,
        '```\n- [ ] Book tickets\n- [ ] Pack bags\n```',
      );
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 500));
      await expectLater(
        find.byType(KapyNotesApp),
        matchesGoldenFile(
          'goldens/desktop_${brightness.name}_code_block_first.png',
        ),
      );
    });
  }

  testWidgets('desktop dark narrow, notes list over the page', (tester) async {
    // The window a new install opens at, too narrow for the list beside the
    // page: the rail and the page stay, and the list opens over the page.
    await pumpForGolden(
      tester,
      size: LayoutPrefs.defaultWindowSize,
      brightness: Brightness.dark,
    );
    await tester.tap(
      find.byWidgetPredicate(
        (widget) =>
            widget is Tooltip &&
            (widget.message ?? '').startsWith(showListWords),
      ),
    );
    await tester.pumpAndSettle();
    await expectLater(
      find.byType(KapyNotesApp),
      matchesGoldenFile('goldens/desktop_dark_narrow_list.png'),
    );
  });

  // The smallest window (rc-log741): on a day's own page the bar keeps the
  // way back to the list, New, a whole short day, the calendar and More,
  // every one whole and in reach, clear of the window's own buttons, on each
  // computer and at double-size text. "My notes" gives way first, whole or
  // its icon alone; where the row still can't hold both ends, the way back
  // to the list and the path take a row of their own under it.
  for (final (platform, name) in const [
    (TargetPlatform.macOS, 'mac'),
    (TargetPlatform.windows, 'windows'),
    (TargetPlatform.linux, 'linux'),
  ]) {
    for (final scale in const [1.0, 2.0]) {
      testWidgets('desktop light $name smallest window, a day with notes and '
          'no tab, at ${scale}x text', (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await pumpForGolden(
          tester,
          size: const Size(1280, 800),
          brightness: Brightness.light,
          withWeek: true,
          withDays: true,
          platform: platform,
        );
        await pickDay(tester, DateTime(2026, 8, 31));
        await tester.pumpAndSettle();
        final listed = find.byWidgetPredicate(
          (widget) =>
              widget.key is ValueKey<String> &&
              (widget.key! as ValueKey<String>).value.startsWith(
                'day-page-note-',
              ),
        );
        for (
          var closed = 0;
          closed < 12 && listed.evaluate().isEmpty;
          closed++
        ) {
          final id = tester
              .widget<NoteTabRow>(find.byType(NoteTabRow))
              .activeId;
          await tester.tap(find.byKey(ValueKey('close-tab-$id')));
          await tester.pumpAndSettle();
        }
        // The closed tabs' toast times out before the pictures.
        Toast.debugTimeUp();
        await tester.pumpAndSettle();
        expect(find.textContaining('Closed '), findsNothing);
        const window = Size(400, 520);
        tester.view.physicalSize = window;
        tester.view.display.size = window;
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text('Monday, 31 August'), findsOneWidget);
        // The page keeps clear of the bar, of its second row too.
        expect(
          tester
              .widgetList<RowInset>(find.byType(RowInset))
              .map((inset) => inset.top)
              .reduce((a, b) => a > b ? a : b),
          greaterThanOrEqualTo(
            tester.getRect(find.byKey(const ValueKey('page-toolbar'))).height -
                0.5,
          ),
        );

        final keepClear = switch (platform) {
          TargetPlatform.macOS => Rect.fromLTWH(
            0,
            0,
            WindowChrome.trafficLightsWidth,
            WindowChrome.rowMiddle.value + WindowChrome.buttonSize / 2,
          ),
          TargetPlatform.windows => Rect.fromLTWH(
            window.width - WindowChrome.captionWidth,
            0,
            WindowChrome.captionWidth,
            WindowChrome.captionHeight,
          ),
          _ => Rect.zero,
        };
        final bar = find.byKey(const ValueKey('page-toolbar'));
        for (final part in [
          find.byKey(const ValueKey('page-show-list')),
          find.byKey(const ValueKey('page-new')),
          find.byKey(const ValueKey('day-strip-date')),
          find.descendant(of: bar, matching: find.byType(CalendarPanelButton)),
          find.byKey(const ValueKey('page-more')),
        ]) {
          expect(part, findsOneWidget, reason: '$part');
          final at = tester.getRect(part);
          expect(
            (Offset.zero & window).intersect(at),
            at,
            reason: '$part is on screen',
          );
          expect(
            keepClear.overlaps(at),
            isFalse,
            reason: "$part is clear of the window's buttons",
          );
          expect(part.hitTestable(), findsOneWidget, reason: '$part presses');
        }
        // The way to the list and New lead the row's first line, in the
        // window's corner over the rail, as in a wide window.
        if (scale == 1) {
          expect(
            tester.getCenter(find.byKey(const ValueKey('page-show-list'))).dy,
            moreOrLessEquals(
              tester.getCenter(find.byKey(const ValueKey('page-more'))).dy,
              epsilon: 0.5,
            ),
          );
        }
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('day-strip-date')),
            matching: find.text('Mon 31'),
          ),
          findsOneWidget,
        );
        // The day gives way to the bar no further than 1.5 times its size;
        // short of that the calendar would go into More.
        expect(
          tester
              .renderObject<RenderParagraph>(
                find.descendant(
                  of: find.byKey(const ValueKey('day-strip-date')),
                  matching: find.byType(RichText),
                ),
              )
              .textScaler
              .scale(1),
          greaterThanOrEqualTo(scale == 1 ? 1 : 1.5),
        );
        // Every word on the bar is whole: none cut at its box or past its
        // last line.
        for (final words in tester.renderObjectList<RenderParagraph>(
          find.descendant(of: bar, matching: find.byType(RichText)),
        )) {
          expect(
            words.didExceedMaxLines,
            isFalse,
            reason: words.text.toPlainText(),
          );
          expect(
            words.size.width,
            greaterThanOrEqualTo(
              words.getMaxIntrinsicWidth(double.infinity) - 0.5,
            ),
            reason: '${words.text.toPlainText()} is whole',
          );
        }
        // In full screen the Mac's buttons are in the menu bar, and the bar
        // starts at the window's left.
        if (platform == TargetPlatform.macOS) {
          final clear = tester.getRect(
            find.byKey(const ValueKey('page-show-list')),
          );
          addTearDown(() => WindowChrome.fullScreen.value = false);
          WindowChrome.fullScreen.value = true;
          await tester.pumpAndSettle();
          expect(
            tester.getRect(find.byKey(const ValueKey('page-show-list'))).left,
            lessThan(WindowChrome.trafficLightsWidth),
          );
          WindowChrome.fullScreen.value = false;
          await tester.pumpAndSettle();
          expect(
            tester.getRect(find.byKey(const ValueKey('page-show-list'))),
            clear,
          );
        }
        if (platform != TargetPlatform.linux) {
          await expectLater(
            find.byType(KapyNotesApp),
            matchesGoldenFile(
              'goldens/desktop_light_${name}_smallest_day_page'
              '${scale == 1 ? '' : '_2x'}.png',
            ),
          );
        }

        // Open, the day's navigator is whole and in reach too. Where it
        // has no room before the day, as on Windows at double-size text,
        // it takes the actions' capsule, which keeps its edges, while the
        // calendar and More step out beneath it (rc-log741 add.5); at the
        // regular size the row across the window leaves it room over the
        // pane.
        final capsule = find.byKey(const ValueKey('page-actions'));
        final shut = tester.getRect(capsule);
        final calendar = find.descendant(
          of: bar,
          matching: find.byType(CalendarPanelButton),
        );
        final more = find.byKey(const ValueKey('page-more'));
        // Clicked, and the pointer moved off it, with the keyboard still
        // on it, so no tooltip shows in the picture.
        final pointer = await tester.createGesture(
          kind: PointerDeviceKind.mouse,
        );
        final day = tester.getCenter(
          find.byKey(const ValueKey('day-strip-date')).hitTestable(),
        );
        await pointer.addPointer(location: day);
        addTearDown(pointer.removePointer);
        await pointer.down(day);
        await pointer.up();
        await tester.pumpAndSettle();
        await pointer.moveTo(
          window.bottomRight(Offset.zero) - const Offset(1, 1),
        );
        await tester.pumpAndSettle();
        final navigator = find.byKey(const ValueKey('day-navigator'));
        expect(navigator, findsOneWidget);
        final open = tester.getRect(navigator);
        expect(
          (Offset.zero & window).intersect(open),
          open,
          reason: 'the navigator is on screen',
        );
        expect(keepClear.overlaps(open), isFalse);
        final parts = find.descendant(
          of: navigator,
          matching: find.byWidgetPredicate(
            (widget) =>
                widget.key == const ValueKey('day-strip-month') ||
                '${widget.key}'.startsWith("[<'day-strip-2") ||
                '${widget.key}'.startsWith("[<'day-nav-"),
          ),
        );
        expect(parts, findsAtLeastNWidgets(2));
        for (final part in parts.evaluate()) {
          expect(
            find.byWidget(part.widget).hitTestable(),
            findsOneWidget,
            reason: '${part.widget.key} presses',
          );
        }
        final taken = platform == TargetPlatform.windows && scale == 2;
        if (taken) {
          expect(tester.getRect(capsule), shut);
          expect(shut.inflate(0.5).contains(open.topLeft), isTrue);
          expect(shut.inflate(0.5).contains(open.bottomRight), isTrue);
        }
        expect(calendar.hitTestable(), taken ? findsNothing : findsOneWidget);
        expect(more.hitTestable(), taken ? findsNothing : findsOneWidget);
        if (platform != TargetPlatform.linux) {
          await expectLater(
            find.byType(KapyNotesApp),
            matchesGoldenFile(
              'goldens/desktop_light_${name}_smallest_day_page_open'
              '${scale == 1 ? '' : '_2x'}.png',
            ),
          );
        }

        // Esc shuts it, with the keyboard back on the day, and gives the
        // capsule back.
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(navigator, findsNothing);
        expect(FocusManager.instance.primaryFocus?.debugLabel, 'day-navigator');
        expect(tester.getRect(capsule), shut);
        expect(calendar.hitTestable(), findsOneWidget);
        expect(more.hitTestable(), findsOneWidget);

        // A little wider, where the day decides whether the path takes a
        // row of its own, the page still keeps clear of every row the bar
        // takes, and the day stays whole.
        for (var width = 400.0; width <= 560; width += 8) {
          tester.view.physicalSize = Size(width, window.height);
          tester.view.display.size = Size(width, window.height);
          await tester.pumpAndSettle();
          expect(
            tester
                .widgetList<RowInset>(find.byType(RowInset))
                .map((inset) => inset.top)
                .reduce((a, b) => a > b ? a : b),
            greaterThanOrEqualTo(tester.getRect(bar).height - 0.5),
            reason: 'at $width',
          );
          // Leading the row it may say its month too (Sanjay, 27 Dec).
          expect(
            find.descendant(
              of: find.byKey(const ValueKey('day-strip-date')),
              matching: find.textContaining('Mon 31'),
            ),
            findsOneWidget,
            reason: 'at $width',
          );
        }
      });
    }
  }

  testWidgets("on a Mac with the list beside the page, the page's row starts "
      "where it does in full screen: the window's buttons are over the "
      'rail, not the page', (tester) async {
    await pumpForGolden(
      tester,
      size: const Size(1280, 800),
      brightness: Brightness.light,
      platform: TargetPlatform.macOS,
    );
    final tabs = find.byType(NoteTabRow);
    expect(tabs, findsOneWidget);
    final windowed = tester.getRect(tabs);
    addTearDown(() => WindowChrome.fullScreen.value = false);
    WindowChrome.fullScreen.value = true;
    await tester.pumpAndSettle();
    expect(tester.getRect(tabs), windowed);
  });

  // Sun 30 picked, a day with no notes: no tabs, and the day's own page
  // with its name and New note in the middle, in the full window and in one
  // narrowed to 820, where the list beside the page leaves it 408.
  for (final brightness in Brightness.values) {
    for (final (width, room) in const [(1280.0, 'wide'), (820.0, 'narrow')]) {
      testWidgets('desktop ${brightness.name} $room, a day with no notes', (
        tester,
      ) async {
        await pumpForGolden(
          tester,
          size: const Size(1280, 800),
          brightness: brightness,
          withWeek: true,
          withDays: true,
        );
        await pickDay(tester, DateTime(2026, 8, 30));
        await tester.pumpAndSettle();
        tester.view.physicalSize = Size(width, 800);
        await tester.pumpAndSettle();
        expect(find.text('Sunday, 30 August'), findsOneWidget);
        expect(find.byType(NoteTabRow), findsNothing);
        await expectLater(
          find.byType(KapyNotesApp),
          matchesGoldenFile(
            'goldens/desktop_${brightness.name}_${room}_day_page.png',
          ),
        );
      });
    }
  }

  // KAP-900: calculations and the calendar go into More only where the row
  // has no other way to fit. A day's page beside the list narrows its day
  // strip first and keeps the calendar in reach.
  testWidgets('a day page beside the list keeps the calendar in the row as '
      'the window narrows', (tester) async {
    await pumpForGolden(
      tester,
      size: const Size(1280, 800),
      brightness: Brightness.dark,
      withWeek: true,
      withDays: true,
    );
    await pickDay(tester, DateTime(2026, 8, 30));
    await tester.pumpAndSettle();
    for (var width = 1280.0; width >= 720; width -= 20) {
      tester.view.physicalSize = Size(width, 800);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('page-calendar')).hitTestable(),
        findsOneWidget,
        reason: 'at $width',
      );
      expect(
        tester.getRect(find.byKey(const ValueKey('page-more'))).right,
        lessThanOrEqualTo(width),
        reason: 'at $width',
      );
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('desktop dark compact header hover', (tester) async {
    await pumpForGolden(
      tester,
      size: const Size(760, 520),
      brightness: Brightness.dark,
    );
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(
      tester.getCenter(find.byKey(const ValueKey('page-more'))),
    );
    await tester.pumpAndSettle();

    await expectLater(
      find.byType(KapyNotesApp),
      matchesGoldenFile('goldens/desktop_dark_header_hover.png'),
    );
  });

  testWidgets('desktop light', (tester) async {
    await pumpForGolden(
      tester,
      size: const Size(760, 520),
      brightness: Brightness.light,
    );
    await expectLater(
      find.byType(KapyNotesApp),
      matchesGoldenFile('goldens/desktop_light.png'),
    );
  });

  testWidgets('first launch, desktop dark', (tester) async {
    await pumpForGolden(
      tester,
      size: const Size(760, 520),
      brightness: Brightness.dark,
      // Everything a new install actually is: no notes of its own, no list
      // opened yet, and the welcome note in front of both.
      withNote: false,
      firstRun: true,
      sidebarVisible: false,
    );
    await expectLater(
      find.byType(KapyNotesApp),
      matchesGoldenFile('goldens/welcome_desktop_dark.png'),
    );
  });

  testWidgets('desktop dark empty state', (tester) async {
    await pumpForGolden(
      tester,
      size: const Size(760, 520),
      brightness: Brightness.dark,
      withNote: false,
    );
    await expectLater(
      find.byType(KapyNotesApp),
      matchesGoldenFile('goldens/desktop_dark_empty.png'),
    );
  });

  testWidgets('desktop dark drawings', (tester) async {
    await pumpForGolden(
      tester,
      size: const Size(1100, 720),
      brightness: Brightness.dark,
      withNote: false,
      withDrawings: true,
    );
    await _openDrawings(tester, open: 'Garden plan');
    await expectLater(
      find.byType(KapyNotesApp),
      matchesGoldenFile('goldens/desktop_dark_drawings.png'),
    );
  });

  testWidgets('desktop light drawings with the colour popover', (tester) async {
    await pumpForGolden(
      tester,
      size: const Size(1100, 720),
      brightness: Brightness.light,
      withNote: false,
      withDrawings: true,
    );
    await _openDrawings(tester, open: 'Garden plan');
    await tester.tap(find.byKey(const ValueKey('draw-style')));
    await tester.pumpAndSettle();
    await expectLater(
      find.byType(KapyNotesApp),
      matchesGoldenFile('goldens/desktop_light_drawings_style.png'),
    );
  });

  testWidgets('desktop dark drawings list', (tester) async {
    await pumpForGolden(
      tester,
      size: const Size(1100, 720),
      brightness: Brightness.dark,
      withNote: false,
      withDrawings: true,
    );
    await _openDrawings(tester, open: 'Garden plan');
    await expectLater(
      find.byType(KapyNotesApp),
      matchesGoldenFile('goldens/desktop_dark_drawings_list.png'),
    );
  });

  for (final brightness in Brightness.values) {
    final b = brightness.name;
    testWidgets('desktop $b drawings, none yet and none open', (tester) async {
      await pumpForGolden(
        tester,
        size: const Size(1100, 720),
        brightness: brightness,
        withNote: false,
      );
      await _openDrawings(tester);
      await expectLater(
        find.byType(KapyNotesApp),
        matchesGoldenFile('goldens/desktop_${b}_drawings_empty.png'),
      );
    });

    testWidgets('desktop $b drawings, none yet, the list hidden', (
      tester,
    ) async {
      await pumpForGolden(
        tester,
        size: const Size(1100, 720),
        brightness: brightness,
        withNote: false,
        sidebarVisible: false,
      );
      await _openDrawings(tester);
      await expectLater(
        find.byType(KapyNotesApp),
        matchesGoldenFile('goldens/desktop_${b}_drawings_none_hidden.png'),
      );
    });

    testWidgets('desktop $b drawings, none open, the list hidden', (
      tester,
    ) async {
      await pumpForGolden(
        tester,
        size: const Size(1100, 720),
        brightness: brightness,
        withDrawings: true,
        sidebarVisible: false,
      );
      await _openDrawings(tester);
      await expectLater(
        find.byType(KapyNotesApp),
        matchesGoldenFile('goldens/desktop_${b}_drawings_page.png'),
      );
    });
  }

  // The rail and whatever stands beside it in the panel are one surface in
  // the rail's colour, on every page, with no seam or line (KAP-1054).
  for (final brightness in Brightness.values) {
    testWidgets('desktop ${brightness.name}: every page stands beside the '
        "rail in the rail's colour", (tester) async {
      await pumpForGolden(
        tester,
        size: const Size(1100, 720),
        brightness: brightness,
        withNote: false,
        signedIn: true,
        withSharedNotes: true,
        withTasks: true,
        withDrawings: true,
        platform: TargetPlatform.macOS,
      );
      for (final page in [
        'notes',
        'notebooks',
        'tasks',
        'calendar',
        'drawings',
        'shared',
      ]) {
        await tester.tap(find.byKey(ValueKey('rail-$page')));
        await tester.pumpAndSettle();
        final rail = tester.getRect(find.byType(SpacesRail));
        final palette = tester.element(find.byType(SpacesRail)).palette;
        expect(palette.railBackground.a, 1, reason: page);
        expect(palette.desk.side, palette.railBackground, reason: page);
        // Across the rail's edge, clear of its tiles and of the rows' inset
        // fills, at the window's middle and lower down.
        for (final y in [rail.center.dy, rail.top + rail.height * 0.7]) {
          for (var x = rail.right - 6; x <= rail.right + 4; x++) {
            expect(
              await pixelAt(tester, Offset(x, y)),
              palette.railBackground,
              reason: '$page at ($x, $y)',
            );
          }
        }
      }
      // A shared note opened on the way tells Priya; that goes out before
      // the test ends.
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 3));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
      await tester.pump(const Duration(seconds: 3));
    });
  }

  // Every empty page says what belongs there and offers the next step, with
  // the list beside it or hidden (KAP-673).
  for (final brightness in Brightness.values) {
    final b = brightness.name;
    for (final hidden in [false, true]) {
      final h = hidden ? '_hidden' : '';
      testWidgets(
        'desktop $b Shared, nothing shared yet${hidden ? ', the list hidden' : ''}',
        (tester) async {
          await pumpForGolden(
            tester,
            size: const Size(1100, 720),
            brightness: brightness,
            withNote: false,
            signedIn: true,
            sidebarVisible: !hidden,
          );
          await tester.tap(find.byKey(const ValueKey('rail-shared')));
          await tester.pumpAndSettle();
          await expectLater(
            find.byType(KapyNotesApp),
            matchesGoldenFile('goldens/desktop_${b}_shared_empty$h.png'),
          );
        },
      );
    }

    // Shared notes are one-line rows under each person's heading (KAP-1008).
    testWidgets('desktop $b Shared, two notes shared with Priya', (
      tester,
    ) async {
      await pumpForGolden(
        tester,
        size: const Size(1100, 720),
        brightness: brightness,
        withNote: false,
        signedIn: true,
        withSharedNotes: true,
      );
      await tester.tap(find.byKey(const ValueKey('rail-shared')));
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byType(Sidebar),
          matching: find.byType(NoteListRowFace),
        ),
        findsNWidgets(2),
      );
      await expectLater(
        find.byType(KapyNotesApp),
        matchesGoldenFile('goldens/desktop_${b}_shared_rows.png'),
      );
      // Opening and closing a shared note tells Priya; both go out before
      // the test ends.
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 3));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('desktop $b Tasks, none yet, the list hidden', (tester) async {
      await pumpForGolden(
        tester,
        size: const Size(1100, 720),
        brightness: brightness,
        withNote: false,
        withTasks: true,
        sidebarVisible: false,
      );
      await tester.tap(find.byKey(const ValueKey('rail-tasks')));
      await tester.pumpAndSettle();
      await expectLater(
        find.byType(KapyNotesApp),
        matchesGoldenFile('goldens/desktop_${b}_tasks_empty_hidden.png'),
      );
    });

    testWidgets('phone $b Drawings, none yet', (tester) async {
      await pumpForGolden(
        tester,
        size: const Size(393, 852),
        brightness: brightness,
        platform: TargetPlatform.iOS,
        withNote: false,
      );
      final back = find.byKey(const ValueKey('note-back'));
      if (back.evaluate().isNotEmpty) {
        await tester.tap(back);
        await tester.pumpAndSettle();
      }
      await tester.tap(find.byKey(const ValueKey('sidebar-menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('sidebar-place-drawings')));
      await tester.pumpAndSettle();
      await expectLater(
        find.byType(KapyNotesApp),
        matchesGoldenFile('goldens/iphone_${b}_drawings_empty.png'),
      );
    });
  }

  testWidgets('desktop dark Archive, empty, the list hidden', (tester) async {
    await pumpForGolden(
      tester,
      size: const Size(1100, 720),
      brightness: Brightness.dark,
    );
    await tester.tap(find.byKey(const ValueKey('notes-view')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('notes-filter-archive')));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    goldenPrefs.toggleSidebar();
    await tester.pumpAndSettle();
    await expectLater(
      find.byType(KapyNotesApp),
      matchesGoldenFile('goldens/desktop_dark_archive_empty_hidden.png'),
    );
  });

  // The Folders tab as KAPY-72's boards draw it: New folder across the list
  // under the search, a folder open two levels down with the open note
  // inside, and closed folders with their counts. The notes in no folder stay
  // in the notes list, out of the tree.
  testWidgets('desktop dark folders', (tester) async {
    await pumpForGolden(
      tester,
      size: const Size(1100, 720),
      brightness: Brightness.dark,
      withNote: false,
    );
    final folders = goldenFolders;
    final work = folders.create('Work')!;
    final clients = folders.create('Clients', parentId: work.id)!;
    final placed = {
      'Acme kickoff\nAgenda for Monday': folders.create(
        'Acme',
        parentId: clients.id,
      ),
      'Roadmap\nQ1 themes': folders.create('Product', parentId: work.id),
      'Gym plan\nVoice note': folders.create('Personal'),
      'Reading list\nThe Overstory, Piranesi': folders.create('Reading'),
      'Pricing ideas\n1,799 INR': clients,
      'Call with Arjun\nPricing page by Friday': clients,
      'Dentist\nThursday 4pm': null,
      'Morning pages\nSlept badly, but the walk helped': null,
    };
    for (final MapEntry(key: body, value: folder) in placed.entries) {
      final note = goldenNotes.create(body: body);
      if (folder != null) folders.file([note.id], folder.id);
    }
    goldenPrefs
      ..setFolderOpen(work.id, true)
      ..setFolderOpen(clients.id, true);
    pinCovers();
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(Sidebar),
        matching: find.text('Call with Arjun'),
      ),
    );
    await tester.pumpAndSettle();
    goldenPrefs.foldersShown = true;
    await tester.pumpAndSettle();
    await expectLater(
      find.byType(KapyNotesApp),
      matchesGoldenFile('goldens/desktop_dark_folders.png'),
    );
  });

  // KAPY-72's d3: two notes ticked in Add notes beside Clients and carried
  // onto Personal in the tree: the folder under the pointer lit and ringed
  // in sage, with its count, the ticked notes faded where they are listed,
  // and the card that follows the pointer saying how many.
  testWidgets('desktop dark folders, notes dragged onto a folder', (
    tester,
  ) async {
    await pumpForGolden(
      tester,
      size: const Size(1440, 900),
      brightness: Brightness.dark,
      withNote: false,
    );
    final folders = goldenFolders;
    final work = folders.create('Work')!;
    final clients = folders.create('Clients', parentId: work.id)!;
    final personal = folders.create('Personal')!;
    final ids = <String, String>{};
    for (final (body, folder) in [
      ('Call with Arjun\nPricing page by Friday', clients),
      ('Quote for the deck\n40 seats × 12 = 480 a month', clients),
      ('Gym plan\nVoice note', personal),
      ('Dentist\nThursday 4pm', null),
      ('Morning pages\nSlept badly, but the walk helped', null),
      ('Lisbon budget\n180 EUR + 232 EUR', null),
    ]) {
      final note = goldenNotes.create(body: body);
      ids[note.title] = note.id;
      if (folder != null) folders.file([note.id], folder.id);
    }
    goldenPrefs
      ..setFolderOpen(work.id, true)
      ..setFolderOpen(clients.id, true)
      ..foldersShown = true;
    pinCovers();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey('notebook-row-${clients.id}')));
    await tester.pumpAndSettle();
    Finder tick(String title) => find.byKey(ValueKey('add-note-${ids[title]}'));
    await tester.tap(tick('Dentist'));
    await tester.tap(tick('Lisbon budget'));
    await tester.pumpAndSettle();
    final drag = await tester.startGesture(
      tester.getCenter(tick('Dentist')),
      kind: PointerDeviceKind.mouse,
    );
    await drag.moveBy(const Offset(12, 2));
    await tester.pump();
    await drag.moveTo(
      tester.getCenter(find.byKey(ValueKey('notebook-row-${personal.id}'))),
    );
    await tester.pumpAndSettle();
    await expectLater(
      find.byType(KapyNotesApp),
      matchesGoldenFile('goldens/desktop_dark_folders_drag.png'),
    );
    await drag.up();
    await tester.pumpAndSettle();
  });

  // KAPY-75: a note's tab carried off the row onto Personal in the tree: the
  // folder under the pointer lit, the card with the note's name following the
  // pointer, and the tab left faint where it is. Let go, the toast says where
  // the note went, and the tab stays open.
  for (final brightness in [Brightness.dark, Brightness.light]) {
    testWidgets('desktop ${brightness.name} folders, a tab dragged onto a '
        'folder', (tester) async {
      await pumpForGolden(
        tester,
        size: const Size(1440, 900),
        brightness: brightness,
        withNote: false,
      );
      final folders = goldenFolders;
      final work = folders.create('Work')!;
      final clients = folders.create('Clients', parentId: work.id)!;
      final personal = folders.create('Personal')!;
      final ids = <String, String>{};
      for (final (body, folder) in [
        ('Call with Arjun\nPricing page by Friday', clients),
        ('Gym plan\nVoice note', personal),
        ('Dentist\nThursday 4pm', null),
        ('Lisbon budget\n180 EUR + 232 EUR', null),
      ]) {
        final note = goldenNotes.create(body: body);
        ids[note.title] = note.id;
        if (folder != null) folders.file([note.id], folder.id);
      }
      goldenPrefs
        ..setFolderOpen(work.id, true)
        ..setFolderOpen(clients.id, true);
      pinCovers();
      await tester.pumpAndSettle();
      for (final title in ['Lisbon budget', 'Dentist']) {
        await tester.tap(
          find.descendant(
            of: find.byType(Sidebar),
            matching: find.byWidgetPredicate(
              (widget) => widget is NoteRow && widget.note.id == ids[title],
            ),
          ),
        );
        await tester.pumpAndSettle();
      }
      goldenPrefs.foldersShown = true;
      await tester.pumpAndSettle();
      final drag = await tester.startGesture(
        tester.getCenter(
          find.descendant(
            of: find.byType(NoteTabRow),
            matching: find.text('Dentist'),
          ),
        ),
        kind: PointerDeviceKind.mouse,
      );
      await drag.moveBy(const Offset(0, 60));
      await tester.pump();
      await drag.moveTo(
        tester.getCenter(find.byKey(ValueKey('notebook-row-${personal.id}'))),
      );
      await tester.pumpAndSettle();
      await expectLater(
        find.byType(KapyNotesApp),
        matchesGoldenFile(
          'goldens/desktop_${brightness.name}_folders_tab_drag.png',
        ),
      );
      await drag.up();
      await tester.pumpAndSettle();
      expect(goldenFolders.tree.folderOf(ids['Dentist']!), personal.id);
      await expectLater(
        find.byType(KapyNotesApp),
        matchesGoldenFile(
          'goldens/desktop_${brightness.name}_folders_tab_moved.png',
        ),
      );
    });
  }

  // r5's folder in a tab (26IU-0) with KAPY-72's Add notes beside it (d1): a
  // note's tab and the folder's in front, the page with the folder inside as
  // a card and the notes at any depth, the folder marked in the tree, and the
  // notes in no folder at the right, one ticked.
  testWidgets('desktop dark folder in a tab', (tester) async {
    await pumpForGolden(
      tester,
      size: const Size(1440, 900),
      brightness: Brightness.dark,
      withNote: false,
    );
    final folders = goldenFolders;
    final work = folders.create('Work')!;
    final clients = folders.create('Clients', parentId: work.id)!;
    final acme = folders.create('Acme', parentId: clients.id)!;
    final placed = {
      'Acme kickoff\nScope, dates and the first invoice': acme,
      'Invoice, March\nSent on the 3rd': acme,
      'Logo feedback\nVoice note': acme,
      'Roadmap\nQ1 themes': folders.create('Product', parentId: work.id),
      'Gym plan\nVoice note': folders.create('Personal'),
      'Reading list\nThe Overstory, Piranesi': folders.create('Reading'),
      'Pricing ideas\n1,799 INR': clients,
      'Call with Arjun\nPricing page by Friday': clients,
      'Dentist\nThursday 4pm': null,
      'Morning pages\nSlept badly, but the walk helped': null,
    };
    for (final MapEntry(key: body, value: folder) in placed.entries) {
      final note = goldenNotes.create(body: body);
      if (folder != null) folders.file([note.id], folder.id);
    }
    goldenPrefs
      ..setFolderOpen(work.id, true)
      ..setFolderOpen(clients.id, true);
    pinCovers();
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(Sidebar),
        matching: find.text('Call with Arjun'),
      ),
    );
    await tester.pumpAndSettle();
    goldenPrefs.foldersShown = true;
    await tester.pumpAndSettle();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.tap(find.byKey(ValueKey('notebook-row-${clients.id}')));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(NoteTabRow),
        matching: find.text('Clients'),
      ),
    );
    await tester.pumpAndSettle();
    final dentist = goldenNotes.notes.singleWhere(
      (note) => note.title == 'Dentist',
    );
    await tester.tap(find.byKey(ValueKey('add-note-${dentist.id}')));
    await tester.pumpAndSettle();
    await expectLater(
      find.byType(KapyNotesApp),
      matchesGoldenFile('goldens/desktop_dark_folder_in_a_tab.png'),
    );
  });

  // Mon 31, a day with notes, its tabs all closed while it stays shown: the
  // day's page lists its notes, each a click from opening, over New note,
  // rather than looking like a day with none (KAPY-153).
  for (final brightness in Brightness.values) {
    testWidgets('desktop ${brightness.name}, a day with notes and no tab', (
      tester,
    ) async {
      await pumpForGolden(
        tester,
        size: const Size(1280, 800),
        brightness: brightness,
        withWeek: true,
        withDays: true,
      );
      await pickDay(tester, DateTime(2026, 8, 31));
      await tester.pumpAndSettle();
      final listed = find.byWidgetPredicate(
        (widget) =>
            widget.key is ValueKey<String> &&
            (widget.key! as ValueKey<String>).value.startsWith(
              'day-page-note-',
            ),
      );
      for (var closed = 0; closed < 12 && listed.evaluate().isEmpty; closed++) {
        final id = tester.widget<NoteTabRow>(find.byType(NoteTabRow)).activeId;
        await tester.tap(find.byKey(ValueKey('close-tab-$id')));
        await tester.pumpAndSettle();
      }
      expect(find.text('Monday, 31 August'), findsOneWidget);
      expect(listed, findsWidgets);
      await expectLater(
        find.byType(KapyNotesApp),
        matchesGoldenFile(
          'goldens/desktop_${brightness.name}_day_page_notes.png',
        ),
      );
    });
  }

  // The pinned cards Paper's 5TS-0 draws: a checklist under a title too
  // long for one line, View all at the heading's end, and amounts in mono.
  // r5's week in row 1, to header r3 and Day cell r2: Mon 31 picked, so its
  // notes are lit in the whole list while the tab and the note stay as they
  // were, and the fill has left today, whose weekday stays sage.
  for (final brightness in Brightness.values) {
    testWidgets('desktop ${brightness.name} week, a day picked', (
      tester,
    ) async {
      await pumpForGolden(
        tester,
        size: const Size(1280, 800),
        brightness: brightness,
        withWeek: true,
      );
      await pickDay(tester, DateTime(2026, 8, 31));
      await tester.pumpAndSettle();
      await expectLater(
        find.byType(KapyNotesApp),
        matchesGoldenFile(
          'goldens/desktop_${brightness.name}_week_day_picked.png',
        ),
      );
    });
  }

  // The month under "Aug–Sep ▾", on the picked day's month, with the days
  // that have notes brighter and September still to come.
  testWidgets('desktop dark week, the month open', (tester) async {
    await pumpForGolden(
      tester,
      size: const Size(1280, 800),
      brightness: Brightness.dark,
      withWeek: true,
    );
    await pickDay(tester, DateTime(2026, 8, 31));
    await openDayMonth(tester, DateTime(2026, 8, 31));
    await expectLater(
      find.byType(KapyNotesApp),
      matchesGoldenFile('goldens/desktop_dark_week_month_open.png'),
    );
  });

  // Liquid Glass, the Final Mac set (M1): the window's one toolbar row of
  // capsules beside the inset sidebar pane, at rest, with the day navigator
  // grown out of the date, and folded once the page is scrolled down. Glass
  // on macOS 26 and on an iPad with iPadOS 26, where a finger finds 44 pt
  // targets; Increase Contrast's outlined row; and the solid row on Windows,
  // with its own caption buttons at the far right, and on Linux, under the
  // system's title bar.
  for (final brightness in Brightness.values) {
    final b = brightness.name;
    for (final (device, platform, size) in const [
      ('macos26', TargetPlatform.macOS, Size(1440, 900)),
      ('ipad26', TargetPlatform.iOS, Size(1180, 820)),
    ]) {
      for (final state in ['rest', 'navigator', 'scrolled']) {
        testWidgets('desktop $b glass row, $device, $state', (tester) async {
          AppPlatform.debugAppleVersionOverride = 26;
          addTearDown(() => AppPlatform.debugAppleVersionOverride = null);
          await pumpForGolden(
            tester,
            size: size,
            brightness: brightness,
            withWeek: true,
            platform: platform,
          );
          switch (state) {
            case 'navigator':
              await tester.tap(find.byKey(const ValueKey('day-strip-date')));
              await tester.pumpAndSettle();
              expect(
                find.byKey(const ValueKey('day-strip-month')),
                findsOneWidget,
              );
            case 'scrolled':
              final page = tester.getCenter(
                find.byKey(const ValueKey('page-pane')),
              );
              for (var step = 0; step < 6; step++) {
                await tester.sendEventToBinding(
                  PointerScrollEvent(
                    position: page,
                    kind: PointerDeviceKind.mouse,
                    scrollDelta: const Offset(0, 80),
                  ),
                );
                await tester.pump(const Duration(milliseconds: 50));
              }
              await tester.pumpAndSettle();
              expect(
                find.byKey(const ValueKey('note-tabs-folded')),
                findsOneWidget,
              );
          }
          await expectLater(
            find.byType(KapyNotesApp),
            matchesGoldenFile(
              'goldens/desktop_${b}_glass_${device}_$state.png',
            ),
          );
        });
      }
    }

    // Final M2 and M4 on glass: Quick find over the page, and When over the
    // note it reminds about.
    testWidgets('desktop $b glass Quick find, macos26', (tester) async {
      AppPlatform.debugAppleVersionOverride = 26;
      addTearDown(() => AppPlatform.debugAppleVersionOverride = null);
      await pumpForGolden(
        tester,
        size: const Size(1440, 900),
        brightness: brightness,
        withTasks: true,
        platform: TargetPlatform.macOS,
      );
      await tester.tap(find.byKey(const ValueKey('kapy-page-bar')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('command-menu-field')),
        'lis',
      );
      await tester.pumpAndSettle();
      await expectLater(
        find.byType(KapyNotesApp),
        matchesGoldenFile('goldens/desktop_${b}_glass_macos26_quick_find.png'),
      );
    });

    testWidgets('desktop $b glass When, macos26', (tester) async {
      AppPlatform.debugAppleVersionOverride = 26;
      addTearDown(() => AppPlatform.debugAppleVersionOverride = null);
      await pumpForGolden(
        tester,
        size: const Size(1100, 760),
        brightness: brightness,
        platform: TargetPlatform.macOS,
      );
      final editor = find.byType(NoteEditor);
      unawaited(
        showWhen(
          tester.element(editor),
          kind: WhenFor.note,
          anchor: Rect.fromLTWH(tester.getCenter(editor).dx - 40, 60, 80, 28),
          now: () => DateTime(2026, 9, 1, 15, 38),
          onSave: (_) {},
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('when-popover')), findsOneWidget);
      await expectLater(
        find.byType(KapyNotesApp),
        matchesGoldenFile('goldens/desktop_${b}_glass_macos26_when.png'),
      );
    });

    testWidgets('desktop $b glass row, macos26, Increase Contrast', (
      tester,
    ) async {
      AppPlatform.debugAppleVersionOverride = 26;
      addTearDown(() => AppPlatform.debugAppleVersionOverride = null);
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(highContrast: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      await pumpForGolden(
        tester,
        size: const Size(1440, 900),
        brightness: brightness,
        withWeek: true,
        platform: TargetPlatform.macOS,
      );
      await expectLater(
        find.byType(KapyNotesApp),
        matchesGoldenFile('goldens/desktop_${b}_glass_macos26_contrast.png'),
      );
    });

    for (final platform in [TargetPlatform.windows, TargetPlatform.linux]) {
      testWidgets('desktop $b row, ${platform.name}', (tester) async {
        await pumpForGolden(
          tester,
          size: const Size(1440, 900),
          brightness: brightness,
          withWeek: true,
          platform: platform,
        );
        await expectLater(
          find.byType(KapyNotesApp),
          matchesGoldenFile('goldens/desktop_${b}_row_${platform.name}.png'),
        );
      });
    }
  }

  Finder tabTitled(String title) =>
      find.descendant(of: find.byType(NoteTabRow), matching: find.text(title));

  /// Mon 31 picked, whose own tabs open on Standup notes, Gym plan and Book
  /// ideas, then Book ideas brought forward and Gym plan's tab pinned from
  /// its menu.
  Future<void> openThreePinGym(WidgetTester tester) async {
    await pickDay(tester, DateTime(2026, 8, 31));
    await tester.pumpAndSettle();
    await tester.tap(tabTitled('Book ideas'));
    await tester.pumpAndSettle();
    await tester.tap(tabTitled('Gym plan'), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Keep tab on every day'));
    await tester.pumpAndSettle();
  }

  // Mon 31 picked with Gym plan pinned: its tab first, a pin in its icon's
  // place, its × as on any tab, and its menu, opened from the tab's right
  // end so that it covers none of the tab, on Keep tab on this day only.
  for (final brightness in Brightness.values) {
    testWidgets('desktop ${brightness.name} week, a day with a pinned tab', (
      tester,
    ) async {
      await pumpForGolden(
        tester,
        size: const Size(1280, 800),
        brightness: brightness,
        withWeek: true,
      );
      await openThreePinGym(tester);
      final tab = tester.getRect(
        find.ancestor(
          of: tabTitled('Gym plan'),
          matching: find.byWidgetPredicate(
            (widget) => '${widget.key}'.contains("'note-tab-"),
          ),
        ),
      );
      await tester.tapAt(
        Offset(tab.right - 1, tab.center.dy),
        buttons: kSecondaryButton,
      );
      await tester.pumpAndSettle();
      expect(find.text('Keep tab on this day only'), findsOneWidget);
      await expectLater(
        find.byType(KapyNotesApp),
        matchesGoldenFile(
          'goldens/desktop_${brightness.name}_week_day_pinned.png',
        ),
      );
    });
  }

  // The same tabs on a Mac after the window narrows to 880, too narrow for
  // all three beside + once the date leads the row over the list. Gym plan,
  // pinned, stays on the row beside Book ideas, the open tab, and Standup
  // notes folds into "1 more".
  testWidgets('desktop dark week, a pinned tab in a narrow window', (
    tester,
  ) async {
    await pumpForGolden(
      tester,
      size: const Size(1280, 800),
      brightness: Brightness.dark,
      withWeek: true,
      platform: TargetPlatform.macOS,
    );
    await openThreePinGym(tester);
    // Narrow enough that one tab folds into "+1 ⌄" beside the row's date
    // and actions: the pinned one and the open one stay.
    tester.view.physicalSize = const Size(880, 800);
    await tester.pumpAndSettle();
    expect(tabTitled('Gym plan'), findsOneWidget);
    expect(tabTitled('Book ideas'), findsOneWidget);
    expect(tabTitled('Standup notes'), findsNothing);
    expect(tabTitled('+1'), findsOneWidget);
    await expectLater(
      find.byType(KapyNotesApp),
      matchesGoldenFile('goldens/desktop_dark_week_day_pinned_narrow.png'),
    );
  });

  testWidgets('desktop dark tags', (tester) async {
    await pumpForGolden(
      tester,
      size: const Size(760, 520),
      brightness: Brightness.dark,
      withNote: false,
    );
    final work = goldenTags.create('Work')!;
    final money = goldenTags.create('Money')!;
    final travel = goldenTags.create('Travel')!;
    for (final (body, tags) in [
      ('Groceries\nMilk, eggs', <Tag>[]),
      ('land\n₹75,60,000', [money]),
      ('Trip budget\n₹28,000', [travel, money]),
      ('Reading list\nThree books', <Tag>[]),
      ('SnowSEO Issues\n☑ Crawl\n☐ Fix titles', [work]),
    ]) {
      final note = goldenNotes.create(body: body);
      goldenTags.setTags(note.id, [for (final tag in tags) tag.id]);
    }
    await tester.pumpAndSettle();
    await tester.tap(find.text('Groceries').first);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('notes-view')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('notes-filter-tags')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey('tag-filter-${work.id}')));
    await tester.pumpAndSettle();
    await expectLater(
      find.byType(KapyNotesApp),
      matchesGoldenFile('goldens/desktop_dark_tags.png'),
    );
  });

  // r4's 23HR-0: When's submenu beside the filter, with This week ticked
  // and its chip beside the filter's button.
  testWidgets('desktop dark When', (tester) async {
    await pumpForGolden(
      tester,
      size: const Size(760, 520),
      brightness: Brightness.dark,
    );
    for (final key in [
      'notes-view',
      'notes-filter-when',
      'notes-filter-when-thisWeek',
      'notes-view',
      'notes-filter-when',
    ]) {
      await tester.tap(find.byKey(ValueKey(key)));
      await tester.pumpAndSettle();
    }
    await expectLater(
      find.byType(KapyNotesApp),
      matchesGoldenFile('goldens/desktop_dark_when.png'),
    );
  });

  testWidgets('desktop dark note with images', (tester) async {
    await pumpForGolden(
      tester,
      size: const Size(760, 780),
      brightness: Brightness.dark,
      withImages: true,
    );
    await expectLater(
      find.byType(KapyNotesApp),
      matchesGoldenFile('goldens/desktop_dark_images.png'),
    );
  });

  testWidgets('desktop dark blank note sample', (tester) async {
    await pumpForGolden(
      tester,
      size: const Size(760, 520),
      brightness: Brightness.dark,
      blankNote: true,
    );
    await expectLater(
      find.byType(KapyNotesApp),
      matchesGoldenFile('goldens/desktop_dark_blank_note.png'),
    );
  });

  testWidgets('desktop dark selection bubble', (tester) async {
    // With the list put away, so the whole note fits the page and the word
    // to select is on screen rather than scrolled above it.
    await pumpForGolden(
      tester,
      size: const Size(760, 520),
      brightness: Brightness.dark,
      sidebarVisible: false,
    );
    final note = NoteDriver(
      tester,
      find.descendant(of: find.byType(NoteEditor), matching: noteField),
    );
    final targetStart = _body.indexOf('Hotel');
    final wordBox = note
        .boxesFor(
          TextSelection(
            baseOffset: targetStart,
            extentOffset: targetStart + 'Hotel'.length,
          ),
        )
        .first;
    final start = note.toGlobal(
      Offset(wordBox.left + 1, (wordBox.top + wordBox.bottom) / 2),
    );
    final mouse = await tester.startGesture(
      start,
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump();
    await mouse.up();
    await tester.pump(const Duration(milliseconds: 100));
    await mouse.down(start);
    await tester.pump();
    await mouse.up();
    await mouse.removePointer();
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpAndSettle();
    expect(note.value.selection.isCollapsed, isFalse);
    final bubble = tester.getRect(
      find.byKey(const ValueKey('selection-bubble')),
    );
    expect(bubble.top, greaterThanOrEqualTo(0));
    expect(bubble.right, lessThanOrEqualTo(760));
    await expectLater(
      find.byType(KapyNotesApp),
      matchesGoldenFile('goldens/desktop_dark_selection_bubble.png'),
    );
  });

  Future<void> findInNote(WidgetTester tester, String words) async {
    tester.state<NoteEditorState>(find.byType(NoteEditor)).openFind();
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('note-find-field')),
      words,
    );
    await tester.pumpAndSettle();
  }

  // ⌘F in a note: the find bar across the top of the page, on the second of
  // three matches, that one filled as the selection is and the others in
  // clay. In a page as narrow as the notes list leaves it, and a wide one.
  for (final brightness in Brightness.values) {
    for (final (width, size) in [
      ('narrow', const Size(760, 520)),
      ('wide', const Size(1440, 900)),
    ]) {
      testWidgets('desktop ${brightness.name}, finding in a note, $width', (
        tester,
      ) async {
        await pumpForGolden(tester, size: size, brightness: brightness);
        await findInNote(tester, 'eur');
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(find.text('2 of 3'), findsOneWidget);
        await expectLater(
          find.byType(KapyNotesApp),
          matchesGoldenFile(
            'goldens/desktop_${brightness.name}_find_in_note_$width.png',
          ),
        );
      });
    }
  }

  testWidgets('desktop dark, finding nothing in a note', (tester) async {
    await pumpForGolden(
      tester,
      size: const Size(760, 520),
      brightness: Brightness.dark,
    );
    await findInNote(tester, 'porto');
    expect(find.text('No matches'), findsOneWidget);
    await expectLater(
      find.byType(KapyNotesApp),
      matchesGoldenFile('goldens/desktop_dark_find_in_note_none.png'),
    );
  });

  testWidgets('desktop dark, sidebar collapsed', (tester) async {
    // The page starts a margin in from the rail, as in Paper's window with
    // the list hidden. The caret stays put, shown, rather than blink into or
    // out of the picture.
    EditableText.debugDeterministicCursor = true;
    addTearDown(() => EditableText.debugDeterministicCursor = false);
    await pumpForGolden(
      tester,
      size: const Size(760, 520),
      brightness: Brightness.dark,
    );
    goldenPrefs.toggleSidebar();
    await tester.pumpAndSettle();
    await expectLater(
      find.byType(KapyNotesApp),
      matchesGoldenFile('goldens/desktop_dark_collapsed.png'),
    );
  });

  testWidgets('desktop dark settings', (tester) async {
    await pumpForGolden(
      tester,
      size: const Size(760, 520),
      brightness: Brightness.dark,
    );
    await tapSettings(tester);
    await tester.pumpAndSettle();
    await expectLater(
      find.byType(KapyNotesApp),
      matchesGoldenFile('goldens/desktop_dark_settings.png'),
    );
  });

  testWidgets('Windows desktop dark settings stays comfortably readable', (
    tester,
  ) async {
    await pumpForGolden(
      tester,
      size: const Size(760, 520),
      brightness: Brightness.dark,
      platform: TargetPlatform.windows,
    );
    await tapSettings(tester);
    await tester.pumpAndSettle();
    await expectLater(
      find.byType(KapyNotesApp),
      matchesGoldenFile('goldens/desktop_windows_dark_settings.png'),
    );
  });

  testWidgets('Windows pending update stays concise and readable', (
    tester,
  ) async {
    await pumpForGolden(
      tester,
      size: const Size(760, 520),
      brightness: Brightness.dark,
      platform: TargetPlatform.windows,
      withUpdates: true,
      updateAvailable: true,
    );
    await tapSettings(tester);
    await tester.pumpAndSettle();
    await warmAppLogo(tester);
    expect(find.byType(AppLogo), findsOneWidget);
    await expectLater(
      find.byType(KapyNotesApp),
      matchesGoldenFile('goldens/desktop_windows_dark_update.png'),
    );
  });

  // The bottom of the Notes pane, scrolled to its end.
  testWidgets('desktop dark settings, notes scrolled', (tester) async {
    await pumpForGolden(
      tester,
      size: const Size(760, 520),
      brightness: Brightness.dark,
    );
    await tapSettings(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('settings-section-notes')));
    await tester.pumpAndSettle();
    final pane = tester.state<ScrollableState>(
      find
          .ancestor(
            of: find.byKey(const ValueKey('paper-setting')),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    pane.position.jumpTo(pane.position.maxScrollExtent);
    await tester.pumpAndSettle();
    await expectLater(
      find.byType(KapyNotesApp),
      matchesGoldenFile('goldens/desktop_dark_settings_notes_end.png'),
    );
  });

  testWidgets('desktop dark settings, shortcuts', (tester) async {
    await pumpForGolden(
      tester,
      size: const Size(760, 520),
      brightness: Brightness.dark,
    );
    await tapSettings(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('settings-section-shortcuts')));
    await tester.pumpAndSettle();
    await expectLater(
      find.byType(KapyNotesApp),
      matchesGoldenFile('goldens/desktop_dark_settings_shortcuts.png'),
    );
  });

  testWidgets('desktop dark settings, about', (tester) async {
    await pumpForGolden(
      tester,
      size: const Size(760, 520),
      brightness: Brightness.dark,
      withUpdates: true,
    );
    await tapSettings(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('settings-section-about')));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('settings-pane-title')))
          .data,
      'About',
      reason: 'the tap reached About, so the golden shows its pane',
    );
    await warmAppLogo(tester);
    await expectLater(
      find.byType(KapyNotesApp),
      matchesGoldenFile('goldens/desktop_dark_settings_about.png'),
    );
  });

  // S2 and S3 of p-J-0, the boards for Settings, at the window they are
  // drawn in: signed in, so the sidebar has every category.
  for (final (pane, brightness) in const [
    ('appearance', Brightness.light),
    ('appearance', Brightness.dark),
    ('notes', Brightness.dark),
  ]) {
    testWidgets('desktop ${brightness.name} settings, $pane', (tester) async {
      await pumpForGolden(
        tester,
        size: const Size(1440, 900),
        brightness: brightness,
        withUpdates: true,
        signedIn: true,
      );
      await tapSettings(tester);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ValueKey('settings-section-$pane')));
      await tester.pumpAndSettle();
      for (final key in const [
        'settings-section-account',
        'settings-section-sharing',
        'settings-section-about',
      ]) {
        expect(find.byKey(ValueKey(key)), findsOneWidget);
      }
      await expectLater(
        find.byType(KapyNotesApp),
        matchesGoldenFile(
          'goldens/desktop_${brightness.name}_settings_$pane.png',
        ),
      );
    });
  }

  // F12 of the calendar boards: Settings › Calendars on a Mac, with Apple
  // Calendar on, a Google and an Outlook account, and Work's colours open.
  for (final brightness in Brightness.values) {
    testWidgets('desktop ${brightness.name} settings, calendars', (
      tester,
    ) async {
      final keychain = MemorySecureStore();
      await connectAccounts(keychain, [googleAccount(), outlookAccount]);
      final work = calendar(googleAccount(), 'work', 'Work', color: workColor);
      final source = fakeSource(
        keychain: keychain,
        device: FakeDeviceCalendar(access: PermissionState.allowed)
          ..list = [
            for (final (id, name, color) in const [
              ('home', 'Home', Color(0xFF5FA071)),
              ('family', 'Family', Color(0xFFC46F84)),
              ('holidays', 'Holidays in India', Color(0xFFC9A447)),
            ])
              CalendarInfo(
                kind: CalendarKind.apple,
                accountId: deviceAccountId,
                id: id,
                name: name,
                color: color,
              ),
          ],
        readers: {
          googleAccount().key: FakeReader([work]),
          outlookAccount.key: FakeReader([
            calendar(outlookAccount, 'team', 'Team', color: teamColor),
          ]),
        },
        providers: [
          testProvider(CalendarKind.google),
          testProvider(CalendarKind.outlook),
        ],
      );
      addTearDown(source.dispose);
      source.prefs.deviceCalendarsOn = true;
      await pumpForGolden(
        tester,
        size: const Size(1440, 900),
        brightness: brightness,
        withUpdates: true,
        signedIn: true,
        platform: TargetPlatform.macOS,
        calendars: source,
      );
      await tapSettings(tester);
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('settings-section-calendars')),
      );
      await tester.pumpAndSettle();
      final holidays = source.deviceCalendars.firstWhere(
        (c) => c.id == 'holidays',
      );
      source.setShown(holidays, false);
      await tester.tap(find.bySemanticsLabel('Colour for Work'));
      await tester.pumpAndSettle();
      await expectLater(
        find.byType(KapyNotesApp),
        matchesGoldenFile(
          'goldens/desktop_${brightness.name}_settings_calendars.png',
        ),
      );
    });
  }

  // KAPY-35 rc-log492: the meeting-start reminder on while this Mac's
  // notifications are off, which says so under the row.
  for (final brightness in Brightness.values) {
    testWidgets("desktop ${brightness.name} settings, calendars, meeting "
        "reminders can't show", (tester) async {
      final source = fakeSource(keychain: MemorySecureStore());
      addTearDown(source.dispose);
      final reminders = ReminderScheduler(
        host: FakeHost(),
        store: MemoryStore(),
        read: () => const [],
      );
      addTearDown(reminders.dispose);
      await reminders.askPermission();
      reminders.canNotify.value = false;
      await pumpForGolden(
        tester,
        size: const Size(1440, 900),
        brightness: brightness,
        signedIn: true,
        platform: TargetPlatform.macOS,
        calendars: source,
        reminders: reminders,
      );
      await tapSettings(tester);
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('settings-section-calendars')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('calendars-meeting-start')));
      await tester.pumpAndSettle();
      final line = find.byKey(
        const ValueKey('calendars-meeting-start-cant-remind'),
      );
      await tester.ensureVisible(line);
      await tester.pumpAndSettle();
      await expectLater(
        find.byType(KapyNotesApp),
        matchesGoldenFile(
          'goldens/desktop_${brightness.name}_settings_calendars_cant_remind.png',
        ),
      );
    });
  }

  // KAP-948: Meeting notes with the reminder on, its When row set to 10
  // minutes before and its menu open, on a Mac and an iPhone in both themes.
  for (final (platform, size) in const [
    (TargetPlatform.macOS, Size(1440, 900)),
    (TargetPlatform.iOS, Size(393, 852)),
  ]) {
    final device = platform == TargetPlatform.macOS ? 'desktop' : 'iphone';
    for (final brightness in Brightness.values) {
      testWidgets('$device ${brightness.name} settings, calendars, when a '
          'meeting reminds', (tester) async {
        final source = fakeSource(keychain: MemorySecureStore());
        addTearDown(source.dispose);
        source.prefs
          ..meetingReminders = true
          ..meetingLead = const Duration(minutes: 10);
        final reminders = ReminderScheduler(
          host: FakeHost(),
          store: MemoryStore(),
          read: () => const [],
        );
        addTearDown(reminders.dispose);
        await reminders.askPermission();
        await pumpForGolden(
          tester,
          size: size,
          brightness: brightness,
          signedIn: platform == TargetPlatform.macOS,
          platform: platform,
          calendars: source,
          reminders: reminders,
        );
        if (platform == TargetPlatform.macOS) {
          await tapSettings(tester);
          await tester.pumpAndSettle();
          await tester.tap(
            find.byKey(const ValueKey('settings-section-calendars')),
          );
        } else {
          for (final key in [
            'note-back',
            'phone-account',
            'settings-section-calendars',
          ]) {
            await tester.tap(find.byKey(ValueKey(key)));
            await tester.pumpAndSettle();
          }
        }
        await tester.pumpAndSettle();
        final button = find.byKey(
          const ValueKey('calendars-meeting-lead-button'),
        );
        await tester.ensureVisible(button);
        await tester.pumpAndSettle();
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('calendars-meeting-lead')),
            matching: find.text('10 minutes before'),
          ),
          findsOneWidget,
        );
        await tester.tap(button);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('calendars-meeting-lead-60')),
          findsOneWidget,
        );
        await expectLater(
          find.byType(KapyNotesApp),
          matchesGoldenFile(
            'goldens/${device}_${brightness.name}_settings_meeting_reminder.png',
          ),
        );
      });
    }
  }

  // Settings › Calendars on a phone: an iPhone's Apple Calendar in dark,
  // and an Android phone's own calendars in light, each with what it can
  // connect besides.
  for (final (platform, kind, brightness) in const [
    (TargetPlatform.iOS, CalendarKind.apple, Brightness.dark),
    (TargetPlatform.android, CalendarKind.android, Brightness.light),
  ]) {
    final phone = platform == TargetPlatform.iOS ? 'iphone' : 'android';
    testWidgets('$phone ${brightness.name} settings, calendars', (
      tester,
    ) async {
      final keychain = MemorySecureStore();
      await connectAccounts(keychain, [outlookAccount]);
      final source = fakeSource(
        keychain: keychain,
        device: FakeDeviceCalendar(access: PermissionState.allowed, kind: kind)
          ..list = [
            for (final (id, name, color) in const [
              ('home', 'Home', Color(0xFF5FA071)),
              ('family', 'Family', Color(0xFFC46F84)),
            ])
              CalendarInfo(
                kind: kind,
                accountId: deviceAccountId,
                id: id,
                name: name,
                color: color,
              ),
          ],
        readers: {
          outlookAccount.key: FakeReader([
            calendar(outlookAccount, 'team', 'Team', color: teamColor),
          ]),
        },
        providers: [
          if (kind == CalendarKind.apple) testProvider(CalendarKind.google),
          testProvider(CalendarKind.outlook),
        ],
      );
      addTearDown(source.dispose);
      source.prefs.deviceCalendarsOn = true;
      await pumpForGolden(
        tester,
        size: const Size(393, 852),
        brightness: brightness,
        platform: platform,
        calendars: source,
      );
      for (final key in [
        'note-back',
        'phone-account',
        'settings-section-calendars',
      ]) {
        await tester.tap(find.byKey(ValueKey(key)));
        await tester.pumpAndSettle();
      }
      expect(
        find.text(phone == 'iphone' ? 'On this iPhone' : 'On this phone'),
        findsOneWidget,
      );
      await expectLater(
        find.byType(KapyNotesApp),
        matchesGoldenFile(
          'goldens/${phone}_${brightness.name}_settings_calendars.png',
        ),
      );
    });
  }

  // Phone · v2 on the three phones it is drawn for, an iPhone 15, a Pixel 8
  // and an iPhone SE, every screen and menu in both themes. A golden has no
  // keyboard to draw, so the room it takes is left empty under the page.
  for (final (phone, size, platform, keyboard) in const [
    ('iphone', Size(393, 852), TargetPlatform.iOS, 336.0),
    ('android', Size(412, 915), TargetPlatform.android, 300.0),
    ('se', Size(375, 667), TargetPlatform.iOS, 260.0),
  ]) {
    for (final brightness in Brightness.values) {
      final name = '${phone}_${brightness.name}';

      Future<void> pumpPhone(
        WidgetTester tester, {
        bool firstRun = false,
        NoteDayStore? days,
        bool signedIn = false,
        int invitations = 2,
        bool withImageStore = false,
        bool withDays = false,
        StoreUpdates? storeUpdates,
        KapyAi? kapyAi,
      }) async {
        PackageInfo.setMockInitialValues(
          appName: 'Kapy Notes',
          packageName: 'com.kapybara.kapynotes',
          version: '1.34.0',
          buildNumber: '1',
          buildSignature: '',
        );
        await pumpForGolden(
          tester,
          size: size,
          brightness: brightness,
          platform: platform,
          withNote: !firstRun,
          firstRun: firstRun,
          withPinnedNote: !firstRun,
          withTasks: !firstRun,
          withDrawings: !firstRun,
          withYesterday: !firstRun,
          days: days,
          signedIn: signedIn,
          invitations: invitations,
          withImageStore: withImageStore,
          withDays: withDays,
          storeUpdates: storeUpdates,
          kapyAi: kapyAi,
        );
      }

      /// Kapy AI on, as the ask bar's boards draw it: the box suggests and
      /// asks, with Kapy AI Cloud chosen.
      KapyAi askingAi() {
        final available = kapyAiAvailable;
        kapyAiAvailable = true;
        addTearDown(() => kapyAiAvailable = available);
        final ai = FakeKapyAi(pro: true)..set(model: KapyModel.cloud);
        addTearDown(ai.dispose);
        return ai;
      }

      Future<void> tapAndSettle(WidgetTester tester, String key) async {
        await tester.tap(find.byKey(ValueKey(key)));
        await tester.pumpAndSettle();
      }

      Future<void> matches(String screen) => expectLater(
        find.byType(KapyNotesApp),
        matchesGoldenFile('goldens/phone_${screen}_$name.png'),
      );

      // Wed 2 tapped in the page's week, a day with no notes: the day's own
      // page under its header, with its name and New note.
      testWidgets('phone a day with no notes, $name', (tester) async {
        await pumpPhone(tester, withDays: true);
        await tapAndSettle(tester, 'day-strip-2026-9-2');
        expect(find.text('Wednesday, 2 September'), findsOneWidget);
        await matches('day_page');
      });

      testWidgets('phone first launch, $name', (tester) async {
        await pumpPhone(tester, firstRun: true);
        await matches('first_launch');
      });

      testWidgets('phone page with the keyboard up, $name', (tester) async {
        // With the store pictures go in, as in the app, so Attach at the
        // start of the bar is drawn as people see it rather than dimmed.
        await pumpPhone(tester, withImageStore: true);
        tester
            .state<NoteEditorState>(find.byType(NoteEditor))
            .beginAppendSession();
        tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
        addTearDown(tester.view.resetViewInsets);
        await tester.pumpAndSettle();
        await matches('page');
      });

      // More tabs than the row can show, the one open in the middle, so both
      // ends fade into the page behind the row (KAP-813).
      testWidgets('phone page, tabs past both ends, $name', (tester) async {
        await pumpPhone(tester);
        String open() =>
            tester.widget<PhoneTabRow>(find.byType(PhoneTabRow)).open!;
        final titles = [
          'Flat move',
          'Standup notes',
          'Lisbon trip',
          'Reading list',
          'Gift ideas',
        ];
        final ids = <String>[];
        for (final title in titles) {
          await tester.tap(find.byKey(const ValueKey('phone-tabs-new')));
          await tester.pumpAndSettle();
          ids.add(open());
          goldenNotes.updateBody(open(), '$title\n');
          await tester.pumpAndSettle();
        }
        final middle = find.byKey(ValueKey('phone-tab-${ids[1]}'));
        await tester.ensureVisible(middle);
        await tester.pumpAndSettle();
        await tester.tap(middle);
        await tester.pumpAndSettle();
        expect(open(), ids[1]);
        final fades = find.descendant(
          of: find.byType(PhoneTabRow),
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is DecoratedBox &&
                widget.decoration is BoxDecoration &&
                (widget.decoration as BoxDecoration).gradient != null,
          ),
        );
        expect(fades, findsNWidgets(2));
        await matches('page_tabs_scrolled');
      });

      // As M09 draws it: a note given a day two days on, so the menu opens
      // on Move to another day and Remove day.
      // The header's total marked for the line it cannot join, with the
      // plain numbers counted in euros.
      if (phone == 'iphone') {
        testWidgets('phone page, a money total with plain numbers, $name', (
          tester,
        ) async {
          await pumpPhone(tester);
          // The page a phone opens on.
          goldenNotes.updateBody(
            goldenNotes.notes.firstWhere((note) => note.title == 'Today').id,
            'Flat move\ndeposit = 2000 eur\nrent: 1200\nfood: 300\n'
            'boxes = 4 kg',
          );
          await tester.pumpAndSettle();
          await matches('money_total');
        });
      }

      testWidgets('phone page menu, $name', (tester) async {
        await pumpPhone(tester, withDays: true);
        final body = openNoteBody(tester);
        final open = goldenNotes.notes.firstWhere(
          (note) => note.body.trimRight() == body,
        );
        goldenDays.setDay(open.id, DateTime(2026, 9, 3));
        await tester.pumpAndSettle();
        await tapAndSettle(tester, 'page-more');
        final items = [
          for (final value in ['day', 'undate', 'pin'])
            tester.getRect(find.byKey(ValueKey('page-more-$value'))).top,
        ];
        expect(items, orderedEquals([...items]..sort()));
        await matches('page_menu');
      });

      if (phone != 'se') {
        testWidgets('phone export chooser, $name', (tester) async {
          await pumpPhone(tester);
          await tapAndSettle(tester, 'page-more');
          await saveAsFile(tester);
          await matches('export_chooser');
        });
      }

      testWidgets('phone notes home, $name', (tester) async {
        await pumpPhone(tester);
        await tapAndSettle(tester, 'note-back');
        await matches('notes_home');
      });

      // At rest with Kapy AI on, the bar reads "Search or ask Kapy" (B7).
      testWidgets('phone notes home, Kapy AI on, $name', (tester) async {
        await pumpPhone(tester, kapyAi: askingAi());
        await tapAndSettle(tester, 'note-back');
        expect(find.text('Search or ask Kapy'), findsOneWidget);
        await matches('notes_home_asking');
      });

      // Liquid Glass P1 on an iPhone with iOS 26: the bar and its + as
      // glass over the list, shrunk once the list is scrolled down, and
      // under Increase Contrast solid with an outline. Older iOS, Android
      // and Reduce Transparency are the solid bar of every other golden.
      if (phone == 'iphone') {
        for (final (look, contrast, shrunk) in const [
          ('glass', false, false),
          ('glass_shrunk', false, true),
          ('contrast', true, false),
        ]) {
          testWidgets('phone notes home, $look bar, $name', (tester) async {
            AppPlatform.debugAppleVersionOverride = 26;
            addTearDown(() => AppPlatform.debugAppleVersionOverride = null);
            if (contrast) {
              tester.platformDispatcher.accessibilityFeaturesTestValue =
                  const FakeAccessibilityFeatures(highContrast: true);
              addTearDown(
                tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
              );
            }
            await pumpPhone(tester);
            await tapAndSettle(tester, 'note-back');
            if (shrunk) {
              await tester.drag(
                find.byType(Scrollable).hitTestable().first,
                const Offset(0, -120),
              );
              await tester.pumpAndSettle();
              expect(
                find.byKey(const ValueKey('phone-bar-shrunk')),
                findsOneWidget,
              );
            }
            await matches('notes_home_${look}_bar');
          });
        }
      }

      if (phone == 'iphone') {
        testWidgets('phone note rows with what they hold, $name', (
          tester,
        ) async {
          await pumpForGolden(
            tester,
            size: size,
            brightness: brightness,
            platform: platform,
            withNote: false,
            withTasks: true,
            withTodayRows: true,
          );
          final home = find.byKey(const ValueKey('note-back'));
          if (home.evaluate().isNotEmpty) {
            await tapAndSettle(tester, 'note-back');
          }
          expect(find.byType(NoteRow), findsNWidgets(3));
          expect(
            find.byKey(const ValueKey('note-row-holds')),
            findsNWidgets(2),
            reason: 'the recording and the checklist each take a third line',
          );
          await matches('note_rows');
        });

        testWidgets('phone note rows with markdown tasks, $name', (
          tester,
        ) async {
          await pumpForGolden(
            tester,
            size: size,
            brightness: brightness,
            platform: platform,
            withNote: false,
            withTasks: true,
            withTodayRows: true,
            markdownTasks: true,
          );
          final back = find.byKey(const ValueKey('note-back'));
          if (back.evaluate().isNotEmpty) {
            await tapAndSettle(tester, 'note-back');
          }
          final renewal = find.widgetWithText(NoteRow, 'Renewal notes');
          expect(
            find.descendant(
              of: renewal,
              matching: find.byKey(const ValueKey('note-row-holds')),
            ),
            findsOneWidget,
          );
          expect(
            find.descendant(of: renewal, matching: find.text('0 of 2')),
            findsOneWidget,
          );
          await matches('note_rows_markdown');
        });
      }

      testWidgets('phone notes, two picked, $name', (tester) async {
        await pumpPhone(tester);
        await tapAndSettle(tester, 'note-back');
        final rows = find.byType(NoteRow);
        await tester.longPress(rows.last);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Select'));
        await tester.pumpAndSettle();
        await tester.tap(rows.first);
        await tester.pumpAndSettle();
        await matches('notes_picked');
      });

      testWidgets('phone notes filter, $name', (tester) async {
        await pumpPhone(tester);
        for (final tag in ['Work', 'Travel', 'Money']) {
          goldenTags.setTags(goldenNotes.notes.first.id, [
            goldenTags.create(tag)!.id,
          ]);
        }
        await tapAndSettle(tester, 'note-back');
        await openPageFilters(tester);
        await tapAndSettle(tester, 'sidebar-notes-filter');
        await matches('notes_filter');
      });

      testWidgets('phone new menu, $name', (tester) async {
        await pumpPhone(tester);
        await tapAndSettle(tester, 'note-back');
        await tester.longPress(find.byKey(const ValueKey('phone-new')));
        await tester.pumpAndSettle();
        await matches('new_menu');
      });

      // The ask bar's box over Notes (KAP-1000 B1): what Notes suggests,
      // then what typing finds, with Ask last.
      testWidgets('phone ask box, $name', (tester) async {
        await pumpPhone(tester, kapyAi: askingAi());
        await tapAndSettle(tester, 'note-back');
        await openAskBox(tester);
        await matches('ask_box');
      });

      testWidgets('phone ask box, typing, $name', (tester) async {
        await pumpPhone(tester, kapyAi: askingAi());
        await tapAndSettle(tester, 'note-back');
        await searchFromAskBar(tester, 'trip');
        await matches('ask_box_typing');
      });

      testWidgets('phone tasks, $name', (tester) async {
        await pumpPhone(tester);
        // One note, so the list keeps the order its lines read: tasks that
        // two notes add at the same golden instant tie, and fall back to
        // their random ids.
        goldenNotes.create(
          body:
              'Lisbon trip\n☐ Book the Sintra train\n☐ Pack adapters\n'
              '☐ Pay the electricity bill',
        );
        await tester.runAsync(goldenTasks.reconcileNow);
        await tester.pumpAndSettle();
        await tapAndSettle(tester, 'note-back');
        await tapAndSettle(tester, 'bar-tasks');
        await matches('tasks');
      });

      // M13 under the ask bar's box, and M13a: Do now over Up next, the line
      // after it and Later. The boards are drawn on an iPhone.
      if (phone == 'iphone') {
        Future<void> openBoardTasks(
          WidgetTester tester, {
          bool withImageStore = false,
          KapyAi? kapyAi,
        }) async {
          final days = await boardDays();
          await pumpPhone(
            tester,
            days: days,
            withImageStore: withImageStore,
            kapyAi: kapyAi,
          );
          await seedBoardTasks(tester, days);
          await tapAndSettle(tester, 'note-back');
          await tapAndSettle(tester, 'bar-tasks');
        }

        testWidgets('phone tasks, the ask box, $name', (tester) async {
          await openBoardTasks(tester, kapyAi: askingAi());
          await openAskBox(tester);
          await matches('tasks_ask_box');
        });

        testWidgets('phone tasks, Do now and Up next, $name', (tester) async {
          await openBoardTasks(tester);
          await tapAndSettle(tester, 'tasks-pair-right');
          await tapAndSettle(tester, 'tasks-pair-right');
          await tapAndSettle(tester, 'tasks-start');
          await matches('tasks_up_next');
        });

        // Tasks narrowed to a note: its name over the list opens it.
        Future<void> narrowToTrip(WidgetTester tester) async {
          await openBoardTasks(tester);
          final trip = goldenNotes.notes.firstWhere(
            (note) => note.title == 'Lisbon trip',
          );
          await openPageFilters(tester);
          await tapAndSettle(tester, 'tasks-filter-menu-${trip.id}');
        }

        testWidgets('phone tasks, narrowed to a note, $name', (tester) async {
          await narrowToTrip(tester);
          await matches('tasks_note');
        });

        testWidgets("phone tasks, a task's menu, $name", (tester) async {
          await narrowToTrip(tester);
          await tester.longPress(
            find.text('Book the Sintra train tickets').last,
          );
          await tester.pumpAndSettle();
          await matches('tasks_task_menu');
        });

        testWidgets("phone tasks, a note's menu, $name", (tester) async {
          await narrowToTrip(tester);
          await tester.longPress(
            find.byKey(const ValueKey('tasks-phone-note-title')),
          );
          await tester.pumpAndSettle();
          await matches('tasks_note_menu');
        });

        // Phone 2: the composer, with words and a description written.
        testWidgets('phone tasks, the composer, $name', (tester) async {
          await openBoardTasks(tester);
          // The keyboard, which the composer sits on.
          tester.view.viewInsets = FakeViewPadding(
            bottom: 336 * tester.view.devicePixelRatio,
          );
          addTearDown(tester.view.resetViewInsets);
          await tapAndSettle(tester, 'phone-new');
          await tester.enterText(
            find.byKey(const ValueKey('tasks-add-field')),
            'Send the slides',
          );
          await tester.enterText(
            find.byKey(const ValueKey('tasks-add-description')),
            'The new charts first',
          );
          await tester.pumpAndSettle();
          await matches('tasks_composer');
        });

        // Phone 1: a task opened in its Task sheet, its chart between the
        // lines of its description.
        testWidgets('phone tasks, a task\'s sheet, $name', (tester) async {
          await openBoardTasks(tester, withImageStore: true);
          final call = goldenNotes.notes.firstWhere(
            (note) => note.title == 'Call with Arjun',
          );
          final body =
              '${call.body}\n'
              '  Slides 1 to 6 are done. The charts need the new numbers '
              'from Finance.\n'
              '  \u{FFFC}\n'
              '  Send it before the 17:00 review.';
          goldenNotes.updateDocument(call.id, body, call.formats, [
            ...call.attachments,
            NoteImageRef(
              offset: body.indexOf('\u{FFFC}'),
              hash: _deckHash,
              key: Uint8List(32),
              mime: 'image/png',
              width: 600,
              height: 288,
              bytes: 4096,
            ),
          ]);
          await tester.runAsync(goldenTasks.reconcileNow);
          await tester.pumpAndSettle();
          final deck = find.text('Send the deck').last;
          await tester.ensureVisible(deck);
          await tester.pumpAndSettle();
          await tester.tap(deck);
          await tester.pumpAndSettle();
          expect(find.byKey(const ValueKey('task-sheet')), findsOneWidget);
          await _warmVisibleNoteImages(tester);
          unawaited(tester.binding.reassembleApplication());
          await tester.pumpAndSettle();
          expect(
            find.byWidgetPredicate(
              (widget) => widget is Image && widget.image is NoteImageProvider,
            ),
            findsOneWidget,
          );
          await matches('tasks_task_sheet');
        });
      }

      testWidgets('phone drawings, $name', (tester) async {
        await pumpPhone(tester);
        await tapAndSettle(tester, 'note-back');
        await tapAndSettle(tester, 'sidebar-menu');
        await tapAndSettle(tester, 'sidebar-place-drawings');
        await matches('drawings');
      });

      // KAP-1004: the Notebooks sidebar over Notes, its notebooks as a list
      // and as covers, and at the largest text across the whole phone.
      /// The sidebar boards' notebooks: Trips, open, with Lisbon's two notes
      /// in it, then Work and Reading.
      void seedNotebooks() {
        final trips = goldenFolders.create('Trips')!;
        goldenFolders.setLook(trips.id, const NotebookLook('sea'));
        final lisbon = goldenFolders.create('Lisbon', parentId: trips.id)!;
        // Every cover set, as one left to the notebook's random id would
        // change from one render to the next.
        goldenFolders.setLook(lisbon.id, const NotebookLook('lilac'));
        final work = goldenFolders.create('Work')!;
        goldenFolders.setLook(work.id, const NotebookLook('slate'));
        final reading = goldenFolders.create('Reading')!;
        goldenFolders.setLook(
          reading.id,
          const NotebookLook('wheat', pattern: 'stripes'),
        );
        goldenPrefs.setFolderOpen(trips.id, true);
        goldenFolders.file([
          for (final body in [
            'Lisbon trip planning in October, flights and stays\nTAP',
            'Sintra day\nTrain at nine',
          ])
            goldenNotes.create(body: body).id,
        ], lisbon.id);
      }

      for (final view in ['list', 'grid', 'largest_text']) {
        testWidgets('phone notebooks sidebar, $view, $name', (tester) async {
          if (view == 'largest_text') {
            tester.platformDispatcher.textScaleFactorTestValue = 2;
            addTearDown(
              tester.platformDispatcher.clearTextScaleFactorTestValue,
            );
          }
          await pumpPhone(tester);
          goldenPrefs.notebooksGrid = view == 'grid';
          seedNotebooks();
          await tapAndSettle(tester, 'note-back');
          await tapAndSettle(tester, 'sidebar-menu');
          await matches('notebooks_sidebar_$view');
        });
      }

      // KAP-1004: signed in, with one invitation waiting, so the sidebar
      // has Shared and its dot.
      if (phone == 'iphone') {
        testWidgets('phone notebooks sidebar, shared, $name', (tester) async {
          await pumpPhone(tester, signedIn: true, invitations: 1);
          seedNotebooks();
          await tapAndSettle(tester, 'note-back');
          await tapAndSettle(tester, 'sidebar-menu');
          expect(
            find.byKey(const ValueKey('sidebar-place-shared')),
            findsOneWidget,
          );
          expect(
            find.byKey(const ValueKey('sidebar-shared-dot')),
            findsOneWidget,
          );
          await matches('notebooks_sidebar_shared');
        });
      }

      // M16: signed in, with the mode chosen rather than followed, as the
      // board has it, and this version's notes not yet looked at.
      testWidgets('phone settings, $name', (tester) async {
        await pumpPhone(tester, signedIn: true);
        goldenPrefs.appearance = brightness == Brightness.dark
            ? AppearanceMode.dark
            : AppearanceMode.light;
        await tapAndSettle(tester, 'note-back');
        await tapAndSettle(tester, 'phone-account');
        for (final text in [
          'Sam',
          platform == TargetPlatform.android
              ? 'Pro · Synced'
              : 'Account & sync · Pro · Synced',
          "What's new",
          'Version 1.34.0',
        ]) {
          expect(find.text(text), findsOneWidget);
        }
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('settings-section-sharing')),
            matching: find.text('2'),
          ),
          findsOneWidget,
          reason: 'the two invitations waiting are a badge on Sharing',
        );
        await matches('settings');
      });

      testWidgets('phone settings, a category opened, $name', (tester) async {
        await pumpPhone(tester);
        await tapAndSettle(tester, 'note-back');
        await tapAndSettle(tester, 'phone-account');
        await tapAndSettle(tester, 'settings-section-appearance');
        await matches('settings_appearance');
      });

      // About & updates (1E0B-0) on the store's two answers: nothing newer
      // than 1.35.4, and 1.35.5 waiting. Dark, as the board is drawn: both on
      // the iPhone, and the update on Android, whose button names its store.
      if (brightness == Brightness.dark && phone != 'se') {
        for (final waiting in [if (phone == 'iphone') false, true]) {
          final state = waiting ? 'update' : 'latest';
          testWidgets('phone about & updates, $state, $name', (tester) async {
            await pumpPhone(
              tester,
              storeUpdates: fakeStoreUpdates(
                MemoryStore(),
                releases: aboutReleases(),
                answer: () async => platform == TargetPlatform.android
                    ? const StoreOffer(build: 47)
                    : StoreOffer(version: waiting ? '1.35.5' : '1.35.4'),
              ),
            );
            await tapAndSettle(tester, 'note-back');
            await tapAndSettle(tester, 'phone-account');
            expect(
              find.descendant(
                of: find.byKey(const ValueKey('settings-section-about')),
                matching: find.byKey(const ValueKey('settings-attention-dot')),
              ),
              waiting ? findsOneWidget : findsNothing,
            );
            await tapAndSettle(tester, 'settings-section-about');
            expect(
              find.text(
                waiting
                    ? 'Version 1.35.5 is out'
                    : 'Released 23 Nov 2026 · You have the latest version',
              ),
              findsOneWidget,
            );
            await matches('about_$state');
          });
        }
      }

      // The same page at Android's Large text (1.3x): its hand title takes a
      // second line under a bar that grows to hold it (KAP-315).
      if (brightness == Brightness.dark && phone == 'android') {
        testWidgets('phone about & updates at 1.3x text, $name', (
          tester,
        ) async {
          tester.platformDispatcher.textScaleFactorTestValue = 1.3;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          await pumpPhone(
            tester,
            storeUpdates: fakeStoreUpdates(
              MemoryStore(),
              releases: aboutReleases(),
              answer: () async => const StoreOffer(build: 47),
            ),
          );
          await tapAndSettle(tester, 'note-back');
          await tapAndSettle(tester, 'phone-account');
          final about = find.byKey(const ValueKey('settings-section-about'));
          await tester.ensureVisible(about);
          await tester.pumpAndSettle();
          await tester.tap(about);
          await tester.pumpAndSettle();
          await matches('about_large_text');
        });
      }

      // Home's update notice (KAP-656), a row at the top of the Notes list;
      // and on Android, once Play has downloaded the update, its Restart and
      // Settings' own.
      if (phone != 'se') {
        Future<StoreUpdates> offered() async {
          final updates = fakeStoreUpdates(
            MemoryStore(),
            releases: aboutReleases(),
            answer: () async => platform == TargetPlatform.android
                ? const StoreOffer(build: 47, staleDays: 4)
                : const StoreOffer(
                    version: '1.35.5',
                    released: '2026-11-25T12:00:00Z',
                  ),
          );
          await updates.check();
          return updates;
        }

        testWidgets('phone update notice, $name', (tester) async {
          await pumpPhone(tester, storeUpdates: await offered());
          await tapAndSettle(tester, 'note-back');
          expect(
            find.byKey(const ValueKey('store-update-row')),
            findsOneWidget,
          );
          await matches('update_row');
        });

        if (phone == 'android' && brightness == Brightness.dark) {
          testWidgets('phone update downloaded, $name', (tester) async {
            await pumpPhone(tester, storeUpdates: await offered());
            await TestDefaultBinaryMessengerBinding
                .instance
                .defaultBinaryMessenger
                .handlePlatformMessage(
                  StoreUpdates.channel.name,
                  const StandardMethodCodec().encodeMethodCall(
                    MethodCall('installState', 'downloaded'),
                  ),
                  (_) {},
                );
            await tapAndSettle(tester, 'note-back');
            expect(find.text('Update downloaded'), findsOneWidget);
            await matches('update_restart');

            await tapAndSettle(tester, 'phone-account');
            await tapAndSettle(tester, 'settings-section-about');
            expect(find.text('Restart to update'), findsOneWidget);
            await matches('about_restart');
          });
        }
      }
    }
  }

  // The narrowest phone at twice the text size: a calculation that can't sit
  // on one row beside its pill runs the full width with the pill under it.
  for (final brightness in Brightness.values) {
    testWidgets('phone calculations at 320 pt and 2x text, '
        '${brightness.name}', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await pumpForGolden(
        tester,
        size: const Size(320, 1500),
        brightness: brightness,
        platform: TargetPlatform.iOS,
      );
      tester
          .state<NoteEditorState>(find.byType(NoteEditor))
          .beginAppendSession();
      await tester.pumpAndSettle();
      await expectLater(
        find.byType(KapyNotesApp),
        matchesGoldenFile(
          'goldens/phone_calculations_320_2x_${brightness.name}.png',
        ),
      );
    });
  }

  // From 720 pt a tablet keeps the desktop layout: the list beside the page
  // and no phone bar.
  for (final brightness in Brightness.values) {
    testWidgets('tablet at 744 pt, ${brightness.name}', (tester) async {
      await pumpForGolden(
        tester,
        size: const Size(744, 1133),
        brightness: brightness,
        platform: TargetPlatform.iOS,
        withPinnedNote: true,
      );
      expect(find.byKey(const ValueKey('phone-bar')), findsNothing);
      await expectLater(
        find.byType(KapyNotesApp),
        matchesGoldenFile('goldens/tablet_${brightness.name}.png'),
      );
    });
  }

  // The whole Tasks window, for its sidebar (Today, Done, From notes, How
  // Tasks works and the credit) and Later, which the page's own images
  // crop out.
  // The iPhone Duo (KAPY-136, Paper p-E-0): folded, the phone's layout;
  // opened, the regular one, on its side and upright, in both themes.
  for (final (window, size, padding) in const [
    ('folded', Size(466, 678), FakeViewPadding(right: 84, bottom: 34)),
    ('sideways', Size(951, 669), FakeViewPadding(right: 84, bottom: 34)),
    ('upright', Size(669, 951), FakeViewPadding(top: 82, bottom: 34)),
  ]) {
    for (final brightness in Brightness.values) {
      final name = '${window}_${brightness.name}';

      Future<void> pumpDuo(WidgetTester tester, {KapyAi? kapyAi}) async {
        PackageInfo.setMockInitialValues(
          appName: 'Kapy Notes',
          packageName: 'com.kapybara.kapynotes',
          version: '1.36.0',
          buildNumber: '1',
          buildSignature: '',
        );
        await pumpForGolden(
          tester,
          size: size,
          brightness: brightness,
          platform: TargetPlatform.iOS,
          withPinnedNote: true,
          withTasks: true,
          withDrawings: true,
          withYesterday: true,
          kapyAi: kapyAi,
        );
        tester.view.padding = padding;
        tester.view.viewPadding = padding;
        await tester.pumpAndSettle();
        final back = find.byKey(const ValueKey('note-back'));
        if (back.evaluate().isNotEmpty) {
          await tester.tap(back);
          await tester.pumpAndSettle();
        }
      }

      Future<void> matches(String screen) => expectLater(
        find.byType(KapyNotesApp),
        matchesGoldenFile('goldens/duo_${screen}_$name.png'),
      );

      testWidgets('Duo home, $name', (tester) async {
        await pumpDuo(tester);
        await matches('home');
      });

      if (window == 'sideways') {
        testWidgets('Duo kapy_ai, $name', (tester) async {
          final available = kapyAiAvailable;
          kapyAiAvailable = true;
          addTearDown(() => kapyAiAvailable = available);
          final at = DateTime(2026, 12, 1, 15, 38);
          final asked = KapyMessage(
            id: 'q',
            role: KapyRole.user,
            text: 'What is left on the launch checklist?',
            at: at,
          );
          final open = KapyChat(
            id: 'open',
            title: 'What is left on the launch checklist',
            createdAt: at,
            updatedAt: at,
            model: KapyModel.cloud,
            messages: [
              asked,
              KapyMessage(
                id: 'a',
                role: KapyRole.assistant,
                text: 'Follow up on the launch checklist, from today.',
                at: at,
                model: KapyModel.cloud,
              ),
            ],
          );
          final earlier = KapyChat(
            id: 'earlier',
            title: 'Find my notes about Goa',
            createdAt: at.subtract(const Duration(days: 1)),
            updatedAt: at.subtract(const Duration(days: 1)),
            model: KapyModel.cloud,
          );
          final ai = FakeKapyAi(pro: true, chatList: [open, earlier])
            ..set(model: KapyModel.cloud);
          addTearDown(ai.dispose);
          await pumpDuo(tester, kapyAi: ai);
          await tester.tap(find.byKey(const ValueKey('touch-rail-kapyAi')));
          await tester.pumpAndSettle();
          ai.openChat(open.id);
          await tester.pumpAndSettle();
          await matches('kapy_ai');
        });
      }

      if (window == 'folded') continue;

      for (final screen in ['settings', 'tasks', 'folders']) {
        testWidgets('Duo $screen, $name', (tester) async {
          await pumpDuo(tester);
          if (screen == 'folders') {
            final work = goldenFolders.create('Work')!;
            final clients = goldenFolders.create('Clients', parentId: work.id)!;
            goldenFolders.create('Home');
            goldenFolders.create('Reading');
            goldenFolders.file([
              for (final note in goldenNotes.notes)
                if (note.body.startsWith('Trip') ||
                    note.body.startsWith('Call'))
                  note.id,
            ], clients.id);
          }
          pinCovers();
          await tester.tap(
            find.byKey(
              ValueKey(
                screen == 'settings'
                    ? 'touch-rail-account'
                    : 'touch-rail-$screen',
              ),
            ),
          );
          await tester.pumpAndSettle();
          if (screen == 'folders') {
            await tester.tap(find.text('Work'));
            await tester.pumpAndSettle();
            await tester.tap(find.text('Clients'));
            await tester.pumpAndSettle();
          }
          await matches(screen);
        });
      }
    }
  }

  // What the regular layout leaves as it was (KAP-607): an iPad keeps the
  // desktop layout, upright and on its side, and so does an iPhone Pro Max
  // on its side, too short for the regular layout.
  for (final (name, size, padding) in const [
    ('ipad_upright', Size(820, 1180), FakeViewPadding(top: 24, bottom: 20)),
    ('ipad_sideways', Size(1180, 820), FakeViewPadding(top: 24, bottom: 20)),
    (
      'iphone_on_its_side',
      Size(956, 440),
      FakeViewPadding(left: 62, right: 62, bottom: 21),
    ),
  ]) {
    testWidgets('as before the Duo, $name', (tester) async {
      await pumpForGolden(
        tester,
        size: size,
        brightness: Brightness.dark,
        platform: TargetPlatform.iOS,
        withPinnedNote: true,
        withTasks: true,
        withYesterday: true,
      );
      tester.view.padding = padding;
      tester.view.viewPadding = padding;
      await tester.pumpAndSettle();
      await expectLater(
        find.byType(KapyNotesApp),
        matchesGoldenFile('goldens/as_before_duo_${name}_dark.png'),
      );
    });
  }

  // The count in Tasks' top bar at each step it gives way in, on a Mac at the
  // width where the step first shows, with Choose again beside it, and on
  // an iPad mini held upright with the list open (KAP-983).
  group("Tasks' top bar as the window narrows", () {
    Future<void> openChoosing(
      WidgetTester tester, {
      required Size size,
      required TargetPlatform platform,
    }) async {
      final days = await boardDays();
      await pumpForGolden(
        tester,
        size: size,
        brightness: Brightness.dark,
        withTasks: true,
        withNote: false,
        platform: platform,
        days: days,
      );
      await seedBoardTasks(tester, days);
      await tester.tap(find.byKey(const ValueKey('rail-tasks')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('tasks-pair-right')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('tasks-choose-again')), findsOneWidget);
    }

    const count = ValueKey('tasks-done-today');
    String form(WidgetTester tester) {
      if (find.byKey(count).evaluate().isEmpty) return 'gone';
      final text = tester.widget<Text>(find.byKey(count)).data!;
      return text.endsWith('done today')
          ? 'whole'
          : text.endsWith('done')
          ? 'short'
          : 'shorter';
    }

    testWidgets('each step on a Mac', (tester) async {
      await openChoosing(
        tester,
        size: const Size(1100, 760),
        platform: TargetPlatform.macOS,
      );
      final firstAt = <String, double>{};
      for (var width = 1100.0; width >= 400; width -= 2) {
        tester.view.physicalSize = Size(width, 760);
        await tester.pumpAndSettle();
        firstAt.putIfAbsent(form(tester), () => width);
      }
      // The 56 rail leaves "0 of 6" room even in the smallest window.
      expect(firstAt.keys, ['whole', 'short', 'shorter']);
      for (final MapEntry(key: step, value: width) in firstAt.entries) {
        tester.view.physicalSize = Size(width, 760);
        await tester.pumpAndSettle();
        expect(form(tester), step);
        await expectLater(
          find.byKey(const ValueKey('page-toolbar')),
          matchesGoldenFile('goldens/tasks_bar_${step}_macos_dark.png'),
        );
      }
      // Past the Mac's window buttons, in the row across the window, the
      // smallest windows have less room: under 422 the date gives way, and
      // "Today" and "0 of 6" stay whole (rc-log741 add.8).
      final band = find.descendant(
        of: find.byKey(const ValueKey('tasks-band-title')),
        matching: find.byType(Text),
      );
      for (final (width, dated) in const [(424.0, true), (420.0, false)]) {
        tester.view.physicalSize = Size(width, 760);
        await tester.pumpAndSettle();
        expect(form(tester), 'shorter', reason: 'at $width');
        expect(band, findsNWidgets(dated ? 2 : 1), reason: 'at $width');
        expect(tester.widget<Text>(band.first).data, 'Today');
        for (final words in tester.renderObjectList<RenderParagraph>(
          find.descendant(
            of: find.byKey(const ValueKey('page-toolbar')),
            matching: find.byType(RichText),
          ),
        )) {
          expect(words.didExceedMaxLines, isFalse);
          expect(
            words.size.width,
            greaterThanOrEqualTo(
              words.getMaxIntrinsicWidth(double.infinity) - 0.5,
            ),
            reason: '${words.text.toPlainText()} is whole at $width',
          );
        }
        await expectLater(
          find.byKey(const ValueKey('page-toolbar')),
          matchesGoldenFile(
            'goldens/tasks_bar_${width.toInt()}_macos_dark.png',
          ),
        );
      }
    });

    testWidgets('an iPad mini upright with the list open', (tester) async {
      await openChoosing(
        tester,
        size: const Size(744, 1133),
        platform: TargetPlatform.iOS,
      );
      expect(find.byKey(const ValueKey('page-show-list')), findsNothing);
      await expectLater(
        find.byKey(const ValueKey('page-toolbar')),
        matchesGoldenFile('goldens/tasks_bar_ipad_mini_dark.png'),
      );
    });
  });

  group('desktop Tasks (D09)', () {
    Future<void> openTasks(
      WidgetTester tester, {
      Brightness brightness = Brightness.dark,
    }) async {
      final days = await boardDays();
      await pumpForGolden(
        tester,
        size: const Size(1440, 900),
        brightness: brightness,
        withTasks: true,
        withNote: false,
        platform: TargetPlatform.macOS,
        days: days,
      );
      await seedBoardTasks(tester, days);
      await tester.tap(find.byKey(const ValueKey('rail-tasks')));
      await tester.pumpAndSettle();
    }

    testWidgets('first visit, with How Tasks works', (tester) async {
      await openTasks(tester);
      await expectLater(
        find.byType(KapyNotesApp),
        matchesGoldenFile('goldens/desktop_dark_tasks_first_visit.png'),
      );
    });

    testWidgets('after Got it', (tester) async {
      await openTasks(tester);
      await tester.tap(find.byKey(const ValueKey('tasks-got-it')));
      await tester.pumpAndSettle();
      await expectLater(
        find.byType(KapyNotesApp),
        matchesGoldenFile('goldens/desktop_dark_tasks.png'),
      );
      await tester.pump(const Duration(seconds: 3));
    });

    // Desktop 3: Send the deck in the Task panel at the window's right edge.
    for (final brightness in Brightness.values) {
      final shade = brightness.name;
      testWidgets("a task's panel open, $shade", (tester) async {
        await openTasks(tester, brightness: brightness);
        final call = goldenNotes.notes.firstWhere(
          (note) => note.title == 'Call with Arjun',
        );
        goldenNotes.updateBody(
          call.id,
          '${call.body}\n'
          '    Slides 1 to 6 are done. The charts need the new numbers from '
          'Finance.',
        );
        await tester.runAsync(goldenTasks.reconcileNow);
        final gotIt = find.byKey(const ValueKey('tasks-got-it'));
        if (gotIt.evaluate().isNotEmpty) {
          await tester.tap(gotIt);
          await tester.pumpAndSettle();
        }
        await tester.tap(find.text('Send the deck').last);
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('task-panel')), findsOneWidget);
        await expectLater(
          find.byType(KapyNotesApp),
          matchesGoldenFile('goldens/desktop_${shade}_tasks_panel.png'),
        );
        await tester.pump(const Duration(seconds: 3));
      });

      // Desktop 3: the add row opened into the composer, words written.
      testWidgets('the composer, $shade', (tester) async {
        await openTasks(tester, brightness: brightness);
        final gotIt = find.byKey(const ValueKey('tasks-got-it'));
        if (gotIt.evaluate().isNotEmpty) {
          await tester.tap(gotIt);
          await tester.pumpAndSettle();
        }
        await tester.tap(find.byKey(const ValueKey('tasks-add-field')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('tasks-add-field')),
          'Send the slides',
        );
        await tester.pumpAndSettle();
        await expectLater(
          find.byType(KapyNotesApp),
          matchesGoldenFile('goldens/desktop_${shade}_tasks_composer.png'),
        );
        await tester.pump(const Duration(seconds: 3));
      });
    }
  });

  // A list's note beside Tasks, and the menus on a task and on a note.
  for (final brightness in Brightness.values) {
    final shade = brightness.name;
    group('desktop Tasks with its note, $shade', () {
      Future<void> openNote(WidgetTester tester, {Size? size}) async {
        final days = await boardDays();
        await pumpForGolden(
          tester,
          size: size ?? const Size(1440, 900),
          brightness: brightness,
          withTasks: true,
          withNote: false,
          platform: TargetPlatform.macOS,
          days: days,
        );
        await seedBoardTasks(tester, days);
        await tester.tap(find.byKey(const ValueKey('rail-tasks')));
        await tester.pumpAndSettle();
        final gotIt = find.byKey(const ValueKey('tasks-got-it'));
        if (gotIt.evaluate().isNotEmpty) {
          await tester.tap(gotIt);
          await tester.pumpAndSettle();
        }
        final trip = goldenNotes.notes.firstWhere(
          (note) => note.title == 'Lisbon trip',
        );
        await tester.tap(find.byKey(ValueKey('tasks-filter-${trip.id}')));
        await tester.pumpAndSettle();
      }

      Future<void> matches(String screen) => expectLater(
        find.byType(KapyNotesApp),
        matchesGoldenFile('goldens/desktop_${shade}_tasks_$screen.png'),
      );

      testWidgets('the note beside the list', (tester) async {
        await openNote(tester);
        await tester.tap(find.byKey(const ValueKey('task-note-toggle')));
        await tester.pumpAndSettle();
        await matches('note');
        await tester.pump(const Duration(seconds: 3));
      });

      testWidgets('the note over the list in a narrow window', (tester) async {
        await openNote(tester, size: const Size(1100, 760));
        await tester.tap(find.byKey(const ValueKey('task-note-toggle')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('task-note-overlay')), findsOneWidget);
        await matches('note_narrow');
        await tester.pump(const Duration(seconds: 3));
      });

      testWidgets("a task's menu", (tester) async {
        await openNote(tester);
        await tester.tap(
          find.text('Book the Sintra train tickets').last,
          buttons: kSecondaryButton,
        );
        await tester.pumpAndSettle();
        await matches('task_menu');
      });

      testWidgets("a note's menu in From notes", (tester) async {
        await openNote(tester);
        final trip = goldenNotes.notes.firstWhere(
          (note) => note.title == 'Lisbon trip',
        );
        await tester.tap(
          find.byKey(ValueKey('tasks-filter-${trip.id}')),
          buttons: kSecondaryButton,
        );
        await tester.pumpAndSettle();
        await matches('note_menu');
      });
    });
  }

  group('⌘K menu', () {
    /// The trip notes p-7-0 searches: two notes, two tasks in one of them, a
    /// drawing, and one more in Archive. Pumped at Paper's 1440 × 900.
    Future<void> pumpTrip(WidgetTester tester, Brightness brightness) async {
      await pumpForGolden(
        tester,
        size: const Size(1440, 900),
        brightness: brightness,
        withTasks: true,
      );
      final notes = goldenNotes;
      notes.archive(notes.create(body: 'Sintra in 2024\nThe palace queue').id);
      notes.create(
        body: 'Goals - Oct 2026\nSee Sintra and Cascais before December',
      );
      final drawing = notes.create(drawing: true);
      notes.updateDrawing(
        drawing.id,
        NoteDrawing.empty,
        title: 'Sintra day route',
      );
      notes.create(
        body:
            'Trip budget\nGo to Sintra on a weekday. The weekend queues are '
            'brutal.\n☐ Book the Sintra train tickets\n'
            '☐ Ask Ana which Sintra palace to skip',
      );
      await tester.runAsync(goldenTasks.reconcileNow);
      await tester.pumpAndSettle();
    }

    Future<void> openMenu(WidgetTester tester, [String text = '']) async {
      await tester.tap(find.byKey(const ValueKey('kapy-page-bar')));
      await tester.pumpAndSettle();
      if (text.isEmpty) return;
      await tester.enterText(
        find.byKey(const ValueKey('command-menu-field')),
        text,
      );
      await tester.pumpAndSettle();
    }

    testWidgets('before typing, dark', (tester) async {
      await pumpTrip(tester, Brightness.dark);
      await openMenu(tester);
      await expectLater(
        find.byType(KapyNotesApp),
        matchesGoldenFile('goldens/command_menu_dark.png'),
      );
    });

    testWidgets('while typing, dark', (tester) async {
      await pumpTrip(tester, Brightness.dark);
      await openMenu(tester, 'sintra');
      await expectLater(
        find.byType(KapyNotesApp),
        matchesGoldenFile('goldens/command_menu_dark_typing.png'),
      );
    });

    testWidgets('a setting, dark', (tester) async {
      await pumpTrip(tester, Brightness.dark);
      await openMenu(tester, 'text size');
      await expectLater(
        find.byType(KapyNotesApp),
        matchesGoldenFile('goldens/command_menu_dark_settings.png'),
      );
    });

    testWidgets('while typing, light', (tester) async {
      await pumpTrip(tester, Brightness.light);
      await openMenu(tester, 'sintra');
      await expectLater(
        find.byType(KapyNotesApp),
        matchesGoldenFile('goldens/command_menu_light_typing.png'),
      );
    });

    /// Work, Money and Travel on the trip notes, as SOW-0 lists them.
    Future<void> tagTrip(WidgetTester tester) async {
      final work = goldenTags.create('Work')!;
      final money = goldenTags.create('Money')!;
      final travel = goldenTags.create('Travel')!;
      for (final (title, tags) in [
        ('Trip budget', [travel, money]),
        ('Goals - Oct 2026', [work]),
      ]) {
        final note = goldenNotes.notes.firstWhere(
          (note) => note.title == title,
        );
        goldenTags.setTags(note.id, [for (final tag in tags) tag.id]);
      }
      await tester.pumpAndSettle();
    }

    testWidgets('# filters by tag, dark', (tester) async {
      await pumpTrip(tester, Brightness.dark);
      await tagTrip(tester);
      await openMenu(tester, '#');
      await expectLater(
        find.byType(KapyNotesApp),
        matchesGoldenFile('goldens/command_menu_dark_hash.png'),
      );
    });

    testWidgets('Tag note…, dark', (tester) async {
      await pumpTrip(tester, Brightness.dark);
      await tagTrip(tester);
      await openMenu(tester, 'tag');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      await expectLater(
        find.byType(KapyNotesApp),
        matchesGoldenFile('goldens/command_menu_dark_tag_note.png'),
      );
    });
  });

  // Every theme's window and its card in Settings, Increase contrast on the
  // two themes it changes most, and the phone's picker with At night on.
  group('themes', () {
    Future<void> showAppearance(WidgetTester tester) async {
      await tapSettings(tester);
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('settings-section-appearance')),
      );
      await tester.pumpAndSettle();
      await Scrollable.ensureVisible(
        tester.element(find.byKey(const ValueKey('mode-setting'))),
      );
      await tester.pumpAndSettle();
    }

    for (final theme in AppTheme.values) {
      for (final side in Brightness.values) {
        if (theme == AppTheme.midnight && side == Brightness.light) continue;
        final name = '${theme.name}_${side.name}';

        // Riverbank's window is desktop_dark.png and desktop_light.png.
        if (theme != AppTheme.riverbank) {
          testWidgets('${theme.label} ${side.name}', (tester) async {
            await pumpForGolden(
              tester,
              size: const Size(760, 520),
              brightness: side,
            );
            goldenPrefs.theme = theme;
            await tester.pumpAndSettle();
            await expectLater(
              find.byType(KapyNotesApp),
              matchesGoldenFile('goldens/theme_$name.png'),
            );
          });
        }

        testWidgets('${theme.label} ${side.name}, picked in Settings', (
          tester,
        ) async {
          await pumpForGolden(
            tester,
            size: const Size(1000, 800),
            brightness: side,
          );
          goldenPrefs.theme = theme;
          await showAppearance(tester);
          await expectLater(
            find.byType(KapyNotesApp),
            matchesGoldenFile('goldens/theme_settings_$name.png'),
          );
        });
      }
    }

    for (final (theme, side) in [
      (AppTheme.riverbank, Brightness.dark),
      (AppTheme.graphite, Brightness.light),
    ]) {
      testWidgets('${theme.label} ${side.name} with Increase contrast on', (
        tester,
      ) async {
        await pumpForGolden(
          tester,
          size: const Size(760, 520),
          brightness: side,
        );
        goldenPrefs.theme = theme;
        goldenPrefs.setIncreaseContrast(true, asks: false);
        await tester.pumpAndSettle();
        await expectLater(
          find.byType(KapyNotesApp),
          matchesGoldenFile(
            'goldens/theme_${theme.name}_${side.name}_increased_contrast.png',
          ),
        );
      });
    }

    testWidgets('the picker on a phone, with At night on', (tester) async {
      await pumpForGolden(
        tester,
        size: const Size(390, 1180),
        brightness: Brightness.dark,
        platform: TargetPlatform.iOS,
      );
      goldenPrefs.nightTheme = const NightTheme(enabled: true);
      await tester.pumpAndSettle();
      for (final key in [
        'note-back',
        'phone-account',
        'settings-section-appearance',
      ]) {
        await tester.tap(find.byKey(ValueKey(key)));
        await tester.pumpAndSettle();
      }
      await Scrollable.ensureVisible(
        tester.element(find.byKey(const ValueKey('mode-setting'))),
      );
      await tester.pumpAndSettle();
      await expectLater(
        find.byType(KapyNotesApp),
        matchesGoldenFile('goldens/phone_settings_themes.png'),
      );
    });
  });
}
