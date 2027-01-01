import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/onboarding.dart';
import 'package:kapy_notes/data/tags.dart';
import 'package:kapy_notes/data/task_library.dart';
import 'package:kapy_notes/sync/account.dart';
import 'package:kapy_notes/sync/auth_api.dart';
import 'package:kapy_notes/sync/doc_store.dart';
import 'package:kapy_notes/sync/identity.dart';
import 'package:kapy_notes/sync/key_bundle.dart';
import 'package:kapy_notes/sync/key_store.dart';
import 'package:kapy_notes/sync/link.dart';
import 'package:kapy_notes/sync/link_api.dart';
import 'package:kapy_notes/sync/link_flow.dart';
import 'package:kapy_notes/sync/sync_state.dart';

import 'fake_link_server.dart';
import 'fake_server.dart';

class _Store extends LocalStore {
  _Store() : super(fileName: 'link-test.json');
  @override
  Future<void> load() async {}
  @override
  Future<void> flush() async {}
  @override
  void put(String key, Object? value) => data[key] = value;
}

const _cheap = LinkKdf(memory: 8, iterations: 1, parallelism: 1);
const _quick = LinkTimings(
  unreachableAfter: Duration(milliseconds: 300),
  retryAfter: Duration(milliseconds: 10),
);

/// One device on the shared fake servers.
class _Device {
  _Device(
    this.server,
    this.links, {
    required String name,
    LinkTimings timings = _quick,
  }) : auth = FakeAuth() {
    store = _Store();
    notes = NotesStore(store);
    keys = KeyStore(InMemorySecureStore());
    syncState = SyncState(store);
    account =
        Account(
            auth: auth,
            syncApi: (_) =>
                FakeApi(server, userId: auth.id)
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
            linkApi: links,
            linkTimings: timings,
            linkKdf: _cheap,
          )
          ..deviceName = ((_) async => name)
          ..appVersion = (() async => '1.36.0')
          ..devicePlatform = 'linux'
          ..onSettingsCopied = () => settingsReread++;
  }

  final FakeServer server;
  final FakeLinkServer links;
  final FakeAuth auth;
  late final _Store store;
  late final NotesStore notes;
  late final KeyStore keys;
  late final SyncState syncState;
  late final Account account;
  int settingsReread = 0;

  Future<void> boot() async {
    await notes.load();
    await account.restore();
  }
}

/// Never ready unless told: a second account's device, or a third device.
class _Host implements LinkHost {
  _Host({this.ready = false, this.token});
  @override
  final bool ready;
  @override
  final String? token;
  @override
  Future<String> deviceName() async => 'Stranger’s laptop';
  @override
  String get platform => 'windows';
  @override
  Future<String> appVersion() async => '1.36.0';
  @override
  Future<(LinkGrant?, LinkFailure?)> grant({
    required bool copySettings,
    required String toPlatform,
  }) async => (null, LinkFailure.other);
  @override
  Future<LinkFailure?> adopt(
    LinkCollected collected,
    LinkGrant grant,
    void Function(LinkStep step, double? notes) report,
  ) async => LinkFailure.other;
  @override
  Future<void> revoke(String token) async {}
}

Future<LinkView> _until(
  ValueListenable<LinkView> link,
  bool Function(LinkView view) test, {
  Duration within = const Duration(seconds: 15),
}) async {
  if (test(link.value)) return link.value;
  final done = Completer<LinkView>();
  void check() {
    if (test(link.value) && !done.isCompleted) done.complete(link.value);
  }

  link.addListener(check);
  try {
    return await done.future.timeout(within);
  } on TimeoutException {
    final v = link.value;
    fail('stuck at ${v.phase} ${v.failure} unreachable=${v.unreachable}');
  } finally {
    link.removeListener(check);
  }
}

bool Function(LinkView) _at(LinkPhase phase) =>
    (view) => view.phase == phase;
bool Function(LinkView) _failed(LinkFailure failure) =>
    (view) => view.phase == LinkPhase.failed && view.failure == failure;

void main() {
  late FakeServer server;
  late FakeLinkServer links;

  setUp(() {
    server = FakeServer();
    links = FakeLinkServer(
      users: (id) => AccountUser(
        id: id,
        email: server.user(id).email,
        emailVerified: true,
        name: server.user(id).name,
      ),
    )..sessions['token-user-1'] = 'user-1';
  });

  /// Signed in, unlocked, synced once, so its identity keys are published.
  Future<_Device> ready() async {
    final d = _Device(server, links, name: 'Sam’s Mac');
    await d.boot();
    await d.account.signIn(email: 'someone@example.com', password: 'x');
    await d.account.createPassphrase('a good passphrase');
    expect(d.account.state, AccountState.ready);
    expect(server.user('user-1').bundle?.identity, isNotNull);
    return d;
  }

  Future<_Device> fresh({LinkTimings timings = _quick}) async {
    final d = _Device(server, links, name: 'Sam’s ThinkPad', timings: timings);
    await d.boot();
    expect(d.account.state, AccountState.signedOut);
    return d;
  }

  /// A new device shows its code and the ready one scans it, up to the ask.
  Future<(JoiningLink, ApprovingLink)> shownAndScanned(
    _Device a,
    _Device b,
  ) async {
    final join = b.account.links!.joining();
    await join.show();
    expect(join.value.phase, LinkPhase.showing);
    final approve = a.account.links!.approving();
    expect(await approve.readScanned(join.value.code!.url), isTrue);
    await _until(join, _at(LinkPhase.claimed));
    return (join, approve);
  }

  Future<void> expectSignedOut(_Device b) async {
    expect(b.account.state, AccountState.signedOut);
    expect(await b.keys.readToken(), isNull);
    expect(await b.keys.readMasterKey(), isNull);
  }

  test(
    'a new device shows, the ready one scans: linked, with settings',
    () async {
      final a = await ready();
      a.store
        ..put('theme.v1', 'dusk')
        ..put('spellCheck.v1', false)
        ..put('shortcuts.v1', {'closeTab': 'unbound'})
        ..put('voice.language.v1', 'fr');
      final b = await fresh();
      expect(b.account.links, isNotNull);

      final (join, approve) = await shownAndScanned(a, b);
      expect(
        join.value.code!.typed,
        matches(RegExp(r'^[0-9A-Z]{4} [0-9A-Z]{4} [0-9A-Z]{4}$')),
      );
      expect(approve.value.phase, LinkPhase.asking);
      expect(approve.value.peer!.name, 'Sam’s ThinkPad');
      expect(join.value.peer!.platform, 'Mac');
      expect(approve.value.via, LinkVia.scanned);
      expect(join.value.via, isNull);

      final steps = <LinkStep?>[];
      join.addListener(() {
        if (steps.lastOrNull != join.value.step) steps.add(join.value.step);
      });
      await approve.approve(copySettings: true);
      await _until(join, _at(LinkPhase.done));
      await _until(approve, _at(LinkPhase.done));

      expect(b.account.state, AccountState.ready);
      expect(await b.keys.readToken(), 'linked-1');
      expect(await b.keys.readMasterKey(), await a.keys.readMasterKey());
      expect(join.value.steps, [
        LinkStep.signingIn,
        LinkStep.unlocking,
        LinkStep.notes,
        LinkStep.settings,
      ]);
      expect(steps.whereType<LinkStep>().toList(), [
        LinkStep.signingIn,
        LinkStep.unlocking,
        LinkStep.notes,
        LinkStep.settings,
      ]);
      await _until(join, (view) => view.notesProgress == 1);
      expect(b.store.data['theme.v1'], 'dusk');
      expect(b.store.data['spellCheck.v1'], false);
      expect(b.store.data['shortcuts.v1'], {'closeTab': 'unbound'});
      expect(b.store.data.containsKey('voice.language.v1'), isFalse);
      expect(b.account.settingsCameAcross, isTrue);
      expect(b.settingsReread, 1);
      final record = links.links.values.single;
      expect(record.state, LinkState.done);
      expect(record.sealed, isNull);
    },
  );

  test('typed code, typed sloppily, without settings', () async {
    final a = await ready();
    a.store.put('theme.v1', 'dusk');
    final b = await fresh();
    final join = b.account.links!.joining();
    await join.show();
    final sloppy = join.value.code!.typed
        .toLowerCase()
        .replaceAll('1', 'l')
        .replaceAll('0', 'o')
        .replaceAll(' ', '');
    final approve = a.account.links!.approving();
    await approve.readTyped(sloppy);
    await _until(approve, _at(LinkPhase.asking));
    expect(approve.value.via, LinkVia.typed);
    await approve.approve(copySettings: false);
    await _until(join, _at(LinkPhase.done));
    expect(b.account.state, AccountState.ready);
    expect(join.value.steps, [
      LinkStep.signingIn,
      LinkStep.unlocking,
      LinkStep.notes,
    ]);
    expect(b.store.data.containsKey('theme.v1'), isFalse);
    expect(b.account.settingsCameAcross, isFalse);
  });

  test(
    'a ready computer offers, a new phone scans; no keyboard to a phone',
    () async {
      final a = await ready();
      a.store
        ..put('theme.v1', 'fjord')
        ..put('shortcuts.v1', {'closeTab': 'unbound'});
      final b = await fresh();
      b.account.devicePlatform = 'ios';
      final approve = a.account.links!.approving();
      await approve.offer();
      expect(approve.value.phase, LinkPhase.showing);
      final join = b.account.links!.joining();
      expect(await join.readScanned(approve.value.code!.url), isTrue);
      expect(join.value.phase, LinkPhase.claimed);
      expect(join.value.peer!.name, 'Sam’s Mac');
      expect(join.value.via, LinkVia.scanned);
      await _until(approve, _at(LinkPhase.asking));
      expect(approve.value.peer!.name, 'Sam’s ThinkPad');
      expect(approve.value.via, LinkVia.theyScanned);
      await approve.approve(copySettings: true);
      await _until(join, _at(LinkPhase.done));
      await _until(approve, _at(LinkPhase.done));
      expect(b.account.state, AccountState.ready);
      expect(b.store.data['theme.v1'], 'fjord');
      expect(b.store.data.containsKey('shortcuts.v1'), isFalse);
    },
  );

  test('a ready computer offers, a new phone types its code', () async {
    final a = await ready();
    final b = await fresh();
    final approve = a.account.links!.approving();
    await approve.offer();
    final join = b.account.links!.joining();
    await join.readTyped(approve.value.code!.typed.toLowerCase());
    expect(join.value.phase, LinkPhase.claimed);
    expect(links.links.values.single.via, LinkReadBy.typed);
    await _until(approve, _at(LinkPhase.asking));
    expect(join.value.via, LinkVia.typed);
    expect(approve.value.via, LinkVia.theyTyped);
    await approve.approve(copySettings: false);
    await _until(join, _at(LinkPhase.done));
    expect(b.account.state, AccountState.ready);
  });

  group('nothing moves when the code doesn\'t match', () {
    Future<void> refused(
      _Device a,
      _Device b,
      JoiningLink join,
      ApprovingLink approve,
    ) async {
      await _until(approve, _failed(LinkFailure.didntMatch));
      await _until(join, _failed(LinkFailure.didntMatch));
      expect(links.links.values.single.state, LinkState.voided);
      expect(links.links.values.single.reason, LinkVoidReason.mismatch);
      expect(links.calls, isNot(contains('approve')));
      await expectSignedOut(b);
    }

    test('a tampered hello MAC', () async {
      final a = await ready();
      final b = await fresh();
      links.tamperHello = true;
      final join = b.account.links!.joining();
      await join.show();
      final approve = a.account.links!.approving();
      await approve.readScanned(join.value.code!.url);
      await refused(a, b, join, approve);
    });

    test('a tampered hello MAC on an offered code', () async {
      final a = await ready();
      final b = await fresh();
      links.tamperHello = true;
      final approve = a.account.links!.approving();
      await approve.offer();
      final join = b.account.links!.joining();
      await join.readScanned(approve.value.code!.url);
      await refused(a, b, join, approve);
    });

    test('the server swaps its own key in for the new device\'s', () async {
      final a = await ready();
      final b = await fresh();
      links.swapJoinPublic = true;
      final join = b.account.links!.joining();
      await join.show();
      final approve = a.account.links!.approving();
      await approve.readScanned(join.value.code!.url);
      await refused(a, b, join, approve);
    });
  });

  group('a wrong proof is refused, voids nothing and reveals nothing', () {
    Future<void> untouched(JoiningLink join) async {
      expect(links.wrongProofs, 1);
      expect(links.calls, isNot(contains('void')));
      final record = links.links.values.single;
      expect(record.state, LinkState.open);
      expect(record.boundToken, isNull);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(join.value.phase, LinkPhase.showing);
    }

    test('a wrong S', () async {
      final a = await ready();
      final b = await fresh();
      final join = b.account.links!.joining();
      await join.show();
      final read = parseLinkCodeUrl(join.value.code!.url)!;
      final approve = a.account.links!.approving();
      await approve.readScanned(
        linkCodeUrl(read.linkId, Uint8List.fromList(read.secret)..[5] ^= 1),
      );
      expect(approve.value.failure, LinkFailure.ranOut);
      expect(approve.value.peer, isNull);
      await untouched(join);
    });

    test('a wrong C', () async {
      final a = await ready();
      final b = await fresh();
      final join = b.account.links!.joining();
      await join.show();
      final shown = parseTypedLinkCode(join.value.code!.typed)!;
      final approve = a.account.links!.approving();
      await approve.readTyped(
        formatTypedLinkCode(
          shown.locator,
          Uint8List.fromList(shown.secret)..[4] ^= 1,
        ),
      );
      expect(approve.value.failure, LinkFailure.wrongCode);
      expect(approve.value.peer, isNull);
      await untouched(join);
      // The right code still works afterwards.
      await approve.readTyped(join.value.code!.typed);
      await _until(approve, _at(LinkPhase.asking));
    });

    test('a wrong C on an offered code', () async {
      final a = await ready();
      final b = await fresh();
      final approve = a.account.links!.approving();
      await approve.offer();
      final shown = parseTypedLinkCode(approve.value.code!.typed)!;
      final join = b.account.links!.joining();
      await join.readTyped(
        formatTypedLinkCode(
          shown.locator,
          Uint8List.fromList(shown.secret)..[0] ^= 1,
        ),
      );
      expect(join.value.failure, LinkFailure.wrongCode);
      expect(join.value.peer, isNull);
      expect(links.wrongProofs, 1);
      expect(links.links.values.single.state, LinkState.open);
      expect(approve.value.phase, LinkPhase.showing);
    });
  });

  test(
    'a tampered grant MAC: the new session is ended, nothing kept',
    () async {
      final a = await ready();
      final b = await fresh();
      final (join, approve) = await shownAndScanned(a, b);
      links.tamperGrant = true;
      await approve.approve(copySettings: true);
      await _until(join, _failed(LinkFailure.didntMatch));
      expect(b.auth.signOutCalls, 1);
      await expectSignedOut(b);
    },
  );

  test('encryption reset mid-link: lockChanged, the session ended', () async {
    final a = await ready();
    final b = await fresh();
    final (join, approve) = await shownAndScanned(a, b);
    links.afterApprove = () {
      final old = server.user('user-1').bundle!;
      server.user('user-1').bundle = KeyBundle(
        wrappedMasterKey: old.wrappedMasterKey,
        kdf: old.kdf,
        recoveryWrappedMasterKey: old.recoveryWrappedMasterKey,
        identity: old.identity,
        version: old.version,
        generation: old.generation + 1,
      );
    };
    await approve.approve(copySettings: false);
    await _until(join, _failed(LinkFailure.lockChanged));
    expect(b.auth.signOutCalls, 1);
    await expectSignedOut(b);
  });

  test(
    'a key that doesn\'t open the account: didntMatch, session ended',
    () async {
      final a = await ready();
      final b = await fresh();
      final (join, approve) = await shownAndScanned(a, b);
      final other = await (await IdentityKeys.generate()).wrapUnder(
        Uint8List(32)..[0] = 42,
      );
      links.afterApprove = () {
        final old = server.user('user-1').bundle!;
        server.user('user-1').bundle = KeyBundle(
          wrappedMasterKey: old.wrappedMasterKey,
          kdf: old.kdf,
          identity: other,
          version: old.version,
          generation: old.generation,
        );
      };
      await approve.approve(copySettings: false);
      await _until(join, _failed(LinkFailure.didntMatch));
      expect(b.auth.signOutCalls, 1);
      await expectSignedOut(b);
    },
  );

  test('a second claim voids the link for everyone', () async {
    final a = await ready();
    final b = await fresh();
    final (join, approve) = await shownAndScanned(a, b);
    links.sessions['token-user-2'] = 'user-2';
    final stranger = AccountLinks(
      api: links,
      host: _Host(ready: true, token: 'token-user-2'),
      timings: _quick,
      kdf: _cheap,
    ).approving();
    await stranger.readScanned(join.value.code!.url);
    expect(stranger.value.failure, LinkFailure.twoDevices);
    await _until(approve, _failed(LinkFailure.twoDevices));
    await _until(join, _failed(LinkFailure.twoDevices));
    await approve.approve(copySettings: true);
    expect(links.calls, isNot(contains('approve')));
    await expectSignedOut(b);
  });

  test('a second join voids an offered link', () async {
    final a = await ready();
    final b = await fresh();
    final approve = a.account.links!.approving();
    await approve.offer();
    final join = b.account.links!.joining();
    await join.readScanned(approve.value.code!.url);
    final other = AccountLinks(
      api: links,
      host: _Host(),
      timings: _quick,
      kdf: _cheap,
    ).joining();
    await other.readScanned(approve.value.code!.url);
    expect(other.value.failure, LinkFailure.twoDevices);
    await _until(approve, _failed(LinkFailure.twoDevices));
    await _until(join, _failed(LinkFailure.twoDevices));
  });

  test('offline', () async {
    final a = await ready();
    final b = await fresh();
    links.offline = true;
    final join = b.account.links!.joining();
    await join.show();
    expect(join.value.failure, LinkFailure.offline);
    final approve = a.account.links!.approving();
    final code = linkCodeUrl(Uint8List(16), Uint8List(32));
    expect(await approve.readScanned(code), isTrue);
    expect(approve.value.failure, LinkFailure.offline);
    await approve.offer();
    expect(approve.value.failure, LinkFailure.offline);
  });

  test(
    'a code read after it expired ran out; an unknown typed code is wrong',
    () async {
      final a = await ready();
      final b = await fresh();
      final join = b.account.links!.joining();
      await join.show();
      final url = join.value.code!.url;
      join.visible = false;
      links.skew = const Duration(minutes: 3);
      final approve = a.account.links!.approving();
      await approve.readScanned(url);
      expect(approve.value.failure, LinkFailure.ranOut);
      await _until(join, _failed(LinkFailure.ranOut));
      await approve.readTyped('ZZZZ ZZZZ ZZZZ');
      expect(approve.value.failure, LinkFailure.wrongCode);
      await approve.readTyped('not a code');
      expect(approve.value.failure, LinkFailure.wrongCode);
    },
  );

  test('five wrong typed codes: too many tries, with the wait', () async {
    final a = await ready();
    final approve = a.account.links!.approving();
    for (var i = 0; i < 5; i++) {
      await approve.readTyped('ZZZZ ZZZZ ZZZZ');
      expect(approve.value.failure, LinkFailure.wrongCode);
    }
    await approve.readTyped('ZZZZ ZZZZ ZZZZ');
    expect(approve.value.failure, LinkFailure.tooManyTries);
    expect(approve.value.retryAfter, const Duration(minutes: 10));
  });

  test('declined', () async {
    final a = await ready();
    final b = await fresh();
    final (join, approve) = await shownAndScanned(a, b);
    await approve.decline();
    expect(approve.value.failure, LinkFailure.declined);
    await _until(join, _failed(LinkFailure.declined));
    expect(links.links.values.single.state, LinkState.declined);
    await expectSignedOut(b);
  });

  test('approved but never collected: notCollected on both', () async {
    final a = await ready();
    final b = await fresh();
    final (join, approve) = await shownAndScanned(a, b);
    final gate = links.pollGate = Completer<void>();
    await approve.approve(copySettings: true);
    expect(approve.value.phase, LinkPhase.sent);
    links.skew = const Duration(seconds: 61);
    await _until(approve, _failed(LinkFailure.notCollected));
    // It comes back: the hung wait breaks, and the retry hears "expired".
    links.pollGate = null;
    gate.complete();
    await _until(join, _failed(LinkFailure.notCollected));
    expect(links.collects, 0);
    await expectSignedOut(b);
  });

  group('a server that stops answering', () {
    test('a new device\'s code says offline within a few seconds', () async {
      final b = await fresh();
      final join = b.account.links!.joining();
      await join.show();
      final watch = Stopwatch()..start();
      links.waitsDown = true;
      await _until(join, _failed(LinkFailure.offline));
      expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
      expect(join.value.unreachable, isFalse);
      // Back up: trying again shows a new code at once.
      links.waitsDown = false;
      await join.show();
      expect(join.value.phase, LinkPhase.showing);
    });

    test('so does a signed-in device\'s own code', () async {
      final a = await ready();
      final approve = a.account.links!.approving();
      await approve.offer();
      links.waitsDown = true;
      await _until(approve, _failed(LinkFailure.offline));
    });

    test('one missed wait is tried again without a word', () async {
      final a = await ready();
      final b = await fresh();
      final join = b.account.links!.joining();
      await join.show();
      final changes = <LinkView>[];
      join.addListener(() => changes.add(join.value));
      links.waitsToFail = 1;
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(join.value.phase, LinkPhase.showing);
      expect(changes, isEmpty);
      final approve = a.account.links!.approving();
      await approve.readScanned(join.value.code!.url);
      await _until(join, _at(LinkPhase.claimed));
    });
  });

  test('no answer: unreachable after a quiet while, then noAnswer', () async {
    final a = await ready();
    final b = await fresh();
    final approve = a.account.links!.approving();
    await approve.offer();
    final join = b.account.links!.joining();
    await join.readScanned(approve.value.code!.url);
    await _until(approve, _at(LinkPhase.asking));
    await _until(join, (view) => view.unreachable);
    expect(join.value.phase, LinkPhase.claimed);
    links.skew = const Duration(minutes: 3);
    await _until(join, _failed(LinkFailure.noAnswer));
    await _until(approve, _failed(LinkFailure.noAnswer));
  });

  group('codes refresh while visible', () {
    const short = LinkTimings(
      unreachableAfter: Duration(seconds: 5),
      retryAfter: Duration(milliseconds: 10),
      codeLife: Duration(milliseconds: 150),
    );

    test('up to five in a row, then ranOut', () async {
      links.openLife = const Duration(milliseconds: 150);
      final join = AccountLinks(
        api: links,
        host: _Host(),
        timings: short,
        kdf: _cheap,
      ).joining();
      final urls = <String>{};
      join.addListener(() {
        if (join.value.code case final code?) urls.add(code.url);
      });
      await join.show();
      await _until(join, _failed(LinkFailure.ranOut));
      expect(links.creates, 5);
      expect(urls, hasLength(5));
    });

    test('a refresh retires the visible code before it runs out', () async {
      links.openLife = const Duration(seconds: 2);
      final join = AccountLinks(
        api: links,
        host: _Host(),
        kdf: _cheap,
      ).joining();
      addTearDown(join.cancel);
      await join.show();
      final code = join.value.code!;
      final next = await _until(join, (view) => view.code != code);
      expect(next.phase, LinkPhase.working);
      expect(next.code, isNull);
      expect(DateTime.now().isBefore(code.expiresAt), isTrue);
      await _until(join, _at(LinkPhase.showing));
      expect(join.value.code!.url, isNot(code.url));
    });

    test('a hidden screen stops refreshing', () async {
      links.openLife = const Duration(milliseconds: 150);
      final join = AccountLinks(
        api: links,
        host: _Host(),
        timings: short,
        kdf: _cheap,
      ).joining();
      await join.show();
      join.visible = false;
      await _until(join, _failed(LinkFailure.ranOut));
      expect(links.creates, 1);
    });
  });

  test('cancel voids the live link', () async {
    final a = await ready();
    final b = await fresh();
    final join = b.account.links!.joining();
    await join.show();
    await join.cancel();
    expect(join.value.phase, LinkPhase.idle);
    await pumpEventQueue();
    expect(links.links.values.single.state, LinkState.voided);
    expect(links.links.values.single.reason, LinkVoidReason.cancelled);

    final (join2, approve) = await shownAndScanned(a, b);
    await approve.cancel();
    await _until(join2, _failed(LinkFailure.declined));
    expect(links.links.values.last.reason, LinkVoidReason.cancelled);
    await approve.approve(copySettings: true);
    expect(links.calls, isNot(contains('approve')));
  });

  test('links: joining while signed out, approving only when ready', () async {
    final b = await fresh();
    expect(b.account.links, isNotNull);
    expect(b.account.links!.approving().value.failure, LinkFailure.notReady);

    final a = await ready();
    expect(a.account.links, isNotNull);
    final locked = _Device(server, links, name: 'Old phone');
    await locked.boot();
    await locked.account.signIn(email: 'someone@example.com', password: 'x');
    expect(locked.account.state, AccountState.locked);
    expect(locked.account.links, isNull);

    final notReady = AccountLinks(
      api: links,
      host: _Host(),
      kdf: _cheap,
    ).approving();
    expect(notReady.value.failure, LinkFailure.notReady);
    await notReady.offer();
    expect(notReady.value.failure, LinkFailure.notReady);
  });

  test('a Free account signs in and unlocks, and doesn\'t sync', () async {
    final a = await ready();
    server.needsPro.add(server.personal('user-1').id);
    final b = await fresh();
    final (join, approve) = await shownAndScanned(a, b);
    await approve.approve(copySettings: false);
    await _until(join, _at(LinkPhase.done));
    expect(b.account.state, AccountState.ready);
    await _until(join, (view) => view.notesProgress == 1);
    expect(b.account.sync!.personalNeedsPro, isTrue);
  });

  test('notes from another account: the switch question still comes', () async {
    final a = await ready();
    final b = await fresh();
    b.syncState.adopt('user-9');
    b.notes.create(body: 'Somebody else’s note');
    final (join, approve) = await shownAndScanned(a, b);
    await approve.approve(copySettings: false);
    await _until(join, _at(LinkPhase.done));
    expect(b.account.state, AccountState.needsAccountDecision);
    await b.account.resolveAccountSwitch(keepLocalNotes: true);
    expect(b.account.state, AccountState.ready);
    expect(await b.keys.readMasterKey(), await a.keys.readMasterKey());
  });

  test(
    'a linked device drops the welcome note it made and never sends it',
    () async {
      final a = await ready();
      final written = a.notes.create(body: 'Written on the Mac');
      await a.account.sync!.syncNow();
      await until(() => server.rows.containsKey(written.id));
      final b = await fresh();
      final welcome = Onboarding(b.store).seedWelcomeNote(b.notes)!;

      final (join, approve) = await shownAndScanned(a, b);
      await approve.approve(copySettings: false);
      await _until(join, _at(LinkPhase.done));
      await until(
        () => b.notes.byId(written.id) != null,
        reason: 'the account never came down',
      );
      await settle(server);

      expect(b.account.state, AccountState.ready);
      expect(b.notes.byId(welcome.id), isNull);
      expect(b.notes.notes.where(Onboarding.isUntouchedWelcome), isEmpty);
      expect(server.rows.keys, isNot(contains(welcome.id)));
    },
  );

  test('a locator clash draws a new one, and its typed code works', () async {
    final a = await ready();
    final b = await fresh();
    links.refuseAsTaken = 1;
    final join = b.account.links!.joining();
    await join.show();
    expect(join.value.phase, LinkPhase.showing);
    expect(links.calls.where((call) => call == 'create'), hasLength(2));
    final shown = parseTypedLinkCode(join.value.code!.typed)!;
    expect(links.links.values.single.locator, shown.locator);
    final approve = a.account.links!.approving();
    await approve.readTyped(join.value.code!.typed);
    await _until(approve, _at(LinkPhase.asking));
  });

  test('names go without control characters or direction marks', () async {
    final a = await ready();
    a.account.deviceName = (_) async => 'Sam\u202Es Mac\u200E';
    final b = await fresh();
    b.account.deviceName = (_) async => '\u2066Sam’s\u0007 ThinkPad\u2069';
    final (join, approve) = await shownAndScanned(a, b);
    expect(links.links.values.single.hello!.name, 'Sam’s ThinkPad');
    expect(approve.value.peer!.name, 'Sam’s ThinkPad');
    expect(join.value.peer!.name, 'Sams Mac');

    // A peer name passed on unchecked is cleaned before it's shown.
    links.joinerName = 'Evil\u202E device';
    final shown = AccountLinks(
      api: links,
      host: _Host(),
      timings: _quick,
      kdf: _cheap,
    ).joining();
    await shown.show();
    final approver = a.account.links!.approving();
    await approver.readScanned(shown.value.code!.url);
    expect(approver.value.peer!.name, 'Evil device');
  });

  group('every code is drawn fresh', () {
    late List<Uint8List> secrets;
    late Uint8List Function(int length) real;

    setUp(() {
      secrets = [];
      real = linkRandomBytes;
      linkRandomBytes = (length) {
        final bytes = real(length);
        if (length == 5) secrets.add(Uint8List.fromList(bytes));
        return bytes;
      };
    });
    tearDown(() => linkRandomBytes = real);

    void allDifferent(Iterable<Object> values) =>
        expect(values.toSet(), hasLength(values.length));

    String hex(Uint8List bytes) => bytes.join('.');

    void expectFreshDraws(int tries) {
      expect(links.attempts, hasLength(tries));
      allDifferent(links.attempts.map((a) => a.linkId));
      allDifferent(links.attempts.map((a) => a.locator));
      allDifferent(links.attempts.map((a) => a.proofQr));
      allDifferent(links.attempts.map((a) => a.proofTyped));
      expect(secrets, hasLength(tries));
      allDifferent(secrets.map(hex));
    }

    test(
      'taken on create redraws linkId, locator, C and both proofs',
      () async {
        links.refuseAsTaken = 2;
        final join = AccountLinks(
          api: links,
          host: _Host(),
          timings: _quick,
          kdf: _cheap,
        ).joining();
        await join.show();
        expect(join.value.phase, LinkPhase.showing);
        expectFreshDraws(3);
        final shown = parseTypedLinkCode(join.value.code!.typed)!;
        expect(shown.locator, links.attempts.last.locator);
        expect(hex(shown.secret), hex(secrets.last));
      },
    );

    test('taken on offer redraws them too', () async {
      final a = await ready();
      links.refuseAsTaken = 2;
      final approve = a.account.links!.approving();
      await approve.offer();
      expect(approve.value.phase, LinkPhase.showing);
      expectFreshDraws(3);
    });

    test('every refresh gets a new C under its new locator', () async {
      links.openLife = const Duration(milliseconds: 150);
      final join = AccountLinks(
        api: links,
        host: _Host(),
        timings: const LinkTimings(
          unreachableAfter: Duration(seconds: 5),
          retryAfter: Duration(milliseconds: 10),
          codeLife: Duration(milliseconds: 150),
        ),
        kdf: _cheap,
      ).joining();
      final typed = <String>{};
      join.addListener(() {
        if (join.value.code case final code?) typed.add(code.typed);
      });
      await join.show();
      await _until(join, _failed(LinkFailure.ranOut));
      expectFreshDraws(5);
      expect(typed, hasLength(5));
      allDifferent(typed.map((code) => code.substring(5)));
    });
  });
}
