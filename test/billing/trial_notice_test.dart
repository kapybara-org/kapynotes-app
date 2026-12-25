import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/ui/store_rating_scope.dart';
import 'package:material_ui/material_ui.dart';
import 'package:kapy_notes/billing/billing.dart';
import 'package:kapy_notes/billing/note_limit.dart';
import 'package:kapy_notes/billing/plan_terms.dart';
import 'package:kapy_notes/billing/trial_notice.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/tags.dart';
import 'package:kapy_notes/data/task_library.dart';
import 'package:kapy_notes/sync/account.dart';
import 'package:kapy_notes/sync/doc_store.dart';
import 'package:kapy_notes/sync/key_store.dart';
import 'package:kapy_notes/sync/sync_state.dart';
import 'package:kapy_notes/ui/billing/trial_notice_row.dart';

import '../sync/fake_server.dart';
import 'billing_fakes.dart';
import '../support/store_rating.dart';
import '../test_fonts.dart';

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'trial-notice-test.json');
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
  bool enforced = true;
  @override
  Future<PlanTermsAnswer> fetch() async =>
      PlanTermsAnswer(enforced: enforced, trialDays: 14, freeNoteLimit: 20);
}

void main() {
  late _MemoryStore store;
  late NotesStore notes;
  late Account account;
  late FakeBillingApi billingApi;
  late PlanTerms terms;
  late DateTime clock;
  late DateTime trialEnds;
  var calm = true;
  var ended = false;
  final made = <TrialNotice>[];

  setUp(() async {
    clock = DateTime(2026, 10, 1, 9);
    trialEnds = DateTime(2026, 10, 8, 18);
    calm = true;
    ended = false;
    store = _MemoryStore();
    notes = NotesStore(store, now: () => clock);
    await notes.load();
    final syncState = SyncState(store);
    account = Account(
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
    billingApi = FakeBillingApi()
      ..answer = () => entitlementsFor(trialEndsAt: trialEnds);
    account.billing = Billing(
      session: account,
      userId: () => account.user?.id,
      token: () => account.token,
      api: (_) => billingApi,
      store: FakePurchaseStore(),
      cache: store,
      now: () => clock,
    );
    terms = PlanTerms(store: store, api: _TermsApi(), now: () => clock);
    account.planTerms = terms;
    account.noteLimit = NoteLimit(
      notes: notes,
      account: account,
      terms: terms,
      now: () => clock,
    );
  });

  tearDown(() {
    for (final notice in made) {
      notice.dispose();
    }
    made.clear();
    if (!ended) account.dispose();
  });

  TrialNotice notice() {
    final made_ = TrialNotice(
      account: account,
      store: store,
      calm: () => calm,
      now: () => clock,
    );
    made.add(made_);
    return made_;
  }

  Future<void> signIn() async {
    await account.restore();
    await account.signIn(email: 'a@b.co', password: 'x');
    await account.billing!.refresh();
  }

  void write(int count) {
    for (var i = 0; i < count; i++) {
      notes.create(body: 'Note $i');
    }
  }

  /// Moves the clock to [left] before the trial ends.
  void before(Duration left) => clock = trialEnds.subtract(left);

  test('says nothing until three days are left', () async {
    await signIn();
    final trial = notice();
    expect(trial.showing, isNull);

    before(const Duration(days: 3, hours: 1));
    trial.look();
    expect(trial.showing, isNull);

    before(const Duration(days: 2, hours: 20));
    trial.look();
    expect(trial.showing?.stage, TrialNoticeStage.soon);
    expect(trial.showing?.daysLeft, 3);
    expect(trial.showing?.endsAt, trialEnds);
    expect(trial.showing?.signedIn, isTrue);
  });

  test('waits for a calm moment, then stays through one that is not', () async {
    await signIn();
    before(const Duration(days: 2));
    calm = false;
    final trial = notice();
    expect(trial.showing, isNull);
    expect(trial.waiting, isTrue);

    calm = true;
    trial.look();
    expect(trial.showing, isNotNull);
    expect(trial.waiting, isFalse);

    calm = false;
    trial.look();
    expect(trial.showing, isNotNull, reason: 'once in, it is not taken away');
  });

  test('closing one is the end of it, and the last day has its own', () async {
    await signIn();
    before(const Duration(days: 2, hours: 12));
    final trial = notice()..look();
    expect(trial.showing?.stage, TrialNoticeStage.soon);
    trial.close();
    expect(trial.showing, isNull);

    // Later the same day, and the next: still closed.
    before(const Duration(days: 2));
    trial.look();
    expect(trial.showing, isNull);
    before(const Duration(days: 1, hours: 2));
    trial.look();
    expect(trial.showing, isNull);
    expect(trial.waiting, isFalse);

    before(const Duration(hours: 20));
    trial.look();
    expect(trial.showing?.stage, TrialNoticeStage.lastDay);
    expect(trial.showing?.daysLeft, 1);
    trial.close();
    before(const Duration(hours: 2));
    trial.look();
    expect(trial.showing, isNull);
  });

  test('what was closed outlives the app, on this device', () async {
    await signIn();
    before(const Duration(days: 2));
    notice()
      ..look()
      ..close();
    final again = notice()..look();
    expect(again.showing, isNull);
    expect(store.data['trialNotice.v1'], {
      'endsAt': trialEnds.millisecondsSinceEpoch,
      'closed': ['soon'],
    });
  });

  test('a different trial starts afresh', () async {
    await signIn();
    before(const Duration(days: 2));
    notice()
      ..look()
      ..close();

    trialEnds = trialEnds.add(const Duration(days: 30));
    await account.billing!.refresh();
    before(const Duration(days: 2));
    final next = notice()..look();
    expect(next.showing?.endsAt, trialEnds);
  });

  test('goes when the trial does, or when Pro is bought', () async {
    await signIn();
    before(const Duration(hours: 3));
    final trial = notice()..look();
    expect(trial.showing?.stage, TrialNoticeStage.lastDay);

    billingApi.answer = () => entitlementsFor(pro: true);
    await account.billing!.refresh();
    expect(trial.showing, isNull);

    billingApi.answer = () => entitlementsFor(trialEndsAt: trialEnds);
    await account.billing!.refresh();
    clock = trialEnds.add(const Duration(minutes: 1));
    trial.look();
    expect(trial.showing, isNull);
  });

  test('never for an account that owns Pro', () async {
    billingApi.answer = () => entitlementsFor(pro: true);
    await signIn();
    before(const Duration(days: 1));
    final trial = notice()..look();
    expect(trial.showing, isNull);
    expect(trial.waiting, isFalse);
  });

  test('counts the notes that will turn read-only', () async {
    write(32);
    await signIn();
    before(const Duration(days: 2));
    final trial = notice()..look();
    expect(trial.showing?.ownNotes, 32);
    expect(trial.showing?.notesLocking, 12);
  });

  group('signed out, on the device\'s own fourteen days', () {
    Future<TrialNotice> signedOut(int count) async {
      write(count);
      await account.restore();
      await terms.refreshIfStale();
      trialEnds = terms.deviceTrialEndsAt!;
      before(const Duration(days: 2));
      return notice()..look();
    }

    test('only when notes would turn read-only', () async {
      final trial = await signedOut(20);
      expect(trial.showing, isNull);
      expect(trial.waiting, isFalse);
    });

    test('nothing for a device that bought Pro in its store', () async {
      store.data['billing.device.v1'] = {'pro': true};
      account.billing = Billing(
        session: account,
        userId: () => account.user?.id,
        token: () => account.token,
        api: (_) => billingApi,
        store: FakePurchaseStore()..ownsPro = true,
        cache: store,
        now: () => clock,
      );
      final trial = await signedOut(26);
      expect(account.billing!.proOnThisDevice, isTrue);
      expect(trial.showing, isNull);
      expect(trial.waiting, isFalse);
    });

    test('goes once the server stops enforcing plans', () async {
      final api = _TermsApi();
      terms = PlanTerms(store: store, api: api, now: () => clock);
      account.planTerms = terms;
      final trial = await signedOut(26);
      expect(trial.showing, isNotNull);
      api.enforced = false;
      await terms.refreshIfStale();
      trial.look();
      expect(terms.enforced, isFalse);
      expect(trial.showing, isNull);
    });

    test('says how many', () async {
      final trial = await signedOut(26);
      expect(trial.showing?.signedIn, isFalse);
      expect(trial.showing?.notesLocking, 6);
    });
  });

  group('words', () {
    final now = DateTime(2026, 9, 1, 15, 38);
    TrialEnding ending({
      TrialNoticeStage stage = TrialNoticeStage.soon,
      DateTime? ends,
      int days = 3,
      bool signedIn = true,
      int own = 8,
    }) => TrialEnding(
      stage: stage,
      endsAt: ends ?? DateTime(2026, 9, 4, 9, 12),
      daysLeft: days,
      signedIn: signedIn,
      ownNotes: own,
      freeNoteLimit: 20,
    );

    test('three days out, under the limit', () {
      expect(trialNoticeWords(ending(), now), (
        'Your Pro trial ends in 3 days',
        'On 4 Sep, sync pauses, and sharing and Kapy AI Cloud stop. You will '
            'not be charged, and nothing is deleted.',
      ));
    });

    test('over the limit, the notes come first', () {
      expect(
        trialNoticeWords(ending(own: 32), now).$2,
        'On 4 Sep, 12 of your 32 notes turn read\u2060-\u2060only and sync pauses. You '
        'will not be charged, and nothing is deleted.',
      );
    });

    test('the last day says tomorrow or later today, by the calendar', () {
      final tomorrow = ending(
        stage: TrialNoticeStage.lastDay,
        ends: DateTime(2026, 9, 2, 10, 5),
        days: 1,
      );
      expect(trialNoticeWords(tomorrow, now).$1, 'Last day of your Pro trial');
      expect(trialNoticeWords(tomorrow, now).$2, startsWith('Tomorrow, '));
      final tonight = ending(
        stage: TrialNoticeStage.lastDay,
        ends: DateTime(2026, 9, 1, 22),
        days: 1,
      );
      expect(trialNoticeWords(tonight, now).$2, startsWith('Later today, '));
    });

    test('one note over the limit turns, singular', () {
      expect(
        trialNoticeWords(ending(own: 21), now).$2,
        startsWith(
          'On 4 Sep, 1 of your 21 notes turns read\u2060-\u2060only and sync ',
        ),
      );
      expect(
        trialNoticeWords(ending(signedIn: false, own: 21), now).$2,
        startsWith(
          'On 4 Sep, 1 of your 21 notes turns read\u2060-\u2060only. ',
        ),
      );
    });

    test('signed out, only the notes', () {
      expect(
        trialNoticeWords(ending(signedIn: false, own: 26), now).$2,
        'On 4 Sep, 6 of your 26 notes turn read\u2060-\u2060only. You will not be '
        'charged, and nothing is deleted.',
      );
    });
  });

  group('the card', () {
    setUpAll(loadTestFonts);

    Future<(TrialNotice, ToldRating, List<String>)> pumpCard(
      WidgetTester tester, {
      TargetPlatform platform = TargetPlatform.macOS,
    }) async {
      AppPlatform.debugTargetPlatformOverride = platform;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      write(32);
      await signIn();
      before(const Duration(days: 2, hours: 3));
      final trial = notice()..look();
      final rating = ToldRating();
      addTearDown(rating.dispose);
      final opened = <String>[];
      await tester.pumpWidget(
        StoreRatingScope(
          rating: rating,
          child: MaterialApp(
            theme: KapyTheme.light(),
            home: Scaffold(
              body: TrialNoticeRow(
                notice: trial,
                onSeePro: () => opened.add('pro'),
                now: () => clock,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return (trial, rating, opened);
    }

    /// Inside the test, for the timers it holds: the harness checks for
    /// those before any tear-down runs.
    Future<void> end(WidgetTester tester, TrialNotice trial) async {
      await tester.pumpWidget(const SizedBox());
      made.remove(trial);
      trial.dispose();
      account.dispose();
      ended = true;
    }

    testWidgets('says when, what changes, and that nothing is lost', (
      tester,
    ) async {
      final (trial, rating, _) = await pumpCard(tester);
      expect(find.text('Your Pro trial ends in 3 days'), findsOneWidget);
      expect(
        find.text(
          'On 8 Oct, 12 of your 32 notes turn read\u2060-\u2060only and sync pauses. You '
          'will not be charged, and nothing is deleted.',
        ),
        findsOneWidget,
      );
      expect(rating.told, ['hold'], reason: 'a message about paying');
      await end(tester, trial);
    });

    testWidgets('See Pro opens the page that sells it, and ends the notice', (
      tester,
    ) async {
      final (trial, _, opened) = await pumpCard(tester);
      await tester.tap(find.byKey(const ValueKey('trial-notice-see-pro')));
      await tester.pumpAndSettle();
      expect(opened, ['pro']);
      expect(trial.showing, isNull);
      expect(find.byKey(const ValueKey('trial-notice')), findsNothing);
      await end(tester, trial);
    });

    testWidgets('closing it is the end of it', (tester) async {
      final (trial, _, opened) = await pumpCard(
        tester,
        platform: TargetPlatform.iOS,
      );
      await tester.tap(find.byKey(const ValueKey('trial-notice-close')));
      await tester.pumpAndSettle();
      expect(opened, isEmpty);
      expect(find.byKey(const ValueKey('trial-notice')), findsNothing);
      trial.look();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('trial-notice')), findsNothing);
      await end(tester, trial);
    });
  });
}
