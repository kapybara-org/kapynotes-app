import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/app.dart';
import 'package:kapy_notes/billing/billing.dart';
import 'package:kapy_notes/billing/note_limit.dart';
import 'package:kapy_notes/billing/plan_terms.dart';
import 'package:kapy_notes/billing/trial_notice.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/system_questions.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/onboarding.dart';
import 'package:kapy_notes/data/rates.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/data/tags.dart';
import 'package:kapy_notes/data/task_library.dart';
import 'package:kapy_notes/sync/account.dart';
import 'package:kapy_notes/sync/doc_store.dart';
import 'package:kapy_notes/sync/key_store.dart';
import 'package:kapy_notes/sync/sync_state.dart';
import 'package:kapy_notes/ui/billing/pro_sheet.dart';
import 'package:kapy_notes/ui/billing/trial_notice_row.dart';
import 'package:kapy_notes/ui/focus_mode.dart';
import 'package:material_ui/material_ui.dart';

import 'billing_fakes.dart';
import '../sync/fake_server.dart';
import '../test_fonts.dart';

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'trial-notice-ui-test.json');
  @override
  Future<void> load() async {}
  @override
  Future<void> flush() async {}
  @override
  void put(String key, Object? value) => data[key] = value;
  @override
  void putNow(String key, Object? value) => data[key] = value;
}

class _TermsApi implements PlanTermsApi {
  @override
  Future<PlanTermsAnswer> fetch() async =>
      const PlanTermsAnswer(enforced: true, trialDays: 14, freeNoteLimit: 5);
}

/// The notice in the app itself, signed out on this device's own fortnight:
/// the one trial a widget test can run without an account to sign in to,
/// and the one place the app decides alone when the notice is due.
void main() {
  late _MemoryStore store;
  late LayoutPrefs prefs;
  late Account account;

  /// A signed-out device [left] from the end of its trial at [now], with
  /// [notes] of its own.
  Future<NotesStore> signedOutTrial({
    required DateTime now,
    required Duration left,
    required int notes,
  }) async {
    store = _MemoryStore();
    store.data[Onboarding.storeKey] = Onboarding.welcomeRevision;
    store.data['plans.v1'] = {
      'enforced': true,
      'enforcedSince': now
          .add(left)
          .subtract(const Duration(days: 14))
          .millisecondsSinceEpoch,
      'checkedAt': now.millisecondsSinceEpoch,
      'trialDays': 14,
      'freeNoteLimit': 5,
    };
    var tick = 0;
    final notesStore = NotesStore(
      store,
      now: () =>
          now.subtract(const Duration(days: 1)).add(Duration(minutes: tick++)),
    );
    await notesStore.load();
    for (var i = 0; i < notes; i++) {
      notesStore.create(body: 'Note $i');
    }

    final syncState = SyncState(store);
    account = Account(
      auth: FakeAuth(),
      syncApi: (_) => FakeApi(FakeServer()),
      keys: KeyStore(InMemorySecureStore()),
      notes: notesStore,
      state: syncState,
      store: store,
      tags: TagStore(store),
      tasks: TaskLibrary(
        notes: notesStore,
        store: store,
        state: syncState,
        storage: MemoryDocStorage(),
      ),
    );
    final terms = PlanTerms(store: store, api: _TermsApi(), now: () => now)
      ..loadCache();
    account.billing = Billing(
      session: account,
      userId: () => account.user?.id,
      token: () => account.token,
      api: (_) => FakeBillingApi(),
      store: FakePurchaseStore(supported: false),
      cache: store,
      terms: terms,
    );
    account.planTerms = terms;
    account.noteLimit = NoteLimit(
      notes: notesStore,
      account: account,
      terms: terms,
    );
    return notesStore;
  }

  Future<void> pumpApp(
    WidgetTester tester, {
    required TargetPlatform platform,
    required Size size,
    Duration left = const Duration(days: 2, hours: 4),
    int notes = 7,
    bool listShown = true,
    Map<String, Object?> seed = const {},
  }) async {
    AppPlatform.debugTargetPlatformOverride = platform;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final notesStore = await signedOutTrial(
      now: DateTime.now(),
      left: left,
      notes: notes,
    );
    store.data.addAll(seed);

    prefs = LayoutPrefs(store)..load();
    if (prefs.sidebarVisible != listShown) prefs.toggleSidebar();
    await tester.pumpWidget(
      KapyNotesApp(
        store: store,
        notes: notesStore,
        rates: RatesRepository(store),
        prefs: prefs,
        shortcuts: ShortcutPrefs(store)..load(),
        account: account,
      ),
    );
    await tester.pumpAndSettle();
  }

  /// Takes the app and the account down inside the test, for their timers:
  /// the harness looks for those before any tear-down runs.
  Future<void> end(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    account.dispose();
  }

  final card = find.byKey(const ValueKey('trial-notice'));

  testWidgets('a computer shows it at the top of the list, and See Pro sells', (
    tester,
  ) async {
    await pumpApp(
      tester,
      platform: TargetPlatform.macOS,
      size: const Size(1100, 760),
    );
    expect(card, findsOneWidget);
    expect(find.text('Your Pro trial ends in 3 days'), findsOneWidget);
    expect(
      find.textContaining('2 of your 7 notes turn read\u2060-\u2060only.'),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey('trial-notice-see-pro')));
    await tester.pumpAndSettle();
    expect(find.byType(ProSheet), findsOneWidget);
    expect(card, findsNothing, reason: 'seen, so it is the end of it');
    expect(store.data['trialNotice.v1'], isA<Map<Object?, Object?>>());
    await end(tester);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('with the list hidden it waits, and Show notes wears a dot', (
    tester,
  ) async {
    await pumpApp(
      tester,
      platform: TargetPlatform.macOS,
      size: const Size(1100, 760),
      listShown: false,
    );
    expect(card, findsNothing);
    expect(find.byKey(const ValueKey('page-show-list-dot')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('page-show-list')));
    await tester.pumpAndSettle();
    expect(card, findsOneWidget);
    expect(find.byKey(const ValueKey('page-show-list-dot')), findsNothing);
    await end(tester);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets(
    'Focus mode\'s tip never comes beside it, shown or waiting behind the '
    'list button',
    (tester) async {
      await pumpApp(
        tester,
        platform: TargetPlatform.macOS,
        size: const Size(1100, 760),
        seed: {Onboarding.setupKey: true, 'focusModeTipSessions.v1': 1},
      );
      final tip = find.byType(FocusTip);
      expect(card, findsOneWidget);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pumpAndSettle();
      expect(prefs.sidebarVisible, isFalse);
      await tester.pump(const Duration(seconds: 70));
      await tester.pumpAndSettle();
      expect(tip, findsNothing);

      await tester.tap(find.byKey(const ValueKey('page-show-list')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('trial-notice-close')));
      await tester.pumpAndSettle();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(tip, findsOneWidget, reason: 'with the notice gone, it may come');
      await end(tester);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets('a phone shows it on Home, and × is the end of it', (
    tester,
  ) async {
    await pumpApp(
      tester,
      platform: TargetPlatform.iOS,
      size: const Size(393, 852),
    );
    if (find.byKey(const ValueKey('note-back')).evaluate().isNotEmpty) {
      await tester.tap(find.byKey(const ValueKey('note-back')));
      await tester.pumpAndSettle();
    }
    expect(card, findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('trial-notice-close')));
    await tester.pumpAndSettle();
    expect(card, findsNothing);
    expect(find.byType(ProSheet), findsNothing);
    await end(tester);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets(
    "right after one of the system's questions it waits, then comes",
    (tester) async {
      addTearDown(SystemQuestions.debugReset);
      await tester.runAsync(() => SystemQuestions.ask(() async {}));
      await pumpApp(
        tester,
        platform: TargetPlatform.macOS,
        size: const Size(1100, 760),
      );
      expect(card, findsNothing);

      SystemQuestions.debugReset();
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
      expect(card, findsOneWidget);
      await end(tester);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets('more than three days out, or nothing to lock, says nothing', (
    tester,
  ) async {
    await pumpApp(
      tester,
      platform: TargetPlatform.macOS,
      size: const Size(1100, 760),
      left: const Duration(days: 4),
    );
    expect(card, findsNothing);
    await end(tester);

    await pumpApp(
      tester,
      platform: TargetPlatform.macOS,
      size: const Size(1100, 760),
      notes: 5,
    );
    expect(card, findsNothing);
    expect(find.byKey(const ValueKey('page-show-list-dot')), findsNothing);
    await end(tester);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  group('looks', () {
    setUpAll(loadTestFonts);
    final now = DateTime(2026, 12, 26, 10);
    for (final (name, platform, width, left) in [
      (
        'computer_soon',
        TargetPlatform.macOS,
        300.0,
        const Duration(days: 2, hours: 4),
      ),
      ('phone_last_day', TargetPlatform.iOS, 393.0, const Duration(hours: 5)),
    ]) {
      for (final dark in [false, true]) {
        final look = '${name}_${dark ? 'dark' : 'light'}';
        testWidgets('as $look', (tester) async {
          AppPlatform.debugTargetPlatformOverride = platform;
          addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
          tester.view.physicalSize = Size(width, 240);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          await signedOutTrial(now: now, left: left, notes: 7);
          await tester.runAsync(account.restore);
          final notice = TrialNotice(
            account: account,
            store: store,
            calm: () => true,
            now: () => now,
          );
          final theme = dark ? KapyTheme.dark() : KapyTheme.light();
          await tester.pumpWidget(
            MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: theme,
              home: Scaffold(
                backgroundColor: theme.scaffoldBackgroundColor,
                body: Align(
                  alignment: Alignment.topCenter,
                  child: RepaintBoundary(
                    key: const ValueKey('trial-notice-look'),
                    child: ColoredBox(
                      color: theme.scaffoldBackgroundColor,
                      child: Padding(
                        padding: const EdgeInsets.all(8),
                        child: TrialNoticeRow(
                          notice: notice,
                          onSeePro: () {},
                          now: () => now,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(card, findsOneWidget);
          // "read-only" stays on one line.
          const readOnly = 'read\u2060-\u2060only';
          final body = tester.renderObject<RenderParagraph>(
            find.descendant(
              of: find.textContaining(readOnly),
              matching: find.byType(RichText),
            ),
          );
          final start = body.text.toPlainText().indexOf(readOnly);
          final lines = {
            for (final box in body.getBoxesForSelection(
              TextSelection(
                baseOffset: start,
                extentOffset: start + readOnly.length,
              ),
            ))
              box.top,
          };
          expect(lines, hasLength(1), reason: '"read-only" breaks');
          await expectLater(
            find.byKey(const ValueKey('trial-notice-look')),
            matchesGoldenFile('goldens/trial_notice_$look.png'),
          );
          notice.dispose();
          await end(tester);
        });
      }
    }
  });
}
