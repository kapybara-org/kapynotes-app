import 'package:kapy_notes/billing/billing.dart';
import 'package:kapy_notes/billing/plan_terms.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/tags.dart';
import 'package:kapy_notes/data/task_library.dart';
import 'package:kapy_notes/sync/account.dart';
import 'package:kapy_notes/sync/doc_store.dart';
import 'package:kapy_notes/sync/key_store.dart';
import 'package:kapy_notes/sync/sign_in/sign_in_flow.dart';
import 'package:kapy_notes/sync/sync_state.dart';
import 'package:flutter_test/flutter_test.dart';

import '../billing/billing_fakes.dart';
import '../sync/fake_server.dart';

/// A device with no session that Pro can be bought on: on the web from a
/// desktop, or in the store when [purchases] supports it. With [signInFlows],
/// Google and Apple as [auth] says the server takes them. A [server] shared
/// with another device holds what that device set up. [billingApi] answers
/// for the account once somebody signs in.
Account signedOutAccount(
  LocalStore store,
  NotesStore notes, {
  FakePurchaseStore? purchases,
  FakeAuth? auth,
  SignInFlows? signInFlows,
  FakeServer? server,
  PlanTerms? terms,
  FakeBillingApi? billingApi,
}) {
  server ??= FakeServer();
  final state = SyncState(store);
  final account = _OnceAccount(
    auth: auth ?? FakeAuth(),
    signInFlows: signInFlows,
    syncApi: (_) => FakeApi(server!, device: 'device-1', userId: 'user-1'),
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
  account.billing = Billing(
    session: account,
    userId: () => account.user?.id,
    token: () => account.token,
    api: (_) => billingApi ?? FakeBillingApi(),
    store: purchases ?? FakePurchaseStore(supported: false),
    cache: store,
    terms: terms,
  );
  addTearDown(account.dispose);
  return account;
}

/// Restored once: the app restores the account it is given, and an account
/// signed in before the launch has nothing left to restore.
class _OnceAccount extends Account {
  _OnceAccount({
    required super.auth,
    required super.syncApi,
    required super.keys,
    required super.notes,
    required super.state,
    required super.store,
    required super.tasks,
    required super.tags,
    super.signInFlows,
  });

  bool _restored = false;

  @override
  Future<void> restore() async {
    if (_restored) return;
    _restored = true;
    await super.restore();
  }
}
