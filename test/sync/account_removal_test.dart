import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/ai/kapy_ai_controller.dart';
import 'package:kapy_notes/ai/kapy_chat_book.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/ai/open_router.dart';
import 'package:kapy_notes/ai/talk/kapy_talk.dart';
import 'package:kapy_notes/billing/billing.dart';
import 'package:kapy_notes/calc/engine.dart';
import 'package:kapy_notes/calendar/calendar_prefs.dart';
import 'package:kapy_notes/calendar/calendar_tokens.dart';
import 'package:kapy_notes/data/blob_store.dart';
import 'package:kapy_notes/data/check_in_prefs.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/tags.dart';
import 'package:kapy_notes/data/task_library.dart';
import 'package:kapy_notes/mcp/mcp_library.dart';
import 'package:kapy_notes/notify/day_call.dart';
import 'package:kapy_notes/notify/day_check_in.dart';
import 'package:kapy_notes/sync/account.dart';
import 'package:kapy_notes/sync/account_removal.dart';
import 'package:kapy_notes/sync/auth_api.dart';
import 'package:kapy_notes/sync/doc_store.dart';
import 'package:kapy_notes/sync/key_bundle.dart';
import 'package:kapy_notes/sync/key_store.dart';
import 'package:kapy_notes/sync/sync_api.dart';
import 'package:kapy_notes/sync/sync_state.dart';
import 'package:kapy_notes/ui/hidden_notes_gate.dart';

import '../ai/ai_fakes.dart' hide MemoryStore, settle;
import '../ai/talk/talk_fakes.dart';
import '../billing/billing_fakes.dart';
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

/// A keychain whose deletes can be held, like one the app is stopped in.
class _StallingSecureStore extends InMemorySecureStore {
  Completer<void>? stall;

  @override
  Future<void> delete(String key) async {
    await stall?.future;
    return super.delete(key);
  }
}

/// One device with real folders for its files and two keychains, the way
/// an iPhone keeps the Hidden Notes PIN apart from the session.
class _Device {
  _Device(this.server, this.root) {
    support = Directory('${root.path}/support')..createSync();
    temporary = Directory('${root.path}/tmp')..createSync();
    blobs = BlobStore(directory: Directory('${support.path}/images'));
    notes = NotesStore(store, blobs: blobs);
    chats = KapyChatBook(store);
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
  final secrets = _StallingSecureStore();
  final hiddenSecrets = InMemorySecureStore();
  late final Directory support;
  late final Directory temporary;
  late final BlobStore blobs;
  late final NotesStore notes;
  late final KapyChatBook chats;
  late TaskLibrary tasks;
  late final KeyStore keys;
  late final AccountRemoval removal;
  late Account account;
  bool dataRemoved = false;

  Account _open() {
    final state = SyncState(store);
    tasks = TaskLibrary(
      notes: notes,
      store: store,
      state: state,
      storage: MemoryDocStorage(),
    );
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
      tasks: tasks,
      chats: chats,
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
    File('${phone.support.path}/meetings/20261228T100000-0000aaaa/call.m4a')
      ..createSync(recursive: true)
      ..writeAsStringSync('sound');
    File(
      '${phone.support.path}/meeting-notes.json',
    ).writeAsStringSync('{"meetingNotes.waiting.v1": []}');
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
      ..put('drafts.v1', {'n1': 'half a thought'})
      ..put(CalendarPrefs.storeKey, {'device': true, 'meetingStart': true});
    await phone.secrets.write(OpenRouterAccount.keyEntry, 'sk-person');
    await phone.secrets.write(CalendarTokenStore.entry, '[{"kind":"google"}]');
    await phone.secrets.write('mcp.clients.v1', '[]');
    await phone.hiddenSecrets.write(
      DefaultHiddenNotesGate.credentialKey,
      'pin',
    );
    await phone.hiddenSecrets.write('kapynotes.hiddenNotesAttempts', '2');
    phone.chats.put(
      KapyChat(
        id: 'c1',
        title: 'Lisbon trip',
        createdAt: DateTime(2026, 12, 1),
        updatedAt: DateTime(2026, 12, 1),
        model: KapyModel.cloud,
        messages: const [],
      ),
    );
    await phone.tasks.load();
    phone.tasks.docs.create(phone.notes.notes.first.id, 'space');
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
    expect(phone.chats.chats, isEmpty);
    expect(phone.tasks.docs.records, isEmpty);
    expect(
      (SyncState(phone.store)..load()).accountId,
      isNull,
      reason: 'the next sign-in starts from the beginning',
    );
    expect(phone.store.data['theme.v1'], 'dark', reason: "the device's own");
    expect(await phone.keys.readToken(), isNull);
    expect(await phone.keys.readMasterKey(), isNull);
    expect(await phone.secrets.read(OpenRouterAccount.keyEntry), isNull);
    expect(await phone.secrets.read('mcp.clients.v1'), isNull);
    expect(
      await phone.secrets.read(CalendarTokenStore.entry),
      isNull,
      reason: 'a lost device shows nobody\'s events',
    );
    expect(phone.store.data[CalendarPrefs.storeKey], isNull);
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
      Directory('${phone.support.path}/meetings').listSync(),
      isEmpty,
      reason: 'the meetings recorded here, with their sound',
    );
    expect(
      File('${phone.support.path}/meeting-notes.json').existsSync(),
      isFalse,
    );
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
    expect(phone.chats.chats, hasLength(1));
    expect(phone.tasks.docs.get(phone.notes.notes.first.id), isNotNull);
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
    await until(
      () => phone.account.signedOutReason == Account.notesRemovedReason,
    );
    expect(phone.notes.notes, isEmpty);
    expect(await phone.keys.readEndedToken(), isNull);
  });

  test('offline until the next launch, it asks then', () async {
    Account.endedRetryAfter = const Duration(hours: 1);
    await signedOutFromElsewhere(SignedOutAnswer.unreachable);
    expect(phone.notes.notes, hasLength(1));

    phone.auth.signedOutAnswer = SignedOutAnswer.removeNotes;
    await phone.relaunch();
    await until(() => phone.dataRemoved);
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

  test('the removal is owed from the moment the server says so', () async {
    await fillPhone();
    final stall = phone.secrets.stall = Completer<void>();
    phone.auth
      ..sessionValid = false
      ..signedOutAnswer = SignedOutAnswer.removeNotes;
    server.failNext = const SyncAuthException('session rejected');
    await phone.account.sync!.syncNow();
    await until(() => phone.auth.signedOutAsks.isNotEmpty);
    await pumpEventQueue();

    // The server has said so once, and will not again: an app stopped here
    // must still finish the removal on its next launch.
    expect(await phone.removal.owed, isTrue);

    stall.complete();
    await until(() => phone.account.state == AccountState.signedOut);
    await pumpEventQueue();
    expect(await phone.removal.owed, isFalse);
    expect(phone.notes.notes, isEmpty);
  });

  test('heard later that it was only signed out, it asks no more', () async {
    Account.endedRetryAfter = const Duration(milliseconds: 20);
    await signedOutFromElsewhere(SignedOutAnswer.unreachable);
    phone.auth.signedOutAnswer = SignedOutAnswer.signedOut;
    await until(() => phone.auth.signedOutAsks.length >= 2);
    await Future<void>.delayed(const Duration(milliseconds: 80));

    expect(await phone.keys.readEndedToken(), isNull);
    expect(phone.auth.signedOutAsks, hasLength(2));
    expect(phone.notes.notes, hasLength(1));
  });

  test(
    'signed in again while the answer was on its way, it keeps the notes',
    () async {
      Account.endedRetryAfter = const Duration(hours: 1);
      await signedOutFromElsewhere(SignedOutAnswer.unreachable);
      final hold = phone.auth.signedOutHold = Completer<void>();
      phone.auth.signedOutAnswer = SignedOutAnswer.removeNotes;
      await phone.relaunch();
      await until(() => phone.auth.signedOutAsks.length == 2);

      phone.auth.sessionValid = true;
      await phone.account.signIn(email: 'a@b.co', password: 'x');
      hold.complete();
      await pumpEventQueue();

      expect(phone.account.state, isNot(AccountState.signedOut));
      expect(phone.notes.notes, hasLength(1));
      expect(phone.dataRemoved, isFalse);
    },
  );

  test('it tells the server once the removal is recorded here, and the '
      'server stops asking', () async {
    bool? owedWhenTold;
    phone.auth.onAcknowledge = () async {
      owedWhenTold = await phone.removal.owed;
    };
    await signedOutFromElsewhere(SignedOutAnswer.removeNotes);
    await until(() => phone.auth.acknowledged.isNotEmpty);

    expect(phone.auth.acknowledged, ['token-user-1']);
    expect(owedWhenTold, isTrue, reason: 'recorded before it was told');
    await pumpEventQueue();
    expect(await phone.keys.readRemovalAck(), isNull);
  });

  test('an acknowledgement that fails is tried again on its own, and never '
      'holds up the removal', () async {
    Account.endedRetryAfter = const Duration(milliseconds: 20);
    phone.auth.acknowledgeAnswer = false;
    await signedOutFromElsewhere(SignedOutAnswer.removeNotes);

    expect(phone.notes.notes, isEmpty);
    expect(phone.account.signedOutReason, Account.notesRemovedReason);
    await until(() => phone.auth.acknowledged.length > 2);
    expect(await phone.keys.readRemovalAck(), 'token-user-1');

    phone.auth.acknowledgeAnswer = true;
    final tries = phone.auth.acknowledged.length;
    await until(() => phone.auth.acknowledged.length > tries);
    await pumpEventQueue();
    expect(await phone.keys.readRemovalAck(), isNull);
    final after = phone.auth.acknowledged.length;
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(phone.auth.acknowledged, hasLength(after), reason: 'it stops');
  });

  test('an acknowledgement that throws is tried again too', () async {
    Account.endedRetryAfter = const Duration(milliseconds: 20);
    var calls = 0;
    phone.auth.onAcknowledge = () async {
      if (++calls == 1) throw const SocketException('offline');
    };
    await signedOutFromElsewhere(SignedOutAnswer.removeNotes);
    expect(phone.notes.notes, isEmpty);
    await until(() => calls >= 2);
    await pumpEventQueue();
    expect(await phone.keys.readRemovalAck(), isNull);
  });

  test(
    'not heard before the app stopped, it is told on the next launch',
    () async {
      Account.endedRetryAfter = const Duration(hours: 1);
      phone.auth.acknowledgeAnswer = false;
      await signedOutFromElsewhere(SignedOutAnswer.removeNotes);
      expect(phone.auth.acknowledged, hasLength(1));

      phone.auth.acknowledgeAnswer = true;
      await phone.relaunch();
      await until(() => phone.auth.acknowledged.length == 2);
      await pumpEventQueue();
      expect(await phone.keys.readRemovalAck(), isNull);
      expect(phone.account.signedOutReason, Account.notesRemovedReason);
    },
  );

  test('an app closed while it tells the server tries no more', () async {
    Account.endedRetryAfter = const Duration(milliseconds: 20);
    final told = Completer<void>();
    phone.auth
      ..acknowledgeAnswer = false
      ..onAcknowledge = () => told.future;
    await signedOutFromElsewhere(SignedOutAnswer.removeNotes);
    await until(() => phone.auth.acknowledged.isNotEmpty);

    phone.account.dispose();
    phone.account = phone._open();
    told.complete();
    await Future<void>.delayed(const Duration(milliseconds: 80));

    expect(phone.auth.acknowledged, hasLength(1));
    expect(await phone.keys.readRemovalAck(), 'token-user-1');
  });

  test('only signed out, it acknowledges nothing', () async {
    await signedOutFromElsewhere(SignedOutAnswer.signedOut);
    await phone.relaunch();
    await pumpEventQueue();
    expect(phone.auth.acknowledged, isEmpty);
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

  test('an evening call going on ends before anything else goes, and leaves '
      'its words only where the notes stay', () async {
    for (final (answer, left) in [
      (SignedOutAnswer.signedOut, ['I was offered a new job today.']),
      (SignedOutAnswer.removeNotes, const <String>[]),
    ]) {
      final billing = Billing(
        session: phone.account,
        userId: () => phone.account.user?.id,
        token: () => phone.account.token,
        api: (_) => FakeBillingApi()..answer = () => entitlementsFor(pro: true),
        store: FakePurchaseStore(supported: false),
      );
      final ai = KapyAiController(
        store: phone.store,
        notes: phone.notes,
        device: FakeDeviceModel(),
        billing: billing,
        token: () => phone.account.token,
        client: MockClient((_) async => http.Response('{}', 404)),
        secrets: InMemorySecureStore(),
        apiBaseUrl: Uri.parse('https://api.test/'),
        environment: const {},
        library: McpLibrary(notes: phone.notes, engine: CalcEngine.new),
        markdownNote: () => true,
        deviceId: () => 'phone-1',
        talkLanguage: () => 'en',
      );
      await pumpEventQueue();
      final connection = FakeConnection();
      final talk = ai.startTalk(
        FakeAudio(),
        opening: TalkOpening.day,
        connect: () async => connection,
      );
      await pumpEventQueue();
      DayCallKeeper(
        talk: talk,
        day: DateTime.now(),
        checkIn: DayCheckIn(
          prefs: CheckInPrefs(phone.store),
          notes: phone.notes,
          days: null,
          now: DateTime.now,
        ),
        notes: phone.notes,
        onKept: (_) {},
      );
      connection
        ..say({
          't': 'ready',
          'talk': 't1',
          'usage': {
            'usedSeconds': 0,
            'quotaSeconds': 3600,
            'creditSeconds': 0,
            'proSeconds': 3600,
            'period': 'balance',
          },
        })
        ..say({
          't': 'final',
          'turn': 1,
          'text': 'I was offered a new job today.',
        });
      await pumpEventQueue();
      expect(talk.stopped, isNull);
      var removing = 0;
      phone.account.onRemovingData = () {
        removing++;
        ai.hangUp();
        expect(talk.stopped, isNotNull);
        expect(phone.chats.chats, isNotEmpty, reason: 'the rest is still here');
      };
      phone.chats.put(
        KapyChat(
          id: 'c1',
          title: 'Lisbon trip',
          createdAt: DateTime(2026, 12, 1),
          updatedAt: DateTime(2026, 12, 1),
          model: KapyModel.cloud,
          messages: const [],
        ),
      );

      await signedOutFromElsewhere(answer);
      await pumpEventQueue();
      expect(talk.stopped, isNotNull);
      expect(removing, answer == SignedOutAnswer.removeNotes ? 1 : 0);
      expect([
        for (final note in phone.notes.allNotes)
          if (note.body.contains('new job')) note.body.split('\n').last,
      ], left);
      if (answer == SignedOutAnswer.removeNotes) {
        expect(phone.notes.allNotes, isEmpty);
      }
      ai.dispose();
      billing.dispose();
      if (answer == SignedOutAnswer.signedOut) {
        phone.auth.sessionValid = true;
        await phone.account.signIn(email: 'a@b.co', password: 'x');
        expect(await phone.account.unlock('a good passphrase'), isTrue);
        phone.notes.forgetEverything();
      }
    }
  });

  test('on each platform it removes the Hidden Notes PIN from the store '
      'that keeps it', () {
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    for (final platform in TargetPlatform.values.where(
      (p) => p != TargetPlatform.fuchsia,
    )) {
      AppPlatform.debugTargetPlatformOverride = platform;
      final secrets = AccountRemoval.forApp(phone.store).secrets;
      expect(
        secrets.values,
        containsAll([
          AccountRemoval.defaultEntries,
          AccountRemoval.hiddenNotesEntries,
        ]),
        reason: platform.name,
      );
    }
  });

  test('the keychain entries named are the ones the app writes', () {
    expect(KeyStore.entries, everyElement(isIn(AccountRemoval.defaultEntries)));
    expect(AccountRemoval.defaultEntries, contains(OpenRouterAccount.keyEntry));
    expect(AccountRemoval.defaultEntries, contains(CalendarTokenStore.entry));
    expect(
      AccountRemoval.hiddenNotesEntries,
      contains(DefaultHiddenNotesGate.credentialKey),
    );
  });
}
