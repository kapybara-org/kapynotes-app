import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/calendar/calendar_model.dart';
import 'package:kapy_notes/calendar/calendar_oauth.dart';
import 'package:kapy_notes/calendar/calendar_tokens.dart';
import 'package:kapy_notes/core/keyring.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/sync/key_store.dart';

import 'calendar_fakes.dart';

StoredCalendarAccount _stored(CalendarAccount account) => StoredCalendarAccount(
  account: account,
  refreshToken: 'refresh-${account.id}',
  accessToken: 'access-${account.id}',
  expiresAt: DateTime.utc(2026, 12, 10, 10),
);

void main() {
  test(
    'accounts go into one keychain entry of their own and come back',
    () async {
      final keychain = MemorySecureStore();
      final store = CalendarTokenStore(keychain);
      await store.put(_stored(googleAccount()));
      await store.put(_stored(outlookAccount));
      expect(keychain.entries.keys, [CalendarTokenStore.entry]);

      final again = await CalendarTokenStore(keychain).read();
      expect(
        [for (final a in again) a.account],
        [googleAccount(), outlookAccount],
      );
      expect(again.first.refreshToken, 'refresh-g-1');
      expect(again.first.accessToken, 'access-g-1');
      expect(again.first.expiresAt, DateTime.utc(2026, 12, 10, 10));
    },
  );

  test('the keychain is read once', () async {
    final keychain = MemorySecureStore();
    final store = CalendarTokenStore(keychain);
    await store.read();
    await store.read();
    expect(keychain.reads, 1);
  });

  test('new tokens replace the old, and clear needs-reconnecting', () async {
    final keychain = MemorySecureStore();
    final store = CalendarTokenStore(keychain);
    await store.put(_stored(googleAccount()));
    await store.markNeedsReconnecting(googleAccount().key);
    var held = (await CalendarTokenStore(keychain).read()).single;
    expect(held.account.needsReconnecting, isTrue);
    expect(held.refreshToken, isEmpty);
    expect(held.accessToken, isNull);

    await store.updateTokens(
      googleAccount().key,
      CalendarTokens(
        accessToken: 'new-access',
        refreshToken: 'new-refresh',
        expiresAt: DateTime.utc(2027),
      ),
    );
    held = (await CalendarTokenStore(keychain).read()).single;
    expect(held.account.needsReconnecting, isFalse);
    expect(held.refreshToken, 'new-refresh');
    expect(held.accessToken, 'new-access');
  });

  test('tokens that change events say so, keep saying so through a refresh, '
      'and are let go of when the account has to reconnect', () async {
    final keychain = MemorySecureStore();
    final store = CalendarTokenStore(keychain);
    await store.put(_stored(googleAccount()));
    expect(
      (await CalendarTokenStore(keychain).read()).single.canChange,
      isFalse,
    );

    await store.allowChanges(
      googleAccount().key,
      CalendarTokens(
        accessToken: 'change-access',
        refreshToken: 'change-refresh',
        expiresAt: DateTime.utc(2027),
      ),
    );
    var held = (await CalendarTokenStore(keychain).read()).single;
    expect(held.canChange, isTrue);
    expect(held.refreshToken, 'change-refresh');
    expect(held.accessToken, 'change-access');

    await store.updateTokens(
      googleAccount().key,
      CalendarTokens(accessToken: 'refreshed', expiresAt: DateTime.utc(2028)),
    );
    held = (await CalendarTokenStore(keychain).read()).single;
    expect(held.canChange, isTrue);
    expect(held.refreshToken, 'change-refresh');

    await store.markNeedsReconnecting(googleAccount().key);
    held = (await CalendarTokenStore(keychain).read()).single;
    expect(held.canChange, isFalse);
  });

  test('a sign-in to change events with no refresh token keeps the one it '
      'had, and an account not stored is left alone', () async {
    final keychain = MemorySecureStore();
    final store = CalendarTokenStore(keychain);
    await store.put(_stored(googleAccount()));
    final held = await store.allowChanges(
      googleAccount().key,
      CalendarTokens(
        accessToken: 'change-access',
        expiresAt: DateTime.utc(2027),
      ),
    );
    expect(held!.refreshToken, 'refresh-g-1');
    expect(held.canChange, isTrue);
    expect(
      await store.allowChanges(
        outlookAccount.key,
        CalendarTokens(accessToken: 'x', expiresAt: DateTime.utc(2027)),
      ),
      isNull,
    );
    expect(
      [for (final a in await CalendarTokenStore(keychain).read()) a.account],
      [googleAccount()],
    );
  });

  test('removing the last account deletes the entry', () async {
    final keychain = MemorySecureStore();
    final store = CalendarTokenStore(keychain);
    await store.put(_stored(googleAccount()));
    await store.put(_stored(outlookAccount));
    await store.remove(googleAccount().key);
    expect(
      [for (final a in await CalendarTokenStore(keychain).read()) a.account],
      [outlookAccount],
    );
    await store.remove(outlookAccount.key);
    expect(keychain.entries, isEmpty);
  });

  test('a garbled entry reads as no accounts', () async {
    final keychain = MemorySecureStore()
      ..entries[CalendarTokenStore.entry] = '{not json';
    expect(await CalendarTokenStore(keychain).read(), isEmpty);
    keychain.entries[CalendarTokenStore.entry] =
        '[{"kind":"apple","id":"x","refresh":"r"},{"kind":"google"},3]';
    expect(await CalendarTokenStore(keychain).read(), isEmpty);
  });

  test("a device's own calendars are never read back as an account", () async {
    final keychain = MemorySecureStore()
      ..entries[CalendarTokenStore.entry] =
          '[{"kind":"apple","id":"this-device","refresh":"r"},'
          '{"kind":"android","id":"this-device","refresh":"r"},'
          '{"kind":"outlook","id":"o-1","refresh":"r"}]';
    expect(
      [
        for (final a in await CalendarTokenStore(keychain).read())
          a.account.kind,
      ],
      [CalendarKind.outlook],
    );
  });

  test('Linux without a keyring keeps the connection until quit', () async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.linux;
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    KeyringStatus.debugReset();
    addTearDown(() {
      AppPlatform.debugTargetPlatformOverride = null;
      debugDefaultTargetPlatformOverride = null;
      KeyringStatus.debugReset();
    });
    final keychain = MemorySecureStore()..failWrites = true;
    final store = CalendarTokenStore(
      ForgivingSecureStore(keychain, status: KeyringStatus.instance),
    );
    await store.put(_stored(googleAccount()));
    expect(KeyringStatus.instance.available, isFalse);
    expect(keychain.entries, isEmpty);
    expect((await store.read()).single.account, googleAccount());
  });
}
