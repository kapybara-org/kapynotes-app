import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/foundation.dart' show TargetPlatform;
import 'package:kapy_notes/billing/billing.dart';
import 'package:kapy_notes/billing/note_limit.dart';
import 'package:kapy_notes/billing/entitlements.dart';
import 'package:kapy_notes/billing/plan_terms.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/billing/purchase_store.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/tags.dart';
import 'package:kapy_notes/data/task_library.dart';
import 'package:kapy_notes/sync/account.dart';
import 'package:kapy_notes/sync/doc_store.dart';
import 'package:kapy_notes/sync/key_store.dart';
import 'package:kapy_notes/sync/sync_state.dart';

import '../sync/fake_server.dart';
import 'billing_fakes.dart';

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'note-limit-test.json');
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
  bool enforced = false;
  int calls = 0;
  @override
  Future<PlanTermsAnswer> fetch() async {
    calls++;
    return PlanTermsAnswer(enforced: enforced, trialDays: 14, freeNoteLimit: 5);
  }
}

void main() {
  late _MemoryStore store;
  late NotesStore notes;
  late Account account;
  late FakeBillingApi billingApi;
  late _TermsApi termsApi;
  late PlanTerms terms;
  late NoteLimit limit;
  late FakePurchaseStore purchases;
  late DateTime clock;

  setUp(() async {
    clock = DateTime.utc(2026, 10, 1, 9);
    store = _MemoryStore();
    var tick = 0;
    // Each note a minute newer than the last, so the list's order is known.
    notes = NotesStore(
      store,
      now: () => DateTime.utc(2026, 9, 1).add(Duration(minutes: tick++)),
    );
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
    billingApi = FakeBillingApi();
    purchases = FakePurchaseStore();
    account.billing = Billing(
      session: account,
      userId: () => account.user?.id,
      token: () => account.token,
      api: (_) => billingApi,
      store: purchases,
      cache: store,
    );
    termsApi = _TermsApi();
    terms = PlanTerms(store: store, api: termsApi, now: () => clock);
    limit = NoteLimit(
      notes: notes,
      account: account,
      terms: terms,
      now: () => clock,
    );
  });

  tearDown(() {
    limit.dispose();
    account.dispose();
  });

  List<Note> write(int count) => [
    for (var i = 0; i < count; i++) notes.create(body: 'Note $i'),
  ];

  Future<void> signInOnFree() async {
    billingApi.answer = afterTrial;
    await account.restore();
    await account.signIn(email: 'a@b.co', password: 'x');
    await account.billing!.refresh();
  }

  test('while the account is still being read, nothing locks', () {
    write(8);
    expect(account.state, AccountState.restoring);
    expect(limit.limit, isNull);
    expect(limit.lockedIds, isEmpty);
    expect(limit.canCreate, isTrue);
  });

  test(
    'before plans are enforced nothing is limited, signed in or out',
    () async {
      write(8);
      await account.restore();
      await Future<void>.delayed(Duration.zero);
      expect(account.state, AccountState.signedOut);
      expect(limit.limit, isNull);

      billingApi.answer = entitlementsFor;
      await account.signIn(email: 'a@b.co', password: 'x');
      await account.billing!.refresh();
      expect(limit.limit, isNull);
      expect(limit.canCreate, isTrue);
    },
  );

  test('the five at the top of the list stay editable, pinned first', () async {
    final written = write(8); // written[7] is the most recent
    notes.togglePinned(written[0].id);
    await signInOnFree();

    expect(limit.limit, 5);
    expect(limit.count, 8);
    expect(limit.canCreate, isFalse);
    // The pinned note, then the four most recently edited.
    expect(limit.lockedIds, {written[1].id, written[2].id, written[3].id});
    expect(limit.isLocked(written[0]), isFalse);
    expect(limit.isLocked(written[7]), isFalse);
  });

  test('pinning is how somebody chooses which notes stay editable', () async {
    final written = write(6);
    await signInOnFree();
    expect(limit.lockedIds, {written[0].id});

    notes.togglePinned(written[0].id);
    expect(limit.lockedIds, {written[1].id});
  });

  test('archived notes count, and stay read-only while over', () async {
    final written = write(7);
    notes.archive(written[0].id);
    notes.archive(written[1].id);
    notes.archive(written[2].id);
    await signInOnFree();

    expect(limit.count, 7);
    expect(limit.canCreate, isFalse);
    // Four notes in the list, all editable; the archive is what is over.
    expect(limit.lockedIds, {written[0].id, written[1].id, written[2].id});
  });

  test('deleting makes room: first to edit, then to write', () async {
    final written = write(6);
    await signInOnFree();
    expect(limit.lockedIds, {written[0].id});

    notes.delete(written[5].id);
    expect(limit.lockedIds, isEmpty);
    expect(limit.canCreate, isFalse, reason: 'five is the limit, not under it');

    notes.delete(written[4].id);
    expect(limit.canCreate, isTrue);
  });

  test('a note in Recently deleted makes its room, and Put back takes it '
      'back', () async {
    final written = write(5);
    await signInOnFree();
    expect(limit.canCreate, isFalse);

    notes.trashAll([written[4].id]);
    expect(limit.count, 4);
    expect(limit.canCreate, isTrue);
    expect(limit.lockedIds, isEmpty);

    notes.putBackAll([written[4].id]);
    expect(limit.count, 5);
    expect(limit.canCreate, isFalse);
  });

  test("a note deleted with Undo on offer makes its room at once, and Undo "
      'takes it back', () async {
    final written = write(5);
    await signInOnFree();
    expect(limit.canCreate, isFalse);

    notes.holdDelete([written[4].id]);
    expect(limit.count, 4);
    expect(limit.canCreate, isTrue);

    notes.undoDelete([written[4].id]);
    expect(limit.count, 5);
    expect(limit.canCreate, isFalse);
  });

  test('when the server raises the limit to twenty, the notes held read-only '
      'are editable at once, with nothing changed in them', () async {
    final written = write(8);
    await signInOnFree();
    expect(limit.lockedIds, {written[0].id, written[1].id, written[2].id});
    final bodies = [for (final note in notes.allNotes) note.body];

    billingApi.answer = () => entitlementsFor(sync: false, noteLimit: 20);
    await account.billing!.refresh();

    expect(limit.limit, 20);
    expect(limit.lockedIds, isEmpty);
    expect(limit.canCreate, isTrue);
    expect([for (final note in notes.allNotes) note.body], bodies);

    write(12);
    expect(limit.count, 20);
    expect(limit.canCreate, isFalse);
    expect(limit.lockedIds, isEmpty);
  });

  test('before the server has said, Free is twenty notes', () {
    expect(PlanTerms.defaultFreeNoteLimit, 20);
    expect(terms.freeNoteLimit, 20);
  });

  test('a trial, or Pro, lifts it the moment the answer says so', () async {
    final written = write(7);
    await signInOnFree();
    expect(limit.lockedIds, hasLength(2));

    billingApi.answer = () => entitlementsFor(pro: true);
    await account.billing!.refresh();
    expect(limit.limit, isNull);
    expect(limit.isLocked(written[0]), isFalse);
    expect(limit.canCreate, isTrue);
  });

  test(
    'signed out, the device keeps its own fortnight from the day it heard',
    () async {
      final written = write(6);
      termsApi.enforced = true;
      await account.restore();
      await Future<void>.delayed(Duration.zero);
      expect(account.state, AccountState.signedOut);
      expect(terms.enforced, isTrue);
      expect(limit.limit, isNull, reason: 'its own fourteen days have started');

      clock = clock.add(const Duration(days: 14, minutes: 1));
      notes.updateBody(written[5].id, 'Still writing'); // anything that asks
      expect(limit.limit, 5);
      expect(limit.lockedIds, {written[0].id});
    },
  );

  test('Pro bought before signing in lifts it, on this device', () async {
    final written = write(6);
    termsApi.enforced = true;
    await account.restore();
    await Future<void>.delayed(Duration.zero);
    clock = clock.add(const Duration(days: 15));
    notes.updateBody(written[5].id, 'Past the fortnight');
    expect(limit.limit, 5, reason: 'the device trial is over');

    // Bought with nobody signed in: unlimited notes is the one part of Pro
    // that works without an account, so it is the part this unlocks.
    expect(
      await account.billing!.buy(Sku.proLifetime),
      isA<PurchaseCompleted>(),
    );
    expect(account.billing!.proOnThisDevice, isTrue);

    expect(limit.limit, isNull);
    expect(limit.lockedIds, isEmpty);
    expect(limit.canCreate, isTrue);
  });

  test('and the account decides again the moment somebody signs in', () async {
    write(6);
    termsApi.enforced = true;
    await account.restore();
    await Future<void>.delayed(Duration.zero);
    await account.billing!.buy(Sku.proLifetime);
    clock = clock.add(const Duration(days: 15));

    // Signed in on an account the purchase never reached: the server's
    // answer is the one that counts, whatever this store account holds.
    await signInOnFree();
    expect(limit.limit, 5);
  });

  test(
    'an account that showed plans are enforced leaves the clock running',
    () async {
      write(6);
      await signInOnFree();
      expect(terms.deviceTrialEndsAt, isNotNull);
      expect(
        terms.deviceTrialEndsAt,
        clock.add(const Duration(days: 14)),
        reason:
            'started when the account said so, so signing out later does '
            'not hand out a fresh fortnight',
      );
    },
  );

  group('signed in, the plan terms for the web price', () {
    Future<void> signInWith(Entitlements Function() answer) async {
      billingApi.answer = answer;
      await account.restore();
      await account.signIn(email: 'a@b.co', password: 'x');
      await account.billing!.refresh();
      await Future<void>.delayed(Duration.zero);
    }

    void on(TargetPlatform platform) {
      AppPlatform.debugTargetPlatformOverride = platform;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      // A computer's copy from our site has no store: it sells in the
      // browser, at the price the plan terms carry.
      purchases.supported =
          platform == TargetPlatform.iOS || platform == TargetPlatform.android;
    }

    test('a computer asks, about once a day, for an account on Free', () async {
      on(TargetPlatform.macOS);
      await signInWith(afterTrial);
      final before = termsApi.calls;
      clock = clock.add(const Duration(days: 2));
      await account.billing!.refresh();
      await Future<void>.delayed(Duration.zero);
      expect(termsApi.calls, before + 1, reason: 'signed in, a day later');
      await account.billing!.refresh();
      await Future<void>.delayed(Duration.zero);
      expect(termsApi.calls, before + 1, reason: 'asked today already');
    });

    test('a computer does not ask for an account that owns Pro', () async {
      on(TargetPlatform.windows);
      await signInWith(() => entitlementsFor(pro: true));
      final signedOutAsks = termsApi.calls;
      await account.billing!.refresh();
      clock = clock.add(const Duration(days: 2));
      await account.billing!.refresh();
      await Future<void>.delayed(Duration.zero);
      expect(termsApi.calls, signedOutAsks);
    });

    test(
      'a computer does not ask while the account\'s plan is unknown',
      () async {
        on(TargetPlatform.macOS);
        billingApi.entitlementsFailure = Exception('offline');
        billingApi.adoptFailure = Exception('offline');
        await signInWith(afterTrial);
        expect(account.billing!.entitlements, isNull);
        final signedOutAsks = termsApi.calls;
        clock = clock.add(const Duration(days: 2));
        await account.billing!.refresh();
        await Future<void>.delayed(Duration.zero);
        expect(termsApi.calls, signedOutAsks, reason: 'it may own Pro');
      },
    );

    test(
      "the Mac App Store's copy signed in never asks: Apple prices it",
      () async {
        on(TargetPlatform.macOS);
        AppPlatform.debugIsMacAppStoreOverride = true;
        addTearDown(() => AppPlatform.debugIsMacAppStoreOverride = null);
        await signInWith(afterTrial);
        final signedOutAsks = termsApi.calls;
        clock = clock.add(const Duration(days: 2));
        await account.billing!.refresh();
        await Future<void>.delayed(Duration.zero);
        expect(termsApi.calls, signedOutAsks);
      },
    );

    test('a phone signed in never asks', () async {
      on(TargetPlatform.iOS);
      await signInWith(afterTrial);
      final signedOutAsks = termsApi.calls;
      clock = clock.add(const Duration(days: 2));
      await account.billing!.refresh();
      await Future<void>.delayed(Duration.zero);
      expect(termsApi.calls, signedOutAsks);
    });
  });
}
