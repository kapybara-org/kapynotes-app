import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/sync/account.dart';
import 'package:kapy_notes/sync/key_bundle.dart';
import 'package:kapy_notes/sync/sync_service.dart';

import 'account_test.dart' show Device;
import 'fake_server.dart';

/// Another device's recovery key change, landing between a read and a write.
void Function(FakeUser) recoveryChangedOn(String device) => (user) {
  final bundle = user.bundle!;
  user.bundle = KeyBundle(
    wrappedMasterKey: bundle.wrappedMasterKey,
    kdf: bundle.kdf,
    recoveryWrappedMasterKey: bundle.wrappedMasterKey,
    identity: bundle.identity,
    version: bundle.version + 1,
    changes: KeyChanges(
      passphrase: bundle.changes.passphrase,
      recoveryKey: KeyChange(at: DateTime.utc(2026, 11, 18), device: device),
    ),
  );
};

void main() {
  late FakeServer server;
  setUp(() => server = FakeServer());

  Future<Device> unlocked(String passphrase, {bool create = false}) async {
    final d = Device(server)
      ..account.deviceName = (_) async => 'Sanjay’s MacBook';
    await d.boot();
    await d.account.signIn(email: 'a@b.co', password: 'x');
    if (create) {
      // Saved, as the pane has the person confirm.
      final key = await d.account.createPassphrase(passphrase);
      d.account.firstRecoveryKeySaved(key!);
    } else {
      expect(await d.account.unlock(passphrase), isTrue);
    }
    return d;
  }

  Future<String> proof(Device d, KeyProofAction action) async {
    expect(await d.account.sendKeyCode(action), isNull);
    final result = await d.account.verifyKeyCode(action, '123 456');
    expect(result.problem, isNull);
    return result.proof!;
  }

  test('a new passphrase opens the same notes, the old one stops, and '
      'unlocked devices carry on', () async {
    final a = await unlocked('first passphrase', create: true);
    final b = await unlocked('first passphrase');

    final change = await a.account.preparePassphrase('second passphrase');
    final result = await a.account.commitKeyChange(
      change!,
      proof: await proof(a, KeyProofAction.passphrase),
    );

    expect(result, isA<KeyChangeDone>());
    final bundle = server.user('user-1').bundle!;
    expect(bundle.version, 2);
    expect(bundle.changes.passphrase?.device, 'Sanjay’s MacBook');
    expect(a.account.keyBundle?.version, 2);

    // Nothing asks b for anything: same master key, same notes.
    await b.account.sync!.syncNow();
    expect(b.account.state, AccountState.ready);
    expect(b.account.sync!.status, isNot(SyncStatus.failed));

    final c = Device(server);
    await c.boot();
    await c.account.signIn(email: 'a@b.co', password: 'x');
    expect(c.account.passphraseChangedSinceUnlock, isNull);
    expect(await c.account.unlock('first passphrase'), isFalse);
    expect(await c.account.unlock('second passphrase'), isTrue);

    // b saw version 1 before the change, so once locked it can say why.
    await b.account.signOut();
    await b.account.signIn(email: 'a@b.co', password: 'x');
    expect(b.account.state, AccountState.locked);
    expect(b.account.passphraseChangedSinceUnlock?.device, 'Sanjay’s MacBook');
    for (final d in [a, b, c]) {
      d.dispose();
    }
  });

  test(
    'a new recovery key opens the account and the old one no longer does',
    () async {
      final a = Device(server)..account.deviceName = (_) async => null;
      await a.boot();
      await a.account.signIn(email: 'a@b.co', password: 'x');
      final old = await a.account.createPassphrase('first passphrase');

      final made = await a.account.prepareRecoveryKey();
      final formatted = made!.key.formatted;
      final result = await a.account.commitKeyChange(
        made,
        proof: await proof(a, KeyProofAction.recoveryKey),
      );
      expect(result, isA<KeyChangeDone>());
      expect(a.account.recoveryKeyUnsaved, isTrue);
      a.account.recoveryKeySaved(made);
      expect(a.account.recoveryKeyUnsaved, isFalse);
      expect(made.key.bytes.every((b) => b == 0), isTrue);
      expect(server.user('user-1').bundle!.changes.recoveryKey?.device, isNull);

      final c = Device(server);
      await c.boot();
      await c.account.signIn(email: 'a@b.co', password: 'x');
      expect(await c.account.unlockWithRecoveryKey(old!.formatted), isFalse);
      expect(await c.account.unlockWithRecoveryKey(formatted), isTrue);
      a.dispose();
      c.dispose();
    },
  );

  test(
    'a recovery key made elsewhere first is reported, never replaced',
    () async {
      final a = await unlocked('first passphrase', create: true);
      final code = await proof(a, KeyProofAction.recoveryKey);
      server.beforeKeyChange = recoveryChangedOn('Sanjay’s iPhone');

      final made = await a.account.prepareRecoveryKey();
      final result = await a.account.commitKeyChange(made!, proof: code);

      expect(result, isA<KeyChangeLostRace>());
      expect((result as KeyChangeLostRace).change.device, 'Sanjay’s iPhone');
      final bundle = server.user('user-1').bundle!;
      expect(bundle.version, 2);
      expect(bundle.changes.recoveryKey?.device, 'Sanjay’s iPhone');
      // Nothing was committed, so nothing is left waiting to be saved, and the
      // proof was not spent on a write that never happened.
      expect(a.account.recoveryKeyUnsaved, isFalse);
      expect(server.user('user-1').proofs, contains(code));
      a.dispose();
    },
  );

  test('a passphrase change crossing a recovery key change elsewhere goes '
      'through on the new version, keeping both', () async {
    final a = await unlocked('first passphrase', create: true);
    final code = await proof(a, KeyProofAction.passphrase);
    server.beforeKeyChange = recoveryChangedOn('Sanjay’s iPhone');

    final change = await a.account.preparePassphrase('second passphrase');
    final result = await a.account.commitKeyChange(change!, proof: code);

    expect(result, isA<KeyChangeDone>());
    final bundle = server.user('user-1').bundle!;
    expect(bundle.version, 3);
    expect(bundle.changes.recoveryKey?.device, 'Sanjay’s iPhone');
    expect(bundle.changes.passphrase?.device, 'Sanjay’s MacBook');
    a.dispose();
  });

  test(
    'a code that is wrong, or a proof that has gone, is said plainly',
    () async {
      final a = await unlocked('first passphrase', create: true);
      expect(await a.account.sendKeyCode(KeyProofAction.passphrase), isNull);
      final wrong = await a.account.verifyKeyCode(
        KeyProofAction.passphrase,
        '000000',
      );
      expect(wrong.problem, KeyCodeProblem.wrong);

      final change = await a.account.preparePassphrase('second passphrase');
      final result = await a.account.commitKeyChange(change!, proof: 'stale');
      expect(result, isA<KeyChangeNeedsCode>());
      expect(server.user('user-1').bundle!.version, 1);

      // A proof for one action is no proof for another.
      final forRecovery = await proof(a, KeyProofAction.recoveryKey);
      expect(
        await a.account.commitKeyChange(change, proof: forRecovery),
        isA<KeyChangeNeedsCode>(),
      );
      a.dispose();
    },
  );

  test(
    'a failed attempt keeps the warning an earlier unsaved key set',
    () async {
      final a = await unlocked('first passphrase', create: true);
      final first = await a.account.prepareRecoveryKey();
      final code = await proof(a, KeyProofAction.recoveryKey);
      expect(
        await a.account.commitKeyChange(first!, proof: code),
        isA<KeyChangeDone>(),
      );
      // The app quit before the key was shown: it is on the server, unseen.
      expect(a.account.recoveryKeyUnsaved, isTrue);

      final second = await a.account.prepareRecoveryKey();
      expect(
        await a.account.commitKeyChange(second!),
        isA<KeyChangeNeedsCode>(),
      );
      expect(a.account.recoveryKeyUnsaved, isTrue);
    },
  );

  test('a first recovery key needs a code, like replacing one', () async {
    final a = await unlocked('first passphrase', create: true);
    final user = server.user('user-1');
    final bundle = user.bundle!;
    user.bundle = KeyBundle(
      wrappedMasterKey: bundle.wrappedMasterKey,
      kdf: bundle.kdf,
      identity: bundle.identity,
    );
    await a.account.sync!.syncNow();

    final first = await a.account.prepareRecoveryKey();
    expect(await a.account.commitKeyChange(first!), isA<KeyChangeNeedsCode>());
    expect(a.account.hasRecoveryKey, isFalse);
    final code = await proof(a, KeyProofAction.recoveryKey);
    expect(
      await a.account.commitKeyChange(first, proof: code),
      isA<KeyChangeDone>(),
    );
    expect(a.account.hasRecoveryKey, isTrue);
    expect(server.user('user-1').proofs, isEmpty);

    final second = await a.account.prepareRecoveryKey();
    expect(await a.account.commitKeyChange(second!), isA<KeyChangeNeedsCode>());
    a.dispose();
  });

  test('a change that already landed is recognised when sent again', () async {
    final a = await unlocked('first passphrase', create: true);
    final made = await a.account.prepareRecoveryKey();
    final code = await proof(a, KeyProofAction.recoveryKey);
    expect(
      await a.account.commitKeyChange(made!, proof: code),
      isA<KeyChangeDone>(),
    );
    // The answer never arrived, say, and the person pressed again.
    expect(await a.account.commitKeyChange(made), isA<KeyChangeDone>());
    expect(server.user('user-1').bundle!.version, 2);
    a.dispose();
  });

  test('an older account is offered a recovery key once', () async {
    final a = await unlocked('first passphrase', create: true);
    final user = server.user('user-1');
    final bundle = user.bundle!;
    user.bundle = KeyBundle(
      wrappedMasterKey: bundle.wrappedMasterKey,
      kdf: bundle.kdf,
      identity: bundle.identity,
    );
    expect(a.account.offersRecoveryNudge, isFalse);
    await a.account.signOut();
    await a.account.signIn(email: 'a@b.co', password: 'x');
    expect(await a.account.unlock('first passphrase'), isTrue);
    await Future<void>.delayed(Duration.zero);
    expect(a.account.offersRecoveryNudge, isTrue);
    a.account.recoveryNudgeShown();
    expect(a.account.offersRecoveryNudge, isFalse);
    a.dispose();
  });

  test(
    'a new account’s recovery key counts as unsaved until it is saved',
    () async {
      final d = Device(server);
      await d.boot();
      await d.account.signIn(email: 'a@b.co', password: 'x');
      final key = await d.account.createPassphrase('first passphrase');
      // Stopped here, the app finds it unsaved next time, and Settings asks
      // for another.
      expect(d.account.recoveryKeyUnsaved, isTrue);
      expect(d.account.offersRecoveryNudge, isFalse);
      d.account.firstRecoveryKeySaved(key!);
      expect(d.account.recoveryKeyUnsaved, isFalse);
      expect(key.bytes.every((b) => b == 0), isTrue);
      d.dispose();
    },
  );

  group('an account whose key nobody saw', () {
    Future<bool> offered(KeyChanges changes, DateTime written) async {
      final a = await unlocked('first passphrase', create: true);
      a.dispose();
      final user = server.user('user-1');
      final bundle = user.bundle!;
      user.bundle = KeyBundle(
        wrappedMasterKey: bundle.wrappedMasterKey,
        kdf: bundle.kdf,
        recoveryWrappedMasterKey: bundle.recoveryWrappedMasterKey,
        identity: bundle.identity,
        version: bundle.version,
        changes: changes,
        updatedAt: written,
      );
      final b = await unlocked('first passphrase');
      await Future<void>.delayed(Duration.zero);
      final offers = b.account.offersRecoveryNudge;
      if (offers) {
        b.account.recoveryNudgeShown();
        expect(b.account.offersRecoveryNudge, isFalse);
      }
      b.dispose();
      return offers;
    }

    final before = DateTime.utc(2026, 12, 1);
    final change = KeyChange(at: DateTime.utc(2026, 12, 2), device: 'iPhone');

    test('is offered a new one once, when its key is the one it was made '
        'with before builds showed it', () async {
      expect(await offered(const KeyChanges(), before), isTrue);
      expect(await offered(KeyChanges(passphrase: change), before), isTrue);
      // Made on 5 January by a build from before the fix.
      expect(
        await offered(const KeyChanges(), DateTime.utc(2027, 1, 5)),
        isTrue,
      );
    });

    test(
      'is not on the device that just showed it, whatever the date',
      () async {
        final a = await unlocked('first passphrase', create: true);
        final user = server.user('user-1');
        final bundle = user.bundle!;
        user.bundle = KeyBundle(
          wrappedMasterKey: bundle.wrappedMasterKey,
          kdf: bundle.kdf,
          recoveryWrappedMasterKey: bundle.recoveryWrappedMasterKey,
          identity: bundle.identity,
          updatedAt: before,
        );
        await a.account.signOut();
        await a.account.signIn(email: 'a@b.co', password: 'x');
        expect(await a.account.unlock('first passphrase'), isTrue);
        await Future<void>.delayed(Duration.zero);
        expect(a.account.offersRecoveryNudge, isFalse);
        a.dispose();
      },
    );

    test('is not, once a key was made in Settings or by a reset, or when it '
        'was made since', () async {
      expect(await offered(KeyChanges(recoveryKey: change), before), isFalse);
      expect(await offered(KeyChanges(reset: change), before), isFalse);
      expect(
        await offered(const KeyChanges(), Account.firstKeyShownSince),
        isFalse,
      );
    });
  });

  test('each device names itself to the server, at most hourly', () async {
    final a = await unlocked('first passphrase', create: true);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(server.user('user-1').devices.values, contains('Sanjay’s MacBook'));
    a.dispose();
  });

  test(
    'a device signed in again names its new session, however soon',
    () async {
      final a = await unlocked('first passphrase', create: true);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      final devices = server.user('user-1').devices;
      expect(devices.values, contains('Sanjay’s MacBook'));
      // The server names a session from its last report, and a new session
      // has none.
      devices.clear();
      await a.account.signOut();
      await a.account.signIn(email: 'a@b.co', password: 'x');
      expect(await a.account.unlock('first passphrase'), isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(devices.values, contains('Sanjay’s MacBook'));
      a.dispose();
    },
  );
}
