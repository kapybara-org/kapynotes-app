// Store screenshots (KAPY-183): one account with a month of notes, as the App
// Store and Google Play listings show it, on a phone or a tablet.
//
//   flutter drive --driver test_driver/integration_test.dart \
//     --target integration_test/store_shots_test.dart -d <device> \
//     --dart-define=KAPYNOTES_SYNC=false
//
// The account is written once over the days before Wednesday 2 December: a
// Lisbon trip, the Acme renewal with a recorded call, a reading list, folders
// and tasks. Kapy AI answers from the test and never from a model or the
// network. Each shot is taken dark and light, named by what it shows, with
// the status bar cleaned up and the system's own look matching the app's.
// A phone takes the phone shots and a tablet the tablet shots, by the size
// of its screen; a tablet takes each both ways up where it can turn.
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/app.dart';
import 'package:kapy_notes/core/appearance.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/blob_store.dart';
import 'package:kapy_notes/data/folders.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/note_attachment.dart';
import 'package:kapy_notes/data/note_drawing.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/onboarding.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/data/tags.dart';
import 'package:kapy_notes/data/task_library.dart';
import 'package:kapy_notes/recaps/recap_record.dart';
import 'package:kapy_notes/recaps/recap_story.dart';
import 'package:kapy_notes/sync/account.dart';
import 'package:kapy_notes/sync/doc_store.dart';
import 'package:kapy_notes/sync/key_store.dart';
import 'package:kapy_notes/sync/spaces.dart';
import 'package:kapy_notes/sync/sync_state.dart';
import 'package:kapy_notes/ui/editor/voice_chip.dart';
import 'package:kapy_notes/ui/recaps/recap_rail.dart';
import 'package:kapy_notes/ui/recaps/recap_story_view.dart';
import 'package:kapy_notes/ui/sidebar.dart';
import 'package:kapy_notes/ui/voice_note_dialog.dart';
import 'package:material_ui/material_ui.dart';

import '../test/fake_kapy_ai.dart';
import '../test/recaps/recap_story_samples.dart';
import '../test/support/sharing_devices.dart' show Device;
import '../test/support/store_updates.dart';
import '../test/sync/fake_server.dart' show FakeApi, FakeAuth, FakeServer;
import 'keyboard_support.dart';
import 'offline_binding.dart';
import 'rates_support.dart';
import 'screenshot.dart';
import 'sharing_support.dart' show accept, namePeople, pumpUntil, settledShot;
import 'voice_window_support.dart';

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'store-shots-integration.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;

  @override
  void putNow(String key, Object? value) => data[key] = value;
}

/// Wednesday 2 December, noon: this week holds Today, Yesterday and Monday,
/// and November's weeks fold into cards on Home.
final _today = DateTime(2026, 12, 2, 12);

const _question = 'How much is the Lisbon trip so far?';
const _answer =
    'Your **Lisbon trip budget** adds up to **\$1,180** so far: flights '
    '\$620, four nights at \$95, food \$120 and train tickets \$60. That is '
    'about €1,015.\n\n'
    'Still open on that note: ask Ana which Sintra palace to skip. Your '
    '**Quote for the deck** note has one more task, booking the room.';

class _Seed {
  _Seed._(this.store, this.notes, this.tags, this.prefs, this.folders, this.ai);

  final _MemoryStore store;
  final NotesStore notes;
  final TagStore tags;
  final LayoutPrefs prefs;
  final FolderStore folders;
  final FakeKapyAi ai;
  late final TaskLibrary tasks;
  late final String budget;
  late final String call;
  late final String quote;

  static Future<_Seed> create() async {
    var clock = _today;
    final store = _MemoryStore();
    store.data[Onboarding.storeKey] = Onboarding.welcomeRevision;
    final notes = NotesStore(
      store,
      now: () => clock,
      blobs: BlobStore(
        directory: await Directory.systemTemp.createTemp('store-shots'),
      ),
    );
    final tags = TagStore(store);
    final prefs = LayoutPrefs(store)
      ..load()
      ..spellCheckEnabled = false;
    final folders = FolderStore(store, now: () => clock);
    final ai = FakeKapyAi(pro: true)..set(model: KapyModel.cloud);
    final seed = _Seed._(store, notes, tags, prefs, folders, ai);
    seed.tasks = TaskLibrary(
      notes: notes,
      store: store,
      storage: MemoryDocStorage(),
      now: () => clock,
    );
    await notes.load();
    await tags.load();
    await folders.load();
    await seed.tasks.load();

    Future<String> write(
      String body,
      int daysAgo,
      int hour,
      int minute, {
      List<NoteVoiceRef> voice = const [],
    }) async {
      clock = DateTime(
        _today.year,
        _today.month,
        _today.day - daysAgo,
        hour,
        minute,
      );
      final note = notes.create();
      if (voice.isEmpty) {
        notes.updateBody(note.id, body);
      } else {
        notes.updateDocument(note.id, body, const [], voice);
      }
      await seed.tasks.reconcileNow();
      return note.id;
    }

    final reading = await write(
      'Reading list\nThe Overstory\nBraiding Sweetgrass\nA Gentleman in Moscow',
      14,
      21,
      30,
    );
    await write(
      'Book club\nNext meeting is the 12th. Bring the Overstory notes.',
      12,
      19,
      0,
    );
    await write(
      'Lisbon ideas\nTram 28, the Gulbenkian, pastéis in Belém',
      11,
      8,
      15,
    );
    final renewal = await write(
      'Renewal notes\nRead the contract first\n☐ Send the renewal scope',
      9,
      8,
      30,
    );
    await write(
      'Offsite agenda\nRoom, lunch, the deck\n☑ Book the room for Friday',
      6,
      10,
      0,
    );
    final review = await write(
      'Weekly review\n☑ Plan the week\n☑ Clear the inbox\n☑ Water the plants',
      5,
      18,
      0,
    );
    await write(
      'Gift ideas for Mum\nSilk scarf, a tea set, the old photo book\n'
      '☐ Order the tea set\n☐ Wrap the photo book',
      4,
      17,
      20,
    );
    seed.quote = await write(
      'Quote for the deck\n40 seats at 12 a month\n☑ Draft the quote\n'
      '☐ Book the room',
      2,
      15,
      10,
    );
    final groceries = await write(
      'Groceries\nOat milk, lemons, rye bread, olive oil\n'
      '☐ Pick up lemons and oat milk',
      1,
      18,
      40,
    );
    await write(
      'Standup notes\n☑ Review the pricing page\n☑ Reply to Priya',
      1,
      10,
      5,
    );
    await write(
      'Morning pages\nSlept well. The plan for today: the deck, the room, a '
      'walk.',
      0,
      7,
      30,
    );
    seed.budget = await write(
      'Lisbon trip budget\n'
      'Four days in May\n'
      'Flights \$620\n'
      'Hotel 4 × \$95\n'
      'Food \$120\n'
      'Train tickets \$60\n'
      'Total\n'
      'Total in EUR\n'
      '☑ Book the flights\n'
      '☐ Ask Ana which Sintra palace to skip\n'
      '☐ Renew passport before the trip',
      0,
      8,
      5,
    );
    const anchor = NoteAttachmentRef.placeholder;
    const callBody =
        'Call with Arjun\n'
        'Acme renewal, 40 seats from January\n'
        '$anchor\n'
        '☑ Share the new seat count\n'
        '☐ Send the deck this morning\n'
        'Pricing page due Friday';
    seed.call = await write(
      callBody,
      0,
      9,
      12,
      voice: [
        pricingCallRecording(
          offset: callBody.indexOf(anchor),
          points: const [
            'Go through the pricing page before Friday, so the new layout is '
                'ready for the team to review together on that day.',
            'Show the annual plan first, with the monthly price underneath it, '
                'so people see the better deal before anything else.',
            'Put annual on the left, highlighted, and monthly as the second '
                'option, so the two plans read side by side at a glance.',
            'Ask billing whether the first invoice can be split across two '
                'months, since Finance said the first one is the hard sell.',
            'Show the 40-seat tier as a price per seat, not a total, so '
                'bigger teams can compare it with the monthly plan easily.',
            'Send Arjun the deck tomorrow morning, with the page due Friday, '
                'so there is time to fix anything that comes back.',
          ],
        ),
      ],
    );

    for (final (title, hour) in [('Shelf plan', 8), ('Deck flow', 9)]) {
      clock = DateTime(_today.year, _today.month, _today.day, hour, 40);
      final drawing = notes.create(drawing: true);
      notes.updateDrawing(drawing.id, NoteDrawing.empty, title: title);
    }

    clock = _today;
    notes.togglePinned(seed.budget);
    notes.togglePinned(reading);
    tags.addTag(groceries, tags.create('Errands')!.id);
    final work = tags.create('Work')!;
    tags.addTag(seed.call, work.id);
    tags.addTag(seed.quote, work.id);
    tags.addTag(renewal, work.id);
    tags.addTag(seed.budget, tags.create('Travel')!.id);

    final workFolder = folders.create('Work')!;
    final clients = folders.create('Clients', parentId: workFolder.id)!;
    final acme = folders.create('Acme', parentId: clients.id)!;
    folders.create('Product');
    final personal = folders.create('Personal')!;
    folders.file([seed.budget, reading, review], personal.id);
    folders.file([seed.quote], workFolder.id);
    folders.file([seed.call, renewal], acme.id);
    for (final id in [workFolder.id, clients.id, acme.id, personal.id]) {
      prefs.setFolderOpen(id, true);
    }
    return seed;
  }

  Widget app() => KapyNotesApp(
    store: store,
    storeUpdates: quietStoreUpdates(store),
    notes: notes,
    rates: offlineRates(store),
    prefs: prefs,
    shortcuts: ShortcutPrefs(store)..load(),
    tags: tags,
    folders: folders,
    tasks: tasks,
    kapyAi: ai,
  );
}

/// [base] with its days or months redrawn, so what its cards count agrees
/// with its chart.
RecapStory _withChart(RecapStory base, List<int> chart, int longestRun) {
  final record = base.record;
  final numbers = record.numbers;
  return RecapStory(
    record: RecapRecord(
      period: record.period,
      timeZone: record.timeZone,
      firstWeekday: record.firstWeekday,
      madeAt: record.madeAt,
      numbers: RecapNumbers(
        counts: numbers.counts,
        done: numbers.done,
        open: numbers.open,
        chart: chart,
        longestRun: longestRun,
        topics: numbers.topics,
        previous: numbers.previous,
      ),
      fingerprint: record.fingerprint,
    ),
    lines: base.lines,
    open: base.open,
    colours: base.colours,
  );
}

/// November: 96 notes over 28 of its 30 days, with 9 and 22 November left
/// out, so the longest run is 10 to 21 November, 12 days, and Wednesday the
/// 18th the busiest.
final _november = _withChart(sampleMonth(), const [
  3, 3, 3, 3, 3, 5, 3, 3, 0, 3, 4, 3, 3, 5, 3, 4, 3, 7, 4, 3, 3, 0, //
  4, 3, 3, 3, 3, 3, 3, 3,
], 12);

/// 2026: 412 notes over the twelve months, March the busiest and August the
/// quietest.
final _year = _withChart(sampleYear(), const [
  28,
  31,
  54,
  36,
  30,
  44,
  26,
  22,
  35,
  33,
  49,
  24,
], 23);

enum _Kind { phone, tablet }

void main() {
  final binding = offlineBinding();
  kapyAiAvailable = true;

  _Kind prepare(WidgetTester tester) {
    if (!Platform.isAndroid && !Platform.isIOS) {
      final tablet = Platform.environment['STORE_SHOTS_KIND'] == 'tablet';
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.android;
      tester.view.devicePixelRatio = tablet ? 2 : 2.625;
      tester.view.physicalSize = tablet
          ? const Size(2560, 1600)
          : const Size(1080, 2400);
    }
    final size = tester.view.physicalSize / tester.view.devicePixelRatio;
    return size.shortestSide >= 600 ? _Kind.tablet : _Kind.phone;
  }

  void release(WidgetTester tester) {
    debugDefaultTargetPlatformOverride = null;
    AppPlatform.debugTargetPlatformOverride = null;
    tester.view.reset();
  }

  /// A test that runs on [kind] of screen only, and leaves the platform as it
  /// found it.
  void shots(
    String name,
    _Kind kind,
    Future<void> Function(WidgetTester tester) body,
  ) => testWidgets(name, (tester) async {
    try {
      if (prepare(tester) == kind) await body(tester);
    } finally {
      release(tester);
    }
  });

  /// Turns a tablet to landscape or portrait, which only an emulator can do,
  /// and says whether it is that way up now.
  Future<bool> turnTo(WidgetTester tester, {required bool landscape}) async {
    bool turned() {
      final size = tester.view.physicalSize;
      return (size.width > size.height) == landscape;
    }

    if (turned()) return true;
    if (!Platform.isAndroid && !Platform.isIOS) {
      tester.view.physicalSize = Size(
        tester.view.physicalSize.height,
        tester.view.physicalSize.width,
      );
      return true;
    }
    for (final rotation in ['0', '1', '2', '3']) {
      if (await deviceAction('rotate:$rotation') != null) return false;
      for (var i = 0; i < 20 && !turned(); i++) {
        await tester.pump(const Duration(milliseconds: 250));
      }
      if (turned()) {
        await tester.pumpAndSettle(const Duration(seconds: 1));
        return true;
      }
    }
    return false;
  }

  String way(WidgetTester tester) {
    final size = tester.view.physicalSize;
    return size.width > size.height ? 'landscape' : 'portrait';
  }

  /// [name] taken in dark and light, after [show] has put the app in the
  /// state to shoot, which it does again for each look.
  Future<void> both(
    WidgetTester tester,
    _Seed seed,
    String name, {
    Future<void> Function()? show,
  }) async {
    for (final mode in [AppearanceMode.dark, AppearanceMode.light]) {
      await deviceAction(mode.name);
      seed.prefs.appearance = mode;
      await tester.pumpAndSettle(const Duration(seconds: 1));
      await show?.call();
      expect(tester.takeException(), isNull, reason: '$name ${mode.name}');
      await screenshot('$name-${mode.name}', device: true);
    }
  }

  Future<void> launch(WidgetTester tester, _Seed seed) async {
    await deviceAction('clean-bar');
    final size = tester.view.physicalSize / tester.view.devicePixelRatio;
    if (size.shortestSide >= 600 && !seed.prefs.sidebarVisible) {
      seed.prefs.toggleSidebar();
    }
    await tester.pumpWidget(seed.app());
    await tester.pumpAndSettle(const Duration(seconds: 1));
    final back = find.byKey(const ValueKey('note-back'));
    if (back.evaluate().isNotEmpty) {
      await tester.tap(back);
      await tester.pumpAndSettle();
    }
    final folded = find.byWidgetPredicate(
      (widget) => widget is RecapPeriodCard && !widget.open,
    );
    if (folded.evaluate().isEmpty) return;
    final position = tester
        .state<ScrollableState>(
          find
              .ancestor(of: folded.first, matching: find.byType(Scrollable))
              .first,
        )
        .position;
    while (folded.evaluate().isNotEmpty) {
      final card = folded.first;
      await tester.ensureVisible(card);
      await tester.pumpAndSettle();
      await tester.tap(card);
      await tester.pumpAndSettle();
    }
    position.jumpTo(position.minScrollExtent);
    await tester.pumpAndSettle();
  }

  Future<void> hideKeyboard(WidgetTester tester) async {
    FocusManager.instance.primaryFocus?.unfocus();
    await SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
    await settleKeyboard(tester, up: false);
  }

  Future<void> openNote(WidgetTester tester, String title) async {
    await tester.tap(find.widgetWithText(NoteRow, title).first);
    await tester.pumpAndSettle(const Duration(seconds: 1));
    await hideKeyboard(tester);
  }

  Future<void> openKapyAi(WidgetTester tester, _Seed seed) async {
    binding.shouldPropagateDevicePointerEvents = true;
    addTearDown(() => binding.shouldPropagateDevicePointerEvents = false);
    final now = _today.add(const Duration(minutes: 1));
    seed.ai.set(
      current: KapyChat(
        id: 'store',
        title: _question,
        createdAt: now,
        updatedAt: now,
        model: KapyModel.cloud,
        messages: [
          KapyMessage(id: 'q', role: KapyRole.user, text: _question, at: now),
          KapyMessage(
            id: 'a',
            role: KapyRole.assistant,
            text: _answer,
            at: now,
            model: KapyModel.cloud,
            matching: 2,
            read: [
              KapyNoteRef(
                noteId: seed.budget,
                title: 'Lisbon trip budget',
                edited: now,
              ),
              KapyNoteRef(
                noteId: seed.quote,
                title: 'Quote for the deck',
                edited: now,
              ),
            ],
          ),
        ],
      ),
    );
    await tester.tap(find.byKey(const ValueKey('page-kapy-ai')));
    final panel = find.byKey(const ValueKey('kapy-ai-panel'));
    for (var i = 0; i < 100 && panel.evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(panel, findsOneWidget);
    binding.shouldPropagateDevicePointerEvents = false;
    await tester.pumpAndSettle();
    await hideKeyboard(tester);
    expect(
      find.textContaining('adds up to', findRichText: true),
      findsOneWidget,
    );
  }

  Future<void> openVoice(WidgetTester tester) async {
    await tester.tap(
      find.descendant(
        of: find.byType(NoteVoiceChip),
        matching: find.text(voiceTitle),
      ),
    );
    await tester.pumpAndSettle(const Duration(seconds: 1));
    expect(find.byType(VoiceNoteView), findsOneWidget);
  }

  Future<void> rewind(
    WidgetTester tester, {
    required String name,
    required RecapStory story,
    required List<(String eyebrow, String? shot)> cards,
  }) async {
    for (final brightness in Brightness.values) {
      await deviceAction(brightness.name);
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: brightness == Brightness.dark
              ? KapyTheme.dark()
              : KapyTheme.light(),
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () => showRecapStory(
                    context,
                    story: story,
                    actions: RecapStoryActions(
                      saveAsNote: (_) {},
                      shareImage: (_, _) async {},
                      onRemake: () {},
                      remakeCredits: 0,
                    ),
                  ),
                  child: const Text('Open Rewind'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Open Rewind'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 900));
      for (final (index, (eyebrow, shot)) in cards.indexed) {
        expect(find.text(eyebrow), findsOneWidget, reason: 'card ${index + 1}');
        if (shot != null) {
          expect(tester.takeException(), isNull, reason: shot);
          await screenshot('$name-$shot-${brightness.name}', device: true);
        }
        if (index < cards.length - 1) {
          final size = tester.view.physicalSize / tester.view.devicePixelRatio;
          if (size.shortestSide >= 600) {
            await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
          } else {
            final rect = tester.getRect(find.byType(RecapStoryView));
            await tester.tapAt(
              Offset(
                rect.left + rect.width * 0.8,
                rect.top + rect.height * 0.19,
              ),
            );
          }
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 900));
        }
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(RecapStoryView), findsNothing);
    }
  }

  const monthCards = [
    ('November 2026', 'cover'),
    ('Days you wrote', 'body'),
    ('In November', 'topics'),
  ];
  const yearCards = [
    ('Your year in Kapy Notes', 'cover'),
    ('Your year in numbers', 'numbers'),
    ('Month by month', 'body'),
  ];

  shots('home-days', _Kind.phone, (tester) async {
    final seed = await _Seed.create();
    await launch(tester, seed);
    expect(find.text('Pinned'), findsOneWidget);
    await both(tester, seed, 'home-days');
  });

  shots('note-day', _Kind.phone, (tester) async {
    final seed = await _Seed.create();
    await launch(tester, seed);
    await openNote(tester, 'Lisbon trip budget');
    expect(find.textContaining('1,180'), findsWidgets);
    await both(tester, seed, 'note-day');
  });

  shots('kapy-ai', _Kind.phone, (tester) async {
    final seed = await _Seed.create();
    await launch(tester, seed);
    await openNote(tester, 'Lisbon trip budget');
    await openKapyAi(tester, seed);
    await both(tester, seed, 'kapy-ai');
  });

  shots('voice', _Kind.phone, (tester) async {
    final seed = await _Seed.create();
    await launch(tester, seed);
    await openNote(tester, 'Call with Arjun');
    await openVoice(tester);
    Future<void> chipsToEnd() async {
      await tester.drag(
        find.byKey(const ValueKey('voice-ask-starters')),
        const Offset(-1500, 0),
      );
      await tester.pumpAndSettle();
    }

    await both(tester, seed, 'voice-summary', show: chipsToEnd);
    await tester.tap(
      find.descendant(
        of: find.byType(VoiceNoteView),
        matching: find.text('Transcript'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Finance said the first one'), findsOneWidget);
    await both(tester, seed, 'voice-transcript', show: chipsToEnd);
  });

  shots('rewind', _Kind.phone, (tester) async {
    await deviceAction('clean-bar');
    await rewind(
      tester,
      name: 'rewind-month',
      story: _november,
      cards: monthCards,
    );
    await rewind(tester, name: 'rewind-year', story: _year, cards: yearCards);
  });

  shots('tasks', _Kind.phone, (tester) async {
    final seed = await _Seed.create();
    await launch(tester, seed);
    await tester.tap(find.byKey(const ValueKey('home-title-tasks')));
    await tester.pumpAndSettle();
    final start = find.byKey(const ValueKey('tasks-start'));
    for (var i = 0; i < 2; i++) {
      await tester.tap(find.byKey(const ValueKey('tasks-pair-right')));
      await tester.pumpAndSettle();
    }
    await tester.tap(start);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('tasks-do-now')), findsOneWidget);
    expect(find.text('Up next'), findsOneWidget);
    await both(tester, seed, 'tasks');
  });

  shots('folders', _Kind.phone, (tester) async {
    final seed = await _Seed.create();
    await launch(tester, seed);
    await tester.tap(find.byKey(const ValueKey('bar-folders')));
    await tester.pumpAndSettle();
    expect(find.text('Acme'), findsWidgets);
    await both(tester, seed, 'folders');
  });

  shots('shared', _Kind.phone, (tester) async {
    var clock = _today;
    DateTime at(int daysAgo, int hour, int minute) =>
        DateTime(_today.year, _today.month, _today.day - daysAgo, hour, minute);
    final server = FakeServer();
    namePeople(server);
    server.user('user-4')
      ..name = 'Marcus Lee'
      ..email = 'marcus.lee@example.com';
    final priya = Device(
      server,
      userId: 'user-2',
      device: 'priya',
      now: () => clock,
    );
    final carol = Device(
      server,
      userId: 'user-3',
      device: 'carol',
      now: () => clock,
    );
    final marcus = Device(
      server,
      userId: 'user-4',
      device: 'marcus',
      now: () => clock,
    );
    addTearDown(priya.dispose);
    addTearDown(carol.dispose);
    addTearDown(marcus.dispose);
    final store = _MemoryStore();
    store.data[Onboarding.storeKey] = Onboarding.welcomeRevision;
    final notes = NotesStore(store, now: () => clock);
    final state = SyncState(store);
    final sam = server.user('user-1');
    final account = Account(
      auth: FakeAuth(id: 'user-1', email: sam.email, name: sam.name),
      syncApi: (_) => FakeApi(server, device: 'sam-phone', userId: 'user-1'),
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
    addTearDown(account.dispose);
    final prefs = LayoutPrefs(store)..load();
    late String tripId;
    await tester.runAsync(() async {
      await notes.load();
      await account.restore();
      await account.signIn(email: sam.email, password: 'x');
      await account.createPassphrase('a good passphrase');
      final sharing = account.sharing!;
      final sync = account.sync!;
      await priya.boot();
      await carol.boot();
      await marcus.boot();
      server.now = () => clock;
      clock = at(3, 9, 0);
      notes.create(body: 'Morning pages\nSlept well.');
      Future<void> mine(DateTime when, String body) async {
        clock = when;
        final id = notes.create(body: body).id;
        if (body.startsWith('Lisbon')) tripId = id;
        await sync.syncNow();
        await sharing.shareNoteWithPeople(id, {
          priya.email: SpaceRole.member,
          carol.email: SpaceRole.viewer,
        });
        for (final device in [priya, carol]) {
          try {
            await accept(server, device.sharing, device.email);
          } on Object {
            // Already in the space.
          }
        }
        await sharing.refresh();
        await sync.syncNow();
      }

      Future<void> theirs(
        Device from,
        DateTime when,
        String body,
        SpaceRole role,
      ) async {
        clock = when;
        final note = from.notes.create(body: body);
        await from.sync.syncNow();
        await from.sharing.shareNoteWith(note.id, email: sam.email, role: role);
        try {
          await accept(server, sharing, sam.email);
        } on Object {
          // Already in the space.
        }
      }

      await theirs(
        marcus,
        at(2, 14, 20),
        'Reading club picks\nThe Overstory, Braiding Sweetgrass, Klara and '
        'the Sun',
        SpaceRole.viewer,
      );
      await mine(at(1, 10, 0), 'Offsite agenda\nRoom, lunch, the deck');
      await theirs(
        priya,
        at(1, 17, 30),
        'Packing list\nPassport, charger, sunscreen, the good shoes',
        SpaceRole.viewer,
      );
      await theirs(
        priya,
        at(0, 7, 50),
        'Dinner reservations\nFriday 8pm at the harbour, table for six',
        SpaceRole.viewer,
      );
      await mine(
        at(0, 8, 5),
        'Lisbon trip budget\nFlights \$620\nHotel 4 × \$95',
      );
      await theirs(
        marcus,
        at(0, 8, 40),
        'Team lunch on Friday\nBooked the long table, twelve of us',
        SpaceRole.member,
      );
      clock = at(0, 9, 4);
      server.now = () => clock = clock.add(const Duration(minutes: 11));
      for (final device in [priya, carol, marcus]) {
        await device.sharing.refresh();
        await device.sync.syncNow();
      }
      await sharing.refresh();
      await sync.syncNow();
    });
    await deviceAction('clean-bar');
    final restored = account.sharing;
    await tester.pumpWidget(
      KapyNotesApp(
        store: store,
        storeUpdates: quietStoreUpdates(store),
        notes: notes,
        rates: offlineRates(store),
        prefs: prefs,
        shortcuts: ShortcutPrefs(store)..load(),
        account: account,
      ),
    );
    await pumpUntil(tester, () {
      final sharing = account.sharing;
      return sharing != null &&
          !identical(sharing, restored) &&
          sharing.spaceOf(notes.byId(tripId)!) != null;
    });
    await tester.pumpAndSettle();
    final home = find.byKey(const ValueKey('note-back'));
    final folders = find.byKey(const ValueKey('bar-folders'));
    for (
      var taps = 0;
      taps < 3 && folders.evaluate().isEmpty && home.evaluate().isNotEmpty;
      taps++
    ) {
      await tester.tap(home);
      await tester.pumpAndSettle();
    }
    await tester.tap(folders);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('folders-shared-tile')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('shared-page')), findsOneWidget);
    expect(find.text('View only'), findsWidgets);
    for (final mode in [AppearanceMode.dark, AppearanceMode.light]) {
      await deviceAction(mode.name);
      prefs.appearance = mode;
      await tester.pumpAndSettle(const Duration(seconds: 1));
      expect(tester.takeException(), isNull, reason: 'shared ${mode.name}');
      await settledShot(tester, 'shared-${mode.name}', device: true);
    }
  });

  /// [body] once for each way up a tablet turns to, with the way in the name.
  Future<void> eachWay(
    WidgetTester tester,
    Future<void> Function(String way) body,
  ) async {
    for (final landscape in [true, false]) {
      if (!await turnTo(tester, landscape: landscape)) continue;
      await tester.pumpAndSettle(const Duration(seconds: 1));
      await body(way(tester));
    }
  }

  shots('tablet-note', _Kind.tablet, (tester) async {
    final seed = await _Seed.create();
    await launch(tester, seed);
    await eachWay(tester, (way) async {
      await openNote(tester, 'Lisbon trip budget');
      await both(tester, seed, 'tablet-note-$way');
    });
  });

  shots('tablet-kapy-ai', _Kind.tablet, (tester) async {
    final seed = await _Seed.create();
    await launch(tester, seed);
    await openNote(tester, 'Lisbon trip budget');
    await openKapyAi(tester, seed);
    await eachWay(tester, (way) async {
      await both(
        tester,
        seed,
        'tablet-kapy-ai-$way',
        show: () => hideKeyboard(tester),
      );
    });
  });

  shots('tablet-voice', _Kind.tablet, (tester) async {
    final seed = await _Seed.create();
    await launch(tester, seed);
    await openNote(tester, 'Call with Arjun');
    await openVoice(tester);
    await eachWay(tester, (way) async {
      await both(
        tester,
        seed,
        'tablet-voice-$way',
        show: () async {
          await tester.drag(
            find.byKey(const ValueKey('voice-ask-starters')),
            const Offset(-1500, 0),
          );
          await tester.pumpAndSettle();
          final size = tester.view.physicalSize / tester.view.devicePixelRatio;
          if (size.shortestSide < 700) {
            final summary = tester.state<ScrollableState>(
              find
                  .ancestor(
                    of: find.textContaining('Go through the pricing page'),
                    matching: find.byType(Scrollable),
                  )
                  .first,
            );
            summary.position.jumpTo(summary.position.pixels + 20);
            await tester.pumpAndSettle();
          }
        },
      );
    });
  });

  shots('tablet-rewind', _Kind.tablet, (tester) async {
    await deviceAction('clean-bar');
    await eachWay(tester, (way) async {
      await rewind(
        tester,
        name: 'tablet-rewind-month-$way',
        story: _november,
        cards: monthCards,
      );
    });
  });
}
