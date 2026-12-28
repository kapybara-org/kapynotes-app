import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/billing/billing.dart';
import 'package:kapy_notes/billing/entitlements.dart';
import 'package:kapy_notes/billing/plan_terms.dart';
import 'package:kapy_notes/billing/purchase_store.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/tags.dart';
import 'package:kapy_notes/data/task_library.dart';
import 'package:kapy_notes/sync/account.dart';
import 'package:kapy_notes/sync/doc_store.dart';
import 'package:kapy_notes/sync/key_bundle.dart';
import 'package:kapy_notes/sync/key_store.dart';
import 'package:kapy_notes/sync/link_flow.dart';
import 'package:kapy_notes/sync/sync_state.dart';
import 'package:kapy_notes/ui/account/device_places.dart';
import 'package:kapy_notes/ui/account/sync_pane.dart';
import 'package:kapy_notes/ui/link/link_approve.dart';
import 'package:material_ui/material_ui.dart';

import '../link/fake_link_flows.dart';
import '../sync/fake_server.dart';
import '../test_fonts.dart';
import 'billing_fakes.dart';

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'device-places-screens-test.json');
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
  _TermsApi({required this.limited});
  final bool limited;
  @override
  Future<PlanTermsAnswer> fetch() async => PlanTermsAnswer(
    enforced: true,
    trialDays: 14,
    freeNoteLimit: 20,
    devicePlaces: limited ? 3 : null,
    deviceWebPrice: limited
        ? const WebPrice(amount: 1000, currency: 'USD')
        : null,
    proWebPrice: const WebPrice(amount: 2400, currency: 'USD'),
  );
}

/// The server's answer with the limit on.
Entitlements _places({
  String plan = 'pro',
  int? places = 3,
  int extra = 0,
  int used = 3,
  bool waiting = false,
  bool trial = false,
}) => Entitlements.fromJson({
  'plan': plan,
  'storageBytes': proStorageBytes,
  'storageUsedBytes': 0,
  'speechSecondsPerMonth': 7200,
  'speechCreditSeconds': 0,
  'sync': true,
  'sharing': true,
  if (trial)
    'trialEndsAt': DateTime.now()
        .add(const Duration(days: 9))
        .toUtc()
        .toIso8601String(),
  'devices': {
    'places': places,
    'extraPlaces': extra,
    'used': used,
    'waiting': waiting,
    'canAdd': plan == 'pro' && !trial && places != null,
  },
});

void main() {
  setUpAll(loadTestFonts);

  late FakeServer server;
  late Account account;
  late FakeBillingApi api;
  late FakePurchaseStore purchases;
  late List<Uri> opened;
  var serial = 0;

  final now = DateTime.now();
  SyncDevice me({bool? place}) => SyncDevice(
    id: 'k-me',
    name: 'This one',
    platform: 'ios',
    lastSeenAt: now,
    current: true,
    hasPlace: place,
  );
  List<SyncDevice> others() => [
    for (final (i, name) in ['MacBook Pro', 'iPhone 15', 'Windows PC'].indexed)
      SyncDevice(
        id: 'k-$i',
        name: name,
        platform: ['macos', 'ios', 'windows'][i],
        lastSeenAt: now.subtract(Duration(hours: 2 + i)),
        hasPlace: true,
      ),
  ];

  Future<void> build(
    WidgetTester tester,
    Entitlements Function() plan, {
    required TargetPlatform platform,
    List<SyncDevice>? devices,
    bool limited = true,
    bool macAppStore = false,
  }) async {
    AppPlatform.debugTargetPlatformOverride = platform;
    AppPlatform.debugIsMacAppStoreOverride = macAppStore;
    addTearDown(() {
      AppPlatform.debugTargetPlatformOverride = null;
      AppPlatform.debugIsMacAppStoreOverride = null;
    });
    final touch =
        platform == TargetPlatform.iOS || platform == TargetPlatform.android;
    final sells = touch || macAppStore;
    server = FakeServer();
    final id = 'user-${serial++}';
    final store = _MemoryStore();
    final notes = NotesStore(store);
    final syncState = SyncState(store);
    account = Account(
      auth: FakeAuth(id: id),
      syncApi: (_) => FakeApi(server, device: 'device-1', userId: id),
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
    api = FakeBillingApi()..answer = plan;
    purchases = FakePurchaseStore(supported: sells)
      ..offerList = const [
        StoreOffer(sku: Sku.proLifetime, price: r'$24.00'),
        StoreOffer(sku: Sku.device1, price: r'$10.00'),
      ];
    opened = [];
    final terms = PlanTerms(
      store: store,
      api: _TermsApi(limited: limited),
    );
    account.planTerms = terms;
    account.billing = Billing(
      session: account,
      userId: () => account.user?.id,
      token: () => account.token,
      api: (_) => api,
      store: purchases,
      terms: terms,
      launchWebCheckout: (url) async {
        opened.add(url);
        return true;
      },
      confirmEvery: const Duration(milliseconds: 5),
      confirmFor: const Duration(milliseconds: 100),
    );
    addTearDown(account.dispose);
    await tester.runAsync(() async {
      await notes.load();
      await account.restore();
      await terms.refreshIfStale();
      await account.signIn(email: 'a@b.co', password: 'x');
      await account.createPassphrase('a good passphrase');
      await account.billing!.refresh();
      if (sells) await account.billing!.loadOffers();
      server.deviceLists[account.user!.id] =
          devices ?? [me(place: false), ...others()];
    });
  }

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 4; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await tester.pump(const Duration(milliseconds: 300));
    }
  }

  Future<void> pump(WidgetTester tester, Widget child, {Size? size}) async {
    final touch = !AppPlatform.hasPointer;
    tester.view.physicalSize =
        size ?? (touch ? const Size(390, 1300) : const Size(760, 1000));
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.dark(),
        home: Scaffold(body: child),
      ),
    );
    await settle(tester);
  }

  String text(WidgetTester tester, String key) =>
      tester.widget<Text>(find.byKey(ValueKey(key))).data!;

  group('the fourth device', () {
    testWidgets('a phone offers its three, Sign out on each, and adding it '
        'at the store’s price', (tester) async {
      await build(
        tester,
        () => _places(waiting: true),
        platform: TargetPlatform.iOS,
      );
      await pump(
        tester,
        DeviceChoice(
          account: account,
          billing: account.billing!,
          dismissLabel: 'Not now',
          onDismiss: () {},
        ),
        size: const Size(390, 844),
      );

      expect(text(tester, 'device-choice-title'), 'Pro covers 3 devices');
      expect(
        text(tester, 'device-choice-body'),
        'You’re signed in on 3 already. Sign one out to use this iPhone '
        'instead, or add it for \$10.00, once. Your notes come over as soon '
        'as it syncs.',
      );
      expect(find.text('3 of 3'), findsOneWidget);
      for (final name in ['MacBook Pro', 'iPhone 15', 'Windows PC']) {
        expect(find.text(name), findsOneWidget);
      }
      expect(find.text('This one'), findsNothing);
      expect(find.text('Add this iPhone · \$10.00'), findsOneWidget);
      expect(find.text('Paid once. It stays with your account.'), findsOne);
      expect(find.text('Not now'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets("the Mac App Store's copy adds it at the App Store's price, "
        'with no browser', (tester) async {
      await build(
        tester,
        () => _places(waiting: true),
        platform: TargetPlatform.macOS,
        macAppStore: true,
        devices: [
          SyncDevice(
            id: 'k-me',
            platform: 'macos',
            lastSeenAt: now,
            current: true,
            hasPlace: false,
          ),
          ...others(),
        ],
      );
      await pump(
        tester,
        DeviceChoice(
          account: account,
          billing: account.billing!,
          dismissLabel: 'Not now',
          onDismiss: () {},
        ),
      );

      expect(
        text(tester, 'device-choice-body'),
        contains('or add it for \$10.00, once.'),
      );
      expect(find.text('Add this Mac for \$10.00'), findsOneWidget);
      expect(find.text('Paid once. It stays with your account.'), findsOne);
      expect(find.textContaining('browser'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a computer gives the choice in Account & sync, with '
        'checkout in the browser, until Not now leaves the card', (
      tester,
    ) async {
      await build(
        tester,
        () => _places(waiting: true),
        platform: TargetPlatform.windows,
        devices: [
          SyncDevice(
            id: 'k-me',
            platform: 'windows',
            lastSeenAt: now,
            current: true,
            hasPlace: false,
          ),
          ...others(),
        ],
      );
      await pump(
        tester,
        SingleChildScrollView(child: SyncPane(account: account)),
      );

      expect(
        text(tester, 'device-choice-body'),
        contains('use this PC instead, or add it for US\$10, once.'),
      );
      expect(find.text('Add this PC for US\$10'), findsOneWidget);
      expect(
        find.text('Paid once in your browser. It stays with your account.'),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const ValueKey('device-choice-dismiss')));
      await settle(tester);
      expect(find.byKey(const ValueKey('device-choice')), findsNothing);
      expect(text(tester, 'waiting-card-title'), 'This PC isn’t syncing yet');
      expect(
        text(tester, 'waiting-card-body'),
        'Pro covers 3 devices and you’re using 3. Everything you write here '
        'stays on it and syncs once you sign one out or add this PC.',
      );
      expect(find.text('Not syncing yet'), findsWidgets);
      expect(find.text('This PC · Not syncing yet'), findsOneWidget);
      expect(
        find.text('Sign one out and this PC takes its place.'),
        findsOneWidget,
      );

      // Adding it opens checkout for one device, and waits for it in place.
      await tester.tap(find.byKey(const ValueKey('waiting-card-add')));
      await settle(tester);
      expect(api.checkoutSkus, [Sku.device1]);
      expect(opened, hasLength(1));
      expect(account.billing!.addingDeviceInBrowser, isTrue);
    });

    testWidgets('opened from the notes list, it leads with why', (
      tester,
    ) async {
      await build(
        tester,
        () => _places(waiting: true),
        platform: TargetPlatform.android,
        devices: [
          SyncDevice(
            id: 'k-me',
            platform: 'android',
            lastSeenAt: now,
            current: true,
            hasPlace: false,
          ),
          ...others(),
        ],
      );
      await pump(
        tester,
        DeviceChoice(
          account: account,
          billing: account.billing!,
          dismissLabel: 'Close',
          fromLine: true,
          onDismiss: () {},
        ),
        size: const Size(390, 844),
      );
      expect(
        text(tester, 'device-choice-title'),
        'This phone isn’t syncing yet',
      );
      expect(
        text(tester, 'device-choice-body'),
        'Pro covers 3 devices and you’re using 3. Sign one out and this '
        'phone takes its place, or add it for \$10.00, once.',
      );
      expect(find.text('Close'), findsOneWidget);
    });

    testWidgets('signing one out from the choice lets this device in, and '
        'the page closes itself', (tester) async {
      await build(
        tester,
        () => _places(waiting: true),
        platform: TargetPlatform.iOS,
      );
      await pump(
        tester,
        Builder(
          builder: (context) => Center(
            child: TextButton(
              onPressed: () => showDeviceChoice(
                context,
                account: account,
                afterSignIn: true,
              ),
              child: const Text('open'),
            ),
          ),
        ),
        size: const Size(390, 844),
      );
      await tester.tap(find.text('open'));
      await settle(tester);
      expect(find.byKey(const ValueKey('device-choice')), findsOneWidget);

      api.answer = () => _places();
      await tester.tap(find.byKey(const ValueKey('device-choice-sign-out-0')));
      await settle(tester);
      await settle(tester);
      expect(
        server.deviceLists[account.user!.id]!.map((d) => d.id),
        isNot(contains('k-0')),
      );
      expect(account.billing!.deviceWaiting, isFalse);
      expect(find.byKey(const ValueKey('device-choice')), findsNothing);
    });
  });

  group('a trial', () {
    testWidgets('is offered Pro Lifetime, not a device, and once Pro is '
        'bought the same choice offers the device (N1)', (tester) async {
      await build(
        tester,
        () => _places(plan: 'free', trial: true, waiting: true),
        platform: TargetPlatform.iOS,
      );
      await pump(
        tester,
        DeviceChoice(
          account: account,
          billing: account.billing!,
          dismissLabel: 'Not now',
          onDismiss: () {},
        ),
        size: const Size(390, 844),
      );
      expect(
        text(tester, 'device-choice-title'),
        'Your trial covers 3 devices',
      );
      expect(
        text(tester, 'device-choice-body'),
        'You’re signed in on 3 already. Sign one out to use this iPhone '
        'instead. Your notes come over as soon as it syncs.',
      );
      expect(find.text('Get Pro Lifetime · \$24.00'), findsOneWidget);
      expect(
        find.text('With Pro Lifetime you can add more devices, \$10.00 each.'),
        findsOneWidget,
      );
      expect(find.textContaining('Add this'), findsNothing);

      purchases.onBuy = () => api.answer = () => _places(waiting: true);
      await tester.tap(find.byKey(const ValueKey('device-choice-main')));
      await settle(tester);
      await settle(tester);
      expect(
        purchases.log,
        contains('buy pro_lifetime as ${account.user!.id}'),
      );
      expect(text(tester, 'device-choice-title'), 'Pro covers 3 devices');
      expect(find.text('Add this iPhone · \$10.00'), findsOneWidget);
    });

    testWidgets('Account & sync counts its devices and sells none', (
      tester,
    ) async {
      await build(
        tester,
        () => _places(plan: 'free', trial: true, used: 2),
        platform: TargetPlatform.iOS,
        devices: [me(place: true), others().first],
      );
      await pump(
        tester,
        SingleChildScrollView(child: SyncPane(account: account)),
      );
      expect(find.text('2 of 3'), findsOneWidget);
      expect(find.byKey(const ValueKey('devices-add')), findsNothing);
      expect(
        find.text(
          'Your trial covers 3 devices. With Pro Lifetime you can add more.',
        ),
        findsOneWidget,
      );
    });
  });

  group('Devices in Account & sync', () {
    testWidgets('a phone sells a 4th device at the store’s price', (
      tester,
    ) async {
      await build(
        tester,
        () => _places(),
        platform: TargetPlatform.iOS,
        devices: [me(place: true), ...others().take(2)],
      );
      await pump(
        tester,
        SingleChildScrollView(child: SyncPane(account: account)),
      );
      expect(find.text('3 of 3'), findsOneWidget);
      expect(find.text('Add a device'), findsOneWidget);
      expect(find.text('For a 4th device, paid once'), findsOneWidget);
      expect(find.text('\$10.00'), findsOneWidget);
      expect(
        find.text(
          'Pro covers 3 devices. Sign one out to make room for '
          'another.',
        ),
        findsOneWidget,
      );

      purchases.onBuy = () =>
          api.answer = () => _places(places: 4, extra: 1, used: 3);
      await tester.tap(find.byKey(const ValueKey('devices-add-buy')));
      await settle(tester);
      expect(purchases.log, contains('buy device_1 as ${account.user!.id}'));
      expect(find.text('One more device added.'), findsOneWidget);
      expect(find.text('3 of 4'), findsOneWidget);
      expect(find.text('For a 5th device, paid once'), findsOneWidget);
      expect(find.text('Pro covers 3 devices, and you added 1.'), findsOne);
    });

    testWidgets('a cancelled purchase changes nothing and says nothing', (
      tester,
    ) async {
      await build(
        tester,
        () => _places(),
        platform: TargetPlatform.android,
        devices: [me(place: true), ...others().take(2)],
      );
      await pump(
        tester,
        SingleChildScrollView(child: SyncPane(account: account)),
      );
      purchases.next = const PurchaseCancelled();
      await tester.tap(find.byKey(const ValueKey('devices-add-buy')));
      await settle(tester);
      expect(find.text('3 of 3'), findsOneWidget);
      expect(find.byType(SnackBar), findsNothing);
      expect(find.textContaining('added'), findsNothing);
    });

    testWidgets('a store that doesn’t sell it yet offers nothing to buy', (
      tester,
    ) async {
      await build(
        tester,
        () => _places(),
        platform: TargetPlatform.iOS,
        devices: [me(place: true), ...others().take(2)],
      );
      purchases.offerList = const [
        StoreOffer(sku: Sku.proLifetime, price: r'$24.00'),
      ];
      await tester.runAsync(() => account.billing!.loadOffers());
      await pump(
        tester,
        SingleChildScrollView(child: SyncPane(account: account)),
      );
      expect(find.text('3 of 3'), findsOneWidget);
      expect(find.byKey(const ValueKey('devices-add')), findsNothing);
    });

    testWidgets('an account with no limit has no count and no Add a device', (
      tester,
    ) async {
      await build(
        tester,
        () => _places(places: null, used: 5),
        platform: TargetPlatform.macOS,
        devices: [me(place: true), ...others()],
      );
      await pump(
        tester,
        SingleChildScrollView(child: SyncPane(account: account)),
      );
      expect(find.byKey(const ValueKey('devices-count')), findsNothing);
      expect(find.byKey(const ValueKey('devices-add')), findsNothing);
      expect(find.text('Your Pro has no device limit.'), findsOneWidget);
    });

    for (final platform in [TargetPlatform.iOS, TargetPlatform.macOS]) {
      testWidgets('${platform.name}: with the limit off it is as it was', (
        tester,
      ) async {
        await build(
          tester,
          () => entitlementsFor(pro: true),
          platform: platform,
          devices: [me(place: null), ...others()],
          limited: false,
        );
        await pump(
          tester,
          SingleChildScrollView(child: SyncPane(account: account)),
        );
        expect(account.billing!.devicePlaces, isNull);
        expect(account.billing!.devicesPromised, isNull);
        expect(find.byKey(const ValueKey('devices-count')), findsNothing);
        expect(find.byKey(const ValueKey('devices-add')), findsNothing);
        expect(find.byKey(const ValueKey('waiting-card')), findsNothing);
        expect(find.byKey(const ValueKey('device-choice')), findsNothing);
        expect(find.textContaining('device limit'), findsNothing);
        expect(find.textContaining('Pro covers'), findsNothing);
        expect(find.textContaining('Not syncing yet'), findsNothing);
      });
    }
  });

  group('the browser', () {
    testWidgets('a computer waits for checkout, Cancel stops waiting, and a '
        'payment that arrives lets the device sync', (tester) async {
      await build(
        tester,
        () => _places(waiting: true),
        platform: TargetPlatform.macOS,
      );
      await pump(
        tester,
        SingleChildScrollView(child: SyncPane(account: account)),
      );
      await tester.tap(find.byKey(const ValueKey('device-choice-main')));
      await settle(tester);
      expect(opened, hasLength(1));
      expect(find.text('Finish in your browser'), findsOneWidget);
      expect(
        find.text(
          'Checkout opened in your browser. This Mac starts syncing as soon '
          'as the payment goes through.',
        ),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const ValueKey('device-browser-cancel')));
      await settle(tester);
      expect(find.text('Finish in your browser'), findsNothing);
      expect(find.byKey(const ValueKey('device-choice')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('device-choice-main')));
      await settle(tester);
      api.answer = () => _places(places: 4, extra: 1, used: 4);
      await tester.runAsync(() => account.billing!.refresh());
      await settle(tester);
      expect(account.billing!.deviceWaiting, isFalse);
      expect(account.billing!.addingDeviceInBrowser, isFalse);
      expect(find.text('Finish in your browser'), findsNothing);
      expect(find.text('4 of 4'), findsOneWidget);
    });
  });

  group('linking', () {
    Future<void> prompt(WidgetTester tester, DevicePlaces? places) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final link = FakeApprovingLink()
        ..value = const LinkView(
          phase: LinkPhase.asking,
          peer: samsMac,
          via: LinkVia.scanned,
        );
      await tester.pumpWidget(
        MaterialApp(
          theme: KapyTheme.light(),
          home: Builder(
            builder: (context) => Center(
              child: TextButton(
                onPressed: () => showLinkPrompt(
                  context,
                  link: link,
                  authenticator: FakeUnlock(),
                  places: places,
                ),
                child: const Text('ask'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('ask'));
      await tester.pumpAndSettle();
    }

    const waitsLine =
        'You’re using 3 of 3 devices. After linking, it waits to sync until '
        'you sign one out or add it.';

    testWidgets('a full account says the new device will wait, before Link', (
      tester,
    ) async {
      await prompt(
        tester,
        const DevicePlaces(places: 3, used: 3, waiting: false, canAdd: true),
      );
      expect(find.text(waitsLine), findsOneWidget);
      expect(find.byKey(const ValueKey('link-approve')), findsOneWidget);
      expect(
        tester.getTopLeft(find.text(waitsLine)).dy,
        lessThan(
          tester.getTopLeft(find.byKey(const ValueKey('link-approve'))).dy,
        ),
      );
    });

    for (final (name, places) in [
      (
        'with room',
        const DevicePlaces(places: 3, used: 2, waiting: false, canAdd: true),
      ),
      (
        'with no limit',
        const DevicePlaces(
          places: null,
          used: 6,
          waiting: false,
          canAdd: false,
        ),
      ),
      ('with the limit off', null),
    ]) {
      testWidgets('$name it asks as today', (tester) async {
        await prompt(tester, places);
        expect(find.textContaining('devices'), findsNothing);
        expect(find.byKey(const ValueKey('link-approve')), findsOneWidget);
      });
    }
  });
}
