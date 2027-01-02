import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:kapy_notes/ai/talk/platform_talk_audio.dart';
import 'package:kapy_notes/billing/billing.dart';
import 'package:kapy_notes/billing/entitlements.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/tags.dart';
import 'package:kapy_notes/data/task_library.dart';
import 'package:kapy_notes/data/rates.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/sync/account.dart';
import 'package:kapy_notes/sync/doc_store.dart';
import 'package:kapy_notes/sync/key_store.dart';
import 'package:kapy_notes/sync/sync_state.dart';
import 'package:kapy_notes/ui/account/add_ons_group.dart';
import 'package:kapy_notes/ui/billing/talk_time_format.dart';
import 'package:kapy_notes/ui/billing/talk_time_sheet.dart';
import 'package:kapy_notes/ui/settings_dialog.dart';
import 'package:kapy_notes/ui/spaces_rail.dart' show AccountAvatar;

import '../sync/fake_server.dart';
import 'billing_fakes.dart';

class _Store extends LocalStore {
  _Store() : super(fileName: 'settings-pro-row-test.json');
  @override
  Future<void> load() async {}
  @override
  Future<void> flush() async {}
  @override
  void put(String key, Object? value) => data[key] = value;
  @override
  void putNow(String key, Object? value) => data[key] = value;
}

/// Settings on Account & sync, for an account that signed in with billing
/// already following it — the order `main` wires them in.
Future<Account> pumpSettings(
  WidgetTester tester, {
  required FakePurchaseStore purchases,
  Entitlements Function()? answer,
}) async {
  tester.view.physicalSize = const Size(880, 700);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final server = FakeServer();
  final store = _Store();
  final notes = NotesStore(store);
  final api = FakeBillingApi();
  if (answer != null) api.answer = answer;
  final syncState = SyncState(store);
  final account = Account(
    auth: FakeAuth(
      id: 'user-1',
      email: server.user('user-1').email,
      name: server.user('user-1').name,
      image: server.user('user-1').image,
    ),
    syncApi: (_) => FakeApi(server, device: 'device-1', userId: 'user-1'),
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
  account.billing = Billing(
    session: account,
    userId: () => account.user?.id,
    token: () => account.token,
    api: (_) => api,
    store: purchases,
    cache: store,
  );
  addTearDown(account.dispose);
  await tester.runAsync(() async {
    await notes.load();
    await account.restore();
    await account.signIn(email: 'a@b.co', password: 'x');
    await account.createPassphrase('a good passphrase');
  });

  await tester.pumpWidget(
    MaterialApp(
      theme: KapyTheme.dark(),
      home: Scaffold(
        body: SettingsDialog(
          layoutPrefs: LayoutPrefs(store)..load(),
          shortcuts: ShortcutPrefs(store)..load(),
          rates: RatesRepository(store),
          notes: notes,
          account: account,
          section: SettingsSection.account,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return account;
}

void main() {
  testWidgets('the plan row names the plan and opens Pro', (tester) async {
    final purchases = FakePurchaseStore();
    await pumpSettings(tester, purchases: purchases);

    expect(find.byKey(const ValueKey('plan-current')), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('plan-current')),
        matching: find.text('Pro Lifetime'),
      ),
      findsOneWidget,
    );
    expect(
      find.textContaining(
        RegExp(
          r'Online speech to text covers a language this \w+ can’t do, for '
          r'15 min a month\.$',
        ),
      ),
      findsOneWidget,
    );
    // The store was told whose purchases these will be as soon as the
    // account signed in, not at the moment of buying.
    expect(purchases.log, contains('logIn user-1'));

    await tester.tap(find.byKey(const ValueKey('plan-get-pro')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('pro-buy')), findsOneWidget);
  });

  testWidgets('a trial says how long is left, right in the row', (
    tester,
  ) async {
    final account = await pumpSettings(
      tester,
      purchases: FakePurchaseStore(),
      answer: () => trialFor(const Duration(days: 8, hours: 3)),
    );

    final plan = find.byKey(const ValueKey('plan-current'));
    expect(
      find.descendant(of: plan, matching: find.text('Pro trial')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: plan, matching: find.text('Ends in 9 days')),
      findsOneWidget,
    );
    expect(
      find.text(
        'Then sync, sharing and online voice stop. Minutes start again each '
        'month. Summaries are for the whole trial, and rewriting one counts '
        'as one. Extra minutes you buy never run out.',
      ),
      findsOneWidget,
    );

    // Cancel the real trial-end timer before Flutter checks for leaked timers.
    final billing = account.billing;
    account.billing = null;
    billing?.dispose();
  });

  testWidgets('a trial with a reset date still keeps summaries for the trial', (
    tester,
  ) async {
    final account = await pumpSettings(
      tester,
      purchases: FakePurchaseStore(),
      answer: () => Entitlements(
        plan: 'free',
        storageBytes: 100 * 1024 * 1024,
        storageUsedBytes: 0,
        speechSecondsPerMonth: 900,
        speechCreditSeconds: 10 * 60,
        speechResetsAt: DateTime(2026, 2, 1),
        sync: true,
        sharing: true,
        trialEndsAt: DateTime.now().add(const Duration(days: 8, hours: 3)),
      ),
    );

    expect(
      find.text(
        'Then sync, sharing and online voice stop. Minutes start again on '
        '1 Feb. Summaries are for the whole trial, and rewriting one counts '
        'as one. Your 10 extra minutes never run out.',
      ),
      findsOneWidget,
    );

    final billing = account.billing;
    account.billing = null;
    billing?.dispose();
  });

  testWidgets(
    'a build with nothing to sell still explains its plan and limits',
    (tester) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      await pumpSettings(
        tester,
        purchases: FakePurchaseStore(supported: false),
      );

      expect(find.byKey(const ValueKey('plan-current')), findsOneWidget);
      // Free spends no online minutes or summaries, so only its storage
      // is counted.
      expect(
        find.byKey(const ValueKey('plan-transcription-usage')),
        findsNothing,
      );
      expect(find.byKey(const ValueKey('plan-summary-usage')), findsNothing);
      expect(find.byKey(const ValueKey('plan-storage-usage')), findsOneWidget);
      // It explains usage without offering a purchase this build cannot make.
      expect(find.byKey(const ValueKey('plan-get-pro')), findsNothing);
    },
  );

  testWidgets('a desktop build can sell through secure web checkout', (
    tester,
  ) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    await pumpSettings(tester, purchases: FakePurchaseStore(supported: false));

    expect(find.byKey(const ValueKey('plan-get-pro')), findsOneWidget);
  });

  testWidgets('opening Settings asks for the plan after its first frame, so '
      'the face behind it, waiting for Pro’s crown, builds cleanly', (
    tester,
  ) async {
    final account = await pumpSettings(tester, purchases: FakePurchaseStore());
    final dialog = tester.widget<SettingsDialog>(find.byType(SettingsDialog));
    Widget behind({Widget? settings}) => MaterialApp(
      theme: KapyTheme.dark(),
      home: Scaffold(
        body: Column(
          children: [
            AccountAvatar(
              onPressed: () {},
              user: account.user,
              billing: account.billing,
            ),
            if (settings != null) Expanded(child: settings),
          ],
        ),
      ),
    );
    await tester.pumpWidget(behind());
    await tester.pumpWidget(
      behind(
        settings: KeyedSubtree(key: UniqueKey(), child: dialog),
      ),
    );
    expect(tester.takeException(), isNull);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('plan-current')), findsOneWidget);

    final billing = account.billing;
    account.billing = null;
    billing?.dispose();
  });

  group('add-ons', () {
    /// Ends the test as the others do, with the trial-end timer cancelled.
    void release(Account account) {
      final billing = account.billing;
      account.billing = null;
      billing?.dispose();
    }

    Finder buy(Sku sku) => find.byKey(ValueKey('add-on-buy-${sku.id}'));

    testWidgets('on a phone with Pro, each add-on’s price is its button, and '
        'buys through the store', (tester) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      final purchases = FakePurchaseStore();
      final account = await pumpSettings(
        tester,
        purchases: purchases,
        answer: () => entitlementsFor(pro: true),
      );
      await tester.ensureVisible(find.byKey(const ValueKey('add-ons')));
      await tester.pumpAndSettle();

      expect(find.text('5 GB more storage'), findsOneWidget);
      expect(find.text('Added to your storage for good'), findsOneWidget);
      expect(find.text('1,000 minutes of speech to text'), findsOneWidget);
      expect(
        find.text('Used after your 2 hours a month. They never run out.'),
        findsOneWidget,
      );
      expect(
        find.text('Each is paid once, with no subscription.'),
        findsOneWidget,
      );
      for (final sku in const [Sku.storage5gb, Sku.voice1000]) {
        expect(
          find.descendant(of: buy(sku), matching: find.text(r'$10.00')),
          findsOneWidget,
        );
      }
      expect(find.text('Buy'), findsNothing);

      await tester.tap(buy(Sku.voice1000));
      await tester.pumpAndSettle();
      expect(purchases.log, contains('buy voice_1000 as user-1'));
      release(account);
    });

    testWidgets('on a computer with Pro, the add-ons say where to buy them, '
        'with no price and no Buy', (tester) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      final account = await pumpSettings(
        tester,
        purchases: FakePurchaseStore(supported: false),
        answer: () => entitlementsFor(pro: true),
      );

      expect(find.text('On your phone'), findsNWidgets(2));
      expect(find.text(AddOnsGroup.where), findsOneWidget);
      expect(find.text(AddOnsGroup.whereWithTalk), findsNothing);
      expect(find.text(r'$10.00'), findsNothing);
      expect(buy(Sku.storage5gb), findsNothing);
      expect(buy(Sku.voice1000), findsNothing);
      release(account);
    });

    testWidgets('while talk time is on sale, it has a row whose Choose opens '
        'its sheet', (tester) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      final account = await pumpSettings(
        tester,
        purchases: FakePurchaseStore()..offerList = talkOffers(),
        answer: proWithTalk,
      );
      await tester.ensureVisible(find.byKey(const ValueKey('add-on-talk')));
      await tester.pumpAndSettle();

      expect(find.text('Talk time'), findsOneWidget);
      expect(find.text(talkTimeAddOnDetail), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('add-on-choose-talk')));
      await tester.pumpAndSettle();
      expect(find.byType(TalkTimeSheet), findsOneWidget);
      expect(find.text('Add talk time'), findsOneWidget);
      release(account);
    });

    testWidgets('on Windows, talk time follows whether this device can talk', (
      tester,
    ) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.windows;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      final account = await pumpSettings(
        tester,
        purchases: FakePurchaseStore(supported: false),
        answer: proWithTalk,
      );

      if (platformTalks) {
        expect(find.text('On your phone'), findsNWidgets(2));
        expect(
          find.byKey(const ValueKey('add-on-choose-talk')),
          findsOneWidget,
        );
        expect(find.text(AddOnsGroup.whereWithTalk), findsOneWidget);
        expect(find.text(AddOnsGroup.where), findsNothing);
      } else {
        expect(find.byKey(const ValueKey('add-on-talk')), findsNothing);
        expect(find.text(AddOnsGroup.whereWithTalk), findsNothing);
        expect(find.text(AddOnsGroup.where), findsOneWidget);
      }
      release(account);
    });

    testWidgets('on a computer, talk time is chosen there too', (tester) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      final account = await pumpSettings(
        tester,
        purchases: FakePurchaseStore(supported: false),
        answer: proWithTalk,
      );

      expect(find.text('On your phone'), findsNWidgets(2));
      expect(find.byKey(const ValueKey('add-on-choose-talk')), findsOneWidget);
      expect(find.text(AddOnsGroup.whereWithTalk), findsOneWidget);
      expect(find.text(AddOnsGroup.where), findsNothing);
      release(account);
    });

    testWidgets('on a computer without Pro, the note leads with Pro, then '
        'where each is bought', (tester) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      final account = await pumpSettings(
        tester,
        purchases: FakePurchaseStore(supported: false),
        answer: () => entitlementsFor(talkTime: talkTimeFor(canBuy: false)),
      );
      expect(
        find.text(
          'Add-ons need Pro Lifetime. Storage and speech-to-text minutes are '
          'bought in Kapy Notes on an iPhone, iPad or Android phone; talk '
          'time here, in your browser. Each is paid once and added to this '
          'account everywhere.',
        ),
        findsOneWidget,
      );
      release(account);
    });

    testWidgets('on a computer without Pro and no talk time, the note is as '
        'it was', (tester) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      final account = await pumpSettings(
        tester,
        purchases: FakePurchaseStore(supported: false),
      );
      expect(
        find.text('Add-ons need Pro Lifetime. ${AddOnsGroup.where}'),
        findsOneWidget,
      );
      expect(find.textContaining('talk time here'), findsNothing);
      release(account);
    });

    testWidgets('on a phone, talk time changes nothing in the note', (
      tester,
    ) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      final account = await pumpSettings(
        tester,
        purchases: FakePurchaseStore()..offerList = talkOffers(),
        answer: proWithTalk,
      );
      await tester.ensureVisible(find.byKey(const ValueKey('add-ons')));
      await tester.pumpAndSettle();
      expect(
        find.text('Each is paid once, with no subscription.'),
        findsOneWidget,
      );
      release(account);
    });

    testWidgets('not on sale, there is no talk time row', (tester) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      final account = await pumpSettings(
        tester,
        purchases: FakePurchaseStore(),
        answer: () => entitlementsFor(pro: true),
      );
      expect(find.byKey(const ValueKey('add-on-talk')), findsNothing);
      release(account);
    });

    testWidgets('on Free, talk time waits on Pro like the packs', (
      tester,
    ) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      final account = await pumpSettings(
        tester,
        purchases: FakePurchaseStore(),
        answer: () => entitlementsFor(talkTime: talkTimeFor(canBuy: false)),
      );
      expect(find.text('With Pro'), findsNWidgets(3));
      expect(find.byKey(const ValueKey('add-on-locked-talk')), findsOneWidget);
      expect(find.byKey(const ValueKey('add-on-choose-talk')), findsNothing);
      release(account);
    });

    testWidgets('on Free, the add-ons wait on Pro Lifetime', (tester) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      final account = await pumpSettings(
        tester,
        purchases: FakePurchaseStore(),
      );

      expect(find.text('With Pro'), findsNWidgets(2));
      expect(
        find.text('Add-ons need Pro Lifetime. Each is paid once.'),
        findsOneWidget,
      );
      expect(buy(Sku.storage5gb), findsNothing);
      // Pro Lifetime itself is offered first, at the store’s price.
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('plan-pro-price'))).data,
        r'$24.00',
      );
      release(account);
    });

    testWidgets('what was bought is said in the row, and the button buys '
        'more', (tester) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      final account = await pumpSettings(
        tester,
        purchases: FakePurchaseStore(),
        answer: () => entitlementsFor(
          pro: true,
          storageBytes: proStorageBytes + storagePackBytes,
          speechCreditSeconds: 640 * 60,
        ),
      );

      expect(find.text('You’ve added 5 GB · 6 GB in all'), findsOneWidget);
      expect(find.text('640 of your extra minutes left'), findsOneWidget);
      expect(
        find.descendant(
          of: buy(Sku.storage5gb),
          matching: find.text('Add 5 GB'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: buy(Sku.voice1000),
          matching: find.text('Buy more'),
        ),
        findsOneWidget,
      );
      release(account);
    });

    testWidgets('while one is bought, its row waits and the other rests', (
      tester,
    ) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      final purchases = FakePurchaseStore();
      final waiting = Completer<void>();
      final account = await pumpSettings(
        tester,
        purchases: purchases,
        answer: () => entitlementsFor(pro: true),
      );
      purchases.onBuy = () => tester.runAsync(() => waiting.future);
      await tester.ensureVisible(find.byKey(const ValueKey('add-ons')));
      await tester.pumpAndSettle();

      await tester.tap(buy(Sku.storage5gb));
      await tester.pump();
      expect(
        find.byKey(const ValueKey('add-on-busy-storage_5gb')),
        findsOneWidget,
      );
      expect(find.text('Waiting…'), findsOneWidget);
      expect(
        tester
            .widget<TextButton>(
              find.descendant(
                of: buy(Sku.voice1000),
                matching: find.byType(TextButton),
              ),
            )
            .onPressed,
        isNull,
      );
      waiting.complete();
      await tester.pumpAndSettle();
      release(account);
    });

    testWidgets('prices that don’t load leave the rows, and Try again asks '
        'the store once more', (tester) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      final purchases = FakePurchaseStore()..offerList = const [];
      final account = await pumpSettings(
        tester,
        purchases: purchases,
        answer: () => entitlementsFor(pro: true),
      );
      await tester.ensureVisible(find.byKey(const ValueKey('add-ons')));
      await tester.pumpAndSettle();

      expect(find.text('5 GB more storage'), findsOneWidget);
      expect(buy(Sku.storage5gb), findsNothing);
      final asked = purchases.log.where((l) => l.startsWith('offers')).length;
      await tester.tap(find.byKey(const ValueKey('add-ons-retry')));
      await tester.pumpAndSettle();
      expect(
        purchases.log.where((l) => l.startsWith('offers')).length,
        asked + 1,
      );
      release(account);
    });
  });
}
