import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kapy_notes/billing/billing.dart';
import 'package:kapy_notes/billing/entitlements.dart';
import 'package:kapy_notes/data/blob_store.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/data/note_attachment.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/onboarding.dart';
import 'package:kapy_notes/data/tags.dart';
import 'package:kapy_notes/data/task_library.dart';
import 'package:kapy_notes/speech/speech_api.dart';
import 'package:kapy_notes/sync/account.dart';
import 'package:kapy_notes/sync/aead.dart';
import 'package:kapy_notes/sync/key_bundle.dart';
import 'package:kapy_notes/sync/key_wrap.dart';
import 'package:kapy_notes/sync/spaces.dart';
import 'package:kapy_notes/sync/auth_api.dart';
import 'package:kapy_notes/sync/doc_store.dart';
import 'package:kapy_notes/sync/key_store.dart';
import 'package:kapy_notes/sync/sync_api.dart';
import 'package:kapy_notes/sync/sync_service.dart';
import 'package:kapy_notes/sync/sync_state.dart';

import '../billing/billing_fakes.dart';
import 'fake_server.dart';

/// Only its identity matters: the test asks whether one exists at all.
class _StubSpeech implements SpeechApi {
  _StubSpeech(this.token);
  final String token;
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

class MemoryStore extends LocalStore {
  MemoryStore() : super(fileName: 'account-test.json');
  @override
  Future<void> load() async {}
  @override
  Future<void> flush() async {}
  @override
  void put(String key, Object? value) => data[key] = value;
}

/// One device: its own storage and keystore, the shared server.
class Device {
  Device(
    this.server, {
    FakeAuth? auth,
    int protocol = protocolVersion,
    BlobStore? blobs,
  }) : auth = auth ?? FakeAuth() {
    store = MemoryStore();
    notes = NotesStore(store, blobs: blobs);
    keys = KeyStore(InMemorySecureStore());
    final syncState = SyncState(store);
    account = Account(
      auth: this.auth,
      syncApi: (_) => FakeApi(server, userId: this.auth.id)
        ..protocol = protocol
        ..keyGeneration = () => syncState.keyGeneration,
      keys: keys,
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
  }

  final FakeServer server;
  final FakeAuth auth;
  late final MemoryStore store;
  late final NotesStore notes;
  late final KeyStore keys;
  late final Account account;

  Future<void> boot() async {
    await notes.load();
    await account.restore();
  }

  void dispose() => account.dispose();
}

void main() {
  late FakeServer server;
  setUp(() => server = FakeServer());

  test('a fresh install is signed out', () async {
    final d = Device(server);
    await d.boot();
    expect(d.account.state, AccountState.signedOut);
    d.dispose();
  });

  test('signing in with no key bundle asks for a passphrase', () async {
    final d = Device(server);
    await d.boot();

    await d.account.signIn(email: 'a@b.co', password: 'x');

    expect(d.account.state, AccountState.needsPassphrase);
    d.dispose();
  });

  test(
    'a new account chooses its public name before encryption setup',
    () async {
      final d = Device(server, auth: FakeAuth(name: ''));
      await d.boot();

      await d.account.signIn(email: 'a@b.co', password: 'x');
      expect(d.account.state, AccountState.needsProfile);

      expect(await d.account.updateProfile(name: '  Sanjay  '), isTrue);
      expect(d.account.user!.name, 'Sanjay');
      expect(d.account.state, AccountState.needsPassphrase);
      d.dispose();
    },
  );

  test(
    'choosing a passphrase publishes the bundle and starts syncing',
    () async {
      final d = Device(server);
      await d.boot();
      await d.account.signIn(email: 'a@b.co', password: 'x');
      d.notes.create(body: 'First note');

      final recovery = await d.account.createPassphrase('a good passphrase');

      expect(recovery, isNotNull);
      expect(recovery!.formatted, isNotEmpty);
      expect(d.account.state, AccountState.ready);
      // The socket comes up, catches up, and the outbox drains over it.
      await until(
        () => server.rows.isNotEmpty,
        reason: 'the note never went up',
      );
      expect(server.rows, hasLength(1));
      expect(
        server.ciphertextIn(server.personal('user-1').id),
        isNot(contains('First note')),
      );
      d.dispose();
    },
  );

  test('a signed-in account has a speech client', () async {
    // `_start` tears the previous session down after building the new one;
    // the speech client used to be built on the wrong side of that line and
    // was cleared the moment it existed, so the chip said "Sign in to
    // transcribe" to everyone who had.
    final d = Device(server);
    d.account.speechApiFor = (token) => _StubSpeech(token);
    await d.boot();
    expect(d.account.speech, isNull, reason: 'signed out');

    await d.account.signIn(email: 'a@b.co', password: 'x');
    await d.account.createPassphrase('a good passphrase');

    expect(d.account.state, AccountState.ready);
    expect(d.account.speech, isA<_StubSpeech>());
    d.dispose();
  });

  group('a full account', () {
    late Device d;

    /// Adds [ref]'s bytes and puts it in a new note, then lets sync try it.
    Future<void> add(
      NoteAttachmentRef Function(String hash) ref,
      int seed,
    ) async {
      final hash = await d.notes.blobs.put(
        Uint8List.fromList(List.generate(512, (i) => (i + seed) & 0xFF)),
      );
      final id = d.notes.create().id;
      d.notes.updateDocument(id, NoteAttachmentRef.placeholder, const [], [
        ref(hash),
      ]);
      await d.account.sync!.syncNow();
      await settle(server);
    }

    NoteVideoRef video(String hash) => NoteVideoRef(
      offset: 0,
      hash: hash,
      key: Uint8List(32),
      mime: 'video/mp4',
      bytes: 512,
      width: 1280,
      height: 720,
      durationMs: 42000,
    );

    NoteImageRef photo(String hash) => NoteImageRef(
      offset: 0,
      hash: hash,
      key: Uint8List(32),
      mime: 'image/png',
      bytes: 512,
      width: 64,
      height: 64,
    );

    setUp(() async {
      final dir = await Directory.systemTemp.createTemp('account-full');
      addTearDown(() => dir.delete(recursive: true));
      d = Device(server, blobs: BlobStore(directory: dir));
      addTearDown(d.dispose);
      await d.boot();
      await d.account.signIn(email: 'a@b.co', password: 'x');
      await d.account.createPassphrase('a good passphrase');
    });

    test(
      'says so once, with what would not fit, and not on later tries',
      () async {
        server.storageQuota = 8;
        await add(video, 1);
        expect(d.account.storageFull, isA<NoteVideoRef>());

        d.account.storageFullShown();
        expect(d.account.storageFull, isNull);

        // The next pass is turned away again, and the next thing added too.
        await d.account.sync!.syncNow();
        await settle(server);
        await add(photo, 2);
        expect(d.account.storageFull, isNull);
        // Nothing underneath changed: both are still here to try again.
        expect(d.notes.notes.every((note) => note.isDirty), isTrue);
      },
    );

    test(
      'says so again once something has fitted and it is full again',
      () async {
        server.storageQuota = 8;
        await add(video, 1);
        d.account.storageFullShown();

        server.storageQuota = 1 << 20;
        await d.account.sync!.syncNow();
        await settle(server);
        expect(server.blobs, isNotEmpty, reason: 'there was room');
        expect(d.account.storageFull, isNull);

        server.storageQuota = 8;
        await add(photo, 2);
        expect(d.account.storageFull, isA<NoteImageRef>());
      },
    );

    test(
      'an accepted upload into someone else\'s space leaves the flag set',
      () async {
        server.storageQuota = 8;
        await add(video, 1);
        d.account.storageFullShown();
        // Gone, so the next pass cannot retry it and clear the flag because
        // there really is room.
        d.notes.delete(d.notes.notes.single.id);

        final owner = 'someone-else';
        server.user(owner);
        const spaceId = 'theirs';
        final theirs = server.user(d.auth.id).bundle?.identity?.x25519Public;
        expect(theirs, isNotNull);
        server.spaces[spaceId] =
            FakeSpace(
                id: spaceId,
                kind: SpaceKind.team,
                name: 'Theirs',
                ownerId: owner,
              )
              ..members[owner] = SpaceRole.owner
              ..members[d.auth.id] = SpaceRole.member
              ..keys[d.auth.id] = await sealToPublicKey(randomKey(), theirs!);
        await d.account.sharing!.refresh();
        expect(d.account.sharing!.spaceById(spaceId)!.isOwner, isFalse);

        server.storageQuota = 1 << 20;
        final hash = await d.notes.blobs.put(
          Uint8List.fromList(List.filled(512, 3)),
        );
        final id = d.notes
            .create(spaceId: spaceId, contentKey: Uint8List(32))
            .id;
        d.notes.updateDocument(id, NoteAttachmentRef.placeholder, const [], [
          photo(hash),
        ]);
        await d.account.sync!.syncNow();
        await settle(server);
        expect(d.notes.byId(id)!.attachments.single.isUploaded, isTrue);

        server.storageQuota = 8;
        await add(photo, 4);
        expect(d.account.storageFull, isNull);
      },
    );

    test('a refusal that is not about room says nothing', () async {
      server.storageQuota = 1 << 20;
      await add(video, 1);
      expect(server.blobs, isNotEmpty);
      expect(d.account.storageFull, isNull);
    });
  });

  test('Pro bought here brings back the spaces sync was holding', () async {
    final d = Device(server);
    final billingApi = FakeBillingApi()..answer = afterTrial;
    d.account.billing = Billing(
      session: d.account,
      userId: () => d.account.user?.id,
      token: () => d.account.token,
      api: (_) => billingApi,
      store: FakePurchaseStore(),
    );
    await d.boot();
    await d.account.signIn(email: 'a@b.co', password: 'x');
    await d.account.createPassphrase('a good passphrase');
    final sync = d.account.sync!;
    d.notes.create(body: 'Written on Free');
    server.needsPro.add(server.personal('user-1').id);
    await sync.syncNow();
    await settle(server);
    expect(sync.personalNeedsPro, isTrue);

    // Nothing announces it on the socket here: billing is what notices.
    server.needsPro.clear();
    billingApi.answer = () => entitlementsFor(pro: true);
    await d.account.billing!.refresh();
    await settle(server);

    expect(sync.personalNeedsPro, isFalse);
    expect(d.notes.notes.single.isDirty, isFalse);
    d.dispose();
  });

  test('a place that comes free with nothing said on the socket brings the '
      'notes back once billing says so', () async {
    Entitlements answer({required bool waiting}) => Entitlements.fromJson({
      ...entitlementsFor(pro: true).toJson(),
      'devices': {
        'places': 3,
        'extraPlaces': 0,
        'used': 3,
        'waiting': waiting,
        'canAdd': true,
      },
    });
    final d = Device(server);
    final billingApi = FakeBillingApi()..answer = () => answer(waiting: true);
    d.account.billing = Billing(
      session: d.account,
      userId: () => d.account.user?.id,
      token: () => d.account.token,
      api: (_) => billingApi,
      store: FakePurchaseStore(),
    );
    await d.boot();
    await d.account.signIn(email: 'a@b.co', password: 'x');
    await d.account.createPassphrase('a good passphrase');
    final sync = d.account.sync!;
    d.notes.create(body: 'Written while waiting');
    server.holdCode = deviceWaitingCode;
    server.needsPro.add(server.personal('user-1').id);
    await sync.syncNow();
    await settle(server);
    await d.account.billing!.refresh();
    await settle(server);
    expect(sync.waitingForPlace, isTrue);
    expect(d.notes.notes.single.isDirty, isTrue);

    // Bought in the store here, or freed while the socket was down: only
    // billing's answer says so.
    server.needsPro.clear();
    billingApi.answer = () => answer(waiting: false);
    await d.account.billing!.refresh();
    await settle(server);

    expect(sync.waitingForPlace, isFalse);
    expect(d.notes.notes.single.isDirty, isFalse);
    d.dispose();
  });

  test('a second device is locked until the passphrase arrives', () async {
    final first = Device(server);
    await first.boot();
    await first.account.signIn(email: 'a@b.co', password: 'x');
    await first.account.createPassphrase('a good passphrase');
    first.notes.create(body: 'Written on the first device');
    await first.account.sync!.syncNow();
    await until(() => server.rows.isNotEmpty);
    first.dispose();

    final second = Device(server);
    await second.boot();
    await second.account.signIn(email: 'a@b.co', password: 'x');
    expect(second.account.state, AccountState.locked);

    expect(await second.account.unlock('not the passphrase'), isFalse);
    expect(second.account.state, AccountState.locked);

    expect(await second.account.unlock('a good passphrase'), isTrue);
    expect(second.account.state, AccountState.ready);
    await until(
      () => second.notes.notes.isNotEmpty,
      reason: 'the note never came down',
    );
    expect(second.notes.notes.single.body, 'Written on the first device');
    second.dispose();
  });

  test('the recovery key opens a device when the passphrase is gone', () async {
    final first = Device(server);
    await first.boot();
    await first.account.signIn(email: 'a@b.co', password: 'x');
    final recovery = await first.account.createPassphrase('forgotten already');
    first.notes.create(body: 'Still reachable');
    await first.account.sync!.syncNow();
    await until(() => server.rows.isNotEmpty);
    first.dispose();

    final second = Device(server);
    await second.boot();
    await second.account.signIn(email: 'a@b.co', password: 'x');

    expect(await second.account.unlockWithRecoveryKey('nonsense'), isFalse);
    expect(
      await second.account.unlockWithRecoveryKey(recovery!.formatted),
      isTrue,
    );
    await until(
      () => second.notes.notes.isNotEmpty,
      reason: 'the note never came down',
    );
    expect(second.notes.notes.single.body, 'Still reachable');
    second.dispose();
  });

  test('a device that has unlocked once does not ask again', () async {
    final d = Device(server);
    await d.boot();
    await d.account.signIn(email: 'a@b.co', password: 'x');
    await d.account.createPassphrase('a good passphrase');
    d.dispose();

    // Same storage and keystore, new process.
    final syncState = SyncState(d.store);
    final restarted = Account(
      auth: d.auth,
      syncApi: (_) => FakeApi(server),
      keys: d.keys,
      notes: d.notes,
      state: syncState,
      store: d.store,
      tags: TagStore(d.store),
      tasks: TaskLibrary(
        notes: d.notes,
        store: d.store,
        state: syncState,
        storage: MemoryDocStorage(),
      ),
    );
    await restarted.restore();

    expect(restarted.state, AccountState.ready, reason: 'the key was cached');
    restarted.dispose();
  });

  test('an expired session signs out but keeps the notes', () async {
    final d = Device(server);
    await d.boot();
    await d.account.signIn(email: 'a@b.co', password: 'x');
    await d.account.createPassphrase('a good passphrase');
    d.notes.create(body: 'Mine');
    d.dispose();

    d.auth.sessionValid = false;
    final syncState = SyncState(d.store);
    final restarted = Account(
      auth: d.auth,
      syncApi: (_) => FakeApi(server),
      keys: d.keys,
      notes: d.notes,
      state: syncState,
      store: d.store,
      tags: TagStore(d.store),
      tasks: TaskLibrary(
        notes: d.notes,
        store: d.store,
        state: syncState,
        storage: MemoryDocStorage(),
      ),
    );
    await restarted.restore();

    expect(restarted.state, AccountState.signedOut);
    expect(d.notes.notes, hasLength(1), reason: 'a session is not the notes');
    restarted.dispose();
  });

  test('a launch with no network stays signed in', () async {
    // The one that made an update look like a sign-out. Restoring asked the
    // server who the token belonged to, read every failure as "revoked", and
    // deleted the master key — so an app relaunched by its own installer, or
    // started at login before the network was up, came back signed out and
    // asking for a passphrase.
    final d = Device(server);
    await d.boot();
    await d.account.signIn(email: 'a@b.co', password: 'x');
    await d.account.createPassphrase('a good passphrase');
    d.notes.create(body: 'Mine');
    d.dispose();

    d.auth.reachable = false;
    final syncState = SyncState(d.store);
    final restarted = Account(
      auth: d.auth,
      syncApi: (_) => FakeApi(server),
      keys: d.keys,
      notes: d.notes,
      state: syncState,
      store: d.store,
      tags: TagStore(d.store),
      tasks: TaskLibrary(
        notes: d.notes,
        store: d.store,
        state: syncState,
        storage: MemoryDocStorage(),
      ),
    );
    await restarted.restore();

    expect(restarted.state, AccountState.ready);
    expect(
      restarted.user?.email,
      d.auth.email,
      reason: 'and knows whose device it is',
    );
    expect(await d.keys.readMasterKey(), isNotNull, reason: 'nothing revoked');
    restarted.dispose();
  });

  group('a session the server ended', () {
    Account relaunch(Device d, {AuthApi? auth}) {
      final syncState = SyncState(d.store);
      return Account(
        auth: auth ?? d.auth,
        syncApi: (_) => FakeApi(server),
        keys: d.keys,
        notes: d.notes,
        state: syncState,
        store: d.store,
        tags: TagStore(d.store),
        tasks: TaskLibrary(
          notes: d.notes,
          store: d.store,
          state: syncState,
          storage: MemoryDocStorage(),
        ),
      );
    }

    Future<Device> endedSession() async {
      final d = Device(server);
      await d.boot();
      await d.account.signIn(email: 'a@b.co', password: 'x');
      await d.account.createPassphrase('a good passphrase');
      d.notes.create(body: 'Mine');
      d.dispose();
      d.auth.sessionValid = false;
      return d;
    }

    test('drops the session and the key, says why, keeps the notes', () async {
      final d = await endedSession();
      final restarted = relaunch(d);
      await restarted.restore();

      expect(restarted.state, AccountState.signedOut);
      expect(restarted.signedOutReason, Account.sessionEndedReason);
      expect(await d.keys.readToken(), isNull);
      expect(await d.keys.readMasterKey(), isNull);
      expect(d.notes.notes, hasLength(1));
      restarted.dispose();

      final again = relaunch(d);
      await again.restore();
      expect(
        again.signedOutReason,
        Account.sessionEndedReason,
        reason: 'the reason stands on the next launch too',
      );
      again.dispose();
    });

    test(
      'signing back in asks for the passphrase and keeps the notes',
      () async {
        final d = await endedSession();
        final restarted = relaunch(d);
        await restarted.restore();

        d.auth.sessionValid = true;
        await restarted.signIn(email: 'a@b.co', password: 'x');

        expect(restarted.state, AccountState.locked);
        expect(restarted.signedOutReason, isNull);
        expect(await restarted.unlock('a good passphrase'), isTrue);
        expect(restarted.state, AccountState.ready);
        expect(d.notes.notes, hasLength(1));
        restarted.dispose();
      },
    );

    test('one no is asked again before anything is wiped', () async {
      final d = await endedSession();
      d.auth
        ..sessionValid = true
        ..spuriousRejections = 1;
      final restarted = relaunch(d);
      await restarted.restore();

      expect(d.auth.sessionChecks, 2);
      expect(restarted.state, AccountState.ready);
      expect(await d.keys.readMasterKey(), isNotNull);
      restarted.dispose();
    });

    test('a 401 that is not the server keeps everything', () async {
      final d = await endedSession();
      for (final body in ['<html>Sign in to the Wi-Fi</html>', '{"x":1}']) {
        final restarted = relaunch(
          d,
          auth: HttpAuthApi(
            baseUrl: Uri.parse('https://sync.test/'),
            client: MockClient((_) async => http.Response(body, 401)),
          ),
        );
        await restarted.restore();

        expect(restarted.state, AccountState.ready, reason: body);
        expect(restarted.signedOutReason, isNull);
        expect(await d.keys.readToken(), isNotNull);
        expect(await d.keys.readMasterKey(), isNotNull);
        restarted.dispose();
      }
    });

    test('another account signing in starts without the key', () async {
      final d = await endedSession();
      final restarted = relaunch(d);
      await restarted.restore();

      d.auth
        ..sessionValid = true
        ..id = 'someone-else'
        ..email = 'other@b.co';
      await restarted.signIn(email: 'other@b.co', password: 'x');

      expect(await d.keys.readMasterKey(), isNull);
      expect(restarted.state, AccountState.needsAccountDecision);
      expect(d.notes.notes, hasLength(1), reason: 'the notes are not dropped');
      restarted.dispose();
    });

    test('signing out after it still drops the key', () async {
      final d = await endedSession();
      final restarted = relaunch(d);
      await restarted.restore();

      await restarted.signOut();

      expect(await d.keys.readMasterKey(), isNull);
      expect(restarted.signedOutReason, isNull);
      restarted.dispose();
    });
  });

  group('a 401 during sync', () {
    Future<Device> ready() async {
      final d = Device(server);
      await d.boot();
      await d.account.signIn(email: 'a@b.co', password: 'x');
      await d.account.createPassphrase('a good passphrase');
      return d;
    }

    test('signs out once the server confirms the session is gone', () async {
      final d = await ready();
      d.notes.create(body: 'Kept');
      d.auth.sessionValid = false;
      server.failNext = const SyncAuthException('session rejected');

      await d.account.sync!.syncNow();
      await pumpEventQueue();

      expect(d.account.state, AccountState.signedOut);
      expect(d.account.signedOutReason, Account.sessionEndedReason);
      expect(await d.keys.readMasterKey(), isNull);
      expect(d.notes.notes, hasLength(1));

      d.auth.sessionValid = true;
      await d.account.signIn(email: 'a@b.co', password: 'x');
      expect(
        d.account.state,
        AccountState.locked,
        reason: 'a revoked device needs the passphrase as well',
      );
      d.dispose();
    });

    test('stays signed in when the server says the session is fine', () async {
      final d = await ready();
      server.failNext = const SyncAuthException('session rejected');

      await d.account.sync!.syncNow();
      await pumpEventQueue();

      expect(d.auth.sessionChecks, greaterThan(0));
      expect(d.account.state, AccountState.ready);
      expect(await d.keys.readToken(), isNotNull);

      await d.account.sync!.syncNow();
      expect(d.account.sync!.status, SyncStatus.idle, reason: 'and resumes');
      d.dispose();
    });

    test('stays signed in when the server cannot be asked', () async {
      final d = await ready();
      d.auth.reachable = false;
      server.failNext = const SyncAuthException('session rejected');

      await d.account.sync!.syncNow();
      await pumpEventQueue();

      expect(d.account.state, AccountState.ready);
      d.dispose();
    });
  });

  test('signing out other devices keeps this one signed in', () async {
    final d = Device(server);
    await d.boot();
    await d.account.signIn(email: 'a@b.co', password: 'x');
    await d.account.createPassphrase('a good passphrase');

    expect(await d.account.signOutOtherDevices(), SignOutElsewhere.done);
    expect(d.auth.revokeOthersCalls, 1);
    expect(d.account.state, AccountState.ready);

    d.auth.reachable = false;
    expect(await d.account.signOutOtherDevices(), SignOutElsewhere.failed);
    expect(d.account.state, AccountState.ready);

    d.auth
      ..reachable = true
      ..sessionValid = false;
    expect(
      await d.account.signOutOtherDevices(),
      SignOutElsewhere.sessionEnded,
    );
    await pumpEventQueue();
    expect(d.account.state, AccountState.signedOut);
    expect(d.account.signedOutReason, Account.sessionEndedReason);
    d.dispose();
  });

  group('signing out one other device', () {
    final now = DateTime.now();
    SyncDevice device(String id, {bool current = false}) =>
        SyncDevice(id: id, name: id, lastSeenAt: now, current: current);

    Future<Device> ready() async {
      final d = Device(server);
      await d.boot();
      await d.account.signIn(email: 'a@b.co', password: 'x');
      await d.account.createPassphrase('a good passphrase');
      server.deviceLists[d.account.user!.id] = [
        device('mine', current: true),
        device('phone'),
        device('laptop'),
      ];
      return d;
    }

    test('ends that one, and the list no longer has it', () async {
      final d = await ready();
      expect(
        await d.account.signOutDevice(device('phone')),
        SignOutElsewhere.done,
      );
      expect(server.calls, contains('signOutDevice:phone'));
      expect(
        [for (final x in (await d.account.devices())!) x.id],
        ['mine', 'laptop'],
      );
      expect(d.account.state, AccountState.ready);
      d.dispose();
    });

    test('one already signed out is done, not an error', () async {
      final d = await ready();
      expect(
        await d.account.signOutDevice(device('gone')),
        SignOutElsewhere.done,
      );
      d.dispose();
    });

    test(
      'offline or refused for another reason fails, and ends nothing',
      () async {
        final d = await ready();
        server.failNext = const SyncTransientException('down', offline: true);
        expect(
          await d.account.signOutDevice(device('phone')),
          SignOutElsewhere.failed,
        );
        server.failNext = const SyncRefusedException(
          404,
          'server returned 404',
          {},
        );
        expect(
          await d.account.signOutDevice(device('phone')),
          SignOutElsewhere.failed,
        );
        expect(server.deviceLists[d.account.user!.id], hasLength(3));
        expect(d.account.state, AccountState.ready);
        d.dispose();
      },
    );

    test(
      'never asks for this device, or for one from a server that cannot',
      () async {
        final d = await ready();
        server.calls.clear();
        expect(
          await d.account.signOutDevice(device('mine', current: true)),
          SignOutElsewhere.failed,
        );
        expect(
          await d.account.signOutDevice(
            SyncDevice(name: 'Old', lastSeenAt: now),
          ),
          SignOutElsewhere.failed,
        );
        expect(
          server.calls.where((c) => c.startsWith('signOutDevice')),
          isEmpty,
        );
        d.dispose();
      },
    );

    test("this device's own session having ended signs it out", () async {
      final d = await ready();
      server.failNext = const SyncAuthException('session rejected');
      d.auth.sessionValid = false;
      expect(
        await d.account.signOutDevice(device('phone')),
        SignOutElsewhere.sessionEnded,
      );
      await pumpEventQueue();
      expect(d.account.state, AccountState.signedOut);
      expect(d.account.signedOutReason, Account.sessionEndedReason);
      d.dispose();
    });
  });

  test('signing out drops the key but never the notes', () async {
    final d = Device(server);
    await d.boot();
    await d.account.signIn(email: 'a@b.co', password: 'x');
    await d.account.createPassphrase('a good passphrase');
    d.notes.create(body: 'Kept');

    await d.account.signOut();

    expect(d.account.state, AccountState.signedOut);
    expect(d.notes.notes, hasLength(1));
    expect(await d.keys.readMasterKey(), isNull);
    expect(await d.keys.readToken(), isNull);
    expect(d.auth.signOutCalls, 1);
    d.dispose();
  });

  test('signing in as somebody else asks before touching the notes', () async {
    final d = Device(server);
    await d.boot();
    await d.account.signIn(email: 'a@b.co', password: 'x');
    await d.account.createPassphrase('a good passphrase');
    d.notes.create(body: 'Belongs to the first person');
    await d.account.signOut();

    // A different account, on a device that still holds the first one's notes.
    d.auth.id = 'user-2';
    d.auth.email = 'someone-else@example.com';
    await d.account.signIn(email: 'c@d.co', password: 'y');

    expect(d.account.state, AccountState.needsAccountDecision);
    expect(d.notes.notes, hasLength(1), reason: 'nothing decided quietly');

    await d.account.resolveAccountSwitch(keepLocalNotes: false);
    expect(d.notes.notes, isEmpty);
    d.dispose();
  });

  test('deleting the account clears the session and keeps the notes', () async {
    final d = Device(server);
    await d.boot();
    await d.account.signIn(email: 'a@b.co', password: 'x');
    await d.account.createPassphrase('a good passphrase');
    d.notes.create(body: 'Written before closing the account');
    await d.account.sync!.syncNow();
    await until(() => server.rows.isNotEmpty);

    final ok = await d.account.deleteAccount('someone@example.com');

    expect(ok, isTrue);
    expect(server.deleted, isTrue);
    expect(d.account.state, AccountState.signedOut);
    expect(await d.keys.readToken(), isNull, reason: 'the session is gone');
    // A closed account is not a request to erase what the person wrote, which
    // is the same promise sign-out makes.
    expect(d.notes.notes.single.body, 'Written before closing the account');
    d.dispose();
  });

  test('a mistyped address is refused and the account survives', () async {
    final d = Device(server);
    await d.boot();
    await d.account.signIn(email: 'a@b.co', password: 'x');
    await d.account.createPassphrase('a good passphrase');

    final ok = await d.account.deleteAccount('not-the-address@example.com');

    expect(ok, isFalse);
    expect(server.deleted, isFalse);
    expect(d.account.state, AccountState.ready, reason: 'still signed in');
    expect(await d.keys.readToken(), isNotNull);
    expect(d.account.lastError, isNotNull);
    d.dispose();
  });

  test('the address is matched without case or padding mattering', () async {
    final d = Device(server);
    await d.boot();
    await d.account.signIn(email: 'a@b.co', password: 'x');
    await d.account.createPassphrase('a good passphrase');

    expect(await d.account.deleteAccount('  SomeOne@Example.COM '), isTrue);
    d.dispose();
  });

  test('a locked device can still delete the account', () async {
    final first = Device(server);
    await first.boot();
    await first.account.signIn(email: 'a@b.co', password: 'x');
    await first.account.createPassphrase('a good passphrase');
    first.notes.create(body: 'Sealed with a passphrase nobody remembers');
    await first.account.sync!.syncNow();
    await until(() => server.rows.isNotEmpty);
    first.dispose();

    final second = Device(server);
    await second.boot();
    await second.account.signIn(email: 'a@b.co', password: 'x');
    expect(second.account.state, AccountState.locked);

    // The whole point: this is the one person with no other move to make, and
    // a delete gated on the key they have lost would be no delete at all.
    expect(await second.account.deleteAccount('someone@example.com'), isTrue);
    expect(second.account.state, AccountState.signedOut);
    expect(server.deleted, isTrue);
    second.dispose();
  });

  group('the welcome note is for somebody starting', () {
    List<Note> welcomes(Iterable<Note> notes) =>
        notes.where(Onboarding.isUntouchedWelcome).toList();

    /// The first launch on a new install, before anybody signs in.
    Future<Note> firstLaunch(Device d) async {
      await d.boot();
      final welcome = Onboarding(d.store).seedWelcomeNote(d.notes);
      expect(welcome, isNotNull);
      return welcome!;
    }

    /// Somebody new: their first device, their welcome note, one note of
    /// their own, all on the server.
    Future<Note> newAccount() async {
      final first = Device(server);
      final welcome = await firstLaunch(first);
      await first.account.signIn(email: 'a@b.co', password: 'x');
      await first.account.createPassphrase('a good passphrase');
      final own = first.notes.create(body: 'Written on the first device');
      await first.account.sync!.syncNow();
      await until(
        () =>
            server.rows.containsKey(welcome.id) &&
            server.rows.containsKey(own.id),
        reason: 'the first device never sent its notes',
      );
      first.dispose();
      return welcome;
    }

    test('a new account keeps its welcome note and sends it up', () async {
      final welcome = await newAccount();

      expect(server.rows[welcome.id]!.isTombstone, isFalse);
    });

    test('a second device signed in by email code drops its own copy '
        'and never sends it', () async {
      final first = await newAccount();

      final second = Device(server);
      final own = await firstLaunch(second);
      await second.account.sendCode('a@b.co');
      await second.account.signInWithCode(email: 'a@b.co', code: '123456');
      expect(await second.account.unlock('a good passphrase'), isTrue);
      await until(
        () => second.notes.notes.any(
          (note) => note.body == 'Written on the first device',
        ),
        reason: 'the account never came down',
      );
      await settle(server);

      expect(second.notes.byId(own.id), isNull);
      expect(welcomes(second.notes.notes).map((note) => note.id), [first.id]);
      expect(second.notes.trashedNotes, isEmpty);
      expect(server.rows.keys, isNot(contains(own.id)));
      second.dispose();
    });

    test(
      'a copy typed into before signing in is theirs, and goes up',
      () async {
        await newAccount();

        final second = Device(server);
        final own = await firstLaunch(second);
        second.notes.updateBody(own.id, '${own.body}My own line');
        await second.account.signIn(email: 'a@b.co', password: 'x');
        expect(await second.account.unlock('a good passphrase'), isTrue);
        await until(
          () => server.rows.containsKey(own.id),
          reason: 'the edited note never went up',
        );

        expect(second.notes.byId(own.id)!.body, endsWith('My own line'));
        second.dispose();
      },
    );
  });

  group('extra welcome notes from older builds', () {
    Future<Device> signedIn({bool first = false}) async {
      final d = Device(server);
      await d.boot();
      await d.account.signIn(email: 'a@b.co', password: 'x');
      if (first) {
        await d.account.createPassphrase('a good passphrase');
      } else {
        expect(await d.account.unlock('a good passphrase'), isTrue);
      }
      return d;
    }

    int logged() =>
        server.spaces.keys.fold(0, (sum, id) => sum + server.opSeqOf(id));

    /// Sends what [d] wrote and waits for the server to have logged it.
    Future<void> sent(Device d) async {
      final before = logged();
      await d.account.sync!.syncNow();
      await until(
        () => logged() > before,
        reason: 'the server never logged it',
      );
      await settle(server);
    }

    /// A copy on the server as a build from before KAP-853 left it: made on
    /// the device, sent up whole, and never touched since.
    Future<Note> oldCopy(Device d, {String body = welcomeNoteBody}) async {
      final note = d.notes.create(body: 'draft');
      await sent(d);
      d.notes.updateBody(note.id, body);
      await sent(d);
      return d.notes.byId(note.id)!;
    }

    /// Copies from [count] devices, each signed in, sent up, and gone.
    Future<List<Note>> copiesFrom(int count) async {
      final copies = <Note>[];
      for (var i = 0; i < count; i++) {
        final d = await signedIn(first: i == 0);
        copies.add(await oldCopy(d));
        d.dispose();
      }
      return copies;
    }

    List<Note> untouched(Device d) =>
        d.notes.notes.where(Onboarding.isUntouchedWelcome).toList();

    Note oldestOf(List<Note> copies) =>
        (List.of(copies)..sort((a, b) {
              final made = a.createdAt.compareTo(b.createdAt);
              return made != 0 ? made : a.id.compareTo(b.id);
            }))
            .first;

    Future<void> tidied(Device d, int copies) => until(
      () =>
          d.notes.trashedNotes.length == copies - 1 && untouched(d).length == 1,
      reason: 'the copies were never tidied',
    );

    test('one copy stays as it is', () async {
      final copy = (await copiesFrom(1)).single;
      final d = await signedIn();
      await until(() => untouched(d).isNotEmpty);
      await settle(server);

      expect(untouched(d).map((note) => note.id), [copy.id]);
      expect(d.notes.trashedNotes, isEmpty);
      expect(d.store.data['sync.v1'], containsPair('welcomesTidied', true));
      d.dispose();
    });

    test('copies from several devices: all but the oldest go to '
        'Recently deleted, on every device', () async {
      final copies = await copiesFrom(3);
      final keep = oldestOf(copies);
      final d = await signedIn();
      await tidied(d, 3);
      await settle(server);

      expect(untouched(d).single.id, keep.id);
      expect(
        d.notes.trashedNotes.map((note) => note.id).toSet(),
        copies.map((note) => note.id).toSet()..remove(keep.id),
      );

      final other = await signedIn();
      await until(
        () => other.notes.trashedNotes.length == 2,
        reason: 'the tidy never reached another device',
      );
      expect(untouched(other).single.id, keep.id);
      d.dispose();
      other.dispose();
    });

    test('a copy somebody typed into is theirs and stays', () async {
      final copies = await copiesFrom(2);
      final writer = await signedIn();
      final edited = await oldCopy(writer, body: '${welcomeNoteBody}Mine');
      writer.dispose();
      final d = await signedIn();
      await tidied(d, 2);
      await settle(server);

      expect(untouched(d).single.id, oldestOf(copies).id);
      expect(d.notes.byId(edited.id)!.body, endsWith('Mine'));
      expect(d.notes.trashedNotes, hasLength(1));
      d.dispose();
    });

    test('a copy typed into is kept even when its edit is read last', () async {
      final kept = (await copiesFrom(1)).single;
      final writer = await signedIn();
      final edited = await oldCopy(writer);
      writer.notes.updateBody(edited.id, '${welcomeNoteBody}Mine');
      await sent(writer);
      writer.dispose();

      // One item a page: partway through, both copies still read as the
      // welcome note, and only the last page says one is somebody's.
      server.pageSize = 1;
      final d = await signedIn();
      await until(
        () => d.notes.byId(edited.id)?.body.endsWith('Mine') ?? false,
        reason: 'the edit never came down',
      );
      await settle(server);

      expect(untouched(d).single.id, kept.id);
      expect(d.notes.trashedNotes, isEmpty);
      d.dispose();
    });

    test('two devices tidying at once keep the same copy', () async {
      final copies = await copiesFrom(3);
      final keep = oldestOf(copies);
      final one = Device(server);
      final two = Device(server);
      await Future.wait([one.boot(), two.boot()]);
      await Future.wait([
        one.account.signIn(email: 'a@b.co', password: 'x'),
        two.account.signIn(email: 'a@b.co', password: 'x'),
      ]);
      await Future.wait([
        one.account.unlock('a good passphrase'),
        two.account.unlock('a good passphrase'),
      ]);
      await Future.wait([tidied(one, 3), tidied(two, 3)]);
      await Future.wait([
        one.account.sync!.syncNow(),
        two.account.sync!.syncNow(),
      ]);
      await settle(server);

      for (final d in [one, two]) {
        expect(untouched(d).single.id, keep.id);
        expect(d.notes.trashedNotes, hasLength(2));
      }
      one.dispose();
      two.dispose();
    });

    test('runs once: a copy put back stays put back', () async {
      await copiesFrom(2);
      final d = await signedIn();
      await tidied(d, 2);
      final trashed = d.notes.trashedNotes.single;

      d.notes.putBackAll([trashed.id]);
      await d.account.sync!.syncNow();
      await settle(server);

      expect(untouched(d), hasLength(2));
      d.dispose();
    });

    test('a copy an older build sends later goes too', () async {
      final copies = await copiesFrom(1);
      final d = await signedIn();
      await until(() => untouched(d).isNotEmpty);
      await settle(server);
      expect(d.notes.trashedNotes, isEmpty);

      final late = await signedIn();
      final added = await oldCopy(late);
      late.dispose();
      await until(
        () => d.notes.trashedNotes.isNotEmpty,
        reason: 'the late copy was never tidied',
      );

      final keep = oldestOf([copies.single, added]);
      expect(untouched(d).single.id, keep.id);
      d.dispose();
    });

    test('signed out, nothing is tidied', () async {
      final d = Device(server);
      await d.boot();
      d.notes.create(body: welcomeNoteBody);
      d.notes.create(body: welcomeNoteBody);
      await settle(server);

      expect(untouched(d), hasLength(2));
      expect(d.notes.trashedNotes, isEmpty);
      d.dispose();
    });
  });
}
