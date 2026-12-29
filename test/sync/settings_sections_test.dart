import 'dart:io';

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:kapy_notes/billing/billing.dart';
import 'package:kapy_notes/billing/billing_api.dart';
import 'package:kapy_notes/billing/entitlements.dart';
import 'package:kapy_notes/billing/purchase_store.dart';
import 'package:kapy_notes/core/appearance.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/tags.dart';
import 'package:kapy_notes/data/task_library.dart';
import 'package:kapy_notes/data/rates.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/data/voice_prefs.dart';
import 'package:kapy_notes/speech/cloud_access.dart';
import 'package:kapy_notes/speech/transcriber.dart';
import 'package:kapy_notes/mcp/mcp_service.dart';
import 'package:kapy_notes/sync/account.dart';
import 'package:kapy_notes/sync/doc_store.dart';
import 'package:kapy_notes/sync/key_store.dart';
import 'package:kapy_notes/sync/link_flow.dart';
import 'package:kapy_notes/sync/spaces.dart';
import 'package:kapy_notes/sync/sync_state.dart';
import 'package:kapy_notes/ui/settings/settings_sections.dart'
    show settingsGroups;
import 'package:kapy_notes/ui/mcp_pane.dart' show McpScope;
import 'package:kapy_notes/ui/settings_dialog.dart';
import 'package:kapy_notes/ui/settings_rows.dart';
import 'package:kapy_notes/ui/settings_search.dart';

import '../mcp/mcp_test_helpers.dart';
import '../support/store_updates.dart';
import '../test_fonts.dart';
import '../billing/billing_fakes.dart'
    show afterTrial, entitlementsFor, trialFor;
import 'fake_server.dart';

class _Store extends LocalStore {
  _Store() : super(fileName: 'settings-sections-test.json');
  @override
  Future<void> load() async {}
  @override
  Future<void> flush() async {}
  @override
  void put(String key, Object? value) => data[key] = value;
  @override
  void putNow(String key, Object? value) => data[key] = value;
}

class _BillingApi implements BillingApi {
  const _BillingApi(this.answer);

  final Entitlements answer;

  @override
  Future<Entitlements> entitlements() async => answer;

  @override
  Future<AdoptedPurchases> adopt() async => AdoptedPurchases(
    claimed: const [],
    heldByAnother: false,
    entitlements: answer,
  );

  @override
  Future<Uri> webCheckout({Sku sku = Sku.proLifetime}) async =>
      Uri.parse('https://kapynotes.com/buy');
}

/// A device that can transcribe whatever it is asked to.
class _ReadyDevice implements Transcriber {
  @override
  Future<TranscriberReadiness> readiness() async => TranscriberReadiness.ready;

  @override
  Future<TranscriptDraft> transcribe({
    required File audio,
    required String requestId,
    String? language,
  }) async => throw UnimplementedError();
}

/// Settings, opened with an account that has been signed in and unlocked —
/// the only state where both halves of an account have anything to show —
/// and invited into a space by each of [invitedBy].
Future<Account> pumpSettings(
  WidgetTester tester, {
  required Size size,
  required bool asSheet,
  SettingsSection? section,
  String? page,
  String? reveal,
  Entitlements? entitlements,
  bool withCloudAccess = false,
  List<String> invitedBy = const [],
  bool increaseContrast = false,
  LinkFlows? links,
  bool signIn = true,
  Brightness brightness = Brightness.dark,
  McpService? mcp,
  bool personalNeedsPro = false,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final server = FakeServer();
  for (final name in invitedBy) {
    final owner = server.user('user-$name')..name = name;
    server.spaces['space-$name'] =
        FakeSpace(
            id: 'space-$name',
            kind: SpaceKind.team,
            name: '$name’s notes',
            ownerId: owner.id,
          )
          ..members[owner.id] = SpaceRole.owner
          ..invites['invite-$name'] = (
            email: server.user('user-1').email,
            role: SpaceRole.member,
          );
  }
  final store = _Store();
  final notes = NotesStore(store);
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
  if (entitlements != null) {
    account.billing = Billing(
      session: account,
      userId: () => account.user?.id,
      token: () => account.token,
      api: (_) => _BillingApi(entitlements),
      store: const UnsupportedPurchaseStore(),
      cache: store,
    );
  }
  addTearDown(account.dispose);
  account.links = links;
  await tester.runAsync(() async {
    await notes.load();
    await account.restore();
    if (!signIn) return;
    await account.signIn(email: 'a@b.co', password: 'x');
    await account.createPassphrase('a good passphrase');
    if (invitedBy.isNotEmpty) await account.sharing!.refresh();
    if (personalNeedsPro) {
      server.needsPro.add(server.personal('user-1').id);
      notes.create(body: 'Written while sync is paused');
      await account.sync!.syncNow();
      await settle(server);
      expect(account.sync!.personalNeedsPro, isTrue);
    }
  });
  final cloudAccess = withCloudAccess
      ? CloudAccess(
          prefs: VoicePrefs(store)..load(),
          device: _ReadyDevice(),
          billing: account.billing,
        )
      : null;
  if (cloudAccess != null) addTearDown(cloudAccess.dispose);

  Widget scoped(Widget app) =>
      mcp == null ? app : McpScope(service: mcp, child: app);
  await tester.pumpWidget(
    scoped(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: brightness == Brightness.dark
            ? KapyTheme.dark(increaseContrast: increaseContrast)
            : KapyTheme.light(increaseContrast: increaseContrast),
        home: Scaffold(
          body: SettingsDialog(
            layoutPrefs: LayoutPrefs(store)..load(),
            shortcuts: ShortcutPrefs(store)..load(),
            rates: RatesRepository(store),
            notes: notes,
            account: account,
            storeUpdates: AppPlatform.isMobile ? fakeStoreUpdates(store) : null,
            cloudAccess: cloudAccess,
            asSheet: asSheet,
            section: section,
            page: page,
            reveal: reveal,
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return account;
}

/// What the server sends a Free account: 100 MB, fifteen cloud minutes for a
/// language the device cannot transcribe, no cloud summaries, no sync.
const _freePlan = Entitlements(
  plan: 'free',
  storageBytes: 100 * 1024 * 1024,
  storageUsedBytes: 0,
  speechSecondsPerMonth: 15 * 60,
  speechCreditSeconds: 0,
  sync: false,
  sharing: false,
  noteLimit: 20,
);

/// Pro, as the server sends it.
const _proPlan = Entitlements(
  plan: 'pro',
  storageBytes: 10 * 1024 * 1024 * 1024,
  storageUsedBytes: 0,
  speechSecondsPerMonth: 120 * 60,
  speechCreditSeconds: 0,
  sync: true,
  sharing: true,
);

/// Pro's trial: a Free plan with everything Pro has until [Entitlements.trialEndsAt].
Entitlements _trialPlan() => Entitlements(
  plan: 'free',
  storageBytes: 10 * 1024 * 1024 * 1024,
  storageUsedBytes: 0,
  speechSecondsPerMonth: 120 * 60,
  speechCreditSeconds: 0,
  sync: true,
  sharing: true,
  trialEndsAt: DateTime.now().add(const Duration(days: 9)),
);

void main() {
  group('the account line says the plan and whether sync is paused', () {
    /// A trial's end is a timer in Billing; it goes before the test ends.
    Future<void> releaseBilling(WidgetTester tester, Account account) async {
      await tester.pumpWidget(const SizedBox());
      final billing = account.billing!;
      account.billing = null;
      billing.dispose();
    }

    final now = DateTime.now();
    final cases = <(String, Entitlements, bool, String)>[
      ('Pro', entitlementsFor(pro: true), false, 'Pro · Synced'),
      (
        'a running trial',
        trialFor(const Duration(days: 10), from: now),
        false,
        'Pro trial · Synced',
      ),
      (
        'an ended trial',
        afterTrial(endedAt: now.subtract(const Duration(days: 1))),
        true,
        'Free · Sync paused',
      ),
      ('Free', _freePlan, true, 'Free · Sync paused'),
      ('Free with nothing held back', _freePlan, false, 'Free · Synced'),
    ];
    for (final (name, plan, paused, words) in cases) {
      testWidgets('$name, on a desktop', (tester) async {
        final account = await pumpSettings(
          tester,
          size: const Size(880, 640),
          asSheet: false,
          entitlements: plan,
          personalNeedsPro: paused,
        );
        final head = find.byKey(const ValueKey('settings-section-account'));
        expect(
          find.descendant(
            of: head,
            matching: find.text(words, findRichText: true),
          ),
          findsOneWidget,
        );
        await releaseBilling(tester, account);
      });

      testWidgets('$name, on a phone', (tester) async {
        AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
        addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
        final account = await pumpSettings(
          tester,
          size: const Size(390, 844),
          asSheet: true,
          entitlements: plan,
          personalNeedsPro: paused,
        );
        final card = find.byKey(const ValueKey('settings-section-account'));
        expect(
          find.descendant(
            of: card,
            matching: find.text('Account & sync · $words', findRichText: true),
          ),
          findsOneWidget,
        );
        await releaseBilling(tester, account);
      });
    }
  });

  testWidgets('a free plan shows only the allowance it can use', (
    tester,
  ) async {
    await pumpSettings(
      tester,
      size: const Size(880, 640),
      asSheet: false,
      section: SettingsSection.account,
      entitlements: _freePlan,
      withCloudAccess: true,
    );

    // Free is offered Pro Lifetime first: what it is, what it adds, and
    // the way to it.
    final plan = find.byKey(const ValueKey('plan-current'));
    expect(
      find.descendant(of: plan, matching: find.text('Pro Lifetime')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: plan,
        matching: find.text('Pay once. Keep it for good.'),
      ),
      findsOneWidget,
    );
    for (final benefit in const [
      'Unlimited notes, sync and sharing',
      '1 GB of storage',
      '2 hours of online speech to text a month',
    ]) {
      expect(
        find.descendant(of: plan, matching: find.text(benefit)),
        findsOneWidget,
      );
    }
    expect(
      find.descendant(of: plan, matching: find.text('Get Pro Lifetime')),
      findsOneWidget,
    );
    expect(find.text('Free plan'), findsOneWidget);
    expect(
      find.textContaining(
        RegExp(
          r'^Paid once on kapynotes\.com, no subscription\. '
          r'Voice notes and summaries run on this \w+, '
          r'and sync and sharing come with Pro\. Online speech to text covers '
          r'a language this \w+ can’t do, for 15 min a month\.$',
        ),
      ),
      findsOneWidget,
    );
    // Free runs voice on the device, so its cloud minutes and summaries are
    // nothing it can spend, and are not shown.
    expect(
      find.byKey(const ValueKey('plan-transcription-usage')),
      findsNothing,
    );
    expect(find.byKey(const ValueKey('plan-summary-usage')), findsNothing);
    expect(find.text('0 of 100 MB'), findsOneWidget);
  });

  testWidgets('the free line says only what the plan restricts', (
    tester,
  ) async {
    await pumpSettings(
      tester,
      size: const Size(880, 640),
      asSheet: false,
      section: SettingsSection.account,
      entitlements: const Entitlements(
        plan: 'free',
        storageBytes: 100 * 1024 * 1024,
        storageUsedBytes: 0,
        speechSecondsPerMonth: 0,
        speechCreditSeconds: 0,
        sync: true,
        sharing: true,
      ),
    );

    expect(
      find.textContaining(
        RegExp(
          r'^Paid once on kapynotes\.com, no subscription\. '
          r'Voice notes and summaries run on this \w+\.$',
        ),
      ),
      findsOneWidget,
    );
  });

  testWidgets('sharing is its own category, after Account & sync', (
    tester,
  ) async {
    await pumpSettings(
      tester,
      size: const Size(1000, 800),
      asSheet: false,
      section: SettingsSection.account,
    );

    final account = find.byKey(const ValueKey('settings-section-account'));
    final sharing = find.byKey(const ValueKey('settings-section-sharing'));
    final about = find.byKey(const ValueKey('settings-section-about'));
    expect(account, findsOneWidget);
    expect(sharing, findsOneWidget);
    expect(
      tester.getTopLeft(sharing).dy,
      greaterThan(tester.getTopLeft(account).dy),
    );
    if (about.evaluate().isNotEmpty) {
      expect(
        tester.getTopLeft(about).dy,
        greaterThan(tester.getTopLeft(sharing).dy),
      );
    }

    // Account & sync keeps the account, and nothing of sharing.
    expect(find.text('Sync now'), findsOneWidget);
    expect(find.byKey(const ValueKey('join-row')), findsNothing);
    expect(find.byKey(const ValueKey('sharing-people')), findsNothing);

    await tester.tap(sharing);
    await tester.pumpAndSettle();
    expect(find.text('Sharing'), findsWidgets);
    expect(find.byKey(const ValueKey('sharing-people')), findsOneWidget);
    expect(find.byKey(const ValueKey('join-row')), findsOneWidget);
    expect(find.byKey(const ValueKey('blocked-people')), findsOneWidget);
  });

  testWidgets('the sidebar lists its sections under four group names, with '
      'grey icons on nothing and a fill only on the page on show', (
    tester,
  ) async {
    await pumpSettings(
      tester,
      size: const Size(1000, 800),
      asSheet: false,
      section: SettingsSection.general,
    );
    final palette = tester.element(find.byType(SettingsDialog)).palette;
    Finder row(SettingsSection section) =>
        find.byKey(ValueKey('settings-section-${section.name}'));
    Color fill(SettingsSection section) => tester
        .widget<Material>(
          find.descendant(of: row(section), matching: find.byType(Material)),
        )
        .color!;
    KapyIcon icon(SettingsSection section) => tester.widget<KapyIcon>(
      find.descendant(of: row(section), matching: find.byType(KapyIcon)),
    );

    // Each name sits over its own sections, below the group before it. A
    // group down to one section here has no name, which would only repeat
    // its row.
    var above = tester.getBottomLeft(row(SettingsSection.account)).dy;
    var named = 0;
    for (final group in settingsGroups) {
      final shown = [
        for (final section in group.sections)
          if (row(section).evaluate().isNotEmpty) section,
      ];
      final label = find.text(group.label);
      if (shown.length < 2) {
        expect(label, findsNothing, reason: group.label);
        continue;
      }
      named++;
      expect(label, findsOneWidget, reason: group.label);
      expect(tester.getTopLeft(label).dy, greaterThan(above));
      expect(
        tester.getBottomLeft(label).dy,
        lessThanOrEqualTo(tester.getTopLeft(row(shown.first)).dy),
      );
      above = tester.getBottomLeft(row(shown.last)).dy;
    }
    expect(named, greaterThanOrEqualTo(2));

    expect(fill(SettingsSection.general), palette.selectedBackground);
    expect(icon(SettingsSection.general).color, palette.textPrimary);
    for (final section in [
      for (final group in settingsGroups) ...group.sections,
    ].where((section) => row(section).evaluate().isNotEmpty).skip(1)) {
      expect(fill(section), Colors.transparent, reason: section.name);
      expect(icon(section).color, palette.textSecondary, reason: section.name);
    }
    expect(tester.getSize(row(SettingsSection.notes)).height, 28);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('settings-section-notes')),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is Container &&
              widget.decoration is BoxDecoration &&
              (widget.decoration! as BoxDecoration).gradient != null,
        ),
      ),
      findsNothing,
    );

    await tester.tap(row(SettingsSection.notes));
    await tester.pumpAndSettle();
    expect(fill(SettingsSection.notes), palette.selectedBackground);
    expect(icon(SettingsSection.notes).color, palette.textPrimary);
    expect(fill(SettingsSection.general), Colors.transparent);
    expect(icon(SettingsSection.general).color, palette.textSecondary);
  });

  testWidgets('the phone list heads its sections with the group names, and '
      'draws each icon at 20 in grey', (tester) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);

    await pumpSettings(tester, size: const Size(390, 844), asSheet: true);
    final palette = tester.element(find.byType(SettingsDialog)).palette;

    for (final label in const ['Everyday', 'People and updates']) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
    // A phone has no Shortcuts, so Privacy & data stands alone, unnamed.
    expect(
      find.byKey(const ValueKey('settings-section-privacy')),
      findsOneWidget,
    );
    expect(find.text('Keyboard and privacy'), findsNothing);
    expect(find.text('Privacy'), findsNothing);
    final notes = find.byKey(const ValueKey('settings-section-notes'));
    expect(
      tester.getTopLeft(find.text('Everyday')).dy,
      lessThan(tester.getTopLeft(notes).dy),
    );
    final icon = tester.widget<KapyIcon>(
      find.descendant(of: notes, matching: find.byType(KapyIcon)).first,
    );
    expect(icon.icon, KapyIcons.noteOutlined);
    expect(icon.size, 20);
    expect(icon.color, palette.textSecondary);
  });

  for (final asSheet in [false, true]) {
    testWidgets('opened on a row of Sign-in and security, as Home\'s search '
        'opens it, it opens on that page (${asSheet ? 'phone' : 'desktop'})', (
      tester,
    ) async {
      await pumpSettings(
        tester,
        size: asSheet ? const Size(400, 860) : const Size(1000, 800),
        asSheet: asSheet,
        section: SettingsSection.account,
        page: 'security',
        reveal: 'passphrase-row',
      );
      expect(find.byKey(const ValueKey('passphrase-row')), findsOneWidget);
    });
  }

  testWidgets('the passphrase says what it locks, with the folders an '
      'assistant reads at any time named only while one does', (tester) async {
    final f = McpFixture();
    final work = f.folders.create('Work')!.id;
    final web = FakeWebApi()
      ..grants_ = [webGrant('g1', level: 'read')]
      ..readsOffered = true;
    final scratch = Directory.systemTemp.createTempSync('mcp-reads');
    addTearDown(() => scratch.deleteSync(recursive: true));
    final mcp = McpService(
      store: f.store,
      secrets: MemorySecrets(),
      library: f.library,
      web: () => web,
      appVersion: () async => '1.35.40',
      scratch: () async => Directory('${scratch.path}/kapy-mcpb'),
    );
    addTearDown(mcp.dispose);
    await tester.runAsync(() async {
      await web.unlock();
      await mcp.load();
      await mcp.setWebEnabled(true);
      web.socket.receive({'t': 'ready'});
      await pumpEventQueue();
    });
    await pumpSettings(
      tester,
      size: const Size(1000, 800),
      asSheet: false,
      section: SettingsSection.account,
      page: 'security',
      reveal: 'passphrase-row',
      mcp: mcp,
    );
    const only = 'locks your notes so only you can read them';
    const except = ', except notebooks you let an assistant read at any time';
    const note = 'Your passphrase locks your notes so only you can read them';
    Future<void> expectSaid({required bool reading}) async {
      expect(mcp.readsAnytime, reading);
      expect(
        find.textContaining('$note${reading ? except : ''}. The recovery key'),
        findsOneWidget,
      );
      await tester.enterText(
        find.byKey(const ValueKey('settings-search')),
        'passphrase',
      );
      await tester.pumpAndSettle();
      final result = find.byKey(
        const ValueKey('settings-search-result-passphrase-row'),
      );
      expect(
        find.descendant(
          of: result,
          matching: find.textContaining(
            RegExp('· $only${reading ? except : ''}\$'),
          ),
        ),
        findsOneWidget,
      );
      await tester.enterText(find.byKey(const ValueKey('settings-search')), '');
      await tester.pumpAndSettle();
      if (!reading) {
        expect(find.textContaining('except notebooks'), findsNothing);
      }
    }

    await expectSaid(reading: false);

    await tester.runAsync(() async {
      await mcp.allowReadAnytime('g1', {work});
      await mcp.keepCopies();
    });
    await tester.pumpAndSettle();
    await expectSaid(reading: true);

    await tester.runAsync(() => mcp.stopReadAnytime('g1'));
    await tester.pumpAndSettle();
    await expectSaid(reading: false);
  });

  testWidgets('a search for a sharing row lands in Sharing', (tester) async {
    await pumpSettings(
      tester,
      size: const Size(1000, 800),
      asSheet: false,
      section: SettingsSection.account,
    );

    await tester.enterText(
      find.byKey(const ValueKey('settings-search')),
      'unblock',
    );
    await tester.pumpAndSettle();
    final result = find.byKey(
      const ValueKey('settings-search-result-blocked-people'),
    );
    expect(result, findsOneWidget);
    await tester.tap(result);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('blocked-people')), findsOneWidget);
    expect(find.byKey(const ValueKey('sharing-people')), findsOneWidget);
  });

  // Every usage row search offers is one the plan draws: a free plan has no
  // online allowances to show.
  for (final pro in [false, true]) {
    testWidgets('a search finds the security rows and the usage rows on '
        '${pro ? 'Pro' : 'a free plan'}, and each lands on its row', (
      tester,
    ) async {
      await pumpSettings(
        tester,
        size: const Size(1000, 800),
        asSheet: false,
        section: SettingsSection.general,
        entitlements: pro
            ? const Entitlements(
                plan: 'pro',
                storageBytes: 1024 * 1024 * 1024,
                storageUsedBytes: 0,
                speechSecondsPerMonth: 120 * 60,
                speechCreditSeconds: 0,
                summaryGenerationsPerMonth: 1000,
                sync: true,
                sharing: true,
              )
            : _freePlan,
      );
      final field = find.byKey(const ValueKey('settings-search'));
      const online = ['plan-transcription-usage', 'plan-summary-usage'];
      for (final (query, targets) in [
        ('Passphrase', ['passphrase-row']),
        ('Email code', ['email-code-row']),
        ('Recovery key', ['recovery-key-row']),
        ('Sign out other devices', ['sign-out-others-row']),
        (
          'usage',
          [if (pro) ...online, 'plan-storage-usage', 'share-usage-counts'],
        ),
      ]) {
        await tester.enterText(field, query);
        await tester.pumpAndSettle();
        for (final target in targets) {
          expect(
            find.byKey(ValueKey('settings-search-result-$target')),
            findsOneWidget,
            reason: '"$query" finds $target',
          );
        }
        if (!pro && query == 'usage') {
          for (final target in online) {
            expect(
              find.byKey(ValueKey('settings-search-result-$target')),
              findsNothing,
              reason: 'a free plan draws no $target',
            );
          }
        }
        for (final target in targets) {
          await tester.enterText(field, query);
          await tester.pumpAndSettle();
          final result = find.byKey(ValueKey('settings-search-result-$target'));
          await tester.ensureVisible(result);
          await tester.pumpAndSettle();
          await tester.tap(result);
          await tester.pumpAndSettle();
          expect(
            find.byKey(ValueKey(target)),
            findsOneWidget,
            reason: '"$query" opens $target',
          );
        }
      }
    });
  }

  testWidgets('Delete account waits for the account\'s own address, and '
      'Return then deletes it', (tester) async {
    await pumpSettings(
      tester,
      size: const Size(1000, 800),
      asSheet: false,
      section: SettingsSection.account,
    );
    final open = find.byKey(const ValueKey('delete-account'));
    await tester.ensureVisible(open);
    await tester.pumpAndSettle();
    await tester.tap(open);
    await tester.pumpAndSettle();

    final confirm = find.byKey(const ValueKey('delete-account-confirm'));
    final field = find.byKey(const ValueKey('delete-account-email'));
    bool enabled() => tester.widget<TextButton>(confirm).onPressed != null;
    expect(enabled(), isFalse);

    await tester.enterText(field, 'someone@example.org');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(
      confirm,
      findsOneWidget,
      reason: 'Return does nothing before it matches',
    );
    expect(enabled(), isFalse);

    await tester.enterText(field, ' Someone@Example.com ');
    await tester.pump();
    expect(enabled(), isTrue);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(confirm, findsNothing);
    expect(find.text('Account deleted'), findsOneWidget);
  });

  testWidgets('Free is told sharing needs Pro before typing anything', (
    tester,
  ) async {
    await pumpSettings(
      tester,
      size: const Size(1000, 800),
      asSheet: false,
      section: SettingsSection.sharing,
      entitlements: _freePlan,
    );

    expect(find.text('Sharing comes with Pro'), findsOneWidget);
    expect(find.byKey(const ValueKey('sharing-see-plans')), findsOneWidget);
    expect(
      tester
          .widget<SettingsLabelAction>(
            find.byKey(const ValueKey('share-with-someone')),
          )
          .onPressed,
      isNull,
    );
  });

  testWidgets('searching for a password lands on its row', (tester) async {
    await pumpSettings(
      tester,
      size: const Size(1000, 800),
      asSheet: false,
      section: SettingsSection.account,
    );

    await tester.enterText(
      find.byKey(const ValueKey('settings-search')),
      'password',
    );
    await tester.pumpAndSettle();
    final result = find.byKey(
      const ValueKey('settings-search-result-password-row'),
    );
    expect(result, findsOneWidget);
    await tester.tap(result);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('password-row')), findsOneWidget);
  });

  testWidgets('shows the current Pro plan and server usage totals', (
    tester,
  ) async {
    await pumpSettings(
      tester,
      size: const Size(880, 640),
      asSheet: false,
      section: SettingsSection.account,
      entitlements: Entitlements(
        plan: 'pro',
        storageBytes: 1024 * 1024 * 1024,
        storageUsedBytes: 256 * 1024 * 1024,
        speechSecondsPerMonth: 120 * 60,
        speechSecondsUsedThisMonth: 7 * 60 + 30,
        speechCreditSeconds: 10 * 60,
        summaryGenerationsPerMonth: 1000,
        summaryGenerationsUsedThisMonth: 34,
        speechResetsAt: DateTime(2026, 10),
        sync: true,
        sharing: true,
      ),
    );

    final plan = find.byKey(const ValueKey('plan-current'));
    expect(
      find.descendant(of: plan, matching: find.text('Pro Lifetime')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: plan, matching: find.text('Yours for good.')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('plan-get-pro')), findsNothing);
    // Pro shows as the crown on the face and the gold chip under the name.
    expect(find.byKey(const ValueKey('pro-chip')), findsOneWidget);
    expect(find.byKey(const ValueKey('pro-crown')), findsWidgets);
    expect(find.text('7.5 of 120 min'), findsOneWidget);
    expect(find.text('34 of 1,000'), findsOneWidget);
    expect(find.text('0.3 of 1 GB'), findsOneWidget);
    expect(
      find.text(
        'Minutes and summaries start again on 1 Oct, and rewriting a summary '
        'counts as one. Your 10 extra minutes never run out.',
      ),
      findsOneWidget,
    );
  });

  for (final (plan, entitlements, counted) in [
    ('Pro', _proPlan, true),
    ("Pro's trial", _trialPlan(), true),
    ('Free', _freePlan, false),
  ]) {
    testWidgets('on $plan, Sharing ${counted ? 'counts' : 'leaves off'} the '
        'invitation waiting', (tester) async {
      await pumpSettings(
        tester,
        size: const Size(1100, 760),
        asSheet: false,
        entitlements: entitlements,
        invitedBy: const ['Priya'],
      );
      final sharing = find.byKey(const ValueKey('settings-section-sharing'));
      expect(sharing, findsOneWidget);
      expect(
        find.descendant(of: sharing, matching: find.text('1')),
        counted ? findsOneWidget : findsNothing,
      );
    });
  }

  testWidgets('the phone list opens Sharing on its own', (tester) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);

    await pumpSettings(tester, size: const Size(390, 844), asSheet: true);

    final sharing = find.byKey(const ValueKey('settings-section-sharing'));
    expect(sharing, findsOneWidget);
    expect(
      tester.getTopLeft(sharing).dy,
      greaterThan(
        tester
            .getTopLeft(find.byKey(const ValueKey('settings-section-account')))
            .dy,
      ),
    );

    await tester.tap(sharing);
    await tester.pumpAndSettle();

    expect(find.text('People'), findsOneWidget);
    expect(find.byKey(const ValueKey('share-with-someone')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('join-row')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('join-code')), findsOneWidget);
  });

  // The crisp boards draw Settings' filled cards and search field with no
  // edge. Increase contrast gives each its border back. The chosen theme
  // card is ringed in the accent either way.
  for (final increaseContrast in const [false, true]) {
    testWidgets('Appearance with Increase contrast '
        '${increaseContrast ? 'on' : 'off'}', (tester) async {
      await pumpSettings(
        tester,
        size: const Size(1440, 900),
        asSheet: false,
        section: SettingsSection.appearance,
        increaseContrast: increaseContrast,
      );
      final palette = tester.element(find.byType(SettingsDialog)).palette;
      final edge = increaseContrast
          ? palette.controlBorder
          : const Color(0x00000000);

      final groups = [
        for (final element in find.byType(SettingsGroup).evaluate())
          tester.widget<DecoratedBox>(
            find
                .descendant(
                  of: find.byWidget(element.widget),
                  matching: find.byType(DecoratedBox),
                )
                .first,
          ),
      ];
      expect(groups, isNotEmpty);
      expect(
        groups.map((group) => (group.decoration as BoxDecoration).border),
        everyElement(increaseContrast ? Border.all(color: edge) : isNull),
      );

      final field = tester.widget<TextField>(
        find.descendant(
          of: find.byType(SettingsSearchField),
          matching: find.byType(TextField),
        ),
      );
      expect(
        WidgetStateProperty.resolveAs<InputBorder>(
          field.decoration!.border!,
          const <WidgetState>{},
        ).borderSide.color,
        edge,
      );

      Color ring(String theme) {
        final picture = tester.widget<Container>(
          find
              .descendant(
                of: find.byKey(ValueKey('theme-$theme')),
                matching: find.byType(Container),
              )
              .first,
        );
        return (picture.foregroundDecoration! as BoxDecoration)
            .border!
            .top
            .color;
      }

      expect(ring('riverbank'), palette.accent);
      expect(ring('graphite'), palette.separator);
    });
  }

  group('in the app\'s own fonts', () {
    setUpAll(loadTestFonts);

    // iOS's accessibility sizes, at twice the text and past it: the phone's
    // list grows rather than clipping, every name stays whole, what a
    // section is set to drops under
    // its name, inside its own row, and the count of invitations waiting
    // stays in the row.
    for (final scale in const [2.0, 2.35]) {
      testWidgets('the phone list grows with text at ${scale}x', (
        tester,
      ) async {
        AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
        addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

        await pumpSettings(
          tester,
          size: const Size(390, 844),
          asSheet: true,
          invitedBy: const ['Priya', 'Arjun'],
        );

        expect(tester.takeException(), isNull);
        var listed = 0;
        for (final section in SettingsSection.values) {
          final row = find.byKey(ValueKey('settings-section-${section.name}'));
          if (section == SettingsSection.account || row.evaluate().isEmpty) {
            continue;
          }
          listed++;
          final name = section.label;
          final label = tester.renderObject<RenderParagraph>(
            find.descendant(of: row, matching: find.text(name)),
          );
          expect(
            label.didExceedMaxLines,
            isFalse,
            reason: '$name is cut short',
          );
          expect(
            label.size.width,
            greaterThanOrEqualTo(label.getMinIntrinsicWidth(double.infinity)),
            reason: '$name breaks inside a word',
          );
        }
        expect(listed, greaterThanOrEqualTo(5));
        final sharing = find.byKey(const ValueKey('settings-section-sharing'));
        final waiting = find.descendant(of: sharing, matching: find.text('2'));
        expect(waiting, findsOneWidget);
        expect(
          tester.getRect(waiting).right,
          lessThanOrEqualTo(tester.getRect(sharing).right),
        );
        final appearance = find.byKey(
          const ValueKey('settings-section-appearance'),
        );
        final value = find.descendant(
          of: appearance,
          matching: find.text(LayoutPrefs(_Store()).appearance.label),
        );
        expect(value, findsOneWidget);
        expect(
          tester.getTopLeft(value).dy,
          greaterThanOrEqualTo(
            tester.getBottomLeft(find.text('Appearance')).dy,
          ),
        );
        expect(
          tester.getBottomLeft(value).dy,
          lessThanOrEqualTo(tester.getBottomLeft(appearance).dy),
        );
        expect(
          tester.getSize(sharing).height,
          greaterThanOrEqualTo(
            tester
                .getSize(
                  find.descendant(of: sharing, matching: find.text('Sharing')),
                )
                .height,
          ),
        );
        expect(
          tester
              .getSize(find.byKey(const ValueKey('settings-section-account')))
              .height,
          greaterThan(64),
        );
      });
    }

    // Android's Large text and iOS's largest on a 360 pt phone: the longest
    // titles take a second line, and the bar grows to hold it.
    for (final scale in const [1.3, 2.35]) {
      testWidgets("a category's title stays whole at ${scale}x on a narrow "
          'phone', (tester) async {
        AppPlatform.debugTargetPlatformOverride = TargetPlatform.android;
        addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await pumpSettings(tester, size: const Size(360, 780), asSheet: true);

        for (final section in [
          SettingsSection.about,
          SettingsSection.account,
        ]) {
          final entry = find.byKey(
            ValueKey('settings-section-${section.name}'),
          );
          await tester.ensureVisible(entry);
          await tester.pumpAndSettle();
          await tester.tap(entry);
          await tester.pumpAndSettle();
          final title = tester.renderObject<RenderParagraph>(
            find.text(section.label),
          );
          expect(title.didExceedMaxLines, isFalse, reason: section.label);
          expect(
            title.size.height,
            greaterThanOrEqualTo(title.textSize.height),
            reason: '${section.label} is clipped by its bar',
          );
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
        }
      });
    }
  });
}
