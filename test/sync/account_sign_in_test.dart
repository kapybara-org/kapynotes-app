import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/tags.dart';
import 'package:kapy_notes/data/task_library.dart';
import 'package:kapy_notes/sync/account.dart';
import 'package:kapy_notes/sync/auth_api.dart';
import 'package:kapy_notes/sync/doc_store.dart';
import 'package:kapy_notes/sync/key_store.dart';
import 'package:kapy_notes/sync/sign_in/sign_in_flow.dart';
import 'package:kapy_notes/sync/sync_state.dart';

import 'fake_server.dart';
import 'fake_sign_in_flows.dart';

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'account-sign-in-test.json');
  @override
  Future<void> load() async {}
  @override
  Future<void> flush() async {}
  @override
  void put(String key, Object? value) => data[key] = value;
}

class _Device {
  _Device(this.server, {FakeAuth? auth, SignInFlows? flows})
    : auth = auth ?? FakeAuth(),
      flows = flows ?? FakeSignInFlows() {
    final store = _MemoryStore();
    notes = NotesStore(store);
    keys = KeyStore(InMemorySecureStore());
    final state = SyncState(store);
    account = Account(
      auth: this.auth,
      syncApi: (_) => FakeApi(server, userId: this.auth.id),
      keys: keys,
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
      signInFlows: this.flows,
    );
  }

  final FakeServer server;
  final FakeAuth auth;
  final SignInFlows flows;
  late final NotesStore notes;
  late final KeyStore keys;
  late final Account account;

  FakeSignInFlows get fake => flows as FakeSignInFlows;

  Future<void> boot() async {
    await notes.load();
    await account.restore();
  }
}

void main() {
  late FakeServer server;
  setUp(() => server = FakeServer());
  tearDown(() => AppPlatform.debugTargetPlatformOverride = null);

  group('which buttons show', () {
    test('only what the server takes and this build can run', () async {
      final d = _Device(
        server,
        flows: FakeSignInFlows(runnable: {SignInProvider.apple}),
      );
      await d.boot();
      expect(d.account.signInProviders, isEmpty);

      d.auth.providersOn = const SignInProviders(google: true, apple: true);
      await d.account.loadSignInProviders();
      expect(d.account.signInProviders, [SignInProvider.apple]);
      expect(d.account.canSignInWith(SignInProvider.google), isFalse);

      d.auth.providersOn = const SignInProviders(google: true);
      await d.account.loadSignInProviders();
      expect(d.account.signInProviders, isEmpty);
    });

    test("Apple off the iPhone needs the server's browser flow", () async {
      final d = _Device(server);
      await d.boot();
      d.auth.providersOn = const SignInProviders(
        google: true,
        apple: true,
        appleInBrowser: false,
      );
      await d.account.loadSignInProviders();
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
      expect(d.account.canSignInWith(SignInProvider.apple), isTrue);
      for (final platform in [
        TargetPlatform.android,
        TargetPlatform.macOS,
        TargetPlatform.windows,
        TargetPlatform.linux,
      ]) {
        AppPlatform.debugTargetPlatformOverride = platform;
        expect(d.account.signInProviders, [SignInProvider.google]);
      }
    });

    test('the last answer stands when the server cannot be asked', () async {
      final d = _Device(server);
      await d.boot();
      d.auth.providersOn = const SignInProviders(google: true, apple: true);
      await d.account.loadSignInProviders();
      d.auth.reachable = false;
      await d.account.loadSignInProviders();
      expect(d.account.signInProviders, hasLength(2));
    });

    test("Apple first on Apple's devices, Google first elsewhere", () async {
      final d = _Device(server);
      await d.boot();
      d.auth.providersOn = const SignInProviders(google: true, apple: true);
      await d.account.loadSignInProviders();
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
      expect(d.account.signInProviders.first, SignInProvider.apple);
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
      expect(d.account.signInProviders.first, SignInProvider.apple);
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.windows;
      expect(d.account.signInProviders.first, SignInProvider.google);
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.android;
      expect(d.account.signInProviders.first, SignInProvider.google);
    });

    test('a build with no flows offers nothing', () async {
      final store = _MemoryStore();
      final notes = NotesStore(store);
      final state = SyncState(store);
      final auth = FakeAuth()
        ..providersOn = const SignInProviders(google: true, apple: true);
      final account = Account(
        auth: auth,
        syncApi: (_) => FakeApi(server),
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
      await account.loadSignInProviders();
      expect(account.signInProviders, isEmpty);
      expect(
        await account.signInWith(SignInProvider.google),
        ProviderSignIn.failed,
      );
    });
  });

  group('signInWith', () {
    test(
      'a new account goes on to its name, as after an emailed code',
      () async {
        final d = _Device(server, auth: FakeAuth(name: ''));
        await d.boot();
        expect(
          await d.account.signInWith(SignInProvider.google),
          ProviderSignIn.signedIn,
        );
        expect(d.account.state, AccountState.needsProfile);
        final sent = d.auth.providerSignIns.single;
        expect(sent.provider, SignInProvider.google);
        expect(sent.nonce, FakeSignInFlows.nonce);
        expect(sent.idToken, 'google-token');
      },
    );

    test('an account with no key yet goes on to its passphrase', () async {
      final d = _Device(server);
      await d.boot();
      await d.account.signInWith(SignInProvider.apple);
      expect(d.account.state, AccountState.needsPassphrase);
      expect(d.auth.providerSignIns.single.handoff, 'h' * 20);
    });

    test(
      'a returning account on a new device has to unlock: no key comes',
      () async {
        final first = _Device(server);
        await first.boot();
        await first.account.signIn(email: 'someone@example.com', password: 'x');
        await first.account.createPassphrase('a good passphrase');
        expect(first.account.state, AccountState.ready);

        final second = _Device(server);
        await second.boot();
        await second.account.signInWith(SignInProvider.google);
        expect(second.account.state, AccountState.locked);
        expect(await second.keys.readMasterKey(), isNull);
        expect(second.account.token, 'token-user-1');
      },
    );

    test('closing their page changes nothing and says nothing', () async {
      final d = _Device(server);
      await d.boot();
      d.fake.next = const SignInFlowCancelled();
      expect(
        await d.account.signInWith(SignInProvider.google),
        ProviderSignIn.cancelled,
      );
      expect(d.account.state, AccountState.signedOut);
      expect(d.account.lastError, isNull);
      expect(d.auth.providerSignIns, isEmpty);
    });

    test('nothing back in time says so plainly', () async {
      final d = _Device(server);
      await d.boot();
      d.fake.next = const SignInFlowFailed(SignInFlowProblem.timedOut);
      expect(
        await d.account.signInWith(SignInProvider.apple),
        ProviderSignIn.failed,
      );
      expect(d.account.lastError, 'Nothing came back from Apple. Try again.');
    });

    test("the server's refusals in plain words", () async {
      final d = _Device(server);
      await d.boot();
      for (final (code, words) in [
        (
          'linked-elsewhere',
          'That Google account already signs in to a different Kapy Notes account.',
        ),
        (
          'email-unverified',
          'Your Google account’s email address isn’t confirmed yet. Confirm it with Google, then try again.',
        ),
        ('invalid-token', 'Google couldn’t confirm it’s you. Try again.'),
        ('provider-off', 'Signing in with Google isn’t available right now.'),
        (null, 'Signing in with Google didn’t work. Try again.'),
      ]) {
        d.auth.providerResult = AuthRejected('x', status: 409, code: code);
        await d.account.signInWith(SignInProvider.google);
        expect(d.account.lastError, words);
        expect(d.account.state, AccountState.signedOut);
        for (final word in ['token', 'OAuth', ' ID ']) {
          expect(words, isNot(contains(word)));
        }
      }
    });

    test('a fresh run cancels one still waiting', () async {
      final d = _Device(server);
      await d.boot();
      await d.account.signInWith(SignInProvider.google);
      expect(d.fake.cancels, 1);
    });
  });

  group('the emailed code first', () {
    Future<_Device> confirming() async {
      final d = _Device(server);
      await d.boot();
      d.auth.providerResult = AuthConfirmEmail('someone@example.com', 't' * 43);
      expect(
        await d.account.signInWith(SignInProvider.google),
        ProviderSignIn.confirmEmail,
      );
      return d;
    }

    test('keeps the ticket, sends nothing, and stays signed out', () async {
      final d = await confirming();
      expect(d.account.state, AccountState.signedOut);
      expect(d.account.providerConfirm?.email, 'someone@example.com');
      expect(d.account.providerConfirm?.provider, SignInProvider.google);
      // The server already emailed the code.
      expect(d.auth.sentCodeTo, isNull);
    });

    test('the code signs in, then links with the ticket', () async {
      final d = await confirming();
      await d.account.signInWithCode(
        email: 'Someone@Example.com ',
        code: d.auth.code,
      );
      expect(d.account.state, isNot(AccountState.signedOut));
      expect(d.auth.links.single.ticket, 't' * 43);
      expect(d.auth.links.single.credential, isNull);
      expect(d.account.providerConfirm, isNull);
      expect(d.account.takeSignInNotice(), isNull);
    });

    test('a wrong code keeps the ticket for the next try', () async {
      final d = await confirming();
      await d.account.signInWithCode(
        email: 'someone@example.com',
        code: '000000',
      );
      expect(d.auth.links, isEmpty);
      expect(d.account.providerConfirm, isNotNull);
    });

    test('a link that fails leaves the session and says so', () async {
      final d = await confirming();
      d.auth.linkAnswer = const MethodRefused(
        code: 'ticket-invalid',
        status: 400,
      );
      await d.account.signInWithCode(
        email: 'someone@example.com',
        code: d.auth.code,
      );
      expect(d.account.token, isNotNull);
      expect(d.account.state, isNot(AccountState.signedOut));
      expect(
        d.account.takeSignInNotice(),
        'Google wasn’t added to your account. You can add it in Settings, '
        'under Sign-in and security.',
      );
      expect(d.account.takeSignInNotice(), isNull);
    });

    test('leaving the code for another way lets the ticket go', () async {
      final d = await confirming();
      d.account.dropProviderConfirm();
      await d.account.signInWithCode(
        email: 'someone@example.com',
        code: d.auth.code,
      );
      expect(d.auth.links, isEmpty);
    });

    test('a code for another address links nothing', () async {
      final d = await confirming();
      await d.account.signInWithCode(
        email: 'other@example.com',
        code: d.auth.code,
      );
      expect(d.auth.links, isEmpty);
    });
  });

  group('ways in from Settings', () {
    Future<_Device> ready() async {
      final d = _Device(server);
      await d.boot();
      await d.account.signIn(email: 'someone@example.com', password: 'x');
      await d.account.createPassphrase('a good passphrase');
      d.auth.methods = [
        const SignInMethod(
          kind: SignInMethodKind.code,
          email: 'someone@example.com',
        ),
        const SignInMethod(
          kind: SignInMethodKind.apple,
          email: 'x@privaterelay.appleid.com',
          privateEmail: true,
        ),
      ];
      return d;
    }

    test('loads the ways in for this session', () async {
      final d = await ready();
      expect(d.account.signInMethods, isNull);
      await d.account.loadSignInMethods();
      expect(d.account.signInMethods, hasLength(2));
    });

    test('adds Google with its own sign-in, then reloads', () async {
      final d = await ready();
      d.auth.linkAnswer = const MethodChanged();
      final change = await d.account.linkProvider(SignInProvider.google);
      expect(change.done, isTrue);
      expect(d.auth.links.single.credential?.idToken, 'google-token');
      expect(d.account.signInMethods, isNotNull);
    });

    test('closing their page adds nothing', () async {
      final d = await ready();
      d.fake.next = const SignInFlowCancelled();
      final change = await d.account.linkProvider(SignInProvider.google);
      expect(change.cancelled, isTrue);
      expect(d.auth.links, isEmpty);
    });

    test('a Google account that is someone else\'s is refused plainly', () async {
      final d = await ready();
      d.auth.linkAnswer = const MethodRefused(
        code: 'linked-elsewhere',
        status: 409,
      );
      final change = await d.account.linkProvider(SignInProvider.google);
      expect(
        change.problem,
        'That Google account already signs in to a different Kapy Notes account.',
      );
    });

    test('removes Apple, or says plainly why not', () async {
      final d = await ready();
      await d.account.loadSignInMethods();
      d.auth.unlinkAnswer = const MethodRefused(
        code: 'last-way-in',
        status: 409,
      );
      final refused = await d.account.unlinkProvider(SignInProvider.apple);
      expect(
        refused.problem,
        'Apple can’t be removed: it’s the only way into this account that '
        'still works. Add a password first.',
      );
      d.auth.unlinkAnswer = const MethodChanged();
      final removed = await d.account.unlinkProvider(SignInProvider.apple);
      expect(removed.done, isTrue);
      expect(
        d.account.signInMethods!.any((m) => m.kind == SignInMethodKind.apple),
        isFalse,
      );
    });

    test('offline is said as offline', () async {
      final d = await ready();
      d.auth.reachable = false;
      final change = await d.account.unlinkProvider(SignInProvider.apple);
      expect(change.problem, contains('online'));
    });
  });
}
