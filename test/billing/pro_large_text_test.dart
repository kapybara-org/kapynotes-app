import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/app.dart';
import 'package:kapy_notes/billing/billing.dart';
import 'package:kapy_notes/billing/entitlements.dart';
import 'package:kapy_notes/billing/note_limit.dart';
import 'package:kapy_notes/billing/plan_terms.dart';
import 'package:kapy_notes/billing/purchase_store.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/data/note_attachment.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/onboarding.dart';
import 'package:kapy_notes/data/rates.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/data/tags.dart';
import 'package:kapy_notes/data/task_library.dart';
import 'package:kapy_notes/import/import_model.dart';
import 'package:kapy_notes/sync/account.dart';
import 'package:kapy_notes/sync/doc_store.dart';
import 'package:kapy_notes/sync/key_store.dart';
import 'package:kapy_notes/sync/sync_state.dart';
import 'package:kapy_notes/ui/account/add_ons_group.dart';
import 'package:kapy_notes/ui/account/plan_group.dart';
import 'package:kapy_notes/ui/billing/note_limit_dialog.dart';
import 'package:kapy_notes/ui/billing/pro_sheet.dart';
import 'package:kapy_notes/ui/import/import_notes.dart';
import 'package:kapy_notes/ui/import/import_parts.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_panel.dart';
import 'package:kapy_notes/ui/onboarding/onboarding_flow.dart';
import 'package:kapy_notes/ui/recaps/recap_drawer.dart';
import 'package:kapy_notes/ui/settings_dialog.dart';
import 'package:kapy_notes/ui/storage_full_sheet.dart';
import 'package:material_ui/material_ui.dart';

import '../fake_kapy_ai.dart';
import '../golden_test.dart' show pumpForGolden;
import '../recaps/recap_fixtures.dart';
import '../recaps/recap_maker_fixtures.dart';
import '../support/onboarding_account.dart';
import '../support/sharing_devices.dart';
import '../support/large_text_screens.dart';
import '../sync/fake_server.dart';
import '../sync/settings_sections_test.dart' show pumpSettings;
import '../test_fonts.dart';
import 'billing_fakes.dart';

/// KAP-1043: every place that offers Pro, read whole at every text size a
/// phone or a computer can set. On each screen of [phoneScreens] and
/// [computerScreens], light and dark by turns, each place shows its price,
/// its words and its buttons with no word broken, nothing cut by its box or
/// a clip, nothing under the buttons at its foot, and every line reachable
/// by scrolling, with long prices.
void main() {
  setUpAll(loadTestFonts);

  final screens = [...phoneScreens, ...computerScreens];
  Brightness look(TextScreen screen) {
    final i = screens.indexOf(screen);
    return i > 0 && i.isOdd ? Brightness.dark : Brightness.light;
  }

  ThemeData theme(TextScreen screen) =>
      look(screen) == Brightness.light ? KapyTheme.light() : KapyTheme.dark();

  /// Puts the test on [screen] and starts collecting overflows.
  Overflows on(WidgetTester tester, TextScreen screen) {
    useScreen(tester, screen, brightness: look(screen));
    return Overflows();
  }

  Future<void> expectWhole(
    WidgetTester tester,
    Overflows overflows,
    Finder place, {
    Finder? scrolling,
  }) async {
    final unread = place.evaluate().isEmpty
        ? const <String>[]
        : await unreadable(tester, place, scrolling: scrolling);
    final found = overflows.stop();
    expect(place, findsWidgets);
    expect([...found, ...unread], isEmpty);
  }

  /// A page with a button that opens [show], tapped.
  Future<void> openFrom(
    WidgetTester tester,
    TextScreen screen,
    void Function(BuildContext context) show,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: theme(screen),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => show(context),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  group('the Pro sheet', () {
    // Each door's state, and what it came for: the note limit, Import and
    // Settings come signed out or Free for notes; Kapy AI's card for Kapy AI;
    // the recaps drawer for recaps; voice for voice.
    const states = {
      'signed out': ProFocus.notes,
      'Free': ProFocus.kapyAi,
      'in the trial': ProFocus.voice,
      'with Pro and its packs': ProFocus.recaps,
      'with no price from the store': ProFocus.notes,
    };
    for (final MapEntry(key: state, value: focus) in states.entries) {
      for (final screen in screens) {
        testWidgets('$state, $screen', (tester) async {
          final overflows = on(tester, screen);
          final session = FakeSession();
          if (state != 'signed out') session.signIn('user-1');
          final api = FakeBillingApi()
            ..answer = switch (state) {
              'in the trial' => () => trialFor(const Duration(days: 9)),
              'with Pro and its packs' => proWithTalk,
              _ => afterTrial,
            };
          final store = FakePurchaseStore(supported: screen.phone)
            ..offerList = const [
              StoreOffer(sku: Sku.proLifetime, price: '₹1,999.00'),
              StoreOffer(sku: Sku.storage5gb, price: 'CHF 24.00'),
              StoreOffer(sku: Sku.voice1000, price: '₹1,999.00'),
            ];
          if (state == 'with no price from the store') {
            store.offersFailure = Exception('no answer');
          }
          final billing = Billing(
            session: session,
            userId: () => session.userId,
            token: () => session.userId == null ? null : 'token',
            api: (_) => api,
            store: store,
          );
          addTearDown(billing.dispose);
          if (session.userId != null) await tester.runAsync(billing.refresh);

          await openFrom(
            tester,
            screen,
            (context) => showProSheet(
              context,
              billing: billing,
              signIn: () async {},
              focus: focus,
            ),
          );
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pumpAndSettle();

          await expectWhole(tester, overflows, find.byType(ProSheet));
        });
      }
    }
  });

  group('the first run’s Pro page', () {
    for (final screen in screens) {
      testWidgets('signed out, $screen', (tester) async {
        // The steps before Pro are other pages: only Pro's own count.
        final overflows = on(tester, screen);
        await pumpForGolden(
          tester,
          size: screen.size,
          brightness: look(screen),
          platform: screen.platform,
          withNote: false,
          firstRun: true,
          onboarding: true,
          sidebarVisible: false,
          accountFor: (store, notes) {
            store.data['plans.v1'] = {
              'enforced': true,
              'checkedAt': DateTime.now().millisecondsSinceEpoch,
              'trialDays': 14,
              'freeNoteLimit': 20,
              'proWebPrice': {'amount': 199900, 'currency': 'INR'},
            };
            final terms = PlanTerms(store: store, api: _NoAnswer())
              ..loadCache();
            addTearDown(terms.dispose);
            return signedOutAccount(
              store,
              notes,
              purchases: FakePurchaseStore(supported: screen.phone)
                ..offerList = const [
                  StoreOffer(sku: Sku.proLifetime, price: '₹1,999.00'),
                ],
              terms: terms,
            );
          },
          kapyAi: FakeKapyAi(),
        );
        await _toThePro(tester);
        overflows.found.clear();
        await tester.pump();
        // It opens on what it offers, not on a picture with the buttons
        // over the words: the heading's first line is in sight, uncovered.
        final heading = find.text('Write without limits');
        final top = tester.getRect(heading);
        final hits = tester.hitTestOnBinding(
          Offset(top.center.dx, top.top + 8),
        );
        final opensOnHeading = hits.path.any(
          (entry) => entry.target == tester.renderObject(heading),
        );

        await expectWhole(tester, overflows, find.byType(OnboardingFlow));
        expect(opensOnHeading, isTrue, reason: 'the heading starts in sight');
      });
    }
  });

  group('the note limit dialog', () {
    for (final creating in [false, true]) {
      for (final screen in screens) {
        testWidgets('${creating ? 'a new note' : 'a read-only note'}, '
            '$screen', (tester) async {
          final overflows = on(tester, screen);
          await openFrom(
            tester,
            screen,
            (context) => showNoteLimitDialog(
              context,
              limit: 20,
              creating: creating,
              canBuy: true,
              trialDays: 14,
            ),
          );

          await expectWhole(
            tester,
            overflows,
            find.byKey(const ValueKey('note-limit-dialog')),
          );
        });
      }
    }
  });

  group('Kapy AI’s locked card', () {
    for (final screen in screens) {
      testWidgets('in the panel, $screen', (tester) async {
        final overflows = on(tester, screen);
        final controller = KapyAiPanelController()..open();
        addTearDown(controller.dispose);
        await tester.pumpWidget(
          MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: theme(screen),
            home: Scaffold(
              body: SafeArea(
                child: KapyAiPanel(
                  kapyAi: _LockedUpFront(),
                  controller: controller,
                  compact: true,
                  inSheet: screen.phone,
                  noteOf: (_) => null,
                  onOpenNote: (_) {},
                  onManageAccounts: () {},
                  onSignIn: () {},
                  onUpgrade: () async {},
                  onClose: () {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Kapy AI Cloud is part of Pro'), findsOneWidget);

        await expectWhole(tester, overflows, find.byType(KapyAiPanel));
      });

      testWidgets('in the recaps drawer, $screen', (tester) async {
        final world = MakerWorld();
        await tester.runAsync(
          () => world.start(
            engine: ScriptedEngine([monthDigest, monthAnswer]),
            left: 412,
          ),
        );
        addTearDown(world.maker.dispose);
        world.ai.held = const KapyCloudLocked(signIn: true, upgrade: true);
        final overflows = on(tester, screen);
        await openFrom(
          tester,
          screen,
          (context) => showRecapDrawer(
            context,
            world.month,
            maker: world.maker,
            hooks: RecapDrawerHooks(
              onAsk: (_) {},
              saveAsNote: (_) {},
              shareImage: (_, _, _) async {},
              onManageAccounts: () {},
              onSignIn: () {},
              onUpgrade: () {},
            ),
            anchor: const Rect.fromLTWH(10, 10, 24, 24),
          ),
        );
        expect(find.text('Kapy AI Cloud is part of Pro'), findsOneWidget);

        await expectWhole(tester, overflows, find.byType(RecapDrawer));
      });
    }
  });

  group('Import over the limit', () {
    for (final screen in screens) {
      testWidgets('signed out, $screen', (tester) async {
        // The steps before the summary are other pages: only its own count.
        final overflows = on(tester, screen);
        final (notes, account) = await _overTheLimit(tester);
        account.billing = billingFor(FakeSession(), FakeBillingApi());
        unawaited(
          showImportNotes(
            tester.element(
              find
                  .descendant(
                    of: find.byType(Navigator).first,
                    matching: find.byType(Material),
                  )
                  .first,
            ),
            notes: notes,
            account: account,
            picker: const _Exports(),
          ),
        );
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('Evernote').first);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Evernote').first);
        await tester.pumpAndSettle();
        // The list of apps is another page, and at the smallest window it
        // runs past the right edge (see reports/KAPY-319.md): press its
        // button the way a keyboard would, without hitting it.
        tester
            .widget<TextButton>(find.byKey(const ValueKey('import-choose')))
            .onPressed!();
        for (var i = 0; i < 60; i++) {
          if (find.text('Upgrade to edit them all').evaluate().isNotEmpty) {
            break;
          }
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump(const Duration(milliseconds: 20));
        }
        expect(find.text('Upgrade to edit them all'), findsOneWidget);
        overflows.found.clear();
        await tester.pump();

        await expectWhole(tester, overflows, find.byType(ImportFrame));
      });
    }
  });

  group('Settings › Account', () {
    for (final screen in screens) {
      testWidgets('Plan on Free, $screen', (tester) async {
        final overflows = on(tester, screen);
        await pumpSettings(
          tester,
          size: screen.size,
          asSheet: screen.phone,
          section: SettingsSection.account,
          entitlements: afterTrial(),
          brightness: look(screen),
        );

        await expectWhole(
          tester,
          overflows,
          find.byType(PlanGroup),
          scrolling: find.byType(SettingsDialog),
        );
      });

      testWidgets('Plan and Add-ons with Pro, $screen', (tester) async {
        final overflows = on(tester, screen);
        await pumpSettings(
          tester,
          size: screen.size,
          asSheet: screen.phone,
          section: SettingsSection.account,
          entitlements: entitlementsFor(pro: true),
          brightness: look(screen),
        );

        for (final group in [PlanGroup, AddOnsGroup]) {
          await expectWhole(
            tester,
            overflows,
            find.byType(group),
            scrolling: find.byType(SettingsDialog),
          );
        }
      });
    }
  });

  group('sharing’s “part of Pro”', () {
    for (final screen in screens) {
      testWidgets('on Free, $screen', (tester) async {
        final overflows = on(tester, screen);
        final alice = Device(FakeServer(), userId: 'user-1', device: 'a');
        addTearDown(alice.dispose);
        final session = FakeSession()..signIn(alice.userId);
        final billing = billingFor(
          session,
          FakeBillingApi()..answer = () => entitlementsFor(sync: false),
        );
        addTearDown(billing.dispose);
        late Note note;
        await tester.runAsync(() async {
          await alice.boot();
          note = alice.notes.create(body: 'Holiday budget');
          await alice.sync.syncNow();
          await billing.refresh();
        });
        await tester.pumpWidget(opener(note, alice.sharing, billing: billing));
        await tester.tap(find.text('open'));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('share-email')),
          'dan@example.com',
        );
        await tester.pumpAndSettle();
        final invite = find.byKey(const ValueKey('share-submit-Invite'));
        await tester.ensureVisible(invite);
        await tester.pumpAndSettle();
        await tester.tap(invite);
        await tester.pumpAndSettle();
        expect(find.text('Editing together is part of Pro'), findsOneWidget);

        await expectWhole(
          tester,
          overflows,
          find.byKey(const ValueKey('share-free')),
          scrolling: find.byWidgetPredicate(
            (widget) => widget.runtimeType.toString() == '_SheetScaffold',
          ),
        );
      });
    }
  });

  group('Settings › Kapy AI', () {
    setUp(() => kapyAiAvailable = true);
    tearDown(
      () => kapyAiAvailable = const bool.fromEnvironment('KAPYNOTES_KAPY_AI'),
    );
    for (final screen in screens) {
      testWidgets('on Free, $screen', (tester) async {
        final overflows = on(tester, screen);
        final store = _Store();
        final notes = NotesStore(store);
        await tester.runAsync(notes.load);
        await openFrom(
          tester,
          screen,
          (context) => showSettings(
            context,
            layoutPrefs: LayoutPrefs(store),
            shortcuts: ShortcutPrefs(store)..load(),
            rates: RatesRepository(store),
            notes: notes,
            kapyAi: FakeKapyAi(),
            section: SettingsSection.kapyAi,
          ),
        );

        for (final row in ['kapy-ai-default-model', 'kapy-ai-see-plans']) {
          await expectWhole(
            tester,
            overflows,
            find.byKey(ValueKey(row)),
            scrolling: find.byType(SettingsDialog),
          );
        }
      });
    }
  });

  group('storage full', () {
    for (final screen in screens) {
      testWidgets('a video, $screen', (tester) async {
        final overflows = on(tester, screen);
        await openFrom(
          tester,
          screen,
          (context) => showStorageFullSheet(
            context,
            NoteVideoRef(
              offset: 0,
              hash: 'v',
              key: Uint8List(32),
              mime: 'video/mp4',
              bytes: 1,
              width: 1280,
              height: 720,
              durationMs: 42000,
            ),
          ),
        );

        await expectWhole(
          tester,
          overflows,
          find.byKey(const ValueKey('storage-full')),
        );
      });
    }
  });

  group('at 200% on an iPhone', () {
    const screen = TextScreen(Size(390, 844), TargetPlatform.iOS, 2);

    testWidgets('the first run’s Pro page', (tester) async {
      useScreen(tester, screen);
      // The appearance step's picture is another page (see
      // reports/KAPY-319.md): only Pro's own overflows count.
      final overflows = Overflows();
      await pumpForGolden(
        tester,
        size: screen.size,
        brightness: Brightness.light,
        platform: screen.platform,
        withNote: false,
        firstRun: true,
        onboarding: true,
        sidebarVisible: false,
        accountFor: (store, notes) =>
            signedOutAccount(store, notes, purchases: FakePurchaseStore()),
        kapyAi: FakeKapyAi(),
      );
      await _toThePro(tester);
      overflows.found.clear();
      await tester.pump();
      expect(overflows.stop(), isEmpty);

      await expectLater(
        find.byType(KapyNotesApp),
        matchesGoldenFile('../goldens/onboarding_phone_light_7_pro_200.png'),
      );
    });

    testWidgets('the Pro sheet', (tester) async {
      useScreen(tester, screen);
      final session = FakeSession();
      final billing = Billing(
        session: session,
        userId: () => session.userId,
        token: () => null,
        api: (_) => FakeBillingApi(),
        store: FakePurchaseStore(),
      );
      addTearDown(billing.dispose);
      await openFrom(
        tester,
        screen,
        (context) =>
            showProSheet(context, billing: billing, signIn: () async {}),
      );

      await expectLater(
        find.byType(ProSheet),
        matchesGoldenFile('goldens/pro_sheet_phone_light_200.png'),
      );
    });
  });
}

/// Goes through the first-run steps to Pro, the way "Not now" or the main
/// button does at each.
Future<void> _toThePro(WidgetTester tester) async {
  for (
    var step = 0;
    step < 12 && find.text('Write without limits').evaluate().isEmpty;
    step++
  ) {
    final quiet = find.byKey(const ValueKey('onboarding-not-now'));
    final button = quiet.evaluate().isEmpty
        ? find.byKey(const ValueKey('onboarding-primary'))
        : quiet;
    // At the accessibility sizes the buttons scroll with the words.
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pumpAndSettle();
  }
  expect(find.text('Write without limits'), findsOneWidget);
}

/// The app, signed out with seven notes on a device whose own days of Pro
/// ran out a week ago, so two are past Free's five.
Future<(NotesStore, Account)> _overTheLimit(WidgetTester tester) async {
  final store = _Store();
  store.data[Onboarding.setupKey] = true;
  final now = DateTime.now();
  store.data['plans.v1'] = {
    'enforced': true,
    'enforcedSince': now
        .subtract(const Duration(days: 21))
        .millisecondsSinceEpoch,
    'checkedAt': now.millisecondsSinceEpoch,
    'trialDays': 14,
    'freeNoteLimit': 5,
  };
  var tick = 0;
  final notes = NotesStore(
    store,
    now: () =>
        now.subtract(const Duration(days: 1)).add(Duration(minutes: tick++)),
  );
  await notes.load();
  for (var i = 0; i < 7; i++) {
    notes.create(body: 'Note $i');
  }
  final syncState = SyncState(store);
  final account = Account(
    auth: FakeAuth(),
    syncApi: (_) => FakeApi(FakeServer()),
    keys: KeyStore(InMemorySecureStore()),
    notes: notes,
    state: syncState,
    store: store,
    tags: TagStore(store),
    tasks: TaskLibrary(
      notes: notes,
      store: store,
      state: syncState,
      storage: MemoryDocStorage(),
    ),
  );
  final terms = PlanTerms(store: store, api: _LimitTerms());
  account.planTerms = terms;
  account.noteLimit = NoteLimit(notes: notes, account: account, terms: terms);
  addTearDown(account.dispose);
  await tester.pumpWidget(
    KapyNotesApp(
      store: store,
      notes: notes,
      rates: RatesRepository(store),
      prefs: LayoutPrefs(store)..load(),
      shortcuts: ShortcutPrefs(store)..load(),
      account: account,
    ),
  );
  await tester.pumpAndSettle();
  return (notes, account);
}

class _Store extends LocalStore {
  _Store() : super(fileName: 'pro-large-text-test.json') {
    data[Onboarding.storeKey] = Onboarding.welcomeRevision;
  }

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;

  @override
  void putNow(String key, Object? value) => data[key] = value;
}

/// A server that never answers: the price already kept is the one shown.
class _NoAnswer implements PlanTermsApi {
  @override
  Future<PlanTermsAnswer> fetch() => Completer<PlanTermsAnswer>().future;
}

/// Two Evernote exports, whatever is asked for.
class _Exports extends ImportFilePicker {
  const _Exports();

  @override
  Future<List<ImportInput>> files(List<String> extensions) async => const [
    ImportInput('test/fixtures/import/evernote/Travel.enex'),
    ImportInput('test/fixtures/import/evernote/Recipes.enex'),
  ];

  @override
  Future<ImportInput?> folder() async => null;
}

class _LimitTerms implements PlanTermsApi {
  @override
  Future<PlanTermsAnswer> fetch() async =>
      const PlanTermsAnswer(enforced: true, trialDays: 14, freeNoteLimit: 5);
}

/// Kapy AI with Kapy AI Cloud closed to a signed-out device before anything
/// is asked.
class _LockedUpFront extends FakeKapyAi {
  @override
  KapyCloudLocked? get lockedUpFront => const KapyCloudLocked(
    signIn: true,
    upgrade: true,
    fallbacks: [FakeKapyAi.appleIntelligence],
  );
}
