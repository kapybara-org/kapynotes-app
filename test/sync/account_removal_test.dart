import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/open_router.dart';
import 'package:kapy_notes/data/blob_store.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/tags.dart';
import 'package:kapy_notes/data/task_library.dart';
import 'package:kapy_notes/sync/account.dart';
import 'package:kapy_notes/sync/account_removal.dart';
import 'package:kapy_notes/sync/auth_api.dart';
import 'package:kapy_notes/sync/doc_store.dart';
import 'package:kapy_notes/sync/key_bundle.dart';
import 'package:kapy_notes/sync/key_store.dart';
import 'package:kapy_notes/sync/sync_api.dart';
import 'package:kapy_notes/sync/sync_state.dart';
import 'package:kapy_notes/ui/hidden_notes_gate.dart';

import 'fake_server.dart';

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'removal-test.json');
  @override
  Future<void> load() async {}
  @override
  Future<void> flush() async {}
  @override
  void put(String key, Object? value) => data[key] = value;
}

/// One device with real folders for its files and two keychains, the way
/// an iPhone keeps the Hidden Notes PIN apart from the session.
class _Device {
  _Device(this.server, this.root) {
    support = Directory('${root.path}/support')..createSync();
    temporary = Directory('${root.path}/tmp')..createSync();
    blobs = BlobStore(directory: Directory('${support.path}/images'));
    notes = NotesStore(store, blobs: blobs);
    keys = KeyStore(secrets);
    removal = AccountRemoval(
      store: store,
      secrets: {
        secrets: AccountRemoval.defaultEntries,
        hiddenSecrets: AccountRemoval.hiddenNotesEntries,
      },
      support: () async => support,
      temporary: () async => temporary,
    );
    account = _open();
  }

  final FakeServer server;
  final Directory root;
  final auth = FakeAuth();
  final store = _MemoryStore();
  final secrets = InMemorySecureStore();
  final hiddenSecrets = InMemorySecureStore();
  late final Directory support;
  late final Directory temporary;
  late final BlobStore blobs;
  late final NotesStore notes;
  late final KeyStore keys;
  late final AccountRemoval removal;
  late Account account;
  bool dataRemoved = false;

  Account _open() {
    final state = SyncState(store);
    return Account(
      auth: auth,
      syncApi: (_) =>
          FakeApi(server, userId: auth.id)
            ..keyGeneration = () => state.keyGeneration,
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
      removal: removal,
    )..onDataRemoved = () async => dataRemoved = true;
  }

  /// The app started again on the same storage.
  Future<void> relaunch() async {
    account.dispose();
    account = _open();
    await account.restore();
  }

  Future<void> boot() async {
    await notes.load();
    await account.restore();
  }

  void dispose() => account.dispose();
}

void main() {
  late FakeServer server;
  late Directory root;
  late _Device first;
  late _Device phone;
  final retry = Account.endedRetryAfter;

  setUp(() async {
    server = FakeServer();
    root = await Directory.systemTemp.createTemp('kapy-removal');
    addTearDown(() => root.delete(recursive: true));
    addTearDown(() => Account.endedRetryAfter = retry);

    first = _Device(server, await Directory('${root.path}/first').create());
    addTearDown(first.dispose);
    await first.boot();
    await first.account.signIn(email: 'a@b.co', password: 'x');
    await first.account.createPassphrase('a good passphrase');
    first.notes.create(body: 'Written on the computer');
    await first.account.sync!.syncNow();
    await until(() => server.rows.isNotEmpty);

    phone = _Device(server, await Directory('${root.path}/phone').create());
    addTearDown(phone.dispose);
    await phone.boot();
    await phone.account.signIn(email: 'a@b.co', password: 'x');
    expect(await phone.account.unlock('a good passphrase'), isTrue);
    await until(() => phone.notes.notes.isNotEmpty);
    await settle(server);
  });

  /// What the phone keeps for the account beyond its notes, and what it
  /// keeps as its own.
  Future<void> fillPhone() async {
    await phone.blobs.put(Uint8List.fromList(List.filled(64, 7)));
    File('${phone.support.path}/kapy-docs/note.json')
      ..createSync(recursive: true)
      ..writeAsStringSync('{}');
    File('${phone.support.path}/models/speech.bin')
      ..createSync(recursive: true)
      ..writeAsStringSync('weights');
    File('${phone.temporary.path}/kapy-files/plan.pdf')
      ..createSync(recursive: true)
      ..writeAsStringSync('pdf');
    File(
      '${phone.temporary.path}/kapy-decode-1234',
    ).writeAsStringSync('frames');
    File('${phone.temporary.path}/another-app.tmp').writeAsStringSync('x');
    phone.store
      ..put('theme.v1', 'dark')
      ..put('kapyAi.chats.v1', ['a chat about the notes'])
      ..put('drafts.v1', {'n1': 'half a thought'});
    await phone.secrets.write(OpenRouterAccount.keyEntry, 'sk-person');
    await phone.secrets.write('mcp.clients.v1', '[]');
    await phone.hiddenSecrets.write(
      DefaultHiddenNotesGate.credentialKey,
      'pin',
    );
    await phone.hiddenSecrets.write('kapynotes.hiddenNotesAttempts', '2');
  }

  /// The other device ends the phone's session, the way the server would
  /// answer the phone's next request.
  Future<void> signedOutFromElsewhere(SignedOutAnswer answer) async {
    phone.auth
      ..sessionValid = false
      ..signedOutAnswer = answer;
    server.failNext = const SyncAuthException('session rejected');
    await phone.account.sync!.syncNow();
    await until(() => phone.account.state == AccountState.signedOut);
    await pumpEventQueue();
  }

  test('the other device asks for it in the sign-out', () async {
    server.deviceLists[first.auth.id] = [
      SyncDevice(lastSeenAt: DateTime.now(), current: true),
      SyncDevice(id: 'phone', name: 'Phone', lastSeenAt: DateTime.now()),
    ];
    final device = server.deviceLists[first.auth.id]!.last;

    expect(
      await first.account.signOutDevice(device, removeNotes: true),
      SignOutElsewhere.done,
    );
    expect(server.log.last.call, 'signOutDevice:phone:removeNotes');
  });

  test('everything kept for the account goes from this device, and nothing '
      'else', () async {
    await fillPhone();
    phone.notes.create(body: 'Never synced');
    final onServer = server.rows.length;
    final calls = server.log.length;

    await signedOutFromElsewhere(SignedOutAnswer.removeNotes);

    expect(phone.account.state, AccountState.signedOut);
    expect(phone.account.signedOutReason, Account.notesRemovedReason);
    expect(phone.dataRemoved, isTrue);
    expect(phone.notes.notes, isEmpty);
    expect(phone.auth.signedOutAsks, ['token-user-1']);

    expect(phone.store.data['kapyAi.chats.v1'], isNull);
    expect(phone.store.data['drafts.v1'], isNull);
    expect(phone.store.data['theme.v1'], 'dark', reason: "the device's own");
    expect(await phone.keys.readToken(), isNull);
    expect(await phone.keys.readMasterKey(), isNull);
    expect(await phone.secrets.read(OpenRouterAccount.keyEntry), isNull);
    expect(await phone.secrets.read('mcp.clients.v1'), isNull);
    expect(
      await phone.hiddenSecrets.read(DefaultHiddenNotesGate.credentialKey),
      isNull,
    );
    expect(
      await phone.hiddenSecrets.read('kapynotes.hiddenNotesAttempts'),
      isNull,
    );

    expect(Directory('${phone.support.path}/images').listSync(), isEmpty);
    expect(Directory('${phone.support.path}/kapy-docs').listSync(), isEmpty);
    expect(
      File('${phone.support.path}/models/speech.bin').existsSync(),
      isTrue,
    );
    expect(Directory('${phone.temporary.path}/kapy-files').listSync(), isEmpty);
    expect(
      File('${phone.temporary.path}/kapy-decode-1234').existsSync(),
      isFalse,
    );
    expect(
      File('${phone.temporary.path}/another-app.tmp').existsSync(),
      isTrue,
    );
    expect(await phone.removal.owed, isFalse);

    await settle(server);
    expect(server.rows.length, onServer, reason: 'nothing was deleted there');
    expect([
      for (final entry in server.log.skip(calls)) entry.call,
    ], isNot(contains('pushOps')));
    await first.account.sync!.syncNow();
    await settle(server);
    expect(first.notes.notes.single.body, 'Written on the computer');
  });

  test(
    'signing in again brings back every note that reached the account',
    () async {
      phone.notes.create(body: 'Written on the phone');
      await phone.account.sync!.syncNow();
      await settle(server);
      await signedOutFromElsewhere(SignedOutAnswer.removeNotes);
      expect(phone.notes.notes, isEmpty);

      phone.auth.sessionValid = true;
      await phone.account.signIn(email: 'a@b.co', password: 'x');
      expect(phone.account.signedOutReason, isNull);
      expect(phone.account.state, AccountState.locked);
      expect(await phone.account.unlock('a good passphrase'), isTrue);
      await until(() => phone.notes.notes.length == 2);
      expect(
        {for (final note in phone.notes.notes) note.body},
        {'Written on the computer', 'Written on the phone'},
      );

      await phone.relaunch();
      expect(phone.account.signedOutReason, isNull);
      expect(phone.store.data[AccountRemoval.signedOutRemovedKey], isNull);
    },
  );

  test('the reason still stands on the next launch', () async {
    await signedOutFromElsewhere(SignedOutAnswer.removeNotes);
    await phone.relaunch();
    expect(phone.account.state, AccountState.signedOut);
    expect(phone.account.signedOutReason, Account.notesRemovedReason);
  });

  test('only signed out keeps the notes, and asks no more', () async {
    await fillPhone();
    await signedOutFromElsewhere(SignedOutAnswer.signedOut);

    expect(phone.account.signedOutReason, Account.sessionEndedReason);
    expect(phone.notes.notes.single.body, 'Written on the computer');
    expect(phone.store.data['kapyAi.chats.v1'], isNotNull);
    expect(
      await phone.hiddenSecrets.read(DefaultHiddenNotesGate.credentialKey),
      'pin',
    );
    expect(phone.dataRemoved, isFalse);
    expect(await phone.keys.readEndedToken(), isNull);

    await phone.relaunch();
    expect(phone.auth.signedOutAsks, hasLength(1));
    expect(phone.notes.notes, hasLength(1));
  });

  test('offline, it signs out now and removes them once it hears', () async {
    Account.endedRetryAfter = const Duration(milliseconds: 20);
    await signedOutFromElsewhere(SignedOutAnswer.unreachable);

    expect(phone.account.signedOutReason, Account.sessionEndedReason);
    expect(phone.notes.notes, hasLength(1));
    expect(await phone.keys.readToken(), isNull);
    expect(await phone.keys.readEndedToken(), 'token-user-1');

    await until(() => phone.auth.signedOutAsks.length > 2);
    expect(phone.notes.notes, hasLength(1));

    phone.auth.signedOutAnswer = SignedOutAnswer.removeNotes;
    await until(() => phone.notes.notes.isEmpty);
    expect(phone.account.signedOutReason, Account.notesRemovedReason);
    expect(await phone.keys.readEndedToken(), isNull);
  });

  test('offline until the next launch, it asks then', () async {
    Account.endedRetryAfter = const Duration(hours: 1);
    await signedOutFromElsewhere(SignedOutAnswer.unreachable);
    expect(phone.notes.notes, hasLength(1));

    phone.auth.signedOutAnswer = SignedOutAnswer.removeNotes;
    await phone.relaunch();
    await until(() => phone.notes.notes.isEmpty);
    expect(phone.account.signedOutReason, Account.notesRemovedReason);
  });

  test('signing in before it hears lets the question go', () async {
    Account.endedRetryAfter = const Duration(milliseconds: 20);
    await signedOutFromElsewhere(SignedOutAnswer.unreachable);

    phone.auth
      ..sessionValid = true
      ..signedOutAnswer = SignedOutAnswer.removeNotes;
    await phone.account.signIn(email: 'a@b.co', password: 'x');
    expect(await phone.keys.readEndedToken(), isNull);
    final asked = phone.auth.signedOutAsks.length;
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(phone.auth.signedOutAsks, hasLength(asked));
    expect(phone.notes.notes, hasLength(1));
  });

  test('a removal the app stopped in the middle of finishes', () async {
    await fillPhone();
    File(
      '${phone.support.path}/${AccountRemoval.marker}',
    ).writeAsStringSync('1');
    expect(await phone.removal.owed, isTrue);

    await phone.removal.run();

    expect(await phone.removal.owed, isFalse);
    expect(phone.store.data['kapyAi.chats.v1'], isNull);
    expect(phone.store.data['theme.v1'], 'dark');
    expect(Directory('${phone.support.path}/images').listSync(), isEmpty);
  });

  test('the keychain entries named are the ones the app writes', () {
    expect(KeyStore.entries, everyElement(isIn(AccountRemoval.defaultEntries)));
    expect(AccountRemoval.defaultEntries, contains(OpenRouterAccount.keyEntry));
    expect(
      AccountRemoval.hiddenNotesEntries,
      contains(DefaultHiddenNotesGate.credentialKey),
    );
  });
}
